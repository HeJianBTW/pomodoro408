CREATE TABLE review_cards (
    id TEXT NOT NULL PRIMARY KEY,
    source_session_id TEXT UNIQUE REFERENCES study_sessions(id),
    subject TEXT NOT NULL,
    topic_tag TEXT,
    title TEXT NOT NULL,
    raw_note TEXT,
    review_html TEXT,
    review_status TEXT NOT NULL CHECK (review_status IN ('PENDING', 'REVIEWED')),
    review_count INTEGER NOT NULL DEFAULT 0 CHECK (review_count >= 0),
    last_reviewed_at TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    sync_seq INTEGER NOT NULL UNIQUE,
    deleted_at TEXT
);
INSERT INTO review_cards (
    id, source_session_id, subject, topic_tag, title, raw_note, review_html,
    review_status, review_count, last_reviewed_at,
    created_at, updated_at, sync_seq, deleted_at
)
SELECT id, id, subject, topic_tag, COALESCE(NULLIF(TRIM(topic_tag), ''), subject),
       note, review_html, COALESCE(review_status, 'PENDING'),
       review_count, last_reviewed_at, created_at, updated_at,
       (SELECT current_seq FROM sync_sequence WHERE id = 1)
           + ROW_NUMBER() OVER (ORDER BY sync_seq, id),
       deleted_at
FROM study_sessions
WHERE (review_html IS NOT NULL AND TRIM(review_html) <> '')
   OR review_status IS NOT NULL
   OR review_count > 0
   OR last_reviewed_at IS NOT NULL;
UPDATE sync_sequence
SET current_seq = current_seq + (SELECT COUNT(*) FROM review_cards)
WHERE id = 1;
CREATE INDEX idx_review_cards_subject_status ON review_cards(subject, review_status, id)
    WHERE deleted_at IS NULL;
CREATE INDEX idx_review_cards_updated ON review_cards(updated_at DESC, id)
    WHERE deleted_at IS NULL;
