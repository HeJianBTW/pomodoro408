import SwiftUI

/// Sumi companion mascot — unified round-footed vector character shared across
/// empty states, celebrations, Q&A companion, and compact action badges.
struct SumiCharacterView: View {
    enum Mood: Equatable {
        case resting
        case sleeping
        case celebrating
        case thinking
        case badge
    }

    let mood: Mood
    var size: CGFloat = 72

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var breathe = false
    @State private var hopOffset: CGFloat = 0
    @State private var starScale: CGFloat = 1.0
    @State private var starOpacity: Double = 1.0

    private var inkColor: Color {
        colorScheme == .dark
            ? Color(red: 0.91, green: 0.93, blue: 0.95)
            : Color(red: 0.15, green: 0.17, blue: 0.19)
    }

    private var paperColor: Color {
        colorScheme == .dark
            ? Color(red: 0.071, green: 0.078, blue: 0.09)
            : Color(white: 0.98)
    }

    private var sparkColor: Color {
        Color(red: 0.52, green: 0.78, blue: 0.97)
    }

    private var isCompact: Bool {
        mood == .badge || size <= 40
    }

    var body: some View {
        ZStack {
            // Subtle ground shadow for full-size states
            if !isCompact {
                Canvas { context, canvasSize in
                    var canvas = context
                    let scale = min(canvasSize.width, canvasSize.height) / 960.0
                    canvas.translateBy(x: canvasSize.width / 2, y: canvasSize.height / 2)
                    canvas.scaleBy(x: scale, y: scale)
                    canvas.translateBy(x: -514, y: -550)

                    let liftFactor = hopOffset < 0 ? 0.78 : 1.0
                    let shadowRect = CGRect(
                        x: 512 - 260 * liftFactor,
                        y: 916 - 18,
                        width: 520 * liftFactor,
                        height: 36
                    )
                    canvas.fill(
                        Path(ellipseIn: shadowRect),
                        with: .color(inkColor.opacity(hopOffset < 0 ? 0.05 : 0.09))
                    )
                }
            }

            // Character body, round feet, and expressive eyes
            Canvas { context, canvasSize in
                var canvas = context
                let viewBox: CGFloat = mood == .badge ? 880.0 : 960.0
                let scale = min(canvasSize.width, canvasSize.height) / viewBox
                canvas.translateBy(x: canvasSize.width / 2, y: canvasSize.height / 2)
                canvas.scaleBy(x: scale, y: scale)
                canvas.translateBy(x: -514, y: -550)

                // Body silhouette
                canvas.fill(SumiTimerCompanion.silhouette, with: .color(inkColor))

                // Round feet with paper cutout stroke
                let footOutline: Double = isCompact ? 18 : 12
                let kickAngle: Double = (mood == .celebrating && hopOffset < 0) ? 1.0 : 0.0
                for isLeft in [true, false] {
                    let pivotX = isLeft ? 321.0 : 702.0
                    var foot = canvas
                    foot.translateBy(x: pivotX, y: 813)
                    foot.rotate(by: .degrees((isLeft ? 10 : -13) * kickAngle))
                    foot.translateBy(x: -pivotX, y: -813)
                    let path = isLeft ? SumiTimerCompanion.leftFoot : SumiTimerCompanion.rightFoot
                    foot.stroke(
                        path,
                        with: .color(paperColor),
                        style: StrokeStyle(lineWidth: footOutline, lineCap: .round, lineJoin: .round)
                    )
                    foot.fill(path, with: .color(inkColor))
                }

                // Face placement matching SumiTimerCompanion
                var face = canvas
                let faceOffsetY: Double = mood == .sleeping ? 512 : 470
                let faceTilt: Double = mood == .sleeping ? -4 : 3
                face.translateBy(x: 518, y: faceOffsetY)
                face.rotate(by: .degrees(faceTilt))
                face.translateBy(x: -500, y: -360)

                let eyeLineWidth: Double = isCompact ? 38 : 28
                switch mood {
                case .resting, .celebrating, .badge:
                    face.stroke(
                        SumiTimerCompanion.smile,
                        with: .color(paperColor),
                        style: StrokeStyle(lineWidth: eyeLineWidth, lineCap: .round, lineJoin: .round)
                    )
                case .sleeping:
                    face.stroke(
                        SumiTimerCompanion.sleep,
                        with: .color(paperColor),
                        style: StrokeStyle(lineWidth: eyeLineWidth, lineCap: .round, lineJoin: .round)
                    )
                case .thinking:
                    // Curious open eyes glancing slightly up-right toward the spark
                    for (ex, ey) in [(407.0, 368.0), (577.0, 358.0)] {
                        let sclera = Path(ellipseIn: CGRect(x: ex - 32, y: ey - 41, width: 64, height: 82))
                        face.fill(sclera, with: .color(paperColor))
                        if colorScheme == .dark {
                            let glint = Path(ellipseIn: CGRect(x: ex + 10 - 9, y: ey - 14 - 9, width: 18, height: 18))
                            face.fill(glint, with: .color(.white.opacity(0.95)))
                            let subGlint = Path(ellipseIn: CGRect(x: ex - 8 - 4, y: ey + 12 - 4, width: 8, height: 8))
                            face.fill(subGlint, with: .color(.white.opacity(0.72)))
                        } else {
                            let pupil = Path(ellipseIn: CGRect(x: ex + 8 - 16, y: ey - 10 - 16, width: 32, height: 32))
                            face.fill(pupil, with: .color(inkColor))
                            let glint = Path(ellipseIn: CGRect(x: ex + 13 - 5, y: ey - 16 - 5, width: 10, height: 10))
                            face.fill(glint, with: .color(.white))
                        }
                    }
                }
            }
            .scaleEffect(
                x: (reduceMotion || mood == .badge) ? 1.0 : (breathe ? 1.022 : 1.0),
                y: (reduceMotion || mood == .badge) ? 1.0 : (breathe ? 0.972 : 1.0),
                anchor: .bottom
            )
            .rotationEffect(.degrees(mood == .thinking && !reduceMotion ? (breathe ? -4 : -1) : 0))
            .animation(breatheAnimation, value: breathe)
            .offset(y: (reduceMotion || mood == .badge) ? 0 : hopOffset)

            // Mist Ice Blue 4-point spark star
            if mood != .sleeping {
                Canvas { context, canvasSize in
                    var canvas = context
                    let viewBox: CGFloat = mood == .badge ? 880.0 : 960.0
                    let scale = min(canvasSize.width, canvasSize.height) / viewBox
                    canvas.translateBy(x: canvasSize.width / 2, y: canvasSize.height / 2)
                    canvas.scaleBy(x: scale, y: scale)
                    canvas.translateBy(x: -514, y: -550)

                    var star = canvas
                    let starScaleFactor: Double = mood == .badge ? 0.92 : 0.86
                    star.translateBy(x: 794, y: 254)
                    star.scaleBy(x: starScaleFactor, y: starScaleFactor)
                    star.translateBy(x: -752, y: -188)
                    star.fill(SumiTimerCompanion.spark, with: .color(sparkColor))
                }
                .scaleEffect((reduceMotion || mood == .badge) ? 1.0 : starScale, anchor: UnitPoint(x: 0.78, y: 0.22))
                .opacity(mood == .badge ? 1.0 : starOpacity)
                .animation(breatheAnimation, value: starScale)
                .animation(breatheAnimation, value: starOpacity)
                .offset(y: (reduceMotion || mood == .badge) ? 0 : hopOffset * 1.15)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .onAppear { startAnimation(for: mood) }
        .onChange(of: mood) { _, newMood in
            startAnimation(for: newMood)
        }
    }

    private var breatheAnimation: Animation? {
        guard !reduceMotion else { return nil }
        switch mood {
        case .resting:
            return .easeInOut(duration: 2.8).repeatForever(autoreverses: true)
        case .sleeping:
            return .easeInOut(duration: 3.6).repeatForever(autoreverses: true)
        case .thinking:
            return .easeInOut(duration: 1.1).repeatForever(autoreverses: true)
        case .badge, .celebrating:
            return nil
        }
    }

    private func startAnimation(for targetMood: Mood) {
        breathe = false
        hopOffset = 0

        if reduceMotion || targetMood == .badge {
            starScale = 1.0
            starOpacity = targetMood == .resting ? 0.9 : 1.0
            return
        }

        switch targetMood {
        case .badge:
            starScale = 1.0
            starOpacity = 1.0

        case .resting:
            starScale = 0.94
            starOpacity = 0.92
            DispatchQueue.main.async {
                guard mood == .resting else { return }
                breathe = true
                starScale = 1.03
                starOpacity = 1.0
            }

        case .sleeping:
            starScale = 0.0
            starOpacity = 0.0
            DispatchQueue.main.async {
                guard mood == .sleeping else { return }
                breathe = true
            }

        case .thinking:
            starScale = 0.84
            starOpacity = 0.65
            DispatchQueue.main.async {
                guard mood == .thinking else { return }
                breathe = true
                starScale = 1.10
                starOpacity = 1.0
            }

        case .celebrating:
            starScale = 0.45
            starOpacity = 0.0
            DispatchQueue.main.async {
                guard mood == .celebrating else { return }
                withAnimation(.spring(response: 0.32, dampingFraction: 0.58)) {
                    hopOffset = -size * 0.11
                    starScale = 1.08
                    starOpacity = 1.0
                }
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
}
