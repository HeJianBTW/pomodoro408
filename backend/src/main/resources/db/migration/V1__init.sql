CREATE TABLE sync_sequence (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    current_seq INTEGER NOT NULL
);

INSERT INTO sync_sequence (id, current_seq) VALUES (1, 0);

CREATE TABLE study_tasks (
    id TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    subject TEXT NOT NULL,
    topic_tag TEXT,
    status TEXT NOT NULL,
    estimated_pomodoros INTEGER NOT NULL,
    manual_pomodoro_adjustment INTEGER NOT NULL DEFAULT 0,
    due_date TEXT,
    note TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    sync_seq INTEGER NOT NULL,
    deleted_at TEXT
);

CREATE INDEX idx_tasks_sync_seq ON study_tasks (sync_seq);
CREATE INDEX idx_tasks_subject_status ON study_tasks (subject, status);

CREATE TABLE study_sessions (
    id TEXT PRIMARY KEY,
    subject TEXT NOT NULL,
    topic_tag TEXT,
    task_id TEXT REFERENCES study_tasks(id),
    mode TEXT NOT NULL,
    status TEXT NOT NULL,
    planned_minutes INTEGER NOT NULL,
    actual_seconds INTEGER NOT NULL,
    started_at TEXT NOT NULL,
    ended_at TEXT NOT NULL,
    interrupt_reason TEXT,
    note TEXT,
    source TEXT NOT NULL,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    sync_seq INTEGER NOT NULL,
    deleted_at TEXT
);

CREATE INDEX idx_sessions_sync_seq ON study_sessions (sync_seq);
CREATE INDEX idx_sessions_started_at ON study_sessions (started_at, id);
CREATE INDEX idx_sessions_task_id ON study_sessions (task_id);
CREATE INDEX idx_sessions_subject ON study_sessions (subject);
