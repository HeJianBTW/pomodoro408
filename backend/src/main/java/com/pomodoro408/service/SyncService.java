package com.pomodoro408.service;

import com.pomodoro408.api.ApiException;
import com.pomodoro408.domain.DomainValidator;
import com.pomodoro408.domain.ReviewStatus;
import com.pomodoro408.domain.SessionMode;
import com.pomodoro408.domain.SessionSource;
import com.pomodoro408.domain.SessionStatus;
import com.pomodoro408.domain.StudySessionDto;
import com.pomodoro408.domain.StudyTaskDto;
import com.pomodoro408.domain.StudyTaskRow;
import com.pomodoro408.domain.Subject;
import com.pomodoro408.domain.TaskStatus;
import com.pomodoro408.domain.UtcTime;
import com.pomodoro408.repository.StudySessionRepository;
import com.pomodoro408.repository.StudyTaskRepository;
import com.pomodoro408.repository.SyncSequenceRepository;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
public class SyncService {

    private static final Logger log = LoggerFactory.getLogger(SyncService.class);
    private static final Duration MAX_CLOCK_SKEW = Duration.ofMinutes(5);

    private final StudyTaskRepository taskRepository;
    private final StudySessionRepository sessionRepository;
    private final SyncSequenceRepository syncSequenceRepository;
    private final StudyTaskService taskService;
    private final StudySessionService sessionService;

    public SyncService(
            StudyTaskRepository taskRepository,
            StudySessionRepository sessionRepository,
            SyncSequenceRepository syncSequenceRepository,
            StudyTaskService taskService,
            StudySessionService sessionService) {
        this.taskRepository = taskRepository;
        this.sessionRepository = sessionRepository;
        this.syncSequenceRepository = syncSequenceRepository;
        this.taskService = taskService;
        this.sessionService = sessionService;
    }

    @Transactional
    public SyncResponse sync(SyncRequest request) {
        if (request == null || request.lastSyncSeq() == null || request.lastSyncSeq() < 0) {
            throw ApiException.validation("lastSyncSeq must be >= 0");
        }
        long lastSyncSeq = request.lastSyncSeq();
        List<SyncTaskItem> incomingTasks = request.tasks() == null ? List.of() : request.tasks();
        List<SyncSessionItem> incomingSessions = request.sessions() == null ? List.of() : request.sessions();

        Instant serverNow = Instant.now();
        String serverTime = UtcTime.format(serverNow);
        Instant maxAllowedUpdatedAt = serverNow.plus(MAX_CLOCK_SKEW);

        List<ValidatedTask> validatedTasks = new ArrayList<>(incomingTasks.size());
        for (SyncTaskItem item : incomingTasks) {
            validatedTasks.add(validateTaskItem(item, maxAllowedUpdatedAt, serverTime));
        }
        List<ValidatedSession> validatedSessions = new ArrayList<>(incomingSessions.size());
        for (SyncSessionItem item : incomingSessions) {
            validatedSessions.add(validateSessionItem(item, maxAllowedUpdatedAt, serverTime));
        }

        List<String> acceptedTaskIds = new ArrayList<>();
        Map<String, StudyTaskRow> conflictTasks = new LinkedHashMap<>();
        for (ValidatedTask incoming : validatedTasks) {
            processTask(incoming, acceptedTaskIds, conflictTasks);
        }

        List<String> acceptedSessionIds = new ArrayList<>();
        Map<String, StudySessionDto> conflictSessions = new LinkedHashMap<>();
        for (ValidatedSession incoming : validatedSessions) {
            processSession(incoming, acceptedSessionIds, conflictSessions);
        }

        long latestSyncSeq = syncSequenceRepository.currentSeq();
        Map<String, StudyTaskRow> responseTaskRows = new LinkedHashMap<>();
        for (StudyTaskRow row : taskRepository.findBySyncSeqRange(lastSyncSeq, latestSyncSeq)) {
            responseTaskRows.put(row.id(), row);
        }
        for (Map.Entry<String, StudyTaskRow> entry : conflictTasks.entrySet()) {
            responseTaskRows.putIfAbsent(entry.getKey(), entry.getValue());
        }

        Map<String, StudySessionDto> responseSessions = new LinkedHashMap<>();
        for (StudySessionDto row : sessionRepository.findBySyncSeqRange(lastSyncSeq, latestSyncSeq)) {
            responseSessions.put(row.id(), row);
        }
        for (Map.Entry<String, StudySessionDto> entry : conflictSessions.entrySet()) {
            responseSessions.putIfAbsent(entry.getKey(), entry.getValue());
        }

        List<StudyTaskDto> enrichedTasks =
                taskService.enrichWithPomodoroCounts(new ArrayList<>(responseTaskRows.values()));

        log.info(
                "Sync completed lastSyncSeq={} latestSyncSeq={} acceptedTasks={} acceptedSessions={} deltaTasks={} deltaSessions={}",
                lastSyncSeq,
                latestSyncSeq,
                acceptedTaskIds.size(),
                acceptedSessionIds.size(),
                enrichedTasks.size(),
                responseSessions.size());

        return new SyncResponse(
                latestSyncSeq,
                serverTime,
                acceptedTaskIds,
                acceptedSessionIds,
                enrichedTasks,
                new ArrayList<>(responseSessions.values()));
    }

    private void processTask(
            ValidatedTask incoming, List<String> acceptedTaskIds, Map<String, StudyTaskRow> conflictTasks) {
        Optional<StudyTaskRow> existingOpt = taskRepository.findById(incoming.id());
        if (existingOpt.isEmpty()) {
            long seq = syncSequenceRepository.nextSeq();
            StudyTaskRow row = incoming.toRow(seq);
            taskRepository.insert(row);
            acceptedTaskIds.add(incoming.id());
            return;
        }

        StudyTaskRow existing = existingOpt.get();
        if (existing.deletedAt() != null) {
            if (incoming.deletedAt() != null) {
                acceptedTaskIds.add(incoming.id());
            }
            conflictTasks.put(existing.id(), existing);
            return;
        }

        int cmp = incoming.updatedAt().compareTo(existing.updatedAt());
        if (cmp > 0) {
            long seq = syncSequenceRepository.nextSeq();
            StudyTaskRow updated = new StudyTaskRow(
                    existing.id(),
                    incoming.title(),
                    incoming.subject(),
                    incoming.topicTag(),
                    incoming.status(),
                    incoming.estimatedPomodoros(),
                    incoming.manualPomodoroAdjustment(),
                    incoming.dueDate(),
                    incoming.note(),
                    existing.createdAt(),
                    incoming.updatedAt(),
                    seq,
                    incoming.deletedAt());
            taskRepository.update(updated);
            acceptedTaskIds.add(incoming.id());
        } else {
            if (cmp == 0 && matchesTaskContent(incoming, existing)) {
                acceptedTaskIds.add(incoming.id());
            }
            conflictTasks.put(existing.id(), existing);
        }
    }

    private void processSession(
            ValidatedSession incoming,
            List<String> acceptedSessionIds,
            Map<String, StudySessionDto> conflictSessions) {
        if (incoming.taskId() != null && !taskRepository.existsById(incoming.taskId())) {
            throw ApiException.syncItemError(
                    "session", incoming.id(), "Referenced taskId does not exist: " + incoming.taskId());
        }

        Optional<StudySessionDto> existingOpt = sessionRepository.findById(incoming.id());
        if (existingOpt.isEmpty()) {
            long seq = syncSequenceRepository.nextSeq();
            StudySessionDto row = incoming.toDto(seq);
            sessionRepository.insert(row);
            acceptedSessionIds.add(incoming.id());
            return;
        }

        StudySessionDto existing = existingOpt.get();
        if (existing.deletedAt() != null) {
            if (incoming.deletedAt() != null) {
                acceptedSessionIds.add(incoming.id());
            }
            conflictSessions.put(existing.id(), existing);
            return;
        }

        int cmp = incoming.updatedAt().compareTo(existing.updatedAt());
        if (cmp > 0) {
            long seq = syncSequenceRepository.nextSeq();
            // Preserve server-attached reviewHtml if an older client sends null reviewHtml
            String mergedReviewHtml = incoming.reviewHtml() != null ? incoming.reviewHtml() : existing.reviewHtml();
            ReviewStatus mergedReviewStatus = incoming.reviewStatus() != null
                    ? incoming.reviewStatus()
                    : (mergedReviewHtml != null ? existing.reviewStatus() : null);
            int mergedReviewCount = Math.max(incoming.reviewCount(), existing.reviewCount());
            String mergedLastReviewedAt = incoming.lastReviewedAt() != null
                    ? incoming.lastReviewedAt()
                    : existing.lastReviewedAt();
            StudySessionDto updated = new StudySessionDto(
                    existing.id(),
                    incoming.subject(),
                    incoming.topicTag(),
                    incoming.taskId(),
                    incoming.mode(),
                    incoming.status(),
                    incoming.plannedMinutes(),
                    incoming.actualSeconds(),
                    incoming.startedAt(),
                    incoming.endedAt(),
                    incoming.interruptReason(),
                    incoming.note(),
                    incoming.source(),
                    existing.createdAt(),
                    incoming.updatedAt(),
                    seq,
                    incoming.deletedAt(),
                    mergedReviewHtml,
                    mergedReviewStatus,
                    mergedReviewCount,
                    mergedLastReviewedAt);
            sessionRepository.update(updated);
            acceptedSessionIds.add(incoming.id());
        } else {
            if (cmp == 0 && matchesSessionContent(incoming, existing)) {
                acceptedSessionIds.add(incoming.id());
            }
            conflictSessions.put(existing.id(), existing);
        }
    }

    private ValidatedTask validateTaskItem(
            SyncTaskItem item, Instant maxAllowedUpdatedAt, String serverTime) {
        if (item == null) {
            throw ApiException.syncItemError("task", "", "Task item must not be null");
        }
        String rawId = item.id() == null ? "" : item.id();
        try {
            String id = DomainValidator.requireUuid(item.id(), "id");
            String title = DomainValidator.requireText(item.title(), "title", 1, 120);
            if (item.subject() == null) {
                throw ApiException.validation("subject is required");
            }
            String topicTag = DomainValidator.optionalText(item.topicTag(), "topicTag", 64);
            if (item.status() == null) {
                throw ApiException.validation("status is required");
            }
            if (item.estimatedPomodoros() == null || item.estimatedPomodoros() < 0) {
                throw ApiException.validation("estimatedPomodoros must be >= 0");
            }
            int manualAdj = item.manualPomodoroAdjustment() == null ? 0 : item.manualPomodoroAdjustment();
            String dueDate = DomainValidator.optionalDateString(item.dueDate(), "dueDate");
            String note = DomainValidator.optionalUnlimitedText(item.note());
            Instant createdAt = DomainValidator.parseUtc(item.createdAt(), "createdAt");
            Instant updatedAt = DomainValidator.parseUtc(item.updatedAt(), "updatedAt");
            String deletedAt = item.deletedAt() == null
                    ? null
                    : UtcTime.format(DomainValidator.parseUtc(item.deletedAt(), "deletedAt"));

            if (updatedAt.isAfter(maxAllowedUpdatedAt)) {
                throw ApiException.clockSkew(
                        "Client updatedAt exceeds server time + 5 minutes",
                        Map.of(
                                "entityType", "task",
                                "id", id,
                                "updatedAt", UtcTime.format(updatedAt),
                                "serverTime", serverTime));
            }
            return new ValidatedTask(
                    id,
                    title,
                    item.subject(),
                    topicTag,
                    item.status(),
                    item.estimatedPomodoros(),
                    manualAdj,
                    dueDate,
                    note,
                    UtcTime.format(createdAt),
                    UtcTime.format(updatedAt),
                    deletedAt);
        } catch (ApiException ex) {
            if (ex.getCode() == com.pomodoro408.api.ErrorCode.CLOCK_SKEW_TOO_LARGE) {
                throw ex;
            }
            throw ApiException.syncItemError("task", rawId, ex.getMessage());
        }
    }

    private ValidatedSession validateSessionItem(
            SyncSessionItem item, Instant maxAllowedUpdatedAt, String serverTime) {
        if (item == null) {
            throw ApiException.syncItemError("session", "", "Session item must not be null");
        }
        String rawId = item.id() == null ? "" : item.id();
        try {
            String id = DomainValidator.requireUuid(item.id(), "id");
            if (item.subject() == null) {
                throw ApiException.validation("subject is required");
            }
            String topicTag = DomainValidator.optionalText(item.topicTag(), "topicTag", 64);
            String taskId = DomainValidator.optionalUuid(item.taskId(), "taskId");
            if (item.mode() == null) {
                throw ApiException.validation("mode is required");
            }
            if (item.status() == null) {
                throw ApiException.validation("status is required");
            }
            if (item.plannedMinutes() == null) {
                throw ApiException.validation("plannedMinutes is required");
            }
            sessionService.validatePlannedMinutes(item.mode(), item.status(), item.plannedMinutes());
            if (item.actualSeconds() == null || item.actualSeconds() < 1) {
                throw ApiException.validation("actualSeconds must be >= 1");
            }
            Instant startedAt = DomainValidator.parseUtc(item.startedAt(), "startedAt");
            Instant endedAt = DomainValidator.parseUtc(item.endedAt(), "endedAt");
            if (endedAt.isBefore(startedAt)) {
                throw ApiException.validation("endedAt must be >= startedAt");
            }
            String interruptReason = DomainValidator.optionalText(item.interruptReason(), "interruptReason", 128);
            String note = DomainValidator.optionalUnlimitedText(item.note());
            if (item.source() == null) {
                throw ApiException.validation("source is required");
            }
            Instant createdAt = DomainValidator.parseUtc(item.createdAt(), "createdAt");
            Instant updatedAt = DomainValidator.parseUtc(item.updatedAt(), "updatedAt");
            String deletedAt = item.deletedAt() == null
                    ? null
                    : UtcTime.format(DomainValidator.parseUtc(item.deletedAt(), "deletedAt"));
            String reviewHtml = DomainValidator.optionalUnlimitedText(item.reviewHtml());
            ReviewStatus reviewStatus = item.reviewStatus();
            int reviewCount = item.reviewCount() == null ? 0 : item.reviewCount();
            if (reviewCount < 0) {
                throw ApiException.validation("reviewCount must be >= 0");
            }
            String lastReviewedAt = item.lastReviewedAt() == null
                    ? null
                    : UtcTime.format(DomainValidator.parseUtc(item.lastReviewedAt(), "lastReviewedAt"));

            if (updatedAt.isAfter(maxAllowedUpdatedAt)) {
                throw ApiException.clockSkew(
                        "Client updatedAt exceeds server time + 5 minutes",
                        Map.of(
                                "entityType", "session",
                                "id", id,
                                "updatedAt", UtcTime.format(updatedAt),
                                "serverTime", serverTime));
            }
            return new ValidatedSession(
                    id,
                    item.subject(),
                    topicTag,
                    taskId,
                    item.mode(),
                    item.status(),
                    item.plannedMinutes(),
                    item.actualSeconds(),
                    UtcTime.format(startedAt),
                    UtcTime.format(endedAt),
                    interruptReason,
                    note,
                    item.source(),
                    UtcTime.format(createdAt),
                    UtcTime.format(updatedAt),
                    deletedAt,
                    reviewHtml,
                    reviewStatus,
                    reviewCount,
                    lastReviewedAt);
        } catch (ApiException ex) {
            if (ex.getCode() == com.pomodoro408.api.ErrorCode.CLOCK_SKEW_TOO_LARGE) {
                throw ex;
            }
            throw ApiException.syncItemError("session", rawId, ex.getMessage());
        }
    }

    private boolean matchesTaskContent(ValidatedTask a, StudyTaskRow b) {
        return Objects.equals(a.title(), b.title())
                && a.subject() == b.subject()
                && Objects.equals(a.topicTag(), b.topicTag())
                && a.status() == b.status()
                && a.estimatedPomodoros() == b.estimatedPomodoros()
                && a.manualPomodoroAdjustment() == b.manualPomodoroAdjustment()
                && Objects.equals(a.dueDate(), b.dueDate())
                && Objects.equals(a.note(), b.note())
                && Objects.equals(a.deletedAt(), b.deletedAt());
    }

    private boolean matchesSessionContent(ValidatedSession a, StudySessionDto b) {
        return a.subject() == b.subject()
                && Objects.equals(a.topicTag(), b.topicTag())
                && Objects.equals(a.taskId(), b.taskId())
                && a.mode() == b.mode()
                && a.status() == b.status()
                && a.plannedMinutes() == b.plannedMinutes()
                && a.actualSeconds() == b.actualSeconds()
                && Objects.equals(a.startedAt(), b.startedAt())
                && Objects.equals(a.endedAt(), b.endedAt())
                && Objects.equals(a.interruptReason(), b.interruptReason())
                && Objects.equals(a.note(), b.note())
                && a.source() == b.source()
                && Objects.equals(a.deletedAt(), b.deletedAt())
                && Objects.equals(a.reviewHtml(), b.reviewHtml())
                && a.reviewStatus() == b.reviewStatus()
                && a.reviewCount() == b.reviewCount()
                && Objects.equals(a.lastReviewedAt(), b.lastReviewedAt());
    }

    private record ValidatedTask(
            String id,
            String title,
            Subject subject,
            String topicTag,
            TaskStatus status,
            int estimatedPomodoros,
            int manualPomodoroAdjustment,
            String dueDate,
            String note,
            String createdAt,
            String updatedAt,
            String deletedAt) {

        StudyTaskRow toRow(long seq) {
            return new StudyTaskRow(
                    id, title, subject, topicTag, status, estimatedPomodoros,
                    manualPomodoroAdjustment, dueDate, note, createdAt, updatedAt, seq, deletedAt);
        }
    }

    private record ValidatedSession(
            String id,
            Subject subject,
            String topicTag,
            String taskId,
            SessionMode mode,
            SessionStatus status,
            int plannedMinutes,
            int actualSeconds,
            String startedAt,
            String endedAt,
            String interruptReason,
            String note,
            SessionSource source,
            String createdAt,
            String updatedAt,
            String deletedAt,
            String reviewHtml,
            ReviewStatus reviewStatus,
            int reviewCount,
            String lastReviewedAt) {

        StudySessionDto toDto(long seq) {
            return new StudySessionDto(
                    id, subject, topicTag, taskId, mode, status, plannedMinutes,
                    actualSeconds, startedAt, endedAt, interruptReason, note, source,
                    createdAt, updatedAt, seq, deletedAt, reviewHtml, reviewStatus, reviewCount, lastReviewedAt);
        }
    }

    public record SyncRequest(Long lastSyncSeq, List<SyncTaskItem> tasks, List<SyncSessionItem> sessions) {}

    public record SyncTaskItem(
            String id,
            String title,
            Subject subject,
            String topicTag,
            TaskStatus status,
            Integer estimatedPomodoros,
            Integer manualPomodoroAdjustment,
            String dueDate,
            String note,
            String createdAt,
            String updatedAt,
            String deletedAt) {}

    public record SyncSessionItem(
            String id,
            Subject subject,
            String topicTag,
            String taskId,
            SessionMode mode,
            SessionStatus status,
            Integer plannedMinutes,
            Integer actualSeconds,
            String startedAt,
            String endedAt,
            String interruptReason,
            String note,
            SessionSource source,
            String createdAt,
            String updatedAt,
            String deletedAt,
            String reviewHtml,
            ReviewStatus reviewStatus,
            Integer reviewCount,
            String lastReviewedAt) {}

    public record SyncResponse(
            long latestSyncSeq,
            String serverTime,
            List<String> acceptedTaskIds,
            List<String> acceptedSessionIds,
            List<StudyTaskDto> tasks,
            List<StudySessionDto> sessions) {}
}
