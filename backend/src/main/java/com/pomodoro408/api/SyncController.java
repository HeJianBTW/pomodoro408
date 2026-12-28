package com.pomodoro408.api;

import com.fasterxml.jackson.databind.JsonNode;
import com.pomodoro408.service.SyncEvents;
import jakarta.servlet.http.HttpServletResponse;
import java.io.IOException;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.service.SyncService;
import com.pomodoro408.service.SyncService.SyncRequest;
import com.pomodoro408.service.SyncService.SyncReviewCardItem;
import com.pomodoro408.service.SyncService.SyncResponse;
import com.pomodoro408.service.SyncService.SyncSessionItem;
import com.pomodoro408.service.SyncService.SyncTaskItem;
import java.util.ArrayList;
import java.util.List;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/sync")
public class SyncController {

    private final SyncService syncService;
    private final ObjectMapper objectMapper;

    private final SyncEvents events;

    public SyncController(SyncService syncService, ObjectMapper objectMapper, SyncEvents events) {
        this.events = events;
        this.syncService = syncService;
        this.objectMapper = objectMapper;
    }

    @GetMapping(value = "/events", produces = "text/event-stream")
    public SseEmitter events(HttpServletResponse response) throws IOException {
        response.setHeader("Cache-Control", "no-store");
        response.setHeader("X-Accel-Buffering", "no");
        return events.subscribe();
    }

    @PostMapping
    public SyncResponse sync(@RequestBody JsonNode body) {
        if (body == null || !body.isObject()) {
            throw ApiException.validation("Sync request body must be a JSON object");
        }
        JsonNode seqNode = body.get("lastSyncSeq");
        if (seqNode == null
                || !seqNode.isIntegralNumber()
                || !seqNode.canConvertToLong()
                || seqNode.asLong() < 0) {
            throw ApiException.validation("lastSyncSeq must be an integer >= 0");
        }
        long lastSyncSeq = seqNode.asLong();

        List<SyncTaskItem> tasks = parseItems(body.get("tasks"), "task", SyncTaskItem.class);
        List<SyncSessionItem> sessions = parseItems(body.get("sessions"), "session", SyncSessionItem.class);
        boolean hasReviewCards = body.has("reviewCards");
        JsonNode cardSeqNode = body.get("reviewCardsAfterSeq");
        if (hasReviewCards != (cardSeqNode != null)) {
            throw ApiException.validation("reviewCards and reviewCardsAfterSeq must be provided together");
        }
        List<SyncReviewCardItem> reviewCards = hasReviewCards
                ? parseItems(body.get("reviewCards"), "reviewCard", SyncReviewCardItem.class) : List.of();
        Long reviewCardsAfterSeq = null;
        if (cardSeqNode != null) {
            if (!cardSeqNode.isIntegralNumber() || !cardSeqNode.canConvertToLong() || cardSeqNode.asLong() < 0) {
                throw ApiException.validation("reviewCardsAfterSeq must be an integer >= 0");
            }
            reviewCardsAfterSeq = cardSeqNode.asLong();
        }
        boolean autoGenerateCards = true;
        JsonNode autoGenNode = body.get("autoGenerateCards");
        if (autoGenNode != null && !autoGenNode.isNull()) {
            if (!autoGenNode.isBoolean()) {
                throw ApiException.validation("autoGenerateCards must be a boolean");
            }
            autoGenerateCards = autoGenNode.asBoolean();
        }
        return syncService.sync(
                new SyncRequest(lastSyncSeq, tasks, sessions, reviewCardsAfterSeq, reviewCards, autoGenerateCards));
    }

    private <T> List<T> parseItems(JsonNode arrayNode, String entityType, Class<T> itemType) {
        if (arrayNode == null || arrayNode.isNull()) {
            return List.of();
        }
        if (!arrayNode.isArray()) {
            throw ApiException.validation(entityType + "s must be a JSON array");
        }
        List<T> result = new ArrayList<>(arrayNode.size());
        for (JsonNode itemNode : arrayNode) {
            String rawId = (itemNode != null && itemNode.isObject() && itemNode.path("id").isTextual())
                    ? itemNode.path("id").asText()
                    : "";
            if (itemNode == null || !itemNode.isObject()) {
                throw ApiException.syncItemError(entityType, rawId, "Item must be a JSON object");
            }
            try {
                result.add(objectMapper.treeToValue(itemNode, itemType));
            } catch (Exception ex) {
                throw ApiException.syncItemError(entityType, rawId, "Invalid " + entityType + " field: " + ex.getMessage());
            }
        }
        return result;
    }
}
