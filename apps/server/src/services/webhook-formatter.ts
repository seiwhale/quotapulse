export type WebhookChannelType =
  | 'slack'
  | 'feishu'
  | 'dingtalk'
  | 'discord'
  | 'generic'
  | 'webhook'
  | 'ntfy'
  | 'gotify'
  | 'fcm'
  | 'apns';

export type AlertEventType =
  | 'budget_threshold_75'
  | 'budget_threshold_90'
  | 'budget_threshold_100'
  | 'quota_threshold_75'
  | 'quota_threshold_90'
  | 'quota_threshold_100'
  | 'reset_recovery'
  | 'anti_waste';

export type AlertSeverity = 'info' | 'warning' | 'critical';

export interface AlertEvent {
  eventType: AlertEventType;
  severity: AlertSeverity;
  title: string;
  message: string;
  dedupKey: string;
  occurredAt: string;
  workspaceId?: string;
  workspaceName?: string;
  providerId?: string;
  subscriptionId?: string;
  windowKey?: string;
  usedPercent?: number;
  remainingPercent?: number;
  usedUsd?: number;
  budgetUsd?: number;
  resetsAt?: string | null;
}

export interface WebhookChannelTarget {
  type: WebhookChannelType;
  url: string;
  topic?: string | null;
  headers?: Record<string, string> | null;
}

export interface FormattedWebhookPayload {
  url: string;
  method: 'POST';
  headers: Record<string, string>;
  body: unknown;
  rawBody: string;
}

export function isValidHttpUrl(value: string): boolean {
  try {
    const parsed = new URL(value);
    return parsed.protocol === 'http:' || parsed.protocol === 'https:';
  } catch {
    return false;
  }
}

function encodeHeaderValue(value: string): string {
  const cleaned = value.replace(/[\r\n]+/g, ' ').trim();
  if (/^[\x20-\x7E]*$/.test(cleaned)) {
    return cleaned;
  }
  return `=?UTF-8?B?${Buffer.from(cleaned, 'utf8').toString('base64')}?=`;
}

function buildDetailLines(event: AlertEvent): string[] {
  const lines: string[] = [];
  if (event.workspaceName) lines.push(`Workspace: ${event.workspaceName}`);
  if (event.providerId) lines.push(`Provider: ${event.providerId}`);
  if (event.windowKey) lines.push(`Window: ${event.windowKey}`);
  if (event.usedPercent !== undefined) lines.push(`Usage: ${event.usedPercent.toFixed(1)}%`);
  if (event.remainingPercent !== undefined) lines.push(`Remaining: ${event.remainingPercent.toFixed(1)}%`);
  if (event.usedUsd !== undefined && event.budgetUsd !== undefined) {
    lines.push(`Budget: $${event.usedUsd.toFixed(2)} / $${event.budgetUsd.toFixed(2)}`);
  }
  if (event.resetsAt) lines.push(`Resets at: ${event.resetsAt}`);
  return lines;
}

function resolveNtfyUrl(baseUrl: string, topic?: string | null): string {
  if (!topic) return baseUrl;
  const trimmed = baseUrl.replace(/\/+$/, '');
  const encodedTopic = encodeURIComponent(topic);
  if (trimmed.endsWith(`/${encodedTopic}`) || trimmed.endsWith(`/${topic}`)) {
    return trimmed;
  }
  return `${trimmed}/${encodedTopic}`;
}

export function formatWebhookPayload(
  channel: WebhookChannelType | WebhookChannelTarget,
  event: AlertEvent,
): FormattedWebhookPayload {
  const target: WebhookChannelTarget =
    typeof channel === 'string' ? { type: channel, url: '' } : channel;
  const customHeaders = target.headers ? { ...target.headers } : {};
  const details = buildDetailLines(event);
  const summaryText = `[${event.severity.toUpperCase()}] ${event.title}: ${event.message}`;

  switch (target.type) {
    case 'slack': {
      const body = {
        text: summaryText,
        blocks: [
          { type: 'header', text: { type: 'plain_text', text: event.title.slice(0, 150) } },
          {
            type: 'section',
            text: {
              type: 'mrkdwn',
              text: details.length > 0 ? `${event.message}\n${details.map((l) => `• ${l}`).join('\n')}` : event.message,
            },
          },
          {
            type: 'context',
            elements: [{ type: 'mrkdwn', text: `QuotaPulse • ${event.eventType} • ${event.occurredAt}` }],
          },
        ],
      };
      return {
        url: target.url,
        method: 'POST',
        headers: { 'content-type': 'application/json', ...customHeaders },
        body,
        rawBody: JSON.stringify(body),
      };
    }

    case 'feishu': {
      const template = event.severity === 'critical' ? 'red' : event.severity === 'warning' ? 'orange' : 'blue';
      const content = details.length > 0 ? `${event.message}\n\n${details.map((l) => `- ${l}`).join('\n')}` : event.message;
      const body = {
        msg_type: 'interactive',
        card: {
          header: {
            template,
            title: { tag: 'plain_text', content: event.title },
          },
          elements: [
            { tag: 'div', text: { tag: 'lark_md', content } },
            { tag: 'note', elements: [{ tag: 'plain_text', content: `QuotaPulse | ${event.eventType} | ${event.occurredAt}` }] },
          ],
        },
      };
      return {
        url: target.url,
        method: 'POST',
        headers: { 'content-type': 'application/json', ...customHeaders },
        body,
        rawBody: JSON.stringify(body),
      };
    }

    case 'dingtalk': {
      const mdLines = [`### ${event.title}`, '', event.message, ...details.map((l) => `- ${l}`), '', `> QuotaPulse · ${event.occurredAt}`];
      const body = {
        msgtype: 'markdown',
        markdown: {
          title: event.title,
          text: mdLines.join('\n'),
        },
      };
      return {
        url: target.url,
        method: 'POST',
        headers: { 'content-type': 'application/json', ...customHeaders },
        body,
        rawBody: JSON.stringify(body),
      };
    }

    default:
      return formatSecondaryChannel(target, event, customHeaders, details, summaryText);
  }
}

function formatSecondaryChannel(
  target: WebhookChannelTarget,
  event: AlertEvent,
  customHeaders: Record<string, string>,
  details: string[],
  summaryText: string,
): FormattedWebhookPayload {
  switch (target.type) {
    case 'discord': {
      const color = event.severity === 'critical' ? 0xe74c3c : event.severity === 'warning' ? 0xf39c12 : 0x3498db;
      const fields = details.map((line) => {
        const idx = line.indexOf(':');
        return {
          name: idx > 0 ? line.slice(0, idx).trim() : 'Detail',
          value: idx > 0 ? line.slice(idx + 1).trim() : line,
          inline: true,
        };
      });
      const body = {
        content: summaryText,
        embeds: [
          {
            title: event.title,
            description: event.message,
            color,
            timestamp: event.occurredAt,
            fields,
            footer: { text: `QuotaPulse • ${event.eventType}` },
          },
        ],
      };
      return {
        url: target.url,
        method: 'POST',
        headers: { 'content-type': 'application/json', ...customHeaders },
        body,
        rawBody: JSON.stringify(body),
      };
    }

    case 'ntfy': {
      const priority = event.severity === 'critical' ? 'urgent' : event.severity === 'warning' ? 'high' : 'default';
      const tagIcon = event.severity === 'critical' ? 'rotating_light' : event.severity === 'warning' ? 'warning' : 'white_check_mark';
      const textBody = details.length > 0 ? `${event.message}\n${details.join('\n')}` : event.message;
      return {
        url: resolveNtfyUrl(target.url, target.topic),
        method: 'POST',
        headers: {
          'content-type': 'text/plain; charset=utf-8',
          Title: encodeHeaderValue(event.title),
          Priority: priority,
          Tags: `${tagIcon},quotapulse`,
          ...customHeaders,
        },
        body: textBody,
        rawBody: textBody,
      };
    }

    case 'gotify': {
      const priority = event.severity === 'critical' ? 8 : event.severity === 'warning' ? 5 : 2;
      const body = {
        title: event.title,
        message: details.length > 0 ? `${event.message}\n${details.join('\n')}` : event.message,
        priority,
        extras: { quotapulse: { eventType: event.eventType, dedupKey: event.dedupKey, occurredAt: event.occurredAt } },
      };
      return {
        url: target.url,
        method: 'POST',
        headers: { 'content-type': 'application/json', ...customHeaders },
        body,
        rawBody: JSON.stringify(body),
      };
    }

    case 'fcm': {
      const body = {
        notification: { title: event.title, body: event.message },
        data: { eventType: event.eventType, severity: event.severity, dedupKey: event.dedupKey, occurredAt: event.occurredAt },
      };
      return {
        url: target.url,
        method: 'POST',
        headers: { 'content-type': 'application/json', ...customHeaders },
        body,
        rawBody: JSON.stringify(body),
      };
    }

    case 'apns': {
      const body = {
        aps: { alert: { title: event.title, body: event.message }, sound: 'default' },
        quotapulse: { eventType: event.eventType, severity: event.severity, dedupKey: event.dedupKey },
      };
      return {
        url: target.url,
        method: 'POST',
        headers: { 'content-type': 'application/json', ...customHeaders },
        body,
        rawBody: JSON.stringify(body),
      };
    }

    default: {
      const body = { source: 'quotapulse', event };
      return {
        url: target.url,
        method: 'POST',
        headers: {
          'content-type': 'application/json',
          'x-quotapulse-event': event.eventType,
          ...customHeaders,
        },
        body,
        rawBody: JSON.stringify(body),
      };
    }
  }
}
