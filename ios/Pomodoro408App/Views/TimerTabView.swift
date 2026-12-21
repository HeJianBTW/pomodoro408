import PhotosUI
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

    private enum TaskEditorMode: Equatable {
        case create
        case rename(String)
    }

    @State private var taskEditorMode: TaskEditorMode?
    @Namespace private var taskSelection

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
    @State private var isScrollingPills = false
    @State private var isPokingSumi = false
    @State private var savedDuration: Int?

    private var todayStats: (total: Int, byTask: [String: Int]) {
        let today = UtcTimestamp.localCalendarDateString(Date(), timeZone: .current)
        return sessions.reduce(into: (total: 0, byTask: [String: Int]())) { acc, session in
            guard let started = try? UtcTimestamp.parse(session.startedAt) else { return }
            let day = UtcTimestamp.localCalendarDateString(started, timeZone: .current)
            guard day == today else { return }
            acc.total += session.actualSeconds
            let name = CustomTaskResolver.displayName(topicTag: session.topicTag, subject: session.subject)
            acc.byTask[name, default: 0] += session.actualSeconds
        }
    }

    private var recentSession: LocalStudySession? {
        sessions.first
    }

    var body: some View {
        NavigationStack {
            let timer = summarySource ?? coordinator.activeTimer
            let today = todayStats
            let pose: SumiTimerCompanion.Pose = timer == nil ? .idle : (timer?.state == .PAUSED ? .resting : .reading)
            VStack(spacing: 0) {
                headerRow(total: today.total)
                    .padding(.horizontal, 22)
                    .padding(.top, 10)

                upgradedTaskChipsRow
                    .padding(.top, 14)
                    .opacity(timer == nil ? 1 : 0)
                    .disabled(timer != nil)
                    .accessibilityHidden(timer != nil)

                GeometryReader { sumiGeo in
                    SumiTimerCompanion(pose: pose, jump: jump, look: look, direction: direction, isTracking: isScrollingPills)
                        .scaleEffect(
                            x: isPokingSumi && !reduceMotion ? 1.055 : 1.0,
                            y: isPokingSumi && !reduceMotion ? 0.915 : 1.0,
                            anchor: .bottom
                        )
                        .animation(
                            reduceMotion ? .easeInOut(duration: 0.12) : .spring(response: 0.22, dampingFraction: 0.56),
                            value: isPokingSumi
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    guard timer == nil else { return }
                                    if !isPokingSumi {
                                        isPokingSumi = true
                                        let width = max(1, sumiGeo.size.width)
                                        let norm = Double((value.location.x / width - 0.5) * 1.6)
                                        direction = min(1.0, max(-1.0, norm))
                                        look = Date()
                                        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.72)
                                    }
                                }
                                .onEnded { _ in
                                    guard isPokingSumi else { return }
                                    isPokingSumi = false
                                    if timer == nil, Date().timeIntervalSince(jump) > 0.65 {
                                        jump = Date()
                                    }
                                }
                        )
                }
                .frame(maxWidth: 276, maxHeight: 310)
                .allowsHitTesting(timer == nil)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("和 Sumi 互动")
                .accessibilityAddTraits(.isButton)
                .accessibilityHidden(timer != nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                VStack(spacing: 20) {
                    if let timer {
                        activeTimerStage(timer)
                    } else {
                        startStage(byTask: today.byTask)
                    }
                }
                .padding(.horizontal, 22)

                bottomQuickDock
                    .padding(.vertical, 20)
                    .opacity(timer == nil ? 1 : 0)
                    .disabled(timer != nil)
                    .accessibilityHidden(timer != nil)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .overlay {
                if let editorMode = taskEditorMode {
                    taskEditorOverlay(mode: editorMode)
                }
            }
            .animation(
                reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.28, dampingFraction: 0.86),
                value: taskEditorMode
            )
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
                    isCloudConfigured: coordinator.isCloudConfigured,
                    autoGenerateCardsEnabled: coordinator.autoGenerateReviewCards && coordinator.isCloudConfigured,
                    onExtractImages: { userNote, images in
                        try await coordinator.extractNotesFromImages(
                            topicName: activeTaskDisplayName,
                            userNote: userNote,
                            images: images
                        )
                    },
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
                sumiWordmark
                Text(total > 0 ? "今日累计 " + MonolithDurationFormatter.compactChinese(seconds: total) : Self.todayDateSubtitle())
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

    private var sumiWordmark: some View {
        let sparkColor = Color(red: 0.52, green: 0.78, blue: 0.97)
        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("Sum")
                .font(.system(size: 35, weight: .semibold, design: .serif).italic())
                .tracking(-0.5)
            Text("ı")
                .font(.system(size: 35, weight: .semibold, design: .serif).italic())
                .overlay(alignment: .top) {
                    Canvas { ctx, size in
                        var c = ctx
                        let s = min(size.width, size.height) / 192.0
                        c.translateBy(x: size.width / 2, y: size.height / 2)
                        c.scaleBy(x: s, y: s)
                        c.translateBy(x: -752, y: -188)
                        c.fill(SumiTimerCompanion.spark, with: .color(sparkColor))
                    }
                    .frame(width: 11, height: 11)
                    .offset(x: 3.5, y: 2.5)
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sumi")
    }

    private var upgradedTaskChipsRow: some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        let idleFill = colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.04)
        let activeFill = accent.opacity(colorScheme == .dark ? 0.16 : 0.12)
        let activeBorder = accent.opacity(colorScheme == .dark ? 0.42 : 0.36)

        return HStack(spacing: 8) {
            GeometryReader { bounds in
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(coordinator.customTasks, id: \.self) { task in
                                let isSelected = (activeTaskDisplayName == task)
                                Button {
                                    guard coordinator.activeTimer == nil else { return }
                                    let feedback = UISelectionFeedbackGenerator()
                                    feedback.selectionChanged()
                                    look = Date()
                                    celebrationBannerText = nil
                                    withAnimation(MonolithMotion.pillSpring(reduceMotion: reduceMotion)) {
                                        coordinator.selectTask(task)
                                        proxy.scrollTo(task, anchor: .center)
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        if isSelected {
                                            Circle()
                                                .fill(accent)
                                                .frame(width: 6, height: 6)
                                                .transition(.scale.combined(with: .opacity))
                                        }
                                        Text(task)
                                            .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                            .foregroundStyle(isSelected ? .primary : .secondary)
                                    }
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 36)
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
                                                        .modifier(ConditionalMatchedGeometry(id: "task", namespace: taskSelection, enabled: !reduceMotion))
                                                }
                                            }
                                    }
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .id(task)
                                .buttonStyle(MonolithPressButtonStyle())
                                .simultaneousGesture(SpatialTapGesture(coordinateSpace: .named("subjects")).onEnded { tap in
                                    direction = Double(tap.location.x / max(1, bounds.size.width) * 2 - 1)
                                })
                                .contextMenu {
                                    if coordinator.activeTimer == nil {
                                        Button {
                                            taskEditorMode = .rename(task)
                                        } label: {
                                            Label("重命名", systemImage: "pencil")
                                        }
                                        if coordinator.customTasks.count > 1 {
                                            Button(role: .destructive) {
                                                coordinator.removeCustomTask(task)
                                            } label: {
                                                Label("删除「\(task)」", systemImage: "trash")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .contentMargins(.leading, 22, for: .scrollContent)
                    .contentMargins(.trailing, 18, for: .scrollContent)
                    .modifier(HorizontalScrollGazeModifier(
                        onScrollingChanged: { active in
                            guard coordinator.activeTimer == nil else {
                                isScrollingPills = false
                                return
                            }
                            isScrollingPills = active
                        },
                        onNormalizedProgress: { progress in
                            guard coordinator.activeTimer == nil, isScrollingPills else { return }
                            let target = (progress * 2.0 - 1.0) * 0.72
                            direction = min(0.75, max(-0.75, target))
                        }
                    ))
                    .onAppear {
                        proxy.scrollTo(coordinator.selectedTaskName, anchor: .center)
                    }
                    .onChange(of: coordinator.selectedTaskName) { _, newTask in
                        withAnimation(MonolithMotion.pillSpring(reduceMotion: reduceMotion)) {
                            proxy.scrollTo(newTask, anchor: .center)
                        }
                    }
                    .mask(
                        HStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 14)
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 24)
                        }
                    )
                    .coordinateSpace(name: "subjects")
                }
            }
            .frame(height: 44)

            Button {
                taskEditorMode = .create
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .monolithGlassCircle(interactive: true)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(MonolithPressButtonStyle())
            .padding(.trailing, 16)
            .accessibilityLabel("新建任务")
        }
    }

    @ViewBuilder
    private func taskEditorOverlay(mode: TaskEditorMode) -> some View {
        let isCreate = (mode == .create)
        let existingName: String = {
            if case let .rename(name) = mode { return name }
            return ""
        }()

        ZStack(alignment: .top) {
            Color.black.opacity(colorScheme == .dark ? 0.44 : 0.22)
                .ignoresSafeArea()
                .onTapGesture {
                    taskEditorMode = nil
                }

            TaskTitlePopover(
                title: isCreate ? "新建任务" : "重命名任务",
                placeholder: isCreate ? "例如：阅读、Java 面试…" : "输入新的任务名称…",
                initialText: existingName,
                actionTitle: isCreate ? "添加" : "保存",
                onDismiss: { taskEditorMode = nil }
            ) { name in
                if isCreate {
                    let err = coordinator.addCustomTask(name)
                    if err == nil {
                        direction = 0.4
                        look = Date()
                        celebrationBannerText = nil
                    }
                    return err
                } else {
                    return coordinator.renameCustomTask(existingName, to: name)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 118)
            .transition(
                reduceMotion
                    ? .opacity
                    : .opacity.combined(with: .scale(scale: 0.94, anchor: .topTrailing))
            )
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    private static func todayDateSubtitle() -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let now = Date()
        let m = cal.component(.month, from: now)
        let d = cal.component(.day, from: now)
        let wd = cal.component(.weekday, from: now)
        let symbols = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let wdStr = symbols[max(0, min(6, wd - 1))]
        return "\(m)月\(d)日 · \(wdStr)"
    }

    @ViewBuilder
    private func startStage(byTask: [String: Int]) -> some View {
        let taskSeconds = byTask[coordinator.selectedTaskName] ?? 0

        VStack(spacing: 7) {
            Text(celebrationBannerText ?? coordinator.selectedTaskName)
                .font(.title.bold())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .contentTransition(.numericText())

            Text(
                celebrationBannerText == nil
                    ? (taskSeconds > 0
                        ? "本任务今日 " + MonolithDurationFormatter.compactChinese(seconds: taskSeconds)
                        : "今天的第一次专注")
                    : coordinator.selectedTaskName
            )
            .font(.subheadline)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .frame(height: 88)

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
            if !coordinator.isCloudConfigured {
                coordinator.isAuthSheetPresented = true
            } else {
                Task { await coordinator.syncNow(silent: false) }
            }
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

private struct AttachedSummaryPhoto: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct SessionSummarySheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let taskName: String
    let elapsedSeconds: Int
    let startedAt: Date
    let endedAt: Date
    @Binding var note: String
    @Binding var errorMessage: String?
    let isCloudConfigured: Bool
    let autoGenerateCardsEnabled: Bool

    let onExtractImages: (String, [UIImage]) async throws -> String
    let onSave: (String?) -> Void
    let onDiscard: () -> Void
    let onContinue: () -> Void

    @State private var attachedPhotos: [AttachedSummaryPhoto] = []
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var showCameraPicker = false
    @State private var isExtractingImages = false

    private let maxPhotos = 3
    private let quickTags = ["#写代码", "#调试", "#刷题", "#复盘", "#阅读"]
    private var isTooShort: Bool { elapsedSeconds < TimerEngine.minimumRecordableSeconds }
    private var remainingPhotoSlots: Int { max(0, maxPhotos - attachedPhotos.count) }
    private var hasTextOrPhotos: Bool {
        !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachedPhotos.isEmpty
    }

    var body: some View {
        NavigationStack {
            ZStack {
                MonolithCanvasBackground()

                VStack(alignment: .leading, spacing: 14) {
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
                        // OpenAI / ChatGPT-style multimodal composer card
                        VStack(alignment: .leading, spacing: 0) {
                            if !attachedPhotos.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 10) {
                                        ForEach(attachedPhotos) { item in
                                            ZStack(alignment: .topTrailing) {
                                                Image(uiImage: item.image)
                                                    .resizable()
                                                    .scaledToFill()
                                                    .frame(width: 64, height: 64)
                                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                            .stroke(Color.primary.opacity(0.12), lineWidth: 0.75)
                                                    )

                                                Button {
                                                    removePhoto(item.id)
                                                } label: {
                                                    Image(systemName: "xmark")
                                                        .font(.system(size: 9.5, weight: .bold))
                                                        .foregroundStyle(.white)
                                                        .frame(width: 20, height: 20)
                                                        .background(Color.black.opacity(0.72), in: Circle())
                                                }
                                                .buttonStyle(.plain)
                                                .disabled(isExtractingImages)
                                                .offset(x: 5, y: -5)
                                                .accessibilityLabel("移除照片")
                                            }
                                            .padding(.top, 5)
                                            .padding(.trailing, 5)
                                            .transition(
                                                reduceMotion
                                                    ? .opacity
                                                    : .scale(scale: 0.85).combined(with: .opacity)
                                            )
                                        }
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.top, 10)
                                    .padding(.bottom, 6)
                                }
                            }

                            ZStack(alignment: .topLeading) {
                                if note.isEmpty {
                                    Text(
                                        attachedPhotos.isEmpty
                                            ? "随手记一句刚才学了什么，或拍下笔记让 Sumi 帮你整理…"
                                            : "可补充一句你的理解或卡壳点（选填）…"
                                    )
                                    .font(.body)
                                    .foregroundStyle(.secondary.opacity(0.75))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 12)
                                }
                                TextEditor(text: $note)
                                    .scrollContentBackground(.hidden)
                                    .font(.body)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .frame(minHeight: attachedPhotos.isEmpty ? 110 : 76, maxHeight: 148)
                                    .disabled(isExtractingImages)
                            }

                            Divider()
                                .overlay(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06))
                                .padding(.horizontal, 12)

                            // Bottom composer bar: Camera + Photo Library + count
                            HStack(spacing: 8) {
                                Button {
                                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                        showCameraPicker = true
                                    } else {
                                        errorMessage = "当前设备不支持相机，请使用右侧相册选取照片"
                                    }
                                } label: {
                                    Label("拍笔记", systemImage: "camera")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7)
                                        .monolithGlassCapsule(interactive: true)
                                }
                                .buttonStyle(MonolithPressButtonStyle())
                                .disabled(isExtractingImages || remainingPhotoSlots == 0 || !isCloudConfigured)
                                .opacity((remainingPhotoSlots == 0 || !isCloudConfigured) ? 0.45 : 1)

                                PhotosPicker(
                                    selection: $selectedPhotoItems,
                                    maxSelectionCount: max(1, remainingPhotoSlots),
                                    matching: .images
                                ) {
                                    Label("相册", systemImage: "photo.on.rectangle")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7)
                                }
                                .monolithGlassCapsule(interactive: true)
                                .buttonStyle(MonolithPressButtonStyle())
                                .disabled(isExtractingImages || remainingPhotoSlots == 0 || !isCloudConfigured)
                                .opacity((remainingPhotoSlots == 0 || !isCloudConfigured) ? 0.45 : 1)

                                Spacer(minLength: 4)

                                if !isCloudConfigured {
                                    Text("登录后可识图")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                } else if !attachedPhotos.isEmpty {
                                    Text("\(attachedPhotos.count)/\(maxPhotos) 张")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("最多 3 张")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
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
                                    .disabled(isExtractingImages)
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
                                handleSaveTapped()
                            } label: {
                                HStack(spacing: 8) {
                                    if isExtractingImages {
                                        ProgressView()
                                            .tint(colorScheme == .dark ? Color.black : Color.white)
                                        Text("Sumi 正在读图整理…")
                                            .font(.headline)
                                    } else {
                                        Text(attachedPhotos.isEmpty ? "完成保存" : "识图并保存")
                                            .font(.headline)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 52)
                                .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                                .background(
                                    Capsule().fill(colorScheme == .dark ? Color.white : Color(red: 0.09, green: 0.09, blue: 0.11))
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(isExtractingImages)

                            HStack {
                                Button("继续计时") {
                                    onContinue()
                                }
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .disabled(isExtractingImages)

                                Spacer()

                                Button("跳过总结直接保存") {
                                    onSave(nil)
                                }
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .disabled(isExtractingImages)
                            }
                            .padding(.horizontal, 6)

                            Text(
                                autoGenerateCardsEnabled && hasTextOrPhotos
                                    ? (attachedPhotos.isEmpty
                                        ? "保存后将自动上传并生成图文复习卡"
                                        : "将自动识别照片笔记，上传并生成图文复习卡")
                                    : "保存后将自动静默上传云端"
                            )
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
        .interactiveDismissDisabled(isExtractingImages)
        .onChange(of: selectedPhotoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let itemsToLoad = newItems
            selectedPhotoItems = []
            Task {
                await loadPickedPhotos(itemsToLoad)
            }
        }
        .fullScreenCover(isPresented: $showCameraPicker) {
            SummaryCameraPicker { image in
                showCameraPicker = false
                if let image {
                    appendPhoto(image)
                }
            }
            .ignoresSafeArea()
        }
    }

    private func appendPhoto(_ image: UIImage) {
        guard attachedPhotos.count < maxPhotos else { return }
        errorMessage = nil
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.82)) {
            attachedPhotos.append(AttachedSummaryPhoto(image: image))
        }
    }

    private func removePhoto(_ id: UUID) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.30, dampingFraction: 0.84)) {
            attachedPhotos.removeAll { $0.id == id }
        }
    }

    private func loadPickedPhotos(_ items: [PhotosPickerItem]) async {
        for item in items {
            guard attachedPhotos.count < maxPhotos else { break }
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                appendPhoto(image)
            }
        }
    }

    private func handleSaveTapped() {
        if attachedPhotos.isEmpty {
            onSave(note)
            return
        }
        errorMessage = nil
        isExtractingImages = true
        let images = attachedPhotos.map(\.image)
        let typedNote = note
        Task {
            do {
                let combined = try await onExtractImages(typedNote, images)
                isExtractingImages = false
                onSave(combined)
            } catch {
                isExtractingImages = false
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct SummaryCameraPicker: UIViewControllerRepresentable {
    let onPicked: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPicked: onPicked)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let onPicked: (UIImage?) -> Void

        init(onPicked: @escaping (UIImage?) -> Void) {
            self.onPicked = onPicked
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            let image = info[.originalImage] as? UIImage
            onPicked(image)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onPicked(nil)
        }
    }
}

// MARK: - Scroll-to-Gaze Helper

private struct HorizontalScrollGazeModifier: ViewModifier {
    let onScrollingChanged: (Bool) -> Void
    let onNormalizedProgress: (Double) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollPhaseChange { _, newPhase in
                    onScrollingChanged(newPhase == .interacting || newPhase == .decelerating)
                }
                .onScrollGeometryChange(for: Double.self) { geo in
                    let maxScroll = geo.contentSize.width - geo.containerSize.width
                    guard maxScroll > 4 else { return 0.5 }
                    let raw = (geo.contentOffset.x + geo.contentInsets.leading) / maxScroll
                    return min(1.0, max(0.0, Double(raw)))
                } action: { _, newProgress in
                    onNormalizedProgress(newProgress)
                }
        } else {
            content
        }
    }
}

// MARK: - Anchored Liquid Glass Task Title Popover (Create / Rename)

private struct TaskTitlePopover: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    let title: String
    let placeholder: String
    let actionTitle: String
    let onDismiss: () -> Void
    let onCommit: (String) -> String?

    @State private var draftName: String
    @State private var errorMessage: String?
    @FocusState private var isFocused: Bool

    init(
        title: String,
        placeholder: String,
        initialText: String,
        actionTitle: String,
        onDismiss: @escaping () -> Void,
        onCommit: @escaping (String) -> String?
    ) {
        self.title = title
        self.placeholder = placeholder
        self.actionTitle = actionTitle
        self.onDismiss = onDismiss
        self.onCommit = onCommit
        _draftName = State(initialValue: initialText)
    }

    var body: some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }

            HStack(spacing: 8) {
                TextField(placeholder, text: $draftName)
                    .font(.subheadline)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .focused($isFocused)
                    .onSubmit { submit() }

                Button(actionTitle) {
                    submit()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(trimmed.isEmpty ? Color.secondary.opacity(0.45) : accent)
                .disabled(trimmed.isEmpty)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .monolithGlassCapsule(interactive: false)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 4)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .monolithGlassCard(cornerRadius: 22)
        .onAppear {
            isFocused = true
        }
    }

    private func submit() {
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let err = onCommit(trimmed) {
            errorMessage = err
        } else {
            let feedback = UISelectionFeedbackGenerator()
            feedback.selectionChanged()
            errorMessage = nil
            onDismiss()
        }
    }
}
