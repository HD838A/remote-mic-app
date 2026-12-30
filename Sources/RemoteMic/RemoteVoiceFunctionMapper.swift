import Foundation
import IOKit.hid
import IOKit.hidsystem

/// Only a normal app launch may write the shared HID voice mapping.
/// `RemoteMicApp.main` authorizes after it acquires the instance lock, or after
/// it determines the lock is unavailable. Test and screenshot hosts construct
/// the mapper without going through `RemoteMicApp.main`; they stay unauthorized.
enum HardwareMappingWriteAuthorization {
    private static let stateLock = NSLock()
    private static var authorized = false

    static var isAuthorized: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return authorized
    }

    static func authorize() {
        stateLock.lock()
        authorized = true
        stateLock.unlock()
    }
}

struct HIDUsageMapping: Equatable, Codable {
    static let sourceKey = "HIDKeyboardModifierMappingSrc"
    static let destinationKey = "HIDKeyboardModifierMappingDst"

    let source: UInt64
    let destination: UInt64

    init(source: UInt64, destination: UInt64) {
        self.source = source
        self.destination = destination
    }

    init?(property: [String: NSNumber]) {
        guard let source = property[Self.sourceKey],
              let destination = property[Self.destinationKey]
        else { return nil }
        self.source = source.uint64Value
        self.destination = destination.uint64Value
    }

    var property: [String: NSNumber] {
        [
            Self.sourceKey: NSNumber(value: source),
            Self.destinationKey: NSNumber(value: destination),
        ]
    }
}

enum RemoteVoiceFunctionMappingPolicy {
    // Xiaomi RC001 and RC003 expose the microphone button as keyboard F5 (usage page 7,
    // usage 0x3e). macOS represents the laptop Fn/Globe key as the Apple
    // vendor top-case usage (usage page 0xff, usage 3).
    static let remoteVoiceKey = HIDUsageMapping(
        source: 0x0000_0007_0000_003E,
        destination: 0x0000_00FF_0000_0003
    )

    // Typeless 等点按式语音工具会被 Fn 长按干扰；此模式下彻底丢弃语音键的
    // 按键事件（目标 usage 0），Fn 点按改由软件注入，避免物理按键按住时干扰注入。
    static let neutralRemoteVoiceKey = HIDUsageMapping(
        source: 0x0000_0007_0000_003E,
        destination: 0x0
    )

    // Xiaomi RC001 and RC003 expose the power button as keyboard Power (usage 0x66).
    // Remap it to harmless F20 before macOS can turn it into a sleep event.
    static let suppressedRemotePowerKey = HIDUsageMapping(
        source: 0x0000_0007_0000_0066,
        destination: 0x0000_0007_0000_006F
    )

    static func applying(
        to existing: [HIDUsageMapping],
        voiceMapping: HIDUsageMapping = remoteVoiceKey,
        powerMapping: HIDUsageMapping? = nil,
        preservePowerKeyMapping: Bool = false
    ) -> [HIDUsageMapping] {
        var desired = existing.filter {
            $0.source != remoteVoiceKey.source &&
                (preservePowerKeyMapping || $0.source != suppressedRemotePowerKey.source)
        } + [voiceMapping]
        if let powerMapping {
            desired.append(powerMapping)
        }
        return desired
    }

    static func restoring(
        originalVoiceMapping: HIDUsageMapping?,
        originalPowerMapping: HIDUsageMapping?,
        in current: [HIDUsageMapping],
        preservePowerKeyMapping: Bool = false
    ) -> [HIDUsageMapping] {
        var restored = current.filter {
            $0.source != remoteVoiceKey.source &&
                (preservePowerKeyMapping || $0.source != suppressedRemotePowerKey.source)
        }
        if let originalVoiceMapping {
            restored.append(originalVoiceMapping)
        }
        if !preservePowerKeyMapping, let originalPowerMapping {
            restored.append(originalPowerMapping)
        }
        return restored
    }
}

/// Result of a read-only check of the voice key mapping on every matched
/// service.
struct VoiceMappingVerification: Equatable {
    let expectedNeutralized: Bool
    let serviceCount: Int
    let verifiedCount: Int

    var mismatchedCount: Int { max(0, serviceCount - verifiedCount) }
    var hasServices: Bool { serviceCount > 0 }
    var isHealthy: Bool { hasServices && mismatchedCount == 0 }
}

struct RemoteVoiceMappingService {
    let registryID: UInt64?
    let locationID: UInt32?
    /// 诊断用标记：系统为同一台遥控器额外枚举出的重复服务在产品名上带虚拟前缀。
    /// 只记录"是否带前缀"这一位布尔，不记录名称本身（设备身份不入日志）。
    let hasVirtualNamePrefix: Bool?
    private let retainedOwner: AnyObject?
    let readMappings: () -> [HIDUsageMapping]
    let setMappings: ([HIDUsageMapping]) -> Bool

    init(
        registryID: UInt64?,
        locationID: UInt32? = nil,
        hasVirtualNamePrefix: Bool? = nil,
        retainedOwner: AnyObject? = nil,
        readMappings: @escaping () -> [HIDUsageMapping],
        setMappings: @escaping ([HIDUsageMapping]) -> Bool
    ) {
        self.registryID = registryID
        self.locationID = locationID
        self.hasVirtualNamePrefix = hasVirtualNamePrefix
        self.retainedOwner = retainedOwner
        self.readMappings = readMappings
        self.setMappings = setMappings
    }
}

final class RemoteVoiceFunctionMapper {
    typealias ServiceProvider = () -> [RemoteVoiceMappingService]

    private static let vendorID = 0x2717
    private static let productID = 0x32B8
    private static let mappingProperty = "UserKeyMapping" as CFString

    private struct OriginalMappings {
        let voice: HIDUsageMapping?
        let power: HIDUsageMapping?
    }

    private let serviceProvider: ServiceProvider
    private let diagnosticLogger: (String) -> Void
    private let canWrite: () -> Bool
    private(set) var mappingOperationID: UInt64 = 0
    private(set) var voiceMappingReadbackMatched: Bool?
    private var preservesPowerKeyMapping = false
    private var originalMappings: [UInt64: OriginalMappings] = [:]
    private(set) var isApplied = false
    private(set) var isPowerKeySuppressed = false
    private(set) var powerSuppressedLocationIDs: Set<UInt32>?
    private(set) var isVoiceKeyNeutralized = false
    private(set) var matchedServiceCount = 0

    var hasMatchingServices: Bool {
        matchedServiceCount > 0
    }

    init(
        canWrite: @escaping () -> Bool = { HardwareMappingWriteAuthorization.isAuthorized },
        serviceProvider: @escaping ServiceProvider = RemoteVoiceFunctionMapper.systemServices
    ) {
        self.canWrite = canWrite
        self.serviceProvider = serviceProvider
        diagnosticLogger = AppLogger.shared.write
    }

    init(
        diagnosticLogger: @escaping (String) -> Void,
        canWrite: @escaping () -> Bool,
        serviceProvider: @escaping ServiceProvider
    ) {
        self.diagnosticLogger = diagnosticLogger
        self.canWrite = canWrite
        self.serviceProvider = serviceProvider
    }

    @discardableResult
    func apply(
        suppressPowerKey: Bool = false,
        neutralizeVoiceKey: Bool = false,
        preservePowerKeyMapping: Bool = false
    ) -> Bool {
        guard canWrite() else {
            diagnosticLogger(
                "VOICE FN MAPPING phase=completed result=skipped reason=write_not_authorized"
            )
            return false
        }
        mappingOperationID &+= 1
        voiceMappingReadbackMatched = nil
        preservesPowerKeyMapping = preservePowerKeyMapping
        let services = serviceProvider()
        let matchedCount = services.count
        matchedServiceCount = matchedCount
        guard matchedCount > 0 else {
            resetAppliedState()
            diagnosticLogger(
                "VOICE FN MAPPING applied=false neutralized=false power_suppressed=false matched=0 " +
                    "operation_id=\(mappingOperationID) phase=completed result=no_service " +
                    "voice_readback=unknown native_delivery=unknown"
            )
            return false
        }

        var snapshots: [Int: [HIDUsageMapping]] = [:]
        var appliedIndices: [Int] = []
        var verifiedVoiceServiceCount = 0
        var newlyStoredRegistryIDs = Set<UInt64>()
        let matchedCountsByLocation = services.reduce(into: [UInt32: Int]()) { counts, service in
            guard let locationID = service.locationID else { return }
            counts[locationID, default: 0] += 1
        }
        var appliedCountsByLocation: [UInt32: Int] = [:]

        for (index, service) in services.enumerated() {
            guard let registryID = service.registryID else {
                if neutralizeVoiceKey {
                    rollback(
                        services: services,
                        snapshots: snapshots,
                        appliedIndices: appliedIndices,
                        newlyStoredRegistryIDs: newlyStoredRegistryIDs,
                        matchedCount: matchedCount
                    )
                    return false
                }
                continue
            }
            let current = service.readMappings()
            snapshots[index] = current
            if originalMappings[registryID] == nil {
                let currentPower = current.first {
                    $0.source == RemoteVoiceFunctionMappingPolicy.suppressedRemotePowerKey.source
                }
                originalMappings[registryID] = OriginalMappings(
                    voice: current.first {
                        $0.source == RemoteVoiceFunctionMappingPolicy.remoteVoiceKey.source
                    },
                    power: currentPower == RemoteVoiceFunctionMappingPolicy.suppressedRemotePowerKey
                        ? nil
                        : currentPower
                )
                newlyStoredRegistryIDs.insert(registryID)
            }
            let voiceMapping: HIDUsageMapping = neutralizeVoiceKey
                ? RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey
                : RemoteVoiceFunctionMappingPolicy.remoteVoiceKey
            let desired = RemoteVoiceFunctionMappingPolicy.applying(
                to: current,
                voiceMapping: voiceMapping,
                powerMapping: preservePowerKeyMapping ? nil : (suppressPowerKey
                    ? RemoteVoiceFunctionMappingPolicy.suppressedRemotePowerKey
                    : originalMappings[registryID]?.power),
                preservePowerKeyMapping: preservePowerKeyMapping
            )
            // The voice entry is written alone before the merged table. The merged
            // table also carries the ordinary-key entries, and one of them is a
            // punctuation key (TV). macOS 15 and later drop a whole table that has a
            // letter or punctuation source unless the writer passes the Input
            // Monitoring check, while the stored property still reads back. The
            // single voice entry has no such source, so the delivery layer keeps the
            // voice mapping when the merged write is dropped.
            let voiceOnlyWriteAccepted = service.setMappings([voiceMapping])
            guard service.setMappings(desired) else {
                // The voice-only write replaced the stored table. Put the previous
                // table back so that a failed service is left unchanged.
                if voiceOnlyWriteAccepted {
                    _ = service.setMappings(current)
                }
                if neutralizeVoiceKey {
                    rollback(
                        services: services,
                        snapshots: snapshots,
                        appliedIndices: appliedIndices,
                        newlyStoredRegistryIDs: newlyStoredRegistryIDs,
                        matchedCount: matchedCount
                    )
                    return false
                }
                continue
            }
            appliedIndices.append(index)
            // Readback is diagnostic only. It does not prove native Fn delivery
            // and must not change the established mapping success/fallback policy.
            let source = RemoteVoiceFunctionMappingPolicy.remoteVoiceKey.source
            if service.readMappings().filter({ $0.source == source }) ==
                desired.filter({ $0.source == source }) {
                verifiedVoiceServiceCount += 1
            }
            if let locationID = service.locationID {
                appliedCountsByLocation[locationID, default: 0] += 1
            }
        }

        let appliedCount = appliedIndices.count
        let allTargetsApplied = appliedCount == matchedCount
        voiceMappingReadbackMatched = allTargetsApplied && verifiedVoiceServiceCount == matchedCount
        let fullySuppressedLocations = Set(matchedCountsByLocation.compactMap { locationID, count in
            appliedCountsByLocation[locationID] == count ? locationID : nil
        })
        isApplied = neutralizeVoiceKey ? allTargetsApplied : appliedCount > 0
        isVoiceKeyNeutralized = neutralizeVoiceKey && allTargetsApplied
        if suppressPowerKey, !fullySuppressedLocations.isEmpty {
            isPowerKeySuppressed = true
            powerSuppressedLocationIDs = fullySuppressedLocations
        } else {
            isPowerKeySuppressed = false
            powerSuppressedLocationIDs = nil
        }
        let suppressionScope = isPowerKeySuppressed
            ? "locations=\(powerSuppressedLocationIDs?.count ?? 0)"
            : "none"
        diagnosticLogger(
            "VOICE FN MAPPING applied=\(isApplied) neutralized=\(isVoiceKeyNeutralized) " +
                "power_suppressed=\(isPowerKeySuppressed) suppression_scope=\(suppressionScope) " +
                "matched=\(matchedCount) applied=\(appliedCount) operation_id=\(mappingOperationID) " +
                "voice_readback=\(voiceMappingReadbackMatched == true ? "matched" : "mismatched") " +
                "voice_readback_verified_services=\(verifiedVoiceServiceCount) " +
                "voice_readback_source=f5 native_delivery=unknown phase=completed " +
                "result=\(appliedCount > 0 ? "write_observed" : "write_failed")"
        )
        return isApplied
    }

    /// Only for already configured, idle devices. The single voice-entry write
    /// mirrors initial setup so macOS 15 keeps F5 delivery if Input Monitoring is
    /// unavailable and the merged table is dropped while its property still reads
    /// back. Preserve all other entries in the final table and on rollback.
    func switchFnRoute(_ route: XiaomiFnRoute) -> Bool {
        guard route != .unconfirmed else { return false }
        guard canWrite() else {
            diagnosticLogger(
                "VOICE FN MAPPING phase=switch result=skipped reason=write_not_authorized " +
                    "route=\(route.rawValue) operation_id=\(mappingOperationID)"
            )
            return false
        }
        mappingOperationID &+= 1
        guard isApplied else {
            diagnosticLogger(
                "VOICE FN MAPPING phase=switch result=failed reason=not_applied " +
                    "route=\(route.rawValue) operation_id=\(mappingOperationID)"
            )
            return false
        }
        let services = serviceProvider()
        guard !services.isEmpty else {
            diagnosticLogger(
                "VOICE FN MAPPING phase=switch result=failed reason=no_service " +
                    "route=\(route.rawValue) services=0 operation_id=\(mappingOperationID)"
            )
            return false
        }
        let voice = route == .software ? RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey
                                      : RemoteVoiceFunctionMappingPolicy.remoteVoiceKey
        let tables = services.map { $0.readMappings() }
        var missingOriginalCount = 0
        var invalidVoiceEntryCount = 0
        for index in services.indices {
            guard let id = services[index].registryID, originalMappings[id] != nil else {
                missingOriginalCount += 1
                continue
            }
            if tables[index].filter({ $0.source == voice.source }).count != 1 {
                invalidVoiceEntryCount += 1
            }
        }
        guard missingOriginalCount == 0, invalidVoiceEntryCount == 0 else {
            diagnosticLogger(
                "VOICE FN MAPPING phase=switch result=failed reason=service_state_unconfirmed " +
                    "route=\(route.rawValue) services=\(services.count) " +
                    "missing_original=\(missingOriginalCount) invalid_voice_entries=\(invalidVoiceEntryCount) " +
                    "operation_id=\(mappingOperationID)"
            )
            return false
        }

        var written = [Int]()
        var tableWrites = 0
        for index in services.indices {
            let service = services[index]
            let current = tables[index]
            let desired = current.map { $0.source == voice.source ? voice : $0 }
            guard desired != current else { continue }
            let voiceOnlyAccepted = service.setMappings([voice])
            var mergedAccepted = false
            if voiceOnlyAccepted {
                tableWrites += 1
                mergedAccepted = service.setMappings(desired)
                if mergedAccepted { tableWrites += 1 }
            }
            let readbackMatched = mergedAccepted && service.readMappings() == desired
            guard voiceOnlyAccepted, mergedAccepted, readbackMatched else {
                let stage = !voiceOnlyAccepted ? "voice_only_write"
                    : (!mergedAccepted ? "merged_write" : "readback_mismatch")
                var restored = true
                var rollbackTargets = 0
                var restoredCount = 0
                if voiceOnlyAccepted {
                    rollbackTargets += 1
                    if service.setMappings(current), service.readMappings() == current {
                        restoredCount += 1
                    } else {
                        restored = false
                    }
                }
                for prior in written.reversed() {
                    rollbackTargets += 1
                    if services[prior].setMappings(tables[prior]),
                       services[prior].readMappings() == tables[prior] {
                        restoredCount += 1
                    } else {
                        restored = false
                    }
                }
                if !restored { resetAppliedState() }
                let rollbackResult = restored ? "restored" : "failed"
                let rollbackSummary =
                    "route=\(route.rawValue) stage=\(stage) services=\(services.count) " +
                    "written=\(written.count) table_writes=\(tableWrites) " +
                    "voice_only_accepted=\(voiceOnlyAccepted) merged_accepted=\(mergedAccepted) " +
                    "readback_matched=\(readbackMatched) restored=\(restoredCount)/\(rollbackTargets)"
                diagnosticLogger(
                    "VOICE FN MAPPING phase=rollback operation_id=\(mappingOperationID) " +
                        "result=\(rollbackResult) reason=route_write \(rollbackSummary)"
                )
                return false
            }
            written.append(index)
        }
        matchedServiceCount = services.count
        isVoiceKeyNeutralized = route == .software
        voiceMappingReadbackMatched = true
        diagnosticLogger(
            "VOICE FN MAPPING phase=completed operation_id=\(mappingOperationID) " +
                "result=route_verified route=\(route.rawValue) services=\(services.count) " +
                "services_written=\(written.count) table_writes=\(tableWrites) native_delivery=unknown"
        )
        return true
    }

    /// Verifies the neutralized voice mapping with read-only checks before
    /// writing. Unchanged mappings avoid the two table writes per service while
    /// keeping the same neutralization guarantee and fallback policy.
    @discardableResult
    func ensureNeutralizedMapping(allowRepair: Bool = true) -> Bool {
        let verification = verify(expectedNeutralized: true)
        if verification.isHealthy {
            // Keep originalMappings untouched: a readback that is already
            // neutralized has no earlier remote F5 entry to restore, and
            // normal launch initialization populates originals through apply().
            mappingOperationID &+= 1
            voiceMappingReadbackMatched = true
            preservesPowerKeyMapping = true
            matchedServiceCount = verification.serviceCount
            isApplied = true
            isVoiceKeyNeutralized = true
            isPowerKeySuppressed = false
            powerSuppressedLocationIDs = nil
            diagnosticLogger(
                "VOICE FN MAPPING phase=completed result=verified_no_write " +
                    "applied=true neutralized=true matched=\(verification.serviceCount) " +
                    "operation_id=\(mappingOperationID) writes=0 voice_readback=matched"
            )
            return true
        }
        diagnosticLogger(
            "VOICE FN MAPPING phase=verify result=mismatch reason=readback_mismatch " +
                "matched=\(verification.verifiedCount)/\(verification.serviceCount) " +
                "operation_id=\(mappingOperationID) writes=\(allowRepair ? "fallback" : "deferred")"
        )
        guard allowRepair else { return false }
        return apply(
            suppressPowerKey: false,
            neutralizeVoiceKey: true,
            preservePowerKeyMapping: true
        )
    }

    /// Read-only check. It never writes or changes mapper state.
    func verify(expectedNeutralized: Bool) -> VoiceMappingVerification {
        let expected = expectedNeutralized
            ? RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey
            : RemoteVoiceFunctionMappingPolicy.remoteVoiceKey
        let source = RemoteVoiceFunctionMappingPolicy.remoteVoiceKey.source
        let services = serviceProvider()
        let verifiedCount = services.reduce(into: 0) { count, service in
            let current = service.readMappings()
            if current.filter({ $0.source == source }) == [expected] {
                count += 1
            }
        }
        return VoiceMappingVerification(
            expectedNeutralized: expectedNeutralized,
            serviceCount: services.count,
            verifiedCount: verifiedCount
        )
    }

    func restore() {
        guard canWrite() else {
            diagnosticLogger(
                "VOICE FN MAPPING phase=completed result=skipped reason=write_not_authorized " +
                    "source=restore"
            )
            return
        }
        guard !originalMappings.isEmpty else {
            resetAppliedState()
            return
        }

        let services = serviceProvider()
        var restoredCount = 0
        for service in services {
            guard let registryID = service.registryID,
                  let original = originalMappings[registryID]
            else { continue }
            let restored = RemoteVoiceFunctionMappingPolicy.restoring(
                originalVoiceMapping: original.voice,
                originalPowerMapping: original.power,
                in: service.readMappings(),
                preservePowerKeyMapping: preservesPowerKeyMapping
            )
            if service.setMappings(restored) {
                restoredCount += 1
            }
        }

        originalMappings.removeAll()
        resetAppliedState()
        diagnosticLogger(
            "VOICE FN MAPPING restored=\(restoredCount) operation_id=\(mappingOperationID) " +
                "phase=completed result=restore_writes_observed native_delivery=unknown"
        )
    }

    private func rollback(
        services: [RemoteVoiceMappingService],
        snapshots: [Int: [HIDUsageMapping]],
        appliedIndices: [Int],
        newlyStoredRegistryIDs: Set<UInt64>,
        matchedCount: Int
    ) {
        var rollbackCount = 0
        var registryIDsNeedingRestore = Set<UInt64>()
        for index in appliedIndices {
            guard let snapshot = snapshots[index] else { continue }
            if services[index].setMappings(snapshot) {
                rollbackCount += 1
            } else if let registryID = services[index].registryID {
                registryIDsNeedingRestore.insert(registryID)
            }
        }
        newlyStoredRegistryIDs
            .subtracting(registryIDsNeedingRestore)
            .forEach { originalMappings.removeValue(forKey: $0) }
        resetAppliedState()
        diagnosticLogger(
            "VOICE FN MAPPING rollback matched=\(matchedCount) applied=\(appliedIndices.count) " +
                "restored=\(rollbackCount) operation_id=\(mappingOperationID) " +
                "phase=completed result=rollback_writes_observed voice_readback=unknown native_delivery=unknown"
        )
    }

    private func resetAppliedState() {
        voiceMappingReadbackMatched = nil
        isApplied = false
        isPowerKeySuppressed = false
        powerSuppressedLocationIDs = nil
        isVoiceKeyNeutralized = false
    }

    static func systemServices() -> [RemoteVoiceMappingService] {
        systemServices(vendor: vendorID, products: [productID])
    }

    static func systemServices(vendor: Int, products: Set<Int>) -> [RemoteVoiceMappingService] {
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] ?? []
        return services.filter { isTarget($0, vendorID: vendor, productIDs: products) }.map { service in
            RemoteVoiceMappingService(
                registryID: registryID(service),
                locationID: locationID(service),
                hasVirtualNamePrefix: hasVirtualNamePrefix(service),
                retainedOwner: client,
                readMappings: { readMappings(service) },
                setMappings: { mappings in
                    IOHIDServiceClientSetProperty(
                        service,
                        mappingProperty,
                        mappings.map(\.property) as CFArray
                    )
                }
            )
        }
    }

    /// 只回报"产品名带虚拟前缀"这一位，用于区分同一台遥控器的真实服务与系统复制的重复服务。
    private static func hasVirtualNamePrefix(_ service: IOHIDServiceClient) -> Bool {
        guard let name = IOHIDServiceClientCopyProperty(
            service,
            kIOHIDProductKey as CFString
        ) as? String else { return false }
        return name.hasPrefix("V-")
    }

    private static func isTarget(_ service: IOHIDServiceClient, vendorID: Int, productIDs: Set<Int>) -> Bool {
        let vendor = IOHIDServiceClientCopyProperty(
            service,
            kIOHIDVendorIDKey as CFString
        ) as? NSNumber
        let product = IOHIDServiceClientCopyProperty(
            service,
            kIOHIDProductIDKey as CFString
        ) as? NSNumber
        return vendor?.intValue == vendorID && product.map { productIDs.contains($0.intValue) } == true
    }

    private static func registryID(_ service: IOHIDServiceClient) -> UInt64? {
        (IOHIDServiceClientGetRegistryID(service) as? NSNumber)?.uint64Value
    }

    private static func locationID(_ service: IOHIDServiceClient) -> UInt32? {
        (IOHIDServiceClientCopyProperty(
            service,
            kIOHIDLocationIDKey as CFString
        ) as? NSNumber)?.uint32Value
    }

    private static func readMappings(_ service: IOHIDServiceClient) -> [HIDUsageMapping] {
        let properties = IOHIDServiceClientCopyProperty(
            service,
            mappingProperty
        ) as? [[String: NSNumber]] ?? []
        return properties.compactMap(HIDUsageMapping.init(property:))
    }
}
