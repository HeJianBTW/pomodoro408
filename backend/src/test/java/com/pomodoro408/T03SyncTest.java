package com.pomodoro408;

import static org.assertj.core.api.Assertions.assertThat;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.domain.UtcTime;
import com.pomodoro408.service.SyncService;
import com.pomodoro408.service.SyncService.SyncRequest;
import com.pomodoro408.service.SyncService.SyncResponse;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.file.Path;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.WebApplicationType;
import org.springframework.boot.builder.SpringApplicationBuilder;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.web.server.LocalServerPort;
import org.springframework.context.ConfigurableApplicationContext;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;

@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
@ActiveProfiles("test")
class T03SyncTest {

    @TempDir
    static Path tempDir;

    @DynamicPropertySource
    static void registerProps(DynamicPropertyRegistry registry) {
        registry.add("spring.datasource.url", () -> "jdbc:sqlite:" + tempDir.resolve("t03.db"));
    }

    @LocalServerPort
    private int port;

    @Autowired
    private ObjectMapper objectMapper;

    @Autowired
    private com.pomodoro408.service.StudySessionService studySessionService;

    private final HttpClient httpClient = HttpClient.newHttpClient();

    private HttpResponse<String> postSync(String jsonBody) throws Exception {
        HttpRequest req = HttpRequest.newBuilder()
                .uri(URI.create("http://localhost:" + port + "/api/v1/sync"))
                .header("Authorization", "Bearer test-secret-token")
                .header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(jsonBody))
                .build();
        return httpClient.send(req, HttpResponse.BodyHandlers.ofString());
    }

    private HttpResponse<String> get(String path) throws Exception {
        HttpRequest req = HttpRequest.newBuilder()
                .uri(URI.create("http://localhost:" + port + path))
                .header("Authorization", "Bearer test-secret-token")
                .GET()
                .build();
        return httpClient.send(req, HttpResponse.BodyHandlers.ofString());
    }

    @Test
    void sameMillisecondWritesEmptyPullClockSkewTombstoneAndLwwConflict() throws Exception {
        var emptyPull = postSync("{\"lastSyncSeq\":0,\"tasks\":[],\"sessions\":[]}");
        assertThat(emptyPull.statusCode()).isEqualTo(200);
        long baseSeq = objectMapper.readTree(emptyPull.body()).get("latestSyncSeq").asLong();

        Instant now = Instant.now().truncatedTo(ChronoUnit.MILLIS);
        String ts = UtcTime.format(now);
        String t1 = UUID.randomUUID().toString();
        String t2 = UUID.randomUUID().toString();

        var batch1 = postSync("""
                {
                  "lastSyncSeq": %d,
                  "tasks": [
                    {"id":"%s","title":"DS Tree","subject":"DS","status":"TODO","estimatedPomodoros":2,"manualPomodoroAdjustment":0,"createdAt":"%s","updatedAt":"%s"},
                    {"id":"%s","title":"OS Lock","subject":"OS","status":"TODO","estimatedPomodoros":3,"manualPomodoroAdjustment":0,"createdAt":"%s","updatedAt":"%s"}
                  ],
                  "sessions": []
                }
                """.formatted(baseSeq, t1, ts, ts, t2, ts, ts));
        assertThat(batch1.statusCode()).isEqualTo(200);
        JsonNode b1 = objectMapper.readTree(batch1.body());
        long seqAfterB1 = b1.get("latestSyncSeq").asLong();
        assertThat(seqAfterB1).isEqualTo(baseSeq + 2);
        assertThat(b1.get("tasks")).hasSize(2);
        assertThat(b1.get("tasks").get(0).get("syncSeq").asLong())
                .isLessThan(b1.get("tasks").get(1).get("syncSeq").asLong());

        String futureTs = UtcTime.format(now.plusSeconds(360));
        var skewResp = postSync("""
                {
                  "lastSyncSeq": %d,
                  "tasks": [
                    {"id":"%s","title":"Future","subject":"DS","status":"TODO","estimatedPomodoros":1,"manualPomodoroAdjustment":0,"createdAt":"%s","updatedAt":"%s"}
                  ],
                  "sessions": []
                }
                """.formatted(seqAfterB1, UUID.randomUUID(), ts, futureTs));
        assertThat(skewResp.statusCode()).isEqualTo(400);
        assertThat(objectMapper.readTree(skewResp.body()).at("/error/code").asText())
                .isEqualTo("CLOCK_SKEW_TOO_LARGE");

        String missingTaskId = UUID.randomUUID().toString();
        String badSessionId = UUID.randomUUID().toString();
        var itemErrResp = postSync("""
                {
                  "lastSyncSeq": %d,
                  "tasks": [],
                  "sessions": [
                    {"id":"%s","subject":"DS","taskId":"%s","mode":"POMODORO","status":"COMPLETED",
                     "plannedMinutes":25,"actualSeconds":1500,"startedAt":"%s","endedAt":"%s",
                     "source":"IOS","createdAt":"%s","updatedAt":"%s"}
                  ]
                }
                """.formatted(seqAfterB1, badSessionId, missingTaskId, ts, ts, ts, ts));
        assertThat(itemErrResp.statusCode()).isEqualTo(400);
        JsonNode itemErr = objectMapper.readTree(itemErrResp.body()).get("error");
        assertThat(itemErr.get("code").asText()).isEqualTo("SYNC_ITEM_ERROR");
        assertThat(itemErr.get("details").get("entityType").asText()).isEqualTo("session");
        assertThat(itemErr.get("details").get("id").asText()).isEqualTo(badSessionId);

        String olderTs = UtcTime.format(now.minusSeconds(10));
        var lwwLoss = postSync("""
                {
                  "lastSyncSeq": %d,
                  "tasks": [
                    {"id":"%s","title":"Stale Title","subject":"DS","status":"DONE","estimatedPomodoros":2,"manualPomodoroAdjustment":0,"createdAt":"%s","updatedAt":"%s"}
                  ],
                  "sessions": []
                }
                """.formatted(seqAfterB1, t1, ts, olderTs));
        assertThat(lwwLoss.statusCode()).isEqualTo(200);
        JsonNode lossNode = objectMapper.readTree(lwwLoss.body());
        assertThat(lossNode.get("latestSyncSeq").asLong()).isEqualTo(seqAfterB1);
        assertThat(lossNode.get("acceptedTaskIds")).isEmpty();
        assertThat(lossNode.get("tasks")).hasSize(1);
        assertThat(lossNode.get("tasks").get(0).get("title").asText()).isEqualTo("DS Tree");

        String delTs = UtcTime.format(now.plusSeconds(1));
        var delResp = postSync("""
                {
                  "lastSyncSeq": %d,
                  "tasks": [
                    {"id":"%s","title":"DS Tree","subject":"DS","status":"TODO","estimatedPomodoros":2,"manualPomodoroAdjustment":0,"createdAt":"%s","updatedAt":"%s","deletedAt":"%s"}
                  ],
                  "sessions": []
                }
                """.formatted(seqAfterB1, t1, ts, delTs, delTs));
        assertThat(delResp.statusCode()).isEqualTo(200);
        long seqAfterDel = objectMapper.readTree(delResp.body()).get("latestSyncSeq").asLong();

        String resurrectTs = UtcTime.format(now.plusSeconds(2));
        var resurrectResp = postSync("""
                {
                  "lastSyncSeq": %d,
                  "tasks": [
                    {"id":"%s","title":"Resurrected","subject":"DS","status":"TODO","estimatedPomodoros":2,"manualPomodoroAdjustment":0,"createdAt":"%s","updatedAt":"%s","deletedAt":null}
                  ],
                  "sessions": []
                }
                """.formatted(seqAfterDel, t1, ts, resurrectTs));
        assertThat(resurrectResp.statusCode()).isEqualTo(200);
        JsonNode resNode = objectMapper.readTree(resurrectResp.body());
        assertThat(resNode.get("latestSyncSeq").asLong()).isEqualTo(seqAfterDel);
        assertThat(resNode.get("acceptedTaskIds")).isEmpty();
        assertThat(resNode.get("tasks")).hasSize(1);
        assertThat(resNode.get("tasks").get(0).get("deletedAt").asText()).isEqualTo(delTs);
    }

    @Test
    void twoOfflineClientsSameTaskCountsToTwoIdempotentRetransmitAndSoftDeleteToOne() throws Exception {
        Instant now = Instant.now().truncatedTo(ChronoUnit.MILLIS);
        String ts = UtcTime.format(now);
        String endTs = UtcTime.format(now.plusSeconds(1500));
        String taskId = UUID.randomUUID().toString();
        String s1 = UUID.randomUUID().toString();
        String s2 = UUID.randomUUID().toString();

        String clientAPayload = """
                {
                  "lastSyncSeq": 0,
                  "tasks": [
                    {"id":"%s","title":"408 Cache","subject":"CO","status":"IN_PROGRESS","estimatedPomodoros":4,"manualPomodoroAdjustment":0,"createdAt":"%s","updatedAt":"%s"}
                  ],
                  "sessions": [
                    {"id":"%s","subject":"CO","taskId":"%s","mode":"POMODORO","status":"COMPLETED",
                     "plannedMinutes":25,"actualSeconds":1500,"startedAt":"%s","endedAt":"%s",
                     "source":"IOS","createdAt":"%s","updatedAt":"%s"}
                  ]
                }
                """.formatted(taskId, ts, ts, s1, taskId, ts, endTs, ts, ts);
        var respA = postSync(clientAPayload);
        assertThat(respA.statusCode()).isEqualTo(200);

        String clientBPayload = """
                {
                  "lastSyncSeq": 0,
                  "tasks": [],
                  "sessions": [
                    {"id":"%s","subject":"CO","taskId":"%s","mode":"STOPWATCH","status":"COMPLETED",
                     "plannedMinutes":0,"actualSeconds":1800,"startedAt":"%s","endedAt":"%s",
                     "source":"IOS","createdAt":"%s","updatedAt":"%s"}
                  ]
                }
                """.formatted(s2, taskId, ts, endTs, ts, ts);
        var respB = postSync(clientBPayload);
        assertThat(respB.statusCode()).isEqualTo(200);
        long seqAfterB = objectMapper.readTree(respB.body()).get("latestSyncSeq").asLong();

        assertThat(findTaskCompletedPomodoros(taskId)).isEqualTo(2L);

        var retransmitB = postSync(clientBPayload);
        assertThat(retransmitB.statusCode()).isEqualTo(200);
        JsonNode retryNode = objectMapper.readTree(retransmitB.body());
        assertThat(retryNode.get("latestSyncSeq").asLong()).isEqualTo(seqAfterB);
        assertThat(retryNode.get("acceptedSessionIds").get(0).asText()).isEqualTo(s2);
        assertThat(findTaskCompletedPomodoros(taskId)).isEqualTo(2L);

        String delTs = UtcTime.format(now.plusSeconds(10));
        var softDeleteS1 = postSync("""
                {
                  "lastSyncSeq": %d,
                  "tasks": [],
                  "sessions": [
                    {"id":"%s","subject":"CO","taskId":"%s","mode":"POMODORO","status":"COMPLETED",
                     "plannedMinutes":25,"actualSeconds":1500,"startedAt":"%s","endedAt":"%s",
                     "source":"IOS","createdAt":"%s","updatedAt":"%s","deletedAt":"%s"}
                  ]
                }
                """.formatted(seqAfterB, s1, taskId, ts, endTs, ts, delTs, delTs));
        assertThat(softDeleteS1.statusCode()).isEqualTo(200);
        assertThat(findTaskCompletedPomodoros(taskId)).isEqualTo(1L);
    }

    @Test
    void reviewMergePreservesOfflineNoteServerHtmlV2UndoCountAndIdempotentRetry() throws Exception {
        Instant base = Instant.now().truncatedTo(ChronoUnit.MILLIS).minusSeconds(60);
        String t1 = UtcTime.format(base);
        String tEnd = UtcTime.format(base.plusSeconds(1500));
        String t2 = UtcTime.format(base.plusSeconds(10));
        String t3 = UtcTime.format(base.plusSeconds(20));
        String t4 = UtcTime.format(base.plusSeconds(30));
        String sid = UUID.randomUUID().toString();

        // 1. Client creates session at T1
        var createResp = postSync("""
                {
                  "lastSyncSeq": 0,
                  "tasks": [],
                  "sessions": [
                    {"id":"%s","subject":"OS","mode":"POMODORO","status":"COMPLETED",
                     "plannedMinutes":25,"actualSeconds":1500,"startedAt":"%s","endedAt":"%s",
                     "note":"v1 note","source":"IOS","createdAt":"%s","updatedAt":"%s"}
                  ]
                }
                """.formatted(sid, t1, tEnd, t1, t1));
        assertThat(createResp.statusCode()).isEqualTo(200);
        long seqAfterCreate = objectMapper.readTree(createResp.body()).get("latestSyncSeq").asLong();

        // 2. Server attaches review HTML v2 (must NOT bump updatedAt)
        studySessionService.saveReviewHtml(sid, "<html><body><h1>v2 card</h1></body></html>", null);

        // 3. Offline client edited note at T2 (without knowing reviewHtml) -> note MUST win AND server HTML v2 preserved
        var noteEditResp = postSync("""
                {
                  "lastSyncSeq": %d,
                  "tasks": [],
                  "sessions": [
                    {"id":"%s","subject":"OS","mode":"POMODORO","status":"COMPLETED",
                     "plannedMinutes":25,"actualSeconds":1500,"startedAt":"%s","endedAt":"%s",
                     "note":"offline edited note","source":"IOS","createdAt":"%s","updatedAt":"%s",
                     "reviewHtml":null,"reviewStatus":null,"reviewCount":0,"lastReviewedAt":null}
                  ]
                }
                """.formatted(seqAfterCreate, sid, t1, tEnd, t1, t2));
        assertThat(noteEditResp.statusCode()).isEqualTo(200);
        JsonNode noteEditBody = objectMapper.readTree(noteEditResp.body());
        assertThat(noteEditBody.get("acceptedSessionIds").get(0).asText()).isEqualTo(sid);
        JsonNode mergedRow1 = noteEditBody.get("sessions").get(0);
        assertThat(mergedRow1.get("note").asText()).isEqualTo("offline edited note");
        assertThat(mergedRow1.get("reviewHtml").asText()).contains("v2 card");
        assertThat(mergedRow1.get("reviewStatus").asText()).isEqualTo("PENDING");
        long seqAfterNote = noteEditBody.get("latestSyncSeq").asLong();

        // 3b. Retrying identical payload (simulating lost response) MUST still be accepted idempotently
        var retryNoteResp = postSync("""
                {
                  "lastSyncSeq": %d,
                  "tasks": [],
                  "sessions": [
                    {"id":"%s","subject":"OS","mode":"POMODORO","status":"COMPLETED",
                     "plannedMinutes":25,"actualSeconds":1500,"startedAt":"%s","endedAt":"%s",
                     "note":"offline edited note","source":"IOS","createdAt":"%s","updatedAt":"%s",
                     "reviewHtml":null,"reviewStatus":null,"reviewCount":0,"lastReviewedAt":null}
                  ]
                }
                """.formatted(seqAfterNote, sid, t1, tEnd, t1, t2));
        assertThat(retryNoteResp.statusCode()).isEqualTo(200);
        JsonNode retryNoteBody = objectMapper.readTree(retryNoteResp.body());
        assertThat(retryNoteBody.get("acceptedSessionIds").get(0).asText()).isEqualTo(sid);
        assertThat(retryNoteBody.get("latestSyncSeq").asLong()).isEqualTo(seqAfterNote);

        // 4. Stale client marks REVIEWED while uploading stale v1 HTML -> server v2 HTML preserved, status REVIEWED count 1
        var markResp = postSync("""
                {
                  "lastSyncSeq": %d,
                  "tasks": [],
                  "sessions": [
                    {"id":"%s","syncSeq":%d,"subject":"OS","mode":"POMODORO","status":"COMPLETED",
                     "plannedMinutes":25,"actualSeconds":1500,"startedAt":"%s","endedAt":"%s",
                     "note":"offline edited note","source":"IOS","createdAt":"%s","updatedAt":"%s",
                     "reviewHtml":"<html><body><h1>stale v1</h1></body></html>",
                     "reviewStatus":"REVIEWED","reviewCount":1,"lastReviewedAt":"%s"}
                  ]
                }
                """.formatted(seqAfterNote, sid, seqAfterNote, t1, tEnd, t1, t3, t3));
        assertThat(markResp.statusCode()).isEqualTo(200);
        JsonNode markedRow = objectMapper.readTree(markResp.body()).get("sessions").get(0);
        assertThat(markedRow.get("reviewHtml").asText()).contains("v2 card");
        assertThat(markedRow.get("reviewStatus").asText()).isEqualTo("REVIEWED");
        assertThat(markedRow.get("reviewCount").asInt()).isEqualTo(1);
        long seqAfterMark = objectMapper.readTree(markResp.body()).get("latestSyncSeq").asLong();

        // 5. Client undoes REVIEWED -> PENDING with count=0, lastReviewedAt=null -> MUST NOT bounce back to 1
        var undoResp = postSync("""
                {
                  "lastSyncSeq": %d,
                  "tasks": [],
                  "sessions": [
                    {"id":"%s","syncSeq":%d,"subject":"OS","mode":"POMODORO","status":"COMPLETED",
                     "plannedMinutes":25,"actualSeconds":1500,"startedAt":"%s","endedAt":"%s",
                     "note":"offline edited note","source":"IOS","createdAt":"%s","updatedAt":"%s",
                     "reviewHtml":null,"reviewStatus":"PENDING","reviewCount":0,"lastReviewedAt":null}
                  ]
                }
                """.formatted(seqAfterMark, sid, seqAfterMark, t1, tEnd, t1, t4));
        assertThat(undoResp.statusCode()).isEqualTo(200);
        JsonNode undoneRow = objectMapper.readTree(undoResp.body()).get("sessions").get(0);
        assertThat(undoneRow.get("reviewStatus").asText()).isEqualTo("PENDING");
        assertThat(undoneRow.get("reviewCount").asInt()).isEqualTo(0);
        assertThat(undoneRow.get("lastReviewedAt").isNull()).isTrue();
        assertThat(undoneRow.get("reviewHtml").asText()).contains("v2 card");

        // 6. Oversized reviewHtml (>512KB) in sync returns SYNC_ITEM_ERROR
        String hugeHtml = "<html>" + "x".repeat(512 * 1024) + "</html>";
        var oversizedResp = postSync("""
                {
                  "lastSyncSeq": 0,
                  "tasks": [],
                  "sessions": [
                    {"id":"%s","subject":"OS","mode":"POMODORO","status":"COMPLETED",
                     "plannedMinutes":25,"actualSeconds":1500,"startedAt":"%s","endedAt":"%s",
                     "source":"IOS","createdAt":"%s","updatedAt":"%s","reviewHtml":"%s"}
                  ]
                }
                """.formatted(UUID.randomUUID(), t1, tEnd, t1, t1, hugeHtml));
        assertThat(oversizedResp.statusCode()).isEqualTo(400);
        assertThat(objectMapper.readTree(oversizedResp.body()).at("/error/code").asText())
                .isEqualTo("SYNC_ITEM_ERROR");
    }

    @Test
    void invalidEnumFloatAndNumericEnumReturnSyncItemErrorWithIdAndNoPartialWrites() throws Exception {
        var beforePull = objectMapper.readTree(
                postSync("{\"lastSyncSeq\":0,\"tasks\":[],\"sessions\":[]}").body());
        long seqBefore = beforePull.get("latestSyncSeq").asLong();

        String ts = UtcTime.format(Instant.now().truncatedTo(ChronoUnit.MILLIS));
        String validTaskId = UUID.randomUUID().toString();
        String badEnumId = UUID.randomUUID().toString();
        String badFloatId = UUID.randomUUID().toString();
        String numericEnumId = UUID.randomUUID().toString();

        var badEnumResp = postSync("""
                {
                  "lastSyncSeq": %d,
                  "tasks": [
                    {"id":"%s","title":"Valid Before","subject":"DS","status":"TODO","estimatedPomodoros":1,"manualPomodoroAdjustment":0,"createdAt":"%s","updatedAt":"%s"},
                    {"id":"%s","title":"Bad Subject","subject":"UNKNOWN","status":"TODO","estimatedPomodoros":1,"manualPomodoroAdjustment":0,"createdAt":"%s","updatedAt":"%s"}
                  ],
                  "sessions": []
                }
                """.formatted(seqBefore, validTaskId, ts, ts, badEnumId, ts, ts));
        assertThat(badEnumResp.statusCode()).isEqualTo(400);
        JsonNode err1 = objectMapper.readTree(badEnumResp.body()).get("error");
        assertThat(err1.get("code").asText()).isEqualTo("SYNC_ITEM_ERROR");
        assertThat(err1.get("details").get("entityType").asText()).isEqualTo("task");
        assertThat(err1.get("details").get("id").asText()).isEqualTo(badEnumId);

        var badFloatResp = postSync("""
                {
                  "lastSyncSeq": %d,
                  "tasks": [
                    {"id":"%s","title":"Bad Float","subject":"DS","status":"TODO","estimatedPomodoros":1.5,"manualPomodoroAdjustment":0,"createdAt":"%s","updatedAt":"%s"}
                  ],
                  "sessions": []
                }
                """.formatted(seqBefore, badFloatId, ts, ts));
        assertThat(badFloatResp.statusCode()).isEqualTo(400);
        JsonNode err2 = objectMapper.readTree(badFloatResp.body()).get("error");
        assertThat(err2.get("code").asText()).isEqualTo("SYNC_ITEM_ERROR");
        assertThat(err2.get("details").get("id").asText()).isEqualTo(badFloatId);

        var numEnumResp = postSync("""
                {
                  "lastSyncSeq": %d,
                  "tasks": [
                    {"id":"%s","title":"Valid Before 2","subject":"DS","status":"TODO","estimatedPomodoros":1,"manualPomodoroAdjustment":0,"createdAt":"%s","updatedAt":"%s"},
                    {"id":"%s","title":"Numeric Subject","subject":0,"status":"TODO","estimatedPomodoros":1,"manualPomodoroAdjustment":0,"createdAt":"%s","updatedAt":"%s"}
                  ],
                  "sessions": []
                }
                """.formatted(seqBefore, validTaskId, ts, ts, numericEnumId, ts, ts));
        assertThat(numEnumResp.statusCode()).isEqualTo(400);
        JsonNode err3 = objectMapper.readTree(numEnumResp.body()).get("error");
        assertThat(err3.get("code").asText()).isEqualTo("SYNC_ITEM_ERROR");
        assertThat(err3.get("details").get("entityType").asText()).isEqualTo("task");
        assertThat(err3.get("details").get("id").asText()).isEqualTo(numericEnumId);

        var overflowNegResp = postSync("""
                {
                  "lastSyncSeq": -18446744073709551616,
                  "tasks": [
                    {"id":"%s","title":"Should Not Write","subject":"DS","status":"TODO","estimatedPomodoros":1,"manualPomodoroAdjustment":0,"createdAt":"%s","updatedAt":"%s"}
                  ],
                  "sessions": []
                }
                """.formatted(validTaskId, ts, ts));
        assertThat(overflowNegResp.statusCode()).isEqualTo(400);
        assertThat(objectMapper.readTree(overflowNegResp.body()).at("/error/code").asText())
                .isEqualTo("VALIDATION_ERROR");

        var afterPull = objectMapper.readTree(
                postSync("{\"lastSyncSeq\":%d,\"tasks\":[],\"sessions\":[]}".formatted(seqBefore)).body());
        assertThat(afterPull.get("latestSyncSeq").asLong()).isEqualTo(seqBefore);
        assertThat(afterPull.get("tasks")).isEmpty();
    }

    @Test
    void restartPreservesSyncSequenceAndResumesIncrementalPull() {
        Path dbFile = tempDir.resolve("restart-sync.db");
        String jdbcUrl = "jdbc:sqlite:" + dbFile;
        Instant now = Instant.now().truncatedTo(ChronoUnit.MILLIS);
        String ts = UtcTime.format(now);
        String taskId1 = UUID.randomUUID().toString();
        String taskId2 = UUID.randomUUID().toString();
        long seqAfterFirstRun;

        try (ConfigurableApplicationContext ctx1 = new SpringApplicationBuilder(Pomodoro408Application.class)
                .web(WebApplicationType.NONE)
                .run(
                        "--spring.datasource.url=" + jdbcUrl,
                        "--spring.profiles.active=test",
                        "--app.api-token=test-secret-token")) {
            SyncService sync1 = ctx1.getBean(SyncService.class);
            SyncResponse r1 = sync1.sync(new SyncRequest(
                    0L,
                    List.of(new SyncService.SyncTaskItem(
                            taskId1, "Before Restart", com.pomodoro408.domain.Subject.DS, null,
                            com.pomodoro408.domain.TaskStatus.TODO, 2, 0, null, null, ts, ts, null)),
                    List.of()));
            seqAfterFirstRun = r1.latestSyncSeq();
            assertThat(seqAfterFirstRun).isEqualTo(1L);
        }

        try (ConfigurableApplicationContext ctx2 = new SpringApplicationBuilder(Pomodoro408Application.class)
                .web(WebApplicationType.NONE)
                .run(
                        "--spring.datasource.url=" + jdbcUrl,
                        "--spring.profiles.active=test",
                        "--app.api-token=test-secret-token")) {
            SyncService sync2 = ctx2.getBean(SyncService.class);
            SyncResponse r2 = sync2.sync(new SyncRequest(
                    seqAfterFirstRun,
                    List.of(new SyncService.SyncTaskItem(
                            taskId2, "After Restart", com.pomodoro408.domain.Subject.OS, null,
                            com.pomodoro408.domain.TaskStatus.TODO, 1, 0, null, null, ts, ts, null)),
                    List.of()));
            assertThat(r2.latestSyncSeq()).isEqualTo(2L);
            assertThat(r2.tasks()).hasSize(1);
            assertThat(r2.tasks().get(0).id()).isEqualTo(taskId2);
        }
    }

    private long findTaskCompletedPomodoros(String taskId) throws Exception {
        JsonNode items = objectMapper.readTree(get("/api/v1/tasks").body()).get("items");
        for (JsonNode item : items) {
            if (taskId.equals(item.get("id").asText())) {
                return item.get("completedPomodoros").asLong();
            }
        }
        throw new AssertionError("Task not found: " + taskId);
    }
}
