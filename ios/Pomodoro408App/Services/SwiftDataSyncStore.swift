import Foundation
import Pomodoro408Core
import SwiftData
import os

@MainActor
final class SwiftDataSyncStore: SyncLocalStore {
    private let modelContext: ModelContext
    private(set) var generation: Int = 0
    private var activeRunGeneration: Int = 0
    private(set) var needsReviewCardResync = false
    private static let log = Logger(subsystem: "com.pomodoro408", category: "ReviewCardSync")

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    /// Invalidates any in-flight sync run and resets the sync cursor (used when switching server URLs).
    func resetCursorForServerChange() -> String? {
        generation += 1
        do {
            let metadata = try fetchMetadata()
            let pending = SyncState.PENDING.rawValue
            let sessions = try modelContext.fetch(FetchDescriptor<LocalStudySession>(
                predicate: #Predicate { $0.syncStateRaw == pending }
            ))
            let cards = try modelContext.fetch(FetchDescriptor<LocalReviewCard>())
            try modelContext.save()
            let transaction = ModelContext(modelContext.container)
            transaction.autosaveEnabled = false
            let stagedMetadata = try transaction.fetch(FetchDescriptor<LocalSyncMetadata>()).first
            stagedMetadata?.lastSyncSeq = 0
            stagedMetadata?.reviewCardsAfterSeq = 0
            stagedMetadata?.lastSyncAt = nil
            stagedMetadata?.lastError = nil
            let stagedSessions = try transaction.fetch(FetchDescriptor<LocalStudySession>(
                predicate: #Predicate { $0.syncStateRaw == pending }
            ))
            for session in stagedSessions {
                session.syncSeq = nil
                session.localRevision += 1
            }
            let stagedCards = try transaction.fetch(FetchDescriptor<LocalReviewCard>())
            for card in stagedCards {
                card.syncSeq = nil
                card.reviewBaseSeq = nil
                card.unconfirmedUpload = nil
                card.unconfirmedUploadRevision = nil
                if card.syncState == .PENDING { card.localRevision += 1 }
            }
            try transaction.save()
            metadata?.lastSyncSeq = 0
            metadata?.reviewCardsAfterSeq = 0
            metadata?.lastSyncAt = nil
            metadata?.lastError = nil
            let sessionRevisions = Dictionary(uniqueKeysWithValues: stagedSessions.map { ($0.id, $0.localRevision) })
            for session in sessions {
                session.syncSeq = nil
                session.localRevision = sessionRevisions[session.id]!
            }
            let cardRevisions = Dictionary(uniqueKeysWithValues: stagedCards.map { ($0.id, $0.localRevision) })
            for card in cards {
                card.syncSeq = nil
                card.reviewBaseSeq = nil
                card.unconfirmedUpload = nil
                card.unconfirmedUploadRevision = nil
                card.localRevision = cardRevisions[card.id]!
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func loadSyncSnapshot(expectedGeneration: Int? = nil) async throws -> LocalSyncSnapshot {
        if let expectedGeneration, expectedGeneration != generation {
            throw CancellationError()
        }
        activeRunGeneration = generation
        let meta = try fetchMetadata()
        let pendingRaw = SyncState.PENDING.rawValue

        let taskDescriptor = FetchDescriptor<LocalStudyTask>(
            predicate: #Predicate { $0.syncStateRaw == pendingRaw }
        )
        let pendingTasks = try modelContext.fetch(taskDescriptor).map {
            PendingTaskSnapshot(dto: $0.toDTO(), localRevision: $0.localRevision)
        }

        let sessionDescriptor = FetchDescriptor<LocalStudySession>(
            predicate: #Predicate { $0.syncStateRaw == pendingRaw }
        )
        let pendingSessions = try modelContext.fetch(sessionDescriptor).map {
            PendingSessionSnapshot(dto: $0.toDTO(), localRevision: $0.localRevision)
        }
        let cardDescriptor = FetchDescriptor<LocalReviewCard>(
            predicate: #Predicate { $0.syncStateRaw == pendingRaw }
        )
        let pendingCards = try modelContext.fetch(cardDescriptor)
        let pendingReviewCards = try pendingCards.map { card in
            if let data = card.unconfirmedUpload, let revision = card.unconfirmedUploadRevision {
                Self.log.info("Replay unconfirmed review upload id=\(card.id) revision=\(revision)")
                return PendingReviewCardSnapshot(dto: try JSONDecoder().decode(ReviewCardDTO.self, from: data),
                                                 localRevision: revision)
            }
            let dto = card.toDTO()
            card.unconfirmedUpload = try JSONEncoder().encode(dto)
            card.unconfirmedUploadRevision = card.localRevision
            Self.log.info("Persist review upload id=\(card.id) revision=\(card.localRevision)")
            return PendingReviewCardSnapshot(dto: dto, localRevision: card.localRevision)
        }
        try modelContext.save()

        return LocalSyncSnapshot(
            lastSyncSeq: meta?.lastSyncSeq ?? 0,
            storeGeneration: generation,
            pendingTasks: pendingTasks,
            pendingSessions: pendingSessions,
            reviewCardsAfterSeq: meta?.reviewCardsAfterSeq ?? 0,
            pendingReviewCards: pendingReviewCards
        )
    }

    func applySyncResult(_ payload: SyncApplyPayload) async throws {
        // Discard stale response if server URL changed mid-flight.
        guard activeRunGeneration == generation else { return }
        needsReviewCardResync = false

        if let expected = payload.storeGeneration, expected != generation { return }

        let existingMeta = try fetchMetadata()

        // Fetch ONLY the rows touched by this sync response or accepted upload batch (O(K) instead of O(N) full-table scan).
        let neededTaskIds = Set(payload.response.tasks.map(\.id)).union(payload.uploadedTaskRevisions.keys)
        let neededSessionIds = Set(payload.response.sessions.map(\.id)).union(payload.uploadedSessionRevisions.keys)
        let neededReviewCardIds = Set(payload.response.reviewCards.map(\.id))
            .union(payload.uploadedReviewCardRevisions.keys)

        let matchedTasks: [LocalStudyTask] = neededTaskIds.isEmpty
            ? []
            : try modelContext.fetch(FetchDescriptor<LocalStudyTask>(
                predicate: #Predicate { neededTaskIds.contains($0.id) }
            ))
        let matchedSessions: [LocalStudySession] = neededSessionIds.isEmpty
            ? []
            : try modelContext.fetch(FetchDescriptor<LocalStudySession>(
                predicate: #Predicate { neededSessionIds.contains($0.id) }
            ))
        let matchedReviewCards: [LocalReviewCard] = neededReviewCardIds.isEmpty
            ? []
            : try modelContext.fetch(FetchDescriptor<LocalReviewCard>(
                predicate: #Predicate { neededReviewCardIds.contains($0.id) }
            ))

        do {
            let meta: LocalSyncMetadata
            if let existingMeta {
                meta = existingMeta
            } else {
                meta = LocalSyncMetadata()
                modelContext.insert(meta)
            }

            let acceptedTaskIds = Set(payload.response.acceptedTaskIds)
            let acceptedSessionIds = Set(payload.response.acceptedSessionIds)

            var taskById = Dictionary(uniqueKeysWithValues: matchedTasks.map { ($0.id, $0) })
            for serverTask in payload.response.tasks {
                if let existing = taskById[serverTask.id] {
                    if serverTask.deletedAt == nil, existing.syncState == .PENDING {
                        let uploadedRev = payload.uploadedTaskRevisions[serverTask.id]
                        if uploadedRev == nil || existing.localRevision > uploadedRev! {
                            continue
                        }
                    }
                    existing.apply(from: serverTask)
                    existing.syncState = .SYNCED
                } else {
                    let inserted = LocalStudyTask(dto: serverTask, localRevision: 1, syncState: .SYNCED)
                    modelContext.insert(inserted)
                    taskById[serverTask.id] = inserted
                }
            }

            for (id, uploadedRev) in payload.uploadedTaskRevisions {
                guard let local = taskById[id], local.localRevision == uploadedRev else { continue }
                if acceptedTaskIds.contains(id) {
                    local.syncState = .SYNCED
                }
            }

            var sessionById = Dictionary(uniqueKeysWithValues: matchedSessions.map { ($0.id, $0) })
            for serverSession in payload.response.sessions {
                if let existing = sessionById[serverSession.id] {
                    if serverSession.deletedAt == nil, existing.syncState == .PENDING {
                        let uploadedRev = payload.uploadedSessionRevisions[serverSession.id]
                        if uploadedRev == nil || existing.localRevision > uploadedRev! {
                            continue
                        }
                    }
                    existing.apply(from: serverSession)
                    existing.syncState = .SYNCED
                } else {
                    let inserted = LocalStudySession(dto: serverSession, localRevision: 1, syncState: .SYNCED)
                    modelContext.insert(inserted)
                    sessionById[serverSession.id] = inserted
                }
            }

            for (id, uploadedRev) in payload.uploadedSessionRevisions {
                guard let local = sessionById[id], local.localRevision == uploadedRev else { continue }
                if acceptedSessionIds.contains(id) {
                    local.syncState = .SYNCED
                }
            }

            var cardById = Dictionary(uniqueKeysWithValues: matchedReviewCards.map { ($0.id, $0) })
            for serverCard in payload.response.reviewCards {
                var existing = cardById[serverCard.id]
                if existing == nil, let sourceId = serverCard.sourceSessionId {
                    let sourceDescriptor = FetchDescriptor<LocalReviewCard>(
                        predicate: #Predicate { $0.sourceSessionId == sourceId }
                    )
                    existing = try modelContext.fetch(sourceDescriptor).first
                }
                if let existing {
                    if serverCard.deletedAt == nil, existing.syncState == .PENDING {
                        let uploadedRev = payload.uploadedReviewCardRevisions[existing.id]
                        if uploadedRev == nil || existing.localRevision > uploadedRev! {
                            if let uploadedRev,
                               existing.localRevision > uploadedRev,
                               payload.response.acceptedReviewCardIds.contains(existing.id) {
                                let uploadedId = existing.id
                                existing.id = serverCard.id
                                existing.syncSeq = serverCard.syncSeq
                                existing.reviewBaseSeq = serverCard.syncSeq
                                needsReviewCardResync = true
                                Self.log.info("Rebase later local review id=\(serverCard.id) revision=\(existing.localRevision)")
                                cardById.removeValue(forKey: uploadedId)
                                cardById[serverCard.id] = existing
                            }
                            if uploadedRev != nil {
                                existing.unconfirmedUpload = nil
                                existing.unconfirmedUploadRevision = nil
                            }
                            continue
                        }
                    }
                    if existing.id != serverCard.id {
                        modelContext.delete(existing)
                        cardById.removeValue(forKey: existing.id)
                        let inserted = LocalReviewCard(dto: serverCard, localRevision: existing.localRevision,
                                                       syncState: .SYNCED)
                        modelContext.insert(inserted)
                        cardById[serverCard.id] = inserted
                    } else {
                        existing.apply(from: serverCard)
                        existing.unconfirmedUpload = nil
                        existing.unconfirmedUploadRevision = nil
                        existing.syncState = .SYNCED
                    }
                } else {
                    let inserted = LocalReviewCard(dto: serverCard, localRevision: 1, syncState: .SYNCED)
                    modelContext.insert(inserted)
                    cardById[serverCard.id] = inserted
                }
            }

            for (id, uploadedRev) in payload.uploadedReviewCardRevisions {
                guard let local = cardById[id], local.localRevision == uploadedRev else { continue }
                if payload.response.acceptedReviewCardIds.contains(id) {
                    local.unconfirmedUpload = nil
                    local.unconfirmedUploadRevision = nil
                    local.syncState = .SYNCED
                }
            }

            meta.lastSyncSeq = max(meta.lastSyncSeq, payload.response.latestSyncSeq)
            if payload.response.reviewCardsFieldPresent {
                meta.reviewCardsAfterSeq = max(meta.reviewCardsAfterSeq ?? 0, payload.response.latestSyncSeq)
            }
            meta.lastSyncAt = payload.response.serverTime
            meta.lastError = nil
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    func markSyncFailure(
        taskRevisions: [String: Int],
        sessionRevisions: [String: Int],
        reviewCardRevisions: [String: Int],
        message: String,
        isClientError: Bool,
        storeGeneration: Int? = nil
    ) async throws {
        guard activeRunGeneration == generation else { return }
        if let storeGeneration, storeGeneration != generation { return }

        let existingMeta = try fetchMetadata()
        let taskIds = Set(taskRevisions.keys)
        let sessionIds = Set(sessionRevisions.keys)
        let reviewCardIds = Set(reviewCardRevisions.keys)

        let matchedTasks: [LocalStudyTask] = (isClientError && !taskIds.isEmpty)
            ? try modelContext.fetch(FetchDescriptor<LocalStudyTask>(
                predicate: #Predicate { taskIds.contains($0.id) }
            ))
            : []
        let matchedSessions: [LocalStudySession] = (isClientError && !sessionIds.isEmpty)
            ? try modelContext.fetch(FetchDescriptor<LocalStudySession>(
                predicate: #Predicate { sessionIds.contains($0.id) }
            ))
            : []
        let matchedReviewCards: [LocalReviewCard] = (isClientError && !reviewCardIds.isEmpty)
            ? try modelContext.fetch(FetchDescriptor<LocalReviewCard>(
                predicate: #Predicate { reviewCardIds.contains($0.id) }
            ))
            : []

        do {
            let meta: LocalSyncMetadata
            if let existingMeta {
                meta = existingMeta
            } else {
                meta = LocalSyncMetadata()
                modelContext.insert(meta)
            }
            meta.lastError = message

            if isClientError {
                for task in matchedTasks {
                    if let rev = taskRevisions[task.id], task.localRevision == rev {
                        task.syncState = .FAILED
                    }
                }
                for session in matchedSessions {
                    if let rev = sessionRevisions[session.id], session.localRevision == rev {
                        session.syncState = .FAILED
                    }
                }
                for card in matchedReviewCards {
                    card.unconfirmedUpload = nil
                    card.unconfirmedUploadRevision = nil
                    if let rev = reviewCardRevisions[card.id], card.localRevision == rev {
                        card.syncState = .FAILED
                    }
                }
            }
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    private func fetchMetadata() throws -> LocalSyncMetadata? {
        let key = "sync"
        let desc = FetchDescriptor<LocalSyncMetadata>(predicate: #Predicate { $0.key == key })
        return try modelContext.fetch(desc).first
    }
}
