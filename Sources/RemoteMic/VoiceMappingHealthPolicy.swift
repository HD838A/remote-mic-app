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

    /// Retry ordinary HID mapping writes when the service is temporarily absent.
    static let nativeMappingRetryDelays: [TimeInterval] = [0.5, 1.0, 2.0]

    static func nativeMappingRetryDelay(forAttempt attempt: Int) -> TimeInterval? {
        guard nativeMappingRetryDelays.indices.contains(attempt) else { return nil }
        return nativeMappingRetryDelays[attempt]
    }

    /// Fn long-press uses the physical F5→Fn mapping unless Fn tap or the
    /// automatic input-source switch needs software Fn hold. Fn tap, automatic
    /// Fn hold, and modifier modes neutralize the physical key and inject the
    /// trigger in software after the input source is ready.
    static func expectedNeutralize(
        voiceKeyMode: VoiceKeyMode,
        fnTapModeEnabled: Bool,
        softwareFnHoldEnabled: Bool = false
    ) -> Bool {
        voiceKeyMode != .function || fnTapModeEnabled || softwareFnHoldEnabled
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
    static func voiceKeyIsActive(
        isStreaming: Bool,
        bluetoothVoiceActive: Bool,
        isVoiceKeyHeld: Bool,
        isVoiceUsageActive: Bool
    ) -> Bool {
        isStreaming || bluetoothVoiceActive || isVoiceKeyHeld || isVoiceUsageActive
    }
}
