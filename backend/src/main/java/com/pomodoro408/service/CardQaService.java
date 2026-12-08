package com.pomodoro408.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.api.ApiException;
import com.pomodoro408.api.ErrorCode;
import com.pomodoro408.domain.ReviewCardDto;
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
    private final ConcurrentHashMap<String, SuggestResponse> suggestionCache = new ConcurrentHashMap<>();

    public CardQaService(ReviewCardService reviewCards, DeepSeekClient deepSeek, ObjectMapper objectMapper) {
        this.reviewCards = reviewCards;
        this.deepSeek = deepSeek;
        this.objectMapper = objectMapper;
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
        String cacheKey = cardId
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
        return new AskResponse(result.answer(), result.model());
    }

    public SseEmitter askStream(String cardId, AskRequest request) {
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
        sb.append("你是计算机 408 考研辅导助教。用户正在手机上复习一张知识卡片，请严格围绕当前卡片内容，用清晰、直观、图文并茂的中文解答。\n");
        sb.append("排版与配图规范（客户端会原生渲染 SVG 矢量图解、表格与高亮卡片）：\n");
        sb.append("1. 开头用 `> **核心结论**：...` 一两句话直击答案，避免客套；分步骤讲解时用 `## 第一步：...` 这类清晰小标题。\n");
        sb.append("2. **核心配图（强烈推荐，对标教学级直观图解）**：只要涉及原理推导、码片/内积计算、协议交互、帧/包结构、分层架构、数据结构形态、状态转换或对比展示，请务必插入 1 张精美的 ` ```svg ` 矢量图解：\n");
        sb.append("   - 画布统一 `<svg viewBox=\"0 0 360 H\" xmlns=\"http://www.w3.org/2000/svg\">`（H 按内容紧凑设定，通常 160~260），不要画外层背景框；\n");
        sb.append("   - 在 `<svg>` 内首行放 `<title>一句简短图注</title>`，客户端会自动显示在卡片左上角；\n");
        sb.append("   - 构图原则：每行元素留足间距（左右边距 ≥ 16px，块间距 ≥ 10px），用圆角色块（`rx=\"10\"`）承载关键值/模块，箭头用 `<marker>` 或简洁线段，每个文字用 `text-anchor=\"middle\"` 居中对齐色块中心，严禁文字重叠或超出 `viewBox`；\n");
        sb.append("   - 颜色必须使用自适应 CSS 变量（禁止写死纯黑/纯白）：\n");
        sb.append("     正文 `var(--fg)`、辅文 `var(--muted)`、线条 `var(--stroke)`；\n");
        sb.append("     蓝色块 `fill=\"var(--accent-bg)\"` 配字 `fill=\"var(--accent)\"`；\n");
        sb.append("     绿色块 `fill=\"var(--green-bg)\"` 配字 `fill=\"var(--green)\"`；\n");
        sb.append("     琥珀块 `fill=\"var(--amber-bg)\"` 配字 `fill=\"var(--amber)\"`。\n");
        sb.append("   - 安全限制：仅用静态矢量元素（rect/circle/line/path/polygon/text/g/defs/marker），严禁 `<script>`、`<style>`、`<image>`、事件属性、`<foreignObject>` 或外部链接。\n");
        sb.append("3. 关键计算公式可用 ` ```math ` 单独成块展示，必须用纯文本与 Unicode 数学符号（如 `×`、`÷`、`≤`、`≥`、`∑`、`→`），严禁输出 `\\frac` 等原始 LaTeX 命令；多概念对比优先用紧凑 Markdown 表格（3~4 列以内）。\n");
        sb.append("4. 涉及 408 真题高频陷阱或易混点时，用 `> **408 避坑**：...` 单独点出。\n");
        sb.append("5. 禁止用简陋的字符画替代配图；文字精炼好读，适合手机竖屏阅读。\n\n");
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
