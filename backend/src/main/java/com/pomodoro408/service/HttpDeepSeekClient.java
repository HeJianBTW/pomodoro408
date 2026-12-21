package com.pomodoro408.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.api.ApiException;
import com.pomodoro408.api.ErrorCode;
import com.pomodoro408.config.AppProperties;
import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;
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
    private final ObjectMapper objectMapper;

    public HttpDeepSeekClient(AppProperties properties, ObjectMapper objectMapper) {
        this.properties = properties;
        this.objectMapper = objectMapper;
    }

    @Override
    public ChatResult complete(List<ChatMessage> messages) {
        return executeComplete(messages, 1400, false, false);
    }

    @Override
    public ChatResult completeJson(List<ChatMessage> messages, int maxTokens) {
        int clampedTokens = Math.max(512, Math.min(8192, maxTokens));
        return executeComplete(messages, clampedTokens, true, false);
    }

    @Override
    public ChatResult analyzeNote(List<ChatMessage> messages) {
        return executeComplete(messages, 16384, true, true);
    }

    @Override
    public ChatResult renderCard(List<ChatMessage> messages) {
        return executeComplete(messages, 49152, false, true);
    }

    @Override
    public ChatResult reviewCard(List<ChatMessage> messages) {
        return executeComplete(messages, 32768, true, true);
    }

    private ChatResult executeComplete(List<ChatMessage> messages, int maxTokens, boolean jsonObjectMode, boolean card) {
        AppProperties.DeepSeekProperties cfg = requireConfigured();

        Duration timeout = Duration.ofSeconds(card ? 240 : cfg.getTimeoutSeconds());
        HttpClient httpClient = HttpClient.newBuilder()
                .connectTimeout(Duration.ofSeconds(10))
                .build();
        JdkClientHttpRequestFactory factory = new JdkClientHttpRequestFactory(httpClient);
        factory.setReadTimeout(timeout);

        RestClient client = RestClient.builder()
                .baseUrl(cfg.getBaseUrl())
                .requestFactory(factory)
                .defaultHeader(HttpHeaders.AUTHORIZATION, "Bearer " + cfg.getApiKey())
                .defaultHeader(HttpHeaders.CONTENT_TYPE, MediaType.APPLICATION_JSON_VALUE)
                .build();

        String requestedModel = card ? "deepseek-reasoner" : cfg.getModel();
        Map<String, Object> payload = buildPayload(requestedModel, messages, false, maxTokens, jsonObjectMode);
        if (card) {
            payload.remove("temperature");
        }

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
            if (card && !"stop".equals(response.choices().get(0).finishReason())) {
                throw new ApiException(HttpStatus.BAD_GATEWAY, ErrorCode.AI_UPSTREAM_ERROR, "制卡响应未正常结束");
            }
            String answer = response.choices().get(0).message().content().trim();
            String model = (response.model() == null || response.model().isBlank())
                    ? requestedModel
                    : response.model();
            return new ChatResult(answer, model);
        } catch (ApiException e) {
            throw e;
        } catch (RestClientResponseException e) {
            throw mapUpstreamStatus(e.getStatusCode().value());
        } catch (Exception e) {
            log.warn("DeepSeek API request failed: {}", e.getClass().getSimpleName());
            throw new ApiException(
                    HttpStatus.BAD_GATEWAY,
                    ErrorCode.AI_UPSTREAM_ERROR,
                    "连接 DeepSeek 超时或失败，请稍后重试");
        }
    }

    @Override
    public void stream(List<ChatMessage> messages, Consumer<String> onDelta) {
        AppProperties.DeepSeekProperties cfg = requireConfigured();
        try {
            String bodyJson = objectMapper.writeValueAsString(buildPayload(cfg.getModel(), messages, true, 1400, false));
            HttpClient httpClient = HttpClient.newBuilder()
                    .connectTimeout(Duration.ofSeconds(10))
                    .build();
            HttpRequest request = HttpRequest.newBuilder()
                    .uri(URI.create(cfg.getBaseUrl() + "/chat/completions"))
                    .timeout(Duration.ofSeconds(cfg.getTimeoutSeconds()))
                    .header(HttpHeaders.AUTHORIZATION, "Bearer " + cfg.getApiKey())
                    .header(HttpHeaders.CONTENT_TYPE, MediaType.APPLICATION_JSON_VALUE)
                    .header(HttpHeaders.ACCEPT, MediaType.TEXT_EVENT_STREAM_VALUE)
                    .POST(HttpRequest.BodyPublishers.ofString(bodyJson, StandardCharsets.UTF_8))
                    .build();

            HttpResponse<InputStream> response = httpClient.send(request, HttpResponse.BodyHandlers.ofInputStream());
            if (response.statusCode() < 200 || response.statusCode() >= 300) {
                try (InputStream ignored = response.body()) {
                    throw mapUpstreamStatus(response.statusCode());
                }
            }

            try (BufferedReader reader = new BufferedReader(
                    new InputStreamReader(response.body(), StandardCharsets.UTF_8))) {
                String line;
                while ((line = reader.readLine()) != null) {
                    if (!line.startsWith("data:")) {
                        continue;
                    }
                    String data = line.substring(5).trim();
                    if (data.isEmpty()) {
                        continue;
                    }
                    if ("[DONE]".equals(data)) {
                        break;
                    }
                    JsonNode root = objectMapper.readTree(data);
                    JsonNode choices = root.path("choices");
                    if (choices.isArray() && !choices.isEmpty()) {
                        JsonNode deltaNode = choices.get(0).path("delta").path("content");
                        if (deltaNode.isTextual()) {
                            String piece = deltaNode.asText();
                            if (!piece.isEmpty()) {
                                onDelta.accept(piece);
                            }
                        }
                    }
                }
            }
        } catch (ApiException e) {
            throw e;
        } catch (Exception e) {
            log.warn("DeepSeek stream failed: {}", e.getClass().getSimpleName());
            throw new ApiException(
                    HttpStatus.BAD_GATEWAY,
                    ErrorCode.AI_UPSTREAM_ERROR,
                    "连接 DeepSeek 流式输出中断，请稍后重试");
        }
    }

    @Override
    public ChatResult extractNotesFromImages(
            String systemPrompt, String userText, List<String> imageDataUrls, int maxTokens) {
        AppProperties.DeepSeekProperties cfg = requireConfigured();
        int clampedTokens = Math.max(512, Math.min(4096, maxTokens));

        java.util.ArrayList<Map<String, Object>> userContent = new java.util.ArrayList<>();
        userContent.add(Map.of("type", "text", "text", userText));
        for (String dataUrl : imageDataUrls) {
            userContent.add(Map.of("type", "image_url", "image_url", Map.of("url", dataUrl)));
        }

        java.util.LinkedHashMap<String, Object> payload = new java.util.LinkedHashMap<>();
        payload.put("model", "deepseek-flash");
        payload.put(
                "messages",
                List.of(
                        Map.of("role", "system", "content", systemPrompt),
                        Map.of("role", "user", "content", userContent)));
        payload.put("thinking", Map.of("type", "disabled"));
        payload.put("temperature", 0.2);
        payload.put("max_tokens", clampedTokens);
        payload.put("stream", false);

        Duration timeout = Duration.ofSeconds(Math.max(45, cfg.getTimeoutSeconds()));
        HttpClient httpClient = HttpClient.newBuilder()
                .connectTimeout(Duration.ofSeconds(10))
                .build();
        JdkClientHttpRequestFactory factory = new JdkClientHttpRequestFactory(httpClient);
        factory.setReadTimeout(timeout);

        RestClient client = RestClient.builder()
                .baseUrl(cfg.getBaseUrl())
                .requestFactory(factory)
                .defaultHeader(HttpHeaders.AUTHORIZATION, "Bearer " + cfg.getApiKey())
                .defaultHeader(HttpHeaders.CONTENT_TYPE, MediaType.APPLICATION_JSON_VALUE)
                .build();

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
                        "识图服务返回内容为空，请重试");
            }
            String answer = response.choices().get(0).message().content().trim();
            String model = (response.model() == null || response.model().isBlank())
                    ? "deepseek-flash"
                    : response.model();
            return new ChatResult(answer, model);
        } catch (ApiException e) {
            throw e;
        } catch (RestClientResponseException e) {
            throw mapUpstreamStatus(e.getStatusCode().value());
        } catch (Exception e) {
            log.warn("DeepSeek Vision request failed: {}", e.getClass().getSimpleName());
            throw new ApiException(
                    HttpStatus.BAD_GATEWAY,
                    ErrorCode.AI_UPSTREAM_ERROR,
                    "连接识图服务超时或失败，请稍后重试");
        }
    }

    private AppProperties.DeepSeekProperties requireConfigured() {
        AppProperties.DeepSeekProperties cfg = properties.getDeepseek();
        String apiKey = cfg.getApiKey();
        if (apiKey == null || apiKey.isBlank()) {
            throw new ApiException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    ErrorCode.AI_NOT_CONFIGURED,
                    "服务端尚未配置 DeepSeek API Key");
        }
        return cfg;
    }

    private Map<String, Object> buildPayload(
            String model, List<ChatMessage> messages, boolean stream, int maxTokens, boolean jsonObjectMode) {
        java.util.LinkedHashMap<String, Object> body = new java.util.LinkedHashMap<>();
        body.put("model", model);
        body.put(
                "messages",
                messages.stream()
                        .map(m -> Map.of("role", m.role(), "content", m.content()))
                        .toList());
        body.put("temperature", 0.4);
        body.put("max_tokens", maxTokens);
        body.put("stream", stream);
        if (jsonObjectMode) {
            body.put("response_format", Map.of("type", "json_object"));
        }
        return body;
    }

    private ApiException mapUpstreamStatus(int status) {
        log.warn("DeepSeek API error status={}", status);
        String hint = switch (status) {
            case 401 -> "DeepSeek API Key 无效或已过期";
            case 402 -> "DeepSeek 账户余额不足";
            case 429 -> "DeepSeek 请求过于频繁，请稍后再试";
            default -> "DeepSeek 服务暂时不可用（HTTP " + status + "）";
        };
        return new ApiException(HttpStatus.BAD_GATEWAY, ErrorCode.AI_UPSTREAM_ERROR, hint);
    }

    private record DeepSeekApiResponse(String model, List<Choice> choices) {
        private record Choice(Message message, @com.fasterxml.jackson.annotation.JsonProperty("finish_reason") String finishReason) {}
        private record Message(String role, String content) {}
    }
}
