import Observation
import QuartzCore
import SwiftUI

/// Frame-driven spring & inertia engine for TaskRoller.
/// Drives a true continuous `position` at up to 120Hz via CADisplayLink so
/// SwiftUI renders every intermediate arc step without slot-swap teleportation.
@MainActor
@Observable
final class TaskRollerEngine {
    enum Phase: Equatable {
        case idle
        case dragging
        case settling
    }

    private(set) var position: Double = 0
    private(set) var velocity: Double = 0
    private(set) var phase: Phase = .idle
    private(set) var targetPosition: Double = 0

    @ObservationIgnored private var displayLink: CADisplayLink?
    @ObservationIgnored private var lastTimestamp: CFTimeInterval = 0
    @ObservationIgnored private var onSettled: ((Double) -> Void)?
    @ObservationIgnored private var onStep: ((Double, Double) -> Void)?

    func syncIdlePosition(_ value: Double) {
        guard phase == .idle else { return }
        position = value
        targetPosition = value
        velocity = 0
    }

    func beginDrag() {
        stopDisplayLink()
        phase = .dragging
        velocity = 0
    }

    func updateDragPosition(_ value: Double) {
        position = value
        targetPosition = value
    }

    func settle(
        to target: Double,
        initialVelocity: Double,
        reducedMotion: Bool,
        onStep: ((Double, Double) -> Void)? = nil,
        onSettled: @escaping (Double) -> Void
    ) {
        stopDisplayLink()
        targetPosition = target
        self.onStep = onStep
        self.onSettled = onSettled

        if reducedMotion || (abs(position - target) < 0.001 && abs(initialVelocity) < 0.01) {
            position = target
            velocity = 0
            phase = .idle
            onStep?(target, 0)
            onSettled(target)
            return
        }

        velocity = initialVelocity
        phase = .settling
        startDisplayLink()
    }

    func commitImmediately() -> Double {
        stopDisplayLink()
        let finalTarget = phase == .settling ? targetPosition : position.rounded()
        position = finalTarget
        targetPosition = finalTarget
        velocity = 0
        phase = .idle
        return finalTarget
    }

    func stop() {
        stopDisplayLink()
        velocity = 0
        if phase == .settling {
            position = targetPosition
        }
        phase = .idle
    }

    private func startDisplayLink() {
        let proxy = DisplayLinkTarget { [weak self] link in
            self?.tick(link)
        }
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkTarget.handleTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        lastTimestamp = 0
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = 0
    }

    private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt: Double = lastTimestamp > 0 ? min(1.0 / 30.0, max(1.0 / 240.0, now - lastTimestamp)) : (1.0 / 60.0)
        lastTimestamp = now

        // Critically damped spring: omega = 13.5 rad/s gives brisk, natural Apple-Watch-like settle
        let omega = 13.5
        let displacement = position - targetPosition
        let acceleration = -(omega * omega) * displacement - (2.0 * omega) * velocity
        velocity += acceleration * dt
        position += velocity * dt
        onStep?(position, velocity)

        if abs(position - targetPosition) < 0.0018 && abs(velocity) < 0.018 {
            position = targetPosition
            velocity = 0
            phase = .idle
            stopDisplayLink()
            onStep?(targetPosition, 0)
            let callback = onSettled
            onSettled = nil
            onStep = nil
            callback?(targetPosition)
        }
    }

    private final class DisplayLinkTarget: NSObject {
        private let handler: (CADisplayLink) -> Void
        init(handler: @escaping (CADisplayLink) -> Void) {
            self.handler = handler
        }
        @objc func handleTick(_ link: CADisplayLink) {
            handler(link)
        }
    }
}

struct TaskRoller: View {
    let tasks: [String]
    let current: String
    @Binding var open: Bool
    @Binding var isDirectDragging: Bool
    @Binding var gaze: Double
    @Binding var previewTask: String
    let stageHeight: CGFloat
    let choose: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var engine = TaskRollerEngine()
    @State private var dragOrigin: Double?
    @State private var gazeAnchorY: CGFloat = 0
    @GestureState private var isDraggingGesture = false

    private var selectedIndex: Double { Double(tasks.firstIndex(of: current) ?? 0) }
    private var loops: Bool { tasks.count >= 5 }
    private var openMotion: Animation { reduced ? .easeInOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.82) }

    // Unified arc geometry: drag pitch equals exact center tangent step (R * theta)
    private var arcRadius: Double { Double(min(188, stageHeight * 0.47)) }
    private var stepAngle: Double { 0.42 }
    private var stepPitch: Double { max(48, arcRadius * stepAngle) }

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
        if raw < 0 {
            let over = -raw
            return -(over / (1.0 + over * 1.4)) * 0.45
        }
        if raw > maxIdx {
            let over = raw - maxIdx
            return maxIdx + (over / (1.0 + over * 1.4)) * 0.45
        }
        return raw
    }

    private var activeValidIndex: Int {
        guard !tasks.isEmpty else { return 0 }
        let clamped = Int(clampTarget(engine.position.rounded()))
        return wrappedIndex(clamped)
    }

    private var activeTaskName: String {
        guard !tasks.isEmpty else { return current }
        return tasks[activeValidIndex]
    }

    private func updatePreview() {
        let name = activeTaskName
        if previewTask != name {
            previewTask = name
        }
    }

    private func commitSelection(at target: Double) {
        guard !tasks.isEmpty else { return }
        let idx = wrappedIndex(Int(clampTarget(target).rounded()))
        let name = tasks[idx]
        previewTask = name
        if name != current {
            choose(name)
        }
    }

    private func settleTo(_ rawTarget: Double, velocitySteps: Double, closeAfter: Bool) {
        let target = clampTarget(rawTarget)
        engine.settle(
            to: target,
            initialVelocity: velocitySteps,
            reducedMotion: reduced,
            onStep: { pos, vel in
                updatePreview()
                if !reduced {
                    // Gaze eases naturally with remaining travel & motion direction (upward scroll -> look down)
                    let remaining = target - pos
                    let combined = remaining * 0.7 + vel * 0.08
                    gaze = min(1, max(-1, combined))
                }
            },
            onSettled: { finalTarget in
                gaze = 0
                commitSelection(at: finalTarget)
                if closeAfter {
                    withAnimation(openMotion) { open = false }
                }
            }
        )
    }

    private func handleTap(at y: Double) {
        guard !tasks.isEmpty else { return }
        if !open {
            engine.syncIdlePosition(selectedIndex)
            previewTask = current
            isDirectDragging = false
            withAnimation(openMotion) { open = true }
            return
        }

        let dy = y - Double(stageHeight / 2)
        let ratio = min(0.98, max(-0.98, dy / arcRadius))
        let tappedSteps = asin(ratio) / stepAngle
        if abs(tappedSteps) < 0.52 {
            let finalTarget = engine.commitImmediately()
            gaze = 0
            commitSelection(at: finalTarget)
            withAnimation(openMotion) { open = false }
        } else {
            let stepDelta = tappedSteps.rounded()
            let base = engine.phase == .settling ? engine.targetPosition : engine.position.rounded()
            settleTo(base + stepDelta, velocitySteps: 0, closeAfter: false)
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("taskAnchor"))
            .updating($isDraggingGesture) { _, state, _ in
                state = true
            }
            .onChanged { v in
                guard !tasks.isEmpty else { return }
                if dragOrigin == nil {
                    guard abs(v.translation.height) >= abs(v.translation.width) * 0.75 else { return }
                    if !open {
                        engine.syncIdlePosition(selectedIndex)
                        // Keep roller anchored in-place under the user's finger while dragging directly
                        isDirectDragging = true
                        withAnimation(openMotion) { open = true }
                    }
                    engine.beginDrag()
                    dragOrigin = engine.position
                    gazeAnchorY = v.translation.height
                }

                let deltaSteps = -Double(v.translation.height) / stepPitch
                let nextPos = rubberBand((dragOrigin ?? selectedIndex) + deltaSteps)
                engine.updateDragPosition(nextPos)
                updatePreview()

                // Keep user's preferred gaze direction: swipe up -> look down, swipe down -> look up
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
                guard dragOrigin != nil else { return }
                dragOrigin = nil
                if isDirectDragging {
                    withAnimation(openMotion) { isDirectDragging = false }
                }
                let velocitySteps = max(-18.0, min(18.0, -Double(v.velocity.height) / stepPitch))
                let projected = engine.position + velocitySteps * 0.16
                settleTo(projected.rounded(), velocitySteps: velocitySteps, closeAfter: false)
            }
    }

    // Continuous Gaussian focus weight eliminates 0.42/0.45 hard-threshold flicker
    @ViewBuilder
    private func slotRow(_ slot: Int) -> some View {
        let pos = engine.position
        let nearest = Int(pos.rounded())
        let frac = pos - Double(nearest)
        let d = Double(slot) - frac
        let distance = abs(d)
        let rawIndex = nearest + slot
        let inBounds = !tasks.isEmpty && (loops || (rawIndex >= 0 && rawIndex < tasks.count))
        let title = inBounds ? tasks[wrappedIndex(rawIndex)] : ""

        let focus = exp(-pow(distance / 0.68, 2))
        let edgeFade = max(0, min(1, (2.55 - distance) / 0.65))
        let alpha: Double = {
            guard inBounds else { return 0 }
            if !open { return slot == 0 ? 1 : 0 }
            return (0.14 + 0.86 * focus) * edgeFade
        }()
        let scale: Double = reduced ? 1.0 : (0.68 + 0.32 * focus)

        Text(title)
            .font(.system(size: 25, weight: .semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.62)
            .frame(width: open ? 188 : 210, height: 46)
            .scaleEffect(scale)
            .rotation3DEffect(.degrees(reduced ? 0 : -d * 16), axis: (x: 1, y: 0, z: 0), perspective: 0.16)
            .opacity(alpha)
            .offset(
                x: open ? min(98, arcRadius * 0.92 * (1 - cos(d * stepAngle))) : 0,
                y: open ? sin(d * stepAngle) * arcRadius : 0
            )
    }

    var body: some View {
        ZStack {
            ForEach(-3...3, id: \.self) { slot in
                slotRow(slot)
            }
        }
        .background {
            if !open {
                // Soft, icon-free subtle capsule in collapsed state; fades out cleanly on open
                Capsule()
                    .fill((colorScheme == .dark ? Color.white : Color.black).opacity(colorScheme == .dark ? 0.08 : 0.045))
                    .frame(height: 44)
                    .padding(.horizontal, 18)
                    .transition(.opacity)
            }
        }
        .animation(reduced ? .easeInOut(duration: 0.1) : .easeOut(duration: 0.11), value: open)
        .frame(width: open ? 276 : 248, height: open ? stageHeight : 48)
        .mask {
            if open {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black, location: 0.13),
                        .init(color: .black, location: 0.87),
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
        .gesture(drag.exclusively(before: SpatialTapGesture().onEnded { handleTap(at: $0.location.y) }))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("选择任务")
        .accessibilityValue(activeTaskName)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { handleTap(at: Double(stageHeight / 2)) }
        .sensoryFeedback(.selection, trigger: activeValidIndex)
        .onAppear {
            engine.syncIdlePosition(selectedIndex)
            previewTask = current
        }
        .onChange(of: current) { _, newValue in
            guard dragOrigin == nil, engine.phase == .idle else { return }
            engine.syncIdlePosition(selectedIndex)
            previewTask = newValue
        }
        .onChange(of: tasks) { _, _ in
            guard dragOrigin == nil, engine.phase == .idle else { return }
            engine.syncIdlePosition(selectedIndex)
            previewTask = current
        }
        .onChange(of: isDraggingGesture) { _, active in
            // Recover cleanly if system cancels the drag without calling onEnded
            if !active, dragOrigin != nil {
                dragOrigin = nil
                if isDirectDragging {
                    withAnimation(openMotion) { isDirectDragging = false }
                }
                settleTo(engine.position.rounded(), velocitySteps: 0, closeAfter: false)
            }
        }
        .onChange(of: open) { _, isOpen in
            if !isOpen {
                dragOrigin = nil
                isDirectDragging = false
                let finalTarget = engine.commitImmediately()
                gaze = 0
                commitSelection(at: finalTarget)
            }
        }
        .onDisappear {
            dragOrigin = nil
            isDirectDragging = false
            engine.stop()
            gaze = 0
        }
    }
}
