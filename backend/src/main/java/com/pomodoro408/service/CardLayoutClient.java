package com.pomodoro408.service;

import java.net.http.HttpClient;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.List;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.MediaType;
import org.springframework.http.client.JdkClientHttpRequestFactory;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;

@Component
public class CardLayoutClient {
    private final RestClient client;

    public CardLayoutClient(@Value("${app.layout-url}") String url) {
        var factory = new JdkClientHttpRequestFactory(
                HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(3)).build());
        factory.setReadTimeout(Duration.ofSeconds(50));
        client = RestClient.builder().baseUrl(url).requestFactory(factory).build();
    }

    private record Report(int checks, List<String> issues) {}

    public synchronized List<String> inspect(String html, boolean complete) {
        var report = client.post().uri(complete ? "/final" : "/draft")
                .contentType(new MediaType("text", "html", StandardCharsets.UTF_8))
                .body(html.getBytes(StandardCharsets.UTF_8)).retrieve().body(Report.class);
        if (report == null || report.checks() != 8 || report.issues() == null || report.issues().stream().anyMatch(s -> s == null || s.isBlank())) {
            throw new IllegalStateException("浏览器未完成八组排版检查");
        }
        return List.copyOf(report.issues());
    }
}
