package com.pomodoro408;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.config.BearerTokenAuthFilter;
import com.pomodoro408.domain.PatchField;
import com.pomodoro408.domain.UtcTime;
import java.nio.file.Path;
import java.time.Instant;
import java.util.Map;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.WebApplicationType;
import org.springframework.boot.builder.SpringApplicationBuilder;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.web.client.TestRestTemplate;
import org.springframework.http.HttpEntity;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpMethod;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.mock.web.MockFilterChain;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.mock.web.MockHttpServletResponse;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;

@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
@ActiveProfiles("test")
class T01FoundationTest {

    @TempDir
    static Path tempDir;

    @DynamicPropertySource
    static void registerProps(DynamicPropertyRegistry registry) {
        registry.add("spring.datasource.url", () -> "jdbc:sqlite:" + tempDir.resolve("t01.db"));
    }

    @Autowired
    private TestRestTemplate restTemplate;

    @Autowired
    private JdbcClient jdbcClient;

    @Autowired
    private ObjectMapper objectMapper;

    @Autowired
    private BearerTokenAuthFilter authFilter;

    @Test
    void flywayMigrationAndSqlitePragmasApplied() {
        Long seq = jdbcClient.sql("SELECT current_seq FROM sync_sequence WHERE id = 1")
                .query(Long.class)
                .single();
        assertThat(seq).isEqualTo(0L);

        Integer fk = jdbcClient.sql("PRAGMA foreign_keys").query(Integer.class).single();
        assertThat(fk).isEqualTo(1);

        Integer busyTimeout = jdbcClient.sql("PRAGMA busy_timeout").query(Integer.class).single();
        assertThat(busyTimeout).isEqualTo(5000);

        String journalMode = jdbcClient.sql("PRAGMA journal_mode").query(String.class).single();
        assertThat(journalMode).isEqualToIgnoringCase("wal");
    }

    @Test
    void healthEndpointIsPublicAndPingRequiresBearerToken() {
        ResponseEntity<String> health = restTemplate.getForEntity("/actuator/health", String.class);
        assertThat(health.getStatusCode()).isEqualTo(HttpStatus.OK);

        ResponseEntity<Map> noTokenPing = restTemplate.getForEntity("/api/v1/ping", Map.class);
        assertThat(noTokenPing.getStatusCode()).isEqualTo(HttpStatus.UNAUTHORIZED);

        HttpHeaders wrongHeaders = new HttpHeaders();
        wrongHeaders.setBearerAuth("wrong-token");
        ResponseEntity<Map> wrongTokenPing = restTemplate.exchange(
                "/api/v1/ping", HttpMethod.GET, new HttpEntity<>(wrongHeaders), Map.class);
        assertThat(wrongTokenPing.getStatusCode()).isEqualTo(HttpStatus.UNAUTHORIZED);

        HttpHeaders validHeaders = new HttpHeaders();
        validHeaders.setBearerAuth("test-secret-token");
        ResponseEntity<Map> okPing = restTemplate.exchange(
                "/api/v1/ping", HttpMethod.GET, new HttpEntity<>(validHeaders), Map.class);
        assertThat(okPing.getStatusCode()).isEqualTo(HttpStatus.OK);
        assertThat(okPing.getBody()).containsEntry("status", "ok");
        assertThat((String) okPing.getBody().get("serverTime")).hasSize(24);
    }

    @Test
    void mcpEndpointRejectsMissingOrWrongToken() {
        ResponseEntity<String> noTokenMcp = restTemplate.postForEntity("/mcp", "{}", String.class);
        assertThat(noTokenMcp.getStatusCode()).isEqualTo(HttpStatus.UNAUTHORIZED);

        HttpHeaders wrongHeaders = new HttpHeaders();
        wrongHeaders.setBearerAuth("wrong-token");
        ResponseEntity<String> wrongTokenMcp = restTemplate.exchange(
                "/mcp", HttpMethod.POST, new HttpEntity<>("{}", wrongHeaders), String.class);
        assertThat(wrongTokenMcp.getStatusCode()).isEqualTo(HttpStatus.UNAUTHORIZED);
    }

    @Test
    void authFilterRespectsNonRootContextPath() throws Exception {
        MockHttpServletRequest pingReq = new MockHttpServletRequest("GET", "/app/api/v1/ping");
        pingReq.setContextPath("/app");
        MockHttpServletResponse pingResp = new MockHttpServletResponse();
        authFilter.doFilter(pingReq, pingResp, new MockFilterChain());
        assertThat(pingResp.getStatus()).isEqualTo(HttpStatus.UNAUTHORIZED.value());

        MockHttpServletRequest mcpReq = new MockHttpServletRequest("POST", "/app/mcp");
        mcpReq.setContextPath("/app");
        MockHttpServletResponse mcpResp = new MockHttpServletResponse();
        authFilter.doFilter(mcpReq, mcpResp, new MockFilterChain());
        assertThat(mcpResp.getStatus()).isEqualTo(HttpStatus.UNAUTHORIZED.value());
    }

    @Test
    void unknownRouteReturns404AndWrongMethodReturns405() {
        HttpHeaders validHeaders = new HttpHeaders();
        validHeaders.setBearerAuth("test-secret-token");

        ResponseEntity<Map> notFound = restTemplate.exchange(
                "/api/v1/nonexistent", HttpMethod.GET, new HttpEntity<>(validHeaders), Map.class);
        assertThat(notFound.getStatusCode()).isEqualTo(HttpStatus.NOT_FOUND);
        @SuppressWarnings("unchecked")
        Map<String, Object> notFoundError = (Map<String, Object>) notFound.getBody().get("error");
        assertThat(notFoundError).containsEntry("code", "NOT_FOUND");

        ResponseEntity<Map> methodNotAllowed = restTemplate.exchange(
                "/api/v1/ping", HttpMethod.POST, new HttpEntity<>(validHeaders), Map.class);
        assertThat(methodNotAllowed.getStatusCode()).isEqualTo(HttpStatus.METHOD_NOT_ALLOWED);
        assertThat(methodNotAllowed.getHeaders().getAllow()).contains(HttpMethod.GET);
    }

    @Test
    void utcTimeAlwaysFormats24CharsStrictly() {
        Instant wholeSecond = Instant.parse("2026-11-30T14:00:00Z");
        String formatted = UtcTime.format(wholeSecond);
        assertThat(formatted).isEqualTo("2026-11-30T14:00:00.000Z");
        assertThat(UtcTime.parse(formatted)).isEqualTo(wholeSecond);
        assertThatThrownBy(() -> UtcTime.parse("2026-11-30T14:00:00Z"))
                .isInstanceOf(IllegalArgumentException.class);
        assertThatThrownBy(() -> UtcTime.parse("2026-02-30T00:00:00.000Z"))
                .isInstanceOf(IllegalArgumentException.class);
        assertThatThrownBy(() -> UtcTime.format(Instant.parse("+10000-01-01T00:00:00Z")))
                .isInstanceOf(IllegalArgumentException.class);
    }

    @Test
    void patchFieldDistinguishesAbsentNullAndValue() throws Exception {
        record SamplePatch(PatchField<String> a, PatchField<String> b, PatchField<String> c) {
            SamplePatch {
                a = a == null ? PatchField.absent() : a;
                b = b == null ? PatchField.absent() : b;
                c = c == null ? PatchField.absent() : c;
            }
        }
        SamplePatch parsed = objectMapper.readValue("{\"b\":null,\"c\":\"hello\"}", SamplePatch.class);
        assertThat(parsed.a().isPresent()).isFalse();
        assertThat(parsed.b().isPresent()).isTrue();
        assertThat(parsed.b().getValue()).isNull();
        assertThat(parsed.c().isPresent()).isTrue();
        assertThat(parsed.c().getValue()).isEqualTo("hello");
    }

    @Test
    void nonTestProfileStartupFailsWhenApiTokenMissing() {
        assertThatThrownBy(() -> new SpringApplicationBuilder(Pomodoro408Application.class)
                        .web(WebApplicationType.NONE)
                        .run(
                                "--spring.datasource.url=jdbc:sqlite:" + tempDir.resolve("no-token.db"),
                                "--app.api-token=",
                                "--spring.profiles.active=default"))
                .hasRootCauseInstanceOf(IllegalStateException.class)
                .hasRootCauseMessage("APP_API_TOKEN must be configured outside the test profile");
    }
}
