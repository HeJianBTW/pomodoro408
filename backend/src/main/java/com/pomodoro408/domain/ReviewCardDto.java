package com.pomodoro408.domain;

public record ReviewCardDto(
        String id, String sourceSessionId, Subject subject, String topicTag,
        String title, String rawNote, String reviewHtml, ReviewStatus reviewStatus,
        int reviewCount, String lastReviewedAt, String createdAt, String updatedAt,
        long syncSeq, String deletedAt) {}
