import CoreAudio
import Foundation

/// 从 CoreAudio HAL 读取到的一个客户端进程输入状态。
///
/// 只保留通用进程元数据和输入设备 UID。调用方不得记录 bundle ID、PID 或设备名称。
struct VoiceInputProcessActivity: Equatable {
    let pid: pid_t
    let bundleIdentifier: String?
    let isRunningInput: Bool
    let inputDeviceUIDs: [String]
}

/// 以宿主自己的虚拟麦克风设备 UID 为锚点的通用录音活动快照。
struct VoiceInputActivitySnapshot: Equatable {
    let targetDeviceActive: Bool
    let otherDeviceActive: Bool
    let activeProcessCount: Int
    let targetDeviceProcessCount: Int

    static let idle = VoiceInputActivitySnapshot(
        targetDeviceActive: false,
        otherDeviceActive: false,
        activeProcessCount: 0,
        targetDeviceProcessCount: 0
    )

    var isRecording: Bool { targetDeviceActive }
}

/// 判断外部进程是否正在从宿主虚拟麦克风读取音频。
///
/// 不按第三方 bundle ID 匹配。所有进程一视同仁：只看输入流是否活跃，
/// 以及实际输入设备是否包含宿主虚拟麦克风 UID。
enum VoiceInputActivityClassifier {
    static func classify(
        processes: [VoiceInputProcessActivity],
        targetDeviceUID: String,
        ownPID: pid_t = getpid(),
        ownBundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) -> VoiceInputActivitySnapshot {
        guard !targetDeviceUID.isEmpty else { return .idle }
        var activeProcessCount = 0
        var targetProcessCount = 0
        for process in processes where process.isRunningInput {
            if process.pid == ownPID { continue }
            if let ownBundleIdentifier,
               let bundleIdentifier = process.bundleIdentifier,
               isOwnBundleIdentifier(bundleIdentifier, own: ownBundleIdentifier) {
                continue
            }
            let deviceUIDs = process.inputDeviceUIDs.filter { !$0.isEmpty }
            guard !deviceUIDs.isEmpty else { continue }
            activeProcessCount += 1
            if deviceUIDs.contains(targetDeviceUID) {
                targetProcessCount += 1
            }
        }
        return VoiceInputActivitySnapshot(
            targetDeviceActive: targetProcessCount > 0,
            otherDeviceActive: activeProcessCount > targetProcessCount,
            activeProcessCount: activeProcessCount,
            targetDeviceProcessCount: targetProcessCount
        )
    }

    private static func isOwnBundleIdentifier(_ bundleIdentifier: String, own: String) -> Bool {
        bundleIdentifier == own || bundleIdentifier.hasPrefix(own + ".")
    }
}

protocol VoiceInputProcessProviding: AnyObject {
    func readProcesses(completion: @escaping ([VoiceInputProcessActivity]) -> Void)
    func startObserving(onChange: @escaping () -> Void)
    func stopObserving()
}

/// 真实 CoreAudio 进程快照读取器。
///
/// 以系统进程列表和单进程输入属性监听为主；外部调用方还保留低频轮询兜底。
final class CoreAudioVoiceInputProcessProvider: VoiceInputProcessProviding {
    private struct ProcessListenerRegistration {
        let runningInputAddress: AudioObjectPropertyAddress
        let devicesAddress: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }

    private let queue = DispatchQueue(label: "RemoteMic.voiceInputActivity.coreAudio")
    private let logger: (String) -> Void
    private var changeHandler: (() -> Void)?
    private var listening = false
    private var refreshScheduled = false
    private var processListListenerAddress: AudioObjectPropertyAddress?
    private var processListListenerBlock: AudioObjectPropertyListenerBlock?
    private var processListeners: [AudioObjectID: ProcessListenerRegistration] = [:]

    init(logger: @escaping (String) -> Void = { _ in }) {
        self.logger = logger
    }

    func startObserving(onChange: @escaping () -> Void) {
        queue.async { [weak self] in
            guard let self, !self.listening else { return }
            self.listening = true
            self.changeHandler = onChange
            self.installProcessListListenerOnQueue()
            self.refreshProcessListenersOnQueue()
        }
    }

    func stopObserving() {
        queue.async { [weak self] in
            guard let self, self.listening else { return }
            self.listening = false
            self.refreshScheduled = false
            self.changeHandler = nil
            self.removeProcessListListenerOnQueue()
            self.removeAllProcessListenersOnQueue()
        }
    }

    func readProcesses(completion: @escaping ([VoiceInputProcessActivity]) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            completion(self.readProcessesOnQueue())
        }
    }

    private func readProcessesOnQueue() -> [VoiceInputProcessActivity] {
        let processObjects = Self.objectList(
            object: AudioObjectID(kAudioObjectSystemObject),
            selector: kAudioHardwarePropertyProcessObjectList,
            scope: kAudioObjectPropertyScopeGlobal
        )
        return processObjects.compactMap { processObject -> VoiceInputProcessActivity? in
            let runningInput = (Self.uint32Property(
                object: processObject,
                selector: kAudioProcessPropertyIsRunningInput,
                scope: kAudioObjectPropertyScopeGlobal
            ) ?? 0) != 0
            guard runningInput else { return nil }
            guard let pid = Self.pidProperty(processObject),
                  pid > 0
            else { return nil }
            let bundleIdentifier = Self.stringProperty(
                object: processObject,
                selector: kAudioProcessPropertyBundleID,
                scope: kAudioObjectPropertyScopeGlobal
            ).flatMap { $0.isEmpty ? nil : $0 }
            let deviceUIDs = Self.objectList(
                object: processObject,
                selector: kAudioProcessPropertyDevices,
                scope: kAudioObjectPropertyScopeInput
            ).compactMap { deviceID in
                Self.stringProperty(
                    object: deviceID,
                    selector: kAudioDevicePropertyDeviceUID,
                    scope: kAudioObjectPropertyScopeGlobal
                )
            }.filter { !$0.isEmpty }
            return VoiceInputProcessActivity(
                pid: pid,
                bundleIdentifier: bundleIdentifier,
                isRunningInput: true,
                inputDeviceUIDs: deviceUIDs
            )
        }
    }

    // MARK: - CoreAudio listeners

    private func installProcessListListenerOnQueue() {
        var address = Self.address(
            selector: kAudioHardwarePropertyProcessObjectList,
            scope: kAudioObjectPropertyScopeGlobal
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.scheduleCoreAudioRefresh()
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            queue,
            block
        )
        if status == noErr {
            processListListenerAddress = address
            processListListenerBlock = block
        } else {
            logger("VOICE INPUT ACTIVITY listener=process_list result=failed")
        }
    }

    private func removeProcessListListenerOnQueue() {
        guard let address = processListListenerAddress,
              let block = processListListenerBlock
        else { return }
        var mutableAddress = address
        _ = AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &mutableAddress,
            queue,
            block
        )
        processListListenerAddress = nil
        processListListenerBlock = nil
    }

    private func refreshProcessListenersOnQueue() {
        guard listening else { return }
        let processObjects = Self.objectList(
            object: AudioObjectID(kAudioObjectSystemObject),
            selector: kAudioHardwarePropertyProcessObjectList,
            scope: kAudioObjectPropertyScopeGlobal
        )
        let liveObjects = Set(processObjects)
        for objectID in Array(processListeners.keys) where !liveObjects.contains(objectID) {
            removeProcessListenerOnQueue(objectID)
        }
        for objectID in processObjects where processListeners[objectID] == nil {
            installProcessListenerOnQueue(objectID)
        }
    }

    private func installProcessListenerOnQueue(_ objectID: AudioObjectID) {
        var runningInputAddress = Self.address(
            selector: kAudioProcessPropertyIsRunningInput,
            scope: kAudioObjectPropertyScopeGlobal
        )
        var devicesAddress = Self.address(
            selector: kAudioProcessPropertyDevices,
            scope: kAudioObjectPropertyScopeInput
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.scheduleCoreAudioRefresh()
        }
        let runningStatus = AudioObjectAddPropertyListenerBlock(
            objectID,
            &runningInputAddress,
            queue,
            block
        )
        guard runningStatus == noErr else { return }
        let devicesStatus = AudioObjectAddPropertyListenerBlock(
            objectID,
            &devicesAddress,
            queue,
            block
        )
        if devicesStatus != noErr {
            _ = AudioObjectRemovePropertyListenerBlock(
                objectID,
                &runningInputAddress,
                queue,
                block
            )
            return
        }
        processListeners[objectID] = ProcessListenerRegistration(
            runningInputAddress: runningInputAddress,
            devicesAddress: devicesAddress,
            block: block
        )
    }

    private func removeProcessListenerOnQueue(_ objectID: AudioObjectID) {
        guard let registration = processListeners.removeValue(forKey: objectID) else { return }
        var runningInputAddress = registration.runningInputAddress
        var devicesAddress = registration.devicesAddress
        _ = AudioObjectRemovePropertyListenerBlock(
            objectID,
            &runningInputAddress,
            queue,
            registration.block
        )
        _ = AudioObjectRemovePropertyListenerBlock(
            objectID,
            &devicesAddress,
            queue,
            registration.block
        )
    }

    private func removeAllProcessListenersOnQueue() {
        for objectID in Array(processListeners.keys) {
            removeProcessListenerOnQueue(objectID)
        }
    }

    private func scheduleCoreAudioRefresh() {
        guard listening, !refreshScheduled else { return }
        refreshScheduled = true
        queue.async { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            guard self.listening else { return }
            self.refreshProcessListenersOnQueue()
            self.changeHandler?()
        }
    }

    // MARK: - CoreAudio property helpers

    private static func address(
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func uint32Property(
        object: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope
    ) -> UInt32? {
        var address = address(selector: selector, scope: scope)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private static func pidProperty(_ object: AudioObjectID) -> pid_t? {
        var address = address(
            selector: kAudioProcessPropertyPID,
            scope: kAudioObjectPropertyScopeGlobal
        )
        var value: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private static func objectList(
        object: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope
    ) -> [AudioObjectID] {
        var address = address(selector: selector, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr,
              size > 0
        else { return [] }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var values = [AudioObjectID](repeating: 0, count: count)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &values)
        return status == noErr ? values : []
    }

    private static func stringProperty(
        object: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope
    ) -> String? {
        var address = address(selector: selector, scope: scope)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, pointer)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}

/// 以虚拟麦克风设备 UID 观察外部进程录音状态。
///
/// 默认走 CoreAudio 属性监听，并用低频轮询兜底。输出只包含活跃布尔值、设备匹配和计数，
/// 不包含进程名、bundle ID 或设备名称。
final class VoiceInputDeviceActivityMonitor {
    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> VoiceFnTapScheduledTask
    typealias ActivityHandler = (VoiceInputActivitySnapshot) -> Void

    private let provider: VoiceInputProcessProviding
    private let targetDeviceUID: String
    private let pollInterval: TimeInterval
    private let confirmationSamples: Int
    private let schedule: Scheduler
    private let ownPID: pid_t
    private let ownBundleIdentifier: String?
    private let onActivityChange: ActivityHandler
    private let logger: (String) -> Void

    private var running = false
    private var readGeneration: UInt64 = 0
    private var isReading = false
    private var readRequestedWhileInFlight = false
    private var lastEmitted: VoiceInputActivitySnapshot?
    private var pending: VoiceInputActivitySnapshot?
    private var pendingCount = 0
    private var pollTask: VoiceFnTapScheduledTask?
    private var refreshTask: VoiceFnTapScheduledTask?

    private(set) var currentSnapshot: VoiceInputActivitySnapshot = .idle

    /// 最新原始样本（含尚未完成防抖的 pending）。
    /// 开始判断不能因为旧 idle 快照重复发送开始键，也不能沿用旧 active 快照跳过开始键。
    var latestObservedSnapshot: VoiceInputActivitySnapshot {
        pending ?? currentSnapshot
    }

    /// 在后台读取一次当前 CoreAudio 状态并在主队列回调，不阻塞调用线程。
    ///
    /// 用于 `Uncertain` 等需要即时复核、且不能把主线程卡在 HAL 调用的边界。
    func readActivityNow(completion: @escaping (VoiceInputActivitySnapshot) -> Void) {
        let targetDeviceUID = targetDeviceUID
        let ownPID = ownPID
        let ownBundleIdentifier = ownBundleIdentifier
        provider.readProcesses { processes in
            let snapshot = VoiceInputActivityClassifier.classify(
                processes: processes,
                targetDeviceUID: targetDeviceUID,
                ownPID: ownPID,
                ownBundleIdentifier: ownBundleIdentifier
            )
            if Thread.isMainThread {
                completion(snapshot)
            } else {
                DispatchQueue.main.async { completion(snapshot) }
            }
        }
    }

    init(
        provider: VoiceInputProcessProviding,
        targetDeviceUID: String = VirtualMicrophonePolicy.deviceUID,
        pollInterval: TimeInterval = 1.0,
        confirmationSamples: Int = 2,
        schedule: @escaping Scheduler = VoiceFnTapScheduledTask.mainQueue,
        ownPID: pid_t = getpid(),
        ownBundleIdentifier: String? = Bundle.main.bundleIdentifier,
        onActivityChange: @escaping ActivityHandler,
        logger: @escaping (String) -> Void = { _ in }
    ) {
        self.provider = provider
        self.targetDeviceUID = targetDeviceUID
        self.pollInterval = pollInterval
        self.confirmationSamples = max(1, confirmationSamples)
        self.schedule = schedule
        self.ownPID = ownPID
        self.ownBundleIdentifier = ownBundleIdentifier
        self.onActivityChange = onActivityChange
        self.logger = logger
    }

    func start() {
        guard !running else { return }
        running = true
        readGeneration &+= 1
        isReading = false
        readRequestedWhileInFlight = false
        lastEmitted = nil
        pending = nil
        pendingCount = 0
        currentSnapshot = .idle
        provider.startObserving { [weak self] in
            guard let self else { return }
            if Thread.isMainThread {
                self.scheduleRefresh()
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.scheduleRefresh()
                }
            }
        }
        requestRead()
        schedulePoll()
    }

    func stop() {
        guard running else { return }
        running = false
        readGeneration &+= 1
        isReading = false
        readRequestedWhileInFlight = false
        pollTask?.cancel()
        pollTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        provider.stopObserving()
        pending = nil
        pendingCount = 0
        lastEmitted = nil
        currentSnapshot = .idle
    }

    private func schedulePoll() {
        pollTask?.cancel()
        pollTask = schedule(pollInterval) { [weak self] in
            guard let self, self.running else { return }
            self.requestRead()
            self.schedulePoll()
        }
    }

    private func scheduleRefresh() {
        guard running, refreshTask == nil else { return }
        refreshTask = schedule(0.03) { [weak self] in
            guard let self, self.running else { return }
            self.refreshTask = nil
            self.requestRead()
        }
    }

    private func requestRead() {
        guard running else { return }
        if isReading {
            readRequestedWhileInFlight = true
            return
        }
        isReading = true
        let generation = readGeneration
        provider.readProcesses { [weak self] processes in
            guard let self else { return }
            if Thread.isMainThread {
                self.completeRead(processes: processes, generation: generation)
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.completeRead(processes: processes, generation: generation)
                }
            }
        }
    }

    private func completeRead(
        processes: [VoiceInputProcessActivity],
        generation: UInt64
    ) {
        guard running, readGeneration == generation else { return }
        isReading = false
        let observed = VoiceInputActivityClassifier.classify(
            processes: processes,
            targetDeviceUID: targetDeviceUID,
            ownPID: ownPID,
            ownBundleIdentifier: ownBundleIdentifier
        )
        let needsFollowUp = readRequestedWhileInFlight
        readRequestedWhileInFlight = false
        processObserved(observed)
        if needsFollowUp {
            scheduleRefresh()
        }
    }

    private func processObserved(_ observed: VoiceInputActivitySnapshot) {
        guard observed != lastEmitted else {
            pending = nil
            pendingCount = 0
            return
        }
        if observed == pending {
            pendingCount += 1
        } else {
            pending = observed
            pendingCount = 1
        }
        if lastEmitted != nil, pendingCount < confirmationSamples {
            scheduleRefresh()
            return
        }
        emit(observed)
    }

    private func emit(_ snapshot: VoiceInputActivitySnapshot) {
        lastEmitted = snapshot
        pending = nil
        pendingCount = 0
        currentSnapshot = snapshot
        let state: String
        if snapshot.targetDeviceActive {
            state = "recording"
        } else if snapshot.otherDeviceActive {
            state = "other_device"
        } else {
            state = "idle"
        }
        logger(
            "VOICE INPUT ACTIVITY phase=changed state=\(state) " +
                "target_device_active=\(snapshot.targetDeviceActive) " +
                "other_device_active=\(snapshot.otherDeviceActive) " +
                "active_processes=\(snapshot.activeProcessCount) " +
                "target_processes=\(snapshot.targetDeviceProcessCount)"
        )
        onActivityChange(snapshot)
    }
}
