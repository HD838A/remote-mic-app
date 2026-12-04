import AppKit
import ApplicationServices
import Foundation

/// Length-only observation of the input method's visible panel during a voice
/// session. It reads roles, sizes and text lengths through the public
/// accessibility API. It never keeps the text.
final class VoiceToolPanelObserver {
    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> VoiceFnTapScheduledTask
    typealias Clock = () -> TimeInterval

    struct Reading: Equatable {
        var processFound = false
        var windows = 0
        var wideWindows = 0
        var textElements = 0
        var longestText = 0
    }

    /// The counts of one session. A panel wider than `wideWindowWidth` points
    /// is a candidate or result panel. The hint panel shown during recording
    /// is narrower.
    struct Summary: Equatable {
        static let wideWindowWidth: CGFloat = 200

        private(set) var samples = 0
        private(set) var readings = 0
        private(set) var maximumWindows = 0
        private(set) var wideWindowSeen = false
        private(set) var maximumTextElements = 0
        private(set) var longestText = 0
        private(set) var firstSeenMilliseconds: Int?
        private(set) var lastSeenMilliseconds: Int?

        mutating func observe(_ reading: Reading, offsetMilliseconds: Int) {
            samples += 1
            guard reading.windows > 0 else { return }
            readings += 1
            maximumWindows = max(maximumWindows, reading.windows)
            wideWindowSeen = wideWindowSeen || reading.wideWindows > 0
            maximumTextElements = max(maximumTextElements, reading.textElements)
            longestText = max(longestText, reading.longestText)
            if firstSeenMilliseconds == nil { firstSeenMilliseconds = offsetMilliseconds }
            lastSeenMilliseconds = offsetMilliseconds
        }

        /// Offsets count from the start of the observation.
        var encoded: String {
            "panel_samples=\(samples) panel_seen=\(readings > 0) " +
                "panel_first_seen_ms=\(firstSeenMilliseconds.map(String.init) ?? "none") " +
                "panel_last_seen_ms=\(lastSeenMilliseconds.map(String.init) ?? "none") " +
                "panel_windows_max=\(maximumWindows) panel_wide_window_seen=\(wideWindowSeen) " +
                "panel_text_elements_max=\(maximumTextElements) panel_longest_text=\(longestText)"
        }
    }

    private static let textRoles: Set<String> = ["AXStaticText", "AXTextArea", "AXTextField"]
    private static let maximumElements = 120

    private let pollInterval: TimeInterval
    private let tailInterval: TimeInterval
    private let schedule: Scheduler
    private let clock: Clock
    private let read: (String) -> Reading?
    private let log: (String) -> Void

    private var task: VoiceFnTapScheduledTask?
    private var bundleIdentifier: String?
    private var startedAt: TimeInterval?
    private var finishedAt: TimeInterval?
    private var pendingReason = "voice_session_end"
    private var summary = Summary()
    private var readFailures = 0

    init(
        pollInterval: TimeInterval = 0.25,
        tailInterval: TimeInterval = 1.5,
        schedule: @escaping Scheduler = VoiceFnTapScheduledTask.mainQueue,
        clock: @escaping Clock = { ProcessInfo.processInfo.systemUptime },
        read: @escaping (String) -> Reading? = VoiceToolPanelObserver.readPanel,
        log: @escaping (String) -> Void = AppLogger.shared.write
    ) {
        self.pollInterval = pollInterval
        self.tailInterval = tailInterval
        self.schedule = schedule
        self.clock = clock
        self.read = read
        self.log = log
    }

    /// The input source ID is the bundle identifier of the input method process
    /// followed by the input mode, for example `com.example.inputmethod.pinyin`.
    static func processBundleIdentifier(inputSourceID: String) -> String {
        inputSourceID.split(separator: ".").dropLast().joined(separator: ".")
    }

    /// Starts a new observation. The observation covers the voice session and a
    /// short tail after it, because the input method can show a panel after the
    /// key is released.
    func start(bundleIdentifier: String) {
        if self.bundleIdentifier != nil { complete(reason: "superseded") }
        guard let first = read(bundleIdentifier) else {
            log("VOICE PANEL OBSERVATION result=unavailable reason=accessibility_denied")
            return
        }
        guard first.processFound else {
            log("VOICE PANEL OBSERVATION result=unavailable reason=process_not_found")
            return
        }
        self.bundleIdentifier = bundleIdentifier
        summary = Summary()
        readFailures = 0
        startedAt = clock()
        poll()
    }

    func finish(reason: String = "voice_session_end") {
        guard bundleIdentifier != nil, finishedAt == nil else { return }
        finishedAt = clock()
        pendingReason = reason
    }

    /// Logs now and stops observing.
    func cancel(reason: String = "external") {
        guard bundleIdentifier != nil else { return }
        complete(reason: reason)
    }

    private func poll() {
        guard let bundleIdentifier, let startedAt else { return }
        let now = clock()
        let offset = Int(((now - startedAt) * 1_000).rounded())
        if let reading = read(bundleIdentifier) {
            summary.observe(reading, offsetMilliseconds: offset)
        } else {
            readFailures += 1
        }
        if let finishedAt, now - finishedAt >= tailInterval {
            complete(reason: pendingReason)
            return
        }
        task = schedule(pollInterval) { [weak self] in
            self?.poll()
        }
    }

    private func complete(reason: String) {
        task?.cancel()
        task = nil
        self.bundleIdentifier = nil
        startedAt = nil
        finishedAt = nil
        log(
            "VOICE PANEL OBSERVATION result=observed reason=\(reason) " +
                "panel_read_failures=\(readFailures) \(summary.encoded)"
        )
    }

    /// Reads the panel windows of the input method process. Returns nil when
    /// the accessibility API cannot be used.
    static func readPanel(bundleIdentifier: String) -> Reading? {
        guard AXIsProcessTrusted() else { return nil }
        var reading = Reading()
        let applications = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        reading.processFound = !applications.isEmpty
        var remainingElements = maximumElements
        for application in applications {
            let element = AXUIElementCreateApplication(application.processIdentifier)
            guard let windows = attribute(element, kAXWindowsAttribute) as? [AXUIElement] else { continue }
            for window in windows {
                reading.windows += 1
                if width(window) > Summary.wideWindowWidth { reading.wideWindows += 1 }
                accumulate(window, depth: 0, reading: &reading, remaining: &remainingElements)
            }
        }
        return reading
    }

    private static func accumulate(
        _ element: AXUIElement,
        depth: Int,
        reading: inout Reading,
        remaining: inout Int
    ) {
        guard depth < 6, remaining > 0 else { return }
        remaining -= 1
        let role = attribute(element, kAXRoleAttribute) as? String
        if role.map(textRoles.contains) == true {
            let lengths = [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute]
                .compactMap { attribute(element, $0) as? String }
                .map(\.count)
            if let longest = lengths.max(), longest > 0 {
                reading.textElements += 1
                reading.longestText = max(reading.longestText, longest)
            }
        }
        guard let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] else { return }
        for child in children {
            accumulate(child, depth: depth + 1, reading: &reading, remaining: &remaining)
        }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func width(_ window: AXUIElement) -> CGFloat {
        guard let value = attribute(window, kAXSizeAttribute) else { return 0 }
        var size = CGSize.zero
        AXValueGetValue(unsafeBitCast(value, to: AXValue.self), .cgSize, &size)
        return size.width
    }
}
