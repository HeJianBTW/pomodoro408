import Pomodoro408Core
import SwiftData
import SwiftUI

struct HistoryTabView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var historyZoomNamespace

    @Query(
        filter: #Predicate<LocalStudySession> { $0.deletedAt == nil },
        sort: [SortDescriptor(\LocalStudySession.startedAt, order: .reverse)]
    )
    private var sessions: [LocalStudySession]

    @State private var showManualSheet = false
    @State private var editingSession: LocalStudySession?
    @State private var errorMessage: String?

    private var groupedByDate: [(date: String, totalSeconds: Int, items: [LocalStudySession])] {
        let tz = TimeZone.current
        var buckets: [String: [LocalStudySession]] = [:]
        for session in sessions {
            let day: String
            if let date = try? UtcTimestamp.parse(session.startedAt) {
                day = UtcTimestamp.localCalendarDateString(date, timeZone: tz)
            } else {
                day = String(session.startedAt.prefix(10))
            }
            buckets[day, default: []].append(session)
        }
        return buckets.keys.sorted(by: >).map { key in
            let items = buckets[key] ?? []
            let total = items.reduce(0) { $0 + $1.actualSeconds }
            return (date: key, totalSeconds: total, items: items)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                MonolithCanvasBackground()

                if groupedByDate.isEmpty {
                    ContentUnavailableView(
                        "暂无记录",
                        systemImage: "stopwatch",
                        description: Text("去计时页开始一段正计时，或点右上角手动补录")
                    )
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .monolithGlassCard(cornerRadius: 16)
                            }

                            ForEach(groupedByDate, id: \.date) { group in
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Text(group.date)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Text(MonolithDurationFormatter.compactChinese(seconds: group.totalSeconds))
                                            .font(.caption.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 4)

                                    VStack(spacing: 10) {
                                        ForEach(group.items, id: \.id) { session in
                                            Button {
                                                editingSession = session
                                            } label: {
                                                sessionCard(session)
                                            }
                                            .buttonStyle(.plain)
                                            .monolithZoomSource(id: session.id, in: historyZoomNamespace)
                                            .transition(reduceMotion ? .opacity : .scale(scale: 0.96).combined(with: .opacity))
                                            .contextMenu {
                                                Button("编辑") {
                                                    editingSession = session
                                                }
                                                Button("删除", role: .destructive) {
                                                    withAnimation(MonolithMotion.layoutReorder(reduceMotion: reduceMotion)) {
                                                        softDelete(session)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .animation(MonolithMotion.layoutReorder(reduceMotion: reduceMotion), value: sessions.map(\.id))
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                        .padding(.bottom, 28)
                    }
                }
            }
            .navigationTitle("记录")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showManualSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .monolithZoomSource(id: "addManualSession", in: historyZoomNamespace)
                }
            }
            .sheet(isPresented: $showManualSheet) {
                ManualSessionSheet(
                    presetTasks: coordinator.customTasks,
                    defaultTask: coordinator.selectedTaskName
                ) { taskName, minutes, note in
                    try createManualSession(taskName: taskName, minutes: minutes, note: note)
                }
                .monolithZoomSheet(sourceID: "addManualSession", in: historyZoomNamespace)
            }
            .sheet(item: $editingSession) { session in
                EditSessionSheet(
                    session: session,
                    presetTasks: coordinator.customTasks
                ) { taskName, note in
                    try updateSession(session, taskName: taskName, note: note)
                } onDelete: {
                    withAnimation(MonolithMotion.layoutReorder(reduceMotion: reduceMotion)) {
                        softDelete(session)
                    }
                }
                .monolithZoomSheet(sourceID: session.id, in: historyZoomNamespace)
            }
        }
    }

    private func sessionCard(_ session: LocalStudySession) -> some View {
        let taskName = CustomTaskResolver.displayName(topicTag: session.topicTag, subject: session.subject)
        let startStr = UtcTimestamp.formatUtcToLocalTime(session.startedAt)
        let endStr = UtcTimestamp.formatUtcToLocalTime(session.endedAt)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(taskName)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                Text(MonolithDurationFormatter.compactChinese(seconds: session.actualSeconds))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
            }

            HStack(spacing: 8) {
                Text("\(startStr) – \(endStr)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                syncBadge(session.syncState)
            }

            if let note = session.note, !note.isEmpty {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .monolithGlassCard(cornerRadius: 20)
    }

    @ViewBuilder
    private func syncBadge(_ state: SyncState) -> some View {
        switch state {
        case .SYNCED:
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(MonolithPalette.accent(for: colorScheme))
        case .PENDING:
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.caption)
                .foregroundStyle(MonolithPalette.warmAmber)
        case .FAILED:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    private func createManualSession(taskName: String, minutes: Int, note: String) throws {
        let cleanName = taskName.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        let seconds = max(1, minutes) * 60
        let started = now.addingTimeInterval(-TimeInterval(seconds))
        let startStr = try UtcTimestamp.format(started)
        let endStr = try UtcTimestamp.format(now)
        let subject = CustomTaskResolver.inferSubject(for: cleanName)
        let dto = StudySessionDTO(
            id: UUID().uuidString.lowercased(),
            subject: subject,
            topicTag: cleanName.isEmpty ? nil : cleanName,
            taskId: nil,
            mode: .STOPWATCH,
            status: .MANUAL,
            plannedMinutes: 0,
            actualSeconds: seconds,
            startedAt: startStr,
            endedAt: endStr,
            interruptReason: nil,
            note: note.isEmpty ? nil : note,
            source: .IOS,
            createdAt: endStr,
            updatedAt: endStr
        )
        do {
            modelContext.insert(LocalStudySession(dto: dto, localRevision: 1, syncState: .PENDING))
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
        if !cleanName.isEmpty {
            coordinator.addCustomTask(cleanName)
        }
        errorMessage = nil
        coordinator.triggerAutoSync()
    }

    private func updateSession(_ session: LocalStudySession, taskName: String, note: String) throws {
        let cleanName = taskName.trimmingCharacters(in: .whitespacesAndNewlines)
        let originalDisplayName = CustomTaskResolver.displayName(topicTag: session.topicTag, subject: session.subject)
        let nowStr = try UtcTimestamp.format(Date())
        do {
            if cleanName != originalDisplayName {
                let subject = CustomTaskResolver.inferSubject(for: cleanName)
                session.subjectRaw = subject.rawValue
                session.topicTag = cleanName.isEmpty ? nil : cleanName
            }
            session.note = note.isEmpty ? nil : note
            session.updatedAt = nowStr
            session.localRevision += 1
            session.syncState = .PENDING
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
        errorMessage = nil
        coordinator.triggerAutoSync()
    }

    private func softDelete(_ session: LocalStudySession) {
        do {
            let nowStr = try UtcTimestamp.format(Date())
            session.deletedAt = nowStr
            session.updatedAt = nowStr
            session.localRevision += 1
            session.syncState = .PENDING
            try modelContext.save()
            errorMessage = nil
            coordinator.triggerAutoSync()
        } catch {
            modelContext.rollback()
            errorMessage = "删除失败：\(error.localizedDescription)"
        }
    }
}

private struct ManualSessionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let presetTasks: [String]
    @State private var taskName: String
    @State private var minutes: Int = 30
    @State private var note: String = ""
    @State private var validationError: String?

    let onSave: (String, Int, String) throws -> Void

    init(presetTasks: [String], defaultTask: String, onSave: @escaping (String, Int, String) throws -> Void) {
        self.presetTasks = presetTasks
        _taskName = State(initialValue: defaultTask)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("任务名称") {
                    TextField("例如：VibeCoding、阅读", text: $taskName)
                    if !presetTasks.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(presetTasks, id: \.self) { name in
                                    Button(name) {
                                        taskName = name
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }
                Section("时长与总结") {
                    Stepper("时长：\(minutes) 分钟", value: $minutes, in: 1...480)
                    TextField("这段时间做了什么？（可选，≤500字）", text: $note, axis: .vertical)
                        .lineLimit(3...6)
                    if let validationError {
                        Text(validationError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("手动补录")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let cleanName = taskName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
                        if cleanName.isEmpty {
                            validationError = "请输入任务名称"
                            return
                        }
                        if cleanName.unicodeScalars.count > 64 {
                            validationError = "任务名称不能超过 64 字"
                            return
                        }
                        if cleanNote.unicodeScalars.count > 500 {
                            validationError = "总结内容不能超过 500 字"
                            return
                        }
                        do {
                            try onSave(cleanName, minutes, cleanNote)
                            dismiss()
                        } catch {
                            validationError = "保存失败：\(error.localizedDescription)"
                        }
                    }
                }
            }
        }
    }
}

private struct EditSessionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let presetTasks: [String]
    @State private var taskName: String
    @State private var note: String
    @State private var validationError: String?

    let onSave: (String, String) throws -> Void
    let onDelete: () -> Void

    init(
        session: LocalStudySession,
        presetTasks: [String],
        onSave: @escaping (String, String) throws -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.presetTasks = presetTasks
        _taskName = State(initialValue: CustomTaskResolver.displayName(topicTag: session.topicTag, subject: session.subject))
        _note = State(initialValue: session.note ?? "")
        self.onSave = onSave
        self.onDelete = onDelete
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("任务名称") {
                    TextField("任务名称（≤64字）", text: $taskName)
                    if !presetTasks.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(presetTasks, id: \.self) { name in
                                    Button(name) {
                                        taskName = name
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }
                Section("这段时间做了什么") {
                    TextField("总结内容（可选，≤500字）", text: $note, axis: .vertical)
                        .lineLimit(3...6)
                    if let validationError {
                        Text(validationError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                Section {
                    Button("删除这条记录", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
            }
            .navigationTitle("编辑记录")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let cleanName = taskName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
                        if cleanName.isEmpty {
                            validationError = "请输入任务名称"
                            return
                        }
                        if cleanName.unicodeScalars.count > 64 {
                            validationError = "任务名称不能超过 64 字"
                            return
                        }
                        if cleanNote.unicodeScalars.count > 500 {
                            validationError = "总结内容不能超过 500 字"
                            return
                        }
                        do {
                            try onSave(cleanName, cleanNote)
                            dismiss()
                        } catch {
                            validationError = "保存失败：\(error.localizedDescription)"
                        }
                    }
                }
            }
        }
    }
}
