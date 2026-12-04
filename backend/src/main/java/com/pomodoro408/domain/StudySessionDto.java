package com.pomodoro408.domain;

public record StudySessionDto(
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
        long syncSeq,
        String deletedAt,
        String reviewHtml,
        ReviewStatus reviewStatus,
        int reviewCount,
        String lastReviewedAt) {}
