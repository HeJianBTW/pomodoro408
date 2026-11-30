import Charts
import Pomodoro408Core
import SwiftData
import SwiftUI

private enum StatsRange: String, CaseIterable, Identifiable {
    case today = "今日"
    case week = "本周"
    case last30 = "近30天"
    case all = "全部"

    var id: String { rawValue }
}

struct StatsTabView: View {
    @Query(filter: #Predicate<LocalStudySession> { $0.deletedAt == nil })
    private var sessions: [LocalStudySession]

    @State private var selectedRange: StatsRange = .today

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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("统计范围", selection: $selectedRange) {
                        ForEach(StatsRange.allCases) { range in
                            Text(range.rawValue).tag(range)
                        }
                    }
                    .pickerStyle(.segmented)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        kpiCard(title: "总有效时长", value: "\(summary.totalActualSeconds / 60) 分钟")
                        kpiCard(title: "完成番茄数", value: "\(summary.completedPomodoros)")
                        kpiCard(title: "中断率", value: String(format: "%.1f%%", summary.interruptRate * 100))
                        kpiCard(title: "连续打卡", value: "\(summary.currentStreakDays) 天")
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("408 四科时长分布")
                            .font(.headline)
                        Chart(summary.coreSubjects) { item in
                            BarMark(
                                x: .value("科目", item.subject.shortNameZh),
                                y: .value("分钟", item.actualSeconds / 60)
                            )
                        }
                        .frame(height: 180)
                        if summary.generalActualSeconds > 0 {
                            Text("综合 / 真题 / 复盘：\(summary.generalActualSeconds / 60) 分钟（不计入四科占比分母）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding()
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("每日学习趋势（分钟）")
                            .font(.headline)
                        Chart(summary.daily) { item in
                            LineMark(
                                x: .value("日期", item.date),
                                y: .value("分钟", item.actualSeconds / 60)
                            )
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
                    .padding()
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
                .padding()
            }
            .navigationTitle("408 统计")
        }
    }

    private func kpiCard(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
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
            // ISO-8601 week starts Monday: 1970-01-01 was Thursday (offset 3 from Monday)
            let dayOfWeekMonday0 = Int(((todayNum + 3) % 7 + 7) % 7)
            let mondayStr = UtcTimestamp.formatCalendarDayNumber(todayNum - Int64(dayOfWeekMonday0))
            return (mondayStr, todayStr)
        case .last30:
            let fromStr = UtcTimestamp.formatCalendarDayNumber(todayNum - 29)
            return (fromStr, todayStr)
        case .all:
            return (nil, nil)
        }
    }
}
