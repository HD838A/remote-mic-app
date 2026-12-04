import Foundation
import Testing
@testable import RemoteMic

@Suite("Voice mapping runtime health policy")
struct VoiceMappingHealthPolicyTests {
    @Test func expectedNeutralizeMatchesTheAppliedMappingModes() {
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

    /// 语音进行中设备可能被再次激活（软件触发模式在语音开始时重建设备监视）。
    /// 这段时间内不得写语音映射，否则可能打断已按住的键。
    @Test func deviceActivationDoesNotWriteTheVoiceMappingWhileVoiceIsActive() throws {
        func isActive(
            isStreaming: Bool = false,
            bluetoothVoiceActive: Bool = false,
            isVoiceKeyHeld: Bool = false,
            isVoiceUsageActive: Bool = false,
            voiceStartRequestedAt: Date? = nil,
            now: Date = Date(timeIntervalSince1970: 1_000)
        ) -> Bool {
            VoiceMappingHealthPolicy.voiceKeyIsActive(
                isStreaming: isStreaming,
                bluetoothVoiceActive: bluetoothVoiceActive,
                isVoiceKeyHeld: isVoiceKeyHeld,
                isVoiceUsageActive: isVoiceUsageActive,
                voiceStartRequestedAt: voiceStartRequestedAt,
                now: now
            )
        }

        #expect(!isActive())
        #expect(isActive(isStreaming: true))
        #expect(isActive(bluetoothVoiceActive: true))
        #expect(isActive(isVoiceKeyHeld: true))
        #expect(isActive(isVoiceUsageActive: true))

        // 语音开始会触发设备重新接管，接管在请求后异步完成。
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(isActive(
            voiceStartRequestedAt: now.addingTimeInterval(-1),
            now: now
        ))
        #expect(!isActive(
            voiceStartRequestedAt: now.addingTimeInterval(-VoiceMappingHealthPolicy.voiceStartActivationWindow),
            now: now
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
        // 设备激活时先写语音映射，再写普通键映射；语音进行中只写普通键映射。
        #expect(closure.contains("VoiceMappingHealthPolicy.voiceKeyIsActive("))
        #expect(closure.contains("voiceStartRequestedAt: self.voiceStartRequestedAt"))
        #expect(closure.contains("self.voiceFunctionMapper.apply("))
        #expect(closure.contains("return self.remoteNativeKeyMapper.prepare()"))
        // 语音开始触发设备重新接管前，先记下请求时间。
        #expect(source.contains("voiceStartRequestedAt = Date()"))
    }
}
