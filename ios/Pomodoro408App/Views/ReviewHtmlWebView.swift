import SwiftUI
import UIKit
import WebKit

struct ReviewHtmlWebView: UIViewRepresentable {
    enum LoadState: Equatable {
        case loading
        case ready
        case failed
    }

    let documentId: String?
    let html: String
    let colorScheme: ColorScheme
    var topContentInset: CGFloat = 0
    var isActive = true
    var cornerRadius: CGFloat = 0
    var isScrollEnabled = true
    var onScrollImmersionChanged: ((Bool) -> Void)? = nil
    var onLoadStateChanged: ((String, LoadState) -> Void)? = nil

    static func loadKey(documentId: String, colorScheme: ColorScheme) -> String {
        "\(colorScheme == .dark ? "d" : "l")::\(documentId)"
    }

    /// Content-addressed document identifier: reloads deterministically on any 1-byte HTML edit
    /// without spuriously reloading/jumping to top when sync metadata (syncSeq/updatedAt) changes.
    nonisolated static func documentId(contentId: String, html: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in html.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return "\(contentId)::\(html.utf8.count)::\(String(hash, radix: 16))"
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onScrollImmersionChanged: onScrollImmersionChanged)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let webView = TabBarAwareWKWebView(frame: .zero, configuration: config)
        webView.tracksTabBarScrollEdge = isActive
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
        let coordinator = context.coordinator
        coordinator.onScrollImmersionChanged = onScrollImmersionChanged
        coordinator.onLoadStateChanged = onLoadStateChanged

        if let awareWebView = webView as? TabBarAwareWKWebView {
            awareWebView.tracksTabBarScrollEdge = isActive
            if isActive {
                awareWebView.bindToTabBarIfNeeded()
            }
        }

        if webView.layer.cornerRadius != cornerRadius {
            webView.layer.cornerRadius = cornerRadius
        }
        if webView.scrollView.isScrollEnabled != isScrollEnabled {
            webView.scrollView.isScrollEnabled = isScrollEnabled
            if !isScrollEnabled {
                if #available(iOS 17.4, *) {
                    webView.scrollView.stopScrollingAndZooming()
                } else {
                    webView.scrollView.setContentOffset(webView.scrollView.contentOffset, animated: false)
                }
            }
        }
        if webView.scrollView.showsVerticalScrollIndicator != isScrollEnabled {
            webView.scrollView.showsVerticalScrollIndicator = isScrollEnabled
        }

        if coordinator.wasActive && !isActive {
            // A deferred document may stay in this slot. Preload it at the top for its next turn.
            coordinator.resetScrollTracking()
            webView.scrollView.setContentOffset(CGPoint(x: 0, y: -topContentInset), animated: false)
        }
        coordinator.wasActive = isActive

        if abs(webView.scrollView.contentInset.top - topContentInset) > 0.5 {
            let wasAtTop = webView.scrollView.contentOffset.y <= -webView.scrollView.contentInset.top + 4
            webView.scrollView.contentInset = UIEdgeInsets(top: topContentInset, left: 0, bottom: 0, right: 0)
            webView.scrollView.verticalScrollIndicatorInsets = UIEdgeInsets(top: topContentInset, left: 0, bottom: 0, right: 0)
            if wasAtTop {
                webView.scrollView.setContentOffset(CGPoint(x: 0, y: -topContentInset), animated: false)
            }
        }

        if coordinator.lastColorScheme != colorScheme {
            coordinator.lastColorScheme = colorScheme
            applyBackground(to: webView, scheme: colorScheme)
        }

        guard let documentId else { return }
        let key = Self.loadKey(documentId: documentId, colorScheme: colorScheme)
        guard coordinator.lastLoadedKey != key else { return }

        let prepared = Self.prepareHtml(html, colorScheme: colorScheme)
        coordinator.resetScrollTracking()
        webView.scrollView.setContentOffset(CGPoint(x: 0, y: -topContentInset), animated: false)
        coordinator.load(prepared, key: key, in: webView)
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        if let awareWebView = webView as? TabBarAwareWKWebView {
            awareWebView.unbindFromTabBarIfOwned()
        }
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
        private(set) var lastLoadedKey: String?
        var lastColorScheme: ColorScheme?
        var wasActive = false
        var onScrollImmersionChanged: ((Bool) -> Void)?
        var onLoadStateChanged: ((String, LoadState) -> Void)?
        private var lastPreparedDocument: (key: String, html: String)?
        private var navigation: WKNavigation?
        private var lastOffsetY: CGFloat = 0
        private var isImmersive = false

        init(onScrollImmersionChanged: ((Bool) -> Void)?) {
            self.onScrollImmersionChanged = onScrollImmersionChanged
        }

        func resetScrollTracking() {
            lastOffsetY = 0
            if isImmersive {
                isImmersive = false
                DispatchQueue.main.async { [weak self] in
                    self?.onScrollImmersionChanged?(false)
                }
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard scrollView.isScrollEnabled, let onScrollImmersionChanged else { return }
            let y = scrollView.contentOffset.y + scrollView.contentInset.top
            let delta = y - lastOffsetY
            lastOffsetY = y

            if y <= 16 {
                if isImmersive {
                    isImmersive = false
                    onScrollImmersionChanged(false)
                }
                return
            }

            if delta > 8, y > 36, !isImmersive {
                isImmersive = true
                onScrollImmersionChanged(true)
            } else if delta < -12, isImmersive {
                isImmersive = false
                onScrollImmersionChanged(false)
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

        private var recoveryRetriesByKey: [String: Int] = [:]

        func load(_ html: String, key: String, in webView: WKWebView, recovering: Bool = false) {
            if !recovering {
                recoveryRetriesByKey[key] = 0
            }
            lastLoadedKey = key
            lastPreparedDocument = (key, html)
            navigation = webView.loadHTMLString(html, baseURL: nil)
            let startedNavigation = navigation
            DispatchQueue.main.async { [weak self] in
                guard let self, self.lastLoadedKey == key, self.navigation === startedNavigation else { return }
                if startedNavigation == nil {
                    self.lastLoadedKey = nil
                    self.onLoadStateChanged?(key, .failed)
                } else {
                    self.onLoadStateChanged?(key, .loading)
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            finish(navigation, state: .ready)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            finish(navigation, state: .failed)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            finish(navigation, state: .failed)
        }

        private func finish(_ navigation: WKNavigation?, state: LoadState) {
            // Ignore cancellation callbacks from a superseded load.
            guard let navigation, self.navigation === navigation, let key = lastLoadedKey else { return }
            self.navigation = nil
            if state == .failed {
                lastLoadedKey = nil
            }
            onLoadStateChanged?(key, state)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            // Auto-recover if iOS jettisons the WebKit content process under memory pressure (capped to 2 retries).
            guard let document = lastPreparedDocument else {
                lastLoadedKey = nil
                return
            }
            let attempts = recoveryRetriesByKey[document.key, default: 0]
            if attempts < 2 {
                recoveryRetriesByKey[document.key] = attempts + 1
                load(document.html, key: document.key, in: webView, recovering: true)
            } else {
                lastLoadedKey = nil
                onLoadStateChanged?(document.key, .failed)
            }
        }
    }
}

/// Explicitly registers the currently active WKWebView's scrollView as the enclosing tab controller's
/// bottom contentScrollView so iOS 26 `.tabBarMinimizeBehavior(.onScrollDown)` tracks the active slot
/// instead of getting confused by the sibling standby WKWebView.
private final class TabBarAwareWKWebView: WKWebView {
    var tracksTabBarScrollEdge = false
    private weak var boundViewController: UIViewController?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, tracksTabBarScrollEdge {
            bindToTabBarIfNeeded()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, self.tracksTabBarScrollEdge else { return }
                self.bindToTabBarIfNeeded()
            }
        } else if window == nil {
            unbindFromTabBarIfOwned()
        }
    }

    func bindToTabBarIfNeeded() {
        guard let hostVC = enclosingTabChildViewController() else { return }
        if hostVC.contentScrollView(for: .bottom) !== scrollView {
            hostVC.setContentScrollView(scrollView, for: .bottom)
        }
        boundViewController = hostVC
    }

    func unbindFromTabBarIfOwned() {
        guard let hostVC = boundViewController else { return }
        if hostVC.contentScrollView(for: .bottom) === scrollView {
            hostVC.setContentScrollView(nil, for: .bottom)
        }
        boundViewController = nil
    }

    private func enclosingTabChildViewController() -> UIViewController? {
        var responder: UIResponder? = next
        while let current = responder {
            if let vc = current as? UIViewController, vc.parent is UITabBarController {
                return vc
            }
            responder = current.next
        }
        return nil
    }
}

struct ReviewTabBarPlacement: Equatable {
    let bottomInset: CGFloat
    let isInline: Bool
}

/// The outer tab bar and its safe area can keep the expanded size after the
/// system replaces the pill with a circle. Read its visible layout in the same
/// coordinate space as the button, independently of the WebView's scroll offset.
@available(iOS 26.0, *)
struct ReviewTabBarGeometry: UIViewRepresentable {
    let buttonDiameter: CGFloat
    let trailingInset: CGFloat
    let onPlacementChanged: (ReviewTabBarPlacement?) -> Void

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.buttonDiameter = buttonDiameter
        view.trailingInset = trailingInset
        view.onPlacementChanged = onPlacementChanged
    }

    static func dismantleUIView(_ view: Probe, coordinator: ()) {
        view.stopObserving()
    }

    final class Probe: UIView {
        var buttonDiameter: CGFloat = 0
        var trailingInset: CGFloat = 0
        var onPlacementChanged: ((ReviewTabBarPlacement?) -> Void)?
        private weak var controller: UITabBarController?
        private var displayLink: CADisplayLink?
        private var lastPlacement: ReviewTabBarPlacement?
        private var lastSubViewOpacities: [ObjectIdentifier: Float] = [:]
        private var lastSubViewMaxX: [ObjectIdentifier: CGFloat] = [:]
        private var fadingOutViews: Set<ObjectIdentifier> = []

        override func didMoveToWindow() {
            super.didMoveToWindow()
            stopObserving()
            controller = nil
            guard window != nil else { return }
            let link = CADisplayLink(target: self, selector: #selector(updatePlacement))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        func stopObserving() {
            displayLink?.invalidate()
            displayLink = nil
            lastSubViewOpacities.removeAll()
            lastSubViewMaxX.removeAll()
            fadingOutViews.removeAll()
        }

        @objc private func updatePlacement() {
            if controller == nil {
                var responder = next
                while let current = responder {
                    if let viewController = current as? UIViewController,
                       let tabController = viewController.tabBarController {
                        controller = tabController
                        break
                    }
                    responder = current.next
                }
            }
            let placement = measurePlacement()
            guard lastPlacement != placement else { return }
            lastPlacement = placement
            onPlacementChanged?(placement)
        }

        private func measurePlacement() -> ReviewTabBarPlacement? {
            guard let window, let controller,
                  !controller.isTabBarHidden, !bounds.isEmpty else { return nil }
            let tabBar = controller.tabBar
            guard tabBar.window === window, !tabBar.isHidden else { return nil }
            let barFrame = tabBar.convert(tabBar.bounds, to: window)
            guard barFrame.maxY >= window.bounds.maxY - window.safeAreaInsets.bottom else { return nil }

            // Detect tab bar minimization on frame 0:
            // 1. Check whether any compact left-side minimized control is already visible
            //    (and not fading out), since UIKit may reveal the minimized circle before
            //    hiding the wide pill.
            // 2. Also inspect the presentation frame so a continuous platter shrink triggers
            //    the moment the right side beneath the button clears.
            var nextOpacities: [ObjectIdentifier: Float] = [:]
            var nextMaxX: [ObjectIdentifier: CGFloat] = [:]
            var nextFadingOut: Set<ObjectIdentifier> = []
            let buttonLeft = bounds.maxX - trailingInset - buttonDiameter
            var visibleControls: [(view: UIView, frame: CGRect, isCompactLeft: Bool)] = []

            for view in tabBar.subviews {
                let id = ObjectIdentifier(view)
                let modelAlpha = Float(view.alpha)
                let presAlpha = view.layer.presentation()?.opacity ?? modelAlpha
                let prevAlpha = lastSubViewOpacities[id] ?? presAlpha
                nextOpacities[id] = presAlpha

                let wasFadingOut = fadingOutViews.contains(id)
                let isFadingIn = presAlpha > prevAlpha + 0.005 || presAlpha >= 0.99
                let startedFadingOut = presAlpha < prevAlpha - 0.005 && presAlpha < 0.94
                let isFadingOut = (wasFadingOut && !isFadingIn) || startedFadingOut
                if isFadingOut {
                    nextFadingOut.insert(id)
                }

                guard !view.isHidden,
                      modelAlpha > 0.01,
                      !isFadingOut,
                      !view.frame.isEmpty,
                      tabBar.bounds.insetBy(dx: -0.5, dy: -0.5).contains(view.frame) else {
                    continue
                }

                let modelFrame = view.convert(view.bounds, to: self)
                guard modelFrame.width >= 36, modelFrame.height >= 36 else { continue }

                let presFrame: CGRect? = {
                    guard let presInBar = view.layer.presentation()?.frame, !presInBar.isEmpty else { return nil }
                    return tabBar.convert(presInBar, to: self)
                }()
                let currentMaxX = presFrame?.maxX ?? modelFrame.maxX
                let prevMaxX = lastSubViewMaxX[id] ?? currentMaxX
                nextMaxX[id] = currentMaxX

                let isExpandingRight = currentMaxX > prevMaxX + 0.5
                let modelIsCompactLeft = modelFrame.width <= modelFrame.height * 1.6
                    && modelFrame.maxX <= buttonLeft - 12

                // Require visible presentation opacity for compact-left candidates,
                // while allowing an expanding wide pill (modelAlpha == 1 at t=0) through immediately.
                if modelIsCompactLeft && presAlpha <= 0.01 {
                    continue
                }

                let effectiveFrame: CGRect
                if isExpandingRight {
                    // Expanding back rightward: immediately report the wide target frame so FAB lifts on frame 0.
                    effectiveFrame = modelFrame.maxX >= currentMaxX ? modelFrame : (presFrame ?? modelFrame)
                } else if let presFrame, presFrame.maxX < modelFrame.maxX {
                    // Shrinking leftward: track presentation frame directly so FAB drops the instant the right side clears.
                    effectiveFrame = presFrame
                } else {
                    effectiveFrame = modelFrame
                }

                let isCompactLeft = !isExpandingRight
                    && effectiveFrame.maxX <= buttonLeft - 12
                visibleControls.append((view, effectiveFrame, isCompactLeft))
            }

            lastSubViewOpacities = nextOpacities
            lastSubViewMaxX = nextMaxX
            fadingOutViews = nextFadingOut

            // Only pick a compact left control when no full-width tab bar pill remains solidly visible.
            let hasSolidWideBar = visibleControls.contains { !$0.isCompactLeft && $0.frame.maxX > buttonLeft - 12 }
            let chosen: (view: UIView, frame: CGRect, isCompactLeft: Bool)?
            if !hasSolidWideBar, let compact = visibleControls.first(where: { $0.isCompactLeft }) {
                chosen = compact
            } else {
                chosen = visibleControls.max { $0.frame.width < $1.frame.width }
            }
            guard let chosen else { return nil }
            let frame = chosen.frame
            let isInline = chosen.isCompactLeft
            let bottom = isInline ? frame.midY + buttonDiameter / 2 : frame.minY - 12
            return ReviewTabBarPlacement(bottomInset: max(0, (bounds.maxY - bottom).rounded()), isInline: isInline)
        }
    }
}

/// Unified full-screen review card sheet shared by ReviewTabView and KnowledgeMapView.
struct ReviewReaderSheet: View {
    let id: String
    let title: String
    let rawNote: String?
    let reviewHtml: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var showRaw = false

    init(card: LocalReviewCard) {
        id = card.id
        title = card.title
        rawNote = card.rawNote
        reviewHtml = card.reviewHtml
    }

    init(session: LocalStudySession) {
        id = session.id
        title = session.reviewDisplayTitle
        rawNote = session.note
        reviewHtml = session.reviewHtml
    }

    private var fallbackText: String {
        let note = rawNote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return note.isEmpty ? title : rawNote ?? title
    }

    private var hasRawNote: Bool {
        !(rawNote?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                MonolithCanvasBackground()
                if showRaw {
                    ScrollView {
                        Text(fallbackText)
                            .font(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                    }
                } else if let html = reviewHtml,
                          !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ReviewHtmlWebView(
                        documentId: ReviewHtmlWebView.documentId(contentId: id, html: html),
                        html: html,
                        colorScheme: colorScheme
                    )
                } else {
                    ScrollView {
                        Text(fallbackText)
                            .font(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                    if hasRawNote {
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

/// Lightweight, non-scrolling, JavaScript-disabled WKWebView for rendering sanitized
/// inline vector SVG illustrations inside Q&A answers with adaptive Light/Dark CSS variables.
struct QaInlineSvgWebView: UIViewRepresentable {
    let rawSvg: String
    let colorScheme: ColorScheme

    struct PreparedSvg {
        let title: String?
        let sanitizedSvg: String
        let aspectRatio: CGFloat
    }

    private static let scriptRegex = try? NSRegularExpression(pattern: #"(?is)<script\b[^>]*>.*?</script>"#)
    private static let styleTagRegex = try? NSRegularExpression(pattern: #"(?is)<style\b[^>]*>.*?</style>"#)
    private static let foreignObjectRegex = try? NSRegularExpression(pattern: #"(?is)<foreignObject\b[^>]*>.*?</foreignObject>"#)
    private static let unsafeTagRegex = try? NSRegularExpression(pattern: #"(?is)<(iframe|object|embed|image|audio|video)\b[^>]*>.*?</\1>|<(iframe|object|embed|image|audio|video)\b[^>]*/?>"#)
    private static let eventHandlerRegex = try? NSRegularExpression(pattern: #"(?i)\s+on[a-z]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#)
    private static let externalHrefRegex = try? NSRegularExpression(pattern: #"(?i)(?:xlink:)?href\s*=\s*(?:"(?!\s*#)[^"]*"|'(?!\s*#)[^']*')"#)
    private static let externalUrlRegex = try? NSRegularExpression(pattern: #"(?i)url\(\s*['"]?(?!#)[^)]+\)"#)
    private static let titleRegex = try? NSRegularExpression(pattern: #"(?is)<title\b[^>]*>(.*?)</title>"#)
    private static let viewBoxRegex = try? NSRegularExpression(pattern: #"(?i)viewBox\s*=\s*["']\s*([+-]?[\d.]+)[\s,]+([+-]?[\d.]+)[\s,]+([+-]?[\d.]+)[\s,]+([+-]?[\d.]+)\s*["']"#)
    private static let widthAttrRegex = try? NSRegularExpression(pattern: #"(?i)<svg\b[^>]*\bwidth\s*=\s*["']\s*([\d.]+)"#)
    private static let heightAttrRegex = try? NSRegularExpression(pattern: #"(?i)<svg\b[^>]*\bheight\s*=\s*["']\s*([\d.]+)"#)

    nonisolated static func prepare(_ raw: String) -> PreparedSvg? {
        guard let svgStart = raw.range(of: "<svg", options: .caseInsensitive),
              let svgEnd = raw.range(of: "</svg>", options: .caseInsensitive, range: svgStart.lowerBound..<raw.endIndex),
              svgStart.lowerBound < svgEnd.upperBound else {
            return nil
        }
        var svg = String(raw[svgStart.lowerBound..<svgEnd.upperBound])

        // Extract optional <title> as native card caption and remove it from inside SVG.
        var extractedTitle: String?
        if let titleRegex,
           let match = titleRegex.firstMatch(in: svg, range: NSRange(location: 0, length: (svg as NSString).length)),
           match.numberOfRanges >= 2 {
            let ns = svg as NSString
            let t = ns.substring(with: match.range(at: 1))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty {
                extractedTitle = t
            }
            svg = titleRegex.stringByReplacingMatches(
                in: svg,
                range: NSRange(location: 0, length: ns.length),
                withTemplate: ""
            )
        }

        // Strip unsafe tags, <style> blocks, event handlers, and any non-internal href/url references.
        for regex in [scriptRegex, styleTagRegex, foreignObjectRegex, unsafeTagRegex, eventHandlerRegex, externalHrefRegex, externalUrlRegex].compactMap({ $0 }) {
            let ns = svg as NSString
            svg = regex.stringByReplacingMatches(
                in: svg,
                range: NSRange(location: 0, length: ns.length),
                withTemplate: ""
            )
        }

        let ratio = parseAspectRatio(from: svg)
        return PreparedSvg(title: extractedTitle, sanitizedSvg: svg, aspectRatio: ratio)
    }

    private nonisolated static func parseAspectRatio(from svg: String) -> CGFloat {
        let ns = svg as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        if let viewBoxRegex,
           let match = viewBoxRegex.firstMatch(in: svg, range: fullRange),
           match.numberOfRanges >= 5,
           let w = Double(ns.substring(with: match.range(at: 3))),
           let h = Double(ns.substring(with: match.range(at: 4))),
           w > 10, h > 10 {
            return CGFloat(min(max(w / h, 0.75), 3.0))
        }
        if let widthAttrRegex, let heightAttrRegex,
           let wMatch = widthAttrRegex.firstMatch(in: svg, range: fullRange),
           let hMatch = heightAttrRegex.firstMatch(in: svg, range: fullRange),
           let w = Double(ns.substring(with: wMatch.range(at: 1))),
           let h = Double(ns.substring(with: hMatch.range(at: 1))),
           w > 10, h > 10 {
            return CGFloat(min(max(w / h, 0.75), 3.0))
        }
        return 360.0 / 210.0
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.showsVerticalScrollIndicator = false
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.isUserInteractionEnabled = false
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let key = "\(colorScheme == .dark ? "d" : "l")::\(ReviewHtmlWebView.documentId(contentId: "svg", html: rawSvg))"
        guard context.coordinator.lastKey != key else { return }
        context.coordinator.lastKey = key
        webView.loadHTMLString(wrappedHtml(svg: rawSvg, isDark: colorScheme == .dark), baseURL: nil)
    }

    private func wrappedHtml(svg: String, isDark: Bool) -> String {
        let vars = isDark
            ? """
              --fg: #f1f5f9;
              --muted: #94a3b8;
              --accent: #7aa7e8;
              --accent-bg: rgba(122, 167, 232, 0.18);
              --green: #4ade80;
              --green-bg: rgba(74, 222, 128, 0.16);
              --amber: #fbbf24;
              --amber-bg: rgba(251, 191, 36, 0.16);
              --stroke: #cbd5e1;
              --grid: rgba(255, 255, 255, 0.10);
              """
            : """
              --fg: #18181b;
              --muted: #52525b;
              --accent: #1d4ed8;
              --accent-bg: #eaf1fe;
              --green: #15803d;
              --green-bg: #e8f6ec;
              --amber: #92400e;
              --amber-bg: #fef3c7;
              --stroke: #27272a;
              --grid: rgba(0, 0, 0, 0.08);
              """
        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src 'none'; font-src 'none'; connect-src 'none';">
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
        <style>
          :root { \(vars) }
          * { box-sizing: border-box; margin: 0; padding: 0; }
          html, body {
            width: 100%;
            height: 100%;
            background: transparent;
            overflow: hidden;
            -webkit-font-smoothing: antialiased;
            font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "SF Pro Text", sans-serif;
          }
          body {
            display: flex;
            align-items: center;
            justify-content: center;
          }
          svg {
            width: 100%;
            height: 100%;
            display: block;
          }
          svg text {
            font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "SF Pro Text", sans-serif;
          }
        </style>
        </head>
        <body>\(svg)</body>
        </html>
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastKey: String?

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .other,
               navigationAction.request.url?.absoluteString == "about:blank" {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }
    }
}
