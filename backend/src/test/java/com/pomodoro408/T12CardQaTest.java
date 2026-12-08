package com.pomodoro408;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.Mockito.doAnswer;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.api.ApiException;
import com.pomodoro408.api.ErrorCode;
import com.pomodoro408.config.AppProperties;
import com.pomodoro408.service.DeepSeekClient;
import com.pomodoro408.service.DeepSeekClient.ChatMessage;
import com.pomodoro408.service.DeepSeekClient.ChatResult;
import com.pomodoro408.service.HttpDeepSeekClient;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.mockito.ArgumentCaptor;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.web.server.LocalServerPort;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.springframework.test.context.bean.override.mockito.MockitoBean;

@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
@ActiveProfiles("test")
class T12CardQaTest {

    @TempDir
    static Path tempDir;

    @DynamicPropertySource
    static void registerProps(DynamicPropertyRegistry registry) {
        registry.add("spring.datasource.url", () -> "jdbc:sqlite:" + tempDir.resolve("t12.db"));
    }

    @LocalServerPort
    private int port;

    @Autowired
    private ObjectMapper objectMapper;

    @MockitoBean
    private DeepSeekClient deepSeekClient;

    private final HttpClient httpClient = HttpClient.newHttpClient();

    private HttpResponse<String> post(String path, Object body) throws Exception {
        String json = objectMapper.writeValueAsString(body);
        HttpRequest request = HttpRequest.newBuilder()
                .uri(URI.create("http://localhost:" + port + path))
                .header("Authorization", "Bearer test-secret-token")
                .header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(json))
                .build();
        return httpClient.send(request, HttpResponse.BodyHandlers.ofString());
    }

    @Test
    @SuppressWarnings("unchecked")
    void askAgainstSavedCardInjectsVisibleHtmlAndHistory() throws Exception {
        HttpResponse<String> createRes = post("/api/v1/review-cards", Map.of(
                "subject", "CN",
                "title", "TCP 拥塞控制",
                "reviewHtml", "<html><head><style>.x{color:red}</style></head><body><h1>慢开始与快恢复</h1><p>收到三个重复 ACK 时 ssthresh 减半。</p></body></html>"
        ));
        assertThat(createRes.statusCode()).isEqualTo(201);
        String cardId = objectMapper.readTree(createRes.body()).get("id").asText();

        when(deepSeekClient.complete(anyList()))
                .thenReturn(new ChatResult("因为收到 3 个重复 ACK 说明网络仍有传输能力，无需退回 1。", "deepseek-chat"));

        HttpResponse<String> askRes = post("/api/v1/review-cards/" + cardId + "/ask", Map.of(
                "question", "为什么快恢复不把 cwnd 降到 1？",
                "history", List.of(
                        Map.of("role", "user", "content", "什么是慢开始？"),
                        Map.of("role", "assistant", "content", "指数增长探测可用带宽。")
                )
        ));
        assertThat(askRes.statusCode()).isEqualTo(200);
        JsonNode json = objectMapper.readTree(askRes.body());
        assertThat(json.get("answer").asText()).contains("3 个重复 ACK");
        assertThat(json.get("model").asText()).isEqualTo("deepseek-chat");

        ArgumentCaptor<List<ChatMessage>> captor = ArgumentCaptor.forClass(List.class);
        verify(deepSeekClient).complete(captor.capture());
        List<ChatMessage> sent = captor.getValue();
        assertThat(sent).hasSize(4);
        assertThat(sent.get(0).role()).isEqualTo("system");
        assertThat(sent.get(0).content()).contains("TCP 拥塞控制").contains("慢开始与快恢复").doesNotContain("color:red");
        assertThat(sent.get(3).content()).isEqualTo("为什么快恢复不把 cwnd 降到 1？");
    }

    @Test
    void askValidatesBlankQuestionAndSupportsLocalFallbackCard() throws Exception {
        String missingId = UUID.randomUUID().toString();
        HttpResponse<String> blankRes = post("/api/v1/review-cards/" + missingId + "/ask", Map.of("question", "   "));
        assertThat(blankRes.statusCode()).isEqualTo(400);

        HttpResponse<String> notFoundRes = post("/api/v1/review-cards/" + missingId + "/ask", Map.of("question", "这是什么？"));
        assertThat(notFoundRes.statusCode()).isEqualTo(404);

        when(deepSeekClient.complete(anyList())).thenReturn(new ChatResult("曼彻斯特编码自带时钟同步。", "deepseek-chat"));
        HttpResponse<String> fallbackRes = post("/api/v1/review-cards/" + missingId + "/ask", Map.of(
                "question", "它的优点是什么？",
                "fallbackTitle", "曼彻斯特编码",
                "fallbackSubject", "CN",
                "fallbackContent", "<p>每个码元中间都有一次电平跳变。</p>"
        ));
        assertThat(fallbackRes.statusCode()).isEqualTo(200);
        assertThat(objectMapper.readTree(fallbackRes.body()).get("answer").asText()).contains("时钟同步");
    }

    @Test
    @SuppressWarnings("unchecked")
    void askStreamEmitsSseDeltasAndDoneEvent() throws Exception {
        String cardId = UUID.randomUUID().toString();
        doAnswer(invocation -> {
            java.util.function.Consumer<String> onDelta = invocation.getArgument(1);
            onDelta.accept("**慢开始**");
            onDelta.accept("每经过一个 RTT 翻倍。");
            return null;
        }).when(deepSeekClient).stream(anyList(), any());

        HttpResponse<String> res = post("/api/v1/review-cards/" + cardId + "/ask/stream", Map.of(
                "question", "什么是慢开始？",
                "fallbackTitle", "TCP 拥塞控制",
                "fallbackSubject", "CN",
                "fallbackContent", "<p>cwnd 指数增长</p>"
        ));
        assertThat(res.statusCode()).isEqualTo(200);
        assertThat(res.headers().firstValue("content-type").orElse("")).contains("text/event-stream");
        assertThat(res.body()).contains("event:delta").contains("**慢开始**").contains("每经过一个 RTT 翻倍。").contains("event:done");
    }

    @Test
    void suggestQuestionsUsesLlmAndCachesPerCardContent() throws Exception {
        HttpResponse<String> createRes = post("/api/v1/review-cards", Map.of(
                "subject", "CN",
                "title", "多路复用与互连设备",
                "reviewHtml", "<body><h1>多路复用、带通调制与互连设备</h1><p>FDM、TDM、STDM、WDM、CDM 区分，集线器与中继器工作在物理层。</p></body>"
        ));
        assertThat(createRes.statusCode()).isEqualTo(201);
        String cardId = objectMapper.readTree(createRes.body()).get("id").asText();

        when(deepSeekClient.complete(anyList())).thenReturn(new ChatResult(
                "[\"TDM 和 STDM 在时隙分配上差在哪？\",\"CDM 码片正交怎么算内积？\",\"集线器为什么不能隔离冲突域？\"]",
                "deepseek-chat"
        ));

        HttpResponse<String> first = post("/api/v1/review-cards/" + cardId + "/suggested-questions", Map.of());
        assertThat(first.statusCode()).isEqualTo(200);
        JsonNode json = objectMapper.readTree(first.body());
        assertThat(json.get("questions")).hasSize(3);
        assertThat(json.get("questions").get(0).asText()).contains("STDM");

        HttpResponse<String> second = post("/api/v1/review-cards/" + cardId + "/suggested-questions", Map.of());
        assertThat(second.statusCode()).isEqualTo(200);
        verify(deepSeekClient, org.mockito.Mockito.times(1)).complete(anyList());

        // Invalid non-string/too-few LLM output should return 502 instead of caching garbage.
        String otherId = UUID.randomUUID().toString();
        when(deepSeekClient.complete(anyList())).thenReturn(new ChatResult("[123, true, \"仅一条\"]", "deepseek-chat"));
        HttpResponse<String> badRes = post("/api/v1/review-cards/" + otherId + "/suggested-questions", Map.of(
                "fallbackTitle", "测试卡",
                "fallbackSubject", "OS",
                "fallbackContent", "页表与快表"
        ));
        assertThat(badRes.statusCode()).isEqualTo(502);
    }

    @Test
    void httpClientRejectsWhenApiKeyNotConfigured() {
        AppProperties props = new AppProperties();
        HttpDeepSeekClient client = new HttpDeepSeekClient(props, objectMapper);
        assertThatThrownBy(() -> client.complete(List.of(new ChatMessage("user", "hi"))))
                .isInstanceOf(ApiException.class)
                .satisfies(ex -> assertThat(((ApiException) ex).getCode()).isEqualTo(ErrorCode.AI_NOT_CONFIGURED));
    }
}
