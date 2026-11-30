package com.pomodoro408.api;

import com.pomodoro408.domain.SessionStatus;
import com.pomodoro408.domain.StudySessionDto;
import com.pomodoro408.domain.Subject;
import com.pomodoro408.service.StudySessionService;
import com.pomodoro408.service.StudySessionService.CreateSessionCommand;
import com.pomodoro408.service.StudySessionService.PatchSessionCommand;
import com.pomodoro408.service.StudySessionService.SessionPage;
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
@RequestMapping("/api/v1/sessions")
public class StudySessionController {

    private final StudySessionService sessionService;

    public StudySessionController(StudySessionService sessionService) {
        this.sessionService = sessionService;
    }

    @GetMapping
    public SessionPage list(
            @RequestParam(required = false) Subject subject,
            @RequestParam(required = false) SessionStatus status,
            @RequestParam(required = false) String fromDate,
            @RequestParam(required = false) String toDate,
            @RequestParam(required = false) String timezone,
            @RequestParam(defaultValue = "20") int limit,
            @RequestParam(defaultValue = "0") int offset) {
        return sessionService.listSessions(subject, status, fromDate, toDate, timezone, limit, offset);
    }

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    public StudySessionDto create(@RequestBody CreateSessionCommand request) {
        return sessionService.createSession(request);
    }

    @PatchMapping("/{id}")
    public StudySessionDto patch(@PathVariable String id, @RequestBody PatchSessionCommand request) {
        return sessionService.patchSession(id, request);
    }

    @DeleteMapping("/{id}")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    public void delete(@PathVariable String id) {
        sessionService.deleteSession(id);
    }
}
