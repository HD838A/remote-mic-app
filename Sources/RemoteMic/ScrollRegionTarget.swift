import AppKit
import ApplicationServices
import CoreGraphics

/// A recorded or preset definition of the area that Page Up / Page Down scrolls.
///
/// This is deliberately independent from `AccessibilityFocusTarget`: scroll
/// regions and input fields describe different things and must never share a
/// field or a matching path (decision S17).
struct ScrollRegionTarget: Codable, Equatable {
    enum Source: String, Codable {
        case preset
        case learned
    }

    enum Strategy: String, Codable {
        case accessibilityPageAction
        /// 合成滚轮翻页；具体使用像素滚轮还是行滚轮由预置规则决定。
        case lineWheel

        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            switch raw {
            case "accessibilityPageAction": self = .accessibilityPageAction
            // `pixelWheel` was written by early builds; treat it as a line wheel.
            case "lineWheel", "pixelWheel": self = .lineWheel
            default: self = .lineWheel
            }
        }
    }

    var role: String
    var identifier: String
    var windowTitle: String
    var context: String
    var normalizedFrame: NormalizedAccessibilityFrame?
    var source: Source
    var strategy: Strategy
}

/// 滚到内容两端。与翻页的区别是绝对位置语义，因此不参与按住连发。
enum ScrollEdge {
    case top
    case bottom
}

enum ScrollPageDirection {
    case up
    case down

    /// Positive deltas reveal earlier content, matching the existing line-scroll
    /// actions (decision S5).
    var wheelSign: Int32 {
        switch self {
        case .up: return 1
        case .down: return -1
        }
    }
}

/// How far a relative page action moves: one screen or half a screen.
enum ScrollPageStep {
    case full
    case half

    var fraction: Double {
        switch self {
        case .full: return ScrollRegionRule.fullPageFraction
        case .half: return ScrollRegionRule.halfPageFraction
        }
    }

    var logName: String {
        switch self {
        case .full: return "full"
        case .half: return "half"
        }
    }
}

/// Synthetic wheel units used by page and half-page actions.
///
/// AppKit、WebKit 和 Chromium 实测按像素单位精确移动；WorkBuddy 只接受行单位，
/// 因此由 `ScrollRegionPreset.Rule` 为每个 App 选择单位。
enum ScrollPageWheelUnit: String, Equatable {
    case pixel
    case line

    var logName: String { rawValue }
    var totalLogField: String { self == .pixel ? "total_pixels" : "total_lines" }
    var chunkLogField: String { self == .pixel ? "pixels_per_chunk" : "lines_per_chunk" }
}

enum ScrollRegionMatch {
    case matched(Int)
    case failed(ScrollPageOutcome)
}

enum ScrollPageOutcome: String, Equatable {
    case scrolledByPageAction
    /// 一次性滚到内容两端（绝对位置，不可连发）。
    case scrolledToEdge
    case scrolledByPixelWheel
    /// Wheel chunks were accepted by the queue; the final result arrives in the
    /// log as `completed` or `aborted`, never as a synchronous success.
    case queued
    /// Remaining chunks were cancelled because the target changed or a newer
    /// page request superseded this one.
    case cancelled
    case accessibilityUnavailable
    case noFrontmostApplication
    case needsCalibration
    case regionUnavailable
    case regionMismatch
    case ambiguous
    case eventFailed

    var didScroll: Bool {
        self == .scrolledByPageAction || self == .scrolledByPixelWheel || self == .scrolledToEdge
    }

    var wasHandled: Bool {
        didScroll || self == .queued
    }
}

/// Snapshot of one scrollable node, used by the pure selection and matching
/// helpers so they can be tested without a live accessibility tree.
struct ScrollRegionDescriptor: Equatable {
    let role: String
    let identifier: String
    let context: String
    let frame: CGRect
    let windowFrame: CGRect
}

enum ScrollRegionRule {
    /// Narrower than this fraction of the window is treated as a sidebar and
    /// skipped when a wider content area exists.
    static let sidebarWidthRatio: Double = 0.45

    /// 像素单位滚轮在 AppKit、WebKit 和 Chromium 中按请求点数精确移动，翻页优先使用像素滚轮。
    ///
    /// WorkBuddy 实测忽略合成像素滚轮，只接受行单位滚轮；其回退保持已验证的
    /// 12 pt/行、10 行一块（实测 10 行约 120 pt）。20 行块会在 Chromium 中被视口封顶，
    /// 多块叠加会把整页/半页放大成多屏。12 pt/行只是行滚轮回退的换算基准，不是产品层面的
    /// “一屏”定义；目标距离按目标区域可视高度计算（见
    /// feature/scroll-region-page-actions/PRODUCT_SPEC.md）。
    static let overlapRatio: Double = 0.10
    static let fullPageFraction: Double = 1 - overlapRatio
    static let halfPageFraction: Double = 0.50
    /// 像素滚轮单块上限：避免一次投递过大事件，同时保持总像素数精确相加。
    static let pixelsPerChunk: Int32 = 400
    static let linesPerChunk: Int32 = 10
    static let pointsPerLine: Double = 12
    /// 超高窗口的行回退总行数上限，避免一次按键产生过长的投递队列。
    static let maximumPageLines: Int32 = 120
    static let chunkInterval: TimeInterval = 0.060

    /// 滚到内容两端用的总行数。到边缘是绝对位置语义，冲过头会被内容边界自然截住，
    /// 所以这里故意给一个足够大的值，一次投递完成，不做逐屏逼近。
    static let edgeScrollLines: Int32 = 600
    /// 单块上限：一次投递太多行会被部分 App 加速，分块更稳。
    static let edgeLinesPerChunk: Int32 = 150

    /// Total pixel-wheel points for one page or half page.
    static func pageScrollPixels(regionHeight: Double, step: ScrollPageStep) -> Int32 {
        guard regionHeight > 0, regionHeight.isFinite else { return 1 }
        let target = regionHeight * step.fraction
        let pixels = target.rounded()
        guard pixels.isFinite else { return 1 }
        return max(1, Int32(min(Double(Int32.max), pixels)))
    }

    /// Total line-wheel lines for one page or half page (WorkBuddy fallback).
    static func pageScrollLines(regionHeight: Double, step: ScrollPageStep) -> Int32 {
        guard regionHeight > 0, regionHeight.isFinite else { return 1 }
        let target = regionHeight * step.fraction
        let lines = (target / pointsPerLine).rounded()
        guard lines.isFinite else { return maximumPageLines }
        return max(1, Int32(min(Double(maximumPageLines), lines)))
    }

    static func wheelChunkCount(total: Int32, chunk: Int32) -> Int {
        guard total > 0, chunk > 0 else { return 0 }
        return Int((Int64(total) + Int64(chunk) - 1) / Int64(chunk))
    }

    static func wheelChunkAmount(total: Int32, chunk: Int32, index: Int) -> Int32 {
        guard total > 0, chunk > 0, index >= 0 else { return 0 }
        let sent = Int64(index) * Int64(chunk)
        guard sent < Int64(total) else { return 0 }
        return Int32(min(Int64(chunk), Int64(total) - sent))
    }

    /// Number of line-wheel chunks needed for a page distance.
    static func pageWheelChunks(totalLines: Int32) -> Int {
        wheelChunkCount(total: totalLines, chunk: linesPerChunk)
    }

    /// Lines sent by one chunk; the final chunk may be shorter than `linesPerChunk`.
    static func pageWheelLines(totalLines: Int32, index: Int) -> Int32 {
        wheelChunkAmount(total: totalLines, chunk: linesPerChunk, index: index)
    }

    /// Number of pixel-wheel chunks needed for a page distance.
    static func pixelWheelChunks(totalPixels: Int32) -> Int {
        wheelChunkCount(total: totalPixels, chunk: pixelsPerChunk)
    }

    /// Pixels sent by one chunk; the final chunk may be shorter than `pixelsPerChunk`.
    static func pixelWheelPixels(totalPixels: Int32, index: Int) -> Int32 {
        wheelChunkAmount(total: totalPixels, chunk: pixelsPerChunk, index: index)
    }

    /// Rejects records that would map outside the target window.
    static func isValid(normalizedFrame frame: NormalizedAccessibilityFrame) -> Bool {
        let values = [frame.x, frame.y, frame.width, frame.height]
        guard values.allSatisfy(\.isFinite) else { return false }
        guard frame.width > 0, frame.height > 0 else { return false }
        guard (0...1).contains(frame.x), (0...1).contains(frame.y) else { return false }
        return frame.x + frame.width <= 1.0001 && frame.y + frame.height <= 1.0001
    }

    static func normalizedFrame(
        elementFrame: CGRect,
        windowFrame: CGRect
    ) -> NormalizedAccessibilityFrame? {
        guard windowFrame.width > 0, windowFrame.height > 0 else { return nil }
        return NormalizedAccessibilityFrame(
            x: (elementFrame.minX - windowFrame.minX) / windowFrame.width,
            y: (elementFrame.minY - windowFrame.minY) / windowFrame.height,
            width: elementFrame.width / windowFrame.width,
            height: elementFrame.height / windowFrame.height
        )
    }

    /// Picks the content area of a window: the largest candidate that is wide
    /// enough to be content, falling back to the largest candidate when an app
    /// only exposes a narrow list (企业微信 only exposes its conversation list).
    /// A container covering (almost) the whole window is not a useful region:
    /// Chromium exposes the entire page as one `AXWebArea`, and scrolling its
    /// centre says nothing about which column the user meant.
    static func acceptsContainer(containerArea: Double, windowArea: Double) -> Bool {
        guard windowArea > 0, containerArea > 0 else { return false }
        let ratio = containerArea / windowArea
        return ratio >= 0.02 && ratio <= 0.90
    }

    static func presetCandidateIndex(in descriptors: [ScrollRegionDescriptor]) -> Int? {
        guard !descriptors.isEmpty else { return nil }
        let wide = descriptors.enumerated().filter { _, descriptor in
            descriptor.windowFrame.width > 0 &&
                descriptor.frame.width / descriptor.windowFrame.width >= sidebarWidthRatio
        }
        let pool = wide.isEmpty ? Array(descriptors.enumerated()) : wide
        return pool.max { lhs, rhs in
            area(lhs.element.frame) < area(rhs.element.frame)
        }?.offset
    }

    /// Scores a live candidate against a learned record. Returns `nil` when the
    /// candidate cannot plausibly be the recorded region.
    static func matchScore(
        candidate: ScrollRegionDescriptor,
        recorded: ScrollRegionTarget
    ) -> Int? {
        guard candidate.role == recorded.role else { return nil }
        var score = 0
        var strong = 0
        if valuesMatch(candidate.identifier, recorded.identifier) {
            score += 500
            strong += 1
        }
        if valuesMatch(candidate.context, recorded.context) {
            score += 160
            strong += 1
        } else if contextSimilarity(candidate.context, recorded.context) >= 0.5 {
            score += 90
            strong += 1
        }

        if let recordedFrame = recorded.normalizedFrame,
           let candidateFrame = normalizedFrame(
               elementFrame: candidate.frame,
               windowFrame: candidate.windowFrame
           ) {
            let distance = abs(recordedFrame.x - candidateFrame.x) +
                abs(recordedFrame.y - candidateFrame.y) +
                abs(recordedFrame.width - candidateFrame.width) +
                abs(recordedFrame.height - candidateFrame.height)
            score += max(0, 120 - Int(distance * 120))
            if distance <= 0.08 { strong += 1 }
        }
        guard strong > 0 else { return nil }
        return score >= 120 ? score : nil
    }

    /// Picks the learned target only when it wins by a clear margin; ties are
    /// reported as ambiguous instead of guessing (decision S13).
    static func bestMatchIndex(
        in descriptors: [ScrollRegionDescriptor],
        recorded: ScrollRegionTarget
    ) -> ScrollRegionMatch {
        let scored = descriptors.enumerated().compactMap { index, descriptor -> (Int, Int)? in
            guard let score = matchScore(candidate: descriptor, recorded: recorded) else { return nil }
            return (index, score)
        }
        guard let best = scored.max(by: { $0.1 < $1.1 }) else { return .failed(.regionMismatch) }
        if let second = scored.filter({ $0.0 != best.0 }).map(\.1).max(), best.1 - second < 40 {
            return .failed(.ambiguous)
        }
        return .matched(best.0)
    }

    private static func area(_ rect: CGRect) -> Double {
        Double(max(0, rect.width)) * Double(max(0, rect.height))
    }

    private static func valuesMatch(_ lhs: String, _ rhs: String) -> Bool {
        let left = lhs.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let right = rhs.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !left.isEmpty, !right.isEmpty else { return false }
        return left == right
    }

    private static func contextSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let left = tokens(lhs)
        let right = tokens(rhs)
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        return Double(left.intersection(right).count) / Double(max(left.count, right.count))
    }

    private static func tokens(_ value: String) -> Set<String> {
        Set(
            value.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 2 }
        )
    }
}

enum ScrollRegionPreset {
    /// How a preset app finds its region without learning.
    enum Placement: String {
        /// Use the measured content container when one is smaller than the window.
        case container
        /// Scroll the window rectangle at its centre. Used for apps that expose a
        /// single whole-window web area; safer than picking the largest container,
        /// which can be a sidebar.
        case windowRect
    }

    struct Rule {
        let bundleIdentifier: String
        let strategy: ScrollRegionTarget.Strategy
        let placement: Placement
        let wheelUnit: ScrollPageWheelUnit

        init(
            bundleIdentifier: String,
            strategy: ScrollRegionTarget.Strategy,
            placement: Placement,
            wheelUnit: ScrollPageWheelUnit = .pixel
        ) {
            self.bundleIdentifier = bundleIdentifier
            self.strategy = strategy
            self.placement = placement
            self.wheelUnit = wheelUnit
        }
    }

    /// Every app the product ships as a preset works without learning. Apps with
    /// a measured content container use it; the rest scroll the window rectangle,
    /// and the UI reports them as built-in rather than asking for learning.
    static let rules: [Rule] = [
        Rule(bundleIdentifier: "com.cmuxterm.app", strategy: .accessibilityPageAction, placement: .container),
        Rule(bundleIdentifier: "com.tencent.WeWorkMac", strategy: .accessibilityPageAction, placement: .container),
        Rule(bundleIdentifier: "com.google.Chrome", strategy: .lineWheel, placement: .container),
        Rule(bundleIdentifier: "com.tinyspeck.slackmacgap", strategy: .lineWheel, placement: .container),
        Rule(bundleIdentifier: "com.openai.codex", strategy: .lineWheel, placement: .container),
        Rule(bundleIdentifier: "com.tencent.workbuddy.mac", strategy: .lineWheel, placement: .windowRect,
             wheelUnit: .line),
        // DimAgent 只暴露一个覆盖整窗的 WebArea，学习记录也落在窗口矩形上，
        // 所以按窗口矩形投递滚轮，和记录命中时的结果一致，不必再挑容器。
        Rule(bundleIdentifier: "com.dimcode.app", strategy: .lineWheel, placement: .windowRect),
    ]

    static func rule(for bundleIdentifier: String) -> Rule? {
        rules.first { $0.bundleIdentifier == bundleIdentifier }
            ?? PresetApplication.allCases
                .first { $0.bundleIdentifier == bundleIdentifier }
                .map { _ in Rule(bundleIdentifier: bundleIdentifier, strategy: .lineWheel, placement: .windowRect) }
    }
}

/// Process-wide lookup so the action path does not need to reach into settings.
final class ScrollRegionTargetStore: @unchecked Sendable {
    static let shared = ScrollRegionTargetStore()

    private let lock = NSLock()
    private var targets: [String: ScrollRegionTarget] = [:]

    func replace(with profiles: [CustomApplicationProfile]) {
        lock.lock()
        defer { lock.unlock() }
        targets = profiles.reduce(into: [String: ScrollRegionTarget]()) { result, profile in
            guard let target = profile.scrollRegionTarget else { return }
            result[profile.bundleIdentifier] = target
        }
    }

    func target(for bundleIdentifier: String) -> ScrollRegionTarget? {
        lock.lock()
        defer { lock.unlock() }
        return targets[bundleIdentifier]
    }
}
