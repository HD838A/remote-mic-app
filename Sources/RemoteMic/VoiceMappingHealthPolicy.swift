import Foundation

/// The HID mapping must be in place *before* F5 goes down. Do not infer the
/// route for a key already in flight from a later input-source notification.
enum XiaomiFnRoute: String {
    case native, software, unconfirmed

    static func preferred(current: String?, target: String?) -> Self {
        guard let target, !target.isEmpty, current == target else { return .software }
        return .native
    }

    // Capture the installed mapping, not the source we want to switch to.
    // A queued, already released native press must not be injected a second time.
    // A non-neutralized flag alone does not prove F5 -> Fn is installed: native
    // also requires a healthy read-only verification and the stable target to be
    // the current input source. Unconfirmed presses must be rejected and repaired.
    static func atPress(
        automatic: Bool,
        current: String?,
        target: String?,
        neutralized: Bool,
        nativeVerified: Bool
    ) -> Self? {
        guard automatic else { return nil }
        if neutralized { return .software }
        guard nativeVerified, preferred(current: current, target: target) == .native else {
            return .unconfirmed
        }
        return .native
    }

    static func forceSoftwareOnReplay(route: Self?, released: Bool, tap: Bool) -> Bool {
        released && route == nil && !tap
    }

    static func needsSoftwareHold(route: Self?, streaming: Bool, latch: VoiceFunctionKeyLatch) -> Bool {
        streaming ? route == .software : latch.contains(.bluetooth)
    }

    mutating func reconcile(
        current: @autoclosure () -> String?, target: String?, busy: Bool,
        install: (Self) -> Bool
    ) -> Bool {
        guard !busy else { return false }
        let next = Self.preferred(current: current(), target: target)
        guard next != self else { return true }
        guard install(next) else { return false }
        self = next
        return true
    }
}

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
