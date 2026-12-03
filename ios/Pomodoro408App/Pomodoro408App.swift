import SwiftData
import SwiftUI

@main
struct Pomodoro408App: App {
    private let container: ModelContainer
    @State private var coordinator: AppCoordinator

    init() {
        let schema = Schema([
            LocalStudySession.self,
            LocalStudyTask.self,
            LocalActiveTimerState.self,
            LocalSyncMetadata.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            let modelContainer = try ModelContainer(for: schema, configurations: [config])
            self.container = modelContainer
            _coordinator = State(initialValue: AppCoordinator(modelContext: modelContainer.mainContext))
        } catch {
            fatalError("Failed to initialize SwiftData ModelContainer: \(error)")
        }
    }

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

            HistoryTabView()
                .tabItem { Label("记录", systemImage: "list.bullet.rectangle") }
                .tag(AppTab.history)

            StatsTabView()
                .tabItem { Label("统计", systemImage: "chart.bar.xaxis") }
                .tag(AppTab.stats)
        }
        .tint(MonolithPalette.accent(for: colorScheme))
        .onOpenURL { url in
            if url.scheme == "pomodoro408" {
                coordinator.selectedTab = .timer
                coordinator.isSettingsPresented = false
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                coordinator.loadAndReconcileActiveTimer()
                coordinator.triggerAutoSync()
            }
        }
    }
}
