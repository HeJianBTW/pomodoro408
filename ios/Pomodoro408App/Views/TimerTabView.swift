import Pomodoro408Core
import SwiftData
import SwiftUI

struct TimerTabView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Namespace private var taskChipNamespace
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

    @State private var showNewTaskAlert = false
    @State private var newTaskName: String = ""
    @State private var newTaskError: String?

    @State private var showSummarySheet = false
    @State private var summaryNote: String = ""
    @State private var summaryError: String?
    @State private var summaryEndedAt: Date = Date()
    @State private var celebrationBannerText: String?
    @State private var celebrationTask: Task<Void, Never>?

    private var todayTotalSeconds: Int {
        let today = UtcTimestamp.localCalendarDateString(Date(), timeZone: .current)
        return sessions.reduce(0) { sum, session in
            guard let started = try? UtcTimestamp.parse(session.startedAt) else { return sum }
            let day = UtcTimestamp.localCalendarDateString(started, timeZone: .current)
            return day == today ? sum + session.actualSeconds : sum
        }
    }

    private var recentSession: LocalStudySession? {
        sessions.first
    }

    var body: some View {
        NavigationStack {
            ZStack {
                MonolithCanvasBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        headerRow
                            .padding(.horizontal, 20)
                        taskChipsRow
                        stopwatchCard
                            .padding(.horizontal, 20)
                        if let recent = recentSession {
                            recentSessionCard(recent)
                                .padding(.horizontal, 20)
                        }
                        if let msg = coordinator.lastStatusMessage, !msg.isEmpty {
                            Text(msg)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.horizontal, 20)
                                .padding(.top, 4)
                        }
                    }
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                }

                if let celebrationBannerText {
                    VStack {
                        HStack(spacing: 10) {
                            SumiCharacterView(mood: .celebrating, size: 36)
                            Text(celebrationBannerText)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                        .padding(.leading, 10)
                        .padding(.trailing, 16)
                        .padding(.vertical, 8)
                        .monolithGlassCard(cornerRadius: 24)
                        .padding(.top, 8)
                        Spacer()
                    }
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: Binding(
                get: { coordinator.isSettingsPresented },
                set: { coordinator.isSettingsPresented = $0 }
            )) {
                SettingsTabView()
                    .monolithZoomSheet(sourceID: "settingsGear", in: timerZoomNamespace)
            }
            .sheet(isPresented: $showSummarySheet) {
                SessionSummarySheet(
                    taskName: activeTaskDisplayName,
                    elapsedSeconds: coordinator.elapsedSeconds(at: summaryEndedAt),
                    startedAt: coordinator.activeTimer?.startedAt ?? summaryEndedAt,
                    endedAt: summaryEndedAt,
                    note: $summaryNote,
                    errorMessage: $summaryError,
                    onSave: { noteToSave in
                        let savedSeconds = coordinator.elapsedSeconds(at: summaryEndedAt)
                        if let err = coordinator.finishStopwatch(summaryNote: noteToSave, endedAt: summaryEndedAt) {
                            summaryError = err
                        } else {
                            summaryNote = ""
                            summaryError = nil
                            showSummarySheet = false
                            showSaveCelebration(seconds: savedSeconds)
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
        if let active = coordinator.activeTimer {
            return CustomTaskResolver.displayName(topicTag: active.topicTag, subject: active.subject)
        }
        return coordinator.selectedTaskName
    }

    private var headerRow: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("今天")
                    .font(.custom("HiraMinProN-W3", size: 34, relativeTo: .largeTitle))
                Text("已专注 \(MonolithDurationFormatter.compactChinese(seconds: todayTotalSeconds))")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Spacer()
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

    private var taskChipsRow: some View {
        let idleFill = colorScheme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.72)
        let idleBorder = colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)
        let activeFill = colorScheme == .dark ? Color(red: 0.95, green: 0.95, blue: 0.96) : Color(red: 0.11, green: 0.11, blue: 0.12)
        let activeForeground = colorScheme == .dark ? Color(red: 0.08, green: 0.08, blue: 0.10) : Color.white

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(coordinator.customTasks, id: \.self) { task in
                    let isSelected = (activeTaskDisplayName == task)
                    Button {
                        if coordinator.activeTimer == nil {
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
                                    .fill(isSelected ? activeFill : idleFill)
                                    .overlay {
                                        if !isSelected {
                                            Capsule().strokeBorder(idleBorder, lineWidth: 0.75)
                                        }
                                    }
                            }
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(MonolithPressButtonStyle())
                    .opacity(coordinator.activeTimer != nil && !isSelected ? 0.45 : 1.0)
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
    }

    private var stopwatchCard: some View {
        let active = coordinator.activeTimer
        let isRunning = (active?.state == .RUNNING)

        return VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusDotColor(for: active))
                    .frame(width: 8, height: 8)
                Text(statusHeadline(for: active))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                syncDotButton
            }

            VStack(spacing: 6) {
                Group {
                    if isRunning {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            MonolithClockText(seconds: coordinator.elapsedSeconds(at: context.date))
                        }
                    } else {
                        MonolithClockText(seconds: coordinator.elapsedSeconds(at: Date()))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 6)

                if let active {
                    let startStr = UtcTimestamp.localTimeString(active.startedAt, timeZone: .current)
                    Text(active.state == .PAUSED ? "\(startStr) 开始 · 已暂停" : "\(startStr) 开始")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            if let active {
                HStack(spacing: 12) {
                    Button {
                        withAnimation(MonolithMotion.controlSpring(reduceMotion: reduceMotion)) {
                            if active.state == .PAUSED {
                                coordinator.resumeTimer()
                            } else {
                                coordinator.pauseTimer()
                            }
                        }
                    } label: {
                        Text(active.state == .PAUSED ? "继续" : "暂停")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .foregroundStyle(.primary)
                            .background {
                                Capsule()
                                    .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                                    .overlay {
                                        Capsule().strokeBorder(
                                            colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08),
                                            lineWidth: 0.75
                                        )
                                    }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(MonolithPressButtonStyle())
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))

                    Button {
                        let stopMoment = Date()
                        if coordinator.pauseTimer() {
                            summaryEndedAt = stopMoment
                            summaryError = nil
                            showSummarySheet = true
                        }
                    } label: {
                        Text("结束并总结")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .foregroundStyle(colorScheme == .dark ? Color(red: 0.08, green: 0.08, blue: 0.10) : Color.white)
                            .background(
                                Capsule()
                                    .fill(colorScheme == .dark ? Color(red: 0.95, green: 0.95, blue: 0.96) : Color(red: 0.11, green: 0.11, blue: 0.12))
                                    .modifier(ConditionalMatchedGeometry(id: "primaryTimerAction", namespace: timerControlNamespace, enabled: !reduceMotion))
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(MonolithPressButtonStyle())
                }
            } else {
                Button {
                    withAnimation(MonolithMotion.controlSpring(reduceMotion: reduceMotion)) {
                        coordinator.startStopwatch(taskName: coordinator.selectedTaskName)
                    }
                } label: {
                    Text("开始专注")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .foregroundStyle(colorScheme == .dark ? Color(red: 0.08, green: 0.08, blue: 0.10) : Color.white)
                        .background(
                            Capsule()
                                .fill(colorScheme == .dark ? Color(red: 0.95, green: 0.95, blue: 0.96) : Color(red: 0.11, green: 0.11, blue: 0.12))
                                .modifier(ConditionalMatchedGeometry(id: "primaryTimerAction", namespace: timerControlNamespace, enabled: !reduceMotion))
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(MonolithPressButtonStyle())
            }
        }
        .padding(22)
        .monolithGlassCard(cornerRadius: 28)
    }

    private func recentSessionCard(_ session: LocalStudySession) -> some View {
        let taskName = CustomTaskResolver.displayName(topicTag: session.topicTag, subject: session.subject)
        let startStr = UtcTimestamp.formatUtcToLocalTime(session.startedAt)
        let endStr = UtcTimestamp.formatUtcToLocalTime(session.endedAt)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(taskName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(MonolithDurationFormatter.compactChinese(seconds: session.actualSeconds))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(MonolithPalette.accent(for: colorScheme))
            }

            HStack(spacing: 6) {
                Text("\(startStr) – \(endStr)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)

                if let note = session.note, !note.isEmpty {
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.quaternary)
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .monolithGlassCard(cornerRadius: 20)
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

    private func statusDotColor(for active: ActiveTimerState?) -> Color {
        guard let active else { return .secondary.opacity(0.45) }
        return active.state == .PAUSED ? MonolithPalette.warmAmber : MonolithPalette.accent(for: colorScheme)
    }

    private func statusHeadline(for active: ActiveTimerState?) -> String {
        guard let active else { return coordinator.selectedTaskName }
        return CustomTaskResolver.displayName(topicTag: active.topicTag, subject: active.subject)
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
                            .monolithGlassCard(cornerRadius: 18)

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
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}
