import Pomodoro408Core
import SwiftData
import SwiftUI

struct TasksTabView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.modelContext) private var modelContext

    @Query(filter: #Predicate<LocalStudyTask> { $0.deletedAt == nil })
    private var tasks: [LocalStudyTask]

    @Query(filter: #Predicate<LocalStudySession> { $0.deletedAt == nil })
    private var sessions: [LocalStudySession]

    @State private var selectedSubject: Subject408? = nil
    @State private var showCreateSheet = false
    @State private var editingTask: LocalStudyTask?
    @State private var errorMessage: String?

    private var filteredTasks: [LocalStudyTask] {
        let list = selectedSubject == nil ? tasks : tasks.filter { $0.subject == selectedSubject }
        return list.sorted { a, b in
            switch (a.dueDate, b.dueDate) {
            case let (da?, db?):
                if da != db { return da < db }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                break
            }
            if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
            return a.id < b.id
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterChip(title: "全部", subject: nil)
                        ForEach(Subject408.allCases) { subject in
                            filterChip(title: subject.shortNameZh, subject: subject)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }

                List {
                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                    }
                    if filteredTasks.isEmpty {
                        ContentUnavailableView("暂无备考任务", systemImage: "checklist", description: Text("点击右上角添加 408 复习任务"))
                    } else {
                        let sessionDTOs = sessions.map { $0.toDTO() }
                        ForEach(filteredTasks, id: \.id) { task in
                            let completed = LocalStatsCalculator.completedPomodoros(for: task.toDTO(), sessions: sessionDTOs)
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(task.title)
                                            .font(.headline)
                                            .strikethrough(task.status == .DONE)
                                        Text(task.subject.shortNameZh)
                                            .font(.caption)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(.secondary.opacity(0.15), in: Capsule())
                                    }
                                    HStack(spacing: 10) {
                                        Text("番茄：\(completed) / \(task.estimatedPomodoros)")
                                        if let due = task.dueDate, !due.isEmpty {
                                            Text("截止：\(due)")
                                        }
                                        Text(task.statusRaw)
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if task.status != .DONE {
                                    Button("专注") {
                                        coordinator.startQuickFocus(for: task)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                editingTask = task
                            }
                            .swipeActions(edge: .trailing) {
                                Button("删除", role: .destructive) {
                                    softDelete(task)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("备考任务")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showCreateSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showCreateSheet) {
                TaskEditorSheet(task: nil) { title, subject, tag, status, estimated, dueDate, note in
                    try createTask(title: title, subject: subject, tag: tag, status: status, estimated: estimated, dueDate: dueDate, note: note)
                }
            }
            .sheet(item: $editingTask) { task in
                TaskEditorSheet(task: task) { title, subject, tag, status, estimated, dueDate, note in
                    try updateTask(task, title: title, subject: subject, tag: tag, status: status, estimated: estimated, dueDate: dueDate, note: note)
                }
            }
        }
    }

    private func filterChip(title: String, subject: Subject408?) -> some View {
        Button(title) {
            selectedSubject = subject
        }
        .buttonStyle(.bordered)
        .tint(selectedSubject == subject ? .accentColor : .secondary)
    }

    private func createTask(
        title: String,
        subject: Subject408,
        tag: String,
        status: TaskStatus,
        estimated: Int,
        dueDate: String,
        note: String
    ) throws {
        let nowStr = try UtcTimestamp.format(Date())
        let dto = StudyTaskDTO(
            id: UUID().uuidString.lowercased(),
            title: title,
            subject: subject,
            topicTag: tag.isEmpty ? nil : tag,
            status: status,
            estimatedPomodoros: estimated,
            manualPomodoroAdjustment: 0,
            dueDate: dueDate.isEmpty ? nil : dueDate,
            note: note.isEmpty ? nil : note,
            createdAt: nowStr,
            updatedAt: nowStr
        )
        do {
            modelContext.insert(LocalStudyTask(dto: dto, localRevision: 1, syncState: .PENDING))
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
        errorMessage = nil
        coordinator.triggerAutoSync()
    }

    private func updateTask(
        _ task: LocalStudyTask,
        title: String,
        subject: Subject408,
        tag: String,
        status: TaskStatus,
        estimated: Int,
        dueDate: String,
        note: String
    ) throws {
        let nowStr = try UtcTimestamp.format(Date())
        do {
            task.title = title
            task.subjectRaw = subject.rawValue
            task.topicTag = tag.isEmpty ? nil : tag
            task.statusRaw = status.rawValue
            task.estimatedPomodoros = estimated
            task.dueDate = dueDate.isEmpty ? nil : dueDate
            task.note = note.isEmpty ? nil : note
            task.updatedAt = nowStr
            task.localRevision += 1
            task.syncState = .PENDING
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
        errorMessage = nil
        coordinator.triggerAutoSync()
    }

    private func softDelete(_ task: LocalStudyTask) {
        do {
            let nowStr = try UtcTimestamp.format(Date())
            task.deletedAt = nowStr
            task.updatedAt = nowStr
            task.localRevision += 1
            task.syncState = .PENDING
            try modelContext.save()
            errorMessage = nil
            coordinator.triggerAutoSync()
        } catch {
            modelContext.rollback()
            errorMessage = "删除任务失败：\(error.localizedDescription)"
        }
    }
}

private struct TaskEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var subject: Subject408
    @State private var topicTag: String
    @State private var status: TaskStatus
    @State private var estimatedPomodoros: Int
    @State private var dueDate: String
    @State private var note: String
    @State private var validationError: String?

    let isNew: Bool
    let onSave: (String, Subject408, String, TaskStatus, Int, String, String) throws -> Void

    init(
        task: LocalStudyTask?,
        onSave: @escaping (String, Subject408, String, TaskStatus, Int, String, String) throws -> Void
    ) {
        self.isNew = (task == nil)
        _title = State(initialValue: task?.title ?? "")
        _subject = State(initialValue: task?.subject ?? .DS)
        _topicTag = State(initialValue: task?.topicTag ?? "")
        _status = State(initialValue: task?.status ?? .TODO)
        _estimatedPomodoros = State(initialValue: task?.estimatedPomodoros ?? 2)
        _dueDate = State(initialValue: task?.dueDate ?? "")
        _note = State(initialValue: task?.note ?? "")
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("任务名称（1~120字）", text: $title)
                Picker("科目", selection: $subject) {
                    ForEach(Subject408.allCases) { s in
                        Text(s.displayNameZh).tag(s)
                    }
                }
                Picker("状态", selection: $status) {
                    Text("待办").tag(TaskStatus.TODO)
                    Text("进行中").tag(TaskStatus.IN_PROGRESS)
                    Text("已完成").tag(TaskStatus.DONE)
                }
                Stepper("预计番茄数：\(estimatedPomodoros)", value: $estimatedPomodoros, in: 0...100)
                TextField("章节/知识点标签（可选，≤64字）", text: $topicTag)
                TextField("截止日期 yyyy-MM-dd（可选）", text: $dueDate)
                TextField("备注（可选，≤500字）", text: $note)
                if let validationError {
                    Text(validationError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            .navigationTitle(isNew ? "新建任务" : "编辑任务")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanTag = topicTag.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanDue = dueDate.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)

                        if cleanTitle.isEmpty || cleanTitle.unicodeScalars.count > 120 {
                            validationError = "任务名称长度需在 1~120 字之间"
                            return
                        }
                        if cleanTag.unicodeScalars.count > 64 {
                            validationError = "知识点标签不能超过 64 字"
                            return
                        }
                        if !cleanDue.isEmpty && UtcTimestamp.parseCalendarDayNumber(cleanDue) == nil {
                            validationError = "截止日期必须为合法日历日期 yyyy-MM-dd"
                            return
                        }
                        if cleanNote.unicodeScalars.count > 500 {
                            validationError = "备注不能超过 500 字"
                            return
                        }
                        do {
                            try onSave(cleanTitle, subject, cleanTag, status, estimatedPomodoros, cleanDue, cleanNote)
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
