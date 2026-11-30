package com.pomodoro408.repository;

import java.util.Optional;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

@Repository
public class McpIdempotencyRepository {

    private final JdbcClient jdbcClient;

    public McpIdempotencyRepository(JdbcClient jdbcClient) {
        this.jdbcClient = jdbcClient;
    }

    public Optional<String> findFingerprint(String clientRequestId) {
        return jdbcClient.sql("SELECT request_fingerprint FROM mcp_idempotency_keys WHERE client_request_id = :id")
                .param("id", clientRequestId)
                .query(String.class)
                .optional();
    }

    public void insert(String clientRequestId, String fingerprint, String createdAt) {
        jdbcClient.sql("""
                        INSERT INTO mcp_idempotency_keys (client_request_id, request_fingerprint, created_at)
                        VALUES (:id, :fingerprint, :createdAt)
                        """)
                .param("id", clientRequestId)
                .param("fingerprint", fingerprint)
                .param("createdAt", createdAt)
                .update();
    }
}
