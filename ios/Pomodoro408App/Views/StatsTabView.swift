import SwiftUI

struct StatsTabView: View {
    var body: some View {
        ZStack {
            MonolithCanvasBackground()

            KnowledgeMapView()
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 8)
        }
    }
}
