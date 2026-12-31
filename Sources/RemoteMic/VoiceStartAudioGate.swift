import CoreAudio
import Foundation

enum VoiceStartAudioSource: String, Equatable {
    case appleRemote = "apple_remote"
    case xiaomiBluetooth = "xiaomi_bluetooth"
}

enum VoiceStartAudioGateReleaseReason: String, Equatable {
    case readerOpened = "reader_opened"
    case readerUnavailable = "reader_unavailable"
    case timeout = "timeout"
    case observationExpired = "observation_expired"
    case stopped = "stopped"
    case bufferOverflow = "buffer_overflow"
}

struct VoiceStartAudioGateRelease: Equatable {
    let source: VoiceStartAudioSource
    let reason: VoiceStartAudioGateReleaseReason
    let samples: [Int16]
    let bufferedBatchCount: Int
    let waitedMilliseconds: Int
}

enum VoiceStartAudioGateAppendOutcome: Equatable {
    case passThrough
    case buffered
    case release(VoiceStartAudioGateRelease)
}

enum VoiceStartAudioGatePolicy {
    /// Candidate fallback budget. HAL activity does not establish when a
    /// particular voice tool starts consuming the session.
    static let maximumWait: TimeInterval = 0.8
    /// If no PCM arrives, stop polling after this window and open the gate so
    /// a late first sample does not wait another fallback interval.
    static let maximumObservationWait: TimeInterval = 1.2
    static let pollInterval: TimeInterval = 0.04
    static let maximumBufferedSampleCount = 24_000
}

/// Buffers the opening PCM of a virtual-audio session until the voice tool opens
/// the virtual microphone. The gate is pure state: callers supply time and the
/// current reader observation, so ordering, timeout, overflow, and stop flush
/// behavior are deterministic in tests.
struct VoiceStartAudioGate {
    private enum State: Equatable {
        case idle
        case waiting
        case released
    }

    private let configuredMaximumWait: TimeInterval
    private var maximumWait: TimeInterval
    private let maximumObservationWait: TimeInterval
    private let maximumSampleCount: Int
    private var state: State = .idle
    private var beganAt: TimeInterval?
    private var firstSampleAt: TimeInterval?
    private var bufferedSamples: [Int16] = []
    private var bufferedBatches = 0
    private var recordingStarted = false
    private(set) var source: VoiceStartAudioSource?
    private(set) var deviceUID: String = VirtualMicrophonePolicy.deviceUID

    init(
        maximumWait: TimeInterval = VoiceStartAudioGatePolicy.maximumWait,
        maximumObservationWait: TimeInterval = VoiceStartAudioGatePolicy.maximumObservationWait,
        maximumSampleCount: Int = VoiceStartAudioGatePolicy.maximumBufferedSampleCount
    ) {
        self.configuredMaximumWait = maximumWait
        self.maximumWait = maximumWait
        self.maximumObservationWait = maximumObservationWait
        self.maximumSampleCount = maximumSampleCount
    }

    var isWaiting: Bool { state == .waiting }
    var isReleased: Bool { state == .released }
    var isObserving: Bool { isWaiting && beganAt != nil }
    var bufferedSampleCount: Int { bufferedSamples.count }
    var bufferedBatchCount: Int { bufferedBatches }

    mutating func begin(
        source: VoiceStartAudioSource,
        deviceUID: String,
        now: TimeInterval,
        startsObserving: Bool = true
    ) {
        self.source = source
        self.deviceUID = deviceUID
        self.maximumWait = configuredMaximumWait
        state = .waiting
        recordingStarted = false
        beganAt = startsObserving ? now : nil
        firstSampleAt = nil
        bufferedSamples.removeAll(keepingCapacity: true)
        bufferedBatches = 0
    }

    /// Recording can start before the virtual output is configured. Return
    /// the pre-session prefix once and keep its playback copy in order.
    mutating func startRecording() -> [Int16] {
        guard isWaiting, !recordingStarted else { return [] }
        recordingStarted = true
        return bufferedSamples
    }

    var configurationOverflow: Bool {
        isWaiting && !isObserving && bufferedSampleCount > 32_000
    }

    mutating func startObserving(now: TimeInterval) {
        guard isWaiting, !isObserving else { return }
        beganAt = now
        if !bufferedSamples.isEmpty { firstSampleAt = now }
    }

    mutating func updateDeviceUID(_ deviceUID: String) {
        self.deviceUID = deviceUID
    }

    /// Extends the reader wait for the current session only. The next `begin`
    /// resets back to the configured default.
    mutating func extendWait(to interval: TimeInterval) {
        maximumWait = max(maximumWait, interval)
    }

    var maximumWaitMilliseconds: Int {
        Int((maximumWait * 1_000).rounded())
    }

    mutating func append(
        _ samples: [Int16],
        now: TimeInterval
    ) -> VoiceStartAudioGateAppendOutcome {
        guard state == .waiting else { return .passThrough }
        guard !samples.isEmpty else { return .passThrough }
        guard beganAt != nil else {
            if firstSampleAt == nil { firstSampleAt = now }
            bufferedSamples.append(contentsOf: samples)
            bufferedBatches += 1
            return .buffered
        }
        if firstSampleAt == nil {
            if let beganAt, now - beganAt >= maximumObservationWait {
                bufferedSamples.append(contentsOf: samples)
                bufferedBatches += 1
                return .release(release(reason: .observationExpired, now: now))
            }
            firstSampleAt = now
        }
        let elapsed = now - (firstSampleAt ?? now)
        if elapsed >= maximumWait {
            bufferedSamples.append(contentsOf: samples)
            bufferedBatches += 1
            return .release(release(reason: .timeout, now: now))
        }
        if bufferedSamples.count + samples.count > maximumSampleCount {
            bufferedSamples.append(contentsOf: samples)
            bufferedBatches += 1
            return .release(release(reason: .bufferOverflow, now: now))
        }
        bufferedSamples.append(contentsOf: samples)
        bufferedBatches += 1
        return .buffered
    }

    mutating func poll(
        now: TimeInterval,
        readerOpen: Bool?
    ) -> VoiceStartAudioGateRelease? {
        guard state == .waiting, let beganAt else { return nil }
        if bufferedSamples.count > maximumSampleCount {
            return release(reason: .bufferOverflow, now: now)
        }
        if readerOpen == true {
            return release(reason: .readerOpened, now: now)
        }
        if readerOpen == nil {
            return release(reason: .readerUnavailable, now: now)
        }
        if let firstSampleAt {
            guard now - firstSampleAt >= maximumWait else { return nil }
            return release(reason: .timeout, now: now)
        }
        guard now - beganAt >= maximumObservationWait else { return nil }
        return release(reason: .observationExpired, now: now)
    }

    /// Stops waiting and returns buffered PCM so the caller can enqueue it
    /// before requesting an audio drain. Late tail PCM then passes through.
    mutating func flushForStop(
        reason: VoiceStartAudioGateReleaseReason,
        now: TimeInterval
    ) -> VoiceStartAudioGateRelease? {
        guard state == .waiting else { return nil }
        guard !bufferedSamples.isEmpty else {
            _ = release(reason: reason, now: now)
            return nil
        }
        return release(reason: reason, now: now)
    }

    mutating func cancel() {
        state = .idle
        beganAt = nil
        firstSampleAt = nil
        bufferedSamples.removeAll(keepingCapacity: true)
        bufferedBatches = 0
    }

    private mutating func release(
        reason: VoiceStartAudioGateReleaseReason,
        now: TimeInterval
    ) -> VoiceStartAudioGateRelease {
        let samples = bufferedSamples
        let batchCount = bufferedBatches
        let reference = firstSampleAt ?? beganAt ?? now
        let waitedMilliseconds = max(0, Int(((now - reference) * 1_000).rounded()))
        bufferedSamples.removeAll(keepingCapacity: true)
        bufferedBatches = 0
        state = .released
        return VoiceStartAudioGateRelease(
            source: source ?? .appleRemote,
            reason: reason,
            samples: samples,
            bufferedBatchCount: batchCount,
            waitedMilliseconds: waitedMilliseconds
        )
    }
}

struct VoiceStartAudioProcess: Equatable {
    let processID: Int32
    let isRunningInput: Bool
    let inputDeviceUIDs: [String]
}

enum VoiceStartAudioReaderPolicy {
    static func observation(
        deviceUID: String,
        processes: [VoiceStartAudioProcess?]
    ) -> Bool? {
        if hasReader(deviceUID: deviceUID, processes: processes.compactMap({ $0 })) { return true }
        return processes.contains(nil) ? nil : false
    }

    static func hasReader(
        deviceUID: String,
        processes: [VoiceStartAudioProcess]
    ) -> Bool {
        guard !deviceUID.isEmpty else { return false }
        return processes.contains { process in
            process.isRunningInput && process.inputDeviceUIDs.contains(deviceUID)
        }
    }
}

enum VoiceStartAudioReaderDevicePolicy {
    static let blackHoleDeviceUID = "BlackHole2ch_UID"

    /// An active route supersedes the stored preference. An unsupported
    /// output has no known corresponding input, so bypass observation.
    static func readerDeviceUID(selectedUID: String, activeUID: String?) -> String {
        let uid = activeUID ?? selectedUID
        return uid == VirtualMicrophonePolicy.deviceUID || uid == blackHoleDeviceUID ? uid : ""
    }
}

/// Public CoreAudio process observation used by the reader-open gate. The
/// function only reads HAL properties; it does not inspect any other app's
/// private data or files. A nil result means the OS does not expose the
/// process-object API, so the gate opens immediately instead of waiting for a
/// reader that can never be observed.
enum VoiceStartVirtualAudioReader {
    static func isReaderOpen(deviceUID: String) -> Bool {
        probeReader(deviceUID: deviceUID) == true
    }

    static func probeReader(deviceUID: String) -> Bool? {
        guard !deviceUID.isEmpty else { return nil }
        guard let processIDs = objectIDs(
            objectID: AudioObjectID(kAudioObjectSystemObject),
            selector: kAudioHardwarePropertyProcessObjectList,
            scope: kAudioObjectPropertyScopeGlobal
        ) else { return nil }
        let processes = runningInputProcesses(
            processIDs: processIDs,
            excludingProcessID: getpid()
        )
        return VoiceStartAudioReaderPolicy.observation(
            deviceUID: deviceUID,
            processes: processes
        )
    }

    private static func runningInputProcesses(
        processIDs: [AudioObjectID],
        excludingProcessID: Int32?
    ) -> [VoiceStartAudioProcess?] {
        var processes: [VoiceStartAudioProcess?] = []
        for processID in processIDs {
            guard let running = uint32Value(
                objectID: processID,
                selector: kAudioProcessPropertyIsRunningInput,
                scope: kAudioObjectPropertyScopeGlobal
            ) else {
                processes.append(nil)
                continue
            }
            guard running != 0 else { continue }
            guard let runningPID = pidValue(objectID: processID) else {
                processes.append(nil)
                continue
            }
            if let excludingProcessID, runningPID == excludingProcessID { continue }
            guard let deviceIDs = objectIDs(
                objectID: processID,
                selector: kAudioProcessPropertyDevices,
                scope: kAudioObjectPropertyScopeInput
            ) else {
                processes.append(nil)
                continue
            }
            let uids = deviceIDs.compactMap { deviceID in
                stringValue(
                    objectID: deviceID,
                    selector: kAudioDevicePropertyDeviceUID,
                    scope: kAudioObjectPropertyScopeGlobal
                )
            }
            if uids.count != deviceIDs.count { processes.append(nil) }
            processes.append(VoiceStartAudioProcess(
                processID: runningPID,
                isRunningInput: true,
                inputDeviceUIDs: uids
            ))
        }
        return processes
    }

    private static func uint32Value(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope
    ) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value) == noErr
            ? value
            : nil
    }

    private static func pidValue(objectID: AudioObjectID) -> Int32? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        return AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value) == noErr
            ? value
            : nil
    }

    private static func stringValue(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope
    ) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func objectIDs(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope
    ) -> [AudioObjectID]? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(objectID, &address, 0, nil, &size) == noErr else {
            return nil
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        guard count > 0 else { return [] }
        var values = [AudioObjectID](repeating: 0, count: count)
        let status = values.withUnsafeMutableBufferPointer { buffer -> OSStatus in
            guard let baseAddress = buffer.baseAddress else { return OSStatus(-1) }
            return AudioObjectGetPropertyData(
                objectID,
                &address,
                0,
                nil,
                &size,
                baseAddress
            )
        }
        guard status == noErr else { return nil }
        return Array(values.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }
}
