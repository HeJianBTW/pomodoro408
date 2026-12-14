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
                Section("云端配置") {
                    TextField("服务器地址（如 https://pomodoro.example.com）", text: Binding(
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

                    SecureField("API Token（存 Keychain）", text: $tokenInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("保存 Token") {
                        if coordinator.saveToken(tokenInput) {
                            pingResultMessage = "Token 已安全写入 Keychain"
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

                Section {
                    Toggle("总结后自动生成复习卡", isOn: Binding(
                        get: { coordinator.autoGenerateReviewCards },
                        set: { coordinator.autoGenerateReviewCards = $0 }
                    ))
                } header: {
                    Text("AI 复习卡")
                } footer: {
                    Text("开启后，结束计时并填写总结时，云端会自动生成图文复习卡；未写总结则不触发。")
                }

                Section {
                    LabeledContent("自动上传", value: coordinator.isCloudConfigured ? "已开启" : "未配置")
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
                    .disabled(coordinator.isSyncing)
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
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        if let error = coordinator.submitServerAddress(serverAddressDraft ?? coordinator.serverBaseURLString) {
                            pingResultMessage = error
                        } else {
                            dismiss()
                        }
                    }
                }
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
}
