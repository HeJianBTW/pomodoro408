package com.pomodoro408.service;

import com.pomodoro408.domain.UtcTime;
import com.pomodoro408.security.UserContext;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.UUID;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Service;

@Service
public class AiUsageService {
    public static final String FEATURE_VISION_EXTRACT = "VISION_EXTRACT";
    public static final String FEATURE_AUTO_CARD = "AUTO_CARD";
    public static final String FEATURE_CARD_QA = "CARD_QA";
    public static final String FEATURE_TOPIC_WEAVE = "TOPIC_WEAVE";

    private static final ZoneId SHANGHAI = ZoneId.of("Asia/Shanghai");

    private final JdbcClient jdbcClient;

    public AiUsageService(JdbcClient jdbcClient) {
        this.jdbcClient = jdbcClient;
    }

    public record UsageSummary(
            long todayCalls,
            long monthCalls,
            long totalCalls,
            int dailyQuota,
            Map<String, Long> byFeature) {}

    public void record(String feature, int costUnits) {
        recordForUser(UserContext.currentUserId(), feature, costUnits);
    }

    public void recordForUser(String userId, String feature, int costUnits) {
        String effectiveUser = (userId == null || userId.isBlank()) ? UserContext.OWNER_USER_ID : userId;
        jdbcClient.sql("""
                        INSERT INTO ai_usage_logs (id, user_id, feature, cost_units, created_at)
                        VALUES (:id, :userId, :feature, :costUnits, :createdAt)
                        """)
                .param("id", UUID.randomUUID().toString())
                .param("userId", effectiveUser)
                .param("feature", feature)
                .param("costUnits", Math.max(1, costUnits))
                .param("createdAt", UtcTime.nowString())
                .update();
    }

    public UsageSummary getSummary(String userId) {
        String effectiveUser = (userId == null || userId.isBlank()) ? UserContext.OWNER_USER_ID : userId;
        LocalDate todayLocal = LocalDate.now(SHANGHAI);
        Instant startOfToday = todayLocal.atStartOfDay(SHANGHAI).toInstant();
        Instant startOfMonth = todayLocal.withDayOfMonth(1).atStartOfDay(SHANGHAI).toInstant();

        long todayCalls = queryCountSince(effectiveUser, startOfToday.toString());
        long monthCalls = queryCountSince(effectiveUser, startOfMonth.toString());
        Long total = jdbcClient.sql("SELECT COUNT(1) FROM ai_usage_logs WHERE user_id = :userId")
                .param("userId", effectiveUser)
                .query(Long.class)
                .single();
        long totalCalls = total == null ? 0L : total;

        Integer quota = jdbcClient.sql("SELECT daily_quota FROM users WHERE id = :userId")
                .param("userId", effectiveUser)
                .query(Integer.class)
                .optional()
                .orElse(-1);

        Map<String, Long> byFeature = new LinkedHashMap<>();
        byFeature.put(FEATURE_VISION_EXTRACT, 0L);
        byFeature.put(FEATURE_AUTO_CARD, 0L);
        byFeature.put(FEATURE_CARD_QA, 0L);
        byFeature.put(FEATURE_TOPIC_WEAVE, 0L);

        jdbcClient.sql("""
                        SELECT feature, COUNT(1) AS cnt
                        FROM ai_usage_logs
                        WHERE user_id = :userId
                        GROUP BY feature
                        """)
                .param("userId", effectiveUser)
                .query((rs, rowNum) -> Map.entry(rs.getString("feature"), rs.getLong("cnt")))
                .list()
                .forEach(entry -> byFeature.put(entry.getKey(), entry.getValue()));

        return new UsageSummary(todayCalls, monthCalls, totalCalls, quota == null ? -1 : quota, byFeature);
    }

    private long queryCountSince(String userId, String isoUtc) {
        Long count = jdbcClient.sql("""
                        SELECT COUNT(1) FROM ai_usage_logs
                        WHERE user_id = :userId AND created_at >= :since
                        """)
                .param("userId", userId)
                .param("since", isoUtc)
                .query(Long.class)
                .single();
        return count == null ? 0L : count;
    }
}
