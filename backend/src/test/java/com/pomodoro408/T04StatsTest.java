package com.pomodoro408;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.within;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.domain.UtcTime;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.file.Path;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.web.server.LocalServerPort;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;

@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
@ActiveProfiles("test")
class T04StatsTest {

    @TempDir
    static Path tempDir;

    @DynamicPropertySource
    static void registerProps(DynamicPropertyRegistry registry) {
        registry.add("spring.datasource.url", () -> "jdbc:sqlite:" + tempDir.resolve("t04.db"));
    }

    @LocalServerPort
    private int port;

    @Autowired
    private ObjectMapper objectMapper;

    @Autowired
    private JdbcClient jdbcClient;

    private final HttpClient httpClient = HttpClient.newHttpClient();

    @BeforeEach
    void cleanDb() {
        jdbcClient.sql("DELETE FROM study_sessions").update();
        jdbcClient.sql("DELETE FROM study_tasks").update();
    }

    private HttpResponse<String> send(String method, String path, String body) throws Exception {
        HttpRequest.Builder builder = HttpRequest.newBuilder()
                .uri(URI.create("http://localhost:" + port + path))
                .header("Authorization", "Bearer test-secret-token");
        if (body != null) {
            builder.header("Content-Type", "application/json")
                    .method(method, HttpRequest.BodyPublishers.ofString(body));
        } else {
            builder.method(method, HttpRequest.BodyPublishers.noBody());
        }
        return httpClient.send(builder.build(), HttpResponse.BodyHandlers.ofString());
    }

    @Test
    void summaryHandlesMidnightAttributionCoreShareManualDenominatorAndZeroInterruptRate() throws Exception {
        var zeroResp = send("GET", "/api/v1/stats/summary?fromDate=2025-01-01&toDate=2025-01-01", null);
        assertThat(zeroResp.statusCode()).isEqualTo(200);
        JsonNode zeroNode = objectMapper.readTree(zeroResp.body());
        assertThat(zeroNode.get("interruptRate").asDouble()).isEqualTo(0.0);
        assertThat(zeroNode.get("totalActualSeconds").asLong()).isEqualTo(0L);

        var badTz = send("GET", "/api/v1/stats/summary?fromDate=2025-01-01&toDate=2025-01-01&timezone=Mars/Olympus", null);
        assertThat(badTz.statusCode()).isEqualTo(400);
        assertThat(objectMapper.readTree(badTz.body()).at("/error/code").asText()).isEqualTo("INVALID_TIMEZONE");

        var offsetTzSummary = send("GET", "/api/v1/stats/summary?fromDate=2025-01-01&toDate=2025-01-01&timezone=%2B08%3A00", null);
        assertThat(offsetTzSummary.statusCode()).isEqualTo(400);
        assertThat(objectMapper.readTree(offsetTzSummary.body()).at("/error/code").asText()).isEqualTo("INVALID_TIMEZONE");

        // 2026-11-29 23:50:00+08:00 == 2026-11-29T15:50:00.000Z (crosses midnight in Asia/Shanghai -> belongs to 2026-11-29)
        assertThat(send("POST", "/api/v1/sessions", """
                {"subject":"DS","mode":"POMODORO","status":"COMPLETED","plannedMinutes":25,"actualSeconds":1500,
                 "startedAt":"2026-11-29T15:50:00.000Z","endedAt":"2026-11-29T16:15:00.000Z"}
                """).statusCode()).isEqualTo(201);

        // CO INTERRUPTED on 2026-11-30 (500s)
        assertThat(send("POST", "/api/v1/sessions", """
                {"subject":"CO","mode":"POMODORO","status":"INTERRUPTED","plannedMinutes":25,"actualSeconds":500,
                 "startedAt":"2026-11-30T02:00:00.000Z","endedAt":"2026-11-30T02:08:20.000Z","interruptReason":"break"}
                """).statusCode()).isEqualTo(201);

        // OS MANUAL on 2026-11-30 (1000s) - must NOT count in interruptRate denominator
        assertThat(send("POST", "/api/v1/sessions", """
                {"subject":"OS","mode":"POMODORO","status":"MANUAL","plannedMinutes":0,"actualSeconds":1000,
                 "startedAt":"2026-11-30T03:00:00.000Z","endedAt":"2026-11-30T03:16:40.000Z","source":"MCP"}
                """).statusCode()).isEqualTo(201);

        // GENERAL COMPLETED on 2026-11-30 (2000s) - excluded from 408 core subject share denominator
        assertThat(send("POST", "/api/v1/sessions", """
                {"subject":"GENERAL","mode":"STOPWATCH","status":"COMPLETED","plannedMinutes":0,"actualSeconds":2000,
                 "startedAt":"2026-11-30T04:00:00.000Z","endedAt":"2026-11-30T04:33:20.000Z"}
                """).statusCode()).isEqualTo(201);

        var sumResp = send(
                "GET",
                "/api/v1/stats/summary?fromDate=2026-11-29&toDate=2026-11-30&timezone=Asia/Shanghai",
                null);
        assertThat(sumResp.statusCode()).isEqualTo(200);
        JsonNode sum = objectMapper.readTree(sumResp.body());

        assertThat(sum.get("totalActualSeconds").asLong()).isEqualTo(5000L);
        assertThat(sum.get("completedPomodoros").asLong()).isEqualTo(3L);
        assertThat(sum.get("interruptedCount").asLong()).isEqualTo(1L);
        // COMPLETED=2 (DS + GENERAL), INTERRUPTED=1 (CO), MANUAL=1 (excluded) => 1 / (2 + 1) = 1/3
        assertThat(sum.get("interruptRate").asDouble()).isCloseTo(1.0 / 3.0, within(1e-6));
        assertThat(sum.get("generalActualSeconds").asLong()).isEqualTo(2000L);

        // Core total = DS(1500) + CO(500) + OS(1000) + CN(0) = 3000
        JsonNode core = sum.get("coreSubjects");
        assertThat(core).hasSize(4);
        assertThat(core.get(0).get("subject").asText()).isEqualTo("DS");
        assertThat(core.get(0).get("shareOfCore").asDouble()).isCloseTo(0.5, within(1e-6));
        assertThat(core.get(1).get("subject").asText()).isEqualTo("CO");
        assertThat(core.get(1).get("shareOfCore").asDouble()).isCloseTo(500.0 / 3000.0, within(1e-6));
        assertThat(core.get(2).get("subject").asText()).isEqualTo("OS");
        assertThat(core.get(2).get("shareOfCore").asDouble()).isCloseTo(1000.0 / 3000.0, within(1e-6));
        assertThat(core.get(3).get("subject").asText()).isEqualTo("CN");
        assertThat(core.get(3).get("shareOfCore").asDouble()).isEqualTo(0.0);

        // Cross-midnight DS session (1500s) attributed to 2026-11-29 in Asia/Shanghai
        JsonNode daily = sum.get("daily");
        assertThat(daily).hasSize(2);
        assertThat(daily.get(0).get("date").asText()).isEqualTo("2026-11-29");
        assertThat(daily.get(0).get("actualSeconds").asLong()).isEqualTo(1500L);
        assertThat(daily.get(1).get("date").asText()).isEqualTo("2026-11-30");
        assertThat(daily.get(1).get("actualSeconds").asLong()).isEqualTo(3500L);
    }

    @Test
    void weaknessReportComputesSubjectMetricsOverdueTasksAndWeakestSubject() throws Exception {
        ZoneId shanghai = ZoneId.of("Asia/Shanghai");
        LocalDate today = LocalDate.now(shanghai);
        String yesterday = today.minusDays(1).toString();
        String tomorrow = today.plusDays(1).toString();
        Instant now = Instant.now();
        String started = UtcTime.format(now.minusSeconds(1800));
        String ended = UtcTime.format(now.minusSeconds(300));

        assertThat(send("POST", "/api/v1/sessions", """
                {"subject":"DS","mode":"POMODORO","status":"COMPLETED","plannedMinutes":25,"actualSeconds":1500,
                 "startedAt":"%s","endedAt":"%s"}
                """.formatted(started, ended)).statusCode()).isEqualTo(201);
        assertThat(send("POST", "/api/v1/sessions", """
                {"subject":"CO","mode":"POMODORO","status":"COMPLETED","plannedMinutes":25,"actualSeconds":1200,
                 "startedAt":"%s","endedAt":"%s"}
                """.formatted(started, ended)).statusCode()).isEqualTo(201);
        assertThat(send("POST", "/api/v1/sessions", """
                {"subject":"OS","mode":"POMODORO","status":"COMPLETED","plannedMinutes":25,"actualSeconds":900,
                 "startedAt":"%s","endedAt":"%s"}
                """.formatted(started, ended)).statusCode()).isEqualTo(201);

        assertThat(send("POST", "/api/v1/tasks", """
                {"title":"CN Overdue","subject":"CN","dueDate":"%s","status":"TODO","estimatedPomodoros":2}
                """.formatted(yesterday)).statusCode()).isEqualTo(201);
        assertThat(send("POST", "/api/v1/tasks", """
                {"title":"CN Future","subject":"CN","dueDate":"%s","status":"IN_PROGRESS","estimatedPomodoros":2}
                """.formatted(tomorrow)).statusCode()).isEqualTo(201);
        assertThat(send("POST", "/api/v1/tasks", """
                {"title":"CN Done Overdue","subject":"CN","dueDate":"%s","status":"DONE","estimatedPomodoros":1}
                """.formatted(yesterday)).statusCode()).isEqualTo(201);

        var badDays = send("GET", "/api/v1/stats/weakness?days=0", null);
        assertThat(badDays.statusCode()).isEqualTo(400);

        var offsetTzWeakness = send("GET", "/api/v1/stats/weakness?days=14&timezone=%2B08%3A00", null);
        assertThat(offsetTzWeakness.statusCode()).isEqualTo(400);
        assertThat(objectMapper.readTree(offsetTzWeakness.body()).at("/error/code").asText())
                .isEqualTo("INVALID_TIMEZONE");

        var resp = send("GET", "/api/v1/stats/weakness?days=14&timezone=Asia/Shanghai", null);
        assertThat(resp.statusCode()).isEqualTo(200);
        JsonNode report = objectMapper.readTree(resp.body());
        assertThat(report.get("weakestSubject").asText()).isEqualTo("CN");
        JsonNode cn = report.get("subjects").get(3);
        assertThat(cn.get("subject").asText()).isEqualTo("CN");
        assertThat(cn.get("unfinishedTaskCount").asLong()).isEqualTo(2L);
        assertThat(cn.get("overdueTaskCount").asLong()).isEqualTo(1L);
    }
}
