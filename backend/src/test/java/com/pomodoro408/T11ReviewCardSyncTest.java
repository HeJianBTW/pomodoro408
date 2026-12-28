package com.pomodoro408;

import static org.assertj.core.api.Assertions.assertThat;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.domain.ReviewStatus;
import com.pomodoro408.domain.Subject;
import com.pomodoro408.service.ReviewCardService;
import com.pomodoro408.service.ReviewCardService.CreateCard;
import com.pomodoro408.service.ReviewCardService.PatchCard;
import com.pomodoro408.service.StudySessionService;
import com.pomodoro408.domain.PatchField;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.web.server.LocalServerPort;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;

@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
@ActiveProfiles("test")
class T11ReviewCardSyncTest {
    @TempDir
    static java.nio.file.Path tempDir;

    @DynamicPropertySource
    static void registerProps(DynamicPropertyRegistry registry) {
        registry.add("spring.datasource.url", () -> "jdbc:sqlite:" + tempDir.resolve("t11.db"));
    }

    @LocalServerPort
    private int port;
    @Autowired
    private ObjectMapper mapper;
    @Autowired
    private ReviewCardService cards;
    @Autowired
    private com.pomodoro408.repository.ReviewCardRepository cardRepository;
    @Autowired
    private StudySessionService sessions;
    @Autowired
    private com.pomodoro408.repository.StudySessionRepository sessionRepository;
    @Autowired
    private com.pomodoro408.repository.SyncSequenceRepository syncSequence;
    @Autowired
    private org.springframework.jdbc.core.simple.JdbcClient jdbc;
    private final HttpClient client = HttpClient.newHttpClient();

    @Autowired
    private com.pomodoro408.service.SyncEvents events;

    @Test
    @org.junit.jupiter.api.Timeout(12)
    void syncNotificationsAreAuthenticatedAndScoped() throws Exception {
        var request = HttpRequest.newBuilder(URI.create("http://localhost:" + port + "/api/v1/sync/events"));
        assertThat(client.send(request.build(), HttpResponse.BodyHandlers.discarding()).statusCode()).isEqualTo(401);
        var stream = client.send(request.header("Authorization", "Bearer test-secret-token").build(),
                HttpResponse.BodyHandlers.ofLines());
        try (var lines = stream.body()) {
            var it = lines.filter(line -> !line.isBlank()).iterator();
            assertThat(it.next()).isEqualTo("data:ready");
            com.pomodoro408.security.UserContext.runAs("different-user", events::changed);
            events.heartbeat();
            assertThat(it.next()).isEqualTo(":keepalive");
            events.changed();
            String line;
            do { line = it.next(); } while (line.startsWith(":"));
            assertThat(line).isEqualTo("data:changed");
        }
    }

    private HttpResponse<String> post(String json) throws Exception {
        var request = HttpRequest.newBuilder().uri(URI.create("http://localhost:" + port + "/api/v1/sync"))
                .header("Authorization", "Bearer test-secret-token")
                .header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(json)).build();
        return client.send(request, HttpResponse.BodyHandlers.ofString());
    }

    private String payload(long cursor, long cardsCursor, Object cards) throws Exception {
        return mapper.writeValueAsString(Map.of("lastSyncSeq", cursor, "reviewCardsAfterSeq", cardsCursor,
                "tasks", List.of(), "sessions", List.of(), "reviewCards", cards));
    }

    private Map<String, Object> upload(com.pomodoro408.domain.ReviewCardDto card, String updatedAt) {
        var item = new java.util.HashMap<String, Object>();
        item.put("id", card.id());
        item.put("sourceSessionId", card.sourceSessionId());
        item.put("subject", card.subject().name());
        item.put("topicTag", card.topicTag());
        item.put("title", card.title());
        item.put("rawNote", card.rawNote());
        item.put("reviewHtml", card.reviewHtml());
        item.put("reviewStatus", card.reviewStatus().name());
        item.put("reviewCount", card.reviewCount());
        item.put("lastReviewedAt", card.lastReviewedAt());
        item.put("createdAt", card.createdAt());
        item.put("updatedAt", updatedAt);
        item.put("syncSeq", card.syncSeq());
        item.put("deletedAt", card.deletedAt());
        item.put("reviewOnlyUpdate", false);
        item.put("reviewBaseSeq", card.syncSeq());
        return item;
    }

    private JsonNode createSession(String id) throws Exception {
        String startedAt = com.pomodoro408.domain.UtcTime.format(Instant.now().minusSeconds(60));
        String body = mapper.writeValueAsString(Map.of("id", id, "subject", "CN", "mode", "POMODORO",
                "status", "COMPLETED", "plannedMinutes", 1, "actualSeconds", 60,
                "startedAt", startedAt, "endedAt", startedAt, "source", "IOS"));
        var request = HttpRequest.newBuilder().uri(URI.create("http://localhost:" + port + "/api/v1/sessions"))
                .header("Authorization", "Bearer test-secret-token").header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(body)).build();
        var response = client.send(request, HttpResponse.BodyHandlers.ofString());
        assertThat(response.statusCode()).isEqualTo(201);
        return mapper.readTree(response.body());
    }

    @org.junit.jupiter.api.BeforeEach
    void clearData() {
        jdbc.sql("DELETE FROM review_cards").update();
        jdbc.sql("DELETE FROM study_sessions").update();
        jdbc.sql("UPDATE sync_sequence SET current_seq = 0 WHERE id = 1").update();
    }

    @Test
    void uploadIsIdempotentAndSeparateCursorReturnsOldMigratedCards() throws Exception {
        var card = cards.create(new CreateCard(UUID.randomUUID().toString(), null, Subject.CN,
                "IPv4", "IPv4 分片", "原始笔记", "<p>MTU</p>"));
        long globalCursor = jdbc.sql("SELECT current_seq FROM sync_sequence WHERE id = 1")
                .query(Long.class).single();
        String request = payload(globalCursor, 0, List.of(upload(card, card.updatedAt())));
        var first = mapper.readTree(post(request).body());
        assertThat(first.get("acceptedReviewCardIds").get(0).asText()).isEqualTo(card.id());
        assertThat(first.get("reviewCards").get(0).get("reviewHtml").asText()).isEqualTo("<p>MTU</p>");
        assertThat(first.get("reviewCards").get(0).get("rawNote").asText()).isEqualTo("原始笔记");
        var retry = mapper.readTree(post(request).body());
        assertThat(retry.get("acceptedReviewCardIds").get(0).asText()).isEqualTo(card.id());
        assertThat(retry.get("reviewCards").get(0).get("syncSeq").asLong()).isEqualTo(card.syncSeq());
    }

    @Test
    void staleUploadGetsAuthoritativeConflictAndCannotResurrectTombstone() throws Exception {
        var original = cards.create(new CreateCard(UUID.randomUUID().toString(), null, Subject.CN,
                null, "IPv4", null, "<p>old</p>"));
        long globalCursor = jdbc.sql("SELECT current_seq FROM sync_sequence WHERE id = 1")
                .query(Long.class).single();
        String later = com.pomodoro408.domain.UtcTime.format(Instant.now().minusSeconds(1));
        cards.patch(original.id(), new PatchCard(PatchField.absent(), PatchField.absent(),
                PatchField.of("Server title"), PatchField.absent(), PatchField.absent()));
        var conflict = mapper.readTree(post(payload(globalCursor, globalCursor,
                List.of(upload(original, later)))).body());
        assertThat(conflict.get("acceptedReviewCardIds")).isEmpty();
        assertThat(conflict.get("reviewCards").get(0).get("title").asText()).isEqualTo("Server title");

        cards.delete(original.id());
        String newest = com.pomodoro408.domain.UtcTime.format(Instant.now());
        var stale = mapper.readTree(post(payload(globalCursor, globalCursor,
                List.of(upload(original, newest)))).body());
        assertThat(stale.get("acceptedReviewCardIds")).isEmpty();
        assertThat(stale.get("reviewCards").get(0).get("deletedAt").isNull()).isFalse();
        assertThat(cardRepository.find(original.id()).orElseThrow().deletedAt()).isNotNull();
    }

    @Test
    void oldSyncPayloadWithoutCardsRemainsAccepted() throws Exception {
        cards.create(new CreateCard(UUID.randomUUID().toString(), null, Subject.CN,
                "IPv4", "IPv4", "legacy note", "<p>legacy body</p>"));
        var response = post("{\"lastSyncSeq\":0,\"tasks\":[],\"sessions\":[]}");
        assertThat(response.statusCode()).isEqualTo(200);
        JsonNode body = mapper.readTree(response.body());
        assertThat(body.get("acceptedReviewCardIds")).isEmpty();
        assertThat(body.get("reviewCards")).isEmpty();
    }

    @Test
    void staleOfflineReviewPreservesNewerServerContent() throws Exception {
        String sessionId = UUID.randomUUID().toString();
        createSession(sessionId);
        var card = cards.create(new CreateCard(UUID.randomUUID().toString(), sessionId, Subject.CN,
                "IPv4", "IPv4", "old note", "<p>old body</p>"));
        cards.patch(card.id(), new PatchCard(PatchField.absent(), PatchField.absent(),
                PatchField.absent(), PatchField.of("server note"), PatchField.of("<p>server body</p>")));
        long cursor = jdbc.sql("SELECT current_seq FROM sync_sequence WHERE id = 1")
                .query(Long.class).single();
        String reviewedAt = com.pomodoro408.domain.UtcTime.format(Instant.now());
        String reviewUpdatedAt = com.pomodoro408.domain.UtcTime.format(Instant.now().plusSeconds(30));
        var staleReview = new java.util.HashMap<>(upload(card, reviewUpdatedAt));
        staleReview.put("reviewStatus", "REVIEWED");
        staleReview.put("reviewCount", 1);
        staleReview.put("lastReviewedAt", reviewedAt);
        staleReview.put("reviewOnlyUpdate", true);
        staleReview.put("syncSeq", null);
        staleReview.put("reviewBaseSeq", card.syncSeq());

        var response = mapper.readTree(post(payload(cursor, cursor, List.of(staleReview))).body());

        assertThat(response.get("acceptedReviewCardIds").get(0).asText()).isEqualTo(card.id());
        var saved = cardRepository.find(card.id()).orElseThrow();
        assertThat(saved.reviewHtml()).isEqualTo("<p>server body</p>");
        assertThat(saved.rawNote()).isEqualTo("server note");
        assertThat(saved.reviewStatus()).isEqualTo(ReviewStatus.REVIEWED);
        assertThat(saved.reviewCount()).isEqualTo(1);
        assertThat(saved.lastReviewedAt()).isEqualTo(reviewedAt);
        var session = sessions.getSession(sessionId);
        assertThat(session.reviewHtml()).isEqualTo("<p>server body</p>");

        long afterReviewSeq = jdbc.sql("SELECT current_seq FROM sync_sequence WHERE id = 1")
                .query(Long.class).single();
        var duplicate = mapper.readTree(post(payload(afterReviewSeq, cursor, List.of(staleReview))).body());
        assertThat(duplicate.get("acceptedReviewCardIds").get(0).asText()).isEqualTo(card.id());
        assertThat(duplicate.get("reviewCards").get(0).get("reviewHtml").asText()).isEqualTo("<p>server body</p>");
        assertThat(jdbc.sql("SELECT current_seq FROM sync_sequence WHERE id = 1").query(Long.class).single())
                .isEqualTo(afterReviewSeq);

        long beforeReset = jdbc.sql("SELECT current_seq FROM sync_sequence WHERE id = 1")
                .query(Long.class).single();
        cards.mark(card.id(), ReviewStatus.PENDING);
        long afterReset = jdbc.sql("SELECT current_seq FROM sync_sequence WHERE id = 1")
                .query(Long.class).single();

        var replay = mapper.readTree(post(payload(afterReset, cursor, List.of(staleReview))).body());
        assertThat(replay.get("acceptedReviewCardIds")).isEmpty();
        assertThat(cardRepository.find(card.id()).orElseThrow().reviewStatus()).isEqualTo(ReviewStatus.PENDING);
        assertThat(jdbc.sql("SELECT current_seq FROM sync_sequence WHERE id = 1").query(Long.class).single())
                .isEqualTo(afterReset);

        var currentVersionReview = new java.util.HashMap<>(upload(card,
                com.pomodoro408.domain.UtcTime.format(Instant.now())));
        currentVersionReview.put("syncSeq", afterReset);
        currentVersionReview.put("reviewBaseSeq", afterReset);
        currentVersionReview.put("reviewStatus", "REVIEWED");
        currentVersionReview.put("reviewCount", 2);
        currentVersionReview.put("lastReviewedAt", reviewedAt);
        currentVersionReview.put("reviewOnlyUpdate", true);
        var currentResponse = mapper.readTree(post(payload(afterReset, cursor,
                List.of(currentVersionReview))).body());
        assertThat(currentResponse.get("acceptedReviewCardIds").get(0).asText()).isEqualTo(card.id());
        var afterCurrentReview = cardRepository.find(card.id()).orElseThrow();
        assertThat(afterCurrentReview.reviewHtml()).isEqualTo("<p>server body</p>");
        assertThat(afterCurrentReview.rawNote()).isEqualTo("server note");
        assertThat(sessions.getSession(sessionId).reviewHtml()).isEqualTo("<p>server body</p>");
    }

    @Test
    void stalePendingLegacyMigrationCannotRevertRemoteReview() throws Exception {
        String sessionId = UUID.randomUUID().toString();
        createSession(sessionId);
        var card = cards.create(new CreateCard(UUID.randomUUID().toString(), sessionId, Subject.CN,
                "IPv4", "IPv4", "session note", "<p>card body</p>"));
        long appliedSessionSeq = sessions.getSession(sessionId).syncSeq();
        cards.mark(card.id(), ReviewStatus.REVIEWED);
        long cursor = jdbc.sql("SELECT current_seq FROM sync_sequence WHERE id = 1")
                .query(Long.class).single();

        var migrated = new java.util.HashMap<>(upload(card,
                com.pomodoro408.domain.UtcTime.format(Instant.now().plusSeconds(30))));
        migrated.put("syncSeq", null);
        migrated.put("reviewBaseSeq", appliedSessionSeq);
        migrated.put("reviewOnlyUpdate", true);
        migrated.put("reviewStatus", "PENDING");
        migrated.put("reviewCount", 0);
        migrated.put("lastReviewedAt", null);

        var response = mapper.readTree(post(payload(cursor, cursor, List.of(migrated))).body());

        assertThat(response.get("acceptedReviewCardIds")).isEmpty();
        assertThat(response.get("reviewCards").get(0).get("reviewHtml").asText()).isEqualTo("<p>card body</p>");
        assertThat(cardRepository.find(card.id()).orElseThrow().reviewStatus()).isEqualTo(ReviewStatus.REVIEWED);
        assertThat(sessions.getSession(sessionId).reviewStatus()).isEqualTo(ReviewStatus.REVIEWED);
        assertThat(cardRepository.find(card.id()).orElseThrow().reviewHtml()).isEqualTo("<p>card body</p>");
    }

    @Test
    void reviewOnlyRetryAtLatestCursorsReturnsVersionAndAllowsNextReview() throws Exception {
        var created = cards.create(new CreateCard(UUID.randomUUID().toString(), null, Subject.CN,
                "IPv4", "IPv4", "note", "<p>body</p>"));
        cards.mark(created.id(), ReviewStatus.REVIEWED);
        var current = cardRepository.find(created.id()).orElseThrow();
        long latest = syncSequence.currentSeq();

        var retryItem = new java.util.HashMap<>(upload(current, current.updatedAt()));
        retryItem.put("reviewOnlyUpdate", true);
        retryItem.put("reviewBaseSeq", current.syncSeq());
        var retry = mapper.readTree(post(payload(latest, latest, List.of(retryItem))).body());

        assertThat(retry.get("reviewCards").get(0).get("syncSeq").asLong()).isEqualTo(current.syncSeq());
        var resetItem = new java.util.HashMap<>(upload(current, current.updatedAt()));
        resetItem.put("reviewOnlyUpdate", true);
        resetItem.put("reviewBaseSeq", retry.get("reviewCards").get(0).get("syncSeq").asLong());
        resetItem.put("syncSeq", null);
        resetItem.put("reviewStatus", "PENDING");
        var reset = mapper.readTree(post(payload(latest, latest, List.of(resetItem))).body());

        assertThat(reset.get("acceptedReviewCardIds").get(0).asText()).isEqualTo(created.id());
        assertThat(cardRepository.find(created.id()).orElseThrow().reviewStatus()).isEqualTo(ReviewStatus.PENDING);
    }

    @Test
    void legacySessionReviewCreatesCardAtSourceReviewVersion() throws Exception {
        String sessionId = UUID.randomUUID().toString();
        createSession(sessionId);
        var session = sessions.getSession(sessionId);
        long reviewSeq = syncSequence.nextSeq();
        String reviewedAt = com.pomodoro408.domain.UtcTime.nowString();

        sessionRepository.update(session.withReview("<p>legacy</p>", ReviewStatus.REVIEWED, 1,
                reviewedAt, reviewSeq));

        var mirrored = cardRepository.findBySource(sessionId).orElseThrow();
        assertThat(cardRepository.reviewStateSeq(mirrored.id())).isEqualTo(reviewSeq);
        assertThat(mirrored.syncSeq()).isGreaterThan(reviewSeq);

        var firstOfflineReview = new java.util.HashMap<>(upload(mirrored,
                com.pomodoro408.domain.UtcTime.format(Instant.now().plusSeconds(30))));
        firstOfflineReview.put("syncSeq", null);
        firstOfflineReview.put("reviewOnlyUpdate", true);
        firstOfflineReview.put("reviewBaseSeq", reviewSeq);
        firstOfflineReview.put("reviewStatus", "PENDING");
        firstOfflineReview.put("reviewCount", 0);
        firstOfflineReview.put("lastReviewedAt", null);
        long cursor = syncSequence.currentSeq();
        var response = mapper.readTree(post(payload(cursor, cursor, List.of(firstOfflineReview))).body());

        assertThat(response.get("acceptedReviewCardIds").get(0).asText()).isEqualTo(mirrored.id());
        assertThat(cardRepository.find(mirrored.id()).orElseThrow().reviewStatus()).isEqualTo(ReviewStatus.PENDING);
    }

    @Test
    void sameBatchAuthoritativeSnapshotCannotReplaceFinalCardDelta() throws Exception {
        var initial = cards.create(new CreateCard(UUID.randomUUID().toString(), null, Subject.CN,
                "IPv4", "IPv4", "old note", "<p>old body</p>"));
        long cursor = syncSequence.currentSeq();
        var staleReview = new java.util.HashMap<>(upload(initial, initial.updatedAt()));
        staleReview.put("reviewOnlyUpdate", true);
        staleReview.put("reviewBaseSeq", initial.syncSeq());
        staleReview.put("syncSeq", null);

        var laterEdit = new java.util.HashMap<>(upload(initial,
                com.pomodoro408.domain.UtcTime.format(Instant.now().plusSeconds(30))));
        laterEdit.put("title", "new title");
        laterEdit.put("rawNote", "new note");
        laterEdit.put("reviewHtml", "<p>new body</p>");

        var response = mapper.readTree(post(payload(cursor, cursor, List.of(staleReview, laterEdit))).body());
        var saved = cardRepository.find(initial.id()).orElseThrow();
        var returned = response.get("reviewCards").get(0);
        assertThat(returned.get("title").asText()).isEqualTo(saved.title());
        assertThat(returned.get("rawNote").asText()).isEqualTo(saved.rawNote());
        assertThat(returned.get("reviewHtml").asText()).isEqualTo(saved.reviewHtml());
        assertThat(returned.get("syncSeq").asLong()).isEqualTo(saved.syncSeq());
    }

    @Test
    void syncedLinkedCardBridgesReviewFieldsWithoutChangingStudyTimestamp() throws Exception {
        String sessionId = UUID.randomUUID().toString();
        createSession(sessionId);
        var sessionBefore = sessions.getSession(sessionId);
        var card = cards.create(new CreateCard(UUID.randomUUID().toString(), sessionId, Subject.CN,
                "IPv4", "IPv4", "old note", "<p>old</p>"));
        long cursor = jdbc.sql("SELECT current_seq FROM sync_sequence WHERE id = 1")
                .query(Long.class).single();
        var edited = new java.util.HashMap<>(upload(card,
                com.pomodoro408.domain.UtcTime.format(Instant.now().plusSeconds(2))));
        edited.put("title", "IPv4 分片");
        edited.put("rawNote", "new note");
        edited.put("reviewHtml", "<p>new</p>");
        edited.put("reviewStatus", "REVIEWED");
        edited.put("reviewCount", 1);
        edited.put("lastReviewedAt", com.pomodoro408.domain.UtcTime.format(Instant.now()));
        var response = mapper.readTree(post(payload(cursor, cursor, List.of(edited))).body());
        assertThat(response.get("acceptedReviewCardIds").get(0).asText()).isEqualTo(card.id());
        var sessionAfter = sessions.getSession(sessionId);
        assertThat(sessionAfter.reviewHtml()).isEqualTo("<p>new</p>");
        assertThat(sessionAfter.reviewStatus()).isEqualTo(ReviewStatus.REVIEWED);
        assertThat(sessionAfter.reviewCount()).isEqualTo(1);
        assertThat(sessionAfter.updatedAt()).isEqualTo(sessionBefore.updatedAt());
        assertThat(sessionAfter.syncSeq()).isGreaterThan(sessionBefore.syncSeq());
    }

    @Test
    void migratedIdReplayConfirmsCanonicalVersionBeforeFollowingUndo() throws Exception {
        String source = UUID.randomUUID().toString();
        createSession(source);
        var canonical = cards.create(new CreateCard(UUID.randomUUID().toString(), source, Subject.CN,
                "TCP", "TCP", "server note", "<p>server body</p>"));
        long cursor = syncSequence.currentSeq();
        var mark = new java.util.HashMap<>(upload(canonical, com.pomodoro408.domain.UtcTime.nowString()));
        mark.put("id", source);
        mark.put("reviewOnlyUpdate", true);
        mark.put("reviewStatus", "REVIEWED");
        mark.put("reviewCount", 1);
        mark.put("lastReviewedAt", com.pomodoro408.domain.UtcTime.nowString());
        var committed = post(payload(cursor, cursor, List.of(mark)));
        assertThat(committed.statusCode()).isEqualTo(200);
        long committedCursor = syncSequence.currentSeq();

        var retry = mapper.readTree(post(payload(cursor, cursor, List.of(mark))).body());
        assertThat(retry.get("acceptedReviewCardIds").get(0).asText()).isEqualTo(source);
        assertThat(retry.get("reviewCards").get(0).get("id").asText()).isEqualTo(canonical.id());
        assertThat(syncSequence.currentSeq()).isEqualTo(committedCursor);
        var confirmed = cardRepository.find(canonical.id()).orElseThrow();
        var undo = new java.util.HashMap<>(upload(confirmed, com.pomodoro408.domain.UtcTime.nowString()));
        undo.put("reviewOnlyUpdate", true);
        undo.put("reviewStatus", "PENDING");
        undo.put("reviewCount", 0);
        undo.put("lastReviewedAt", null);
        var undone = mapper.readTree(post(payload(committedCursor, committedCursor, List.of(undo))).body());
        assertThat(undone.get("acceptedReviewCardIds").get(0).asText()).isEqualTo(canonical.id());
        var saved = cardRepository.find(canonical.id()).orElseThrow();
        assertThat(saved.reviewStatus()).isEqualTo(ReviewStatus.PENDING);
        assertThat(saved.reviewCount()).isZero();
        assertThat(saved.lastReviewedAt()).isNull();
        assertThat(saved.reviewHtml()).isEqualTo("<p>server body</p>");
        assertThat(sessions.getSession(source).reviewStatus()).isEqualTo(ReviewStatus.PENDING);
    }
}
