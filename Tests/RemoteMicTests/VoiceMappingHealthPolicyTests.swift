import Foundation
import Testing
@testable import RemoteMic

@Suite("Voice mapping runtime health policy")
struct VoiceMappingHealthPolicyTests {
    @Test func unrelatedModesRetainExistingReplayBehavior() {
        #expect(XiaomiFnRoute.atPress(
            automatic: false, current: "target", target: "target",
            neutralized: true, nativeVerified: false
        ) == nil)
        #expect(XiaomiFnRoute.atPress(
            automatic: false, current: "target", target: "target",
            neutralized: false, nativeVerified: true
        ) == nil)
        #expect(XiaomiFnRoute.forceSoftwareOnReplay(route: nil, released: true, tap: false))
        #expect(!XiaomiFnRoute.forceSoftwareOnReplay(route: nil, released: true, tap: true))
        #expect(!XiaomiFnRoute.forceSoftwareOnReplay(route: nil, released: false, tap: false))
    }

    @Test func onlyKnownStableTargetCanUseNativeFn() {
        #expect(XiaomiFnRoute.preferred(current: "target", target: "target") == .native)
        #expect(XiaomiFnRoute.preferred(current: "other", target: "target") == .software)
        #expect(XiaomiFnRoute.preferred(current: nil, target: nil) == .software)
        #expect(XiaomiFnRoute.preferred(current: "", target: "") == .software)
        #expect(XiaomiFnRoute.preferred(current: nil, target: "target") == .software)
        #expect(XiaomiFnRoute.atPress(
            automatic: true, current: "target", target: "target",
            neutralized: false, nativeVerified: true
        ) == .native)
        #expect(XiaomiFnRoute.atPress(
            automatic: true, current: "target", target: "target",
            neutralized: false, nativeVerified: false
        ) == .unconfirmed)
        #expect(XiaomiFnRoute.atPress(
            automatic: true, current: "other", target: "target",
            neutralized: false, nativeVerified: true
        ) == .unconfirmed)
        #expect(XiaomiFnRoute.atPress(
            automatic: true, current: "target", target: "target",
            neutralized: true, nativeVerified: false
        ) == .software)
        #expect(XiaomiFnRoute.atPress(
            automatic: true, current: nil, target: "target",
            neutralized: false, nativeVerified: true
        ) == .unconfirmed)
    }

    @Test func switchThenRapidFollowUpKeepsOneRouteUntilRestore() {
        var route = XiaomiFnRoute.software
        var writes = [XiaomiFnRoute]()
        func refresh(_ current: String, busy: Bool = false, accepted: Bool = true) {
            _ = route.reconcile(current: current, target: "target", busy: busy) {
                writes.append($0)
                return accepted
            }
        }
        refresh("target")
        refresh("target")
        #expect(route == .native)
        refresh("other", busy: true) // Fn held, ordinary key held or output draining
        #expect(writes == [.native])
        refresh("other")
        #expect(route == .software)
        refresh("target", busy: true) // our own input source change
        refresh("target", busy: true) // release window, then a second press
        refresh("other") // restore finished
        #expect(writes == [.native, .software])
        refresh("target", accepted: false)
        #expect(route == .software)
        refresh("target")
        #expect(route == .native)
        #expect(writes == [.native, .software, .native, .native])
    }

    @Test func wakeAndNativeMappingRecoveryAreNotCancelledByOrdinaryKeyHold() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let wakeStart = try #require(source.range(of: "private func scheduleVoiceFunctionMappingWakeRecovery("))
        let wakeEnd = try #require(source.range(
            of: "private func applyVoiceFunctionMappingAfterWake(",
            range: wakeStart.upperBound..<source.endIndex
        ))
        let wake = source[wakeStart.lowerBound..<wakeEnd.lowerBound]
        #expect(wake.contains("isVoiceUsageActive: self.isVoiceUsageActive"))
        #expect(!wake.contains("xiaomiMappingBusy"))

        let nativeStart = try #require(source.range(of: "private func scheduleNativeKeyMappingRepair("))
        let nativeEnd = try #require(source.range(
            of: "private func cancelNativeKeyMappingRepair(",
            range: nativeStart.upperBound..<source.endIndex
        ))
        let native = source[nativeStart.lowerBound..<nativeEnd.lowerBound]
        #expect(native.contains("isVoiceUsageActive: self.isVoiceUsageActive"))
        #expect(!native.contains("xiaomiMappingBusy"))
    }

    @Test func expectedNeutralizeMatchesTheAppliedMappingModes() {
        #expect(VoiceMappingHealthPolicy.expectedNeutralize(
            voiceKeyMode: .function,
            fnTapModeEnabled: false,
            softwareFnHoldEnabled: true
        ))
        #expect(!VoiceMappingHealthPolicy.expectedNeutralize(
            voiceKeyMode: .function,
            fnTapModeEnabled: false,
            softwareFnHoldEnabled: false
        ))
        #expect(!VoiceMappingHealthPolicy.expectedNeutralize(
            voiceKeyMode: .function,
            fnTapModeEnabled: false
        ))
        #expect(VoiceMappingHealthPolicy.expectedNeutralize(
            voiceKeyMode: .function,
            fnTapModeEnabled: true
        ))
        #expect(VoiceMappingHealthPolicy.expectedNeutralize(
            voiceKeyMode: .leftCommand,
            fnTapModeEnabled: false
        ))
        #expect(VoiceMappingHealthPolicy.expectedNeutralize(
            voiceKeyMode: .rightOption,
            fnTapModeEnabled: false
        ))
    }

    @Test func repairWaitsForVoiceToFinishAndHonorsCooldown() {
        let now = Date()
        #expect(VoiceMappingHealthPolicy.repairDisposition(
            isStreaming: true,
            isVoiceUsageActive: false,
            lastRepairAt: nil,
            now: now
        ) == .deferVoiceActive)
        #expect(VoiceMappingHealthPolicy.repairDisposition(
            isStreaming: false,
            isVoiceUsageActive: true,
            lastRepairAt: nil,
            now: now
        ) == .deferVoiceActive)
        #expect(VoiceMappingHealthPolicy.repairDisposition(
            isStreaming: false,
            isVoiceUsageActive: false,
            lastRepairAt: now.addingTimeInterval(
                -VoiceMappingHealthPolicy.repairCooldown + 1
            ),
            now: now
        ) == .deferCooldown)
        #expect(VoiceMappingHealthPolicy.repairDisposition(
            isStreaming: false,
            isVoiceUsageActive: false,
            lastRepairAt: now.addingTimeInterval(-VoiceMappingHealthPolicy.repairCooldown),
            now: now
        ) == .proceed)
    }

    @Test func nativeMappingRetryPolicyIsFiniteAndBounded() {
        #expect(VoiceMappingHealthPolicy.nativeMappingRetryDelay(forAttempt: 0) == 0.5)
        #expect(VoiceMappingHealthPolicy.nativeMappingRetryDelay(forAttempt: 1) == 1.0)
        #expect(VoiceMappingHealthPolicy.nativeMappingRetryDelay(forAttempt: 2) == 2.0)
        #expect(VoiceMappingHealthPolicy.nativeMappingRetryDelay(forAttempt: 3) == nil)
    }

    /// 语音进行中设备可能被再次激活（软件触发模式在语音开始时重建设备监视）。
    /// 这段时间内不得写语音映射，否则可能打断已按住的键。
    @Test func deviceActivationDoesNotWriteTheVoiceMappingWhileVoiceIsActive() throws {
        #expect(!VoiceMappingHealthPolicy.voiceKeyIsActive(
            isStreaming: false,
            bluetoothVoiceActive: false,
            isVoiceKeyHeld: false,
            isVoiceUsageActive: false
        ))
        #expect(VoiceMappingHealthPolicy.voiceKeyIsActive(
            isStreaming: true,
            bluetoothVoiceActive: false,
            isVoiceKeyHeld: false,
            isVoiceUsageActive: false
        ))
        #expect(VoiceMappingHealthPolicy.voiceKeyIsActive(
            isStreaming: false,
            bluetoothVoiceActive: true,
            isVoiceKeyHeld: false,
            isVoiceUsageActive: false
        ))
        #expect(VoiceMappingHealthPolicy.voiceKeyIsActive(
            isStreaming: false,
            bluetoothVoiceActive: false,
            isVoiceKeyHeld: true,
            isVoiceUsageActive: false
        ))
        #expect(VoiceMappingHealthPolicy.voiceKeyIsActive(
            isStreaming: false,
            bluetoothVoiceActive: false,
            isVoiceKeyHeld: false,
            isVoiceUsageActive: true
        ))

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let closureStart = try #require(source.range(of: "prepareNativeKeys: { [weak self] in"))
        let closureEnd = try #require(source.range(of: "restoreNativeKeys:"))
        let closure = source[closureStart.lowerBound..<closureEnd.lowerBound]
        // 设备激活时先写语音映射，再写普通键映射；语音进行中只写普通键映射，
        // 且回读一致时不额外重写整表，避免打断已按住的键。
        #expect(closure.contains("let voiceActive = VoiceMappingHealthPolicy.voiceKeyIsActive("))
        #expect(closure.contains("if !voiceActive {"))
        #expect(closure.contains("self.voiceFunctionMapper.apply("))
        #expect(closure.contains("return self.remoteNativeKeyMapper.prepare("))
        #expect(closure.contains("rewriteMatchingMappings: !voiceActive"))

        let applyStart = try #require(source.range(of: "private func applyVoiceFunctionMapping("))
        let applyEnd = try #require(
            source.range(of: "private func updateVoiceKeyState(", range: applyStart.upperBound..<source.endIndex)
        )
        let applyBody = source[applyStart.lowerBound..<applyEnd.lowerBound]
        #expect(applyBody.contains("let voiceActive = VoiceMappingHealthPolicy.voiceKeyIsActive("))
        #expect(applyBody.contains("remoteNativeKeyMapper.prepare(rewriteMatchingMappings: !voiceActive)"))
    }

    /// 语音映射被重置后，唤醒恢复和语音健康修复只补回语音映射会让普通键原生中和
    /// 一直缺失，表现为语音正常但 OK 等键退回遥控器默认行为。
    @Test func mappingRecoveryAlsoRestoresOrdinaryKeyNeutralization() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )

        let wakeStart = try #require(source.range(of: "private func applyVoiceFunctionMappingAfterWake()"))
        let wakeEnd = try #require(
            source.range(of: "private var isVoiceUsageActive", range: wakeStart.upperBound..<source.endIndex)
        )
        let wakeBody = source[wakeStart.lowerBound..<wakeEnd.lowerBound]
        let wakeApply = try #require(wakeBody.range(of: "voiceFunctionMapper.apply("))
        let wakeNative = try #require(wakeBody.range(of: "reapplyNativeKeyMappings()"))
        #expect(wakeBody.contains("if settings.customMappingEnabled"))
        #expect(wakeApply.lowerBound < wakeNative.lowerBound)
        #expect(wakeBody.contains("cancelNativeKeyMappingRepair(reason: \"verified\")"))

        let repairStart = try #require(source.range(of: "private func performVoiceMappingRepair()"))
        let repairEnd = try #require(
            source.range(of: "private func cancelVoiceMappingRepair", range: repairStart.upperBound..<source.endIndex)
        )
        let repairBody = source[repairStart.lowerBound..<repairEnd.lowerBound]
        let repairApply = try #require(repairBody.range(of: "voiceFunctionMapper.apply("))
        let repairNative = try #require(repairBody.range(of: "reapplyNativeKeyMappings()"))
        #expect(repairBody.contains("if settings.customMappingEnabled"))
        #expect(repairApply.lowerBound < repairNative.lowerBound)
        #expect(repairBody.contains("reapplyNativeKeyMappings()"))
        #expect(repairBody.contains("scheduleNativeKeyMappingRepair()"))

        #expect(source.contains("reapplyNativeKeyMappings()"))
        #expect(source.contains("monitor.prepareNativeKeyMapping(notifyOnFailure: false) && result"))
        #expect(!source.contains("monitor.prepareNativeKeyMapping() && result"))
        #expect(source.contains("guard !monitors.isEmpty else { return !settings.customMappingEnabled }"))
        #expect(source.contains("guard nativeMappingRepairWorkItem == nil else { return }"))
        #expect(source.contains("HID NATIVE MAPPING recovery phase=exhausted attempts=\\(attempts)"))
    }
}
