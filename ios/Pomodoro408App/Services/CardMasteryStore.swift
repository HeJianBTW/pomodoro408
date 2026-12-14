import Foundation
import Observation

/// Lightweight local spaced-repetition / snooze state for review cards.
/// Keeps Tab 2 ("复习") focused on due/unmastered cards while Tab 4 ("脉络")
/// organizes all accumulated knowledge with mastery progress.
@MainActor
@Observable
final class CardMasteryStore {
    enum MasteryLevel: String, Codable, CaseIterable, Sendable {
        case learning
        case familiar   // Snooze 7 days
        case mastered   // Snooze 30 days

        var labelZh: String {
            switch self {
            case .learning: "待巩固"
            case .familiar: "已记住"
            case .mastered: "已稳固"
            }
        }

        var snoozeDays: Int {
            switch self {
            case .learning: 0
            case .familiar: 7
            case .mastered: 30
            }
        }
    }

    struct Entry: Codable, Equatable, Sendable {
        var level: MasteryLevel
        var snoozeUntil: Date?
        var updatedAt: Date
    }

    private static let storageKey = "pomodoro408.cardMastery.v1"

    private(set) var entries: [String: Entry] = [:]

    init() {
        load()
    }

    func entry(for cardId: String) -> Entry? {
        entries[cardId]
    }

    func effectiveLevel(for cardId: String, isReviewed: Bool) -> MasteryLevel {
        if let entry = entries[cardId] {
            return entry.level
        }
        return isReviewed ? .familiar : .learning
    }

    func isSnoozed(_ cardId: String, now: Date = Date()) -> Bool {
        guard let until = entries[cardId]?.snoozeUntil else { return false }
        return until > now
    }

    func isDueForResurface(_ cardId: String, now: Date = Date()) -> Bool {
        guard let entry = entries[cardId],
              entry.level != .learning,
              let until = entry.snoozeUntil else { return false }
        return until <= now
    }

    func remainingDays(for cardId: String, now: Date = Date()) -> Int? {
        guard let until = entries[cardId]?.snoozeUntil, until > now else { return nil }
        let seconds = until.timeIntervalSince(now)
        return max(1, Int(ceil(seconds / 86_400.0)))
    }

    func snooze(cardId: String, level: MasteryLevel, now: Date = Date()) {
        let until: Date? = level.snoozeDays > 0
            ? Calendar.current.date(byAdding: .day, value: level.snoozeDays, to: now)
            : nil
        entries[cardId] = Entry(level: level, snoozeUntil: until, updatedAt: now)
        save()
    }

    func wakeUp(cardId: String, now: Date = Date()) {
        entries[cardId] = Entry(level: .learning, snoozeUntil: nil, updatedAt: now)
        save()
    }

    func clear(cardId: String) {
        entries.removeValue(forKey: cardId)
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) else {
            return
        }
        entries = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }
}
