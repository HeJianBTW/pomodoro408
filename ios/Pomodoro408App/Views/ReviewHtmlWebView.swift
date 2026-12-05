import SwiftUI
import UIKit
import WebKit

struct ReviewHtmlWebView: UIViewRepresentable {
    let documentId: String
    let html: String
    let colorScheme: ColorScheme
    var topContentInset: CGFloat = 0
    var isSwiping: Bool = false
    var onScrollImmersionChanged: ((Bool) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(onScrollImmersionChanged: onScrollImmersionChanged)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.scrollView.delegate = context.coordinator
        webView.isOpaque = true
        applyBackground(to: webView, scheme: colorScheme)
        context.coordinator.lastColorScheme = colorScheme
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.scrollView.alwaysBounceHorizontal = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.layer.cornerCurve = .continuous
        webView.layer.masksToBounds = true
        if topContentInset > 0 {
            webView.scrollView.contentInset = UIEdgeInsets(top: topContentInset, left: 0, bottom: 0, right: 0)
            webView.scrollView.verticalScrollIndicatorInsets = UIEdgeInsets(top: topContentInset, left: 0, bottom: 0, right: 0)
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onScrollImmersionChanged = onScrollImmersionChanged

        // Flip CALayer cornerRadius as a boolean state (once at drag start/end) instead of per-frame SwiftUI clipShape offscreen passes.
        let targetRadius: CGFloat = isSwiping ? 28 : 0
        if webView.layer.cornerRadius != targetRadius {
            webView.layer.cornerRadius = targetRadius
        }
        // Freeze vertical WebView bounce while actively swiping horizontally so the two gestures never fight.
        if webView.scrollView.isScrollEnabled == isSwiping {
            webView.scrollView.isScrollEnabled = !isSwiping
        }

        if abs(webView.scrollView.contentInset.top - topContentInset) > 0.5 {
            let wasAtTop = webView.scrollView.contentOffset.y <= -webView.scrollView.contentInset.top + 4
            webView.scrollView.contentInset = UIEdgeInsets(top: topContentInset, left: 0, bottom: 0, right: 0)
            webView.scrollView.verticalScrollIndicatorInsets = UIEdgeInsets(top: topContentInset, left: 0, bottom: 0, right: 0)
            if wasAtTop {
                webView.scrollView.setContentOffset(CGPoint(x: 0, y: -topContentInset), animated: false)
            }
        }

        if context.coordinator.lastColorScheme != colorScheme {
            context.coordinator.lastColorScheme = colorScheme
            applyBackground(to: webView, scheme: colorScheme)
        }

        let key = "\(colorScheme == .dark ? "d" : "l")::\(documentId)"
        guard context.coordinator.lastLoadedKey != key else { return }

        let prepared = Self.prepareHtml(html, colorScheme: colorScheme)
        context.coordinator.lastLoadedKey = key
        context.coordinator.lastPreparedHtml = prepared
        context.coordinator.resetScrollTracking()
        webView.scrollView.setContentOffset(CGPoint(x: 0, y: -topContentInset), animated: false)
        webView.loadHTMLString(prepared, baseURL: nil)
    }

    private func applyBackground(to webView: WKWebView, scheme: ColorScheme) {
        let bgColor = scheme == .dark
            ? UIColor(red: 17.0 / 255.0, green: 18.0 / 255.0, blue: 20.0 / 255.0, alpha: 1)
            : UIColor(red: 246.0 / 255.0, green: 247.0 / 255.0, blue: 249.0 / 255.0, alpha: 1)
        webView.backgroundColor = bgColor
        webView.underPageBackgroundColor = bgColor
        webView.scrollView.backgroundColor = bgColor
    }

    private static func prepareHtml(_ rawHtml: String, colorScheme: ColorScheme) -> String {
        let isDark = colorScheme == .dark
        let bgHex = isDark ? "#111214" : "#f6f7f9"
        let themeVars = isDark
            ? """
              color-scheme: dark;
              --foreground: #f3f5f8;
              --muted-foreground: #9aa4b2;
              --card: #1b1c20;
              --secondary: #24262d;
              --border: rgba(255, 255, 255, 0.09);
              --radius: 16px;
              """
            : """
              color-scheme: light;
              --foreground: #16181d;
              --muted-foreground: #5a6270;
              --card: #ffffff;
              --secondary: #eef0f4;
              --border: rgba(22, 24, 29, 0.09);
              --radius: 16px;
              """

        // Strict CSP blocks remote script execution, external fetches, and data exfiltration from AI-generated HTML.
        let headInject = """
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; connect-src 'none';">
        <style id="pomodoro408-theme">
        :root { \(themeVars) }
        html, body {
          background: \(bgHex) !important;
          margin: 0 !important;
          padding: 0 !important;
          max-width: 100% !important;
          overflow-x: hidden !important;
          font-size: 16px !important;
          line-height: 1.68 !important;
          -webkit-text-size-adjust: 100%;
        }
        main {
          padding: 12px 16px 112px !important;
          max-width: 100% !important;
        }
        h1 { font-size: 22px !important; line-height: 1.32 !important; }
        h2 { font-size: 17px !important; line-height: 1.38 !important; }
        p, li, summary, .lede, .callout, .quiz-ans { font-size: 15px !important; }
        .fig {
          background: transparent !important;
          border: none !important;
          padding: 6px 0 !important;
          margin: 12px 0 !important;
        }
        svg { max-width: 100% !important; height: auto !important; }
        </style>
        """

        if let range = rawHtml.range(of: "</head>", options: .caseInsensitive) {
            var copy = rawHtml
            copy.insert(contentsOf: headInject, at: range.lowerBound)
            return copy
        }
        return "<!DOCTYPE html><html lang=\"zh-CN\"><head><meta charset=\"UTF-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">\(headInject)</head><body>\(rawHtml)</body></html>"
    }

    final class Coordinator: NSObject, WKNavigationDelegate, UIScrollViewDelegate {
        var lastLoadedKey: String?
        var lastColorScheme: ColorScheme?
        var lastPreparedHtml: String?
        var onScrollImmersionChanged: ((Bool) -> Void)?
        private var lastOffsetY: CGFloat = 0
        private var isImmersive = false

        init(onScrollImmersionChanged: ((Bool) -> Void)?) {
            self.onScrollImmersionChanged = onScrollImmersionChanged
        }

        func resetScrollTracking() {
            lastOffsetY = 0
            if isImmersive {
                isImmersive = false
                let cb = onScrollImmersionChanged
                DispatchQueue.main.async {
                    cb?(false)
                }
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            let y = scrollView.contentOffset.y + scrollView.contentInset.top
            let delta = y - lastOffsetY
            lastOffsetY = y

            if y <= 16 {
                if isImmersive {
                    isImmersive = false
                    onScrollImmersionChanged?(false)
                }
                return
            }

            if delta > 8, y > 36, !isImmersive {
                isImmersive = true
                onScrollImmersionChanged?(true)
            } else if delta < -12, isImmersive {
                isImmersive = false
                onScrollImmersionChanged?(false)
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            // Only allow initial in-memory HTML loads (about:blank); cancel link clicks & script-driven navigations.
            if let url = navigationAction.request.url, url.absoluteString != "about:blank" {
                decisionHandler(.cancel)
                return
            }
            if navigationAction.navigationType == .linkActivated {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            lastLoadedKey = nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            lastLoadedKey = nil
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            // Auto-recover if iOS jettisons the WebKit content process under memory pressure.
            if let html = lastPreparedHtml {
                webView.loadHTMLString(html, baseURL: nil)
            } else {
                lastLoadedKey = nil
            }
        }
    }
}

/// Unified full-screen review card sheet shared by ReviewTabView and KnowledgeMapView.
struct ReviewReaderSheet: View {
    let session: LocalStudySession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var showRaw = false

    var body: some View {
        NavigationStack {
            ZStack {
                MonolithCanvasBackground()
                if showRaw {
                    ScrollView {
                        Text(session.note ?? "")
                            .font(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                    }
                } else if let html = session.reviewHtml {
                    ReviewHtmlWebView(
                        documentId: "\(session.id)::\(session.syncSeq ?? 0)::\(session.updatedAt)::\(html.count)",
                        html: html,
                        colorScheme: colorScheme
                    )
                }
            }
            .navigationTitle(session.reviewDisplayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                if let note = session.note, !note.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(showRaw ? "图文" : "原文") {
                            showRaw.toggle()
                        }
                    }
                }
            }
        }
    }
}
