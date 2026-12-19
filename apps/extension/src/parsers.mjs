export const DEFAULT_LOOPBACK_PORT = 47821;

export const FORBIDDEN_KEY_PATTERN =
  /token|cookie|apikey|api_key|sessionkey|session_key|password|prompt|secret|authorization/i;

export const PROVIDER_SITES = Object.freeze([
  {
    id: 'claude',
    label: 'Claude / Claude Code',
    origin: 'https://claude.ai/*',
    usageUrl: 'https://claude.ai/settings/usage',
  },
  {
    id: 'openai_codex',
    label: 'ChatGPT / Codex',
    origin: 'https://chatgpt.com/*',
    usageUrl: 'https://chatgpt.com/codex/settings/usage',
  },
  {
    id: 'grok_build',
    label: 'Grok Build',
    origin: 'https://grok.com/*',
    usageUrl: 'https://grok.com/dashboard/usage',
  },
  {
    id: 'google_gemini',
    label: 'Google Gemini',
    origin: 'https://gemini.google.com/*',
    usageUrl: 'https://gemini.google.com/',
  },
  {
    id: 'manus',
    label: 'Manus',
    origin: 'https://manus.im/*',
    usageUrl: 'https://manus.im/',
  },
  {
    id: 'lovable',
    label: 'Lovable',
    origin: 'https://lovable.dev/*',
    usageUrl: 'https://lovable.dev/',
  },
]);

export function detectProviderFromUrl(url) {
  if (typeof url !== 'string' || url.trim() === '') return null;
  let parsed;
  try {
    parsed = new URL(url.trim());
  } catch {
    return null;
  }
  if (parsed.protocol !== 'https:') return null;

  const host = parsed.hostname.toLowerCase();
  const pathname = parsed.pathname.toLowerCase();

  if (host === 'claude.ai' && /^\/settings\/usage(\/|$)/.test(pathname)) {
    return 'claude';
  }
  if (host === 'chatgpt.com' && /^\/codex\/settings\/usage(\/|$)/.test(pathname)) {
    return 'openai_codex';
  }
  if (host === 'grok.com' && /^\/dashboard\/usage(\/|$)/.test(pathname)) {
    return 'grok_build';
  }
  if (host === 'gemini.google.com') return 'google_gemini';
  if (host === 'manus.im') return 'manus';
  if (host === 'lovable.dev') return 'lovable';
  return null;
}

export function buildLoopbackIngestUrl(portInput) {
  const raw = typeof portInput === 'string' ? portInput.trim() : portInput;
  if (typeof raw === 'string' && !/^\d{1,5}$/.test(raw)) {
    throw new RangeError('Loopback port must be an integer between 1 and 65535');
  }
  const port = Number(raw);
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    throw new RangeError('Loopback port must be an integer between 1 and 65535');
  }
  const url = new URL(`http://127.0.0.1:${port}/ingest/extension`);
  if (
    url.protocol !== 'http:' ||
    url.hostname !== '127.0.0.1' ||
    url.pathname !== '/ingest/extension'
  ) {
    throw new Error('Loopback ingest URL invariant violated');
  }
  return url.toString();
}

export function assertNoForbiddenKeys(value, currentPath = '', seen = new Set()) {
  if (value === null || value === undefined || typeof value !== 'object') return;
  if (seen.has(value)) return;
  seen.add(value);
  if (Array.isArray(value)) {
    for (let i = 0; i < value.length; i += 1) {
      assertNoForbiddenKeys(value[i], `${currentPath}[${i}]`, seen);
    }
    return;
  }
  for (const [key, nested] of Object.entries(value)) {
    const nextPath = currentPath ? `${currentPath}.${key}` : key;
    if (FORBIDDEN_KEY_PATTERN.test(key)) {
      throw new Error(`Forbidden sensitive key "${key}" detected at "${nextPath}"`);
    }
    assertNoForbiddenKeys(nested, nextPath, seen);
  }
}

const MONTHS = Object.freeze({
  jan: 0, january: 0, feb: 1, february: 1, mar: 2, march: 2,
  apr: 3, april: 3, may: 4, jun: 5, june: 5, jul: 6, july: 6,
  aug: 7, august: 7, sep: 8, sept: 8, september: 8,
  oct: 9, october: 9, nov: 10, november: 10, dec: 11, december: 11,
});

const WEEKDAYS = Object.freeze({
  sun: 0, sunday: 0, mon: 1, monday: 1, tue: 2, tues: 2, tuesday: 2,
  wed: 3, wednesday: 3, thu: 4, thur: 4, thurs: 4, thursday: 4,
  fri: 5, friday: 5, sat: 6, saturday: 6,
});

function parseClockTime(hourStr, minStr, meridiem) {
  let hour = Number.parseInt(hourStr, 10);
  const minute = minStr ? Number.parseInt(minStr, 10) : 0;
  if (Number.isNaN(hour) || Number.isNaN(minute) || minute < 0 || minute > 59) {
    return null;
  }
  if (meridiem) {
    const m = meridiem.toLowerCase();
    if (hour < 1 || hour > 12) return null;
    if (m === 'am') hour = hour === 12 ? 0 : hour;
    else if (m === 'pm') hour = hour === 12 ? 12 : hour + 12;
  } else if (hour < 0 || hour > 23) {
    return null;
  }
  return { hour, minute };
}

function parseResetTime(line, nowDate) {
  if (!line || !/reset|refresh|renew/i.test(line)) return null;

  // 1. Relative duration: "Resets in 2 hr 15 min", "Resets in 4d 2h", "in 45m"
  const relMatch = line.match(/\bin\s+((?:\d+\s*(?:days?|d|hours?|hrs?|hr|h|minutes?|mins?|min|m|seconds?|secs?|s)(?:\s*(?:,|and)?\s*)?)+)/i);
  if (relMatch) {
    let totalMs = 0;
    const tokenRe = /(\d+)\s*(days?|d|hours?|hrs?|hr|h|minutes?|mins?|min|m|seconds?|secs?|s)\b/gi;
    let m;
    while ((m = tokenRe.exec(relMatch[1])) !== null) {
      const value = Number.parseInt(m[1], 10);
      const unit = m[2].toLowerCase();
      if (unit.startsWith('d')) totalMs += value * 86_400_000;
      else if (unit.startsWith('h')) totalMs += value * 3_600_000;
      else if (unit.startsWith('m')) totalMs += value * 60_000;
      else if (unit.startsWith('s')) totalMs += value * 1_000;
    }
    if (totalMs > 0) {
      return new Date(nowDate.getTime() + totalMs).toISOString();
    }
  }

  // 2. ISO-8601 timestamp: "2026-12-24T00:00:00Z"
  const isoMatch = line.match(/\b(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2})?(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2}))\b/i);
  if (isoMatch) {
    const parsed = new Date(isoMatch[1]);
    if (!Number.isNaN(parsed.getTime())) return parsed.toISOString();
  }

  // 3. Absolute month day: "Resets Dec 24, 2026 00:00 UTC", "Resets Jan 5, 2027"
  const monthMatch = line.match(
    /\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\s+(\d{1,2})\b(?:(?:,?\s+)(\d{4})\b)?(?:(?:\s+at|\s*,)?\s+(\d{1,2})(?::(\d{2})\s*(am|pm)?|\s*(am|pm))\b)?/i,
  );
  if (monthMatch) {
    const month = MONTHS[monthMatch[1].toLowerCase()];
    const day = Number.parseInt(monthMatch[2], 10);
    const hasYear = Boolean(monthMatch[3]);
    const year = hasYear ? Number.parseInt(monthMatch[3], 10) : nowDate.getUTCFullYear();
    const meridiem = monthMatch[6] || monthMatch[7];
    const clock = monthMatch[4]
      ? parseClockTime(monthMatch[4], monthMatch[5], meridiem)
      : { hour: 0, minute: 0 };
    if (clock && day >= 1 && day <= 31) {
      let ts = Date.UTC(year, month, day, clock.hour, clock.minute, 0, 0);
      if (!hasYear && ts < nowDate.getTime() - 43_200_000) {
        ts = Date.UTC(year + 1, month, day, clock.hour, clock.minute, 0, 0);
      }
      return new Date(ts).toISOString();
    }
  }

  // 4. Weekday + time: "Resets Thu 10:00 AM UTC", "Resets Mon 00:00 UTC"
  const dayMatch = line.match(
    /\b(sun(?:day)?|mon(?:day)?|tue(?:s(?:day)?)?|wed(?:nesday)?|thu(?:r(?:s(?:day)?)?)?|fri(?:day)?|sat(?:urday)?)\b(?:(?:\s+at|\s*,)?\s+(\d{1,2})(?::(\d{2})\s*(am|pm)?|\s*(am|pm))\b)?/i,
  );
  if (dayMatch) {
    const targetDow = WEEKDAYS[dayMatch[1].toLowerCase()];
    const meridiem = dayMatch[4] || dayMatch[5];
    const clock = dayMatch[2]
      ? parseClockTime(dayMatch[2], dayMatch[3], meridiem)
      : { hour: 0, minute: 0 };
    if (clock && targetDow !== undefined) {
      const currentDow = nowDate.getUTCDay();
      let daysAhead = (targetDow - currentDow + 7) % 7;
      let ts = Date.UTC(
        nowDate.getUTCFullYear(),
        nowDate.getUTCMonth(),
        nowDate.getUTCDate() + daysAhead,
        clock.hour,
        clock.minute,
        0,
        0,
      );
      if (ts <= nowDate.getTime()) {
        ts = Date.UTC(
          nowDate.getUTCFullYear(),
          nowDate.getUTCMonth(),
          nowDate.getUTCDate() + daysAhead + 7,
          clock.hour,
          clock.minute,
          0,
          0,
        );
      }
      return new Date(ts).toISOString();
    }
  }

  // 5. Daily / tomorrow / time-only: "Resets daily at 00:00 UTC", "Resets at 5:30 PM UTC"
  const timeMatch = line.match(/\b(?:at\s+|resets?\s+)(\d{1,2}):(\d{2})\s*(am|pm)?\b/i);
  if (timeMatch) {
    const clock = parseClockTime(timeMatch[1], timeMatch[2], timeMatch[3]);
    if (clock) {
      const isTomorrow = /\btomorrow\b/i.test(line);
      let dayOffset = isTomorrow ? 1 : 0;
      let ts = Date.UTC(
        nowDate.getUTCFullYear(),
        nowDate.getUTCMonth(),
        nowDate.getUTCDate() + dayOffset,
        clock.hour,
        clock.minute,
        0,
        0,
      );
      if (ts <= nowDate.getTime()) {
        ts = Date.UTC(
          nowDate.getUTCFullYear(),
          nowDate.getUTCMonth(),
          nowDate.getUTCDate() + dayOffset + 1,
          clock.hour,
          clock.minute,
          0,
          0,
        );
      }
      return new Date(ts).toISOString();
    }
  }

  return null;
}

function roundPercent(value) {
  const clamped = Math.max(0, Math.min(100, value));
  return Math.round(clamped * 100) / 100;
}

function parseNumber(raw) {
  return Number.parseFloat(String(raw).replace(/,/g, ''));
}

function extractMetricFromLines(lines) {
  for (const line of lines) {
    // Remaining percentage: "72% remaining" / "72% left" / "Remaining: 72%" / "Left: 30%"
    const remPct =
      line.match(/(\d+(?:\.\d+)?)\s*%\s*(?:remaining|left)\b/i) ||
      line.match(/\b(?:remaining|left)\s*[:=-]?\s*(\d+(?:\.\d+)?)\s*%/i);
    if (remPct) {
      const remaining = parseNumber(remPct[1]);
      if (!Number.isNaN(remaining) && remaining >= 0 && remaining <= 100) {
        return { usedPercent: roundPercent(100 - remaining) };
      }
    }

    // Used percentage: "42% used" / "Used: 42%" / standalone "42%"
    const usedPct =
      line.match(/(\d+(?:\.\d+)?)\s*%(?:\s*(?:used|consumed|utilized)\b)?/i);
    if (usedPct) {
      const used = parseNumber(usedPct[1]);
      if (!Number.isNaN(used) && used >= 0 && used <= 100) {
        return { usedPercent: roundPercent(used) };
      }
    }

    // Credit / task ratios: "180 / 300 credits remaining", "1,400 / 4,000 credits used"
    const ratio = line.match(
      /(\d[\d,]*(?:\.\d+)?)\s*(?:\/|of)\s*(\d[\d,]*(?:\.\d+)?)\s+(?:credits?|tasks?|requests?|messages?|prompts?|units?|runs?)(?:\s+(used|remaining|left))?\b/i,
    );
    if (ratio) {
      const numerator = parseNumber(ratio[1]);
      const total = parseNumber(ratio[2]);
      if (!Number.isNaN(numerator) && !Number.isNaN(total) && total > 0 && numerator >= 0) {
        const isRemaining =
          /\b(remaining|left)\b/i.test(ratio[3] || '') ||
          /\b(remaining|left)\b/i.test(line);
        const usedCredits = isRemaining ? Math.max(0, total - numerator) : numerator;
        return {
          usedPercent: roundPercent((usedCredits / total) * 100),
          usedCredits,
          totalCredits: total,
        };
      }
    }
  }
  return null;
}

const PROVIDER_WINDOW_RULES = Object.freeze({
  claude: [
    { windowKey: 'five_hour', windowType: 'rolling_from_first_use', pattern: /\b(current\s+session|5[\s-]*hour|session\s+(?:usage|limit))\b/i },
    { windowKey: 'weekly', windowType: 'fixed_weekly_anchor', pattern: /\b(weekly(?:\s+(?:limits?|usage|quota))?|all\s+models|7[\s-]*day)\b/i },
  ],
  openai_codex: [
    { windowKey: 'five_hour', windowType: 'rolling_from_first_use', pattern: /\b(5[\s-]*hour|5h\b|current\s+(?:window|session)|session\s+limit)\b/i },
    { windowKey: 'weekly', windowType: 'fixed_weekly_anchor', pattern: /\b(weekly(?:\s+(?:usage|limit|quota))?|7[\s-]*day)\b/i },
  ],
  grok_build: [
    { windowKey: 'weekly', windowType: 'fixed_weekly_anchor', pattern: /\b(weekly(?:\s+(?:usage|limit|quota))?|7[\s-]*day)\b/i },
    { windowKey: 'monthly', windowType: 'monthly_billing_day', pattern: /\b(monthly(?:\s+(?:usage|limit|quota))?|billing\s+cycle)\b/i },
  ],
  google_gemini: [
    { windowKey: 'jules_daily', windowType: 'rolling_from_first_use', pattern: /\bjules\b/i },
    { windowKey: 'code_assist_daily', windowType: 'daily_utc', pattern: /\b(code\s+assist|daily(?:\s+(?:usage|limit|quota))?)\b/i },
    { windowKey: 'five_hour', windowType: 'rolling_from_first_use', pattern: /\b(5[\s-]*hour|current\s+session)\b/i },
    { windowKey: 'weekly', windowType: 'fixed_weekly_anchor', pattern: /\b(weekly(?:\s+(?:usage|limit|quota))?|7[\s-]*day)\b/i },
  ],
  manus: [
    { windowKey: 'daily', windowType: 'daily_utc', pattern: /\b(daily(?:\s+(?:refresh|credits?|usage|limit))?)\b/i },
    { windowKey: 'monthly', windowType: 'monthly_billing_day', pattern: /\b(monthly(?:\s+(?:plan|credits?|usage|limit))?|billing\s+cycle)\b/i },
  ],
  lovable: [
    { windowKey: 'daily', windowType: 'daily_utc', pattern: /\b(daily(?:\s+(?:credits?|usage|limit))?)\b/i },
    { windowKey: 'weekly_sim', windowType: 'fixed_weekly_anchor', pattern: /\b(weekly(?:\s+(?:simulation|credits?|usage|limit))?)\b/i },
    { windowKey: 'monthly', windowType: 'monthly_billing_day', pattern: /\b(monthly(?:\s+(?:credits?|plan|usage|limit))?|billing\s+cycle)\b/i },
  ],
});

export function extractUsageFromText(providerId, pageText, nowIso = new Date().toISOString()) {
  if (typeof providerId !== 'string' || typeof pageText !== 'string') return null;
  const rules = PROVIDER_WINDOW_RULES[providerId];
  if (!rules) return null;

  const trimmed = pageText.trim();
  if (trimmed === '') return null;

  const nowDate = new Date(nowIso);
  if (Number.isNaN(nowDate.getTime())) return null;
  const capturedAt = nowDate.toISOString();

  const lines = trimmed
    .replace(/\r\n?/g, '\n')
    .split('\n')
    .map((line) => line.trim())
    .filter((line) => line.length > 0);

  const sections = [];
  let current = null;
  for (const line of lines) {
    const isResetLine = /^(?:resets?|refresh(?:es)?|renews?)\b/i.test(line);
    const matchedRule = isResetLine
      ? null
      : rules.find((rule) => rule.pattern.test(line));
    if (matchedRule) {
      if (current && current.rule.windowKey === matchedRule.windowKey && current.lines.length < 6) {
        current.lines.push(line);
      } else {
        current = { rule: matchedRule, lines: [line] };
        sections.push(current);
      }
    } else if (current && current.lines.length < 6) {
      current.lines.push(line);
    }
  }

  const seenKeys = new Set();
  const windows = [];
  for (const section of sections) {
    if (seenKeys.has(section.rule.windowKey)) continue;
    const metric = extractMetricFromLines(section.lines);
    if (!metric) continue;

    let resetsAt = null;
    for (const line of section.lines) {
      const candidate = parseResetTime(line, nowDate);
      if (candidate) {
        resetsAt = candidate;
        break;
      }
    }

    const item = {
      windowKey: section.rule.windowKey,
      windowType: section.rule.windowType,
      usedPercent: metric.usedPercent,
      resetsAt,
    };
    if (metric.usedCredits !== undefined && metric.totalCredits !== undefined) {
      item.usedCredits = metric.usedCredits;
      item.totalCredits = metric.totalCredits;
    }

    seenKeys.add(section.rule.windowKey);
    windows.push(item);
  }

  if (windows.length === 0) return null;

  const payload = {
    providerId,
    windows,
    provenance: 'browser_ext',
    capturedAt,
  };
  assertNoForbiddenKeys(payload);
  return payload;
}
