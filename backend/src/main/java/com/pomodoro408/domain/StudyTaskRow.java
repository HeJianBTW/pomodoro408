package com.pomodoro408.domain;

public record StudyTaskRow(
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
        long syncSeq,
        String deletedAt) {

    public StudyTaskDto toDto(int autoCompletedPomodoros) {
        long completed = Math.max(0L, (long) autoCompletedPomodoros + (long) manualPomodoroAdjustment);
        return new StudyTaskDto(
                id,
                title,
                subject,
                topicTag,
                status,
                estimatedPomodoros,
                manualPomodoroAdjustment,
                completed,
                dueDate,
                note,
                createdAt,
                updatedAt,
                syncSeq,
                deletedAt);
    }
}
