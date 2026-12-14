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
                mood: .sleeping,
                title: "还没有图文复习卡片",
                subtitle: "从笔记库导入或生成复习卡，同步后会出现在这里。"
            )
            .padding(.horizontal, 12)
            .padding(.top, 52)
            .padding(.bottom, 14)
        } else if partitions.pending.isEmpty {
            emptyStateCard(
                mood: .celebrating,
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
            let session = card.sourceSessionId.flatMap { sessionsById[$0] }
            let day = reviewedDayKey(for: card, session: session, timeZone: tz)
            buckets[day, default: []].append(card)
        }
        let dayGroups = buckets.keys.sorted(by: >).map { day in
            let sortedCards = (buckets[day] ?? []).sorted { lhs, rhs in
                let lTs = lhs.sourceSessionId.flatMap { sessionsById[$0]?.startedAt } ?? lhs.createdAt
                let rTs = rhs.sourceSessionId.flatMap { sessionsById[$0]?.startedAt } ?? rhs.createdAt
                return lTs > rTs
            }
            return (day: day, cards: sortedCards)
        }

        return ScrollView {
            if reviewed.isEmpty {
                emptyStateCard(
                    mood: .resting,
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
                            reviewedDayHeader(
                                dayKey: group.day,
                                count: group.cards.count,
                                isFirst: index == 0,
                                timeZone: tz
                            )
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, topInset + 8)
                .padding(.bottom, 28)
            }
        }
    }

    private func reviewedDayHeader(
        dayKey: String,
        count: Int,
        isFirst: Bool,
        timeZone: TimeZone
    ) -> some View {
        let todayKey = UtcTimestamp.localCalendarDateString(Date(), timeZone: timeZone)
        let isToday = (dayKey == todayKey)
        let label = formatReviewedDayLabel(dayKey: dayKey, todayKey: todayKey, timeZone: timeZone)
        let accent = MonolithPalette.accent(for: colorScheme)

        return HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(isToday ? accent : Color.primary.opacity(0.24))
                    .frame(width: 6, height: 6)
                Text(label)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(isToday ? .primary : .secondary)
            }

            Rectangle()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08))
                .frame(height: 0.75)

            Text("\(count) 张")
                .font(.caption2.weight(.medium).monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 4)
        .padding(.top, isFirst ? 4 : 18)
        .padding(.bottom, 2)
    }

    private func formatReviewedDayLabel(dayKey: String, todayKey: String, timeZone: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let parts = dayKey.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]),
              let date = cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12)) else {
            return dayKey
        }
        if dayKey == todayKey {
            return "今天 · \(m)月\(d)日"
        }
        if let yesterday = cal.date(byAdding: .day, value: -1, to: Date()),
           UtcTimestamp.localCalendarDateString(yesterday, timeZone: timeZone) == dayKey {
            return "昨天 · \(m)月\(d)日"
        }
        let weekdaySymbols = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let wd = cal.component(.weekday, from: date)
        let wdStr = weekdaySymbols[max(0, min(6, wd - 1))]
        let currentYear = cal.component(.year, from: Date())
        if y == currentYear {
            return "\(m)月\(d)日 · \(wdStr)"
        }
        return "\(y)年\(m)月\(d)日 · \(wdStr)"
    }

    private func reviewedDayKey(
        for card: LocalReviewCard,
        session: LocalStudySession?,
        timeZone: TimeZone
    ) -> String {
        let timestamp = session?.startedAt ?? card.createdAt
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
        mood: SumiCharacterView.Mood,
        title: String,
        subtitle: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        return VStack(spacing: 12) {
            SumiCharacterView(mood: mood, size: 84)
                .padding(.bottom, 2)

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
                    ReviewQaFabGlyph(diameter: diameter)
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
                    reduceMotion: reduceMotion,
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
        let oldPlacement = placement
        let changedRows = oldPlacement?.isInline != newPlacement?.isInline
        let jumpDistance = abs((oldPlacement?.bottomInset ?? 0) - (newPlacement?.bottomInset ?? 0))

        if oldPlacement == nil {
            withAnimation(nil) {
                placement = newPlacement
            }
            return
        }

        if reduceMotion {
            withAnimation(nil) {
                if changedRows {
                    placementOpacity = 0
                }
                placement = newPlacement
            }
            return
        }

        // Smoothly glide with a damped spring whenever the tab bar collapses/expands in a step,
        // while staying 1:1 locked during small frame-by-frame presentation tracking.
        if changedRows || jumpDistance > 12 {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                placement = newPlacement
            }
        } else {
            withAnimation(nil) {
                placement = newPlacement
            }
        }
    }
}

/// Monoline tilted-listening Sumi mochi face for the Review card Q&A FAB:
/// squishy pear-shaped contour with an intentional top-right notch holding a Mist Ice Blue `?`,
/// soft diffused cheeks, and attentive gently blinking eyes.
private struct ReviewQaFabGlyph: View {
    let diameter: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false
    @State private var isBlinking = false

    private var inkColor: Color {
        colorScheme == .dark
            ? Color(red: 0.93, green: 0.95, blue: 0.97)
            : Color(red: 0.14, green: 0.16, blue: 0.19)
    }

    private var accentColor: Color {
        Color(red: 0.52, green: 0.78, blue: 0.97)
    }

    var body: some View {
        ZStack {
            // Soft diffused cheek blush
            HStack(spacing: 13) {
                Ellipse()
                    .fill(accentColor.opacity(colorScheme == .dark ? 0.24 : 0.22))
                    .frame(width: 7.0, height: 4.0)
                    .blur(radius: 2.0)
                Ellipse()
                    .fill(accentColor.opacity(colorScheme == .dark ? 0.24 : 0.22))
                    .frame(width: 7.0, height: 4.0)
                    .blur(radius: 2.0)
            }
            .offset(x: -1.0, y: 4.8)
            .rotationEffect(.degrees(-6))

            // Monoline tilted Sumi mochi contour with top-right notch + attentive listening eyes
            Canvas { context, size in
                let scale = size.width / 52.0
                var ctx = context
                ctx.scaleBy(x: scale, y: scale)

                ctx.translateBy(x: 25.5, y: 26.5)
                ctx.rotate(by: .degrees(-6))
                ctx.translateBy(x: -25.5, y: -26.5)

                var contour = Path()
                contour.move(to: CGPoint(x: 38.6, y: 24.8))
                contour.addCurve(
                    to: CGPoint(x: 36.2, y: 36.4),
                    control1: CGPoint(x: 40.6, y: 30.2),
                    control2: CGPoint(x: 39.6, y: 34.4)
                )
                contour.addCurve(
                    to: CGPoint(x: 25.2, y: 38.4),
                    control1: CGPoint(x: 33.2, y: 38.1),
                    control2: CGPoint(x: 29.4, y: 38.4)
                )
                contour.addCurve(
                    to: CGPoint(x: 13.8, y: 36.2),
                    control1: CGPoint(x: 20.6, y: 38.4),
                    control2: CGPoint(x: 16.6, y: 38.0)
                )
                contour.addCurve(
                    to: CGPoint(x: 13.4, y: 22.8),
                    control1: CGPoint(x: 10.6, y: 34.0),
                    control2: CGPoint(x: 10.8, y: 28.4)
                )
                contour.addCurve(
                    to: CGPoint(x: 25.4, y: 13.6),
                    control1: CGPoint(x: 15.8, y: 17.4),
                    control2: CGPoint(x: 20.2, y: 13.6)
                )
                contour.addCurve(
                    to: CGPoint(x: 28.4, y: 14.0),
                    control1: CGPoint(x: 26.6, y: 13.6),
                    control2: CGPoint(x: 27.6, y: 13.8)
                )
                ctx.stroke(
                    contour,
                    with: .color(inkColor.opacity(0.88)),
                    style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round)
                )

                // Attentive listening eyes with gentle blink
                var face = ctx
                face.translateBy(x: 25.4, y: 26.4)
                let h: CGFloat = isBlinking ? 1.1 : 4.6
                let leftEye = CGRect(x: -6.8, y: -h / 2, width: 3.0, height: h)
                let rightEye = CGRect(x: 3.4, y: -h / 2 - 0.3, width: 3.0, height: h)
                face.fill(Path(roundedRect: leftEye, cornerRadius: 1.5), with: .color(inkColor))
                face.fill(Path(roundedRect: rightEye, cornerRadius: 1.5), with: .color(inkColor))
            }
            .offset(y: reduceMotion ? 0 : (breathe ? -0.45 : 0.45))

            // Mist Ice Blue `?` integrated into the top-right contour notch
            Text("?")
                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                .foregroundStyle(accentColor)
                .shadow(color: accentColor.opacity(0.35), radius: 2.5)
                .offset(x: 10.2, y: -9.8)
                .scaleEffect(reduceMotion ? 1.0 : (breathe ? 1.06 : 0.95))
        }
        .frame(width: diameter, height: diameter)
        .clipShape(Circle())
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) {
                breathe = true
            }
        }
        .task(id: !reduceMotion) {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4.0))
                guard !Task.isCancelled else { break }
                withAnimation(.easeInOut(duration: 0.08)) {
                    isBlinking = true
                }
                try? await Task.sleep(for: .milliseconds(105))
                withAnimation(.easeOut(duration: 0.12)) {
                    isBlinking = false
                }
            }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    let card: LocalReviewCard
    @Binding var messages: [AppCoordinator.CardQaMessage]
    private let displayCardTitle: String
    private let cardCacheKey: String
    private let fallbackQuestions: [String]

    @State private var suggestedQuestions: [String] = []
    @State private var promptsRevealed = false
    @State private var draft = ""
    @State private var isLoading = false
    @State private var streamPacer = QaStreamPacer()
    @State private var isPinnedToBottom = true
    @State private var pendingStreamError: String?
    @State private var streamingMessageId: UUID?
    @State private var activeRequestId: UUID?
    @State private var errorMessage: String?
    @State private var copiedMessageId: UUID?
    @State private var expandedSvg: QaExpandedSvgItem?
    @State private var activeStreamTask: Task<Void, Never>?
    @FocusState private var isInputFocused: Bool
    @Namespace private var svgZoomNamespace

    init(card: LocalReviewCard, messages: Binding<[AppCoordinator.CardQaMessage]>) {
        self.card = card
        self._messages = messages
        let headings = ReviewCardContentParser.headings(for: card)
        self.displayCardTitle = headings.first.flatMap { $0.isEmpty ? nil : $0 } ?? card.title
        let compositeContext = "\(card.subjectRaw)::\(card.title)::\(card.reviewHtml ?? card.rawNote ?? "")"
        self.cardCacheKey = ReviewHtmlWebView.documentId(contentId: card.id, html: compositeContext)
        self.fallbackQuestions = ReviewCardContentParser.buildQuickPrompts(for: card, headings: headings)
    }

    var body: some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        let canvas = colorScheme == .dark ? MonolithPalette.graphiteCanvas : Color(uiColor: .systemBackground)

        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ZStack(alignment: .bottom) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 20) {
                                cardContextBanner(accent: accent)

                                if messages.isEmpty && !isLoading {
                                    VStack(spacing: 16) {
                                        SumiCharacterView(mood: .resting, size: 72)
                                            .padding(.top, 8)

                                        if !suggestedQuestions.isEmpty {
                                            quickPromptsSection(accent: accent)
                                                .transition(.opacity)
                                        }
                                    }
                                    .frame(maxWidth: .infinity)
                                } else {
                                    ForEach(messages) { msg in
                                        messageRow(msg, accent: accent)
                                            .id(msg.id)
                                    }
                                }

                                if isLoading {
                                    streamingRow(accent: accent)
                                        .id(streamingMessageId ?? UUID())
                                }

                                if let errorMessage {
                                    errorBanner(errorMessage, accent: accent)
                                        .id("qa-error")
                                }

                                Color.clear
                                    .frame(height: 1)
                                    .id("qa-bottom")
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, 10)
                            .padding(.bottom, 24)
                        }
                        .scrollDismissesKeyboard(.interactively)
                        .modifier(QaScrollBottomObserver { nearBottom in
                            if isPinnedToBottom != nearBottom {
                                isPinnedToBottom = nearBottom
                            }
                        })
                        .background {
                            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !streamPacer.needsFrameLoop)) { tick in
                                Color.clear
                                    .frame(width: 0, height: 0)
                                    .onChange(of: tick.date) { _, _ in
                                        let settled = streamPacer.tick(
                                            now: ProcessInfo.processInfo.systemUptime,
                                            reduceMotion: reduceMotion
                                        )
                                        if settled {
                                            commitSettledStream()
                                        }
                                    }
                            }
                        }

                        if !isPinnedToBottom && (!messages.isEmpty || isLoading) {
                            Button {
                                isPinnedToBottom = true
                                withAnimation(reduceMotion ? .none : .easeOut(duration: 0.24)) {
                                    proxy.scrollTo("qa-bottom", anchor: .bottom)
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "arrow.down")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text("回到底部")
                                        .font(.caption.weight(.medium))
                                }
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .monolithGlassCapsule(interactive: true)
                            }
                            .buttonStyle(MonolithPressButtonStyle())
                            .padding(.bottom, 10)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                            .accessibilityLabel("滚动到底部查看最新回答")
                        }
                    }
                    .animation(reduceMotion ? .none : .easeOut(duration: 0.18), value: isPinnedToBottom)
                    .onChange(of: messages.count) { _, _ in
                        isPinnedToBottom = true
                        withAnimation(reduceMotion ? .none : .easeOut(duration: 0.22)) {
                            proxy.scrollTo("qa-bottom", anchor: .bottom)
                        }
                    }
                    .onChange(of: isLoading) { _, loading in
                        if loading {
                            isPinnedToBottom = true
                            withAnimation(reduceMotion ? .none : .easeOut(duration: 0.22)) {
                                proxy.scrollTo("qa-bottom", anchor: .bottom)
                            }
                        }
                    }
                    .onChange(of: streamPacer.revealedText.count) { _, _ in
                        guard isLoading, isPinnedToBottom else { return }
                        proxy.scrollTo("qa-bottom", anchor: .bottom)
                    }
                }

                composerBar(accent: accent)
            }
            .background(canvas.ignoresSafeArea())
            .navigationTitle("卡片答疑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !messages.isEmpty && !isLoading {
                        Button("清空") {
                            withAnimation(reduceMotion ? .none : .easeInOut(duration: 0.18)) {
                                messages.removeAll()
                                errorMessage = nil
                            }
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
        .sheet(item: $expandedSvg) { item in
            if #available(iOS 18.0, *), !reduceMotion {
                QaSvgFullscreenSheet(item: item)
                    .navigationTransition(.zoom(sourceID: item.sourceId, in: svgZoomNamespace))
            } else {
                QaSvgFullscreenSheet(item: item)
            }
        }
        .task(id: cardCacheKey) {
            await loadSuggestedQuestions()
        }
        .onDisappear {
            activeStreamTask?.cancel()
            activeStreamTask = nil
            streamPacer.reset()
        }
    }

    private func loadSuggestedQuestions() async {
        if let cached = coordinator.cachedSuggestedQuestions(for: cardCacheKey), cached.count >= 2 {
            suggestedQuestions = cached
            return
        }
        let fetched = await coordinator.fetchSuggestedQuestions(
            cardId: card.id,
            cacheKey: cardCacheKey,
            title: card.title,
            subjectRaw: card.subjectRaw,
            content: card.reviewHtml ?? card.rawNote ?? "",
            isSynced: card.syncState == .SYNCED
        )
        guard !Task.isCancelled else { return }
        let resolved = (fetched?.count ?? 0) >= 2 ? (fetched ?? fallbackQuestions) : fallbackQuestions
        withAnimation(reduceMotion ? .none : .easeOut(duration: 0.22)) {
            suggestedQuestions = resolved
        }
    }

    private func cardContextBanner(accent: Color) -> some View {
        HStack(spacing: 8) {
            Text(card.subject.shortNameZh)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(accent.opacity(colorScheme == .dark ? 0.16 : 0.11), in: Capsule())

            Text(displayCardTitle)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 0)
        }
        .padding(.bottom, 2)
    }

    private func quickPromptsSection(accent: Color) -> some View {
        let cardSurface = colorScheme == .dark
            ? MonolithPalette.graphiteCard
            : Color(uiColor: .secondarySystemGroupedBackground)

        return VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(suggestedQuestions.enumerated()), id: \.offset) { idx, prompt in
                Button {
                    send(question: prompt)
                } label: {
                    HStack(alignment: .center, spacing: 10) {
                        Text(prompt)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(cardSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), lineWidth: 1 / displayScale)
                    )
                }
                .buttonStyle(MonolithPressButtonStyle())
                .opacity(promptsRevealed || reduceMotion ? 1 : 0)
                .offset(y: (promptsRevealed || reduceMotion) ? 0 : 4)
                .animation(
                    reduceMotion ? .none : .easeOut(duration: 0.32).delay(Double(idx) * 0.045),
                    value: promptsRevealed
                )
            }
        }
        .onAppear {
            promptsRevealed = true
        }
        .onChange(of: suggestedQuestions) { _, _ in
            promptsRevealed = true
        }
    }

    @ViewBuilder
    private func messageRow(_ msg: AppCoordinator.CardQaMessage, accent: Color) -> some View {
        if msg.role == "user" {
            HStack {
                Spacer(minLength: 48)
                Text(msg.content)
                    .font(.system(size: 15))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(colorScheme == .dark ? MonolithPalette.graphiteCard : Color(uiColor: .secondarySystemGroupedBackground))
                    )
                    .textSelection(.enabled)
            }
        } else if !msg.content.isEmpty {
            assistantBlock(content: msg.content, messageId: msg.id, isStreaming: false, accent: accent)
        }
    }

    private func streamingRow(accent: Color) -> some View {
        ZStack(alignment: .topLeading) {
            if streamPacer.revealedText.isEmpty {
                if streamPacer.shouldShowThinking {
                    QaThinkingIndicator(reduceMotion: reduceMotion)
                        .padding(.vertical, 6)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .opacity.combined(with: .scale(scale: 0.9, anchor: .leading))
                        )
                }
            } else {
                assistantBlock(
                    content: streamPacer.revealedText,
                    messageId: nil,
                    isStreaming: true,
                    accent: accent,
                    birthTimes: streamPacer.visibleBirthTimes,
                    frameNow: streamPacer.currentTime
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(
            reduceMotion ? .none : .easeOut(duration: streamPacer.shouldShowThinking ? 0.28 : 0.20),
            value: streamPacer.shouldShowThinking
        )
        .animation(
            reduceMotion ? .none : .easeOut(duration: 0.20),
            value: streamPacer.revealedText.isEmpty
        )
    }

    private func assistantBlock(
        content: String,
        messageId: UUID?,
        isStreaming: Bool,
        accent: Color,
        birthTimes: [TimeInterval] = [],
        frameNow: TimeInterval = 0
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            QaMarkdownView(
                markdown: content,
                isStreaming: isStreaming,
                birthTimes: birthTimes,
                frameNow: frameNow,
                svgZoomNamespace: svgZoomNamespace,
                reduceMotion: reduceMotion,
                onTapSvg: { sourceId, title, svg, ratio in
                    expandedSvg = QaExpandedSvgItem(sourceId: sourceId, title: title, sanitizedSvg: svg, aspectRatio: ratio)
                }
            )
            .frame(maxWidth: .infinity, alignment: .leading)

            if !isStreaming, let messageId {
                HStack(spacing: 14) {
                    Button {
                        UIPasteboard.general.string = content
                        copiedMessageId = messageId
                        Task {
                            try? await Task.sleep(for: .seconds(1.4))
                            if copiedMessageId == messageId {
                                copiedMessageId = nil
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: copiedMessageId == messageId ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11, weight: .medium))
                            if copiedMessageId == messageId {
                                Text("已复制")
                                    .font(.caption2)
                            }
                        }
                        .foregroundStyle(copiedMessageId == messageId ? accent : Color.secondary)
                        .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("复制回答")
                }
                .padding(.top, -8)
                .transition(.opacity)
            }
        }
    }

    private func errorBanner(_ message: String, accent: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)

            Text(message)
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
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func composerBar(accent: Color) -> some View {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let canSend = !trimmed.isEmpty && !isLoading
        let fieldFill = colorScheme == .dark
            ? MonolithPalette.graphiteCard
            : Color(uiColor: .secondarySystemGroupedBackground)

        return VStack(spacing: 0) {
            Divider().opacity(0.28)
            HStack(alignment: .bottom, spacing: 8) {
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
                            .fill(fieldFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.07), lineWidth: 1 / displayScale)
                    )

                if isLoading {
                    Button {
                        stopStreaming()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.primary)
                            .frame(width: 36, height: 36)
                            .background(
                                Circle().fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10))
                            )
                    }
                    .buttonStyle(MonolithPressButtonStyle())
                    .accessibilityLabel("停止生成")
                } else {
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
                    .buttonStyle(MonolithPressButtonStyle())
                    .disabled(!canSend)
                    .accessibilityLabel("发送提问")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private func stopStreaming() {
        // Cancel the active network task and immediately finalize what is already visible.
        activeStreamTask?.cancel()
    }

    private func send(question: String) {
        let cleaned = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !isLoading else { return }
        let priorHistory = messages.filter { !$0.content.isEmpty }
        messages.append(.init(role: "user", content: cleaned))
        draft = ""
        errorMessage = nil
        pendingStreamError = nil
        isPinnedToBottom = true
        let requestId = UUID()
        let assistantMessageId = UUID()
        activeRequestId = requestId
        streamingMessageId = assistantMessageId
        streamPacer.begin(token: requestId)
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
                    guard activeRequestId == requestId else { return }
                    // Append into the frame-paced buffer; never trigger a SwiftUI render per chunk.
                    streamPacer.append(delta, token: requestId)
                }
                await MainActor.run {
                    guard activeRequestId == requestId else { return }
                    if streamPacer.fullAccumulatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        finalizeStream(
                            requestId: requestId,
                            assistantMessageId: assistantMessageId,
                            content: "",
                            error: nil
                        )
                    } else {
                        // Let the pacer smoothly drain remaining backlog (~0.3s) and settle blur-in.
                        streamPacer.markStreamEnded(token: requestId)
                    }
                }
            } catch is CancellationError {
                await MainActor.run {
                    let visible = streamPacer.revealedText.isEmpty
                        ? streamPacer.fullAccumulatedText
                        : streamPacer.revealedText
                    finalizeStream(
                        requestId: requestId,
                        assistantMessageId: assistantMessageId,
                        content: visible,
                        error: nil
                    )
                }
            } catch {
                await MainActor.run {
                    guard activeRequestId == requestId else { return }
                    if streamPacer.fullAccumulatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        finalizeStream(
                            requestId: requestId,
                            assistantMessageId: assistantMessageId,
                            content: "",
                            error: error.localizedDescription
                        )
                    } else {
                        pendingStreamError = error.localizedDescription
                        streamPacer.markStreamEnded(token: requestId)
                    }
                }
            }
        }
    }

    @MainActor
    private func commitSettledStream() {
        guard let requestId = activeRequestId,
              let assistantMessageId = streamingMessageId else { return }
        let finalText = streamPacer.fullAccumulatedText
        let err = pendingStreamError
        pendingStreamError = nil
        finalizeStream(
            requestId: requestId,
            assistantMessageId: assistantMessageId,
            content: finalText,
            error: err
        )
    }

    @MainActor
    private func finalizeStream(
        requestId: UUID,
        assistantMessageId: UUID,
        content: String,
        error: String?
    ) {
        guard activeRequestId == requestId else { return }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        withAnimation(reduceMotion ? .none : .easeOut(duration: 0.22)) {
            if !trimmed.isEmpty {
                messages.append(.init(id: assistantMessageId, role: "assistant", content: content))
            }
            streamPacer.reset()
            streamingMessageId = nil
            activeRequestId = nil
            isLoading = false
            activeStreamTask = nil
            if let error {
                errorMessage = error
            }
        }
    }

    private func retryQuestion(_ question: String) {
        guard !isLoading else { return }
        if messages.last?.role == "user" {
            messages.removeLast()
        }
        send(question: question)
    }
}

private struct QaExpandedSvgItem: Identifiable {
    let sourceId: String
    let title: String?
    let sanitizedSvg: String
    let aspectRatio: CGFloat
    var id: String { sourceId }
}

private struct QaSvgFullscreenSheet: View {
    let item: QaExpandedSvgItem
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1.0
    @GestureState private var pinchDelta: CGFloat = 1.0

    var body: some View {
        let canvas = colorScheme == .dark ? MonolithPalette.graphiteCanvas : Color(uiColor: .systemBackground)
        let currentScale = min(2.6, max(1.0, scale * pinchDelta))
        NavigationStack {
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical], showsIndicators: false) {
                    QaInlineSvgWebView(rawSvg: item.sanitizedSvg, colorScheme: colorScheme)
                        .aspectRatio(item.aspectRatio, contentMode: .fit)
                        .frame(width: max(280, geo.size.width - 32) * currentScale)
                        .padding(16)
                }
                .simultaneousGesture(
                    MagnifyGesture()
                        .updating($pinchDelta) { value, state, _ in
                            state = value.magnification
                        }
                        .onEnded { value in
                            scale = min(2.6, max(1.0, scale * value.magnification))
                        }
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(canvas.ignoresSafeArea())
            .navigationTitle(item.title ?? "图解")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button {
                        withAnimation(reduceMotion ? .none : .easeOut(duration: 0.18)) {
                            scale = max(1.0, scale - 0.4)
                        }
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                    .disabled(scale <= 1.01)
                    .accessibilityLabel("缩小图解")

                    Spacer()

                    Button("复原") {
                        withAnimation(reduceMotion ? .none : .easeOut(duration: 0.18)) {
                            scale = 1.0
                        }
                    }
                    .font(.caption.weight(.medium))
                    .disabled(scale <= 1.01)

                    Spacer()

                    Button {
                        withAnimation(reduceMotion ? .none : .easeOut(duration: 0.18)) {
                            scale = min(2.6, scale + 0.4)
                        }
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                    }
                    .disabled(scale >= 2.59)
                    .accessibilityLabel("放大图解")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

private struct QaMarkdownView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    let markdown: String
    var isStreaming = false
    var birthTimes: [TimeInterval] = []
    var frameNow: TimeInterval = 0
    let svgZoomNamespace: Namespace.ID
    let reduceMotion: Bool
    var onTapSvg: ((String, String?, String, CGFloat) -> Void)? = nil

    private enum CalloutKind {
        case summary
        case trap
        case normal
    }

    private enum Block {
        case heading(level: Int, text: String)
        case paragraph(String)
        case bullet(String)
        case ordered(number: String, text: String)
        case callout(kind: CalloutKind, text: String)
        case svg(title: String?, sanitizedSvg: String, aspectRatio: CGFloat)
        case svgPlaceholder
        case formula(String)
        case diagram(title: String, content: String)
        case code(language: String?, content: String)
        case table(headers: [String], rows: [[String]])
        case rule
    }

    var body: some View {
        let blocks = parseBlocks()
        let blockOffsets = Self.computeBlockOffsets(for: blocks)
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { idx, block in
                blockView(block, blockOffset: blockOffsets[idx])
            }
        }
        .textSelection(.enabled)
    }

    private static func computeBlockOffsets(for blocks: [Block]) -> [Int] {
        var offsets: [Int] = []
        offsets.reserveCapacity(blocks.count)
        var running = 0
        for block in blocks {
            offsets.append(running)
            switch block {
            case let .heading(_, text), let .paragraph(text), let .bullet(text),
                 let .ordered(_, text), let .callout(_, text), let .formula(text),
                 let .diagram(_, text), let .code(_, text):
                running += QaStreamingMarkdownSanitizer.visibleCharCount(of: text) + 1
            case let .table(headers, rows):
                let headerChars = headers.reduce(0) { $0 + QaStreamingMarkdownSanitizer.visibleCharCount(of: $1) }
                let rowChars = rows.reduce(0) { sum, row in
                    sum + row.reduce(0) { $0 + QaStreamingMarkdownSanitizer.visibleCharCount(of: $1) }
                }
                running += headerChars + rowChars + 1
            case .svg, .svgPlaceholder, .rule:
                break
            }
        }
        return offsets
    }

    @ViewBuilder
    private func blockView(_ block: Block, blockOffset: Int) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)

        switch block {
        case let .heading(level, text):
            inlineText(text)
                .font(level <= 2 ? .headline.weight(.bold) : .subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .modifier(streamingTextModifier(offset: blockOffset))
                .padding(.top, level <= 2 ? 6 : 3)

        case let .paragraph(text):
            inlineText(text)
                .font(.system(size: 15))
                .lineSpacing(5.5)
                .foregroundStyle(.primary)
                .modifier(streamingTextModifier(offset: blockOffset))

        case let .bullet(text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(accent)
                inlineText(text)
                    .font(.system(size: 15))
                    .lineSpacing(5.5)
                    .foregroundStyle(.primary)
                    .modifier(streamingTextModifier(offset: blockOffset))
            }

        case let .ordered(number, text):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(number)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(accent)
                inlineText(text)
                    .font(.system(size: 15))
                    .lineSpacing(5.5)
                    .foregroundStyle(.primary)
                    .modifier(streamingTextModifier(offset: blockOffset))
            }

        case let .callout(kind, text):
            calloutView(kind: kind, text: text, accent: accent, blockOffset: blockOffset)

        case let .svg(title, sanitizedSvg, aspectRatio):
            svgIllustrationCard(title: title, sanitizedSvg: sanitizedSvg, aspectRatio: aspectRatio)

        case .svgPlaceholder:
            svgLoadingPlaceholder(accent: accent)

        case let .formula(expr):
            formulaCard(expr, blockOffset: blockOffset)

        case let .diagram(title, content):
            diagramCard(title: title, content: content, accent: accent, blockOffset: blockOffset)

        case let .code(language, content):
            codeCard(language: language, content: content, blockOffset: blockOffset)

        case let .table(headers, rows):
            tableCard(headers: headers, rows: rows, accent: accent, blockOffset: blockOffset)

        case .rule:
            Divider().opacity(0.32).padding(.vertical, 2)
        }
    }

    private func streamingTextModifier(offset: Int) -> QaStreamingTextModifier {
        QaStreamingTextModifier(
            isStreaming: isStreaming,
            blockStartOffset: offset,
            birthTimes: birthTimes,
            now: frameNow,
            reduceMotion: reduceMotion
        )
    }

    private func svgIllustrationCard(title: String?, sanitizedSvg: String, aspectRatio: CGFloat) -> some View {
        let cardSurface = colorScheme == .dark
            ? MonolithPalette.graphiteCard
            : Color(uiColor: .systemBackground)
        let sourceId = ReviewHtmlWebView.documentId(contentId: "qa-svg", html: sanitizedSvg)

        return Button {
            onTapSvg?(sourceId, title, sanitizedSvg, aspectRatio)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    if let title, !title.isEmpty {
                        Text(title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                }

                QaInlineSvgWebView(rawSvg: sanitizedSvg, colorScheme: colorScheme)
                    .frame(maxWidth: .infinity)
                    .aspectRatio(aspectRatio, contentMode: .fit)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(cardSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.09), lineWidth: 1 / displayScale)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title.map { "放大图解：\($0)" } ?? "放大图解")
        .modifier(SvgCardZoomSource(sourceId: sourceId, namespace: svgZoomNamespace, reduceMotion: reduceMotion))
    }

    private func formulaCard(_ expr: String, blockOffset: Int) -> some View {
        let surface = colorScheme == .dark
            ? MonolithPalette.graphiteCard
            : Color(uiColor: .secondarySystemGroupedBackground)

        return ScrollView(.horizontal, showsIndicators: false) {
            Text(expr)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(.primary)
                .modifier(streamingTextModifier(offset: blockOffset))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), lineWidth: 1 / displayScale)
        )
    }

    private func svgLoadingPlaceholder(accent: Color) -> some View {
        let cardSurface = colorScheme == .dark
            ? MonolithPalette.graphiteCard
            : Color(uiColor: .secondarySystemGroupedBackground)

        return RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(cardSurface)
            .frame(maxWidth: .infinity)
            .frame(height: 120)
            .overlay {
                ProgressView()
                    .controlSize(.small)
                    .tint(accent)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06), lineWidth: 1 / displayScale)
            )
    }

    private func calloutView(kind: CalloutKind, text: String, accent: Color, blockOffset: Int) -> some View {
        let tint: Color = switch kind {
        case .summary: accent
        case .trap: MonolithPalette.warmAmber
        case .normal: .secondary
        }
        let bgOpacity: Double = switch kind {
        case .summary: colorScheme == .dark ? 0.13 : 0.09
        case .trap: colorScheme == .dark ? 0.14 : 0.10
        case .normal: colorScheme == .dark ? 0.08 : 0.05
        }

        return HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(tint)
                .frame(width: 3)

            inlineText(text)
                .font(.subheadline)
                .lineSpacing(5)
                .foregroundStyle(kind == .normal ? .secondary : .primary)
                .modifier(streamingTextModifier(offset: blockOffset))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(bgOpacity))
        )
    }

    private func diagramCard(title: String, content: String, accent: Color, blockOffset: Int) -> some View {
        let innerSurface = colorScheme == .dark
            ? MonolithPalette.graphiteCanvas
            : Color(uiColor: .systemBackground)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(accent)
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                Text(content)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .lineSpacing(4)
                    .foregroundStyle(.primary)
                    .modifier(streamingTextModifier(offset: blockOffset))
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(innerSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(accent.opacity(colorScheme == .dark ? 0.28 : 0.22), lineWidth: 1 / displayScale)
        )
    }

    private func codeCard(language: String?, content: String, blockOffset: Int) -> some View {
        let innerSurface = colorScheme == .dark
            ? MonolithPalette.graphiteCanvas
            : Color(uiColor: .systemBackground)

        return VStack(alignment: .leading, spacing: 6) {
            if let language, !language.isEmpty {
                Text(language.uppercased())
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Text(content)
                    .font(.system(.caption, design: .monospaced))
                    .lineSpacing(3)
                    .foregroundStyle(.primary)
                    .modifier(streamingTextModifier(offset: blockOffset))
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(innerSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08), lineWidth: 1 / displayScale)
        )
    }

    private func tableCard(headers: [String], rows: [[String]], accent: Color, blockOffset: Int) -> some View {
        let innerSurface = colorScheme == .dark
            ? MonolithPalette.graphiteCanvas
            : Color(uiColor: .systemBackground)
        let colCount = max(headers.count, rows.map(\.count).max() ?? 0)

        return ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(0..<colCount, id: \.self) { col in
                        inlineText(col < headers.count ? headers[col] : "")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .modifier(streamingTextModifier(offset: blockOffset))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(minWidth: 72, alignment: .leading)
                    }
                }
                .background(accent.opacity(colorScheme == .dark ? 0.14 : 0.09))

                ForEach(Array(rows.enumerated()), id: \.offset) { rowIdx, row in
                    Divider().opacity(0.28)
                    GridRow {
                        ForEach(0..<colCount, id: \.self) { col in
                            inlineText(col < row.count ? row[col] : "")
                                .font(.caption.monospacedDigit())
                                .lineSpacing(3)
                                .foregroundStyle(col == 0 ? .primary : .secondary)
                                .modifier(streamingTextModifier(offset: blockOffset))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(minWidth: 72, alignment: .leading)
                        }
                    }
                    .background(rowIdx.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(colorScheme == .dark ? 0.03 : 0.02))
                }
            }
            .frame(minWidth: 260, alignment: .leading)
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(innerSurface)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08), lineWidth: 1 / displayScale)
        )
    }

    private func inlineText(_ raw: String) -> Text {
        let stabilized = QaStreamingMarkdownSanitizer.stabilizeInline(raw, isStreaming: isStreaming)
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        if let attr = try? AttributedString(markdown: stabilized, options: options) {
            return Text(attr)
        }
        return Text(stabilized)
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") && trimmed.contains("-") else { return false }
        let allowed = CharacterSet(charactersIn: "|-: ")
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private func parseBlocks() -> [Block] {
        let lines = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        var blocks: [Block] = []
        var inCode = false
        var codeLang: String?
        var codeLines: [String] = []
        var paragraphLines: [String] = []
        var quoteLines: [String] = []

        func flushParagraph() {
            if !paragraphLines.isEmpty {
                blocks.append(.paragraph(paragraphLines.joined(separator: "\n")))
                paragraphLines.removeAll()
            }
        }

        func flushQuote() {
            guard !quoteLines.isEmpty else { return }
            let joined = quoteLines.joined(separator: "\n")
            let kind: CalloutKind
            if joined.contains("核心结论") || joined.contains("结论") || joined.contains("一句话") {
                kind = .summary
            } else if joined.contains("避坑") || joined.contains("易错") || joined.contains("陷阱") || joined.contains("注意") {
                kind = .trap
            } else {
                kind = .normal
            }
            blocks.append(.callout(kind: kind, text: joined))
            quoteLines.removeAll()
        }

        func emitCodeBlock(closed: Bool) {
            let content = codeLines.joined(separator: "\n")
            let lang = codeLang?.lowercased()
            let looksLikeSvg = lang == "svg"
                || lang == "xml" && content.localizedCaseInsensitiveContains("<svg")
                || (lang == nil && content.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("<svg"))

            if looksLikeSvg {
                if !closed {
                    if isStreaming {
                        blocks.append(.svgPlaceholder)
                    } else if let prepared = QaInlineSvgWebView.prepare(content) {
                        blocks.append(.svg(
                            title: prepared.title,
                            sanitizedSvg: prepared.sanitizedSvg,
                            aspectRatio: prepared.aspectRatio
                        ))
                    }
                } else if let prepared = QaInlineSvgWebView.prepare(content) {
                    blocks.append(.svg(
                        title: prepared.title,
                        sanitizedSvg: prepared.sanitizedSvg,
                        aspectRatio: prepared.aspectRatio
                    ))
                } else {
                    blocks.append(.code(language: codeLang, content: content))
                }
            } else if lang == "math" || lang == "formula" {
                blocks.append(.formula(content))
            } else if lang == "diagram" || lang == "flow" || lang == "ascii" || lang == "tree" {
                blocks.append(.diagram(title: "结构图解", content: content))
            } else {
                blocks.append(.code(language: codeLang, content: content))
            }
            codeLines.removeAll()
            codeLang = nil
        }

        var idx = 0
        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                flushParagraph()
                flushQuote()
                if inCode {
                    emitCodeBlock(closed: true)
                    inCode = false
                } else {
                    inCode = true
                    let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    codeLang = lang.isEmpty ? nil : lang
                }
                idx += 1
                continue
            }
            if inCode {
                codeLines.append(line)
                idx += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                let stripped = trimmed.hasPrefix("> ") ? String(trimmed.dropFirst(2)) : String(trimmed.dropFirst(1))
                quoteLines.append(stripped)
                idx += 1
                continue
            } else if !quoteLines.isEmpty {
                flushQuote()
            }

            // Detect Markdown table: header row + separator row
            if trimmed.contains("|"),
               idx + 1 < lines.count,
               Self.isTableSeparator(lines[idx + 1]) {
                flushParagraph()
                let headers = Self.splitTableRow(trimmed)
                var rows: [[String]] = []
                idx += 2
                while idx < lines.count {
                    let rowLine = lines[idx].trimmingCharacters(in: .whitespaces)
                    guard !rowLine.isEmpty, rowLine.contains("|") else { break }
                    rows.append(Self.splitTableRow(rowLine))
                    idx += 1
                }
                blocks.append(.table(headers: headers, rows: rows))
                continue
            }

            // While streaming, hold back a trailing partial table header line until its separator row arrives.
            if isStreaming,
               trimmed.hasPrefix("|"),
               idx == lines.count - 1 {
                flushParagraph()
                idx += 1
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                idx += 1
                continue
            }
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraph()
                blocks.append(.rule)
                idx += 1
                continue
            }
            if let range = trimmed.range(of: #"^#{1,4}\s+"#, options: .regularExpression) {
                flushParagraph()
                let hashes = trimmed[..<range.upperBound].filter { $0 == "#" }.count
                let content = String(trimmed[range.upperBound...])
                blocks.append(.heading(level: hashes, text: content))
                idx += 1
                continue
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                flushParagraph()
                blocks.append(.bullet(String(trimmed.dropFirst(2))))
                idx += 1
                continue
            }
            if let range = trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                flushParagraph()
                let prefix = String(trimmed[..<range.upperBound]).trimmingCharacters(in: .whitespaces)
                let content = String(trimmed[range.upperBound...])
                blocks.append(.ordered(number: prefix, text: content))
                idx += 1
                continue
            }
            paragraphLines.append(line)
            idx += 1
        }
        if inCode {
            let hasCompleteFirstLine = codeLines.count >= 2 || (codeLines.count == 1 && markdown.hasSuffix("\n"))
            if !isStreaming && !codeLines.isEmpty {
                emitCodeBlock(closed: false)
            } else if isStreaming && (codeLang?.lowercased() == "svg" || hasCompleteFirstLine) {
                emitCodeBlock(closed: false)
            }
        }
        flushQuote()
        flushParagraph()
        return blocks
    }
}

private struct SvgCardZoomSource: ViewModifier {
    let sourceId: String
    let namespace: Namespace.ID
    let reduceMotion: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), !reduceMotion {
            content.matchedTransitionSource(id: sourceId, in: namespace) { config in
                config.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        } else {
            content
        }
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
