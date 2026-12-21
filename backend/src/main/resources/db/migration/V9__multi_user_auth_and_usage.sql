CREATE TABLE users (
    id TEXT PRIMARY KEY,
    apple_sub TEXT UNIQUE,
    email TEXT UNIQUE,
    password_hash TEXT,
    display_name TEXT,
    role TEXT NOT NULL DEFAULT 'USER' CHECK (role IN ('ADMIN', 'USER')),
    tier TEXT NOT NULL DEFAULT 'FREE' CHECK (tier IN ('UNLIMITED', 'FREE')),
    daily_quota INTEGER NOT NULL DEFAULT -1,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    last_login_at TEXT
);

INSERT INTO users (id, display_name, role, tier, daily_quota, created_at, updated_at)
VALUES ('owner', 'Owner', 'ADMIN', 'UNLIMITED', -1, '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z');

CREATE TABLE user_sessions (
    token_hash TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    device_name TEXT,
    created_at TEXT NOT NULL,
    expires_at TEXT NOT NULL,
    last_used_at TEXT NOT NULL
);

CREATE INDEX idx_user_sessions_user_id ON user_sessions (user_id);
CREATE INDEX idx_user_sessions_expires_at ON user_sessions (expires_at);

CREATE TABLE ai_usage_logs (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    feature TEXT NOT NULL,
    cost_units INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL
);

CREATE INDEX idx_ai_usage_user_created ON ai_usage_logs (user_id, created_at DESC);

ALTER TABLE study_tasks ADD COLUMN user_id TEXT NOT NULL DEFAULT 'owner';
CREATE INDEX idx_study_tasks_user_sync ON study_tasks (user_id, sync_seq);

ALTER TABLE study_sessions ADD COLUMN user_id TEXT NOT NULL DEFAULT 'owner';
CREATE INDEX idx_study_sessions_user_sync ON study_sessions (user_id, sync_seq);
CREATE INDEX idx_study_sessions_user_started ON study_sessions (user_id, started_at DESC);

ALTER TABLE review_cards ADD COLUMN user_id TEXT NOT NULL DEFAULT 'owner';
CREATE INDEX idx_review_cards_user_sync ON review_cards (user_id, sync_seq);
CREATE INDEX idx_review_cards_user_updated ON review_cards (user_id, updated_at DESC);

ALTER TABLE topic_weave_cache ADD COLUMN user_id TEXT NOT NULL DEFAULT 'owner';
CREATE INDEX idx_topic_weave_cache_user_topic ON topic_weave_cache (user_id, topic_name);
