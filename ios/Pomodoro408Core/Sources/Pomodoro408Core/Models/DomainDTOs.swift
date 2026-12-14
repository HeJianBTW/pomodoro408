import Foundation

public enum SessionMode: String, Codable, CaseIterable, Sendable, Hashable {
    case POMODORO
    case STOPWATCH
}

public enum SessionStatus: String, Codable, CaseIterable, Sendable, Hashable {
    case COMPLETED
    case INTERRUPTED
    case MANUAL
}

public enum SessionSource: String, Codable, CaseIterable, Sendable, Hashable {
    case IOS
    case MCP
    case API
}

public enum TaskStatus: String, Codable, CaseIterable, Sendable, Hashable {
    case TODO
    case IN_PROGRESS
    case DONE
}

public enum SyncState: String, Codable, CaseIterable, Sendable, Hashable {
    case SYNCED
    case PENDING
    case FAILED
}

public enum ReviewStatus: String, Codable, CaseIterable, Sendable, Hashable {
    case PENDING
    case REVIEWED
}

public struct StudySessionDTO: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var subject: Subject408
    public var topicTag: String?
    public var taskId: String?
    public var mode: SessionMode
    public var status: SessionStatus
    public var plannedMinutes: Int
    public var actualSeconds: Int
    public var startedAt: String
    public var endedAt: String
    public var interruptReason: String?
    public var note: String?
    public var source: SessionSource
    public var createdAt: String
    public var updatedAt: String
    public var syncSeq: Int64?
    public var deletedAt: String?
    public var reviewHtml: String?
    public var reviewStatus: ReviewStatus?
    public var reviewCount: Int?
    public var lastReviewedAt: String?

    public init(
        id: String,
        subject: Subject408,
        topicTag: String? = nil,
        taskId: String? = nil,
        mode: SessionMode,
        status: SessionStatus,
        plannedMinutes: Int,
        actualSeconds: Int,
        startedAt: String,
        endedAt: String,
        interruptReason: String? = nil,
        note: String? = nil,
        source: SessionSource,
        createdAt: String,
        updatedAt: String,
        syncSeq: Int64? = nil,
        deletedAt: String? = nil,
        reviewHtml: String? = nil,
        reviewStatus: ReviewStatus? = nil,
        reviewCount: Int? = nil,
        lastReviewedAt: String? = nil
    ) {
        self.id = id
        self.subject = subject
        self.topicTag = topicTag
        self.taskId = taskId
        self.mode = mode
        self.status = status
        self.plannedMinutes = plannedMinutes
        self.actualSeconds = actualSeconds
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.interruptReason = interruptReason
        self.note = note
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.syncSeq = syncSeq
        self.deletedAt = deletedAt
        self.reviewHtml = reviewHtml
        self.reviewStatus = reviewStatus
        self.reviewCount = reviewCount
        self.lastReviewedAt = lastReviewedAt
    }
}

public struct StudyTaskDTO: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var subject: Subject408
    public var topicTag: String?
    public var status: TaskStatus
    public var estimatedPomodoros: Int
    public var manualPomodoroAdjustment: Int
    public var completedPomodoros: Int?
    public var dueDate: String?
    public var note: String?
    public var createdAt: String
    public var updatedAt: String
    public var syncSeq: Int64?
    public var deletedAt: String?

    public init(
        id: String,
        title: String,
        subject: Subject408,
        topicTag: String? = nil,
        status: TaskStatus = .TODO,
        estimatedPomodoros: Int = 1,
        manualPomodoroAdjustment: Int = 0,
        completedPomodoros: Int? = nil,
        dueDate: String? = nil,
        note: String? = nil,
        createdAt: String,
        updatedAt: String,
        syncSeq: Int64? = nil,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.title = title
        self.subject = subject
        self.topicTag = topicTag
        self.status = status
        self.estimatedPomodoros = estimatedPomodoros
        self.manualPomodoroAdjustment = manualPomodoroAdjustment
        self.completedPomodoros = completedPomodoros
        self.dueDate = dueDate
        self.note = note
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.syncSeq = syncSeq
        self.deletedAt = deletedAt
    }
}

public struct ReviewCardDTO: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var sourceSessionId: String?
    public var subject: Subject408
    public var topicTag: String?
    public var title: String
    public var rawNote: String?
    public var reviewHtml: String?
    public var reviewStatus: ReviewStatus
    public var reviewCount: Int
    public var lastReviewedAt: String?
    public var createdAt: String
    public var updatedAt: String
    public var syncSeq: Int64?
    public var deletedAt: String?
    public var reviewOnlyUpdate: Bool?
    public var reviewBaseSeq: Int64?

    public init(id: String, sourceSessionId: String? = nil, subject: Subject408, topicTag: String? = nil,
                title: String, rawNote: String? = nil, reviewHtml: String? = nil,
                reviewStatus: ReviewStatus = .PENDING, reviewCount: Int = 0, lastReviewedAt: String? = nil,
                createdAt: String, updatedAt: String, syncSeq: Int64? = nil, deletedAt: String? = nil,
                reviewOnlyUpdate: Bool? = false, reviewBaseSeq: Int64? = nil) {
        self.id = id
        self.sourceSessionId = sourceSessionId
        self.subject = subject
        self.topicTag = topicTag
        self.title = title
        self.rawNote = rawNote
        self.reviewHtml = reviewHtml
        self.reviewStatus = reviewStatus
        self.reviewCount = reviewCount
        self.lastReviewedAt = lastReviewedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.syncSeq = syncSeq
        self.deletedAt = deletedAt
        self.reviewOnlyUpdate = reviewOnlyUpdate
        self.reviewBaseSeq = reviewBaseSeq
    }
}

public struct SyncTaskUploadDTO: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var subject: Subject408
    public var topicTag: String?
    public var status: TaskStatus
    public var estimatedPomodoros: Int
    public var manualPomodoroAdjustment: Int
    public var dueDate: String?
    public var note: String?
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?

    public init(from task: StudyTaskDTO) {
        self.id = task.id
        self.title = task.title
        self.subject = task.subject
        self.topicTag = task.topicTag
        self.status = task.status
        self.estimatedPomodoros = task.estimatedPomodoros
        self.manualPomodoroAdjustment = task.manualPomodoroAdjustment
        self.dueDate = task.dueDate
        self.note = task.note
        self.createdAt = task.createdAt
        self.updatedAt = task.updatedAt
        self.deletedAt = task.deletedAt
    }
}

public struct SyncSessionUploadDTO: Codable, Equatable, Sendable {
    public var syncSeq: Int64?
    public var id: String
    public var subject: Subject408
    public var topicTag: String?
    public var taskId: String?
    public var mode: SessionMode
    public var status: SessionStatus
    public var plannedMinutes: Int
    public var actualSeconds: Int
    public var startedAt: String
    public var endedAt: String
    public var interruptReason: String?
    public var note: String?
    public var source: SessionSource
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?
    public var reviewHtml: String?
    public var reviewStatus: ReviewStatus?
    public var reviewCount: Int?
    public var lastReviewedAt: String?

    public init(from session: StudySessionDTO) {
        self.syncSeq = session.syncSeq
        self.id = session.id
        self.subject = session.subject
        self.topicTag = session.topicTag
        self.taskId = session.taskId
        self.mode = session.mode
        self.status = session.status
        self.plannedMinutes = session.plannedMinutes
        self.actualSeconds = session.actualSeconds
        self.startedAt = session.startedAt
        self.endedAt = session.endedAt
        self.interruptReason = session.interruptReason
        self.note = session.note
        self.source = session.source
        self.createdAt = session.createdAt
        self.updatedAt = session.updatedAt
        self.deletedAt = session.deletedAt
        // reviewHtml is server-authoritative; omitting it on upload cuts payload ~80x and prevents stale v1 overwrites.
        self.reviewHtml = nil
        self.reviewStatus = session.reviewStatus
        self.reviewCount = session.reviewCount
        self.lastReviewedAt = session.lastReviewedAt
    }
}

public struct SyncRequestDTO: Codable, Equatable, Sendable {
    public var lastSyncSeq: Int64
    public var reviewCardsAfterSeq: Int64
    public var tasks: [SyncTaskUploadDTO]
    public var sessions: [SyncSessionUploadDTO]
    public var reviewCards: [ReviewCardDTO]
    public var autoGenerateCards: Bool?

    public init(lastSyncSeq: Int64, reviewCardsAfterSeq: Int64 = 0,
                tasks: [SyncTaskUploadDTO], sessions: [SyncSessionUploadDTO],
                reviewCards: [ReviewCardDTO] = [], autoGenerateCards: Bool? = nil) {
        self.lastSyncSeq = lastSyncSeq
        self.reviewCardsAfterSeq = reviewCardsAfterSeq
        self.tasks = tasks
        self.sessions = sessions
        self.reviewCards = reviewCards
        self.autoGenerateCards = autoGenerateCards
    }
}

public struct SyncResponseDTO: Codable, Equatable, Sendable {
    public var latestSyncSeq: Int64
    public var serverTime: String
    public var acceptedTaskIds: [String]
    public var acceptedSessionIds: [String]
    public var tasks: [StudyTaskDTO]
    public var sessions: [StudySessionDTO]
    public var acceptedReviewCardIds: [String]
    public var reviewCards: [ReviewCardDTO]
    public var reviewCardsFieldPresent: Bool

    public init(
        latestSyncSeq: Int64,
        serverTime: String,
        acceptedTaskIds: [String],
        acceptedSessionIds: [String],
        tasks: [StudyTaskDTO],
        sessions: [StudySessionDTO],
        acceptedReviewCardIds: [String] = [],
        reviewCards: [ReviewCardDTO] = [],
        reviewCardsFieldPresent: Bool = true
    ) {
        self.latestSyncSeq = latestSyncSeq
        self.serverTime = serverTime
        self.acceptedTaskIds = acceptedTaskIds
        self.acceptedSessionIds = acceptedSessionIds
        self.tasks = tasks
        self.sessions = sessions
        self.acceptedReviewCardIds = acceptedReviewCardIds
        self.reviewCards = reviewCards
        self.reviewCardsFieldPresent = reviewCardsFieldPresent
    }

    private enum CodingKeys: String, CodingKey {
        case latestSyncSeq, serverTime, acceptedTaskIds, acceptedSessionIds, tasks, sessions
        case acceptedReviewCardIds, reviewCards, reviewCardsFieldPresent
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        latestSyncSeq = try values.decode(Int64.self, forKey: .latestSyncSeq)
        serverTime = try values.decode(String.self, forKey: .serverTime)
        acceptedTaskIds = try values.decode([String].self, forKey: .acceptedTaskIds)
        acceptedSessionIds = try values.decode([String].self, forKey: .acceptedSessionIds)
        tasks = try values.decode([StudyTaskDTO].self, forKey: .tasks)
        sessions = try values.decode([StudySessionDTO].self, forKey: .sessions)
        acceptedReviewCardIds = try values.decodeIfPresent([String].self, forKey: .acceptedReviewCardIds) ?? []
        reviewCards = try values.decodeIfPresent([ReviewCardDTO].self, forKey: .reviewCards) ?? []
        reviewCardsFieldPresent = values.contains(.reviewCards)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(latestSyncSeq, forKey: .latestSyncSeq)
        try values.encode(serverTime, forKey: .serverTime)
        try values.encode(acceptedTaskIds, forKey: .acceptedTaskIds)
        try values.encode(acceptedSessionIds, forKey: .acceptedSessionIds)
        try values.encode(tasks, forKey: .tasks)
        try values.encode(sessions, forKey: .sessions)
        try values.encode(acceptedReviewCardIds, forKey: .acceptedReviewCardIds)
        try values.encode(reviewCards, forKey: .reviewCards)
    }
}

public struct PingResponseDTO: Codable, Equatable, Sendable {
    public var status: String
    public var serverTime: String
}

public struct ApiErrorResponseDTO: Codable, Equatable, Sendable {
    public struct ErrorBody: Codable, Equatable, Sendable {
        public var code: String
        public var message: String
        public var details: [String: String]?
        public var timestamp: String?

        private enum CodingKeys: String, CodingKey {
            case code, message, details, timestamp
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.code = try container.decode(String.self, forKey: .code)
            self.message = try container.decode(String.self, forKey: .message)
            self.timestamp = try container.decodeIfPresent(String.self, forKey: .timestamp)
            if let raw = try? container.decodeIfPresent([String: String].self, forKey: .details) {
                self.details = raw
            } else {
                self.details = nil
            }
        }
    }

    public var error: ErrorBody
}
