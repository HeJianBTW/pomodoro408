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

    @Query(
        filter: #Predicate<LocalStudySession> { $0.deletedAt == nil },
        sort: \LocalStudySession.startedAt,
        order: .reverse
    )
    private var allSessions: [LocalStudySession]

    @State private var segment: ReviewSegment = .pending
    @State private var deferredOrderIds: [String] = []
    @State private var undoStack: [ReviewUndoAction] = []
    @State private var undoMessage: String?
    @State private var inspectingCard: LocalReviewCard?
    @State private var qaCard: LocalReviewCard?
    @State private var qaHistories: [String: [AppCoordinator.CardQaMessage]] = [:]
    @State private var isImmersiveReading = false
    @State private var safeAreaTop: CGFloat = 59
    @State private var safeAreaBottom: CGFloat?
    @State private var swipeFeedback: ReviewSwipeFeedback = .none
    @State private var swipeProgress = ReviewSwipeProgress()
    @Namespace private var headerPill
    @Namespace private var qaTransition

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
            .opacity(swipeFeedback == .none ? 1 : 0)
            .animation(.easeOut(duration: 0.18), value: swipeFeedback == .none)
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

            if segment == .pending, let activeCard = partitions.pending.first, let safeAreaBottom {
                ReviewQaFloatingButton(
                    namespace: qaTransition,
                    safeAreaBottom: safeAreaBottom,
                    swipeProgress: swipeProgress
                ) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    qaCard = activeCard
                }
            }
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets in
            let newTop = insets.top
            if newTop > 0, abs(safeAreaTop - newTop) > 0.5 {
                safeAreaTop = newTop
            }
            safeAreaBottom = insets.bottom
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.88), value: isImmersiveReading)
        .onChange(of: segment) { _, newValue in
            if newValue != .pending {
                isImmersiveReading = false
                swipeFeedback = .none
                swipeProgress.setDragOffset(0)
            }
        }
        .sheet(item: $inspectingCard) { card in
            ReviewReaderSheet(card: card)
        }
        .sheet(item: $qaCard) { card in
            let messagesBinding = Binding<[AppCoordinator.CardQaMessage]>(
                get: { qaHistories[card.id] ?? [] },
                set: { qaHistories[card.id] = $0 }
            )
            if #available(iOS 18.0, *), !reduceMotion {
                ReviewCardQaSheet(card: card, messages: messagesBinding)
                    .navigationTransition(.zoom(sourceID: "review-qa-fab", in: qaTransition))
            } else {
                ReviewCardQaSheet(card: card, messages: messagesBinding)
            }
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
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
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
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(isSelected ? accent : .secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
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
                swipeProgress: swipeProgress,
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
        let sessionsById = Dictionary(uniqueKeysWithValues: allSessions.map { ($0.id, $0) })
        let tz = TimeZone.current
        var buckets: [String: [LocalReviewCard]] = [:]
        for card in reviewed {
            let day = reviewedDayKey(for: card, timeZone: tz)
            buckets[day, default: []].append(card)
        }
        let dayGroups = buckets.keys.sorted(by: >).map { (day: $0, cards: buckets[$0] ?? []) }

        return ScrollView {
            if reviewed.isEmpty {
                emptyStateCard(
                    icon: "tray",
                    title: "还没有已复习的卡片",
                    subtitle: "在「待复习」里看完后向右滑，卡片会归档到这里。"
                )
                .padding(.horizontal, 12)
                .padding(.top, topInset + 40)
            } else {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(dayGroups.enumerated()), id: \.element.day) { index, group in
                        Section {
                            ForEach(group.cards, id: \.id) { card in
                                reviewedRow(
                                    card,
                                    reviewDay: group.day,
                                    session: card.sourceSessionId.flatMap { sessionsById[$0] },
                                    timeZone: tz
                                )
                            }
                        } header: {
                            HStack {
                                Text(group.day)
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(group.cards.count) 张")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 4)
                            .padding(.top, index == 0 ? 0 : 8)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, topInset + 8)
                .padding(.bottom, 28)
            }
        }
    }

    private func reviewedDayKey(
        for card: LocalReviewCard,
        timeZone: TimeZone
    ) -> String {
        let timestamp = card.lastReviewedAt ?? card.updatedAt
        if let date = try? UtcTimestamp.parse(timestamp) {
            return UtcTimestamp.localCalendarDateString(date, timeZone: timeZone)
        }
        return String(timestamp.prefix(10))
    }

    private func reviewedRow(
        _ card: LocalReviewCard,
        reviewDay: String,
        session: LocalStudySession?,
        timeZone: TimeZone
    ) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        let displayTitle = ReviewCardContentParser.displayTitle(for: card)
        let timeLabel: String = {
            if let session {
                let startHHmm = UtcTimestamp.formatUtcToLocalTime(session.startedAt)
                let endHHmm = UtcTimestamp.formatUtcToLocalTime(session.endedAt)
                let dur = MonolithDurationFormatter.compactChinese(seconds: session.actualSeconds)
                let studyDay: String? = (try? UtcTimestamp.parse(session.startedAt))
                    .map { UtcTimestamp.localCalendarDateString($0, timeZone: timeZone) }
                if let studyDay, studyDay != reviewDay {
                    let shortDate = String(studyDay.suffix(5))
                    return "\(shortDate) \(startHHmm)–\(endHHmm) · \(dur)"
                }
                return "\(startHHmm) – \(endHHmm) · \(dur)"
            }
            let ts = card.lastReviewedAt ?? card.updatedAt
            return "复习于 \(UtcTimestamp.formatUtcToLocalTime(ts))"
        }()

        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 8) {
                Text(displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text("✓ \(max(1, card.reviewCount)) 次")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color(red: 110.0 / 255.0, green: 196.0 / 255.0, blue: 156.0 / 255.0))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(Color(red: 110.0 / 255.0, green: 196.0 / 255.0, blue: 156.0 / 255.0).opacity(0.14))
                    )
            }

            HStack(spacing: 8) {
                Text(card.subject.shortNameZh)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(accent.opacity(colorScheme == .dark ? 0.14 : 0.11), in: Capsule())

                Text(timeLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 6)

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

@Observable
private final class ReviewSwipeProgress {
    private(set) var fraction: CGFloat = 0
    private(set) var isSwiping = false

    func setDragOffset(_ offset: CGFloat) {
        let nextFraction = min(abs(offset) / 48, 1)
        if fraction != nextFraction {
            fraction = nextFraction
        }
    }

    func setSwiping(_ active: Bool) {
        if isSwiping != active {
            isSwiping = active
        }
    }
}

private struct ReviewQaFloatingButton: View {
    let namespace: Namespace.ID
    let safeAreaBottom: CGFloat
    let swipeProgress: ReviewSwipeProgress
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var placement: ReviewTabBarPlacement?
    @State private var placementOpacity = 1.0

    private let diameter: CGFloat = 52
    private let trailingInset: CGFloat = 18

    var body: some View {
        let progress = swipeProgress.fraction
        let isInteractive = !swipeProgress.isSwiping && progress < 0.15 && placementOpacity > 0.5
        VStack {
            Spacer(minLength: 0)
            HStack {
                Spacer(minLength: 0)
                Button(action: action) {
                    Image(systemName: "questionmark")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(MonolithPalette.accent(for: colorScheme))
                        .frame(width: diameter, height: diameter)
                        .contentShape(Circle())
                }
                .buttonStyle(MonolithPressButtonStyle())
                .monolithGlassCircle(interactive: true)
                .modifier(QaFabTransitionSource(namespace: namespace, reduceMotion: reduceMotion))
                .accessibilityLabel("针对当前卡片提问")
                .opacity((1 - progress) * placementOpacity)
                .scaleEffect(reduceMotion ? 1 : 1 - 0.18 * progress)
                .allowsHitTesting(isInteractive)
                .accessibilityHidden(!isInteractive)
                .padding(.trailing, trailingInset)
                .padding(.bottom, placement?.bottomInset ?? (safeAreaBottom + 12))
            }
        }
        .background {
            if #available(iOS 26.0, *), UIDevice.current.userInterfaceIdiom == .phone {
                ReviewTabBarGeometry(
                    buttonDiameter: diameter,
                    trailingInset: trailingInset,
                    onPlacementChanged: updatePlacement
                )
                .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .task(id: placement?.isInline) {
            guard placementOpacity == 0 else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.15)) {
                placementOpacity = 1
            }
        }
    }

    private func updatePlacement(_ newPlacement: ReviewTabBarPlacement?) {
        guard placement != newPlacement else { return }
        let changedRows = placement?.isInline != newPlacement?.isInline
        let animate = changedRows && !reduceMotion
        let anim: Animation? = animate
            ? (newPlacement?.isInline == true
                ? .spring(response: 0.18, dampingFraction: 0.88)
                : .spring(response: 0.16, dampingFraction: 0.92))
            : nil
        withAnimation(anim) {
            if reduceMotion && changedRows && placement != nil {
                placementOpacity = 0
            }
            placement = newPlacement
        }
    }
}

private struct QaFabTransitionSource: ViewModifier {
    let namespace: Namespace.ID
    let reduceMotion: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), !reduceMotion {
            content.matchedTransitionSource(id: "review-qa-fab", in: namespace)
        } else {
            content
        }
    }
}

@MainActor
private enum ReviewCardContentParser {
    private static let headingRegex = try? NSRegularExpression(pattern: #"(?is)<h([1-3])\b[^>]*>(.*?)</h\1>"#)
    private static let htmlTagRegex = try? NSRegularExpression(pattern: #"<[^>]+>"#)
    private static let leadingNumberRegex = try? NSRegularExpression(pattern: #"^\s*(?:0?\d+[\.、\s]+)"#)
    private static var headingsCache: [String: [String]] = [:]

    static func headings(for card: LocalReviewCard) -> [String] {
        guard let html = card.reviewHtml, !html.isEmpty else { return [] }
        let cacheKey = ReviewHtmlWebView.documentId(contentId: card.id, html: html)
        if let cached = headingsCache[cacheKey] {
            return cached
        }
        let parsed = extractHeadings(from: html)
        if headingsCache.count >= 256 {
            headingsCache.removeAll(keepingCapacity: true)
        }
        headingsCache[cacheKey] = parsed
        return parsed
    }

    static func extractHeadings(from html: String?) -> [String] {
        guard let html, !html.isEmpty, let regex = headingRegex else { return [] }
        let ns = html as NSString
        var results: [String] = []
        var seen = Set<String>()
        regex.enumerateMatches(in: html, range: NSRange(location: 0, length: ns.length)) { match, _, stop in
            guard let match, match.numberOfRanges >= 3 else { return }
            var text = ns.substring(with: match.range(at: 2))
            if let htmlTagRegex {
                text = htmlTagRegex.stringByReplacingMatches(
                    in: text,
                    range: NSRange(location: 0, length: (text as NSString).length),
                    withTemplate: ""
                )
            }
            text = text.replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
            if let leadingNumberRegex {
                text = leadingNumberRegex.stringByReplacingMatches(
                    in: text,
                    range: NSRange(location: 0, length: (text as NSString).length),
                    withTemplate: ""
                )
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.count >= 2, seen.insert(text).inserted {
                results.append(text)
            }
            if results.count >= 5 {
                stop.pointee = true
            }
        }
        return results
    }

    static func displayTitle(for card: LocalReviewCard) -> String {
        if let h1 = headings(for: card).first, !h1.isEmpty {
            return h1
        }
        return card.title
    }

    static func compactTopic(_ raw: String, maxChars: Int = 18) -> String {
        let cleaned = raw.components(separatedBy: CharacterSet(charactersIn: "：:—–|")).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? raw
        if cleaned.count <= maxChars { return cleaned }
        return String(cleaned.prefix(maxChars)) + "…"
    }

    static func buildQuickPrompts(for card: LocalReviewCard, headings: [String]) -> [String] {
        let primary = compactTopic(headings.first ?? card.title)
        let secondary = headings.dropFirst().first.map { compactTopic($0) }

        var prompts: [String] = []

        if primary.localizedCaseInsensitiveContains("vs")
            || primary.contains("与")
            || primary.contains("对比")
            || primary.contains("区别")
            || primary.contains("、") {
            prompts.append("「\(primary)」的核心区别和判断标准是什么？")
        } else {
            prompts.append("用一句话讲清「\(primary)」的核心原理")
        }

        if let secondary, secondary != primary {
            prompts.append("结合例子展开讲讲「\(secondary)」")
        } else {
            switch card.subject {
            case .CN:
                prompts.append("「\(primary)」涉及的协议流程或计算题怎么解？")
            case .OS:
                prompts.append("「\(primary)」在 408 大题里通常怎么出？")
            case .DS:
                prompts.append("「\(primary)」的复杂度和常见代码模板是什么？")
            case .CO:
                prompts.append("「\(primary)」的位数推导和计算公式怎么记？")
            case .GENERAL:
                prompts.append("举一个具体例子帮我理解「\(primary)」")
            }
        }

        prompts.append("「\(primary)」在 408 真题里有哪些易错坑？")
        return prompts
    }
}

private struct ReviewCardQaSheet: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    let card: LocalReviewCard
    @Binding var messages: [AppCoordinator.CardQaMessage]
    private let displayCardTitle: String
    private let quickPrompts: [String]

    @State private var draft = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var activeStreamTask: Task<Void, Never>?
    @FocusState private var isInputFocused: Bool

    init(card: LocalReviewCard, messages: Binding<[AppCoordinator.CardQaMessage]>) {
        self.card = card
        self._messages = messages
        let headings = ReviewCardContentParser.headings(for: card)
        self.displayCardTitle = headings.first.flatMap { $0.isEmpty ? nil : $0 } ?? card.title
        self.quickPrompts = ReviewCardContentParser.buildQuickPrompts(for: card, headings: headings)
    }

    var body: some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        let canvas = colorScheme == .dark ? MonolithPalette.graphiteCanvas : Color(uiColor: .systemBackground)

        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            cardContextBanner

                            if messages.isEmpty {
                                quickPromptsSection(accent: accent)
                            } else {
                                ForEach(messages) { msg in
                                    messageRow(msg, accent: accent)
                                        .id(msg.id)
                                }
                            }

                            if isLoading && (messages.last?.role != "assistant" || messages.last?.content.isEmpty == true) {
                                HStack(spacing: 8) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("DeepSeek 思考中…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.top, 4)
                                .id("qa-loading")
                            }

                            if let errorMessage {
                                HStack(spacing: 10) {
                                    Text(errorMessage)
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                    if let lastUser = messages.last(where: { $0.role == "user" }) {
                                        Button("重试") {
                                            retryQuestion(lastUser.content)
                                        }
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(accent)
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(12)
                                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .id("qa-error")
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 20)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: messages.last?.content) { _, _ in
                        if let lastId = messages.last?.id {
                            proxy.scrollTo(lastId, anchor: .bottom)
                        }
                    }
                    .onChange(of: messages.count) { _, _ in
                        if let lastId = messages.last?.id {
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo(lastId, anchor: .bottom)
                            }
                        }
                    }
                    .onChange(of: isLoading) { _, loading in
                        if loading {
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo("qa-loading", anchor: .bottom)
                            }
                        }
                    }
                }

                Divider().opacity(0.35)

                composerBar(accent: accent)
            }
            .background(canvas.ignoresSafeArea())
            .navigationTitle("卡片答疑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !messages.isEmpty && !isLoading {
                        Button("清空") {
                            messages.removeAll()
                            errorMessage = nil
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onDisappear {
            activeStreamTask?.cancel()
            activeStreamTask = nil
        }
    }

    private var cardContextBanner: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(card.subject.displayNameZh)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.tertiary)
            Text(displayCardTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
    }

    private func quickPromptsSection(accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("可以直接问当前卡片的任何细节")
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(quickPrompts, id: \.self) { prompt in
                Button {
                    send(question: prompt)
                } label: {
                    HStack {
                        Text(prompt)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(colorScheme == .dark ? MonolithPalette.graphiteCard : Color(uiColor: .secondarySystemGroupedBackground))
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private func messageRow(_ msg: AppCoordinator.CardQaMessage, accent: Color) -> some View {
        if msg.role == "user" {
            HStack {
                Spacer(minLength: 44)
                Text(msg.content)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(accent.opacity(colorScheme == .dark ? 0.22 : 0.16))
                    )
                    .textSelection(.enabled)
            }
        } else if !msg.content.isEmpty {
            QaMarkdownView(markdown: msg.content)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func composerBar(accent: Color) -> some View {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let canSend = !trimmed.isEmpty && !isLoading

        return HStack(alignment: .bottom, spacing: 8) {
            TextField("针对这张卡片提问…", text: $draft, axis: .vertical)
                .font(.subheadline)
                .lineLimit(1...4)
                .focused($isInputFocused)
                .submitLabel(.send)
                .onSubmit {
                    if canSend { send(question: trimmed) }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(colorScheme == .dark ? MonolithPalette.graphiteCard : Color(uiColor: .secondarySystemGroupedBackground))
                )

            Button {
                if canSend { send(question: trimmed) }
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(canSend ? (colorScheme == .dark ? MonolithPalette.graphiteCanvas : .white) : .secondary)
                    .frame(width: 36, height: 36)
                    .background(
                        Circle().fill(canSend ? accent : Color.primary.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel("发送提问")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func send(question: String) {
        let cleaned = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !isLoading else { return }
        let priorHistory = messages.filter { !$0.content.isEmpty }
        messages.append(.init(role: "user", content: cleaned))
        let assistantId = UUID()
        messages.append(.init(id: assistantId, role: "assistant", content: ""))
        draft = ""
        errorMessage = nil
        isLoading = true

        let cardId = card.id
        let cardTitle = card.title
        let subjectRaw = card.subjectRaw
        let content = card.reviewHtml ?? card.rawNote ?? ""
        let isSynced = card.syncState == .SYNCED

        activeStreamTask?.cancel()
        activeStreamTask = Task {
            do {
                try await coordinator.streamAskReviewCard(
                    cardId: cardId,
                    title: cardTitle,
                    subjectRaw: subjectRaw,
                    content: content,
                    isSynced: isSynced,
                    question: cleaned,
                    history: priorHistory
                ) { delta in
                    if let idx = messages.firstIndex(where: { $0.id == assistantId }) {
                        messages[idx] = .init(
                            id: assistantId,
                            role: "assistant",
                            content: messages[idx].content + delta
                        )
                    }
                }
                await MainActor.run {
                    if let idx = messages.firstIndex(where: { $0.id == assistantId }),
                       messages[idx].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        messages.remove(at: idx)
                    }
                    isLoading = false
                    activeStreamTask = nil
                }
            } catch is CancellationError {
                await MainActor.run {
                    if let idx = messages.firstIndex(where: { $0.id == assistantId }),
                       messages[idx].content.isEmpty {
                        messages.remove(at: idx)
                    }
                    isLoading = false
                    activeStreamTask = nil
                }
            } catch {
                await MainActor.run {
                    if let idx = messages.firstIndex(where: { $0.id == assistantId }),
                       messages[idx].content.isEmpty {
                        messages.remove(at: idx)
                    }
                    errorMessage = error.localizedDescription
                    isLoading = false
                    activeStreamTask = nil
                }
            }
        }
    }

    private func retryQuestion(_ question: String) {
        guard !isLoading else { return }
        if messages.last?.role == "assistant" && messages.last?.content.isEmpty == true {
            messages.removeLast()
        }
        if messages.last?.role == "user" {
            messages.removeLast()
        }
        send(question: question)
    }
}

private struct QaMarkdownView: View {
    @Environment(\.colorScheme) private var colorScheme
    let markdown: String

    private enum Block {
        case heading(level: Int, text: String)
        case paragraph(String)
        case bullet(String)
        case ordered(number: String, text: String)
        case quote(String)
        case code(String)
        case rule
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(parseBlocks().enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func blockView(_ block: Block) -> some View {
        switch block {
        case let .heading(level, text):
            inlineText(text)
                .font(level <= 2 ? .subheadline.weight(.bold) : .subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.top, 4)

        case let .paragraph(text):
            inlineText(text)
                .font(.subheadline)
                .lineSpacing(4)
                .foregroundStyle(.primary)

        case let .bullet(text):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("•")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MonolithPalette.accent(for: colorScheme))
                inlineText(text)
                    .font(.subheadline)
                    .lineSpacing(4)
                    .foregroundStyle(.primary)
            }

        case let .ordered(number, text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(number)
                    .font(.subheadline.weight(.medium).monospacedDigit())
                    .foregroundStyle(MonolithPalette.accent(for: colorScheme))
                inlineText(text)
                    .font(.subheadline)
                    .lineSpacing(4)
                    .foregroundStyle(.primary)
            }

        case let .quote(text):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(MonolithPalette.accent(for: colorScheme).opacity(0.65))
                    .frame(width: 2.5)
                inlineText(text)
                    .font(.subheadline)
                    .lineSpacing(4)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)

        case let .code(code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.primary)
                    .padding(10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(colorScheme == .dark ? MonolithPalette.graphiteCard : Color(uiColor: .secondarySystemGroupedBackground))
            )

        case .rule:
            Divider().opacity(0.35).padding(.vertical, 2)
        }
    }

    private func inlineText(_ raw: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        if let attr = try? AttributedString(markdown: raw, options: options) {
            return Text(attr)
        }
        return Text(raw)
    }

    private func parseBlocks() -> [Block] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [Block] = []
        var inCode = false
        var codeLines: [String] = []
        var paragraphLines: [String] = []

        func flushParagraph() {
            if !paragraphLines.isEmpty {
                blocks.append(.paragraph(paragraphLines.joined(separator: "\n")))
                paragraphLines.removeAll()
            }
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                flushParagraph()
                if inCode {
                    blocks.append(.code(codeLines.joined(separator: "\n")))
                    codeLines.removeAll()
                    inCode = false
                } else {
                    inCode = true
                }
                continue
            }
            if inCode {
                codeLines.append(line)
                continue
            }
            if trimmed.isEmpty {
                flushParagraph()
                continue
            }
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraph()
                blocks.append(.rule)
                continue
            }
            if let range = trimmed.range(of: #"^#{1,4}\s+"#, options: .regularExpression) {
                flushParagraph()
                let hashes = trimmed[..<range.upperBound].filter { $0 == "#" }.count
                let content = String(trimmed[range.upperBound...])
                blocks.append(.heading(level: hashes, text: content))
                continue
            }
            if trimmed.hasPrefix("> ") || trimmed == ">" {
                flushParagraph()
                blocks.append(.quote(String(trimmed.dropFirst(trimmed.hasPrefix("> ") ? 2 : 1))))
                continue
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                flushParagraph()
                blocks.append(.bullet(String(trimmed.dropFirst(2))))
                continue
            }
            if let range = trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                flushParagraph()
                let prefix = String(trimmed[..<range.upperBound]).trimmingCharacters(in: .whitespaces)
                let content = String(trimmed[range.upperBound...])
                blocks.append(.ordered(number: prefix, text: content))
                continue
            }
            paragraphLines.append(line)
        }
        if inCode && !codeLines.isEmpty {
            blocks.append(.code(codeLines.joined(separator: "\n")))
        }
        flushParagraph()
        return blocks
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
    let swipeProgress: ReviewSwipeProgress
    let onScrollImmersionChanged: (Bool) -> Void
    let onSwipeFeedbackChanged: (ReviewSwipeFeedback) -> Void
    let onCommitSwipe: (String, Bool) -> Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    @GestureState private var isGestureActive = false
    @State private var activeSlot: Int = 0
    @State private var dragOffsetX: CGFloat = 0
    @State private var dragDirection: DragDirection = .undecided
    @State private var isDismissingCard = false
    @State private var isFlyingOut = false
    @State private var dismissal: Dismissal?
    @State private var slotLoads: [Int: SlotLoad] = [:]
    @State private var feedback: ReviewSwipeFeedback = .none
    @State private var didFireThresholdHaptic = false

    private enum DragDirection {
        case undecided
        case scrolling
        case horizontal(latchX: CGFloat)
    }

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

    private var activeSwipe: Bool {
        if case .horizontal = dragDirection { return true }
        return isDismissingCard
    }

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
            // GestureState also resets when WebKit or the system cancels the drag.
            if !active { finishUncommittedDrag() }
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
                if case .undecided = dragDirection {
                    // Once a gesture starts as a scroll, leave it with WebKit for the entire touch.
                    dragDirection = abs(dx) > abs(dy) * 1.45 ? .horizontal(latchX: dx) : .scrolling
                }
                guard case let .horizontal(latchX) = dragDirection else { return }
                swipeProgress.setSwiping(true)
                setDragOffset(dx - latchX)
                let direction = dragOffsetX == 0 ? latchX : dragOffsetX
                if direction > 0 {
                    updateFeedback(.reviewing(armed: dragOffsetX >= commitThreshold))
                } else {
                    updateFeedback(.deferring(armed: nextCard != nil && -dragOffsetX >= commitThreshold))
                }
            }
            .onEnded { value in
                guard !isDismissingCard else { return }
                guard case let .horizontal(latchX) = dragDirection else {
                    finishUncommittedDrag()
                    return
                }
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

    private func finishUncommittedDrag() {
        guard !isDismissingCard else { return }
        if case .horizontal = dragDirection {
            snapBack()
        } else {
            dragDirection = .undecided
        }
    }

    private func setDragOffset(_ offset: CGFloat) {
        dragOffsetX = offset
        swipeProgress.setDragOffset(offset)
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
        swipeProgress.setSwiping(true)

        UINotificationFeedbackGenerator().notificationOccurred(isReviewed ? .success : .warning)

        let animation: Animation = reduceMotion ? .easeInOut(duration: 0.15) : .easeOut(duration: swipe.duration)
        withAnimation(animation, completionCriteria: .removed) {
            isFlyingOut = true
            setDragOffset(swipe.targetX)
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
        setDragOffset(0)
        swipeProgress.setSwiping(false)
        dragDirection = .undecided
        isDismissingCard = false
        isFlyingOut = false
        didFireThresholdHaptic = false
        if !keepFeedback {
            updateFeedback(.none)
        }
    }
}
