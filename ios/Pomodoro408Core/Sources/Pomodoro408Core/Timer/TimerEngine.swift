import Foundation

public protocol TimerClock: Sendable {
    func now() -> Date
}

public struct SystemTimerClock: TimerClock {
    public init() {}
    public func now() -> Date { Date() }
}

public enum TimerRunState: String, Codable, Equatable, Sendable {
    case RUNNING
    case PAUSED
}

public struct ActiveTimerState: Codable, Equatable, Sendable {
    public var sessionId: String
    public var state: TimerRunState
    public var mode: SessionMode
    public var plannedSeconds: Int
    public var accumulatedSeconds: Int
    public var startedAt: Date
    public var segmentStartedAt: Date
    public var subject: Subject408
    public var topicTag: String?
    public var taskId: String?

    public init(
        sessionId: String,
        state: TimerRunState,
        mode: SessionMode,
        plannedSeconds: Int,
        accumulatedSeconds: Int,
        startedAt: Date,
        segmentStartedAt: Date,
        subject: Subject408,
        topicTag: String? = nil,
        taskId: String? = nil
    ) {
        self.sessionId = sessionId
        self.state = state
        self.mode = mode
        self.plannedSeconds = plannedSeconds
        self.accumulatedSeconds = accumulatedSeconds
        self.startedAt = startedAt
        self.segmentStartedAt = segmentStartedAt
        self.subject = subject
        self.topicTag = topicTag
        self.taskId = taskId
    }
}

public enum TimerEngineError: Error, Equatable, Sendable {
    case invalidPlannedMinutes(Int)
    case invalidStateTransition(String)
}

public enum TimerReconcileResult: Equatable, Sendable {
    case stillActive(ActiveTimerState)
    case settled(StudySessionDTO)
}

public enum TimerSettlementResult: Equatable, Sendable {
    case settled(StudySessionDTO)
    case discardedTooShort(elapsedSeconds: Int)
}

public struct TimerEngine: Sendable {
    public static let minimumRecordableSeconds = 60
    public let clock: any TimerClock

    public init(clock: any TimerClock = SystemTimerClock()) {
        self.clock = clock
    }

    public func start(
        mode: SessionMode,
        plannedMinutes: Int,
        subject: Subject408,
        topicTag: String? = nil,
        taskId: String? = nil,
        sessionId: String = UUID().uuidString.lowercased()
    ) throws -> ActiveTimerState {
        let plannedSeconds: Int
        switch mode {
        case .POMODORO:
            guard (1...180).contains(plannedMinutes) else {
                throw TimerEngineError.invalidPlannedMinutes(plannedMinutes)
            }
            plannedSeconds = plannedMinutes * 60
        case .STOPWATCH:
            plannedSeconds = 0
        }
        let now = clock.now()
        return ActiveTimerState(
            sessionId: sessionId,
            state: .RUNNING,
            mode: mode,
            plannedSeconds: plannedSeconds,
            accumulatedSeconds: 0,
            startedAt: now,
            segmentStartedAt: now,
            subject: subject,
            topicTag: topicTag,
            taskId: taskId
        )
    }

    public func elapsedSeconds(for active: ActiveTimerState, at now: Date? = nil) -> Int {
        let current = now ?? clock.now()
        let base = max(0, active.accumulatedSeconds)
        let rawTotal: Int
        switch active.state {
        case .PAUSED:
            rawTotal = base
        case .RUNNING:
            let interval = current.timeIntervalSince(active.segmentStartedAt)
            let segmentDelta = interval <= 0 ? 0 : Int(floor(interval))
            rawTotal = base + segmentDelta
        }
        if active.mode == .POMODORO {
            return min(active.plannedSeconds, rawTotal)
        }
        return rawTotal
    }

    public func remainingSeconds(for active: ActiveTimerState, at now: Date? = nil) -> Int? {
        guard active.mode == .POMODORO else { return nil }
        return max(0, active.plannedSeconds - elapsedSeconds(for: active, at: now))
    }

    public func expectedEndDate(for active: ActiveTimerState) -> Date? {
        guard active.mode == .POMODORO, active.state == .RUNNING else { return nil }
        let remaining = max(0, active.plannedSeconds - max(0, active.accumulatedSeconds))
        return active.segmentStartedAt.addingTimeInterval(TimeInterval(remaining))
    }

    public func pause(_ active: ActiveTimerState, note: String? = nil) throws -> TimerReconcileResult {
        guard active.state == .RUNNING else {
            throw TimerEngineError.invalidStateTransition("Timer is already paused")
        }
        let now = clock.now()
        if case .settled(let expiredSession) = try reconcile(active, at: now, note: note) {
            return .settled(expiredSession)
        }
        var updated = active
        updated.accumulatedSeconds = elapsedSeconds(for: active, at: now)
        updated.state = .PAUSED
        updated.segmentStartedAt = now
        return .stillActive(updated)
    }

    public func resume(_ active: ActiveTimerState) throws -> ActiveTimerState {
        guard active.state == .PAUSED else {
            throw TimerEngineError.invalidStateTransition("Timer is already running")
        }
        let now = clock.now()
        var updated = active
        updated.state = .RUNNING
        updated.segmentStartedAt = now
        return updated
    }

    public func reconcile(_ active: ActiveTimerState, note: String? = nil) throws -> TimerReconcileResult {
        try reconcile(active, at: clock.now(), note: note)
    }

    private func reconcile(_ active: ActiveTimerState, at now: Date, note: String? = nil) throws -> TimerReconcileResult {
        guard active.state == .RUNNING, active.mode == .POMODORO else {
            return .stillActive(active)
        }
        let remainingBeforeSegment = max(0, active.plannedSeconds - max(0, active.accumulatedSeconds))
        let dueAt = active.segmentStartedAt.addingTimeInterval(TimeInterval(remainingBeforeSegment))
        guard now >= dueAt else {
            return .stillActive(active)
        }
        let session = try buildSession(
            active: active,
            status: .COMPLETED,
            actualSeconds: max(1, active.plannedSeconds),
            endedAt: max(active.startedAt, dueAt),
            interruptReason: nil,
            note: note,
            settledAt: now
        )
        return .settled(session)
    }

    public func finishEarly(
        _ active: ActiveTimerState,
        note: String? = nil,
        endedAt: Date? = nil
    ) throws -> TimerSettlementResult {
        let now = clock.now()
        if case .settled(let expiredSession) = try reconcile(active, at: now, note: note) {
            return .settled(expiredSession)
        }
        let elapsed = elapsedSeconds(for: active, at: now)
        guard elapsed >= Self.minimumRecordableSeconds else {
            return .discardedTooShort(elapsedSeconds: elapsed)
        }
        let effectiveEnd = min(now, max(active.startedAt, endedAt ?? now))
        let session = try buildSession(
            active: active,
            status: .COMPLETED,
            actualSeconds: elapsed,
            endedAt: effectiveEnd,
            interruptReason: nil,
            note: note,
            settledAt: now
        )
        return .settled(session)
    }

    public func interrupt(
        _ active: ActiveTimerState,
        reason: String? = nil,
        note: String? = nil
    ) throws -> TimerSettlementResult {
        let now = clock.now()
        if case .settled(let expiredSession) = try reconcile(active, at: now, note: note) {
            return .settled(expiredSession)
        }
        let elapsed = elapsedSeconds(for: active, at: now)
        guard elapsed >= Self.minimumRecordableSeconds else {
            return .discardedTooShort(elapsedSeconds: elapsed)
        }
        let trimmedReason = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalReason = (trimmedReason?.isEmpty == false) ? trimmedReason : nil
        let session = try buildSession(
            active: active,
            status: .INTERRUPTED,
            actualSeconds: elapsed,
            endedAt: max(active.startedAt, now),
            interruptReason: finalReason,
            note: note,
            settledAt: now
        )
        return .settled(session)
    }

    private func buildSession(
        active: ActiveTimerState,
        status: SessionStatus,
        actualSeconds: Int,
        endedAt: Date,
        interruptReason: String?,
        note: String?,
        settledAt: Date
    ) throws -> StudySessionDTO {
        let startedStr = try UtcTimestamp.format(active.startedAt)
        let endedStr = try UtcTimestamp.format(endedAt)
        let nowStr = try UtcTimestamp.format(settledAt)
        return StudySessionDTO(
            id: active.sessionId,
            subject: active.subject,
            topicTag: active.topicTag,
            taskId: active.taskId,
            mode: active.mode,
            status: status,
            plannedMinutes: active.mode == .POMODORO ? active.plannedSeconds / 60 : 0,
            actualSeconds: actualSeconds,
            startedAt: startedStr,
            endedAt: endedStr,
            interruptReason: interruptReason,
            note: note,
            source: .IOS,
            createdAt: nowStr,
            updatedAt: nowStr,
            syncSeq: nil,
            deletedAt: nil
        )
    }
}
