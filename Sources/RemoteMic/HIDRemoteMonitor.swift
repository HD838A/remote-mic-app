import AppKit
import CryptoKit
import Foundation
import IOKit.hid
import IOKit.hidsystem

private func hidDeviceMatched(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice
) {
    guard let context else { return }
    let monitor = Unmanaged<HIDRemoteMonitor>.fromOpaque(context).takeUnretainedValue()
    monitor.deviceDidMatch(result: result, device: device)
}

private func hidDeviceRemoved(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice
) {
    guard let context else { return }
    let monitor = Unmanaged<HIDRemoteMonitor>.fromOpaque(context).takeUnretainedValue()
    monitor.deviceDidRemove(device: device)
}

/// `IOHIDManagerRegisterInputReportWithTimeStampCallback` 交付的是 mach 绝对时间
/// （tick，步长随架构变化），而本模块其余时间都按 `DispatchTime.uptimeNanoseconds`
/// 记。这个换算让报告时刻可以和 `monotonicNow()` 直接比较。
///
/// 手势学习原先在报告回调之后另读一次 `ProcessInfo.systemUptime`，报告在专用
/// run loop 上排队时两次读数会被压缩到同一毫秒，双击间隔因此出现过 0/1 ms。
enum HIDReportClock {
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    static func uptimeNanoseconds(fromMachTime ticks: UInt64) -> UInt64 {
        let numer = UInt64(timebase.numer)
        let denom = UInt64(timebase.denom == 0 ? 1 : timebase.denom)
        guard numer != denom else { return ticks }
        let scaled = Double(ticks) * Double(numer) / Double(denom)
        guard scaled.isFinite, scaled > 0 else { return 0 }
        guard scaled < Double(UInt64.max) else { return UInt64.max }
        return UInt64(scaled)
    }

    static func milliseconds(fromUptimeNanoseconds nanoseconds: UInt64) -> Int {
        Int(clamping: nanoseconds / 1_000_000)
    }
}

enum HIDReportCallbackPath {
    case manager
    case device
    case simulated

    var logName: String {
        switch self {
        case .manager: "manager"
        case .device: "device"
        case .simulated: "simulated"
        }
    }
}

struct HIDReportDeduplicationKey: Equatable {
    let devicePointer: UInt
    let reportID: UInt32
    let data: Data
}

/// macOS 27 会同时投递 manager 与 device 两条回调。只要其中一个通道还能工作，
/// 就必须让同一份物理报告只执行一次。这里按“实际到达的报告”去重，而不是按
/// “回调是否注册”去重；注册成功但不再投递时，另一条通道仍可继续工作。
struct HIDReportDeduplicationCache {
    struct Entry {
        let key: HIDReportDeduplicationKey
        let timestampNanoseconds: UInt64
    }

    static let duplicateWindowNanoseconds: UInt64 = 50_000_000
    private static let retentionNanoseconds: UInt64 = 250_000_000
    private static let maximumEntries = 8

    private(set) var entries: [Entry] = []

    mutating func shouldDrop(
        key: HIDReportDeduplicationKey,
        timestampNanoseconds: UInt64
    ) -> Bool {
        entries.removeAll {
            Self.distance($0.timestampNanoseconds, timestampNanoseconds) > Self.retentionNanoseconds
        }
        if entries.contains(where: {
            $0.key == key &&
                Self.distance($0.timestampNanoseconds, timestampNanoseconds) <=
                    Self.duplicateWindowNanoseconds
        }) {
            return true
        }
        entries.append(Entry(key: key, timestampNanoseconds: timestampNanoseconds))
        if entries.count > Self.maximumEntries {
            entries.removeFirst(entries.count - Self.maximumEntries)
        }
        return false
    }

    private static func distance(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
        lhs >= rhs ? lhs - rhs : rhs - lhs
    }
}

private func processHIDReportCallback(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    reportID: UInt32,
    report: UnsafeMutablePointer<UInt8>,
    reportLength: CFIndex,
    timeStamp: UInt64,
    path: HIDReportCallbackPath
) {
    guard let context else { return }
    let monitor = Unmanaged<HIDRemoteMonitor>.fromOpaque(context).takeUnretainedValue()
    guard result == kIOReturnSuccess else {
        monitor.reportCallbackRejected(
            reason: "io_error",
            result: result,
            reportLength: reportLength,
            path: path
        )
        return
    }
    guard let sender else {
        monitor.reportCallbackRejected(
            reason: "missing_sender",
            result: result,
            reportLength: reportLength,
            path: path
        )
        return
    }
    guard reportLength > 0 else {
        monitor.reportCallbackRejected(
            reason: "empty_report",
            result: result,
            reportLength: reportLength,
            path: path
        )
        return
    }
    let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
    let data = Data(bytes: report, count: reportLength)
    monitor.handleReport(
        from: device,
        reportID: reportID,
        data: data,
        timestampNanoseconds: HIDReportClock.uptimeNanoseconds(fromMachTime: timeStamp),
        path: path
    )
}

private func hidInputReportWithTimeStamp(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    type: IOHIDReportType,
    reportID: UInt32,
    report: UnsafeMutablePointer<UInt8>,
    reportLength: CFIndex,
    timeStamp: UInt64
) {
    processHIDReportCallback(
        context: context,
        result: result,
        sender: sender,
        reportID: reportID,
        report: report,
        reportLength: reportLength,
        timeStamp: timeStamp,
        path: .manager
    )
}

private func hidDeviceInputReportWithTimeStamp(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    type: IOHIDReportType,
    reportID: UInt32,
    report: UnsafeMutablePointer<UInt8>,
    reportLength: CFIndex,
    timeStamp: UInt64
) {
    processHIDReportCallback(
        context: context,
        result: result,
        sender: sender,
        reportID: reportID,
        report: report,
        reportLength: reportLength,
        timeStamp: timeStamp,
        path: .device
    )
}

enum HIDReportRoutingDecision: Equatable {
    case accepted(String)
    case rejected(String)
}

enum HIDDeviceMatchDecision: Equatable {
    case activate(String)
    case probe
    case rejected(String)
}

/// 切换器会话期间的诊断限流。
///
/// 会话打开后有两处会跟着定时器节奏产生日志，而且都不封顶：
///
/// - 方向键连发每 100ms 成功一次就写一行，且每次成功都会重置 15 秒会话超时，
///   所以按住不放就是一直写；
/// - 500ms 的 HUD 状态轮询每 tick 写一行，而它的两个信号本身会在区间内来回跳
///   （见 `startAppSwitcherLifecycle` 里的注释），单纯去重挡不住。
///
/// 这里把两处都收敛成「会话期间只累加计数，收尾时写一行汇总」：连发是同一次会话内的
/// 重复动作，逐条写没有诊断价值；状态行保留真正的状态变化，并且单次会话封顶。
struct AppSwitcherDiagnosticPolicy {
    /// 单次会话最多写多少行状态。切换器正常只在开/关之间变一次，20 行足够覆盖
    /// 抖动的极端情况，又不会因为信号乱跳而写满整个日志。
    static let maximumStateLines = 20

    private(set) var repeatCount = 0
    private(set) var repeatCounts: [String: Int] = [:]
    private(set) var statePollCount = 0
    private(set) var stateLineCount = 0
    private var lastStateSignature: String?

    /// 连发不逐条写日志，只按按钮累加；收尾汇总里给出准确次数与分布。
    mutating func recordRepeat(button: String) {
        repeatCount += 1
        repeatCounts[button, default: 0] += 1
    }

    /// 按按钮的连发分布，例如 `left:12,right:3`；没有连发时给 `none`。
    var repeatBreakdown: String {
        guard !repeatCounts.isEmpty else { return "none" }
        return repeatCounts.keys.sorted()
            .map { "\($0):\(repeatCounts[$0] ?? 0)" }
            .joined(separator: ",")
    }

    /// 返回这一份状态是否需要写成日志。
    ///
    /// `signature` 只应该包含稳定信号（例如「切换器是否可见」），不要把会跳动的
    /// 前台 App 拼进去，否则去重会退化成每 tick 一行。
    mutating func recordStatePoll(signature: String) -> Bool {
        statePollCount += 1
        guard stateLineCount < Self.maximumStateLines, signature != lastStateSignature else {
            return false
        }
        lastStateSignature = signature
        stateLineCount += 1
        return true
    }
}

final class HIDRemoteMonitor {
    private let settings: AppSettings
    private let eventSuppressor: KeyboardEventSuppressor
    private let ownsEventSuppressor: Bool
    private lazy var buttonInteractions = RemoteButtonInteractionController(scheduler: scheduler)
    private let scheduler: HIDRemoteScheduling
    private let permissionPoll: HIDPermissionPoll
    private let runtimePermissions: () -> Bool
    private let actionPerformer: (RemoteButton, ButtonTrigger, ConfiguredButtonAction) -> Bool
    private let holdBeginPerformer: (ConfiguredButtonAction) -> Bool
    private let holdEndPerformer: (String) -> Void
    /// 解析该按键当前生效的单击与长按动作：方案覆盖优先，其次基础映射。
    private let holdTargetResolver:
        ((UUID?, RemoteButton) -> (single: ConfiguredButtonAction, long: ConfiguredButtonAction)?)?
    private let appSwitcherSession: KeyboardInjector.AppSwitcherSession
    private let minimizedWindowRestorer: (String?, String?) -> KeyboardInjector.MinimizedWindowRestoreResult
    private let windowCounter: (pid_t) -> Int?
    private let windowActivator: (pid_t) -> Bool
    private let applicationActivator: (pid_t) -> Bool
    private let appSwitcherSelectedApplication: () -> KeyboardInjector.AppSwitcherSelection?
    private let appSwitcherHudState: () -> KeyboardInjector.AppSwitcherHudState
    /// 切换器里当前高亮的 App 标题，用来判断方向键是否真的移动了高亮。
    private let appSwitcherHighlightedTitle: () -> String?
    /// Dock 进程当前拥有的窗口数：切换器开着时 Dock 会多一个窗口。
    private let appSwitcherDockWindowCount: () -> Int
    /// 注册“切换器被外部关闭”的观察者，返回取消注册的闭包。
    /// 生产实现监听鼠标点击：用户在切换器开着时点别处会把它关掉，此时必须松开 ⌘。
    private let appSwitcherDismissObserverInstaller:
        (@escaping () -> Void) -> (() -> Void)?
    private let frontmostProcessIdentifier: () -> pid_t?
    private let overrideActionPerformer: (UUID?, RemoteButton, ButtonTrigger) -> Bool
    private let hasOverrideBinding: (UUID?, RemoteButton, ButtonTrigger) -> Bool
    private let frontmostBundleIdentifier: () -> String?
    private let diagnosticLogger: (String) -> Void
    private let monotonicNow: () -> UInt64
    private let karabinerElementsInstalled: () -> Bool
    private let prepareNativeKeys: (() -> Bool)?
    private let restoreNativeKeys: () -> Void
    /// 方向键是否登记事件级兜底；默认按构建架构取值，测试可以显式注入。
    private let directionalNativeFallback: Bool
    private let targetFingerprint: String?
    private let excludedFingerprints: () -> Set<String>
    private var allowedLocationIDs: Set<UInt32>? {
        didSet { refreshPrearmRouting() }
    }
    private var backOnlyMode = false
    private var manager: IOHIDManager?
    private let reportRunLoop = HIDReportRunLoop()
    private var scheduledReportRunLoop: CFRunLoop?
    private struct DeviceReportRegistration {
        let device: IOHIDDevice
        let buffer: UnsafeMutablePointer<UInt8>
        let length: CFIndex
    }

    private var deviceReportCallbackRunLoop: CFRunLoop?
    private var deviceReportRegistrations: [DeviceReportRegistration] = []
    private var deviceReportPointers = Set<UInt>()
    private var retiredDeviceReportBuffers: [
        (buffer: UnsafeMutablePointer<UInt8>, length: CFIndex)
    ] = []
    private let deviceReportLock = NSLock()
    private let reportDeduplicationLock = NSLock()
    private var reportDeduplicationCache = HIDReportDeduplicationCache()
    private var pathHealth = HIDReportPathHealth()

    /// macOS 27 can stop delivering manager-level reports after the native key
    /// mapping is written. Per-device callbacks provide another path, so keep
    /// both and deduplicate actual deliveries. Do not drop manager reports only
    /// because a device callback is registered: registration does not prove
    /// that the callback is still delivering.
    private var usesDeviceReportCallback: Bool {
        if #available(macOS 27, *) { return true }
        return false
    }
    private var activeDevice: IOHIDDevice?
    private var probedDevices: [IOHIDDevice] = []
    /// 同一次语音按住的按下与松开必须记在同一个来源档案上。
    /// 按住期间方向键可能把 monitor 纠正到另一台设备，不能因此把松开记到新档案。
    private var voicePressProfileID: UUID?
    private var voicePressActive = false

    private(set) var deviceFingerprint: String? {
        didSet { refreshPrearmRouting() }
    }
    private(set) var profileID: UUID?
    private var activeDeviceIsSeized = false {
        didSet { refreshPrearmRouting() }
    }
    /// 设备级映射是否已通过回读校验。回读只证明写入成功，不证明系统已停止投递原生事件。
    private var nativeKeysNeutralized = false {
        didSet { refreshPrearmRouting() }
    }
    /// 权限状态由主线程与权限轮询线程更新，报告线程只读这份快照。
    /// `IOHIDCheckAccess` 与 `AXIsProcessTrusted` 是同步 IPC，不能在报告回调里查询。
    private var permissionsGranted = false {
        didSet { refreshPrearmRouting() }
    }
    /// 报告线程提前登记时使用的路由快照。
    ///
    /// `prearm` 运行在 HID 报告线程上，早于主线程的启用、位置与指纹判定。
    /// 若不做同一套判定，被排除的设备、非目标设备或映射已关闭时的报告也会
    /// 登记拦截，从而吞掉用户真实键盘的音量键。快照由主线程维护，报告线程
    /// 只读一份带锁的值。
    private struct PrearmRouting {
        var enabled = false
        var activeFingerprint: String?
        var targetFingerprint: String?
        var excludedFingerprints: Set<String> = []
        var allowedLocationIDs: Set<UInt32>?
        /// 与 `shouldArmNativeEvent` 相同的两项：独占成功且映射回读通过时，
        /// 主线程不再登记事件级拦截，报告线程也不能登记，否则会留下陈旧记录。
        var deviceSeized = false
        var nativeKeysNeutralized = false
        /// 权限状态由主线程与轮询线程更新，报告线程不查 TCC。
        var permissionsGranted = false
    }

    /// 提前登记的会话门禁。共享 suppressor 不会随本监视器 `stop()` 关闭，
    /// 所以「本监视器的会话是否仍然有效」必须由这里判断，见 `HIDPrearmSession`。
    private let prearmSession = HIDPrearmSession<PrearmRouting>()

    private var activeUsages = Set<UInt16>()
    private var nativePassthroughUsages = Set<UInt16>()
    private var repeatTimers: [UInt16: HIDRemoteScheduledTask] = [:]
    /// 上一次真正执行翻页的时刻，用于按住重复时的最小间隔。
    private var lastPageRepeatAt: [UInt16: Date] = [:]
    private var nonRepeatablePressedButtons = Set<RemoteButton>()
    private var nonRepeatableReleaseTimers: [RemoteButton: HIDRemoteScheduledTask] = [:]
    // Physical edge timing used only for diagnostics: how long a button was held
    // and how long ago it was released before the next press arrived.
    private var physicalPressStartedAt: [RemoteButton: UInt64] = [:]
    private var lastPhysicalReleaseAt: [RemoteButton: UInt64] = [:]
    private var gestureRecognizer = RemoteButtonGestureRecognizer()
    private var doubleClickTimers: [RemoteButton: HIDRemoteScheduledTask] = [:]
    private var longPressTimers: [RemoteButton: HIDRemoteScheduledTask] = [:]
    private var permissionPollSubscription: HIDPermissionPoll.Subscription?
    private var appSwitcherTimeout: HIDRemoteScheduledTask?
    private var appSwitcherFrontmostMonitor: HIDRemoteScheduledTask?
    private var appSwitcherConfirmationProbe: HIDRemoteScheduledTask?
    private var appSwitcherMinimizedRestoreProbe: HIDRemoteScheduledTask?
    private var appSwitcherModifierWatchdog: HIDRemoteScheduledTask?
    private var appSwitcherSingleWindowTask: HIDRemoteScheduledTask?
    private var appSwitcherForegroundTask: HIDRemoteScheduledTask?
    private var appSwitcherPendingPickerEntry: HIDRemoteScheduledTask?
    /// 取消注册外部关闭观察者的闭包。
    private var appSwitcherDismissRemover: (() -> Void)?
    /// 方向键之后核对高亮是否移动的任务。
    private var appSwitcherArrowCheck: HIDRemoteScheduledTask?
    /// 打开切换器之后核对它是否真的出现了的任务。
    private var appSwitcherOpenProbe: HIDRemoteScheduledTask?
    /// 本次会话的连发次数与状态行计数，收尾时汇总输出。
    private var appSwitcherDiagnostics = AppSwitcherDiagnosticPolicy()
    /// 本次会话里是否确实见过切换器打开（用 Dock 窗口数判断）。
    private var appSwitcherObservedOpen = false
    /// 本次会话里用户是否已经用方向键选过东西。
    private var appSwitcherHasNavigated = false
    /// 切换器自己关掉后补发的次数上限。
    private var appSwitcherReopenCount = 0
    /// 会话开始时 Dock 的窗口数量，用来判断切换器窗口是否还在。
    private var appSwitcherDockWindowBaseline: Int?
    private var appSwitcherOriginBundleIdentifier: String?
    /// 切换器 HUD 里高亮的 App（按进程记录，同名双实例也能区分）。
    private var appSwitcherTargetApplication: KeyboardInjector.AppSwitcherSelection?
    /// 确认后窗口层可能还开着；下一次按返回键时用它判断要不要补 Escape。
    private var appSwitcherPendingLayerClose: KeyboardInjector.AppSwitcherSelection?
    private(set) var status = LocalizedMessage("button_mapping.status.disabled")
    var onStatus: ((LocalizedMessage) -> Void)?
    var onActiveButtons: ((UUID?, Set<RemoteButton>) -> Void)?
    var onButtonPressed: ((UUID?, String, RemoteButton) -> (profileID: UUID, shouldPerformAction: Bool)?)?
    /// 时间戳是报告到达 HID 回调的毫秒值，不是主线程处理该报告的毫秒值。
    /// 报告要经过 `DispatchQueue.main.async` 才解析，用处理时刻会把排队等待
    /// 算进相邻边沿的间隔里。
    var onRuntimeButton: ((UUID?, RemoteButton, RemoteButtonPhase, Int) -> Bool)?
    var claimsRuntimeButton: ((UUID?, RemoteButton) -> Bool)?
    /// 设备已匹配、但原生键映射校验没有通过。绝大多数是 HID 服务尚未枚举出来，
    /// 重连后重试一次即可；由上层决定重试节奏，监视器本身不排程。
    var onNativeMappingVerificationFailed: (() -> Void)?
    var onInputReset: ((UUID?) -> Void)?
    var onInternalAction: ((UUID?, ButtonAction) -> Void)?
    /// 鼠标连续移动的开始/结束：由宿主共享同一个引擎，覆盖所有输入来源。
    var beginMouseMotion: ((RemoteButton, ConfiguredButtonAction) -> MouseMotionToken?)?
    var endMouseMotion: ((MouseMotionToken, String) -> Void)?
    var onMouseMotionStop: ((String) -> Void)?
    /// 最近移动过鼠标时，在按下 OK 的原始边沿直接消费本次按键。
    var mouseClickOnOKPerformer: ((RemoteButton, RemoteButtonPhase) -> Bool)?
    /// A voice-key down edge while the selected remote's audio link may be down.
    /// The callback only observes intent; the HID event itself is never consumed.
    var onVoiceUsageDown: ((UUID?) -> Void)?
    /// A voice-key up edge. The host uses it to verify the shared mapping only
    /// after the physical key is released.
    var onVoiceUsageUp: ((UUID?) -> Void)?

    init(
        settings: AppSettings,
        profileID: UUID? = nil,
        targetFingerprint: String? = nil,
        excludedFingerprints: @escaping () -> Set<String> = { [] },
        eventSuppressor: KeyboardEventSuppressor = KeyboardEventSuppressor(),
        ownsEventSuppressor: Bool = true,
        scheduler: HIDRemoteScheduling = DispatchHIDRemoteScheduler(),
        permissionPoll: HIDPermissionPoll = .shared,
        runtimePermissions: @escaping () -> Bool = {
            HIDRemoteMonitor.isInputMonitoringGranted && KeyboardInjector.isAccessibilityTrusted
        },
        actionPerformer: ((
            RemoteButton,
            ButtonTrigger,
            ConfiguredButtonAction
        ) -> Bool)? = nil,
        holdBeginPerformer: ((ConfiguredButtonAction) -> Bool)? = nil,
        holdEndPerformer: ((String) -> Void)? = nil,
        holdTargetResolver:
            ((UUID?, RemoteButton) -> (single: ConfiguredButtonAction, long: ConfiguredButtonAction)?)? = nil,
        overrideActionPerformer: @escaping (UUID?, RemoteButton, ButtonTrigger) -> Bool = {
            _, _, _ in false
        },
        hasOverrideBinding: @escaping (UUID?, RemoteButton, ButtonTrigger) -> Bool = {
            _, _, _ in false
        },
        frontmostBundleIdentifier: @escaping () -> String? = {
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        },
        diagnosticLogger: @escaping (String) -> Void = AppLogger.shared.write,
        monotonicNow: @escaping () -> UInt64 = { DispatchTime.now().uptimeNanoseconds },
        karabinerElementsInstalled: @escaping () -> Bool = {
            HIDRemoteMonitor.isKarabinerElementsInstalled()
        },
        prepareNativeKeys: (() -> Bool)? = nil,
        restoreNativeKeys: @escaping () -> Void = {},
        directionalNativeFallback: Bool = HIDRemoteMonitor.directionalNativeFallbackEnabled,
        appSwitcherKeyStatePoster: @escaping KeyboardInjector.KeyStatePoster = KeyboardInjector.postKeyState,
        minimizedWindowRestorer: @escaping (
            String?,
            String?
        ) -> KeyboardInjector.MinimizedWindowRestoreResult = {
            KeyboardInjector.restoreMinimizedWindowIfNeeded(
                frontmostBundleIdentifier: $0,
                originBundleIdentifier: $1
            )
        },
        windowCounter: @escaping (pid_t) -> Int? = {
            KeyboardInjector.standardWindowCount(processIdentifier: $0)
        },
        windowActivator: @escaping (pid_t) -> Bool = {
            KeyboardInjector.restoreSingleWindow(processIdentifier: $0)
        },
        applicationActivator: @escaping (pid_t) -> Bool = {
            KeyboardInjector.activateApplication(processIdentifier: $0)
        },
        appSwitcherSelectedApplication: @escaping () -> KeyboardInjector.AppSwitcherSelection? = {
            KeyboardInjector.appSwitcherSelectedApplication()
        },
        appSwitcherHudState: @escaping () -> KeyboardInjector.AppSwitcherHudState = {
            KeyboardInjector.appSwitcherHudState()
        },
        appSwitcherHighlightedTitle: @escaping () -> String? = {
            KeyboardInjector.appSwitcherHighlightedTitle()
        },
        appSwitcherDockWindowCount: @escaping () -> Int = {
            KeyboardInjector.dockWindowCount()
        },
        appSwitcherDismissObserverInstaller:
            @escaping (@escaping () -> Void) -> (() -> Void)? =
            HIDRemoteMonitor.installMouseClickDismissObserver,

        frontmostProcessIdentifier: @escaping () -> pid_t? = {
            NSWorkspace.shared.frontmostApplication?.processIdentifier
        }
    ) {
        self.settings = settings
        self.profileID = profileID
        self.targetFingerprint = targetFingerprint
        self.excludedFingerprints = excludedFingerprints
        self.eventSuppressor = eventSuppressor
        self.ownsEventSuppressor = ownsEventSuppressor
        self.scheduler = scheduler
        self.minimizedWindowRestorer = minimizedWindowRestorer
        self.windowCounter = windowCounter
        self.windowActivator = windowActivator
        self.applicationActivator = applicationActivator
        self.appSwitcherSelectedApplication = appSwitcherSelectedApplication
        self.appSwitcherHudState = appSwitcherHudState
        self.appSwitcherHighlightedTitle = appSwitcherHighlightedTitle
        self.appSwitcherDockWindowCount = appSwitcherDockWindowCount
        self.appSwitcherDismissObserverInstaller = appSwitcherDismissObserverInstaller
        self.frontmostProcessIdentifier = frontmostProcessIdentifier
        self.permissionPoll = permissionPoll
        self.runtimePermissions = runtimePermissions
        self.appSwitcherSession = KeyboardInjector.AppSwitcherSession(
            keyStatePoster: appSwitcherKeyStatePoster,
            scheduler: { delay, event in
                scheduler.schedule(
                    afterMilliseconds: delay,
                    repeatingEveryMilliseconds: nil,
                    event
                )
            }
        )
        self.appSwitcherSession.setDiagnosticLogger { message in
            diagnosticLogger("HID APP SWITCHER EVENT " + message)
        }
        self.actionPerformer = actionPerformer ?? { _, _, configured in
            KeyboardInjector.send(
                configured.action,
                shortcut: configured.shortcut,
                applicationProfile: settings.customApplicationProfile(
                    id: configured.applicationProfileID
                )
            )
        }
        self.holdBeginPerformer = holdBeginPerformer ?? { configured in
            guard KeyboardInjector.isAccessibilityTrusted, let key = configured.holdableKey
            else { return false }
            return KeyboardHoldExecution.shared.begin(.init(key))
        }
        self.holdEndPerformer = holdEndPerformer ?? { reason in
            KeyboardHoldExecution.shared.end(reason: reason)
        }
        self.holdTargetResolver = holdTargetResolver
        self.overrideActionPerformer = overrideActionPerformer
        self.hasOverrideBinding = hasOverrideBinding
        self.frontmostBundleIdentifier = frontmostBundleIdentifier
        self.diagnosticLogger = diagnosticLogger
        self.monotonicNow = monotonicNow
        self.karabinerElementsInstalled = karabinerElementsInstalled
        self.prepareNativeKeys = prepareNativeKeys
        self.restoreNativeKeys = restoreNativeKeys
        self.directionalNativeFallback = directionalNativeFallback
    }

    func assignProfileID(_ profileID: UUID) {
        self.profileID = profileID
    }

    static var inputMonitoringAccess: IOHIDAccessType {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
    }

    static var isInputMonitoringGranted: Bool {
        inputMonitoringAccess == kIOHIDAccessTypeGranted
    }

    @discardableResult
    static func requestInputMonitoringAccess() -> Bool {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    func start(
        powerKeySuppressed: Bool,
        allowedLocationIDs: Set<UInt32>? = nil,
        allowBackOnly: Bool = false
    ) {
        stop()
        self.allowedLocationIDs = allowedLocationIDs
        backOnlyMode = allowBackOnly && !settings.customMappingEnabled
        guard settings.customMappingEnabled || backOnlyMode else {
            updateStatus(LocalizedMessage("button_mapping.status.system_managed"))
            return
        }
        let inputGranted = Self.isInputMonitoringGranted
        let accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
        AppLogger.shared.write(
            "HID PERMISSIONS input=\(inputGranted) accessibility=\(accessibilityGranted)"
        )
        // The HID service may not exist yet if the remote is asleep at launch.
        // Keep listening for a match when activation itself verifies the key map.
        let verifiesPowerSuppressionOnActivation = prepareNativeKeys != nil && !backOnlyMode
        guard HIDPermissionGate.canMonitor(
            mappingEnabled: settings.customMappingEnabled || backOnlyMode,
            inputMonitoringGranted: inputGranted,
            accessibilityGranted: accessibilityGranted,
            powerKeySuppressed: powerKeySuppressed || backOnlyMode,
            verifiesPowerSuppressionOnActivation: verifiesPowerSuppressionOnActivation
        ) else {
            if !inputGranted {
                updateStatus(LocalizedMessage("button_mapping.permission.input_monitoring_required"))
            } else if !accessibilityGranted {
                updateStatus(LocalizedMessage("button_mapping.permission.accessibility_required"))
            } else {
                updateStatus(LocalizedMessage("button_mapping.error.power_suppression_failed"))
                AppLogger.shared.write("HID START rejected power_suppressed=false")
            }
            return
        }
        // 报告线程不能直接查 TCC：两个查询都是同步 IPC。这里在主线程记录一次，
        // 之后由权限轮询线程更新，报告线程只读这份快照。
        permissionsGranted = inputGranted && accessibilityGranted
        if !powerKeySuppressed && verifiesPowerSuppressionOnActivation {
            diagnosticLogger("HID START phase=waiting reason=native_mapping_not_verified")
        }

        if settings.customMappingEnabled {
            let suppressionReady = eventSuppressor.start()
            AppLogger.shared.write("HID FILTER ready=\(suppressionReady)")
            // 兜底默认值只在编译期按架构决定，自动化里只有 arm64 那份真正跑过测试；
            // 把生效值写进会话日志，现场不必再靠一次性探针判断这台机器有没有开窗口。
            AppLogger.shared.write(
                "HID FILTER directional_fallback="
                    + (directionalNativeFallback ? "true" : "false")
            )
        }

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching = [
            kIOHIDVendorIDKey as String: 0x2717,
            kIOHIDProductIDKey as String: 0x32B8,
        ] as CFDictionary
        IOHIDManagerSetDeviceMatching(manager, matching)

        let context = Unmanaged.passUnretained(self).toOpaque()
        let usesDeviceReportCallback = self.usesDeviceReportCallback
        IOHIDManagerRegisterDeviceMatchingCallback(manager, hidDeviceMatched, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, hidDeviceRemoved, context)
        IOHIDManagerRegisterInputReportWithTimeStampCallback(
            manager,
            hidInputReportWithTimeStamp,
            context
        )
        // 报告回调放到专用线程：主线程排队会让原生音量事件先于拦截登记生效。
        // 线程无法就绪时退回主线程，保持原有可用性而不是直接失效。
        let dedicatedReportRunLoop = self.reportRunLoop.start()
        let reportRunLoop = dedicatedReportRunLoop ?? RunLoop.main.getCFRunLoop()
        scheduledReportRunLoop = reportRunLoop
        // 这一行决定现场日志能否区分「提前登记生效」与「报告仍在主线程排队」，
        // 没有它就无法从日志判断本次修复是否真的运行在新路径上。
        AppLogger.shared.write(
            dedicatedReportRunLoop == nil
                ? "HID REPORT runloop mode=main reason=dedicated_thread_unavailable"
                : "HID REPORT runloop mode=dedicated thread=sayall.hid.reports"
        )
        AppLogger.shared.write(
            "HID REPORT path=\(usesDeviceReportCallback ? "device+manager" : "manager")"
        )
        IOHIDManagerScheduleWithRunLoop(
            manager,
            reportRunLoop,
            CFRunLoopMode.commonModes.rawValue
        )

        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            IOHIDManagerUnscheduleFromRunLoop(
                manager,
                reportRunLoop,
                CFRunLoopMode.commonModes.rawValue
            )
            scheduledReportRunLoop = nil
            self.reportRunLoop.stop()
            eventSuppressor.stop()
            let karabinerInstalled = karabinerElementsInstalled()
            if let exclusiveMessageKey = Self.deviceOpenFailureMessageKey(
                result: result,
                karabinerElementsInstalled: karabinerInstalled
            ) {
                updateStatus(LocalizedMessage(exclusiveMessageKey))
                AppLogger.shared.write(
                    "HID MANAGER OPEN BLOCKED reason=exclusive_access " +
                        "karabiner_installed=\(karabinerInstalled) result=\(result)"
                )
            } else {
                updateStatus(LocalizedMessage(
                    "button_mapping.error.remote_read_failed",
                    arguments: [String(result)]
                ))
                // 这个分支原先不写日志：管理器打不开时现场只剩后续的设备级失败，
                // 无法判断是「管理器没打开」还是「设备没打开」。2026-12-01 的
                // `kIOReturnNotPermitted` 现场就是缺这一行才无法自证。
                AppLogger.shared.write(
                    "HID MANAGER OPEN FAILED result=\(result) " +
                        "symbol=\(Self.ioReturnSymbol(result)) " +
                        "karabiner_installed=\(karabinerInstalled) " +
                        "input=\(inputGranted) accessibility=\(accessibilityGranted)"
                )
            }
            return
        }
        self.manager = manager
        // 会话在此开启：此前的任何在途快照都属于上一次会话，不能登记；
        // 之后的设备、位置与权限变化由 `refreshPrearmRouting()` 在会话内刷新。
        prearmSession.begin(makePrearmRouting())
        startPermissionMonitor()
        updateStatus(LocalizedMessage("button_mapping.status.waiting_for_device"))
        AppLogger.shared.write(
            "HID START mode=adaptive back_only=\(backOnlyMode) " +
                "allowlist_configured=\(allowedLocationIDs != nil) " +
                "allowlist_count=\(allowedLocationIDs?.count ?? 0) " +
                "target_bound=\(targetFingerprint != nil)"
        )
    }

    func stop() {
        // 先结束提前登记会话：共享 suppressor 不会在这里关闭，若不推进代数，
        // 已经在报告线程上读到旧快照的回调仍会写入吞键的陈旧记录。
        prearmSession.end()
        // 停止监视必须同时抬起任何仍被按住的键，否则它会一直留在系统里。
        buttonInteractions.cancelAll(reason: "monitor_stopped")
        permissionPollSubscription?.cancel()
        permissionPollSubscription = nil
        resetInputState()
        nativeKeysNeutralized = false
        if ownsEventSuppressor { eventSuppressor.stop() }
        unregisterAllDeviceReportCallbacks()
        probedDevices.forEach {
            IOHIDDeviceClose($0, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        probedDevices.removeAll()
        if let activeDevice {
            IOHIDDeviceClose(activeDevice, IOOptionBits(kIOHIDOptionsTypeNone))
            self.activeDevice = nil
            deviceFingerprint = nil
            activeDeviceIsSeized = false
        }
        if let manager {
            IOHIDManagerUnscheduleFromRunLoop(
                manager,
                scheduledReportRunLoop ?? RunLoop.main.getCFRunLoop(),
                CFRunLoopMode.commonModes.rawValue
            )
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            self.manager = nil
        }
        scheduledReportRunLoop = nil
        if reportRunLoop.stop() {
            releaseRetiredDeviceReportBuffers()
        }
    }

    deinit {
        if reportRunLoop.stop(waitTimeout: 0.5) {
            releaseRetiredDeviceReportBuffers()
        }
    }

    private static func deviceReportPointer(_ device: IOHIDDevice) -> UInt {
        UInt(bitPattern: Unmanaged.passUnretained(device).toOpaque())
    }

    /// macOS 27 needs a per-device callback because the manager-level callback
    /// stops delivering after the native key mapping is written. The manager
    /// callback remains registered for devices that cannot be opened directly.
    private func registerDeviceReportCallbackIfNeeded(_ device: IOHIDDevice) {
        guard usesDeviceReportCallback else { return }
        let pointer = Self.deviceReportPointer(device)
        deviceReportLock.lock()
        guard !deviceReportPointers.contains(pointer) else {
            deviceReportLock.unlock()
            return
        }
        deviceReportPointers.insert(pointer)
        let runLoop = deviceReportCallbackRunLoop
            ?? scheduledReportRunLoop
            ?? RunLoop.main.getCFRunLoop()
        deviceReportCallbackRunLoop = runLoop
        let maxLength = (IOHIDDeviceGetProperty(
            device,
            kIOHIDMaxInputReportSizeKey as CFString
        ) as? NSNumber)?.intValue ?? 4_096
        let length = CFIndex(max(64, maxLength))
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: Int(length))
        buffer.initialize(repeating: 0, count: Int(length))
        IOHIDDeviceRegisterInputReportWithTimeStampCallback(
            device,
            buffer,
            length,
            hidDeviceInputReportWithTimeStamp,
            Unmanaged.passUnretained(self).toOpaque()
        )
        IOHIDDeviceScheduleWithRunLoop(
            device,
            runLoop,
            CFRunLoopMode.commonModes.rawValue
        )
        deviceReportRegistrations.append(
            DeviceReportRegistration(device: device, buffer: buffer, length: length)
        )
        deviceReportLock.unlock()
        diagnosticLogger("HID REPORT device_callback registered path=device")
    }

    @discardableResult
    private func unregisterDeviceReportCallback(_ device: IOHIDDevice) -> Bool {
        let pointer = Self.deviceReportPointer(device)
        deviceReportLock.lock()
        guard let index = deviceReportRegistrations.firstIndex(where: {
            Self.deviceReportPointer($0.device) == pointer
        }) else {
            deviceReportLock.unlock()
            return false
        }
        let registration = deviceReportRegistrations[index]
        deviceReportLock.unlock()
        IOHIDDeviceRegisterInputReportWithTimeStampCallback(
            registration.device,
            registration.buffer,
            registration.length,
            nil,
            nil
        )
        if let runLoop = deviceReportCallbackRunLoop {
            IOHIDDeviceUnscheduleFromRunLoop(
                registration.device,
                runLoop,
                CFRunLoopMode.commonModes.rawValue
            )
        }
        deviceReportLock.lock()
        if let currentIndex = deviceReportRegistrations.firstIndex(where: {
            Self.deviceReportPointer($0.device) == pointer
        }) {
            let current = deviceReportRegistrations.remove(at: currentIndex)
            deviceReportPointers.remove(pointer)
            // The report thread may still be inside a callback. Keep the
            // buffer alive until the run loop has stopped.
            retiredDeviceReportBuffers.append((current.buffer, current.length))
        }
        deviceReportLock.unlock()
        return true
    }

    private func unregisterAllDeviceReportCallbacks() {
        deviceReportLock.lock()
        let registrations = deviceReportRegistrations
        deviceReportRegistrations.removeAll()
        deviceReportLock.unlock()
        for registration in registrations {
            IOHIDDeviceRegisterInputReportWithTimeStampCallback(
                registration.device,
                registration.buffer,
                registration.length,
                nil,
                nil
            )
            if let runLoop = deviceReportCallbackRunLoop {
                IOHIDDeviceUnscheduleFromRunLoop(
                    registration.device,
                    runLoop,
                    CFRunLoopMode.commonModes.rawValue
                )
            }
        }
        // Keep the device pointers until callbacks are unregistered so a
        // manager report in flight during shutdown cannot run a second time.
        deviceReportLock.lock()
        for registration in registrations {
            let pointer = Self.deviceReportPointer(registration.device)
            deviceReportPointers.remove(pointer)
            retiredDeviceReportBuffers.append((registration.buffer, registration.length))
        }
        deviceReportLock.unlock()
        deviceReportCallbackRunLoop = nil
    }

    private func releaseRetiredDeviceReportBuffers() {
        deviceReportLock.lock()
        let buffers = retiredDeviceReportBuffers
        retiredDeviceReportBuffers.removeAll()
        deviceReportLock.unlock()
        for entry in buffers {
            entry.buffer.deinitialize(count: Int(entry.length))
            entry.buffer.deallocate()
        }
    }

    /// 设备匹配回调在 HID 报告线程上执行，设置、界面和状态必须回到主线程。
    fileprivate func deviceDidMatch(result: IOReturn, device: IOHIDDevice) {
        let retained = Unmanaged.passRetained(device)
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                retained.release()
                return
            }
            self.deviceDidMatchOnMain(result: result, device: retained.takeRetainedValue())
        }
    }

    private func deviceDidMatchOnMain(result: IOReturn, device: IOHIDDevice) {
        guard result == kIOReturnSuccess else {
            diagnosticLogger("HID DEVICE rejected reason=match_error result=\(result)")
            updateStatus(LocalizedMessage("button_mapping.error.device_open_failed"))
            return
        }
        guard Self.isLocationAllowed(
            locationID: Self.locationID(for: device),
            allowedLocationIDs: allowedLocationIDs
        ) else {
            diagnosticLogger(
                "HID DEVICE rejected reason=unsafe_location " +
                    "has_location=\(Self.locationID(for: device) != nil) " +
                    "allowlist_configured=\(allowedLocationIDs != nil)"
            )
            return
        }
        switch Self.deviceMatchDecision(
            reportingFingerprint: Self.fingerprint(for: device),
            activeFingerprint: deviceFingerprint,
            targetFingerprint: targetFingerprint,
            excludedFingerprints: excludedFingerprints()
        ) {
        case let .activate(fingerprint):
            if backOnlyMode {
                probeDevice(device)
            } else {
                _ = activateDevice(device, fingerprint: fingerprint, allowManagerFallback: false)
            }
        case .probe:
            probeDevice(device)
        case let .rejected(reason):
            diagnosticLogger("HID DEVICE rejected reason=\(reason)")
        }
    }

    private func probeDevice(_ device: IOHIDDevice) {
        guard !probedDevices.contains(where: { CFEqual($0, device) }) else { return }
        guard prepareNativeKeyMapping() else { return }
        let monitorResult = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard monitorResult == kIOReturnSuccess else {
            let karabinerInstalled = karabinerElementsInstalled()
            updateStatus(Self.deviceOpenFailureMessage(
                result: monitorResult,
                karabinerElementsInstalled: karabinerInstalled
            ))
            if Self.deviceOpenFailureMessageKey(
                result: monitorResult,
                karabinerElementsInstalled: karabinerInstalled
            ) != nil {
                AppLogger.shared.write(
                    "HID DEVICE PROBE BLOCKED reason=exclusive_access " +
                        "karabiner_installed=\(karabinerInstalled) monitor=\(monitorResult)"
                )
            }
            diagnosticLogger(
                "HID DEVICE PROBE FAILED monitor=\(monitorResult) " +
                    "monitor_symbol=\(Self.ioReturnSymbol(monitorResult)) " +
                    "has_location=\(Self.locationID(for: device) != nil) " +
                    "permissions=\(permissionsGranted)"
            )
            return
        }
        registerDeviceReportCallbackIfNeeded(device)
        probedDevices.append(device)
        diagnosticLogger("HID DEVICE probing mode=monitored")
    }

    private func promoteProbedDevice(_ device: IOHIDDevice, fingerprint: String) -> Bool {
        guard let selectedIndex = probedDevices.firstIndex(where: { CFEqual($0, device) }) else {
            return false
        }
        guard prepareNativeKeyMapping() else { return false }
        let selectedDevice = probedDevices.remove(at: selectedIndex)
        probedDevices.forEach {
            unregisterDeviceReportCallback($0)
            IOHIDDeviceClose($0, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        probedDevices.removeAll()
        activeDevice = selectedDevice
        deviceFingerprint = fingerprint
        activeDeviceIsSeized = false
        updateStatus(LocalizedMessage(
            eventSuppressor.isRunning
                ? "button_mapping.status.connected_fallback"
                : "button_mapping.status.connected_system_actions_may_remain"
        ))
        AppLogger.shared.write("HID CONNECTED mode=probed")
        return true
    }

    @discardableResult
    private func activateDevice(
        _ device: IOHIDDevice,
        fingerprint: String,
        allowManagerFallback: Bool
    ) -> Bool {
        // Write the key mappings before the device is opened, in the launch order:
        // voice mapping first, ordinary keys second. After a wake or a reconnect the
        // HID service is new and starts with an empty effective key map. On Intel the
        // voice key stayed F5 after wake although the mapping was written again and
        // read back correct (issue #1294). The launch order is the one that works.
        guard prepareNativeKeyMapping() else { return false }
        let seizeResult = IOHIDDeviceOpen(
            device,
            IOOptionBits(kIOHIDOptionsTypeSeizeDevice)
        )
        if seizeResult == kIOReturnSuccess {
            registerDeviceReportCallbackIfNeeded(device)
            activeDevice = device
            deviceFingerprint = fingerprint
            activeDeviceIsSeized = true
            updateStatus(LocalizedMessage("button_mapping.status.connected"))
            AppLogger.shared.write("HID CONNECTED mode=seized")
            return true
        }

        let monitorResult = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        let karabinerInstalled = karabinerElementsInstalled()
        if let exclusiveMessageKey = Self.deviceOpenFailureMessageKey(
            result: monitorResult,
            karabinerElementsInstalled: karabinerInstalled
        ) {
            updateStatus(LocalizedMessage(exclusiveMessageKey))
            AppLogger.shared.write(
                "HID DEVICE OPEN BLOCKED reason=exclusive_access " +
                    "karabiner_installed=\(karabinerInstalled) " +
                    "seize=\(seizeResult) monitor=\(monitorResult)"
            )
            return false
        }
        guard monitorResult == kIOReturnSuccess || allowManagerFallback else {
            updateStatus(LocalizedMessage("button_mapping.error.device_read_failed", arguments: [String(monitorResult)]))
            // 现场只有十进制负数错误码，2026-12-01 那次要手工换算才知道是
            // `kIOReturnNotPermitted`；两类码的处置完全不同（被占用可退出占用方，
            // 不允许只能查权限或重启系统），所以在这里就还原成符号名。
            AppLogger.shared.write(
                "HID DEVICE OPEN FAILED seize=\(seizeResult) monitor=\(monitorResult) " +
                    "seize_symbol=\(Self.ioReturnSymbol(seizeResult)) " +
                    "monitor_symbol=\(Self.ioReturnSymbol(monitorResult)) " +
                    "has_location=\(Self.locationID(for: device) != nil) " +
                    "permissions=\(permissionsGranted) " +
                    "karabiner_installed=\(karabinerInstalled)"
            )
            return false
        }

        if monitorResult == kIOReturnSuccess {
            registerDeviceReportCallbackIfNeeded(device)
        }
        activeDevice = device
        deviceFingerprint = fingerprint
        activeDeviceIsSeized = false
        updateStatus(
            LocalizedMessage(
                eventSuppressor.isRunning
                    ? "button_mapping.status.connected_fallback"
                    : "button_mapping.status.connected_system_actions_may_remain"
            )
        )
        if monitorResult == kIOReturnSuccess {
            AppLogger.shared.write(
                "HID CONNECTED mode=monitored " +
                    AppLogger.errorFields(
                        domain: "io_return",
                        code: Int(seizeResult),
                        fieldPrefix: "seize_error"
                    )
            )
        } else {
            AppLogger.shared.write(
                "HID CONNECTED mode=manager_report " +
                    AppLogger.errorFields(
                        domain: "io_return",
                        code: Int(seizeResult),
                        fieldPrefix: "seize_error"
                    ) + " " +
                    AppLogger.errorFields(
                        domain: "io_return",
                        code: Int(monitorResult),
                        fieldPrefix: "monitor_error"
                    )
            )
        }
        return true
    }

    fileprivate func deviceDidRemove(device: IOHIDDevice) {
        let retained = Unmanaged.passRetained(device)
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                retained.release()
                return
            }
            self.deviceDidRemoveOnMain(device: retained.takeRetainedValue())
        }
    }

    private func deviceDidRemoveOnMain(device: IOHIDDevice) {
        if let activeDevice, CFEqual(activeDevice, device) {
            unregisterDeviceReportCallback(activeDevice)
            IOHIDDeviceClose(activeDevice, IOOptionBits(kIOHIDOptionsTypeNone))
            self.activeDevice = nil
            deviceFingerprint = nil
            resetInputState()
            nativeKeysNeutralized = false
            activeDeviceIsSeized = false
            updateStatus(LocalizedMessage("button_mapping.status.disconnected"))
            AppLogger.shared.write("HID DISCONNECTED")
            return
        }
        guard let probeIndex = probedDevices.firstIndex(where: { CFEqual($0, device) }) else {
            return
        }
        let probedDevice = probedDevices.remove(at: probeIndex)
        unregisterDeviceReportCallback(probedDevice)
        IOHIDDeviceClose(probedDevice, IOOptionBits(kIOHIDOptionsTypeNone))
        diagnosticLogger("HID DEVICE probe_removed")
    }

    fileprivate func handleReport(
        from device: IOHIDDevice,
        reportID: UInt32,
        data: Data,
        timestampNanoseconds: UInt64? = nil,
        path: HIDReportCallbackPath
    ) {
        // macOS 27 同时投递 manager 与 device 回调。按实际到达的报告去重：
        // 注册成功但不再投递的通道不能阻止另一条通道继续工作。
        let reportUptime = timestampNanoseconds ?? monotonicNow()
        let diagnosticsNow = monotonicNow()
        let devicePointer = Self.deviceReportPointer(device)
        deviceReportLock.lock()
        let hasDeviceCallback = deviceReportPointers.contains(devicePointer)
        deviceReportLock.unlock()
        // 只有已经为这个设备注册 device 回调的 monitor 才需要双路径去重和健康诊断。
        // 其他 monitor 只走 manager 通道，不能把它们误报成 device_silent。
        if path != .simulated, hasDeviceCallback {
            let key = HIDReportDeduplicationKey(
                devicePointer: devicePointer,
                reportID: reportID,
                data: data
            )
            reportDeduplicationLock.lock()
            let duplicate = reportDeduplicationCache.shouldDrop(
                key: key,
                timestampNanoseconds: diagnosticsNow
            )
            reportDeduplicationLock.unlock()
            recordPathReport(path: path, duplicate: duplicate, nowNanoseconds: diagnosticsNow)
            if duplicate { return }
        }
        // 登记必须在本线程立刻完成：系统原生音量事件可能早于主线程处理报告。
        prearmManagedNativeEvents(from: device, reportID: reportID, data: data)
        // 报告时刻在进入主线程之前定下来：主线程一旦排队，处理时刻就不再代表
        // 用户真正按下或松开的时间。
        let retained = Unmanaged.passRetained(device)
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                retained.release()
                return
            }
            self.handleReportOnMain(
                from: retained.takeRetainedValue(),
                reportID: reportID,
                data: data,
                timestampNanoseconds: reportUptime,
                path: path
            )
        }
    }

    private func recordPathReport(
        path: HIDReportCallbackPath,
        duplicate: Bool,
        nowNanoseconds: UInt64
    ) {
        let events = pathHealth.record(
            path: path,
            duplicate: duplicate,
            nowNanoseconds: nowNanoseconds,
            recoveryEnabled: usesDeviceReportCallback
        )
        for event in events {
            switch event {
            case .deviceDeliveryConfirmed:
                diagnosticLogger("HID REPORT PATH device_delivery=confirmed")
            case .deviceDeliveryRecovered:
                diagnosticLogger("HID REPORT PATH device_delivery=recovered")
            case .managerFallback:
                diagnosticLogger("HID REPORT PATH fallback=manager reason=device_silent")
            case let .window(window):
                diagnosticLogger(
                    "HID REPORT PATH WINDOW window_ms=\(window.windowMilliseconds) " +
                        "device_reports=\(window.deviceReports) " +
                        "manager_reports=\(window.managerReports) " +
                        "duplicates=\(window.duplicateReports) " +
                        "manager_fallback=\(window.fallbackReports) " +
                        "device_healthy=\(window.deviceHealthy)"
                )
            case let .recoveryCandidate(attempt, managerReports):
                diagnosticLogger(
                    "HID REPORT PATH watchdog result=candidate reason=device_silent " +
                        "attempt=\(attempt) manager_reports=\(managerReports)"
                )
                requestDeviceCallbackRecovery()
            case let .recoveryExhausted(attempts):
                diagnosticLogger(
                    "HID REPORT PATH watchdog result=exhausted reason=device_silent " +
                        "attempts=\(attempts)"
                )
            }
        }
    }

    /// manager 仍在投递、device 连续两个窗口没有投递时，重挂一次 device 回调。
    /// 退避与尝试上限由 `HIDReportPathHealth` 维护；即使重挂失败，manager 通道仍会继续处理报告。
    private func requestDeviceCallbackRecovery() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.usesDeviceReportCallback, let device = self.activeDevice else {
                self?.diagnosticLogger(
                    "HID REPORT PATH watchdog result=unavailable reason=no_active_device"
                )
                return
            }
            let removed = self.unregisterDeviceReportCallback(device)
            self.deviceReportCallbackRunLoop = nil
            if removed {
                self.registerDeviceReportCallbackIfNeeded(device)
                self.diagnosticLogger(
                    "HID REPORT PATH watchdog result=callback_reregistered reason=device_silent"
                )
            } else {
                self.diagnosticLogger(
                    "HID REPORT PATH watchdog result=skipped reason=registration_missing"
                )
            }
        }
    }

    /// 只读取报告字节、设备属性与路由快照，不访问设置对象或界面，
    /// 因此可以安全地运行在 HID 报告线程上。
    ///
    /// 提前登记必须与主线程使用同一套判定：被排除的指纹、非目标设备、
    /// 位置不在白名单或映射已关闭时，主线程不会处理该报告，也就不允许
    /// 提前登记拦截，否则会吞掉用户真实键盘的按键。
    private func prearmManagedNativeEvents(from device: IOHIDDevice, reportID: UInt32, data: Data) {
        guard eventSuppressor.acceptsPrearm else { return }
        guard let ticket = prearmSession.current() else { return }
        let routing = ticket.payload
        guard routing.enabled else { return }
        guard let usages = RemoteHIDReportParser.usages(reportID: reportID, data: data) else {
            return
        }
        var events = Set<RemoteNativeEvent>()
        for usage in usages {
            guard let button = RemoteButton.usageMap[usage],
                  Self.prearmsNativeEvent(
                      for: button,
                      seized: routing.deviceSeized,
                      neutralized: routing.nativeKeysNeutralized,
                      directionalFallback: directionalNativeFallback
                  ) else { continue }
            events.formUnion(button.nativeEvents)
        }
        guard !events.isEmpty else { return }
        guard Self.isLocationAllowed(
            locationID: Self.locationID(for: device),
            allowedLocationIDs: routing.allowedLocationIDs
        ) else { return }
        guard case .accepted = Self.reportRoutingDecision(
            reportingFingerprint: Self.fingerprint(for: device),
            activeFingerprint: routing.activeFingerprint,
            targetFingerprint: routing.targetFingerprint,
            excludedFingerprints: routing.excludedFingerprints
        ) else { return }
        // 这两项与 `shouldArmNativeEvent` 同一判据：主线程不登记的事件，
        // 报告线程也不能登记。否则映射已生效的机型会留下过期待匹配记录，
        // 把用户真实键盘上的音量键吞掉一次。
        guard Self.needsEventLevelArm(
            seized: routing.deviceSeized,
            neutralized: routing.nativeKeysNeutralized
        ) else { return }
        // 权限只读快照：报告线程不执行同步 TCC 查询。
        guard routing.permissionsGranted else { return }
        // 校验会话代数与写入必须在同一临界区内完成。共享 suppressor 不随本监视器
        // `stop()` 关闭，若只在上面读过快照，`stop()` 之后回到这里仍会写入陈旧记录。
        prearmSession.perform(ticket) { _ in
            eventSuppressor.prearm(nativeEvents: events)
        }
    }

    /// 音量与 TV 是否仍需事件级拦截。主线程与报告线程共用，避免判据漂移。
    static func needsEventLevelArm(seized: Bool, neutralized: Bool) -> Bool {
        !seized || !neutralized
    }

    /// 方向键是否启用事件级兜底。
    ///
    /// Intel 与 Apple Silicon 都已出现「映射回读通过 ≠ 系统停止投递」：2026-11-28
    /// Apple Silicon 现场在鼠标方向动作中同时移动光标并触发 Codex 上键。方向键的
    /// 原生码与实体键盘完全同码，因此只在遥控器原始报告到来后开启有界窗口，并在
    /// 松键时清理；不能让它成为常驻吞键窗口。
    static let directionalNativeFallbackEnabled = true

    /// 报告线程可以提前登记的原生事件。
    ///
    /// TV 与音量始终由 App 执行，判据与外层 `needsEventLevelArm` 一致。
    /// 方向键不同：monitored 且源头映射未生效时，默认左右动作故意走原生透传，
    /// 原生事件本身就是那一次移动；此时提前登记会把它吞掉，按键完全没有反应。
    /// 因此方向键要求「非独占 + 映射已回读生效 + 本构建启用了方向键兜底」，
    /// 这正是 Intel 上原生方向键比主线程登记早到约 200 ms、单次按下移动两格的现场条件。
    ///
    /// 判据自带完整答案（不依赖调用点的粗筛），因此可以直接单测。
    static func prearmsNativeEvent(
        for button: RemoteButton,
        seized: Bool,
        neutralized: Bool,
        directionalFallback: Bool
    ) -> Bool {
        if button == .tv || button == .volumeUp || button == .volumeDown {
            return Self.needsEventLevelArm(seized: seized, neutralized: neutralized)
        }
        return button.isDirectional && directionalFallback && !seized && neutralized
    }

    /// 由主线程在启用状态、允许位置、目标设备或排除列表变化时刷新，
    /// 供报告线程只读使用。会话未开启时是空操作，不会留下陈旧快照。
    private func refreshPrearmRouting() {
        prearmSession.update(makePrearmRouting())
    }

    /// 只读取主线程已经记录的状态：不做 TCC 查询、不触碰界面。
    private func makePrearmRouting() -> PrearmRouting {
        var routing = PrearmRouting()
        routing.enabled = settings.customMappingEnabled && (prepareNativeKeys == nil || nativeKeysNeutralized)
        routing.activeFingerprint = deviceFingerprint
        routing.targetFingerprint = targetFingerprint
        routing.excludedFingerprints = excludedFingerprints()
        routing.allowedLocationIDs = allowedLocationIDs
        routing.deviceSeized = activeDeviceIsSeized
        routing.nativeKeysNeutralized = nativeKeysNeutralized
        routing.permissionsGranted = permissionsGranted
        return routing
    }

    private func handleReportOnMain(
        from device: IOHIDDevice,
        reportID: UInt32,
        data: Data,
        timestampNanoseconds: UInt64,
        path: HIDReportCallbackPath
    ) {
        guard manager != nil else {
            diagnosticLogger("HID REPORT rejected reason=monitor_inactive path=\(path.logName)")
            return
        }
        guard settings.customMappingEnabled || backOnlyMode else {
            diagnosticLogger("HID REPORT rejected reason=mapping_disabled path=\(path.logName)")
            return
        }
        guard Self.isLocationAllowed(
            locationID: Self.locationID(for: device),
            allowedLocationIDs: allowedLocationIDs
        ) else {
            diagnosticLogger(
                "HID REPORT rejected reason=unsafe_location " +
                    "report_id=\(reportID) bytes=\(data.count) " +
                    "has_location=\(Self.locationID(for: device) != nil) " +
                    "allowlist_configured=\(allowedLocationIDs != nil) path=\(path.logName)"
            )
            return
        }
        let routing = Self.reportRoutingDecision(
            reportingFingerprint: Self.fingerprint(for: device),
            activeFingerprint: deviceFingerprint,
            targetFingerprint: targetFingerprint,
            excludedFingerprints: excludedFingerprints()
        )
        let fingerprint: String
        switch routing {
        case let .accepted(value):
            fingerprint = value
        case let .rejected(reason):
            diagnosticLogger("HID REPORT rejected reason=\(reason) path=\(path.logName)")
            return
        }
        let discoveryUsages: Set<UInt16>?
        if deviceFingerprint == nil, targetFingerprint == nil {
            guard let usages = parsedUsages(
                reportID: reportID,
                data: data,
                source: "device",
                path: path
            ) else {
                return
            }
            guard Self.shouldPromoteDiscoveryReport(usages: usages) else {
                diagnosticLogger(
                    "HID REPORT deferred reason=discovery_no_known_button source=device " +
                        "id=\(reportID) bytes=\(data.count) usage_count=\(usages.count) " +
                        "path=\(path.logName)"
                )
                return
            }
            discoveryUsages = usages
        } else {
            discoveryUsages = nil
        }
        if deviceFingerprint == nil {
            if !promoteProbedDevice(device, fingerprint: fingerprint) {
                guard activateDevice(
                    device,
                    fingerprint: fingerprint,
                    allowManagerFallback: true
                ) else {
                    diagnosticLogger(
                        "HID REPORT rejected reason=device_activation_failed path=\(path.logName)"
                    )
                    return
                }
            }
        }
        guard runtimePermissionsAreValid() else {
            diagnosticLogger(
                "HID REPORT rejected reason=runtime_permission_revoked path=\(path.logName)"
            )
            releaseForRevokedPermissions()
            return
        }
        if let discoveryUsages {
            processParsedReport(
                reportID: reportID,
                data: data,
                source: "device",
                usages: discoveryUsages,
                timestampNanoseconds: timestampNanoseconds,
                path: path
            )
        } else {
            parseAndProcess(
                reportID: reportID,
                data: data,
                source: "device",
                timestampNanoseconds: timestampNanoseconds,
                path: path
            )
        }
    }

    fileprivate func reportCallbackRejected(
        reason: String,
        result: IOReturn,
        reportLength: CFIndex,
        path: HIDReportCallbackPath
    ) {
        diagnosticLogger(
            "HID REPORT callback_rejected reason=\(reason) result=\(result) " +
                "bytes=\(max(0, reportLength)) path=\(path.logName)"
        )
    }

    @discardableResult
    func connectSimulatedDevice(
        fingerprint: String,
        profileID: UUID?,
        isSeized: Bool = true
    ) -> Bool {
        resetInputState()
        guard prepareNativeKeyMapping() else { return false }
        deviceFingerprint = fingerprint
        self.profileID = profileID
        activeDeviceIsSeized = isSeized
        return true
    }

    func handleSimulatedReport(reportID: UInt32, data: Data) {
        handleSimulatedReport(reportID: reportID, data: data, timestampNanoseconds: nil)
    }

    /// 传入报告时刻时按报告时刻计时，否则退回当前单调时钟。
    /// 测试用显式时刻复现「主线程排队把相邻边沿压进同一毫秒」的现场。
    func handleSimulatedReport(
        reportID: UInt32,
        data: Data,
        timestampNanoseconds: UInt64?
    ) {
        guard settings.customMappingEnabled || backOnlyMode else {
            diagnosticLogger(
                "HID REPORT rejected reason=mapping_disabled source=simulated path=simulated"
            )
            return
        }
        guard runtimePermissionsAreValid() else {
            diagnosticLogger(
                "HID REPORT rejected reason=runtime_permission_revoked " +
                    "source=simulated path=simulated"
            )
            return
        }
        parseAndProcess(
            reportID: reportID,
            data: data,
            source: "simulated",
            timestampNanoseconds: timestampNanoseconds ?? monotonicNow(),
            path: .simulated
        )
    }

    func handleSimulatedBackOnlyReport(reportID: UInt32, data: Data) {
        let previousBackOnlyMode = backOnlyMode
        backOnlyMode = true
        defer { backOnlyMode = previousBackOnlyMode }
        handleSimulatedReport(reportID: reportID, data: data)
    }

    private func parseAndProcess(
        reportID: UInt32,
        data: Data,
        source: String,
        timestampNanoseconds: UInt64,
        path: HIDReportCallbackPath
    ) {
        guard let usages = parsedUsages(
            reportID: reportID,
            data: data,
            source: source,
            path: path
        ) else {
            return
        }
        processParsedReport(
            reportID: reportID,
            data: data,
            source: source,
            usages: usages,
            timestampNanoseconds: timestampNanoseconds,
            path: path
        )
    }

    private func parsedUsages(
        reportID: UInt32,
        data: Data,
        source: String,
        path: HIDReportCallbackPath
    ) -> Set<UInt16>? {
        guard let usages = RemoteHIDReportParser.usages(reportID: reportID, data: data) else {
            diagnosticLogger(
                "HID REPORT rejected reason=parse_failed source=\(source) " +
                    "id=\(reportID) bytes=\(data.count) path=\(path.logName)"
            )
            return nil
        }
        return usages
    }

    private func processParsedReport(
        reportID: UInt32,
        data: Data,
        source: String,
        usages: Set<UInt16>,
        timestampNanoseconds: UInt64,
        path: HIDReportCallbackPath
    ) {
        // TV and volume are always managed, unlike intentional left/right passthrough.
        // Register before diagnostics, UI callbacks and configuration lookups.
        if !backOnlyMode {
            for usage in usages.subtracting(activeUsages) {
                guard let button = RemoteButton.usageMap[usage],
                      button == .volumeUp || button == .volumeDown || button == .tv,
                      shouldArmNativeEvent(for: button) else { continue }
                eventSuppressor.arm(button: button, edge: .down)
            }
        }
        diagnosticLogger(
            "HID REPORT accepted source=\(source) id=\(reportID) bytes=\(data.count) " +
                "usage_count=\(usages.count) buttons=\(Self.buttonList(for: usages)) " +
                "path=\(path.logName)"
        )
        if backOnlyMode {
            processBackOnly(usages: usages.intersection([RemoteButton.back.hidUsage]))
        } else {
            process(usages: usages, timestampNanoseconds: timestampNanoseconds)
        }
    }

    func disconnectSimulatedDevice() {
        deviceFingerprint = nil
        resetInputState()
        nativeKeysNeutralized = false
        activeDeviceIsSeized = false
    }

    private func process(usages: Set<UInt16>, timestampNanoseconds: UInt64) {
        let reportMilliseconds = HIDReportClock.milliseconds(
            fromUptimeNanoseconds: timestampNanoseconds
        )
        let pressed = usages.subtracting(activeUsages)
        let released = activeUsages.subtracting(usages)
        if !pressed.isEmpty || !released.isEmpty {
            let timing = recordPhysicalEdgeTiming(
                pressed: pressed,
                released: released,
                now: timestampNanoseconds
            )
            diagnosticLogger(
                "HID EDGE pressed=\(Self.buttonList(for: pressed)) " +
                    "released=\(Self.buttonList(for: released))" + timing
            )
        }
        // Only classify the two documented remote voice usages. General key
        // contents and report bytes never enter this diagnostic.
        for (usage, kind) in [(UInt16(0x3E), "f5"), (UInt16(0x0C), "letter_i")] {
            if pressed.contains(usage) || released.contains(usage) {
                diagnosticLogger(
                    "HID VOICE_USAGE source_kind=\(kind) " +
                        "edge=\(pressed.contains(usage) ? "down" : "up") " +
                        "phase=observed correlation=timing_only system_fn_delivery=unknown"
                )
            }
        }
        let voicePressed = pressed.contains(UInt16(0x3E)) || pressed.contains(UInt16(0x0C))
        let voiceReleased = released.contains(UInt16(0x3E)) || released.contains(UInt16(0x0C))
        if voicePressed {
            voicePressActive = true
            voicePressProfileID = profileID
            onVoiceUsageDown?(profileID)
        }
        if voiceReleased {
            let releasedProfileID = voicePressActive ? voicePressProfileID : profileID
            voicePressActive = false
            voicePressProfileID = nil
            onVoiceUsageUp?(releasedProfileID)
        }
        activeUsages = usages
        onActiveButtons?(profileID, RemoteButton.buttons(for: usages))

        for usage in pressed.sorted() {
            guard let button = RemoteButton.usageMap[usage] else { continue }
            let preflightProfileID = profileID
            let preflightRecognizesDoubleClick = settings.configuredAction(
                for: button,
                trigger: .doubleClick,
                profileID: preflightProfileID
            ).action != .disabled || hasOverrideBinding(
                preflightProfileID,
                button,
                .doubleClick
            )
            let preflightRecognizesLongPress = settings.configuredAction(
                for: button,
                trigger: .longPress,
                profileID: preflightProfileID
            ).action != .disabled || hasOverrideBinding(
                preflightProfileID,
                button,
                .longPress
            )
            let preflightAction = settings.action(for: button, profileID: preflightProfileID)
            // An explicit binding owns the click even when it resolves to the same arrow.
            let preflightHasSingleClickOverride = settings.configuredActionOverride?(
                preflightProfileID, button, .singleClick
            ) != nil || hasOverrideBinding(preflightProfileID, button, .singleClick)
            let usesNativePassthrough = preflightProfileID != nil &&
                (settings.buttonInteractionSettings(profileID: preflightProfileID).modes[button.rawValue] == nil ||
                 settings.buttonInteractionSettings(profileID: preflightProfileID).migratedRepeatButtons?.contains(button.rawValue) == true) &&
                settings.interactionModeOverride?(preflightProfileID, button) == nil &&
                !preflightHasSingleClickOverride &&
                claimsRuntimeButton?(preflightProfileID, button) != true && shouldUseNativePassthrough(
                button: button,
                action: preflightAction,
                recognizesDoubleClick: preflightRecognizesDoubleClick,
                recognizesLongPress: preflightRecognizesLongPress
            )
            // Seizing one HID interface does not guarantee that sibling interfaces
            // stop emitting native events. Every managed press owns its native
            // descriptors; intentional passthrough and marked host events remain free.
            if !usesNativePassthrough,
               shouldArmNativeEvent(for: button) || preflightAction == .appSwitcher,
               button != .volumeUp, button != .volumeDown, button != .tv {
                eventSuppressor.arm(button: button, edge: .down)
            }
            var shouldPerformAction = true
            if let deviceFingerprint,
               let routing = onButtonPressed?(profileID, deviceFingerprint, button) {
                // 报告来自哪台设备，就使用哪台设备的档案。monitor 之前绑定的档案
                // 可能是上一次连接或页面选择留下的，不能用来解析本次按键动作。
                if profileID != routing.profileID {
                    if profileID != nil {
                        diagnosticLogger("HID ROUTE profile_reassigned reason=source_device_changed")
                    }
                    profileID = routing.profileID
                }
                shouldPerformAction = routing.shouldPerformAction
            }
            guard let profileID, shouldPerformAction else {
                if !activeDeviceIsSeized, usesNativePassthrough {
                    eventSuppressor.arm(button: button, edge: .down)
                }
                continue
            }

            // Discovery may associate an existing configured device during the callback.
            let hasSingleClickOverride = settings.configuredActionOverride?(
                profileID, button, .singleClick
            ) != nil || hasOverrideBinding(profileID, button, .singleClick)

            if onRuntimeButton?(profileID, button, .press, reportMilliseconds) == true {
                if !activeDeviceIsSeized, usesNativePassthrough { eventSuppressor.arm(button: button, edge: .down) }
                continue
            }
            let action = settings.action(for: button, profileID: profileID)
            if button == .back, handlePendingLayerCloseBack() {
                continue
            }
            if button == .up || button == .down, handlePendingLayerCloseArrow(button: button) {
                continue
            }
            // 会话期间按键语义完全由切换器会话接管：绑定「切换 App」的按键等价于
            // Tab，方向键/OK/返回按会话规则处理，其余按键结束会话并释放 Command。
            // 映射层配置的双击/长按不参与会话判定，否则已绑定的单击会被静默吞掉。
            let isSwitcherBinding = action == .appSwitcher
            if appSwitcherSession.isActive,
               handleAppSwitcherControlPress(
                   button,
                   usage: usage,
                   isSwitcherBinding: isSwitcherBinding
               ) {
                continue
            }
            if appSwitcherSession.isActive, isSwitcherBinding {
                diagnosticLogger(
                    "HID GESTURE button=\(button.rawValue) trigger=singleClick " +
                        "path=app_switcher"
                )
                guard performAppSwitcherAction(for: button, trigger: .singleClick) else {
                    return
                }
                continue
            }
            if mouseClickOnOKPerformer?(button, .press) == true {
                finishNonRepeatablePress(button)
                diagnosticLogger(
                    "HID GESTURE button=\(button.rawValue) trigger=singleClick path=mouse_click_on_ok"
                )
                continue
            }
            if usesNativePassthrough {
                nativePassthroughUsages.insert(usage)
                diagnosticLogger(
                    "HID NATIVE PASSTHROUGH button=\(button.rawValue) action=\(action.rawValue)"
                )
                continue
            }
            if hasSingleClickOverride {
                diagnosticLogger(
                    "HID ROUTE button=\(button.rawValue) trigger=singleClick " +
                        "path=configured reason=single_click_override override_present=true"
                )
            }
            let snapshot = interactionSnapshot(button: button, profileID: profileID)
            if snapshot.mode == .once, !snapshot.recognizesDouble, !snapshot.recognizesLong {
                guard shouldAcceptRawPress(button: button, action: action,
                    allowsRapidPress: hasSingleClickOverride ||
                        settings.configuredActionOverride?(profileID, button, .doubleClick) != nil ||
                        settings.configuredActionOverride?(profileID, button, .longPress) != nil ||
                        snapshot.single.allowsSingleClickRepeat ||
                        settings.allowsRapidPress(for: button, profileID: profileID),
                    frontmostBundleIdentifier: frontmostBundleIdentifier()) else {
                    diagnosticLogger(
                        "HID PRESS rejected button=\(button.rawValue) " +
                            "action=\(action.rawValue) reason=awaiting_stable_release " +
                            "stable_release_ms=\(HIDRemoteTiming.stableReleaseMilliseconds)" +
                            pressLatchDiagnosticSuffix(for: button)
                    )
                    continue
                }
            }
            diagnosticLogger("HID GESTURE button=\(button.rawValue) path=raw mode=\(snapshot.mode?.rawValue ?? "invalid") external_result=unknown")
            let target = frontmostBundleIdentifier()
            buttonInteractions.handle(.press, button: button, snapshot: snapshot,
                valid: { [weak self] in
                    guard let self else { return false }
                    return self.profileID == profileID && self.runtimePermissionsAreValid() &&
                        self.frontmostBundleIdentifier() == target &&
                        snapshot.hasSameBinding(as: self.interactionSnapshot(button: button, profileID: profileID))
                }, perform: { [weak self] trigger, configured in
                    self?.performConfiguredAction(for: button, trigger: trigger, captured: configured) ?? false
                }, beginHold: { [weak self] configured in
                    self?.holdBeginPerformer(configured) ?? false
                }, endHold: { [weak self] reason in
                    self?.holdEndPerformer(reason)
                }, beginMotion: { [weak self] button, configured in
                    self?.beginMouseMotion?(button, configured)
                }, endMotion: { [weak self] token, reason in
                    self?.endMouseMotion?(token, reason)
                })
        }

        for usage in released {
            let usedNativePassthrough = nativePassthroughUsages.remove(usage) != nil
            if let button = RemoteButton.usageMap[usage],
               !usedNativePassthrough,
               shouldArmNativeEvent(for: button)
                || settings.action(for: button, profileID: profileID) == .appSwitcher {
                eventSuppressor.arm(button: button, edge: .up)
            }
            repeatTimers.removeValue(forKey: usage)?.cancel()
            lastPageRepeatAt.removeValue(forKey: usage)
            if let button = RemoteButton.usageMap[usage] {
                if onRuntimeButton?(profileID, button, .release, reportMilliseconds) == true {
                    continue
                }
                if buttonInteractions.isTracking(button) {
                    buttonInteractions.handle(.release, button: button,
                        snapshot: settings.interactionSnapshot(for: button, profileID: profileID),
                        valid: { false }, perform: { _, _ in false })
                    scheduleNonRepeatableRelease(for: button)
                    continue
                }
                scheduleNonRepeatableRelease(for: button)
                guard processGestureCommands(gestureRecognizer.release(button)) else { return }
            }
        }
    }

    private func processBackOnly(usages: Set<UInt16>) {
        let pressed = usages.subtracting(activeUsages)
        activeUsages = usages
        onActiveButtons?(profileID, RemoteButton.buttons(for: usages))
        guard pressed.contains(RemoteButton.back.hidUsage) else { return }
        let configured = ConfiguredButtonAction(action: .deleteBackward, shortcut: nil)
        guard actionPerformer(.back, .singleClick, configured) else {
            logActionFailure(
                button: .back,
                trigger: .singleClick,
                action: .deleteBackward,
                path: "back_only"
            )
            return
        }
        AppLogger.shared.write(
            "HID BUTTON button=back trigger=singleClick action=deleteBackward path=back_only"
        )
    }

    static func acceptsReport(reportingFingerprint: String?, activeFingerprint: String?) -> Bool {
        guard let reportingFingerprint, let activeFingerprint else { return false }
        return reportingFingerprint == activeFingerprint
    }

    static func resolvedFingerprintForReport(
        reportingFingerprint: String?,
        activeFingerprint: String?,
        targetFingerprint: String?,
        excludedFingerprints: Set<String>
    ) -> String? {
        switch reportRoutingDecision(
            reportingFingerprint: reportingFingerprint,
            activeFingerprint: activeFingerprint,
            targetFingerprint: targetFingerprint,
            excludedFingerprints: excludedFingerprints
        ) {
        case let .accepted(fingerprint): fingerprint
        case .rejected: nil
        }
    }

    static func reportRoutingDecision(
        reportingFingerprint: String?,
        activeFingerprint: String?,
        targetFingerprint: String?,
        excludedFingerprints: Set<String>
    ) -> HIDReportRoutingDecision {
        guard let reportingFingerprint else { return .rejected("fingerprint_unavailable") }
        if let activeFingerprint {
            return reportingFingerprint == activeFingerprint
                ? .accepted(activeFingerprint)
                : .rejected("active_fingerprint_mismatch")
        }
        guard !excludedFingerprints.contains(reportingFingerprint) else {
            return .rejected("excluded_fingerprint")
        }
        if let targetFingerprint {
            return reportingFingerprint == targetFingerprint
                ? .accepted(targetFingerprint)
                : .rejected("target_fingerprint_mismatch")
        }
        return .accepted(reportingFingerprint)
    }

    static func deviceMatchDecision(
        reportingFingerprint: String?,
        activeFingerprint: String?,
        targetFingerprint: String?,
        excludedFingerprints: Set<String>
    ) -> HIDDeviceMatchDecision {
        guard let reportingFingerprint else {
            return .rejected("fingerprint_unavailable")
        }
        guard activeFingerprint == nil else {
            return .rejected("active_device_exists")
        }
        guard !excludedFingerprints.contains(reportingFingerprint) else {
            return .rejected("excluded_fingerprint")
        }
        if let targetFingerprint {
            return reportingFingerprint == targetFingerprint
                ? .activate(targetFingerprint)
                : .rejected("target_mismatch")
        }
        return .probe
    }

    static func shouldPromoteDiscoveryReport(usages: Set<UInt16>) -> Bool {
        !RemoteButton.buttons(for: usages).isEmpty
    }

    static func deviceOpenFailureMessageKey(
        result: IOReturn,
        karabinerElementsInstalled: Bool
    ) -> String? {
        guard result == kIOReturnExclusiveAccess else { return nil }
        return karabinerElementsInstalled
            ? "button_mapping.error.exclusive_access.karabiner"
            : "button_mapping.error.exclusive_access"
    }

    /// 把 `IOHIDDeviceOpen` / `IOHIDManagerOpen` 的十进制失败码还原成符号名。
    /// 只列出本次排查与既有文案涉及的码；未列出的保持 `unknown`，不把推测写成事实。
    static func ioReturnSymbol(_ result: IOReturn) -> String {
        switch result {
        case kIOReturnSuccess: return "success"
        case kIOReturnNotPermitted: return "not_permitted"
        case kIOReturnNotPrivileged: return "not_privileged"
        case kIOReturnExclusiveAccess: return "exclusive_access"
        case kIOReturnNotOpen: return "not_open"
        case kIOReturnNotAttached: return "not_attached"
        case kIOReturnNoDevice: return "no_device"
        case kIOReturnUnsupported: return "unsupported"
        case kIOReturnBadArgument: return "bad_argument"
        case kIOReturnAborted: return "aborted"
        default: return "unknown"
        }
    }

    static func isKarabinerElementsInstalled(
        applicationURL: URL? = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "org.pqrs.Karabiner-Elements"
        ),
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Bool {
        if applicationURL != nil { return true }
        return [
            "/Applications/Karabiner-Elements.app",
            "/Library/Application Support/org.pqrs.Karabiner-Elements",
        ].contains(where: fileExists)
    }

    static func isKarabinerElementsRunning(
        bundleIdentifiers: [String] = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
    ) -> Bool {
        bundleIdentifiers.contains { identifier in
            let normalized = identifier.lowercased()
            return normalized == "org.pqrs.karabiner-elements" ||
                normalized == "org.pqrs.karabiner-eventviewer" ||
                normalized.hasPrefix("org.pqrs.karabiner.")
        }
    }

    private static func deviceOpenFailureMessage(
        result: IOReturn,
        karabinerElementsInstalled: Bool
    ) -> LocalizedMessage {
        if let key = deviceOpenFailureMessageKey(
            result: result,
            karabinerElementsInstalled: karabinerElementsInstalled
        ) {
            return LocalizedMessage(key)
        }
        return LocalizedMessage(
            "button_mapping.error.device_read_failed",
            arguments: [String(result)]
        )
    }

    private static func buttonList(for usages: Set<UInt16>) -> String {
        let buttons = usages.compactMap { RemoteButton.usageMap[$0]?.rawValue }.sorted()
        return buttons.isEmpty ? "none" : buttons.joined(separator: ",")
    }

    /// Records physical edge timing and returns the fields that let a reader tell a
    /// device bounce apart from a real press the stable-release latch swallowed,
    /// instead of correlating `HID EDGE` timestamps by hand.
    private func recordPhysicalEdgeTiming(
        pressed: Set<UInt16>,
        released: Set<UInt16>,
        now: UInt64
    ) -> String {
        var releaseGaps: [String] = []
        var holds: [String] = []
        for usage in pressed.sorted() {
            guard let button = RemoteButton.usageMap[usage] else { continue }
            if let releasedAt = lastPhysicalReleaseAt[button] {
                releaseGaps.append(
                    "\(button.rawValue):\(Self.elapsedMilliseconds(from: releasedAt, to: now))"
                )
            }
            physicalPressStartedAt[button] = now
        }
        for usage in released.sorted() {
            guard let button = RemoteButton.usageMap[usage] else { continue }
            if let startedAt = physicalPressStartedAt.removeValue(forKey: button) {
                holds.append(
                    "\(button.rawValue):\(Self.elapsedMilliseconds(from: startedAt, to: now))"
                )
            }
            lastPhysicalReleaseAt[button] = now
        }
        var suffix = ""
        if !releaseGaps.isEmpty {
            suffix += " since_release_ms=\(releaseGaps.joined(separator: ","))"
        }
        if !holds.isEmpty {
            suffix += " hold_ms=\(holds.joined(separator: ","))"
        }
        return suffix
    }

    /// `latch_remaining_ms` is the nominal time left in the stable-release window at
    /// the moment the press arrived; the window timer is only re-armed by a release.
    private func pressLatchDiagnosticSuffix(for button: RemoteButton) -> String {
        guard let releasedAt = lastPhysicalReleaseAt[button] else {
            return " since_release_ms=unobserved"
        }
        let elapsed = Self.elapsedMilliseconds(from: releasedAt, to: monotonicNow())
        let window = Int(clamping: HIDRemoteTiming.stableReleaseMilliseconds)
        return " since_release_ms=\(elapsed) latch_remaining_ms=\(max(0, window - elapsed))"
    }

    private static func elapsedMilliseconds(from start: UInt64, to end: UInt64) -> Int {
        guard end >= start else { return 0 }
        return Int(clamping: (end - start) / 1_000_000)
    }

    func shouldAcceptRawPress(
        button: RemoteButton,
        action: ButtonAction,
        allowsRapidPress: Bool = false,
        frontmostBundleIdentifier: String? = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    ) -> Bool {
        guard !Self.shouldRepeat(
            action: action,
            frontmostBundleIdentifier: frontmostBundleIdentifier
        ) else { return true }
        guard !allowsRapidPress else {
            finishNonRepeatablePress(button)
            return true
        }
        nonRepeatableReleaseTimers.removeValue(forKey: button)?.cancel()
        return nonRepeatablePressedButtons.insert(button).inserted
    }

    static func shouldRepeat(
        action: ButtonAction,
        frontmostBundleIdentifier: String?
    ) -> Bool {
        guard action.allowsRepeat else { return false }
        guard frontmostBundleIdentifier == PresetApplication.remoteMic.bundleIdentifier else {
            return true
        }
        return ![.arrowUp, .arrowDown, .arrowLeft, .arrowRight].contains(action)
    }

    static func shouldRepeat(
        configured: ConfiguredButtonAction,
        frontmostBundleIdentifier: String?
    ) -> Bool {
        guard configured.allowsSingleClickRepeat else { return false }
        guard frontmostBundleIdentifier == PresetApplication.remoteMic.bundleIdentifier else {
            return true
        }
        if configured.action == .deleteBackward ||
            (configured.action == .customShortcut && configured.shortcut?.keyCode == 51) {
            return true
        }
        return !configured.isDirectionalOrDeleteBackward
    }

    private func shouldUseNativePassthrough(
        button: RemoteButton,
        action: ButtonAction,
        recognizesDoubleClick: Bool,
        recognizesLongPress: Bool
    ) -> Bool {
        guard !nativeKeysNeutralized, !activeDeviceIsSeized,
              !appSwitcherSession.isActive,
              !recognizesDoubleClick,
              !recognizesLongPress,
              frontmostBundleIdentifier() != PresetApplication.remoteMic.bundleIdentifier
        else { return false }
        return (button == .left && action == .arrowLeft) ||
            (button == .right && action == .arrowRight)
    }

    private func scheduleNonRepeatableRelease(for button: RemoteButton) {
        guard nonRepeatablePressedButtons.contains(button) else { return }
        nonRepeatableReleaseTimers.removeValue(forKey: button)?.cancel()
        let timer = scheduler.schedule(
            afterMilliseconds: HIDRemoteTiming.stableReleaseMilliseconds,
            repeatingEveryMilliseconds: nil
        ) { [weak self] in
            self?.finishNonRepeatablePress(button)
        }
        nonRepeatableReleaseTimers[button] = timer
    }

    func finishNonRepeatablePress(_ button: RemoteButton) {
        nonRepeatableReleaseTimers.removeValue(forKey: button)?.cancel()
        nonRepeatablePressedButtons.remove(button)
    }

    /// 翻页在按住重复里按更长的最小间隔执行，避免每 100ms 扫一次辅助功能树。
    static func repeatIsDue(
        lastFireAt: Date?,
        now: Date,
        minimumMilliseconds: UInt64
    ) -> Bool {
        guard let lastFireAt else { return true }
        let elapsed = now.timeIntervalSince(lastFireAt) * 1000
        return elapsed >= Double(minimumMilliseconds)
    }

    private func startRepeatIfNeeded(
        usage: UInt16,
        button: RemoteButton,
        configured: ConfiguredButtonAction
    ) {
        guard let interval = HIDRemoteTiming.repeatIntervalMilliseconds(for: button) else { return }
        guard
            !settings.hasSecondaryAction(for: button, profileID: profileID),
            configured.action != .disabled,
            configured.action != .appSwitcher,
            Self.shouldRepeat(
                configured: configured,
                frontmostBundleIdentifier: frontmostBundleIdentifier()
            )
        else { return }

        let timer = scheduler.schedule(
            afterMilliseconds: HIDRemoteTiming.repeatStartMilliseconds,
            repeatingEveryMilliseconds: interval
        ) { [weak self] in
            guard let self, self.activeUsages.contains(usage) else { return }
            if self.settings.hasSecondaryAction(for: button, profileID: self.profileID) ||
                !Self.shouldRepeat(
                    configured: configured,
                    frontmostBundleIdentifier: self.frontmostBundleIdentifier()
                ) {
                self.repeatTimers.removeValue(forKey: usage)?.cancel()
                return
            }
            guard self.runtimePermissionsAreValid() else {
                self.releaseForRevokedPermissions()
                return
            }
            let current = self.settings.configuredAction(
                for: button, trigger: .singleClick, profileID: self.profileID
            )
            let hasOpaqueOverride = self.hasOverrideBinding(
                self.profileID, button, .singleClick
            ) && self.settings.configuredActionOverride?(
                self.profileID, button, .singleClick
            ) == nil
            guard current == configured, !hasOpaqueOverride else {
                self.repeatTimers.removeValue(forKey: usage)?.cancel()
                return
            }
            if current.action.isPageScroll {
                let now = Date()
                guard Self.repeatIsDue(
                    lastFireAt: self.lastPageRepeatAt[usage],
                    now: now,
                    minimumMilliseconds: HIDRemoteTiming.pageRepeatMinimumMilliseconds
                ) else { return }
                self.lastPageRepeatAt[usage] = now
            }
            if !self.actionPerformer(button, .singleClick, current) {
                self.repeatTimers.removeValue(forKey: usage)?.cancel()
                self.logActionFailure(
                    button: button,
                    trigger: .singleClick,
                    action: current.action,
                    path: "repeat"
                )
            }
        }
        repeatTimers[usage] = timer
    }

    private func processGestureCommands(
        _ commands: [RemoteButtonGestureRecognizer.Command]
    ) -> Bool {
        for command in commands {
            switch command {
            case let .scheduleDoubleClickTimeout(button):
                scheduleDoubleClickTimeout(for: button)
            case let .cancelDoubleClickTimeout(button):
                doubleClickTimers.removeValue(forKey: button)?.cancel()
            case let .scheduleLongPressTimeout(button):
                scheduleLongPressTimeout(for: button)
            case let .cancelLongPressTimeout(button):
                longPressTimers.removeValue(forKey: button)?.cancel()
            case let .trigger(button, trigger):
                diagnosticLogger(
                    "HID GESTURE button=\(button.rawValue) trigger=\(trigger.rawValue) path=recognizer"
                )
                guard performConfiguredAction(for: button, trigger: trigger) else { return false }
            }
        }
        return true
    }

    private func scheduleDoubleClickTimeout(for button: RemoteButton) {
        doubleClickTimers.removeValue(forKey: button)?.cancel()
        let timer = scheduler.schedule(
            afterMilliseconds: HIDRemoteTiming.doubleClickMilliseconds,
            repeatingEveryMilliseconds: nil
        ) { [weak self] in
            guard let self else { return }
            self.doubleClickTimers.removeValue(forKey: button)
            _ = self.processGestureCommands(self.gestureRecognizer.doubleClickTimedOut(button))
        }
        doubleClickTimers[button] = timer
    }

    private func scheduleLongPressTimeout(for button: RemoteButton) {
        longPressTimers.removeValue(forKey: button)?.cancel()
        let timer = scheduler.schedule(
            afterMilliseconds: HIDRemoteTiming.longPressMilliseconds,
            repeatingEveryMilliseconds: nil
        ) { [weak self] in
            guard let self else { return }
            self.longPressTimers.removeValue(forKey: button)
            _ = self.processGestureCommands(self.gestureRecognizer.longPressTimedOut(button))
        }
        longPressTimers[button] = timer
    }

    private func interactionSnapshot(button: RemoteButton, profileID: UUID) -> RemoteButtonInteractionSnapshot {
        var snapshot = settings.interactionSnapshot(for: button, profileID: profileID) { [self] trigger in
            hasOverrideBinding(profileID, button, trigger) &&
                settings.configuredActionOverride?(profileID, button, trigger) == nil
        }
        let repeated = snapshot.mode == .repeatLong ? snapshot.long : snapshot.single
        snapshot.repeatAllowed = Self.shouldRepeat(configured: repeated,
            frontmostBundleIdentifier: frontmostBundleIdentifier())
        // 单击按住 / 长按按住使用当前生效方案里的动作；是否允许按住由该动作自己决定，
        // 不能复用“重复单击”的能力判断。
        if let resolved = holdTargetResolver?(profileID, button) {
            snapshot.holdableSingle = resolved.single
            snapshot.holdableLong = resolved.long
        }
        if let action = snapshot.holdDownAction, action.holdableKey != nil {
            snapshot.repeatAllowed = Self.shouldRepeat(
                action: action.action,
                frontmostBundleIdentifier: frontmostBundleIdentifier()
            )
        }
        // 方案解析后才知道动作是否可按住：不可用就回到“未设置”，不能把整键判死。
        if let mode = snapshot.mode, mode.isHoldDown, !snapshot.blockers(for: mode).isEmpty {
            snapshot.mode = .once
        }
        return snapshot
    }

    /// A button action is a single-press request, not a monitor lifecycle event.
    /// Keep the device monitor alive so one failed action cannot disable every
    /// other button. Device removal and revoked permissions have their own paths.
    private func logActionFailure(
        button: RemoteButton,
        trigger: ButtonTrigger,
        action: ButtonAction,
        path: String
    ) {
        diagnosticLogger(
            "HID ACTION failed button=\(button.rawValue) trigger=\(trigger.rawValue) " +
                "action=\(action.rawValue) path=\(path) monitor_retained=true"
        )
    }

    private func performConfiguredAction(
        for button: RemoteButton,
        trigger: ButtonTrigger,
        captured: ConfiguredButtonAction? = nil
    ) -> Bool {
        guard runtimePermissionsAreValid() else {
            releaseForRevokedPermissions()
            return false
        }
        if overrideActionPerformer(profileID, button, trigger) {
            AppLogger.shared.write(
                "HID BUTTON button=\(button.rawValue) trigger=\(trigger.rawValue) action=private_feature"
            )
            return true
        }
        let configured = captured ?? settings.configuredAction(
            for: button,
            trigger: trigger,
            profileID: profileID
        )
        if configured.action == .appSwitcher {
            return performAppSwitcherAction(for: button, trigger: trigger)
        }
        if appSwitcherSession.isActive {
            // 会话期间到达的迟到动作同样只结束会话，不再执行该键的旧动作。
            finishAppSwitcherLifecycle(
                reason: "unrelated_action_\(configured.action.rawValue)",
                confirmed: false
            )
            return true
        }
        if configured.action.isAppInternal {
            onInternalAction?(profileID, configured.action)
            AppLogger.shared.write(
                "HID BUTTON button=\(button.rawValue) trigger=\(trigger.rawValue) action=\(configured.action.rawValue)"
            )
            return true
        }
        guard actionPerformer(button, trigger, configured) else {
            // A library rejection is not evidence of revoked Accessibility permission.
            // Preserve the held edge so duplicate reports cannot restart the action.
            // The monitor remains alive; only this button's interaction is cancelled.
            logActionFailure(
                button: button,
                trigger: trigger,
                action: configured.action,
                path: "button"
            )
            return false
        }
        AppLogger.shared.write(
            "HID BUTTON button=\(button.rawValue) trigger=\(trigger.rawValue) action=\(configured.action.rawValue)"
        )
        return true
    }

    private func performAppSwitcherAction(
        for button: RemoteButton,
        trigger: ButtonTrigger
    ) -> Bool {
        let wasActive = appSwitcherSession.isActive
        if !wasActive {
            onMouseMotionStop?("app_switcher")
            appSwitcherOriginBundleIdentifier = frontmostBundleIdentifier()
            // 记录打开切换器之前 Dock 的窗口数：切换器开着时 Dock 会多一个窗口。
            appSwitcherDockWindowBaseline = appSwitcherDockWindowCount()
        }
        let phase = appSwitcherSession.isActive ? "tab" : "start"
        let submitted = appSwitcherSession.trigger()
        diagnosticLogger(
            "HID APP SWITCHER button=\(button.rawValue) trigger=\(trigger.rawValue) " +
                "phase=\(phase) success=\(submitted)"
        )
        if submitted, !wasActive {
            startAppSwitcherLifecycle()
            scheduleAppSwitcherOpenVerification()
        } else if submitted {
            scheduleAppSwitcherTimeout()
        } else if wasActive {
            finishAppSwitcherLifecycle(reason: "tab_failed", confirmed: false)
        } else {
            appSwitcherTargetApplication = nil
            appSwitcherPendingLayerClose = nil
            appSwitcherOriginBundleIdentifier = nil
        }
        return submitted
    }

    private func handleAppSwitcherControlPress(
        _ button: RemoteButton,
        usage: UInt16,
        isSwitcherBinding: Bool
    ) -> Bool {
        switch button {
        case .ok:
            if appSwitcherSession.isWindowPickerActive {
                if let target = appSwitcherTargetApplication,
                   windowCounter(target.processIdentifier) == 1 {
                    // 单窗口时窗口层的高亮不可靠，Return 也可能不关窗口层；
                    // 直接 Escape 退出窗口层，再恢复唯一窗口。
                    // 窗口数按辅助功能的标准窗口统计（含最小化），避开隐藏面板。
                    _ = appSwitcherSession.cancel()
                    finishAppSwitcherLifecycle(
                        reason: "single_window_confirmed",
                        confirmed: true
                    )
                    scheduleSingleWindowRestore(selection: target)
                    markPendingLayerClose(target)
                    return true
                }
                // 原生语义：窗口层里没有高亮时，OK/Enter 不响应。
                guard appSwitcherSession.pickerHasHighlight else {
                    diagnosticLogger("HID APP SWITCHER ok_ignored reason=no_highlight")
                    scheduleAppSwitcherTimeout()
                    return true
                }
            }
            // finishAppSwitcherLifecycle 会清空目标，必须先取出来再收尾。
            let confirmedTarget = appSwitcherTargetApplication
            let confirmed = appSwitcherSession.confirm()
            finishAppSwitcherLifecycle(
                reason: confirmed ? "confirmed" : "confirm_failed",
                confirmed: confirmed
            )
            if confirmed {
                markPendingLayerClose(confirmedTarget)
                scheduleForegroundEnsure(selection: confirmedTarget)
            }
            return true
        case .back:
            finishAppSwitcherLifecycle(reason: "back", confirmed: false)
            return true
        case .left, .right:
            let left = button == .left
            let highlightBefore = appSwitcherHighlightedTitle()
            let moved = appSwitcherSession.moveSelection(left: left)
            diagnosticLogger(
                "HID APP SWITCHER button=\(button.rawValue) phase=navigate success=\(moved)"
            )
            if !moved {
                finishAppSwitcherLifecycle(reason: "navigate_failed", confirmed: false)
            } else {
                scheduleAppSwitcherTimeout()
                startAppSwitcherRepeat(usage: usage, button: button)
                appSwitcherHasNavigated = true
                if !appSwitcherSession.isWindowPickerActive {
                    scheduleArrowNavigationCheck(
                        highlightBefore: highlightBefore,
                        left: left
                    )
                }
            }
            return true
        case .up, .down:
            if !appSwitcherSession.isWindowPickerActive {
                appSwitcherTargetApplication = appSwitcherSelectedApplication()
                diagnosticLogger(
                    "HID APP SWITCHER target bundle_id=" +
                        (appSwitcherTargetApplication?.bundleIdentifier ?? "unknown") +
                        " pid=\(appSwitcherTargetApplication?.processIdentifier ?? -1)"
                )
                // 单窗口 App 不进窗口层：直接松开 ⌘ 让切换器原生激活目标，
                // 150ms 后再做一次恢复兜底。省掉窗口层的开合动画和 Esc。
                if let target = appSwitcherTargetApplication,
                   windowCounter(target.processIdentifier) == 1 {
                    _ = appSwitcherSession.cancel()
                    finishAppSwitcherLifecycle(
                        reason: "single_window_direct",
                        confirmed: true
                    )
                    scheduleSingleWindowRestore(
                        selection: target,
                        afterMilliseconds: HIDRemoteTiming
                            .appSwitcherSingleWindowDirectRestoreMilliseconds
                    )
                    markPendingLayerClose(target)
                    return true
                }
            }
            let moved = appSwitcherSession.moveWindowSelection(up: button == .up)
            diagnosticLogger(
                "HID APP SWITCHER button=\(button.rawValue) phase=window_selection " +
                    "success=\(moved)"
            )
            if !moved {
                finishAppSwitcherLifecycle(reason: "window_selection_failed", confirmed: false)
            } else {
                scheduleAppSwitcherTimeout()
                startAppSwitcherRepeat(usage: usage, button: button)
            }
            return true
        default:
            // 会话期间未绑定「切换 App」的按键结束会话：先 Escape 再释放 Command，
            // 同时吞掉该键自身动作，保证任何按键都有可预期的反应，而不是没有响应。
            if isSwitcherBinding { return false }
            diagnosticLogger(
                "HID APP SWITCHER ended_by button=\(button.rawValue) phase=session"
            )
            finishAppSwitcherLifecycle(
                reason: "unrelated_button_\(button.rawValue)",
                confirmed: false
            )
            return true
        }
    }

    /// 多窗口确认后 Return 不总是把 App 带到前台：300ms 时前台还不是目标 App
    /// 就只做 App 激活，不动窗口层级。
    private func scheduleForegroundEnsure(selection: KeyboardInjector.AppSwitcherSelection?) {
        guard let selection else { return }
        appSwitcherForegroundTask?.cancel()
        appSwitcherForegroundTask = scheduler.schedule(
            afterMilliseconds: HIDRemoteTiming.appSwitcherForegroundEnsureMilliseconds,
            repeatingEveryMilliseconds: nil
        ) { [weak self] in
            guard let self else { return }
            self.appSwitcherForegroundTask = nil
            guard !self.appSwitcherSession.isActive else { return }
            // 按 bundle 判断“切换是否落地”：同名双实例时，Return 打开哪个实例
            // 的窗口就尊重哪个，不能按 pid 强行纠正（那会盖掉正确的结果）。
            guard self.frontmostBundleIdentifier() != selection.bundleIdentifier else {
                self.appSwitcherPendingLayerClose = nil
                return
            }
            let activated = self.applicationActivator(selection.processIdentifier)
            self.diagnosticLogger(
                "HID APP SWITCHER foreground_ensure bundle_id=\(selection.bundleIdentifier ?? "-") " +
                    "pid=\(selection.processIdentifier) activated=\(activated)"
            )
        }
    }

    /// 确认后按方向键：如果切换没成功（前台不是目标进程），就重新起切换器
    /// 并直接进入它的窗口层——这种状态下原来的方向键是“死键”。
    /// 切换成功时（前台已是目标进程）方向键保持原映射。
    private func handlePendingLayerCloseArrow(button: RemoteButton) -> Bool {
        guard !appSwitcherSession.isActive else { return false }
        guard let target = appSwitcherPendingLayerClose else { return false }
        guard frontmostProcessIdentifier() != target.processIdentifier else {
            appSwitcherPendingLayerClose = nil
            return false
        }
        appSwitcherPendingLayerClose = nil
        guard appSwitcherSession.trigger() else { return false }
        startAppSwitcherLifecycle()
        scheduleAppSwitcherTimeout()
        appSwitcherPendingPickerEntry?.cancel()
        appSwitcherPendingPickerEntry = scheduler.schedule(
            afterMilliseconds: HIDRemoteTiming.appSwitcherWindowPickerEntryMilliseconds,
            repeatingEveryMilliseconds: nil
        ) { [weak self] in
            guard let self else { return }
            self.appSwitcherPendingPickerEntry = nil
            guard self.appSwitcherSession.isActive,
                  !self.appSwitcherSession.isWindowPickerActive else { return }
            self.appSwitcherTargetApplication = self.appSwitcherSelectedApplication()
            self.diagnosticLogger(
                "HID APP SWITCHER picker_reentered bundle_id=" +
                    (self.appSwitcherTargetApplication?.bundleIdentifier ?? "unknown") +
                    " pid=\(self.appSwitcherTargetApplication?.processIdentifier ?? -1)"
            )
            _ = self.appSwitcherSession.moveWindowSelection(up: button == .up)
            self.scheduleAppSwitcherTimeout()
        }
        diagnosticLogger("HID APP SWITCHER picker_reenter_started")
        return true
    }

    /// 确认后窗口层可能还开着（目标 App 没有窗口时 Return 不会关闭它）。
    /// 记一小段时间，期间返回键可以直接把它关掉。
    private func markPendingLayerClose(_ target: KeyboardInjector.AppSwitcherSelection?) {
        guard let target else { return }
        appSwitcherPendingLayerClose = target
    }

    /// 返回键兜底：确认没过、窗口层还开着时，返回键改发 Escape 而不是原映射。
    private func handlePendingLayerCloseBack() -> Bool {
        guard !appSwitcherSession.isActive else { return false }
        guard let target = appSwitcherPendingLayerClose else { return false }
        // 已经切到目标 App，说明这次确认生效了，之后返回键保持原映射。
        // 判断用 bundle：同名双实例时进程号是猜的，而 macOS 13 上前台还会
        // 短暂报告成我们自己的菜单栏 App，两者都会误判成“还没切过去”。
        var landed = frontmostProcessIdentifier() == target.processIdentifier
        if !landed, let bundleIdentifier = target.bundleIdentifier {
            landed = frontmostBundleIdentifier() == bundleIdentifier
        }
        guard !landed else {
            appSwitcherPendingLayerClose = nil
            return false
        }
        appSwitcherPendingLayerClose = nil
        _ = appSwitcherSession.dismissWindowPicker()
        diagnosticLogger(
            "HID APP SWITCHER back_escape bundle_id=\(target.bundleIdentifier ?? "-") " +
                "pid=\(target.processIdentifier)"
        )
        return true
    }

    /// 只有单个窗口时，窗口选择层的高亮可能落到别的窗口条上，Return 会激活错的 App。
    /// 这里退出窗口层后直接把唯一的窗口拉起来。
    /// 退出窗口层后直接把唯一窗口恢复并置前；600ms 再重申一次，
    /// 防止 Dock 关闭动画收尾或异步激活把前台压回原 App。
    private func scheduleSingleWindowRestore(
        selection: KeyboardInjector.AppSwitcherSelection,
        afterMilliseconds: UInt64 = HIDRemoteTiming.appSwitcherExposeCloseMilliseconds
    ) {
        appSwitcherSingleWindowTask?.cancel()
        appSwitcherSingleWindowTask = scheduler.schedule(
            afterMilliseconds: afterMilliseconds,
            repeatingEveryMilliseconds: nil
        ) { [weak self] in
            guard let self else { return }
            self.appSwitcherSingleWindowTask = nil
            let restored = self.windowActivator(selection.processIdentifier)
            self.diagnosticLogger(
                "HID APP SWITCHER single_window bundle_id=\(selection.bundleIdentifier ?? "-") " +
                    "pid=\(selection.processIdentifier) restored=\(restored)"
            )
            self.scheduleSingleWindowReassert(selection: selection)
        }
    }

    /// 第一次恢复后如果前台仍不是目标进程（被瞬时压回），再补一次激活。
    private func scheduleSingleWindowReassert(selection: KeyboardInjector.AppSwitcherSelection) {
        appSwitcherSingleWindowTask = scheduler.schedule(
            afterMilliseconds: HIDRemoteTiming.appSwitcherSingleWindowReassertMilliseconds,
            repeatingEveryMilliseconds: nil
        ) { [weak self] in
            guard let self else { return }
            self.appSwitcherSingleWindowTask = nil
            guard !self.appSwitcherSession.isActive else { return }
            guard self.frontmostProcessIdentifier() != selection.processIdentifier else { return }
            let reasserted = self.windowActivator(selection.processIdentifier)
            self.diagnosticLogger(
                "HID APP SWITCHER single_window_reassert bundle_id=\(selection.bundleIdentifier ?? "-") " +
                    "pid=\(selection.processIdentifier) reasserted=\(reasserted)"
            )
        }
    }

    /// 切换器会话期间方向键由会话提前接管，普通“按住连发”不会启动；
    /// 这里补一条独立连发，按住左右键可以连续移动选项。
    private func startAppSwitcherRepeat(usage: UInt16, button: RemoteButton) {
        guard button == .left || button == .right || button == .up || button == .down,
              let interval = HIDRemoteTiming.repeatIntervalMilliseconds(for: button)
        else { return }
        repeatTimers.removeValue(forKey: usage)?.cancel()
        let timer = scheduler.schedule(
            afterMilliseconds: HIDRemoteTiming.repeatStartMilliseconds,
            repeatingEveryMilliseconds: interval
        ) { [weak self] in
            guard let self else { return }
            guard self.activeUsages.contains(usage), self.appSwitcherSession.isActive else {
                self.repeatTimers.removeValue(forKey: usage)?.cancel()
                return
            }
            guard self.runtimePermissionsAreValid() else {
                self.releaseForRevokedPermissions()
                return
            }
            let moved: Bool
            switch button {
            case .left, .right:
                let left = button == .left
                let highlightBefore = appSwitcherHighlightedTitle()
                moved = self.appSwitcherSession.moveSelection(left: left)
                if moved { self.appSwitcherHasNavigated = true }
                if moved, !self.appSwitcherSession.isWindowPickerActive {
                    self.scheduleArrowNavigationCheck(
                        highlightBefore: highlightBefore,
                        left: left
                    )
                }
            case .up, .down:
                moved = self.appSwitcherSession.moveWindowSelection(up: button == .up)
            default:
                moved = false
            }
            guard moved else {
                self.repeatTimers.removeValue(forKey: usage)?.cancel()
                self.finishAppSwitcherLifecycle(reason: "navigate_failed", confirmed: false)
                return
            }
            self.appSwitcherDiagnostics.recordRepeat(button: button.rawValue)
            self.scheduleAppSwitcherTimeout()
        }
        repeatTimers[usage] = timer
    }

    private func startAppSwitcherLifecycle() {
        scheduleAppSwitcherTimeout()
        appSwitcherConfirmationProbe?.cancel()
        appSwitcherConfirmationProbe = nil
        appSwitcherMinimizedRestoreProbe?.cancel()
        appSwitcherMinimizedRestoreProbe = nil
        appSwitcherModifierWatchdog?.cancel()
        appSwitcherModifierWatchdog = nil
        appSwitcherSingleWindowTask?.cancel()
        appSwitcherSingleWindowTask = nil
        appSwitcherForegroundTask?.cancel()
        appSwitcherForegroundTask = nil
        appSwitcherPendingPickerEntry?.cancel()
        appSwitcherPendingPickerEntry = nil
        appSwitcherFrontmostMonitor?.cancel()
        appSwitcherObservedOpen = false
        appSwitcherReopenCount = 0
        appSwitcherHasNavigated = false
        appSwitcherDiagnostics = AppSwitcherDiagnosticPolicy()
        installAppSwitcherDismissObserver()
        appSwitcherFrontmostMonitor = scheduler.schedule(
            afterMilliseconds: HIDRemoteTiming.appSwitcherFrontmostPollMilliseconds,
            repeatingEveryMilliseconds: HIDRemoteTiming.appSwitcherFrontmostPollMilliseconds
        ) { [weak self] in
            guard let self, self.appSwitcherSession.isActive else { return }
            // 窗口层（Exposé）里系统会把各种 App 报告为前台，前台没有参考价值。
            guard !self.appSwitcherSession.isWindowPickerActive else { return }
            // 这里只记录状态，不再据此结束会话。
            //
            // macOS 13 的真机日志证明：辅助功能里的切换器列表会在切换器明明开着时
            // 随机消失（19/22 次会话在 1 秒内被判成“已关闭”），前台也会在
            // “高亮 App”和“我们自己的菜单栏 App”之间来回跳。两种信号都不可靠，
            // 据此收尾会让切换器一闪而过，并直接切到附近的 App。
            //
            // 现在的收尾条件只有三种：用户自己的操作（OK / 返回 / 再按一次绑定键）、
            // 用户在切换器外点了鼠标（外部关闭），以及会话超时。
            let state = self.appSwitcherHudState()
            let dockWindows = self.appSwitcherDockWindowCount()
            let baseline = self.appSwitcherDockWindowBaseline ?? -1
            // 只在稳定信号真的变化时写一行。前台 App 不参与判定：它在“高亮 App”
            // 和“我们自己的菜单栏 App”之间来回跳，拼进签名等于每 tick 一行。
            let relation = dockWindows > baseline
                ? "above"
                : (dockWindows == baseline ? "at" : "below")
            if self.appSwitcherDiagnostics.recordStatePoll(
                signature: "\(state.logLabel)|\(relation)"
            ) {
                self.diagnosticLogger(
                    "HID APP SWITCHER switcher_state ax=\(state.logLabel) " +
                        "dock_windows=\(dockWindows) " +
                        "baseline=\(baseline) " +
                        "front=\(self.frontmostBundleIdentifier() ?? "-")"
                )
            }
            // 见过切换器打开、之后又不见了：说明它被系统自己关掉了
            // （部分系统上原生键码或切换器自身行为会关掉它）。
            // 补发一次 Tab 把它拉回来，让“切换器定住”这件事成立。
            if baseline >= 0 {
                if dockWindows > baseline {
                    self.appSwitcherObservedOpen = true
                } else if self.appSwitcherObservedOpen {
                    self.appSwitcherObservedOpen = false
                    // 用户已经选过东西时不再拉回：补发的 Tab 会移动高亮，
                    // 把用户选好的目标冲掉。这种情况下让会话结束更安全，
                    // 用户再按一次方向键就能重新进入窗口层。
                    guard !self.appSwitcherHasNavigated else { return }
                    guard self.appSwitcherReopenCount < 3 else { return }
                    self.appSwitcherReopenCount += 1
                    let reopened = self.appSwitcherSession.trigger()
                    self.diagnosticLogger(
                        "HID APP SWITCHER switcher_reopen attempt=\(self.appSwitcherReopenCount) " +
                            "success=\(reopened)"
                    )
                }
            }
        }
    }

    /// 方向键之后核对切换器高亮是否真的移动了。
    ///
    /// macOS 14/15 的切换器不响应方向键（真机验证：⌘←/⌘→ 不移动高亮），
    /// 而 ⌘Tab 循环有效。核对失败就把方向键标记为不可用，并用 Tab 循环补一次
    /// 移动；核对成功则记住方向键可用，之后保持原行为。
    private func scheduleArrowNavigationCheck(highlightBefore: String?, left: Bool) {
        appSwitcherArrowCheck?.cancel()
        appSwitcherArrowCheck = scheduler.schedule(
            afterMilliseconds: HIDRemoteTiming.appSwitcherArrowNavigationCheckMilliseconds,
            repeatingEveryMilliseconds: nil
        ) { [weak self] in
            guard let self else { return }
            self.appSwitcherArrowCheck = nil
            guard self.appSwitcherSession.isActive else { return }
            let highlightAfter = self.appSwitcherHighlightedTitle()
            // 读不到高亮就说明不了问题：不改判定，也不重复移动。
            guard let highlightBefore, let highlightAfter else { return }
            if highlightBefore == highlightAfter {
                self.appSwitcherSession.markArrowNavigation(supported: false)
                let cycled = self.appSwitcherSession.cycleSelection(backwards: left)
                self.diagnosticLogger(
                    "HID APP SWITCHER arrow_nav supported=false fallback_cycle=\(cycled)"
                )
            } else {
                self.appSwitcherSession.markArrowNavigation(supported: true)
                self.diagnosticLogger("HID APP SWITCHER arrow_nav supported=true")
            }
        }
    }

    /// 打开切换器之后核对它是否真的出现了。
    ///
    /// 真机日志（macOS 14/15）里第一次按“⌘ 刚按下 + Tab”经常打不开切换器，
    /// 而稍后再按一次（⌘ 已经按住）就能打开。这里核对一次，没打开就补发一次
    /// Tab——这条路径在出问题的系统上是有效的。
    private func scheduleAppSwitcherOpenVerification() {
        appSwitcherOpenProbe?.cancel()
        appSwitcherOpenProbe = scheduler.schedule(
            afterMilliseconds: HIDRemoteTiming.appSwitcherOpenVerificationMilliseconds,
            repeatingEveryMilliseconds: nil
        ) { [weak self] in
            guard let self else { return }
            self.appSwitcherOpenProbe = nil
            guard self.appSwitcherSession.isActive else { return }
            let baseline = self.appSwitcherDockWindowBaseline ?? 0
            let dockWindows = self.appSwitcherDockWindowCount()
            var axVisible = false
            if case .visible = self.appSwitcherHudState() { axVisible = true }
            guard dockWindows <= baseline, !axVisible else { return }
            let retried = self.appSwitcherSession.trigger()
            self.diagnosticLogger(
                "HID APP SWITCHER switcher_open retried=\(retried) " +
                    "dock_windows=\(dockWindows) baseline=\(baseline)"
            )
        }
    }

    /// 注册“切换器被外部关闭”的观察者。
    ///
    /// 切换器开着时用户点击别处会把它关掉，系统不会再给我们任何按键，
    /// 必须由这个观察者松开 ⌘，否则修饰键会一直卡在按下状态。
    private func installAppSwitcherDismissObserver() {
        removeAppSwitcherDismissObserver()
        appSwitcherDismissRemover = appSwitcherDismissObserverInstaller { [weak self] in
            guard let self, self.appSwitcherSession.isActive else { return }
            self.finishAppSwitcherLifecycle(
                reason: "mouse_click",
                confirmed: false,
                switcherAlreadyDismissed: true
            )
        }
    }

    private func removeAppSwitcherDismissObserver() {
        appSwitcherDismissRemover?()
        appSwitcherDismissRemover = nil
    }

    /// 默认的外部关闭观察者：监听鼠标点击。
    static func installMouseClickDismissObserver(_ handler: @escaping () -> Void) -> (() -> Void)? {
        let monitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { _ in
            handler()
        }
        guard let monitor else { return nil }
        return { NSEvent.removeMonitor(monitor) }
    }

    private func scheduleAppSwitcherTimeout() {
        appSwitcherTimeout?.cancel()
        appSwitcherTimeout = scheduler.schedule(
            afterMilliseconds: HIDRemoteTiming.appSwitcherTimeoutMilliseconds,
            repeatingEveryMilliseconds: nil
        ) { [weak self] in
            guard let self, self.appSwitcherSession.isActive else { return }
            self.finishAppSwitcherLifecycle(reason: "timeout", confirmed: false)
        }
    }

    /// `switcherAlreadyDismissed` 表示系统已经自己关掉切换器（目前只有鼠标点击外部），
    /// 收尾时只能松开 ⌘，不能再往被点击的 App 补 Escape。
    private func finishAppSwitcherLifecycle(
        reason: String,
        confirmed: Bool,
        switcherAlreadyDismissed: Bool = false
    ) {
        appSwitcherTimeout?.cancel()
        appSwitcherTimeout = nil
        appSwitcherFrontmostMonitor?.cancel()
        appSwitcherFrontmostMonitor = nil
        removeAppSwitcherDismissObserver()
        appSwitcherDockWindowBaseline = nil
        if appSwitcherSession.isActive {
            _ = appSwitcherSession.cancel(dismissSwitcher: !switcherAlreadyDismissed)
        }
        diagnosticLogger(
            "HID APP SWITCHER ended reason=\(reason) confirmed=\(confirmed) " +
                "repeat_count=\(appSwitcherDiagnostics.repeatCount) " +
                "repeat_buttons=\(appSwitcherDiagnostics.repeatBreakdown) " +
                "state_polls=\(appSwitcherDiagnostics.statePollCount) " +
                "state_lines=\(appSwitcherDiagnostics.stateLineCount)"
        )
        if confirmed {
            let origin = appSwitcherOriginBundleIdentifier
            appSwitcherConfirmationProbe?.cancel()
            appSwitcherConfirmationProbe = scheduler.schedule(
                afterMilliseconds: HIDRemoteTiming.appSwitcherConfirmationProbeMilliseconds,
                repeatingEveryMilliseconds: nil
            ) { [weak self] in
                guard let self else { return }
                self.appSwitcherConfirmationProbe = nil
                self.diagnosticLogger(
                    "HID APP SWITCHER selection bundle_id=" +
                        (self.frontmostBundleIdentifier() ?? "unknown") +
                        " pid=\(self.frontmostProcessIdentifier() ?? -1)"
                )
                // 目标 App 没有可用窗口时，Return 不会关掉窗口层；
                // 此时会话已结束，返回键不再被拦截，只能补一个 Escape。
                if KeyboardInjector.appSwitcherSelectedApplication() != nil {
                    _ = self.appSwitcherSession.dismissWindowPicker()
                    self.diagnosticLogger("HID APP SWITCHER stuck_switcher escaped=true")
                }
            }
            // 系统的 Option 恢复依赖 Dock 内部时序，真机并不总是生效；
            // 到这里再按可见窗口状态兜底一次，保证窗口真的回到前台。
            scheduleMinimizedWindowRestore(
                afterMilliseconds: HIDRemoteTiming.appSwitcherMinimizedRestoreProbeMilliseconds,
                attempt: 0,
                origin: origin
            )
            // 释放 ⌥/⌘ 的任务挂在可注入调度器上，调度器不执行时必须强制放开，
            // 否则 Command 会一直按下，之后所有按键都会变成快捷键。
            appSwitcherModifierWatchdog?.cancel()
            appSwitcherModifierWatchdog = scheduler.schedule(
                afterMilliseconds: HIDRemoteTiming.appSwitcherModifierWatchdogMilliseconds,
                repeatingEveryMilliseconds: nil
            ) { [weak self] in
                guard let self else { return }
                self.appSwitcherModifierWatchdog = nil
                guard self.appSwitcherSession.hasPendingRelease else { return }
                let released = self.appSwitcherSession.forceReleaseModifiersIfNeeded()
                self.diagnosticLogger(
                    "HID APP SWITCHER watchdog released_modifiers=\(released)"
                )
            }
        }
        appSwitcherTargetApplication = nil
        appSwitcherPendingLayerClose = nil
        appSwitcherOriginBundleIdentifier = nil
    }

    private func scheduleMinimizedWindowRestore(
        afterMilliseconds milliseconds: UInt64,
        attempt: Int,
        origin: String?
    ) {
        appSwitcherMinimizedRestoreProbe?.cancel()
        appSwitcherMinimizedRestoreProbe = scheduler.schedule(
            afterMilliseconds: milliseconds,
            repeatingEveryMilliseconds: nil
        ) { [weak self] in
            guard let self else { return }
            self.appSwitcherMinimizedRestoreProbe = nil
            let frontmost = self.frontmostBundleIdentifier()
            let result = self.minimizedWindowRestorer(frontmost, origin)
            self.diagnosticLogger(
                "HID APP SWITCHER restore attempt=\(attempt) " +
                    "bundle_id=\(frontmost ?? "unknown") result=\(result.rawValue)"
            )
            if result == .skippedNotFrontmost, attempt == 0 {
                self.scheduleMinimizedWindowRestore(
                    afterMilliseconds: HIDRemoteTiming.appSwitcherMinimizedRestoreRetryMilliseconds,
                    attempt: 1,
                    origin: origin
                )
            }
        }
    }

    private func resetGestureRecognition() {
        buttonInteractions.cancelAll(reason: "input_reset")
        doubleClickTimers.values.forEach { $0.cancel() }
        doubleClickTimers.removeAll()
        longPressTimers.values.forEach { $0.cancel() }
        longPressTimers.removeAll()
        gestureRecognizer.reset()
    }

    func cancelMappingInteractions() {
        // 按住执行把键真正按下去了，取消映射时必须先走一遍交互取消把键抬起来。
        // 但物理按键仍在用户手里：保留按下/释放边沿，否则松键会被丢掉，
        // “按住重复单击”的计时器会一直运行。
        buttonInteractions.cancelAll(reason: "mapping_cancelled")
        diagnosticLogger(
            "HID INPUT_RESET reason=mapping_changed " +
                "active_usages=\(activeUsages.count) physical_edges_preserved=true"
        )
        resetInputState(preservingPhysicalEdges: true)
    }

    func cancelConfiguredInteractions(reason: String) { buttonInteractions.cancelAll(reason: reason) }

    func cancelPendingButtonActions() {
        repeatTimers.values.forEach { $0.cancel() }
        repeatTimers.removeAll()
        lastPageRepeatAt.removeAll()
        nonRepeatableReleaseTimers.values.forEach { $0.cancel() }
        nonRepeatableReleaseTimers.removeAll()
        nonRepeatablePressedButtons.removeAll()
        resetGestureRecognition()
        if appSwitcherSession.isActive { finishAppSwitcherLifecycle(reason: "common_phrases_opened", confirmed: false) }
    }

    private func resetInputState(preservingPhysicalEdges: Bool = false) {
        voicePressActive = false
        voicePressProfileID = nil
        onMouseMotionStop?("input_reset")
        onInputReset?(profileID)
        if appSwitcherSession.isActive {
            _ = appSwitcherSession.cancel()
            diagnosticLogger("HID APP SWITCHER cancelled reason=input_reset")
        }
        appSwitcherTimeout?.cancel()
        appSwitcherTimeout = nil
        appSwitcherFrontmostMonitor?.cancel()
        appSwitcherFrontmostMonitor = nil
        appSwitcherConfirmationProbe?.cancel()
        appSwitcherConfirmationProbe = nil
        appSwitcherMinimizedRestoreProbe?.cancel()
        appSwitcherMinimizedRestoreProbe = nil
        appSwitcherModifierWatchdog?.cancel()
        appSwitcherModifierWatchdog = nil
        appSwitcherSingleWindowTask?.cancel()
        appSwitcherSingleWindowTask = nil
        appSwitcherForegroundTask?.cancel()
        appSwitcherForegroundTask = nil
        appSwitcherPendingPickerEntry?.cancel()
        appSwitcherPendingPickerEntry = nil
        appSwitcherArrowCheck?.cancel()
        appSwitcherArrowCheck = nil
        appSwitcherOpenProbe?.cancel()
        appSwitcherOpenProbe = nil
        removeAppSwitcherDismissObserver()
        appSwitcherDockWindowBaseline = nil
        appSwitcherTargetApplication = nil
        appSwitcherPendingLayerClose = nil
        appSwitcherOriginBundleIdentifier = nil
        if !preservingPhysicalEdges {
            for usage in activeUsages.subtracting(nativePassthroughUsages) {
                if let button = RemoteButton.usageMap[usage], shouldArmNativeEvent(for: button) {
                    eventSuppressor.arm(button: button, edge: .up)
                }
            }
        }
        repeatTimers.values.forEach { $0.cancel() }
        repeatTimers.removeAll()
        if !preservingPhysicalEdges {
            nativePassthroughUsages.removeAll()
        }
        nonRepeatableReleaseTimers.values.forEach { $0.cancel() }
        nonRepeatableReleaseTimers.removeAll()
        nonRepeatablePressedButtons.removeAll()
        if !preservingPhysicalEdges {
            physicalPressStartedAt.removeAll()
            lastPhysicalReleaseAt.removeAll()
        }
        resetGestureRecognition()
        if !preservingPhysicalEdges {
            activeUsages.removeAll()
            onActiveButtons?(profileID, [])
        }
    }

    private func runtimePermissionsAreValid() -> Bool {
        runtimePermissions()
    }

    private func shouldArmNativeEvent(for button: RemoteButton) -> Bool {
        // UserKeyMapping readback only proves that the mapping was written. It
        // does not prove that macOS stopped delivering the native event: Intel
        // monitored mode still delivers TV/volume events after a successful
        // readback, so those three controls always keep the event-tap fallback.
        // Callers already skip this for intentional native passthrough.
        if button == .tv || button == .volumeUp || button == .volumeDown {
            return Self.needsEventLevelArm(
                seized: activeDeviceIsSeized,
                neutralized: nativeKeysNeutralized
            )
        }
        // 方向键同样会被泄漏（2026-11-07 现场：一次按下把光标推了两格），但它与实体
        // 键盘完全同码，登记等于凭空开出会吞掉键盘方向键的窗口，因此按
        // `directionalNativeFallback` 收窄到有现场证据的构建（默认 Intel）。
        // 映射未生效时方向键本来就没有源头隔离，登记是修复前就有的行为，必须保留：
        // 默认左右动作走原生透传由调用点排除，其余动作（自定义快捷键等）仍要靠它。
        if button.isDirectional {
            guard Self.needsEventLevelArm(
                seized: activeDeviceIsSeized,
                neutralized: nativeKeysNeutralized
            ) else { return false }
            return !nativeKeysNeutralized || directionalNativeFallback
        }
        return !nativeKeysNeutralized
    }

    private func prepareNativeKeyMapping() -> Bool {
        nativeKeysNeutralized = false
        guard !backOnlyMode, let prepareNativeKeys else { return true }
        guard prepareNativeKeys() else {
            updateStatus(LocalizedMessage("button_mapping.error.native_mapping_failed"))
            diagnosticLogger("HID DEVICE rejected reason=native_mapping_not_verified")
            // 设备匹配先于 HID 服务可枚举是重连时的常态：`RemoteNativeKeyMapper` 的
            // `prepare()` 因此写成「每次设备激活重新枚举」，但校验失败后没有任何重试，
            // 于是一次 `reason=no_service` 就让设备永久不被接管。
            onNativeMappingVerificationFailed?()
            return false
        }
        nativeKeysNeutralized = true
        return true
    }

    private func startPermissionMonitor() {
        permissionPollSubscription?.cancel()
        // 轮询结果同时充当报告线程的权限快照：报告线程不能再自行查 TCC。
        permissionPollSubscription = permissionPoll.subscribe { [weak self] granted in
            guard let self, self.manager != nil else { return }
            self.permissionsGranted = granted
            if !granted {
                self.releaseForRevokedPermissions()
            }
        }
    }

    /// 权限被撤销后的释放路径。
    ///
    /// 这里**不受 `ownsEventSuppressor` 约束**：那个标记只针对「本监视器因设备移除等局部
    /// 原因停止」——共享的 tap 还要服务其它监视器。但权限撤销是全局的，用户已经收回了
    /// 授权，tap 就不该继续挂在系统输入路径上。留着它有两条代价：
    ///
    /// 1. 授权已收回却仍在拦截系统按键；
    /// 2. 2026-10-24 那次整机卡死的前提条件（一条活着的 active event tap + 主线程
    ///    被同步 TCC 查询钉住）依然成立。实测日志里权限撤销后 49 秒 tap 回调仍在执行。
    ///
    /// 释放后由既有的 `applyHIDSettings()` → `startHIDMonitors()` 路径重建，与 HID 设备
    /// 监听的恢复时机完全一致，不会多出新的恢复要求。
    func releaseForRevokedPermissions() {
        stop()
        eventSuppressor.stop()
        restoreNativeKeys()
        updateStatus(LocalizedMessage("button_mapping.permission.system_expired"))
        AppLogger.shared.write("HID RELEASED permission_revoked")
    }

    static func fingerprint(for device: IOHIDDevice) -> String? {
        let keys = ["PhysicalDeviceUniqueID", kIOHIDSerialNumberKey, "DeviceAddress"]
        for key in keys {
            guard let value = IOHIDDeviceGetProperty(device, key as CFString) as? String,
                  !value.isEmpty
            else { continue }
            return SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        guard let location = IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? NSNumber else {
            return nil
        }
        return SHA256.hash(data: Data("location:\(location.uint64Value)".utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    static func locationID(for device: IOHIDDevice) -> UInt32? {
        (IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? NSNumber)?.uint32Value
    }

    static func isLocationAllowed(
        locationID: UInt32?,
        allowedLocationIDs: Set<UInt32>?
    ) -> Bool {
        guard let allowedLocationIDs else { return true }
        guard let locationID else { return false }
        return allowedLocationIDs.contains(locationID)
    }

    private func updateStatus(_ value: LocalizedMessage) {
        status = value
        onStatus?(value)
    }
}
