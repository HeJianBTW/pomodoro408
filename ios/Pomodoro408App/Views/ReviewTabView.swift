import Pomodoro408Core
import SwiftData
import SwiftUI
import UIKit

private enum ReviewSegment: String, CaseIterable, Identifiable {
    case pending
    case reviewed

    var id: String { rawValue }
}

private struct ReviewUndoEntry {
    let sessionId: String
    let wasReviewed: Bool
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
    @State private var undoStack: [ReviewUndoEntry] = []
    @State private var inspectingSession: LocalStudySession?
    @State private var isImmersiveReading = false
    @State private var cardContentHeights: [String: CGFloat] = [:]

    private var reviewSessions: [LocalStudySession] {
        allSessions.filter { $0.hasReviewCard }
    }

    private var pendingSessions: [LocalStudySession] {
        let pending = reviewSessions.filter { $0.reviewStatus != .REVIEWED }
        if deferredOrderIds.isEmpty {
            return pending
        }
        let deferredSet = Set(deferredOrderIds)
        let front = pending.filter { !deferredSet.contains($0.id) }
        let byId = Dictionary(uniqueKeysWithValues: pending.map { ($0.id, $0) })
        let tail = deferredOrderIds.compactMap { byId[$0] }
        return front + tail
    }

    private var reviewedSessions: [LocalStudySession] {
        reviewSessions.filter { $0.reviewStatus == .REVIEWED }
    }

    var body: some View {
        ZStack {
            MonolithCanvasBackground()

            VStack(spacing: isImmersiveReading ? 0 : 6) {
                if !isImmersiveReading {
                    compactHeaderBar
                        .padding(.horizontal, 12)
                        .padding(.top, 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if segment == .pending {
                    pendingDeckArea
                        .padding(.horizontal, 4)
                        .ignoresSafeArea(.container, edges: .bottom)
                } else {
                    reviewedListArea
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
            ReviewedReaderSheet(session: session)
        }
    }

    private var compactHeaderBar: some View {
        ZStack {
            segmentControl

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

    private var segmentControl: some View {
        HStack(spacing: 2) {
            segmentButton(.pending, title: "待复习 \(pendingSessions.count)")
            segmentButton(.reviewed, title: "已复习 \(reviewedSessions.count)")
        }
        .padding(3)
        .background(
            Capsule()
                .fill(colorScheme == .dark ? MonolithPalette.graphiteCard : Color(uiColor: .secondarySystemGroupedBackground))
        )
        .overlay(
            Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1 / displayScale)
        )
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

    private var progressBar: some View {
        let total = reviewSessions.count
        let done = reviewedSessions.count
        let ratio = total > 0 ? Double(done) / Double(total) : 0
        return HStack(spacing: 10) {
            Text("\(done) / \(total)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(Color(red: 110.0 / 255.0, green: 196.0 / 255.0, blue: 156.0 / 255.0))
                        .frame(width: max(0, geo.size.width * ratio))
                }
            }
            .frame(height: 4)
        }
        .padding(.horizontal, 2)
    }

    @ViewBuilder
    private var pendingDeckArea: some View {
        if reviewSessions.isEmpty {
            emptyStateCard(
                icon: "sparkles.rectangle.stack",
                title: "还没有图文复习卡片",
                subtitle: "当 Muse 为你的学习记录生成图文复习页并同步后，卡片会自动出现在这里。"
            )
        } else if pendingSessions.isEmpty {
            emptyStateCard(
                icon: "checkmark.circle.fill",
                title: "今日复习已清零",
                subtitle: "全部 \(reviewSessions.count) 张 408 卡片已完成复习。",
                actionTitle: "全部重刷一遍"
            ) {
                for session in reviewedSessions {
                    coordinator.resetSessionReview(session, decrementCount: false)
                }
                deferredOrderIds.removeAll()
                undoStack.removeAll()
            }
        } else {
            ZStack {
                let visible = Array(pendingSessions.prefix(3).enumerated()).reversed()
                ForEach(Array(visible), id: \.element.id) { index, session in
                    let isFront = index == 0
                    reviewCard(for: session, stackIndex: index, isFront: isFront)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func reviewCard(for session: LocalStudySession, stackIndex: Int, isFront: Bool) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        let rightProgress = isFront ? min(max((dragOffsetX - 24) / 70, 0), 1) : 0
        let leftProgress = isFront ? min(max((-dragOffsetX - 24) / 70, 0), 1) : 0
        let cardRadius: CGFloat = 32

        return ZStack(alignment: .top) {
            Group {
                if let html = session.reviewHtml {
                    let heightBinding = Binding<CGFloat>(
                        get: { cardContentHeights[session.id] ?? 760 },
                        set: { cardContentHeights[session.id] = $0 }
                    )
                    ScrollView(.vertical, showsIndicators: false) {
                        ReviewHtmlWebView(html: html, colorScheme: colorScheme, dynamicHeight: heightBinding)
                            .frame(height: heightBinding.wrappedValue)
                            .padding(.bottom, 84)
                    }
                    .modifier(ScrollImmersionObserver(isEnabled: isFront, isImmersive: $isImmersiveReading))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
            .monolithGlassCard(cornerRadius: cardRadius)
            .overlay(
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .strokeBorder(
                        isFront ? accent.opacity(colorScheme == .dark ? 0.24 : 0.2) : Color.clear,
                        lineWidth: 1
                    )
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
        .scaleEffect(isFront ? 1.0 : max(0.92, 1.0 - CGFloat(stackIndex) * 0.04))
        .offset(
            x: isFront ? dragOffsetX : 0,
            y: isFront ? 0 : CGFloat(stackIndex) * 7
        )
        .rotationEffect(.degrees(isFront && !reduceMotion ? Double(dragOffsetX / 24.0) : 0))
        .opacity(isFront ? 1.0 : max(0.32, 1.0 - Double(stackIndex) * 0.34))
        .zIndex(Double(10 - stackIndex))
        .allowsHitTesting(isFront && !isDismissingCard)
        .simultaneousGesture(isFront ? horizontalSwipeGesture(for: session) : nil)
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

    private func horizontalSwipeGesture(for session: LocalStudySession) -> some Gesture {
        DragGesture(minimumDistance: 20, coordinateSpace: .local)
            .onChanged { value in
                guard !isDismissingCard else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                // Only engage horizontal card swipe when clearly horizontal; let vertical scrolling win
                if abs(dx) > abs(dy) * 1.25 || abs(dragOffsetX) > 12 {
                    dragOffsetX = dx
                }
            }
            .onEnded { value in
                guard !isDismissingCard else { return }
                let predicted = value.predictedEndTranslation.width
                if dragOffsetX > 95 || (dragOffsetX > 45 && predicted > 180) {
                    commitSwipe(session: session, isReviewed: true)
                } else if dragOffsetX < -95 || (dragOffsetX < -45 && predicted < -180) {
                    commitSwipe(session: session, isReviewed: false)
                } else {
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.8)) {
                        dragOffsetX = 0
                    }
                }
            }
    }

    private func commitSwipe(session: LocalStudySession, isReviewed: Bool) {
        isDismissingCard = true
        let feedback = UINotificationFeedbackGenerator()
        feedback.notificationOccurred(isReviewed ? .success : .warning)

        let targetX: CGFloat = isReviewed ? 440 : -440
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .easeOut(duration: 0.22)) {
            dragOffsetX = targetX
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            if isReviewed {
                deferredOrderIds.removeAll { $0 == session.id }
                coordinator.markSessionReviewed(session)
                undoStack.append(ReviewUndoEntry(sessionId: session.id, wasReviewed: true))
            } else {
                deferredOrderIds.removeAll { $0 == session.id }
                deferredOrderIds.append(session.id)
                undoStack.append(ReviewUndoEntry(sessionId: session.id, wasReviewed: false))
            }
            dragOffsetX = 0
            isImmersiveReading = false
            isDismissingCard = false
        }
    }

    private func performUndo() {
        guard let last = undoStack.popLast() else { return }
        if last.wasReviewed {
            if let target = allSessions.first(where: { $0.id == last.sessionId }) {
                coordinator.resetSessionReview(target, decrementCount: true)
            }
        }
        deferredOrderIds.removeAll { $0 == last.sessionId }
    }

    private var reviewedListArea: some View {
        ScrollView {
            if reviewedSessions.isEmpty {
                emptyStateCard(
                    icon: "tray",
                    title: "还没有已复习的卡片",
                    subtitle: "在「待复习」里看完后向右滑，卡片会归档到这里。"
                )
                .padding(.top, 40)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(reviewedSessions, id: \.id) { session in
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
                    coordinator.resetSessionReview(session, decrementCount: false)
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

private struct ReviewedReaderSheet: View {
    let session: LocalStudySession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var showRaw = false
    @State private var contentHeight: CGFloat = 760

    var body: some View {
        NavigationStack {
            ZStack {
                MonolithCanvasBackground()
                if showRaw {
                    ScrollView {
                        Text(session.note ?? "")
                            .font(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                    }
                } else if let html = session.reviewHtml {
                    ScrollView(.vertical, showsIndicators: false) {
                        ReviewHtmlWebView(html: html, colorScheme: colorScheme, dynamicHeight: $contentHeight)
                            .frame(height: contentHeight)
                            .padding(.bottom, 32)
                    }
                }
            }
            .navigationTitle(session.reviewDisplayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                if let note = session.note, !note.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(showRaw ? "图文" : "原文") {
                            showRaw.toggle()
                        }
                    }
                }
            }
        }
    }
}

private struct ScrollImmersionObserver: ViewModifier {
    let isEnabled: Bool
    @Binding var isImmersive: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y
            } action: { oldY, newY in
                guard isEnabled else { return }
                if newY <= 16 {
                    if isImmersive { isImmersive = false }
                } else if newY - oldY > 6, newY > 32, !isImmersive {
                    isImmersive = true
                } else if newY - oldY < -10, isImmersive {
                    isImmersive = false
                }
            }
        } else {
            content
        }
    }
}
