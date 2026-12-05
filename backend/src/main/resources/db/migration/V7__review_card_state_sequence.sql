ALTER TABLE review_cards ADD COLUMN review_state_seq INTEGER NOT NULL DEFAULT 0;
UPDATE review_cards SET review_state_seq = CASE
    WHEN source_session_id IS NULL THEN sync_seq
    ELSE MIN(sync_seq, COALESCE((SELECT review_state_seq FROM study_sessions WHERE id = source_session_id), sync_seq))
END;
