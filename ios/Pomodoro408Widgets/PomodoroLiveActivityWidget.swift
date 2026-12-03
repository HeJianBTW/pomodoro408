import SwiftUI
import WidgetKit
#if canImport(ActivityKit)
import ActivityKit

struct PomodoroLiveActivityWidget: Widget {
    private static let timerURL = URL(string: "pomodoro408://timer")
    /// User's exact Mist Ice Blue (#A8C9E8)
    private static let iceBlue = Color(red: 168.0 / 255.0, green: 201.0 / 255.0, blue: 232.0 / 255.0)
    /// Soft warm amber for paused state (#E8C59A)
    private static let warmAmber = Color(red: 232.0 / 255.0, green: 197.0 / 255.0, blue: 154.0 / 255.0)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PomodoroActivityAttributes.self) { context in
            // Lock Screen / Notification Center Banner
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(accentColor(for: context).opacity(0.18))
                        .frame(width: 40, height: 40)
                    Image(systemName: context.state.isPaused ? "pause.fill" : "stopwatch.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(accentColor(for: context))
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(displayTaskName(for: context))
                        .font(.headline)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(accentColor(for: context))
                            .frame(width: 6, height: 6)
                        Text(context.state.isPaused ? "已暂停" : "专注中")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 8)

                timerText(for: context)
                    .font(.system(size: 28, weight: .regular, design: .default))
                    .monospacedDigit()
                    .foregroundStyle(context.state.isPaused ? Self.warmAmber : .primary)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 118, alignment: .trailing)
            }
            .padding(14)
            .activitySystemActionForegroundColor(accentColor(for: context))
            .widgetURL(Self.timerURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(accentColor(for: context))
                            .frame(width: 7, height: 7)
                        Text(displayTaskName(for: context))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.isPaused ? "已暂停" : "专注中")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(accentColor(for: context))
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .lastTextBaseline) {
                        timerText(for: context)
                            .font(.system(size: 32, weight: .light, design: .default))
                            .monospacedDigit()
                            .foregroundStyle(context.state.isPaused ? Self.warmAmber : .white)
                        Spacer()
                        Image(systemName: context.state.isPaused ? "pause.circle.fill" : "stopwatch.fill")
                            .font(.title3)
                            .foregroundStyle(accentColor(for: context))
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: context.state.isPaused ? "pause.circle.fill" : "stopwatch.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(accentColor(for: context))
                    .padding(.leading, 2)
            } compactTrailing: {
                timerText(for: context)
                    .font(.system(size: 13, weight: .medium, design: .default))
                    .monospacedDigit()
                    .foregroundStyle(accentColor(for: context))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 44, alignment: .trailing)
            } minimal: {
                Image(systemName: context.state.isPaused ? "pause.fill" : "stopwatch.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(accentColor(for: context))
            }
            .keylineTint(accentColor(for: context))
            .widgetURL(Self.timerURL)
        }
    }

    private func displayTaskName(for context: ActivityViewContext<PomodoroActivityAttributes>) -> String {
        if let title = context.attributes.taskTitle, !title.isEmpty {
            return title
        }
        if let tag = context.attributes.topicTag, !tag.isEmpty {
            return tag
        }
        return context.attributes.subjectNameZh
    }

    private func accentColor(for context: ActivityViewContext<PomodoroActivityAttributes>) -> Color {
        context.state.isPaused ? Self.warmAmber : Self.iceBlue
    }

    @ViewBuilder
    private func timerText(for context: ActivityViewContext<PomodoroActivityAttributes>) -> some View {
        if context.state.isPaused {
            Text(formatDuration(context.state.pausedDisplaySeconds))
        } else if context.attributes.isCountdown, let target = context.state.targetEndDate {
            Text(timerInterval: Date.now...max(Date.now, target), countsDown: true)
        } else {
            Text(context.state.referenceStartDate, style: .timer)
        }
    }

    private func formatDuration(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let mins = (clamped % 3600) / 60
        let secs = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }
}
#endif
