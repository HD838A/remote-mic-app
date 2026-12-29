import AVFoundation
import AudioExceptionGuard
import AudioToolbox
import CoreAudio
import Foundation

struct AudioDeviceInfo: Identifiable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
}

struct VirtualAudioDeviceLevelObservation: Equatable {
    var mute: Bool?
    var volume: Float32?

    func requiresAudibilityRepair(targetVolume: Float32) -> Bool {
        VirtualAudioDeviceLevelPolicy.requiresUnmute(mute: mute) ||
            VirtualAudioDeviceLevelPolicy.requiresVolumeAdjustment(volume: volume, target: targetVolume)
    }
}

struct VirtualAudioDeviceAudibilitySnapshot: Equatable {
    var output = VirtualAudioDeviceLevelObservation()
    var input = VirtualAudioDeviceLevelObservation()

    func requiresAudibilityRepair(targetVolume: Float32) -> Bool {
        output.requiresAudibilityRepair(targetVolume: targetVolume) ||
            input.requiresAudibilityRepair(targetVolume: targetVolume)
    }

    var hasObservation: Bool {
        output.mute != nil || output.volume != nil || input.mute != nil || input.volume != nil
    }

    func diagnostic(targetVolume: Float32) -> String {
        "output_mute=\(Self.optionalBoolean(output.mute)) " +
            "output_volume_scalar=\(Self.optionalScalar(output.volume)) " +
            "output_volume_matches_target=\(Self.optionalBoolean(output.volume.map { !VirtualAudioDeviceLevelPolicy.requiresVolumeAdjustment(volume: $0, target: targetVolume) })) " +
            "input_mute=\(Self.optionalBoolean(input.mute)) " +
            "input_volume_scalar=\(Self.optionalScalar(input.volume)) " +
            "input_volume_matches_target=\(Self.optionalBoolean(input.volume.map { !VirtualAudioDeviceLevelPolicy.requiresVolumeAdjustment(volume: $0, target: targetVolume) })) " +
            "target_volume_scalar=\(Self.optionalScalar(targetVolume))"
    }

    private static func optionalBoolean(_ value: Bool?) -> String {
        value.map(String.init) ?? "unknown"
    }

    private static func optionalScalar(_ value: Float32?) -> String {
        guard let value, value.isFinite else { return "unknown" }
        let rounded = (Double(value) * 1_000).rounded() / 1_000
        return String(rounded)
    }
}

struct VirtualAudioDeviceAudibilityRepairResult: Equatable {
    var applicable = false
    var before = VirtualAudioDeviceAudibilitySnapshot()
    var after = VirtualAudioDeviceAudibilitySnapshot()
    var unmuteAttempted = false
    var volumeAdjustmentAttempted = false
    var writeFailed = false
    var targetVolume: Float32 = 1

    var isReady: Bool {
        guard applicable, !writeFailed else { return !applicable }
        guard after.hasObservation else { return true }
        return !after.requiresAudibilityRepair(targetVolume: targetVolume)
    }
}

extension VirtualAudioDeviceDiagnosticKind {
    static func classify(_ device: AudioDeviceInfo?) -> Self {
        guard let device else { return .unavailable }
        if device.uid == "MiRemoteV2ch_UID" || device.name == "MiRemoteV 2ch" {
            return .miRemoteV2ch
        }
        if device.uid == "BlackHole2ch_UID" || device.name == "BlackHole 2ch" {
            return .blackHole2ch
        }
        return .other
    }
}

enum VoiceOutputDevicePolicy {
    /// 只有 SayAll 内置驱动与 BlackHole 2ch 能承接遥控器语音；普通扬声器不满足语音工具收音。
    static func hasCompatibleDevice(in devices: [AudioDeviceInfo]) -> Bool {
        devices.contains { device in
            switch VirtualAudioDeviceDiagnosticKind.classify(device) {
            case .miRemoteV2ch, .blackHole2ch:
                return true
            case .unavailable, .other:
                return false
            }
        }
    }
}

enum VirtualAudioSelectionRecoverySource: String, Equatable {
    case currentSelection = "current_selection"
    case rememberedSelection = "remembered_selection"
    case uniqueHistoricalCandidate = "unique_historical_candidate"
    case none
}

enum VirtualAudioSelectionRecoveryReason: String, Equatable {
    case noHistory = "no_history"
    case rememberedDeviceUnavailable = "remembered_device_unavailable"
    case rememberedDeviceUnsupported = "remembered_device_unsupported"
    case noSupportedCandidate = "no_supported_candidate"
    case multipleSupportedCandidates = "multiple_supported_candidates"
}

struct VirtualAudioSelectionRecoveryDecision: Equatable {
    let uid: String?
    let source: VirtualAudioSelectionRecoverySource
    let reason: VirtualAudioSelectionRecoveryReason?
    let kind: VirtualAudioDeviceDiagnosticKind
    let supportedCandidateCount: Int
}

enum VirtualAudioSelectionRecoveryPolicy {
    static func resolve(
        selectedUID: String,
        rememberedUID: String,
        availableDevices: [AudioDeviceInfo],
        hasHistoricalConfiguration: Bool
    ) -> VirtualAudioSelectionRecoveryDecision {
        let supported = availableDevices.filter {
            switch VirtualAudioDeviceDiagnosticKind.classify($0) {
            case .miRemoteV2ch, .blackHole2ch: return true
            case .other, .unavailable: return false
            }
        }

        if !selectedUID.isEmpty {
            let selectedDevice = availableDevices.first { $0.uid == selectedUID }
            return VirtualAudioSelectionRecoveryDecision(
                uid: selectedUID,
                source: .currentSelection,
                reason: nil,
                kind: VirtualAudioDeviceDiagnosticKind.classify(selectedDevice),
                supportedCandidateCount: supported.count
            )
        }

        if !rememberedUID.isEmpty {
            let rememberedDevice = availableDevices.first { $0.uid == rememberedUID }
            let kind = VirtualAudioDeviceDiagnosticKind.classify(rememberedDevice)
            if rememberedDevice == nil {
                return VirtualAudioSelectionRecoveryDecision(
                    uid: nil,
                    source: .none,
                    reason: .rememberedDeviceUnavailable,
                    kind: .unavailable,
                    supportedCandidateCount: supported.count
                )
            }
            guard kind == .miRemoteV2ch || kind == .blackHole2ch else {
                return VirtualAudioSelectionRecoveryDecision(
                    uid: nil,
                    source: .none,
                    reason: .rememberedDeviceUnsupported,
                    kind: kind,
                    supportedCandidateCount: supported.count
                )
            }
            return VirtualAudioSelectionRecoveryDecision(
                uid: rememberedDevice?.uid,
                source: .rememberedSelection,
                reason: nil,
                kind: kind,
                supportedCandidateCount: supported.count
            )
        }

        guard hasHistoricalConfiguration else {
            return VirtualAudioSelectionRecoveryDecision(
                uid: nil,
                source: .none,
                reason: .noHistory,
                kind: .unavailable,
                supportedCandidateCount: supported.count
            )
        }
        guard supported.count == 1, let candidate = supported.first else {
            return VirtualAudioSelectionRecoveryDecision(
                uid: nil,
                source: .none,
                reason: supported.isEmpty ? .noSupportedCandidate : .multipleSupportedCandidates,
                kind: .unavailable,
                supportedCandidateCount: supported.count
            )
        }
        return VirtualAudioSelectionRecoveryDecision(
            uid: candidate.uid,
            source: .uniqueHistoricalCandidate,
            reason: nil,
            kind: VirtualAudioDeviceDiagnosticKind.classify(candidate),
            supportedCandidateCount: supported.count
        )
    }

    /// A user-initiated recovery may configure a remembered candidate without
    /// persisting it first. Only persist the candidate after configuration
    /// succeeds and the user has not picked another selection meanwhile.
    static func userRecoveryRestoredUID(
        configured: Bool,
        candidateUID: String?,
        candidateKind: VirtualAudioDeviceDiagnosticKind,
        currentSelectedUID: String
    ) -> String? {
        guard configured,
              let candidateUID,
              !candidateUID.isEmpty,
              candidateKind == .miRemoteV2ch || candidateKind == .blackHole2ch,
              currentSelectedUID.isEmpty
        else { return nil }
        return candidateUID
    }
}

struct UserAudioRecoveryRequest: Equatable {
    let generation: UInt64
    let selectionRevision: UInt64
    let selectedUID: String
}

enum UserAudioRecoveryRequestGate {
    enum EnumerationOutcome: Equatable {
        case proceed
        case cancelled(reason: String)
    }

    static func begin(
        generation: UInt64,
        selectionRevision: UInt64,
        selectedUID: String = ""
    ) -> UserAudioRecoveryRequest {
        UserAudioRecoveryRequest(
            generation: generation,
            selectionRevision: selectionRevision,
            selectedUID: selectedUID
        )
    }

    static func activeRequestCanServeAudioPreparation(
        request: UserAudioRecoveryRequest?,
        currentSelectedUID: String,
        currentSelectionRevision: UInt64
    ) -> Bool {
        guard let request else { return false }
        return currentSelectedUID == request.selectedUID &&
            currentSelectionRevision == request.selectionRevision
    }

    /// A device enumeration runs asynchronously after the user clicks recovery.
    /// The request is only valid while it is still active, the app is running,
    /// audio is not busy, and the user has not changed the selection (including
    /// clearing, selecting another device, and disabling output again).
    static func enumerationOutcome(
        request: UserAudioRecoveryRequest,
        activeRequest: UserAudioRecoveryRequest?,
        started: Bool,
        currentSelectionRevision: UInt64,
        selectedUID: String,
        isStreaming: Bool,
        isPlayingTestTone: Bool,
        systemSuspended: Bool
    ) -> EnumerationOutcome {
        guard let activeRequest, activeRequest == request else {
            return .cancelled(reason: "superseded")
        }
        guard selectedUID.isEmpty,
              selectedUID == request.selectedUID,
              currentSelectionRevision == request.selectionRevision else {
            return .cancelled(reason: "selection_changed")
        }
        guard started else {
            return .cancelled(reason: "app_stopped")
        }
        guard !systemSuspended else {
            return .cancelled(reason: "system_suspended")
        }
        guard !isStreaming, !isPlayingTestTone else {
            return .cancelled(reason: "audio_in_use")
        }
        return .proceed
    }

    static func restoredUIDAfterConfiguration(
        configured: Bool,
        candidateUID: String?,
        candidateKind: VirtualAudioDeviceDiagnosticKind,
        currentSelectedUID: String,
        currentSelectionRevision: UInt64,
        systemSuspended: Bool,
        request: UserAudioRecoveryRequest
    ) -> String? {
        guard !systemSuspended,
              currentSelectionRevision == request.selectionRevision
        else { return nil }
        return VirtualAudioSelectionRecoveryPolicy.userRecoveryRestoredUID(
            configured: configured,
            candidateUID: candidateUID,
            candidateKind: candidateKind,
            currentSelectedUID: currentSelectedUID
        )
    }

    static func configurationFailureReason(
        ready: Bool,
        candidateUID: String,
        currentSelectedUID: String,
        currentSelectionRevision: UInt64,
        systemSuspended: Bool,
        request: UserAudioRecoveryRequest
    ) -> String? {
        if systemSuspended { return "system_suspended" }
        if ready,
           currentSelectedUID == candidateUID,
           currentSelectionRevision != request.selectionRevision {
            // The successful recovery commit itself advanced the revision.
            return nil
        }
        if !currentSelectedUID.isEmpty || currentSelectionRevision != request.selectionRevision {
            return "selection_changed"
        }
        return ready ? "restore_not_committed" : "configure_failed"
    }
}

/// Runs the recovery device enumeration on a one-shot queue and bounds how
/// long the caller waits for it. Core Audio enumeration can block forever, so
/// a timeout releases the recovery action while late results are ignored by
/// the request gate.
final class UserAudioRecoveryEnumerationScheduler: @unchecked Sendable {
    static let defaultTimeout: TimeInterval = AudioEngineStartCoordinator.defaultTimeout
    typealias QueueFactory = (UInt64) -> DispatchQueue

    private let timeout: TimeInterval
    private let queueFactory: QueueFactory
    private let callbackQueue: DispatchQueue
    private let lock = NSLock()
    private var timeoutWorkItem: DispatchWorkItem?

    init(
        timeout: TimeInterval = UserAudioRecoveryEnumerationScheduler.defaultTimeout,
        queueFactory: @escaping QueueFactory = { generation in
            DispatchQueue(
                label: "RemoteMic.voiceRecovery.enumerate.\(generation)",
                qos: .userInitiated
            )
        },
        callbackQueue: DispatchQueue = .main
    ) {
        self.timeout = timeout
        self.queueFactory = queueFactory
        self.callbackQueue = callbackQueue
    }

    func start(
        request: UserAudioRecoveryRequest,
        enumerate: @escaping () -> [AudioDeviceInfo],
        onResult: @escaping ([AudioDeviceInfo], UserAudioRecoveryRequest) -> Void,
        onTimeout: @escaping (UserAudioRecoveryRequest) -> Void
    ) {
        cancel()
        let timeoutItem = DispatchWorkItem { [weak self] in
            self?.clearTimeoutWorkItem()
            onTimeout(request)
        }
        lock.lock()
        timeoutWorkItem = timeoutItem
        lock.unlock()
        callbackQueue.asyncAfter(deadline: .now() + timeout, execute: timeoutItem)
        queueFactory(request.generation).async { [callbackQueue] in
            let devices = enumerate()
            callbackQueue.async { onResult(devices, request) }
        }
    }

    func cancel() {
        lock.lock()
        let item = timeoutWorkItem
        timeoutWorkItem = nil
        lock.unlock()
        item?.cancel()
    }

    private func clearTimeoutWorkItem() {
        lock.lock()
        timeoutWorkItem = nil
        lock.unlock()
    }
}

extension VirtualAudioOutputDiagnosticSnapshot {
    var configurationHealthy: Bool {
        VirtualAudioHealthPolicy.isConfigurationHealthy(
            hasSelectedDevice: selectedDeviceKind != .unavailable,
            engineRunning: engineRunning,
            playerPlaying: playerPlaying,
            boundToSelectedDevice: boundToSelectedDevice == true
        )
    }
}

enum AudioPlayerNodeSafety {
    static func play(_ player: AVAudioPlayerNode) -> Bool {
        RemoteMicTryPlayAudioPlayerNode(player)
    }
}

enum VirtualAudioDrainOutcome: String, Equatable {
    case normal
    case forced
}

enum CoreAudioDeviceCatalog {
    private static let propertyLock = NSRecursiveLock()

    private static let virtualAudioScopes: [AudioObjectPropertyScope] = [
        kAudioDevicePropertyScopeOutput,
        kAudioDevicePropertyScopeInput,
    ]

    /// 输入与输出两个 scope 的音量属性地址。BlackHole 内部共用同一个值，写入时要两个 scope 都覆盖。
    static func volumeAddresses() -> [AudioObjectPropertyAddress] {
        virtualAudioScopes.map {
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: $0,
                mElement: kAudioObjectPropertyElementMain
            )
        }
    }

    static func outputDevices() -> [AudioDeviceInfo] {
        withPropertyLock {
            devicesLocked(scope: kAudioDevicePropertyScopeOutput)
        }
    }

    static func inputDevices() -> [AudioDeviceInfo] {
        withPropertyLock {
            devicesLocked(scope: kAudioDevicePropertyScopeInput)
        }
    }

    private static func devicesLocked(scope: AudioObjectPropertyScope) -> [AudioDeviceInfo] {
        var seenUIDs = Set<String>()
        return allDeviceIDsLocked().compactMap { deviceID in
            guard channelCount(for: deviceID, scope: scope) > 0 else { return nil }
            return deviceInfo(for: deviceID)
        }
        .filter(shouldPresentToUser)
        .filter { seenUIDs.insert($0.uid).inserted }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func allDeviceIDsLocked() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size
        ) == noErr else { return [] }

        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        guard count > 0 else { return [] }
        var deviceIDs = Array(repeating: AudioDeviceID(0), count: count)
        let result = deviceIDs.withUnsafeMutableBufferPointer { buffer -> OSStatus in
            guard let baseAddress = buffer.baseAddress else { return OSStatus(-1) }
            return AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                0,
                nil,
                &size,
                baseAddress
            )
        }
        return result == noErr ? deviceIDs : []
    }

    /// AVAudioEngine can publish a process-private aggregate while an engine is
    /// alive. It is a routing implementation detail, not a user-selectable
    /// device. Keep it out of settings and onboarding lists.
    static func shouldPresentToUser(_ device: AudioDeviceInfo) -> Bool {
        !device.uid.hasPrefix("CADefaultDeviceAggregate-")
    }

    static func deviceInfo(for deviceID: AudioDeviceID) -> AudioDeviceInfo? {
        withPropertyLock {
            guard deviceID != kAudioObjectUnknown,
                  let uid = stringProperty(deviceID, selector: kAudioDevicePropertyDeviceUID),
                  let name = stringProperty(deviceID, selector: kAudioObjectPropertyName)
            else { return nil }
            return AudioDeviceInfo(id: deviceID, uid: uid, name: name)
        }
    }

    static func routeDiagnostic() -> String {
        withPropertyLock {
            let input = defaultDevice(selector: kAudioHardwarePropertyDefaultInputDevice)
            let output = defaultDevice(selector: kAudioHardwarePropertyDefaultOutputDevice)
            let systemOutput = defaultDevice(selector: kAudioHardwarePropertyDefaultSystemOutputDevice)
            return "default_input={\(deviceDiagnostic(input))} " +
                "default_output={\(deviceDiagnostic(output))} " +
                "default_system_output={\(deviceDiagnostic(systemOutput))}"
        }
    }

    /// Captures both sides of the physical routing question during a voice
    /// session: which devices this process is actually rendering to, and which
    /// other processes have active CoreAudio output. AVAudioEngine can publish
    /// a process-private aggregate containing the default physical devices, so
    /// `CurrentDevice` alone cannot prove who drives the speakers.
    static func routeIOObservation() -> AudioRouteIOObservation {
        withPropertyLock {
            let deviceIDs = allDeviceIDsLocked()
            var deviceInfos: [AudioDeviceID: AudioDeviceInfo] = [:]
            var deviceInfosByUID: [String: AudioDeviceInfo] = [:]
            var deviceKinds: [AudioDeviceID: String] = [:]
            for deviceID in deviceIDs {
                guard let info = deviceInfo(for: deviceID) else { continue }
                deviceInfos[deviceID] = info
                deviceInfosByUID[info.uid] = info
                deviceKinds[deviceID] = AudioRouteIODeviceClassifier.classify(
                    info: info,
                    transport: transportType(for: deviceID),
                    inputChannels: channelCount(
                        for: deviceID,
                        scope: kAudioDevicePropertyScopeInput
                    ),
                    outputChannels: channelCount(
                        for: deviceID,
                        scope: kAudioDevicePropertyScopeOutput
                    )
                )
            }
            func ioDevice(for deviceID: AudioDeviceID) -> AudioRouteIODevice? {
                guard let kind = deviceKinds[deviceID] else { return nil }
                return AudioRouteIODevice(id: deviceID, kind: kind)
            }

            let currentPID = getpid()
            let ownAggregatePrefix = "CADefaultDeviceAggregate-\(currentPID)-"
            let ownAggregates: [AudioRouteIOAggregate] = deviceIDs.compactMap { deviceID in
                guard let info = deviceInfos[deviceID],
                      info.uid.hasPrefix(ownAggregatePrefix)
                else { return nil }
                let subdevices = stringArrayPropertyLocked(
                    deviceID,
                    selector: kAudioAggregateDevicePropertyFullSubDeviceList
                )?.compactMap { uid -> AudioRouteIODevice? in
                    guard let subdevice = deviceInfosByUID[uid],
                          let kind = deviceKinds[subdevice.id]
                    else { return nil }
                    return AudioRouteIODevice(id: subdevice.id, kind: kind)
                }.sorted { $0.id < $1.id } ?? []
                return AudioRouteIOAggregate(
                    id: deviceID,
                    processRunning: (uint32PropertyLocked(
                        deviceID,
                        selector: kAudioDevicePropertyDeviceIsRunning,
                        scope: kAudioObjectPropertyScopeGlobal
                    ) ?? 0) != 0,
                    somewhereRunning: (uint32PropertyLocked(
                        deviceID,
                        selector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                        scope: kAudioObjectPropertyScopeGlobal
                    ) ?? 0) != 0,
                    subdevices: subdevices
                )
            }.sorted { $0.id < $1.id }

            var observation = AudioRouteIOObservation()
            observation.ownAggregates = ownAggregates
            observation.defaultOutput = defaultDevice(
                selector: kAudioHardwarePropertyDefaultOutputDevice
            ).flatMap { ioDevice(for: $0.id) }
            observation.defaultSystemOutput = defaultDevice(
                selector: kAudioHardwarePropertyDefaultSystemOutputDevice
            ).flatMap { ioDevice(for: $0.id) }

            guard let processIDs = objectIDArrayPropertyLocked(
                AudioObjectID(kAudioObjectSystemObject),
                selector: kAudioHardwarePropertyProcessObjectList,
                scope: kAudioObjectPropertyScopeGlobal
            ) else {
                observation.processIOAvailable = false
                return observation
            }
            observation.processIOAvailable = true

            var otherOutputsByBundle: [String: [AudioRouteIODevice]] = [:]
            var foundOwnProcess = false
            for processID in processIDs {
                guard (uint32PropertyLocked(
                    processID,
                    selector: kAudioProcessPropertyIsRunningOutput,
                    scope: kAudioObjectPropertyScopeGlobal
                ) ?? 0) != 0 else { continue }
                let pid = pidPropertyLocked(processID, selector: kAudioProcessPropertyPID)
                let bundleIdentifier = stringProperty(
                    processID,
                    selector: kAudioProcessPropertyBundleID
                ).flatMap { $0.isEmpty ? nil : $0 } ?? "unknown"
                let outputs = (objectIDArrayPropertyLocked(
                    processID,
                    selector: kAudioProcessPropertyDevices,
                    scope: kAudioObjectPropertyScopeOutput
                ) ?? []).compactMap(ioDevice(for:)).sorted { $0.id < $1.id }
                if pid == currentPID {
                    foundOwnProcess = true
                    observation.processOutputRunning = true
                    observation.processOutputs = outputs
                    continue
                }
                guard outputs.contains(where: {
                    $0.kind != "sayall_virtual" && $0.kind != "blackhole_virtual"
                }) else { continue }
                let existing = otherOutputsByBundle[bundleIdentifier] ?? []
                otherOutputsByBundle[bundleIdentifier] = existing + outputs.filter {
                    !existing.contains($0)
                }
            }
            if !foundOwnProcess {
                observation.processOutputRunning = false
                observation.processOutputs = []
            }
            let sortedOtherProcesses = otherOutputsByBundle.keys.sorted().map { bundleIdentifier in
                AudioRouteIOOutputProcess(
                    bundleIdentifier: bundleIdentifier,
                    outputs: (otherOutputsByBundle[bundleIdentifier] ?? [])
                        .sorted { $0.id < $1.id }
                )
            }
            observation.otherOutputProcessCount = sortedOtherProcesses.count
            observation.otherOutputProcesses = Array(sortedOtherProcesses.prefix(8))
            return observation
        }
    }

    static func defaultInputDevice() -> AudioDeviceInfo? {
        withPropertyLock {
            defaultDevice(selector: kAudioHardwarePropertyDefaultInputDevice)
        }
    }

    static func setDefaultInputDevice(_ device: AudioDeviceInfo) -> OSStatus {
        withPropertyLock {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultInputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var deviceID = device.id
            return AudioObjectSetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                0,
                nil,
                UInt32(MemoryLayout<AudioDeviceID>.size),
                &deviceID
            )
        }
    }

    static func preferredFallbackInput(
        excludingUID excludedUID: String,
        preferredUID: String? = nil
    ) -> AudioDeviceInfo? {
        let devices = inputDevices()
        let builtInDeviceIDs = Set(devices.compactMap { device in
            transportType(for: device.id) == kAudioDeviceTransportTypeBuiltIn ? device.id : nil
        })
        return DefaultInputFallbackPolicy.preferredFallback(
            in: devices,
            excludingUID: excludedUID,
            builtInDeviceIDs: builtInDeviceIDs,
            preferredUID: preferredUID
        )
    }

    static func outputDevicesDiagnostic(_ devices: [AudioDeviceInfo]) -> String {
        devices.map(deviceDiagnostic).joined(separator: " | ")
    }

    static func deviceDiagnostic(_ device: AudioDeviceInfo?) -> String {
        guard let device else { return "none" }
        return "name=\(device.name) id=\(device.id)"
    }

    static func virtualAudioAudibilitySnapshot(
        for device: AudioDeviceInfo?
    ) -> VirtualAudioDeviceAudibilitySnapshot {
        guard let device else { return .init() }
        let kind = VirtualAudioDeviceDiagnosticKind.classify(device)
        guard kind == .miRemoteV2ch || kind == .blackHole2ch else { return .init() }
        return withPropertyLock {
            virtualAudioAudibilitySnapshotLocked(for: device.id)
        }
    }

    /// 把虚拟设备的主音量写成交付的目标值，并解除静音。
    ///
    /// BlackHole 的输入与输出 scope 共用同一个主音量，两处都写只是保持与驱动实际行为一致，
    /// 也兼容将来把两侧拆开。
    static func applyVirtualAudioDeviceLevel(
        _ device: AudioDeviceInfo,
        targetVolumeScalar: Float32
    ) -> VirtualAudioDeviceAudibilityRepairResult {
        let kind = VirtualAudioDeviceDiagnosticKind.classify(device)
        guard kind == .miRemoteV2ch || kind == .blackHole2ch else {
            return .init()
        }
        let target = min(1, max(0, targetVolumeScalar.isFinite ? targetVolumeScalar : 1))

        return withPropertyLock {
            let before = virtualAudioAudibilitySnapshotLocked(for: device.id)
            var result = VirtualAudioDeviceAudibilityRepairResult(
                applicable: true,
                before: before,
                after: before,
                targetVolume: target
            )

            for scope in virtualAudioScopes {
                let observation = deviceLevelObservationLocked(for: device.id, scope: scope)
                if VirtualAudioDeviceLevelPolicy.requiresUnmute(mute: observation.mute) {
                    result.unmuteAttempted = true
                    if !setUInt32PropertyLocked(
                        device.id,
                        selector: kAudioDevicePropertyMute,
                        scope: scope,
                        value: 0
                    ) {
                        result.writeFailed = true
                    }
                }
                if VirtualAudioDeviceLevelPolicy.requiresVolumeAdjustment(
                    volume: observation.volume,
                    target: target
                ) {
                    result.volumeAdjustmentAttempted = true
                    if !setFloat32PropertyLocked(
                        device.id,
                        selector: kAudioDevicePropertyVolumeScalar,
                        scope: scope,
                        value: target
                    ) {
                        result.writeFailed = true
                    }
                }
            }

            result.after = virtualAudioAudibilitySnapshotLocked(for: device.id)
            return result
        }
    }

    private static func defaultDevice(selector: AudioObjectPropertySelector) -> AudioDeviceInfo? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        ) == noErr else { return nil }
        return deviceInfo(for: deviceID)
    }

    private static func stringProperty(
        _ objectID: AudioObjectID,
        selector: AudioObjectPropertySelector
    ) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(
            objectID,
            &address,
            0,
            nil,
            &size,
            &value
        ) == noErr else { return nil }
        return value?.takeUnretainedValue() as String?
    }

    private static func pidPropertyLocked(
        _ objectID: AudioObjectID,
        selector: AudioObjectPropertySelector
    ) -> pid_t? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        guard AudioObjectGetPropertyData(
            objectID,
            &address,
            0,
            nil,
            &size,
            &value
        ) == noErr else { return nil }
        return value
    }

    private static func objectIDArrayPropertyLocked(
        _ objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope
    ) -> [AudioObjectID]? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            objectID,
            &address,
            0,
            nil,
            &size
        ) == noErr else { return nil }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        guard count > 0 else { return [] }
        var values = Array(repeating: AudioObjectID(0), count: count)
        let result = values.withUnsafeMutableBufferPointer { buffer -> OSStatus in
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
        return result == noErr ? values : nil
    }

    private static func stringArrayPropertyLocked(
        _ objectID: AudioObjectID,
        selector: AudioObjectPropertySelector
    ) -> [String]? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFArray>?
        var size = UInt32(MemoryLayout<Unmanaged<CFArray>?>.size)
        guard AudioObjectGetPropertyData(
            objectID,
            &address,
            0,
            nil,
            &size,
            &value
        ) == noErr, let value else { return nil }
        let array = value.takeRetainedValue()
        let count = CFArrayGetCount(array)
        var result: [String] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(array, index) else { continue }
            let string = Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
            result.append(string)
        }
        return result
    }

    private static func virtualAudioAudibilitySnapshotLocked(
        for deviceID: AudioDeviceID
    ) -> VirtualAudioDeviceAudibilitySnapshot {
        VirtualAudioDeviceAudibilitySnapshot(
            output: deviceLevelObservationLocked(
                for: deviceID,
                scope: kAudioDevicePropertyScopeOutput
            ),
            input: deviceLevelObservationLocked(
                for: deviceID,
                scope: kAudioDevicePropertyScopeInput
            )
        )
    }

    private static func deviceLevelObservationLocked(
        for deviceID: AudioDeviceID,
        scope: AudioObjectPropertyScope
    ) -> VirtualAudioDeviceLevelObservation {
        VirtualAudioDeviceLevelObservation(
            mute: uint32PropertyLocked(
                deviceID,
                selector: kAudioDevicePropertyMute,
                scope: scope
            ).map { $0 != 0 },
            volume: float32PropertyLocked(
                deviceID,
                selector: kAudioDevicePropertyVolumeScalar,
                scope: scope
            )
        )
    }

    private static func uint32PropertyLocked(
        _ objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope
    ) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(
            objectID,
            &address,
            0,
            nil,
            &size,
            &value
        ) == noErr else { return nil }
        return value
    }

    private static func float32PropertyLocked(
        _ objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope
    ) -> Float32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &address) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(
            objectID,
            &address,
            0,
            nil,
            &size,
            &value
        ) == noErr else { return nil }
        return value
    }

    private static func setUInt32PropertyLocked(
        _ objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        value: UInt32
    ) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable = DarwinBoolean(false)
        guard AudioObjectHasProperty(objectID, &address),
              AudioObjectIsPropertySettable(objectID, &address, &settable) == noErr,
              settable.boolValue
        else { return false }
        var mutableValue = value
        return AudioObjectSetPropertyData(
            objectID,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<UInt32>.size),
            &mutableValue
        ) == noErr
    }

    private static func setFloat32PropertyLocked(
        _ objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        value: Float32
    ) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable = DarwinBoolean(false)
        guard AudioObjectHasProperty(objectID, &address),
              AudioObjectIsPropertySettable(objectID, &address, &settable) == noErr,
              settable.boolValue
        else { return false }
        var mutableValue = value
        return AudioObjectSetPropertyData(
            objectID,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<Float32>.size),
            &mutableValue
        ) == noErr
    }

    private static func channelCount(
        for deviceID: AudioDeviceID,
        scope: AudioObjectPropertyScope
    ) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioBufferList>.size)
        else { return 0 }

        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, raw) == noErr else {
            return 0
        }
        let bufferList = UnsafeMutableAudioBufferListPointer(
            raw.assumingMemoryBound(to: AudioBufferList.self)
        )
        return bufferList.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func transportType(for deviceID: AudioDeviceID) -> AudioDevicePropertyID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transportType = AudioDevicePropertyID(0)
        var size = UInt32(MemoryLayout<AudioDevicePropertyID>.size)
        guard AudioObjectGetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            &size,
            &transportType
        ) == noErr else { return nil }
        return transportType
    }

    private static func withPropertyLock<T>(_ operation: () -> T) -> T {
        propertyLock.lock()
        defer { propertyLock.unlock() }
        return operation()
    }
}

struct SystemAudioSuspensionState {
    private(set) var reasons = Set<SystemAudioSuspensionReason>()

    var isSuspended: Bool {
        !reasons.isEmpty
    }

    var diagnostic: String {
        let values = reasons.map(\.rawValue).sorted()
        return values.isEmpty ? "none" : values.joined(separator: ",")
    }

    @discardableResult
    mutating func apply(_ event: SystemAudioLifecycleEvent) -> Bool {
        if event.isSuspending {
            return reasons.insert(event.suspensionReason).inserted
        }
        return reasons.remove(event.suspensionReason) != nil
    }
}

enum VirtualAudioConnectionLifecyclePolicy {
    static func shouldBeActive(
        readyBluetoothBridgeCount: Int,
        bluetoothVoiceActive: Bool,
        mobileVoiceActive: Bool,
        testToneActive: Bool,
        systemSuspended: Bool,
        idleBridgeReleaseDue: Bool = false,
        onboardingPreparationActive: Bool = false
    ) -> Bool {
        if bluetoothVoiceActive || mobileVoiceActive || testToneActive {
            return true
        }
        // Onboarding 音频页需要先证明所选虚拟设备可以配置。该页面没有活跃语音，
        // 遥控器语音链路也可能尚未连接；仅在用户停留于本页时持有临时租约，
        // 让 bridge 状态变化和空闲释放都不能把刚配置好的输出立即释放。
        if onboardingPreparationActive && !systemSuspended {
            return true
        }
        return readyBluetoothBridgeCount > 0 && !systemSuspended && !idleBridgeReleaseDue
    }

    static func shouldScheduleRelease(
        hasPendingRelease: Bool,
        hasAllocatedOutputResources: Bool,
        pendingVoiceBufferCount: Int
    ) -> Bool {
        !hasPendingRelease && (hasAllocatedOutputResources || pendingVoiceBufferCount > 0)
    }
}

/// Whether a debounced `AVAudioEngineConfigurationChange` still needs recovery.
///
/// Reconfiguring the engine emits the same notification as a real route failure. A correctly
/// bound but idle output can therefore create a self-sustaining rebind loop if the stopped engine
/// alone is treated as damage. Active delivery and queued tail audio are different: when either
/// exists, an unhealthy engine still has user audio to protect and must retain the existing
/// recovery behavior.
enum AudioEngineConfigurationChangePolicy {
    static func needsRecovery(
        boundToSelectedDevice: Bool?,
        configurationHealthy: Bool,
        hasActiveAudioSource: Bool,
        pendingVoiceBufferCount: Int
    ) -> Bool {
        guard boundToSelectedDevice == true else { return true }
        if configurationHealthy { return false }
        return hasActiveAudioSource || pendingVoiceBufferCount > 0
    }
}

enum VirtualAudioRecoveryPolicy {
    static func shouldIgnoreDefaultSystemOutputChange(
        details: String,
        configurationHealthy: Bool
    ) -> Bool {
        details == "properties=default_system_output" && configurationHealthy
    }

    /// A default-output change can move an allocated `AVAudioEngine`'s actual
    /// output while `CurrentDevice` still reads back the selected virtual
    /// device. Cached readiness must not survive it.
    static func invalidatesAllocatedOutput(details: String) -> Bool {
        guard let names = details.split(separator: "=", maxSplits: 1).last else {
            return false
        }
        return names.split(separator: ",").contains("default_output")
    }

    /// Only an actually idle allocated output may be invalidated and released
    /// for a default-output change. Active voice sources, including Chromecast,
    /// keep the existing recovery path.
    static func shouldInvalidateIdleAllocatedOutput(
        details: String,
        hasAllocatedOutputResources: Bool,
        isStreaming: Bool,
        chromecastVoiceInFlight: Bool
    ) -> Bool {
        invalidatesAllocatedOutput(details: details) &&
            hasAllocatedOutputResources &&
            !isStreaming &&
            !chromecastVoiceInFlight
    }
}

enum VirtualAudioHealthPolicy {
    static func isPlaybackReady(
        hasSelectedDevice: Bool,
        engineRunning: Bool,
        playerPlaying: Bool
    ) -> Bool {
        hasSelectedDevice && engineRunning && playerPlaying
    }

    static func isConfigurationHealthy(
        hasSelectedDevice: Bool,
        engineRunning: Bool,
        playerPlaying: Bool,
        boundToSelectedDevice: Bool,
        routeInvalidated: Bool = false
    ) -> Bool {
        !routeInvalidated && isPlaybackReady(
            hasSelectedDevice: hasSelectedDevice,
            engineRunning: engineRunning,
            playerPlaying: playerPlaying
        ) && boundToSelectedDevice
    }
}

enum AudioConfigurationResult: Equatable {
    case ready
    case failed
    case timedOut
}

/// Everything the bounded engine worker has to hand back to the serial audio
/// queue. The engine and player are created inside that worker, because
/// `AVAudioEngine()` itself reaches the HAL and can block.
struct BuiltAudioGraph {
    let engine: AVAudioEngine
    let player: AVAudioPlayerNode
    let device: AudioDeviceInfo
}

/// A build step failed for a reason that already knows its user-facing status
/// and its diagnostic line. It is thrown from the bounded worker so the serial
/// queue keeps a single place that writes `status`.
struct AudioGraphConfigurationFailure: Error {
    let status: LocalizedMessage
    let log: String
}

/// Diagnostic snapshot of the bounded build worker: which device it resolved
/// and which stage it reached last. Written by the worker, read by the serial
/// queue when it reports a timeout.
final class AudioGraphBuildTelemetry: @unchecked Sendable {
    private let lock = NSLock()
    private var deviceDescription: String?
    private var lastStage: String?

    func record(deviceDescription: String) {
        lock.lock()
        self.deviceDescription = deviceDescription
        lock.unlock()
    }

    func record(stage: String) {
        lock.lock()
        lastStage = stage
        lock.unlock()
    }

    var snapshot: (deviceDescription: String?, lastStage: String?) {
        lock.lock()
        defer { lock.unlock() }
        return (deviceDescription, lastStage)
    }
}

enum AudioConfigurationRetryPolicy {
    static let maximumAttempts = 2
    // Keep PCM through both engine start attempts and allow one second for
    // graph setup and queue delivery. Exceeding this bound fails the session.
    static let bluetoothStartupBufferSampleCount = Int(
        (AudioEngineStartCoordinator.defaultTimeout * Double(maximumAttempts) + 1) *
            1_000 * ATVVProtocol.realTimeSamplesPerMillisecond
    )

    static func shouldRetry(
        result: AudioConfigurationResult,
        afterAttempt attempt: Int
    ) -> Bool {
        result == .timedOut && attempt < maximumAttempts
    }
}

enum DefaultInputFallbackPolicy {
    enum ObservationDecision: Equatable {
        case ignore
        case clearManagedTransition
        case remember(uid: String, clearManagedTransition: Bool)
    }

    static func preferredFallback(
        in devices: [AudioDeviceInfo],
        excludingUID excludedUID: String,
        builtInDeviceIDs: Set<AudioDeviceID>,
        preferredUID: String? = nil
    ) -> AudioDeviceInfo? {
        let candidates = devices.filter { $0.uid != excludedUID }
        if let preferredUID,
           let preferred = candidates.first(where: { $0.uid == preferredUID }) {
            return preferred
        }
        return candidates.first { builtInDeviceIDs.contains($0.id) } ?? candidates.first
    }

    static func shouldRestoreVirtualInput(
        managedVirtualUID: String,
        selectedVirtualUID: String,
        managedFallbackUID: String,
        currentDefaultUID: String?
    ) -> Bool {
        managedVirtualUID == selectedVirtualUID && currentDefaultUID == managedFallbackUID
    }

    static func observationDecision(
        currentUID: String?,
        selectedVirtualUID: String,
        managedFallbackUID: String?,
        lastRememberedUID: String?
    ) -> ObservationDecision {
        guard let currentUID,
              currentUID != selectedVirtualUID,
              currentUID != managedFallbackUID
        else { return .ignore }
        if currentUID == lastRememberedUID {
            return managedFallbackUID == nil ? .ignore : .clearManagedTransition
        }
        return .remember(
            uid: currentUID,
            clearManagedTransition: managedFallbackUID != nil
        )
    }
}

final class VirtualAudioOutput {
    private struct OutputState {
        var ready = false
        var healthy = false
        var routeInvalidated = false
        var engineRunning = false
        var playerPlaying = false
        var selectedDevice: AudioDeviceInfo?
        var actualDevice: AudioDeviceInfo?
        var status = LocalizedMessage("audio.output.none_selected")
        var route = "default_input={unknown} default_output={unknown} default_system_output={unknown}"
    }

    private struct PendingDeliveryCounters {
        var buffers = 0
        var samples = 0
    }

    private struct DrainRequest {
        let source: String
        let operationID: UInt64
        let startedAtUptime: TimeInterval
        let requestedOnMainThread: Bool
        let completion: (VirtualAudioDrainOutcome) -> Void
    }

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var engineConfigurationObserver: NSObjectProtocol?
    private var engineConfigurationGeneration: UInt64 = 0
    private var rejectedWriteCount = 0
    private var lastRejectedWriteLogDate = Date.distantPast
    private let playbackLock = NSLock()
    private var pendingVoiceBufferCount = 0
    private var pendingVoiceSampleCount = 0
    private var playbackGeneration: UInt64 = 0
    private var playbackCounters = VirtualAudioPlaybackCounters()
    private struct ATVVPlaybackTiming {
        var firstPlayedAt: TimeInterval?
        var lastPlayedAt: TimeInterval?
        var maxQueueWaitMilliseconds = 0
    }
    private var atvvPlaybackTimings: [Int: ATVVPlaybackTiming] = [:]
    private var playbackCountersByDeliveryGeneration: [Int: VirtualAudioPlaybackCounters] = [:]
    private var pendingByDeliveryGeneration: [Int: PendingDeliveryCounters] = [:]
    private var pendingDrainLogContexts: [String] = []
    private var drainRequests: [DrainRequest] = []
    private var drainGeneration: UInt64 = 0
    private var nextDrainOperationID: UInt64 = 0
    private let logger: (String) -> Void
    private let uptime: () -> TimeInterval
    private let engineQueue: DispatchQueue
    private let engineQueueKey = DispatchSpecificKey<Void>()
    private let engineStartCoordinator: AudioEngineStartCoordinator
    /// 建图入口：默认直接创建引擎和播放器。`AVAudioEngine()` 本身会触达 HAL，
    /// 因此它必须跑在有界工作队列上；测试注入阻塞或抛错的实现来复现卡死。
    private let audioGraphFactory: () throws -> (engine: AVAudioEngine, player: AVAudioPlayerNode)
    private var nextConfigurationOperationID: UInt64 = 0
    /// 用户设定的输出音量：百分比只用于日志，线性系数用于写缓冲。
    private var outputLevelPercent: Double = VirtualAudioOutputLevelPolicy.defaultPercent
    private var outputLevelScale: Float = 1
    private let outputLevelLock = NSLock()
    private let outputStateLock = NSLock()
    private var outputState = OutputState()
    private var cachedOutputState: OutputState {
        outputStateLock.lock()
        defer { outputStateLock.unlock() }
        return outputState
    }

    // This lock protects values only. Never hold it across AVAudioEngine or HAL calls.
    private func updateOutputState(_ update: (inout OutputState) -> Void) {
        outputStateLock.lock()
        update(&outputState)
        outputStateLock.unlock()
    }

    private let sourceFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    )!

    var selectedDevice: AudioDeviceInfo? { cachedOutputState.selectedDevice }
    private(set) var status: LocalizedMessage {
        get { cachedOutputState.status }
        set { updateOutputState { $0.status = newValue } }
    }
    var onConfigurationChange: (() -> Void)?

    init(
        logger: @escaping (String) -> Void = { AppLogger.shared.write($0) },
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        engineQueue: DispatchQueue = DispatchQueue(
            label: "RemoteMic.audioOutput.engine",
            qos: .userInitiated
        ),
        engineStartCoordinator: AudioEngineStartCoordinator = AudioEngineStartCoordinator(),
        audioGraphFactory: @escaping () throws -> (engine: AVAudioEngine, player: AVAudioPlayerNode) = {
            (engine: AVAudioEngine(), player: AVAudioPlayerNode())
        }
    ) {
        self.logger = logger
        self.uptime = uptime
        self.engineQueue = engineQueue
        self.engineStartCoordinator = engineStartCoordinator
        self.audioGraphFactory = audioGraphFactory
        engineQueue.setSpecific(key: engineQueueKey, value: ())
    }

    /// Counts one buffer as queued for playback. Together with
    /// `scheduledVoiceBufferDidFinish` this drives the pending-buffer count that
    /// draining waits on, so it is the single seam a test can use to arm drain
    /// bookkeeping without a live output device.
    func registerPendingVoiceBuffer() {
        playbackLock.lock()
        pendingVoiceBufferCount += 1
        playbackLock.unlock()
    }

    var pendingVoiceBufferCountForDiagnostics: Int {
        playbackLock.lock()
        defer { playbackLock.unlock() }
        return pendingVoiceBufferCount
    }

    var hasAllocatedOutputResources: Bool {
        cachedOutputState.selectedDevice != nil
    }

    var isConfigurationHealthyForDiagnostics: Bool {
        cachedOutputState.healthy
    }

    /// Marks cached readiness stale after the default output changed while an
    /// idle engine was still allocated. A fresh `configureAsync` is required
    /// before the next voice session may reuse it.
    func invalidateReadinessForHardwareRouteChange() {
        updateOutputState {
            $0.routeInvalidated = true
            $0.actualDevice = nil
            $0.ready = false
            $0.healthy = false
        }
    }

    func configureAsync(
        deviceUID: String,
        completion: @escaping (Bool) -> Void
    ) {
        playbackLock.lock()
        nextConfigurationOperationID &+= 1
        let operationID = nextConfigurationOperationID
        playbackLock.unlock()
        let requestedAt = uptime()
        logger("AUDIO CONFIGURE operation_id=\(operationID) phase=requested result=pending queue=audio_output")
        engineQueue.async { [weak self] in
            guard let self else { return }
            let startedAt = self.uptime()
            self.logger(
                "AUDIO CONFIGURE operation_id=\(operationID) phase=started result=pending queue=audio_output " +
                    "queue_wait_ms=\(max(0, Int((startedAt - requestedAt) * 1_000)))"
            )
            var result: AudioConfigurationResult = .failed
            var attempts = 0
            for attempt in 1...AudioConfigurationRetryPolicy.maximumAttempts {
                attempts = attempt
                result = self.configureOnEngineQueue(
                    deviceUID: deviceUID,
                    operationID: operationID,
                    attempt: attempt
                )
                guard AudioConfigurationRetryPolicy.shouldRetry(
                    result: result,
                    afterAttempt: attempt
                ) else { break }
                self.logger(
                    "AUDIO CONFIGURE retry operation_id=\(operationID) attempt=\(attempt + 1) " +
                        "reason=prepare_timeout queue=audio_output"
                )
            }
            let configured = result == .ready
            let reason: String
            switch result {
            case .ready:
                reason = "ready"
            case .failed:
                reason = "configure_failed"
            case .timedOut:
                reason = "configure_timeout"
            }
            self.logger(
                "AUDIO CONFIGURE operation_id=\(operationID) phase=completed " +
                    "result=\(configured ? "ready" : "failed") reason=\(reason) " +
                    "status_key=\(self.status.key) attempts=\(attempts) queue=audio_output " +
                    "elapsed_ms=\(max(0, Int((self.uptime() - requestedAt) * 1_000)))"
            )
            completion(configured)
        }
    }

    /// 设置用户音量。作用点只有一个：`makeBuffer` 把 Int16 转成浮点后乘这个系数，
    /// 因此不重建引擎、不碰设备属性，也不影响设备自身的音量修复逻辑。
    func setOutputLevelPercent(_ percent: Double) {
        let clamped = VirtualAudioOutputLevelPolicy.clampedPercent(percent)
        outputLevelLock.lock()
        outputLevelPercent = clamped
        outputLevelScale = VirtualAudioOutputLevelPolicy.linearScale(percent: clamped)
        outputLevelLock.unlock()
    }

    private var outputLevelPercentSnapshot: Double {
        outputLevelLock.lock()
        defer { outputLevelLock.unlock() }
        return outputLevelPercent
    }

    private var currentOutputLevelScale: Float {
        outputLevelLock.lock()
        defer { outputLevelLock.unlock() }
        return outputLevelScale
    }


    @discardableResult
    private func configureOnEngineQueue(
        deviceUID: String,
        operationID: UInt64,
        attempt: Int
    ) -> AudioConfigurationResult {
        dispatchPrecondition(condition: .onQueue(engineQueue))
        let startedAtUptime = uptime()
        let logger = self.logger
        let uptime = self.uptime
        let elapsedMilliseconds = {
            max(0, Int((uptime() - startedAtUptime) * 1_000))
        }
        let buildTelemetry = AudioGraphBuildTelemetry()
        let logStage = { (stage: String) in
            buildTelemetry.record(stage: stage)
            logger(
                "AUDIO CONFIGURE operation_id=\(operationID) attempt=\(attempt) " +
                    "phase=applying result=pending stage=\(stage) queue=audio_output " +
                    "elapsed_ms=\(elapsedMilliseconds())"
            )
        }
        let previousState = diagnosticState()
        logStage("stop_previous")
        stopOnEngineQueue()
        guard !deviceUID.isEmpty else {
            status = LocalizedMessage("audio.output.none_selected")
            logger(
                "AUDIO CONFIGURE skipped reason=no_selected_device queue=audio_output " +
                    "elapsed_ms=\(elapsedMilliseconds()) previous={\(previousState)}"
            )
            return .failed
        }
        logStage("enumerate_devices")
        // 枚举设备、修复音量、创建 AVAudioEngine、连线、绑定设备全都是同步 HAL 调用：
        // Core Audio 卡住时其中任何一个都可能永不返回。这一整段必须和 prepare()/start()
        // 一起跑在一次性工作队列上并被有界等待，否则共享的串行 engineQueue 会被永久占用，
        // 后续配置请求只排队不执行，蓝牙语音会话也就永远等不到配置回调。
        let buildOutcome = engineStartCoordinator.run(
            operationID: operationID,
            attempt: attempt
        ) { token -> BuiltAudioGraph in
            let availableDevices = CoreAudioDeviceCatalog.outputDevices()
            guard let device = availableDevices.first(where: { $0.uid == deviceUID }) else {
                throw AudioGraphConfigurationFailure(
                    status: LocalizedMessage("audio.output.selected_unavailable"),
                    log: "AUDIO CONFIGURE failed reason=selected_device_unavailable " +
                        "queue=audio_output elapsed_ms=\(elapsedMilliseconds()) " +
                        "available={\(CoreAudioDeviceCatalog.outputDevicesDiagnostic(availableDevices))}"
                )
            }
            buildTelemetry.record(deviceDescription: CoreAudioDeviceCatalog.deviceDiagnostic(device))
            logger(
                "AUDIO CONFIGURE begin queue=audio_output " +
                    "target={\(CoreAudioDeviceCatalog.deviceDiagnostic(device))} " +
                    "elapsed_ms=\(elapsedMilliseconds()) " +
                    "previous={\(previousState)}"
            )

            logStage("repair_audibility")
            // 设备音量固定写成 100%：用户音量由 App 侧出口统一承担，这里只负责保证不被外部留在低位。
            let targetVolumeScalar = VirtualAudioDeviceLevelPolicy.fixedVolumeScalar
            let audibilityRepair = CoreAudioDeviceCatalog.applyVirtualAudioDeviceLevel(
                device,
                targetVolumeScalar: targetVolumeScalar
            )
            if audibilityRepair.applicable {
                logger(
                    "AUDIO AUDIBILITY repair " +
                        "device_kind=\(VirtualAudioDeviceDiagnosticKind.classify(device).rawValue) " +
                        "unmute_attempted=\(audibilityRepair.unmuteAttempted) " +
                        "volume_adjustment_attempted=\(audibilityRepair.volumeAdjustmentAttempted) " +
                        "write_failed=\(audibilityRepair.writeFailed) " +
                        "user_volume_percent=\(Int(self.outputLevelPercentSnapshot.rounded())) " +
                        "before={\(audibilityRepair.before.diagnostic(targetVolume: targetVolumeScalar))} " +
                        "after={\(audibilityRepair.after.diagnostic(targetVolume: targetVolumeScalar))} " +
                        "result=\(audibilityRepair.isReady ? "ready" : "not_applied")"
                )
            }
            guard audibilityRepair.isReady else {
                throw AudioGraphConfigurationFailure(
                    status: LocalizedMessage("audio.output.selected_unavailable"),
                    log: "AUDIO CONFIGURE failed reason=virtual_device_level_not_applied " +
                        "queue=audio_output elapsed_ms=\(elapsedMilliseconds()) " +
                        "target_volume_scalar=\(targetVolumeScalar) " +
                        "device_kind=\(VirtualAudioDeviceDiagnosticKind.classify(device).rawValue)"
                )
            }

            logStage("connect_mixer")
            let graph = try self.audioGraphFactory()
            let engine = graph.engine
            let player = graph.player
            guard !token.isCancelled else {
                engine.stop()
                throw AudioEngineStartError.cancelled
            }
            logStage("engine_created")
            logStage("player_created")
            logStage("attach_player")
            engine.attach(player)
            logStage("attach_player_completed")
            logStage("connect_mixer_call")
            engine.connect(player, to: engine.mainMixerNode, format: self.sourceFormat)
            logStage("connect_mixer_completed")

            logStage("open_output_unit")
            guard let outputUnit = engine.outputNode.audioUnit else {
                engine.stop()
                throw AudioGraphConfigurationFailure(
                    status: LocalizedMessage("audio.output.core_audio_open_failed"),
                    log: "AUDIO CONFIGURE failed reason=no_output_unit queue=audio_output " +
                        "elapsed_ms=\(elapsedMilliseconds()) " +
                        "target={\(CoreAudioDeviceCatalog.deviceDiagnostic(device))}"
                )
            }
            logStage("open_output_unit_completed")
            var deviceID = device.id
            logStage("select_device")
            let result = AudioUnitSetProperty(
                outputUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &deviceID,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
            guard result == noErr else {
                player.stop()
                engine.stop()
                throw AudioGraphConfigurationFailure(
                    status: LocalizedMessage("audio.output.select_failed", arguments: [String(result)]),
                    log: "AUDIO CONFIGURE failed reason=set_current_device " +
                        "queue=audio_output elapsed_ms=\(elapsedMilliseconds()) " +
                        "target={\(CoreAudioDeviceCatalog.deviceDiagnostic(device))} " +
                        AppLogger.errorFields(domain: "os_status", code: Int(result))
                )
            }
            logStage("select_device_completed")

            do {
                logStage("prepare_engine")
                engine.prepare()
                logStage("prepare_engine_completed")
                guard !token.isCancelled else { throw AudioEngineStartError.cancelled }
                logStage("start_engine")
                try engine.start()
                logStage("start_engine_completed")
            } catch {
                player.stop()
                engine.stop()
                throw error
            }
            guard !token.isCancelled else {
                player.stop()
                engine.stop()
                throw AudioEngineStartError.cancelled
            }
            return BuiltAudioGraph(engine: engine, player: player, device: device)
        } cleanup: {
            logger(
                "AUDIO CONFIGURE cleanup operation_id=\(operationID) attempt=\(attempt) " +
                    "phase=completed result=stopped reason=prepare_timeout queue=audio_output"
            )
        }

        let buildSnapshot = buildTelemetry.snapshot
        let buildTarget = buildSnapshot.deviceDescription ?? "unresolved"
        let engine: AVAudioEngine
        let player: AVAudioPlayerNode
        let device: AudioDeviceInfo
        switch buildOutcome {
        case .timedOut:
            status = LocalizedMessage("audio.output.selected_unavailable")
            logger(
                "AUDIO CONFIGURE timeout operation_id=\(operationID) attempt=\(attempt) " +
                    "phase=timed_out result=failed reason=prepare_timeout completion=forced " +
                    "last_stage=\(buildSnapshot.lastStage ?? "unknown") " +
                    "pending_buffers=\(pendingVoiceBufferCountForDiagnostics) " +
                    "queue=audio_output elapsed_ms=\(elapsedMilliseconds()) " +
                    "target={\(buildTarget)}"
            )
            return .timedOut
        case .failed(let error):
            if let failure = error as? AudioGraphConfigurationFailure {
                status = failure.status
                logger(failure.log)
                return .failed
            }
            status = LocalizedMessage(
                "audio.output.start_failed",
                arguments: [error.localizedDescription]
            )
            logger(
                "AUDIO ERROR start_failed " + AppLogger.errorFields(error) + " " +
                    "operation_id=\(operationID) attempt=\(attempt) queue=audio_output " +
                    "elapsed_ms=\(elapsedMilliseconds()) " +
                    "target={\(buildTarget)} state={\(diagnosticState())}"
            )
            return .failed
        case .ready(let built):
            engine = built.engine
            player = built.player
            device = built.device
        }

        logStage("start_player")
        guard AudioPlayerNodeSafety.play(player) else {
            player.stop()
            engine.stop()
            status = LocalizedMessage("audio.output.selected_unavailable")
            logger(
                "AUDIO ERROR player_start_exception " +
                    "operation_id=\(operationID) attempt=\(attempt) queue=audio_output " +
                    "elapsed_ms=\(elapsedMilliseconds()) " +
                    "target={\(CoreAudioDeviceCatalog.deviceDiagnostic(device))}"
            )
            return .failed
        }
        self.engine = engine
        self.player = player
        updateOutputState {
            $0.selectedDevice = device
            $0.actualDevice = nil
            $0.routeInvalidated = false
        }
        logStage("verify_output")
        refreshOutputStateOnEngineQueue()
        guard isReadyForTestTone else {
            status = LocalizedMessage("audio.output.selected_unavailable")
            logger(
                "AUDIO CONFIGURE failed reason=verify_output operation_id=\(operationID) " +
                    "attempt=\(attempt) queue=audio_output elapsed_ms=\(elapsedMilliseconds()) " +
                    "target={\(CoreAudioDeviceCatalog.deviceDiagnostic(device))} state={\(diagnosticState())}"
            )
            return .failed
        }
        observeConfigurationChanges(for: engine)
        status = LocalizedMessage("audio.output.current_format", arguments: [device.name])
        logger(
            "AUDIO READY target={\(CoreAudioDeviceCatalog.deviceDiagnostic(device))} " +
                "operation_id=\(operationID) attempt=\(attempt) " +
                "elapsed_ms=\(elapsedMilliseconds()) " +
                "queue=audio_output state={\(diagnosticState())}"
        )
        logRouteIODiagnosticOnEngineQueue(context: "reason=engine_ready operation_id=\(operationID)")
        return .ready
    }

    var isReadyForTestTone: Bool {
        cachedOutputState.ready
    }

    /// Schedules the test tone and reports actual playback completion via `scheduleBuffer`'s
    /// `.dataPlayedBack` callback rather than a fixed timer. `completion` receives `true` only
    /// when the tone finished sounding; `false` if it was cut short (device torn down, real
    /// voice preempted it, etc.). Returns `false` immediately if scheduling never happened.
    @discardableResult
    func playTestTone(completion: @escaping (Bool) -> Void) -> Bool {
        guard isReadyForTestTone else { return false }
        engineQueue.async { [weak self] in
            // 测试音只用来验证通路，不并入语音会话的写点统计。
            var toneStatistics = OutputWriteStatistics()
            guard let self,
                  let player = self.player,
                  let buffer = self.makeBuffer(
                      samples: TestToneGenerator.samples(sampleRate: self.sourceFormat.sampleRate),
                      statistics: &toneStatistics
                  )
            else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            player.scheduleBuffer(
                buffer,
                at: nil,
                options: [],
                completionCallbackType: .dataPlayedBack
            ) { callbackType in
                completion(callbackType == .dataPlayedBack)
            }
        }
        return true
    }

    /// Flushes any buffer currently queued on the player node (including an in-flight test
    /// tone) so Xiaomi RC001/RC003 voice audio scheduled right after this call is not delayed behind it.
    func cancelTestTone() {
        flushPlayer()
    }

    /// 写点统计：直接回答「设备里到底收到了什么」。
    ///
    /// 之前整条链路的诊断都停在 `scheduledSamples` / `playedSamples`，那两个数只证明
    /// 「有这么多帧被交给了播放器」，而 `makeBuffer` 在这里还会乘用户音量并硬限幅。
    /// 用户把音量调到 100% 以上时，写进设备的内容可能已经被削平，日志里却看不出来。
    struct OutputWriteStatistics: Equatable {
        var writtenSamples = 0
        var clippedSamples = 0
    }

    private func makeBuffer(
        samples: [Int16],
        statistics: inout OutputWriteStatistics
    ) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(
                pcmFormat: sourceFormat,
                frameCapacity: AVAudioFrameCount(samples.count)
              ),
              let channel = buffer.floatChannelData?[0]
        else { return nil }

        // 唯一的用户音量作用点：所有遥控器链路都汇到这里；超出 ±1 直接限幅，避免削波溢出。
        // 直接写入缓冲区，避免每批再分配一个等长 [Float] 数组。
        let scale = currentOutputLevelScale
        for index in samples.indices {
            let normalized = Float(samples[index]) / Float(Int16.max)
            if VirtualAudioOutputLevelPolicy.isClipped(normalized, scale: scale) {
                statistics.clippedSamples += 1
            }
            channel[index] = VirtualAudioOutputLevelPolicy.clampedSample(
                normalized,
                scale: scale
            )
        }
        statistics.writtenSamples += samples.count
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }

    @discardableResult
    func enqueue(samples: [Int16], deliveryGeneration: Int = 0) -> Bool {
        guard !samples.isEmpty else {
            logRejectedWrite(reason: "empty_samples")
            return false
        }
        guard isPlaybackReady else {
            logRejectedWrite(reason: "playback_not_ready")
            return false
        }
        var writeStatistics = OutputWriteStatistics()
        guard let buffer = makeBuffer(samples: samples, statistics: &writeStatistics) else {
            logRejectedWrite(reason: "buffer_creation_failed")
            return false
        }
        if rejectedWriteCount > 0 {
            AppLogger.shared.write("AUDIO WRITE resumed rejected_count=\(rejectedWriteCount) state={\(basicDiagnosticState())}")
            rejectedWriteCount = 0
        }
        playbackLock.lock()
        let generation = playbackGeneration
        let sampleCount = samples.count
        pendingVoiceBufferCount += 1
        pendingVoiceSampleCount += sampleCount
        playbackCounters.scheduledBuffers += 1
        playbackCounters.scheduledSamples += sampleCount
        playbackCounters.writtenSamples += writeStatistics.writtenSamples
        playbackCounters.clippedSamples += writeStatistics.clippedSamples
        playbackCountersByDeliveryGeneration[deliveryGeneration, default: .init()].scheduledBuffers += 1
        playbackCountersByDeliveryGeneration[deliveryGeneration, default: .init()].scheduledSamples += sampleCount
        playbackCountersByDeliveryGeneration[deliveryGeneration, default: .init()].writtenSamples += writeStatistics.writtenSamples
        playbackCountersByDeliveryGeneration[deliveryGeneration, default: .init()].clippedSamples += writeStatistics.clippedSamples
        pendingByDeliveryGeneration[deliveryGeneration, default: .init()].buffers += 1
        pendingByDeliveryGeneration[deliveryGeneration, default: .init()].samples += sampleCount
        playbackLock.unlock()
        let submittedAt = uptime()
        engineQueue.async { [weak self] in
            guard let self else { return }
            self.playbackLock.lock()
            let wait = max(0, Int((self.uptime() - submittedAt) * 1_000))
            self.atvvPlaybackTimings[deliveryGeneration, default: .init()].maxQueueWaitMilliseconds = max(
                self.atvvPlaybackTimings[deliveryGeneration, default: .init()].maxQueueWaitMilliseconds,
                wait
            )
            let isCurrent = generation == self.playbackGeneration
            self.playbackLock.unlock()
            // A preceding stop or explicit flush already accounted for an interrupted buffer.
            guard isCurrent, let player = self.player else { return }
            player.scheduleBuffer(
                buffer,
                at: nil,
                options: [],
                completionCallbackType: .dataPlayedBack
            ) { [weak self] _ in
                self?.scheduledVoiceBufferDidFinish(
                    sampleCount: sampleCount,
                    generation: generation,
                    deliveryGeneration: deliveryGeneration
                )
            }
        }
        return true
    }

    func endSession() {
        flushPlayer()
    }

    func endSessionAfterDraining(
        source: String = "unspecified",
        operationID: UInt64? = nil,
        maximumDelay: TimeInterval? = 0.75,
        completion: @escaping () -> Void
    ) {
        endSessionAfterDraining(
            source: source,
            operationID: operationID,
            maximumDelay: maximumDelay
        ) { _ in
            completion()
        }
    }

    func endSessionAfterDraining(
        source: String = "unspecified",
        operationID: UInt64? = nil,
        maximumDelay: TimeInterval? = 0.75,
        completion: @escaping (VirtualAudioDrainOutcome) -> Void
    ) {
        playbackLock.lock()
        nextDrainOperationID &+= 1
        let resolvedOperationID = operationID ?? nextDrainOperationID
        let request = DrainRequest(
            source: source,
            operationID: resolvedOperationID,
            startedAtUptime: uptime(),
            requestedOnMainThread: Thread.isMainThread,
            completion: completion
        )
        let shouldCompleteImmediately = pendingVoiceBufferCount == 0
        let wasWaiting = !drainRequests.isEmpty
        let pendingBuffers = pendingVoiceBufferCount
        let pendingSamples = pendingVoiceSampleCount
        let generation: UInt64?
        if shouldCompleteImmediately {
            // A completion already waiting for the main queue owns the zero-pending transition.
            // Append to it instead of flushing a newly queued session or invoking early.
            drainRequests.append(request)
            generation = nil
        } else {
            if !wasWaiting {
                drainGeneration &+= 1
            }
            drainRequests.append(request)
            generation = drainGeneration
        }
        playbackLock.unlock()

        logger(
            "AUDIO DRAIN operation_id=\(resolvedOperationID) source=\(source) " +
                "phase=requested result=pending pending_buffers=\(pendingBuffers) " +
                "pending_samples=\(pendingSamples) timeout_ms=\(Self.milliseconds(maximumDelay)) " +
                "joined_existing=\(wasWaiting)"
        )

        if shouldCompleteImmediately && !wasWaiting {
            playbackLock.lock()
            let requests = drainRequests
            drainRequests.removeAll(keepingCapacity: true)
            drainGeneration &+= 1
            playbackLock.unlock()
            completeDrainRequests(
                requests,
                outcome: .normal,
                phase: "completed",
                result: "normal",
                reason: "no_pending",
                pendingBuffers: 0,
                pendingSamples: 0
            )
            return
        }
        if let maximumDelay, let generation {
            DispatchQueue.main.asyncAfter(deadline: .now() + maximumDelay) { [weak self] in
                self?.finishDrainIfNeeded(generation: generation)
            }
        }
    }

    func cancelPendingDrain() {
        playbackLock.lock()
        let cancelledRequests = drainRequests
        let pendingBuffers = pendingVoiceBufferCount
        let pendingSamples = pendingVoiceSampleCount
        drainRequests.removeAll(keepingCapacity: true)
        drainGeneration &+= 1
        playbackLock.unlock()
        logDrainRequests(
            cancelledRequests,
            phase: "cancelled",
            result: "cancelled",
            reason: "explicit_cancel",
            pendingBuffers: pendingBuffers,
            pendingSamples: pendingSamples
        )
    }

    func logWhenPendingVoiceAudioDrains(context: String) {
        playbackLock.lock()
        let alreadyDrained = pendingVoiceBufferCount == 0
        if !alreadyDrained {
            pendingDrainLogContexts.append(context)
        }
        playbackLock.unlock()
        if alreadyDrained {
            AppLogger.shared.write("AUDIO PLAYBACK drained \(context) pending_buffers=0")
        }
    }

    private func flushPlayer() {
        playbackLock.lock()
        let interruptedContexts = pendingVoiceBufferCount > 0 ? pendingDrainLogContexts : []
        let interruptedBuffers = pendingVoiceBufferCount
        let interruptedSamples = pendingVoiceSampleCount
        playbackCounters.interruptedBuffers += pendingVoiceBufferCount
        playbackCounters.interruptedSamples += pendingVoiceSampleCount
        recordPendingDeliveriesAsInterrupted()
        pendingVoiceBufferCount = 0
        pendingVoiceSampleCount = 0
        playbackGeneration &+= 1
        pendingDrainLogContexts.removeAll()
        // Taken before the teardown below so a nested `stop()` cannot pick it up a second
        // time, and invoked afterwards so it never runs against a half-restarted player.
        // An interruption is an outcome and must answer the waiter exactly once: dropping
        // it here strands the caller on a drain that can never report back, because the
        // fallback timer armed by `endSessionAfterDraining` is invalidated by the
        // generation bump below.
        let interruptedDrains = drainRequests
        drainRequests.removeAll(keepingCapacity: true)
        drainGeneration &+= 1
        playbackLock.unlock()
        for context in interruptedContexts {
            AppLogger.shared.write("AUDIO PLAYBACK interrupted \(context)")
        }
        defer {
            completeDrainRequests(
                interruptedDrains,
                outcome: .forced,
                phase: "completed",
                result: "forced",
                reason: "player_flush",
                pendingBuffers: 0,
                pendingSamples: 0,
                interruptedBuffers: interruptedBuffers,
                interruptedSamples: interruptedSamples
            )
        }
        let restartPlayer = { [weak self] in
            guard let self,
                  let player = self.player,
                  self.engine?.isRunning == true
            else { return }
            player.stop()
            player.reset()
            guard AudioPlayerNodeSafety.play(player) else {
                AppLogger.shared.write("AUDIO ERROR player_restart_exception state={\(self.diagnosticState())}")
                self.stopOnEngineQueue()
                self.onConfigurationChange?()
                return
            }
        }
        if DispatchQueue.getSpecific(key: engineQueueKey) != nil {
            restartPlayer()
        } else {
            engineQueue.async(execute: restartPlayer)
        }
    }

    func stop() {
        if DispatchQueue.getSpecific(key: engineQueueKey) != nil {
            stopOnEngineQueue()
        } else if Thread.isMainThread {
            updateOutputState {
                $0.ready = false
                $0.healthy = false
                $0.engineRunning = false
                $0.playerPlaying = false
            }
            engineQueue.async { [weak self] in
                self?.stopOnEngineQueue()
            }
        } else {
            engineQueue.sync {
                stopOnEngineQueue()
            }
        }
    }

    private func stopOnEngineQueue() {
        playbackLock.lock()
        let interruptedContexts = pendingVoiceBufferCount > 0 ? pendingDrainLogContexts : []
        let interruptedBuffers = pendingVoiceBufferCount
        let interruptedSamples = pendingVoiceSampleCount
        playbackCounters.interruptedBuffers += pendingVoiceBufferCount
        playbackCounters.interruptedSamples += pendingVoiceSampleCount
        recordPendingDeliveriesAsInterrupted()
        pendingVoiceBufferCount = 0
        pendingVoiceSampleCount = 0
        playbackGeneration &+= 1
        pendingDrainLogContexts.removeAll()
        // Same contract as flushPlayer: stopping answers the drain waiter exactly
        // once, after the teardown below, instead of dropping it with the
        // generation bump.
        let interruptedDrains = drainRequests
        drainRequests.removeAll(keepingCapacity: true)
        drainGeneration &+= 1
        playbackLock.unlock()
        for context in interruptedContexts {
            AppLogger.shared.write("AUDIO PLAYBACK interrupted \(context)")
        }
        defer {
            completeDrainRequests(
                interruptedDrains,
                outcome: .forced,
                phase: "completed",
                result: "forced",
                reason: "output_stop",
                pendingBuffers: 0,
                pendingSamples: 0,
                interruptedBuffers: interruptedBuffers,
                interruptedSamples: interruptedSamples
            )
        }
        removeEngineConfigurationObserver()
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
        updateOutputState {
            $0.selectedDevice = nil
            $0.actualDevice = nil
            $0.routeInvalidated = false
            $0.ready = false
            $0.healthy = false
            $0.engineRunning = false
            $0.playerPlaying = false
        }
    }

    private func scheduledVoiceBufferDidFinish(
        sampleCount: Int,
        generation: UInt64,
        deliveryGeneration: Int
    ) {
        var completionGeneration: UInt64?
        var drainedContexts: [String] = []
        playbackLock.lock()
        guard generation == playbackGeneration else {
            playbackLock.unlock()
            return
        }
        pendingVoiceBufferCount = max(0, pendingVoiceBufferCount - 1)
        pendingVoiceSampleCount = max(0, pendingVoiceSampleCount - sampleCount)
        let playedAt = uptime()
        if atvvPlaybackTimings[deliveryGeneration, default: .init()].firstPlayedAt == nil {
            atvvPlaybackTimings[deliveryGeneration, default: .init()].firstPlayedAt = playedAt
        }
        atvvPlaybackTimings[deliveryGeneration, default: .init()].lastPlayedAt = playedAt
        playbackCounters.playedBuffers += 1
        playbackCounters.playedSamples += sampleCount
        playbackCountersByDeliveryGeneration[deliveryGeneration, default: .init()].playedBuffers += 1
        playbackCountersByDeliveryGeneration[deliveryGeneration, default: .init()].playedSamples += sampleCount
        if var pending = pendingByDeliveryGeneration[deliveryGeneration] {
            pending.buffers = max(0, pending.buffers - 1)
            pending.samples = max(0, pending.samples - sampleCount)
            if pending.buffers == 0 && pending.samples == 0 {
                pendingByDeliveryGeneration.removeValue(forKey: deliveryGeneration)
            } else {
                pendingByDeliveryGeneration[deliveryGeneration] = pending
            }
        }
        if pendingVoiceBufferCount == 0 {
            drainedContexts = pendingDrainLogContexts
            pendingDrainLogContexts.removeAll()
            if !drainRequests.isEmpty {
                completionGeneration = drainGeneration
            }
        }
        playbackLock.unlock()
        for context in drainedContexts {
            AppLogger.shared.write("AUDIO PLAYBACK drained \(context) pending_buffers=0")
        }
        guard let completionGeneration else { return }
        DispatchQueue.main.async { [weak self] in
            self?.finishDrainedSessionIfNeeded(
                generation: completionGeneration
            )
        }
    }

    private func finishDrainedSessionIfNeeded(
        generation: UInt64
    ) {
        playbackLock.lock()
        let shouldFinish = generation == drainGeneration && pendingVoiceBufferCount == 0
        let requests = shouldFinish ? drainRequests : []
        if shouldFinish {
            drainRequests.removeAll(keepingCapacity: true)
            drainGeneration &+= 1
        }
        playbackLock.unlock()
        guard shouldFinish else { return }
        completeDrainRequests(
            requests,
            outcome: .normal,
            phase: "completed",
            result: "normal",
            reason: "buffers_drained",
            pendingBuffers: 0,
            pendingSamples: 0
        )
    }

    private func finishDrainIfNeeded(generation: UInt64) {
        playbackLock.lock()
        let shouldFinish = generation == drainGeneration && !drainRequests.isEmpty
        let requests = shouldFinish ? drainRequests : []
        let pendingBuffers = pendingVoiceBufferCount
        let pendingSamples = pendingVoiceSampleCount
        if shouldFinish {
            drainRequests.removeAll(keepingCapacity: true)
            drainGeneration &+= 1
        }
        playbackLock.unlock()
        guard shouldFinish else { return }
        flushPlayer()
        completeDrainRequests(
            requests,
            outcome: .forced,
            phase: "completed",
            result: "forced",
            reason: "deadline",
            pendingBuffers: 0,
            pendingSamples: 0,
            interruptedBuffers: pendingBuffers,
            interruptedSamples: pendingSamples
        )
    }

    private func completeDrainRequests(
        _ requests: [DrainRequest],
        outcome: VirtualAudioDrainOutcome,
        phase: String,
        result: String,
        reason: String,
        pendingBuffers: Int,
        pendingSamples: Int,
        interruptedBuffers: Int = 0,
        interruptedSamples: Int = 0
    ) {
        logDrainRequests(
            requests,
            phase: phase,
            result: result,
            reason: reason,
            pendingBuffers: pendingBuffers,
            pendingSamples: pendingSamples,
            interruptedBuffers: interruptedBuffers,
            interruptedSamples: interruptedSamples
        )
        requests.forEach { request in
            guard request.requestedOnMainThread, !Thread.isMainThread else {
                request.completion(outcome)
                return
            }
            DispatchQueue.main.async {
                request.completion(outcome)
            }
        }
    }

    private func logDrainRequests(
        _ requests: [DrainRequest],
        phase: String,
        result: String,
        reason: String,
        pendingBuffers: Int,
        pendingSamples: Int,
        interruptedBuffers: Int = 0,
        interruptedSamples: Int = 0
    ) {
        let now = uptime()
        for request in requests {
            let elapsedMilliseconds = max(0, Int((now - request.startedAtUptime) * 1_000))
            logger(
                "AUDIO DRAIN operation_id=\(request.operationID) source=\(request.source) " +
                    "phase=\(phase) result=\(result) reason=\(reason) " +
                    "elapsed_ms=\(elapsedMilliseconds) pending_buffers=\(pendingBuffers) " +
                    "pending_samples=\(pendingSamples) interrupted_buffers=\(interruptedBuffers) " +
                    "interrupted_samples=\(interruptedSamples)"
            )
        }
    }

    private static func milliseconds(_ interval: TimeInterval?) -> Int {
        guard let interval else { return -1 }
        return max(0, Int(interval * 1_000))
    }

    private func observeConfigurationChanges(for engine: AVAudioEngine) {
        engineConfigurationGeneration &+= 1
        let generation = engineConfigurationGeneration
        engineConfigurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self, weak engine] _ in
            self?.engineQueue.async { [weak self, weak engine] in
                guard let self,
                      let engine,
                      self.engine === engine,
                      self.engineConfigurationGeneration == generation
                else { return }
                self.refreshOutputStateOnEngineQueue()
                self.logger(
                    "AUDIO ENGINE configuration_changed generation=\(generation) " +
                        "phase=observed result=pending queue=audio_output"
                )
                self.logRouteIODiagnosticOnEngineQueue(
                    context: "reason=engine_configuration_changed generation=\(generation)"
                )
                self.onConfigurationChange?()
            }
        }
    }

    private func removeEngineConfigurationObserver() {
        if let engineConfigurationObserver {
            NotificationCenter.default.removeObserver(engineConfigurationObserver)
            self.engineConfigurationObserver = nil
        }
        engineConfigurationGeneration &+= 1
    }

    func diagnosticState() -> String {
        let state = cachedOutputState
        let isBound: String
        if let selectedDevice = state.selectedDevice, let actualOutput = state.actualDevice {
            isBound = selectedDevice.id == actualOutput.id ? "true" : "false"
        } else {
            isBound = "unknown"
        }
        return "engine_running=\(state.engineRunning) player_playing=\(state.playerPlaying) " +
            "selected={\(CoreAudioDeviceCatalog.deviceDiagnostic(state.selectedDevice))} " +
            "actual_output={\(CoreAudioDeviceCatalog.deviceDiagnostic(state.actualDevice))} " +
            "bound_to_selected=\(isBound) \(state.route)"
    }

    /// Logs the current process's CoreAudio output destinations together with
    /// other processes that are rendering output. Runs on the engine queue so
    /// HAL enumeration never blocks the caller.
    func logRouteIODiagnostic(context: String) {
        engineQueue.async { [weak self] in
            self?.logRouteIODiagnosticOnEngineQueue(context: context)
        }
    }

    private func logRouteIODiagnosticOnEngineQueue(context: String) {
        dispatchPrecondition(condition: .onQueue(engineQueue))
        let observation = CoreAudioDeviceCatalog.routeIOObservation()
        let outputUnitRunning = currentOutputUnitRunning()
        logger(
            "AUDIO ROUTE IO \(context) state={\(diagnosticState())} " +
                "output_unit_running=\(outputUnitRunning.map(String.init) ?? "unknown") " +
                observation.diagnostic
        )
    }

    private func currentOutputUnitRunning() -> Bool? {
        guard let outputUnit = engine?.outputNode.audioUnit else { return nil }
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioUnitGetProperty(
            outputUnit,
            kAudioOutputUnitProperty_IsRunning,
            kAudioUnitScope_Global,
            0,
            &running,
            &size
        ) == noErr else { return nil }
        return running != 0
    }

    func diagnosticSnapshot(deliveryGeneration: Int? = nil) -> VirtualAudioOutputDiagnosticSnapshot {
        let state = cachedOutputState
        let boundToSelected: Bool?
        if let selectedDevice = state.selectedDevice, let actualOutput = state.actualDevice {
            boundToSelected = selectedDevice.id == actualOutput.id
        } else {
            boundToSelected = nil
        }
        playbackLock.lock()
        let pendingBuffers: Int
        let pendingSamples: Int
        let counters: VirtualAudioPlaybackCounters
        if let deliveryGeneration {
            let pending = pendingByDeliveryGeneration[deliveryGeneration] ?? .init()
            pendingBuffers = pending.buffers
            pendingSamples = pending.samples
            counters = playbackCountersByDeliveryGeneration[deliveryGeneration] ?? .init()
            pruneDeliveryDiagnostics(keeping: deliveryGeneration)
        } else {
            pendingBuffers = pendingVoiceBufferCount
            pendingSamples = pendingVoiceSampleCount
            counters = playbackCounters
        }
        playbackLock.unlock()
        let levelPercent = Int(outputLevelPercentSnapshot.rounded())
        return VirtualAudioOutputDiagnosticSnapshot(
            selectedDeviceKind: .classify(state.selectedDevice),
            actualDeviceKind: .classify(state.actualDevice),
            engineRunning: state.engineRunning,
            playerPlaying: state.playerPlaying,
            boundToSelectedDevice: boundToSelected,
            pendingBuffers: pendingBuffers,
            pendingSamples: pendingSamples,
            outputLevelPercent: levelPercent,
            counters: counters
        )
    }

    private func recordPendingDeliveriesAsInterrupted() {
        for (generation, pending) in pendingByDeliveryGeneration {
            playbackCountersByDeliveryGeneration[generation, default: .init()].interruptedBuffers += pending.buffers
            playbackCountersByDeliveryGeneration[generation, default: .init()].interruptedSamples += pending.samples
        }
        pendingByDeliveryGeneration.removeAll(keepingCapacity: true)
    }

    func atvvPlaybackObservation(deliveryGeneration: Int) -> ATVVAudioDiagnostics.Playback {
        let output = diagnosticSnapshot(deliveryGeneration: deliveryGeneration)
        playbackLock.lock()
        let timing = atvvPlaybackTimings[deliveryGeneration]
        playbackLock.unlock()
        return .init(
            output: output,
            firstPlayedAt: timing?.firstPlayedAt,
            lastPlayedAt: timing?.lastPlayedAt,
            maxQueueWaitMilliseconds: timing?.maxQueueWaitMilliseconds ?? 0
        )
    }

    private func pruneDeliveryDiagnostics(keeping generation: Int) {
        guard playbackCountersByDeliveryGeneration.count > 32 else { return }
        let minimumGeneration = max(0, generation - 16)
        atvvPlaybackTimings = atvvPlaybackTimings.filter {
            $0.key >= minimumGeneration || pendingByDeliveryGeneration[$0.key] != nil
        }
        playbackCountersByDeliveryGeneration = playbackCountersByDeliveryGeneration.filter {
            $0.key >= minimumGeneration || pendingByDeliveryGeneration[$0.key] != nil
        }
    }

    private func basicDiagnosticState() -> String {
        let state = cachedOutputState
        return "engine_running=\(state.engineRunning) player_playing=\(state.playerPlaying) " +
            "selected={\(CoreAudioDeviceCatalog.deviceDiagnostic(state.selectedDevice))}"
    }

    private var isPlaybackReady: Bool {
        let state = cachedOutputState
        return state.ready && VirtualAudioHealthPolicy.isPlaybackReady(
            hasSelectedDevice: state.selectedDevice != nil,
            engineRunning: state.engineRunning,
            playerPlaying: state.playerPlaying
        )
    }

    private func refreshOutputStateOnEngineQueue() {
        dispatchPrecondition(condition: .onQueue(engineQueue))
        let selected = selectedDevice
        let actual = currentOutputDevice()
        let running = engine?.isRunning == true
        let playing = player?.isPlaying == true
        let audibility = CoreAudioDeviceCatalog.virtualAudioAudibilitySnapshot(for: selected)
        let route = CoreAudioDeviceCatalog.routeDiagnostic()
        updateOutputState {
            $0.actualDevice = actual
            $0.engineRunning = running
            $0.playerPlaying = playing
            let healthy = VirtualAudioHealthPolicy.isConfigurationHealthy(
                hasSelectedDevice: $0.selectedDevice != nil,
                engineRunning: running,
                playerPlaying: playing,
                boundToSelectedDevice: $0.selectedDevice?.id == actual?.id,
                routeInvalidated: $0.routeInvalidated
            ) && !audibility.requiresAudibilityRepair(
                targetVolume: VirtualAudioDeviceLevelPolicy.fixedVolumeScalar
            )
            $0.ready = healthy
            $0.healthy = healthy
            $0.route = route
        }
    }

    private func currentOutputDevice() -> AudioDeviceInfo? {
        guard let outputUnit = engine?.outputNode.audioUnit else { return nil }
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioUnitGetProperty(
            outputUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &deviceID,
            &size
        ) == noErr else { return nil }
        return CoreAudioDeviceCatalog.deviceInfo(for: deviceID)
    }

    private func logRejectedWrite(reason: String) {
        rejectedWriteCount += 1
        let now = Date()
        guard now.timeIntervalSince(lastRejectedWriteLogDate) >= 1 else { return }
        lastRejectedWriteLogDate = now
        AppLogger.shared.write(
            "AUDIO WRITE rejected count=\(rejectedWriteCount) reason=\(reason) " +
                "state={\(diagnosticState())}"
        )
    }
}
