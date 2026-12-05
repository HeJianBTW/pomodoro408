package com.pomodoro408;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import java.nio.file.Path;
import java.sql.DriverManager;
import org.flywaydb.core.Flyway;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

class T09ReviewCardMigrationTest {
    @TempDir
    Path directory;

    @Test
    void migratesCardsAndTombstonesBeyondExistingCursorWithoutChangingSessions() throws Exception {
        String url = "jdbc:sqlite:" + directory.resolve("migration.db");
        Flyway.configure().dataSource(url, null, null).target("4").load().migrate();
        try (var connection = DriverManager.getConnection(url);
             var statement = connection.createStatement()) {
            statement.execute("""
                    INSERT INTO study_sessions
                    (id, subject, topic_tag, mode, status, planned_minutes, actual_seconds,
                     started_at, ended_at, source, created_at, updated_at, sync_seq,
                     review_html, review_status, review_count, last_reviewed_at, note, deleted_at)
                    VALUES
                    ('card', 'CN', 'IPv4', 'MANUAL', 'COMPLETED', 1, 60,
                     '2026-12-01T00:00:00.000Z', '2026-12-01T00:01:00.000Z', 'MCP',
                     '2026-12-01T00:00:00.000Z', '2026-12-01T00:00:00.000Z', 2,
                     '<p>原文</p>', 'REVIEWED', 3, '2026-12-02T00:00:00.000Z', '笔记', NULL),
                    ('deleted', 'OS', NULL, 'MANUAL', 'COMPLETED', 1, 60,
                     '2026-12-01T00:00:00.000Z', '2026-12-01T00:01:00.000Z', 'MCP',
                     '2026-12-01T00:00:00.000Z', '2026-12-01T00:00:00.000Z', 4,
                     '<p>deleted</p>', 'PENDING', 0, NULL, NULL, '2026-12-03T00:00:00.000Z')
                    """);
            statement.execute("UPDATE sync_sequence SET current_seq = 9");
        }
        Flyway flyway = Flyway.configure().dataSource(url, null, null).load();
        flyway.migrate();
        flyway.migrate();
        try (var connection = DriverManager.getConnection(url);
             var statement = connection.createStatement()) {
            try (var row = statement.executeQuery("SELECT * FROM review_cards WHERE id = 'card'")) {
                assertThat(row.next()).isTrue();
                assertThat(row.getString("source_session_id")).isEqualTo("card");
                assertThat(row.getString("review_html")).isEqualTo("<p>原文</p>");
                assertThat(row.getString("raw_note")).isEqualTo("笔记");
                assertThat(row.getString("title")).isEqualTo("IPv4");
                assertThat(row.getString("review_status")).isEqualTo("REVIEWED");
                assertThat(row.getInt("review_count")).isEqualTo(3);
                assertThat(row.getString("last_reviewed_at")).isEqualTo("2026-12-02T00:00:00.000Z");
                assertThat(row.getLong("sync_seq")).isEqualTo(10);
                assertThat(row.getLong("review_state_seq")).isEqualTo(2);
            }
            try (var row = statement.executeQuery("SELECT deleted_at, sync_seq FROM review_cards WHERE id = 'deleted'")) {
                assertThat(row.next()).isTrue();
                assertThat(row.getString(1)).isEqualTo("2026-12-03T00:00:00.000Z");
                assertThat(row.getLong(2)).isEqualTo(11);
            }
            try (var row = statement.executeQuery("SELECT current_seq FROM sync_sequence")) {
                assertThat(row.next()).isTrue();
                assertThat(row.getLong(1)).isEqualTo(11);
            }
            try (var row = statement.executeQuery("SELECT COUNT(*), SUM(actual_seconds), SUM(sync_seq) FROM study_sessions")) {
                assertThat(row.next()).isTrue();
                assertThat(row.getInt(1)).isEqualTo(2);
                assertThat(row.getInt(2)).isEqualTo(120);
                assertThat(row.getLong(3)).isEqualTo(6);
            }
        }
    }
    @Test
    void migratesPartialReviewHistoryAndExcludesOrdinarySessions() throws Exception {
        String url = "jdbc:sqlite:" + directory.resolve("history.db");
        Flyway.configure().dataSource(url, null, null).target("4").load().migrate();
        try (var connection = DriverManager.getConnection(url);
             var statement = connection.createStatement()) {
            statement.execute("""
                    INSERT INTO study_sessions
                    (id, subject, mode, status, planned_minutes, actual_seconds,
                     started_at, ended_at, source, created_at, updated_at, sync_seq,
                     review_count, last_reviewed_at)
                    SELECT 'count', 'CN', 'MANUAL', 'COMPLETED', 1, 60,
                     '2026-12-01T00:00:00.000Z', '2026-12-01T00:01:00.000Z', 'MCP',
                     '2026-12-01T00:00:00.000Z', '2026-12-01T00:00:00.000Z', 1, 2, NULL
                    UNION ALL
                    SELECT 'time', 'CN', 'MANUAL', 'COMPLETED', 1, 60,
                     '2026-12-01T00:00:00.000Z', '2026-12-01T00:01:00.000Z', 'MCP',
                     '2026-12-01T00:00:00.000Z', '2026-12-01T00:00:00.000Z', 2, 0,
                     '2026-12-02T00:00:00.000Z'
                    UNION ALL
                    SELECT 'ordinary', 'CN', 'MANUAL', 'COMPLETED', 1, 60,
                     '2026-12-01T00:00:00.000Z', '2026-12-01T00:01:00.000Z', 'MCP',
                     '2026-12-01T00:00:00.000Z', '2026-12-01T00:00:00.000Z', 3, 0, NULL
                    """);
            statement.execute("UPDATE sync_sequence SET current_seq = 3");
        }
        Flyway.configure().dataSource(url, null, null).load().migrate();
        try (var connection = DriverManager.getConnection(url);
             var statement = connection.createStatement();
             var rows = statement.executeQuery("SELECT * FROM review_cards ORDER BY sync_seq")) {
            assertThat(rows.next()).isTrue();
            assertThat(rows.getString("id")).isEqualTo("count");
            assertThat(rows.getInt("review_count")).isEqualTo(2);
            assertThat(rows.getString("review_status")).isEqualTo("PENDING");
            assertThat(rows.next()).isTrue();
            assertThat(rows.getString("id")).isEqualTo("time");
            assertThat(rows.getString("last_reviewed_at")).isEqualTo("2026-12-02T00:00:00.000Z");
            assertThat(rows.next()).isFalse();
        }
    }

    @Test
    void v7KeepsLinkedCardBaselineAtItsOwnVersionAfterLegacyRestMirror() throws Exception {
        String url = "jdbc:sqlite:" + directory.resolve("v7-legacy-rest.db");
        Flyway.configure().dataSource(url, null, null).target("6").load().migrate();
        try (var connection = DriverManager.getConnection(url);
             var statement = connection.createStatement()) {
            statement.execute("""
                    INSERT INTO study_sessions
                    (id, subject, mode, status, planned_minutes, actual_seconds, started_at, ended_at,
                     source, created_at, updated_at, sync_seq, review_html, review_status, review_count,
                     review_state_seq)
                    VALUES ('linked', 'CN', 'MANUAL', 'COMPLETED', 1, 60,
                     '2026-12-01T00:00:00.000Z', '2026-12-01T00:01:00.000Z', 'MCP',
                     '2026-12-01T00:00:00.000Z', '2026-12-01T00:00:00.000Z', 9,
                     '<p>body</p>', 'REVIEWED', 1, 11)
                    """);
            statement.execute("""
                    INSERT INTO review_cards
                    (id, source_session_id, subject, title, review_html, review_status, review_count,
                     created_at, updated_at, sync_seq)
                    VALUES ('linked', 'linked', 'CN', 'CN', '<p>body</p>', 'REVIEWED', 1,
                     '2026-12-01T00:00:00.000Z', '2026-12-01T00:00:00.000Z', 10)
                    """);
        }

        Flyway.configure().dataSource(url, null, null).load().migrate();

        try (var connection = DriverManager.getConnection(url);
             var statement = connection.createStatement();
             var row = statement.executeQuery("SELECT sync_seq, review_state_seq FROM review_cards WHERE id = 'linked'")) {
            assertThat(row.next()).isTrue();
            assertThat(row.getLong("sync_seq")).isEqualTo(10);
            assertThat(row.getLong("review_state_seq")).isEqualTo(10);
        }
    }

    @Test
    void requiresCardIdAndAllowsMultipleIndependentCards() throws Exception {
        String url = "jdbc:sqlite:" + directory.resolve("independent.db");
        Flyway.configure().dataSource(url, null, null).load().migrate();
        try (var connection = DriverManager.getConnection(url);
             var statement = connection.createStatement()) {
            statement.execute("PRAGMA foreign_keys = ON");
            String insert = """
                    INSERT INTO review_cards
                    (id, subject, title, review_status, created_at, updated_at, sync_seq)
                    VALUES (?, 'CN', 'IPv4', 'PENDING',
                    '2026-12-01T00:00:00.000Z', '2026-12-01T00:00:00.000Z', ?)
                    """;
            try (var query = connection.prepareStatement(insert)) {
                query.setString(1, null);
                query.setInt(2, 1);
                assertThatThrownBy(query::executeUpdate).isInstanceOf(java.sql.SQLException.class);
                for (int sequence = 1; sequence <= 2; sequence++) {
                    query.setString(1, java.util.UUID.randomUUID().toString());
                    query.setInt(2, sequence);
                    assertThat(query.executeUpdate()).isEqualTo(1);
                }
            }
            assertThatThrownBy(() -> statement.execute("""
                    INSERT INTO review_cards
                    (subject, title, review_status, created_at, updated_at, sync_seq)
                    VALUES ('CN', 'IPv4', 'PENDING',
                    '2026-12-01T00:00:00.000Z', '2026-12-01T00:00:00.000Z', 3)
                    """)).isInstanceOf(java.sql.SQLException.class);
            try (var rows = statement.executeQuery("SELECT COUNT(*) FROM review_cards WHERE source_session_id IS NULL")) {
                assertThat(rows.next()).isTrue();
                assertThat(rows.getInt(1)).isEqualTo(2);
            }
        }
    }

}
