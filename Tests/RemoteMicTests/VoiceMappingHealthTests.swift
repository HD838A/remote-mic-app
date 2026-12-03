import Foundation
import Testing
@testable import RemoteMic

/// 2026-12-03 现场：另一个 SayAll 进程把 `F5 → Fn` 改写成 `F5 → 0` 后退出，
/// 主实例只在启动/连接/唤醒时写映射，整晚没有再核对。这一组测试锁定
/// 「期望映射规则、只读核对、修复时机、写入者隔离」四条防线。
@Suite("Voice mapping runtime health", .serialized)
struct VoiceMappingHealthTests {
    // MARK: - 策略

    @Test func expectedNeutralizeMatchesTheAppliedMappingModes() {
        #expect(!VoiceMappingHealthPolicy.expectedNeutralize(
            voiceKeyMode: .function, fnTapModeEnabled: false
        ))
        #expect(VoiceMappingHealthPolicy.expectedNeutralize(
            voiceKeyMode: .function, fnTapModeEnabled: true
        ))
        #expect(VoiceMappingHealthPolicy.expectedNeutralize(
            voiceKeyMode: .leftCommand, fnTapModeEnabled: false
        ))
        #expect(VoiceMappingHealthPolicy.expectedNeutralize(
            voiceKeyMode: .rightOption, fnTapModeEnabled: false
        ))
    }

    @Test func healthChecksOnlyRunForStartedAppsWithoutPendingCleanup() {
        #expect(VoiceMappingHealthPolicy.shouldCheck(
            started: true, requiresMappingCleanup: false
        ))
        #expect(!VoiceMappingHealthPolicy.shouldCheck(
            started: false, requiresMappingCleanup: false
        ))
        #expect(!VoiceMappingHealthPolicy.shouldCheck(
            started: true, requiresMappingCleanup: true
        ))
    }

    @Test func repairWaitsWhileVoiceIsActiveOrWithinCooldown() {
        let now = Date()

        #expect(VoiceMappingHealthPolicy.repairDisposition(
            isStreaming: true,
            isVoiceKeyHeld: false,
            lastRepairAt: nil,
            now: now
        ) == .deferVoiceActive)
        #expect(VoiceMappingHealthPolicy.repairDisposition(
            isStreaming: false,
            isVoiceKeyHeld: true,
            lastRepairAt: nil,
            now: now
        ) == .deferVoiceActive)
        #expect(VoiceMappingHealthPolicy.repairDisposition(
            isStreaming: false,
            isVoiceKeyHeld: false,
            lastRepairAt: now.addingTimeInterval(
                -VoiceMappingHealthPolicy.repairCooldown + 1
            ),
            now: now
        ) == .deferCooldown)
        #expect(VoiceMappingHealthPolicy.repairDisposition(
            isStreaming: false,
            isVoiceKeyHeld: false,
            lastRepairAt: now.addingTimeInterval(
                -VoiceMappingHealthPolicy.repairCooldown
            ),
            now: now
        ) == .proceed)
        #expect(VoiceMappingHealthPolicy.repairDisposition(
            isStreaming: false,
            isVoiceKeyHeld: false,
            lastRepairAt: nil,
            now: now
        ) == .proceed)
    }

    @Test func periodicCheckIntervalStaysShortEnoughToBoundTheFailureWindow() {
        #expect(VoiceMappingHealthPolicy.checkInterval > 0)
        #expect(VoiceMappingHealthPolicy.checkInterval <= 30)
        #expect(VoiceMappingHealthPolicy.repairCooldown >= VoiceMappingHealthPolicy.checkInterval)
    }

    // MARK: - 只读核对

    @Test func verifyReadsEveryMatchedServiceWithoutWriting() {
        let fn = RemoteVoiceFunctionMappingPolicy.remoteVoiceKey
        let first = HealthMappingServiceBox(registryID: 1, mappings: [fn])
        let second = HealthMappingServiceBox(registryID: 2, mappings: [fn])
        let mapper = RemoteVoiceFunctionMapper { [first.service, second.service] }

        let healthy = mapper.verify(expectedNeutralized: false)
        #expect(healthy.hasServices)
        #expect(healthy.isHealthy)
        #expect(healthy.serviceCount == 2)
        #expect(healthy.verifiedCount == 2)
        #expect(first.writeCount == 0)
        #expect(second.writeCount == 0)
    }

    @Test func verifyDetectsNeutralizedMappingThatDropsTheMicKey() {
        let fn = RemoteVoiceFunctionMappingPolicy.remoteVoiceKey
        let neutral = RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey
        let healthyService = HealthMappingServiceBox(registryID: 1, mappings: [fn])
        let neutralizedService = HealthMappingServiceBox(registryID: 2, mappings: [neutral])
        let mapper = RemoteVoiceFunctionMapper {
            [healthyService.service, neutralizedService.service]
        }

        let fnExpected = mapper.verify(expectedNeutralized: false)
        #expect(fnExpected.serviceCount == 2)
        #expect(fnExpected.verifiedCount == 1)
        #expect(fnExpected.mismatchedCount == 1)
        #expect(!fnExpected.isHealthy)

        let neutralExpected = mapper.verify(expectedNeutralized: true)
        #expect(neutralExpected.verifiedCount == 1)
        #expect(neutralExpected.mismatchedCount == 1)
        #expect(!neutralExpected.isHealthy)
        #expect(healthyService.writeCount == 0)
        #expect(neutralizedService.writeCount == 0)
    }

    @Test func verifyTreatsMissingVoiceEntryAsMismatch() {
        let unrelated = HIDUsageMapping(
            source: 0x0000_0007_0000_0035,
            destination: 0
        )
        let service = HealthMappingServiceBox(registryID: 1, mappings: [unrelated])
        let mapper = RemoteVoiceFunctionMapper { [service.service] }

        let verification = mapper.verify(expectedNeutralized: false)
        #expect(verification.hasServices)
        #expect(verification.verifiedCount == 0)
        #expect(!verification.isHealthy)
    }

    @Test func verifyReportsNoServiceWhenRemotesAreAbsent() {
        let mapper = RemoteVoiceFunctionMapper { [] }

        let verification = mapper.verify(expectedNeutralized: false)
        #expect(!verification.hasServices)
        #expect(!verification.isHealthy)
        #expect(verification.mismatchedCount == 0)
    }

    @Test func verifyAgreesWithApplyForBothModes() {
        let fn = RemoteVoiceFunctionMappingPolicy.remoteVoiceKey
        let neutral = RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey

        let neutralized = HealthMappingServiceBox(
            registryID: 1,
            mappings: [HIDUsageMapping(source: fn.source, destination: 0)]
        )
        let neutralMapper = RemoteVoiceFunctionMapper { [neutralized.service] }
        #expect(neutralMapper.verify(expectedNeutralized: true).isHealthy)

        let applied = HealthMappingServiceBox(
            registryID: 2,
            mappings: [HIDUsageMapping(source: fn.source, destination: 0)]
        )
        let fnMapper = RemoteVoiceFunctionMapper { [applied.service] }
        #expect(fnMapper.verify(expectedNeutralized: false).isHealthy == false)
        #expect(fnMapper.apply(neutralizeVoiceKey: false))
        #expect(fnMapper.verify(expectedNeutralized: false).isHealthy)
        #expect(applied.mappings.contains(fn))
        #expect(!applied.mappings.contains(neutral))
    }

    // MARK: - 写入者隔离

    @Test func hardwareMappingWritesRequireExplicitAuthorization() {
        HardwareMappingWriteAuthorization.resetForTesting()
        #expect(!HardwareMappingWriteAuthorization.isAuthorized)

        HardwareMappingWriteAuthorization.authorize()
        #expect(HardwareMappingWriteAuthorization.isAuthorized)

        HardwareMappingWriteAuthorization.resetForTesting()
        #expect(!HardwareMappingWriteAuthorization.isAuthorized)
    }

    // MARK: - 接线

    @Test func bridgeModelSelfHealsTheVoiceMappingPeriodically() throws {
        let source = try BridgeAppModelSource.load()
        let start = try #require(source.range(of: "func startIfNeeded()"))
        let startEnd = try #require(source.range(
            of: "refreshRemoteDeviceNames(reason: .startup)",
            range: start.upperBound..<source.endIndex
        ))
        let startSource = source[start.lowerBound..<startEnd.lowerBound]
        #expect(startSource.contains("startVoiceMappingHealthMonitoring()"))
        #expect(startSource.contains("checkVoiceMappingHealth(trigger: \"startup\")"))

        #expect(source.contains("voiceFunctionMapper.verify("))
        #expect(source.contains(
            "applyVoiceFunctionMapping(neutralizeVoiceKey: expectedNeutralize)"
        ))
        #expect(source.contains("stopVoiceMappingHealthMonitoring()"))
        #expect(source.contains(
            "VoiceMappingHealthPolicy.repairDisposition("
        ))
        #expect(source.contains("VOICE FN MAPPING health phase=repair result="))
    }

    @Test func onlyTheLockOwningProcessMayWriteHardwareMappings() throws {
        let model = try BridgeAppModelSource.load()
        let applyStart = try #require(model.range(of: "func applyHIDSettings("))
        let applyEnd = try #require(model.range(
            of: "private func startHIDMonitors",
            range: applyStart.upperBound..<model.endIndex
        ))
        let applySource = model[applyStart.lowerBound..<applyEnd.lowerBound]
        #expect(applySource.contains("guard canWriteHardwareMappings else {"))

        let wakeStart = try #require(model.range(
            of: "private func applyVoiceFunctionMappingAfterWake()"
        ))
        let wakeEnd = try #require(model.range(
            of: "private func cancelVoiceFunctionMappingWakeRecovery",
            range: wakeStart.upperBound..<model.endIndex
        ))
        let wakeSource = model[wakeStart.lowerBound..<wakeEnd.lowerBound]
        #expect(wakeSource.contains("guard canWriteHardwareMappings else {"))

        let app = try BridgeAppModelSource.load(
            relativePath: "Sources/RemoteMic/RemoteMicApp.swift"
        )
        let acquired = try #require(app.range(of: "case let .acquired(lock):"))
        let acquiredEnd = try #require(app.range(
            of: "case .alreadyLocked:",
            range: acquired.upperBound..<app.endIndex
        ))
        let acquiredSource = app[acquired.lowerBound..<acquiredEnd.lowerBound]
        #expect(acquiredSource.contains(
            "HardwareMappingWriteAuthorization.authorize()"
        ))
    }

    @Test func secondaryProcessesSkipRestoreOnStop() throws {
        let model = try BridgeAppModelSource.load()
        let stopStart = try #require(model.range(of: "func stop()"))
        let stopEnd = try #require(model.range(
            of: "if let terminationObserver",
            range: stopStart.upperBound..<model.endIndex
        ))
        let stopSource = model[stopStart.lowerBound..<stopEnd.lowerBound]
        #expect(stopSource.contains("if canWriteHardwareMappings {"))
        #expect(stopSource.contains("voiceFunctionMapper.restore()"))
    }
}

private enum BridgeAppModelSource {
    static func load(relativePath: String = "Sources/RemoteMic/BridgeAppModel.swift") throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(
            contentsOf: root.appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }
}

private final class HealthMappingServiceBox {
    let registryID: UInt64?
    var mappings: [HIDUsageMapping]
    var writeCount = 0

    init(registryID: UInt64?, mappings: [HIDUsageMapping]) {
        self.registryID = registryID
        self.mappings = mappings
    }

    lazy var service = RemoteVoiceMappingService(
        registryID: registryID,
        readMappings: { [unowned self] in mappings },
        setMappings: { [unowned self] updated in
            writeCount += 1
            mappings = updated
            return true
        }
    )
}
