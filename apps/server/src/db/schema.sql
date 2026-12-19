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
