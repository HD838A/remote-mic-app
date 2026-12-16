import AppKit

final class PreferredInputSourceMonitor {
    typealias VoiceToolProvider = () -> OnboardingVoiceTool
    typealias InputSourcePreparer = (OnboardingVoiceTool) -> OnboardingInputSourceSwitchResult
    typealias CurrentInputSourceIDProvider = () -> String?
    typealias InputSourceRestorer = (String) -> OnboardingInputSourceSwitchResult
    typealias InputSourceActivationWaiter = (
        String,
        CurrentInputSourceIDProvider,
        () -> Bool
    ) -> Bool
    typealias AutomaticTargetProvider = () -> AutomaticInputSourceTarget?
    typealias AutomaticInputSourcePreparer = (String) -> OnboardingInputSourceSwitchResult
    typealias MonitorInstaller = (@escaping (Bool) -> Void) -> Any?
    typealias MonitorRemover = (Any) -> Void
    typealias Logger = (String) -> Void

    private let voiceTool: VoiceToolProvider
    private let prepareInputSource: InputSourcePreparer
    private let currentInputSourceID: CurrentInputSourceIDProvider
    private let restoreInputSource: InputSourceRestorer
    private let waitForInputSourceActivation: InputSourceActivationWaiter
    private let automaticTarget: AutomaticTargetProvider
    private let prepareAutomaticInputSource: AutomaticInputSourcePreparer
    private let installMonitor: MonitorInstaller
    private let removeMonitor: MonitorRemover
    private let logger: Logger

    private var monitor: Any?
    private var functionKeyIsPressed = false
    private(set) var lastFunctionKeyDownAtForDiagnostics: TimeInterval?
    private(set) var lastFunctionKeyUpAtForDiagnostics: TimeInterval?
    private var explicitVoiceSessionActivationPending = false
    private var managedInputSourceSession: ManagedInputSourceSession?
    private static let activationTimeout: TimeInterval = 0.5
    private static let activationPollInterval: TimeInterval = 0.02

    var functionKeyIsPressedForDiagnostics: Bool {
        functionKeyIsPressed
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
        var isAutomatic: Bool
        var restoresPrevious: Bool
        var restorePending: Bool
        var drainCompleted: Bool
    }

    init(
        voiceTool: @escaping VoiceToolProvider,
        prepareInputSource: @escaping InputSourcePreparer = OnboardingInputSourceSwitcher.prepareForVoiceSession,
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
                handler(event.modifierFlags.contains(.function))
            }
        },
        removeMonitor: @escaping MonitorRemover = NSEvent.removeMonitor,
        logger: @escaping Logger = AppLogger.shared.write
    ) {
        self.voiceTool = voiceTool
        self.prepareInputSource = prepareInputSource
        self.currentInputSourceID = currentInputSourceID
        self.restoreInputSource = restoreInputSource
        self.waitForInputSourceActivation = waitForInputSourceActivation
        self.automaticTarget = automaticTarget
        self.prepareAutomaticInputSource = prepareAutomaticInputSource
        self.installMonitor = installMonitor
        self.removeMonitor = removeMonitor
        self.logger = logger
    }

    func start() {
        guard monitor == nil else { return }
        monitor = installMonitor { [weak self] pressed in
            self?.handleFunctionKeyPressed(pressed)
        }
    }

    func stop(preservingExplicitVoiceSession: Bool = false) {
        if !preservingExplicitVoiceSession {
            explicitVoiceSessionActivationPending = false
        }
        finishManagedInputSourceSession(
            reason: "monitor_stop",
            owner: preservingExplicitVoiceSession ? .functionKey : nil,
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
            let selectedVoiceTool = voiceTool()
            if selectedVoiceTool.preferredInputSourceID != nil || managedInputSourceSession != nil {
                logger(
                    "VOICE INPUT function_key edge=up tool=\(selectedVoiceTool.rawValue)"
                )
            }
            finishManagedInputSourceSession(
                reason: "function_key_up",
                owner: .functionKey,
                restoreNow: false
            )
            return
        }

        let selectedVoiceTool = voiceTool()
        if selectedVoiceTool.preferredInputSourceID != nil || managedInputSourceSession != nil {
            logger(
                "VOICE INPUT function_key edge=down tool=\(selectedVoiceTool.rawValue)"
            )
        }
        beginVoiceSession(reason: "function_key_down", owner: .functionKey)
    }

    /// Starts the input-source session for a software-emitted voice key.
    /// Command keys do not produce the Fn `flagsChanged` event that the legacy
    /// monitor observes, so their lifecycle is driven explicitly by the voice
    /// session instead of by every ordinary Command press on the Mac keyboard.
    @discardableResult
    func beginVoiceSession() -> Bool {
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

    /// Ends an input-source session previously started for a voice key.
    func endVoiceSession() {
        explicitVoiceSessionActivationPending = false
        finishManagedInputSourceSession(
            reason: "voice_session_end",
            owner: .explicitVoice,
            restoreNow: false
        )
    }

    @discardableResult
    private func beginVoiceSession(
        reason: String,
        owner: ManagedInputSourceSession.Owner,
        activationShouldContinue: () -> Bool = { true }
    ) -> Bool {
        let selectedVoiceTool = voiceTool()
        let automatic = automaticTarget()
        let targetInputSourceID = automatic?.inputSourceID
            ?? selectedVoiceTool.preferredInputSourceID
        let isAutomatic = automatic != nil
        let logMode = isAutomatic ? "automatic" : selectedVoiceTool.rawValue
        if targetInputSourceID != nil || managedInputSourceSession != nil {
            logger(
                "VOICE INPUT session edge=down reason=\(reason) mode=\(logMode)"
            )
        }
        guard let targetInputSourceID else { return true }

        if var session = managedInputSourceSession {
            if session.targetInputSourceID != targetInputSourceID {
                guard session.isAutomatic, session.restorePending, session.owners.isEmpty else {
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
                        logger("VOICE INPUT session_rejected reason=source_changed")
                        return false
                    }
                    session.owners.insert(owner)
                    session.restorePending = false
                    session.drainCompleted = false
                    managedInputSourceSession = session
                    return true
                }
                if currentInputSourceID() == targetInputSourceID {
                    session.owners.insert(owner)
                    session.restorePending = false
                    session.drainCompleted = false
                    managedInputSourceSession = session
                    return true
                }
                guard owner == .explicitVoice || session.isAutomatic else {
                    logger("VOICE INPUT session_rejected reason=source_changed")
                    return false
                }
                session.owners.insert(owner)
                session.activationPending = true
                session.restorePending = false
                session.drainCompleted = false
                managedInputSourceSession = session
                return completeActivation(
                    targetInputSourceID: targetInputSourceID,
                    owner: owner,
                    activationShouldContinue: activationShouldContinue,
                    logMode: logMode
                )
            }
        }

        let previousInputSourceID = currentInputSourceID()
        if previousInputSourceID == targetInputSourceID {
            logger(
                "VOICE INPUT source_prepare mode=\(logMode) result=selected managed=false"
            )
            return true
        }

        let result = isAutomatic
            ? prepareAutomaticInputSource(targetInputSourceID)
            : prepareInputSource(selectedVoiceTool)
        logger(
            "VOICE INPUT source_prepare mode=\(logMode) result=\(result.rawValue) " +
                "managed=\(result == .selected && previousInputSourceID != nil)"
        )
        guard result == .selected else { return false }
        managedInputSourceSession = ManagedInputSourceSession(
            previousInputSourceID: previousInputSourceID,
            targetInputSourceID: targetInputSourceID,
            owners: [owner],
            activationPending: owner == .explicitVoice || isAutomatic,
            isAutomatic: isAutomatic,
            restoresPrevious: automatic?.restoresPrevious ?? false,
            restorePending: false,
            drainCompleted: false
        )
        if owner == .explicitVoice || isAutomatic {
            return completeActivation(
                targetInputSourceID: targetInputSourceID,
                owner: owner,
                activationShouldContinue: activationShouldContinue,
                logMode: logMode
            )
        }
        return true
    }

    /// Restores only after the voice audio tail has drained. Callers invoke this
    /// from each audio stop completion, not from the voice-key release edge.
    func finishAfterAudioDrain(reason: String) {
        guard var session = managedInputSourceSession, session.isAutomatic else { return }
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
        if session.isAutomatic, !restoreNow {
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

        guard session.isAutomatic else {
            guard let previousInputSourceID = session.previousInputSourceID else { return }
            restoreIfStillAppropriate(
                previousInputSourceID: previousInputSourceID,
                targetInputSourceID: session.targetInputSourceID,
                reason: reason,
                logMode: "manual"
            )
            return
        }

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
        let result = restoreInputSource(previousInputSourceID)
        logger(
            "VOICE INPUT source_restore mode=\(logMode) result=\(result.rawValue) reason=\(reason)"
        )
    }

    deinit {
        stop()
    }
}
