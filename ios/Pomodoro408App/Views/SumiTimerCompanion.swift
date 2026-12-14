import SwiftUI

struct SumiTimerCompanion: View {
    enum Pose { case idle, reading, resting }
    let pose: Pose
    let jump: Date
    let look: Date
    let direction: Double
    var isTracking: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scene
    @State private var changed = Date.distantPast
    @State private var previous = Pose.idle
    @State private var lookStart = Date.distantPast
    @State private var lookEnd = Date.distantPast

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduced || scene != .active)) { tick in
            Canvas { context, size in
                draw(context, size: size, date: tick.date)
            }
        }
        .onChange(of: pose) { old, _ in
            previous = old
            changed = Date()
        }
        .onChange(of: look) { _, newLook in
            if newLook >= lookEnd {
                lookStart = newLook
            }
            lookEnd = max(lookEnd, newLook.addingTimeInterval(1.18))
        }
        .onChange(of: isTracking) { _, tracking in
            let now = Date()
            if tracking {
                if now >= lookEnd {
                    lookStart = now
                }
                lookEnd = .distantFuture
            } else if lookEnd == .distantFuture {
                lookEnd = now.addingTimeInterval(0.45)
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext, size: CGSize, date: Date) {
        func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
        func pulse(_ x: Double, _ w: Double) -> Double { exp(-pow(x / w, 2)) }
        let t = reduced ? 0 : date.timeIntervalSinceReferenceDate
        let j = date.timeIntervalSince(jump)
        let q = clamp((j - 0.29) / 0.46)
        let fly = reduced || pose != .idle ? 0 : 4 * q * (1 - q)
        let kick = fly * fly
        let squash = reduced || pose != .idle ? 0 :
            0.088 * pulse(j - 0.228, 0.062) - 0.035 * pulse(j - 0.318, 0.045)
            + 0.072 * pulse(j - 0.796, 0.046) - 0.016 * pulse(j - 0.88, 0.06)
        let rampIn = clamp(date.timeIntervalSince(lookStart) * 6)
        let rampOut = isTracking ? 1.0 : clamp(lookEnd.timeIntervalSince(date) * 4)
        let focus = reduced || pose != .idle || (!isTracking && look < jump) ? 0 : rampIn * rampOut
        let progress = reduced ? 1 : clamp(date.timeIntervalSince(changed) / (pose == .idle ? 0.2 : 0.32))
        let mix = progress * progress * (3 - 2 * progress)
        func weight(_ target: Pose) -> Double {
            (previous == target ? 1 - mix : 0) + (pose == target ? mix : 0)
        }
        let read = weight(.reading), nap = weight(.resting)
        let tucked = read + nap
        let turn = reduced ? 0 : (1 - fly) * (1 - tucked) * (1 - focus)
            * (1.5 * sin(t * 1.15) - 5 * pulse(t.truncatingRemainder(dividingBy: 8) - 4, 0.64))
        let sy = 1 + 0.022 * sin(t * 1.72) - squash - 0.085 * nap - 0.045 * read
        let dark = scheme == .dark
        let ink = dark ? Color(red: 0.91, green: 0.93, blue: 0.95) : Color(red: 0.15, green: 0.17, blue: 0.19)
        let paper = dark ? Color(red: 0.071, green: 0.078, blue: 0.09) : Color(white: 0.98)
        let blue = Color(red: 0.52, green: 0.78, blue: 0.97)
        let spine = Color(red: 0.32, green: 0.56, blue: 0.75)
        func stroke(_ c: GraphicsContext, _ path: Path, _ color: Color, _ width: Double) {
            guard width > 0 else { return }
            c.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        func oval(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) -> Path {
            Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: 2 * rx, height: 2 * ry))
        }
        var canvas = context
        let scale = min(size.width / 1304, size.height / 1480)
        canvas.translateBy(x: size.width / 2, y: size.height / 2)
        canvas.scaleBy(x: scale, y: scale)
        canvas.translateBy(x: -512, y: -510)
        canvas.fill(oval(512, 915, 288 * (1 - 0.25 * fly + 0.1 * nap), 21), with: .color(ink.opacity(0.09 - 0.05 * fly)))
        var actor = canvas
        actor.translateBy(x: 512, y: 912 - 169 * fly - 58 * nap + 17 * read)
        actor.rotate(by: .degrees(direction * focus * 4 + turn * 0.32 - 7 * nap - 6 * kick))
        actor.scaleBy(x: 1 / sqrt(sy) - nap * 0.035, y: sy)
        actor.translateBy(x: -512, y: -912)
        actor.fill(Self.silhouette, with: .color(ink))
        for left in [true, false] {
            let x = left ? 321.0 : 702.0
            var foot = actor
            foot.translateBy(x: x, y: 813 - 113 * tucked * tucked)
            foot.rotate(by: .degrees((left ? 10 : -13) * kick))
            foot.translateBy(x: -x, y: -813)
            let path = left ? Self.leftFoot : Self.rightFoot
            stroke(foot, path, paper, 12 * (1 - tucked))
            foot.fill(path, with: .color(ink))
        }
        var face = actor
        face.translateBy(x: 500 + direction * focus * 77 + (1 - fly) * 18 - turn * 3,
                         y: 470 - 18 * kick + read * 48 - focus * 74 + nap * 96 + turn * 2)
        face.rotate(by: .degrees((1 - fly) * 3 + turn + read * 2 - nap * 7))
        face.translateBy(x: -500, y: -360)
        let eye = max(focus, read)
        stroke(face, Self.smile, paper.opacity(clamp(1 - (eye + nap) * 2)), 27)
        stroke(face, Self.sleep, paper.opacity(clamp(nap * 2 - 0.52)), 27)
        if eye > 0 {
            face.opacity = clamp(eye * 2 - 0.52)
            let blink = 1 - 0.97 * pulse(t.truncatingRemainder(dividingBy: 5.7) - 4.7, 0.082)
            face.translateBy(x: 0, y: 365 * (1 - blink))
            face.scaleBy(x: 1, y: blink)
            for (x, y) in [(407.0, 368.0), (577.0, 358.0)] {
                face.fill(oval(x, y, 32, 41), with: .color(paper))
                let dx = direction * focus * 13 + read * sin(t * 2) * 11
                face.fill(oval(x + dx, y + 13 * (read - focus), 16, 16), with: .color(ink))
            }
        }
        if nap > 0 {
            var rest = canvas
            rest.opacity = clamp((nap - 0.18) / 0.82)
            rest.translateBy(x: 12, y: 65 * (1 - nap))
            stroke(rest, Self.cover, blue, 28)
            rest.fill(Self.pages, with: .color(.white))
            stroke(rest, Self.pageLine, spine.opacity(0.3), 7)
            rest.fill(Self.ribbon, with: .color(spine))
            rest.fill(Self.paw, with: .color(ink))
            stroke(rest, Self.paw, paper, 11)
            rest.translateBy(x: 33, y: 14 * sin(t * 1.72))
            let accent = MonolithPalette.accent(for: scheme)
            stroke(rest, Self.snore, accent.opacity(0.78 + 0.21 * cos(t * 1.72)), 15)
        }
        if read > 0 {
            var book = canvas
            book.opacity = pose == .idle ? clamp(1.2 * read - 0.2) : read
            book.translateBy(x: 512, y: 912 + 92 * (1 - read) + 4 * sin(t * 1.72))
            book.scaleBy(x: 0.82 + 0.18 * read, y: 0.82 + 0.18 * read)
            book.translateBy(x: -512, y: -912)
            book.fill(Self.openPages, with: .color(dark ? Color(white: 0.15) : .white))
            stroke(book, Self.openPages, paper, 12)
            book.fill(Self.openCover, with: .color(blue))
            stroke(book, Self.openCover, paper, 12)
            stroke(book, Self.fold, spine, 9)
            book.fill(Self.emblem, with: .color(.white))
            for x in [244.0, 780.0] {
                let hand = oval(x, 778, 45, 57)
                book.fill(hand, with: .color(ink))
                stroke(book, hand, paper, 12)
            }
        }
        var star = canvas
        star.translateBy(x: 794 - 21 * fly, y: 258 + 13 * sin(t * 1.72) - 201 * fly)
        let radius = 0.82 + 0.045 * sin(t * 1.72) + 0.26 * fly
        star.scaleBy(x: radius, y: radius)
        star.translateBy(x: -752, y: -188)
        star.fill(Self.spark, with: .color(blue.opacity(1 - tucked)))
    }

    static let silhouette = Path { p in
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

    static let leftFoot = Path { p in
        p.move(to: .init(x: 276, y: 884))
        p.addCurve(to: .init(x: 269, y: 763), control1: .init(x: 230, y: 841), control2: .init(x: 231, y: 779))
        p.addCurve(to: .init(x: 373, y: 839), control1: .init(x: 313, y: 743), control2: .init(x: 362, y: 783))
        p.addQuadCurve(to: .init(x: 340, y: 915), control: .init(x: 383, y: 900))
        p.addQuadCurve(to: .init(x: 276, y: 884), control: .init(x: 309, y: 925))
        p.closeSubpath()
    }

    static let rightFoot = Path { p in
        p.move(to: .init(x: 646, y: 854))
        p.addCurve(to: .init(x: 729, y: 757), control1: .init(x: 652, y: 797), control2: .init(x: 688, y: 753))
        p.addCurve(to: .init(x: 755, y: 874), control1: .init(x: 782, y: 764), control2: .init(x: 786, y: 830))
        p.addQuadCurve(to: .init(x: 674, y: 912), control: .init(x: 716, y: 931))
        p.addQuadCurve(to: .init(x: 646, y: 854), control: .init(x: 643, y: 899))
        p.closeSubpath()
    }

    static let smile = Path { p in
        p.move(to: .init(x: 362, y: 388))
        p.addCurve(to: .init(x: 467, y: 369), control1: .init(x: 366, y: 321), control2: .init(x: 443, y: 306))
        p.move(to: .init(x: 537, y: 355))
        p.addCurve(to: .init(x: 642, y: 334), control1: .init(x: 539, y: 289), control2: .init(x: 616, y: 275))
    }

    static let sleep = Path { p in
        p.move(to: .init(x: 360, y: 366))
        p.addQuadCurve(to: .init(x: 459, y: 366), control: .init(x: 407, y: 415))
        p.move(to: .init(x: 536, y: 366))
        p.addQuadCurve(to: .init(x: 635, y: 366), control: .init(x: 583, y: 415))
    }

    private static let cover = Path { p in
        p.move(to: .init(x: 801, y: 768))
        p.addLine(to: .init(x: 274, y: 768))
        p.addCurve(to: .init(x: 274, y: 909), control1: .init(x: 172, y: 768), control2: .init(x: 172, y: 909))
        p.addLine(to: .init(x: 801, y: 909))
    }

    private static let pages = Path { p in
        p.move(to: .init(x: 802, y: 782))
        p.addLine(to: .init(x: 275, y: 782))
        p.addCurve(to: .init(x: 275, y: 895), control1: .init(x: 193, y: 782), control2: .init(x: 193, y: 895))
        p.addLine(to: .init(x: 802, y: 895))
        p.addQuadCurve(to: .init(x: 802, y: 782), control: .init(x: 778, y: 841))
        p.closeSubpath()
    }

    private static let pageLine = Path { p in
        p.move(to: .init(x: 277, y: 837))
        p.addLine(to: .init(x: 781, y: 837))
    }

    private static let ribbon = Path { p in
        p.move(to: .init(x: 338, y: 832))
        p.addLine(to: .init(x: 396, y: 832))
        p.addLine(to: .init(x: 396, y: 954))
        p.addLine(to: .init(x: 367, y: 931))
        p.addLine(to: .init(x: 338, y: 954))
        p.closeSubpath()
    }

    private static let paw = Path { p in
        p.move(to: .init(x: 543, y: 754))
        p.addCurve(to: .init(x: 626, y: 690), control1: .init(x: 542, y: 711), control2: .init(x: 581, y: 688))
        p.addCurve(to: .init(x: 690, y: 778), control1: .init(x: 679, y: 693), control2: .init(x: 710, y: 733))
        p.addCurve(to: .init(x: 567, y: 808), control1: .init(x: 670, y: 823), control2: .init(x: 611, y: 836))
        p.addQuadCurve(to: .init(x: 543, y: 754), control: .init(x: 543, y: 792))
        p.closeSubpath()
    }

    private static let snore = Path { p in
        p.move(to: .init(x: 742, y: 338))
        p.addLine(to: .init(x: 789, y: 330))
        p.addLine(to: .init(x: 751, y: 393))
        p.addLine(to: .init(x: 801, y: 383))
        p.move(to: .init(x: 821, y: 205))
        p.addLine(to: .init(x: 889, y: 217))
        p.addLine(to: .init(x: 809, y: 277))
        p.addLine(to: .init(x: 882, y: 289))
    }

    private static let openPages = Path { p in
        p.move(to: .init(x: 512, y: 666))
        p.addQuadCurve(to: .init(x: 241, y: 600), control: .init(x: 400, y: 582))
        p.addLine(to: .init(x: 271, y: 814))
        p.addQuadCurve(to: .init(x: 512, y: 880), control: .init(x: 396, y: 809))
        p.addQuadCurve(to: .init(x: 753, y: 814), control: .init(x: 632, y: 808))
        p.addLine(to: .init(x: 783, y: 600))
        p.addQuadCurve(to: .init(x: 512, y: 666), control: .init(x: 632, y: 582))
    }

    private static let openCover = Path { p in
        p.move(to: .init(x: 512, y: 696))
        p.addQuadCurve(to: .init(x: 234, y: 624), control: .init(x: 398, y: 641))
        p.addQuadCurve(to: .init(x: 217, y: 644), control: .init(x: 214, y: 622))
        p.addLine(to: .init(x: 248, y: 831))
        p.addQuadCurve(to: .init(x: 269, y: 851), control: .init(x: 251, y: 850))
        p.addQuadCurve(to: .init(x: 512, y: 912), control: .init(x: 411, y: 867))
        p.addQuadCurve(to: .init(x: 758, y: 851), control: .init(x: 623, y: 866))
        p.addQuadCurve(to: .init(x: 780, y: 829), control: .init(x: 777, y: 849))
        p.addLine(to: .init(x: 808, y: 644))
        p.addQuadCurve(to: .init(x: 791, y: 624), control: .init(x: 811, y: 622))
        p.addQuadCurve(to: .init(x: 512, y: 696), control: .init(x: 624, y: 642))
        p.closeSubpath()
    }

    private static let fold = Path { p in
        p.move(to: .init(x: 512, y: 701))
        p.addLine(to: .init(x: 512, y: 903))
    }

    private static let emblem = Path { p in
        p.move(to: .init(x: 660, y: 718))
        p.addQuadCurve(to: .init(x: 687, y: 745), control: .init(x: 664, y: 741))
        p.addQuadCurve(to: .init(x: 660, y: 772), control: .init(x: 665, y: 750))
        p.addQuadCurve(to: .init(x: 633, y: 745), control: .init(x: 656, y: 750))
        p.addQuadCurve(to: .init(x: 660, y: 718), control: .init(x: 655, y: 741))
        p.closeSubpath()
    }

    static let spark = Path { p in
        p.move(to: .init(x: 752, y: 92))
        p.addQuadCurve(to: .init(x: 848, y: 188), control: .init(x: 774, y: 165))
        p.addQuadCurve(to: .init(x: 752, y: 284), control: .init(x: 774, y: 211))
        p.addQuadCurve(to: .init(x: 656, y: 188), control: .init(x: 730, y: 211))
        p.addQuadCurve(to: .init(x: 752, y: 92), control: .init(x: 730, y: 165))
    }
}
