package com.pomodoro408.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.api.ApiException;
import com.pomodoro408.api.ErrorCode;
import com.pomodoro408.domain.ReviewCardDto;
import com.pomodoro408.security.UserContext;
import com.pomodoro408.service.DeepSeekClient.ChatMessage;
import com.pomodoro408.service.DeepSeekClient.ChatResult;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.regex.Pattern;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.stereotype.Service;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;

@Service
public class CardQaService {
    private static final int MAX_QUESTION_CHARS = 1000;
    private static final int MAX_HISTORY_TURNS = 10;
    private static final int MAX_HISTORY_ITEM_CHARS = 2000;
    private static final int MAX_CARD_CONTEXT_CHARS = 6000;
    private static final int MAX_SUGGEST_CACHE_SIZE = 256;

    private static final Pattern STRIP_NON_VISIBLE =
            Pattern.compile("(?is)<(head|style|script)\\b[^>]*>.*?</\\1>");
    private static final Pattern BLOCK_BREAK =
            Pattern.compile("(?i)</?(p|div|br|li|h[1-6]|tr|td|th|section|article|pre|ul|ol)\\b[^>]*>");
    private static final Pattern HTML_TAG = Pattern.compile("<[^>]+>");
    private static final Pattern MULTI_NEWLINE = Pattern.compile("\\n{3,}");

    private final ReviewCardService reviewCards;
    private final DeepSeekClient deepSeek;
    private final ObjectMapper objectMapper;
    private final AiUsageService aiUsageService;
    private final ConcurrentHashMap<String, SuggestResponse> suggestionCache = new ConcurrentHashMap<>();

    @org.springframework.beans.factory.annotation.Autowired
    public CardQaService(
            ReviewCardService reviewCards,
            DeepSeekClient deepSeek,
            ObjectMapper objectMapper,
            AiUsageService aiUsageService) {
        this.reviewCards = reviewCards;
        this.deepSeek = deepSeek;
        this.objectMapper = objectMapper;
        this.aiUsageService = aiUsageService;
    }

    public CardQaService(ReviewCardService reviewCards, DeepSeekClient deepSeek, ObjectMapper objectMapper) {
        this(reviewCards, deepSeek, objectMapper, null);
    }

    public record HistoryItem(String role, String content) {}

    public record AskRequest(
            String question,
            List<HistoryItem> history,
            String fallbackTitle,
            String fallbackSubject,
            String fallbackContent) {}

    public record AskResponse(String answer, String model) {}

    public record SuggestRequest(
            String fallbackTitle,
            String fallbackSubject,
            String fallbackContent) {}

    public record SuggestResponse(List<String> questions, String model) {}

    public SuggestResponse suggestQuestions(String cardId, SuggestRequest request) {
        SuggestRequest safeReq = request == null ? new SuggestRequest(null, null, null) : request;
        CardContext context = resolveContext(
                cardId,
                new AskRequest(
                        null,
                        null,
                        safeReq.fallbackTitle(),
                        safeReq.fallbackSubject(),
                        safeReq.fallbackContent()));
        String cacheKey = UserContext.currentUserId()
                + "::" + cardId
                + "::" + context.subject()
                + "::" + context.title()
                + "::" + context.body().length()
                + "::" + context.body().hashCode();
        SuggestResponse cached = suggestionCache.get(cacheKey);
        if (cached != null) {
            return cached;
        }

        List<ChatMessage> messages = List.of(
                new ChatMessage("system", buildSuggestSystemPrompt()),
                new ChatMessage("user", buildSuggestUserPrompt(context)));
        ChatResult result = deepSeek.complete(messages);
        List<String> parsed = parseSuggestedQuestions(result.answer());
        if (parsed.isEmpty()) {
            throw new ApiException(HttpStatus.BAD_GATEWAY, ErrorCode.AI_UPSTREAM_ERROR, "未能生成有效推荐问题");
        }
        SuggestResponse response = new SuggestResponse(parsed, result.model());
        if (suggestionCache.size() >= MAX_SUGGEST_CACHE_SIZE) {
            suggestionCache.clear();
        }
        suggestionCache.put(cacheKey, response);
        return response;
    }

    public AskResponse ask(String cardId, AskRequest request) {
        List<ChatMessage> messages = prepareMessages(cardId, request);
        ChatResult result = deepSeek.complete(messages);
        if (aiUsageService != null) {
            aiUsageService.record(AiUsageService.FEATURE_CARD_QA, 1);
        }
        return new AskResponse(result.answer(), result.model());
    }

    public SseEmitter askStream(String cardId, AskRequest request) {
        String userId = UserContext.currentUserId();
        List<ChatMessage> messages = prepareMessages(cardId, request);
        SseEmitter emitter = new SseEmitter(90_000L);
        emitter.onTimeout(emitter::complete);
        emitter.onError(ex -> emitter.complete());
        try {
            // Flush HTTP 200 + text/event-stream headers immediately through proxies/Cloudflare
            // before waiting on DeepSeek's first token.
            emitter.send(SseEmitter.event().comment("connected"));
        } catch (Exception ignored) {
            emitter.complete();
            return emitter;
        }
        CompletableFuture.runAsync(() -> {
            try {
                deepSeek.stream(messages, delta -> {
                    try {
                        emitter.send(SseEmitter.event()
                                .name("delta")
                                .data(Map.of("delta", delta), MediaType.APPLICATION_JSON));
                    } catch (Exception sendErr) {
                        throw new StreamAbortedException(sendErr);
                    }
                });
                if (aiUsageService != null) {
                    aiUsageService.recordForUser(userId, AiUsageService.FEATURE_CARD_QA, 1);
                }
                emitter.send(SseEmitter.event()
                        .name("done")
                        .data(Map.of("done", true), MediaType.APPLICATION_JSON));
                emitter.complete();
            } catch (StreamAbortedException ignored) {
                emitter.complete();
            } catch (ApiException apiEx) {
                sendStreamError(emitter, apiEx.getMessage());
            } catch (Exception ex) {
                sendStreamError(emitter, "流式生成失败，请稍后重试");
            }
        });
        return emitter;
    }

    private void sendStreamError(SseEmitter emitter, String message) {
        try {
            emitter.send(SseEmitter.event()
                    .name("error")
                    .data(Map.of("message", message == null ? "请求失败" : message), MediaType.APPLICATION_JSON));
        } catch (Exception ignored) {
            // Client already disconnected.
        } finally {
            emitter.complete();
        }
    }

    private static final class StreamAbortedException extends RuntimeException {
        StreamAbortedException(Throwable cause) {
            super(cause);
        }
    }

    private List<ChatMessage> prepareMessages(String cardId, AskRequest request) {
        if (request == null || request.question() == null || request.question().isBlank()) {
            throw new ApiException(HttpStatus.BAD_REQUEST, ErrorCode.VALIDATION_ERROR, "提问内容不能为空");
        }
        String question = request.question().trim();
        if (question.length() > MAX_QUESTION_CHARS) {
            throw new ApiException(
                    HttpStatus.BAD_REQUEST,
                    ErrorCode.VALIDATION_ERROR,
                    "提问内容不能超过 " + MAX_QUESTION_CHARS + " 字");
        }

        CardContext context = resolveContext(cardId, request);
        List<ChatMessage> messages = new ArrayList<>();
        messages.add(new ChatMessage("system", buildSystemPrompt(context)));

        if (request.history() != null && !request.history().isEmpty()) {
            List<HistoryItem> recent = request.history().size() > MAX_HISTORY_TURNS
                    ? request.history().subList(request.history().size() - MAX_HISTORY_TURNS, request.history().size())
                    : request.history();
            for (HistoryItem item : recent) {
                if (item == null || item.role() == null || item.content() == null || item.content().isBlank()) {
                    continue;
                }
                String role = item.role().trim().toLowerCase();
                if (!role.equals("user") && !role.equals("assistant")) {
                    continue;
                }
                String content = item.content().trim();
                if (content.length() > MAX_HISTORY_ITEM_CHARS) {
                    content = content.substring(0, MAX_HISTORY_ITEM_CHARS);
                }
                messages.add(new ChatMessage(role, content));
            }
        }
        messages.add(new ChatMessage("user", question));
        return messages;
    }

    private CardContext resolveContext(String cardId, AskRequest request) {
        try {
            ReviewCardDto card = reviewCards.get(cardId);
            String body = extractVisibleText(card.reviewHtml());
            if (body.isBlank() && card.rawNote() != null) {
                body = card.rawNote().trim();
            }
            return new CardContext(
                    card.subject() == null ? "408" : card.subject().name(),
                    card.title(),
                    truncate(body, MAX_CARD_CONTEXT_CHARS));
        } catch (ApiException notFound) {
            if (notFound.getCode() == ErrorCode.NOT_FOUND
                    && request.fallbackTitle() != null
                    && !request.fallbackTitle().isBlank()) {
                String fallbackBody = extractVisibleText(request.fallbackContent());
                return new CardContext(
                        (request.fallbackSubject() == null || request.fallbackSubject().isBlank())
                                ? "408"
                                : request.fallbackSubject().trim(),
                        request.fallbackTitle().trim(),
                        truncate(fallbackBody, MAX_CARD_CONTEXT_CHARS));
            }
            throw notFound;
        }
    }

    private String buildSystemPrompt(CardContext ctx) {
        StringBuilder sb = new StringBuilder();
        sb.append("你是 Sumi 的学习助教。用户正在手机上复习一张知识卡片，并在半屏弹窗里向你追问细节。\n");
        sb.append("请用自然、精炼、直击痛点的中文直接对话式解答（不要再套一层卡片式报告）：\n");
        sb.append("1. 开门见山：第一句话直接给出核心答案或最直观的直觉，不客套、不复述题目。\n");
        sb.append("2. 轻量好读：优先用短段落、生活类比和少量加粗/要点把卡壳点讲透（日常追问控制在 150~300 字左右，只有用户要求详细展开或推导时才写长）。\n");
        sb.append("3. 克制排版：不要主动套「核心结论 / 408 避坑」大模板，也不要主动画 SVG 图。仅当用户明确要求「画个图 / 画示意图」时，才插入 1 张紧凑静态 ` ```svg `（viewBox=\"0 0 360 H\"，仅用 var(--fg)/--muted/--stroke/--accent/--accent-bg/--green/--green-bg/--amber/--amber-bg，禁 script/style/foreignObject）；仅在多概念对比确有必要时用 2~3 列短表格；公式用纯文本 + Unicode 符号（禁原始 LaTeX）。\n");
        sb.append("4. 若卡片或用户理解里有明显概念偏差，温和直接指出并给正确表述。\n\n");
        sb.append("【当前复习卡片】\n");
        sb.append("科目：").append(ctx.subject()).append("\n");
        sb.append("标题：").append(ctx.title()).append("\n");
        if (!ctx.body().isBlank()) {
            sb.append("内容：\n").append(ctx.body());
        }
        return sb.toString();
    }

    private String buildSuggestSystemPrompt() {
        return """
                你是计算机 408 考研辅导助教。请根据给定的复习卡片具体内容，生成 3 个最值得追问的个性化复习问题。
                要求：
                1. 必须紧扣卡片里实际出现的具体概念、协议、机制、公式或对比点，禁止泛泛而谈（不要出现“核心原理是什么”这种万能模板句）。
                2. 3 个问题尽量覆盖不同角度：例如 ① 机制/直觉理解、② 对比辨析或图解梳理、③ 408 真题计算/易错坑。
                3. 每个问题控制在 10~24 个汉字，口语自然、一针见血。
                4. 严格只输出一个 JSON 字符串数组，如 ["问题1", "问题2", "问题3"]，不要输出任何额外解释或 Markdown 围栏。
                """;
    }

    private String buildSuggestUserPrompt(CardContext ctx) {
        StringBuilder sb = new StringBuilder();
        sb.append("科目：").append(ctx.subject()).append("\n");
        sb.append("标题：").append(ctx.title()).append("\n");
        if (!ctx.body().isBlank()) {
            sb.append("卡片内容：\n").append(truncate(ctx.body(), 2800));
        }
        return sb.toString();
    }

    List<String> parseSuggestedQuestions(String raw) {
        if (raw == null || raw.isBlank()) {
            return List.of();
        }
        String trimmed = raw.trim();
        int start = trimmed.indexOf('[');
        int end = trimmed.lastIndexOf(']');
        if (start >= 0 && end > start) {
            try {
                JsonNode node = objectMapper.readTree(trimmed.substring(start, end + 1));
                if (node.isArray()) {
                    List<String> list = new ArrayList<>();
                    for (JsonNode item : node) {
                        if (!item.isTextual()) {
                            continue;
                        }
                        String q = item.asText().trim();
                        if (q.length() >= 4 && q.length() <= 60 && !list.contains(q)) {
                            list.add(q);
                        }
                        if (list.size() == 3) {
                            break;
                        }
                    }
                    if (list.size() >= 2) {
                        return list;
                    }
                }
            } catch (Exception ignored) {
                // Fall back to line-based extraction below.
            }
        }
        List<String> fallback = new ArrayList<>();
        for (String line : trimmed.split("\\R")) {
            String cleaned = line.trim()
                    .replaceFirst("^(?:[-*•]|\\d+[.、)])\\s*", "")
                    .replaceAll("^\"|\"$", "")
                    .trim();
            if (cleaned.length() >= 4
                    && cleaned.length() <= 60
                    && !cleaned.startsWith("```")
                    && (cleaned.endsWith("？") || cleaned.endsWith("?"))
                    && !fallback.contains(cleaned)) {
                fallback.add(cleaned);
            }
            if (fallback.size() == 3) {
                break;
            }
        }
        return fallback.size() >= 2 ? fallback : List.of();
    }

    static String extractVisibleText(String html) {
        if (html == null || html.isBlank()) {
            return "";
        }
        String text = STRIP_NON_VISIBLE.matcher(html).replaceAll(" ");
        text = BLOCK_BREAK.matcher(text).replaceAll("\n");
        text = HTML_TAG.matcher(text).replaceAll("");
        text = text.replace("&nbsp;", " ")
                .replace("&amp;", "&")
                .replace("&lt;", "<")
                .replace("&gt;", ">")
                .replace("&quot;", "\"");
        text = MULTI_NEWLINE.matcher(text).replaceAll("\n\n");
        return text.trim();
    }

    private static String truncate(String text, int maxChars) {
        if (text == null || text.length() <= maxChars) {
            return text == null ? "" : text;
        }
        return text.substring(0, maxChars) + "\n...(内容已截断)";
    }

    private record CardContext(String subject, String title, String body) {}
}
