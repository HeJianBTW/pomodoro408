package com.pomodoro408;

import static org.assertj.core.api.Assertions.assertThat;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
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
class T10ReviewCardCrudTest {

    @TempDir
    static Path tempDir;

    @DynamicPropertySource
    static void registerProps(DynamicPropertyRegistry registry) {
        registry.add("spring.datasource.url", () -> "jdbc:sqlite:" + tempDir.resolve("t10.db"));
    }

    @LocalServerPort
    private int port;

    @Autowired
    private ObjectMapper objectMapper;

    private final HttpClient httpClient = HttpClient.newHttpClient();

    private HttpResponse<String> send(String method, String path, String jsonBody) throws Exception {
        HttpRequest.Builder builder = HttpRequest.newBuilder()
                .uri(URI.create("http://localhost:" + port + path))
                .header("Authorization", "Bearer test-secret-token");
        if (jsonBody != null) {
            builder.header("Content-Type", "application/json")
                    .method(method, HttpRequest.BodyPublishers.ofString(jsonBody));
        } else {
            builder.method(method, HttpRequest.BodyPublishers.noBody());
        }
        return httpClient.send(builder.build(), HttpResponse.BodyHandlers.ofString());
    }

    @Autowired
    private org.springframework.jdbc.core.simple.JdbcClient jdbc;

    @org.junit.jupiter.api.BeforeEach
    void clearStudyData() {
        jdbc.sql("DELETE FROM review_cards").update();
        jdbc.sql("DELETE FROM study_sessions").update();
    }

    @Test
    void independentCardCrudPreservesStudyFactsAndRejectsResurrection() throws Exception {
        String id = UUID.randomUUID().toString();
        String body = objectMapper.writeValueAsString(java.util.Map.of(
                "id", id, "subject", "CN", "title", "IPv4", "rawNote", "笔记", "reviewHtml", "<p>content</p>"));
        assertThat(send("POST", "/api/v1/review-cards", body).statusCode()).isEqualTo(201);
        JsonNode created = objectMapper.readTree(send("POST", "/api/v1/review-cards", body).body());
        long sequence = created.get("syncSeq").asLong();
        assertThat(created.get("sourceSessionId").isNull()).isTrue();
        assertThat(send("POST", "/api/v1/review-cards",
                body.replace("IPv4", "IPv6")).statusCode()).isEqualTo(409);
        JsonNode sessions = objectMapper.readTree(send("GET", "/api/v1/sessions", null).body());
        assertThat(sessions.get("total").asLong()).isZero();
        JsonNode patch = objectMapper.readTree(send("PATCH", "/api/v1/review-cards/" + id,
                "{\"title\":\"CIDR\",\"rawNote\":null}").body());
        assertThat(patch.get("rawNote").isNull()).isTrue();
        assertThat(patch.get("reviewHtml").asText()).isEqualTo("<p>content</p>");
        assertThat(patch.get("syncSeq").asLong()).isGreaterThan(sequence);
        String mark = "{\"reviewStatus\":\"REVIEWED\"}";
        JsonNode first = objectMapper.readTree(send("POST", "/api/v1/review-cards/" + id + "/review", mark).body());
        JsonNode retry = objectMapper.readTree(send("POST", "/api/v1/review-cards/" + id + "/review", mark).body());
        assertThat(first).isEqualTo(retry);
        assertThat(first.get("reviewCount").asInt()).isEqualTo(1);
        assertThat(send("PATCH", "/api/v1/review-cards/" + id,
                "{\"reviewHtml\":\"" + "a".repeat(512 * 1024 + 1) + "\"}").statusCode()).isEqualTo(400);
        assertThat(send("GET", "/api/v1/review-cards?limit=0", null).statusCode()).isEqualTo(400);
        assertThat(send("DELETE", "/api/v1/review-cards/" + id, null).statusCode()).isEqualTo(204);
        assertThat(send("DELETE", "/api/v1/review-cards/" + id, null).statusCode()).isEqualTo(204);
        assertThat(send("GET", "/api/v1/review-cards/" + id, null).statusCode()).isEqualTo(404);
        assertThat(send("POST", "/api/v1/review-cards", body).statusCode()).isEqualTo(409);
        assertThat(objectMapper.readTree(send("GET", "/api/v1/sessions", null).body())
                .get("total").asLong()).isZero();
    }
    @Autowired
    private com.pomodoro408.service.StudySessionService sessionService;
    @Autowired
    private com.pomodoro408.service.ReviewCardService cardService;
    @Autowired
    private com.pomodoro408.repository.ReviewCardRepository cardRepository;

    private JsonNode createSession(String id) throws Exception {
        String now = com.pomodoro408.domain.UtcTime.format(java.time.Instant.now().minusSeconds(60));
        String body = objectMapper.writeValueAsString(java.util.Map.of(
                "id", id, "subject", "CN", "mode", "POMODORO", "status", "COMPLETED",
                "plannedMinutes", 1, "actualSeconds", 60, "startedAt", now, "endedAt", now, "source", "IOS"));
        var response = send("POST", "/api/v1/sessions", body);
        assertThat(response.statusCode()).isEqualTo(201);
        return objectMapper.readTree(response.body());
    }

    @Test
    void legacySessionUuidCannotOverwriteIndependentCardOrResurrectIt() throws Exception {
        for (boolean deleted : List.of(false, true)) {
            String id = UUID.randomUUID().toString();
            cardService.create(new com.pomodoro408.service.ReviewCardService.CreateCard(
                    id, null, com.pomodoro408.domain.Subject.CN, null, "Independent", null, "<p>original</p>"));
            if (deleted) {
                cardService.delete(id);
            }
            createSession(id);
            sessionService.saveReviewHtml(id, "<p>legacy</p>", null);
            var original = cardRepository.find(id).orElseThrow();
            assertThat(original.sourceSessionId()).isNull();
            assertThat(original.reviewHtml()).isEqualTo("<p>original</p>");
            assertThat(original.deletedAt() != null).isEqualTo(deleted);
            var linked = cardRepository.findBySource(id).orElseThrow();
            assertThat(linked.id()).isNotEqualTo(id);
            assertThat(linked.reviewHtml()).isEqualTo("<p>legacy</p>");
        }
    }

    @Test
    void staleOfflineNotePreservesNewReviewAndDeletedCardStaysDeleted() throws Exception {
        String id = UUID.randomUUID().toString();
        createSession(id);
        sessionService.saveReviewHtml(id, "<p>card</p>", null);
        JsonNode pull = objectMapper.readTree(send("POST", "/api/v1/sync",
                "{\"lastSyncSeq\":0,\"tasks\":[],\"sessions\":[]}").body());
        long baseline = pull.get("latestSyncSeq").asLong();
        var offline = objectMapper.valueToTree(sessionService.getSession(id));
        cardService.mark(id, com.pomodoro408.domain.ReviewStatus.REVIEWED);
        var reviewed = cardService.get(id);
        var pendingUpload = (com.fasterxml.jackson.databind.node.ObjectNode) offline;
        pendingUpload.put("note", "Offline note");
        pendingUpload.put("updatedAt", com.pomodoro408.domain.UtcTime.format(java.time.Instant.now().plusSeconds(1)));
        pendingUpload.putNull("reviewHtml");
        String payload = objectMapper.writeValueAsString(java.util.Map.of(
                "lastSyncSeq", baseline, "tasks", List.of(), "sessions", List.of(pendingUpload)));
        assertThat(send("POST", "/api/v1/sync", payload).statusCode()).isEqualTo(200);
        assertThat(sessionService.getSession(id).note()).isEqualTo("Offline note");
        assertThat(cardService.get(id).reviewStatus()).isEqualTo(com.pomodoro408.domain.ReviewStatus.REVIEWED);
        assertThat(cardService.get(id).reviewCount()).isEqualTo(reviewed.reviewCount());
        assertThat(cardService.get(id).lastReviewedAt()).isEqualTo(reviewed.lastReviewedAt());
        cardService.delete(id);
        org.assertj.core.api.Assertions.assertThatThrownBy(() -> sessionService.saveReviewHtml(id, "<p>again</p>", null))
                .isInstanceOf(com.pomodoro408.api.ApiException.class);
        org.assertj.core.api.Assertions.assertThatThrownBy(() -> sessionService.markReviewed(
                id, com.pomodoro408.domain.ReviewStatus.REVIEWED))
                .isInstanceOf(com.pomodoro408.api.ApiException.class);
        pendingUpload.put("updatedAt", com.pomodoro408.domain.UtcTime.format(java.time.Instant.now().plusSeconds(2)));
        pendingUpload.put("note", "Note after deletion");
        pendingUpload.put("reviewStatus", "REVIEWED");
        pendingUpload.put("reviewCount", 1);
        payload = objectMapper.writeValueAsString(java.util.Map.of(
                "lastSyncSeq", baseline, "tasks", List.of(), "sessions", List.of(pendingUpload)));
        assertThat(send("POST", "/api/v1/sync", payload).statusCode()).isEqualTo(200);
        var session = sessionService.getSession(id);
        assertThat(session.note()).isEqualTo("Note after deletion");
        assertThat(session.reviewHtml()).isNull();
        assertThat(session.reviewStatus()).isNull();
        assertThat(session.reviewCount()).isZero();
        assertThat(session.lastReviewedAt()).isNull();
        assertThat(cardRepository.find(id).orElseThrow().deletedAt()).isNotNull();
    }

    private void uploadSession(JsonNode row, long baseline) throws Exception {
        var payload = objectMapper.writeValueAsString(java.util.Map.of(
                "lastSyncSeq", baseline, "tasks", List.of(), "sessions", List.of(row)));
        assertThat(send("POST", "/api/v1/sync", payload).statusCode()).isEqualTo(200);
    }

    @Test
    void oldNoteUploadCannotRestoreExplicitlyClearedHtml() throws Exception {
        String id = UUID.randomUUID().toString();
        createSession(id);
        sessionService.saveReviewHtml(id, "<p>old body</p>", null);
        var stale = objectMapper.valueToTree(sessionService.getSession(id));
        long baseline = sessionService.getSession(id).syncSeq();
        assertThat(send("PATCH", "/api/v1/review-cards/" + id,
                "{\"reviewHtml\":null}").statusCode()).isEqualTo(200);
        var upload = (com.fasterxml.jackson.databind.node.ObjectNode) stale;
        upload.put("updatedAt", com.pomodoro408.domain.UtcTime.format(java.time.Instant.now().plusSeconds(1)));
        upload.put("note", "Note after HTML cleared");
        uploadSession(upload, baseline);
        assertThat(sessionService.getSession(id).note()).isEqualTo("Note after HTML cleared");
        assertThat(sessionService.getSession(id).reviewHtml()).isNull();
        assertThat(cardService.get(id).reviewHtml()).isNull();
    }

    @Test
    void titleOnlyEditDoesNotDiscardValidOfflineReview() throws Exception {
        String id = UUID.randomUUID().toString();
        createSession(id);
        sessionService.saveReviewHtml(id, "<p>body</p>", null);
        var old = sessionService.getSession(id);
        var upload = (com.fasterxml.jackson.databind.node.ObjectNode) objectMapper.valueToTree(old);
        assertThat(send("PATCH", "/api/v1/review-cards/" + id,
                "{\"title\":\"New title\"}").statusCode()).isEqualTo(200);
        assertThat(sessionService.getSession(id).syncSeq()).isEqualTo(old.syncSeq());
        String now = com.pomodoro408.domain.UtcTime.format(java.time.Instant.now().plusSeconds(1));
        upload.put("updatedAt", now);
        upload.put("reviewStatus", "REVIEWED");
        upload.put("reviewCount", 1);
        upload.put("lastReviewedAt", now);
        uploadSession(upload, old.syncSeq());
        var card = cardService.get(id);
        assertThat(card.title()).isEqualTo("New title");
        assertThat(card.reviewStatus()).isEqualTo(com.pomodoro408.domain.ReviewStatus.REVIEWED);
        assertThat(card.reviewCount()).isEqualTo(1);
        assertThat(card.lastReviewedAt()).isEqualTo(now);
    }

    @Test
    void whitespaceHtmlHasConsistentSummaryAcrossCreateAndList() throws Exception {
        for (String html : List.of("\n\t", "\u2003", "<p>body</p>")) {
            String id = UUID.randomUUID().toString();
            String body = objectMapper.writeValueAsString(java.util.Map.of(
                    "id", id, "subject", "CN", "title", "Whitespace", "reviewHtml", html));
            JsonNode created = objectMapper.readTree(send("POST", "/api/v1/review-cards", body).body());
            boolean expected = !html.isBlank();
            assertThat(!created.get("reviewHtml").asText().isBlank()).isEqualTo(expected);
            var summaries = cardService.list(com.pomodoro408.domain.Subject.CN, null, 100, 0);
            assertThat(summaries.stream().filter(c -> c.id().equals(id)).findFirst().orElseThrow().hasReview())
                    .isEqualTo(expected);
            assertThat(com.pomodoro408.service.ReviewCardService.CardSummary.from(cardService.get(id)).hasReview())
                    .isEqualTo(expected);
        }
    }

    @Test
    void legacyNullStatusTitleEditPreservesOfflineReview() throws Exception {
        String id = UUID.randomUUID().toString();
        var initial = (com.fasterxml.jackson.databind.node.ObjectNode) createSession(id);
        initial.put("updatedAt", com.pomodoro408.domain.UtcTime.format(java.time.Instant.now().plusSeconds(1)));
        initial.put("reviewHtml", "<p>Legacy body</p>");
        initial.putNull("reviewStatus");
        initial.put("reviewCount", 0);
        uploadSession(initial, initial.get("syncSeq").asLong());
        var legacy = sessionService.getSession(id);
        assertThat(legacy.reviewStatus()).isNull();
        assertThat(cardService.get(id).reviewStatus()).isEqualTo(com.pomodoro408.domain.ReviewStatus.PENDING);
        var upload = (com.fasterxml.jackson.databind.node.ObjectNode) objectMapper.valueToTree(legacy);
        assertThat(send("PATCH", "/api/v1/review-cards/" + id,
                "{\"title\":\"Legacy card title\"}").statusCode()).isEqualTo(200);
        assertThat(sessionService.getSession(id).syncSeq()).isEqualTo(legacy.syncSeq());
        assertThat(sessionService.getSession(id).reviewStatus()).isNull();
        String now = com.pomodoro408.domain.UtcTime.format(java.time.Instant.now().plusSeconds(2));
        upload.put("updatedAt", now);
        upload.put("reviewStatus", "REVIEWED");
        upload.put("reviewCount", 1);
        upload.put("lastReviewedAt", now);
        uploadSession(upload, legacy.syncSeq());
        var card = cardService.get(id);
        assertThat(card.title()).isEqualTo("Legacy card title");
        assertThat(card.reviewStatus()).isEqualTo(com.pomodoro408.domain.ReviewStatus.REVIEWED);
        assertThat(card.reviewCount()).isEqualTo(1);
        assertThat(card.lastReviewedAt()).isEqualTo(now);
    }

    @Test
    void noteOnlySessionEditDoesNotDiscardOfflineReview() throws Exception {
        String id = UUID.randomUUID().toString();
        createSession(id);
        sessionService.saveReviewHtml(id, "<p>body</p>", null);
        var old = sessionService.getSession(id);
        var upload = (com.fasterxml.jackson.databind.node.ObjectNode) objectMapper.valueToTree(old);
        assertThat(send("PATCH", "/api/v1/sessions/" + id,
                "{\"note\":\"Another note\"}").statusCode()).isEqualTo(200);
        String now = com.pomodoro408.domain.UtcTime.format(java.time.Instant.now().plusSeconds(2));
        upload.put("updatedAt", now);
        upload.put("reviewStatus", "REVIEWED");
        upload.put("reviewCount", 1);
        upload.put("lastReviewedAt", now);
        uploadSession(upload, old.syncSeq());
        assertThat(cardService.get(id).reviewStatus()).isEqualTo(com.pomodoro408.domain.ReviewStatus.REVIEWED);
        assertThat(cardService.get(id).reviewCount()).isEqualTo(1);
        assertThat(cardService.get(id).lastReviewedAt()).isEqualTo(now);
    }

    @Test
    void advancedGlobalCursorDoesNotProveReviewRowWasApplied() throws Exception {
        String id = UUID.randomUUID().toString();
        createSession(id);
        sessionService.saveReviewHtml(id, "<p>body</p>", null);
        var stale = (com.fasterxml.jackson.databind.node.ObjectNode) objectMapper.valueToTree(sessionService.getSession(id));
        cardService.mark(id, com.pomodoro408.domain.ReviewStatus.REVIEWED);
        var reviewed = cardService.get(id);
        long advanced = objectMapper.readTree(send("POST", "/api/v1/sync",
                "{\"lastSyncSeq\":0,\"tasks\":[],\"sessions\":[]}").body()).get("latestSyncSeq").asLong();
        stale.put("note", "Edited during pull");
        stale.put("updatedAt", com.pomodoro408.domain.UtcTime.format(java.time.Instant.now().plusSeconds(2)));
        uploadSession(stale, advanced);
        assertThat(sessionService.getSession(id).note()).isEqualTo("Edited during pull");
        assertThat(cardService.get(id).reviewStatus()).isEqualTo(com.pomodoro408.domain.ReviewStatus.REVIEWED);
        assertThat(cardService.get(id).reviewCount()).isEqualTo(1);
        assertThat(cardService.get(id).lastReviewedAt()).isEqualTo(reviewed.lastReviewedAt());
        var applied = sessionService.getSession(id);
        var undo = (com.fasterxml.jackson.databind.node.ObjectNode) objectMapper.valueToTree(applied);
        undo.put("updatedAt", com.pomodoro408.domain.UtcTime.format(java.time.Instant.now().plusSeconds(3)));
        undo.put("reviewStatus", "PENDING");
        undo.put("reviewCount", 0);
        undo.putNull("lastReviewedAt");
        uploadSession(undo, applied.syncSeq());
        assertThat(cardService.get(id).reviewStatus()).isEqualTo(com.pomodoro408.domain.ReviewStatus.PENDING);
        assertThat(cardService.get(id).reviewCount()).isZero();
        assertThat(cardService.get(id).lastReviewedAt()).isNull();
    }

}
