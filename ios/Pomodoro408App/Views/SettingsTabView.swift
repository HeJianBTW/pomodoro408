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
    @Query private var syncMetaList: [LocalSyncMetadata]
    @Query(filter: #Predicate<LocalStudyTask> { $0.syncStateRaw == "PENDING" })
    private var pendingTasks: [LocalStudyTask]
    @Query(filter: #Predicate<LocalStudySession> { $0.syncStateRaw == "PENDING" })
    private var pendingSessions: [LocalStudySession]

    @State private var tokenInput: String = KeychainTokenStore.loadToken()
    @State private var pingResultMessage: String?
    @State private var isTestingPing = false
    @State private var showExporter = false
    @State private var exportDocument = BackupJSONDocument(data: Data())
    @State private var exportError: String?

    private var metadata: LocalSyncMetadata? { syncMetaList.first }
    private var pendingTotal: Int { pendingTasks.count + pendingSessions.count }

    var body: some View {
        NavigationStack {
            Form {
                Section("云端同步配置") {
                    TextField("Server Base URL（如 https://api.example.com）", text: Binding(
                        get: { coordinator.serverBaseURLString },
                        set: { coordinator.serverBaseURLString = $0 }
                    ))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                    SecureField("API Token（存 Keychain）", text: $tokenInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("保存 Token 到 Keychain") {
                        if KeychainTokenStore.saveToken(tokenInput) {
                            pingResultMessage = "Token 已安全写入 Keychain"
                        } else {
                            pingResultMessage = "写入 Keychain 失败，请重试"
                        }
                    }

                    Button {
                        guard KeychainTokenStore.saveToken(tokenInput) else {
                            pingResultMessage = "写入 Keychain 失败，已取消连接测试"
                            return
                        }
                        isTestingPing = true
                        Task {
                            pingResultMessage = await coordinator.testConnection(
                                baseURLString: coordinator.serverBaseURLString,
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

                Section("同步状态") {
                    LabeledContent("上次同步时间", value: metadata?.lastSyncAt ?? "从未同步")
                    LabeledContent("待同步条数", value: "\(pendingTotal)")
                    LabeledContent("同步游标", value: "#\(metadata?.lastSyncSeq ?? 0)")
                    if let lastError = metadata?.lastError, !lastError.isEmpty {
                        Text("最近错误：\(lastError)")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    Button {
                        Task { await coordinator.syncNow() }
                    } label: {
                        HStack {
                            Text("立即同步")
                            if coordinator.isSyncing {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(coordinator.isSyncing)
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
            .navigationTitle("设置与同步")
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
