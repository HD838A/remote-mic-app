import AVFoundation
import CoreAudio
import Foundation

enum MacMicrophoneInputEligibilityPolicy {
    /// Continuity Capture inputs can block AVAudioEngine start for seconds.
    /// A normal voice-key hold then ends before the first PCM arrives.
    static func isSelectable(transport: AudioDevicePropertyID?) -> Bool {
        guard let transport else { return true }
        return transport != kAudioDeviceTransportTypeVirtual &&
            transport != kAudioDeviceTransportTypeAggregate &&
            transport != kAudioDeviceTransportTypeContinuityCaptureWired &&
            transport != kAudioDeviceTransportTypeContinuityCaptureWireless
    }
}

enum MacMicrophoneDefaultInputPolicy {
    enum Source: String, Equatable {
        case systemDefault = "system_default"
        case builtIn = "built_in"
    }

    struct Selection: Equatable {
        let device: AudioDeviceInfo
        let source: Source
    }

    /// Uses the system default only when it is one of the selectable physical inputs.
    static func select(
        available: [AudioDeviceInfo],
        systemDefault: AudioDeviceInfo?,
        builtInDeviceIDs: Set<AudioDeviceID>
    ) -> Selection? {
        if let systemDefault,
           let match = available.first(where: { $0.uid == systemDefault.uid }) {
            return Selection(device: match, source: .systemDefault)
        }
        if let builtIn = available.first(where: { builtInDeviceIDs.contains($0.id) }) {
            return Selection(device: builtIn, source: .builtIn)
        }
        return nil
    }
}

/// Captures only the selected input. PCM follows the existing 16 kHz voice path.
///
/// AVAudioEngine is not used: its input node also follows the default output device.
/// When that runs at another sample rate, a bound input delivers no audio.
final class MacMicrophoneCapture {
    private let queue = DispatchQueue(label: "SayAll.macMicrophone.capture", qos: .userInitiated)
    private let ingressLock = NSLock()
    private var acceptingBuffers = false
    private var captureSession: AVCaptureSession?
    private var captureOutput: AVCaptureAudioDataOutput?
    private var captureDelegate: MacMicrophoneAudioCaptureDelegate?
    private var deliver: (([Int16]) -> Void)?
    private var fail: ((MacMicrophoneFailure) -> Void)?
    private var interruptionObservers: [NSObjectProtocol] = []
    private var firstPCMWatchdog: DispatchWorkItem?
    private var operationID: UInt64 = 0
    private var startedAt: TimeInterval = 0
    private var receivedSamples = 0

    func start(
        input: AudioDeviceInfo,
        operationID: UInt64,
        onSamples: @escaping ([Int16]) -> Void,
        onFailure: @escaping (MacMicrophoneFailure) -> Void,
        completion: @escaping (MacMicrophoneFailure?) -> Void
    ) {
        ingressLock.lock()
        acceptingBuffers = true
        queue.async { [self] in
            ingressLock.lock()
            let shouldStart = acceptingBuffers
            ingressLock.unlock()
            guard shouldStart else {
                DispatchQueue.main.async { completion(.interrupted) }
                return
            }
            self.operationID = operationID
            startedAt = ProcessInfo.processInfo.systemUptime
            receivedSamples = 0
            // Bluetooth routes can be recreated between catalog refresh and
            // capture start. Resolve the selected UID to the current device ID.
            let resolvedInput = CoreAudioDeviceCatalog.inputDevices().first(where: {
                $0.uid == input.uid
            }) ?? input
            AppLogger.shared.write(
                "MAC MICROPHONE CAPTURE operation_id=\(operationID) " +
                    "phase=device_resolved result=\(resolvedInput.id == input.id ? "same" : "refreshed") " +
                    "previous_device_id=\(input.id) current_device_id=\(resolvedInput.id)"
            )
            startAVCapture(
                input: resolvedInput,
                operationID: operationID,
                onSamples: onSamples,
                onFailure: onFailure,
                completion: completion
            )
        }
        ingressLock.unlock()
    }

    private func startAVCapture(
        input: AudioDeviceInfo,
        operationID: UInt64,
        onSamples: @escaping ([Int16]) -> Void,
        onFailure: @escaping (MacMicrophoneFailure) -> Void,
        completion: @escaping (MacMicrophoneFailure?) -> Void
    ) {
        let devices = AVCaptureDevice.devices(for: .audio)
        let captureDevice = devices.first(where: { $0.uniqueID == input.uid })
            ?? devices.first(where: { $0.localizedName == input.name })
        guard let captureDevice else {
            AppLogger.shared.write(
                "MAC MICROPHONE CAPTURE operation_id=\(operationID) " +
                    "phase=avcapture_failed reason=device_not_found"
            )
            DispatchQueue.main.async { completion(.inputUnavailable) }
            return
        }
        let session = AVCaptureSession()
        session.beginConfiguration()
        do {
            let deviceInput = try AVCaptureDeviceInput(device: captureDevice)
            guard session.canAddInput(deviceInput) else {
                session.commitConfiguration()
                AppLogger.shared.write(
                    "MAC MICROPHONE CAPTURE operation_id=\(operationID) " +
                        "phase=avcapture_failed reason=input_not_added"
                )
                DispatchQueue.main.async { completion(.inputUnavailable) }
                return
            }
            session.addInput(deviceInput)
        } catch {
            session.commitConfiguration()
            AppLogger.shared.write(
                "MAC MICROPHONE CAPTURE operation_id=\(operationID) " +
                    "phase=avcapture_failed reason=input_error " + AppLogger.errorFields(error)
            )
            DispatchQueue.main.async { completion(.capture) }
            return
        }
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            AppLogger.shared.write(
                "MAC MICROPHONE CAPTURE operation_id=\(operationID) " +
                    "phase=avcapture_failed reason=output_not_added"
            )
            DispatchQueue.main.async { completion(.capture) }
            return
        }
        session.addOutput(output)
        let delegate = MacMicrophoneAudioCaptureDelegate(
            onSamples: { [weak self] samples in self?.acceptPCM(samples) },
            onFailure: { [weak self] in self?.reportAVCaptureFailure() }
        )
        output.setSampleBufferDelegate(delegate, queue: queue)
        session.commitConfiguration()
        captureSession = session
        captureOutput = output
        captureDelegate = delegate
        deliver = onSamples
        fail = onFailure
        observeInterruptions(of: session, device: captureDevice, operationID: operationID)
        let startBegin = ProcessInfo.processInfo.systemUptime
        session.startRunning()
        let startMs = Self.ms(since: startBegin)
        guard session.isRunning else {
            AppLogger.shared.write(
                "MAC MICROPHONE CAPTURE operation_id=\(operationID) " +
                    "phase=avcapture_failed reason=not_running elapsed_ms=\(startMs)"
            )
            output.setSampleBufferDelegate(nil, queue: nil)
            removeInterruptionObservers()
            captureSession = nil
            captureOutput = nil
            captureDelegate = nil
            deliver = nil
            fail = nil
            DispatchQueue.main.async { completion(.capture) }
            return
        }
        AppLogger.shared.write(
            "MAC MICROPHONE CAPTURE operation_id=\(operationID) " +
                "phase=avcapture_started input_device_id=\(input.id) elapsed_ms=\(startMs)"
        )
        scheduleFirstPCMWatchdog(operationID: operationID)
        DispatchQueue.main.async { completion(nil) }
    }

    private func scheduleFirstPCMWatchdog(operationID: UInt64) {
        let watchdog = DispatchWorkItem { [weak self] in
            guard let self, self.operationID == operationID else { return }
            self.ingressLock.lock()
            let accepting = self.acceptingBuffers
            self.ingressLock.unlock()
            guard accepting, self.captureSession != nil,
                  self.receivedSamples == 0 else { return }
            self.firstPCMWatchdog = nil
            AppLogger.shared.write(
                "MAC MICROPHONE CAPTURE operation_id=\(self.operationID) phase=failed reason=no_audio"
            )
            DispatchQueue.main.async { self.fail?(.noAudio) }
        }
        firstPCMWatchdog = watchdog
        queue.asyncAfter(deadline: .now() + 2, execute: watchdog)
    }

    /// Runs on `queue`, which is also the sample buffer delegate queue.
    private func acceptPCM(_ samples: [Int16]) {
        guard !samples.isEmpty, captureSession != nil else { return }
        ingressLock.lock()
        let accepting = acceptingBuffers
        ingressLock.unlock()
        guard accepting else { return }
        if receivedSamples == 0 {
            firstPCMWatchdog?.cancel()
            firstPCMWatchdog = nil
            AppLogger.shared.write(
                "MAC MICROPHONE CAPTURE operation_id=\(operationID) " +
                    "phase=first_pcm elapsed_ms=\(Self.ms(since: startedAt)) samples=\(samples.count)"
            )
        }
        receivedSamples += samples.count
        let deliver = self.deliver
        DispatchQueue.main.async { deliver?(samples) }
    }

    private func observeInterruptions(
        of session: AVCaptureSession,
        device: AVCaptureDevice,
        operationID: UInt64
    ) {
        let sources: [(Notification.Name, AnyObject, String)] = [
            (AVCaptureSession.runtimeErrorNotification, session, "runtime_error"),
            (AVCaptureDevice.wasDisconnectedNotification, device, "device_disconnected"),
        ]
        interruptionObservers = sources.map { name, object, reason in
            NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
                self?.queue.async { [weak self] in
                    guard let self, self.operationID == operationID, self.captureSession != nil else { return }
                    AppLogger.shared.write(
                        "MAC MICROPHONE CAPTURE operation_id=\(operationID) phase=failed reason=\(reason)"
                    )
                    let fail = self.fail
                    DispatchQueue.main.async { fail?(.capture) }
                }
            }
        }
    }

    private func removeInterruptionObservers() {
        interruptionObservers.forEach(NotificationCenter.default.removeObserver)
        interruptionObservers = []
    }

    private func reportAVCaptureFailure() {
        AppLogger.shared.write(
            "MAC MICROPHONE CAPTURE operation_id=\(operationID) phase=failed reason=sample_format"
        )
        DispatchQueue.main.async { self.fail?(.capture) }
    }

    static func int16Samples(from sampleBuffer: CMSampleBuffer) -> [Int16]? {
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0 else { return [] }
        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription)?
                  .pointee else { return nil }
        guard asbd.mFormatID == kAudioFormatLinearPCM,
              asbd.mChannelsPerFrame == 1,
              asbd.mBitsPerChannel == 16,
              asbd.mFormatFlags & kAudioFormatFlagIsFloat == 0 else { return nil }
        var blockBuffer: CMBlockBuffer?
        var audioBufferList = AudioBufferList()
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: &audioBufferList,
            bufferListSize: MemoryLayout<AudioBufferList>.size,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr,
              audioBufferList.mNumberBuffers == 1,
              let data = audioBufferList.mBuffers.mData else { return nil }
        let byteCount = Int(audioBufferList.mBuffers.mDataByteSize)
        let count = min(frames, byteCount / MemoryLayout<Int16>.size)
        guard count > 0 else { return [] }
        return Array(UnsafeBufferPointer(
            start: data.assumingMemoryBound(to: Int16.self),
            count: count
        ))
    }

    private static func ms(since start: TimeInterval) -> Int {
        Int((ProcessInfo.processInfo.systemUptime - start) * 1_000)
    }

    func stop(completion: @escaping () -> Void) {
        ingressLock.lock()
        acceptingBuffers = false
        // This barrier follows every buffer admitted by the tap, including main-queue delivery.
        queue.async { [self] in
            firstPCMWatchdog?.cancel()
            firstPCMWatchdog = nil
            removeInterruptionObservers()
            if let session = captureSession {
                captureOutput?.setSampleBufferDelegate(nil, queue: nil)
                session.stopRunning()
                captureSession = nil
                captureOutput = nil
                captureDelegate = nil
                AppLogger.shared.write(
                    "MAC MICROPHONE CAPTURE operation_id=\(operationID) phase=completed " +
                        "result=released samples=\(receivedSamples) " +
                        "completion=\(receivedSamples == 0 ? "no_audio" : "normal")"
                )
            }
            deliver = nil
            fail = nil
            DispatchQueue.main.async(execute: completion)
        }
        ingressLock.unlock()
    }
}

private final class MacMicrophoneAudioCaptureDelegate: NSObject,
    AVCaptureAudioDataOutputSampleBufferDelegate {
    private let onSamples: ([Int16]) -> Void
    private let onFailure: () -> Void

    init(onSamples: @escaping ([Int16]) -> Void, onFailure: @escaping () -> Void) {
        self.onSamples = onSamples
        self.onFailure = onFailure
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let samples = MacMicrophoneCapture.int16Samples(from: sampleBuffer) else {
            onFailure()
            return
        }
        onSamples(samples)
    }
}
