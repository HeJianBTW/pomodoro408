import Pomodoro408Core
import SwiftData
import SwiftUI

private enum HistoryStatsPeriod: String, CaseIterable, Identifiable {
    case week = "周"
    case month = "月"
    case year = "年"

    var id: String { rawValue }
}

private struct ChartBucket: Identifiable, Equatable {
    let id: String
    let axisLabel: String?
    let detailLabel: String
    let totalSeconds: Int
    let isCurrent: Bool
}

private struct TaskBreakdownItem: Identifiable, Equatable {
    let id: String
    let name: String
    let seconds: Int
    let count: Int
    let share: Double
}

private struct SessionDayGroup: Identifiable {
    let id: String
    let dateKey: String
    let displayTitle: String
    let totalSeconds: Int
    let items: [LocalStudySession]
}

private struct HistoryPeriodSnapshot {
    let periodTitle: String
    let eyebrowTitle: String
    let isCurrentPeriod: Bool
    let buckets: [ChartBucket]
    let activeTotalSeconds: Int
    let periodTotalSeconds: Int
    let activeSessionCount: Int
    let activeDayCount: Int
    let currentStreakDays: Int
    let taskBreakdown: [TaskBreakdownItem]
    let dayGroups: [SessionDayGroup]
    let selectedBucket: ChartBucket?
    let resetFilterLabel: String
}

struct HistoryTabView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var historyZoomNamespace
    @Namespace private var periodPillNamespace

    @Query(
        filter: #Predicate<LocalStudySession> { $0.deletedAt == nil },
        sort: [SortDescriptor(\LocalStudySession.startedAt, order: .reverse)]
    )
    private var sessions: [LocalStudySession]

    @State private var showManualSheet = false
    @State private var editingSession: LocalStudySession?
    @State private var errorMessage: String?
    @State private var period: HistoryStatsPeriod = .week
    @State private var anchorDate: Date = Date()
    @State private var selectedBucketId: String?
    @State private var showAllTasks = false

    private var gregorianCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        cal.firstWeekday = 2 // Monday
        return cal
    }

    var body: some View {
        let snapshot = buildSnapshot()

        NavigationStack {
            ZStack {
                MonolithCanvasBackground()

                if sessions.isEmpty {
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
                        LazyVStack(alignment: .leading, spacing: 16) {
                            periodSegmentedControl

                            statsSummaryAndChartCard(snapshot: snapshot)

                            if !snapshot.taskBreakdown.isEmpty {
                                taskBreakdownCard(snapshot: snapshot)
                            }

                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .monolithGlassCard(cornerRadius: 16)
                            }

                            sessionListHeader(snapshot: snapshot)

                            if snapshot.dayGroups.isEmpty {
                                filteredEmptyState(snapshot: snapshot)
                            } else {
                                ForEach(snapshot.dayGroups) { group in
                                    Section {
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
                                    } header: {
                                        HStack {
                                            Text(group.displayTitle)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                            Spacer()
                                            Text(MonolithDurationFormatter.compactChinese(seconds: group.totalSeconds))
                                                .font(.caption.weight(.semibold).monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                        .padding(.horizontal, 4)
                                        .padding(.top, 4)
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
                    selectedBucketId = nil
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

    // MARK: - Top Period Switcher

    private var periodSegmentedControl: some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        return HStack(spacing: 4) {
            ForEach(HistoryStatsPeriod.allCases) { item in
                let isSelected = period == item
                Button {
                    guard period != item else { return }
                    let apply = {
                        period = item
                        selectedBucketId = nil
                        showAllTasks = false
                    }
                    if reduceMotion {
                        withAnimation(.easeInOut(duration: 0.15), apply)
                    } else {
                        withAnimation(MonolithMotion.pillSpring(reduceMotion: false), apply)
                    }
                } label: {
                    Text(item.rawValue)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(
                            isSelected
                                ? (colorScheme == .dark ? MonolithPalette.graphiteCanvas : .white)
                                : .secondary
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(accent)
                                    .matchedGeometryEffect(id: "historyPeriodPill", in: periodPillNamespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(
            Capsule()
                .fill(colorScheme == .dark ? MonolithPalette.graphiteCard : Color(uiColor: .secondarySystemGroupedBackground))
        )
        .overlay(
            Capsule().strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), lineWidth: max(0.5, 1 / displayScale))
        )
    }

    // MARK: - Summary + Interactive Bar Chart Card

    private func statsSummaryAndChartCard(snapshot: HistoryPeriodSnapshot) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        let maxSeconds = snapshot.buckets.map(\.totalSeconds).max() ?? 0

        return VStack(alignment: .leading, spacing: 16) {
            // Period navigation row
            HStack(spacing: 8) {
                Text(snapshot.periodTitle)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)

                HStack(spacing: 2) {
                    Button { stepPeriod(-1) } label: {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("上一周期")

                    Button { stepPeriod(1) } label: {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(snapshot.isCurrentPeriod ? Color.secondary.opacity(0.35) : .secondary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(snapshot.isCurrentPeriod)
                    .accessibilityLabel("下一周期")
                }

                Spacer(minLength: 4)

                if snapshot.selectedBucket != nil {
                    Button(snapshot.resetFilterLabel) {
                        withAnimation(MonolithMotion.layoutReorder(reduceMotion: reduceMotion)) {
                            selectedBucketId = nil
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(accent.opacity(colorScheme == .dark ? 0.16 : 0.12)))
                    .buttonStyle(.plain)
                } else if !snapshot.isCurrentPeriod {
                    Button("回到当前") {
                        let apply = {
                            anchorDate = Date()
                            selectedBucketId = nil
                        }
                        if reduceMotion {
                            withAnimation(.easeInOut(duration: 0.15), apply)
                        } else {
                            withAnimation(MonolithMotion.layoutReorder(reduceMotion: false), apply)
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .buttonStyle(.plain)
                }
            }

            // Hero total duration
            VStack(alignment: .leading, spacing: 6) {
                Text(snapshot.eyebrowTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Text(Self.formatHeroDuration(seconds: snapshot.activeTotalSeconds))
                    .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
                    .contentTransition(.numericText())

                // Quiet sub-metrics row
                HStack(spacing: 6) {
                    Text("\(snapshot.activeSessionCount) 次专注")
                    if let selected = snapshot.selectedBucket, snapshot.periodTotalSeconds > 0 {
                        Text("·")
                        let pct = Int((Double(selected.totalSeconds) / Double(snapshot.periodTotalSeconds) * 100).rounded())
                        Text("占本\(period.rawValue) \(pct)%")
                    } else if snapshot.activeDayCount > 0 {
                        Text("·")
                        Text("活跃 \(snapshot.activeDayCount) 天")
                        if snapshot.activeDayCount >= 2 {
                            Text("·")
                            Text("日均 \(MonolithDurationFormatter.compactChinese(seconds: snapshot.activeTotalSeconds / snapshot.activeDayCount))")
                        }
                    }
                    if snapshot.selectedBucket == nil, snapshot.currentStreakDays > 0 {
                        Text("·")
                        Text("连续 \(snapshot.currentStreakDays) 天")
                            .foregroundStyle(accent)
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }

            // Interactive Bar Chart
            HistoryInteractiveBarChart(
                buckets: snapshot.buckets,
                maxSeconds: maxSeconds,
                selectedBucketId: selectedBucketId,
                isCompactDensity: period == .month,
                accent: accent,
                reduceMotion: reduceMotion
            ) { tappedId in
                let apply = {
                    if selectedBucketId == tappedId {
                        selectedBucketId = nil
                    } else {
                        selectedBucketId = tappedId
                    }
                }
                if reduceMotion {
                    withAnimation(.easeInOut(duration: 0.15), apply)
                } else {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.84), apply)
                }
            }
        }
        .padding(18)
        .monolithGlassCard(cornerRadius: 24)
    }

    // MARK: - Task / Subject Duration Breakdown Card

    private func taskBreakdownCard(snapshot: HistoryPeriodSnapshot) -> some View {
        let visibleTasks = showAllTasks
            ? snapshot.taskBreakdown
            : Array(snapshot.taskBreakdown.prefix(5))
        let palette = taskBarPalette

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("时间去向")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("\(snapshot.taskBreakdown.count) 项")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            // Proportional stacked capsule bar
            GeometryReader { geo in
                let totalWidth = max(1, geo.size.width)
                let spacing: CGFloat = snapshot.taskBreakdown.count > 1 ? 2 : 0
                let usableWidth = max(1, totalWidth - spacing * CGFloat(max(0, min(snapshot.taskBreakdown.count, 6) - 1)))
                HStack(spacing: spacing) {
                    ForEach(Array(snapshot.taskBreakdown.prefix(6).enumerated()), id: \.element.id) { index, item in
                        let w = max(4, usableWidth * CGFloat(item.share))
                        Capsule()
                            .fill(palette[index % palette.count])
                            .frame(width: w, height: 8)
                    }
                }
            }
            .frame(height: 8)

            VStack(spacing: 10) {
                ForEach(Array(visibleTasks.enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(palette[index % palette.count])
                            .frame(width: 8, height: 8)

                        Text(item.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Spacer(minLength: 8)

                        Text(MonolithDurationFormatter.compactChinese(seconds: item.seconds))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)

                        Text("\(Int((item.share * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }
                }
            }

            if snapshot.taskBreakdown.count > 5 {
                Button(showAllTasks ? "收起" : "展开全部 \(snapshot.taskBreakdown.count) 项") {
                    withAnimation(MonolithMotion.layoutReorder(reduceMotion: reduceMotion)) {
                        showAllTasks.toggle()
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(MonolithPalette.accent(for: colorScheme))
                .frame(maxWidth: .infinity, alignment: .center)
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .monolithGlassCard(cornerRadius: 22)
    }

    private var taskBarPalette: [Color] {
        let accent = MonolithPalette.accent(for: colorScheme)
        if colorScheme == .dark {
            return [
                accent,
                Color(red: 132.0 / 255.0, green: 196.0 / 255.0, blue: 174.0 / 255.0), // soft mint
                MonolithPalette.warmAmber,
                Color(red: 162.0 / 255.0, green: 166.0 / 255.0, blue: 196.0 / 255.0), // muted slate lavender
                Color(red: 138.0 / 255.0, green: 152.0 / 255.0, blue: 168.0 / 255.0), // cool slate
                Color.white.opacity(0.28)
            ]
        } else {
            return [
                accent,
                Color(red: 74.0 / 255.0, green: 148.0 / 255.0, blue: 124.0 / 255.0), // calm mint
                Color(red: 196.0 / 255.0, green: 142.0 / 255.0, blue: 82.0 / 255.0),  // warm ochre
                Color(red: 118.0 / 255.0, green: 122.0 / 255.0, blue: 158.0 / 255.0), // slate lavender
                Color(red: 120.0 / 255.0, green: 134.0 / 255.0, blue: 148.0 / 255.0), // cool gray-blue
                Color.black.opacity(0.18)
            ]
        }
    }

    // MARK: - Session List Header & Empty State

    private func sessionListHeader(snapshot: HistoryPeriodSnapshot) -> some View {
        HStack {
            if let bucket = snapshot.selectedBucket {
                Text("\(bucket.detailLabel) 明细")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            } else {
                Text("专注明细")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            Spacer()
            Text("\(snapshot.activeSessionCount) 条")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }

    private func filteredEmptyState(snapshot: HistoryPeriodSnapshot) -> some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        return VStack(spacing: 10) {
            SumiCharacterView(mood: .resting, size: 58)
            if let bucket = snapshot.selectedBucket {
                Text("\(bucket.detailLabel) 暂无专注记录")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button(snapshot.resetFilterLabel) {
                    withAnimation(MonolithMotion.layoutReorder(reduceMotion: reduceMotion)) {
                        selectedBucketId = nil
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent)
                .buttonStyle(.plain)
            } else {
                Text("\(snapshot.periodTitle) 暂无专注记录")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if !snapshot.isCurrentPeriod {
                    Button("回到当前") {
                        withAnimation(MonolithMotion.layoutReorder(reduceMotion: reduceMotion)) {
                            anchorDate = Date()
                            selectedBucketId = nil
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    // MARK: - Session Row Card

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

    // MARK: - Snapshot Aggregation

    private func stepPeriod(_ delta: Int) {
        let cal = gregorianCalendar
        let component: Calendar.Component = switch period {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
        guard let next = cal.date(byAdding: component, value: delta, to: anchorDate) else { return }
        let apply = {
            anchorDate = next
            selectedBucketId = nil
        }
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.15), apply)
        } else {
            withAnimation(MonolithMotion.layoutReorder(reduceMotion: false), apply)
        }
    }

    private func buildSnapshot() -> HistoryPeriodSnapshot {
        let cal = gregorianCalendar
        let tz = TimeZone.current
        let now = Date()
        let todayKey = UtcTimestamp.localCalendarDateString(now, timeZone: tz)
        let currentMonthKey = String(todayKey.prefix(7))

        // Single pass: extract dayKey for every session & compute global active day set for streak
        var sessionEntries: [(session: LocalStudySession, dayKey: String, monthKey: String)] = []
        sessionEntries.reserveCapacity(sessions.count)
        var allActiveDays = Set<String>()

        for session in sessions {
            let dayKey: String
            if let date = try? UtcTimestamp.parse(session.startedAt) {
                dayKey = UtcTimestamp.localCalendarDateString(date, timeZone: tz)
            } else {
                dayKey = String(session.startedAt.prefix(10))
            }
            if session.actualSeconds > 0 {
                allActiveDays.insert(dayKey)
            }
            sessionEntries.append((session, dayKey, String(dayKey.prefix(7))))
        }

        let currentStreak = computeStreakDays(activeDays: allActiveDays, now: now, cal: cal, tz: tz)

        // Build period bounds, buckets, and period labels
        let periodTitle: String
        let baseEyebrow: String
        let isCurrentPeriod: Bool
        let resetFilterLabel: String
        var bucketOrder: [String] = []
        var bucketMeta: [String: (axisLabel: String?, detailLabel: String, isCurrent: Bool)] = [:]
        var bucketSeconds: [String: Int] = [:]

        switch period {
        case .week:
            let weekday = cal.component(.weekday, from: anchorDate)
            let daysSinceMonday = (weekday + 5) % 7
            let monday = cal.date(byAdding: .day, value: -daysSinceMonday, to: cal.startOfDay(for: anchorDate)) ?? cal.startOfDay(for: anchorDate)
            let sunday = cal.date(byAdding: .day, value: 6, to: monday) ?? monday
            let weekdayLabels = ["一", "二", "三", "四", "五", "六", "日"]

            var containsToday = false
            for offset in 0..<7 {
                guard let dayDate = cal.date(byAdding: .day, value: offset, to: monday) else { continue }
                let key = UtcTimestamp.localCalendarDateString(dayDate, timeZone: tz)
                let comps = cal.dateComponents([.month, .day], from: dayDate)
                let detail = "\(comps.month ?? 1)月\(comps.day ?? 1)日"
                let isToday = (key == todayKey)
                if isToday { containsToday = true }
                bucketOrder.append(key)
                bucketMeta[key] = (weekdayLabels[offset], detail, isToday)
                bucketSeconds[key] = 0
            }

            isCurrentPeriod = containsToday
            let mStart = cal.dateComponents([.month, .day], from: monday)
            let mEnd = cal.dateComponents([.month, .day], from: sunday)
            let rangeText = String(format: "%02d/%02d – %02d/%02d", mStart.month ?? 1, mStart.day ?? 1, mEnd.month ?? 1, mEnd.day ?? 1)
            periodTitle = containsToday ? "本周 · \(rangeText)" : rangeText
            baseEyebrow = containsToday ? "本周专注" : "该周专注"
            resetFilterLabel = "查看整周"

        case .month:
            let comps = cal.dateComponents([.year, .month], from: anchorDate)
            let year = comps.year ?? 2026
            let month = comps.month ?? 1
            let firstOfMonth = cal.date(from: DateComponents(year: year, month: month, day: 1)) ?? anchorDate
            let dayCount = cal.range(of: .day, in: .month, for: firstOfMonth)?.count ?? 30
            let monthKey = String(format: "%04d-%02d", year, month)
            isCurrentPeriod = (monthKey == currentMonthKey)

            for day in 1...dayCount {
                guard let dayDate = cal.date(byAdding: .day, value: day - 1, to: firstOfMonth) else { continue }
                let key = UtcTimestamp.localCalendarDateString(dayDate, timeZone: tz)
                let axisLabel: String? = (day == 1 || day == 10 || day == 20 || day == dayCount) ? "\(day)" : nil
                let detail = "\(month)月\(day)日"
                bucketOrder.append(key)
                bucketMeta[key] = (axisLabel, detail, key == todayKey)
                bucketSeconds[key] = 0
            }

            periodTitle = "\(year)年\(month)月"
            baseEyebrow = isCurrentPeriod ? "本月专注" : "\(month)月专注"
            resetFilterLabel = "查看整月"

        case .year:
            let year = cal.component(.year, from: anchorDate)
            let currentYear = cal.component(.year, from: now)
            isCurrentPeriod = (year == currentYear)

            for month in 1...12 {
                let key = String(format: "%04d-%02d", year, month)
                bucketOrder.append(key)
                bucketMeta[key] = ("\(month)", "\(year)年\(month)月", key == currentMonthKey)
                bucketSeconds[key] = 0
            }

            periodTitle = "\(year)年"
            baseEyebrow = isCurrentPeriod ? "今年专注" : "\(year)年专注"
            resetFilterLabel = "查看全年"
        }

        let bucketKeySet = Set(bucketOrder)
        let effectiveSelectedId: String? = selectedBucketId.flatMap { bucketKeySet.contains($0) ? $0 : nil }

        // Filter sessions into period & active selection
        var periodEntries: [(session: LocalStudySession, dayKey: String, monthKey: String)] = []
        var periodTotalSeconds = 0

        for entry in sessionEntries {
            let bucketKey = (period == .year) ? entry.monthKey : entry.dayKey
            guard bucketKeySet.contains(bucketKey) else { continue }
            periodEntries.append(entry)
            periodTotalSeconds += entry.session.actualSeconds
            bucketSeconds[bucketKey, default: 0] += entry.session.actualSeconds
        }

        let buckets: [ChartBucket] = bucketOrder.map { key in
            let meta = bucketMeta[key]!
            return ChartBucket(
                id: key,
                axisLabel: meta.axisLabel,
                detailLabel: meta.detailLabel,
                totalSeconds: bucketSeconds[key] ?? 0,
                isCurrent: meta.isCurrent
            )
        }

        let selectedBucket = effectiveSelectedId.flatMap { id in buckets.first { $0.id == id } }

        let activeEntries: [(session: LocalStudySession, dayKey: String, monthKey: String)]
        if let selectedId = effectiveSelectedId {
            activeEntries = periodEntries.filter { entry in
                let bucketKey = (period == .year) ? entry.monthKey : entry.dayKey
                return bucketKey == selectedId
            }
        } else {
            activeEntries = periodEntries
        }

        var activeTotalSeconds = 0
        var activeDaysInScope = Set<String>()
        var taskBuckets: [String: (seconds: Int, count: Int)] = [:]
        var dayMap: [String: [LocalStudySession]] = [:]

        for entry in activeEntries {
            let sec = entry.session.actualSeconds
            activeTotalSeconds += sec
            if sec > 0 {
                activeDaysInScope.insert(entry.dayKey)
            }
            let taskName = CustomTaskResolver.displayName(topicTag: entry.session.topicTag, subject: entry.session.subject)
            var tb = taskBuckets[taskName] ?? (0, 0)
            tb.seconds += sec
            tb.count += 1
            taskBuckets[taskName] = tb

            dayMap[entry.dayKey, default: []].append(entry.session)
        }

        let taskBreakdown = taskBuckets
            .map { name, data -> TaskBreakdownItem in
                let share = activeTotalSeconds == 0 ? 0.0 : Double(data.seconds) / Double(activeTotalSeconds)
                return TaskBreakdownItem(id: name, name: name, seconds: data.seconds, count: data.count, share: share)
            }
            .sorted { lhs, rhs in
                if lhs.seconds != rhs.seconds { return lhs.seconds > rhs.seconds }
                return lhs.name < rhs.name
            }

        let dayGroups = dayMap.keys.sorted(by: >).map { key -> SessionDayGroup in
            let items = dayMap[key] ?? []
            let total = items.reduce(0) { $0 + $1.actualSeconds }
            return SessionDayGroup(
                id: key,
                dateKey: key,
                displayTitle: formatDayGroupTitle(dayKey: key, todayKey: todayKey, cal: cal),
                totalSeconds: total,
                items: items
            )
        }

        let eyebrowTitle = selectedBucket.map { "\($0.detailLabel)专注" } ?? baseEyebrow

        return HistoryPeriodSnapshot(
            periodTitle: periodTitle,
            eyebrowTitle: eyebrowTitle,
            isCurrentPeriod: isCurrentPeriod,
            buckets: buckets,
            activeTotalSeconds: activeTotalSeconds,
            periodTotalSeconds: periodTotalSeconds,
            activeSessionCount: activeEntries.count,
            activeDayCount: activeDaysInScope.count,
            currentStreakDays: currentStreak,
            taskBreakdown: taskBreakdown,
            dayGroups: dayGroups,
            selectedBucket: selectedBucket,
            resetFilterLabel: resetFilterLabel
        )
    }

    private func computeStreakDays(activeDays: Set<String>, now: Date, cal: Calendar, tz: TimeZone) -> Int {
        var cursor = now
        var streak = 0
        while true {
            let key = UtcTimestamp.localCalendarDateString(cursor, timeZone: tz)
            if activeDays.contains(key) {
                streak += 1
                guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
                cursor = prev
            } else {
                break
            }
        }
        return streak
    }

    private func formatDayGroupTitle(dayKey: String, todayKey: String, cal: Calendar) -> String {
        if dayKey == todayKey {
            return "今天 · \(dayKey.suffix(5))"
        }
        let parts = dayKey.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]),
              let date = cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12)) else {
            return dayKey
        }
        let weekdaySymbols = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let wd = cal.component(.weekday, from: date)
        let wdStr = weekdaySymbols[max(0, min(6, wd - 1))]
        let currentYear = cal.component(.year, from: Date())
        if y == currentYear {
            return "\(m)月\(d)日 · \(wdStr)"
        }
        return "\(y)年\(m)月\(d)日 · \(wdStr)"
    }

    private static func formatHeroDuration(seconds: Int) -> String {
        let clamped = max(0, seconds)
        if clamped == 0 { return "0 分钟" }
        let totalMinutes = clamped / 60
        if totalMinutes < 1 {
            return "\(clamped) 秒"
        }
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        if h == 0 {
            return "\(m) 分钟"
        }
        if m == 0 {
            return "\(h) 小时"
        }
        return "\(h) 小时 \(m) 分钟"
    }

    // MARK: - CRUD Operations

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

// MARK: - Interactive Bar Chart

private struct HistoryInteractiveBarChart: View {
    @Environment(\.colorScheme) private var colorScheme

    let buckets: [ChartBucket]
    let maxSeconds: Int
    let selectedBucketId: String?
    let isCompactDensity: Bool
    let accent: Color
    let reduceMotion: Bool
    let onSelect: (String) -> Void

    private let chartHeight: CGFloat = 124

    var body: some View {
        let effectiveMax = max(1, maxSeconds)
        let barSpacing: CGFloat = isCompactDensity ? 3 : (buckets.count > 7 ? 6 : 12)
        let cornerRadius: CGFloat = isCompactDensity ? 3 : 6

        VStack(spacing: 8) {
            ZStack(alignment: .topTrailing) {
                // Subtle top & mid horizontal guides
                VStack {
                    dashedGuideLine
                    Spacer()
                    dashedGuideLine
                    Spacer()
                    Rectangle()
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08))
                        .frame(height: 1)
                }
                .frame(height: chartHeight)

                if maxSeconds > 0 {
                    Text(MonolithDurationFormatter.compactChinese(seconds: maxSeconds))
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                }

                // Bars with full-height tap targets
                GeometryReader { geo in
                    HStack(alignment: .bottom, spacing: barSpacing) {
                        ForEach(buckets) { bucket in
                            let isSelected = (selectedBucketId == bucket.id)
                            let hasSelection = (selectedBucketId != nil)
                            let ratio = maxSeconds > 0 ? CGFloat(bucket.totalSeconds) / CGFloat(effectiveMax) : 0
                            let barHeight: CGFloat = bucket.totalSeconds > 0
                                ? max(6, ratio * (chartHeight - 16))
                                : 3

                            VStack(spacing: 0) {
                                Spacer(minLength: 0)
                                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                    .fill(barFill(bucket: bucket, isSelected: isSelected, hasSelection: hasSelection))
                                    .frame(height: barHeight)
                                    .frame(maxWidth: isCompactDensity ? .infinity : 26)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(bucket.detailLabel)，\(MonolithDurationFormatter.compactChinese(seconds: bucket.totalSeconds))")
                            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                        }
                    }
                    .frame(width: geo.size.width, height: chartHeight, alignment: .bottom)
                    .contentShape(Rectangle())
                    .gesture(
                        SpatialTapGesture()
                            .onEnded { value in
                                guard !buckets.isEmpty, geo.size.width > 0 else { return }
                                let fraction = min(max(value.location.x / geo.size.width, 0), 0.9999)
                                let index = Int(fraction * CGFloat(buckets.count))
                                if buckets.indices.contains(index) {
                                    onSelect(buckets[index].id)
                                }
                            }
                    )
                }
                .frame(height: chartHeight)
            }

            // X-axis labels
            if isCompactDensity {
                // For 28–31 day month view: show 1 / 10 / 20 / end cleanly aligned
                HStack {
                    Text("1日")
                    Spacer()
                    Text("10日")
                    Spacer()
                    Text("20日")
                    Spacer()
                    Text("\(buckets.count)日")
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
            } else {
                HStack(spacing: barSpacing) {
                    ForEach(buckets) { bucket in
                        let isSelected = (selectedBucketId == bucket.id)
                        VStack(spacing: 3) {
                            Text(bucket.axisLabel ?? "")
                                .font(.caption2.weight(isSelected || bucket.isCurrent ? .semibold : .regular).monospacedDigit())
                                .foregroundStyle(
                                    isSelected
                                        ? accent
                                        : (bucket.isCurrent ? .primary : .secondary)
                                )
                            Circle()
                                .fill(bucket.isCurrent ? accent : .clear)
                                .frame(width: 4, height: 4)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onSelect(bucket.id)
                        }
                    }
                }
            }
        }
        .animation(
            reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.85),
            value: buckets.map(\.totalSeconds)
        )
    }

    private var dashedGuideLine: some View {
        Rectangle()
            .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.045))
            .frame(height: 1)
    }

    private func barFill(bucket: ChartBucket, isSelected: Bool, hasSelection: Bool) -> Color {
        if bucket.totalSeconds == 0 {
            if isSelected {
                return accent.opacity(0.45)
            }
            return Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.07)
        }
        if hasSelection {
            return isSelected ? accent : accent.opacity(colorScheme == .dark ? 0.28 : 0.26)
        }
        return bucket.isCurrent ? accent : accent.opacity(colorScheme == .dark ? 0.72 : 0.78)
    }
}

// MARK: - Manual & Edit Sheets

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
