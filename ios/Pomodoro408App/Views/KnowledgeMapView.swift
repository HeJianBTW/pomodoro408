import Pomodoro408Core
import SwiftData
import SwiftUI

enum KnowledgeMapDisplayMode: String, CaseIterable {
    case tree
    case starMap
}

struct KnowledgeMapView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    @Query(
        filter: #Predicate<LocalStudySession> { $0.deletedAt == nil },
        sort: \LocalStudySession.startedAt,
        order: .reverse
    )
    private var allSessions: [LocalStudySession]

    @State private var selectedSubject: Subject408 = .CN
    @State private var displayMode: KnowledgeMapDisplayMode = .tree
    @State private var expandedChapters: Set<String> = ["CN.01", "CN.02", "OS.01", "DS.01", "CO.01"]
    @State private var selectedNode: KnowledgeNode?
    @State private var inspectingSession: LocalStudySession?

    // Tree pan & zoom state
    @State private var panOffset: CGSize = CGSize(width: 12, height: 12)
    @State private var dragDelta: CGSize = .zero
    @State private var zoomScale: CGFloat = 0.88
    @State private var pinchDelta: CGFloat = 1.0
    @State private var cachedProgressBySubject: [Subject408: [String: KnowledgeNodeProgress]] = [:]

    private var currentCatalog: KnowledgeSubjectCatalog {
        KnowledgeMap408.catalog(for: selectedSubject)
    }

    private var currentProgress: [String: KnowledgeNodeProgress] {
        cachedProgressBySubject[selectedSubject] ?? [:]
    }

    private func rebuildProgressCache() {
        let dtos = allSessions.map { $0.toDTO() }
        var map: [Subject408: [String: KnowledgeNodeProgress]] = [:]
        for cat in KnowledgeMap408.catalogs {
            map[cat.subject] = KnowledgeMap408.resolveProgress(for: cat.subject, sessions: dtos)
        }
        cachedProgressBySubject = map
    }

    var body: some View {
        VStack(spacing: 10) {
            subjectStrip

            if displayMode == .tree {
                bezierTreeCanvas
            } else {
                starMapScrollView
            }
        }
        .onAppear { rebuildProgressCache() }
        .onChange(of: allSessions.count) { _, _ in rebuildProgressCache() }
        .sheet(item: $inspectingSession) { session in
            NodeReviewSheet(session: session)
        }
    }

    // MARK: - Top Subject Selector + Tree/Star Mode Switcher

    private var subjectStrip: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(KnowledgeMap408.catalogs) { cat in
                        let prog = cachedProgressBySubject[cat.subject] ?? [:]
                        let done = prog.values.filter { $0.state == .reviewed }.count
                        let total = cat.allNodes.count
                        let isSelected = selectedSubject == cat.subject
                        let accent = MonolithPalette.accent(for: colorScheme)

                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                selectedSubject = cat.subject
                                selectedNode = nil
                                resetCamera()
                            }
                        } label: {
                            Text("\(cat.subject.shortNameZh) \(done)/\(total)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(isSelected ? accent : .secondary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule()
                                        .fill(isSelected ? accent.opacity(colorScheme == .dark ? 0.18 : 0.12) : cardSurface)
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(isSelected ? accent.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1 / displayScale)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Tree vs Star-Map 1-tap switcher
            HStack(spacing: 2) {
                modeIconButton(.tree, systemImage: "point.3.connected.trianglepath.dotted", label: "树图")
                modeIconButton(.starMap, systemImage: "square.grid.2x2", label: "星图")
            }
            .padding(3)
            .background(Capsule().fill(cardSurface))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1 / displayScale))
        }
    }

    private func modeIconButton(_ mode: KnowledgeMapDisplayMode, systemImage: String, label: String) -> some View {
        let isSelected = displayMode == mode
        let accent = MonolithPalette.accent(for: colorScheme)
        return Button {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                displayMode = mode
                selectedNode = nil
            }
        } label: {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? accent : .secondary)
                .frame(width: 28, height: 24)
                .background {
                    if isSelected {
                        Capsule().fill(accent.opacity(colorScheme == .dark ? 0.2 : 0.14))
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - Mode 1: NotebookLM-style Collapsible Bezier Tree

    private struct TreeLayout {
        struct ChapterPoint {
            let chapter: KnowledgeChapter
            let point: CGPoint
            let doneCount: Int
            let state: KnowledgeMasteryState
            let isExpanded: Bool
        }
        struct LeafPoint {
            let chapterId: String
            let node: KnowledgeNode
            let point: CGPoint
            let progress: KnowledgeNodeProgress
        }
        let rootPoint: CGPoint
        let chapters: [ChapterPoint]
        let leaves: [LeafPoint]
    }

    private func computeTreeLayout() -> TreeLayout {
        let colX: [CGFloat] = [10, 126, 268]
        let rowHeight: CGFloat = 44
        var curY: CGFloat = 34
        var chPoints: [TreeLayout.ChapterPoint] = []
        var leafPoints: [TreeLayout.LeafPoint] = []

        for chapter in currentCatalog.chapters {
            let isExpanded = expandedChapters.contains(chapter.id)
            var done = 0
            var learned = 0
            for node in chapter.nodes {
                let st = currentProgress[node.id]?.state ?? .unlearned
                if st == .reviewed { done += 1 }
                else if st == .learned { learned += 1 }
            }
            let chState: KnowledgeMasteryState = (done == chapter.nodes.count && done > 0)
                ? .reviewed
                : ((done + learned) > 0 ? .learned : .unlearned)

            if isExpanded {
                let startY = curY
                for node in chapter.nodes {
                    let prog = currentProgress[node.id] ?? KnowledgeNodeProgress(state: .unlearned, reviewCount: 0, linkedSessionIds: [])
                    leafPoints.append(.init(chapterId: chapter.id, node: node, point: CGPoint(x: colX[2], y: curY), progress: prog))
                    curY += rowHeight
                }
                let endY = curY - rowHeight
                chPoints.append(.init(
                    chapter: chapter,
                    point: CGPoint(x: colX[1], y: (startY + endY) / 2),
                    doneCount: done,
                    state: chState,
                    isExpanded: true
                ))
                curY += 14
            } else {
                chPoints.append(.init(
                    chapter: chapter,
                    point: CGPoint(x: colX[1], y: curY),
                    doneCount: done,
                    state: chState,
                    isExpanded: false
                ))
                curY += rowHeight + 8
            }
        }

        let rootY: CGFloat = chPoints.isEmpty ? 80 : ((chPoints.first!.point.y + chPoints.last!.point.y) / 2)
        return TreeLayout(rootPoint: CGPoint(x: colX[0], y: rootY), chapters: chPoints, leaves: leafPoints)
    }

    private var bezierTreeCanvas: some View {
        let layout = computeTreeLayout()
        let effectiveScale = min(1.4, max(0.55, zoomScale * pinchDelta))
        let effectiveOffset = CGSize(
            width: panOffset.width + dragDelta.width,
            height: panOffset.height + dragDelta.height
        )
        let totalDone = currentProgress.values.filter { $0.state == .reviewed }.count
        let totalNodes = currentCatalog.allNodes.count

        return ZStack(alignment: .bottomTrailing) {
            GeometryReader { _ in
                ZStack(alignment: .topLeading) {
                    // Cubic Bezier connectors
                    Canvas { ctx, _ in
                        for ch in layout.chapters {
                            drawBezier(
                                in: &ctx,
                                from: CGPoint(x: layout.rootPoint.x + 92, y: layout.rootPoint.y),
                                to: CGPoint(x: ch.point.x, y: ch.point.y),
                                state: ch.state
                            )
                        }
                        let chById = Dictionary(uniqueKeysWithValues: layout.chapters.map { ($0.chapter.id, $0) })
                        for leaf in layout.leaves {
                            guard let parent = chById[leaf.chapterId] else { continue }
                            drawBezier(
                                in: &ctx,
                                from: CGPoint(x: parent.point.x + 124, y: parent.point.y),
                                to: CGPoint(x: leaf.point.x, y: leaf.point.y),
                                state: leaf.progress.state
                            )
                        }
                    }
                    .frame(width: 900, height: 1200)
                    .allowsHitTesting(false)

                    // Root node
                    treeNodePill(
                        title: "\(selectedSubject.shortNameZh) \(totalDone)/\(totalNodes)",
                        state: totalDone > 0 ? .reviewed : .learned,
                        isRoot: true,
                        trailingChevron: nil
                    )
                    .position(x: layout.rootPoint.x + 46, y: layout.rootPoint.y)

                    // Chapter nodes
                    ForEach(layout.chapters, id: \.chapter.id) { cp in
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.84)) {
                                if expandedChapters.contains(cp.chapter.id) {
                                    expandedChapters.remove(cp.chapter.id)
                                } else {
                                    expandedChapters.insert(cp.chapter.id)
                                    // Smoothly auto-pan so expanded leaves enter view
                                    panOffset.width = min(panOffset.width, -62)
                                }
                            }
                        } label: {
                            treeNodePill(
                                title: "\(cp.chapter.title) \(cp.doneCount)/\(cp.chapter.nodes.count)",
                                state: cp.state,
                                isRoot: false,
                                trailingChevron: cp.isExpanded ? "chevron.left" : "chevron.right"
                            )
                        }
                        .buttonStyle(.plain)
                        .position(x: cp.point.x + 62, y: cp.point.y)
                    }

                    // Leaf nodes
                    ForEach(layout.leaves, id: \.node.id) { lp in
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                selectedNode = lp.node
                            }
                        } label: {
                            treeNodePill(
                                title: lp.node.title,
                                state: lp.progress.state,
                                isRoot: false,
                                trailingChevron: nil,
                                isHighlighted: selectedNode?.id == lp.node.id
                            )
                        }
                        .buttonStyle(.plain)
                        .position(x: lp.point.x + 76, y: lp.point.y)
                    }
                }
                .scaleEffect(effectiveScale, anchor: .topLeading)
                .offset(effectiveOffset)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                DragGesture()
                    .onChanged { value in
                        dragDelta = value.translation
                    }
                    .onEnded { value in
                        panOffset.width += value.translation.width
                        panOffset.height += value.translation.height
                        dragDelta = .zero
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        pinchDelta = value.magnification
                    }
                    .onEnded { value in
                        zoomScale = min(1.4, max(0.55, zoomScale * value.magnification))
                        pinchDelta = 1.0
                    }
            )

            // Bottom inspector toast when a leaf node is tapped
            if let node = selectedNode {
                nodeInspectorToast(for: node)
                    .padding(.leading, 12)
                    .padding(.trailing, 56)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Floating zoom & center dock (NotebookLM style)
            VStack(spacing: 6) {
                zoomCircleButton("plus") {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        zoomScale = min(1.4, zoomScale + 0.15)
                    }
                }
                zoomCircleButton("minus") {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        zoomScale = max(0.55, zoomScale - 0.15)
                    }
                }
                zoomCircleButton("scope") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        resetCamera()
                    }
                }
            }
            .padding(12)
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .monolithGlassCard(cornerRadius: 28)
    }

    private func drawBezier(in ctx: inout GraphicsContext, from start: CGPoint, to end: CGPoint, state: KnowledgeMasteryState) {
        var path = Path()
        let midX = (start.x + end.x) / 2
        path.move(to: start)
        path.addCurve(
            to: end,
            control1: CGPoint(x: midX, y: start.y),
            control2: CGPoint(x: midX, y: end.y)
        )
        let strokeColor: Color
        let style: StrokeStyle
        switch state {
        case .reviewed:
            strokeColor = mintGreen
            style = StrokeStyle(lineWidth: 2, lineCap: .round)
        case .learned:
            strokeColor = MonolithPalette.accent(for: colorScheme)
            style = StrokeStyle(lineWidth: 1.8, lineCap: .round)
        case .unlearned:
            strokeColor = Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.16)
            style = StrokeStyle(lineWidth: 1.3, lineCap: .round, dash: [4, 4])
        }
        ctx.stroke(path, with: .color(strokeColor), style: style)
    }

    private func treeNodePill(
        title: String,
        state: KnowledgeMasteryState,
        isRoot: Bool,
        trailingChevron: String?,
        isHighlighted: Bool = false
    ) -> some View {
        let colors = colorsForState(state, isRoot: isRoot)
        return HStack(spacing: 6) {
            Text(title)
                .font(.caption.weight(isRoot ? .bold : .semibold))
                .foregroundStyle(colors.fg)
                .lineLimit(1)

            if let trailingChevron {
                Image(systemName: trailingChevron)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(colors.fg.opacity(0.85))
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(colors.bg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(isHighlighted ? Color.primary.opacity(0.55) : colors.border, lineWidth: isHighlighted ? 1.5 : 1)
        )
        .shadow(color: colors.glow, radius: 10, y: 2)
    }

    private func zoomCircleButton(_ systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)
                .frame(width: 34, height: 34)
                .background(Circle().fill(.ultraThinMaterial))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.14), lineWidth: 1 / displayScale))
        }
        .buttonStyle(.plain)
    }

    private func nodeInspectorToast(for node: KnowledgeNode) -> some View {
        let prog = currentProgress[node.id] ?? KnowledgeNodeProgress(state: .unlearned, reviewCount: 0, linkedSessionIds: [])
        let linkedCard = prog.linkedSessionIds
            .compactMap { sid in allSessions.first(where: { $0.id == sid && $0.hasReviewCard }) }
            .first
        let accent = MonolithPalette.accent(for: colorScheme)

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(node.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(statusDescription(prog))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if let linkedCard {
                Button("看复习卡") {
                    inspectingSession = linkedCard
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(accent.opacity(0.16), in: Capsule())
                .buttonStyle(.plain)
            } else {
                Button("去专注") {
                    coordinator.selectTask("\(selectedSubject.shortNameZh) · \(node.title)")
                    coordinator.selectedTab = .timer
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(accent.opacity(0.16), in: Capsule())
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1 / displayScale)
        )
    }

    // MARK: - Mode 2: Chapter Star-Map Wall

    private var starMapScrollView: some View {
        let total = currentCatalog.allNodes.count
        let done = currentProgress.values.filter { $0.state == .reviewed }.count
        let learned = currentProgress.values.filter { $0.state == .learned }.count
        let doneRatio = total > 0 ? Double(done) / Double(total) : 0
        let learnedRatio = total > 0 ? Double(learned) / Double(total) : 0
        let pct = Int(round(doneRatio * 100))

        return ScrollView {
            LazyVStack(spacing: 12) {
                // Overall mastery card
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(selectedSubject.shortNameZh) 点亮进度")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(pct)%")
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(mintGreen)
                        Text("(\(done)/\(total))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    GeometryReader { geo in
                        HStack(spacing: 0) {
                            Rectangle()
                                .fill(mintGreen)
                                .frame(width: max(0, geo.size.width * doneRatio))
                            Rectangle()
                                .fill(MonolithPalette.accent(for: colorScheme))
                                .frame(width: max(0, geo.size.width * learnedRatio))
                            Spacer(minLength: 0)
                        }
                        .background(Color.primary.opacity(0.08))
                        .clipShape(Capsule())
                    }
                    .frame(height: 6)
                }
                .padding(14)
                .monolithGlassCard(cornerRadius: 20)

                // Chapter cards
                ForEach(currentCatalog.chapters) { chapter in
                    chapterStarCard(chapter)
                }
            }
            .padding(.bottom, 18)
        }
        .scrollIndicators(.hidden)
    }

    private func chapterStarCard(_ chapter: KnowledgeChapter) -> some View {
        let done = chapter.nodes.filter { currentProgress[$0.id]?.state == .reviewed }.count
        let isAllDone = done == chapter.nodes.count && done > 0

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(chapter.indexLabel)  \(chapter.title)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("\(done) / \(chapter.nodes.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isAllDone ? mintGreen : .secondary)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(chapter.nodes) { node in
                    let prog = currentProgress[node.id] ?? KnowledgeNodeProgress(state: .unlearned, reviewCount: 0, linkedSessionIds: [])
                    let colors = colorsForState(prog.state, isRoot: false)
                    let symbol = prog.state == .reviewed ? "sparkle" : (prog.state == .learned ? "circle.lefthalf.filled" : "circle")

                    Button {
                        if let sid = prog.linkedSessionIds.first,
                           let card = allSessions.first(where: { $0.id == sid && $0.hasReviewCard }) {
                            inspectingSession = card
                        } else {
                            coordinator.selectTask("\(selectedSubject.shortNameZh) · \(node.title)")
                            coordinator.selectedTab = .timer
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: symbol)
                                .font(.system(size: 10, weight: .semibold))
                            Text(node.title)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(colors.fg)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(colors.bg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(colors.border, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .monolithGlassCard(cornerRadius: 20)
    }

    // MARK: - Helpers

    private var mintGreen: Color {
        colorScheme == .dark
            ? Color(red: 110.0 / 255.0, green: 196.0 / 255.0, blue: 156.0 / 255.0)
            : Color(red: 44.0 / 255.0, green: 138.0 / 255.0, blue: 98.0 / 255.0)
    }

    private var cardSurface: Color {
        colorScheme == .dark ? MonolithPalette.graphiteCard : Color(uiColor: .secondarySystemGroupedBackground)
    }

    private func colorsForState(_ state: KnowledgeMasteryState, isRoot: Bool) -> (bg: Color, border: Color, fg: Color, glow: Color) {
        let accent = MonolithPalette.accent(for: colorScheme)
        if isRoot {
            return (
                bg: colorScheme == .dark ? Color(red: 0.14, green: 0.15, blue: 0.18) : Color(uiColor: .secondarySystemGroupedBackground),
                border: accent.opacity(0.45),
                fg: .primary,
                glow: .clear
            )
        }
        switch state {
        case .reviewed:
            return (
                bg: mintGreen.opacity(colorScheme == .dark ? 0.16 : 0.12),
                border: mintGreen.opacity(0.48),
                fg: mintGreen,
                glow: mintGreen.opacity(colorScheme == .dark ? 0.2 : 0.08)
            )
        case .learned:
            return (
                bg: accent.opacity(colorScheme == .dark ? 0.15 : 0.11),
                border: accent.opacity(0.42),
                fg: accent,
                glow: accent.opacity(colorScheme == .dark ? 0.16 : 0.06)
            )
        case .unlearned:
            return (
                bg: cardSurface,
                border: Color.primary.opacity(0.08),
                fg: .secondary,
                glow: .clear
            )
        }
    }

    private func statusDescription(_ prog: KnowledgeNodeProgress) -> String {
        switch prog.state {
        case .reviewed: return "✓ 已复习 \(max(1, prog.reviewCount)) 次"
        case .learned: return "已学习 · 待复习"
        case .unlearned: return "尚未学习"
        }
    }

    private func resetCamera() {
        panOffset = CGSize(width: 12, height: 12)
        dragDelta = .zero
        zoomScale = 0.88
        pinchDelta = 1.0
    }
}

private struct NodeReviewSheet: View {
    let session: LocalStudySession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationStack {
            ZStack {
                MonolithCanvasBackground()
                if let html = session.reviewHtml {
                    ReviewHtmlWebView(html: html, colorScheme: colorScheme)
                }
            }
            .navigationTitle(session.reviewDisplayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
