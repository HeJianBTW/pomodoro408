package com.pomodoro408.domain;

import com.pomodoro408.api.ApiException;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.time.format.DateTimeParseException;
import java.time.format.ResolverStyle;
import java.util.UUID;
import java.util.regex.Pattern;

public final class DomainValidator {

    private static final DateTimeFormatter DATE_FORMATTER =
            DateTimeFormatter.ofPattern("uuuu-MM-dd").withResolverStyle(ResolverStyle.STRICT);
    private static final Pattern STRICT_UUID_PATTERN =
            Pattern.compile("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$");
    private static final Pattern STRICT_DATE_PATTERN = Pattern.compile("^\\d{4}-\\d{2}-\\d{2}$");
    private static final String MIN_UTC = "0000-01-01T00:00:00.000Z";
    public static final String DEFAULT_TIMEZONE = "Asia/Shanghai";
    public static final int MAX_REVIEW_HTML_BYTES = 512 * 1024;

    private DomainValidator() {}

    public static String requireUuid(String value, String fieldName) {
        if (value == null || !STRICT_UUID_PATTERN.matcher(value).matches()) {
            throw ApiException.validation(fieldName + " must be a valid 36-char UUID");
        }
        return UUID.fromString(value).toString();
    }

    public static String optionalUuid(String value, String fieldName) {
        if (value == null) {
            return null;
        }
        return requireUuid(value, fieldName);
    }

    public static String requireText(String value, String fieldName, int minLen, int maxLen) {
        if (value == null || value.isBlank()) {
            throw ApiException.validation(fieldName + " must not be blank");
        }
        int len = value.codePointCount(0, value.length());
        if (len < minLen || len > maxLen) {
            throw ApiException.validation(fieldName + " length must be between " + minLen + " and " + maxLen);
        }
        return value;
    }

    public static String optionalText(String value, String fieldName, int maxLen) {
        if (value == null) {
            return null;
        }
        int len = value.codePointCount(0, value.length());
        if (len > maxLen) {
            throw ApiException.validation(fieldName + " length must be <= " + maxLen);
        }
        return value;
    }

    public static String optionalUnlimitedText(String value) {
        return value;
    }

    public static String optionalBoundedUtf8(String value, String fieldName, int maxBytes) {
        if (value == null) {
            return null;
        }
        if (value.getBytes(StandardCharsets.UTF_8).length > maxBytes) {
            throw ApiException.validation(fieldName + " size must be <= " + maxBytes + " bytes");
        }
        return value;
    }

    public static LocalDate parseDate(String value, String fieldName) {
        if (value == null || !STRICT_DATE_PATTERN.matcher(value).matches()) {
            throw ApiException.validation(fieldName + " must match yyyy-MM-dd");
        }
        try {
            return LocalDate.parse(value, DATE_FORMATTER);
        } catch (DateTimeParseException ex) {
            throw ApiException.validation(fieldName + " must be a valid calendar date yyyy-MM-dd");
        }
    }

    public static String optionalDateString(String value, String fieldName) {
        if (value == null) {
            return null;
        }
        return parseDate(value, fieldName).format(DATE_FORMATTER);
    }

    public static Instant parseUtc(String value, String fieldName) {
        try {
            return UtcTime.parse(value);
        } catch (IllegalArgumentException ex) {
            throw ApiException.validation(fieldName + ": " + ex.getMessage());
        }
    }

    public static String formatUtc(Instant instant, String fieldName) {
        try {
            return UtcTime.format(instant);
        } catch (IllegalArgumentException ex) {
            throw ApiException.validation(fieldName + ": " + ex.getMessage());
        }
    }

    public static ZoneId parseTimezone(String timezone) {
        String tz = (timezone == null || timezone.isBlank()) ? DEFAULT_TIMEZONE : timezone;
        if (!ZoneId.getAvailableZoneIds().contains(tz)) {
            throw ApiException.invalidTimezone(tz);
        }
        return ZoneId.of(tz);
    }

    public static String startOfDayUtc(LocalDate date, ZoneId zone) {
        Instant instant = date.atStartOfDay(zone).toInstant();
        int year = instant.atOffset(ZoneOffset.UTC).getYear();
        if (year < 0) {
            return MIN_UTC;
        }
        if (year > 9999) {
            return "9999-12-31T23:59:59.999Z";
        }
        return UtcTime.format(instant);
    }

    public static String startOfNextDayUtc(LocalDate date, ZoneId zone) {
        Instant instant = date.plusDays(1).atStartOfDay(zone).toInstant();
        int year = instant.atOffset(ZoneOffset.UTC).getYear();
        if (year < 0) {
            return MIN_UTC;
        }
        if (year > 9999) {
            return null;
        }
        return UtcTime.format(instant);
    }
}
