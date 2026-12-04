import SwiftUI
import WebKit

struct ReviewHtmlWebView: UIViewRepresentable {
    let html: String
    let colorScheme: ColorScheme

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.scrollView.alwaysBounceHorizontal = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let key = "\(colorScheme == .dark ? "dark" : "light")::\(html.hashValue)::\(html.count)"
        guard context.coordinator.lastLoadedKey != key else { return }
        context.coordinator.lastLoadedKey = key
        webView.loadHTMLString(Self.prepareHtml(html, colorScheme: colorScheme), baseURL: nil)
    }

    private static func prepareHtml(_ rawHtml: String, colorScheme: ColorScheme) -> String {
        let isDark = colorScheme == .dark
        let overrideCss: String
        if isDark {
            overrideCss = """
            <style id="pomodoro408-theme">
            :root {
              color-scheme: dark;
              --foreground: #f3f5f8;
              --muted-foreground: #9aa4b2;
              --card: #22242a;
              --secondary: #282b33;
              --border: rgba(255, 255, 255, 0.09);
              --radius: 18px;
            }
            html, body {
              background: transparent !important;
              margin: 0 !important;
              padding: 0 !important;
              max-width: 100% !important;
              overflow-x: hidden !important;
              -webkit-text-size-adjust: 100%;
            }
            main {
              padding: 18px 16px 40px !important;
              max-width: 100% !important;
            }
            svg { max-width: 100% !important; height: auto !important; }
            </style>
            """
        } else {
            overrideCss = """
            <style id="pomodoro408-theme">
            :root {
              color-scheme: light;
              --foreground: #16181d;
              --muted-foreground: #5a6270;
              --card: #f6f7f9;
              --secondary: #eef0f4;
              --border: rgba(22, 24, 29, 0.09);
              --radius: 18px;
            }
            html, body {
              background: transparent !important;
              margin: 0 !important;
              padding: 0 !important;
              max-width: 100% !important;
              overflow-x: hidden !important;
              -webkit-text-size-adjust: 100%;
            }
            main {
              padding: 18px 16px 40px !important;
              max-width: 100% !important;
            }
            svg { max-width: 100% !important; height: auto !important; }
            </style>
            """
        }

        if let range = rawHtml.range(of: "</head>", options: .caseInsensitive) {
            var copy = rawHtml
            copy.insert(contentsOf: overrideCss, at: range.lowerBound)
            return copy
        }
        return "<!DOCTYPE html><html lang=\"zh-CN\"><head><meta charset=\"UTF-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">\(overrideCss)</head><body>\(rawHtml)</body></html>"
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastLoadedKey: String?

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            // Allow initial loadHTMLString (about:blank) and in-page anchors; block external URLs offline
            if navigationAction.navigationType == .linkActivated {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
