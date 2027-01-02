import Foundation

struct VoiceSessionIdentity: Equatable {
    let operationID: String
    let source: String
}

enum VoiceSessionUncertainOrigin: Equatable {
    case start
    case stop
}

enum VoiceSessionState: Equatable {
    case idle
    case starting(VoiceSessionIdentity)
    case recording(VoiceSessionIdentity)
    case stopping(VoiceSessionIdentity)
    case uncertain(VoiceSessionIdentity, VoiceSessionUncertainOrigin)
    case externalActive

    var logToken: String {
        switch self {
        case .idle: return "idle"
        case .starting: return "starting"
        case .recording: return "recording"
        case .stopping: return "stopping"
        case .uncertain: return "uncertain"
        case .externalActive: return "external_active"
        }
    }

    var identity: VoiceSessionIdentity? {
        switch self {
        case let .starting(identity), let .recording(identity),
             let .stopping(identity), let .uncertain(identity, _):
            return identity
        case .idle, .externalActive:
            return nil
        }
    }
}

enum VoiceSessionStartDecision: Equatable {
    case sendStart
    case adoptActive
    case retryStop
    case busy
    case ignored

    var logToken: String {
        switch self {
        case .sendStart: return "send_start"
        case .adoptActive: return "adopt_active"
        case .retryStop: return "retry_stop"
        case .busy: return "busy"
        case .ignored: return "ignored"
        }
    }
}

enum VoiceSessionStopDecision: Equatable {
    case sendStop
    case skipInactive
    case alreadyStopping
    case ignored

    var logToken: String {
        switch self {
        case .sendStop: return "send_stop"
        case .skipInactive: return "skip_inactive"
        case .alreadyStopping: return "already_stopping"
        case .ignored: return "ignored"
        }
    }
}

enum VoiceSessionReconciliationEffect: Equatable {
    case startConfirmed(VoiceSessionIdentity)
    case startTimedOut(VoiceSessionIdentity)
    case stopConfirmed(VoiceSessionIdentity)
    case stopTimedOut(VoiceSessionIdentity)
    case externalStartObserved
    case externalStopObserved(VoiceSessionIdentity)
    case externalEndObserved
    case recoveredActive(VoiceSessionIdentity)
    case recoveredIdle(VoiceSessionIdentity)
    case stillActiveAfterStopTimeout(VoiceSessionIdentity)
    case deviceMismatchObserved
    case cancelled(VoiceSessionIdentity)
}

/// 通用语音会话状态机。
///
/// 输入只来自显式开始/停止请求和 CoreAudio 活动快照。状态变化不依赖第三方
/// bundle ID、进程名或快捷键配置。
struct VoiceSessionStateMachine {
    private(set) var state: VoiceSessionState = .idle

    mutating func startRequested(
        identity: VoiceSessionIdentity,
        activity: VoiceInputActivitySnapshot,
        canAdoptActive: Bool
    ) -> VoiceSessionStartDecision {
        switch state {
        case .idle:
            if activity.targetDeviceActive, canAdoptActive {
                state = .recording(identity)
                return .adoptActive
            }
            state = .starting(identity)
            return .sendStart
        case .externalActive:
            if canAdoptActive, activity.targetDeviceActive {
                state = .recording(identity)
                return .adoptActive
            }
            state = .starting(identity)
            return .sendStart
        case let .recording(existing):
            if existing == identity { return .ignored }
            if canAdoptActive, activity.targetDeviceActive {
                state = .recording(identity)
                return .adoptActive
            }
            // 已过去的会话（例如停止超时后重新观察到活跃）不应阻塞新的操作号。
            state = .starting(identity)
            return .sendStart
        case let .starting(existing):
            return existing == identity ? .ignored : .busy
        case let .stopping(existing):
            if existing == identity { return .ignored }
            // 停止键已经发送，旧会话只等待 CoreAudio 确认；快速再按属于新会话。
            // 旧超时回调带旧 operationID，不会改动新会话。
            state = .starting(identity)
            return .sendStart
        case let .uncertain(existing, origin):
            if origin == .stop {
                if activity.targetDeviceActive {
                    // 停止超时后宿主会话已结束，但工具仍在录音；下一次按键应重试结束，而不是开始新会话。
                    return .retryStop
                }
                state = .starting(identity)
                return .sendStart
            }
            if activity.targetDeviceActive, canAdoptActive {
                state = .recording(identity)
                return .adoptActive
            }
            state = .starting(identity)
            return .sendStart
        }
    }

    mutating func stopRequested(
        identity: VoiceSessionIdentity,
        activity: VoiceInputActivitySnapshot
    ) -> VoiceSessionStopDecision {
        switch state {
        case .stopping(let existing):
            return existing == identity ? .alreadyStopping : .ignored
        case let .starting(existing), let .recording(existing), let .uncertain(existing, _):
            if existing != identity { return .ignored }
            if activity.targetDeviceActive {
                state = .stopping(identity)
                return .sendStop
            }
            state = .idle
            return .skipInactive
        case .externalActive, .idle:
            // 没有匹配的宿主会话时不得关闭外部新开始的录音。
            return .skipInactive
        }
    }

    mutating func activityChanged(active: Bool) -> [VoiceSessionReconciliationEffect] {
        switch (state, active) {
        case (.idle, true):
            state = .externalActive
            return [.externalStartObserved]
        case (.idle, false):
            return []
        case (.externalActive, true):
            return []
        case (.externalActive, false):
            state = .idle
            return [.externalEndObserved]
        case let (.starting(identity), true):
            state = .recording(identity)
            return [.startConfirmed(identity)]
        case (.starting, false):
            return []
        case (.recording, true):
            return []
        case let (.recording(identity), false):
            state = .idle
            return [.externalStopObserved(identity)]
        case (.stopping, true):
            return []
        case let (.stopping(identity), false):
            state = .idle
            return [.stopConfirmed(identity)]
        case let (.uncertain(identity, origin), true):
            if origin == .stop {
                return [.stillActiveAfterStopTimeout(identity)]
            }
            state = .recording(identity)
            return [.recoveredActive(identity)]
        case let (.uncertain(identity, _), false):
            state = .idle
            return [.recoveredIdle(identity)]
        }
    }

    mutating func startTimedOut(identity: VoiceSessionIdentity) -> VoiceSessionReconciliationEffect? {
        guard state == .starting(identity) else { return nil }
        state = .uncertain(identity, .start)
        return .startTimedOut(identity)
    }

    mutating func stopTimedOut(identity: VoiceSessionIdentity) -> VoiceSessionReconciliationEffect? {
        guard state == .stopping(identity) else { return nil }
        state = .uncertain(identity, .stop)
        return .stopTimedOut(identity)
    }

    mutating func cancel(identity: VoiceSessionIdentity) -> VoiceSessionReconciliationEffect? {
        guard state == .starting(identity) else { return nil }
        state = .idle
        return .cancelled(identity)
    }

    mutating func reset() {
        state = .idle
    }
}

/// 把 CoreAudio 活动监听和超时控制接到纯状态机上。
///
/// 状态机只决定是否发送启动键、是否跳过停止键和当前处于哪个阶段。
/// 实际的快捷键注入和音频排空仍由宿主现有语音链路负责。
final class VoiceSessionReconciler {
    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> VoiceFnTapScheduledTask
    typealias ActivityProvider = () -> VoiceInputActivitySnapshot

    private let schedule: Scheduler
    private let activityProvider: ActivityProvider
    private let startTimeout: TimeInterval
    private let stopTimeout: TimeInterval
    private let logger: (String) -> Void

    private var machine = VoiceSessionStateMachine()
    private var startTimeoutTask: VoiceFnTapScheduledTask?
    private var stopTimeoutTask: VoiceFnTapScheduledTask?

    var onEffect: ((VoiceSessionReconciliationEffect) -> Void)?
    var state: VoiceSessionState { machine.state }

    init(
        activityProvider: @escaping ActivityProvider,
        // 活动监听按 1 秒轮询、连续 2 次确认；开始超时须覆盖最坏确认时延，
        // 避免工具刚启动就被误判为 start_timeout。
        startTimeout: TimeInterval = 3.0,
        stopTimeout: TimeInterval = 2.5,
        schedule: @escaping Scheduler = VoiceFnTapScheduledTask.mainQueue,
        logger: @escaping (String) -> Void = { _ in }
    ) {
        self.activityProvider = activityProvider
        self.startTimeout = startTimeout
        self.stopTimeout = stopTimeout
        self.schedule = schedule
        self.logger = logger
    }

    @discardableResult
    func startSession(
        operationID: String,
        source: String,
        canAdoptActive: Bool,
        activity suppliedActivity: VoiceInputActivitySnapshot? = nil
    ) -> VoiceSessionStartDecision {
        let identity = VoiceSessionIdentity(operationID: operationID, source: source)
        let activity = suppliedActivity ?? activityProvider()
        let from = machine.state
        let decision = machine.startRequested(
            identity: identity,
            activity: activity,
            canAdoptActive: canAdoptActive
        )
        logTransition(
            from: from,
            to: machine.state,
            operationID: operationID,
            source: source,
            phase: "start_requested",
            result: decision.logToken,
            activity: activity
        )
        if decision == .sendStart {
            cancelStopTimeout()
        }
        if activity.otherDeviceActive, !activity.targetDeviceActive {
            handle(.deviceMismatchObserved, identity: identity)
        }
        switch decision {
        case .sendStart:
            scheduleStartTimeout(identity)
            let fromStopping: Bool
            if case .stopping = from {
                fromStopping = true
            } else {
                fromStopping = false
            }
            if activity.targetDeviceActive, !fromStopping {
                // 按住模式不采纳已有活动时仍会发送启动键；但当前已经活跃，
                // 状态机应直接进入 recording，避免错误地等到超时。
                // 上一会话仍在 stopping 时，旧的活跃状态不能当作新会话已确认。
                activityDidChange(activity, source: source)
            }
        case .adoptActive:
            cancelStartTimeout()
            logger(
                "VOICE SESSION RECONCILE phase=adopted operation_id=\(operationID) " +
                    "source=\(source) result=existing_target_activity"
            )
        case .retryStop:
            logger(
                "VOICE SESSION RECONCILE phase=stop_retry_requested operation_id=\(operationID) " +
                    "source=\(source) result=awaiting_stop_retry"
            )
        case .busy, .ignored:
            logger(
                "VOICE SESSION RECONCILE phase=start_ignored operation_id=\(operationID) " +
                    "source=\(source) result=\(decision.logToken) from=\(from.logToken)"
            )
        }
        return decision
    }

    @discardableResult
    func stopSession(
        operationID: String,
        source: String,
        activity suppliedActivity: VoiceInputActivitySnapshot? = nil
    ) -> VoiceSessionStopDecision {
        let identity = VoiceSessionIdentity(operationID: operationID, source: source)
        let activity = suppliedActivity ?? activityProvider()
        let from = machine.state
        let decision = machine.stopRequested(identity: identity, activity: activity)
        logTransition(
            from: from,
            to: machine.state,
            operationID: operationID,
            source: source,
            phase: "stop_requested",
            result: decision.logToken,
            activity: activity
        )
        if decision != .ignored {
            cancelStartTimeout()
        }
        switch decision {
        case .sendStop:
            scheduleStopTimeout(identity)
            logger(
                "VOICE SESSION RECONCILE phase=stop_wait operation_id=\(operationID) " +
                    "source=\(source) timeout_ms=\(Int(stopTimeout * 1_000)) result=waiting"
            )
        case .skipInactive:
            cancelStopTimeout()
            logger(
                "VOICE SESSION RECONCILE phase=stop_skipped operation_id=\(operationID) " +
                    "source=\(source) result=already_inactive"
            )
            if activity.otherDeviceActive, !activity.targetDeviceActive {
                handle(.deviceMismatchObserved, identity: identity)
            }
        case .alreadyStopping, .ignored:
            break
        }
        return decision
    }

    func activityDidChange(_ snapshot: VoiceInputActivitySnapshot, source: String) {
        let from = machine.state
        let effects = machine.activityChanged(active: snapshot.targetDeviceActive)
        if let identity = from.identity ?? machine.state.identity {
            logTransition(
                from: from,
                to: machine.state,
                operationID: identity.operationID,
                source: source,
                phase: "activity_changed",
                result: snapshot.targetDeviceActive ? "active" : "inactive",
                activity: snapshot
            )
        } else if from != machine.state {
            logTransition(
                from: from,
                to: machine.state,
                operationID: "none",
                source: source,
                phase: "activity_changed",
                result: snapshot.targetDeviceActive ? "active" : "inactive",
                activity: snapshot
            )
        }
        for effect in effects {
            handle(effect)
        }
        if snapshot.otherDeviceActive, !snapshot.targetDeviceActive,
           from != .idle, from != .externalActive {
            handle(.deviceMismatchObserved, identity: from.identity ?? machine.state.identity)
        }
    }

    func cancelSession(operationID: String, source: String) {
        let identity = VoiceSessionIdentity(operationID: operationID, source: source)
        guard let effect = machine.cancel(identity: identity) else { return }
        cancelStartTimeout()
        handle(effect)
    }

    /// 按键注入失败时结束本次宿主的启动尝试，但保留外部已存在的录音状态。
    func abandonSession(operationID: String, source: String, reason: String) {
        let from = machine.state
        guard from.identity == VoiceSessionIdentity(operationID: operationID, source: source) else {
            return
        }
        cancelStartTimeout()
        cancelStopTimeout()
        machine.reset()
        logger(
            "VOICE SESSION RECONCILE phase=abandoned from=\(from.logToken) to=idle " +
                "operation_id=\(operationID) source=\(source) result=\(reason)"
        )
        let snapshot = activityProvider()
        if snapshot.targetDeviceActive {
            activityDidChange(snapshot, source: source)
        }
    }

    func reset(reason: String) {
        cancelStartTimeout()
        cancelStopTimeout()
        let from = machine.state
        let fromIdentity = from.identity
        machine.reset()
        if from != .idle {
            logger(
                "VOICE SESSION RECONCILE phase=reset from=\(from.logToken) to=idle " +
                    "operation_id=\(fromIdentity?.operationID ?? "none") " +
                    "source=\(fromIdentity?.source ?? "none") result=reset reason=\(reason)"
            )
        }
    }

    private func scheduleStartTimeout(_ identity: VoiceSessionIdentity) {
        cancelStartTimeout()
        startTimeoutTask = schedule(startTimeout) { [weak self] in
            guard let self else { return }
            self.startTimeoutTask = nil
            guard let effect = self.machine.startTimedOut(identity: identity) else { return }
            let snapshot = self.activityProvider()
            if snapshot.otherDeviceActive, !snapshot.targetDeviceActive {
                self.handle(.deviceMismatchObserved, identity: identity)
            }
            self.handle(effect)
        }
    }

    private func scheduleStopTimeout(_ identity: VoiceSessionIdentity) {
        cancelStopTimeout()
        stopTimeoutTask = schedule(stopTimeout) { [weak self] in
            guard let self else { return }
            self.stopTimeoutTask = nil
            guard let effect = self.machine.stopTimedOut(identity: identity) else { return }
            self.handle(effect)
        }
    }

    private func cancelStartTimeout() {
        startTimeoutTask?.cancel()
        startTimeoutTask = nil
    }

    private func cancelStopTimeout() {
        stopTimeoutTask?.cancel()
        stopTimeoutTask = nil
    }

    private func handle(
        _ effect: VoiceSessionReconciliationEffect,
        identity: VoiceSessionIdentity? = nil
    ) {
        switch effect {
        case let .startConfirmed(identity):
            cancelStartTimeout()
            logger(
                "VOICE SESSION RECONCILE phase=start_confirmed " +
                    "operation_id=\(identity.operationID) source=\(identity.source) result=recording"
            )
        case let .startTimedOut(identity):
            logger(
                "VOICE SESSION RECONCILE phase=start_timed_out " +
                    "operation_id=\(identity.operationID) source=\(identity.source) result=uncertain"
            )
        case let .stopConfirmed(identity):
            cancelStopTimeout()
            logger(
                "VOICE SESSION RECONCILE phase=stop_confirmed " +
                    "operation_id=\(identity.operationID) source=\(identity.source) result=idle"
            )
        case let .stopTimedOut(identity):
            logger(
                "VOICE SESSION RECONCILE phase=stop_timed_out " +
                    "operation_id=\(identity.operationID) source=\(identity.source) result=uncertain"
            )
        case .externalStartObserved:
            logger("VOICE SESSION RECONCILE phase=external_start result=observed")
        case let .externalStopObserved(identity):
            cancelStopTimeout()
            logger(
                "VOICE SESSION RECONCILE phase=external_stop " +
                    "operation_id=\(identity.operationID) source=\(identity.source) result=observed"
            )
        case .externalEndObserved:
            logger("VOICE SESSION RECONCILE phase=external_end result=observed")
        case let .recoveredActive(identity):
            cancelStartTimeout()
            logger(
                "VOICE SESSION RECONCILE phase=recovered " +
                    "operation_id=\(identity.operationID) source=\(identity.source) result=recording"
            )
        case let .recoveredIdle(identity):
            cancelStartTimeout()
            cancelStopTimeout()
            logger(
                "VOICE SESSION RECONCILE phase=recovered " +
                    "operation_id=\(identity.operationID) source=\(identity.source) result=idle"
            )
        case let .stillActiveAfterStopTimeout(identity):
            cancelStopTimeout()
            logger(
                "VOICE SESSION RECONCILE phase=stop_unconfirmed " +
                    "operation_id=\(identity.operationID) source=\(identity.source) result=still_active"
            )
        case .deviceMismatchObserved:
            let operationID = (identity ?? machine.state.identity)?.operationID ?? "none"
            logger(
                "VOICE SESSION RECONCILE phase=device_mismatch " +
                    "operation_id=\(operationID) " +
                    "result=other_device_active target_active=false"
            )
        case let .cancelled(identity):
            cancelStartTimeout()
            logger(
                "VOICE SESSION RECONCILE phase=cancelled " +
                    "operation_id=\(identity.operationID) source=\(identity.source) result=cancelled"
            )
        }
        onEffect?(effect)
    }

    private func logTransition(
        from: VoiceSessionState,
        to: VoiceSessionState,
        operationID: String,
        source: String,
        phase: String,
        result: String,
        activity: VoiceInputActivitySnapshot
    ) {
        guard from != to || phase != "activity_changed" else { return }
        logger(
            "VOICE SESSION RECONCILE phase=\(phase) from=\(from.logToken) to=\(to.logToken) " +
                "operation_id=\(operationID) source=\(source) result=\(result) " +
                "target_active=\(activity.targetDeviceActive) other_active=\(activity.otherDeviceActive) " +
                "active_processes=\(activity.activeProcessCount) target_processes=\(activity.targetDeviceProcessCount)"
        )
    }
}
