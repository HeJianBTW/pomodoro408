import Observation
import SwiftUI

// MARK: - Paced Stream Buffer (Section 2)

/// Buffers raw SSE chunks and releases them at a calm, backlog-adaptive pace
/// on each animation frame so streamed answers never burst or stall abruptly.
@MainActor
@Observable
final class QaStreamPacer {
    /// Default steady reading speed in characters per second.
    nonisolated static let defaultSpeed: Double = 110.0
    /// Duration of the per-glyph Blur-in transition in seconds.
    nonisolated static let blurInDuration: TimeInterval = 0.40
    /// Grace period before showing the thinking indicator (skip if first chunk arrives faster).
    nonisolated static let waitGraceDelay: TimeInterval = 0.30

    private(set) var revealedText: String = ""
    private(set) var visibleBirthTimes: [TimeInterval] = []
    private(set) var isActive: Bool = false
    private(set) var hasReceivedAnyChunk: Bool = false
    private(set) var isStreamEnded: Bool = false
    private(set) var isSettled: Bool = false
    private(set) var currentTime: TimeInterval = 0
    private(set) var startedAt: TimeInterval = 0

    private var rawChars: [Character] = []
    private var revealedCount: Int = 0
    private var currentRate: Double = defaultSpeed
    private var charBudget: Double = 0
    private var lastFrameTime: TimeInterval = 0
    private var lastRevealTime: TimeInterval = 0
    private var activeToken: UUID?

    var needsFrameLoop: Bool {
        isActive && !isSettled
    }

    var shouldShowThinking: Bool {
        guard isActive, !hasReceivedAnyChunk, revealedText.isEmpty else { return false }
        return (currentTime - startedAt) >= Self.waitGraceDelay
    }

    var fullAccumulatedText: String {
        String(rawChars)
    }

    func begin(token: UUID, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        activeToken = token
        rawChars.removeAll(keepingCapacity: true)
        revealedCount = 0
        revealedText = ""
        visibleBirthTimes.removeAll(keepingCapacity: true)
        currentRate = Self.defaultSpeed
        charBudget = 0
        startedAt = now
        lastFrameTime = now
        lastRevealTime = now
        currentTime = now
        isActive = true
        hasReceivedAnyChunk = false
        isStreamEnded = false
        isSettled = false
    }

    func append(_ delta: String, token: UUID) {
        guard activeToken == token, isActive, !delta.isEmpty else { return }
        hasReceivedAnyChunk = true
        rawChars.append(contentsOf: delta)
    }

    func markStreamEnded(token: UUID) {
        guard activeToken == token, isActive else { return }
        isStreamEnded = true
    }

    func reset() {
        activeToken = nil
        rawChars.removeAll(keepingCapacity: false)
        revealedCount = 0
        revealedText = ""
        visibleBirthTimes.removeAll(keepingCapacity: false)
        isActive = false
        hasReceivedAnyChunk = false
        isStreamEnded = false
        isSettled = false
    }

    /// Advances the paced reveal by one display frame. Returns `true` on the frame
    /// the entire answer finishes revealing and its blur-in tail settles.
    @discardableResult
    func tick(now: TimeInterval, reduceMotion: Bool) -> Bool {
        guard isActive, !isSettled else { return false }

        let dt = lastFrameTime > 0 ? min(0.05, max(0, now - lastFrameTime)) : (1.0 / 60.0)
        lastFrameTime = now
        currentTime = now

        let backlog = rawChars.count - revealedCount
        if backlog > 0 {
            if reduceMotion {
                // Under Reduce Motion, release in gentle steady chunks without blur overhead.
                let target = isStreamEnded
                    ? max(Self.defaultSpeed, Double(backlog) / 0.20)
                    : max(0.5 * Self.defaultSpeed, Double(backlog) / 0.35)
                currentRate += (target - currentRate) * min(1.0, dt * 6.0)
            } else {
                let target: Double
                if isStreamEnded {
                    // Finish remaining buffered text smoothly within ~0.3s after stream ends.
                    target = max(Self.defaultSpeed, Double(backlog) / 0.28)
                } else {
                    // Stay roughly 0.4s behind incoming stream with smooth rate easing.
                    target = max(0.4 * Self.defaultSpeed, Double(backlog) / 0.40)
                }
                currentRate += (target - currentRate) * min(1.0, dt * 5.0)
            }

            charBudget += currentRate * dt
            let desiredAdvance = Int(charBudget)
            if desiredAdvance > 0 {
                let nextCount = Self.advanceWholeUnits(
                    in: rawChars,
                    from: revealedCount,
                    minAdvance: desiredAdvance,
                    flushAll: isStreamEnded && backlog <= 3
                )
                let actualAdvance = nextCount - revealedCount
                if actualAdvance > 0 {
                    charBudget = max(0, charBudget - Double(actualAdvance))
                    revealedCount = nextCount
                    revealedText = String(rawChars[0..<revealedCount])
                    lastRevealTime = now

                    let visibleCount = QaStreamingMarkdownSanitizer.visibleCharCount(of: revealedText)
                    if visibleCount > visibleBirthTimes.count {
                        visibleBirthTimes.append(
                            contentsOf: repeatElement(now, count: visibleCount - visibleBirthTimes.count)
                        )
                    }
                }
            }
        }

        if isStreamEnded && revealedCount >= rawChars.count {
            let tailDuration = reduceMotion ? 0.16 : Self.blurInDuration
            if rawChars.isEmpty || (now - lastRevealTime) >= tailDuration {
                isSettled = true
                return true
            }
        }
        return false
    }

    // MARK: - Unit Boundaries (Word for Latin, Character + Closing Punctuation for CJK)

    private static let closingPunctuation: Set<Character> = [
        "，", "。", "；", "：", "！", "？", "、", "》", "）", "】", "」", "』", "”", "’",
        ",", ".", ";", ":", "!", "?", ")", "]", "}", "\"", "'"
    ]

    private static func isLatinWordChar(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        let v = scalar.value
        return (v >= 0x30 && v <= 0x39)
            || (v >= 0x41 && v <= 0x5A)
            || (v >= 0x61 && v <= 0x7A)
            || v == 0x5F || v == 0x2D
    }

    private static func advanceWholeUnits(
        in chars: [Character],
        from start: Int,
        minAdvance: Int,
        flushAll: Bool
    ) -> Int {
        let total = chars.count
        guard start < total else { return total }
        if flushAll { return total }

        var idx = min(total, start + max(1, minAdvance))

        // If we stopped mid-Latin-word, complete the word (capped so long URLs don't stall).
        if idx < total && idx > start && isLatinWordChar(chars[idx - 1]) && isLatinWordChar(chars[idx]) {
            let cap = min(total, idx + 14)
            while idx < cap && isLatinWordChar(chars[idx]) {
                idx += 1
            }
        }

        // Keep closing punctuation attached to the character before it.
        while idx < total && closingPunctuation.contains(chars[idx]) {
            idx += 1
        }

        return idx
    }
}

// MARK: - Streaming Markdown Sanitizer (Section 6)

enum QaStreamingMarkdownSanitizer {
    /// Auto-closes unclosed inline Markdown runs (`**bold**`, `*italic*`, `` `code` ``)
    /// and trims half-written trailing syntax markers so streaming text never flashes raw symbols.
    static func stabilizeInline(_ raw: String, isStreaming: Bool) -> String {
        guard isStreaming, !raw.isEmpty else { return raw }
        var text = raw

        // 1. Strip dangling opening marker at the very end (e.g., lone "*" or "**" or "`").
        if text.hasSuffix("**") && countOccurrences(of: "**", in: text).isMultiple(of: 2) == false {
            text.removeLast(2)
        } else if text.hasSuffix("*") && !text.hasSuffix("**") {
            let strippedBold = text.replacingOccurrences(of: "**", with: "")
            if strippedBold.filter({ $0 == "*" }).count % 2 == 1 {
                text.removeLast()
            }
        } else if text.hasSuffix("`") && text.filter({ $0 == "`" }).count % 2 == 1 {
            text.removeLast()
        }

        // 2. Auto-close unclosed inline code span first.
        if text.filter({ $0 == "`" }).count % 2 == 1 {
            text.append("`")
        }

        // 3. Auto-close unclosed **bold** run.
        if countOccurrences(of: "**", in: text) % 2 == 1 {
            text.append("**")
        }

        // 4. Auto-close unclosed *italic* run (ignoring ** pairs).
        let withoutBold = text.replacingOccurrences(of: "**", with: "")
        if withoutBold.filter({ $0 == "*" }).count % 2 == 1 {
            text.append("*")
        }

        return text
    }

    /// Approximate visible character count (excluding basic Markdown punctuation)
    /// so birth-time indices align closely with rendered glyphs.
    static func visibleCharCount(of markdown: String) -> Int {
        var count = 0
        for ch in markdown {
            if ch != "*" && ch != "`" && ch != "#" && ch != "\r" {
                count += 1
            }
        }
        return count
    }

    private static func countOccurrences(of token: String, in text: String) -> Int {
        guard !token.isEmpty else { return 0 }
        var count = 0
        var searchRange = text.startIndex..<text.endIndex
        while let range = text.range(of: token, range: searchRange) {
            count += 1
            searchRange = range.upperBound..<text.endIndex
        }
        return count
    }
}

// MARK: - iOS 18+ Native Blur-In TextRenderer (Section 3 & 4)

@available(iOS 18.0, *)
struct QaBlurInTextRenderer: TextRenderer {
    let blockStartOffset: Int
    let birthTimes: [TimeInterval]
    let now: TimeInterval
    let reduceMotion: Bool

    var animatableData: Double {
        get { now }
        set { }
    }

    private static let duration: TimeInterval = QaStreamPacer.blurInDuration
    private static let blurClearFraction: Double = 0.60
    private static let maxBlurRadius: CGFloat = 1.5

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        let fallbackBirth = birthTimes.last ?? now
        var glyphIndex = 0

        for line in layout {
            for run in line {
                for slice in run {
                    let globalIdx = blockStartOffset + glyphIndex
                    let birth = globalIdx < birthTimes.count ? birthTimes[globalIdx] : fallbackBirth
                    let age = max(0, now - birth)
                    let activeDuration = reduceMotion ? 0.15 : Self.duration

                    if age >= activeDuration {
                        ctx.draw(slice)
                    } else {
                        let t = min(1.0, age / activeDuration)
                        let opacity = Self.easeOut(t)
                        var copy = ctx
                        copy.opacity = opacity

                        if !reduceMotion && t < Self.blurClearFraction {
                            let blurProgress = Self.easeOut(t / Self.blurClearFraction)
                            let radius = Self.maxBlurRadius * (1.0 - blurProgress)
                            if radius > 0.05 {
                                copy.addFilter(.blur(radius: radius))
                            }
                        }
                        copy.draw(slice)
                    }
                    glyphIndex += 1
                }
            }
        }
    }

    /// Cubic-bezier(0, 0, 0.2, 1) ease-out approximation for smooth organic deceleration.
    private static func easeOut(_ t: Double) -> Double {
        let clamped = min(1.0, max(0.0, t))
        return 1.0 - pow(1.0 - clamped, 3.0)
    }
}

struct QaStreamingTextModifier: ViewModifier {
    let isStreaming: Bool
    let blockStartOffset: Int
    let birthTimes: [TimeInterval]
    let now: TimeInterval
    let reduceMotion: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), isStreaming, !birthTimes.isEmpty {
            content.textRenderer(
                QaBlurInTextRenderer(
                    blockStartOffset: blockStartOffset,
                    birthTimes: birthTimes,
                    now: now,
                    reduceMotion: reduceMotion
                )
            )
        } else {
            content
        }
    }
}

// MARK: - Upgraded Waiting Indicator (Section 1)

/// Brand-aligned waiting indicator: round-footed Sumi in `.thinking` mood beside
/// a shimmering "思考中…" label (1.6s sweep), honoring Reduce Motion.
struct QaThinkingIndicator: View {
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            SumiCharacterView(mood: .thinking, size: 24)
            shimmerLabel
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("思考中")
    }

    @ViewBuilder
    private var shimmerLabel: some View {
        if reduceMotion {
            Text("思考中…")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.secondary)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tick in
                let phase = (tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6)) / 1.6
                let baseColor = colorScheme == .dark
                    ? Color.white.opacity(0.45)
                    : Color.black.opacity(0.42)
                let brightColor = colorScheme == .dark
                    ? Color.white.opacity(0.95)
                    : Color.black.opacity(0.88)

                Text("思考中…")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(baseColor)
                    .overlay {
                        GeometryReader { geo in
                            let bandWidth = max(24, geo.size.width * 0.45)
                            let travel = geo.size.width + bandWidth * 2
                            let xOffset = -bandWidth + travel * phase
                            LinearGradient(
                                colors: [.clear, brightColor, .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: bandWidth)
                            .offset(x: xOffset)
                        }
                        .mask {
                            Text("思考中…")
                                .font(.system(size: 13.5, weight: .medium))
                        }
                    }
            }
        }
    }
}

// MARK: - Scroll Bottom Observer Helper

struct QaScrollBottomObserver: ViewModifier {
    let onBottomStateChanged: (Bool) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { geo in
                let maxOffsetY = max(0, geo.contentSize.height - geo.containerSize.height)
                let distanceFromBottom = maxOffsetY - (geo.contentOffset.y + geo.contentInsets.top)
                return distanceFromBottom <= 44
            } action: { _, isNearBottom in
                onBottomStateChanged(isNearBottom)
            }
        } else {
            content
        }
    }
}
