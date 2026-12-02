import Foundation
import Pomodoro408Core
#if canImport(ActivityKit)
import ActivityKit
#endif

@MainActor
final class LiveActivityManager {
    #if canImport(ActivityKit)
    private var currentActivity: Activity<PomodoroActivityAttributes>?
    #endif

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
        currentActivity = try? Activity.request(attributes: attributes, content: content, pushType: nil)
        #endif
    }

    func update(for active: ActiveTimerState, expectedEndDate: Date?) {
        #if canImport(ActivityKit)
        let targetActivity = currentActivity
            ?? Activity<PomodoroActivityAttributes>.activities.first(where: { $0.attributes.sessionId == active.sessionId })
        guard let activity = targetActivity else { return }
        currentActivity = activity
        let contentState = makeContentState(for: active, expectedEndDate: expectedEndDate)
        let content = ActivityContent(state: contentState, staleDate: expectedEndDate)
        Task {
            await activity.update(content)
        }
        #endif
    }

    func endAll(for sessionId: String?) {
        #if canImport(ActivityKit)
        let activities = Activity<PomodoroActivityAttributes>.activities.filter {
            sessionId == nil || $0.attributes.sessionId == sessionId
        }
        currentActivity = nil
        for activity in activities {
            Task {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        #endif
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
