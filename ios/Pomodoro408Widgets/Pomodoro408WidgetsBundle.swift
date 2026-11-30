import SwiftUI
import WidgetKit

@main
struct Pomodoro408WidgetsBundle: WidgetBundle {
    var body: some Widget {
        #if canImport(ActivityKit)
        PomodoroLiveActivityWidget()
        #endif
    }
}
