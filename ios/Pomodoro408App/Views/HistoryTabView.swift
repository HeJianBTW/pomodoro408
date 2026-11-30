import Pomodoro408Core
import SwiftData
import SwiftUI

struct HistoryTabView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.modelContext) private var modelContext

    @Query(
        filter: #Predicate<LocalStudySession> { $0.deletedAt == nil },
        sort: [SortDescriptor(\LocalStudySession.startedAt, order: .reverse)]
    )
    private var sessions: [LocalStudySession]

    @State private var showManualSheet = false
    @State private var editingSession: LocalStudySession?
    @State private var errorMessage: String?

    private var groupedByDate: [(date: String, items: [LocalStudySession])] {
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
            (date: key, items: buckets[key] ?? [])
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                if groupedByDate.isEmpty {
                    ContentUnavailableView("暂无学习记录", systemImage: "clock", description: Text("开始一个番茄或点击右上角补录"))
                } else {
                    ForEach(groupedByDate, id: \.date) { group in
                        Section(group.date) {
                            ForEach(group.items, id: \.id) { session in
                                Button {
                                    editingSession = session
                                } label: {
                                    sessionRow(session)
                                }
                                .buttonStyle(.plain)
                                .swipeActions(edge: .trailing) {
                                    Button("删除", role: .destructive) {
                                        softDelete(session)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("学习记录")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showManualSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showManualSheet) {
                ManualSessionSheet { subject, minutes, topicTag, note in
                    try createManualSession(subject: subject, minutes: minutes, topicTag: topicTag, note: note)
                }
            }
            .sheet(item: $editingSession) { session in
                EditSessionSheet(session: session) { subject, topicTag, note in
                    try updateSession(session, subject: subject, topicTag: topicTag, note: note)
                }
            }
        }
    }

    private func sessionRow(_ session: LocalStudySession) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(session.subject.shortNameZh)
                        .font(.headline)
                    if let tag = session.topicTag, !tag.isEmpty {
                        Text(tag)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 8) {
                    Text("\(max(1, session.actualSeconds / 60)) 分钟")
                    Text(session.statusRaw)
                    if let note = session.note, !note.isEmpty {
                        Text(note).lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            syncBadge(session.syncState)
        }
    }

    private func syncBadge(_ state: SyncState) -> some View {
        switch state {
        case .SYNCED:
            Image(systemName: "checkmark.icloud")
                .foregroundStyle(.green)
        case .PENDING:
            Image(systemName: "arrow.triangle.2.circlepath.icloud")
                .foregroundStyle(.orange)
        case .FAILED:
            Image(systemName: "exclamationmark.icloud")
                .foregroundStyle(.red)
        }
    }

    private func createManualSession(subject: Subject408, minutes: Int, topicTag: String, note: String) throws {
        let now = Date()
        let seconds = max(1, minutes) * 60
        let started = now.addingTimeInterval(-TimeInterval(seconds))
        let startStr = try UtcTimestamp.format(started)
        let endStr = try UtcTimestamp.format(now)
        let dto = StudySessionDTO(
            id: UUID().uuidString.lowercased(),
            subject: subject,
            topicTag: topicTag.isEmpty ? nil : topicTag,
            taskId: nil,
            mode: .POMODORO,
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
        errorMessage = nil
        coordinator.triggerAutoSync()
    }

    private func updateSession(_ session: LocalStudySession, subject: Subject408, topicTag: String, note: String) throws {
        let nowStr = try UtcTimestamp.format(Date())
        do {
            session.subjectRaw = subject.rawValue
            session.topicTag = topicTag.isEmpty ? nil : topicTag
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
    @State private var subject: Subject408 = .DS
    @State private var minutes: Int = 25
    @State private var topicTag: String = ""
    @State private var note: String = ""
    @State private var validationError: String?

    let onSave: (Subject408, Int, String, String) throws -> Void

    var body: some View {
        NavigationStack {
            Form {
                Picker("科目", selection: $subject) {
                    ForEach(Subject408.allCases) { s in
                        Text(s.displayNameZh).tag(s)
                    }
                }
                Stepper("时长：\(minutes) 分钟", value: $minutes, in: 1...300)
                TextField("知识点标签（可选，≤64字）", text: $topicTag)
                TextField("复盘备注（可选，≤500字）", text: $note)
                if let validationError {
                    Text(validationError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            .navigationTitle("手动补录")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let cleanTag = topicTag.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
                        if cleanTag.unicodeScalars.count > 64 {
                            validationError = "知识点标签不能超过 64 字"
                            return
                        }
                        if cleanNote.unicodeScalars.count > 500 {
                            validationError = "复盘备注不能超过 500 字"
                            return
                        }
                        do {
                            try onSave(subject, minutes, cleanTag, cleanNote)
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
    @State private var subject: Subject408
    @State private var topicTag: String
    @State private var note: String
    @State private var validationError: String?

    let onSave: (Subject408, String, String) throws -> Void

    init(session: LocalStudySession, onSave: @escaping (Subject408, String, String) throws -> Void) {
        _subject = State(initialValue: session.subject)
        _topicTag = State(initialValue: session.topicTag ?? "")
        _note = State(initialValue: session.note ?? "")
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("科目", selection: $subject) {
                    ForEach(Subject408.allCases) { s in
                        Text(s.displayNameZh).tag(s)
                    }
                }
                TextField("知识点标签（≤64字）", text: $topicTag)
                TextField("复盘备注（≤500字）", text: $note)
                if let validationError {
                    Text(validationError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            .navigationTitle("编辑记录")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let cleanTag = topicTag.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
                        if cleanTag.unicodeScalars.count > 64 {
                            validationError = "知识点标签不能超过 64 字"
                            return
                        }
                        if cleanNote.unicodeScalars.count > 500 {
                            validationError = "复盘备注不能超过 500 字"
                            return
                        }
                        do {
                            try onSave(subject, cleanTag, cleanNote)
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
