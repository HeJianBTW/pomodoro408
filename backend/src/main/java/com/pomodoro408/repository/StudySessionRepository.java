package com.pomodoro408.repository;

import com.pomodoro408.domain.McpSessionView;
import com.pomodoro408.domain.ReviewStatus;
import com.pomodoro408.domain.SessionMode;
import com.pomodoro408.domain.SessionSource;
import com.pomodoro408.domain.SessionStatus;
import com.pomodoro408.domain.StudySessionDto;
import com.pomodoro408.domain.Subject;
import com.pomodoro408.security.UserContext;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

@Repository
public class StudySessionRepository {

    public record SessionStatRow(Subject subject, SessionStatus status, int actualSeconds, String startedAt) {}

    private final JdbcClient jdbcClient;
    private final ReviewCardRepository cards;

    public StudySessionRepository(JdbcClient jdbcClient, ReviewCardRepository cards) {
        this.cards = cards;
        this.jdbcClient = jdbcClient;
    }

    public Optional<StudySessionDto> findById(String id) {
        return jdbcClient.sql("SELECT * FROM study_sessions WHERE id = :id AND user_id = :userId")
                .param("id", id)
                .param("userId", UserContext.currentUserId())
                .query(this::mapRow)
                .optional();
    }

    public Optional<StudySessionDto> findActiveById(String id) {
        return jdbcClient.sql("SELECT * FROM study_sessions WHERE id = :id AND user_id = :userId AND deleted_at IS NULL")
                .param("id", id)
                .param("userId", UserContext.currentUserId())
                .query(this::mapRow)
                .optional();
    }

    public List<StudySessionDto> findActiveFiltered(
            Subject subject,
            SessionStatus status,
            String fromUtcInclusive,
            String toUtcExclusive,
            int limit,
            int offset) {
        StringBuilder sql = new StringBuilder("SELECT * FROM study_sessions WHERE user_id = :userId AND deleted_at IS NULL");
        Map<String, Object> params = buildFilterClause(sql, subject, status, fromUtcInclusive, toUtcExclusive);
        sql.append(" ORDER BY started_at DESC, id ASC LIMIT :limit OFFSET :offset");
        params.put("limit", limit);
        params.put("offset", offset);
        return jdbcClient.sql(sql.toString()).params(params).query(this::mapRow).list();
    }

    public List<McpSessionView> findActiveFilteredSummaries(
            Subject subject,
            SessionStatus status,
            String fromUtcInclusive,
            String toUtcExclusive,
            int limit,
            int offset) {
        StringBuilder sql = new StringBuilder("""
                SELECT id, subject, topic_tag, task_id, mode, status,
                       planned_minutes, actual_seconds, started_at, ended_at,
                       interrupt_reason, note, source, created_at, updated_at, sync_seq, deleted_at,
                       (review_html IS NOT NULL AND TRIM(review_html) <> '') AS has_review,
                       COALESCE(LENGTH(CAST(review_html AS BLOB)), 0) AS review_html_bytes,
                       review_status, review_count, last_reviewed_at
                FROM study_sessions WHERE user_id = :userId AND deleted_at IS NULL""");
        Map<String, Object> params = buildFilterClause(sql, subject, status, fromUtcInclusive, toUtcExclusive);
        sql.append(" ORDER BY started_at DESC, id ASC LIMIT :limit OFFSET :offset");
        params.put("limit", limit);
        params.put("offset", offset);
        return jdbcClient.sql(sql.toString()).params(params).query(this::mapSummaryRow).list();
    }

    public long countActiveFiltered(
            Subject subject, SessionStatus status, String fromUtcInclusive, String toUtcExclusive) {
        StringBuilder sql = new StringBuilder("SELECT COUNT(1) FROM study_sessions WHERE user_id = :userId AND deleted_at IS NULL");
        Map<String, Object> params = buildFilterClause(sql, subject, status, fromUtcInclusive, toUtcExclusive);
        Long count = jdbcClient.sql(sql.toString()).params(params).query(Long.class).single();
        return count == null ? 0L : count;
    }

    public List<SessionStatRow> findActiveStatsInRange(String fromUtcInclusive, String toUtcExclusive) {
        StringBuilder sql = new StringBuilder(
                "SELECT subject, status, actual_seconds, started_at FROM study_sessions WHERE user_id = :userId AND deleted_at IS NULL");
        Map<String, Object> params = buildFilterClause(sql, null, null, fromUtcInclusive, toUtcExclusive);
        sql.append(" ORDER BY started_at ASC");
        return jdbcClient.sql(sql.toString())
                .params(params)
                .query((rs, rowNum) -> new SessionStatRow(
                        Subject.valueOf(rs.getString("subject")),
                        SessionStatus.valueOf(rs.getString("status")),
                        rs.getInt("actual_seconds"),
                        rs.getString("started_at")))
                .list();
    }

    public List<StudySessionDto> findBySyncSeqRange(long afterSeq, long upToSeq) {
        return jdbcClient.sql(
                        "SELECT * FROM study_sessions WHERE user_id = :userId AND sync_seq > :afterSeq AND sync_seq <= :upToSeq ORDER BY sync_seq ASC, id ASC")
                .param("userId", UserContext.currentUserId())
                .param("afterSeq", afterSeq)
                .param("upToSeq", upToSeq)
                .query(this::mapRow)
                .list();
    }

    public void insert(StudySessionDto row) {
        String userId = UserContext.currentUserId();
        jdbcClient.sql("""
                        INSERT INTO study_sessions (
                            id, user_id, subject, topic_tag, task_id, mode, status,
                            planned_minutes, actual_seconds, started_at, ended_at,
                            interrupt_reason, note, source, created_at, updated_at, sync_seq, deleted_at,
                            review_html, review_status, review_count, last_reviewed_at
                        ) VALUES (
                            :id, :userId, :subject, :topicTag, :taskId, :mode, :status,
                            :plannedMinutes, :actualSeconds, :startedAt, :endedAt,
                            :interruptReason, :note, :source, :createdAt, :updatedAt, :syncSeq, :deletedAt,
                            :reviewHtml, :reviewStatus, :reviewCount, :lastReviewedAt
                        )
                        """)
                .params(toParams(row))
                .update();
        jdbcClient.sql("UPDATE study_sessions SET review_state_seq = ? WHERE id = ? AND user_id = ?")
                .params(row.syncSeq(), row.id(), userId).update();
        cards.mirrorSession(row);
    }

    public long reviewStateSeq(String id) {
        return jdbcClient.sql("SELECT review_state_seq FROM study_sessions WHERE id = ? AND user_id = ?")
                .params(id, UserContext.currentUserId()).query(Long.class).single();
    }

    public boolean hasReviewCard(String sessionId) {
        return cards.findBySource(sessionId).isPresent();
    }

    public void requireActiveReview(String id) {
        cards.requireActiveReview(id);
    }

    public void update(StudySessionDto row) {
        String userId = UserContext.currentUserId();
        row = cards.preserveDeletedReview(row);
        var previous = findById(row.id()).orElseThrow();
        boolean reviewChanged = !java.util.Objects.equals(previous.reviewHtml(), row.reviewHtml())
                || previous.reviewStatus() != row.reviewStatus()
                || previous.reviewCount() != row.reviewCount()
                || !java.util.Objects.equals(previous.lastReviewedAt(), row.lastReviewedAt());
        jdbcClient.sql("""
                        UPDATE study_sessions SET
                            subject = :subject,
                            topic_tag = :topicTag,
                            task_id = :taskId,
                            mode = :mode,
                            status = :status,
                            planned_minutes = :plannedMinutes,
                            actual_seconds = :actualSeconds,
                            started_at = :startedAt,
                            ended_at = :endedAt,
                            interrupt_reason = :interruptReason,
                            note = :note,
                            source = :source,
                            created_at = :createdAt,
                            updated_at = :updatedAt,
                            sync_seq = :syncSeq,
                            deleted_at = :deletedAt,
                            review_html = :reviewHtml,
                            review_status = :reviewStatus,
                            review_count = :reviewCount,
                            last_reviewed_at = :lastReviewedAt
                        WHERE id = :id AND user_id = :userId
                        """)
                .params(toParams(row))
                .update();
        if (reviewChanged) {
            jdbcClient.sql("UPDATE study_sessions SET review_state_seq = ? WHERE id = ? AND user_id = ?")
                    .params(row.syncSeq(), row.id(), userId).update();
        }
        cards.mirrorSession(row);
    }

    private Map<String, Object> toParams(StudySessionDto row) {
        Map<String, Object> params = new HashMap<>(26);
        params.put("id", row.id());
        params.put("userId", UserContext.currentUserId());
        params.put("subject", row.subject().name());
        params.put("topicTag", row.topicTag());
        params.put("taskId", row.taskId());
        params.put("mode", row.mode().name());
        params.put("status", row.status().name());
        params.put("plannedMinutes", row.plannedMinutes());
        params.put("actualSeconds", row.actualSeconds());
        params.put("startedAt", row.startedAt());
        params.put("endedAt", row.endedAt());
        params.put("interruptReason", row.interruptReason());
        params.put("note", row.note());
        params.put("source", row.source().name());
        params.put("createdAt", row.createdAt());
        params.put("updatedAt", row.updatedAt());
        params.put("syncSeq", row.syncSeq());
        params.put("deletedAt", row.deletedAt());
        params.put("reviewHtml", row.reviewHtml());
        params.put("reviewStatus", row.reviewStatus() == null ? null : row.reviewStatus().name());
        params.put("reviewCount", row.reviewCount());
        params.put("lastReviewedAt", row.lastReviewedAt());
        return params;
    }

    private Map<String, Object> buildFilterClause(
            StringBuilder sql,
            Subject subject,
            SessionStatus status,
            String fromUtcInclusive,
            String toUtcExclusive) {
        Map<String, Object> params = new HashMap<>();
        params.put("userId", UserContext.currentUserId());
        if (subject != null) {
            sql.append(" AND subject = :subject");
            params.put("subject", subject.name());
        }
        if (status != null) {
            sql.append(" AND status = :status");
            params.put("status", status.name());
        }
        if (fromUtcInclusive != null) {
            sql.append(" AND started_at >= :fromUtc");
            params.put("fromUtc", fromUtcInclusive);
        }
        if (toUtcExclusive != null) {
            sql.append(" AND started_at < :toUtc");
            params.put("toUtc", toUtcExclusive);
        }
        return params;
    }

    private StudySessionDto mapRow(ResultSet rs, int rowNum) throws SQLException {
        String reviewStatusRaw = rs.getString("review_status");
        return new StudySessionDto(
                rs.getString("id"),
                Subject.valueOf(rs.getString("subject")),
                rs.getString("topic_tag"),
                rs.getString("task_id"),
                SessionMode.valueOf(rs.getString("mode")),
                SessionStatus.valueOf(rs.getString("status")),
                rs.getInt("planned_minutes"),
                rs.getInt("actual_seconds"),
                rs.getString("started_at"),
                rs.getString("ended_at"),
                rs.getString("interrupt_reason"),
                rs.getString("note"),
                SessionSource.valueOf(rs.getString("source")),
                rs.getString("created_at"),
                rs.getString("updated_at"),
                rs.getLong("sync_seq"),
                rs.getString("deleted_at"),
                rs.getString("review_html"),
                reviewStatusRaw == null ? null : ReviewStatus.valueOf(reviewStatusRaw),
                rs.getInt("review_count"),
                rs.getString("last_reviewed_at"));
    }

    private McpSessionView mapSummaryRow(ResultSet rs, int rowNum) throws SQLException {
        String reviewStatusRaw = rs.getString("review_status");
        return new McpSessionView(
                rs.getString("id"),
                Subject.valueOf(rs.getString("subject")),
                rs.getString("topic_tag"),
                rs.getString("task_id"),
                SessionMode.valueOf(rs.getString("mode")),
                SessionStatus.valueOf(rs.getString("status")),
                rs.getInt("planned_minutes"),
                rs.getInt("actual_seconds"),
                rs.getString("started_at"),
                rs.getString("ended_at"),
                rs.getString("interrupt_reason"),
                rs.getString("note"),
                SessionSource.valueOf(rs.getString("source")),
                rs.getString("created_at"),
                rs.getString("updated_at"),
                rs.getLong("sync_seq"),
                rs.getString("deleted_at"),
                rs.getInt("has_review") != 0,
                rs.getInt("review_html_bytes"),
                reviewStatusRaw == null ? null : ReviewStatus.valueOf(reviewStatusRaw),
                rs.getInt("review_count"),
                rs.getString("last_reviewed_at"));
    }
}
