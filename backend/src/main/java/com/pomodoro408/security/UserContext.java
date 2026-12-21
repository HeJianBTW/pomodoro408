package com.pomodoro408.security;

import java.util.function.Supplier;

public final class UserContext {
    public static final String OWNER_USER_ID = "owner";

    private static final ThreadLocal<String> CURRENT_USER = new ThreadLocal<>();

    private UserContext() {}

    public static String currentUserId() {
        String id = CURRENT_USER.get();
        return (id == null || id.isBlank()) ? OWNER_USER_ID : id;
    }

    public static void set(String userId) {
        if (userId == null || userId.isBlank()) {
            CURRENT_USER.remove();
        } else {
            CURRENT_USER.set(userId);
        }
    }

    public static void clear() {
        CURRENT_USER.remove();
    }

    public static void runAs(String userId, Runnable action) {
        String previous = CURRENT_USER.get();
        try {
            set(userId);
            action.run();
        } finally {
            set(previous);
        }
    }

    public static <T> T callAs(String userId, Supplier<T> action) {
        String previous = CURRENT_USER.get();
        try {
            set(userId);
            return action.get();
        } finally {
            set(previous);
        }
    }
}
