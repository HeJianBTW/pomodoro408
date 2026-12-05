package com.pomodoro408;

import static org.assertj.core.api.Assertions.assertThat;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.repository.SyncSequenceRepository;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.file.Path;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicInteger;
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
class T05McpTest {

    @TempDir
    static Path tempDir;

    @DynamicPropertySource
    static void registerProps(DynamicPropertyRegistry registry) {
        registry.add("spring.datasource.url", () -> "jdbc:sqlite:" + tempDir.resolve("t05.db"));
    }

    @LocalServerPort
    private int port;

    @Autowired
    private ObjectMapper objectMapper;

    @Autowired
    private SyncSequenceRepository syncSequenceRepository;

    private final HttpClient httpClient = HttpClient.newHttpClient();
    private final AtomicInteger rpcId = new AtomicInteger(1);

    private HttpResponse<String> mcpPost(String sessionId, Map<String, Object> payload) throws Exception {
        String json = objectMapper.writeValueAsString(payload);
        HttpRequest.Builder builder = HttpRequest.newBuilder()
                .uri(URI.create("http://localhost:" + port + "/mcp"))
                .header("Authorization", "Bearer test-secret-token")
                .header("Content-Type", "application/json")
                .header("Accept", "application/json, text/event-stream");
        if (sessionId != null) {
            builder.header("Mcp-Session-Id", sessionId);
        }
        return httpClient.send(
                builder.POST(HttpRequest.BodyPublishers.ofString(json)).build(),
                HttpResponse.BodyHandlers.ofString());
    }

    private JsonNode parseRpcResponse(HttpResponse<String> response) throws Exception {
        String ct = response.headers().firstValue("Content-Type").orElse("");
        String body = response.body();
        if (ct.contains("text/event-stream")) {
            for (String line : body.split("\r?\n")) {
                if (line.startsWith("data:")) {
                    String data = line.substring(5).trim();
                    if (!data.isEmpty()) {
                        return objectMapper.readTree(data);
                    }
                }
            }
            throw new AssertionError("No data event found in SSE body: " + body);
        }
        return objectMapper.readTree(body);
    }

    private JsonNode callTool(String sessionId, String name, Map<String, Object> arguments) throws Exception {
        var resp = mcpPost(
                sessionId,
                Map.of(
                        "jsonrpc", "2.0",
                        "id", rpcId.getAndIncrement(),
                        "method", "tools/call",
                        "params", Map.of("name", name, "arguments", arguments)));
        assertThat(resp.statusCode()).isEqualTo(200);
        return parseRpcResponse(resp).get("result");
    }

    private JsonNode parseToolJson(JsonNode callResult) throws Exception {
        assertThat(callResult.path("isError").asBoolean(false)).isFalse();
        String text = callResult.get("content").get(0).get("text").asText();
        return objectMapper.readTree(text);
    }

    @Test
    void fullStreamableHttpMcpHandshakeAllNineToolsAndSubjectsResource() throws Exception {
        // 1. initialize
        var initResp = mcpPost(
                null,
                Map.of(
                        "jsonrpc", "2.0",
                        "id", rpcId.getAndIncrement(),
                        "method", "initialize",
                        "params", Map.of(
                                "protocolVersion", "2025-03-26",
                                "capabilities", Map.of(),
                                "clientInfo", Map.of("name", "pomodoro408-test-client", "version", "1.0.0"))));
        assertThat(initResp.statusCode()).isEqualTo(200);
        String sessionId = initResp.headers().firstValue("Mcp-Session-Id").orElse(null);
        assertThat(sessionId).isNotBlank();
        JsonNode initBody = parseRpcResponse(initResp);
        assertThat(initBody.at("/result/serverInfo/name").asText()).isEqualTo("pomodoro408-mcp");

        // 2. notifications/initialized
        var notifResp = mcpPost(
                sessionId,
                Map.of("jsonrpc", "2.0", "method", "notifications/initialized"));
        assertThat(notifResp.statusCode()).isIn(200, 202);

        // 3. tools/list
        var toolsListResp = mcpPost(
                sessionId,
                Map.of("jsonrpc", "2.0", "id", rpcId.getAndIncrement(), "method", "tools/list", "params", Map.of()));
        assertThat(toolsListResp.statusCode()).isEqualTo(200);
        JsonNode toolsArray = parseRpcResponse(toolsListResp).at("/result/tools");
        Set<String> toolNames = new HashSet<>();
        toolsArray.forEach(t -> toolNames.add(t.get("name").asText()));
        assertThat(toolNames).containsExactlyInAnyOrder(
                "create_review_card", "list_review_cards", "get_review_card",
                "update_review_card", "mark_review_card", "delete_review_card",
                "get_study_summary",
                "list_study_sessions",
                "log_study_session",
                "update_study_session",
                "delete_study_session",
                "get_session_review_html",
                "save_session_review_html",
                "mark_session_reviewed",
                "list_study_tasks",
                "create_study_task",
                "update_study_task",
                "get_subject_weakness_report");

        String cardId = UUID.randomUUID().toString();
        JsonNode card = parseToolJson(callTool(sessionId, "create_review_card",
                Map.of("id", cardId, "subject", "CN", "title", "IPv4", "reviewHtml", "<p>note</p>")));
        assertThat(card.get("id").asText()).isEqualTo(cardId);
        assertThat(card.has("reviewHtml")).isFalse();
        assertThat(parseToolJson(callTool(sessionId, "get_review_card",
                Map.of("id", cardId))).get("reviewHtml").asText()).isEqualTo("<p>note</p>");
        assertThat(parseToolJson(callTool(sessionId, "list_review_cards",
                Map.of("subject", "CN"))).isArray()).isTrue();
        parseToolJson(callTool(sessionId, "update_review_card", Map.of("id", cardId, "title", "IPv6")));
        assertThat(parseToolJson(callTool(sessionId, "mark_review_card",
                Map.of("id", cardId, "reviewStatus", "REVIEWED"))).get("reviewCount").asInt()).isEqualTo(1);
        assertThat(parseToolJson(callTool(sessionId, "delete_review_card",
                Map.of("id", cardId))).get("deleted").asBoolean()).isTrue();

        // 4. create_study_task + list_study_tasks
        JsonNode createdTask = parseToolJson(callTool(
                sessionId,
                "create_study_task",
                Map.of(
                        "title", "408 Virtual Memory",
                        "subject", "OS",
                        "topicTag", "Paging",
                        "estimatedPomodoros", 3,
                        "dueDate", "2026-12-20")));
        String taskId = createdTask.get("id").asText();
        assertThat(createdTask.get("completedPomodoros").asLong()).isEqualTo(0L);

        // 5. log_study_session with clientRequestId idempotency
        String reqId = UUID.randomUUID().toString();
        String fixedStart = "2026-11-30T08:00:00.000Z";
        JsonNode logged1 = parseToolJson(callTool(
                sessionId,
                "log_study_session",
                Map.of(
                        "subject", "OS",
                        "actualMinutes", 30,
                        "startedAt", fixedStart,
                        "taskId", taskId,
                        "note", "Page replacement",
                        "clientRequestId", reqId)));
        assertThat(logged1.get("id").asText()).isEqualTo(reqId);
        assertThat(logged1.get("actualSeconds").asInt()).isEqualTo(1800);
        assertThat(logged1.get("status").asText()).isEqualTo("MANUAL");
        assertThat(logged1.get("source").asText()).isEqualTo("MCP");
        assertThat(logged1.get("plannedMinutes").asInt()).isEqualTo(0);

        // Replay with identical params -> returns exact same record without syncSeq bump
        JsonNode loggedReplay = parseToolJson(callTool(
                sessionId,
                "log_study_session",
                Map.of(
                        "subject", "OS",
                        "actualMinutes", 30,
                        "startedAt", fixedStart,
                        "taskId", taskId,
                        "note", "Page replacement",
                        "clientRequestId", reqId)));
        assertThat(loggedReplay.get("syncSeq").asLong()).isEqualTo(logged1.get("syncSeq").asLong());

        // Replay with different params -> IDEMPOTENCY_CONFLICT error
        JsonNode conflictResult = callTool(
                sessionId,
                "log_study_session",
                Map.of(
                        "subject", "OS",
                        "actualMinutes", 45,
                        "startedAt", fixedStart,
                        "taskId", taskId,
                        "clientRequestId", reqId));
        assertThat(conflictResult.path("isError").asBoolean(false)).isTrue();
        assertThat(conflictResult.get("content").get(0).get("text").asText()).contains("IDEMPOTENCY_CONFLICT");

        // 5b. save_session_review_html + mark_session_reviewed (compact MCP view omits raw reviewHtml)
        JsonNode savedReview = parseToolJson(callTool(
                sessionId,
                "save_session_review_html",
                Map.of(
                        "id", reqId,
                        "reviewHtml", "<!DOCTYPE html><html><body><h1>OS Review</h1></body></html>")));
        assertThat(savedReview.get("hasReview").asBoolean()).isTrue();
        assertThat(savedReview.get("reviewHtmlBytes").asInt()).isGreaterThan(0);
        assertThat(savedReview.has("reviewHtml")).isFalse();
        assertThat(savedReview.get("reviewStatus").asText()).isEqualTo("PENDING");
        assertThat(savedReview.get("reviewCount").asInt()).isEqualTo(0);

        JsonNode oversizedReview = callTool(
                sessionId,
                "save_session_review_html",
                Map.of("id", reqId, "reviewHtml", "<html>" + "a".repeat(512 * 1024) + "</html>"));
        assertThat(oversizedReview.path("isError").asBoolean(false)).isTrue();
        assertThat(oversizedReview.get("content").get(0).get("text").asText()).contains("VALIDATION_ERROR");

        JsonNode markedReviewed = parseToolJson(callTool(
                sessionId,
                "mark_session_reviewed",
                Map.of("id", reqId)));
        assertThat(markedReviewed.get("reviewStatus").asText()).isEqualTo("REVIEWED");
        assertThat(markedReviewed.get("reviewCount").asInt()).isEqualTo(1);
        assertThat(markedReviewed.get("lastReviewedAt").isNull()).isFalse();

        // Updating HTML on an already-REVIEWED session without reviewStatus preserves REVIEWED
        JsonNode updatedReview = parseToolJson(callTool(
                sessionId,
                "save_session_review_html",
                Map.of(
                        "id", reqId,
                        "reviewHtml", "<!DOCTYPE html><html><body><h1>OS Review v2</h1></body></html>")));
        assertThat(updatedReview.get("reviewStatus").asText()).isEqualTo("REVIEWED");
        assertThat(updatedReview.get("reviewCount").asInt()).isEqualTo(1);

        // get_session_review_html returns the full HTML body for a single session
        JsonNode fetchedReview = parseToolJson(callTool(
                sessionId,
                "get_session_review_html",
                Map.of("id", reqId)));
        assertThat(fetchedReview.get("id").asText()).isEqualTo(reqId);
        JsonNode independentReview = parseToolJson(callTool(sessionId, "get_review_card", Map.of("id", reqId)));
        assertThat(independentReview.get("sourceSessionId").asText()).isEqualTo(reqId);
        assertThat(independentReview.get("reviewHtml")).isEqualTo(fetchedReview.get("reviewHtml"));
        parseToolJson(callTool(sessionId, "update_review_card",
                Map.of("id", reqId, "reviewHtml", "<p>new card body</p>")));
        assertThat(parseToolJson(callTool(sessionId, "get_session_review_html",
                Map.of("id", reqId))).get("reviewHtml").asText()).isEqualTo("<p>new card body</p>");
        assertThat(fetchedReview.get("reviewHtml").asText()).contains("OS Review v2");
        assertThat(fetchedReview.get("reviewStatus").asText()).isEqualTo("REVIEWED");
        assertThat(fetchedReview.get("reviewCount").asInt()).isEqualTo(1);

        parseToolJson(callTool(sessionId, "update_review_card",
                Map.of("id", reqId, "reviewHtml", fetchedReview.get("reviewHtml").asText())));
        // Verify task completedPomodoros auto-incremented to 1
        JsonNode tasksList = parseToolJson(callTool(sessionId, "list_study_tasks", Map.of("subject", "OS")));
        assertThat(tasksList.get(0).get("completedPomodoros").asLong()).isEqualTo(1L);

        // 6. update_study_session (actualMinutes recomputes actualSeconds & endedAt)
        JsonNode updatedSession = parseToolJson(callTool(
                sessionId,
                "update_study_session",
                Map.of("id", reqId, "actualMinutes", 40, "note", "Updated note")));
        assertThat(updatedSession.get("actualSeconds").asInt()).isEqualTo(2400);
        assertThat(updatedSession.get("endedAt").asText()).isEqualTo("2026-11-30T08:40:00.000Z");

        // After edit (30->40), replaying original 30m request still succeeds; replaying 40m or omitting startedAt conflicts
        JsonNode replayAfterEdit = parseToolJson(callTool(
                sessionId,
                "log_study_session",
                Map.of(
                        "subject", "OS",
                        "actualMinutes", 30,
                        "startedAt", fixedStart,
                        "taskId", taskId,
                        "note", "Page replacement",
                        "clientRequestId", reqId)));
        assertThat(replayAfterEdit.get("actualSeconds").asInt()).isEqualTo(2400);

        JsonNode replayEditedParams = callTool(
                sessionId,
                "log_study_session",
                Map.of(
                        "subject", "OS",
                        "actualMinutes", 40,
                        "startedAt", fixedStart,
                        "taskId", taskId,
                        "note", "Updated note",
                        "clientRequestId", reqId));
        assertThat(replayEditedParams.path("isError").asBoolean(false)).isTrue();
        assertThat(replayEditedParams.get("content").get(0).get("text").asText()).contains("IDEMPOTENCY_CONFLICT");

        JsonNode replayMissingStart = callTool(
                sessionId,
                "log_study_session",
                Map.of(
                        "subject", "OS",
                        "actualMinutes", 30,
                        "taskId", taskId,
                        "note", "Page replacement",
                        "clientRequestId", reqId));
        assertThat(replayMissingStart.path("isError").asBoolean(false)).isTrue();
        assertThat(replayMissingStart.get("content").get(0).get("text").asText()).contains("IDEMPOTENCY_CONFLICT");

        // Blank clientRequestId must fail validation; 1441 minutes must succeed
        JsonNode blankReqIdErr = callTool(
                sessionId,
                "log_study_session",
                Map.of("subject", "OS", "actualMinutes", 25, "clientRequestId", "   "));
        assertThat(blankReqIdErr.path("isError").asBoolean(false)).isTrue();
        assertThat(blankReqIdErr.get("content").get(0).get("text").asText()).contains("VALIDATION_ERROR");

        // 7. list_study_sessions + get_study_summary + get_subject_weakness_report
        JsonNode sessionPage = parseToolJson(callTool(
                sessionId, "list_study_sessions", Map.of("subject", "OS", "limit", 10, "offset", 0)));
        assertThat(sessionPage.get("total").asLong()).isEqualTo(1L);

        JsonNode summary = parseToolJson(callTool(
                sessionId,
                "get_study_summary",
                Map.of("fromDate", "2026-11-30", "toDate", "2026-11-30", "timezone", "Asia/Shanghai")));
        assertThat(summary.get("totalActualSeconds").asLong()).isEqualTo(2400L);

        JsonNode weakness = parseToolJson(callTool(
                sessionId, "get_subject_weakness_report", Map.of("days", 14, "timezone", "Asia/Shanghai")));
        assertThat(weakness.get("subjects")).hasSize(4);

        // 8. Unedited session: create (1441 min), omit-startedAt idempotent replay, delete, then exact replay fails
        String uneditedId = UUID.randomUUID().toString();
        Map<String, Object> uneditedArgs = Map.of(
                "subject", "OS",
                "actualMinutes", 1441,
                "taskId", taskId,
                "note", "Marathon review",
                "clientRequestId", uneditedId);
        JsonNode createdUnedited = parseToolJson(callTool(sessionId, "log_study_session", uneditedArgs));
        assertThat(createdUnedited.get("actualSeconds").asInt()).isEqualTo(86460);
        JsonNode replayUnedited = parseToolJson(callTool(sessionId, "log_study_session", uneditedArgs));
        assertThat(replayUnedited.get("syncSeq").asLong()).isEqualTo(createdUnedited.get("syncSeq").asLong());

        long seqBeforeDelete = syncSequenceRepository.currentSeq();
        JsonNode deletedUnedited = parseToolJson(callTool(sessionId, "delete_study_session", Map.of("id", uneditedId)));
        assertThat(deletedUnedited.get("deleted").asBoolean()).isTrue();
        assertThat(syncSequenceRepository.currentSeq()).isGreaterThan(seqBeforeDelete);

        JsonNode replayDeletedExact = callTool(sessionId, "log_study_session", uneditedArgs);
        assertThat(replayDeletedExact.path("isError").asBoolean(false)).isTrue();
        assertThat(replayDeletedExact.get("content").get(0).get("text").asText()).contains("IDEMPOTENCY_CONFLICT");

        JsonNode sessionsAfterDelete = parseToolJson(callTool(
                sessionId, "list_study_sessions", Map.of("subject", "OS", "limit", 10, "offset", 0)));
        assertThat(sessionsAfterDelete.get("total").asLong()).isEqualTo(1L);
        JsonNode tasksAfterDelete = parseToolJson(callTool(sessionId, "list_study_tasks", Map.of("subject", "OS")));
        assertThat(tasksAfterDelete.get(0).get("completedPomodoros").asLong()).isEqualTo(1L);

        // 8b. Year-9999 boundary: replay conflict wins over endedAt overflow; create/update overflow returns VALIDATION_ERROR
        String edgeId = UUID.randomUUID().toString();
        JsonNode edgeCreated = parseToolJson(callTool(
                sessionId,
                "log_study_session",
                Map.of(
                        "subject", "DS",
                        "actualMinutes", 1,
                        "startedAt", "9999-12-31T23:58:00.000Z",
                        "clientRequestId", edgeId)));
        assertThat(edgeCreated.get("endedAt").asText()).isEqualTo("9999-12-31T23:59:00.000Z");

        JsonNode edgeReplayConflict = callTool(
                sessionId,
                "log_study_session",
                Map.of(
                        "subject", "DS",
                        "actualMinutes", 2,
                        "startedAt", "9999-12-31T23:58:00.000Z",
                        "clientRequestId", edgeId));
        assertThat(edgeReplayConflict.path("isError").asBoolean(false)).isTrue();
        assertThat(edgeReplayConflict.get("content").get(0).get("text").asText()).contains("IDEMPOTENCY_CONFLICT");

        JsonNode edgeCreateOverflow = callTool(
                sessionId,
                "log_study_session",
                Map.of("subject", "DS", "actualMinutes", 2, "startedAt", "9999-12-31T23:58:00.000Z"));
        assertThat(edgeCreateOverflow.path("isError").asBoolean(false)).isTrue();
        assertThat(edgeCreateOverflow.get("content").get(0).get("text").asText()).contains("VALIDATION_ERROR");

        JsonNode edgeUpdateOverflow = callTool(
                sessionId,
                "update_study_session",
                Map.of("id", edgeId, "actualMinutes", 2));
        assertThat(edgeUpdateOverflow.path("isError").asBoolean(false)).isTrue();
        assertThat(edgeUpdateOverflow.get("content").get(0).get("text").asText()).contains("VALIDATION_ERROR");

        // 9. update_study_task (edit then soft-delete)
        JsonNode updatedTask = parseToolJson(callTool(
                sessionId, "update_study_task", Map.of("id", taskId, "status", "DONE")));
        assertThat(updatedTask.get("status").asText()).isEqualTo("DONE");

        JsonNode deletedTask = parseToolJson(callTool(
                sessionId, "update_study_task", Map.of("id", taskId, "deleted", true)));
        assertThat(deletedTask.get("deleted").asBoolean()).isTrue();

        // 10. resources/list & resources/read (pomodoro408://subjects)
        var resListResp = mcpPost(
                sessionId,
                Map.of("jsonrpc", "2.0", "id", rpcId.getAndIncrement(), "method", "resources/list", "params", Map.of()));
        assertThat(resListResp.statusCode()).isEqualTo(200);
        JsonNode resources = parseRpcResponse(resListResp).at("/result/resources");
        assertThat(resources).hasSize(1);
        assertThat(resources.get(0).get("uri").asText()).isEqualTo("pomodoro408://subjects");

        var resReadResp = mcpPost(
                sessionId,
                Map.of(
                        "jsonrpc", "2.0",
                        "id", rpcId.getAndIncrement(),
                        "method", "resources/read",
                        "params", Map.of("uri", "pomodoro408://subjects")));
        assertThat(resReadResp.statusCode()).isEqualTo(200);
        String subjectsJson = parseRpcResponse(resReadResp).at("/result/contents/0/text").asText();
        JsonNode subjectsPayload = objectMapper.readTree(subjectsJson);
        assertThat(subjectsPayload.get("subjects")).hasSize(5);
    }
}
