package com.pomodoro408;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.ArgumentMatchers.argThat;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import com.pomodoro408.config.AppProperties;
import com.pomodoro408.domain.ReviewCardDto;
import com.pomodoro408.domain.SessionMode;
import com.pomodoro408.domain.SessionSource;
import com.pomodoro408.domain.SessionStatus;
import com.pomodoro408.domain.StudySessionDto;
import com.pomodoro408.domain.Subject;
import com.pomodoro408.domain.UtcTime;
import com.pomodoro408.repository.ReviewCardRepository;
import com.pomodoro408.repository.StudySessionRepository;
import com.pomodoro408.service.AutoReviewCardService;
import com.pomodoro408.service.DeepSeekClient;
import com.pomodoro408.service.DeepSeekClient.ChatResult;
import com.pomodoro408.service.SyncService;
import com.pomodoro408.service.SyncService.SyncRequest;
import com.pomodoro408.service.SyncService.SyncSessionItem;
import java.time.Instant;
import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.bean.override.mockito.MockitoBean;

@SpringBootTest(properties = "spring.datasource.url=jdbc:sqlite::memory:")
@ActiveProfiles("test")
class AutoReviewCardServiceTest {

    @Autowired
    private AutoReviewCardService autoReviewCardService;

    @Autowired
    private SyncService syncService;

    @Autowired
    private StudySessionRepository sessionRepository;

    @Autowired
    private ReviewCardRepository reviewCardRepository;

    @Autowired
    private AppProperties appProperties;

    @MockitoBean
    private DeepSeekClient deepSeekClient;

    @BeforeEach
    void setUp() {
        appProperties.getDeepseek().setApiKey("test-key-for-auto-card");
    }

    @Test
    void skipsWhenNoteIsBlankAndGeneratesIdempotentlyWhenNotePresent() {
        String emptySessionId = UUID.randomUUID().toString();
        String notedSessionId = UUID.randomUUID().toString();
        Instant now = Instant.now();
        String start = UtcTime.format(now.minusSeconds(1800));
        String end = UtcTime.format(now);

        syncService.sync(new SyncRequest(
                0L,
                List.of(),
                List.of(
                        sessionItem(emptySessionId, "   ", start, end),
                        sessionItem(notedSessionId, "TCP 慢开始与拥塞避免：ssthresh 减半，拥塞窗口线性增长", start, end)),
                0L,
                List.of(),
                false));

        assertThat(autoReviewCardService.generateNowIfEligible(emptySessionId)).isEmpty();
        verify(deepSeekClient, never()).analyzeNote(anyList());

        String generatedHtml = """
                这是复习卡
                ```html
                <!doctype html>
                <html><body>
                <h1>TCP 拥塞控制：慢开始与拥塞避免</h1>
                <p>核心要点</p>
                <script>alert(1)</script>
                </body></html>
                ```
                附加解说
                """;
        String note = "原始笔记：\nTCP 慢开始与拥塞避免：ssthresh 减半，拥塞窗口线性增长";
        String plan = "{\"重点\":\"慢开始\"}";
        when(deepSeekClient.analyzeNote(anyList())).thenReturn(new ChatResult(plan, "deepseek-reasoner"));
        when(deepSeekClient.renderCard(anyList())).thenReturn(new ChatResult(generatedHtml, "deepseek-reasoner"));

        Optional<ReviewCardDto> first = autoReviewCardService.generateNowIfEligible(notedSessionId);
        assertThat(first).isPresent();
        assertThat(first.get().title()).isEqualTo("TCP 拥塞控制：慢开始与拥塞避免");
        assertThat(first.get().sourceSessionId()).isEqualTo(notedSessionId);
        assertThat(first.get().reviewHtml()).doesNotContain("<script>");
        assertThat(first.get().reviewHtml()).contains("id=\"sumi-mobile-safety\"");
        assertThat(first.get().reviewHtml()).startsWith("<!doctype html>");

        // Second invocation is idempotent and does not invoke DeepSeek again
        Optional<ReviewCardDto> second = autoReviewCardService.generateNowIfEligible(notedSessionId);
        assertThat(second).isEmpty();
        verify(deepSeekClient, times(1)).analyzeNote(argThat(messages ->
                messages.size() == 2 && messages.get(1).content().equals(note)));
        verify(deepSeekClient, times(1)).renderCard(argThat(messages ->
                messages.size() == 2 && messages.get(1).content().equals(note + "\n\n教学分析：\n" + plan)));
        verify(deepSeekClient, never()).complete(anyList());
        assertThat(first.get().reviewHtml()).doesNotContain("460px", plan, "这是复习卡", "附加解说");

        // Session mirror is also updated
        StudySessionDto mirrored = sessionRepository.findById(notedSessionId).orElseThrow();
        assertThat(mirrored.reviewHtml()).contains("TCP 拥塞控制");
        assertThat(reviewCardRepository.findBySource(notedSessionId)).isPresent();
    }

    @Test
    void rejectsInvalidAnalysisAndIncompleteOrExternalCards() {
        String id = UUID.randomUUID().toString();
        Instant now = Instant.now();
        syncService.sync(new SyncRequest(0L, List.of(), List.of(sessionItem(id, "CDMA",
                UtcTime.format(now.minusSeconds(1800)), UtcTime.format(now))), 0L, List.of(), false));
        when(deepSeekClient.analyzeNote(anyList())).thenReturn(
                new ChatResult("{", "test"), new ChatResult("{}", "test"),
                new ChatResult("{\"a\":1} trailing", "test"), new ChatResult("{\"a\":1}", "test"));
        for (int i = 0; i < 3; i++) {
            assertThat(autoReviewCardService.generateNowIfEligible(id)).isEmpty();
        }
        verify(deepSeekClient, never()).renderCard(anyList());
        when(deepSeekClient.renderCard(anyList())).thenReturn(
                new ChatResult("<html><body><h1>未完成</h1>", "test"),
                new ChatResult("<html><body><img src='https://example.org'></body></html>", "test"));
        assertThat(autoReviewCardService.generateNowIfEligible(id)).isEmpty();
        assertThat(autoReviewCardService.generateNowIfEligible(id)).isEmpty();
        assertThat(reviewCardRepository.findBySource(id)).isEmpty();
        assertThat(sessionRepository.findById(id).orElseThrow().reviewHtml()).isNull();
    }

    @Test
    void discardsOutputWhenNoteChangedDuringRendering(@Autowired org.springframework.jdbc.core.simple.JdbcClient db) {
        String id = UUID.randomUUID().toString();
        Instant now = Instant.now();
        syncService.sync(new SyncRequest(0L, List.of(), List.of(sessionItem(id, "第一版",
                UtcTime.format(now.minusSeconds(1800)), UtcTime.format(now))), 0L, List.of(), false));
        when(deepSeekClient.analyzeNote(anyList())).thenReturn(new ChatResult("{\"目标\":\"测试\"}", "test"));
        when(deepSeekClient.renderCard(anyList())).thenAnswer(call -> {
            db.sql("UPDATE study_sessions SET note = '修订版' WHERE id = ?").param(id).update();
            return new ChatResult("<html><body><h1>旧笔记</h1></body></html>", "test");
        });
        assertThat(autoReviewCardService.generateNowIfEligible(id)).isEmpty();
        assertThat(reviewCardRepository.findBySource(id)).isEmpty();
        assertThat(sessionRepository.findById(id).orElseThrow().note()).isEqualTo("修订版");
    }

    private static SyncSessionItem sessionItem(String id, String note, String start, String end) {
        return new SyncSessionItem(
                id,
                Subject.CN,
                "计网",
                null,
                SessionMode.STOPWATCH,
                SessionStatus.COMPLETED,
                0,
                1800,
                start,
                end,
                null,
                note,
                SessionSource.IOS,
                end,
                end,
                null,
                null,
                null,
                0,
                null,
                0L);
    }
}
