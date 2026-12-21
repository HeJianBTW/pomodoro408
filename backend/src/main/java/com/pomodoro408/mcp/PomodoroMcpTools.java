package com.pomodoro408.mcp;

import com.pomodoro408.api.ApiException;
import com.pomodoro408.domain.ReviewCardDto;
import com.pomodoro408.service.ReviewCardService;
import com.pomodoro408.service.ReviewCardService.CardSummary;
import com.pomodoro408.service.ReviewCardService.CreateCard;
import com.pomodoro408.service.ReviewCardService.PatchCard;
import com.pomodoro408.domain.McpSessionView;
import com.pomodoro408.domain.PatchField;
import com.pomodoro408.domain.ReviewStatus;
import com.pomodoro408.domain.SessionStatus;
import com.pomodoro408.domain.StudyTaskDto;
import com.pomodoro408.domain.Subject;
import com.pomodoro408.domain.TaskStatus;
import com.pomodoro408.service.StatsService;
import com.pomodoro408.service.StatsService.StudySummary;
import com.pomodoro408.service.StatsService.WeaknessReport;
import com.pomodoro408.service.StudySessionService;
import com.pomodoro408.service.StudySessionService.McpSessionPage;
import com.pomodoro408.service.StudyTaskService;
import com.pomodoro408.service.StudyTaskService.CreateTaskCommand;
import com.pomodoro408.service.StudyTaskService.PatchTaskCommand;
import java.util.List;
import java.util.Map;
import java.util.function.Supplier;
import org.springframework.ai.tool.annotation.Tool;
import org.springframework.ai.tool.annotation.ToolParam;
import org.springframework.stereotype.Component;

@Component
public class PomodoroMcpTools {

    private final ReviewCardService cards;
    private final StatsService statsService;
    private final StudySessionService sessionService;
    private final StudyTaskService taskService;

    public PomodoroMcpTools(
            ReviewCardService cards,
            StatsService statsService,
            StudySessionService sessionService,
            StudyTaskService taskService) {
        this.cards = cards;
        this.statsService = statsService;
        this.sessionService = sessionService;
        this.taskService = taskService;
    }

    @Tool(name = "create_review_card", description = "Create an independent review card from notes without logging study time. Optional id is an idempotency UUID.")
    public CardSummary createReviewCard(
            String subject, String title,
            @ToolParam(required = false, description = "Coarse category/thread name (e.g. '计网', '408 OS', '设计模式'), NOT the single-card title.") String topicTag,
            @ToolParam(required = false) String rawNote,
            @ToolParam(required = false) String reviewHtml,
            @ToolParam(required = false) String sourceSessionId,
            @ToolParam(required = false) String id) {
        return execute(() -> {
            Subject parsedSubject = parseRequiredEnum(Subject.class, subject, "subject");
            String normalizedTopic = normalizeMcpTopicTag(parsedSubject, title, topicTag);
            return CardSummary.from(cards.create(new CreateCard(
                    id, sourceSessionId, parsedSubject, normalizedTopic, title, rawNote, reviewHtml)));
        });
    }

    private static String normalizeMcpTopicTag(Subject subject, String title, String topicTag) {
        String trimmedTag = topicTag == null ? "" : topicTag.trim();
        String trimmedTitle = title == null ? "" : title.trim();
        if (subject != Subject.GENERAL && (trimmedTag.isEmpty() || trimmedTag.equals(trimmedTitle))) {
            return switch (subject) {
                case CN -> "计网";
                case OS -> "408 OS";
                case CO -> "计组";
                case DS -> "数据结构";
                case GENERAL -> trimmedTag.isEmpty() ? null : trimmedTag;
            };
        }
        return topicTag;
    }

    @Tool(name = "list_review_cards", description = "List independent review card summaries without HTML. Page size 1..100.")
    public List<CardSummary> listReviewCards(
            @ToolParam(required = false) String subject,
            @ToolParam(required = false) String reviewStatus,
            @ToolParam(required = false) Integer limit,
            @ToolParam(required = false) Integer offset) {
        return execute(() -> cards.list(parseEnum(Subject.class, subject, "subject"),
                parseEnum(ReviewStatus.class, reviewStatus, "reviewStatus"),
                limit == null ? 20 : limit, offset == null ? 0 : offset));
    }

    @Tool(name = "get_review_card", description = "Fetch one independent review card including its HTML body.")
    public ReviewCardDto getReviewCard(String id) {
        return execute(() -> cards.get(id));
    }

    @Tool(name = "update_review_card", description = "Update review card fields. Omitted fields retain their values.")
    public CardSummary updateReviewCard(
            String id,
            @ToolParam(required = false) String subject,
            @ToolParam(required = false) String title,
            @ToolParam(required = false) String topicTag,
            @ToolParam(required = false) String rawNote,
            @ToolParam(required = false) String reviewHtml) {
        return execute(() -> CardSummary.from(cards.patch(id,
                new PatchCard(
                PatchField.ofNullable(parseEnum(Subject.class, subject, "subject")),
                PatchField.ofNullable(topicTag), PatchField.ofNullable(title),
                PatchField.ofNullable(rawNote), PatchField.ofNullable(reviewHtml)))));
    }

    @Tool(name = "mark_review_card", description = "Set REVIEWED or PENDING. Repeating the current state is idempotent.")
    public CardSummary markReviewCard(
            String id, String reviewStatus) {
        return execute(() -> CardSummary.from(cards.mark(id,
                parseRequiredEnum(ReviewStatus.class, reviewStatus, "reviewStatus"))));
    }

    @Tool(name = "delete_review_card", description = "Soft-delete a review card without deleting study records.")
    public Map<String, Object> deleteReviewCard(String id) {
        return execute(() -> { cards.delete(id); return Map.of("id", id, "deleted", true); });
    }

    @Tool(name = "get_study_summary", description = "Get 408 study summary statistics for a local date range.")
    public StudySummary getStudySummary(
            @ToolParam(required = false, description = "Start date yyyy-MM-dd, defaults to today") String fromDate,
            @ToolParam(required = false, description = "End date yyyy-MM-dd, defaults to today") String toDate,
            @ToolParam(required = false, description = "IANA timezone, defaults to Asia/Shanghai") String timezone) {
        return execute(() -> statsService.getSummary(fromDate, toDate, timezone));
    }

    @Tool(name = "list_study_sessions", description = "List non-deleted 408 study sessions ordered by startedAt DESC, id ASC. Omits raw reviewHtml blobs to keep context compact; check hasReview/reviewHtmlBytes.")
    public McpSessionPage listStudySessions(
            @ToolParam(required = false, description = "Subject filter: DS, CO, OS, CN, GENERAL") String subject,
            @ToolParam(required = false, description = "Status filter: COMPLETED, INTERRUPTED, MANUAL") String status,
            @ToolParam(required = false, description = "Start date yyyy-MM-dd") String fromDate,
            @ToolParam(required = false, description = "End date yyyy-MM-dd") String toDate,
            @ToolParam(required = false, description = "IANA timezone, defaults to Asia/Shanghai") String timezone,
            @ToolParam(required = false, description = "Page size 1..100, default 20") Integer limit,
            @ToolParam(required = false, description = "Page offset >= 0, default 0") Integer offset) {
        return execute(() -> sessionService.listSessionSummaries(
                parseEnum(Subject.class, subject, "subject"),
                parseEnum(SessionStatus.class, status, "status"),
                fromDate,
                toDate,
                timezone,
                limit == null ? 20 : limit,
                offset == null ? 0 : offset));
    }

    @Tool(name = "log_study_session", description = "Manually log a 408 study session with optional clientRequestId idempotency.")
    public McpSessionView logStudySession(
            @ToolParam(required = true, description = "Subject: DS, CO, OS, CN, GENERAL") String subject,
            @ToolParam(required = true, description = "Actual study minutes >= 1") Integer actualMinutes,
            @ToolParam(required = false, description = "Start UTC timestamp yyyy-MM-dd'T'HH:mm:ss.SSS'Z'") String startedAt,
            @ToolParam(required = false, description = "Topic tag <= 64 chars") String topicTag,
            @ToolParam(required = false, description = "Associated task UUID") String taskId,
            @ToolParam(required = false, description = "Optional study note") String note,
            @ToolParam(required = false, description = "Idempotency UUID used as session id") String clientRequestId) {
        return execute(() -> McpSessionView.from(sessionService.logMcpSession(
                parseRequiredEnum(Subject.class, subject, "subject"),
                actualMinutes,
                startedAt,
                topicTag,
                taskId,
                note,
                clientRequestId)));
    }

    @Tool(name = "update_study_session", description = "Update fields of an existing non-deleted study session.")
    public McpSessionView updateStudySession(
            @ToolParam(required = true, description = "Session UUID") String id,
            @ToolParam(required = false, description = "Subject: DS, CO, OS, CN, GENERAL") String subject,
            @ToolParam(required = false, description = "Topic tag <= 64 chars") String topicTag,
            @ToolParam(required = false, description = "Actual study minutes >= 1") Integer actualMinutes,
            @ToolParam(required = false, description = "Optional study note") String note) {
        return execute(() -> McpSessionView.from(sessionService.updateMcpSession(
                id,
                subject == null ? null : parseRequiredEnum(Subject.class, subject, "subject"),
                topicTag,
                actualMinutes,
                note)));
    }

    @Tool(name = "delete_study_session", description = "Soft-delete a study session by UUID.")
    public Map<String, Object> deleteStudySession(
            @ToolParam(required = true, description = "Session UUID") String id) {
        return execute(() -> {
            sessionService.deleteSession(id);
            return Map.of("deleted", true, "id", id);
        });
    }

    @Tool(name = "get_session_review_html", description = "Fetch the full stored HTML visual review card and review metadata for a single study session by UUID.")
    public SessionReviewDetail getSessionReviewHtml(
            @ToolParam(required = true, description = "Session UUID") String id) {
        return execute(() -> {
            var session = sessionService.getSession(id);
            return new SessionReviewDetail(
                    session.id(),
                    session.subject(),
                    session.topicTag(),
                    session.reviewStatus(),
                    session.reviewCount(),
                    session.lastReviewedAt(),
                    session.syncSeq(),
                    session.reviewHtml());
        });
    }

    @Tool(name = "save_session_review_html", description = "Attach or update a self-contained HTML visual review card (<= 512KB) for an existing study session. Preserves existing reviewStatus if omitted (defaults to PENDING when attaching for the first time).")
    public McpSessionView saveSessionReviewHtml(
            @ToolParam(required = true, description = "Session UUID") String id,
            @ToolParam(required = true, description = "Complete self-contained HTML document (<= 512KB) for the review card") String reviewHtml,
            @ToolParam(required = false, description = "Optional review status: PENDING or REVIEWED; omit to keep existing status (or default to PENDING for new cards)") String reviewStatus) {
        return execute(() -> McpSessionView.from(sessionService.saveReviewHtml(
                id,
                reviewHtml,
                parseEnum(ReviewStatus.class, reviewStatus, "reviewStatus"))));
    }

    @Tool(name = "mark_session_reviewed", description = "Mark a study session as REVIEWED (increments reviewCount) or reset to PENDING.")
    public McpSessionView markSessionReviewed(
            @ToolParam(required = true, description = "Session UUID") String id,
            @ToolParam(required = false, description = "Target review status: REVIEWED (default) or PENDING") String reviewStatus) {
        return execute(() -> McpSessionView.from(sessionService.markReviewed(
                id,
                reviewStatus == null || reviewStatus.isBlank()
                        ? ReviewStatus.REVIEWED
                        : parseRequiredEnum(ReviewStatus.class, reviewStatus, "reviewStatus"))));
    }

    @Tool(name = "list_study_tasks", description = "List non-deleted 408 study tasks with live completedPomodoros.")
    public List<StudyTaskDto> listStudyTasks(
            @ToolParam(required = false, description = "Subject filter: DS, CO, OS, CN, GENERAL") String subject,
            @ToolParam(required = false, description = "Status filter: TODO, IN_PROGRESS, DONE") String status) {
        return execute(() -> taskService.listTasks(
                parseEnum(Subject.class, subject, "subject"),
                parseEnum(TaskStatus.class, status, "status")));
    }

    @Tool(name = "create_study_task", description = "Create a new 408 study task.")
    public StudyTaskDto createStudyTask(
            @ToolParam(required = true, description = "Task title 1..120 chars") String title,
            @ToolParam(required = true, description = "Subject: DS, CO, OS, CN, GENERAL") String subject,
            @ToolParam(required = false, description = "Topic tag <= 64 chars") String topicTag,
            @ToolParam(required = false, description = "Estimated pomodoros >= 0, default 1") Integer estimatedPomodoros,
            @ToolParam(required = false, description = "Due date yyyy-MM-dd") String dueDate,
            @ToolParam(required = false, description = "Optional task note") String note) {
        return execute(() -> taskService.createTask(new CreateTaskCommand(
                null,
                title,
                parseRequiredEnum(Subject.class, subject, "subject"),
                topicTag,
                TaskStatus.TODO,
                estimatedPomodoros == null ? 1 : estimatedPomodoros,
                0,
                dueDate,
                note)));
    }

    @Tool(name = "update_study_task", description = "Update or soft-delete an existing 408 study task.")
    public Object updateStudyTask(
            @ToolParam(required = true, description = "Task UUID") String id,
            @ToolParam(required = false, description = "Task title 1..120 chars") String title,
            @ToolParam(required = false, description = "Subject: DS, CO, OS, CN, GENERAL") String subject,
            @ToolParam(required = false, description = "Topic tag <= 64 chars") String topicTag,
            @ToolParam(required = false, description = "Status: TODO, IN_PROGRESS, DONE") String status,
            @ToolParam(required = false, description = "Estimated pomodoros >= 0") Integer estimatedPomodoros,
            @ToolParam(required = false, description = "Manual pomodoro adjustment (signed integer)") Integer manualPomodoroAdjustment,
            @ToolParam(required = false, description = "Due date yyyy-MM-dd") String dueDate,
            @ToolParam(required = false, description = "Optional task note") String note,
            @ToolParam(required = false, description = "Set true to soft-delete the task") Boolean deleted) {
        return execute(() -> {
            if (Boolean.TRUE.equals(deleted)) {
                taskService.deleteTask(id);
                return Map.of("deleted", true, "id", id);
            }
            PatchTaskCommand cmd = new PatchTaskCommand(
                    PatchField.ofNullable(title),
                    subject == null ? PatchField.absent() : PatchField.of(parseRequiredEnum(Subject.class, subject, "subject")),
                    PatchField.ofNullable(topicTag),
                    status == null ? PatchField.absent() : PatchField.of(parseRequiredEnum(TaskStatus.class, status, "status")),
                    PatchField.ofNullable(estimatedPomodoros),
                    PatchField.ofNullable(manualPomodoroAdjustment),
                    PatchField.ofNullable(dueDate),
                    PatchField.ofNullable(note));
            return taskService.patchTask(id, cmd);
        });
    }

    @Tool(name = "get_subject_weakness_report", description = "Analyze 408 core subject study time, interrupt rate, overdue tasks, and weakest subject.")
    public WeaknessReport getSubjectWeaknessReport(
            @ToolParam(required = false, description = "Lookback days 1..365, default 14") Integer days,
            @ToolParam(required = false, description = "IANA timezone, defaults to Asia/Shanghai") String timezone) {
        return execute(() -> statsService.getWeaknessReport(days, timezone));
    }

    private <T> T execute(Supplier<T> action) {
        try {
            return action.get();
        } catch (ApiException ex) {
            throw new IllegalArgumentException(ex.getCode().name() + ": " + ex.getMessage(), ex);
        }
    }

    private <E extends Enum<E>> E parseEnum(Class<E> enumType, String raw, String fieldName) {
        if (raw == null || raw.isBlank()) {
            return null;
        }
        return parseRequiredEnum(enumType, raw, fieldName);
    }

    private <E extends Enum<E>> E parseRequiredEnum(Class<E> enumType, String raw, String fieldName) {
        if (raw == null || raw.isBlank()) {
            throw ApiException.validation(fieldName + " is required");
        }
        try {
            return Enum.valueOf(enumType, raw.trim());
        } catch (IllegalArgumentException ex) {
            throw ApiException.validation("Invalid " + fieldName + ": " + raw);
        }
    }

    public record SessionReviewDetail(
            String id,
            Subject subject,
            String topicTag,
            ReviewStatus reviewStatus,
            int reviewCount,
            String lastReviewedAt,
            long syncSeq,
            String reviewHtml) {}
}
