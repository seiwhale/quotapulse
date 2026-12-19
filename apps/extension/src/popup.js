import {
  DEFAULT_LOOPBACK_PORT,
  PROVIDER_SITES,
  buildLoopbackIngestUrl,
} from './parsers.mjs';

const portInput = document.getElementById('portInput');
const tokenInput = document.getElementById('tokenInput');
const saveBtn = document.getElementById('saveBtn');
const sitesList = document.getElementById('sitesList');
const captureBtn = document.getElementById('captureBtn');
const statusBox = document.getElementById('statusBox');

function setStatus(message, kind = '') {
  statusBox.textContent = message;
  statusBox.className = kind ? `status ${kind}` : 'status';
}

async function renderSites(enabledSites) {
  sitesList.textContent = '';
  for (const site of PROVIDER_SITES) {
    const hasPermission = await chrome.permissions.contains({ origins: [site.origin] });
    const isChecked = Boolean(enabledSites[site.id]) && hasPermission;

    const row = document.createElement('label');
    row.className = 'site-row';

    const name = document.createElement('span');
    name.className = 'site-name';
    name.textContent = site.label;

    const toggle = document.createElement('input');
    toggle.type = 'checkbox';
    toggle.checked = isChecked;
    toggle.addEventListener('change', async () => {
      await handleSiteToggle(site, toggle);
    });

    row.append(name, toggle);
    sitesList.append(row);
  }
}

async function handleSiteToggle(site, toggle) {
  const enabling = toggle.checked;
  toggle.disabled = true;
  try {
    if (enabling) {
      // Request optional host permission BEFORE any await to preserve user-gesture activation.
      let granted = false;
      try {
        granted = await chrome.permissions.request({ origins: [site.origin] });
      } catch {
        granted = false;
      }
      if (!granted) {
        toggle.checked = false;
        setStatus(`Permission denied for ${site.label}.`, 'err');
        return;
      }
      const { enabledSites = {} } = await chrome.storage.local.get({ enabledSites: {} });
      enabledSites[site.id] = true;
      await chrome.storage.local.set({ enabledSites });
      const syncResult = await chrome.runtime.sendMessage({ type: 'QUOTAPULSE_SYNC_SCRIPTS' });
      if (syncResult && syncResult.ok === false) {
        setStatus(syncResult.message || `Failed to register script for ${site.label}.`, 'err');
        return;
      }
      setStatus(`Enabled passive capture for ${site.label}.`, 'ok');
    } else {
      const { enabledSites = {} } = await chrome.storage.local.get({ enabledSites: {} });
      enabledSites[site.id] = false;
      await chrome.storage.local.set({ enabledSites });
      await chrome.runtime.sendMessage({ type: 'QUOTAPULSE_SYNC_SCRIPTS' });
      try {
        await chrome.permissions.remove({ origins: [site.origin] });
      } catch {
        // Ignore if permission was already revoked.
      }
      setStatus(`Disabled passive capture for ${site.label}.`);
    }
  } catch (err) {
    if (enabling) toggle.checked = false;
    setStatus(err instanceof Error ? err.message : 'Failed to update site setting.', 'err');
  } finally {
    toggle.disabled = false;
  }
}

saveBtn.addEventListener('click', async () => {
  const rawPort = portInput.value.trim();
  let portNumber;
  try {
    buildLoopbackIngestUrl(rawPort);
    portNumber = Number.parseInt(rawPort, 10);
  } catch (err) {
    setStatus(err instanceof Error ? err.message : 'Invalid port.', 'err');
    return;
  }

  const bearerToken = tokenInput.value.trim();
  await chrome.storage.local.set({ port: portNumber, bearerToken });
  if (!bearerToken) {
    setStatus('Saved port. Set a Bearer token before capturing.', 'err');
  } else {
    setStatus(`Saved settings for 127.0.0.1:${portNumber}.`, 'ok');
  }
});

captureBtn.addEventListener('click', async () => {
  captureBtn.disabled = true;
  setStatus('Capturing visible usage metrics...');
  try {
    const result = await chrome.runtime.sendMessage({
      type: 'QUOTAPULSE_CAPTURE_ACTIVE_TAB',
    });
    if (result && result.ok) {
      setStatus(result.message || 'Captured and sent.', 'ok');
    } else {
      setStatus((result && result.message) || 'Capture failed.', 'err');
    }
  } catch {
    setStatus('Failed to communicate with extension background worker.', 'err');
  } finally {
    captureBtn.disabled = false;
  }
});

async function init() {
  const stored = await chrome.storage.local.get({
    port: DEFAULT_LOOPBACK_PORT,
    bearerToken: '',
    enabledSites: {},
    lastStatus: null,
  });
  portInput.value = String(stored.port ?? DEFAULT_LOOPBACK_PORT);
  tokenInput.value = stored.bearerToken || '';
  await renderSites(stored.enabledSites || {});
  if (stored.lastStatus && stored.lastStatus.message) {
    setStatus(stored.lastStatus.message, stored.lastStatus.ok ? 'ok' : 'err');
  }
}

void init();
