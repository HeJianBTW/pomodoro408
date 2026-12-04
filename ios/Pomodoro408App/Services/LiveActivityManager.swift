import Foundation
import Pomodoro408Core
#if canImport(ActivityKit)
import ActivityKit
#endif

@MainActor
final class LiveActivityManager {
    private var serialTask: Task<Void, Never>?

    func start(for active: ActiveTimerState, taskTitle: String?, expectedEndDate: Date?) {
        #if canImport(ActivityKit)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let displayTitle = CustomTaskResolver.displayName(topicTag: active.topicTag, subject: active.subject)
        let attributes = PomodoroActivityAttributes(
            sessionId: active.sessionId,
            subjectCode: active.subject.rawValue,
            subjectNameZh: displayTitle,
            topicTag: nil,
            taskTitle: taskTitle,
            isCountdown: active.mode == .POMODORO
        )
        let contentState = makeContentState(for: active, expectedEndDate: expectedEndDate)
        let content = ActivityContent(state: contentState, staleDate: expectedEndDate)
        _ = try? Activity.request(attributes: attributes, content: content, pushType: nil)
        #endif
    }

    func update(for active: ActiveTimerState, expectedEndDate: Date?) {
        #if canImport(ActivityKit)
        let sessionId = active.sessionId
        let contentState = makeContentState(for: active, expectedEndDate: expectedEndDate)
        enqueue {
            let content = ActivityContent(state: contentState, staleDate: expectedEndDate)
            for activity in Activity<PomodoroActivityAttributes>.activities where activity.attributes.sessionId == sessionId {
                await activity.update(content)
            }
        }
        #endif
    }

    func endAll(for sessionId: String?) {
        #if canImport(ActivityKit)
        enqueue {
            for activity in Activity<PomodoroActivityAttributes>.activities {
                if sessionId == nil || activity.attributes.sessionId == sessionId {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
            }
        }
        #endif
    }

    private func enqueue(_ operation: @escaping @Sendable () async -> Void) {
        let previous = serialTask
        serialTask = Task.detached {
            await previous?.value
            await operation()
        }
    }

    #if canImport(ActivityKit)
    private func makeContentState(
        for active: ActiveTimerState,
        expectedEndDate: Date?
    ) -> PomodoroActivityAttributes.ContentState {
        let pausedDisplaySeconds = active.mode == .POMODORO
            ? max(0, active.plannedSeconds - max(0, active.accumulatedSeconds))
            : max(0, active.accumulatedSeconds)
        return PomodoroActivityAttributes.ContentState(
            isPaused: active.state == .PAUSED,
            targetEndDate: expectedEndDate,
            referenceStartDate: active.segmentStartedAt.addingTimeInterval(-TimeInterval(active.accumulatedSeconds)),
            pausedDisplaySeconds: pausedDisplaySeconds
        )
    }
    #endif
}
