package com.pomodoro408.service;

import com.pomodoro408.config.AppProperties;
import com.pomodoro408.domain.DomainValidator;
import com.pomodoro408.domain.ReviewCardDto;
import com.pomodoro408.domain.StudySessionDto;
import com.pomodoro408.repository.ReviewCardRepository;
import com.pomodoro408.repository.StudySessionRepository;
import com.pomodoro408.service.DeepSeekClient.ChatMessage;
import com.pomodoro408.service.ReviewCardService.CreateCard;
import jakarta.annotation.PreDestroy;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.Optional;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

/**
 * Asynchronously generates a self-contained visual review card via DeepSeek
 * when a study session with a non-empty summary note is synced and auto-generation is enabled.
 */
@Service
public class AutoReviewCardService {

    private static final Logger log = LoggerFactory.getLogger(AutoReviewCardService.class);

    private static final Pattern CODE_FENCE_HTML =
            Pattern.compile("^```(?:html|HTML)?\\s*\\n([\\s\\S]*?)\\n```\\s*$");
    private static final Pattern H1_PATTERN =
            Pattern.compile("<h1[^>]*>([\\s\\S]*?)</h1>", Pattern.CASE_INSENSITIVE);
    private static final Pattern HTML_TAG_PATTERN = Pattern.compile("<[^>]+>");
    private static final Pattern SCRIPT_PATTERN =
            Pattern.compile("<script\\b[^>]*>[\\s\\S]*?</script>", Pattern.CASE_INSENSITIVE);

    private static final String MOBILE_SAFETY_CSS = """
            <style id="sumi-mobile-safety">
            *, *::before, *::after { box-sizing: border-box; }
            html, body { max-width: 100%; overflow-x: hidden; -webkit-text-size-adjust: 100%; }
            img, svg { max-width: 100%; height: auto; display: block; }
            table { width: 100%; border-collapse: collapse; }
            th, td { vertical-align: top; }
            th:first-child, td:first-child { white-space: nowrap; }
            .tag, [class*="badge"], [class*="chip"], [class*="pill"] { white-space: nowrap; }
            [data-table-scroll] { width: 100%; overflow-x: auto; -webkit-overflow-scrolling: touch; }
            [data-table-scroll] table { min-width: 460px; }
            .hero, [class*="hero"] { min-height: auto !important; height: auto !important; }
            button, a { min-height: 44px; }
            @media (max-width: 600px) {
              [class*="grid"]:not([data-keep-columns]),
              [class*="split"]:not([data-keep-columns]),
              [class*="cols"]:not([data-keep-columns]),
              [data-grid]:not([data-keep-columns]) {
                grid-template-columns: 1fr !important;
                flex-direction: column !important;
              }
              [data-keep-columns] > :last-child:nth-child(odd),
              [class*="grid"] > :only-child,
              [data-grid] > :only-child {
                grid-column: 1 / -1 !important;
              }
              [class*="flow"]:not([data-keep-row]),
              [class*="chain"]:not([data-keep-row]),
              [class*="timeline"]:not([data-keep-row]) {
                flex-direction: column !important;
                align-items: stretch !important;
              }
              [class*="flow"]:not([data-keep-row]) [class*="arrow"],
              [class*="chain"]:not([data-keep-row]) [class*="arrow"] {
                transform: rotate(90deg);
                align-self: center;
              }
            }
            @media (prefers-reduced-motion: reduce) {
              *, *::before, *::after { animation: none !important; transition: none !important; }
            }
            </style>
            """;

    private static final String SYSTEM_PROMPT = """
            你是 Sumi（专注与 408 考研复习 App）的资深视觉复习卡片设计师。
            根据用户的专注科目、主题和学习总结，生成一张可直接渲染在移动端 WKWebView 中的完整自包含 HTML 复习卡片。

            严格规范：
            1. 仅输出完整 HTML 文档（以 <!doctype html> 开头），不要输出任何 Markdown 代码块围栏或额外说明。
            2. 严禁使用 <script>、外部字体、外部图片或任何网络链接；所有配图均用内联 <svg> 或纯 CSS 视觉组件。
            3. 在 <head> 中声明 <meta name="design-direction" content="一句话定调本卡视觉结构与重点">。
            4. 视觉风格遵循 Sumi Monolith（使用 :root CSS 变量，深浅色自动适配）：
               - 默认深色：--bg:#111214; --card:#1B1C20; --ink:#EDF1F6; --muted:#9AA3B0; --accent:#A8C9E8; --mint:#7AD9B3; --amber:#E8C59A; --line:rgba(255,255,255,0.08);
               - @media (prefers-color-scheme: light)：--bg:#F6F6F7; --card:#FFFFFF; --ink:#1A1D21; --muted:#5E6672; --accent:#4B7BA8; --mint:#2E8A6A; --amber:#B27836; --line:rgba(0,0,0,0.08);
               - 必须用 `<main>...</main>` 包裹全部正文内容（iOS 容器会强制清空 `body` padding，并由 `main` 提供左右留白与底部避让）；不要写 `100vh`。
            5. 内联 SVG 画框硬约束（确保手机不翻车，图元自由发挥）：
               - 每卡控制 1~2 张精炼 SVG；图标题写在 SVG 外的 HTML 中，SVG 内不画顶部大标题。
               - 统一使用 viewBox="0 0 380 <高度>"，文字统一 font-size="13"；所有图元与文字必须落在 x∈[14, 366] 安全区内，靠右注释用 x="366" text-anchor="end"，严禁贴近右边界 380 裁切。
               - 凡位于 <rect>/<circle> 内的 <text>，必须写 text-anchor="middle" dominant-baseline="central" 并填几何中心坐标，禁止手算偏移。
               - 仅使用基础几何图元（<rect rx>、<circle>、<line>、简单折线 <path>），SVG 内禁止写死黑白颜色，统一用 .fk-ink / .fk-card / .fk-accent / .fk-mint / .fk-amber / .sk-line / .sk-accent 类映射到 :root CSS 变量。
               - 每个 <figure> 必须携带 data-visual-relation="表达的对比/因果/机制关系" 与 data-visual-source="对应用户总结的关键原句"，杜绝无意义装饰画。
            6. 防幻觉与内容质量：
               - 顶部放科目小徽章（如「计网 · 物理层」），紧跟精准 <h1> 核心标题（≤ 24 字）与一句导语。
               - 用 2~3 个结构化视觉模块把总结讲透（表格列数控制在 3 列以内优先，超过 3 列时包在 `<div data-table-scroll>` 内且首列保持 `white-space: nowrap` 避免竖排折行），末尾附高亮「记忆口诀 / 易错点」卡。
               - 原文未给出精确数值时，改为无刻度定性对比，严禁脑补未提及的参数或数字；若笔记有存疑处明确标出。
            """;

    private final DeepSeekClient deepSeekClient;
    private final AppProperties appProperties;
    private final ReviewCardRepository reviewCardRepository;
    private final ReviewCardService reviewCardService;
    private final StudySessionRepository studySessionRepository;

    private final Set<String> inFlightSessionIds = ConcurrentHashMap.newKeySet();
    private final ExecutorService executor = Executors.newFixedThreadPool(2, r -> {
        Thread t = new Thread(r, "auto-review-card");
        t.setDaemon(true);
        return t;
    });

    public AutoReviewCardService(
            DeepSeekClient deepSeekClient,
            AppProperties appProperties,
            ReviewCardRepository reviewCardRepository,
            ReviewCardService reviewCardService,
            StudySessionRepository studySessionRepository) {
        this.deepSeekClient = deepSeekClient;
        this.appProperties = appProperties;
        this.reviewCardRepository = reviewCardRepository;
        this.reviewCardService = reviewCardService;
        this.studySessionRepository = studySessionRepository;
    }

    @PreDestroy
    public void shutdown() {
        executor.shutdownNow();
    }

    public boolean isEligibleForAutoGenerate(StudySessionDto session) {
        if (session == null || session.deletedAt() != null) {
            return false;
        }
        String note = session.note();
        if (note == null || note.trim().isEmpty()) {
            return false;
        }
        if (session.reviewHtml() != null && !session.reviewHtml().isBlank()) {
            return false;
        }
        return true;
    }

    private boolean isDeepSeekConfigured() {
        String key = appProperties.getDeepseek().getApiKey();
        return key != null && !key.isBlank();
    }

    public void enqueueIfEligible(StudySessionDto session) {
        if (!isDeepSeekConfigured()) {
            return;
        }
        if (!isEligibleForAutoGenerate(session)) {
            return;
        }
        String sessionId = session.id();
        if (!inFlightSessionIds.add(sessionId)) {
            return;
        }
        executor.submit(() -> {
            try {
                generateNowIfEligible(sessionId);
            } catch (Exception ex) {
                log.warn("Auto review card generation failed for session {}: {}", sessionId, ex.getMessage());
            } finally {
                inFlightSessionIds.remove(sessionId);
            }
        });
    }

    public Optional<ReviewCardDto> generateNowIfEligible(String sessionId) {
        if (!isDeepSeekConfigured()) {
            return Optional.empty();
        }
        Optional<StudySessionDto> latestOpt = studySessionRepository.findActiveById(sessionId);
        if (latestOpt.isEmpty()) {
            return Optional.empty();
        }
        StudySessionDto session = latestOpt.get();
        if (!isEligibleForAutoGenerate(session)) {
            return Optional.empty();
        }
        if (reviewCardRepository.findBySource(sessionId).isPresent()) {
            return Optional.empty();
        }

        String userPrompt = buildUserPrompt(session);
        DeepSeekClient.ChatResult result = deepSeekClient.complete(List.of(
                new ChatMessage("system", SYSTEM_PROMPT),
                new ChatMessage("user", userPrompt)));
        if (result == null || result.answer() == null || result.answer().isBlank()) {
            log.warn("Auto review card generation returned empty response for session {}", sessionId);
            return Optional.empty();
        }

        String html = sanitizeGeneratedHtml(result.answer());
        if (html == null || html.isBlank()) {
            log.warn("Auto review card generation produced invalid HTML for session {}", sessionId);
            return Optional.empty();
        }

        // Re-check idempotency right before persisting in case an MCP tool wrote a card meanwhile
        if (reviewCardRepository.findBySource(sessionId).isPresent()) {
            return Optional.empty();
        }

        String title = extractTitle(html, session);
        ReviewCardDto created = reviewCardService.create(new CreateCard(
                null,
                session.id(),
                session.subject(),
                session.topicTag(),
                title,
                session.note(),
                html));
        log.info("Auto-generated review card id={} for session={} title={}", created.id(), sessionId, title);
        return Optional.of(created);
    }

    private String buildUserPrompt(StudySessionDto session) {
        String topic = (session.topicTag() != null && !session.topicTag().isBlank())
                ? session.topicTag().trim()
                : session.subject().name();
        int minutes = Math.max(1, session.actualSeconds() / 60);
        return "科目：" + session.subject().name() + "\n"
                + "任务/主题：" + topic + "\n"
                + "专注时长：" + minutes + " 分钟\n"
                + "用户学习总结：\n" + session.note().trim();
    }

    static String sanitizeGeneratedHtml(String raw) {
        if (raw == null) {
            return null;
        }
        String trimmed = raw.trim();
        Matcher fenceMatcher = CODE_FENCE_HTML.matcher(trimmed);
        if (fenceMatcher.matches()) {
            trimmed = fenceMatcher.group(1).trim();
        }
        trimmed = SCRIPT_PATTERN.matcher(trimmed).replaceAll("");
        if (!trimmed.toLowerCase().contains("<html") && !trimmed.toLowerCase().contains("<body")
                && !trimmed.toLowerCase().contains("<h1")) {
            return null;
        }
        trimmed = injectMobileSafetyCss(trimmed);
        trimmed = ensureMainWrapper(trimmed);
        if (trimmed.getBytes(StandardCharsets.UTF_8).length > DomainValidator.MAX_REVIEW_HTML_BYTES) {
            return null;
        }
        return trimmed;
    }

    static String injectMobileSafetyCss(String html) {
        if (html == null || html.contains("id=\"sumi-mobile-safety\"")) {
            return html;
        }
        String lower = html.toLowerCase();
        int headClose = lower.indexOf("</head>");
        if (headClose >= 0) {
            return html.substring(0, headClose) + "\n" + MOBILE_SAFETY_CSS + html.substring(headClose);
        }
        int bodyOpen = lower.indexOf("<body");
        if (bodyOpen >= 0) {
            return html.substring(0, bodyOpen) + "<head>\n" + MOBILE_SAFETY_CSS + "</head>\n" + html.substring(bodyOpen);
        }
        return MOBILE_SAFETY_CSS + "\n" + html;
    }

    static String ensureMainWrapper(String html) {
        if (html == null) {
            return null;
        }
        String lower = html.toLowerCase();
        if (lower.contains("<main")) {
            return html;
        }
        int bodyStart = lower.indexOf("<body");
        if (bodyStart < 0) {
            return html;
        }
        int bodyTagEnd = html.indexOf('>', bodyStart);
        int bodyClose = lower.lastIndexOf("</body>");
        if (bodyTagEnd < 0 || bodyClose <= bodyTagEnd) {
            return html;
        }
        return html.substring(0, bodyTagEnd + 1)
                + "\n<main>\n"
                + html.substring(bodyTagEnd + 1, bodyClose)
                + "\n</main>\n"
                + html.substring(bodyClose);
    }

    static String extractTitle(String html, StudySessionDto session) {
        Matcher m = H1_PATTERN.matcher(html);
        if (m.find()) {
            String plain = HTML_TAG_PATTERN.matcher(m.group(1)).replaceAll("")
                    .replace("&amp;", "&")
                    .replace("&lt;", "<")
                    .replace("&gt;", ">")
                    .replace("&nbsp;", " ")
                    .replaceAll("\\s+", " ")
                    .trim();
            if (!plain.isEmpty()) {
                return plain.length() > 120 ? plain.substring(0, 120) : plain;
            }
        }
        if (session.topicTag() != null && !session.topicTag().isBlank()) {
            String tag = session.topicTag().trim();
            return tag.length() > 120 ? tag.substring(0, 120) : tag;
        }
        return session.subject().name() + " 复习卡片";
    }
}
