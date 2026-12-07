package com.pomodoro408.service;

import com.pomodoro408.api.ApiException;
import com.pomodoro408.api.ErrorCode;
import com.pomodoro408.domain.ReviewCardDto;
import com.pomodoro408.service.DeepSeekClient.ChatMessage;
import com.pomodoro408.service.DeepSeekClient.ChatResult;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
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

    private static final Pattern STRIP_NON_VISIBLE =
            Pattern.compile("(?is)<(head|style|script)\\b[^>]*>.*?</\\1>");
    private static final Pattern BLOCK_BREAK =
            Pattern.compile("(?i)</?(p|div|br|li|h[1-6]|tr|td|th|section|article|pre|ul|ol)\\b[^>]*>");
    private static final Pattern HTML_TAG = Pattern.compile("<[^>]+>");
    private static final Pattern MULTI_NEWLINE = Pattern.compile("\\n{3,}");

    private final ReviewCardService reviewCards;
    private final DeepSeekClient deepSeek;

    public CardQaService(ReviewCardService reviewCards, DeepSeekClient deepSeek) {
        this.reviewCards = reviewCards;
        this.deepSeek = deepSeek;
    }

    public record HistoryItem(String role, String content) {}

    public record AskRequest(
            String question,
            List<HistoryItem> history,
            String fallbackTitle,
            String fallbackSubject,
            String fallbackContent) {}

    public record AskResponse(String answer, String model) {}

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
        sb.append("你是计算机 408 考研辅导助教。用户正在复习一张知识卡片，请严格围绕当前卡片内容用简洁、准确、易懂的中文解答问题。\n");
        sb.append("要求：\n");
        sb.append("1. 直接切中核心，先给结论再展开原理或举例，避免冗长客套。\n");
        sb.append("2. 涉及 408 真题高频易错点或概念辨析时，简明点出坑点。\n");
        sb.append("3. 排版清爽，善用短段和要点列表，适合手机阅读。\n\n");
        sb.append("【当前复习卡片】\n");
        sb.append("科目：").append(ctx.subject()).append("\n");
        sb.append("标题：").append(ctx.title()).append("\n");
        if (!ctx.body().isBlank()) {
            sb.append("内容：\n").append(ctx.body());
        }
        return sb.toString();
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
