package com.pomodoro408.domain;

import java.nio.charset.StandardCharsets;

public record McpSessionView(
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
        boolean hasReview,
        int reviewHtmlBytes,
        ReviewStatus reviewStatus,
        int reviewCount,
        String lastReviewedAt) {

    public static McpSessionView from(StudySessionDto dto) {
        String html = dto.reviewHtml();
        boolean hasReview = html != null && !html.isBlank();
        int bytes = html == null ? 0 : html.getBytes(StandardCharsets.UTF_8).length;
        return new McpSessionView(
                dto.id(),
                dto.subject(),
                dto.topicTag(),
                dto.taskId(),
                dto.mode(),
                dto.status(),
                dto.plannedMinutes(),
                dto.actualSeconds(),
                dto.startedAt(),
                dto.endedAt(),
                dto.interruptReason(),
                dto.note(),
                dto.source(),
                dto.createdAt(),
                dto.updatedAt(),
                dto.syncSeq(),
                dto.deletedAt(),
                hasReview,
                bytes,
                dto.reviewStatus(),
                dto.reviewCount(),
                dto.lastReviewedAt());
    }
}
