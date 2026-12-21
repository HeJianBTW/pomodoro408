package com.pomodoro408.service;

import java.util.List;
import java.util.function.Consumer;

public interface DeepSeekClient {

    record ChatMessage(String role, String content) {}

    record ChatResult(String answer, String model) {}

    ChatResult complete(List<ChatMessage> messages);

    ChatResult analyzeNote(List<ChatMessage> messages);

    ChatResult renderCard(List<ChatMessage> messages);

    ChatResult reviewCard(List<ChatMessage> messages);

    default ChatResult completeJson(List<ChatMessage> messages, int maxTokens) {
        return complete(messages);
    }

    default ChatResult extractNotesFromImages(
            String systemPrompt, String userText, List<String> imageDataUrls, int maxTokens) {
        return complete(List.of(
                new ChatMessage("system", systemPrompt),
                new ChatMessage("user", userText)));
    }

    default void stream(List<ChatMessage> messages, Consumer<String> onDelta) {
        ChatResult result = complete(messages);
        if (result != null && result.answer() != null && !result.answer().isEmpty()) {
            onDelta.accept(result.answer());
        }
    }
}
