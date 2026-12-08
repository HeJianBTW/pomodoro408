import Pomodoro408Core
import SwiftData
import SwiftUI

private struct InspectingCardPayload: Identifiable {
    let sourceId: String
    let card: LocalReviewCard
    var id: String { "\(sourceId)::\(card.id)" }
}

private enum KnowledgeMapLayoutMode: String {
    case outline
    case mindMap
}

struct KnowledgeMapView: View {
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

    @Query(
        sort: \LocalReviewCard.updatedAt,
        order: .reverse
    )
    private var allReviewCards: [LocalReviewCard]

    @SceneStorage("knowledgeMap.selectedSubject") private var selectedSubjectRaw: String = Subject408.CN.rawValue
    @SceneStorage("knowledgeMap.layoutMode") private var layoutModeRaw: String = KnowledgeMapLayoutMode.outline.rawValue
    @State private var expandedChapters: Set<String> = ["CN.01", "OS.01", "DS.01", "CO.01"]
    @State private var showLitOnly = false
    @State private var inspectingPayload: InspectingCardPayload?
    @State private var pendingFocusNode: KnowledgeNode?

    private var selectedSubject: Subject408 {
        Subject408(rawValue: selectedSubjectRaw) ?? .CN
    }

    private var layoutMode: KnowledgeMapLayoutMode {
        KnowledgeMapLayoutMode(rawValue: layoutModeRaw) ?? .outline
    }

    // Mind-map accordion & camera state
    @State private var mindExpandedChapterId: String? = "CN.01"
    @State private var mindExpandedTopicKey: String? = "CN.01::计算机网络概述"
    @State private var mindExpandedSubGroupKey: String? = "CN.01::计算机网络概述::数据交换技术"
    @State private var mindPan: CGSize = .zero
    @State private var mindZoom: CGFloat = 0.86
    @State private var mindViewportSize: CGSize = .zero
    @State private var mindDidInitialFocus = false

    @Namespace private var subjectUnderline
    @Namespace private var cardTransition

    @State private var cachedProgressBySubject: [Subject408: [String: KnowledgeNodeProgress]] = [:]
    @State private var cachedCardsById: [String: LocalReviewCard] = [:]

    private var currentCatalog: KnowledgeSubjectCatalog {
        KnowledgeMap408.catalog(for: selectedSubject)
    }

    private var currentProgress: [String: KnowledgeNodeProgress] {
        cachedProgressBySubject[selectedSubject] ?? [:]
    }

    private var sessionsFingerprint: Int {
        var hasher = Hasher()
        hasher.combine(allSessions.count)
        hasher.combine(allReviewCards.count)
        for s in allSessions {
            hasher.combine(s.localRevision)
            hasher.combine(s.subjectRaw)
            hasher.combine(s.syncStateRaw)
            hasher.combine(s.id)
            hasher.combine(s.syncSeq)
            hasher.combine(s.updatedAt)
            hasher.combine(s.reviewStatusRaw)
            hasher.combine(s.reviewCount)
            hasher.combine(s.topicTag)
        }
        for card in allReviewCards {
            hasher.combine(card.localRevision)
            hasher.combine(card.syncStateRaw)
            hasher.combine(card.id)
            hasher.combine(card.syncSeq)
            hasher.combine(card.updatedAt)
            hasher.combine(card.reviewStatusRaw)
            hasher.combine(card.reviewCount)
            hasher.combine(card.title)
            hasher.combine(card.topicTag)
            hasher.combine(card.subjectRaw)
            hasher.combine(card.deletedAt)
        }
        return hasher.finalize()
    }

    private func rebuildProgressCache() async {
        var dtos: [StudySessionDTO] = []
        dtos.reserveCapacity(allSessions.count)
        for session in allSessions {
            dtos.append(session.toDTO())
        }
        let cardDtos = allReviewCards.map { $0.toDTO() }
        let sessionDtos = dtos
        let computation = Task.detached(priority: .userInitiated) {
            var map: [Subject408: [String: KnowledgeNodeProgress]] = [:]
            for cat in KnowledgeMap408.catalogs {
                guard !Task.isCancelled else { return map }
                map[cat.subject] = KnowledgeMap408.resolveProgress(
                    for: cat.subject,
                    sessions: sessionDtos,
                    reviewCards: cardDtos
                )
            }
            return map
        }
        let map = await withTaskCancellationHandler {
            await computation.value
        } onCancel: {
            computation.cancel()
        }
        guard !Task.isCancelled else { return }
        cachedCardsById = Dictionary(
            uniqueKeysWithValues: allReviewCards.filter { $0.deletedAt == nil }.map { ($0.id, $0) }
        )
        cachedProgressBySubject = map
    }

    private func bestReviewCard(for prog: KnowledgeNodeProgress) -> LocalReviewCard? {
        for cardId in prog.linkedCardIds {
            if let card = cachedCardsById[cardId] {
                return card
            }
        }
        return nil
    }

    private func mapAnimation(_ spring: Animation) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : spring
    }

    var body: some View {
        VStack(spacing: 0) {
            subjectTabBar

            if layoutMode == .outline {
                outlineScrollView
            } else {
                notebookMindMapCanvas
            }
        }
        .task(id: sessionsFingerprint) { await rebuildProgressCache() }
        .sheet(item: $inspectingPayload) { payload in
            if #available(iOS 18.0, *), !reduceMotion {
                ReviewReaderSheet(card: payload.card)
                    .navigationTransition(.zoom(sourceID: payload.sourceId, in: cardTransition))
            } else {
                ReviewReaderSheet(card: payload.card)
            }
        }
        .confirmationDialog(
            pendingFocusNode?.title ?? "",
            isPresented: Binding(
                get: { pendingFocusNode != nil },
                set: { if !$0 { pendingFocusNode = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let node = pendingFocusNode {
                Button("开始专注这个考点") {
                    coordinator.selectTask("\(selectedSubject.shortNameZh) · \(node.title)")
                    coordinator.selectedTab = .timer
                    pendingFocusNode = nil
                }
            }
            Button("取消", role: .cancel) {
                pendingFocusNode = nil
            }
        } message: {
            Text("该考点还没有关联的复习卡，可以直接发起一次专注。")
        }
    }

    // MARK: - Borderless Native Subject Tab Bar + Minimal Mode Switch

    private var subjectTabBar: some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(KnowledgeMap408.catalogs) { cat in
                    let isSelected = selectedSubject == cat.subject
                    Button {
                        withAnimation(mapAnimation(.spring(response: 0.28, dampingFraction: 0.86))) {
                            selectedSubjectRaw = cat.subject.rawValue
                            resetMindMapForCurrentSubject()
                        }
                    } label: {
                        VStack(spacing: 8) {
                            Text(cat.subject.shortNameZh)
                                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? .primary : .secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 6)

                            ZStack {
                                Color.clear.frame(height: 2)
                                if isSelected {
                                    Capsule()
                                        .fill(accent)
                                        .frame(width: 24, height: 2)
                                        .matchedGeometryEffect(id: "subject-underline", in: subjectUnderline)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }

                Button {
                    withAnimation(mapAnimation(.spring(response: 0.28, dampingFraction: 0.86))) {
                        let next: KnowledgeMapLayoutMode = (layoutMode == .outline) ? .mindMap : .outline
                        layoutModeRaw = next.rawValue
                        if next == .mindMap {
                            mindDidInitialFocus = false
                        }
                    }
                } label: {
                    Image(systemName: layoutMode == .outline ? "point.3.connected.trianglepath.dotted" : "list.bullet.indent")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(layoutMode == .mindMap ? accent : .secondary)
                        .frame(width: 38, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(layoutMode == .outline ? "切换到思维导图" : "切换到大纲视图")
            }
            hairline
        }
    }

    // MARK: - Mode 1: Native Vertical Outline (Default)

    private var outlineScrollView: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                summaryHeader
                    .padding(.top, 16)
                    .padding(.bottom, 12)

                let chapters = visibleChapters
                if chapters.isEmpty {
                    emptyLitState
                        .padding(.top, 56)
                } else {
                    ForEach(Array(chapters.enumerated()), id: \.element.id) { index, chapter in
                        if index > 0 {
                            hairline
                        }
                        chapterSection(chapter)
                    }
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 28)
        }
    }

    private var summaryHeader: some View {
        let total = currentCatalog.allNodes.count
        let reviewed = currentProgress.values.filter { $0.state == .reviewed }.count
        let learned = currentProgress.values.filter { $0.state == .learned }.count
        let accent = MonolithPalette.accent(for: colorScheme)

        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(subjectFullTitle(selectedSubject))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)

                HStack(spacing: 8) {
                    Text("\(currentCatalog.chapters.count) 章")
                    Text("·")
                    Text("已复习 \(reviewed)")
                        .foregroundStyle(reviewed > 0 ? mintGreen : .secondary)
                    if learned > 0 {
                        Text("·")
                        Text("待复习 \(learned)")
                            .foregroundStyle(accent)
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(reviewed)")
                        .font(.title3.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                    Text("/\(total)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                Button {
                    withAnimation(mapAnimation(.spring(response: 0.28, dampingFraction: 0.86))) {
                        showLitOnly.toggle()
                        if showLitOnly {
                            for ch in currentCatalog.chapters {
                                expandedChapters.insert(ch.id)
                            }
                        }
                    }
                } label: {
                    Text(showLitOnly ? "显示全部" : "仅看已点亮")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(showLitOnly ? accent : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var visibleChapters: [KnowledgeChapter] {
        guard showLitOnly else { return currentCatalog.chapters }
        return currentCatalog.chapters.filter { chapter in
            chapter.nodes.contains { (currentProgress[$0.id]?.state ?? .unlearned) != .unlearned }
        }
    }

    private func chapterSection(_ chapter: KnowledgeChapter) -> some View {
        let isExpanded = expandedChapters.contains(chapter.id)
        let doneCount = chapter.nodes.filter { currentProgress[$0.id]?.state == .reviewed }.count
        let learnedCount = chapter.nodes.filter { currentProgress[$0.id]?.state == .learned }.count
        let isAllDone = doneCount == chapter.nodes.count && doneCount > 0
        let hasProgress = doneCount > 0 || learnedCount > 0

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(mapAnimation(.spring(response: 0.30, dampingFraction: 0.94))) {
                    if isExpanded {
                        expandedChapters.remove(chapter.id)
                    } else {
                        expandedChapters.insert(chapter.id)
                    }
                }
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    Text(chapter.indexLabel)
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .frame(width: 20, alignment: .leading)

                    Text(chapter.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    Text("\(doneCount)/\(chapter.nodes.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(
                            isAllDone
                                ? AnyShapeStyle(mintGreen)
                                : (doneCount > 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                        )

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            let groups = groupedNodes(for: chapter, applyLitFilter: showLitOnly)
            HStack(alignment: .top, spacing: 0) {
                Rectangle()
                    .fill(hasProgress ? mintGreen.opacity(colorScheme == .dark ? 0.30 : 0.36) : Color.primary.opacity(0.08))
                    .frame(width: max(1, 1 / displayScale))
                    .padding(.leading, 9)
                    .padding(.trailing, 18)
                    .padding(.bottom, 10)

                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(groups.enumerated()), id: \.offset) { gIdx, group in
                        if let groupTitle = group.title {
                            Text(groupTitle)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.tertiary)
                                .padding(.top, gIdx == 0 ? 2 : 12)
                                .padding(.bottom, 4)
                        }

                        ForEach(Array(group.entries.enumerated()), id: \.offset) { _, entry in
                            switch entry {
                            case let .leaf(node):
                                nodeRow(node)
                            case let .subGroup(subTitle, subNodes):
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(subTitle)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.top, 8)
                                        .padding(.bottom, 2)

                                    HStack(alignment: .top, spacing: 0) {
                                        Rectangle()
                                            .fill(Color.primary.opacity(0.07))
                                            .frame(width: max(1, 1 / displayScale))
                                            .padding(.leading, 6)
                                            .padding(.trailing, 12)
                                            .padding(.vertical, 4)

                                        VStack(alignment: .leading, spacing: 0) {
                                            ForEach(subNodes) { subNode in
                                                nodeRow(subNode)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 10)
            .opacity(isExpanded ? 1 : 0)
            .frame(height: isExpanded ? nil : 0, alignment: .top)
            .clipped()
            .allowsHitTesting(isExpanded)
            .accessibilityHidden(!isExpanded)
        }
    }

    private func nodeRow(_ node: KnowledgeNode) -> some View {
        let prog = currentProgress[node.id] ?? KnowledgeNodeProgress(state: .unlearned, reviewCount: 0, linkedSessionIds: [])
        let linkedCard = bestReviewCard(for: prog)
        let candidateId = "outline::\(node.id)"
        let transitionId = (linkedCard != nil || inspectingPayload?.sourceId == candidateId) ? candidateId : nil
        let accent = MonolithPalette.accent(for: colorScheme)

        return Button {
            handleLeafTap(node, progress: prog, sourcePrefix: "outline")
        } label: {
            HStack(alignment: .center, spacing: 10) {
                statusGlyph(for: prog.state, accent: accent)
                    .frame(width: 16, height: 16)

                VStack(alignment: .leading, spacing: 2) {
                    Text(node.title)
                        .font(.subheadline)
                        .foregroundStyle(prog.state == .unlearned ? .secondary : .primary)
                        .multilineTextAlignment(.leading)

                    if let subtitle = node.subtitle {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if prog.state == .reviewed && prog.reviewCount > 1 {
                    Text("\(prog.reviewCount)×")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                if linkedCard != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.quaternary)
                }
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(RowCardTransitionSource(sourceId: transitionId, namespace: cardTransition, reduceMotion: reduceMotion, cornerRadius: 12))
    }

    @ViewBuilder
    private func statusGlyph(for state: KnowledgeMasteryState, accent: Color) -> some View {
        switch state {
        case .reviewed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(mintGreen)
        case .learned:
            Image(systemName: "circle.inset.filled")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(accent)
        case .unlearned:
            Image(systemName: "circle")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.22 : 0.20))
        }
    }

    private var emptyLitState: some View {
        VStack(spacing: 8) {
            Text("当前科目还没有点亮的考点")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Button("查看全部考点") {
                withAnimation(mapAnimation(.spring(response: 0.26, dampingFraction: 0.86))) {
                    showLitOnly = false
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(MonolithPalette.accent(for: colorScheme))
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Mode 2: NotebookLM-Style Native Horizontal Bezier Mind Map

    private struct MindEdge: Identifiable {
        let id: String
        let start: CGPoint
        let end: CGPoint
        let state: KnowledgeMasteryState
    }

    private struct MindItem: Identifiable {
        enum Kind {
            case root
            case chapter(KnowledgeChapter, done: Int, total: Int, isExpanded: Bool)
            case topic(chapterId: String, key: String, title: String, count: Int, isExpanded: Bool)
            case subGroup(key: String, title: String, count: Int, isExpanded: Bool)
            case leaf(KnowledgeNode, progress: KnowledgeNodeProgress)
        }
        let id: String
        let kind: Kind
        let x: CGFloat
        let y: CGFloat
        let width: CGFloat
        let state: KnowledgeMasteryState
    }

    private struct MindLayout {
        let items: [MindItem]
        let edges: [MindEdge]
        let contentWidth: CGFloat
        let contentHeight: CGFloat
        let focusPoint: CGPoint
        let focusSpanWidth: CGFloat
        let focusLeadingX: CGFloat
    }

    private func computeMindLayout() -> MindLayout {
        let hasTopics = selectedSubject == .CN
        let colX: [CGFloat] = hasTopics ? [16, 148, 316, 488, 694] : [16, 152, 322, 322, 322]
        let widths: [CGFloat] = hasTopics ? [104, 138, 144, 180, 172] : [104, 138, 188, 188, 188]
        let rowSpacing: CGFloat = 46

        var items: [MindItem] = []
        var edges: [MindEdge] = []
        var chapterAnchors: [(chapter: KnowledgeChapter, y: CGFloat, state: KnowledgeMasteryState, done: Int, isExpanded: Bool)] = []

        var curY: CGFloat = 34
        var focusPoint = CGPoint(x: colX[1], y: 120)
        var focusLeadingX: CGFloat = colX[0]
        var focusSpanWidth: CGFloat = colX[1] + widths[1] + 24

        for chapter in currentCatalog.chapters {
            let done = chapter.nodes.filter { currentProgress[$0.id]?.state == .reviewed }.count
            let learned = chapter.nodes.filter { currentProgress[$0.id]?.state == .learned }.count
            let chState: KnowledgeMasteryState = (done == chapter.nodes.count && done > 0)
                ? .reviewed
                : ((done + learned) > 0 ? .learned : .unlearned)
            let isChExpanded = (mindExpandedChapterId == chapter.id)

            if isChExpanded && hasTopics {
                let groups = groupedNodes(for: chapter, applyLitFilter: false)
                var topicYs: [(y: CGFloat, state: KnowledgeMasteryState)] = []

                for group in groups {
                    let topicTitle = group.title ?? chapter.title
                    let topicKey = "\(chapter.id)::\(topicTitle)"
                    let isTopicExpanded = (mindExpandedTopicKey == topicKey)
                    let topicNodes = group.allNodes
                    let tDone = topicNodes.filter { currentProgress[$0.id]?.state == .reviewed }.count
                    let tLearned = topicNodes.filter { currentProgress[$0.id]?.state == .learned }.count
                    let tState: KnowledgeMasteryState = (tDone == topicNodes.count && tDone > 0)
                        ? .reviewed
                        : ((tDone + tLearned) > 0 ? .learned : .unlearned)

                    let tY: CGFloat
                    if isTopicExpanded {
                        var entryYs: [(y: CGFloat, state: KnowledgeMasteryState)] = []
                        var focusedSubGroup = false

                        for entry in group.entries {
                            switch entry {
                            case let .leaf(node):
                                let ly = curY
                                let prog = currentProgress[node.id] ?? KnowledgeNodeProgress(state: .unlearned, reviewCount: 0, linkedSessionIds: [])
                                items.append(MindItem(
                                    id: "leaf-\(node.id)",
                                    kind: .leaf(node, progress: prog),
                                    x: colX[3], y: ly, width: widths[3],
                                    state: prog.state
                                ))
                                entryYs.append((ly, prog.state))
                                curY += rowSpacing

                            case let .subGroup(subTitle, subNodes):
                                let sgKey = "\(topicKey)::\(subTitle)"
                                let isSGExpanded = (mindExpandedSubGroupKey == sgKey)
                                let sgDone = subNodes.filter { currentProgress[$0.id]?.state == .reviewed }.count
                                let sgLearned = subNodes.filter { currentProgress[$0.id]?.state == .learned }.count
                                let sgState: KnowledgeMasteryState = (sgDone == subNodes.count && sgDone > 0)
                                    ? .reviewed
                                    : ((sgDone + sgLearned) > 0 ? .learned : .unlearned)

                                let sgY: CGFloat
                                if isSGExpanded {
                                    var subYs: [CGFloat] = []
                                    for subNode in subNodes {
                                        let sly = curY
                                        subYs.append(sly)
                                        let prog = currentProgress[subNode.id] ?? KnowledgeNodeProgress(state: .unlearned, reviewCount: 0, linkedSessionIds: [])
                                        items.append(MindItem(
                                            id: "leaf-\(subNode.id)",
                                            kind: .leaf(subNode, progress: prog),
                                            x: colX[4], y: sly, width: widths[4],
                                            state: prog.state
                                        ))
                                        curY += rowSpacing
                                    }
                                    sgY = ((subYs.first ?? curY) + (subYs.last ?? curY)) / 2
                                    for (sIdx, subNode) in subNodes.enumerated() {
                                        let st = currentProgress[subNode.id]?.state ?? .unlearned
                                        edges.append(MindEdge(
                                            id: "e-\(sgKey)-\(subNode.id)",
                                            start: CGPoint(x: colX[3] + widths[3], y: sgY),
                                            end: CGPoint(x: colX[4], y: subYs[sIdx]),
                                            state: st
                                        ))
                                    }
                                    focusPoint = CGPoint(x: colX[3], y: sgY)
                                    focusLeadingX = colX[2]
                                    focusSpanWidth = (colX[4] + widths[4]) - colX[2] + 24
                                    focusedSubGroup = true
                                } else {
                                    sgY = curY
                                    curY += rowSpacing
                                }

                                items.append(MindItem(
                                    id: "sg-\(sgKey)",
                                    kind: .subGroup(key: sgKey, title: subTitle, count: subNodes.count, isExpanded: isSGExpanded),
                                    x: colX[3], y: sgY, width: widths[3],
                                    state: sgState
                                ))
                                entryYs.append((sgY, sgState))
                            }
                        }

                        tY = ((entryYs.first?.y ?? curY) + (entryYs.last?.y ?? curY)) / 2
                        for (idx, ey) in entryYs.enumerated() {
                            edges.append(MindEdge(
                                id: "e-\(topicKey)-e\(idx)",
                                start: CGPoint(x: colX[2] + widths[2], y: tY),
                                end: CGPoint(x: colX[3], y: ey.y),
                                state: ey.state
                            ))
                        }
                        if !focusedSubGroup {
                            focusPoint = CGPoint(x: colX[2], y: tY)
                            focusLeadingX = colX[1]
                            focusSpanWidth = (colX[3] + widths[3]) - colX[1] + 24
                        }
                    } else {
                        tY = curY
                        curY += rowSpacing
                    }

                    items.append(MindItem(
                        id: "topic-\(topicKey)",
                        kind: .topic(chapterId: chapter.id, key: topicKey, title: topicTitle, count: group.entries.count, isExpanded: isTopicExpanded),
                        x: colX[2], y: tY, width: widths[2],
                        state: tState
                    ))
                    topicYs.append((tY, tState))
                }

                let chY = ((topicYs.first?.y ?? curY) + (topicYs.last?.y ?? curY)) / 2
                chapterAnchors.append((chapter, chY, chState, done, true))
                for (idx, ty) in topicYs.enumerated() {
                    edges.append(MindEdge(
                        id: "e-\(chapter.id)-t\(idx)",
                        start: CGPoint(x: colX[1] + widths[1], y: chY),
                        end: CGPoint(x: colX[2], y: ty.y),
                        state: ty.state
                    ))
                }
                if mindExpandedTopicKey == nil {
                    focusPoint = CGPoint(x: colX[1], y: chY)
                    focusLeadingX = colX[0]
                    focusSpanWidth = (colX[2] + widths[2]) - colX[0] + 24
                }
                curY += 12
            } else if isChExpanded && !hasTopics {
                var leafYs: [CGFloat] = []
                for node in chapter.nodes {
                    let ly = curY
                    leafYs.append(ly)
                    let prog = currentProgress[node.id] ?? KnowledgeNodeProgress(state: .unlearned, reviewCount: 0, linkedSessionIds: [])
                    items.append(MindItem(
                        id: "leaf-\(node.id)",
                        kind: .leaf(node, progress: prog),
                        x: colX[2], y: ly, width: widths[2],
                        state: prog.state
                    ))
                    curY += rowSpacing
                }
                let chY = ((leafYs.first ?? curY) + (leafYs.last ?? curY)) / 2
                chapterAnchors.append((chapter, chY, chState, done, true))
                for (idx, node) in chapter.nodes.enumerated() {
                    let st = currentProgress[node.id]?.state ?? .unlearned
                    edges.append(MindEdge(
                        id: "e-\(chapter.id)-\(node.id)",
                        start: CGPoint(x: colX[1] + widths[1], y: chY),
                        end: CGPoint(x: colX[2], y: leafYs[idx]),
                        state: st
                    ))
                }
                focusPoint = CGPoint(x: colX[1], y: chY)
                focusLeadingX = colX[1] - 16
                focusSpanWidth = (colX[2] + widths[2]) - colX[1] + 34
                curY += 12
            } else {
                let chY = curY
                chapterAnchors.append((chapter, chY, chState, done, false))
                curY += rowSpacing
            }
        }

        let rootY = ((chapterAnchors.first?.y ?? 100) + (chapterAnchors.last?.y ?? 100)) / 2
        let totalDone = currentProgress.values.filter { $0.state == .reviewed }.count
        let rootState: KnowledgeMasteryState = totalDone > 0 ? .reviewed : .learned
        items.append(MindItem(
            id: "root-\(selectedSubject.rawValue)",
            kind: .root,
            x: colX[0], y: rootY, width: widths[0],
            state: rootState
        ))

        for anchor in chapterAnchors {
            edges.append(MindEdge(
                id: "e-root-\(anchor.chapter.id)",
                start: CGPoint(x: colX[0] + widths[0], y: rootY),
                end: CGPoint(x: colX[1], y: anchor.y),
                state: anchor.state
            ))
            items.append(MindItem(
                id: "ch-\(anchor.chapter.id)",
                kind: .chapter(anchor.chapter, done: anchor.done, total: anchor.chapter.nodes.count, isExpanded: anchor.isExpanded),
                x: colX[1], y: anchor.y, width: widths[1],
                state: anchor.state
            ))
        }

        if mindExpandedChapterId == nil {
            focusPoint = CGPoint(x: colX[0], y: rootY)
            focusLeadingX = colX[0] - 12
            focusSpanWidth = (colX[1] + widths[1]) + 24
        }

        return MindLayout(
            items: items,
            edges: edges,
            contentWidth: colX[4] + widths[4] + 40,
            contentHeight: max(curY + 40, 320),
            focusPoint: focusPoint,
            focusSpanWidth: focusSpanWidth,
            focusLeadingX: focusLeadingX
        )
    }

    private var notebookMindMapCanvas: some View {
        let layout = computeMindLayout()

        return ZStack(alignment: .bottomTrailing) {
            GeometryReader { geo in
                MindMapViewportContainer(
                    pan: $mindPan,
                    zoom: $mindZoom,
                    reduceMotion: reduceMotion
                ) {
                    ZStack(alignment: .topLeading) {
                        Canvas { context, _ in
                            for edge in layout.edges {
                                var path = Path()
                                let midX = (edge.start.x + edge.end.x) / 2
                                path.move(to: edge.start)
                                path.addCurve(
                                    to: edge.end,
                                    control1: CGPoint(x: midX, y: edge.start.y),
                                    control2: CGPoint(x: midX, y: edge.end.y)
                                )
                                context.stroke(
                                    path,
                                    with: .color(mindEdgeColor(for: edge.state)),
                                    style: StrokeStyle(
                                        lineWidth: edge.state == .unlearned ? 1.1 : 1.5,
                                        lineCap: .round
                                    )
                                )
                            }
                        }
                        .frame(width: layout.contentWidth, height: layout.contentHeight)
                        .allowsHitTesting(false)

                        ForEach(layout.items) { item in
                            mindNodeView(item, in: geo.size)
                                .position(x: item.x + item.width / 2, y: item.y)
                        }
                    }
                    .frame(width: layout.contentWidth, height: layout.contentHeight, alignment: .topLeading)
                    .animation(reduceMotion ? nil : mapSpring, value: mindExpandedChapterId)
                    .animation(reduceMotion ? nil : mapSpring, value: mindExpandedTopicKey)
                    .animation(reduceMotion ? nil : mapSpring, value: mindExpandedSubGroupKey)
                }
                .onAppear {
                    mindViewportSize = geo.size
                    if !mindDidInitialFocus {
                        mindDidInitialFocus = true
                        focusMindCamera(on: layout, in: geo.size, animated: false)
                    }
                }
                .onChange(of: geo.size) { _, newSize in
                    mindViewportSize = newSize
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            // Minimal floating zoom controls
            HStack(spacing: 2) {
                mindControlButton("minus") {
                    withAnimation(mapAnimation(.spring(response: 0.25, dampingFraction: 0.86))) {
                        mindZoom = max(0.52, mindZoom - 0.14)
                    }
                }
                mindControlButton("plus") {
                    withAnimation(mapAnimation(.spring(response: 0.25, dampingFraction: 0.86))) {
                        mindZoom = min(1.5, mindZoom + 0.14)
                    }
                }
                mindControlButton("scope") {
                    focusMindCamera(on: layout, in: mindViewportSize, animated: true)
                }
            }
            .padding(4)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1 / displayScale))
            .padding(.trailing, 8)
            .padding(.bottom, 12)
        }
    }

    @ViewBuilder
    private func mindNodeView(_ item: MindItem, in viewport: CGSize) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        switch item.kind {
        case .root:
            Button {
                withAnimation(mapAnimation(mapSpring)) {
                    mindExpandedChapterId = nil
                    mindExpandedTopicKey = nil
                    mindExpandedSubGroupKey = nil
                }
                let updated = computeMindLayout()
                focusMindCamera(on: updated, in: viewport, animated: true)
            } label: {
                mindPill(
                    title: selectedSubject.shortNameZh,
                    subtitle: nil,
                    width: item.width,
                    bg: colorScheme == .dark ? Color(red: 0.21, green: 0.22, blue: 0.31) : Color(red: 0.89, green: 0.90, blue: 0.97),
                    fg: .primary,
                    border: accent.opacity(0.35),
                    expandChevron: nil,
                    leadingState: nil
                )
            }
            .buttonStyle(.plain)

        case let .chapter(chapter, done, total, isExpanded):
            Button {
                withAnimation(mapAnimation(mapSpring)) {
                    if isExpanded {
                        mindExpandedChapterId = nil
                        mindExpandedTopicKey = nil
                        mindExpandedSubGroupKey = nil
                    } else {
                        mindExpandedChapterId = chapter.id
                        mindExpandedSubGroupKey = nil
                        if selectedSubject == .CN, let firstTopic = groupedNodes(for: chapter, applyLitFilter: false).first?.title {
                            mindExpandedTopicKey = "\(chapter.id)::\(firstTopic)"
                        } else {
                            mindExpandedTopicKey = nil
                        }
                    }
                }
                let updated = computeMindLayout()
                focusMindCamera(on: updated, in: viewport, animated: true)
            } label: {
                mindPill(
                    title: shortChapterTitle(chapter.title),
                    subtitle: "\(done)/\(total)",
                    width: item.width,
                    bg: colorScheme == .dark ? Color(red: 0.16, green: 0.19, blue: 0.25) : Color(red: 0.91, green: 0.94, blue: 0.98),
                    fg: .primary,
                    border: isExpanded ? accent.opacity(0.55) : Color.primary.opacity(0.08),
                    expandChevron: isExpanded ? "chevron.left" : "chevron.right",
                    leadingState: nil
                )
            }
            .buttonStyle(.plain)

        case let .topic(_, key, title, count, isExpanded):
            Button {
                withAnimation(mapAnimation(mapSpring)) {
                    mindExpandedTopicKey = isExpanded ? nil : key
                    mindExpandedSubGroupKey = nil
                }
                let updated = computeMindLayout()
                focusMindCamera(on: updated, in: viewport, animated: true)
            } label: {
                mindPill(
                    title: title,
                    subtitle: isExpanded ? nil : "\(count)",
                    width: item.width,
                    bg: colorScheme == .dark ? Color(red: 0.14, green: 0.20, blue: 0.21) : Color(red: 0.90, green: 0.95, blue: 0.95),
                    fg: .primary,
                    border: isExpanded ? mintGreen.opacity(0.45) : Color.primary.opacity(0.08),
                    expandChevron: isExpanded ? "chevron.left" : "chevron.right",
                    leadingState: nil
                )
            }
            .buttonStyle(.plain)

        case let .subGroup(key, title, count, isExpanded):
            Button {
                withAnimation(mapAnimation(mapSpring)) {
                    mindExpandedSubGroupKey = isExpanded ? nil : key
                }
                let updated = computeMindLayout()
                focusMindCamera(on: updated, in: viewport, animated: true)
            } label: {
                mindPill(
                    title: title,
                    subtitle: isExpanded ? nil : "\(count)",
                    width: item.width,
                    bg: colorScheme == .dark ? Color(red: 0.14, green: 0.21, blue: 0.19) : Color(red: 0.90, green: 0.96, blue: 0.93),
                    fg: .primary,
                    border: isExpanded ? mintGreen.opacity(0.50) : Color.primary.opacity(0.10),
                    expandChevron: isExpanded ? "chevron.left" : "chevron.right",
                    leadingState: nil
                )
            }
            .buttonStyle(.plain)

        case let .leaf(node, prog):
            let linkedCard = bestReviewCard(for: prog)
            let candidateId = "mindMap::\(node.id)"
            let transitionId = (linkedCard != nil || inspectingPayload?.sourceId == candidateId) ? candidateId : nil
            Button {
                handleLeafTap(node, progress: prog, sourcePrefix: "mindMap")
            } label: {
                mindPill(
                    title: node.title,
                    subtitle: nil,
                    width: item.width,
                    bg: mindLeafFill(for: prog.state, accent: accent),
                    fg: prog.state == .unlearned ? .secondary : .primary,
                    border: mindLeafBorder(for: prog.state, accent: accent),
                    expandChevron: nil,
                    leadingState: prog.state
                )
            }
            .buttonStyle(.plain)
            .modifier(RowCardTransitionSource(sourceId: transitionId, namespace: cardTransition, reduceMotion: reduceMotion, cornerRadius: 10))
        }
    }

    private func mindPill(
        title: String,
        subtitle: String?,
        width: CGFloat,
        bg: Color,
        fg: Color,
        border: Color,
        expandChevron: String?,
        leadingState: KnowledgeMasteryState?
    ) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        return HStack(spacing: 6) {
            if let leadingState {
                statusGlyph(for: leadingState, accent: accent)
                    .scaleEffect(0.85)
            }

            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(fg)
                .lineLimit(1)
                .minimumScaleFactor(0.74)

            Spacer(minLength: 2)

            if let subtitle {
                Text(subtitle)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .fixedSize()
            }

            if let expandChevron {
                Image(systemName: expandChevron)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 15, height: 15)
                    .background(Circle().fill(Color.primary.opacity(0.09)))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(width: width)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(bg))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(border, lineWidth: 1 / displayScale))
    }

    private func mindControlButton(_ systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 30, height: 28)
        }
        .buttonStyle(.plain)
    }

    private func focusMindCamera(on layout: MindLayout, in viewport: CGSize, animated: Bool) {
        let vw = max(viewport.width, 320)
        let vh = max(viewport.height, 420)
        let targetZoom = min(1.0, max(0.58, (vw - 10) / max(layout.focusSpanWidth, 260)))
        let targetX = -(layout.focusLeadingX - 6) * targetZoom
        let scaledH = layout.contentHeight * targetZoom
        let targetY: CGFloat = scaledH < vh - 80
            ? (vh - 60 - scaledH) / 2
            : min(28, vh * 0.42 - layout.focusPoint.y * targetZoom)

        let apply = {
            mindZoom = targetZoom
            mindPan = CGSize(width: targetX, height: targetY)
        }
        if animated {
            withAnimation(mapAnimation(mapSpring)) { apply() }
        } else {
            apply()
        }
    }

    private func resetMindMapForCurrentSubject() {
        let firstChapter = currentCatalog.chapters.first
        mindExpandedChapterId = firstChapter?.id
        mindExpandedSubGroupKey = nil
        if selectedSubject == .CN, let firstChapter,
           let firstTopic = groupedNodes(for: firstChapter, applyLitFilter: false).first?.title {
            mindExpandedTopicKey = "\(firstChapter.id)::\(firstTopic)"
        } else {
            mindExpandedTopicKey = nil
        }
        if layoutMode == .mindMap {
            let layout = computeMindLayout()
            focusMindCamera(on: layout, in: mindViewportSize, animated: true)
        }
    }

    private func mindEdgeColor(for state: KnowledgeMasteryState) -> Color {
        switch state {
        case .reviewed:
            return mintGreen.opacity(colorScheme == .dark ? 0.55 : 0.65)
        case .learned:
            return MonolithPalette.accent(for: colorScheme).opacity(0.55)
        case .unlearned:
            return Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.18)
        }
    }

    private func mindLeafFill(for state: KnowledgeMasteryState, accent: Color) -> Color {
        switch state {
        case .reviewed:
            return colorScheme == .dark ? Color(red: 0.13, green: 0.21, blue: 0.17) : mintGreen.opacity(0.12)
        case .learned:
            return colorScheme == .dark ? Color(red: 0.15, green: 0.19, blue: 0.24) : accent.opacity(0.12)
        case .unlearned:
            return colorScheme == .dark ? MonolithPalette.graphiteCard : Color(uiColor: .secondarySystemGroupedBackground)
        }
    }

    private func mindLeafBorder(for state: KnowledgeMasteryState, accent: Color) -> Color {
        switch state {
        case .reviewed: return mintGreen.opacity(0.38)
        case .learned: return accent.opacity(0.36)
        case .unlearned: return Color.primary.opacity(0.07)
        }
    }

    // MARK: - Shared Actions & Sub-topic Grouping

    private func handleLeafTap(_ node: KnowledgeNode, progress: KnowledgeNodeProgress, sourcePrefix: String) {
        if let linkedCard = bestReviewCard(for: progress) {
            inspectingPayload = InspectingCardPayload(
                sourceId: "\(sourcePrefix)::\(node.id)",
                card: linkedCard
            )
        } else {
            pendingFocusNode = node
        }
    }

    private enum GroupEntry {
        case leaf(KnowledgeNode)
        case subGroup(title: String, nodes: [KnowledgeNode])
    }

    private struct NodeGroup {
        let title: String?
        let entries: [GroupEntry]

        var allNodes: [KnowledgeNode] {
            entries.flatMap { entry -> [KnowledgeNode] in
                switch entry {
                case let .leaf(node): return [node]
                case let .subGroup(_, nodes): return nodes
                }
            }
        }
    }

    private enum TopicSpecEntry {
        case id(String)
        case subGroup(String, [String])
    }

    private func groupedNodes(for chapter: KnowledgeChapter, applyLitFilter: Bool) -> [NodeGroup] {
        let filteredNodes = applyLitFilter
            ? chapter.nodes.filter { (currentProgress[$0.id]?.state ?? .unlearned) != .unlearned }
            : chapter.nodes

        guard selectedSubject == .CN, let specs = Self.cnSubtopics[chapter.id] else {
            return filteredNodes.isEmpty ? [] : [NodeGroup(title: nil, entries: filteredNodes.map { .leaf($0) })]
        }

        let byId = Dictionary(uniqueKeysWithValues: filteredNodes.map { ($0.id, $0) })
        var usedIds = Set<String>()
        var groups: [NodeGroup] = []

        for (title, specEntries) in specs {
            var resolvedEntries: [GroupEntry] = []
            for spec in specEntries {
                switch spec {
                case let .id(nodeId):
                    if let node = byId[nodeId] {
                        resolvedEntries.append(.leaf(node))
                        usedIds.insert(node.id)
                    }
                case let .subGroup(subTitle, ids):
                    let matched = ids.compactMap { byId[$0] }
                    if !matched.isEmpty {
                        resolvedEntries.append(.subGroup(title: subTitle, nodes: matched))
                        usedIds.formUnion(matched.map(\.id))
                    }
                }
            }
            if !resolvedEntries.isEmpty {
                groups.append(NodeGroup(title: title, entries: resolvedEntries))
            }
        }

        let remaining = filteredNodes.filter { !usedIds.contains($0.id) }
        if !remaining.isEmpty {
            groups.append(NodeGroup(title: "其他", entries: remaining.map { .leaf($0) }))
        }
        return groups
    }

    private static let cnSubtopics: [String: [(String, [TopicSpecEntry])]] = [
        "CN.01": [
            ("计算机网络概述", [
                .id("CN.01.01"),
                .id("CN.01.02"),
                .id("CN.01.03"),
                .subGroup("数据交换技术", ["CN.01.04", "CN.01.05", "CN.01.06"]),
                .id("CN.01.07"),
                .subGroup("计算机网络性能指标", ["CN.01.08", "CN.01.09", "CN.01.10", "CN.01.11", "CN.01.12", "CN.01.13"])
            ]),
            ("计算机网络体系结构与参考模型", [
                .id("CN.01.14"),
                .id("CN.01.15"),
                .id("CN.01.16")
            ])
        ],
        "CN.02": [
            ("通信基础", [.id("CN.02.01"), .id("CN.02.02"), .id("CN.02.03")]),
            ("传输介质", [.id("CN.02.04"), .id("CN.02.05")]),
            ("物理层设备", [.id("CN.02.06"), .id("CN.02.07")])
        ],
        "CN.03": [
            ("数据链路层的功能", [.id("CN.03.01"), .id("CN.03.02"), .id("CN.03.03"), .id("CN.03.04")]),
            ("组帧", [.id("CN.03.05"), .id("CN.03.06"), .id("CN.03.07"), .id("CN.03.08")]),
            ("差错控制", [.id("CN.03.09"), .id("CN.03.10")]),
            ("流量控制与可靠传输机制", [.id("CN.03.11"), .id("CN.03.12"), .id("CN.03.13")]),
            ("介质访问控制", [.id("CN.03.14"), .id("CN.03.15"), .id("CN.03.16")]),
            ("局域网", [.id("CN.03.17"), .id("CN.03.18"), .id("CN.03.19"), .id("CN.03.20")]),
            ("广域网", [.id("CN.03.21"), .id("CN.03.22")]),
            ("数据链路层设备", [.id("CN.03.23"), .id("CN.03.24")])
        ],
        "CN.04": [
            ("网络层的功能", [.id("CN.04.01"), .id("CN.04.02"), .id("CN.04.03"), .id("CN.04.04")]),
            ("IPv4", [.id("CN.04.05"), .id("CN.04.06"), .id("CN.04.07"), .id("CN.04.08"), .id("CN.04.09"), .id("CN.04.10")]),
            ("IPv6", [.id("CN.04.11"), .id("CN.04.12"), .id("CN.04.13")]),
            ("路由算法与路由协议", [.id("CN.04.14"), .id("CN.04.15"), .id("CN.04.16"), .id("CN.04.17")]),
            ("IP 多播", [.id("CN.04.18"), .id("CN.04.19")]),
            ("移动 IP", [.id("CN.04.20")]),
            ("网络层设备", [.id("CN.04.21"), .id("CN.04.22")])
        ],
        "CN.05": [
            ("传输层提供的服务", [.id("CN.05.01"), .id("CN.05.02"), .id("CN.05.03")]),
            ("用户数据报协议 (UDP)", [.id("CN.05.04"), .id("CN.05.05")]),
            ("传输控制协议 (TCP)", [.id("CN.05.06"), .id("CN.05.07"), .id("CN.05.08"), .id("CN.05.09"), .id("CN.05.10"), .id("CN.05.11")])
        ],
        "CN.06": [
            ("网络应用模型", [.id("CN.06.01"), .id("CN.06.02")]),
            ("域名系统 (DNS)", [.id("CN.06.03"), .id("CN.06.04"), .id("CN.06.05")]),
            ("文件传输协议 (FTP)", [.id("CN.06.06")]),
            ("电子邮件", [.id("CN.06.07"), .id("CN.06.08")]),
            ("万维网 (WWW)", [.id("CN.06.09"), .id("CN.06.10")])
        ]
    ]

    // MARK: - Helpers

    private var mapSpring: Animation { .spring(response: 0.30, dampingFraction: 0.86) }

    private var hairline: some View {
        Rectangle()
            .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.09))
            .frame(height: 1 / displayScale)
    }

    private var mintGreen: Color {
        colorScheme == .dark
            ? Color(red: 110.0 / 255.0, green: 196.0 / 255.0, blue: 156.0 / 255.0)
            : Color(red: 44.0 / 255.0, green: 138.0 / 255.0, blue: 98.0 / 255.0)
    }

    private func subjectFullTitle(_ subject: Subject408) -> String {
        switch subject {
        case .CN: return "计算机网络"
        case .OS: return "操作系统"
        case .DS: return "数据结构"
        case .CO: return "计算机组成原理"
        case .GENERAL: return "408 综合"
        }
    }

    private func shortChapterTitle(_ title: String) -> String {
        title == "计算机网络体系结构" ? "体系结构" : title
    }
}

private struct NotebookBranchCurve: Shape {
    var start: CGPoint
    var end: CGPoint

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(start.y, end.y) }
        set { start.y = newValue.first; end.y = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        Path { path in
            let midX = (start.x + end.x) / 2
            path.move(to: start)
            path.addCurve(
                to: end,
                control1: CGPoint(x: midX, y: start.y),
                control2: CGPoint(x: midX, y: end.y)
            )
        }
    }
}

private struct MindMapViewportContainer<Content: View>: View {
    @Binding var pan: CGSize
    @Binding var zoom: CGFloat
    let reduceMotion: Bool
    let content: Content

    init(
        pan: Binding<CGSize>,
        zoom: Binding<CGFloat>,
        reduceMotion: Bool,
        @ViewBuilder content: () -> Content
    ) {
        self._pan = pan
        self._zoom = zoom
        self.reduceMotion = reduceMotion
        self.content = content()
    }

    @State private var dragDelta: CGSize = .zero
    @State private var pinchDelta: CGFloat = 1.0

    var body: some View {
        let effectiveScale = min(1.5, max(0.52, zoom * pinchDelta))
        let effectiveOffset = CGSize(
            width: pan.width + dragDelta.width,
            height: pan.height + dragDelta.height
        )

        content
            .scaleEffect(effectiveScale, anchor: .topLeading)
            .offset(effectiveOffset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { value in
                        dragDelta = value.translation
                    }
                    .onEnded { value in
                        let baseX = pan.width + value.translation.width
                        let baseY = pan.height + value.translation.height
                        let extraX = (value.predictedEndTranslation.width - value.translation.width) * 0.32
                        let extraY = (value.predictedEndTranslation.height - value.translation.height) * 0.32
                        let clampedExtraX = min(160, max(-160, extraX))
                        let clampedExtraY = min(160, max(-160, extraY))

                        pan = CGSize(width: baseX, height: baseY)
                        dragDelta = .zero

                        if !reduceMotion && (abs(clampedExtraX) > 4 || abs(clampedExtraY) > 4) {
                            withAnimation(.easeOut(duration: 0.26)) {
                                pan = CGSize(width: baseX + clampedExtraX, height: baseY + clampedExtraY)
                            }
                        }
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        pinchDelta = value.magnification
                    }
                    .onEnded { value in
                        zoom = min(1.5, max(0.52, zoom * value.magnification))
                        pinchDelta = 1.0
                    }
            )
    }
}

private struct RowCardTransitionSource: ViewModifier {
    let sourceId: String?
    let namespace: Namespace.ID
    let reduceMotion: Bool
    var cornerRadius: CGFloat = 12

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), !reduceMotion, let sourceId {
            content.matchedTransitionSource(id: sourceId, in: namespace) { config in
                config.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        } else {
            content
        }
    }
}
