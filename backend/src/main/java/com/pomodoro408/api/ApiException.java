package com.pomodoro408.api;

import java.util.Map;
import org.springframework.http.HttpStatus;

public class ApiException extends RuntimeException {

    private final HttpStatus status;
    private final ErrorCode code;
    private final Map<String, Object> details;

    public ApiException(HttpStatus status, ErrorCode code, String message) {
        this(status, code, message, Map.of());
    }

    public ApiException(HttpStatus status, ErrorCode code, String message, Map<String, Object> details) {
        super(message);
        this.status = status;
        this.code = code;
        this.details = details == null ? Map.of() : details;
    }

    public HttpStatus getStatus() {
        return status;
    }

    public ErrorCode getCode() {
        return code;
    }

    public Map<String, Object> getDetails() {
        return details;
    }

    public static ApiException validation(String message) {
        return new ApiException(HttpStatus.BAD_REQUEST, ErrorCode.VALIDATION_ERROR, message);
    }

    public static ApiException validation(String message, Map<String, Object> details) {
        return new ApiException(HttpStatus.BAD_REQUEST, ErrorCode.VALIDATION_ERROR, message, details);
    }

    public static ApiException notFound(String message) {
        return new ApiException(HttpStatus.NOT_FOUND, ErrorCode.NOT_FOUND, message);
    }

    public static ApiException invalidTimezone(String timezone) {
        return new ApiException(
                HttpStatus.BAD_REQUEST,
                ErrorCode.INVALID_TIMEZONE,
                "Invalid IANA timezone: " + timezone,
                Map.of("timezone", timezone));
    }

    public static ApiException clockSkew(String message, Map<String, Object> details) {
        return new ApiException(HttpStatus.BAD_REQUEST, ErrorCode.CLOCK_SKEW_TOO_LARGE, message, details);
    }

    public static ApiException syncItemError(String entityType, String id, String message) {
        return new ApiException(
                HttpStatus.BAD_REQUEST,
                ErrorCode.SYNC_ITEM_ERROR,
                message,
                Map.of("entityType", entityType, "id", id == null ? "" : id));
    }

    public static ApiException idempotencyConflict(String message) {
        return new ApiException(HttpStatus.CONFLICT, ErrorCode.IDEMPOTENCY_CONFLICT, message);
    }
}
