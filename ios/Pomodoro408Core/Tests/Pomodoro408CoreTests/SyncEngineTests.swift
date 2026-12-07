import Foundation
import Testing
@testable import Pomodoro408Core

actor MockLocalSyncStore: SyncLocalStore {
    struct LocalTaskRecord {
        var dto: StudyTaskDTO
        var localRevision: Int
        var syncState: SyncState
    }

    struct LocalSessionRecord {
        var dto: StudySessionDTO
        var localRevision: Int
        var syncState: SyncState
    }

    struct LocalReviewCardRecord {
        var dto: ReviewCardDTO
        var localRevision: Int
        var syncState: SyncState
    }

    var lastSyncSeq: Int64 = 0
    var tasks: [String: LocalTaskRecord] = [:]
    var sessions: [String: LocalSessionRecord] = [:]
    var reviewCards: [String: LocalReviewCardRecord] = [:]
    var reviewCardsAfterSeq: Int64 = 0
    var lastError: String?

    func putTask(_ dto: StudyTaskDTO, syncState: SyncState = .PENDING) {
        let nextRev = (tasks[dto.id]?.localRevision ?? 0) + 1
        tasks[dto.id] = LocalTaskRecord(dto: dto, localRevision: nextRev, syncState: syncState)
    }

    func putSession(_ dto: StudySessionDTO, syncState: SyncState = .PENDING) {
        let nextRev = (sessions[dto.id]?.localRevision ?? 0) + 1
        sessions[dto.id] = LocalSessionRecord(dto: dto, localRevision: nextRev, syncState: syncState)
    }

    func putReviewCard(_ dto: ReviewCardDTO, syncState: SyncState = .PENDING) {
        let nextRev = (reviewCards[dto.id]?.localRevision ?? 0) + 1
        reviewCards[dto.id] = LocalReviewCardRecord(dto: dto, localRevision: nextRev, syncState: syncState)
    }

    func setCursors(global: Int64, reviewCards: Int64) {
        lastSyncSeq = global
        reviewCardsAfterSeq = reviewCards
    }

    func loadSyncSnapshot(expectedGeneration: Int? = nil) async throws -> LocalSyncSnapshot {
        let pendingTasks = tasks.values
            .filter { $0.syncState == .PENDING }
            .map { PendingTaskSnapshot(dto: $0.dto, localRevision: $0.localRevision) }
        let pendingSessions = sessions.values
            .filter { $0.syncState == .PENDING }
            .map { PendingSessionSnapshot(dto: $0.dto, localRevision: $0.localRevision) }
        let pendingReviewCards = reviewCards.values
            .filter { $0.syncState == .PENDING }
            .map { PendingReviewCardSnapshot(dto: $0.dto, localRevision: $0.localRevision) }
        return LocalSyncSnapshot(
            lastSyncSeq: lastSyncSeq,
            pendingTasks: pendingTasks,
            pendingSessions: pendingSessions,
            reviewCardsAfterSeq: reviewCardsAfterSeq,
            pendingReviewCards: pendingReviewCards
        )
    }

    func applySyncResult(_ payload: SyncApplyPayload) async throws {
        let acceptedTaskSet = Set(payload.response.acceptedTaskIds)
        let acceptedSessionSet = Set(payload.response.acceptedSessionIds)
        let acceptedReviewCardSet = Set(payload.response.acceptedReviewCardIds)

        for serverTask in payload.response.tasks {
            if let existing = tasks[serverTask.id],
               serverTask.deletedAt == nil,
               existing.syncState == .PENDING {
                let uploadedRev = payload.uploadedTaskRevisions[serverTask.id]
                if uploadedRev == nil || existing.localRevision > uploadedRev! {
                    // Keep newer in-flight local edit (whether previously SYNCED or PENDING)
                    continue
                }
            }
            let rev = tasks[serverTask.id]?.localRevision ?? 1
            tasks[serverTask.id] = LocalTaskRecord(dto: serverTask, localRevision: rev, syncState: .SYNCED)
        }

        for (id, uploadedRev) in payload.uploadedTaskRevisions {
            guard var local = tasks[id], local.localRevision == uploadedRev else { continue }
            if acceptedTaskSet.contains(id) {
                local.syncState = .SYNCED
                tasks[id] = local
            }
        }

        for serverSession in payload.response.sessions {
            if let existing = sessions[serverSession.id],
               serverSession.deletedAt == nil,
               existing.syncState == .PENDING {
                let uploadedRev = payload.uploadedSessionRevisions[serverSession.id]
                if uploadedRev == nil || existing.localRevision > uploadedRev! {
                    continue
                }
            }
            let rev = sessions[serverSession.id]?.localRevision ?? 1
            sessions[serverSession.id] = LocalSessionRecord(dto: serverSession, localRevision: rev, syncState: .SYNCED)
        }

        for (id, uploadedRev) in payload.uploadedSessionRevisions {
            guard var local = sessions[id], local.localRevision == uploadedRev else { continue }
            if acceptedSessionSet.contains(id) {
                local.syncState = .SYNCED
                sessions[id] = local
            }
        }

        for serverCard in payload.response.reviewCards {
            if let existing = reviewCards[serverCard.id], existing.syncState == .PENDING {
                let uploadedRev = payload.uploadedReviewCardRevisions[serverCard.id]
                if uploadedRev == nil || existing.localRevision > uploadedRev! {
                    continue
                }
            }
            let revision = reviewCards[serverCard.id]?.localRevision ?? 1
            reviewCards[serverCard.id] = LocalReviewCardRecord(dto: serverCard, localRevision: revision, syncState: .SYNCED)
        }

        for (id, uploadedRev) in payload.uploadedReviewCardRevisions {
            guard var local = reviewCards[id], local.localRevision == uploadedRev else { continue }
            if acceptedReviewCardSet.contains(id) {
                local.syncState = .SYNCED
                reviewCards[id] = local
            }
        }

        lastSyncSeq = max(lastSyncSeq, payload.response.latestSyncSeq)
        if payload.response.reviewCardsFieldPresent {
            reviewCardsAfterSeq = max(reviewCardsAfterSeq, payload.response.latestSyncSeq)
        }
        lastError = nil
    }

    func markSyncFailure(
        taskRevisions: [String: Int],
        sessionRevisions: [String: Int],
        reviewCardRevisions: [String: Int],
        message: String,
        isClientError: Bool,
        storeGeneration: Int? = nil
    ) async throws {
        lastError = message
        guard isClientError else { return }
        for (id, rev) in taskRevisions {
            if var rec = tasks[id], rec.localRevision == rev {
                rec.syncState = .FAILED
                tasks[id] = rec
            }
        }
        for (id, rev) in sessionRevisions {
            if var rec = sessions[id], rec.localRevision == rev {
                rec.syncState = .FAILED
                sessions[id] = rec
            }
        }
        for (id, rev) in reviewCardRevisions {
            if var record = reviewCards[id], record.localRevision == rev {
                record.syncState = .FAILED
                reviewCards[id] = record
            }
        }
    }
}

actor StubSyncTransport: SyncTransport {
    var handler: @Sendable (SyncRequestDTO) async throws -> SyncResponseDTO
    var callCount = 0
    var lastRequest: SyncRequestDTO?

    init(handler: @escaping @Sendable (SyncRequestDTO) async throws -> SyncResponseDTO) {
        self.handler = handler
    }

    func setHandler(_ newHandler: @escaping @Sendable (SyncRequestDTO) async throws -> SyncResponseDTO) {
        self.handler = newHandler
    }

    func ping(baseURL: URL, token: String) async throws -> PingResponseDTO {
        PingResponseDTO(status: "ok", serverTime: "2026-11-30T12:00:00.000Z")
    }

    func sync(baseURL: URL, token: String, request: SyncRequestDTO) async throws -> SyncResponseDTO {
        callCount += 1
        lastRequest = request
        return try await handler(request)
    }
}

@Suite("SyncEngine")
struct SyncEngineTests {

    private let baseURL = URL(string: "https://example.com")!

    @Test("In-flight local edit is preserved and not swallowed by delayed sync response")
    func inFlightLocalEditIsNotSwallowed() async throws {
        let store = MockLocalSyncStore()
        let taskId = "22222222-2222-4222-8222-222222222222"
        let initialTask = StudyTaskDTO(
            id: taskId,
            title: "Original Title",
            subject: .DS,
            createdAt: "2026-11-30T08:00:00.000Z",
            updatedAt: "2026-11-30T08:00:00.000Z"
        )
        await store.putTask(initialTask)

        let transport = StubSyncTransport { req in
            // Simulate user editing the task locally while HTTP request is in-flight
            var edited = initialTask
            edited.title = "Edited Mid-Flight"
            edited.updatedAt = "2026-11-30T08:01:00.000Z"
            await store.putTask(edited)

            var serverEcho = initialTask
            serverEcho.syncSeq = 1
            return SyncResponseDTO(
                latestSyncSeq: 1,
                serverTime: "2026-11-30T08:00:05.000Z",
                acceptedTaskIds: [taskId],
                acceptedSessionIds: [],
                tasks: [serverEcho],
                sessions: []
            )
        }

        let engine = SyncEngine(transport: transport, store: store)
        let outcome = try await engine.syncNow(baseURL: baseURL, token: "tok")
        guard case .synced = outcome else {
            Issue.record("Expected synced outcome")
            return
        }

        let stored = await store.tasks[taskId]
        #expect(stored?.dto.title == "Edited Mid-Flight")
        #expect(stored?.syncState == .PENDING)
        #expect(await store.lastSyncSeq == 1)
    }

    @Test("Upload-success disconnect retransmission is idempotent")
    func disconnectRetransmissionIsIdempotent() async throws {
        let store = MockLocalSyncStore()
        let sessionId = "33333333-3333-4333-8333-333333333333"
        let session = StudySessionDTO(
            id: sessionId,
            subject: .OS,
            mode: .POMODORO,
            status: .COMPLETED,
            plannedMinutes: 25,
            actualSeconds: 1500,
            startedAt: "2026-11-30T08:00:00.000Z",
            endedAt: "2026-11-30T08:25:00.000Z",
            source: .IOS,
            createdAt: "2026-11-30T08:25:00.000Z",
            updatedAt: "2026-11-30T08:25:00.000Z"
        )
        await store.putSession(session)

        // First attempt: server persisted it, but network dropped before response arrived
        let transport = StubSyncTransport { _ in
            throw SyncTransportError.networkUnavailable("connection reset")
        }
        let engine = SyncEngine(transport: transport, store: store)
        let firstOutcome = try await engine.syncNow(baseURL: baseURL, token: "tok")
        #expect(firstOutcome == .retryableError("connection reset"))
        #expect(await store.sessions[sessionId]?.syncState == .PENDING)

        // Second attempt: retransmit same session; server accepts idempotently without duplicating
        await transport.setHandler { req in
            #expect(req.sessions.count == 1)
            #expect(req.sessions[0].id == sessionId)
            var acked = session
            acked.syncSeq = 1
            return SyncResponseDTO(
                latestSyncSeq: 1,
                serverTime: "2026-11-30T08:25:05.000Z",
                acceptedTaskIds: [],
                acceptedSessionIds: [sessionId],
                tasks: [],
                sessions: [acked]
            )
        }
        let secondOutcome = try await engine.syncNow(baseURL: baseURL, token: "tok")
        guard case .synced = secondOutcome else {
            Issue.record("Expected retry to succeed")
            return
        }
        #expect(await store.sessions.count == 1)
        #expect(await store.sessions[sessionId]?.syncState == .SYNCED)
        #expect(await store.lastSyncSeq == 1)
    }

    @Test("4xx marks FAILED while 5xx keeps PENDING for retry")
    func distinguishesClient4xxAndServer5xx() async throws {
        let store = MockLocalSyncStore()
        let taskId = "44444444-4444-4444-8444-444444444444"
        let task = StudyTaskDTO(
            id: taskId,
            title: "Test 4xx/5xx",
            subject: .CO,
            createdAt: "2026-11-30T08:00:00.000Z",
            updatedAt: "2026-11-30T08:00:00.000Z"
        )
        await store.putTask(task)

        let transport = StubSyncTransport { _ in
            throw SyncTransportError.serverError(statusCode: 503, message: "Service Unavailable")
        }
        let engine = SyncEngine(transport: transport, store: store)
        let r503 = try await engine.syncNow(baseURL: baseURL, token: "tok")
        #expect(r503 == .retryableError("Service Unavailable"))
        #expect(await store.tasks[taskId]?.syncState == .PENDING)

        await transport.setHandler { _ in
            throw SyncTransportError.clientError(statusCode: 400, code: "CLOCK_SKEW_TOO_LARGE", message: "Fast clock")
        }
        let rSkew = try await engine.syncNow(baseURL: baseURL, token: "tok")
        #expect(rSkew == .clientError(statusCode: 400, code: "CLOCK_SKEW_TOO_LARGE", message: "Fast clock"))
        // Clock skew must NOT permanently poison pending records into FAILED
        #expect(await store.tasks[taskId]?.syncState == .PENDING)

        await transport.setHandler { _ in
            throw SyncTransportError.clientError(statusCode: 400, code: "VALIDATION_ERROR", message: "Bad request")
        }
        let r400 = try await engine.syncNow(baseURL: baseURL, token: "tok")
        #expect(r400 == .clientError(statusCode: 400, code: "VALIDATION_ERROR", message: "Bad request"))
        #expect(await store.tasks[taskId]?.syncState == .FAILED)
    }

    @Test("Session upload omits server-owned reviewHtml and every KnowledgeMap408 node matches its own title")
    func uploadOmitsReviewHtmlAndKnowledgeMapSelfTitleMatches() throws {
        let dto = StudySessionDTO(
            id: "99999999-9999-4999-8999-999999999999",
            subject: .CN,
            topicTag: "计网 · 网络分类与性能指标",
            mode: .STOPWATCH,
            status: .COMPLETED,
            plannedMinutes: 0,
            actualSeconds: 1200,
            startedAt: "2026-11-30T08:00:00.000Z",
            endedAt: "2026-11-30T08:20:00.000Z",
            source: .IOS,
            createdAt: "2026-11-30T08:20:00.000Z",
            updatedAt: "2026-11-30T08:20:00.000Z",
            syncSeq: 42,
            reviewHtml: "<html><body><h1>Big Card</h1></body></html>",
            reviewStatus: .REVIEWED,
            reviewCount: 2
        )
        let upload = SyncSessionUploadDTO(from: dto)
        #expect(upload.reviewHtml == nil)
        #expect(upload.reviewStatus == .REVIEWED)
        #expect(upload.reviewCount == 2)
        let encoded = try JSONEncoder().encode(upload)
        let fields = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(fields["syncSeq"] as? Int == 42)


        for cat in KnowledgeMap408.catalogs {
            for node in cat.allNodes {
                let s = StudySessionDTO(
                    id: UUID().uuidString.lowercased(),
                    subject: cat.subject,
                    topicTag: "\(cat.subject.shortNameZh) · \(cat.chapters.first { $0.nodes.contains(node) }!.title) · \(node.title)",
                    mode: .STOPWATCH,
                    status: .COMPLETED,
                    plannedMinutes: 0,
                    actualSeconds: 600,
                    startedAt: "2026-11-30T08:00:00.000Z",
                    endedAt: "2026-11-30T08:10:00.000Z",
                    source: .IOS,
                    createdAt: "2026-11-30T08:10:00.000Z",
                    updatedAt: "2026-11-30T08:10:00.000Z"
                )
                let progress = KnowledgeMap408.resolveProgress(for: cat.subject, sessions: [s])
                #expect(progress[node.id]?.state == .learned, "Node \(node.id) (\(node.title)) failed self-title match")
            }
        }
    }

    @Test("Independent review cards light matching 408 nodes and link the card")
    func independentReviewCardProgress() throws {
        #expect(KnowledgeMap408.catalog(for: .CN).allNodes.count == 90)
        let node = try #require(KnowledgeMap408.catalog(for: .CN).allNodes.first { $0.title == "TCP 连接管理" })
        let card = ReviewCardDTO(
            id: "card-1",
            subject: .CN,
            title: node.title,
            rawNote: nil,
            reviewHtml: nil,
            reviewStatus: .PENDING,
            reviewCount: 0,
            createdAt: "2026-12-06T00:00:00.000Z",
            updatedAt: "2026-12-06T00:00:00.000Z"
        )
        let pending = KnowledgeMap408.resolveProgress(for: .CN, sessions: [], reviewCards: [card])
        #expect(pending[node.id]?.state == .learned)
        #expect(pending[node.id]?.linkedCardIds == [card.id])
        #expect(pending[node.id]?.linkedSessionIds.isEmpty == true)

        var reviewedCard = card
        reviewedCard.reviewStatus = .REVIEWED
        reviewedCard.reviewCount = 2
        let reviewed = KnowledgeMap408.resolveProgress(for: .CN, sessions: [], reviewCards: [reviewedCard])
        #expect(reviewed[node.id]?.state == .reviewed)
        #expect(reviewed[node.id]?.reviewCount == 2)
    }

    @Test("Mid-flight edit on previously SYNCED record is preserved and uploaded next round")
    func midFlightEditOnPreviouslySyncedRecordPreserved() async throws {
        let store = MockLocalSyncStore()
        let taskId = "66666666-6666-4666-8666-666666666666"
        let syncedTask = StudyTaskDTO(
            id: taskId,
            title: "Synced v1",
            subject: .DS,
            createdAt: "2026-11-30T08:00:00.000Z",
            updatedAt: "2026-11-30T08:00:00.000Z",
            syncSeq: 1
        )
        await store.putTask(syncedTask, syncState: .SYNCED)

        let transport = StubSyncTransport { req in
            #expect(req.tasks.isEmpty)
            // User edits previously SYNCED task while pull is in flight
            var localEdit = syncedTask
            localEdit.title = "Local Edit v2"
            localEdit.updatedAt = "2026-11-30T08:02:00.000Z"
            await store.putTask(localEdit, syncState: .PENDING)

            var serverVersion = syncedTask
            serverVersion.title = "Server v1.5"
            serverVersion.updatedAt = "2026-11-30T08:01:00.000Z"
            serverVersion.syncSeq = 2
            return SyncResponseDTO(
                latestSyncSeq: 2,
                serverTime: "2026-11-30T08:02:05.000Z",
                acceptedTaskIds: [],
                acceptedSessionIds: [],
                tasks: [serverVersion],
                sessions: []
            )
        }

        let engine = SyncEngine(transport: transport, store: store)
        _ = try await engine.syncNow(baseURL: baseURL, token: "tok")
        #expect(await store.tasks[taskId]?.dto.title == "Local Edit v2")
        #expect(await store.tasks[taskId]?.syncState == .PENDING)

        // Next sync round uploads the preserved local edit
        await transport.setHandler { req in
            #expect(req.tasks.count == 1)
            #expect(req.tasks[0].title == "Local Edit v2")
            var accepted = syncedTask
            accepted.title = "Local Edit v2"
            accepted.syncSeq = 3
            return SyncResponseDTO(
                latestSyncSeq: 3,
                serverTime: "2026-11-30T08:03:00.000Z",
                acceptedTaskIds: [taskId],
                acceptedSessionIds: [],
                tasks: [accepted],
                sessions: []
            )
        }
        _ = try await engine.syncNow(baseURL: baseURL, token: "tok")
        #expect(await store.tasks[taskId]?.syncState == .SYNCED)
        #expect(await store.lastSyncSeq == 3)
    }

    @Test("401 keeps PENDING and SYNC_ITEM_ERROR only fails the offending item")
    func unauthorizedKeepsPendingAndSyncItemErrorIsolatesBadRecord() async throws {
        let store = MockLocalSyncStore()
        let goodId = "77777777-7777-4777-8777-777777777777"
        let badId = "88888888-8888-4888-8888-888888888888"
        await store.putTask(StudyTaskDTO(
            id: goodId, title: "Good", subject: .DS,
            createdAt: "2026-11-30T08:00:00.000Z", updatedAt: "2026-11-30T08:00:00.000Z"
        ))
        await store.putTask(StudyTaskDTO(
            id: badId, title: "Bad", subject: .OS,
            createdAt: "2026-11-30T08:00:00.000Z", updatedAt: "2026-11-30T08:00:00.000Z"
        ))

        let transport = StubSyncTransport { _ in
            throw SyncTransportError.unauthorized("Invalid token")
        }
        let engine = SyncEngine(transport: transport, store: store)
        let r401 = try await engine.syncNow(baseURL: baseURL, token: "bad")
        #expect(r401 == .unauthorized("Invalid token"))
        #expect(await store.tasks[goodId]?.syncState == .PENDING)
        #expect(await store.tasks[badId]?.syncState == .PENDING)

        await transport.setHandler { _ in
            throw SyncTransportError.clientError(
                statusCode: 400,
                code: "SYNC_ITEM_ERROR",
                message: "Invalid field",
                details: ["entityType": "task", "id": badId]
            )
        }
        let rItem = try await engine.syncNow(baseURL: baseURL, token: "good")
        #expect(rItem == .clientError(statusCode: 400, code: "SYNC_ITEM_ERROR", message: "Invalid field"))
        #expect(await store.tasks[badId]?.syncState == .FAILED)
        #expect(await store.tasks[goodId]?.syncState == .PENDING)
    }

    @Test("SYNC_ITEM_ERROR with empty id isolates only the empty-id record and preserves valid sibling")
    func syncItemErrorWithEmptyIdPreservesValidSibling() async throws {
        let store = MockLocalSyncStore()
        let goodId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        await store.putTask(StudyTaskDTO(
            id: "", title: "Empty ID", subject: .DS,
            createdAt: "2026-11-30T08:00:00.000Z", updatedAt: "2026-11-30T08:00:00.000Z"
        ))
        await store.putTask(StudyTaskDTO(
            id: goodId, title: "Valid Task", subject: .CO,
            createdAt: "2026-11-30T08:00:00.000Z", updatedAt: "2026-11-30T08:00:00.000Z"
        ))

        let transport = StubSyncTransport { _ in
            throw SyncTransportError.clientError(
                statusCode: 400,
                code: "SYNC_ITEM_ERROR",
                message: "id must be a valid 36-char UUID",
                details: ["entityType": "task", "id": ""]
            )
        }
        let engine = SyncEngine(transport: transport, store: store)
        let rErr = try await engine.syncNow(baseURL: baseURL, token: "tok")
        #expect(rErr == .clientError(statusCode: 400, code: "SYNC_ITEM_ERROR", message: "id must be a valid 36-char UUID"))
        #expect(await store.tasks[""]?.syncState == .FAILED)
        #expect(await store.tasks[goodId]?.syncState == .PENDING)

        // Next sync uploads only the valid sibling
        await transport.setHandler { req in
            #expect(req.tasks.count == 1)
            #expect(req.tasks[0].id == goodId)
            return SyncResponseDTO(
                latestSyncSeq: 1,
                serverTime: "2026-11-30T08:01:00.000Z",
                acceptedTaskIds: [goodId],
                acceptedSessionIds: [],
                tasks: [],
                sessions: []
            )
        }
        let rNext = try await engine.syncNow(baseURL: baseURL, token: "tok")
        guard case .synced = rNext else {
            Issue.record("Expected valid sibling to sync")
            return
        }
        #expect(await store.tasks[goodId]?.syncState == .SYNCED)
    }

    @Test("Review cards upload with an independent cursor and apply authoritative tombstones")
    func reviewCardSyncRoundTrip() async throws {
        let store = MockLocalSyncStore()
        let id = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        let now = "2026-11-30T08:00:00.000Z"
        let local = ReviewCardDTO(id: id, subject: .CN, topicTag: "IPv4", title: "分片",
                                  rawNote: "MTU", reviewHtml: "<p>DF</p>", createdAt: now,
                                  updatedAt: now, syncSeq: 9, reviewOnlyUpdate: true, reviewBaseSeq: 8)
        await store.putReviewCard(local)
        await store.setCursors(global: 12, reviewCards: 12)
        let deleted = ReviewCardDTO(id: id, subject: .CN, topicTag: "IPv4", title: "分片",
                                    rawNote: "MTU", reviewHtml: "<p>DF</p>", reviewStatus: .PENDING,
                                    createdAt: now, updatedAt: now, syncSeq: 11, deletedAt: now)
        let transport = StubSyncTransport { _ in
            SyncResponseDTO(latestSyncSeq: 13, serverTime: now, acceptedTaskIds: [], acceptedSessionIds: [],
                            tasks: [], sessions: [], acceptedReviewCardIds: [id], reviewCards: [deleted])
        }
        let engine = SyncEngine(transport: transport, store: store)
        let result = try await engine.syncNow(baseURL: baseURL, token: "tok")
        guard case .synced = result else {
            Issue.record("Expected review card sync")
            return
        }
        #expect(await transport.lastRequest?.reviewCardsAfterSeq == 12)
        #expect(await transport.lastRequest?.reviewCards.first?.id == id)
        #expect(await transport.lastRequest?.reviewCards.first?.reviewOnlyUpdate == true)
        #expect(await transport.lastRequest?.reviewCards.first?.reviewBaseSeq == 8)
        #expect(await store.reviewCards[id]?.dto.deletedAt == now)
        #expect(await store.reviewCards[id]?.syncState == .SYNCED)
        #expect(await store.lastSyncSeq == 13)
    }

    @Test("Legacy server response does not advance the independent review card cursor")
    func legacyServerKeepsReviewCardCursor() async throws {
        let store = MockLocalSyncStore()
        await store.setCursors(global: 8, reviewCards: 4)
        let legacyJSON = #"{"latestSyncSeq":10,"serverTime":"2026-11-30T08:01:00.000Z","acceptedTaskIds":[],"acceptedSessionIds":[],"tasks":[],"sessions":[]}"#
        let response = try JSONDecoder().decode(SyncResponseDTO.self, from: Data(legacyJSON.utf8))
        #expect(!response.reviewCardsFieldPresent)
        let engine = SyncEngine(transport: StubSyncTransport { _ in response }, store: store)

        _ = try await engine.syncNow(baseURL: baseURL, token: "tok")

        #expect(await store.lastSyncSeq == 10)
        #expect(await store.reviewCardsAfterSeq == 4)
    }
}
