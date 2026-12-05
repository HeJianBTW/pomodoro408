ALTER TABLE study_sessions ADD COLUMN review_state_seq INTEGER NOT NULL DEFAULT 0;
UPDATE study_sessions SET review_state_seq = sync_seq
WHERE review_status IS NOT NULL OR review_count > 0 OR last_reviewed_at IS NOT NULL
   OR (review_html IS NOT NULL AND TRIM(review_html) <> '');
