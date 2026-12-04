-- V4: Targeted partial & covering indexes for high-frequency session, task, and stats queries.
-- Replaces redundant idx_sessions_subject with partial indexes matching WHERE deleted_at IS NULL.

DROP INDEX IF EXISTS idx_sessions_subject;

CREATE INDEX IF NOT EXISTS idx_sessions_active_started_id
    ON study_sessions(started_at DESC, id ASC)
    WHERE deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_sessions_active_subject_started_id
    ON study_sessions(subject, started_at DESC, id ASC)
    WHERE deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_sessions_active_task_status
    ON study_sessions(task_id, status)
    WHERE deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_sessions_active_stats_cover
    ON study_sessions(started_at, subject, status, actual_seconds)
    WHERE deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_tasks_active_subject_status
    ON study_tasks(subject, status)
    WHERE deleted_at IS NULL;
