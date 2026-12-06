import Pomodoro408Core
import SwiftUI
import WebKit

struct CNKnowledgeMapPreview: UIViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let progress: [String: KnowledgeNodeProgress]
    let onOpenCard: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onOpenCard: onOpenCard)
    }

    func makeUIView(context: Context) -> WKWebView {
        let content = WKUserContentController()
        content.add(context.coordinator, name: "knowledgeMap")
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = content
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.scrollView.isScrollEnabled = false
        view.navigationDelegate = context.coordinator
        guard let url = Bundle.main.url(forResource: "CNKnowledgeMap", withExtension: "html") else {
            preconditionFailure("CNKnowledgeMap.html missing from application resources")
        }
        view.loadFileURL(url, allowingReadAccessTo: url)
        context.coordinator.update(progress: progress, reduceMotion: reduceMotion, in: view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onOpenCard = onOpenCard
        context.coordinator.update(progress: progress, reduceMotion: reduceMotion, in: view)
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var onOpenCard: (String) -> Void
        private var progressScript = "window.updateKnowledgeProgress && window.updateKnowledgeProgress({});"
        private var reduceMotion = false


        init(onOpenCard: @escaping (String) -> Void) {
            self.onOpenCard = onOpenCard
        }

        func update(progress: [String: KnowledgeNodeProgress], reduceMotion: Bool, in webView: WKWebView) {
            var payload: [String: [String: String]] = [:]
            for (id, node) in progress {
                var value = ["state": node.state.rawValue]
                if let cardId = node.linkedCardIds.first { value["cardId"] = cardId }
                payload[id] = value
            }
            do {
                let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
                guard let json = String(data: data, encoding: .utf8) else {
                    throw CocoaError(.fileReadInapplicableStringEncoding)
                }
                progressScript = "window.updateKnowledgeProgress && window.updateKnowledgeProgress(\(json));"
                self.reduceMotion = reduceMotion
                apply(to: webView)
            } catch {
                NSLog("[KnowledgeMap] Progress serialization failed: %@", error.localizedDescription)
            }
        }

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard message.name == "knowledgeMap",
                  let body = message.body as? [String: String],
                  body["action"] == "openCard",
                  let id = body["id"] else { return }
            onOpenCard(id)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            apply(to: webView)
        }

        private func apply(to webView: WKWebView) {
            let script = "window.nativeReduceMotion = \(reduceMotion); \(progressScript)"
            webView.evaluateJavaScript(script) { _, error in
                if let error {
                    NSLog("[KnowledgeMap] State update failed: %@", error.localizedDescription)
                }
            }
        }
    }
}
