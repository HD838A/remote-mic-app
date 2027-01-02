import Foundation

/// 移动语音来源（iPhone、Apple Watch、微信小程序、Android App）的语音键会话适配。
///
/// Fn 点按模式下复用 `VoiceFnTapSessionController`：等待输入目标准备、缓存开头音频、
/// 用 Fn 或 Typeless 预设启动，尾音排空后点按 Fn 结束。关闭 Fn 点按时保持原有
/// 按住当前语音键的长按路径；Mac 麦克风只提供音频，不发送任何语音键事件。
final class MobileVoiceInputSession {
    private enum Mode: Equatable {
        case functionKeyTap
        case heldVoiceKey
    }

    typealias Scheduler = VoiceFnTapSessionController.Scheduler
    typealias DestinationReadiness = VoiceFnTapSessionController.DestinationReadiness
    typealias KeyStateSetter = (Bool) -> Bool
    typealias AudioEnqueuer = ([Int16]) -> Bool
    typealias AudioDrainer = (
        UInt64,
        @escaping (VirtualAudioDrainOutcome) -> Void
    ) -> Void
    typealias StopCompletion = (VirtualAudioDrainOutcome, Bool) -> Void

    private let prepareTapInputSource: () -> Bool
    private let schedule: Scheduler
    private let destinationReadiness: DestinationReadiness
    private let drainTimeout: TimeInterval
    private let onDestinationWaitCancelled: () -> Void
    private let setFunctionKeyPressed: KeyStateSetter
    private let sendPreset: (CustomKeyboardShortcut) -> Bool
    private let setHeldVoiceKeyPressed: KeyStateSetter
    private let enqueueAudio: AudioEnqueuer
    private let drainAudio: AudioDrainer
    private let onTapFailure: (VoiceFnTapFailure) -> Void
    private let logger: (String) -> Void

    private var activeMode: Mode?
    private var activeSource: MobileVoiceSource?
    private var openingPreset: CustomKeyboardShortcut?
    private var tapStopCompletion: StopCompletion?
    private var tapDrainOutcome: VirtualAudioDrainOutcome?
    private var tapDrainRequested = false
    private var activeGeneration: UInt64 = 0
    private var isShuttingDown = false

    private lazy var tapSession = VoiceFnTapSessionController(
        schedule: schedule,
        destinationReadiness: destinationReadiness,
        drainTimeout: drainTimeout,
        onDestinationWaitCancelled: { [weak self] in
            self?.handleDestinationWaitCancelled()
        },
        setFunctionKeyPressed: { [weak self] pressed in
            guard let self else { return false }
            return self.postTapEdge(pressed)
        },
        performCustomTrigger: { [weak self] in
            guard let self, let preset = self.openingPreset else { return nil }
            let submitted = self.sendPreset(preset)
            let mode = preset == .typelessTranslateStart ? "translate" : "ask"
            self.logger(
                "MOBILE VOICE FN TAP preset=\(mode) result=\(submitted ? "submitted" : "failed")"
            )
            return submitted
        },
        customTriggerStopsWithFunctionKey: { true },
        enqueueAudio: { [weak self] samples in
            _ = self?.enqueueAudio(samples)
        },
        drainAudio: { [weak self] operationID, completion in
            guard let self else {
                completion()
                return
            }
            self.tapDrainRequested = true
            self.drainAudio(operationID) { [weak self] outcome in
                guard let self else {
                    completion()
                    return
                }
                if self.isCurrentTapDrain(operationID) {
                    self.tapDrainOutcome = outcome
                }
                completion()
            }
        },
        onFailure: { [weak self] failure in
            self?.handleTapFailure(failure)
        },
        logger: { [weak self] message in
            self?.logger("MOBILE \(message)")
        }
    )

    init(
        prepareTapInputSource: @escaping () -> Bool = { true },
        schedule: @escaping Scheduler = VoiceFnTapScheduledTask.mainQueue,
        destinationReadiness: @escaping DestinationReadiness = { _ in .immediate },
        // 5 s maximum pre-roll at 16 kHz plus drain and closing-tap margin.
        drainTimeout: TimeInterval = 8,
        onDestinationWaitCancelled: @escaping () -> Void = {},
        setFunctionKeyPressed: @escaping KeyStateSetter,
        sendPreset: @escaping (CustomKeyboardShortcut) -> Bool,
        setHeldVoiceKeyPressed: @escaping KeyStateSetter,
        enqueueAudio: @escaping AudioEnqueuer,
        drainAudio: @escaping AudioDrainer,
        onTapFailure: @escaping (VoiceFnTapFailure) -> Void,
        logger: @escaping (String) -> Void = { _ in }
    ) {
        self.prepareTapInputSource = prepareTapInputSource
        self.schedule = schedule
        self.destinationReadiness = destinationReadiness
        self.drainTimeout = drainTimeout
        self.onDestinationWaitCancelled = onDestinationWaitCancelled
        self.setFunctionKeyPressed = setFunctionKeyPressed
        self.sendPreset = sendPreset
        self.setHeldVoiceKeyPressed = setHeldVoiceKeyPressed
        self.enqueueAudio = enqueueAudio
        self.drainAudio = drainAudio
        self.onTapFailure = onTapFailure
        self.logger = logger
    }

    var usesFnTapForActiveSession: Bool {
        activeMode == .functionKeyTap
    }

    @discardableResult
    func start(
        source: MobileVoiceSource,
        useFnTap: Bool,
        typelessMode: VoiceInputMode? = nil
    ) -> Bool {
        guard activeMode == nil else { return false }
        activeGeneration &+= 1
        if source == .macMicrophone {
            activeSource = source
            activeMode = .heldVoiceKey
            return true
        }
        if useFnTap {
            // Pin the opening chord before waiting for the destination. Only
            // the two built-in Typeless presets override the opening Fn tap.
            openingPreset = typelessMode.flatMap {
                VoiceInputTool.typeless.triggerPlan(mode: $0, customShortcut: nil).startShortcut
            }
            tapDrainOutcome = nil
            tapDrainRequested = false
            isShuttingDown = false
            activeSource = source
            activeMode = .functionKeyTap
            tapSession.setEnabled(true)
            tapSession.resume()
            guard tapSession.startVoice() else {
                activeSource = nil
                activeMode = nil
                return false
            }
            guard activeMode == .functionKeyTap, tapSession.phase != .idle else {
                // A synchronous failure or destination cancellation already cleaned up this start.
                activeSource = nil
                activeMode = nil
                return false
            }
            return true
        }

        guard setHeldVoiceKeyPressed(true) else { return false }
        activeSource = source
        activeMode = .heldVoiceKey
        return true
    }

    @discardableResult
    func receive(_ samples: [Int16]) -> Bool {
        switch activeMode {
        case .functionKeyTap:
            return tapSession.receive(samples)
        case .heldVoiceKey:
            return enqueueAudio(samples)
        case nil:
            return false
        }
    }

    @discardableResult
    func stop(
        operationID: UInt64,
        completion: @escaping StopCompletion
    ) -> Bool {
        switch activeMode {
        case .functionKeyTap:
            tapStopCompletion = completion
            return tapSession.stopVoice { [weak self] in
                self?.finishTapStop()
            }
        case .heldVoiceKey:
            let source = activeSource
            let generation = activeGeneration
            drainAudio(operationID) { [weak self] outcome in
                guard let self else {
                    completion(outcome, true)
                    return
                }
                guard self.activeGeneration == generation,
                      self.activeMode == .heldVoiceKey
                else {
                    return
                }
                let keyReleased: Bool
                if source == .macMicrophone {
                    keyReleased = true
                } else {
                    keyReleased = self.setHeldVoiceKeyPressed(false)
                }
                self.activeMode = nil
                self.activeSource = nil
                self.activeGeneration &+= 1
                completion(outcome, keyReleased)
            }
            return true
        case nil:
            activeSource = nil
            completion(.normal, true)
            return false
        }
    }

    func shutdown() {
        let source = activeSource
        let mode = activeMode
        tapStopCompletion = nil
        tapDrainOutcome = nil
        tapDrainRequested = false
        isShuttingDown = true
        defer { isShuttingDown = false }
        tapSession.shutdown()
        if mode == .heldVoiceKey, source != .macMicrophone {
            _ = setHeldVoiceKeyPressed(false)
        }
        activeMode = nil
        activeSource = nil
        activeGeneration &+= 1
    }

    private func postTapEdge(_ pressed: Bool) -> Bool {
        // Only the opening down edge follows destination readiness. Switching can
        // pump the run loop, so a shutdown during activation must cancel the edge.
        if pressed, case .starting(let generation) = tapSession.phase {
            guard prepareTapInputSource(), tapSession.phase == .starting(generation) else { return false }
        }
        return setFunctionKeyPressed(pressed)
    }

    private func handleDestinationWaitCancelled() {
        guard !isShuttingDown, activeMode == .functionKeyTap else { return }
        onDestinationWaitCancelled()
    }

    private func handleTapFailure(_ failure: VoiceFnTapFailure) {
        let completion = tapStopCompletion
        let outcome = resolvedTapOutcome()
        let source = activeSource
        tapStopCompletion = nil
        tapDrainOutcome = nil
        tapDrainRequested = false
        activeMode = nil
        activeSource = nil
        activeGeneration &+= 1
        logger(
            "MOBILE VOICE FN TAP phase=failed result=failed " +
                "reason=\(failure.rawValue) source=\(source?.logName ?? "none")"
        )
        guard !isShuttingDown else { return }
        onTapFailure(failure)
        completion?(outcome, true)
    }

    private func finishTapStop() {
        guard tapStopCompletion != nil else { return }
        completePendingTapStop()
    }

    private func completePendingTapStop() {
        let completion = tapStopCompletion
        let outcome = resolvedTapOutcome()
        tapStopCompletion = nil
        tapDrainOutcome = nil
        tapDrainRequested = false
        activeMode = nil
        activeSource = nil
        activeGeneration &+= 1
        completion?(outcome, true)
    }

    private func isCurrentTapDrain(_ operationID: UInt64) -> Bool {
        if case let .draining(generation) = tapSession.phase {
            return generation == operationID
        }
        return false
    }

    private func resolvedTapOutcome() -> VirtualAudioDrainOutcome {
        tapDrainOutcome ?? (tapDrainRequested ? .forced : .normal)
    }
}
