package com.pomodoro408.repository;

import com.pomodoro408.domain.StudyTaskRow;
import com.pomodoro408.domain.Subject;
import com.pomodoro408.domain.TaskStatus;
import com.pomodoro408.security.UserContext;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.Collection;
import java.util.EnumMap;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

@Repository
public class StudyTaskRepository {

    public record TaskWeaknessCounts(long unfinishedCount, long overdueCount) {}

    private final JdbcClient jdbcClient;

    public StudyTaskRepository(JdbcClient jdbcClient) {
        this.jdbcClient = jdbcClient;
    }

    public Optional<StudyTaskRow> findById(String id) {
        return jdbcClient.sql("SELECT * FROM study_tasks WHERE id = :id AND user_id = :userId")
                .param("id", id)
                .param("userId", UserContext.currentUserId())
                .query(this::mapRow)
                .optional();
    }

    public Optional<StudyTaskRow> findActiveById(String id) {
        return jdbcClient.sql("SELECT * FROM study_tasks WHERE id = :id AND user_id = :userId AND deleted_at IS NULL")
                .param("id", id)
                .param("userId", UserContext.currentUserId())
                .query(this::mapRow)
                .optional();
    }

    public boolean existsById(String id) {
        return jdbcClient.sql("SELECT 1 FROM study_tasks WHERE id = :id AND user_id = :userId LIMIT 1")
                .param("id", id)
                .param("userId", UserContext.currentUserId())
                .query(Integer.class)
                .optional()
                .isPresent();
    }

    public List<StudyTaskRow> findAllActive(Subject subject, TaskStatus status) {
        StringBuilder sql = new StringBuilder("SELECT * FROM study_tasks WHERE user_id = :userId AND deleted_at IS NULL");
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
        sql.append(" ORDER BY CASE WHEN due_date IS NULL THEN 1 ELSE 0 END ASC, due_date ASC, updated_at DESC, id ASC");
        return jdbcClient.sql(sql.toString()).params(params).query(this::mapRow).list();
    }

    public Map<Subject, TaskWeaknessCounts> countUnfinishedAndOverdueBySubject(String todayStr) {
        Map<Subject, TaskWeaknessCounts> result = new EnumMap<>(Subject.class);
        jdbcClient.sql("""
                        SELECT subject,
                               COUNT(1) AS unfinished_cnt,
                               SUM(CASE WHEN due_date IS NOT NULL AND due_date < :today THEN 1 ELSE 0 END) AS overdue_cnt
                        FROM study_tasks
                        WHERE user_id = :userId AND deleted_at IS NULL AND status <> 'DONE'
                        GROUP BY subject
                        """)
                .param("userId", UserContext.currentUserId())
                .param("today", todayStr)
                .query((rs, rowNum) -> Map.entry(
                        Subject.valueOf(rs.getString("subject")),
                        new TaskWeaknessCounts(rs.getLong("unfinished_cnt"), rs.getLong("overdue_cnt"))))
                .list()
                .forEach(e -> result.put(e.getKey(), e.getValue()));
        return result;
    }

    public List<StudyTaskRow> findBySyncSeqRange(long afterSeq, long upToSeq) {
        return jdbcClient.sql(
                        "SELECT * FROM study_tasks WHERE user_id = :userId AND sync_seq > :afterSeq AND sync_seq <= :upToSeq ORDER BY sync_seq ASC, id ASC")
                .param("userId", UserContext.currentUserId())
                .param("afterSeq", afterSeq)
                .param("upToSeq", upToSeq)
                .query(this::mapRow)
                .list();
    }

    public void insert(StudyTaskRow row) {
        jdbcClient.sql("""
                        INSERT INTO study_tasks (
                            id, user_id, title, subject, topic_tag, status,
                            estimated_pomodoros, manual_pomodoro_adjustment,
                            due_date, note, created_at, updated_at, sync_seq, deleted_at
                        ) VALUES (
                            :id, :userId, :title, :subject, :topicTag, :status,
                            :estimatedPomodoros, :manualPomodoroAdjustment,
                            :dueDate, :note, :createdAt, :updatedAt, :syncSeq, :deletedAt
                        )
                        """)
                .params(toParams(row))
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
                        WHERE id = :id AND user_id = :userId
                        """)
                .params(toParams(row))
                .update();
    }

    public int countAutoPomodorosForTask(String taskId) {
        Integer count = jdbcClient.sql("""
                        SELECT COUNT(1) FROM study_sessions
                        WHERE user_id = :userId
                          AND task_id = :taskId
                          AND deleted_at IS NULL
                          AND status IN ('COMPLETED', 'MANUAL')
                        """)
                .param("userId", UserContext.currentUserId())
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
        Map<String, Object> params = new HashMap<>(idList.size() * 2 + 2);
        params.put("userId", UserContext.currentUserId());
        for (int i = 0; i < idList.size(); i++) {
            if (i > 0) {
                placeholders.append(',');
            }
            String key = "id" + i;
            placeholders.append(':').append(key);
            params.put(key, idList.get(i));
        }
        String sql = "SELECT task_id, COUNT(1) AS cnt FROM study_sessions "
                + "WHERE user_id = :userId AND deleted_at IS NULL AND status IN ('COMPLETED', 'MANUAL') "
                + "AND task_id IN (" + placeholders + ") GROUP BY task_id";
        Map<String, Integer> counts = new HashMap<>();
        jdbcClient.sql(sql)
                .params(params)
                .query((rs, rowNum) -> Map.entry(rs.getString("task_id"), rs.getInt("cnt")))
                .list()
                .forEach(e -> counts.put(e.getKey(), e.getValue()));
        return counts;
    }

    private Map<String, Object> toParams(StudyTaskRow row) {
        Map<String, Object> params = new HashMap<>(18);
        params.put("id", row.id());
        params.put("userId", UserContext.currentUserId());
        params.put("title", row.title());
        params.put("subject", row.subject().name());
        params.put("topicTag", row.topicTag());
        params.put("status", row.status().name());
        params.put("estimatedPomodoros", row.estimatedPomodoros());
        params.put("manualPomodoroAdjustment", row.manualPomodoroAdjustment());
        params.put("dueDate", row.dueDate());
        params.put("note", row.note());
        params.put("createdAt", row.createdAt());
        params.put("updatedAt", row.updatedAt());
        params.put("syncSeq", row.syncSeq());
        params.put("deletedAt", row.deletedAt());
        return params;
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
