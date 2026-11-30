package com.pomodoro408.api;

import com.pomodoro408.domain.StudyTaskDto;
import com.pomodoro408.domain.Subject;
import com.pomodoro408.domain.TaskStatus;
import com.pomodoro408.service.StudyTaskService;
import com.pomodoro408.service.StudyTaskService.CreateTaskCommand;
import com.pomodoro408.service.StudyTaskService.PatchTaskCommand;
import java.util.List;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/tasks")
public class StudyTaskController {

    private final StudyTaskService taskService;

    public StudyTaskController(StudyTaskService taskService) {
        this.taskService = taskService;
    }

    @GetMapping
    public TaskListResponse list(
            @RequestParam(required = false) Subject subject,
            @RequestParam(required = false) TaskStatus status) {
        List<StudyTaskDto> items = taskService.listTasks(subject, status);
        return new TaskListResponse(items, items.size());
    }

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    public StudyTaskDto create(@RequestBody CreateTaskCommand request) {
        return taskService.createTask(request);
    }

    @PatchMapping("/{id}")
    public StudyTaskDto patch(@PathVariable String id, @RequestBody PatchTaskCommand request) {
        return taskService.patchTask(id, request);
    }

    @DeleteMapping("/{id}")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    public void delete(@PathVariable String id) {
        taskService.deleteTask(id);
    }

    public record TaskListResponse(List<StudyTaskDto> items, int total) {}
}
