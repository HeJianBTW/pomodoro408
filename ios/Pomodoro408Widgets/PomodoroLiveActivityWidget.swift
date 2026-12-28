import SwiftUI
import WidgetKit
#if canImport(ActivityKit)
import ActivityKit

struct PomodoroLiveActivityWidget: Widget {
    private static let timerURL = URL(string: "pomodoro408://timer")
    /// Mist Ice Blue (#A8C9E8) & Nordic Slate Blue (#4B7BA8)
    static let iceBlue = Color(red: 168.0 / 255.0, green: 201.0 / 255.0, blue: 232.0 / 255.0)
    static let iceBlueLight = Color(red: 75.0 / 255.0, green: 123.0 / 255.0, blue: 168.0 / 255.0)
    /// Soft warm amber for paused state (#E8C59A)
    static let warmAmber = Color(red: 232.0 / 255.0, green: 197.0 / 255.0, blue: 154.0 / 255.0)
    static let warmAmberLight = Color(red: 184.0 / 255.0, green: 126.0 / 255.0, blue: 58.0 / 255.0)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PomodoroActivityAttributes.self) { context in
            LockScreenLiveActivityView(context: context)
                .widgetURL(Self.timerURL)
        } dynamicIsland: { context in
            let isPaused = context.state.isPaused
            let accent = isPaused ? Self.warmAmber : Self.iceBlue

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        SumiLiveGlyph(isPaused: isPaused, isDimmed: false, onDark: true)
                            .frame(width: 28, height: 28)
                        Text(Self.displayTaskName(for: context))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(accent)
                            .frame(width: 5.5, height: 5.5)
                        Text(isPaused ? "已暂停" : "专注中")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(accent)
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .lastTextBaseline) {
                        Self.timerText(for: context)
                            .font(.system(size: 34, weight: .light, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(isPaused ? Self.warmAmber : .white)
                        Spacer()
                        Text(context.attributes.isCountdown ? "倒计时" : "正计时")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 4)
                }
            } compactLeading: {
                SumiLiveGlyph(isPaused: isPaused, isDimmed: false, onDark: true)
                    .frame(width: 20, height: 20)
                    .padding(.leading, 2)
            } compactTrailing: {
                Self.timerText(for: context)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 44, alignment: .trailing)
            } minimal: {
                SumiLiveGlyph(isPaused: isPaused, isDimmed: false, onDark: true)
                    .frame(width: 18, height: 18)
            }
            .keylineTint(accent)
            .widgetURL(Self.timerURL)
        }
    }

    static func displayTaskName(for context: ActivityViewContext<PomodoroActivityAttributes>) -> String {
        if let title = context.attributes.taskTitle, !title.isEmpty {
            return title
        }
        if let tag = context.attributes.topicTag, !tag.isEmpty {
            return tag
        }
        return context.attributes.subjectNameZh
    }

    @ViewBuilder
    static func timerText(for context: ActivityViewContext<PomodoroActivityAttributes>) -> some View {
        if context.state.isPaused {
            Text(formatDuration(context.state.pausedDisplaySeconds))
        } else if context.attributes.isCountdown, let target = context.state.targetEndDate {
            Text(timerInterval: Date.now...max(Date.now, target), countsDown: true)
        } else {
            Text(context.state.referenceStartDate, style: .timer)
        }
    }

    static func formatDuration(_ seconds: Int) -> String {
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

// MARK: - Lock Screen & Always-On Display (AOD) Banner

private struct LockScreenLiveActivityView: View {
    let context: ActivityViewContext<PomodoroActivityAttributes>
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @Environment(\.colorScheme) private var colorScheme

    private var isPaused: Bool { context.state.isPaused }
    private var isDarkAppearance: Bool { isLuminanceReduced || colorScheme == .dark }

    private var accentColor: Color {
        if isLuminanceReduced {
            return isPaused
                ? PomodoroLiveActivityWidget.warmAmber.opacity(0.62)
                : PomodoroLiveActivityWidget.iceBlue.opacity(0.58)
        }
        if colorScheme == .dark {
            return isPaused ? PomodoroLiveActivityWidget.warmAmber : PomodoroLiveActivityWidget.iceBlue
        }
        return isPaused ? PomodoroLiveActivityWidget.warmAmberLight : PomodoroLiveActivityWidget.iceBlueLight
    }

    private var backgroundTint: Color {
        if isLuminanceReduced {
            // Deep near-black tint for OLED Always-On Display so it blends quietly even in daytime light mode
            return Color.black.opacity(0.88)
        }
        if colorScheme == .dark {
            return Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.72)
        }
        // Translucent frosted veil on bright lock screens instead of opaque white slab
        return Color(red: 0.95, green: 0.96, blue: 0.98).opacity(0.56)
    }

    private var titleColor: Color {
        if isLuminanceReduced {
            return Color.white.opacity(0.66)
        }
        return colorScheme == .dark ? Color.white.opacity(0.94) : Color(red: 0.11, green: 0.13, blue: 0.16)
    }

    private var subtitleColor: Color {
        if isLuminanceReduced {
            return Color.white.opacity(0.36)
        }
        return colorScheme == .dark ? Color.white.opacity(0.56) : Color(red: 0.30, green: 0.34, blue: 0.40)
    }

    private var timerColor: Color {
        if isLuminanceReduced {
            return isPaused
                ? PomodoroLiveActivityWidget.warmAmber.opacity(0.66)
                : Color.white.opacity(0.76)
        }
        if isPaused {
            return colorScheme == .dark ? PomodoroLiveActivityWidget.warmAmber : PomodoroLiveActivityWidget.warmAmberLight
        }
        return colorScheme == .dark ? Color.white : Color(red: 0.09, green: 0.11, blue: 0.14)
    }

    var body: some View {
        HStack(spacing: 13) {
            SumiLiveGlyph(
                isPaused: isPaused,
                isDimmed: isLuminanceReduced,
                onDark: isDarkAppearance
            )
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 5.5, height: 5.5)
                    Text(isPaused ? "Sumi · 已暂停" : "Sumi · 专注中")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(subtitleColor)
                }

                Text(PomodoroLiveActivityWidget.displayTaskName(for: context))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            PomodoroLiveActivityWidget.timerText(for: context)
                .font(.system(size: 31, weight: .light, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(timerColor)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 122, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .activityBackgroundTint(backgroundTint)
        .activitySystemActionForegroundColor(accentColor)
    }
}

// MARK: - Lightweight Vector Sumi Mascot for Widget / AOD / Dynamic Island

private struct SumiLiveGlyph: View {
    let isPaused: Bool
    let isDimmed: Bool
    let onDark: Bool

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 920.0
            var canvas = context
            canvas.translateBy(x: size.width / 2, y: size.height / 2)
            canvas.scaleBy(x: scale, y: scale)
            canvas.translateBy(x: -514, y: -545)

            if isDimmed {
                // OLED Always-On Display: low-luminance outline + faint inner fill to avoid glowing blocks
                canvas.fill(Self.silhouette, with: .color(.white.opacity(0.08)))
                canvas.stroke(
                    Self.silhouette,
                    with: .color(.white.opacity(0.46)),
                    style: StrokeStyle(lineWidth: 26, lineCap: .round, lineJoin: .round)
                )
            } else {
                let ink = onDark
                    ? Color(red: 0.90, green: 0.92, blue: 0.95)
                    : Color(red: 0.15, green: 0.17, blue: 0.20)
                canvas.fill(Self.silhouette, with: .color(ink))
            }

            // Eyes
            var face = canvas
            face.translateBy(x: 518, y: isPaused ? 506 : 472)
            face.rotate(by: .degrees(isPaused ? -3 : 3))
            face.translateBy(x: -500, y: -360)

            let eyeColor: Color = {
                if isDimmed { return .white.opacity(0.55) }
                return onDark ? Color(red: 0.08, green: 0.09, blue: 0.11) : Color.white.opacity(0.96)
            }()
            face.stroke(
                isPaused ? Self.sleep : Self.smile,
                with: .color(eyeColor),
                style: StrokeStyle(lineWidth: 34, lineCap: .round, lineJoin: .round)
            )

            // 4-point spark star
            var star = canvas
            star.translateBy(x: 794, y: 248)
            star.scaleBy(x: 0.92, y: 0.92)
            star.translateBy(x: -752, y: -188)
            let sparkColor: Color = {
                if isPaused {
                    return PomodoroLiveActivityWidget.warmAmber.opacity(isDimmed ? 0.42 : 0.92)
                }
                return Color(red: 0.52, green: 0.78, blue: 0.97).opacity(isDimmed ? 0.48 : 0.96)
            }()
            star.fill(Self.spark, with: .color(sparkColor))
        }
        .accessibilityHidden(true)
    }

    private static let silhouette = Path { p in
        p.move(to: .init(x: 164, y: 717))
        p.addCurve(to: .init(x: 181, y: 484), control1: .init(x: 145, y: 647), control2: .init(x: 153, y: 561))
        p.addCurve(to: .init(x: 464, y: 226), control1: .init(x: 235, y: 328), control2: .init(x: 317, y: 226))
        p.addCurve(to: .init(x: 839, y: 573), control1: .init(x: 654, y: 226), control2: .init(x: 766, y: 393))
        p.addLine(to: .init(x: 850, y: 607))
        p.addQuadCurve(to: .init(x: 847, y: 734), control: .init(x: 869, y: 677))
        p.addLine(to: .init(x: 841, y: 749))
        p.addQuadCurve(to: .init(x: 748, y: 832), control: .init(x: 815, y: 803))
        p.addLine(to: .init(x: 706, y: 848))
        p.addQuadCurve(to: .init(x: 625, y: 865), control: .init(x: 666, y: 861))
        p.addLine(to: .init(x: 565, y: 869))
        p.addLine(to: .init(x: 466, y: 870))
        p.addLine(to: .init(x: 408, y: 867))
        p.addQuadCurve(to: .init(x: 323, y: 852), control: .init(x: 368, y: 865))
        p.addLine(to: .init(x: 285, y: 838))
        p.addQuadCurve(to: .init(x: 213, y: 794), control: .init(x: 244, y: 821))
        p.addLine(to: .init(x: 193, y: 772))
        p.addLine(to: .init(x: 181, y: 753))
        p.addQuadCurve(to: .init(x: 164, y: 717), control: .init(x: 170, y: 736))
        p.closeSubpath()
    }

    private static let smile = Path { p in
        p.move(to: .init(x: 362, y: 388))
        p.addCurve(to: .init(x: 467, y: 369), control1: .init(x: 366, y: 321), control2: .init(x: 443, y: 306))
        p.move(to: .init(x: 537, y: 355))
        p.addCurve(to: .init(x: 642, y: 334), control1: .init(x: 539, y: 289), control2: .init(x: 616, y: 275))
    }

    private static let sleep = Path { p in
        p.move(to: .init(x: 360, y: 366))
        p.addQuadCurve(to: .init(x: 459, y: 366), control: .init(x: 407, y: 415))
        p.move(to: .init(x: 536, y: 366))
        p.addQuadCurve(to: .init(x: 635, y: 366), control: .init(x: 583, y: 415))
    }

    private static let spark = Path { p in
        p.move(to: .init(x: 752, y: 92))
        p.addQuadCurve(to: .init(x: 848, y: 188), control: .init(x: 774, y: 165))
        p.addQuadCurve(to: .init(x: 752, y: 284), control: .init(x: 774, y: 211))
        p.addQuadCurve(to: .init(x: 656, y: 188), control: .init(x: 730, y: 211))
        p.addQuadCurve(to: .init(x: 752, y: 92), control: .init(x: 730, y: 165))
    }
}
#endif
