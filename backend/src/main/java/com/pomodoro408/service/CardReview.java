package com.pomodoro408.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.pomodoro408.domain.DomainValidator;
import java.nio.charset.StandardCharsets;
import java.util.HashSet;
import java.util.TreeMap;
import java.util.regex.Pattern;
import org.springframework.web.util.HtmlUtils;

final class CardReview {
    private static final Pattern DISCLOSURE = Pattern.compile("(?i)<(?:details|summary)\\b");
    private static final String STYLE = """
            <style>
            #sumi-quiz{font-size:15px;line-height:1.65;margin-top:22px;text-align:left;overflow-wrap:anywhere}
            #sumi-quiz details{border-top:1px solid currentColor;border-color:color-mix(in srgb,currentColor 18%,transparent)}
            #sumi-quiz summary{display:grid;grid-template-columns:22px 1fr 14px;gap:8px;align-items:baseline;
              padding:16px 0;list-style:none;font-weight:600;cursor:pointer}
            #sumi-quiz summary::-webkit-details-marker{display:none}
            #sumi-quiz summary span{font-size:13px;font-variant-numeric:tabular-nums;color:var(--accent,currentColor)}
            #sumi-quiz summary::after{content:"+";color:var(--accent,currentColor);font-size:18px;line-height:1}
            #sumi-quiz details[open] summary::after{content:"−"}
            #sumi-quiz p{margin:0;padding:0 0 16px 30px;white-space:pre-wrap}
            </style>
            """;

    static String apply(String draft, JsonNode review) {
        if (review == null || !review.path("patches").isArray()) {
            throw new IllegalArgumentException("缺少 patches 数组");
        }
        var edits = new TreeMap<Integer, JsonNode>();
        for (var patch : review.path("patches")) {
            String old = patch.path("old").textValue();
            int start = old == null ? -1 : draft.indexOf(old);
            if (start < 0 || old.isBlank() || start != draft.lastIndexOf(old)
                    || !patch.path("new").isTextual() || edits.put(start, patch) != null) {
                throw new IllegalArgumentException("替换片段必须在原稿中唯一且逐字匹配");
            }
        }
        var updated = new StringBuilder();
        int cursor = 0;
        for (var edit : edits.entrySet()) {
            if (edit.getKey() < cursor) {
                throw new IllegalArgumentException("替换片段重叠");
            }
            updated.append(draft, cursor, edit.getKey()).append(edit.getValue().get("new").textValue());
            cursor = edit.getKey() + edit.getValue().get("old").textValue().length();
        }
        String body = updated.append(draft, cursor, draft.length()).toString();
        String html = AutoReviewCardService.sanitizeGeneratedHtml(body);
        if (html == null || DISCLOSURE.matcher(html).find()) {
            throw new IllegalArgumentException("正文不完整、包含不安全内容或多余折叠区");
        }
        int end = html.toLowerCase(java.util.Locale.ROOT).lastIndexOf("</main>");
        if (end < 0 || !review.path("quiz").isArray() || review.path("quiz").size() != 3) {
            throw new IllegalArgumentException("需要完整 main 和三道自测题");
        }
        var quiz = new StringBuilder("<section id=\"sumi-quiz\"><h2>合上笔记，试试这三题</h2>");
        var questions = new HashSet<String>();
        for (var item : review.path("quiz")) {
            String question = item.path("question").textValue();
            String answer = item.path("answer").textValue();
            if (question == null || question.isBlank() || !questions.add(question.strip())
                    || answer == null || answer.isBlank()) {
                throw new IllegalArgumentException("题目不得重复，题目与答案必须是非空文本");
            }
            quiz.append("<details name=\"patterns-quiz\"><summary><span>0").append(questions.size())
                    .append("</span>").append(HtmlUtils.htmlEscape(question.strip())).append("</summary><p>")
                    .append(HtmlUtils.htmlEscape(answer.strip())).append("</p></details>");
        }
        int head = html.indexOf("<style id=\"sumi-mobile-safety\">");
        if (head < 0 || head >= end) {
            throw new IllegalArgumentException("缺少有效的样式区");
        }
        String result = html.substring(0, head) + STYLE + html.substring(head, end)
                + quiz + "</section>" + html.substring(end);
        if (result.getBytes(StandardCharsets.UTF_8).length > DomainValidator.MAX_REVIEW_HTML_BYTES) {
            throw new IllegalArgumentException("成卡超过 512 KiB");
        }
        return result;
    }
}
