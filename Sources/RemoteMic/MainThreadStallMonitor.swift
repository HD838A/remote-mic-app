import Darwin
import Foundation

/// 主线程上可能长时间阻塞的阶段标签，仅用于卡顿诊断日志。
enum MainThreadPhase: String, CaseIterable {
    case hidProcess = "hid.process"
    case shortcutSend = "shortcut.send"
    case actionPerform = "action.perform"
    case repeatTick = "repeat.tick"
}

/// 卡顿检测的阈值与限流配置。
struct MainThreadStallConfiguration: Equatable {
    /// 心跳间隔；主线程每满这个时间写一次心跳。
    var heartbeatIntervalMilliseconds: UInt64 = 50
    /// 两次心跳间隔超过该值即计为一次卡顿。
    var thresholdMilliseconds: UInt64 = 200
    /// 看门狗检查间隔。
    var watchdogIntervalMilliseconds: UInt64 = 50
    /// 同一卡顿内额外采样的时间点（相对最后一次正常心跳）。
    var sampleOffsetsMilliseconds: [UInt64] = [0, 300, 800, 1_800]
    /// 单次采样最多记录的栈帧数。
    var maxSampleFrames: Int = 20
    /// 一分钟内最多记录多少次卡顿，避免刷屏。
    var maximumLoggedStallsPerMinute: Int = 20
    var rateLimitWindowMilliseconds: UInt64 = 60_000
    /// 超过该间隔视为系统休眠或调试暂停，不记为卡顿。
    var maximumTrackedStallMilliseconds: UInt64 = 10_000
}

struct MainThreadStallObservation: Equatable {
    var lastPhase: String
    var lastPhaseMilliseconds: UInt64
    var recentPhases: [String]
}

/// 一次卡顿的日志文案由纯状态机生成，便于用可控时钟做单测。
struct MainThreadStallTracker {
    struct ActiveStall: Equatable {
        var id: UInt64
        var startedAtHeartbeatMilliseconds: UInt64
        var nextSampleIndex: Int
        var suppressed: Bool
        var observation: MainThreadStallObservation
    }

    let configuration: MainThreadStallConfiguration
    private(set) var active: ActiveStall?
    private var nextStallID: UInt64 = 0
    private var loggedStallTimes: [UInt64] = []

    init(configuration: MainThreadStallConfiguration = MainThreadStallConfiguration()) {
        self.configuration = configuration
    }

    mutating func reset() {
        active = nil
        nextStallID = 0
        loggedStallTimes.removeAll()
    }

    /// `now` 与 `lastHeartbeat` 均为主线程心跳时钟的毫秒值。
    /// 返回本次应写入的日志行；`sample` 只在需要记录采样时调用。
    mutating func evaluate(
        nowMilliseconds now: UInt64,
        lastHeartbeatMilliseconds lastHeartbeat: UInt64,
        observation: MainThreadStallObservation,
        sample: () -> [String]
    ) -> [String] {
        loggedStallTimes.removeAll { logged in
            now >= logged && now - logged >= configuration.rateLimitWindowMilliseconds
        }
        var lines: [String] = []

        if var current = active {
            if lastHeartbeat > current.startedAtHeartbeatMilliseconds {
                active = nil
                guard !current.suppressed else { return lines }
                let gap = lastHeartbeat - current.startedAtHeartbeatMilliseconds
                let duration = gap > configuration.heartbeatIntervalMilliseconds
                    ? gap - configuration.heartbeatIntervalMilliseconds
                    : 0
                lines.append(
                    "MAIN STALL phase=ended stall_id=\(current.id) duration_ms=\(duration) " +
                        "threshold_ms=\(configuration.thresholdMilliseconds) " +
                        "last_phase=\(current.observation.lastPhase) " +
                        "recent=\(Self.formatRecent(current.observation.recentPhases))"
                )
                return lines
            }
            guard !current.suppressed else { return lines }
            let elapsed = now > current.startedAtHeartbeatMilliseconds
                ? now - current.startedAtHeartbeatMilliseconds
                : 0
            while current.nextSampleIndex < configuration.sampleOffsetsMilliseconds.count,
                  elapsed >= configuration.sampleOffsetsMilliseconds[current.nextSampleIndex] {
                let frames = sample()
                lines.append(
                    "MAIN STALL phase=sample stall_id=\(current.id) elapsed_ms=\(elapsed) " +
                        "frames=\(Self.formatFrames(frames, limit: configuration.maxSampleFrames))"
                )
                current.nextSampleIndex += 1
            }
            active = current
            return lines
        }

        guard lastHeartbeat > 0, now >= lastHeartbeat,
              now - lastHeartbeat >= configuration.thresholdMilliseconds,
              now - lastHeartbeat <= configuration.maximumTrackedStallMilliseconds else {
            return lines
        }

        nextStallID += 1
        let id = nextStallID
        let elapsed = now - lastHeartbeat
        let suppressed = loggedStallTimes.count >= configuration.maximumLoggedStallsPerMinute
        if !suppressed {
            loggedStallTimes.append(now)
        }
        var current = ActiveStall(
            id: id,
            startedAtHeartbeatMilliseconds: lastHeartbeat,
            nextSampleIndex: 1,
            suppressed: suppressed,
            observation: observation
        )
        if !suppressed {
            lines.append(
                "MAIN STALL phase=detected stall_id=\(id) " +
                    "threshold_ms=\(configuration.thresholdMilliseconds) elapsed_ms=\(elapsed) " +
                    "last_phase=\(observation.lastPhase) " +
                    "last_phase_ms=\(observation.lastPhaseMilliseconds) " +
                    "recent=\(Self.formatRecent(observation.recentPhases))"
            )
            let frames = sample()
            lines.append(
                "MAIN STALL phase=sample stall_id=\(id) elapsed_ms=\(elapsed) " +
                    "frames=\(Self.formatFrames(frames, limit: configuration.maxSampleFrames))"
            )
        }
        // 看门狗晚到时跳过已经过去的采样时间点，避免同一时刻连续采样。
        while current.nextSampleIndex < configuration.sampleOffsetsMilliseconds.count,
              elapsed >= configuration.sampleOffsetsMilliseconds[current.nextSampleIndex] {
            current.nextSampleIndex += 1
        }
        active = current
        return lines
    }

    static func formatRecent(_ phases: [String]) -> String {
        guard !phases.isEmpty else { return "none" }
        return phases.map(sanitizeToken).joined(separator: ">")
    }

    static func formatFrames(_ frames: [String], limit: Int) -> String {
        guard limit > 0, !frames.isEmpty else { return "unavailable" }
        return frames.prefix(limit).map(sanitizeToken).joined(separator: "|")
    }

    private static func sanitizeToken(_ token: String) -> String {
        let sanitized = token.replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "\n", with: "_")
            .replacingOccurrences(of: "\r", with: "_")
        return sanitized.isEmpty ? "unknown" : sanitized
    }
}

/// 在不挂起主线程的前提下，由看门狗线程抓取主线程调用栈。
///
/// 挂起窗口内只做 Mach 调用与写入预分配缓冲区，不分配内存、不拿锁，
/// 避免与停住的主线程互相等待。
final class MainThreadStackSampler {
    private let maxFrames: Int
    private let frameBuffer: UnsafeMutablePointer<UInt64>
    private let pairBuffer: UnsafeMutablePointer<UInt64>

    init(maxFrames: Int = 20) {
        let count = max(1, maxFrames)
        self.maxFrames = count
        frameBuffer = UnsafeMutablePointer<UInt64>.allocate(capacity: count)
        frameBuffer.initialize(repeating: 0, count: count)
        pairBuffer = UnsafeMutablePointer<UInt64>.allocate(capacity: 2)
        pairBuffer.initialize(repeating: 0, count: 2)
    }

    deinit {
        frameBuffer.deinitialize(count: maxFrames)
        frameBuffer.deallocate()
        pairBuffer.deinitialize(count: 2)
        pairBuffer.deallocate()
    }

    /// 仅由看门狗串行队列调用。`mainThreadPort` 是主线程的 Mach 线程端口。
    func sample(mainThreadPort: thread_t) -> [String] {
        guard mainThreadPort != 0 else { return [] }
        let frameCount = captureFrames(mainThreadPort: mainThreadPort)
        guard frameCount > 0 else { return [] }
        return (0..<frameCount).map { index in
            Self.describe(frameBuffer[index])
        }
    }

    private func captureFrames(mainThreadPort: thread_t) -> Int {
        guard thread_suspend(mainThreadPort) == KERN_SUCCESS else { return 0 }
        defer { thread_resume(mainThreadPort) }

        var pc: UInt64 = 0
        var fp: UInt64 = 0
        #if arch(x86_64)
        var state = x86_thread_state64_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<x86_thread_state64_t>.size / MemoryLayout<natural_t>.size
        )
        let result: kern_return_t = withUnsafeMutablePointer(to: &state) { pointer in
            pointer.withMemoryRebound(to: natural_t.self, capacity: Int(count)) { raw in
                thread_get_state(mainThreadPort, x86_THREAD_STATE64, raw, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        pc = UInt64(state.__rip)
        fp = UInt64(state.__rbp)
        #elseif arch(arm64)
        var state = arm_thread_state64_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size
        )
        let result: kern_return_t = withUnsafeMutablePointer(to: &state) { pointer in
            pointer.withMemoryRebound(to: natural_t.self, capacity: Int(count)) { raw in
                thread_get_state(mainThreadPort, ARM_THREAD_STATE64, raw, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        pc = UInt64(state.__pc) & 0x0000_FFFF_FFFF_FFFF
        fp = UInt64(state.__fp) & 0x0000_FFFF_FFFF_FFFF
        #else
        return 0
        #endif

        guard pc != 0 else { return 0 }
        frameBuffer[0] = pc
        var frameCount = 1
        var stackPointer = fp
        let task = mach_task_self_
        while frameCount < maxFrames, stackPointer != 0,
              stackPointer % UInt64(MemoryLayout<UInt64>.alignment) == 0 {
            var outSize: vm_size_t = 0
            let result = vm_read_overwrite(
                task,
                vm_address_t(stackPointer),
                vm_size_t(MemoryLayout<UInt64>.size * 2),
                vm_address_t(UInt(bitPattern: pairBuffer)),
                &outSize
            )
            guard result == KERN_SUCCESS, outSize == vm_size_t(MemoryLayout<UInt64>.size * 2) else {
                break
            }
            #if arch(arm64)
            let nextFramePointer = pairBuffer[0] & 0x0000_FFFF_FFFF_FFFF
            let returnAddress = pairBuffer[1] & 0x0000_FFFF_FFFF_FFFF
            #else
            let nextFramePointer = pairBuffer[0]
            let returnAddress = pairBuffer[1]
            #endif
            guard returnAddress != 0 else { break }
            frameBuffer[frameCount] = returnAddress
            frameCount += 1
            // 栈由高地址向低地址生长，调用者的帧指针必须更高且跨度合理。
            guard nextFramePointer > stackPointer,
                  nextFramePointer - stackPointer < 8 * 1_024 * 1_024 else {
                break
            }
            stackPointer = nextFramePointer
        }
        return frameCount
    }

    /// 解析为 `模块!符号+偏移` 或 `模块+偏移`，不包含任何用户内容。
    static func describe(_ address: UInt64) -> String {
        guard address != 0, let pointer = UnsafeRawPointer(bitPattern: UInt(address)) else {
            return "unknown"
        }
        var info = Dl_info()
        guard dladdr(pointer, &info) != 0 else {
            return String(format: "0x%lx", address)
        }
        let module = info.dli_fname
            .map { URL(fileURLWithPath: String(cString: $0)).lastPathComponent } ?? "unknown"
        if let symbol = info.dli_sname, let symbolAddress = info.dli_saddr {
            let offset = address >= UInt64(UInt(bitPattern: symbolAddress))
                ? address - UInt64(UInt(bitPattern: symbolAddress))
                : 0
            return "\(module)!\(String(cString: symbol))+0x\(String(offset, radix: 16))"
        }
        let base = UInt64(UInt(bitPattern: info.dli_fbase))
        let offset = address >= base ? address - base : 0
        return "\(module)+0x\(String(offset, radix: 16))"
    }
}

/// 开发诊断：默认关闭，只能从状态栏菜单「开发 > 卡顿检测」开启。
///
/// 主线程每 50 ms 写一次心跳；独立队列上的看门狗发现心跳停止超过阈值后
/// 记录卡顿起止、最近阶段与主线程调用栈采样，全部写入现有 `runtime.log`。
/// 关闭时不创建定时器，阶段打点直接返回。
final class MainThreadStallMonitor {
    static let shared = MainThreadStallMonitor()

    let configuration: MainThreadStallConfiguration
    private let log: (String) -> Void
    private let clock: () -> UInt64
    private let watchdogQueue = DispatchQueue(
        label: "com.hd838a.RemoteMic.main-thread-stall",
        qos: .userInitiated
    )
    private let stateLock = NSLock()
    private let phaseLock = NSLock()
    private var enabledValue = false
    private var heartbeatMilliseconds: UInt64 = 0
    private var heartbeatTimer: DispatchSourceTimer?
    private var watchdogTimer: DispatchSourceTimer?
    private var mainThreadPort: thread_t = 0
    private var tracker: MainThreadStallTracker
    private let sampler: MainThreadStackSampler
    private var phaseStack: [(phase: MainThreadPhase, startedAt: UInt64)] = []
    private var recentPhaseEvents: [String] = []
    private var phaseDiagnosticsEnabled = false

    init(
        configuration: MainThreadStallConfiguration = MainThreadStallConfiguration(),
        log: @escaping (String) -> Void = { AppLogger.shared.write($0) },
        clock: @escaping () -> UInt64 = MainThreadStallMonitor.monotonicMilliseconds,
        sampler: MainThreadStackSampler? = nil
    ) {
        self.configuration = configuration
        self.log = log
        self.clock = clock
        self.sampler = sampler ?? MainThreadStackSampler(
            maxFrames: configuration.maxSampleFrames
        )
        tracker = MainThreadStallTracker(configuration: configuration)
    }

    static func monotonicMilliseconds() -> UInt64 {
        DispatchTime.now().uptimeNanoseconds / 1_000_000
    }

    var isEnabled: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return enabledValue
    }

    /// 主线程调用；其他线程会切到主队列执行（主线程心跳与 Mach 端口都要求主线程上下文）。
    func setEnabled(_ enabled: Bool) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.setEnabled(enabled) }
            return
        }
        if enabled {
            start()
        } else {
            stop()
        }
    }

    private func start() {
        stateLock.lock()
        guard !enabledValue else {
            stateLock.unlock()
            return
        }
        enabledValue = true
        heartbeatMilliseconds = clock()
        stateLock.unlock()

        phaseLock.lock()
        phaseDiagnosticsEnabled = true
        phaseStack.removeAll()
        recentPhaseEvents.removeAll()
        phaseLock.unlock()

        watchdogQueue.sync {
            tracker = MainThreadStallTracker(configuration: configuration)
        }
        mainThreadPort = mach_thread_self()

        let heartbeat = DispatchSource.makeTimerSource(queue: .main)
        let heartbeatInterval = Int(configuration.heartbeatIntervalMilliseconds)
        heartbeat.schedule(
            deadline: .now() + .milliseconds(heartbeatInterval),
            repeating: .milliseconds(heartbeatInterval),
            leeway: .milliseconds(0)
        )
        heartbeat.setEventHandler { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            self.heartbeatMilliseconds = self.clock()
            self.stateLock.unlock()
        }
        heartbeatTimer = heartbeat
        heartbeat.resume()

        let watchdog = DispatchSource.makeTimerSource(queue: watchdogQueue)
        let watchdogInterval = Int(configuration.watchdogIntervalMilliseconds)
        watchdog.schedule(
            deadline: .now() + .milliseconds(watchdogInterval),
            repeating: .milliseconds(watchdogInterval),
            leeway: .milliseconds(5)
        )
        watchdog.setEventHandler { [weak self] in self?.watchdogTick() }
        watchdogTimer = watchdog
        watchdog.resume()

        log(
            "MAIN STALL DIAGNOSTICS phase=started threshold_ms=\(configuration.thresholdMilliseconds) " +
                "heartbeat_ms=\(configuration.heartbeatIntervalMilliseconds) " +
                "watchdog_ms=\(configuration.watchdogIntervalMilliseconds) " +
                "sample_offsets_ms=\(configuration.sampleOffsetsMilliseconds.map(String.init).joined(separator: ",")) " +
                "max_frames=\(configuration.maxSampleFrames) " +
                "max_stalls_per_minute=\(configuration.maximumLoggedStallsPerMinute)"
        )
    }

    private func stop() {
        stateLock.lock()
        guard enabledValue else {
            stateLock.unlock()
            return
        }
        enabledValue = false
        heartbeatMilliseconds = 0
        stateLock.unlock()

        heartbeatTimer?.cancel()
        heartbeatTimer = nil
        watchdogTimer?.cancel()
        watchdogTimer = nil

        phaseLock.lock()
        phaseDiagnosticsEnabled = false
        phaseStack.removeAll()
        recentPhaseEvents.removeAll()
        phaseLock.unlock()

        watchdogQueue.sync {
            tracker.reset()
        }
        if mainThreadPort != 0 {
            mach_port_deallocate(mach_task_self_, mainThreadPort)
            mainThreadPort = 0
        }
        log("MAIN STALL DIAGNOSTICS phase=stopped")
    }

    private func watchdogTick() {
        let now = clock()
        stateLock.lock()
        let lastHeartbeat = heartbeatMilliseconds
        stateLock.unlock()

        // 系统休眠、调试器暂停或时钟跳变：重置基线，不记卡顿。
        if lastHeartbeat > 0, now > lastHeartbeat,
           now - lastHeartbeat > configuration.maximumTrackedStallMilliseconds {
            stateLock.lock()
            heartbeatMilliseconds = now
            stateLock.unlock()
            tracker.reset()
            log("MAIN STALL DIAGNOSTICS phase=resync gap_ms=\(now - lastHeartbeat)")
            return
        }

        let observation = phaseSnapshot(now: now)
        let lines = tracker.evaluate(
            nowMilliseconds: now,
            lastHeartbeatMilliseconds: lastHeartbeat,
            observation: observation
        ) { [weak self] in
            guard let self else { return [] }
            return self.sampler.sample(mainThreadPort: self.mainThreadPort)
        }
        for line in lines {
            log(line)
        }
    }

    private func phaseSnapshot(now: UInt64) -> MainThreadStallObservation {
        phaseLock.lock()
        defer { phaseLock.unlock() }
        if let top = phaseStack.last {
            let elapsed = now >= top.startedAt ? now - top.startedAt : 0
            return MainThreadStallObservation(
                lastPhase: top.phase.rawValue,
                lastPhaseMilliseconds: elapsed,
                recentPhases: recentPhaseEvents
            )
        }
        return MainThreadStallObservation(
            lastPhase: "main",
            lastPhaseMilliseconds: 0,
            recentPhases: recentPhaseEvents
        )
    }

    /// 阶段打点仅在开启时生效；进入/离开必须成对调用。
    static func enterPhase(_ phase: MainThreadPhase) {
        shared.enter(phase)
    }

    static func leavePhase(_ phase: MainThreadPhase) {
        shared.leave(phase)
    }

    private func enter(_ phase: MainThreadPhase) {
        phaseLock.lock()
        defer { phaseLock.unlock() }
        guard phaseDiagnosticsEnabled else { return }
        phaseStack.append((phase, clock()))
        if phaseStack.count > 8 {
            phaseStack.removeFirst(phaseStack.count - 8)
        }
        recentPhaseEvents.append(phase.rawValue)
        if recentPhaseEvents.count > 6 {
            recentPhaseEvents.removeFirst(recentPhaseEvents.count - 6)
        }
    }

    private func leave(_ phase: MainThreadPhase) {
        phaseLock.lock()
        defer { phaseLock.unlock() }
        guard phaseDiagnosticsEnabled else { return }
        if let index = phaseStack.lastIndex(where: { $0.phase == phase }) {
            phaseStack.removeSubrange(index...)
        }
    }
}
