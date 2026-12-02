import Foundation
import Testing
@testable import Pomodoro408Core

@Suite("CustomTaskResolver and Local Time Formatting")
struct CustomTaskAndLocalTimeTests {
    @Test("Infers 408 subjects and falls back to GENERAL for custom tasks")
    func inferSubjectMapping() {
        #expect(CustomTaskResolver.inferSubject(for: "VibeCoding") == .GENERAL)
        #expect(CustomTaskResolver.inferSubject(for: "Vibe Coding") == .GENERAL)
        #expect(CustomTaskResolver.inferSubject(for: "阅读") == .GENERAL)
        #expect(CustomTaskResolver.inferSubject(for: "408 OS") == .OS)
        #expect(CustomTaskResolver.inferSubject(for: "OS 复习") == .OS)
        #expect(CustomTaskResolver.inferSubject(for: "操作系统") == .OS)
        #expect(CustomTaskResolver.inferSubject(for: "数据结构") == .DS)
        #expect(CustomTaskResolver.inferSubject(for: "计网") == .CN)
        #expect(CustomTaskResolver.inferSubject(for: "计组") == .CO)
        #expect(CustomTaskResolver.inferSubject(for: "   ") == .GENERAL)
    }

    @Test("Display name prefers topicTag and falls back to subject short name")
    func displayNameFallback() {
        #expect(CustomTaskResolver.displayName(topicTag: "VibeCoding", subject: .GENERAL) == "VibeCoding")
        #expect(CustomTaskResolver.displayName(topicTag: "  ", subject: .CN) == "计网")
        #expect(CustomTaskResolver.displayName(topicTag: nil, subject: .DS) == "数据结构")
    }

    @Test("Formats UTC timestamps into Asia/Shanghai local date-time and HH:mm")
    func utcToShanghaiFormatting() {
        let shanghai = TimeZone(identifier: "Asia/Shanghai")!
        let formatted = UtcTimestamp.formatUtcToLocalDateTime("2026-12-01T02:50:12.000Z", timeZone: shanghai)
        let shortTime = UtcTimestamp.formatUtcToLocalTime("2026-12-01T02:50:12.000Z", timeZone: shanghai)
        #expect(formatted == "2026-12-01 10:50:12")
        #expect(shortTime == "10:50")
    }

    @Test("Stats calculator groups sessions into taskBreakdown sorted by duration")
    func taskBreakdownStats() {
        let shanghai = TimeZone(identifier: "Asia/Shanghai")!
        let s1 = StudySessionDTO(
            id: "1",
            subject: .GENERAL,
            topicTag: "VibeCoding",
            mode: .STOPWATCH,
            status: .COMPLETED,
            plannedMinutes: 0,
            actualSeconds: 2400,
            startedAt: "2026-12-02T01:00:00.000Z",
            endedAt: "2026-12-02T01:40:00.000Z",
            note: "Liquid Glass UI",
            source: .IOS,
            createdAt: "2026-12-02T01:40:00.000Z",
            updatedAt: "2026-12-02T01:40:00.000Z"
        )
        let s2 = StudySessionDTO(
            id: "2",
            subject: .CN,
            topicTag: nil,
            mode: .STOPWATCH,
            status: .COMPLETED,
            plannedMinutes: 0,
            actualSeconds: 1200,
            startedAt: "2026-12-02T02:00:00.000Z",
            endedAt: "2026-12-02T02:20:00.000Z",
            source: .IOS,
            createdAt: "2026-12-02T02:20:00.000Z",
            updatedAt: "2026-12-02T02:20:00.000Z"
        )
        let summary = LocalStatsCalculator.computeSummary(
            sessions: [s1, s2],
            fromDate: "2026-12-02",
            toDate: "2026-12-02",
            timeZone: shanghai
        )
        #expect(summary.taskBreakdown.count == 2)
        #expect(summary.taskBreakdown[0].name == "VibeCoding")
        #expect(summary.taskBreakdown[0].actualSeconds == 2400)
        #expect(summary.taskBreakdown[1].name == "计网")
        #expect(summary.taskBreakdown[1].actualSeconds == 1200)
    }
}
