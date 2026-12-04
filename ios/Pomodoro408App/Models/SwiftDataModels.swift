import Foundation
import Pomodoro408Core
import SwiftData

@Model
final class LocalStudySession {
    @Attribute(.unique) var id: String
    var subjectRaw: String
    var topicTag: String?
    var taskId: String?
    var modeRaw: String
    var statusRaw: String
    var plannedMinutes: Int
    var actualSeconds: Int
    var startedAt: String
    var endedAt: String
    var interruptReason: String?
    var note: String?
    var sourceRaw: String
    var createdAt: String
    var updatedAt: String
    var syncSeq: Int64?
    var deletedAt: String?
    var reviewHtml: String?
    var reviewStatusRaw: String?
    var reviewCount: Int = 0
    var lastReviewedAt: String?
    var localRevision: Int
    var syncStateRaw: String

    init(dto: StudySessionDTO, localRevision: Int = 1, syncState: SyncState = .PENDING) {
        self.id = dto.id
        self.subjectRaw = dto.subject.rawValue
        self.topicTag = dto.topicTag
        self.taskId = dto.taskId
        self.modeRaw = dto.mode.rawValue
        self.statusRaw = dto.status.rawValue
        self.plannedMinutes = dto.plannedMinutes
        self.actualSeconds = dto.actualSeconds
        self.startedAt = dto.startedAt
        self.endedAt = dto.endedAt
        self.interruptReason = dto.interruptReason
        self.note = dto.note
        self.sourceRaw = dto.source.rawValue
        self.createdAt = dto.createdAt
        self.updatedAt = dto.updatedAt
        self.syncSeq = dto.syncSeq
        self.deletedAt = dto.deletedAt
        self.reviewHtml = dto.reviewHtml
        self.reviewStatusRaw = dto.reviewStatus?.rawValue
        self.reviewCount = dto.reviewCount ?? 0
        self.lastReviewedAt = dto.lastReviewedAt
        self.localRevision = localRevision
        self.syncStateRaw = syncState.rawValue
    }

    var subject: Subject408 {
        Subject408(rawValue: subjectRaw) ?? .GENERAL
    }

    var syncState: SyncState {
        get { SyncState(rawValue: syncStateRaw) ?? .PENDING }
        set { syncStateRaw = newValue.rawValue }
    }

    var reviewStatus: ReviewStatus? {
        get { reviewStatusRaw.flatMap(ReviewStatus.init(rawValue:)) }
        set { reviewStatusRaw = newValue?.rawValue }
    }

    var hasReviewCard: Bool {
        guard let html = reviewHtml else { return false }
        return !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Extracts the clean <h1> (or <title>) heading from reviewHtml for list display.
    var reviewDisplayTitle: String {
        guard let html = reviewHtml, !html.isEmpty else {
            return CustomTaskResolver.displayName(topicTag: topicTag, subject: subject)
        }
        if let h1 = Self.extractHtmlTagText(tag: "h1", from: html), !h1.isEmpty {
            return h1
        }
        if let title = Self.extractHtmlTagText(tag: "title", from: html), !title.isEmpty {
            return title
        }
        return CustomTaskResolver.displayName(topicTag: topicTag, subject: subject)
    }

    private static func extractHtmlTagText(tag: String, from html: String) -> String? {
        let pattern = "<\(tag)[^>]*>([\\s\\S]*?)</\(tag)>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html) else {
            return nil
        }
        let inner = String(html[range])
        let stripped = inner.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? nil : stripped
    }

    func toDTO() -> StudySessionDTO {
        StudySessionDTO(
            id: id,
            subject: Subject408(rawValue: subjectRaw) ?? .GENERAL,
            topicTag: topicTag,
            taskId: taskId,
            mode: SessionMode(rawValue: modeRaw) ?? .POMODORO,
            status: SessionStatus(rawValue: statusRaw) ?? .COMPLETED,
            plannedMinutes: plannedMinutes,
            actualSeconds: actualSeconds,
            startedAt: startedAt,
            endedAt: endedAt,
            interruptReason: interruptReason,
            note: note,
            source: SessionSource(rawValue: sourceRaw) ?? .IOS,
            createdAt: createdAt,
            updatedAt: updatedAt,
            syncSeq: syncSeq,
            deletedAt: deletedAt,
            reviewHtml: reviewHtml,
            reviewStatus: reviewStatus,
            reviewCount: reviewCount,
            lastReviewedAt: lastReviewedAt
        )
    }

    func apply(from dto: StudySessionDTO) {
        subjectRaw = dto.subject.rawValue
        topicTag = dto.topicTag
        taskId = dto.taskId
        modeRaw = dto.mode.rawValue
        statusRaw = dto.status.rawValue
        plannedMinutes = dto.plannedMinutes
        actualSeconds = dto.actualSeconds
        startedAt = dto.startedAt
        endedAt = dto.endedAt
        interruptReason = dto.interruptReason
        note = dto.note
        sourceRaw = dto.source.rawValue
        createdAt = dto.createdAt
        updatedAt = dto.updatedAt
        syncSeq = dto.syncSeq
        deletedAt = dto.deletedAt
        reviewHtml = dto.reviewHtml
        reviewStatusRaw = dto.reviewStatus?.rawValue
        reviewCount = dto.reviewCount ?? 0
        lastReviewedAt = dto.lastReviewedAt
    }
}

@Model
final class LocalStudyTask {
    @Attribute(.unique) var id: String
    var title: String
    var subjectRaw: String
    var topicTag: String?
    var statusRaw: String
    var estimatedPomodoros: Int
    var manualPomodoroAdjustment: Int
    var dueDate: String?
    var note: String?
    var createdAt: String
    var updatedAt: String
    var syncSeq: Int64?
    var deletedAt: String?
    var localRevision: Int
    var syncStateRaw: String

    init(dto: StudyTaskDTO, localRevision: Int = 1, syncState: SyncState = .PENDING) {
        self.id = dto.id
        self.title = dto.title
        self.subjectRaw = dto.subject.rawValue
        self.topicTag = dto.topicTag
        self.statusRaw = dto.status.rawValue
        self.estimatedPomodoros = dto.estimatedPomodoros
        self.manualPomodoroAdjustment = dto.manualPomodoroAdjustment
        self.dueDate = dto.dueDate
        self.note = dto.note
        self.createdAt = dto.createdAt
        self.updatedAt = dto.updatedAt
        self.syncSeq = dto.syncSeq
        self.deletedAt = dto.deletedAt
        self.localRevision = localRevision
        self.syncStateRaw = syncState.rawValue
    }

    var subject: Subject408 {
        Subject408(rawValue: subjectRaw) ?? .GENERAL
    }

    var status: TaskStatus {
        TaskStatus(rawValue: statusRaw) ?? .TODO
    }

    var syncState: SyncState {
        get { SyncState(rawValue: syncStateRaw) ?? .PENDING }
        set { syncStateRaw = newValue.rawValue }
    }

    func toDTO() -> StudyTaskDTO {
        StudyTaskDTO(
            id: id,
            title: title,
            subject: Subject408(rawValue: subjectRaw) ?? .GENERAL,
            topicTag: topicTag,
            status: TaskStatus(rawValue: statusRaw) ?? .TODO,
            estimatedPomodoros: estimatedPomodoros,
            manualPomodoroAdjustment: manualPomodoroAdjustment,
            completedPomodoros: nil,
            dueDate: dueDate,
            note: note,
            createdAt: createdAt,
            updatedAt: updatedAt,
            syncSeq: syncSeq,
            deletedAt: deletedAt
        )
    }

    func apply(from dto: StudyTaskDTO) {
        title = dto.title
        subjectRaw = dto.subject.rawValue
        topicTag = dto.topicTag
        statusRaw = dto.status.rawValue
        estimatedPomodoros = dto.estimatedPomodoros
        manualPomodoroAdjustment = dto.manualPomodoroAdjustment
        dueDate = dto.dueDate
        note = dto.note
        createdAt = dto.createdAt
        updatedAt = dto.updatedAt
        syncSeq = dto.syncSeq
        deletedAt = dto.deletedAt
    }
}

@Model
final class LocalActiveTimerState {
    @Attribute(.unique) var key: String
    var sessionId: String
    var stateRaw: String
    var modeRaw: String
    var plannedSeconds: Int
    var accumulatedSeconds: Int
    var startedAt: Date
    var segmentStartedAt: Date
    var subjectRaw: String
    var topicTag: String?
    var taskId: String?

    init(state: ActiveTimerState) {
        self.key = "active"
        self.sessionId = state.sessionId
        self.stateRaw = state.state.rawValue
        self.modeRaw = state.mode.rawValue
        self.plannedSeconds = state.plannedSeconds
        self.accumulatedSeconds = state.accumulatedSeconds
        self.startedAt = state.startedAt
        self.segmentStartedAt = state.segmentStartedAt
        self.subjectRaw = state.subject.rawValue
        self.topicTag = state.topicTag
        self.taskId = state.taskId
    }

    func toCoreState() -> ActiveTimerState {
        ActiveTimerState(
            sessionId: sessionId,
            state: TimerRunState(rawValue: stateRaw) ?? .RUNNING,
            mode: SessionMode(rawValue: modeRaw) ?? .POMODORO,
            plannedSeconds: plannedSeconds,
            accumulatedSeconds: accumulatedSeconds,
            startedAt: startedAt,
            segmentStartedAt: segmentStartedAt,
            subject: Subject408(rawValue: subjectRaw) ?? .DS,
            topicTag: topicTag,
            taskId: taskId
        )
    }

    func update(from state: ActiveTimerState) {
        sessionId = state.sessionId
        stateRaw = state.state.rawValue
        modeRaw = state.mode.rawValue
        plannedSeconds = state.plannedSeconds
        accumulatedSeconds = state.accumulatedSeconds
        startedAt = state.startedAt
        segmentStartedAt = state.segmentStartedAt
        subjectRaw = state.subject.rawValue
        topicTag = state.topicTag
        taskId = state.taskId
    }
}

@Model
final class LocalSyncMetadata {
    @Attribute(.unique) var key: String
    var lastSyncSeq: Int64
    var lastSyncAt: String?
    var lastError: String?

    init(lastSyncSeq: Int64 = 0, lastSyncAt: String? = nil, lastError: String? = nil) {
        self.key = "sync"
        self.lastSyncSeq = lastSyncSeq
        self.lastSyncAt = lastSyncAt
        self.lastError = lastError
    }
}
