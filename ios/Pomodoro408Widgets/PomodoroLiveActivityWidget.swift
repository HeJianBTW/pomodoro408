import SwiftUI
import WidgetKit
#if canImport(ActivityKit)
import ActivityKit

struct PomodoroLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PomodoroActivityAttributes.self) { context in
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.attributes.subjectNameZh)
                        .font(.headline)
                    if let taskTitle = context.attributes.taskTitle, !taskTitle.isEmpty {
                        Text(taskTitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if let tag = context.attributes.topicTag, !tag.isEmpty {
                        Text(tag)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                timerView(for: context)
                    .font(.title2.monospacedDigit().bold())
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.attributes.subjectCode)
                        .font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    timerView(for: context)
                        .font(.headline.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.attributes.taskTitle ?? context.attributes.topicTag ?? context.attributes.subjectNameZh)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } compactLeading: {
                Text(context.attributes.subjectCode)
                    .font(.caption.bold())
            } compactTrailing: {
                timerView(for: context)
                    .font(.caption.monospacedDigit())
            } minimal: {
                Text(context.attributes.subjectCode)
                    .font(.caption2.bold())
            }
        }
    }

    @ViewBuilder
    private func timerView(for context: ActivityViewContext<PomodoroActivityAttributes>) -> some View {
        if context.state.isPaused {
            Text("已暂停 \(formatDuration(context.state.pausedDisplaySeconds))")
        } else if context.attributes.isCountdown, let target = context.state.targetEndDate {
            Text(timerInterval: Date.now...max(Date.now, target), countsDown: true)
        } else {
            Text(context.state.referenceStartDate, style: .timer)
        }
    }

    private func formatDuration(_ seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
#endif
