import Pomodoro408Core
import SwiftData
import SwiftUI

struct KnowledgeVaultView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Query(
        filter: #Predicate<LocalReviewCard> { $0.deletedAt == nil },
        sort: [SortDescriptor(\LocalReviewCard.createdAt, order: .reverse)]
    )
    private var allCards: [LocalReviewCard]

    @State private var selectedTopic: String?
    @State private var isSearchVisible = false
    @State private var searchText = ""
    @State private var inspectingCard: LocalReviewCard?
    @State private var briefingResult: TopicWeaveResult?
    @State private var showManageMergeSheet = false

    // Per-topic reading memory: remembers the active stage & focused node across topic switches
    @State private var expandedStageIdByTopic: [String: String?] = [:]
    @State private var focusedCardIdByTopic: [String: String] = [:]

    @FocusState private var isSearchFocused: Bool
    @Namespace private var topicPillNamespace
    @Namespace private var timelineNamespace

    private struct TopicGroup: Identifiable {
        let name: String
        let cards: [LocalReviewCard]
        let latestCreatedAt: String
        var id: String { name }
    }

    private var topicGroups: [TopicGroup] {
        let grouped = Dictionary(grouping: allCards) { Self.topicName(for: $0) }
        return grouped.map { name, cards in
            let sorted = cards.sorted { $0.createdAt > $1.createdAt }
            return TopicGroup(
                name: name,
                cards: sorted,
                latestCreatedAt: sorted.first?.createdAt ?? ""
            )
        }
        .sorted { $0.latestCreatedAt > $1.latestCreatedAt }
    }

    private var activeGroup: TopicGroup? {
        if let selectedTopic, let match = topicGroups.first(where: { $0.name == selectedTopic }) {
            return match
        }
        return topicGroups.first
    }

    private var cardsById: [String: LocalReviewCard] {
        Dictionary(uniqueKeysWithValues: allCards.map { ($0.id, $0) })
    }

    private var activeFingerprint: String {
        guard let group = activeGroup else { return "" }
        return group.cards
            .map { "\($0.id):\($0.updatedAt)" }
            .sorted()
            .joined(separator: "|")
    }

    private var filteredSearchCards: [LocalReviewCard] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return [] }
        return allCards.filter { card in
            if card.title.lowercased().contains(query) { return true }
            if Self.topicName(for: card).lowercased().contains(query) { return true }
            if let note = card.rawNote, note.lowercased().contains(query) { return true }
            if let html = card.reviewHtml,
               Self.plainTextSnippet(from: html).lowercased().contains(query) {
                return true
            }
            return false
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                MonolithCanvasBackground()

                VStack(spacing: 0) {
                    topHeader
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                        .padding(.bottom, 8)

                    if isSearchVisible {
                        searchBar
                            .padding(.horizontal, 20)
                            .padding(.bottom, 10)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if !topicGroups.isEmpty && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        topicPillsBar
                            .padding(.bottom, 6)
                    }

                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 20) {
                            let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmedQuery.isEmpty {
                                searchResultsSection(query: trimmedQuery)
                            } else if let group = activeGroup {
                                threadBody(for: group)
                            } else {
                                emptyVaultState
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                        .padding(.bottom, 112)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .ignoresSafeArea(.container, edges: .bottom)
                }
            }
            .navigationBarHidden(true)
            .onAppear {
                if selectedTopic == nil {
                    selectedTopic = topicGroups.first?.name
                }
            }
            .task {
                try? await Task.sleep(for: .milliseconds(250))
                ReviewHtmlWebView.warmUp(colorScheme: colorScheme)
            }
            .onChange(of: topicGroups.map(\.name)) { _, names in
                if let current = selectedTopic, !names.contains(current) {
                    selectedTopic = names.first
                } else if selectedTopic == nil {
                    selectedTopic = names.first
                }
            }
            .task(id: "\(activeGroup?.name ?? "")::\(activeFingerprint)") {
                guard let group = activeGroup,
                      group.cards.count >= 2,
                      coordinator.isCloudConfigured,
                      coordinator.topicWeaveStore.cached(for: group.name) == nil else {
                    return
                }
                await coordinator.weaveTopic(
                    topicName: group.name,
                    cards: group.cards,
                    fingerprint: activeFingerprint,
                    force: false
                )
            }
            .sheet(item: $inspectingCard) { card in
                ReviewReaderSheet(card: card)
            }
            .sheet(item: $briefingResult) { result in
                TopicWeaveBriefingSheet(result: result)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showManageMergeSheet) {
                if let group = activeGroup {
                    TopicMergeSheet(
                        sourceTopic: group.name,
                        otherTopics: topicGroups.map(\.name).filter { $0 != group.name }
                    ) { target in
                        coordinator.migrateTopicTag(from: group.name, to: target)
                        selectedTopic = target
                    }
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
                }
            }
        }
    }

    // MARK: - 1. Top Header & Single-Row Topic Pills

    private var topHeader: some View {
        let isWeavingActive = activeGroup.map { coordinator.topicWeaveStore.isWeaving($0.name) } ?? false

        return HStack(alignment: .center, spacing: 10) {
            Text("脉络")
                .font(.title2.weight(.bold))
                .foregroundStyle(.primary)

            Spacer(minLength: 8)

            Button {
                withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.28, dampingFraction: 0.86)) {
                    isSearchVisible.toggle()
                    if !isSearchVisible {
                        searchText = ""
                        isSearchFocused = false
                    } else {
                        isSearchFocused = true
                    }
                }
            } label: {
                Image(systemName: isSearchVisible ? "xmark" : "magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
                    .monolithGlassCircle(interactive: true)
            }
            .buttonStyle(MonolithPressButtonStyle())
            .accessibilityLabel(isSearchVisible ? "关闭搜索" : "搜索脉络卡片")

            if let group = activeGroup {
                Menu {
                    if group.cards.count >= 2 && coordinator.isCloudConfigured {
                        Button {
                            Task {
                                await coordinator.weaveTopic(
                                    topicName: group.name,
                                    cards: group.cards,
                                    fingerprint: activeFingerprint,
                                    force: true
                                )
                            }
                        } label: {
                            Label("重新整理脉络", systemImage: "sparkles")
                        }
                        .disabled(isWeavingActive)
                    }

                    if topicGroups.count > 1 {
                        Button {
                            showManageMergeSheet = true
                        } label: {
                            Label("合并到其他脉络…", systemImage: "arrow.triangle.merge")
                        }
                    }
                } label: {
                    Group {
                        if isWeavingActive {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                        }
                    }
                    .frame(width: 34, height: 34)
                    .monolithGlassCircle(interactive: true)
                }
                .accessibilityLabel("更多脉络操作")
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("搜索卡片标题、笔记或关键词", text: $searchText)
                .font(.subheadline)
                .focused($isSearchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .monolithGlassCapsule(interactive: false)
    }

    private var topicPillsBar: some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        let activeName = activeGroup?.name

        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(topicGroups) { group in
                        let isSelected = (group.name == activeName)
                        Button {
                            withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : MonolithMotion.pillSpring(reduceMotion: reduceMotion)) {
                                selectedTopic = group.name
                                proxy.scrollTo(group.name, anchor: .center)
                            }
                        } label: {
                            Text(group.name)
                                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? .primary : .secondary)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .background {
                                    if isSelected {
                                        Capsule()
                                            .fill(accent.opacity(colorScheme == .dark ? 0.18 : 0.12))
                                            .overlay(
                                                Capsule().strokeBorder(accent.opacity(colorScheme == .dark ? 0.36 : 0.28), lineWidth: 1)
                                            )
                                            .matchedGeometryEffect(id: "activeTopicPill", in: topicPillNamespace)
                                    } else {
                                        Capsule()
                                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.04))
                                    }
                                }
                        }
                        .id(group.name)
                        .buttonStyle(.plain)
                        .contextMenu {
                            let otherTopics = topicGroups.map(\.name).filter { $0 != group.name }
                            if !otherTopics.isEmpty {
                                Menu {
                                    ForEach(otherTopics, id: \.self) { target in
                                        Button(target) {
                                            coordinator.migrateTopicTag(from: group.name, to: target)
                                            if selectedTopic == group.name {
                                                selectedTopic = target
                                            }
                                        }
                                    }
                                } label: {
                                    Label("合并到其他脉络", systemImage: "arrow.triangle.merge")
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 2)
            }
            .onChange(of: activeName) { _, newName in
                if let newName {
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .easeOut(duration: 0.22)) {
                        proxy.scrollTo(newName, anchor: .center)
                    }
                }
            }
        }
    }

    // MARK: - 2. Main Thread Content (Single-Card / Loading / Woven Map)

    @ViewBuilder
    private func threadBody(for group: TopicGroup) -> some View {
        let cached = coordinator.topicWeaveStore.cached(for: group.name)
        let isWeaving = coordinator.topicWeaveStore.isWeaving(group.name)
        let weaveError = coordinator.topicWeaveStore.error(for: group.name)

        if group.cards.count == 1, let onlyCard = group.cards.first {
            singleCardFallback(onlyCard)
        } else if let cached {
            let result = cached.result
            VStack(alignment: .leading, spacing: 20) {
                if isWeaving {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("正在更新脉络…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                // Block 1: Single Sumi Discovery + "查看串讲 ›" Sheet
                if let discoveryText = primaryDiscoveryText(for: result) {
                    sumiDiscoveryBlock(text: discoveryText, result: result)
                }

                // Block 2: Knowledge Mainline (1 expanded stage, 1 spotlighted relationship)
                knowledgeMainline(for: group, result: result)

                if group.cards.count > 40 {
                    Text("当前脉络覆盖最近 40 张卡片（本主题共 \(group.cards.count) 张）")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                // Block 3: At most 1 Next Step card (hidden when nil)
                if let gap = result.gap {
                    nextStepBlock(gap: gap)
                }
            }
        } else if isWeaving {
            firstWeaveLoadingState(group: group)
        } else {
            unwovenFallbackState(group: group, error: weaveError)
        }
    }

    // MARK: - Block 1: ✦ Sumi 发现

    private func primaryDiscoveryText(for result: TopicWeaveResult) -> String? {
        if let h = result.highlight?.trimmingCharacters(in: .whitespacesAndNewlines), !h.isEmpty {
            return h
        }
        if let firstInsight = result.crossInsights.first?.detail.trimmingCharacters(in: .whitespacesAndNewlines), !firstInsight.isEmpty {
            return firstInsight
        }
        let ov = result.overview.trimmingCharacters(in: .whitespacesAndNewlines)
        return ov.isEmpty ? nil : ov
    }

    private func sumiDiscoveryBlock(text: String, result: TopicWeaveResult) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkle")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(accent)
                Text("Sumi 发现")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Text(text)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                briefingResult = result
            } label: {
                HStack(spacing: 4) {
                    Text("查看串讲")
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.045 : 0.035))
        )
    }

    // MARK: - Block 2: Knowledge Mainline (One Stage, One Relationship Spotlight)

    private var stageSwitchAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.34, bounce: 0.06)
    }

    private var nodeSwitchAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.30, bounce: 0.08)
    }

    private func knowledgeMainline(for group: TopicGroup, result: TopicWeaveResult) -> some View {
        let resolvedStageId = resolveExpandedStageId(for: group, stages: result.stages)
        let resolvedFocusCardId = resolveFocusedCardId(for: group, stages: result.stages, expandedStageId: resolvedStageId)

        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(result.stages.enumerated()), id: \.element.id) { stageIdx, stage in
                let isExpanded = (resolvedStageId == stage.id)

                VStack(alignment: .leading, spacing: 0) {
                    // Stage header row (collapsible)
                    Button {
                        withAnimation(stageSwitchAnimation) {
                            if isExpanded {
                                expandedStageIdByTopic[group.name] = .some(nil)
                            } else {
                                expandedStageIdByTopic[group.name] = .some(stage.id)
                                if let defaultNode = defaultFocusNode(in: stage, latestCardId: group.cards.first?.id) {
                                    focusedCardIdByTopic[group.name] = defaultNode.cardId
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Text(stage.index)
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(isExpanded ? .secondary : .tertiary)
                                .frame(width: 20, alignment: .leading)

                            Text(stage.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isExpanded ? .primary : .secondary)
                                .lineLimit(1)

                            Spacer(minLength: 8)

                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(isExpanded ? .secondary : .tertiary)
                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        }
                        .padding(.vertical, 13)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    AccordionReveal(isExpanded: isExpanded, reduceMotion: reduceMotion) {
                        stageTimeline(
                            stage: stage,
                            topicName: group.name,
                            focusedCardId: isExpanded ? resolvedFocusCardId : defaultFocusNode(in: stage, latestCardId: group.cards.first?.id)?.cardId
                        )
                        .padding(.top, 4)
                        .padding(.bottom, 12)
                    }

                    if stageIdx < result.stages.count - 1 {
                        Divider()
                            .overlay(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.06))
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: resolvedStageId)
        .sensoryFeedback(.selection, trigger: resolvedFocusCardId)
    }

    private func stageTimeline(stage: TopicWeaveStage, topicName: String, focusedCardId: String?) -> some View {
        let nodes = stage.nodes
        let focusedIndex = nodes.firstIndex(where: { $0.cardId == focusedCardId }) ?? 0
        // Determine which gap index (between node[gapIdx] and node[gapIdx + 1]) carries the relationship explanation
        let activeBridgeGapIndex: Int? = {
            guard nodes.count >= 2 else { return nil }
            if focusedIndex == nodes.count - 1 {
                let prevBridge = nodes[focusedIndex - 1].bridgeToNext.trimmingCharacters(in: .whitespacesAndNewlines)
                return prevBridge.isEmpty ? nil : (focusedIndex - 1)
            } else {
                let nextBridge = nodes[focusedIndex].bridgeToNext.trimmingCharacters(in: .whitespacesAndNewlines)
                return nextBridge.isEmpty ? nil : focusedIndex
            }
        }()

        let accent = MonolithPalette.accent(for: colorScheme)
        let lineColor = Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.12)

        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(nodes.enumerated()), id: \.element.id) { idx, node in
                let isFocused = (idx == focusedIndex)
                let localCard = cardsById[node.cardId]
                let isMastered = (localCard?.reviewStatus == .REVIEWED)
                let isLast = (idx == nodes.count - 1)
                let showBridgeAfterThisNode = (activeBridgeGapIndex == idx)
                let showTakeawayUnderFocused = isFocused && activeBridgeGapIndex == nil
                let showOpenCardUnderLast = isFocused && isLast && activeBridgeGapIndex == (idx - 1)
                let hasExpandedDetail = showBridgeAfterThisNode || showTakeawayUnderFocused || showOpenCardUnderLast

                let bridgeText = node.bridgeToNext.trimmingCharacters(in: .whitespacesAndNewlines)
                let takeawayText = node.takeaway.trimmingCharacters(in: .whitespacesAndNewlines)
                let detailText: String? = {
                    if showBridgeAfterThisNode {
                        return bridgeText.isEmpty ? nil : bridgeText
                    }
                    if showTakeawayUnderFocused {
                        return takeawayText.isEmpty ? nil : takeawayText
                    }
                    if showOpenCardUnderLast {
                        return nil
                    }
                    // Keep stable fallback text while collapsing so height interpolates cleanly
                    if !isLast && !bridgeText.isEmpty { return bridgeText }
                    return takeawayText.isEmpty ? nil : takeawayText
                }()
                let showOpenButton = (showBridgeAfterThisNode && focusedIndex == idx) || showTakeawayUnderFocused || showOpenCardUnderLast

                // Node row (no heavy card background; pure quiet vertical chain)
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        VStack(spacing: 0) {
                            Rectangle()
                                .fill(idx > 0 ? lineColor : .clear)
                                .frame(width: 1.5)
                            Rectangle()
                                .fill(!isLast ? lineColor : .clear)
                                .frame(width: 1.5)
                        }

                        if isFocused {
                            Circle()
                                .stroke(accent.opacity(0.45), lineWidth: 1.8)
                                .frame(width: 18, height: 18)
                                .matchedGeometryEffect(id: "focusRing-\(stage.id)", in: timelineNamespace)
                        }

                        if isMastered {
                            Circle()
                                .fill(isFocused ? accent : Color.primary.opacity(0.75))
                                .frame(width: 8.5, height: 8.5)
                        } else {
                            Circle()
                                .fill(colorScheme == .dark ? MonolithPalette.graphiteCanvas : Color(uiColor: .systemBackground))
                                .frame(width: 8.5, height: 8.5)
                                .overlay(
                                    Circle()
                                        .stroke(isFocused ? accent : Color.primary.opacity(0.42), lineWidth: 1.6)
                                )
                        }
                    }
                    .frame(width: 22)

                    Text(node.displayTitle)
                        .font(.body.weight(isFocused ? .semibold : .regular))
                        .foregroundStyle(isFocused ? .primary : .secondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                }
                .frame(minHeight: 34)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard focusedCardIdByTopic[topicName] != node.cardId else { return }
                    withAnimation(nodeSwitchAnimation) {
                        focusedCardIdByTopic[topicName] = node.cardId
                    }
                }

                AccordionReveal(isExpanded: hasExpandedDetail, reduceMotion: reduceMotion) {
                    inlineTimelineDetail(
                        text: detailText,
                        cardToOpen: localCard,
                        showOpenButton: showOpenButton,
                        cardTitle: node.displayTitle,
                        drawLine: !isLast,
                        accent: accent
                    )
                }

                if !isLast {
                    AccordionReveal(isExpanded: !hasExpandedDetail, reduceMotion: reduceMotion) {
                        HStack(spacing: 12) {
                            Rectangle()
                                .fill(lineColor)
                                .frame(width: 1.5, height: 10)
                                .frame(width: 22)
                            Spacer()
                        }
                    }
                }
            }
        }
    }

    private func inlineTimelineDetail(
        text: String?,
        cardToOpen: LocalReviewCard?,
        showOpenButton: Bool,
        cardTitle: String,
        drawLine: Bool,
        accent: Color
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                if drawLine {
                    Rectangle()
                        .fill(accent.opacity(0.45))
                        .frame(width: 1.5)
                }
            }
            .frame(width: 22)

            VStack(alignment: .leading, spacing: 8) {
                if let text, !text.isEmpty {
                    Text(text)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineSpacing(3.5)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let cardToOpen {
                    AccordionReveal(isExpanded: showOpenButton, reduceMotion: reduceMotion) {
                        Button {
                            inspectingCard = cardToOpen
                        } label: {
                            HStack(spacing: 4) {
                                Text("查看「\(Self.compactButtonTitle(cardTitle))」原卡")
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accent)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.top, 2)
            .padding(.bottom, 12)
        }
    }

    // MARK: - Block 3: Next Step Suggestion

    private func nextStepBlock(gap: TopicWeaveGap) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)

        return VStack(alignment: .leading, spacing: 8) {
            Text("下一步")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)

            Text(gap.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            if !gap.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(gap.reason)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
            }

            HStack {
                Spacer()
                Button {
                    let target = gap.suggestedTask.trimmingCharacters(in: .whitespacesAndNewlines)
                    let taskName = target.isEmpty ? gap.title : target
                    _ = coordinator.addCustomTask(taskName)
                    coordinator.selectTask(taskName)
                    coordinator.selectedTab = .timer
                } label: {
                    HStack(spacing: 4) {
                        Text("去专注")
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(accent.opacity(colorScheme == .dark ? 0.14 : 0.10), in: Capsule())
                }
                .buttonStyle(MonolithPressButtonStyle())
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.045 : 0.035))
        )
    }

    // MARK: - Loading, Single-Card & Empty Fallbacks

    private func singleCardFallback(_ card: LocalReviewCard) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text(card.title)
                    .font(.headline)
                    .foregroundStyle(.primary)

                if let note = card.rawNote?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .lineSpacing(3)
                }

                Button {
                    inspectingCard = card
                } label: {
                    HStack(spacing: 4) {
                        Text("查看原卡")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.045 : 0.035))
            )

            Text("再积累一张卡，看看它们有什么联系。")
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 4)
        }
    }

    private func firstWeaveLoadingState(group: TopicGroup) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Sumi 正在整理关联…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(group.cards.prefix(4).enumerated()), id: \.element.id) { idx, card in
                    Button {
                        inspectingCard = card
                    } label: {
                        HStack {
                            Text(card.title)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if idx < min(4, group.cards.count) - 1 {
                        Divider()
                            .overlay(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.06))
                    }
                }
            }
        }
    }

    private func unwovenFallbackState(group: TopicGroup, error: String?) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)

        return VStack(alignment: .leading, spacing: 14) {
            if let error, !error.isEmpty {
                HStack(spacing: 8) {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if coordinator.isCloudConfigured {
                        Button("重试") {
                            Task {
                                await coordinator.weaveTopic(
                                    topicName: group.name,
                                    cards: group.cards,
                                    fingerprint: activeFingerprint,
                                    force: true
                                )
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(group.cards.enumerated()), id: \.element.id) { idx, card in
                    Button {
                        inspectingCard = card
                    } label: {
                        HStack {
                            Text(card.title)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if idx < group.cards.count - 1 {
                        Divider()
                            .overlay(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.06))
                    }
                }
            }
        }
    }

    private var emptyVaultState: some View {
        let accent = MonolithPalette.accent(for: colorScheme)

        return VStack(spacing: 14) {
            SumiCharacterView(mood: .resting, size: 72)
                .padding(.top, 36)

            Text("专注后留下笔记，Sumi 会帮你串起知识")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button {
                coordinator.selectedTab = .timer
            } label: {
                Text("去专注")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(accent.opacity(colorScheme == .dark ? 0.14 : 0.10), in: Capsule())
            }
            .buttonStyle(MonolithPressButtonStyle())
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Search Results

    private func searchResultsSection(query: String) -> some View {
        let results = filteredSearchCards
        return VStack(alignment: .leading, spacing: 10) {
            Text("找到 \(results.count) 张相关卡片")
                .font(.caption)
                .foregroundStyle(.tertiary)

            if results.isEmpty {
                Text("没有找到包含「\(query)」的卡片")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 12)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { idx, card in
                        Button {
                            inspectingCard = card
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(card.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(Self.topicName(for: card))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if idx < results.count - 1 {
                            Divider()
                                .overlay(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.06))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Default Focus Resolution Rules (Spec 01)

    private func resolveExpandedStageId(for group: TopicGroup, stages: [TopicWeaveStage]) -> String? {
        if let explicit = expandedStageIdByTopic[group.name] {
            if let stageId = explicit, stages.contains(where: { $0.id == stageId }) {
                return stageId
            }
            if explicit == nil {
                return nil // User explicitly collapsed all stages
            }
        }
        // 1. Saved focused node's stage
        if let savedCardId = focusedCardIdByTopic[group.name],
           let stage = stages.first(where: { $0.nodes.contains(where: { $0.cardId == savedCardId }) }) {
            return stage.id
        }
        // 2. Stage containing the newest created card
        if let newestId = group.cards.first?.id,
           let stage = stages.first(where: { $0.nodes.contains(where: { $0.cardId == newestId }) }) {
            if stageHasValidBridge(stage) {
                return stage.id
            }
            // 3. Otherwise prefer any stage with a valid relationship
            if let bridged = stages.first(where: { stageHasValidBridge($0) }) {
                return bridged.id
            }
            return stage.id
        }
        return stages.first?.id
    }

    private func resolveFocusedCardId(
        for group: TopicGroup,
        stages: [TopicWeaveStage],
        expandedStageId: String?
    ) -> String? {
        guard let stageId = expandedStageId,
              let stage = stages.first(where: { $0.id == stageId }) else {
            return nil
        }
        if let saved = focusedCardIdByTopic[group.name],
           stage.nodes.contains(where: { $0.cardId == saved }) {
            return saved
        }
        return defaultFocusNode(in: stage, latestCardId: group.cards.first?.id)?.cardId
    }

    private func defaultFocusNode(in stage: TopicWeaveStage, latestCardId: String?) -> TopicWeaveNode? {
        if let latestCardId, let match = stage.nodes.first(where: { $0.cardId == latestCardId }) {
            return match
        }
        if let bridged = stage.nodes.first(where: { !$0.bridgeToNext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            return bridged
        }
        return stage.nodes.first
    }

    private func stageHasValidBridge(_ stage: TopicWeaveStage) -> Bool {
        stage.nodes.contains { !$0.bridgeToNext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    // MARK: - Helpers

    private static func topicName(for card: LocalReviewCard) -> String {
        let trimmed = card.topicTag?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? card.subject.shortNameZh : trimmed
    }

    private static func compactButtonTitle(_ title: String) -> String {
        if title.count <= 12 { return title }
        return String(title.prefix(12)) + "…"
    }

    private static func plainTextSnippet(from html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }
}

extension TopicWeaveResult: Identifiable {
    var id: String { "\(topicName)::\(overview.hashValue)" }
}

private struct AccordionRevealLayout: Layout {
    var progress: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let clamped = min(max(progress, 0), 1)
        let natural = subview.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? natural.width, height: natural.height * clamped)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: nil)
        )
    }
}

private struct AccordionReveal<Content: View>: View, @preconcurrency Animatable {
    var progress: CGFloat
    let isExpanded: Bool
    let reduceMotion: Bool
    @ViewBuilder let content: () -> Content

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    init(isExpanded: Bool, reduceMotion: Bool, @ViewBuilder content: @escaping () -> Content) {
        self.progress = isExpanded ? 1 : 0
        self.isExpanded = isExpanded
        self.reduceMotion = reduceMotion
        self.content = content
    }

    var body: some View {
        let clamped = min(max(progress, 0), 1)
        let contentOpacity = isExpanded ? clamped : clamped * clamped
        AccordionRevealLayout(progress: clamped) {
            content()
                .offset(y: reduceMotion ? 0 : (1 - clamped) * -6)
                .opacity(contentOpacity)
        }
        .clipped()
        .allowsHitTesting(isExpanded)
        .accessibilityHidden(!isExpanded)
    }
}

// MARK: - Sumi 串讲 Half/Full Sheet (Spec 03)

private struct TopicWeaveBriefingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    let result: TopicWeaveResult

    var body: some View {
        NavigationStack {
            ZStack {
                MonolithCanvasBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("知识主线")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                            Text(result.overview)
                                .font(.body)
                                .foregroundStyle(.primary)
                                .lineSpacing(5)
                        }

                        if !result.crossInsights.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("跨卡关联与易混点")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)

                                ForEach(result.crossInsights.prefix(3)) { insight in
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(insight.label)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text(insight.detail)
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                            .lineSpacing(4)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(14)
                                    .background(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.045 : 0.035))
                                    )
                                }
                            }
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle("Sumi 串讲 · \(result.topicName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Topic Merge Management Sheet

private struct TopicMergeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let sourceTopic: String
    let otherTopics: [String]
    let onSelectTarget: (String) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(otherTopics, id: \.self) { target in
                        Button {
                            onSelectTarget(target)
                            dismiss()
                        } label: {
                            HStack {
                                Text(target)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "arrow.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                } header: {
                    Text("将「\(sourceTopic)」下的全部卡片合并至")
                }
            }
            .navigationTitle("管理脉络")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}
