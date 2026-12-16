import Foundation

/// 移动语音来源（iPhone、Apple Watch、微信小程序、Android App）的语音键会话适配。
///
/// Fn 点按模式下复用 `VoiceFnTapSessionController`：等待输入目标准备、缓存开头音频、
/// 开始一次 Fn 点按，尾音排空后再发送配对的结束点按。关闭 Fn 点按时保持原有
/// 按住当前语音键的长按路径；Mac 麦克风只提供音频，不发送任何语音键事件。
final class MobileVoiceInputSession {
    private enum Mode {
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

    private let schedule: Scheduler
    private let destinationReadiness: DestinationReadiness
    private let setFunctionKeyPressed: KeyStateSetter
    private let setHeldVoiceKeyPressed: KeyStateSetter
    private let enqueueAudio: AudioEnqueuer
    private let drainAudio: AudioDrainer
    private let onTapFailure: (VoiceFnTapFailure) -> Void
    private let logger: (String) -> Void

    private var activeMode: Mode?
    private var activeSource: MobileVoiceSource?
    private var tapStopCompletion: StopCompletion?
    private var tapDrainOutcome: VirtualAudioDrainOutcome?

    private lazy var tapSession = VoiceFnTapSessionController(
        schedule: schedule,
        destinationReadiness: destinationReadiness,
        setFunctionKeyPressed: { [weak self] pressed in
            guard let self else { return false }
            return self.setFunctionKeyPressed(pressed)
        },
        enqueueAudio: { [weak self] samples in
            _ = self?.enqueueAudio(samples)
        },
        drainAudio: { [weak self] operationID, completion in
            guard let self else {
                completion()
                return
            }
            self.drainAudio(operationID) { [weak self] outcome in
                self?.tapDrainOutcome = outcome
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
        schedule: @escaping Scheduler = VoiceFnTapScheduledTask.mainQueue,
        destinationReadiness: @escaping DestinationReadiness = { _ in .immediate },
        setFunctionKeyPressed: @escaping KeyStateSetter,
        setHeldVoiceKeyPressed: @escaping KeyStateSetter,
        enqueueAudio: @escaping AudioEnqueuer,
        drainAudio: @escaping AudioDrainer,
        onTapFailure: @escaping (VoiceFnTapFailure) -> Void,
        logger: @escaping (String) -> Void = { _ in }
    ) {
        self.schedule = schedule
        self.destinationReadiness = destinationReadiness
        self.setFunctionKeyPressed = setFunctionKeyPressed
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
    func start(source: MobileVoiceSource, useFnTap: Bool) -> Bool {
        guard activeMode == nil else { return false }
        if source == .macMicrophone {
            activeSource = source
            activeMode = .heldVoiceKey
            return true
        }
        if useFnTap {
            tapDrainOutcome = nil
            tapSession.setEnabled(true)
            tapSession.resume()
            guard tapSession.startVoice() else { return false }
            activeSource = source
            activeMode = .functionKeyTap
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
            drainAudio(operationID) { [weak self] outcome in
                guard let self else {
                    completion(outcome, true)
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
        tapStopCompletion = nil
        tapDrainOutcome = nil
        let source = activeSource
        switch activeMode {
        case .functionKeyTap:
            tapSession.shutdown()
        case .heldVoiceKey:
            if source != .macMicrophone {
                _ = setHeldVoiceKeyPressed(false)
            }
        case nil:
            break
        }
        activeMode = nil
        activeSource = nil
    }

    private func handleTapFailure(_ failure: VoiceFnTapFailure) {
        let completion = tapStopCompletion
        let outcome = tapDrainOutcome ?? .normal
        tapStopCompletion = nil
        tapDrainOutcome = nil
        activeMode = nil
        activeSource = nil
        logger("MOBILE VOICE FN TAP failed reason=\(failure.rawValue)")
        onTapFailure(failure)
        completion?(outcome, true)
    }

    private func finishTapStop() {
        guard tapStopCompletion != nil else { return }
        completePendingTapStop()
    }

    private func completePendingTapStop() {
        let completion = tapStopCompletion
        let outcome = tapDrainOutcome ?? .normal
        tapStopCompletion = nil
        tapDrainOutcome = nil
        activeMode = nil
        activeSource = nil
        completion?(outcome, true)
    }
}
