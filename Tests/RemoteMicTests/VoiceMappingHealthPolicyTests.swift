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
            voiceKeyMode: .functionSoftware,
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
}
