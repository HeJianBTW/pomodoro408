import SwiftUI

struct TaskRoller: View {
    let tasks: [String]
    let current: String
    @Binding var open: Bool
    @Binding var gaze: Double
    let lift: CGFloat
    let choose: (String) -> Void
    let create: () -> Void
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var position = 0.0
    @State private var origin: Double?
    @State private var gazeAnchorY: CGFloat = 0
    @State private var wasOpen = false
    @State private var generation = 0
    private var selected: Double { Double(tasks.firstIndex(of: current) ?? 0) }
    private var motion: Animation { reduced ? .easeInOut(duration: 0.15) : .spring(response: 0.43, dampingFraction: 0.79) }
    private var pitch: Double { 84 }
    private func index(_ n: Int) -> Int { (n % tasks.count + tasks.count) % tasks.count }
    private func settle(_ target: Double, commit: Bool) {
        generation += 1
        let ticket = generation
        withAnimation(motion, completionCriteria: .logicallyComplete) {
            position = target
            gaze = 0
        } completion: {
            guard ticket == generation, open else { return }
            if commit {
                let name = tasks[index(Int(target))]
                choose(name)
                withAnimation(motion) { open = false }
            }
        }
    }
    private func tap(_ y: Double) {
        guard !tasks.isEmpty else { return }
        if !open {
            if index(Int(position.rounded())) != Int(selected) { position = selected }
            withAnimation(motion) { open = true }
        } else {
            let step = (y - 204) / 76
            if abs(step) < 0.65 {
                settle(position.rounded(), commit: true)
            } else {
                settle((position + (step > 0 ? 1 : -1)).rounded(), commit: false)
            }
        }
    }
    private var drag: some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named("taskAnchor"))
            .onChanged { v in
                guard !tasks.isEmpty, abs(v.translation.height) > abs(v.translation.width) || origin != nil else { return }
                if origin == nil {
                    generation += 1
                    wasOpen = open
                    origin = position
                    gazeAnchorY = v.translation.height
                    withAnimation(motion) { open = true }
                }
                let offset = -v.translation.height / pitch
                position = (origin ?? selected) + offset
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
                guard let start = origin else { return }
                origin = nil
                let delta = -v.translation.height / pitch
                let flick = !wasOpen && abs(delta) < 1.65
                let momentum = max(-2.6, min(2.6, -v.velocity.height / 1050))
                let target = flick ? start + (abs(delta) > 0.29 ? (delta > 0 ? 1 : -1) : 0) : (position + momentum).rounded()
                settle(target, commit: flick)
            }
    }
    @ViewBuilder private func row(_ n: Int) -> some View {
        let d = Double(n) - position
        let distance = abs(d)
        let visible = distance < min(2.55, Double(tasks.count) / 2 + 0.001)
        let alpha = max(0, 1 - distance * 0.54 + distance * distance * 0.095) * min(1, max(0, (2.5 - distance) * 2))
        Text(tasks[index(n)])
            .font(.system(size: 24, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: open ? 179 : 205, height: 44)
            .scaleEffect(reduced ? 1 : max(0.67, 1 - distance * 0.145))
            .rotation3DEffect(.degrees(reduced ? 0 : -d * 17), axis: (x: 1, y: 0, z: 0), perspective: 0.15)
            .opacity(visible && (open || distance < 0.5) ? alpha : 0)
            .shadow(color: .black.opacity(open ? 0.08 * alpha : 0), radius: 7, y: 4)
            .offset(x: open ? min(104, 183 * (1 - cos(d * 0.44))) : 0,
                    y: open ? sin(d * 0.44) * 192 : 0)
    }
    var body: some View {
        ZStack {
            if !tasks.isEmpty {
                let nearest = Int(position.rounded())
                ForEach((nearest - 3)...(nearest + 3), id: \.self) { n in row(n) }
            }
            HStack(spacing: 7) {
                Text(current).font(.system(size: 24, weight: .semibold)).lineLimit(1).hidden()
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            }.opacity(open ? 0 : 1).offset(x: 10)
        }
        .frame(width: open ? 290 : 248, height: open ? 408 : 48)
        .contentShape(Rectangle())
        .gesture(drag.exclusively(before: SpatialTapGesture().onEnded { tap($0.location.y) }))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("选择任务")
        .accessibilityValue(tasks.isEmpty ? current : tasks[index(Int(position.rounded()))])
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { tap(204) }
        .sensoryFeedback(.selection, trigger: Int(position.rounded()))
        .overlay {
            if open {
                Button(action: create) { Label("新建任务", systemImage: "plus").font(.subheadline.weight(.medium)).frame(height: 44) }
                    .foregroundStyle(.secondary).offset(x: 72, y: 207)
            }
        }
        .offset(x: open ? -74 : 0, y: open ? -lift : 0)
        .onAppear { position = selected }
    }
}
