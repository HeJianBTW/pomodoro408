package com.pomodoro408.repository;

import com.pomodoro408.domain.ReviewStatus;
import com.pomodoro408.domain.SessionMode;
import com.pomodoro408.domain.SessionSource;
import com.pomodoro408.domain.SessionStatus;
import com.pomodoro408.domain.StudySessionDto;
import com.pomodoro408.domain.Subject;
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

    private final JdbcClient jdbcClient;

    public StudySessionRepository(JdbcClient jdbcClient) {
        this.jdbcClient = jdbcClient;
    }

    public Optional<StudySessionDto> findById(String id) {
        return jdbcClient.sql("SELECT * FROM study_sessions WHERE id = :id")
                .param("id", id)
                .query(this::mapRow)
                .optional();
    }

    public Optional<StudySessionDto> findActiveById(String id) {
        return jdbcClient.sql("SELECT * FROM study_sessions WHERE id = :id AND deleted_at IS NULL")
                .param("id", id)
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
        StringBuilder sql = new StringBuilder("SELECT * FROM study_sessions WHERE deleted_at IS NULL");
        Map<String, Object> params = buildFilterClause(sql, subject, status, fromUtcInclusive, toUtcExclusive);
        sql.append(" ORDER BY started_at DESC, id ASC LIMIT :limit OFFSET :offset");
        params.put("limit", limit);
        params.put("offset", offset);
        return applyParams(sql.toString(), params).query(this::mapRow).list();
    }

    public long countActiveFiltered(
            Subject subject, SessionStatus status, String fromUtcInclusive, String toUtcExclusive) {
        StringBuilder sql = new StringBuilder("SELECT COUNT(1) FROM study_sessions WHERE deleted_at IS NULL");
        Map<String, Object> params = buildFilterClause(sql, subject, status, fromUtcInclusive, toUtcExclusive);
        Long count = applyParams(sql.toString(), params).query(Long.class).single();
        return count == null ? 0L : count;
    }

    public List<StudySessionDto> findActiveInRange(String fromUtcInclusive, String toUtcExclusive) {
        StringBuilder sql = new StringBuilder("SELECT * FROM study_sessions WHERE deleted_at IS NULL");
        Map<String, Object> params = new HashMap<>();
        if (fromUtcInclusive != null) {
            sql.append(" AND started_at >= :fromUtc");
            params.put("fromUtc", fromUtcInclusive);
        }
        if (toUtcExclusive != null) {
            sql.append(" AND started_at < :toUtc");
            params.put("toUtc", toUtcExclusive);
        }
        sql.append(" ORDER BY started_at ASC, id ASC");
        return applyParams(sql.toString(), params).query(this::mapRow).list();
    }

    public List<StudySessionDto> findBySyncSeqRange(long afterSeq, long upToSeq) {
        return jdbcClient.sql(
                        "SELECT * FROM study_sessions WHERE sync_seq > :afterSeq AND sync_seq <= :upToSeq ORDER BY sync_seq ASC, id ASC")
                .param("afterSeq", afterSeq)
                .param("upToSeq", upToSeq)
                .query(this::mapRow)
                .list();
    }

    public void insert(StudySessionDto row) {
        jdbcClient.sql("""
                        INSERT INTO study_sessions (
                            id, subject, topic_tag, task_id, mode, status,
                            planned_minutes, actual_seconds, started_at, ended_at,
                            interrupt_reason, note, source, created_at, updated_at, sync_seq, deleted_at,
                            review_html, review_status, review_count, last_reviewed_at
                        ) VALUES (
                            :id, :subject, :topicTag, :taskId, :mode, :status,
                            :plannedMinutes, :actualSeconds, :startedAt, :endedAt,
                            :interruptReason, :note, :source, :createdAt, :updatedAt, :syncSeq, :deletedAt,
                            :reviewHtml, :reviewStatus, :reviewCount, :lastReviewedAt
                        )
                        """)
                .param("id", row.id())
                .param("subject", row.subject().name())
                .param("topicTag", row.topicTag())
                .param("taskId", row.taskId())
                .param("mode", row.mode().name())
                .param("status", row.status().name())
                .param("plannedMinutes", row.plannedMinutes())
                .param("actualSeconds", row.actualSeconds())
                .param("startedAt", row.startedAt())
                .param("endedAt", row.endedAt())
                .param("interruptReason", row.interruptReason())
                .param("note", row.note())
                .param("source", row.source().name())
                .param("createdAt", row.createdAt())
                .param("updatedAt", row.updatedAt())
                .param("syncSeq", row.syncSeq())
                .param("deletedAt", row.deletedAt())
                .param("reviewHtml", row.reviewHtml())
                .param("reviewStatus", row.reviewStatus() == null ? null : row.reviewStatus().name())
                .param("reviewCount", row.reviewCount())
                .param("lastReviewedAt", row.lastReviewedAt())
                .update();
    }

    public void update(StudySessionDto row) {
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
                        WHERE id = :id
                        """)
                .param("id", row.id())
                .param("subject", row.subject().name())
                .param("topicTag", row.topicTag())
                .param("taskId", row.taskId())
                .param("mode", row.mode().name())
                .param("status", row.status().name())
                .param("plannedMinutes", row.plannedMinutes())
                .param("actualSeconds", row.actualSeconds())
                .param("startedAt", row.startedAt())
                .param("endedAt", row.endedAt())
                .param("interruptReason", row.interruptReason())
                .param("note", row.note())
                .param("source", row.source().name())
                .param("createdAt", row.createdAt())
                .param("updatedAt", row.updatedAt())
                .param("syncSeq", row.syncSeq())
                .param("deletedAt", row.deletedAt())
                .param("reviewHtml", row.reviewHtml())
                .param("reviewStatus", row.reviewStatus() == null ? null : row.reviewStatus().name())
                .param("reviewCount", row.reviewCount())
                .param("lastReviewedAt", row.lastReviewedAt())
                .update();
    }

    private Map<String, Object> buildFilterClause(
            StringBuilder sql,
            Subject subject,
            SessionStatus status,
            String fromUtcInclusive,
            String toUtcExclusive) {
        Map<String, Object> params = new HashMap<>();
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

    private JdbcClient.StatementSpec applyParams(String sql, Map<String, Object> params) {
        JdbcClient.StatementSpec spec = jdbcClient.sql(sql);
        for (Map.Entry<String, Object> entry : params.entrySet()) {
            spec = spec.param(entry.getKey(), entry.getValue());
        }
        return spec;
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
}
