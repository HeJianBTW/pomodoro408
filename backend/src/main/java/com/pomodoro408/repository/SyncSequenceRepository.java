package com.pomodoro408.repository;

import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

@Repository
public class SyncSequenceRepository {

    private final JdbcClient jdbcClient;

    public SyncSequenceRepository(JdbcClient jdbcClient) {
        this.jdbcClient = jdbcClient;
    }

    public long nextSeq() {
        return jdbcClient.sql("UPDATE sync_sequence SET current_seq = current_seq + 1 WHERE id = 1 RETURNING current_seq")
                .query(Long.class)
                .single();
    }

    public long currentSeq() {
        return jdbcClient.sql("SELECT current_seq FROM sync_sequence WHERE id = 1")
                .query(Long.class)
                .single();
    }
}
