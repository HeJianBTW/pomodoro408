package com.pomodoro408.service;

import com.pomodoro408.api.ApiException;
import com.pomodoro408.api.ErrorCode;
import com.pomodoro408.config.AppProperties;
import java.net.http.HttpClient;
import java.time.Duration;
import java.util.List;
import java.util.Map;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.client.JdkClientHttpRequestFactory;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;
import org.springframework.web.client.RestClientResponseException;

@Component
public class HttpDeepSeekClient implements DeepSeekClient {
    private static final Logger log = LoggerFactory.getLogger(HttpDeepSeekClient.class);

    private final AppProperties properties;

    public HttpDeepSeekClient(AppProperties properties) {
        this.properties = properties;
    }

    @Override
    public ChatResult complete(List<ChatMessage> messages) {
        AppProperties.DeepSeekProperties cfg = properties.getDeepseek();
        String apiKey = cfg.getApiKey();
        if (apiKey == null || apiKey.isBlank()) {
            throw new ApiException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    ErrorCode.AI_NOT_CONFIGURED,
                    "服务端尚未配置 DeepSeek API Key");
        }

        Duration timeout = Duration.ofSeconds(cfg.getTimeoutSeconds());
        HttpClient httpClient = HttpClient.newBuilder()
                .connectTimeout(Duration.ofSeconds(10))
                .build();
        JdkClientHttpRequestFactory factory = new JdkClientHttpRequestFactory(httpClient);
        factory.setReadTimeout(timeout);

        RestClient client = RestClient.builder()
                .baseUrl(cfg.getBaseUrl())
                .requestFactory(factory)
                .defaultHeader(HttpHeaders.AUTHORIZATION, "Bearer " + apiKey)
                .defaultHeader(HttpHeaders.CONTENT_TYPE, MediaType.APPLICATION_JSON_VALUE)
                .build();

        Map<String, Object> payload = Map.of(
                "model", cfg.getModel(),
                "messages", messages.stream()
                        .map(m -> Map.of("role", m.role(), "content", m.content()))
                        .toList(),
                "temperature", 0.4,
                "max_tokens", 1200,
                "stream", false);

        try {
            DeepSeekApiResponse response = client.post()
                    .uri("/chat/completions")
                    .body(payload)
                    .retrieve()
                    .body(DeepSeekApiResponse.class);

            if (response == null
                    || response.choices() == null
                    || response.choices().isEmpty()
                    || response.choices().get(0).message() == null
                    || response.choices().get(0).message().content() == null
                    || response.choices().get(0).message().content().isBlank()) {
                throw new ApiException(
                        HttpStatus.BAD_GATEWAY,
                        ErrorCode.AI_UPSTREAM_ERROR,
                        "DeepSeek 返回内容为空，请稍后重试");
            }
            String answer = response.choices().get(0).message().content().trim();
            String model = (response.model() == null || response.model().isBlank())
                    ? cfg.getModel()
                    : response.model();
            return new ChatResult(answer, model);
        } catch (ApiException e) {
            throw e;
        } catch (RestClientResponseException e) {
            log.warn("DeepSeek API error status={}", e.getStatusCode().value());
            String hint = switch (e.getStatusCode().value()) {
                case 401 -> "DeepSeek API Key 无效或已过期";
                case 402 -> "DeepSeek 账户余额不足";
                case 429 -> "DeepSeek 请求过于频繁，请稍后再试";
                default -> "DeepSeek 服务暂时不可用（HTTP " + e.getStatusCode().value() + "）";
            };
            throw new ApiException(HttpStatus.BAD_GATEWAY, ErrorCode.AI_UPSTREAM_ERROR, hint);
        } catch (Exception e) {
            log.warn("DeepSeek API request failed: {}", e.getClass().getSimpleName());
            throw new ApiException(
                    HttpStatus.BAD_GATEWAY,
                    ErrorCode.AI_UPSTREAM_ERROR,
                    "连接 DeepSeek 超时或失败，请稍后重试");
        }
    }

    private record DeepSeekApiResponse(String model, List<Choice> choices) {
        private record Choice(Message message) {}
        private record Message(String role, String content) {}
    }
}
