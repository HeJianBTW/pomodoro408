import SwiftUI

/// Sumi C1.3 Spark — native SwiftUI vector mascot used strictly in emotional touchpoints
/// (empty states, completion celebrations, and Q&A companion) without cluttering primary workspaces.
struct SumiCharacterView: View {
    enum Mood: Equatable {
        case resting
        case sleeping
        case celebrating
        case thinking
    }

    let mood: Mood
    var size: CGFloat = 72

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var breathe = false
    @State private var hopOffset: CGFloat = 0
    @State private var starScale: CGFloat = 1.0
    @State private var starOpacity: Double = 1.0

    private var bodyColor: Color {
        colorScheme == .dark
            ? Color(red: 231.0 / 255.0, green: 237.0 / 255.0, blue: 245.0 / 255.0)
            : Color(red: 29.0 / 255.0, green: 32.0 / 255.0, blue: 36.0 / 255.0)
    }

    private var eyeColor: Color {
        colorScheme == .dark
            ? MonolithPalette.graphiteCanvas
            : Color.white
    }

    private var starColor: Color {
        colorScheme == .dark
            ? Color(red: 145.0 / 255.0, green: 198.0 / 255.0, blue: 251.0 / 255.0)
            : Color(red: 108.0 / 255.0, green: 175.0 / 255.0, blue: 238.0 / 255.0)
    }

    var body: some View {
        ZStack {
            // Character body + face + celebration foot trails
            Canvas { context, canvasSize in
                let scale = min(canvasSize.width, canvasSize.height) / 1254.0
                let offsetX = (canvasSize.width - 1254.0 * scale) / 2.0
                let offsetY = (canvasSize.height - 1254.0 * scale) / 2.0
                let transform = CGAffineTransform(translationX: offsetX, y: offsetY)
                    .scaledBy(x: scale, y: scale)

                // Body silhouette (C1.3 faithful proportions)
                let bodyPath = Self.bodyPath().applying(transform)
                context.fill(bodyPath, with: .color(bodyColor))

                // Eyes
                switch mood {
                case .resting, .celebrating:
                    let smilePath = Self.smileEyesPath().applying(transform)
                    context.stroke(
                        smilePath,
                        with: .color(eyeColor),
                        style: StrokeStyle(lineWidth: 28 * scale, lineCap: .round, lineJoin: .round)
                    )
                case .sleeping:
                    let sleepPath = Self.sleepEyesPath().applying(transform)
                    context.stroke(
                        sleepPath,
                        with: .color(eyeColor),
                        style: StrokeStyle(lineWidth: 28 * scale, lineCap: .round, lineJoin: .round)
                    )
                case .thinking:
                    let openEyes = Self.openEyesPath().applying(transform)
                    context.fill(openEyes, with: .color(eyeColor))
                }

                // Celebration motion lines beneath feet
                if mood == .celebrating {
                    let trailPath = Self.footTrailPath().applying(transform)
                    context.stroke(
                        trailPath,
                        with: .color(bodyColor.opacity(0.85)),
                        style: StrokeStyle(lineWidth: 24 * scale, lineCap: .round)
                    )
                }
            }
            .scaleEffect(
                x: reduceMotion ? 1.0 : (breathe ? 1.02 : 1.0),
                y: reduceMotion ? 1.0 : (breathe ? 0.97 : 1.0),
                anchor: .bottom
            )
            .rotationEffect(.degrees(mood == .thinking && !reduceMotion ? (breathe ? -5 : -2) : 0))
            .offset(y: reduceMotion ? 0 : hopOffset)

            // Mist Ice Blue 4-point star + rays (shown for celebrating, thinking, and subtly for resting)
            if mood != .sleeping {
                Canvas { context, canvasSize in
                    let scale = min(canvasSize.width, canvasSize.height) / 1254.0
                    let offsetX = (canvasSize.width - 1254.0 * scale) / 2.0
                    let offsetY = (canvasSize.height - 1254.0 * scale) / 2.0
                    let transform = CGAffineTransform(translationX: offsetX, y: offsetY)
                        .scaledBy(x: scale, y: scale)

                    let star = Self.starPath().applying(transform)
                    context.fill(star, with: .color(starColor))

                    if mood == .celebrating {
                        let rays = Self.starRaysPath().applying(transform)
                        context.stroke(
                            rays,
                            with: .color(bodyColor),
                            style: StrokeStyle(lineWidth: 22 * scale, lineCap: .round)
                        )
                    }
                }
                .scaleEffect(reduceMotion ? 1.0 : starScale, anchor: UnitPoint(x: 0.70, y: 0.22))
                .opacity(starOpacity)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .onAppear { startAnimation(for: mood) }
        .onChange(of: mood) { _, newMood in
            startAnimation(for: newMood)
        }
    }

    private func startAnimation(for targetMood: Mood) {
        breathe = false
        hopOffset = 0

        if reduceMotion {
            starScale = 1.0
            starOpacity = targetMood == .resting ? 0.85 : 1.0
            return
        }

        switch targetMood {
        case .resting:
            starScale = 0.92
            starOpacity = 0.85
            withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) {
                breathe = true
            }

        case .sleeping:
            starScale = 0.0
            starOpacity = 0.0
            withAnimation(.easeInOut(duration: 3.6).repeatForever(autoreverses: true)) {
                breathe = true
            }

        case .thinking:
            starScale = 0.84
            starOpacity = 0.65
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                breathe = true
                starScale = 1.08
                starOpacity = 1.0
            }

        case .celebrating:
            starScale = 0.4
            starOpacity = 0.0
            withAnimation(.spring(response: 0.32, dampingFraction: 0.58)) {
                hopOffset = -size * 0.11
                starScale = 1.06
                starOpacity = 1.0
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(320))
                guard mood == .celebrating else { return }
                withAnimation(.spring(response: 0.42, dampingFraction: 0.74)) {
                    hopOffset = 0
                    starScale = 1.0
                }
            }
        }
    }

    // MARK: - Vector Paths (1254x1254 coordinate space)

    private static func bodyPath() -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 306, y: 902))
        p.addCurve(
            to: CGPoint(x: 259, y: 647),
            control1: CGPoint(x: 278, y: 820),
            control2: CGPoint(x: 259, y: 733)
        )
        p.addCurve(
            to: CGPoint(x: 564, y: 274),
            control1: CGPoint(x: 259, y: 436),
            control2: CGPoint(x: 383, y: 274)
        )
        p.addCurve(
            to: CGPoint(x: 911, y: 725),
            control1: CGPoint(x: 757, y: 274),
            control2: CGPoint(x: 877, y: 463)
        )
        p.addLine(to: CGPoint(x: 929, y: 719))
        p.addQuadCurve(to: CGPoint(x: 976, y: 748), control: CGPoint(x: 963, y: 712))
        p.addLine(to: CGPoint(x: 995, y: 805))
        p.addQuadCurve(to: CGPoint(x: 975, y: 851), control: CGPoint(x: 1005, y: 838))
        p.addLine(to: CGPoint(x: 849, y: 905))
        p.addQuadCurve(to: CGPoint(x: 799, y: 885), control: CGPoint(x: 814, y: 916))
        p.addLine(to: CGPoint(x: 778, y: 825))
        p.addLine(to: CGPoint(x: 522, y: 879))
        p.addLine(to: CGPoint(x: 537, y: 954))
        p.addQuadCurve(to: CGPoint(x: 509, y: 999), control: CGPoint(x: 544, y: 991))
        p.addLine(to: CGPoint(x: 429, y: 1017))
        p.addQuadCurve(to: CGPoint(x: 392, y: 985), control: CGPoint(x: 399, y: 1021))
        p.addLine(to: CGPoint(x: 379, y: 911))
        p.addLine(to: CGPoint(x: 338, y: 919))
        p.addQuadCurve(to: CGPoint(x: 306, y: 902), control: CGPoint(x: 315, y: 924))
        p.closeSubpath()
        return p
    }

    private static func smileEyesPath() -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 494, y: 518))
        p.addCurve(
            to: CGPoint(x: 600, y: 498),
            control1: CGPoint(x: 491, y: 439),
            control2: CGPoint(x: 579, y: 434)
        )
        p.move(to: CGPoint(x: 652, y: 486))
        p.addCurve(
            to: CGPoint(x: 757, y: 464),
            control1: CGPoint(x: 644, y: 412),
            control2: CGPoint(x: 731, y: 398)
        )
        return p
    }

    private static func sleepEyesPath() -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 490, y: 500))
        p.addQuadCurve(to: CGPoint(x: 594, y: 482), control: CGPoint(x: 542, y: 552))
        p.move(to: CGPoint(x: 652, y: 468))
        p.addQuadCurve(to: CGPoint(x: 754, y: 450), control: CGPoint(x: 704, y: 520))
        return p
    }

    private static func openEyesPath() -> Path {
        var p = Path()
        p.addEllipse(in: CGRect(x: 514, y: 452, width: 64, height: 72))
        p.addEllipse(in: CGRect(x: 670, y: 422, width: 64, height: 72))
        return p
    }

    private static func footTrailPath() -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 619, y: 1007))
        p.addQuadCurve(to: CGPoint(x: 678, y: 1102), control: CGPoint(x: 665, y: 1054))
        p.move(to: CGPoint(x: 695, y: 1004))
        p.addQuadCurve(to: CGPoint(x: 752, y: 1101), control: CGPoint(x: 736, y: 1045))
        return p
    }

    private static func starPath() -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 873, y: 179))
        p.addQuadCurve(to: CGPoint(x: 885, y: 179), control: CGPoint(x: 879, y: 166))
        p.addQuadCurve(to: CGPoint(x: 956, y: 250), control: CGPoint(x: 900, y: 232))
        p.addQuadCurve(to: CGPoint(x: 956, y: 262), control: CGPoint(x: 966, y: 256))
        p.addQuadCurve(to: CGPoint(x: 885, y: 333), control: CGPoint(x: 900, y: 280))
        p.addQuadCurve(to: CGPoint(x: 873, y: 333), control: CGPoint(x: 879, y: 344))
        p.addQuadCurve(to: CGPoint(x: 803, y: 262), control: CGPoint(x: 856, y: 279))
        p.addQuadCurve(to: CGPoint(x: 803, y: 250), control: CGPoint(x: 791, y: 256))
        p.addQuadCurve(to: CGPoint(x: 873, y: 179), control: CGPoint(x: 856, y: 234))
        p.closeSubpath()
        return p
    }

    private static func starRaysPath() -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 952, y: 180))
        p.addLine(to: CGPoint(x: 987, y: 127))
        p.move(to: CGPoint(x: 990, y: 213))
        p.addLine(to: CGPoint(x: 1040, y: 181))
        return p
    }
}
