import Foundation
import Pomodoro408Core
import SwiftData

@MainActor
final class SwiftDataSyncStore: SyncLocalStore {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func loadSyncSnapshot() async throws -> LocalSyncSnapshot {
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

        return LocalSyncSnapshot(
            lastSyncSeq: meta?.lastSyncSeq ?? 0,
            pendingTasks: pendingTasks,
            pendingSessions: pendingSessions
        )
    }

    func applySyncResult(_ payload: SyncApplyPayload) async throws {
        // Fetch all needed objects before mutating anything so mid-flight fetch errors leave context clean
        let existingMeta = try fetchMetadata()
        let allTasks = try modelContext.fetch(FetchDescriptor<LocalStudyTask>())
        let allSessions = try modelContext.fetch(FetchDescriptor<LocalStudySession>())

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

            var taskById = Dictionary(uniqueKeysWithValues: allTasks.map { ($0.id, $0) })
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

            var sessionById = Dictionary(uniqueKeysWithValues: allSessions.map { ($0.id, $0) })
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

            meta.lastSyncSeq = max(meta.lastSyncSeq, payload.response.latestSyncSeq)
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
        message: String,
        isClientError: Bool
    ) async throws {
        let existingMeta = try fetchMetadata()
        let allTasks = (isClientError && !taskRevisions.isEmpty)
            ? try modelContext.fetch(FetchDescriptor<LocalStudyTask>())
            : []
        let allSessions = (isClientError && !sessionRevisions.isEmpty)
            ? try modelContext.fetch(FetchDescriptor<LocalStudySession>())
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
                for task in allTasks {
                    if let rev = taskRevisions[task.id], task.localRevision == rev {
                        task.syncState = .FAILED
                    }
                }
                for session in allSessions {
                    if let rev = sessionRevisions[session.id], session.localRevision == rev {
                        session.syncState = .FAILED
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
