import Foundation

enum BackupMicrophoneStatus: Equatable {
    case off
    /// On demand, and no app is recording from the virtual microphone.
    case waiting
    case starting
    case live
    /// A remote voice session owns the virtual microphone.
    case remote
    case failed(MacMicrophoneFailure)

    var statusKey: String {
        switch self {
        case .off: return "audio.backup_microphone.status.off"
        case .waiting: return "audio.backup_microphone.status.waiting"
        case .starting: return "audio.backup_microphone.status.starting"
        case .live: return "audio.backup_microphone.status.live"
        case .remote: return "audio.backup_microphone.status.remote"
        case let .failed(failure): return "audio.mac_microphone.error.\(failure.rawValue)"
        }
    }
}

/// Decides when the backup microphone captures and when its audio may reach the
/// virtual microphone. A remote voice session always wins: it silences the
/// backup feed at once and the feed resumes when the remote is done.
struct BackupMicrophoneRouting: Equatable {
    /// Who claimed the current stretch of another app recording from the virtual microphone.
    enum Owner: Equatable {
        case none
        /// The remote was already speaking when the app started recording.
        /// The backup microphone stays off until the app stops recording.
        case remote
        case backup
    }

    struct Decision: Equatable {
        /// The backup microphone should be capturing.
        let capture: Bool
        /// Captured audio may be written to the virtual microphone.
        let feed: Bool
    }

    /// A consumer that pauses briefly is the same recording, not a new one.
    static let consumerReleaseDelay: TimeInterval = 0.5

    private(set) var owner: Owner = .none
    private var consumerInactiveSince: TimeInterval?

    mutating func update(
        mode: BackupMicrophoneMode,
        consumerActive: Bool,
        remoteBusy: Bool,
        now: TimeInterval
    ) -> Decision {
        switch mode {
        case .manual:
            owner = .none
            consumerInactiveSince = nil
            return Decision(capture: false, feed: false)
        case .alwaysOn:
            owner = .none
            consumerInactiveSince = nil
            return Decision(capture: true, feed: !remoteBusy)
        case .onDemand:
            if consumerActive {
                consumerInactiveSince = nil
                if owner == .none { owner = remoteBusy ? .remote : .backup }
            } else if owner != .none {
                let since = consumerInactiveSince ?? now
                consumerInactiveSince = since
                if now - since >= Self.consumerReleaseDelay {
                    owner = .none
                    consumerInactiveSince = nil
                }
            }
            let capture = owner == .backup
            return Decision(capture: capture, feed: capture && !remoteBusy)
        }
    }
}
