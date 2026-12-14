package com.pomodoro408.service;

import com.pomodoro408.api.ApiException;
import com.pomodoro408.api.ErrorCode;
import com.pomodoro408.domain.DomainValidator;
import com.pomodoro408.domain.ReviewCardDto;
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
import com.pomodoro408.repository.ReviewCardRepository;
import com.pomodoro408.repository.SyncSequenceRepository;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;

@Service
public class SyncService {

    private static final Logger log = LoggerFactory.getLogger(SyncService.class);
    private static final Duration MAX_CLOCK_SKEW = Duration.ofMinutes(5);

    private final StudyTaskRepository taskRepository;
    private final StudySessionRepository sessionRepository;
    private final SyncSequenceRepository syncSequenceRepository;
    private final StudyTaskService taskService;
    private final StudySessionService sessionService;
    private final ReviewCardRepository reviewCardRepository;
    private final ReviewCardService reviewCardService;
    private final AutoReviewCardService autoReviewCardService;

    public SyncService(
            StudyTaskRepository taskRepository,
            StudySessionRepository sessionRepository,
            SyncSequenceRepository syncSequenceRepository,
            StudyTaskService taskService,
            StudySessionService sessionService,
            ReviewCardRepository reviewCardRepository,
            ReviewCardService reviewCardService,
            AutoReviewCardService autoReviewCardService) {
        this.taskRepository = taskRepository;
        this.sessionRepository = sessionRepository;
        this.syncSequenceRepository = syncSequenceRepository;
        this.taskService = taskService;
        this.sessionService = sessionService;
        this.reviewCardRepository = reviewCardRepository;
        this.reviewCardService = reviewCardService;
        this.autoReviewCardService = autoReviewCardService;
    }

    @Transactional
    public SyncResponse sync(SyncRequest request) {
        if (request == null || request.lastSyncSeq() == null || request.lastSyncSeq() < 0) {
            throw ApiException.validation("lastSyncSeq must be >= 0");
        }
        long lastSyncSeq = request.lastSyncSeq();
        List<SyncTaskItem> incomingTasks = request.tasks() == null ? List.of() : request.tasks();
        List<SyncSessionItem> incomingSessions = request.sessions() == null ? List.of() : request.sessions();
        List<SyncReviewCardItem> incomingReviewCards = request.reviewCards() == null ? List.of() : request.reviewCards();
        boolean reviewCardSyncEnabled = request.reviewCardsAfterSeq() != null;
        long reviewCardsAfterSeq = reviewCardSyncEnabled ? request.reviewCardsAfterSeq() : 0;
        if (reviewCardSyncEnabled && (reviewCardsAfterSeq < 0 || reviewCardsAfterSeq > lastSyncSeq)) {
            throw ApiException.validation("reviewCardsAfterSeq must be between 0 and lastSyncSeq");
        }

        Instant serverNow = Instant.now();
        String serverTime = UtcTime.format(serverNow);
        Instant maxAllowedUpdatedAt = serverNow.plus(MAX_CLOCK_SKEW);

        List<StudyTaskRow> validatedTasks = new ArrayList<>(incomingTasks.size());
        for (SyncTaskItem item : incomingTasks) {
            validatedTasks.add(validateTaskItem(item, maxAllowedUpdatedAt, serverTime));
        }
        List<StudySessionDto> validatedSessions = new ArrayList<>(incomingSessions.size());
        for (SyncSessionItem item : incomingSessions) {
            validatedSessions.add(validateSessionItem(item, maxAllowedUpdatedAt, serverTime));
        }
        List<ReviewCardDto> validatedReviewCards = new ArrayList<>(incomingReviewCards.size());
        for (SyncReviewCardItem item : incomingReviewCards) {
            validatedReviewCards.add(validateReviewCardItem(item, maxAllowedUpdatedAt, serverTime));
        }

        List<String> acceptedTaskIds = new ArrayList<>();
        Map<String, StudyTaskRow> conflictTasks = new LinkedHashMap<>();
        for (StudyTaskRow incoming : validatedTasks) {
            processTask(incoming, acceptedTaskIds, conflictTasks);
        }

        List<String> acceptedSessionIds = new ArrayList<>();
        Map<String, StudySessionDto> conflictSessions = new LinkedHashMap<>();
        List<StudySessionDto> autoCardCandidates = new ArrayList<>();
        boolean allowAutoGen = request.autoGenerateCards();
        for (int index = 0; index < validatedSessions.size(); index++) {
            Long appliedSeq = incomingSessions.get(index).syncSeq();
            if (appliedSeq != null && (appliedSeq < 0 || appliedSeq > lastSyncSeq)) {
                throw ApiException.syncItemError("session", validatedSessions.get(index).id(),
                        "syncSeq must be between 0 and lastSyncSeq");
            }
            processSession(validatedSessions.get(index), acceptedSessionIds, conflictSessions,
                    appliedSeq == null ? 0 : appliedSeq, allowAutoGen, autoCardCandidates);
        }

        List<String> acceptedReviewCardIds = new ArrayList<>();
        Map<String, ReviewCardDto> conflictReviewCards = new LinkedHashMap<>();
        Map<String, ReviewCardDto> authoritativeReviewCards = new LinkedHashMap<>();
        for (int index = 0; index < validatedReviewCards.size(); index++) {
            SyncReviewCardItem item = incomingReviewCards.get(index);
            Long itemSeq = item.syncSeq();
            ReviewCardDto card = validatedReviewCards.get(index);
            if (itemSeq != null && (itemSeq < 0 || itemSeq > lastSyncSeq)) {
                throw ApiException.syncItemError("reviewCard", card.id(),
                        "syncSeq must be between 0 and lastSyncSeq");
            }
            Long reviewBaseSeq = item.reviewBaseSeq();
            if (reviewBaseSeq != null && (reviewBaseSeq < 0 || reviewBaseSeq > lastSyncSeq)) {
                throw ApiException.syncItemError("reviewCard", card.id(),
                        "reviewBaseSeq must be between 0 and lastSyncSeq");
            }
            ReviewCardService.SyncResult result = reviewCardService.sync(card,
                    Boolean.TRUE.equals(item.reviewOnlyUpdate()), reviewBaseSeq);
            if (result.accepted()) {
                acceptedReviewCardIds.add(card.id());
            } else {
                conflictReviewCards.put(result.card().id(), result.card());
            }
            if (result.includeAuthoritative()) {
                authoritativeReviewCards.put(result.card().id(), result.card());
            }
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

        Map<String, ReviewCardDto> responseReviewCards = new LinkedHashMap<>();
        if (reviewCardSyncEnabled) {
            for (ReviewCardDto row : reviewCardRepository.findBySyncSeqRange(reviewCardsAfterSeq, latestSyncSeq)) {
                responseReviewCards.put(row.id(), row);
            }
        }
        for (Map.Entry<String, ReviewCardDto> entry : conflictReviewCards.entrySet()) {
            responseReviewCards.putIfAbsent(entry.getKey(), entry.getValue());
        }
        for (Map.Entry<String, ReviewCardDto> entry : authoritativeReviewCards.entrySet()) {
            responseReviewCards.putIfAbsent(entry.getKey(), entry.getValue());
        }

        List<StudyTaskDto> enrichedTasks =
                taskService.enrichWithPomodoroCounts(new ArrayList<>(responseTaskRows.values()));

        log.info(
                "Sync completed lastSyncSeq={} latestSyncSeq={} acceptedTasks={} acceptedSessions={} acceptedReviewCards={} deltaTasks={} deltaSessions={} deltaReviewCards={}",
                lastSyncSeq,
                latestSyncSeq,
                acceptedTaskIds.size(),
                acceptedSessionIds.size(),
                acceptedReviewCardIds.size(),
                enrichedTasks.size(),
                responseSessions.size(),
                responseReviewCards.size());

        if (!autoCardCandidates.isEmpty()) {
            List<StudySessionDto> snapshot = List.copyOf(autoCardCandidates);
            if (TransactionSynchronizationManager.isSynchronizationActive()) {
                TransactionSynchronizationManager.registerSynchronization(new TransactionSynchronization() {
                    @Override
                    public void afterCommit() {
                        for (StudySessionDto candidate : snapshot) {
                            autoReviewCardService.enqueueIfEligible(candidate);
                        }
                    }
                });
            } else {
                for (StudySessionDto candidate : snapshot) {
                    autoReviewCardService.enqueueIfEligible(candidate);
                }
            }
        }

        return new SyncResponse(
                latestSyncSeq,
                serverTime,
                acceptedTaskIds,
                acceptedSessionIds,
                enrichedTasks,
                new ArrayList<>(responseSessions.values()),
                acceptedReviewCardIds,
                new ArrayList<>(responseReviewCards.values()));
    }

    private void processTask(
            StudyTaskRow incoming, List<String> acceptedTaskIds, Map<String, StudyTaskRow> conflictTasks) {
        Optional<StudyTaskRow> existingOpt = taskRepository.findById(incoming.id());
        if (existingOpt.isEmpty()) {
            long seq = syncSequenceRepository.nextSeq();
            taskRepository.insert(withTaskMeta(incoming, incoming.createdAt(), seq));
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
            taskRepository.update(withTaskMeta(incoming, existing.createdAt(), seq));
            acceptedTaskIds.add(incoming.id());
        } else {
            if (cmp == 0 && withTaskMeta(incoming, existing.createdAt(), existing.syncSeq()).equals(existing)) {
                acceptedTaskIds.add(incoming.id());
            }
            conflictTasks.put(existing.id(), existing);
        }
    }

    private void processSession(
            StudySessionDto incoming,
            List<String> acceptedSessionIds,
            Map<String, StudySessionDto> conflictSessions,
            long appliedSessionSeq,
            boolean allowAutoGen,
            List<StudySessionDto> autoCardCandidates) {
        if (incoming.taskId() != null && !taskRepository.existsById(incoming.taskId())) {
            throw ApiException.syncItemError(
                    "session", incoming.id(), "Referenced taskId does not exist: " + incoming.taskId());
        }

        Optional<StudySessionDto> existingOpt = sessionRepository.findById(incoming.id());
        if (existingOpt.isEmpty()) {
            long seq = syncSequenceRepository.nextSeq();
            StudySessionDto inserted = incoming.withSyncSeq(seq);
            sessionRepository.insert(inserted);
            acceptedSessionIds.add(incoming.id());
            if (allowAutoGen && autoReviewCardService.isEligibleForAutoGenerate(inserted)) {
                autoCardCandidates.add(inserted);
            }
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
            StudySessionDto merged = mergeSession(incoming, existing, seq, appliedSessionSeq);
            sessionRepository.update(merged);
            acceptedSessionIds.add(incoming.id());
            boolean hadNoNoteBefore = existing.note() == null || existing.note().trim().isEmpty();
            if (allowAutoGen && hadNoNoteBefore
                    && !sessionRepository.hasReviewCard(merged.id())
                    && autoReviewCardService.isEligibleForAutoGenerate(merged)) {
                autoCardCandidates.add(merged);
            }
        } else {
            if (cmp == 0 && mergeSession(incoming, existing, existing.syncSeq(), appliedSessionSeq).equals(existing)) {
                acceptedSessionIds.add(incoming.id());
            }
            conflictSessions.put(existing.id(), existing);
        }
    }

    private StudySessionDto mergeSession(StudySessionDto incoming, StudySessionDto existing, long seq, long appliedSessionSeq) {
        // Server-owned reviewHtml is authoritative whenever present, preventing stale client HTML overwrites
        // and letting clients omit reviewHtml on upload.
        String mergedReviewHtml = sessionRepository.hasReviewCard(existing.id()) || existing.reviewHtml() != null
                ? existing.reviewHtml() : incoming.reviewHtml();
        ReviewStatus mergedReviewStatus;
        int mergedReviewCount;
        String mergedLastReviewedAt;

        if (incoming.reviewStatus() == null || appliedSessionSeq < sessionRepository.reviewStateSeq(existing.id())) {
            // Preserve review state until the client has applied the latest review-changing row.
            mergedReviewStatus = existing.reviewStatus();
            mergedReviewCount = existing.reviewCount();
            mergedLastReviewedAt = existing.lastReviewedAt();
        } else if (incoming.reviewStatus() == ReviewStatus.PENDING && existing.reviewStatus() == ReviewStatus.REVIEWED) {
            // Explicit client undo / reset from REVIEWED back to PENDING: honor client's decremented count & restored timestamp.
            mergedReviewStatus = ReviewStatus.PENDING;
            mergedReviewCount = incoming.reviewCount();
            mergedLastReviewedAt = incoming.lastReviewedAt();
        } else {
            mergedReviewStatus = incoming.reviewStatus();
            mergedReviewCount = Math.max(incoming.reviewCount(), existing.reviewCount());
            mergedLastReviewedAt = maxIsoTimestamp(incoming.lastReviewedAt(), existing.lastReviewedAt());
        }

        return incoming.withIdentityAndReview(
                existing.createdAt(),
                seq,
                mergedReviewHtml,
                mergedReviewStatus,
                mergedReviewCount,
                mergedLastReviewedAt);
    }

    private static String maxIsoTimestamp(String a, String b) {
        if (a == null) {
            return b;
        }
        if (b == null) {
            return a;
        }
        return a.compareTo(b) >= 0 ? a : b;
    }

    private static StudyTaskRow withTaskMeta(StudyTaskRow row, String createdAt, long seq) {
        return new StudyTaskRow(
                row.id(),
                row.title(),
                row.subject(),
                row.topicTag(),
                row.status(),
                row.estimatedPomodoros(),
                row.manualPomodoroAdjustment(),
                row.dueDate(),
                row.note(),
                createdAt,
                row.updatedAt(),
                seq,
                row.deletedAt());
    }

    private StudyTaskRow validateTaskItem(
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

            checkClockSkew("task", id, updatedAt, maxAllowedUpdatedAt, serverTime);
            return new StudyTaskRow(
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
                    0L,
                    deletedAt);
        } catch (ApiException ex) {
            throw rethrowSyncValidation("task", rawId, ex);
        }
    }

    private StudySessionDto validateSessionItem(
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
            String reviewHtml = DomainValidator.optionalBoundedUtf8(
                    item.reviewHtml(), "reviewHtml", DomainValidator.MAX_REVIEW_HTML_BYTES);
            ReviewStatus reviewStatus = item.reviewStatus();
            int reviewCount = item.reviewCount() == null ? 0 : item.reviewCount();
            if (reviewCount < 0) {
                throw ApiException.validation("reviewCount must be >= 0");
            }
            String lastReviewedAt = item.lastReviewedAt() == null
                    ? null
                    : UtcTime.format(DomainValidator.parseUtc(item.lastReviewedAt(), "lastReviewedAt"));

            checkClockSkew("session", id, updatedAt, maxAllowedUpdatedAt, serverTime);
            return new StudySessionDto(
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
                    0L,
                    deletedAt,
                    reviewHtml,
                    reviewStatus,
                    reviewCount,
                    lastReviewedAt);
        } catch (ApiException ex) {
            throw rethrowSyncValidation("session", rawId, ex);
        }
    }

    private ReviewCardDto validateReviewCardItem(
            SyncReviewCardItem item, Instant maxAllowedUpdatedAt, String serverTime) {
        if (item == null) {
            throw ApiException.syncItemError("reviewCard", "", "Review card item must not be null");
        }
        String rawId = item.id() == null ? "" : item.id();
        try {
            String id = DomainValidator.requireUuid(item.id(), "id");
            String sourceSessionId = DomainValidator.optionalUuid(item.sourceSessionId(), "sourceSessionId");
            if (item.subject() == null || item.reviewStatus() == null) {
                throw ApiException.validation("subject and reviewStatus are required");
            }
            String topicTag = DomainValidator.optionalText(item.topicTag(), "topicTag", 64);
            String title = DomainValidator.requireText(item.title(), "title", 1, 120);
            String reviewHtml = DomainValidator.optionalBoundedUtf8(
                    item.reviewHtml(), "reviewHtml", DomainValidator.MAX_REVIEW_HTML_BYTES);
            if (item.reviewCount() == null || item.reviewCount() < 0) {
                throw ApiException.validation("reviewCount must be >= 0");
            }
            Instant createdAt = DomainValidator.parseUtc(item.createdAt(), "createdAt");
            Instant updatedAt = DomainValidator.parseUtc(item.updatedAt(), "updatedAt");
            String deletedAt = item.deletedAt() == null ? null
                    : UtcTime.format(DomainValidator.parseUtc(item.deletedAt(), "deletedAt"));
            String lastReviewedAt = item.lastReviewedAt() == null ? null
                    : UtcTime.format(DomainValidator.parseUtc(item.lastReviewedAt(), "lastReviewedAt"));
            checkClockSkew("reviewCard", id, updatedAt, maxAllowedUpdatedAt, serverTime);
            return new ReviewCardDto(id, sourceSessionId, item.subject(), topicTag, title, item.rawNote(),
                    reviewHtml, item.reviewStatus(), item.reviewCount(), lastReviewedAt,
                    UtcTime.format(createdAt), UtcTime.format(updatedAt),
                    item.syncSeq() == null ? -1L : item.syncSeq(), deletedAt);
        } catch (ApiException ex) {
            throw rethrowSyncValidation("reviewCard", rawId, ex);
        }
    }

    private static void checkClockSkew(
            String entityType, String id, Instant updatedAt, Instant maxAllowedUpdatedAt, String serverTime) {
        if (updatedAt.isAfter(maxAllowedUpdatedAt)) {
            throw ApiException.clockSkew(
                    "Client updatedAt exceeds server time + 5 minutes",
                    Map.of(
                            "entityType", entityType,
                            "id", id,
                            "updatedAt", UtcTime.format(updatedAt),
                            "serverTime", serverTime));
        }
    }

    private static ApiException rethrowSyncValidation(String entityType, String rawId, ApiException ex) {
        if (ex.getCode() == ErrorCode.CLOCK_SKEW_TOO_LARGE) {
            return ex;
        }
        return ApiException.syncItemError(entityType, rawId, ex.getMessage());
    }

    public record SyncRequest(Long lastSyncSeq, List<SyncTaskItem> tasks, List<SyncSessionItem> sessions,
            Long reviewCardsAfterSeq, List<SyncReviewCardItem> reviewCards, boolean autoGenerateCards) {
        public SyncRequest(Long lastSyncSeq, List<SyncTaskItem> tasks, List<SyncSessionItem> sessions) {
            this(lastSyncSeq, tasks, sessions, null, List.of(), true);
        }

        public SyncRequest(Long lastSyncSeq, List<SyncTaskItem> tasks, List<SyncSessionItem> sessions,
                Long reviewCardsAfterSeq, List<SyncReviewCardItem> reviewCards) {
            this(lastSyncSeq, tasks, sessions, reviewCardsAfterSeq, reviewCards, true);
        }
    }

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
            String lastReviewedAt, Long syncSeq) {}

    public record SyncReviewCardItem(
            String id,
            String sourceSessionId,
            Subject subject,
            String topicTag,
            String title,
            String rawNote,
            String reviewHtml,
            ReviewStatus reviewStatus,
            Integer reviewCount,
            String lastReviewedAt,
            String createdAt,
            String updatedAt,
            Long syncSeq,
            String deletedAt,
            Boolean reviewOnlyUpdate,
            Long reviewBaseSeq) {}

    public record SyncResponse(
            long latestSyncSeq,
            String serverTime,
            List<String> acceptedTaskIds,
            List<String> acceptedSessionIds,
            List<StudyTaskDto> tasks,
            List<StudySessionDto> sessions,
            List<String> acceptedReviewCardIds,
            List<ReviewCardDto> reviewCards) {}
}
