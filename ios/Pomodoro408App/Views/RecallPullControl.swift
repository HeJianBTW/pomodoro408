import CoreHaptics
import SwiftUI
import UIKit
import WebKit

/// Threads-inspired stepped ratchet haptics powered by CoreHaptics,
/// with graceful fallback to UIImpactFeedbackGenerator on unsupported hardware.
@MainActor
final class RecallPullHaptics {
    private var engine: CHHapticEngine?
    private let fallbackStep = UIImpactFeedbackGenerator(style: .light)
    private let fallbackConfirm = UIImpactFeedbackGenerator(style: .medium)
    private let fallbackSoft = UIImpactFeedbackGenerator(style: .soft)

    init() {
        prepareEngineIfNeeded()
    }

    func prepare() {
        prepareEngineIfNeeded()
        fallbackStep.prepare()
        fallbackConfirm.prepare()
    }

    func playStepTick(step: Int, totalSteps: Int) {
        let ratio = Float(max(1, min(step, totalSteps))) / Float(max(1, totalSteps))
        let intensity = 0.22 + 0.40 * ratio
        let sharpness = 0.36 + 0.46 * ratio

        if playTransient(intensity: intensity, sharpness: sharpness) {
            return
        }
        fallbackStep.impactOccurred(intensity: CGFloat(intensity))
    }

    func playThresholdLock() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            fallbackConfirm.impactOccurred(intensity: 0.9)
            return
        }
        prepareEngineIfNeeded()
        guard let engine else {
            fallbackConfirm.impactOccurred(intensity: 0.9)
            return
        }
        let primary = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.92),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.88)
            ],
            relativeTime: 0
        )
        let crispEcho = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.34),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.96)
            ],
            relativeTime: 0.036
        )
        do {
            let pattern = try CHHapticPattern(events: [primary, crispEcho], parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            fallbackConfirm.impactOccurred(intensity: 0.9)
        }
    }

    func playCommitConfirm() {
        if playTransient(intensity: 0.52, sharpness: 0.62) {
            return
        }
        fallbackSoft.impactOccurred(intensity: 0.75)
    }

    func playSingleRevealTick() {
        if playTransient(intensity: 0.42, sharpness: 0.68) {
            return
        }
        fallbackSoft.impactOccurred(intensity: 0.65)
    }

    private func prepareEngineIfNeeded() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        if engine == nil {
            do {
                let newEngine = try CHHapticEngine()
                newEngine.isAutoShutdownEnabled = true
                newEngine.resetHandler = { [weak self] in
                    Task { @MainActor in
                        try? self?.engine?.start()
                    }
                }
                engine = newEngine
            } catch {
                engine = nil
                return
            }
        }
        try? engine?.start()
    }

    private func playTransient(intensity: Float, sharpness: Float) -> Bool {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return false }
        prepareEngineIfNeeded()
        guard let engine else { return false }
        let event = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
            ],
            relativeTime: 0
        )
        do {
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
            return true
        } catch {
            return false
        }
    }
}

/// Pull-down header mounted above WKWebView's scroll content.
/// Fills the italic serif "Sumi" wordmark progressively from left to right as the user pulls down.
final class RecallPullHeaderView: UIView {
    static let preferredHeight: CGFloat = 68

    private let wordmarkContainer = UIView()
    private let baseLabel = UILabel()
    private let fillLabel = UILabel()
    private let fillMaskLayer = CALayer()
    private let sparkLayer = CAShapeLayer()
    private let statusLabel = UILabel()

    private var currentProgress: CGFloat = 0
    private var isArmed = false
    private var hasBlurredItems = true
    private var isDark = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        let font = Self.wordmarkFont()

        baseLabel.text = "Sumi"
        baseLabel.font = font
        baseLabel.textAlignment = .center

        fillLabel.text = "Sumi"
        fillLabel.font = font
        fillLabel.textAlignment = .center

        fillMaskLayer.backgroundColor = UIColor.black.cgColor
        fillLabel.layer.mask = fillMaskLayer

        wordmarkContainer.addSubview(baseLabel)
        wordmarkContainer.addSubview(fillLabel)

        sparkLayer.path = Self.sparkPath(size: 11).cgPath
        sparkLayer.opacity = 0
        wordmarkContainer.layer.addSublayer(sparkLayer)

        statusLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        statusLabel.textAlignment = .center

        addSubview(wordmarkContainer)
        addSubview(statusLabel)
        applyPalette()
    }

    private static func wordmarkFont() -> UIFont {
        let base = UIFont.systemFont(ofSize: 25, weight: .medium)
        if let serif = base.fontDescriptor.withDesign(.serif),
           let italic = serif.withSymbolicTraits([.traitItalic]) {
            return UIFont(descriptor: italic, size: 25)
        }
        return UIFont.italicSystemFont(ofSize: 25)
    }

    private static func sparkPath(size: CGFloat) -> UIBezierPath {
        let mid = size / 2
        let ctrl = size * 0.14
        let path = UIBezierPath()
        path.move(to: CGPoint(x: mid, y: 0))
        path.addQuadCurve(to: CGPoint(x: size, y: mid), controlPoint: CGPoint(x: mid + ctrl, y: mid - ctrl))
        path.addQuadCurve(to: CGPoint(x: mid, y: size), controlPoint: CGPoint(x: mid + ctrl, y: mid + ctrl))
        path.addQuadCurve(to: CGPoint(x: 0, y: mid), controlPoint: CGPoint(x: mid - ctrl, y: mid + ctrl))
        path.addQuadCurve(to: CGPoint(x: mid, y: 0), controlPoint: CGPoint(x: mid - ctrl, y: mid - ctrl))
        path.close()
        return path
    }

    func configure(colorScheme: ColorScheme, hasBlurredItems: Bool) {
        self.isDark = (colorScheme == .dark)
        self.hasBlurredItems = hasBlurredItems
        applyPalette()
        updateStatusText()
    }

    func update(progress: CGFloat, armed: Bool, hasBlurredItems: Bool) {
        let clamped = min(max(progress, 0), 1)
        let armedChanged = (armed != isArmed)
        self.currentProgress = clamped
        self.isArmed = armed
        self.hasBlurredItems = hasBlurredItems

        alpha = clamped > 0.02 ? min(1, clamped * 1.45) : 0
        updateStatusText()
        updateMaskFrame()

        let sparkProgress = max(0, min(1, (clamped - 0.72) / 0.28))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sparkLayer.opacity = Float(sparkProgress)
        let sparkScale = 0.65 + 0.35 * sparkProgress
        sparkLayer.transform = CATransform3DMakeScale(sparkScale, sparkScale, 1)
        CATransaction.commit()

        if armedChanged {
            let targetScale: CGFloat = armed ? 1.07 : 1.0
            UIView.animate(
                withDuration: 0.24,
                delay: 0,
                usingSpringWithDamping: 0.62,
                initialSpringVelocity: 0.8,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.wordmarkContainer.transform = CGAffineTransform(scaleX: targetScale, y: targetScale)
            }
        } else if clamped <= 0.01 {
            wordmarkContainer.transform = .identity
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let textSize = baseLabel.sizeThatFits(CGSize(width: bounds.width, height: 36))
        let wordmarkW = ceil(textSize.width) + 12
        let wordmarkH = ceil(textSize.height)
        wordmarkContainer.bounds = CGRect(x: 0, y: 0, width: wordmarkW, height: wordmarkH)
        wordmarkContainer.center = CGPoint(x: bounds.midX, y: bounds.height - 36)

        baseLabel.frame = wordmarkContainer.bounds
        fillLabel.frame = wordmarkContainer.bounds

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sparkLayer.bounds = CGRect(x: 0, y: 0, width: 11, height: 11)
        sparkLayer.position = CGPoint(x: wordmarkW - 3, y: 5)
        CATransaction.commit()

        statusLabel.frame = CGRect(x: 16, y: bounds.height - 19, width: bounds.width - 32, height: 16)
        updateMaskFrame()
    }

    private func updateMaskFrame() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let width = fillLabel.bounds.width * currentProgress
        fillMaskLayer.frame = CGRect(x: 0, y: 0, width: width, height: fillLabel.bounds.height)
        CATransaction.commit()
    }

    private func applyPalette() {
        let ink = isDark
            ? UIColor(red: 0.94, green: 0.95, blue: 0.97, alpha: 1)
            : UIColor(red: 0.11, green: 0.13, blue: 0.16, alpha: 1)
        baseLabel.textColor = ink.withAlphaComponent(isDark ? 0.18 : 0.16)
        fillLabel.textColor = ink
        statusLabel.textColor = ink.withAlphaComponent(isDark ? 0.56 : 0.52)
        sparkLayer.fillColor = (isDark
            ? UIColor(red: 0.60, green: 0.78, blue: 0.94, alpha: 1)
            : UIColor(red: 0.34, green: 0.58, blue: 0.80, alpha: 1)).cgColor
    }

    private func updateStatusText() {
        if hasBlurredItems {
            statusLabel.text = isArmed ? "松手 · 全部揭开" : "继续下拉 · 全部揭开"
        } else {
            statusLabel.text = isArmed ? "松手 · 全部遮住" : "继续下拉 · 全部遮住"
        }
    }
}


/// Weak proxy so WKUserContentController does not retain ReviewHtmlWebView.Coordinator.
final class WeakRecallMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: (any WKScriptMessageHandler)?

    init(delegate: any WKScriptMessageHandler) {
        self.delegate = delegate
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

/// Self-contained Threads-style spoiler blur CSS & trusted WKUserScript
/// injected at the WebKit layer without relaxing the HTML document's strict CSP.
enum RecallBlurAssets {
    static let messageHandlerName = "sumiRecall"

    static func css(isDark: Bool) -> String {
        let veilBg = isDark ? "rgba(255, 255, 255, 0.085)" : "rgba(22, 24, 29, 0.065)"
        let revealedBg = isDark ? "rgba(168, 201, 232, 0.13)" : "rgba(75, 123, 168, 0.09)"
        let blurShadow = isDark ? "rgba(243, 245, 248, 0.72)" : "rgba(22, 24, 29, 0.62)"
        let dotA = isDark ? "rgba(255, 255, 255, 0.30)" : "rgba(22, 24, 29, 0.22)"
        let dotB = isDark ? "rgba(168, 201, 232, 0.34)" : "rgba(75, 123, 168, 0.26)"

        return """
        @keyframes sumiRecallShimmer {
          0% { background-position: 0 0, 7px 5px; }
          100% { background-position: 28px 18px, -21px 23px; }
        }
        .sumi-recall {
          position: relative;
          display: inline;
          padding: 1px 5px;
          margin: 0 1px;
          border-radius: 6px;
          cursor: pointer;
          -webkit-tap-highlight-color: transparent;
          -webkit-user-select: none;
          user-select: none;
          background-color: \(veilBg);
          background-image:
            radial-gradient(circle, \(dotA) 1px, transparent 1.15px),
            radial-gradient(circle, \(dotB) 1px, transparent 1.15px);
          background-size: 14px 14px, 18px 18px;
          animation: sumiRecallShimmer 4.8s linear infinite;
          color: transparent !important;
          text-shadow: 0 0 10px \(blurShadow) !important;
          transition:
            color 0.28s cubic-bezier(0.22, 1, 0.36, 1),
            text-shadow 0.28s cubic-bezier(0.22, 1, 0.36, 1),
            background-color 0.28s ease;
        }
        .sumi-recall * {
          color: transparent !important;
          text-shadow: 0 0 10px \(blurShadow) !important;
          transition: color 0.28s ease, text-shadow 0.28s ease;
        }
        .sumi-recall.is-revealed {
          background-color: \(revealedBg);
          background-image: none;
          animation: none;
          color: inherit !important;
          text-shadow: none !important;
        }
        .sumi-recall.is-revealed * {
          color: inherit !important;
          text-shadow: none !important;
        }
        .sumi-recall-media {
          position: relative;
          cursor: pointer;
          border-radius: 14px;
          overflow: hidden;
          -webkit-tap-highlight-color: transparent;
        }
        .sumi-recall-media > * {
          filter: blur(15px) saturate(0.75);
          transform: scale(1.015);
          transition: filter 0.34s cubic-bezier(0.22, 1, 0.36, 1), transform 0.34s cubic-bezier(0.22, 1, 0.36, 1);
        }
        .sumi-recall-media::after {
          content: "";
          position: absolute;
          inset: 0;
          border-radius: 14px;
          pointer-events: none;
          background-color: \(veilBg);
          background-image:
            radial-gradient(circle, \(dotA) 1.1px, transparent 1.3px),
            radial-gradient(circle, \(dotB) 1.1px, transparent 1.3px);
          background-size: 16px 16px, 22px 22px;
          animation: sumiRecallShimmer 5.2s linear infinite;
          opacity: 1;
          transition: opacity 0.30s ease;
        }
        .sumi-recall-media.is-revealed > * {
          filter: none;
          transform: none;
        }
        .sumi-recall-media.is-revealed::after {
          opacity: 0;
          animation: none;
        }
        @media (prefers-reduced-motion: reduce) {
          .sumi-recall, .sumi-recall-media::after {
            animation: none !important;
          }
          .sumi-recall, .sumi-recall *, .sumi-recall-media > *, .sumi-recall-media::after {
            transition-duration: 0.14s !important;
          }
        }
        """
    }

    static let userScriptSource: String = """
    (function() {
      if (window.__sumiRecallInstalled) return;
      window.__sumiRecallInstalled = true;

      function postState(type) {
        var items = document.querySelectorAll('.sumi-recall, .sumi-recall-media');
        var hidden = 0;
        for (var i = 0; i < items.length; i++) {
          if (!items[i].classList.contains('is-revealed')) hidden++;
        }
        try {
          window.webkit.messageHandlers.sumiRecall.postMessage({
            type: type,
            hiddenCount: hidden,
            totalCount: items.length
          });
        } catch (e) {}
        return { hiddenCount: hidden, totalCount: items.length };
      }

      function attachToggle(el) {
        if (el.dataset.sumiRecallBound) return;
        el.dataset.sumiRecallBound = '1';
        el.addEventListener('click', function(ev) {
          ev.stopPropagation();
          el.classList.toggle('is-revealed');
          postState('tap');
        });
      }

      function initRecallMasks() {
        var explicit = Array.prototype.slice.call(document.querySelectorAll('.recall'));
        var targets = [];

        if (explicit.length > 0) {
          for (var i = 0; i < explicit.length; i++) {
            var el = explicit[i];
            if (el.closest('h1, h2, summary')) continue;
            var isMedia = el.tagName === 'FIGURE' || el.tagName === 'IMG' || el.tagName === 'SVG' || !!el.querySelector('svg, img');
            el.classList.add(isMedia ? 'sumi-recall-media' : 'sumi-recall');
            targets.push(el);
          }
        } else {
          // Legacy cards fallback: automatically mask key bold/mark phrases in main body
          var root = document.querySelector('main') || document.body;
          if (root) {
            var candidates = root.querySelectorAll('strong, b, mark');
            for (var j = 0; j < candidates.length && targets.length < 10; j++) {
              var c = candidates[j];
              if (c.closest('h1, h2, h3, summary, details, pre, code, .quiz, .sumi-recall')) continue;
              if (c.querySelector('svg, img')) continue;
              var txt = (c.textContent || '').trim();
              if (txt.length < 2 || txt.length > 34) continue;
              c.classList.add('sumi-recall');
              targets.push(c);
            }
          }
        }

        for (var k = 0; k < targets.length; k++) {
          attachToggle(targets[k]);
        }
        postState('init');
      }

      window.__sumiRecallToggleAll = function() {
        var items = document.querySelectorAll('.sumi-recall, .sumi-recall-media');
        if (items.length === 0) return postState('toggle');
        var anyHidden = false;
        for (var i = 0; i < items.length; i++) {
          if (!items[i].classList.contains('is-revealed')) {
            anyHidden = true;
            break;
          }
        }
        for (var j = 0; j < items.length; j++) {
          if (anyHidden) {
            items[j].classList.add('is-revealed');
          } else {
            items[j].classList.remove('is-revealed');
          }
        }
        return postState('toggle');
      };

      if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', initRecallMasks);
      } else {
        initRecallMasks();
      }
    })();
    """
}
