package com.pomodoro408.domain;

public record StudyTaskDto(
        String id,
        String title,
        Subject subject,
        String topicTag,
        TaskStatus status,
        int estimatedPomodoros,
        int manualPomodoroAdjustment,
        long completedPomodoros,
        String dueDate,
        String note,
        String createdAt,
        String updatedAt,
        long syncSeq,
        String deletedAt) {}
