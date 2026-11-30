package com.pomodoro408.service;

import com.pomodoro408.api.ApiException;
import com.pomodoro408.domain.DomainValidator;
import com.pomodoro408.domain.PatchField;
import com.pomodoro408.domain.StudyTaskDto;
import com.pomodoro408.domain.StudyTaskRow;
import com.pomodoro408.domain.Subject;
import com.pomodoro408.domain.TaskStatus;
import com.pomodoro408.domain.UtcTime;
import com.pomodoro408.repository.StudyTaskRepository;
import com.pomodoro408.repository.SyncSequenceRepository;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
public class StudyTaskService {

    private static final Logger log = LoggerFactory.getLogger(StudyTaskService.class);

    private final StudyTaskRepository taskRepository;
    private final SyncSequenceRepository syncSequenceRepository;

    public StudyTaskService(
            StudyTaskRepository taskRepository, SyncSequenceRepository syncSequenceRepository) {
        this.taskRepository = taskRepository;
        this.syncSequenceRepository = syncSequenceRepository;
    }

    public List<StudyTaskDto> listTasks(Subject subject, TaskStatus status) {
        List<StudyTaskRow> rows = taskRepository.findAllActive(subject, status);
        return enrichWithPomodoroCounts(rows);
    }

    public List<StudyTaskDto> enrichWithPomodoroCounts(List<StudyTaskRow> rows) {
        if (rows.isEmpty()) {
            return List.of();
        }
        List<String> ids = rows.stream().map(StudyTaskRow::id).toList();
        Map<String, Integer> autoCounts = taskRepository.countAutoPomodorosByTaskIds(ids);
        return rows.stream()
                .map(row -> row.toDto(autoCounts.getOrDefault(row.id(), 0)))
                .toList();
    }

    public StudyTaskDto getTask(String id) {
        String validId = DomainValidator.requireUuid(id, "id");
        StudyTaskRow row = taskRepository
                .findActiveById(validId)
                .orElseThrow(() -> ApiException.notFound("Task not found: " + validId));
        return row.toDto(taskRepository.countAutoPomodorosForTask(validId));
    }

    @Transactional
    public StudyTaskDto createTask(CreateTaskCommand cmd) {
        String id = cmd.id() == null ? UUID.randomUUID().toString() : DomainValidator.requireUuid(cmd.id(), "id");
        if (taskRepository.existsById(id)) {
            throw ApiException.idempotencyConflict("Task already exists: " + id);
        }
        String title = DomainValidator.requireText(cmd.title(), "title", 1, 120);
        if (cmd.subject() == null) {
            throw ApiException.validation("subject is required");
        }
        String topicTag = DomainValidator.optionalText(cmd.topicTag(), "topicTag", 64);
        TaskStatus status = cmd.status() == null ? TaskStatus.TODO : cmd.status();
        int estimated = cmd.estimatedPomodoros() == null ? 1 : cmd.estimatedPomodoros();
        if (estimated < 0) {
            throw ApiException.validation("estimatedPomodoros must be >= 0");
        }
        int manualAdj = cmd.manualPomodoroAdjustment() == null ? 0 : cmd.manualPomodoroAdjustment();
        String dueDate = DomainValidator.optionalDateString(cmd.dueDate(), "dueDate");
        String note = DomainValidator.optionalText(cmd.note(), "note", 500);

        String now = UtcTime.nowString();
        long seq = syncSequenceRepository.nextSeq();
        StudyTaskRow row = new StudyTaskRow(
                id, title, cmd.subject(), topicTag, status, estimated, manualAdj, dueDate, note, now, now, seq, null);
        taskRepository.insert(row);
        log.info("Created study task id={} subject={} syncSeq={}", id, cmd.subject(), seq);
        return row.toDto(0);
    }

    @Transactional
    public StudyTaskDto patchTask(String id, PatchTaskCommand cmd) {
        String validId = DomainValidator.requireUuid(id, "id");
        StudyTaskRow existing = taskRepository
                .findActiveById(validId)
                .orElseThrow(() -> ApiException.notFound("Task not found: " + validId));

        String title = existing.title();
        if (cmd.title().isPresent()) {
            title = DomainValidator.requireText(cmd.title().getValue(), "title", 1, 120);
        }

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

        TaskStatus status = existing.status();
        if (cmd.status().isPresent()) {
            if (cmd.status().getValue() == null) {
                throw ApiException.validation("status must not be null");
            }
            status = cmd.status().getValue();
        }

        int estimated = existing.estimatedPomodoros();
        if (cmd.estimatedPomodoros().isPresent()) {
            Integer v = cmd.estimatedPomodoros().getValue();
            if (v == null || v < 0) {
                throw ApiException.validation("estimatedPomodoros must be >= 0");
            }
            estimated = v;
        }

        int manualAdj = existing.manualPomodoroAdjustment();
        if (cmd.manualPomodoroAdjustment().isPresent()) {
            Integer v = cmd.manualPomodoroAdjustment().getValue();
            if (v == null) {
                throw ApiException.validation("manualPomodoroAdjustment must not be null");
            }
            manualAdj = v;
        }

        String dueDate = cmd.dueDate().isPresent()
                ? DomainValidator.optionalDateString(cmd.dueDate().getValue(), "dueDate")
                : existing.dueDate();

        String note = cmd.note().isPresent()
                ? DomainValidator.optionalText(cmd.note().getValue(), "note", 500)
                : existing.note();

        String now = UtcTime.nowString();
        long seq = syncSequenceRepository.nextSeq();
        StudyTaskRow updated = new StudyTaskRow(
                existing.id(),
                title,
                subject,
                topicTag,
                status,
                estimated,
                manualAdj,
                dueDate,
                note,
                existing.createdAt(),
                now,
                seq,
                null);
        taskRepository.update(updated);
        log.info("Updated study task id={} syncSeq={}", validId, seq);
        return updated.toDto(taskRepository.countAutoPomodorosForTask(validId));
    }

    @Transactional
    public void deleteTask(String id) {
        String validId = DomainValidator.requireUuid(id, "id");
        StudyTaskRow existing = taskRepository
                .findActiveById(validId)
                .orElseThrow(() -> ApiException.notFound("Task not found: " + validId));
        String now = UtcTime.nowString();
        long seq = syncSequenceRepository.nextSeq();
        StudyTaskRow deleted = new StudyTaskRow(
                existing.id(),
                existing.title(),
                existing.subject(),
                existing.topicTag(),
                existing.status(),
                existing.estimatedPomodoros(),
                existing.manualPomodoroAdjustment(),
                existing.dueDate(),
                existing.note(),
                existing.createdAt(),
                now,
                seq,
                now);
        taskRepository.update(deleted);
        log.info("Soft-deleted study task id={} syncSeq={}", validId, seq);
    }

    public record CreateTaskCommand(
            String id,
            String title,
            Subject subject,
            String topicTag,
            TaskStatus status,
            Integer estimatedPomodoros,
            Integer manualPomodoroAdjustment,
            String dueDate,
            String note) {}

    public record PatchTaskCommand(
            PatchField<String> title,
            PatchField<Subject> subject,
            PatchField<String> topicTag,
            PatchField<TaskStatus> status,
            PatchField<Integer> estimatedPomodoros,
            PatchField<Integer> manualPomodoroAdjustment,
            PatchField<String> dueDate,
            PatchField<String> note) {

        public PatchTaskCommand {
            title = title == null ? PatchField.absent() : title;
            subject = subject == null ? PatchField.absent() : subject;
            topicTag = topicTag == null ? PatchField.absent() : topicTag;
            status = status == null ? PatchField.absent() : status;
            estimatedPomodoros = estimatedPomodoros == null ? PatchField.absent() : estimatedPomodoros;
            manualPomodoroAdjustment =
                    manualPomodoroAdjustment == null ? PatchField.absent() : manualPomodoroAdjustment;
            dueDate = dueDate == null ? PatchField.absent() : dueDate;
            note = note == null ? PatchField.absent() : note;
        }
    }
}
