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
    case deferred(cardId: String)
}

enum ReviewSwipeFeedback: Equatable {
    case none
    case reviewing(armed: Bool)
    case deferring(armed: Bool)

    var isArmed: Bool {
        switch self {
        case .none: false
        case .reviewing(let armed), .deferring(let armed): armed
        }
    }
}

private struct ReviewDeckDocument {
    let id: String
    let documentId: String
    let html: String

    init(_ card: LocalReviewCard) {
        id = card.id
        if let reviewHtml = card.reviewHtml,
           !reviewHtml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            html = reviewHtml
        } else {
            let note = card.rawNote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let fallbackText = note.isEmpty ? card.title : note
            let escapedNote = fallbackText
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            html = "<html><body><main><pre>\(escapedNote)</pre></main></body></html>"
        }
        documentId = ReviewHtmlWebView.documentId(contentId: card.id, html: html)
    }
}

struct ReviewTabView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    @Query(
        filter: #Predicate<LocalReviewCard> { $0.deletedAt == nil },
        sort: \LocalReviewCard.updatedAt,
        order: .reverse
    )
    private var allCards: [LocalReviewCard]

    @State private var segment: ReviewSegment = .pending
    @State private var deferredOrderIds: [String] = []
    @State private var undoStack: [ReviewUndoAction] = []
    @State private var undoMessage: String?
    @State private var inspectingCard: LocalReviewCard?
    @State private var isImmersiveReading = false
    @State private var safeAreaTop: CGFloat = 59
    @State private var swipeFeedback: ReviewSwipeFeedback = .none
    @Namespace private var headerPill

    private struct DeckPartitions {
        let totalReviewCount: Int
        let pending: [LocalReviewCard]
        let reviewed: [LocalReviewCard]
    }

    /// Single-pass partition computed only when SwiftData or deferredOrderIds actually change (never during 120Hz swipe frames).
    private func computePartitions() -> DeckPartitions {
        var rawPending: [LocalReviewCard] = []
        var reviewed: [LocalReviewCard] = []
        for card in allCards {
            if card.reviewStatus == .REVIEWED {
                reviewed.append(card)
            } else {
                rawPending.append(card)
            }
        }
        let orderedPending: [LocalReviewCard]
        if deferredOrderIds.isEmpty {
            orderedPending = rawPending
        } else {
            let deferredSet = Set(deferredOrderIds)
            var front: [LocalReviewCard] = []
            var byId: [String: LocalReviewCard] = [:]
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

            ZStack {
                if !isImmersiveReading || swipeFeedback != .none {
                    compactHeaderBar(pendingCount: partitions.pending.count, reviewedCount: partitions.reviewed.count)
                        .padding(.horizontal, 12)
                        .padding(.top, 4)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(MonolithMotion.pillSpring(reduceMotion: reduceMotion), value: swipeFeedback)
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
                swipeFeedback = .none
            }
        }
        .sheet(item: $inspectingCard) { card in
            ReviewReaderSheet(card: card)
        }
        .alert("撤销提示", isPresented: Binding(get: { undoMessage != nil }, set: { if !$0 { undoMessage = nil } })) {
            Button("好") { undoMessage = nil }
        } message: {
            Text(undoMessage ?? "")
        }
    }

    private func compactHeaderBar(pendingCount: Int, reviewedCount: Int) -> some View {
        let tint = swipeFeedbackTint
        return ZStack {
            if swipeFeedback == .none {
                HStack(spacing: 2) {
                    segmentButton(.pending, title: "待复习 \(pendingCount)")
                    segmentButton(.reviewed, title: "已复习 \(reviewedCount)")
                }
                .padding(3)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1 / displayScale)
                }
                .modifier(ReviewPillGeometry(namespace: headerPill, reduceMotion: reduceMotion))
                .transition(.opacity)
            } else {
                Text(swipeFeedbackTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(swipeFeedback.isArmed ? tint : Color.secondary)
                    .contentTransition(.opacity)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .background(tint.opacity(swipeFeedback.isArmed ? 0.16 : 0), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(
                            swipeFeedback.isArmed ? tint.opacity(0.36) : Color.primary.opacity(0.12),
                            lineWidth: 1 / displayScale
                        )
                    }
                    .modifier(ReviewPillGeometry(namespace: headerPill, reduceMotion: reduceMotion))
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }

            HStack {
                Spacer()
                if swipeFeedback == .none && !undoStack.isEmpty && segment == .pending {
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

    private var swipeFeedbackTitle: String {
        switch swipeFeedback {
        case .none: ""
        case .reviewing(false): "✓ 右滑标为已复习"
        case .reviewing(true): "✓ 松手标为已复习"
        case .deferring(false): "↩ 左滑稍后再看"
        case .deferring(true): "↩ 松手稍后再看"
        }
    }

    private var swipeFeedbackTint: Color {
        switch swipeFeedback {
        case .none:
            return .primary
        case .reviewing:
            return colorScheme == .dark
                ? Color(red: 110 / 255, green: 196 / 255, blue: 156 / 255)
                : Color(red: 44 / 255, green: 138 / 255, blue: 98 / 255)
        case .deferring:
            return colorScheme == .dark
                ? MonolithPalette.warmAmber
                : Color(red: 0.55, green: 0.33, blue: 0.10)
        }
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
                subtitle: "从笔记库导入或生成复习卡，同步后会出现在这里。"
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
                coordinator.resetAllReviewedCards(partitions.reviewed)
                deferredOrderIds.removeAll()
                undoStack.removeAll()
            }
            .padding(.horizontal, 12)
            .padding(.top, 52)
            .padding(.bottom, 14)
        } else {
            SwipeableReviewDeckCard(
                frontCard: ReviewDeckDocument(partitions.pending[0]),
                nextCard: partitions.pending.dropFirst().first.map(ReviewDeckDocument.init),
                topInset: topInset,
                onScrollImmersionChanged: { immersive in
                    if isImmersiveReading != immersive {
                        isImmersiveReading = immersive
                    }
                },
                onSwipeFeedbackChanged: { swipeFeedback = $0 },
                onCommitSwipe: { cardId, isReviewed in
                    handleCommitSwipe(cardId: cardId, isReviewed: isReviewed)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(.container, edges: .vertical)
        }
    }

    private func handleCommitSwipe(cardId: String, isReviewed: Bool) -> Bool {
        if isReviewed {
            guard let snapshot = coordinator.markReviewCardReviewed(id: cardId) else { return false }
            deferredOrderIds.removeAll { $0 == cardId }
            undoStack.append(.reviewed(snapshot))
        } else {
            deferredOrderIds.removeAll { $0 == cardId }
            deferredOrderIds.append(cardId)
            undoStack.append(.deferred(cardId: cardId))
        }
        return true
    }

    private func performUndo() {
        guard let last = undoStack.last else { return }
        switch last {
        case .reviewed(let snapshot):
            switch coordinator.restoreReviewCard(snapshot) {
            case .restored:
                undoStack.removeLast()
                deferredOrderIds.removeAll { $0 == snapshot.cardId }
            case .invalidated:
                undoStack.removeLast()
                undoMessage = "这次复习已在另一处更新，无法撤销。可继续撤销上一条。"
            case .failed:
                undoMessage = coordinator.lastStatusMessage ?? "撤销保存失败，请重试"
            }
        case .deferred(let cardId):
            undoStack.removeLast()
            deferredOrderIds.removeAll { $0 == cardId }
        }
    }

    private func reviewedListArea(reviewed: [LocalReviewCard], topInset: CGFloat) -> some View {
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
                    ForEach(reviewed, id: \.id) { card in
                        reviewedRow(card)
                    }
                }
                .padding(.top, topInset + 4)
                .padding(.bottom, 24)
            }
        }
    }

    private func reviewedRow(_ card: LocalReviewCard) -> some View {
        let subject = card.subject.displayNameZh
        let dateStr = String(UtcTimestamp.formatUtcToLocalDateTime(card.updatedAt).prefix(16))
        let accent = MonolithPalette.accent(for: colorScheme)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Text(card.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text("✓ \(max(1, card.reviewCount)) 次")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color(red: 110.0 / 255.0, green: 196.0 / 255.0, blue: 156.0 / 255.0))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(Color(red: 110.0 / 255.0, green: 196.0 / 255.0, blue: 156.0 / 255.0).opacity(0.14))
                    )
            }

            HStack(spacing: 6) {
                Text("\(subject) · \(dateStr)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button("放回重刷") {
                    deferredOrderIds.removeAll { $0 == card.id }
                    coordinator.resetReviewCard(card)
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
            inspectingCard = card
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

private struct ReviewPillGeometry: ViewModifier {
    let namespace: Namespace.ID
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.matchedGeometryEffect(id: "review-header-pill", in: namespace)
        }
    }
}

/// Keeps gesture updates local and gives each WebView a stable identity independent of its document.
private struct SwipeableReviewDeckCard: View {
    let frontCard: ReviewDeckDocument
    let nextCard: ReviewDeckDocument?
    let topInset: CGFloat
    let onScrollImmersionChanged: (Bool) -> Void
    let onSwipeFeedbackChanged: (ReviewSwipeFeedback) -> Void
    let onCommitSwipe: (String, Bool) -> Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    @GestureState private var isGestureActive = false
    @State private var activeSlot: Int = 0
    @State private var dragOffsetX: CGFloat = 0
    @State private var latchX: CGFloat = 0
    @State private var isSwipingHorizontally = false
    @State private var isDismissingCard = false
    @State private var isFlyingOut = false
    @State private var dismissal: Dismissal?
    @State private var slotLoads: [Int: SlotLoad] = [:]
    @State private var feedback: ReviewSwipeFeedback = .none
    @State private var didFireThresholdHaptic = false

    private struct SlotLoad: Equatable {
        let key: String
        let state: ReviewHtmlWebView.LoadState
    }

    private struct Dismissal {
        let id = UUID()
        let sessionId: String
        let isReviewed: Bool
        let targetX: CGFloat
        let duration: Double
    }

    private let commitThreshold: CGFloat = 92

    private var activeSwipe: Bool { isSwipingHorizontally || isDismissingCard }

    private var frontKey: String {
        ReviewHtmlWebView.loadKey(documentId: frontCard.documentId, colorScheme: colorScheme)
    }

    private var standbyKey: String? {
        nextCard.map { ReviewHtmlWebView.loadKey(documentId: $0.documentId, colorScheme: colorScheme) }
    }

    /// Reuses an already-rendered slot on Undo or external sync deletion so switching back is 0ms.
    private var effectiveActiveSlot: Int {
        if !activeSwipe, slotLoads[activeSlot]?.key != frontKey, slotLoads[1 - activeSlot]?.key == frontKey {
            return 1 - activeSlot
        }
        return activeSlot
    }

    private var standbyLoadState: ReviewHtmlWebView.LoadState? {
        guard let load = slotLoads[1 - effectiveActiveSlot], load.key == standbyKey else { return nil }
        return load.state
    }

    private func isSlotReady(_ slot: Int, documentId: String?) -> Bool {
        guard let documentId else { return true }
        let expected = ReviewHtmlWebView.loadKey(documentId: documentId, colorScheme: colorScheme)
        guard let load = slotLoads[slot], load.key == expected else { return false }
        return load.state == .ready
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                ForEach(0..<2) { slot in
                    webViewSlot(slot, screenWidth: geometry.size.width)
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(horizontalSwipeGesture(screenWidth: geometry.size.width))
            .accessibilityActions {
                Button("标为已复习") {
                    commitSwipe(isReviewed: true, velocityX: 0, screenWidth: geometry.size.width)
                }
                if nextCard != nil {
                    Button("稍后再看") {
                        commitSwipe(isReviewed: false, velocityX: 0, screenWidth: geometry.size.width)
                    }
                }
            }
        }
        .onChange(of: isGestureActive) { _, active in
            if !active, isSwipingHorizontally, !isDismissingCard {
                snapBack()
            }
        }
        .onChange(of: frontCard.id) {
            if activeSwipe {
                snapBack()
            }
            syncResolvedActiveSlotIfNeeded()
        }
        .onChange(of: frontCard.documentId) {
            syncResolvedActiveSlotIfNeeded()
        }
        .onDisappear {
            resetSwipe(keepFeedback: false)
        }
    }

    private func syncResolvedActiveSlotIfNeeded() {
        let resolved = effectiveActiveSlot
        guard resolved != activeSlot else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            activeSlot = resolved
        }
    }

    private func webViewSlot(_ slot: Int, screenWidth: CGFloat) -> some View {
        let isActive = slot == effectiveActiveSlot
        let card = isActive ? frontCard : nextCard
        let rounded = isActive && activeSwipe && !reduceMotion
        let progress = min(1, abs(dragOffsetX) / max(commitThreshold, screenWidth * 0.7))
        let standbyReady = standbyLoadState == .ready
        let standbyIsVisible = activeSwipe && nextCard != nil && standbyReady
        let slotReady = isSlotReady(slot, documentId: card?.documentId)
        let surfaceColor = colorScheme == .dark
            ? MonolithPalette.graphiteCanvas
            : Color(red: 0.965, green: 0.969, blue: 0.976)
        let scale = isActive ? 1 - 0.03 * progress : 0.94 + 0.06 * progress
        let opacity = isActive
            ? (reduceMotion && isFlyingOut ? 0.0 : 1.0)
            : (standbyIsVisible ? (reduceMotion ? 1.0 : 0.38 + 0.62 * progress) : 0.0)

        return ReviewHtmlWebView(
            documentId: card?.documentId,
            html: card?.html ?? "",
            colorScheme: colorScheme,
            topContentInset: topInset,
            isActive: isActive,
            cornerRadius: rounded ? 28 : 0,
            isScrollEnabled: isActive && !activeSwipe,
            onScrollImmersionChanged: isActive ? onScrollImmersionChanged : nil,
            onLoadStateChanged: { key, state in
                let load = SlotLoad(key: key, state: state)
                if slotLoads[slot] != load {
                    slotLoads[slot] = load
                }
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // Shadow on explicit solid rounded-rect shape avoids offscreen alpha shadow pass on the rotating WKWebView.
            if rounded {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(surfaceColor)
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.40 : 0.14), radius: 18, y: 8)
            }
        }
        .overlay {
            // Brief surface veil prevents flashing stale DOM if a rapid back-to-back swipe or Undo catches WebKit still painting.
            if isActive {
                surfaceColor
                    .opacity(slotReady ? 0 : 1)
                    .allowsHitTesting(false)
                    .animation(.easeOut(duration: 0.14), value: slotReady)
            }
        }
        .overlay {
            if rounded {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.10), lineWidth: 1 / displayScale)
                    .allowsHitTesting(false)
            }
        }
        .scaleEffect(reduceMotion ? 1 : scale)
        .rotationEffect(.degrees(isActive && !reduceMotion ? 6 * Double(min(max(dragOffsetX / 170, -1), 1)) : 0))
        .offset(x: isActive && !reduceMotion ? dragOffsetX : 0)
        .opacity(opacity)
        .animation(.easeOut(duration: 0.12), value: standbyReady)
        .zIndex(isActive ? 10 : 5)
        .allowsHitTesting(isActive && !isDismissingCard)
        .accessibilityHidden(!isActive)
    }

    private func horizontalSwipeGesture(screenWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($isGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                guard !isDismissingCard else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if !isSwipingHorizontally {
                    guard abs(dx) > 10, abs(dx) > abs(dy) * 1.15 else { return }
                    latchX = dx
                    isSwipingHorizontally = true
                }
                dragOffsetX = dx - latchX
                let direction = dragOffsetX == 0 ? latchX : dragOffsetX
                if direction > 0 {
                    updateFeedback(.reviewing(armed: dragOffsetX >= commitThreshold))
                } else {
                    updateFeedback(.deferring(armed: nextCard != nil && -dragOffsetX >= commitThreshold))
                }
            }
            .onEnded { value in
                guard isSwipingHorizontally, !isDismissingCard else { return }
                let dir: CGFloat = dragOffsetX >= 0 ? 1 : -1
                let v = value.velocity.width * dir // >0 means moving toward commit, <0 means flicking back to cancel
                let p = (value.predictedEndTranslation.width - latchX) * dir
                let distance = abs(dragOffsetX)
                let shouldCommit = v > -300 && (
                    distance >= commitThreshold
                    || (distance > 34 && v > 650)
                    || (distance > 40 && p > 170)
                )
                if shouldCommit {
                    commitSwipe(isReviewed: dir > 0, velocityX: max(0, v) * dir, screenWidth: screenWidth)
                } else {
                    snapBack()
                }
            }
    }

    private func updateFeedback(_ newFeedback: ReviewSwipeFeedback) {
        guard newFeedback != feedback else { return }
        feedback = newFeedback
        if newFeedback.isArmed {
            if !didFireThresholdHaptic {
                didFireThresholdHaptic = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        } else {
            didFireThresholdHaptic = false
        }
        onSwipeFeedbackChanged(newFeedback)
    }

    private func commitSwipe(isReviewed: Bool, velocityX: CGFloat, screenWidth: CGFloat) {
        guard !isDismissingCard else { return }
        guard isReviewed || nextCard != nil else {
            snapBack()
            return
        }

        let targetX = isReviewed ? screenWidth + 90 : -(screenWidth + 90)
        let speed = max(1500, abs(velocityX))
        let remaining = max(120, abs(targetX - dragOffsetX))
        let duration = min(0.19, max(0.085, Double(remaining / speed)))
        let swipe = Dismissal(sessionId: frontCard.id, isReviewed: isReviewed, targetX: targetX, duration: duration)
        dismissal = swipe
        isDismissingCard = true

        UINotificationFeedbackGenerator().notificationOccurred(isReviewed ? .success : .warning)

        let animation: Animation = reduceMotion ? .easeInOut(duration: 0.15) : .easeOut(duration: swipe.duration)
        withAnimation(animation, completionCriteria: .removed) {
            isFlyingOut = true
            dragOffsetX = swipe.targetX
        } completion: {
            guard dismissal?.id == swipe.id else { return }
            guard swipe.isReviewed || nextCard != nil else {
                snapBack()
                return
            }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            let committed = withTransaction(transaction) {
                guard onCommitSwipe(swipe.sessionId, swipe.isReviewed) else { return false }
                activeSlot = 1 - effectiveActiveSlot
                resetSwipe(keepFeedback: true)
                return true
            }
            if committed {
                withAnimation(MonolithMotion.pillSpring(reduceMotion: reduceMotion)) {
                    updateFeedback(.none)
                    onScrollImmersionChanged(false)
                }
                UIAccessibility.post(
                    notification: .announcement,
                    argument: swipe.isReviewed ? "已标为已复习" : "已延后到稍后再看"
                )
            } else {
                snapBack()
            }
        }
    }

    private func snapBack() {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.26, dampingFraction: 0.86)) {
            resetSwipe(keepFeedback: false)
        }
    }

    private func resetSwipe(keepFeedback: Bool) {
        dismissal = nil
        dragOffsetX = 0
        latchX = 0
        isSwipingHorizontally = false
        isDismissingCard = false
        isFlyingOut = false
        didFireThresholdHaptic = false
        if !keepFeedback {
            updateFeedback(.none)
        }
    }
}
