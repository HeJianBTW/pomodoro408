import Charts
import Pomodoro408Core
import SwiftData
import SwiftUI

private enum ProgressSection: String, CaseIterable, Identifiable {
    case map = "知识地图"
    case stats = "时长统计"

    var id: String { rawValue }
}

private enum StatsRange: String, CaseIterable, Identifiable {
    case today = "今日"
    case week = "本周"
    case last30 = "近30天"
    case all = "全部"

    var id: String { rawValue }
}

struct StatsTabView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Query(filter: #Predicate<LocalStudySession> { $0.deletedAt == nil })
    private var sessions: [LocalStudySession]

    @State private var section: ProgressSection = .map
    @State private var selectedRange: StatsRange = .week

    private var summary: LocalStudySummary {
        let tz = TimeZone.current
        let now = Date()
        let (fromDate, toDate) = dateBounds(for: selectedRange, now: now, timeZone: tz)
        return LocalStatsCalculator.computeSummary(
            sessions: sessions.map { $0.toDTO() },
            fromDate: fromDate,
            toDate: toDate,
            timeZone: tz,
            referenceDate: now
        )
    }

    private var totalSessionCount: Int {
        summary.taskBreakdown.reduce(0) { $0 + $1.sessionCount }
    }

    var body: some View {
        ZStack {
            MonolithCanvasBackground()

            VStack(spacing: 10) {
                topSegmentBar

                if section == .map {
                    KnowledgeMapView()
                } else {
                    statsScrollContent
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 8)
        }
    }

    private var topSegmentBar: some View {
        let accent = MonolithPalette.accent(for: colorScheme)
        return HStack(spacing: 2) {
            ForEach(ProgressSection.allCases) { item in
                let isSelected = section == item
                Button {
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.28, dampingFraction: 0.85)) {
                        section = item
                    }
                } label: {
                    Text(item.rawValue)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isSelected ? accent : .secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background {
                            if isSelected {
                                Capsule().fill(accent.opacity(colorScheme == .dark ? 0.16 : 0.12))
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(colorScheme == .dark ? MonolithPalette.graphiteCard : Color(uiColor: .secondarySystemGroupedBackground))
        )
        .overlay(
            Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1 / displayScale)
        )
    }

    private var statsScrollContent: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                        Picker("统计范围", selection: $selectedRange) {
                            ForEach(StatsRange.allCases) { range in
                                Text(range.rawValue).tag(range)
                            }
                        }
                        .pickerStyle(.segmented)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                            kpiCard(title: "总时长", value: MonolithDurationFormatter.compactChinese(seconds: summary.totalActualSeconds))
                            kpiCard(title: "专注次数", value: "\(totalSessionCount) 次")
                            kpiCard(title: "涉及任务", value: "\(summary.taskBreakdown.count) 项")
                            kpiCard(title: "连续打卡", value: "\(summary.currentStreakDays) 天")
                        }

                        VStack(alignment: .leading, spacing: 12) {
                            Text("时间去向分布")
                                .font(.headline)
                            if summary.taskBreakdown.isEmpty {
                                Text("该时间范围内暂无记录")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.vertical, 24)
                            } else {
                                Chart(summary.taskBreakdown.prefix(8)) { item in
                                    BarMark(
                                        x: .value("分钟", max(1, item.actualSeconds / 60)),
                                        y: .value("任务", item.name)
                                    )
                                    .cornerRadius(6)
                                }
                                .frame(height: CGFloat(max(120, min(8, summary.taskBreakdown.count) * 38)))

                                Divider().opacity(0.4)

                                ForEach(summary.taskBreakdown.prefix(8)) { item in
                                    HStack {
                                        Text(item.name)
                                            .font(.subheadline.weight(.medium))
                                        Spacer()
                                        Text("\(MonolithDurationFormatter.compactChinese(seconds: item.actualSeconds)) · \(Int((item.share * 100).rounded()))%")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .padding(18)
                        .monolithGlassCard(cornerRadius: 24)

                        VStack(alignment: .leading, spacing: 12) {
                            Text("每日趋势（分钟）")
                                .font(.headline)
                            Chart(summary.daily) { item in
                                AreaMark(
                                    x: .value("日期", item.date),
                                    y: .value("分钟", item.actualSeconds / 60)
                                )
                                .foregroundStyle(.primary.opacity(0.12))
                                LineMark(
                                    x: .value("日期", item.date),
                                    y: .value("分钟", item.actualSeconds / 60)
                                )
                                .interpolationMethod(.catmullRom)
                                PointMark(
                                    x: .value("日期", item.date),
                                    y: .value("分钟", item.actualSeconds / 60)
                                )
                            }
                            .chartXAxis {
                                AxisMarks { value in
                                    AxisValueLabel {
                                        if let dateStr = value.as(String.self) {
                                            Text(String(dateStr.suffix(5)))
                                        }
                                    }
                                }
                            }
                            .frame(height: 180)
                        }
                        .padding(18)
                        .monolithGlassCard(cornerRadius: 24)
            }
            .padding(.top, 4)
            .padding(.bottom, 28)
            .animation(MonolithMotion.layoutReorder(reduceMotion: reduceMotion), value: selectedRange)
        }
    }

    private func kpiCard(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.bold().monospacedDigit())
                .minimumScaleFactor(0.8)
                .lineLimit(1)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .monolithGlassCard(cornerRadius: 20)
    }

    private func dateBounds(for range: StatsRange, now: Date, timeZone: TimeZone) -> (String?, String?) {
        let todayStr = UtcTimestamp.localCalendarDateString(now, timeZone: timeZone)
        guard let todayNum = UtcTimestamp.parseCalendarDayNumber(todayStr) else {
            return (todayStr, todayStr)
        }
        switch range {
        case .today:
            return (todayStr, todayStr)
        case .week:
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = timeZone
            let weekday = cal.component(.weekday, from: now) // 1 = Sunday, 2 = Monday ... 7 = Saturday
            let daysSinceMonday = Int64((weekday + 5) % 7)
            return (UtcTimestamp.formatCalendarDayNumber(todayNum - daysSinceMonday), todayStr)
        case .last30:
            return (UtcTimestamp.formatCalendarDayNumber(todayNum - 29), todayStr)
        case .all:
            return (nil, nil)
        }
    }
}
