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
        String lastReviewedAt) {

    public StudySessionDto withSyncSeq(long seq) {
        return new StudySessionDto(
                id, subject, topicTag, taskId, mode, status, plannedMinutes, actualSeconds,
                startedAt, endedAt, interruptReason, note, source, createdAt, updatedAt,
                seq, deletedAt, reviewHtml, reviewStatus, reviewCount, lastReviewedAt);
    }

    public StudySessionDto withNote(String newNote, String now, long seq) {
        return new StudySessionDto(
                id, subject, topicTag, taskId, mode, status, plannedMinutes, actualSeconds,
                startedAt, endedAt, interruptReason, newNote, source, createdAt, now,
                seq, deletedAt, reviewHtml, reviewStatus, reviewCount, lastReviewedAt);
    }

    public StudySessionDto softDeleted(String now, long seq) {
        return new StudySessionDto(
                id, subject, topicTag, taskId, mode, status, plannedMinutes, actualSeconds,
                startedAt, endedAt, interruptReason, note, source, createdAt, now,
                seq, now, reviewHtml, reviewStatus, reviewCount, lastReviewedAt);
    }

    public StudySessionDto withReview(
            String newReviewHtml,
            ReviewStatus newReviewStatus,
            int newReviewCount,
            String newLastReviewedAt,
            long seq) {
        return new StudySessionDto(
                id, subject, topicTag, taskId, mode, status, plannedMinutes, actualSeconds,
                startedAt, endedAt, interruptReason, note, source, createdAt, updatedAt,
                seq, deletedAt, newReviewHtml, newReviewStatus, newReviewCount, newLastReviewedAt);
    }

    public StudySessionDto withIdentityAndReview(
            String preservedCreatedAt,
            long seq,
            String mergedReviewHtml,
            ReviewStatus mergedReviewStatus,
            int mergedReviewCount,
            String mergedLastReviewedAt) {
        return new StudySessionDto(
                id, subject, topicTag, taskId, mode, status, plannedMinutes, actualSeconds,
                startedAt, endedAt, interruptReason, note, source, preservedCreatedAt, updatedAt,
                seq, deletedAt, mergedReviewHtml, mergedReviewStatus, mergedReviewCount, mergedLastReviewedAt);
    }
}
