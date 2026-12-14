import SwiftUI

enum MonolithPalette {
    /// Exact user-preferred Mist Ice Blue (#A8C9E8)
    static let iceBlue = Color(red: 168.0 / 255.0, green: 201.0 / 255.0, blue: 232.0 / 255.0)
    /// Higher-contrast Nordic slate blue for light appearance (#4B7BA8)
    static let iceBlueLight = Color(red: 75.0 / 255.0, green: 123.0 / 255.0, blue: 168.0 / 255.0)
    /// Soft warm amber for paused state (#E8C59A)
    static let warmAmber = Color(red: 232.0 / 255.0, green: 197.0 / 255.0, blue: 154.0 / 255.0)
    /// Soft mint for mastered / completed knowledge states (#7AD9B3)
    static let softMint = Color(red: 122.0 / 255.0, green: 217.0 / 255.0, blue: 179.0 / 255.0)
    /// Neutral graphite dark canvas (#111214)
    static let graphiteCanvas = Color(red: 17.0 / 255.0, green: 18.0 / 255.0, blue: 20.0 / 255.0)
    /// Neutral graphite dark card (#1B1C20)
    static let graphiteCard = Color(red: 27.0 / 255.0, green: 28.0 / 255.0, blue: 32.0 / 255.0)

    static func accent(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? iceBlue : iceBlueLight
    }
}

struct MonolithCanvasBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            (colorScheme == .dark ? MonolithPalette.graphiteCanvas : Color(red: 0.965, green: 0.965, blue: 0.969))
                .ignoresSafeArea()

            if colorScheme == .dark {
                // Ultra-subtle top ice-blue whisper — zero cyber-purple
                RadialGradient(
                    colors: [MonolithPalette.iceBlue.opacity(0.075), Color.clear],
                    center: .top,
                    startRadius: 10,
                    endRadius: 380
                )
                .ignoresSafeArea()
            } else {
                RadialGradient(
                    colors: [Color(red: 0.99, green: 0.90, blue: 0.77).opacity(0.36), Color.clear],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: 360
                )
                .ignoresSafeArea()

                RadialGradient(
                    colors: [MonolithPalette.iceBlue.opacity(0.38), Color.clear],
                    center: .topTrailing,
                    startRadius: 10,
                    endRadius: 380
                )
                .ignoresSafeArea()
            }
        }
    }
}

private struct MonolithGlassCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let cardFill = colorScheme == .dark
            ? MonolithPalette.graphiteCard
            : Color(uiColor: .secondarySystemGroupedBackground)
        let borderColor = colorScheme == .dark
            ? Color.white.opacity(0.075)
            : Color(uiColor: .separator).opacity(0.35)
        content
            .background {
                shape
                    .fill(cardFill)
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.06), radius: 14, y: 5)
                    .overlay {
                        shape.strokeBorder(borderColor, lineWidth: max(0.5, 1 / displayScale))
                    }
            }
    }
}

private struct MonolithGlassShapeModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S
    let interactive: Bool
    let shadowRadius: CGFloat
    let shadowY: CGFloat

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            if interactive {
                content.glassEffect(.regular.interactive(), in: shape)
            } else {
                content.glassEffect(.regular, in: shape)
            }
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        let fill = reduceTransparency
            ? AnyShapeStyle(Color(uiColor: .secondarySystemGroupedBackground))
            : AnyShapeStyle(.ultraThinMaterial)
        let border = reduceTransparency
            ? Color(uiColor: .opaqueSeparator)
            : (colorScheme == .dark ? Color.white.opacity(0.22) : Color.white.opacity(0.85))
        return content
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(border, lineWidth: 1))
            .shadow(
                color: colorScheme == .dark ? Color.black.opacity(0.28) : Color.black.opacity(0.05),
                radius: shadowRadius,
                x: 0,
                y: shadowY
            )
    }
}

struct MonolithPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {}

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.82 : 1.0)
            .animation(
                reduceMotion ? .easeInOut(duration: 0.12) : .spring(response: 0.25, dampingFraction: 0.78),
                value: configuration.isPressed
            )
    }
}

extension View {
    func monolithGlassCard(cornerRadius: CGFloat = 24) -> some View {
        modifier(MonolithGlassCardModifier(cornerRadius: cornerRadius))
    }

    func monolithGlassCapsule(interactive: Bool = false) -> some View {
        modifier(MonolithGlassShapeModifier(shape: Capsule(), interactive: interactive, shadowRadius: 10, shadowY: 4))
    }

    func monolithGlassCircle(interactive: Bool = true) -> some View {
        modifier(MonolithGlassShapeModifier(shape: Circle(), interactive: interactive, shadowRadius: 8, shadowY: 3))
    }

    func monolithZoomSource<ID: Hashable>(id: ID, in namespace: Namespace.ID) -> some View {
        modifier(MonolithZoomSourceModifier(id: id, namespace: namespace))
    }

    func monolithZoomSheet<ID: Hashable>(sourceID: ID, in namespace: Namespace.ID) -> some View {
        modifier(MonolithZoomSheetModifier(sourceID: sourceID, namespace: namespace))
    }
}

enum MonolithMotion {
    static func pillSpring(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: 0.15)
            : .spring(response: 0.40, dampingFraction: 0.80)
    }

    static func controlSpring(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: 0.15)
            : .spring(response: 0.42, dampingFraction: 0.84)
    }

    static func layoutReorder(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: 0.15)
            : .spring(response: 0.38, dampingFraction: 0.86)
    }
}

private struct MonolithZoomSourceModifier<ID: Hashable>: ViewModifier {
    let id: ID
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}

private struct MonolithZoomSheetModifier<ID: Hashable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let sourceID: ID
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), !reduceMotion {
            content.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            content
        }
    }
}

struct MonolithClockText: View {
    let seconds: Int

    private var clamped: Int { max(0, seconds) }
    private var hasHours: Bool { clamped >= 3600 }

    private var majorPart: String {
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        return h > 0 ? String(format: "%d:%02d", h, m) : String(format: "%02d", m)
    }

    private var ss: String {
        String(format: ":%02d", clamped % 60)
    }

    var body: some View {
        let fontSize: CGFloat = hasHours ? 56 : 66
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(majorPart)
                .font(.system(size: fontSize, weight: .regular, design: .default))
                .foregroundStyle(.primary)
            Text(ss)
                .font(.system(size: fontSize, weight: .light, design: .default))
                .foregroundStyle(.primary.opacity(0.46))
        }
        .monospacedDigit()
        .tracking(-1.4)
        .minimumScaleFactor(0.65)
        .lineLimit(1)
        .contentTransition(.numericText())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(MonolithDurationFormatter.clockString(seconds: seconds))
    }
}

enum MonolithDurationFormatter {
    static func clockString(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    static func compactChinese(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let totalMinutes = clamped / 60
        if totalMinutes < 1 {
            return "\(clamped) 秒"
        }
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        if h == 0 {
            return "\(m)m"
        }
        if m == 0 {
            return "\(h)h"
        }
        return "\(h)h \(m)m"
    }
}
