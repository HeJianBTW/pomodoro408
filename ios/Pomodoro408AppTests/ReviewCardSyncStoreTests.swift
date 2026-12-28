import XCTest
import SwiftData
import SwiftUI
import UIKit
import Pomodoro408Core
@testable import Pomodoro408App

@MainActor
final class ReviewCardSyncStoreTests: XCTestCase {
    private let time = "2026-12-06T00:00:00.000Z"

    func testNetworkRecoveryIgnoresInitialAndRepeatedOnlineSignals() async {
        let (updates, sender) = AsyncStream<Bool>.makeStream()
        for online in [true, true, false, false, true, true] { sender.yield(online) }
        sender.finish()
        var recoveries = 0
        await AppCoordinator.onNetworkRecovery(updates) { recoveries += 1 }
        XCTAssertEqual(recoveries, 1)
    }

    private func container() throws -> ModelContainer {
        let schema = Schema([LocalReviewCard.self, LocalStudySession.self, LocalStudyTask.self,
                             LocalSyncMetadata.self, LocalActiveTimerState.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let metadata = LocalSyncMetadata(lastSyncSeq: 10)
        metadata.reviewCardsAfterSeq = 10
        container.mainContext.insert(metadata)
        try container.mainContext.save()
        return container
    }

    private func dto(id: String, source: String? = nil, reviewed: Bool = false, seq: Int64 = 10) -> ReviewCardDTO {
        ReviewCardDTO(id: id, sourceSessionId: source, subject: .CN, title: "TCP", reviewHtml: "<p>server body</p>",
                      reviewStatus: reviewed ? .REVIEWED : .PENDING, reviewCount: reviewed ? 1 : 0,
                      lastReviewedAt: reviewed ? time : nil, createdAt: time, updatedAt: time,
                      syncSeq: seq, reviewOnlyUpdate: true, reviewBaseSeq: seq)
    }

    private func response(_ row: ReviewCardDTO, uploadedId: String, accepted: Bool = true) -> SyncResponseDTO {
        SyncResponseDTO(latestSyncSeq: row.syncSeq!, serverTime: time, acceptedTaskIds: [], acceptedSessionIds: [],
                        tasks: [], sessions: [], acceptedReviewCardIds: accepted ? [uploadedId] : [], reviewCards: [row])
    }

    func testDelayedAcknowledgementPreservesUndoWithCanonicalCardId() async throws {
        let database = try container()
        let context = database.mainContext
        let source = "source"
        let local = LocalReviewCard(dto: dto(id: source, source: source, reviewed: true), localRevision: 2)
        context.insert(local)
        try context.save()
        let store = SwiftDataSyncStore(modelContext: context)
        let upload = try await store.loadSyncSnapshot()
        XCTAssertEqual(upload.pendingReviewCards.first?.localRevision, 2)

        local.reviewStatus = .PENDING
        local.reviewCount = 0
        local.lastReviewedAt = nil
        local.localRevision = 3
        try context.save()
        let server = dto(id: "canonical", source: source, reviewed: true, seq: 11)
        try await store.applySyncResult(SyncApplyPayload(uploadedTaskRevisions: [:], uploadedSessionRevisions: [:],
            uploadedReviewCardRevisions: [source: 2], response: response(server, uploadedId: source)))

        XCTAssertEqual(local.id, "canonical")
        XCTAssertEqual(local.reviewStatus, .PENDING)
        XCTAssertEqual(local.reviewBaseSeq, 11)
        XCTAssertEqual(local.syncState, .PENDING)
        XCTAssertTrue(store.needsReviewCardResync)
        let undoUpload = try await store.loadSyncSnapshot().pendingReviewCards.first!
        XCTAssertEqual(undoUpload.dto.id, "canonical")
        XCTAssertEqual(undoUpload.dto.reviewBaseSeq, 11)
        XCTAssertEqual(undoUpload.dto.reviewCount, 0)
        XCTAssertNil(undoUpload.dto.lastReviewedAt)
    }

    func testLostResponseReplaysPersistedUploadBeforeSendingLaterUndo() async throws {
        let database = try container()
        let context = database.mainContext
        let local = LocalReviewCard(dto: dto(id: "card", reviewed: true), localRevision: 2)
        context.insert(local)
        try context.save()
        let firstStore = SwiftDataSyncStore(modelContext: context)
        let original = try await firstStore.loadSyncSnapshot().pendingReviewCards.first!
        local.reviewStatus = .PENDING
        local.reviewCount = 0
        local.lastReviewedAt = nil
        local.localRevision = 3
        try context.save()

        let restartedContext = ModelContext(database)
        let store = SwiftDataSyncStore(modelContext: restartedContext)
        let retry = try await store.loadSyncSnapshot().pendingReviewCards.first!
        XCTAssertEqual(retry, original)
        let confirmed = dto(id: "card", reviewed: true, seq: 11)
        try await store.applySyncResult(SyncApplyPayload(uploadedTaskRevisions: [:], uploadedSessionRevisions: [:],
            uploadedReviewCardRevisions: ["card": retry.localRevision], response: response(confirmed, uploadedId: "card")))
        let undo = try await store.loadSyncSnapshot().pendingReviewCards.first!
        XCTAssertEqual(undo.localRevision, 3)
        XCTAssertEqual(undo.dto.reviewStatus, .PENDING)
        XCTAssertEqual(undo.dto.reviewCount, 0)
        XCTAssertNil(undo.dto.lastReviewedAt)
        XCTAssertEqual(undo.dto.reviewBaseSeq, 11)
        let final = dto(id: "card", reviewed: false, seq: 12)
        try await store.applySyncResult(SyncApplyPayload(uploadedTaskRevisions: [:], uploadedSessionRevisions: [:],
            uploadedReviewCardRevisions: ["card": 3], response: response(final, uploadedId: "card")))
        let saved = try restartedContext.fetch(FetchDescriptor<LocalReviewCard>()).first!
        XCTAssertEqual(saved.reviewStatus, .PENDING)
        XCTAssertEqual(saved.syncState, .SYNCED)
        XCTAssertEqual(saved.reviewCount, 0)
        XCTAssertNil(saved.lastReviewedAt)
        XCTAssertNil(saved.unconfirmedUpload)
    }

    func testRejectedUploadDoesNotRebaseUndoOntoRemoteReview() async throws {
        let database = try container()
        let context = database.mainContext
        let local = LocalReviewCard(dto: dto(id: "card", reviewed: true), localRevision: 2)
        context.insert(local)
        let store = SwiftDataSyncStore(modelContext: context)
        _ = try await store.loadSyncSnapshot()
        local.localRevision = 3
        local.reviewStatus = .PENDING
        try context.save()
        try await store.applySyncResult(SyncApplyPayload(uploadedTaskRevisions: [:], uploadedSessionRevisions: [:],
            uploadedReviewCardRevisions: ["card": 2], response: response(dto(id: "card", reviewed: true, seq: 12), uploadedId: "card", accepted: false)))
        XCTAssertEqual(local.reviewBaseSeq, 10)
        XCTAssertFalse(store.needsReviewCardResync)
        XCTAssertNil(local.unconfirmedUpload)
    }
    func testUnidentified403KeepsCommittedMarkSnapshotBeforeFollowingUndo() async throws {
        let database = try container()
        let context = database.mainContext
        let local = LocalReviewCard(dto: dto(id: "card", reviewed: true), localRevision: 2)
        context.insert(local)
        let store = SwiftDataSyncStore(modelContext: context)
        let original = try await store.loadSyncSnapshot().pendingReviewCards.first!
        local.localRevision = 3
        local.reviewStatus = .PENDING
        local.reviewCount = 0
        local.lastReviewedAt = nil
        try context.save()
        let transport = ReplayReviewTransport(response: response(dto(id: "card", reviewed: true, seq: 11), uploadedId: "card"))
        let engine = SyncEngine(transport: transport, store: store)
        _ = try await engine.syncNow(baseURL: URL(string: "https://example.invalid")!, token: "unit-test")
        XCTAssertNotNil(local.unconfirmedUpload)
        XCTAssertEqual(local.syncState, .PENDING)
        let retained = try await store.loadSyncSnapshot().pendingReviewCards.first!
        XCTAssertEqual(retained, original)
        await transport.allowRequests()
        _ = try await engine.syncNow(baseURL: URL(string: "https://example.invalid")!, token: "unit-test")
        let undo = try await store.loadSyncSnapshot().pendingReviewCards.first!
        XCTAssertEqual(undo.dto.reviewStatus, .PENDING)
        XCTAssertEqual(undo.dto.reviewCount, 0)
        XCTAssertNil(undo.dto.lastReviewedAt)
        XCTAssertEqual(undo.dto.reviewBaseSeq, 11)
        try await store.applySyncResult(SyncApplyPayload(uploadedTaskRevisions: [:], uploadedSessionRevisions: [:],
            uploadedReviewCardRevisions: ["card": 3], response: response(dto(id: "card", seq: 12), uploadedId: "card")))
        XCTAssertEqual(local.syncState, .SYNCED)
        XCTAssertEqual(local.reviewStatus, .PENDING)
    }

    func testRestoreRejectsOldUndoAfterRemoteReviewButAllowsCanonicalRename() async throws {
        let database = try container()
        let context = database.mainContext
        let savedURL = UserDefaults.standard.object(forKey: "pomodoro408.serverBaseURL")
        defer { UserDefaults.standard.set(savedURL, forKey: "pomodoro408.serverBaseURL") }
        let coordinator = AppCoordinator(modelContext: context)
        coordinator.serverBaseURLString = ""
        let local = LocalReviewCard(dto: dto(id: "source", source: "source"), syncState: .SYNCED)
        context.insert(local)
        let undo = try XCTUnwrap(coordinator.markReviewCardReviewed(id: "source"))
        _ = try await coordinator.syncStore.loadSyncSnapshot()
        var remote = dto(id: "canonical", source: "source", reviewed: true, seq: 12)
        remote.reviewCount = 4
        remote.lastReviewedAt = "2026-12-06T01:00:00.000Z"
        try await coordinator.syncStore.applySyncResult(SyncApplyPayload(uploadedTaskRevisions: [:], uploadedSessionRevisions: [:],
            uploadedReviewCardRevisions: ["source": local.localRevision], response: response(remote, uploadedId: "source", accepted: false)))
        XCTAssertEqual(coordinator.restoreReviewCard(undo), .invalidated)
        let current = try context.fetch(FetchDescriptor<LocalReviewCard>()).first!
        XCTAssertEqual(current.reviewCount, 4)
        XCTAssertEqual(current.lastReviewedAt, remote.lastReviewedAt)

        current.reviewStatus = .PENDING
        current.syncState = .SYNCED
        let validUndo = try XCTUnwrap(coordinator.markReviewCardReviewed(id: current.id))
        let uploaded = try await coordinator.syncStore.loadSyncSnapshot().pendingReviewCards.first!
        var renamed = uploaded.dto
        renamed.id = "canonical-renamed"
        renamed.syncSeq = 13
        try await coordinator.syncStore.applySyncResult(SyncApplyPayload(uploadedTaskRevisions: [:], uploadedSessionRevisions: [:],
            uploadedReviewCardRevisions: [current.id: uploaded.localRevision], response: response(renamed, uploadedId: current.id)))
        XCTAssertEqual(try context.fetch(FetchDescriptor<LocalReviewCard>()).first?.sourceSessionId, "source")
        XCTAssertEqual(coordinator.restoreReviewCard(validUndo), .restored)
        let restored = try context.fetch(FetchDescriptor<LocalReviewCard>()).first!
        XCTAssertEqual(restored.reviewStatus, .PENDING)
        XCTAssertEqual(restored.reviewCount, 4)
    }

    func testCaseSensitiveServerPathResetsJournalAndIgnoresOldResponse() async throws {
        let database = try container()
        let context = database.mainContext
        let savedURL = UserDefaults.standard.object(forKey: "pomodoro408.serverBaseURL")
        defer { UserDefaults.standard.set(savedURL, forKey: "pomodoro408.serverBaseURL") }
        let coordinator = AppCoordinator(modelContext: context)
        coordinator.serverBaseURLString = "https://example.invalid/A"
        let local = LocalReviewCard(dto: dto(id: "card", reviewed: true), localRevision: 2)
        context.insert(local)
        _ = try await coordinator.syncStore.loadSyncSnapshot()
        XCTAssertNotNil(local.unconfirmedUpload)
        coordinator.serverBaseURLString = "https://example.invalid/a"
        XCTAssertNil(local.unconfirmedUpload)
        XCTAssertNil(local.syncSeq)
        try await coordinator.syncStore.applySyncResult(SyncApplyPayload(uploadedTaskRevisions: [:], uploadedSessionRevisions: [:],
            uploadedReviewCardRevisions: ["card": 2], response: response(dto(id: "card", seq: 11), uploadedId: "card")))
        XCTAssertEqual(local.reviewStatus, .REVIEWED)
        let metadata = try context.fetch(FetchDescriptor<LocalSyncMetadata>()).first!
        XCTAssertEqual(metadata.lastSyncSeq, 0)
        XCTAssertEqual(local.syncState, .PENDING)
    }

    func testSwitchBeforeSnapshotLoadRejectsOldSelectedAddress() async throws {
        let database = try container()
        let context = database.mainContext
        let savedURL = UserDefaults.standard.object(forKey: "pomodoro408.serverBaseURL")
        defer { UserDefaults.standard.set(savedURL, forKey: "pomodoro408.serverBaseURL") }
        let coordinator = AppCoordinator(modelContext: context)
        coordinator.serverBaseURLString = "https://example.invalid/A"
        let selectedAddress = URL(string: coordinator.serverBaseURLString)!
        let selectedGeneration = coordinator.syncStore.generation
        coordinator.serverBaseURLString = "https://example.invalid/B"
        let transport = ReplayReviewTransport(response: response(dto(id: "card", seq: 99), uploadedId: "card"))
        let engine = SyncEngine(transport: transport, store: coordinator.syncStore)
        do {
            _ = try await engine.syncNow(baseURL: selectedAddress, token: "unit-test", expectedStoreGeneration: selectedGeneration)
            XCTFail("Old address must be rejected before transport")
        } catch is CancellationError { }
        let requestCount = await transport.requestCount
        XCTAssertEqual(requestCount, 0)
        let current = try await coordinator.syncStore.loadSyncSnapshot()
        XCTAssertEqual(current.lastSyncSeq, 0)
        try await coordinator.syncStore.applySyncResult(SyncApplyPayload(uploadedTaskRevisions: [:], uploadedSessionRevisions: [:],
            response: response(dto(id: "old-card", seq: 99), uploadedId: "old-card"), storeGeneration: selectedGeneration))
        XCTAssertTrue(try context.fetch(FetchDescriptor<LocalReviewCard>()).isEmpty)
        try await coordinator.syncStore.markSyncFailure(taskRevisions: [:], sessionRevisions: [:], reviewCardRevisions: [:],
            message: "Old server failure", isClientError: false, storeGeneration: selectedGeneration)
        XCTAssertNil(try context.fetch(FetchDescriptor<LocalSyncMetadata>()).first?.lastError)
    }

    func testEncodedSlashRemainsDistinctServerIdentity() async throws {
        let database = try container()
        let savedURL = UserDefaults.standard.object(forKey: "pomodoro408.serverBaseURL")
        defer { UserDefaults.standard.set(savedURL, forKey: "pomodoro408.serverBaseURL") }
        let coordinator = AppCoordinator(modelContext: database.mainContext)
        coordinator.serverBaseURLString = "https://example.invalid/a%2Fb/"
        let before = coordinator.syncStore.generation
        coordinator.serverBaseURLString = "https://example.invalid/a/b/"
        XCTAssertGreaterThan(coordinator.syncStore.generation, before)
    }

    func testFailedResetKeepsOldAddressAndPersistentPreference() throws {
        let schema = Schema([LocalReviewCard.self, LocalStudySession.self, LocalStudyTask.self,
                             LocalSyncMetadata.self, LocalActiveTimerState.self])
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let directory = root.appendingPathComponent(".review-check/reset-failure-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("store.sqlite")
        do {
            let writer = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            writer.mainContext.insert(LocalSyncMetadata(lastSyncSeq: 10))
            let card = LocalReviewCard(dto: dto(id: "persisted", reviewed: true), localRevision: 2)
            card.unconfirmedUpload = try JSONEncoder().encode(card.toDTO())
            card.unconfirmedUploadRevision = 2
            writer.mainContext.insert(card)
            try writer.mainContext.save()
        }
        let database = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, allowsSave: false))
        let savedURL = UserDefaults.standard.object(forKey: "pomodoro408.serverBaseURL")
        defer { UserDefaults.standard.set(savedURL, forKey: "pomodoro408.serverBaseURL") }
        UserDefaults.standard.set("https://example.invalid/A", forKey: "pomodoro408.serverBaseURL")
        let coordinator = AppCoordinator(modelContext: database.mainContext)
        XCTAssertEqual(try database.mainContext.fetch(FetchDescriptor<LocalSyncMetadata>()).first?.lastSyncSeq, 10, "before reset")
        coordinator.serverBaseURLString = "https://example.invalid/B"
        XCTAssertEqual(coordinator.serverBaseURLString, "https://example.invalid/A")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "pomodoro408.serverBaseURL"), "https://example.invalid/A")
        XCTAssertNotNil(coordinator.lastStatusMessage)
        XCTAssertEqual(try database.mainContext.fetch(FetchDescriptor<LocalSyncMetadata>()).first?.lastSyncSeq, 10)
        XCTAssertNotNil(try database.mainContext.fetch(FetchDescriptor<LocalReviewCard>()).first?.unconfirmedUpload)
        let reopened = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, allowsSave: false))
        let restarted = AppCoordinator(modelContext: reopened.mainContext)
        XCTAssertEqual(restarted.serverBaseURLString, "https://example.invalid/A")
        restarted.serverBaseURLString = "https://example.invalid/B"
        XCTAssertEqual(restarted.serverBaseURLString, "https://example.invalid/A")
    }

    func testInvalidatedLatestUndoDoesNotInvalidateEarlierMark() throws {
        let database = try container()
        let context = database.mainContext
        let savedURL = UserDefaults.standard.object(forKey: "pomodoro408.serverBaseURL")
        defer { UserDefaults.standard.set(savedURL, forKey: "pomodoro408.serverBaseURL") }
        let coordinator = AppCoordinator(modelContext: context)
        coordinator.serverBaseURLString = ""
        let first = LocalReviewCard(dto: dto(id: "first"), syncState: .SYNCED)
        let second = LocalReviewCard(dto: dto(id: "second"), syncState: .SYNCED)
        context.insert(first)
        context.insert(second)
        let firstUndo = try XCTUnwrap(coordinator.markReviewCardReviewed(id: first.id))
        let secondUndo = try XCTUnwrap(coordinator.markReviewCardReviewed(id: second.id))
        second.reviewCount = 9
        try context.save()
        XCTAssertEqual(coordinator.restoreReviewCard(secondUndo), .invalidated)
        XCTAssertEqual(coordinator.restoreReviewCard(firstUndo), .restored)
        XCTAssertEqual(first.reviewStatus, .PENDING)
        XCTAssertEqual(second.reviewCount, 9)
    }

    func testSettingsDraftEditingBackToOriginalAddressPreservesUnconfirmedMark() async throws {
        let database = try container()
        let context = database.mainContext
        let savedURL = UserDefaults.standard.object(forKey: "pomodoro408.serverBaseURL")
        defer { UserDefaults.standard.set(savedURL, forKey: "pomodoro408.serverBaseURL") }
        let coordinator = AppCoordinator(modelContext: context)
        XCTAssertNil(coordinator.submitServerAddress("https://example.invalid/A"))
        let local = LocalReviewCard(dto: dto(id: "card", reviewed: true), localRevision: 2)
        context.insert(local)
        let original = try await coordinator.syncStore.loadSyncSnapshot().pendingReviewCards.first!
        local.reviewStatus = .PENDING
        local.reviewCount = 0
        local.lastReviewedAt = nil
        local.localRevision = 3
        try context.save()
        let generation = coordinator.syncStore.generation
        let cursor = try context.fetch(FetchDescriptor<LocalSyncMetadata>()).first!.lastSyncSeq
        let snapshot = local.unconfirmedUpload

        let host = UIHostingController(rootView: AnyView(SettingsTabView().environment(coordinator).modelContainer(database)))
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.rootView = AnyView(EmptyView())
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.layoutIfNeeded()
        var field: UITextField?
        for _ in 0..<20 {
            field = serverField(in: host.view)
            if field != nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let input = try XCTUnwrap(field)
        input.text = "https://example.invalid/"
        input.sendActions(for: .editingChanged)
        await Task.yield()
        XCTAssertEqual(coordinator.serverBaseURLString, "https://example.invalid/A")
        XCTAssertEqual(local.unconfirmedUpload, snapshot)
        input.text = "https://example.invalid/A"
        input.sendActions(for: .editingChanged)
        await Task.yield()
        XCTAssertNil(coordinator.submitServerAddress(input.text!))
        XCTAssertEqual(coordinator.syncStore.generation, generation)
        XCTAssertEqual(try context.fetch(FetchDescriptor<LocalSyncMetadata>()).first?.lastSyncSeq, cursor)
        let retry = try await coordinator.syncStore.loadSyncSnapshot().pendingReviewCards.first!
        XCTAssertEqual(retry, original)
        try await coordinator.syncStore.applySyncResult(SyncApplyPayload(uploadedTaskRevisions: [:], uploadedSessionRevisions: [:],
            uploadedReviewCardRevisions: ["card": 2], response: response(dto(id: "card", reviewed: true, seq: 11), uploadedId: "card")))
        let undo = try await coordinator.syncStore.loadSyncSnapshot().pendingReviewCards.first!
        XCTAssertEqual(undo.dto.reviewStatus, .PENDING)
        XCTAssertEqual(undo.dto.reviewCount, 0)
        XCTAssertNil(undo.dto.lastReviewedAt)
        XCTAssertEqual(undo.dto.reviewBaseSeq, 11)
        host.rootView = AnyView(EmptyView())
        host.view.layoutIfNeeded()
        window.isHidden = true
        window.rootViewController = nil
        try await Task.sleep(for: .milliseconds(100))
        withExtendedLifetime(database) {}
    }

    func testSettingsSubmitValidatesAddressAndResetsOnlyOnNewIdentity() async throws {
        let database = try container()
        let savedURL = UserDefaults.standard.object(forKey: "pomodoro408.serverBaseURL")
        defer { UserDefaults.standard.set(savedURL, forKey: "pomodoro408.serverBaseURL") }
        let coordinator = AppCoordinator(modelContext: database.mainContext)
        XCTAssertNil(coordinator.submitServerAddress("https://example.invalid/A"))
        let generation = coordinator.syncStore.generation
        XCTAssertNotNil(coordinator.submitServerAddress("https://"))
        XCTAssertEqual(coordinator.syncStore.generation, generation)
        XCTAssertEqual(coordinator.serverBaseURLString, "https://example.invalid/A")
        XCTAssertNil(coordinator.submitServerAddress("https://example.invalid/B"))
        XCTAssertEqual(coordinator.syncStore.generation, generation + 1)
        XCTAssertNil(coordinator.submitServerAddress("https://example.invalid/B"))
        XCTAssertEqual(coordinator.syncStore.generation, generation + 1)
    }

    private func serverField(in view: UIView) -> UITextField? {
        if let field = view as? UITextField, field.placeholder?.contains("服务器地址") == true { return field }
        for child in view.subviews {
            if let field = serverField(in: child) { return field }
        }
        return nil
    }

    func testBackupIncludesIndependentAndUnsyncedLinkedCardState() throws {
        struct Backup: Decodable {
            let tasks: [StudyTaskDTO]
            let sessions: [StudySessionDTO]
            let reviewCards: [ReviewCardDTO]
        }
        let database = try container()
        let context = database.mainContext
        let coordinator = AppCoordinator(modelContext: context)
        let standalone = LocalReviewCard(dto: dto(id: "independent", reviewed: true), localRevision: 2)
        let linked = LocalReviewCard(dto: dto(id: "linked", source: "source", reviewed: true), localRevision: 3)
        linked.reviewStatus = .PENDING
        linked.reviewCount = 7
        linked.lastReviewedAt = "2026-12-06T05:00:00.000Z"
        let session = LocalStudySession(dto: StudySessionDTO(id: "source", subject: .CN, mode: .STOPWATCH,
            status: .COMPLETED, plannedMinutes: 0, actualSeconds: 120, startedAt: time, endedAt: time,
            source: .IOS, createdAt: time, updatedAt: time, reviewStatus: .REVIEWED, reviewCount: 2))
        context.insert(session)
        context.insert(standalone)
        context.insert(linked)
        try context.save()
        let backup = try JSONDecoder().decode(Backup.self, from: coordinator.exportLocalBackupJSON())
        XCTAssertEqual(backup.reviewCards.count, 2)
        let independentCopy = try XCTUnwrap(backup.reviewCards.first { $0.id == standalone.id })
        XCTAssertNil(independentCopy.sourceSessionId)
        XCTAssertEqual(independentCopy.reviewHtml, standalone.reviewHtml)
        let linkedCopy = try XCTUnwrap(backup.reviewCards.first { $0.id == linked.id })
        XCTAssertEqual(linkedCopy.sourceSessionId, "source")
        XCTAssertEqual(linkedCopy.reviewStatus, .PENDING)
        XCTAssertEqual(linkedCopy.reviewCount, 7)
        XCTAssertEqual(linkedCopy.lastReviewedAt, linked.lastReviewedAt)
        XCTAssertEqual(backup.sessions.count, 1)
        XCTAssertEqual(backup.sessions.first?.actualSeconds, 120)
        XCTAssertEqual(backup.sessions.first?.reviewCount, 2)
        XCTAssertTrue(backup.tasks.isEmpty)
    }

}

private actor ReplayReviewTransport: SyncTransport {
    private var reject = true
    private(set) var requestCount = 0
    private let response: SyncResponseDTO
    init(response: SyncResponseDTO) { self.response = response }
    func allowRequests() { reject = false }
    func ping(baseURL: URL, token: String) async throws -> PingResponseDTO {
        throw SyncTransportError.networkUnavailable("No network in tests")
    }
    func sync(baseURL: URL, token: String, request: SyncRequestDTO) async throws -> SyncResponseDTO {
        requestCount += 1
        if reject { throw SyncTransportError.clientError(statusCode: 403, code: nil, message: "Gateway policy") }
        return response
    }
}
