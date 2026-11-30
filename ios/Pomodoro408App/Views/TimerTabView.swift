import Pomodoro408Core
import SwiftData
import SwiftUI

struct TimerTabView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Query(filter: #Predicate<LocalStudyTask> { $0.deletedAt == nil && $0.statusRaw != "DONE" })
    private var unfinishedTasks: [LocalStudyTask]

    @State private var mode: SessionMode = .POMODORO
    @State private var plannedMinutes: Int = 25
    @State private var topicTag: String = ""
    @State private var showInterruptSheet = false
    @State private var interruptReason: String = ""
    @State private var interruptError: String?

    private let presets = [25, 45, 50]

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let active = coordinator.activeTimer {
                    activeTimerView(active)
                } else {
                    setupTimerView
                }

                if let msg = coordinator.lastStatusMessage {
                    Text(msg)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
            }
            .padding()
            .navigationTitle("专注计时")
            .sheet(isPresented: $showInterruptSheet) {
                NavigationStack {
                    Form {
                        Section("中断原因（可选，≤128字）") {
                            TextField("例如：临时接电话 / 思路卡壳", text: $interruptReason)
                            if let interruptError {
                                Text(interruptError)
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                    .navigationTitle("中断本次专注")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") {
                                interruptError = nil
                                showInterruptSheet = false
                            }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("确认中断", role: .destructive) {
                                if let err = coordinator.interruptTimer(reason: interruptReason) {
                                    interruptError = err
                                } else {
                                    interruptError = nil
                                    interruptReason = ""
                                    showInterruptSheet = false
                                }
                            }
                        }
                    }
                }
                .presentationDetents([.medium])
            }
        }
    }

    private var setupTimerView: some View {
        Form {
            Section("408 科目与标签") {
                Picker("科目", selection: Binding(
                    get: { coordinator.selectedSubject },
                    set: { coordinator.updateSelectedSubject($0) }
                )) {
                    ForEach(Subject408.allCases) { subject in
                        Text(subject.displayNameZh).tag(subject)
                    }
                }

                TextField("知识点标签（可选，≤64字）", text: $topicTag)

                Picker("关联备考任务", selection: Binding(
                    get: { coordinator.selectedTaskId },
                    set: { coordinator.selectedTaskId = $0 }
                )) {
                    Text("不关联任务").tag(String?.none)
                    ForEach(unfinishedTasks, id: \.id) { task in
                        Text("[\(task.subject.shortNameZh)] \(task.title)")
                            .tag(Optional(task.id))
                    }
                }
            }

            Section("计时模式") {
                Picker("模式", selection: $mode) {
                    Text("番茄倒计时").tag(SessionMode.POMODORO)
                    Text("正计时").tag(SessionMode.STOPWATCH)
                }
                .pickerStyle(.segmented)

                if mode == .POMODORO {
                    HStack {
                        ForEach(presets, id: \.self) { min in
                            Button("\(min) 分钟") {
                                plannedMinutes = min
                            }
                            .buttonStyle(.bordered)
                            .tint(plannedMinutes == min ? .accentColor : .secondary)
                        }
                    }
                    Stepper("自定义时长：\(plannedMinutes) 分钟", value: $plannedMinutes, in: 1...180)
                }
            }

            Section {
                Button {
                    let taskTitle = unfinishedTasks.first(where: { $0.id == coordinator.selectedTaskId })?.title
                    coordinator.startTimer(
                        mode: mode,
                        plannedMinutes: mode == .POMODORO ? plannedMinutes : 0,
                        topicTag: topicTag,
                        taskTitle: taskTitle
                    )
                } label: {
                    Text("开始专注")
                        .frame(maxWidth: .infinity)
                        .font(.headline)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func activeTimerView(_ active: ActiveTimerState) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            let remaining = coordinator.remainingSeconds(at: now)
            let elapsed = coordinator.elapsedSeconds(at: now)
            let displaySeconds = active.mode == .POMODORO ? (remaining ?? 0) : elapsed

            VStack(spacing: 24) {
                VStack(spacing: 6) {
                    Text(active.subject.displayNameZh)
                        .font(.title2.bold())
                    if let tag = active.topicTag, !tag.isEmpty {
                        Text(tag)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text(active.state == .PAUSED ? "已暂停" : (active.mode == .POMODORO ? "倒计时进行中" : "正计时进行中"))
                        .font(.caption)
                        .foregroundStyle(active.state == .PAUSED ? .orange : .green)
                }

                Text(formatClock(displaySeconds))
                    .font(.system(size: 64, weight: .bold, design: .rounded).monospacedDigit())
                    .onChange(of: remaining) { _, newVal in
                        if let newVal, newVal == 0, active.state == .RUNNING {
                            coordinator.loadAndReconcileActiveTimer()
                        }
                    }

                HStack(spacing: 16) {
                    if active.state == .RUNNING {
                        Button("暂停") { coordinator.pauseTimer() }
                            .buttonStyle(.bordered)
                    } else {
                        Button("继续") { coordinator.resumeTimer() }
                            .buttonStyle(.borderedProminent)
                    }

                    Button("提前完成") { coordinator.finishEarly() }
                        .buttonStyle(.bordered)

                    Button("中断放弃", role: .destructive) {
                        interruptError = nil
                        showInterruptSheet = true
                    }
                        .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func formatClock(_ totalSeconds: Int) -> String {
        let hrs = totalSeconds / 3600
        let mins = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60
        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }
}
