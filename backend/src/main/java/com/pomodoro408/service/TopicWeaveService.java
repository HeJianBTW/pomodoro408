package com.pomodoro408.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.api.ApiException;
import com.pomodoro408.api.ErrorCode;
import com.pomodoro408.security.UserContext;
import com.pomodoro408.service.DeepSeekClient.ChatMessage;
import com.pomodoro408.service.DeepSeekClient.ChatResult;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

@Service
public class TopicWeaveService {
    private static final Logger log = LoggerFactory.getLogger(TopicWeaveService.class);
    private static final int MAX_CARDS = 40;
    private static final int MAX_SUMMARY_CHARS = 700;
    private static final int MAX_NOTE_CHARS = 500;
    private static final int WEAVE_MAX_TOKENS = 8192;
    private static final Pattern CODE_FENCE = Pattern.compile("^```(?:json)?\\s*|\\s*```$", Pattern.CASE_INSENSITIVE);

    private final DeepSeekClient deepSeek;
    private final ObjectMapper objectMapper;
    private final JdbcTemplate jdbcTemplate;
    private final AiUsageService aiUsageService;

    @org.springframework.beans.factory.annotation.Autowired
    public TopicWeaveService(
            DeepSeekClient deepSeek,
            ObjectMapper objectMapper,
            JdbcTemplate jdbcTemplate,
            AiUsageService aiUsageService) {
        this.deepSeek = deepSeek;
        this.objectMapper = objectMapper;
        this.jdbcTemplate = jdbcTemplate;
        this.aiUsageService = aiUsageService;
    }

    public TopicWeaveService(DeepSeekClient deepSeek, ObjectMapper objectMapper, JdbcTemplate jdbcTemplate) {
        this(deepSeek, objectMapper, jdbcTemplate, null);
    }

    public record CardInput(String id, String title, String summary, String rawNote) {}

    public record WeaveRequest(String topicName, List<CardInput> cards) {}

    public record CrossInsight(String label, String detail) {}

    public record WeaveNode(String cardId, String displayTitle, String takeaway, String bridgeToNext) {}

    public record WeaveStage(String index, String title, List<WeaveNode> nodes) {}

    public record KnowledgeGap(String title, String reason, String suggestedTask) {}

    public record WeaveResponse(
            String topicName,
            String highlight,
            String overview,
            List<CrossInsight> crossInsights,
            List<WeaveStage> stages,
            KnowledgeGap gap,
            String model) {}

    public WeaveResponse weave(WeaveRequest request) {
        if (request == null || request.topicName() == null || request.topicName().isBlank()) {
            throw new ApiException(HttpStatus.BAD_REQUEST, ErrorCode.VALIDATION_ERROR, "主题名称不能为空");
        }
        if (request.cards() == null || request.cards().isEmpty()) {
            throw new ApiException(HttpStatus.BAD_REQUEST, ErrorCode.VALIDATION_ERROR, "至少需要 1 张卡片才能串联脉络");
        }

        String topicName = request.topicName().trim();
        List<CardInput> sanitizedCards = new ArrayList<>();
        Map<String, CardInput> cardById = new LinkedHashMap<>();
        for (CardInput c : request.cards()) {
            if (c == null || c.id() == null || c.id().isBlank()) {
                continue;
            }
            if (cardById.containsKey(c.id())) {
                continue;
            }
            CardInput clean = new CardInput(
                    c.id().trim(),
                    truncate(c.title() == null ? "未命名卡片" : c.title().trim(), 120),
                    truncate(c.summary() == null ? "" : c.summary().trim(), MAX_SUMMARY_CHARS),
                    truncate(c.rawNote() == null ? "" : c.rawNote().trim(), MAX_NOTE_CHARS));
            sanitizedCards.add(clean);
            cardById.put(clean.id(), clean);
            if (sanitizedCards.size() >= MAX_CARDS) {
                break;
            }
        }
        if (sanitizedCards.isEmpty()) {
            throw new ApiException(HttpStatus.BAD_REQUEST, ErrorCode.VALIDATION_ERROR, "卡片列表无效");
        }

        String cacheKey = computeCacheKey(topicName, sanitizedCards);
        WeaveResponse cached = loadCached(cacheKey);
        if (cached != null) {
            log.info("Topic weave cache hit topic={} cards={}", topicName, sanitizedCards.size());
            return cached;
        }

        long startedAtMs = System.currentTimeMillis();
        ChatResult result = deepSeek.completeJson(
                List.of(
                        new ChatMessage("system", buildSystemPrompt()),
                        new ChatMessage("user", buildUserPrompt(topicName, sanitizedCards))),
                WEAVE_MAX_TOKENS);

        if (result == null || result.answer() == null || result.answer().isBlank()) {
            throw new ApiException(HttpStatus.BAD_GATEWAY, ErrorCode.AI_UPSTREAM_ERROR, "AI 未返回脉络结果");
        }

        WeaveResponse response = parseAndNormalize(topicName, result.answer(), result.model(), sanitizedCards, cardById);
        saveCache(cacheKey, topicName, sanitizedCards.size(), response);
        if (aiUsageService != null) {
            aiUsageService.record(AiUsageService.FEATURE_TOPIC_WEAVE, 2);
        }
        long elapsedMs = System.currentTimeMillis() - startedAtMs;
        log.info(
                "Topic weave completed topic={} cards={} stages={} model={} elapsedMs={}",
                topicName,
                sanitizedCards.size(),
                response.stages().size(),
                response.model(),
                elapsedMs);
        return response;
    }

    private String computeCacheKey(String topicName, List<CardInput> cards) {
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            md.update("v3|".getBytes(StandardCharsets.UTF_8));
            md.update(UserContext.currentUserId().getBytes(StandardCharsets.UTF_8));
            md.update("|".getBytes(StandardCharsets.UTF_8));
            md.update(topicName.getBytes(StandardCharsets.UTF_8));
            List<CardInput> sorted = new ArrayList<>(cards);
            sorted.sort(Comparator.comparing(CardInput::id));
            for (CardInput c : sorted) {
                md.update("|".getBytes(StandardCharsets.UTF_8));
                md.update(c.id().getBytes(StandardCharsets.UTF_8));
                md.update(":".getBytes(StandardCharsets.UTF_8));
                md.update(c.title().getBytes(StandardCharsets.UTF_8));
                md.update(":".getBytes(StandardCharsets.UTF_8));
                md.update(c.summary().getBytes(StandardCharsets.UTF_8));
                md.update(":".getBytes(StandardCharsets.UTF_8));
                md.update(c.rawNote().getBytes(StandardCharsets.UTF_8));
            }
            return HexFormat.of().formatHex(md.digest());
        } catch (Exception e) {
            return topicName + ":" + cards.size();
        }
    }

    private WeaveResponse loadCached(String cacheKey) {
        try {
            List<String> rows = jdbcTemplate.query(
                    "SELECT response_json FROM topic_weave_cache WHERE cache_key = ? AND user_id = ?",
                    (rs, rowNum) -> rs.getString(1),
                    cacheKey,
                    UserContext.currentUserId());
            if (rows.isEmpty() || rows.get(0) == null || rows.get(0).isBlank()) {
                return null;
            }
            return objectMapper.readValue(rows.get(0), WeaveResponse.class);
        } catch (Exception e) {
            log.debug("Topic weave cache lookup skipped: {}", e.getMessage());
            return null;
        }
    }

    private void saveCache(String cacheKey, String topicName, int cardCount, WeaveResponse response) {
        try {
            String json = objectMapper.writeValueAsString(response);
            jdbcTemplate.update(
                    """
                    INSERT INTO topic_weave_cache (cache_key, user_id, topic_name, card_count, response_json, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                    ON CONFLICT(cache_key) DO UPDATE SET
                        user_id = excluded.user_id,
                        topic_name = excluded.topic_name,
                        card_count = excluded.card_count,
                        response_json = excluded.response_json,
                        updated_at = excluded.updated_at
                    """,
                    cacheKey,
                    UserContext.currentUserId(),
                    topicName,
                    cardCount,
                    json,
                    Instant.now().toString());
        } catch (Exception e) {
            log.warn("Failed to persist topic weave cache: {}", e.getMessage());
        }
    }

    private String buildSystemPrompt() {
        return """
                你是 Sumi 的资深知识架构师与学习教练。
                用户在一个学习类别下积累了多张复习卡片，你的任务是把这些零散卡片编织成一条极简、清晰的「知识脉络」，帮助用户看清知识点之间的因果/前置/对比关系，并发现值得继续探索的下一步。

                严格输出一个合法 JSON 对象（不要输出任何 Markdown 代码块围栏或额外说明），字段结构如下：
                {
                  "highlight": "最值得看的一条跨卡发现（≤38字，最多两句，优先写有反差、易混淆或强因果的跨卡洞察；若无可靠发现可为空字符串）",
                  "overview": "2~3 句话点透这批卡片共同构成的知识主线（中文，自然有洞察，供完整串讲阅读）",
                  "crossInsights": [
                    { "label": "跨卡对比/关联短标题（≤12字）", "detail": "把分散在不同卡片里的易混概念或共通机制横着串清（1~2句）" }
                  ],
                  "stages": [
                    {
                      "index": "01",
                      "title": "逻辑阶段名（4~12字，如「内存与死锁」）",
                      "nodes": [
                        {
                          "cardId": "必须原样填入输入卡片的 id",
                          "displayTitle": "精准易读的节点标题（≤16字）",
                          "takeaway": "一句话浓缩核心干货（≤36字）",
                          "bridgeToNext": "解释当前节点到下一节点的真实逻辑关联（≤32字；缺乏真实关联或本阶段最后一个节点必须为空字符串）"
                        }
                      ]
                    }
                  ],
                  "gap": {
                    "title": "最值得补齐的下一个知识点（≤18字）",
                    "reason": "≤28字。仅当原笔记明确表达疑惑/没搞懂时才可用『你曾提到…』；若为推断统一用建议语气（如『接下来可以看看…』）",
                    "suggestedTask": "简短专注主题名（≤14字）"
                  }
                }

                硬性要求：
                1. 输入中的每一张卡片 id 都必须且只能出现一次，严禁漏掉或编造不存在的 cardId。
                2. 按知识本身的逻辑依赖/从基础到进阶排列 stages 和 nodes，不要按时间倒序机械罗列。
                3. stages 控制在 1~4 个；crossInsights 控制在 1~3 条；若没有可靠缺口建议，gap 可直接返回 null。
                4. bridgeToNext 必须体现两个节点之间的真实关系（如「窗口限制发送量，也就有了控制发送速度的能力」），禁止套话（「接下来我们学习…」），末节点必须为空字符串。
                """;
    }

    private String buildUserPrompt(String topicName, List<CardInput> cards) {
        StringBuilder sb = new StringBuilder();
        sb.append("学习类别：").append(topicName).append("\n");
        sb.append("卡片总数：").append(cards.size()).append("\n\n");
        for (int i = 0; i < cards.size(); i++) {
            CardInput c = cards.get(i);
            sb.append("[").append(i + 1).append("] cardId=").append(c.id()).append("\n");
            sb.append("标题：").append(c.title()).append("\n");
            if (!c.rawNote().isBlank()) {
                sb.append("用户原笔记：").append(c.rawNote()).append("\n");
            }
            if (!c.summary().isBlank()) {
                sb.append("卡片正文摘录：").append(c.summary()).append("\n");
            }
            sb.append("\n");
        }
        sb.append("请输出串联后的 JSON 脉络。");
        return sb.toString();
    }

    WeaveResponse parseAndNormalize(
            String topicName,
            String rawAnswer,
            String model,
            List<CardInput> inputCards,
            Map<String, CardInput> cardById) {
        String cleaned = CODE_FENCE.matcher(rawAnswer.trim()).replaceAll("").trim();
        int firstBrace = cleaned.indexOf('{');
        int lastBrace = cleaned.lastIndexOf('}');
        if (firstBrace < 0 || lastBrace <= firstBrace) {
            throw new ApiException(HttpStatus.BAD_GATEWAY, ErrorCode.AI_UPSTREAM_ERROR, "AI 返回的脉络格式异常");
        }
        String jsonStr = cleaned.substring(firstBrace, lastBrace + 1);

        try {
            JsonNode root = objectMapper.readTree(jsonStr);
            String highlightRaw = root.path("highlight").asText("").trim();
            String highlight = highlightRaw.isEmpty() ? null : highlightRaw;
            String overview = textOr(root.path("overview"), "已为你整理「" + topicName + "」下的知识主线。");

            List<CrossInsight> insights = new ArrayList<>();
            if (root.path("crossInsights").isArray()) {
                for (JsonNode item : root.path("crossInsights")) {
                    String label = item.path("label").asText("").trim();
                    String detail = item.path("detail").asText("").trim();
                    if (!label.isEmpty() && !detail.isEmpty()) {
                        insights.add(new CrossInsight(label, detail));
                    }
                    if (insights.size() >= 3) {
                        break;
                    }
                }
            }

            Set<String> seenCardIds = new LinkedHashSet<>();
            List<WeaveStage> stages = new ArrayList<>();
            if (root.path("stages").isArray()) {
                int stageNum = 1;
                for (JsonNode st : root.path("stages")) {
                    String stTitle = textOr(st.path("title"), "阶段 " + stageNum);
                    List<WeaveNode> nodes = new ArrayList<>();
                    if (st.path("nodes").isArray()) {
                        for (JsonNode nd : st.path("nodes")) {
                            String cid = nd.path("cardId").asText("").trim();
                            if (!cardById.containsKey(cid) || !seenCardIds.add(cid)) {
                                continue;
                            }
                            CardInput src = cardById.get(cid);
                            String displayTitle = textOr(nd.path("displayTitle"), src.title());
                            String takeaway = textOr(nd.path("takeaway"), fallbackTakeaway(src));
                            String bridge = nd.path("bridgeToNext").asText("").trim();
                            nodes.add(new WeaveNode(cid, displayTitle, takeaway, bridge));
                        }
                    }
                    if (!nodes.isEmpty()) {
                        // Ensure last node in a stage does not carry a dangling bridge
                        WeaveNode last = nodes.get(nodes.size() - 1);
                        if (!last.bridgeToNext().isEmpty()) {
                            nodes.set(nodes.size() - 1, new WeaveNode(last.cardId(), last.displayTitle(), last.takeaway(), ""));
                        }
                        String idxStr = String.format("%02d", stageNum);
                        stages.add(new WeaveStage(idxStr, stTitle, nodes));
                        stageNum++;
                    }
                }
            }

            // Guarantee zero cards are ever dropped even if the model missed any ID.
            List<WeaveNode> missingNodes = new ArrayList<>();
            for (CardInput c : inputCards) {
                if (!seenCardIds.contains(c.id())) {
                    missingNodes.add(new WeaveNode(c.id(), c.title(), fallbackTakeaway(c), ""));
                }
            }
            if (!missingNodes.isEmpty()) {
                if (stages.isEmpty()) {
                    stages.add(new WeaveStage("01", topicName + " · 知识节点", missingNodes));
                } else {
                    WeaveStage lastStage = stages.get(stages.size() - 1);
                    List<WeaveNode> merged = new ArrayList<>(lastStage.nodes());
                    merged.addAll(missingNodes);
                    stages.set(stages.size() - 1, new WeaveStage(lastStage.index(), lastStage.title(), merged));
                }
            }

            KnowledgeGap gap = null;
            JsonNode gapNode = root.path("gap");
            if (gapNode.isObject()) {
                String gTitle = gapNode.path("title").asText("").trim();
                String gReason = gapNode.path("reason").asText("").trim();
                String gTask = textOr(gapNode.path("suggestedTask"), gTitle);
                if (!gTitle.isEmpty() && !gReason.isEmpty()) {
                    gap = new KnowledgeGap(gTitle, gReason, gTask);
                }
            }

            return new WeaveResponse(topicName, highlight, overview, insights, stages, gap, model);
        } catch (ApiException ex) {
            throw ex;
        } catch (Exception ex) {
            throw new ApiException(HttpStatus.BAD_GATEWAY, ErrorCode.AI_UPSTREAM_ERROR, "解析脉络结果失败：" + ex.getMessage());
        }
    }

    private static String textOr(JsonNode node, String fallback) {
        String s = node == null ? "" : node.asText("").trim();
        return s.isEmpty() ? fallback : s;
    }

    private static String fallbackTakeaway(CardInput card) {
        String base = !card.rawNote().isBlank() ? card.rawNote() : card.summary();
        String compact = base.replaceAll("\\s+", " ").trim();
        if (compact.isEmpty()) {
            return "点击查看完整图文卡片。";
        }
        return truncate(compact, 48);
    }

    private static String truncate(String s, int max) {
        if (s == null || s.length() <= max) {
            return s == null ? "" : s;
        }
        return s.substring(0, max);
    }
}
