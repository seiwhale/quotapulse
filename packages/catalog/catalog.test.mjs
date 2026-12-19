import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const PROVIDERS_PATH = path.join(__dirname, 'providers.json');
const SCHEMA_PATH = path.join(__dirname, 'schema.json');

const REQUIRED_PROVIDER_IDS = [
  'claude',
  'openai_codex',
  'google_gemini',
  'grok_build',
  'github_copilot',
  'devin',
  'aws_kiro',
  'manus',
  'lovable',
  'replit',
  'augment_code',
  'factory',
  'amp',
];

const VALID_WINDOW_TYPES = new Set([
  'rolling_from_first_use',
  'fixed_weekly_anchor',
  'daily_utc',
  'monthly_calendar_first',
  'monthly_billing_day',
]);

async function loadCatalogAndValidator() {
  const raw = fs.readFileSync(PROVIDERS_PATH, 'utf8');
  const data = JSON.parse(raw);
  const { validateCatalog } = await import('./validate.mjs');
  return { data, validateCatalog };
}

test('schema.json exists, is valid JSON Schema, and documents resetDayOfWeek numbering', () => {
  const schema = JSON.parse(fs.readFileSync(SCHEMA_PATH, 'utf8'));
  assert.equal(schema.type, 'object');
  assert.ok(schema.properties.providers);
  const dowDesc = schema.$defs?.window?.properties?.resetDayOfWeek?.description ?? '';
  assert.match(dowDesc, /0\s*=\s*Sunday/i);
  assert.match(dowDesc, /6\s*=\s*Saturday/i);
});

test('providers.json parses and passes validateCatalog with ok === true', async () => {
  const { data, validateCatalog } = await loadCatalogAndValidator();
  const result = validateCatalog(data);
  assert.equal(result.ok, true, `Validation errors: ${JSON.stringify(result.errors)}`);
  assert.deepEqual(result.errors, []);
});

test('contains all 13 required provider IDs with valid URLs and window types', async () => {
  const { data } = await loadCatalogAndValidator();
  const ids = data.providers.map((p) => p.id);
  assert.equal(ids.length, REQUIRED_PROVIDER_IDS.length);
  for (const id of REQUIRED_PROVIDER_IDS) {
    assert.ok(ids.includes(id), `Missing required provider: ${id}`);
  }
  for (const provider of data.providers) {
    assert.ok(provider.usageUrl.startsWith('https://'), `${provider.id} usageUrl must use https://`);
    for (const tier of provider.tiers) {
      for (const win of tier.windows) {
        assert.ok(
          VALID_WINDOW_TYPES.has(win.windowType),
          `Invalid windowType ${win.windowType} on ${provider.id}.${tier.id}.${win.windowKey}`,
        );
      }
    }
  }
});

test('Claude has 5h rolling_from_first_use + weekly fixed_weekly_anchor and Ultra waives 5h', async () => {
  const { data } = await loadCatalogAndValidator();
  const claude = data.providers.find((p) => p.id === 'claude');
  const pro = claude.tiers.find((t) => t.id === 'pro');
  const ultra = claude.tiers.find((t) => t.id === 'ultra');
  assert.ok(pro && ultra);

  const pro5h = pro.windows.find((w) => w.windowKey === 'five_hour');
  const proWeekly = pro.windows.find((w) => w.windowKey === 'weekly');
  assert.equal(pro5h?.windowType, 'rolling_from_first_use');
  assert.equal(pro5h?.durationHours, 5);
  assert.equal(proWeekly?.windowType, 'fixed_weekly_anchor');

  assert.equal(ultra.windows.some((w) => w.windowKey === 'five_hour'), false);
  assert.ok(ultra.waivedWindows?.includes('five_hour'));
  assert.equal(ultra.windows.find((w) => w.windowKey === 'weekly')?.windowType, 'fixed_weekly_anchor');
});

test('Lovable and Replit configure rolloverMonths >= 1 and Kiro uses monthly_calendar_first', async () => {
  const { data } = await loadCatalogAndValidator();
  const lovable = data.providers.find((p) => p.id === 'lovable');
  const replit = data.providers.find((p) => p.id === 'replit');
  const kiro = data.providers.find((p) => p.id === 'aws_kiro');
  const codex = data.providers.find((p) => p.id === 'openai_codex');

  const lovableProMonthly = lovable.tiers.find((t) => t.id === 'pro')?.windows.find((w) => w.windowKey === 'monthly');
  assert.ok((lovableProMonthly?.rolloverMonths ?? 0) >= 1, 'Lovable Pro monthly must rollover >= 1 month');

  const replitProMonthly = replit.tiers.find((t) => t.id === 'pro')?.windows.find((w) => w.windowKey === 'monthly');
  assert.ok((replitProMonthly?.rolloverMonths ?? 0) >= 1, 'Replit Pro monthly must rollover >= 1 month');

  for (const tier of kiro.tiers) {
    const monthly = tier.windows.find((w) => w.windowKey === 'monthly');
    assert.equal(monthly?.windowType, 'monthly_calendar_first', `Kiro ${tier.id} must use monthly_calendar_first`);
  }

  const codexPlus = codex.tiers.find((t) => t.id === 'plus');
  const codexPro = codex.tiers.find((t) => t.id === 'pro');
  assert.ok(codexPlus?.windows.some((w) => Array.isArray(w.speedMultipliers) && w.speedMultipliers.length >= 2));
  assert.equal(codexPro?.windows.some((w) => w.windowKey === 'five_hour'), false);
  assert.ok(codexPro?.waivedWindows?.includes('five_hour'));
});

test('validateCatalog rejects malformed provider entries', async () => {
  const { data, validateCatalog } = await loadCatalogAndValidator();
  const badUrl = structuredClone(data);
  badUrl.providers[0].usageUrl = 'http://insecure.example.com';
  assert.equal(validateCatalog(badUrl).ok, false);

  const badWindow = structuredClone(data);
  badWindow.providers[0].tiers[0].windows[0].windowType = 'unknown_window';
  assert.equal(validateCatalog(badWindow).ok, false);

  const badRollover = structuredClone(data);
  badRollover.providers[0].tiers[0].windows[0].rolloverMonths = -1;
  assert.equal(validateCatalog(badRollover).ok, false);

  const malformedHttpsUrl = structuredClone(data);
  malformedHttpsUrl.providers[0].usageUrl = 'https://';
  assert.equal(validateCatalog(malformedHttpsUrl).ok, false);
});

test('validateCatalog enforces additionalProperties: false across all object levels', async () => {
  const { data, validateCatalog } = await loadCatalogAndValidator();

  const extraRoot = structuredClone(data);
  extraRoot.unexpected = true;
  assert.equal(validateCatalog(extraRoot).ok, false);

  const extraProvider = structuredClone(data);
  extraProvider.providers[0].extraField = 1;
  assert.equal(validateCatalog(extraProvider).ok, false);

  const extraTier = structuredClone(data);
  extraTier.providers[0].tiers[0].extraField = 'x';
  assert.equal(validateCatalog(extraTier).ok, false);

  const extraWindow = structuredClone(data);
  extraWindow.providers[0].tiers[0].windows[0].extraField = 'y';
  assert.equal(validateCatalog(extraWindow).ok, false);

  const extraSpeed = structuredClone(data);
  const codexPlusWin = extraSpeed.providers
    .find((p) => p.id === 'openai_codex')
    .tiers.find((t) => t.id === 'plus')
    .windows[0];
  codexPlusWin.speedMultipliers[0].extraField = 123;
  assert.equal(validateCatalog(extraSpeed).ok, false);
});

test('validateCatalog validates optional fields, waivedWindows overlap, and finite speedMultipliers', async () => {
  const { data, validateCatalog } = await loadCatalogAndValidator();

  const badBillingUnit = structuredClone(data);
  badBillingUnit.providers[0].tiers[0].billingUnit = 'workspace';
  assert.equal(validateCatalog(badBillingUnit).ok, false);

  const badDow = structuredClone(data);
  badDow.providers[0].tiers[0].windows[0].resetDayOfWeek = 7;
  assert.equal(validateCatalog(badDow).ok, false);

  const badMonthlyCap = structuredClone(data);
  badMonthlyCap.providers[0].tiers[0].windows[0].monthlyCap = -5;
  assert.equal(validateCatalog(badMonthlyCap).ok, false);

  const badNotes = structuredClone(data);
  badNotes.providers[0].sourceNotes = 42;
  assert.equal(validateCatalog(badNotes).ok, false);

  const badTierNotes = structuredClone(data);
  badTierNotes.providers[0].tiers[0].notes = ['not-a-string'];
  assert.equal(validateCatalog(badTierNotes).ok, false);

  const overlappingWaived = structuredClone(data);
  overlappingWaived.providers[0].tiers[0].waivedWindows = ['five_hour'];
  assert.equal(validateCatalog(overlappingWaived).ok, false);

  const dupWaived = structuredClone(data);
  const claudeUltra = dupWaived.providers.find((p) => p.id === 'claude').tiers.find((t) => t.id === 'ultra');
  claudeUltra.waivedWindows = ['five_hour', 'five_hour'];
  assert.equal(validateCatalog(dupWaived).ok, false);

  const nanSpeed = structuredClone(data);
  const codexWin = nanSpeed.providers.find((p) => p.id === 'openai_codex').tiers.find((t) => t.id === 'plus').windows[0];
  codexWin.speedMultipliers[0].maxMultiplier = Number.NaN;
  assert.equal(validateCatalog(nanSpeed).ok, false);

  const infSpeed = structuredClone(data);
  const codexWin2 = infSpeed.providers.find((p) => p.id === 'openai_codex').tiers.find((t) => t.id === 'plus').windows[0];
  codexWin2.speedMultipliers[0].maxMultiplier = Number.POSITIVE_INFINITY;
  assert.equal(validateCatalog(infSpeed).ok, false);

  const blankLabelSpeed = structuredClone(data);
  const codexWin3 = blankLabelSpeed.providers.find((p) => p.id === 'openai_codex').tiers.find((t) => t.id === 'plus').windows[0];
  codexWin3.speedMultipliers[0].label = '   ';
  assert.equal(validateCatalog(blankLabelSpeed).ok, false);
});


