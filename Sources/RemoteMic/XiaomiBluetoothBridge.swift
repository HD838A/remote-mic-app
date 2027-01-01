import CoreBluetooth
import Foundation

enum BluetoothBridgeState: Equatable {
    case stopped
    case bluetoothUnavailable(LocalizedMessage)
    case scanning
    case connecting
    case discovering
    case ready(String)
    case reconnecting
    case failed(LocalizedMessage)

    var message: LocalizedMessage {
        switch self {
        case .stopped: return LocalizedMessage("common.status.stopped")
        case .bluetoothUnavailable(let reason): return reason
        case .scanning: return LocalizedMessage("connection.status.searching")
        case .connecting: return LocalizedMessage("connection.status.connecting")
        case .discovering: return LocalizedMessage("connection.status.initializing_voice")
        case .ready: return LocalizedMessage("connection.status.connected_to_device")
        case .reconnecting: return LocalizedMessage("connection.status.reconnecting")
        case .failed(let reason): return reason
        }
    }
}

protocol XiaomiBluetoothBridgeDelegate: AnyObject {
    func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didChange state: BluetoothBridgeState)
    func bluetoothBridgeDidStartVoice(_ bridge: XiaomiBluetoothBridge)
    func bluetoothBridgeDidStopVoice(_ bridge: XiaomiBluetoothBridge)
    func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didDecode samples: [Int16])
    func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didUpdateBatteryLevel level: Int?)
    func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didIdentifyRemoteModel model: XiaomiRemoteModel)
    func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didUpdatePowerState state: RemotePowerState?)
    func bluetoothBridgeDeviceNameDidChange(_ bridge: XiaomiBluetoothBridge)
}

private final class XiaomiPeripheralDelegateProxy: NSObject, CBPeripheralDelegate {
    let generation: UInt64
    weak var owner: XiaomiBluetoothBridge?

    init(generation: UInt64, owner: XiaomiBluetoothBridge) {
        self.generation = generation
        self.owner = owner
    }

    func peripheralDidUpdateName(_ peripheral: CBPeripheral) {
        owner?.handleNameUpdate(peripheral: peripheral, generation: generation)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        owner?.handleDiscoveredServices(
            peripheral: peripheral,
            generation: generation,
            error: error
        )
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        owner?.handleDiscoveredCharacteristics(
            peripheral: peripheral,
            generation: generation,
            service: service,
            error: error
        )
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        owner?.handleNotificationState(
            peripheral: peripheral,
            generation: generation,
            characteristic: characteristic,
            error: error
        )
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        owner?.handleCharacteristicValue(
            peripheral: peripheral,
            generation: generation,
            characteristic: characteristic,
            error: error
        )
    }
}

enum BluetoothBatteryPollingPolicy {
    static let interval: TimeInterval = 5 * 60

    static func shouldPoll(
        supportsNotifications: Bool,
        isNotifying: Bool
    ) -> Bool {
        !supportsNotifications || !isNotifying
    }
}

enum BluetoothVoiceStopReason: String {
    case remoteRelease = "remote_release"
    case remoteTimeout = "remote_timeout"
}

/// 一条 ATVV 命令交给 CoreBluetooth 之后的实际结果。
///
/// `writeValue(_:for:type:)` 没有返回值，系统也不会告诉调用方命令有没有真的发出去。
/// `.withoutResponse` 在发送队列已满时会被 CoreBluetooth 直接丢弃，应用侧拿不到任何信号。
/// 于是「命令看起来发了、远端却没反应」在日志里与「命令成功」长得一模一样——
/// 麦克风被当成已打开、关闭请求被当成已写出，后续所有判断都建立在假事实上。
/// 因此提交结果必须显式建模，不能继续用 Bool 兼表「参数齐全」。
enum ATVVCommandSubmission: Equatable {
    /// 已交给系统发送。`.withoutResponse` 也只保证队列当时可用，不保证远端已收到。
    case written
    /// `.withoutResponse` 的发送队列已满：命令没有提交，系统会丢弃。
    case transmitQueueFull
    /// peripheral 或发送特征尚未就绪：命令没有提交。
    case channelUnavailable

    var logToken: String {
        switch self {
        case .written: return "written"
        case .transmitQueueFull: return "transmit_queue_full"
        case .channelUnavailable: return "channel_unavailable"
        }
    }

    var isWritten: Bool { self == .written }
}

enum ATVVCommandTransmissionPolicy {
    /// `.withResponse` 由系统排队并在回调里报告结果，不需要预判队列；
    /// `.withoutResponse` 必须先确认队列可用，否则这次写入会被静默丢弃。
    static func canSubmit(
        writeType: CBCharacteristicWriteType,
        canSendWithoutResponse: Bool
    ) -> Bool {
        switch writeType {
        case .withResponse: return true
        case .withoutResponse: return canSendWithoutResponse
        @unknown default: return false
        }
    }
}

final class XiaomiBluetoothBridge: NSObject {
    private static let defaultCapabilities = ATVVCapabilities(
        version: 0x0100,
        codecs: 0x02,
        interaction: 0x03,
        frameSize: 120,
        selectedCodec: 0x02,
        sampleRate: 16_000
    )
    /// `screensDidWake` and `didWake` can arrive as a pair for one user wake.
    private static let screenWakeRecoveryCooldown: TimeInterval = 10

    private weak var delegate: XiaomiBluetoothBridgeDelegate?
    private let targetIdentifier: UUID?
    private let excludedIdentifiers: () -> Set<UUID>
    private let knownIdentifiers: () -> Set<UUID>
    private let discoveredCandidate: ((UUID) -> Void)?
    private let reconcileCandidateIdentifier: ((UUID) -> Bool)?
    private let recovery: RemoteConnectionRecovery
    private var recoveryDeadlineWorkItem: DispatchWorkItem?
    private var discoveryWindowWorkItem: DispatchWorkItem?
    private var discoveryWindowStartedAt: TimeInterval?
    private var lastDiscoveryEndedAt: TimeInterval?
    private var discoveryWasManual = false
    private var recoveryOperationID = "none"
    var recoveryStatus: RemoteConnectionRecoveryStatus { recovery.presentationStatus }
    var manualRecoveryAvailableAt: TimeInterval? { recovery.manualAvailableAt }
    var isConnectionBusy: Bool { lifecycle.isReady || recovery.isActive }
    /// 语音链路是否已 Ready；自动触发（唤醒恢复、发现回投、HID 状态回调）不得重建已就绪链路。
    var isVoiceLinkReady: Bool { lifecycle.isReady }
    var isDiscoveringDevices: Bool { discoveryWindowStartedAt != nil }
    private(set) var lastVoiceStopReason: BluetoothVoiceStopReason?
    /// 已被判定为「别的产品」的标识；本桥此后一律不再连接，也不再走扫描回退。
    private var rejectedIdentifiers = Set<UUID>()
    /// 本轮扫描中在准入前被跳过的无关广播次数；只在扫描结束时汇总写一条日志。
    private var ignoredUnrelatedDiscoveryCount = 0
    /// 扫描开始时的身份快照，避免每个广播回调都重新构造 Set。
    private var excludedIdentifiersSnapshot = Set<UUID>()
    private var knownIdentifiersSnapshot = Set<UUID>()
    private var central: CBCentralManager?
    private var centralGeneration: UInt64?
    private var peripheral: CBPeripheral?
    private var peripheralDelegateProxy: XiaomiPeripheralDelegateProxy?
    private var transmitCharacteristic: CBCharacteristic?
    private var audioCharacteristic: CBCharacteristic?
    private var controlCharacteristic: CBCharacteristic?
    private var batteryCharacteristic: CBCharacteristic?
    private var batteryStatusCharacteristic: CBCharacteristic?
    private var batteryLevelNeedsPolling = false
    private var batteryStatusNeedsPolling = false
    private var batteryRefreshWorkItem: DispatchWorkItem?
    private var batteryPollingActive = false
    private var hasObservedBatteryLevel = false
    private var lastObservedBatteryLevel: Int?
    private var hasObservedPowerState = false
    private var lastObservedPowerState: RemotePowerState?
    private var subscribedUUIDs = Set<CBUUID>()
    private var reconnectWorkItem: DispatchWorkItem?
    private var connectionTimeoutWorkItem: DispatchWorkItem?
    private var initializationTimeoutWorkItem: DispatchWorkItem?
    private var scanTimeoutWorkItem: DispatchWorkItem?
    private var capabilitiesRequested = false
    private var capabilitiesConfirmed = false
    private var requestedReconnectDelay: TimeInterval?
    private var reconnectPolicy = BluetoothReconnectPolicy()
    private var currentAttemptUsesCachedTarget = false
    private var generationCounter: UInt64 = 0
    private var discoveryOperationID = "none"
    private var lifecycle: BluetoothLifecyclePhase = .stopped
    private var shouldRun = false
    private var systemSuspension = BluetoothSystemSuspensionState()
    /// Whether this bridge was Ready immediately before the current system sleep.
    /// Only that state earns one assisted wake attempt.
    private var wasReadyBeforeSuspension = false
    /// A wake episode is one shot. Subsequent wake/session notifications join it
    /// or stay paused instead of starting another handshake.
    private var wakeRecoveryConsumed = false
    /// A wake attempt that failed means the device is not reachable yet. Do not
    /// burn one handshake on every subsequent 40-second sleep/wake until a real
    /// observation, manual request or voice-key intent clears this latch.
    private var wakeRecoveryFailed = false
    /// A user-present screen wake earns its own episode even when a maintenance
    /// dark wake already spent, and failed, the system-wake attempt. The short
    /// cooldown collapses duplicate screen/system notification pairs without
    /// blocking the next real wake.
    private var lastScreenWakeRecoveryAt: TimeInterval?
    /// The system suspension cancels the queued reconnect work item; the
    /// recovery episode itself stays active. Resume must schedule a fresh
    /// connection cycle, otherwise wake only joins an episode with no work.
    private var recoveryInterruptedBySuspension = false
    private var capabilities = XiaomiBluetoothBridge.defaultCapabilities
    private var decoder = IMAADPCMDecoder()
    private var accumulator = FrameAccumulator()
    private var pendingSync: (predictor: Int, stepIndex: Int)?
    private var streaming = false
    private var microphoneOpened = false
    private var cancelledMicrophoneOpenAt: Date?
    private var sessionID: UInt8 = 0
    private var lastStopAt: Date?
    private(set) var audioDiagnostics: ATVVAudioDiagnostics?
    var audioFrameSampleCount: Int { capabilities.frameSize * 2 }

    private func diagnosticForAudio() -> ATVVAudioDiagnostics {
        let previous = audioDiagnostics
        if audioDiagnostics?.hasStopped == true,
           lastStopAt.map({ Date().timeIntervalSince($0) >= 0.3 }) ?? true {
            audioDiagnostics = nil
        }
        if audioDiagnostics == nil || audioDiagnostics?.isFinalized == true {
            audioDiagnostics = ATVVAudioDiagnostics()
            if let previous { audioDiagnostics?.precededBy(previous) }
        }
        return audioDiagnostics!
    }

    private let serviceUUID = CBUUID(string: ATVVProtocol.serviceUUID)
    private let transmitUUID = CBUUID(string: ATVVProtocol.transmitUUID)
    private let audioUUID = CBUUID(string: ATVVProtocol.audioUUID)
    private let controlUUID = CBUUID(string: ATVVProtocol.controlUUID)
    private let batteryServiceUUID = CBUUID(string: "180F")
    private let batteryLevelUUID = CBUUID(string: "2A19")
    private let batteryLevelStatusUUID = CBUUID(string: "2BED")
    private let deviceInformationServiceUUID = CBUUID(string: "180A")
    private let modelNumberUUID = CBUUID(string: "2A24")

    var deviceIdentifier: UUID? {
        peripheral?.identifier ?? targetIdentifier
    }

    /// Refresh the system snapshot without changing the bridge's connection or audio state.
    func currentSystemDeviceName() -> String? {
        guard shouldRun, let central, central.state == .poweredOn,
              let peripheral, case .ready = lifecycle
        else { return nil }
        return central.retrieveConnectedPeripherals(withServices: [serviceUUID])
            .first(where: { $0.identifier == peripheral.identifier })?.name
    }

    /// Re-read optional battery characteristics without changing connection or audio state.
    func refreshBatteryTelemetry(reason: String) {
        guard shouldRun,
              !systemSuspension.isSuspended,
              lifecycle.isReady,
              let peripheral,
              peripheral.state == .connected
        else { return }
        requestBatteryTelemetryRefresh(
            peripheral: peripheral,
            reason: reason,
            pollingOnly: false
        )
    }

    fileprivate func handleNameUpdate(peripheral: CBPeripheral, generation: UInt64) {
        guard shouldRun, isCurrent(peripheral), lifecycle == .ready(generation) else { return }
        delegate?.bluetoothBridgeDeviceNameDidChange(self)
    }

    private(set) var state: BluetoothBridgeState = .stopped {
        didSet {
            guard oldValue != state else { return }
            delegate?.bluetoothBridge(self, didChange: state)
        }
    }

    init(
        delegate: XiaomiBluetoothBridgeDelegate,
        targetIdentifier: UUID? = nil,
        excludedIdentifiers: @escaping () -> Set<UUID> = { [] },
        knownIdentifiers: @escaping () -> Set<UUID> = { [] },
        discoveredCandidate: ((UUID) -> Void)? = nil,
        reconcileCandidateIdentifier: ((UUID) -> Bool)? = nil,
        recovery: RemoteConnectionRecovery = RemoteConnectionRecovery()
    ) {
        self.delegate = delegate
        self.targetIdentifier = targetIdentifier
        self.excludedIdentifiers = excludedIdentifiers
        self.knownIdentifiers = knownIdentifiers
        self.discoveredCandidate = discoveredCandidate
        self.reconcileCandidateIdentifier = reconcileCandidateIdentifier
        self.recovery = recovery
        super.init()
    }

    func start(manual: Bool = false) {
        start(trigger: manual ? .manual : .automatic)
    }

    func start(trigger: RemoteConnectionRecoveryTrigger) {
        shouldRun = true
        wakeRecoveryFailed = false
        if targetIdentifier == nil {
            refreshDiscovery(manual: trigger == .manual)
            return
        }
        if trigger == .screenWake {
            AppLogger.shared.write(
                "BLE RECOVERY phase=requested trigger=screen_wake " +
                    "recovery_trigger=screen_wake source=bridge_start " +
                    "state=\(lifecycle.logName) lifecycle=\(String(describing: lifecycle))"
            )
            _ = reconnectNow(trigger: .screenWake)
            return
        }
        let admission = recovery.begin(
            trigger: trigger,
            at: ProcessInfo.processInfo.systemUptime
        )
        guard admission == .started else {
            AppLogger.shared.write(
                "BLE RECOVERY phase=skipped trigger=\(trigger.rawValue) " +
                    "reason=\(admission.logName) source=bridge_start"
            )
            return
        }
        armRecoveryDeadline()
        reconnectWorkItem?.cancel()
        reconnectPolicy.reset()
        guard !systemSuspension.isSuspended else {
            systemSuspension.markConnectionCycleNeeded()
            AppLogger.shared.write(
                "BLE SYSTEM_SUSPENSION phase=deferred result=paused reason=bridge_start"
            )
            return
        }
        beginConnectionCycle()
    }

    func stop() {
        shouldRun = false
        wasReadyBeforeSuspension = false
        wakeRecoveryConsumed = false
        wakeRecoveryFailed = false
        lastScreenWakeRecoveryAt = nil
        recoveryInterruptedBySuspension = false
        recoveryDeadlineWorkItem?.cancel()
        discoveryWindowWorkItem?.cancel()
        discoveryWindowStartedAt = nil
        if recovery.status == .ready { recovery.disconnected(at: ProcessInfo.processInfo.systemUptime) }
        recovery.finish(at: ProcessInfo.processInfo.systemUptime, cancelled: true)
        reconnectWorkItem?.cancel()
        cancelScanTimeout()
        stopBatteryPolling(reason: "bridge_stopped")
        reconnectPolicy.reset()
        central?.stopScan()
        closeMicrophoneIfNeeded()
        if let central, let peripheral, peripheral.state != .disconnected {
            requestedReconnectDelay = nil
            lifecycle = .disconnecting(lifecycle.generation ?? generationCounter)
            central.cancelPeripheralConnection(peripheral)
        } else {
            finishAttempt(reconnectAfter: nil)
        }
        resetSession()
        state = .stopped
    }

    /// Latch a failed assisted wake so a 40-second sleep loop cannot keep
    /// spending one handshake on every wake while the remote is unreachable.
    private func noteTerminalRecoveryOutcome() {
        guard recovery.lastTerminalTrigger == .systemWake ||
                recovery.lastTerminalTrigger == .screenWake,
              recovery.status == .paused
        else { return }
        wakeRecoveryFailed = true
    }

    @discardableResult
    func reconnectNow(
        manual: Bool = false,
        trigger requestedTrigger: RemoteConnectionRecoveryTrigger? = nil
    ) -> Bool {
        guard shouldRun, !lifecycle.isReady, !streaming, !microphoneOpened else {
            return false
        }
        if targetIdentifier == nil {
            refreshDiscovery()
            return true
        }
        guard !systemSuspension.isSuspended else {
            systemSuspension.markConnectionCycleNeeded()
            return false
        }
        let trigger = requestedTrigger ?? (manual ? .manual : .automatic)
        if trigger == .voiceKey || trigger == .manual || trigger == .screenWake {
            // Explicit user intent may retry even after an earlier wake attempt
            // already failed and a real device observation has not arrived.
            wakeRecoveryFailed = false
        }
        if trigger == .screenWake {
            let now = ProcessInfo.processInfo.systemUptime
            if let lastScreenWakeRecoveryAt,
               now - lastScreenWakeRecoveryAt < Self.screenWakeRecoveryCooldown {
                AppLogger.shared.write(
                    "BLE RECOVERY phase=skipped trigger=screen_wake reason=cooldown"
                )
                return false
            }
            lastScreenWakeRecoveryAt = now
            // A user-present wake replaces the dark-wake attempt: even when the
            // bridge was offline before sleep or the dark-wake handshake failed,
            // this wake gets one assisted episode.
            wakeRecoveryConsumed = false
        }
        if trigger == .systemWake || trigger == .screenWake {
            guard RemoteWakeRecoveryPolicy.shouldAttempt(
                wasReadyBeforeSuspension: wasReadyBeforeSuspension,
                wakeAttemptConsumed: wakeRecoveryConsumed,
                wakeRecoveryFailed: wakeRecoveryFailed,
                userPresent: trigger == .screenWake
            ) else {
                AppLogger.shared.write(
                    "BLE RECOVERY phase=skipped trigger=\(trigger.rawValue) " +
                        "reason=wake_not_eligible ready_before=\(wasReadyBeforeSuspension) " +
                        "failed=\(wakeRecoveryFailed) consumed=\(wakeRecoveryConsumed)"
                )
                return false
            }
            wakeRecoveryConsumed = true
        }
        let wasActive = recovery.isActive
        let resuming = recovery.needsResume
        if resuming {
            if trigger == .automatic {
                recovery.resume(at: ProcessInfo.processInfo.systemUptime)
            } else {
                recovery.resume(trigger: trigger, at: ProcessInfo.processInfo.systemUptime)
            }
            armRecoveryDeadline()
        }
        if !recovery.isActive {
            let admission = recovery.begin(
                trigger: trigger,
                at: ProcessInfo.processInfo.systemUptime
            )
            guard admission == .started else {
                AppLogger.shared.write(
                    "BLE RECOVERY phase=skipped trigger=\(trigger.rawValue) " +
                        "reason=\(admission.logName) source=reconnect"
                )
                return false
            }
            armRecoveryDeadline()
        } else if wasActive {
            // User/system intent joins the already running bounded episode.
            if trigger == .voiceKey || trigger == .systemWake || trigger == .screenWake {
                return true
            }
            if trigger == .manual {
                // Duplicate manual requests cannot reset the active deadline.
                return false
            }
        }
        _ = systemSuspension.consumeConnectionCycleNeeded()
        reconnectWorkItem?.cancel()
        reconnectPolicy.reset()
        central?.stopScan()
        if let central, let peripheral, peripheral.state != .disconnected {
            requestedReconnectDelay = 0.1
            lifecycle = .disconnecting(lifecycle.generation ?? generationCounter)
            state = .reconnecting
            central.cancelPeripheralConnection(peripheral)
            return true
        }
        finishAttempt(reconnectAfter: 0.1)
        return true
    }

    func cancelRecovery() {
        guard recovery.isActive else { return }
        recoveryInterruptedBySuspension = false
        recovery.finish(at: ProcessInfo.processInfo.systemUptime, cancelled: true)
        endRecovery()
    }

    func refreshDiscovery(manual: Bool = false) {
        if manual, discoveryWindowStartedAt != nil {
            discoveryWasManual = true
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard shouldRun, targetIdentifier == nil, !systemSuspension.isSuspended,
              discoveryWindowStartedAt == nil,
              lastDiscoveryEndedAt.map({ now - $0 >= 5 }) ?? true
        else { return }
        discoveryWindowStartedAt = now
        discoveryWasManual = manual
        let work = DispatchWorkItem { [weak self] in self?.endDiscovery() }
        discoveryWindowWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + RemoteConnectionRecovery.discoveryWindow, execute: work)
        AppLogger.shared.write("BLE DISCOVERY_WINDOW phase=started result=searching window_ms=20000")
        startFreshConnectionCycle()
    }

    func cancelDiscovery() {
        guard discoveryWindowStartedAt != nil else { return }
        endDiscovery(cancelled: true)
    }

    /// 目标桥开始连接后，自动发现窗口已没有用途；手动查找窗口继续保留。
    func cancelAutomaticDiscovery() {
        guard discoveryWindowStartedAt != nil, !discoveryWasManual else { return }
        endDiscovery(cancelled: true)
    }

    private func endDiscovery(cancelled: Bool = false) {
        guard discoveryWindowStartedAt != nil else { return }
        // 窗口结束时的身份状态可能已变化；重取一次，让随后的已连接候选判定使用当前配置。
        refreshDiscoveryIdentitySnapshots()
        // A remote may have joined the system without advertising during this window.
        if !cancelled, !systemSuspension.isSuspended, let central,
           central.state == .poweredOn, let generation = currentGeneration() {
            for candidate in central.retrieveConnectedPeripherals(withServices: [serviceUUID])
                where !excludedIdentifiersSnapshot.contains(candidate.identifier) {
                _ = adopt(candidate, using: central, generation: generation,
                          source: "connected_peripheral", advertisesVoiceService: true,
                          advertisedName: nil)
            }
        }
        discoveryWindowWorkItem?.cancel()
        discoveryWindowWorkItem = nil
        discoveryWindowStartedAt = nil
        lastDiscoveryEndedAt = ProcessInfo.processInfo.systemUptime
        central?.stopScan()
        lifecycle = .stopped
        if case .bluetoothUnavailable = state { return }
        state = .failed(LocalizedMessage(cancelled ? "connection.history.status.cancelled" : discoveryWasManual ? "connection.history.status.not_found" : "connection.history.status.waiting"))
        AppLogger.shared.write(
            "BLE DISCOVERY_WINDOW phase=completed result=\(cancelled ? "cancelled" : "waiting") " +
                "ignored_unrelated=\(ignoredUnrelatedDiscoveryCount)"
        )
    }

    private func armRecoveryDeadline() {
        recoveryDeadlineWorkItem?.cancel()
        guard let deadline = recovery.deadline else { return }
        let generation = recovery.generation
        recoveryOperationID = PublicDiagnosticEvent.newOperationID()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.recovery.generation == generation, self.recovery.isActive else { return }
            self.recovery.finish(at: ProcessInfo.processInfo.systemUptime)
            self.noteTerminalRecoveryOutcome()
            self.endRecovery()
        }
        recoveryDeadlineWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline - ProcessInfo.processInfo.systemUptime), execute: work)
        AppLogger.shared.write("BLE RECOVERY_WINDOW operation_id=\(recoveryOperationID) phase=started result=recovering manual=\(recovery.isManual)")
    }

    private func endRecovery() {
        recoveryDeadlineWorkItem?.cancel()
        recoveryDeadlineWorkItem = nil
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        if let central, let peripheral { central.cancelPeripheralConnection(peripheral) }
        finishAttempt(reconnectAfter: nil)
    }

    /// 主动重建本桥的语音链路，重新从发现/连接开始。
    ///
    /// `reason` 是稳定枚举（`system_wake` / `session_activated`），只用于把「系统唤醒」和
    /// 「会话切回前台」两种触发区分开。`trigger` 决定本次恢复是否消耗自动失败预算：
    /// 系统唤醒和语音键意图各自只允许一轮，不进入后台失败重试窗口。
    func recoverVoiceLink(
        reason: String,
        trigger: RemoteConnectionRecoveryTrigger = .automatic
    ) {
        guard shouldRun else {
            AppLogger.shared.write("BLE RECOVERY phase=skipped cause=bridge_stopped trigger=\(reason)")
            return
        }
        // A user-present wake may have already started an assisted episode;
        // do not turn its retry into a noisy ineligible system-wake check.
        if trigger == .systemWake, recovery.isActive { return }
        guard !systemSuspension.isSuspended else {
            systemSuspension.markConnectionCycleNeeded()
            AppLogger.shared.write(
                "BLE RECOVERY phase=deferred cause=system_suspended trigger=\(reason)"
            )
            return
        }
        let centralState = central.map { String($0.state.rawValue) } ?? "none"
        AppLogger.shared.write(
            "BLE RECOVERY phase=requested trigger=\(reason) recovery_trigger=\(trigger.rawValue) " +
                "state=\(lifecycle.logName) lifecycle=\(String(describing: lifecycle)) " +
                "central_state=\(centralState) generation=\(generationCounter)"
        )
        if lifecycle.isReady {
            // A screen wake is proactive: never tear down a healthy link.
            guard trigger != .screenWake else { return }
            // A real OS wake can leave a stale voice link marked Ready. Preserve active audio,
            // but keep the existing idle-link rebuild on that explicit lifecycle event.
            guard !streaming, !microphoneOpened else { return }
            if trigger == .systemWake {
                guard RemoteWakeRecoveryPolicy.shouldAttempt(
                    wasReadyBeforeSuspension: wasReadyBeforeSuspension,
                    wakeAttemptConsumed: wakeRecoveryConsumed,
                    wakeRecoveryFailed: wakeRecoveryFailed
                ) else {
                    AppLogger.shared.write(
                        "BLE RECOVERY phase=skipped trigger=system_wake " +
                            "reason=wake_not_eligible state=ready ready_before=\(wasReadyBeforeSuspension) " +
                            "failed=\(wakeRecoveryFailed) consumed=\(wakeRecoveryConsumed)"
                    )
                    return
                }
                wakeRecoveryConsumed = true
                recovery.forceAssistedEpisode(
                    trigger: .systemWake,
                    at: ProcessInfo.processInfo.systemUptime
                )
            } else {
                recovery.disconnected(
                    at: ProcessInfo.processInfo.systemUptime,
                    trigger: trigger
                )
            }
            armRecoveryDeadline()
            if let central, let peripheral {
                requestedReconnectDelay = 0
                lifecycle = .disconnecting(lifecycle.generation ?? generationCounter)
                state = .reconnecting
                central.cancelPeripheralConnection(peripheral)
            } else {
                finishAttempt(reconnectAfter: 0)
            }
            return
        }
        _ = reconnectNow(trigger: trigger)
    }

    func setSystemSuspended(_ suspended: Bool, reason: String) {
        if suspended {
            let wasReady = lifecycle.isReady
            guard systemSuspension.suspend(phase: lifecycle) else { return }
            wasReadyBeforeSuspension = wasReady
            wakeRecoveryConsumed = false
            lastScreenWakeRecoveryAt = nil
            if BluetoothSuspendedRecoveryPolicy.shouldMarkInterrupted(
                isReady: wasReady,
                recoveryActive: recovery.isActive
            ) {
                recoveryInterruptedBySuspension = true
            }
            if targetIdentifier == nil { endDiscovery(cancelled: true) }
            stopBatteryPolling(reason: "system_suspended")
            central?.stopScan()
            if !lifecycle.isReady,
               let central,
               let peripheral,
               peripheral.state != .disconnected {
                requestedReconnectDelay = nil
                lifecycle = .disconnecting(lifecycle.generation ?? generationCounter)
                central.cancelPeripheralConnection(peripheral)
            }
            reconnectWorkItem?.cancel()
            reconnectWorkItem = nil
            cancelScanTimeout()
            connectionTimeoutWorkItem?.cancel()
            connectionTimeoutWorkItem = nil
            initializationTimeoutWorkItem?.cancel()
            initializationTimeoutWorkItem = nil
            AppLogger.shared.write(
                "BLE SYSTEM_SUSPENSION phase=started result=paused reason=\(reason) " +
                    "lifecycle=\(String(describing: lifecycle)) " +
                    "ready_preserved=\(lifecycle.isReady) wake_eligible=\(wasReady)"
            )
            return
        }

        guard systemSuspension.resume() else { return }
        let wasRecoveryInterrupted = recoveryInterruptedBySuspension
        recoveryInterruptedBySuspension = false
        if BluetoothSuspendedRecoveryPolicy.shouldReschedule(
            interrupted: wasRecoveryInterrupted,
            shouldRun: shouldRun,
            isReady: lifecycle.isReady,
            recoveryActive: recovery.isActive
        ) {
            let now = ProcessInfo.processInfo.systemUptime
            if recovery.canResumeInterruptedAttempt(at: now) {
                AppLogger.shared.write(
                    "BLE RECOVERY phase=resumed result=scheduled " +
                        "reason=suspension_interrupted " +
                        "trigger=\(recovery.activeTrigger?.rawValue ?? "none")"
                )
                finishAttempt(reconnectAfter: 0)
            } else {
                // The interrupted handshake already spent the last attempt.
                // Finish this episode so the user-present wake can start a
                // fresh bounded one instead of joining a dead claim.
                AppLogger.shared.write(
                    "BLE RECOVERY phase=resumed result=exhausted " +
                        "reason=suspension_interrupted " +
                        "trigger=\(recovery.activeTrigger?.rawValue ?? "none") " +
                        "attempts=\(recovery.attemptCount)"
                )
                recovery.finish(at: now)
                endRecovery()
            }
        } else if wasRecoveryInterrupted {
            AppLogger.shared.write(
                "BLE RECOVERY phase=resumed result=skipped " +
                    "reason=suspension_interrupted ready=\(lifecycle.isReady) " +
                    "active=\(recovery.isActive) running=\(shouldRun)"
            )
        }
        if let generation = currentGeneration(), lifecycle.isReady {
            updateBatteryPollingSchedule(generation: generation)
        }
        AppLogger.shared.write(
            "BLE SYSTEM_SUSPENSION phase=completed result=resumed reason=\(reason) " +
                "connection_cycle_needed=\(systemSuspension.connectionCycleNeeded) " +
                "wake_eligible=\(wasReadyBeforeSuspension) wake_consumed=\(wakeRecoveryConsumed)"
        )
    }

    func resumeConnectionCycleIfNeeded(reason: String) {
        guard systemSuspension.consumeConnectionCycleNeeded() else { return }
        guard shouldRun, !lifecycle.isReady else { return }
        // A user-present wake may have already started an assisted episode.
        // Do not let the generic resume cancel it and spend its retry budget.
        guard !recovery.isActive else {
            AppLogger.shared.write(
                "BLE SYSTEM_SUSPENSION phase=recovering result=skipped " +
                    "reason=recovery_active trigger=\(recovery.activeTrigger?.rawValue ?? "none")"
            )
            return
        }
        AppLogger.shared.write(
            "BLE SYSTEM_SUSPENSION phase=recovering result=requested reason=\(reason) " +
                "lifecycle=\(String(describing: lifecycle))"
        )
        _ = reconnectNow()
    }

    private func beginConnectionCycle() {
        guard shouldRun else { return }
        guard !systemSuspension.isSuspended else {
            systemSuspension.markConnectionCycleNeeded()
            return
        }
        guard central == nil else { return }
        if targetIdentifier != nil {
            guard recovery.claimAttempt(at: ProcessInfo.processInfo.systemUptime) else {
                noteTerminalRecoveryOutcome()
                endRecovery()
                return
            }
        } else if discoveryWindowStartedAt == nil {
            return
        }
        generationCounter &+= 1
        discoveryOperationID = PublicDiagnosticEvent.newOperationID()
        if targetIdentifier != nil {
            AppLogger.shared.write("BLE RECOVERY_ATTEMPT operation_id=\(recoveryOperationID) attempt_id=\(discoveryOperationID) phase=started index=\(recovery.attemptCount)")
        }
        let generation = generationCounter
        lifecycle = .scanning(generation)
        let manager = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [CBCentralManagerOptionShowPowerAlertKey: true]
        )
        central = manager
        centralGeneration = generation
        if manager.state == .poweredOn {
            discoverOrScan(using: manager, generation: generation)
        }
    }

    @discardableResult
    func requestMicrophoneOpen() -> Bool {
        guard let generation = currentGeneration(),
              ATVVSessionGate.canOpenMicrophone(
                  phase: lifecycle,
                  generation: generation,
                  capabilitiesConfirmed: capabilitiesConfirmed,
                  sampleRate: capabilities.sampleRate
              ),
              !microphoneOpened,
              !streaming
        else {
            AppLogger.shared.write("ATVV MIC_OPEN host_request_rejected")
            return false
        }
        let openSubmission = submit(ATVVProtocol.microphoneOpen(
            version: capabilities.version,
            codec: capabilities.selectedCodec
        ))
        guard openSubmission.isWritten else {
            AppLogger.shared.write(
                "ATVV MIC_OPEN host_request_write_failed reason=\(openSubmission.logToken)"
            )
            return false
        }
        cancelledMicrophoneOpenAt = nil
        microphoneOpened = true
        AppLogger.shared.write("ATVV MIC_OPEN host_request")
        return true
    }

    @discardableResult
    func requestMicrophoneClose() -> Bool {
        guard microphoneOpened || streaming else { return true }
        let cancelledOpenAt = ATVVSessionGate.cancelledOpenDate(
            microphoneOpened: microphoneOpened,
            streaming: streaming
        )
        let closeSubmission = submit(ATVVProtocol.microphoneClose(
            version: capabilities.version,
            sessionID: sessionID
        ))
        let didWrite = closeSubmission.isWritten
        audioDiagnostics?.microphoneCloseRequested(written: didWrite)
        // 即使命令没交出去，也必须清掉本地「已开麦」：`requestMicrophoneOpen` 的准入里有
        // `!microphoneOpened`，留着它会把之后每一次开麦都挡掉，用户只能靠断开遥控器恢复。
        // 远端麦克风可能仍开着的代价是下一次 `MIC_OPEN` 被样机当成新请求，但那条路径只在
        // `streaming` 已经结束时才可达（开麦准入还有 `!streaming`），没有流可以被拆。
        microphoneOpened = false
        cancelledMicrophoneOpenAt = cancelledOpenAt
        AppLogger.shared.write(
            "ATVV MIC_CLOSE request session=\(sessionID) written=\(didWrite) "
                + "reason=\(closeSubmission.logToken) microphone_opened=false"
        )
        return didWrite
    }

    private func refreshDiscoveryIdentitySnapshots() {
        excludedIdentifiersSnapshot = excludedIdentifiers()
        knownIdentifiersSnapshot = knownIdentifiers()
    }

    private func discoverOrScan(using central: CBCentralManager, generation: UInt64) {
        guard shouldRun,
              !systemSuspension.isSuspended,
              self.central === central,
              lifecycle == .scanning(generation),
              central.state == .poweredOn
        else { return }
        resetPeripheral()
        ignoredUnrelatedDiscoveryCount = 0
        refreshDiscoveryIdentitySnapshots()

        VoiceRemoteDiscovery.run(retrieveCachedTarget: { () -> CBPeripheral? in
            guard let identifier = targetIdentifier else {
                AppLogger.shared.write(
                    "BLE DISCOVERY operation_id=\(discoveryOperationID) generation=\(generation) source=target_identifier result=skipped reason=no_saved_target"
                )
                return nil
            }
            guard reconnectPolicy.shouldRetrieveCachedTarget(at: ProcessInfo.processInfo.systemUptime) else {
                AppLogger.shared.write(
                    "BLE DISCOVERY operation_id=\(discoveryOperationID) generation=\(generation) source=target_identifier result=skipped reason=cached_target_cooldown"
                )
                return nil
            }
            let saved = central.retrievePeripherals(withIdentifiers: [identifier]).first
            AppLogger.shared.write(
                "BLE DISCOVERY operation_id=\(discoveryOperationID) generation=\(generation) source=target_identifier result=\(saved == nil ? "empty" : "found")"
            )
            if saved != nil, !reconnectPolicy.allowsCachedTargetRetrieval {
                AppLogger.shared.write(
                    "BLE RECONNECT phase=probing reason=cached_target_cooldown_elapsed " +
                        "failure_count=\(reconnectPolicy.consecutiveFailureCount) " +
                        "cooldown_ms=\(Int(BluetoothReconnectPolicy.cachedTargetProbeInterval * 1_000))"
                )
            }
            return saved
        }, retrieveConnectedCandidates: {
            let connectedCandidates = central.retrieveConnectedPeripherals(withServices: [serviceUUID])
            AppLogger.shared.write(
                "BLE SYSTEM CONNECTED CANDIDATES operation_id=\(discoveryOperationID) generation=\(generation) count=\(connectedCandidates.count)"
            )
            let usableCandidates = connectedCandidates.filter {
                !excludedIdentifiersSnapshot.contains($0.identifier) && !rejectedIdentifiers.contains($0.identifier)
            }
            // 过滤不留痕时，`count=N` 会让人以为 N 台都进过准入判定；实际可能是 0 台。
            if usableCandidates.count != connectedCandidates.count {
                AppLogger.shared.write(
                    "BLE CANDIDATES FILTERED operation_id=\(discoveryOperationID) generation=\(generation) " +
                        "total=\(connectedCandidates.count) usable=\(usableCandidates.count)"
                )
            }
            return usableCandidates
        }, adopt: { candidate, source in
            let adopted = adopt(
                candidate,
                using: central,
                generation: generation,
                source: source.rawValue,
                advertisesVoiceService: true,
                advertisedName: nil,
                usesCachedTarget: source == .cachedTarget
            )
            AppLogger.shared.write(
                "BLE DISCOVERY operation_id=\(discoveryOperationID) generation=\(generation) source=\(source.rawValue) result=\(adopted ? "adopted" : "not_adopted")"
            )
            return adopted
        }, startScan: {
            guard BluetoothScanRecoveryPolicy.canStartScan(lifecycle: lifecycle, generation: generation) else {
                // 候选已被采纳但前置条件跳过，或状态已被别的路径推进：此时开扫描会让
                // `state` 与 `lifecycle` 分叉，只记录不执行。
                AppLogger.shared.write(
                    "BLE DISCOVERY operation_id=\(discoveryOperationID) generation=\(generation) " +
                        "source=scan result=superseded lifecycle=\(lifecycle.logName)"
                )
                return
            }
            state = .scanning
            central.scanForPeripherals(
                withServices: nil,
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
            )
            AppLogger.shared.write("BLE DISCOVERY operation_id=\(discoveryOperationID) generation=\(generation) source=scan result=started")
            AppLogger.shared.write("BLE SCANNING")
            startScanTimeout(generation: generation)
        })
    }

    /// 扫描窗口到期：结束本次 attempt，让退避策略继续排下一次重试。
    ///
    /// 广播扫描没有「找不到」回调：不设窗口时，一次没有命中的 attempt 会永远停在
    /// `.scanning`，`finishAttempt` 不再执行，连 `BLE RECONNECT scheduled` 都不会再出现。
    /// 现场日志（2026-10-11）里这种静默可以持续 16–75 分钟，直到用户手动点「立即重新连接」。
    private func startScanTimeout(generation: UInt64) {
        cancelScanTimeout()
        guard BluetoothScanRecoveryPolicy.shouldStartScanTimeout(
            hasSavedTarget: targetIdentifier != nil
        ) else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            BluetoothScanRecoveryPolicy.handleTimeout(
                lifecycle: self.lifecycle,
                generation: generation,
                shouldRun: self.shouldRun,
                isSystemSuspended: self.systemSuspension.isSuspended
            ) {
                AppLogger.shared.write(
                    "BLE SCAN TIMEOUT operation_id=\(self.discoveryOperationID) generation=\(generation) phase=timed_out "
                        + "result=retrying reason=scan_window_expired window_ms="
                        + "\(Int((BluetoothScanRecoveryPolicy.scanWindow * 1_000).rounded())) "
                        + "ignored_unrelated=\(self.ignoredUnrelatedDiscoveryCount)"
                )
                self.scheduleReconnect()
            }
        }
        scanTimeoutWorkItem = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + BluetoothScanRecoveryPolicy.scanWindow,
            execute: work
        )
    }

    private func cancelScanTimeout() {
        scanTimeoutWorkItem?.cancel()
        scanTimeoutWorkItem = nil
    }

    /// 三条发现路径——已保存标识、系统已连接设备、扫描广播——**必须共用这一份判定**。
    /// 分成三份写就会出现「某条路径漏掉/误收」这类只在特定配对状态下复现的缺陷。
    @discardableResult
    private func adopt(
        _ candidate: CBPeripheral,
        using central: CBCentralManager,
        generation: UInt64,
        source: String,
        advertisesVoiceService: Bool,
        advertisedName: String?,
        usesCachedTarget: Bool = false
    ) -> Bool {
        if targetIdentifier == nil,
           reconcileCandidateIdentifier?(candidate.identifier) == true {
            // HID 指纹已经证明这是已有档案的同一只物理设备。直接交给发现回调建立
            // 当前 identifier 的 bridge，不依赖随后可能过期的 knownIdentifiers 快照。
            guard let discoveredCandidate,
                  !excludedIdentifiersSnapshot.contains(candidate.identifier) else {
                return false
            }
            discoveredCandidate(candidate.identifier)
            return false
        }
        let decision = VoiceRemoteAdmission.decide(
            identifier: candidate.identifier,
            targetIdentifier: targetIdentifier,
            knownIdentifiers: knownIdentifiersSnapshot,
            advertisesVoiceService: advertisesVoiceService,
            name: candidate.name,
            advertisedName: advertisedName
        )
        switch decision {
        case .adoptSavedIdentity, .adoptRecognizedName:
            if let discoveredCandidate {
                guard !excludedIdentifiersSnapshot.contains(candidate.identifier) else { return false }
                discoveredCandidate(candidate.identifier)
                return false
            }
            // 只有真的发起连接才算「已采纳」。前置条件不满足时如实返回 false，
            // 否则 `VoiceRemoteDiscovery` 会认为本候选已处理而不再扫描（Issue #1041）。
            return connect(
                candidate,
                using: central,
                generation: generation,
                source: source,
                usesCachedTarget: usesCachedTarget
            )
        case .ignore:
            // `.ignore` 原本完全静默：候选被忽略与候选压根不存在在日志里长得一样，
            // 无法判断「系统已连接候选里为什么没有它」。只记原因，不记设备标识。
            AppLogger.shared.write(
                "BLE ADOPT IGNORED source=\(source) reason=" +
                    (targetIdentifier == nil ? "no_voice_service" : "identifier_mismatch")
            )
            return false
        case .rejectForeignProduct, .rejectUnrecognizedName, .rejectUnnamed:
            reject(candidate, reason: decision.logReason, source: source)
            return false
        }
    }

    /// 明确记录并拒绝一台设备，此后本桥不再尝试连接它。
    ///
    /// 必须是显式日志：设备名对不上、名字不认识、根本没拿到名字，这三种情况在没有原因字段的
    /// 日志里长得完全一样，无法二分「为什么这台遥控器没被接管」。
    private func reject(_ candidate: CBPeripheral, reason: String, source: String) {
        guard rejectedIdentifiers.insert(candidate.identifier).inserted else { return }
        AppLogger.shared.write(
            "BLE REJECTED reason=\(reason) source=\(source)"
        )
    }

    /// 发起连接，返回是否真的发出去了。
    ///
    /// 前置条件不满足时必须如实返回 `false` 并记录原因：旧实现静默 `return` 而让
    /// `adopt()` 继续返回 `true`，日志于是写成 `result=adopted` 却看不到 `BLE CONNECTING`，
    /// 「没发起连接」被报成「已采纳」（Issue #1041）。
    @discardableResult
    private func connect(
        _ candidate: CBPeripheral,
        using central: CBCentralManager,
        generation: UInt64,
        source: String,
        usesCachedTarget: Bool = false
    ) -> Bool {
        if let reason = BluetoothConnectGate.skipReason(
            shouldRun: shouldRun,
            isSystemSuspended: systemSuspension.isSuspended,
            isSameCentral: self.central === central,
            hasPeripheral: peripheral != nil,
            lifecycle: lifecycle,
            generation: generation
        ) {
            AppLogger.shared.write(
                "BLE CONNECT skipped operation_id=\(discoveryOperationID) source=\(source) reason=\(reason)"
            )
            return false
        }
        central.stopScan()
        cancelScanTimeout()
        peripheral = candidate
        currentAttemptUsesCachedTarget = usesCachedTarget
        let proxy = XiaomiPeripheralDelegateProxy(generation: generation, owner: self)
        peripheralDelegateProxy = proxy
        candidate.delegate = proxy
        lifecycle = .connecting(generation)
        state = .connecting
        startConnectionTimeout(generation: generation)
        central.connect(candidate, options: nil)
        AppLogger.shared.write("BLE CONNECTING operation_id=\(discoveryOperationID) source=\(source)")
        return true
    }

    private func resetPeripheral() {
        stopBatteryPolling(reason: "peripheral_reset")
        peripheral?.delegate = nil
        peripheral = nil
        peripheralDelegateProxy = nil
        requestedReconnectDelay = nil
        transmitCharacteristic = nil
        audioCharacteristic = nil
        controlCharacteristic = nil
        batteryCharacteristic = nil
        batteryStatusCharacteristic = nil
        batteryLevelNeedsPolling = false
        batteryStatusNeedsPolling = false
        hasObservedBatteryLevel = false
        lastObservedBatteryLevel = nil
        hasObservedPowerState = false
        lastObservedPowerState = nil
        subscribedUUIDs.removeAll()
        cancelScanTimeout()
        connectionTimeoutWorkItem?.cancel()
        connectionTimeoutWorkItem = nil
        initializationTimeoutWorkItem?.cancel()
        initializationTimeoutWorkItem = nil
        capabilitiesRequested = false
        capabilitiesConfirmed = false
        capabilities = Self.defaultCapabilities
        currentAttemptUsesCachedTarget = false
        resetSession()
    }

    private func isCurrent(_ candidate: CBPeripheral) -> Bool {
        guard let peripheral else { return false }
        return peripheral === candidate
    }

    private func currentGeneration() -> UInt64? {
        lifecycle.generation
    }

    private func startInitializationTimeout(generation: UInt64) {
        initializationTimeoutWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.shouldRun,
                  !self.systemSuspension.isSuspended,
                  self.currentGeneration() == generation,
                  self.lifecycle == .discovering(generation) ||
                    self.lifecycle == .awaitingCapabilities(generation)
            else { return }
            AppLogger.shared.write(
                "BLE INIT phase=failed stage=initialization_timeout result=failed " +
                    "reason=voice_service_timeout operation_id=\(self.discoveryOperationID) " +
                    "lifecycle=\(self.lifecycle.logName)"
            )
            self.failInitialization(LocalizedMessage("connection.error.voice_service_timeout"))
        }
        initializationTimeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    private func startConnectionTimeout(generation: UInt64) {
        connectionTimeoutWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.shouldRun,
                  !self.systemSuspension.isSuspended,
                  self.currentGeneration() == generation,
                  self.lifecycle == .connecting(generation)
            else { return }
            AppLogger.shared.write("BLE CONNECT TIMEOUT operation_id=\(self.discoveryOperationID)")
            self.state = .reconnecting
            if let central = self.central,
               let peripheral = self.peripheral,
               peripheral.state != .disconnected {
                central.cancelPeripheralConnection(peripheral)
            }
            let delay = self.nextAutomaticReconnectDelay(
                bypassCachedTarget: self.currentAttemptUsesCachedTarget
            )
            self.finishAttempt(reconnectAfter: delay)
        }
        connectionTimeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    private func resetSession() {
        audioDiagnostics?.discardPartial(bytes: accumulator.pending.count)
        audioDiagnostics?.stop(reason: "session_reset")
        lastVoiceStopReason = nil
        if streaming {
            streaming = false
            delegate?.bluetoothBridgeDidStopVoice(self)
        }
        microphoneOpened = false
        cancelledMicrophoneOpenAt = nil
        sessionID = 0
        accumulator.reset()
        pendingSync = nil
        decoder.reset()
    }

    private func scheduleReconnect(bypassCachedTarget: Bool = false) {
        guard shouldRun else { return }
        guard !systemSuspension.isSuspended else {
            systemSuspension.markConnectionCycleNeeded()
            reconnectWorkItem?.cancel()
            reconnectWorkItem = nil
            state = .reconnecting
            AppLogger.shared.write(
                "BLE RECONNECT deferred reason=system_suspended"
            )
            return
        }
        reconnectWorkItem?.cancel()
        state = .reconnecting
        let delay = nextAutomaticReconnectDelay(
            bypassCachedTarget: bypassCachedTarget || currentAttemptUsesCachedTarget
        )
        if let central, let peripheral, peripheral.state != .disconnected {
            requestedReconnectDelay = delay
            lifecycle = .disconnecting(lifecycle.generation ?? generationCounter)
            central.cancelPeripheralConnection(peripheral)
            return
        }
        finishAttempt(reconnectAfter: delay)
    }

    private func nextAutomaticReconnectDelay(bypassCachedTarget: Bool) -> TimeInterval? {
        guard let delay = recovery.retryDelay(at: ProcessInfo.processInfo.systemUptime) else {
            noteTerminalRecoveryOutcome()
            return nil
        }
        _ = reconnectPolicy.nextAutomaticDelay(
            bypassCachedTarget: bypassCachedTarget,
            jitterUnit: Double.random(in: 0 ... 1)
        )
        let cachedIdentifierBypassed = targetIdentifier != nil &&
            !reconnectPolicy.allowsCachedTargetRetrieval
        AppLogger.shared.write(
            "BLE RECONNECT scheduled operation_id=\(discoveryOperationID) failure_count=\(reconnectPolicy.consecutiveFailureCount) " +
                "delay_ms=\(Int((delay * 1_000).rounded())) " +
                "cached_identifier_bypassed=\(cachedIdentifierBypassed)"
        )
        if let trigger = recovery.activeTrigger, trigger.isAssisted {
            // This line announces the attempt that will run after the delay,
            // not the attempt that just failed.
            AppLogger.shared.write(
                "BLE RECOVERY_RETRY trigger=\(trigger.rawValue) " +
                    "attempt=\(recovery.attemptCount + 1) " +
                    "delay_ms=\(Int((delay * 1_000).rounded()))"
            )
        }
        return delay
    }

    private func reconnectDelayAfterFailure(bypassCachedTarget: Bool) -> TimeInterval? {
        guard shouldRun else { return nil }
        guard !systemSuspension.isSuspended else {
            systemSuspension.markConnectionCycleNeeded()
            return 0
        }
        return requestedReconnectDelay ?? nextAutomaticReconnectDelay(
            bypassCachedTarget: bypassCachedTarget
        )
    }

    private func finishAttempt(reconnectAfter delay: TimeInterval?) {
        let finishedGeneration = lifecycle.generation ?? generationCounter
        central?.stopScan()
        requestedReconnectDelay = nil
        resetPeripheral()

        guard shouldRun, let delay else {
            central?.delegate = nil
            central = nil
            centralGeneration = nil
            lifecycle = .stopped
            if shouldRun, targetIdentifier != nil, !recovery.isActive {
                recoveryDeadlineWorkItem?.cancel()
                recoveryDeadlineWorkItem = nil
                state = .failed(recovery.status.message)
                AppLogger.shared.write("BLE RECOVERY_WINDOW operation_id=\(recoveryOperationID) phase=completed result=\(recovery.status.rawValue) attempts=\(recovery.attemptCount)")
            }
            return
        }

        guard !systemSuspension.isSuspended else {
            systemSuspension.markConnectionCycleNeeded()
            lifecycle = .stopped
            state = .reconnecting
            AppLogger.shared.write(
                "BLE RECONNECT deferred reason=system_suspended"
            )
            return
        }

        state = .reconnecting
        lifecycle = .waitingReconnect(finishedGeneration)
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.shouldRun,
                  !self.systemSuspension.isSuspended,
                  self.lifecycle == .waitingReconnect(finishedGeneration)
            else { return }
            self.reconnectWorkItem = nil
            self.startFreshConnectionCycle()
        }
        reconnectWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// 提交一条 ATVV 命令，并如实返回它有没有真的交给系统。
    ///
    /// 旧实现只要 peripheral 与特征存在就返回 `true`，把「参数齐全」当成「命令已发出」。
    /// 语音麦克风的开关与续流都靠这个返回值判断，静默丢弃会让上层停在错误状态里。
    @discardableResult
    private func submit(_ data: Data) -> ATVVCommandSubmission {
        guard let peripheral, let transmitCharacteristic else { return .channelUnavailable }
        let type: CBCharacteristicWriteType = transmitCharacteristic.properties.contains(.writeWithoutResponse)
            ? .withoutResponse
            : .withResponse
        guard ATVVCommandTransmissionPolicy.canSubmit(
            writeType: type,
            canSendWithoutResponse: peripheral.canSendWriteWithoutResponse
        ) else {
            return .transmitQueueFull
        }
        peripheral.writeValue(data, for: transmitCharacteristic, type: type)
        return .written
    }

    private func closeMicrophoneIfNeeded() {
        _ = requestMicrophoneClose()
    }

    private func requestCapabilitiesIfPossible() {
        guard let generation = currentGeneration(),
              lifecycle.acceptsInitializationCallback(generation: generation)
        else { return }
        guard transmitCharacteristic != nil,
              let audioCharacteristic,
              let controlCharacteristic,
              subscribedUUIDs.contains(audioCharacteristic.uuid),
              subscribedUUIDs.contains(controlCharacteristic.uuid),
              let peripheral
        else { return }
        guard !capabilitiesRequested else { return }
        let capabilitiesSubmission = submit(ATVVProtocol.getCapabilitiesV10)
        // 写失败时保持可重试：订阅状态还有机会再次触发本函数；初始化超时仍是最终兜底。
        capabilitiesRequested = capabilitiesSubmission.isWritten
        lifecycle = .awaitingCapabilities(generation)
        state = .discovering
        AppLogger.shared.write(
            "ATVV CAPABILITIES requested written=\(capabilitiesSubmission.isWritten) "
                + "reason=\(capabilitiesSubmission.logToken)"
        )
    }

    private func updateBatteryPollingSchedule(generation: UInt64) {
        let needsPolling = batteryLevelNeedsPolling || batteryStatusNeedsPolling
        guard shouldRun, needsPolling else {
            stopBatteryPolling(reason: "notifications_active")
            return
        }
        guard batteryRefreshWorkItem == nil else { return }
        if !batteryPollingActive {
            batteryPollingActive = true
            AppLogger.shared.write(
                "BLE BATTERY polling_started interval_ms=" +
                    "\(Int((BluetoothBatteryPollingPolicy.interval * 1_000).rounded())) " +
                    "level=\(batteryLevelNeedsPolling) power=\(batteryStatusNeedsPolling)"
            )
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.batteryRefreshWorkItem = nil
            guard self.shouldRun,
                  !self.systemSuspension.isSuspended,
                  self.currentGeneration() == generation,
                  self.lifecycle.isReady,
                  let peripheral = self.peripheral,
                  peripheral.state == .connected
            else {
                self.stopBatteryPolling(reason: "connection_inactive")
                return
            }
            self.requestBatteryTelemetryRefresh(
                peripheral: peripheral,
                reason: "timer",
                pollingOnly: true
            )
            self.updateBatteryPollingSchedule(generation: generation)
        }
        batteryRefreshWorkItem = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + BluetoothBatteryPollingPolicy.interval,
            execute: work
        )
    }

    private func stopBatteryPolling(reason: String) {
        batteryRefreshWorkItem?.cancel()
        batteryRefreshWorkItem = nil
        guard batteryPollingActive else { return }
        batteryPollingActive = false
        AppLogger.shared.write("BLE BATTERY polling_stopped reason=\(reason)")
    }

    private func requestBatteryTelemetryRefresh(
        peripheral: CBPeripheral,
        reason: String,
        pollingOnly: Bool
    ) {
        var requested: [String] = []
        if let batteryCharacteristic,
           !pollingOnly || batteryLevelNeedsPolling {
            peripheral.readValue(for: batteryCharacteristic)
            requested.append("level")
        }
        if let batteryStatusCharacteristic,
           !pollingOnly || batteryStatusNeedsPolling {
            peripheral.readValue(for: batteryStatusCharacteristic)
            requested.append("power")
        }
        guard !requested.isEmpty else { return }
        AppLogger.shared.write(
            "BLE BATTERY refresh_requested reason=\(reason) " +
                "fields=\(requested.joined(separator: ","))"
        )
    }

    private func handleControl(_ data: Data) {
        let controlAt = ProcessInfo.processInfo.systemUptime
        let bytes = Array(data)
        guard let opcode = bytes.first,
              let generation = currentGeneration()
        else { return }

        switch opcode {
        case 0x0B:
            guard lifecycle.acceptsCapabilities(generation: generation) else {
                AppLogger.shared.write("ATVV CAPS ignored_stale_phase")
                return
            }
            guard let parsed = ATVVCapabilities.parse(data) else {
                AppLogger.shared.write(
                    "BLE INIT phase=failed stage=capabilities result=failed " +
                        "reason=invalid_voice_response operation_id=\(discoveryOperationID) " +
                        "bytes=\(data.count)"
                )
                failInitialization(LocalizedMessage("connection.error.invalid_voice_response"))
                return
            }
            capabilities = parsed
            AppLogger.shared.write(
                "ATVV CAPS version=\(parsed.version) codec=\(parsed.selectedCodec) frame=\(parsed.frameSize)"
            )
            if !ATVVProtocol.supportsAudio(sampleRate: parsed.sampleRate) {
                rejectUnsupportedAudio(LocalizedMessage("connection.error.unsupported_16khz_codec"))
                return
            }
            capabilitiesConfirmed = true
            initializationTimeoutWorkItem?.cancel()
            initializationTimeoutWorkItem = nil
            reconnectPolicy.reset()
            currentAttemptUsesCachedTarget = false
            if targetIdentifier != nil,
               !recovery.connected(at: ProcessInfo.processInfo.systemUptime) {
                endRecovery()
                return
            }
            wasReadyBeforeSuspension = false
            wakeRecoveryConsumed = false
            wakeRecoveryFailed = false
            lastScreenWakeRecoveryAt = nil
            recoveryInterruptedBySuspension = false
            recoveryDeadlineWorkItem?.cancel()
            recoveryDeadlineWorkItem = nil
            lifecycle = .ready(generation)
            if let peripheral {
                state = .ready(peripheral.name ?? "MI RC")
                AppLogger.shared.write("BLE READY operation_id=\(discoveryOperationID)")
                AppLogger.shared.write("BLE RECOVERY_WINDOW operation_id=\(recoveryOperationID) phase=completed result=ready attempts=\(recovery.attemptCount)")
            }
        case 0x08:
            guard requestMicrophoneOpen() else {
                AppLogger.shared.write("ATVV MIC_OPEN remote_request_ignored")
                return
            }
            AppLogger.shared.write("ATVV MIC_OPEN remote_request")
        case 0x04:
            guard ATVVSessionGate.canOpenMicrophone(
                phase: lifecycle,
                generation: generation,
                capabilitiesConfirmed: capabilitiesConfirmed,
                sampleRate: capabilities.sampleRate
            ) else {
                diagnosticForAudio().rejectStart(reason: "protocol_not_ready")
                AppLogger.shared.write("ATVV STREAM_START ignored_not_ready")
                return
            }
            if bytes.count >= 3 {
                let codec = bytes[2]
                capabilities = ATVVCapabilities(
                    version: capabilities.version,
                    codecs: capabilities.codecs,
                    interaction: bytes[1],
                    frameSize: capabilities.frameSize,
                    selectedCodec: codec,
                    sampleRate: codec == 0x02 ? 16_000 : 8_000
                )
            }
            guard ATVVProtocol.supportsAudio(sampleRate: capabilities.sampleRate) else {
                rejectUnsupportedAudio(LocalizedMessage("connection.error.unsupported_8khz_codec"))
                return
            }
            let receivedSessionID = bytes.count >= 4 ? bytes[3] : 0
            if ATVVSessionGate.shouldIgnoreStreamAfterCancelledOpen(
                cancelledAt: cancelledMicrophoneOpenAt
            ) {
                let cancelledCloseSubmission = submit(ATVVProtocol.microphoneClose(
                    version: capabilities.version,
                    sessionID: receivedSessionID
                ))
                diagnosticForAudio().rejectStart(reason: "cancelled_open")
                AppLogger.shared.write(
                    "ATVV STREAM_START ignored_cancelled session=\(receivedSessionID) "
                        + "close=\(cancelledCloseSubmission.logToken)"
                )
                return
            }
            cancelledMicrophoneOpenAt = nil
            sessionID = receivedSessionID
            startStreaming()
            audioDiagnostics?.control(.start, at: controlAt)
        case 0x00:
            guard lifecycle.acceptsProtocolData(generation: generation) else { return }
            audioDiagnostics?.control(.stop, at: controlAt)
            stopStreaming(reason: Self.voiceStopReason(for: bytes))
        case 0x0A:
            guard lifecycle.acceptsProtocolData(generation: generation) else { return }
            guard bytes.count >= 7 else { return }
            audioDiagnostics?.control(.sync, at: controlAt)
            let predictorBits = UInt16(bytes[4]) << 8 | UInt16(bytes[5])
            let predictor = Int(Int16(bitPattern: predictorBits))
            pendingSync = (predictor, Int(bytes[6]))
            let partialFrameBytes = accumulator.pending.count
            if partialFrameBytes > 0 {
                AppLogger.shared.write(
                    "ATVV FRAME discarded session=\(sessionID) reason=sync " +
                        "partial_frame_bytes=\(partialFrameBytes)"
                )
            }
            audioDiagnostics?.discardPartial(bytes: partialFrameBytes)
            accumulator.reset()
        default:
            break
        }
    }

    private func startStreaming(implicit: Bool = false) {
        let previous = audioDiagnostics
        if audioDiagnostics?.hasStopped == true { audioDiagnostics = nil }
        let diagnostic = diagnosticForAudio()
        if let previous, previous !== diagnostic { diagnostic.precededBy(previous) }
        diagnostic.configure(generation: currentGeneration() ?? 0, version: capabilities.version,
                             codec: capabilities.selectedCodec, frameBytes: capabilities.frameSize,
                             sampleRate: capabilities.sampleRate)
        diagnostic.start(
            frameSamples: capabilities.frameSize * 2,
            origin: implicit ? "implicit_audio" : (microphoneOpened ? "host_requested" : "remote_initiated")
        )
        let partialFrameBytes = accumulator.pending.count
        if partialFrameBytes > 0 {
            AppLogger.shared.write(
                "ATVV FRAME discarded session=\(sessionID) reason=stream_start " +
                    "streaming_before=\(streaming) partial_frame_bytes=\(partialFrameBytes)"
            )
        }
        audioDiagnostics?.discardPartial(bytes: partialFrameBytes)
        accumulator.reset()
        pendingSync = nil
        decoder.reset()
        lastStopAt = nil
        guard !streaming else { return }
        streaming = true
        delegate?.bluetoothBridgeDidStartVoice(self)
        AppLogger.shared.write("ATVV STREAM START session=\(sessionID)")
    }

    private func stopStreaming(reason: BluetoothVoiceStopReason = .remoteRelease) {
        guard streaming else { return }
        lastVoiceStopReason = reason
        streaming = false
        audioDiagnostics?.stop(reason: "remote_stop")
        microphoneOpened = false
        let partialFrameBytes = accumulator.pending.count
        audioDiagnostics?.discardPartial(bytes: partialFrameBytes)
        accumulator.reset()
        pendingSync = nil
        lastStopAt = Date()
        AppLogger.shared.write(
            "ATVV STREAM STOP session=\(sessionID) reason=\(reason.rawValue) " +
                "partial_frame_bytes=\(partialFrameBytes)"
        )
        delegate?.bluetoothBridgeDidStopVoice(self)
    }

    static func voiceStopReason(for bytes: [UInt8]) -> BluetoothVoiceStopReason {
        guard bytes.count >= 2 else { return .remoteRelease }
        return bytes[1] == 0x08 ? .remoteTimeout : .remoteRelease
    }

    private func handleAudio(_ data: Data) {
        guard let generation = currentGeneration(),
              ATVVSessionGate.canOpenMicrophone(
                phase: lifecycle,
                generation: generation,
                capabilitiesConfirmed: capabilitiesConfirmed,
                sampleRate: capabilities.sampleRate
              )
        else {
            audioDiagnostics?.reject(.notReady)
            return
        }
        if ATVVSessionGate.shouldIgnoreStreamAfterCancelledOpen(
            cancelledAt: cancelledMicrophoneOpenAt
        ) {
            audioDiagnostics?.reject(.cancelledOpen)
            return
        }
        cancelledMicrophoneOpenAt = nil
        if !streaming {
            let receivedAt = Date()
            if let lastStopAt, receivedAt.timeIntervalSince(lastStopAt) < 0.3 {
                audioDiagnostics?.reject(.afterStop)
                return
            }
            startStreaming(implicit: true)
            AppLogger.shared.write("ATVV STREAM implicit_audio_race")
        }

        audioDiagnostics?.accept(bytes: data.count)
        let frames = accumulator.append(data, frameSize: capabilities.frameSize)
        for frame in frames {
            if let pendingSync {
                decoder.reset(
                    predictor: pendingSync.predictor,
                    stepIndex: pendingSync.stepIndex
                )
                self.pendingSync = nil
            }
            let decoded = decoder.decode(frame)
            // 用户音量统一在 VirtualAudioOutput 写缓冲时应用，这里保留平滑与安全限幅即可，
            // 否则蓝牙链路会被放大两次，音量含义也会和其它遥控器不一致。
            let samples = PCMPostprocessor.process(decoded, gainDB: 0)
            audioDiagnostics?.decoded(bytes: frame.count, samples: samples.count)
            delegate?.bluetoothBridge(self, didDecode: samples)
        }
    }

    private func rejectUnsupportedAudio(_ message: LocalizedMessage) {
        diagnosticForAudio().rejectStart(reason: "unsupported_audio")
        state = .failed(message)
        closeMicrophoneIfNeeded()
        if streaming {
            stopStreaming()
        } else {
            accumulator.reset()
            pendingSync = nil
            decoder.reset()
        }
        scheduleReconnect(bypassCachedTarget: true)
    }

    private func failInitialization(_ message: LocalizedMessage) {
        state = .failed(message)
        accumulator.reset()
        pendingSync = nil
        decoder.reset()
        scheduleReconnect(bypassCachedTarget: true)
    }
}

extension XiaomiBluetoothBridge: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard self.central === central, let generation = centralGeneration else { return }
        AppLogger.shared.write(
            "BLE CENTRAL state=\(central.state.rawValue) " +
                "lifecycle=\(String(describing: lifecycle)) " +
                "generation=\(generation)"
        )
        switch central.state {
        case .poweredOn:
            if targetIdentifier == nil, discoveryWindowStartedAt == nil {
                state = .failed(LocalizedMessage("connection.history.status.waiting"))
                refreshDiscovery()
                return
            }
            applyCentralRecovery(
                .poweredOn,
                central: central,
                generation: generation
            )
        case .poweredOff:
            applyCentralRecovery(
                .poweredOff,
                central: central,
                generation: generation
            )
            resetPeripheral()
            state = .bluetoothUnavailable(LocalizedMessage("bluetooth.status.off"))
        case .unauthorized:
            applyCentralRecovery(
                .unauthorized,
                central: central,
                generation: generation
            )
            resetSession()
            state = .bluetoothUnavailable(LocalizedMessage("bluetooth.status.permission_denied"))
        case .unsupported:
            applyCentralRecovery(
                .unsupported,
                central: central,
                generation: generation
            )
            state = .bluetoothUnavailable(LocalizedMessage("bluetooth.status.unsupported"))
        case .resetting:
            applyCentralRecovery(
                .resetting,
                central: central,
                generation: generation
            )
            resetPeripheral()
            state = .bluetoothUnavailable(LocalizedMessage("bluetooth.status.resetting"))
        case .unknown:
            state = .bluetoothUnavailable(LocalizedMessage("bluetooth.status.initializing"))
        @unknown default:
            state = .bluetoothUnavailable(LocalizedMessage("bluetooth.status.unavailable"))
        }
    }

    private func applyCentralRecovery(
        _ event: BluetoothCentralRecoveryEvent,
        central: CBCentralManager,
        generation: UInt64
    ) {
        if (event == .poweredOff || event == .resetting), recovery.status == .ready {
            recovery.interrupted(suspended: systemSuspension.isSuspended, at: ProcessInfo.processInfo.systemUptime)
            if recovery.isActive { armRecoveryDeadline() }
        }
        let transition = BluetoothCentralRecoveryPolicy.transition(
            from: lifecycle,
            generation: generation,
            event: event,
            shouldRun: shouldRun,
            isDiscoveryObserver: targetIdentifier == nil
        )
        if transition.shouldCancelScheduledReconnect {
            reconnectWorkItem?.cancel()
            reconnectWorkItem = nil
        }
        lifecycle = transition.phase
        if transition.shouldReleaseCentral {
            if shouldRun, targetIdentifier != nil {
                recovery.interrupted(suspended: false, at: ProcessInfo.processInfo.systemUptime)
                recovery.finish(at: ProcessInfo.processInfo.systemUptime)
                noteTerminalRecoveryOutcome()
                recoveryDeadlineWorkItem?.cancel()
                recoveryDeadlineWorkItem = nil
                AppLogger.shared.write("BLE RECOVERY_WINDOW operation_id=\(recoveryOperationID) phase=completed result=blocked")
            }
            resetPeripheral()
            central.stopScan()
            central.delegate = nil
            self.central = nil
            centralGeneration = nil
            lifecycle = .stopped
            return
        }
        guard !systemSuspension.isSuspended else {
            if transition.shouldStartFreshConnectionCycle || transition.shouldDiscover {
                systemSuspension.markConnectionCycleNeeded()
            }
            central.stopScan()
            return
        }
        if transition.shouldStartFreshConnectionCycle {
            startFreshConnectionCycle()
            return
        }
        if transition.shouldDiscover {
            discoverOrScan(using: central, generation: generation)
        }
    }

    private func startFreshConnectionCycle() {
        guard !systemSuspension.isSuspended else {
            systemSuspension.markConnectionCycleNeeded()
            central?.stopScan()
            return
        }
        central?.stopScan()
        central?.delegate = nil
        central = nil
        centralGeneration = nil
        lifecycle = .stopped
        beginConnectionCycle()
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        guard !systemSuspension.isSuspended, self.central === central else { return }
        let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let serviceMatch = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?
            .contains(serviceUUID) == true
        guard let generation = centralGeneration,
              lifecycle == .scanning(generation),
              self.peripheral == nil,
              !excludedIdentifiersSnapshot.contains(peripheral.identifier),
              !rejectedIdentifiers.contains(peripheral.identifier)
        else { return }
        guard BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: peripheral.identifier,
            targetIdentifier: targetIdentifier,
            knownIdentifiers: knownIdentifiersSnapshot,
            advertisesVoiceService: serviceMatch,
            advertisedName: advertisedName,
            peripheralName: peripheral.name
        ) else {
            // #1159 的扫描过滤会先丢掉没有名称、没有语音服务且不在已知集合里的广播。
            // 重新配对后当前 identifier 恰好可能符合这种形态，所以被过滤前再用 HID
            // 指纹给已有档案一次机会；命中后直接走当前 identifier 的发现回调。
            if targetIdentifier == nil,
               reconcileCandidateIdentifier?(peripheral.identifier) == true {
                if let discoveredCandidate,
                   !excludedIdentifiersSnapshot.contains(peripheral.identifier) {
                    discoveredCandidate(peripheral.identifier)
                }
                return
            }
            ignoredUnrelatedDiscoveryCount &+= 1
            return
        }
        adopt(
            peripheral,
            using: central,
            generation: generation,
            source: "scan",
            advertisesVoiceService: serviceMatch,
            advertisedName: advertisedName
        )
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard self.central === central else { return }
        guard shouldRun else {
            central.cancelPeripheralConnection(peripheral)
            return
        }
        // 最后一道闸：无论从哪条路径连上来的，只要名字说明它是别的产品就立刻断开。
        // 前面几处判定可能因为「当时拿不到名字」而放行，这一层保证不会真的接管它。
        if ForeignVoiceRemoteProduct.isRejected(name: peripheral.name) {
            reject(peripheral, reason: "foreign_product", source: "did_connect")
            central.cancelPeripheralConnection(peripheral)
            return
        }
        guard isCurrent(peripheral),
              let generation = centralGeneration,
              lifecycle.acceptsDidConnect(generation: generation)
        else { return }
        guard !systemSuspension.isSuspended else {
            systemSuspension.markConnectionCycleNeeded()
            lifecycle = .disconnecting(generation)
            central.cancelPeripheralConnection(peripheral)
            AppLogger.shared.write("BLE CONNECT deferred reason=system_suspended")
            return
        }
        connectionTimeoutWorkItem?.cancel()
        connectionTimeoutWorkItem = nil
        lifecycle = .discovering(generation)
        state = .discovering
        startInitializationTimeout(generation: generation)
        peripheral.discoverServices([
            serviceUUID,
            batteryServiceUUID,
            deviceInformationServiceUUID,
        ])
        AppLogger.shared.write("BLE CONNECTED operation_id=\(discoveryOperationID)")
    }

    func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        guard self.central === central,
              isCurrent(peripheral),
              let generation = centralGeneration,
              lifecycle.acceptsDidFailToConnect(generation: generation)
        else { return }
        AppLogger.shared.write(
            "BLE CONNECT FAILED operation_id=\(discoveryOperationID) " + AppLogger.optionalErrorFields(error)
        )
        let delay = reconnectDelayAfterFailure(
            bypassCachedTarget: currentAttemptUsesCachedTarget
        )
        finishAttempt(reconnectAfter: delay)
        if !shouldRun { state = .stopped }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        guard self.central === central,
              isCurrent(peripheral),
              let generation = centralGeneration,
              lifecycle.acceptsDisconnect(generation: generation)
        else { return }
        handleDisconnect(error: error)
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        timestamp: CFAbsoluteTime,
        isReconnecting: Bool,
        error: Error?
    ) {
        guard self.central === central,
              isCurrent(peripheral),
              let generation = centralGeneration,
              lifecycle.acceptsDisconnect(generation: generation)
        else { return }
        handleDisconnect(error: error)
    }

    private func handleDisconnect(error: Error?) {
        if lifecycle.isReady, shouldRun {
            recovery.interrupted(suspended: systemSuspension.isSuspended, at: ProcessInfo.processInfo.systemUptime)
            if recovery.isActive { armRecoveryDeadline() }
            // A device that was actually online gets the first recovery attempt immediately.
            requestedReconnectDelay = 0
        }
        let shouldBypassCachedTarget: Bool
        switch lifecycle {
        case .connecting, .discovering, .awaitingCapabilities:
            shouldBypassCachedTarget = true
        default:
            shouldBypassCachedTarget = false
        }
        AppLogger.shared.write(
            "BLE DISCONNECTED operation_id=\(discoveryOperationID) phase=\(lifecycle) " + AppLogger.optionalErrorFields(error)
        )
        let delay = reconnectDelayAfterFailure(
            bypassCachedTarget: shouldBypassCachedTarget || currentAttemptUsesCachedTarget
        )
        finishAttempt(reconnectAfter: delay)
        if !shouldRun { state = .stopped }
    }
}

extension XiaomiBluetoothBridge {
    fileprivate func handleDiscoveredServices(
        peripheral: CBPeripheral,
        generation: UInt64,
        error: Error?
    ) {
        guard shouldRun,
              !systemSuspension.isSuspended,
              isCurrent(peripheral),
              currentGeneration() == generation,
              lifecycle.acceptsInitializationCallback(generation: generation)
        else { return }
        if let error {
            AppLogger.shared.write(
                "BLE INIT phase=failed stage=service_discovery result=failed " +
                    "reason=voice_service_discovery_failed operation_id=\(discoveryOperationID) " +
                    AppLogger.errorFields(error)
            )
            state = .failed(
                LocalizedMessage(
                    "connection.error.voice_service_discovery_failed",
                    arguments: [error.localizedDescription]
                )
            )
            scheduleReconnect(bypassCachedTarget: true)
            return
        }
        let discoveredServices = peripheral.services ?? []
        guard let service = discoveredServices.first(where: { $0.uuid == serviceUUID }) else {
            AppLogger.shared.write(
                "BLE INIT phase=failed stage=service_discovery result=failed " +
                    "reason=voice_service_missing operation_id=\(discoveryOperationID) " +
                    "service_count=\(discoveredServices.count)"
            )
            state = .failed(LocalizedMessage("connection.error.voice_service_missing"))
            scheduleReconnect(bypassCachedTarget: true)
            return
        }
        AppLogger.shared.write(
            "BLE INIT phase=completed stage=service_discovery result=completed " +
                "reason=services_discovered operation_id=\(discoveryOperationID) " +
                "service_count=\(discoveredServices.count) " +
                "battery_service=\(discoveredServices.contains { $0.uuid == batteryServiceUUID }) " +
                "device_information_service=\(discoveredServices.contains { $0.uuid == deviceInformationServiceUUID })"
        )
        peripheral.discoverCharacteristics(
            [transmitUUID, audioUUID, controlUUID],
            for: service
        )
        if let batteryService = peripheral.services?.first(where: { $0.uuid == batteryServiceUUID }) {
            peripheral.discoverCharacteristics(
                [batteryLevelUUID, batteryLevelStatusUUID],
                for: batteryService
            )
        }
        if let deviceInformationService = peripheral.services?.first(where: {
            $0.uuid == deviceInformationServiceUUID
        }) {
            peripheral.discoverCharacteristics([modelNumberUUID], for: deviceInformationService)
        }
    }

    fileprivate func handleDiscoveredCharacteristics(
        peripheral: CBPeripheral,
        generation: UInt64,
        service: CBService,
        error: Error?
    ) {
        let isOptionalService = service.uuid == batteryServiceUUID ||
            service.uuid == deviceInformationServiceUUID
        guard shouldRun,
              (!systemSuspension.isSuspended || lifecycle.isReady),
              isCurrent(peripheral),
              currentGeneration() == generation,
              isOptionalService
                ? lifecycle.acceptsNotificationUpdate(generation: generation)
                : lifecycle.acceptsInitializationCallback(generation: generation)
        else { return }
        if service.uuid == batteryServiceUUID {
            if let error {
                AppLogger.shared.write(
                    "BLE BATTERY characteristic_discovery_failed " +
                        AppLogger.errorFields(error)
                )
                delegate?.bluetoothBridge(self, didUpdateBatteryLevel: nil)
                delegate?.bluetoothBridge(self, didUpdatePowerState: nil)
                return
            }
            guard let characteristics = service.characteristics else {
                delegate?.bluetoothBridge(self, didUpdateBatteryLevel: nil)
                delegate?.bluetoothBridge(self, didUpdatePowerState: nil)
                return
            }
            if let characteristic = characteristics.first(where: { $0.uuid == batteryLevelUUID }) {
                batteryCharacteristic = characteristic
                peripheral.readValue(for: characteristic)
                let supportsNotifications = characteristic.properties.contains(.notify) ||
                    characteristic.properties.contains(.indicate)
                batteryLevelNeedsPolling = BluetoothBatteryPollingPolicy.shouldPoll(
                    supportsNotifications: supportsNotifications,
                    isNotifying: characteristic.isNotifying
                )
                if supportsNotifications {
                    peripheral.setNotifyValue(true, for: characteristic)
                }
            } else {
                delegate?.bluetoothBridge(self, didUpdateBatteryLevel: nil)
            }
            if let characteristic = characteristics.first(where: { $0.uuid == batteryLevelStatusUUID }) {
                batteryStatusCharacteristic = characteristic
                peripheral.readValue(for: characteristic)
                let supportsNotifications = characteristic.properties.contains(.notify) ||
                    characteristic.properties.contains(.indicate)
                batteryStatusNeedsPolling = BluetoothBatteryPollingPolicy.shouldPoll(
                    supportsNotifications: supportsNotifications,
                    isNotifying: characteristic.isNotifying
                )
                if supportsNotifications {
                    peripheral.setNotifyValue(true, for: characteristic)
                }
            } else {
                delegate?.bluetoothBridge(self, didUpdatePowerState: nil)
            }
            updateBatteryPollingSchedule(generation: generation)
            return
        }
        if service.uuid == deviceInformationServiceUUID {
            if let error {
                AppLogger.shared.write(
                    "BLE MODEL characteristic_discovery_failed " +
                        AppLogger.errorFields(error)
                )
                return
            }
            guard let characteristic = service.characteristics?.first(where: { $0.uuid == modelNumberUUID }) else {
                return
            }
            peripheral.readValue(for: characteristic)
            return
        }
        if let error {
            AppLogger.shared.write(
                "BLE INIT phase=failed stage=characteristic_discovery result=failed " +
                    "reason=voice_channel_discovery_failed operation_id=\(discoveryOperationID) " +
                    AppLogger.errorFields(error)
            )
            state = .failed(
                LocalizedMessage(
                    "connection.error.voice_channel_discovery_failed",
                    arguments: [error.localizedDescription]
                )
            )
            scheduleReconnect(bypassCachedTarget: true)
            return
        }
        let discoveredCharacteristics = service.characteristics ?? []
        for characteristic in discoveredCharacteristics {
            switch characteristic.uuid {
            case transmitUUID:
                transmitCharacteristic = characteristic
            case audioUUID:
                audioCharacteristic = characteristic
                peripheral.setNotifyValue(true, for: characteristic)
            case controlUUID:
                controlCharacteristic = characteristic
                peripheral.setNotifyValue(true, for: characteristic)
            default:
                continue
            }
        }
        guard transmitCharacteristic != nil,
              audioCharacteristic != nil,
              controlCharacteristic != nil
        else {
            AppLogger.shared.write(
                "BLE INIT phase=failed stage=characteristic_discovery result=failed " +
                    "reason=voice_channel_incomplete operation_id=\(discoveryOperationID) " +
                    "characteristic_count=\(discoveredCharacteristics.count) " +
                    "transmit=\(transmitCharacteristic != nil) " +
                    "audio=\(audioCharacteristic != nil) " +
                    "control=\(controlCharacteristic != nil)"
            )
            state = .failed(LocalizedMessage("connection.error.voice_channel_incomplete"))
            scheduleReconnect(bypassCachedTarget: true)
            return
        }
        AppLogger.shared.write(
            "BLE INIT phase=completed stage=characteristic_discovery result=completed " +
                "reason=voice_channel_ready operation_id=\(discoveryOperationID) " +
                "characteristic_count=\(discoveredCharacteristics.count)"
        )
        requestCapabilitiesIfPossible()
    }

    fileprivate func handleNotificationState(
        peripheral: CBPeripheral,
        generation: UInt64,
        characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard shouldRun,
              (!systemSuspension.isSuspended || lifecycle.isReady),
              isCurrent(peripheral),
              currentGeneration() == generation,
              lifecycle.acceptsNotificationUpdate(generation: generation)
        else { return }
        let isOptionalCharacteristic = characteristic.uuid == batteryLevelUUID ||
            characteristic.uuid == batteryLevelStatusUUID
        if isOptionalCharacteristic {
            let supportsNotifications = characteristic.properties.contains(.notify) ||
                characteristic.properties.contains(.indicate)
            let needsPolling = BluetoothBatteryPollingPolicy.shouldPoll(
                supportsNotifications: supportsNotifications,
                isNotifying: error == nil && characteristic.isNotifying
            )
            if characteristic.uuid == batteryLevelUUID {
                batteryLevelNeedsPolling = needsPolling
            } else {
                batteryStatusNeedsPolling = needsPolling
            }
            if let error {
                AppLogger.shared.write(
                    "BLE BATTERY notification_failed uuid=\(characteristic.uuid.uuidString) " +
                        AppLogger.errorFields(error)
                )
            }
            updateBatteryPollingSchedule(generation: generation)
            return
        }
        let role = characteristic.uuid == audioUUID ? "audio"
            : characteristic.uuid == controlUUID ? "control" : "other"
        if let error {
            AppLogger.shared.write(
                "BLE INIT phase=failed stage=notification_subscription result=failed " +
                    "reason=voice_channel_subscription_failed operation_id=\(discoveryOperationID) " +
                    "role=\(role) " +
                    AppLogger.errorFields(error)
            )
            state = .failed(
                LocalizedMessage(
                    "connection.error.voice_channel_subscription_failed",
                    arguments: [error.localizedDescription]
                )
            )
            scheduleReconnect(bypassCachedTarget: true)
            return
        }
        guard characteristic.uuid == audioUUID || characteristic.uuid == controlUUID else {
            return
        }
        guard characteristic.isNotifying else {
            subscribedUUIDs.remove(characteristic.uuid)
            AppLogger.shared.write(
                "BLE INIT phase=failed stage=notification_subscription result=failed " +
                    "reason=voice_channel_subscription_inactive operation_id=\(discoveryOperationID) " +
                    "role=\(role)"
            )
            failInitialization(LocalizedMessage("connection.error.voice_channel_subscription_inactive"))
            return
        }
        subscribedUUIDs.insert(characteristic.uuid)
        AppLogger.shared.write(
            "BLE INIT phase=completed stage=notification_subscription result=completed " +
                "reason=notification_subscribed operation_id=\(discoveryOperationID) " +
                "role=\(role) subscribed_count=\(subscribedUUIDs.count)"
        )
        requestCapabilitiesIfPossible()
    }

    fileprivate func handleCharacteristicValue(
        peripheral: CBPeripheral,
        generation: UInt64,
        characteristic: CBCharacteristic,
        error: Error?
    ) {
        let callbackAt = ProcessInfo.processInfo.systemUptime
        let diagnostic = characteristic.uuid == audioUUID ? diagnosticForAudio() : nil
        diagnostic?.receive(
            bytes: error == nil ? (characteristic.value?.count ?? 0) : 0,
            frameSize: capabilities.frameSize,
            at: callbackAt
        )
        defer { diagnostic?.handlerFinished(since: callbackAt) }
        guard shouldRun,
              isCurrent(peripheral),
              currentGeneration() == generation
        else {
            diagnostic?.reject(!shouldRun ? .stopped : (isCurrent(peripheral) ? .staleGeneration : .stalePeripheral))
            return
        }
        if let error {
            diagnostic?.reject(.callbackError, errorFields: AppLogger.errorFields(error))
            if characteristic.uuid == batteryLevelUUID {
                AppLogger.shared.write(
                    "BLE BATTERY read_failed " + AppLogger.errorFields(error)
                )
                hasObservedBatteryLevel = false
                lastObservedBatteryLevel = nil
                delegate?.bluetoothBridge(self, didUpdateBatteryLevel: nil)
            } else if characteristic.uuid == batteryLevelStatusUUID {
                AppLogger.shared.write(
                    "BLE POWER read_failed " + AppLogger.errorFields(error)
                )
                hasObservedPowerState = false
                lastObservedPowerState = nil
                delegate?.bluetoothBridge(self, didUpdatePowerState: nil)
            } else if characteristic.uuid == modelNumberUUID {
                AppLogger.shared.write(
                    "BLE MODEL read_failed " + AppLogger.errorFields(error)
                )
            }
            return
        }
        guard let data = characteristic.value else {
            diagnostic?.reject(.missingValue)
            return
        }
        if characteristic.uuid == batteryLevelUUID {
            let level = data.first.map(Int.init)
            guard !hasObservedBatteryLevel || lastObservedBatteryLevel != level else { return }
            hasObservedBatteryLevel = true
            lastObservedBatteryLevel = level
            AppLogger.shared.write("BLE BATTERY level=\(level.map(String.init) ?? "unknown")")
            delegate?.bluetoothBridge(self, didUpdateBatteryLevel: level)
            return
        }
        if characteristic.uuid == batteryLevelStatusUUID {
            let powerState = RemotePowerState.decodeBatteryLevelStatus(data)
            guard !hasObservedPowerState || lastObservedPowerState != powerState else { return }
            hasObservedPowerState = true
            lastObservedPowerState = powerState
            AppLogger.shared.write(
                "BLE POWER state=\(powerState?.logValue ?? "unavailable")"
            )
            delegate?.bluetoothBridge(self, didUpdatePowerState: powerState)
            return
        }
        if characteristic.uuid == modelNumberUUID {
            guard let modelNumber = String(data: data, encoding: .utf8) else {
                AppLogger.shared.write("BLE MODEL unreadable")
                return
            }
            let normalizedModelNumber = modelNumber.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if normalizedModelNumber.contains("ARN9") {
                // ARN9 firmware encodes ADPCM low-nibble-first; flipping the
                // default high-first order is required for intelligible audio.
                decoder.lowNibbleFirst = true
                AppLogger.shared.write("BLE MODEL ARN9 adpcm=low-nibble-first")
            }
            guard let model = XiaomiRemoteModel.identified(by: modelNumber) else {
                AppLogger.shared.write("BLE MODEL unrecognized modelNumber=\(normalizedModelNumber)")
                return
            }
            // 原始型号串必须一起记：广播名与型号**不是**一一对应（本机这台广播名是
            // 「小米蓝牙语音遥控器」，DIS 报的却是 RC003），只有原始串能支撑型号目录。
            AppLogger.shared.write(
                "BLE MODEL identified=\(model.rawValue) modelNumber=\(normalizedModelNumber)"
            )
            delegate?.bluetoothBridge(self, didIdentifyRemoteModel: model)
            return
        }
        if characteristic.uuid == controlUUID {
            guard lifecycle.acceptsCapabilities(generation: generation) ||
                    lifecycle.acceptsProtocolData(generation: generation)
            else { return }
            handleControl(data)
        } else if characteristic.uuid == audioUUID {
            guard lifecycle.acceptsProtocolData(generation: generation) else {
                diagnostic?.reject(.lifecycle)
                return
            }
            handleAudio(data)
        }
    }
}
