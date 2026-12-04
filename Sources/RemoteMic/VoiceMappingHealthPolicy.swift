import Foundation

/// Runtime policy for repairing the shared Xiaomi voice-key mapping after an
/// external writer changes it.
enum VoiceMappingHealthPolicy {
    /// Wait for a short audio tail after the key is released before writing.
    static let repairDelay: TimeInterval = 0.5

    /// Do not write again too soon if the mapping is still wrong.
    static let repairCooldown: TimeInterval = 30

    /// Stop rescheduling if the voice stream or key stays active for too long.
    /// The next voice-key release starts a fresh check.
    static let maximumActiveDeferrals = 20

    /// Fn long-press uses the physical F5→Fn mapping. Fn tap and modifier
    /// modes neutralize the physical key and inject the trigger in software.
    static func expectedNeutralize(voiceKeyMode: VoiceKeyMode, fnTapModeEnabled: Bool) -> Bool {
        voiceKeyMode != .function || fnTapModeEnabled
    }

    enum RepairDisposition: Equatable {
        case proceed
        case deferVoiceActive
        case deferCooldown
    }

    static func repairDisposition(
        isStreaming: Bool,
        isVoiceUsageActive: Bool,
        lastRepairAt: Date?,
        now: Date
    ) -> RepairDisposition {
        if isStreaming || isVoiceUsageActive {
            return .deferVoiceActive
        }
        if let lastRepairAt, now.timeIntervalSince(lastRepairAt) < repairCooldown {
            return .deferCooldown
        }
        return .proceed
    }

    /// A device can be activated again while the voice key is held. A software
    /// trigger mode re-applies the HID settings at voice start, and that rebuilds
    /// the HID monitors. A mapping write in that window can interrupt the held key.
    /// The device activation completes asynchronously, so the window starts at the
    /// voice start request and lasts `voiceStartActivationWindow`.
    static let voiceStartActivationWindow: TimeInterval = 2

    static func voiceKeyIsActive(
        isStreaming: Bool,
        bluetoothVoiceActive: Bool,
        isVoiceKeyHeld: Bool,
        isVoiceUsageActive: Bool,
        voiceStartRequestedAt: Date?,
        now: Date
    ) -> Bool {
        if isStreaming || bluetoothVoiceActive || isVoiceKeyHeld || isVoiceUsageActive {
            return true
        }
        guard let voiceStartRequestedAt else { return false }
        return now.timeIntervalSince(voiceStartRequestedAt) < voiceStartActivationWindow
    }
}
