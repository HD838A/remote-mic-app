import CoreAudio
import Foundation

enum VoiceStartAudioSource: String, Equatable {
    case appleRemote = "apple_remote"
    case xiaomiBluetooth = "xiaomi_bluetooth"
}

enum VoiceStartAudioGateReleaseReason: String, Equatable {
    case readerOpened = "reader_opened"
    case timeout = "timeout"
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
    /// Fallback only. The voice tool has been measured opening the virtual
    /// input 0–0.7 s after the voice key; keep enough margin when the first PCM
    /// arrives before input-source preparation finishes. A reader that opens
    /// earlier releases the buffered PCM immediately.
    static let maximumWait: TimeInterval = 0.8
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

    private let maximumWait: TimeInterval
    private let maximumSampleCount: Int
    private var state: State = .idle
    private var beganAt: TimeInterval?
    private var firstSampleAt: TimeInterval?
    private var bufferedSamples: [Int16] = []
    private var bufferedBatches = 0
    private(set) var source: VoiceStartAudioSource?
    private(set) var deviceUID: String = VirtualMicrophonePolicy.deviceUID

    init(
        maximumWait: TimeInterval = VoiceStartAudioGatePolicy.maximumWait,
        maximumSampleCount: Int = VoiceStartAudioGatePolicy.maximumBufferedSampleCount
    ) {
        self.maximumWait = maximumWait
        self.maximumSampleCount = maximumSampleCount
    }

    var isWaiting: Bool { state == .waiting }
    var isReleased: Bool { state == .released }
    var bufferedSampleCount: Int { bufferedSamples.count }
    var bufferedBatchCount: Int { bufferedBatches }

    mutating func begin(
        source: VoiceStartAudioSource,
        deviceUID: String,
        now: TimeInterval
    ) {
        self.source = source
        self.deviceUID = deviceUID.isEmpty ? VirtualMicrophonePolicy.deviceUID : deviceUID
        state = .waiting
        beganAt = now
        firstSampleAt = nil
        bufferedSamples.removeAll(keepingCapacity: true)
        bufferedBatches = 0
    }

    mutating func updateDeviceUID(_ deviceUID: String) {
        guard !deviceUID.isEmpty else { return }
        self.deviceUID = deviceUID
    }

    mutating func append(
        _ samples: [Int16],
        now: TimeInterval
    ) -> VoiceStartAudioGateAppendOutcome {
        guard state == .waiting else { return .passThrough }
        guard !samples.isEmpty else { return .passThrough }
        if firstSampleAt == nil {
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
        readerOpen: Bool
    ) -> VoiceStartAudioGateRelease? {
        guard state == .waiting else { return nil }
        if readerOpen {
            return release(reason: .readerOpened, now: now)
        }
        guard let firstSampleAt else { return nil }
        guard now - firstSampleAt >= maximumWait else { return nil }
        return release(reason: .timeout, now: now)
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

/// Public CoreAudio process observation used by the reader-open gate. The
/// function only reads HAL properties; it does not inspect any other app's
/// private data or files.
enum VoiceStartVirtualAudioReader {
    static func isReaderOpen(deviceUID: String) -> Bool {
        let processes = runningInputProcesses()
        return VoiceStartAudioReaderPolicy.hasReader(
            deviceUID: deviceUID,
            processes: processes
        )
    }

    static func runningInputProcesses() -> [VoiceStartAudioProcess] {
        let processIDs = objectIDs(
            objectID: AudioObjectID(kAudioObjectSystemObject),
            selector: kAudioHardwarePropertyProcessObjectList,
            scope: kAudioObjectPropertyScopeGlobal
        )
        var processes: [VoiceStartAudioProcess] = []
        for processID in processIDs {
            guard (uint32Value(
                objectID: processID,
                selector: kAudioProcessPropertyIsRunningInput,
                scope: kAudioObjectPropertyScopeGlobal
            ) ?? 0) != 0 else { continue }
            let deviceIDs = objectIDs(
                objectID: processID,
                selector: kAudioProcessPropertyDevices,
                scope: kAudioObjectPropertyScopeInput
            )
            let uids = deviceIDs.compactMap { deviceID in
                stringValue(
                    objectID: deviceID,
                    selector: kAudioDevicePropertyDeviceUID,
                    scope: kAudioObjectPropertyScopeGlobal
                )
            }
            processes.append(VoiceStartAudioProcess(
                processID: pidValue(objectID: processID) ?? -1,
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
    ) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(objectID, &address, 0, nil, &size) == noErr,
              size > 0
        else { return [] }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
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
        return status == noErr ? values : []
    }
}
