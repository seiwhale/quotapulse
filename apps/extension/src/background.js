import {
  DEFAULT_LOOPBACK_PORT,
  PROVIDER_SITES,
  assertNoForbiddenKeys,
  buildLoopbackIngestUrl,
  detectProviderFromUrl,
  extractUsageFromText,
} from './parsers.mjs';

const STORAGE_DEFAULTS = {
  port: DEFAULT_LOOPBACK_PORT,
  bearerToken: '',
  enabledSites: {},
  lastStatus: null,
};

async function loadSettings() {
  const stored = await chrome.storage.local.get(STORAGE_DEFAULTS);
  return {
    port: stored.port ?? DEFAULT_LOOPBACK_PORT,
    bearerToken: typeof stored.bearerToken === 'string' ? stored.bearerToken.trim() : '',
    enabledSites: stored.enabledSites && typeof stored.enabledSites === 'object'
      ? stored.enabledSites
      : {},
  };
}

async function saveLastStatus(status) {
  await chrome.storage.local.set({
    lastStatus: {
      ok: Boolean(status.ok),
      message: String(status.message || ''),
      providerId: status.providerId || null,
      windowCount: status.windowCount ?? 0,
      at: new Date().toISOString(),
    },
  });
}

let syncQueue = Promise.resolve();

function syncRegisteredScripts() {
  const run = syncQueue.then(() => syncRegisteredScriptsImpl());
  syncQueue = run.catch(() => {});
  return run;
}

async function syncRegisteredScriptsImpl() {
  if (!chrome.scripting || !chrome.permissions) return;
  const { enabledSites } = await loadSettings();
  const existing = await chrome.scripting.getRegisteredContentScripts();
  const existingIds = new Set(existing.map((s) => s.id));

  for (const site of PROVIDER_SITES) {
    const scriptId = `quotapulse-${site.id}`;
    const wantsEnabled = Boolean(enabledSites[site.id]);
    const hasPermission = wantsEnabled
      ? await chrome.permissions.contains({ origins: [site.origin] })
      : false;

    if (wantsEnabled && hasPermission) {
      if (!existingIds.has(scriptId)) {
        await chrome.scripting.registerContentScripts([
          {
            id: scriptId,
            matches: [site.origin],
            js: ['src/content.js'],
            runAt: 'document_idle',
          },
        ]);
      }
    } else if (existingIds.has(scriptId)) {
      await chrome.scripting.unregisterContentScripts({ ids: [scriptId] });
    }
  }
}

async function captureAndPush({ url, text, trigger = 'manual' }) {
  const providerId = detectProviderFromUrl(url);
  if (!providerId) {
    return {
      ok: false,
      reason: 'unsupported_page',
      message: 'Current page is not a supported AI usage page.',
    };
  }

  const settings = await loadSettings();
  if (trigger === 'passive' && !settings.enabledSites[providerId]) {
    return { ok: false, reason: 'site_disabled', message: 'Passive capture disabled for site.' };
  }

  if (!settings.bearerToken) {
    const result = {
      ok: false,
      reason: 'missing_token',
      providerId,
      message: 'Configure your QuotaPulse pairing Bearer token before sending.',
    };
    await saveLastStatus(result);
    return result;
  }

  const payload = extractUsageFromText(providerId, text, new Date().toISOString());
  if (!payload) {
    const result = {
      ok: false,
      reason: 'no_usage_found',
      providerId,
      message: 'No recognizable quota usage metrics found on this page.',
    };
    if (trigger === 'manual') await saveLastStatus(result);
    return result;
  }

  let endpoint;
  try {
    endpoint = buildLoopbackIngestUrl(settings.port);
    assertNoForbiddenKeys(payload);
  } catch (err) {
    const result = {
      ok: false,
      reason: 'validation_error',
      providerId,
      message: err instanceof Error ? err.message : 'Validation failed.',
    };
    await saveLastStatus(result);
    return result;
  }

  try {
    const response = await fetch(endpoint, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${settings.bearerToken}`,
      },
      body: JSON.stringify(payload),
    });

    if (!response.ok) {
      const result = {
        ok: false,
        reason: 'http_error',
        providerId,
        message: `Local receiver rejected snapshot (HTTP ${response.status}).`,
      };
      await saveLastStatus(result);
      return result;
    }

    const result = {
      ok: true,
      providerId,
      windowCount: payload.windows.length,
      message: `Sent ${payload.windows.length} window(s) for ${providerId} to 127.0.0.1:${settings.port}.`,
    };
    await saveLastStatus(result);
    return result;
  } catch {
    const result = {
      ok: false,
      reason: 'network_error',
      providerId,
      message: `Could not reach QuotaPulse at 127.0.0.1:${settings.port}.`,
    };
    await saveLastStatus(result);
    return result;
  }
}

async function captureActiveTab() {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (!tab || !tab.id || !tab.url) {
    return { ok: false, reason: 'no_active_tab', message: 'No active browser tab found.' };
  }
  const providerId = detectProviderFromUrl(tab.url);
  if (!providerId) {
    return {
      ok: false,
      reason: 'unsupported_page',
      message: 'Open a supported AI usage page (e.g. claude.ai/settings/usage) first.',
    };
  }

  let results;
  try {
    results = await chrome.scripting.executeScript({
      target: { tabId: tab.id },
      func: () => ({
        url: window.location.href,
        text: (document.body && typeof document.body.innerText === 'string'
          ? document.body.innerText
          : ''
        ).slice(0, 64000),
      }),
    });
  } catch {
    return {
      ok: false,
      reason: 'script_error',
      message: 'Unable to read visible text from the active tab.',
    };
  }

  const snapshot = results && results[0] && results[0].result;
  if (!snapshot || typeof snapshot.text !== 'string') {
    return { ok: false, reason: 'empty_page', message: 'Active tab returned empty text.' };
  }

  return captureAndPush({
    url: snapshot.url || tab.url,
    text: snapshot.text,
    trigger: 'manual',
  });
}

chrome.runtime.onInstalled.addListener(() => {
  void syncRegisteredScripts().catch(() => {});
});

chrome.runtime.onStartup.addListener(() => {
  void syncRegisteredScripts().catch(() => {});
});

chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  if (!message || typeof message.type !== 'string') return false;

  const handleError = (err) => {
    sendResponse({ ok: false, message: err?.message ?? 'Internal error' });
  };

  if (message.type === 'QUOTAPULSE_PAGE_TEXT') {
    captureAndPush({
      url: message.url,
      text: message.text,
      trigger: message.trigger || 'passive',
    })
      .then(sendResponse)
      .catch(handleError);
    return true;
  }

  if (message.type === 'QUOTAPULSE_CAPTURE_ACTIVE_TAB') {
    captureActiveTab().then(sendResponse).catch(handleError);
    return true;
  }

  if (message.type === 'QUOTAPULSE_SYNC_SCRIPTS') {
    syncRegisteredScripts()
      .then(() => sendResponse({ ok: true }))
      .catch(handleError);
    return true;
  }

  return false;
});
