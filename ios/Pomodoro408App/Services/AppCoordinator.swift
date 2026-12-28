import Foundation
import Observation
import os
import Pomodoro408Core
import SwiftData
import UIKit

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
    let cardId: String
    let sourceSessionId: String?
    let previousStatus: ReviewStatus?
    let previousCount: Int
    let previousLastReviewedAt: String?
    let markedCount: Int
    let markedAt: String
}

enum ReviewRestoreResult: Equatable {
    case restored
    case invalidated
    case failed
}

struct AuthUsageSummary: Codable, Equatable {
    let todayCalls: Int
    let monthCalls: Int
    let totalCalls: Int
    let dailyQuota: Int
    let byFeature: [String: Int]
}

struct AuthUserProfile: Codable, Equatable {
    let id: String
    let email: String?
    let displayName: String?
    let role: String
    let tier: String
    let appleLinked: Bool
    let usage: AuthUsageSummary
}

private struct AuthAPIResponse: Decodable {
    let accessToken: String
    let expiresAt: String
    let claimedLegacyOwner: Bool
    let user: AuthUserProfile
}

@MainActor
@Observable
final class AppCoordinator {
    static let defaultCloudServerURL = "https://pomodoro.hjcloud.online"

    var selectedTab: AppTab = .timer
    var isSettingsPresented = false
    var isAuthSheetPresented = false
    var currentUser: AuthUserProfile?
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
    var syncConnectionVersion = 0
    private var autoCardPullTask: Task<Void, Never>?

    let modelContext: ModelContext
    let masteryStore = CardMasteryStore()
    let topicWeaveStore = TopicWeaveStore()
    private let timerEngine = TimerEngine()
    private let transport: any SyncTransport
    let syncStore: SwiftDataSyncStore
    private let syncEngine: SyncEngine
    private let liveActivityManager = LiveActivityManager()
    private static let migrationLog = Logger(subsystem: "com.pomodoro408", category: "ReviewCardMigration")

    private static let lastSubjectKey = "pomodoro408.lastSubject"
    private static let lastTaskNameKey = "pomodoro408.lastTaskName"
    private static let customTasksKey = "pomodoro408.customTasks"
    private static let baseURLKey = "pomodoro408.serverBaseURL"
    private static let autoGenerateCardsKey = "pomodoro408.autoGenerateReviewCards"
    private static let cachedUserProfileKey = "pomodoro408.cachedUserProfile"

    var autoGenerateReviewCards: Bool {
        didSet {
            UserDefaults.standard.set(autoGenerateReviewCards, forKey: Self.autoGenerateCardsKey)
        }
    }

    var serverBaseURLString: String {
        didSet {
            let normalized = Self.normalizeServerURL(serverBaseURLString)
            if normalized != lastCommittedServerURL {
                if let error = syncStore.resetCursorForServerChange() {
                    serverBaseURLString = oldValue
                    lastStatusMessage = "重置同步游标失败：\(error)"
                    return
                }
                lastCommittedServerURL = normalized
                syncConnectionVersion += 1
                autoCardPullTask?.cancel()
            }
            UserDefaults.standard.set(serverBaseURLString, forKey: Self.baseURLKey)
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
        self.customTasks = savedTasks
        self.autoGenerateReviewCards = (UserDefaults.standard.object(forKey: Self.autoGenerateCardsKey) as? Bool) ?? true

        let savedTaskName = UserDefaults.standard.stringArray(forKey: Self.customTasksKey) != nil
            ? UserDefaults.standard.string(forKey: Self.lastTaskNameKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil
        let resolvedTaskName: String = {
            if let savedTaskName, !savedTaskName.isEmpty, savedTasks.contains(savedTaskName) {
                return savedTaskName
            }
            return savedTasks.first ?? ""
        }()
        self.selectedTaskName = resolvedTaskName

        let savedSubject = UserDefaults.standard.string(forKey: Self.lastSubjectKey)
            .flatMap(Subject408.init(rawValue:)) ?? CustomTaskResolver.inferSubject(for: resolvedTaskName)
        self.selectedSubject = savedSubject

        let rawSavedBaseURL = (UserDefaults.standard.string(forKey: Self.baseURLKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let savedBaseURL = rawSavedBaseURL.isEmpty ? Self.defaultCloudServerURL : rawSavedBaseURL
        self.serverBaseURLString = savedBaseURL
        self.lastCommittedServerURL = Self.normalizeServerURL(savedBaseURL)
        self.hasStoredToken = !KeychainTokenStore.loadToken().isEmpty
        if let profileData = UserDefaults.standard.data(forKey: Self.cachedUserProfileKey),
           let profile = try? JSONDecoder().decode(AuthUserProfile.self, from: profileData) {
            self.currentUser = profile
        }

        migrateLegacyReviewCards()
        loadAndReconcileActiveTimer()
    }

    private func migrateLegacyReviewCards() {
        do {
            let sessions = try modelContext.fetch(FetchDescriptor<LocalStudySession>())
            let existingCards = try modelContext.fetch(FetchDescriptor<LocalReviewCard>())
            var ids = Set(existingCards.map(\.id))
            var sources = Set(existingCards.compactMap(\.sourceSessionId))
            var migrated = 0
            for session in sessions {
                let hasHistory = session.hasReviewCard || session.reviewStatus != nil
                    || session.reviewCount > 0 || session.lastReviewedAt != nil
                guard hasHistory, !sources.contains(session.id) else { continue }
                var cardId = session.id
                if ids.contains(cardId) {
                    cardId = UUID().uuidString.lowercased()
                }
                let alreadySynced = session.syncState == .SYNCED
                let card = ReviewCardDTO(
                    id: cardId,
                    sourceSessionId: session.id,
                    subject: session.subject,
                    topicTag: session.topicTag,
                    title: Self.reviewCardTitle(session.reviewDisplayTitle),
                    rawNote: session.note,
                    reviewHtml: session.reviewHtml,
                    reviewStatus: session.reviewStatus ?? .PENDING,
                    reviewCount: session.reviewCount,
                    lastReviewedAt: session.lastReviewedAt,
                    createdAt: session.createdAt,
                    updatedAt: session.updatedAt,
                    syncSeq: nil,
                    deletedAt: session.deletedAt,
                    reviewOnlyUpdate: !alreadySynced,
                    reviewBaseSeq: session.syncSeq
                )
                let syncState: SyncState = alreadySynced ? .SYNCED : .PENDING
                modelContext.insert(LocalReviewCard(dto: card, localRevision: 1, syncState: syncState))
                ids.insert(cardId)
                sources.insert(session.id)
                migrated += 1
            }
            if migrated > 0 {
                try modelContext.save()
                Self.migrationLog.info("Migrated legacy review cards count=\(migrated, privacy: .public)")
            }
        } catch {
            modelContext.rollback()
            Self.migrationLog.error("Legacy review card migration failed: \(error.localizedDescription, privacy: .public)")
            lastStatusMessage = "复习卡数据升级失败：\(error.localizedDescription)"
        }
    }

    private static func reviewCardTitle(_ title: String) -> String {
        String(String.UnicodeScalarView(title.unicodeScalars.prefix(120)))
    }

    @discardableResult
    func saveToken(_ token: String) -> Bool {
        let ok = KeychainTokenStore.saveToken(token)
        if ok {
            syncConnectionVersion += 1
            autoCardPullTask?.cancel()
            hasStoredToken = !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return ok
    }

    private static func normalizeServerURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed) else { return trimmed }
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        while components.percentEncodedPath.hasSuffix("/") { components.percentEncodedPath.removeLast() }
        return components.string ?? trimmed
    }

    func submitServerAddress(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            guard let components = URLComponents(string: trimmed),
                  let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = components.host, !host.isEmpty, components.url != nil else {
                return "请输入完整的 http 或 https 服务器地址"
            }
        }
        guard Self.normalizeServerURL(trimmed) != Self.normalizeServerURL(serverBaseURLString) else { return nil }
        serverBaseURLString = trimmed
        guard Self.normalizeServerURL(serverBaseURLString) == Self.normalizeServerURL(trimmed) else {
            return lastStatusMessage ?? "保存服务器地址失败"
        }
        return nil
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

    @discardableResult
    func renameCustomTask(_ oldName: String, to rawNewName: String) -> String? {
        let trimmed = rawNewName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "任务名称不能为空"
        }
        guard trimmed.unicodeScalars.count <= 64 else {
            return "任务名称不能超过 64 字"
        }
        guard let index = customTasks.firstIndex(of: oldName) else {
            return "任务不存在"
        }
        if trimmed == oldName {
            return nil
        }
        if customTasks.contains(trimmed) {
            return "已存在同名任务"
        }
        customTasks[index] = trimmed
        persistCustomTasks()
        if selectedTaskName == oldName {
            selectTask(trimmed)
        }
        migrateTopicTag(from: oldName, to: trimmed)
        return nil
    }

    /// Reassigns all active review cards and study sessions under `oldTopic` to `newTopic`,
    /// keeping Knowledge Vault threads unified across task renames and manual topic merges.
    func migrateTopicTag(from oldTopic: String, to newTopic: String) {
        let source = oldTopic.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = newTopic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, !target.isEmpty, source != target else { return }

        guard let now = try? UtcTimestamp.format(Date()) else { return }
        var changed = false

        do {
            let cards = try modelContext.fetch(
                FetchDescriptor<LocalReviewCard>(predicate: #Predicate { $0.deletedAt == nil })
            )
            for card in cards {
                let rawTag = card.topicTag?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let subject = Subject408(rawValue: card.subjectRaw) ?? .GENERAL
                let resolved = CustomTaskResolver.displayName(
                    topicTag: rawTag.isEmpty ? nil : rawTag,
                    subject: subject
                )
                if rawTag == source || resolved == source {
                    card.topicTag = target
                    card.updatedAt = now
                    card.reviewOnlyUpdate = false
                    card.localRevision += 1
                    card.syncStateRaw = SyncState.PENDING.rawValue
                    changed = true
                }
            }

            let sessions = try modelContext.fetch(
                FetchDescriptor<LocalStudySession>(predicate: #Predicate { $0.deletedAt == nil })
            )
            for session in sessions {
                let rawTag = session.topicTag?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if rawTag == source {
                    session.topicTag = target
                    session.updatedAt = now
                    session.localRevision += 1
                    session.syncStateRaw = SyncState.PENDING.rawValue
                    changed = true
                }
            }

            if changed {
                try modelContext.save()
                topicWeaveStore.invalidate(source)
                topicWeaveStore.invalidate(target)
                triggerAutoSync()
            }
        } catch {
            modelContext.rollback()
            lastStatusMessage = "迁移主题分类失败：\(error.localizedDescription)"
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
    func finishStopwatch(
        summaryNote: String?,
        attachedImages: [UIImage] = [],
        endedAt: Date? = nil
    ) -> String? {
        guard let current = activeTimer else {
            return "当前没有进行中的计时"
        }
        let trimmedNote = summaryNote?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNote = (trimmedNote?.isEmpty == false) ? trimmedNote : nil
        let hasPhotos = !attachedImages.isEmpty
        let initialNote = hasPhotos ? (cleanNote ?? "（Sumi 正在后台整理照片笔记…）") : cleanNote
        let topicName = CustomTaskResolver.displayName(topicTag: current.topicTag, subject: current.subject)

        do {
            switch try timerEngine.finishEarly(current, note: initialNote, endedAt: endedAt) {
            case .settled(let session):
                try settleSessionAtomically(session)
                if hasPhotos {
                    lastStatusMessage = "已保存 \(MonolithDurationFormatter.compactChinese(seconds: session.actualSeconds))，正在上传照片到云端"
                    let userTypedNote = cleanNote ?? ""
                    let photosToProcess = Array(attachedImages.prefix(3))
                    Task { @MainActor [weak self] in
                        await self?.submitSessionWithPhotosToCloud(
                            session: session,
                            topicName: topicName,
                            userNote: userTypedNote,
                            images: photosToProcess
                        )
                    }
                } else {
                    let willAutoGenerate = (cleanNote != nil && autoGenerateReviewCards && isCloudConfigured)
                    lastStatusMessage = willAutoGenerate
                        ? "已保存 \(MonolithDurationFormatter.compactChinese(seconds: session.actualSeconds))，正在生成复习卡"
                        : "已保存 \(MonolithDurationFormatter.compactChinese(seconds: session.actualSeconds))，正在自动同步"
                    triggerAutoSync()
                    if willAutoGenerate {
                        scheduleAutoCardRefreshPull()
                    }
                }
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

    private struct SubmitSessionWithPhotosPayload: Encodable {
        let session: StudySessionDTO
        let topicName: String
        let userNote: String
        let images: [String]
        let autoGenerateCards: Bool
    }

    private func submitSessionWithPhotosToCloud(
        session: StudySessionDTO,
        topicName: String,
        userNote: String,
        images: [UIImage]
    ) async {
        // Request ~30s iOS background execution time so locking the phone right after tapping Send still finishes the 1-second upload.
        var bgTaskId: UIBackgroundTaskIdentifier = .invalid
        bgTaskId = UIApplication.shared.beginBackgroundTask(withName: "SubmitSessionPhotos") {
            if bgTaskId != .invalid {
                UIApplication.shared.endBackgroundTask(bgTaskId)
                bgTaskId = .invalid
            }
        }
        defer {
            if bgTaskId != .invalid {
                UIApplication.shared.endBackgroundTask(bgTaskId)
                bgTaskId = .invalid
            }
        }

        let normalizedBase = Self.normalizeServerURL(serverBaseURLString)
        let token = KeychainTokenStore.loadToken().trimmingCharacters(in: .whitespacesAndNewlines)
        let dataURLs = images.prefix(3).compactMap { Self.compressImageToDataURL($0) }
        guard !normalizedBase.isEmpty, !token.isEmpty, !dataURLs.isEmpty,
              let url = URL(string: "\(normalizedBase)/api/v1/notes/submit-with-photos") else {
            let fallbackNote = userNote.trimmingCharacters(in: .whitespacesAndNewlines)
            updateLocalSessionNoteAfterPhotoExtract(
                sessionId: session.id,
                newNote: fallbackNote.isEmpty ? nil : fallbackNote,
                markSynced: false
            )
            triggerAutoSync()
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 35
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload = SubmitSessionWithPhotosPayload(
            session: session,
            topicName: topicName,
            userNote: userNote,
            images: dataURLs,
            autoGenerateCards: autoGenerateReviewCards
        )

        do {
            request.httpBody = try JSONEncoder().encode(payload)
            let (_, response): (Data, URLResponse)
            do {
                (_, response) = try await URLSession.shared.data(for: request)
            } catch let err as URLError where err.code == .timedOut || err.code == .networkConnectionLost || err.code == .cannotConnectToHost {
                try? await Task.sleep(for: .milliseconds(600))
                (_, response) = try await URLSession.shared.data(for: request)
            }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw CardQaError.network("云端接收照片失败")
            }
            // Server now owns Vision extraction + card generation! Mark local session synced so we don't overwrite server's upcoming note.
            updateLocalSessionNoteAfterPhotoExtract(
                sessionId: session.id,
                newNote: session.note,
                markSynced: true
            )
            lastStatusMessage = autoGenerateReviewCards
                ? "照片已发往云端，后台识图并生成复习卡中"
                : "照片已发往云端，后台识图中"
            scheduleAutoCardRefreshPull()
        } catch {
            let fallbackNote = userNote.trimmingCharacters(in: .whitespacesAndNewlines)
            updateLocalSessionNoteAfterPhotoExtract(
                sessionId: session.id,
                newNote: fallbackNote.isEmpty ? nil : fallbackNote,
                markSynced: false
            )
            lastStatusMessage = "照片上传失败，已先同步文字记录"
            triggerAutoSync()
        }
    }

    private func updateLocalSessionNoteAfterPhotoExtract(sessionId: String, newNote: String?, markSynced: Bool) {
        let descriptor = FetchDescriptor<LocalStudySession>(predicate: #Predicate { $0.id == sessionId })
        guard let local = try? modelContext.fetch(descriptor).first else { return }
        local.note = newNote
        if let now = try? UtcTimestamp.format(Date()) {
            local.updatedAt = now
        }
        if markSynced {
            local.syncState = .SYNCED
        } else {
            local.localRevision += 1
            local.syncState = .PENDING
        }
        try? modelContext.save()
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
        var transientRetryRemaining = 1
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
                let generation = syncStore.generation
                let outcome = try await syncEngine.syncNow(
                    baseURL: url,
                    token: token,
                    expectedStoreGeneration: generation,
                    autoGenerateCards: autoGenerateReviewCards
                )
                if generation != syncStore.generation {
                    currentSilent = true
                    continue
                }
                switch outcome {
                case .alreadyInFlight:
                    syncPendingResync = true
                case .synced:
                    transientRetryRemaining = 1
                    syncPendingResync = syncPendingResync || syncStore.needsReviewCardResync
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
                    if transientRetryRemaining > 0 {
                        transientRetryRemaining -= 1
                        try? await Task.sleep(for: .milliseconds(1200))
                        guard !Task.isCancelled else {
                            autoSyncState = .idle
                            return
                        }
                        continue
                    }
                    autoSyncState = .failed("离线待上传")
                    if !currentSilent {
                        lastStatusMessage = "暂时离线，记录已保存在本地（\(msg)）"
                    }
                    return
                }
            } catch is CancellationError {
                if Task.isCancelled {
                    autoSyncState = .idle
                    return
                }
                currentSilent = true
                continue
            } catch {
                if transientRetryRemaining > 0 {
                    transientRetryRemaining -= 1
                    try? await Task.sleep(for: .milliseconds(1200))
                    guard !Task.isCancelled else {
                        autoSyncState = .idle
                        return
                    }
                    continue
                }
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

    private func scheduleAutoCardRefreshPull() {
        autoCardPullTask?.cancel()
        autoCardPullTask = Task { [weak self] in
            // Pulls at ~15s (extracted photo note), 60s, 120s, 180s, 240s (3-stage visual review card)
            for delay in [15, 45, 60, 60, 60] {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self, self.isCloudConfigured else { return }
                await self.syncNow(silent: true)
            }
        }
    }

    func exportLocalBackupJSON() throws -> Data {
        struct LocalBackupPayload: Codable {
            var exportedAt: String
            var tasks: [StudyTaskDTO]
            var sessions: [StudySessionDTO]
            var reviewCards: [ReviewCardDTO]
        }
        let tasks = try modelContext.fetch(FetchDescriptor<LocalStudyTask>()).map { $0.toDTO() }
        let sessions = try modelContext.fetch(FetchDescriptor<LocalStudySession>()).map { $0.toDTO() }
        let payload = LocalBackupPayload(
            exportedAt: try UtcTimestamp.format(Date()),
            tasks: tasks,
            sessions: sessions,
            reviewCards: try modelContext.fetch(FetchDescriptor<LocalReviewCard>()).map { $0.toDTO() }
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

    /// Re-fetches the card by ID to avoid committing against stale or deleted references after swipe animations.
    @discardableResult
    func markReviewCardReviewed(id cardId: String) -> ReviewUndoSnapshot? {
        do {
            let desc = FetchDescriptor<LocalReviewCard>(
                predicate: #Predicate { $0.id == cardId && $0.deletedAt == nil }
            )
            guard let card = try modelContext.fetch(desc).first,
                  card.reviewStatus != .REVIEWED else {
                return nil
            }
            let now = try UtcTimestamp.format(Date())
            let snapshot = ReviewUndoSnapshot(
                cardId: card.id,
                sourceSessionId: card.sourceSessionId,
                previousStatus: card.reviewStatus,
                previousCount: card.reviewCount,
                previousLastReviewedAt: card.lastReviewedAt,
                markedCount: card.reviewCount + 1,
                markedAt: now
            )
            card.reviewStatus = .REVIEWED
            card.reviewCount += 1
            card.lastReviewedAt = now
            card.updatedAt = now
            card.reviewOnlyUpdate = true
            card.reviewBaseSeq = card.syncSeq ?? card.reviewBaseSeq
            card.localRevision += 1
            card.syncState = .PENDING
            try modelContext.save()
            triggerAutoSync()
            return snapshot
        } catch {
            modelContext.rollback()
            lastStatusMessage = "保存复习状态失败：\(error.localizedDescription)"
            return nil
        }
    }

    func setCardMastery(cardId: String, level: CardMasteryStore.MasteryLevel) {
        switch level {
        case .familiar, .mastered:
            masteryStore.snooze(cardId: cardId, level: level)
            _ = markReviewCardReviewed(id: cardId)
        case .learning:
            masteryStore.wakeUp(cardId: cardId)
            reopenReviewCardAsPending(id: cardId)
        }
    }

    func reopenReviewCardAsPending(id cardId: String) {
        do {
            let desc = FetchDescriptor<LocalReviewCard>(
                predicate: #Predicate { $0.id == cardId && $0.deletedAt == nil }
            )
            guard let card = try modelContext.fetch(desc).first,
                  card.reviewStatus != .PENDING else {
                return
            }
            let now = try UtcTimestamp.format(Date())
            card.reviewStatus = .PENDING
            card.updatedAt = now
            card.reviewOnlyUpdate = true
            card.reviewBaseSeq = card.syncSeq ?? card.reviewBaseSeq
            card.localRevision += 1
            card.syncState = .PENDING
            try modelContext.save()
            triggerAutoSync()
        } catch {
            modelContext.rollback()
            lastStatusMessage = "放回待复习失败：\(error.localizedDescription)"
        }
    }

    func resurfaceDueCards(cardIds: [String]) {
        guard !cardIds.isEmpty else { return }
        for cardId in cardIds {
            setCardMastery(cardId: cardId, level: .learning)
        }
    }

    @discardableResult
    func restoreReviewCard(_ snapshot: ReviewUndoSnapshot) -> ReviewRestoreResult {
        let cardId = snapshot.cardId
        let sourceId = snapshot.sourceSessionId
        do {
            let desc = FetchDescriptor<LocalReviewCard>(
                predicate: #Predicate { ($0.id == cardId || (sourceId != nil && $0.sourceSessionId == sourceId)) && $0.deletedAt == nil }
            )
            guard let card = try modelContext.fetch(desc).first else { return .invalidated }
            guard card.reviewStatus == .REVIEWED, card.reviewCount == snapshot.markedCount,
                  card.lastReviewedAt == snapshot.markedAt else {
                lastStatusMessage = "复习状态已在另一处更新，本次撤销已失效"
                return .invalidated
            }
            let now = try UtcTimestamp.format(Date())
            card.reviewStatus = snapshot.previousStatus ?? .PENDING
            card.reviewCount = max(0, snapshot.previousCount)
            card.lastReviewedAt = snapshot.previousLastReviewedAt
            card.updatedAt = now
            card.reviewOnlyUpdate = true
            card.reviewBaseSeq = card.syncSeq ?? card.reviewBaseSeq
            card.localRevision += 1
            card.syncState = .PENDING
            try modelContext.save()
            triggerAutoSync()
            return .restored
        } catch {
            modelContext.rollback()
            lastStatusMessage = "撤回复习状态失败：\(error.localizedDescription)"
            return .failed
        }
    }

    func resetReviewCard(_ card: LocalReviewCard) {
        resetAllReviewedCards([card])
    }

    func resetAllReviewedCards(_ cards: [LocalReviewCard]) {
        guard !cards.isEmpty else { return }
        do {
            let now = try UtcTimestamp.format(Date())
            for card in cards where card.deletedAt == nil {
                card.reviewStatus = .PENDING
                card.updatedAt = now
                card.reviewOnlyUpdate = true
                card.reviewBaseSeq = card.syncSeq ?? card.reviewBaseSeq
                card.localRevision += 1
                card.syncState = .PENDING
            }
            try modelContext.save()
            triggerAutoSync()
        } catch {
            modelContext.rollback()
            lastStatusMessage = "恢复待复习状态失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Review Card AI Q&A (DeepSeek via Backend)

    struct CardQaMessage: Identifiable, Equatable, Sendable {
        let id: UUID
        let role: String // "user" | "assistant"
        let content: String

        init(id: UUID = UUID(), role: String, content: String) {
            self.id = id
            self.role = role
            self.content = content
        }
    }

    enum CardQaError: LocalizedError {
        case notConfigured
        case invalidServerURL
        case serverMessage(String)
        case network(String)

        var errorDescription: String? {
            switch self {
            case .notConfigured:
                return "请先在「设置」中配置服务器地址和访问令牌"
            case .invalidServerURL:
                return "服务器地址格式无效"
            case .serverMessage(let msg):
                return msg
            case .network(let msg):
                return msg
            }
        }
    }

    private struct CardQaAskPayload: Encodable {
        struct HistoryEntry: Encodable {
            let role: String
            let content: String
        }
        let question: String
        let history: [HistoryEntry]
        let fallbackTitle: String
        let fallbackSubject: String
        let fallbackContent: String
    }

    private struct CardQaAskReply: Decodable {
        let answer: String
        let model: String?
    }

    private struct CardQaSuggestPayload: Encodable {
        let fallbackTitle: String
        let fallbackSubject: String
        let fallbackContent: String
    }

    private struct CardQaSuggestReply: Decodable {
        let questions: [String]
    }

    private var suggestedQuestionsCache: [String: [String]] = [:]

    private func scopedSuggestCacheKey(_ cacheKey: String, serverBase: String) -> String {
        "\(serverBase)::\(cacheKey)"
    }

    func cachedSuggestedQuestions(for cacheKey: String) -> [String]? {
        let normalizedBase = Self.normalizeServerURL(serverBaseURLString)
        guard !normalizedBase.isEmpty else { return nil }
        return suggestedQuestionsCache[scopedSuggestCacheKey(cacheKey, serverBase: normalizedBase)]
    }

    func fetchSuggestedQuestions(
        cardId: String,
        cacheKey: String,
        title: String,
        subjectRaw: String,
        content: String,
        isSynced: Bool
    ) async -> [String]? {
        let normalizedBase = Self.normalizeServerURL(serverBaseURLString)
        let scopedKey = scopedSuggestCacheKey(cacheKey, serverBase: normalizedBase)
        if let cached = suggestedQuestionsCache[scopedKey], cached.count >= 2 {
            return cached
        }
        let token = KeychainTokenStore.loadToken().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedBase.isEmpty, !token.isEmpty else { return nil }
        guard let encodedId = cardId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(normalizedBase)/api/v1/review-cards/\(encodedId)/suggested-questions") else {
            return nil
        }

        let payload = CardQaSuggestPayload(
            fallbackTitle: isSynced ? "" : title,
            fallbackSubject: isSynced ? "" : subjectRaw,
            fallbackContent: isSynced ? "" : String(content.prefix(4000))
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let body = try? JSONEncoder().encode(payload) else { return nil }
        request.httpBody = body

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let reply = try? JSONDecoder().decode(CardQaSuggestReply.self, from: data) else {
            return nil
        }
        let cleaned = reply.questions
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 4 && $0.count <= 60 }
        guard cleaned.count >= 2 else { return nil }
        // Guard against stale response if server URL changed mid-flight.
        guard Self.normalizeServerURL(serverBaseURLString) == normalizedBase else { return nil }
        if suggestedQuestionsCache.count >= 128 {
            suggestedQuestionsCache.removeAll(keepingCapacity: true)
        }
        suggestedQuestionsCache[scopedKey] = cleaned
        return cleaned
    }

    private struct CardQaErrorReply: Decodable {
        let message: String?
    }

    func askReviewCard(
        cardId: String,
        title: String,
        subjectRaw: String,
        content: String,
        question: String,
        history: [CardQaMessage]
    ) async throws -> String {
        let normalizedBase = Self.normalizeServerURL(serverBaseURLString)
        let token = KeychainTokenStore.loadToken().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedBase.isEmpty, !token.isEmpty else {
            throw CardQaError.notConfigured
        }
        guard let encodedId = cardId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(normalizedBase)/api/v1/review-cards/\(encodedId)/ask") else {
            throw CardQaError.invalidServerURL
        }

        let payload = CardQaAskPayload(
            question: question,
            history: history.suffix(10).map { .init(role: $0.role, content: $0.content) },
            fallbackTitle: title,
            fallbackSubject: subjectRaw,
            fallbackContent: content
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 50
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw CardQaError.network("网络请求失败：\(error.localizedDescription)")
        }

        guard let http = response as? HTTPURLResponse else {
            throw CardQaError.network("服务端响应异常")
        }
        guard (200..<300).contains(http.statusCode) else {
            if let err = try? JSONDecoder().decode(CardQaErrorReply.self, from: data),
               let msg = err.message, !msg.isEmpty {
                throw CardQaError.serverMessage(msg)
            }
            throw CardQaError.serverMessage("服务端返回错误（HTTP \(http.statusCode)）")
        }
        let reply = try JSONDecoder().decode(CardQaAskReply.self, from: data)
        return reply.answer
    }

    private struct CardQaStreamDelta: Decodable {
        let delta: String?
        let message: String?
    }

    private static let qaStreamSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 120
        config.waitsForConnectivity = true
        return URLSession(configuration: config)
    }()

    func streamAskReviewCard(
        cardId: String,
        title: String,
        subjectRaw: String,
        content: String,
        isSynced: Bool,
        question: String,
        history: [CardQaMessage],
        onDelta: @escaping @MainActor (String) -> Void
    ) async throws {
        let normalizedBase = Self.normalizeServerURL(serverBaseURLString)
        let token = KeychainTokenStore.loadToken().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedBase.isEmpty, !token.isEmpty else {
            throw CardQaError.notConfigured
        }
        guard let encodedId = cardId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(normalizedBase)/api/v1/review-cards/\(encodedId)/ask/stream") else {
            throw CardQaError.invalidServerURL
        }

        // Synced cards already exist on the server; avoid uploading large HTML payloads over mobile networks.
        let safeFallbackContent = isSynced ? "" : String(content.prefix(6000))
        let payload = CardQaAskPayload(
            question: question,
            history: history.suffix(10).map { .init(role: $0.role, content: $0.content) },
            fallbackTitle: isSynced ? "" : title,
            fallbackSubject: isSynced ? "" : subjectRaw,
            fallbackContent: safeFallbackContent
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(payload)

        var receivedAnyDelta = false
        do {
            let (bytes, response) = try await Self.qaStreamSession.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw CardQaError.network("服务端响应异常")
            }
            guard (200..<300).contains(http.statusCode) else {
                var errorBody = Data()
                for try await byte in bytes {
                    errorBody.append(byte)
                    if errorBody.count > 4096 { break }
                }
                if let err = try? JSONDecoder().decode(CardQaErrorReply.self, from: errorBody),
                   let msg = err.message, !msg.isEmpty {
                    throw CardQaError.serverMessage(msg)
                }
                throw CardQaError.serverMessage("服务端返回错误（HTTP \(http.statusCode)）")
            }

            var currentEvent = ""
            let decoder = JSONDecoder()
            for try await line in bytes.lines {
                try Task.checkCancellation()
                if line.hasPrefix("event:") {
                    currentEvent = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                } else if line.hasPrefix("data:") {
                    let jsonStr = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    guard !jsonStr.isEmpty, let jsonData = jsonStr.data(using: .utf8) else { continue }
                    if currentEvent == "done" {
                        break
                    } else if currentEvent == "error" {
                        let msg = (try? decoder.decode(CardQaStreamDelta.self, from: jsonData))?.message
                            ?? "流式生成失败，请稍后重试"
                        throw CardQaError.serverMessage(msg)
                    } else if let chunk = (try? decoder.decode(CardQaStreamDelta.self, from: jsonData))?.delta,
                              !chunk.isEmpty {
                        receivedAnyDelta = true
                        await onDelta(chunk)
                    }
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let qaErr as CardQaError {
            throw qaErr
        } catch {
            // If SSE failed before any delta arrived (e.g. mobile proxy/HTTP3 stall), fall back to non-streaming /ask.
            if !receivedAnyDelta {
                let fallbackAnswer = try await askReviewCard(
                    cardId: cardId,
                    title: isSynced ? "" : title,
                    subjectRaw: isSynced ? "" : subjectRaw,
                    content: safeFallbackContent,
                    question: question,
                    history: history
                )
                await onDelta(fallbackAnswer)
                return
            }
            throw CardQaError.network("网络请求失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Living Topic Weave API

    private struct TopicWeaveCardPayload: Encodable {
        let id: String
        let title: String
        let summary: String
        let rawNote: String
    }

    private struct TopicWeaveRequestPayload: Encodable {
        let topicName: String
        let cards: [TopicWeaveCardPayload]
    }

    func weaveTopic(
        topicName: String,
        cards: [LocalReviewCard],
        fingerprint: String,
        force: Bool = false
    ) async {
        guard !cards.isEmpty else { return }
        if topicWeaveStore.isWeaving(topicName) { return }
        if !force, !topicWeaveStore.isStale(topicName: topicName, currentFingerprint: fingerprint) {
            return
        }

        let normalizedBase = Self.normalizeServerURL(serverBaseURLString)
        let token = KeychainTokenStore.loadToken().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedBase.isEmpty, !token.isEmpty,
              let url = URL(string: "\(normalizedBase)/api/v1/topics/weave") else {
            topicWeaveStore.failWeaving(topicName: topicName, message: "请先在设置中配置服务器地址与 API Token")
            return
        }

        topicWeaveStore.beginWeaving(topicName)

        let cardPayloads = cards.prefix(40).map { card in
            TopicWeaveCardPayload(
                id: card.id,
                title: card.title,
                summary: Self.extractPlainSummary(from: card.reviewHtml),
                rawNote: String((card.rawNote ?? "").prefix(500))
            )
        }

        do {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 60
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(
                TopicWeaveRequestPayload(topicName: topicName, cards: cardPayloads)
            )

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                topicWeaveStore.failWeaving(topicName: topicName, message: "服务端响应异常")
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                if let err = try? JSONDecoder().decode(CardQaErrorReply.self, from: data),
                   let msg = err.message, !msg.isEmpty {
                    topicWeaveStore.failWeaving(topicName: topicName, message: msg)
                } else {
                    topicWeaveStore.failWeaving(topicName: topicName, message: "串联失败（HTTP \(http.statusCode)）")
                }
                return
            }

            let decoded = try JSONDecoder().decode(TopicWeaveResult.self, from: data)
            topicWeaveStore.finishWeaving(
                topicName: topicName,
                fingerprint: fingerprint,
                cardCount: cards.count,
                result: decoded
            )
        } catch {
            topicWeaveStore.failWeaving(topicName: topicName, message: "网络异常：\(error.localizedDescription)")
        }
    }

    private static let weaveStyleRegex = try? NSRegularExpression(pattern: "(?is)<(head|style|script)\\b[^>]*>.*?</\\1>")
    private static let weaveTagRegex = try? NSRegularExpression(pattern: "<[^>]+>")

    private static func extractPlainSummary(from html: String?) -> String {
        guard let html, !html.isEmpty else { return "" }
        var text = html
        if let weaveStyleRegex {
            text = weaveStyleRegex.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: " "
            )
        }
        if let weaveTagRegex {
            text = weaveTagRegex.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: " "
            )
        }
        let compact = text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return String(compact.prefix(700))
    }

    // MARK: - Multimodal Photo Note Extraction (DeepSeek-Flash Vision)

    private struct NoteImageExtractPayload: Encodable {
        let topicName: String
        let userNote: String
        let images: [String]
    }

    private struct NoteImageExtractReply: Decodable {
        let extractedText: String
        let combinedNote: String
        let model: String?
    }

    func extractNotesFromImages(
        topicName: String,
        userNote: String,
        images: [UIImage]
    ) async throws -> String {
        guard !images.isEmpty else {
            return userNote
        }

        let normalizedBase = Self.normalizeServerURL(serverBaseURLString)
        let token = KeychainTokenStore.loadToken().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedBase.isEmpty, !token.isEmpty,
              let url = URL(string: "\(normalizedBase)/api/v1/notes/extract-image") else {
            throw CardQaError.serverMessage("请先在设置中配置服务器地址与 API Token 后再使用拍照识图")
        }

        let dataURLs = images.prefix(3).compactMap { Self.compressImageToDataURL($0) }
        guard !dataURLs.isEmpty else {
            throw CardQaError.serverMessage("无法读取所选照片，请重试")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 35
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            NoteImageExtractPayload(
                topicName: topicName,
                userNote: userNote,
                images: dataURLs
            )
        )

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let err as URLError where err.code == .timedOut || err.code == .networkConnectionLost || err.code == .cannotConnectToHost {
            // One silent retry on a fresh connection when a backgrounded HTTP/2 socket goes stale.
            try? await Task.sleep(for: .milliseconds(600))
            (data, response) = try await URLSession.shared.data(for: request)
        }
        guard let http = response as? HTTPURLResponse else {
            throw CardQaError.network("服务端响应异常")
        }
        guard (200..<300).contains(http.statusCode) else {
            if let err = try? JSONDecoder().decode(CardQaErrorReply.self, from: data),
               let msg = err.message, !msg.isEmpty {
                throw CardQaError.serverMessage(msg)
            }
            throw CardQaError.serverMessage("识图失败（HTTP \(http.statusCode)）")
        }

        let decoded = try JSONDecoder().decode(NoteImageExtractReply.self, from: data)
        return decoded.combinedNote
    }

    private static func compressImageToDataURL(_ image: UIImage, maxDimension: CGFloat = 1280) -> String? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let longest = max(size.width, size.height)
        let targetImage: UIImage
        if longest > maxDimension {
            let scale = maxDimension / longest
            let newSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
            targetImage = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: newSize))
            }
        } else {
            targetImage = image
        }
        guard let jpeg = targetImage.jpegData(compressionQuality: 0.68) else { return nil }
        return "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
    }

    // MARK: - Account Authentication & AI Usage

    func signInWithApple(identityToken: String, displayName: String?) async -> String? {
        struct Payload: Encodable {
            let identityToken: String
            let displayName: String?
            let deviceName: String
        }
        return await performAuthRequest(
            path: "/api/v1/auth/apple",
            body: Payload(
                identityToken: identityToken,
                displayName: displayName,
                deviceName: UIDevice.current.name
            )
        )
    }

    func registerWithEmail(email: String, password: String, displayName: String?) async -> String? {
        struct Payload: Encodable {
            let email: String
            let password: String
            let displayName: String?
            let deviceName: String
        }
        return await performAuthRequest(
            path: "/api/v1/auth/register",
            body: Payload(
                email: email,
                password: password,
                displayName: displayName,
                deviceName: UIDevice.current.name
            )
        )
    }

    func signInWithEmail(email: String, password: String) async -> String? {
        struct Payload: Encodable {
            let email: String
            let password: String
            let deviceName: String
        }
        return await performAuthRequest(
            path: "/api/v1/auth/login",
            body: Payload(
                email: email,
                password: password,
                deviceName: UIDevice.current.name
            )
        )
    }

    func refreshUserProfile() async {
        let base = resolvedCloudBaseURL()
        let token = KeychainTokenStore.loadToken().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, !token.isEmpty,
              let url = URL(string: "\(base)/api/v1/auth/me") else {
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 15
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return
            }
            let profile = try JSONDecoder().decode(AuthUserProfile.self, from: data)
            persistUserProfile(profile)
        } catch {
            // Keep cached profile silently when offline
        }
    }

    func signOut() async {
        let base = resolvedCloudBaseURL()
        let token = KeychainTokenStore.loadToken().trimmingCharacters(in: .whitespacesAndNewlines)
        if !base.isEmpty, !token.isEmpty, let url = URL(string: "\(base)/api/v1/auth/logout") {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 10
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            _ = try? await URLSession.shared.data(for: req)
        }

        _ = saveToken("")
        persistUserProfile(nil)
        clearLocalCloudCache()
        autoSyncState = .idle
        lastStatusMessage = "已退出登录"
    }

    private func performAuthRequest<T: Encodable>(path: String, body: T) async -> String? {
        let base = resolvedCloudBaseURL()
        guard let url = URL(string: "\(base)\(path)") else {
            return "云端服务器地址无效"
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 25
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            req.httpBody = try JSONEncoder().encode(body)
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return "服务器响应异常"
            }
            guard (200..<300).contains(http.statusCode) else {
                if let err = try? JSONDecoder().decode(CardQaErrorReply.self, from: data),
                   let msg = err.message, !msg.isEmpty {
                    return msg
                }
                return "登录失败（HTTP \(http.statusCode)）"
            }
            let reply = try JSONDecoder().decode(AuthAPIResponse.self, from: data)
            let switchingAccount = currentUser != nil && currentUser?.id != reply.user.id
            if switchingAccount {
                clearLocalCloudCache()
            }
            guard saveToken(reply.accessToken) else {
                return "无法保存登录凭据到 Keychain"
            }
            persistUserProfile(reply.user)
            if serverBaseURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                serverBaseURLString = base
            }
            _ = syncStore.resetCursorForServerChange()
            lastStatusMessage = reply.claimedLegacyOwner ? "欢迎回来，已自动关联全部历史记录" : "登录成功"
            Task { await syncNow(silent: true) }
            return nil
        } catch {
            return "网络错误：\(error.localizedDescription)"
        }
    }

    private func resolvedCloudBaseURL() -> String {
        let normalized = Self.normalizeServerURL(serverBaseURLString)
        return normalized.isEmpty ? Self.defaultCloudServerURL : normalized
    }

    private func persistUserProfile(_ profile: AuthUserProfile?) {
        currentUser = profile
        if let profile, let data = try? JSONEncoder().encode(profile) {
            UserDefaults.standard.set(data, forKey: Self.cachedUserProfileKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.cachedUserProfileKey)
        }
    }

    private func clearLocalCloudCache() {
        do {
            try modelContext.delete(model: LocalReviewCard.self)
            try modelContext.delete(model: LocalStudySession.self)
            try modelContext.delete(model: LocalStudyTask.self)
            try modelContext.delete(model: LocalSyncMetadata.self)
            try modelContext.save()
        } catch {
            Self.migrationLog.error("Failed to clear local cloud cache: \(error.localizedDescription)")
        }
    }
}
