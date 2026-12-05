package com.pomodoro408.repository;

import com.pomodoro408.domain.*;
import com.pomodoro408.api.ApiException;
import com.pomodoro408.service.ReviewCardService.CardSummary;
import java.util.*;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

@Repository
public class ReviewCardRepository {
    private final JdbcClient jdbc;
    private final SyncSequenceRepository sequence;

    public ReviewCardRepository(JdbcClient jdbc, SyncSequenceRepository sequence) {
        this.jdbc = jdbc;
        this.sequence = sequence;
    }

    private static final RowMapper<ReviewCardDto> MAPPER = (r, i) -> new ReviewCardDto(
            r.getString("id"), r.getString("source_session_id"), Subject.valueOf(r.getString("subject")),
            r.getString("topic_tag"), r.getString("title"), r.getString("raw_note"), r.getString("review_html"),
            ReviewStatus.valueOf(r.getString("review_status")), r.getInt("review_count"),
            r.getString("last_reviewed_at"), r.getString("created_at"), r.getString("updated_at"),
            r.getLong("sync_seq"), r.getString("deleted_at"));

    public Optional<ReviewCardDto> find(String id) {
        return jdbc.sql("SELECT * FROM review_cards WHERE id = ?").param(id).query(MAPPER).optional();
    }

    public Optional<ReviewCardDto> findBySource(String id) {
        return jdbc.sql("SELECT * FROM review_cards WHERE source_session_id = ?")
                .param(id).query(MAPPER).optional();
    }

    public List<CardSummary> list(Subject subject, ReviewStatus status, int limit, int offset) {
        return jdbc.sql("""
                SELECT id, source_session_id, subject, topic_tag, title, review_status,
                review_count, last_reviewed_at, sync_seq, updated_at,
                (review_html IS NOT NULL AND TRIM(review_html, :whitespace) <> '') AS has_review
                FROM review_cards WHERE deleted_at IS NULL
                AND (:subject IS NULL OR subject = :subject)
                AND (:status IS NULL OR review_status = :status)
                ORDER BY updated_at DESC, id ASC LIMIT :limit OFFSET :offset
                """).param("whitespace", "\t\n\u000B\f\r\u001C\u001D\u001E\u001F \u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2008\u2009\u200A\u2028\u2029\u205F\u3000")
                .param("subject", subject == null ? null : subject.name())
                .param("status", status == null ? null : status.name())
                .param("limit", limit).param("offset", offset).query((r, i) -> new CardSummary(
                        r.getString("id"), r.getString("source_session_id"), Subject.valueOf(r.getString("subject")),
                        r.getString("topic_tag"), r.getString("title"), ReviewStatus.valueOf(r.getString("review_status")),
                        r.getInt("review_count"), r.getString("last_reviewed_at"), r.getBoolean("has_review"),
                        r.getLong("sync_seq"), r.getString("updated_at"))).list();
    }

    public void save(ReviewCardDto card) {
        write(card, true);
    }

    public void insert(ReviewCardDto card) {
        write(card, false);
    }

    private void write(ReviewCardDto card, boolean update) {
        String sql = """
                INSERT INTO review_cards
                (id, source_session_id, subject, topic_tag, title, raw_note, review_html,
                 review_status, review_count, last_reviewed_at, created_at, updated_at, sync_seq, deleted_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """;
        if (update) {
            sql += """
                ON CONFLICT(id) DO UPDATE SET
                 subject=excluded.subject, topic_tag=excluded.topic_tag, title=excluded.title,
                 raw_note=excluded.raw_note, review_html=excluded.review_html,
                 review_status=excluded.review_status, review_count=excluded.review_count,
                 last_reviewed_at=excluded.last_reviewed_at, updated_at=excluded.updated_at,
                 sync_seq=excluded.sync_seq, deleted_at=excluded.deleted_at
                WHERE review_cards.deleted_at IS NULL
                  AND review_cards.source_session_id IS excluded.source_session_id
                """;
        }
        int changed = jdbc.sql(sql).params(card.id(), card.sourceSessionId(), card.subject().name(), card.topicTag(),
                card.title(), card.rawNote(), card.reviewHtml(), card.reviewStatus().name(),
                card.reviewCount(), card.lastReviewedAt(), card.createdAt(), card.updatedAt(),
                card.syncSeq(), card.deletedAt()).update();
        if (changed != 1) {
            throw ApiException.idempotencyConflict("Review card conflict or tombstone");
        }
    }

    public void mirrorSession(StudySessionDto session) {
        var existing = jdbc.sql("SELECT * FROM review_cards WHERE source_session_id = ?")
                .param(session.id()).query(MAPPER).optional();
        boolean hasHistory = session.reviewStatus() != null || session.reviewCount() > 0
                || session.lastReviewedAt() != null
                || session.reviewHtml() != null && !session.reviewHtml().isBlank();
        if (existing.isEmpty() && !hasHistory) {
            return;
        }
        if (existing.isPresent() && existing.get().deletedAt() != null) {
            return;
        }
        if (existing.isPresent()) {
            var card = existing.get();
            ReviewStatus status = session.reviewStatus() == null ? ReviewStatus.PENDING : session.reviewStatus();
            if (Objects.equals(card.reviewHtml(), session.reviewHtml())
                    && card.reviewStatus() == status && card.reviewCount() == session.reviewCount()
                    && Objects.equals(card.lastReviewedAt(), session.lastReviewedAt())
                    && Objects.equals(card.deletedAt(), session.deletedAt())) {
                return;
            }
        }
        String title = session.topicTag() == null || session.topicTag().isBlank()
                ? session.subject().name() : session.topicTag();
        ReviewCardDto card = existing.orElse(null);
        var updated = new ReviewCardDto(
                card == null ? availableSessionCardId(session.id()) : card.id(), session.id(),
                card == null ? session.subject() : card.subject(),
                card == null ? session.topicTag() : card.topicTag(),
                card == null ? title : card.title(), card == null ? session.note() : card.rawNote(), session.reviewHtml(),
                session.reviewStatus() == null ? ReviewStatus.PENDING : session.reviewStatus(),
                session.reviewCount(), session.lastReviewedAt(), session.createdAt(),
                UtcTime.nowString(), sequence.nextSeq(), session.deletedAt());
        if (card == null) {
            insert(updated);
        } else {
            save(updated);
        }
    }

    private String availableSessionCardId(String sessionId) {
        return find(sessionId).isPresent() ? UUID.randomUUID().toString() : sessionId;
    }

    public void requireActiveReview(String sessionId) {
        if (findBySource(sessionId).filter(c -> c.deletedAt() != null).isPresent()) {
            throw ApiException.notFound("Review card was deleted");
        }
    }

    public StudySessionDto preserveDeletedReview(StudySessionDto row) {
        if (findBySource(row.id()).filter(c -> c.deletedAt() != null).isPresent()) {
            return row.withReview(null, null, 0, null, row.syncSeq());
        }
        return row;
    }

    public void mirrorToSession(ReviewCardDto card) {
        if (card.sourceSessionId() == null) {
            return;
        }
        String html = card.deletedAt() == null ? card.reviewHtml() : null;
        String status = card.deletedAt() == null ? card.reviewStatus().name() : null;
        int count = card.deletedAt() == null ? card.reviewCount() : 0;
        String reviewedAt = card.deletedAt() == null ? card.lastReviewedAt() : null;
        boolean changed = jdbc.sql("""
                SELECT EXISTS(SELECT 1 FROM study_sessions
                WHERE id = ? AND deleted_at IS NULL AND
                (review_html IS NOT ? OR review_status IS NOT ?
                 OR review_count IS NOT ? OR last_reviewed_at IS NOT ?))
                """).params(card.sourceSessionId(), html, status, count, reviewedAt).query(Boolean.class).single();
        if (!changed) {
            return;
        }
        long seq = sequence.nextSeq();
        jdbc.sql("""
                UPDATE study_sessions SET review_html = ?, review_status = ?,
                review_count = ?, last_reviewed_at = ?, sync_seq = ?, review_state_seq = ?
                WHERE id = ? AND deleted_at IS NULL
                """).params(html, status, count, reviewedAt, seq, seq, card.sourceSessionId()).update();
    }
}
