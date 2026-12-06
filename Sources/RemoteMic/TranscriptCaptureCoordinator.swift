import AppKit
import ApplicationServices
import Foundation

struct TranscriptTextChange: Equatable {
    let oldRange: NSRange
    let newRange: NSRange
    let newText: String
}

struct CapturedTranscript: Equatable {
    let sessionID: UUID
    let startedAt: Date
    let endedAt: Date
    let applicationName: String
    let bundleIdentifier: String
    let source: UsageEventSource
    let text: String
}

struct FrontmostApplicationMetadata: Equatable, Sendable {
    let applicationName: String
    let bundleIdentifier: String

    static func current(excludingBundleIdentifier: String? = nil) -> Self? {
        guard let application = NSWorkspace.shared.frontmostApplication,
              let bundleIdentifier = application.bundleIdentifier?.trimmingCharacters(
                  in: .whitespacesAndNewlines
              ),
              !bundleIdentifier.isEmpty,
              bundleIdentifier != excludingBundleIdentifier
        else { return nil }

        let localizedName = application.localizedName?.trimmingCharacters(
            in: .whitespacesAndNewlines
        ) ?? ""
        return Self(
            applicationName: localizedName.isEmpty ? bundleIdentifier : localizedName,
            bundleIdentifier: bundleIdentifier
        )
    }
}

struct TranscriptCaptureSnapshot: Equatable {
    let focusIdentity: String
    let applicationName: String
    let bundleIdentifier: String
    /// The accessibility role of the focused field, for example `AXTextArea`.
    var role: String = ""
    let text: String
    let selection: NSRange
    let isSafeEditableDestination: Bool

    static func system() -> TranscriptCaptureSnapshot? {
        guard AXIsProcessTrusted() else { return nil }
        // 自己是前台时不做 AX：同进程查询会进 SwiftUI view graph（#678 同类），
        // 语义上也不该把自家设置窗口当成转录目标。
        guard !AXSelfTargetPolicy.isOwnFrontmostApplication() else { return nil }
        let systemWideElement = AXUIElementCreateSystemWide()
        guard let focusedElement = axElement(
            systemWideElement,
            attribute: kAXFocusedUIElementAttribute as CFString
        ) else { return nil }

        var processIdentifier: pid_t = 0
        guard AXUIElementGetPid(focusedElement, &processIdentifier) == .success,
              !AXSelfTargetPolicy.isOwnProcess(processIdentifier),
              let application = NSRunningApplication(processIdentifier: processIdentifier),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == processIdentifier,
              let text = axString(focusedElement, attribute: kAXValueAttribute as CFString),
              let selection = axRange(
                focusedElement,
                attribute: kAXSelectedTextRangeAttribute as CFString
              ),
              selection.location >= 0,
              NSMaxRange(selection) <= (text as NSString).length
        else { return nil }

        let role = axString(focusedElement, attribute: kAXRoleAttribute as CFString) ?? ""
        let subrole = axString(focusedElement, attribute: kAXSubroleAttribute as CFString) ?? ""
        let roleIsEditable = role == "AXTextArea" || role == "AXTextField" || role == "AXComboBox"
        let enabled = axBool(focusedElement, attribute: kAXEnabledAttribute as CFString) ?? true
        let editable = axBool(focusedElement, attribute: "AXEditable" as CFString) ?? roleIsEditable
        let protectedContent = axBool(
            focusedElement,
            attribute: "AXProtectedContent" as CFString
        ) ?? false
        let semanticText = [
            axString(focusedElement, attribute: kAXIdentifierAttribute as CFString),
            axString(focusedElement, attribute: kAXTitleAttribute as CFString),
            axString(focusedElement, attribute: kAXDescriptionAttribute as CFString),
            axString(focusedElement, attribute: kAXHelpAttribute as CFString),
            axString(focusedElement, attribute: kAXPlaceholderValueAttribute as CFString),
        ].compactMap { $0 }.joined(separator: " ")

        return TranscriptCaptureSnapshot(
            focusIdentity: "\(processIdentifier):\(CFHash(focusedElement))",
            applicationName: application.localizedName ?? "",
            bundleIdentifier: application.bundleIdentifier ?? "",
            role: role,
            text: text,
            selection: selection,
            isSafeEditableDestination: isSafeEditable(
                role: role,
                subrole: subrole,
                enabled: enabled,
                editable: editable,
                protectedContent: protectedContent,
                semanticText: semanticText
            )
        )
    }

    private static func isSafeEditable(
        role: String,
        subrole: String,
        enabled: Bool,
        editable: Bool,
        protectedContent: Bool,
        semanticText: String
    ) -> Bool {
        guard enabled, editable, !protectedContent else { return false }
        guard role == "AXTextArea" || role == "AXTextField" || role == "AXComboBox" else {
            return false
        }
        guard role != "AXSecureTextField", subrole != "AXSecureTextField" else { return false }
        let normalized = semanticText.lowercased()
        let sensitiveTerms = [
            "password", "passcode", "secret", "api key", "apikey", "token",
            "credit card", "search", "find", "filter", "address bar", "settings",
            "preferences", "command palette", "密码", "口令", "密钥", "令牌",
            "信用卡", "搜索", "查找", "筛选", "设置", "偏好",
        ]
        return !sensitiveTerms.contains(where: normalized.contains)
    }

    private static func axElement(_ element: AXUIElement, attribute: CFString) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let value,
              CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    private static func axString(_ element: AXUIElement, attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private static func axBool(_ element: AXUIElement, attribute: CFString) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else {
            return nil
        }
        return value as? Bool
    }

    private static func axRange(_ element: AXUIElement, attribute: CFString) -> NSRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let value,
              CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        let axValue = unsafeBitCast(value, to: AXValue.self)
        guard AXValueGetType(axValue) == .cfRange else { return nil }
        var range = CFRange()
        guard AXValueGetValue(axValue, .cfRange, &range) else { return nil }
        return NSRange(location: range.location, length: range.length)
    }
}

final class TranscriptCaptureCoordinator {
    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> VoiceFnTapScheduledTask
    typealias SnapshotProvider = () -> TranscriptCaptureSnapshot?
    typealias Logger = (String) -> Void

    private static let maximumTranscriptCharacters = 8_000

    private struct ActiveSession {
        let id: UUID
        let generation: UInt64
        let startedAt: Date
        let source: UsageEventSource
        let target: TranscriptCaptureSnapshot
        let sampleOrigin: TimeInterval
        var endedAt: Date?
        var stableText: String?
        var stableSince: TimeInterval?
        var acceptedChange: TranscriptTextChange?
        var loggedSnapshotUnavailableAfterFinish = false
        var timeline = TranscriptLengthTimeline()
        /// Lengths around a change that is not an insertion at the caret.
        var discontinuity: String?
    }

    private struct PendingSession {
        let id: UUID
        let generation: UInt64
        let startedAt: Date
        let source: UsageEventSource
        let snapshotDeadline: TimeInterval
        var endedAt: Date?
    }

    private let initialSnapshotTimeout: TimeInterval
    private let pollInterval: TimeInterval
    private let stableDuration: TimeInterval
    private let totalTimeout: TimeInterval
    private let isEnabled: () -> Bool
    private let schedule: Scheduler
    private let clock: () -> TimeInterval
    private let snapshot: SnapshotProvider
    private let onCapture: (CapturedTranscript) -> Void
    private let log: Logger

    private var generation: UInt64 = 0
    private var pendingSession: PendingSession?
    private var activeSession: ActiveSession?
    private var initialSnapshotTask: VoiceFnTapScheduledTask?
    private var pollTask: VoiceFnTapScheduledTask?
    private var timeoutTask: VoiceFnTapScheduledTask?

    init(
        initialSnapshotTimeout: TimeInterval = 1.25,
        pollInterval: TimeInterval = 0.125,
        stableDuration: TimeInterval = 0.9,
        totalTimeout: TimeInterval = 8,
        isEnabled: @escaping () -> Bool,
        schedule: @escaping Scheduler = VoiceFnTapScheduledTask.mainQueue,
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        snapshot: @escaping SnapshotProvider = TranscriptCaptureSnapshot.system,
        onCapture: @escaping (CapturedTranscript) -> Void,
        log: @escaping Logger = AppLogger.shared.write
    ) {
        self.initialSnapshotTimeout = initialSnapshotTimeout
        self.pollInterval = pollInterval
        self.stableDuration = stableDuration
        self.totalTimeout = totalTimeout
        self.isEnabled = isEnabled
        self.schedule = schedule
        self.clock = clock
        self.snapshot = snapshot
        self.onCapture = onCapture
        self.log = log
    }

    func startSession(
        sessionID: UUID = UUID(),
        startedAt: Date,
        source: UsageEventSource
    ) {
        settleExistingSessionBeforeNextStart()
        guard isEnabled() else {
            log("TRANSCRIPT CAPTURE skipped reason=feature_disabled")
            return
        }
        generation &+= 1
        let pending = PendingSession(
            id: sessionID,
            generation: generation,
            startedAt: startedAt,
            source: source,
            snapshotDeadline: clock() + initialSnapshotTimeout
        )
        guard let target = snapshot() else {
            pendingSession = pending
            log("TRANSCRIPT CAPTURE waiting reason=initial_focus_unavailable")
            scheduleInitialSnapshotRetry(generation: pending.generation)
            return
        }
        guard target.isSafeEditableDestination else {
            log("TRANSCRIPT CAPTURE skipped reason=unsafe_destination")
            return
        }
        activate(pending, target: target, recoveredAfterRetry: false)
    }

    private func activate(
        _ pending: PendingSession,
        target: TranscriptCaptureSnapshot,
        recoveredAfterRetry: Bool
    ) {
        initialSnapshotTask?.cancel()
        initialSnapshotTask = nil
        pendingSession = nil
        var session = ActiveSession(
            id: pending.id,
            generation: pending.generation,
            startedAt: pending.startedAt,
            source: pending.source,
            target: target,
            sampleOrigin: clock(),
            endedAt: pending.endedAt
        )
        session.timeline.observe(
            characters: target.text.count,
            selectionLocation: target.selection.location,
            selectionLength: target.selection.length,
            focusMatches: true,
            offsetMilliseconds: 0
        )
        activeSession = session
        log("TRANSCRIPT CAPTURE target_ready retry=\(recoveredAfterRetry) field_role=\(target.role)")
        if pending.endedAt != nil {
            scheduleFinishedSession(generation: pending.generation)
        } else {
            // The field is sampled during the press too, so the timeline shows
            // whether a change happened before or after the key was released.
            schedulePoll(generation: pending.generation)
        }
    }

    func finishSession(endedAt: Date) {
        if var pending = pendingSession, pending.endedAt == nil {
            pending.endedAt = endedAt
            pendingSession = pending
            return
        }
        guard isEnabled(), var session = activeSession, session.endedAt == nil else { return }
        session.endedAt = endedAt
        activeSession = session
        scheduleFinishedSession(generation: session.generation)
    }

    private func scheduleFinishedSession(generation: UInt64) {
        timeoutTask?.cancel()
        timeoutTask = schedule(totalTimeout) { [weak self] in
            guard self?.activeSession?.generation == generation else { return }
            self?.finishTimedOutSession(generation: generation)
        }
        poll(generation: generation)
    }

    func cancel(reason: String = "external") {
        let session = activeSession
        let hadSession = pendingSession != nil || session != nil
        clearState()
        guard hadSession else { return }
        if let session {
            var fields = ["TRANSCRIPT CAPTURE canceled reason=\(reason)", session.timeline.encoded]
            if let discontinuity = session.discontinuity { fields.insert(discontinuity, at: 1) }
            log(fields.joined(separator: " "))
        } else {
            log("TRANSCRIPT CAPTURE canceled reason=\(reason)")
        }
    }

    private func clearState() {
        generation &+= 1
        initialSnapshotTask?.cancel()
        pollTask?.cancel()
        timeoutTask?.cancel()
        initialSnapshotTask = nil
        pollTask = nil
        timeoutTask = nil
        pendingSession = nil
        activeSession = nil
    }

    private func scheduleInitialSnapshotRetry(generation: UInt64) {
        initialSnapshotTask = schedule(pollInterval) { [weak self] in
            self?.retryInitialSnapshot(generation: generation)
        }
    }

    private func retryInitialSnapshot(generation: UInt64) {
        guard let pending = pendingSession, pending.generation == generation else { return }
        guard isEnabled() else {
            cancel(reason: "feature_disabled_during_initial_focus")
            return
        }
        if let target = snapshot() {
            guard target.isSafeEditableDestination else {
                clearState()
                log("TRANSCRIPT CAPTURE skipped reason=unsafe_destination")
                return
            }
            activate(pending, target: target, recoveredAfterRetry: true)
            return
        }
        guard clock() < pending.snapshotDeadline else {
            clearState()
            log("TRANSCRIPT CAPTURE skipped reason=initial_focus_unavailable")
            return
        }
        scheduleInitialSnapshotRetry(generation: generation)
    }

    private func settleExistingSessionBeforeNextStart() {
        if pendingSession != nil {
            cancel(reason: "superseded_during_initial_focus")
            return
        }
        guard let session = activeSession else { return }
        guard session.endedAt != nil else {
            cancel(reason: "superseded_before_finish")
            return
        }
        if session.acceptedChange != nil {
            complete(session, reason: "next_session")
        } else if let updated = sessionAcceptingCurrentSnapshot(session) {
            complete(updated, reason: "next_session_snapshot")
        } else {
            cancel(reason: "superseded_without_text_change")
        }
    }

    private func sessionAcceptingCurrentSnapshot(_ session: ActiveSession) -> ActiveSession? {
        guard let current = snapshot(),
              current.isSafeEditableDestination,
              current.focusIdentity == session.target.focusIdentity,
              current.bundleIdentifier == session.target.bundleIdentifier,
              let change = Self.continuousChange(
                  original: session.target.text,
                  updated: current.text,
                  originalSelection: session.target.selection
              ),
              change.oldRange == session.target.selection,
              !change.newText.isEmpty,
              change.newText.count <= Self.maximumTranscriptCharacters
        else { return nil }
        var updated = session
        updated.acceptedChange = change
        return updated
    }

    private func schedulePoll(generation: UInt64) {
        pollTask = schedule(pollInterval) { [weak self] in
            self?.poll(generation: generation)
        }
    }

    private func poll(generation: UInt64) {
        guard var session = activeSession, session.generation == generation else { return }
        guard isEnabled() else {
            cancel(reason: "feature_disabled_during_poll")
            return
        }
        let current = snapshot()
        session.timeline.observe(
            characters: current?.text.count,
            selectionLocation: current?.selection.location,
            selectionLength: current?.selection.length,
            focusMatches: current.map {
                $0.focusIdentity == session.target.focusIdentity &&
                    $0.bundleIdentifier == session.target.bundleIdentifier
            } ?? true,
            offsetMilliseconds: Int(((clock() - session.sampleOrigin) * 1_000).rounded())
        )
        activeSession = session
        guard session.endedAt != nil else {
            schedulePoll(generation: generation)
            return
        }
        guard let current else {
            if !session.loggedSnapshotUnavailableAfterFinish {
                session.loggedSnapshotUnavailableAfterFinish = true
                log(
                    "TRANSCRIPT CAPTURE waiting reason=snapshot_unavailable_after_finish " +
                        "retry_ms=\(Int(pollInterval * 1_000))"
                )
            }
            activeSession = session
            schedulePoll(generation: generation)
            return
        }
        guard current.isSafeEditableDestination else {
            completeAcceptedChangeOrCancel(session, reason: "destination_became_unsafe")
            return
        }
        guard current.focusIdentity == session.target.focusIdentity,
              current.bundleIdentifier == session.target.bundleIdentifier else {
            completeAcceptedChangeOrCancel(session, reason: "destination_changed")
            return
        }

        if current.text == session.target.text {
            if current.text.isEmpty, session.acceptedChange != nil {
                complete(session, reason: "destination_cleared")
                return
            }
            session.stableText = nil
            session.stableSince = nil
            session.acceptedChange = nil
        } else if let change = Self.continuousChange(
            original: session.target.text,
            updated: current.text,
            originalSelection: session.target.selection
        ), change.oldRange == session.target.selection,
           !change.newText.isEmpty,
           change.newText.count <= Self.maximumTranscriptCharacters {
            if session.stableText != current.text {
                session.stableText = current.text
                session.stableSince = clock()
                session.acceptedChange = change
            } else if let stableSince = session.stableSince,
                      clock() - stableSince >= stableDuration,
                      current.selection.length == 0,
                      current.selection.location == NSMaxRange(change.newRange),
                      session.endedAt != nil {
                complete(session, reason: "stable")
                return
            }
        } else if current.text.isEmpty, session.acceptedChange != nil {
            complete(session, reason: "destination_cleared")
            return
        } else {
            // Record lengths and caret positions around a change that is not an
            // insertion at the original caret. The text itself is not logged.
            session.discontinuity =
                "text_before_characters=\(session.target.text.count) " +
                "text_after_characters=\(current.text.count) " +
                "selection_before=\(session.target.selection.location):\(session.target.selection.length) " +
                "selection_after=\(current.selection.location):\(current.selection.length)"
            activeSession = session
            completeAcceptedChangeOrCancel(session, reason: "discontinuous_after_finish")
            return
        }

        activeSession = session
        schedulePoll(generation: generation)
    }

    private func finishTimedOutSession(generation: UInt64) {
        guard let session = activeSession, session.generation == generation else { return }
        completeAcceptedChangeOrCancel(session, reason: "timeout")
    }

    private func completeAcceptedChangeOrCancel(_ session: ActiveSession, reason: String) {
        guard session.acceptedChange != nil else {
            cancel(reason: reason)
            return
        }
        complete(session, reason: reason)
    }

    private func complete(_ session: ActiveSession, reason: String) {
        guard let endedAt = session.endedAt,
              let change = session.acceptedChange,
              !change.newText.isEmpty
        else {
            cancel(reason: "missing_accepted_change")
            return
        }
        let captured = CapturedTranscript(
            sessionID: session.id,
            startedAt: session.startedAt,
            endedAt: endedAt,
            applicationName: session.target.applicationName,
            bundleIdentifier: session.target.bundleIdentifier,
            source: session.source,
            text: change.newText
        )
        clearState()
        log(
            "TRANSCRIPT CAPTURE saved reason=\(reason) " +
                "bundle=\(session.target.bundleIdentifier) characters=\(change.newText.count) " +
                "field_role=\(session.target.role) \(session.timeline.encoded)"
        )
        onCapture(captured)
    }

    static func continuousChange(
        original: String,
        updated: String,
        originalSelection: NSRange
    ) -> TranscriptTextChange? {
        let originalNSString = original as NSString
        guard originalSelection.location >= 0,
              NSMaxRange(originalSelection) <= originalNSString.length
        else { return nil }
        let prefix = originalNSString.substring(to: originalSelection.location)
        let suffix = originalNSString.substring(from: NSMaxRange(originalSelection))
        let updatedNSString = updated as NSString
        let prefixLength = (prefix as NSString).length
        let suffixLength = (suffix as NSString).length
        guard updated.hasPrefix(prefix),
              updated.hasSuffix(suffix),
              updatedNSString.length >= prefixLength + suffixLength
        else { return nil }
        let newRange = NSRange(
            location: prefixLength,
            length: updatedNSString.length - prefixLength - suffixLength
        )
        guard newRange.length > 0 || originalSelection.length > 0 else { return nil }
        return TranscriptTextChange(
            oldRange: originalSelection,
            newRange: newRange,
            newText: updatedNSString.substring(with: newRange)
        )
    }
}
