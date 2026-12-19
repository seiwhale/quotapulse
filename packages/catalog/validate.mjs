import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const WINDOW_TYPES = new Set([
  'rolling_from_first_use',
  'fixed_weekly_anchor',
  'daily_utc',
  'monthly_calendar_first',
  'monthly_billing_day',
]);

export const PROVENANCE_SOURCES = new Set([
  'official_cli',
  'official_api',
  'browser_ext',
  'manual_clock',
]);

export const CATEGORIES = new Set(['frontier', 'coding_ide', 'general_agent']);

export const UNITS = new Set([
  'percent',
  'credits',
  'usd',
  'messages',
  'tasks',
  'acu',
  'uploads',
]);

export const BILLING_UNITS = new Set(['account', 'seat', 'contract']);

const ROOT_KEYS = new Set(['schemaVersion', 'updatedAt', 'providers']);
const PROVIDER_KEYS = new Set(['id', 'name', 'category', 'usageUrl', 'supportedSources', 'sourceNotes', 'tiers']);
const TIER_KEYS = new Set(['id', 'name', 'monthlyPriceUsd', 'currency', 'billingUnit', 'waivedWindows', 'notes', 'windows']);
const WINDOW_KEYS = new Set([
  'windowKey',
  'windowType',
  'durationHours',
  'resetUtcHour',
  'resetDayOfWeek',
  'rolloverMonths',
  'unit',
  'includedAmount',
  'monthlyCap',
  'speedMultipliers',
  'notes',
]);
const SPEED_MULTIPLIER_KEYS = new Set(['label', 'minMultiplier', 'maxMultiplier']);

const ID_RE = /^[a-z0-9_]+$/;
const CURRENCY_RE = /^[A-Z]{3}$/;
const SEMVER_RE = /^\d+\.\d+\.\d+$/;
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

function checkAllowedKeys(obj, allowed, ctx, errors) {
  for (const key of Object.keys(obj)) {
    if (!allowed.has(key)) {
      errors.push(`${ctx}: unexpected property "${key}"`);
    }
  }
}

function isValidHttpsUrl(value) {
  if (typeof value !== 'string') return false;
  try {
    const parsed = new URL(value);
    return parsed.protocol === 'https:' && parsed.hostname.length > 0;
  } catch {
    return false;
  }
}

function validateWindow(win, ctx, errors) {
  if (!win || typeof win !== 'object' || Array.isArray(win)) {
    errors.push(`${ctx}: window must be an object`);
    return;
  }
  checkAllowedKeys(win, WINDOW_KEYS, ctx, errors);
  if (typeof win.windowKey !== 'string' || !ID_RE.test(win.windowKey)) {
    errors.push(`${ctx}: invalid windowKey`);
  }
  if (!WINDOW_TYPES.has(win.windowType)) {
    errors.push(`${ctx}: invalid windowType "${win.windowType}"`);
  }
  if (win.windowType === 'rolling_from_first_use') {
    if (typeof win.durationHours !== 'number' || !Number.isFinite(win.durationHours) || win.durationHours <= 0) {
      errors.push(`${ctx}: rolling_from_first_use requires positive durationHours`);
    }
  } else if (win.durationHours !== undefined) {
    if (typeof win.durationHours !== 'number' || !Number.isFinite(win.durationHours) || win.durationHours <= 0) {
      errors.push(`${ctx}: durationHours must be a positive number`);
    }
  }
  if (win.resetUtcHour !== undefined) {
    if (!Number.isInteger(win.resetUtcHour) || win.resetUtcHour < 0 || win.resetUtcHour > 23) {
      errors.push(`${ctx}: resetUtcHour must be an integer 0..23`);
    }
  }
  if (win.resetDayOfWeek !== undefined) {
    if (!Number.isInteger(win.resetDayOfWeek) || win.resetDayOfWeek < 0 || win.resetDayOfWeek > 6) {
      errors.push(`${ctx}: resetDayOfWeek must be an integer 0..6 (0 = Sunday .. 6 = Saturday)`);
    }
  }
  if (!Number.isInteger(win.rolloverMonths) || win.rolloverMonths < 0) {
    errors.push(`${ctx}: rolloverMonths must be an integer >= 0`);
  }
  if (!UNITS.has(win.unit)) {
    errors.push(`${ctx}: invalid unit "${win.unit}"`);
  }
  if (win.includedAmount !== undefined && (typeof win.includedAmount !== 'number' || !Number.isFinite(win.includedAmount) || win.includedAmount < 0)) {
    errors.push(`${ctx}: includedAmount must be a finite number >= 0`);
  }
  if (win.monthlyCap !== undefined && (typeof win.monthlyCap !== 'number' || !Number.isFinite(win.monthlyCap) || win.monthlyCap < 0)) {
    errors.push(`${ctx}: monthlyCap must be a finite number >= 0`);
  }
  if (win.notes !== undefined && typeof win.notes !== 'string') {
    errors.push(`${ctx}: notes must be a string`);
  }
  if (win.speedMultipliers !== undefined) {
    if (!Array.isArray(win.speedMultipliers) || win.speedMultipliers.length === 0) {
      errors.push(`${ctx}: speedMultipliers must be a non-empty array`);
    } else {
      win.speedMultipliers.forEach((sm, smIdx) => {
        const smCtx = `${ctx}.speedMultipliers[${smIdx}]`;
        if (!sm || typeof sm !== 'object' || Array.isArray(sm)) {
          errors.push(`${smCtx}: speedMultiplier must be an object`);
          return;
        }
        checkAllowedKeys(sm, SPEED_MULTIPLIER_KEYS, smCtx, errors);
        if (
          typeof sm.label !== 'string' ||
          sm.label.trim().length === 0 ||
          typeof sm.minMultiplier !== 'number' ||
          !Number.isFinite(sm.minMultiplier) ||
          typeof sm.maxMultiplier !== 'number' ||
          !Number.isFinite(sm.maxMultiplier) ||
          sm.minMultiplier <= 0 ||
          sm.maxMultiplier < sm.minMultiplier
        ) {
          errors.push(`${smCtx}: invalid speedMultiplier entry`);
        }
      });
    }
  }
}

function validateTier(tier, ctx, errors) {
  if (!tier || typeof tier !== 'object' || Array.isArray(tier)) {
    errors.push(`${ctx}: tier must be an object`);
    return;
  }
  checkAllowedKeys(tier, TIER_KEYS, ctx, errors);
  if (typeof tier.id !== 'string' || !ID_RE.test(tier.id)) {
    errors.push(`${ctx}: invalid tier id`);
  }
  if (typeof tier.name !== 'string' || tier.name.trim().length === 0) {
    errors.push(`${ctx}: tier name is required`);
  }
  if (tier.monthlyPriceUsd !== null && (typeof tier.monthlyPriceUsd !== 'number' || !Number.isFinite(tier.monthlyPriceUsd) || tier.monthlyPriceUsd < 0)) {
    errors.push(`${ctx}: monthlyPriceUsd must be null or a finite number >= 0`);
  }
  if (typeof tier.currency !== 'string' || !CURRENCY_RE.test(tier.currency)) {
    errors.push(`${ctx}: currency must be a 3-letter uppercase ISO code`);
  }
  if (tier.billingUnit !== undefined && !BILLING_UNITS.has(tier.billingUnit)) {
    errors.push(`${ctx}: invalid billingUnit "${tier.billingUnit}"`);
  }
  if (tier.notes !== undefined && typeof tier.notes !== 'string') {
    errors.push(`${ctx}: notes must be a string`);
  }
  const seenKeys = new Set();
  if (!Array.isArray(tier.windows) || tier.windows.length === 0) {
    errors.push(`${ctx}: windows must be a non-empty array`);
  } else {
    tier.windows.forEach((w, idx) => {
      const wCtx = `${ctx}.windows[${idx}]`;
      validateWindow(w, wCtx, errors);
      if (w && typeof w.windowKey === 'string') {
        if (seenKeys.has(w.windowKey)) {
          errors.push(`${wCtx}: duplicate windowKey "${w.windowKey}"`);
        }
        seenKeys.add(w.windowKey);
      }
    });
  }
  if (tier.waivedWindows !== undefined) {
    if (!Array.isArray(tier.waivedWindows)) {
      errors.push(`${ctx}: waivedWindows must be an array`);
    } else {
      const seenWaived = new Set();
      for (const wk of tier.waivedWindows) {
        if (typeof wk !== 'string' || !ID_RE.test(wk)) {
          errors.push(`${ctx}: invalid waivedWindow "${wk}"`);
          continue;
        }
        if (seenWaived.has(wk)) {
          errors.push(`${ctx}: duplicate waivedWindow "${wk}"`);
        }
        if (seenKeys.has(wk)) {
          errors.push(`${ctx}: waivedWindow "${wk}" overlaps with active tier.windows`);
        }
        seenWaived.add(wk);
      }
    }
  }
}

function validateProvider(provider, idx, errors) {
  const ctx = `providers[${idx}]`;
  if (!provider || typeof provider !== 'object' || Array.isArray(provider)) {
    errors.push(`${ctx}: provider must be an object`);
    return;
  }
  const label = typeof provider.id === 'string' && provider.id ? provider.id : ctx;
  checkAllowedKeys(provider, PROVIDER_KEYS, label, errors);
  if (typeof provider.id !== 'string' || !ID_RE.test(provider.id)) {
    errors.push(`${label}: invalid provider id`);
  }
  if (typeof provider.name !== 'string' || provider.name.trim().length === 0) {
    errors.push(`${label}: provider name is required`);
  }
  if (!CATEGORIES.has(provider.category)) {
    errors.push(`${label}: invalid category "${provider.category}"`);
  }
  if (!isValidHttpsUrl(provider.usageUrl)) {
    errors.push(`${label}: usageUrl must be a valid https:// URL`);
  }
  if (provider.sourceNotes !== undefined && typeof provider.sourceNotes !== 'string') {
    errors.push(`${label}: sourceNotes must be a string`);
  }
  if (!Array.isArray(provider.supportedSources) || provider.supportedSources.length === 0) {
    errors.push(`${label}: supportedSources must be a non-empty array`);
  } else {
    const seenSrc = new Set();
    for (const src of provider.supportedSources) {
      if (!PROVENANCE_SOURCES.has(src)) {
        errors.push(`${label}: invalid source "${src}"`);
      }
      if (seenSrc.has(src)) {
        errors.push(`${label}: duplicate source "${src}"`);
      }
      seenSrc.add(src);
    }
  }
  if (!Array.isArray(provider.tiers) || provider.tiers.length === 0) {
    errors.push(`${label}: tiers must be a non-empty array`);
  } else {
    const seenTiers = new Set();
    provider.tiers.forEach((t, tIdx) => {
      validateTier(t, `${label}.tiers[${tIdx}]`, errors);
      if (t && typeof t.id === 'string') {
        if (seenTiers.has(t.id)) {
          errors.push(`${label}: duplicate tier id "${t.id}"`);
        }
        seenTiers.add(t.id);
      }
    });
  }
}

export function validateCatalog(catalog) {
  const errors = [];
  if (!catalog || typeof catalog !== 'object' || Array.isArray(catalog)) {
    return { ok: false, errors: ['catalog must be a JSON object'] };
  }
  checkAllowedKeys(catalog, ROOT_KEYS, 'root', errors);
  if (typeof catalog.schemaVersion !== 'string' || !SEMVER_RE.test(catalog.schemaVersion)) {
    errors.push('schemaVersion must be a semver string');
  }
  if (typeof catalog.updatedAt !== 'string' || !DATE_RE.test(catalog.updatedAt)) {
    errors.push('updatedAt must be YYYY-MM-DD');
  }
  if (!Array.isArray(catalog.providers) || catalog.providers.length === 0) {
    errors.push('providers must be a non-empty array');
  } else {
    const seenIds = new Set();
    catalog.providers.forEach((p, idx) => {
      validateProvider(p, idx, errors);
      if (p && typeof p.id === 'string') {
        if (seenIds.has(p.id)) {
          errors.push(`duplicate provider id "${p.id}"`);
        }
        seenIds.add(p.id);
      }
    });
  }
  return { ok: errors.length === 0, errors };
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url));
if (isMain) {
  const catalogPath = path.join(path.dirname(fileURLToPath(import.meta.url)), 'providers.json');
  const data = JSON.parse(fs.readFileSync(catalogPath, 'utf8'));
  const result = validateCatalog(data);
  if (!result.ok) {
    console.error('Catalog validation failed:', result.errors);
    process.exit(1);
  }
  console.log(`Catalog valid: ${data.providers.length} providers (schema v${data.schemaVersion}, updated ${data.updatedAt})`);
}

