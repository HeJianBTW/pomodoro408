package com.pomodoro408.api;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.service.SyncService;
import com.pomodoro408.service.SyncService.SyncRequest;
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

    public SyncController(SyncService syncService, ObjectMapper objectMapper) {
        this.syncService = syncService;
        this.objectMapper = objectMapper;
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
        return syncService.sync(new SyncRequest(lastSyncSeq, tasks, sessions));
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
