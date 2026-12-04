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
    @State private var dragOffsetX: CGFloat = 0
    @State private var isDismissingCard = false
    @State private var undoStack: [ReviewUndoAction] = []
    @State private var inspectingSession: LocalStudySession?
    @State private var isImmersiveReading = false

    private struct DeckPartitions {
        let totalReviewCount: Int
        let pending: [LocalStudySession]
        let reviewed: [LocalStudySession]
    }

    /// Single-pass partition computed once per render (instead of 4x repeated filtering during swipe frames).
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

        ZStack {
            MonolithCanvasBackground()

            VStack(spacing: isImmersiveReading ? 0 : 6) {
                if !isImmersiveReading {
                    compactHeaderBar(pendingCount: partitions.pending.count, reviewedCount: partitions.reviewed.count)
                        .padding(.horizontal, 12)
                        .padding(.top, 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if segment == .pending {
                    pendingDeckArea(partitions: partitions)
                        .padding(.horizontal, 6)
                        .padding(.bottom, 14)
                } else {
                    reviewedListArea(reviewed: partitions.reviewed)
                        .padding(.horizontal, 12)
                }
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
            .background(
                Capsule()
                    .fill(colorScheme == .dark ? MonolithPalette.graphiteCard : Color(uiColor: .secondarySystemGroupedBackground))
            )
            .overlay(
                Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1 / displayScale)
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
                            .background(
                                Circle()
                                    .fill(colorScheme == .dark ? MonolithPalette.graphiteCard : Color(uiColor: .secondarySystemGroupedBackground))
                            )
                            .overlay(
                                Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1 / displayScale)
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
    private func pendingDeckArea(partitions: DeckPartitions) -> some View {
        if partitions.totalReviewCount == 0 {
            emptyStateCard(
                icon: "sparkles.rectangle.stack",
                title: "还没有图文复习卡片",
                subtitle: "当 Muse 为你的学习记录生成图文复习页并同步后，卡片会自动出现在这里。"
            )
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
        } else {
            let backCount = min(2, max(0, partitions.pending.count - 1))
            let frontSession = partitions.pending[0]
            ZStack {
                // Lightweight opaque depth cards behind front card (0 WebView, 0 ghosting)
                ForEach((1...max(1, backCount)).reversed(), id: \.self) { depth in
                    if depth <= backCount {
                        backPlaceholderCard(stackIndex: depth)
                    }
                }

                // Stable front card identity reuses the single WKWebView across card transitions
                frontReviewCard(for: frontSession)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func backPlaceholderCard(stackIndex: Int) -> some View {
        let opaqueFill = colorScheme == .dark
            ? MonolithPalette.graphiteCard
            : Color(uiColor: .secondarySystemGroupedBackground)
        return RoundedRectangle(cornerRadius: 32, style: .continuous)
            .fill(opaqueFill)
            .overlay(
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
            .scaleEffect(max(0.92, 1.0 - CGFloat(stackIndex) * 0.04))
            .offset(y: CGFloat(stackIndex) * 5)
            .opacity(max(0.32, 1.0 - Double(stackIndex) * 0.34))
            .zIndex(Double(10 - stackIndex))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func frontReviewCard(for session: LocalStudySession) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        let rightProgress = min(max((dragOffsetX - 24) / 70, 0), 1)
        let leftProgress = min(max((-dragOffsetX - 24) / 70, 0), 1)
        let cardRadius: CGFloat = 32
        let opaqueFill = colorScheme == .dark
            ? MonolithPalette.graphiteCard
            : Color(uiColor: .secondarySystemGroupedBackground)

        return ZStack(alignment: .top) {
            Group {
                if let html = session.reviewHtml {
                    ReviewHtmlWebView(
                        documentId: "\(session.id)::\(session.updatedAt)::\(html.count)",
                        html: html,
                        colorScheme: colorScheme
                    ) { immersive in
                        if isImmersiveReading != immersive {
                            isImmersiveReading = immersive
                        }
                    }
                } else {
                    opaqueFill
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(opaqueFill)
            .clipShape(RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .strokeBorder(accent.opacity(colorScheme == .dark ? 0.24 : 0.2), lineWidth: 1)
            )

            // Swipe feedback stamps
            HStack {
                if rightProgress > 0.02 {
                    swipeStamp(
                        title: "✓ 已复习",
                        color: Color(red: 110.0 / 255.0, green: 196.0 / 255.0, blue: 156.0 / 255.0),
                        rotation: -8
                    )
                    .opacity(rightProgress)
                }
                Spacer()
                if leftProgress > 0.02 {
                    swipeStamp(
                        title: "↻ 稍后再看",
                        color: MonolithPalette.warmAmber,
                        rotation: 8
                    )
                    .opacity(leftProgress)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 20)
            .allowsHitTesting(false)
        }
        .offset(x: reduceMotion ? 0 : dragOffsetX)
        .opacity(reduceMotion && isDismissingCard ? 0 : 1)
        .rotationEffect(.degrees(!reduceMotion ? Double(dragOffsetX / 24.0) : 0))
        .zIndex(10)
        .allowsHitTesting(!isDismissingCard)
        .simultaneousGesture(horizontalSwipeGesture(for: session.id))
        .accessibilityAction(named: "标为已复习") {
            commitSwipe(sessionId: session.id, isReviewed: true)
        }
        .accessibilityAction(named: "稍后再看") {
            commitSwipe(sessionId: session.id, isReviewed: false)
        }
    }

    private func swipeStamp(title: String, color: Color, rotation: Double) -> some View {
        Text(title)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(color.opacity(0.55), lineWidth: 1.5)
            )
            .rotationEffect(.degrees(rotation))
    }

    private func horizontalSwipeGesture(for sessionId: String) -> some Gesture {
        DragGesture(minimumDistance: 20, coordinateSpace: .local)
            .onChanged { value in
                guard !isDismissingCard else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if abs(dx) > abs(dy) * 1.25 || abs(dragOffsetX) > 12 {
                    dragOffsetX = dx
                }
            }
            .onEnded { value in
                guard !isDismissingCard else { return }
                let predicted = value.predictedEndTranslation.width
                if dragOffsetX > 95 || (dragOffsetX > 45 && predicted > 180) {
                    commitSwipe(sessionId: sessionId, isReviewed: true)
                } else if dragOffsetX < -95 || (dragOffsetX < -45 && predicted < -180) {
                    commitSwipe(sessionId: sessionId, isReviewed: false)
                } else {
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.8)) {
                        dragOffsetX = 0
                    }
                }
            }
    }

    private func commitSwipe(sessionId: String, isReviewed: Bool) {
        guard !isDismissingCard else { return }
        isDismissingCard = true
        let feedback = UINotificationFeedbackGenerator()
        feedback.notificationOccurred(isReviewed ? .success : .warning)

        let targetX: CGFloat = isReviewed ? 440 : -440
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .easeOut(duration: 0.22)) {
            dragOffsetX = targetX
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 150 : 220))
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
            dragOffsetX = 0
            isImmersiveReading = false
            isDismissingCard = false
        }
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

    private func reviewedListArea(reviewed: [LocalStudySession]) -> some View {
        ScrollView {
            if reviewed.isEmpty {
                emptyStateCard(
                    icon: "tray",
                    title: "还没有已复习的卡片",
                    subtitle: "在「待复习」里看完后向右滑，卡片会归档到这里。"
                )
                .padding(.top, 40)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(reviewed, id: \.id) { session in
                        reviewedRow(session)
                    }
                }
                .padding(.top, 4)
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
