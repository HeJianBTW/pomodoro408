package com.pomodoro408.service;

import com.pomodoro408.api.ApiException;
import com.pomodoro408.domain.*;
import com.pomodoro408.repository.*;
import java.util.*;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
public class ReviewCardService {
    private static final Logger log = LoggerFactory.getLogger(ReviewCardService.class);
    private final ReviewCardRepository cards;
    private final SyncSequenceRepository sequence;
    private final StudySessionRepository sessions;

    public ReviewCardService(ReviewCardRepository cards, SyncSequenceRepository sequence,
            StudySessionRepository sessions) {
        this.cards = cards;
        this.sequence = sequence;
        this.sessions = sessions;
    }

    public record CreateCard(String id, String sourceSessionId, Subject subject,
            String topicTag, String title, String rawNote, String reviewHtml) {}

    public record PatchCard(PatchField<Subject> subject, PatchField<String> topicTag,
            PatchField<String> title, PatchField<String> rawNote, PatchField<String> reviewHtml) {
        public PatchCard {
            subject = subject == null ? PatchField.absent() : subject;
            topicTag = topicTag == null ? PatchField.absent() : topicTag;
            title = title == null ? PatchField.absent() : title;
            rawNote = rawNote == null ? PatchField.absent() : rawNote;
            reviewHtml = reviewHtml == null ? PatchField.absent() : reviewHtml;
        }
    }

    public record CardSummary(String id, String sourceSessionId, Subject subject, String topicTag,
            String title, ReviewStatus reviewStatus, int reviewCount, String lastReviewedAt,
            boolean hasReview, long syncSeq, String updatedAt) {
        public static CardSummary from(ReviewCardDto c) {
            return new CardSummary(c.id(), c.sourceSessionId(), c.subject(), c.topicTag(), c.title(),
                    c.reviewStatus(), c.reviewCount(), c.lastReviewedAt(),
                    c.reviewHtml() != null && !c.reviewHtml().isBlank(), c.syncSeq(), c.updatedAt());
        }
    }

    public List<CardSummary> list(Subject subject, ReviewStatus status, int limit, int offset) {
        if (limit < 1 || limit > 100 || offset < 0) {
            throw ApiException.validation("limit must be 1..100 and offset >= 0");
        }
        return cards.list(subject, status, limit, offset);
    }

    public ReviewCardDto get(String id) {
        String valid = DomainValidator.requireUuid(id, "id");
        return cards.find(valid).filter(c -> c.deletedAt() == null)
                .orElseThrow(() -> ApiException.notFound("Review card not found: " + valid));
    }

    @Transactional
    public ReviewCardDto create(CreateCard command) {
        if (command == null || command.subject() == null) {
            throw ApiException.validation("subject is required");
        }
        String id = command.id() == null ? UUID.randomUUID().toString()
                : DomainValidator.requireUuid(command.id(), "id");
        String source = DomainValidator.optionalUuid(command.sourceSessionId(), "sourceSessionId");
        String title = DomainValidator.requireText(command.title(), "title", 1, 120);
        String tag = DomainValidator.optionalText(command.topicTag(), "topicTag", 64);
        String html = DomainValidator.optionalBoundedUtf8(command.reviewHtml(), "reviewHtml",
                DomainValidator.MAX_REVIEW_HTML_BYTES);
        var prior = cards.find(id);
        if (prior.isPresent()) {
            var c = prior.get();
            if (c.deletedAt() == null && Objects.equals(c.sourceSessionId(), source)
                    && c.subject() == command.subject() && Objects.equals(c.topicTag(), tag)
                    && c.title().equals(title) && Objects.equals(c.rawNote(), command.rawNote())
                    && Objects.equals(c.reviewHtml(), html)) {
                return c;
            }
            throw ApiException.idempotencyConflict("Review card id already exists");
        }
        if (sessions.findById(id).isPresent()) {
            throw ApiException.idempotencyConflict("Review card id is reserved by a study session");
        }
        if (source != null) {
            sessions.findActiveById(source)
                    .orElseThrow(() -> ApiException.notFound("Source session not found"));
            if (cards.findBySource(source).isPresent()) {
                throw ApiException.idempotencyConflict("Source session already has a review card");
            }
        }
        String now = UtcTime.nowString();
        return persist(new ReviewCardDto(id, source, command.subject(), tag, title, command.rawNote(),
                html, ReviewStatus.PENDING, 0, null, now, now, sequence.nextSeq(), null));
    }

    @Transactional
    public ReviewCardDto patch(String id, PatchCard patch) {
        if (patch == null) {
            throw ApiException.validation("patch is required");
        }
        var c = get(id);
        Subject subject = patch.subject().orElse(c.subject());
        if (subject == null) {
            throw ApiException.validation("subject is required");
        }
        String title = DomainValidator.requireText(patch.title().orElse(c.title()), "title", 1, 120);
        String tag = DomainValidator.optionalText(patch.topicTag().orElse(c.topicTag()), "topicTag", 64);
        String html = DomainValidator.optionalBoundedUtf8(patch.reviewHtml().orElse(c.reviewHtml()),
                "reviewHtml", DomainValidator.MAX_REVIEW_HTML_BYTES);
        return persist(new ReviewCardDto(c.id(), c.sourceSessionId(), subject, tag, title,
                patch.rawNote().orElse(c.rawNote()), html, c.reviewStatus(), c.reviewCount(),
                c.lastReviewedAt(), c.createdAt(), UtcTime.nowString(), sequence.nextSeq(), null),
                !Objects.equals(html, c.reviewHtml()));
    }

    @Transactional
    public ReviewCardDto mark(String id, ReviewStatus status) {
        if (status == null) {
            throw ApiException.validation("reviewStatus is required");
        }
        var c = get(id);
        if (c.reviewStatus() == status) {
            return c;
        }
        String now = UtcTime.nowString();
        boolean reviewed = status == ReviewStatus.REVIEWED;
        return persist(new ReviewCardDto(c.id(), c.sourceSessionId(), c.subject(), c.topicTag(),
                c.title(), c.rawNote(), c.reviewHtml(), status,
                reviewed ? Math.addExact(c.reviewCount(), 1) : c.reviewCount(),
                reviewed ? now : c.lastReviewedAt(), c.createdAt(), now, sequence.nextSeq(), null));
    }

    @Transactional
    public void delete(String id) {
        var c = cards.find(DomainValidator.requireUuid(id, "id"))
                .orElseThrow(() -> ApiException.notFound("Review card not found"));
        if (c.deletedAt() != null) {
            return;
        }
        String now = UtcTime.nowString();
        persist(new ReviewCardDto(c.id(), c.sourceSessionId(), c.subject(), c.topicTag(), c.title(),
                c.rawNote(), c.reviewHtml(), c.reviewStatus(), c.reviewCount(), c.lastReviewedAt(),
                c.createdAt(), now, sequence.nextSeq(), now));
    }

    private ReviewCardDto persist(ReviewCardDto card) {
        return persist(card, true);
    }

    private ReviewCardDto persist(ReviewCardDto card, boolean mirrorReview) {
        cards.save(card);
        if (mirrorReview) {
            cards.mirrorToSession(card);
        }
        log.info("Review card write id={} deleted={} seq={}", card.id(), card.deletedAt() != null, card.syncSeq());
        return card;
    }
}
