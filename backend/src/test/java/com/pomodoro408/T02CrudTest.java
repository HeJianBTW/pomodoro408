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
class T02CrudTest {

    @TempDir
    static Path tempDir;

    @DynamicPropertySource
    static void registerProps(DynamicPropertyRegistry registry) {
        registry.add("spring.datasource.url", () -> "jdbc:sqlite:" + tempDir.resolve("t02.db"));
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

    @Test
    void taskCrudSortingPatchNullSemanticsAndSoftDelete() throws Exception {
        var tNoDue = send("POST", "/api/v1/tasks", """
                {"title":"DS Graph","subject":"DS","topicTag":"DFS","estimatedPomodoros":4,"note":"first"}
                """);
        assertThat(tNoDue.statusCode()).isEqualTo(201);
        String idNoDue = objectMapper.readTree(tNoDue.body()).get("id").asText();

        var tLate = send("POST", "/api/v1/tasks", """
                {"title":"OS Paging","subject":"OS","dueDate":"2026-12-10","estimatedPomodoros":3}
                """);
        assertThat(tLate.statusCode()).isEqualTo(201);
        String idLate = objectMapper.readTree(tLate.body()).get("id").asText();

        var tEarly = send("POST", "/api/v1/tasks", """
                {"title":"CO Pipeline","subject":"CO","dueDate":"2026-12-05","estimatedPomodoros":2}
                """);
        assertThat(tEarly.statusCode()).isEqualTo(201);
        String idEarly = objectMapper.readTree(tEarly.body()).get("id").asText();

        var listResp = send("GET", "/api/v1/tasks", null);
        assertThat(listResp.statusCode()).isEqualTo(200);
        JsonNode items = objectMapper.readTree(listResp.body()).get("items");
        List<String> ids = new ArrayList<>();
        items.forEach(n -> ids.add(n.get("id").asText()));
        assertThat(ids).containsSubsequence(idEarly, idLate, idNoDue);

        var patched = send("PATCH", "/api/v1/tasks/" + idNoDue, """
                {"topicTag":null,"note":null,"status":"IN_PROGRESS"}
                """);
        assertThat(patched.statusCode()).isEqualTo(200);
        JsonNode patchedNode = objectMapper.readTree(patched.body());
        assertThat(patchedNode.get("title").asText()).isEqualTo("DS Graph");
        assertThat(patchedNode.get("topicTag").isNull()).isTrue();
        assertThat(patchedNode.get("note").isNull()).isTrue();
        assertThat(patchedNode.get("status").asText()).isEqualTo("IN_PROGRESS");

        var invalidNullTitle = send("PATCH", "/api/v1/tasks/" + idNoDue, "{\"title\":null}");
        assertThat(invalidNullTitle.statusCode()).isEqualTo(400);

        var del = send("DELETE", "/api/v1/tasks/" + idNoDue, null);
        assertThat(del.statusCode()).isEqualTo(204);

        var patchDeleted = send("PATCH", "/api/v1/tasks/" + idNoDue, "{\"status\":\"DONE\"}");
        assertThat(patchDeleted.statusCode()).isEqualTo(404);
    }

    @Test
    void sessionStablePaginationPatchAndDerivedTaskPomodoroCount() throws Exception {
        var taskResp = send("POST", "/api/v1/tasks", """
                {"title":"CN TCP","subject":"CN","estimatedPomodoros":5}
                """);
        assertThat(taskResp.statusCode()).isEqualTo(201);
        String taskId = objectMapper.readTree(taskResp.body()).get("id").asText();

        String sameStart = "2026-11-30T08:00:00.000Z";
        String sameEnd = "2026-11-30T08:25:00.000Z";

        String s1 = "00000000-0000-4000-8000-000000000001";
        String s2 = "00000000-0000-4000-8000-000000000002";
        String s3 = "00000000-0000-4000-8000-000000000003";
        String s4 = "00000000-0000-4000-8000-000000000004";

        assertThat(send("POST", "/api/v1/sessions", """
                {"id":"%s","subject":"CN","taskId":"%s","mode":"POMODORO","status":"COMPLETED",
                 "plannedMinutes":25,"actualSeconds":1500,"startedAt":"%s","endedAt":"%s","topicTag":"TCP","note":"ok"}
                """.formatted(s1, taskId, sameStart, sameEnd)).statusCode()).isEqualTo(201);

        assertThat(send("POST", "/api/v1/sessions", """
                {"id":"%s","subject":"CN","taskId":"%s","mode":"STOPWATCH","status":"COMPLETED",
                 "plannedMinutes":0,"actualSeconds":1200,"startedAt":"%s","endedAt":"%s"}
                """.formatted(s2, taskId, sameStart, sameEnd)).statusCode()).isEqualTo(201);

        assertThat(send("POST", "/api/v1/sessions", """
                {"id":"%s","subject":"CN","taskId":"%s","mode":"POMODORO","status":"MANUAL",
                 "plannedMinutes":0,"actualSeconds":1500,"startedAt":"%s","endedAt":"%s","source":"MCP"}
                """.formatted(s3, taskId, sameStart, sameEnd)).statusCode()).isEqualTo(201);

        assertThat(send("POST", "/api/v1/sessions", """
                {"id":"%s","subject":"CN","taskId":"%s","mode":"POMODORO","status":"INTERRUPTED",
                 "plannedMinutes":25,"actualSeconds":300,"startedAt":"%s","endedAt":"%s","interruptReason":"phone"}
                """.formatted(s4, taskId, sameStart, sameEnd)).statusCode()).isEqualTo(201);

        var badManual = send("POST", "/api/v1/sessions", """
                {"subject":"CN","mode":"POMODORO","status":"MANUAL","plannedMinutes":25,
                 "actualSeconds":1500,"startedAt":"%s","endedAt":"%s"}
                """.formatted(sameStart, sameEnd));
        assertThat(badManual.statusCode()).isEqualTo(400);

        var page1 = send("GET", "/api/v1/sessions?subject=CN&limit=2&offset=0", null);
        var page2 = send("GET", "/api/v1/sessions?subject=CN&limit=2&offset=2", null);
        assertThat(page1.statusCode()).isEqualTo(200);
        assertThat(page2.statusCode()).isEqualTo(200);
        JsonNode p1 = objectMapper.readTree(page1.body());
        JsonNode p2 = objectMapper.readTree(page2.body());
        assertThat(p1.get("total").asLong()).isEqualTo(4L);
        assertThat(p1.get("items").get(0).get("id").asText()).isEqualTo(s1);
        assertThat(p1.get("items").get(1).get("id").asText()).isEqualTo(s2);
        assertThat(p2.get("items").get(0).get("id").asText()).isEqualTo(s3);
        assertThat(p2.get("items").get(1).get("id").asText()).isEqualTo(s4);

        var tasksAfterCreate = objectMapper.readTree(send("GET", "/api/v1/tasks?subject=CN", null).body());
        JsonNode cnTask = findById(tasksAfterCreate.get("items"), taskId);
        assertThat(cnTask.get("completedPomodoros").asInt()).isEqualTo(3);

        var patchedS1 = send("PATCH", "/api/v1/sessions/" + s1, """
                {"topicTag":null,"note":null,"status":"INTERRUPTED"}
                """);
        assertThat(patchedS1.statusCode()).isEqualTo(200);
        JsonNode s1Node = objectMapper.readTree(patchedS1.body());
        assertThat(s1Node.get("topicTag").isNull()).isTrue();
        assertThat(s1Node.get("note").isNull()).isTrue();
        assertThat(s1Node.get("taskId").asText()).isEqualTo(taskId);

        JsonNode cnTaskAfterInterrupt = findById(
                objectMapper.readTree(send("GET", "/api/v1/tasks?subject=CN", null).body()).get("items"), taskId);
        assertThat(cnTaskAfterInterrupt.get("completedPomodoros").asInt()).isEqualTo(2);

        assertThat(send("DELETE", "/api/v1/sessions/" + s2, null).statusCode()).isEqualTo(204);
        JsonNode cnTaskAfterDelete = findById(
                objectMapper.readTree(send("GET", "/api/v1/tasks?subject=CN", null).body()).get("items"), taskId);
        assertThat(cnTaskAfterDelete.get("completedPomodoros").asInt()).isEqualTo(1);

        var clampResp = send("PATCH", "/api/v1/tasks/" + taskId, "{\"manualPomodoroAdjustment\":-10}");
        assertThat(clampResp.statusCode()).isEqualTo(200);
        assertThat(objectMapper.readTree(clampResp.body()).get("completedPomodoros").asInt()).isEqualTo(0);

        assertThat(send("DELETE", "/api/v1/sessions/" + UUID.randomUUID(), null).statusCode()).isEqualTo(404);
    }

    @Test
    void edgeCaseValidationForFloatsUuidOverflowDatesAndUnicode() throws Exception {
        String zeroPaddedId = "00000001-0001-0001-0001-000000000001";
        var created = send("POST", "/api/v1/tasks", """
                {"id":"%s","title":"%s","subject":"DS","estimatedPomodoros":1}
                """.formatted(zeroPaddedId, "\uD842\uDFB7".repeat(61)));
        assertThat(created.statusCode()).isEqualTo(201);
        long seqBefore = objectMapper.readTree(created.body()).get("syncSeq").asLong();

        var floatPatch = send("PATCH", "/api/v1/tasks/" + zeroPaddedId, "{\"estimatedPomodoros\":-0.5}");
        assertThat(floatPatch.statusCode()).isEqualTo(400);

        var malformedUuidDelete = send("DELETE", "/api/v1/tasks/1-1-1-1-1", null);
        assertThat(malformedUuidDelete.statusCode()).isEqualTo(400);

        var badYearTask = send("POST", "/api/v1/tasks", """
                {"title":"Bad Date","subject":"DS","dueDate":"+10000-01-01"}
                """);
        assertThat(badYearTask.statusCode()).isEqualTo(400);

        var sessionResp = send("POST", "/api/v1/sessions", """
                {"subject":"DS","taskId":"%s","mode":"POMODORO","status":"COMPLETED",
                 "plannedMinutes":25,"actualSeconds":1500,
                 "startedAt":"2026-11-30T10:00:00.000Z","endedAt":"2026-11-30T10:25:00.000Z"}
                """.formatted(zeroPaddedId));
        assertThat(sessionResp.statusCode()).isEqualTo(201);
        assertThat(objectMapper.readTree(sessionResp.body()).get("syncSeq").asLong()).isEqualTo(seqBefore + 1);

        var maxAdjResp = send("PATCH", "/api/v1/tasks/" + zeroPaddedId, """
                {"manualPomodoroAdjustment":2147483647}
                """);
        assertThat(maxAdjResp.statusCode()).isEqualTo(200);
        assertThat(objectMapper.readTree(maxAdjResp.body()).get("completedPomodoros").asLong())
                .isEqualTo(2147483648L);

        var maxDateQuery = send("GET", "/api/v1/sessions?toDate=9999-12-31&timezone=UTC", null);
        assertThat(maxDateQuery.statusCode()).isEqualTo(200);
    }

    private JsonNode findById(JsonNode items, String id) {
        for (JsonNode item : items) {
            if (id.equals(item.get("id").asText())) {
                return item;
            }
        }
        throw new AssertionError("Missing id " + id);
    }
}
