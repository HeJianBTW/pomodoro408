package com.pomodoro408.service;

import com.pomodoro408.security.UserContext;
import java.io.IOException;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.scheduling.annotation.EnableScheduling;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;

@Service
@EnableScheduling
public class SyncEvents {
    private static final Logger log = LoggerFactory.getLogger(SyncEvents.class);
    private final Map<SseEmitter, String> clients = new ConcurrentHashMap<>();

    public SseEmitter subscribe() throws IOException {
        var client = new SseEmitter(600_000L);
        client.onCompletion(() -> clients.remove(client));
        client.onTimeout(() -> {
            clients.remove(client);
            client.complete();
        });
        client.onError(error -> clients.remove(client));
        clients.put(client, UserContext.currentUserId());
        try {
            client.send(SseEmitter.event().data("ready"));
        } catch (IOException | IllegalStateException ex) {
            clients.remove(client);
            throw ex;
        }
        return client;
    }

    public void changed() {
        String owner = UserContext.currentUserId();
        clients.forEach((client, user) -> {
            if (owner.equals(user)) send(client, SseEmitter.event().data("changed"));
        });
    }

    @Scheduled(fixedDelay = 15000)
    public void heartbeat() {
        clients.keySet().forEach(client -> send(client, SseEmitter.event().comment("keepalive")));
    }

    private void send(SseEmitter client, SseEmitter.SseEventBuilder event) {
        try {
            client.send(event);
        } catch (IOException | IllegalStateException ex) {
            clients.remove(client);
            log.debug("Sync event stream disconnected", ex);
        }
    }
}
