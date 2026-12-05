package com.pomodoro408.service;

import com.pomodoro408.api.ApiException;
import com.pomodoro408.domain.DomainValidator;
import com.pomodoro408.domain.McpSessionView;
import com.pomodoro408.domain.PatchField;
import com.pomodoro408.domain.ReviewStatus;
import com.pomodoro408.domain.SessionMode;
import com.pomodoro408.domain.SessionSource;
import com.pomodoro408.domain.SessionStatus;
import com.pomodoro408.domain.StudySessionDto;
import com.pomodoro408.domain.Subject;
import com.pomodoro408.domain.UtcTime;
import com.pomodoro408.repository.McpIdempotencyRepository;
import com.pomodoro408.repository.StudySessionRepository;
import com.pomodoro408.repository.StudyTaskRepository;
import com.pomodoro408.repository.SyncSequenceRepository;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
public class StudySessionService {

    private static final Logger log = LoggerFactory.getLogger(StudySessionService.class);
    private static final int MAX_ACTUAL_MINUTES = Integer.MAX_VALUE / 60;

    private final StudySessionRepository sessionRepository;
    private final StudyTaskRepository taskRepository;
    private final SyncSequenceRepository syncSequenceRepository;
    private final McpIdempotencyRepository idempotencyRepository;

    public StudySessionService(
            StudySessionRepository sessionRepository,
            StudyTaskRepository taskRepository,
            SyncSequenceRepository syncSequenceRepository,
            McpIdempotencyRepository idempotencyRepository) {
        this.sessionRepository = sessionRepository;
        this.taskRepository = taskRepository;
        this.syncSequenceRepository = syncSequenceRepository;
        this.idempotencyRepository = idempotencyRepository;
    }

    public SessionPage listSessions(
            Subject subject,
            SessionStatus status,
            String fromDate,
            String toDate,
            String timezone,
            int limit,
            int offset) {
        DateRange range = validateListParams(fromDate, toDate, timezone, limit, offset);
        List<StudySessionDto> items =
                sessionRepository.findActiveFiltered(subject, status, range.fromUtc(), range.toUtc(), limit, offset);
        long total = sessionRepository.countActiveFiltered(subject, status, range.fromUtc(), range.toUtc());
        return new SessionPage(items, total, limit, offset);
    }

    public McpSessionPage listSessionSummaries(
            Subject subject,
            SessionStatus status,
            String fromDate,
            String toDate,
            String timezone,
            int limit,
            int offset) {
        DateRange range = validateListParams(fromDate, toDate, timezone, limit, offset);
        List<McpSessionView> items = sessionRepository.findActiveFilteredSummaries(
                subject, status, range.fromUtc(), range.toUtc(), limit, offset);
        long total = sessionRepository.countActiveFiltered(subject, status, range.fromUtc(), range.toUtc());
        return new McpSessionPage(items, total, limit, offset);
    }

    private DateRange validateListParams(
            String fromDate, String toDate, String timezone, int limit, int offset) {
        if (limit < 1 || limit > 100) {
            throw ApiException.validation("limit must be between 1 and 100");
        }
        if (offset < 0) {
            throw ApiException.validation("offset must be >= 0");
        }
        ZoneId zone = DomainValidator.parseTimezone(timezone);
        LocalDate from = fromDate == null ? null : DomainValidator.parseDate(fromDate, "fromDate");
        LocalDate to = toDate == null ? null : DomainValidator.parseDate(toDate, "toDate");
        if (from != null && to != null && from.isAfter(to)) {
            throw ApiException.validation("fromDate must be <= toDate");
        }
        String fromUtc = from == null ? null : DomainValidator.startOfDayUtc(from, zone);
        String toUtc = to == null ? null : DomainValidator.startOfNextDayUtc(to, zone);
        return new DateRange(fromUtc, toUtc);
    }

    private record DateRange(String fromUtc, String toUtc) {}

    public StudySessionDto getSession(String id) {
        String validId = DomainValidator.requireUuid(id, "id");
        return sessionRepository
                .findActiveById(validId)
                .orElseThrow(() -> ApiException.notFound("Session not found: " + validId));
    }

    @Transactional
    public StudySessionDto createSession(CreateSessionCommand cmd) {
        String id = cmd.id() == null ? UUID.randomUUID().toString() : DomainValidator.requireUuid(cmd.id(), "id");
        if (sessionRepository.findById(id).isPresent()) {
            throw ApiException.idempotencyConflict("Session already exists: " + id);
        }
        if (cmd.subject() == null) {
            throw ApiException.validation("subject is required");
        }
        if (cmd.mode() == null) {
            throw ApiException.validation("mode is required");
        }
        if (cmd.status() == null) {
            throw ApiException.validation("status is required");
        }
        String topicTag = DomainValidator.optionalText(cmd.topicTag(), "topicTag", 64);
        String taskId = DomainValidator.optionalUuid(cmd.taskId(), "taskId");
        validateTaskReference(taskId);

        int plannedMinutes = cmd.plannedMinutes() == null ? 0 : cmd.plannedMinutes();
        validatePlannedMinutes(cmd.mode(), cmd.status(), plannedMinutes);

        if (cmd.actualSeconds() == null || cmd.actualSeconds() < 1) {
            throw ApiException.validation("actualSeconds must be >= 1");
        }
        Instant started = DomainValidator.parseUtc(cmd.startedAt(), "startedAt");
        Instant ended = DomainValidator.parseUtc(cmd.endedAt(), "endedAt");
        if (ended.isBefore(started)) {
            throw ApiException.validation("endedAt must be >= startedAt");
        }
        String interruptReason = DomainValidator.optionalText(cmd.interruptReason(), "interruptReason", 128);
        String note = DomainValidator.optionalUnlimitedText(cmd.note());
        SessionSource source = cmd.source() == null ? SessionSource.API : cmd.source();

        String now = UtcTime.nowString();
        long seq = syncSequenceRepository.nextSeq();
        StudySessionDto row = new StudySessionDto(
                id,
                cmd.subject(),
                topicTag,
                taskId,
                cmd.mode(),
                cmd.status(),
                plannedMinutes,
                cmd.actualSeconds(),
                UtcTime.format(started),
                UtcTime.format(ended),
                interruptReason,
                note,
                source,
                now,
                now,
                seq,
                null,
                null,
                null,
                0,
                null);
        sessionRepository.insert(row);
        log.info("Created study session id={} subject={} status={} syncSeq={}", id, cmd.subject(), cmd.status(), seq);
        return row;
    }

    @Transactional
    public StudySessionDto patchSession(String id, PatchSessionCommand cmd) {
        String validId = DomainValidator.requireUuid(id, "id");
        StudySessionDto existing = sessionRepository
                .findActiveById(validId)
                .orElseThrow(() -> ApiException.notFound("Session not found: " + validId));
        return applyPatch(existing, cmd);
    }

    private StudySessionDto applyPatch(StudySessionDto existing, PatchSessionCommand cmd) {
        Subject subject = existing.subject();
        if (cmd.subject().isPresent()) {
            if (cmd.subject().getValue() == null) {
                throw ApiException.validation("subject must not be null");
            }
            subject = cmd.subject().getValue();
        }

        String topicTag = cmd.topicTag().isPresent()
                ? DomainValidator.optionalText(cmd.topicTag().getValue(), "topicTag", 64)
                : existing.topicTag();

        String taskId = existing.taskId();
        if (cmd.taskId().isPresent()) {
            taskId = DomainValidator.optionalUuid(cmd.taskId().getValue(), "taskId");
            validateTaskReference(taskId);
        }

        SessionMode mode = existing.mode();
        if (cmd.mode().isPresent()) {
            if (cmd.mode().getValue() == null) {
                throw ApiException.validation("mode must not be null");
            }
            mode = cmd.mode().getValue();
        }

        SessionStatus status = existing.status();
        if (cmd.status().isPresent()) {
            if (cmd.status().getValue() == null) {
                throw ApiException.validation("status must not be null");
            }
            status = cmd.status().getValue();
        }

        int plannedMinutes = existing.plannedMinutes();
        if (cmd.plannedMinutes().isPresent()) {
            Integer v = cmd.plannedMinutes().getValue();
            if (v == null) {
                throw ApiException.validation("plannedMinutes must not be null");
            }
            plannedMinutes = v;
        }
        validatePlannedMinutes(mode, status, plannedMinutes);

        int actualSeconds = existing.actualSeconds();
        if (cmd.actualSeconds().isPresent()) {
            Integer v = cmd.actualSeconds().getValue();
            if (v == null || v < 1) {
                throw ApiException.validation("actualSeconds must be >= 1");
            }
            actualSeconds = v;
        }

        Instant started = cmd.startedAt().isPresent()
                ? DomainValidator.parseUtc(cmd.startedAt().getValue(), "startedAt")
                : UtcTime.parse(existing.startedAt());
        Instant ended = cmd.endedAt().isPresent()
                ? DomainValidator.parseUtc(cmd.endedAt().getValue(), "endedAt")
                : UtcTime.parse(existing.endedAt());
        if (ended.isBefore(started)) {
            throw ApiException.validation("endedAt must be >= startedAt");
        }

        String interruptReason = cmd.interruptReason().isPresent()
                ? DomainValidator.optionalText(cmd.interruptReason().getValue(), "interruptReason", 128)
                : existing.interruptReason();

        String note = cmd.note().isPresent()
                ? DomainValidator.optionalUnlimitedText(cmd.note().getValue())
                : existing.note();

        String now = UtcTime.nowString();
        long seq = syncSequenceRepository.nextSeq();
        StudySessionDto updated = new StudySessionDto(
                existing.id(),
                subject,
                topicTag,
                taskId,
                mode,
                status,
                plannedMinutes,
                actualSeconds,
                UtcTime.format(started),
                UtcTime.format(ended),
                interruptReason,
                note,
                existing.source(),
                existing.createdAt(),
                now,
                seq,
                null,
                existing.reviewHtml(),
                existing.reviewStatus(),
                existing.reviewCount(),
                existing.lastReviewedAt());
        sessionRepository.update(updated);
        log.info("Updated study session id={} syncSeq={}", existing.id(), seq);
        return updated;
    }

    @Transactional
    public void deleteSession(String id) {
        String validId = DomainValidator.requireUuid(id, "id");
        StudySessionDto existing = sessionRepository
                .findActiveById(validId)
                .orElseThrow(() -> ApiException.notFound("Session not found: " + validId));
        String now = UtcTime.nowString();
        long seq = syncSequenceRepository.nextSeq();
        sessionRepository.update(existing.softDeleted(now, seq));
        log.info("Soft-deleted study session id={} syncSeq={}", validId, seq);
    }

    @Transactional
    public StudySessionDto logMcpSession(
            Subject subject,
            Integer actualMinutes,
            String startedAtStr,
            String topicTagRaw,
            String taskIdRaw,
            String noteRaw,
            String clientRequestIdRaw) {
        if (subject == null) {
            throw ApiException.validation("subject is required");
        }
        if (actualMinutes == null || actualMinutes < 1 || actualMinutes > MAX_ACTUAL_MINUTES) {
            throw ApiException.validation("actualMinutes must be between 1 and " + MAX_ACTUAL_MINUTES);
        }
        String topicTag = DomainValidator.optionalText(topicTagRaw, "topicTag", 64);
        String taskId = DomainValidator.optionalUuid(taskIdRaw, "taskId");
        String note = DomainValidator.optionalUnlimitedText(noteRaw);
        int actualSeconds = actualMinutes * 60;

        boolean hasClientRequestId = clientRequestIdRaw != null;
        String id = hasClientRequestId
                ? DomainValidator.requireUuid(clientRequestIdRaw, "clientRequestId")
                : UUID.randomUUID().toString();

        String explicitStarted = null;
        Instant explicitStartedInstant = null;
        if (startedAtStr != null) {
            explicitStartedInstant = DomainValidator.parseUtc(startedAtStr, "startedAt");
            explicitStarted = UtcTime.format(explicitStartedInstant);
        }

        String fingerprint = buildMcpFingerprint(subject, actualMinutes, explicitStarted, topicTag, taskId, note);

        Optional<StudySessionDto> existingOpt = sessionRepository.findById(id);
        if (existingOpt.isPresent()) {
            StudySessionDto existing = existingOpt.get();
            if (existing.deletedAt() != null) {
                throw ApiException.idempotencyConflict(
                        "Cannot replay soft-deleted session for clientRequestId: " + id);
            }
            Optional<String> storedFingerprint = idempotencyRepository.findFingerprint(id);
            if (storedFingerprint.isEmpty() || !storedFingerprint.get().equals(fingerprint)) {
                throw ApiException.idempotencyConflict(
                        "Parameters differ for existing clientRequestId: " + id);
            }
            return existing;
        }

        Instant started = explicitStartedInstant != null
                ? explicitStartedInstant
                : Instant.now().truncatedTo(ChronoUnit.MILLIS).minusSeconds(actualSeconds);
        String formattedStarted = DomainValidator.formatUtc(started, "startedAt");
        String formattedEnded = DomainValidator.formatUtc(started.plusSeconds(actualSeconds), "endedAt");

        validateTaskReference(taskId);
        String now = UtcTime.nowString();
        long seq = syncSequenceRepository.nextSeq();
        StudySessionDto row = new StudySessionDto(
                id,
                subject,
                topicTag,
                taskId,
                SessionMode.POMODORO,
                SessionStatus.MANUAL,
                0,
                actualSeconds,
                formattedStarted,
                formattedEnded,
                null,
                note,
                SessionSource.MCP,
                now,
                now,
                seq,
                null,
                null,
                null,
                0,
                null);
        sessionRepository.insert(row);
        if (hasClientRequestId) {
            idempotencyRepository.insert(id, fingerprint, now);
        }
        log.info("Logged MCP study session id={} subject={} actualSeconds={} syncSeq={}", id, subject, actualSeconds, seq);
        return row;
    }

    @Transactional
    public StudySessionDto updateMcpSession(
            String id, Subject subject, String topicTag, Integer actualMinutes, String note) {
        String validId = DomainValidator.requireUuid(id, "id");
        StudySessionDto existing = sessionRepository
                .findActiveById(validId)
                .orElseThrow(() -> ApiException.notFound("Session not found: " + validId));

        PatchField<Integer> actualSecondsField = PatchField.absent();
        PatchField<String> endedAtField = PatchField.absent();
        if (actualMinutes != null) {
            if (actualMinutes < 1 || actualMinutes > MAX_ACTUAL_MINUTES) {
                throw ApiException.validation("actualMinutes must be between 1 and " + MAX_ACTUAL_MINUTES);
            }
            int newSeconds = actualMinutes * 60;
            Instant newEnd = UtcTime.parse(existing.startedAt()).plusSeconds(newSeconds);
            actualSecondsField = PatchField.of(newSeconds);
            endedAtField = PatchField.of(DomainValidator.formatUtc(newEnd, "endedAt"));
        }

        return applyPatch(
                existing,
                new PatchSessionCommand(
                        PatchField.ofNullable(subject),
                        PatchField.ofNullable(topicTag),
                        PatchField.absent(),
                        PatchField.absent(),
                        PatchField.absent(),
                        PatchField.absent(),
                        actualSecondsField,
                        PatchField.absent(),
                        endedAtField,
                        PatchField.absent(),
                        PatchField.ofNullable(note)));
    }

    @Transactional
    public StudySessionDto saveReviewHtml(String id, String reviewHtmlRaw, ReviewStatus reviewStatus) {
        String validId = DomainValidator.requireUuid(id, "id");
        sessionRepository.requireActiveReview(validId);
        StudySessionDto existing = sessionRepository
                .findActiveById(validId)
                .orElseThrow(() -> ApiException.notFound("Session not found: " + validId));
        if (reviewHtmlRaw == null || reviewHtmlRaw.trim().isEmpty()) {
            throw ApiException.validation("reviewHtml must not be blank");
        }
        String html = DomainValidator.optionalBoundedUtf8(
                reviewHtmlRaw.trim(), "reviewHtml", DomainValidator.MAX_REVIEW_HTML_BYTES);
        ReviewStatus targetStatus = reviewStatus != null
                ? reviewStatus
                : (existing.reviewStatus() != null ? existing.reviewStatus() : ReviewStatus.PENDING);
        int nextCount = targetStatus == ReviewStatus.REVIEWED
                ? Math.max(1, existing.reviewCount())
                : existing.reviewCount();
        String nextReviewedAt = targetStatus == ReviewStatus.REVIEWED
                ? (existing.lastReviewedAt() != null ? existing.lastReviewedAt() : UtcTime.nowString())
                : existing.lastReviewedAt();
        long seq = syncSequenceRepository.nextSeq();
        // Preserve existing.updatedAt() so offline client edits to note/topicTag are never clobbered by LWW.
        StudySessionDto updated = existing.withReview(html, targetStatus, nextCount, nextReviewedAt, seq);
        sessionRepository.update(updated);
        log.info("Saved review HTML for session id={} status={} syncSeq={}", validId, targetStatus, seq);
        return updated;
    }

    @Transactional
    public StudySessionDto markReviewed(String id, ReviewStatus status) {
        String validId = DomainValidator.requireUuid(id, "id");
        sessionRepository.requireActiveReview(validId);
        if (status == null) {
            throw ApiException.validation("reviewStatus is required");
        }
        StudySessionDto existing = sessionRepository
                .findActiveById(validId)
                .orElseThrow(() -> ApiException.notFound("Session not found: " + validId));
        String now = UtcTime.nowString();
        int nextCount = status == ReviewStatus.REVIEWED ? existing.reviewCount() + 1 : existing.reviewCount();
        String nextReviewedAt = status == ReviewStatus.REVIEWED ? now : existing.lastReviewedAt();
        long seq = syncSequenceRepository.nextSeq();
        // Preserve existing.updatedAt() so review-only server updates never overwrite offline client note edits.
        StudySessionDto updated = existing.withReview(existing.reviewHtml(), status, nextCount, nextReviewedAt, seq);
        sessionRepository.update(updated);
        log.info("Updated review status for session id={} status={} count={} syncSeq={}", validId, status, nextCount, seq);
        return updated;
    }

    private String buildMcpFingerprint(
            Subject subject,
            int actualMinutes,
            String explicitStarted,
            String topicTag,
            String taskId,
            String note) {
        return subject.name()
                + "|" + actualMinutes
                + "|" + encodePart(explicitStarted)
                + "|" + encodePart(topicTag)
                + "|" + encodePart(taskId)
                + "|" + encodePart(note);
    }

    private String encodePart(String value) {
        return value == null ? "<null>" : value.length() + ":" + value;
    }

    public void validatePlannedMinutes(SessionMode mode, SessionStatus status, int plannedMinutes) {
        if (plannedMinutes < 0) {
            throw ApiException.validation("plannedMinutes must be >= 0");
        }
        if ((mode == SessionMode.STOPWATCH || status == SessionStatus.MANUAL) && plannedMinutes != 0) {
            throw ApiException.validation("plannedMinutes must be 0 for STOPWATCH or MANUAL sessions");
        }
    }

    private void validateTaskReference(String taskId) {
        if (taskId != null && !taskRepository.existsById(taskId)) {
            throw ApiException.validation("Referenced taskId does not exist: " + taskId);
        }
    }

    public record SessionPage(List<StudySessionDto> items, long total, int limit, int offset) {}

    public record McpSessionPage(List<McpSessionView> items, long total, int limit, int offset) {}

    public record CreateSessionCommand(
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
            SessionSource source) {}

    public record PatchSessionCommand(
            PatchField<Subject> subject,
            PatchField<String> topicTag,
            PatchField<String> taskId,
            PatchField<SessionMode> mode,
            PatchField<SessionStatus> status,
            PatchField<Integer> plannedMinutes,
            PatchField<Integer> actualSeconds,
            PatchField<String> startedAt,
            PatchField<String> endedAt,
            PatchField<String> interruptReason,
            PatchField<String> note) {

        public PatchSessionCommand {
            subject = subject == null ? PatchField.absent() : subject;
            topicTag = topicTag == null ? PatchField.absent() : topicTag;
            taskId = taskId == null ? PatchField.absent() : taskId;
            mode = mode == null ? PatchField.absent() : mode;
            status = status == null ? PatchField.absent() : status;
            plannedMinutes = plannedMinutes == null ? PatchField.absent() : plannedMinutes;
            actualSeconds = actualSeconds == null ? PatchField.absent() : actualSeconds;
            startedAt = startedAt == null ? PatchField.absent() : startedAt;
            endedAt = endedAt == null ? PatchField.absent() : endedAt;
            interruptReason = interruptReason == null ? PatchField.absent() : interruptReason;
            note = note == null ? PatchField.absent() : note;
        }
    }
}
