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
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    @ViewBuilder
    private func fallback(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(.ultraThinMaterial, in: shape)
            .overlay(
                shape.stroke(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color.white.opacity(0.26), Color.white.opacity(0.06)]
                            : [Color.white.opacity(0.92), Color.white.opacity(0.32)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            )
            .shadow(
                color: colorScheme == .dark ? Color.black.opacity(0.36) : Color.black.opacity(0.06),
                radius: 18,
                x: 0,
                y: 8
            )
    }
}

private struct MonolithGlassCapsuleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let interactive: Bool

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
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

    @ViewBuilder
    private func fallback(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule().stroke(
                    colorScheme == .dark ? Color.white.opacity(0.22) : Color.white.opacity(0.85),
                    lineWidth: 1
                )
            )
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
    let interactive: Bool

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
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

    @ViewBuilder
    private func fallback(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: Circle())
            .overlay(
                Circle().stroke(
                    colorScheme == .dark ? Color.white.opacity(0.22) : Color.white.opacity(0.85),
                    lineWidth: 1
                )
            )
            .shadow(
                color: colorScheme == .dark ? Color.black.opacity(0.28) : Color.black.opacity(0.05),
                radius: 8,
                x: 0,
                y: 3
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
