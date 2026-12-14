package com.pomodoro408;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.api.ApiException;
import com.pomodoro408.config.AppProperties;
import com.pomodoro408.service.DeepSeekClient.ChatMessage;
import com.pomodoro408.service.HttpDeepSeekClient;
import com.sun.net.httpserver.HttpServer;
import java.net.InetSocketAddress;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import org.junit.jupiter.api.Test;

class CardGenerationHttpTest {
    @Test
    void reasoningIsLimitedToCardStagesAndTruncatedResponsesAreRejected() throws Exception {
        var mapper = new ObjectMapper();
        List<JsonNode> requests = new CopyOnWriteArrayList<>();
        var server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext("/chat/completions", exchange -> {
            try (exchange) {
                requests.add(mapper.readTree(exchange.getRequestBody()));
                String finish = requests.size() == 2 ? "length" : "stop";
                byte[] response = """
                        {"choices":[{"finish_reason":"%s","message":{"role":"assistant","content":"{}"}}]}
                        """.formatted(finish).getBytes(java.nio.charset.StandardCharsets.UTF_8);
                exchange.getResponseHeaders().set("Content-Type", "application/json");
                exchange.sendResponseHeaders(200, response.length);
                exchange.getResponseBody().write(response);
            }
        });
        server.start();
        try {
            var properties = new AppProperties();
            properties.getDeepseek().setApiKey("test-only");
            properties.getDeepseek().setBaseUrl("http://127.0.0.1:" + server.getAddress().getPort());
            properties.getDeepseek().setModel("configured-chat");
            var client = new HttpDeepSeekClient(properties, mapper);
            var messages = List.of(new ChatMessage("user", "CDMA"));
            client.analyzeNote(messages);
            assertThatThrownBy(() -> client.renderCard(messages)).isInstanceOf(ApiException.class)
                    .hasMessageContaining("未正常结束");
            client.reviewCard(messages);
            client.complete(messages);
            assertThat(requests).hasSize(4);
            for (var request : requests.subList(0, 3)) {
                assertThat(request.path("model").asText()).isEqualTo("deepseek-reasoner");
                assertThat(request.has("temperature")).isFalse();
                assertThat(request.path("stream").asBoolean()).isFalse();
            }
            assertThat(requests.get(0).at("/response_format/type").asText()).isEqualTo("json_object");
            assertThat(requests.get(0).path("max_tokens").asInt()).isEqualTo(16384);
            assertThat(requests.get(1).has("response_format")).isFalse();
            assertThat(requests.get(1).path("max_tokens").asInt()).isEqualTo(49152);
            assertThat(requests.get(3).path("model").asText()).isEqualTo("configured-chat");
            assertThat(requests.get(3).path("max_tokens").asInt()).isEqualTo(1400);
            assertThat(requests.get(2).at("/response_format/type").asText()).isEqualTo("json_object");
            assertThat(requests.get(2).path("max_tokens").asInt()).isEqualTo(32768);
        } finally {
            server.stop(0);
        }
    }
}
