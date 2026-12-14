CREATE TABLE IF NOT EXISTS topic_weave_cache (
    cache_key TEXT PRIMARY KEY,
    topic_name TEXT NOT NULL,
    card_count INTEGER NOT NULL,
    response_json TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_topic_weave_cache_topic ON topic_weave_cache (topic_name);
