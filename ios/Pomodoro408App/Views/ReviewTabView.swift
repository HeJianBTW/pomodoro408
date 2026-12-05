import Pomodoro408Core
import SwiftData
import SwiftUI
import UIKit

private enum ReviewSegment: String, CaseIterable, Identifiable {
    case pending
    case reviewed

    var id: String { rawValue }
}

private enum ReviewUndoAction {
    case reviewed(ReviewUndoSnapshot)
    case deferred(sessionId: String)
}

struct ReviewTabView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    @Query(
        filter: #Predicate<LocalStudySession> { $0.deletedAt == nil },
        sort: \LocalStudySession.startedAt,
        order: .reverse
    )
    private var allSessions: [LocalStudySession]

    @State private var segment: ReviewSegment = .pending
    @State private var deferredOrderIds: [String] = []
    @State private var undoStack: [ReviewUndoAction] = []
    @State private var inspectingSession: LocalStudySession?
    @State private var isImmersiveReading = false
    @State private var safeAreaTop: CGFloat = 59

    private struct DeckPartitions {
        let totalReviewCount: Int
        let pending: [LocalStudySession]
        let reviewed: [LocalStudySession]
    }

    /// Single-pass partition computed only when SwiftData or deferredOrderIds actually change (never during 120Hz swipe frames).
    private func computePartitions() -> DeckPartitions {
        var rawPending: [LocalStudySession] = []
        var reviewed: [LocalStudySession] = []
        for s in allSessions where s.hasReviewCard {
            if s.reviewStatus == .REVIEWED {
                reviewed.append(s)
            } else {
                rawPending.append(s)
            }
        }
        let orderedPending: [LocalStudySession]
        if deferredOrderIds.isEmpty {
            orderedPending = rawPending
        } else {
            let deferredSet = Set(deferredOrderIds)
            var front: [LocalStudySession] = []
            var byId: [String: LocalStudySession] = [:]
            front.reserveCapacity(rawPending.count)
            for s in rawPending {
                if deferredSet.contains(s.id) {
                    byId[s.id] = s
                } else {
                    front.append(s)
                }
            }
            let tail = deferredOrderIds.compactMap { byId[$0] }
            orderedPending = front + tail
        }
        return DeckPartitions(
            totalReviewCount: rawPending.count + reviewed.count,
            pending: orderedPending,
            reviewed: reviewed
        )
    }

    var body: some View {
        let partitions = computePartitions()
        let surfaceColor = colorScheme == .dark
            ? MonolithPalette.graphiteCanvas
            : Color(red: 0.965, green: 0.969, blue: 0.976)
        let headerClearance = safeAreaTop + 44

        ZStack(alignment: .top) {
            surfaceColor.ignoresSafeArea()

            if segment == .pending {
                pendingDeckArea(partitions: partitions, topInset: headerClearance)
            } else {
                reviewedListArea(reviewed: partitions.reviewed, topInset: 46)
                    .padding(.horizontal, 12)
            }

            // Subtle top fade so status bar clock/icons stay legible as content glides behind the Dynamic Island.
            LinearGradient(
                colors: [
                    surfaceColor.opacity(0.95),
                    surfaceColor.opacity(0.68),
                    surfaceColor.opacity(0.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: safeAreaTop + (isImmersiveReading ? 12 : 24))
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)

            if !isImmersiveReading {
                compactHeaderBar(pendingCount: partitions.pending.count, reviewedCount: partitions.reviewed.count)
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.safeAreaInsets.top
        } action: { newTop in
            if newTop > 0, abs(safeAreaTop - newTop) > 0.5 {
                safeAreaTop = newTop
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.88), value: isImmersiveReading)
        .onChange(of: segment) { _, newValue in
            if newValue != .pending {
                isImmersiveReading = false
            }
        }
        .sheet(item: $inspectingSession) { session in
            ReviewReaderSheet(session: session)
        }
    }

    private func compactHeaderBar(pendingCount: Int, reviewedCount: Int) -> some View {
        ZStack {
            HStack(spacing: 2) {
                segmentButton(.pending, title: "待复习 \(pendingCount)")
                segmentButton(.reviewed, title: "已复习 \(reviewedCount)")
            }
            .padding(3)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1 / displayScale)
            )

            HStack {
                Spacer()
                if !undoStack.isEmpty && segment == .pending {
                    Button {
                        performUndo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(
                                Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1 / displayScale)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("撤回上一次滑动")
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private func segmentButton(_ target: ReviewSegment, title: String) -> some View {
        let isSelected = segment == target
        let accent = MonolithPalette.accent(for: colorScheme)
        return Button {
            withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.85)) {
                segment = target
            }
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? accent : .secondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background {
                    if isSelected {
                        Capsule().fill(accent.opacity(colorScheme == .dark ? 0.16 : 0.12))
                    }
                }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func pendingDeckArea(partitions: DeckPartitions, topInset: CGFloat) -> some View {
        if partitions.totalReviewCount == 0 {
            emptyStateCard(
                icon: "sparkles.rectangle.stack",
                title: "还没有图文复习卡片",
                subtitle: "当 Muse 为你的学习记录生成图文复习页并同步后，卡片会自动出现在这里。"
            )
            .padding(.horizontal, 12)
            .padding(.top, 52)
            .padding(.bottom, 14)
        } else if partitions.pending.isEmpty {
            emptyStateCard(
                icon: "checkmark.circle.fill",
                title: "今日复习已清零",
                subtitle: "全部 \(partitions.totalReviewCount) 张 408 卡片已完成复习。",
                actionTitle: "全部重刷一遍"
            ) {
                coordinator.resetAllReviewedSessions(partitions.reviewed)
                deferredOrderIds.removeAll()
                undoStack.removeAll()
            }
            .padding(.horizontal, 12)
            .padding(.top, 52)
            .padding(.bottom, 14)
        } else {
            let frontSession = partitions.pending[0]
            SwipeableReviewDeckCard(
                sessionId: frontSession.id,
                documentId: "\(frontSession.id)::\(frontSession.syncSeq ?? 0)::\(frontSession.updatedAt)::\(frontSession.reviewHtml?.count ?? 0)",
                html: frontSession.reviewHtml ?? "",
                topInset: topInset,
                onScrollImmersionChanged: { immersive in
                    if isImmersiveReading != immersive {
                        isImmersiveReading = immersive
                    }
                },
                onCommitSwipe: { sessionId, isReviewed in
                    handleCommitSwipe(sessionId: sessionId, isReviewed: isReviewed)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(.container, edges: .vertical)
        }
    }

    private func handleCommitSwipe(sessionId: String, isReviewed: Bool) {
        if isReviewed {
            deferredOrderIds.removeAll { $0 == sessionId }
            if let snapshot = coordinator.markSessionReviewed(id: sessionId) {
                undoStack.append(.reviewed(snapshot))
            }
        } else {
            deferredOrderIds.removeAll { $0 == sessionId }
            deferredOrderIds.append(sessionId)
            undoStack.append(.deferred(sessionId: sessionId))
        }
        isImmersiveReading = false
    }

    private func performUndo() {
        guard let last = undoStack.last else { return }
        switch last {
        case .reviewed(let snapshot):
            if coordinator.restoreSessionReview(snapshot) {
                undoStack.removeLast()
                deferredOrderIds.removeAll { $0 == snapshot.sessionId }
            }
        case .deferred(let sessionId):
            undoStack.removeLast()
            deferredOrderIds.removeAll { $0 == sessionId }
        }
    }

    private func reviewedListArea(reviewed: [LocalStudySession], topInset: CGFloat) -> some View {
        ScrollView {
            if reviewed.isEmpty {
                emptyStateCard(
                    icon: "tray",
                    title: "还没有已复习的卡片",
                    subtitle: "在「待复习」里看完后向右滑，卡片会归档到这里。"
                )
                .padding(.top, topInset + 40)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(reviewed, id: \.id) { session in
                        reviewedRow(session)
                    }
                }
                .padding(.top, topInset + 4)
                .padding(.bottom, 24)
            }
        }
    }

    private func reviewedRow(_ session: LocalStudySession) -> some View {
        let taskName = CustomTaskResolver.displayName(topicTag: session.topicTag, subject: session.subject)
        let cardTitle = session.reviewDisplayTitle
        let duration = MonolithDurationFormatter.compactChinese(seconds: session.actualSeconds)
        let dateStr = String(UtcTimestamp.formatUtcToLocalDateTime(session.startedAt).prefix(16))
        let accent = MonolithPalette.accent(for: colorScheme)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Text(cardTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text("✓ \(max(1, session.reviewCount)) 次")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color(red: 110.0 / 255.0, green: 196.0 / 255.0, blue: 156.0 / 255.0))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(Color(red: 110.0 / 255.0, green: 196.0 / 255.0, blue: 156.0 / 255.0).opacity(0.14))
                    )
            }

            HStack(spacing: 6) {
                Text("\(taskName) · \(duration) · \(dateStr)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button("放回重刷") {
                    deferredOrderIds.removeAll { $0 == session.id }
                    coordinator.resetSessionReview(session)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent)
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .monolithGlassCard(cornerRadius: 18)
        .contentShape(Rectangle())
        .onTapGesture {
            inspectingSession = session
        }
    }

    private func emptyStateCard(
        icon: String,
        title: String,
        subtitle: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        return VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(accent)

            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)

            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(accent.opacity(0.15), in: Capsule())
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .monolithGlassCard(cornerRadius: 32)
    }
}

/// Isolated swipe container so 120Hz horizontal drags never re-evaluate the parent @Query view,
/// use stationary .global coordinates (zero transform jitter), and apply pure GPU matrix transforms
/// without per-frame offscreen SwiftUI clipShape rasterization on the WKWebView.
private struct SwipeableReviewDeckCard: View {
    let sessionId: String
    let documentId: String
    let html: String
    let topInset: CGFloat
    let onScrollImmersionChanged: (Bool) -> Void
    let onCommitSwipe: (String, Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @GestureState private var isGestureActive = false
    @State private var dragOffsetX: CGFloat = 0
    @State private var isSwipingHorizontally = false
    @State private var isDismissingCard = false
    @State private var didFireThresholdHaptic = false

    private let commitThreshold: CGFloat = 95

    var body: some View {
        let activeSwipe = isSwipingHorizontally || isDismissingCard
        let swipeProgress: CGFloat = isDismissingCard ? 1.0 : min(1.0, abs(dragOffsetX) / 60.0)
        let rightProgress = min(max((dragOffsetX - 18) / 72, 0), 1)
        let leftProgress = min(max((-dragOffsetX - 18) / 72, 0), 1)
        let isRightArmed = dragOffsetX >= commitThreshold
        let isLeftArmed = dragOffsetX <= -commitThreshold
        let surfaceFill = colorScheme == .dark
            ? MonolithPalette.graphiteCanvas
            : Color(red: 0.965, green: 0.969, blue: 0.976)
        let mintGreen = colorScheme == .dark
            ? Color(red: 110.0 / 255.0, green: 196.0 / 255.0, blue: 156.0 / 255.0)
            : Color(red: 44.0 / 255.0, green: 138.0 / 255.0, blue: 98.0 / 255.0)

        ZStack {
            // Underlying action reveal tray (Apple Mail / Readwise style): zero stamps over text, zero colored card border.
            HStack {
                revealActionBadge(
                    systemImage: "checkmark",
                    title: "已复习",
                    color: mintGreen,
                    progress: rightProgress,
                    isArmed: isRightArmed
                )
                .padding(.leading, 22)

                Spacer()

                revealActionBadge(
                    systemImage: "arrow.uturn.left",
                    title: "稍后再看",
                    color: MonolithPalette.warmAmber,
                    progress: leftProgress,
                    isArmed: isLeftArmed
                )
                .padding(.trailing, 22)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            ReviewHtmlWebView(
                documentId: documentId,
                html: html,
                colorScheme: colorScheme,
                topContentInset: topInset,
                isSwiping: activeSwipe && !reduceMotion,
                onScrollImmersionChanged: onScrollImmersionChanged
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(surfaceFill)
            .overlay {
                if activeSwipe, !reduceMotion {
                    // Clean neutral hairline only — no colored neon border.
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.10), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .shadow(
                color: activeSwipe ? Color.black.opacity(colorScheme == .dark ? 0.45 : 0.14) : .clear,
                radius: 18,
                y: 8
            )
            .scaleEffect(reduceMotion ? 1.0 : (1.0 - 0.03 * swipeProgress))
            .offset(x: reduceMotion ? 0 : dragOffsetX)
            .opacity(reduceMotion && isDismissingCard ? 0 : 1)
            .rotationEffect(.degrees(!reduceMotion ? Double(dragOffsetX / 28.0) : 0))
            .allowsHitTesting(!isDismissingCard)
        }
        // Attach DragGesture in stationary .global space on the outer container so moving the card never jitters translation!
        .simultaneousGesture(horizontalSwipeGesture)
        .onChange(of: isGestureActive) { _, active in
            // Guarantee clean recovery if iOS cancels the drag gesture (e.g. edge swipe / alert / Control Center).
            if !active, !isDismissingCard, isSwipingHorizontally {
                didFireThresholdHaptic = false
                withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.28, dampingFraction: 0.84)) {
                    dragOffsetX = 0
                    isSwipingHorizontally = false
                }
            }
        }
        .accessibilityAction(named: "标为已复习") {
            commitSwipe(isReviewed: true)
        }
        .accessibilityAction(named: "稍后再看") {
            commitSwipe(isReviewed: false)
        }
    }

    private func revealActionBadge(
        systemImage: String,
        title: String,
        color: Color,
        progress: CGFloat,
        isArmed: Bool
    ) -> some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(color.opacity(isArmed ? 0.26 : 0.13))
                    .overlay(
                        Circle().strokeBorder(color.opacity(isArmed ? 0.72 : 0.35), lineWidth: 1.25)
                    )
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(color)
            }
            .frame(width: 44, height: 44)
            .scaleEffect(isArmed ? 1.08 : (0.86 + 0.14 * progress))

            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(color.opacity(isArmed ? 1.0 : 0.75))
        }
        .opacity(Double(progress))
        .animation(reduceMotion ? .none : .spring(response: 0.22, dampingFraction: 0.78), value: isArmed)
    }

    private var horizontalSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 18, coordinateSpace: .global)
            .updating($isGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                guard !isDismissingCard else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if isSwipingHorizontally || (abs(dx) > 14 && abs(dx) > abs(dy) * 1.2) {
                    if !isSwipingHorizontally {
                        isSwipingHorizontally = true
                    }
                    dragOffsetX = dx
                    let crossed = abs(dx) >= commitThreshold
                    if crossed && !didFireThresholdHaptic {
                        didFireThresholdHaptic = true
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } else if !crossed && didFireThresholdHaptic {
                        didFireThresholdHaptic = false
                    }
                }
            }
            .onEnded { value in
                guard !isDismissingCard else { return }
                guard isSwipingHorizontally else { return }
                didFireThresholdHaptic = false
                let predicted = value.predictedEndTranslation.width
                if dragOffsetX > commitThreshold || (dragOffsetX > 45 && predicted > 180) {
                    commitSwipe(isReviewed: true)
                } else if dragOffsetX < -commitThreshold || (dragOffsetX < -45 && predicted < -180) {
                    commitSwipe(isReviewed: false)
                } else {
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.28, dampingFraction: 0.84)) {
                        dragOffsetX = 0
                        isSwipingHorizontally = false
                    }
                }
            }
    }

    private func commitSwipe(isReviewed: Bool) {
        guard !isDismissingCard else { return }
        let targetSessionId = sessionId
        isDismissingCard = true
        let feedback = UINotificationFeedbackGenerator()
        feedback.notificationOccurred(isReviewed ? .success : .warning)

        let targetX: CGFloat = isReviewed ? 440 : -440
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .easeOut(duration: 0.2)) {
            dragOffsetX = targetX
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 150 : 200))
            onCommitSwipe(targetSessionId, isReviewed)
            dragOffsetX = 0
            isSwipingHorizontally = false
            isDismissingCard = false
        }
    }
}
