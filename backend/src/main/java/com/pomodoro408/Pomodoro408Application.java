package com.pomodoro408;

import com.pomodoro408.config.AppProperties;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.context.properties.EnableConfigurationProperties;

@SpringBootApplication
@EnableConfigurationProperties(AppProperties.class)
public class Pomodoro408Application {

    public static void main(String[] args) {
        SpringApplication.run(Pomodoro408Application.class, args);
    }
}
