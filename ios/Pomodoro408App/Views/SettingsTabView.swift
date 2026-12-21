import Pomodoro408Core
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct BackupJSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct SettingsTabView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @Query private var syncMetaList: [LocalSyncMetadata]
    @Query(filter: #Predicate<LocalStudySession> { $0.syncStateRaw == "PENDING" })
    private var pendingSessions: [LocalStudySession]

    @State private var tokenInput: String = KeychainTokenStore.loadToken()
    @State private var pingResultMessage: String?
    @State private var isTestingPing = false
    @State private var showExporter = false
    @State private var exportDocument = BackupJSONDocument(data: Data())
    @State private var exportError: String?
    @State private var serverAddressDraft: String?
    @State private var showAuthSheet = false
    @State private var showSignOutConfirm = false
    @State private var isRefreshingProfile = false

    private var metadata: LocalSyncMetadata? { syncMetaList.first }

    private var formattedLastSyncTime: String {
        guard let raw = metadata?.lastSyncAt, !raw.isEmpty else {
            return "尚未同步"
        }
        return UtcTimestamp.formatUtcToLocalDateTime(raw)
    }

    var body: some View {
        NavigationStack {
            Form {
                accountSection

                if let user = coordinator.currentUser {
                    usageSection(user.usage)
                }

                Section {
                    Toggle("总结后自动生成复习卡", isOn: Binding(
                        get: { coordinator.autoGenerateReviewCards },
                        set: { coordinator.autoGenerateReviewCards = $0 }
                    ))
                } header: {
                    Text("AI 复习卡")
                } footer: {
                    Text("开启后，结束计时并填写总结或拍照笔记时，云端会自动生成图文复习卡；未写总结则不触发。")
                }

                Section {
                    LabeledContent("云端同步", value: coordinator.isCloudConfigured ? "已开启" : "未登录")
                    LabeledContent("上次同步", value: formattedLastSyncTime)
                    if !pendingSessions.isEmpty {
                        LabeledContent("待上传记录", value: "\(pendingSessions.count) 条")
                    }
                    if let lastError = metadata?.lastError, !lastError.isEmpty {
                        Text("最近异常：\(lastError)")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    Button {
                        Task { await coordinator.syncNow(silent: false) }
                    } label: {
                        HStack {
                            Text("手动触发同步")
                            if coordinator.isSyncing {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(coordinator.isSyncing || !coordinator.isCloudConfigured)
                } header: {
                    Text("自动同步")
                } footer: {
                    Text("每次结束计时并保存后，记录会自动在后台上传；离线时暂存本地并在恢复网络后自动补传。")
                }

                Section("本地备份") {
                    Button("导出本地 JSON 备份") {
                        do {
                            exportDocument = BackupJSONDocument(data: try coordinator.exportLocalBackupJSON())
                            exportError = nil
                            showExporter = true
                        } catch {
                            exportError = "导出失败：\(error.localizedDescription)"
                        }
                    }
                    if let exportError {
                        Text(exportError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section("云端服务器（高级）") {
                    TextField("服务器地址（如 https://pomodoro.hjcloud.online）", text: Binding(
                        get: { serverAddressDraft ?? coordinator.serverBaseURLString },
                        set: { serverAddressDraft = $0 }
                    ))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                    Button("保存服务器地址") {
                        pingResultMessage = coordinator.submitServerAddress(serverAddressDraft ?? coordinator.serverBaseURLString)
                            ?? "服务器地址已保存"
                    }

                    SecureField("手动 API Token（存 Keychain）", text: $tokenInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("保存 Token") {
                        if coordinator.saveToken(tokenInput) {
                            pingResultMessage = "Token 已安全写入 Keychain"
                            Task { await coordinator.refreshUserProfile() }
                        } else {
                            pingResultMessage = "写入 Keychain 失败，请重试"
                        }
                    }

                    Button {
                        guard coordinator.saveToken(tokenInput) else {
                            pingResultMessage = "写入 Keychain 失败，已取消连接测试"
                            return
                        }
                        isTestingPing = true
                        Task {
                            pingResultMessage = await coordinator.testConnection(
                                baseURLString: serverAddressDraft ?? coordinator.serverBaseURLString,
                                token: KeychainTokenStore.loadToken()
                            )
                            isTestingPing = false
                        }
                    } label: {
                        HStack {
                            Text("测试连接")
                            if isTestingPing {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isTestingPing)

                    if let pingResultMessage {
                        Text(pingResultMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        if let draft = serverAddressDraft,
                           let error = coordinator.submitServerAddress(draft) {
                            pingResultMessage = error
                        } else {
                            dismiss()
                        }
                    }
                }
            }
            .task {
                if coordinator.isCloudConfigured {
                    await coordinator.refreshUserProfile()
                }
            }
            .sheet(isPresented: $showAuthSheet) {
                AccountAuthSheet()
                    .environment(coordinator)
            }
            .alert("确定退出登录？", isPresented: $showSignOutConfirm) {
                Button("取消", role: .cancel) {}
                Button("退出登录", role: .destructive) {
                    Task {
                        await coordinator.signOut()
                        tokenInput = ""
                    }
                }
            } message: {
                Text("退出后将清空本机已同步的云端缓存，重新登录同一账户即可恢复全部记录。")
            }
            .fileExporter(
                isPresented: $showExporter,
                document: exportDocument,
                contentType: .json,
                defaultFilename: "pomodoro408-backup"
            ) { result in
                if case .failure(let error) = result {
                    exportError = "保存备份失败：\(error.localizedDescription)"
                }
            }
        }
    }

    @ViewBuilder
    private var accountSection: some View {
        Section {
            if let user = coordinator.currentUser {
                HStack(spacing: 12) {
                    Image(systemName: user.appleLinked ? "apple.logo" : "person.crop.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .background(Color.primary.opacity(0.08), in: Circle())

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(user.displayName?.isEmpty == false ? user.displayName! : "Sumi 用户")
                                .font(.headline)
                            Text(user.tier == "UNLIMITED" ? "无限额度" : "标准版")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.16), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }
                        Text(user.email ?? (user.appleLinked ? "已通过 Apple ID 登录" : "账户 ID: \(user.id.prefix(8))"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

                Button(role: .destructive) {
                    showSignOutConfirm = true
                } label: {
                    Text("退出登录")
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("尚未登录 Sumi 账户")
                        .font(.headline)
                    Text("登录后即享云端统一 AI 密钥（拍照识图、自动视觉复习卡、Sumi 答疑与跨设备同步），无需手动配置 API Key。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)

                Button {
                    showAuthSheet = true
                } label: {
                    Label("使用 Apple ID 或邮箱登录", systemImage: "person.badge.key.fill")
                        .font(.headline)
                }
            }
        } header: {
            Text("Sumi 账户")
        }
    }

    @ViewBuilder
    private func usageSection(_ usage: AuthUsageSummary) -> some View {
        Section {
            LabeledContent("今日 AI 调用", value: "\(usage.todayCalls) 次")
            LabeledContent("本月 AI 调用", value: "\(usage.monthCalls) 次")
            LabeledContent("累计 AI 调用", value: "\(usage.totalCalls) 次")
            LabeledContent(
                "当前限额",
                value: usage.dailyQuota < 0 ? "暂不限制（仅统计）" : "每日 \(usage.dailyQuota) 次"
            )

            let vision = usage.byFeature["VISION_EXTRACT"] ?? 0
            let autoCard = usage.byFeature["AUTO_CARD"] ?? 0
            let qa = usage.byFeature["CARD_QA"] ?? 0
            let weave = usage.byFeature["TOPIC_WEAVE"] ?? 0

            HStack {
                Text("分类明细")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("识图 \(vision) · 制卡 \(autoCard) · 答疑 \(qa) · 脉络 \(weave)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Button {
                isRefreshingProfile = true
                Task {
                    await coordinator.refreshUserProfile()
                    isRefreshingProfile = false
                }
            } label: {
                HStack {
                    Text("刷新用量统计")
                    if isRefreshingProfile {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isRefreshingProfile)
        } header: {
            Text("云端 AI 用量")
        } footer: {
            Text("AI 模型密钥由云端统一提供并按账户独立统计。")
        }
    }
}
