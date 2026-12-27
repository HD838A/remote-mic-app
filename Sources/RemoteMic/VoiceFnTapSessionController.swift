import Foundation

struct VoiceFnTapScheduledTask {
    private let cancellation: () -> Void

    init(cancellation: @escaping () -> Void) {
        self.cancellation = cancellation
    }

    func cancel() {
        cancellation()
    }

    static func mainQueue(
        after delay: TimeInterval,
        operation: @escaping () -> Void
    ) -> VoiceFnTapScheduledTask {
        var workItem: DispatchWorkItem?
        let item = DispatchWorkItem {
            guard workItem?.isCancelled == false else { return }
            operation()
        }
        workItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return VoiceFnTapScheduledTask { item.cancel() }
    }
}

enum VoiceFnTapFailure: String, Equatable {
    case startTapFailed = "start_tap_failed"
    case stopTapFailed = "stop_tap_failed"
}

final class VoiceFnTapSessionController {
    enum Phase: Equatable {
        case idle
        case starting(UInt64)
        case active(UInt64)
        case draining(UInt64)
        case stopping(UInt64)
    }

    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> VoiceFnTapScheduledTask
    typealias FunctionKeySetter = (Bool) -> Bool
    /// `nil` means no custom shortcut is active; the controller falls back to
    /// the existing Fn tap. A non-nil value reports whether the custom tap was
    /// submitted.
    typealias CustomTrigger = () -> Bool?
    /// Starts or finishes a held custom trigger. The key stays down until the
    /// remote voice key is released.
    typealias CustomTriggerHold = (Bool) -> Bool
    /// Reports whether the submitted custom trigger contains Fn. Typeless
    /// translation and Ask modes start with an Fn chord but finish with Fn.
    typealias CustomTriggerStopMode = () -> Bool
    typealias AudioEnqueuer = ([Int16]) -> Void
    typealias AudioDrainer = (UInt64, @escaping () -> Void) -> Void
    typealias DestinationReadiness = (
        @escaping (VoiceInputDestinationWaitResult) -> Void
    ) -> VoiceInputDestinationWait

    private struct PendingVoice {
        var samples: [Int16] = []
        var ended = false
    }

    /// Pins one trigger family for the whole session. Switching from custom to
    /// Fn between start and stop would toggle the target with the wrong key.
    private enum SessionTrigger {
        case undecided
        case fn
        case custom
        case customHold
    }

    /// Upper bound on `.draining`. Must stay above any caller's pending audio duration so a
    /// healthy session always leaves `.draining` through `drainAudio`; callers that can hold
    /// multi-second pre-roll pass a larger bound and rely on it only when no drain answer arrives.
    private let drainTimeout: TimeInterval
    private let startDelay: TimeInterval
    private let tapDuration: TimeInterval
    private let maximumPreRollSampleCount: Int
    private let schedule: Scheduler
    private let destinationReadiness: DestinationReadiness
    private let onDestinationWaitCancelled: (() -> Void)?
    private let setFunctionKeyPressed: FunctionKeySetter
    private let performCustomTrigger: CustomTrigger?
    private let performCustomTriggerHold: CustomTriggerHold?
    private let customTriggerUsesHold: (() -> Bool)?
    private let customTriggerStopsWithFunctionKey: CustomTriggerStopMode?
    private let enqueueAudio: AudioEnqueuer
    private let drainAudio: AudioDrainer
    private let onFailure: (VoiceFnTapFailure) -> Void
    /// Called when the session returns to idle and `requiresCleanupBeforeMapping`
    /// may have changed, so observers can refresh disabled controls.
    private let onSessionIdle: (() -> Void)?
    private let logger: (String) -> Void
    private let uptime: () -> TimeInterval

    private(set) var phase: Phase = .idle
    private(set) var isEnabled = false
    private(set) var isSuspended = false
    private var generation: UInt64 = 0
    private var preRoll: [Int16] = []
    private var remoteEnded = false
    private var pendingVoice: PendingVoice?
    private var scheduledTasks: [VoiceFnTapScheduledTask] = []
    private var functionKeyIsPressed = false
    private var sessionTrigger: SessionTrigger = .undecided
    private var customStopUsesFunctionKey = false
    private var customTriggerIsSettling = false
    private var idleCompletions: [() -> Void] = []
    private var suppressAudioUntilRemoteStop = false
    private var drainOperationID: UInt64?
    private var drainStartedAtUptime: TimeInterval?

    var requiresCleanupBeforeMapping: Bool {
        phase != .idle || functionKeyIsPressed || suppressAudioUntilRemoteStop
    }

    init(
        startDelay: TimeInterval = 0.15,
        tapDuration: TimeInterval = 0.12,
        maximumPreRollSampleCount: Int = 80_000,
        schedule: @escaping Scheduler = VoiceFnTapScheduledTask.mainQueue,
        destinationReadiness: @escaping DestinationReadiness = { _ in .immediate },
        drainTimeout: TimeInterval = 2,
        onDestinationWaitCancelled: (() -> Void)? = nil,
        setFunctionKeyPressed: @escaping FunctionKeySetter,
        performCustomTrigger: CustomTrigger? = nil,
        performCustomTriggerHold: CustomTriggerHold? = nil,
        customTriggerUsesHold: (() -> Bool)? = nil,
        customTriggerStopsWithFunctionKey: CustomTriggerStopMode? = nil,
        enqueueAudio: @escaping AudioEnqueuer,
        drainAudio: @escaping AudioDrainer,
        onFailure: @escaping (VoiceFnTapFailure) -> Void,
        onSessionIdle: (() -> Void)? = nil,
        logger: @escaping (String) -> Void = { _ in },
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.startDelay = startDelay
        self.tapDuration = tapDuration
        self.maximumPreRollSampleCount = maximumPreRollSampleCount
        self.schedule = schedule
        self.destinationReadiness = destinationReadiness
        self.drainTimeout = drainTimeout
        self.onDestinationWaitCancelled = onDestinationWaitCancelled
        self.setFunctionKeyPressed = setFunctionKeyPressed
        self.performCustomTrigger = performCustomTrigger
        self.performCustomTriggerHold = performCustomTriggerHold
        self.customTriggerUsesHold = customTriggerUsesHold
        self.customTriggerStopsWithFunctionKey = customTriggerStopsWithFunctionKey
        self.enqueueAudio = enqueueAudio
        self.drainAudio = drainAudio
        self.onFailure = onFailure
        self.onSessionIdle = onSessionIdle
        self.logger = logger
        self.uptime = uptime
    }

    func setEnabled(_ enabled: Bool, completion: (() -> Void)? = nil) {
        isEnabled = enabled
        if enabled {
            completion?()
            return
        }
        let hasSession = phase != .idle
        terminateCurrentSession(
            remoteHasEnded: remoteEnded,
            suppressUntilRemoteStop: hasSession && !remoteEnded,
            completion: completion
        )
    }

    func suspend(completion: (() -> Void)? = nil) {
        isSuspended = true
        terminateCurrentSession(
            remoteHasEnded: true,
            suppressUntilRemoteStop: false,
            completion: completion
        )
    }

    func resume() {
        isSuspended = false
    }

    @discardableResult
    func startVoice() -> Bool {
        guard isEnabled, !isSuspended else { return false }
        switch phase {
        case .idle:
            beginSession()
        case .draining, .stopping:
            if pendingVoice == nil {
                pendingVoice = PendingVoice()
            }
        case .starting, .active:
            break
        }
        return true
    }

    @discardableResult
    func receive(_ samples: [Int16]) -> Bool {
        guard !samples.isEmpty else {
            return phase != .idle || pendingVoice != nil || suppressAudioUntilRemoteStop
        }
        if pendingVoice != nil {
            appendPreRoll(samples, toPendingVoice: true)
            return true
        }
        switch phase {
        case .starting:
            appendPreRoll(samples, toPendingVoice: false)
            return true
        case .active:
            enqueueAudio(samples)
            return true
        case .draining, .stopping:
            return true
        case .idle:
            return suppressAudioUntilRemoteStop
        }
    }

    @discardableResult
    func stopVoice(completion: (() -> Void)? = nil) -> Bool {
        if let completion { idleCompletions.append(completion) }
        suppressAudioUntilRemoteStop = false
        if pendingVoice != nil {
            pendingVoice?.ended = true
            return true
        }
        switch phase {
        case .starting:
            remoteEnded = true
            return true
        case let .active(sessionGeneration):
            remoteEnded = true
            beginDrain(generation: sessionGeneration)
            return true
        case .draining, .stopping:
            remoteEnded = true
            return true
        case .idle:
            runIdleCompletions()
            return false
        }
    }

    func shutdown() {
        isEnabled = false
        isSuspended = true
        pendingVoice = nil
        generation &+= 1
        cancelScheduledTasks()
        let completedInFlightTap = releaseFunctionKeyIfNeeded()
        let needsStopTap: Bool
        switch phase {
        case .active, .draining:
            needsStopTap = true
        case .stopping:
            // Releasing the in-flight key-down above completes the stop tap.
            // Posting another tap here would toggle the target back on.
            needsStopTap = false
        case .starting:
            needsStopTap = completedInFlightTap || customTriggerIsSettling
        case .idle:
            needsStopTap = false
        }
        if needsStopTap, !postImmediateTriggerTap() {
            onFailure(.stopTapFailed)
        }
        logDrainTerminalIfNeeded(result: "cancelled", reason: "shutdown")
        resetSessionState()
        runIdleCompletions()
    }

    private func beginSession(preloaded: PendingVoice? = nil) {
        generation &+= 1
        let sessionGeneration = generation
        phase = .starting(sessionGeneration)
        preRoll = preloaded?.samples ?? []
        remoteEnded = preloaded?.ended ?? false
        switch destinationReadiness({ [weak self] result in
            self?.destinationReadinessCompleted(result, generation: sessionGeneration)
        }) {
        case .immediate:
            scheduleStartTap(generation: sessionGeneration, after: startDelay)
        case .cancelled:
            cancelSessionAwaitingDestination(generation: sessionGeneration)
        case let .waiting(task):
            scheduledTasks.append(task)
        }
    }

    private func destinationReadinessCompleted(
        _ result: VoiceInputDestinationWaitResult,
        generation sessionGeneration: UInt64
    ) {
        guard phase == .starting(sessionGeneration), generation == sessionGeneration else { return }
        switch result {
        case .ready:
            beginStartTap(generation: sessionGeneration)
        case .cancelled:
            cancelSessionAwaitingDestination(generation: sessionGeneration)
        }
    }

    private func scheduleStartTap(generation sessionGeneration: UInt64, after delay: TimeInterval) {
        let task = schedule(delay) { [weak self] in
            self?.beginStartTap(generation: sessionGeneration)
        }
        scheduledTasks.append(task)
    }

    private func cancelSessionAwaitingDestination(generation sessionGeneration: UInt64) {
        guard phase == .starting(sessionGeneration), generation == sessionGeneration else { return }
        let shouldSuppressAudioUntilRemoteStop = !remoteEnded
        generation &+= 1
        resetSessionState()
        suppressAudioUntilRemoteStop = shouldSuppressAudioUntilRemoteStop
        runIdleCompletions()
        onDestinationWaitCancelled?()
    }

    private func beginStartTap(generation sessionGeneration: UInt64) {
        guard phase == .starting(sessionGeneration), generation == sessionGeneration else { return }
        performFunctionKeyTap(generation: sessionGeneration) { [weak self] success in
            guard let self,
                  self.phase == .starting(sessionGeneration),
                  self.generation == sessionGeneration
            else { return }
            guard success else {
                self.fail(.startTapFailed)
                return
            }
            self.phase = .active(sessionGeneration)
            if !self.preRoll.isEmpty {
                self.enqueueAudio(self.preRoll)
                self.preRoll.removeAll(keepingCapacity: false)
            }
            if self.remoteEnded {
                self.beginDrain(generation: sessionGeneration)
            }
        }
    }

    private func beginDrain(generation sessionGeneration: UInt64) {
        guard generation == sessionGeneration else { return }
        switch phase {
        case .active(sessionGeneration):
            phase = .draining(sessionGeneration)
        case .draining(sessionGeneration), .stopping(sessionGeneration):
            return
        default:
            return
        }
        drainOperationID = sessionGeneration
        drainStartedAtUptime = uptime()
        logger(
            "VOICE FN TAP drain operation_id=\(sessionGeneration) " +
                "phase=requested result=pending timeout_ms=\(Int(drainTimeout * 1_000))"
        )
        // Safety net for a drain answer that never arrives at all: the audio side's own
        // fallback holds its output weakly, so a released output reports nothing and this
        // session would sit in `.draining` refusing every later voice press. Armed before
        // `drainAudio` so a synchronous answer cancels it through `resetSessionState`, and
        // funnelled through the generation-guarded `beginStopTap` so a late fire cannot
        // touch a healthy later session.
        scheduledTasks.append(schedule(drainTimeout) { [weak self] in
            self?.resolveDrain(generation: sessionGeneration, result: "timed_out")
        })
        drainAudio(sessionGeneration) { [weak self] in
            self?.resolveDrain(generation: sessionGeneration, result: "answered")
        }
    }

    private func resolveDrain(generation sessionGeneration: UInt64, result: String) {
        guard phase == .draining(sessionGeneration), generation == sessionGeneration else {
            logger(
                "VOICE FN TAP drain operation_id=\(sessionGeneration) " +
                    "phase=ignored result=stale trigger=\(result)"
            )
            return
        }
        logger(
            "VOICE FN TAP drain operation_id=\(sessionGeneration) " +
                "phase=resolved result=\(result) elapsed_ms=\(drainElapsedMilliseconds())"
        )
        beginStopTap(generation: sessionGeneration)
    }

    private func beginStopTap(generation sessionGeneration: UInt64) {
        guard phase == .draining(sessionGeneration), generation == sessionGeneration else { return }
        phase = .stopping(sessionGeneration)
        performFunctionKeyTap(generation: sessionGeneration) { [weak self] success in
            guard let self,
                  self.phase == .stopping(sessionGeneration),
                  self.generation == sessionGeneration
            else { return }
            guard success else {
                self.fail(.stopTapFailed)
                return
            }
            self.logDrainTerminalIfNeeded(result: "session_closed", reason: "stop_tap_completed")
            self.finishSession()
        }
    }

    private func performFunctionKeyTap(
        generation sessionGeneration: UInt64,
        completion: @escaping (Bool) -> Void
    ) {
        guard generation == sessionGeneration else { return }
        if sessionTrigger == .customHold {
            guard let performCustomTriggerHold,
                  performCustomTriggerHold(false)
            else {
                logger(
                    "VOICE CUSTOM TRIGGER operation_id=\(sessionGeneration) " +
                        "phase=completed result=failed reason=release_failed target_response=unknown"
                )
                completion(false)
                return
            }
            sessionTrigger = .undecided
            completion(true)
            return
        }
        if sessionTrigger == .undecided,
           customTriggerUsesHold?() == true,
           let performCustomTriggerHold {
            guard performCustomTriggerHold(true) else {
                logger(
                    "VOICE CUSTOM TRIGGER operation_id=\(sessionGeneration) " +
                        "phase=completed result=failed reason=press_failed target_response=unknown"
                )
                completion(false)
                return
            }
            sessionTrigger = .customHold
            completeCustomTriggerSubmission(generation: sessionGeneration, completion: completion)
            return
        }
        if sessionTrigger == .custom {
            guard !customStopUsesFunctionKey else {
                performFunctionKeyPair(
                    generation: sessionGeneration,
                    marksSessionAsFn: false,
                    completion: completion
                )
                return
            }
            guard let performCustomTrigger, let submitted = performCustomTrigger() else {
                logger(
                    "VOICE FN TAP trigger=custom operation_id=\(sessionGeneration) " +
                        "phase=completed result=failed reason=trigger_unavailable " +
                        "target_response=unknown"
                )
                completion(false)
                return
            }
            guard submitted else {
                logger(
                    "VOICE FN TAP trigger=custom operation_id=\(sessionGeneration) " +
                        "phase=completed result=failed reason=submit_failed " +
                        "target_response=unknown"
                )
                completion(false)
                return
            }
            completeCustomTriggerSubmission(generation: sessionGeneration, completion: completion)
            return
        }
        if sessionTrigger == .undecided, let performCustomTrigger {
            let stopsWithFunctionKey = customTriggerStopsWithFunctionKey?() ?? false
            if let submitted = performCustomTrigger() {
                guard submitted else {
                    logger(
                        "VOICE FN TAP trigger=custom operation_id=\(sessionGeneration) " +
                            "phase=completed result=failed reason=submit_failed " +
                            "target_response=unknown"
                    )
                    completion(false)
                    return
                }
                sessionTrigger = .custom
                customStopUsesFunctionKey = stopsWithFunctionKey
                completeCustomTriggerSubmission(generation: sessionGeneration, completion: completion)
                return
            }
        }
        performFunctionKeyPair(
            generation: sessionGeneration,
            marksSessionAsFn: true,
            completion: completion
        )
    }

    private func performFunctionKeyPair(
        generation sessionGeneration: UInt64,
        marksSessionAsFn: Bool,
        completion: @escaping (Bool) -> Void
    ) {
        guard generation == sessionGeneration else { return }
        guard setFunctionKeyPressed(true) else {
            completion(false)
            return
        }
        if marksSessionAsFn {
            sessionTrigger = .fn
        }
        functionKeyIsPressed = true
        let task = schedule(tapDuration) { [weak self] in
            guard let self, self.generation == sessionGeneration else { return }
            let success = self.setFunctionKeyPressed(false)
            self.functionKeyIsPressed = !success
            completion(success)
        }
        scheduledTasks.append(task)
    }

    private func completeCustomTriggerSubmission(
        generation sessionGeneration: UInt64,
        completion: @escaping (Bool) -> Void
    ) {
        customTriggerIsSettling = true
        logger(
            "VOICE FN TAP trigger=custom operation_id=\(sessionGeneration) " +
                "phase=completed result=submitted target_response=unknown"
        )
        // The custom shortcut is one complete down/up transaction. Keep the
        // same settle delay as the Fn tap so the target app can open before
        // the first buffered audio is released.
        let task = schedule(tapDuration) { [weak self] in
            guard let self, self.generation == sessionGeneration else { return }
            self.customTriggerIsSettling = false
            completion(true)
        }
        scheduledTasks.append(task)
    }

    private func terminateCurrentSession(
        remoteHasEnded: Bool,
        suppressUntilRemoteStop: Bool,
        completion: (() -> Void)?
    ) {
        if let completion {
            idleCompletions.append(completion)
        }
        pendingVoice = nil
        suppressAudioUntilRemoteStop = suppressUntilRemoteStop
        switch phase {
        case .idle:
            runIdleCompletions()
        case .starting:
            generation &+= 1
            cancelScheduledTasks()
            let completedStartTap = releaseFunctionKeyIfNeeded()
            let needsClosingTap = completedStartTap || customTriggerIsSettling
            let closeFailed = needsClosingTap && !postImmediateTriggerTap()
            // Revoking permission can fail the closing tap. The failure handler
            // disables this session again, so clear the pending trigger first.
            resetSessionState()
            if closeFailed { onFailure(.stopTapFailed) }
            runIdleCompletions()
        case let .active(sessionGeneration):
            remoteEnded = remoteHasEnded
            beginDrain(generation: sessionGeneration)
        case .draining, .stopping:
            remoteEnded = remoteHasEnded
        }
    }

    private func finishSession() {
        resetSessionState()
        runIdleCompletions()
        guard isEnabled, !isSuspended, let pendingVoice else {
            self.pendingVoice = nil
            return
        }
        self.pendingVoice = nil
        beginSession(preloaded: pendingVoice)
    }

    private func fail(_ failure: VoiceFnTapFailure) {
        isEnabled = false
        pendingVoice = nil
        generation &+= 1
        cancelScheduledTasks()
        releaseFunctionKeyIfNeeded()
        logDrainTerminalIfNeeded(result: "failed", reason: failure.rawValue)
        resetSessionState()
        onFailure(failure)
        runIdleCompletions()
    }

    private func resetSessionState() {
        if sessionTrigger == .customHold {
            _ = performCustomTriggerHold?(false)
        }
        phase = .idle
        preRoll.removeAll(keepingCapacity: false)
        remoteEnded = false
        drainOperationID = nil
        drainStartedAtUptime = nil
        sessionTrigger = .undecided
        customStopUsesFunctionKey = false
        customTriggerIsSettling = false
        cancelScheduledTasks()
        releaseFunctionKeyIfNeeded()
    }

    private func cancelScheduledTasks() {
        scheduledTasks.forEach { $0.cancel() }
        scheduledTasks.removeAll()
    }

    @discardableResult
    private func releaseFunctionKeyIfNeeded() -> Bool {
        guard functionKeyIsPressed else { return false }
        let success = setFunctionKeyPressed(false)
        functionKeyIsPressed = !success
        return success
    }

    private func postImmediateFunctionKeyTap() -> Bool {
        let down = setFunctionKeyPressed(true)
        let up = setFunctionKeyPressed(false)
        return down && up
    }

    /// Closes a target that this session opened. A non-Fn custom trigger is a
    /// complete shortcut transaction and is re-sent; an Fn-containing custom
    /// trigger finishes with the main Fn shortcut. Never mix the two inside one
    /// session.
    private func postImmediateTriggerTap() -> Bool {
        switch sessionTrigger {
        case .customHold:
            let released = performCustomTriggerHold?(false) ?? true
            if released { sessionTrigger = .undecided }
            return released
        case .custom:
            return customStopUsesFunctionKey
                ? postImmediateFunctionKeyTap()
                : performCustomTrigger?() == true
        case .fn:
            return postImmediateFunctionKeyTap()
        case .undecided:
            return true
        }
    }

    private func logDrainTerminalIfNeeded(result: String, reason: String) {
        guard let drainOperationID, drainStartedAtUptime != nil else { return }
        logger(
            "VOICE FN TAP drain operation_id=\(drainOperationID) " +
                "phase=completed result=\(result) reason=\(reason) " +
                "elapsed_ms=\(drainElapsedMilliseconds())"
        )
    }

    private func drainElapsedMilliseconds() -> Int {
        guard let drainStartedAtUptime else { return 0 }
        return max(0, Int((uptime() - drainStartedAtUptime) * 1_000))
    }

    private func appendPreRoll(_ samples: [Int16], toPendingVoice: Bool) {
        if toPendingVoice {
            pendingVoice?.samples.append(contentsOf: samples)
            if let count = pendingVoice?.samples.count, count > maximumPreRollSampleCount {
                pendingVoice?.samples.removeFirst(count - maximumPreRollSampleCount)
            }
            return
        }
        preRoll.append(contentsOf: samples)
        if preRoll.count > maximumPreRollSampleCount {
            preRoll.removeFirst(preRoll.count - maximumPreRollSampleCount)
        }
    }

    private func runIdleCompletions() {
        guard phase == .idle, !suppressAudioUntilRemoteStop else { return }
        onSessionIdle?()
        let completions = idleCompletions
        idleCompletions.removeAll()
        completions.forEach { $0() }
    }
}
