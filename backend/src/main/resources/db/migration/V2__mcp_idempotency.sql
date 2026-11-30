CREATE TABLE mcp_idempotency_keys (
    client_request_id TEXT PRIMARY KEY,
    request_fingerprint TEXT NOT NULL,
    created_at TEXT NOT NULL
);
