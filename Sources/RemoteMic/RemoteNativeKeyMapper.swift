import Darwin
import Foundation

/// Neutralizes service-local ordinary keys before accepting raw HID input.
/// Raw reports and the separate voice-key mapping retain their lifecycle.
final class RemoteNativeKeyMapper {
    /// TV 键 `0x35` 是标点源键。部分 macOS 版本会丢弃包含字母或标点源键的整张
    /// `UserKeyMapping` 表，而属性回读仍然一致；TV 已有事件 tap 兜底，因此它由本类
    /// 记录和恢复，但不进入内核中和表。
    private static let eventLevelOnlySources: Set<UInt64> = [0x0000_0007_0000_0035]
    static let mappings = [
        HIDUsageMapping(source: 0x0000_0007_0000_0035, destination: 0),
        HIDUsageMapping(source: 0x0000_0007_0000_0080, destination: 0),
        HIDUsageMapping(source: 0x0000_0007_0000_0081, destination: 0),
    ] + [UInt64(0x28), 0x4a, 0x4f, 0x50, 0x51, 0x52, 0x65, 0x66].map {
        HIDUsageMapping(source: UInt64(7) << 32 | $0, destination: 0)
    }
    /// 实际写入内核 `UserKeyMapping` 的普通键中和表；不含只能由事件层处理的标点源键。
    static let kernelMappings = mappings.filter { !eventLevelOnlySources.contains($0.source) }
    private static let recoveryKey = "sayall.native-key-mapping-recovery.v1"
    private static let legacyRecordedSources: Set<UInt64> = [
        0x0000_0007_0000_0035, 0x0000_0007_0000_0080, 0x0000_0007_0000_0081,
    ]

    private struct RecoveryState: Codable {
        let bootSession: String
        var originals: [UInt64: [HIDUsageMapping]]
        var sources: Set<UInt64>?
    }

    /// 内核中和的源键集合。
    private var sources: Set<UInt64>
    /// 由本类恢复、但不进入内核中和表的源键（当前为 TV 标点键）。
    private var legacyOwnedSources: Set<UInt64>
    private var recordedSources: Set<UInt64>
    private var ownedSources: Set<UInt64> { sources.union(legacyOwnedSources) }
    private var desiredMappings: [HIDUsageMapping] { sources.sorted().map { HIDUsageMapping(source: $0, destination: 0) } }
    private var ownedDesiredMappings: [HIDUsageMapping] { ownedSources.sorted().map { HIDUsageMapping(source: $0, destination: 0) } }
    private let services: RemoteVoiceFunctionMapper.ServiceProvider
    private let bootSession: String?
    private let writeState: (Data) -> Bool
    private let logger: (String) -> Void
    private var originals: [UInt64: [HIDUsageMapping]] = [:]
    private var recoveryAvailable = true
    private(set) var isPrepared = false

    init(
        family: String = "xiaomi",
        mappings: [HIDUsageMapping] = RemoteNativeKeyMapper.mappings,
        recoveryKey: String = RemoteNativeKeyMapper.recoveryKey,
        serviceProvider: @escaping RemoteVoiceFunctionMapper.ServiceProvider = RemoteVoiceFunctionMapper.systemServices,
        defaults: UserDefaults = .standard,
        bootSession: String? = RemoteNativeKeyMapper.systemBootSession(),
        writeState: ((Data) -> Bool)? = nil,
        logger: @escaping (String) -> Void = AppLogger.shared.write
    ) {
        let configuredSources = Set(mappings.map(\.source))
        sources = configuredSources.subtracting(Self.eventLevelOnlySources)
        legacyOwnedSources = configuredSources.intersection(Self.eventLevelOnlySources)
        recordedSources = configuredSources
        services = serviceProvider
        self.bootSession = bootSession
        self.logger = { logger("\($0) family=\(family)") }
        self.writeState = writeState ?? { data in
            defaults.set(data, forKey: recoveryKey)
            // Persist the recovery record before modifying the system service.
            return defaults.synchronize() && defaults.data(forKey: recoveryKey) == data
        }
        if let data = defaults.data(forKey: recoveryKey) {
            if let state = try? JSONDecoder().decode(RecoveryState.self, from: data) {
                // Registry IDs identify services only within the same system boot.
                if state.bootSession == bootSession {
                    originals = state.originals
                    recordedSources = state.sources ?? Self.legacyRecordedSources
                    sources.formUnion(recordedSources.subtracting(Self.eventLevelOnlySources))
                    legacyOwnedSources.formUnion(recordedSources.intersection(Self.eventLevelOnlySources))
                    for serviceOriginals in state.originals.values {
                        for mapping in serviceOriginals where Self.eventLevelOnlySources.contains(mapping.source) {
                            legacyOwnedSources.insert(mapping.source)
                        }
                    }
                }
            } else {
                recoveryAvailable = false
            }
        }
    }

    /// Re-enumerate for each device activation; never reuse a global readiness bit.
    /// `rewriteMatchingMappings` 默认为 true：属性回读一致不代表内核投递表有效。
    /// 语音键按住期间由调用方传入 false，避免多写整张表打断已按住的键。
    @discardableResult
    func prepare(additionalSources: [UInt64] = [], rewriteMatchingMappings: Bool = true) -> Bool {
        isPrepared = false
        let normalizedAdditionalSources = Set(additionalSources)
        sources.formUnion(normalizedAdditionalSources.subtracting(Self.eventLevelOnlySources))
        legacyOwnedSources.formUnion(normalizedAdditionalSources.intersection(Self.eventLevelOnlySources))
        guard recoveryAvailable, bootSession != nil else {
            log("prepare", result: "failed", reason: "recovery_unavailable")
            return false
        }
        let targets = services()
        guard !targets.isEmpty else {
            log("prepare", result: "pending", reason: "no_service")
            return false
        }
        let duplicatedTargetCount = targets.filter { ($0.locationID ?? 0) == 0 }.count
        // 正常只有 1 个服务，逐项列表只在异常枚举（重复服务）时输出，避免日志膨胀。
        let listing = targets.count == 1 ? "" : " services=\(Self.serviceList(targets))"
        log("enumerate", result: "observed", reason: "target_services",
            detail: "targets=\(targets.count) without_location=\(duplicatedTargetCount)\(listing)")
        var before: [UInt64: [HIDUsageMapping]] = [:]
        for service in targets {
            guard let id = service.registryID, before[id] == nil else {
                log("prepare", result: "failed", reason: "service_identity_unavailable")
                return false
            }
            let fullCurrent = service.readMappings()
            let ownedCurrent = ownedMappings(in: fullCurrent)
            before[id] = ownedCurrent
            if let previous = originals[id] {
                // Preserve a new external mapping rather than restoring over it later.
                originals[id] = ownedDesiredMappings.compactMap { mapping in
                    let now = ownedCurrent.first { $0.source == mapping.source }
                    if legacyOwnedSources.contains(mapping.source) {
                        // Legacy TV entry is omitted from the kernel table; absence means ours.
                        if let now, now.destination != 0 { return now }
                        return previous.first { $0.source == mapping.source }
                    }
                    return recordedSources.contains(mapping.source) && now == mapping
                        ? previous.first { $0.source == mapping.source }
                        : now
                }
            } else {
                originals[id] = ownedCurrent
            }
        }
        guard persist() else {
            log("prepare", result: "failed", reason: "recovery_write_failed")
            return false
        }
        recordedSources = ownedSources
        var attempted: [RemoteVoiceMappingService] = []
        for service in targets {
            let current = service.readMappings()
            // 回读只读取服务上保存的属性，不证明内核键盘过滤器的内存映射表仍然有效。
            // HID 服务重建、重连或唤醒后，内存表会从空开始，而属性回读仍可能一致；
            // 跳过写入会把“已回读”误当成“已生效”，普通键原生事件继续泄漏。
            // 因此默认每次 prepare 都必须重新写入整张表，让内核重新建立投递映射。
            if !rewriteMatchingMappings,
               matches(nativeMappings(in: current), desiredMappings),
               !hasLegacyOwnedMappings(in: current) {
                // 语音键按住期间的设备重新接管：回读一致时保持既有投递状态，
                // 不额外写入整张表（其中包含语音映射），避免打断已按住的键。
                continue
            }
            attempted.append(service)
            let desired = replacingNativeMappings(in: current, with: desiredMappings)
            let accepted = service.setMappings(desired)
            let readback = ownedMappings(in: service.readMappings())
            let verified = accepted && matches(readback, desiredMappings)
            // 结果用 accepted/rejected 而不是 verified：单服务写入成功不等于整个 prepare 通过，
            // 后者只在全部目标都校验一致后才记 result=verified。
            log("write", result: verified ? "accepted" : "rejected", reason: "service_readback",
                detail: Self.serviceDetail(service) + " accepted=\(accepted) " +
                    "desired=\(desiredMappings.count) readback=\(readback.count) " +
                    "missing=\(Self.sourceList(desiredMappings, missingIn: readback))")
            guard verified else {
                var restored = 0
                for target in attempted.reversed() {
                    guard let id = target.registryID, let snapshot = before[id] else { continue }
                    let current = target.readMappings()
                    let desiredNative = restoringOwnedMappings(in: current, original: snapshot)
                    let rollback = replacingNativeMappings(in: current, with: desiredNative)
                    if matches(ownedMappings(in: current), desiredNative) || (
                        target.setMappings(rollback) &&
                            matches(ownedMappings(in: target.readMappings()), desiredNative)
                    ) { restored += 1 }
                }
                log("prepare", result: "failed", reason: "mapping_not_verified",
                    detail: "attempted=\(attempted.count) restored=\(restored) " +
                        "failed_service=\(Self.serviceDetail(service))")
                return false
            }
        }
        isPrepared = true
        log("prepare", result: "verified", reason: "mapping_readback",
            detail: "services=\(targets.count) without_location=\(duplicatedTargetCount) " +
                "written=\(attempted.count) native_delivery=unobserved")
        return true
    }

    /// Restore owned ordinary-key mappings, retaining voice and external edits.
    func restore() {
        isPrepared = false
        guard recoveryAvailable, bootSession != nil else {
            log("restore", result: "failed", reason: "recovery_unavailable")
            return
        }
        guard !originals.isEmpty else { return }
        var restored = 0
        var failed = 0
        for service in services() {
            guard let id = service.registryID, let original = originals[id] else { continue }
            let current = service.readMappings()
            let native = ownedMappings(in: current)
            let desiredNative = restoringOwnedMappings(in: current, original: original)
            let desired = replacingNativeMappings(in: current, with: desiredNative)
            if matches(native, desiredNative) || (
                service.setMappings(desired) &&
                    matches(ownedMappings(in: service.readMappings()), desiredNative)
            ) {
                originals.removeValue(forKey: id)
                restored += 1
            } else {
                failed += 1
            }
        }
        let saved = persist()
        log("restore", result: failed == 0 && saved ? "verified" : "failed",
            reason: saved ? "mapping_readback" : "recovery_write_failed",
            detail: "restored=\(restored) failed=\(failed) pending=\(originals.count)")
    }

    private func persist() -> Bool {
        guard let bootSession,
              let data = try? JSONEncoder().encode(RecoveryState(
                  bootSession: bootSession, originals: originals, sources: ownedSources
              )) else { return false }
        return writeState(data)
    }

    private func nativeMappings(in mappings: [HIDUsageMapping]) -> [HIDUsageMapping] {
        mappings.filter { sources.contains($0.source) }
    }

    private func ownedMappings(in mappings: [HIDUsageMapping]) -> [HIDUsageMapping] {
        mappings.filter { ownedSources.contains($0.source) }
    }

    private func hasLegacyOwnedMappings(in mappings: [HIDUsageMapping]) -> Bool {
        mappings.contains { legacyOwnedSources.contains($0.source) }
    }

    private func replacingNativeMappings(
        in current: [HIDUsageMapping], with replacement: [HIDUsageMapping]
    ) -> [HIDUsageMapping] {
        current.filter { !ownedSources.contains($0.source) } + replacement
    }

    private func restoringKernelMappings(
        in current: [HIDUsageMapping], original: [HIDUsageMapping]
    ) -> [HIDUsageMapping] {
        desiredMappings.compactMap { mapping in
            let now = current.first { $0.source == mapping.source }
            return now == mapping ? original.first { $0.source == mapping.source } : now
        }
    }

    private func restoringOwnedMappings(
        in current: [HIDUsageMapping], original: [HIDUsageMapping]
    ) -> [HIDUsageMapping] {
        var restored = restoringKernelMappings(in: current, original: original)
        for source in legacyOwnedSources.sorted() {
            let now = current.first { $0.source == source }
            if let now, now.destination != 0 {
                // External edit while the mapper was active: keep it.
                restored.append(now)
            } else if let originalMapping = original.first(where: { $0.source == source }) {
                // The legacy entry was omitted from the kernel table; restore its original.
                restored.append(originalMapping)
            }
        }
        return restored.sorted { $0.source < $1.source }
    }

    private func matches(_ lhs: [HIDUsageMapping], _ rhs: [HIDUsageMapping]) -> Bool {
        lhs.sorted { $0.source < $1.source } == rhs.sorted { $0.source < $1.source }
    }

    private func log(_ phase: String, result: String, reason: String, detail: String = "") {
        logger("HID NATIVE MAPPING phase=\(phase) result=\(result) reason=\(reason) \(detail)")
    }

    /// 只输出数值标识与"是否虚拟前缀"这一位布尔，避免把设备名称写进日志。
    private static func serviceDetail(_ service: RemoteVoiceMappingService) -> String {
        let registry = service.registryID.map { String(format: "0x%llx", $0) } ?? "none"
        let location = service.locationID.map { String(format: "0x%x", $0) } ?? "none"
        return "registry=\(registry) location=\(location) " +
            "virtual_name=\(service.hasVirtualNamePrefix == true ? "true" : "false")"
    }

    private static let maximumLoggedServices = 8

    private static func serviceList(_ services: [RemoteVoiceMappingService]) -> String {
        guard !services.isEmpty else { return "none" }
        let described = services.prefix(maximumLoggedServices).map(serviceDetail)
        let suffix = services.count > described.count ? ",+\(services.count - described.count)" : ""
        return described.joined(separator: ",") + suffix
    }

    private static func sourceList(
        _ desired: [HIDUsageMapping],
        missingIn readback: [HIDUsageMapping]
    ) -> String {
        let present = Set(readback.map(\.source))
        let missing = desired.map(\.source).filter { !present.contains($0) }.sorted()
        guard !missing.isEmpty else { return "none" }
        let listed = missing.prefix(6).map { String(format: "0x%llx", $0) }
        let suffix = missing.count > listed.count ? ",+\(missing.count - listed.count)" : ""
        return listed.joined(separator: ",") + suffix
    }

    static func systemBootSession() -> String? {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &bytes, &size, nil, 0) == 0 else { return nil }
        return String(cString: bytes)
    }
}
