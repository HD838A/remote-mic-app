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
        if let central, let peripheral, peripheral.state == .connected {
            central.cancelPeripheralConnection(peripheral)
        }
        central?.stopScan()
        clearConnection()
        onStatus?(.disabled)
    }

    func reconnect() {
        guard running else { start(); return }
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        clearConnection()
        onStatus?(.searching)
        scanIfReady()
    }

    func setVoiceMode(_ mode: ChromecastVoiceMode) {
        self.mode = mode
    }

    func notifyHostVoiceSessionEnded() {
        guard active else { return }
        active = false
        hostReady = false
        microphoneOpenPending = false
        possibleMicrophoneOpen = false
        stream = nil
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
        guard state == .poweredOn else {
            onStatus?(state == .unauthorized ? .unauthorized : .unavailable)
            return
        }
        scanIfReady()
    }

    fileprivate func discovered(_ peripheral: CBPeripheral, name: String?) {
        guard running, self.peripheral == nil,
              let name, name.localizedCaseInsensitiveContains("Chromecast Remote")
        else { return }
        self.peripheral = peripheral
        onStatus?(.connecting)
        let proxy = ChromecastPeripheralDelegateProxy(owner: self)
        peripheralDelegateProxy = proxy
        peripheral.delegate = proxy
        central?.stopScan()
        central?.connect(peripheral)
    }

    fileprivate func connected(_ peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil else { failConnection("connect_failed"); return }
        onStatus?(.connecting)
        peripheral.discoverServices([Self.serviceUUID])
    }

    fileprivate func disconnected(_ peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        if active { endVoice(reason: .cancelled("link_unavailable")) }
        clearConnection()
        onStatus?(running ? .searching : .disconnected)
        if running { scanIfReady() }
    }

    fileprivate func servicesDiscovered(_ peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil,
              peripheral.services?.contains(where: { $0.uuid == Self.serviceUUID }) == true
        else { failConnection("voice_service_missing"); return }
        peripheral.discoverCharacteristics(
            [Self.transmitUUID, Self.audioUUID, Self.controlUUID],
            for: peripheral.services!.first(where: { $0.uuid == Self.serviceUUID })!
        )
    }

    fileprivate func characteristicsDiscovered(_ peripheral: CBPeripheral, service: CBService, error: Error?) {
        guard self.peripheral === peripheral, service.uuid == Self.serviceUUID else { return }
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
        guard error == nil else { failConnection("subscription_failed"); return }
        requestCapabilitiesIfReady()
    }

    fileprivate func valueUpdated(_ characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let data = characteristic.value else { return }
        if characteristic.uuid == Self.controlUUID { handleControl(data) }
        else if characteristic.uuid == Self.audioUUID { handleAudio(data) }
    }

    fileprivate func canSendWithoutResponse(_ peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        requestCapabilitiesIfReady()
        if microphoneOpenPending { notifyHostVoiceSessionReady() }
    }

    private func scanIfReady() {
        guard running, central?.state == .poweredOn else { return }
        onStatus?(.searching)
        let connected = central?.retrieveConnectedPeripherals(withServices: [Self.serviceUUID]) ?? []
        if let candidate = connected.first(where: {
            $0.name?.localizedCaseInsensitiveContains("Chromecast Remote") == true
        }) {
            discovered(candidate, name: candidate.name)
            return
        }
        central?.scanForPeripherals(withServices: [Self.serviceUUID], options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    private func requestCapabilitiesIfReady() {
        guard peripheral != nil, transmit != nil, let audio, let control,
              audio.isNotifying, control.isNotifying, capabilities == nil,
              !capabilitiesRequested
        else { return }
        capabilitiesRequested = submit(ATVVProtocol.getCapabilitiesV10)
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
            capabilities = parsed
            generation &+= 1
            onCapabilities?([.voiceStream, .toggleVoiceGesture])
            onStatus?(.connected(displayName: peripheral?.name ?? "Chromecast Remote"))
            onLog?("CHROMECAST ATVV ready codec=2 sample_rate=16000 frame_size=\(parsed.frameSize)")
        case 0x08:
            guard capabilities != nil else { return }
            if mode == .toggle, active {
                closeMicrophoneIfNeeded()
                endVoice(reason: .toggleSecondTap)
                ignorePhysicalRestartUntilStop = true
            } else if !active {
                ignorePhysicalRestartUntilStop = false
                beginVoice()
            } else {
                onVoiceSustain?()
            }
        case 0x04:
            guard bytes.count == 4, bytes[2] == 0x02,
                  let parsed = capabilities
            else { failConnection("unsupported_voice_stream"); return }
            let reason = bytes[1]
            let receivedSessionID = bytes[3]
            let physicalStart = reason == 0x03 && (1...128).contains(receivedSessionID)
            let hostStart = reason == 0x00 && receivedSessionID == 0
            guard physicalStart || (hostStart && possibleMicrophoneOpen) else {
                failConnection("unsupported_voice_stream")
                return
            }
            if ignorePhysicalRestartUntilStop && physicalStart {
                submit(ATVVProtocol.microphoneClose(version: parsed.version, sessionID: receivedSessionID))
                return
            }
            if mode == .toggle, active, physicalStart, stream?.reason == 0x00 {
                closeMicrophoneIfNeeded()
                endVoice(reason: .toggleSecondTap)
                ignorePhysicalRestartUntilStop = true
                submit(ATVVProtocol.microphoneClose(version: parsed.version, sessionID: receivedSessionID))
                return
            }
            if stream?.sessionID == receivedSessionID, stream?.reason == reason { return }
            if !active { beginVoice() }
            sessionID = receivedSessionID
            stream = (receivedSessionID, reason)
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
                if hostReady {
                    if submit(ATVVProtocol.microphoneOpen(version: capabilities?.version ?? 0x0100, codec: 0x02)) {
                        possibleMicrophoneOpen = true
                    }
                } else {
                    microphoneOpenPending = true
                }
                onLog?("CHROMECAST ATVV physical_release mode=toggle open_pending=\(microphoneOpenPending)")
                return
            }
            let stopReason: ChromecastVoiceEndReason = mode == .hold && bytes[1] == 0x02
                ? .holdRelease
                : .hostStop
            endVoice(reason: stopReason)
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
            sessionID: sessionID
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
        if running { scanIfReady() }
    }

    private func clearConnection() {
        if capabilities != nil { onCapabilities?([]) }
        capabilities = nil
        capabilitiesRequested = false
        transmit = nil
        audio = nil
        control = nil
        peripheral = nil
        peripheralDelegateProxy = nil
        accumulator.reset()
    }
}

private final class ChromecastCentralDelegateProxy: NSObject, CBCentralManagerDelegate {
    weak var owner: ChromecastBluetoothBridge?
    init(owner: ChromecastBluetoothBridge) { self.owner = owner }
    func centralManagerDidUpdateState(_ central: CBCentralManager) { owner?.centralStateChanged(central.state) }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        owner?.discovered(peripheral, name: advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name)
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
