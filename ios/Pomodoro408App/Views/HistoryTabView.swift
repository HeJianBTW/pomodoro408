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
    @State private var selectedDay: String?
    @State private var calendarAnchorDate: Date = Date()
    @State private var isMonthExpanded = false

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
        let allGroups = groupedByDate
        let activeDays = Set(allGroups.map(\.date))
        let groups = selectedDay.map { day in allGroups.filter { $0.date == day } } ?? allGroups

        NavigationStack {
            ZStack {
                MonolithCanvasBackground()

                if allGroups.isEmpty {
                    VStack(spacing: 12) {
                        SumiCharacterView(mood: .sleeping, size: 84)
                        Text("暂无记录")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text("去计时页开始一段正计时，或点右上角手动补录")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 36)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            HistoryCalendarStrip(
                                anchorDate: $calendarAnchorDate,
                                selectedDay: $selectedDay,
                                isMonthExpanded: $isMonthExpanded,
                                activeDays: activeDays,
                                reduceMotion: reduceMotion
                            )

                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .monolithGlassCard(cornerRadius: 16)
                            }

                            if groups.isEmpty, let selectedDay {
                                VStack(spacing: 10) {
                                    SumiCharacterView(mood: .resting, size: 58)
                                    Text("\(selectedDay) 暂无专注记录")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    Button("查看全部记录") {
                                        withAnimation(MonolithMotion.layoutReorder(reduceMotion: reduceMotion)) {
                                            self.selectedDay = nil
                                        }
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(MonolithPalette.accent(for: colorScheme))
                                    .buttonStyle(.plain)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 36)
                            }

                            ForEach(groups, id: \.date) { group in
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
            .onChange(of: sessions.isEmpty) { _, isEmpty in
                if isEmpty {
                    selectedDay = nil
                }
            }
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
                    TextField("这段时间做了什么？（可选）", text: $note, axis: .vertical)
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
                    TextField("总结内容（可选）", text: $note, axis: .vertical)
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

private struct HistoryCalendarStrip: View {
    @Environment(\.colorScheme) private var colorScheme

    @Binding var anchorDate: Date
    @Binding var selectedDay: String?
    @Binding var isMonthExpanded: Bool
    let activeDays: Set<String>
    let reduceMotion: Bool

    private let weekdays = ["一", "二", "三", "四", "五", "六", "日"]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        cal.firstWeekday = 2 // Monday
        return cal
    }

    private var todayKey: String {
        UtcTimestamp.localCalendarDateString(Date(), timeZone: .current)
    }

    private var monthTitle: String {
        let comps = calendar.dateComponents([.year, .month], from: anchorDate)
        return "\(comps.year ?? 2026)年\(comps.month ?? 1)月"
    }

    private struct DayCell: Identifiable {
        let id: String
        let date: Date?
        let dayKey: String?
        let dayNumber: Int?
    }

    private var cells: [DayCell] {
        let tz = TimeZone.current
        if !isMonthExpanded {
            guard let weekInterval = calendar.dateInterval(of: .weekOfYear, for: anchorDate) else { return [] }
            return (0..<7).compactMap { offset in
                guard let d = calendar.date(byAdding: .day, value: offset, to: weekInterval.start) else { return nil }
                let key = UtcTimestamp.localCalendarDateString(d, timeZone: tz)
                let num = calendar.component(.day, from: d)
                return DayCell(id: key, date: d, dayKey: key, dayNumber: num)
            }
        } else {
            guard let monthInterval = calendar.dateInterval(of: .month, for: anchorDate),
                  let dayRange = calendar.range(of: .day, in: .month, for: anchorDate) else { return [] }
            let firstWeekday = calendar.component(.weekday, from: monthInterval.start)
            // Monday = 2 -> leading blanks 0; Sunday = 1 -> leading blanks 6
            let leadingBlanks = (firstWeekday + 5) % 7
            var list: [DayCell] = (0..<leadingBlanks).map { DayCell(id: "blank-\($0)", date: nil, dayKey: nil, dayNumber: nil) }
            for day in dayRange {
                if let d = calendar.date(byAdding: .day, value: day - 1, to: monthInterval.start) {
                    let key = UtcTimestamp.localCalendarDateString(d, timeZone: tz)
                    list.append(DayCell(id: key, date: d, dayKey: key, dayNumber: day))
                }
            }
            return list
        }
    }

    var body: some View {
        let accent = MonolithPalette.accent(for: colorScheme)

        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text(monthTitle)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)

                HStack(spacing: 4) {
                    Button { stepCalendar(-1) } label: {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button { stepCalendar(1) } label: {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 4)

                if selectedDay != nil {
                    Button("全部") {
                        withAnimation(MonolithMotion.layoutReorder(reduceMotion: reduceMotion)) {
                            selectedDay = nil
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .buttonStyle(.plain)
                }

                Button(isMonthExpanded ? "收起" : "月历") {
                    let applyToggle = {
                        let willExpand = !isMonthExpanded
                        if !willExpand, let selectedDay, let selectedDate = dateForDayKey(selectedDay) {
                            anchorDate = selectedDate
                        }
                        isMonthExpanded = willExpand
                    }
                    if reduceMotion {
                        applyToggle()
                    } else {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.90)) {
                            applyToggle()
                        }
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(weekdays, id: \.self) { label in
                    Text(label)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                }

                ForEach(cells) { cell in
                    if let key = cell.dayKey, let num = cell.dayNumber {
                        let isSelected = selectedDay == key
                        let isToday = todayKey == key
                        let hasRecords = activeDays.contains(key)

                        Button {
                            withAnimation(MonolithMotion.layoutReorder(reduceMotion: reduceMotion)) {
                                selectedDay = isSelected ? nil : key
                            }
                        } label: {
                            VStack(spacing: 3) {
                                Text("\(num)")
                                    .font(.caption.weight(isSelected || isToday ? .semibold : .regular).monospacedDigit())
                                    .foregroundStyle(
                                        isSelected
                                            ? (colorScheme == .dark ? MonolithPalette.graphiteCanvas : .white)
                                            : (isToday ? accent : (hasRecords ? .primary : .secondary))
                                    )
                                    .frame(width: 30, height: 30)
                                    .background {
                                        if isSelected {
                                            Circle().fill(accent)
                                        } else if isToday {
                                            Circle().fill(accent.opacity(colorScheme == .dark ? 0.16 : 0.12))
                                        }
                                    }

                                Circle()
                                    .fill(hasRecords ? (isSelected ? accent : accent.opacity(0.75)) : .clear)
                                    .frame(width: 4, height: 4)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Color.clear.frame(height: 37)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .monolithGlassCard(cornerRadius: 20)
    }

    private func stepCalendar(_ delta: Int) {
        let component: Calendar.Component = isMonthExpanded ? .month : .weekOfYear
        guard let next = calendar.date(byAdding: component, value: delta, to: anchorDate) else { return }
        let visibleKeys = visibleDayKeys(for: next, expanded: isMonthExpanded)
        let applyStep = {
            anchorDate = next
            if let selectedDay, !visibleKeys.contains(selectedDay) {
                self.selectedDay = nil
            }
        }
        if reduceMotion {
            applyStep()
        } else {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                applyStep()
            }
        }
    }

    private func dateForDayKey(_ key: String) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]) else { return nil }
        return calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))
    }

    private func visibleDayKeys(for anchor: Date, expanded: Bool) -> Set<String> {
        let cal = calendar
        let tz = TimeZone.current
        if expanded {
            let comps = cal.dateComponents([.year, .month], from: anchor)
            guard let firstOfMonth = cal.date(from: comps),
                  let dayRange = cal.range(of: .day, in: .month, for: firstOfMonth) else { return [] }
            var keys = Set<String>()
            for day in dayRange {
                if let date = cal.date(byAdding: .day, value: day - 1, to: firstOfMonth) {
                    keys.insert(UtcTimestamp.localCalendarDateString(date, timeZone: tz))
                }
            }
            return keys
        } else {
            let weekday = cal.component(.weekday, from: anchor)
            let daysSinceMonday = (weekday + 5) % 7
            guard let monday = cal.date(byAdding: .day, value: -daysSinceMonday, to: cal.startOfDay(for: anchor)) else {
                return []
            }
            var keys = Set<String>()
            for offset in 0..<7 {
                if let date = cal.date(byAdding: .day, value: offset, to: monday) {
                    keys.insert(UtcTimestamp.localCalendarDateString(date, timeZone: tz))
                }
            }
            return keys
        }
    }
}
