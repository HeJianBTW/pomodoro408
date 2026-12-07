package com.pomodoro408.config;

import jakarta.annotation.PostConstruct;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.context.EnvironmentAware;
import org.springframework.core.env.Environment;
import org.springframework.core.env.Profiles;

@ConfigurationProperties(prefix = "app")
public class AppProperties implements EnvironmentAware {

    private String apiToken = "";
    private DeepSeekProperties deepseek = new DeepSeekProperties();
    private Environment environment;

    public String getApiToken() {
        return apiToken;
    }

    public void setApiToken(String apiToken) {
        this.apiToken = apiToken == null ? "" : apiToken;
    }

    public DeepSeekProperties getDeepseek() {
        return deepseek;
    }

    public void setDeepseek(DeepSeekProperties deepseek) {
        this.deepseek = deepseek == null ? new DeepSeekProperties() : deepseek;
    }

    public static class DeepSeekProperties {
        private String apiKey = "";
        private String baseUrl = "https://api.deepseek.com";
        private String model = "deepseek-chat";
        private int timeoutSeconds = 45;

        public String getApiKey() {
            return apiKey;
        }

        public void setApiKey(String apiKey) {
            this.apiKey = apiKey == null ? "" : apiKey.trim();
        }

        public String getBaseUrl() {
            return baseUrl;
        }

        public void setBaseUrl(String baseUrl) {
            this.baseUrl = (baseUrl == null || baseUrl.isBlank())
                    ? "https://api.deepseek.com"
                    : baseUrl.trim().replaceAll("/+$", "");
        }

        public String getModel() {
            return model;
        }

        public void setModel(String model) {
            this.model = (model == null || model.isBlank()) ? "deepseek-chat" : model.trim();
        }

        public int getTimeoutSeconds() {
            return timeoutSeconds;
        }

        public void setTimeoutSeconds(int timeoutSeconds) {
            this.timeoutSeconds = Math.max(5, Math.min(120, timeoutSeconds));
        }
    }

    @Override
    public void setEnvironment(Environment environment) {
        this.environment = environment;
    }

    @PostConstruct
    public void validate() {
        if (environment != null
                && !environment.acceptsProfiles(Profiles.of("test"))
                && apiToken.isBlank()) {
            throw new IllegalStateException("APP_API_TOKEN must be configured outside the test profile");
        }
    }
}
