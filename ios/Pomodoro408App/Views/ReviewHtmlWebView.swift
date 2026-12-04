import SwiftUI
import UIKit
import WebKit

struct ReviewHtmlWebView: UIViewRepresentable {
    let html: String
    let colorScheme: ColorScheme
    @Binding var dynamicHeight: CGFloat

    init(html: String, colorScheme: ColorScheme, dynamicHeight: Binding<CGFloat>? = nil) {
        self.html = html
        self.colorScheme = colorScheme
        self._dynamicHeight = dynamicHeight ?? .constant(0)
    }

    private var usesDynamicHeight: Bool {
        dynamicHeight > 0 || true
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(heightBinding: $dynamicHeight)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.userContentController.add(context.coordinator, name: "heightChanged")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.scrollView.showsVerticalScrollIndicator = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let key = "\(colorScheme == .dark ? "dark" : "light")::\(html.hashValue)::\(html.count)"
        guard context.coordinator.lastLoadedKey != key else { return }
        context.coordinator.lastLoadedKey = key
        webView.loadHTMLString(Self.prepareHtml(html, colorScheme: colorScheme), baseURL: nil)
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "heightChanged")
    }

    private static func prepareHtml(_ rawHtml: String, colorScheme: ColorScheme) -> String {
        let isDark = colorScheme == .dark
        let themeVars = isDark
            ? """
              color-scheme: dark;
              --foreground: #f3f5f8;
              --muted-foreground: #9aa4b2;
              --card: #22242a;
              --secondary: #282b33;
              --border: rgba(255, 255, 255, 0.09);
              --radius: 16px;
              """
            : """
              color-scheme: light;
              --foreground: #16181d;
              --muted-foreground: #5a6270;
              --card: #f6f7f9;
              --secondary: #eef0f4;
              --border: rgba(22, 24, 29, 0.09);
              --radius: 16px;
              """

        let injected = """
        <style id="pomodoro408-theme">
        :root { \(themeVars) }
        html, body {
          background: transparent !important;
          margin: 0 !important;
          padding: 0 !important;
          max-width: 100% !important;
          overflow-x: hidden !important;
          font-size: 16px !important;
          -webkit-text-size-adjust: 100%;
        }
        main {
          padding: 16px 14px 36px !important;
          max-width: 100% !important;
          zoom: 1.1;
        }
        .fig {
          background: transparent !important;
          border: none !important;
          padding: 6px 0 !important;
          margin: 12px 0 !important;
        }
        svg { max-width: 100% !important; height: auto !important; }
        </style>
        <script>
        (function() {
          function postHeight() {
            var h = Math.ceil(Math.max(
              document.body ? document.body.scrollHeight : 0,
              document.documentElement ? document.documentElement.scrollHeight : 0
            ) * 1.1);
            if (h > 100 && window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.heightChanged) {
              window.webkit.messageHandlers.heightChanged.postMessage(h);
            }
          }
          window.addEventListener('load', postHeight);
          document.addEventListener('toggle', function() { setTimeout(postHeight, 30); }, true);
          if (window.ResizeObserver) {
            new ResizeObserver(postHeight).observe(document.documentElement);
          }
          setTimeout(postHeight, 80);
          setTimeout(postHeight, 300);
        })();
        </script>
        """

        if let range = rawHtml.range(of: "</head>", options: .caseInsensitive) {
            var copy = rawHtml
            copy.insert(contentsOf: injected, at: range.lowerBound)
            return copy
        }
        return "<!DOCTYPE html><html lang=\"zh-CN\"><head><meta charset=\"UTF-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">\(injected)</head><body>\(rawHtml)</body></html>"
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var lastLoadedKey: String?
        private let heightBinding: Binding<CGFloat>

        init(heightBinding: Binding<CGFloat>) {
            self.heightBinding = heightBinding
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "heightChanged" else { return }
            let reported: CGFloat
            if let num = message.body as? CGFloat {
                reported = num
            } else if let num = message.body as? Double {
                reported = CGFloat(num)
            } else if let num = message.body as? Int {
                reported = CGFloat(num)
            } else {
                return
            }
            let clamped = max(320, reported)
            if abs(heightBinding.wrappedValue - clamped) > 4 {
                DispatchQueue.main.async {
                    self.heightBinding.wrappedValue = clamped
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript("Math.ceil(document.documentElement.scrollHeight * 1.1)") { [weak self] result, _ in
                guard let self, let num = result as? Double, num > 100 else { return }
                let clamped = CGFloat(num)
                if abs(self.heightBinding.wrappedValue - clamped) > 4 {
                    DispatchQueue.main.async {
                        self.heightBinding.wrappedValue = clamped
                    }
                }
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
