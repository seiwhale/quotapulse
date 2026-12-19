import type { ServerDatabase } from '../db/database.js';
import { buildTeamSummary } from '../routes/teams.js';
import {
  formatWebhookPayload,
  type AlertEvent,
  type WebhookChannelTarget,
  type WebhookChannelType,
} from './webhook-formatter.js';

export interface AlertDispatcherOptions {
  now?: () => number;
  fetchFn?: typeof fetch;
  timeoutMs?: number;
}

export interface DispatchTarget {
  scope: 'team' | 'user';
  targetId: string;
  channelId: string;
  channel: WebhookChannelTarget;
}

export interface DispatchResult {
  delivered: boolean;
  skipped: boolean;
  dedupKey: string;
  httpStatus?: number;
  error?: string;
}

export interface EvaluationResult {
  evaluatedAt: string;
  triggered: number;
  delivered: number;
  deduplicated: number;
  failed: number;
  events: AlertEvent[];
}

interface ParsedAlertConfig {
  resetSoonMinutes?: number;
  antiWasteMinutes?: number;
  antiWasteMinRemainingPercent?: number;
  thresholdWarningPercent?: number;
  thresholdCriticalPercent?: number;
  muted?: boolean;
  enableResetRecovery?: boolean;
  enableAntiWaste?: boolean;
  quietHours?: { startHour: number; endHour: number; timezone?: string } | null;
}

function isInQuietHours(
  quietHours: ParsedAlertConfig['quietHours'],
  nowMs: number,
): boolean {
  if (!quietHours) return false;
  let hour: number;
  try {
    const formatter = new Intl.DateTimeFormat('en-US', {
      hour: 'numeric',
      hourCycle: 'h23',
      timeZone: quietHours.timezone ?? 'UTC',
    });
    hour = Number.parseInt(formatter.format(new Date(nowMs)), 10);
  } catch {
    hour = new Date(nowMs).getUTCHours();
  }
  const { startHour, endHour } = quietHours;
  if (startHour === endHour) return false;
  if (startHour < endHour) {
    return hour >= startHour && hour < endHour;
  }
  return hour >= startHour || hour < endHour;
}

function parseAlertConfig(raw: string | null): ParsedAlertConfig {
  if (!raw) return {};
  try {
    return JSON.parse(raw) as ParsedAlertConfig;
  } catch {
    return {};
  }
}

interface TeamWebhookRow {
  id: string;
  workspace_id: string;
  channel_type: WebhookChannelType;
  url: string;
  events_json: string | null;
}

interface UserChannelRow {
  id: string;
  user_id: string;
  channel_type: WebhookChannelType;
  url: string;
  topic: string | null;
  headers_json: string | null;
}

export class AlertDispatcher {
  private readonly db: ServerDatabase;
  private readonly now: () => number;
  private readonly fetchFn: typeof fetch;
  private readonly timeoutMs: number;
  private readonly inFlight = new Set<string>();
  private readonly findDeliveryStmt: ReturnType<ServerDatabase['prepare']>;
  private readonly upsertDeliveryStmt: ReturnType<ServerDatabase['prepare']>;

  constructor(db: ServerDatabase, opts: AlertDispatcherOptions = {}) {
    this.db = db;
    this.now = opts.now ?? (() => Date.now());
    this.fetchFn = opts.fetchFn ?? globalThis.fetch;
    this.timeoutMs = opts.timeoutMs ?? 10_000;
    this.findDeliveryStmt = db.prepare('SELECT status FROM alert_deliveries WHERE dedup_key = ?');
    this.upsertDeliveryStmt = db.prepare(`
      INSERT INTO alert_deliveries (
        dedup_key, scope, target_id, channel_id, channel_type, event_type,
        status, http_status, error_message, sent_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(dedup_key) DO UPDATE SET
        status = excluded.status,
        http_status = excluded.http_status,
        error_message = excluded.error_message,
        sent_at = excluded.sent_at
    `);
  }

  async dispatch(target: DispatchTarget, event: AlertEvent): Promise<DispatchResult> {
    const deliveryKey = `${event.dedupKey}::${target.channelId}`;
    if (this.inFlight.has(deliveryKey)) {
      return { delivered: false, skipped: true, dedupKey: deliveryKey };
    }
    const existing = this.findDeliveryStmt.get(deliveryKey) as { status: string } | undefined;
    if (existing?.status === 'sent') {
      return { delivered: false, skipped: true, dedupKey: deliveryKey };
    }

    this.inFlight.add(deliveryKey);
    const formatted = formatWebhookPayload(target.channel, event);
    const nowIso = new Date(this.now()).toISOString();

    try {
      const response = await this.fetchFn(formatted.url, {
        method: formatted.method,
        headers: formatted.headers,
        body: formatted.rawBody,
        signal: AbortSignal.timeout(this.timeoutMs),
      });
      const ok = response.ok;
      this.upsertDeliveryStmt.run(
        deliveryKey,
        target.scope,
        target.targetId,
        target.channelId,
        target.channel.type,
        event.eventType,
        ok ? 'sent' : 'failed',
        response.status,
        ok ? null : `HTTP ${response.status}`,
        nowIso,
      );
      return {
        delivered: ok,
        skipped: false,
        dedupKey: deliveryKey,
        httpStatus: response.status,
        error: ok ? undefined : `HTTP ${response.status}`,
      };
    } catch (err) {
      const message = err instanceof Error ? err.message : String(err);
      this.upsertDeliveryStmt.run(
        deliveryKey,
        target.scope,
        target.targetId,
        target.channelId,
        target.channel.type,
        event.eventType,
        'failed',
        null,
        message,
        nowIso,
      );
      return { delivered: false, skipped: false, dedupKey: deliveryKey, error: message };
    } finally {
      this.inFlight.delete(deliveryKey);
    }
  }

  async evaluateAll(scope?: { userId?: string; workspaceId?: string }): Promise<EvaluationResult> {
    const nowMs = this.now();
    const nowIso = new Date(nowMs).toISOString();
    const result: EvaluationResult = {
      evaluatedAt: nowIso,
      triggered: 0,
      delivered: 0,
      deduplicated: 0,
      failed: 0,
      events: [],
    };

    await this.evaluateTeams(nowMs, nowIso, result, scope);
    if (!scope?.workspaceId) {
      await this.evaluatePersonalAlerts(nowMs, nowIso, result, scope?.userId);
    }
    return result;
  }

  private async evaluateTeams(
    _nowMs: number,
    nowIso: string,
    result: EvaluationResult,
    scope?: { userId?: string; workspaceId?: string },
  ): Promise<void> {
    const monthBucket = nowIso.slice(0, 7);
    let workspaceIds: string[];

    if (scope?.workspaceId) {
      workspaceIds = [scope.workspaceId];
    } else if (scope?.userId) {
      const rows = this.db
        .prepare('SELECT workspace_id FROM team_members WHERE user_id = ?')
        .all(scope.userId) as Array<{ workspace_id: string }>;
      workspaceIds = rows.map((r) => r.workspace_id);
    } else {
      const rows = this.db.prepare('SELECT id FROM team_workspaces').all() as Array<{ id: string }>;
      workspaceIds = rows.map((r) => r.id);
    }

    const webhooksStmt = this.db.prepare(`
      SELECT id, workspace_id, channel_type, url, events_json
      FROM team_webhooks
      WHERE workspace_id = ? AND enabled = 1
    `);

    for (const workspaceId of workspaceIds) {
      const summary = buildTeamSummary(this.db, workspaceId, { role: 'readonly' });
      if (!summary || summary.aggregate.budgetUsedPercent === null) continue;

      const pct = summary.aggregate.budgetUsedPercent;
      let eventType: AlertEvent['eventType'] | null = null;
      let threshold = 0;
      let severity: AlertEvent['severity'] = 'warning';

      if (pct >= 100) {
        eventType = 'budget_threshold_100';
        threshold = 100;
        severity = 'critical';
      } else if (pct >= 90) {
        eventType = 'budget_threshold_90';
        threshold = 90;
        severity = 'critical';
      } else if (pct >= 75) {
        eventType = 'budget_threshold_75';
        threshold = 75;
        severity = 'warning';
      }
      if (!eventType) continue;

      const event: AlertEvent = {
        eventType,
        severity,
        title: `Team Budget ${threshold}% Reached`,
        message: `${summary.workspace.name} has used $${summary.aggregate.totalSpendUsd.toFixed(2)} of $${summary.workspace.monthlyBudgetUsd.toFixed(2)} (${pct.toFixed(1)}%) monthly budget.`,
        dedupKey: `team:${workspaceId}:budget:${threshold}:${monthBucket}`,
        occurredAt: nowIso,
        workspaceId,
        workspaceName: summary.workspace.name,
        usedUsd: summary.aggregate.totalSpendUsd,
        budgetUsd: summary.workspace.monthlyBudgetUsd,
        usedPercent: pct,
      };
      result.triggered += 1;
      result.events.push(event);

      const webhooks = webhooksStmt.all(workspaceId) as unknown as TeamWebhookRow[];
      for (const wh of webhooks) {
        if (wh.events_json) {
          const allowed = JSON.parse(wh.events_json) as string[];
          if (allowed.length > 0 && !allowed.includes(event.eventType)) continue;
        }
        const res = await this.dispatch(
          {
            scope: 'team',
            targetId: workspaceId,
            channelId: wh.id,
            channel: { type: wh.channel_type, url: wh.url },
          },
          event,
        );
        if (res.skipped) result.deduplicated += 1;
        else if (res.delivered) result.delivered += 1;
        else result.failed += 1;
      }
    }
  }

  private async evaluatePersonalAlerts(
    nowMs: number,
    nowIso: string,
    result: EvaluationResult,
    userIdFilter?: string,
  ): Promise<void> {
    const channelRows = (
      userIdFilter
        ? this.db
            .prepare(
              'SELECT id, user_id, channel_type, url, topic, headers_json FROM alert_channels WHERE user_id = ? AND enabled = 1',
            )
            .all(userIdFilter)
        : this.db
            .prepare('SELECT id, user_id, channel_type, url, topic, headers_json FROM alert_channels WHERE enabled = 1')
            .all()
    ) as unknown as UserChannelRow[];

    const channelsByUser = new Map<string, UserChannelRow[]>();
    for (const ch of channelRows) {
      const list = channelsByUser.get(ch.user_id) ?? [];
      list.push(ch);
      channelsByUser.set(ch.user_id, list);
    }

    const subsStmt = this.db.prepare(
      'SELECT id, provider_id, tier_id, custom_label, alert_config_json FROM subscriptions WHERE user_id = ? AND deleted = 0',
    );
    const winsStmt = this.db.prepare(`
      SELECT window_key, used_percent, resets_at, is_stale, rollover_months
      FROM quota_windows
      WHERE user_id = ? AND subscription_id = ?
    `);

    for (const [userId, channels] of channelsByUser.entries()) {
      const subs = subsStmt.all(userId) as Array<{
        id: string;
        provider_id: string;
        tier_id: string;
        custom_label: string | null;
        alert_config_json: string | null;
      }>;

      for (const sub of subs) {
        const cfg = parseAlertConfig(sub.alert_config_json);
        if (cfg.muted) continue;
        if (isInQuietHours(cfg.quietHours, nowMs)) continue;

        const label = sub.custom_label || `${sub.provider_id} (${sub.tier_id})`;
        const warnPct = cfg.thresholdWarningPercent ?? 75;
        const critPct = cfg.thresholdCriticalPercent ?? 90;
        const resetSoonMin = cfg.resetSoonMinutes ?? 15;
        const antiWasteMin = cfg.antiWasteMinutes ?? 45;
        const antiWasteMinRem = cfg.antiWasteMinRemainingPercent ?? 30;

        const wins = winsStmt.all(userId, sub.id) as Array<{
          window_key: string;
          used_percent: number | null;
          resets_at: string | null;
          is_stale: number;
          rollover_months: number;
        }>;

        for (const win of wins) {
          if (win.is_stale === 1 || win.used_percent === null) continue;
          const pending: AlertEvent[] = [];
          const bucket = win.resets_at ?? nowIso.slice(0, 10);

          // 1. Usage threshold (75% / 90% / 100%)
          if (win.used_percent >= 100) {
            pending.push({
              eventType: 'quota_threshold_100',
              severity: 'critical',
              title: `${label} ${win.window_key} Quota Exhausted`,
              message: `${label} reached 100% usage on ${win.window_key} window.`,
              dedupKey: `user:${userId}:sub:${sub.id}:win:${win.window_key}:threshold:100:${bucket}`,
              occurredAt: nowIso,
              providerId: sub.provider_id,
              subscriptionId: sub.id,
              windowKey: win.window_key,
              usedPercent: win.used_percent,
              resetsAt: win.resets_at,
            });
          } else if (win.used_percent >= critPct) {
            pending.push({
              eventType: 'quota_threshold_90',
              severity: 'critical',
              title: `${label} ${win.window_key} Critical (${win.used_percent.toFixed(0)}%)`,
              message: `${label} reached ${win.used_percent.toFixed(1)}% usage on ${win.window_key} window.`,
              dedupKey: `user:${userId}:sub:${sub.id}:win:${win.window_key}:threshold:90:${bucket}`,
              occurredAt: nowIso,
              providerId: sub.provider_id,
              subscriptionId: sub.id,
              windowKey: win.window_key,
              usedPercent: win.used_percent,
              resetsAt: win.resets_at,
            });
          } else if (win.used_percent >= warnPct) {
            pending.push({
              eventType: 'quota_threshold_75',
              severity: 'warning',
              title: `${label} ${win.window_key} Warning (${win.used_percent.toFixed(0)}%)`,
              message: `${label} reached ${win.used_percent.toFixed(1)}% usage on ${win.window_key} window.`,
              dedupKey: `user:${userId}:sub:${sub.id}:win:${win.window_key}:threshold:75:${bucket}`,
              occurredAt: nowIso,
              providerId: sub.provider_id,
              subscriptionId: sub.id,
              windowKey: win.window_key,
              usedPercent: win.used_percent,
              resetsAt: win.resets_at,
            });
          }

          if (win.resets_at) {
            const msUntilReset = Date.parse(win.resets_at) - nowMs;

            // 2. Reset recovery (high-water >= 80%)
            if (cfg.enableResetRecovery !== false && win.used_percent >= 80) {
              if (msUntilReset > 0 && msUntilReset <= resetSoonMin * 60_000) {
                const mins = Math.max(1, Math.round(msUntilReset / 60_000));
                pending.push({
                  eventType: 'reset_recovery',
                  severity: 'info',
                  title: `${label} Resets in ${mins}m`,
                  message: `${label} (${win.window_key}) will recover in ${mins} minute(s).`,
                  dedupKey: `user:${userId}:sub:${sub.id}:win:${win.window_key}:reset_soon:${win.resets_at}`,
                  occurredAt: nowIso,
                  providerId: sub.provider_id,
                  subscriptionId: sub.id,
                  windowKey: win.window_key,
                  usedPercent: win.used_percent,
                  resetsAt: win.resets_at,
                });
              } else if (msUntilReset <= 0 && msUntilReset >= -15 * 60_000) {
                pending.push({
                  eventType: 'reset_recovery',
                  severity: 'info',
                  title: `${label} Quota Recovered`,
                  message: `${label} (${win.window_key}) has just reset and is ready to use.`,
                  dedupKey: `user:${userId}:sub:${sub.id}:win:${win.window_key}:reset_done:${win.resets_at}`,
                  occurredAt: nowIso,
                  providerId: sub.provider_id,
                  subscriptionId: sub.id,
                  windowKey: win.window_key,
                  usedPercent: win.used_percent,
                  resetsAt: win.resets_at,
                });
              }
            }

            // 3. Anti-waste (skip rollover windows)
            const remainingPercent = Math.max(0, 100 - win.used_percent);
            if (
              cfg.enableAntiWaste !== false &&
              win.rollover_months === 0 &&
              msUntilReset > 0 &&
              msUntilReset <= antiWasteMin * 60_000 &&
              remainingPercent >= antiWasteMinRem
            ) {
              const mins = Math.max(1, Math.round(msUntilReset / 60_000));
              pending.push({
                eventType: 'anti_waste',
                severity: 'info',
                title: `${label}: ${remainingPercent.toFixed(0)}% Expiring in ${mins}m`,
                message: `${label} (${win.window_key}) still has ${remainingPercent.toFixed(1)}% unused quota expiring in ${mins} minute(s).`,
                dedupKey: `user:${userId}:sub:${sub.id}:win:${win.window_key}:anti_waste:${win.resets_at}`,
                occurredAt: nowIso,
                providerId: sub.provider_id,
                subscriptionId: sub.id,
                windowKey: win.window_key,
                usedPercent: win.used_percent,
                remainingPercent,
                resetsAt: win.resets_at,
              });
            }
          }

          for (const event of pending) {
            result.triggered += 1;
            result.events.push(event);
            for (const ch of channels) {
              const headers = ch.headers_json ? (JSON.parse(ch.headers_json) as Record<string, string>) : undefined;
              const res = await this.dispatch(
                {
                  scope: 'user',
                  targetId: userId,
                  channelId: ch.id,
                  channel: { type: ch.channel_type, url: ch.url, topic: ch.topic, headers },
                },
                event,
              );
              if (res.skipped) result.deduplicated += 1;
              else if (res.delivered) result.delivered += 1;
              else result.failed += 1;
            }
          }
        }
      }
    }
  }
}
