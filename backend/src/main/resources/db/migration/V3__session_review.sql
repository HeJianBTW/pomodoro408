ALTER TABLE study_sessions ADD COLUMN review_html TEXT;
ALTER TABLE study_sessions ADD COLUMN review_status TEXT;
ALTER TABLE study_sessions ADD COLUMN review_count INTEGER NOT NULL DEFAULT 0;
ALTER TABLE study_sessions ADD COLUMN last_reviewed_at TEXT;
