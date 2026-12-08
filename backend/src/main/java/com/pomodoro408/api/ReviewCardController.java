package com.pomodoro408.api;

import com.pomodoro408.domain.*;
import com.pomodoro408.service.CardQaService;
import com.pomodoro408.service.ReviewCardService;
import com.pomodoro408.service.ReviewCardService.*;
import jakarta.servlet.http.HttpServletResponse;
import java.util.List;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;

@RestController
@RequestMapping("/api/v1/review-cards")
public class ReviewCardController {
    private final ReviewCardService cards;
    private final CardQaService cardQa;

    public ReviewCardController(ReviewCardService cards, CardQaService cardQa) {
        this.cards = cards;
        this.cardQa = cardQa;
    }

    @GetMapping
    public List<CardSummary> list(@RequestParam(required = false) Subject subject,
            @RequestParam(required = false) ReviewStatus status,
            @RequestParam(defaultValue = "20") int limit, @RequestParam(defaultValue = "0") int offset) {
        return cards.list(subject, status, limit, offset);
    }

    @GetMapping("/{id}")
    public ReviewCardDto get(@PathVariable String id) {
        return cards.get(id);
    }

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    public ReviewCardDto create(@RequestBody CreateCard request) {
        return cards.create(request);
    }

    @PatchMapping("/{id}")
    public ReviewCardDto patch(@PathVariable String id, @RequestBody PatchCard request) {
        return cards.patch(id, request);
    }

    public record MarkRequest(ReviewStatus reviewStatus) {}

    @PostMapping("/{id}/review")
    public ReviewCardDto mark(@PathVariable String id, @RequestBody MarkRequest request) {
        return cards.mark(id, request.reviewStatus());
    }

    @PostMapping("/{id}/ask")
    public CardQaService.AskResponse ask(
            @PathVariable String id,
            @RequestBody CardQaService.AskRequest request) {
        return cardQa.ask(id, request);
    }

    @PostMapping(value = "/{id}/ask/stream", produces = MediaType.TEXT_EVENT_STREAM_VALUE)
    public SseEmitter askStream(
            @PathVariable String id,
            @RequestBody CardQaService.AskRequest request,
            HttpServletResponse response) {
        response.setHeader("Cache-Control", "no-cache");
        response.setHeader("X-Accel-Buffering", "no");
        return cardQa.askStream(id, request);
    }

    @PostMapping("/{id}/suggested-questions")
    public CardQaService.SuggestResponse suggestQuestions(
            @PathVariable String id,
            @RequestBody(required = false) CardQaService.SuggestRequest request) {
        return cardQa.suggestQuestions(id, request);
    }

    @DeleteMapping("/{id}")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    public void delete(@PathVariable String id) {
        cards.delete(id);
    }
}
