import Foundation
import Testing
@testable import Pomodoro408Core

final class MutableClock: TimerClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ initial: Date) {
        self.current = initial
    }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        current = current.addingTimeInterval(seconds)
    }

    func set(_ date: Date) {
        lock.lock()
        defer { lock.unlock() }
        current = date
    }
}

final class SequenceClock: TimerClock, @unchecked Sendable {
    private let lock = NSLock()
    private var dates: [Date]

    init(_ dates: [Date]) {
        self.dates = dates
    }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        if dates.count > 1 {
            return dates.removeFirst()
        }
        return dates[0]
    }
}

@Suite("TimerEngine & UtcTimestamp")
struct TimerEngineTests {

    @Test("UtcTimestamp formats fixed 24 chars, preserves exact millis, and uses proleptic Gregorian")
    func utcTimestampStrictness() throws {
        let samples = [
            "2026-11-30T14:00:00.000Z",
            "2026-06-01T12:00:00.002Z",
            "2026-06-01T12:00:00.999Z",
            "0000-01-01T00:00:00.000Z",
            "1582-10-10T12:34:56.789Z",
            "9999-12-31T23:59:59.999Z"
        ]
        for s in samples {
            let parsed = try UtcTimestamp.parse(s)
            #expect(try UtcTimestamp.format(parsed) == s)
        }
        #expect(throws: UtcTimestampError.self) {
            _ = try UtcTimestamp.parse("2026-11-30T14:00:00Z")
        }
        #expect(throws: UtcTimestampError.self) {
            _ = try UtcTimestamp.parse("2026-02-30T00:00:00.000Z")
        }
        #expect(throws: UtcTimestampError.self) {
            _ = try UtcTimestamp.parse("1500-02-29T00:00:00.000Z")
        }
    }

    @Test("Pause, resume, and paused relaunch never accumulate paused time")
    func pauseResumeAndPausedRestart() throws {
        let start = try UtcTimestamp.parse("2026-11-30T08:00:00.000Z")
        let clock = MutableClock(start)
        let engine = TimerEngine(clock: clock)

        var state = try engine.start(mode: .POMODORO, plannedMinutes: 25, subject: .DS)
        clock.advance(by: 600) // 10 min running
        guard case .stillActive(let pausedState) = try engine.pause(state) else {
            Issue.record("Expected timer to pause before expiry")
            return
        }
        state = pausedState
        #expect(state.accumulatedSeconds == 600)

        // Simulate app killed & relaunched 3 hours later while paused
        clock.advance(by: 10800)
        let reconcilePaused = try engine.reconcile(state)
        #expect(reconcilePaused == .stillActive(state))
        #expect(engine.elapsedSeconds(for: state) == 600)

        state = try engine.resume(state)
        clock.advance(by: 300) // 5 min more
        #expect(engine.elapsedSeconds(for: state) == 900)
        #expect(engine.remainingSeconds(for: state) == 600)
    }

    @Test("Pause or interrupt after natural expiry still settles as COMPLETED at dueAt")
    func pauseOrInterruptAfterExpirySettlesCompleted() throws {
        let start = try UtcTimestamp.parse("2026-11-30T10:00:00.000Z")
        let clock = MutableClock(start)
        let engine = TimerEngine(clock: clock)

        let state = try engine.start(mode: .POMODORO, plannedMinutes: 25, subject: .DS)
        clock.advance(by: 26 * 60) // 10:26 (1 min past dueAt 10:25)

        guard case .settled(let pausedSettled) = try engine.pause(state) else {
            Issue.record("Expected pause after expiry to settle")
            return
        }
        #expect(pausedSettled.status == .COMPLETED)
        #expect(pausedSettled.actualSeconds == 1500)
        #expect(pausedSettled.endedAt == "2026-11-30T10:25:00.000Z")

        guard case .settled(let interruptSettled) = try engine.interrupt(state, reason: "late tap") else {
            Issue.record("Expected interrupt after expiry to settle as COMPLETED")
            return
        }
        #expect(interruptSettled.status == .COMPLETED)
        #expect(interruptSettled.actualSeconds == 1500)
        #expect(interruptSettled.endedAt == "2026-11-30T10:25:00.000Z")
    }

    @Test("Overnight expiry settles strictly at dueAt without inflating duration")
    func overnightExpirySettlesAtDueAt() throws {
        let start = try UtcTimestamp.parse("2026-11-30T23:50:00.000Z")
        let clock = MutableClock(start)
        let engine = TimerEngine(clock: clock)

        let state = try engine.start(
            mode: .POMODORO,
            plannedMinutes: 25,
            subject: .OS,
            topicTag: "Virtual Memory",
            sessionId: "11111111-1111-4111-8111-111111111111"
        )
        // Next morning 8 hours later
        clock.advance(by: 8 * 3600)

        let result = try engine.reconcile(state)
        guard case .settled(let session) = result else {
            Issue.record("Expected expired timer to settle")
            return
        }
        #expect(session.id == "11111111-1111-4111-8111-111111111111")
        #expect(session.status == .COMPLETED)
        #expect(session.actualSeconds == 1500)
        #expect(session.startedAt == "2026-11-30T23:50:00.000Z")
        #expect(session.endedAt == "2026-12-01T00:15:00.000Z")

        // Re-running reconcile after a crash mid-settlement yields the exact same sessionId (idempotent)
        let retryResult = try engine.reconcile(state)
        guard case .settled(let retrySession) = retryResult else {
            Issue.record("Expected idempotent retry settlement")
            return
        }
        #expect(retrySession.id == session.id)
        #expect(retrySession.actualSeconds == 1500)
    }

    @Test("Wall-clock rollback clamps segment delta to zero")
    func wallClockRollbackClampsToZero() throws {
        let start = try UtcTimestamp.parse("2026-11-30T10:00:00.000Z")
        let clock = MutableClock(start)
        let engine = TimerEngine(clock: clock)

        var state = try engine.start(mode: .STOPWATCH, plannedMinutes: 0, subject: .CO)
        clock.advance(by: 120)
        guard case .stillActive(let paused) = try engine.pause(state) else {
            Issue.record("Expected stopwatch to pause")
            return
        }
        state = try engine.resume(paused)

        // System clock jumps backwards by 10 minutes
        clock.advance(by: -600)
        #expect(engine.elapsedSeconds(for: state) == 120)
    }

    @Test("Early finish and interrupt enforce 60-second minimum")
    func sixtySecondMinimumForEarlyFinishAndInterrupt() throws {
        let start = try UtcTimestamp.parse("2026-11-30T10:00:00.000Z")
        let clock = MutableClock(start)
        let engine = TimerEngine(clock: clock)

        let state = try engine.start(mode: .POMODORO, plannedMinutes: 25, subject: .CN)
        clock.advance(by: 59)
        #expect(try engine.finishEarly(state) == .discardedTooShort(elapsedSeconds: 59))
        #expect(try engine.interrupt(state, reason: "phone") == .discardedTooShort(elapsedSeconds: 59))

        clock.advance(by: 1) // 60s
        let interrupted = try engine.interrupt(state, reason: "phone")
        guard case .settled(let s) = interrupted else {
            Issue.record("Expected 60s interrupt to settle")
            return
        }
        #expect(s.status == .INTERRUPTED)
        #expect(s.actualSeconds == 60)
        #expect(s.interruptReason == "phone")
    }

    @Test("Single clock sample prevents dueAt boundary race on pause and interrupt")
    func singleClockSamplePreventsDueAtRace() throws {
        let start = try UtcTimestamp.parse("2026-11-30T10:00:00.000Z")
        let beforeDue = try UtcTimestamp.parse("2026-11-30T10:24:59.999Z")
        let atDue = try UtcTimestamp.parse("2026-11-30T10:25:00.000Z")

        let active = ActiveTimerState(
            sessionId: "99999999-9999-4999-8999-999999999999",
            state: .RUNNING,
            mode: .POMODORO,
            plannedSeconds: 1500,
            accumulatedSeconds: 0,
            startedAt: start,
            segmentStartedAt: start,
            subject: .DS
        )

        let pauseEngine = TimerEngine(clock: SequenceClock([beforeDue, atDue]))
        guard case .stillActive(let paused) = try pauseEngine.pause(active) else {
            Issue.record("Expected pause at beforeDue to pause with 1s remaining")
            return
        }
        #expect(paused.accumulatedSeconds == 1499)

        let interruptEngine = TimerEngine(clock: SequenceClock([beforeDue, atDue]))
        guard case .settled(let interrupted) = try interruptEngine.interrupt(active, reason: "bell") else {
            Issue.record("Expected interrupt at beforeDue")
            return
        }
        #expect(interrupted.status == .INTERRUPTED)
        #expect(interrupted.actualSeconds == 1499)
    }
}
