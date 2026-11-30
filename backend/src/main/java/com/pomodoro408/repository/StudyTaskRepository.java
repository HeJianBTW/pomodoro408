package com.pomodoro408.repository;

import com.pomodoro408.domain.StudyTaskRow;
import com.pomodoro408.domain.Subject;
import com.pomodoro408.domain.TaskStatus;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

@Repository
public class StudyTaskRepository {

    private final JdbcClient jdbcClient;

    public StudyTaskRepository(JdbcClient jdbcClient) {
        this.jdbcClient = jdbcClient;
    }

    public Optional<StudyTaskRow> findById(String id) {
        return jdbcClient.sql("SELECT * FROM study_tasks WHERE id = :id")
                .param("id", id)
                .query(this::mapRow)
                .optional();
    }

    public Optional<StudyTaskRow> findActiveById(String id) {
        return jdbcClient.sql("SELECT * FROM study_tasks WHERE id = :id AND deleted_at IS NULL")
                .param("id", id)
                .query(this::mapRow)
                .optional();
    }

    public boolean existsById(String id) {
        Integer count = jdbcClient.sql("SELECT COUNT(1) FROM study_tasks WHERE id = :id")
                .param("id", id)
                .query(Integer.class)
                .single();
        return count != null && count > 0;
    }

    public List<StudyTaskRow> findAllActive(Subject subject, TaskStatus status) {
        StringBuilder sql = new StringBuilder("SELECT * FROM study_tasks WHERE deleted_at IS NULL");
        Map<String, Object> params = new HashMap<>();
        if (subject != null) {
            sql.append(" AND subject = :subject");
            params.put("subject", subject.name());
        }
        if (status != null) {
            sql.append(" AND status = :status");
            params.put("status", status.name());
        }
        sql.append(" ORDER BY CASE WHEN due_date IS NULL THEN 1 ELSE 0 END ASC, due_date ASC, updated_at DESC, id ASC");
        JdbcClient.StatementSpec spec = jdbcClient.sql(sql.toString());
        for (Map.Entry<String, Object> entry : params.entrySet()) {
            spec = spec.param(entry.getKey(), entry.getValue());
        }
        return spec.query(this::mapRow).list();
    }

    public List<StudyTaskRow> findBySyncSeqRange(long afterSeq, long upToSeq) {
        return jdbcClient.sql(
                        "SELECT * FROM study_tasks WHERE sync_seq > :afterSeq AND sync_seq <= :upToSeq ORDER BY sync_seq ASC, id ASC")
                .param("afterSeq", afterSeq)
                .param("upToSeq", upToSeq)
                .query(this::mapRow)
                .list();
    }

    public void insert(StudyTaskRow row) {
        jdbcClient.sql("""
                        INSERT INTO study_tasks (
                            id, title, subject, topic_tag, status,
                            estimated_pomodoros, manual_pomodoro_adjustment,
                            due_date, note, created_at, updated_at, sync_seq, deleted_at
                        ) VALUES (
                            :id, :title, :subject, :topicTag, :status,
                            :estimatedPomodoros, :manualPomodoroAdjustment,
                            :dueDate, :note, :createdAt, :updatedAt, :syncSeq, :deletedAt
                        )
                        """)
                .param("id", row.id())
                .param("title", row.title())
                .param("subject", row.subject().name())
                .param("topicTag", row.topicTag())
                .param("status", row.status().name())
                .param("estimatedPomodoros", row.estimatedPomodoros())
                .param("manualPomodoroAdjustment", row.manualPomodoroAdjustment())
                .param("dueDate", row.dueDate())
                .param("note", row.note())
                .param("createdAt", row.createdAt())
                .param("updatedAt", row.updatedAt())
                .param("syncSeq", row.syncSeq())
                .param("deletedAt", row.deletedAt())
                .update();
    }

    public void update(StudyTaskRow row) {
        jdbcClient.sql("""
                        UPDATE study_tasks SET
                            title = :title,
                            subject = :subject,
                            topic_tag = :topicTag,
                            status = :status,
                            estimated_pomodoros = :estimatedPomodoros,
                            manual_pomodoro_adjustment = :manualPomodoroAdjustment,
                            due_date = :dueDate,
                            note = :note,
                            created_at = :createdAt,
                            updated_at = :updatedAt,
                            sync_seq = :syncSeq,
                            deleted_at = :deletedAt
                        WHERE id = :id
                        """)
                .param("id", row.id())
                .param("title", row.title())
                .param("subject", row.subject().name())
                .param("topicTag", row.topicTag())
                .param("status", row.status().name())
                .param("estimatedPomodoros", row.estimatedPomodoros())
                .param("manualPomodoroAdjustment", row.manualPomodoroAdjustment())
                .param("dueDate", row.dueDate())
                .param("note", row.note())
                .param("createdAt", row.createdAt())
                .param("updatedAt", row.updatedAt())
                .param("syncSeq", row.syncSeq())
                .param("deletedAt", row.deletedAt())
                .update();
    }

    public int countAutoPomodorosForTask(String taskId) {
        Integer count = jdbcClient.sql("""
                        SELECT COUNT(1) FROM study_sessions
                        WHERE task_id = :taskId
                          AND deleted_at IS NULL
                          AND status IN ('COMPLETED', 'MANUAL')
                        """)
                .param("taskId", taskId)
                .query(Integer.class)
                .single();
        return count == null ? 0 : count;
    }

    public Map<String, Integer> countAutoPomodorosByTaskIds(Collection<String> taskIds) {
        if (taskIds == null || taskIds.isEmpty()) {
            return Map.of();
        }
        List<String> idList = new ArrayList<>(taskIds);
        StringBuilder placeholders = new StringBuilder();
        for (int i = 0; i < idList.size(); i++) {
            if (i > 0) {
                placeholders.append(',');
            }
            placeholders.append(":id").append(i);
        }
        String sql = "SELECT task_id, COUNT(1) AS cnt FROM study_sessions "
                + "WHERE deleted_at IS NULL AND status IN ('COMPLETED', 'MANUAL') "
                + "AND task_id IN (" + placeholders + ") GROUP BY task_id";
        JdbcClient.StatementSpec spec = jdbcClient.sql(sql);
        for (int i = 0; i < idList.size(); i++) {
            spec = spec.param("id" + i, idList.get(i));
        }
        Map<String, Integer> counts = new HashMap<>();
        spec.query((rs, rowNum) -> Map.entry(rs.getString("task_id"), rs.getInt("cnt")))
                .list()
                .forEach(e -> counts.put(e.getKey(), e.getValue()));
        return counts;
    }

    private StudyTaskRow mapRow(ResultSet rs, int rowNum) throws SQLException {
        return new StudyTaskRow(
                rs.getString("id"),
                rs.getString("title"),
                Subject.valueOf(rs.getString("subject")),
                rs.getString("topic_tag"),
                TaskStatus.valueOf(rs.getString("status")),
                rs.getInt("estimated_pomodoros"),
                rs.getInt("manual_pomodoro_adjustment"),
                rs.getString("due_date"),
                rs.getString("note"),
                rs.getString("created_at"),
                rs.getString("updated_at"),
                rs.getLong("sync_seq"),
                rs.getString("deleted_at"));
    }
}
