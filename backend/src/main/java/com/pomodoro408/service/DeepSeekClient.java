package com.pomodoro408.service;

import java.util.List;

public interface DeepSeekClient {

    record ChatMessage(String role, String content) {}

    record ChatResult(String answer, String model) {}

    ChatResult complete(List<ChatMessage> messages);
}
