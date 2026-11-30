import Foundation
import Testing
@testable import Pomodoro408Core

@Suite("LocalStatsCalculator")
struct LocalStatsCalculatorTests {

    @Test("Matches backend stats rules: midnight attribution, core share, manual denominator, streak, task counts")
    func statsAndTaskPomodoroCounts() throws {
        let taskId = "55555555-5555-4555-8555-555555555555"
        let task = StudyTaskDTO(
            id: taskId,
            title: "408 Tree",
            subject: .DS,
            estimatedPomodoros: 5,
            manualPomodoroAdjustment: 0,
            createdAt: "2026-11-29T00:00:00.000Z",
            updatedAt: "2026-11-29T00:00:00.000Z"
        )

        let sessions: [StudySessionDTO] = [
            // Cross-midnight in Asia/Shanghai -> 2026-11-29 (1500s)
            StudySessionDTO(
                id: "s1", subject: .DS, taskId: taskId, mode: .POMODORO, status: .COMPLETED,
                plannedMinutes: 25, actualSeconds: 1500,
                startedAt: "2026-11-29T15:50:00.000Z", endedAt: "2026-11-29T16:15:00.000Z",
                source: .IOS, createdAt: "2026-11-29T16:15:00.000Z", updatedAt: "2026-11-29T16:15:00.000Z"
            ),
            // 2026-11-30 INTERRUPTED (500s) -> task count +0
            StudySessionDTO(
                id: "s2", subject: .CO, taskId: taskId, mode: .POMODORO, status: .INTERRUPTED,
                plannedMinutes: 25, actualSeconds: 500,
                startedAt: "2026-11-30T02:00:00.000Z", endedAt: "2026-11-30T02:08:20.000Z",
                interruptReason: "break", source: .IOS,
                createdAt: "2026-11-30T02:08:20.000Z", updatedAt: "2026-11-30T02:08:20.000Z"
            ),
            // 2026-11-30 MANUAL (1000s) -> task count +1, excluded from interruptRate denominator
            StudySessionDTO(
                id: "s3", subject: .OS, taskId: taskId, mode: .POMODORO, status: .MANUAL,
                plannedMinutes: 0, actualSeconds: 1000,
                startedAt: "2026-11-30T03:00:00.000Z", endedAt: "2026-11-30T03:16:40.000Z",
                source: .MCP, createdAt: "2026-11-30T03:16:40.000Z", updatedAt: "2026-11-30T03:16:40.000Z"
            ),
            // 2026-11-30 GENERAL COMPLETED (2000s) -> excluded from 408 core share
            StudySessionDTO(
                id: "s4", subject: .GENERAL, mode: .STOPWATCH, status: .COMPLETED,
                plannedMinutes: 0, actualSeconds: 2000,
                startedAt: "2026-11-30T04:00:00.000Z", endedAt: "2026-11-30T04:33:20.000Z",
                source: .IOS, createdAt: "2026-11-30T04:33:20.000Z", updatedAt: "2026-11-30T04:33:20.000Z"
            ),
            // Soft-deleted -> ignored everywhere
            StudySessionDTO(
                id: "s5", subject: .DS, taskId: taskId, mode: .POMODORO, status: .COMPLETED,
                plannedMinutes: 25, actualSeconds: 1500,
                startedAt: "2026-11-30T05:00:00.000Z", endedAt: "2026-11-30T05:25:00.000Z",
                source: .IOS, createdAt: "2026-11-30T05:25:00.000Z", updatedAt: "2026-11-30T05:26:00.000Z",
                deletedAt: "2026-11-30T05:26:00.000Z"
            )
        ]

        #expect(LocalStatsCalculator.completedPomodoros(for: task, sessions: sessions) == 2)
        var negTask = task
        negTask.manualPomodoroAdjustment = -10
        #expect(LocalStatsCalculator.completedPomodoros(for: negTask, sessions: sessions) == 0)

        let shanghai = TimeZone(identifier: "Asia/Shanghai")!
        let refDate = try UtcTimestamp.parse("2026-11-30T06:00:00.000Z")
        let summary = LocalStatsCalculator.computeSummary(
            sessions: sessions,
            fromDate: "2026-11-29",
            toDate: "2026-11-30",
            timeZone: shanghai,
            referenceDate: refDate
        )

        #expect(summary.totalActualSeconds == 5000)
        #expect(summary.completedPomodoros == 3)
        #expect(summary.interruptedCount == 1)
        #expect(abs(summary.interruptRate - (1.0 / 3.0)) < 1e-6)
        #expect(summary.generalActualSeconds == 2000)
        #expect(abs(summary.coreSubjects[0].shareOfCore - 0.5) < 1e-6) // DS = 1500 / 3000
        #expect(summary.daily.count == 2)
        #expect(summary.daily[0].date == "2026-11-29")
        #expect(summary.daily[0].actualSeconds == 1500)
        #expect(summary.daily[1].date == "2026-11-30")
        #expect(summary.daily[1].actualSeconds == 3500)
        #expect(summary.currentStreakDays == 2)

        let empty = LocalStatsCalculator.computeSummary(
            sessions: [],
            fromDate: "2026-11-24",
            toDate: "2026-11-30",
            timeZone: shanghai,
            referenceDate: refDate
        )
        #expect(empty.interruptRate == 0.0)
        #expect(empty.currentStreakDays == 0)
        #expect(empty.daily.count == 7)
        #expect(empty.daily.first?.date == "2026-11-24")
        #expect(empty.daily.last?.date == "2026-11-30")
        #expect(empty.daily.allSatisfy { $0.actualSeconds == 0 })
    }
}
