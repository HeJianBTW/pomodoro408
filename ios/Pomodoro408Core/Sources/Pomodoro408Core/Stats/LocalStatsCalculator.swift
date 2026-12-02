import Foundation

public struct SubjectStatItem: Equatable, Sendable, Identifiable {
    public var id: Subject408 { subject }
    public var subject: Subject408
    public var actualSeconds: Int
    public var shareOfCore: Double
    public var completedPomodoros: Int
    public var interruptedCount: Int
}

public struct DailyStatItem: Equatable, Sendable, Identifiable {
    public var id: String { date }
    public var date: String
    public var actualSeconds: Int
    public var completedPomodoros: Int
    public var interruptedCount: Int
}

public struct TaskStatItem: Equatable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var actualSeconds: Int
    public var sessionCount: Int
    public var share: Double
}

public struct LocalStudySummary: Equatable, Sendable {
    public var totalActualSeconds: Int
    public var completedPomodoros: Int
    public var interruptedCount: Int
    public var interruptRate: Double
    public var coreSubjects: [SubjectStatItem]
    public var generalActualSeconds: Int
    public var daily: [DailyStatItem]
    public var currentStreakDays: Int
    public var taskBreakdown: [TaskStatItem]
}

public enum LocalStatsCalculator {
    public static func autoCompletedPomodoros(for taskId: String, sessions: [StudySessionDTO]) -> Int {
        sessions.reduce(into: 0) { count, session in
            guard session.deletedAt == nil, session.taskId == taskId else { return }
            if session.status == .COMPLETED || session.status == .MANUAL {
                count += 1
            }
        }
    }

    public static func completedPomodoros(for task: StudyTaskDTO, sessions: [StudySessionDTO]) -> Int {
        let auto = autoCompletedPomodoros(for: task.id, sessions: sessions)
        return max(0, auto + task.manualPomodoroAdjustment)
    }

    public static func computeSummary(
        sessions: [StudySessionDTO],
        fromDate: String?,
        toDate: String?,
        timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current,
        referenceDate: Date = Date()
    ) -> LocalStudySummary {
        var totalSeconds = 0
        var completedPomodoros = 0
        var completedNonManual = 0
        var interruptedCount = 0
        var generalSeconds = 0

        var subjectSeconds: [Subject408: Int] = Dictionary(uniqueKeysWithValues: Subject408.coreSubjects.map { ($0, 0) })
        var subjectCompleted: [Subject408: Int] = Dictionary(uniqueKeysWithValues: Subject408.coreSubjects.map { ($0, 0) })
        var subjectInterrupted: [Subject408: Int] = Dictionary(uniqueKeysWithValues: Subject408.coreSubjects.map { ($0, 0) })
        var taskBuckets: [String: (seconds: Int, count: Int)] = [:]

        var dailyMap: [String: (seconds: Int, completed: Int, interrupted: Int)] = [:]
        if let from = fromDate,
           let to = toDate,
           let fromDay = UtcTimestamp.parseCalendarDayNumber(from),
           let toDay = UtcTimestamp.parseCalendarDayNumber(to),
           fromDay <= toDay,
           (toDay - fromDay + 1) <= 366 {
            for dayNum in fromDay...toDay {
                dailyMap[UtcTimestamp.formatCalendarDayNumber(dayNum)] = (0, 0, 0)
            }
        }
        var allActiveDaySet: Set<String> = []

        for session in sessions where session.deletedAt == nil {
            guard let started = try? UtcTimestamp.parse(session.startedAt) else { continue }
            let dayStr = UtcTimestamp.localCalendarDateString(started, timeZone: timeZone)
            if session.actualSeconds > 0 {
                allActiveDaySet.insert(dayStr)
            }
            if let from = fromDate, dayStr < from { continue }
            if let to = toDate, dayStr > to { continue }

            let sec = session.actualSeconds
            totalSeconds += sec
            let isCompletedOrManual = (session.status == .COMPLETED || session.status == .MANUAL)
            let isCompleted = (session.status == .COMPLETED)
            let isInterrupted = (session.status == .INTERRUPTED)

            if isCompletedOrManual { completedPomodoros += 1 }
            if isCompleted { completedNonManual += 1 }
            if isInterrupted { interruptedCount += 1 }

            if session.subject == .GENERAL {
                generalSeconds += sec
            } else {
                subjectSeconds[session.subject, default: 0] += sec
                if isCompletedOrManual { subjectCompleted[session.subject, default: 0] += 1 }
                if isInterrupted { subjectInterrupted[session.subject, default: 0] += 1 }
            }

            var bucket = dailyMap[dayStr] ?? (0, 0, 0)
            bucket.seconds += sec
            if isCompletedOrManual { bucket.completed += 1 }
            if isInterrupted { bucket.interrupted += 1 }
            dailyMap[dayStr] = bucket

            let taskName = CustomTaskResolver.displayName(topicTag: session.topicTag, subject: session.subject)
            var tBucket = taskBuckets[taskName] ?? (0, 0)
            tBucket.seconds += sec
            tBucket.count += 1
            taskBuckets[taskName] = tBucket
        }

        let coreTotal = Subject408.coreSubjects.reduce(0) { $0 + (subjectSeconds[$1] ?? 0) }
        let coreItems = Subject408.coreSubjects.map { subject -> SubjectStatItem in
            let sec = subjectSeconds[subject] ?? 0
            let share = coreTotal == 0 ? 0.0 : Double(sec) / Double(coreTotal)
            return SubjectStatItem(
                subject: subject,
                actualSeconds: sec,
                shareOfCore: share,
                completedPomodoros: subjectCompleted[subject] ?? 0,
                interruptedCount: subjectInterrupted[subject] ?? 0
            )
        }

        let denom = completedNonManual + interruptedCount
        let interruptRate = denom == 0 ? 0.0 : Double(interruptedCount) / Double(denom)

        let dailyItems = dailyMap.keys.sorted().map { dateStr -> DailyStatItem in
            let b = dailyMap[dateStr]!
            return DailyStatItem(
                date: dateStr,
                actualSeconds: b.seconds,
                completedPomodoros: b.completed,
                interruptedCount: b.interrupted
            )
        }

        let streak = computeStreakDays(activeDays: allActiveDaySet, referenceDate: referenceDate, timeZone: timeZone)

        let taskBreakdown = taskBuckets
            .map { name, data -> TaskStatItem in
                let share = totalSeconds == 0 ? 0.0 : Double(data.seconds) / Double(totalSeconds)
                return TaskStatItem(
                    name: name,
                    actualSeconds: data.seconds,
                    sessionCount: data.count,
                    share: share
                )
            }
            .sorted { lhs, rhs in
                if lhs.actualSeconds != rhs.actualSeconds {
                    return lhs.actualSeconds > rhs.actualSeconds
                }
                return lhs.name < rhs.name
            }

        return LocalStudySummary(
            totalActualSeconds: totalSeconds,
            completedPomodoros: completedPomodoros,
            interruptedCount: interruptedCount,
            interruptRate: interruptRate,
            coreSubjects: coreItems,
            generalActualSeconds: generalSeconds,
            daily: dailyItems,
            currentStreakDays: streak,
            taskBreakdown: taskBreakdown
        )
    }

    private static func computeStreakDays(activeDays: Set<String>, referenceDate: Date, timeZone: TimeZone) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        var cursor = referenceDate
        var streak = 0
        while true {
            let dayStr = UtcTimestamp.localCalendarDateString(cursor, timeZone: timeZone)
            if activeDays.contains(dayStr) {
                streak += 1
                guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
                cursor = prev
            } else {
                break
            }
        }
        return streak
    }
}
