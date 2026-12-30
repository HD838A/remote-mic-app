import Foundation

public enum RemoteButton: String, CaseIterable, Codable, Identifiable, Sendable {
    case power
    case up
    case left
    case ok
    case right
    case down
    case back
    case volumeUp = "volume_up"
    case home
    case volumeDown = "volume_down"
    case menu
    case tv

    public var id: String { rawValue }
}

public enum RemoteButtonPhase: String, Codable, Sendable {
    case press
    case release
}

public enum PhonePointerButton: String, Equatable, Sendable {
    case left
}

public enum PhonePointerPhase: String, Equatable, Sendable {
    case press
    case release
}

public enum PhoneTrackpadSwipeDirection: String, Equatable, Sendable {
    case up
    case down
    case left
    case right
}

public enum PhonePointerEvent: Equatable, Sendable {
    case move(dx: Double, dy: Double)
    case button(PhonePointerButton, PhonePointerPhase)
    case scroll(dx: Double, dy: Double)
    case swipe(fingers: Int, direction: PhoneTrackpadSwipeDirection)
}

public enum PhonePointerEventResult: Equatable, Sendable {
    case applied
    case permissionDenied
    case unavailable
}

public enum RemoteVoiceStartResult: Equatable, Sendable {
    case started
    case busy
    case unavailable
    case membershipRequired
}

public enum PhoneContentTransferDirection: String, Equatable, Sendable {
    case sending
    case receiving
}

public enum PhoneContentTransferPhase: String, Equatable, Sendable {
    case unavailable
    case ready
    case preparing
    case sending
    case receiving
    case finishing
    case resumable
    case succeeded
    case failed
}

public enum PhoneContentTransferFailureReason: String, Equatable, Sendable {
    case phoneNotReady
    case foregroundRequired
    case connectionLost
    case storageFull
    case contentTooLarge
    case ioError
    case checksumMismatch
    case sourceChanged
    case cancelled
    case unsupported
    case busy
    case protocolError
    case timeout
    case receiptMissing
    case resumeUnavailable
    case unauthorized
    case stale
    case conflict
    case clipboardWriteFailed
    case receiptWriteFailed
}

public struct PhoneContentTransferFailure: Equatable, Sendable {
    public let reason: PhoneContentTransferFailureReason
    public let savedFileCount: Int
    public let unsavedFileNames: [String]

    public init(
        reason: PhoneContentTransferFailureReason,
        savedFileCount: Int,
        unsavedFileNames: [String]
    ) {
        self.reason = reason
        self.savedFileCount = savedFileCount
        self.unsavedFileNames = unsavedFileNames
    }
}

public struct PhoneContentTransferResumption: Equatable, Sendable {
    public let transferId: String
    public let direction: PhoneContentTransferDirection
    public let fraction: Double?
    public let itemCount: Int
    public let expiresAt: Date
    public let canResume: Bool

    public init(
        transferId: String,
        direction: PhoneContentTransferDirection,
        fraction: Double?,
        itemCount: Int,
        expiresAt: Date,
        canResume: Bool
    ) {
        self.transferId = transferId
        self.direction = direction
        self.fraction = fraction.map { min(1, max(0, $0)) }
        self.itemCount = max(0, itemCount)
        self.expiresAt = expiresAt
        self.canResume = canResume
    }
}

public struct PhoneContentTransferSnapshot: Equatable, Sendable {
    public static let unavailable = PhoneContentTransferSnapshot(
        phase: .unavailable,
        direction: nil,
        fraction: nil,
        itemCount: 0,
        isTextOnly: false,
        failure: nil,
        isPhoneReady: false,
        resumption: nil
    )

    public let phase: PhoneContentTransferPhase
    public let direction: PhoneContentTransferDirection?
    public let fraction: Double?
    public let itemCount: Int
    public let isTextOnly: Bool
    public let failure: PhoneContentTransferFailure?
    public let isPhoneReady: Bool
    public let resumption: PhoneContentTransferResumption?

    public init(
        phase: PhoneContentTransferPhase,
        direction: PhoneContentTransferDirection?,
        fraction: Double?,
        itemCount: Int,
        isTextOnly: Bool,
        failure: PhoneContentTransferFailure?,
        isPhoneReady: Bool = false,
        resumption: PhoneContentTransferResumption? = nil
    ) {
        self.phase = phase
        self.direction = direction
        self.fraction = fraction.map { min(1, max(0, $0)) }
        self.itemCount = max(0, itemCount)
        self.isTextOnly = isTextOnly
        self.failure = failure
        self.isPhoneReady = isPhoneReady
        self.resumption = resumption
    }

    public var canStartSending: Bool {
        guard isPhoneReady else { return false }
        switch phase {
        case .ready, .succeeded, .failed:
            return true
        case .unavailable, .preparing, .sending, .receiving, .finishing, .resumable:
            return false
        }
    }

    public var isTransferActive: Bool {
        switch phase {
        case .preparing, .sending, .receiving, .finishing:
            return true
        case .unavailable, .ready, .resumable, .succeeded, .failed:
            return false
        }
    }

    public var isCancellable: Bool {
        switch phase {
        case .preparing, .sending, .receiving:
            return true
        case .unavailable, .ready, .finishing, .resumable, .succeeded, .failed:
            return false
        }
    }
}

public struct PhoneRemoteInvitation: Equatable, Sendable {
    public let listenerID: String
    public let invitationID: String
    public let token: String
    public let hosts: [String]
    public let port: UInt16
    public let expiresAt: Date

    public init(
        listenerID: String,
        invitationID: String,
        token: String,
        hosts: [String],
        port: UInt16,
        expiresAt: Date
    ) {
        self.listenerID = listenerID
        self.invitationID = invitationID
        self.token = token
        self.hosts = hosts
        self.port = port
        self.expiresAt = expiresAt
    }

    public var url: URL? { nil }
}

public final class PhoneRemoteServer: @unchecked Sendable {
    public typealias ApprovalHandler =
        (String, String, String?, @escaping (Bool) -> Void) -> Void
    public typealias LogHandler = @Sendable (String) -> Void

    public var onApprovalRequested: ApprovalHandler?
    public var onApprovalCancelled: (() -> Void)?
    public var isIdentityTrusted: ((String) -> Bool)?
    public var onCommand: ((RemoteButton, @escaping (Bool) -> Void) -> Void)?
    public var onButtonEvent:
        ((RemoteButton, RemoteButtonPhase, @escaping (Bool) -> Void) -> Void)?
    public var onButtonEventsReset: (() -> Void)?
    public var onPointerEvent: ((PhonePointerEvent) -> PhonePointerEventResult)?
    public var onPointerReleaseAll: (() -> Void)?
    public var onVoiceStart: ((@escaping (Bool) -> Void) -> Void)?
    public var onVoiceStartResult:
        ((@escaping (RemoteVoiceStartResult) -> Void) -> Void)?
    public var onVoiceStop: (() -> Void)?
    public var onAudio: (([Int16]) -> Void)?
    public var onConnectionStateChange: ((Bool) -> Void)?
    public var onInvitationChange: ((PhoneRemoteInvitation?) -> Void)?
    public var onContentTransferStateChange: ((PhoneContentTransferSnapshot) -> Void)?

    private let logger: LogHandler

    public init(
        logger: @escaping LogHandler = { _ in },
        serverIdentityKeyProvider _: (() -> Data?)? = nil
    ) {
        self.logger = logger
    }

    public func start() {
        logger("PHONE REMOTE unavailable_public_build")
        onConnectionStateChange?(false)
        onInvitationChange?(nil)
    }

    public func stop() {
        onButtonEventsReset?()
        onPointerReleaseAll?()
        onConnectionStateChange?(false)
        onInvitationChange?(nil)
    }

    public func updateButtonTitles(_: [String: String]) {}

    public func notifyVoiceEnded(detail _: String = "") {}

    public func configureContentTransfer(saveDirectory _: URL? = nil) {
        onContentTransferStateChange?(.unavailable)
    }

    public func sendContentFiles(_: [URL]) {
        onContentTransferStateChange?(
            PhoneContentTransferSnapshot(
                phase: .failed,
                direction: .sending,
                fraction: nil,
                itemCount: 0,
                isTextOnly: false,
                failure: PhoneContentTransferFailure(
                    reason: .unsupported,
                    savedFileCount: 0,
                    unsavedFileNames: []
                )
            )
        )
    }

    public func sendContentClipboard(_: String) {
        onContentTransferStateChange?(
            PhoneContentTransferSnapshot(
                phase: .failed,
                direction: .sending,
                fraction: nil,
                itemCount: 1,
                isTextOnly: true,
                failure: PhoneContentTransferFailure(
                    reason: .unsupported,
                    savedFileCount: 0,
                    unsavedFileNames: []
                )
            )
        )
    }

    public func cancelContentTransfer() {}

    public func resumeContentTransfer() {}

    public func discardContentTransferResume() {}
}

public final class WatchBluetoothRemoteServer: @unchecked Sendable {
    public typealias ApprovalHandler =
        (String, String, String?, @escaping (Bool) -> Void) -> Void
    public typealias LogHandler = @Sendable (String) -> Void

    public var onApprovalRequested: ApprovalHandler?
    public var onApprovalCancelled: (() -> Void)?
    public var isIdentityTrusted: ((String) -> Bool)?
    public var onCommand: ((RemoteButton, @escaping (Bool) -> Void) -> Void)?
    public var onButtonEvent:
        ((RemoteButton, RemoteButtonPhase, @escaping (Bool) -> Void) -> Void)?
    public var onButtonEventsReset: (() -> Void)?
    public var onVoiceStart: ((@escaping (Bool) -> Void) -> Void)?
    public var onVoiceStartResult:
        ((@escaping (RemoteVoiceStartResult) -> Void) -> Void)?
    public var onVoiceStop: (() -> Void)?
    public var onAudio: (([Int16]) -> Void)?
    public var onConnectionStateChange: ((Bool) -> Void)?

    private let logger: LogHandler

    public init(logger: @escaping LogHandler = { _ in }) {
        self.logger = logger
    }

    public func start() {
        logger("WATCH BLE unavailable_public_build")
        onConnectionStateChange?(false)
    }

    public func stop() {
        onButtonEventsReset?()
        onConnectionStateChange?(false)
    }

    public func updateButtonTitles(_: [String: String]) {}

    public func notifyVoiceEnded(detail _: String = "") {}
}

public struct WatchBluetoothAudioSignalMetrics: Equatable, Sendable {
    public private(set) var sampleCount = 0
    public private(set) var nonZeroSampleCount = 0
    public private(set) var peak = 0
    public private(set) var squaredSampleSum: UInt64 = 0

    public init() {}

    public var rms: Int {
        guard sampleCount > 0 else { return 0 }
        return Int(sqrt(Double(squaredSampleSum) / Double(sampleCount)))
    }

    public mutating func append(_ samples: [Int16]) {
        for sample in samples {
            let magnitude = abs(Int(sample))
            sampleCount += 1
            if sample != 0 { nonZeroSampleCount += 1 }
            peak = max(peak, magnitude)
            squaredSampleSum += UInt64(magnitude * magnitude)
        }
    }
}

public enum WebRemoteConfiguration {
    public static func relayURL(
        environment _: [String: String] = ProcessInfo.processInfo.environment,
        infoDictionary _: [String: Any] = Bundle.main.infoDictionary ?? [:]
    ) -> URL? {
        nil
    }
}

public enum WebRemoteSessionState: Equatable, Sendable {
    case disabled
    case unavailable
    case membershipRequired
    case connecting
    case waitingForPhone(joinURL: URL, pairingCode: String, expiresAt: Date?)
    case plusRequired(joinURL: URL, pairingCode: String, expiresAt: Date?)
    case awaitingApproval(joinURL: URL, pairingCode: String, deviceName: String)
    case connected(deviceName: String)
    case failed(String)

    public var isEnabled: Bool {
        switch self {
        case .disabled, .unavailable, .membershipRequired, .plusRequired, .failed:
            return false
        default:
            return true
        }
    }
}

public enum WebRemoteSessionAuthorization: Equatable, Sendable {
    case cloudflareV1(
        webSocketURL: URL,
        sessionID: String,
        creatorToken: String,
        joinURL: URL,
        pairingCode: String,
        expiresAt: Date?
    )
}

public final class WebRemoteRelayClient: @unchecked Sendable {
    public typealias ApprovalHandler = (String, String, @escaping (Bool) -> Void) -> Void

    public var onStateChange: ((WebRemoteSessionState) -> Void)?
    public var onApprovalRequested: ApprovalHandler?
    public var onApprovalCancelled: (() -> Void)?
    public var onCommand: ((RemoteButton, @escaping (Bool) -> Void) -> Void)?
    public var onButtonEvent:
        ((RemoteButton, RemoteButtonPhase, @escaping (Bool) -> Void) -> Void)?
    public var onButtonEventsReset: (() -> Void)?
    public var onVoiceStart: ((@escaping (Bool) -> Void) -> Void)?
    public var onVoiceStop: (() -> Void)?
    public var onAudio: (([Int16]) -> Void)?

    public init() {}

    public func start(
        authorization _: WebRemoteSessionAuthorization,
        macName _: String,
        appVersion _: String?,
        buttonTitles _: [String: String]
    ) {
        onStateChange?(.unavailable)
    }

    public func stop() {
        onButtonEventsReset?()
        onStateChange?(.disabled)
    }

    public func updateButtonTitles(_: [String: String]) {}

    public func notifyVoiceEnded(detail _: String = "") {}
}
