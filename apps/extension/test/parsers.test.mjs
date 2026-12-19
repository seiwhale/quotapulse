import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import {
  FORBIDDEN_KEY_PATTERN,
  assertNoForbiddenKeys,
  buildLoopbackIngestUrl,
  detectProviderFromUrl,
  extractUsageFromText,
} from '../src/parsers.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const EXTENSION_ROOT = path.resolve(__dirname, '..');
const NOW_ISO = '2026-12-19T12:00:00.000Z';

test('detectProviderFromUrl matches all 6 supported usage pages', () => {
  assert.equal(detectProviderFromUrl('https://claude.ai/settings/usage'), 'claude');
  assert.equal(detectProviderFromUrl('https://claude.ai/settings/usage?tab=limits'), 'claude');
  assert.equal(
    detectProviderFromUrl('https://chatgpt.com/codex/settings/usage'),
    'openai_codex',
  );
  assert.equal(
    detectProviderFromUrl('https://grok.com/dashboard/usage'),
    'grok_build',
  );
  assert.equal(
    detectProviderFromUrl('https://gemini.google.com/app'),
    'google_gemini',
  );
  assert.equal(detectProviderFromUrl('https://manus.im/app/settings'), 'manus');
  assert.equal(detectProviderFromUrl('https://lovable.dev/settings/billing'), 'lovable');
});

test('detectProviderFromUrl returns null on unrelated domains or non-usage paths', () => {
  assert.equal(detectProviderFromUrl('https://example.com/settings/usage'), null);
  assert.equal(detectProviderFromUrl('https://claude.ai/chat/abc-123'), null);
  assert.equal(detectProviderFromUrl('https://chatgpt.com/c/private-thread'), null);
  assert.equal(detectProviderFromUrl('https://grok.com/chat'), null);
  assert.equal(detectProviderFromUrl('https://evil-claude.ai/settings/usage'), null);
  assert.equal(detectProviderFromUrl('http://claude.ai/settings/usage'), null);
  assert.equal(detectProviderFromUrl('not-a-url'), null);
  assert.equal(detectProviderFromUrl(''), null);
  assert.equal(detectProviderFromUrl(null), null);
});

test('extractUsageFromText parses Claude 5-hour and weekly windows', () => {
  const text = `
    Plan usage limits
    Current session
    42% used
    Resets in 2 hr 15 min

    Weekly limits
    All models
    68% used
    Resets Thu 10:00 AM UTC
  `;
  const payload = extractUsageFromText('claude', text, NOW_ISO);
  assert.ok(payload);
  assert.equal(payload.providerId, 'claude');
  assert.equal(payload.provenance, 'browser_ext');
  assert.equal(payload.capturedAt, NOW_ISO);
  assert.equal(payload.windows.length, 2);

  const fiveHour = payload.windows.find((w) => w.windowKey === 'five_hour');
  assert.deepEqual(fiveHour, {
    windowKey: 'five_hour',
    windowType: 'rolling_from_first_use',
    usedPercent: 42,
    resetsAt: '2026-12-19T14:15:00.000Z',
  });

  const weekly = payload.windows.find((w) => w.windowKey === 'weekly');
  // 2026-12-19 is Saturday; next Thursday is 2026-12-24
  assert.deepEqual(weekly, {
    windowKey: 'weekly',
    windowType: 'fixed_weekly_anchor',
    usedPercent: 68,
    resetsAt: '2026-12-24T10:00:00.000Z',
  });
});

test('extractUsageFromText parses ChatGPT Codex remaining% and absolute reset', () => {
  const text = `
    Codex usage
    5-hour usage limit
    72% remaining
    Resets in 3h 40m

    Weekly usage limit
    35.5% used
    Resets Dec 24, 2026 00:00 UTC
  `;
  const payload = extractUsageFromText('openai_codex', text, NOW_ISO);
  assert.ok(payload);
  assert.equal(payload.providerId, 'openai_codex');
  assert.equal(payload.windows.length, 2);

  const fiveHour = payload.windows.find((w) => w.windowKey === 'five_hour');
  assert.deepEqual(fiveHour, {
    windowKey: 'five_hour',
    windowType: 'rolling_from_first_use',
    usedPercent: 28,
    resetsAt: '2026-12-19T15:40:00.000Z',
  });

  const weekly = payload.windows.find((w) => w.windowKey === 'weekly');
  assert.deepEqual(weekly, {
    windowKey: 'weekly',
    windowType: 'fixed_weekly_anchor',
    usedPercent: 35.5,
    resetsAt: '2026-12-24T00:00:00.000Z',
  });
});

test('extractUsageFromText parses Grok Build weekly quota', () => {
  const text = `
    Grok Build Usage
    Weekly quota
    54% used
    Resets Mon 00:00 UTC
  `;
  const payload = extractUsageFromText('grok_build', text, NOW_ISO);
  assert.ok(payload);
  assert.equal(payload.providerId, 'grok_build');
  assert.equal(payload.windows.length, 1);
  // 2026-12-19 is Saturday; next Monday is 2026-12-21
  assert.deepEqual(payload.windows[0], {
    windowKey: 'weekly',
    windowType: 'fixed_weekly_anchor',
    usedPercent: 54,
    resetsAt: '2026-12-21T00:00:00.000Z',
  });
});

test('extractUsageFromText parses Manus daily and monthly credit buckets', () => {
  const text = `
    Credits & Usage
    Daily refresh credits
    180 / 300 credits remaining
    Resets daily at 00:00 UTC

    Monthly plan credits
    1,400 / 4,000 credits used
    Resets Jan 5, 2027
  `;
  const payload = extractUsageFromText('manus', text, NOW_ISO);
  assert.ok(payload);
  assert.equal(payload.providerId, 'manus');
  assert.equal(payload.windows.length, 2);

  const daily = payload.windows.find((w) => w.windowKey === 'daily');
  assert.deepEqual(daily, {
    windowKey: 'daily',
    windowType: 'daily_utc',
    usedPercent: 40,
    usedCredits: 120,
    totalCredits: 300,
    resetsAt: '2026-12-20T00:00:00.000Z',
  });

  const monthly = payload.windows.find((w) => w.windowKey === 'monthly');
  assert.deepEqual(monthly, {
    windowKey: 'monthly',
    windowType: 'monthly_billing_day',
    usedPercent: 35,
    usedCredits: 1400,
    totalCredits: 4000,
    resetsAt: '2027-01-05T00:00:00.000Z',
  });
});

test('extractUsageFromText parses Gemini and Lovable usage text', () => {
  const geminiText = `
    Gemini Usage
    Weekly limit: 30% used
    Resets in 4d 2h
    Jules daily tasks: 25 / 100 tasks used
    Resets in 11h 30m
  `;
  const gemini = extractUsageFromText('google_gemini', geminiText, NOW_ISO);
  assert.ok(gemini);
  assert.equal(gemini.windows.length, 2);
  assert.equal(gemini.windows[0].windowKey, 'weekly');
  assert.equal(gemini.windows[0].usedPercent, 30);
  assert.equal(gemini.windows[0].resetsAt, '2026-12-23T14:00:00.000Z');
  assert.equal(gemini.windows[1].windowKey, 'jules_daily');
  assert.equal(gemini.windows[1].usedPercent, 25);

  const lovableText = `
    Workspace credits
    Daily credits
    2 / 5 credits used
    Resets daily at 00:00 UTC

    Monthly credits
    64 / 100 credits used
    Resets Jan 12, 2027
  `;
  const lovable = extractUsageFromText('lovable', lovableText, NOW_ISO);
  assert.ok(lovable);
  assert.equal(lovable.windows.length, 2);
  assert.equal(lovable.windows[0].usedPercent, 40);
  assert.equal(lovable.windows[1].usedPercent, 64);
});

test('Review Focus #5: unrecognized or empty page text returns null without throwing', () => {
  assert.equal(extractUsageFromText('claude', '', NOW_ISO), null);
  assert.equal(extractUsageFromText('claude', '   \n\t  ', NOW_ISO), null);
  assert.equal(extractUsageFromText('claude', null, NOW_ISO), null);
  assert.equal(extractUsageFromText('claude', undefined, NOW_ISO), null);
  assert.equal(extractUsageFromText('claude', 12345, NOW_ISO), null);
  assert.equal(
    extractUsageFromText('claude', 'Welcome to Claude! Weekly newsletter signup.', NOW_ISO),
    null,
  );
  assert.equal(
    extractUsageFromText('unknown_provider', 'Current session 42% used', NOW_ISO),
    null,
  );
  assert.equal(
    extractUsageFromText('manus', 'Privacy policy and terms of service', NOW_ISO),
    null,
  );
  assert.equal(
    extractUsageFromText('manus', 'Monthly billing cycle\nResets on 12/24/2026', NOW_ISO),
    null,
  );
});

test('extractUsageFromText rolls year forward for yearless future month dates', () => {
  const payload = extractUsageFromText(
    'grok_build',
    'Monthly usage\n81% used\nResets Jan 5',
    NOW_ISO,
  );
  assert.ok(payload);
  assert.equal(payload.windows[0].windowKey, 'monthly');
  assert.equal(payload.windows[0].usedPercent, 81);
  assert.equal(payload.windows[0].resetsAt, '2027-01-05T00:00:00.000Z');
});

test('payload schema contains zero forbidden keys and matches POST /ingest/extension', () => {
  const payload = extractUsageFromText(
    'claude',
    'Current session\n42% used\nResets in 2 hr 15 min\n\nWeekly limits\n68% used\nResets Thu 10:00 AM UTC',
    NOW_ISO,
  );
  assert.ok(payload);
  assert.doesNotThrow(() => assertNoForbiddenKeys(payload));

  const serializedKeys = [];
  const collectKeys = (node) => {
    if (!node || typeof node !== 'object') return;
    if (Array.isArray(node)) {
      node.forEach(collectKeys);
      return;
    }
    for (const [k, v] of Object.entries(node)) {
      serializedKeys.push(k);
      collectKeys(v);
    }
  };
  collectKeys(payload);
  for (const key of serializedKeys) {
    assert.equal(FORBIDDEN_KEY_PATTERN.test(key), false, `Forbidden key found: ${key}`);
  }

  assert.deepEqual(Object.keys(payload).sort(), [
    'capturedAt',
    'provenance',
    'providerId',
    'windows',
  ]);
  assert.throws(() => assertNoForbiddenKeys({ token: 'abc' }));
  assert.throws(() => assertNoForbiddenKeys({ nested: { sessionKey: 'xyz' } }));
  assert.throws(() => assertNoForbiddenKeys({ windows: [{ cookie: 'c=1' }] }));
});

test('buildLoopbackIngestUrl strictly enforces 127.0.0.1 and valid ports 1..65535', () => {
  assert.equal(
    buildLoopbackIngestUrl(47821),
    'http://127.0.0.1:47821/ingest/extension',
  );
  assert.equal(
    buildLoopbackIngestUrl('47821'),
    'http://127.0.0.1:47821/ingest/extension',
  );
  assert.throws(() => buildLoopbackIngestUrl(0));
  assert.throws(() => buildLoopbackIngestUrl(65536));
  assert.throws(() => buildLoopbackIngestUrl(-1));
  assert.throws(() => buildLoopbackIngestUrl('47821@evil.com'));
  assert.throws(() => buildLoopbackIngestUrl(NaN));
});

test('MV3 manifest and sources never declare or reference chrome.cookies', () => {
  const manifestPath = path.join(EXTENSION_ROOT, 'manifest.json');
  const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));

  assert.equal(manifest.manifest_version, 3);
  assert.equal(manifest.permissions.includes('cookies'), false);
  assert.deepEqual(manifest.host_permissions, ['http://127.0.0.1/*']);
  assert.deepEqual(manifest.optional_host_permissions, [
    'https://claude.ai/*',
    'https://chatgpt.com/*',
    'https://grok.com/*',
    'https://gemini.google.com/*',
    'https://manus.im/*',
    'https://lovable.dev/*',
  ]);

  const srcDir = path.join(EXTENSION_ROOT, 'src');
  for (const file of fs.readdirSync(srcDir)) {
    const content = fs.readFileSync(path.join(srcDir, file), 'utf8');
    assert.equal(
      content.includes('chrome.cookies'),
      false,
      `${file} must never reference chrome.cookies`,
    );
  }
});

test('extractUsageFromText parses standalone, prefixed used, and prefixed remaining percentages', () => {
  const standalone = extractUsageFromText(
    'claude',
    'Current session\n42%\nResets in 1h',
    NOW_ISO,
  );
  assert.ok(standalone);
  assert.equal(standalone.windows[0].usedPercent, 42);

  const prefixedUsed = extractUsageFromText(
    'claude',
    'Current session\nUsed: 42%\nResets in 1h',
    NOW_ISO,
  );
  assert.ok(prefixedUsed);
  assert.equal(prefixedUsed.windows[0].usedPercent, 42);

  const prefixedRemaining = extractUsageFromText(
    'openai_codex',
    '5-hour usage limit\nRemaining: 72%\nResets in 2h\n\nWeekly usage limit\nLeft: 30%\nResets Mon 00:00 UTC',
    NOW_ISO,
  );
  assert.ok(prefixedRemaining);
  assert.equal(prefixedRemaining.windows.length, 2);
  assert.equal(prefixedRemaining.windows[0].usedPercent, 28);
  assert.equal(prefixedRemaining.windows[1].usedPercent, 70);
});

test('popup.js requests optional host permission before any await in handleSiteToggle', () => {
  const popupSrc = fs.readFileSync(path.join(EXTENSION_ROOT, 'src/popup.js'), 'utf8');
  const fnStart = popupSrc.indexOf('async function handleSiteToggle');
  assert.ok(fnStart !== -1);
  const fnBody = popupSrc
    .slice(fnStart, popupSrc.indexOf('saveBtn.addEventListener'))
    .replace(/\/\/[^\n]*/g, '');
  const firstAwait = fnBody.match(/\bawait\s+([a-zA-Z0-9_.]+)/);
  assert.ok(firstAwait);
  assert.equal(firstAwait[1], 'chrome.permissions.request');
  assert.equal(fnBody.includes('toggle.disabled = true'), true);
  assert.equal(fnBody.includes('toggle.disabled = false'), true);
});

test('background.js serializes concurrent syncRegisteredScripts and catches onMessage errors', async () => {
  let messageListener = null;
  const registered = new Map();
  let registerCalls = 0;
  let shouldFailGetScripts = false;

  globalThis.chrome = {
    runtime: {
      onInstalled: { addListener() {} },
      onStartup: { addListener() {} },
      onMessage: { addListener(fn) { messageListener = fn; } },
    },
    storage: {
      local: {
        async get(defaults) {
          return { ...defaults, enabledSites: { claude: true } };
        },
        async set() {},
      },
    },
    permissions: {
      async contains() { return true; },
    },
    scripting: {
      async getRegisteredContentScripts() {
        await new Promise((r) => setTimeout(r, 10));
        if (shouldFailGetScripts) throw new Error('scripting unavailable');
        return [...registered.values()];
      },
      async registerContentScripts(scripts) {
        registerCalls += 1;
        for (const s of scripts) {
          if (registered.has(s.id)) throw new Error(`Duplicate script ID: ${s.id}`);
          registered.set(s.id, s);
        }
      },
      async unregisterContentScripts({ ids }) {
        for (const id of ids) registered.delete(id);
      },
    },
  };

  try {
    await import(`../src/background.js?test=${Date.now()}`);
    assert.ok(messageListener);

    const send = (msg) =>
      new Promise((resolve) => {
        const asyncFlag = messageListener(msg, {}, resolve);
        assert.equal(asyncFlag, true);
      });

    const [r1, r2] = await Promise.all([
      send({ type: 'QUOTAPULSE_SYNC_SCRIPTS' }),
      send({ type: 'QUOTAPULSE_SYNC_SCRIPTS' }),
    ]);
    assert.deepEqual(r1, { ok: true });
    assert.deepEqual(r2, { ok: true });
    assert.equal(registerCalls, 1);

    shouldFailGetScripts = true;
    const errResp = await send({ type: 'QUOTAPULSE_SYNC_SCRIPTS' });
    assert.equal(errResp.ok, false);
    assert.match(errResp.message, /scripting unavailable/);

    shouldFailGetScripts = false;
    const recovered = await send({ type: 'QUOTAPULSE_SYNC_SCRIPTS' });
    assert.deepEqual(recovered, { ok: true });
  } finally {
    delete globalThis.chrome;
  }
});
