import Pomodoro408Core
import SwiftData
import SwiftUI

@main
struct Pomodoro408App: App {
    private let container: ModelContainer
    @State private var coordinator: AppCoordinator

    init() {
        let schema = Schema([
            LocalStudySession.self,
            LocalReviewCard.self,
            LocalStudyTask.self,
            LocalActiveTimerState.self,
            LocalSyncMetadata.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            let modelContainer = try ModelContainer(for: schema, configurations: [config])
            self.container = modelContainer
            let appCoordinator = AppCoordinator(modelContext: modelContainer.mainContext)
            #if DEBUG
            Self.applyDebugLaunchArguments(coordinator: appCoordinator, context: modelContainer.mainContext)
            #endif
            _coordinator = State(initialValue: appCoordinator)
        } catch {
            fatalError("Failed to initialize SwiftData ModelContainer: \(error)")
        }
    }

    #if DEBUG
    @MainActor
    private static func applyDebugLaunchArguments(coordinator: AppCoordinator, context: ModelContext) {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-openReviewTab") {
            coordinator.selectedTab = .review
        } else if args.contains("-openHistoryTab") {
            coordinator.selectedTab = .history
        } else if args.contains("-openMapTab") {
            coordinator.selectedTab = .stats
        }
        if let dirIdx = args.firstIndex(of: "-seedReviewDir"), dirIdx + 1 < args.count {
            let dir = args[dirIdx + 1]
            let seeds: [(id: String, subject: Subject408, tag: String, seconds: Int, ago: TimeInterval, file: String, note: String)] = [
                (
                    "00000000-0000-4000-8000-000000000408", .OS, "操作系统 · 进程同步", 2520, 1200,
                    "visual-recap-os-sync.html",
                    "并行与并发、死锁四必要条件、信号量 empty=5 与奇偶分流。"
                ),
                (
                    "00000000-0000-4000-8000-000000000409", .CN, "计网 · 物理层编码", 1800, 7200,
                    "visual-recap-v3-demo.html",
                    "#刷题 物理层编码共 5 种：不归零 NRZ、归零 RZ、曼彻斯特、差分曼彻斯特，已补全 NRZI。"
                ),
                (
                    "00000000-0000-4000-8000-000000000410", .CN, "计网 · 体系结构", 2040, 86400,
                    "visual-recap-cn-demo.html",
                    "#刷题 阿帕网出现最早，N层向N+1层提供服务，OSI七层/五层/四层，服务垂直协议水平。"
                )
            ]
            for item in seeds {
                let fullPath = (dir as NSString).appendingPathComponent(item.file)
                guard let html = try? String(contentsOfFile: fullPath, encoding: .utf8) else { continue }
                let sid = item.id
                let desc = FetchDescriptor<LocalStudySession>(predicate: #Predicate { $0.id == sid })
                if let existing = try? context.fetch(desc).first {
                    existing.reviewHtml = html
                    existing.reviewStatus = item.id.hasSuffix("410") ? .REVIEWED : .PENDING
                    if item.id.hasSuffix("410") {
                        existing.reviewCount = max(1, existing.reviewCount)
                    }
                } else if let end = try? UtcTimestamp.format(Date().addingTimeInterval(-item.ago)),
                          let start = try? UtcTimestamp.format(Date().addingTimeInterval(-item.ago - Double(item.seconds))) {
                    let isReviewedSeed = item.id.hasSuffix("410")
                    let dto = StudySessionDTO(
                        id: sid,
                        subject: item.subject,
                        topicTag: item.tag,
                        mode: .STOPWATCH,
                        status: .COMPLETED,
                        plannedMinutes: 0,
                        actualSeconds: item.seconds,
                        startedAt: start,
                        endedAt: end,
                        note: item.note,
                        source: .IOS,
                        createdAt: end,
                        updatedAt: end,
                        reviewHtml: html,
                        reviewStatus: isReviewedSeed ? .REVIEWED : .PENDING,
                        reviewCount: isReviewedSeed ? 1 : 0
                    )
                    context.insert(LocalStudySession(dto: dto, localRevision: 1, syncState: .SYNCED))
                }
            }
            try? context.save()
        }
    }
    #endif

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(coordinator)
                .modelContainer(container)
        }
    }
}

private struct RootTabView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        @Bindable var bindableCoordinator = coordinator
        TabView(selection: $bindableCoordinator.selectedTab) {
            TimerTabView()
                .tabItem { Label("计时", systemImage: "stopwatch") }
                .tag(AppTab.timer)

            ReviewTabView()
                .tabItem { Label("复习", systemImage: "rectangle.stack") }
                .tag(AppTab.review)

            HistoryTabView()
                .tabItem { Label("记录", systemImage: "list.bullet.rectangle") }
                .tag(AppTab.history)

            StatsTabView()
                .tabItem { Label("脉络", systemImage: "point.3.connected.trianglepath.dotted") }
                .tag(AppTab.stats)
        }
        .tint(MonolithPalette.accent(for: colorScheme))
        .modifier(NativeTabBarMinimizeModifier())
        .sheet(isPresented: $bindableCoordinator.isAuthSheetPresented) {
            AccountAuthSheet()
                .environment(coordinator)
        }
        .onOpenURL { url in
            if url.scheme == "pomodoro408" {
                coordinator.selectedTab = .timer
                coordinator.isSettingsPresented = false
            }
        }
        .task(id: scenePhase == .active ? coordinator.syncConnectionVersion : nil) {
            if scenePhase == .active { await coordinator.watchSyncEvents() }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await coordinator.monitorNetwork() }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                coordinator.loadAndReconcileActiveTimer()
                coordinator.triggerAutoSync()
            }
        }
    }
}

private struct NativeTabBarMinimizeModifier: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            content
        }
        #else
        content
        #endif
    }
}
