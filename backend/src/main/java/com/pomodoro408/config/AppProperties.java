package com.pomodoro408.config;

import jakarta.annotation.PostConstruct;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.context.EnvironmentAware;
import org.springframework.core.env.Environment;
import org.springframework.core.env.Profiles;

@ConfigurationProperties(prefix = "app")
public class AppProperties implements EnvironmentAware {

    private String apiToken = "";
    private Environment environment;

    public String getApiToken() {
        return apiToken;
    }

    public void setApiToken(String apiToken) {
        this.apiToken = apiToken == null ? "" : apiToken;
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
