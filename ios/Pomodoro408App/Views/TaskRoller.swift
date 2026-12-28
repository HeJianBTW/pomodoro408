import SwiftUI

struct TaskRoller: View {
    let tasks: [String]
    let current: String
    @Binding var open: Bool
    @Binding var gaze: Double
    let stageHeight: CGFloat
    let choose: (String) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var position = 0.0
    @State private var origin: Double?
    @State private var gazeAnchorY: CGFloat = 0
    @State private var generation = 0

    private var selected: Double { Double(tasks.firstIndex(of: current) ?? 0) }
    private var loops: Bool { tasks.count >= 5 }
    private var motion: Animation { reduced ? .easeInOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.80) }
    private var pitch: Double { 82 }

    private func wrappedIndex(_ n: Int) -> Int {
        guard !tasks.isEmpty else { return 0 }
        return (n % tasks.count + tasks.count) % tasks.count
    }

    private func clampTarget(_ target: Double) -> Double {
        guard !tasks.isEmpty else { return 0 }
        if loops { return target }
        return min(Double(tasks.count - 1), max(0, target))
    }

    private func rubberBand(_ raw: Double) -> Double {
        guard !loops, !tasks.isEmpty else { return raw }
        let maxIdx = Double(tasks.count - 1)
        if raw < 0 { return raw * 0.28 }
        if raw > maxIdx { return maxIdx + (raw - maxIdx) * 0.28 }
        return raw
    }

    private func lockTask(at target: Double) {
        guard !tasks.isEmpty else { return }
        let idx = wrappedIndex(Int(target.rounded()))
        choose(tasks[idx])
    }

    private func settle(_ rawTarget: Double, closeAfter: Bool) {
        let target = clampTarget(rawTarget)
        generation += 1
        lockTask(at: target)
        withAnimation(motion) {
            position = target
            gaze = 0
            if closeAfter {
                open = false
            }
        }
    }

    private func tap(_ y: Double) {
        guard !tasks.isEmpty else { return }
        if !open {
            if wrappedIndex(Int(position.rounded())) != Int(selected) {
                position = selected
            }
            withAnimation(motion) { open = true }
            return
        }
        let step = (y - Double(stageHeight / 2)) / 76.0
        if abs(step) < 0.62 {
            settle(position.rounded(), closeAfter: true)
        } else {
            let delta = step > 0 ? 1.0 : -1.0
            settle((position + delta).rounded(), closeAfter: false)
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named("taskAnchor"))
            .onChanged { v in
                guard !tasks.isEmpty, abs(v.translation.height) > abs(v.translation.width) || origin != nil else { return }
                if origin == nil {
                    generation += 1
                    if !open && wrappedIndex(Int(position.rounded())) != Int(selected) {
                        position = selected
                    }
                    origin = position
                    gazeAnchorY = v.translation.height
                    if !open {
                        withAnimation(motion) { open = true }
                    }
                }
                let offset = -v.translation.height / pitch
                let nextPos = rubberBand((origin ?? selected) + offset)
                position = nextPos
                lockTask(at: clampTarget(nextPos.rounded()))

                let range: CGFloat = 110
                var deltaY = v.translation.height - gazeAnchorY
                if deltaY > range {
                    gazeAnchorY = v.translation.height - range
                    deltaY = range
                } else if deltaY < -range {
                    gazeAnchorY = v.translation.height + range
                    deltaY = -range
                }
                gaze = reduced ? 0 : Double(-deltaY / range)
            }
            .onEnded { v in
                guard origin != nil else { return }
                origin = nil
                let momentum = max(-2.4, min(2.4, -v.velocity.height / 1100))
                let target = (position + momentum).rounded()
                settle(target, closeAfter: false)
            }
    }

    // Fixed 7 slots (-3...3) so SwiftUI never destroys/recreates views during rapid flicks
    @ViewBuilder
    private func slotRow(_ slot: Int) -> some View {
        let nearest = Int(position.rounded())
        let frac = position - Double(nearest)
        let d = Double(slot) - frac
        let distance = abs(d)
        let rawIndex = nearest + slot
        let inBounds = !tasks.isEmpty && (loops || (rawIndex >= 0 && rawIndex < tasks.count))
        let title = inBounds ? tasks[wrappedIndex(rawIndex)] : ""
        let isCenterFocus = distance < 0.42
        let alpha: Double = {
            guard inBounds else { return 0 }
            if !open { return slot == 0 ? 1 : 0 }
            if distance >= 2.45 { return 0 }
            let falloff = pow(max(0, 1 - distance / 2.45), 1.65)
            return distance < 0.45 ? (0.42 + 0.58 * falloff) : falloff * 0.62
        }()

        Text(title)
            .font(.system(size: isCenterFocus ? 25 : 23, weight: isCenterFocus ? .bold : .medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.62)
            .frame(width: open ? 186 : 210, height: 46)
            .scaleEffect(reduced ? 1 : max(0.66, 1 - distance * 0.165))
            .rotation3DEffect(.degrees(reduced ? 0 : -d * 16), axis: (x: 1, y: 0, z: 0), perspective: 0.16)
            .opacity(alpha)
            .offset(
                x: open ? min(98, 174 * (1 - cos(d * 0.42))) : 0,
                y: open ? sin(d * 0.42) * Double(min(188, stageHeight * 0.47)) : 0
            )
    }

    var body: some View {
        ZStack {
            ForEach(-3...3, id: \.self) { slot in
                slotRow(slot)
            }

            HStack(spacing: 7) {
                Text(current).font(.system(size: 25, weight: .bold)).lineLimit(1).hidden()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .opacity(open ? 0 : 1)
            .offset(x: 10)
        }
        .frame(width: open ? 276 : 248, height: open ? stageHeight : 48)
        .mask {
            if open {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black, location: 0.14),
                        .init(color: .black, location: 0.86),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                Rectangle()
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .gesture(drag.exclusively(before: SpatialTapGesture().onEnded { tap($0.location.y) }))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("选择任务")
        .accessibilityValue(tasks.isEmpty ? current : tasks[wrappedIndex(Int(position.rounded()))])
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { tap(Double(stageHeight / 2)) }
        .sensoryFeedback(.selection, trigger: Int(position.rounded()))
        .onAppear { position = selected }
        .onChange(of: current) { _, _ in
            guard origin == nil else { return }
            if wrappedIndex(Int(position.rounded())) != Int(selected) {
                position = selected
            }
        }
    }
}
