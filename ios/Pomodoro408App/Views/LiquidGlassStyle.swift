import SwiftUI

struct MonolithCanvasBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            (colorScheme == .dark ? Color(red: 0.04, green: 0.05, blue: 0.07) : Color(red: 0.965, green: 0.965, blue: 0.972))
                .ignoresSafeArea()

            RadialGradient(
                colors: colorScheme == .dark
                    ? [Color.indigo.opacity(0.24), Color.clear]
                    : [Color.orange.opacity(0.11), Color.clear],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 340
            )
            .ignoresSafeArea()

            RadialGradient(
                colors: colorScheme == .dark
                    ? [Color.cyan.opacity(0.16), Color.clear]
                    : [Color.blue.opacity(0.08), Color.clear],
                center: .bottomLeading,
                startRadius: 20,
                endRadius: 360
            )
            .ignoresSafeArea()
        }
    }
}

private struct MonolithGlassCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                shape
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.24 : 0.07), radius: 8, y: 3)
                    .overlay {
                        shape.strokeBorder(Color(uiColor: .separator), lineWidth: 1 / displayScale)
                    }
            }
    }
}

private struct MonolithGlassCapsuleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let interactive: Bool

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            if interactive {
                content.glassEffect(.regular.interactive(), in: .capsule)
            } else {
                content.glassEffect(.regular, in: .capsule)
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
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(border, lineWidth: 1))
            .shadow(
                color: colorScheme == .dark ? Color.black.opacity(0.28) : Color.black.opacity(0.05),
                radius: 10,
                x: 0,
                y: 4
            )
    }
}

private struct MonolithGlassCircleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let interactive: Bool

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            if interactive {
                content.glassEffect(.regular.interactive(), in: .circle)
            } else {
                content.glassEffect(.regular, in: .circle)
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
            .background(fill, in: Circle())
            .overlay(Circle().strokeBorder(border, lineWidth: 1))
            .shadow(
                color: colorScheme == .dark ? Color.black.opacity(0.28) : Color.black.opacity(0.05),
                radius: 8,
                x: 0,
                y: 3
            )
    }
}

struct MonolithGlassGroup<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content

    init(spacing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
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
        modifier(MonolithGlassCapsuleModifier(interactive: interactive))
    }

    func monolithGlassCircle(interactive: Bool = true) -> some View {
        modifier(MonolithGlassCircleModifier(interactive: interactive))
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
