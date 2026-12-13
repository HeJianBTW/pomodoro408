import Pomodoro408Core
import SwiftData
import SwiftUI

struct TimerTabView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Namespace private var timerControlNamespace
    @Namespace private var timerZoomNamespace

    @Query(
        filter: #Predicate<LocalStudySession> { $0.deletedAt == nil },
        sort: [SortDescriptor(\LocalStudySession.startedAt, order: .reverse)]
    )
    private var sessions: [LocalStudySession]

    @Query(filter: #Predicate<LocalStudySession> { $0.syncStateRaw == "PENDING" })
    private var pendingSessions: [LocalStudySession]

    @Query(filter: #Predicate<LocalStudyTask> { $0.syncStateRaw == "PENDING" })
    private var pendingTasks: [LocalStudyTask]

    @Query(filter: #Predicate<LocalReviewCard> { $0.deletedAt == nil && $0.reviewStatusRaw != "REVIEWED" })
    private var pendingReviewCards: [LocalReviewCard]

    @State private var showNewTaskAlert = false
    @State private var newTaskName: String = ""
    @State private var newTaskError: String?

    @State private var showSummarySheet = false
    @State private var summaryNote: String = ""
    @State private var summaryError: String?
    @State private var summarySource: ActiveTimerState?
    @State private var summaryEndedAt: Date = Date()
    @State private var summarySeconds = 0
    @State private var celebrationBannerText: String?
    @State private var celebrationTask: Task<Void, Never>?
    @State private var jump = Date.distantPast
    @State private var look = Date.distantPast
    @State private var direction = 0.0
    @State private var savedDuration: Int?
    @Namespace private var taskSelection

    private var todaySeconds: (total: Int, task: Int) {
        let today = UtcTimestamp.localCalendarDateString(Date(), timeZone: .current)
        return sessions.reduce(into: (total: 0, task: 0)) { sum, session in
            guard let started = try? UtcTimestamp.parse(session.startedAt) else { return }
            let day = UtcTimestamp.localCalendarDateString(started, timeZone: .current)
            guard day == today else { return }
            sum.total += session.actualSeconds
            if CustomTaskResolver.displayName(topicTag: session.topicTag, subject: session.subject) == activeTaskDisplayName {
                sum.task += session.actualSeconds
            }
        }
    }

    private var recentSession: LocalStudySession? {
        sessions.first
    }

    var body: some View {
        NavigationStack {
            let timer = summarySource ?? coordinator.activeTimer
            let today = todaySeconds
            let pose: SumiTimerCompanion.Pose = timer == nil ? .idle : (timer?.state == .PAUSED ? .resting : .reading)
            VStack(spacing: 0) {
                headerRow(total: today.total)
                    .padding(.horizontal, 22)
                    .padding(.top, 10)
                taskChipsRow
                    .padding(.top, 18)
                    .opacity(timer == nil ? 1 : 0)
                    .disabled(timer != nil)
                    .accessibilityHidden(timer != nil)
                Button {
                    guard Date().timeIntervalSince(jump) > 0.95 else { return }
                    jump = Date()
                } label: {
                    SumiTimerCompanion(pose: pose, jump: jump, look: look, direction: direction)
                        .frame(maxWidth: 285, maxHeight: 324)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .allowsHitTesting(timer == nil)
                .accessibilityLabel("和 Sumi 打招呼")
                .accessibilityHidden(timer != nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack(spacing: 20) {
                    if let timer {
                        activeTimerStage(timer)
                    } else {
                        startStage(seconds: today.task)
                    }
                }
                .padding(.horizontal, 22)
                bottomQuickDock
                    .padding(.vertical, 20)
                    .opacity(timer == nil ? 1 : 0)
                    .disabled(timer != nil)
                    .accessibilityHidden(timer != nil)
            }
            .background((colorScheme == .dark ? Color(red: 0.071, green: 0.078, blue: 0.09) : Color(white: 0.98)).ignoresSafeArea())
            .animation(MonolithMotion.controlSpring(reduceMotion: reduceMotion), value: timer != nil)
            .animation(MonolithMotion.controlSpring(reduceMotion: reduceMotion), value: timer?.state)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: Binding(
                get: { coordinator.isSettingsPresented },
                set: { coordinator.isSettingsPresented = $0 }
            )) {
                SettingsTabView()
                    .monolithZoomSheet(sourceID: "settingsGear", in: timerZoomNamespace)
            }
            .sheet(isPresented: $showSummarySheet, onDismiss: {
                summarySource = nil
                if let seconds = savedDuration {
                    savedDuration = nil
                    jump = Date()
                    showSaveCelebration(seconds: seconds)
                }
            }) {
                SessionSummarySheet(
                    taskName: activeTaskDisplayName,
                    elapsedSeconds: summarySeconds,
                    startedAt: summarySource?.startedAt ?? summaryEndedAt,
                    endedAt: summaryEndedAt,
                    note: $summaryNote,
                    errorMessage: $summaryError,
                    onSave: { noteToSave in
                        if let err = coordinator.finishStopwatch(summaryNote: noteToSave, endedAt: summaryEndedAt) {
                            summaryError = err
                        } else {
                            summaryNote = ""
                            summaryError = nil
                            showSummarySheet = false
                            savedDuration = summarySeconds
                        }
                    },
                    onDiscard: {
                        coordinator.discardActiveTimer()
                        summaryNote = ""
                        summaryError = nil
                        showSummarySheet = false
                    },
                    onContinue: {
                        summaryError = nil
                        showSummarySheet = false
                        coordinator.resumeTimer()
                    }
                )
                .monolithZoomSheet(sourceID: "summary", in: timerZoomNamespace)
                .presentationDetents([.medium, .large])
            }
            .alert("新建任务", isPresented: $showNewTaskAlert) {
                TextField("例如：VibeCoding、阅读、Java 面试", text: $newTaskName)
                Button("取消", role: .cancel) {
                    newTaskName = ""
                    newTaskError = nil
                }
                Button("添加") {
                    if let err = coordinator.addCustomTask(newTaskName) {
                        newTaskError = err
                    } else {
                        newTaskName = ""
                        newTaskError = nil
                    }
                }
            } message: {
                Text(newTaskError ?? "自定义一个任务名，随时开始记录时间")
            }
        }
    }

    private var activeTaskDisplayName: String {
        if let active = summarySource ?? coordinator.activeTimer {
            return CustomTaskResolver.displayName(topicTag: active.topicTag, subject: active.subject)
        }
        return coordinator.selectedTaskName
    }

    private func headerRow(total: Int) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Sumi")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .tracking(-1.2)
                Text("今日专注 " + MonolithDurationFormatter.compactChinese(seconds: total))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 6) {
                syncDotButton
                Button {
                    coordinator.isSettingsPresented = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .monolithGlassCircle(interactive: true)
                }
                .buttonStyle(MonolithPressButtonStyle())
                .monolithZoomSource(id: "settingsGear", in: timerZoomNamespace)
                .accessibilityLabel("设置")
            }
        }
    }

    private var taskChipsRow: some View {
        let idleFill = colorScheme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.72)
        let idleBorder = colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)
        let activeFill = colorScheme == .dark ? Color(red: 0.95, green: 0.95, blue: 0.96) : Color(red: 0.11, green: 0.11, blue: 0.12)
        let activeForeground = colorScheme == .dark ? Color(red: 0.08, green: 0.08, blue: 0.10) : Color.white

        return GeometryReader { bounds in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(coordinator.customTasks, id: \.self) { task in
                        let isSelected = (activeTaskDisplayName == task)
                        Button {
                            if coordinator.activeTimer == nil {
                                look = Date()
                                celebrationBannerText = nil
                                withAnimation(MonolithMotion.pillSpring(reduceMotion: reduceMotion)) {
                                    coordinator.selectTask(task)
                                }
                            }
                        } label: {
                            Text(task)
                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 36)
                                .foregroundStyle(isSelected ? activeForeground : .primary)
                                .background {
                                    Capsule()
                                        .fill(idleFill)
                                        .overlay {
                                            if isSelected {
                                                Capsule().fill(activeFill)
                                                    .modifier(ConditionalMatchedGeometry(id: "task", namespace: taskSelection, enabled: !reduceMotion))
                                            }
                                        }
                                }
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(MonolithPressButtonStyle())
                        .simultaneousGesture(SpatialTapGesture(coordinateSpace: .named("subjects")).onEnded { tap in
                            direction = Double(tap.location.x / max(1, bounds.size.width) * 2 - 1)
                        })
                        .contextMenu {
                            if coordinator.customTasks.count > 1 && coordinator.activeTimer == nil {
                                Button("删除「\(task)」", role: .destructive) {
                                    coordinator.removeCustomTask(task)
                                }
                            }
                        }
                    }

                    if coordinator.activeTimer == nil {
                        Button {
                            newTaskName = ""
                            newTaskError = nil
                            showNewTaskAlert = true
                        } label: {
                            Label("新建", systemImage: "plus")
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 36)
                                .foregroundStyle(.secondary)
                                .background {
                                    Capsule()
                                        .fill(idleFill)
                                        .overlay {
                                            Capsule().strokeBorder(idleBorder, lineWidth: 0.75)
                                        }
                                }
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(MonolithPressButtonStyle())
                    }
                }
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .mask(
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 16)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 16)
                }
            )
            .coordinateSpace(name: "subjects")
        }
        .frame(height: 44)
    }

    @ViewBuilder
    private func startStage(seconds: Int) -> some View {
        VStack(spacing: 7) {
            Text(celebrationBannerText ?? coordinator.selectedTaskName)
                .font(.title.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            Text(celebrationBannerText == nil
                 ? (seconds > 0 ? "今日已专注 " + MonolithDurationFormatter.compactChinese(seconds: seconds) : "今天的第一次专注")
                 : coordinator.selectedTaskName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(height: 90)
        Button {
            celebrationBannerText = nil
            coordinator.startStopwatch(taskName: coordinator.selectedTaskName)
        } label: {
            Label("开始专注", systemImage: "play.fill")
                .imageScale(.small)
                .frame(maxWidth: 202)
                .timerButton(primary: true)
                .modifier(ConditionalMatchedGeometry(id: "primaryTimerAction", namespace: timerControlNamespace, enabled: !reduceMotion))
        }
        .buttonStyle(MonolithPressButtonStyle())
        .accessibilityLabel("开始专注 " + coordinator.selectedTaskName)
    }

    @ViewBuilder
    private func activeTimerStage(_ active: ActiveTimerState) -> some View {
        let paused = active.state == .PAUSED
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if paused {
                    Image(systemName: "pause.fill").foregroundStyle(MonolithPalette.accent(for: colorScheme))
                }
                Text(activeTaskDisplayName + (paused ? " · 已暂停" : ""))
                    .lineLimit(1)
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(.secondary)
            TimelineView(.animation(minimumInterval: 1, paused: paused || summarySource != nil)) { tick in
                MonolithClockText(seconds: summarySource == nil ? coordinator.elapsedSeconds(at: tick.date) : summarySeconds)
            }
        }
        .frame(height: 90)
        HStack(spacing: 10) {
            Button {
                if paused { coordinator.resumeTimer() } else { coordinator.pauseTimer() }
            } label: {
                HStack {
                    if paused { Image(systemName: "play.fill").imageScale(.small) }
                    Text(paused ? "继续" : "暂停")
                }
                .frame(maxWidth: .infinity)
                .timerButton(primary: paused)
                .modifier(ConditionalMatchedGeometry(id: "primaryTimerAction", namespace: timerControlNamespace, enabled: !reduceMotion))
            }
            Button {
                let stopMoment = Date()
                if coordinator.pauseTimer() {
                    summarySource = active
                    summarySeconds = coordinator.elapsedSeconds(at: stopMoment)
                    summaryEndedAt = stopMoment
                    summaryError = nil
                    showSummarySheet = true
                }
            } label: {
                let ink = Color(uiColor: .label)
                Text("结束并总结")
                    .font(.headline)
                    .foregroundStyle(paused ? ink : Color(uiColor: .systemBackground))
                    .frame(maxWidth: .infinity)
                    .frame(height: 55)
                    .background {
                        Capsule()
                            .fill(paused ? ink.opacity(0.065) : ink)
                            .monolithZoomSource(id: "summary", in: timerZoomNamespace)
                    }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .buttonStyle(MonolithPressButtonStyle())
    }

    private var bottomQuickDock: some View {
        HStack(spacing: 18) {
            Button { coordinator.selectedTab = .review } label: {
                HStack(spacing: 5) {
                    Text("待复习").foregroundStyle(.secondary)
                    Text("\(pendingReviewCards.count) 张").fontWeight(.medium)
                }
            }
            Divider().frame(height: 14)
            Button { coordinator.selectedTab = .history } label: {
                HStack(spacing: 5) {
                    Text("最近专注").foregroundStyle(.secondary)
                    Text(recentSession.map { MonolithDurationFormatter.compactChinese(seconds: $0.actualSeconds) } ?? "暂无记录")
                        .fontWeight(.medium)
                }
            }
        }
        .font(.subheadline)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .buttonStyle(MonolithPressButtonStyle())
        .frame(height: 44)
    }

    private var syncDotButton: some View {
        Button {
            Task { await coordinator.syncNow(silent: false) }
        } label: {
            Group {
                if coordinator.isSyncing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: syncIndicatorSymbol)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(syncIndicatorColor)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(MonolithPressButtonStyle())
        .accessibilityLabel("同步状态")
        .accessibilityValue(syncIndicatorAccessibilityValue)
    }

    private var pendingUploadCount: Int {
        pendingSessions.count + pendingTasks.count
    }

    private var syncIndicatorSymbol: String {
        if !coordinator.isCloudConfigured {
            return "icloud.slash"
        }
        if case .failed = coordinator.autoSyncState {
            return "exclamationmark.icloud"
        }
        if pendingUploadCount > 0 {
            return "arrow.triangle.2.circlepath.icloud"
        }
        return "checkmark.icloud"
    }

    private var syncIndicatorAccessibilityValue: String {
        if coordinator.isSyncing {
            return "正在同步"
        }
        if !coordinator.isCloudConfigured {
            return "未配置云端同步"
        }
        if case .failed = coordinator.autoSyncState {
            return "同步异常，轻点重试"
        }
        if pendingUploadCount > 0 {
            return "有 \(pendingUploadCount) 条记录待上传"
        }
        return "已同步到云端"
    }

    private var syncIndicatorColor: Color {
        if !coordinator.isCloudConfigured {
            return Color.gray.opacity(0.45)
        }
        if case .failed = coordinator.autoSyncState {
            return .red
        }
        if pendingUploadCount > 0 {
            return MonolithPalette.warmAmber
        }
        return MonolithPalette.accent(for: colorScheme)
    }

    private func showSaveCelebration(seconds: Int) {
        celebrationTask?.cancel()
        let formatted = MonolithDurationFormatter.compactChinese(seconds: seconds)
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.82)) {
            celebrationBannerText = "已记录 \(formatted)"
        }
        celebrationTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(2100))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .easeOut(duration: 0.25)) {
                celebrationBannerText = nil
            }
        }
    }
}

private extension View {
    func timerButton(primary: Bool) -> some View {
        let ink = Color(uiColor: .label)
        return self.font(.headline)
            .frame(height: 55)
            .foregroundStyle(primary ? Color(uiColor: .systemBackground) : ink)
            .background(primary ? ink : ink.opacity(0.065), in: Capsule())
            .contentShape(Capsule())
    }
}

private struct ConditionalMatchedGeometry<ID: Hashable>: ViewModifier {
    let id: ID
    let namespace: Namespace.ID
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.matchedGeometryEffect(id: id, in: namespace)
        } else {
            content
        }
    }
}

private struct SessionSummarySheet: View {
    @Environment(\.colorScheme) private var colorScheme
    let taskName: String
    let elapsedSeconds: Int
    let startedAt: Date
    let endedAt: Date
    @Binding var note: String
    @Binding var errorMessage: String?

    let onSave: (String?) -> Void
    let onDiscard: () -> Void
    let onContinue: () -> Void

    private let quickTags = ["#写代码", "#调试", "#刷题", "#复盘", "#阅读"]
    private var isTooShort: Bool { elapsedSeconds < TimerEngine.minimumRecordableSeconds }

    var body: some View {
        NavigationStack {
            ZStack {
                MonolithCanvasBackground()

                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(isTooShort ? "本次计时不足 1 分钟" : "这段时间做了什么？")
                            .font(.title3.bold())
                        let startStr = UtcTimestamp.localTimeString(startedAt, timeZone: .current)
                        let endStr = UtcTimestamp.localTimeString(endedAt, timeZone: .current)
                        Text("\(taskName) · \(MonolithDurationFormatter.compactChinese(seconds: elapsedSeconds)) · \(startStr) – \(endStr)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if isTooShort {
                        Text("有效时长需满 1 分钟才会被记录到历史并上传云端。你可以继续计时，或者直接放弃本次记录。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)


                        Spacer()

                        VStack(spacing: 10) {
                            Button {
                                onContinue()
                            } label: {
                                Text("继续计时")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 50)
                                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                                    .background(
                                        Capsule().fill(colorScheme == .dark ? Color.white : Color(red: 0.09, green: 0.09, blue: 0.11))
                                    )
                            }
                            .buttonStyle(.plain)

                            Button(role: .destructive) {
                                onDiscard()
                            } label: {
                                Text("放弃本次计时")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                            }
                        }
                    } else {
                        ZStack(alignment: .topLeading) {
                            if note.isEmpty {
                                Text("随手记一句刚才推进了什么、解决了什么问题…（可留空）")
                                    .font(.body)
                                    .foregroundStyle(.secondary.opacity(0.75))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 14)
                            }
                            TextEditor(text: $note)
                                .scrollContentBackground(.hidden)
                                .font(.body)
                                .padding(10)
                                .frame(minHeight: 120, maxHeight: 160)
                        }
                        .monolithGlassCard(cornerRadius: 20)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(quickTags, id: \.self) { tag in
                                    Button(tag) {
                                        if note.isEmpty {
                                            note = "\(tag) "
                                        } else if !note.contains(tag) {
                                            note += note.hasSuffix(" ") ? "\(tag) " : " \(tag) "
                                        }
                                    }
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .foregroundStyle(.primary)
                                    .monolithGlassCapsule(interactive: true)
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        if let errorMessage {
                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }

                        Spacer()

                        VStack(spacing: 10) {
                            Button {
                                onSave(note)
                            } label: {
                                Text("完成保存")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 52)
                                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                                    .background(
                                        Capsule().fill(colorScheme == .dark ? Color.white : Color(red: 0.09, green: 0.09, blue: 0.11))
                                    )
                            }
                            .buttonStyle(.plain)

                            HStack {
                                Button("继续计时") {
                                    onContinue()
                                }
                                .font(.subheadline)
                                .foregroundStyle(.secondary)

                                Spacer()

                                Button("跳过总结直接保存") {
                                    onSave(nil)
                                }
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 6)

                            Text("保存后将自动静默上传云端")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .padding(.top, 2)
                        }
                    }
                }
                .padding(22)
            }
        }
        .presentationDragIndicator(.visible)
    }
}
