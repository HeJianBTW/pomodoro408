import Foundation

public enum UtcTimestampError: Error, Equatable, Sendable {
    case invalidFormat(String)
    case yearOutOfRange(Int)
}

public enum UtcTimestamp {
    public static func format(_ date: Date) throws -> String {
        let totalMillis = Int64((date.timeIntervalSince1970 * 1000.0).rounded())
        let wholeSeconds = floorDiv(totalMillis, 1000)
        let millis = Int(totalMillis - wholeSeconds * 1000)

        let days = floorDiv(wholeSeconds, 86_400)
        let secOfDay = Int(wholeSeconds - days * 86_400)
        let hour = secOfDay / 3600
        let minute = (secOfDay % 3600) / 60
        let second = secOfDay % 60

        let (year, month, day) = civilFromDays(days)
        guard year >= 0, year <= 9999 else {
            throw UtcTimestampError.yearOutOfRange(year)
        }
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ",
            year, month, day, hour, minute, second, millis
        )
    }

    public static func parse(_ string: String) throws -> Date {
        let bytes = Array(string.utf8)
        guard bytes.count == 24,
              bytes[4] == UInt8(ascii: "-"),
              bytes[7] == UInt8(ascii: "-"),
              bytes[10] == UInt8(ascii: "T"),
              bytes[13] == UInt8(ascii: ":"),
              bytes[16] == UInt8(ascii: ":"),
              bytes[19] == UInt8(ascii: "."),
              bytes[23] == UInt8(ascii: "Z") else {
            throw UtcTimestampError.invalidFormat(string)
        }

        guard let year = parseDigits(bytes, 0, 4),
              let month = parseDigits(bytes, 5, 2),
              let day = parseDigits(bytes, 8, 2),
              let hour = parseDigits(bytes, 11, 2),
              let minute = parseDigits(bytes, 14, 2),
              let second = parseDigits(bytes, 17, 2),
              let millis = parseDigits(bytes, 20, 3),
              isValidCivilDate(year: year, month: month, day: day),
              (0...23).contains(hour),
              (0...59).contains(minute),
              (0...59).contains(second) else {
            throw UtcTimestampError.invalidFormat(string)
        }

        let days = daysFromCivil(year: year, month: month, day: day)
        let wholeSeconds = days * 86_400 + Int64(hour * 3600 + minute * 60 + second)
        return Date(timeIntervalSince1970: Double(wholeSeconds) + Double(millis) / 1000.0)
    }

    public static func localCalendarDateString(_ date: Date, timeZone: TimeZone) -> String {
        let offset = Int64(timeZone.secondsFromGMT(for: date))
        let totalMillis = Int64((date.timeIntervalSince1970 * 1000.0).rounded())
        let localSeconds = floorDiv(totalMillis, 1000) + offset
        let days = floorDiv(localSeconds, 86_400)
        let (year, month, day) = civilFromDays(days)
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func localDateTimeString(_ date: Date, timeZone: TimeZone = .current) -> String {
        let offset = Int64(timeZone.secondsFromGMT(for: date))
        let totalMillis = Int64((date.timeIntervalSince1970 * 1000.0).rounded())
        let localSeconds = floorDiv(totalMillis, 1000) + offset
        let days = floorDiv(localSeconds, 86_400)
        let secOfDay = Int(localSeconds - days * 86_400)
        let hour = secOfDay / 3600
        let minute = (secOfDay % 3600) / 60
        let second = secOfDay % 60
        let (year, month, day) = civilFromDays(days)
        return String(format: "%04d-%02d-%02d %02d:%02d:%02d", year, month, day, hour, minute, second)
    }

    public static func localTimeString(_ date: Date, timeZone: TimeZone = .current) -> String {
        let offset = Int64(timeZone.secondsFromGMT(for: date))
        let totalMillis = Int64((date.timeIntervalSince1970 * 1000.0).rounded())
        let localSeconds = floorDiv(totalMillis, 1000) + offset
        let days = floorDiv(localSeconds, 86_400)
        let secOfDay = Int(localSeconds - days * 86_400)
        let hour = secOfDay / 3600
        let minute = (secOfDay % 3600) / 60
        return String(format: "%02d:%02d", hour, minute)
    }

    public static func formatUtcToLocalDateTime(_ utcString: String, timeZone: TimeZone = .current) -> String {
        guard let parsed = try? parse(utcString) else {
            return utcString
        }
        return localDateTimeString(parsed, timeZone: timeZone)
    }

    public static func formatUtcToLocalTime(_ utcString: String, timeZone: TimeZone = .current) -> String {
        guard let parsed = try? parse(utcString) else {
            return utcString
        }
        return localTimeString(parsed, timeZone: timeZone)
    }

    public static func parseCalendarDayNumber(_ dateStr: String) -> Int64? {
        let bytes = Array(dateStr.utf8)
        guard bytes.count == 10,
              bytes[4] == UInt8(ascii: "-"),
              bytes[7] == UInt8(ascii: "-"),
              let year = parseDigits(bytes, 0, 4),
              let month = parseDigits(bytes, 5, 2),
              let day = parseDigits(bytes, 8, 2),
              isValidCivilDate(year: year, month: month, day: day) else {
            return nil
        }
        return daysFromCivil(year: year, month: month, day: day)
    }

    public static func formatCalendarDayNumber(_ days: Int64) -> String {
        let (year, month, day) = civilFromDays(days)
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private static func parseDigits(_ bytes: [UInt8], _ start: Int, _ length: Int) -> Int? {
        var value = 0
        for idx in start..<(start + length) {
            let c = bytes[idx]
            guard c >= UInt8(ascii: "0"), c <= UInt8(ascii: "9") else { return nil }
            value = value * 10 + Int(c - UInt8(ascii: "0"))
        }
        return value
    }

    private static func isLeapYear(_ year: Int) -> Bool {
        (year % 4 == 0) && ((year % 100 != 0) || (year % 400 == 0))
    }

    private static func isValidCivilDate(year: Int, month: Int, day: Int) -> Bool {
        guard (0...9999).contains(year), (1...12).contains(month), day >= 1 else {
            return false
        }
        let maxDay: Int
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: maxDay = 31
        case 4, 6, 9, 11: maxDay = 30
        case 2: maxDay = isLeapYear(year) ? 29 : 28
        default: return false
        }
        return day <= maxDay
    }

    // Howard Hinnant proleptic Gregorian civil/days algorithms
    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int64 {
        let y = Int64(month <= 2 ? year - 1 : year)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let m = Int64(month)
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + Int64(day) - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    private static func civilFromDays(_ z: Int64) -> (year: Int, month: Int, day: Int) {
        let shifted = z + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let doe = shifted - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        let finalYear = y + (m <= 2 ? 1 : 0)
        return (Int(finalYear), Int(m), Int(d))
    }

    private static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
        let q = a / b
        let r = a % b
        return (r != 0 && ((r < 0) != (b < 0))) ? q - 1 : q
    }
}
