CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,
  recovery_key_hash TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS devices (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  device_name TEXT NOT NULL,
  platform TEXT NOT NULL,
  created_at TEXT NOT NULL,
  last_seen_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_devices_user_id ON devices(user_id);

CREATE TABLE IF NOT EXISTS pairing_codes (
  code_hash TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_by_device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  expires_at TEXT NOT NULL,
  used_at TEXT,
  created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_pairing_codes_expires_at ON pairing_codes(expires_at);

CREATE TABLE IF NOT EXISTS subscriptions (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id TEXT NOT NULL,
  provider_id TEXT NOT NULL,
  tier_id TEXT NOT NULL,
  custom_label TEXT,
  monthly_price REAL,
  currency TEXT NOT NULL DEFAULT 'USD',
  billing_day INTEGER,
  weekly_reset_anchor_json TEXT,
  source_mode TEXT NOT NULL DEFAULT 'manual_clock',
  share_to_team_id TEXT,
  alert_config_json TEXT,
  deleted INTEGER NOT NULL DEFAULT 0,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT NOT NULL,
  PRIMARY KEY (user_id, id)
);

CREATE INDEX IF NOT EXISTS idx_subscriptions_user_server_updated
  ON subscriptions(user_id, server_updated_at);

CREATE TABLE IF NOT EXISTS quota_windows (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  subscription_id TEXT NOT NULL,
  window_key TEXT NOT NULL,
  window_type TEXT NOT NULL,
  used_percent REAL,
  used_credits REAL,
  total_credits REAL,
  resets_at TEXT,
  started_at TEXT,
  provenance TEXT NOT NULL,
  captured_at TEXT NOT NULL,
  is_stale INTEGER NOT NULL DEFAULT 0,
  rollover_months INTEGER NOT NULL DEFAULT 0,
  server_updated_at TEXT NOT NULL,
  PRIMARY KEY (user_id, subscription_id, window_key)
);

CREATE INDEX IF NOT EXISTS idx_quota_windows_user_server_updated
  ON quota_windows(user_id, server_updated_at);

CREATE TABLE IF NOT EXISTS usage_history (
  id TEXT NOT NULL,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  subscription_id TEXT NOT NULL,
  window_key TEXT NOT NULL,
  used_percent REAL,
  used_credits REAL,
  provenance TEXT NOT NULL,
  captured_at TEXT NOT NULL,
  server_updated_at TEXT NOT NULL,
  PRIMARY KEY (user_id, id),
  UNIQUE (user_id, subscription_id, window_key, captured_at)
);

CREATE INDEX IF NOT EXISTS idx_usage_history_lookup
  ON usage_history(user_id, subscription_id, window_key, captured_at);

CREATE INDEX IF NOT EXISTS idx_subscriptions_share_to_team
  ON subscriptions(share_to_team_id);

CREATE TABLE IF NOT EXISTS team_workspaces (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  invite_code_hash TEXT NOT NULL UNIQUE,
  readonly_token_hash TEXT NOT NULL UNIQUE,
  monthly_budget_usd REAL NOT NULL DEFAULT 0,
  currency TEXT NOT NULL DEFAULT 'USD',
  created_by_user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS team_members (
  workspace_id TEXT NOT NULL REFERENCES team_workspaces(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  display_name TEXT NOT NULL,
  role TEXT NOT NULL CHECK (role IN ('admin', 'member')),
  joined_at TEXT NOT NULL,
  PRIMARY KEY (workspace_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_team_members_user_id
  ON team_members(user_id);

CREATE TABLE IF NOT EXISTS team_pool_snapshots (
  id TEXT NOT NULL,
  workspace_id TEXT NOT NULL REFERENCES team_workspaces(id) ON DELETE CASCADE,
  provider_id TEXT NOT NULL,
  pool_label TEXT NOT NULL DEFAULT '',
  used_usd REAL,
  budget_usd REAL,
  used_percent REAL,
  used_credits REAL,
  total_credits REAL,
  resets_at TEXT,
  provenance TEXT NOT NULL DEFAULT 'official_api',
  captured_at TEXT NOT NULL,
  submitted_by_user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  server_updated_at TEXT NOT NULL,
  PRIMARY KEY (workspace_id, id)
);

CREATE INDEX IF NOT EXISTS idx_team_pool_snapshots_workspace
  ON team_pool_snapshots(workspace_id, provider_id, captured_at);

CREATE TABLE IF NOT EXISTS alert_channels (
  id TEXT NOT NULL,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  channel_type TEXT NOT NULL CHECK (channel_type IN ('ntfy', 'gotify', 'webhook', 'fcm', 'apns')),
  name TEXT,
  url TEXT NOT NULL,
  topic TEXT,
  headers_json TEXT,
  enabled INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  PRIMARY KEY (user_id, id)
);

CREATE INDEX IF NOT EXISTS idx_alert_channels_user_id
  ON alert_channels(user_id);

CREATE TABLE IF NOT EXISTS team_webhooks (
  id TEXT PRIMARY KEY,
  workspace_id TEXT NOT NULL REFERENCES team_workspaces(id) ON DELETE CASCADE,
  channel_type TEXT NOT NULL CHECK (channel_type IN ('slack', 'feishu', 'dingtalk', 'discord', 'generic')),
  name TEXT,
  url TEXT NOT NULL,
  events_json TEXT,
  enabled INTEGER NOT NULL DEFAULT 1,
  created_by_user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_team_webhooks_workspace_id
  ON team_webhooks(workspace_id);

CREATE TABLE IF NOT EXISTS alert_deliveries (
  dedup_key TEXT PRIMARY KEY,
  scope TEXT NOT NULL,
  target_id TEXT NOT NULL,
  channel_id TEXT NOT NULL,
  channel_type TEXT NOT NULL,
  event_type TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('sent', 'failed')),
  http_status INTEGER,
  error_message TEXT,
  sent_at TEXT NOT NULL
);
