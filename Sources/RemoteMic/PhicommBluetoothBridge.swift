import CoreBluetooth
import Foundation

/// 斐讯语音会话的结束方式，与跨硬件音频合同一一对应：
/// 正常松键必须等尾包自然排空后以 `normal` 结束；断连、超时、桥停止等
/// 一律 `forced` 并带原因与已接受样本数，不得把异常丢失记成正常完成。
enum PhicommVoiceCompletion: Equatable {
    case normal(samples: Int)
    case forced(reason: String, interruptedSamples: Int)

    var isNormal: Bool {
        if case .normal = self { return true }
        return false
    }

    var logToken: String {
        switch self {
        case .normal: return "normal"
        case .forced(let reason, _): return "forced.\(reason)"
        }
    }
}

protocol PhicommBluetoothBridgeDelegate: AnyObject {
    func phicommBridge(_ bridge: PhicommBluetoothBridge, didChange state: BluetoothBridgeState)
    func phicommBridge(_ bridge: PhicommBluetoothBridge, didDiscoverCandidate identifier: UUID, name: String?)
    func phicommBridge(_ bridge: PhicommBluetoothBridge, didIdentify name: String?)
    func phicommBridgeDidStartVoice(_ bridge: PhicommBluetoothBridge, generation: UInt64)
    func phicommBridge(_ bridge: PhicommBluetoothBridge, didDecode samples: [Int16], generation: UInt64)
    func phicommBridgeDidStopVoice(_ bridge: PhicommBluetoothBridge, generation: UInt64, completion: PhicommVoiceCompletion)
    func phicommBridge(_ bridge: PhicommBluetoothBridge, didUpdateBatteryLevel level: Int?)
    func phicommBridgeDeviceNameDidChange(_ bridge: PhicommBluetoothBridge)
}

private final class PhicommPeripheralDelegateProxy: NSObject, CBPeripheralDelegate {
    weak var owner: PhicommBluetoothBridge?

    func peripheralDidUpdateName(_ peripheral: CBPeripheral) {
        owner?.handleNameUpdate(peripheral: peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        owner?.handleDiscoveredServices(peripheral: peripheral, error: error)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        owner?.handleDiscoveredCharacteristics(peripheral: peripheral, service: service, error: error)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        owner?.handleNotificationState(peripheral: peripheral, characteristic: characteristic, error: error)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        owner?.handleCharacteristicValue(peripheral: peripheral, characteristic: characteristic, error: error)
    }
}

/// 斐讯 T1/N1 原装遥控器的 BLE 语音桥（Realtek 私有服务 `1920`）。
///
/// 与小米 ATVV 桥是两条独立链路：斐讯遥控器**自主推流**，宿主不发送任何
/// 开麦/保活命令，`2B01` 的写入语义未经真机验证，一期绝不臆造握手。
/// 识别只认广播名、PnP `0x005D/0x0001` 与语音服务三类证据（DIS 串是模板占位
/// 值，不可用）；日志只记稳定原因码、计数与 generation，不记地址/序列号。
final class PhicommBluetoothBridge: NSObject {
    private weak var delegate: PhicommBluetoothBridgeDelegate?
    private let targetIdentifier: UUID?
    private let excludedIdentifiers: () -> Set<UUID>

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var peripheralDelegateProxy: PhicommPeripheralDelegateProxy?
    private var voiceCharacteristic: CBCharacteristic?
    private var batteryCharacteristic: CBCharacteristic?

    private var shouldRun = false
    private var identified = false
    private var reconnectPolicy = BluetoothReconnectPolicy()
    private var reconnectWorkItem: DispatchWorkItem?
    private var drainWorkItem: DispatchWorkItem?
    private var watchdogWorkItem: DispatchWorkItem?
    private var reportedCandidates = Set<UUID>()

    private var session = PhicommVoiceSessionMachine()
    private let decoder = MSBCDecoder()
    /// 当前会话首个有效 PCM 的相对时刻（测 trigger 到首帧延迟用）。
    private var voiceStartedAt: TimeInterval?
    private var firstPCMLogged = false

    private(set) var state: BluetoothBridgeState = .stopped {
        didSet {
            guard oldValue != state else { return }
            delegate?.phicommBridge(self, didChange: state)
        }
    }

    var deviceIdentifier: UUID? { peripheral?.identifier ?? targetIdentifier }
    var isReady: Bool {
        if case .ready = state { return true }
        return false
    }
    /// 当前电量（百分比），未知为 nil。供设备卡片显示，不得用周期状态包冒充。
    private(set) var batteryLevel: Int?

    private static let serviceUUID = CBUUID(string: PhicommVoiceProtocol.serviceUUID)
    private static let voiceUUID = CBUUID(string: PhicommVoiceProtocol.voiceCharacteristicUUID)
    private static let deviceInfoUUID = CBUUID(string: PhicommVoiceProtocol.deviceInformationServiceUUID)
    private static let pnpIDUUID = CBUUID(string: PhicommVoiceProtocol.pnpIDUUID)
    private static let batteryServiceUUID = CBUUID(string: PhicommVoiceProtocol.batteryServiceUUID)
    private static let batteryLevelUUID = CBUUID(string: PhicommVoiceProtocol.batteryLevelUUID)

    /// 结束包后等待尾包的静默窗口：尾流实测 100~200 ms，取 300 ms 留余量。
    private static let drainQuietWindow: TimeInterval = 0.3
    /// streaming 中无任何包的最长容忍：真机 90 秒连续流最大间隔 47 ms。
    private static let streamWatchdog: TimeInterval = 30

    init(
        delegate: PhicommBluetoothBridgeDelegate,
        targetIdentifier: UUID? = nil,
        excludedIdentifiers: @escaping () -> Set<UUID> = { [] }
    ) {
        self.delegate = delegate
        self.targetIdentifier = targetIdentifier
        self.excludedIdentifiers = excludedIdentifiers
        super.init()
    }

    // MARK: - Lifecycle

    func start() {
        shouldRun = true
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
        } else if central?.state == .poweredOn {
            beginConnectionCycle()
        }
    }

    func stop() {
        shouldRun = false
        cancelConnectionWork()
        forceStopVoice(reason: "bridge_stopped")
        central?.stopScan()
        if let central, let peripheral, peripheral.state != .disconnected {
            central.cancelPeripheralConnection(peripheral)
        }
        peripheral = nil
        state = .stopped
    }

    /// 用户在界面点「重新连接」。
    @discardableResult
    func reconnectNow() -> Bool {
        guard shouldRun, !isReady else { return false }
        reconnectPolicy.reset()
        reconnectWorkItem?.cancel()
        beginConnectionCycle()
        return true
    }

    private func cancelConnectionWork() {
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        drainWorkItem?.cancel()
        watchdogWorkItem?.cancel()
    }

    private func beginConnectionCycle() {
        guard shouldRun, let central, central.state == .poweredOn else { return }
        if let targetIdentifier {
            let known = central.retrievePeripherals(withIdentifiers: [targetIdentifier])
            if let match = known.first {
                connect(match)
                return
            }
            let connected = central.retrieveConnectedPeripherals(withServices: [Self.serviceUUID])
            if let match = connected.first(where: { $0.identifier == targetIdentifier }) {
                connect(match)
                return
            }
            state = .scanning
            central.scanForPeripherals(withServices: nil, options: nil)
        } else {
            state = .scanning
            central.scanForPeripherals(withServices: nil, options: nil)
        }
    }

    private func connect(_ peripheral: CBPeripheral) {
        central?.stopScan()
        self.peripheral = peripheral
        let proxy = PhicommPeripheralDelegateProxy()
        proxy.owner = self
        peripheralDelegateProxy = proxy
        peripheral.delegate = proxy
        identified = false
        state = .connecting
        central?.connect(peripheral, options: nil)
    }

    private func scheduleReconnect(reason: String) {
        guard shouldRun, targetIdentifier != nil else { return }
        state = .reconnecting
        let delay = reconnectPolicy.nextAutomaticDelay(
            bypassCachedTarget: false,
            jitterUnit: Double.random(in: 0..<1)
        )
        AppLogger.shared.write(
            "PHICOMM BLE phase=reconnect_scheduled reason=\(reason) delay_s=\(String(format: "%.1f", delay))"
        )
        let work = DispatchWorkItem { [weak self] in self?.beginConnectionCycle() }
        reconnectWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - Voice session plumbing

    private func handleControlPacket(_ packet: PhicommControlPacket) {
        switch session.handleControl(packet) {
        case .started(let generation):
            decoder.reset()
            voiceStartedAt = ProcessInfo.processInfo.systemUptime
            firstPCMLogged = false
            armWatchdog()
            AppLogger.shared.write("PHICOMM VOICE phase=started generation=\(generation)")
            delegate?.phicommBridgeDidStartVoice(self, generation: generation)
        case .draining(let generation):
            AppLogger.shared.write(
                "PHICOMM VOICE phase=draining generation=\(generation) samples=\(session.sessionSamples)"
            )
            armDrainTimer()
        case .ignored(let reason):
            if reason == "duplicate_start" || reason == "unmatched_end" {
                AppLogger.shared.write("PHICOMM VOICE phase=ignored reason=\(reason)")
            }
        case .completedNormal, .completedForced:
            break // 完成事件只由 drain/disconnect 路径发出，避免重复上报。
        }
    }

    private func handleAudioPacket(_ data: Data) {
        let extraction = PhicommAudioFraming.extractFrames(from: data)
        guard extraction.rejectedPackets == 0 else {
            AppLogger.shared.write("PHICOMM AUDIO phase=rejected reason=malformed_packet bytes=\(data.count)")
            return
        }
        let acceptedSamples = session.acceptAudio(frames: extraction.frames.count)
        guard acceptedSamples > 0 else { return }
        var samples: [Int16] = []
        samples.reserveCapacity(acceptedSamples)
        for frame in extraction.frames {
            if let decoded = decoder.decode(frame: frame) {
                samples.append(contentsOf: decoded)
            }
        }
        if case .draining = session.state { armDrainTimer() }
        armWatchdog()
        guard !samples.isEmpty else { return }
        if !firstPCMLogged, let voiceStartedAt {
            firstPCMLogged = true
            let ms = (ProcessInfo.processInfo.systemUptime - voiceStartedAt) * 1000
            AppLogger.shared.write(
                "PHICOMM AUDIO phase=first_pcm generation=\(session.generation) " +
                    "trigger_to_first_pcm_ms=\(String(format: "%.1f", ms))"
            )
        }
        delegate?.phicommBridge(self, didDecode: samples, generation: session.generation)
    }

    private func armDrainTimer() {
        drainWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if case .completedNormal(let generation, let samples) = self.session.finishDraining() {
                AppLogger.shared.write(
                    "PHICOMM VOICE phase=completed completion=normal generation=\(generation) samples=\(samples)"
                )
                self.watchdogWorkItem?.cancel()
                self.delegate?.phicommBridgeDidStopVoice(
                    self, generation: generation, completion: .normal(samples: samples)
                )
            }
        }
        drainWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.drainQuietWindow, execute: work)
    }

    private func armWatchdog() {
        watchdogWorkItem?.cancel()
        guard session.isStreaming else { return }
        let work = DispatchWorkItem { [weak self] in self?.forceStopVoice(reason: "stream_timeout") }
        watchdogWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.streamWatchdog, execute: work)
    }

    private func forceStopVoice(reason: String) {
        drainWorkItem?.cancel()
        watchdogWorkItem?.cancel()
        if case .completedForced(let generation, let stopReason, let interrupted) =
            session.forceStop(reason: reason) {
            AppLogger.shared.write(
                "PHICOMM VOICE phase=completed completion=forced reason=\(stopReason) " +
                    "generation=\(generation) interrupted_samples=\(interrupted)"
            )
            delegate?.phicommBridgeDidStopVoice(
                self, generation: generation,
                completion: .forced(reason: stopReason, interruptedSamples: interrupted)
            )
        }
    }

    // MARK: - Peripheral events

    fileprivate func handleNameUpdate(peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        delegate?.phicommBridgeDeviceNameDidChange(self)
    }

    fileprivate func handleDiscoveredServices(peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral, error == nil else {
            scheduleReconnect(reason: "service_discovery_failed")
            return
        }
        state = .discovering
        let wanted: [CBUUID] = [Self.serviceUUID, Self.deviceInfoUUID, Self.batteryServiceUUID]
        for service in peripheral.services ?? [] where wanted.contains(service.uuid) {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    fileprivate func handleDiscoveredCharacteristics(peripheral: CBPeripheral, service: CBService, error: Error?) {
        guard peripheral === self.peripheral, error == nil else { return }
        for characteristic in service.characteristics ?? [] {
            switch characteristic.uuid {
            case Self.voiceUUID:
                voiceCharacteristic = characteristic
                peripheral.setNotifyValue(true, for: characteristic)
            case Self.pnpIDUUID:
                peripheral.readValue(for: characteristic)
            case Self.batteryLevelUUID:
                batteryCharacteristic = characteristic
                peripheral.readValue(for: characteristic)
                if characteristic.properties.contains(.notify) {
                    peripheral.setNotifyValue(true, for: characteristic)
                }
            default:
                continue
            }
        }
    }

    fileprivate func handleNotificationState(peripheral: CBPeripheral, characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == Self.voiceUUID else { return }
        if error != nil || !characteristic.isNotifying {
            AppLogger.shared.write("PHICOMM BLE phase=failed reason=voice_notify_unavailable")
            state = .failed(LocalizedMessage("connection.status.failed"))
            return
        }
        finishIdentificationIfPossible(peripheral: peripheral)
    }

    fileprivate func handleCharacteristicValue(peripheral: CBPeripheral, characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, error == nil, let value = characteristic.value else { return }
        switch characteristic.uuid {
        case Self.voiceUUID:
            let packet = PhicommControlPacket.parse(value)
            if packet != .unknown || value.count == 20 {
                handleControlPacket(packet)
            } else if value.count == PhicommVoiceProtocol.audioPacketByteCount {
                handleAudioPacket(value)
            } else {
                AppLogger.shared.write("PHICOMM AUDIO phase=rejected reason=unexpected_length bytes=\(value.count)")
            }
        case Self.pnpIDUUID:
            let pnp = PhicommAdmission.parsePnPID(value)
            let decision = PhicommAdmission.decide(
                advertisesVoiceService: voiceCharacteristic != nil,
                name: peripheral.name,
                pnpVendorID: pnp?.vendorID,
                pnpProductID: pnp?.productID
            )
            if decision == .adoptPnPID {
                finishIdentificationIfPossible(peripheral: peripheral)
            } else {
                AppLogger.shared.write("PHICOMM BLE phase=rejected reason=pnp_mismatch")
                central?.cancelPeripheralConnection(peripheral)
            }
        case Self.batteryLevelUUID:
            if let level = value.first.map(Int.init), level != batteryLevel {
                batteryLevel = level
                delegate?.phicommBridge(self, didUpdateBatteryLevel: level)
            }
        default:
            break
        }
    }

    private func finishIdentificationIfPossible(peripheral: CBPeripheral) {
        guard !identified, voiceCharacteristic?.isNotifying == true else { return }
        identified = true
        reconnectPolicy.reset()
        state = .ready(peripheral.name ?? PhicommVoiceProtocol.advertisedName)
        AppLogger.shared.write("PHICOMM BLE phase=ready result=connected model=phicomm-t1-n1")
        delegate?.phicommBridge(self, didIdentify: peripheral.name)
    }
}

// MARK: - CBCentralManagerDelegate

extension PhicommBluetoothBridge: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if shouldRun { beginConnectionCycle() }
        case .poweredOff, .unauthorized, .unsupported:
            forceStopVoice(reason: "bluetooth_unavailable")
            state = .bluetoothUnavailable(LocalizedMessage("connection.status.bluetooth_unavailable"))
        default:
            break
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let name = peripheral.name
            ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let decision = PhicommAdmission.decide(
            advertisesVoiceService: services.contains(Self.serviceUUID),
            name: name,
            pnpVendorID: nil,
            pnpProductID: nil
        )
        if let targetIdentifier {
            guard peripheral.identifier == targetIdentifier, decision.isAdopted else { return }
            connect(peripheral)
            return
        }
        guard decision.isAdopted else {
            if case .rejectUnrecognizedName = decision {
                // 广播了语音服务却报不出已知名字：只计数，不建档、不连接。
                AppLogger.shared.write("PHICOMM BLE phase=discovery_rejected reason=unrecognized_name")
            }
            return
        }
        guard !excludedIdentifiers().contains(peripheral.identifier),
              reportedCandidates.insert(peripheral.identifier).inserted
        else { return }
        AppLogger.shared.write("PHICOMM BLE phase=candidate reason=\(decision.logReason)")
        delegate?.phicommBridge(self, didDiscoverCandidate: peripheral.identifier, name: name)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        peripheral.discoverServices([Self.serviceUUID, Self.deviceInfoUUID, Self.batteryServiceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        scheduleReconnect(reason: "connect_failed")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        voiceCharacteristic = nil
        batteryCharacteristic = nil
        identified = false
        // 录音中拔电池走的就是这一路：音频戛然而止且没有结束包，
        // 必须以 forced 完成上报，绝不伪装成正常结束。
        forceStopVoice(reason: error == nil ? "disconnect" : "disconnect_error")
        if shouldRun {
            scheduleReconnect(reason: "disconnected")
        } else {
            state = .stopped
        }
    }
}
