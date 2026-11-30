package com.pomodoro408.domain;

import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.time.format.DateTimeParseException;
import java.time.format.ResolverStyle;
import java.time.temporal.ChronoUnit;
import java.util.regex.Pattern;

public final class UtcTime {

    private static final DateTimeFormatter FORMATTER = DateTimeFormatter.ofPattern("uuuu-MM-dd'T'HH:mm:ss.SSS'Z'")
            .withResolverStyle(ResolverStyle.STRICT)
            .withZone(ZoneOffset.UTC);
    private static final Pattern STRICT_PATTERN =
            Pattern.compile("^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}\\.\\d{3}Z$");

    private UtcTime() {}

    public static String format(Instant instant) {
        if (instant == null) {
            throw new IllegalArgumentException("Instant must not be null");
        }
        int year = instant.atOffset(ZoneOffset.UTC).getYear();
        if (year < 0 || year > 9999) {
            throw new IllegalArgumentException("Year out of 4-digit UTC range [0000, 9999]: " + year);
        }
        String formatted = FORMATTER.format(instant.truncatedTo(ChronoUnit.MILLIS));
        if (!STRICT_PATTERN.matcher(formatted).matches()) {
            throw new IllegalArgumentException("Formatted timestamp violates 24-char UTC contract: " + formatted);
        }
        return formatted;
    }

    public static String nowString() {
        return format(Instant.now());
    }

    public static String nowString(Clock clock) {
        return format(Instant.now(clock));
    }

    public static Instant parse(String value) {
        if (value == null || !STRICT_PATTERN.matcher(value).matches()) {
            throw new IllegalArgumentException(
                    "Timestamp must match fixed 24-char UTC format yyyy-MM-dd'T'HH:mm:ss.SSS'Z': " + value);
        }
        try {
            return Instant.from(FORMATTER.parse(value));
        } catch (DateTimeParseException ex) {
            throw new IllegalArgumentException("Invalid UTC timestamp: " + value, ex);
        }
    }
}
