import Foundation

public struct PendingTaskSnapshot: Equatable, Sendable {
    public var dto: StudyTaskDTO
    public var localRevision: Int

    public init(dto: StudyTaskDTO, localRevision: Int) {
        self.dto = dto
        self.localRevision = localRevision
    }
}

public struct PendingSessionSnapshot: Equatable, Sendable {
    public var dto: StudySessionDTO
    public var localRevision: Int

    public init(dto: StudySessionDTO, localRevision: Int) {
        self.dto = dto
        self.localRevision = localRevision
    }
}

public struct PendingReviewCardSnapshot: Equatable, Sendable {
    public var dto: ReviewCardDTO
    public var localRevision: Int

    public init(dto: ReviewCardDTO, localRevision: Int) {
        self.dto = dto
        self.localRevision = localRevision
    }
}

public struct LocalSyncSnapshot: Equatable, Sendable {
    public var storeGeneration: Int?
    public var lastSyncSeq: Int64
    public var pendingTasks: [PendingTaskSnapshot]
    public var pendingSessions: [PendingSessionSnapshot]
    public var reviewCardsAfterSeq: Int64
    public var pendingReviewCards: [PendingReviewCardSnapshot]

    public init(
        lastSyncSeq: Int64,
        storeGeneration: Int? = nil,
        pendingTasks: [PendingTaskSnapshot],
        pendingSessions: [PendingSessionSnapshot],
        reviewCardsAfterSeq: Int64 = 0,
        pendingReviewCards: [PendingReviewCardSnapshot] = []
    ) {
        self.storeGeneration = storeGeneration
        self.lastSyncSeq = lastSyncSeq
        self.pendingTasks = pendingTasks
        self.pendingSessions = pendingSessions
        self.reviewCardsAfterSeq = reviewCardsAfterSeq
        self.pendingReviewCards = pendingReviewCards
    }
}

public struct SyncApplyPayload: Equatable, Sendable {
    public var uploadedTaskRevisions: [String: Int]
    public var uploadedSessionRevisions: [String: Int]
    public var uploadedReviewCardRevisions: [String: Int]
    public var response: SyncResponseDTO
    public var storeGeneration: Int?

    public init(
        uploadedTaskRevisions: [String: Int],
        uploadedSessionRevisions: [String: Int],
        uploadedReviewCardRevisions: [String: Int] = [:],
        response: SyncResponseDTO,
        storeGeneration: Int? = nil
    ) {
        self.uploadedTaskRevisions = uploadedTaskRevisions
        self.uploadedSessionRevisions = uploadedSessionRevisions
        self.uploadedReviewCardRevisions = uploadedReviewCardRevisions
        self.response = response
        self.storeGeneration = storeGeneration
    }
}

public protocol SyncLocalStore: Sendable {
    func loadSyncSnapshot(expectedGeneration: Int?) async throws -> LocalSyncSnapshot
    func applySyncResult(_ payload: SyncApplyPayload) async throws
    func markSyncFailure(
        taskRevisions: [String: Int],
        sessionRevisions: [String: Int],
        reviewCardRevisions: [String: Int],
        message: String,
        isClientError: Bool,
        storeGeneration: Int?
    ) async throws
}

public enum SyncOutcome: Equatable, Sendable {
    case alreadyInFlight
    case synced(SyncResponseDTO)
    case unauthorized(String)
    case clientError(statusCode: Int, code: String?, message: String)
    case retryableError(String)
}

public actor SyncEngine {
    private let transport: any SyncTransport
    private let store: any SyncLocalStore
    private var inFlight = false

    public init(transport: any SyncTransport, store: any SyncLocalStore) {
        self.transport = transport
        self.store = store
    }

    public func syncNow(
        baseURL: URL,
        token: String,
        expectedStoreGeneration: Int? = nil,
        autoGenerateCards: Bool? = nil
    ) async throws -> SyncOutcome {
        guard !inFlight else {
            return .alreadyInFlight
        }
        inFlight = true
        defer { inFlight = false }

        let snapshot = try await store.loadSyncSnapshot(expectedGeneration: expectedStoreGeneration)
        let taskRevisions = Dictionary(
            uniqueKeysWithValues: snapshot.pendingTasks.map { ($0.dto.id, $0.localRevision) }
        )
        let sessionRevisions = Dictionary(
            uniqueKeysWithValues: snapshot.pendingSessions.map { ($0.dto.id, $0.localRevision) }
        )
        let reviewCardRevisions = Dictionary(
            uniqueKeysWithValues: snapshot.pendingReviewCards.map { ($0.dto.id, $0.localRevision) }
        )

        let request = SyncRequestDTO(
            lastSyncSeq: snapshot.lastSyncSeq,
            reviewCardsAfterSeq: snapshot.reviewCardsAfterSeq,
            tasks: snapshot.pendingTasks.map { SyncTaskUploadDTO(from: $0.dto) },
            sessions: snapshot.pendingSessions.map { SyncSessionUploadDTO(from: $0.dto) },
            reviewCards: snapshot.pendingReviewCards.map(\.dto),
            autoGenerateCards: autoGenerateCards
        )

        do {
            let response = try await transport.sync(baseURL: baseURL, token: token, request: request)
            let payload = SyncApplyPayload(
                uploadedTaskRevisions: taskRevisions,
                uploadedSessionRevisions: sessionRevisions,
                uploadedReviewCardRevisions: reviewCardRevisions,
                response: response,
                storeGeneration: snapshot.storeGeneration
            )
            try await store.applySyncResult(payload)
            return .synced(response)
        } catch let err as SyncTransportError {
            switch err {
            case .unauthorized(let msg):
                // Token error is transient config issue; keep records PENDING so fixing token retries them
                try await store.markSyncFailure(
                    taskRevisions: [:],
                    sessionRevisions: [:],
                    reviewCardRevisions: [:],
                    message: msg,
                    isClientError: false,
                    storeGeneration: snapshot.storeGeneration
                )
                return .unauthorized(msg)
            case .clientError(let status, let code, let msg, let details):
                // Clock skew and rate-limit/timeout 4xx are transient environment issues: keep records PENDING.
                if code == "CLOCK_SKEW_TOO_LARGE" || status == 408 || status == 429 {
                    try await store.markSyncFailure(
                        taskRevisions: [:],
                        sessionRevisions: [:],
                        reviewCardRevisions: [:],
                        message: msg,
                        isClientError: false,
                        storeGeneration: snapshot.storeGeneration
                    )
                    return .clientError(statusCode: status, code: code, message: msg)
                }
                if code == "SYNC_ITEM_ERROR",
                   let entityType = details["entityType"],
                   let failedId = details["id"] {
                    let failedTasks = entityType == "task"
                        ? taskRevisions.filter { $0.key == failedId }
                        : [:]
                    let failedSessions = entityType == "session"
                        ? sessionRevisions.filter { $0.key == failedId }
                        : [:]
                    let failedReviewCards = entityType == "reviewCard"
                        ? reviewCardRevisions.filter { $0.key == failedId }
                        : [:]
                    if !failedTasks.isEmpty || !failedSessions.isEmpty || !failedReviewCards.isEmpty {
                        try await store.markSyncFailure(
                            taskRevisions: failedTasks,
                            sessionRevisions: failedSessions,
                            reviewCardRevisions: failedReviewCards,
                            message: msg,
                            isClientError: true,
                            storeGeneration: snapshot.storeGeneration
                        )
                    } else {
                        try await store.markSyncFailure(
                            taskRevisions: taskRevisions,
                            sessionRevisions: sessionRevisions,
                            reviewCardRevisions: [:],
                            message: msg,
                            isClientError: true,
                            storeGeneration: snapshot.storeGeneration
                        )
                    }
                } else {
                    try await store.markSyncFailure(
                        taskRevisions: taskRevisions,
                        sessionRevisions: sessionRevisions,
                        reviewCardRevisions: [:],
                        message: msg,
                        isClientError: true,
                        storeGeneration: snapshot.storeGeneration
                    )
                }
                return .clientError(statusCode: status, code: code, message: msg)
            case .serverError(_, let msg):
                try await store.markSyncFailure(
                    taskRevisions: taskRevisions,
                    sessionRevisions: sessionRevisions,
                    reviewCardRevisions: reviewCardRevisions,
                    message: msg,
                    isClientError: false,
                    storeGeneration: snapshot.storeGeneration
                )
                return .retryableError(msg)
            case .networkUnavailable(let msg), .decodingError(let msg), .invalidURL(let msg):
                try await store.markSyncFailure(
                    taskRevisions: taskRevisions,
                    sessionRevisions: sessionRevisions,
                    reviewCardRevisions: reviewCardRevisions,
                    message: msg,
                    isClientError: false,
                    storeGeneration: snapshot.storeGeneration
                )
                return .retryableError(msg)
            }
        }
    }
}
