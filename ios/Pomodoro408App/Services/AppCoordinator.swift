import Foundation
import Observation
import Pomodoro408Core
import SwiftData

enum AppTab: Hashable {
    case timer
    case history
    case stats
    case tasks
    case settings
}

@MainActor
@Observable
final class AppCoordinator {
    var selectedTab: AppTab = .timer
    var selectedSubject: Subject408
    var selectedTaskId: String?
    var activeTimer: ActiveTimerState?
    var activeTimerLoadFailed = false
    var lastStatusMessage: String?
    var isSyncing = false

    let modelContext: ModelContext
    private let timerEngine = TimerEngine()
    private let transport: any SyncTransport
    private let syncEngine: SyncEngine
    private let liveActivityManager = LiveActivityManager()

    private static let lastSubjectKey = "pomodoro408.lastSubject"
    private static let baseURLKey = "pomodoro408.serverBaseURL"

    var serverBaseURLString: String {
        didSet {
            UserDefaults.standard.set(serverBaseURLString, forKey: Self.baseURLKey)
        }
    }

    init(modelContext: ModelContext, transport: any SyncTransport = URLSessionSyncTransport()) {
        self.modelContext = modelContext
        self.transport = transport
        let store = SwiftDataSyncStore(modelContext: modelContext)
        self.syncEngine = SyncEngine(transport: transport, store: store)

        let savedSubject = UserDefaults.standard.string(forKey: Self.lastSubjectKey)
            .flatMap(Subject408.init(rawValue:)) ?? .DS
        self.selectedSubject = savedSubject
        self.serverBaseURLString = UserDefaults.standard.string(forKey: Self.baseURLKey) ?? ""

        loadAndReconcileActiveTimer()
    }

    func updateSelectedSubject(_ subject: Subject408) {
        selectedSubject = subject
        UserDefaults.standard.set(subject.rawValue, forKey: Self.lastSubjectKey)
    }

    func startQuickFocus(for task: LocalStudyTask) {
        selectedTab = .timer
        if activeTimerLoadFailed {
            loadAndReconcileActiveTimer()
        }
        if activeTimerLoadFailed {
            lastStatusMessage = "无法确认本地活动计时状态，已阻止启动新计时"
            return
        }
        if activeTimer != nil {
            lastStatusMessage = "当前已有进行中的专注计时，请先结束当前计时"
            return
        }
        updateSelectedSubject(task.subject)
        selectedTaskId = task.id
        startTimer(mode: .POMODORO, plannedMinutes: 25, topicTag: task.topicTag, taskTitle: task.title)
    }

    func loadAndReconcileActiveTimer() {
        let key = "active"
        let desc = FetchDescriptor<LocalActiveTimerState>(predicate: #Predicate { $0.key == key })
        do {
            guard let persisted = try modelContext.fetch(desc).first else {
                activeTimerLoadFailed = false
                activeTimer = nil
                return
            }
            let coreState = persisted.toCoreState()
            switch try timerEngine.reconcile(coreState) {
            case .stillActive(let state):
                activeTimerLoadFailed = false
                activeTimer = state
                liveActivityManager.update(for: state, expectedEndDate: timerEngine.expectedEndDate(for: state))
            case .settled(let session):
                try settleSessionAtomically(session)
                activeTimerLoadFailed = false
                lastStatusMessage = "已完成专注（\(session.actualSeconds / 60) 分钟）"
                triggerAutoSync()
            }
        } catch {
            activeTimerLoadFailed = true
            lastStatusMessage = "恢复计时失败：\(error.localizedDescription)"
        }
    }

    func startTimer(mode: SessionMode, plannedMinutes: Int, topicTag: String?, taskTitle: String?) {
        if activeTimerLoadFailed {
            loadAndReconcileActiveTimer()
        }
        if activeTimerLoadFailed {
            lastStatusMessage = "无法确认本地活动计时状态，已阻止启动新计时"
            return
        }
        if activeTimer != nil {
            lastStatusMessage = "当前已有进行中的专注计时，请先结束当前计时"
            return
        }
        let trimmedTag = topicTag?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTag = (trimmedTag?.isEmpty == false) ? trimmedTag : nil
        if let cleanTag, cleanTag.unicodeScalars.count > 64 {
            lastStatusMessage = "知识点标签不能超过 64 字"
            return
        }
        do {
            let state = try timerEngine.start(
                mode: mode,
                plannedMinutes: plannedMinutes,
                subject: selectedSubject,
                topicTag: cleanTag,
                taskId: selectedTaskId
            )
            try persistActiveTimer(state)
            activeTimer = state
            liveActivityManager.start(
                for: state,
                taskTitle: taskTitle,
                expectedEndDate: timerEngine.expectedEndDate(for: state)
            )
            lastStatusMessage = nil
        } catch {
            lastStatusMessage = "启动计时失败：\(error.localizedDescription)"
        }
    }

    func pauseTimer() {
        guard let current = activeTimer else { return }
        do {
            switch try timerEngine.pause(current) {
            case .stillActive(let paused):
                try persistActiveTimer(paused)
                activeTimer = paused
                liveActivityManager.update(for: paused, expectedEndDate: nil)
            case .settled(let session):
                try settleSessionAtomically(session)
                lastStatusMessage = "计时已自然完成并入账"
                triggerAutoSync()
            }
        } catch {
            lastStatusMessage = "暂停失败：\(error.localizedDescription)"
        }
    }

    func resumeTimer() {
        guard let current = activeTimer else { return }
        do {
            let resumed = try timerEngine.resume(current)
            try persistActiveTimer(resumed)
            activeTimer = resumed
            liveActivityManager.update(for: resumed, expectedEndDate: timerEngine.expectedEndDate(for: resumed))
        } catch {
            lastStatusMessage = "恢复失败：\(error.localizedDescription)"
        }
    }

    func finishEarly(note: String? = nil) {
        guard let current = activeTimer else { return }
        do {
            switch try timerEngine.finishEarly(current, note: note) {
            case .settled(let session):
                try settleSessionAtomically(session)
                lastStatusMessage = "已记录完成（\(session.actualSeconds / 60) 分钟）"
                triggerAutoSync()
            case .discardedTooShort:
                try clearActiveTimer()
                lastStatusMessage = "有效时长不足 60 秒，已丢弃"
            }
        } catch {
            lastStatusMessage = "提前完成失败：\(error.localizedDescription)"
        }
    }

    @discardableResult
    func interruptTimer(reason: String?) -> String? {
        guard let current = activeTimer else {
            let msg = "本次计时已结束，中断原因未记录"
            lastStatusMessage = msg
            return msg
        }
        let trimmedReason = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedReason, trimmedReason.unicodeScalars.count > 128 {
            let msg = "中断原因不能超过 128 字"
            lastStatusMessage = msg
            return msg
        }
        do {
            switch try timerEngine.interrupt(current, reason: trimmedReason) {
            case .settled(let session):
                try settleSessionAtomically(session)
                lastStatusMessage = session.status == .COMPLETED ? "已自然完成并入账" : "已记录中断"
                triggerAutoSync()
                return nil
            case .discardedTooShort:
                try clearActiveTimer()
                lastStatusMessage = "不足 60 秒，已直接丢弃"
                return nil
            }
        } catch {
            let msg = "中断记录失败：\(error.localizedDescription)"
            lastStatusMessage = msg
            return msg
        }
    }

    func elapsedSeconds(at now: Date) -> Int {
        guard let activeTimer else { return 0 }
        return timerEngine.elapsedSeconds(for: activeTimer, at: now)
    }

    func remainingSeconds(at now: Date) -> Int? {
        guard let activeTimer else { return nil }
        return timerEngine.remainingSeconds(for: activeTimer, at: now)
    }

    func testConnection(baseURLString: String, token: String) async -> String {
        guard let url = URL(string: baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "http" || url.scheme == "https" else {
            return "服务器地址格式无效"
        }
        do {
            let resp = try await transport.ping(baseURL: url, token: token)
            return "连接成功（服务器时间：\(resp.serverTime)）"
        } catch SyncTransportError.unauthorized {
            return "鉴权失败（401）：API Token 不正确"
        } catch SyncTransportError.networkUnavailable(let msg) {
            return "网络不可达：\(msg)"
        } catch {
            return "连接异常：\(error.localizedDescription)"
        }
    }

    func syncNow() async {
        let trimmedURL = serverBaseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = KeychainTokenStore.loadToken()
        guard let url = URL(string: trimmedURL), !token.isEmpty else {
            lastStatusMessage = "请先在设置页配置服务器地址与 API Token"
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let outcome = try await syncEngine.syncNow(baseURL: url, token: token)
            switch outcome {
            case .alreadyInFlight:
                break
            case .synced(let resp):
                lastStatusMessage = "同步成功（游标 #\(resp.latestSyncSeq)）"
            case .unauthorized:
                lastStatusMessage = "同步失败（401）：Token 无效"
            case .clientError(let status, let code, let msg):
                lastStatusMessage = "同步被拒绝（\(status) \(code ?? "")）：\(msg)"
            case .retryableError(let msg):
                lastStatusMessage = "同步暂未成功，稍后重试：\(msg)"
            }
        } catch {
            lastStatusMessage = "同步异常：\(error.localizedDescription)"
        }
    }

    func triggerAutoSync() {
        let trimmedURL = serverBaseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty, !KeychainTokenStore.loadToken().isEmpty else { return }
        Task {
            await syncNow()
        }
    }

    func exportLocalBackupJSON() throws -> Data {
        struct LocalBackupPayload: Codable {
            var exportedAt: String
            var tasks: [StudyTaskDTO]
            var sessions: [StudySessionDTO]
        }
        let tasks = try modelContext.fetch(FetchDescriptor<LocalStudyTask>()).map { $0.toDTO() }
        let sessions = try modelContext.fetch(FetchDescriptor<LocalStudySession>()).map { $0.toDTO() }
        let payload = LocalBackupPayload(
            exportedAt: try UtcTimestamp.format(Date()),
            tasks: tasks,
            sessions: sessions
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(payload)
    }

    private func persistActiveTimer(_ state: ActiveTimerState) throws {
        let key = "active"
        let desc = FetchDescriptor<LocalActiveTimerState>(predicate: #Predicate { $0.key == key })
        let existing = try modelContext.fetch(desc).first
        do {
            if let existing {
                existing.update(from: state)
            } else {
                modelContext.insert(LocalActiveTimerState(state: state))
            }
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    private func clearActiveTimer() throws {
        let sessionId = activeTimer?.sessionId
        let key = "active"
        let desc = FetchDescriptor<LocalActiveTimerState>(predicate: #Predicate { $0.key == key })
        let existing = try modelContext.fetch(desc).first
        do {
            if let existing {
                modelContext.delete(existing)
            }
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
        activeTimer = nil
        liveActivityManager.endAll(for: sessionId)
    }

    private func settleSessionAtomically(_ session: StudySessionDTO) throws {
        let sid = session.id
        let sessionDesc = FetchDescriptor<LocalStudySession>(predicate: #Predicate { $0.id == sid })
        let key = "active"
        let activeDesc = FetchDescriptor<LocalActiveTimerState>(predicate: #Predicate { $0.key == key })

        // Fetch both records before mutating so a fetch error never leaves partial dirty state
        let existingSession = try modelContext.fetch(sessionDesc).first
        let existingActive = try modelContext.fetch(activeDesc).first

        do {
            if let existingSession {
                existingSession.apply(from: session)
                existingSession.localRevision += 1
                existingSession.syncState = .PENDING
            } else {
                modelContext.insert(LocalStudySession(dto: session, localRevision: 1, syncState: .PENDING))
            }
            if let existingActive {
                modelContext.delete(existingActive)
            }
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }

        activeTimer = nil
        liveActivityManager.endAll(for: sid)
    }
}
