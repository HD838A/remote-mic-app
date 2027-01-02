import AppKit
import AVFoundation
import Combine
import CoreAudio
import CoreBluetooth
import Foundation
import SayAllMacRemoteCore

enum MobileVoiceSource: Equatable {
    case nearbyPhone
    case nearbyWatch
    /// 云端手机遥控通道：微信小程序使用，网页版已下线但旧浏览器协议保持兼容。
    case web
    case macMicrophone

    @discardableResult
    func updateVoiceTrigger(_ action: () -> Bool) -> Bool {
        // Mac microphone mode only supplies audio; the user controls dictation.
        guard self != .macMicrophone else { return true }
        return action()
    }

    var logName: String {
        switch self {
        case .nearbyPhone: return "iphone"
        case .nearbyWatch: return "watch"
        case .web: return "web"
        case .macMicrophone: return "mac_microphone"
        }
    }
}

enum MobileVoiceStartDisposition: Equatable {
    case startNow
    case deferUntilStopped
    case busy
}

enum MobileVoiceRestartPolicy {
    static func startDisposition(
        requested: MobileVoiceSource,
        active: MobileVoiceSource?,
        stopping: MobileVoiceSource?
    ) -> MobileVoiceStartDisposition {
        guard let active else { return .startNow }
        if active == requested, stopping == requested { return .deferUntilStopped }
        return .busy
    }

    static func shouldCancelPendingRestart(
        stopped: MobileVoiceSource,
        pending: MobileVoiceSource?
    ) -> Bool {
        pending == stopped
    }
}

enum MobileVoiceWatchRecoveryPolicy {
    static let noAudioTimeout: TimeInterval = 5

    static func shouldRecover(
        startedAt: Date,
        now: Date,
        receivedBatchCount: Int
    ) -> Bool {
        receivedBatchCount == 0 &&
            now.timeIntervalSince(startedAt) >= noAudioTimeout
    }
}

struct HIDPermissionSnapshot: Equatable {
    let inputMonitoringGranted: Bool
    let accessibilityGranted: Bool

    static var current: HIDPermissionSnapshot {
        HIDPermissionSnapshot(
            inputMonitoringGranted: HIDRemoteMonitor.isInputMonitoringGranted,
            accessibilityGranted: KeyboardInjector.isAccessibilityTrusted
        )
    }
}

enum HIDPermissionRecoveryPolicy {
    static func shouldReapplySettings(
        started: Bool,
        customMappingEnabled: Bool,
        voiceKeyMode: VoiceKeyMode = .function,
        voiceFnTapModeEnabled: Bool = false,
        softwareVoiceKeyHeld: Bool = false,
        previous: HIDPermissionSnapshot?,
        current: HIDPermissionSnapshot
    ) -> Bool {
        guard started,
              (
                  customMappingEnabled ||
                      voiceKeyMode.requiresAccessibility ||
                      voiceFnTapModeEnabled ||
                      softwareVoiceKeyHeld
              ),
              let previous
        else { return false }
        return previous != current
    }
}

enum SoftwareFnHoldVoiceStartReadinessPolicy {
    static func canReuseHealthyRuntime(
        customMappingEnabled: Bool,
        permission: HIDPermissionSnapshot,
        requiresCleanupBeforeMapping: Bool,
        hasDiscoveryMonitor: Bool,
        allProfileMonitorsPresent: Bool
    ) -> Bool {
        customMappingEnabled &&
            permission.accessibilityGranted &&
            permission.inputMonitoringGranted &&
            !requiresCleanupBeforeMapping &&
            hasDiscoveryMonitor &&
            allProfileMonitorsPresent
    }
}

private final class VoiceStartAudioGateRuntime {
    var gate = VoiceStartAudioGate()
    var pollTimer: DispatchSourceTimer?
    var pollGeneration: UInt64 = 0
    var readerQueryInFlight = false
    var loggedWaiting = false
    var operationID = "unknown"
}

enum HIDMappingRecoveryPolicy {
    static let retryDelays: [TimeInterval] = [0.5, 1, 2, 4, 8]

    static func shouldPreserveFnTapPreferenceAfterMappingFailure(
        hasMatchingServices: Bool, restoredFnTap: Bool = false
    ) -> Bool {
        restoredFnTap || !hasMatchingServices
    }

    static func retryDelay(
        forAttempt attempt: Int,
        started: Bool,
        readyBridgeCount: Int,
        hasMatchingServices: Bool
    ) -> TimeInterval? {
        guard started,
              readyBridgeCount > 0,
              !hasMatchingServices,
              retryDelays.indices.contains(attempt)
        else { return nil }
        return retryDelays[attempt]
    }

    /// 设备已经匹配、但它的 HID 服务还枚举不出来时的重试间隔。
    ///
    /// 与 `retryDelay` 共用同一组退避间隔，但不要求蓝牙桥已经 ready：设备已经匹配
    /// 本身就是它在位的证据，而重连时设备总是先于服务出现。2026-11-13 的 Intel 现场
    /// 只有一次 `HID NATIVE MAPPING phase=prepare result=pending reason=no_service`，
    /// 之后不再重试，F5→Fn 映射再也没写回去，语音键的原生 F5 直接进了系统。
    static func deviceVerificationRetryDelay(
        forAttempt attempt: Int,
        started: Bool,
        hasMatchingServices: Bool
    ) -> TimeInterval? {
        guard started,
              !hasMatchingServices,
              retryDelays.indices.contains(attempt)
        else { return nil }
        return retryDelays[attempt]
    }

    /// 服务已经枚举出来、但写入后回读不一致时的重试间隔。
    ///
    /// 这一类的失败不能用 `hasMatchingServices` 当门槛：失败恰恰发生在服务存在、
    /// 系统瞬时多枚举出一份重复服务的时刻，重复服务几秒内就会消失。2026-11-23
    /// 的 RC003 现场只有一次 `reason=mapping_not_verified`，之后再不重试，整场
    /// 按键都不被接管。
    static func verificationFailedRetryDelay(
        forAttempt attempt: Int,
        started: Bool
    ) -> TimeInterval? {
        guard started, retryDelays.indices.contains(attempt) else { return nil }
        return retryDelays[attempt]
    }
}

/// 系统唤醒后补写语音键映射的有限重试。
///
/// 语音键的 `F5 → Fn` 只由 `applyHIDSettings()` 写入，而该方法只在蓝牙桥从非
/// ready 进入 ready 时触发。唤醒时若链路没有发生跃迁（例如睡前本来就没就绪，
/// `RemoteWakeRecoveryPolicy` 会直接跳过唤醒重连），HID 服务虽然重新附着、普通键
/// 也重新中和，语音键却会一直保持原始 F5，第三方语音工具收不到 Fn。
///
/// 用户真正回来时（屏幕唤醒）是一个明确事件，这里不再依赖蓝牙状态，直接做有界补写。
enum VoiceFunctionMappingWakeRecoveryPolicy {
    /// 唤醒后 HID 服务可能晚于蓝牙就绪才枚举出来；四次尝试覆盖约 17.5 秒，
    /// 之后停止，不持续轮询。
    static let retryDelays: [TimeInterval] = [0.5, 2, 5, 10]

    /// `systemDidWake` 在睡眠期间每 40 秒左右会被维护性暗唤醒触发一次，屏幕并不点亮，
    /// 也没有用户操作。现场日志里一次 5 小时的睡眠有 503 次 `system_did_wake`、只有
    /// 12 次 `screen_did_wake`；只在系统唤醒上排程会让整夜产生上千次空写。
    ///
    /// 亮屏可能早于会话激活。等最后一个挂起原因解除再排程，避免首轮补写
    /// 在解锁前被取消。会话激活和系统唤醒都要排除屏幕仍关闭的情况。
    static func shouldSchedule(
        event: SystemAudioLifecycleEvent,
        started: Bool,
        customMappingEnabled: Bool,
        isSuspended: Bool,
        displayAsleep: Bool
    ) -> Bool {
        guard started, customMappingEnabled, !isSuspended else { return false }
        switch event {
        case .screenDidWake:
            return true
        case .systemDidWake, .sessionDidBecomeActive:
            return !displayAsleep
        default:
            return false
        }
    }

    /// 不在排程前用 `voiceFunctionMapper.isApplied` 提前判定：那个标记只描述
    /// 上一次写入，唤醒后系统可能已经重建了 HID 服务，标记仍是旧值。每次唤醒
    /// 都按真实枚举结果重写，四次跑满后停止。
    static func retryDelay(forAttempt attempt: Int, started: Bool) -> TimeInterval? {
        guard started, retryDelays.indices.contains(attempt) else { return nil }
        return retryDelays[attempt]
    }
}

enum MobileVoiceStopDisposition: Equatable {
    case ignoredInactive
    case ignoredAlreadyStopping(cancelledPendingRestart: Bool)
    case begin(generation: UInt64)
}

enum MobileVoiceStopCompletion: Equatable {
    case ignored
    case stopped
    case restart(MobileVoiceSource)
}

struct MobileVoiceLifecycleState {
    private(set) var activeSource: MobileVoiceSource?
    private(set) var stoppingSource: MobileVoiceSource?
    private(set) var pendingRestartSource: MobileVoiceSource?
    private(set) var stopGeneration: UInt64 = 0

    mutating func markStarted(_ source: MobileVoiceSource) {
        activeSource = source
    }

    mutating func requestStart(_ source: MobileVoiceSource) -> MobileVoiceStartDisposition {
        let disposition = MobileVoiceRestartPolicy.startDisposition(
            requested: source,
            active: activeSource,
            stopping: stoppingSource
        )
        guard disposition == .deferUntilStopped else { return disposition }
        guard pendingRestartSource == nil else { return .busy }
        pendingRestartSource = source
        return disposition
    }

    mutating func beginStop(_ source: MobileVoiceSource) -> MobileVoiceStopDisposition {
        guard activeSource == source else { return .ignoredInactive }
        guard stoppingSource != source else {
            let cancelledPendingRestart = MobileVoiceRestartPolicy.shouldCancelPendingRestart(
                stopped: source,
                pending: pendingRestartSource
            )
            if cancelledPendingRestart {
                pendingRestartSource = nil
            }
            return .ignoredAlreadyStopping(
                cancelledPendingRestart: cancelledPendingRestart
            )
        }
        stoppingSource = source
        stopGeneration &+= 1
        return .begin(generation: stopGeneration)
    }

    mutating func completeStop(
        _ source: MobileVoiceSource,
        generation: UInt64
    ) -> MobileVoiceStopCompletion {
        guard stopGeneration == generation,
              activeSource == source,
              stoppingSource == source
        else { return .ignored }
        activeSource = nil
        stoppingSource = nil
        guard pendingRestartSource == source else { return .stopped }
        pendingRestartSource = nil
        return .restart(source)
    }

    @discardableResult
    mutating func reset() -> Bool {
        stopGeneration &+= 1
        let cancelledPendingRestart = pendingRestartSource != nil
        activeSource = nil
        stoppingSource = nil
        pendingRestartSource = nil
        return cancelledPendingRestart
    }
}

private struct AppleRemoteButtonGestureKey: Hashable {
    let device: SiriRemoteDeviceIdentity
    let button: RemoteButton
}

enum AppleRemoteInteractionPolicy {
    static func repeatIntervalMilliseconds(
        for button: RemoteButton,
        configured: ConfiguredButtonAction,
        hasSecondaryAction: Bool,
        hasSingleActionOverride: Bool,
        frontmostBundleIdentifier: String?
    ) -> UInt64? {
        guard !hasSecondaryAction,
              !hasSingleActionOverride,
              configured.action != .disabled,
              configured.action != .appSwitcher,
              HIDRemoteMonitor.shouldRepeat(
                  configured: configured,
                  frontmostBundleIdentifier: frontmostBundleIdentifier
              )
        else { return nil }
        return HIDRemoteTiming.repeatIntervalMilliseconds(for: button)
    }

    static func repeatIntervalMilliseconds(
        for button: RemoteButton,
        action: ButtonAction,
        hasSecondaryAction: Bool,
        hasSingleActionOverride: Bool,
        frontmostBundleIdentifier: String?
    ) -> UInt64? {
        repeatIntervalMilliseconds(
            for: button,
            configured: ConfiguredButtonAction(action: action, shortcut: nil),
            hasSecondaryAction: hasSecondaryAction,
            hasSingleActionOverride: hasSingleActionOverride,
            frontmostBundleIdentifier: frontmostBundleIdentifier
        )
    }

    static func blocksTouch(activeVoiceDeviceCount: Int, voiceStopping: Bool) -> Bool {
        activeVoiceDeviceCount > 0 || voiceStopping
    }
}

struct AppleRemoteCircularNavigationAccumulator {
    static let stepThreshold = 18.0
    static let maximumStepsPerEvent = 3

    private(set) var pendingPixels = 0.0

    mutating func consume(_ pixels: Double) -> Int {
        guard pixels != 0 else { return 0 }
        if pendingPixels != 0, pendingPixels.sign != pixels.sign {
            pendingPixels = 0
        }
        pendingPixels += pixels
        let availableSteps = Int(abs(pendingPixels) / Self.stepThreshold)
        guard availableSteps > 0 else { return 0 }

        let emittedSteps = min(availableSteps, Self.maximumStepsPerEvent)
        let direction = pendingPixels > 0 ? 1 : -1
        pendingPixels -= Double(direction * emittedSteps) * Self.stepThreshold
        return direction * emittedSteps
    }

    mutating func reset() {
        pendingPixels = 0
    }

    static func movesLeft(for steps: Int) -> Bool {
        // The Siri Remote click-wheel contract emits negative pixels clockwise
        // and positive pixels counter-clockwise.
        steps > 0
    }
}

struct MobileRemoteButtonObservation: Equatable {
    let source: UsageEventSource
    let button: RemoteButton
}

private struct ManagedDefaultInputTransition {
    let virtualUID: String
    let fallbackUID: String
}

enum BluetoothVoiceStopPolicy {
    /// Remote stop ends capture but must not discard PCM already scheduled for playback.
    static func shouldFlushAudio(handledByFnTapMode _: Bool) -> Bool {
        false
    }

    /// The remote's 60-second timeout is not a physical Fn release: the target
    /// voice tool can remain in its hold-to-dictate state. Force one software
    /// Fn up only for that timeout, and only when the hardware-mapped key is not
    /// already managed by the software latch or the Fn-tap session.
    static func shouldForceHardwareVoiceKeyRelease(
        mode: VoiceKeyMode,
        fnTapEnabled: Bool,
        isHeldByLatch: Bool,
        reason: BluetoothVoiceStopReason?
    ) -> Bool {
        !fnTapEnabled &&
            !isHeldByLatch &&
            mode.usesHardwareMapping &&
            reason == .remoteTimeout
    }
}

enum VoiceKeyPendingDownPolicy {
    static func shouldRejectStart(
        streaming: Bool,
        pendingDown: Bool
    ) -> Bool {
        streaming && pendingDown
    }
}

/// 语音键软件按下失败的具体阶段。
///
/// 公开事件原先只允许一个 `voice_key_press_failed`，现场无法区分是待定按键没
/// 清掉、输入法准备失败，还是辅助功能没生效。这里把内部三个失败分支映射成稳定
/// reason，只影响诊断，不改变任何按键行为。
enum VoiceKeyPressFailure: String {
    case notNeutralized = "voice_key_not_neutralized"
    case pendingDown = "voice_key_pending_down"
    case sourcePrepare = "voice_key_source_prepare_failed"
    case injectDenied = "voice_key_inject_denied"
    case injectFailed = "voice_key_inject_failed"
}

/// 公开事件原先只记录 `bluetooth_unavailable`，把关闭、权限拒绝、系统重置和
/// 未初始化合并成同一条。这里按 `BluetoothBridgeState` 的状态键拆开，只影响
/// 诊断 reason，不改变连接行为。
enum BluetoothUnavailablePublicReason {
    static func reason(forStatusKey key: String) -> String {
        switch key {
        case "bluetooth.status.off": return "bluetooth_powered_off"
        case "bluetooth.status.permission_denied": return "bluetooth_permission_denied"
        case "bluetooth.status.unsupported": return "bluetooth_unsupported"
        case "bluetooth.status.resetting": return "bluetooth_resetting"
        case "bluetooth.status.initializing": return "bluetooth_initializing"
        default: return "bluetooth_unavailable"
        }
    }
}

struct CommandVoiceActivationAudioBuffer {
    private let maximumSampleCount: Int
    private var samples: [Int16] = []
    private(set) var isWaiting = false

    init(maximumSampleCount: Int = 8_000) {
        self.maximumSampleCount = maximumSampleCount
    }

    var bufferedSampleCount: Int {
        samples.count
    }

    mutating func begin() {
        samples.removeAll(keepingCapacity: true)
        isWaiting = true
    }

    mutating func appendIfWaiting(_ newSamples: [Int16]) -> Bool {
        guard isWaiting else { return false }
        samples.append(contentsOf: newSamples)
        if samples.count > maximumSampleCount {
            samples.removeFirst(samples.count - maximumSampleCount)
        }
        return true
    }

    mutating func drain() -> [Int16] {
        guard isWaiting else { return [] }
        isWaiting = false
        defer { samples.removeAll(keepingCapacity: true) }
        return samples
    }

    mutating func cancel() {
        isWaiting = false
        samples.removeAll(keepingCapacity: true)
    }
}

/// PCM from later physical presses belongs to its own ATVV operation while
/// the preceding press is waiting for the virtual microphone.
struct BluetoothVoiceStartupQueue {
    struct Entry {
        let diagnostic: ATVVAudioDiagnostics
        let fnRoute: XiaomiFnRoute?
        var samples: [Int16] = []
        var stopReason: BluetoothVoiceStopReason?
    }

    private(set) var entries: [Entry] = []
    private let maximumSamples: Int

    init(maximumSamples: Int = AudioConfigurationRetryPolicy.bluetoothStartupBufferSampleCount) {
        self.maximumSamples = maximumSamples
    }

    mutating func begin(_ diagnostic: ATVVAudioDiagnostics, fnRoute: XiaomiFnRoute? = nil) -> Bool {
        guard entries.count < 8, entries.last?.diagnostic !== diagnostic else { return false }
        entries.append(Entry(diagnostic: diagnostic, fnRoute: fnRoute))
        return true
    }

    /// A nil result means this packet belongs to another operation.
    mutating func append(_ samples: [Int16], to diagnostic: ATVVAudioDiagnostics?) -> Bool? {
        guard let index = entries.indices.last, entries[index].diagnostic === diagnostic,
              entries[index].stopReason == nil else { return nil }
        let sampleCount = entries.reduce(0) { $0 + $1.samples.count }
        guard samples.count <= maximumSamples - sampleCount else { return false }
        entries[index].samples.append(contentsOf: samples)
        return true
    }

    mutating func stop(_ diagnostic: ATVVAudioDiagnostics?, reason: BluetoothVoiceStopReason) -> Bool {
        guard let index = entries.indices.last, entries[index].diagnostic === diagnostic else { return false }
        entries[index].stopReason = reason
        return true
    }

    mutating func takeFirst() -> Entry? {
        guard !entries.isEmpty else { return nil }
        return entries.removeFirst()
    }

    mutating func cancelLast(_ diagnostic: ATVVAudioDiagnostics?) -> Entry? {
        guard entries.last?.diagnostic === diagnostic, !entries.isEmpty else { return nil }
        return entries.removeLast()
    }
}

enum VoiceSamplePresentationPolicy {
    static func shouldPublishReceipt(
        hasReceivedSamples: Bool,
        sampleCount: Int
    ) -> Bool {
        sampleCount > 0 && !hasReceivedSamples
    }
}

struct AudioRecoveryCoalescingState {
    private(set) var pendingEventCount = 0
    private(set) var includesHardwareChange = false

    mutating func recordEvent(reason: String) {
        pendingEventCount += 1
        if reason == "hardware_change" {
            includesHardwareChange = true
        }
    }

    mutating func consumePendingEvents() -> (count: Int, includesHardwareChange: Bool) {
        let result = (pendingEventCount, includesHardwareChange)
        pendingEventCount = 0
        includesHardwareChange = false
        return result
    }

    mutating func reset() {
        pendingEventCount = 0
        includesHardwareChange = false
    }
}

enum AudioConfigurationCompletionPolicy {
    static func reportsReady(configured: Bool, readyNow: Bool) -> Bool {
        configured && readyNow
    }
}

enum AudioRecoveryBackoffPolicy {
    static let retryDelays: [TimeInterval] = [2, 4, 8]

    static func retryDelay(forRetry retry: Int) -> TimeInterval? {
        guard retry >= 0, retryDelays.indices.contains(retry) else { return nil }
        return retryDelays[retry]
    }
}

struct AudioRecoveryBackoffState {
    private(set) var retryCount = 0

    mutating func nextRetryDelay() -> TimeInterval? {
        guard let delay = AudioRecoveryBackoffPolicy.retryDelay(forRetry: retryCount) else {
            return nil
        }
        retryCount += 1
        return delay
    }

    mutating func reset() {
        retryCount = 0
    }

    var exhausted: Bool {
        AudioRecoveryBackoffPolicy.retryDelay(forRetry: retryCount) == nil
    }
}

struct BluetoothVoiceTailSnapshot: Equatable {
    let sampleCount: Int
    let durationMilliseconds: Int
    let nonZeroSampleCount: Int
    let peak: Int
    let rms: Int
    let finalWindowSampleCount: Int
    let finalWindowDurationMilliseconds: Int
    let finalWindowNonZeroSampleCount: Int
    let finalWindowPeak: Int
    let finalWindowRMS: Int
    let lastAudioAgeMilliseconds: Int?
    /// 整段会话（不是尾部窗口）的样本数与峰值 / RMS。
    let sessionSampleCount: Int
    let sessionPeak: Int
    let sessionRMS: Int
    /// 与 `BluetoothVoiceTailDiagnostics.sessionLevelThresholdsDBFS` 一一对应的占比（%）。
    let sessionLevelPercents: [Double]
}

struct BluetoothVoiceTailDiagnostics {
    static let sampleRate = 16_000
    static let maximumSampleCount = 4_800
    /// 整段电平分布的门槛（dBFS）。不引入任何语音检测规则：只回答
    /// 「这段音频里有多大比例的样本落在这个电平以上」。
    static let sessionLevelThresholdsDBFS = [-20, -30, -40, -50, -60]

    private static let sessionLevelThresholdMagnitudes: [Int] = sessionLevelThresholdsDBFS.map {
        max(1, Int((32_767.0 * pow(10, Double($0) / 20)).rounded()))
    }

    private var recentSamples: [Int16] = []
    private var lastAudioUptime: TimeInterval?
    private var sessionSampleCount = 0
    private var sessionPeak = 0
    private var sessionSquareSum = 0.0
    private var sessionAboveCounts = [Int](repeating: 0, count: sessionLevelThresholdsDBFS.count)

    mutating func reset() {
        recentSamples.removeAll(keepingCapacity: true)
        lastAudioUptime = nil
        sessionSampleCount = 0
        sessionPeak = 0
        sessionSquareSum = 0
        sessionAboveCounts = [Int](repeating: 0, count: Self.sessionLevelThresholdsDBFS.count)
    }

    mutating func append(_ samples: [Int16], at uptime: TimeInterval) {
        guard !samples.isEmpty else { return }
        lastAudioUptime = uptime
        accumulateSessionMetrics(samples)
        if samples.count >= Self.maximumSampleCount {
            recentSamples = Array(samples.suffix(Self.maximumSampleCount))
            return
        }
        let overflow = max(0, recentSamples.count + samples.count - Self.maximumSampleCount)
        if overflow > 0 {
            recentSamples.removeFirst(overflow)
        }
        recentSamples.append(contentsOf: samples)
    }

    private mutating func accumulateSessionMetrics(_ samples: [Int16]) {
        sessionSampleCount += samples.count
        for sample in samples {
            let magnitude = abs(Int(sample))
            if magnitude > sessionPeak { sessionPeak = magnitude }
            let value = Double(sample)
            sessionSquareSum += value * value
            for (index, threshold) in Self.sessionLevelThresholdMagnitudes.enumerated()
            where magnitude >= threshold {
                sessionAboveCounts[index] += 1
            }
        }
    }

    func snapshot(at stopUptime: TimeInterval) -> BluetoothVoiceTailSnapshot {
        var metrics = WatchBluetoothAudioSignalMetrics()
        metrics.append(recentSamples)
        let finalWindowSamples = Array(recentSamples.suffix(Self.sampleRate / 10))
        var finalWindowMetrics = WatchBluetoothAudioSignalMetrics()
        finalWindowMetrics.append(finalWindowSamples)
        let sessionRMS = sessionSampleCount > 0
            ? Int((sessionSquareSum / Double(sessionSampleCount)).squareRoot().rounded())
            : 0
        let sessionPercents = sessionAboveCounts.map { count -> Double in
            guard sessionSampleCount > 0 else { return 0 }
            return Double(count) / Double(sessionSampleCount) * 100
        }
        return BluetoothVoiceTailSnapshot(
            sampleCount: metrics.sampleCount,
            durationMilliseconds: metrics.sampleCount * 1_000 / Self.sampleRate,
            nonZeroSampleCount: metrics.nonZeroSampleCount,
            peak: metrics.peak,
            rms: metrics.rms,
            finalWindowSampleCount: finalWindowMetrics.sampleCount,
            finalWindowDurationMilliseconds:
                finalWindowMetrics.sampleCount * 1_000 / Self.sampleRate,
            finalWindowNonZeroSampleCount: finalWindowMetrics.nonZeroSampleCount,
            finalWindowPeak: finalWindowMetrics.peak,
            finalWindowRMS: finalWindowMetrics.rms,
            lastAudioAgeMilliseconds: lastAudioUptime.map {
                max(0, Int(((stopUptime - $0) * 1_000).rounded()))
            },
            sessionSampleCount: sessionSampleCount,
            sessionPeak: sessionPeak,
            sessionRMS: sessionRMS,
            sessionLevelPercents: sessionPercents
        )
    }

    /// 把 16 bit 幅度换算成 dBFS 文本，供日志直接判读。
    static func decibelsText(_ magnitude: Int) -> String {
        guard magnitude > 0 else { return "none" }
        return String(format: "%.1f", 20 * log10(Double(magnitude) / Double(Int16.max)))
    }
}

private enum RecordingPlaybackOperationError: Error {
    case playerRejected
}

private enum RecordingPlaybackStage: String {
    case resolveAsset = "resolve_asset"
    case initializePlayer = "initialize_player"
    case preparePlayer = "prepare_player"
    case startPlayback = "start_playback"
}

private struct LocalTestRemoteSessionResponse: Decodable {
    let relayMode: String
    let sessionID: String
    let creatorToken: String
    let joinURL: String
    let webSocketURL: String
    let pairingCode: String
    let expiresAt: String

    private enum CodingKeys: String, CodingKey {
        case relayMode
        case sessionID = "sessionId"
        case creatorToken
        case joinURL
        case webSocketURL
        case pairingCode
        case expiresAt
    }
}

enum VoiceKeyCompatibilityWarning: Equatable {
    case karabiner
    case otherInputTool

    var messageKey: String {
        switch self {
        case .karabiner:
            return "connection.voice_key_compatibility.karabiner_detail"
        case .otherInputTool:
            return "connection.voice_key_compatibility.other_detail"
        }
    }
}

private struct PendingMacroFeedback {
    let actionID: String
    let actionName: String
    let stepCount: Int?
    let configured: ConfiguredButtonAction
    let strings: ActionFeedbackStrings
}

final class BridgeAppModel: NSObject, ObservableObject, XiaomiBluetoothBridgeDelegate, AVAudioPlayerDelegate {
    private static let longRecordingOpenTimeout: TimeInterval = 5
    private static let longRecordingCloseTimeout: TimeInterval = 2

    let settings: AppSettings
    let privateFeature: PrivateFeatureIntegration
    let macroFeature: MacroFeatureIntegration
    let membershipFeature: MembershipFeatureIntegration
    let loginItemService: LoginItemService
    @MainActor private lazy var twoKeyClickGuide = TwoKeyClickGuideController(settings: settings)

    @Published private(set) var connectionStatus = LocalizedMessage("bluetooth.status.initializing")
    @Published private(set) var hidStatus = LocalizedMessage("button_mapping.status.disabled")
    @Published private(set) var audioStatus = LocalizedMessage("audio.output.none_selected")
    @Published private(set) var isRemoteVoiceRecoveryInFlight = false
    @Published private(set) var isStreaming = false
    @Published private(set) var voiceSessionWarningLevel: VoiceSessionWarningLevel = .none
    @Published private(set) var isConnected = false
    @Published private(set) var isVoiceTriggerEnabled = false
    /// 高频按键活动独立发布，见 `RemoteInputActivity`。
    let inputActivity = RemoteInputActivity()
    private(set) var activeRemoteButtons: Set<RemoteButton> {
        get { inputActivity.activeRemoteButtons }
        set {
            guard inputActivity.activeRemoteButtons != newValue else { return }
            inputActivity.activeRemoteButtons = newValue
        }
    }
    @Published private(set) var buttonGestureLearningStatus = RemoteButtonGestureLearningStatus()
    @Published private(set) var buttonGestureLearningResult: RemoteButtonGestureLearningResult?
    private(set) var activeAppleRemoteControlIDs: Set<String> {
        get { inputActivity.activeAppleRemoteControlIDs }
        set {
            guard inputActivity.activeAppleRemoteControlIDs != newValue else { return }
            inputActivity.activeAppleRemoteControlIDs = newValue
        }
    }
    /// Chromecast 画布的活动按键（控制 ID）。与苹果遥控器链路完全隔离，互不清除。
    private(set) var activeChromecastControlIDs: Set<String> {
        get { inputActivity.activeChromecastControlIDs }
        set {
            guard inputActivity.activeChromecastControlIDs != newValue else { return }
            inputActivity.activeChromecastControlIDs = newValue
        }
    }
    private(set) var lastRemoteButtonPress: RemoteButton? {
        get { inputActivity.lastRemoteButtonPress }
        set { inputActivity.lastRemoteButtonPress = newValue }
    }
    /// 与 `lastRemoteButtonPress` 同时更新，供 Onboarding 判断按键来自哪只小米遥控器。
    private(set) var lastRemoteButtonPressProfileID: UUID? {
        get { inputActivity.lastRemoteButtonPressProfileID }
        set { inputActivity.lastRemoteButtonPressProfileID = newValue }
    }
    @Published private(set) var connectedRemoteProfileIDs = Set<UUID>()
    @Published private(set) var remoteBatteryLevels: [UUID: Int] = [:]
    @Published private(set) var remotePowerStates: [UUID: RemotePowerState] = [:]
    private var pendingRemoteBatteryLevels: [UUID: Int] = [:]
    private var pendingRemotePowerStates: [UUID: RemotePowerState] = [:]
    private var pendingRemoteModels: [UUID: XiaomiRemoteModel] = [:]
    @Published private(set) var remoteButtonReadiness: [UUID: RemoteFunctionReadiness] = [:]
    private var chromecastHIDIsPresent: Bool?
    private var lastLoggedCardStatuses: [UUID: RemoteDeviceCardStatus] = [:]
    private var lastLoggedCardReadiness: [UUID: RemoteCardReadinessSnapshot] = [:]
    private var cardStatusOperation: UInt64 = 0
    private var screenshotCardStatuses: [UUID: RemoteDeviceCardStatus] = [:]
    private var screenshotCardStatusDisplayOverrides: [UUID: RemoteDeviceCardStatusDisplay] = [:]
    private var screenshotSiriActivationNeeded: Bool?
    private var screenshotSiriComponentInstalled: Bool?
    private var screenshotForcesPhoneRemoteConnectionWaiting = false
    private var lastLoggedSiriRemoteComponentState: String?
    @Published private(set) var remoteSystemDeviceNames: [UUID: String] = [:]
    @Published private(set) var audioDevices: [AudioDeviceInfo] = []
    @Published private(set) var macMicrophoneDevices: [AudioDeviceInfo] = []
    @Published private(set) var macMicrophoneState: MacMicrophoneSessionState = .idle
    @Published private(set) var macMicrophoneShortcutAvailable = true
    @Published private(set) var macMicrophoneEnabled = false
    private let macMicrophoneVoiceKeyMonitor = MacMicrophoneVoiceKeyMonitor()
    private var macMicrophoneMonitoredMode: VoiceKeyMode?
    private var macMicrophoneMonitoredGesture: VoiceGestureMode?
    private let macMicrophoneCapture = MacMicrophoneCapture()
    private let macMicrophoneHotKey = MacMicrophoneShortcut()
    private var macMicrophoneShortcutSubscription: AnyCancellable?
    private var macMicrophoneDrainCompletion: ((Bool) -> Void)?
    private lazy var macMicrophoneSession: MacMicrophoneSessionController = {
        let session = MacMicrophoneSessionController(
            isBusy: { [weak self] in
                guard let self else { return true }
                return self.isStreaming || self.isPlayingTestTone || self.systemAudioSuspensionState.isSuspended ||
                    self.pendingBluetoothVoiceStartIdentifier != nil || !self.pendingAppleRemoteVoiceStarts.isEmpty ||
                    self.pendingChromecastVoiceStart || self.pendingMobileVoiceStartSource != nil ||
                    self.stoppingMobileVoiceSource != nil || self.longRecordingRequested ||
                    self.voiceKeyLatch.isHeld || self.voiceFnTapSession.requiresCleanupBeforeMapping
            },
            prepare: { [weak self] completion in self?.prepareMacMicrophone(completion: completion) },
            startCapture: { [weak self] completion in self?.startMacMicrophoneCapture(completion: completion) },
            stopCapture: { [weak self] completion in
                guard let self else { completion(); return }
                self.macMicrophoneCapture.stop(completion: completion)
            },
            drain: { [weak self] completion in
                guard let self, self.activeMobileVoiceSource == .macMicrophone else { completion(true); return }
                self.macMicrophoneDrainCompletion = completion
                self.stopPhoneVoice(source: .macMicrophone)
            },
            finish: { [weak self] in self?.releaseVirtualAudioOutputIfUnused(reason: "mac_microphone_stopped") }
        )
        session.onStateChange = { [weak self, weak session] state in
            guard let self, let session else { return }
            self.macMicrophoneState = state
            self.macMicrophoneEnabled = session.isEnabled
            if !session.isEnabled { self.macMicrophoneVoiceKeyMonitor.stop() }
        }
        return session
    }()
    @Published private(set) var testToneStatus = LocalizedMessage("audio.output.none_selected")
    @Published private(set) var isPlayingTestTone = false
    @Published private(set) var isAudioOutputReady = false
    @Published private(set) var hasReceivedCurrentVoiceSamples = false
    @Published private(set) var activeVoiceSource: UsageEventSource?
    @Published private(set) var lastMobileRemoteButtonObservation: MobileRemoteButtonObservation?
    @Published private(set) var isPhoneRemoteConnectionEnabled = false
    @Published private(set) var isPhoneRemoteConnected = false
    @Published private(set) var isWatchRemoteConnected = false
    @Published private(set) var phoneRemoteInvitation: PhoneRemoteInvitation?
    @Published private(set) var phoneRemoteState: PhoneRemoteSessionState = .idle
    @Published private(set) var webRemoteState: WebRemoteSessionState = .disabled
    @Published private(set) var voiceShortcutStatus = LocalizedMessage("voice_button.status.preparing")
    @Published private(set) var automaticInputSourceSwitchFailed = false
    @Published private(set) var voiceKeyCompatibilityWarning: VoiceKeyCompatibilityWarning?
    @Published private(set) var diagnosticUploadStatus = LocalizedMessage("diagnostics.upload.ready")
    @Published private(set) var isSendingDiagnosticLogs = false
    @Published private(set) var transcriptRecords: [TranscriptRecord] = []
    @Published private(set) var recordingAssets: [RecordingAssetManifest] = []
    @Published private(set) var recordingPlaybackError: RecordingPlaybackFailure?
    @Published private(set) var recordingPlaybackAssetID: UUID?
    @Published private(set) var isRecordingPlaybackPlaying = false

    private let transcriptArchiveStore: TranscriptArchiveStore
    private let recordingAssetStore: RecordingAssetStore
    private let transcriptArchiveOperationQueue = DispatchQueue(
        label: "RemoteMic.transcriptArchive.operations",
        qos: .utility
    )
    private let recordingPlaybackDiagnosticQueue = DispatchQueue(
        label: "RemoteMic.recordingPlayback.diagnostics",
        qos: .utility
    )
    private let audioOutput = VirtualAudioOutput()
    private let diagnosticLogUploader: DiagnosticLogUploader
    private let externalActionSender: (
        ButtonAction,
        CustomKeyboardShortcut?,
        Int?,
        CustomApplicationProfile?,
        Bool,
        @escaping (Bool) -> Void
    ) -> Bool
    private let appearanceToggle: SystemAppearanceController.Toggle
    private let appearanceAuthorizationRequest: SystemAppearanceController.AuthorizationRequest
    private var pendingMacroFeedback: PendingMacroFeedback?
    private var macroFeedbackByOperation: [String: PendingMacroFeedback] = [:]
    private let customApplicationURLResolver: (String) -> URL?
    @MainActor private(set) lazy var functionPanel = FunctionPanelController()
    private var recordingPlayback: AVAudioPlayer?

    func isOnboardingControlSourceConnected(_ source: OnboardingControlSource) -> Bool {
        isOnboardingControlSourceConnected(source, xiaomiModel: nil)
    }

    func isOnboardingControlSourceConnected(
        _ source: OnboardingControlSource,
        xiaomiModel: OnboardingXiaomiRemoteModel?
    ) -> Bool {
        switch source {
        case .xiaomiRemote:
            if let xiaomiModel {
                guard let profileID = profileID(forXiaomiModel: xiaomiModel) else { return false }
                return connectedRemoteProfileIDs.contains(profileID)
            }
            return connectedRemoteProfileIDs.contains { profileID in
                guard let model = settings.remoteDeviceProfiles.first(where: {
                    $0.id == profileID
                })?.model else { return false }
                return !model.usesPrivateAdapter
            }
        case .siriRemote:
            return !connectedAppleRemoteProfileIDs.isEmpty
        case .chromecastRemote:
            return !connectedChromecastProfileIDs.isEmpty
        case .appleCompanion:
            return isPhoneRemoteConnected || isWatchRemoteConnected
        case .webRemote:
            if case .connected = webRemoteState { return true }
            return false
        case .unselected:
            return false
        }
    }

    var connectedOnboardingXiaomiModels: Set<OnboardingXiaomiRemoteModel> {
        Set(settings.remoteDeviceProfiles.compactMap { profile in
            guard connectedRemoteProfileIDs.contains(profile.id) else { return nil }
            switch profile.model {
            case .rc001: return .rc001
            case .rc003: return .rc003
            default: return nil
            }
        })
    }

    /// 选择型号时要操作的档案：已连接优先，其次当前选中，最后第一个匹配档案。
    func profileID(forXiaomiModel model: OnboardingXiaomiRemoteModel) -> UUID? {
        let matches = settings.remoteDeviceProfiles.filter { $0.model == model.model }
        if let connected = matches.first(where: { connectedRemoteProfileIDs.contains($0.id) }) {
            return connected.id
        }
        if let selected = matches.first(where: { $0.id == settings.selectedRemoteProfileID }) {
            return selected.id
        }
        return matches.first?.id
    }

    /// 当前蓝牙语音会话对应的档案；没有活跃会话时为 nil。
    var activePhysicalVoiceProfileID: UUID? {
        guard bluetoothVoiceActive,
              let identifier = activeBluetoothVoiceDeviceIdentifier
        else { return nil }
        return settings.profileID(forBluetoothIdentifier: identifier)
    }

    var activePhysicalVoiceControlSource: OnboardingControlSource? {
        if bluetoothVoiceActive { return .xiaomiRemote }
        if !appleRemoteVoiceDevices.isEmpty || appleRemoteVoiceStopping { return .siriRemote }
        if chromecastVoiceActive || chromecastVoiceStopping { return .chromecastRemote }
        return nil
    }

    /// Onboarding 已选定小米型号时，HID/语音路由必须锁定在该型号。
    /// 完成后或未选择型号时不改变现有运行时行为。
    private var isOnboardingXiaomiSelectionLocked: Bool {
        settings.onboardingCompletedVersion == 0 &&
            settings.onboardingControlSource == .xiaomiRemote &&
            settings.onboardingXiaomiRemoteModel != nil
    }

    private func onboardingXiaomiDisposition(
        for profileID: UUID,
        selectedModel: OnboardingXiaomiRemoteModel
    ) -> OnboardingXiaomiEventDisposition {
        let profileModel = settings.remoteDeviceProfiles.first { $0.id == profileID }?.model
        return OnboardingXiaomiEventPolicy.disposition(
            profileModel: profileModel,
            selectedModel: selectedModel,
            controlSource: settings.onboardingControlSource
        )
    }

    private func shouldAdoptOnboardingXiaomiProfile(
        _ candidateProfileID: UUID,
        selectedModel: OnboardingXiaomiRemoteModel
    ) -> Bool {
        let profileModel = settings.remoteDeviceProfiles.first {
            $0.id == candidateProfileID
        }?.model
        return OnboardingXiaomiEventPolicy.shouldAdoptSelection(
            profileModel: profileModel,
            selectedModel: selectedModel,
            selectedModelProfileExists: profileID(forXiaomiModel: selectedModel) != nil,
            controlSource: settings.onboardingControlSource
        )
    }
    private let phoneRemoteServer = PhoneRemoteServer(logger: { message in
        AppLogger.shared.write(message)
    })
#if SAYALL_PHONE_POINTER_EVENTS
    private let phonePointerInjector = PhonePointerInjector()
#endif
    private let watchBluetoothServer = WatchBluetoothRemoteServer(logger: { message in
        AppLogger.shared.write(message)
    })
    private lazy var nearbyRemoteLifecycle = NearbyRemoteLifecycle(
        start: { [weak self] in
            self?.phoneRemoteServer.start()
            self?.watchBluetoothServer.start()
        },
        stop: { [weak self] in
            guard let self else { return }
            self.phoneRemoteInvitation = nil
            self.isPhoneRemoteConnected = false
            self.isWatchRemoteConnected = false
            self.phoneRemoteState = .idle
            self.cancelPhoneApproval()
            self.resetMobileButtonGestures(source: .nearbyPhone)
            self.resetMobileButtonGestures(source: .nearbyPhone, phraseSource: "watch")
            if let source = self.activeMobileVoiceSource,
               source == .nearbyPhone || source == .nearbyWatch {
                self.stopPhoneVoice(source: source)
            }
#if SAYALL_PHONE_POINTER_EVENTS
            self.releasePhonePointer(reason: "nearby_remote_stop")
#endif
            self.phoneRemoteServer.stop()
            self.watchBluetoothServer.stop()
        },
        log: { AppLogger.shared.write($0) }
    )
    private let webRemoteClient = WebRemoteRelayClient()
    private let voiceFunctionMapper = RemoteVoiceFunctionMapper()
    private let remoteNativeKeyMapper = RemoteNativeKeyMapper()
    private let siriNativeKeyMapper = RemoteNativeKeyMapper(
        family: "siri_remote", mappings: [], recoveryKey: "sayall.native-key-mapping-recovery.siri.v1",
        serviceProvider: { RemoteVoiceFunctionMapper.systemServices(vendor: 0x004c, products: SiriRemoteFeatureIntegration.nativeInputProductIDs) }
    )
    private let chromecastNativeKeyMapper = RemoteNativeKeyMapper(
        family: "chromecast", mappings: [], recoveryKey: "sayall.native-key-mapping-recovery.chromecast.v1",
        serviceProvider: { RemoteVoiceFunctionMapper.systemServices(vendor: 0x18d1, products: ChromecastFeatureIntegration.nativeInputProductIDs) }
    )
    private lazy var preferredInputSourceMonitor = PreferredInputSourceMonitor(
        automaticTarget: { [weak self] in
            guard let self,
                  self.settings.voiceInputTool == .other,
                  self.settings.automaticInputSourceSwitchEnabled
            else { return nil }
            // Enabled without a target is unavailable: an empty target fails
            // preparation and blocks software triggers instead of silently
            // sending the voice key without switching.
            return AutomaticInputSourceTarget(
                inputSourceID: self.settings.automaticInputSourceTargetID ?? "",
                restoresPrevious: self.settings.restorePreviousInputSourceEnabled
            )
        }
    )
    private lazy var voiceInputDestinationCoordinator = VoiceInputDestinationCoordinator(
        onStateChange: { [weak self] state in
            self?.handleVoiceInputDestinationState(state)
        }
    )
    /// 遥控器鼠标移动时显示在光标周围的定位圈。
    private lazy var mouseCursorIndicator = MouseCursorIndicatorController(
        isEnabled: { [weak self] in self?.settings.mouseCursorIndicatorEnabled ?? false },
        logger: { AppLogger.shared.write($0) }
    )
    /// 所有输入来源共用的鼠标移动引擎：HID、Apple Remote、手机、网页、Chromecast 都从这里开始/结束。
    private lazy var mousePointerMotion = MousePointerMotionController(
        engine: MousePointerMotionEngine(dependencies: .init(
            cursorMoved: { [weak self] in
                // 引擎在自己的串行队列上回调；定位圈是 AppKit 视图，必须在主线程创建和更新。
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.isMouseModeActive else { return }
                    self.mouseCursorIndicator.show()
                }
            }
        ))
    )
    /// Mouse Mode 持有的移动 token。token 用字符串跨私有包边界，避免把宿主
    /// 内部类型暴露到成员适配器。
    private var mouseModeTokens: [String: MouseMotionToken] = [:]
    /// Mouse Mode 自己绘制常驻定位环；期间关闭普通鼠标移动定位圈，避免双环重叠。
    private var isMouseModeActive = false
    /// 只有成功移动后的短暂窗口内，OK 才改为单击；编辑器打开时不抢占 OK。
    private lazy var mouseClickOnOK = MouseClickOnOKController(
        isEnabled: { [weak self] in
            guard let self else { return false }
            return self.settings.mouseClickOnOKEnabled && !self.macroFeature.isEditorActive
        },
        lastSuccessfulMoveAt: { [weak self] in self?.mousePointerMotion.lastSuccessfulMoveAt },
        postClick: { KeyboardInjector.postLeftClick() },
        logger: { AppLogger.shared.write($0) }
    )
    private lazy var voiceFnTapSession = VoiceFnTapSessionController(
        destinationReadiness: { [weak self] completion in
            self?.voiceInputDestinationCoordinator.waitUntilReady(completion: completion) ?? .immediate
        },
        setFunctionKeyPressed: { KeyboardInjector.setFunctionKeyPressed($0) },
        performCustomTrigger: { [weak self] in
            guard let self else { return nil }
            let plan = self.settings.voiceInputTool.triggerPlan(
                mode: self.settings.voiceInputMode,
                customShortcut: self.settings.voiceTriggerShortcut
            )
            guard let shortcut = plan.startShortcut else { return nil }
            AppLogger.shared.write(
                "VOICE FN TAP trigger=custom phase=requested " +
                    "has_function=\(shortcut.modifierFlags.contains(.function)) " +
                    "modifier_count=\(shortcut.activeModifierCount) " +
                    "modifier_chord=\(shortcut.isModifierChord)"
            )
            let submitted = KeyboardInjector.sendVoiceTrigger(shortcut)
            AppLogger.shared.write(
                "VOICE FN TAP trigger=custom phase=completed " +
                    "result=\(submitted ? "submitted" : "failed") target_response=unknown"
            )
            return submitted
        },
        performCustomTriggerHold: { [weak self] pressed in
            guard let self,
                  self.settings.voiceInputTool == .other,
                  let shortcut = self.settings.voiceTriggerShortcut
            else { return false }
            return KeyboardInjector.setVoiceTriggerPressed(shortcut, isPressed: pressed)
        },
        customTriggerUsesHold: { [weak self] in
            guard let self else { return false }
            return self.settings.voiceInputTool == .other &&
                self.settings.voiceTriggerShortcut != nil
        },
        customTriggerStopsWithFunctionKey: { [weak self] in
            guard let self else { return true }
            return self.settings.voiceInputTool.triggerPlan(
                mode: self.settings.voiceInputMode,
                customShortcut: self.settings.voiceTriggerShortcut
            ).stopsWithFunctionKey
        },
        enqueueAudio: { [weak self] samples in
            self?.enqueueVoiceFnTapAudio(samples)
        },
        drainAudio: { [weak self] operationID, completion in
            guard let self else {
                completion()
                return
            }
            self.audioOutput.endSessionAfterDraining(
                source: "voice_fn_tap",
                operationID: operationID
            ) { outcome in
                AppLogger.shared.write(
                    "VOICE FN TAP playback_stop operation_id=\(operationID) " +
                        "phase=completed result=\(outcome.rawValue)"
                )
                self.preferredInputSourceMonitor.finishAfterAudioDrain(
                    reason: "voice_fn_tap_stop"
                )
                completion()
            }
        },
        onFailure: { [weak self] failure in
            self?.handleVoiceFnTapFailure(failure)
        },
        onSessionIdle: { [weak self] in
            self?.notifyVoiceFnTapCleanupStateChanged()
            DispatchQueue.main.async { [weak self] in
                self?.resumeXiaomiFnRouteIfNeeded()
            }
        },
        logger: { AppLogger.shared.write($0) }
    )

    private func notifyVoiceFnTapCleanupStateChanged() {
        if Thread.isMainThread {
            objectWillChange.send()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.objectWillChange.send()
            }
        }
    }
    private lazy var mobileVoiceInputSession = MobileVoiceInputSession(
        prepareTapInputSource: { [weak self] in
            guard let self else { return false }
            guard self.settings.voiceInputTool == .other,
                  self.settings.automaticInputSourceSwitchEnabled else { return true }
            self.beginVoiceInputSessionGeneration()
            self.settings.resolveUpgradeInputSourceIfNeeded()
            let prepared = self.preferredInputSourceMonitor.beginVoiceSession()
            self.automaticInputSourceSwitchFailed = !prepared
            if prepared, self.preferredInputSourceMonitor.lastExplicitSessionSwitchedInputSource {
                self.waitForSoftwareFnSourceReady()
            }
            return prepared
        },
        destinationReadiness: { [weak self] completion in
            self?.voiceInputDestinationCoordinator.waitUntilReady(completion: completion) ?? .immediate
        },
        onDestinationWaitCancelled: { [weak self] in
            self?.handleMobileVoiceDestinationWaitCancelled()
        },
        setFunctionKeyPressed: { [weak self] pressed in
            let success = KeyboardInjector.setFunctionKeyPressed(pressed)
            self?.logMobileFunctionKeyTap(pressed: pressed, success: success)
            return success
        },
        setHeldVoiceKeyPressed: { [weak self] pressed in
            guard let self else { return false }
            if pressed {
                return self.updateVoiceKeyState(
                    streaming: true,
                    forceSoftware: true,
                    owner: .mobile
                )
            }
            return self.releaseVoiceKeyIfNeeded(owner: .mobile, forceSoftware: true)
        },
        enqueueAudio: { [weak self] samples in
            self?.enqueueMobileVoiceAudio(samples) ?? false
        },
        drainAudio: { [weak self] operationID, completion in
            guard let self else {
                completion(.normal)
                return
            }
            let sourceLogName = self.activeMobileVoiceSource?.logName ?? "none"
            let sessionOperationID = self.activeMobileVoiceOperationID ?? "none"
            // Mobile pre-roll may be several seconds long. Let queued audio drain naturally;
            // `MobileVoiceInputSession`'s own drain ceiling is the safety net for a missing answer.
            self.audioOutput.endSessionAfterDraining(
                source: sourceLogName,
                operationID: operationID,
                maximumDelay: nil
            ) { outcome in
                AppLogger.shared.write(
                    "MOBILE VOICE playback_stop phase=completed source=\(sourceLogName) " +
                        "operation_id=\(sessionOperationID) completion=\(outcome.rawValue)"
                )
                completion(outcome)
            }
        },
        onTapFailure: { [weak self] failure in
            self?.handleMobileVoiceFnTapFailure(failure)
        },
        logger: { [weak self] message in
            let operationID = self?.activeMobileVoiceOperationID ?? "none"
            AppLogger.shared.write("\(message) mobile_operation_id=\(operationID)")
        }
    )
    private lazy var transcriptCaptureCoordinator = TranscriptCaptureCoordinator(
        isEnabled: { [weak self] in
            guard let self else { return false }
            return self.settings.localTranscriptHistoryEnabled &&
                !self.settings.localTranscriptAllowedBundleIdentifiers.isEmpty
        },
        onCapture: { [weak self] capture in
            self?.archiveCapturedTranscript(capture)
        }
    )
    private lazy var voiceTargetActivityMonitor = VoiceTargetActivityMonitor(
        onInterruption: { [weak self] interruption in
            self?.handleVoiceTargetInterruption(interruption)
        },
        log: { AppLogger.shared.write($0) }
    )
    private lazy var recordingAssetCoordinator = RecordingAssetCoordinator(
        store: recordingAssetStore,
        isEnabled: { [weak self] in
            guard let self else { return false }
            return self.settings.localTranscriptHistoryEnabled &&
                self.settings.localOriginalAudioRecordingEnabled &&
                !self.settings.localTranscriptAllowedBundleIdentifiers.isEmpty
        },
        onCommit: { [weak self] _ in
            self?.refreshRecordingAssets()
        }
    )
    private var transcriptHistoryToggleCancellable: AnyCancellable?
    private var recordingToggleCancellable: AnyCancellable?
    private var transcriptAccessPolicyCancellable: AnyCancellable?
    private var membershipAccessCancellable: AnyCancellable?
    private var membershipCompanionAccessCancellable: AnyCancellable?
    private var membershipAccountCancellable: AnyCancellable?
    private var membershipEnvironmentCancellable: AnyCancellable?
    /// 只在被会员门禁挡住时安装的一次性监听，权益放开即自动重试并断开。
    private var phoneMembershipRetryCancellable: AnyCancellable?
    private var webMembershipRetryCancellable: AnyCancellable?
    private var testToneGeneration = 0
    private var voiceKeyLatch = VoiceFunctionKeyLatch()
    private var voiceKeyReleaseGeneration: UInt64 = 0
    private var voiceInputSessionGeneration: UInt64 = 0
    private var softwareVoiceKeyRelease: SoftwareVoiceKeyRelease?
    private var softwareVoiceKeyCommitWindowGeneration: UInt64?
    private var softwareVoiceKeyCommitWindowWorkItem: DispatchWorkItem?
    private var heldVoiceKeyMode: VoiceKeyMode?
    private var pendingVoiceKeyMode: VoiceKeyMode?
    private var heldSoftwareVoiceKeyDiagnostic: ATVVAudioDiagnostics?
    private var softwareFnTriggerRecovery: SoftwareFnTriggerRecovery?
    private var deferredBluetoothVoiceStopBridge: XiaomiBluetoothBridge?
    private var deferredBluetoothVoiceStopReason: BluetoothVoiceStopReason?
    private var isCompletingDeferredBluetoothVoiceStop = false
    private var pendingCommandVoiceAudioDiagnostic: ATVVAudioDiagnostics?
    private var pendingCommandVoiceAudio = CommandVoiceActivationAudioBuffer()
    private var voiceSessionStartedAt: Date?
    private var voiceSessionID: UUID?
    private var voiceAudioDeliveryGeneration = 0
    private var voiceAudioDeliveryDiagnostic = VoiceAudioDeliveryDiagnostic()
    private var voiceSessionUsageSource: UsageEventSource?
    private var voiceSessionApplicationName: String?
    private var voiceSessionTargetBundleIdentifier: String?
    private var xiaomiFnRoute = XiaomiFnRoute.software
    private var xiaomiSourceObservation: AnyCancellable?
    private var xiaomiRouteRefreshPending = false
    private var xiaomiRouteRetry: DispatchWorkItem?
    private var startingXiaomiVoice = false
    private var xiaomiRuntimeRepairPending = false
    private var xiaomiRepairOriginOperationID: UInt64?
    private var xiaomiDeferredHIDAllowVoiceKeyModeFallback = false
    private var xiaomiDeferredHIDRestartSiriRemote = false
    private var bluetoothVoiceActive = false
    private var voiceSessionWarningTasks: [DispatchWorkItem] = []
    private var voiceSessionWarningGeneration: UInt64 = 0
    private var voiceSessionWarningStartedAt: Date?
    private var loggedBluetoothVoiceAudioDeviceIdentifier: UUID?
    private var mobileVoiceLifecycle = MobileVoiceLifecycleState()
    private var pendingMobileVoiceStartSource: MobileVoiceSource?
    private var pendingMobileVoiceAudio = CommandVoiceActivationAudioBuffer(
        maximumSampleCount: 32_000
    )
    private var pendingMobileVoiceStopRequested = false
    private var pendingMobileVoiceRestartCompletion: ((RemoteVoiceStartResult) -> Void)?
    private var mobileVoiceNoAudioRecoveryTimer: DispatchSourceTimer?
    private var activeMobileVoiceSource: MobileVoiceSource? {
        mobileVoiceLifecycle.activeSource
    }
    private var stoppingMobileVoiceSource: MobileVoiceSource? {
        mobileVoiceLifecycle.stoppingSource
    }
    private var mobileVoiceAudioBatchCount = 0
    private var mobileVoiceAudioReceivedBatchCount = 0
    private var mobileVoiceAudioEnqueuedSampleCount = 0
    private var mobileVoiceAudioEnqueueFailureCount = 0
    private var mobileVoiceAudioSourceMismatchCount = 0
    private var mobileVoiceAudioSignalMetrics = WatchBluetoothAudioSignalMetrics()
    private var loggedMobileVoiceAudioFirstBatch = false
    private var mobileVoiceOperationCounter: UInt64 = 0
    private var activeMobileVoiceOperationID: String?
    private var activeMobileVoiceStartedAt: Date?
    private var longRecordingRequested = false
    private var longRecordingGeneration: UInt64 = 0
    private var longRecordingOpenTimer: DispatchSourceTimer?
    private var longRecordingCloseTimer: DispatchSourceTimer?
    private var phoneApprovalAlert: NSAlert?
    private var webApprovalAlert: NSAlert?
    private var webRemoteSessionGeneration: UInt64 = 0
    private var webRemoteSessionOperationCounter: UInt64 = 0
    private var webRemoteSessionIdempotencyKey: String?
    private var webRemoteAutoRecovery = WebRemoteAutoRecoveryPolicy()
    private var webRemoteAutoRecoveryWorkItem: DispatchWorkItem?
    private var webRemotePendingAutoRetryDetail: String?
    private var webRemoteStartInFlightGeneration: UInt64?
    private var webRemoteSessionActive = false
    private var webRemoteClientStartedGeneration: UInt64?
    private var remoteButtonTitles: [String: String] = [:]
    private var bluetoothBridges: [UUID: XiaomiBluetoothBridge] = [:]
    private var bluetoothBridgeStates: [ObjectIdentifier: BluetoothBridgeState] = [:]
    private var discoveryBluetoothBridge: XiaomiBluetoothBridge?
    private var hasBusyBluetoothTarget: Bool {
        bluetoothBridges.values.contains { $0.isConnectionBusy }
    }
    private var remoteRecoveryBudgets: [UUID: RemoteConnectionRecovery] = [:]
    @Published private(set) var remoteRecoveryStates: [UUID: RemoteConnectionRecoveryStatus] = [:]
    private var screenshotBluetoothConnectionBlock: LocalizedMessage?
    private var pendingBluetoothVoiceStartIdentifier: UUID?
    private var pendingBluetoothVoiceAudio = CommandVoiceActivationAudioBuffer(
        maximumSampleCount: AudioConfigurationRetryPolicy.bluetoothStartupBufferSampleCount
    )
    private var pendingBluetoothVoiceAudioDiagnostic: ATVVAudioDiagnostics?
    private var pendingBluetoothVoiceStopReason: BluetoothVoiceStopReason?
    private var bluetoothVoiceStartupQueue = BluetoothVoiceStartupQueue()
    private var bluetoothVoiceStartupQueueOwner: UUID?
    private var activeBluetoothVoiceDiagnostic: ATVVAudioDiagnostics?
    private var activeBluetoothVoiceDeviceIdentifier: UUID?
    private var bluetoothVoiceTraceCounter: UInt64 = 0
    private var activeBluetoothVoiceTraceID: UInt64?
    private var bluetoothVoiceTraceStartedAt: Date?
    private var bluetoothVoiceTraceModel: XiaomiRemoteModel = .unknown
    private var bluetoothVoiceDecodedBatchCount = 0
    private var bluetoothVoiceDecodedSampleCount = 0
    private var bluetoothVoiceEnqueueFailureCount = 0
    /// 因为活动设备标识不匹配而被静默丢掉的蓝牙音频批次；过去这条路径没有任何记录。
    private var bluetoothVoiceIdentifierDropCount = 0
    private var loggedBluetoothVoiceIdentifierDrop = false
    private var latestBluetoothAudioDiagnosticOperationID: UInt64?
    private var latestBluetoothAudioDiagnosticGeneration: Int?
    private var sharedBluetoothAudioDiagnosticGenerations: [Int] = []
    private var transcriptDiagnosticOperations: [(sessionID: UUID, operationID: UInt64)] = []
    private var bluetoothVoiceTraceRoute = "none"
    private var bluetoothVoiceTailDiagnostics = BluetoothVoiceTailDiagnostics()
    private let hidEventSuppressor = KeyboardEventSuppressor()
    private var hidMonitors: [String: HIDRemoteMonitor] = [:]
    private var discoveryHIDMonitor: HIDRemoteMonitor?
    private var hidMonitorRebuildWorkItem: DispatchWorkItem?
    private var hidMonitorRebuildPending = false
    private lazy var siriRemoteFeature = SiriRemoteFeatureIntegration(
        logger: { AppLogger.shared.write($0) }
    )
    @Published private(set) var siriRemoteAudioStatus = "disabled"
    private let siriRemoteCursorFeedback = SiriRemoteCursorFeedbackController(
        logger: { AppLogger.shared.write($0) }
    )
    private var appleRemoteProfileIDs: [SiriRemoteDeviceIdentity: UUID] = [:]
    private var connectedAppleRemoteProfileIDs = Set<UUID>()
    private var appleRemoteActiveButtons: [SiriRemoteDeviceIdentity: Set<RemoteButton>] = [:]
    private var appleRemoteActiveControlIDs: [SiriRemoteDeviceIdentity: Set<String>] = [:]
    private var appleRemoteHoverClickDevices = Set<SiriRemoteDeviceIdentity>()
    private var appleRemoteGestureRecognizers:
        [SiriRemoteDeviceIdentity: RemoteButtonGestureRecognizer] = [:]
    private var appleRemoteDoubleClickTimers:
        [AppleRemoteButtonGestureKey: DispatchSourceTimer] = [:]
    private var appleRemoteLongPressTimers:
        [AppleRemoteButtonGestureKey: DispatchSourceTimer] = [:]
    private var appleRemoteRepeatTimers:
        [AppleRemoteButtonGestureKey: DispatchSourceTimer] = [:]
    private var appleRemoteRepeatCounts: [AppleRemoteButtonGestureKey: Int] = [:]
    private var appleRemoteRepeatOperationIDs: [AppleRemoteButtonGestureKey: UInt64] = [:]
    private var appleRemoteRepeatOperationCounter: UInt64 = 0
    private let appleRemoteAppSwitcherSession = KeyboardInjector.AppSwitcherSession()
    private var appleRemoteAppSwitcherTimeout: DispatchSourceTimer?
    private var appleRemoteAppSwitcherFrontmostMonitor: DispatchSourceTimer?
    private var appleRemoteAppSwitcherOriginBundleIdentifier: String?
    private var appleRemoteAppSwitcherOperationCounter: UInt64 = 0
    private var appleRemoteAppSwitcherOperationID: UInt64?
    private var appleRemoteAppSwitcherProfileID: UUID?
    private var appleRemoteAppSwitcherStartedUptime: TimeInterval?
    private var appleRemoteAppSwitcherTabCount = 0
    private var appleRemoteAppSwitcherTouchNavigationSteps = 0
    private var appleRemoteAppSwitcherButtonLeftCount = 0
    private var appleRemoteAppSwitcherButtonRightCount = 0
    private var appleRemoteAppSwitcherTouchConfirmationCount = 0
    private var appleRemoteAppSwitcherButtonConfirmationCount = 0
    private var appleRemoteCircularNavigation = AppleRemoteCircularNavigationAccumulator()
    private var appleRemoteVoiceDevices = Set<SiriRemoteDeviceIdentity>()
    private var appleRemoteVoiceStopping = false
    private var pendingAppleRemoteVoiceStarts = Set<SiriRemoteDeviceIdentity>()
    private var pendingAppleRemoteVoiceStopRequested = false
    private let appleVoiceStartAudioGate = VoiceStartAudioGateRuntime()
    private let bluetoothVoiceStartAudioGate = VoiceStartAudioGateRuntime()
    private let voiceStartAudioGateReaderQueue = DispatchQueue(
        label: "RemoteMic.voiceStartAudioGate.reader",
        qos: .userInitiated
    )
    private var appleRemoteVoiceStopOperation: UInt64 = 0
    private var appleRemoteVoiceFnTapActive = false
    private var appleRemoteVoiceFnTapReleaseWorkItem: DispatchWorkItem?
    private static let appleRemoteVoiceFnTapDuration: TimeInterval = 0.12
    private var appleRemoteVoiceCaptureRetryAttempt = 0
    private var appleRemoteVoiceCapturePending = false
    private var appleRemoteVoiceCaptureRetryWorkItem: DispatchWorkItem?
    private var siriRemoteSilentStartInFlight = false
    private var siriRemoteAudioStartRequested = false
    private var pendingSiriRemoteUserActionSource: String?
    private var pendingSiriRemoteCompletedUpdateRecovery = false
    private var appleRemoteAudioBatchCount = 0
    private var appleRemoteAudioSampleCount = 0
    private var appleRemoteAudioEnqueueFailureCount = 0
    private var appleRemoteAudioStopPendingBuffers = 0
    private var appleRemoteAudioStopPendingSamples = 0
    private var appleRemoteAudioStopInterruptedBuffers = 0
    private var appleRemoteAudioStopInterruptedSamples = 0
    private var loggedAppleRemoteAudioDevice = false
    private var appleRemoteVoiceOperationCounter: UInt64 = 0
    private var activeAppleRemoteVoiceOperationID: String?
    private var activeAppleRemoteVoiceStartedAt: Date?

    // MARK: - Chromecast（可选私有包）

    /// 私有包缺失时该实例内部全部退化为 no-op，宿主行为与未接入前完全一致。
    private lazy var chromecastFeature = ChromecastFeatureIntegration()
    /// 当前是否有活跃的 Chromecast 收音会话。
    private var chromecastVoiceActive = false
    private var chromecastVoiceStopping = false
    private var chromecastUncertainRecheckInFlight = false
    private var pendingChromecastVoiceStart = false
    private var pendingChromecastVoiceAudio = CommandVoiceActivationAudioBuffer(
        maximumSampleCount: 32_000
    )
    private var pendingChromecastVoiceStopReason: ChromecastVoiceEndReason?
    private var chromecastVoiceStopOperation: UInt64 = 0
    private var chromecastVoiceOperationCounter: UInt64 = 0
    private var activeChromecastVoiceOperationID: String?
    private var activeChromecastVoiceStartedAt: Date?
    private var chromecastAudioBatchCount = 0
    private var chromecastAudioSampleCount = 0
    private var chromecastAudioEnqueueFailureCount = 0
    private var loggedChromecastInactiveAudioDrop = false
    /// Chromecast 会话「长时间没有声音」的检测与一次性提示。
    ///
    /// toggle 模式下没有物理按住这个事实可依赖：用户说完忘了按第二次时，
    /// 界面和输入法都会一直停在录音态。这里只负责让用户看见，不结束会话。
    private var chromecastSilenceTracker = VoiceSilenceNoticeTracker()
    private var chromecastSilenceTimer: Timer?
    private var chromecastSilenceNotice: VoiceSilenceNoticeController?
    private var loggedChromecastAudioDevice = false
    /// 通用语音会话状态协调：以 SayAll 虚拟麦克风 UID 观察外部录音进程。
    private var voiceInputActivityMonitoring = false
    private lazy var voiceInputActivityMonitor: VoiceInputDeviceActivityMonitor = {
        VoiceInputDeviceActivityMonitor(
            provider: CoreAudioVoiceInputProcessProvider(
                logger: { AppLogger.shared.write($0) }
            ),
            onActivityChange: { [weak self] snapshot in
                self?.handleVoiceInputActivityChange(snapshot)
            },
            logger: { AppLogger.shared.write($0) }
        )
    }()
    private lazy var voiceSessionReconciler: VoiceSessionReconciler = {
        let reconciler = VoiceSessionReconciler(
            activityProvider: { [weak self] in
                self?.voiceInputActivityMonitor.latestObservedSnapshot ?? .idle
            },
            logger: { AppLogger.shared.write($0) }
        )
        reconciler.onEffect = { [weak self] effect in
            self?.handleVoiceSessionEffect(effect)
        }
        return reconciler
    }()
    /// 设置页展示用。私有包缺失时恒为 `.unavailable`，界面据此隐藏整块内容。
    @Published private(set) var chromecastStatus: ChromecastLinkStatus =
        ChromecastFeatureIntegration.isPackageIncluded ? .disabled : .unavailable
    /// 遥控器**自报**的能力位；链路不可用时为空集合。
    ///
    /// 界面与语音键驱动都读它（经 `RemoteVoiceCapabilities.resolve`），宿主不再维护第二份型号能力表。
    @Published private(set) var chromecastDeclaredCapabilities: ChromecastDeclaredCapabilities = []
    /// 苹果遥控器**自报**的能力位；链路不可用时为空集合（同上）。
    @Published private(set) var siriDeclaredCapabilities: SiriRemoteDeclaredCapabilities = []

    /// 当前选中遥控器档案的语音能力：**该遥控器所在链路的自报**优先，自报缺失才回退型号默认表。
    ///
    /// 两条链路各自上报（Chromecast 走 ATVV、苹果遥控器走 HID），必须按型号取对应的那一份，
    /// 不能混用——串用会让不具备该能力的遥控器凭空多出功能入口。
    var selectedRemoteVoiceCapabilities: RemoteVoiceCapabilities {
        let model = settings.selectedRemoteProfile?.model
        var declared: ChromecastDeclaredCapabilities = []
        if let model {
            if model.isChromecastRemote {
                declared = chromecastDeclaredCapabilities
            } else if model.isAppleSiriRemote {
                declared = siriDeclaredCapabilities.asDeclaredVoiceCapabilities
            }
        }
        return .resolve(model: model, declared: declared)
    }

    /// Chromecast 的语音键模式只属于 Chromecast 遥控器：
    /// 仅当当前选中的遥控器档案是 Chromecast 时，才在「语音输入」页显示该入口。
    var isChromecastVoiceRemoteAvailable: Bool {
        settings.selectedRemoteProfile?.model.isChromecastRemote == true
    }

    /// Chromecast 自身的语音能力；不能读当前选中遥控器，否则选中其他档案时会错误隐藏「按一次说话」。
    var chromecastVoiceCapabilities: RemoteVoiceCapabilities {
        .resolve(model: .chromecastVoiceRemote, declared: chromecastDeclaredCapabilities)
    }
    /// 当前是否有活跃的 Chromecast 收音会话（按键页用它点亮固定的语音键卡片）。
    @Published private(set) var isChromecastVoiceActive = false
    /// Chromecast 遥控器对应的设备档案。按型号识别，不存设备标识。
    private var chromecastProfileID: UUID?
    /// 已连接的 Chromecast 档案，用于设备选择器与「已连接」状态。
    private var connectedChromecastProfileIDs = Set<UUID>()
    /// 当前按下的 Chromecast 按键（画布控制 ID）。
    private var chromecastPressedControls = Set<String>()
    private let chromecastAppSwitcher = ChromecastAppSwitcher()
    /// 手机、手表与 Web 遥控共用同一套切换器语义；日志与 Chromecast 分开。
    private let mobileAppSwitcher = ChromecastAppSwitcher(logScope: "MOBILE REMOTE")
    private var chromecastButtonGestureRecognizer = RemoteButtonGestureRecognizer()
    private var chromecastDoubleClickTimers: [RemoteButton: DispatchSourceTimer] = [:]
    private var chromecastLongPressTimers: [RemoteButton: DispatchSourceTimer] = [:]
    private var buttonGestureLearner = RemoteButtonGestureLearner()
    private var buttonGestureLearningProfileID: UUID?
    private var buttonGestureLearningOperationID: String?
    private var hidPowerKeySuppressed = false
    private var hidAllowedLocationIDs: Set<UInt32>?
    private var started = false
    private var remoteDeviceNameRefreshOperation: UInt64 = 0
    private var appliedHIDPermissionSnapshot: HIDPermissionSnapshot?
    private var terminationObserver: NSObjectProtocol?
    private var screenParametersObserver: NSObjectProtocol?
#if SAYALL_PHONE_POINTER_EVENTS
    private var appHideObserver: NSObjectProtocol?
#endif
    private var buttonLifecycleObservers: [NSObjectProtocol] = []
    private var completedUpdateHIDRecoveryWorkItem: DispatchWorkItem?
    private var hidMappingRecoveryWorkItem: DispatchWorkItem?
    private var hidMappingRecoveryAttempt = 0
    /// 服务已在、但写入回读不一致导致的重试计数；与「服务还枚举不出来」的预算分开，
    /// 由一次成功接管清零，避免两条恢复路径互相重置。
    private var hidVerificationRecoveryAttempt = 0
    private var hidMappingRecoveryVerificationPending = false
    private var hidMappingRecoveryGeneration: UInt64 = 0
    private var voiceWakeRecoveryWorkItem: DispatchWorkItem?
    private var voiceWakeRecoveryAttempt = 0
    private var voiceWakeRecoveryGeneration: UInt64 = 0
    private var activeVoiceUsageProfileIDs = Set<UUID>()
    private var hasUnidentifiedVoiceUsage = false
    private var voiceMappingCheckWorkItem: DispatchWorkItem?
    private var voiceMappingRepairWorkItem: DispatchWorkItem?
    private var voiceMappingRepairAttempt = 0
    private var voiceMappingRepairPending = false
    private var voiceMappingLastRepairAt: Date?
    private var voiceMappingCooldownLogged = false
    private var nativeMappingRepairWorkItem: DispatchWorkItem?
    private var nativeMappingRepairAttempt = 0
    private let audioPreparationQueue = DispatchQueue(label: "RemoteMic.audioPreparation", qos: .userInitiated)
    private var audioConfigurationGeneration: UInt64 = 0
    private var audioStartupGeneration: UInt64 = 0
    private var audioDeviceRefreshGeneration: UInt64 = 0
    private var audioStartupPending = false
    private let audioHardwareListenerQueue = DispatchQueue(label: "RemoteMic.audioHardware")
    private var observedAudioHardwareAddresses: [AudioObjectPropertyAddress] = []
    private var audioRecoveryWorkItem: DispatchWorkItem?
    private var audioRecoveryRetryWorkItem: DispatchWorkItem?
    private var audioRecoveryInFlightGeneration: UInt64?
    private var audioRecoveryRetryExhausted = false
    private var audioRecoveryGeneration: UInt64 = 0
    private var audioRecoveryCoalescingState = AudioRecoveryCoalescingState()
    private var audioRecoveryBackoffState = AudioRecoveryBackoffState()
    private var virtualAudioReleaseGeneration: UInt64 = 0
    private var pendingVirtualAudioRelease: (generation: UInt64, reason: String)?
    private var idleVirtualAudioReleaseWorkItem: DispatchWorkItem?
    private var systemAudioSuspensionState = SystemAudioSuspensionState()
    /// A user-present wake can arrive while the session is still inactive.
    /// Keep it until the last suspension reason clears instead of losing it
    /// because the session-resume event itself is not a wake event.
    private var pendingUserWakeVoiceLinkRecoveryEvent: SystemAudioLifecycleEvent?
    private var managedDefaultInputTransition: ManagedDefaultInputTransition?
    private lazy var audioHardwareListener: AudioObjectPropertyListenerBlock = { [weak self] count, addresses in
        let properties = Self.audioHardwarePropertyNames(count: count, addresses: addresses)
        self?.scheduleAudioRecovery(reason: "hardware_change", details: "properties=\(properties)")
    }

    init(
        settings: AppSettings = AppSettings(),
        initialAudioDevices: [AudioDeviceInfo] = [],
        privateFeature: PrivateFeatureIntegration = PrivateFeatureIntegration(),
        macroFeature: MacroFeatureIntegration = MacroFeatureIntegration(),
        membershipFeature: MembershipFeatureIntegration = MembershipFeatureIntegration(),
        loginItemService: LoginItemService = LoginItemService(),
        transcriptArchiveStore: TranscriptArchiveStore = TranscriptArchiveStore(),
        recordingAssetStore: RecordingAssetStore = RecordingAssetStore(),
        diagnosticLogUploader: DiagnosticLogUploader = .shared,
        externalActionSender: @escaping (
            ButtonAction,
            CustomKeyboardShortcut?,
            Int?,
            CustomApplicationProfile?,
            Bool,
            @escaping (Bool) -> Void
        ) -> Bool = {
            KeyboardInjector.send(
                $0,
                shortcut: $1,
                mouseMoveDistance: $2,
                applicationProfile: $3,
                focusCustomApplication: $4,
                completion: $5
            )
        },
        customApplicationURLResolver: @escaping (String) -> URL? = {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        },
        appearanceToggle: @escaping SystemAppearanceController.Toggle = { operationID, completion in
            SystemAppearanceController.toggle(operationID: operationID, completion: completion)
        },
        appearanceAuthorizationRequest: @escaping SystemAppearanceController.AuthorizationRequest = {
            operationID, completion in
            SystemAppearanceController.requestAuthorization(
                operationID: operationID,
                completion: completion
            )
        }
    ) {
        self.settings = settings
        self.privateFeature = privateFeature
        self.macroFeature = macroFeature
        self.membershipFeature = membershipFeature
        self.loginItemService = loginItemService
        self.transcriptArchiveStore = transcriptArchiveStore
        self.recordingAssetStore = recordingAssetStore
        self.diagnosticLogUploader = diagnosticLogUploader
        self.externalActionSender = externalActionSender
        self.customApplicationURLResolver = customApplicationURLResolver
        self.appearanceToggle = appearanceToggle
        self.appearanceAuthorizationRequest = appearanceAuthorizationRequest
        super.init()
        macroFeature.onMacroExecutionEvent = { [weak self] operationID, phase, terminal, elapsed in
            self?.handleMacroFeedbackEvent(
                operationID: operationID,
                phase: phase,
                terminal: terminal,
                elapsedMilliseconds: elapsed
            )
        }
        siriRemoteCursorFeedback.setVisualFeedbackEnabled(
            settings.siriRemoteCursorFeedbackVisible
        )
        #if SAYALL_SIRI_REMOTE_ENABLED
        siriRemoteFeature.setTouchEnabled(settings.siriRemoteTouchEnabled)
        #endif
        if settings.siriRemoteEnabled, settings.siriRemoteNeedsUserAction {
            siriRemoteAudioStatus = "unavailable:authorization_user_action_required"
        }
        #if SAYALL_SIRI_REMOTE_ENABLED
        logSiriRemoteComponentState(trigger: "startup")
        #endif
        membershipFeature.configureConfigurationBackup(settings: settings)
        membershipFeature.installRemoteModeHost(RemoteModeHostCapabilities(
            accessibilityTrusted: { KeyboardInjector.isAccessibilityTrusted },
            frontmostPID: { NSWorkspace.shared.frontmostApplication?.processIdentifier },
            postLeftClick: { [weak self] point in
                guard self != nil else { return false }
                if let point { return KeyboardInjector.postLeftClick(at: point) }
                return KeyboardInjector.postLeftClick()
            },
            beginMouseMove: { [weak self] name, distance in
                guard let self,
                      let direction = MouseMoveDirection(rawValue: name),
                      let button = Self.remoteButton(for: direction),
                      let token = self.mousePointerMotion.begin(
                          button: button,
                          direction: direction,
                          distance: distance
                      ) else { return nil }
                let id = token.id.uuidString
                self.mouseModeTokens[id] = token
                return id
            },
            endMouseMove: { [weak self] id in
                guard let self, let token = self.mouseModeTokens.removeValue(forKey: id) else { return }
                self.mousePointerMotion.end(token, reason: "mouse_mode_release")
            },
            stopMouseMove: { [weak self] in
                guard let self else { return }
                self.mouseModeTokens.removeAll()
                self.mousePointerMotion.stopAll(reason: "mouse_mode")
            },
            clearRecentMouseMoveWindow: { [weak self] in
                self?.mousePointerMotion.clearRecentMoveWindow()
            },
            setMouseModeActive: { [weak self] active in
                self?.setMouseModeActive(active)
            }
        ))
        membershipFeature.twoKeyClickGuideClaims = { [weak self] button in
            self?.twoKeyClickGuide.claims(button: button) ?? false
        }
        membershipFeature.twoKeyClickGuideHandle = { [weak self] button, phase in
            self?.twoKeyClickGuide.handle(button: button, phase: phase) ?? false
        }
        macroFeature.configurePortableTransfer(settings: settings) { [weak self] snapshot in
            guard let self else { throw AppConfigurationError.invalidValues }
            guard let envelope = try JSONSerialization.jsonObject(with: snapshot) as? [String:Any],
                  let configuration = envelope["configuration"] else { throw AppConfigurationError.invalidValues }
            let data = try JSONSerialization.data(withJSONObject: configuration)
            let voice = try self.settings.voiceKeyConfigurationState(in: data)
            if voice != self.settings.voiceKeyConfigurationState {
                guard !self.isStreaming, self.releaseVoiceKeyIfNeeded() else { throw AppConfigurationError.unsafeVoiceKeyChange }
            }
        }
        self.diagnosticLogUploader.setPrivateEventProvider(membershipFeature)
        audioDevices = initialAudioDevices
        appleRemoteAppSwitcherSession.setDiagnosticLogger { [weak self] message in
            AppLogger.shared.write(
                "APPLE REMOTE APP SWITCHER EVENT " +
                    "operation_id=\(self?.appleRemoteAppSwitcherOperationLabel ?? "none") " +
                    message
            )
        }
        settings.onInteractionModeChanged = { [weak self] device in
            self?.cancelButtonMappingInteractions(device: device)
        }
        macroFeature.attachBindings(to: settings) { [weak self] device in
            self?.cancelButtonMappingInteractions(device: device)
        }
        membershipAccessCancellable = membershipFeature.$buttonProfilesAccessDecision
            .removeDuplicates()
            .sink { [weak macroFeature] decision in
                macroFeature?.updateButtonProfilesAccess(decision)
            }
        membershipCompanionAccessCancellable = membershipFeature.$canUseCompanionConnections
            .removeDuplicates()
            .sink { [weak self] allowed in
                if !allowed { self?.disablePhoneRemoteConnection() }
            }
        membershipAccountCancellable = membershipFeature.$accountDisplayName
            .removeDuplicates()
            .sink { [weak self] account in
                guard let self, account == nil else { return }
                self.disablePhoneRemoteConnection()
                self.disableWebRemoteConnection()
                self.webRemoteState = .disabled
            }
        membershipEnvironmentCancellable = membershipFeature.$serviceEnvironmentForDiagnostics
            .removeDuplicates()
            .sink { [weak self] environment in
                guard let self else { return }
                self.disablePhoneRemoteConnection()
                self.cancelWebRemoteMembershipRetry()
                self.webRemoteSessionActive = false
                self.webRemoteClientStartedGeneration = nil
                self.resetWebRemoteAutoRecovery()
                self.webRemoteSessionGeneration &+= 1
                self.webRemoteSessionIdempotencyKey = nil
                self.webRemoteClient.stop()
                self.webRemoteState = .disabled
                AppLogger.shared.write(
                    "WEB REMOTE SESSION phase=cancelled result=cancelled " +
                        "reason=service_environment_changed " +
                        "membership_check=required"
                )
                self.objectWillChange.send()
            }
        audioOutput.onConfigurationChange = { [weak self] in
            self?.scheduleAudioRecovery(reason: "engine_configuration_change")
        }
#if SAYALL_SIRI_REMOTE_ENABLED
        siriRemoteFeature.prepareNativeInput = { [weak self] sources in
            guard let self else { return false }
            if self.siriNativeKeyMapper.prepare(additionalSources: sources) { return true }
            // 苹果遥控器只上报消费类/厂商用途，没有键盘页，系统不接受
            // `HIDKeyboardModifierMappingPairs` 写入，键位中和映射因此永远校验失败。
            // 仍接收设备控制。部分接口独占后仍有原生媒体事件，由宿主按物理边沿配对拦截。
            AppLogger.shared.write(
                "APPLE REMOTE NATIVE_INPUT phase=fallback reason=mapping_unavailable " +
                    "isolation=event_filter native_delivery=unverified"
            )
            return true
        }
        siriRemoteFeature.restoreNativeInput = { [weak self] in self?.siriNativeKeyMapper.restore() }
        siriRemoteFeature.onConnection = { [weak self] connection in
            self?.handleAppleRemoteConnection(connection)
        }
        siriRemoteFeature.onDeclaredCapabilitiesChange = { [weak self] declared in
            guard let self, self.siriDeclaredCapabilities != declared else { return }
            self.siriDeclaredCapabilities = declared
            // 触摸类设置是否出现取决于设备自报，必须跟着变。
            AppLogger.shared.write(
                "SIRI CAPABILITIES declared=\(BridgeAppModel.describeSiri(declared))"
            )
        }
        siriRemoteFeature.onControlEvent = { [weak self] event in
            self?.handleAppleRemoteControlEvent(event)
        }
        siriRemoteFeature.onSamples = { [weak self] samples in
            self?.receiveAppleRemoteAudio(samples)
        }
        siriRemoteFeature.onStatus = { [weak self] status in
            self?.handleSiriRemoteAudioStatus(status)
        }
        siriRemoteFeature.onTouchFeedback = { [weak self] feedback in
            guard let self else { return }
            siriRemoteCursorFeedback.setVisualFeedbackEnabled(
                settings.siriRemoteCursorFeedbackVisible
            )
            if case .clicked = feedback {
                _ = siriRemoteCursorFeedback.activateHoveredElementIfAvailable()
            }
            siriRemoteCursorFeedback.handle(
                feedback,
                scrollArrowReversed: settings.siriRemoteScrollArrowReversed
            )
        }
        siriRemoteFeature.onContextualScroll = { [weak self] pixels in
            self?.handleAppleRemoteContextualScroll(pixels) ?? false
        }
        siriRemoteFeature.onCenterTapConfirmation = { [weak self] _ in
            guard let self else { return false }
            if self.appleRemoteAppSwitcherSession.isActive {
                self.appleRemoteAppSwitcherTouchConfirmationCount += 1
                let confirmed = self.appleRemoteAppSwitcherSession.confirm()
                self.finishAppleRemoteAppSwitcher(
                    reason: confirmed ? "touch_confirmed" : "touch_confirm_failed",
                    confirmed: confirmed
                )
                return confirmed
            }
            return self.siriRemoteCursorFeedback.activateHoveredElementIfAvailable()
        }
        siriRemoteFeature.onPowerSnapshot = { [weak self] snapshot in
            self?.handleAppleRemotePowerSnapshot(snapshot)
        }
#endif
#if SAYALL_CHROMECAST_ENABLED
        // 适配层固定使用主队列，因此这里必须**同步**调用：
        // 包在发出 startRecognition 意图之后才写 MIC_OPEN，宿主必须在那之前备好音频出口，
        // 否则最早几帧会落在还没有出口的时刻（首字丢失）。
        chromecastFeature.onStatusChange = { [weak self] status in
            self?.handleChromecastStatusChange(status)
        }
        chromecastFeature.onDeclaredCapabilitiesChange = { [weak self] declared in
            guard let self else { return }
            guard self.chromecastDeclaredCapabilities != declared else { return }
            self.chromecastDeclaredCapabilities = declared
            // 能力变化会改变「按一次说话」这类选项的可用性，必须立即同步到运行时与界面。
            AppLogger.shared.write(
                "CHROMECAST CAPABILITIES declared=\(Self.describe(declared))"
            )
            self.syncChromecastRuntimeState()
        }
        chromecastFeature.onVoiceStart = { [weak self] in
            self?.beginChromecastVoice()
        }
        chromecastFeature.onVoiceSustain = { [weak self] in
            // 远端换流不产生第二次用户可见动作，否则语音输入工具侧识别会被立刻关掉。
            self?.logChromecastSustain()
        }
        chromecastFeature.onVoiceStop = { [weak self] reason in
            self?.endChromecastVoice(reason: reason)
        }
        chromecastFeature.onSamples = { [weak self] samples, _ in
            self?.receiveChromecastAudio(samples)
        }
        chromecastFeature.prepareNativeInput = { [weak self] sources in
            self?.chromecastNativeKeyMapper.prepare(additionalSources: sources) == true
        }
        chromecastFeature.restoreNativeInput = { [weak self] in self?.chromecastNativeKeyMapper.restore() }
        chromecastFeature.onControlEvent = { [weak self] event in
            self?.handleChromecastControlEvent(event)
        }
        chromecastFeature.onHIDPresenceChange = { [weak self] isPresent in
            self?.objectWillChange.send()
            self?.chromecastHIDIsPresent = isPresent
            if !isPresent { self?.resetChromecastButtonState(reason: "hid_unavailable") }
            self?.logRemoteCardStatusChanges()
            AppLogger.shared.write("CHROMECAST HID DEVICE present=\(isPresent)")
        }
        chromecastFeature.onLog = { message in
            AppLogger.shared.write(message)
        }
#endif
        phoneRemoteServer.isIdentityTrusted = { [weak self] fingerprint in
            guard let self, self.membershipFeature.canStartCompanionConnection else { return false }
            return self.settings.isPhoneIdentityTrusted(fingerprint)
        }
        phoneRemoteServer.onConnectionStateChange = { [weak self] connected in
            self?.deliverNearbyRemoteEvent { model in
                if connected && !model.membershipFeature.canStartCompanionConnection {
                    model.disablePhoneRemoteConnection()
                    return
                }
                model.isPhoneRemoteConnected = connected
                model.updateNearbyRemoteLifecycle(reason: "phone_connection_changed")
            }
        }
        phoneRemoteServer.onInvitationChange = { [weak self] invitation in
            self?.deliverNearbyRemoteEvent { model in
                model.phoneRemoteInvitation = invitation
            }
        }
        phoneRemoteServer.onApprovalCancelled = { [weak self] in
            self?.deliverNearbyRemoteEvent { model in model.cancelPhoneApproval() }
        }
        phoneRemoteServer.onApprovalRequested = { [weak self] deviceName, pairingCode, fingerprint, completion in
            guard let self else {
                completion(false)
                return
            }
            let generation = self.nearbyRemoteLifecycle.generation
            self.requestPhoneApproval(
                deviceName: deviceName,
                pairingCode: pairingCode,
                identityFingerprint: fingerprint,
                generation: generation,
                completion: completion
            )
        }
        phoneRemoteServer.onCommand = { [weak self] button, completion in
            guard let self else {
                completion(false)
                return
            }
            self.deliverNearbyRemoteEvent(onIgnored: { completion(false) }) { model in
                guard let button = Self.appRemoteButton(rawValue: button.rawValue) else {
                    completion(false)
                    return
                }
                model.observeMobileButton(button, source: .nearbyPhone)
                completion(model.performPhoneCommand(button, source: .nearbyPhone))
            }
        }
        phoneRemoteServer.onButtonEvent = { [weak self] button, phase, completion in
            guard let self else {
                completion(false)
                return
            }
            self.deliverNearbyRemoteEvent(onIgnored: { completion(false) }) { model in
                guard let button = Self.appRemoteButton(rawValue: button.rawValue),
                      let phase = Self.appRemoteButtonPhase(rawValue: phase.rawValue)
                else {
                    completion(false)
                    return
                }
                if phase == .press {
                    model.observeMobileButton(button, source: .nearbyPhone)
                }
                completion(model.handleMobileButtonEvent(
                    button,
                    phase: phase,
                    source: .nearbyPhone
                ))
            }
        }
        phoneRemoteServer.onButtonEventsReset = { [weak self] in
            self?.deliverNearbyRemoteEvent { model in
                model.resetMobileButtonGestures(source: .nearbyPhone)
            }
        }
#if SAYALL_PHONE_POINTER_EVENTS
        phoneRemoteServer.onPointerEvent = { [weak self] event in
            guard let self else { return .unavailable }
            let generation = self.nearbyRemoteLifecycle.generation
            guard self.nearbyRemoteLifecycle.acceptsEvents(generation: generation) else {
                self.updatePhonePointerFeedback(for: event, result: .unavailable)
                return .unavailable
            }
            let result = self.phonePointerInjector.handle(event)
            self.updatePhonePointerFeedback(for: event, result: result)
            return result
        }
        phoneRemoteServer.onPointerReleaseAll = { [weak self] in
            self?.releasePhonePointer(reason: "remote_session_closed")
        }
#endif
        phoneRemoteServer.onVoiceStartResult = { [weak self] completion in
            guard let self else {
                completion(.unavailable)
                return
            }
            self.deliverNearbyRemoteEvent(onIgnored: { completion(.unavailable) }) { model in
                model.requestPhoneVoiceStart(
                    source: .nearbyPhone,
                    completion: completion
                )
            }
        }
        phoneRemoteServer.onVoiceStop = { [weak self] in
            self?.deliverNearbyRemoteEvent { model in
                model.stopPhoneVoice(source: .nearbyPhone)
            }
        }
        phoneRemoteServer.onAudio = { [weak self] samples in
            self?.deliverNearbyRemoteEvent { model in
                model.receivePhoneAudio(samples, source: .nearbyPhone)
            }
        }
        watchBluetoothServer.isIdentityTrusted = { [weak self] fingerprint in
            guard let self, self.membershipFeature.canStartCompanionConnection else { return false }
            return self.settings.isPhoneIdentityTrusted(fingerprint)
        }
        watchBluetoothServer.onConnectionStateChange = { [weak self] connected in
            self?.deliverNearbyRemoteEvent { model in
                if connected && !model.membershipFeature.canStartCompanionConnection {
                    model.disablePhoneRemoteConnection()
                    return
                }
                model.isWatchRemoteConnected = connected
                model.updateNearbyRemoteLifecycle(reason: "watch_connection_changed")
            }
        }
        watchBluetoothServer.onApprovalCancelled = { [weak self] in
            self?.deliverNearbyRemoteEvent { model in model.cancelPhoneApproval() }
        }
        watchBluetoothServer.onApprovalRequested = { [weak self] deviceName, pairingCode, fingerprint, completion in
            guard let self else {
                completion(false)
                return
            }
            let generation = self.nearbyRemoteLifecycle.generation
            self.requestPhoneApproval(
                deviceName: deviceName,
                pairingCode: pairingCode,
                identityFingerprint: fingerprint,
                generation: generation,
                completion: completion
            )
        }
        watchBluetoothServer.onCommand = { [weak self] button, completion in
            guard let self else {
                completion(false)
                return
            }
            self.deliverNearbyRemoteEvent(onIgnored: { completion(false) }) { model in
                guard let button = Self.appRemoteButton(rawValue: button.rawValue) else {
                    completion(false)
                    return
                }
                model.observeMobileButton(button, source: .nearbyPhone)
                completion(model.performPhoneCommand(button, source: .nearbyPhone, phraseSource: "watch"))
            }
        }
        watchBluetoothServer.onButtonEvent = { [weak self] button, phase, completion in
            guard let self else {
                completion(false)
                return
            }
            self.deliverNearbyRemoteEvent(onIgnored: { completion(false) }) { model in
                guard let button = Self.appRemoteButton(rawValue: button.rawValue),
                      let phase = Self.appRemoteButtonPhase(rawValue: phase.rawValue)
                else {
                    completion(false)
                    return
                }
                if phase == .press {
                    model.observeMobileButton(button, source: .nearbyPhone)
                }
                completion(model.handleMobileButtonEvent(
                    button,
                    phase: phase,
                    source: .nearbyPhone,
                    phraseSource: "watch"
                ))
            }
        }
        watchBluetoothServer.onButtonEventsReset = { [weak self] in
            self?.deliverNearbyRemoteEvent { model in
                model.resetMobileButtonGestures(source: .nearbyPhone, phraseSource: "watch")
            }
        }
        watchBluetoothServer.onVoiceStartResult = { [weak self] completion in
            guard let self else {
                completion(.unavailable)
                return
            }
            self.deliverNearbyRemoteEvent(onIgnored: { completion(.unavailable) }) { model in
                model.requestPhoneVoiceStart(
                    source: .nearbyWatch,
                    completion: completion
                )
            }
        }
        watchBluetoothServer.onVoiceStop = { [weak self] in
            self?.deliverNearbyRemoteEvent { model in
                model.stopPhoneVoice(source: .nearbyWatch)
            }
        }
        watchBluetoothServer.onAudio = { [weak self] samples in
            self?.deliverNearbyRemoteEvent { model in
                model.receivePhoneAudio(samples, source: .nearbyWatch)
            }
        }
        webRemoteClient.onStateChange = { [weak self] state in
            self?.handleWebRemoteStateChange(state)
        }
        webRemoteClient.onApprovalCancelled = { [weak self] in
            self?.cancelWebApproval()
        }
        webRemoteClient.onApprovalRequested = { [weak self] deviceName, pairingCode, completion in
            guard let self else {
                completion(false)
                return
            }
            requestWebApproval(
                deviceName: deviceName,
                pairingCode: pairingCode,
                completion: completion
            )
        }
        webRemoteClient.onCommand = { [weak self] button, completion in
            DispatchQueue.main.async {
                guard let button = Self.appRemoteButton(rawValue: button.rawValue) else {
                    completion(false)
                    return
                }
                self?.observeMobileButton(button, source: .webRemote)
                completion(self?.performPhoneCommand(button, source: .webRemote) ?? false)
            }
        }
        webRemoteClient.onButtonEvent = { [weak self] button, phase, completion in
            DispatchQueue.main.async {
                guard let button = Self.appRemoteButton(rawValue: button.rawValue),
                      let phase = Self.appRemoteButtonPhase(rawValue: phase.rawValue)
                else {
                    completion(false)
                    return
                }
                if phase == .press {
                    self?.observeMobileButton(button, source: .webRemote)
                }
                completion(self?.handleMobileButtonEvent(
                    button,
                    phase: phase,
                    source: .webRemote
                ) ?? false)
            }
        }
        webRemoteClient.onButtonEventsReset = { [weak self] in
            DispatchQueue.main.async {
                self?.resetMobileButtonGestures(source: .webRemote)
            }
        }
        webRemoteClient.onVoiceStart = { [weak self] completion in
            DispatchQueue.main.async {
                guard let self else {
                    completion(false)
                    return
                }
                self.requestPhoneVoiceStart(source: .web) {
                    completion($0 == .started)
                }
            }
        }
        webRemoteClient.onVoiceStop = { [weak self] in
            DispatchQueue.main.async {
                self?.stopPhoneVoice(source: .web)
            }
        }
        webRemoteClient.onAudio = { [weak self] samples in
            DispatchQueue.main.async {
                self?.receivePhoneAudio(samples, source: .web)
            }
        }
        transcriptHistoryToggleCancellable = settings.$localTranscriptHistoryEnabled
            .removeDuplicates()
            .sink { [weak self] isEnabled in
                guard let self else { return }
                if isEnabled {
                    refreshTranscriptRecords()
                } else {
                    transcriptCaptureCoordinator.cancel()
                }
            }
        recordingToggleCancellable = settings.$localOriginalAudioRecordingEnabled
            .removeDuplicates()
            .sink { [weak self] isEnabled in
                guard let self else { return }
                if !isEnabled {
                    self.recordingAssetCoordinator.cancel(reason: "feature_disabled")
                }
                self.refreshRecordingAssets()
            }
        transcriptAccessPolicyCancellable = Publishers.CombineLatest(
            settings.$localTranscriptHistoryEnabled.removeDuplicates(),
            settings.$localTranscriptAllowedBundleIdentifiers.removeDuplicates()
        ).sink { [weak self] _, _ in
            self?.cancelTranscriptAccessIfPolicyRevoked()
        }
    }

    func startIfNeeded() {
        guard !started else { return }
        started = true
        syncVoiceInputActivityMonitoring()
        startAudioSubsystem()
#if SAYALL_SIRI_REMOTE_ENABLED
        if SiriRemoteActivationPolicy.shouldRevalidateAtStartup(
            enabled: settings.siriRemoteEnabled,
            needsUserAction: settings.siriRemoteNeedsUserAction,
            onboardingComplete: settings.onboardingStep == .complete
        ) {
            if settings.siriRemoteNeedsUserAction {
                AppLogger.shared.write(
                    "SIRI REMOTE ACTIVATION phase=revalidate result=requested source=startup " +
                        "needs_user_action=true audio_status=\(siriRemoteAudioStatus)"
                )
            }
#if canImport(SayAllSiriRemote)
            if !siriRemoteAudioStartRequested {
                siriRemoteSilentStartInFlight = true
            }
#endif
            siriRemoteFeature.start()
        }
#endif
        preferredInputSourceMonitor.onInputSourceIdle = { [weak self] in
            // A physical Fn up can be the last owner, after the drain callback.
            DispatchQueue.main.async { [weak self] in self?.resumeXiaomiFnRouteIfNeeded() }
        }
        xiaomiSourceObservation = DistributedNotificationCenter.default().publisher(
            for: SystemInputSourceCatalog.selectedInputSourceDidChangeNotification
        ).receive(on: RunLoop.main).sink { [weak self] _ in
            self?.refreshXiaomiFnRoute()
        }
        applyHIDSettings()
        refreshRemoteDeviceNames(reason: .startup)
        macMicrophoneHotKey.onPress = { [weak self] in self?.toggleMacMicrophone(from: .shortcut) }
        macMicrophoneShortcutSubscription = settings.$macMicrophoneShortcut
            .receive(on: RunLoop.main)
            .sink { [weak self] shortcut in
                guard let self else { return }
                self.macMicrophoneShortcutAvailable = self.macMicrophoneHotKey.register(shortcut)
            }
        for notification in [NSWorkspace.willSleepNotification,
                             NSWorkspace.screensDidSleepNotification,
                             NSWorkspace.didActivateApplicationNotification,
                             NSWorkspace.sessionDidResignActiveNotification] {
            buttonLifecycleObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: notification, object: nil, queue: .main
            ) { [weak self] event in
                guard let self else { return }
                self.cancelConfiguredButtonInteractions(reason: "environment_changed")
                self.hidMonitors.values.forEach { $0.cancelConfiguredInteractions(reason: "environment_changed") }
                self.discoveryHIDMonitor?.cancelConfiguredInteractions(reason: "environment_changed")
                if event.name != NSWorkspace.didActivateApplicationNotification {
                    self.chromecastAppSwitcher.cancel(reason: "environment_changed")
#if SAYALL_PHONE_POINTER_EVENTS
                    self.releasePhonePointer(reason: "environment_changed")
#endif
                } else {
                    self.cancelTranscriptAccessIfTargetChanged()
                }
            })
        }
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.stop()
        }
        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.membershipFeature.closeRemoteModes(reason: "display_changed")
            AppLogger.shared.write("DISPLAY CHANGE phase=observed source=did_change_screen_parameters")
            self?.mousePointerMotion.stopAll(reason: "display_changed")
            self?.mouseCursorIndicator.hide(reason: "display_changed")
#if SAYALL_PHONE_POINTER_EVENTS
            self?.releasePhonePointer(reason: "display_changed")
#endif
        }
#if SAYALL_PHONE_POINTER_EVENTS
        appHideObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.releasePhonePointer(reason: "app_hidden")
        }
#endif
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "development"
        AppLogger.shared.write("APP START version=\(version)")
    }

    func stop() {
        if hidMonitorRebuildWorkItem != nil {
            AppLogger.shared.write("HID MONITOR REBUILD phase=cancelled reason=app_stop")
        }
        hidMonitorRebuildWorkItem?.cancel()
        hidMonitorRebuildWorkItem = nil
        hidMonitorRebuildPending = false
        cancelConfiguredButtonInteractions(reason: "app_stop")
        mousePointerMotion.stopAll(reason: "app_stop")
        mouseCursorIndicator.stop()
#if SAYALL_PHONE_POINTER_EVENTS
        releasePhonePointer(reason: "app_stop")
#endif
        // 退出、断连或映射关闭都必须抬起被按住的键，绝不让它在系统里留到下次启动。
        KeyboardHoldExecution.shared.end(reason: "app_stop")
        buttonLifecycleObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        buttonLifecycleObservers.removeAll()
        macMicrophoneShortcutSubscription?.cancel()
        macMicrophoneShortcutSubscription = nil
        macMicrophoneHotKey.stop()
        macMicrophoneVoiceKeyMonitor.stop()
        macMicrophoneSession.shutdown()
        membershipFeature.closeRemoteModes(reason: "app_stop")
        membershipFeature.closeCommonPhrases(reason: "app_stop")
        privateFeature.stop()
        macroFeature.stop()
        preferredInputSourceMonitor.onInputSourceIdle = nil
        xiaomiSourceObservation = nil
        xiaomiRouteRetry?.cancel()
        xiaomiRouteRetry = nil
        xiaomiRouteRefreshPending = false
        xiaomiRuntimeRepairPending = false
        xiaomiRepairOriginOperationID = nil
        xiaomiDeferredHIDAllowVoiceKeyModeFallback = false
        xiaomiDeferredHIDRestartSiriRemote = false
        preferredInputSourceMonitor.stop()
        voiceTargetActivityMonitor.stop()
        if voiceInputActivityMonitoring {
            voiceInputActivityMonitor.stop()
            voiceInputActivityMonitoring = false
            voiceSessionReconciler.reset(reason: "app_stop")
        }
        transcriptCaptureCoordinator.cancel()
        recordingAssetCoordinator.cancel(reason: "app_stop")
        stopRecordingPlayback()
        guard started else { return }
        started = false
        onboardingAudioPreparationActive = false
        cancelHIDMappingRecovery(reason: "app_stop")
        cancelVoiceFunctionMappingWakeRecovery(reason: "app_stop")
        resetVoiceMappingRepairState(reason: "app_stop")
        completedUpdateHIDRecoveryWorkItem?.cancel()
        completedUpdateHIDRecoveryWorkItem = nil
        audioStartupGeneration &+= 1
        audioDeviceRefreshGeneration &+= 1
        let shouldStopAudioOnPreparationQueue = audioStartupPending
        audioStartupPending = false
        audioRecoveryGeneration &+= 1
        audioRecoveryWorkItem?.cancel()
        audioRecoveryWorkItem = nil
        audioRecoveryRetryWorkItem?.cancel()
        audioRecoveryRetryWorkItem = nil
        audioRecoveryInFlightGeneration = nil
        audioRecoveryRetryExhausted = false
        audioRecoveryCoalescingState.reset()
        audioRecoveryBackoffState.reset()
        stopObservingAudioHardware()
        cancelTestToneIfNeeded(
            statusMessage: LocalizedMessage("app.status.stopped"),
            logReason: "app_stop"
        )
        stopLongRecording(reason: "app_stop")
        voiceInputDestinationCoordinator.shutdown()
        voiceFnTapSession.shutdown()
        mobileVoiceInputSession.shutdown()
        bluetoothBridges.values.forEach { $0.stop() }
        discoveryBluetoothBridge?.stop()
#if SAYALL_SIRI_REMOTE_ENABLED
        appleRemoteVoiceCaptureRetryWorkItem?.cancel()
        appleRemoteVoiceCaptureRetryWorkItem = nil
        siriRemoteFeature.stop()
        siriRemoteCursorFeedback.stop()
        resetAllAppleRemoteState(reason: "app_stop")
#endif
#if SAYALL_CHROMECAST_ENABLED
        cancelChromecastFunctionKeyTapRelease()
        chromecastVoiceStopOperation &+= 1
        chromecastVoiceActive = false
        isChromecastVoiceActive = false
        chromecastVoiceStopping = false
        chromecastUncertainRecheckInFlight = false
        pendingChromecastVoiceStart = false
        pendingChromecastVoiceAudio.cancel()
        pendingChromecastVoiceStopReason = nil
        activeChromecastVoiceOperationID = nil
        activeChromecastVoiceStartedAt = nil
        // 按键通道必须先清干净再停 HID：否则残留的「按住」状态会拖到下一次启动。
        resetChromecastButtonState(reason: "app_stop")
        connectedChromecastProfileIDs.removeAll()
        chromecastFeature.stop()
        chromecastStatus = .disabled
#endif
        bluetoothBridges.removeAll()
        bluetoothBridgeStates.removeAll()
        discoveryBluetoothBridge = nil
        pendingBluetoothVoiceStartIdentifier = nil
        cancelAllVoiceStartAudioGates(reason: "app_stop")
        cancelPendingBluetoothVoiceAudio(reason: "app_stop")
        cancelQueuedBluetoothVoice(reason: "app_stop")
        activeBluetoothVoiceDiagnostic = nil
        pendingBluetoothVoiceStopReason = nil
        activeBluetoothVoiceDeviceIdentifier = nil
        webRemoteSessionActive = false
        webRemoteClientStartedGeneration = nil
        webRemoteClient.stop()
        resetWebRemoteAutoRecovery()
        isPhoneRemoteConnectionEnabled = false
        updateNearbyRemoteLifecycle(reason: "app_stop")
        isPhoneRemoteConnected = false
        isWatchRemoteConnected = false
        phoneRemoteState = .idle
        webRemoteState = .disabled
        cancelPhoneRemoteMembershipRetry()
        cancelWebRemoteMembershipRetry()
        cancelVoiceSessionWarningTracking()
        bluetoothVoiceActive = false
#if SAYALL_SIRI_REMOTE_ENABLED
        appleRemoteVoiceDevices.removeAll()
        appleRemoteVoiceStopping = false
        pendingAppleRemoteVoiceStarts.removeAll()
        pendingAppleRemoteVoiceStopRequested = false
        appleRemoteVoiceStopOperation &+= 1
        activeAppleRemoteVoiceOperationID = nil
        activeAppleRemoteVoiceStartedAt = nil
#endif
        let cancelledPendingRestart = mobileVoiceLifecycle.reset()
        cancelMobileVoiceNoAudioRecoveryTimer()
        mobileVoiceAudioReceivedBatchCount = 0
        activeMobileVoiceOperationID = nil
        activeMobileVoiceStartedAt = nil
        let completion = pendingMobileVoiceRestartCompletion
        pendingMobileVoiceRestartCompletion = nil
        pendingMobileVoiceStartSource = nil
        pendingMobileVoiceAudio.cancel()
        pendingMobileVoiceStopRequested = false
        if cancelledPendingRestart {
            completion?(.unavailable)
        }
        voiceSessionUsageSource = nil
        voiceSessionApplicationName = nil
        voiceSessionTargetBundleIdentifier = nil
        releaseVoiceKeyIfNeeded()
        stopHIDMonitors()
        isAudioOutputReady = false
        virtualAudioReleaseGeneration &+= 1
        pendingVirtualAudioRelease = nil
        cancelIdleVirtualAudioRelease()
        managedDefaultInputTransition = nil
        if shouldStopAudioOnPreparationQueue {
            audioPreparationQueue.async { [weak self] in
                self?.audioOutput.stop()
            }
        } else {
            audioOutput.stop()
        }
        voiceFunctionMapper.restore()
        remoteNativeKeyMapper.restore()
        siriNativeKeyMapper.restore()
        chromecastNativeKeyMapper.restore()
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
            self.terminationObserver = nil
        }
        if let screenParametersObserver {
            NotificationCenter.default.removeObserver(screenParametersObserver)
            self.screenParametersObserver = nil
        }
#if SAYALL_PHONE_POINTER_EVENTS
        if let appHideObserver {
            NotificationCenter.default.removeObserver(appHideObserver)
            self.appHideObserver = nil
        }
#endif
        AppLogger.shared.write("APP STOP")
    }

    private func cancelTranscriptAccessIfTargetChanged() {
        guard isStreaming, let targetBundleIdentifier = voiceSessionTargetBundleIdentifier else {
            return
        }
        let currentBundleIdentifier =
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        guard currentBundleIdentifier != targetBundleIdentifier else { return }
        cancelTranscriptAccess(reason: "destination_changed")
    }

    private func cancelTranscriptAccessIfPolicyRevoked() {
        guard isStreaming, let targetBundleIdentifier = voiceSessionTargetBundleIdentifier else {
            return
        }
        guard !settings.transcriptAccessPolicy.isAllowed(
            bundleIdentifier: targetBundleIdentifier
        ) else { return }
        cancelTranscriptAccess(reason: "policy_revoked")
    }

    private func cancelTranscriptAccess(reason: String) {
        transcriptCaptureCoordinator.cancel(reason: reason)
        recordingAssetCoordinator.cancel(reason: reason)
        voiceSessionTargetBundleIdentifier = nil
    }

    func refreshTranscriptRecords() {
        transcriptArchiveOperationQueue.async { [weak self] in
            guard let self else { return }
            do {
                let records = try transcriptArchiveStore.loadAll()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.transcriptRecords != records else { return }
                    self.transcriptRecords = records
                }
            } catch {
                AppLogger.shared.write(
                    "TRANSCRIPT ARCHIVE load_failed reason=load_all " +
                        AppLogger.errorFields(error)
                )
            }
        }
    }

    func refreshRecordingAssets() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            do {
                let assets = try self.recordingAssetStore.loadAll()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.recordingAssets != assets else { return }
                    self.recordingAssets = assets
                }
            } catch {
                AppLogger.shared.write(
                    "RECORDING ASSET load_failed reason=load_all " +
                        AppLogger.errorFields(error)
                )
            }
        }
    }

    func playRecording(_ asset: RecordingAssetManifest) {
        recordingPlaybackError = nil
        if recordingPlaybackAssetID == asset.id, let player = recordingPlayback {
            if player.isPlaying {
                player.pause()
                isRecordingPlaybackPlaying = false
                AppLogger.shared.write(
                    "RECORDING ASSET playback_paused record_id=\(asset.id.uuidString)"
                )
            } else {
                guard player.play() else {
                    stopRecordingPlayback()
                    recordingPlaybackError = .playerUnavailable
                    AppLogger.shared.write(
                        "RECORDING ASSET playback_resume_failed " +
                            "record_id=\(asset.id.uuidString)"
                    )
                    return
                }
                isRecordingPlaybackPlaying = true
                AppLogger.shared.write(
                    "RECORDING ASSET playback_resumed record_id=\(asset.id.uuidString)"
                )
            }
            return
        }
        var stage = RecordingPlaybackStage.resolveAsset
        var prepareResult: Bool?
        do {
            let url = try recordingAssetStore.mediaURL(for: asset)
            stopRecordingPlayback(reason: "superseded")
            stage = .initializePlayer
            recordingPlayback = try AVAudioPlayer(contentsOf: url)
            recordingPlayback?.delegate = self
            stage = .preparePlayer
            prepareResult = recordingPlayback?.prepareToPlay()
            recordingPlaybackAssetID = asset.id
            stage = .startPlayback
            guard recordingPlayback?.play() == true else {
                throw RecordingPlaybackOperationError.playerRejected
            }
            isRecordingPlaybackPlaying = true
        } catch {
            let playerDurationMilliseconds = recordingPlayback.map {
                Int(($0.duration * 1_000).rounded())
            } ?? -1
            let playerChannelCount = recordingPlayback?.numberOfChannels ?? -1
            let playerSampleRate = recordingPlayback.map {
                Int($0.format.sampleRate.rounded())
            } ?? -1
            stopRecordingPlayback()
            let failure: RecordingPlaybackFailure = error is RecordingPlaybackOperationError
                ? .playerUnavailable
                : .classify(error)
            recordingPlaybackError = failure
            let failureFields = [
                "RECORDING ASSET playback_failed",
                "record_id=\(asset.id.uuidString)",
                "session_id=\(asset.sessionID.uuidString)",
                "application_key=\(AppLogger.stableToken(asset.applicationKey ?? "__unknown__"))",
                "date=\(asset.localDateKey)",
                "reason=\(failure.logReason)",
                "stage=\(stage.rawValue)",
                "source=\(asset.source.rawValue)",
                "manifest_format_supported=\(asset.format == "m4a-aac")",
                "manifest_bytes=\(asset.byteCount)",
                "manifest_duration_ms=\(asset.durationMilliseconds)",
                "prepare_result=\(prepareResult.map { String($0) } ?? "not_attempted")",
                "player_duration_ms=\(playerDurationMilliseconds)",
                "player_channels=\(playerChannelCount)",
                "player_sample_rate_hz=\(playerSampleRate)",
                AppLogger.errorFields(error)
            ]
            AppLogger.shared.write(failureFields.joined(separator: " "))
            logRecordingPlaybackIntegrity(asset)
        }
    }

    private func logRecordingPlaybackIntegrity(_ asset: RecordingAssetManifest) {
        recordingPlaybackDiagnosticQueue.async { [weak self] in
            guard let self else { return }
            do {
                let diagnostics = try self.recordingAssetStore.integrityDiagnostics(for: asset)
                AppLogger.shared.write(
                    "RECORDING ASSET playback_integrity " +
                        "record_id=\(asset.id.uuidString) " +
                        "session_id=\(asset.sessionID.uuidString) " +
                        "actual_bytes=\(diagnostics.actualByteCount) " +
                        "byte_count_match=\(diagnostics.byteCountMatches) " +
                        "sha256_match=\(diagnostics.sha256Matches)"
                )
            } catch {
                AppLogger.shared.write(
                    "RECORDING ASSET playback_integrity_failed " +
                        "record_id=\(asset.id.uuidString) " +
                        "session_id=\(asset.sessionID.uuidString) " +
                        AppLogger.errorFields(error)
                )
            }
        }
    }

    func clearRecordingPlaybackError() {
        recordingPlaybackError = nil
    }

    func stopRecordingPlayback(reason: String = "user") {
        let hadPlayback = recordingPlayback != nil || recordingPlaybackAssetID != nil
        recordingPlayback?.stop()
        recordingPlayback = nil
        recordingPlaybackAssetID = nil
        isRecordingPlaybackPlaying = false
        if hadPlayback {
            AppLogger.shared.write(
                "RECORDING ASSET playback_stopped reason=\(reason)"
            )
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, player === self.recordingPlayback else { return }
            self.recordingPlayback = nil
            self.recordingPlaybackAssetID = nil
            self.isRecordingPlaybackPlaying = false
            AppLogger.shared.write(
                "RECORDING ASSET playback_finished success=\(flag)"
            )
        }
    }

    func exportRecording(_ asset: RecordingAssetManifest) {
        guard let sourceURL = try? recordingAssetStore.mediaURL(for: asset) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = LocalizedMessage(
            "statistics.recordings.export_filename", arguments: [asset.localDateKey]
        ).text(using: LocalizationStore(settings: settings))
        panel.allowedFileTypes = ["m4a"]
        panel.begin { response in
            guard response == .OK, let destinationURL = panel.url else { return }
            do {
                if FileManager.default.fileExists(atPath: destinationURL.path) {
                    try FileManager.default.trashItem(at: destinationURL, resultingItemURL: nil)
                }
                try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
            } catch {
                AppLogger.shared.write("RECORDING ASSET export_failed")
            }
        }
    }

    func deleteRecording(_ asset: RecordingAssetManifest) {
        stopRecordingPlayback(reason: "deleted")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            do {
                try self.recordingAssetStore.delete(id: asset.id)
                self.refreshRecordingAssets()
            } catch {
                AppLogger.shared.write("RECORDING ASSET delete_failed")
            }
        }
    }

    func deleteRecordingApplication(bundleIdentifier: String) {
        stopRecordingPlayback(reason: "application_deleted")
        let applicationKeys = Set(recordingAssets.lazy
            .filter { $0.bundleIdentifier == bundleIdentifier }
            .compactMap(\.applicationKey))
        guard !applicationKeys.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            for applicationKey in applicationKeys {
                do {
                    try self.recordingAssetStore.deleteApplication(
                        applicationKey: applicationKey
                    )
                } catch {
                    AppLogger.shared.write("RECORDING ASSET delete_application_failed")
                }
            }
            self.refreshRecordingAssets()
        }
    }

    func deleteAllRecordings() {
        stopRecordingPlayback(reason: "all_deleted")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            do {
                try self.recordingAssetStore.deleteAll()
                self.refreshRecordingAssets()
            } catch {
                AppLogger.shared.write("RECORDING ASSET delete_all_failed")
            }
        }
    }

    @discardableResult
    func copyTranscript(_ record: TranscriptRecord) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.writeObjects([record.originalTranscript as NSString])
    }

    func deleteTranscriptRecord(_ record: TranscriptRecord) {
        updateTranscriptArchive {
            try self.transcriptArchiveStore.deleteRecord(id: record.id)
        }
    }

    func deleteTranscriptRecordAndRecording(
        _ record: TranscriptRecord,
        recording: RecordingAssetManifest
    ) {
        deleteTranscriptRecord(record)
        deleteRecording(recording)
    }

    func deleteTranscriptApplication(bundleIdentifier: String) {
        let applicationKeys = Set(transcriptRecords.lazy
            .filter { $0.bundleIdentifier == bundleIdentifier }
            .map(\.applicationKey))
        guard !applicationKeys.isEmpty else { return }
        updateTranscriptArchive {
            for applicationKey in applicationKeys {
                do {
                    try self.transcriptArchiveStore.deleteApplication(
                        applicationKey: applicationKey
                    )
                } catch {
                    AppLogger.shared.write("TRANSCRIPT ARCHIVE delete_application_failed")
                }
            }
        }
    }

    func deleteAllTranscripts() {
        updateTranscriptArchive {
            try self.transcriptArchiveStore.deleteAll()
        }
    }

    static func shouldRecoverHIDAfterCompletedUpdate(
        completedUpdate: Bool,
        customMappingEnabled: Bool
    ) -> Bool {
        completedUpdate && customMappingEnabled
    }

    static func shouldReapplyHIDSettings(
        previousState: BluetoothBridgeState?,
        currentState: BluetoothBridgeState
    ) -> Bool {
        guard case .ready = currentState else { return false }
        guard let previousState else { return true }
        if case .ready = previousState { return false }
        return true
    }

    static func bluetoothVoiceStartFailure(
        mode: VoiceKeyMode,
        voiceFnTapModeEnabled: Bool = false,
        accessibilityGranted: Bool,
        isVoiceKeyNeutralized: Bool
    ) -> VoiceKeyPressFailure? {
        if mode == .function && !voiceFnTapModeEnabled { return nil }
        if voiceFnTapModeEnabled && !accessibilityGranted { return .injectDenied }
        return isVoiceKeyNeutralized ? nil : .notNeutralized
    }

    static func canFallbackVoiceKeyMode(
        isStreaming: Bool,
        allowVoiceKeyModeFallback: Bool
    ) -> Bool {
        !isStreaming && allowVoiceKeyModeFallback
    }

    static func voiceKeyCompatibilityWarning(
        remoteConnected: Bool,
        usesPrivateAdapter: Bool,
        customMappingEnabled: Bool,
        hidStatusKey: String,
        voiceShortcutStatusKey: String,
        karabinerRunning: Bool
    ) -> VoiceKeyCompatibilityWarning? {
        guard remoteConnected, !usesPrivateAdapter, customMappingEnabled else { return nil }

        let isExclusiveAccess = hidStatusKey == "button_mapping.error.exclusive_access" ||
            hidStatusKey == "button_mapping.error.exclusive_access.karabiner"
        if isExclusiveAccess {
            return hidStatusKey == "button_mapping.error.exclusive_access.karabiner" && karabinerRunning
                ? .karabiner
                : .otherInputTool
        }

        let isVoiceKeyMappingUnavailable = voiceShortcutStatusKey == "voice_button.status.waiting" ||
            hidStatusKey == "button_mapping.status.disconnected" ||
            hidStatusKey == "button_mapping.status.waiting_for_device"
        return isVoiceKeyMappingUnavailable && karabinerRunning ? .karabiner : nil
    }

    @discardableResult
    static func importConfiguration(
        from data: Data,
        into settings: AppSettings,
        isStreaming: Bool,
        releaseVoiceKey: () -> Bool
    ) throws -> Bool {
        let importedVoiceKeyConfiguration = try settings.voiceKeyConfigurationState(in: data)
        let changesVoiceKeyConfiguration =
            importedVoiceKeyConfiguration != settings.voiceKeyConfigurationState
        if changesVoiceKeyConfiguration {
            guard !isStreaming, releaseVoiceKey() else {
                throw AppConfigurationError.unsafeVoiceKeyChange
            }
        }
        try settings.importConfiguration(from: data)
        return changesVoiceKeyConfiguration
    }

    func recoverHIDAfterCompletedUpdate(delay: TimeInterval = 2) {
        guard started, settings.customMappingEnabled else { return }
        completedUpdateHIDRecoveryWorkItem?.cancel()
        stopHIDMonitors()
        AppLogger.shared.write("HID UPDATE RECOVERY scheduled delay_ms=\(Int(delay * 1_000))")
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.started, self.settings.customMappingEnabled else { return }
            self.completedUpdateHIDRecoveryWorkItem = nil
            self.applyHIDSettings()
            AppLogger.shared.write("HID UPDATE RECOVERY applied")
        }
        completedUpdateHIDRecoveryWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    func refreshHIDAfterPermissionChange() {
        let current = HIDPermissionSnapshot.current
#if SAYALL_PHONE_POINTER_EVENTS
        if current.accessibilityGranted {
            phonePointerInjector.retryPendingRelease(reason: "permission_restored")
        }
#endif
        guard HIDPermissionRecoveryPolicy.shouldReapplySettings(
            started: started,
            customMappingEnabled: settings.customMappingEnabled,
            voiceKeyMode: settings.voiceKeyMode,
            voiceFnTapModeEnabled: settings.voiceFnTapModeEnabled,
            softwareVoiceKeyHeld: voiceKeyLatch.isHeld,
            previous: appliedHIDPermissionSnapshot,
            current: current
        ) else { return }
        let previous = appliedHIDPermissionSnapshot
        AppLogger.shared.write(
            "HID PERMISSIONS changed " +
                "input=\(previous?.inputMonitoringGranted ?? false)->\(current.inputMonitoringGranted) " +
                "accessibility=\(previous?.accessibilityGranted ?? false)->\(current.accessibilityGranted) " +
                "recovery=apply_settings"
        )
        recordPublicDiagnosticEvent(
            component: "permission",
            action: "input_monitoring",
            phase: "observed",
            result: current.inputMonitoringGranted ? "granted" : "denied",
            reason: "status_changed",
            source: "app"
        )
        recordPublicDiagnosticEvent(
            component: "permission",
            action: "accessibility",
            phase: "observed",
            result: current.accessibilityGranted ? "granted" : "denied",
            reason: "status_changed",
            source: "app"
        )
        applyHIDSettings()
    }

    func reconnect() {
        guard started else { return }
        if bluetoothBridges.isEmpty && discoveryBluetoothBridge == nil {
            AppLogger.shared.write("BLE RECONNECT starting_missing_bridges")
            startBluetoothConnections()
            return
        }
        if let profile = settings.selectedRemoteProfile, !isRemoteConnected(profile.id),
           profile.bluetoothIdentifier != nil {
            connectRemoteProfile(profile.id)
        } else {
            refreshRemoteDiscovery()
        }
    }

    var remoteDiscoveryIsActive: Bool { discoveryBluetoothBridge?.isDiscoveringDevices == true }

    var bluetoothConnectionBlock: LocalizedMessage? {
        if let screenshotBluetoothConnectionBlock { return screenshotBluetoothConnectionBlock }
        guard let state = discoveryBluetoothBridge?.state,
              case .bluetoothUnavailable(let message) = state
        else { return nil }
        return message
    }

    func openBluetoothPrivacySettings() {
        if bluetoothConnectionBlock?.key == "bluetooth.status.off",
           let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(url)
        } else {
            openPrivacyPane("Privacy_Bluetooth")
        }
    }

    func findRemoteDevices() {
        guard started else { return }
        if discoveryBluetoothBridge == nil { startBluetoothDiscoveryIfNeeded(manual: true) }
        else { discoveryBluetoothBridge?.refreshDiscovery(manual: true) }
    }

    func connectRemoteProfile(_ profileID: UUID) {
        guard started, !isRemoteConnected(profileID),
              let profile = settings.remoteDeviceProfiles.first(where: { $0.id == profileID }) else { return }
        if profile.model.isAppleSiriRemote {
            if siriRemoteActivationNeeded { activateSiriRemoteFromCard() }
            else { openRemoteBluetoothSettings() }
            return
        }
        if profile.model.isChromecastRemote {
            openRemoteBluetoothSettings()
            return
        }
        guard bluetoothConnectionBlock == nil, let identifier = profile.bluetoothIdentifier else { return }
        connectBluetoothIdentifier(identifier, manual: true)
    }

    func cancelRemoteConnection(_ profileID: UUID) {
        guard let profile = settings.remoteDeviceProfiles.first(where: { $0.id == profileID }),
              let identifier = profile.bluetoothIdentifier else { return }
        bluetoothBridges[identifier]?.cancelRecovery()
    }

    func canConnectRemoteProfile(_ profileID: UUID) -> Bool {
        if settings.remoteDeviceProfiles.first(where: { $0.id == profileID })?.model.usesPrivateAdapter == true { return true }
        guard bluetoothConnectionBlock == nil else { return false }
        guard let identifier = settings.remoteDeviceProfiles.first(where: { $0.id == profileID })?.bluetoothIdentifier,
              let availableAt = bluetoothBridges[identifier]?.manualRecoveryAvailableAt
        else { return true }
        return ProcessInfo.processInfo.systemUptime >= availableAt
    }

    func cancelRemoteDiscovery() { discoveryBluetoothBridge?.cancelDiscovery() }

    func recheckRemoteInput() {
        guard started, !isStreaming else { return }
        AppLogger.shared.write("HID USER_RECHECK requested")
        applyHIDSettings()
        refreshVoiceKeyCompatibilityWarning()
    }

    func refreshVoiceKeyCompatibilityWarning() {
        let warning = Self.voiceKeyCompatibilityWarning(
            remoteConnected: isConnected,
            usesPrivateAdapter: settings.selectedRemoteProfile?.model.usesPrivateAdapter == true,
            customMappingEnabled: settings.customMappingEnabled,
            hidStatusKey: hidStatus.key,
            voiceShortcutStatusKey: voiceShortcutStatus.key,
            karabinerRunning: HIDRemoteMonitor.isKarabinerElementsRunning()
        )
        guard warning != voiceKeyCompatibilityWarning else { return }
        voiceKeyCompatibilityWarning = warning
        let reason: String
        switch warning {
        case .karabiner: reason = "karabiner"
        case .otherInputTool: reason = "other_input_tool"
        case nil: reason = "none"
        }
        AppLogger.shared.write(
            "HID VOICE_KEY_COMPATIBILITY state=\(warning == nil ? "clear" : "warning") reason=\(reason)"
        )
    }

    private func recoverBluetoothVoiceLink(
        reason: String,
        trigger: RemoteConnectionRecoveryTrigger = .automatic
    ) {
        let targets = Array(bluetoothBridges.values)
        AppLogger.shared.write(
            "BLE RECOVERY phase=begin trigger=\(reason) recovery_trigger=\(trigger.rawValue) " +
                "target_bridges=\(targets.count) " +
                "configured_bridges=\(bluetoothBridges.count) " +
                "discovery=\(discoveryBluetoothBridge != nil) " +
                "ready_bridges=\(readyBluetoothBridgeCount)"
        )
        if targets.isEmpty, discoveryBluetoothBridge == nil {
            startBluetoothConnections()
            AppLogger.shared.write(
                "BLE RECOVERY phase=begin trigger=\(reason) cause=started_missing_bridges"
            )
            return
        }
        targets.forEach { $0.recoverVoiceLink(reason: reason, trigger: trigger) }
        if trigger != .systemWake {
            discoveryBluetoothBridge?.recoverVoiceLink(reason: reason, trigger: trigger)
        }
    }

    /// A screen wake is user presence, not a connection failure. Recover the
    /// selected remote's voice link before the first voice-key press can be
    /// spent on reconnecting. This bypasses the automatic failure budget and
    /// the dark-wake failure latch inside the bridge.
    private func recoverSelectedBluetoothVoiceLinkAfterUserWake() {
        guard let profile = settings.selectedRemoteProfile,
              !profile.model.usesPrivateAdapter,
              let identifier = profile.bluetoothIdentifier
        else {
            AppLogger.shared.write(
                "SYSTEM AUDIO user_wake_voice_link recovery skipped reason=no_bluetooth_target"
            )
            return
        }
        AppLogger.shared.write(
            "SYSTEM AUDIO user_wake_voice_link recovery requested " +
                "selected_ready=\(isRemoteConnected(profile.id)) " +
                "ready_bridges=\(readyBluetoothBridgeCount) " +
                "configured_bridges=\(bluetoothBridges.count)"
        )
        connectBluetoothIdentifier(identifier, manual: false, recoveryTrigger: .screenWake)
    }

    /// A voice-key press is explicit user intent. When the selected remote's
    /// voice link is down, spend one assisted attempt instead of silently
    /// ignoring the key. The HID event itself is never consumed here.
    private func handleHIDVoiceUsageDown(profileID: UUID?) {
        MainActor.assumeIsolated {
            functionPanel.close(reason: "voice_key")
            membershipFeature.closeRemoteModes(reason: "voice_key")
        }
        guard started,
              let profileID,
              profileID == settings.selectedRemoteProfileID
        else { return }
        guard !bluetoothVoiceActive, !isStreaming, !isPlayingTestTone else { return }
        guard !isRemoteConnected(profileID) else { return }
        guard let bridge = selectedBluetoothBridge else {
            AppLogger.shared.write(
                "VOICE KEY reconnect_skipped reason=no_bluetooth_link source=hid_voice_usage"
            )
            return
        }
        if bridge.isConnectionBusy {
            AppLogger.shared.write(
                "VOICE KEY reconnect_skipped reason=already_recovering source=hid_voice_usage"
            )
            return
        }
        AppLogger.shared.write(
            "VOICE KEY reconnect_requested reason=voice_link_down source=hid_voice_usage"
        )
        if !bridge.reconnectNow(trigger: .voiceKey) {
            AppLogger.shared.write(
                "VOICE KEY reconnect_skipped reason=recovery_rejected source=hid_voice_usage"
            )
        }
    }

    private func setBluetoothSystemSuspended(_ suspended: Bool, reason: String) {
        bluetoothBridges.values.forEach {
            $0.setSystemSuspended(suspended, reason: reason)
        }
        discoveryBluetoothBridge?.setSystemSuspended(suspended, reason: reason)
    }

    private func resumeBluetoothConnectionCyclesIfNeeded(reason: String) {
        bluetoothBridges.values.forEach {
            $0.resumeConnectionCycleIfNeeded(reason: reason)
        }
        discoveryBluetoothBridge?.resumeConnectionCycleIfNeeded(reason: reason)
    }

    func refreshRemoteDiscovery() {
        guard started else { return }
        if hasBusyBluetoothTarget {
            discoveryBluetoothBridge?.cancelAutomaticDiscovery()
            return
        }
        if discoveryBluetoothBridge == nil {
            startBluetoothDiscoveryIfNeeded()
        } else {
            discoveryBluetoothBridge?.refreshDiscovery()
        }
    }

    func enablePhoneRemoteConnection() {
        // 会员门禁要先判：手机与手表这条连接是要会员的（和小程序路径一致）。
        // 之前这里被挡住时只是静默返回——不写状态、不记日志，界面继续显示一张
        // 永远扫不上的二维码，用户既不知道为什么连不上，也没有下一步可走。
        guard membershipFeature.canStartCompanionConnection else {
            phoneRemoteState = .membershipRequired
            AppLogger.shared.write("PHONE REMOTE blocked_by_membership")
            armPhoneRemoteMembershipRetry()
            return
        }
        guard started, !isPhoneRemoteConnectionEnabled else { return }
        cancelPhoneRemoteMembershipRetry()
        phoneRemoteState = .idle
        isPhoneRemoteConnectionEnabled = true
        updateNearbyRemoteLifecycle(reason: "enabled_by_user")
        AppLogger.shared.write("PHONE REMOTE enabled_by_user")
    }

    func disablePhoneRemoteConnection() {
        // 截图夹具只展示等待态，不启动真实监听；会员适配器的异步回调不能把它清掉。
        guard !screenshotForcesPhoneRemoteConnectionWaiting else { return }
        // 取消要放在 guard 前面：门禁态下 `isPhoneRemoteConnectionEnabled` 是 false，
        // 被 guard 挡住就漏掉了一次性监听，它会在用户已经离开这条路径后还挂着。
        cancelPhoneRemoteMembershipRetry()
        guard isPhoneRemoteConnectionEnabled else { return }
        isPhoneRemoteConnectionEnabled = false
        isPhoneRemoteConnected = false
        isWatchRemoteConnected = false
        phoneRemoteState = .idle
        cancelPhoneApproval()
        updateNearbyRemoteLifecycle(reason: "disabled_by_user")
        AppLogger.shared.write("PHONE REMOTE disabled_by_user")
    }

    private func updateNearbyRemoteLifecycle(reason: String) {
        let hasNearbyVoice = activeMobileVoiceSource == .nearbyPhone ||
            activeMobileVoiceSource == .nearbyWatch ||
            pendingMobileVoiceStartSource == .nearbyPhone ||
            pendingMobileVoiceStartSource == .nearbyWatch
        nearbyRemoteLifecycle.update(
            enabled: started && isPhoneRemoteConnectionEnabled,
            hasActiveVoice: hasNearbyVoice,
            reason: reason
        )
    }

#if SAYALL_PHONE_POINTER_EVENTS
    /// 手机指针事件在指针串行队列上到达；光圈只能回主线程更新。
    private func updatePhonePointerFeedback(
        for event: PhonePointerEvent,
        result: PhonePointerEventResult
    ) {
        guard result == .applied else {
            hidePhonePointerFeedback(reason: "pointer_unavailable")
            return
        }
        switch event {
        case let .move(dx, dy):
            let speed = min(72, max(2, hypot(dx, dy)))
            let isPressed = phonePointerInjector.isPressed
            DispatchQueue.main.async { [weak self] in
                self?.siriRemoteCursorFeedback.showPhonePointer(
                    speed: speed,
                    isPressed: isPressed
                )
            }
        case .button(.left, .press):
            DispatchQueue.main.async { [weak self] in
                self?.siriRemoteCursorFeedback.showPhonePointer(
                    speed: 2,
                    isPressed: true
                )
            }
        case .button(.left, .release):
            hidePhonePointerFeedback(reason: "pointer_release")
#if SAYALL_PHONE_TRACKPAD_SWIPES
        case .scroll, .swipe:
            break
#else
        case .scroll:
            break
#endif
        }
    }

    private func hidePhonePointerFeedback(reason: String) {
        DispatchQueue.main.async { [weak self] in
            self?.siriRemoteCursorFeedback.hidePhonePointer(reason: reason)
        }
    }

    private func releasePhonePointer(reason: String) {
        phonePointerInjector.releaseAll(reason: reason)
        hidePhonePointerFeedback(reason: reason)
    }
#endif

    private func deliverNearbyRemoteEvent(
        onIgnored: @escaping () -> Void = {},
        _ action: @escaping (BridgeAppModel) -> Void
    ) {
        nearbyRemoteLifecycle.deliver(onIgnored: onIgnored) { [weak self] in
            guard let self else {
                onIgnored()
                return
            }
            action(self)
        }
    }

    /// 门禁挡住时挂一个「只等一次放开」的监听：权益一变真就自动重试连接，随即断开。
    ///
    /// 不做常驻监听——被挡住是少数情况，没必要让每个 App 生命周期都挂着一条订阅。
    /// 权益此刻已经放开时不挂：`first(where:)` 会立刻命中当前值，重试若再被拒绝
    /// （例如服务端仍判 plusRequired）就会重新挂上再重试一次，形成死循环。
    private func armPhoneRemoteMembershipRetry() {
        guard phoneMembershipRetryCancellable == nil,
              !membershipFeature.canUseCompanionConnections else { return }
        phoneMembershipRetryCancellable = membershipFeature.$canUseCompanionConnections
            .removeDuplicates()
            .first(where: { $0 })
            .sink { [weak self] _ in
                guard let self else { return }
                self.phoneMembershipRetryCancellable = nil
                AppLogger.shared.write("PHONE REMOTE membership_granted_auto_retry")
                self.enablePhoneRemoteConnection()
            }
    }

    private func cancelPhoneRemoteMembershipRetry() {
        phoneMembershipRetryCancellable?.cancel()
        phoneMembershipRetryCancellable = nil
    }

    /// 门禁态下是否真的挂着那条一次性监听（`disable` 后必须回到 `false`）。
    var isPhoneMembershipRetryArmed: Bool {
        phoneMembershipRetryCancellable != nil
    }

    func togglePhoneRemoteConnection() {
        if isPhoneRemoteConnectionEnabled {
            disablePhoneRemoteConnection()
        } else {
            enablePhoneRemoteConnection()
        }
    }

    var isWatchRemoteConnectionEnabled: Bool {
        isPhoneRemoteConnectionEnabled
    }

    func enableWatchRemoteConnection() {
        enablePhoneRemoteConnection()
    }

    func toggleWatchRemoteConnection() {
        togglePhoneRemoteConnection()
    }

    func enableWebRemoteConnection() {
        resetWebRemoteAutoRecovery()
        beginWebRemoteConnection(auto: false)
    }

    func webRemoteSessionDidOpen() {
        webRemoteAutoRecovery.openDialog()
        guard webRemoteSessionActive else { return }
        if case .waitingForPhone = webRemoteState {
            scheduleWebRemoteAutoRenewIfNeeded(for: webRemoteState)
        }
    }

    func webRemoteSessionDidClose() {
        guard webRemoteSessionActive else {
            resetWebRemoteAutoRecovery()
            return
        }
        if webRemoteStartInFlightGeneration == webRemoteSessionGeneration {
            webRemoteSessionGeneration &+= 1
            webRemoteStartInFlightGeneration = nil
            webRemoteClientStartedGeneration = nil
            webRemoteSessionActive = false
            webRemoteSessionIdempotencyKey = nil
            cancelWebRemoteMembershipRetry()
            webRemoteClient.stop()
            webRemoteState = .disabled
            resetWebRemoteAutoRecovery()
            webRemoteAutoRecovery.closeDialog()
            AppLogger.shared.write(
                "WEB REMOTE SESSION phase=cancelled result=cancelled reason=dialog_closed"
            )
            return
        }
        let hadScheduledRetry = webRemoteAutoRecoveryWorkItem != nil
        let pendingDetail = webRemotePendingAutoRetryDetail
        cancelWebRemoteAutoRecoveryWork()
        if hadScheduledRetry, case .connecting = webRemoteState, let pendingDetail {
            webRemoteState = .failed(pendingDetail)
        }
        webRemotePendingAutoRetryDetail = nil
        webRemoteAutoRecovery.closeDialog()
    }

    #if DEBUG
    func _testConfigureWebRemoteAutoRecovery(
        state: WebRemoteSessionState,
        active: Bool
    ) {
        webRemoteState = state
        webRemoteSessionActive = active
    }

    func _testSetStarted(_ value: Bool) {
        started = value
    }

    var _testWebRemoteAutoRecoveryWorkScheduled: Bool {
        webRemoteAutoRecoveryWorkItem != nil
    }

    var _testWebRemoteAutoRecoveryRemaining: Int {
        webRemoteAutoRecovery.remainingAutomaticRetries
    }

    var _testWebRemoteAutoRecoveryPaused: Bool {
        webRemoteAutoRecovery.isPaused
    }

    var _testWebRemoteClientStartedGeneration: UInt64? {
        webRemoteClientStartedGeneration
    }
    #endif

    private func beginWebRemoteConnection(auto: Bool) {
        guard started else { return }
        guard membershipFeature.canStartCompanionConnection else {
            webRemoteSessionActive = false
            webRemoteClientStartedGeneration = nil
            cancelWebRemoteAutoRecoveryWork()
            webRemoteState = .membershipRequired
            armWebRemoteMembershipRetry()
            return
        }
        cancelWebRemoteMembershipRetry()
        if auto {
            // 自动续期必须创建新会话，不能复用旧二维码的幂等键。
            webRemoteSessionIdempotencyKey = nil
        } else {
            switch webRemoteState {
            case .failed:
                webRemoteSessionIdempotencyKey = nil
            case let .waitingForPhone(_, _, expiresAt),
                 let .plusRequired(_, _, expiresAt):
                if let expiresAt, expiresAt <= Date() {
                    webRemoteSessionIdempotencyKey = nil
                }
            default:
                break
            }
        }
        cancelWebRemoteAutoRecoveryWork()
        webRemotePendingAutoRetryDetail = nil
        webRemoteSessionActive = true
        webRemoteClientStartedGeneration = nil
        webRemoteSessionGeneration &+= 1
        webRemoteSessionOperationCounter &+= 1
        let generation = webRemoteSessionGeneration
        let operationID = "web_remote_\(webRemoteSessionOperationCounter)"
        webRemoteStartInFlightGeneration = generation
        lastRemoteSessionError = nil
        webRemoteState = .connecting
        AppLogger.shared.write(
            "WEB REMOTE SESSION operation_id=\(operationID) " +
                "phase=requested result=unknown"
        )
        Task { @MainActor [weak self] in
            await self?.startWebRemoteConnection(
                generation: generation,
                operationID: operationID,
                auto: auto
            )
        }
    }

    func disableWebRemoteConnection() {
        webRemoteSessionActive = false
        webRemoteClientStartedGeneration = nil
        resetWebRemoteAutoRecovery()
        cancelWebRemoteMembershipRetry()
        webRemoteSessionGeneration &+= 1
        webRemoteSessionIdempotencyKey = nil
        webRemoteClient.stop()
        AppLogger.shared.write(
            "WEB REMOTE SESSION phase=cancelled result=cancelled " +
                "reason=cancelled_by_user"
        )
    }

    private func cancelWebRemoteAutoRecoveryWork() {
        webRemoteAutoRecoveryWorkItem?.cancel()
        webRemoteAutoRecoveryWorkItem = nil
    }

    private func resetWebRemoteAutoRecovery() {
        cancelWebRemoteAutoRecoveryWork()
        webRemotePendingAutoRetryDetail = nil
        webRemoteAutoRecovery.reset()
    }

    private func handleWebRemoteStateChange(_ state: WebRemoteSessionState) {
        let previousState = webRemoteState
        guard webRemoteSessionActive else {
            if case .disabled = state {
                resetWebRemoteAutoRecovery()
                webRemoteState = .disabled
            }
            return
        }
        let clientMatches = webRemoteClientStartedGeneration == webRemoteSessionGeneration
        switch state {
        case .waitingForPhone:
            guard clientMatches else { return }
            cancelWebRemoteAutoRecoveryWork()
            webRemoteState = state
            scheduleWebRemoteAutoRenewIfNeeded(for: state)
        case .awaitingApproval, .connected:
            resetWebRemoteAutoRecovery()
            webRemoteClientStartedGeneration = webRemoteSessionGeneration
            webRemoteState = state
        case .disabled:
            return
        case .unavailable, .membershipRequired, .plusRequired:
            webRemoteSessionActive = false
            webRemoteClientStartedGeneration = nil
            resetWebRemoteAutoRecovery()
            webRemoteState = state
        case .connecting:
            guard clientMatches else { return }
            cancelWebRemoteAutoRecoveryWork()
            webRemoteState = state
        case let .failed(detail):
            guard clientMatches else { return }
            handleWebRemoteFailure(
                detail: detail,
                shouldRetry: WebRemoteAutoRecoveryPolicy.shouldRetryRelayFailure(
                    previousState: previousState
                )
            )
        }
    }

    private func handleWebRemoteFailure(detail: String, shouldRetry: Bool) {
        if shouldRetry, webRemoteAutoRecovery.canAutomaticallyRecover {
            scheduleWebRemoteAutoRetry(afterFailure: detail)
            return
        }
        cancelWebRemoteAutoRecoveryWork()
        webRemotePendingAutoRetryDetail = nil
        webRemoteState = .failed(detail)
    }

    private func scheduleWebRemoteAutoRenewIfNeeded(for state: WebRemoteSessionState) {
        guard webRemoteAutoRecovery.canAutomaticallyRecover,
              let delay = WebRemoteAutoRecoveryPolicy.renewalDelay(for: state)
        else { return }
        let generation = webRemoteSessionGeneration
        webRemotePendingAutoRetryDetail = nil
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.started,
                  self.webRemoteSessionGeneration == generation,
                  case .waitingForPhone = self.webRemoteState,
                  self.webRemoteAutoRecovery.canAutomaticallyRecover,
                  self.webRemoteAutoRecovery.consumeAutomaticRetry()
            else { return }
            self.webRemoteAutoRecoveryWorkItem = nil
            AppLogger.shared.write(
                "WEB REMOTE SESSION phase=retried result=unknown " +
                    "reason=qr_expiring attempt=\(self.webRemoteAutoRecovery.automaticRetryCount)"
            )
            self.beginWebRemoteConnection(auto: true)
        }
        webRemoteAutoRecoveryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func scheduleWebRemoteAutoRetry(afterFailure detail: String) {
        cancelWebRemoteAutoRecoveryWork()
        let generation = webRemoteSessionGeneration
        webRemotePendingAutoRetryDetail = detail
        webRemoteState = .connecting
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.started,
                  self.webRemoteSessionGeneration == generation,
                  case .connecting = self.webRemoteState,
                  self.webRemoteAutoRecovery.canAutomaticallyRecover
            else { return }
            guard self.webRemoteAutoRecovery.consumeAutomaticRetry() else {
                self.webRemoteAutoRecoveryWorkItem = nil
                self.webRemotePendingAutoRetryDetail = nil
                self.webRemoteState = .failed(detail)
                return
            }
            self.webRemoteAutoRecoveryWorkItem = nil
            self.webRemotePendingAutoRetryDetail = nil
            AppLogger.shared.write(
                "WEB REMOTE SESSION phase=retried result=unknown " +
                    "reason=transient_failure attempt=\(self.webRemoteAutoRecovery.automaticRetryCount)"
            )
            self.beginWebRemoteConnection(auto: true)
        }
        webRemoteAutoRecoveryWorkItem = work
        AppLogger.shared.write(
            "WEB REMOTE SESSION phase=retrying result=unknown " +
                "reason=transient_failure remaining=\(webRemoteAutoRecovery.remainingAutomaticRetries)"
        )
        DispatchQueue.main.asyncAfter(
            deadline: .now() + WebRemoteAutoRecoveryPolicy.retryDelay,
            execute: work
        )
    }

    /// 小程序路径的一次性监听：被会员挡住时挂上，权益放开就自动重新申请会话。
    ///
    /// 与手机路径同一做法与同一理由：不常驻、只在需要时挂、命中即断；权益此刻
    /// 已经放开时不挂，避免 `first(where:)` 立刻命中当前值造成反复重试。
    private func armWebRemoteMembershipRetry() {
        guard webMembershipRetryCancellable == nil,
              !membershipFeature.canUseCompanionConnections else { return }
        webMembershipRetryCancellable = membershipFeature.$canUseCompanionConnections
            .removeDuplicates()
            .first(where: { $0 })
            .sink { [weak self] _ in
                guard let self else { return }
                self.webMembershipRetryCancellable = nil
                AppLogger.shared.write(
                    "WEB REMOTE SESSION phase=retried result=unknown " +
                        "reason=membership_granted_auto_retry"
                )
                self.enableWebRemoteConnection()
            }
    }

    private func cancelWebRemoteMembershipRetry() {
        webMembershipRetryCancellable?.cancel()
        webMembershipRetryCancellable = nil
    }

    /// 门禁态下是否挂着那条一次性监听（`disable` 后必须回到 `false`）。
    var isWebMembershipRetryArmed: Bool {
        webMembershipRetryCancellable != nil
    }

    @MainActor
    private func startWebRemoteConnection(
        generation: UInt64,
        operationID: String,
        auto: Bool
    ) async {
        defer {
            if webRemoteStartInFlightGeneration == generation {
                webRemoteStartInFlightGeneration = nil
            }
        }
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String

        if isWebRemoteMembershipBypassEnabled,
           let relayURL = WebRemoteConfiguration.relayURL(),
           Self.isLoopbackRelayURL(relayURL)
        {
            do {
                let idempotencyKey = webRemoteSessionIdempotencyKey
                    ?? UUID().uuidString.lowercased()
                webRemoteSessionIdempotencyKey = idempotencyKey
                let relayAuthorization = try await localTestWebRemoteAuthorization(
                    relayURL: relayURL,
                    idempotencyKey: idempotencyKey
                )
                guard generation == webRemoteSessionGeneration else { return }
                guard WebRemoteAutoRecoveryPolicy.canCompleteAutomaticStart(
                    auto: auto,
                    state: webRemoteState
                ) else {
                    // 旧会话已被用户扫码激活：继续把它作为当前连接，后续失败回调仍要可见。
                    webRemoteClientStartedGeneration = generation
                    AppLogger.shared.write(
                        "WEB REMOTE SESSION operation_id=\(operationID) " +
                            "phase=cancelled result=cancelled reason=session_activated_during_auto_retry"
                    )
                    return
                }
                webRemoteClientStartedGeneration = generation
                webRemoteClient.start(
                    authorization: relayAuthorization,
                    macName: Host.current().localizedName ?? "Mac",
                    appVersion: version,
                    buttonTitles: remoteButtonTitles
                )
                AppLogger.shared.write(
                    "WEB REMOTE SESSION operation_id=\(operationID) " +
                        "phase=authorized result=accepted relay_mode=cloudflare_v1 " +
                        "membership_check=bypassed"
                )
            } catch {
                guard generation == webRemoteSessionGeneration else { return }
                handleWebRemoteFailure(
                    detail: webRemoteFailureMessage(.invalidResponse),
                    shouldRetry: WebRemoteAutoRecoveryPolicy.shouldRetryFailure(
                        previousState: webRemoteState,
                        failureIsTransient: true
                    )
                )
                AppLogger.shared.write(
                    "WEB REMOTE SESSION operation_id=\(operationID) " +
                        "phase=failed result=failed reason=local_test_session_unavailable"
                )
            }
            return
        }

        if membershipFeature.supportsRemoteSessionAuthorization {
            do {
                let idempotencyKey = webRemoteSessionIdempotencyKey
                    ?? UUID().uuidString.lowercased()
                webRemoteSessionIdempotencyKey = idempotencyKey
                let authorization = try await membershipFeature
                    .createRemoteSessionAuthorization(
                        idempotencyKey: idempotencyKey,
                        clientContractVersion: 1,
                        testMembershipBypass: isWebRemoteMembershipBypassEnabled
                    )
                guard generation == webRemoteSessionGeneration else {
                    AppLogger.shared.write(
                        "WEB REMOTE SESSION operation_id=\(operationID) " +
                            "phase=cancelled result=cancelled reason=stale_generation"
                    )
                    return
                }
                guard WebRemoteAutoRecoveryPolicy.canCompleteAutomaticStart(
                    auto: auto,
                    state: webRemoteState
                ) else {
                    // 旧会话已被用户扫码激活：继续把它作为当前连接，后续失败回调仍要可见。
                    webRemoteClientStartedGeneration = generation
                    AppLogger.shared.write(
                        "WEB REMOTE SESSION operation_id=\(operationID) " +
                            "phase=cancelled result=cancelled reason=session_activated_during_auto_retry"
                    )
                    return
                }
                guard let sessionID = authorization.sessionID,
                      let joinURL = authorization.joinURL,
                      let pairingCode = authorization.pairingCode
                else {
                    throw HostRemoteSessionFailure.invalidResponse
                }
                if authorization.access == .plusRequired {
                    webRemoteSessionActive = false
                    webRemoteClientStartedGeneration = nil
                    resetWebRemoteAutoRecovery()
                    webRemoteState = .membershipRequired
                    AppLogger.shared.write(
                        "WEB REMOTE SESSION operation_id=\(operationID) " +
                            "phase=previewed result=rejected reason=plus_required " +
                            "relay_mode=cloudflare_v1"
                    )
                    return
                }
                guard let creatorToken = authorization.creatorToken else {
                    throw HostRemoteSessionFailure.invalidResponse
                }
                let relayAuthorization = WebRemoteSessionAuthorization.cloudflareV1(
                    webSocketURL: authorization.webSocketURL,
                    sessionID: sessionID,
                    creatorToken: creatorToken,
                    joinURL: joinURL,
                    pairingCode: pairingCode,
                    expiresAt: authorization.expiresAt
                )
                webRemoteClientStartedGeneration = generation
                webRemoteClient.start(
                    authorization: relayAuthorization,
                    macName: Host.current().localizedName ?? "Mac",
                    appVersion: version,
                    buttonTitles: remoteButtonTitles
                )
                AppLogger.shared.write(
                    "WEB REMOTE SESSION operation_id=\(operationID) " +
                        "phase=authorized result=accepted relay_mode=cloudflare_v1 " +
                        "membership_check=\(isWebRemoteMembershipBypassEnabled ? "bypassed" : "required")"
                )
                return
            } catch let error as HostRemoteSessionError {
                guard generation == webRemoteSessionGeneration else { return }
                recordRemoteSessionFailure(error, operationID: operationID)
                return
            } catch let failure as HostRemoteSessionFailure {
                guard generation == webRemoteSessionGeneration else { return }
                recordRemoteSessionFailure(HostRemoteSessionError(failure: failure), operationID: operationID)
                return
            } catch {
                guard generation == webRemoteSessionGeneration else { return }
                recordRemoteSessionFailure(HostRemoteSessionError(failure: .invalidResponse), operationID: operationID)
                return
            }
        }

        guard generation == webRemoteSessionGeneration else { return }
        webRemoteSessionActive = false
        webRemoteClientStartedGeneration = nil
        resetWebRemoteAutoRecovery()
        webRemoteState = .unavailable
        AppLogger.shared.write(
            "WEB REMOTE SESSION operation_id=\(operationID) " +
                "phase=failed result=failed reason=membership_component_unavailable"
        )
    }

    private func recordRemoteSessionFailure(_ error: HostRemoteSessionError, operationID: String) {
        lastRemoteSessionError = error
        if error.failure == .signInRequired || error.failure == .plusRequired {
            webRemoteSessionActive = false
            webRemoteClientStartedGeneration = nil
            resetWebRemoteAutoRecovery()
            webRemoteState = .membershipRequired
            armWebRemoteMembershipRetry()
        } else {
            handleWebRemoteFailure(
                detail: webRemoteFailureMessage(error.failure),
                shouldRetry: WebRemoteAutoRecoveryPolicy.shouldRetryFailure(
                    previousState: webRemoteState,
                    failureIsTransient: WebRemoteAutoRecoveryPolicy.isTransient(error.failure)
                )
            )
        }
        AppLogger.shared.write(
            "WEB REMOTE SESSION operation_id=\(operationID) " +
                "phase=failed result=failed reason=\(webRemoteFailureReason(error.failure)) " +
                error.diagnosticFields
        )
    }

    private(set) var lastRemoteSessionError: HostRemoteSessionError?

    var webRemoteServiceEnvironment: String {
        membershipFeature.serviceEnvironmentForDiagnostics
    }

    var isWebRemoteMembershipBypassEnabled: Bool {
        membershipFeature.remoteSessionMembershipBypassEnabled
    }

    // 兼容现有固定镜像的旧 UI 合同；不显示或恢复独立免检开关。
    var isWebRemoteMembershipBypassAvailable: Bool { false }
    func setWebRemoteMembershipBypassEnabled(_ enabled: Bool) {}

    private static func isLoopbackRelayURL(_ url: URL) -> Bool {
        guard url.scheme == "ws", let host = url.host?.lowercased() else { return false }
        return host == "127.0.0.1" || host == "localhost" || host == "::1"
    }

    private func localTestWebRemoteAuthorization(
        relayURL: URL,
        idempotencyKey: String
    ) async throws -> WebRemoteSessionAuthorization {
        guard var components = URLComponents(url: relayURL, resolvingAgainstBaseURL: false),
              Self.isLoopbackRelayURL(relayURL)
        else { throw HostRemoteSessionFailure.invalidResponse }
        components.scheme = relayURL.scheme == "wss" ? "https" : "http"
        components.path = "/__local-test/remote-session"
        components.query = nil
        components.fragment = nil
        guard let endpoint = components.url else {
            throw HostRemoteSessionFailure.invalidResponse
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 201
        else { throw HostRemoteSessionFailure.invalidResponse }
        let payload = try JSONDecoder().decode(LocalTestRemoteSessionResponse.self, from: data)
        guard payload.relayMode == "cloudflare_v1",
              let webSocketURL = URL(string: payload.webSocketURL),
              let joinURL = URL(string: payload.joinURL),
              Self.isLoopbackRelayURL(webSocketURL),
              webSocketURL.host?.lowercased() == relayURL.host?.lowercased(),
              webSocketURL.port == relayURL.port,
              payload.sessionID.count == 22,
              payload.creatorToken.count == 43,
              payload.pairingCode.count == 4
        else { throw HostRemoteSessionFailure.invalidResponse }
        return .cloudflareV1(
            webSocketURL: webSocketURL,
            sessionID: payload.sessionID,
            creatorToken: payload.creatorToken,
            joinURL: joinURL,
            pairingCode: payload.pairingCode,
            expiresAt: Self.webRemoteISO8601Date(payload.expiresAt)
        )
    }

    private static func webRemoteISO8601Date(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value)
    }

    private func webRemoteFailureMessage(
        _ failure: HostRemoteSessionFailure
    ) -> String {
        let key: String
        switch failure {
        case .signInRequired:
            key = "connection.web.failure.sign_in_required"
        case .deviceBindingRequired:
            key = "connection.web.failure.device_binding_required"
        case .plusRequired:
            key = "connection.web.failure.plus_required"
        case .upgradeRequired:
            key = "connection.web.failure.upgrade_required"
        case .unavailable:
            key = "connection.web.failure.unavailable"
        case .networkUnavailable:
            key = "connection.web.failure.network_unavailable"
        case .invalidResponse:
            key = "connection.web.failure.invalid_response"
        }
        return LocalizedMessage(key).text(
            using: LocalizationStore(
                settings: settings,
                resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
            )
        )
    }

    private func webRemoteFailureReason(
        _ failure: HostRemoteSessionFailure
    ) -> String {
        switch failure {
        case .signInRequired: return "sign_in_required"
        case .deviceBindingRequired: return "device_binding_required"
        case .plusRequired: return "plus_required"
        case .upgradeRequired: return "upgrade_required"
        case .unavailable: return "remote_session_unavailable"
        case .networkUnavailable: return "network_unavailable"
        case .invalidResponse: return "invalid_response"
        }
    }

    /// 把每个键的**生效动作**同步给手机遥控器。
    ///
    /// 手机端只显示宿主下发的标题，没有内置名兜底；因此这里不能只发「与出厂默认不同的
    /// 差集」——TV、菜单这类默认动作不可自解释的键会变成空白，用户无从知道它们做什么。
    /// 唯一不下发的是真正没有动作（`.disabled`）的键，避免把「未设置」渲染成一个动作名。
    ///
    /// Watch 是例外：它走 BLE 通知且不分片，装不下 12 个默认标题，也不渲染标题，
    /// 所以单独发「只含自定义键」的小字典。口径见 `PhoneRemoteButtonTitlePolicy`。
    func updatePhoneRemoteButtonTitles(
        bindings: [RemoteButton: ButtonAction],
        shortcuts: [RemoteButton: CustomKeyboardShortcut],
        applicationProfileIDs: [RemoteButton: UUID] = [:],
        customApplicationProfiles: [CustomApplicationProfile] = [],
        localization: LocalizationStore
    ) {
        var titles: [String: String] = [:]
        var watchTitles: [String: String] = [:]
        for button in RemoteButton.allCases {
            let action = bindings[button] ?? .disabled
            let buttonProfileTitle = macroFeature.activeButtonProfileTitle(
                remoteProfileID: settings.selectedRemoteProfileID,
                button: button.rawValue,
                trigger: ButtonTrigger.singleClick.rawValue
            )
            let hasProfileTitle = buttonProfileTitle != nil
            let fullTitle: String
            if let buttonProfileTitle {
                fullTitle = buttonProfileTitle
            } else if action == .customShortcut {
                fullTitle = shortcuts[button]?.displayName(using: localization)
                    ?? action.displayName(using: localization)
            } else if action == .openCustomApplication,
                      let profileID = applicationProfileIDs[button],
                      let profile = customApplicationProfiles.first(where: { $0.id == profileID })
            {
                fullTitle = profile.displayName
            } else {
                fullTitle = action.displayName(using: localization)
            }
            let title = String(fullTitle.prefix(10))
            guard PhoneRemoteButtonTitlePolicy.publishesFullTitle(
                action: action,
                hasProfileTitle: hasProfileTitle,
                title: title
            ) else {
                continue
            }
            titles[button.rawValue] = title
            if PhoneRemoteButtonTitlePolicy.publishesCompactTitle(
                action: action,
                hasProfileTitle: hasProfileTitle,
                defaultAction: AppSettings.defaultBindings[button]
            ) {
                watchTitles[button.rawValue] = title
            }
        }
        remoteButtonTitles = titles
        phoneRemoteServer.updateButtonTitles(titles)
        watchBluetoothServer.updateButtonTitles(watchTitles)
        webRemoteClient.updateButtonTitles(titles)
    }

    func refreshAudioDevices() {
        audioDeviceRefreshGeneration &+= 1
        let generation = audioDeviceRefreshGeneration
        AppLogger.shared.write("AUDIO DEVICES refresh_requested id=\(generation)")
        audioPreparationQueue.async { [weak self] in
            let devices = CoreAudioDeviceCatalog.outputDevices()
            let diagnostic = Self.audioDevicesDiagnostic(devices)
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.started,
                      self.audioDeviceRefreshGeneration == generation
                else { return }
                self.publishAudioDevices(devices)
                AppLogger.shared.write("AUDIO DEVICES refreshed id=\(generation) \(diagnostic)")
            }
        }
    }

    private func startAudioSubsystem() {
        audioStartupGeneration &+= 1
        let generation = audioStartupGeneration
        let selectedDeviceUID = settings.selectedAudioDeviceUID
        let rememberedDeviceUID = settings.lastKnownAudioDeviceUID
        let hasHistoricalAudioConfiguration = settings.hasHistoricalAudioConfiguration
        audioStartupPending = true
        AppLogger.shared.write("AUDIO STARTUP scheduled id=\(generation)")
        audioPreparationQueue.async { [weak self] in
            guard let self else { return }
            let devices = CoreAudioDeviceCatalog.outputDevices()
            let devicesDiagnostic = Self.audioDevicesDiagnostic(devices)
            AppLogger.shared.write("AUDIO DEVICES startup id=\(generation) \(devicesDiagnostic)")
            let selection = VirtualAudioSelectionRecoveryPolicy.resolve(
                selectedUID: selectedDeviceUID,
                rememberedUID: rememberedDeviceUID,
                availableDevices: devices,
                hasHistoricalConfiguration: hasHistoricalAudioConfiguration
            )
            if selection.source != .currentSelection {
                let phase = selection.uid == nil ? "skipped" : "candidate"
                AppLogger.shared.write(
                    "AUDIO SELECTION RECOVERY phase=\(phase) source=\(selection.source.rawValue) " +
                        "reason=\(selection.reason?.rawValue ?? "none") " +
                        "kind=\(selection.kind.rawValue) " +
                        "supported_candidates=\(selection.supportedCandidateCount) " +
                        "historical=\(hasHistoricalAudioConfiguration)"
                )
            }
            AppLogger.shared.write(
                "AUDIO REBIND begin reason=startup state={\(self.audioOutput.diagnosticState())}"
            )
            self.audioOutput.configureAsync(deviceUID: selection.uid ?? "") { [weak self] configured in
                guard let self else { return }
                let audioStatus = self.audioOutput.status
                let isAudioOutputReady = self.audioOutput.isReadyForTestTone
                let testToneStatus = isAudioOutputReady
                    ? LocalizedMessage("audio.test_tone.ready")
                    : LocalizedMessage("audio.output.none_or_unavailable")
                let outputState = self.audioOutput.diagnosticState()
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    guard self.started, self.audioStartupGeneration == generation else {
                        self.audioPreparationQueue.async { [weak self] in
                            self?.audioOutput.stop()
                        }
                        return
                    }
                    if configured,
                       selection.source != .currentSelection,
                       let recoveredUID = selection.uid,
                       self.settings.selectedAudioDeviceUID.isEmpty {
                        self.settings.selectedAudioDeviceUID = recoveredUID
                        AppLogger.shared.write(
                            "AUDIO SELECTION RECOVERY phase=completed result=restored " +
                            "source=\(selection.source.rawValue) kind=\(selection.kind.rawValue)"
                        )
                    } else if !configured, selection.source != .currentSelection {
                        AppLogger.shared.write(
                            "AUDIO SELECTION RECOVERY phase=failed result=not_restored " +
                                "source=\(selection.source.rawValue) reason=configure_failed " +
                                "kind=\(selection.kind.rawValue)"
                        )
                    }
                    self.audioStartupPending = false
                    self.publishAudioDevices(devices)
                    self.audioStatus = audioStatus
                    self.isAudioOutputReady = isAudioOutputReady
                    self.testToneStatus = testToneStatus
                    self.startObservingAudioHardware()
                    if self.systemAudioSuspensionState.isSuspended {
                        AppLogger.shared.write(
                            "SYSTEM AUDIO startup_release reasons=\(self.systemAudioSuspensionState.diagnostic) " +
                                "state={\(outputState)}"
                        )
                        self.releaseVirtualAudioOutputIfUnused(reason: "startup_system_suspended")
                    }
                    self.startBluetoothConnections()
                    AppLogger.shared.write(
                        "AUDIO REBIND finished reason=startup success=\(configured) status=\(audioStatus.key) " +
                            "state={\(outputState)}"
                    )
                }
            }
        }
    }

    private func publishAudioDevices(_ devices: [AudioDeviceInfo]) {
        audioPreparationQueue.async { [weak self] in
            let inputs = CoreAudioDeviceCatalog.inputDevices().filter { device in
                let transport = CoreAudioDeviceCatalog.transportType(for: device.id)
                return MacMicrophoneInputEligibilityPolicy.isSelectable(transport: transport) &&
                    VirtualAudioDeviceDiagnosticKind.classify(device) == .other
            }
            let builtInDeviceIDs = Set(inputs.compactMap { device in
                CoreAudioDeviceCatalog.transportType(for: device.id) == kAudioDeviceTransportTypeBuiltIn ? device.id : nil
            })
            let defaultSelection = MacMicrophoneDefaultInputPolicy.select(
                available: inputs,
                systemDefault: CoreAudioDeviceCatalog.defaultInputDevice(),
                builtInDeviceIDs: builtInDeviceIDs
            )
            let defaultUID = defaultSelection?.device.uid
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let previousSelected = self.macMicrophoneDevices.first {
                    $0.uid == self.settings.macMicrophoneInputUID
                }
                self.macMicrophoneDevices = inputs
                if self.settings.macMicrophoneInputUID.isEmpty, let defaultUID {
                    self.settings.macMicrophoneInputUID = defaultUID
                    AppLogger.shared.write(
                        "MAC MICROPHONE INPUT phase=defaulted result=selected " +
                            "source=\(defaultSelection?.source.rawValue ?? "unknown")"
                    )
                } else if !inputs.contains(where: {
                    $0.uid == self.settings.macMicrophoneInputUID
                }) {
                    if let previousSelected,
                       let replacement = inputs.first(where: { $0.name == previousSelected.name }) {
                        self.settings.macMicrophoneInputUID = replacement.uid
                        AppLogger.shared.write(
                            "MAC MICROPHONE INPUT phase=migrated result=selected " +
                                "reason=core_audio_roster_changed"
                        )
                    } else if let defaultUID {
                        self.settings.macMicrophoneInputUID = defaultUID
                        AppLogger.shared.write(
                            "MAC MICROPHONE INPUT phase=fallback result=selected " +
                                "reason=selected_unavailable"
                        )
                    }
                }
                if self.macMicrophoneEnabled,
                   !inputs.contains(where: { $0.uid == self.settings.macMicrophoneInputUID }) {
                    self.macMicrophoneSession.stop(failure: .inputUnavailable)
                }
            }
        }
        audioDevices = devices
    }

    private static func audioDevicesDiagnostic(_ devices: [AudioDeviceInfo]) -> String {
        "outputs={\(CoreAudioDeviceCatalog.outputDevicesDiagnostic(devices))} " +
            CoreAudioDeviceCatalog.routeDiagnostic()
    }

    var hasCompatibleVoiceOutputDevice: Bool {
        VoiceOutputDevicePolicy.hasCompatibleDevice(in: audioDevices)
    }

    func macMicrophoneButtonTitle(using localization: LocalizationStore) -> String {
        let name = macMicrophoneSelectedDevice?.name
            ?? localization.text("audio.mac_microphone.input")
        if macMicrophoneEnabled {
            return String(
                format: localization.text("audio.mac_microphone.stop"),
                locale: localization.locale,
                arguments: [name]
            )
        }
        return String(
            format: localization.text("audio.mac_microphone.start"),
            locale: localization.locale,
            arguments: [name]
        )
    }

    var macMicrophoneVoiceGesture: VoiceGestureMode {
        // The verified binding describes a past trial. The active trigger can
        // change after it, including when the user explicitly returns to hold.
        if settings.voiceInputTool == .vokie || settings.voiceInputTool == .other {
            return settings.usesRestoredFnTap ? .toggle : .hold
        }
        if let binding = settings.verifiedVoiceToolBinding,
           binding.tool == settings.onboardingVoiceTool, binding.shortcut == settings.voiceKeyMode {
            return binding.gestureMode
        }
        return settings.onboardingPreferredGesture ??
            (settings.voiceFnTapModeEnabled ? .toggle :
                VoiceToolAdapterProfile.profile(for: settings.onboardingVoiceTool).recommendedMode ?? .hold)
    }

    var macMicrophoneSelectedDevice: AudioDeviceInfo? {
        macMicrophoneDevices.first { $0.uid == settings.macMicrophoneInputUID }
    }

    var macMicrophoneSelectedDeviceIsReady: Bool {
        macMicrophoneSelectedDevice != nil
    }

    /// Selecting a device also makes it macOS's default input. The picker only
    /// offers input-ready devices, so this is a synchronous route request.
    func selectMacMicrophoneInput(_ uid: String) {
        guard settings.macMicrophoneInputUID != uid else { return }
        settings.macMicrophoneInputUID = uid
        guard let device = macMicrophoneDevices.first(where: { $0.uid == uid }) else { return }
        // The Bluetooth route can be recreated while the picker is open.
        let currentDevice = CoreAudioDeviceCatalog.inputDevices().first(where: {
            $0.uid == device.uid
        }) ?? device
        let result = CoreAudioDeviceCatalog.setDefaultInputDevice(currentDevice)
        AppLogger.shared.write(
            "MAC MICROPHONE INPUT phase=switch_requested " +
                "result=\(result == noErr ? "applied" : "failed")"
        )
        guard result != noErr else {
            return
        }
    }

    func toggleMacMicrophone(from entry: MacMicrophoneEntry) {
        if !macMicrophoneSession.isEnabled {
            guard macMicrophoneSelectedDeviceIsReady else {
                AppLogger.shared.write("MAC MICROPHONE phase=rejected reason=input_unavailable")
                return
            }
            let mode = settings.voiceKeyMode
            let gesture = macMicrophoneVoiceGesture
            macMicrophoneVoiceKeyMonitor.onEdge = { [weak self] pressed, observedAt in
                self?.macMicrophoneSession.handleVoiceKey(pressed: pressed, gesture: gesture, observedAt: observedAt)
            }
            macMicrophoneMonitoredMode = mode
            macMicrophoneMonitoredGesture = gesture
        }
        macMicrophoneSession.toggle(from: entry)
    }

    func setMacMicrophoneShortcut(_ shortcut: CustomKeyboardShortcut?) {
        if let shortcut, !MacMicrophoneShortcut.supports(shortcut) {
            macMicrophoneShortcutAvailable = false
            return
        }
        settings.macMicrophoneShortcut = shortcut
    }

    func suspendMacMicrophoneShortcutCapture(_ suspended: Bool) {
        if suspended { macMicrophoneHotKey.stop() }
        else { macMicrophoneShortcutAvailable = macMicrophoneHotKey.register(settings.macMicrophoneShortcut) }
    }

    private func prepareMacMicrophone(completion: @escaping (MacMicrophoneFailure?) -> Void) {
        let operation = macMicrophoneSession.operationID
        guard macMicrophoneVoiceKeyMonitor.start(mode: macMicrophoneMonitoredMode ?? settings.voiceKeyMode) else {
            completion(.inputMonitoring)
            return
        }
        let resume: (Bool) -> Void = { [weak self] granted in
            guard let self, self.macMicrophoneSession.operationID == operation,
                  self.macMicrophoneState == .preparing else { return }
            guard granted else { completion(.permission); return }
            guard self.macMicrophoneDevices.contains(where: {
                $0.uid == self.settings.macMicrophoneInputUID
            }) else {
                completion(.inputUnavailable); return
            }
            let output = self.audioDevices.first { $0.uid == self.settings.selectedAudioDeviceUID }
            guard let output, [.miRemoteV2ch, .blackHole2ch].contains(VirtualAudioDeviceDiagnosticKind.classify(output)) else {
                completion(.outputUnavailable); return
            }
            self.ensureVirtualAudioOutputReady(reason: "mac_microphone_audio_start") { [weak self] ready in
                guard let self, self.macMicrophoneSession.operationID == operation,
                      self.macMicrophoneState == .preparing else { return }
                completion(ready ? nil : .outputUnavailable)
            }
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: resume(true)
        case .notDetermined:
            AppLogger.shared.write("MAC MICROPHONE operation_id=\(operation) phase=permission_requested")
            AVCaptureDevice.requestAccess(for: .audio) { granted in DispatchQueue.main.async { resume(granted) } }
        default: resume(false)
        }
    }

    private func startMacMicrophoneCapture(completion: @escaping (MacMicrophoneFailure?) -> Void) {
        guard let input = macMicrophoneDevices.first(where: {
            $0.uid == settings.macMicrophoneInputUID
        }), !isStreaming, startPhoneVoice(source: .macMicrophone) == .started else {
            completion(.inputUnavailable); return
        }
        let operation = macMicrophoneSession.operationID
        AppLogger.shared.write("MAC MICROPHONE operation_id=\(operation) phase=route_ready voice_operation_id=\(activeMobileVoiceOperationID ?? "none") mode=physical_voice_key voice_key_injection=none key_event_passthrough=true target_activation=none target_response=unknown")
        macMicrophoneCapture.start(input: input, operationID: operation,
            onSamples: { [weak self] samples in
                self?.macMicrophoneSession.observePCM(samples)
                self?.receivePhoneAudio(samples, source: .macMicrophone)
            },
            onFailure: { [weak self] failure in self?.macMicrophoneSession.stop(failure: failure) },
            completion: completion)
    }

    /// 连接页唯一的音量滑块：立即作用到送往语音工具的声音，不需要重建音频链路。
    func updateOutputVolumePercent(_ percent: Double) {
        let clamped = VirtualAudioOutputLevelPolicy.clampedPercent(percent)
        if settings.outputVolumePercent != clamped {
            settings.outputVolumePercent = clamped
        }
        audioOutput.setOutputLevelPercent(clamped)
    }

    func applyAudioSettings(
        reason: String = "settings_change",
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        if macMicrophoneState.isActive {
            macMicrophoneSession.stop(failure: .interrupted)
            completion(false)
            return
        }
        stopLongRecording(reason: "audio_reconfigure")
        guard shouldKeepVirtualAudioActive else {
            releaseVirtualAudioOutputIfUnused(reason: reason)
            completion(false)
            return
        }
        configureVirtualAudioOutput(reason: reason, completion: completion)
    }

    func handleSystemAudioLifecycle(_ event: SystemAudioLifecycleEvent) {
        nearbyRemoteLifecycle.handleSystemEvent(event)
        updateNearbyRemoteLifecycle(reason: event.rawValue)
        let changed = systemAudioSuspensionState.apply(event)
        AppLogger.shared.write(
            "SYSTEM AUDIO event=\(event.rawValue) changed=\(changed) " +
                "suspended=\(systemAudioSuspensionState.isSuspended) " +
                "reasons=\(systemAudioSuspensionState.diagnostic) started=\(started) " +
                "ready_bridges=\(readyBluetoothBridgeCount) " +
                "configured_bridges=\(bluetoothBridges.count) " +
                "discovery_bridge=\(discoveryBluetoothBridge != nil) " +
                "bluetooth_voice=\(bluetoothVoiceActive) " +
                "mobile_voice=\(activeMobileVoiceSource != nil) " +
                "test_tone=\(isPlayingTestTone) audio_ready=\(isAudioOutputReady)"
        )
        // 唤醒补写不放在 `changed` 之后：即使本次没有观察到配对的睡眠事件，
        // 系统唤醒本身仍会让 HID 服务重新附着，语音键映射同样需要写回。
        if VoiceFunctionMappingWakeRecoveryPolicy.shouldSchedule(
            event: event,
            started: started,
            customMappingEnabled: settings.customMappingEnabled,
            isSuspended: systemAudioSuspensionState.isSuspended,
            displayAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0
        ) {
            scheduleVoiceFunctionMappingWakeRecovery()
        } else if event.isSuspending {
            cancelVoiceFunctionMappingWakeRecovery(reason: event.rawValue)
            cancelNativeKeyMappingRepair(reason: event.rawValue)
        }
        let selectedProfile = settings.selectedRemoteProfile
        let selectedRemoteConfigured = selectedProfile.map {
            !$0.model.usesPrivateAdapter && $0.bluetoothIdentifier != nil
        } ?? false
        let selectedRemoteConnected = selectedProfile.map { isRemoteConnected($0.id) } ?? false
        let shouldRecoverUserWake = BluetoothWakeRecoveryPolicy.shouldRecoverSelectedVoiceLinkAfterUserWake(
            event: event,
            started: started,
            displayAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0,
            selectedRemoteConfigured: selectedRemoteConfigured,
            selectedRemoteConnected: selectedRemoteConnected,
            voiceLinkActive: hasActiveVirtualAudioSource
        )
        if shouldRecoverUserWake {
            if systemAudioSuspensionState.isSuspended {
                // The display can wake before the user session becomes
                // active. Keep this wake until the last suspension reason
                // clears; session activation itself is not a wake event.
                if pendingUserWakeVoiceLinkRecoveryEvent != event {
                    pendingUserWakeVoiceLinkRecoveryEvent = event
                    AppLogger.shared.write(
                        "SYSTEM AUDIO user_wake_voice_link recovery deferred event=\(event.rawValue) " +
                            "remaining_reasons=\(systemAudioSuspensionState.diagnostic)"
                    )
                }
            } else if !changed {
                // A wake can arrive without the paired sleep notification (for
                // example during app startup). The bridge is not suspended in
                // that case, so recover now instead of waiting for a transition
                // that will never arrive.
                pendingUserWakeVoiceLinkRecoveryEvent = nil
                recoverSelectedBluetoothVoiceLinkAfterUserWake()
            }
        } else if event.isSuspending {
            pendingUserWakeVoiceLinkRecoveryEvent = nil
        }
        guard started, changed else { return }
        if event.isSuspending { macMicrophoneSession.stop(failure: .interrupted) }
        setBluetoothSystemSuspended(
            systemAudioSuspensionState.isSuspended,
            reason: event.rawValue
        )
        // Consume the user-present wake before the audio-startup early
        // return: the BLE voice link can recover while the virtual audio
        // engine is still starting.
        var didRecoverUserWake = false
        if !systemAudioSuspensionState.isSuspended {
            let pendingWakeEvent = pendingUserWakeVoiceLinkRecoveryEvent
            pendingUserWakeVoiceLinkRecoveryEvent = nil
            let shouldConsumePendingUserWake = pendingWakeEvent.map {
                BluetoothWakeRecoveryPolicy.shouldRecoverSelectedVoiceLinkAfterUserWake(
                    event: $0,
                    started: started,
                    displayAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0,
                    selectedRemoteConfigured: selectedRemoteConfigured,
                    selectedRemoteConnected: selectedRemoteConnected,
                    voiceLinkActive: hasActiveVirtualAudioSource
                )
            } ?? false
            if pendingWakeEvent != nil, !shouldConsumePendingUserWake {
                AppLogger.shared.write(
                    "SYSTEM AUDIO user_wake_voice_link recovery skipped " +
                        "reason=target_unavailable deferred=true"
                )
            }
            didRecoverUserWake = shouldRecoverUserWake || shouldConsumePendingUserWake
            if didRecoverUserWake {
                if shouldConsumePendingUserWake {
                    AppLogger.shared.write(
                        "SYSTEM AUDIO user_wake_voice_link recovery requested " +
                            "deferred_consumed=true event=\(pendingWakeEvent?.rawValue ?? "none")"
                    )
                }
                recoverSelectedBluetoothVoiceLinkAfterUserWake()
            }
        }
        guard !audioStartupPending else {
            AppLogger.shared.write(
                "SYSTEM AUDIO lifecycle_deferred event=\(event.rawValue) cause=audio_startup_pending " +
                    "suspended=\(systemAudioSuspensionState.isSuspended)"
            )
            if !systemAudioSuspensionState.isSuspended {
                resumeBluetoothConnectionCyclesIfNeeded(reason: event.rawValue)
            }
            return
        }

        if event.isSuspending {
            if hasActiveVirtualAudioSource {
                AppLogger.shared.write(
                    "SYSTEM AUDIO suspend_deferred event=\(event.rawValue) " +
                        "bluetooth_voice=\(bluetoothVoiceActive) " +
                        "mobile_voice=\(activeMobileVoiceSource != nil) " +
                        "test_tone=\(isPlayingTestTone)"
                )
                return
            }
            releaseVirtualAudioOutputIfUnused(reason: "system_\(event.rawValue)")
            return
        }

        guard !systemAudioSuspensionState.isSuspended else {
            AppLogger.shared.write(
                "SYSTEM AUDIO resume_deferred event=\(event.rawValue) " +
                    "remaining_reasons=\(systemAudioSuspensionState.diagnostic)"
            )
            return
        }
        resumeVirtualAudioOutputIfNeeded(reason: "system_\(event.rawValue)")
        // Keep the existing all-bridge system-wake recovery for other
        // configured remotes. The selected bridge either already joined the
        // user-present episode above or stays eligible for this path.
        if BluetoothWakeRecoveryPolicy.shouldForceReconnect(event: event, started: started) {
            recoverBluetoothVoiceLink(reason: "system_wake", trigger: .systemWake)
        } else if !didRecoverUserWake,
                  BluetoothWakeRecoveryPolicy.shouldRecoverVoiceLinkAfterResume(
                      started: started,
                      configuredBridgeCount: bluetoothBridges.count,
                      readyBridgeCount: readyBluetoothBridgeCount,
                      voiceLinkActive: hasActiveVirtualAudioSource
                  ) {
            AppLogger.shared.write(
                "SYSTEM AUDIO voice_link_recovery event=\(event.rawValue) " +
                    "cause=no_ready_bridge ready_bridges=0 " +
                    "configured_bridges=\(bluetoothBridges.count) " +
                    "discovery_bridge=\(discoveryBluetoothBridge != nil) " +
                    "audio_ready=\(isAudioOutputReady)"
            )
            recoverBluetoothVoiceLink(reason: "session_activated")
        }
        resumeBluetoothConnectionCyclesIfNeeded(reason: event.rawValue)
    }

    private func configureVirtualAudioOutput(
        reason: String,
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        cancelVirtualAudioReleaseIfPending(trigger: "rebind_\(reason)")
        virtualAudioReleaseGeneration &+= 1
        audioConfigurationGeneration &+= 1
        if !reason.hasPrefix("recovery_") {
            invalidatePendingAudioRecovery()
        }
        let generation = audioConfigurationGeneration
        let deviceUID = settings.selectedAudioDeviceUID
        AppLogger.shared.write("AUDIO REBIND begin reason=\(reason) state={\(audioOutput.diagnosticState())}")
        // 音量作用在写缓冲的出口，重启链路不会丢；这里再同步一次，避免外部重建后回到 100%。
        audioOutput.setOutputLevelPercent(settings.outputVolumePercent)
        cancelTestToneIfNeeded(
            statusMessage: LocalizedMessage("audio.test_tone.cancelled_device_changed"),
            logReason: "device_reconfigure"
        )
        audioOutput.configureAsync(deviceUID: deviceUID) { [weak self] configured in
            DispatchQueue.main.async {
                guard let self,
                      self.started,
                      self.audioConfigurationGeneration == generation
                else {
                    completion(false)
                    return
                }
                self.audioStatus = self.audioOutput.status
                self.isAudioOutputReady = self.audioOutput.isReadyForTestTone
                self.logRemoteCardStatusChanges()
                let reportsReady = AudioConfigurationCompletionPolicy.reportsReady(
                    configured: configured,
                    readyNow: self.isAudioOutputReady
                )
                self.testToneStatus = reportsReady
                    ? LocalizedMessage("audio.test_tone.ready")
                    : LocalizedMessage("audio.output.none_or_unavailable")
                AppLogger.shared.write(
                    "AUDIO REBIND finished reason=\(reason) success=\(configured) status=\(self.audioStatus.key) " +
                        "ready=\(self.isAudioOutputReady) selected_available=\(self.selectedAudioDeviceIsAvailable) " +
                        "state={\(self.audioOutput.diagnosticState())}"
                )
                let publicReason: String
                if reason.contains("voice") {
                    publicReason = "voice_start"
                } else if reason.contains("test_tone") {
                    publicReason = "test_tone"
                } else if reason.contains("startup") {
                    publicReason = "startup"
                } else {
                    publicReason = "recovery"
                }
                self.recordPublicDiagnosticEvent(
                    component: "audio",
                    action: "configure",
                    phase: "completed",
                    result: reportsReady ? "ready" : "failed",
                    reason: publicReason,
                    source: "app"
                )
                if reportsReady {
                    self.resetAudioRecoveryRetryState()
                }
                if configured {
                    self.restoreManagedDefaultInputIfAppropriate(reason: reason)
                    self.scheduleIdleVirtualAudioRelease()
                }
                completion(reportsReady)
            }
        }
    }

    private func invalidatePendingAudioRecovery() {
        audioRecoveryGeneration &+= 1
        audioRecoveryWorkItem?.cancel()
        audioRecoveryWorkItem = nil
        audioRecoveryInFlightGeneration = nil
        resetAudioRecoveryRetryState()
    }

    private func resetAudioRecoveryRetryState() {
        audioRecoveryBackoffState.reset()
        audioRecoveryRetryWorkItem?.cancel()
        audioRecoveryRetryWorkItem = nil
        audioRecoveryRetryExhausted = false
    }

    @discardableResult
    private func ensureVirtualAudioOutputReady(reason: String) -> Bool {
        isAudioOutputReady = audioOutput.isReadyForTestTone
        guard !isAudioOutputReady else {
            invalidatePendingAudioRecovery()
            AppLogger.shared.write(
                "AUDIO HEALTH ready reason=\(reason) state={\(audioOutput.diagnosticState())}"
            )
            return true
        }
        AppLogger.shared.write(
            "AUDIO HEALTH stale reason=\(reason) state={\(audioOutput.diagnosticState())}"
        )
        configureVirtualAudioOutput(reason: reason)
        return false
    }

    private func ensureVirtualAudioOutputReady(
        reason: String,
        completion: @escaping (Bool) -> Void
    ) {
        if audioOutput.isReadyForTestTone {
            isAudioOutputReady = true
            invalidatePendingAudioRecovery()
            completion(true)
            return
        }
        AppLogger.shared.write(
            "AUDIO HEALTH stale reason=\(reason) state={\(audioOutput.diagnosticState())}"
        )
        configureVirtualAudioOutput(reason: reason, completion: completion)
    }

    private func startObservingAudioHardware() {
        guard observedAudioHardwareAddresses.isEmpty else { return }
        rememberCurrentUserInputDeviceIfNeeded(reason: "audio_monitor_start")
        for selector in [
            kAudioHardwarePropertyDevices,
            kAudioHardwarePropertyDefaultInputDevice,
            kAudioHardwarePropertyDefaultOutputDevice,
            kAudioHardwarePropertyDefaultSystemOutputDevice,
        ] {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let result = AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                audioHardwareListenerQueue,
                audioHardwareListener
            )
            if result == noErr {
                observedAudioHardwareAddresses.append(address)
            } else {
                AppLogger.shared.write(
                    "AUDIO RECOVERY listener_failed selector=\(selector) " +
                        AppLogger.errorFields(domain: "os_status", code: Int(result))
                )
            }
        }
        AppLogger.shared.write("AUDIO ROUTE_MONITOR started properties=\(Self.audioHardwarePropertyNames(for: observedAudioHardwareAddresses))")
    }

    private func stopObservingAudioHardware() {
        for var address in observedAudioHardwareAddresses {
            _ = AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                audioHardwareListenerQueue,
                audioHardwareListener
            )
        }
        if !observedAudioHardwareAddresses.isEmpty {
            AppLogger.shared.write("AUDIO ROUTE_MONITOR stopped properties=\(Self.audioHardwarePropertyNames(for: observedAudioHardwareAddresses))")
        }
        observedAudioHardwareAddresses.removeAll()
    }

    private func scheduleAudioRecovery(reason: String, details: String = "") {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.started else { return }
            if details == "properties=default_input" {
                self.rememberCurrentUserInputDeviceIfNeeded(reason: "hardware_change")
            }
            guard !self.settings.selectedAudioDeviceUID.isEmpty else {
                AppLogger.shared.write("AUDIO RECOVERY ignored reason=\(reason) detail=\(details) no_selected_device")
                return
            }
            guard details != "properties=default_input" else {
                self.refreshAudioDevices()
                AppLogger.shared.write(
                    "AUDIO RECOVERY ignored reason=\(reason) detail=\(details) explicit_output_unchanged"
                )
                return
            }
            let configurationHealthy = self.audioOutput.isConfigurationHealthyForDiagnostics
            guard !VirtualAudioRecoveryPolicy.shouldIgnoreDefaultSystemOutputChange(
                details: details,
                configurationHealthy: configurationHealthy
            ) else {
                self.refreshAudioDevices()
                AppLogger.shared.write(
                    "AUDIO RECOVERY ignored reason=\(reason) detail=\(details) " +
                        "explicit_output_healthy=true state={\(self.audioOutput.diagnosticState())}"
                )
                return
            }
            guard self.shouldKeepVirtualAudioActive else {
                self.refreshAudioDevices()
                // Only invalidate an actually idle engine. `shouldKeepVirtualAudioActive`
                // has narrower policy semantics; active voice sources (including
                // Chromecast) must keep the existing recovery path.
                let chromecastVoiceInFlight = self.chromecastVoiceActive ||
                    self.chromecastVoiceStopping ||
                    self.pendingChromecastVoiceStart
                if VirtualAudioRecoveryPolicy.shouldInvalidateIdleAllocatedOutput(
                    details: details,
                    hasAllocatedOutputResources: self.audioOutput.hasAllocatedOutputResources,
                    isStreaming: self.isStreaming,
                    chromecastVoiceInFlight: chromecastVoiceInFlight
                ) {
                    self.audioOutput.invalidateReadinessForHardwareRouteChange()
                    AppLogger.shared.write(
                        "AUDIO RECOVERY invalidated reason=\(reason) detail=\(details) " +
                            "action=release_idle_output state={\(self.audioOutput.diagnosticState())}"
                    )
                    self.releaseVirtualAudioOutputIfUnused(reason: "hardware_route_change")
                    return
                }
                AppLogger.shared.write(
                    "AUDIO RECOVERY ignored reason=\(reason) detail=\(details) virtual_audio_inactive"
                )
                return
            }
            if reason == "engine_configuration_change", self.audioRecoveryInFlightGeneration != nil {
                AppLogger.shared.write(
                    "AUDIO RECOVERY ignored reason=\(reason) detail=\(details) recovery_in_flight " +
                        "retry_attempt=\(self.audioRecoveryBackoffState.retryCount) " +
                        "state={\(self.audioOutput.diagnosticState())}"
                )
                return
            }
            if reason == "engine_configuration_change", self.audioRecoveryRetryWorkItem != nil {
                AppLogger.shared.write(
                    "AUDIO RECOVERY ignored reason=\(reason) detail=\(details) retry_pending " +
                        "retry_attempt=\(self.audioRecoveryBackoffState.retryCount) " +
                        "state={\(self.audioOutput.diagnosticState())}"
                )
                return
            }
            if reason == "engine_configuration_change", self.audioRecoveryRetryExhausted {
                AppLogger.shared.write(
                    "AUDIO RECOVERY ignored reason=\(reason) detail=\(details) retry_exhausted " +
                        "retry_attempt=\(self.audioRecoveryBackoffState.retryCount) " +
                        "active_audio=\(self.hasActiveVirtualAudioSource) " +
                        "state={\(self.audioOutput.diagnosticState())}"
                )
                return
            }
            if reason == "hardware_change" {
                self.audioRecoveryBackoffState.reset()
                self.audioRecoveryRetryWorkItem?.cancel()
                self.audioRecoveryRetryWorkItem = nil
                self.audioRecoveryInFlightGeneration = nil
                self.audioRecoveryRetryExhausted = false
            }
            self.audioRecoveryCoalescingState.recordEvent(reason: reason)
            self.audioRecoveryGeneration &+= 1
            let generation = self.audioRecoveryGeneration
            self.audioRecoveryWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self,
                      self.started,
                      self.audioRecoveryGeneration == generation
                else { return }
                self.audioRecoveryInFlightGeneration = nil
                let startedAtUptime = ProcessInfo.processInfo.systemUptime
                let coalesced = self.audioRecoveryCoalescingState.consumePendingEvents()
                let effectiveReason = coalesced.includesHardwareChange
                    ? "hardware_change"
                    : reason
                if coalesced.includesHardwareChange {
                    self.audioRecoveryBackoffState.reset()
                    self.audioRecoveryRetryWorkItem?.cancel()
                    self.audioRecoveryRetryWorkItem = nil
                    self.audioRecoveryInFlightGeneration = nil
                    self.audioRecoveryRetryExhausted = false
                }
                AppLogger.shared.write(
                    "AUDIO RECOVERY operation_id=\(generation) phase=started result=pending " +
                        "requested_reason=\(reason) effective_reason=\(effectiveReason) " +
                        "detail=\(details) coalesced_events=\(coalesced.count) " +
                        "includes_hardware_change=\(coalesced.includesHardwareChange)"
                )
                if reason == "engine_configuration_change" && !coalesced.includesHardwareChange {
                    let snapshot = self.audioOutput.diagnosticSnapshot()
                    let configurationHealthy = snapshot.engineRunning &&
                        snapshot.playerPlaying &&
                        snapshot.boundToSelectedDevice == true
                    guard AudioEngineConfigurationChangePolicy.needsRecovery(
                        boundToSelectedDevice: snapshot.boundToSelectedDevice,
                        configurationHealthy: configurationHealthy,
                        hasActiveAudioSource: self.hasActiveVirtualAudioSource,
                        pendingVoiceBufferCount: snapshot.pendingBuffers
                    ) else {
                        let ignoredReason = configurationHealthy
                            ? "configuration_healthy"
                            : "still_bound_idle"
                        AppLogger.shared.write(
                            "AUDIO RECOVERY operation_id=\(generation) phase=completed result=ignored " +
                                "reason=engine_configuration_change decision=\(ignoredReason) " +
                                "detail=\(details) coalesced_events=\(coalesced.count) " +
                                "includes_hardware_change=false " +
                                "active_audio=\(self.hasActiveVirtualAudioSource) " +
                                "pending_buffers=\(snapshot.pendingBuffers) pending_samples=\(snapshot.pendingSamples) " +
                                "engine_running=\(snapshot.engineRunning) player_playing=\(snapshot.playerPlaying) " +
                                "bound_to_selected=\(self.optionalDiagnosticBool(snapshot.boundToSelectedDevice)) " +
                                "elapsed_ms=\(self.elapsedMilliseconds(since: startedAtUptime)) " +
                                "state={\(self.audioOutput.diagnosticState())}"
                        )
                        self.audioRecoveryWorkItem = nil
                        return
                    }
                }
                AppLogger.shared.write(
                    "AUDIO RECOVERY operation_id=\(generation) phase=applying result=pending " +
                        "reason=\(effectiveReason) detail=\(details) " +
                        "coalesced_events=\(coalesced.count) " +
                        "includes_hardware_change=\(coalesced.includesHardwareChange) " +
                        "state={\(self.audioOutput.diagnosticState())}"
                )
                self.refreshAudioDevices()
                self.audioRecoveryInFlightGeneration = generation
                self.applyAudioSettings(reason: "recovery_\(effectiveReason)") { [weak self] _ in
                    guard let self,
                          self.audioRecoveryGeneration == generation
                    else { return }
                    if self.audioRecoveryInFlightGeneration == generation {
                        self.audioRecoveryInFlightGeneration = nil
                    }
                    let completedSnapshot = self.audioOutput.diagnosticSnapshot()
                    let ready = completedSnapshot.engineRunning &&
                        completedSnapshot.playerPlaying &&
                        completedSnapshot.boundToSelectedDevice == true
                    AppLogger.shared.write(
                        "AUDIO RECOVERY operation_id=\(generation) phase=completed " +
                            "result=\(ready ? "ready" : "degraded") reason=\(effectiveReason) " +
                            "engine_running=\(completedSnapshot.engineRunning) " +
                            "player_playing=\(completedSnapshot.playerPlaying) " +
                            "bound_to_selected=\(self.optionalDiagnosticBool(completedSnapshot.boundToSelectedDevice)) " +
                            "pending_buffers=\(completedSnapshot.pendingBuffers) " +
                            "pending_samples=\(completedSnapshot.pendingSamples) " +
                            "elapsed_ms=\(self.elapsedMilliseconds(since: startedAtUptime)) " +
                            "state={\(self.audioOutput.diagnosticState())}"
                    )
                    self.audioRecoveryWorkItem = nil
                    if ready {
                        self.resetAudioRecoveryRetryState()
                    } else if self.shouldKeepVirtualAudioActive,
                              !self.systemAudioSuspensionState.isSuspended {
                        self.scheduleAudioRecoveryRetry(reason: effectiveReason)
                    } else {
                        let reason = self.systemAudioSuspensionState.isSuspended
                            ? "system_suspended"
                            : "virtual_audio_inactive"
                        self.skipAudioRecoveryRetry(reason: reason)
                    }
                }
            }
            self.audioRecoveryWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
        }
    }

    private func skipAudioRecoveryRetry(reason: String) {
        let attempts = audioRecoveryBackoffState.retryCount
        audioRecoveryRetryWorkItem?.cancel()
        audioRecoveryRetryWorkItem = nil
        audioRecoveryInFlightGeneration = nil
        audioRecoveryBackoffState.reset()
        AppLogger.shared.write(
            "AUDIO RECOVERY retry_skipped reason=\(reason) " +
                "attempt=\(attempts) state={\(audioOutput.diagnosticState())}"
        )
    }

    private func scheduleAudioRecoveryRetry(reason: String) {
        guard started else {
            audioRecoveryRetryWorkItem = nil
            return
        }
        guard !systemAudioSuspensionState.isSuspended else {
            skipAudioRecoveryRetry(reason: "system_suspended")
            return
        }
        guard shouldKeepVirtualAudioActive else {
            skipAudioRecoveryRetry(reason: "virtual_audio_inactive")
            return
        }
        guard !macMicrophoneState.isActive else {
            skipAudioRecoveryRetry(reason: "mac_microphone_active")
            return
        }
        guard let delay = audioRecoveryBackoffState.nextRetryDelay() else {
            audioRecoveryRetryWorkItem = nil
            audioRecoveryInFlightGeneration = nil
            audioRecoveryRetryExhausted = true
            AppLogger.shared.write(
                "AUDIO RECOVERY retry_exhausted reason=\(reason) " +
                    "attempts=\(audioRecoveryBackoffState.retryCount) " +
                    "state={\(audioOutput.diagnosticState())}"
            )
            return
        }
        let attempt = audioRecoveryBackoffState.retryCount
        audioRecoveryRetryWorkItem?.cancel()
        let generation = audioRecoveryGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.started,
                  self.audioRecoveryGeneration == generation
            else { return }
            self.audioRecoveryInFlightGeneration = nil
            let snapshot = self.audioOutput.diagnosticSnapshot()
            if snapshot.engineRunning,
               snapshot.playerPlaying,
               snapshot.boundToSelectedDevice == true {
                self.audioRecoveryBackoffState.reset()
                self.audioRecoveryRetryWorkItem = nil
                self.audioRecoveryInFlightGeneration = nil
                AppLogger.shared.write(
                    "AUDIO RECOVERY retry completed result=ready reason=already_healthy " +
                        "attempt=\(attempt)"
                )
                return
            }
            guard self.systemAudioSuspensionState.isSuspended == false else {
                self.skipAudioRecoveryRetry(reason: "system_suspended")
                return
            }
            guard self.shouldKeepVirtualAudioActive else {
                self.skipAudioRecoveryRetry(reason: "virtual_audio_inactive")
                return
            }
            guard !self.macMicrophoneState.isActive else {
                self.skipAudioRecoveryRetry(reason: "mac_microphone_active")
                return
            }
            guard self.hasActiveVirtualAudioSource || snapshot.pendingBuffers > 0 else {
                self.skipAudioRecoveryRetry(reason: "no_active_audio")
                return
            }
            AppLogger.shared.write(
                "AUDIO RECOVERY retry started attempt=\(attempt) " +
                    "delay_ms=\(Int(delay * 1_000)) reason=\(reason) " +
                    "state={\(self.audioOutput.diagnosticState())}"
            )
            self.audioRecoveryInFlightGeneration = generation
            self.applyAudioSettings(reason: "recovery_retry") { [weak self] _ in
                guard let self,
                      self.audioRecoveryGeneration == generation
                else { return }
                if self.audioRecoveryInFlightGeneration == generation {
                    self.audioRecoveryInFlightGeneration = nil
                }
                let completedSnapshot = self.audioOutput.diagnosticSnapshot()
                let ready = completedSnapshot.engineRunning &&
                    completedSnapshot.playerPlaying &&
                    completedSnapshot.boundToSelectedDevice == true
                AppLogger.shared.write(
                    "AUDIO RECOVERY retry completed " +
                        "result=\(ready ? "ready" : "degraded") attempt=\(attempt) " +
                        "reason=\(reason) " +
                        "engine_running=\(completedSnapshot.engineRunning) " +
                        "player_playing=\(completedSnapshot.playerPlaying) " +
                        "bound_to_selected=\(self.optionalDiagnosticBool(completedSnapshot.boundToSelectedDevice)) " +
                        "pending_buffers=\(completedSnapshot.pendingBuffers) " +
                        "pending_samples=\(completedSnapshot.pendingSamples) " +
                        "state={\(self.audioOutput.diagnosticState())}"
                )
                if ready {
                    self.resetAudioRecoveryRetryState()
                } else {
                    self.scheduleAudioRecoveryRetry(reason: reason)
                }
            }
        }
        audioRecoveryRetryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private static func audioHardwarePropertyNames(
        count: UInt32,
        addresses: UnsafePointer<AudioObjectPropertyAddress>
    ) -> String {
        guard count > 0 else { return "none" }
        return (0..<Int(count))
            .map { audioHardwarePropertyName(addresses[$0].mSelector) }
            .joined(separator: ",")
    }

    private static func audioHardwarePropertyNames(
        for addresses: [AudioObjectPropertyAddress]
    ) -> String {
        addresses.map { audioHardwarePropertyName($0.mSelector) }.joined(separator: ",")
    }

    private static func audioHardwarePropertyName(
        _ selector: AudioObjectPropertySelector
    ) -> String {
        switch selector {
        case kAudioHardwarePropertyDevices:
            return "devices"
        case kAudioHardwarePropertyDefaultInputDevice:
            return "default_input"
        case kAudioHardwarePropertyDefaultOutputDevice:
            return "default_output"
        case kAudioHardwarePropertyDefaultSystemOutputDevice:
            return "default_system_output"
        default:
            return "selector_\(selector)"
        }
    }

    var canSendTestTone: Bool {
        TestToneGate.canPlay(
            hasSelectedDevice: selectedAudioDeviceIsAvailable,
            isStreaming: isStreaming,
            isPlaying: isPlayingTestTone
        )
    }

    func sendTestTone() {
        guard TestToneGate.canPlay(
            hasSelectedDevice: selectedAudioDeviceIsAvailable,
            isStreaming: isStreaming,
            isPlaying: isPlayingTestTone
        ) else {
            if isStreaming {
                testToneStatus = LocalizedMessage("audio.test_tone.blocked_voice_active")
                AppLogger.shared.write("AUDIO TEST_TONE rejected_streaming")
            } else if isPlayingTestTone {
                testToneStatus = LocalizedMessage("audio.test_tone.already_playing")
            } else {
                testToneStatus = LocalizedMessage("audio.output.none_or_unavailable")
            }
            return
        }

        cancelVirtualAudioReleaseIfPending(trigger: "test_tone_start")
        if !audioOutput.isReadyForTestTone {
            ensureVirtualAudioOutputReady(reason: "test_tone") { [weak self] ready in
                self?.startTestToneAfterAudioReady(ready)
            }
            return
        }
        startTestToneAfterAudioReady(true)
    }

    private func startTestToneAfterAudioReady(_ ready: Bool) {
        guard ready else {
            testToneStatus = LocalizedMessage("audio.test_tone.device_not_ready")
            releaseVirtualAudioOutputIfUnused(reason: "test_tone_configure_failed")
            return
        }
        testToneGeneration &+= 1
        let generation = testToneGeneration
        let started = audioOutput.playTestTone { [weak self] finished in
            DispatchQueue.main.async {
                self?.handleTestToneCompletion(generation: generation, finished: finished)
            }
        }
        guard started else {
            testToneStatus = LocalizedMessage("audio.test_tone.device_not_ready")
            releaseVirtualAudioOutputIfUnused(reason: "test_tone_start_failed")
            return
        }
        isPlayingTestTone = true
        testToneStatus = LocalizedMessage("audio.test_tone.playing")
        AppLogger.shared.write("AUDIO TEST_TONE played")
    }

    private func handleTestToneCompletion(generation: Int, finished: Bool) {
        guard generation == testToneGeneration, isPlayingTestTone else { return }
        isPlayingTestTone = false
        testToneStatus = LocalizedMessage(finished ? "audio.test_tone.completed" : "audio.test_tone.cancelled")
        AppLogger.shared.write("AUDIO TEST_TONE \(finished ? "finished" : "cut_short")")
        releaseVirtualAudioOutputIfUnused(reason: "test_tone_finished")
    }

    private func cancelTestToneIfNeeded(statusMessage: LocalizedMessage, logReason: String) {
        guard isPlayingTestTone else { return }
        testToneGeneration &+= 1
        isPlayingTestTone = false
        audioOutput.cancelTestTone()
        testToneStatus = statusMessage
        AppLogger.shared.write("AUDIO TEST_TONE cancelled reason=\(logReason)")
    }

    func applyHIDSettings(
        allowVoiceKeyModeFallback: Bool = true,
        restartSiriRemote: Bool = true
    ) {
        if macMicrophoneEnabled,
           macMicrophoneMonitoredMode != settings.voiceKeyMode || macMicrophoneMonitoredGesture != macMicrophoneVoiceGesture {
            macMicrophoneSession.stop(failure: .interrupted)
        }
        let permissionSnapshot = HIDPermissionSnapshot.current
        // A refresh from the foreground or a reconnect must not replace an
        // installed mapping between physical down and the final owner release.
        // Permission revocation still runs the existing immediate cleanup.
        if automaticFnHoldEnabled, voiceFunctionMapper.isApplied,
           appliedHIDPermissionSnapshot == permissionSnapshot,
           permissionSnapshot.accessibilityGranted, xiaomiMappingBusy {
            xiaomiRouteRefreshPending = true
            xiaomiRuntimeRepairPending = true
            xiaomiDeferredHIDAllowVoiceKeyModeFallback =
                xiaomiDeferredHIDAllowVoiceKeyModeFallback || allowVoiceKeyModeFallback
            xiaomiDeferredHIDRestartSiriRemote =
                xiaomiDeferredHIDRestartSiriRemote || restartSiriRemote
            return
        }
        appliedHIDPermissionSnapshot = permissionSnapshot
        if !settings.customMappingEnabled || !permissionSnapshot.accessibilityGranted ||
            !permissionSnapshot.inputMonitoringGranted {
            chromecastAppSwitcher.cancel(reason: "mapping_or_permission_unavailable")
            remoteNativeKeyMapper.restore()
            siriNativeKeyMapper.restore()
            chromecastNativeKeyMapper.restore()
        }
        if !permissionSnapshot.accessibilityGranted {
            _ = releaseVoiceKeyIfNeeded()
        }
        if started, permissionSnapshot.inputMonitoringGranted {
            preferredInputSourceMonitor.start()
        } else {
            preferredInputSourceMonitor.stop()
        }
        if !settings.customMappingEnabled {
            stopLongRecording(reason: "mapping_disabled")
        }
        if !settings.experimentalContinuousRecordingEnabled {
            stopLongRecording(reason: "feature_disabled")
        }

        let requestedVoiceKeyMode = settings.voiceKeyMode
        let accessibilityGranted = permissionSnapshot.accessibilityGranted
        let requestedFnTapMode = settings.voiceFnTapModeEnabled && requestedVoiceKeyMode == .function
        if automaticFnHoldEnabled, !xiaomiMappingBusy {
            xiaomiFnRoute = .preferred(
                current: OnboardingInputSourceSwitcher.currentInputSourceID(),
                target: xiaomiFnTarget
            )
        }
        let requestedSoftwareFnHold = softwareFnHoldRequested
        if settings.voiceFnTapModeEnabled != requestedFnTapMode {
            settings.voiceFnTapModeEnabled = requestedFnTapMode
        }
        if !requestedFnTapMode, voiceFnTapSession.requiresCleanupBeforeMapping {
            voiceFnTapSession.setEnabled(false) { [weak self] in
                self?.applyHIDSettings(
                    allowVoiceKeyModeFallback: allowVoiceKeyModeFallback,
                    restartSiriRemote: restartSiriRemote
                )
            }
            return
        }
        xiaomiRuntimeRepairPending = false
        xiaomiRouteRefreshPending = false
        xiaomiRepairOriginOperationID = nil
        xiaomiDeferredHIDAllowVoiceKeyModeFallback = false
        xiaomiDeferredHIDRestartSiriRemote = false
        requestNextHIDPermissionIfNeeded(
            voiceFnTapModeRequested: requestedFnTapMode,
            voiceKeyModeRequested: requestedVoiceKeyMode
        )
        let canFallbackVoiceKeyMode = Self.canFallbackVoiceKeyMode(
            isStreaming: isStreaming,
            allowVoiceKeyModeFallback: allowVoiceKeyModeFallback
        )
        var powerKeySuppressed: Bool
        if requestedFnTapMode {
            powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: accessibilityGranted)
            let failure = Self.applyFnTapReadiness(
                to: voiceFnTapSession, settings: settings,
                accessibilityGranted: accessibilityGranted,
                isVoiceKeyNeutralized: voiceFunctionMapper.isVoiceKeyNeutralized,
                hasMatchingServices: voiceFunctionMapper.hasMatchingServices,
                canFallback: canFallbackVoiceKeyMode
            )
            if failure == .injectDenied {
                AppLogger.shared.write("VOICE FN TAP mode_pending_permission")
            } else if failure == .notNeutralized {
                if !canFallbackVoiceKeyMode {
                    AppLogger.shared.write(
                        isStreaming
                            ? "VOICE FN TAP mode_preserved reason=voice_active_mapping_failed"
                            : "VOICE FN TAP mode_preserved reason=voice_start_mapping_failed"
                    )
                } else if settings.voiceFnTapModeEnabled {
                    AppLogger.shared.write(
                        voiceFunctionMapper.hasMatchingServices
                            ? "VOICE FN TAP mode_pending_mapping reason=restored_mapping_failed"
                            : "VOICE FN TAP mode_pending_mapping reason=no_matching_service"
                    )
                    scheduleHIDMappingRecoveryIfNeeded(restartSiriRemote: restartSiriRemote)
                } else {
                    powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: false)
                }
            }
        } else if requestedSoftwareFnHold, accessibilityGranted {
            powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: true)
            voiceFnTapSession.setEnabled(false)
            if !voiceFunctionMapper.isVoiceKeyNeutralized {
                powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: false)
                AppLogger.shared.write(
                    "VOICE INPUT fn_hold_fallback reason=voice_mapping_failed " +
                        "mapping_applied=\(voiceFunctionMapper.isApplied)"
                )
            }
        } else if requestedVoiceKeyMode != .function {
            powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: true)
            if !voiceFunctionMapper.isVoiceKeyNeutralized {
                if voiceFunctionMapper.hasMatchingServices {
                    if isStreaming {
                        voiceShortcutStatus = LocalizedMessage("voice_button.status.waiting")
                        AppLogger.shared.write(
                            "VOICE KEY mode_preserved reason=voice_active_mapping_failed " +
                                "mode=\(requestedVoiceKeyMode.rawValue)"
                        )
                    } else if canFallbackVoiceKeyMode {
                        settings.voiceKeyMode = .function
                        powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: false)
                        AppLogger.shared.write(
                            "VOICE KEY mode_fallback reason=voice_mapping_failed " +
                                "mode=\(requestedVoiceKeyMode.rawValue)"
                        )
                    } else {
                        voiceShortcutStatus = LocalizedMessage("voice_button.status.waiting")
                        AppLogger.shared.write(
                            "VOICE KEY mode_preserved reason=voice_start_mapping_failed " +
                                "mode=\(requestedVoiceKeyMode.rawValue)"
                        )
                    }
                } else if !accessibilityGranted {
                    voiceShortcutStatus = LocalizedMessage(
                        "connection.voice_key_mode.command_permission"
                    )
                    AppLogger.shared.write(
                        "VOICE KEY mode_pending_permission_and_mapping " +
                            "mode=\(requestedVoiceKeyMode.rawValue)"
                    )
                } else {
                    voiceShortcutStatus = LocalizedMessage("voice_button.status.waiting")
                    AppLogger.shared.write(
                        "VOICE KEY mode_pending_mapping reason=no_matching_service " +
                            "mode=\(requestedVoiceKeyMode.rawValue)"
                    )
                }
            } else if !accessibilityGranted {
                voiceShortcutStatus = LocalizedMessage(
                    "connection.voice_key_mode.command_permission"
                )
                AppLogger.shared.write(
                    "VOICE KEY mode_pending_permission mode=\(requestedVoiceKeyMode.rawValue)"
                )
            }
        } else {
            voiceFnTapSession.setEnabled(false)
            powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: false)
        }
        startHIDMonitors(powerKeySuppressed: powerKeySuppressed)
#if SAYALL_SIRI_REMOTE_ENABLED
        siriRemoteFeature.setTouchEnabled(settings.siriRemoteTouchEnabled)
        if started, restartSiriRemote, settings.siriRemoteEnabled {
            siriRemoteFeature.restart(customMappingEnabled: settings.customMappingEnabled)
        } else if started, settings.siriRemoteEnabled {
            AppLogger.shared.write(
                "SIRI REMOTE SETTINGS phase=completed result=preserved " +
                    "reason=voice_key_configuration_change"
            )
        }
        refreshAppleRemoteHIDStatus()
#endif
#if SAYALL_CHROMECAST_ENABLED
        syncChromecastRuntimeState()
#endif
        completeHIDMappingRecoveryIfNeeded()
        refreshVoiceKeyCompatibilityWarning()
    }

    // Only called for a requested Fn tap. Losing permission must pause injection
    // even when the previous mapping still looks valid. Never infer a user opt-out.
    static func applyFnTapReadiness(
        to session: VoiceFnTapSessionController, settings: AppSettings,
        accessibilityGranted: Bool, isVoiceKeyNeutralized: Bool,
        hasMatchingServices: Bool, canFallback: Bool
    ) -> VoiceKeyPressFailure? {
        let failure = bluetoothVoiceStartFailure(
            mode: .function, voiceFnTapModeEnabled: true,
            accessibilityGranted: accessibilityGranted, isVoiceKeyNeutralized: isVoiceKeyNeutralized
        )
        if failure == .notNeutralized {
            guard canFallback else { return failure }
            if !HIDMappingRecoveryPolicy.shouldPreserveFnTapPreferenceAfterMappingFailure(
                hasMatchingServices: hasMatchingServices, restoredFnTap: settings.usesRestoredFnTap
            ) {
                settings.voiceFnTapModeEnabled = false
            }
        }
        session.setEnabled(failure == nil)
        return failure
    }

    func enableSiriRemoteForOnboarding() {
        settings.beginOnboardingSiriRemoteTrial()
        let wasEnabled = settings.siriRemoteEnabled
        setSiriRemoteEnabled(true)
        if !wasEnabled {
            AppLogger.shared.write(
                "ONBOARDING SIRI_REMOTE phase=changed result=temporarily_enabled"
            )
        }
    }

    /// Ends the onboarding trial when the user switches to another control source.
    /// Keep a previously enabled Siri Remote untouched; restore the original disabled
    /// state only when onboarding itself turned it on.
    func endSiriRemoteOnboardingTrialIfNeeded() {
        guard settings.onboardingSiriRemoteInitiallyEnabled == false else { return }
        setSiriRemoteEnabled(false)
    }

    func completeOnboarding() {
        // 连接、按键与触摸不看会员，因此不再因为无权益把整个 Siri Remote 支持关掉；
        // 语音是否可用改由按键入口的 `canStartAppleRemoteVoice` 判定。
        AppLogger.shared.write(
            "ONBOARDING SIRI_REMOTE phase=completed result=preserved " +
                "voice_entitlement=\(membershipFeature.canUseSiriRemoteVoice ? "granted" : "required")"
        )
        settings.completeOnboarding()
    }

    func setSiriRemoteEnabled(_ enabled: Bool) {
        guard enabled || activePhysicalVoiceControlSource != .siriRemote else { return }
        settings.siriRemoteEnabled = enabled
#if SAYALL_SIRI_REMOTE_ENABLED
        if enabled {
            prepareSiriRemoteFromUserAction()
        } else {
            siriRemoteFeature.stop()
            siriRemoteCursorFeedback.stop()
            resetAllAppleRemoteState(reason: "feature_disabled")
            siriRemoteAudioStatus = "disabled"
        }
#endif
        AppLogger.shared.write("SIRI REMOTE ACTIVATION phase=changed enabled=\(enabled)")
    }

    /// Mouse Mode 的常驻定位环由私有模式层绘制；这里只负责抑制普通移动定位圈。
    private func setMouseModeActive(_ active: Bool) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.setMouseModeActive(active) }
            return
        }
        isMouseModeActive = active
        if active {
            mouseCursorIndicator.hide(reason: "mouse_mode")
        }
    }

    /// 只切换遥控器鼠标定位圈的可见性；鼠标移动本身不受影响。
    func setMouseCursorIndicatorEnabled(_ enabled: Bool) {
        settings.mouseCursorIndicatorEnabled = enabled
        mouseCursorIndicator.setEnabled(enabled)
        AppLogger.shared.write(
            "MOUSE CURSOR INDICATOR phase=preference result=\(enabled ? "visible" : "hidden")"
        )
    }

    /// 只切换触摸反馈的可见性；指针移动、滚动、点击和悬停确认保持原逻辑。
    func setSiriRemoteCursorFeedbackVisible(_ visible: Bool) {
        settings.siriRemoteCursorFeedbackVisible = visible
        siriRemoteCursorFeedback.setVisualFeedbackEnabled(visible)
        AppLogger.shared.write(
            "APPLE REMOTE TOUCH FEEDBACK phase=preference result=\(visible ? "visible" : "hidden")"
        )
    }

    /// 只开关苹果遥控器触摸面；实体按键、语音、手机触控板和鼠标动作不受影响。
    func setSiriRemoteTouchEnabled(_ enabled: Bool) {
        settings.siriRemoteTouchEnabled = enabled
#if SAYALL_SIRI_REMOTE_ENABLED
        siriRemoteFeature.setTouchEnabled(enabled)
        if !enabled {
            siriRemoteCursorFeedback.cancelInteraction(reason: "touch_disabled")
        }
#endif
    }

    /// Start the Siri Remote audio pipeline from an explicit user action.
    /// Does not restart the HID adapter; callers that need it restart separately.
    @discardableResult
    private func startSiriRemoteAudioFromUserAction(source: String) -> Bool {
#if SAYALL_SIRI_REMOTE_ENABLED
        guard settings.siriRemoteEnabled else { return false }
        guard activePhysicalVoiceControlSource != .siriRemote || !isSiriRemoteHelperInstalled else {
            AppLogger.shared.write(
                "SIRI REMOTE ACTIVATION phase=skipped reason=voice_session_active " +
                    "component_installed=true"
            )
            return false
        }
        if siriRemoteSilentStartInFlight {
            pendingSiriRemoteUserActionSource = source
            settings.siriRemoteNeedsUserAction = false
            if siriRemoteAudioStatus == "disabled" || siriRemoteAudioStatus.hasPrefix("unavailable:") {
                siriRemoteAudioStatus = "preparing_hci"
            }
            AppLogger.shared.write(
                "SIRI REMOTE ACTIVATION phase=deferred result=waiting_for_revalidation source=\(source)"
            )
            return true
        }
        return performSiriRemoteUserInitiatedStart(source: source)
#else
        return false
#endif
    }

    @discardableResult
    private func performSiriRemoteUserInitiatedStart(source: String) -> Bool {
#if SAYALL_SIRI_REMOTE_ENABLED
        guard settings.siriRemoteEnabled else { return false }
        let audioStatusBeforeStart = siriRemoteAudioStatus
        settings.siriRemoteNeedsUserAction = false
        if siriRemoteAudioStatus == "disabled" || siriRemoteAudioStatus.hasPrefix("unavailable:") {
            siriRemoteAudioStatus = "preparing_hci"
        }
        if source == "voice_key" {
            AppLogger.shared.write(
                "APPLE REMOTE VOICE phase=recovering result=start_requested " +
                    "reason=siri_remote_activation_needed audio_status=\(audioStatusBeforeStart)"
            )
        }
        AppLogger.shared.write("SIRI REMOTE ACTIVATION phase=requested source=\(source)")
        siriRemoteAudioStartRequested = true
        siriRemoteFeature.start(userInitiated: true)
        return true
#else
        return false
#endif
    }

    /// Call only from enable/retry controls, never from startup or device discovery.
    func prepareSiriRemoteFromUserAction() {
#if SAYALL_SIRI_REMOTE_ENABLED
        guard startSiriRemoteAudioFromUserAction(source: "user_action") else { return }
        siriRemoteFeature.restart(customMappingEnabled: settings.customMappingEnabled)
#endif
    }

    /// After an app update (Sparkle or PKG), queue one user-initiated helper
    /// recovery behind the silent startup validation. If the helper is already
    /// current, the silent start succeeds and the queued recovery is discarded.
    /// If the helper is outdated, the silent start fails and the queued
    /// recovery installs or repairs it with administrator authorization.
    func recoverSiriRemoteAfterCompletedUpdate() {
#if SAYALL_SIRI_REMOTE_ENABLED
        guard SiriRemoteActivationPolicy.shouldRecoverAfterCompletedUpdate(
            enabled: settings.siriRemoteEnabled,
            onboardingComplete: settings.onboardingStep == .complete
        ) else { return }
        pendingSiriRemoteCompletedUpdateRecovery = true
        AppLogger.shared.write(
            "SIRI REMOTE ACTIVATION phase=completed_update result=checking " +
                "audio_status=\(siriRemoteAudioStatus)"
        )
        guard !siriRemoteSilentStartInFlight else { return }
        if prepareCompletedUpdateRecoveryIfNeeded(
            status: siriRemoteAudioStatus,
            isReady: siriRemoteAudioStatus == "ready",
            isUnavailable: siriRemoteAudioStatus.hasPrefix("unavailable:")
        ) {
            performSiriRemoteUserInitiatedStart(source: "completed_update")
        }
#endif
    }

    @discardableResult
    private func prepareCompletedUpdateRecoveryIfNeeded(
        status: String,
        isReady: Bool,
        isUnavailable: Bool
    ) -> Bool {
        guard pendingSiriRemoteCompletedUpdateRecovery else { return false }
        guard !SiriRemoteActivationPolicy.isCaptureNotReadyStatus(status) else { return false }
        if isReady {
            pendingSiriRemoteCompletedUpdateRecovery = false
            AppLogger.shared.write(
                "SIRI REMOTE ACTIVATION phase=completed_update result=helper_current"
            )
            return false
        }
        guard isUnavailable else { return false }
        guard SiriRemoteActivationPolicy.requiresHelperUpgrade(status) else {
            pendingSiriRemoteCompletedUpdateRecovery = false
            AppLogger.shared.write(
                "SIRI REMOTE ACTIVATION phase=completed_update result=not_helper_upgrade " +
                    "status=\(status)"
            )
            return false
        }
        AppLogger.shared.write(
            "SIRI REMOTE ACTIVATION phase=completed_update result=upgrade_requested"
        )
        if siriRemoteSilentStartInFlight {
            if pendingSiriRemoteUserActionSource == nil {
                pendingSiriRemoteCompletedUpdateRecovery = false
                pendingSiriRemoteUserActionSource = "completed_update"
            } else if pendingSiriRemoteUserActionSource != "voice_key" {
                pendingSiriRemoteCompletedUpdateRecovery = false
            }
            return false
        }
        pendingSiriRemoteCompletedUpdateRecovery = false
        return true
    }

    /// Applies the normalized Siri Remote audio status to host state.
    /// A ready pipeline clears a stale persisted authorization flag so an
    /// already-updated helper can recover without another manual click.
    func handleSiriRemoteAudioStatus(_ status: String) {
        guard settings.siriRemoteEnabled,
              !["ipc_ready", "capturing", "stopped"].contains(status) else { return }
        let isReady = SiriRemoteActivationPolicy.clearsNeedsUserAction(onStatus: status)
        let isUnavailable = status.hasPrefix("unavailable:")
        if isUnavailable, status.contains("authorization_") {
            settings.siriRemoteNeedsUserAction = true
            AppLogger.shared.write(
                "SIRI REMOTE AUDIO phase=failed result=needs_user_action reason=authorization_failed"
            )
        } else if isReady {
            if settings.siriRemoteNeedsUserAction {
                settings.siriRemoteNeedsUserAction = false
                AppLogger.shared.write(
                    "SIRI REMOTE ACTIVATION phase=recovered result=cleared source=ready"
                )
            }
            AppLogger.shared.write(
                "SIRI REMOTE AUDIO phase=ready result=capture_available"
            )
        }
        siriRemoteAudioStatus = status
        let shouldStartCompletedUpdateRecovery = prepareCompletedUpdateRecoveryIfNeeded(
            status: status,
            isReady: isReady,
            isUnavailable: isUnavailable
        )
        if isReady {
            retryPendingAppleRemoteVoiceCaptureIfNeeded()
        }
        if (isReady || isUnavailable),
           !SiriRemoteActivationPolicy.isCaptureNotReadyStatus(status) {
            finishSiriRemoteSilentStartIfNeeded(ready: isReady)
        }
        if shouldStartCompletedUpdateRecovery {
            performSiriRemoteUserInitiatedStart(source: "completed_update")
        }
        logSiriRemoteComponentState(trigger: "status")
        logRemoteCardStatusChanges()
    }

    private func finishSiriRemoteSilentStartIfNeeded(ready: Bool) {
        guard siriRemoteSilentStartInFlight else { return }
        siriRemoteSilentStartInFlight = false
        let pendingUpdateRecovery = pendingSiriRemoteCompletedUpdateRecovery
        guard !ready else {
            pendingSiriRemoteCompletedUpdateRecovery = false
            return
        }
        guard let source = pendingSiriRemoteUserActionSource else { return }
        pendingSiriRemoteUserActionSource = nil
        if source == "voice_key",
           appleRemoteVoiceDevices.isEmpty || pendingAppleRemoteVoiceStopRequested {
            AppLogger.shared.write(
                "SIRI REMOTE ACTIVATION phase=deferred result=dropped " +
                    "reason=voice_key_released source=voice_key"
            )
            if pendingUpdateRecovery {
                pendingSiriRemoteCompletedUpdateRecovery = false
                AppLogger.shared.write(
                    "SIRI REMOTE ACTIVATION phase=completed_update result=upgrade_requested"
                )
                performSiriRemoteUserInitiatedStart(source: "completed_update")
            }
            return
        }
        pendingSiriRemoteCompletedUpdateRecovery = false
        performSiriRemoteUserInitiatedStart(source: source)
    }

    /// 排一次原生键映射的恢复重试。
    ///
    /// - Parameter requiresReadyBridge: 蓝牙桥是否必须 ready。语音键持久化分支要求
    ///   ready；设备匹配失败引发的那次不要求——设备已经匹配说明它就在位，只是 HID
    ///   服务还没枚举出来，而重连时蓝牙桥恰好可能还没回到 ready。
    private func scheduleHIDMappingRecoveryIfNeeded(
        restartSiriRemote: Bool = true,
        requiresReadyBridge: Bool = true,
        verificationFailed: Bool = false
    ) {
        guard hidMappingRecoveryWorkItem == nil else { return }
        // 只在新增的校验失败路径上跳过"映射已关闭"：既有两条路径的重排条件保持不变。
        if verificationFailed, !settings.customMappingEnabled { return }
        let hasMatchingServices = voiceFunctionMapper.hasMatchingServices
        let delay: TimeInterval?
        if verificationFailed {
            delay = HIDMappingRecoveryPolicy.verificationFailedRetryDelay(
                forAttempt: hidVerificationRecoveryAttempt,
                started: started
            )
        } else if requiresReadyBridge {
            delay = HIDMappingRecoveryPolicy.retryDelay(
                forAttempt: hidMappingRecoveryAttempt,
                started: started,
                readyBridgeCount: readyBluetoothBridgeCount,
                hasMatchingServices: hasMatchingServices
            )
        } else {
            delay = HIDMappingRecoveryPolicy.deviceVerificationRetryDelay(
                forAttempt: hidMappingRecoveryAttempt,
                started: started,
                hasMatchingServices: hasMatchingServices
            )
        }
        guard let delay else {
            if verificationFailed,
               started,
               hidVerificationRecoveryAttempt == HIDMappingRecoveryPolicy.retryDelays.count {
                AppLogger.shared.write(
                    "HID MAPPING RECOVERY exhausted attempts=\(hidVerificationRecoveryAttempt) " +
                        "ready_bridges=\(readyBluetoothBridgeCount) trigger=mapping_not_verified"
                )
            } else if started,
                      !hasMatchingServices,
                      hidMappingRecoveryAttempt == HIDMappingRecoveryPolicy.retryDelays.count {
                AppLogger.shared.write(
                    "HID MAPPING RECOVERY exhausted attempts=\(hidMappingRecoveryAttempt) " +
                        "ready_bridges=\(readyBluetoothBridgeCount) " +
                        "trigger=\(Self.hidMappingRecoveryTrigger(requiresReadyBridge))"
                )
            }
            return
        }

        let attempt = (verificationFailed ? hidVerificationRecoveryAttempt : hidMappingRecoveryAttempt) + 1
        if verificationFailed {
            hidVerificationRecoveryAttempt = attempt
            hidMappingRecoveryVerificationPending = true
        } else {
            hidMappingRecoveryAttempt = attempt
        }
        hidMappingRecoveryGeneration &+= 1
        let generation = hidMappingRecoveryGeneration
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.hidMappingRecoveryGeneration == generation else { return }
            self.hidMappingRecoveryWorkItem = nil
            self.hidMappingRecoveryVerificationPending = false
            guard self.started,
                  !requiresReadyBridge || self.readyBluetoothBridgeCount > 0,
                  verificationFailed || !self.voiceFunctionMapper.hasMatchingServices
            else {
                self.cancelHIDMappingRecovery(reason: "conditions_changed")
                return
            }
            AppLogger.shared.write(
                "HID MAPPING RECOVERY applying attempt=\(attempt) " +
                    "ready_bridges=\(self.readyBluetoothBridgeCount) " +
                    "trigger=\(verificationFailed ? "mapping_not_verified" : Self.hidMappingRecoveryTrigger(requiresReadyBridge))"
            )
            self.applyHIDSettings(restartSiriRemote: restartSiriRemote)
            // 校验失败类的重试不在这里自我续排：成功由 connected 状态收尾，
            // 再次失败由新的回调重新排程，避免与 `completeHIDMappingRecoveryIfNeeded` 互相重置成死循环。
            if !verificationFailed, !self.voiceFunctionMapper.hasMatchingServices {
                self.scheduleHIDMappingRecoveryIfNeeded(
                    restartSiriRemote: restartSiriRemote,
                    requiresReadyBridge: requiresReadyBridge
                )
            }
        }
        hidMappingRecoveryWorkItem = workItem
        AppLogger.shared.write(
            "HID MAPPING RECOVERY scheduled attempt=\(attempt) " +
                "delay_ms=\(Int(delay * 1_000)) ready_bridges=\(readyBluetoothBridgeCount) " +
                "trigger=\(verificationFailed ? "mapping_not_verified" : Self.hidMappingRecoveryTrigger(requiresReadyBridge))"
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    /// 一次成功接管（含"旁听但已中和"）会收尾校验失败类重试，避免计数跨会话累积。
    private func noteHIDMappingVerifiedConnected() {
        guard hidVerificationRecoveryAttempt > 0 else { return }
        let attempts = hidVerificationRecoveryAttempt
        hidVerificationRecoveryAttempt = 0
        if hidMappingRecoveryVerificationPending {
            hidMappingRecoveryVerificationPending = false
            hidMappingRecoveryGeneration &+= 1
            hidMappingRecoveryWorkItem?.cancel()
            hidMappingRecoveryWorkItem = nil
        }
        AppLogger.shared.write(
            "HID MAPPING RECOVERY completed attempts=\(attempts) trigger=mapping_not_verified"
        )
    }

    private static func hidMappingRecoveryTrigger(_ requiresReadyBridge: Bool) -> String {
        requiresReadyBridge ? "bridge_ready" : "device_verification"
    }

    private func completeHIDMappingRecoveryIfNeeded() {
        guard voiceFunctionMapper.hasMatchingServices,
              hidMappingRecoveryWorkItem != nil || hidMappingRecoveryAttempt > 0
        else { return }
        let attempts = hidMappingRecoveryAttempt
        hidMappingRecoveryGeneration &+= 1
        hidMappingRecoveryWorkItem?.cancel()
        hidMappingRecoveryWorkItem = nil
        hidMappingRecoveryAttempt = 0
        AppLogger.shared.write(
            "HID MAPPING RECOVERY completed attempts=\(attempts) " +
                "matched=\(voiceFunctionMapper.matchedServiceCount)"
        )
    }

    private func cancelHIDMappingRecovery(reason: String) {
        guard hidMappingRecoveryWorkItem != nil || hidMappingRecoveryAttempt > 0 else { return }
        let attempts = hidMappingRecoveryAttempt
        hidMappingRecoveryGeneration &+= 1
        hidMappingRecoveryWorkItem?.cancel()
        hidMappingRecoveryWorkItem = nil
        hidMappingRecoveryAttempt = 0
        AppLogger.shared.write(
            "HID MAPPING RECOVERY cancelled reason=\(reason) attempts=\(attempts)"
        )
    }

    /// 唤醒后直接补写语音键映射，不等蓝牙桥跃迁。
    ///
    /// 只做映射这一件事，不重建 HID 监视、不重启 Siri Remote / Chromecast：
    /// 唤醒时蓝牙可能还在恢复，重建监视只会增加 `HID START` 重复注册的风险。
    ///
    /// 四次尝试全部执行，不因某一次写入成功提前停止：唤醒初期可能先枚举到睡眠前的
    /// 旧服务，写入"成功"后系统才重建出真正在用的服务；提前停止会漏掉后者。
    private func scheduleVoiceFunctionMappingWakeRecovery() {
        guard voiceWakeRecoveryWorkItem == nil else { return }
        guard let delay = VoiceFunctionMappingWakeRecoveryPolicy.retryDelay(
            forAttempt: voiceWakeRecoveryAttempt,
            started: started
        ) else {
            if started, voiceWakeRecoveryAttempt >= VoiceFunctionMappingWakeRecoveryPolicy.retryDelays.count {
                AppLogger.shared.write(
                    "VOICE FN MAPPING wake_recovery phase=exhausted attempts=\(voiceWakeRecoveryAttempt)"
                )
            }
            return
        }
        let attempt = voiceWakeRecoveryAttempt + 1
        voiceWakeRecoveryAttempt = attempt
        voiceWakeRecoveryGeneration &+= 1
        let generation = voiceWakeRecoveryGeneration
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.voiceWakeRecoveryGeneration == generation else { return }
            self.voiceWakeRecoveryWorkItem = nil
            guard self.started,
                  self.settings.customMappingEnabled,
                  !self.systemAudioSuspensionState.isSuspended
            else {
                self.cancelVoiceFunctionMappingWakeRecovery(reason: "conditions_changed")
                return
            }
            // 语音进行中改写 `UserKeyMapping` 可能打断已经按住的 Fn；
            // 这一次按下也来不及补救，直接放弃整条补写链。
            guard !VoiceMappingHealthPolicy.voiceKeyIsActive(
                isStreaming: self.isStreaming,
                bluetoothVoiceActive: self.bluetoothVoiceActive,
                isVoiceKeyHeld: self.voiceKeyLatch.isHeld,
                isVoiceUsageActive: self.isVoiceUsageActive
            ) else {
                self.cancelVoiceFunctionMappingWakeRecovery(reason: "voice_active")
                return
            }
            let applied = self.applyVoiceFunctionMappingAfterWake()
            AppLogger.shared.write(
                "VOICE FN MAPPING wake_recovery phase=applied attempt=\(attempt) " +
                    "result=\(applied ? "write_observed" : "not_applied") " +
                    "mode=\(self.settings.voiceKeyMode.rawValue) " +
                    "matched=\(self.voiceFunctionMapper.matchedServiceCount) native_delivery=unknown"
            )
            if self.voiceWakeRecoveryAttempt < VoiceFunctionMappingWakeRecoveryPolicy.retryDelays.count {
                self.scheduleVoiceFunctionMappingWakeRecovery()
            } else {
                self.voiceWakeRecoveryAttempt = 0
                AppLogger.shared.write(
                    "VOICE FN MAPPING wake_recovery phase=completed attempts=\(attempt) " +
                        "last_result=\(applied ? "write_observed" : "not_applied")"
                )
            }
        }
        voiceWakeRecoveryWorkItem = workItem
        AppLogger.shared.write(
            "VOICE FN MAPPING wake_recovery phase=scheduled attempt=\(attempt) " +
                "delay_ms=\(Int(delay * 1_000))"
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func applyVoiceFunctionMappingAfterWake() -> Bool {
        // 与 `applyHIDSettings` 的模式判定保持一致：Fn 点按模式需要中和物理按键，
        // 非 Fn 模式同样中和后由软件注入。
        let neutralize = VoiceMappingHealthPolicy.expectedNeutralize(
            voiceKeyMode: settings.voiceKeyMode,
            fnTapModeEnabled: settings.voiceFnTapModeEnabled,
            softwareFnHoldEnabled: softwareFnHoldRequested
        )
        // 与 `applyHIDSettings` 的顺序一致：先写语音键映射，再准备普通键原生中和。
        // 同一张 `UserKeyMapping` 表被重置时两者都会丢失；如果只恢复语音映射，
        // 语音正常但 OK 等普通键会回退到遥控器默认行为。
        voiceFunctionMapper.apply(
            suppressPowerKey: false,
            neutralizeVoiceKey: neutralize,
            preservePowerKeyMapping: true
        )
        let nativePrepared = reapplyNativeKeyMappings()
        if settings.customMappingEnabled, !nativePrepared {
            scheduleNativeKeyMappingRepair()
        } else if nativePrepared {
            cancelNativeKeyMappingRepair(reason: "verified")
        }
        return voiceFunctionMapper.isApplied && nativePrepared
    }

    private var isVoiceUsageActive: Bool {
        !activeVoiceUsageProfileIDs.isEmpty || hasUnidentifiedVoiceUsage
    }

    private func noteVoiceUsage(profileID: UUID?, isDown: Bool) {
        if let profileID {
            if isDown {
                activeVoiceUsageProfileIDs.insert(profileID)
            } else {
                activeVoiceUsageProfileIDs.remove(profileID)
            }
        } else {
            hasUnidentifiedVoiceUsage = isDown
        }
        guard !isDown else {
            voiceMappingCheckWorkItem?.cancel()
            voiceMappingCheckWorkItem = nil
            return
        }
        scheduleVoiceMappingCheck()
    }

    private func scheduleVoiceMappingCheck() {
        voiceMappingCheckWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.voiceMappingCheckWorkItem = nil
            guard self.started else { return }
            self.resumeXiaomiFnRouteIfNeeded()
            self.verifyVoiceMappingAfterVoiceUsage()
        }
        voiceMappingCheckWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + VoiceMappingHealthPolicy.repairDelay,
            execute: workItem
        )
    }

    private func verifyVoiceMappingAfterVoiceUsage() {
        guard started, HardwareMappingWriteAuthorization.isAuthorized else { return }
        guard !voiceFnTapSession.requiresCleanupBeforeMapping else {
            cancelVoiceMappingRepair(reason: "mapping_cleanup")
            return
        }
        if let voiceMappingLastRepairAt,
           Date().timeIntervalSince(voiceMappingLastRepairAt) < VoiceMappingHealthPolicy.repairCooldown {
            if !voiceMappingCooldownLogged {
                voiceMappingCooldownLogged = true
                AppLogger.shared.write(
                    "VOICE FN MAPPING health phase=check result=deferred reason=cooldown"
                )
            }
            return
        }
        let expectedNeutralize = VoiceMappingHealthPolicy.expectedNeutralize(
            voiceKeyMode: settings.voiceKeyMode,
            fnTapModeEnabled: settings.voiceFnTapModeEnabled,
            softwareFnHoldEnabled: softwareFnHoldRequested
        )
        let verification = voiceFunctionMapper.verify(
            expectedNeutralized: expectedNeutralize
        )
        guard verification.hasServices else {
            cancelVoiceMappingRepair(reason: "no_service")
            return
        }
        guard !verification.isHealthy else {
            cancelVoiceMappingRepair(reason: "healthy")
            return
        }
        voiceMappingRepairPending = true
        voiceMappingRepairAttempt = 0
        AppLogger.shared.write(
            "VOICE FN MAPPING health phase=check result=mismatched trigger=voice_usage " +
                "expected=\(expectedNeutralize ? "neutralized" : "fn") " +
                "services=\(verification.serviceCount) verified=\(verification.verifiedCount)"
        )
        scheduleVoiceMappingRepair()
    }

    private func scheduleVoiceMappingRepair() {
        voiceMappingRepairWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.voiceMappingRepairWorkItem = nil
            guard self.started, self.voiceMappingRepairPending else { return }
            switch VoiceMappingHealthPolicy.repairDisposition(
                isStreaming: self.isStreaming,
                isVoiceUsageActive: self.isVoiceUsageActive || (self.automaticFnHoldEnabled && self.xiaomiMappingBusy),
                lastRepairAt: self.voiceMappingLastRepairAt,
                now: Date()
            ) {
            case .deferVoiceActive:
                self.voiceMappingRepairAttempt += 1
                guard self.voiceMappingRepairAttempt <= VoiceMappingHealthPolicy.maximumActiveDeferrals else {
                    self.cancelVoiceMappingRepair(reason: "voice_active_timeout")
                    return
                }
                self.scheduleVoiceMappingRepair()
            case .deferCooldown:
                self.cancelVoiceMappingRepair(reason: "cooldown")
            case .proceed:
                self.performVoiceMappingRepair()
            }
        }
        voiceMappingRepairWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + VoiceMappingHealthPolicy.repairDelay,
            execute: workItem
        )
    }

    private func performVoiceMappingRepair() {
        guard started, HardwareMappingWriteAuthorization.isAuthorized else {
            cancelVoiceMappingRepair(reason: "not_authorized")
            return
        }
        let expectedNeutralize = VoiceMappingHealthPolicy.expectedNeutralize(
            voiceKeyMode: settings.voiceKeyMode,
            fnTapModeEnabled: settings.voiceFnTapModeEnabled,
            softwareFnHoldEnabled: softwareFnHoldRequested
        )
        let before = voiceFunctionMapper.verify(
            expectedNeutralized: expectedNeutralize
        )
        guard before.hasServices, !before.isHealthy else {
            cancelVoiceMappingRepair(reason: before.hasServices ? "already_healthy" : "no_service")
            return
        }
        voiceMappingRepairPending = false
        voiceMappingRepairAttempt = 0
        voiceMappingLastRepairAt = Date()
        voiceMappingCooldownLogged = false
        AppLogger.shared.write(
            "VOICE FN MAPPING health phase=repair result=started trigger=voice_usage " +
                "expected=\(expectedNeutralize ? "neutralized" : "fn") " +
                "services=\(before.serviceCount) verified=\(before.verifiedCount)"
        )
        let applied = voiceFunctionMapper.apply(
            suppressPowerKey: false,
            neutralizeVoiceKey: expectedNeutralize,
            preservePowerKeyMapping: true
        )
        let nativePrepared = reapplyNativeKeyMappings()
        if settings.customMappingEnabled, !nativePrepared {
            scheduleNativeKeyMappingRepair()
        } else if nativePrepared {
            cancelNativeKeyMappingRepair(reason: "verified")
        }
        let after = voiceFunctionMapper.verify(
            expectedNeutralized: expectedNeutralize
        )
        let voiceMappingEnabled = expectedNeutralize
            ? after.isHealthy
            : after.verifiedCount > 0
        let repairResult = after.isHealthy
            ? "repaired"
            : (voiceMappingEnabled ? "partial" : "repair_failed")
        if !isStreaming {
            isVoiceTriggerEnabled = voiceMappingEnabled
            voiceShortcutStatus = LocalizedMessage(
                voiceMappingEnabled
                    ? "voice_button.status.\(settings.voiceKeyMode.rawValue)_enabled"
                    : "voice_button.status.waiting"
            )
        }
        AppLogger.shared.write(
            "VOICE FN MAPPING health phase=repair result=\(repairResult) " +
                "trigger=voice_usage expected=\(expectedNeutralize ? "neutralized" : "fn") " +
                "services=\(after.serviceCount) verified=\(after.verifiedCount) " +
                "enabled=\(voiceMappingEnabled) write_observed=\(applied) " +
                "native_mapping=\(nativePrepared ? "verified" : "failed") native_delivery=unknown"
        )
    }

    @discardableResult
    private func reapplyNativeKeyMappings() -> Bool {
        var monitors = Array(hidMonitors.values)
        if let discoveryHIDMonitor {
            monitors.append(discoveryHIDMonitor)
        }
        guard !monitors.isEmpty else { return !settings.customMappingEnabled }
        return monitors.reduce(true) { result, monitor in
            // 恢复路径已有自己的有限重试预算；这里不再触发设备验收失败回调，
            // 避免同一失败同时排起 `applyHIDSettings` 重建链。
            monitor.prepareNativeKeyMapping(notifyOnFailure: false) && result
        }
    }

    private func scheduleNativeKeyMappingRepair() {
        guard nativeMappingRepairWorkItem == nil else { return }
        guard let delay = VoiceMappingHealthPolicy.nativeMappingRetryDelay(
            forAttempt: nativeMappingRepairAttempt
        ) else {
            if nativeMappingRepairAttempt >= VoiceMappingHealthPolicy.nativeMappingRetryDelays.count {
                let attempts = nativeMappingRepairAttempt
                nativeMappingRepairAttempt = 0
                AppLogger.shared.write(
                    "HID NATIVE MAPPING recovery phase=exhausted attempts=\(attempts)"
                )
            }
            return
        }
        nativeMappingRepairAttempt += 1
        let attempt = nativeMappingRepairAttempt
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.nativeMappingRepairWorkItem = nil
            guard self.started,
                  self.settings.customMappingEnabled,
                  !VoiceMappingHealthPolicy.voiceKeyIsActive(
                      isStreaming: self.isStreaming,
                      bluetoothVoiceActive: self.bluetoothVoiceActive,
                      isVoiceKeyHeld: self.voiceKeyLatch.isHeld,
                      isVoiceUsageActive: self.isVoiceUsageActive
                  )
            else {
                self.cancelNativeKeyMappingRepair(reason: "conditions_changed")
                return
            }
            let prepared = self.reapplyNativeKeyMappings()
            AppLogger.shared.write(
                "HID NATIVE MAPPING recovery phase=attempted attempt=\(attempt) " +
                    "result=\(prepared ? "verified" : "failed")"
            )
            if prepared {
                self.cancelNativeKeyMappingRepair(reason: "verified")
            } else {
                self.scheduleNativeKeyMappingRepair()
            }
        }
        nativeMappingRepairWorkItem = workItem
        AppLogger.shared.write(
            "HID NATIVE MAPPING recovery phase=scheduled attempt=\(attempt) " +
                "delay_ms=\(Int(delay * 1_000))"
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func cancelNativeKeyMappingRepair(reason: String) {
        guard nativeMappingRepairWorkItem != nil || nativeMappingRepairAttempt > 0 else { return }
        let attempts = nativeMappingRepairAttempt
        nativeMappingRepairWorkItem?.cancel()
        nativeMappingRepairWorkItem = nil
        nativeMappingRepairAttempt = 0
        AppLogger.shared.write(
            "HID NATIVE MAPPING recovery phase=cancelled reason=\(reason) attempts=\(attempts)"
        )
    }

    private func cancelVoiceMappingRepair(reason: String) {
        guard voiceMappingRepairWorkItem != nil || voiceMappingRepairPending else { return }
        voiceMappingRepairWorkItem?.cancel()
        voiceMappingRepairWorkItem = nil
        voiceMappingRepairPending = false
        voiceMappingRepairAttempt = 0
        AppLogger.shared.write(
            "VOICE FN MAPPING health phase=cancelled reason=\(reason)"
        )
    }

    private func resetVoiceMappingRepairState(reason: String) {
        cancelVoiceMappingRepair(reason: reason)
        cancelNativeKeyMappingRepair(reason: reason)
        voiceMappingCheckWorkItem?.cancel()
        voiceMappingCheckWorkItem = nil
        voiceMappingCooldownLogged = false
        activeVoiceUsageProfileIDs.removeAll()
        hasUnidentifiedVoiceUsage = false
    }

    private func cancelVoiceFunctionMappingWakeRecovery(reason: String) {
        guard voiceWakeRecoveryWorkItem != nil || voiceWakeRecoveryAttempt > 0 else { return }
        let attempts = voiceWakeRecoveryAttempt
        voiceWakeRecoveryGeneration &+= 1
        voiceWakeRecoveryWorkItem?.cancel()
        voiceWakeRecoveryWorkItem = nil
        voiceWakeRecoveryAttempt = 0
        AppLogger.shared.write(
            "VOICE FN MAPPING wake_recovery phase=cancelled reason=\(reason) attempts=\(attempts)"
        )
    }

    private func startHIDMonitors(powerKeySuppressed: Bool) {
        stopHIDMonitors()
        let backOnlyMode = !settings.customMappingEnabled && (
            settings.onboardingControlMethod == .physicalRemote ||
            settings.onboardingRemoteAvailability == .hasRemote ||
            settings.remoteDeviceProfiles.contains { $0.hidFingerprint != nil }
        )
        hidPowerKeySuppressed = powerKeySuppressed
        // The power-key suppressor's location IDs describe native-event
        // suppression. They are not an identity allowlist for the HID device
        // or its reports. Reusing them here rejected valid RC001 devices after
        // reconnect, so production HID routing must not apply that filter.
        hidAllowedLocationIDs = nil
        AppLogger.shared.write(
            "HID LOCATION_GATING mode=disabled reason=power_suppression_ids_are_not_device_identity"
        )
        guard settings.customMappingEnabled || backOnlyMode else {
            hidStatus = LocalizedMessage("button_mapping.status.system_managed")
            return
        }
        if settings.customMappingEnabled { _ = hidEventSuppressor.start() }
        for profile in settings.remoteDeviceProfiles {
            // 苹果遥控器与 Chromecast 都由各自的私有链路驱动；它们的档案不能被小米 HID
            // 发现链路当成候选，否则会给一个不存在的小米设备建监视器。
            guard !profile.model.usesPrivateAdapter,
                  let fingerprint = profile.hidFingerprint
            else { continue }
            let monitor = makeHIDMonitor(
                profileID: profile.id,
                targetFingerprint: fingerprint
            )
            hidMonitors[fingerprint] = monitor
            monitor.start(
                powerKeySuppressed: powerKeySuppressed,
                allowedLocationIDs: nil,
                allowBackOnly: backOnlyMode
            )
        }
        startHIDDiscoveryIfNeeded(allowBackOnly: backOnlyMode)
    }

    /// discovery monitor 提升为 profile monitor 后，不复用可能已经静默的旧回调。
    ///
    /// 现场日志显示提升后的 device 与 manager 回调可以同时停止；此时新 discovery
    /// 只会把同一指纹当作 excluded。异步重建一组全新的 profile monitor，让
    /// IOHIDManager 和 device callback 重新绑定，同时保留当前这次按键的执行结果。
    private func scheduleHIDMonitorRebuildAfterDiscoveryAdoption() {
        hidMonitorRebuildPending = false
        hidMonitorRebuildWorkItem?.cancel()
        guard HIDMonitorRebuildPolicy.shouldSchedule(
            started: started,
            customMappingEnabled: settings.customMappingEnabled,
            isStreaming: isStreaming
        ) else {
            if started, settings.customMappingEnabled, isStreaming {
                hidMonitorRebuildPending = true
                AppLogger.shared.write("HID MONITOR REBUILD phase=deferred reason=voice_active")
            }
            return
        }

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard HIDMonitorRebuildPolicy.shouldSchedule(
                started: self.started,
                customMappingEnabled: self.settings.customMappingEnabled,
                isStreaming: self.isStreaming
            ) else {
                if self.started, self.settings.customMappingEnabled, self.isStreaming {
                    self.hidMonitorRebuildPending = true
                    AppLogger.shared.write(
                        "HID MONITOR REBUILD phase=deferred reason=voice_active"
                    )
                }
                return
            }
            AppLogger.shared.write("HID MONITOR REBUILD phase=started reason=discovery_adoption")
            self.startHIDMonitors(powerKeySuppressed: self.hidPowerKeySuppressed)
            AppLogger.shared.write("HID MONITOR REBUILD phase=completed reason=discovery_adoption")
        }
        hidMonitorRebuildWorkItem = workItem
        DispatchQueue.main.async(execute: workItem)
    }

    // A controller per physical or companion source keeps simultaneous holds isolated.
    private var configuredButtonInteractions: [String: RemoteButtonInteractionController] = [:]
    private var configuredButtonInteractionOwners: [String: UUID] = [:]

    private func buttonInteractionSnapshot(_ button: RemoteButton, profileID: UUID?) -> RemoteButtonInteractionSnapshot {
        var snapshot = settings.interactionSnapshot(for: button, profileID: profileID) { [self] trigger in
            macroFeature.hasActiveBinding(profileID: profileID, button: button, trigger: trigger) &&
                settings.configuredActionOverride?(profileID, button, trigger) == nil
        }
        let resolved = resolvedHoldActions(device: profileID, button: button)
        snapshot.holdableSingle = resolved.single
        snapshot.holdableLong = resolved.long
        if let mode = snapshot.mode, mode.isHoldDown, !snapshot.blockers(for: mode).isEmpty {
            snapshot.mode = .once
        }
        return snapshot
    }

    /// 按住执行按当前生效的方案解析：方案覆盖的动作优先，其次基础映射。
    private func resolvedHoldActions(
        device: UUID?,
        button: RemoteButton
    ) -> (single: ConfiguredButtonAction, long: ConfiguredButtonAction) {
        let scheme = macroFeature.activeMappingProfileID(device: device)
        func resolve(_ trigger: ButtonTrigger) -> ConfiguredButtonAction {
            if let scheme, let binding = macroFeature.profileBinding(
                device: device, profile: scheme, button: button, trigger: trigger
            ) {
                return binding
            }
            return settings.configuredAction(for: button, trigger: trigger, profileID: device)
        }
        return (resolve(.singleClick), resolve(.longPress))
    }

    private func handleConfiguredButtonInteraction(_ phase: RemoteButtonPhase, button: RemoteButton,
        profileID: UUID?, source: String,
        perform: @escaping (ButtonTrigger, ConfiguredButtonAction) -> Bool) {
        let controller = configuredButtonInteractions[source] ?? RemoteButtonInteractionController()
        configuredButtonInteractions[source] = controller
        configuredButtonInteractionOwners[source] = profileID
        let bindingSnapshot = buttonInteractionSnapshot(button, profileID: profileID)
        var snapshot = bindingSnapshot
        let repeated = snapshot.mode == .repeatLong ? snapshot.long : snapshot.single
        snapshot.repeatAllowed = HIDRemoteMonitor.shouldRepeat(configured: repeated,
            frontmostBundleIdentifier: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        let target = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let requiresAccessibility = [snapshot.single, snapshot.double, snapshot.long].contains {
                !$0.action.isAppInternal && $0.action != .disabled
            }
        controller.handle(phase, button: button, snapshot: snapshot,
            valid: { [weak self] in
                guard let self else { return false }
                return (!requiresAccessibility || KeyboardInjector.isAccessibilityTrusted) && !self.macroFeature.isEditorActive &&
                    NSWorkspace.shared.frontmostApplication?.processIdentifier == target &&
                    bindingSnapshot.hasSameBinding(as: self.buttonInteractionSnapshot(button, profileID: profileID))
            }, perform: perform, beginHold: { [weak self] configured in
                self?.beginHeldKeyExecution(configured) ?? false
            }, endHold: { [weak self] reason in
                self?.endHeldKeyExecution(reason: reason)
            }, beginMotion: { [weak self] button, configured in
                guard let self, let direction = configured.action.mouseMoveDirection else { return nil }
                return self.mousePointerMotion.begin(
                    button: button,
                    direction: direction,
                    distance: configured.resolvedMouseMoveDistance
                )
            }, endMotion: { [weak self] token, reason in
                self?.mousePointerMotion.end(token, reason: reason)
            })
    }

    private func cancelConfiguredButtonInteractions(source: String? = nil, reason: String) {
        if let source {
            configuredButtonInteractions.removeValue(forKey: source)?.cancelAll(reason: reason)
            configuredButtonInteractionOwners.removeValue(forKey: source)
        } else {
            configuredButtonInteractions.values.forEach { $0.cancelAll(reason: reason) }
            configuredButtonInteractions.removeAll()
            configuredButtonInteractionOwners.removeAll()
        }
    }

    private func cancelButtonMappingInteractions(
        device: UUID?,
        includeCompanionSources: Bool = true,
        reason: String = "mapping_changed"
    ) {
        for source in configuredButtonInteractions.keys.filter({ configuredButtonInteractionOwners[$0] == device }) {
            cancelConfiguredButtonInteractions(source: source, reason: reason)
        }
        hidMonitors.values.filter { $0.profileID == device }.forEach { $0.cancelMappingInteractions() }
        if discoveryHIDMonitor?.profileID == device { discoveryHIDMonitor?.cancelMappingInteractions() }
        if includeCompanionSources, settings.selectedRemoteProfileID == device {
            resetMobileButtonGestures(source: .nearbyPhone)
            resetMobileButtonGestures(source: .webRemote)
        }
        #if SAYALL_CHROMECAST_ENABLED
        if chromecastProfileID == device { resetChromecastButtonState(reason: reason) }
        #endif
        #if SAYALL_SIRI_REMOTE_ENABLED
        let devices = appleRemoteProfileIDs.filter { $0.value == device }.map(\.key)
        if appleRemoteAppSwitcherProfileID == device, appleRemoteAppSwitcherSession.isActive {
            finishAppleRemoteAppSwitcher(reason: reason, confirmed: false)
        }
        for siriDevice in devices {
            let doubleKeys = appleRemoteDoubleClickTimers.keys.filter { $0.device == siriDevice }
            doubleKeys.forEach { appleRemoteDoubleClickTimers.removeValue(forKey: $0)?.cancel() }
            let longKeys = appleRemoteLongPressTimers.keys.filter { $0.device == siriDevice }
            longKeys.forEach { appleRemoteLongPressTimers.removeValue(forKey: $0)?.cancel() }
            let repeatKeys = appleRemoteRepeatTimers.keys.filter { $0.device == siriDevice }
            repeatKeys.forEach { cancelAppleRemoteRepeat(for: $0.button, device: siriDevice, reason: reason) }
            appleRemoteGestureRecognizers.removeValue(forKey: siriDevice)
            appleRemoteActiveButtons.removeValue(forKey: siriDevice)
        }
        refreshAppleRemoteActiveButtons()
        #endif
        AppLogger.shared.write(
            "BUTTON CONFIGURATION phase=completed result=interactions_cancelled " +
                "reason=\(reason) companion_sources=\(includeCompanionSources)"
        )
    }

    private func stopHIDMonitors() {
        membershipFeature.closeRemoteModes(reason: "hid_monitors_stopped")
        mousePointerMotion.stopAll(reason: "hid_monitors_stopped")
        hidMonitors.values.forEach { $0.stop() }
        discoveryHIDMonitor?.stop()
        hidMonitors.removeAll()
        remoteButtonReadiness.removeAll()
        discoveryHIDMonitor = nil
        hidEventSuppressor.stop()
        activeRemoteButtons = []
    }

    private func startHIDDiscoveryIfNeeded(allowBackOnly: Bool = false) {
        guard (settings.customMappingEnabled || allowBackOnly), discoveryHIDMonitor == nil else { return }
        let monitor = makeHIDMonitor(
            profileID: nil,
            targetFingerprint: nil,
            excludedFingerprints: { [weak self] in
                guard let self else { return [] }
                return Set(self.hidMonitors.keys)
            }
        )
        discoveryHIDMonitor = monitor
        monitor.start(
            powerKeySuppressed: hidPowerKeySuppressed,
            allowedLocationIDs: nil,
            allowBackOnly: allowBackOnly
        )
    }

    private func makeHIDMonitor(
        profileID: UUID?,
        targetFingerprint: String?,
        excludedFingerprints: @escaping () -> Set<String> = { [] }
    ) -> HIDRemoteMonitor {
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            targetFingerprint: targetFingerprint,
            excludedFingerprints: excludedFingerprints,
            eventSuppressor: hidEventSuppressor,
            ownsEventSuppressor: false,
            actionPerformer: { [weak self] button, _, configured in
                self?.performExternalConfiguredAction(
                    configured,
                    openingButton: button
                ) ?? false
            },
            holdBeginPerformer: { [weak self] configured in
                self?.beginHeldKeyExecution(configured) ?? false
            },
            holdEndPerformer: { [weak self] reason in
                self?.endHeldKeyExecution(reason: reason)
            },
            holdTargetResolver: { [weak self] device, button in
                self?.resolvedHoldActions(device: device, button: button)
            },
            overrideActionPerformer: { [weak self] profileID, button, trigger in
                self?.performButtonProfileBoundAction(
                    profileID: profileID,
                    button: button,
                    trigger: trigger,
                    source: Self.commonPhraseHIDSource(profileID)
                ) == true
            },
            hasOverrideBinding: { [weak self] profileID, button, trigger in
                self?.macroFeature.hasActiveBinding(
                    profileID: profileID,
                    button: button,
                    trigger: trigger
                ) == true
            },
            // Same order as launch (`applyVoiceFunctionMapping`): the voice mapping
            // is written first, the ordinary keys second. The voice mapping is not
            // written while the voice key is held, because a device can be
            // activated again at that time. For the same reason, an active voice
            // session only rewrites ordinary mappings when the readback differs:
            // writing the merged table again can interrupt the held key.
            prepareNativeKeys: { [weak self] in
                guard let self else { return false }
                let voiceActive = VoiceMappingHealthPolicy.voiceKeyIsActive(
                    isStreaming: self.isStreaming,
                    bluetoothVoiceActive: self.bluetoothVoiceActive,
                    isVoiceKeyHeld: self.voiceKeyLatch.isHeld,
                    isVoiceUsageActive: self.isVoiceUsageActive || self.startingXiaomiVoice
                )
                if !voiceActive {
                    self.voiceFunctionMapper.apply(
                        suppressPowerKey: false,
                        neutralizeVoiceKey: VoiceMappingHealthPolicy.expectedNeutralize(
                            voiceKeyMode: self.settings.voiceKeyMode,
                            fnTapModeEnabled: self.settings.voiceFnTapModeEnabled,
                            softwareFnHoldEnabled: self.softwareFnHoldRequested
                        ),
                        preservePowerKeyMapping: true
                    )
                }
                return self.remoteNativeKeyMapper.prepare(
                    rewriteMatchingMappings: !voiceActive
                )
            },
            restoreNativeKeys: { [weak self] in self?.remoteNativeKeyMapper.restore() }
        )
        // 设备匹配先于 HID 服务可枚举：重连时校验只跑一次就会得到 no_service，
        // 不排一次重试的话设备永久不被接管，语音键的 F5→Fn 映射也再不会写回去。
        monitor.onNativeMappingVerificationFailed = { [weak self] in
            self?.scheduleHIDMappingRecoveryIfNeeded(
                restartSiriRemote: false,
                requiresReadyBridge: false,
                verificationFailed: true
            )
        }
        monitor.claimsRuntimeButton = { [weak self] profileID, button in
            if MainActor.assumeIsolated({ self?.functionPanel.isPresented == true }) {
                return true
            }
            return self?.claimsButtonGestureLearning(profileID: profileID) == true ||
            self?.membershipFeature.claimsRemoteMode(
                button: button.rawValue,
                source: Self.commonPhraseHIDSource(profileID)
            ) == true ||
            self?.membershipFeature.claimsCommonPhrase(
                button: button.rawValue,
                source: Self.commonPhraseHIDSource(profileID)
            ) == true
        }
        monitor.onRuntimeButton = { [weak self] profileID, button, phase, timestampMilliseconds in
            if let self,
               MainActor.assumeIsolated({
                   self.functionPanel.handle(button: button, phase: phase, source: "hid")
               }) {
                return true
            }
            if self?.handleButtonGestureLearning(
                phase,
                button: button,
                profileID: profileID,
                timestampMilliseconds: timestampMilliseconds
            ) == true { return true }
            if self?.membershipFeature.handleRemoteMode(
                button: button.rawValue,
                phase: phase.rawValue,
                source: Self.commonPhraseHIDSource(profileID)
            ) == true { return true }
            let handled = self?.membershipFeature.handleCommonPhrase(
                button: button.rawValue,
                phase: phase.rawValue,
                source: Self.commonPhraseHIDSource(profileID)
            ) == true
            if handled {
                self?.mousePointerMotion.stopAll(reason: "common_phrases")
            }
            return handled
        }
        monitor.mouseClickOnOKPerformer = { [weak self] button, phase in
            self?.mouseClickOnOK.handle(button: button, phase: phase) ?? false
        }
        monitor.beginMouseMotion = { [weak self] button, configured in
            guard let self, let direction = configured.action.mouseMoveDirection else { return nil }
            return self.mousePointerMotion.begin(
                button: button,
                direction: direction,
                distance: configured.resolvedMouseMoveDistance
            )
        }
        monitor.endMouseMotion = { [weak self] token, reason in
            self?.mousePointerMotion.end(token, reason: reason)
        }
        monitor.onMouseMotionStop = { [weak self] reason in
            self?.mousePointerMotion.stopAll(reason: reason)
        }
        monitor.onInputReset = { [weak self] profileID in
            self?.resetVoiceMappingRepairState(reason: "hid_input_reset")
            if self?.buttonGestureLearningProfileID == profileID {
                self?.cancelButtonGestureLearning(reason: "hid_input_reset")
            }
            self?.membershipFeature.resetRemoteModes(source: Self.commonPhraseHIDSource(profileID))
            self?.membershipFeature.resetCommonPhrases(source: Self.commonPhraseHIDSource(profileID))
        }
        monitor.onStatus = { [weak self, weak monitor] value in
            guard let self, let monitor else { return }
            if let profileID = monitor.profileID {
                self.recordHIDButtonStatus(value, profileID: profileID)
            }
            // A bound HID device appearing is evidence of presence, not a voice-key gesture.
            // It may request recovery, but cannot reset that device's exhausted budget.
            if value.key.hasPrefix("button_mapping.status.connected"),
               let profileID = monitor.profileID,
               let profile = self.settings.remoteDeviceProfiles.first(where: { $0.id == profileID }),
               !profile.model.usesPrivateAdapter, let identifier = profile.bluetoothIdentifier {
                self.connectBluetoothIdentifier(identifier, manual: false)
            }
            if self.settings.selectedRemoteProfile?.model.isAppleSiriRemote == true {
                return
            }
            if monitor.profileID == self.settings.selectedRemoteProfileID || monitor.profileID == nil {
                self.hidStatus = value
                self.refreshVoiceKeyCompatibilityWarning()
            }
        }
        monitor.onActiveButtons = { [weak self] profileID, buttons in
            guard let self else { return }
            if buttons.isEmpty, self.xiaomiRouteRefreshPending {
                DispatchQueue.main.async { [weak self] in self?.resumeXiaomiFnRouteIfNeeded() }
            }
            guard profileID == self.settings.selectedRemoteProfileID else { return }
            self.activeRemoteButtons = buttons
        }
        monitor.onVoiceUsageDown = { [weak self] profileID in
            self?.noteVoiceUsage(profileID: profileID, isDown: true)
            self?.handleHIDVoiceUsageDown(profileID: profileID)
        }
        monitor.onVoiceUsageUp = { [weak self] profileID in
            self?.noteVoiceUsage(profileID: profileID, isDown: false)
        }
        monitor.onButtonPressed = { [weak self, weak monitor] profileID, fingerprint, button in
            guard let self, let monitor else {
                return profileID.map { ($0, true) }
            }
            let existingProfileID = self.settings.hidRoutingProfileID(
                reportedProfileID: profileID,
                fingerprint: fingerprint
            )
            let resolvedProfileID = existingProfileID
                ?? self.settings.registerHIDRemote(fingerprint: fingerprint)
            if resolvedProfileID == self.settings.selectedRemoteProfileID,
               self.macroFeature.isEditorActive {
                self.macroFeature.noteButtonInteraction(button: button)
            }
            let isNewBinding = existingProfileID == nil
            if isNewBinding {
                monitor.assignProfileID(resolvedProfileID)
                self.hidMonitors[fingerprint] = monitor
                if self.discoveryHIDMonitor === monitor {
                    self.discoveryHIDMonitor = nil
                    self.scheduleHIDMonitorRebuildAfterDiscoveryAdoption()
                }
            }
            var onboardingDisposition: OnboardingXiaomiEventDisposition?
            if isOnboardingXiaomiSelectionLocked,
               let selectedModel = settings.onboardingXiaomiRemoteModel {
                let disposition = onboardingXiaomiDisposition(
                    for: resolvedProfileID,
                    selectedModel: selectedModel
                )
                onboardingDisposition = disposition
                if disposition == .rejectOtherModel {
                    AppLogger.shared.write(
                        "ONBOARDING BUTTON ignored reason=\(disposition.logValue)"
                    )
                    return (resolvedProfileID, false)
                }
                if shouldAdoptOnboardingXiaomiProfile(
                    resolvedProfileID,
                    selectedModel: selectedModel
                ) {
                    self.selectRemoteProfile(resolvedProfileID)
                }
                if disposition == .pendingIdentity {
                    AppLogger.shared.write(
                        "ONBOARDING XIAOMI_MODEL result=pending_model_identity"
                    )
                }
            } else {
                self.selectRemoteProfile(resolvedProfileID)
            }
            self.lastRemoteButtonPressProfileID = resolvedProfileID
            self.lastRemoteButtonPress = button
            self.settings.recordButtonPress(
                control: .remoteButton(button),
                source: .bluetoothRemote
            )
            if self.macroFeature.isEditorActive {
                AppLogger.shared.write(
                    "HID BUTTON button=\(button.rawValue) path=binding_editor_capture"
                )
            }
            let suppressConfiguredAction = OnboardingControlValidationPolicy
                .suppressConfiguredActions(
                    at: self.settings.onboardingStep,
                    source: self.settings.onboardingControlSource
                )
            let holdConfiguredActionForPendingIdentity =
                onboardingDisposition == .pendingIdentity
            if suppressConfiguredAction || holdConfiguredActionForPendingIdentity {
                AppLogger.shared.write(
                    "ONBOARDING CONTROLS button=\(button.rawValue) action=suppressed"
                )
            }
            return (
                resolvedProfileID,
                !self.macroFeature.isEditorActive &&
                    !suppressConfiguredAction &&
                    !holdConfiguredActionForPendingIdentity
            )
        }
        monitor.onInternalAction = { [weak self] profileID, action, button in
            guard let self else { return }
            if let profileID { self.selectRemoteProfile(profileID) }
            self.performInternalAction(
                action,
                source: Self.commonPhraseHIDSource(profileID),
                openingButton: button
            )
        }
        return monitor
    }

    func setExperimentalContinuousRecordingEnabled(_ enabled: Bool) {
        if !enabled {
            stopLongRecording(reason: "feature_disabled")
        }
        settings.setExperimentalContinuousRecordingEnabled(enabled)
        applyHIDSettings()
    }

    func setVoiceFnTapModeEnabled(_ enabled: Bool) {
        guard settings.voiceKeyMode == .function else {
            settings.voiceFnTapModeEnabled = false
            return
        }
        if enabled {
            enableVoiceFnTapMode()
            return
        }
        settings.voiceFnTapModeEnabled = false
        voiceFnTapSession.setEnabled(false) { [weak self] in
            self?.applyHIDSettings(restartSiriRemote: false)
        }
    }

    func restoreCompleteConfiguration(_ backup: MacConfigurationBackup) throws {
        let host = try settings.validatedCompleteConfigurationSnapshot(backup.host)
        try macroFeature.validateConfigurationArchive(backup.components)
        guard !isVoiceTriggerShortcutEditingBlocked,
              releaseVoiceKeyIfNeeded()
        else { throw AppConfigurationError.unsafeVoiceKeyChange }
        if try !macroFeature.restoreConfigurationArchive(backup.components, hostAfter: host) {
            let before = try settings.portableLocalSnapshot()
            do { try settings.applyPortableLocalSnapshot(host) }
            catch {
                try settings.applyPortableLocalSnapshot(before)
                throw error
            }
        }
        preferredInputSourceMonitor.endVoiceSession()
        preferredInputSourceMonitor.finishAfterAudioDrain(reason: "configuration_restore")
        automaticInputSourceSwitchFailed = false
        applyAudioSettings(reason: "configuration_import")
        applyHIDSettings()
    }

    func importConfiguration(from data: Data) throws {
        let changedVoiceKeyConfiguration: Bool
        do {
            changedVoiceKeyConfiguration = try Self.importConfiguration(
                from: data,
                into: settings,
                isStreaming: isVoiceTriggerShortcutEditingBlocked,
                releaseVoiceKey: { releaseVoiceKeyIfNeeded() }
            )
        } catch AppConfigurationError.unsafeVoiceKeyChange {
            AppLogger.shared.write(
                "CONFIGURATION IMPORT rejected reason=unsafe_voice_key_change"
            )
            throw AppConfigurationError.unsafeVoiceKeyChange
        }
        if changedVoiceKeyConfiguration {
            preferredInputSourceMonitor.endVoiceSession()
            preferredInputSourceMonitor.finishAfterAudioDrain(reason: "configuration_import")
        }
        automaticInputSourceSwitchFailed = false
        applyAudioSettings(reason: "configuration_import")
        applyHIDSettings()
    }

    func setVoiceKeyMode(_ mode: VoiceKeyMode) {
        guard mode != settings.voiceKeyMode else { return }
        let previousMode = settings.voiceKeyMode.rawValue
        AppLogger.shared.write(
            "VOICE KEY mode_change requested from=\(previousMode) to=\(mode.rawValue)"
        )
        guard !isVoiceTriggerShortcutEditingBlocked else {
            AppLogger.shared.write(
                "VOICE KEY mode_change_rejected reason=voice_active requested=\(mode.rawValue)"
            )
            return
        }

        guard releaseVoiceKeyIfNeeded() else {
            AppLogger.shared.write(
                "VOICE KEY mode_change_rejected reason=release_failed requested=\(mode.rawValue)"
            )
            return
        }
        preferredInputSourceMonitor.endVoiceSession()
        preferredInputSourceMonitor.finishAfterAudioDrain(reason: "voice_key_mode_change")
        automaticInputSourceSwitchFailed = false
        if mode != .function {
            settings.voiceFnTapModeEnabled = false
            voiceFnTapSession.setEnabled(false) { [weak self] in
                guard let self else { return }
                self.settings.voiceKeyMode = mode
                self.applyHIDSettings(restartSiriRemote: false)
                AppLogger.shared.write(
                    "VOICE KEY mode_change completed from=\(previousMode) to=\(mode.rawValue) result=applied"
                )
            }
            return
        }

        settings.voiceKeyMode = .function
        if settings.voiceInputTool.requiresFunctionTap {
            settings.voiceFnTapModeEnabled = true
            enableVoiceFnTapMode()
        } else {
            applyHIDSettings(restartSiriRemote: false)
        }
        AppLogger.shared.write(
            "VOICE KEY mode_change completed from=\(previousMode) to=fn result=applied"
        )
    }

    var isVoiceTriggerShortcutEditingBlocked: Bool {
        isStreaming || voiceFnTapSession.requiresCleanupBeforeMapping ||
            preferredInputSourceMonitor.hasPendingInputSourceWork ||
            softwareVoiceKeyCommitWindowPending
    }

    private var softwareVoiceKeyCommitWindowPending: Bool {
        softwareVoiceKeyCommitWindowGeneration == voiceInputSessionGeneration
    }

    private var automaticFnHoldEnabled: Bool {
        settings.voiceKeyMode == .function &&
            settings.voiceInputTool == .other &&
            settings.automaticInputSourceSwitchEnabled &&
            !settings.voiceFnTapModeEnabled
    }

    private var softwareFnHoldRequested: Bool {
        automaticFnHoldEnabled && xiaomiFnRoute == .software
    }

    private var xiaomiFnTarget: String? {
        settings.hasPendingUpgradeInputSource ? nil : settings.automaticInputSourceTargetID
    }

    // A selected-source notification can come from our own preparation or
    // restore, including while the nested source-activation run loop is running.
    private var xiaomiMappingBusyReason: String? {
        if startingXiaomiVoice { return "starting_voice" }
        if isStreaming { return "streaming" }
        if voiceFnTapSession.requiresCleanupBeforeMapping { return "fn_tap_cleanup" }
        if preferredInputSourceMonitor.hasPendingInputSourceWork { return "input_source_pending" }
        if softwareVoiceKeyCommitWindowPending { return "release_window" }
        if bluetoothVoiceActive { return "bluetooth_voice_active" }
        if bluetoothVoiceStartupQueueOwner != nil { return "startup_queue" }
        if isVoiceUsageActive { return "voice_usage_active" }
        if voiceKeyLatch.isHeld { return "voice_key_held" }
        if preferredInputSourceMonitor.hasPhysicalFunctionKeyDown { return "physical_fn_down" }
        if audioOutput.pendingVoiceBufferCountForDiagnostics > 0 { return "audio_drain" }
        if discoveryHIDMonitor?.hasPressedUsages == true ||
            hidMonitors.values.contains(where: { $0.hasPressedUsages }) {
            return "hid_key_held"
        }
        return nil
    }

    private var xiaomiMappingBusy: Bool {
        xiaomiMappingBusyReason != nil
    }

    private func refreshXiaomiFnRoute(retry: Bool = true) {
        xiaomiRouteRetry?.cancel()
        xiaomiRouteRetry = nil
        guard started, automaticFnHoldEnabled else {
            xiaomiRuntimeRepairPending = false
            xiaomiRouteRefreshPending = false
            xiaomiRepairOriginOperationID = nil
            xiaomiDeferredHIDAllowVoiceKeyModeFallback = false
            xiaomiDeferredHIDRestartSiriRemote = false
            return
        }
        if xiaomiRuntimeRepairPending {
            if let busyReason = xiaomiMappingBusyReason {
                xiaomiRouteRefreshPending = true
                AppLogger.shared.write(
                    "VOICE INPUT fn_route operation_id=\(xiaomiRepairOriginOperationID ?? 0) " +
                        "phase=repair result=deferred reason=mapping_busy busy_reason=\(busyReason) " +
                        "mapping_operation_id=\(voiceFunctionMapper.mappingOperationID)"
                )
                return
            }
            let originOperationID = xiaomiRepairOriginOperationID ?? 0
            let allowVoiceKeyModeFallback = xiaomiDeferredHIDAllowVoiceKeyModeFallback
            let restartSiriRemote = xiaomiDeferredHIDRestartSiriRemote
            xiaomiRuntimeRepairPending = false
            xiaomiRouteRefreshPending = false
            xiaomiRepairOriginOperationID = nil
            xiaomiDeferredHIDAllowVoiceKeyModeFallback = false
            xiaomiDeferredHIDRestartSiriRemote = false
            AppLogger.shared.write(
                "VOICE INPUT fn_route operation_id=\(originOperationID) phase=repair result=started " +
                    "mapping_operation_id=\(voiceFunctionMapper.mappingOperationID) " +
                    "allow_mode_fallback=\(allowVoiceKeyModeFallback) " +
                    "restart_siri=\(restartSiriRemote)"
            )
            applyHIDSettings(
                allowVoiceKeyModeFallback: allowVoiceKeyModeFallback,
                restartSiriRemote: restartSiriRemote
            )
            let mappingReady = xiaomiFnRoute == .software
                ? voiceFunctionMapper.isVoiceKeyNeutralized
                : voiceFunctionMapper.isApplied
            AppLogger.shared.write(
                "VOICE INPUT fn_route operation_id=\(originOperationID) " +
                    "phase=repair result=\(mappingReady ? "completed" : "incomplete") " +
                    "mapping_operation_id=\(voiceFunctionMapper.mappingOperationID) " +
                    "mapping_ready=\(mappingReady) " +
                    "mapping_applied=\(voiceFunctionMapper.isApplied) " +
                    "mapping_neutralized=\(voiceFunctionMapper.isVoiceKeyNeutralized)"
            )
            return
        }
        guard appliedHIDPermissionSnapshot?.accessibilityGranted == true else {
            xiaomiRouteRefreshPending = false
            return
        }
        if let busyReason = xiaomiMappingBusyReason {
            xiaomiRouteRefreshPending = true
            AppLogger.shared.write(
                "VOICE FN MAPPING phase=route result=deferred reason=mapping_busy " +
                    "busy_reason=\(busyReason) operation_id=\(voiceFunctionMapper.mappingOperationID)"
            )
            return
        }
        xiaomiRouteRefreshPending = false
        let mapper = voiceFunctionMapper
        guard mapper.isApplied else {
            // No registered remote yet. Keep the desired route fresh for
            // the first device activation without repeatedly probing HID.
            xiaomiFnRoute = .preferred(
                current: OnboardingInputSourceSwitcher.currentInputSourceID(), target: xiaomiFnTarget
            )
            if mapper.hasMatchingServices { scheduleVoiceMappingCheck() }
            return
        }
        xiaomiFnRoute = mapper.isVoiceKeyNeutralized ? .software : .native
        let ready = xiaomiFnRoute.reconcile(
            current: OnboardingInputSourceSwitcher.currentInputSourceID(),
            target: xiaomiFnTarget, busy: false, install: mapper.switchFnRoute
        )
        guard !ready else { return }
        if retry {
            AppLogger.shared.write(
                "VOICE FN MAPPING phase=route result=deferred reason=mapping_unconfirmed " +
                    "operation_id=\(mapper.mappingOperationID) retry=true"
            )
            let work = DispatchWorkItem { [weak self] in self?.refreshXiaomiFnRoute(retry: false) }
            xiaomiRouteRetry = work
            DispatchQueue.main.asyncAfter(deadline: .now() + VoiceMappingHealthPolicy.repairDelay, execute: work)
        } else {
            AppLogger.shared.write(
                "VOICE FN MAPPING phase=route result=exhausted reason=mapping_unconfirmed " +
                    "operation_id=\(mapper.mappingOperationID) retry=false"
            )
            xiaomiRuntimeRepairPending = true
            xiaomiRouteRefreshPending = true
            DispatchQueue.main.async { [weak self] in self?.resumeXiaomiFnRouteIfNeeded() }
        }
    }

    private func resumeXiaomiFnRouteIfNeeded() {
        guard xiaomiRouteRefreshPending else { return }
        refreshXiaomiFnRoute()
    }

    func useHoldForRestoredTap() {
        guard !isVoiceTriggerShortcutEditingBlocked, settings.usesRestoredFnTap else { return }
        settings.voiceFnTapModeEnabled = false
        if settings.voiceInputTool == .vokie { settings.setOnboardingPreferredGesture(.hold) }
        if started { applyHIDSettings(restartSiriRemote: false) }
        AppLogger.shared.write("VOICE INPUT fn_tap_restore phase=completed result=user_selected_hold")
    }

    func setVoiceInputTool(_ tool: VoiceInputTool) {
        guard !isVoiceTriggerShortcutEditingBlocked else {
            AppLogger.shared.write("VOICE INPUT tool_change_rejected reason=voice_active")
            return
        }
        if tool == settings.voiceInputTool {
            // Re-selecting Qianwen is an explicit request to use its default key
            // again; the card must not become a dead click after a manual change.
            if let preferredMode = tool.preferredVoiceKeyMode,
               settings.voiceKeyMode != preferredMode {
                setVoiceKeyMode(preferredMode)
            }
            // Re-selecting a card must not silently discard a restored gesture.
            if settings.voiceKeyMode == .function, tool.requiresFunctionTap,
               !settings.voiceFnTapModeEnabled {
                applyVoiceInputToolRuntime(tool)
            }
            return
        }
        settings.voiceInputTool = tool
        automaticInputSourceSwitchFailed = false
        if let onboarding = tool.onboardingTool {
            settings.setOnboardingVoiceTool(onboarding)
        }
        if let preferredMode = tool.preferredVoiceKeyMode,
           settings.voiceKeyMode != preferredMode {
            setVoiceKeyMode(preferredMode)
        }
        if tool.requiresFunctionTap {
            settings.voiceInputMode = .dictation
        }
        applyVoiceInputToolRuntime(tool)
        AppLogger.shared.write(
            "VOICE INPUT tool_change completed tool=\(tool.rawValue) mode=\(settings.voiceInputMode.rawValue)"
        )
    }

    func setVoiceInputMode(_ mode: VoiceInputMode) {
        guard settings.voiceInputTool.requiresFunctionTap else { return }
        guard !isVoiceTriggerShortcutEditingBlocked else {
            AppLogger.shared.write("VOICE INPUT mode_change_rejected reason=voice_active")
            return
        }
        guard mode != settings.voiceInputMode else { return }
        settings.voiceInputMode = mode
        applyVoiceInputToolRuntime(settings.voiceInputTool)
        AppLogger.shared.write(
            "VOICE INPUT mode_change completed tool=\(settings.voiceInputTool.rawValue) mode=\(mode.rawValue)"
        )
    }

    func setAutomaticInputSourceSwitchEnabled(
        _ enabled: Bool,
        currentInputSourceID: String? = nil,
        availableInputSourceIDs: Set<String> = []
    ) {
        guard !isVoiceTriggerShortcutEditingBlocked else {
            AppLogger.shared.write("VOICE INPUT auto_switch_change_rejected reason=voice_active")
            return
        }
        guard settings.automaticInputSourceSwitchEnabled != enabled else { return }
        settings.automaticInputSourceSwitchEnabled = enabled
        automaticInputSourceSwitchFailed = false
        if settings.voiceInputTool == .other, settings.voiceKeyMode == .function {
            applyHIDSettings(restartSiriRemote: false)
        }
        AppLogger.shared.write("VOICE INPUT auto_switch enabled=\(enabled)")
        if enabled,
           settings.automaticInputSourceTargetID == nil,
           let currentInputSourceID,
           availableInputSourceIDs.contains(currentInputSourceID) {
            setAutomaticInputSourceTargetID(currentInputSourceID)
        }
    }

    @discardableResult
    func applyAutomaticInputSourceSwitchDefaultIfNeeded(
        currentInputSourceID: String?,
        availableInputSourceIDs: Set<String>
    ) -> Bool {
        guard !isVoiceTriggerShortcutEditingBlocked else { return false }
        let applied = settings.applyAutomaticInputSourceSwitchDefaultIfNeeded(
            currentSelectableInputSourceID: currentInputSourceID,
            availableInputSourceIDs: availableInputSourceIDs
        )
        guard applied else { return false }
        automaticInputSourceSwitchFailed = false
        if settings.voiceInputTool == .other, settings.voiceKeyMode == .function {
            applyHIDSettings(restartSiriRemote: false)
        }
        return true
    }

    func setAutomaticInputSourceTargetID(_ id: String?) {
        guard !isVoiceTriggerShortcutEditingBlocked else {
            AppLogger.shared.write("VOICE INPUT auto_target_change_rejected reason=voice_active")
            return
        }
        let normalized = id?.isEmpty == false ? id : nil
        // Selecting the displayed upgrade default explicitly confirms it too.
        settings.automaticInputSourceTargetID = normalized
        refreshXiaomiFnRoute()
        automaticInputSourceSwitchFailed = false
        AppLogger.shared.write(
            "VOICE INPUT auto_target configured=\(normalized != nil)"
        )
    }

    func setRestorePreviousInputSourceEnabled(_ enabled: Bool) {
        guard !isVoiceTriggerShortcutEditingBlocked else {
            AppLogger.shared.write("VOICE INPUT auto_restore_change_rejected reason=voice_active")
            return
        }
        guard settings.restorePreviousInputSourceEnabled != enabled else { return }
        settings.restorePreviousInputSourceEnabled = enabled
        automaticInputSourceSwitchFailed = false
        AppLogger.shared.write("VOICE INPUT auto_restore enabled=\(enabled)")
    }

    /// 重跑向导关闭并恢复进入前配置后，旧的自动切换失败提示不再对应当前设置。
    func resetAutomaticInputSourceSwitchFeedback() {
        automaticInputSourceSwitchFailed = false
    }

    private func applyVoiceInputToolRuntime(_ tool: VoiceInputTool) {
        if tool.requiresFunctionTap, settings.voiceKeyMode == .function {
            settings.voiceFnTapModeEnabled = true
            enableVoiceFnTapMode()
            return
        }
        settings.voiceFnTapModeEnabled = false
        voiceFnTapSession.setEnabled(false) { [weak self] in
            self?.applyHIDSettings(restartSiriRemote: false)
        }
    }

    @discardableResult
    func setVoiceTriggerShortcut(_ shortcut: CustomKeyboardShortcut?) -> Bool {
        if let shortcut, !shortcut.isValidVoiceTriggerShortcut {
            AppLogger.shared.write("VOICE TRIGGER rejected reason=modifier_required")
            return false
        }
        guard !isVoiceTriggerShortcutEditingBlocked else {
            AppLogger.shared.write("VOICE TRIGGER rejected reason=voice_active")
            return false
        }
        settings.voiceTriggerShortcut = shortcut
        AppLogger.shared.write(
            "VOICE TRIGGER phase=completed " +
                "result=\(shortcut == nil ? "cleared" : "configured") " +
                "has_function=\(shortcut?.modifierFlags.contains(.function) ?? false) " +
                "modifier_count=\(shortcut?.activeModifierCount ?? 0) " +
                "modifier_chord=\(shortcut?.isModifierChord ?? false)"
        )
        if settings.voiceInputTool == .other {
            applyVoiceInputToolRuntime(.other)
        }
        return true
    }

    private func enableVoiceFnTapMode() {
        guard KeyboardInjector.isAccessibilityTrusted else {
            settings.voiceFnTapModeEnabled = true
            requestNextHIDPermissionIfNeeded(voiceFnTapModeRequested: true)
            applyHIDSettings(restartSiriRemote: false)
            return
        }

        var powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: true)
        guard voiceFunctionMapper.isVoiceKeyNeutralized else {
            voiceFnTapSession.setEnabled(false)
            if HIDMappingRecoveryPolicy.shouldPreserveFnTapPreferenceAfterMappingFailure(
                hasMatchingServices: voiceFunctionMapper.hasMatchingServices,
                restoredFnTap: settings.usesRestoredFnTap
            ) {
                settings.voiceFnTapModeEnabled = true
                AppLogger.shared.write(
                    voiceFunctionMapper.hasMatchingServices
                        ? "VOICE FN TAP mode_pending_mapping reason=restored_mapping_failed"
                        : "VOICE FN TAP mode_pending_mapping reason=no_matching_service"
                )
                startHIDMonitors(powerKeySuppressed: powerKeySuppressed)
                scheduleHIDMappingRecoveryIfNeeded(restartSiriRemote: false)
                return
            }
            settings.voiceFnTapModeEnabled = false
            powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: false)
            startHIDMonitors(powerKeySuppressed: powerKeySuppressed)
            return
        }
        settings.voiceFnTapModeEnabled = true
        voiceFnTapSession.setEnabled(true)
        startHIDMonitors(powerKeySuppressed: powerKeySuppressed)
    }

    private func showVoiceAccessibilityRequired() {
        // Permission blocks voice input even when optional button feedback is off.
        let localization = LocalizationStore(
            settings: settings, resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        let event = ActionFeedbackEvent.voiceAccessibilityRequired(localization: localization)
        let strings = ActionFeedbackStrings(localization: localization)
        Task { @MainActor in
            ActionFeedbackCenter.shared.record(event, strings: strings)
        }
    }

    private func handleVoiceFnTapFailure(_ failure: VoiceFnTapFailure) {
        // Permission can be revoked between the start check and either Fn edge.
        let denied = !KeyboardInjector.isAccessibilityTrusted
        AppLogger.shared.write(
            "VOICE FN TAP failed reason=\(failure.rawValue) accessibility_denied=\(denied)"
        )
        if denied {
            showVoiceAccessibilityRequired()
        } else if !settings.usesRestoredFnTap {
            settings.voiceFnTapModeEnabled = false
        }
        voiceFnTapSession.setEnabled(false)
        applyHIDSettings(restartSiriRemote: false)
    }

    private func requestNextHIDPermissionIfNeeded(
        voiceFnTapModeRequested: Bool? = nil,
        voiceKeyModeRequested: VoiceKeyMode? = nil
    ) {
        let request = HIDPermissionGate.nextPermissionRequest(
            mappingEnabled: settings.customMappingEnabled,
            voiceFnTapModeEnabled: voiceFnTapModeRequested ?? settings.voiceFnTapModeEnabled,
            voiceKeyMode: voiceKeyModeRequested ?? settings.voiceKeyMode,
            inputMonitoringGranted: HIDRemoteMonitor.isInputMonitoringGranted,
            accessibilityGranted: KeyboardInjector.isAccessibilityTrusted
        )
        switch request {
        case .none:
            break
        case .inputMonitoring:
            _ = HIDRemoteMonitor.requestInputMonitoringAccess()
        case .accessibility:
            _ = KeyboardInjector.requestAccessibilityAccess()
        }
    }

    func requestInputMonitoringPermission(
        source: PermissionDragHelperSource = .settings
    ) {
        _ = HIDRemoteMonitor.requestInputMonitoringAccess()
        openPrivacyPane("Privacy_ListenEvent")
        PermissionDragHelperController.shared.present(
            pane: .inputMonitoring,
            source: source,
            settings: settings
        )
    }

    func requestAccessibilityPermission(
        source: PermissionDragHelperSource = .settings
    ) {
        _ = KeyboardInjector.requestAccessibilityAccess()
        openPrivacyPane("Privacy_Accessibility")
        PermissionDragHelperController.shared.present(
            pane: .accessibility,
            source: source,
            settings: settings
        )
    }

    /// 在设置页选中「切换深色模式」时提前触发系统「自动化」授权提示，
    /// 避免用户远离 Mac 后首次按键才要求授权。
    func requestSystemAppearanceAuthorization(
        completion: ((SystemAppearanceAuthorizationOutcome) -> Void)? = nil
    ) {
        appearanceAuthorizationRequest(UUID().uuidString) { outcome in
            completion?(outcome)
        }
    }

    func openLogFolder() {
        NSWorkspace.shared.open(AppLogger.shared.logDirectoryURL)
    }

    private func recordPublicDiagnosticEvent(
        operationID: String? = nil,
        component: String,
        action: String,
        phase: String,
        result: String,
        reason: String,
        source: String? = nil,
        remoteModelFamily: String? = nil,
        elapsedMS: Int? = nil,
        receivedSamples: Int? = nil,
        scheduledSamples: Int? = nil,
        playedSamples: Int? = nil,
        interruptedSamples: Int? = nil,
        pendingSamples: Int? = nil,
        failureCount: Int? = nil
    ) {
        let commonArguments = (
            component: component,
            action: action,
            phase: phase,
            result: result,
            reason: reason,
            source: source,
            remoteModelFamily: remoteModelFamily,
            audioDeviceKind: ["environment", "audio", "voice", "onboarding"].contains(component)
                ? AppEnvironmentSnapshot.audioDeviceKind(for: settings.selectedAudioDeviceUID)
                : nil,
            voiceTool: ["environment", "voice", "onboarding"].contains(component)
                ? settings.onboardingVoiceTool.rawValue
                : nil,
            elapsedMS: elapsedMS,
            receivedSamples: receivedSamples,
            scheduledSamples: scheduledSamples,
            playedSamples: playedSamples,
            interruptedSamples: interruptedSamples,
            pendingSamples: pendingSamples,
            failureCount: failureCount
        )
        let event: PublicDiagnosticEvent?
        if let operationID {
            event = PublicDiagnosticEvent(
                operationID: operationID,
                component: commonArguments.component,
                action: commonArguments.action,
                phase: commonArguments.phase,
                result: commonArguments.result,
                reason: commonArguments.reason,
                elapsedMS: commonArguments.elapsedMS,
                receivedSamples: commonArguments.receivedSamples,
                scheduledSamples: commonArguments.scheduledSamples,
                playedSamples: commonArguments.playedSamples,
                interruptedSamples: commonArguments.interruptedSamples,
                pendingSamples: commonArguments.pendingSamples,
                failureCount: commonArguments.failureCount,
                source: commonArguments.source,
                remoteModelFamily: commonArguments.remoteModelFamily,
                audioDeviceKind: commonArguments.audioDeviceKind,
                voiceTool: commonArguments.voiceTool
            )
        } else {
            event = PublicDiagnosticEvent(
                component: commonArguments.component,
                action: commonArguments.action,
                phase: commonArguments.phase,
                result: commonArguments.result,
                reason: commonArguments.reason,
                elapsedMS: commonArguments.elapsedMS,
                receivedSamples: commonArguments.receivedSamples,
                scheduledSamples: commonArguments.scheduledSamples,
                playedSamples: commonArguments.playedSamples,
                interruptedSamples: commonArguments.interruptedSamples,
                pendingSamples: commonArguments.pendingSamples,
                failureCount: commonArguments.failureCount,
                source: commonArguments.source,
                remoteModelFamily: commonArguments.remoteModelFamily,
                audioDeviceKind: commonArguments.audioDeviceKind,
                voiceTool: commonArguments.voiceTool
            )
        }
        guard let event, event.isApprovedForUpload else { return }
        AppLogger.shared.record(event)
    }

    private func recordVoiceSessionCompletion(
        operationID: String,
        source: String,
        remoteModelFamily: String?,
        startedAt: Date?,
        receivedSamples: Int,
        failureCount: Int,
        stopReason: String
    ) {
        let diagnostic = voiceAudioDeliveryDiagnostic
        let received = max(receivedSamples, diagnostic.receivedSamples)
        let scheduled = diagnostic.scheduledSamples
        let played = diagnostic.playedSamples
        let interrupted = diagnostic.interruptedSamples
        let pending = diagnostic.outputAtObservation.pendingSamples
        let totalFailures = max(failureCount, diagnostic.enqueueFailures)
        let failureReason: String?
        if received == 0 {
            failureReason = "no_samples"
        } else if totalFailures > 0 {
            failureReason = "audio_enqueue_failed"
        } else if interrupted > 0 {
            failureReason = "playback_interrupted"
        } else if pending > 0 || scheduled < received || played < received {
            failureReason = "audio_incomplete"
        } else {
            failureReason = nil
        }
        recordPublicDiagnosticEvent(
            operationID: operationID,
            component: "voice",
            action: "session",
            phase: failureReason == nil ? "completed" : "failed",
            result: failureReason == nil ? "passed" : "failed",
            reason: failureReason ?? Self.publicVoiceStopReason(stopReason),
            source: source,
            remoteModelFamily: remoteModelFamily,
            elapsedMS: startedAt.map { max(0, Int(Date().timeIntervalSince($0) * 1_000)) },
            receivedSamples: received,
            scheduledSamples: scheduled,
            playedSamples: played,
            interruptedSamples: interrupted,
            pendingSamples: pending,
            failureCount: totalFailures
        )
    }

    private static func publicVoiceStopReason(_ reason: String) -> String {
        let approvedReasons: Set<String> = [
            "released", "voice_stop", "voice_stopped", "hold_release",
            "toggle_second_tap", "host_stop", "cancelled.link_unavailable",
            "app_stop", "device_disconnected",
        ]
        return approvedReasons.contains(reason) ? reason : "session_stopped"
    }

    func sendDiagnosticLogs() {
        guard !isSendingDiagnosticLogs else { return }
        isSendingDiagnosticLogs = true
        diagnosticUploadStatus = LocalizedMessage("diagnostics.upload.sending")
        AppLogger.shared.write("DIAGNOSTIC UPLOAD requested_by_user")
        diagnosticLogUploader.upload { [weak self] result in
            guard let self else { return }
            self.isSendingDiagnosticLogs = false
            switch result {
            case let .success(count):
                self.diagnosticUploadStatus = LocalizedMessage(
                    "diagnostics.upload.success",
                    arguments: [String(count)]
                )
                AppLogger.shared.write("DIAGNOSTIC UPLOAD completed count=\(count)")
            case let .failure(error):
                switch error {
                case .serviceNotConfigured:
                    self.diagnosticUploadStatus = LocalizedMessage(
                        "diagnostics.upload.not_configured"
                    )
                case .noLogs:
                    self.diagnosticUploadStatus = LocalizedMessage("diagnostics.upload.no_logs")
                case .invalidServiceConfiguration, .uploadFailed:
                    self.diagnosticUploadStatus = LocalizedMessage("diagnostics.upload.failed")
                }
                AppLogger.shared.write("DIAGNOSTIC UPLOAD failed reason=\(error)")
            }
        }
    }

    func openProjectFolder() {
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        var candidate = executable.deletingLastPathComponent()
        if candidate.path.contains(".app/Contents/MacOS") {
            candidate.deleteLastPathComponent()
            candidate.deleteLastPathComponent()
            candidate.deleteLastPathComponent()
        }
        NSWorkspace.shared.open(candidate)
    }

    private func openPrivacyPane(_ pane: String) {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?\(pane)"
        ) else { return }
        NSWorkspace.shared.open(url)
    }

    private var selectedBluetoothBridge: XiaomiBluetoothBridge? {
        guard let identifier = settings.selectedRemoteProfile?.bluetoothIdentifier else { return nil }
        return bluetoothBridges[identifier]
    }

    private func startBluetoothConnections() {
        startBluetoothDiscoveryIfNeeded()
    }

    /// Onboarding 收到未识别型号遥控器的普通按键时，按键已经证明所选设备在场。
    /// 如果此前自动连接超时耗尽了恢复预算，已有桥会拒绝自动 `start()`，型号便一直
    /// 停在 `unknown`。这里显式请求一次手动重连，让 BLE GATT 有机会读取 DIS 型号。
    /// 仅在 Onboarding 的显式按键或重新进入步骤时调用；不改恢复预算规则。
    func recoverOnboardingXiaomiModelIdentity(for preferredProfileID: UUID? = nil) {
        guard started, !bluetoothVoiceActive, pendingBluetoothVoiceStartIdentifier == nil else {
            return
        }
        guard let profileID = preferredProfileID ?? settings.selectedRemoteProfileID,
              let profile = settings.remoteDeviceProfiles.first(where: { $0.id == profileID }),
              let identifier = profile.bluetoothIdentifier else { return }
        let bridge = bluetoothBridges[identifier]
        guard OnboardingXiaomiIdentityRecoveryPolicy.shouldRequest(
            profileModel: profile.model,
            hasBluetoothIdentifier: true,
            isConnected: isRemoteConnected(profileID),
            isConnectionBusy: bridge?.isConnectionBusy ?? false,
            manualAvailableAt: bridge?.manualRecoveryAvailableAt,
            now: ProcessInfo.processInfo.systemUptime,
            voiceSessionActive: bluetoothVoiceActive || isStreaming
        ) else { return }
        AppLogger.shared.write(
            "ONBOARDING XIAOMI_IDENTITY recovery=requested reason=pending_model_identity"
        )
        connectBluetoothIdentifier(identifier, manual: true)
    }

    private func connectBluetoothIdentifier(
        _ identifier: UUID,
        manual: Bool,
        recoveryTrigger: RemoteConnectionRecoveryTrigger? = nil
    ) {
        let reconciledProfileID = reconcileStaleRemoteIdentity(for: identifier)
        if let bridge = bluetoothBridges[identifier] {
            if reconciledProfileID != nil {
                // 已就绪的 bridge 不会再走一次 Ready 注册；补一次档案绑定和卡片刷新，
                // 否则刚绑定 HID-only 档案时卡片和型号仍会停在旧状态。
                _ = registerBluetoothBridgeIfNeeded(bridge)
                refreshBluetoothPresentation()
            }
            // 健康链路在场时，自动触发（唤醒恢复、发现回投、HID 状态回调）不得重建；
            // 手动重连路径保持不变。
            if bridge.isVoiceLinkReady, !manual {
                AppLogger.shared.write(
                    "BLE RECOVERY phase=skipped " +
                        "trigger=\(recoveryTrigger?.rawValue ?? RemoteConnectionRecoveryTrigger.automatic.rawValue) " +
                        "reason=link_ready source=connect_bluetooth_identifier"
                )
                return
            }
            if let recoveryTrigger {
                bridge.start(trigger: recoveryTrigger)
            } else if manual {
                bridge.reconnectNow(manual: true)
            } else {
                bridge.start()
            }
            return
        }
        let budget = remoteRecoveryBudgets[identifier] ?? RemoteConnectionRecovery()
        remoteRecoveryBudgets[identifier] = budget
        let bridge = XiaomiBluetoothBridge(delegate: self, targetIdentifier: identifier, recovery: budget)
        bluetoothBridges[identifier] = bridge
        bridge.setSystemSuspended(systemAudioSuspensionState.isSuspended, reason: "bridge_start")
        if let recoveryTrigger {
            bridge.start(trigger: recoveryTrigger)
        } else {
            bridge.start(manual: manual)
        }
    }

    /// 发现回调带来新的 BLE identifier 时，先用 HID 指纹确认它是不是已有档案的同一只
    /// 物理遥控器。HID-only 档案还没有 BLE 字段时直接绑定；已有旧 identifier 时替换。
    /// 新设备、重复指纹或语音进行中都保持原状。
    ///
    /// `allowLink=false` 只用于准入前探测：那时还不能证明候选属于小米语音设备，只能
    /// 修复已有旧 identifier，不能把未知 HID 档案绑定给一个随后会被拒绝的外来设备。
    @discardableResult
    private func reconcileStaleRemoteIdentity(for identifier: UUID, allowLink: Bool = true) -> UUID? {
        guard !bluetoothVoiceActive, pendingBluetoothVoiceStartIdentifier == nil else { return nil }
        guard settings.profileID(forBluetoothIdentifier: identifier) == nil else { return nil }
        let fingerprints = RemoteIdentityFingerprint.candidates(for: identifier)
        if allowLink, let profileID = RemoteIdentityReconciliationPolicy.linkCandidate(
            for: identifier,
            hidFingerprints: fingerprints,
            profiles: settings.remoteDeviceProfiles
        ) {
            guard settings.linkBluetoothIdentifier(for: profileID, with: identifier) else {
                return nil
            }
            let model = settings.remoteDeviceProfiles.first(where: { $0.id == profileID })?.model.rawValue
                ?? "unknown"
            AppLogger.shared.write(
                "BLE IDENTITY phase=completed result=linked reason=hid_fingerprint_match " +
                    "model=\(model)"
            )
            return profileID
        }
        guard let match = RemoteIdentityReconciliationPolicy.replacement(
            for: identifier,
            hidFingerprints: fingerprints,
            profiles: settings.remoteDeviceProfiles
        ) else { return nil }
        guard let previousIdentifier = settings.replaceBluetoothIdentifier(
            for: match.profileID,
            with: identifier
        ) else { return nil }
        // 旧 identifier 的恢复预算属于旧目标，不能迁移给新 identifier：如果它已经
        // paused/cancelled，新 bridge 的 begin(manual:) 会直接失败，连 BLE CONNECTING
        // 都不会出现。这里丢弃两侧旧预算，让 connectBluetoothIdentifier 为新目标创建
        // 一份全新的恢复预算。
        let previousStatus = remoteRecoveryBudgets[previousIdentifier]?.status.rawValue
            ?? "none"
        let previousShared = settings.remoteDeviceProfiles.filter {
            $0.id != match.profileID && $0.bluetoothIdentifier == previousIdentifier
        }.count
        remoteRecoveryBudgets.removeValue(forKey: previousIdentifier)
        remoteRecoveryBudgets.removeValue(forKey: identifier)
        if let staleBridge = bluetoothBridges.removeValue(forKey: previousIdentifier) {
            staleBridge.stop()
            // `stop()` 会把 `.stopped` 同步回调给 delegate，并重新写进这张表。移除必须放在
            // 它之后，否则每次身份修复都会留下一条不会再被回收的孤儿状态；`allStates.first`
            // 兜底选择连接状态时可能选中它，把卡片文案永久钉在「已停止」。
            bluetoothBridgeStates.removeValue(forKey: ObjectIdentifier(staleBridge))
        }
        remoteRecoveryStates.removeValue(forKey: match.profileID)
        pendingRemoteBatteryLevels.removeValue(forKey: previousIdentifier)
        pendingRemotePowerStates.removeValue(forKey: previousIdentifier)
        pendingRemoteModels.removeValue(forKey: previousIdentifier)
        let model = settings.remoteDeviceProfiles.first(where: { $0.id == match.profileID })?.model.rawValue
            ?? "unknown"
        AppLogger.shared.write(
            "BLE IDENTITY phase=completed result=replaced reason=hid_fingerprint_match " +
                "model=\(model) previous_recovery=\(previousStatus) previous_shared=\(previousShared)"
        )
        return match.profileID
    }

    private func startBluetoothDiscoveryIfNeeded(manual: Bool = false) {
        guard started, discoveryBluetoothBridge == nil,
              manual || !hasBusyBluetoothTarget else { return }
        let bridge = XiaomiBluetoothBridge(
            delegate: self,
            excludedIdentifiers: { [weak self] in
                guard let self else { return [] }
                return Set(self.bluetoothBridges.compactMap { $0.value.isConnectionBusy ? $0.key : nil })
            },
            knownIdentifiers: { [weak self] in
                guard let self else { return [] }
                return Set(self.settings.remoteDeviceProfiles.filter { !$0.model.usesPrivateAdapter }.compactMap(\.bluetoothIdentifier))
            },
            discoveredCandidate: { [weak self] identifier in
                self?.connectBluetoothIdentifier(identifier, manual: false)
            },
            reconcileCandidateIdentifier: { [weak self] identifier in
                self?.reconcileStaleRemoteIdentity(for: identifier, allowLink: false) != nil
            }
        )
        discoveryBluetoothBridge = bridge
        bridge.setSystemSuspended(
            systemAudioSuspensionState.isSuspended,
            reason: "bridge_start"
        )
        bridge.start(manual: manual)
    }

    private func registerBluetoothBridgeIfNeeded(_ bridge: XiaomiBluetoothBridge) -> UUID? {
        guard let identifier = bluetoothIdentifier(for: bridge) else { return nil }
        let existingProfileID = settings.profileID(forBluetoothIdentifier: identifier)
        let profileCount = settings.remoteDeviceProfiles.count
        let profileID = existingProfileID ?? settings.registerBluetoothRemote(identifier: identifier)
        let profileCreated = settings.remoteDeviceProfiles.count > profileCount
        if discoveryBluetoothBridge === bridge {
            discoveryBluetoothBridge = nil
            bluetoothBridges[identifier] = bridge
            startBluetoothDiscoveryIfNeeded()
        } else if bluetoothBridges[identifier] == nil {
            bluetoothBridges[identifier] = bridge
        }
        applyPendingRemoteTelemetry(identifier: identifier, profileID: profileID)
        AppLogger.shared.write(
            "REMOTE PROFILE phase=completed result=persisted reason=verified_remote_path " +
                "created=\(profileCreated)"
        )
        return profileID
    }

    private func applyPendingRemoteTelemetry(identifier: UUID, profileID: UUID) {
        let hadBattery = pendingRemoteBatteryLevels[identifier] != nil
        let hadPower = pendingRemotePowerStates[identifier] != nil
        let hadModel = pendingRemoteModels[identifier] != nil
        if let level = pendingRemoteBatteryLevels.removeValue(forKey: identifier) {
            remoteBatteryLevels[profileID] = min(100, max(0, level))
        }
        if let powerState = pendingRemotePowerStates.removeValue(forKey: identifier) {
            remotePowerStates[profileID] = powerState
        }
        if let model = pendingRemoteModels.removeValue(forKey: identifier) {
            settings.updateRemoteProfileModel(profileID, model: model)
            refreshRemoteDeviceNames(reason: .connection)
        }
        if hadBattery || hadPower || hadModel {
            AppLogger.shared.write(
                "REMOTE PROFILE_TELEMETRY phase=completed result=applied reason=profile_ready " +
                    "battery=\(hadBattery) power=\(hadPower) model=\(hadModel)"
            )
        }
    }

    private func bluetoothIdentifier(for bridge: XiaomiBluetoothBridge) -> UUID? {
        bridge.deviceIdentifier ?? bluetoothBridges.first(where: { $0.value === bridge })?.key
    }

    private func remoteProfileID(for bridge: XiaomiBluetoothBridge) -> UUID? {
        guard let identifier = bluetoothIdentifier(for: bridge) else { return nil }
        return settings.profileID(forBluetoothIdentifier: identifier)
    }

    func selectRemoteProfile(_ profileID: UUID, persistSelection: Bool = true) {
        if buttonGestureLearningProfileID != nil,
           buttonGestureLearningProfileID != profileID {
            cancelButtonGestureLearning(reason: "remote_changed")
        }
        settings.selectRemoteProfile(profileID, persistSelection: persistSelection)
        refreshAppleRemoteHIDStatus()
        refreshBluetoothPresentation()
    }

    func connectionStatusText(using localization: LocalizationStore) -> String {
        guard connectionStatus.key == "connection.status.searching",
              let remoteModel = settings.selectedRemoteProfile?.model,
              remoteModel.localizationKey != "remote.device.model.unknown"
        else { return connectionStatus.text(using: localization) }
        return LocalizedMessage(
            "connection.status.searching_for_device",
            arguments: [localization.text(remoteModel.localizationKey)]
        ).text(using: localization)
    }

    @discardableResult
    func startButtonGestureLearning() -> Bool {
        let operationID = UUID().uuidString
        guard let profileID = settings.selectedRemoteProfileID,
              let model = settings.selectedRemoteProfile?.model else {
            AppLogger.shared.write(
                "BUTTON GESTURE LEARNING operation_id=\(operationID) " +
                    "phase=rejected result=unavailable reason=no_selected_remote"
            )
            return false
        }
        let availability = RemoteButtonGestureLearningAvailability(
            model: model,
            isConnected: isRemoteConnected(profileID)
        )
        guard availability.canSaveTiming else {
            AppLogger.shared.write(
                "BUTTON GESTURE LEARNING operation_id=\(operationID) " +
                    "phase=rejected result=unavailable reason=unknown_model"
            )
            return false
        }
        guard availability.canLearn else {
            AppLogger.shared.write(
                "BUTTON GESTURE LEARNING operation_id=\(operationID) " +
                    "phase=rejected result=unavailable reason=remote_disconnected"
            )
            return false
        }
        cancelButtonMappingInteractions(
            device: profileID,
            includeCompanionSources: false,
            reason: "learning_started"
        )
        buttonGestureLearningProfileID = profileID
        buttonGestureLearningOperationID = operationID
        buttonGestureLearningResult = nil
        buttonGestureLearner.start(model: model)
        buttonGestureLearningStatus = buttonGestureLearner.status
        AppLogger.shared.write(
            "BUTTON GESTURE LEARNING operation_id=\(buttonGestureLearningOperationID ?? "none") " +
                "phase=started result=waiting model=\(model.rawValue)"
        )
        return true
    }

    /// 把已保存的学习结果恢复成「学习完成」状态，只影响展示，不改识别时间。
    func restoreButtonGestureLearning(_ stored: StoredButtonGestureLearning, model: XiaomiRemoteModel) {
        guard buttonGestureLearningStatus.step != .complete ||
                buttonGestureLearningStatus.model != model
        else { return }
        buttonGestureLearningStatus = .restored(from: stored, model: model)
    }

    func cancelButtonGestureLearning(reason: String = "user_cancelled") {
        // 已经学完的结果不再被页面切换、遥控器变化或输入重置清掉。
        guard buttonGestureLearningStatus.isCancellable else { return }
        AppLogger.shared.write(
            "BUTTON GESTURE LEARNING operation_id=\(buttonGestureLearningOperationID ?? "none") " +
                "phase=cancelled result=cancelled reason=\(reason)"
        )
        buttonGestureLearner.cancel()
        buttonGestureLearningStatus = buttonGestureLearner.status
        buttonGestureLearningResult = nil
        buttonGestureLearningProfileID = nil
        buttonGestureLearningOperationID = nil
    }

    private func claimsButtonGestureLearning(profileID: UUID?) -> Bool {
        buttonGestureLearningStatus.isActive && profileID == buttonGestureLearningProfileID
    }

    @discardableResult
    private func handleButtonGestureLearning(
        _ phase: RemoteButtonPhase,
        button: RemoteButton,
        profileID: UUID?,
        timestampMilliseconds: Int? = nil
    ) -> Bool {
        guard claimsButtonGestureLearning(profileID: profileID),
              let model = settings.settingsModel(for: profileID) else { return false }
        let previousStep = buttonGestureLearner.status.step
        let previousDiscardedDouble = buttonGestureLearner.status.discardedDoubleClickEdges
        let previousDiscardedLong = buttonGestureLearner.status.discardedLongPressEdges
        let result = buttonGestureLearner.handle(
            phase,
            button: button,
            model: model,
            timestampMilliseconds: timestampMilliseconds ?? Self.uptimeMilliseconds()
        )
        buttonGestureLearningStatus = buttonGestureLearner.status
        if previousDiscardedDouble != buttonGestureLearningStatus.discardedDoubleClickEdges ||
            previousDiscardedLong != buttonGestureLearningStatus.discardedLongPressEdges {
            AppLogger.shared.write(
                "BUTTON GESTURE LEARNING operation_id=\(buttonGestureLearningOperationID ?? "none") " +
                    "phase=measured result=discarded reason=implausible_gesture_interval " +
                    "double=\(buttonGestureLearningStatus.discardedDoubleClickEdges) " +
                    "long=\(buttonGestureLearningStatus.discardedLongPressEdges)"
            )
        }
        if previousStep != buttonGestureLearningStatus.step {
            AppLogger.shared.write(
                "BUTTON GESTURE LEARNING operation_id=\(buttonGestureLearningOperationID ?? "none") " +
                    "phase=measured result=accepted step=\(previousStep.rawValue) " +
                    "next=\(buttonGestureLearningStatus.step.rawValue)"
            )
        }
        if let result {
            buttonGestureLearningResult = result
            AppLogger.shared.write(
                "BUTTON GESTURE LEARNING operation_id=\(buttonGestureLearningOperationID ?? "none") " +
                    "phase=completed result=measured single_ms=\(result.singleClickMilliseconds) " +
                    "double_ms=\(result.doubleClickMilliseconds) long_ms=\(result.longPressMilliseconds) " +
                    "adjusted=\(result.adjustedToAllowedRange)"
            )
        }
        return true
    }

    /// 没有硬件报告时间戳的来源（苹果遥控器、Chromecast）用同一个单调时钟补齐，
    /// 保证三种输入在学习器里可以互相比较，也不会退回挂钟时间。
    private static func uptimeMilliseconds() -> Int {
        Int(clamping: DispatchTime.now().uptimeNanoseconds / 1_000_000)
    }

    /// 用户在按键页手动点过设备卡：在重新进入按键页之前，连接事件不再改变选中态。
    private var remoteSelectionWasManual = false

    /// 按键页是否正在显示。连接事件只在按键页可见时补默认画布：
    /// 用户在组合动作或连接页编辑时，选中档案的一次自动切换会打断正在进行的编辑。
    private var isMappingPageVisible = false

    /// 由设置窗口在进入/离开按键页时调用。
    func setMappingPageVisible(_ isVisible: Bool) {
        isMappingPageVisible = isVisible
    }

    /// 记录一次用户主动选择的遥控器档案（点击按键页顶部的设备卡）。
    ///
    /// 连接事件触发的优选只在没有任何手动选择时生效，否则用户刚切到 Chromecast 画布，
    /// 小米链路一次重连就会把它抢回去，看起来像页面自己在乱跳。
    func noteManualRemoteProfileSelection() {
        remoteSelectionWasManual = true
        // 用户已经自己决定了看哪台，重连窗口没有继续等下去的理由。
        finishWaitingForPreviousRemote()
    }

    /// 上次选中的遥控器在启动/进入按键页时留出的重连窗口。
    ///
    /// 冷启动时各链路的就绪顺序不稳定：Chromecast 往往比小米先报连接（真机 2026-11-01
    /// 日志：按键页 0.9s 打开，小米 2.4s 才 ready）。按「谁先就绪谁接管」会让页面在
    /// 小米 → Chromecast → 小米之间来回跳。
    ///
    /// 选中项本来就是从偏好恢复的，它才是「上一次在用哪台」的唯一依据，所以窗口期内
    /// 任何链路就绪都不改选中态。等窗口到期仍未连上，说明这台设备这次不会出现
    /// （用户卖掉了、换设备了），这时才回退到实际在线的那台——否则页面会永远停在
    /// 一台已经不在的遥控器上。
    private static let previousRemoteReconnectGrace: TimeInterval = 5

    /// 是否还在等上次选中的遥控器连上。窗口内连接事件不得改动选中态。
    private var isWaitingForPreviousRemote = false
    private var previousRemoteGraceWorkItem: DispatchWorkItem?

    func selectDefaultMappingRemoteIfAvailable() {
        // 进入按键页是一次「重新开始」：之前在那个页面里的手动选择不影响这次默认偏好。
        remoteSelectionWasManual = false
        beginWaitingForPreviousRemote(trigger: "mapping_page")
    }

    /// 连接状态变化后的按键页判定。
    ///
    /// 只做三件事：上次选中的设备连上了就结束等待；窗口期内继续等；没有历史选择时才补选。
    /// **不再**按就绪顺序改选中态——那正是冷启动来回跳的来源。
    func applyDefaultMappingRemoteAfterConnectionChange() {
        guard isMappingPageVisible else {
            AppLogger.shared.write(
                "REMOTE MAPPING_DEFAULT phase=completed result=preserved " +
                    "reason=mapping_page_hidden trigger=connection"
            )
            return
        }
        guard !remoteSelectionWasManual else {
            AppLogger.shared.write(
                "REMOTE MAPPING_DEFAULT phase=completed result=preserved " +
                    "reason=manual_selection trigger=connection"
            )
            return
        }
        if let selectedID = settings.selectedRemoteProfileID, isRemoteConnected(selectedID) {
            finishWaitingForPreviousRemote()
            AppLogger.shared.write(
                "REMOTE MAPPING_DEFAULT phase=completed result=preserved " +
                    "reason=previous_remote_connected trigger=connection"
            )
            return
        }
        if isWaitingForPreviousRemote {
            AppLogger.shared.write(
                "REMOTE MAPPING_DEFAULT phase=in_progress result=waiting " +
                    "reason=previous_remote_pending trigger=connection"
            )
            return
        }
        guard settings.selectedRemoteProfile == nil else {
            // 有历史选择、只是此刻不在线：运行中的断连不自动跳。小米休眠或信号抖动
            // 会把画布切到别的设备，而链路就绪不会自动切回来，用户就卡在别的画布上了。
            // 重新进入按键页会再走一次重连窗口，那时才判定要不要回退。
            AppLogger.shared.write(
                "REMOTE MAPPING_DEFAULT phase=completed result=preserved " +
                    "reason=previous_remote_offline trigger=connection"
            )
            return
        }
        applyConnectedRemoteFallback(trigger: "connection")
    }

    /// 连接页只展示当前在线的设备。
    ///
    /// 选中的档案离线时，配图和三行状态必须回退到实际在线的那台；否则同一面板会出现
    /// 「苹果遥控器卡片 + Chromecast 配图」。按键页有 5 秒重连窗口，连接页没有编辑上下文；
    /// 但页面出现或连接状态变化时，仍要尊重用户当前会话的手动选择和待重连窗口。
    func selectConnectedRemoteForConnectionPage() {
        guard !remoteSelectionWasManual, !isWaitingForPreviousRemote else { return }
        if let selectedID = settings.selectedRemoteProfileID, isRemoteConnected(selectedID) {
            return
        }
        applyConnectedRemoteFallback(trigger: "connection_page")
    }

    /// 以「上次选中的那台」为起点安排一次重连窗口。
    private func beginWaitingForPreviousRemote(trigger: String) {
        finishWaitingForPreviousRemote()
        guard !remoteSelectionWasManual else { return }

        guard let selected = settings.selectedRemoteProfile else {
            // 没有历史选择（首次使用，或档案已被清理）：直接用实际在线的那台。
            applyConnectedRemoteFallback(trigger: trigger)
            return
        }
        if isRemoteConnected(selected.id) {
            AppLogger.shared.write(
                "REMOTE MAPPING_DEFAULT phase=completed result=preserved " +
                    "reason=previous_remote_connected trigger=\(trigger)"
            )
            return
        }

        isWaitingForPreviousRemote = true
        let workItem = DispatchWorkItem { [weak self] in
            self?.previousRemoteGraceDidExpire(trigger: trigger)
        }
        previousRemoteGraceWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.previousRemoteReconnectGrace,
            execute: workItem
        )
        AppLogger.shared.write(
            "REMOTE MAPPING_DEFAULT phase=in_progress result=waiting " +
                "reason=previous_remote_pending trigger=\(trigger) " +
                "grace_ms=\(Int(Self.previousRemoteReconnectGrace * 1000))"
        )
    }

    private func previousRemoteGraceDidExpire(trigger: String) {
        previousRemoteGraceWorkItem = nil
        guard isWaitingForPreviousRemote else { return }
        isWaitingForPreviousRemote = false
        guard !remoteSelectionWasManual else { return }
        if let selectedID = settings.selectedRemoteProfileID, isRemoteConnected(selectedID) {
            return
        }
        applyConnectedRemoteFallback(trigger: "grace_expired")
    }

    private func finishWaitingForPreviousRemote() {
        isWaitingForPreviousRemote = false
        previousRemoteGraceWorkItem?.cancel()
        previousRemoteGraceWorkItem = nil
    }

    /// 回退到实际在线的设备。这里才用到型号顺序，而且只是「历史偏好已确定不成立」时的兜底。
    private func applyConnectedRemoteFallback(trigger: String) {
        let localization = LocalizationStore(settings: settings)
        guard let profile = RemoteDeviceNamePolicy.fallbackSelection(
            from: settings.remoteDeviceProfiles,
            isConnected: { self.isRemoteConnected($0.id) },
            modelName: { profile in
                RemoteDeviceNamePolicy.displayName(
                    for: profile,
                    among: self.settings.remoteDeviceProfiles,
                    defaultName: localization.text(profile.model.localizationKey)
                )
            },
            systemName: { self.systemDeviceName(for: $0) }
        ) else {
            AppLogger.shared.write(
                "REMOTE MAPPING_DEFAULT phase=completed result=preserved " +
                    "reason=no_connected_remote trigger=\(trigger)"
            )
            return
        }
        guard profile.id != settings.selectedRemoteProfileID else {
            AppLogger.shared.write(
                "REMOTE MAPPING_DEFAULT phase=completed result=preserved " +
                    "reason=connected_remote_already_selected trigger=\(trigger)"
            )
            return
        }
        let persistsFallback = settings.selectedRemoteProfileID == nil
        AppLogger.shared.write(
            "REMOTE MAPPING_DEFAULT phase=completed result=selected " +
                "reason=previous_remote_absent family=\(profile.model.rawValue) trigger=\(trigger) " +
                "persisted=\(persistsFallback)"
        )
        if ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil {
            settings.selectRemoteProfile(profile.id, persistSelection: persistsFallback)
            return
        }
        selectRemoteProfile(profile.id, persistSelection: persistsFallback)
    }

    private func activateRemoteProfile(for bridge: XiaomiBluetoothBridge) -> UUID? {
        guard let profileID = registerBluetoothBridgeIfNeeded(bridge) else { return nil }
        // 首次使用才自动选中；已有选中项时保持不动，否则小米一次重连就会把用户
        // 正在看的 Chromecast 画布抢回去。画布的重新判定由「上次选中 + 重连窗口」负责。
        if settings.selectedRemoteProfile == nil {
            selectRemoteProfile(profileID)
        }
        return profileID
    }

    /// Refresh display metadata without starting discovery, reconnecting, or changing device identity.
    func refreshRemoteDeviceNames(reason: RemoteDeviceNameRefreshReason) {
        guard started, CBManager.authorization == .allowedAlways else { return }
        remoteDeviceNameRefreshOperation &+= 1
        var requested = 0
        var resolved = 0
        var changed = 0
        for (identifier, bridge) in bluetoothBridges {
            guard let profileID = settings.profileID(forBluetoothIdentifier: identifier),
                  connectedRemoteProfileIDs.contains(profileID)
            else { continue }
            requested += 1
            bridge.refreshBatteryTelemetry(reason: reason.rawValue)
            let name = bridge.currentSystemDeviceName()
            if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                resolved += 1
            }
            if let name = RemoteDeviceNamePolicy.observedSystemName(from: name) {
                remoteSystemDeviceNames[profileID] = name
            }
            if settings.updateRemoteProfileSystemName(profileID, name: name) { changed += 1 }
        }
        let appleProfiles = settings.remoteDeviceProfiles.filter {
            connectedAppleRemoteProfileIDs.contains($0.id)
        }
        if !appleProfiles.isEmpty {
            let names = RemoteDeviceNameReader.readHIDNames()
            for profile in appleProfiles {
                requested += 1
                let observation = profile.hidFingerprint.flatMap { names[$0] }
                let name = observation?.name
                if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    resolved += 1
                }
                if let name = RemoteDeviceNamePolicy.observedSystemName(from: name) {
                    remoteSystemDeviceNames[profile.id] = name
                }
                if settings.updateRemoteProfileSystemName(
                    profile.id, name: name, serialNumber: observation?.serialNumber
                ) { changed += 1 }
                if settings.updateRemoteProfileHardwareIdentity(
                    profile.id, serialNumber: observation?.serialNumber
                ) { changed += 1 }
            }
        }
        collapseDuplicateRemoteProfiles()
        AppLogger.shared.write(
            "REMOTE NAME REFRESH operation_id=\(remoteDeviceNameRefreshOperation) " +
                "phase=completed reason=\(reason.rawValue) requested=\(requested) " +
                "resolved=\(resolved) changed=\(changed) unavailable=\(requested - resolved)"
        )
    }

    func recordHIDButtonStatus(_ value: LocalizedMessage, profileID: UUID) {
        let readiness = RemoteFunctionReadiness.buttons(statusKey: value.key)
        let previous = remoteButtonReadiness.updateValue(readiness, forKey: profileID)
        logRemoteCardStatusChanges()

        // 一次成功接管（含"旁听但已中和"）后收尾校验失败类重试。
        if value.key.hasPrefix("button_mapping.status.connected") {
            noteHIDMappingVerifiedConnected()
        }

        guard previous != .ready, readiness == .ready,
              value.key.hasPrefix("button_mapping.status.connected") else { return }

        // Reconcile after the HID callback returns, using the current BLE and HID evidence.
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.remoteButtonReadiness[profileID] == .ready,
                  !self.connectedRemoteProfileIDs.isEmpty,
                  !self.connectedRemoteProfileIDs.contains(profileID)
            else { return }
            self.collapseDuplicateRemoteProfiles(readyHIDProfileID: profileID)
        }
    }

    /// 把被并掉的档案 ID 从运行时映射里搬走。
    ///
    /// 去重时优先保留正在使用的那条，所以被并掉的通常是没有连接的旧档案；但它的
    /// 显示名、电量、设备映射仍可能留在字典里，必须一起迁到保留下来的那条，
    /// 否则下一次渲染会读到一个已经不存在的档案。
    private func collapseDuplicateRemoteProfiles(readyHIDProfileID: UUID? = nil) {
        // `connectedRemoteProfileIDs` 由 `refreshBluetoothPresentation` 汇总，可能还没跟上
        // 刚刚建好的档案，所以这里把各链路自己的连接集合也带上：正在用的那条必须留下。
        var liveProfileIDs = connectedRemoteProfileIDs
        liveProfileIDs.formUnion(connectedAppleRemoteProfileIDs)
        liveProfileIDs.formUnion(connectedChromecastProfileIDs)
        var replacements = settings.collapseDuplicateRemoteProfiles(
            preferring: liveProfileIDs
        )
        var activeHIDProfileIDs = Set(hidMonitors.values.compactMap { monitor -> UUID? in
            guard monitor.status.key.hasPrefix("button_mapping.status.connected") else {
                return nil
            }
            return monitor.profileID
        })
        if let readyHIDProfileID { activeHIDProfileIDs.insert(readyHIDProfileID) }
        let pairedReplacements = settings.reconcileComplementaryRemoteProfiles(
            connectedProfileIDs: liveProfileIDs,
            activeHIDProfileIDs: activeHIDProfileIDs
        )
        replacements.merge(pairedReplacements) { existing, _ in existing }
        func finalProfileID(_ profileID: UUID) -> UUID {
            var current = profileID
            var seen = Set<UUID>()
            while let next = replacements[current], next != current, seen.insert(current).inserted {
                current = next
            }
            return current
        }
        replacements = Dictionary(uniqueKeysWithValues: replacements.map {
            ($0.key, finalProfileID($0.value))
        })
        guard !replacements.isEmpty else { return }
        for (discarded, kept) in replacements {
            if let name = remoteSystemDeviceNames[discarded], remoteSystemDeviceNames[kept] == nil {
                remoteSystemDeviceNames[kept] = name
            }
            remoteSystemDeviceNames.removeValue(forKey: discarded)
            if let level = remoteBatteryLevels[discarded], remoteBatteryLevels[kept] == nil {
                remoteBatteryLevels[kept] = level
            }
            remoteBatteryLevels.removeValue(forKey: discarded)
            if let state = remotePowerStates[discarded], remotePowerStates[kept] == nil {
                remotePowerStates[kept] = state
            }
            remotePowerStates.removeValue(forKey: discarded)
            if let model = pendingRemoteModels[discarded], pendingRemoteModels[kept] == nil {
                pendingRemoteModels[kept] = model
            }
            pendingRemoteModels.removeValue(forKey: discarded)
            if let readiness = remoteButtonReadiness[discarded], remoteButtonReadiness[kept] == nil {
                remoteButtonReadiness[kept] = readiness
            }
            remoteButtonReadiness.removeValue(forKey: discarded)
            if let recovery = remoteRecoveryStates[discarded], remoteRecoveryStates[kept] == nil {
                remoteRecoveryStates[kept] = recovery
            }
            remoteRecoveryStates.removeValue(forKey: discarded)
            lastLoggedCardStatuses.removeValue(forKey: discarded)
            lastLoggedCardReadiness.removeValue(forKey: discarded)
            screenshotCardStatuses.removeValue(forKey: discarded)
            screenshotCardStatusDisplayOverrides.removeValue(forKey: discarded)
            for (device, profileID) in appleRemoteProfileIDs where profileID == discarded {
                appleRemoteProfileIDs[device] = kept
            }
        }
        connectedRemoteProfileIDs = Set(connectedRemoteProfileIDs.map {
            replacements[$0] ?? $0
        })
        refreshBluetoothPresentation()
        AppLogger.shared.write(
            "REMOTE PROFILES phase=completed result=collapsed merged=\(replacements.count) " +
                "remaining=\(settings.remoteDeviceProfiles.count) " +
                "source=\(readyHIDProfileID == nil ? "metadata_refresh" : "hid_ready")"
        )
    }

    private func refreshBluetoothPresentation() {
        defer { logRemoteCardStatusChanges() }
        let allStates = bluetoothBridgeStates.values
        let connectedBluetoothProfileIDs = Set<UUID>(bluetoothBridges.compactMap { identifier, bridge in
            guard let profileID = settings.profileID(forBluetoothIdentifier: identifier),
                  let state = bluetoothBridgeStates[ObjectIdentifier(bridge)],
                  case .ready = state
            else { return nil }
            return profileID
        })
        let nextConnectedRemoteProfileIDs = connectedBluetoothProfileIDs
            .union(connectedAppleRemoteProfileIDs)
            .union(connectedChromecastProfileIDs)
        // 按键路径也会调用本方法；值没变时重新赋值 `@Published` 会空发
        // `objectWillChange`，让观察整个 model 的设置页在每次按键时重算。
        if connectedRemoteProfileIDs != nextConnectedRemoteProfileIDs {
            connectedRemoteProfileIDs = nextConnectedRemoteProfileIDs
        }
        let bluetoothIsReady = allStates.contains { state in
            if case .ready = state { return true }
            return false
        }
        let nextIsConnected = bluetoothIsReady
            || !connectedAppleRemoteProfileIDs.isEmpty
            || !connectedChromecastProfileIDs.isEmpty
        if isConnected != nextIsConnected {
            isConnected = nextIsConnected
        }
        if !isConnected {
            MainActor.assumeIsolated {
                functionPanel.close(reason: "remote_disconnected")
            }
        }
        let nextConnectionStatus: LocalizedMessage
        if let selected = settings.selectedRemoteProfile,
           selected.model.usesPrivateAdapter,
           !nextConnectedRemoteProfileIDs.contains(selected.id) {
            nextConnectionStatus = LocalizedMessage("connection.status.searching")
        } else if let selectedRemoteProfileID = settings.selectedRemoteProfileID,
           connectedAppleRemoteProfileIDs.contains(selectedRemoteProfileID) {
            nextConnectionStatus = LocalizedMessage("connection.status.apple_remote_connected")
        } else if let selectedRemoteProfileID = settings.selectedRemoteProfileID,
                  connectedChromecastProfileIDs.contains(selectedRemoteProfileID) {
            nextConnectionStatus = LocalizedMessage("connection.status.chromecast_connected")
        } else if let selectedBluetoothBridge,
           let state = bluetoothBridgeStates[ObjectIdentifier(selectedBluetoothBridge)] {
            nextConnectionStatus = state.message
        } else if let ready = allStates.first(where: { state in
            if case .ready = state { return true }
            return false
        }) {
            nextConnectionStatus = ready.message
        } else if !connectedAppleRemoteProfileIDs.isEmpty {
            nextConnectionStatus = LocalizedMessage("connection.status.apple_remote_connected")
        } else if !connectedChromecastProfileIDs.isEmpty {
            nextConnectionStatus = LocalizedMessage("connection.status.chromecast_connected")
        } else if let state = allStates.first {
            nextConnectionStatus = state.message
        } else {
            nextConnectionStatus = LocalizedMessage("connection.status.searching")
        }
        if connectionStatus != nextConnectionStatus {
            connectionStatus = nextConnectionStatus
        }
    }

    private func handleAppleRemoteConnection(_ connection: SiriRemoteConnection) {
        if connection.isConnected {
            let existingProfileID = settings.profileID(forHIDFingerprint: connection.fingerprint)
            let profileID = existingProfileID
                ?? settings.registerAppleSiriRemote(
                    fingerprint: connection.fingerprint,
                    model: connection.model
                )
            settings.updateRemoteProfileModel(profileID, model: connection.model)
            appleRemoteProfileIDs[connection.device] = profileID
            connectedAppleRemoteProfileIDs.insert(profileID)
            if appleRemoteActiveButtons[connection.device] == nil {
                appleRemoteActiveButtons[connection.device] = []
            }
            if appleRemoteActiveControlIDs[connection.device] == nil {
                appleRemoteActiveControlIDs[connection.device] = []
            }
            AppLogger.shared.write(
                "APPLE REMOTE CONNECTION phase=completed result=connected " +
                    "model=\(connection.model.rawValue) " +
                    "profile_resolution=\(existingProfileID == nil ? "created" : "reused") " +
                    "connected_devices=\(connectedAppleRemoteProfileIDs.count)"
            )
        } else {
            if let profileID = appleRemoteProfileIDs.removeValue(forKey: connection.device) {
                membershipFeature.resetRemoteModes(source: "apple:\(profileID.uuidString)")
                membershipFeature.resetCommonPhrases(source: "apple:\(profileID.uuidString)")
                connectedAppleRemoteProfileIDs.remove(profileID)
                remoteBatteryLevels.removeValue(forKey: profileID)
                remotePowerStates.removeValue(forKey: profileID)
            }
            resetAppleRemoteState(for: connection.device, reason: "device_disconnected")
            AppLogger.shared.write(
                "APPLE REMOTE CONNECTION phase=completed result=disconnected " +
                    "model=\(connection.model.rawValue) " +
                    "connected_devices=\(connectedAppleRemoteProfileIDs.count)"
            )
        }
        refreshAppleRemoteActiveButtons()
        refreshAppleRemoteActiveControlIDs()
        refreshAppleRemoteHIDStatus()
        refreshBluetoothPresentation()
        if connection.isConnected { refreshRemoteDeviceNames(reason: .connection) }
    }

    private func handleAppleRemotePowerSnapshot(_ snapshot: SiriRemotePowerSnapshot) {
        guard let profileID = appleRemoteProfileIDs[snapshot.device] else {
            AppLogger.shared.write(
                "APPLE REMOTE POWER_BRIDGE phase=ignored result=profile_unavailable " +
                    "model=\(snapshot.model.rawValue) availability=\(snapshot.availability.rawValue)"
            )
            return
        }
        if snapshot.availability == .available {
            if let level = snapshot.level {
                remoteBatteryLevels[profileID] = min(100, max(0, level))
            } else {
                remoteBatteryLevels.removeValue(forKey: profileID)
            }
            remotePowerStates[profileID] = snapshot.powerState
        } else {
            remoteBatteryLevels.removeValue(forKey: profileID)
            remotePowerStates.removeValue(forKey: profileID)
        }
        AppLogger.shared.write(
            "APPLE REMOTE POWER_BRIDGE phase=completed result=\(snapshot.availability.rawValue) " +
                "model=\(snapshot.model.rawValue) " +
                "level=\(snapshot.level.map(String.init) ?? "unknown") " +
                "state=\(snapshot.powerState.logValue) source=\(snapshot.source)"
        )
    }

    private func handleAppleRemoteControlEvent(_ event: SiriRemoteControlEvent) {
        let control = event.control
        if event.phase == .cancelled {
            resetAppleRemoteState(
                for: event.device,
                reason: event.cancellationReason ?? "unknown"
            )
            return
        }
        let suppressConfiguredAction = OnboardingControlValidationPolicy
            .suppressConfiguredActions(
                at: settings.onboardingStep,
                source: settings.onboardingControlSource
            )
        if suppressConfiguredAction, control == .siri {
            AppLogger.shared.write(
                "ONBOARDING CONTROLS button=siri source=apple_remote action=suppressed"
            )
            return
        }
        if control == .siri {
            guard let profileID = appleRemoteProfileIDs[event.device] else {
                AppLogger.shared.write(
                    "APPLE REMOTE VOICE phase=failed result=profile_unavailable"
                )
                return
            }
            // 苹果遥控器只有语音是会员功能；连接、按键与触摸此前已经放行。
            // 无权益时按键不进入采集，也不唤醒输入法，避免出现「有反应但没字」。
            guard canStartAppleRemoteVoice else {
                if event.phase == .began {
                    AppLogger.shared.write(
                        "APPLE REMOTE VOICE phase=blocked result=membership_required " +
                            "reason=siri_remote_voice_entitlement"
                    )
                }
                return
            }
            if event.phase == .began {
                selectRemoteProfile(profileID)
            }
            var activeControlIDs = appleRemoteActiveControlIDs[event.device, default: []]
            if event.phase == .began {
                activeControlIDs.insert(control.rawValue)
            } else {
                activeControlIDs.remove(control.rawValue)
            }
            appleRemoteActiveControlIDs[event.device] = activeControlIDs
            refreshAppleRemoteActiveControlIDs()
            switch event.phase {
            case .began:
                beginAppleRemoteVoice(for: event.device)
            case .ended:
                endAppleRemoteVoice(for: event.device, reason: "released")
            case .cancelled:
                break
            }
            return
        }
        let profileID = appleRemoteProfileIDs[event.device]
        let nativeEdge: RemoteEventEdge = event.phase == .began ? .down : .up
        let needsEventFilter = !siriNativeKeyMapper.isPrepared
        let ownsMappedInput = profileID != nil && (settings.customMappingEnabled || suppressConfiguredAction)
        if needsEventFilter, ownsMappedInput {
            // The session tap can receive a native media event while the main thread
            // updates settings or publishes UI state for the same physical edge.
            hidEventSuppressor.arm(nativeEvents: control.nativeEvents, edge: nativeEdge)
        }
        if control == .select, !appleRemoteAppSwitcherSession.isActive {
            if !suppressConfiguredAction,
               event.phase == .began,
               siriRemoteCursorFeedback.activateHoveredElementIfAvailable() {
                appleRemoteHoverClickDevices.insert(event.device)
                if needsEventFilter, !ownsMappedInput {
                    hidEventSuppressor.arm(nativeEvents: control.nativeEvents, edge: nativeEdge)
                }
                AppLogger.shared.write(
                    "APPLE REMOTE HOVER_CLICK phase=began result=activated action=ax_press"
                )
                return
            }
            if !suppressConfiguredAction,
               event.phase == .ended,
               appleRemoteHoverClickDevices.remove(event.device) != nil {
                if needsEventFilter, !ownsMappedInput {
                    hidEventSuppressor.arm(nativeEvents: control.nativeEvents, edge: nativeEdge)
                }
                AppLogger.shared.write(
                    "APPLE REMOTE HOVER_CLICK phase=ended result=consumed"
                )
                return
            }
        }
        if event.phase == .began, control.isOnTouchSurface {
            siriRemoteCursorFeedback.cancelInteraction(reason: "surface_button")
        }
        guard settings.customMappingEnabled || suppressConfiguredAction else {
            if event.phase == .began {
                AppLogger.shared.write(
                    "APPLE REMOTE ACTION phase=completed result=system_managed " +
                        "control=\(control.rawValue)"
                )
            }
            return
        }
        guard let profileID else {
            AppLogger.shared.write(
                "APPLE REMOTE ACTION phase=failed result=profile_unavailable " +
                    "control=\(control.rawValue)"
            )
            return
        }
        if event.phase == .began {
            selectRemoteProfile(profileID)
        }
        var activeControlIDs = appleRemoteActiveControlIDs[event.device, default: []]
        if event.phase == .began {
            activeControlIDs.insert(control.rawValue)
        } else {
            activeControlIDs.remove(control.rawValue)
        }
        appleRemoteActiveControlIDs[event.device] = activeControlIDs
        refreshAppleRemoteActiveControlIDs()
        guard let button = control.remoteButton else {
            if event.phase == .began {
                AppLogger.shared.write(
                    "APPLE REMOTE ACTION phase=completed result=unmapped " +
                        "control=\(control.rawValue)"
                )
            }
            return
        }
        AppLogger.shared.write(
            "APPLE REMOTE NATIVE_EVENT phase=\(needsEventFilter ? "armed" : "source_mapped") control=\(control.rawValue) " +
                "edge=\(nativeEdge == .down ? "down" : "up") " +
                "candidates=\(control.nativeEvents.count)"
        )
        handleAppleRemoteButton(
            button,
            phase: event.phase == .began ? .press : .release,
            device: event.device,
            profileID: profileID
        )
    }

    private func handleAppleRemoteButton(
        _ button: RemoteButton,
        phase: RemoteButtonPhase,
        device: SiriRemoteDeviceIdentity,
        profileID: UUID
    ) {
        if phase == .release {
            cancelAppleRemoteRepeat(
                for: button,
                device: device,
                reason: "released"
            )
        }
        var buttons = appleRemoteActiveButtons[device, default: []]
        if phase == .press {
            buttons.insert(button)
            lastRemoteButtonPressProfileID = profileID
            lastRemoteButtonPress = button
        } else {
            buttons.remove(button)
        }
        appleRemoteActiveButtons[device] = buttons
        refreshAppleRemoteActiveButtons()

        if OnboardingControlValidationPolicy.suppressConfiguredActions(
            at: settings.onboardingStep,
            source: settings.onboardingControlSource
        ) {
            if phase == .press {
                AppLogger.shared.write(
                    "ONBOARDING CONTROLS button=\(button.rawValue) source=apple_remote action=suppressed"
                )
            }
            return
        }

        if handleButtonGestureLearning(
            phase,
            button: button,
            profileID: profileID
        ) { return }

        if membershipFeature.handleRemoteMode(
            button: button.rawValue,
            phase: phase.rawValue,
            source: "apple:\(profileID.uuidString)"
        ) { return }

        if !macroFeature.isEditorActive,
           membershipFeature.handleCommonPhrase(
               button: button.rawValue,
               phase: phase.rawValue,
               source: "apple:\(profileID.uuidString)"
           ) {
            if phase == .press {
                mousePointerMotion.stopAll(reason: "common_phrases")
            }
            return
        }

        if appleRemoteAppSwitcherSession.isActive {
            if phase == .release {
                AppLogger.shared.write(
                    "APPLE REMOTE APP SWITCHER " +
                        "operation_id=\(appleRemoteAppSwitcherOperationLabel) " +
                        "phase=release_ignored button=\(button.rawValue)"
                )
                return
            }
            if handleAppleRemoteAppSwitcherControlPress(button) {
                return
            }
            finishAppleRemoteAppSwitcher(
                reason: "unrelated_button_\(button.rawValue)",
                confirmed: false
            )
            return
        }

        if macroFeature.isEditorActive {
            if phase == .press {
                macroFeature.noteButtonInteraction(button: button)
            }
            AppLogger.shared.write(
                "APPLE REMOTE BUTTON phase=\(phase.rawValue) button=\(button.rawValue) " +
                    "path=binding_editor_capture"
            )
            return
        }

        handleConfiguredButtonInteraction(phase, button: button, profileID: profileID,
            source: "apple:\(device)") { [weak self] trigger, configured in
                self?.performAppleRemoteConfiguredAction(for: button, trigger: trigger,
                    profileID: profileID, captured: configured) ?? false
            }

    }

    private func startAppleRemoteRepeatIfNeeded(
        for button: RemoteButton,
        device: SiriRemoteDeviceIdentity,
        profileID: UUID
    ) {
        let configured = settings.configuredAction(
            for: button,
            trigger: .singleClick,
            profileID: profileID
        )
        let hasSecondaryAction = appleRemoteHasSecondaryAction(
            for: button,
            profileID: profileID
        )
        guard let interval = AppleRemoteInteractionPolicy.repeatIntervalMilliseconds(
            for: button,
            configured: configured,
            hasSecondaryAction: hasSecondaryAction,
            hasSingleActionOverride: macroFeature.hasActiveBinding(
                profileID: profileID,
                button: button,
                trigger: .singleClick
            ),
            frontmostBundleIdentifier: NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        ) else { return }

        let key = AppleRemoteButtonGestureKey(device: device, button: button)
        cancelAppleRemoteRepeat(for: button, device: device, reason: "replaced")
        appleRemoteRepeatOperationCounter &+= 1
        let operationID = appleRemoteRepeatOperationCounter
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(
            deadline: .now() + .milliseconds(Int(HIDRemoteTiming.repeatStartMilliseconds)),
            repeating: .milliseconds(Int(interval))
        )
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            guard self.appleRemoteActiveButtons[device]?.contains(button) == true,
                  self.appleRemoteProfileIDs[device] == profileID
            else {
                self.cancelAppleRemoteRepeat(
                    for: button,
                    device: device,
                    reason: "input_inactive"
                )
                return
            }
            let current = self.settings.configuredAction(
                for: button,
                trigger: .singleClick,
                profileID: profileID
            )
            guard current == configured,
                  AppleRemoteInteractionPolicy.repeatIntervalMilliseconds(
                      for: button,
                      configured: current,
                      hasSecondaryAction: self.appleRemoteHasSecondaryAction(
                          for: button,
                          profileID: profileID
                      ),
                      hasSingleActionOverride: self.macroFeature.hasActiveBinding(
                          profileID: profileID,
                          button: button,
                          trigger: .singleClick
                      ),
                      frontmostBundleIdentifier:
                          NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                  ) != nil
            else {
                self.cancelAppleRemoteRepeat(
                    for: button,
                    device: device,
                    reason: "configuration_changed"
                )
                return
            }
            guard KeyboardInjector.isAccessibilityTrusted else {
                _ = KeyboardInjector.requestAccessibilityAccess()
                self.cancelAppleRemoteRepeat(
                    for: button,
                    device: device,
                    reason: "accessibility_required"
                )
                return
            }
            guard self.performExternalConfiguredAction(current) else {
                self.cancelAppleRemoteRepeat(
                    for: button,
                    device: device,
                    reason: "submission_failed"
                )
                return
            }
            self.appleRemoteRepeatCounts[key, default: 0] += 1
        }
        appleRemoteRepeatTimers[key] = timer
        appleRemoteRepeatCounts[key] = 0
        appleRemoteRepeatOperationIDs[key] = operationID
        timer.resume()
        AppLogger.shared.write(
            "APPLE REMOTE REPEAT operation_id=\(operationID) phase=started result=scheduled " +
                "button=\(button.rawValue) action=\(configured.action.rawValue) " +
                "start_delay_ms=\(HIDRemoteTiming.repeatStartMilliseconds) interval_ms=\(interval)"
        )
    }

    private func cancelAppleRemoteRepeat(
        for button: RemoteButton,
        device: SiriRemoteDeviceIdentity,
        reason: String
    ) {
        let key = AppleRemoteButtonGestureKey(device: device, button: button)
        guard let timer = appleRemoteRepeatTimers.removeValue(forKey: key) else { return }
        timer.cancel()
        let repeatCount = appleRemoteRepeatCounts.removeValue(forKey: key) ?? 0
        let operationID = appleRemoteRepeatOperationIDs.removeValue(forKey: key) ?? 0
        AppLogger.shared.write(
            "APPLE REMOTE REPEAT operation_id=\(operationID) phase=completed result=stopped " +
                "button=\(button.rawValue) reason=\(reason) repeat_count=\(repeatCount)"
        )
    }

    private func appleRemoteHasSecondaryAction(
        for button: RemoteButton,
        profileID: UUID
    ) -> Bool {
        settings.hasSecondaryAction(for: button, profileID: profileID) ||
            [.doubleClick, .longPress].contains { trigger in
                macroFeature.hasActiveBinding(
                    profileID: profileID,
                    button: button,
                    trigger: trigger
                )
            }
    }

    private func processAppleRemoteGestureCommands(
        _ commands: [RemoteButtonGestureRecognizer.Command],
        device: SiriRemoteDeviceIdentity,
        profileID: UUID
    ) -> Bool {
        for command in commands {
            switch command {
            case let .scheduleDoubleClickTimeout(button):
                scheduleAppleRemoteDoubleClickTimeout(
                    for: button,
                    device: device,
                    profileID: profileID
                )
            case let .cancelDoubleClickTimeout(button):
                appleRemoteDoubleClickTimers.removeValue(forKey: .init(
                    device: device,
                    button: button
                ))?.cancel()
            case let .scheduleLongPressTimeout(button):
                scheduleAppleRemoteLongPressTimeout(
                    for: button,
                    device: device,
                    profileID: profileID
                )
            case let .cancelLongPressTimeout(button):
                appleRemoteLongPressTimers.removeValue(forKey: .init(
                    device: device,
                    button: button
                ))?.cancel()
            case let .trigger(button, trigger):
                guard performAppleRemoteConfiguredAction(
                    for: button,
                    trigger: trigger,
                    profileID: profileID
                ) else { return false }
            }
        }
        return true
    }

    private func scheduleAppleRemoteDoubleClickTimeout(
        for button: RemoteButton,
        device: SiriRemoteDeviceIdentity,
        profileID: UUID
    ) {
        let key = AppleRemoteButtonGestureKey(device: device, button: button)
        appleRemoteDoubleClickTimers.removeValue(forKey: key)?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(300))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            appleRemoteDoubleClickTimers.removeValue(forKey: key)
            guard var recognizer = appleRemoteGestureRecognizers[device] else { return }
            let commands = recognizer.doubleClickTimedOut(button)
            appleRemoteGestureRecognizers[device] = recognizer
            _ = processAppleRemoteGestureCommands(
                commands,
                device: device,
                profileID: profileID
            )
        }
        appleRemoteDoubleClickTimers[key] = timer
        timer.resume()
    }

    private func scheduleAppleRemoteLongPressTimeout(
        for button: RemoteButton,
        device: SiriRemoteDeviceIdentity,
        profileID: UUID
    ) {
        let key = AppleRemoteButtonGestureKey(device: device, button: button)
        appleRemoteLongPressTimers.removeValue(forKey: key)?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(550))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            appleRemoteLongPressTimers.removeValue(forKey: key)
            guard var recognizer = appleRemoteGestureRecognizers[device] else { return }
            let commands = recognizer.longPressTimedOut(button)
            appleRemoteGestureRecognizers[device] = recognizer
            _ = processAppleRemoteGestureCommands(
                commands,
                device: device,
                profileID: profileID
            )
        }
        appleRemoteLongPressTimers[key] = timer
        timer.resume()
    }

    private func performAppleRemoteConfiguredAction(
        for button: RemoteButton,
        trigger: ButtonTrigger,
        profileID: UUID,
        captured: ConfiguredButtonAction? = nil
    ) -> Bool {
        if MainActor.assumeIsolated({
            functionPanel.handle(button: button, trigger: trigger, source: "apple")
        }) {
            return true
        }
        if performButtonProfileBoundAction(
            profileID: profileID,
            button: button,
            trigger: trigger,
            source: "apple:\(profileID.uuidString)"
        ) {
            settings.recordButtonPress(
                control: .remoteButton(button),
                source: .bluetoothRemote
            )
            AppLogger.shared.write(
                "APPLE REMOTE BUTTON phase=completed result=submitted " +
                    "button=\(button.rawValue) trigger=\(trigger.rawValue) action=private_feature"
            )
            return true
        }
        let configured = captured ?? settings.configuredAction(
            for: button,
            trigger: trigger,
            profileID: profileID
        )
        if configured.action == .appSwitcher {
            return performAppleRemoteAppSwitcher(for: button, trigger: trigger, profileID: profileID)
        }
        let handled: Bool
        if configured.action.isAppInternal {
            handled = performInternalAction(
                configured.action,
                source: "apple:\(profileID.uuidString)",
                openingButton: button
            )
        } else {
            guard requireAccessibilityForAction(configured) else {
                AppLogger.shared.write(
                    "APPLE REMOTE BUTTON phase=failed result=accessibility_required " +
                        "button=\(button.rawValue) trigger=\(trigger.rawValue)"
                )
                return false
            }
            handled = performExternalConfiguredAction(
                configured,
                openingButton: button
            )
        }
        if handled {
            settings.recordButtonPress(
                control: .remoteButton(button),
                source: .bluetoothRemote
            )
        }
        AppLogger.shared.write(
            "APPLE REMOTE BUTTON phase=completed result=\(handled ? "submitted" : "failed") " +
                "button=\(button.rawValue) trigger=\(trigger.rawValue) " +
                "action=\(configured.action.rawValue)"
        )
        return handled
    }

    private func performAppleRemoteAppSwitcher(
        for button: RemoteButton,
        trigger: ButtonTrigger,
        profileID: UUID? = nil
    ) -> Bool {
        let wasActive = appleRemoteAppSwitcherSession.isActive
        if !wasActive {
            appleRemoteAppSwitcherProfileID = profileID
            beginAppleRemoteAppSwitcherDiagnostics()
        }
        let phase = wasActive ? "tab" : "start"
        appleRemoteAppSwitcherTabCount += 1
        let submitted = appleRemoteAppSwitcherSession.trigger()
        AppLogger.shared.write(
            "APPLE REMOTE APP SWITCHER " +
                "operation_id=\(appleRemoteAppSwitcherOperationLabel) phase=\(phase) " +
                "button=\(button.rawValue) trigger=\(trigger.rawValue) " +
                "is_active_before=\(wasActive) " +
                "is_active_after=\(appleRemoteAppSwitcherSession.isActive) " +
                "success=\(submitted)"
        )
        if submitted {
            if !wasActive {
                appleRemoteCircularNavigation.reset()
                siriRemoteFeature.setTouchRoutingMode(.circularNavigation)
                startAppleRemoteAppSwitcherLifecycle()
                AppLogger.shared.write(
                    "APPLE REMOTE TOUCH_CONTEXT " +
                        "operation_id=\(appleRemoteAppSwitcherOperationLabel) " +
                        "phase=started result=active " +
                        "context=app_switcher direction=clockwise_next"
                )
            }
            scheduleAppleRemoteAppSwitcherTimeout()
        } else if wasActive {
            finishAppleRemoteAppSwitcher(reason: "tab_failed", confirmed: false)
        } else {
            finishAppleRemoteAppSwitcher(reason: "start_failed", confirmed: false)
        }
        return submitted
    }

    private func handleAppleRemoteContextualScroll(_ pixels: Double) -> Bool {
        guard appleRemoteAppSwitcherSession.isActive else {
            AppLogger.shared.write(
                "APPLE REMOTE TOUCH_CONTEXT operation_id=none " +
                    "phase=ignored result=context_inactive " +
                    "context=app_switcher"
            )
            return false
        }

        let steps = appleRemoteCircularNavigation.consume(pixels)
        guard steps != 0 else {
            AppLogger.shared.write(
                "APPLE REMOTE TOUCH_CONTEXT " +
                    "operation_id=\(appleRemoteAppSwitcherOperationLabel) " +
                    "phase=accumulating result=pending " +
                    "context=app_switcher pixels=\(pixels)"
            )
            return true
        }

        let movesLeft = AppleRemoteCircularNavigationAccumulator.movesLeft(for: steps)
        appleRemoteAppSwitcherTouchNavigationSteps += abs(steps)
        for completedStep in 0..<abs(steps) {
            guard appleRemoteAppSwitcherSession.moveSelection(left: movesLeft) else {
                AppLogger.shared.write(
                    "APPLE REMOTE TOUCH_CONTEXT " +
                        "operation_id=\(appleRemoteAppSwitcherOperationLabel) " +
                        "phase=navigate result=failed " +
                        "context=app_switcher direction=\(movesLeft ? "left" : "right") " +
                        "completed_steps=\(completedStep) requested_steps=\(abs(steps))"
                )
                finishAppleRemoteAppSwitcher(
                    reason: "touch_navigate_failed",
                    confirmed: false
                )
                return false
            }
        }

        scheduleAppleRemoteAppSwitcherTimeout()
        AppLogger.shared.write(
            "APPLE REMOTE TOUCH_CONTEXT " +
                "operation_id=\(appleRemoteAppSwitcherOperationLabel) " +
                "phase=navigate result=submitted " +
                "context=app_switcher direction=\(movesLeft ? "left" : "right") " +
                "steps=\(abs(steps)) pixels=\(pixels)"
        )
        return true
    }

    private func handleAppleRemoteAppSwitcherControlPress(
        _ button: RemoteButton
    ) -> Bool {
        switch button {
        case .ok:
            appleRemoteAppSwitcherButtonConfirmationCount += 1
            let confirmed = appleRemoteAppSwitcherSession.confirm()
            finishAppleRemoteAppSwitcher(
                reason: confirmed ? "confirmed" : "confirm_failed",
                confirmed: confirmed
            )
            return true
        case .back:
            finishAppleRemoteAppSwitcher(reason: "back", confirmed: false)
            return true
        case .left, .right:
            if button == .left {
                appleRemoteAppSwitcherButtonLeftCount += 1
            } else {
                appleRemoteAppSwitcherButtonRightCount += 1
            }
            let moved = appleRemoteAppSwitcherSession.moveSelection(left: button == .left)
            AppLogger.shared.write(
                "APPLE REMOTE APP SWITCHER " +
                    "operation_id=\(appleRemoteAppSwitcherOperationLabel) " +
                    "phase=navigate button=\(button.rawValue) " +
                    "direction=\(button == .left ? "left" : "right") success=\(moved)"
            )
            if moved {
                scheduleAppleRemoteAppSwitcherTimeout()
            } else {
                finishAppleRemoteAppSwitcher(reason: "navigate_failed", confirmed: false)
            }
            return true
        case .up, .down:
            AppLogger.shared.write(
                "APPLE REMOTE APP SWITCHER " +
                    "operation_id=\(appleRemoteAppSwitcherOperationLabel) " +
                    "phase=navigate button=\(button.rawValue) " +
                    "direction=unsupported success=true"
            )
            return true
        default:
            guard settings.action(for: button, profileID: appleRemoteAppSwitcherProfileID) == .appSwitcher
            else { return false }
            _ = performAppleRemoteAppSwitcher(for: button, trigger: .singleClick)
            return true
        }
    }

    private func scheduleAppleRemoteAppSwitcherTimeout() {
        appleRemoteAppSwitcherTimeout?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(
            deadline: .now() + .milliseconds(Int(HIDRemoteTiming.appSwitcherTimeoutMilliseconds))
        )
        timer.setEventHandler { [weak self] in
            self?.finishAppleRemoteAppSwitcher(reason: "timeout", confirmed: false)
        }
        appleRemoteAppSwitcherTimeout = timer
        timer.resume()
    }

    private func startAppleRemoteAppSwitcherLifecycle() {
        membershipFeature.closeRemoteModes(reason: "app_switcher")
        mousePointerMotion.stopAll(reason: "app_switcher")
        scheduleAppleRemoteAppSwitcherTimeout()
        appleRemoteAppSwitcherFrontmostMonitor?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(
            deadline: .now() + .milliseconds(Int(HIDRemoteTiming.appSwitcherFrontmostPollMilliseconds)),
            repeating: .milliseconds(Int(HIDRemoteTiming.appSwitcherFrontmostPollMilliseconds))
        )
        timer.setEventHandler { [weak self] in
            guard let self,
                  self.appleRemoteAppSwitcherSession.isActive,
                  let origin = self.appleRemoteAppSwitcherOriginBundleIdentifier,
                  let current = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                  current != origin
            else { return }
            self.finishAppleRemoteAppSwitcher(reason: "frontmost_changed", confirmed: false)
        }
        appleRemoteAppSwitcherFrontmostMonitor = timer
        timer.resume()
    }

    private var appleRemoteAppSwitcherOperationLabel: String {
        appleRemoteAppSwitcherOperationID.map(String.init) ?? "none"
    }

    private func beginAppleRemoteAppSwitcherDiagnostics() {
        appleRemoteAppSwitcherOperationCounter &+= 1
        appleRemoteAppSwitcherOperationID = appleRemoteAppSwitcherOperationCounter
        appleRemoteAppSwitcherStartedUptime = ProcessInfo.processInfo.systemUptime
        appleRemoteAppSwitcherOriginBundleIdentifier =
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        appleRemoteAppSwitcherTabCount = 0
        appleRemoteAppSwitcherTouchNavigationSteps = 0
        appleRemoteAppSwitcherButtonLeftCount = 0
        appleRemoteAppSwitcherButtonRightCount = 0
        appleRemoteAppSwitcherTouchConfirmationCount = 0
        appleRemoteAppSwitcherButtonConfirmationCount = 0
    }

    private func appleRemoteAppSwitcherSummary() -> String {
        let elapsedMilliseconds = Int(
            max(
                0,
                (ProcessInfo.processInfo.systemUptime -
                    (appleRemoteAppSwitcherStartedUptime ?? ProcessInfo.processInfo.systemUptime)) * 1_000
            )
        )
        return "tab_count=\(appleRemoteAppSwitcherTabCount) " +
            "touch_navigation_steps=\(appleRemoteAppSwitcherTouchNavigationSteps) " +
            "button_left_count=\(appleRemoteAppSwitcherButtonLeftCount) " +
            "button_right_count=\(appleRemoteAppSwitcherButtonRightCount) " +
            "touch_confirmation_count=\(appleRemoteAppSwitcherTouchConfirmationCount) " +
            "button_confirmation_count=\(appleRemoteAppSwitcherButtonConfirmationCount) " +
            "elapsed_ms=\(elapsedMilliseconds)"
    }

    private func resetAppleRemoteAppSwitcherDiagnostics() {
        appleRemoteAppSwitcherProfileID = nil
        appleRemoteAppSwitcherOperationID = nil
        appleRemoteAppSwitcherStartedUptime = nil
        appleRemoteAppSwitcherOriginBundleIdentifier = nil
        appleRemoteAppSwitcherTabCount = 0
        appleRemoteAppSwitcherTouchNavigationSteps = 0
        appleRemoteAppSwitcherButtonLeftCount = 0
        appleRemoteAppSwitcherButtonRightCount = 0
        appleRemoteAppSwitcherTouchConfirmationCount = 0
        appleRemoteAppSwitcherButtonConfirmationCount = 0
    }

    private func appleRemoteAppSwitcherTerminalResult(
        reason: String,
        commandReleased: Bool
    ) -> String {
        guard commandReleased else { return "submission_failed" }
        if reason == "timeout" { return "timed_out" }
        if reason.contains("failed") { return "submission_failed" }
        if reason == "frontmost_changed" { return "diagnostic_unknown" }
        return "cancelled"
    }

    private func finishAppleRemoteAppSwitcher(reason: String, confirmed: Bool) {
        let operationID = appleRemoteAppSwitcherOperationID.map(String.init)
        let origin = appleRemoteAppSwitcherOriginBundleIdentifier ?? "unknown"
        let summary = appleRemoteAppSwitcherSummary()
        let wasActive = appleRemoteAppSwitcherSession.isActive
        appleRemoteAppSwitcherTimeout?.cancel()
        appleRemoteAppSwitcherTimeout = nil
        appleRemoteAppSwitcherFrontmostMonitor?.cancel()
        appleRemoteAppSwitcherFrontmostMonitor = nil
        appleRemoteCircularNavigation.reset()
        siriRemoteFeature.setTouchRoutingMode(.standard)
        let releaseSubmitted: Bool
        if appleRemoteAppSwitcherSession.isActive {
            releaseSubmitted = appleRemoteAppSwitcherSession.cancel()
        } else {
            releaseSubmitted = true
        }
        let current = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown"
        guard let operationID else {
            AppLogger.shared.write(
                "APPLE REMOTE APP SWITCHER operation_id=none " +
                    "phase=finish_ignored result=no_active_operation reason=\(reason) " +
                    "is_active_before=\(wasActive) " +
                    "is_active_after=\(appleRemoteAppSwitcherSession.isActive) " +
                    "command_release=\(releaseSubmitted)"
            )
            resetAppleRemoteAppSwitcherDiagnostics()
            return
        }
        AppLogger.shared.write(
            "APPLE REMOTE APP SWITCHER operation_id=\(operationID) " +
                "phase=ended reason=\(reason) confirmed=\(confirmed) " +
                "origin=\(origin) current=\(current) " +
                "is_active_before=\(wasActive) " +
                "is_active_after=\(appleRemoteAppSwitcherSession.isActive) " +
                "command_release=\(releaseSubmitted) \(summary)"
        )
        if confirmed {
            scheduleAppleRemoteAppSwitcherVisibilityProbe(
                operationID: operationID,
                origin: origin,
                summary: summary,
                probeIndex: 0,
                targetBundleIdentifier: nil
            )
        } else {
            let terminalResult = appleRemoteAppSwitcherTerminalResult(
                reason: reason,
                commandReleased: releaseSubmitted
            )
            AppLogger.shared.write(
                "APPLE REMOTE APP SWITCHER operation_id=\(operationID) " +
                    "phase=terminal terminal_result=\(terminalResult) " +
                    "reason=\(reason) \(summary)"
            )
        }
        resetAppleRemoteAppSwitcherDiagnostics()
    }

    private func scheduleAppleRemoteAppSwitcherVisibilityProbe(
        operationID: String,
        origin: String,
        summary: String,
        probeIndex: Int,
        targetBundleIdentifier: String?
    ) {
        let delays = HIDRemoteTiming.appSwitcherVisibilityProbeMilliseconds
        guard probeIndex < delays.count else { return }
        let delay = probeIndex == 0 ? delays[0] : delays[probeIndex] - delays[probeIndex - 1]
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .milliseconds(Int(delay))
        ) { [weak self] in
            guard let self else { return }
            let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown"
            let originIsKnown = origin != "unknown"
            let target = targetBundleIdentifier ?? (
                originIsKnown && frontmost != origin && frontmost != "unknown" ? frontmost : nil
            )
            let snapshot = target.map {
                KeyboardInjector.applicationVisibilitySnapshot(bundleIdentifier: $0)
            }
            let probeResult: String
            if target == nil {
                probeResult = "awaiting_target"
            } else if frontmost != target {
                probeResult = "frontmost_mismatch"
            } else if snapshot?.isUserVisible == true {
                probeResult = "visible"
            } else if snapshot?.isUserVisible == false {
                probeResult = "no_visible_window"
            } else {
                probeResult = "diagnostic_unknown"
            }
            AppLogger.shared.write(
                "APPLE REMOTE APP SWITCHER operation_id=\(operationID) " +
                    "phase=visibility_probe result=\(probeResult) " +
                    "probe_delay_ms=\(delays[probeIndex]) origin=\(origin) " +
                    "target_bundle=\(target ?? "unknown") frontmost_bundle=\(frontmost) " +
                    "process_active=\(self.optionalDiagnosticBool(snapshot?.processActive)) " +
                    "process_hidden=\(self.optionalDiagnosticBool(snapshot?.processHidden)) " +
                    "process_terminated=\(self.optionalDiagnosticBool(snapshot?.processTerminated)) " +
                    "activation_policy=\(snapshot?.activationPolicy ?? "unknown") " +
                    "ordinary_window_count=\(self.optionalDiagnosticInt(snapshot?.ordinaryWindowCount)) " +
                    "onscreen_window_count=\(self.optionalDiagnosticInt(snapshot?.onscreenWindowCount)) " +
                    "visible_window_area_positive=\(self.optionalDiagnosticBool(snapshot?.hasVisibleWindow)) " +
                    "user_visible=\(self.optionalDiagnosticBool(snapshot?.isUserVisible)) " +
                    "diagnostic_boundary=window_content_unavailable"
            )

            if probeResult == "no_visible_window", probeIndex >= 2 {
                let restore = KeyboardInjector.restoreMinimizedWindowIfNeeded(
                    frontmostBundleIdentifier: frontmost,
                    originBundleIdentifier: origin
                )
                AppLogger.shared.write(
                    "APPLE REMOTE APP SWITCHER operation_id=\(operationID) " +
                        "phase=minimized_restore probe_delay_ms=\(delays[probeIndex]) " +
                        "target_bundle=\(target ?? "unknown") result=\(restore.rawValue)"
                )
            }

            if probeIndex + 1 < delays.count {
                self.scheduleAppleRemoteAppSwitcherVisibilityProbe(
                    operationID: operationID,
                    origin: origin,
                    summary: summary,
                    probeIndex: probeIndex + 1,
                    targetBundleIdentifier: target
                )
                return
            }

            let terminalResult: String
            if !originIsKnown {
                terminalResult = "diagnostic_unknown"
            } else if target == nil {
                terminalResult = "frontmost_unchanged"
            } else if frontmost != target {
                terminalResult = "diagnostic_unknown"
            } else if snapshot?.isUserVisible == true {
                terminalResult = "visible_target_confirmed"
            } else if snapshot?.isUserVisible == false {
                terminalResult = "frontmost_changed_no_visible_window"
            } else {
                terminalResult = "diagnostic_unknown"
            }
            AppLogger.shared.write(
                "APPLE REMOTE APP SWITCHER operation_id=\(operationID) " +
                    "phase=terminal terminal_result=\(terminalResult) " +
                    "target_bundle=\(target ?? "unknown") frontmost_bundle=\(frontmost) " +
                    summary
            )
        }
    }

    private func optionalDiagnosticBool(_ value: Bool?) -> String {
        value.map(String.init) ?? "unknown"
    }

    private func optionalDiagnosticInt(_ value: Int?) -> String {
        value.map(String.init) ?? "unknown"
    }

    private func elapsedMilliseconds(since uptime: TimeInterval) -> Int {
        max(0, Int((ProcessInfo.processInfo.systemUptime - uptime) * 1_000))
    }

    /// 苹果遥控器语音的会员门槛：引导过程中允许试用，引导完成后按会员权益判定。
    ///
    /// 只作用于语音；连接、按键映射与触摸不受影响。
    private var canStartAppleRemoteVoice: Bool {
        if settings.onboardingStep != .complete { return true }
        return membershipFeature.canUseSiriRemoteVoice
    }

    private func beginAppleRemoteVoice(for device: SiriRemoteDeviceIdentity) {
        guard !macMicrophoneState.isActive else {
            AppLogger.shared.write("APPLE REMOTE VOICE phase=rejected reason=mac_microphone_busy")
            return
        }
        if SiriRemoteActivationPolicy.shouldStartAudioForVoiceKey(
            enabled: settings.siriRemoteEnabled,
            onboardingComplete: settings.onboardingStep == .complete,
            activationNeeded: siriRemoteActivationNeeded
        ) {
            startSiriRemoteAudioFromUserAction(source: "voice_key")
        }
        if appleRemoteAppSwitcherSession.isActive {
            finishAppleRemoteAppSwitcher(reason: "voice_started", confirmed: false)
        }
        if pendingAppleRemoteVoiceStarts.contains(device) {
            pendingAppleRemoteVoiceStopRequested = false
            return
        }
        guard appleRemoteVoiceDevices.insert(device).inserted else { return }
        appleRemoteVoiceCaptureRetryWorkItem?.cancel()
        appleRemoteVoiceCaptureRetryWorkItem = nil
        appleRemoteVoiceCaptureRetryAttempt = 0
        siriRemoteCursorFeedback.cancelInteraction(reason: "voice_started")
        siriRemoteFeature.setVoiceTouchSuppressed(true)
        if appleRemoteVoiceStopping {
            appleRemoteVoiceCapturePending = false
            // A failed output configuration cannot be resumed as a healthy stream.
            guard appleVoiceStartAudioGate.gate.isWaiting || appleVoiceStartAudioGate.gate.isReleased else {
                return
            }
            if siriRemoteFeature.resumeCaptureIfStopping() {
                appleRemoteVoiceStopOperation &+= 1
                appleRemoteVoiceStopping = false
                audioOutput.cancelPendingDrain()
                AppLogger.shared.write(
                    "APPLE REMOTE VOICE phase=resumed result=continued_session " +
                        "reason=rapid_repress stage=capture_closing"
                )
                return
            }
            if siriRemoteFeature.beginCapture() {
                appleRemoteVoiceStopOperation &+= 1
                appleRemoteVoiceStopping = false
                audioOutput.cancelPendingDrain()
                AppLogger.shared.write(
                    "APPLE REMOTE VOICE phase=resumed result=continued_session " +
                        "reason=rapid_repress stage=playback_draining"
                )
                return
            }
            AppLogger.shared.write(
                "APPLE REMOTE VOICE phase=deferred reason=previous_session_draining"
            )
            return
        }
        guard appleRemoteVoiceDevices.count == 1 else {
            AppLogger.shared.write(
                "APPLE REMOTE VOICE phase=completed result=joined_active_session"
            )
            return
        }
        appleRemoteVoiceCapturePending = false
        appleRemoteVoiceOperationCounter &+= 1
        let operationID = "apple_remote_voice_\(appleRemoteVoiceOperationCounter)"
        appleRemoteAudioBatchCount = 0
        appleRemoteAudioSampleCount = 0
        appleRemoteAudioEnqueueFailureCount = 0
        appleRemoteAudioStopPendingBuffers = 0
        appleRemoteAudioStopPendingSamples = 0
        appleRemoteAudioStopInterruptedBuffers = 0
        appleRemoteAudioStopInterruptedSamples = 0
        loggedAppleRemoteAudioDevice = false
        let outputReadyAtStart = audioOutput.isReadyForTestTone
        // A release can re-enter through the input-source run loop even on a warm route.
        pendingAppleRemoteVoiceStarts.insert(device)
        beginVoiceStartAudioGate(source: .appleRemote, operationID: operationID)
        let captureStarted = siriRemoteFeature.beginCapture()
        if outputReadyAtStart {
            guard ensureVirtualAudioOutputReady(reason: "apple_remote_voice_start") else {
                if captureStarted { siriRemoteFeature.stopCapture(completion: {}) }
                pendingAppleRemoteVoiceStarts.remove(device)
                pendingAppleRemoteVoiceStopRequested = false
                cancelVoiceStartAudioGate(source: .appleRemote, reason: "audio_output_unavailable")
                appleRemoteVoiceDevices.remove(device)
                siriRemoteFeature.setVoiceTouchSuppressed(false)
                AppLogger.shared.write(
                    "APPLE REMOTE VOICE phase=failed result=audio_output_unavailable route=MiRemoteV_2ch"
                )
                recordPublicDiagnosticEvent(
                    operationID: operationID,
                    component: "voice",
                    action: "session",
                    phase: "failed",
                    result: "failed",
                    reason: "audio_output_unavailable",
                    source: "bluetooth",
                    remoteModelFamily: "apple_remote"
                )
                return
            }
            audioOutput.logRouteIODiagnostic(context: "reason=apple_remote_voice_start")
        }
        guard updateVoiceKeyState(
            streaming: true,
            forceSoftware: true,
            owner: .appleRemote
        ) else {
            if captureStarted { siriRemoteFeature.stopCapture(completion: {}) }
            cancelVoiceStartAudioGate(source: .appleRemote, reason: "voice_key_press_failed")
            appleRemoteVoiceDevices.remove(device)
            pendingAppleRemoteVoiceStarts.remove(device)
            pendingAppleRemoteVoiceStopRequested = false
            siriRemoteFeature.setVoiceTouchSuppressed(false)
            AppLogger.shared.write(
                "APPLE REMOTE VOICE phase=failed result=voice_key_press_failed"
            )
            recordPublicDiagnosticEvent(
                operationID: operationID,
                component: "voice",
                action: "session",
                phase: "failed",
                result: "failed",
                reason: "voice_key_press_failed",
                source: "bluetooth",
                remoteModelFamily: "apple_remote"
            )
            return
        }
        appleRemoteVoiceFnTapActive = settings.voiceFnTapModeEnabled
        if appleRemoteVoiceFnTapActive {
            // 点按式工具（如 Typeless）只认一次短按：按下时立即发一次 Fn 点按，
            // 120 ms 后松开，而不是把 Fn 一直按到遥控器松键。
            AppLogger.shared.write(
                "APPLE REMOTE VOICE fn_drive=taps phase=start_tap release_after_ms=" +
                    "\(Int(Self.appleRemoteVoiceFnTapDuration * 1_000))"
            )
            scheduleAppleRemoteVoiceFnTapRelease()
        }
        guard pendingAppleRemoteVoiceStarts.contains(device),
              appleVoiceStartAudioGate.operationID == operationID else { return }
        beginVoiceSessionIfNeeded()
        activeAppleRemoteVoiceOperationID = operationID
        activeAppleRemoteVoiceStartedAt = Date()
        let prefix = appleVoiceStartAudioGate.gate.startRecording()
        if !prefix.isEmpty {
            recordAppleRemoteVoiceSamples(prefix, batchCount: appleVoiceStartAudioGate.gate.bufferedBatchCount)
        }
        if !captureStarted {
            appleRemoteVoiceCapturePending = true
            AppLogger.shared.write(
                "APPLE REMOTE VOICE phase=pending result=audio_capture_not_ready " +
                    "retry_attempt=\(appleRemoteVoiceCaptureRetryAttempt)"
            )
            scheduleAppleRemoteVoiceCaptureRetry(for: device)
            AppLogger.shared.write(
                "APPLE REMOTE VOICE phase=held result=input_method_wake_preserved"
            )
        } else {
            AppLogger.shared.write(
                "APPLE REMOTE VOICE phase=started result=triggered audio_capture=requested " +
                    "audio_source=apple_remote_microphone route=MiRemoteV_2ch"
            )
            recordPublicDiagnosticEvent(
                operationID: operationID,
                component: "voice",
                action: "session",
                phase: "started",
                result: "accepted",
                reason: "voice_start",
                source: "bluetooth",
                remoteModelFamily: "apple_remote"
            )
        }
        if outputReadyAtStart {
            completeAppleRemoteVoiceStart(for: device, operationID: operationID, ready: true)
        } else {
            AppLogger.shared.write(
                "SYSTEM AUDIO voice_start_recovery configured=pending " +
                    "suspended=\(systemAudioSuspensionState.isSuspended) " +
                    "reasons=\(systemAudioSuspensionState.diagnostic)"
            )
            ensureVirtualAudioOutputReady(reason: "apple_remote_voice_start") { [weak self] ready in
                self?.completeAppleRemoteVoiceStart(for: device, operationID: operationID, ready: ready)
            }
        }
    }

    private func completeAppleRemoteVoiceStart(
        for device: SiriRemoteDeviceIdentity, operationID: String, ready: Bool
    ) {
        guard activeAppleRemoteVoiceOperationID == operationID,
              pendingAppleRemoteVoiceStarts.remove(device) != nil else { return }
        let stopRequested = pendingAppleRemoteVoiceStopRequested
        pendingAppleRemoteVoiceStopRequested = false
        if !ready {
            cancelVoiceStartAudioGate(source: .appleRemote, reason: "audio_output_unavailable")
            endAppleRemoteVoice(for: device, reason: "audio_output_unavailable")
            return
        }
        startVoiceStartAudioGatePolling(source: .appleRemote)
        if stopRequested {
            endAppleRemoteVoice(for: device, reason: "released_before_audio_ready")
        }
    }

    private func endAppleRemoteVoice(
        for device: SiriRemoteDeviceIdentity,
        reason: String
    ) {
        if pendingAppleRemoteVoiceStarts.contains(device) {
            if appleRemoteVoiceDevices.contains(device) {
                pendingAppleRemoteVoiceStopRequested = true
                AppLogger.shared.write(
                    "APPLE REMOTE VOICE phase=deferred result=pending_tail " +
                        "reason=\(reason)"
                )
            } else {
                pendingAppleRemoteVoiceStarts.remove(device)
                if appleRemoteVoiceDevices.isEmpty, !appleRemoteVoiceStopping {
                    cancelVoiceStartAudioGate(source: .appleRemote, reason: reason)
                }
                AppLogger.shared.write(
                    "APPLE REMOTE VOICE phase=completed result=cancelled_before_audio_ready " +
                        "reason=\(reason)"
                )
            }
            return
        }
        guard appleRemoteVoiceDevices.remove(device) != nil else { return }
        appleRemoteVoiceCaptureRetryWorkItem?.cancel()
        appleRemoteVoiceCaptureRetryWorkItem = nil
        if appleRemoteVoiceDevices.isEmpty {
            appleRemoteVoiceCapturePending = false
        }
        if appleRemoteVoiceStopping {
            AppLogger.shared.write(
                "APPLE REMOTE VOICE phase=completed result=deferred_session_cancelled " +
                    "reason=\(reason)"
            )
            return
        }
        guard appleRemoteVoiceDevices.isEmpty else { return }
        appleRemoteVoiceStopping = true
        appleRemoteVoiceStopOperation &+= 1
        let stopOperation = appleRemoteVoiceStopOperation
        let deliveryGeneration = voiceAudioDeliveryDiagnostic.generation
        let outputBeforeStop = audioOutput.diagnosticSnapshot(
            deliveryGeneration: deliveryGeneration
        )
        appleRemoteAudioStopPendingBuffers = outputBeforeStop.pendingBuffers
        appleRemoteAudioStopPendingSamples = outputBeforeStop.pendingSamples
        AppLogger.shared.write(
            "APPLE REMOTE AUDIO playback_stop phase=waiting_for_capture_tail " +
                "reason=\(reason) generation=\(deliveryGeneration) " +
                "pending_buffers=\(outputBeforeStop.pendingBuffers) " +
                "pending_samples=\(outputBeforeStop.pendingSamples)"
        )
        siriRemoteFeature.stopCapture { [weak self] in
            guard let self,
                  self.appleRemoteVoiceStopping,
                  self.appleRemoteVoiceStopOperation == stopOperation
            else { return }
            self.flushVoiceStartAudioGateForStop(source: .appleRemote, reason: "apple_remote_voice_stop")
            self.audioOutput.endSessionAfterDraining(
                source: "apple_remote",
                operationID: stopOperation,
                maximumDelay: nil
            ) { [weak self] outcome in
                self?.completeAppleRemoteVoiceStop(
                    operation: stopOperation,
                    deliveryGeneration: deliveryGeneration,
                    reason: reason,
                    drainOutcome: outcome
                )
            }
        }
    }

    private func scheduleAppleRemoteVoiceCaptureRetry(
        for device: SiriRemoteDeviceIdentity
    ) {
        guard appleRemoteVoiceCaptureRetryWorkItem == nil else { return }
        let delays: [TimeInterval] = [0.1, 0.25, 0.5, 1.0, 2.0]
        guard appleRemoteVoiceCaptureRetryAttempt < delays.count else {
            AppLogger.shared.write(
                "APPLE REMOTE VOICE phase=failed result=audio_capture_retry_exhausted " +
                    "attempts=\(appleRemoteVoiceCaptureRetryAttempt)"
            )
            if let operationID = activeAppleRemoteVoiceOperationID {
                recordPublicDiagnosticEvent(
                    operationID: operationID,
                    component: "voice",
                    action: "session",
                    phase: "failed",
                    result: "failed",
                    reason: "audio_capture_retry_exhausted",
                    source: "bluetooth",
                    remoteModelFamily: "apple_remote"
                )
            }
            return
        }
        let attempt = appleRemoteVoiceCaptureRetryAttempt
        appleRemoteVoiceCaptureRetryAttempt += 1
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.appleRemoteVoiceCaptureRetryWorkItem = nil
            guard self.appleRemoteVoiceDevices.contains(device),
                  !self.appleRemoteVoiceStopping,
                  !self.pendingAppleRemoteVoiceStopRequested
            else { return }
            if self.siriRemoteFeature.beginCapture() {
                self.completeAppleRemoteVoiceCaptureRetry(attempt: attempt + 1)
                return
            }
            AppLogger.shared.write(
                "APPLE REMOTE VOICE phase=pending result=retry_not_ready " +
                    "retry_attempt=\(attempt + 1)"
            )
            self.scheduleAppleRemoteVoiceCaptureRetry(for: device)
        }
        appleRemoteVoiceCaptureRetryWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delays[attempt], execute: workItem)
    }

    private func retryPendingAppleRemoteVoiceCaptureIfNeeded() {
        guard appleRemoteVoiceCapturePending,
              !appleRemoteVoiceDevices.isEmpty,
              !appleRemoteVoiceStopping,
              !pendingAppleRemoteVoiceStopRequested
        else { return }
        guard siriRemoteFeature.beginCapture() else { return }
        completeAppleRemoteVoiceCaptureRetry(
            attempt: max(1, appleRemoteVoiceCaptureRetryAttempt),
            reason: "audio_status_ready"
        )
    }

    private func completeAppleRemoteVoiceCaptureRetry(attempt: Int, reason: String? = nil) {
        appleRemoteVoiceCapturePending = false
        appleRemoteVoiceCaptureRetryWorkItem?.cancel()
        appleRemoteVoiceCaptureRetryWorkItem = nil
        appleRemoteVoiceCaptureRetryAttempt = 0
        let reasonField = reason.map { " reason=\($0)" } ?? ""
        AppLogger.shared.write(
            "APPLE REMOTE VOICE phase=started result=retry_succeeded " +
                "retry_attempt=\(attempt) audio_source=apple_remote_microphone " +
                "route=MiRemoteV_2ch\(reasonField)"
        )
        if let operationID = activeAppleRemoteVoiceOperationID {
            recordPublicDiagnosticEvent(
                operationID: operationID,
                component: "voice",
                action: "session",
                phase: "started",
                result: "accepted",
                reason: "voice_start_retry",
                source: "bluetooth",
                remoteModelFamily: "apple_remote"
            )
        }
    }

    private func completeAppleRemoteVoiceStop(
        operation: UInt64,
        deliveryGeneration: Int,
        reason: String,
        drainOutcome: VirtualAudioDrainOutcome
    ) {
        guard appleRemoteVoiceStopping,
              appleRemoteVoiceStopOperation == operation
        else { return }
        let deferredDevices = appleRemoteVoiceDevices
        appleRemoteVoiceDevices.removeAll()
        appleRemoteVoiceCapturePending = false
        let released: Bool
        if appleRemoteVoiceFnTapActive {
            released = completeAppleRemoteVoiceFnTap()
        } else {
            released = releaseVoiceKeyIfNeeded(owner: .appleRemote, forceSoftware: true)
        }
        appleRemoteVoiceFnTapActive = false
        appleRemoteVoiceStopping = false
        siriRemoteFeature.setVoiceTouchSuppressed(false)
        _ = scheduleInputSourceRestoreAfterSoftwareVoiceKeyReleaseIfNeeded(
            generation: voiceInputSessionGeneration,
            reason: "apple_remote_voice_stop"
        )
        endVoiceSessionIfNeeded(flushAudio: false)
        let outputAfterStop = audioOutput.diagnosticSnapshot(
            deliveryGeneration: deliveryGeneration
        )
        appleRemoteAudioStopInterruptedBuffers = outputAfterStop.counters.interruptedBuffers
        appleRemoteAudioStopInterruptedSamples = outputAfterStop.counters.interruptedSamples
        voiceAudioDeliveryDiagnostic.outputAtObservation = outputAfterStop
        AppLogger.shared.write(
            "APPLE REMOTE AUDIO playback_stop phase=completed " +
                "result=completed completion=\(drainOutcome.rawValue) reason=\(reason) " +
                "generation=\(deliveryGeneration) " +
                "pending_before_buffers=\(appleRemoteAudioStopPendingBuffers) " +
                "pending_before_samples=\(appleRemoteAudioStopPendingSamples) " +
                "pending_after_buffers=\(outputAfterStop.pendingBuffers) " +
                "pending_after_samples=\(outputAfterStop.pendingSamples) " +
                "played_buffers=\(outputAfterStop.counters.playedBuffers) " +
                "played_samples=\(outputAfterStop.counters.playedSamples) " +
                "interrupted_buffers=\(appleRemoteAudioStopInterruptedBuffers) " +
                "interrupted_samples=\(appleRemoteAudioStopInterruptedSamples)"
        )
        AppLogger.shared.write(
            "APPLE REMOTE VOICE phase=completed result=\(released ? "stopped" : "release_failed") " +
                "reason=\(reason) audio_batches=\(appleRemoteAudioBatchCount) " +
                "audio_samples=\(appleRemoteAudioSampleCount) " +
                "enqueue_failures=\(appleRemoteAudioEnqueueFailureCount) route=MiRemoteV_2ch"
        )
        audioOutput.logRouteIODiagnostic(context: "reason=apple_remote_voice_stopped")
        if let operationID = activeAppleRemoteVoiceOperationID {
            recordVoiceSessionCompletion(
                operationID: operationID,
                source: "bluetooth",
                remoteModelFamily: "apple_remote",
                startedAt: activeAppleRemoteVoiceStartedAt,
                receivedSamples: appleRemoteAudioSampleCount,
                failureCount: appleRemoteAudioEnqueueFailureCount + (released ? 0 : 1),
                stopReason: reason
            )
        }
        activeAppleRemoteVoiceOperationID = nil
        activeAppleRemoteVoiceStartedAt = nil
        if !deferredDevices.isEmpty {
            deferredDevices.forEach { beginAppleRemoteVoice(for: $0) }
        }
    }

    private func scheduleAppleRemoteVoiceFnTapRelease() {
        appleRemoteVoiceFnTapReleaseWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.appleRemoteVoiceFnTapActive else { return }
            self.appleRemoteVoiceFnTapReleaseWorkItem = nil
            _ = self.releaseVoiceKeyIfNeeded(owner: .appleRemote, forceSoftware: true)
            AppLogger.shared.write("APPLE REMOTE VOICE fn_drive=taps phase=start_released")
        }
        appleRemoteVoiceFnTapReleaseWorkItem = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.appleRemoteVoiceFnTapDuration,
            execute: work
        )
    }

    /// 结束点按：在音频自然排空后补一次完整的 Fn 按下 / 松开，让点按式工具停止收音。
    private func completeAppleRemoteVoiceFnTap() -> Bool {
        appleRemoteVoiceFnTapReleaseWorkItem?.cancel()
        appleRemoteVoiceFnTapReleaseWorkItem = nil
        // 极短按下可能在开始点按的延迟松开前就已结束：先补完这次松开，再发结束点按。
        _ = releaseVoiceKeyIfNeeded(owner: .appleRemote, forceSoftware: true)
        let pressed = updateVoiceKeyState(
            streaming: true,
            forceSoftware: true,
            owner: .appleRemote
        )
        let released = pressed
            ? releaseVoiceKeyIfNeeded(owner: .appleRemote, forceSoftware: true)
            : false
        AppLogger.shared.write(
            "APPLE REMOTE VOICE fn_drive=taps phase=stop_tap pressed=\(pressed)"
        )
        return released
    }

    private func receiveAppleRemoteAudio(_ samples: [Int16]) {
        guard (!appleRemoteVoiceDevices.isEmpty || appleRemoteVoiceStopping),
              !samples.isEmpty
        else { return }
        let gateRuntime = appleVoiceStartAudioGate
        if activeAppleRemoteVoiceOperationID == gateRuntime.operationID {
            recordAppleRemoteVoiceSamples(samples, batchCount: 1)
        }
        if gateRuntime.gate.isWaiting {
            switch gateRuntime.gate.append(
                samples,
                now: ProcessInfo.processInfo.systemUptime
            ) {
            case .buffered:
                logVoiceStartAudioGateBufferingIfNeeded(source: .appleRemote, samples: samples.count)
                if gateRuntime.gate.configurationOverflow,
                   activeAppleRemoteVoiceOperationID == gateRuntime.operationID,
                   let device = pendingAppleRemoteVoiceStarts.first {
                    // Bound a stalled output configuration without trimming the recording prefix.
                    cancelVoiceStartAudioGate(source: .appleRemote, reason: "configuration_buffer_overflow")
                    pendingAppleRemoteVoiceStarts.remove(device)
                    pendingAppleRemoteVoiceStopRequested = false
                    endAppleRemoteVoice(for: device, reason: "configuration_buffer_overflow")
                }
                return
            case .release(let release):
                stopVoiceStartAudioGatePolling(gateRuntime)
                deliverVoiceStartAudioGateRelease(release)
                return
            case .passThrough:
                break
            }
        }
        guard gateRuntime.gate.isReleased else { return }
        deliverAppleRemoteVoiceSamples(samples, gateRelease: nil)
    }

    private func recordAppleRemoteVoiceSamples(_ samples: [Int16], batchCount: Int) {
        recordingAssetCoordinator.append(samples: samples)
        publishCurrentVoiceSampleReceiptIfNeeded(sampleCount: samples.count)
        recordVoiceAudioReceipt(samples: samples, route: .virtualAudioDirect)
        appleRemoteAudioBatchCount += batchCount
        appleRemoteAudioSampleCount += samples.count
    }

    @discardableResult
    private func deliverAppleRemoteVoiceSamples(
        _ samples: [Int16],
        gateRelease: VoiceStartAudioGateRelease?
    ) -> Bool {
        guard !samples.isEmpty else { return false }
        let deliveryGeneration = voiceAudioDeliveryDiagnostic.generation
        let accepted = audioOutput.enqueue(
            samples: samples,
            deliveryGeneration: deliveryGeneration
        )
        recordVoiceAudioEnqueueOutcome(
            accepted: accepted,
            deliveryGeneration: deliveryGeneration
        )
        if !accepted { appleRemoteAudioEnqueueFailureCount += 1 }
        if let gateRelease {
            AppLogger.shared.write(
                "APPLE REMOTE AUDIO voice_start_gate phase=flushed " +
                    "operation_id=\(activeAppleRemoteVoiceOperationID ?? "none") " +
                    "reason=\(gateRelease.reason.rawValue) " +
                    "batches=\(gateRelease.bufferedBatchCount) samples=\(samples.count) " +
                    "waited_ms=\(gateRelease.waitedMilliseconds) accepted=\(accepted)"
            )
        }
        if !loggedAppleRemoteAudioDevice {
            loggedAppleRemoteAudioDevice = true
            AppLogger.shared.write(
                "APPLE REMOTE AUDIO routed source=apple_remote_microphone " +
                    "route=virtual_audio device=MiRemoteV_2ch accepted=\(accepted) " +
                    "first_batch_samples=\(samples.count) " +
                    "pending_buffers=\(audioOutput.pendingVoiceBufferCountForDiagnostics)"
            )
            audioOutput.logRouteIODiagnostic(context: "reason=apple_remote_audio_first_batch")
        }
        return accepted
    }

    private func resetAppleRemoteState(
        for device: SiriRemoteDeviceIdentity,
        reason: String
    ) {
        if appleRemoteProfileIDs[device] == buttonGestureLearningProfileID {
            cancelButtonGestureLearning(reason: "apple_input_reset")
        }
        if appleRemoteAppSwitcherSession.isActive {
            finishAppleRemoteAppSwitcher(reason: "input_reset_\(reason)", confirmed: false)
        }
        cancelConfiguredButtonInteractions(source: "apple:\(device)", reason: reason)
        let doubleClickKeys = appleRemoteDoubleClickTimers.keys.filter { $0.device == device }
        doubleClickKeys.forEach {
            appleRemoteDoubleClickTimers.removeValue(forKey: $0)?.cancel()
        }
        let longPressKeys = appleRemoteLongPressTimers.keys.filter { $0.device == device }
        longPressKeys.forEach {
            appleRemoteLongPressTimers.removeValue(forKey: $0)?.cancel()
        }
        let repeatKeys = appleRemoteRepeatTimers.keys.filter { $0.device == device }
        repeatKeys.forEach {
            cancelAppleRemoteRepeat(
                for: $0.button,
                device: $0.device,
                reason: reason
            )
        }
        appleRemoteGestureRecognizers.removeValue(forKey: device)
        appleRemoteActiveButtons.removeValue(forKey: device)
        appleRemoteActiveControlIDs.removeValue(forKey: device)
        appleRemoteHoverClickDevices.remove(device)
        siriRemoteCursorFeedback.cancelInteraction(reason: "device_reset")
        endAppleRemoteVoice(for: device, reason: reason)
        refreshAppleRemoteActiveButtons()
        refreshAppleRemoteActiveControlIDs()
    }

    private func resetAllAppleRemoteState(reason: String) {
        if appleRemoteVoiceFnTapActive {
            AppLogger.shared.write(
                "APPLE REMOTE VOICE fn_drive=taps phase=reset_stop reason=\(reason)"
            )
            _ = completeAppleRemoteVoiceFnTap()
            appleRemoteVoiceFnTapActive = false
        } else {
            appleRemoteVoiceFnTapReleaseWorkItem?.cancel()
            appleRemoteVoiceFnTapReleaseWorkItem = nil
        }
        let devices = Set(appleRemoteProfileIDs.keys)
            .union(appleRemoteGestureRecognizers.keys)
            .union(appleRemoteVoiceDevices)
        devices.forEach { resetAppleRemoteState(for: $0, reason: reason) }
        appleRemoteProfileIDs.removeAll()
        connectedAppleRemoteProfileIDs.removeAll()
        appleRemoteActiveButtons.removeAll()
        appleRemoteActiveControlIDs.removeAll()
        appleRemoteHoverClickDevices.removeAll()
        activeAppleRemoteControlIDs = []
        appleRemoteVoiceCaptureRetryWorkItem?.cancel()
        appleRemoteVoiceCaptureRetryWorkItem = nil
        appleRemoteVoiceCaptureRetryAttempt = 0
        appleRemoteVoiceCapturePending = false
        siriRemoteSilentStartInFlight = false
        siriRemoteAudioStartRequested = false
        pendingSiriRemoteUserActionSource = nil
        pendingSiriRemoteCompletedUpdateRecovery = false
        refreshBluetoothPresentation()
    }

    private func refreshAppleRemoteActiveButtons() {
        guard let selectedProfileID = settings.selectedRemoteProfileID,
              settings.selectedRemoteProfile?.model.isAppleSiriRemote == true
        else { return }
        activeRemoteButtons = appleRemoteProfileIDs.reduce(into: Set<RemoteButton>()) {
            result, entry in
            guard entry.value == selectedProfileID else { return }
            result.formUnion(appleRemoteActiveButtons[entry.key] ?? [])
        }
    }

    private func refreshAppleRemoteActiveControlIDs() {
        guard let selectedProfileID = settings.selectedRemoteProfileID,
              settings.selectedRemoteProfile?.model.isAppleSiriRemote == true
        else { return }
        activeAppleRemoteControlIDs = appleRemoteProfileIDs.reduce(into: Set<String>()) {
            result, entry in
            guard entry.value == selectedProfileID else { return }
            result.formUnion(appleRemoteActiveControlIDs[entry.key] ?? [])
        }
    }

    private func refreshAppleRemoteHIDStatus() {
        guard settings.selectedRemoteProfile?.model.isAppleSiriRemote == true else { return }
        let nextStatus: LocalizedMessage
        if !settings.customMappingEnabled {
            nextStatus = LocalizedMessage("button_mapping.status.system_managed")
        } else if !HIDRemoteMonitor.isInputMonitoringGranted {
            nextStatus = LocalizedMessage("button_mapping.permission.input_monitoring_required")
        } else if !KeyboardInjector.isAccessibilityTrusted {
            nextStatus = LocalizedMessage("button_mapping.permission.accessibility_required")
        } else if let profileID = settings.selectedRemoteProfileID,
                  connectedAppleRemoteProfileIDs.contains(profileID) {
            nextStatus = LocalizedMessage("button_mapping.status.connected")
        } else {
            nextStatus = LocalizedMessage("button_mapping.status.waiting_for_device")
        }
        // 按键路径也会调用本方法；值没变时重新赋值 `@Published` 会空发 `objectWillChange`。
        guard hidStatus != nextStatus else { return }
        hidStatus = nextStatus
    }

    private static func publicBluetoothConnectionState(
        _ state: BluetoothBridgeState
    ) -> (phase: String, result: String, reason: String) {
        switch state {
        case .stopped:
            return ("stopped", "stopped", "bridge_stopped")
        case .bluetoothUnavailable(let message):
            return (
                "failed",
                "unavailable",
                BluetoothUnavailablePublicReason.reason(forStatusKey: message.key)
            )
        case .scanning:
            return ("started", "pending", "scanning")
        case .connecting:
            return ("started", "pending", "connecting")
        case .discovering:
            return ("started", "pending", "discovering")
        case .ready:
            return ("completed", "connected", "ready")
        case .reconnecting:
            return ("started", "pending", "reconnecting")
        case .failed:
            return ("failed", "failed", "bridge_failed")
        }
    }

    func bluetoothBridge(
        _ bridge: XiaomiBluetoothBridge,
        didChange state: BluetoothBridgeState
    ) {
        let publicState = Self.publicBluetoothConnectionState(state)
        recordPublicDiagnosticEvent(
            component: "remote",
            action: "connection",
            phase: publicState.phase,
            result: publicState.result,
            reason: publicState.reason,
            source: "bluetooth",
            remoteModelFamily: "xiaomi"
        )
        let bridgeObjectID = ObjectIdentifier(bridge)
        let previousState = bluetoothBridgeStates[bridgeObjectID]
        let shouldReapplyHIDSettings = Self.shouldReapplyHIDSettings(
            previousState: previousState,
            currentState: state
        )
        bluetoothBridgeStates[bridgeObjectID] = state
        // 目标桥一旦进入连接/重连/ready，自动发现桥就不再需要继续扫描；手动查找窗口保留。
        if bridge !== discoveryBluetoothBridge, bridge.isConnectionBusy {
            discoveryBluetoothBridge?.cancelAutomaticDiscovery()
        }
        if case .ready = state {
            if registerBluetoothBridgeIfNeeded(bridge) == nil {
                AppLogger.shared.write(
                    "REMOTE PROFILE phase=failed result=missing reason=ready_bridge_without_identifier"
                )
            }
            voiceFnTapSession.resume()
            if shouldReapplyHIDSettings {
                applyHIDSettings()
                scheduleHIDMappingRecoveryIfNeeded()
            }
        } else {
            if readyBluetoothBridgeCount == 0 {
                cancelHIDMappingRecovery(reason: "bluetooth_not_ready")
            }
            let identifier = bluetoothIdentifier(for: bridge)
            if let identifier {
                let hadBattery = pendingRemoteBatteryLevels.removeValue(forKey: identifier) != nil
                let hadPower = pendingRemotePowerStates.removeValue(forKey: identifier) != nil
                let hadModel = pendingRemoteModels.removeValue(forKey: identifier) != nil
                if hadBattery || hadPower || hadModel {
                    AppLogger.shared.write(
                        "REMOTE PROFILE_TELEMETRY phase=cancelled result=discarded " +
                            "reason=bridge_not_ready battery=\(hadBattery) " +
                            "power=\(hadPower) model=\(hadModel)"
                    )
                }
                if let profileID = settings.profileID(forBluetoothIdentifier: identifier) {
                    remoteBatteryLevels.removeValue(forKey: profileID)
                    remotePowerStates.removeValue(forKey: profileID)
                }
            }
            if let identifier, identifier == bluetoothVoiceStartupQueueOwner {
                cancelQueuedBluetoothVoice(reason: "device_disconnected")
            }
            let voiceWasActive = identifier.map { $0 == activeBluetoothVoiceDeviceIdentifier } ?? false
            if voiceWasActive {
                pendingBluetoothVoiceStartIdentifier = nil
                pendingBluetoothVoiceStopReason = nil
                cancelVoiceStartAudioGate(source: .xiaomiBluetooth, reason: "device_disconnected")
                cancelPendingBluetoothVoiceAudio(reason: "device_disconnected")
                cancelVoiceSessionWarningTracking()
                bluetoothVoiceActive = false
                activeBluetoothVoiceDeviceIdentifier = nil
                activeBluetoothVoiceDiagnostic = nil
                activeBluetoothVoiceTraceID = nil
                releaseVoiceKeyIfNeeded(owner: .bluetooth, forceSoftware: heldVoiceKeyMode == .function)
                endVoiceSessionIfNeeded(flushAudio: false)
            }
            if longRecordingRequested, voiceWasActive {
                finishLongRecording(reason: "bluetooth_not_ready")
            }
        }
        if let profileID = remoteProfileID(for: bridge) {
            remoteRecoveryStates[profileID] = bridge.recoveryStatus
            if !bridge.isConnectionBusy, let availableAt = bridge.manualRecoveryAvailableAt {
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, availableAt - ProcessInfo.processInfo.systemUptime)) { [weak self] in
                    self?.objectWillChange.send()
                }
            }
        }
        refreshBluetoothPresentation()
        if case .ready = state {
            refreshRemoteDeviceNames(reason: .connection)
            // 小米就绪往往晚于设置窗口打开：此时按键页还停在启动那一刻的选择
            // （Chromecast 或上一次的档案），必须在这里再判一次优选。
            applyDefaultMappingRemoteAfterConnectionChange()
        }
        if isConnected {
            voiceFnTapSession.resume()
            if shouldKeepVirtualAudioActive {
                cancelVirtualAudioReleaseIfPending(trigger: "bluetooth_ready")
                _ = ensureVirtualAudioOutputReady(reason: "bluetooth_ready")
            } else if !isAudioOutputReady {
                AppLogger.shared.write(
                    "AUDIO REBIND deferred reason=bluetooth_ready " +
                        "system_suspended=\(systemAudioSuspensionState.isSuspended) " +
                        "reasons=\(systemAudioSuspensionState.diagnostic)"
                )
            }
        } else {
            voiceFnTapSession.suspend { [weak self] in
                self?.releaseVirtualAudioOutputIfUnused(reason: "bluetooth_not_ready")
            }
        }
    }

    func bluetoothBridgeDeviceNameDidChange(_ bridge: XiaomiBluetoothBridge) {
        guard bluetoothBridges.values.contains(where: { $0 === bridge }) else { return }
        refreshRemoteDeviceNames(reason: .peripheralEvent)
    }

    func bluetoothBridgeDidStartVoice(_ bridge: XiaomiBluetoothBridge) {
        guard let identifier = bridge.deviceIdentifier, let diagnostic = bridge.audioDiagnostics else { return }
        if macMicrophoneState.isActive {
            rejectBluetoothVoice(bridge, diagnostic: diagnostic, reason: "mac_microphone_busy")
            return
        }
        if mobileVoiceInputSession.usesFnTapForActiveSession {
            rejectBluetoothVoice(bridge, diagnostic: diagnostic, reason: "another_session_active")
            return
        }
        if let owner = activeBluetoothVoiceDeviceIdentifier ?? bluetoothVoiceStartupQueueOwner,
           owner != identifier {
            rejectBluetoothVoice(bridge, diagnostic: diagnostic, reason: "another_session_active")
            return
        }
        let fnRoute: XiaomiFnRoute?
        var routeTargetMatch = false
        var routePendingTarget = false
        var routeNeutralized = false
        var routeNativeReadback = "not_observed"
        var routeServicesVerified = "unknown"
        var routeVerifyMilliseconds = 0
        var routeCause = "none"
        if automaticFnHoldEnabled {
            let current = OnboardingInputSourceSwitcher.currentInputSourceID()
            let target = xiaomiFnTarget
            let targetAvailable = !(target ?? "").isEmpty
            let neutralized = voiceFunctionMapper.isVoiceKeyNeutralized
            let pendingTarget = settings.hasPendingUpgradeInputSource
            let targetMatch = XiaomiFnRoute.preferred(current: current, target: target) == .native
            // A non-neutralized flag alone does not prove F5 -> Fn survived an
            // external writer or a failed apply; verify read-only before locking native.
            var nativeVerified = false
            var nativeReadback = "skipped"
            var servicesVerified = "unknown"
            if !neutralized, targetMatch {
                let verifyStartedAt = ProcessInfo.processInfo.systemUptime
                let verification = voiceFunctionMapper.verify(expectedNeutralized: false)
                routeVerifyMilliseconds = max(
                    0,
                    Int((ProcessInfo.processInfo.systemUptime - verifyStartedAt) * 1_000)
                )
                servicesVerified = "\(verification.verifiedCount)/\(verification.serviceCount)"
                if verification.serviceCount == 0 {
                    nativeReadback = "no_service"
                } else if verification.isHealthy {
                    nativeReadback = "matched"
                    nativeVerified = true
                } else {
                    nativeReadback = "mismatched"
                }
            }
            routeTargetMatch = targetMatch
            routePendingTarget = pendingTarget
            routeNeutralized = neutralized
            routeNativeReadback = nativeReadback
            routeServicesVerified = servicesVerified
            if pendingTarget {
                routeCause = "pending_target"
            } else if !targetAvailable {
                routeCause = "target_unavailable"
            } else if !targetMatch {
                routeCause = "target_mismatch"
            } else if neutralized {
                routeCause = "neutralized"
            } else if nativeReadback == "no_service" {
                routeCause = "no_service"
            } else if nativeReadback == "mismatched" {
                routeCause = "readback_mismatch"
            }
            fnRoute = XiaomiFnRoute.atPress(
                automatic: true,
                current: current,
                target: target,
                neutralized: neutralized,
                nativeVerified: nativeVerified
            )
        } else {
            fnRoute = nil
        }
        if let fnRoute {
            AppLogger.shared.write(
                "VOICE INPUT fn_route operation_id=\(diagnostic.operationID) phase=locked " +
                    "route=\(fnRoute.rawValue) cause=\(routeCause) " +
                    "target_match=\(routeTargetMatch) pending_target=\(routePendingTarget) " +
                    "neutralized=\(routeNeutralized) native_readback=\(routeNativeReadback) " +
                    "services_verified=\(routeServicesVerified) verify_ms=\(routeVerifyMilliseconds) " +
                    "mapping_applied=\(voiceFunctionMapper.isApplied) " +
                    "mapping_operation_id=\(voiceFunctionMapper.mappingOperationID) target_response=unknown"
            )
            // Recheck after drain even if the input-source notification was
            // coalesced, or upgrade preparation resolved a pending target.
            xiaomiRouteRefreshPending = true
        }
        if fnRoute == .unconfirmed {
            rejectUnconfirmedXiaomiVoice(
                bridge, diagnostic: diagnostic, route: .unconfirmed, cause: routeCause
            )
            return
        }
        if pendingBluetoothVoiceStopReason != nil ||
            bluetoothVoiceStartupQueueOwner != nil ||
            deferredBluetoothVoiceStopBridge != nil {
            guard bluetoothVoiceStartupQueue.begin(diagnostic, fnRoute: fnRoute) else {
                rejectBluetoothVoice(bridge, diagnostic: diagnostic, reason: "startup_queue_full")
                return
            }
            bluetoothVoiceStartupQueueOwner = identifier
            diagnostic.awaitsOutputConfiguration = true
            AppLogger.shared.write(
                "ATVV STREAM phase=deferred reason=previous_voice_draining " +
                    "operation_id=\(diagnostic.operationID) fn_route=\(fnRoute?.rawValue ?? "none")"
            )
            return
        }
        guard activeBluetoothVoiceDeviceIdentifier == nil else {
            AppLogger.shared.write("ATVV STREAM phase=ignored reason=duplicate_start")
            return
        }
        startBluetoothVoice(bridge, identifier: identifier, diagnostic: diagnostic, fnRoute: fnRoute)
    }

    private func rejectBluetoothVoice(
        _ bridge: XiaomiBluetoothBridge, diagnostic: ATVVAudioDiagnostics, reason: String
    ) {
        if bridge.audioDiagnostics === diagnostic { _ = bridge.requestMicrophoneClose() }
        diagnostic.awaitsOutputConfiguration = false
        diagnostic.rejectStart(reason: reason)
        AppLogger.shared.write(
            "ATVV STREAM phase=rejected reason=\(reason) operation_id=\(diagnostic.operationID)"
        )
        recordPublicDiagnosticEvent(
            component: "voice", action: "session", phase: "rejected",
            result: "failed", reason: reason, source: "bluetooth", remoteModelFamily: "xiaomi"
        )
    }

    private func rejectUnconfirmedXiaomiVoice(
        _ bridge: XiaomiBluetoothBridge,
        diagnostic: ATVVAudioDiagnostics,
        route: XiaomiFnRoute,
        cause: String
    ) {
        xiaomiRuntimeRepairPending = true
        xiaomiRouteRefreshPending = true
        xiaomiRepairOriginOperationID = diagnostic.operationID
        let authorized = HIDPermissionSnapshot.current.accessibilityGranted
        let reason = authorized ? "fn_mapping_unconfirmed" : "inject_denied"
        let resolvedCause = authorized ? cause : "accessibility_denied"
        AppLogger.shared.write(
            "VOICE INPUT fn_route operation_id=\(diagnostic.operationID) phase=rejected " +
                "route=\(route.rawValue) reason=\(reason) cause=\(resolvedCause) " +
                "mapping_operation_id=\(voiceFunctionMapper.mappingOperationID) target_response=unknown"
        )
        rejectBluetoothVoice(bridge, diagnostic: diagnostic, reason: reason)
        if !authorized { showVoiceAccessibilityRequired() }
        DispatchQueue.main.async { [weak self] in self?.resumeXiaomiFnRouteIfNeeded() }
    }

    /// Lightweight readiness for the normal software-Fn hold start. It keeps
    /// the per-session mapping neutralization and event-tap checks, but avoids
    /// tearing down and rebuilding HID monitors or restarting Siri Remote when
    /// those components are already healthy. Defer repairs until key-up and drain.
    private func prepareSoftwareFnHoldVoiceStartReadiness() -> Bool {
        let startedAt = ProcessInfo.processInfo.systemUptime
        let permissionSnapshot = HIDPermissionSnapshot.current
        appliedHIDPermissionSnapshot = permissionSnapshot
        let verifyStartedAt = ProcessInfo.processInfo.systemUptime
        let mappingNeutralized = permissionSnapshot.accessibilityGranted &&
            voiceFunctionMapper.ensureNeutralizedMapping(allowRepair: false)
        let verifyMilliseconds = max(
            0,
            Int((ProcessInfo.processInfo.systemUptime - verifyStartedAt) * 1_000)
        )
        guard mappingNeutralized else {
            AppLogger.shared.write(
                "VOICE INPUT fn_hold_readiness phase=deferred " +
                    "reason=\(permissionSnapshot.accessibilityGranted ? "voice_mapping_unconfirmed" : "accessibility_denied") " +
                    "verify_ms=\(verifyMilliseconds)"
            )
            xiaomiRuntimeRepairPending = true
            return false
        }
        let expectedFingerprints = Set(settings.remoteDeviceProfiles.compactMap { profile -> String? in
            guard !profile.model.usesPrivateAdapter else { return nil }
            return profile.hidFingerprint
        })
        guard SoftwareFnHoldVoiceStartReadinessPolicy.canReuseHealthyRuntime(
            customMappingEnabled: settings.customMappingEnabled,
            permission: permissionSnapshot,
            requiresCleanupBeforeMapping: voiceFnTapSession.requiresCleanupBeforeMapping,
            hasDiscoveryMonitor: discoveryHIDMonitor != nil,
            allProfileMonitorsPresent: expectedFingerprints.allSatisfy({ hidMonitors[$0] != nil })
        ) else {
            AppLogger.shared.write(
                "VOICE INPUT fn_hold_readiness phase=deferred reason=runtime_not_ready " +
                    "verify_ms=\(verifyMilliseconds)"
            )
            xiaomiRuntimeRepairPending = true
            return true
        }
        if started {
            preferredInputSourceMonitor.start()
        }
        if !settings.experimentalContinuousRecordingEnabled {
            stopLongRecording(reason: "feature_disabled")
        }
        if !isStreaming {
            isVoiceTriggerEnabled = true
            voiceShortcutStatus = LocalizedMessage(
                "voice_button.status.\(settings.voiceKeyMode.rawValue)_enabled"
            )
        }
        // Native-key preparation can rewrite the shared table on mismatch.
        // Leave it to idle recovery, even when F5 itself verified correctly.
        voiceFnTapSession.setEnabled(false)
        let eventTapStarted = hidEventSuppressor.start()
        guard eventTapStarted else {
            AppLogger.shared.write(
                "VOICE INPUT fn_hold_readiness phase=deferred reason=event_tap_unavailable " +
                    "verify_ms=\(verifyMilliseconds)"
            )
            xiaomiRuntimeRepairPending = true
            return true
        }
        completeHIDMappingRecoveryIfNeeded()
        let elapsed = max(
            0,
            Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1_000)
        )
        AppLogger.shared.write(
            "VOICE INPUT fn_hold_ready phase=completed " +
                "mapping_neutralized=\(voiceFunctionMapper.isVoiceKeyNeutralized) " +
                "native_prepared=\(hidPowerKeySuppressed) tap_running=\(eventTapStarted) " +
                "verify_ms=\(verifyMilliseconds) " +
                "monitor_rebuild=false siri_restart=false elapsed_ms=\(elapsed)"
        )
        DispatchQueue.main.async { [weak self] in
            self?.refreshVoiceKeyCompatibilityWarning()
        }
        return true
    }

    private func startBluetoothVoice(
        _ bridge: XiaomiBluetoothBridge, identifier: UUID, diagnostic: ATVVAudioDiagnostics,
        fnRoute: XiaomiFnRoute?, replayReleasedVoiceKey: Bool = false, replay: Bool = false
    ) {
        startingXiaomiVoice = true
        defer {
            startingXiaomiVoice = false
            if xiaomiRuntimeRepairPending {
                xiaomiRouteRefreshPending = true
            }
            resumeXiaomiFnRouteIfNeeded()
        }
        if isOnboardingXiaomiSelectionLocked,
           let selectedModel = settings.onboardingXiaomiRemoteModel,
           let profileID = registerBluetoothBridgeIfNeeded(bridge) {
            let disposition = onboardingXiaomiDisposition(
                for: profileID,
                selectedModel: selectedModel
            )
            if disposition != .accept {
                if bridge.audioDiagnostics === diagnostic { _ = bridge.requestMicrophoneClose() }
                diagnostic.rejectStart(
                    reason: disposition == .pendingIdentity
                        ? "onboarding_model_identity_pending"
                        : "onboarding_profile_mismatch"
                )
                AppLogger.shared.write(
                    "ONBOARDING VOICE rejected reason=\(disposition.logValue)"
                )
                return
            }
        }
        let outputReadyAtStart = audioOutput.isReadyForTestTone
        let profileID = activateRemoteProfile(for: bridge)
        if settings.voiceKeyMode != .function || settings.voiceFnTapModeEnabled {
            applyHIDSettings(allowVoiceKeyModeFallback: false)
        } else if fnRoute == .unconfirmed {
            rejectUnconfirmedXiaomiVoice(
                bridge, diagnostic: diagnostic, route: .unconfirmed, cause: "route_rechecked_unconfirmed"
            )
            return
        } else if fnRoute == .software {
            if !prepareSoftwareFnHoldVoiceStartReadiness() {
                rejectUnconfirmedXiaomiVoice(
                    bridge, diagnostic: diagnostic, route: .software, cause: "software_mapping_unconfirmed"
                )
                return
            }
        }
        if let failure = Self.bluetoothVoiceStartFailure(
            mode: settings.voiceKeyMode,
            voiceFnTapModeEnabled: settings.voiceFnTapModeEnabled,
            accessibilityGranted: appliedHIDPermissionSnapshot?.accessibilityGranted == true,
            isVoiceKeyNeutralized: voiceFunctionMapper.isVoiceKeyNeutralized
        ) {
            if bridge.audioDiagnostics === diagnostic { _ = bridge.requestMicrophoneClose() }
            diagnostic.rejectStart(reason: failure.rawValue)
            if failure == .injectDenied { showVoiceAccessibilityRequired() }
            AppLogger.shared.write(
                "ATVV STREAM rejected reason=\(failure.rawValue) " +
                    "mode=\(settings.voiceKeyMode.rawValue)"
            )
            recordPublicDiagnosticEvent(
                component: "voice",
                action: "session",
                phase: "rejected",
                result: "failed",
                reason: failure.rawValue,
                source: "bluetooth",
                remoteModelFamily: "xiaomi"
            )
            return
        }
        if outputReadyAtStart {
            guard ensureVirtualAudioOutputReady(reason: "bluetooth_voice_start") else {
                if bridge.audioDiagnostics === diagnostic { _ = bridge.requestMicrophoneClose() }
                diagnostic.rejectStart(reason: "audio_output_unavailable")
                AppLogger.shared.write("ATVV STREAM rejected_audio_output")
                recordPublicDiagnosticEvent(
                    component: "voice",
                    action: "session",
                    phase: "rejected",
                    result: "failed",
                    reason: "audio_output_unavailable",
                    source: "bluetooth",
                    remoteModelFamily: "xiaomi"
                )
                return
            }
        }
        if voiceKeyLatch.isHeld {
            _ = releaseVoiceKeyIfNeeded(owner: .bluetooth, forceSoftware: false, audioDiagnostic: diagnostic)
            AppLogger.shared.write("VOICE KEY stale_release reason=new_bluetooth_session")
        }
        diagnostic.awaitsOutputConfiguration = !outputReadyAtStart
        if !outputReadyAtStart {
            pendingBluetoothVoiceStartIdentifier = identifier
            pendingBluetoothVoiceAudioDiagnostic = diagnostic
            pendingBluetoothVoiceAudio.begin()
        }
        cancelPendingCommandVoiceAudio(reason: "new_stream")
        activeBluetoothVoiceDeviceIdentifier = identifier
        activeBluetoothVoiceDiagnostic = diagnostic
        loggedBluetoothVoiceAudioDeviceIdentifier = nil
        bluetoothVoiceActive = true
        if settings.voiceFnTapModeEnabled {
            cancelVoiceStartAudioGate(source: .xiaomiBluetooth, reason: "fn_tap_mode")
        } else {
            beginVoiceStartAudioGate(source: .xiaomiBluetooth, operationID: String(diagnostic.operationID))
        }
        var voiceKeyFailure: VoiceKeyPressFailure?
        guard updateVoiceKeyState(
            streaming: true,
            forceSoftware: XiaomiFnRoute.forceSoftwareOnReplay(
                route: fnRoute, released: replayReleasedVoiceKey, tap: settings.voiceFnTapModeEnabled
            ),
            owner: .bluetooth,
            fnRoute: fnRoute,
            audioDiagnostic: diagnostic,
            failureSink: { voiceKeyFailure = $0 }
        ) else {
            let publicReason = voiceKeyFailure?.rawValue ?? "voice_key_press_failed"
            if bridge.audioDiagnostics === diagnostic { _ = bridge.requestMicrophoneClose() }
            cancelVoiceSessionWarningTracking()
            cancelVoiceStartAudioGate(source: .xiaomiBluetooth, reason: publicReason)
            bluetoothVoiceActive = false
            activeBluetoothVoiceDeviceIdentifier = nil
            activeBluetoothVoiceDiagnostic = nil
            pendingBluetoothVoiceStartIdentifier = nil
            cancelPendingBluetoothVoiceAudio(reason: publicReason)
            pendingBluetoothVoiceStopReason = nil
            if bluetoothVoiceStartupQueueOwner == identifier { cancelQueuedBluetoothVoice(reason: publicReason) }
            diagnostic.rejectStart(reason: publicReason)
            AppLogger.shared.write(
                "ATVV STREAM rejected reason=voice_key detail=\(publicReason) " +
                    "mode=\(settings.voiceKeyMode.rawValue)"
            )
            recordPublicDiagnosticEvent(
                component: "voice",
                action: "session",
                phase: "rejected",
                result: "failed",
                reason: publicReason,
                source: "bluetooth",
                remoteModelFamily: "xiaomi"
            )
            return
        }
        guard activeBluetoothVoiceDiagnostic === diagnostic else { return }
        AppLogger.shared.write(
            "VOICE INPUT fn_route operation_id=\(diagnostic.operationID) phase=started " +
                "route=\(fnRoute?.rawValue ?? "none") replay=\(replay) " +
                "released=\(replayReleasedVoiceKey) " +
                "mapping_operation_id=\(voiceFunctionMapper.mappingOperationID) target_response=unknown"
        )
        let model = profileID
            .flatMap { id in settings.remoteDeviceProfiles.first(where: { $0.id == id })?.model }
            ?? .unknown
        startVoiceSessionWarningTracking(for: model)
        bluetoothVoiceTraceCounter &+= 1
        activeBluetoothVoiceTraceID = bluetoothVoiceTraceCounter
        bluetoothVoiceTraceStartedAt = Date()
        bluetoothVoiceTraceModel = model
        bluetoothVoiceDecodedBatchCount = 0
        bluetoothVoiceDecodedSampleCount = 0
        resetCurrentVoiceSampleReceipt()
        bluetoothVoiceEnqueueFailureCount = 0
        bluetoothVoiceIdentifierDropCount = 0
        loggedBluetoothVoiceIdentifierDrop = false
        bluetoothVoiceTraceRoute = "none"
        bluetoothVoiceTailDiagnostics.reset()
        AppLogger.shared.write(
            "ATVV STREAM accepted trace=\(bluetoothVoiceTraceCounter) model=\(model.rawValue) operation_id=\(diagnostic.operationID)"
        )
        recordPublicDiagnosticEvent(
            operationID: "voice_bluetooth_\(bluetoothVoiceTraceCounter)",
            component: "voice",
            action: "session",
            phase: "started",
            result: "accepted",
            reason: "trigger_observed",
            source: "bluetooth",
            remoteModelFamily: "xiaomi"
        )
        cancelVirtualAudioReleaseIfPending(trigger: "bluetooth_voice_start")
        if longRecordingRequested {
            longRecordingOpenTimer?.cancel()
            longRecordingOpenTimer = nil
            AppLogger.shared.write("LONG RECORDING started")
        }
        _ = voiceFnTapSession.startVoice()
        beginVoiceSessionIfNeeded(audioDiagnosticOperationID: diagnostic.operationID)
        if outputReadyAtStart {
            startVoiceStartAudioGatePolling(source: .xiaomiBluetooth)
        } else {
            let configurationTraceID = activeBluetoothVoiceTraceID
            AppLogger.shared.write(
                "SYSTEM AUDIO voice_start_recovery configured=pending " +
                    "suspended=\(systemAudioSuspensionState.isSuspended) " +
                    "reasons=\(systemAudioSuspensionState.diagnostic)"
            )
            ensureVirtualAudioOutputReady(reason: "bluetooth_voice_start") { [weak self, weak bridge] ready in
                guard let self, let bridge,
                      self.pendingBluetoothVoiceStartIdentifier == identifier,
                      self.activeBluetoothVoiceTraceID == configurationTraceID
                else { return }
                guard ready else {
                    self.failBluetoothVoiceConfiguration(bridge, reason: "audio_output_unavailable")
                    return
                }
                let stopReason = self.pendingBluetoothVoiceStopReason
                self.pendingBluetoothVoiceStopReason = nil
                self.pendingBluetoothVoiceStartIdentifier = nil
                diagnostic.awaitsOutputConfiguration = false
                self.startVoiceStartAudioGatePolling(source: .xiaomiBluetooth)
                let bufferedAudio = self.pendingBluetoothVoiceAudio.drain()
                if !bufferedAudio.isEmpty {
                    AppLogger.shared.write(
                        "ATVV AUDIO flush_after_configuration samples=\(bufferedAudio.count)"
                    )
                    self.routeBluetoothVoiceSamples(
                        bufferedAudio,
                        from: bridge,
                        identifier: identifier
                    )
                }
                if let stopReason {
                    self.finishBluetoothVoice(bridge, reason: stopReason)
                }
            }
        }
        let generation = voiceAudioDeliveryDiagnostic.generation
        let operationID = diagnostic.operationID
        if latestBluetoothAudioDiagnosticGeneration == generation {
            sharedBluetoothAudioDiagnosticGenerations.append(generation)
            if sharedBluetoothAudioDiagnosticGenerations.count > 32 {
                sharedBluetoothAudioDiagnosticGenerations.removeFirst()
            }
        }
        let initiallyIsolated = audioOutput.diagnosticSnapshot(deliveryGeneration: generation).pendingSamples == 0
        latestBluetoothAudioDiagnosticOperationID = operationID
        latestBluetoothAudioDiagnosticGeneration = generation
        diagnostic.bindOutput(
            generation: generation,
            snapshot: { [weak self] in
                guard let self else { return nil }
                var observation = self.audioOutput.atvvPlaybackObservation(deliveryGeneration: generation)
                observation.sessionIsolated = initiallyIsolated &&
                    !self.sharedBluetoothAudioDiagnosticGenerations.contains(generation) &&
                    (self.latestBluetoothAudioDiagnosticOperationID == operationID ||
                     self.voiceAudioDeliveryDiagnostic.generation != generation)
                return observation
            },
            fnSource: "session_tap_unattributed",
            fn: {
                ShortcutEventSequence.hardwareModifierState.functionObservationForDiagnostics
            }
        )
        diagnostic.voiceKeyContext(
            mode: settings.voiceKeyMode,
            fnTapEnabled: settings.voiceFnTapModeEnabled,
            mappingOperationID: voiceFunctionMapper.mappingOperationID,
            mappingApplied: voiceFunctionMapper.isApplied,
            readbackMatched: voiceFunctionMapper.voiceMappingReadbackMatched,
            matchingServices: voiceFunctionMapper.matchedServiceCount,
            eventTapRunning: hidEventSuppressor.isRunning,
            softwareFnHoldEnabled: fnRoute == .software
        )
        flushPendingCommandVoiceAudio(for: bridge)
        if outputReadyAtStart, let stopReason = pendingBluetoothVoiceStopReason {
            finishBluetoothVoice(bridge, reason: stopReason)
        }
    }

    func bluetoothBridgeDidStopVoice(_ bridge: XiaomiBluetoothBridge) {
        guard let identifier = bridge.deviceIdentifier else { return }
        guard let reason = bridge.lastVoiceStopReason else { return }
        if bluetoothVoiceStartupQueueOwner == identifier,
           bluetoothVoiceStartupQueue.stop(bridge.audioDiagnostics, reason: reason) {
            return
        }
        if deferredBluetoothVoiceStopBridge != nil {
            AppLogger.shared.write("ATVV STREAM stop_ignored reason=already_deferred")
            return
        }
        guard activeBluetoothVoiceDeviceIdentifier == identifier,
              activeBluetoothVoiceDiagnostic === bridge.audioDiagnostics else { return }
        let gate = bluetoothVoiceStartAudioGate.gate
        if pendingBluetoothVoiceStartIdentifier == identifier || (gate.isWaiting && !gate.isObserving) {
            pendingBluetoothVoiceStopReason = reason
            bluetoothVoiceStartupQueueOwner = identifier
            AppLogger.shared.write(
                "ATVV STREAM stop_deferred_until_audio_ready result=pending_tail " +
                    "pending_samples=\(pendingBluetoothVoiceAudio.bufferedSampleCount)"
            )
            return
        }
        finishBluetoothVoice(bridge, reason: reason)
    }

    /// After TIS confirms the target input source, the input method still needs
    /// a short bounded window to become ready for synthetic Fn. The target's
    /// consumption of Fn is not observable through public APIs, so this remains
    /// a fixed post-switch readiness window and is skipped when already target.
    private static let softwareFnSourceSettleMilliseconds = 120

    private func waitForSoftwareFnSourceReady() {
        let startedAt = ProcessInfo.processInfo.systemUptime
        let deadline = Date().addingTimeInterval(
            Double(Self.softwareFnSourceSettleMilliseconds) / 1_000
        )
        while Date() < deadline {
            _ = RunLoop.main.run(
                mode: .default,
                before: min(deadline, Date().addingTimeInterval(0.02))
            )
        }
        let elapsed = max(
            0,
            Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1_000)
        )
        AppLogger.shared.write(
            "VOICE INPUT source_ready_settle mode=automatic settle_ms=\(elapsed)"
        )
    }

    /// The target input method may consume the software voice key release
    /// before the session tap sees it, so tap observation is not a reliable
    /// delivery signal. Keep the target input source active for a bounded
    /// commit window after posting the release, then allow restore.
    ///
    /// Build 614 field logs restored the previous source 338–382 ms after a
    /// software Fn release while the target still showed marked text; typing
    /// then cleared that uncommitted text. Prior target measurements took up to
    /// about 0.9 s from release to commit, so keep a 1.5 s safety margin.
    private static let softwareVoiceKeyReleaseSettleMilliseconds = 1_500

    private struct SoftwareVoiceKeyRelease {
        let generation: UInt64
        let at: TimeInterval
        let mode: VoiceKeyMode
    }

    private func beginVoiceInputSessionGeneration() {
        voiceInputSessionGeneration &+= 1
        softwareVoiceKeyCommitWindowWorkItem?.cancel()
        softwareVoiceKeyCommitWindowWorkItem = nil
        softwareVoiceKeyCommitWindowGeneration = nil
        softwareVoiceKeyRelease = nil
    }

    private func recordSoftwareVoiceKeyReleaseIfNeeded(mode: VoiceKeyMode, mobileTap: Bool = false) {
        guard settings.voiceInputTool == .other,
              settings.automaticInputSourceSwitchEnabled,
              SoftwareVoiceKeyReleaseWindowPolicy.shouldWait(
                  mode: mode,
                  softwareFnHoldRequested: automaticFnHoldEnabled || mobileTap,
                  switchedInputSource: preferredInputSourceMonitor.lastExplicitSessionSwitchedInputSource
                      || preferredInputSourceMonitor.hasActiveManagedInputSourceSwitch,
                  restoresPrevious: settings.restorePreviousInputSourceEnabled
              ) else { return }
        softwareVoiceKeyRelease = SoftwareVoiceKeyRelease(
            generation: voiceInputSessionGeneration,
            at: ProcessInfo.processInfo.systemUptime,
            mode: mode
        )
    }

    /// Opens the bounded commit window after a software voice key release, then
    /// lets the input source restore proceed. The generation token prevents a
    /// timer from an older session from finishing a newer session's audio drain.
    @discardableResult
    private func scheduleInputSourceRestoreAfterSoftwareVoiceKeyReleaseIfNeeded(
        generation: UInt64,
        reason: String,
        completion: (() -> Void)? = nil
    ) -> Bool {
        guard let release = softwareVoiceKeyRelease,
              release.generation == generation,
              generation == voiceInputSessionGeneration
        else { return false }
        softwareVoiceKeyRelease = nil
        let settleMilliseconds = Self.softwareVoiceKeyReleaseSettleMilliseconds
        let settleSeconds = Double(settleMilliseconds) / 1_000
        let remaining = release.at + settleSeconds - ProcessInfo.processInfo.systemUptime
        let delayMilliseconds = max(0, Int((remaining * 1_000).rounded(.up)))
        AppLogger.shared.write(
            "VOICE INPUT voice_key_release phase=scheduled mode=\(release.mode.rawValue) " +
                "settle_ms=\(settleMilliseconds) delay_ms=\(delayMilliseconds) reason=\(reason)"
        )
        softwareVoiceKeyCommitWindowGeneration = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.voiceInputSessionGeneration == generation else {
                AppLogger.shared.write(
                    "VOICE INPUT voice_key_release phase=aborted mode=\(release.mode.rawValue) " +
                        "reason=session_superseded"
                )
                return
            }
            if self.softwareVoiceKeyCommitWindowGeneration == generation {
                self.softwareVoiceKeyCommitWindowGeneration = nil
            }
            self.softwareVoiceKeyCommitWindowWorkItem = nil
            defer { self.resumeXiaomiFnRouteIfNeeded() }
            let elapsed = max(
                0,
                Int((ProcessInfo.processInfo.systemUptime - release.at) * 1_000)
            )
            AppLogger.shared.write(
                "VOICE INPUT voice_key_release phase=settled mode=\(release.mode.rawValue) " +
                    "elapsed_ms=\(elapsed) reason=\(reason)"
            )
            if let completion {
                completion()
            } else {
                self.preferredInputSourceMonitor.finishAfterAudioDrain(reason: reason)
                self.objectWillChange.send()
            }
        }
        softwareVoiceKeyCommitWindowWorkItem?.cancel()
        softwareVoiceKeyCommitWindowWorkItem = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .milliseconds(delayMilliseconds),
            execute: work
        )
        return true
    }

    private func waitForSoftwareVoiceKeyReleaseBeforeRestore(
        generation: UInt64,
        reason: String,
        release: () -> Void,
        completion: @escaping () -> Void
    ) {
        release()
        guard scheduleInputSourceRestoreAfterSoftwareVoiceKeyReleaseIfNeeded(
            generation: generation,
            reason: reason,
            completion: completion
        ) else {
            completion()
            return
        }
    }

    private func finishBluetoothVoice(_ bridge: XiaomiBluetoothBridge, reason: BluetoothVoiceStopReason?) {
        if !isCompletingDeferredBluetoothVoiceStop,
           SoftwareFnTriggerRecoveryPolicy.shouldDeferNormalRelease(
               gateWaiting: bluetoothVoiceStartAudioGate.gate.isWaiting &&
                   bluetoothVoiceStartAudioGate.gate.isObserving,
               recovery: softwareFnTriggerRecovery
           ) {
            if deferredBluetoothVoiceStopBridge != nil {
                AppLogger.shared.write("ATVV STREAM stop_ignored reason=deferred_stop_pending")
                return
            }
            let recovery = softwareFnTriggerRecovery
            deferredBluetoothVoiceStopBridge = bridge
            deferredBluetoothVoiceStopReason = reason
            AppLogger.shared.write(
                "VOICE KEY fn_trigger_retry phase=scheduled operation_id=\(recovery?.operationID ?? 0) " +
                    "attempt=1 reason=normal_release " +
                    "buffered_prefix_samples=\(bluetoothVoiceStartAudioGate.gate.bufferedSampleCount) " +
                    "buffered_prefix_batches=\(bluetoothVoiceStartAudioGate.gate.bufferedBatchCount) " +
                    "target_delivery=unknown target_response=unknown"
            )
            return
        }
        let diagnostic = activeBluetoothVoiceDiagnostic
        flushVoiceStartAudioGateForStop(source: .xiaomiBluetooth, reason: "bluetooth_voice_stop")
        activeBluetoothVoiceDiagnostic = nil
        let voiceKeyMode = heldVoiceKeyMode ?? pendingVoiceKeyMode ?? settings.voiceKeyMode
        if BluetoothVoiceStopPolicy.shouldForceHardwareVoiceKeyRelease(
            mode: voiceKeyMode,
            fnTapEnabled: settings.voiceFnTapModeEnabled,
            isHeldByLatch: voiceKeyLatch.isHeld,
            reason: reason
        ) {
            forceHardwareVoiceKeyRelease(
                mode: voiceKeyMode,
                audioDiagnostic: diagnostic
            )
        }
        activeBluetoothVoiceDeviceIdentifier = nil
        loggedBluetoothVoiceAudioDeviceIdentifier = nil
        cancelVoiceSessionWarningTracking()
        bluetoothVoiceActive = false
        pendingBluetoothVoiceStartIdentifier = nil
        cancelPendingBluetoothVoiceAudio(reason: "remote_stop")
        pendingBluetoothVoiceStopReason = nil
        cancelPendingCommandVoiceAudio(reason: "remote_stop")
        if longRecordingRequested {
            finishLongRecording(reason: "remote_stop")
        } else if longRecordingCloseTimer != nil {
            longRecordingCloseTimer?.cancel()
            longRecordingCloseTimer = nil
            AppLogger.shared.write("LONG RECORDING close_confirmed")
        }
        let handledByFnTapMode = voiceFnTapSession.stopVoice()
        let traceID = activeBluetoothVoiceTraceID ?? 0
        let durationMilliseconds = bluetoothVoiceTraceStartedAt.map {
            max(0, Int(Date().timeIntervalSince($0) * 1_000))
        } ?? 0
        let shouldFlushAudio = BluetoothVoiceStopPolicy.shouldFlushAudio(
            handledByFnTapMode: handledByFnTapMode
        )
        let pendingBuffers = audioOutput.pendingVoiceBufferCountForDiagnostics
        let tailSnapshot = bluetoothVoiceTailDiagnostics.snapshot(
            at: ProcessInfo.processInfo.systemUptime
        )
        let frameSamples = bridge.audioFrameSampleCount
        let expectedBatches = ATVVProtocol.expectedFrameCount(
            durationMilliseconds: durationMilliseconds,
            frameSamples: frameSamples
        )
        let coveragePercent = ATVVProtocol.audioCoveragePercent(
            receivedSamples: bluetoothVoiceDecodedSampleCount,
            durationMilliseconds: durationMilliseconds
        )
        AppLogger.shared.write(
            "ATVV STREAM summary trace=\(traceID) model=\(bluetoothVoiceTraceModel.rawValue) " +
                "duration_ms=\(durationMilliseconds) batches=\(bluetoothVoiceDecodedBatchCount) " +
                "samples=\(bluetoothVoiceDecodedSampleCount) " +
                "enqueue_failures=\(bluetoothVoiceEnqueueFailureCount) " +
                "route=\(bluetoothVoiceTraceRoute) pending_buffers=\(pendingBuffers) " +
                "flush=\(shouldFlushAudio) audio_ready=\(audioOutput.isReadyForTestTone) " +
                "expected_batches=\(expectedBatches) " +
                "coverage_pct=\(String(format: "%.1f", coveragePercent)) " +
                "operation_id=\(diagnostic?.operationID ?? 0) " +
                "summary_phase=stop_requested coverage_basis=main_callback_processing " +
                "identifier_drops=\(bluetoothVoiceIdentifierDropCount) " +
                "audio_state={\(audioOutput.diagnosticState())}"
        )
        AppLogger.shared.write(
            "ATVV STREAM tail trace=\(traceID) model=\(bluetoothVoiceTraceModel.rawValue) " +
                "route=\(bluetoothVoiceTraceRoute) " +
                "fn_pressed_at_stop=\(preferredInputSourceMonitor.functionKeyIsPressedForDiagnostics) " +
                "last_audio_age_ms=\(tailSnapshot.lastAudioAgeMilliseconds.map(String.init) ?? "none") " +
                "tail_ms=\(tailSnapshot.durationMilliseconds) " +
                "tail_samples=\(tailSnapshot.sampleCount) " +
                "tail_nonzero=\(tailSnapshot.nonZeroSampleCount) " +
                "tail_peak=\(tailSnapshot.peak) tail_rms=\(tailSnapshot.rms) " +
                "final_window_ms=\(tailSnapshot.finalWindowDurationMilliseconds) " +
                "final_window_samples=\(tailSnapshot.finalWindowSampleCount) " +
                "final_window_nonzero=\(tailSnapshot.finalWindowNonZeroSampleCount) " +
                "final_window_peak=\(tailSnapshot.finalWindowPeak) " +
                "final_window_rms=\(tailSnapshot.finalWindowRMS) " +
                "session_samples=\(tailSnapshot.sessionSampleCount) " +
                "session_peak_dbfs=\(BluetoothVoiceTailDiagnostics.decibelsText(tailSnapshot.sessionPeak)) " +
                "session_rms_dbfs=\(BluetoothVoiceTailDiagnostics.decibelsText(tailSnapshot.sessionRMS)) " +
                "session_level_pct_above=" +
                zip(
                    BluetoothVoiceTailDiagnostics.sessionLevelThresholdsDBFS,
                    tailSnapshot.sessionLevelPercents
                ).map { "\($0):\(String(format: "%.1f", $1))" }.joined(separator: ",")
        )
        audioOutput.logWhenPendingVoiceAudioDrains(
            context: "trace=\(traceID) model=\(bluetoothVoiceTraceModel.rawValue)"
        )
        // Keep the voice key held until the already queued tail has actually
        // reached the virtual microphone. This mirrors the Apple Remote and
        // Chromecast stop paths; flush is still false, so pending audio is
        // preserved rather than discarded.
        let restoreGeneration = voiceInputSessionGeneration
        audioOutput.endSessionAfterDraining(
            source: "bluetooth_voice_stop",
            operationID: UInt64(traceID),
            maximumDelay: nil
        ) { [weak self, weak bridge] outcome in
            guard let self,
                  self.voiceInputSessionGeneration == restoreGeneration,
                  self.activeBluetoothVoiceDeviceIdentifier == nil,
                  !self.bluetoothVoiceActive
            else { return }
            let releaseVoice: () -> Void = {
                self.releaseVoiceKeyIfNeeded(
                    owner: .bluetooth,
                    forceSoftware: self.heldVoiceKeyMode == .function,
                    audioDiagnostic: diagnostic
                )
                AppLogger.shared.write(
                    "VOICE KEY tail_release trace=\(traceID) completion=\(outcome.rawValue)"
                )
            }
            let finishRestore: () -> Void = { [weak self, weak bridge] in
                guard let self,
                      self.voiceInputSessionGeneration == restoreGeneration,
                      self.activeBluetoothVoiceDeviceIdentifier == nil,
                      !self.bluetoothVoiceActive
                else { return }
                self.preferredInputSourceMonitor.finishAfterAudioDrain(
                    reason: "bluetooth_voice_stop"
                )
                self.resumeXiaomiFnRouteIfNeeded()
                self.objectWillChange.send()
                DispatchQueue.main.async { [weak self, weak bridge] in
                    guard let self, let bridge,
                          self.voiceInputSessionGeneration == restoreGeneration,
                          self.activeBluetoothVoiceDeviceIdentifier == nil,
                          !self.bluetoothVoiceActive
                    else { return }
                    self.replayQueuedBluetoothVoice(bridge)
                }
            }
            self.waitForSoftwareVoiceKeyReleaseBeforeRestore(
                generation: restoreGeneration,
                reason: "bluetooth_voice_stop",
                release: releaseVoice,
                completion: finishRestore
            )
        }
        let delivery = voiceAudioDeliveryDiagnosticSnapshot()
        let publicVoiceResult: (phase: String, result: String, reason: String) =
            bluetoothVoiceDecodedSampleCount == 0
                ? ("failed", "failed", "no_samples")
                : bluetoothVoiceEnqueueFailureCount > 0
                    ? ("failed", "failed", "audio_enqueue_failed")
                    : ("stopping", "pending", "voice_stopped")
        recordPublicDiagnosticEvent(
            operationID: "voice_bluetooth_\(traceID)",
            component: "voice",
            action: "session",
            phase: publicVoiceResult.phase,
            result: publicVoiceResult.result,
            reason: publicVoiceResult.reason,
            source: "bluetooth",
            remoteModelFamily: "xiaomi",
            elapsedMS: durationMilliseconds,
            receivedSamples: delivery.receivedSamples,
            scheduledSamples: delivery.scheduledSamples,
            playedSamples: delivery.playedSamples,
            interruptedSamples: delivery.interruptedSamples,
            pendingSamples: delivery.outputAtObservation.pendingSamples,
            failureCount: delivery.enqueueFailures
        )
        activeBluetoothVoiceTraceID = nil
        bluetoothVoiceTraceStartedAt = nil
        bluetoothVoiceTailDiagnostics.reset()
        endVoiceSessionIfNeeded(flushAudio: shouldFlushAudio)
        if systemAudioSuspensionState.isSuspended {
            releaseVirtualAudioOutputIfUnused(reason: "system_suspended_after_bluetooth_voice")
        }
        if HIDMonitorRebuildPolicy.shouldRetryAfterVoiceStop(
            wasDeferred: hidMonitorRebuildPending,
            started: started,
            customMappingEnabled: settings.customMappingEnabled
        ) {
            scheduleHIDMonitorRebuildAfterDiscoveryAdoption()
        }
    }

    func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didDecode samples: [Int16]) {
        guard let identifier = bridge.deviceIdentifier else {
            bridge.audioDiagnostics?.reject(.identifier, samples: samples.count)
            return
        }
        if bluetoothVoiceStartupQueueOwner == identifier,
           let accepted = bluetoothVoiceStartupQueue.append(samples, to: bridge.audioDiagnostics) {
            if accepted {
                bridge.audioDiagnostics?.buffered(samples: samples.count)
            } else if let entry = bluetoothVoiceStartupQueue.cancelLast(bridge.audioDiagnostics) {
                abortQueuedBluetoothVoice(entry, reason: "startup_queue_overflow", extraSamples: samples.count)
                _ = bridge.requestMicrophoneClose()
            }
            return
        }
        guard activeBluetoothVoiceDeviceIdentifier == identifier,
              activeBluetoothVoiceDiagnostic === bridge.audioDiagnostics else {
            bridge.audioDiagnostics?.reject(.identifier, samples: samples.count)
            return
        }
        acceptBluetoothVoiceSamples(samples, from: bridge, identifier: identifier)
    }

    private func acceptBluetoothVoiceSamples(
        _ samples: [Int16], from bridge: XiaomiBluetoothBridge, identifier: UUID
    ) {
        let diagnostic = activeBluetoothVoiceDiagnostic
        let configurationSamplesBefore = pendingBluetoothVoiceAudio.bufferedSampleCount
        if identifier == pendingBluetoothVoiceStartIdentifier,
           pendingBluetoothVoiceAudio.appendIfWaiting(samples) {
            let overflow = configurationSamplesBefore + samples.count -
                pendingBluetoothVoiceAudio.bufferedSampleCount
            if overflow > 0 {
                diagnostic?.bufferLost(
                    samples: overflow, stage: "configuration", reason: "overflow"
                )
                failBluetoothVoiceConfiguration(
                    bridge, reason: "configuration_buffer_overflow", overflowSamples: overflow
                )
            } else {
                diagnostic?.buffered(samples: samples.count)
            }
            return
        }
        let commandSamplesBefore = pendingCommandVoiceAudio.bufferedSampleCount
        if pendingCommandVoiceAudio.appendIfWaiting(samples) {
            diagnostic?.bufferLost(
                samples: commandSamplesBefore + samples.count - pendingCommandVoiceAudio.bufferedSampleCount,
                stage: "command", reason: "overflow"
            )
            diagnostic?.buffered(samples: samples.count)
            return
        }
        routeBluetoothVoiceSamples(samples, from: bridge, identifier: identifier)
    }

    private func failBluetoothVoiceConfiguration(
        _ bridge: XiaomiBluetoothBridge,
        reason: String,
        overflowSamples: Int = 0
    ) {
        let interruptedSamples = pendingBluetoothVoiceAudio.bufferedSampleCount + overflowSamples
        let diagnostic = activeBluetoothVoiceDiagnostic
        let stopReason = pendingBluetoothVoiceStopReason
        pendingBluetoothVoiceStartIdentifier = nil
        cancelPendingBluetoothVoiceAudio(reason: reason)
        if stopReason == nil, bridge.audioDiagnostics === diagnostic {
            _ = bridge.requestMicrophoneClose()
        }
        diagnostic?.rejectStart(reason: reason)
        AppLogger.shared.write(
            "ATVV STREAM phase=failed result=failed reason=\(reason) completion=forced " +
                "operation_id=\(diagnostic?.operationID ?? 0) " +
                "interrupted_samples=\(interruptedSamples)"
        )
        if let current = bluetoothVoiceStartupQueue.entries.last,
           current.diagnostic === bridge.audioDiagnostics, current.stopReason == nil {
            _ = bridge.requestMicrophoneClose()
        }
        cancelQueuedBluetoothVoice(reason: reason)
        finishBluetoothVoice(bridge, reason: stopReason)
    }

    private func replayQueuedBluetoothVoice(_ bridge: XiaomiBluetoothBridge) {
        guard started, let identifier = bridge.deviceIdentifier,
              bluetoothVoiceStartupQueueOwner == identifier,
              activeBluetoothVoiceDeviceIdentifier == nil else { return }
        guard case .ready = bridge.state, !systemAudioSuspensionState.isSuspended,
              !isStreaming, !macMicrophoneState.isActive else {
            cancelQueuedBluetoothVoice(reason: "voice_link_unavailable")
            return
        }
        while let entry = bluetoothVoiceStartupQueue.takeFirst() {
            if bluetoothVoiceStartupQueue.entries.isEmpty { bluetoothVoiceStartupQueueOwner = nil }
            startBluetoothVoice(
                bridge, identifier: identifier, diagnostic: entry.diagnostic,
                fnRoute: entry.fnRoute, replayReleasedVoiceKey: entry.stopReason != nil, replay: true
            )
            guard activeBluetoothVoiceDiagnostic === entry.diagnostic else {
                abortQueuedBluetoothVoice(entry, reason: "replay_start_rejected")
                continue
            }
            if !entry.samples.isEmpty {
                acceptBluetoothVoiceSamples(entry.samples, from: bridge, identifier: identifier)
            }
            if let reason = entry.stopReason {
                if pendingBluetoothVoiceStartIdentifier == identifier {
                    pendingBluetoothVoiceStopReason = reason
                } else if activeBluetoothVoiceDiagnostic === entry.diagnostic {
                    finishBluetoothVoice(bridge, reason: reason)
                }
            }
            return
        }
        bluetoothVoiceStartupQueueOwner = nil
        resumeXiaomiFnRouteIfNeeded()
    }

    private func cancelQueuedBluetoothVoice(reason: String) {
        while let entry = bluetoothVoiceStartupQueue.takeFirst() {
            abortQueuedBluetoothVoice(entry, reason: reason)
        }
        bluetoothVoiceStartupQueueOwner = nil
        resumeXiaomiFnRouteIfNeeded()
    }

    private func abortQueuedBluetoothVoice(
        _ entry: BluetoothVoiceStartupQueue.Entry, reason: String, extraSamples: Int = 0
    ) {
        let interruptedSamples = entry.samples.count + extraSamples
        entry.diagnostic.bufferLost(samples: interruptedSamples, stage: "configuration", reason: reason)
        entry.diagnostic.awaitsOutputConfiguration = false
        entry.diagnostic.rejectStart(reason: reason)
        AppLogger.shared.write(
            "ATVV STREAM phase=failed completion=forced reason=\(reason) " +
                "operation_id=\(entry.diagnostic.operationID) interrupted_samples=\(interruptedSamples)"
        )
    }

    private func cancelPendingBluetoothVoiceAudio(reason: String) {
        pendingBluetoothVoiceAudioDiagnostic?.awaitsOutputConfiguration = false
        pendingBluetoothVoiceAudioDiagnostic?.bufferLost(
            samples: pendingBluetoothVoiceAudio.bufferedSampleCount,
            stage: "configuration", reason: "cancelled", cause: reason
        )
        pendingBluetoothVoiceAudio.cancel()
        pendingBluetoothVoiceAudioDiagnostic = nil
    }

    private func cancelPendingCommandVoiceAudio(reason: String) {
        pendingCommandVoiceAudioDiagnostic?.bufferLost(
            samples: pendingCommandVoiceAudio.bufferedSampleCount,
            stage: "command", reason: "cancelled", cause: reason
        )
        pendingCommandVoiceAudio.cancel()
        pendingCommandVoiceAudioDiagnostic = nil
    }

    private func flushPendingCommandVoiceAudio(for bridge: XiaomiBluetoothBridge) {
        let samples = pendingCommandVoiceAudio.drain()
        guard !samples.isEmpty, let identifier = bridge.deviceIdentifier else { return }
        AppLogger.shared.write("ATVV AUDIO flush_before_command samples=\(samples.count)")
        routeBluetoothVoiceSamples(samples, from: bridge, identifier: identifier)
    }

    private func routeBluetoothVoiceSamples(
        _ samples: [Int16],
        from bridge: XiaomiBluetoothBridge,
        identifier: UUID
    ) {
        guard identifier == activeBluetoothVoiceDeviceIdentifier else {
            bluetoothVoiceIdentifierDropCount += 1
            activeBluetoothVoiceDiagnostic?.reject(.identifier, samples: samples.count)
            return
        }
        let gateRuntime = bluetoothVoiceStartAudioGate
        let handledByFnTapMode = voiceFnTapSession.receive(samples)
        if !gateRuntime.gate.isWaiting || gateRuntime.gate.isObserving {
            recordBluetoothVoiceSamples(samples, handledByFnTapMode: handledByFnTapMode)
        }
        if handledByFnTapMode {
            deliverBluetoothVoiceSamples(
                samples,
                identifier: identifier,
                batchCount: 1,
                handledByFnTapMode: true,
                gateRelease: nil
            )
            return
        }
        if gateRuntime.gate.isWaiting {
            switch gateRuntime.gate.append(
                samples,
                now: ProcessInfo.processInfo.systemUptime
            ) {
            case .buffered:
                logVoiceStartAudioGateBufferingIfNeeded(
                    source: .xiaomiBluetooth,
                    samples: samples.count
                )
                return
            case .release(let release):
                stopVoiceStartAudioGatePolling(gateRuntime)
                deliverVoiceStartAudioGateRelease(release)
                return
            case .passThrough:
                break
            }
        }
        deliverBluetoothVoiceSamples(
            samples,
            identifier: identifier,
            batchCount: 1,
            handledByFnTapMode: false,
            gateRelease: nil
        )
    }

    private func recordBluetoothVoiceSamples(_ samples: [Int16], handledByFnTapMode: Bool) {
        recordingAssetCoordinator.append(samples: samples)
        recordVoiceAudioReceipt(
            samples: samples,
            route: handledByFnTapMode ? .virtualAudioViaFnTap : .virtualAudioDirect
        )
        bluetoothVoiceTailDiagnostics.append(samples, at: ProcessInfo.processInfo.systemUptime)
        publishCurrentVoiceSampleReceiptIfNeeded(sampleCount: samples.count)
    }

    @discardableResult
    private func deliverBluetoothVoiceSamples(
        _ samples: [Int16],
        identifier: UUID?,
        batchCount: Int,
        handledByFnTapMode: Bool,
        gateRelease: VoiceStartAudioGateRelease?
    ) -> Bool {
        guard !samples.isEmpty else { return false }
        let deliveryGeneration = voiceAudioDeliveryDiagnostic.generation
        let enqueued: Bool
        if handledByFnTapMode {
            enqueued = true
        } else {
            enqueued = audioOutput.enqueue(
                samples: samples,
                deliveryGeneration: deliveryGeneration
            )
            recordVoiceAudioEnqueueOutcome(
                accepted: enqueued,
                deliveryGeneration: deliveryGeneration
            )
        }
        activeBluetoothVoiceDiagnostic?.routed(samples: samples.count, enqueued: enqueued)
        bluetoothVoiceDecodedBatchCount += batchCount
        bluetoothVoiceDecodedSampleCount += samples.count
        if !enqueued {
            bluetoothVoiceEnqueueFailureCount += 1
        }
        bluetoothVoiceTraceRoute = handledByFnTapMode ? "fn_tap" : "virtual_audio"
        if let gateRelease {
            AppLogger.shared.write(
                "ATVV AUDIO voice_start_gate phase=flushed " +
                    "trace=\(activeBluetoothVoiceTraceID ?? 0) " +
                    "operation_id=\(activeBluetoothVoiceDiagnostic?.operationID ?? 0) " +
                    "reason=\(gateRelease.reason.rawValue) " +
                    "batches=\(gateRelease.bufferedBatchCount) samples=\(samples.count) " +
                    "buffered_prefix_samples=\(samples.count) " +
                    "buffered_prefix_batches=\(gateRelease.bufferedBatchCount) " +
                    "prefix_enqueued=\(enqueued ? "true" : "false") " +
                    "prefix_preserved=\(enqueued && gateRelease.reason == .readerOpened ? "true" : "false") " +
                    "reader_confirmed=\(gateRelease.reason == .readerOpened ? "true" : (gateRelease.reason == .readerUnavailable ? "unknown" : "false")) " +
                    "target_delivery=unknown target_response=unknown " +
                    "waited_ms=\(gateRelease.waitedMilliseconds) accepted=\(enqueued)"
            )
        }
        guard let identifier, loggedBluetoothVoiceAudioDeviceIdentifier != identifier else {
            return enqueued
        }
        loggedBluetoothVoiceAudioDeviceIdentifier = identifier
        let model = settings.profileID(forBluetoothIdentifier: identifier)
            .flatMap { id in settings.remoteDeviceProfiles.first(where: { $0.id == id })?.model }
            ?? .unknown
        AppLogger.shared.write(
            "ATVV AUDIO routed trace=\(activeBluetoothVoiceTraceID ?? 0) " +
                "model=\(model.rawValue) route=\(bluetoothVoiceTraceRoute) " +
                "accepted=\(enqueued) first_batch_samples=\(samples.count) " +
                "pending_buffers=\(audioOutput.pendingVoiceBufferCountForDiagnostics)"
        )
        audioOutput.logRouteIODiagnostic(context: "reason=atvv_audio_first_batch")
        return enqueued
    }

    func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didUpdateBatteryLevel level: Int?) {
        guard let profileID = remoteProfileID(for: bridge) else {
            if let identifier = bluetoothIdentifier(for: bridge) {
                pendingRemoteBatteryLevels[identifier] = level
                AppLogger.shared.write(
                    "REMOTE PROFILE_TELEMETRY phase=buffered " +
                        "result=\(level == nil ? "invalidated" : "deferred") " +
                        "reason=handshake_pending kind=battery"
                )
            }
            return
        }
        if let level {
            remoteBatteryLevels[profileID] = min(100, max(0, level))
        } else {
            remoteBatteryLevels.removeValue(forKey: profileID)
        }
    }

    func bluetoothBridge(
        _ bridge: XiaomiBluetoothBridge,
        didIdentifyRemoteModel model: XiaomiRemoteModel
    ) {
        guard let profileID = remoteProfileID(for: bridge) else {
            if let identifier = bluetoothIdentifier(for: bridge) {
                pendingRemoteModels[identifier] = model
                AppLogger.shared.write(
                    "REMOTE PROFILE_TELEMETRY phase=buffered result=deferred " +
                        "reason=handshake_pending kind=model"
                )
            }
            return
        }
        settings.updateRemoteProfileModel(profileID, model: model)
        refreshRemoteDeviceNames(reason: .connection)
    }

    func bluetoothBridge(
        _ bridge: XiaomiBluetoothBridge,
        didUpdatePowerState state: RemotePowerState?
    ) {
        guard let profileID = remoteProfileID(for: bridge) else {
            if let identifier = bluetoothIdentifier(for: bridge) {
                pendingRemotePowerStates[identifier] = state
                AppLogger.shared.write(
                    "REMOTE PROFILE_TELEMETRY phase=buffered " +
                        "result=\(state == nil ? "invalidated" : "deferred") " +
                        "reason=handshake_pending kind=power"
                )
            }
            return
        }
        if let state {
            remotePowerStates[profileID] = state
        } else {
            remotePowerStates.removeValue(forKey: profileID)
        }
    }

    func batteryLevel(for profileID: UUID) -> Int? {
        remoteBatteryLevels[profileID]
    }

    func powerState(for profileID: UUID) -> RemotePowerState? {
        remotePowerStates[profileID]
    }

    var siriRemoteActivationNeeded: Bool {
        if let screenshotSiriActivationNeeded { return screenshotSiriActivationNeeded }
        return SiriRemoteActivationPolicy.needsActivation(
            enabled: settings.siriRemoteEnabled,
            needsUserAction: settings.siriRemoteNeedsUserAction,
            audioStatus: siriRemoteAudioStatus,
            installerReceiptPresent: OnboardingBuildCapabilities.isSiriRemotePackageInstalled(),
            helperInstalled: isSiriRemoteHelperInstalled
        )
    }

    var isSiriRemoteHelperInstalled: Bool {
        if let screenshotSiriComponentInstalled { return screenshotSiriComponentInstalled }
        #if SAYALL_SIRI_REMOTE_ENABLED
        return AppleRemoteComponentInstallation.isInstalled()
        #else
        return true
        #endif
    }

    var siriRemoteComponentDiagnosticState: SiriRemoteComponentDiagnosticState {
        #if SAYALL_SIRI_REMOTE_ENABLED
        let buildSupported = true
        #else
        let buildSupported = false
        #endif
        let snapshot = AppleRemoteComponentInstallation.snapshot()
        return SiriRemoteComponentDiagnosticState(
            buildSupported: buildSupported,
            installerReceiptPresent: OnboardingBuildCapabilities.isSiriRemotePackageInstalled(),
            helperPresent: snapshot.helperPresent,
            launchDaemonPresent: snapshot.launchDaemonPresent
        )
    }

    func logSiriRemoteComponentState(trigger: String, force: Bool = false) {
        let state = siriRemoteComponentDiagnosticState
        let signature = "\(state.logFields)|\(settings.siriRemoteEnabled)|" +
            "\(settings.siriRemoteNeedsUserAction)|\(siriRemoteAudioStatus)"
        guard force || signature != lastLoggedSiriRemoteComponentState else { return }
        lastLoggedSiriRemoteComponentState = signature
        AppLogger.shared.write(
            "SIRI REMOTE COMPONENT state trigger=\(trigger) \(state.logFields) " +
                "enabled=\(settings.siriRemoteEnabled) " +
                "needs_user_action=\(settings.siriRemoteNeedsUserAction) " +
                "audio_status=\(siriRemoteAudioStatus)"
        )
    }

    func installSiriRemoteComponent(source: String = "connection_page") {
        let state = siriRemoteComponentDiagnosticState
        logSiriRemoteComponentState(trigger: "install_requested", force: true)
        // 组件缺失时不能因残留的语音收尾状态挡住安装；已安装时仍避免打断真实会话。
        guard !isStreaming,
              activePhysicalVoiceControlSource != .siriRemote || !isSiriRemoteHelperInstalled else {
            AppLogger.shared.write(
                "APPLE REMOTE COMPONENT_INSTALL phase=skipped result=deferred " +
                    "reason=voice_session_active source=\(source) \(state.logFields)"
            )
            return
        }
        AppLogger.shared.write(
            "APPLE REMOTE COMPONENT_INSTALL phase=requested action=install " +
                "source=\(source) \(state.logFields)"
        )
        #if SAYALL_SIRI_REMOTE_ENABLED
        setSiriRemoteEnabled(true)
        #else
        AppLogger.shared.write(
            "APPLE REMOTE COMPONENT_INSTALL phase=failed result=unsupported " +
                "reason=build_without_siri_remote \(state.logFields)"
        )
        #endif
    }

    func installSiriRemoteComponentForOnboarding() {
        settings.beginOnboardingSiriRemoteTrial()
        installSiriRemoteComponent(source: "onboarding")
    }

    func activateSiriRemoteFromCard() {
        guard !isStreaming, activePhysicalVoiceControlSource != .siriRemote else { return }
        AppLogger.shared.write("REMOTE CARD_ACTION phase=requested action=enable source=user")
        if !OnboardingBuildCapabilities.isSiriRemoteComponentAvailable() {
            // The upgrade path may contain the App but not the optional PKG component.
            let alert = NSAlert()
            let localization = LocalizationStore(settings: settings)
            alert.messageText = localization.text("remote.card.install.title")
            alert.informativeText = localization.text("remote.card.install.detail")
            alert.addButton(withTitle: localization.text("about.hardware.download"))
            alert.addButton(withTitle: localization.text("common.action.cancel"))
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(URL(string: "https://github.com/HD838A/remote-mic-app/releases/latest")!)
                AppLogger.shared.write("REMOTE CARD_ACTION phase=completed action=enable result=installer_page_opened")
            } else {
                AppLogger.shared.write("REMOTE CARD_ACTION phase=cancelled action=enable result=cancelled")
            }
            return
        }
        setSiriRemoteEnabled(true)
    }

    private func openRemoteBluetoothSettings() {
        AppLogger.shared.write("REMOTE CARD_ACTION phase=requested action=connect result=system_settings")
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!)
    }

    func remoteCardStatus(for profile: RemoteDeviceProfile, history: Bool = false) -> RemoteDeviceCardStatus {
        remoteCardReadiness(for: profile, history: history).status
    }

    private func remoteCardReadiness(
        for profile: RemoteDeviceProfile,
        history: Bool = false
    ) -> RemoteCardReadinessSnapshot {
        let hidMonitor = hidMonitors.values.first(where: { $0.profileID == profile.id })
        let hidMonitorPresent = hidMonitor != nil
        let buttonReadinessCached = remoteButtonReadiness[profile.id] != nil
        let appleConnected = connectedAppleRemoteProfileIDs.contains(profile.id)
        let bridgeState = bluetoothBridgeStateClass(profile.bluetoothIdentifier)
        let siriAudioClass = siriRemoteAudioStatusClass(siriRemoteAudioStatus)

        func snapshot(
            status: RemoteDeviceCardStatus,
            connected: Bool,
            buttons: RemoteFunctionReadiness,
            buttonReason: String,
            voice: RemoteFunctionReadiness,
            voiceReason: String
        ) -> RemoteCardReadinessSnapshot {
            RemoteCardReadinessSnapshot(
                status: status,
                model: profile.model.rawValue,
                connected: connected,
                history: history,
                buttons: buttons,
                buttonReason: buttonReason,
                voice: voice,
                voiceReason: voiceReason,
                profileHasHID: profile.hidFingerprint != nil,
                profileHasBluetooth: profile.bluetoothIdentifier != nil,
                hidMonitorPresent: hidMonitorPresent,
                buttonReadinessCached: buttonReadinessCached,
                appleConnected: appleConnected,
                audioStatusKey: audioStatus.key,
                audioReady: isAudioOutputReady,
                audioSelected: !settings.selectedAudioDeviceUID.isEmpty,
                bridgeState: bridgeState,
                siriAudioClass: siriAudioClass,
                profileCount: settings.remoteDeviceProfiles.count,
                connectedProfileCount: connectedRemoteProfileIDs.count
            )
        }

        if let status = screenshotCardStatuses[profile.id] {
            return snapshot(
                status: status, connected: isRemoteConnected(profile.id),
                buttons: .unknown, buttonReason: "screenshot_override",
                voice: .unknown, voiceReason: "screenshot_override"
            )
        }
        guard isRemoteConnected(profile.id) else {
            let status: RemoteDeviceCardStatus
            if history, !profile.model.usesPrivateAdapter {
                switch remoteRecoveryStates[profile.id] {
                case .recovering: status = .connecting
                case .notFound: status = .notFound
                case .paused: status = .paused
                case .cancelled: status = .cancelled
                default: status = .disconnected
                }
            } else {
                status = .disconnected
            }
            return snapshot(
                status: status, connected: false,
                buttons: .unknown, buttonReason: "not_connected",
                voice: .unknown, voiceReason: "not_connected"
            )
        }

        let permissions = appliedHIDPermissionSnapshot ?? .current
        let buttons: RemoteFunctionReadiness
        let buttonReason: String
        if !settings.customMappingEnabled {
            buttons = .ready
            buttonReason = "custom_mapping_disabled"
        } else if !permissions.inputMonitoringGranted || !permissions.accessibilityGranted {
            buttons = .failed
            buttonReason = "permission_missing"
        } else if profile.model.isAppleSiriRemote {
            buttons = appleConnected ? .ready : .unknown
            buttonReason = appleConnected ? "apple_connected" : "apple_profile_not_connected"
        } else if profile.model.isChromecastRemote {
            buttons = RemoteFunctionReadiness.chromecastButtons(
                cachedPresent: chromecastHIDIsPresent,
                livePresent: chromecastFeature.isHIDRemotePresent
            )
            if chromecastFeature.isHIDRemotePresent {
                buttonReason = "chromecast_hid_live"
            } else if chromecastHIDIsPresent == true {
                buttonReason = "chromecast_hid_cached"
            } else {
                buttonReason = "chromecast_hid_unknown"
            }
        } else if let cached = remoteButtonReadiness[profile.id] {
            buttons = cached
            buttonReason = "button_cache"
        } else if let hidMonitor {
            buttons = .buttons(statusKey: hidMonitor.status.key)
            buttonReason = "hid_monitor_status"
        } else {
            buttons = .unknown
            buttonReason = "hid_monitor_missing"
        }

        let voiceRequired = !profile.model.isAppleSiriRemote || membershipFeature.canUseSiriRemoteVoice
        let voice: RemoteFunctionReadiness
        let voiceReason: String
        if !voiceRequired {
            voice = .ready
            voiceReason = "voice_not_required"
        } else if settings.selectedAudioDeviceUID.isEmpty {
            voice = .failed
            voiceReason = "audio_selection_empty"
        } else if audioStatus.key.contains("failed") || audioStatus.key.contains("unavailable") {
            voice = .failed
            voiceReason = "audio_status_error"
        } else if !profile.model.usesPrivateAdapter, let failure = Self.bluetoothVoiceStartFailure(
            mode: settings.voiceKeyMode, voiceFnTapModeEnabled: settings.voiceFnTapModeEnabled,
            accessibilityGranted: appliedHIDPermissionSnapshot?.accessibilityGranted == true,
            isVoiceKeyNeutralized: voiceFunctionMapper.isVoiceKeyNeutralized
        ) {
            if failure == .injectDenied {
                voice = .failed
                voiceReason = failure.rawValue
            } else if voiceFunctionMapper.voiceMappingReadbackMatched == false {
                voice = .failed
                voiceReason = "voice_key_mapping_failed"
            } else {
                voice = .checking
                voiceReason = "voice_key_mapping_checking"
            }
        } else if audioStatus.key != "audio.output.current_format" && !isAudioOutputReady {
            voice = .unknown
            voiceReason = "audio_not_ready"
        } else if profile.model.isAppleSiriRemote {
            switch siriAudioClass {
            case "ready":
                voice = .ready
                voiceReason = "apple_audio_ready"
            case "unavailable":
                voice = .failed
                voiceReason = "apple_audio_unavailable"
            case "preparing":
                voice = .checking
                voiceReason = "apple_audio_preparing"
            default:
                voice = .unknown
                voiceReason = "apple_audio_unknown"
            }
        } else if profile.model.isChromecastRemote {
            voice = chromecastStatus.isConnected ? .ready : .unknown
            voiceReason = chromecastStatus.isConnected ? "chromecast_connected" : "chromecast_not_connected"
        } else if profile.bluetoothIdentifier == nil {
            voice = .unknown
            voiceReason = "bluetooth_identifier_missing"
        } else if let bridge = profile.bluetoothIdentifier.flatMap({ bluetoothBridges[$0] }) {
            if case .ready = bridge.state {
                voice = .ready
                voiceReason = "bluetooth_bridge_ready"
            } else {
                voice = .unknown
                voiceReason = "bluetooth_bridge_not_ready"
            }
        } else {
            voice = .unknown
            voiceReason = "bluetooth_bridge_missing"
        }

        let status = RemoteDeviceCardStatus.resolve(
            connected: true, buttons: buttons, voice: voice, voiceRequired: voiceRequired
        )
        return snapshot(
            status: status, connected: true,
            buttons: buttons, buttonReason: buttonReason,
            voice: voice, voiceReason: voiceReason
        )
    }

    private func bluetoothBridgeStateClass(_ identifier: UUID?) -> String {
        guard let identifier else { return "missing_identifier" }
        guard let bridge = bluetoothBridges[identifier] else { return "missing_bridge" }
        switch bridge.state {
        case .stopped: return "stopped"
        case .bluetoothUnavailable: return "unavailable"
        case .scanning: return "scanning"
        case .connecting: return "connecting"
        case .discovering: return "discovering"
        case .ready: return "ready"
        case .reconnecting: return "reconnecting"
        case .failed: return "failed"
        }
    }

    private func siriRemoteAudioStatusClass(_ status: String) -> String {
        if status == "ready" { return "ready" }
        if status.hasPrefix("unavailable:") { return "unavailable" }
        if status.hasPrefix("preparing") { return "preparing" }
        return "unknown"
    }

    func remoteCardCanRecoverAudio(
        for profile: RemoteDeviceProfile,
        status: RemoteDeviceCardStatus,
        history: Bool = false
    ) -> Bool {
        let voiceRequired = !profile.model.isAppleSiriRemote || membershipFeature.canUseSiriRemoteVoice
        return RemoteVoiceRecoveryPolicy.shouldOfferAudioRecovery(
            connected: isRemoteConnected(profile.id),
            history: history,
            voiceRequired: voiceRequired,
            cardStatus: status,
            audioOutputReady: isAudioOutputReady,
            selectedAudioDeviceUID: settings.selectedAudioDeviceUID,
            audioStatusKey: audioStatus.key
        )
    }

    /// Last-resort recovery from the card. Normal voice starts already retry
    /// the bounded configuration first; this action is for a user who cannot
    /// start a new voice session.
    func recoverRemoteVoiceAudio() {
        guard !isRemoteVoiceRecoveryInFlight else {
            AppLogger.shared.write(
                "REMOTE CARD_ACTION phase=cancelled action=recover_voice result=blocked reason=already_in_flight"
            )
            return
        }
        guard !isStreaming, !isPlayingTestTone else {
            AppLogger.shared.write(
                "REMOTE CARD_ACTION phase=cancelled action=recover_voice result=blocked reason=audio_in_use"
            )
            return
        }
        isRemoteVoiceRecoveryInFlight = true
        AppLogger.shared.write("REMOTE CARD_ACTION phase=requested action=recover_voice source=user")
        ensureVirtualAudioOutputReady(reason: "user_requested_voice_recovery") { [weak self] ready in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isRemoteVoiceRecoveryInFlight = false
                AppLogger.shared.write(
                    "REMOTE CARD_ACTION phase=completed action=recover_voice " +
                        "result=\(ready ? "ready" : "failed")"
                )
            }
        }
    }

    /// Screenshot-only presentation override; production returns nil and lets
    /// the live settling policy decide.
    func remoteCardStatusDisplayOverride(for profileID: UUID) -> RemoteDeviceCardStatusDisplay? {
        screenshotCardStatusDisplayOverrides[profileID]
    }

    private func logRemoteCardStatusChanges() {
        for (index, profile) in settings.remoteDeviceProfiles.enumerated() {
            let readiness = remoteCardReadiness(for: profile, history: true)
            let statusChanged = lastLoggedCardStatuses[profile.id] != readiness.status
            let readinessChanged = lastLoggedCardReadiness[profile.id] != readiness
            guard statusChanged || readinessChanged else { continue }
            lastLoggedCardStatuses[profile.id] = readiness.status
            lastLoggedCardReadiness[profile.id] = readiness
            cardStatusOperation &+= 1
            if statusChanged {
                AppLogger.shared.write(
                    "REMOTE CARD_STATUS operation_id=card_\(cardStatusOperation) " +
                        "phase=observed state=\(readiness.status.rawValue) " +
                        "scope=local_readiness external_result=unknown"
                )
            }
            AppLogger.shared.write(
                readiness.diagnosticLine(
                    cardIndex: index,
                    operationID: cardStatusOperation
                )
            )
        }
    }

    func systemDeviceName(for profile: RemoteDeviceProfile) -> String? {
        remoteSystemDeviceNames[profile.id]
            ?? profile.lastKnownBluetoothName
            ?? RemoteDeviceNamePolicy.observedSystemName(from: profile.customName)
    }

    func configureMacMicrophoneForSettingsScreenshot(_ state: String) {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil else { return }
        let builtInName = settings.applicationLanguage == .english
            ? "MacBook Pro Microphone" : "MacBook Pro 麦克风"
        macMicrophoneDevices = [
            AudioDeviceInfo(id: 0, uid: "screenshot-mic", name: builtInName),
        ]
        audioDevices = [AudioDeviceInfo(id: 0, uid: "MiRemoteV2ch_UID", name: "SayAll")]
        settings.macMicrophoneInputUID = "screenshot-mic"
        settings.selectedAudioDeviceUID = "MiRemoteV2ch_UID"
        audioStatus = LocalizedMessage("audio.output.current_format", arguments: ["SayAll"])
        switch state {
        case "armed": macMicrophoneState = .armed; macMicrophoneEnabled = true
        case "recording": macMicrophoneState = .recording; macMicrophoneEnabled = true
        case "preparing": macMicrophoneState = .preparing
        case "stopping": macMicrophoneState = .stopping
        case "permission": macMicrophoneState = .failed(.permission)
        case "no_device":
            macMicrophoneDevices = []
            settings.macMicrophoneInputUID = ""
            macMicrophoneState = .idle
        default: macMicrophoneState = .idle
        }
    }

    func configureVoiceOutputForSettingsScreenshot(_ state: String) {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil else { return }
        switch state {
        case "missing":
            audioDevices = [AudioDeviceInfo(
                id: 0,
                uid: "screenshot-speaker",
                name: settings.applicationLanguage == .english ? "Mac Speakers" : "Mac 扬声器"
            )]
            settings.selectedAudioDeviceUID = ""
            audioStatus = LocalizedMessage("audio.output.none_selected")
        case "compatible":
            audioDevices = [AudioDeviceInfo(
                id: 0,
                uid: VirtualMicrophonePolicy.deviceUID,
                name: VirtualMicrophonePolicy.deviceName
            )]
            settings.selectedAudioDeviceUID = VirtualMicrophonePolicy.deviceUID
            audioStatus = LocalizedMessage(
                "audio.output.current_format",
                arguments: [VirtualMicrophonePolicy.deviceName]
            )
        default:
            break
        }
    }

    func configureRemoteCardsForSettingsScreenshot(
        profileIDs: Set<UUID>,
        systemNames: [UUID: String],
        batteryLevels: [UUID: Int],
        powerStates: [UUID: RemotePowerState]
    ) {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil else {
            return
        }
        connectedRemoteProfileIDs = profileIDs
        remoteSystemDeviceNames = systemNames
        remoteBatteryLevels = batteryLevels
        remotePowerStates = powerStates
    }

    func configureRemoteRecoveryForSettingsScreenshot(_ scenario: String) {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil else { return }
        let first = settings.registerBluetoothRemote(identifier: UUID())
        let second = settings.registerBluetoothRemote(identifier: UUID())
        settings.updateRemoteProfileModel(first, model: .rc003)
        settings.updateRemoteProfileModel(second, model: .rc001)
        settings.selectRemoteProfile(first)
        remoteSystemDeviceNames = [first: "客厅遥控器", second: "书房遥控器"]
        remoteBatteryLevels = [first: 81]
        let offline = ["offline", "bluetooth", "permission"].contains(scenario)
        connectedRemoteProfileIDs = offline ? [] : [first]
        remoteRecoveryStates = [second: scenario == "failed" ? .notFound : scenario == "paused" ? .paused : scenario == "recovering" ? .recovering : .waiting]
        if offline { remoteRecoveryStates[first] = .waiting }
        isConnected = !offline
        connectionStatus = LocalizedMessage(offline ? "connection.history.empty" : "connection.status.connected_to_device")
        voiceShortcutStatus = LocalizedMessage("connection.history.voice_key_ready")
        if scenario == "bluetooth" { screenshotBluetoothConnectionBlock = LocalizedMessage("bluetooth.status.off") }
        if scenario == "permission" { screenshotBluetoothConnectionBlock = LocalizedMessage("bluetooth.status.permission_denied") }
    }

    func configureUnifiedRemoteCardsForSettingsScreenshot(_ scenario: String) {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil else { return }
        let xiaomi = settings.registerBluetoothRemote(identifier: UUID())
        settings.updateRemoteProfileModel(xiaomi, model: .rc003)
        settings.bindHIDFingerprint("settings-unified-xiaomi", to: xiaomi)
        let apple = settings.registerAppleSiriRemote(fingerprint: "settings-unified-apple")
        settings.updateRemoteProfileModel(apple, model: .appleSiriRemoteA2540)
        let chromecast = settings.registerChromecastRemote()
        remoteSystemDeviceNames = [xiaomi: "客厅遥控器", apple: "电视遥控器", chromecast: "影音室遥控器"]
        remoteBatteryLevels = [xiaomi: 81, apple: 73]
        remotePowerStates = [xiaomi: scenario == "charging" ? .charging : .onBattery]
        screenshotSiriActivationNeeded = scenario == "activation"
        settings.siriRemoteEnabled = scenario != "activation"
        let appleActive = scenario.hasPrefix("apple") || scenario == "member"
        let active = appleActive ? apple : xiaomi
        connectedRemoteProfileIDs = scenario == "offline" || scenario == "activation" ? [] : [active]
        let status: RemoteDeviceCardStatus
        switch scenario {
        case "buttons": status = .buttonsFailed
        case "voice", "apple-voice", "audio", "audio-empty", "audio-start": status = .voiceFailed
        case "device": status = .deviceFailed
        case "checking": status = .checking
        case "confirming", "verifying": status = .confirming
        default: status = .connected
        }
        screenshotCardStatuses = [active: connectedRemoteProfileIDs.contains(active) ? status : .disconnected]
        screenshotCardStatusDisplayOverrides = scenario == "verifying" && connectedRemoteProfileIDs.contains(active)
            ? [active: .verifyingConnection]
            : [:]
        settings.selectRemoteProfile(active)
        isConnected = !connectedRemoteProfileIDs.isEmpty
        settings.selectedAudioDeviceUID = "screenshot-output"
        audioDevices = [AudioDeviceInfo(id: 0, uid: "screenshot-output", name: "SayAll")]
        if scenario == "audio-empty" {
            settings.selectedAudioDeviceUID = ""
            audioStatus = LocalizedMessage("audio.output.none_selected")
            isAudioOutputReady = false
        } else if scenario == "audio-start" {
            audioStatus = LocalizedMessage("audio.output.start_failed", arguments: ["-1"])
            isAudioOutputReady = false
        } else if scenario == "audio" {
            audioStatus = LocalizedMessage("audio.output.selected_unavailable")
            isAudioOutputReady = false
        } else {
            audioStatus = LocalizedMessage("audio.output.current_format", arguments: ["SayAll"])
            isAudioOutputReady = true
        }
        connectionStatus = LocalizedMessage(isConnected ? "common.status.connected" : "connection.history.empty")
        voiceShortcutStatus = LocalizedMessage("connection.history.voice_key_ready")
    }

    /// 连接页配图回归夹具：在线苹果遥控器 + 离线的 Chromecast 选中项。
    /// 修复前连接页会显示苹果卡片配 Chromecast 图片；修复后页面回退到在线苹果遥控器。
    func configureConnectionPageOfflineSelectionForSettingsScreenshot() {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil else { return }
        let apple = settings.registerAppleSiriRemote(fingerprint: "settings-connection-page-apple")
        settings.updateRemoteProfileModel(apple, model: .appleSiriRemoteA2854)
        let chromecast = settings.registerChromecastRemote()
        remoteSystemDeviceNames = [
            apple: "TEST-SERIAL-0001",
            chromecast: settings.applicationLanguage == .english
                ? "Chromecast Voice Remote"
                : "Chromecast 语音遥控器",
        ]
        remoteBatteryLevels = [apple: 98]
        remotePowerStates = [apple: .onBattery]
        connectedRemoteProfileIDs = [apple]
        connectedAppleRemoteProfileIDs = [apple]
        screenshotCardStatuses = [apple: .connected]
        screenshotSiriActivationNeeded = false
        settings.siriRemoteEnabled = true
        settings.selectRemoteProfile(chromecast)
        isConnected = true
        settings.selectedAudioDeviceUID = "screenshot-output"
        audioDevices = [AudioDeviceInfo(id: 0, uid: "screenshot-output", name: "SayAll")]
        audioStatus = LocalizedMessage("audio.output.current_format", arguments: ["SayAll"])
        isAudioOutputReady = true
        connectionStatus = LocalizedMessage("connection.status.apple_remote_connected")
        voiceShortcutStatus = LocalizedMessage("connection.history.voice_key_ready")
    }

    func configureAppleRemoteComponentEntryForSettingsScreenshot(_ state: String) {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil else { return }
        let xiaomi = settings.registerBluetoothRemote(identifier: UUID())
        settings.updateRemoteProfileModel(xiaomi, model: .rc003)
        settings.bindHIDFingerprint("settings-component-entry-xiaomi", to: xiaomi)
        remoteSystemDeviceNames = [
            xiaomi: settings.applicationLanguage == .english ? "Living Room Remote" : "客厅遥控器",
        ]
        remoteBatteryLevels = [xiaomi: 81]
        remotePowerStates = [xiaomi: .onBattery]
        connectedRemoteProfileIDs = []
        screenshotSiriComponentInstalled = state == "installed"
        settings.siriRemoteEnabled = false
        settings.selectRemoteProfile(xiaomi)
        isConnected = false
        settings.selectedAudioDeviceUID = "screenshot-output"
        audioDevices = [AudioDeviceInfo(id: 0, uid: "screenshot-output", name: "SayAll")]
        audioStatus = LocalizedMessage("audio.output.current_format", arguments: ["SayAll"])
        connectionStatus = LocalizedMessage("connection.history.empty")
        voiceShortcutStatus = LocalizedMessage("connection.history.voice_key_ready")
        isAudioOutputReady = true
    }

    func configureSettingsScreenshotDefaults() {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil else { return }
        screenshotSiriComponentInstalled = true
    }

    /// 设置页连接等待态截图夹具：只写入展示状态，不启动监听或生成真实邀请码。
    func configurePhoneRemoteConnectionForSettingsScreenshot() {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil else { return }
        screenshotForcesPhoneRemoteConnectionWaiting = true
        isPhoneRemoteConnectionEnabled = true
        isPhoneRemoteConnected = false
        phoneRemoteState = .idle
        phoneRemoteInvitation = PhoneRemoteInvitation(
            listenerID: "screenshot-listener",
            invitationID: "screenshot-invitation",
            token: "screenshot-token",
            hosts: ["192.0.2.10"],
            port: 5050,
            expiresAt: Date(timeIntervalSince1970: 4_102_444_800)
        )
    }

    func isRemoteConnected(_ profileID: UUID) -> Bool {
        connectedRemoteProfileIDs.contains(profileID)
    }

    private func requestPhoneApproval(
        deviceName: String,
        pairingCode: String,
        identityFingerprint: String?,
        generation: UInt64,
        completion: @escaping (Bool) -> Void
    ) {
        DispatchQueue.main.async {
            guard self.nearbyRemoteLifecycle.acceptsEvents(generation: generation),
                  self.membershipFeature.canStartCompanionConnection else {
                completion(false)
                return
            }
            guard self.isPhoneRemoteConnectionEnabled else {
                completion(false)
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            let localization = LocalizationStore(settings: self.settings)
            let alert = NSAlert()
            alert.messageText = LocalizedMessage(
                "connection.approval.title", arguments: [deviceName]
            ).text(using: localization)
            alert.icon = NSApp.applicationIconImage
            if Self.isAppleWatchDeviceName(deviceName) {
                alert.informativeText = localization.text("connection.approval.watch_body")
            } else {
                alert.informativeText = localization.text("connection.approval.phone_body")
            }
            let codeLabel = NSTextField(labelWithString: pairingCode.map(String.init).joined(separator: " "))
            codeLabel.frame = NSRect(x: 0, y: 0, width: 300, height: 44)
            codeLabel.alignment = .center
            codeLabel.font = .monospacedDigitSystemFont(ofSize: 30, weight: .bold)
            codeLabel.textColor = .controlAccentColor
            codeLabel.setAccessibilityLabel(LocalizedMessage(
                "connection.approval.code_accessibility", arguments: [pairingCode]
            ).text(using: localization))
            alert.accessoryView = codeLabel
            alert.addButton(withTitle: localization.text("connection.approval.allow"))
            alert.addButton(withTitle: localization.text("connection.approval.deny"))
            alert.addButton(withTitle: localization.text("connection.phone.cancel_waiting"))
            self.phoneApprovalAlert = alert
            let response = alert.runModal()
            guard self.phoneApprovalAlert === alert,
                  self.nearbyRemoteLifecycle.acceptsEvents(generation: generation) else {
                completion(false)
                return
            }
            self.phoneApprovalAlert = nil
            if response == .alertThirdButtonReturn {
                completion(false)
                self.disablePhoneRemoteConnection()
                return
            }
            let allowed = response == .alertFirstButtonReturn
            if allowed, let identityFingerprint {
                self.settings.trustPhoneIdentity(identityFingerprint)
            }
            completion(allowed)
        }
    }

    private func cancelPhoneApproval() {
        guard let alert = phoneApprovalAlert else { return }
        phoneApprovalAlert = nil
        NSApp.abortModal()
        alert.window.orderOut(nil)
    }

    private func requestWebApproval(
        deviceName: String,
        pairingCode: String,
        completion: @escaping (Bool) -> Void
    ) {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let localization = LocalizationStore(settings: self.settings)
            let alert = NSAlert()
            alert.messageText = LocalizedMessage(
                "connection.approval.web_title", arguments: [deviceName]
            ).text(using: localization)
            alert.informativeText = localization.text("connection.approval.web_body")
            alert.icon = NSApp.applicationIconImage
            let codeLabel = NSTextField(
                labelWithString: pairingCode.map(String.init).joined(separator: " ")
            )
            codeLabel.frame = NSRect(x: 0, y: 0, width: 300, height: 44)
            codeLabel.alignment = .center
            codeLabel.font = .monospacedDigitSystemFont(ofSize: 30, weight: .bold)
            codeLabel.textColor = .controlAccentColor
            codeLabel.setAccessibilityLabel(LocalizedMessage(
                "connection.approval.code_accessibility", arguments: [pairingCode]
            ).text(using: localization))
            alert.accessoryView = codeLabel
            alert.addButton(withTitle: localization.text("connection.approval.allow"))
            alert.addButton(withTitle: localization.text("connection.approval.deny"))
            self.webApprovalAlert = alert
            let allowed = alert.runModal() == .alertFirstButtonReturn
            guard self.webApprovalAlert === alert else {
                completion(false)
                return
            }
            self.webApprovalAlert = nil
            completion(allowed)
        }
    }

    private func cancelWebApproval() {
        DispatchQueue.main.async {
            guard let alert = self.webApprovalAlert else { return }
            self.webApprovalAlert = nil
            NSApp.abortModal()
            alert.window.orderOut(nil)
        }
    }

    nonisolated static func appRemoteButton(rawValue: String) -> RemoteButton? {
        RemoteButton(rawValue: rawValue)
    }

    nonisolated static func appRemoteButtonPhase(rawValue: String) -> RemoteButtonPhase? {
        RemoteButtonPhase(rawValue: rawValue)
    }

    nonisolated static func isAppleWatchDeviceName(_ deviceName: String) -> Bool {
        deviceName.range(of: "watch", options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    private func performPhoneCommand(
        _ button: RemoteButton,
        source: UsageEventSource,
        phraseSource: String? = nil
    ) -> Bool {
        guard source != .nearbyPhone || membershipFeature.canStartCompanionConnection else {
            disablePhoneRemoteConnection()
            return false
        }
        if OnboardingControlValidationPolicy.suppressConfiguredActions(
            at: settings.onboardingStep,
            source: settings.onboardingControlSource
        ) {
            AppLogger.shared.write(
                "ONBOARDING CONTROLS button=\(button.rawValue) source=\(source.rawValue) action=suppressed"
            )
            return true
        }
        if !macroFeature.isEditorActive,
           membershipFeature.claimsRemoteMode(
               button: button.rawValue,
               source: phraseSource ?? "mobile:\(source.rawValue)"
           ) {
            _ = membershipFeature.handleRemoteMode(
                button: button.rawValue,
                phase: "press",
                source: phraseSource ?? "mobile:\(source.rawValue)"
            )
            _ = membershipFeature.handleRemoteMode(
                button: button.rawValue,
                phase: "release",
                source: phraseSource ?? "mobile:\(source.rawValue)"
            )
            return true
        }
        if !macroFeature.isEditorActive,
           membershipFeature.claimsCommonPhrase(button: button.rawValue, source: phraseSource ?? "mobile:\(source.rawValue)") {
            mousePointerMotion.stopAll(reason: "common_phrases")
            _ = membershipFeature.handleCommonPhrase(button: button.rawValue, phase: "press", source: phraseSource ?? "mobile:\(source.rawValue)")
            _ = membershipFeature.handleCommonPhrase(button: button.rawValue, phase: "release", source: phraseSource ?? "mobile:\(source.rawValue)")
            return true
        }
        return performMobileConfiguredAction(for: button, trigger: .singleClick, source: source, phraseSource: phraseSource)
    }

    private func observeMobileButton(_ button: RemoteButton, source: UsageEventSource) {
        lastMobileRemoteButtonObservation = MobileRemoteButtonObservation(
            source: source,
            button: button
        )
    }

    private func handleMobileButtonEvent(
        _ button: RemoteButton,
        phase: RemoteButtonPhase,
        source: UsageEventSource,
        phraseSource: String? = nil
    ) -> Bool {
        if phase == .press && source == .nearbyPhone && !membershipFeature.canStartCompanionConnection {
            disablePhoneRemoteConnection()
            return false
        }
        if OnboardingControlValidationPolicy.suppressConfiguredActions(
            at: settings.onboardingStep,
            source: settings.onboardingControlSource
        ) {
            if phase == .press {
                AppLogger.shared.write(
                    "ONBOARDING CONTROLS button=\(button.rawValue) source=\(source.rawValue) action=suppressed"
                )
            }
            return true
        }
        let profileID = settings.selectedRemoteProfileID
        let mobileSource = "mobile:\(source.rawValue)"
        if membershipFeature.handleRemoteMode(
            button: button.rawValue,
            phase: phase.rawValue,
            source: phraseSource ?? mobileSource
        ) {
            return true
        }
        let isSwitcherBinding = resolvedMobileConfiguredAction(
            for: button,
            trigger: .singleClick,
            profileID: profileID
        ).action == .appSwitcher
        if phase == .press && isSwitcherBinding {
            membershipFeature.closeRemoteModes(reason: "app_switcher")
            mousePointerMotion.stopAll(reason: "app_switcher")
        }
        if mobileAppSwitcher.handle(
            phase,
            button: button,
            isSwitcherBinding: isSwitcherBinding
        ) { return true }
        if macroFeature.isEditorActive {
            if phase == .press {
                macroFeature.noteButtonInteraction(button: button)
            }
            AppLogger.shared.write(
                "PHONE REMOTE button=\(button.rawValue) phase=\(phase.rawValue) " +
                    "path=binding_editor_capture"
            )
            return true
        }
        if membershipFeature.handleCommonPhrase(
            button: button.rawValue,
            phase: phase.rawValue,
            source: phraseSource ?? mobileSource
        ) {
            if phase == .press {
                mousePointerMotion.stopAll(reason: "common_phrases")
            }
            return true
        }
        handleConfiguredButtonInteraction(phase, button: button, profileID: profileID, source: mobileSource) { [weak self] trigger, configured in
            self?.performMobileConfiguredAction(
                for: button,
                trigger: trigger,
                source: source,
                phraseSource: phraseSource,
                captured: configured
            ) ?? false
        }
        return true
    }

    private func resetMobileButtonGestures(source: UsageEventSource, phraseSource: String? = nil) {
        membershipFeature.resetRemoteModes(source: phraseSource ?? "mobile:\(source.rawValue)")
        membershipFeature.resetCommonPhrases(source: phraseSource ?? "mobile:\(source.rawValue)")
        cancelConfiguredButtonInteractions(source: "mobile:\(source.rawValue)", reason: "button_events_reset")
        mobileAppSwitcher.cancel(reason: "button_events_reset")
    }

    private func resolvedMobileConfiguredAction(
        for button: RemoteButton,
        trigger: ButtonTrigger,
        profileID: UUID?
    ) -> ConfiguredButtonAction {
        if let binding = macroFeature.profileBinding(
            device: profileID,
            button: button,
            trigger: trigger
        ) {
            return binding
        }
        return settings.configuredAction(for: button, trigger: trigger, profileID: profileID)
    }

    private func performMobileConfiguredAction(
        for button: RemoteButton,
        trigger: ButtonTrigger,
        source: UsageEventSource,
        phraseSource: String? = nil,
        captured: ConfiguredButtonAction? = nil
    ) -> Bool {
        if MainActor.assumeIsolated({
            functionPanel.handle(button: button, trigger: trigger, source: "mobile")
        }) {
            return true
        }
        if captured?.action == .appSwitcher {
            cancelConfiguredButtonInteractions(
                source: "mobile:\(source.rawValue)",
                reason: "app_switcher_started"
            )
            membershipFeature.closeRemoteModes(reason: "app_switcher")
            mousePointerMotion.stopAll(reason: "app_switcher")
            let started = mobileAppSwitcher.start(button: button)
            if started {
                settings.recordButtonPress(control: .remoteButton(button), source: source)
            }
            AppLogger.shared.write(
                "PHONE REMOTE button=\(button.rawValue) trigger=\(trigger.rawValue) " +
                    "action=appSwitcher started=\(started)"
            )
            return started
        }
        if performButtonProfileBoundAction(
            profileID: settings.selectedRemoteProfileID,
            button: button,
            trigger: trigger,
            source: phraseSource ?? "mobile:\(source.rawValue)"
        ) {
            settings.recordButtonPress(control: .remoteButton(button), source: source)
            AppLogger.shared.write(
                "PHONE REMOTE button=\(button.rawValue) trigger=\(trigger.rawValue) action=private_feature"
            )
            return true
        }
        let configured = captured ?? settings.configuredAction(for: button, trigger: trigger)
        if configured.action.isAppInternal {
            let handled = performInternalAction(
                configured.action,
                source: phraseSource ?? "mobile:\(source.rawValue)",
                openingButton: button
            )
            if handled {
                settings.recordButtonPress(control: .remoteButton(button), source: source)
            }
            AppLogger.shared.write(
                "PHONE REMOTE button=\(button.rawValue) trigger=\(trigger.rawValue) " +
                    "action=\(configured.action.rawValue) handled=\(handled)"
            )
            return handled
        }
        guard requireAccessibilityForAction(configured) else {
            return false
        }
        guard performExternalConfiguredAction(
            configured,
            openingButton: button
        ) else {
            return false
        }
        settings.recordButtonPress(control: .remoteButton(button), source: source)
        AppLogger.shared.write(
            "PHONE REMOTE button=\(button.rawValue) trigger=\(trigger.rawValue) " +
                "action=\(configured.action.rawValue)"
        )
        return true
    }

    private func performButtonProfileBoundAction(
        profileID: UUID?,
        button: RemoteButton,
        trigger: ButtonTrigger,
        source: String = "host_action"
    ) -> Bool {
        let hasBinding = macroFeature.hasActiveBinding(
            profileID: profileID,
            button: button,
            trigger: trigger
        ) || macroFeature.hasProfileBinding(button: button, trigger: trigger)
        let handled = macroFeature.executeBoundAction(
            profileID: profileID,
            button: button,
            trigger: trigger,
            hostActionPerformer: { [weak self] payload in
                self?.performButtonProfileHostAction(
                    payload,
                    source: source,
                    openingButton: button
                ) ?? false
            },
            shortcutPerformer: { [weak self] keyCode, modifiers in
                self?.performButtonProfileShortcut(keyCode: keyCode, modifiers: modifiers) ?? false
            }, exactShortcutPerformer: { [weak self] keyCode, modifiers, flags in
                self?.performButtonProfileShortcut(keyCode: keyCode, modifiers: modifiers, deviceModifierFlags: flags) ?? false
            }
        )
        let bindingResult = hasBinding ? "configured" : "missing"
        #if SAYALL_UNIFIED_BUTTON_CONFIGURATION
        // 统一按键配置由正常动作路径执行方案绑定；这里的 false 只是旧入口未接管，
        // 不能记成执行失败。
        let executionResult = "delegated_to_unified"
        #else
        let executionResult = handled ? "handled" : "unhandled"
        #endif
        let sourceKind: String
        if source.hasPrefix("hid:") {
            sourceKind = "hid"
        } else if source.hasPrefix("mobile:") {
            sourceKind = "mobile"
        } else if source.hasPrefix("apple:") {
            sourceKind = "apple_remote"
        } else if source.hasPrefix("chromecast:") {
            sourceKind = "chromecast"
        } else {
            sourceKind = "host"
        }
        AppLogger.shared.write(
            "BUTTON PROFILE button=\(button.rawValue) trigger=\(trigger.rawValue) " +
                "binding=\(bindingResult) result=\(executionResult) source=\(sourceKind)"
        )
        return handled
    }

    func performButtonProfileHostAction(
        _ payload: Data,
        source: String,
        openingButton: RemoteButton? = nil
    ) -> Bool {
        guard !macroFeature.hasPendingPortableImport else { return false }
        guard let configured = try? JSONDecoder().decode(ConfiguredButtonAction.self, from: payload)
        else { return false }
        if configured.action.isAppInternal {
            return performInternalAction(
                configured.action,
                source: source,
                openingButton: openingButton
            )
        }
        guard requireAccessibilityForAction(configured) else { return false }
        return performExternalConfiguredAction(
            configured,
            openingButton: openingButton
        )
    }

    private func performButtonProfileShortcut(
        keyCode: UInt16,
        modifiers: [String], deviceModifierFlags: UInt64 = 0
    ) -> Bool {
        guard let shortcut = KeyboardInjector.recordedShortcut(
            keyCode: keyCode, modifiers: modifiers, deviceModifierFlags: deviceModifierFlags
        ) else { return false }
        let configured = ConfiguredButtonAction(action: .customShortcut, shortcut: shortcut)
        guard requireAccessibilityForAction(configured) else { return false }
        return performExternalConfiguredAction(configured)
    }

    /// 「按住执行」开始：把方向键真正按下去，由系统按键盘节奏重复，直到松键。
    private func beginHeldKeyExecution(_ configured: ConfiguredButtonAction) -> Bool {
        guard !macroFeature.hasPendingPortableImport,
              let key = configured.holdableKey,
              KeyboardInjector.isAccessibilityTrusted
        else { return false }
        return KeyboardHoldExecution.shared.begin(.init(key))
    }

    private func endHeldKeyExecution(reason: String) {
        KeyboardHoldExecution.shared.end(reason: reason)
    }

    @discardableResult
    func performExternalConfiguredAction(
        _ configured: ConfiguredButtonAction,
        openingButton: RemoteButton? = nil
    ) -> Bool {
        let configured = configured.normalizedForExecution
        guard configured.action != .disabled else { return true }
        if configured.action.isAppInternal {
            return performInternalAction(
                configured.action,
                openingButton: openingButton
            )
        }
        guard !configured.action.requiresAccessibilityForAction
                || KeyboardInjector.isAccessibilityTrusted else {
            return requireAccessibilityForAction(configured)
        }
        if configured.action.isPageScroll ||
            configured.action == .scrollUp ||
            configured.action == .scrollDown {
            mousePointerMotion.stopAll(reason: "scroll_action")
        }
        if configured.action == .lockScreen {
            membershipFeature.closeRemoteModes(reason: "lock_screen")
            mousePointerMotion.stopAll(reason: "lock_screen")
        }

        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        let strings = ActionFeedbackStrings(localization: localization)
        let actionID = configured.action.rawValue
        let actionName = actionFeedbackName(for: configured, localization: localization)
        let stepCount = actionFeedbackStepCount(for: configured)
        let presentsSuccess = settings.showActionFeedback
            && settings.showActionSuccessFeedback
            && configured.showsActionSuccessFeedback
        let presentsFailure = settings.showActionFeedback
        let handlers = actionFeedbackHandlers(for: configured)
        let operationID = UUID().uuidString
        let startedUptime = ProcessInfo.processInfo.systemUptime
        let completionGate = ActionFeedbackCompletionGate()

        func elapsedMilliseconds() -> Int {
            max(0, Int((ProcessInfo.processInfo.systemUptime - startedUptime) * 1_000))
        }

        func report(_ result: ActionFeedbackResult) {
            guard completionGate.take() else { return }
            let event = ActionFeedbackEvent(
                operationID: operationID,
                actionID: actionID,
                actionName: actionName,
                result: result,
                elapsedMilliseconds: elapsedMilliseconds(),
                stepCount: stepCount,
                presentsSuccess: presentsSuccess,
                presentsFailure: presentsFailure
            )
            Task { @MainActor in
                ActionFeedbackCenter.shared.record(
                    event,
                    strings: strings,
                    handlers: handlers
                )
            }
        }

        func reportFailure(_ kind: ActionFeedbackFailureKind) {
            report(.failure(kind))
        }

        guard !macroFeature.hasPendingPortableImport else {
            reportFailure(.configurationUnavailable)
            return false
        }

#if SAYALL_MACRO_LEARNED_FOCUS && canImport(SayAllMacroRemoteMic)
        if configured.action == .focusInput,
           Thread.isMainThread,
           let bundleIdentifier = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
           MainActor.assumeIsolated({
               macroFeature.focusLearnedTarget(bundleIdentifier: bundleIdentifier)
           }) {
            report(.success)
            return true
        }
#endif

        if configured.action == .combinationAction {
            if macroFeature.hasLoadedMacroLibrary,
               !macroFeature.hasMacro(id: configured.macroID) {
                reportFailure(.configurationUnavailable)
                return false
            }
            pendingMacroFeedback = PendingMacroFeedback(
                actionID: actionID,
                actionName: actionName,
                stepCount: stepCount,
                configured: configured,
                strings: strings
            )
            let accepted = macroFeature.executeMacro(id: configured.macroID)
            guard accepted else {
                pendingMacroFeedback = nil
                reportFailure(.notStarted)
                return false
            }
            return true
        }

        if configured.action.presetApplication != nil,
           actionFeedbackApplicationURL(for: configured) == nil {
            reportFailure(.targetMissing)
            return false
        }

        let applicationProfile = settings.customApplicationProfile(
            id: configured.applicationProfileID
        )
        var customApplicationFocusAllowed = true
        if configured.action == .openCustomApplication {
            let requiresVerification = applicationProfile.map {
                settings.portableApplicationRequiresVerification($0)
            } ?? false
            let applicationURL = applicationProfile.flatMap {
                customApplicationURLResolver($0.bundleIdentifier)
            }
            switch CustomApplicationLaunchPlan.resolve(
                profile: applicationProfile,
                requiresVerification: requiresVerification,
                applicationURL: applicationURL
            ) {
            case .unavailable:
                AppLogger.shared.write(
                    "BUTTON ACTION action=openCustomApplication phase=failed " +
                        "result=unavailable reason=profile_or_application_missing"
                )
                reportFailure(
                    applicationProfile == nil ? .configurationUnavailable : .targetMissing
                )
                return false
            case .open(let focusAllowed):
                customApplicationFocusAllowed = focusAllowed
                if !focusAllowed {
                    AppLogger.shared.write(
                        "BUTTON ACTION action=openCustomApplication phase=requested " +
                            "result=dispatched focus=skipped reason=verification_pending"
                    )
                }
            }
        }
        if configured.action == .toggleDarkMode {
            appearanceToggle(operationID) { outcome in
                switch outcome {
                case .toggled:
                    report(.success)
                case .permissionDenied:
                    reportFailure(.automationPermissionDenied)
                case .timedOut, .failed:
                    // 命令超时为 60 秒（含首次授权等待），不复用 10 秒的聚焦超时文案。
                    reportFailure(.executionFailed)
                }
            }
            return true
        }
        let requestID = settings.voiceFnTapModeEnabled
            ? VoiceInputDestinationIntent.resolve(
                configured: configured,
                applicationProfile: applicationProfile
            ).map { voiceInputDestinationCoordinator.beginTargetSwitch(intent: $0) }
            : nil
        let handled = externalActionSender(
            configured.action,
            configured.shortcut,
            configured.mouseMoveDistance,
            applicationProfile,
            customApplicationFocusAllowed
        ) { success in
            if success, configured.action.isMouseMove {
                self.mousePointerMotion.recordSuccessfulMove()
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.isMouseModeActive else { return }
                    self.mouseCursorIndicator.show()
                }
            }
            report(
                success
                    ? .success
                    : self.actionFeedbackFailure(
                        for: configured,
                        elapsedMilliseconds: elapsedMilliseconds()
                    )
            )
        }
        guard handled else {
            report(actionFeedbackFailure(
                for: configured,
                elapsedMilliseconds: elapsedMilliseconds()
            ))
            if let requestID {
                voiceInputDestinationCoordinator.cancel(
                    requestID: requestID,
                    reason: .actionFailed
                )
            }
            return false
        }
        return true
    }

    private func actionFeedbackName(
        for configured: ConfiguredButtonAction,
        localization: LocalizationStore
    ) -> String {
        switch configured.action {
        case .combinationAction:
            return macroFeature.macroName(id: configured.macroID)
                ?? localization.text("action.combination_action")
        case .customShortcut:
            return localization.text("action.custom_shortcut")
        case .openCustomApplication:
            guard let profile = settings.customApplicationProfile(
                id: configured.applicationProfileID
            ) else {
                return localization.text("custom_application.not_configured")
            }
            return String(
                format: localization.text("action_feedback.open_application_name"),
                locale: localization.locale,
                arguments: [profile.displayName]
            )
        default:
            return configured.action.displayName(using: localization)
        }
    }

    private func actionFeedbackStepCount(for configured: ConfiguredButtonAction) -> Int? {
        guard configured.action == .combinationAction else { return nil }
        return macroFeature.macroStepCount(id: configured.macroID)
    }

    private func actionFeedbackApplicationURL(
        for configured: ConfiguredButtonAction
    ) -> URL? {
        if let preset = configured.action.presetApplication {
            if preset == .remoteMic { return Bundle.main.bundleURL }
            return NSWorkspace.shared.urlForApplication(
                withBundleIdentifier: preset.bundleIdentifier
            )
        }
        guard configured.action == .openCustomApplication,
              let profile = settings.customApplicationProfile(
                  id: configured.applicationProfileID
              )
        else { return nil }
        return customApplicationURLResolver(profile.bundleIdentifier)
    }

    private func actionFeedbackHandlers(
        for configured: ConfiguredButtonAction
    ) -> ActionFeedbackActionHandlers {
        var handlers = ActionFeedbackActionHandlers()
        handlers.retry = { [weak self] in
            self?.performExternalConfiguredAction(configured)
        }
        if let url = actionFeedbackApplicationURL(for: configured) {
            handlers.openApplication = {
                if !NSWorkspace.shared.open(url) {
                    AppLogger.shared.write(
                        "ACTION FEEDBACK phase=open_application result=failed " +
                            "action_id=\(configured.action.rawValue)"
                    )
                }
            }
        }
        return handlers
    }

    private func actionFeedbackFailure(
        for configured: ConfiguredButtonAction,
        elapsedMilliseconds: Int
    ) -> ActionFeedbackResult {
        if configured.action == .focusInput, elapsedMilliseconds >= 9_000 {
            return .timedOut
        }
        switch configured.action {
        case .customShortcut:
            return .failure(.shortcutNotDelivered)
        case .openCustomApplication:
            return .failure(.targetUnavailable)
        case .focusInput:
            return .failure(.executionFailed)
        case .pageUp, .pageDown, .pageUpHalf, .pageDownHalf,
             .scrollToTop, .scrollToBottom:
            return .failure(.executionFailed)
        case .appSwitcher:
            return .failure(.executionFailed)
        case .toggleDarkMode:
            return .failure(.executionFailed)
        default:
            if configured.action.presetApplication != nil {
                return .failure(.targetUnavailable)
            }
            return .failure(.shortcutNotDelivered)
        }
    }

    private func requireAccessibilityForAction(
        _ configured: ConfiguredButtonAction
    ) -> Bool {
        guard !KeyboardInjector.isAccessibilityTrusted else { return true }
        _ = KeyboardInjector.requestAccessibilityAccess()
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        let strings = ActionFeedbackStrings(localization: localization)
        let event = ActionFeedbackEvent(
            operationID: UUID().uuidString,
            actionID: configured.action.rawValue,
            actionName: actionFeedbackName(for: configured, localization: localization),
            result: .failure(.permissionDenied),
            elapsedMilliseconds: 0,
            presentsSuccess: false,
            presentsFailure: settings.showActionFeedback
        )
        let handlers = actionFeedbackHandlers(for: configured)
        Task { @MainActor in
            ActionFeedbackCenter.shared.record(
                event,
                strings: strings,
                handlers: handlers
            )
        }
        return false
    }

    private func handleMacroFeedbackEvent(
        operationID: String,
        phase: String,
        terminal: String,
        elapsedMilliseconds: Int
    ) {
        if phase == "submitted", terminal == "accepted" {
            if let pending = pendingMacroFeedback {
                macroFeedbackByOperation[operationID] = pending
                pendingMacroFeedback = nil
            }
            return
        }
        guard phase == "completed",
              let pending = macroFeedbackByOperation.removeValue(forKey: operationID)
        else { return }
        let event = ActionFeedbackEvent(
            operationID: operationID,
            actionID: pending.actionID,
            actionName: pending.actionName,
            result: ActionFeedbackMacroClassifier.result(forTerminal: terminal),
            elapsedMilliseconds: elapsedMilliseconds,
            stepCount: pending.stepCount,
            presentsSuccess: settings.showActionFeedback
                && settings.showActionSuccessFeedback
                && pending.configured.showsActionSuccessFeedback,
            presentsFailure: settings.showActionFeedback
        )
        let handlers = actionFeedbackHandlers(for: pending.configured)
        Task { @MainActor in
            ActionFeedbackCenter.shared.record(
                event,
                strings: pending.strings,
                handlers: handlers
            )
        }
    }

    private func handleVoiceInputDestinationState(_ state: VoiceInputDestinationState) {
        guard settings.voiceFnTapModeEnabled else { return }
        switch state {
        case .waiting:
            voiceShortcutStatus = LocalizedMessage("voice_button.status.waiting_for_input")
        case .ready:
            voiceShortcutStatus = LocalizedMessage("voice_button.status.input_ready")
        case .cancelled:
            voiceShortcutStatus = LocalizedMessage("voice_button.status.input_unavailable")
        }
    }

    private func handleVoiceTargetInterruption(
        _ interruption: VoiceTargetActivityInterruption
    ) {
        guard let source = activeMobileVoiceSource, source != .macMicrophone else { return }
        let detail = "Mac 的语音输入目标已结束，请重新开始"
        AppLogger.shared.write(
            "MOBILE VOICE target_interrupted source=\(source.logName) " +
                "reason=\(interruption.rawValue)"
        )
        switch source {
        case .macMicrophone: break
        case .web:
            webRemoteClient.notifyVoiceEnded(detail: detail)
        case .nearbyPhone, .nearbyWatch:
            // Watch can use the BLE server or the nearby TCP server. Notify both
            // remote endpoints. Only the active endpoint has a voice session.
            phoneRemoteServer.notifyVoiceEnded(detail: detail)
            watchBluetoothServer.notifyVoiceEnded(detail: detail)
        }
        stopPhoneVoice(source: source, reason: "target_\(interruption.rawValue)")
    }

    private static func remoteButton(for direction: MouseMoveDirection) -> RemoteButton? {
        switch direction {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        }
    }

    private static func commonPhraseHIDSource(_ profileID: UUID?) -> String {
        "hid:\(profileID?.uuidString ?? "unassigned")"
    }

    private func cancelPendingCommonPhraseButtonActions() {
        membershipFeature.closeRemoteModes(reason: "common_phrases_opened")
        cancelConfiguredButtonInteractions(reason: "common_phrases_opened")
        mobileAppSwitcher.cancel(reason: "common_phrases_opened")
        hidMonitors.values.forEach { $0.cancelPendingButtonActions() }
        discoveryHIDMonitor?.cancelPendingButtonActions()
        appleRemoteDoubleClickTimers.values.forEach { $0.cancel() }
        appleRemoteDoubleClickTimers.removeAll()
        appleRemoteLongPressTimers.values.forEach { $0.cancel() }
        appleRemoteLongPressTimers.removeAll()
        appleRemoteGestureRecognizers.removeAll()
        appleRemoteRepeatTimers.values.forEach { $0.cancel() }
        appleRemoteRepeatTimers.removeAll()
        chromecastDoubleClickTimers.values.forEach { $0.cancel() }
        chromecastDoubleClickTimers.removeAll()
        chromecastLongPressTimers.values.forEach { $0.cancel() }
        chromecastLongPressTimers.removeAll()
        chromecastButtonGestureRecognizer.reset()
        chromecastAppSwitcher.cancel(reason: "common_phrases_opened")
        if appleRemoteAppSwitcherSession.isActive {
            finishAppleRemoteAppSwitcher(reason: "common_phrases_opened", confirmed: false)
        }
    }

    @MainActor
    func presentTwoKeyClickTutorial() {
        membershipFeature.closeRemoteModes(reason: "two_key_click_tutorial")
        twoKeyClickGuide.present(purpose: .tutorial)
    }

    @discardableResult
    private func performInternalAction(
        _ action: ButtonAction,
        source: String = "host_action",
        openingButton: RemoteButton? = nil
    ) -> Bool {
        if action == .openCommonPhrases {
            cancelPendingCommonPhraseButtonActions()
            MainActor.assumeIsolated {
                functionPanel.close(reason: "common_phrases_opened")
            }
            return membershipFeature.openCommonPhrases(source: source)
        }
        if action == .mouseMode || action == .clickMode {
            cancelPendingCommonPhraseButtonActions()
            MainActor.assumeIsolated {
                functionPanel.close(reason: "remote_mode_opened")
            }
            membershipFeature.closeCommonPhrases(reason: "remote_mode_opened")
            if action == .clickMode {
                let showsFirstRunGuide = MainActor.assumeIsolated {
                    membershipFeature.canUseClickMode && settings.shouldShowTwoKeyClickFirstRunGuide
                }
                if showsFirstRunGuide {
                    MainActor.assumeIsolated {
                        twoKeyClickGuide.present(purpose: .firstRun) { [weak self] in
                            guard let self else { return }
                            _ = self.membershipFeature.openClickMode(
                                source: source,
                                openingButton: nil,
                                rememberOpeningRelease: false
                            )
                        }
                    }
                    return true
                }
                return membershipFeature.openClickMode(
                    source: source,
                    openingButton: openingButton?.rawValue
                )
            }
            return membershipFeature.openMouseMode(
                source: source,
                openingButton: openingButton?.rawValue
            )
        }
        if action == .openFunctionPanel {
            return MainActor.assumeIsolated {
                openFunctionPanel(source: source, openingButton: openingButton)
            }
        }
        guard action == .toggleLongRecording else { return false }
        guard action.isEnabled(
            experimentalContinuousRecordingEnabled: settings.experimentalContinuousRecordingEnabled
        ) else {
            AppLogger.shared.write("LONG RECORDING ignored feature_enabled=false")
            return false
        }
        return toggleLongRecording()
    }

    @MainActor
    private func openFunctionPanel(source: String, openingButton: RemoteButton?) -> Bool {
        let sourceKind = functionPanelLogSource(source)
        guard !isStreaming,
              !bluetoothVoiceActive,
              activeMobileVoiceSource == nil,
              !longRecordingRequested else {
            AppLogger.shared.write(
                "FUNCTION PANEL ignored reason=voice_active source=\(sourceKind)"
            )
            return false
        }
        membershipFeature.closeCommonPhrases(reason: "function_panel_open")
        membershipFeature.closeRemoteModes(reason: "function_panel_open")
        let localization = LocalizationStore(settings: settings)
        let macros = functionPanelMacros()
        let text = functionPanelText(localization: localization)
        let availability = functionPanelAvailability()
        let items = FunctionPanelCatalog.items(
            macros: macros,
            text: text,
            availability: availability
        )
        functionPanel.present(
            items: items,
            emptyText: localization.text("function_panel.empty"),
            panelTitle: localization.text("function_panel.title"),
            openButton: openingButton,
            execute: { [weak self] item in
                self?.executeFunctionPanelItem(item) ?? false
            },
            showUnavailable: { [weak self] reason in
                self?.showFunctionPanelUnavailable(reason)
            }
        )
        AppLogger.shared.write(
            "FUNCTION PANEL phase=present source=\(sourceKind) items=\(items.count)"
        )
        return true
    }

    private func functionPanelLogSource(_ source: String) -> String {
        guard let separator = source.firstIndex(of: ":") else { return source }
        return String(source[..<separator])
    }

    @MainActor
    private func functionPanelMacros() -> [FunctionPanelMacro] {
        macroFeature.libraryActions.map {
            FunctionPanelMacro(id: $0.id, name: $0.name, stepCount: $0.stepCount)
        }
    }

    @MainActor
    private func functionPanelText(localization: LocalizationStore) -> FunctionPanelText {
        FunctionPanelText(
            actionTitle: { action in
                action == .openCommonPhrases
                    ? localization.text("common_phrases.title")
                    : action.displayName(using: localization)
            },
            macroTitle: { $0 },
            configuredTitle: { configured in
                switch configured.action {
                case .combinationAction:
                    if let id = configured.macroID,
                       let macro = self.macroFeature.libraryActions.first(where: { $0.id == id }) {
                        return macro.name
                    }
                    return localization.text("button_mapping.action_group.combinations")
                case .openCommonPhrases:
                    return localization.text("common_phrases.title")
                case .openCustomApplication:
                    return self.settings.customApplicationProfile(
                        id: configured.applicationProfileID
                    )?.displayName ?? configured.action.displayName(using: localization)
                default:
                    return configured.action.displayName(using: localization)
                }
            },
            categoryTitle: { localization.text($0.localizationKey) },
            combinationTitle: localization.text("button_mapping.action_group.combinations"),
            commonPhrasesTitle: localization.text("common_phrases.title"),
            macroStepCount: {
                String(format: localization.text("button_mapping.macro_step_count"), $0)
            },
            reasonText: { localization.text($0) }
        )
    }

    @MainActor
    private func functionPanelAvailability() -> FunctionPanelAvailability {
        FunctionPanelAvailability(
            accessibilityTrusted: KeyboardInjector.isAccessibilityTrusted,
            membershipAvailable: membershipFeature.canUseCommonPhrases,
            remoteModesVisible: membershipFeature.supportsRemoteModes,
            clickModeAvailable: membershipFeature.canUseClickMode,
            experimentalRecordingEnabled: settings.experimentalContinuousRecordingEnabled,
            installedBundleIdentifiers: PresetApplication.installedBundleIdentifiers,
            customApplicationExists: {
                self.settings.customApplicationProfile(id: $0) != nil
            },
            customApplicationInstalled: { id in
                guard let profile = self.settings.customApplicationProfile(id: id) else {
                    return false
                }
                return self.customApplicationURLResolver(profile.bundleIdentifier) != nil
            },
            macroAvailable: { id in
                self.macroFeature.libraryActions.contains(where: { $0.id == id })
            },
            macroFeatureVisible: macroFeature.isFeatureVisible
        )
    }

    /// The settings sheet and the running panel share one catalog so a function
    /// cannot be favoritable in settings and missing from the panel.
    @MainActor
    func functionPanelFavoriteSections() -> [FunctionPanelCatalogSection] {
        let localization = LocalizationStore(settings: settings)
        return FunctionPanelCatalog.favoriteSections(
            macros: functionPanelMacros(),
            text: functionPanelText(localization: localization),
            availability: functionPanelAvailability()
        )
    }

    @MainActor
    func saveFunctionPanelFavoriteIDs(_ ids: Set<String>) {
        let ordered = FunctionPanelCatalog.orderedFavoriteIDs(
            from: ids,
            sections: functionPanelFavoriteSections()
        )
        guard ordered != settings.functionPanelFavoriteIDs else { return }
        settings.functionPanelFavoriteIDs = ordered
        AppLogger.shared.write(
            "FUNCTION PANEL FAVORITES phase=saved count=\(ordered.count)"
        )
    }

    @MainActor
    private func executeFunctionPanelItem(_ item: FunctionPanelItem) -> Bool {
        let configured = item.configuredAction
        if configured.action.isAppInternal {
            return performInternalAction(configured.action, source: "function_panel")
        }
        return performExternalConfiguredAction(configured)
    }

    @MainActor
    private func showFunctionPanelUnavailable(_ reason: String) {
        let localization = LocalizationStore(settings: settings)
        NoticeCenter.shared.show(Notice(
            tier: .warning,
            title: localization.text("function_panel.unavailable.title"),
            text: reason,
            dismissal: .automatic(2.5),
            position: .bottom
        ))
    }

    private func toggleLongRecording() -> Bool {
        if longRecordingRequested {
            stopLongRecording(reason: "button_toggle")
            return true
        }
        guard isConnected,
              !bluetoothVoiceActive,
              activeMobileVoiceSource == nil
        else {
            AppLogger.shared.write(
                "LONG RECORDING rejected connected=\(isConnected) audio_ready=\(isAudioOutputReady) " +
                    "bluetooth_voice=\(bluetoothVoiceActive) mobile_voice=\(activeMobileVoiceSource != nil)"
            )
            return false
        }
        if !audioOutput.isReadyForTestTone {
            ensureVirtualAudioOutputReady(reason: "long_recording_start") { [weak self] ready in
                guard let self else { return }
                if ready {
                    _ = self.toggleLongRecording()
                } else {
                    AppLogger.shared.write(
                        "LONG RECORDING rejected connected=true audio_ready=false " +
                            "bluetooth_voice=false mobile_voice=false"
                    )
                }
            }
            return true
        }

        longRecordingGeneration &+= 1
        let generation = longRecordingGeneration
        longRecordingRequested = true
        guard let selectedBluetoothBridge,
              selectedBluetoothBridge.requestMicrophoneOpen()
        else {
            finishLongRecording(reason: "open_rejected")
            return false
        }
        scheduleLongRecordingOpenTimeout(generation: generation)
        AppLogger.shared.write("LONG RECORDING opening generation=\(generation)")
        return true
    }

    private func scheduleLongRecordingOpenTimeout(generation: UInt64) {
        longRecordingOpenTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + Self.longRecordingOpenTimeout)
        timer.setEventHandler { [weak self] in
            guard let self,
                  self.longRecordingRequested,
                  self.longRecordingGeneration == generation,
                  !self.bluetoothVoiceActive
            else { return }
            self.stopLongRecording(reason: "open_timeout")
        }
        longRecordingOpenTimer = timer
        timer.resume()
    }

    private func stopLongRecording(reason: String) {
        guard longRecordingRequested else { return }
        longRecordingRequested = false
        longRecordingGeneration &+= 1
        cancelLongRecordingTimers()
        let closeWritten = selectedBluetoothBridge?.requestMicrophoneClose() ?? false
        if bluetoothVoiceActive {
            scheduleLongRecordingCloseTimeout(generation: longRecordingGeneration)
        }
        AppLogger.shared.write(
            "LONG RECORDING stopping reason=\(reason) close_written=\(closeWritten)"
        )
    }

    private func scheduleLongRecordingCloseTimeout(generation: UInt64) {
        longRecordingCloseTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + Self.longRecordingCloseTimeout)
        timer.setEventHandler { [weak self] in
            guard let self,
                  self.longRecordingGeneration == generation,
                  !self.longRecordingRequested,
                  self.bluetoothVoiceActive
            else { return }
            self.longRecordingCloseTimer = nil
            AppLogger.shared.write("LONG RECORDING close_timeout reconnecting=true")
            self.selectedBluetoothBridge?.reconnectNow()
        }
        longRecordingCloseTimer = timer
        timer.resume()
    }

    private func finishLongRecording(reason: String) {
        longRecordingRequested = false
        longRecordingGeneration &+= 1
        cancelLongRecordingTimers()
        AppLogger.shared.write("LONG RECORDING finished reason=\(reason)")
    }

    private func cancelLongRecordingTimers() {
        longRecordingOpenTimer?.cancel()
        longRecordingOpenTimer = nil
        longRecordingCloseTimer?.cancel()
        longRecordingCloseTimer = nil
    }

    private func startPhoneVoice(source: MobileVoiceSource) -> RemoteVoiceStartResult {
        mobileVoiceOperationCounter &+= 1
        let operationID = "mobile_voice_\(mobileVoiceOperationCounter)"
        guard activeMobileVoiceSource == nil else {
            AppLogger.shared.write(
                "MOBILE VOICE start_rejected operation_id=\(operationID) reason=busy " +
                    "requested=\(source.logName) active=\(activeMobileVoiceSource?.logName ?? "none")"
            )
            recordPublicDiagnosticEvent(
                operationID: operationID,
                component: "voice",
                action: "session",
                phase: "rejected",
                result: "busy",
                reason: "busy",
                source: source.logName
            )
            return .busy
        }
        cancelVirtualAudioReleaseIfPending(trigger: "mobile_voice_start_\(source.logName)")
        let useFnTap = source != .macMicrophone &&
            settings.voiceFnTapModeEnabled &&
            settings.voiceKeyMode == .function
        if useFnTap,
           bluetoothVoiceActive ||
           activeBluetoothVoiceDeviceIdentifier != nil ||
           pendingBluetoothVoiceStartIdentifier != nil ||
           bluetoothVoiceStartupQueueOwner != nil ||
           voiceFnTapSession.phase != .idle {
            AppLogger.shared.write(
                "MOBILE VOICE start_rejected operation_id=\(operationID) reason=busy " +
                    "requested=\(source.logName) active=bluetooth_fn_tap"
            )
            recordPublicDiagnosticEvent(
                operationID: operationID,
                component: "voice",
                action: "session",
                phase: "rejected",
                result: "busy",
                reason: "busy",
                source: source.logName
            )
            return .busy
        }
        let accessibilityDenied = useFnTap && !KeyboardInjector.isAccessibilityTrusted
        let keyStarted = accessibilityDenied
            ? false
            : mobileVoiceInputSession.start(source: source, useFnTap: useFnTap)
        guard keyStarted else {
            AppLogger.shared.write(
                "MOBILE VOICE start_rejected operation_id=\(operationID) " +
                    "reason=\(accessibilityDenied ? "accessibility_denied" : "function_key") " +
                    "requested=\(source.logName)"
            )
            recordPublicDiagnosticEvent(
                operationID: operationID,
                component: "voice",
                action: "session",
                phase: "failed",
                result: "failed",
                reason: "voice_key_press_failed",
                source: source.logName
            )
            releaseVirtualAudioOutputIfUnused(reason: "mobile_voice_function_key_failed")
            return .unavailable
        }
        resetCurrentVoiceSampleReceipt()
        mobileVoiceLifecycle.markStarted(source)
        mobileVoiceAudioBatchCount = 0
        mobileVoiceAudioReceivedBatchCount = 0
        mobileVoiceAudioEnqueuedSampleCount = 0
        mobileVoiceAudioEnqueueFailureCount = 0
        mobileVoiceAudioSourceMismatchCount = 0
        mobileVoiceAudioSignalMetrics = WatchBluetoothAudioSignalMetrics()
        loggedMobileVoiceAudioFirstBatch = false
        beginVoiceSessionIfNeeded()
        activeMobileVoiceOperationID = operationID
        activeMobileVoiceStartedAt = Date()
        scheduleMobileVoiceNoAudioRecoveryIfNeeded(source: source)
        recordPublicDiagnosticEvent(
            operationID: operationID,
            component: "voice",
            action: "session",
            phase: "started",
            result: "accepted",
            reason: "voice_start",
            source: source.logName
        )
        let triggerMode = source == .macMicrophone ? "none" : (useFnTap ? "fn_tap" : "hold")
        AppLogger.shared.write(
            "MOBILE VOICE started source=\(source.logName) trigger=\(triggerMode) " +
                "operation_id=\(operationID)"
        )
        return .started
    }

    private func requestPhoneVoiceStart(
        source: MobileVoiceSource,
        completion: @escaping (RemoteVoiceStartResult) -> Void
    ) {
        guard (source == .web || source == .macMicrophone) || membershipFeature.canStartCompanionConnection else {
            disablePhoneRemoteConnection()
            completion(.unavailable)
            return
        }
        guard source == .macMicrophone || !macMicrophoneState.isActive else {
            completion(.busy)
            return
        }
        switch mobileVoiceLifecycle.requestStart(source) {
        case .startNow:
            startPhoneVoiceAfterAudioReady(source: source, completion: completion)
        case .deferUntilStopped:
            pendingMobileVoiceRestartCompletion = completion
            AppLogger.shared.write("MOBILE VOICE restart_deferred source=\(source.logName)")
        case .busy:
            AppLogger.shared.write(
                "MOBILE VOICE start_rejected reason=busy requested=\(source.logName) " +
                    "active=\(activeMobileVoiceSource?.logName ?? "none") " +
                    "stopping=\(stoppingMobileVoiceSource?.logName ?? "none")"
            )
            completion(.busy)
        }
    }

    private func startPhoneVoiceAfterAudioReady(
        source: MobileVoiceSource,
        completion: @escaping (RemoteVoiceStartResult) -> Void
    ) {
        let outputReadyAtStart = audioOutput.isReadyForTestTone
        if !outputReadyAtStart {
            pendingMobileVoiceStartSource = source
            pendingMobileVoiceAudio.begin()
        }
        let result = startPhoneVoice(source: source)
        completion(result)
        guard result == .started, !outputReadyAtStart else {
            if result != .started {
                pendingMobileVoiceStartSource = nil
                pendingMobileVoiceAudio.cancel()
                pendingMobileVoiceStopRequested = false
            }
            return
        }
        AppLogger.shared.write(
            "SYSTEM AUDIO voice_start_recovery configured=pending " +
                "suspended=\(systemAudioSuspensionState.isSuspended) " +
                "reasons=\(systemAudioSuspensionState.diagnostic)"
        )
        ensureVirtualAudioOutputReady(reason: "mobile_voice_start") { [weak self] ready in
            guard let self,
                  self.pendingMobileVoiceStartSource == source
            else { return }
            self.pendingMobileVoiceStartSource = nil
            let stopRequested = self.pendingMobileVoiceStopRequested
            self.pendingMobileVoiceStopRequested = false
            let bufferedAudio = self.pendingMobileVoiceAudio.drain()
            guard ready else {
                self.pendingMobileVoiceAudio.cancel()
                if stopRequested {
                    self.stopPhoneVoice(source: source)
                } else {
                    self.stopPhoneVoice(source: source)
                }
                return
            }
            if !bufferedAudio.isEmpty {
                AppLogger.shared.write(
                    "MOBILE VOICE flush_after_configuration source=\(source.logName) " +
                        "samples=\(bufferedAudio.count)"
                )
                self.receivePhoneAudio(bufferedAudio, source: source)
            }
            if stopRequested {
                self.stopPhoneVoice(source: source)
            }
        }
    }

    private func stopPhoneVoice(
        source: MobileVoiceSource,
        reason: String = "voice_stop"
    ) {
        if source == .nearbyWatch {
            cancelMobileVoiceNoAudioRecoveryTimer()
        }
        if pendingMobileVoiceStartSource == source {
            if activeMobileVoiceSource == source {
                pendingMobileVoiceStopRequested = true
                AppLogger.shared.write(
                    "MOBILE VOICE stop_deferred_until_audio_ready source=\(source.logName)"
                )
            } else {
                pendingMobileVoiceStartSource = nil
                pendingMobileVoiceAudio.cancel()
                pendingMobileVoiceStopRequested = false
                cancelMobileVoiceNoAudioRecoveryTimer()
                mobileVoiceAudioReceivedBatchCount = 0
                AppLogger.shared.write(
                    "MOBILE VOICE stop_ignored reason=start_pending_audio_configuration source=\(source.logName)"
                )
            }
            return
        }
        switch mobileVoiceLifecycle.beginStop(source) {
        case .ignoredInactive:
            AppLogger.shared.write(
                "MOBILE VOICE stop_ignored requested=\(source.logName) " +
                    "active=\(activeMobileVoiceSource?.logName ?? "none")"
            )
            recordPublicDiagnosticEvent(
                component: "voice",
                action: "session",
                phase: "rejected",
                result: "inactive",
                reason: "stop_without_active_session",
                source: source.logName
            )
            return
        case let .ignoredAlreadyStopping(cancelledPendingRestart):
            if cancelledPendingRestart {
                let completion = pendingMobileVoiceRestartCompletion
                pendingMobileVoiceRestartCompletion = nil
                completion?(.unavailable)
                AppLogger.shared.write(
                    "MOBILE VOICE restart_cancelled source=\(source.logName) reason=stop_before_ready"
                )
            }
            AppLogger.shared.write("MOBILE VOICE stop_ignored reason=already_stopping source=\(source.logName)")
            return
        case let .begin(stopGeneration):
            logMobileVoiceAudioSummary(source: source, reason: reason)
            let wasTap = mobileVoiceInputSession.usesFnTapForActiveSession
            _ = mobileVoiceInputSession.stop(operationID: stopGeneration) { [weak self] outcome, keyReleased in
                if wasTap, keyReleased {
                    self?.recordSoftwareVoiceKeyReleaseIfNeeded(mode: .function, mobileTap: true)
                }
                self?.finishPhoneVoiceStop(
                    source: source,
                    generation: stopGeneration,
                    reason: reason,
                    outcome: outcome,
                    keyReleased: keyReleased
                )
            }
        }
    }

    private func finishPhoneVoiceStop(
        source: MobileVoiceSource,
        generation: UInt64,
        reason: String,
        outcome: VirtualAudioDrainOutcome,
        keyReleased: Bool
    ) {
        switch mobileVoiceLifecycle.completeStop(source, generation: generation) {
        case .ignored:
            return
        case .stopped:
            cancelMobileVoiceNoAudioRecoveryTimer()
            _ = scheduleInputSourceRestoreAfterSoftwareVoiceKeyReleaseIfNeeded(
                generation: voiceInputSessionGeneration,
                reason: "mobile_voice_stop"
            )
            endVoiceSessionIfNeeded(flushAudio: source != .macMicrophone)
            let stoppedOperationID = activeMobileVoiceOperationID ?? "none"
            if let operationID = activeMobileVoiceOperationID {
                recordVoiceSessionCompletion(
                    operationID: operationID,
                    source: source.logName,
                    remoteModelFamily: nil,
                    startedAt: activeMobileVoiceStartedAt,
                    receivedSamples: mobileVoiceAudioSignalMetrics.sampleCount,
                    failureCount: mobileVoiceAudioEnqueueFailureCount +
                        mobileVoiceAudioSourceMismatchCount +
                        (outcome == .forced ? 1 : 0),
                    stopReason: reason
                )
            }
            activeMobileVoiceOperationID = nil
            activeMobileVoiceStartedAt = nil
            AppLogger.shared.write(
                "MOBILE VOICE stopped source=\(source.logName) operation_id=\(stoppedOperationID)"
            )
            updateNearbyRemoteLifecycle(reason: "voice_drained")
            releaseVirtualAudioOutputIfUnused(reason: "mobile_voice_stopped")
            if source == .macMicrophone {
                let completion = macMicrophoneDrainCompletion
                macMicrophoneDrainCompletion = nil
                completion?(outcome == .normal && keyReleased)
            }
        case let .restart(restartSource):
            cancelMobileVoiceNoAudioRecoveryTimer()
            _ = scheduleInputSourceRestoreAfterSoftwareVoiceKeyReleaseIfNeeded(
                generation: voiceInputSessionGeneration,
                reason: "mobile_voice_stop"
            )
            endVoiceSessionIfNeeded(flushAudio: source != .macMicrophone)
            let stoppedOperationID = activeMobileVoiceOperationID ?? "none"
            if let operationID = activeMobileVoiceOperationID {
                recordVoiceSessionCompletion(
                    operationID: operationID,
                    source: source.logName,
                    remoteModelFamily: nil,
                    startedAt: activeMobileVoiceStartedAt,
                    receivedSamples: mobileVoiceAudioSignalMetrics.sampleCount,
                    failureCount: mobileVoiceAudioEnqueueFailureCount +
                        mobileVoiceAudioSourceMismatchCount +
                        (outcome == .forced ? 1 : 0),
                    stopReason: reason
                )
            }
            activeMobileVoiceOperationID = nil
            activeMobileVoiceStartedAt = nil
            AppLogger.shared.write(
                "MOBILE VOICE stopped source=\(source.logName) operation_id=\(stoppedOperationID)"
            )
            let completion = pendingMobileVoiceRestartCompletion
            pendingMobileVoiceRestartCompletion = nil
            guard started else {
                AppLogger.shared.write(
                    "MOBILE VOICE restart_cancelled source=\(restartSource.logName) reason=app_stop"
                )
                completion?(.unavailable)
                return
            }
            startPhoneVoiceAfterAudioReady(source: restartSource) { result in
                AppLogger.shared.write(
                    "MOBILE VOICE restart_completed source=\(restartSource.logName) result=\(result)"
                )
                completion?(result)
            }
        }
    }

    private var readyBluetoothBridgeCount: Int {
        bluetoothBridgeStates.values.reduce(into: 0) { count, state in
            if case .ready = state {
                count += 1
            }
        }
    }

    /// 空闲多久后释放虚拟音频设备。
    ///
    /// 遥控器保持 ready 时音频引擎会一直运行，CoreAudio 因此为它持有
    /// `PreventUserIdleSystemSleep` / `PreventUserIdleDisplaySleep`。这两条断言在用户
    /// 一直在机器前时无意义，却会让空闲睡眠与显示器休眠无法触发——而显示器不休眠时
    /// `screensDidSleep` 也不会到达，既有的释放路径就永远无法执行（见
    /// `Bugs/2026-08-18-connected-virtual-audio-blocks-mac-idle-sleep.md`）。
    /// 这里补上“人在机器前但没说话”这一档，超时后走与休眠释放完全相同的排空 + 停止路径。
    private static let idleVirtualAudioReleaseDelay: TimeInterval = 600

    private func scheduleIdleVirtualAudioRelease() {
        idleVirtualAudioReleaseWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self,
                  self.started,
                  !self.hasActiveVirtualAudioSource,
                  !self.systemAudioSuspensionState.isSuspended
            else { return }
            AppLogger.shared.write(
                "AUDIO IDLE release_due delay_s=\(Int(Self.idleVirtualAudioReleaseDelay)) " +
                    "ready_bridges=\(self.readyBluetoothBridgeCount) " +
                    "state={\(self.audioOutput.diagnosticState())}"
            )
            self.releaseVirtualAudioOutputIfUnused(
                reason: "idle_timeout",
                allowingIdleBridgeRelease: true
            )
        }
        idleVirtualAudioReleaseWorkItem = item
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.idleVirtualAudioReleaseDelay,
            execute: item
        )
    }

    private func cancelIdleVirtualAudioRelease() {
        idleVirtualAudioReleaseWorkItem?.cancel()
        idleVirtualAudioReleaseWorkItem = nil
    }

    /// 用户停留于 Onboarding 音频页时持有虚拟音频输出的临时租约。
    ///
    /// 音乐/语音都没有开始时，正常生命周期只靠 Ready 的蓝牙桥保持输出。遥控器的
    /// HID 普通按键可用、但语音 BLE 链路尚未连接时，桥的每次重连状态变化都会释放
    /// 输出，音频页就会在「已选择设备」和「输出未就绪」之间反复，用户只能反复点
    /// 重试。该租约只在音频页停留期间成立，离开页面、系统挂起或 App 退出都会解除。
    private var onboardingAudioPreparationActive = false

    /// 进入 Onboarding 音频页时主动配置所选虚拟音频输出。
    ///
    /// 正常设置页只在用户改选设备或测试音时配置；音频页是首次使用验收，不能要求
    /// 用户先点一次「重试音频设置」。配置完成后由页面现有的 Ready 门禁判断，不改变
    /// 页面元素或文案。
    func prepareOnboardingAudioOutput(reason: String) {
        guard started else { return }
        let selected = !settings.selectedAudioDeviceUID.isEmpty
        let available = selectedAudioDeviceIsAvailable
        guard selected, available else {
            // 设备尚未枚举、被移除或未选择时不能持有租约，否则旧输出会被无必要地保留。
            endOnboardingAudioPreparation(reason: "\(reason)_unavailable")
            AppLogger.shared.write(
                "AUDIO ONBOARDING prepare deferred reason=\(reason) selected=\(selected) " +
                    "available=\(available) state={\(audioOutput.diagnosticState())}"
            )
            return
        }
        onboardingAudioPreparationActive = true
        cancelVirtualAudioReleaseIfPending(trigger: "onboarding_prepare")
        cancelIdleVirtualAudioRelease()
        isAudioOutputReady = audioOutput.isReadyForTestTone
        guard !isAudioOutputReady else {
            AppLogger.shared.write("AUDIO ONBOARDING prepare ready reason=\(reason)")
            return
        }
        AppLogger.shared.write(
            "AUDIO ONBOARDING prepare begin reason=\(reason) " +
                "ready_bridges=\(readyBluetoothBridgeCount) state={\(audioOutput.diagnosticState())}"
        )
        configureVirtualAudioOutput(reason: "onboarding_\(reason)") { [weak self] configured in
            guard let self else { return }
            AppLogger.shared.write(
                "AUDIO ONBOARDING prepare finished reason=\(reason) configured=\(configured) " +
                    "ready=\(self.isAudioOutputReady) state={\(self.audioOutput.diagnosticState())}"
            )
        }
    }

    /// 离开 Onboarding 音频页后解除临时租约。若没有语音、测试音或 Ready 的桥继续
    /// 需要输出，会走既有释放路径。
    func endOnboardingAudioPreparation(reason: String) {
        guard onboardingAudioPreparationActive else { return }
        onboardingAudioPreparationActive = false
        AppLogger.shared.write(
            "AUDIO ONBOARDING prepare end reason=\(reason) state={\(audioOutput.diagnosticState())}"
        )
        releaseVirtualAudioOutputIfUnused(reason: "onboarding_\(reason)")
    }

    private var shouldKeepVirtualAudioActive: Bool {
        shouldKeepVirtualAudioActive(allowingIdleBridgeRelease: false)
    }

    private func shouldKeepVirtualAudioActive(allowingIdleBridgeRelease: Bool) -> Bool {
        VirtualAudioConnectionLifecyclePolicy.shouldBeActive(
            readyBluetoothBridgeCount: readyBluetoothBridgeCount,
            bluetoothVoiceActive: bluetoothVoiceActive,
            mobileVoiceActive: macMicrophoneEnabled || activeMobileVoiceSource != nil ||
                !appleRemoteVoiceDevices.isEmpty || appleRemoteVoiceStopping,
            testToneActive: isPlayingTestTone,
            systemSuspended: systemAudioSuspensionState.isSuspended,
            idleBridgeReleaseDue: allowingIdleBridgeRelease,
            onboardingPreparationActive: onboardingAudioPreparationActive
        )
    }

    private var hasActiveVirtualAudioSource: Bool {
        bluetoothVoiceActive || activeMobileVoiceSource != nil ||
            !appleRemoteVoiceDevices.isEmpty || appleRemoteVoiceStopping || isPlayingTestTone
    }

    private func resumeVirtualAudioOutputIfNeeded(reason: String) {
        guard shouldKeepVirtualAudioActive else {
            AppLogger.shared.write(
                "SYSTEM AUDIO resume_skipped reason=\(reason) required=false " +
                    "ready_bridges=\(readyBluetoothBridgeCount) selected=\(!settings.selectedAudioDeviceUID.isEmpty)"
            )
            return
        }
        cancelVirtualAudioReleaseIfPending(trigger: "resume_\(reason)")
        guard !settings.selectedAudioDeviceUID.isEmpty else {
            AppLogger.shared.write("SYSTEM AUDIO resume_skipped reason=\(reason) selected=false")
            return
        }
        isAudioOutputReady = audioOutput.isReadyForTestTone
        guard !isAudioOutputReady else {
            invalidatePendingAudioRecovery()
            AppLogger.shared.write(
                "SYSTEM AUDIO resume_skipped reason=\(reason) already_ready=true " +
                    "state={\(audioOutput.diagnosticState())}"
            )
            return
        }
        configureVirtualAudioOutput(reason: reason) { [weak self] configured in
            guard let self else { return }
            AppLogger.shared.write(
                "SYSTEM AUDIO resume_completed reason=\(reason) configured=\(configured) " +
                    "selected_available=\(self.selectedAudioDeviceIsAvailable) " +
                    "state={\(self.audioOutput.diagnosticState())}"
            )
        }
    }

    private var selectedAudioDeviceIsAvailable: Bool {
        let selectedUID = settings.selectedAudioDeviceUID
        return !selectedUID.isEmpty && audioDevices.contains { $0.uid == selectedUID }
    }

    private func releaseVirtualAudioOutputIfUnused(
        reason: String,
        allowingIdleBridgeRelease: Bool = false
    ) {
        guard !shouldKeepVirtualAudioActive(allowingIdleBridgeRelease: allowingIdleBridgeRelease) else {
            scheduleIdleVirtualAudioRelease()
            AppLogger.shared.write(
                "AUDIO RELEASE skipped reason=\(reason) still_required=true " +
                    "system_suspended=\(systemAudioSuspensionState.isSuspended) " +
                    "bluetooth_voice=\(bluetoothVoiceActive) " +
                    "mobile_voice=\(activeMobileVoiceSource != nil) test_tone=\(isPlayingTestTone)"
            )
            return
        }
        guard pendingVirtualAudioRelease == nil else { return }
        switchDefaultInputToFallbackIfNeeded(reason: reason)
        let pendingVoiceBufferCount = audioOutput.pendingVoiceBufferCountForDiagnostics
        guard VirtualAudioConnectionLifecyclePolicy.shouldScheduleRelease(
            hasPendingRelease: pendingVirtualAudioRelease != nil,
            hasAllocatedOutputResources: audioOutput.hasAllocatedOutputResources,
            pendingVoiceBufferCount: pendingVoiceBufferCount
        ) else {
            isAudioOutputReady = false
            testToneStatus = LocalizedMessage("audio.output.none_or_unavailable")
            return
        }
        virtualAudioReleaseGeneration &+= 1
        let generation = virtualAudioReleaseGeneration
        pendingVirtualAudioRelease = (generation, reason)
        AppLogger.shared.write(
            "AUDIO RELEASE requested reason=\(reason) generation=\(generation) " +
                "system_suspended=\(systemAudioSuspensionState.isSuspended) " +
                "pending_buffers=\(pendingVoiceBufferCount) " +
                "state={\(audioOutput.diagnosticState())}"
        )
        audioOutput.endSessionAfterDraining(
            source: "audio_release",
            operationID: generation
        ) { [weak self] outcome in
            guard let self else { return }
            guard self.virtualAudioReleaseGeneration == generation else {
                return
            }
            self.pendingVirtualAudioRelease = nil
            guard !self.shouldKeepVirtualAudioActive(
                allowingIdleBridgeRelease: allowingIdleBridgeRelease
            ) else {
                self.scheduleIdleVirtualAudioRelease()
                AppLogger.shared.write(
                    "AUDIO RELEASE cancelled reason=\(reason) generation=\(generation) " +
                        "cause=required_again system_suspended=\(self.systemAudioSuspensionState.isSuspended) " +
                        "bluetooth_voice=\(self.bluetoothVoiceActive) " +
                        "mobile_voice=\(self.activeMobileVoiceSource != nil) " +
                        "test_tone=\(self.isPlayingTestTone)"
                )
                return
            }
            self.audioOutput.stop()
            self.cancelIdleVirtualAudioRelease()
            self.isAudioOutputReady = false
            self.testToneStatus = LocalizedMessage("audio.output.none_or_unavailable")
            AppLogger.shared.write(
                "AUDIO RELEASE completed reason=\(reason) completion=\(outcome.rawValue) generation=\(generation) " +
                    "system_suspended=\(self.systemAudioSuspensionState.isSuspended) " +
                    "ready_bridges=\(self.readyBluetoothBridgeCount) " +
                    "state={\(self.audioOutput.diagnosticState())}"
            )
        }
    }

    private func cancelVirtualAudioReleaseIfPending(
        trigger: String,
        cause: String = "required_again"
    ) {
        guard let pendingVirtualAudioRelease else { return }
        virtualAudioReleaseGeneration &+= 1
        self.pendingVirtualAudioRelease = nil
        audioOutput.cancelPendingDrain()
        AppLogger.shared.write(
            "AUDIO RELEASE cancelled reason=\(pendingVirtualAudioRelease.reason) " +
                "generation=\(pendingVirtualAudioRelease.generation) " +
                "current_generation=\(virtualAudioReleaseGeneration) cause=\(cause) " +
                "trigger=\(trigger) system_suspended=\(systemAudioSuspensionState.isSuspended) " +
                "ready_bridges=\(readyBluetoothBridgeCount) " +
                "bluetooth_voice=\(bluetoothVoiceActive) " +
                "mobile_voice=\(activeMobileVoiceSource != nil) test_tone=\(isPlayingTestTone)"
        )
    }

    private func switchDefaultInputToFallbackIfNeeded(reason: String) {
        guard !macMicrophoneState.isActive else { return }
        guard managedDefaultInputTransition == nil else { return }
        let selectedUID = settings.selectedAudioDeviceUID
        guard !selectedUID.isEmpty,
              CoreAudioDeviceCatalog.defaultInputDevice()?.uid == selectedUID
        else { return }
        guard let fallback = preferredFallbackInput(excludingUID: selectedUID) else {
            AppLogger.shared.write("AUDIO DEFAULT_INPUT fallback_failed reason=\(reason) no_candidate")
            return
        }
        let result = CoreAudioDeviceCatalog.setDefaultInputDevice(fallback)
        guard result == noErr else {
            AppLogger.shared.write(
                "AUDIO DEFAULT_INPUT fallback_failed reason=\(reason) " +
                    "target={\(CoreAudioDeviceCatalog.deviceDiagnostic(fallback))} " +
                    AppLogger.errorFields(domain: "os_status", code: Int(result))
            )
            return
        }
        managedDefaultInputTransition = ManagedDefaultInputTransition(
            virtualUID: selectedUID,
            fallbackUID: fallback.uid
        )
        AppLogger.shared.write(
            "AUDIO DEFAULT_INPUT fallback_applied reason=\(reason) " +
                "target={\(CoreAudioDeviceCatalog.deviceDiagnostic(fallback))}"
        )
    }

    private func preferredFallbackInput(excludingUID: String) -> AudioDeviceInfo? {
        CoreAudioDeviceCatalog.preferredFallbackInput(
            excludingUID: excludingUID,
            preferredUID: settings.lastUserSelectedInputDeviceUID
        )
    }

    private func rememberCurrentUserInputDeviceIfNeeded(reason: String) {
        let current = CoreAudioDeviceCatalog.defaultInputDevice()
        let decision = DefaultInputFallbackPolicy.observationDecision(
            currentUID: current?.uid,
            selectedVirtualUID: settings.selectedAudioDeviceUID,
            managedFallbackUID: managedDefaultInputTransition?.fallbackUID,
            lastRememberedUID: settings.lastUserSelectedInputDeviceUID
        )
        switch decision {
        case .ignore:
            return
        case .clearManagedTransition:
            managedDefaultInputTransition = nil
            return
        case let .remember(uid, clearManagedTransition):
            if clearManagedTransition {
                managedDefaultInputTransition = nil
            }
            settings.lastUserSelectedInputDeviceUID = uid
        }
        AppLogger.shared.write(
            "AUDIO DEFAULT_INPUT remembered reason=\(reason) target={\(CoreAudioDeviceCatalog.deviceDiagnostic(current))}"
        )
    }

    private func restoreManagedDefaultInputIfAppropriate(reason: String) {
        guard !macMicrophoneState.isActive else { return }
        guard let transition = managedDefaultInputTransition else { return }
        let currentDefault = CoreAudioDeviceCatalog.defaultInputDevice()
        guard DefaultInputFallbackPolicy.shouldRestoreVirtualInput(
            managedVirtualUID: transition.virtualUID,
            selectedVirtualUID: settings.selectedAudioDeviceUID,
            managedFallbackUID: transition.fallbackUID,
            currentDefaultUID: currentDefault?.uid
        ) else {
            managedDefaultInputTransition = nil
            AppLogger.shared.write(
                "AUDIO DEFAULT_INPUT restore_skipped reason=\(reason) current={\(CoreAudioDeviceCatalog.deviceDiagnostic(currentDefault))}"
            )
            return
        }
        guard let virtualInput = CoreAudioDeviceCatalog.inputDevices().first(where: {
            $0.uid == transition.virtualUID
        }) else {
            AppLogger.shared.write("AUDIO DEFAULT_INPUT restore_failed reason=\(reason) virtual_unavailable")
            return
        }
        let result = CoreAudioDeviceCatalog.setDefaultInputDevice(virtualInput)
        if result == noErr {
            managedDefaultInputTransition = nil
            AppLogger.shared.write(
                "AUDIO DEFAULT_INPUT restore_applied reason=\(reason) " +
                    "target={\(CoreAudioDeviceCatalog.deviceDiagnostic(virtualInput))}"
            )
        } else {
            AppLogger.shared.write(
                "AUDIO DEFAULT_INPUT restore_failed reason=\(reason) " +
                    "target={\(CoreAudioDeviceCatalog.deviceDiagnostic(virtualInput))} " +
                    AppLogger.errorFields(domain: "os_status", code: Int(result))
            )
        }
    }

    private func receivePhoneAudio(_ samples: [Int16], source: MobileVoiceSource) {
        guard (source == .web || source == .macMicrophone) || membershipFeature.canStartCompanionConnection else {
            disablePhoneRemoteConnection()
            return
        }
        guard activeMobileVoiceSource == source else {
            mobileVoiceAudioSourceMismatchCount += 1
            if mobileVoiceAudioSourceMismatchCount == 1 ||
                mobileVoiceAudioSourceMismatchCount.isMultiple(of: 20) {
                AppLogger.shared.write(
                    "MOBILE VOICE audio_dropped reason=source_mismatch requested=\(source.logName) " +
                        "active=\(activeMobileVoiceSource?.logName ?? "none") " +
                        "count=\(mobileVoiceAudioSourceMismatchCount)"
                )
            }
            return
        }
        mobileVoiceAudioReceivedBatchCount += 1
        let sessionOperationID = activeMobileVoiceOperationID ?? "none"
        if pendingMobileVoiceStartSource == source,
           pendingMobileVoiceAudio.appendIfWaiting(samples) {
            AppLogger.shared.write(
                "MOBILE VOICE audio buffered_during_configuration source=\(source.logName) " +
                    "operation_id=\(sessionOperationID) " +
                    "samples=\(samples.count) total=\(pendingMobileVoiceAudio.bufferedSampleCount)"
            )
            return
        }
        recordingAssetCoordinator.append(samples: samples)
        publishCurrentVoiceSampleReceiptIfNeeded(sampleCount: samples.count)
        mobileVoiceAudioBatchCount += 1
        mobileVoiceAudioSignalMetrics.append(samples)
        let sessionAccepted = mobileVoiceInputSession.receive(samples)
        if mobileVoiceAudioBatchCount == 1 || mobileVoiceAudioBatchCount.isMultiple(of: 20) {
            AppLogger.shared.write(
                "MOBILE VOICE audio source=\(source.logName) operation_id=\(sessionOperationID) " +
                    "batches=\(mobileVoiceAudioBatchCount) " +
                    "samples=\(mobileVoiceAudioSignalMetrics.sampleCount) " +
                    "nonzero=\(mobileVoiceAudioSignalMetrics.nonZeroSampleCount) " +
                    "peak=\(mobileVoiceAudioSignalMetrics.peak) rms=\(mobileVoiceAudioSignalMetrics.rms) " +
                    "session_accepted=\(sessionAccepted) " +
                    "enqueued_samples=\(mobileVoiceAudioEnqueuedSampleCount) " +
                    "enqueue_failures=\(mobileVoiceAudioEnqueueFailureCount) " +
                    "pending_buffers=\(audioOutput.pendingVoiceBufferCountForDiagnostics)"
            )
        }
    }

    private func enqueueMobileVoiceAudio(_ samples: [Int16]) -> Bool {
        let deliveryGeneration = voiceAudioDeliveryDiagnostic.generation
        let accepted = audioOutput.enqueue(
            samples: samples,
            deliveryGeneration: deliveryGeneration
        )
        recordVoiceAudioReceipt(
            samples: samples,
            route: mobileVoiceInputSession.usesFnTapForActiveSession
                ? .virtualAudioViaFnTap
                : .virtualAudioDirect
        )
        recordVoiceAudioEnqueueOutcome(accepted: accepted, deliveryGeneration: deliveryGeneration)
        if !loggedMobileVoiceAudioFirstBatch {
            loggedMobileVoiceAudioFirstBatch = true
            audioOutput.logRouteIODiagnostic(context: "reason=mobile_voice_audio_first_batch")
        }
        if accepted {
            mobileVoiceAudioEnqueuedSampleCount += samples.count
        } else {
            mobileVoiceAudioEnqueueFailureCount += 1
            if activeMobileVoiceSource == .macMicrophone {
                macMicrophoneSession.stop(failure: .capture)
            }
        }
        return accepted
    }

    private func logMobileFunctionKeyTap(pressed: Bool, success: Bool) {
        AppLogger.shared.write(
            "MOBILE VOICE FN TAP edge=\(pressed ? "down" : "up") " +
                "phase=completed result=\(success ? "posted" : "failed") " +
                "source=\(activeMobileVoiceSource?.logName ?? "none") " +
                "operation_id=\(activeMobileVoiceOperationID ?? "none") " +
                "target_response=unknown"
        )
    }

    private func handleMobileVoiceFnTapFailure(_ failure: VoiceFnTapFailure) {
        guard started, let source = activeMobileVoiceSource, source != .macMicrophone else { return }
        guard stoppingMobileVoiceSource == nil else { return }
        notifyMobileVoiceEnded(source: source, detail: "Mac 的语音输入已中断，请重新开始")
        stopPhoneVoice(source: source, reason: "fn_tap_failed")
    }

    private func handleMobileVoiceDestinationWaitCancelled() {
        guard started, let source = activeMobileVoiceSource, source != .macMicrophone else { return }
        guard stoppingMobileVoiceSource == nil else { return }
        AppLogger.shared.write(
            "MOBILE VOICE target_wait_cancelled source=\(source.logName) " +
                "operation_id=\(activeMobileVoiceOperationID ?? "none")"
        )
        notifyMobileVoiceEnded(source: source, detail: "Mac 的语音输入目标未就绪，请重新开始")
        stopPhoneVoice(source: source, reason: "target_cancelled")
    }

    private func notifyMobileVoiceEnded(source: MobileVoiceSource, detail: String) {
        switch source {
        case .web:
            webRemoteClient.notifyVoiceEnded(detail: detail)
        case .nearbyPhone, .nearbyWatch:
            // Watch can use the BLE server or the nearby TCP server. Notify both
            // remote endpoints. Only the active endpoint has a voice session.
            phoneRemoteServer.notifyVoiceEnded(detail: detail)
            watchBluetoothServer.notifyVoiceEnded(detail: detail)
        case .macMicrophone:
            break
        }
    }

    private func scheduleMobileVoiceNoAudioRecoveryIfNeeded(source: MobileVoiceSource) {
        cancelMobileVoiceNoAudioRecoveryTimer()
        guard source == .nearbyWatch else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .seconds(Int(MobileVoiceWatchRecoveryPolicy.noAudioTimeout)))
        timer.setEventHandler { [weak self] in
            guard let self,
                  let startedAt = self.activeMobileVoiceStartedAt,
                  self.activeMobileVoiceSource == .nearbyWatch,
                  MobileVoiceWatchRecoveryPolicy.shouldRecover(
                      startedAt: startedAt,
                      now: Date(),
                      receivedBatchCount: self.mobileVoiceAudioReceivedBatchCount
                  )
            else { return }
            AppLogger.shared.write(
                "MOBILE VOICE recovery reason=watch_no_audio timeout_s=" +
                    "\(Int(MobileVoiceWatchRecoveryPolicy.noAudioTimeout))"
            )
            self.stopPhoneVoice(source: .nearbyWatch)
        }
        mobileVoiceNoAudioRecoveryTimer = timer
        timer.resume()
    }

    private func cancelMobileVoiceNoAudioRecoveryTimer() {
        mobileVoiceNoAudioRecoveryTimer?.cancel()
        mobileVoiceNoAudioRecoveryTimer = nil
    }

    private func logMobileVoiceAudioSummary(source: MobileVoiceSource, reason: String) {
        AppLogger.shared.write(
            "MOBILE VOICE audio_summary source=\(source.logName) " +
                "operation_id=\(activeMobileVoiceOperationID ?? "none") reason=\(reason) " +
                "batches=\(mobileVoiceAudioBatchCount) " +
                "samples=\(mobileVoiceAudioSignalMetrics.sampleCount) " +
                "enqueued_samples=\(mobileVoiceAudioEnqueuedSampleCount) " +
                "nonzero=\(mobileVoiceAudioSignalMetrics.nonZeroSampleCount) " +
                "peak=\(mobileVoiceAudioSignalMetrics.peak) rms=\(mobileVoiceAudioSignalMetrics.rms) " +
                "enqueue_failures=\(mobileVoiceAudioEnqueueFailureCount) " +
                "source_mismatches=\(mobileVoiceAudioSourceMismatchCount) " +
                "pending_buffers=\(audioOutput.pendingVoiceBufferCountForDiagnostics)"
        )
    }

    private func resetCurrentVoiceSampleReceipt() {
        guard hasReceivedCurrentVoiceSamples else { return }
        hasReceivedCurrentVoiceSamples = false
    }

    private func publishCurrentVoiceSampleReceiptIfNeeded(sampleCount: Int) {
        guard VoiceSamplePresentationPolicy.shouldPublishReceipt(
            hasReceivedSamples: hasReceivedCurrentVoiceSamples,
            sampleCount: sampleCount
        ) else { return }
        hasReceivedCurrentVoiceSamples = true
    }

    func voiceAudioDeliveryDiagnosticSnapshot() -> VoiceAudioDeliveryDiagnostic {
        var diagnostic = voiceAudioDeliveryDiagnostic
        diagnostic.outputAtObservation = audioOutput.diagnosticSnapshot(
            deliveryGeneration: diagnostic.generation
        )
        return diagnostic
    }

    private func recordVoiceAudioReceipt(
        samples: [Int16],
        route: VoiceAudioDeliveryRoute
    ) {
        guard !samples.isEmpty, voiceAudioDeliveryDiagnostic.generation > 0 else { return }
        // Keep the realtime path to counters only. Local usage bookkeeping and the
        // output snapshot are batched at session end so they do not run every 15 ms
        // on the main thread while CoreBluetooth is delivering audio notifications.
        voiceAudioDeliveryDiagnostic.route = route
        voiceAudioDeliveryDiagnostic.receivedBatches += 1
        voiceAudioDeliveryDiagnostic.receivedSamples += samples.count
    }

    private func recordVoiceAudioEnqueueOutcome(
        accepted: Bool,
        deliveryGeneration: Int
    ) {
        guard !accepted,
              deliveryGeneration > 0,
              voiceAudioDeliveryDiagnostic.generation == deliveryGeneration
        else { return }
        voiceAudioDeliveryDiagnostic.enqueueFailures += 1
        voiceAudioDeliveryDiagnostic.outputAtObservation = audioOutput.diagnosticSnapshot(
            deliveryGeneration: deliveryGeneration
        )
    }

    private func enqueueVoiceFnTapAudio(_ samples: [Int16]) {
        let deliveryGeneration = voiceAudioDeliveryDiagnostic.generation
        let accepted = audioOutput.enqueue(
            samples: samples,
            deliveryGeneration: deliveryGeneration
        )
        recordVoiceAudioEnqueueOutcome(
            accepted: accepted,
            deliveryGeneration: deliveryGeneration
        )
        if !accepted {
            bluetoothVoiceEnqueueFailureCount += 1
        }
    }

    // MARK: - Voice start virtual-audio gate

    private var currentVirtualAudioInputDeviceUID: String {
        VoiceStartAudioReaderDevicePolicy.readerDeviceUID(
            selectedUID: settings.selectedAudioDeviceUID,
            activeUID: audioOutput.selectedDevice?.uid
        )
    }

    private func voiceStartAudioGateRuntime(
        for source: VoiceStartAudioSource
    ) -> VoiceStartAudioGateRuntime {
        switch source {
        case .appleRemote: return appleVoiceStartAudioGate
        case .xiaomiBluetooth: return bluetoothVoiceStartAudioGate
        }
    }

    private func beginVoiceStartAudioGate(
        source: VoiceStartAudioSource,
        operationID: String
    ) {
        let runtime = voiceStartAudioGateRuntime(for: source)
        stopVoiceStartAudioGatePolling(runtime)
        if source == .xiaomiBluetooth {
            softwareFnTriggerRecovery = nil
        }
        runtime.operationID = operationID
        let now = ProcessInfo.processInfo.systemUptime
        runtime.gate.begin(
            source: source,
            deviceUID: currentVirtualAudioInputDeviceUID,
            now: now,
            startsObserving: false
        )
        runtime.loggedWaiting = false
    }

    private func startVoiceStartAudioGatePolling(source: VoiceStartAudioSource) {
        let runtime = voiceStartAudioGateRuntime(for: source)
        guard runtime.gate.isWaiting, !runtime.gate.isObserving else { return }
        runtime.gate.updateDeviceUID(currentVirtualAudioInputDeviceUID)
        let deviceKind: String
        switch runtime.gate.deviceUID {
        case VirtualMicrophonePolicy.deviceUID: deviceKind = "sayall_virtual"
        case VoiceStartAudioReaderDevicePolicy.blackHoleDeviceUID: deviceKind = "blackhole_virtual"
        default: deviceKind = "other"
        }
        AppLogger.shared.write(
            "VOICE START GATE phase=waiting source=\(source.rawValue) " +
                "operation_id=\(runtime.operationID) " +
                "device_kind=\(deviceKind) " +
                "max_wait_ms=\(runtime.gate.maximumWaitMilliseconds) " +
                "max_observation_ms=\(Int(VoiceStartAudioGatePolicy.maximumObservationWait * 1_000)) " +
                "poll_ms=\(Int(VoiceStartAudioGatePolicy.pollInterval * 1_000))"
        )
        if source == .xiaomiBluetooth {
            let prefix = runtime.gate.startRecording()
            if !prefix.isEmpty { recordBluetoothVoiceSamples(prefix, handledByFnTapMode: false) }
        }
        runtime.gate.startObserving(now: ProcessInfo.processInfo.systemUptime)
        let generation = runtime.pollGeneration
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(
            deadline: .now(),
            repeating: .milliseconds(Int(VoiceStartAudioGatePolicy.pollInterval * 1_000))
        )
        timer.setEventHandler { [weak self] in
            self?.pollVoiceStartAudioGate(source: source, generation: generation)
        }
        runtime.pollTimer = timer
        timer.resume()
    }

    private func stopVoiceStartAudioGatePolling(_ runtime: VoiceStartAudioGateRuntime) {
        runtime.pollGeneration &+= 1
        runtime.pollTimer?.cancel()
        runtime.pollTimer = nil
        runtime.readerQueryInFlight = false
    }

    private func pollVoiceStartAudioGate(
        source: VoiceStartAudioSource,
        generation: UInt64
    ) {
        let runtime = voiceStartAudioGateRuntime(for: source)
        guard generation == runtime.pollGeneration, runtime.gate.isObserving else { return }
        let deviceUID = currentVirtualAudioInputDeviceUID
        runtime.gate.updateDeviceUID(deviceUID)
        // Enforce the deadline even if HAL has not completed the last probe.
        if let release = runtime.gate.poll(
            now: ProcessInfo.processInfo.systemUptime,
            readerOpen: deviceUID.isEmpty ? nil : false
        ) {
            stopVoiceStartAudioGatePolling(runtime)
            deliverVoiceStartAudioGateRelease(release)
            return
        }
        guard !runtime.readerQueryInFlight else { return }
        runtime.readerQueryInFlight = true
        voiceStartAudioGateReaderQueue.async { [weak self] in
            let readerOpen = VoiceStartVirtualAudioReader.probeReader(deviceUID: deviceUID)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let runtime = self.voiceStartAudioGateRuntime(for: source)
                guard generation == runtime.pollGeneration,
                      runtime.gate.isWaiting
                else { return }
                runtime.readerQueryInFlight = false
                guard deviceUID == runtime.gate.deviceUID,
                      deviceUID == self.currentVirtualAudioInputDeviceUID else { return }
                let now = ProcessInfo.processInfo.systemUptime
                if let release = runtime.gate.poll(
                    now: now,
                    readerOpen: readerOpen
                ) {
                    self.stopVoiceStartAudioGatePolling(runtime)
                    self.deliverVoiceStartAudioGateRelease(release)
                    return
                }
                if source == .xiaomiBluetooth {
                    self.advanceSoftwareFnTriggerRecovery(
                        readerOpen: readerOpen,
                        now: now
                    )
                }
            }
        }
    }

    /// Uses two public failure signals before retrying a software Fn down:
    /// the synthetic event leaked back to our session tap and the virtual
    /// input reader is still definitively closed.
    private func advanceSoftwareFnTriggerRecovery(
        readerOpen: Bool?,
        now: TimeInterval
    ) {
        guard var recovery = softwareFnTriggerRecovery else { return }
        if let echoAt = hidEventSuppressor.latestSyntheticFunctionKeyDown(
            since: recovery.attemptStartedAt
        ), recovery.observeEcho(at: echoAt) {
            let echoMilliseconds = max(
                0,
                Int((echoAt - recovery.attemptStartedAt) * 1_000)
            )
            AppLogger.shared.write(
                "VOICE KEY fn_trigger_ack phase=echo_observed " +
                    "operation_id=\(recovery.operationID) attempt=1 " +
                    "echo_ms=\(echoMilliseconds) target_delivery=unknown target_response=unknown"
            )
        }
        let sessionActive = activeBluetoothVoiceDeviceIdentifier != nil ||
            deferredBluetoothVoiceStopBridge != nil
        let action = SoftwareFnTriggerRecoveryPolicy.action(
            for: &recovery,
            now: now,
            readerOpen: readerOpen,
            sessionActive: sessionActive
        )
        softwareFnTriggerRecovery = recovery
        switch action {
        case .none:
            return
        case .beginRetry:
            let bufferedSamples = bluetoothVoiceStartAudioGate.gate.bufferedSampleCount
            let bufferedBatches = bluetoothVoiceStartAudioGate.gate.bufferedBatchCount
            guard KeyboardInjector.postSoftwareFunctionKeyState(isPressed: false) else {
                AppLogger.shared.write(
                    "VOICE KEY fn_trigger_retry phase=failed " +
                        "operation_id=\(recovery.operationID) attempt=1 " +
                        "reason=event_submit_failed edge=up " +
                        "buffered_prefix_samples=\(bufferedSamples) " +
                        "target_delivery=unknown target_response=unknown"
                )
                softwareFnTriggerRecovery = nil
                return
            }
            AppLogger.shared.write(
                "VOICE KEY fn_trigger_retry phase=started " +
                    "operation_id=\(recovery.operationID) attempt=1 " +
                    "reason=target_reader_not_opened reader_state=false " +
                    "buffered_prefix_samples=\(bufferedSamples) " +
                    "buffered_prefix_batches=\(bufferedBatches) " +
                    "target_delivery=unknown target_response=unknown"
            )
        case .sendRetryDown:
            guard KeyboardInjector.postSoftwareFunctionKeyState(isPressed: true) else {
                AppLogger.shared.write(
                    "VOICE KEY fn_trigger_retry phase=failed " +
                        "operation_id=\(recovery.operationID) attempt=1 " +
                        "reason=event_submit_failed edge=down " +
                        "target_delivery=unknown target_response=unknown"
                )
                softwareFnTriggerRecovery = nil
                return
            }
            AppLogger.shared.write(
                "VOICE KEY fn_trigger_retry phase=retry_down " +
                    "operation_id=\(recovery.operationID) attempt=1 " +
                    "buffered_prefix_samples=\(bluetoothVoiceStartAudioGate.gate.bufferedSampleCount) " +
                    "target_delivery=unknown target_response=unknown"
            )
        }
    }

    private func finishSoftwareFnTriggerRecoveryAfterGateRelease(
        _ release: VoiceStartAudioGateRelease,
        prefixAccepted: Bool
    ) {
        guard release.source == .xiaomiBluetooth,
              let recovery = softwareFnTriggerRecovery
        else { return }
        softwareFnTriggerRecovery = nil
        let elapsedMilliseconds = max(
            0,
            Int((ProcessInfo.processInfo.systemUptime - recovery.attemptStartedAt) * 1_000)
        )
        let prefixSamples = release.samples.count
        let localPrefixAccepted = prefixSamples == 0 || prefixAccepted
        let prefixPreserved = release.reason == .readerOpened && localPrefixAccepted
        switch release.reason {
        case .readerOpened:
            if prefixPreserved {
                AppLogger.shared.write(
                    "VOICE KEY fn_trigger_ack phase=completed " +
                        "operation_id=\(recovery.operationID) " +
                        "attempt=1 trigger_attempts=\(recovery.retryUsed ? 2 : 1) " +
                        "result=reader_opened " +
                        "elapsed_ms=\(elapsedMilliseconds) " +
                        "buffered_prefix_samples=\(prefixSamples) " +
                        "buffered_prefix_batches=\(release.bufferedBatchCount) " +
                        "prefix_enqueued=\(prefixAccepted ? "true" : "false") " +
                        "prefix_preserved=true target_delivery=unknown target_response=unknown"
                )
            } else {
                AppLogger.shared.write(
                    "VOICE KEY fn_trigger_ack phase=failed " +
                        "operation_id=\(recovery.operationID) " +
                        "attempt=1 trigger_attempts=\(recovery.retryUsed ? 2 : 1) " +
                        "result=reader_opened_prefix_enqueue_failed " +
                        "completion=forced reason=audio_enqueue_failed " +
                        "elapsed_ms=\(elapsedMilliseconds) " +
                        "buffered_prefix_samples=\(prefixSamples) " +
                        "buffered_prefix_batches=\(release.bufferedBatchCount) " +
                        "prefix_enqueued=\(prefixAccepted ? "true" : "false") " +
                        "prefix_preserved=false target_delivery=unknown target_response=unknown " +
                        "undelivered_prefix_samples=\(prefixSamples)"
                )
            }
        case .timeout, .bufferOverflow:
            AppLogger.shared.write(
                "VOICE KEY fn_trigger_retry phase=exhausted " +
                    "operation_id=\(recovery.operationID) attempt=1 " +
                    "result=reader_not_opened completion=forced " +
                    "reason=\(release.reason.rawValue) " +
                    "retry_used=\(recovery.retryUsed ? "true" : "false") " +
                    "prefix_enqueued=\(prefixAccepted ? "true" : "false") " +
                    "prefix_preserved=false target_delivery=unknown target_response=unknown " +
                    "buffered_prefix_samples=\(prefixSamples) " +
                    "undelivered_prefix_samples=\(prefixSamples)"
            )
        case .observationExpired:
            AppLogger.shared.write(
                "VOICE KEY fn_trigger_retry phase=exhausted " +
                    "operation_id=\(recovery.operationID) attempt=1 " +
                    "result=observation_expired reason=observation_expired " +
                    "retry_used=\(recovery.retryUsed ? "true" : "false") " +
                    "prefix_enqueued=\(prefixAccepted ? "true" : "false") " +
                    "prefix_preserved=false target_delivery=unknown target_response=unknown " +
                    "buffered_prefix_samples=\(prefixSamples) " +
                    "completion=unknown"
            )
        case .readerUnavailable:
            AppLogger.shared.write(
                "VOICE KEY fn_trigger_retry phase=exhausted " +
                    "operation_id=\(recovery.operationID) attempt=1 " +
                    "result=reader_unknown reason=reader_unavailable " +
                    "retry_used=\(recovery.retryUsed ? "true" : "false") " +
                    "prefix_enqueued=\(prefixAccepted ? "true" : "false") " +
                    "prefix_preserved=false target_delivery=unknown target_response=unknown " +
                    "buffered_prefix_samples=\(prefixSamples)"
            )
        case .stopped:
            AppLogger.shared.write(
                "VOICE KEY fn_trigger_retry phase=exhausted " +
                    "operation_id=\(recovery.operationID) attempt=1 " +
                    "result=stopped_before_reader_confirmation reason=stopped " +
                    "retry_used=\(recovery.retryUsed ? "true" : "false") " +
                    "prefix_enqueued=\(prefixAccepted ? "true" : "false") " +
                    "prefix_preserved=false target_delivery=unknown target_response=unknown " +
                    "buffered_prefix_samples=\(prefixSamples)"
            )
        }
    }

    private func completeDeferredBluetoothVoiceStopIfNeeded() {
        guard let bridge = deferredBluetoothVoiceStopBridge else { return }
        let reason = deferredBluetoothVoiceStopReason
        deferredBluetoothVoiceStopBridge = nil
        deferredBluetoothVoiceStopReason = nil
        isCompletingDeferredBluetoothVoiceStop = true
        defer { isCompletingDeferredBluetoothVoiceStop = false }
        finishBluetoothVoice(bridge, reason: reason)
    }

    private func logVoiceStartAudioGateBufferingIfNeeded(
        source: VoiceStartAudioSource,
        samples: Int
    ) {
        let runtime = voiceStartAudioGateRuntime(for: source)
        guard !runtime.loggedWaiting else { return }
        runtime.loggedWaiting = true
        AppLogger.shared.write(
            "VOICE START GATE phase=buffering " +
                "source=\(source.rawValue) " +
                "operation_id=\(runtime.operationID) " +
                "samples=\(samples) buffered_batches=\(runtime.gate.bufferedBatchCount) " +
                "buffered_samples=\(runtime.gate.bufferedSampleCount)"
        )
    }

    private func deliverVoiceStartAudioGateRelease(_ release: VoiceStartAudioGateRelease) {
        let runtime = voiceStartAudioGateRuntime(for: release.source)
        let readerConfirmed = release.reason == .readerOpened
        let readerUnknown = release.reason == .readerUnavailable
        var deliveryAccepted = true
        if !release.samples.isEmpty {
            switch release.source {
            case .appleRemote:
                deliveryAccepted = deliverAppleRemoteVoiceSamples(
                    release.samples,
                    gateRelease: release
                )
            case .xiaomiBluetooth:
                deliveryAccepted = deliverBluetoothVoiceSamples(
                    release.samples,
                    identifier: activeBluetoothVoiceDeviceIdentifier,
                    batchCount: release.bufferedBatchCount,
                    handledByFnTapMode: false,
                    gateRelease: release
                )
            }
        }
        let firstPCMToRelease = release.samples.isEmpty
            ? "unknown"
            : "\(release.waitedMilliseconds)"
        let prefixPreserved = readerConfirmed && deliveryAccepted
        var releaseLog = "VOICE START GATE phase=released source=\(release.source.rawValue) " +
            "operation_id=\(runtime.operationID) " +
            "reason=\(release.reason.rawValue) batches=\(release.bufferedBatchCount) " +
            "samples=\(release.samples.count) waited_ms=\(release.waitedMilliseconds) " +
            "buffered_prefix_samples=\(release.samples.count) " +
            "buffered_prefix_batches=\(release.bufferedBatchCount) " +
            "prefix_enqueued=\(deliveryAccepted ? "true" : "false") " +
            "prefix_preserved=\(prefixPreserved ? "true" : "false") " +
            "reader_confirmed=\(readerConfirmed ? "true" : (readerUnknown ? "unknown" : "false")) " +
            "target_delivery=unknown target_response=unknown " +
            "first_pcm_to_release_ms=\(firstPCMToRelease)"
        if release.source == .xiaomiBluetooth,
           release.reason == .timeout ||
               release.reason == .bufferOverflow {
            releaseLog += " completion=forced undelivered_prefix_samples=\(release.samples.count)"
        }
        AppLogger.shared.write(releaseLog)
        finishSoftwareFnTriggerRecoveryAfterGateRelease(
            release,
            prefixAccepted: deliveryAccepted
        )
        if release.source == .xiaomiBluetooth {
            completeDeferredBluetoothVoiceStopIfNeeded()
        }
    }

    private func flushVoiceStartAudioGateForStop(source: VoiceStartAudioSource, reason: String) {
        let runtime = voiceStartAudioGateRuntime(for: source)
        guard runtime.gate.isWaiting else { return }
        stopVoiceStartAudioGatePolling(runtime)
        let release = runtime.gate.flushForStop(
            reason: .stopped,
            now: ProcessInfo.processInfo.systemUptime
        )
        guard let release else {
            AppLogger.shared.write(
                "VOICE START GATE phase=flush reason=\(reason) " +
                    "operation_id=\(runtime.operationID) samples=0"
            )
            if source == .xiaomiBluetooth, let recovery = softwareFnTriggerRecovery {
                softwareFnTriggerRecovery = nil
                AppLogger.shared.write(
                    "VOICE KEY fn_trigger_retry phase=cancelled " +
                        "operation_id=\(recovery.operationID) attempt=1 " +
                        "reason=\(reason) completion=forced " +
                        "prefix_enqueued=false prefix_preserved=false " +
                        "buffered_prefix_samples=0 undelivered_prefix_samples=0 " +
                        "target_delivery=unknown target_response=unknown"
                )
            }
            return
        }
        AppLogger.shared.write(
            "VOICE START GATE phase=flush reason=\(reason) " +
                "operation_id=\(runtime.operationID) " +
                "batches=\(release.bufferedBatchCount) samples=\(release.samples.count)"
        )
        deliverVoiceStartAudioGateRelease(release)
    }

    private func cancelVoiceStartAudioGate(source: VoiceStartAudioSource, reason: String) {
        let runtime = voiceStartAudioGateRuntime(for: source)
        stopVoiceStartAudioGatePolling(runtime)
        let recovery = source == .xiaomiBluetooth ? softwareFnTriggerRecovery : nil
        if source == .xiaomiBluetooth {
            softwareFnTriggerRecovery = nil
            deferredBluetoothVoiceStopBridge = nil
            deferredBluetoothVoiceStopReason = nil
        }
        guard runtime.gate.isWaiting else {
            if let recovery {
                AppLogger.shared.write(
                    "VOICE KEY fn_trigger_retry phase=cancelled " +
                        "operation_id=\(recovery.operationID) attempt=1 " +
                        "reason=\(reason) completion=forced " +
                        "prefix_enqueued=false prefix_preserved=false " +
                        "buffered_prefix_samples=0 undelivered_prefix_samples=0 " +
                        "target_delivery=unknown target_response=unknown"
                )
            }
            return
        }
        let interruptedSamples = runtime.gate.bufferedSampleCount
        switch source {
        case .appleRemote:
            appleRemoteAudioEnqueueFailureCount += 1
        case .xiaomiBluetooth:
            activeBluetoothVoiceDiagnostic?.bufferLost(
                samples: interruptedSamples, stage: "voice_start_gate", reason: "cancelled", cause: reason
            )
        }
        runtime.gate.cancel()
        let cancelLog = "VOICE START GATE phase=cancelled reason=\(reason) " +
            "source=\(source.rawValue) operation_id=\(runtime.operationID) " +
            "completion=forced interrupted_samples=\(interruptedSamples)" +
            (source == .xiaomiBluetooth
                ? " prefix_enqueued=false prefix_preserved=false undelivered_prefix_samples=\(interruptedSamples) target_delivery=unknown target_response=unknown"
                : "")
        AppLogger.shared.write(cancelLog)
        if let recovery {
            AppLogger.shared.write(
                "VOICE KEY fn_trigger_retry phase=cancelled " +
                    "operation_id=\(recovery.operationID) attempt=1 " +
                    "reason=\(reason) completion=forced " +
                    "prefix_enqueued=false prefix_preserved=false " +
                    "buffered_prefix_samples=\(interruptedSamples) " +
                    "undelivered_prefix_samples=\(interruptedSamples) " +
                    "target_delivery=unknown target_response=unknown"
            )
        }
    }

    private func cancelAllVoiceStartAudioGates(reason: String) {
        cancelVoiceStartAudioGate(source: .appleRemote, reason: reason)
        cancelVoiceStartAudioGate(source: .xiaomiBluetooth, reason: reason)
    }

    private func archiveCapturedTranscript(_ capture: CapturedTranscript) {
        let transcript = capture.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = transcriptDiagnosticOperations.firstIndex(where: { $0.sessionID == capture.sessionID }) {
            let diagnostic = transcriptDiagnosticOperations.remove(at: index)
            AppLogger.shared.write(
                "TRANSCRIPT OBSERVATION operation_id=\(diagnostic.operationID) phase=observed " +
                    "text_present=\(!transcript.isEmpty) observation_source=existing_public_capture " +
                    "external_capture=unknown trigger_down_to_first_transcript_observation_ms=unknown"
            )
        }
        recordingAssetCoordinator.updateApplication(
            sessionID: capture.sessionID,
            applicationName: capture.applicationName,
            bundleIdentifier: capture.bundleIdentifier
        )
        guard settings.transcriptAccessPolicy.isAllowed(
            bundleIdentifier: capture.bundleIdentifier
        ), !transcript.isEmpty else { return }
        let record = TranscriptRecord(
            sessionID: capture.sessionID,
            startedAt: capture.startedAt,
            endedAt: capture.endedAt,
            applicationName: capture.applicationName,
            bundleIdentifier: capture.bundleIdentifier,
            source: capture.source,
            originalTranscript: transcript
        )
        updateTranscriptArchive {
            try self.transcriptArchiveStore.append(record)
        }
    }

    private func updateTranscriptArchive(_ operation: @escaping () throws -> Void) {
        transcriptArchiveOperationQueue.async { [weak self] in
            guard let self else { return }
            do {
                try operation()
                let records = try transcriptArchiveStore.loadAll()
                DispatchQueue.main.async { [weak self] in
                    self?.transcriptRecords = records
                }
            } catch {
                AppLogger.shared.write("TRANSCRIPT ARCHIVE update_failed")
            }
        }
    }

    private func startVoiceSessionWarningTracking(for model: XiaomiRemoteModel) {
        cancelVoiceSessionWarningTracking()
        guard model == .rc001 || model == .rc003 else { return }

        voiceSessionWarningGeneration &+= 1
        let generation = voiceSessionWarningGeneration
        let startedAt = Date()
        let thresholds: [(TimeInterval, VoiceSessionWarningLevel)] = [
            (53, .warning),
            (57, .critical),
        ]
        for (delay, _) in thresholds {
            let task = DispatchWorkItem { [weak self] in
                guard let self,
                      self.voiceSessionWarningGeneration == generation,
                      let voiceSessionWarningStartedAt = self.voiceSessionWarningStartedAt
                else { return }
                let level = VoiceSessionWarningLevel.resolve(
                    elapsed: Date().timeIntervalSince(voiceSessionWarningStartedAt),
                    model: model
                )
                guard level != .none, level != self.voiceSessionWarningLevel else { return }
                self.voiceSessionWarningLevel = level
                if level == .warning {
                    NSSound.beep()
                    AppLogger.shared.write(
                        "UI VOICE_WARNING phase=completed result=system_alert_sound " +
                            "model=\(model.rawValue) level=\(level.rawValue)"
                    )
                }
                AppLogger.shared.write(
                    "UI VOICE_WARNING phase=completed result=applied " +
                        "model=\(model.rawValue) level=\(level.rawValue)"
                )
            }
            voiceSessionWarningTasks.append(task)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
        }
        voiceSessionWarningStartedAt = startedAt
    }

    private func cancelVoiceSessionWarningTracking() {
        voiceSessionWarningGeneration &+= 1
        voiceSessionWarningTasks.forEach { $0.cancel() }
        voiceSessionWarningTasks.removeAll()
        voiceSessionWarningStartedAt = nil
        if voiceSessionWarningLevel != .none {
            AppLogger.shared.write(
                "UI VOICE_WARNING phase=completed result=reset cause=session_end"
            )
        }
        voiceSessionWarningLevel = .none
    }

    private func beginVoiceSessionIfNeeded(audioDiagnosticOperationID: UInt64? = nil) {
        MainActor.assumeIsolated {
            functionPanel.close(reason: "voice_start")
            membershipFeature.closeRemoteModes(reason: "voice_start")
        }
        guard !isStreaming else { return }
        // 系统禁用 event tap 后的恢复只在新的语音会话开始时重试一次，
        // 避免在输入投递路径上原地重启用引发超时循环。
        hidEventSuppressor.reenableAfterSystemDisable()
        membershipFeature.closeRemoteModes(reason: "voice_started")
        mousePointerMotion.stopAll(reason: "voice_started")
        privateFeature.startVoiceSession()
        cancelTestToneIfNeeded(
            statusMessage: LocalizedMessage("audio.test_tone.blocked_voice_active"),
            logReason: "voice_start"
        )
        let startedAt = Date()
        let source = currentVoiceUsageSource
        let sessionID = UUID()
        voiceAudioDeliveryGeneration &+= 1
        let audioSnapshot = audioOutput.diagnosticSnapshot(
            deliveryGeneration: voiceAudioDeliveryGeneration
        )
        voiceAudioDeliveryDiagnostic = VoiceAudioDeliveryDiagnostic(
            generation: voiceAudioDeliveryGeneration,
            source: source.rawValue,
            outputAtStart: audioSnapshot,
            outputAtObservation: audioSnapshot,
            countersAtStart: audioSnapshot.counters
        )
        activeVoiceSource = source
        settings.recordButtonPress(control: .voice, source: source, at: startedAt)
        voiceSessionStartedAt = startedAt
        settings.beginLocalVoiceUsage(at: startedAt)
        voiceSessionID = sessionID
        if let audioDiagnosticOperationID {
            transcriptDiagnosticOperations.append((sessionID, audioDiagnosticOperationID))
            if transcriptDiagnosticOperations.count > 32 { transcriptDiagnosticOperations.removeFirst() }
        }
        voiceSessionUsageSource = source
        let frontmostApplication = FrontmostApplicationMetadata.current()
        voiceSessionApplicationName = frontmostApplication?.applicationName
        let accessPolicy = settings.transcriptAccessPolicy
        let targetBundleIdentifier = frontmostApplication?.bundleIdentifier ?? ""
        let canCapture = accessPolicy.isAllowed(bundleIdentifier: targetBundleIdentifier)
        let canRecord = accessPolicy.canRecord(bundleIdentifier: targetBundleIdentifier)
        voiceSessionTargetBundleIdentifier = (canCapture || canRecord)
            ? targetBundleIdentifier
            : nil
        if canRecord {
            recordingAssetCoordinator.start(
                sessionID: sessionID,
                startedAt: startedAt,
                source: source,
                applicationMetadata: frontmostApplication,
                diagnosticOperationID: audioDiagnosticOperationID
            )
            if let frontmostApplication {
                AppLogger.shared.write(
                    "RECORDING ASSET application_fallback " +
                        "name_present=\(!frontmostApplication.applicationName.isEmpty) " +
                        "bundle=\(frontmostApplication.bundleIdentifier)"
                )
            } else {
                AppLogger.shared.write("RECORDING ASSET application_fallback unavailable")
            }
        } else {
            AppLogger.shared.write("RECORDING ASSET skipped reason=not_allowed")
        }
        if canCapture {
            transcriptCaptureCoordinator.startSession(
                sessionID: sessionID,
                startedAt: startedAt,
                source: source
            )
        } else {
            AppLogger.shared.write("TRANSCRIPT CAPTURE skipped reason=not_allowed")
        }
        isStreaming = true
        if let activeMobileVoiceSource, activeMobileVoiceSource != .macMicrophone {
            voiceTargetActivityMonitor.start()
        }
    }

    private func endVoiceSessionIfNeeded(flushAudio: Bool = true) {
        guard !bluetoothVoiceActive,
              appleRemoteVoiceDevices.isEmpty,
              !appleRemoteVoiceStopping,
              !chromecastVoiceActive,
              !chromecastVoiceStopping,
              activeMobileVoiceSource == nil,
              isStreaming
        else { return }
        voiceTargetActivityMonitor.stop()
        let endedAt = Date()
        if let voiceSessionStartedAt {
            // The receive path only counts samples; commit the local usage ledger
            // once here so per-batch calendar bookkeeping stays off the realtime path.
            let receivedSamples = voiceAudioDeliveryDiagnostic.receivedSamples
            if receivedSamples > 0 {
                settings.recordLocalVoiceSamples(receivedSamples, endingAt: endedAt)
            }
            settings.recordVoiceDuration(
                endedAt.timeIntervalSince(voiceSessionStartedAt),
                startedAt: voiceSessionStartedAt,
                source: voiceSessionUsageSource ?? .unknown,
                applicationName: voiceSessionApplicationName,
                at: endedAt
            )
            self.voiceSessionStartedAt = nil
        }
        voiceSessionUsageSource = nil
        voiceSessionApplicationName = nil
        voiceSessionTargetBundleIdentifier = nil
        let sessionID = voiceSessionID
        voiceSessionID = nil
        voiceAudioDeliveryDiagnostic.sessionEnded = true
        voiceAudioDeliveryDiagnostic.outputAtObservation = audioOutput.diagnosticSnapshot(
            deliveryGeneration: voiceAudioDeliveryDiagnostic.generation
        )
        isStreaming = false
        activeVoiceSource = nil
        if flushAudio {
            audioOutput.endSession()
        }
        privateFeature.finishVoiceSession()
        transcriptCaptureCoordinator.finishSession(endedAt: endedAt)
        if sessionID != nil {
            recordingAssetCoordinator.finish(endedAt: endedAt)
        }
        // 会话因别的原因结束（用户关闭语音、切换输入源）时，必须让 Chromecast 包内的
        // latched 状态同步清空；否则下一次点按会被误判成「结束」而不是「开始」。
        chromecastFeature.notifyHostVoiceSessionEnded()
        preferredInputSourceMonitor.endVoiceSession()
        defer { resumeXiaomiFnRouteIfNeeded() }
        if audioOutput.pendingVoiceBufferCountForDiagnostics == 0,
           !softwareVoiceKeyCommitWindowPending {
            preferredInputSourceMonitor.finishAfterAudioDrain(reason: "voice_session_end")
            objectWillChange.send()
        }
    }

    private var currentVoiceUsageSource: UsageEventSource {
        if bluetoothVoiceActive || !appleRemoteVoiceDevices.isEmpty || appleRemoteVoiceStopping
            || chromecastVoiceActive || chromecastVoiceStopping {
            return .bluetoothRemote
        }
        switch activeMobileVoiceSource {
        case .nearbyPhone, .nearbyWatch: return .nearbyPhone
        case .web: return .webRemote
        case .macMicrophone: return .unknown
        case nil: return .unknown
        }
    }

    @discardableResult
    private func applyVoiceFunctionMapping(neutralizeVoiceKey: Bool) -> Bool {
        let applied = voiceFunctionMapper.apply(
            suppressPowerKey: false,
            neutralizeVoiceKey: neutralizeVoiceKey,
            preservePowerKeyMapping: true
        )
        if !isStreaming {
            isVoiceTriggerEnabled = applied
            voiceShortcutStatus = LocalizedMessage(
                applied
                    ? "voice_button.status.\(settings.voiceKeyMode.rawValue)_enabled"
                    : "voice_button.status.waiting"
            )
        }
        guard settings.customMappingEnabled else { return true }
        let voiceActive = VoiceMappingHealthPolicy.voiceKeyIsActive(
            isStreaming: isStreaming,
            bluetoothVoiceActive: bluetoothVoiceActive,
            isVoiceKeyHeld: voiceKeyLatch.isHeld,
            isVoiceUsageActive: isVoiceUsageActive || startingXiaomiVoice
        )
        return remoteNativeKeyMapper.prepare(rewriteMatchingMappings: !voiceActive)
    }

    @discardableResult
    private func updateVoiceKeyState(
        streaming: Bool,
        forceSoftware: Bool,
        owner: VoiceFunctionKeyLatch.Owner,
        fnRoute: XiaomiFnRoute? = nil,
        audioDiagnostic: ATVVAudioDiagnostics? = nil,
        failureSink: ((VoiceKeyPressFailure) -> Void)? = nil
    ) -> Bool {
        if streaming {
            beginVoiceInputSessionGeneration()
        } else {
            voiceKeyReleaseGeneration &+= 1
        }
        let releaseGeneration = voiceKeyReleaseGeneration
        let keyDiagnostic = audioDiagnostic ?? (streaming ? nil : heldSoftwareVoiceKeyDiagnostic)
        let edge = streaming ? "down" : "up"
        let mode = streaming
            ? settings.voiceKeyMode
            : (heldVoiceKeyMode ?? pendingVoiceKeyMode ?? settings.voiceKeyMode)
        let autoSwitchEnabled = settings.automaticInputSourceSwitchEnabled
        let softwareFnTap = mode == .function && settings.voiceFnTapModeEnabled
        // The latch owns the software release, even after a disconnect,
        // permission change or input-source restore. Native Fn owns its own up.
        let softwareFnHold = mode == .function && (owner == .bluetooth
            ? XiaomiFnRoute.needsSoftwareHold(route: fnRoute, streaming: streaming, latch: voiceKeyLatch)
            : automaticFnHoldEnabled)
        if streaming, autoSwitchEnabled {
            // Switch before any software-emitted voice key. Generic Fn hold uses
            // neutralized HID mapping + software Fn after source activation;
            // other hardware-mapped paths remain best-effort and log the boundary.
            let canBlockTrigger = forceSoftware || !mode.usesHardwareMapping || softwareFnTap || softwareFnHold
            settings.resolveUpgradeInputSourceIfNeeded()
            let prepared = preferredInputSourceMonitor.beginVoiceSession()
            guard releaseGeneration == voiceKeyReleaseGeneration else {
                AppLogger.shared.write(
                    "VOICE INPUT source_ready_settle result=aborted reason=voice_key_released"
                )
                preferredInputSourceMonitor.endVoiceSession()
                preferredInputSourceMonitor.finishAfterAudioDrain(reason: "source_ready_aborted")
                objectWillChange.send()
                return false
            }
            automaticInputSourceSwitchFailed = !prepared
            if !prepared {
                keyDiagnostic?.softwareKey(
                    edge: edge,
                    mode: mode.rawValue,
                    result: "source_prepare_failed"
                )
                let failureReason = preferredInputSourceMonitor.lastPreparationFailureReason
                    ?? "unknown"
                AppLogger.shared.write(
                    "VOICE INPUT source_prepare_failed mode=\(mode.rawValue) " +
                        "blocked=\(canBlockTrigger) reason=\(failureReason)"
                )
                if canBlockTrigger {
                    failureSink?(.sourcePrepare)
                    return false
                }
            } else {
                if fnRoute == .native, preferredInputSourceMonitor.lastExplicitSessionSwitchedInputSource {
                    AppLogger.shared.write(
                        "VOICE INPUT fn_route phase=late_switch route=native " +
                            "operation_id=\(keyDiagnostic?.operationID ?? 0) retry=false target_response=unknown"
                    )
                }
                if softwareFnHold,
                   preferredInputSourceMonitor.lastExplicitSessionSwitchedInputSource {
                    waitForSoftwareFnSourceReady()
                    guard releaseGeneration == voiceKeyReleaseGeneration else {
                        AppLogger.shared.write(
                            "VOICE INPUT source_ready_settle result=aborted " +
                                "reason=voice_key_released"
                        )
                        preferredInputSourceMonitor.endVoiceSession()
                        preferredInputSourceMonitor.finishAfterAudioDrain(reason: "source_ready_aborted")
                        return false
                    }
                }
                let triggerPath = softwareFnHold
                    ? "software_fn_hold"
                    : softwareFnTap
                        ? "software_fn_tap"
                        : (mode.usesHardwareMapping ? "hardware_mapping" : "software_modifier")
                AppLogger.shared.write(
                    "VOICE INPUT source_ready mode=\(mode.rawValue) trigger=\(triggerPath) " +
                        "source_switched=\(preferredInputSourceMonitor.lastExplicitSessionSwitchedInputSource) " +
                        "fn_neutralized=\(voiceFunctionMapper.isVoiceKeyNeutralized)"
                )
            }
        }
        guard forceSoftware || softwareFnHold || !mode.usesHardwareMapping else {
            keyDiagnostic?.softwareKey(edge: edge, mode: mode.rawValue, result: "hardware_path_unobserved")
            return true
        }
        if VoiceKeyPendingDownPolicy.shouldRejectStart(
            streaming: streaming,
            pendingDown: pendingVoiceKeyMode != nil
        ) {
            keyDiagnostic?.softwareKey(edge: edge, mode: mode.rawValue, result: "pending_down_rejected")
            AppLogger.shared.write(
                "VOICE KEY start_rejected reason=pending_down owner=\(owner)"
            )
            preferredInputSourceMonitor.endVoiceSession()
            preferredInputSourceMonitor.finishAfterAudioDrain(reason: "pending_down_rejected")
            failureSink?(.pendingDown)
            return false
        }
        guard let transition = voiceKeyLatch.transition(
            streaming: streaming,
            owner: owner
        ) else {
            keyDiagnostic?.softwareKey(edge: edge, mode: mode.rawValue, result: "shared_latch_no_event")
            return true
        }
        let shouldHold = transition == .press
        if shouldHold, mode != .function, !autoSwitchEnabled {
            pendingVoiceKeyMode = mode
            if owner == .bluetooth {
                pendingCommandVoiceAudioDiagnostic = keyDiagnostic
                pendingCommandVoiceAudio.begin()
            }
        }
        if !shouldHold, mode != .function,
           heldVoiceKeyMode == nil, pendingVoiceKeyMode != nil {
            keyDiagnostic?.softwareKey(edge: edge, mode: mode.rawValue, result: "pending_down_cancelled")
            pendingVoiceKeyMode = nil
            if owner == .bluetooth {
                cancelPendingCommandVoiceAudio(reason: "pending_down_cancelled")
            }
            preferredInputSourceMonitor.endVoiceSession()
            preferredInputSourceMonitor.finishAfterAudioDrain(reason: "pending_down_cancelled")
            isVoiceTriggerEnabled = true
            AppLogger.shared.write(
                "VOICE KEY mode=\(mode.rawValue) pending_down_cancelled"
            )
            return true
        }
        let softwareFnAttemptStartedAt = ProcessInfo.processInfo.systemUptime
        guard KeyboardInjector.setVoiceKeyPressed(mode, isPressed: shouldHold) else {
            keyDiagnostic?.softwareKey(edge: edge, mode: mode.rawValue, result: "event_submit_failed")
            if shouldHold {
                pendingVoiceKeyMode = nil
                if owner == .bluetooth {
                    cancelPendingCommandVoiceAudio(reason: "event_submit_failed")
                }
                preferredInputSourceMonitor.endVoiceSession()
                preferredInputSourceMonitor.finishAfterAudioDrain(reason: "event_submit_failed")
            }
            voiceKeyLatch.rollback(transition, owner: owner)
            AppLogger.shared.write(
                "VOICE KEY \(mode.rawValue) \(shouldHold ? "DOWN" : "UP") failed"
            )
            // `CGEvent` 构造几乎不会失败；这里返回 false 基本等价于辅助功能没生效。
            failureSink?(KeyboardInjector.isAccessibilityTrusted ? .injectFailed : .injectDenied)
            return false
        }
        keyDiagnostic?.softwareKey(edge: edge, mode: mode.rawValue, result: "event_submitted")
        if streaming, shouldHold, softwareFnHold, automaticFnHoldEnabled, owner == .bluetooth {
            let recovery = SoftwareFnTriggerRecoveryPolicy.begin(
                operationID: keyDiagnostic?.operationID ?? 0,
                at: softwareFnAttemptStartedAt
            )
            softwareFnTriggerRecovery = recovery
            bluetoothVoiceStartAudioGate.gate.extendWait(
                to: SoftwareFnTriggerRecoveryPolicy.extendedMaximumWait
            )
        }
        if !streaming, !shouldHold {
            recordSoftwareVoiceKeyReleaseIfNeeded(mode: mode)
        }
        if softwareFnHold {
            AppLogger.shared.write(
                "VOICE INPUT fn_hold phase=\(shouldHold ? "triggered" : "released") " +
                    "result=event_submitted source=software mode=fn"
            )
        }
        heldSoftwareVoiceKeyDiagnostic = shouldHold ? keyDiagnostic : nil
        if !shouldHold, settings.automaticInputSourceSwitchEnabled || mode != .function {
            preferredInputSourceMonitor.endVoiceSession()
        }
        if shouldHold {
            pendingVoiceKeyMode = nil
            heldVoiceKeyMode = mode
        } else {
            heldVoiceKeyMode = nil
        }
        isVoiceTriggerEnabled = !shouldHold
        voiceShortcutStatus = LocalizedMessage(
            shouldHold
                ? "voice_button.status.\(mode.rawValue)_pressed"
                : "voice_button.status.\(mode.rawValue)_released"
        )
        let eventType = KeyboardInjector.keyStateEventTypeName(
            for: mode.keyCode,
            isDown: shouldHold
        )
        AppLogger.shared.write(
            "VOICE KEY mode=\(mode.rawValue) edge=\(shouldHold ? "down" : "up") " +
                "result=event_submitted event_type=\(eventType) " +
                "event_flags=\(ShortcutEventSequence.diagnosticFlags(shouldHold ? mode.eventFlags : [])) " +
                "target_response=unknown"
        )
        return true
    }

    private func forceHardwareVoiceKeyRelease(
        mode: VoiceKeyMode,
        audioDiagnostic: ATVVAudioDiagnostics?
    ) {
        guard mode.usesHardwareMapping else { return }
        let submitted = KeyboardInjector.setVoiceKeyPressed(mode, isPressed: false)
        if submitted {
            audioDiagnostic?.softwareKey(edge: "up", mode: mode.rawValue, result: "event_submitted")
            AppLogger.shared.write(
                "VOICE KEY mode=\(mode.rawValue) edge=up result=event_submitted " +
                    "reason=remote_timeout_commit target_response=unknown"
            )
        } else {
            audioDiagnostic?.softwareKey(edge: "up", mode: mode.rawValue, result: "event_submit_failed")
            AppLogger.shared.write(
                "VOICE KEY mode=\(mode.rawValue) edge=up failed reason=remote_timeout_commit"
            )
        }
    }

    @discardableResult
    private func releaseVoiceKeyIfNeeded(
        owner: VoiceFunctionKeyLatch.Owner,
        forceSoftware: Bool,
        audioDiagnostic: ATVVAudioDiagnostics? = nil
    ) -> Bool {
        guard !updateVoiceKeyState(
            streaming: false,
            forceSoftware: forceSoftware,
            owner: owner,
            audioDiagnostic: audioDiagnostic
        ) else { return true }
        return releaseVoiceKeyIfNeeded(audioDiagnostic: audioDiagnostic)
    }

    @discardableResult
    private func releaseVoiceKeyIfNeeded(audioDiagnostic: ATVVAudioDiagnostics? = nil) -> Bool {
        let keyDiagnostic = audioDiagnostic ?? heldSoftwareVoiceKeyDiagnostic
        guard voiceKeyLatch.isHeld else {
            heldVoiceKeyMode = nil
            pendingVoiceKeyMode = nil
            cancelPendingCommandVoiceAudio(reason: "no_held_key")
            heldSoftwareVoiceKeyDiagnostic = nil
            return true
        }
        guard let heldVoiceKeyMode else {
            guard pendingVoiceKeyMode != nil else { return false }
            voiceKeyLatch.reset()
            pendingVoiceKeyMode = nil
            cancelPendingCommandVoiceAudio(reason: "forced_release")
            isVoiceTriggerEnabled = true
            keyDiagnostic?.softwareKey(edge: "up", mode: "unknown", result: "pending_down_cancelled")
            heldSoftwareVoiceKeyDiagnostic = nil
            AppLogger.shared.write("VOICE KEY pending_down_cancelled reason=forced_release")
            return true
        }

        var forcedAfterPermissionChange = false
        var released = KeyboardInjector.setVoiceKeyPressed(
            heldVoiceKeyMode,
            isPressed: false
        )
        if !released {
            forcedAfterPermissionChange = true
            released = KeyboardInjector.setVoiceKeyPressed(
                heldVoiceKeyMode,
                isPressed: false,
                accessibilityTrusted: { true }
            )
        }
        guard released else {
            keyDiagnostic?.softwareKey(edge: "up", mode: heldVoiceKeyMode.rawValue, result: "event_submit_failed")
            return false
        }
        keyDiagnostic?.softwareKey(edge: "up", mode: heldVoiceKeyMode.rawValue, result: "event_submitted")
        heldSoftwareVoiceKeyDiagnostic = nil
        recordSoftwareVoiceKeyReleaseIfNeeded(mode: heldVoiceKeyMode)

        voiceKeyLatch.reset()
        self.heldVoiceKeyMode = nil
        if settings.automaticInputSourceSwitchEnabled || heldVoiceKeyMode != .function {
            preferredInputSourceMonitor.endVoiceSession()
        }
        isVoiceTriggerEnabled = true
        voiceShortcutStatus = LocalizedMessage(
            "voice_button.status.\(heldVoiceKeyMode.rawValue)_released"
        )
        let eventType = KeyboardInjector.keyStateEventTypeName(
            for: heldVoiceKeyMode.keyCode,
            isDown: false
        )
        AppLogger.shared.write(
            "VOICE KEY mode=\(heldVoiceKeyMode.rawValue) edge=up " +
                "result=event_submitted event_type=\(eventType) event_flags=0 target_response=unknown" +
                (forcedAfterPermissionChange ? " forced_after_permission_change=true" : "")
        )
        return true
    }

    /// 苹果遥控器自报能力的日志标记（真机核对用）。
    private static func describeSiri(_ declared: SiriRemoteDeclaredCapabilities) -> String {
        var names: [String] = []
        if declared.contains(.controlEdges) { names.append("control_edges") }
        if declared.contains(.touchSurface) { names.append("touch_surface") }
        if declared.contains(.continuousScroll) { names.append("continuous_scroll") }
        if declared.contains(.voiceStream) { names.append("voice_stream") }
        if declared.contains(.batteryLevel) { names.append("battery_level") }
        if declared.contains(.powerState) { names.append("power_state") }
        return names.isEmpty ? "none" : names.joined(separator: "+")
    }

    // MARK: - Chromecast 硬件（可选私有包）
    //
    // 与 Siri Remote 链路完全隔离：独立 owner（`.chromecast`）、独立会话与排空操作号，
    // 一方结束不会取消另一方。私有包缺失时本段全部不会被编译进来。

    /// 设置页 Chromecast 面板的改动立即作用于运行时。
    ///
    /// 公开兼容构建不包含私有链路，只保留设置模型供界面读取；私有链路启用时同步运行时。
    /// 开关决定链路启停、模式决定语音键语义，二者都不能等下次启动才生效：
    /// 否则界面显示「按住说话」而运行时仍按「点按开关」处理，真机验收会得出错误结论。
    func applyChromecastSettings() {
        #if SAYALL_CHROMECAST_ENABLED
        syncChromecastRuntimeState()
        #endif
    }

    /// 生效的语音模式：设备**自报**不支持「按一次收音」时，即使设置里存着 toggle 也按「按住说话」执行。
    /// 这样能力不足的型号不会因为一份历史设置而走进它做不到的路径（设置里的原值保留，不静默改写）。
    var effectiveChromecastVoiceMode: ChromecastVoiceMode {
        let declared = chromecastDeclaredCapabilities
        guard !declared.isEmpty, !declared.contains(.toggleVoiceGesture) else {
            return settings.chromecastVoiceMode
        }
        return .hold
    }

    // MARK: - 通用语音会话状态协调

    private func syncVoiceInputActivityMonitoring() {
        guard ChromecastFeatureIntegration.isPackageIncluded,
              started,
              settings.chromecastEnabled
        else {
            if voiceInputActivityMonitoring {
                voiceInputActivityMonitor.stop()
                voiceInputActivityMonitoring = false
                voiceSessionReconciler.reset(reason: "monitoring_stopped")
            }
            return
        }
        guard !voiceInputActivityMonitoring else { return }
        _ = voiceSessionReconciler
        voiceInputActivityMonitor.start()
        voiceInputActivityMonitoring = true
    }

    private func handleVoiceInputActivityChange(_ snapshot: VoiceInputActivitySnapshot) {
        voiceSessionReconciler.activityDidChange(snapshot, source: "coreaudio")
    }

    /// 开始路径只消费后台监听维护的最新样本，不在主线程做 CoreAudio HAL 查询。
    private func currentVoiceActivityForStartDecision() -> VoiceInputActivitySnapshot {
        voiceInputActivityMonitor.latestObservedSnapshot
    }

    private func handleVoiceSessionEffect(_ effect: VoiceSessionReconciliationEffect) {
        switch effect {
        case let .startTimedOut(identity):
            #if SAYALL_CHROMECAST_ENABLED
            guard identity.source == "chromecast",
                  activeChromecastVoiceOperationID == identity.operationID
            else { break }
            let applyTimeout: (VoiceInputActivitySnapshot) -> Void = { [weak self] snapshot in
                guard let self else { return }
                guard case let .uncertain(currentIdentity, .start) = self.voiceSessionReconciler.state,
                      currentIdentity == identity
                else { return }
                if snapshot.targetDeviceActive {
                    // 超时瞬间工具其实已经开始：恢复为 Recording，不能切断刚建立的录音。
                    self.voiceSessionReconciler.activityDidChange(
                        snapshot,
                        source: "timeout_recheck"
                    )
                    return
                }
                self.releaseChromecastVoiceKeyAfterStartTimeout(
                    operationID: identity.operationID,
                    source: identity.source
                )
                if !self.chromecastVoiceStopping,
                   self.chromecastVoiceActive || self.pendingChromecastVoiceStart {
                    AppLogger.shared.write(
                        "CHROMECAST VOICE phase=ended result=start_timeout " +
                            "operation_id=\(identity.operationID)"
                    )
                    self.endChromecastVoice(reason: .cancelled("start_timeout"))
                }
            }
            let latest = voiceInputActivityMonitor.latestObservedSnapshot
            if latest.targetDeviceActive {
                applyTimeout(latest)
            } else {
                voiceInputActivityMonitor.readActivityNow(completion: applyTimeout)
            }
            #endif
        case let .stopTimedOut(identity):
            #if SAYALL_CHROMECAST_ENABLED
            if identity.source == "chromecast" {
                AppLogger.shared.write(
                    "CHROMECAST VOICE phase=uncertain result=stop_timeout " +
                        "operation_id=\(identity.operationID) action=user_stop_again"
                )
            }
            #endif
        case let .externalStopObserved(identity):
            #if SAYALL_CHROMECAST_ENABLED
            if identity.source == "chromecast",
               activeChromecastVoiceOperationID == identity.operationID,
               !chromecastVoiceStopping,
               chromecastVoiceActive || pendingChromecastVoiceStart {
                AppLogger.shared.write(
                    "CHROMECAST VOICE phase=ended result=external_stop " +
                        "operation_id=\(identity.operationID)"
                )
                endChromecastVoice(reason: .cancelled("external_stop"))
            }
            #endif
        case let .recoveredIdle(identity):
            #if SAYALL_CHROMECAST_ENABLED
            if identity.source == "chromecast",
               activeChromecastVoiceOperationID == identity.operationID,
               !chromecastVoiceStopping,
               chromecastVoiceActive || pendingChromecastVoiceStart {
                AppLogger.shared.write(
                    "CHROMECAST VOICE phase=ended result=tool_inactive " +
                        "operation_id=\(identity.operationID)"
                )
                endChromecastVoice(reason: .cancelled("tool_inactive"))
            }
            #endif
        case .deviceMismatchObserved:
            #if SAYALL_CHROMECAST_ENABLED
            if chromecastVoiceActive || pendingChromecastVoiceStart {
                let operationID = activeChromecastVoiceOperationID ?? "none"
                AppLogger.shared.write(
                    "CHROMECAST VOICE phase=attention result=check_input_device " +
                        "operation_id=\(operationID)"
                )
            }
            #endif
        default:
            break
        }
    }

    #if SAYALL_CHROMECAST_ENABLED
    /// 设置页「重新连接」。
    func reconnectChromecast() {
        chromecastFeature.reconnect()
    }

    /// 按设置页开关启停 Chromecast 运行时。幂等，可安全重复调用。
    private func syncChromecastRuntimeState() {
        guard started else { return }
        syncVoiceInputActivityMonitoring()
        chromecastFeature.setVoiceMode(effectiveChromecastVoiceMode)
        // 映射总开关决定 HID 通道是否独占设备：它必须即时生效，否则界面上「已开启映射」
        // 而系统仍在消费这些按键，用户会以为映射没生效。
        chromecastFeature.setControlMappingEnabled(settings.customMappingEnabled)
        if settings.chromecastEnabled {
            chromecastFeature.start()
        } else {
            chromecastFeature.stop()
            chromecastStatus = .disabled
        }
    }

    private func handleChromecastStatusChange(_ status: ChromecastLinkStatus) {
        // 用户关闭开关后链路回调仍可能上报 disconnected，此时保持「未启用」。
        if !settings.chromecastEnabled, !status.isActive {
            chromecastStatus = .disabled
            endChromecastVoice(reason: .hostStop)
            disconnectChromecastProfile(reason: "feature_disabled")
            return
        }
        chromecastStatus = status
        refreshChromecastHIDPresence()
        AppLogger.shared.write("CHROMECAST LINK state=\(status)")
        if case let .connected(displayName) = status {
            let profileID = ensureChromecastProfile()
            if let name = RemoteDeviceNamePolicy.observedSystemName(from: displayName) {
                remoteSystemDeviceNames[profileID] = name
                settings.updateRemoteProfileSystemName(profileID, name: name)
            }
            // 与苹果遥控器一致：链路一可用就注册档案，按键页的设备选择器里立刻能选到它。
            AppLogger.shared.write("CHROMECAST REMOTE phase=completed result=profile_ready")
            // 音频出口预热：否则首次按键要在「按下」的同时做一轮 REBIND（真机实测 ~30ms），
            // 更关键的是根因 #4 那种「引擎在 startup 时没起来且无人修复」的竞态会在按键瞬间
            // 才暴露（enqueue_failures 全量丢弃）。链路就绪即准备好出口，按键时只剩纯音频往返。
            ensureVirtualAudioOutputReady(reason: "chromecast_link_ready")
        } else {
            disconnectChromecastProfile(reason: "link_unavailable")
        }
        switch status {
        case .disconnected, .unauthorized, .unsupported:
            // 链路在可用之后丢失，或型号被判为不支持：必须结束活动收音并释放 owner。
            endChromecastVoice(reason: .cancelled("link_unavailable"))
        default:
            break
        }
    }

    /// 链路不再可用时把档案从「已连接」里摘掉，但保留档案本身（用户的映射不能跟着丢）。
    private func disconnectChromecastProfile(reason: String) {
        guard !connectedChromecastProfileIDs.isEmpty else { return }
        connectedChromecastProfileIDs.removeAll()
        if let profileID = chromecastProfileID {
            membershipFeature.resetRemoteModes(source: "chromecast:\(profileID.uuidString)")
            membershipFeature.resetCommonPhrases(source: "chromecast:\(profileID.uuidString)")
        }
        resetChromecastButtonState(reason: reason)
        refreshBluetoothPresentation()
    }

    /// 私有包只提供 `isHIDRemotePresent` 快照，没有可靠的 presence 回调。
    /// 在链路状态变化和按键事件到达时刷新缓存，让卡片与真实按键通道同步。
    private func refreshChromecastHIDPresence() {
        let present = chromecastFeature.isHIDRemotePresent
        guard chromecastHIDIsPresent != present else { return }
        chromecastHIDIsPresent = present
        objectWillChange.send()
        logRemoteCardStatusChanges()
        AppLogger.shared.write("CHROMECAST HID DEVICE present=\(present) source=snapshot")
    }

    private func logChromecastSustain() {
        AppLogger.shared.write(
            "CHROMECAST VOICE phase=sustain result=no_visible_change"
        )
    }

    // MARK: 语音键驱动（长按式 vs 点按式目标工具）
    //
    // 目标工具分两类，语音键的语义必须跟着分（见 `ChromecastFunctionKeyDrive`）：
    // 长按式（语音输入工具「长按模式」）按住—松开；点按式（语音输入工具「免按模式」、Typeless）只认按下，
    // 必须「开始一次点按、结束再一次点按」。依据来自历史外部现场 Fn 探针。

    /// 「开始那次点按」的延迟松开（仅点按式驱动使用）。
    private var chromecastFunctionKeyTapRelease: DispatchWorkItem?
    private var chromecastFunctionKeyTapReleaseGeneration: UInt64 = 0
    /// 一次点按的按下时长：与小米蓝牙链路的 `VoiceFnTapSessionController` 保持一致。
    private static let chromecastFunctionKeyTapDuration: TimeInterval = 0.12

    /// 当前应使用的驱动方式：由遥控器自己的语音模式 + 目标工具是否支持长按推导（见能力矩阵）。
    private var chromecastFunctionKeyDrive: ChromecastFunctionKeyDrive {
        .resolve(
            voiceMode: effectiveChromecastVoiceMode,
            toolSupportsHoldVoiceRecording: settings.onboardingVoiceTool
                .supportsHoldVoiceRecording
        )
    }

    /// 自报能力的日志标记（真机核对用）。
    private static func describe(_ declared: ChromecastDeclaredCapabilities) -> String {
        var names: [String] = []
        if declared.contains(.controlEdges) { names.append("control_edges") }
        if declared.contains(.voiceStream) { names.append("voice_stream") }
        if declared.contains(.touchSurface) { names.append("touch_surface") }
        if declared.contains(.battery) { names.append("battery") }
        if declared.contains(.toggleVoiceGesture) { names.append("toggle_voice") }
        return names.isEmpty ? "none" : names.joined(separator: "+")
    }

    /// 开始收音时驱动语音键。返回 false 表示按下失败（调用方按既有逻辑报失败）。
    @discardableResult
    private func beginChromecastFunctionKeyDrive(operationID: String) -> Bool {
        let drive = chromecastFunctionKeyDrive
        if drive.startEvents.contains(.press) {
            guard updateVoiceKeyState(
                streaming: true,
                forceSoftware: true,
                owner: .chromecast
            ) else { return false }
        }
        guard drive.startEvents.contains(.release) else {
            AppLogger.shared.write(
                "CHROMECAST VOICE fn_drive=hold phase=start_press result=submitted " +
                    "operation_id=\(operationID)"
            )
            return true
        }
        // 点按式：延迟一个按下时长后松开，把「长按」变成一次点按。
        // 不这样做的话 Fn 修饰位会在整个会话期间被按住，用户此时打字会变成 Fn 组合键。
        AppLogger.shared.write(
            "CHROMECAST VOICE fn_drive=taps phase=start_tap release_after_ms="
                + "\(Int(Self.chromecastFunctionKeyTapDuration * 1_000)) " +
                "operation_id=\(operationID)"
        )
        scheduleChromecastFunctionKeyTapRelease(operationID: operationID)
        return true
    }

    /// 结束收音时驱动语音键。点按式工具必须再收到一次**按下 + 松开**才结束（松开对它是空操作）。
    /// 返回值沿用既有判据：松开是否成功（`phase=completed result=stopped|release_failed`）。
    ///
    /// `sendStopPress == false` 只结束按键状态、不发送停止点按：用于 CoreAudio 已确认空闲，
    /// 或开始超时后仍需释放修饰键的场景。开始短按的延迟松开未完成时，会先同步完成松开，
    /// 再发送停止短按，避免两个短按重叠或留下按住的修饰键。
    @discardableResult
    private func finishChromecastFunctionKeyDrive(sendStopPress: Bool) -> Bool {
        let drive = chromecastFunctionKeyDrive
        let operationID = activeChromecastVoiceOperationID ?? "none"
        cancelChromecastFunctionKeyTapRelease()
        let wasHeld = voiceKeyLatch.contains(.chromecast)
        // 先完成仍处于按下状态的开始短按（或按住模式的松开）。
        if wasHeld {
            _ = releaseVoiceKeyIfNeeded(owner: .chromecast, forceSoftware: true)
        }
        if sendStopPress, drive.stopEvents.contains(.press) {
            let pressed = updateVoiceKeyState(
                streaming: true,
                forceSoftware: true,
                owner: .chromecast
            )
            AppLogger.shared.write(
                "CHROMECAST VOICE fn_drive=taps phase=stop_tap pressed=\(pressed) " +
                    "operation_id=\(operationID)"
            )
        } else if sendStopPress, !wasHeld, drive.stopEvents.contains(.release) {
            // 停止超时重试时按住式的键已经松开；先按下再松开，才能重新发送一次停止手势。
            let pressed = updateVoiceKeyState(
                streaming: true,
                forceSoftware: true,
                owner: .chromecast
            )
            AppLogger.shared.write(
                "CHROMECAST VOICE fn_drive=hold phase=stop_retap pressed=\(pressed) " +
                    "operation_id=\(operationID)"
            )
        } else if !sendStopPress, drive == .taps {
            AppLogger.shared.write(
                "CHROMECAST VOICE fn_drive=taps phase=stop_skipped result=already_inactive " +
                    "operation_id=\(operationID)"
            )
        }
        return releaseVoiceKeyIfNeeded(owner: .chromecast, forceSoftware: true)
    }

    private func releaseChromecastVoiceKeyAfterStartTimeout(
        operationID: String,
        source: String
    ) {
        guard source == "chromecast", activeChromecastVoiceOperationID == operationID else { return }
        let hadPendingTapRelease = chromecastFunctionKeyTapRelease != nil
        let ownedKey = voiceKeyLatch.contains(.chromecast)
        cancelChromecastFunctionKeyTapRelease()
        guard ownedKey || hadPendingTapRelease else {
            AppLogger.shared.write(
                "CHROMECAST VOICE phase=start_timeout result=not_held " +
                    "operation_id=\(operationID)"
            )
            return
        }
        let released = releaseVoiceKeyIfNeeded(owner: .chromecast, forceSoftware: true)
        AppLogger.shared.write(
            "CHROMECAST VOICE phase=start_timeout result=\(released ? "released" : "release_failed") " +
                "operation_id=\(operationID)"
        )
    }

    private func cancelChromecastFunctionKeyTapRelease() {
        chromecastFunctionKeyTapReleaseGeneration &+= 1
        chromecastFunctionKeyTapRelease?.cancel()
        chromecastFunctionKeyTapRelease = nil
    }

    private func scheduleChromecastFunctionKeyTapRelease(operationID: String) {
        cancelChromecastFunctionKeyTapRelease()
        let generation = chromecastFunctionKeyTapReleaseGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.chromecastFunctionKeyTapReleaseGeneration == generation,
                  self.activeChromecastVoiceOperationID == operationID
            else { return }
            self.chromecastFunctionKeyTapRelease = nil
            _ = self.releaseVoiceKeyIfNeeded(owner: .chromecast, forceSoftware: true)
            AppLogger.shared.write(
                "CHROMECAST VOICE fn_drive=taps phase=start_released " +
                    "operation_id=\(operationID)"
            )
        }
        chromecastFunctionKeyTapRelease = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.chromecastFunctionKeyTapDuration,
            execute: work
        )
    }

    /// 预卷缓冲：会话开头 prerollDelay 秒的音频先攒后灌（见 receiveChromecastAudio 注释）。
    private var chromecastAudioPrerollOpenedAt: TimeInterval?
    private var chromecastAudioPrerollBatches: [[Int16]] = []
    /// 语音输入工具从语音键到打开输入流实测 0~0.7s（TRANSCRIPT target_ready retry=false/true 两例）。
    /// 0.5s 覆盖中位情形：开读窗口的丢失从最坏 ~0.4s 压到 ~0.1s，代价是识别出字整体晚 0.5s。
    private static let chromecastAudioPrerollDelay: TimeInterval = 0.5

    // MARK: - 静默提示

    /// 会话开始时启动每秒检查。旧会话的音频时刻不能拿来判断新会话。
    private func startChromecastSilenceMonitoring() {
        stopChromecastSilenceMonitoring(closeNotice: true, reason: "session_restart")
        chromecastSilenceTracker.beginSession()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.checkChromecastSilence()
        }
        // `.common` 才能在菜单、拖拽等交互模式下继续走。
        RunLoop.main.add(timer, forMode: .common)
        chromecastSilenceTimer = timer
    }

    private func stopChromecastSilenceMonitoring(closeNotice: Bool, reason: String) {
        chromecastSilenceTimer?.invalidate()
        chromecastSilenceTimer = nil
        chromecastSilenceTracker.endSession()
        if closeNotice {
            chromecastSilenceNotice?.dismiss(reason: reason)
        }
    }

    private func checkChromecastSilence() {
        guard chromecastVoiceActive || pendingChromecastVoiceStart else {
            stopChromecastSilenceMonitoring(closeNotice: true, reason: "session_inactive")
            return
        }
        guard chromecastSilenceTracker.consumePresentationIfDue(
            now: ProcessInfo.processInfo.systemUptime
        ) else { return }
        let localization = LocalizationStore(settings: settings)
        let notice = chromecastSilenceNotice ?? {
            let created = VoiceSilenceNoticeController { message in
                AppLogger.shared.write(message)
            }
            chromecastSilenceNotice = created
            return created
        }()
        notice.present(
            title: localization.text("voice_silence_notice.title"),
            text: String(
                format: localization.text("voice_silence_notice.text"),
                Int(VoiceSilenceNoticeTracker.silenceThreshold)
            )
        )
    }

    private func clearChromecastVoiceStartState(shouldStartConfiguration: Bool) {
        chromecastVoiceActive = false
        isChromecastVoiceActive = false
        activeChromecastVoiceOperationID = nil
        activeChromecastVoiceStartedAt = nil
        if shouldStartConfiguration {
            pendingChromecastVoiceStart = false
            pendingChromecastVoiceAudio.cancel()
        }
    }

    private func isResumableChromecastVoiceSession() -> Bool {
        guard let activeOperationID = activeChromecastVoiceOperationID,
              case let .recording(identity) = voiceSessionReconciler.state
        else { return false }
        return identity.source == "chromecast" && identity.operationID == activeOperationID
    }

    private func abandonDrainingChromecastVoiceForNewSession() {
        let operationID = activeChromecastVoiceOperationID ?? "none"
        chromecastVoiceStopOperation &+= 1
        chromecastVoiceStopping = false
        chromecastVoiceActive = false
        isChromecastVoiceActive = false
        audioOutput.cancelPendingDrain()
        activeChromecastVoiceOperationID = nil
        activeChromecastVoiceStartedAt = nil
        _ = finishChromecastFunctionKeyDrive(sendStopPress: false)
        AppLogger.shared.write(
            "CHROMECAST VOICE phase=restarted operation_id=\(operationID) " +
                "reason=session_not_recording"
        )
    }

    /// `Uncertain(start|stop)` 下再次按键时先在后台复核 CoreAudio，避免用旧样本误发开始或停止键。
    /// 停止超时且仍活跃时只重试一次停止；已空闲或开始超时则回到正常开始路径并复用本次复核结果。
    private func scheduleChromecastUncertainRecheckIfNeeded(hasFreshActivity: Bool) -> Bool {
        guard !hasFreshActivity,
              case let .uncertain(identity, _) = voiceSessionReconciler.state,
              identity.source == "chromecast"
        else { return false }
        guard !chromecastUncertainRecheckInFlight else { return true }
        chromecastUncertainRecheckInFlight = true
        voiceInputActivityMonitor.readActivityNow { [weak self] activity in
            guard let self else { return }
            self.chromecastUncertainRecheckInFlight = false
            guard self.started, !self.chromecastVoiceStopping else { return }
            guard case let .uncertain(current, currentOrigin) = self.voiceSessionReconciler.state,
                  current == identity
            else {
                if self.voiceSessionReconciler.state == .idle
                    || self.voiceSessionReconciler.state == .externalActive {
                    self.beginChromecastVoice(startActivityOverride: activity)
                }
                return
            }
            guard currentOrigin == .stop else {
                self.beginChromecastVoice(startActivityOverride: activity)
                return
            }
            let decision = self.voiceSessionReconciler.stopSession(
                operationID: identity.operationID,
                source: identity.source,
                activity: activity
            )
            guard decision == .sendStop else {
                self.beginChromecastVoice(startActivityOverride: activity)
                return
            }
            let released = self.finishChromecastFunctionKeyDrive(sendStopPress: true)
            AppLogger.shared.write(
                "CHROMECAST VOICE phase=stop_retry " +
                    "operation_id=\(identity.operationID) " +
                    "result=\(released ? "sent" : "release_failed")"
            )
            // 本次按键只用于结束仍活跃的工具；让 Chromecast 包回到未收音状态，避免残留 latched。
            DispatchQueue.main.async { [weak self] in
                self?.chromecastFeature.notifyHostVoiceSessionEnded()
            }
        }
        return true
    }

    private func beginChromecastVoice(startActivityOverride: VoiceInputActivitySnapshot? = nil) {
        guard !macMicrophoneState.isActive else {
            AppLogger.shared.write(
                "CHROMECAST VOICE phase=rejected reason=mac_microphone_busy " +
                    "operation_id=\(activeChromecastVoiceOperationID ?? "none")"
            )
            return
        }
        guard ChromecastFeatureIntegration.isPackageIncluded, settings.chromecastEnabled else {
            return
        }
        guard !pendingChromecastVoiceStart else { return }
        if chromecastVoiceStopping {
            if isResumableChromecastVoiceSession() {
                // 快速再按：旧会话仍在录音，取消排空并续用，避免尾音被截断。
                chromecastVoiceStopOperation &+= 1
                chromecastVoiceStopping = false
                chromecastVoiceActive = true
                isChromecastVoiceActive = true
                audioOutput.cancelPendingDrain()
                let resumedOperationID = activeChromecastVoiceOperationID ?? "none"
                if let operationID = activeChromecastVoiceOperationID {
                    recordPublicDiagnosticEvent(
                        operationID: operationID,
                        component: "voice",
                        action: "session",
                        phase: "started",
                        result: "resumed",
                        reason: "rapid_repress",
                        source: "chromecast",
                        remoteModelFamily: "chromecast"
                    )
                }
                AppLogger.shared.write(
                    "CHROMECAST VOICE phase=resumed result=continued_session " +
                        "reason=rapid_repress operation_id=\(resumedOperationID)"
                )
                return
            }
            if case let .starting(identity) = voiceSessionReconciler.state,
               identity.operationID == activeChromecastVoiceOperationID {
                voiceSessionReconciler.reset(reason: "restarted_during_start")
            }
            abandonDrainingChromecastVoiceForNewSession()
        }
        if scheduleChromecastUncertainRecheckIfNeeded(
            hasFreshActivity: startActivityOverride != nil
        ) { return }
        guard !chromecastVoiceActive || startActivityOverride != nil else { return }
        let outputReadyAtStart = audioOutput.isReadyForTestTone
        var shouldStartConfiguration = false
        if !outputReadyAtStart {
            shouldStartConfiguration = true
            pendingChromecastVoiceStart = true
            pendingChromecastVoiceAudio.begin()
        }
        chromecastVoiceOperationCounter &+= 1
        let operationID = "chromecast_voice_\(chromecastVoiceOperationCounter)"
        chromecastAudioBatchCount = 0
        chromecastAudioSampleCount = 0
        chromecastAudioEnqueueFailureCount = 0
        loggedChromecastInactiveAudioDrop = false
        loggedChromecastAudioDevice = false
        chromecastAudioPrerollOpenedAt = ProcessInfo.processInfo.systemUptime
        chromecastAudioPrerollBatches = []
        if outputReadyAtStart {
            guard ensureVirtualAudioOutputReady(reason: "chromecast_voice_start") else {
                AppLogger.shared.write(
                    "CHROMECAST VOICE phase=failed result=audio_output_unavailable " +
                        "operation_id=\(operationID) route=MiRemoteV_2ch"
                )
                recordPublicDiagnosticEvent(
                    operationID: operationID,
                    component: "voice",
                    action: "session",
                    phase: "failed",
                    result: "failed",
                    reason: "audio_output_unavailable",
                    source: "chromecast",
                    remoteModelFamily: "chromecast"
                )
                return
            }
        }
        // Mark the session active before scheduling the tap release. The
        // delayed release checks this state; setting it afterwards leaves Fn
        // pressed and the target voice tool never sees a complete tap.
        chromecastVoiceActive = true
        isChromecastVoiceActive = true
        activeChromecastVoiceOperationID = operationID
        activeChromecastVoiceStartedAt = Date()
        let drive = chromecastFunctionKeyDrive
        let startActivity = startActivityOverride ?? currentVoiceActivityForStartDecision()
        let startDecision = voiceSessionReconciler.startSession(
            operationID: operationID,
            source: "chromecast",
            canAdoptActive: drive.stopEvents.contains(.press),
            activity: startActivity
        )
        if startDecision == .busy || startDecision == .ignored || startDecision == .retryStop {
            clearChromecastVoiceStartState(shouldStartConfiguration: shouldStartConfiguration)
            AppLogger.shared.write(
                "CHROMECAST VOICE phase=rejected result=voice_session_busy " +
                    "operation_id=\(operationID)"
            )
            recordPublicDiagnosticEvent(
                operationID: operationID,
                component: "voice",
                action: "session",
                phase: "rejected",
                result: "busy",
                reason: "voice_session_busy",
                source: "chromecast",
                remoteModelFamily: "chromecast"
            )
            return
        }
        if startDecision == .adoptActive {
            // 外部工具已经在使用 SayAll：采纳现有录音，不再发送开始快捷键。
            AppLogger.shared.write(
                "CHROMECAST VOICE fn_drive=adopt phase=start_skipped " +
                    "operation_id=\(operationID) result=target_already_active"
            )
        } else {
            guard beginChromecastFunctionKeyDrive(operationID: operationID) else {
                voiceSessionReconciler.abandonSession(
                    operationID: operationID,
                    source: "chromecast",
                    reason: "voice_key_press_failed"
                )
                clearChromecastVoiceStartState(shouldStartConfiguration: shouldStartConfiguration)
                AppLogger.shared.write(
                    "CHROMECAST VOICE phase=failed result=voice_key_press_failed " +
                        "operation_id=\(operationID)"
                )
                recordPublicDiagnosticEvent(
                    operationID: operationID,
                    component: "voice",
                    action: "session",
                    phase: "failed",
                    result: "failed",
                    reason: "voice_key_press_failed",
                    source: "chromecast",
                    remoteModelFamily: "chromecast"
                )
                return
            }
        }
        beginVoiceSessionIfNeeded()
        if shouldStartConfiguration {
            AppLogger.shared.write(
                "SYSTEM AUDIO voice_start_recovery configured=pending " +
                    "suspended=\(systemAudioSuspensionState.isSuspended) " +
                    "reasons=\(systemAudioSuspensionState.diagnostic)"
            )
            ensureVirtualAudioOutputReady(reason: "chromecast_voice_start") { [weak self] ready in
                guard let self, self.pendingChromecastVoiceStart else { return }
                self.pendingChromecastVoiceStart = false
                let stopReason = self.pendingChromecastVoiceStopReason
                self.pendingChromecastVoiceStopReason = nil
                let bufferedAudio = self.pendingChromecastVoiceAudio.drain()
                guard ready else {
                    self.pendingChromecastVoiceAudio.cancel()
                    if !self.chromecastVoiceActive {
                        self.chromecastVoiceActive = true
                        self.isChromecastVoiceActive = true
                    }
                    self.endChromecastVoice(reason: .cancelled("audio_output_unavailable"))
                    return
                }
                if !bufferedAudio.isEmpty {
                    AppLogger.shared.write(
                        "CHROMECAST AUDIO flush_after_configuration samples=\(bufferedAudio.count)"
                    )
                    if !self.chromecastVoiceActive {
                        self.chromecastVoiceActive = true
                        self.isChromecastVoiceActive = true
                    }
                    self.receiveChromecastAudio(bufferedAudio)
                }
                if let stopReason {
                    if !self.chromecastVoiceActive {
                        self.chromecastVoiceActive = true
                        self.isChromecastVoiceActive = true
                    }
                    self.endChromecastVoice(reason: stopReason)
                }
            }
        }
        recordPublicDiagnosticEvent(
            operationID: operationID,
            component: "voice",
            action: "session",
            phase: "started",
            result: "accepted",
            reason: "voice_start",
            source: "chromecast",
            remoteModelFamily: "chromecast"
        )
        AppLogger.shared.write(
            "CHROMECAST VOICE phase=started result=triggered " +
                "operation_id=\(operationID) audio_source=chromecast_microphone route=MiRemoteV_2ch " +
                "mode=\(effectiveChromecastVoiceMode.rawValue)"
        )
        startChromecastSilenceMonitoring()
    }

    private func endChromecastVoice(reason: ChromecastVoiceEndReason) {
        // 会话一旦收尾，静默提示就没有意义了；后续若被「快速再按」续用，
        // beginChromecastVoice 会重新开始计时。
        let operationID = activeChromecastVoiceOperationID ?? "none"
        stopChromecastSilenceMonitoring(closeNotice: true, reason: "session_ended")
        if pendingChromecastVoiceStart {
            pendingChromecastVoiceStopReason = reason
            if chromecastVoiceActive {
                chromecastVoiceActive = false
                isChromecastVoiceActive = false
                _ = finishChromecastFunctionKeyDrive(sendStopPress: false)
                AppLogger.shared.write(
                    "CHROMECAST VOICE phase=deferred result=pending_tail " +
                        "operation_id=\(operationID) reason=\(reason.logToken)"
                )
            } else {
                AppLogger.shared.write(
                    "CHROMECAST VOICE phase=completed result=cancelled_before_audio_ready " +
                        "operation_id=\(operationID) reason=\(reason.logToken)"
                )
            }
            return
        }
        guard chromecastVoiceActive else { return }
        chromecastVoiceActive = false
        isChromecastVoiceActive = false
        if chromecastVoiceStopping {
            AppLogger.shared.write(
                "CHROMECAST VOICE phase=completed result=deferred_session_cancelled " +
                    "operation_id=\(operationID) reason=\(reason.logToken)"
            )
            return
        }
        chromecastVoiceStopping = true
        chromecastVoiceStopOperation &+= 1
        if !reason.isNormal {
            // 非用户正常停止：立即关闭宿主请求的远端流，避免排空等待期间继续推流、
            // 输入法电平图/音频在已收尾的会话里残留。
            chromecastFeature.notifyHostVoiceSessionEnded()
        }
        // 会话很短时预卷缓冲可能还没到期——先排入播放器，再走自然排空，尾段不丢。
        flushChromecastAudioPreroll()
        let stopOperation = chromecastVoiceStopOperation
        let deliveryGeneration = voiceAudioDeliveryDiagnostic.generation
        let outputBeforeStop = audioOutput.diagnosticSnapshot(
            deliveryGeneration: deliveryGeneration
        )
        AppLogger.shared.write(
            "CHROMECAST VOICE playback_stop phase=waiting_for_drain " +
                "operation_id=\(operationID) reason=\(reason.logToken) " +
                "completion=\(reason.isNormal ? "normal" : "forced") " +
                "pending_buffers=\(outputBeforeStop.pendingBuffers) " +
                "pending_samples=\(outputBeforeStop.pendingSamples)"
        )
        // 尾包已经在 MIC_CLOSE 之前全部投递完毕，因此这里只做自然排空，绝不 flush。
        audioOutput.endSessionAfterDraining(
            source: "chromecast",
            operationID: stopOperation,
            maximumDelay: nil
        ) { [weak self] outcome in
            self?.completeChromecastVoiceStop(
                operation: stopOperation,
                deliveryGeneration: deliveryGeneration,
                reason: reason,
                drainOutcome: outcome
            )
        }
    }

    private func completeChromecastVoiceStop(
        operation: UInt64,
        deliveryGeneration: Int,
        reason: ChromecastVoiceEndReason,
        drainOutcome: VirtualAudioDrainOutcome
    ) {
        guard chromecastVoiceStopping, chromecastVoiceStopOperation == operation else { return }
        guard let voiceOperationID = activeChromecastVoiceOperationID,
              let stateIdentity = voiceSessionReconciler.state.identity,
              stateIdentity.source == "chromecast",
              stateIdentity.operationID == voiceOperationID
        else {
            AppLogger.shared.write(
                "CHROMECAST VOICE phase=stop_skipped result=session_already_closed " +
                    "operation_id=\(activeChromecastVoiceOperationID ?? "none") " +
                    "reason=\(reason.logToken)"
            )
            finishChromecastVoiceStop(
                operation: operation,
                voiceOperationID: nil,
                deliveryGeneration: deliveryGeneration,
                reason: reason,
                drainOutcome: drainOutcome,
                sendStopPress: false
            )
            return
        }
        // 停止前异步复核 CoreAudio：只在确认仍活跃时发送停止键，
        // 避免工具已外部停止时再翻转一次；读取在后台队列执行，不阻塞主线程。
        voiceInputActivityMonitor.readActivityNow { [weak self] activity in
            guard let self,
                  self.chromecastVoiceStopping,
                  self.chromecastVoiceStopOperation == operation
            else { return }
            let currentIdentity = self.voiceSessionReconciler.state.identity
            let decision: VoiceSessionStopDecision
            if currentIdentity?.source == "chromecast",
               currentIdentity?.operationID == voiceOperationID {
                decision = self.voiceSessionReconciler.stopSession(
                    operationID: voiceOperationID,
                    source: "chromecast",
                    activity: activity
                )
            } else {
                decision = .skipInactive
            }
            self.finishChromecastVoiceStop(
                operation: operation,
                voiceOperationID: voiceOperationID,
                deliveryGeneration: deliveryGeneration,
                reason: reason,
                drainOutcome: drainOutcome,
                sendStopPress: decision == .sendStop
            )
        }
    }

    private func finishChromecastVoiceStop(
        operation: UInt64,
        voiceOperationID: String?,
        deliveryGeneration: Int,
        reason: ChromecastVoiceEndReason,
        drainOutcome: VirtualAudioDrainOutcome,
        sendStopPress: Bool
    ) {
        guard chromecastVoiceStopping, chromecastVoiceStopOperation == operation else { return }
        let released = finishChromecastFunctionKeyDrive(sendStopPress: sendStopPress)
        chromecastVoiceStopping = false
        _ = scheduleInputSourceRestoreAfterSoftwareVoiceKeyReleaseIfNeeded(
            generation: voiceInputSessionGeneration,
            reason: "chromecast_voice_stop"
        )
        endVoiceSessionIfNeeded(flushAudio: false)
        let outputAfterStop = audioOutput.diagnosticSnapshot(
            deliveryGeneration: deliveryGeneration
        )
        voiceAudioDeliveryDiagnostic.outputAtObservation = outputAfterStop
        AppLogger.shared.write(
            "CHROMECAST AUDIO playback_stop phase=completed result=completed " +
                "completion=\(drainOutcome.rawValue) reason=\(reason.logToken) " +
                "pending_before_buffers=\(outputAfterStop.pendingBuffers) " +
                "played_buffers=\(outputAfterStop.counters.playedBuffers) " +
                "interrupted_buffers=\(outputAfterStop.counters.interruptedBuffers)"
        )
        AppLogger.shared.write(
            "CHROMECAST VOICE phase=completed result=\(released ? "stopped" : "release_failed") " +
                "operation_id=\(voiceOperationID ?? activeChromecastVoiceOperationID ?? "none") " +
                "reason=\(reason.logToken) audio_batches=\(chromecastAudioBatchCount) " +
                "audio_samples=\(chromecastAudioSampleCount) " +
                "enqueue_failures=\(chromecastAudioEnqueueFailureCount) route=MiRemoteV_2ch"
        )
        if let voiceOperationID {
            recordVoiceSessionCompletion(
                operationID: voiceOperationID,
                source: "chromecast",
                remoteModelFamily: "chromecast",
                startedAt: activeChromecastVoiceStartedAt,
                receivedSamples: chromecastAudioSampleCount,
                failureCount: chromecastAudioEnqueueFailureCount + (released ? 0 : 1),
                stopReason: reason.logToken
            )
        }
        activeChromecastVoiceOperationID = nil
        activeChromecastVoiceStartedAt = nil
    }

    // MARK: - Chromecast 普通按键（键位映射）
    //
    // 与语音链路是两条独立的通道：语音走 ATVV，按键走 HID。两者各自维护自己的活动状态，
    // 一方结束不会清除另一方的状态。

    private func handleChromecastControlEvent(_ event: ChromecastRemoteControlEvent) {
        refreshChromecastHIDPresence()
        let controlID = event.control.canvasControlID

        guard event.phase != .cancelled else {
            resetChromecastButtonState(reason: event.cancellationReason ?? "unknown")
            return
        }
        guard settings.chromecastEnabled else {
            if event.phase == .began {
                AppLogger.shared.write(
                    "CHROMECAST ACTION phase=completed result=feature_disabled control=\(controlID)"
                )
            }
            return
        }
        let suppressConfiguredAction = OnboardingControlValidationPolicy
            .suppressConfiguredActions(
                at: settings.onboardingStep,
                source: settings.onboardingControlSource
            )
        guard settings.customMappingEnabled || suppressConfiguredAction else {
            // 与小米/苹果遥控器同一规则：映射总开关关闭时按键由系统消费，宿主不接管。
            if event.phase == .began {
                AppLogger.shared.write(
                    "CHROMECAST ACTION phase=completed result=system_managed control=\(controlID)"
                )
            }
            return
        }

        let profileID = ensureChromecastProfile()
        let isPress = event.phase == .began

        if suppressConfiguredAction {
            if isPress {
                selectRemoteProfile(profileID)
                settings.recordButtonPress(
                    control: .remoteButton(event.control.remoteButton),
                    source: .bluetoothRemote
                )
                lastRemoteButtonPressProfileID = profileID
                lastRemoteButtonPress = event.control.remoteButton
                AppLogger.shared.write(
                    "ONBOARDING CONTROLS button=\(event.control.remoteButton.rawValue) " +
                        "source=chromecast action=suppressed"
                )
            }
            if isPress {
                chromecastPressedControls.insert(controlID)
            } else {
                chromecastPressedControls.remove(controlID)
            }
            refreshChromecastActiveControlIDs()
            return
        }

        // 私有包已在 handleReport 内部用 nativeInputReady 过滤报告：
        // 独占成功或原生屏蔽成功时才会发出 onControlEvent。宿主再检查
        // chromecastNativeKeyMapper.isPrepared 会误杀“独占成功但 service 未枚举”的路径。
        // 使用与画布、键位方案相同的保留策略；当前全部普通键可配置。
        if ChromecastRemoteControl.isSystemManaged(
            event.control,
            allowSystemReservedKeys: settings.chromecastAllowSystemReservedKeys,
            exceptions: settings.chromecastSystemReservedExceptions
        ) {
            if isPress {
                AppLogger.shared.write(
                    "CHROMECAST ACTION phase=completed result=system_reserved control=\(controlID)"
                )
            }
            return
        }
        // 原生用法已在设备激活前屏蔽。不要留下会吞掉电脑键盘的延迟拦截次数。
        if isPress {
            selectRemoteProfile(profileID)
            chromecastPressedControls.insert(controlID)
            settings.recordButtonPress(
                control: .remoteButton(event.control.remoteButton),
                source: .bluetoothRemote
            )
            lastRemoteButtonPressProfileID = profileID
            lastRemoteButtonPress = event.control.remoteButton
        } else {
            chromecastPressedControls.remove(controlID)
        }
        refreshChromecastActiveControlIDs()

        handleChromecastButton(
            event.control.remoteButton,
            phase: isPress ? .press : .release,
            profileID: profileID
        )
    }

    /// Chromecast 遥控器在 macOS 上产生的原生事件（2026-09-16 正品真机实测，`HID FILTER miss` 日志为证）。
    ///
    /// 与小米 RC001/RC003 的通用表存在差异：**静音键在系统侧是 `systemKey(7)`**（通用表按小米记录为 3），
    /// 沿用通用表时抑制必然 miss、系统音量 HUD 照常出现。其余按键实测与通用表一致：
    /// 音量 = sys0/sys1（抑制命中）、方向/确认键系统侧不产生事件（tap 零记录，无副作用）。
    private func chromecastNativeEvents(for control: ChromecastRemoteControl) -> Set<RemoteNativeEvent> {
        switch control {
        case .mute: return [.systemKey(type: 7)]
        default: return control.remoteButton.nativeEvents
        }
    }

    /// 注册并连接 Chromecast 设备档案。档案按型号识别，不存设备标识。
    private func ensureChromecastProfile() -> UUID {
        // 断链时 disconnectChromecastProfile 会把档案从「已连接」集合里摘掉；重连后这里必须
        // 重新加入——否则设备选择器一直走空态、头部回落到小米的「正在查找小米遥控器」
        //（真机 2026-09-19：一次蓝牙断连后按键一切正常，页面却始终显示查找中）。
        // 所以「档案已存在」不能提前 return：成员资格与选中态每次都要确保。
        let profileID: UUID
        if let existing = chromecastProfileID {
            profileID = existing
        } else {
            profileID = settings.registerChromecastRemote()
            chromecastProfileID = profileID
        }
        connectedChromecastProfileIDs.insert(profileID)
        // 首次使用（还没有任何选中项）才自动选它，其余尊重用户上一次的选择。
        //
        // 这里以前是「连接即选中」。冷启动时 Chromecast 常比小米先就绪，会把从偏好恢复的
        // 小米画布抢走，等小米 ready 再抢回来，用户看到 小米 → Chromecast → 小米 来回跳。
        // 「上次选中 + 重连窗口」的判定在按键页可见时进行，链路就绪不再改选中态。
        if settings.selectedRemoteProfile == nil {
            selectRemoteProfile(profileID)
        } else {
            refreshBluetoothPresentation()
        }
        return profileID
    }

    private func refreshChromecastActiveControlIDs() {
        activeChromecastControlIDs = chromecastPressedControls
    }

    private func resetChromecastButtonState(reason: String) {
        chromecastAppSwitcher.cancel(reason: reason)
        if chromecastProfileID == buttonGestureLearningProfileID {
            cancelButtonGestureLearning(reason: "chromecast_input_reset")
        }
        if let chromecastProfileID {
            cancelConfiguredButtonInteractions(source: "chromecast:\(chromecastProfileID.uuidString)", reason: reason)
        }
        guard !chromecastPressedControls.isEmpty
            || !chromecastDoubleClickTimers.isEmpty
            || !chromecastLongPressTimers.isEmpty
        else { return }
        chromecastPressedControls.removeAll()
        chromecastDoubleClickTimers.values.forEach { $0.cancel() }
        chromecastDoubleClickTimers.removeAll()
        chromecastLongPressTimers.values.forEach { $0.cancel() }
        chromecastLongPressTimers.removeAll()
        chromecastButtonGestureRecognizer.reset()
        activeChromecastControlIDs = []
        AppLogger.shared.write(
            "CHROMECAST CONTROL phase=completed result=state_reset reason=\(reason)"
        )
    }

    private func handleChromecastButton(
        _ button: RemoteButton,
        phase: RemoteButtonPhase,
        profileID: UUID
    ) {
        if membershipFeature.handleRemoteMode(
            button: button.rawValue,
            phase: phase.rawValue,
            source: "chromecast:\(profileID.uuidString)"
        ) { return }
        let isSwitcherBinding = settings.action(for: button, profileID: profileID) == .appSwitcher
        if phase == .press && isSwitcherBinding {
            membershipFeature.closeRemoteModes(reason: "app_switcher")
            mousePointerMotion.stopAll(reason: "app_switcher")
        }
        if chromecastAppSwitcher.handle(
            phase, button: button,
            isSwitcherBinding: isSwitcherBinding
        ) { return }

        if handleButtonGestureLearning(
            phase,
            button: button,
            profileID: profileID
        ) { return }

        if macroFeature.isEditorActive {
            if phase == .press { macroFeature.noteButtonInteraction(button: button) }
            AppLogger.shared.write(
                "CHROMECAST BUTTON button=\(button.rawValue) phase=\(phase.rawValue) " +
                    "path=binding_editor_capture"
            )
            return
        }

        if membershipFeature.handleCommonPhrase(
            button: button.rawValue,
            phase: phase.rawValue,
            source: "chromecast:\(profileID.uuidString)"
        ) {
            if phase == .press {
                mousePointerMotion.stopAll(reason: "common_phrases")
            }
            return
        }

        handleConfiguredButtonInteraction(phase, button: button, profileID: profileID,
            source: "chromecast:\(profileID.uuidString)") { [weak self] trigger, configured in
                self?.performChromecastConfiguredAction(for: button, trigger: trigger,
                    profileID: profileID, captured: configured) ?? false
            }
    }

    private func processChromecastGestureCommands(
        _ commands: [RemoteButtonGestureRecognizer.Command],
        profileID: UUID
    ) -> Bool {
        for command in commands {
            switch command {
            case let .scheduleDoubleClickTimeout(button):
                scheduleChromecastDoubleClickTimeout(for: button, profileID: profileID)
            case let .cancelDoubleClickTimeout(button):
                chromecastDoubleClickTimers.removeValue(forKey: button)?.cancel()
            case let .scheduleLongPressTimeout(button):
                scheduleChromecastLongPressTimeout(for: button, profileID: profileID)
            case let .cancelLongPressTimeout(button):
                chromecastLongPressTimers.removeValue(forKey: button)?.cancel()
            case let .trigger(button, trigger):
                guard performChromecastConfiguredAction(
                    for: button,
                    trigger: trigger,
                    profileID: profileID
                ) else { return false }
            }
        }
        return true
    }

    private func scheduleChromecastDoubleClickTimeout(
        for button: RemoteButton,
        profileID: UUID
    ) {
        chromecastDoubleClickTimers.removeValue(forKey: button)?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(300))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            chromecastDoubleClickTimers.removeValue(forKey: button)
            let commands = chromecastButtonGestureRecognizer.doubleClickTimedOut(button)
            _ = processChromecastGestureCommands(commands, profileID: profileID)
        }
        chromecastDoubleClickTimers[button] = timer
        timer.resume()
    }

    private func scheduleChromecastLongPressTimeout(
        for button: RemoteButton,
        profileID: UUID
    ) {
        chromecastLongPressTimers.removeValue(forKey: button)?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(550))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            chromecastLongPressTimers.removeValue(forKey: button)
            let commands = chromecastButtonGestureRecognizer.longPressTimedOut(button)
            _ = processChromecastGestureCommands(commands, profileID: profileID)
        }
        chromecastLongPressTimers[button] = timer
        timer.resume()
    }

    private func performChromecastConfiguredAction(
        for button: RemoteButton,
        trigger: ButtonTrigger,
        profileID: UUID,
        captured: ConfiguredButtonAction? = nil
    ) -> Bool {
        if MainActor.assumeIsolated({
            functionPanel.handle(button: button, trigger: trigger, source: "chromecast")
        }) {
            return true
        }
        if performButtonProfileBoundAction(
            profileID: profileID,
            button: button,
            trigger: trigger,
            source: "chromecast:\(profileID.uuidString)"
        ) {
            AppLogger.shared.write(
                "CHROMECAST ACTION button=\(button.rawValue) trigger=\(trigger.rawValue) " +
                    "action=private_feature"
            )
            return true
        }
        let configured = captured ?? settings.configuredAction(for: button, trigger: trigger, profileID: profileID)
        if configured.action.isAppInternal {
            let handled = performInternalAction(
                configured.action,
                source: "chromecast:\(profileID.uuidString)",
                openingButton: button
            )
            AppLogger.shared.write(
                "CHROMECAST ACTION button=\(button.rawValue) trigger=\(trigger.rawValue) " +
                    "action=\(configured.action.rawValue) handled=\(handled)"
            )
            return handled
        }
        guard requireAccessibilityForAction(configured) else {
            AppLogger.shared.write(
                "CHROMECAST ACTION phase=failed result=accessibility_required " +
                    "button=\(button.rawValue) trigger=\(trigger.rawValue)"
            )
            return false
        }
        if configured.action == .appSwitcher {
            cancelConfiguredButtonInteractions(source: "chromecast:\(profileID.uuidString)", reason: "app_switcher_started")
            membershipFeature.closeRemoteModes(reason: "app_switcher")
            mousePointerMotion.stopAll(reason: "app_switcher")
            return chromecastAppSwitcher.start(button: button)
        }
        guard performExternalConfiguredAction(
            configured,
            openingButton: button
        ) else {
            AppLogger.shared.write(
                "CHROMECAST ACTION phase=failed result=submission_failed " +
                    "button=\(button.rawValue) trigger=\(trigger.rawValue) " +
                    "action=\(configured.action.rawValue)"
            )
            return false
        }
        AppLogger.shared.write(
            "CHROMECAST ACTION phase=completed result=dispatched " +
                "button=\(button.rawValue) trigger=\(trigger.rawValue) " +
                "action=\(configured.action.rawValue)"
        )
        return true
    }

    private func receiveChromecastAudio(_ samples: [Int16]) {
        guard !samples.isEmpty else { return }
        guard chromecastVoiceActive || chromecastVoiceStopping || pendingChromecastVoiceStart else {
            if !loggedChromecastInactiveAudioDrop {
                loggedChromecastInactiveAudioDrop = true
                AppLogger.shared.write(
                    "CHROMECAST AUDIO dropped reason=no_active_session samples=\(samples.count)"
                )
            }
            return
        }
        // 只要真的收到过音频，后面的静默才有意义：VAD 门控下「开麦未开口」是 0 帧。
        chromecastSilenceTracker.audioReceived(at: ProcessInfo.processInfo.systemUptime)
        if pendingChromecastVoiceStart,
           pendingChromecastVoiceAudio.appendIfWaiting(samples) {
            AppLogger.shared.write(
                "CHROMECAST AUDIO buffered_during_configuration samples=\(samples.count) " +
                    "total=\(pendingChromecastVoiceAudio.bufferedSampleCount)"
            )
            return
        }
        recordingAssetCoordinator.append(samples: samples)
        publishCurrentVoiceSampleReceiptIfNeeded(sampleCount: samples.count)

        // 预卷门控：会话开头 prerollDelay 秒的音频先攒在内存，到期再一次性排入播放器。
        // 背景：写入端（宿主写 MiRemoteV 输出端）比读取端（语音输入工具打开该设备输入流）先启动，
        // BlackHole 型环回没有回放缓冲——读端开流之前写入的数据直接消失，表现为「按下即说
        // 时前几个字丢失」。排入 AVAudioPlayerNode 的 buffer 按实时消费，不会倾倒覆盖，
        // 语音输入工具开读时恰好从人声开头读到。
        let uptime = ProcessInfo.processInfo.systemUptime
        if chromecastAudioPrerollOpenedAt == nil {
            chromecastAudioPrerollOpenedAt = uptime
        }
        if chromecastVoiceActive,
           uptime - chromecastAudioPrerollOpenedAt! < Self.chromecastAudioPrerollDelay {
            chromecastAudioPrerollBatches.append(samples)
            return
        }
        flushChromecastAudioPreroll()

        let deliveryGeneration = voiceAudioDeliveryDiagnostic.generation
        let accepted = audioOutput.enqueue(
            samples: samples,
            deliveryGeneration: deliveryGeneration
        )
        recordVoiceAudioReceipt(samples: samples, route: .virtualAudioDirect)
        recordVoiceAudioEnqueueOutcome(
            accepted: accepted,
            deliveryGeneration: deliveryGeneration
        )
        chromecastAudioBatchCount += 1
        chromecastAudioSampleCount += samples.count
        if !accepted { chromecastAudioEnqueueFailureCount += 1 }
        if !loggedChromecastAudioDevice {
            loggedChromecastAudioDevice = true
            AppLogger.shared.write(
                "CHROMECAST AUDIO routed source=chromecast_microphone " +
                    "route=virtual_audio device=MiRemoteV_2ch accepted=\(accepted) " +
                    "first_batch_samples=\(samples.count)"
            )
            audioOutput.logRouteIODiagnostic(context: "reason=chromecast_audio_first_batch")
        }
    }

    /// 把预卷缓冲一次性排入播放器。AVAudioPlayerNode 按实时消费排队的 buffer，
    /// 因此一次排入不会覆盖环回 ring，语音输入工具读到的是连续实时流。
    private func flushChromecastAudioPreroll() {
        guard !chromecastAudioPrerollBatches.isEmpty else { return }
        let batches = chromecastAudioPrerollBatches
        chromecastAudioPrerollBatches = []
        let deliveryGeneration = voiceAudioDeliveryDiagnostic.generation
        var failures = 0
        for batch in batches {
            recordVoiceAudioReceipt(samples: batch, route: .virtualAudioDirect)
            if !audioOutput.enqueue(samples: batch, deliveryGeneration: deliveryGeneration) {
                failures += 1
            }
            chromecastAudioBatchCount += 1
            chromecastAudioSampleCount += batch.count
        }
        chromecastAudioEnqueueFailureCount += failures
        if !loggedChromecastAudioDevice, let first = batches.first {
            loggedChromecastAudioDevice = true
            AppLogger.shared.write(
                "CHROMECAST AUDIO routed source=chromecast_microphone " +
                    "route=virtual_audio device=MiRemoteV_2ch accepted=\(failures == 0) " +
                    "first_batch_samples=\(first.count)"
            )
            audioOutput.logRouteIODiagnostic(context: "reason=chromecast_audio_first_batch")
        }
        AppLogger.shared.write(
            "CHROMECAST AUDIO preroll flushed batches=\(batches.count) " +
                "samples=\(batches.reduce(0) { $0 + $1.count }) failures=\(failures)"
        )
    }
    #endif
}
