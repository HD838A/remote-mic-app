import CoreBluetooth
import Foundation

/// Public CoreBluetooth implementation for the Chromecast Voice Remote.
///
/// The first public version handles ATVV voice only. Ordinary HID buttons use a
/// separate macOS input path and are intentionally not claimed by this bridge.
final class ChromecastBluetoothBridge: NSObject {
    private static let serviceUUID = CBUUID(string: ATVVProtocol.serviceUUID)
    private static let transmitUUID = CBUUID(string: ATVVProtocol.transmitUUID)
    private static let audioUUID = CBUUID(string: ATVVProtocol.audioUUID)
    private static let controlUUID = CBUUID(string: ATVVProtocol.controlUUID)

    var onStatus: ((ChromecastLinkStatus) -> Void)?
    var onCapabilities: ((ChromecastDeclaredCapabilities) -> Void)?
    var onVoiceStart: (() -> Void)?
    var onVoiceSustain: (() -> Void)?
    var onVoiceStop: ((ChromecastVoiceEndReason) -> Void)?
    var onSamples: (([Int16], Int) -> Void)?
    var onLog: ((String) -> Void)?

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var transmit: CBCharacteristic?
    private var audio: CBCharacteristic?
    private var control: CBCharacteristic?
    private var mode: ChromecastVoiceMode = .toggle
    private var deadline: DispatchWorkItem?
    private var running = false
    private var active = false
    private var hostReady = false
    private var stream: (sessionID: UInt8, reason: UInt8)?
    private var microphoneOpenPending = false
    private var possibleMicrophoneOpen = false
    private var ignorePhysicalRestartUntilStop = false
    private var capabilities: ATVVCapabilities?
    private var capabilitiesRequested = false
    private var sessionID: UInt8 = 0
    private var generation = 0
    private var decoder = IMAADPCMDecoder()
    private var accumulator = FrameAccumulator()
    private var pendingSync: (predictor: Int, stepIndex: Int)?
    private var centralDelegateProxy: ChromecastCentralDelegateProxy?
    private var peripheralDelegateProxy: ChromecastPeripheralDelegateProxy?

    var isConnected: Bool { peripheral?.state == .connected && capabilities != nil }

    func start() {
        guard !running else { return }
        running = true
        onStatus?(.searching)
        if central == nil {
            let proxy = ChromecastCentralDelegateProxy(owner: self)
            centralDelegateProxy = proxy
            central = CBCentralManager(delegate: proxy, queue: .main)
        } else {
            scanIfReady()
        }
    }

    func stop(reason: ChromecastVoiceEndReason = .hostStop) {
        running = false
        if active {
            closeMicrophoneIfNeeded()
            endVoice(reason: reason)
        }
        if let central, let peripheral, central.state == .poweredOn {
            central.cancelPeripheralConnection(peripheral)
        }
        central?.stopScan()
        clearConnection()
        onStatus?(.disabled)
    }

    func reconnect() {
        guard running else { start(); return }
        stop()
        start()
    }

    func setVoiceMode(_ mode: ChromecastVoiceMode) {
        self.mode = mode
    }

    func notifyHostVoiceSessionEnded() {
        guard active else { return }
        closeMicrophoneIfNeeded()
        active = false
        hostReady = false
        microphoneOpenPending = false
        onLog?("CHROMECAST VOICE state=stopped reason=host_session_ended")
    }

    func notifyHostVoiceSessionReady() {
        hostReady = true
        guard active, microphoneOpenPending else { return }
        guard submit(ATVVProtocol.microphoneOpen(version: capabilities?.version ?? 0x0100, codec: 0x02)) else {
            onLog?("CHROMECAST ATVV mic_open=deferred reason=transmit_unavailable")
            return
        }
        microphoneOpenPending = false
        possibleMicrophoneOpen = true
    }

    fileprivate func centralStateChanged(_ state: CBManagerState) {
        guard running else { return }
        onLog?("CHROMECAST BLE central_state=\(state.rawValue)")
        guard state == .poweredOn else {
            endVoice(reason: .cancelled("bluetooth_unavailable"))
            clearConnection()
            onStatus?(state == .unauthorized ? .unauthorized : .disconnected)
            return
        }
        scanIfReady()
    }

    fileprivate func discovered(
        _ peripheral: CBPeripheral,
        name: String?,
        source: String
    ) {
        guard running, self.peripheral == nil,
              ChromecastRemoteDiscoveryPolicy.matches(name)
        else { return }
        onLog?("CHROMECAST BLE discovery=matched source=\(source)")
        self.peripheral = peripheral
        onStatus?(.connecting)
        let proxy = ChromecastPeripheralDelegateProxy(owner: self)
        peripheralDelegateProxy = proxy
        peripheral.delegate = proxy
        central?.stopScan()
        armDeadline(seconds: 12) { $0.failConnection("connection_timeout") }
        central?.connect(peripheral)
    }

    fileprivate func connected(_ peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        if let error {
            onLog?("CHROMECAST BLE connect=failed error=\(error.localizedDescription)")
            failConnection("connect_failed")
            return
        }
        onLog?("CHROMECAST BLE connect=connected")
        onStatus?(.connecting)
        armDeadline(seconds: 8) { $0.failConnection("service_timeout") }
        peripheral.discoverServices([Self.serviceUUID])
    }

    fileprivate func disconnected(_ peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        onLog?("CHROMECAST BLE connect=disconnected error=\(error?.localizedDescription ?? "none")")
        if active { endVoice(reason: .cancelled("link_unavailable")) }
        clearConnection()
        onStatus?(running ? .searching : .disconnected)
        if running { scanIfReady() }
    }

    fileprivate func servicesDiscovered(_ peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        onLog?("CHROMECAST BLE services=discovered error=\(error?.localizedDescription ?? "none") count=\(peripheral.services?.count ?? 0)")
        guard error == nil,
              let service = peripheral.services?.first(where: { $0.uuid == Self.serviceUUID })
        else { failConnection("voice_service_missing"); return }
        peripheral.discoverCharacteristics(
            [Self.transmitUUID, Self.audioUUID, Self.controlUUID],
            for: service
        )
    }

    fileprivate func characteristicsDiscovered(_ peripheral: CBPeripheral, service: CBService, error: Error?) {
        guard self.peripheral === peripheral, service.uuid == Self.serviceUUID else { return }
        onLog?("CHROMECAST BLE characteristics=discovered error=\(error?.localizedDescription ?? "none") count=\(service.characteristics?.count ?? 0)")
        guard error == nil else { failConnection("characteristics_failed"); return }
        for characteristic in service.characteristics ?? [] {
            switch characteristic.uuid {
            case Self.transmitUUID: transmit = characteristic
            case Self.audioUUID: audio = characteristic; peripheral.setNotifyValue(true, for: characteristic)
            case Self.controlUUID: control = characteristic; peripheral.setNotifyValue(true, for: characteristic)
            default: break
            }
        }
        requestCapabilitiesIfReady()
    }

    fileprivate func notificationChanged(_ characteristic: CBCharacteristic, error: Error?) {
        guard characteristic === control || characteristic === audio else { return }
        onLog?("CHROMECAST BLE notify uuid=\(characteristic.uuid.uuidString) enabled=\(characteristic.isNotifying) error=\(error?.localizedDescription ?? "none")")
        guard error == nil else { failConnection("subscription_failed"); return }
        requestCapabilitiesIfReady()
    }

    fileprivate func valueUpdated(_ characteristic: CBCharacteristic, error: Error?) {
        guard characteristic === control || characteristic === audio, error == nil, let data = characteristic.value else { return }
        if characteristic.uuid == Self.controlUUID { handleControl(data) }
        else if characteristic.uuid == Self.audioUUID { handleAudio(data) }
    }

    fileprivate func canSendWithoutResponse(_ peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        requestCapabilitiesIfReady()
        if hostReady && microphoneOpenPending { notifyHostVoiceSessionReady() }
    }

    private func armDeadline(seconds: Double, action: @escaping (ChromecastBluetoothBridge) -> Void) {
        deadline?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.running else { return }
            action(self)
        }
        deadline = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func scanIfReady() {
        guard running, peripheral == nil, let central, central.state == .poweredOn else { return }
        onStatus?(.searching)
        central.stopScan()
        let connected = central.retrieveConnectedPeripherals(withServices: [Self.serviceUUID, CBUUID(string: "1812")])
        if let remote = connected.first(where: { ChromecastRemoteDiscoveryPolicy.matches($0.name) }) {
            discovered(remote, name: remote.name, source: "system")
            return
        }
        armDeadline(seconds: 12) { $0.scanIfReady() }
        // Chromecast Remote does not consistently include the ATVV UUID in its
        // advertisement. A service-filtered scan misses the paired remote entirely.
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        onLog?("CHROMECAST BLE scan=started service_filter=none")
    }

    private func requestCapabilitiesIfReady() {
        guard peripheral != nil, transmit != nil, let audio, let control,
              audio.isNotifying, control.isNotifying, capabilities == nil,
              !capabilitiesRequested
        else { return }
        capabilitiesRequested = submit(Data([0x0A, 1, 0, 0, 2, 3])) // Chromecast ATVV 1.0, 16 kHz only
    }

    @discardableResult
    private func submit(_ data: Data) -> Bool {
        guard let peripheral, let transmit else { return false }
        if transmit.properties.contains(.write) {
            peripheral.writeValue(data, for: transmit, type: .withResponse)
            return true
        } else if transmit.properties.contains(.writeWithoutResponse), peripheral.canSendWriteWithoutResponse {
            peripheral.writeValue(data, for: transmit, type: .withoutResponse)
            return true
        } else {
            onLog?("CHROMECAST ATVV command=not_submitted")
            return false
        }
    }

    private func handleControl(_ data: Data) {
        let bytes = Array(data)
        guard let opcode = bytes.first else { return }
        switch opcode {
        case 0x0B:
            guard let parsed = ATVVCapabilities.parse(data),
                  ATVVProtocol.supportsAudio(sampleRate: parsed.sampleRate),
                  parsed.selectedCodec == 0x02
            else { failConnection("unsupported_audio_format"); return }
            deadline?.cancel()
            capabilities = parsed
            generation &+= 1
            onCapabilities?([.voiceStream, .toggleVoiceGesture])
            onStatus?(.connected(displayName: peripheral?.name ?? "Chromecast Remote"))
            onLog?("CHROMECAST ATVV ready codec=2 sample_rate=16000 frame_size=\(parsed.frameSize)")
        case 0x08:
            guard capabilities != nil else { return }
            if ChromecastATVVVoicePolicy.shouldStopOnMicrophoneSearch(
                mode: mode,
                active: active,
                streamReason: stream?.reason,
                ignoringPhysicalRestart: ignorePhysicalRestartUntilStop
            ) {
                closeMicrophoneIfNeeded()
                endVoice(reason: .toggleSecondTap)
                ignorePhysicalRestartUntilStop = true
            } else {
                onLog?("CHROMECAST ATVV microphone_search=ignored active=\(active) stream_reason=\(stream.map { String($0.reason) } ?? "none")")
            }
        case 0x04:
            guard bytes.count == 4, bytes[2] == 0x02,
                  let parsed = capabilities
            else { failConnection("unsupported_voice_stream"); return }
            let reason = bytes[1]
            let receivedSessionID = bytes[3]
            let physicalStart = reason == 0x03 && (1...128).contains(receivedSessionID)
            let hostStart = reason == 0x00 && receivedSessionID == 0
            if hostStart && stream?.reason == 0 { return }
            guard physicalStart || (hostStart && possibleMicrophoneOpen) else {
                failConnection("unsupported_voice_stream")
                return
            }
            if ignorePhysicalRestartUntilStop && physicalStart {
                submit(ATVVProtocol.microphoneClose(version: parsed.version, sessionID: receivedSessionID))
                return
            }
            if mode == .toggle, active, physicalStart, stream?.reason != 0x03 {
                endVoice(reason: .toggleSecondTap)
                ignorePhysicalRestartUntilStop = true
                submit(ATVVProtocol.microphoneClose(version: parsed.version, sessionID: receivedSessionID))
                return
            }
            if stream?.sessionID == receivedSessionID, stream?.reason == reason { return }
            sessionID = receivedSessionID
            stream = (receivedSessionID, reason)
            if !active { beginVoice() }
            guard active else { return }
            possibleMicrophoneOpen = false
            decoder.reset()
            accumulator.reset()
            pendingSync = nil
            if active { onVoiceSustain?() }
            onLog?("CHROMECAST ATVV stream=started reason=\(reason) session=\(sessionID) frame_size=\(parsed.frameSize)")
        case 0x00:
            guard bytes.count == 2, [0x00, 0x02].contains(bytes[1]) else {
                failConnection("invalid_voice_stop")
                return
            }
            let previous = stream
            stream = nil
            if ignorePhysicalRestartUntilStop {
                ignorePhysicalRestartUntilStop = false
                possibleMicrophoneOpen = false
                return
            }
            guard active else { return }
            if mode == .toggle, previous?.reason == 0x03, bytes[1] == 0x02 {
                armDeadline(seconds: 4) { bridge in
                    if bridge.active && bridge.stream == nil { bridge.failConnection("mic_open_timeout") }
                }
                microphoneOpenPending = true
                if hostReady { notifyHostVoiceSessionReady() }
                onLog?("CHROMECAST ATVV physical_release mode=toggle open_pending=\(microphoneOpenPending)")
                return
            }
            let stopReason: ChromecastVoiceEndReason = mode == .hold && bytes[1] == 0x02
                ? .holdRelease
                : .hostStop
            endVoice(reason: stopReason)
        case 0x0C:
            if possibleMicrophoneOpen { endVoice(reason: .cancelled("mic_open_failed")) }
        case 0x0A:
            guard bytes.count >= 7, stream != nil else { return }
            let bits = UInt16(bytes[4]) << 8 | UInt16(bytes[5])
            pendingSync = (Int(Int16(bitPattern: bits)), Int(bytes[6]))
            accumulator.reset()
        default:
            break
        }
    }

    private func handleAudio(_ data: Data) {
        guard active, stream != nil, let capabilities, capabilities.frameSize > 0 else { return }
        for frame in accumulator.append(data, frameSize: capabilities.frameSize) {
            if let pendingSync {
                decoder.reset(predictor: pendingSync.predictor, stepIndex: pendingSync.stepIndex)
                self.pendingSync = nil
            }
            let samples = decoder.decode(frame)
            if !samples.isEmpty { onSamples?(samples, generation) }
        }
    }

    private func beginVoice() {
        guard !active else { return }
        active = true
        hostReady = false
        onVoiceStart?()
    }

    private func endVoice(reason: ChromecastVoiceEndReason) {
        guard active else { return }
        active = false
        hostReady = false
        microphoneOpenPending = false
        possibleMicrophoneOpen = false
        stream = nil
        accumulator.reset()
        onVoiceStop?(reason)
    }

    private func closeMicrophoneIfNeeded() {
        guard stream != nil || possibleMicrophoneOpen else { return }
        submit(ATVVProtocol.microphoneClose(
            version: capabilities?.version ?? 0x0100,
            sessionID: stream?.sessionID ?? 0
        ))
        stream = nil
        possibleMicrophoneOpen = false
        microphoneOpenPending = false
    }

    private func failConnection(_ reason: String) {
        onLog?("CHROMECAST BLE result=failed reason=\(reason)")
        if active { endVoice(reason: .cancelled(reason)) }
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        clearConnection()
        onStatus?(.disconnected)
        if running { armDeadline(seconds: 3) { $0.scanIfReady() } }
    }

    private func clearConnection() {
        deadline?.cancel()
        peripheral?.delegate = nil
        ignorePhysicalRestartUntilStop = false
        let wasReady = capabilities != nil
        capabilities = nil
        if wasReady { onCapabilities?([]) }
        capabilitiesRequested = false
        transmit = nil
        audio = nil
        control = nil
        peripheral = nil
        peripheralDelegateProxy = nil
        accumulator.reset()
    }
}

enum ChromecastRemoteDiscoveryPolicy {
    static func matches(_ name: String?) -> Bool {
        guard let name else { return false }
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return ["chromecast remote", "chromecast", "chromecast 遥控器"].contains(normalized)
    }


}

private final class ChromecastCentralDelegateProxy: NSObject, CBCentralManagerDelegate {
    weak var owner: ChromecastBluetoothBridge?
    init(owner: ChromecastBluetoothBridge) { self.owner = owner }
    func centralManagerDidUpdateState(_ central: CBCentralManager) { owner?.centralStateChanged(central.state) }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let advertised = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        owner?.discovered(peripheral, name: ChromecastRemoteDiscoveryPolicy.matches(advertised) ? advertised : peripheral.name,
                          source: "scan")
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) { owner?.connected(peripheral, error: nil) }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) { owner?.connected(peripheral, error: error) }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) { owner?.disconnected(peripheral, error: error) }
}

private final class ChromecastPeripheralDelegateProxy: NSObject, CBPeripheralDelegate {
    weak var owner: ChromecastBluetoothBridge?
    init(owner: ChromecastBluetoothBridge) { self.owner = owner }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) { owner?.servicesDiscovered(peripheral, error: error) }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        owner?.characteristicsDiscovered(peripheral, service: service, error: error)
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        owner?.notificationChanged(characteristic, error: error)
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        owner?.valueUpdated(characteristic, error: error)
    }
    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) { owner?.canSendWithoutResponse(peripheral) }
}
