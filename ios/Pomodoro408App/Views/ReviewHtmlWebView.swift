import SwiftUI
import UIKit
import WebKit

struct ReviewHtmlWebView: UIViewRepresentable {
    let html: String
    let colorScheme: ColorScheme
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
        let bgColor = colorScheme == .dark
            ? UIColor(red: 27.0 / 255.0, green: 28.0 / 255.0, blue: 32.0 / 255.0, alpha: 1)
            : UIColor.secondarySystemGroupedBackground
        webView.backgroundColor = bgColor
        webView.underPageBackgroundColor = bgColor
        webView.scrollView.backgroundColor = bgColor
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.scrollView.alwaysBounceHorizontal = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onScrollImmersionChanged = onScrollImmersionChanged
        let bgColor = colorScheme == .dark
            ? UIColor(red: 27.0 / 255.0, green: 28.0 / 255.0, blue: 32.0 / 255.0, alpha: 1)
            : UIColor.secondarySystemGroupedBackground
        webView.backgroundColor = bgColor
        webView.underPageBackgroundColor = bgColor
        webView.scrollView.backgroundColor = bgColor

        let key = "\(colorScheme == .dark ? "dark" : "light")::\(html.hashValue)::\(html.count)"
        guard context.coordinator.lastLoadedKey != key else { return }
        context.coordinator.lastLoadedKey = key
        context.coordinator.resetScrollTracking()
        webView.loadHTMLString(Self.prepareHtml(html, colorScheme: colorScheme), baseURL: nil)
    }

    private static func prepareHtml(_ rawHtml: String, colorScheme: ColorScheme) -> String {
        let isDark = colorScheme == .dark
        let bgHex = isDark ? "#1b1c20" : "#f6f7f9"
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
              --card: #ffffff;
              --secondary: #eef0f4;
              --border: rgba(22, 24, 29, 0.09);
              --radius: 16px;
              """

        let overrideCss = """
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
          padding: 16px 14px 28px !important;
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
            copy.insert(contentsOf: overrideCss, at: range.lowerBound)
            return copy
        }
        return "<!DOCTYPE html><html lang=\"zh-CN\"><head><meta charset=\"UTF-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">\(overrideCss)</head><body>\(rawHtml)</body></html>"
    }

    final class Coordinator: NSObject, WKNavigationDelegate, UIScrollViewDelegate {
        var lastLoadedKey: String?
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
                onScrollImmersionChanged?(false)
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            let y = scrollView.contentOffset.y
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
            if navigationAction.navigationType == .linkActivated {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
