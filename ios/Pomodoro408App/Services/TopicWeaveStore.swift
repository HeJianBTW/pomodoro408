import Foundation
import Observation

struct TopicWeaveCrossInsight: Codable, Equatable, Identifiable, Sendable {
    let label: String
    let detail: String
    var id: String { "\(label)::\(detail)" }
}

struct TopicWeaveNode: Codable, Equatable, Identifiable, Sendable {
    let cardId: String
    let displayTitle: String
    let takeaway: String
    let bridgeToNext: String
    var id: String { cardId }
}

struct TopicWeaveStage: Codable, Equatable, Identifiable, Sendable {
    let index: String
    let title: String
    let nodes: [TopicWeaveNode]
    var id: String { "\(index)::\(title)" }
}

struct TopicWeaveGap: Codable, Equatable, Sendable {
    let title: String
    let reason: String
    let suggestedTask: String
}

struct TopicWeaveResult: Codable, Equatable, Sendable {
    let topicName: String
    let highlight: String?
    let overview: String
    let crossInsights: [TopicWeaveCrossInsight]
    let stages: [TopicWeaveStage]
    let gap: TopicWeaveGap?
    let model: String?
}

struct CachedTopicWeave: Codable, Equatable, Sendable {
    let fingerprint: String
    let cardCount: Int
    let generatedAt: Date
    let result: TopicWeaveResult
}

@MainActor
@Observable
final class TopicWeaveStore {
    private static let storageKey = "pomodoro408.topicWeaves.v1"

    private(set) var cache: [String: CachedTopicWeave] = [:]
    private(set) var weavingTopics: Set<String> = []
    private(set) var errorByTopic: [String: String] = [:]

    init() {
        load()
    }

    func cached(for topicName: String) -> CachedTopicWeave? {
        cache[topicName]
    }

    func isWeaving(_ topicName: String) -> Bool {
        weavingTopics.contains(topicName)
    }

    func error(for topicName: String) -> String? {
        errorByTopic[topicName]
    }

    func isStale(topicName: String, currentFingerprint: String) -> Bool {
        guard let existing = cache[topicName] else { return true }
        return existing.fingerprint != currentFingerprint
    }

    func beginWeaving(_ topicName: String) {
        weavingTopics.insert(topicName)
        errorByTopic[topicName] = nil
    }

    func finishWeaving(
        topicName: String,
        fingerprint: String,
        cardCount: Int,
        result: TopicWeaveResult
    ) {
        weavingTopics.remove(topicName)
        errorByTopic[topicName] = nil
        cache[topicName] = CachedTopicWeave(
            fingerprint: fingerprint,
            cardCount: cardCount,
            generatedAt: Date(),
            result: result
        )
        save()
    }

    func failWeaving(topicName: String, message: String) {
        weavingTopics.remove(topicName)
        errorByTopic[topicName] = message
    }

    func invalidate(_ topicName: String) {
        cache.removeValue(forKey: topicName)
        errorByTopic.removeValue(forKey: topicName)
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([String: CachedTopicWeave].self, from: data) else {
            return
        }
        cache = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }
}
