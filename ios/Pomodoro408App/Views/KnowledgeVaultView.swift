import Pomodoro408Core
import SwiftData
import SwiftUI

struct KnowledgeVaultView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    @Query(
        filter: #Predicate<LocalReviewCard> { $0.deletedAt == nil },
        sort: [SortDescriptor(\LocalReviewCard.updatedAt, order: .reverse)]
    )
    private var allCards: [LocalReviewCard]

    @State private var selectedTopic: String?
    @State private var isSearchVisible = false
    @State private var searchText = ""
    @State private var inspectingCard: VaultInspectItem?
    @FocusState private var isSearchFocused: Bool
    @Namespace private var topicPillNamespace
    @Namespace private var cardZoomNamespace

    private struct VaultInspectItem: Identifiable {
        let card: LocalReviewCard
        let sourceId: String
        var id: String { card.id }
    }

    private struct TopicGroup: Identifiable {
        let name: String
        let cards: [LocalReviewCard]
        let latestUpdatedAt: String
        var id: String { name }
    }

    private var topicGroups: [TopicGroup] {
        let grouped = Dictionary(grouping: allCards) { Self.topicName(for: $0) }
        return grouped.map { name, cards in
            let sorted = cards.sorted { $0.updatedAt > $1.updatedAt }
            return TopicGroup(
                name: name,
                cards: sorted,
                latestUpdatedAt: sorted.first?.updatedAt ?? ""
            )
        }
        .sorted { $0.latestUpdatedAt > $1.latestUpdatedAt }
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

    private var dueCardIds: [String] {
        let now = Date()
        return allCards
            .filter { coordinator.masteryStore.isDueForResurface($0.id, now: now) }
            .map(\.id)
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
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                        .padding(.bottom, 10)

                    if isSearchVisible {
                        searchBar
                            .padding(.horizontal, 18)
                            .padding(.bottom, 10)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if !topicGroups.isEmpty && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        topicPillsBar
                            .padding(.bottom, 8)
                    }

                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            if !dueCardIds.isEmpty {
                                dueResurfaceBanner
                            }

                            let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmedQuery.isEmpty {
                                searchResultsSection(query: trimmedQuery)
                            } else if let group = activeGroup {
                                livingThreadContent(for: group)
                            } else {
                                emptyVaultState
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 4)
                        .padding(.bottom, 108)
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
            .onChange(of: topicGroups.map(\.name)) { _, names in
                if let current = selectedTopic, !names.contains(current) {
                    selectedTopic = names.first
                } else if selectedTopic == nil {
                    selectedTopic = names.first
                }
            }
            .task(id: "\(activeGroup?.name ?? "")::\(activeFingerprint)") {
                guard let group = activeGroup,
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
            .sheet(item: $inspectingCard) { item in
                if #available(iOS 18.0, *), !reduceMotion {
                    ReviewReaderSheet(card: item.card)
                        .navigationTransition(.zoom(sourceID: item.sourceId, in: cardZoomNamespace))
                } else {
                    ReviewReaderSheet(card: item.card)
                }
            }
        }
    }

    // MARK: - Header & Dynamic Topic Pills

    private var topHeader: some View {
        let isWeavingActive = activeGroup.map { coordinator.topicWeaveStore.isWeaving($0.name) } ?? false

        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("脉络")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.primary)
                Text("按你的专注类别自动织网")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                Button {
                    withAnimation(reduceMotion ? .none : .easeOut(duration: 0.2)) {
                        isSearchVisible.toggle()
                        if isSearchVisible {
                            isSearchFocused = true
                        } else {
                            searchText = ""
                            isSearchFocused = false
                        }
                    }
                } label: {
                    Image(systemName: isSearchVisible ? "xmark" : "magnifyingglass")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: 36)
                        .monolithGlassCircle(interactive: true)
                }
                .buttonStyle(MonolithPressButtonStyle())
                .accessibilityLabel(isSearchVisible ? "关闭搜索" : "搜索全部卡片")

                if let group = activeGroup {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        Task {
                            await coordinator.weaveTopic(
                                topicName: group.name,
                                cards: group.cards,
                                fingerprint: activeFingerprint,
                                force: true
                            )
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.primary)
                            .rotationEffect(.degrees(isWeavingActive ? 360 : 0))
                            .animation(
                                isWeavingActive && !reduceMotion
                                    ? .linear(duration: 1.0).repeatForever(autoreverses: false)
                                    : .default,
                                value: isWeavingActive
                            )
                            .frame(width: 36, height: 36)
                            .monolithGlassCircle(interactive: true)
                    }
                    .buttonStyle(MonolithPressButtonStyle())
                    .disabled(isWeavingActive)
                    .accessibilityLabel("重新串联当前主题脉络")
                }
            }
        }
    }

    private var topicPillsBar: some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        let idleFill = colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.04)
        let activeFill = accent.opacity(colorScheme == .dark ? 0.16 : 0.12)
        let activeBorder = accent.opacity(colorScheme == .dark ? 0.42 : 0.36)

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(topicGroups) { group in
                    let isSelected = (activeGroup?.name == group.name)
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(MonolithMotion.pillSpring(reduceMotion: reduceMotion)) {
                            selectedTopic = group.name
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if isSelected {
                                Circle()
                                    .fill(accent)
                                    .frame(width: 6, height: 6)
                                    .transition(.scale.combined(with: .opacity))
                            }
                            Text(group.name)
                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? .primary : .secondary)
                            Text("\(group.cards.count)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background {
                            Capsule()
                                .fill(idleFill)
                                .overlay {
                                    if isSelected {
                                        Capsule()
                                            .fill(activeFill)
                                            .overlay {
                                                Capsule().strokeBorder(activeBorder, lineWidth: 0.9)
                                            }
                                            .modifier(VaultPillGeometry(id: "living-topic", namespace: topicPillNamespace, reduceMotion: reduceMotion))
                                    }
                                }
                        }
                    }
                    .buttonStyle(MonolithPressButtonStyle())
                    .contextMenu {
                        let targets = topicGroups.filter { $0.name != group.name }
                        if !targets.isEmpty {
                            Menu("合并到其他脉络", systemImage: "arrow.triangle.merge") {
                                ForEach(targets) { target in
                                    Button("\(target.name)（\(target.cards.count) 张）") {
                                        coordinator.migrateTopicTag(from: group.name, to: target.name)
                                        withAnimation(MonolithMotion.pillSpring(reduceMotion: reduceMotion)) {
                                            selectedTopic = target.name
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
        }
    }

    // MARK: - Living Thread Content

    @ViewBuilder
    private func livingThreadContent(for group: TopicGroup) -> some View {
        let cached = coordinator.topicWeaveStore.cached(for: group.name)
        let isWeaving = coordinator.topicWeaveStore.isWeaving(group.name)
        let isStale = coordinator.topicWeaveStore.isStale(topicName: group.name, currentFingerprint: activeFingerprint)
        let weaveError = coordinator.topicWeaveStore.error(for: group.name)

        if let cached {
            synthesisHeroCard(
                group: group,
                result: cached.result,
                isWeaving: isWeaving,
                isStale: isStale,
                deltaCount: max(0, group.cards.count - cached.cardCount)
            )

            ForEach(cached.result.stages) { stage in
                stageSection(stage: stage)
            }

            if let gap = cached.result.gap {
                knowledgeGapCard(gap: gap)
            }
        } else if isWeaving {
            weavingLoadingCard(topicName: group.name, cardCount: group.cards.count)
            fallbackCardList(cards: group.cards)
        } else {
            if let weaveError {
                weaveErrorCard(message: weaveError, group: group)
            } else {
                triggerWeavePromptCard(group: group)
            }
            fallbackCardList(cards: group.cards)
        }
    }

    private func synthesisHeroCard(
        group: TopicGroup,
        result: TopicWeaveResult,
        isWeaving: Bool,
        isStale: Bool,
        deltaCount: Int
    ) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        let mint = MonolithPalette.softMint
        let cardBase = colorScheme == .dark
            ? MonolithPalette.graphiteCard
            : Color(uiColor: .secondarySystemGroupedBackground)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Text("✦ AI 主题脉络 · \(group.name)（\(group.cards.count) 张卡）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if isWeaving {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("编织中")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                } else if isStale {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        Task {
                            await coordinator.weaveTopic(
                                topicName: group.name,
                                cards: group.cards,
                                fingerprint: activeFingerprint,
                                force: true
                            )
                        }
                    } label: {
                        Text(deltaCount > 0 ? "新增 \(deltaCount) 张 · 更新" : "有变动 · 更新")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(accent.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("已最新")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.05), in: Capsule())
                }
            }

            Text(result.overview)
                .font(.subheadline)
                .lineSpacing(4.5)
                .foregroundStyle(.primary)

            if !result.crossInsights.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text("跨卡片关联 · 最易混对比")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(mint)

                    ForEach(result.crossInsights) { insight in
                        Text("\(insight.label)：")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                        + Text(insight.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .lineSpacing(3.5)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(colorScheme == .dark ? Color.black.opacity(0.32) : Color(uiColor: .systemBackground).opacity(0.75))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), lineWidth: 1 / displayScale)
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            accent.opacity(colorScheme == .dark ? 0.12 : 0.08),
                            cardBase
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(accent.opacity(colorScheme == .dark ? 0.24 : 0.18), lineWidth: 1 / displayScale)
        )
    }

    private func stageSection(stage: TopicWeaveStage) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        let mint = MonolithPalette.softMint

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(stage.index)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(accent.opacity(colorScheme == .dark ? 0.16 : 0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                Text(stage.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Rectangle()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.08))
                    .frame(height: 1 / displayScale)
            }
            .padding(.top, 6)

            // Vertical living thread spine + card nodes + bridges
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(stage.nodes.enumerated()), id: \.element.id) { idx, node in
                        if let card = cardsById[node.cardId] {
                            let sourceId = "thread-node-\(card.id)"
                            let isLastInStage = (idx == stage.nodes.count - 1)

                            threadNodeRow(
                                card: card,
                                displayTitle: node.displayTitle,
                                takeaway: node.takeaway,
                                sourceId: sourceId,
                                accent: accent,
                                mint: mint
                            )

                            if !isLastInStage, !node.bridgeToNext.isEmpty {
                                bridgeConnector(text: node.bridgeToNext, accent: accent)
                            } else if !isLastInStage {
                                Spacer().frame(height: 10)
                            }
                        }
                    }
                }
                .padding(.leading, 20)
                .overlay(alignment: .leading) {
                    LinearGradient(
                        colors: [
                            accent.opacity(0.45),
                            mint.opacity(0.35),
                            Color.primary.opacity(0.12)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(width: 1.5)
                    .padding(.leading, 6.25)
                    .padding(.vertical, 18)
                }
            }
        }
    }

    private func threadNodeRow(
        card: LocalReviewCard,
        displayTitle: String,
        takeaway: String,
        sourceId: String,
        accent: Color,
        mint: Color
    ) -> some View {
        let level = coordinator.masteryStore.effectiveLevel(
            for: card.id,
            isReviewed: card.reviewStatus == .REVIEWED
        )
        let remainingDays = coordinator.masteryStore.remainingDays(for: card.id)
        let dotColor: Color = switch level {
        case .mastered: mint
        case .familiar: accent
        case .learning: Color.primary.opacity(0.32)
        }
        let statusLabel: String = {
            if let days = remainingDays, level != .learning {
                return "\(level.labelZh) · \(days)天"
            }
            return level.labelZh
        }()
        let statusBg: Color = switch level {
        case .mastered: mint.opacity(colorScheme == .dark ? 0.14 : 0.12)
        case .familiar: accent.opacity(colorScheme == .dark ? 0.15 : 0.11)
        case .learning: Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.05)
        }
        let statusFg: Color = switch level {
        case .mastered: mint
        case .familiar: accent
        case .learning: .secondary
        }
        let cardFill = colorScheme == .dark
            ? (level == .mastered ? MonolithPalette.graphiteCard.opacity(0.72) : MonolithPalette.graphiteCard)
            : Color(uiColor: .secondarySystemGroupedBackground)

        return ZStack(alignment: .topLeading) {
            // Spine node dot positioned directly over the vertical spine at x = -20 + 7
            Circle()
                .fill(dotColor)
                .frame(width: 9, height: 9)
                .overlay(
                    Circle()
                        .stroke(colorScheme == .dark ? MonolithPalette.graphiteCanvas : Color(uiColor: .systemBackground), lineWidth: 2)
                )
                .background(
                    Circle()
                        .fill(level == .learning ? Color.clear : dotColor.opacity(0.22))
                        .frame(width: 15, height: 15)
                )
                .offset(x: -17.5, y: 16)

            HStack(alignment: .top, spacing: 8) {
                Button {
                    inspectingCard = VaultInspectItem(card: card, sourceId: sourceId)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .center, spacing: 8) {
                            Text(displayTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: 4)

                            Text(statusLabel)
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(statusFg)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(statusBg, in: Capsule())
                        }

                        Text(takeaway)
                            .font(.caption)
                            .lineSpacing(3)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Menu {
                    Button {
                        applyMastery(cardId: card.id, level: .mastered)
                    } label: {
                        Label("已稳固（30 天免刷）", systemImage: "checkmark.seal.fill")
                    }
                    Button {
                        applyMastery(cardId: card.id, level: .familiar)
                    } label: {
                        Label("已记住（7 天免刷）", systemImage: "checkmark.circle")
                    }
                    Divider()
                    Button {
                        applyMastery(cardId: card.id, level: .learning)
                    } label: {
                        Label("放回待复习", systemImage: "arrow.uturn.backward")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 26, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("调整掌握状态")
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 12)
            .background(cardFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), lineWidth: 1 / displayScale)
            )
            .modifier(VaultZoomSource(sourceId: sourceId, namespace: cardZoomNamespace, reduceMotion: reduceMotion))
        }
    }

    private func bridgeConnector(text: String, accent: Color) -> some View {
        let cleaned = text.hasPrefix("↘") ? text : "↘ \(text)"
        return HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(accent.opacity(0.40))
                .frame(width: 2)

            Text(cleaned)
                .font(.caption)
                .lineSpacing(2.5)
                .foregroundStyle(accent)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(accent.opacity(colorScheme == .dark ? 0.06 : 0.05))
        )
        .padding(.leading, 4)
        .padding(.vertical, 7)
    }

    private func knowledgeGapCard(gap: TopicWeaveGap) -> some View {
        let amber = MonolithPalette.warmAmber
        return VStack(alignment: .leading, spacing: 8) {
            Text("✦ 脉络缺口发现")
                .font(.caption.weight(.bold))
                .foregroundStyle(amber)

            Text(gap.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            Text(gap.reason)
                .font(.caption)
                .lineSpacing(3.5)
                .foregroundStyle(.secondary)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                let taskName = gap.suggestedTask.trimmingCharacters(in: .whitespacesAndNewlines)
                if !taskName.isEmpty {
                    _ = coordinator.addCustomTask(taskName)
                    coordinator.selectTask(taskName)
                }
                coordinator.selectedTab = .timer
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text("去专注：\(gap.suggestedTask)")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(MonolithPalette.graphiteCanvas)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(amber, in: Capsule())
            }
            .buttonStyle(MonolithPressButtonStyle())
            .padding(.top, 2)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(amber.opacity(colorScheme == .dark ? 0.13 : 0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(amber.opacity(0.28), lineWidth: 1 / displayScale)
        )
        .padding(.top, 6)
    }

    // MARK: - Loading / Error / Fallback States

    private func weavingLoadingCard(topicName: String, cardCount: Int) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        let surface = colorScheme == .dark
            ? MonolithPalette.graphiteCard
            : Color(uiColor: .secondarySystemGroupedBackground)

        return HStack(spacing: 12) {
            SumiCharacterView(mood: .thinking, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text("正在编织「\(topicName)」的知识脉络…")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("分析 \(cardCount) 张卡片之间的逻辑顺序、跨卡关联与缺口")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(accent.opacity(0.22), lineWidth: 1 / displayScale)
        )
    }

    private func triggerWeavePromptCard(group: TopicGroup) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        let surface = colorScheme == .dark
            ? MonolithPalette.graphiteCard
            : Color(uiColor: .secondarySystemGroupedBackground)

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("把「\(group.name)」的 \(group.cards.count) 张卡串成脉络")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("AI 将按逻辑顺序排布节点、写出连接句并发现知识缺口")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("生成脉络") {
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
            .foregroundStyle(MonolithPalette.graphiteCanvas)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(accent, in: Capsule())
            .buttonStyle(MonolithPressButtonStyle())
        }
        .padding(14)
        .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func weaveErrorCard(message: String, group: TopicGroup) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        return HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(MonolithPalette.warmAmber)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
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
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(MonolithPalette.warmAmber.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func fallbackCardList(cards: [LocalReviewCard]) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        let mint = MonolithPalette.softMint
        return LazyVStack(spacing: 10) {
            ForEach(cards, id: \.id) { card in
                let sourceId = "thread-fallback-\(card.id)"
                let snippet = card.rawNote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                threadNodeRow(
                    card: card,
                    displayTitle: card.title,
                    takeaway: snippet.isEmpty ? "点击查看完整图文卡片" : String(snippet.prefix(46)),
                    sourceId: sourceId,
                    accent: accent,
                    mint: mint
                )
            }
        }
        .padding(.leading, 20)
    }

    // MARK: - Search & Resurface

    private var searchBar: some View {
        let surface = colorScheme == .dark
            ? MonolithPalette.graphiteCard
            : Color(uiColor: .secondarySystemGroupedBackground)

        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("跨主题搜索卡片标题或关键词…", text: $searchText)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($isSearchFocused)

            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), lineWidth: 1 / displayScale)
        )
    }

    private var dueResurfaceBanner: some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        return HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)
            Text("\(dueCardIds.count) 张休眠卡片已到期，可以复习了")
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("放回待复习") {
                UISelectionFeedbackGenerator().selectionChanged()
                withAnimation(reduceMotion ? .none : .easeOut(duration: 0.2)) {
                    coordinator.resurfaceDueCards(cardIds: dueCardIds)
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(accent)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(accent.opacity(colorScheme == .dark ? 0.14 : 0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func searchResultsSection(query: String) -> some View {
        let matches = filteredSearchCards
        let accent = MonolithPalette.accent(for: colorScheme)
        let mint = MonolithPalette.softMint
        if matches.isEmpty {
            VStack(spacing: 12) {
                SumiCharacterView(mood: .resting, size: 60)
                Text("没找到包含「\(query)」的卡片")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 44)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("找到 \(matches.count) 张相关卡片")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                ForEach(matches, id: \.id) { card in
                    let sourceId = "vault-search-\(card.id)"
                    threadNodeRow(
                        card: card,
                        displayTitle: card.title,
                        takeaway: "所属类别：\(Self.topicName(for: card))",
                        sourceId: sourceId,
                        accent: accent,
                        mint: mint
                    )
                }
            }
            .padding(.leading, 20)
        }
    }

    private var emptyVaultState: some View {
        VStack(spacing: 14) {
            SumiCharacterView(mood: .resting, size: 74)
            Text("知识脉络从第一张卡片开始")
                .font(.headline.weight(.semibold))
                .foregroundStyle(.primary)
            Text("在首页任意类别下专注并写下总结，Sumi 会自动把碎片卡片按逻辑织成活脉络。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 56)
    }

    private func applyMastery(cardId: String, level: CardMasteryStore.MasteryLevel) {
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(reduceMotion ? .none : .easeOut(duration: 0.2)) {
            coordinator.setCardMastery(cardId: cardId, level: level)
        }
    }

    static func topicName(for card: LocalReviewCard) -> String {
        CustomTaskResolver.displayName(topicTag: card.topicTag, subject: card.subject)
    }

    private static let htmlStripRegex = try? NSRegularExpression(pattern: "<[^>]+>")

    static func plainTextSnippet(from html: String) -> String {
        let prefix = String(html.prefix(4000))
        guard let regex = htmlStripRegex else { return prefix }
        return regex.stringByReplacingMatches(
            in: prefix,
            range: NSRange(prefix.startIndex..., in: prefix),
            withTemplate: " "
        )
    }
}

private struct VaultPillGeometry: ViewModifier {
    let id: String
    let namespace: Namespace.ID
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.matchedGeometryEffect(id: id, in: namespace)
        }
    }
}

private struct VaultZoomSource: ViewModifier {
    let sourceId: String
    let namespace: Namespace.ID
    let reduceMotion: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), !reduceMotion {
            content.matchedTransitionSource(id: sourceId, in: namespace) { config in
                config.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        } else {
            content
        }
    }
}
