package com.pomodoro408;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.config.AppProperties;
import com.pomodoro408.security.AppleIdentityTokenVerifier;
import com.pomodoro408.security.AppleIdentityTokenVerifier.AppleClaims;
import com.pomodoro408.service.AiUsageService;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

@SpringBootTest
@AutoConfigureMockMvc
@ActiveProfiles("test")
class AuthAndMultiUserIsolationTest {

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private ObjectMapper objectMapper;

    @Autowired
    private JdbcTemplate jdbcTemplate;

    @Autowired
    private AiUsageService aiUsageService;

    @Autowired
    private AppProperties appProperties;

    @MockitoBean
    private AppleIdentityTokenVerifier appleVerifier;

    @BeforeEach
    void resetUsers() {
        jdbcTemplate.update("DELETE FROM ai_usage_logs");
        jdbcTemplate.update("DELETE FROM user_sessions");
        jdbcTemplate.update("DELETE FROM review_cards");
        jdbcTemplate.update("DELETE FROM study_sessions");
        jdbcTemplate.update("DELETE FROM study_tasks");
        jdbcTemplate.update("DELETE FROM users WHERE id <> 'owner'");
        jdbcTemplate.update("""
                UPDATE users
                SET apple_sub = NULL, email = NULL, password_hash = NULL, display_name = 'Owner',
                    role = 'ADMIN', tier = 'UNLIMITED', daily_quota = -1
                WHERE id = 'owner'
                """);
    }

    @Test
    void firstAppleLoginClaimsLegacyOwnerAndSecondUserIsIsolated() throws Exception {
        // 1. Seed a legacy session via APP_API_TOKEN (owner)
        String legacySessionId = UUID.randomUUID().toString();
        mockMvc.perform(post("/api/v1/sessions")
                        .header("Authorization", "Bearer " + appProperties.getApiToken())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(Map.ofEntries(
                                Map.entry("id", legacySessionId),
                                Map.entry("subject", "CN"),
                                Map.entry("topicTag", "计网"),
                                Map.entry("mode", "STOPWATCH"),
                                Map.entry("status", "COMPLETED"),
                                Map.entry("plannedMinutes", 0),
                                Map.entry("actualSeconds", 1500),
                                Map.entry("startedAt", "2026-12-20T10:00:00.000Z"),
                                Map.entry("endedAt", "2026-12-20T10:25:00.000Z"),
                                Map.entry("note", "Owner legacy note"),
                                Map.entry("source", "IOS")))))
                .andExpect(status().isCreated());

        // 2. First Apple Sign-In automatically claims 'owner'
        when(appleVerifier.verify("apple-token-owner"))
                .thenReturn(new AppleClaims("apple-sub-owner", "owner@example.com", true));

        MvcResult ownerRes = mockMvc.perform(post("/api/v1/auth/apple")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(Map.of(
                                "identityToken", "apple-token-owner",
                                "displayName", "何健",
                                "deviceName", "iPhone 17 Pro"))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.claimedLegacyOwner").value(true))
                .andExpect(jsonPath("$.user.id").value("owner"))
                .andExpect(jsonPath("$.user.role").value("ADMIN"))
                .andExpect(jsonPath("$.user.tier").value("UNLIMITED"))
                .andReturn();

        JsonNode ownerJson = objectMapper.readTree(ownerRes.getResponse().getContentAsString());
        String ownerToken = ownerJson.path("accessToken").asText();
        assertThat(ownerToken).startsWith("p408_");

        // Owner sees the legacy session
        mockMvc.perform(get("/api/v1/sessions")
                        .header("Authorization", "Bearer " + ownerToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.total").value(1))
                .andExpect(jsonPath("$.items[0].id").value(legacySessionId));

        // 3. Second user registers with email -> gets a separate isolated account
        MvcResult user2Res = mockMvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(Map.of(
                                "email", "friend@example.com",
                                "password", "secret123",
                                "displayName", "研友小明",
                                "deviceName", "iPhone 16"))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.claimedLegacyOwner").value(false))
                .andExpect(jsonPath("$.user.role").value("USER"))
                .andExpect(jsonPath("$.user.tier").value("FREE"))
                .andReturn();

        JsonNode user2Json = objectMapper.readTree(user2Res.getResponse().getContentAsString());
        String user2Token = user2Json.path("accessToken").asText();
        String user2Id = user2Json.path("user").path("id").asText();
        assertThat(user2Id).isNotEqualTo("owner");

        // Second user sees 0 sessions (owner's data is isolated)
        mockMvc.perform(get("/api/v1/sessions")
                        .header("Authorization", "Bearer " + user2Token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.total").value(0));

        // Second user creates their own session -> owner still only sees 1
        String user2SessionId = UUID.randomUUID().toString();
        mockMvc.perform(post("/api/v1/sessions")
                        .header("Authorization", "Bearer " + user2Token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(Map.ofEntries(
                                Map.entry("id", user2SessionId),
                                Map.entry("subject", "OS"),
                                Map.entry("topicTag", "408 OS"),
                                Map.entry("mode", "STOPWATCH"),
                                Map.entry("status", "COMPLETED"),
                                Map.entry("plannedMinutes", 0),
                                Map.entry("actualSeconds", 1200),
                                Map.entry("startedAt", "2026-12-20T11:00:00.000Z"),
                                Map.entry("endedAt", "2026-12-20T11:20:00.000Z"),
                                Map.entry("note", "Friend note"),
                                Map.entry("source", "IOS")))))
                .andExpect(status().isCreated());

        mockMvc.perform(get("/api/v1/sessions")
                        .header("Authorization", "Bearer " + ownerToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.total").value(1));

        // 4. AI usage tracking per user
        aiUsageService.recordForUser(user2Id, AiUsageService.FEATURE_VISION_EXTRACT, 2);
        aiUsageService.recordForUser(user2Id, AiUsageService.FEATURE_CARD_QA, 1);

        mockMvc.perform(get("/api/v1/auth/me")
                        .header("Authorization", "Bearer " + user2Token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.usage.todayCalls").value(2))
                .andExpect(jsonPath("$.usage.totalCalls").value(2))
                .andExpect(jsonPath("$.usage.byFeature.VISION_EXTRACT").value(1))
                .andExpect(jsonPath("$.usage.byFeature.CARD_QA").value(1));

        // 5. Email login with wrong password fails, right password succeeds
        mockMvc.perform(post("/api/v1/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(Map.of(
                                "email", "friend@example.com",
                                "password", "wrongpass"))))
                .andExpect(status().isUnauthorized());

        mockMvc.perform(post("/api/v1/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(Map.of(
                                "email", "friend@example.com",
                                "password", "secret123"))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.user.id").value(user2Id));

        // 6. Logout revokes token
        mockMvc.perform(post("/api/v1/auth/logout")
                        .header("Authorization", "Bearer " + user2Token))
                .andExpect(status().isOk());

        mockMvc.perform(get("/api/v1/auth/me")
                        .header("Authorization", "Bearer " + user2Token))
                .andExpect(status().isUnauthorized());
    }
}
