import Foundation
import Observation
import Pomodoro408Core
import SwiftData

enum AppTab: Hashable {
    case timer
    case review
    case history
    case stats
}

enum AutoSyncBannerState: Equatable {
    case idle
    case syncing
    case synced
    case failed(String)
}

struct ReviewUndoSnapshot: Equatable {
    let sessionId: String
    let previousStatus: ReviewStatus?
    let previousCount: Int
    let previousLastReviewedAt: String?
}

@MainActor
@Observable
final class AppCoordinator {
    var selectedTab: AppTab = .timer
    var isSettingsPresented = false
    var selectedSubject: Subject408
    var selectedTaskName: String
    var customTasks: [String]
    var activeTimer: ActiveTimerState?
    var activeTimerLoadFailed = false
    var lastStatusMessage: String?
    var isSyncing = false
    var autoSyncState: AutoSyncBannerState = .idle
    private(set) var hasStoredToken: Bool
    private var syncPendingResync = false
    private var lastCommittedServerURL: String

    let modelContext: ModelContext
    private let timerEngine = TimerEngine()
    private let transport: any SyncTransport
    private let syncStore: SwiftDataSyncStore
    private let syncEngine: SyncEngine
    private let liveActivityManager = LiveActivityManager()

    private static let lastSubjectKey = "pomodoro408.lastSubject"
    private static let lastTaskNameKey = "pomodoro408.lastTaskName"
    private static let customTasksKey = "pomodoro408.customTasks"
    private static let baseURLKey = "pomodoro408.serverBaseURL"

    var serverBaseURLString: String {
        didSet {
            UserDefaults.standard.set(serverBaseURLString, forKey: Self.baseURLKey)
            let normalized = Self.normalizeServerURL(serverBaseURLString)
            if normalized != lastCommittedServerURL {
                lastCommittedServerURL = normalized
                syncStore.resetCursorForServerChange()
            }
        }
    }

    var isCloudConfigured: Bool {
        !serverBaseURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasStoredToken
    }

    init(modelContext: ModelContext, transport: any SyncTransport = URLSessionSyncTransport()) {
        self.modelContext = modelContext
        self.transport = transport
        let store = SwiftDataSyncStore(modelContext: modelContext)
        self.syncStore = store
        self.syncEngine = SyncEngine(transport: transport, store: store)

        let savedTasks = UserDefaults.standard.stringArray(forKey: Self.customTasksKey) ?? []
        let initialTasks = savedTasks.isEmpty ? CustomTaskResolver.defaultPresetTasks : savedTasks
        self.customTasks = initialTasks

        let savedTaskName = UserDefaults.standard.string(forKey: Self.lastTaskNameKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTaskName = (savedTaskName?.isEmpty == false)
            ? savedTaskName!
            : (initialTasks.first ?? "VibeCoding")
        self.selectedTaskName = resolvedTaskName

        let savedSubject = UserDefaults.standard.string(forKey: Self.lastSubjectKey)
            .flatMap(Subject408.init(rawValue:)) ?? CustomTaskResolver.inferSubject(for: resolvedTaskName)
        self.selectedSubject = savedSubject

        let savedBaseURL = UserDefaults.standard.string(forKey: Self.baseURLKey) ?? ""
        self.serverBaseURLString = savedBaseURL
        self.lastCommittedServerURL = Self.normalizeServerURL(savedBaseURL)
        self.hasStoredToken = !KeychainTokenStore.loadToken().isEmpty

        loadAndReconcileActiveTimer()
    }

    @discardableResult
    func saveToken(_ token: String) -> Bool {
        let ok = KeychainTokenStore.saveToken(token)
        if ok {
            hasStoredToken = !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return ok
    }

    private static func normalizeServerURL(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
    }

    func selectTask(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        selectedTaskName = trimmed
        selectedSubject = CustomTaskResolver.inferSubject(for: trimmed)
        UserDefaults.standard.set(trimmed, forKey: Self.lastTaskNameKey)
        UserDefaults.standard.set(selectedSubject.rawValue, forKey: Self.lastSubjectKey)
        if !customTasks.contains(trimmed) {
            customTasks.insert(trimmed, at: 0)
            persistCustomTasks()
        }
    }

    @discardableResult
    func addCustomTask(_ rawName: String) -> String? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "任务名称不能为空"
        }
        guard trimmed.unicodeScalars.count <= 64 else {
            return "任务名称不能超过 64 字"
        }
        if let existingIndex = customTasks.firstIndex(of: trimmed) {
            customTasks.remove(at: existingIndex)
        }
        customTasks.insert(trimmed, at: 0)
        persistCustomTasks()
        selectTask(trimmed)
        return nil
    }

    func removeCustomTask(_ name: String) {
        guard customTasks.count > 1 else { return }
        customTasks.removeAll { $0 == name }
        persistCustomTasks()
        if selectedTaskName == name, let next = customTasks.first {
            selectTask(next)
        }
    }

    private func persistCustomTasks() {
        UserDefaults.standard.set(customTasks, forKey: Self.customTasksKey)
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
                let displayName = CustomTaskResolver.displayName(topicTag: state.topicTag, subject: state.subject)
                if !displayName.isEmpty {
                    selectedTaskName = displayName
                }
                liveActivityManager.update(for: state, expectedEndDate: timerEngine.expectedEndDate(for: state))
            case .settled(let session):
                try settleSessionAtomically(session)
                activeTimerLoadFailed = false
                lastStatusMessage = "已记录 \(MonolithDurationFormatter.compactChinese(seconds: session.actualSeconds))"
                triggerAutoSync()
            }
        } catch {
            activeTimerLoadFailed = true
            lastStatusMessage = "恢复计时失败：\(error.localizedDescription)"
        }
    }

    func startStopwatch(taskName: String? = nil) {
        if activeTimerLoadFailed {
            loadAndReconcileActiveTimer()
        }
        if activeTimerLoadFailed {
            lastStatusMessage = "无法确认本地计时状态，已阻止启动新计时"
            return
        }
        if activeTimer != nil {
            lastStatusMessage = "当前已有进行中的计时，请先结束"
            return
        }
        let targetName = (taskName ?? selectedTaskName).trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = targetName.isEmpty ? "专注" : targetName
        if cleanName.unicodeScalars.count > 64 {
            lastStatusMessage = "任务名称不能超过 64 字"
            return
        }
        selectTask(cleanName)
        let subject = CustomTaskResolver.inferSubject(for: cleanName)
        do {
            let state = try timerEngine.start(
                mode: .STOPWATCH,
                plannedMinutes: 0,
                subject: subject,
                topicTag: cleanName,
                taskId: nil
            )
            try persistActiveTimer(state)
            activeTimer = state
            liveActivityManager.start(
                for: state,
                taskTitle: nil,
                expectedEndDate: nil
            )
            lastStatusMessage = nil
        } catch {
            lastStatusMessage = "启动计时失败：\(error.localizedDescription)"
        }
    }

    @discardableResult
    func pauseTimer() -> Bool {
        guard let current = activeTimer else { return false }
        if current.state == .PAUSED { return true }
        do {
            switch try timerEngine.pause(current) {
            case .stillActive(let paused):
                try persistActiveTimer(paused)
                activeTimer = paused
                liveActivityManager.update(for: paused, expectedEndDate: nil)
                return true
            case .settled(let session):
                try settleSessionAtomically(session)
                lastStatusMessage = "计时已保存并自动上传"
                triggerAutoSync()
                return false
            }
        } catch {
            lastStatusMessage = "暂停失败：\(error.localizedDescription)"
            return false
        }
    }

    func resumeTimer() {
        guard let current = activeTimer, current.state == .PAUSED else { return }
        do {
            let resumed = try timerEngine.resume(current)
            try persistActiveTimer(resumed)
            activeTimer = resumed
            liveActivityManager.update(for: resumed, expectedEndDate: timerEngine.expectedEndDate(for: resumed))
        } catch {
            lastStatusMessage = "恢复失败：\(error.localizedDescription)"
        }
    }

    @discardableResult
    func finishStopwatch(summaryNote: String?, endedAt: Date? = nil) -> String? {
        guard let current = activeTimer else {
            return "当前没有进行中的计时"
        }
        let trimmedNote = summaryNote?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNote = (trimmedNote?.isEmpty == false) ? trimmedNote : nil
        do {
            switch try timerEngine.finishEarly(current, note: cleanNote, endedAt: endedAt) {
            case .settled(let session):
                try settleSessionAtomically(session)
                lastStatusMessage = "已保存 \(MonolithDurationFormatter.compactChinese(seconds: session.actualSeconds))，正在自动同步"
                triggerAutoSync()
                return nil
            case .discardedTooShort:
                try clearActiveTimer()
                lastStatusMessage = "不足 1 分钟，已丢弃本次计时"
                return nil
            }
        } catch {
            return "保存失败：\(error.localizedDescription)"
        }
    }

    func discardActiveTimer() {
        do {
            try clearActiveTimer()
            lastStatusMessage = "已放弃本次计时"
        } catch {
            lastStatusMessage = "取消计时失败：\(error.localizedDescription)"
        }
    }

    func elapsedSeconds(at now: Date) -> Int {
        guard let activeTimer else { return 0 }
        return timerEngine.elapsedSeconds(for: activeTimer, at: now)
    }

    func testConnection(baseURLString: String, token: String) async -> String {
        guard let url = URL(string: baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "http" || url.scheme == "https" else {
            return "服务器地址格式无效"
        }
        do {
            let resp = try await transport.ping(baseURL: url, token: token)
            let localTime = UtcTimestamp.formatUtcToLocalDateTime(resp.serverTime)
            return "连接成功（服务器时间：\(localTime)）"
        } catch SyncTransportError.unauthorized {
            return "鉴权失败（401）：API Token 不正确"
        } catch SyncTransportError.networkUnavailable(let msg) {
            return "网络不可达：\(msg)"
        } catch {
            return "连接异常：\(error.localizedDescription)"
        }
    }

    func syncNow(silent: Bool = false) async {
        if isSyncing {
            syncPendingResync = true
            return
        }
        isSyncing = true
        autoSyncState = .syncing
        defer {
            isSyncing = false
        }

        var currentSilent = silent
        while true {
            syncPendingResync = false
            // Re-read current server URL & token on each round so mid-flight settings changes take effect immediately.
            let trimmedURL = serverBaseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
            let token = KeychainTokenStore.loadToken()
            hasStoredToken = !token.isEmpty
            guard let url = URL(string: trimmedURL), !token.isEmpty else {
                autoSyncState = .idle
                if !currentSilent {
                    lastStatusMessage = "请先在设置中配置服务器地址与 API Token"
                }
                return
            }

            do {
                let outcome = try await syncEngine.syncNow(baseURL: url, token: token)
                switch outcome {
                case .alreadyInFlight:
                    syncPendingResync = true
                case .synced:
                    autoSyncState = .synced
                    if !currentSilent {
                        lastStatusMessage = "已同步到云端"
                    } else {
                        lastStatusMessage = nil
                    }
                case .unauthorized:
                    let msg = "云端鉴权失败（401），请检查 Token"
                    autoSyncState = .failed(msg)
                    lastStatusMessage = msg
                    return
                case .clientError(let status, let code, let msg):
                    let detail = "上传被拒绝（\(status) \(code ?? "")）：\(msg)"
                    autoSyncState = .failed(detail)
                    lastStatusMessage = detail
                    return
                case .retryableError(let msg):
                    autoSyncState = .failed("离线待上传")
                    if !currentSilent {
                        lastStatusMessage = "暂时离线，记录已保存在本地（\(msg)）"
                    }
                    return
                }
            } catch {
                autoSyncState = .failed("同步异常")
                if !currentSilent {
                    lastStatusMessage = "同步异常：\(error.localizedDescription)"
                }
                return
            }

            if !syncPendingResync {
                break
            }
            currentSilent = true
        }
    }

    func triggerAutoSync() {
        guard isCloudConfigured else { return }
        Task {
            await syncNow(silent: true)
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

    /// Re-fetches the session by ID to avoid committing against stale or deleted references after swipe animations.
    @discardableResult
    func markSessionReviewed(id sessionId: String) -> ReviewUndoSnapshot? {
        do {
            let desc = FetchDescriptor<LocalStudySession>(
                predicate: #Predicate { $0.id == sessionId && $0.deletedAt == nil }
            )
            guard let session = try modelContext.fetch(desc).first,
                  session.reviewStatus != .REVIEWED else {
                return nil
            }
            let snapshot = ReviewUndoSnapshot(
                sessionId: session.id,
                previousStatus: session.reviewStatus,
                previousCount: session.reviewCount,
                previousLastReviewedAt: session.lastReviewedAt
            )
            let now = try UtcTimestamp.format(Date())
            session.reviewStatus = .REVIEWED
            session.reviewCount += 1
            session.lastReviewedAt = now
            session.updatedAt = now
            session.localRevision += 1
            session.syncState = .PENDING
            try modelContext.save()
            triggerAutoSync()
            return snapshot
        } catch {
            modelContext.rollback()
            lastStatusMessage = "保存复习状态失败：\(error.localizedDescription)"
            return nil
        }
    }

    @discardableResult
    func restoreSessionReview(_ snapshot: ReviewUndoSnapshot) -> Bool {
        let sid = snapshot.sessionId
        do {
            let desc = FetchDescriptor<LocalStudySession>(
                predicate: #Predicate { $0.id == sid && $0.deletedAt == nil }
            )
            guard let session = try modelContext.fetch(desc).first else { return false }
            let now = try UtcTimestamp.format(Date())
            session.reviewStatus = snapshot.previousStatus ?? .PENDING
            session.reviewCount = max(0, snapshot.previousCount)
            session.lastReviewedAt = snapshot.previousLastReviewedAt
            session.updatedAt = now
            session.localRevision += 1
            session.syncState = .PENDING
            try modelContext.save()
            triggerAutoSync()
            return true
        } catch {
            modelContext.rollback()
            lastStatusMessage = "撤回复习状态失败：\(error.localizedDescription)"
            return false
        }
    }

    func resetSessionReview(_ session: LocalStudySession) {
        resetAllReviewedSessions([session])
    }

    /// Resets one or many sessions back to PENDING in a single atomic SwiftData save + single sync trigger.
    func resetAllReviewedSessions(_ sessions: [LocalStudySession]) {
        guard !sessions.isEmpty else { return }
        do {
            let now = try UtcTimestamp.format(Date())
            for session in sessions where session.deletedAt == nil {
                session.reviewStatus = .PENDING
                session.updatedAt = now
                session.localRevision += 1
                session.syncState = .PENDING
            }
            try modelContext.save()
            triggerAutoSync()
        } catch {
            modelContext.rollback()
            lastStatusMessage = "恢复待复习状态失败：\(error.localizedDescription)"
        }
    }
}
