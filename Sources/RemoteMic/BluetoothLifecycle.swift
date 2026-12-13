import CryptoKit
import Foundation

/// HID `PhysicalDeviceUniqueID` 与 CoreBluetooth peripheral identifier 在小米遥控器上是
/// 同一个系统身份。两个值不能直接比较，必须使用与 `HIDRemoteMonitor.fingerprint` 相同的
/// SHA-256 规则，才能把当前 BLE 设备与已有档案的 HID 指纹对应起来。
///
/// 只覆盖 `PhysicalDeviceUniqueID` 分支；HID 指纹若来自序列号、设备地址或 LocationID，
/// 本函数不会误配，匹配会安全地失败。
enum RemoteIdentityFingerprint {
    static func fingerprint(for identifier: UUID) -> String {
        hash(identifier.uuidString)
    }

    /// 同一设备可能被哈希成哪些值。
    ///
    /// HID 侧哈希的是 `PhysicalDeviceUniqueID` 的**原始字面量**，而 CoreBluetooth 只给出
    /// `UUID`；Foundation 的 `uuidString` 固定大写，系统属性并没有这个保证。大小写不同
    /// 的同一个 UUID 哈希值不同但不可能与其他设备相撞，所以两个变体都接受，避免系统属性
    /// 换成小写时静默不修（现场表现仍是「重配后连不上」，日志里却什么都没有）。
    static func candidates(for identifier: UUID) -> Set<String> {
        let literal = identifier.uuidString
        return [hash(literal), hash(literal.lowercased())]
    }

    private static func hash(_ literal: String) -> String {
        SHA256.hash(data: Data(literal.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

/// 当系统重新生成 CoreBluetooth identifier 时，已有档案可能只更新了 HID 指纹，BLE 字段仍
/// 指向旧配对。只有 HID 指纹能证明是同一物理设备时才允许替换；新设备、重复指纹或 identifier
/// 已被其他档案占用时必须保持原状，避免串台。
enum RemoteIdentityReconciliationPolicy {
    struct Match: Equatable {
        let profileID: UUID
        let previousIdentifier: UUID
    }

    /// HID 协议不携带遥控器型号，HID-only 档案在 BLE 识别前只能保持 `.unknown`。
    /// 首次绑定只允许未知型号或已验证的小米型号；旧 identifier 替换仍只对已验证型号开放。
    private static func canLink(_ profile: RemoteDeviceProfile) -> Bool {
        profile.model == .unknown || profile.model == .rc001 || profile.model == .rc003
    }

    static func replacement(
        for currentIdentifier: UUID,
        hidFingerprints: Set<String>,
        profiles: [RemoteDeviceProfile]
    ) -> Match? {
        let matches = profiles.filter { profile in
            guard let fingerprint = profile.hidFingerprint else { return false }
            return hidFingerprints.contains(fingerprint) &&
                (profile.model == .rc001 || profile.model == .rc003)
        }
        guard matches.count == 1, let profile = matches.first else { return nil }
        guard let previousIdentifier = profile.bluetoothIdentifier,
              previousIdentifier != currentIdentifier
        else { return nil }
        guard !profiles.contains(where: {
            $0.id != profile.id && $0.bluetoothIdentifier == currentIdentifier
        }) else { return nil }
        return Match(profileID: profile.id, previousIdentifier: previousIdentifier)
    }

    /// 把还没有 BLE identifier 的 HID-only 档案绑定到当前发现的 BLE identifier。
    ///
    /// 返回档案 ID 表示可以安全写入；重复指纹、identifier 已归属其他档案、或档案已有
    /// BLE 字段时都返回 nil。Apple 和 Chromecast 使用私有适配器，不参与小米 BLE 绑定。
    static func linkCandidate(
        for currentIdentifier: UUID,
        hidFingerprints: Set<String>,
        profiles: [RemoteDeviceProfile]
    ) -> UUID? {
        guard !profiles.contains(where: { $0.bluetoothIdentifier == currentIdentifier }) else {
            return nil
        }
        let matches = profiles.filter { profile in
            guard let fingerprint = profile.hidFingerprint, canLink(profile) else { return false }
            return profile.bluetoothIdentifier == nil && hidFingerprints.contains(fingerprint)
        }
        guard matches.count == 1 else { return nil }
        return matches[0].id
    }
}

enum XiaomiVoiceRemoteNameMatcher {
    /// 白名单集中在 `VoiceRemoteCatalog.adoptedAdvertisedNames`，这里不再单独维护一份。
    private static let approvedNames: Set<String> = VoiceRemoteCatalog.adoptedAdvertisedNames

    static func matches(_ rawName: String?) -> Bool {
        recognizedName(rawName) != nil
    }

    /// 返回命中的规范名，便于日志说明「按哪个名字认出来的」。
    static func recognizedName(_ rawName: String?) -> String? {
        guard let rawName else { return nil }
        let normalized = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty, approvedNames.contains(normalized) else { return nil }
        return normalized
    }
}

/// 别的产品也会用同一个通用 ATVV 服务。它们是私有 Chromecast 适配包的目标，
/// **宿主的 Xiaomi 桥必须一律拒绝**——否则会出现「连上了 Chromecast Remote、界面显示
/// Xiaomi 遥控器已连接、按键与语音键全无反应」，而且两条链路会互相抢同一台设备。
///
/// 名单与私有包 `ChromecastRemoteModel.advertisedNameHints`（含 RemoteG10 样机）保持一致；
/// 归一化规则也与 `ChromecastRemoteModelMatcher` 一致（大小写、下划线、连字符、连续空格）。
enum ForeignVoiceRemoteProduct {
    /// 真机日志里出现过裸 `name=Chromecast`（Bluetooth 系统名不带 Remote），所以裸名也必须算；
    /// 只写 `chromecast remote` 会漏掉这类变体。
    private static let rejectedNames: Set<String> = [
        "chromecast",
        "chromecast remote",
        "chromecast 遥控器",
        "remote g10",
        "remoteg10",
        "g10",
    ]

    static func isRejected(name: String?) -> Bool {
        rejectedName(name) != nil
    }

    static func rejectedName(_ name: String?) -> String? {
        guard let normalized = normalized(name) else { return nil }
        return rejectedNames.contains(normalized) ? normalized : nil
    }

    private static func normalized(_ name: String?) -> String? {
        guard let name else { return nil }
        let trimmed = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
        let collapsed = trimmed.split(separator: " ").joined(separator: " ")
        return collapsed.isEmpty ? nil : collapsed
    }
}

/// 扫描回调的第一层廉价过滤。
///
/// CoreBluetooth 在扫描窗口中会把周围所有设备的广播都交回 delegate。2.0.8 曾对每个
/// 回调执行完整准入判定并写 `BLE ADOPT IGNORED`，在周边设备多的环境里形成主线程风暴。
/// 这里先按「是否可能与本桥有关」过滤，再进入 `adopt`：
/// - 有保存目标时只检查目标本身；
/// - 已知身份、ATVV 服务、已知遥控器名称和明确的外来产品名称才继续判定；
/// - 其余普通蓝牙设备直接返回，不构造日志。
enum BluetoothDiscoveryScanPolicy {
    static func shouldInspect(
        identifier: UUID,
        targetIdentifier: UUID?,
        knownIdentifiers: Set<UUID>,
        advertisesVoiceService: Bool,
        advertisedName: String?,
        peripheralName: String?
    ) -> Bool {
        if let targetIdentifier {
            return identifier == targetIdentifier
        }
        if knownIdentifiers.contains(identifier) {
            return true
        }
        if advertisesVoiceService {
            return true
        }
        if XiaomiVoiceRemoteNameMatcher.matches(advertisedName) ||
            XiaomiVoiceRemoteNameMatcher.matches(peripheralName) {
            return true
        }
        // 外来产品也要进入 `adopt`，由统一准入层记录拒绝原因，避免静默放过。
        if ForeignVoiceRemoteProduct.isRejected(name: advertisedName) ||
            ForeignVoiceRemoteProduct.isRejected(name: peripheralName) {
            return true
        }
        return false
    }
}

/// 遥控器发现准入结论。
///
/// 为什么必须是「白名单 + 明确结论」而不是布尔值：App 里每款遥控器都有**真机图片**和按键页，
/// 采用一台认不出来的 ATVV 设备就等于给它套上别的型号的图和按键集合，界面会声称一个从未
/// 验证过的设备「已连接」。宁可明确不采用，也不能猜。
enum VoiceRemoteAdmissionDecision: Equatable {
    /// 已保存身份命中：用户此前采用过这台设备，改名后依然可用。
    case adoptSavedIdentity
    /// 名称命中本产品的已知型号。
    case adoptRecognizedName(String)
    /// 别的产品（Chromecast Remote / RemoteG10 等）。
    case rejectForeignProduct(String)
    /// 广播/上报了名字，但不是任何已知型号：不采用（无身份、又认不出）。
    case rejectUnrecognizedName(String)
    /// 完全拿不到名字：无法证明是已知型号，不采用。
    case rejectUnnamed
    /// 与本桥无关（既不是 ATVV 设备，也不是本桥的目标标识）。
    case ignore

    var isAdopted: Bool {
        switch self {
        case .adoptSavedIdentity, .adoptRecognizedName: return true
        case .rejectForeignProduct, .rejectUnrecognizedName, .rejectUnnamed, .ignore: return false
        }
    }

    /// 用于日志的机器可读原因。拒绝必须带原因：设备名对不上、名字没拿到、名字不认识，
    /// 这几种情况在没有原因字段的日志里长得完全一样，无法二分。
    var logReason: String {
        switch self {
        case .adoptSavedIdentity: return "saved_identity"
        case .adoptRecognizedName: return "recognized_name"
        case .rejectForeignProduct: return "foreign_product"
        case .rejectUnrecognizedName: return "unrecognized_name"
        case .rejectUnnamed: return "unnamed"
        case .ignore: return "ignore"
        }
    }
}

/// 把「发现了什么」翻译成「能不能采用」的纯判定。
///
/// 三条发现路径——已保存标识、系统已连接设备、扫描广播——**必须共用这一份判定**，
/// 否则「遥控器已在系统设置里配对过」这类设备会被其中一条路径漏掉或误收。
enum VoiceRemoteAdmission {
    static func decide(
        identifier: UUID,
        targetIdentifier: UUID?,
        knownIdentifiers: Set<UUID> = [],
        advertisesVoiceService: Bool,
        name: String?,
        advertisedName: String?
    ) -> VoiceRemoteAdmissionDecision {
        let nameForMatch = advertisedName ?? name
        // 别的产品优先否决，且优先于已保存身份：早先版本误把 Chromecast Remote 存成
        // Xiaomi 档案的情况真实发生过，只按 UUID 采纳会让这个错误一直重连下去。
        if let foreign = ForeignVoiceRemoteProduct.rejectedName(nameForMatch) {
            return .rejectForeignProduct(foreign)
        }
        if let targetIdentifier = targetIdentifier ?? (knownIdentifiers.contains(identifier) ? identifier : nil) {
            // 身份优先于名称：用户改过名的遥控器仍然必须是同一台设备。
            return identifier == targetIdentifier ? .adoptSavedIdentity : .ignore
        }
        if let recognized = XiaomiVoiceRemoteNameMatcher.recognizedName(nameForMatch) {
            return .adoptRecognizedName(recognized)
        }
        guard advertisesVoiceService else { return .ignore }
        if let nameForMatch, !nameForMatch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .rejectUnrecognizedName(nameForMatch)
        }
        // 只认名字，不认「服务存在」：ATVV 是通用服务，协议相同不等于型号相同。
        return .rejectUnnamed
    }
}

/// `connect()` 的准入条件。
///
/// 抽成纯函数有两个原因：一是这些条件不满足时旧实现静默 `return`，而调用它的 `adopt()` 仍然
/// 返回 `true`，日志于是写成 `result=adopted` 却看不到 `BLE CONNECTING`（Issue #1041）；
/// 二是纯函数可以逐条回归，不必构造真实的 `CBCentralManager`。
enum BluetoothConnectGate {
    /// 返回跳过原因；`nil` 表示可以发起连接。
    static func skipReason(
        shouldRun: Bool,
        isSystemSuspended: Bool,
        isSameCentral: Bool,
        hasPeripheral: Bool,
        lifecycle: BluetoothLifecyclePhase,
        generation: UInt64
    ) -> String? {
        guard shouldRun else { return "not_running" }
        guard !isSystemSuspended else { return "system_suspended" }
        guard isSameCentral else { return "central_replaced" }
        guard !hasPeripheral else { return "peripheral_busy" }
        guard lifecycle == .scanning(generation) else {
            return "lifecycle_\(lifecycle.logName)"
        }
        return nil
    }
}

enum BluetoothLifecyclePhase: Equatable {
    case stopped
    case scanning(UInt64)
    case connecting(UInt64)
    case discovering(UInt64)
    case awaitingCapabilities(UInt64)
    case ready(UInt64)
    case disconnecting(UInt64)
    case waitingReconnect(UInt64)
    case waitingBluetoothPower(UInt64)

    var generation: UInt64? {
        switch self {
        case .connecting(let value),
             .scanning(let value),
             .discovering(let value),
             .awaitingCapabilities(let value),
             .ready(let value),
             .disconnecting(let value),
             .waitingReconnect(let value),
             .waitingBluetoothPower(let value):
            return value
        case .stopped:
            return nil
        }
    }

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    /// 诊断用短名。只出现在日志里，不参与任何判定。
    ///
    /// 跳过连接时必须说清当时停在哪个阶段：`lifecycle=connecting`（已有连接在飞）与
    /// `lifecycle=ready`（已经连上）是两种完全不同的原因，只说「跳过」等于没说。
    var logName: String {
        switch self {
        case .stopped: return "stopped"
        case .scanning: return "scanning"
        case .connecting: return "connecting"
        case .discovering: return "discovering"
        case .awaitingCapabilities: return "awaiting_capabilities"
        case .ready: return "ready"
        case .disconnecting: return "disconnecting"
        case .waitingReconnect: return "waiting_reconnect"
        case .waitingBluetoothPower: return "waiting_bluetooth_power"
        }
    }

    func acceptsDidConnect(generation: UInt64) -> Bool {
        self == .connecting(generation)
    }

    func acceptsDidFailToConnect(generation: UInt64) -> Bool {
        self == .connecting(generation) || self == .disconnecting(generation)
    }

    func acceptsInitializationCallback(generation: UInt64) -> Bool {
        self == .discovering(generation)
    }

    func acceptsNotificationUpdate(generation: UInt64) -> Bool {
        switch self {
        case .discovering(generation),
             .awaitingCapabilities(generation),
             .ready(generation):
            return true
        default:
            return false
        }
    }

    func acceptsCapabilities(generation: UInt64) -> Bool {
        self == .awaitingCapabilities(generation)
    }

    func acceptsProtocolData(generation: UInt64) -> Bool {
        self == .ready(generation)
    }

    func acceptsDisconnect(generation: UInt64) -> Bool {
        switch self {
        case .connecting(generation),
             .discovering(generation),
             .awaitingCapabilities(generation),
             .ready(generation),
             .disconnecting(generation):
            return true
        default:
            return false
        }
    }
}

struct BluetoothSystemSuspensionState {
    private(set) var isSuspended = false
    private(set) var connectionCycleNeeded = false

    @discardableResult
    mutating func suspend(phase: BluetoothLifecyclePhase) -> Bool {
        guard !isSuspended else { return false }
        isSuspended = true
        if !phase.isReady {
            connectionCycleNeeded = true
        }
        return true
    }

    mutating func markConnectionCycleNeeded() {
        connectionCycleNeeded = true
    }

    @discardableResult
    mutating func resume() -> Bool {
        guard isSuspended else { return false }
        isSuspended = false
        return true
    }

    mutating func consumeConnectionCycleNeeded() -> Bool {
        guard !isSuspended, connectionCycleNeeded else { return false }
        connectionCycleNeeded = false
        return true
    }
}

struct BluetoothReconnectPolicy {
    static let baseDelay: TimeInterval = 3
    static let maximumDelay: TimeInterval = 60
    static let jitterRatio = 0.1
    static let cachedTargetProbeInterval: TimeInterval = 60

    private(set) var consecutiveFailureCount = 0
    private(set) var allowsCachedTargetRetrieval = true
    private var nextCachedTargetProbeAt: TimeInterval?

    /// A failed cached target stays bypassed between bounded probes. Keep that state
    /// when retrieval returns no peripheral so the scan window can still expire.
    mutating func shouldRetrieveCachedTarget(at uptime: TimeInterval) -> Bool {
        if allowsCachedTargetRetrieval { return true }
        guard let nextCachedTargetProbeAt, uptime >= nextCachedTargetProbeAt else {
            return false
        }
        self.nextCachedTargetProbeAt = uptime + Self.cachedTargetProbeInterval
        return true
    }

    mutating func nextAutomaticDelay(
        bypassCachedTarget: Bool,
        jitterUnit: Double,
        uptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> TimeInterval {
        consecutiveFailureCount += 1
        if bypassCachedTarget {
            allowsCachedTargetRetrieval = false
            nextCachedTargetProbeAt = uptime + Self.cachedTargetProbeInterval
        }

        let exponent = min(consecutiveFailureCount - 1, 5)
        let nominalDelay = min(
            Self.maximumDelay,
            Self.baseDelay * pow(2, Double(exponent))
        )
        let normalizedJitter = min(1, max(0, jitterUnit))
        let jitterFactor = (1 - Self.jitterRatio) +
            (normalizedJitter * Self.jitterRatio * 2)
        return min(Self.maximumDelay, nominalDelay * jitterFactor)
    }

    mutating func reset() {
        consecutiveFailureCount = 0
        allowsCachedTargetRetrieval = true
        nextCachedTargetProbeAt = nil
    }
}

enum VoiceRemoteDiscoverySource: String {
    case cachedTarget = "target_identifier"
    case systemConnected = "connected_peripheral"
}

/// 生产与回归共用发现顺序，系统查询和设备采纳由调用方提供。
enum VoiceRemoteDiscovery {
    static func run<Candidate>(
        retrieveCachedTarget: () -> Candidate?,
        retrieveConnectedCandidates: () -> [Candidate],
        adopt: (Candidate, VoiceRemoteDiscoverySource) -> Bool,
        startScan: () -> Void
    ) {
        if let cached = retrieveCachedTarget(), adopt(cached, .cachedTarget) {
            return
        }
        for candidate in retrieveConnectedCandidates() {
            if adopt(candidate, .systemConnected) { return }
        }
        startScan()
    }
}

/// 广播扫描的窗口策略。
///
/// `scanForPeripherals` 不会因为「找不到」回调，所以没有窗口时一次未命中的 attempt
/// 会永远停在 `.scanning`：退避计数不再增长，`finishAttempt` 不再执行，
/// 重连循环静默终止（现场日志里持续 16–75 分钟，直到用户手动重连）。
///
/// 只要有已保存身份就必须开窗口，不能再用「缓存直连可用」豁免：息屏唤醒后
/// `retrievePeripherals(withIdentifiers:)` 可能返回空，同时遥控器仍以 HID 连着系统、
/// 不再广播。此时只剩扫描，而没有窗口的扫描既不会重试，也不会再次查询
/// `retrieveConnectedPeripherals`，链路就静默停死（1.9.21 现场：21:23 唤醒后
/// 到 21:36 零条 BLE 事件，HID 按键始终正常）。
enum BluetoothScanRecoveryPolicy {
    /// 单个扫描窗口。取 20 秒：覆盖遥控器从省电态恢复广播的时间，又明显小于 60 秒退避上限。
    static let scanWindow: TimeInterval = 20

    static func shouldStartScanTimeout(hasSavedTarget: Bool) -> Bool {
        hasSavedTarget
    }

    /// 发现流程收尾时是否还允许真的开一次扫描。
    ///
    /// 所有候选都被拒之后 `VoiceRemoteDiscovery` 会调用 `startScan`，但此时状态可能已经
    /// 离开 `.scanning`——例如某个候选已经进入 `.connecting`，只因为前置条件被跳过而返回了
    /// `false`。这种情况下再开扫描会让 `state` 与 `lifecycle` 分叉，必须由调用方跳过。
    static func canStartScan(lifecycle: BluetoothLifecyclePhase, generation: UInt64) -> Bool {
        lifecycle == .scanning(generation)
    }

    /// 窗口到期时是否真的结束本次 attempt（状态已变化时作废，例如已经连上进入 discovering）。
    static func shouldExpireScan(
        lifecycle: BluetoothLifecyclePhase,
        generation: UInt64,
        shouldRun: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        guard shouldRun, !isSystemSuspended else { return false }
        return lifecycle == .scanning(generation)
    }

    static func handleTimeout(
        lifecycle: BluetoothLifecyclePhase,
        generation: UInt64,
        shouldRun: Bool,
        isSystemSuspended: Bool,
        retry: () -> Void
    ) {
        guard shouldExpireScan(
            lifecycle: lifecycle,
            generation: generation,
            shouldRun: shouldRun,
            isSystemSuspended: isSystemSuspended
        ) else { return }
        retry()
    }
}

enum BluetoothCentralRecoveryEvent {
    case poweredOn
    case poweredOff
    case resetting
    case unauthorized
    case unsupported
}

enum BluetoothWakeRecoveryPolicy {
    static func shouldForceReconnect(
        event: SystemAudioLifecycleEvent,
        started: Bool
    ) -> Bool {
        started && event == .systemDidWake
    }

    /// 挂起原因全部解除后，是否需要主动重建蓝牙语音链路。
    ///
    /// 场景：同机多账户（快速用户切换 / 重新登录）下，另一个账户的实例可能在这台遥控器上
    /// 建立了连接，本账户的 BLE 链路在会话离开前台期间被顶掉。切回后旧实现只尝试重绑虚拟
    /// 音频，不会主动重建蓝牙链路；由于 `VirtualAudioConnectionLifecyclePolicy.shouldBeActive`
    /// 要求至少一台桥就绪，界面会长期停在「正在查找…」，用户必须手动点「立即重新连接」。
    ///
    /// 这个判定只在「有已配置的桥、当前一台都没就绪、且没有正在进行中的语音」时才为真：
    /// - 任一桥就绪 → 完全空操作，不打断健康连接；
    /// - 有活跃语音 → 不介入，不打断正在进行的会话；
    /// - 没有已配置的桥 → 不凭空启动连接。
    /// 与 `.systemDidWake` 的 `shouldForceReconnect` 互补：后者是系统唤醒的强恢复，
    /// 这里是「链路已经掉了」的按需恢复。
    static func shouldRecoverVoiceLinkAfterResume(
        started: Bool,
        configuredBridgeCount: Int,
        readyBridgeCount: Int,
        voiceLinkActive: Bool
    ) -> Bool {
        guard started, !voiceLinkActive, configuredBridgeCount > 0 else { return false }
        return readyBridgeCount == 0
    }

    /// A real screen wake means the user is back at the machine. If the
    /// selected remote's voice link is down, recover it before the first voice
    /// key press instead of letting that press pay for the reconnect.
    ///
    /// This deliberately does not look at the automatic failure budget or at
    /// `wasReadyBeforeSuspension`: both are exactly what keep the link down in
    /// issue #1311. Maintenance dark wakes must not qualify; `displayAsleep`
    /// and the event type keep the recovery user-present only.
    static func shouldRecoverSelectedVoiceLinkAfterUserWake(
        event: SystemAudioLifecycleEvent,
        started: Bool,
        displayAsleep: Bool,
        selectedRemoteConfigured: Bool,
        selectedRemoteConnected: Bool,
        voiceLinkActive: Bool
    ) -> Bool {
        guard started, !voiceLinkActive,
              selectedRemoteConfigured, !selectedRemoteConnected
        else { return false }
        switch event {
        case .screenDidWake:
            // The display wake notification itself is the user-present signal;
            // querying the display state here can still report the old value.
            return true
        case .systemDidWake:
            // A system wake while the display stays dark is a maintenance wake.
            return !displayAsleep
        default:
            return false
        }
    }
}

/// A recovery episode that was waiting for a queued reconnect when the system
/// suspended must be rescheduled after resume. The suspension cancels the
/// work item but leaves the budget active; without this handoff the wake path
/// joins an episode with no handshake in flight and waits for its deadline.
enum BluetoothSuspendedRecoveryPolicy {
    static func shouldMarkInterrupted(isReady: Bool, recoveryActive: Bool) -> Bool {
        !isReady && recoveryActive
    }

    static func shouldReschedule(
        interrupted: Bool,
        shouldRun: Bool,
        isReady: Bool,
        recoveryActive: Bool
    ) -> Bool {
        interrupted && shouldRun && !isReady && recoveryActive
    }
}

/// A wake earns at most one assisted reconnect episode. A system wake is only
/// eligible when the bridge was Ready before the machine slept; a user-present
/// screen wake is also eligible when the bridge was already offline, because
/// the automatic failure budget may be exactly what kept it there.
enum RemoteWakeRecoveryPolicy {
    static func shouldAttempt(
        wasReadyBeforeSuspension: Bool,
        wakeAttemptConsumed: Bool,
        wakeRecoveryFailed: Bool,
        userPresent: Bool = false
    ) -> Bool {
        guard !wakeAttemptConsumed else { return false }
        if userPresent { return true }
        return wasReadyBeforeSuspension && !wakeRecoveryFailed
    }
}

struct BluetoothCentralRecoveryTransition: Equatable {
    let phase: BluetoothLifecyclePhase
    let shouldCancelScheduledReconnect: Bool
    let shouldDiscover: Bool
    let shouldStartFreshConnectionCycle: Bool
    let shouldReleaseCentral: Bool
}

enum BluetoothCentralRecoveryPolicy {
    static func transition(
        from phase: BluetoothLifecyclePhase,
        generation: UInt64,
        event: BluetoothCentralRecoveryEvent,
        shouldRun: Bool,
        isDiscoveryObserver: Bool = false
    ) -> BluetoothCentralRecoveryTransition {
        switch event {
        case .poweredOff, .resetting:
            guard shouldRun else {
                return BluetoothCentralRecoveryTransition(
                    phase: .stopped,
                    shouldCancelScheduledReconnect: true,
                    shouldDiscover: false,
                    shouldStartFreshConnectionCycle: false,
                    shouldReleaseCentral: true
                )
            }
            return BluetoothCentralRecoveryTransition(
                phase: .waitingBluetoothPower(generation),
                shouldCancelScheduledReconnect: true,
                shouldDiscover: false,
                shouldStartFreshConnectionCycle: false,
                shouldReleaseCentral: false
            )
        case .poweredOn:
            guard shouldRun else {
                return BluetoothCentralRecoveryTransition(
                    phase: .stopped,
                    shouldCancelScheduledReconnect: true,
                    shouldDiscover: false,
                    shouldStartFreshConnectionCycle: false,
                    shouldReleaseCentral: true
                )
            }
            let requiresFreshConnectionCycle = phase == .waitingReconnect(generation) ||
                phase == .waitingBluetoothPower(generation) ||
                (isDiscoveryObserver && phase == .stopped)
            return BluetoothCentralRecoveryTransition(
                phase: requiresFreshConnectionCycle ? .stopped : phase,
                shouldCancelScheduledReconnect: requiresFreshConnectionCycle,
                shouldDiscover: !requiresFreshConnectionCycle &&
                    phase == .scanning(generation),
                shouldStartFreshConnectionCycle: requiresFreshConnectionCycle,
                shouldReleaseCentral: false
            )
        case .unauthorized, .unsupported:
            return BluetoothCentralRecoveryTransition(
                phase: .stopped,
                shouldCancelScheduledReconnect: true,
                shouldDiscover: false,
                shouldStartFreshConnectionCycle: false,
                shouldReleaseCentral: !isDiscoveryObserver || !shouldRun
            )
        }
    }
}

enum ATVVSessionGate {
    static let cancelledOpenSuppressionInterval: TimeInterval = 2

    static func canOpenMicrophone(
        phase: BluetoothLifecyclePhase,
        generation: UInt64,
        capabilitiesConfirmed: Bool,
        sampleRate: Double
    ) -> Bool {
        phase.acceptsProtocolData(generation: generation) &&
            capabilitiesConfirmed &&
            ATVVProtocol.supportsAudio(sampleRate: sampleRate)
    }

    static func cancelledOpenDate(
        microphoneOpened: Bool,
        streaming: Bool,
        now: Date = Date()
    ) -> Date? {
        microphoneOpened && !streaming ? now : nil
    }

    static func shouldIgnoreStreamAfterCancelledOpen(
        cancelledAt: Date?,
        now: Date = Date()
    ) -> Bool {
        guard let cancelledAt else { return false }
        return now < cancelledAt.addingTimeInterval(cancelledOpenSuppressionInterval)
    }
}
