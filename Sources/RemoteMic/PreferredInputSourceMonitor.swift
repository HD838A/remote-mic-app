import AppKit

/// Observes Fn edges for diagnostics and manages the opt-in automatic input
/// source switch for the generic Voice Input Tool. Input-source switching is
/// never performed for third-party tools and never happens while auto switch is off.
final class PreferredInputSourceMonitor {
    typealias CurrentInputSourceIDProvider = () -> String?
    typealias InputSourceRestorer = (String) -> InputSourceSwitchOutcome
    typealias InputSourceActivationWaiter = (
        String,
        CurrentInputSourceIDProvider,
        () -> Bool
    ) -> Bool
    typealias AutomaticTargetProvider = () -> AutomaticInputSourceTarget?
    typealias AutomaticInputSourcePreparer = (String) -> InputSourceSwitchOutcome
    typealias MonitorInstaller = (@escaping (Bool) -> Void) -> Any?
    typealias MonitorRemover = (Any) -> Void
    typealias Logger = (String) -> Void

    private let currentInputSourceID: CurrentInputSourceIDProvider
    private let restoreInputSource: InputSourceRestorer
    private let waitForInputSourceActivation: InputSourceActivationWaiter
    private let automaticTarget: AutomaticTargetProvider
    private let prepareAutomaticInputSource: AutomaticInputSourcePreparer
    private let installMonitor: MonitorInstaller
    private let removeMonitor: MonitorRemover
    private let logger: Logger
    private let uptime: () -> TimeInterval

    private var monitor: Any?
    private var functionKeyIsPressed = false
    private var explicitVoiceSessionActivationPending = false
    var onInputSourceIdle: (() -> Void)?
    private var managedInputSourceSession: ManagedInputSourceSession?
    private var pendingRestoreConfirmation: PendingRestoreConfirmation?
    private var restoreConfirmationGeneration: UInt64 = 0
    /// True only when the latest explicit `beginVoiceSession()` call switched
    /// the system input source from another source to the target.
    private(set) var lastExplicitSessionSwitchedInputSource = false

    /// True while an explicit automatic session still owns a target switch from
    /// another source and has not restored yet. A rapid follow-up session can
    /// reuse this managed target without switching again; it still needs the
    /// bounded post-release commit window before restore.
    var hasActiveManagedInputSourceSwitch: Bool {
        guard let session = managedInputSourceSession,
              let previousInputSourceID = session.previousInputSourceID else {
            return false
        }
        return previousInputSourceID != session.targetInputSourceID
    }
    /// Privacy-safe diagnostics for the latest preparation attempt. Callers
    /// use this to report whether the target was unavailable or rejected.
    private(set) var lastPreparationOutcome: InputSourceSwitchOutcome?
    /// Stable reason for the latest failed preparation, covering rejection,
    /// unavailable/failed selection and activation timeout.
    private(set) var lastPreparationFailureReason: String?
    private static let activationTimeout: TimeInterval = 0.5
    private static let activationPollInterval: TimeInterval = 0.02

    private(set) var lastFunctionKeyDownAtForDiagnostics: TimeInterval?
    private(set) var lastFunctionKeyUpAtForDiagnostics: TimeInterval?

    var hasPhysicalFunctionKeyDown: Bool { functionKeyIsPressed }

    var functionKeyIsPressedForDiagnostics: Bool {
        functionKeyIsPressed
    }

    /// True while an automatic session still owns restore work. Callers use
    /// this to keep configuration controls locked through the audio tail and
    /// the bounded software-Fn commit window.
    var hasPendingInputSourceWork: Bool {
        managedInputSourceSession != nil || pendingRestoreConfirmation != nil
    }

    private struct PendingRestoreConfirmation {
        let previousInputSourceID: String?
        let generation: UInt64
    }

    private struct ManagedInputSourceSession {
        enum Owner: Hashable {
            case functionKey
            case explicitVoice
        }

        let previousInputSourceID: String?
        let targetInputSourceID: String
        var owners: Set<Owner>
        var activationPending: Bool
        var voiceSessionStarted: Bool
        var restoresPrevious: Bool
        var restorePending: Bool
        var drainCompleted: Bool
    }

    init(
        currentInputSourceID: @escaping CurrentInputSourceIDProvider = OnboardingInputSourceSwitcher.currentInputSourceID,
        restoreInputSource: @escaping InputSourceRestorer = OnboardingInputSourceSwitcher.selectEnabledInputSource,
        waitForInputSourceActivation: @escaping InputSourceActivationWaiter = { target, current, shouldContinue in
            let deadline = Date().addingTimeInterval(PreferredInputSourceMonitor.activationTimeout)
            while shouldContinue(), current() != target, Date() < deadline {
                _ = RunLoop.main.run(
                    // Common modes are a set; run a concrete mode to wait and dispatch events.
                    mode: .default,
                    before: Date().addingTimeInterval(PreferredInputSourceMonitor.activationPollInterval)
                )
            }
            return shouldContinue() && current() == target
        },
        automaticTarget: @escaping AutomaticTargetProvider = { nil },
        prepareAutomaticInputSource: @escaping AutomaticInputSourcePreparer = OnboardingInputSourceSwitcher.prepareForVoiceSession(targetID:),
        installMonitor: @escaping MonitorInstaller = { handler in
            NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { event in
                guard PreferredInputSourceMonitor.shouldReportFunctionModifierEvent(event)
                else { return }
                handler(event.modifierFlags.contains(.function))
            }
        },
        removeMonitor: @escaping MonitorRemover = NSEvent.removeMonitor,
        logger: @escaping Logger = AppLogger.shared.write,
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.currentInputSourceID = currentInputSourceID
        self.restoreInputSource = restoreInputSource
        self.waitForInputSourceActivation = waitForInputSourceActivation
        self.automaticTarget = automaticTarget
        self.prepareAutomaticInputSource = prepareAutomaticInputSource
        self.installMonitor = installMonitor
        self.removeMonitor = removeMonitor
        self.logger = logger
        self.uptime = uptime
    }

    /// The global Fn monitor represents physical keys only. Software-emitted
    /// Fn edges must not create a physical owner in the managed session, or a
    /// missed matching release leaves input-source restore pending forever.
    static func shouldReportFunctionModifierEvent(_ event: NSEvent) -> Bool {
        event.cgEvent?.getIntegerValueField(.eventSourceUserData) !=
            KeyboardInjector.syntheticEventMarker
    }

    func start() {
        guard monitor == nil else { return }
        monitor = installMonitor { [weak self] pressed in
            self?.handleFunctionKeyPressed(pressed)
        }
    }

    func stop() {
        explicitVoiceSessionActivationPending = false
        restoreConfirmationGeneration &+= 1
        pendingRestoreConfirmation = nil
        finishManagedInputSourceSession(
            reason: "monitor_stop",
            owner: nil,
            restoreNow: true
        )
        if let monitor {
            removeMonitor(monitor)
            self.monitor = nil
        }
        functionKeyIsPressed = false
    }

    func handleFunctionKeyPressed(_ pressed: Bool) {
        guard pressed != functionKeyIsPressed else { return }
        functionKeyIsPressed = pressed
        if pressed {
            lastFunctionKeyDownAtForDiagnostics = ProcessInfo.processInfo.systemUptime
            lastFunctionKeyUpAtForDiagnostics = nil
        } else {
            lastFunctionKeyUpAtForDiagnostics = ProcessInfo.processInfo.systemUptime
        }
        if !pressed {
            if managedInputSourceSession != nil || automaticTarget() != nil {
                logger("VOICE INPUT function_key edge=up mode=automatic")
            }
            // Fn alone (without a SayAll voice session) never reaches an audio
            // drain callback, so restore immediately. Once a voice session has
            // started, keep waiting even if endVoiceSession() already removed
            // the explicit owner before the Fn key-up event arrives.
            guard let session = managedInputSourceSession else {
                onInputSourceIdle?()
                return
            }
            let voiceSessionStarted = session.voiceSessionStarted
            finishManagedInputSourceSession(
                reason: "function_key_up",
                owner: .functionKey,
                restoreNow: !voiceSessionStarted
            )
            return
        }
        if managedInputSourceSession != nil || automaticTarget() != nil {
            logger("VOICE INPUT function_key edge=down mode=automatic")
        }
        // A physical Fn edge can arrive before the voice stream starts, but Fn
        // alone is not a voice session. Only attach the physical owner when an
        // automatic input-source session already exists; explicit voice start
        // attaches it too when Fn is still held.
        guard managedInputSourceSession != nil else { return }
        beginVoiceSession(reason: "function_key_down", owner: .functionKey)
    }

    /// Starts the automatic input-source session for a software-emitted voice key.
    @discardableResult
    func beginVoiceSession() -> Bool {
        if let pending = pendingRestoreConfirmation {
            restoreConfirmationGeneration &+= 1
            pendingRestoreConfirmation = nil
            if let previousInputSourceID = pending.previousInputSourceID {
                // The previous session already asked the system to restore. Let
                // that transition land before capturing the new session's
                // previous source, otherwise the late restore would overwrite the
                // new session's target input source.
                let restored = waitForInputSourceActivation(
                    previousInputSourceID,
                    currentInputSourceID,
                    { true }
                )
                logger(
                    "VOICE INPUT source_restore mode=automatic " +
                        "result=\(restored ? "selected" : "unconfirmed") " +
                        "reason=resumed_by_voice_session"
                )
            }
        }
        lastExplicitSessionSwitchedInputSource = false
        lastPreparationOutcome = nil
        lastPreparationFailureReason = nil
        explicitVoiceSessionActivationPending = true
        defer { explicitVoiceSessionActivationPending = false }
        return beginVoiceSession(
            reason: "voice_session_start",
            owner: .explicitVoice,
            activationShouldContinue: { [weak self] in
                self?.explicitVoiceSessionActivationPending == true
            }
        )
    }

    /// Ends an automatic input-source session previously started for a voice key.
    func endVoiceSession() {
        explicitVoiceSessionActivationPending = false
        finishManagedInputSourceSession(
            reason: "voice_session_end",
            owner: .explicitVoice,
            restoreNow: false
        )
    }

    /// A session created while a physical Fn edge is still held must also carry
    /// the physical owner, so restore waits for Fn release even if the explicit
    /// voice session ends first.
    private func insertOwner(
        _ owner: ManagedInputSourceSession.Owner,
        into session: inout ManagedInputSourceSession
    ) {
        session.owners.insert(owner)
        if functionKeyIsPressed {
            session.owners.insert(.functionKey)
        }
    }

    @discardableResult
    private func beginVoiceSession(
        reason: String,
        owner: ManagedInputSourceSession.Owner,
        activationShouldContinue: () -> Bool = { true }
    ) -> Bool {
        guard let automatic = automaticTarget() else { return true }
        let targetInputSourceID = automatic.inputSourceID
        let startedAt = uptime()
        logger(
            "VOICE INPUT session edge=down reason=\(reason) mode=automatic " +
                "target_present=\(!targetInputSourceID.isEmpty)"
        )

        if var session = managedInputSourceSession {
            if session.targetInputSourceID != targetInputSourceID {
                guard session.restorePending, session.owners.isEmpty else {
                    lastPreparationFailureReason = "target_changed"
                    logger("VOICE INPUT session_rejected reason=target_changed")
                    return false
                }
                finishManagedInputSourceSession(
                    reason: "target_changed",
                    owner: nil,
                    restoreNow: true
                )
            } else {
                if session.activationPending {
                    let currentSourceID = currentInputSourceID()
                    guard currentSourceID == session.targetInputSourceID ||
                          currentSourceID == session.previousInputSourceID
                    else {
                        lastPreparationFailureReason = "source_changed"
                        logger("VOICE INPUT session_rejected reason=source_changed")
                        return false
                    }
                    insertOwner(owner, into: &session)
                    session.voiceSessionStarted = session.voiceSessionStarted || owner == .explicitVoice
                    session.restorePending = false
                    session.drainCompleted = false
                    managedInputSourceSession = session
                    return true
                }
                if session.restorePending, session.owners.isEmpty,
                   currentInputSourceID() != targetInputSourceID {
                    // The user chose another source while restore was pending.
                    // Drop the stale session and start fresh so the target is
                    // actually prepared instead of waiting for an unrequested switch.
                    managedInputSourceSession = nil
                    logger("VOICE INPUT auto_session_end reason=user_source_changed restore=skipped")
                } else if currentInputSourceID() == targetInputSourceID {
                    insertOwner(owner, into: &session)
                    session.voiceSessionStarted = session.voiceSessionStarted || owner == .explicitVoice
                    session.restorePending = false
                    session.drainCompleted = false
                    managedInputSourceSession = session
                    return true
                } else {
                    guard owner == .explicitVoice else {
                        lastPreparationFailureReason = "source_changed"
                        logger("VOICE INPUT session_rejected reason=source_changed")
                        return false
                    }
                    insertOwner(owner, into: &session)
                    session.activationPending = true
                    session.voiceSessionStarted = session.voiceSessionStarted || owner == .explicitVoice
                    session.restorePending = false
                    session.drainCompleted = false
                    managedInputSourceSession = session
                    return completeActivation(
                        targetInputSourceID: targetInputSourceID,
                        owner: owner,
                        activationShouldContinue: activationShouldContinue,
                        logMode: "automatic"
                    )
                }
            }
        }

        let previousInputSourceID = currentInputSourceID()
        if previousInputSourceID == targetInputSourceID {
            lastPreparationOutcome = .selected
            logger(
                "VOICE INPUT source_prepare mode=automatic result=selected managed=false"
            )
            return true
        }

        let outcome = prepareAutomaticInputSource(targetInputSourceID)
        lastPreparationOutcome = outcome
        let result = outcome.result
        let prepareElapsed = elapsedMilliseconds(since: startedAt)
        logger(
            "VOICE INPUT source_prepare phase=requested mode=automatic result=\(result.rawValue) " +
                "managed=\(result == .selected && previousInputSourceID != nil) " +
                "elapsed_ms=\(prepareElapsed) \(outcome.diagnosticFields)"
        )
        guard result == .selected else {
            lastPreparationFailureReason = result.rawValue
            return false
        }
        var owners: Set<ManagedInputSourceSession.Owner> = [owner]
        if functionKeyIsPressed {
            owners.insert(.functionKey)
        }
        managedInputSourceSession = ManagedInputSourceSession(
            previousInputSourceID: previousInputSourceID,
            targetInputSourceID: targetInputSourceID,
            owners: owners,
            activationPending: true,
            voiceSessionStarted: false,
            restoresPrevious: automatic.restoresPrevious,
            restorePending: false,
            drainCompleted: false
        )
        let activated = completeActivation(
            targetInputSourceID: targetInputSourceID,
            owner: owner,
            activationShouldContinue: activationShouldContinue,
            logMode: "automatic"
        )
        if activated, owner == .explicitVoice {
            lastExplicitSessionSwitchedInputSource = true
        }
        logger(
            "VOICE INPUT source_prepare phase=completed mode=automatic " +
                "result=\(activated ? "selected" : "failed") " +
                "current_matches_target=\(currentInputSourceID() == targetInputSourceID) " +
                "elapsed_ms=\(elapsedMilliseconds(since: startedAt))"
        )
        return activated
    }

    private func elapsedMilliseconds(since start: TimeInterval) -> Int {
        max(0, Int((uptime() - start) * 1_000))
    }

    /// Restores only after the voice audio tail has drained. Callers invoke this
    /// from each audio stop completion, not from the voice-key release edge.
    func finishAfterAudioDrain(reason: String) {
        guard var session = managedInputSourceSession else { return }
        session.drainCompleted = true
        managedInputSourceSession = session
        guard session.restorePending, session.owners.isEmpty else { return }
        finishManagedInputSourceSession(
            reason: reason,
            owner: nil,
            restoreNow: true
        )
    }

    private func completeActivation(
        targetInputSourceID: String,
        owner: ManagedInputSourceSession.Owner,
        activationShouldContinue: () -> Bool,
        logMode: String
    ) -> Bool {
        guard waitForInputSourceActivation(
            targetInputSourceID,
            currentInputSourceID,
            activationShouldContinue
        ) else {
            let activationResult = activationShouldContinue()
                ? "activation_timeout"
                : "activation_cancelled"
            lastPreparationFailureReason = activationResult
            logger(
                "VOICE INPUT source_prepare mode=\(logMode) result=\(activationResult)"
            )
            if var session = managedInputSourceSession {
                session.activationPending = false
                managedInputSourceSession = session
            }
            finishManagedInputSourceSession(
                reason: activationResult,
                owner: owner,
                restoreNow: true
            )
            return false
        }
        guard var session = managedInputSourceSession,
              session.owners.contains(owner),
              session.targetInputSourceID == targetInputSourceID
        else { return false }
        session.activationPending = false
        session.voiceSessionStarted = session.voiceSessionStarted || owner == .explicitVoice
        managedInputSourceSession = session
        return true
    }

    private func finishManagedInputSourceSession(
        reason: String,
        owner: ManagedInputSourceSession.Owner?,
        restoreNow: Bool = true
    ) {
        guard var session = managedInputSourceSession else { return }
        if let owner {
            session.owners.remove(owner)
        } else {
            session.owners.removeAll()
        }
        if session.owners.isEmpty == false {
            managedInputSourceSession = session
            return
        }
        if !restoreNow {
            session.restorePending = true
            if session.drainCompleted, session.owners.isEmpty {
                session.restorePending = false
            } else {
                managedInputSourceSession = session
                logger("VOICE INPUT auto_session_end reason=\(reason) restore=pending")
                return
            }
        }
        managedInputSourceSession = nil
        defer { onInputSourceIdle?() }

        guard session.restoresPrevious else {
            logger("VOICE INPUT auto_session_end reason=\(reason) restore=disabled")
            return
        }
        guard let previousInputSourceID = session.previousInputSourceID else { return }
        restoreIfStillAppropriate(
            previousInputSourceID: previousInputSourceID,
            targetInputSourceID: session.targetInputSourceID,
            reason: reason,
            logMode: "automatic"
        )
    }

    private func restoreIfStillAppropriate(
        previousInputSourceID: String,
        targetInputSourceID: String,
        reason: String,
        logMode: String
    ) {
        let currentSourceID = currentInputSourceID()
        guard currentSourceID == targetInputSourceID ||
              currentSourceID == previousInputSourceID
        else {
            logger(
                "VOICE INPUT source_restore skipped mode=\(logMode) reason=user_changed session_reason=\(reason)"
            )
            return
        }
        let outcome = restoreInputSource(previousInputSourceID)
        let result = outcome.result
        guard result == .selected else {
            logger(
                "VOICE INPUT source_restore mode=\(logMode) result=\(result.rawValue) " +
                    "reason=\(reason) \(outcome.diagnosticFields)"
            )
            return
        }
        restoreConfirmationGeneration &+= 1
        let generation = restoreConfirmationGeneration
        pendingRestoreConfirmation = PendingRestoreConfirmation(
            previousInputSourceID: previousInputSourceID,
            generation: generation
        )
        let confirmed = waitForInputSourceActivation(
            previousInputSourceID,
            currentInputSourceID,
            { [weak self] in self?.restoreConfirmationGeneration == generation }
        )
        let stillActive = pendingRestoreConfirmation?.generation == generation
        if stillActive {
            pendingRestoreConfirmation = nil
        }
        logger(
            "VOICE INPUT source_restore mode=\(logMode) " +
                "result=\(confirmed ? "selected" : (stillActive ? "unconfirmed" : "superseded")) " +
                "reason=\(reason)"
        )
    }

    deinit {
        stop()
    }
}
