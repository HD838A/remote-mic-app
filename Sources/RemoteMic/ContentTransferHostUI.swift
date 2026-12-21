#if SAYALL_CONTENT_TRANSFER
import AppKit
import CryptoKit
import SayAllMacRemoteCore
import SwiftUI
import UserNotifications

extension PhoneContentTransferFailureReason {
    var localizationKey: String {
        switch self {
        case .phoneNotReady: return "content_transfer.failure.phone_not_ready"
        case .foregroundRequired: return "content_transfer.failure.foreground_required"
        case .connectionLost: return "content_transfer.failure.connection_lost"
        case .storageFull: return "content_transfer.failure.storage_full"
        case .contentTooLarge:
            return "content_transfer.failure.content_too_large"
        case .ioError: return "content_transfer.failure.io_error"
        case .checksumMismatch: return "content_transfer.failure.checksum_mismatch"
        case .sourceChanged: return "content_transfer.failure.source_changed"
        case .cancelled: return "content_transfer.failure.cancelled"
        case .unsupported: return "content_transfer.failure.unsupported"
        case .busy: return "content_transfer.failure.busy"
        case .protocolError: return "content_transfer.failure.protocol_error"
        case .timeout: return "content_transfer.failure.timeout"
        case .receiptMissing: return "content_transfer.failure.receipt_missing"
        case .resumeUnavailable:
            return "content_transfer.failure.resume_unavailable"
        case .unauthorized:
            return "content_transfer.failure.unauthorized"
        case .stale:
            return "content_transfer.failure.stale"
        case .conflict:
            return "content_transfer.failure.conflict"
        case .clipboardWriteFailed:
            return "content_transfer.failure.clipboard_write_failed"
        case .receiptWriteFailed:
            return "content_transfer.failure.receipt_write_failed"
        }
    }
}

enum ContentTransferFailureCopy {
    static func reason(
        _ failure: PhoneContentTransferFailure?,
        localization: LocalizationStore
    ) -> String {
        localization.text(
            failure?.reason.localizationKey
                ?? "content_transfer.failure.unknown"
        )
    }

    static func savedCount(
        _ failure: PhoneContentTransferFailure,
        isTextOnly: Bool,
        localization: LocalizationStore
    ) -> String {
        if isTextOnly {
            if failure.reason == .receiptWriteFailed {
                return localization.text(
                    "content_transfer.text_copied_receipt_failed"
                )
            }
            if failure.reason == .receiptMissing {
                return localization.text(
                    "content_transfer.text_delivery_failed"
                )
            }
            return localization.text("content_transfer.text_not_copied")
        }
        return failure.savedFileCount > 0
            ? String(
                format: localization.text("content_transfer.saved_count"),
                failure.savedFileCount
            )
            : localization.text("content_transfer.no_files_saved")
    }

    static func summary(
        _ failure: PhoneContentTransferFailure,
        isTextOnly: Bool,
        localization: LocalizationStore
    ) -> String {
        let reason = reason(failure, localization: localization)
        if isTextOnly {
            return String(
                format: localization.text("content_transfer.failure.summary_no_names"),
                reason
            )
        }
        guard !failure.unsavedFileNames.isEmpty else {
            return String(
                format: localization.text("content_transfer.failure.summary_no_names"),
                reason
            )
        }
        let names = failure.unsavedFileNames
            .prefix(2)
            .map(shortName)
            .joined(
                separator: localization.locale.identifier.hasPrefix("zh")
                    ? "、"
                    : ", "
            )
        let suffix = failure.unsavedFileNames.count > 2
            ? String(
                format: localization.text("content_transfer.unsaved_more"),
                failure.unsavedFileNames.count - 2
            )
            : ""
        return String(
            format: localization.text("content_transfer.failure.summary"),
            reason,
            names + suffix
        )
    }

    static func notificationBody(
        _ failure: PhoneContentTransferFailure,
        isTextOnly: Bool,
        localization: LocalizationStore
    ) -> String {
        let reason = reason(failure, localization: localization)
        if !isTextOnly {
            let saved = failure.savedFileCount
            let unsaved = failure.unsavedFileNames.count
            if unsaved > 0 {
                return String(
                    format: localization.text(
                        "content_transfer.notification.failure_files"
                    ),
                    reason,
                    saved,
                    unsaved
                )
            }
        }
        let reasonLine = String(
            format: localization.text(
                "content_transfer.failure.summary_no_names"
            ),
            reason
        )
        return [
            reasonLine,
            savedCount(
                failure,
                isTextOnly: isTextOnly,
                localization: localization
            ),
        ].joined(separator: "\n")
    }

    private static func shortName(_ name: String) -> String {
        let limit = 48
        guard name.count > limit else { return name }
        return String(name.prefix(limit - 1)) + "…"
    }
}

enum ContentTransferTone: Equatable {
    case neutral
    case active
    case paused
    case success
    case failure
}

enum ContentTransferPresentationSurface {
    case panel
    case hud
}

struct ContentTransferPresentation: Equatable {
    let phase: PhoneContentTransferPhase
    let direction: PhoneContentTransferDirection?
    let tone: ContentTransferTone
    let title: String
    let detail: String
    let sendTitle: String
    let sendDetail: String
    let fraction: Double?
    let retention: String?
    let isPaused: Bool
    let isFinishing: Bool
    let isHUDVisible: Bool
    let canSend: Bool
    let canStop: Bool
    let canResume: Bool
    let canDiscard: Bool
    let ringAccessibilityLabel: String
    var ringStyle: ContentTransferRingStyle {
        switch tone {
        case .paused:
            return .paused
        case .success:
            return .success
        case .failure:
            return .failure
        case .active:
            return isFinishing ? .finishing : .active
        case .neutral:
            return .active
        }
    }

    static func make(
        snapshot: PhoneContentTransferSnapshot,
        isPhoneConnected: Bool,
        localization: LocalizationStore,
        surface: ContentTransferPresentationSurface = .panel
    ) -> ContentTransferPresentation {
        let direction = snapshot.direction
        let resumption = snapshot.resumption
        let retention = resumption.map {
            retentionDateText($0.expiresAt, localization: localization)
        }
        let canResume = isPhoneConnected
            && snapshot.phase == .resumable
            && direction == .sending
            && resumption?.canResume == true
            && snapshot.isPhoneReady
        let canDiscard = snapshot.phase == .resumable
        let fraction = snapshot.phase == .resumable
            ? (resumption?.fraction ?? snapshot.fraction)
            : snapshot.fraction
        let sendTitle = localization.text("content_transfer.panel.send_title")
        let sendDetail: String
        if !isPhoneConnected {
            sendDetail = localization.text(
                "content_transfer.detail_not_connected"
            )
        } else if snapshot.isPhoneReady {
            sendDetail = localization.text("content_transfer.detail_ready")
        } else {
            sendDetail = localization.text(
                "content_transfer.panel.waiting_detail"
            )
        }

        let tone: ContentTransferTone
        let title: String
        let detail: String
        switch snapshot.phase {
        case .unavailable:
            tone = .neutral
            if isPhoneConnected {
                title = localization.text("content_transfer.panel.send_title")
                detail = localization.text(
                    "content_transfer.panel.waiting_detail"
                )
            } else {
                title = localization.text(
                    "content_transfer.panel.not_connected"
                )
                detail = localization.text(
                    "content_transfer.detail_not_connected"
                )
            }
        case .ready:
            tone = .neutral
            title = localization.text("content_transfer.panel.send_title")
            detail = localization.text("content_transfer.detail_ready")
        case .preparing:
            tone = .active
            title = localization.text(
                direction == .receiving
                    ? "content_transfer.panel.preparing_receive_title"
                    : "content_transfer.panel.preparing_send_title"
            )
            detail = localization.text(
                direction == .receiving
                    ? "content_transfer.panel.preparing_receive_detail"
                    : "content_transfer.panel.preparing_send_detail"
            )
        case .sending:
            tone = .active
            title = localization.text(
                snapshot.isTextOnly
                    ? "content_transfer.panel.sending_text_title"
                    : "content_transfer.panel.sending_title"
            )
            detail = localization.text(
                snapshot.isTextOnly
                    ? "content_transfer.panel.sending_text_detail"
                    : "content_transfer.panel.sending_detail"
            )
        case .receiving:
            tone = .active
            title = localization.text(
                snapshot.isTextOnly
                    ? "content_transfer.panel.receiving_text_title"
                    : "content_transfer.panel.receiving_title"
            )
            detail = localization.text(
                snapshot.isTextOnly
                    ? "content_transfer.panel.receiving_text_detail"
                    : "content_transfer.panel.receiving_detail"
            )
        case .finishing:
            tone = .active
            title = localization.text(
                direction == .receiving
                    ? "content_transfer.panel.finishing_receive_title"
                    : "content_transfer.panel.finishing_send_title"
            )
            detail = localization.text(
                direction == .receiving
                    ? "content_transfer.panel.finishing_receive_detail"
                    : "content_transfer.panel.finishing_send_detail"
            )
        case .resumable:
            tone = .paused
            if direction == .receiving {
                title = localization.text(
                    surface == .hud
                        ? "content_transfer.notification.resume_receive_title"
                        : "content_transfer.resume.title_receive"
                )
                if let retention {
                    detail = String(
                        format: localization.text(
                            surface == .hud
                                ? "content_transfer.notification.resume_receive_body"
                                : "content_transfer.resume.detail_receive"
                        ),
                        retention
                    )
                } else {
                    detail = localization.text(
                        surface == .hud
                            ? "content_transfer.notification.resume_receive_body_days"
                            : "content_transfer.resume.detail_receive_days"
                    )
                }
            } else {
                title = localization.text(
                    surface == .hud
                        ? "content_transfer.notification.resume_send_title"
                        : "content_transfer.resume.title_send"
                )
                if canResume {
                    if let retention {
                        detail = String(
                            format: localization.text(
                                surface == .hud
                                    ? "content_transfer.notification.resume_send_body"
                                    : "content_transfer.resume.detail_expiry"
                            ),
                            retention
                        )
                    } else {
                        detail = localization.text(
                            surface == .hud
                                ? "content_transfer.notification.resume_send_body_days"
                                : "content_transfer.resume.retention_days"
                        )
                    }
                } else {
                    detail = localization.text(
                        surface == .hud
                            ? "content_transfer.notification.resume_waiting_body"
                            : "content_transfer.resume.detail_waiting"
                    )
                }
            }
        case .succeeded:
            tone = .success
            if snapshot.isTextOnly {
                title = localization.text(
                    direction == .receiving
                        ? "content_transfer.panel.text_received_title"
                        : "content_transfer.panel.text_sent_title"
                )
                detail = localization.text(
                    direction == .receiving
                        ? "content_transfer.panel.text_received_detail"
                        : "content_transfer.panel.text_sent_detail"
                )
            } else {
                title = localization.text(
                    direction == .receiving
                        ? "content_transfer.panel.received_title"
                        : "content_transfer.panel.sent_title"
                )
                detail = localization.text(
                    direction == .receiving
                        ? "content_transfer.panel.received_detail"
                        : "content_transfer.panel.sent_detail"
                )
            }
        case .failed:
            tone = .failure
            if snapshot.failure?.reason == .cancelled {
                title = localization.text("content_transfer.status.stopped")
            } else {
                title = localization.text(
                    direction == .receiving
                        ? "content_transfer.status.receive_failed"
                        : "content_transfer.status.send_failed"
                )
            }
            detail = ContentTransferFailureCopy.reason(
                snapshot.failure,
                localization: localization
            )
        }

        let ringAccessibilityLabel: String
        if snapshot.phase == .resumable {
            ringAccessibilityLabel = localization.text(
                "content_transfer.hud.ring_paused"
            )
        } else if snapshot.phase == .finishing {
            ringAccessibilityLabel = localization.text(
                direction == .receiving
                    ? "content_transfer.hud.ring_finishing_receive"
                    : "content_transfer.hud.ring_finishing_send"
            )
        } else {
            ringAccessibilityLabel = localization.text(
                "content_transfer.hud.ring_active"
            )
        }

        return ContentTransferPresentation(
            phase: snapshot.phase,
            direction: direction,
            tone: tone,
            title: title,
            detail: detail,
            sendTitle: sendTitle,
            sendDetail: sendDetail,
            fraction: fraction,
            retention: retention,
            isPaused: snapshot.phase == .resumable,
            isFinishing: snapshot.phase == .finishing,
            isHUDVisible: snapshot.isTransferActive
                || snapshot.phase == .resumable,
            canSend: isPhoneConnected && snapshot.canStartSending,
            canStop: snapshot.isCancellable,
            canResume: canResume,
            canDiscard: canDiscard,
            ringAccessibilityLabel: ringAccessibilityLabel
        )
    }

    private static func retentionDateText(
        _ date: Date,
        localization: LocalizationStore
    ) -> String {
        var style = Date.FormatStyle()
            .month(.abbreviated)
            .day()
            .locale(localization.locale)
        style.timeZone = .current
        return date.formatted(style)
    }
}

enum ContentTransferRingStyle: Equatable {
    case active
    case paused
    case finishing
    case success
    case failure

    var color: Color {
        switch self {
        case .active, .finishing: return Color(red: 0.18, green: 0.43, blue: 0.84)
        case .paused: return Color(red: 0.72, green: 0.46, blue: 0.12)
        case .success: return .green
        case .failure: return .red
        }
    }

    var symbolName: String {
        switch self {
        case .active: return "arrow.left.arrow.right"
        case .paused: return "pause.fill"
        case .finishing: return "checkmark"
        case .success: return "checkmark"
        case .failure: return "exclamationmark"
        }
    }
}

struct ContentTransferRing: View {
    let fraction: Double?
    let style: ContentTransferRingStyle
    let size: CGFloat
    let accessibilityLabel: String

    var body: some View {
        Group {
            if style == .success || style == .failure {
                ZStack {
                    Circle().fill(style.color)
                    Image(systemName: style.symbolName)
                        .font(.system(size: size * 0.46, weight: .semibold))
                        .foregroundStyle(.white)
                }
            } else {
                let progress = CGFloat(
                    style == .finishing
                        ? 1
                        : min(1, max(0, fraction ?? 0))
                )
                let lineWidth = max(2.6, size * 0.1)
                ZStack {
                    Circle()
                        .stroke(style.color.opacity(0.16), lineWidth: lineWidth)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(
                            style.color,
                            style: StrokeStyle(
                                lineWidth: lineWidth,
                                lineCap: .round
                            )
                        )
                        .rotationEffect(.degrees(-90))
                    Image(systemName: style.symbolName)
                        .font(.system(size: size * 0.4, weight: .semibold))
                        .foregroundStyle(style.color)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(Text(accessibilityLabel))
    }
}

enum ContentTransferBadgeRenderer {
    static func image(
        phase: PhoneContentTransferPhase,
        fraction: Double?,
        size: CGFloat
    ) -> NSImage? {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        defer { image.unlockFocus() }

        let lineWidth = max(1.8, size * 0.13)
        let inset = lineWidth / 2 + size * 0.08
        let rect = NSRect(
            x: inset,
            y: inset,
            width: size - inset * 2,
            height: size - inset * 2
        )

        switch phase {
        case .succeeded:
            drawFilledSymbol(
                "checkmark",
                in: rect,
                background: .systemGreen,
                foreground: .white
            )
        case .failed:
            drawFilledSymbol(
                "exclamationmark",
                in: rect,
                background: .systemRed,
                foreground: .white
            )
        case .resumable:
            drawRing(
                in: rect,
                fraction: fraction ?? 0,
                color: .systemOrange,
                lineWidth: lineWidth
            )
            drawCenteredSymbol(
                "pause.fill",
                in: rect,
                color: .systemOrange,
                relativeSize: 0.34
            )
        case .preparing, .sending, .receiving:
            drawRing(
                in: rect,
                fraction: fraction ?? 0,
                color: .systemBlue,
                lineWidth: lineWidth
            )
            drawCenteredSymbol(
                "arrow.left.arrow.right",
                in: rect,
                color: .systemBlue,
                relativeSize: 0.34
            )
        case .finishing:
            drawRing(
                in: rect,
                fraction: 1,
                color: .systemBlue,
                lineWidth: lineWidth
            )
            drawCenteredSymbol(
                "checkmark",
                in: rect,
                color: .systemBlue,
                relativeSize: 0.4
            )
        case .unavailable, .ready:
            let path = NSBezierPath(ovalIn: rect)
            path.lineWidth = lineWidth
            NSColor.secondaryLabelColor.withAlphaComponent(0.32).setStroke()
            path.stroke()
        }
        return image
    }

    private static func drawRing(
        in rect: NSRect,
        fraction: Double,
        color: NSColor,
        lineWidth: CGFloat
    ) {
        let progress = min(1, max(0, fraction))
        let background = NSBezierPath(ovalIn: rect)
        color.withAlphaComponent(0.18).setStroke()
        background.lineWidth = lineWidth
        background.stroke()

        guard progress > 0 else { return }
        let progressPath = NSBezierPath()
        progressPath.appendArc(
            withCenter: NSPoint(x: rect.midX, y: rect.midY),
            radius: rect.width / 2,
            startAngle: 90,
            endAngle: 90 - progress * 360,
            clockwise: true
        )
        progressPath.lineWidth = lineWidth
        progressPath.lineCapStyle = .round
        color.setStroke()
        progressPath.stroke()
    }

    private static func drawFilledSymbol(
        _ symbolName: String,
        in rect: NSRect,
        background: NSColor,
        foreground: NSColor
    ) {
        let circle = NSBezierPath(ovalIn: rect)
        background.setFill()
        circle.fill()
        drawCenteredSymbol(
            symbolName,
            in: rect,
            color: foreground,
            relativeSize: 0.54
        )
    }

    private static func drawCenteredSymbol(
        _ symbolName: String,
        in rect: NSRect,
        color: NSColor,
        relativeSize: CGFloat
    ) {
        let configuration = NSImage.SymbolConfiguration(
            paletteColors: [color]
        )
        guard let symbol = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: nil
        )?.withSymbolConfiguration(configuration) else {
            return
        }
        let symbolSize = rect.width * relativeSize
        let symbolRect = NSRect(
            x: rect.midX - symbolSize / 2,
            y: rect.midY - symbolSize / 2,
            width: symbolSize,
            height: symbolSize
        )
        symbol.draw(
            in: symbolRect,
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
    }
}

final class ContentTransferNotificationController:
    NSObject,
    UNUserNotificationCenterDelegate,
    @unchecked Sendable
{
    private static let identifier = "sayall.content-transfer"
    private static let terminalCategoryIdentifier =
        "sayall.content-transfer.terminal"
    private static let resumableSendReadyCategoryIdentifier =
        "sayall.content-transfer.resumable.send.ready"
    private static let resumableSendWaitingCategoryIdentifier =
        "sayall.content-transfer.resumable.send.waiting"
    private static let resumableReceiveCategoryIdentifier =
        "sayall.content-transfer.resumable.receive"
    private static let receiveSuccessCategoryIdentifier =
        "sayall.content-transfer.receive-success"
    private static let openDetailsActionIdentifier =
        "sayall.content-transfer.open-details"
    private static let revealInFinderActionIdentifier =
        "sayall.content-transfer.reveal-in-finder"
    private static let resumeActionIdentifier =
        "sayall.content-transfer.resume"
    private static let discardActionIdentifier =
        "sayall.content-transfer.discard"

    private let center = UNUserNotificationCenter.current()
    private let lock = NSLock()
    private var authorizationPromptInFlight = false
    private var pendingAuthorizationCompletions: [(Bool) -> Void] = []
    private var authorizationState: AuthorizationState = .unknown
    private var authorizationGeneration: UInt64 = 0
    private var generation: UInt64 = 0
    private var latestPayload: Payload?
    private var lastDeliveredPayload: Payload?
    private var localizedCategoryLanguage: String?
    var onOpenDetails: (() -> Void)?
    var onRevealInFinder: (() -> Void)?
    var onResume: (() -> Void)?
    var onDiscard: (() -> Void)?

    private enum AuthorizationState {
        case unknown
        case checking
        case allowed
        case denied
    }

    struct Payload: Equatable {
        enum Category: Equatable {
            case terminal
            case receiveSuccess
            case resumableSendReady
            case resumableSendWaiting
            case resumableReceive

            var identifier: String {
                switch self {
                case .terminal:
                    return ContentTransferNotificationController
                        .terminalCategoryIdentifier
                case .receiveSuccess:
                    return ContentTransferNotificationController
                        .receiveSuccessCategoryIdentifier
                case .resumableSendReady:
                    return ContentTransferNotificationController
                        .resumableSendReadyCategoryIdentifier
                case .resumableSendWaiting:
                    return ContentTransferNotificationController
                        .resumableSendWaitingCategoryIdentifier
                case .resumableReceive:
                    return ContentTransferNotificationController
                        .resumableReceiveCategoryIdentifier
                }
            }
        }

        let signature: String
        let deliveryKey: String
        let title: String
        let body: String
        let category: Category
        let hasSound: Bool

        var deliveryFingerprint: String {
            deliveryKey
        }
    }

    override init() {
        super.init()
        center.delegate = self
        center.removeDeliveredNotifications(
            withIdentifiers: [Self.identifier]
        )
        center.removePendingNotificationRequests(
            withIdentifiers: [Self.identifier]
        )
    }

    func update(
        _ snapshot: PhoneContentTransferSnapshot,
        isPhoneConnected: Bool,
        localization: LocalizationStore
    ) {
        registerCategoryIfNeeded(localization: localization)
        guard let payload = Self.payload(
            for: snapshot,
            isPhoneConnected: isPhoneConnected,
            localization: localization
        ) else {
            let hadDeliveredNotification: Bool
            lock.lock()
            generation &+= 1
            latestPayload = nil
            hadDeliveredNotification = lastDeliveredPayload != nil
            lastDeliveredPayload = nil
            authorizationState = .unknown
            authorizationGeneration &+= 1
            lock.unlock()
            if hadDeliveredNotification {
                DispatchQueue.main.async { [weak self] in
                    self?.clearDelivered()
                }
            }
            return
        }

        let currentGeneration: UInt64
        lock.lock()
        guard latestPayload != payload else {
            lock.unlock()
            return
        }
        generation &+= 1
        currentGeneration = generation
        latestPayload = payload
        let shouldDeliver = Self.shouldDeliver(
            incoming: payload,
            lastDelivered: lastDeliveredPayload
        )
        lock.unlock()
        guard shouldDeliver else { return }
        scheduleDelivery(payload, generation: currentGeneration)
    }

    static func shouldDeliver(
        incoming: Payload,
        lastDelivered: Payload?
    ) -> Bool {
        lastDelivered?.deliveryFingerprint != incoming.deliveryFingerprint
    }

    private func scheduleDelivery(
        _ payload: Payload,
        generation currentGeneration: UInt64
    ) {
        lock.lock()
        guard generation == currentGeneration,
              latestPayload == payload
        else {
            lock.unlock()
            return
        }
        let state = authorizationState
        if state == .unknown {
            authorizationState = .checking
            authorizationGeneration &+= 1
        }
        let authGeneration = authorizationGeneration
        lock.unlock()

        switch state {
        case .denied:
            return
        case .allowed:
            deliver(payload, generation: currentGeneration)
        case .unknown, .checking:
            requestAuthorizationIfNeeded { [weak self] granted in
                guard let self else { return }
                self.lock.lock()
                let isCurrent = self.generation == currentGeneration
                    && self.latestPayload == payload
                    && self.authorizationGeneration == authGeneration
                if isCurrent {
                    self.authorizationState = granted ? .allowed : .denied
                }
                self.lock.unlock()
                guard isCurrent, granted else { return }
                DispatchQueue.main.async { [weak self] in
                    self?.scheduleDelivery(
                        payload,
                        generation: currentGeneration
                    )
                }
            }
        }
    }

    private func deliver(
        _ payload: Payload,
        generation currentGeneration: UInt64
    ) {
        lock.lock()
        guard generation == currentGeneration,
              latestPayload == payload,
              authorizationState == .allowed,
              Self.shouldDeliver(
                  incoming: payload,
                  lastDelivered: lastDeliveredPayload
              )
        else {
            lock.unlock()
            return
        }
        lastDeliveredPayload = payload
        lock.unlock()

        let content = UNMutableNotificationContent()
        content.title = payload.title
        content.body = payload.body
        content.sound = payload.hasSound ? .default : nil
        content.threadIdentifier = "sayall.content-transfer"
        content.categoryIdentifier = payload.category.identifier
        content.userInfo = ["sound": payload.hasSound]
        let request = UNNotificationRequest(
            identifier: Self.identifier,
            content: content,
            trigger: nil
        )
        center.add(request)
    }

    private func clearDelivered() {
        center.removeDeliveredNotifications(
            withIdentifiers: [Self.identifier]
        )
        center.removePendingNotificationRequests(
            withIdentifiers: [Self.identifier]
        )
    }

    private func requestAuthorizationIfNeeded(
        completion: @escaping (Bool) -> Void
    ) {
        center.getNotificationSettings { [weak self] settings in
            guard let self else { return }
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                completion(true)
            case .denied:
                completion(false)
            case .notDetermined:
                self.lock.lock()
                if self.authorizationPromptInFlight {
                    self.pendingAuthorizationCompletions.append(completion)
                    self.lock.unlock()
                    return
                }
                self.authorizationPromptInFlight = true
                self.lock.unlock()
                self.center.requestAuthorization(
                    options: [.alert, .sound]
                ) { granted, _ in
                    self.lock.lock()
                    self.authorizationPromptInFlight = false
                    let pending = self.pendingAuthorizationCompletions
                    self.pendingAuthorizationCompletions.removeAll()
                    self.lock.unlock()
                    completion(granted)
                    for pendingCompletion in pending {
                        pendingCompletion(granted)
                    }
                }
            @unknown default:
                completion(false)
            }
        }
    }

    private func registerCategoryIfNeeded(
        localization: LocalizationStore
    ) {
        let language = localization.locale.identifier
        lock.lock()
        let shouldRegister = localizedCategoryLanguage != language
        if shouldRegister {
            localizedCategoryLanguage = language
        }
        lock.unlock()
        guard shouldRegister else { return }

        let openDetails = UNNotificationAction(
            identifier: Self.openDetailsActionIdentifier,
            title: localization.text("content_transfer.notification.open_details"),
            options: [.foreground]
        )
        let resume = UNNotificationAction(
            identifier: Self.resumeActionIdentifier,
            title: localization.text("content_transfer.notification.continue"),
            options: []
        )
        let discard = UNNotificationAction(
            identifier: Self.discardActionIdentifier,
            title: localization.text("content_transfer.notification.discard"),
            options: [.destructive]
        )
        let revealInFinder = UNNotificationAction(
            identifier: Self.revealInFinderActionIdentifier,
            title: localization.text(
                "content_transfer.notification.reveal_in_finder"
            ),
            options: [.foreground]
        )
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.terminalCategoryIdentifier,
                actions: [openDetails],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: Self.receiveSuccessCategoryIdentifier,
                actions: [revealInFinder],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: Self.resumableSendReadyCategoryIdentifier,
                actions: [discard, resume],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: Self.resumableSendWaitingCategoryIdentifier,
                actions: [discard],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: Self.resumableReceiveCategoryIdentifier,
                actions: [discard],
                intentIdentifiers: [],
                options: []
            ),
        ])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler:
            @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let hasSound = notification.request.content.userInfo["sound"] as? Bool == true
        completionHandler(hasSound ? [.banner, .list, .sound] : [.banner, .list])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        switch response.actionIdentifier {
        case Self.resumeActionIdentifier:
            DispatchQueue.main.async { [weak self] in
                self?.onResume?()
            }
        case Self.discardActionIdentifier:
            DispatchQueue.main.async { [weak self] in
                self?.onDiscard?()
            }
        case Self.openDetailsActionIdentifier,
             UNNotificationDefaultActionIdentifier:
            DispatchQueue.main.async { [weak self] in
                self?.onOpenDetails?()
            }
        case Self.revealInFinderActionIdentifier:
            DispatchQueue.main.async { [weak self] in
                self?.onRevealInFinder?()
            }
        default:
            break
        }
        completionHandler()
    }

    static func payload(
        for snapshot: PhoneContentTransferSnapshot,
        isPhoneConnected: Bool,
        localization: LocalizationStore
    ) -> Payload? {
        let presentation = ContentTransferPresentation.make(
            snapshot: snapshot,
            isPhoneConnected: isPhoneConnected,
            localization: localization
        )
        switch snapshot.phase {
        case .resumable:
            if snapshot.direction == .receiving {
                let body: String
                if let retention = presentation.retention {
                    body = String(
                        format: localization.text(
                            "content_transfer.notification.resume_receive_body"
                        ),
                        retention
                    )
                } else {
                    body = localization.text(
                        "content_transfer.notification.resume_receive_body_days"
                    )
                }
                return Payload(
                    signature: signature(for: snapshot),
                    deliveryKey: resumableDeliveryKey(for: snapshot),
                    title: localization.text(
                        "content_transfer.notification.resume_receive_title"
                    ),
                    body: body,
                    category: .resumableReceive,
                    hasSound: false
                )
            }
            let body: String
            if presentation.canResume {
                if let retention = presentation.retention {
                    body = String(
                        format: localization.text(
                            "content_transfer.notification.resume_send_body"
                        ),
                        retention
                    )
                } else {
                    body = localization.text(
                        "content_transfer.notification.resume_send_body_days"
                    )
                }
            } else {
                body = localization.text(
                    "content_transfer.notification.resume_waiting_body"
                )
            }
            return Payload(
                signature: signature(for: snapshot),
                deliveryKey: resumableDeliveryKey(for: snapshot),
                title: localization.text(
                    "content_transfer.notification.resume_send_title"
                ),
                body: body,
                category: presentation.canResume
                    ? .resumableSendReady
                    : .resumableSendWaiting,
                hasSound: false
            )
        case .succeeded:
            let title: String
            let body: String
            if snapshot.isTextOnly {
                title = localization.text(
                    snapshot.direction == .receiving
                        ? "content_transfer.notification.text_to_mac"
                        : "content_transfer.notification.text_to_iphone"
                )
                body = localization.text(
                    snapshot.direction == .receiving
                        ? "content_transfer.notification.text_from_iphone_body"
                        : "content_transfer.notification.text_to_iphone_body"
                )
            } else {
                title = localization.text(
                    snapshot.direction == .receiving
                        ? "content_transfer.notification.received"
                        : "content_transfer.notification.sent"
                )
                body = localization.text(
                    snapshot.direction == .receiving
                        ? "content_transfer.notification.saved_to_mac"
                        : "content_transfer.notification.saved_to_iphone"
                )
            }
            return Payload(
                signature: signature(for: snapshot),
                deliveryKey: terminalDeliveryKey(for: snapshot),
                title: title,
                body: body,
                category: !snapshot.isTextOnly
                    && snapshot.direction == .receiving
                    ? .receiveSuccess
                    : .terminal,
                hasSound: true
            )
        case .failed:
            guard let failure = snapshot.failure,
                  failure.reason != .cancelled
            else {
                return nil
            }
            return Payload(
                signature: signature(for: snapshot),
                deliveryKey: terminalDeliveryKey(for: snapshot),
                title: localization.text(
                    snapshot.direction == .receiving
                        ? "content_transfer.notification.receive_failed"
                        : "content_transfer.notification.send_failed"
                ),
                body: ContentTransferFailureCopy.notificationBody(
                    failure,
                    isTextOnly: snapshot.isTextOnly,
                    localization: localization
                ),
                category: .terminal,
                hasSound: true
            )
        case .unavailable, .ready, .preparing, .sending, .receiving, .finishing:
            return nil
        }
    }

    static func signature(
        for snapshot: PhoneContentTransferSnapshot
    ) -> String {
        let direction = snapshot.direction?.rawValue ?? "none"
        let fraction = snapshot.fraction.map {
            String($0.bitPattern, radix: 16)
        } ?? "none"
        let failure = snapshot.failure?.reason.rawValue ?? "none"
        let saved = snapshot.failure?.savedFileCount ?? 0
        let unsaved = snapshot.failure?.unsavedFileNames.count ?? 0
        let unsavedDigest = Self.digest(
            snapshot.failure?.unsavedFileNames.joined(separator: "\u{1f}") ?? ""
        )
        let resumption = snapshot.resumption.map {
            [
                $0.transferId,
                $0.fraction.map { String($0.bitPattern, radix: 16) } ?? "none",
                String($0.expiresAt.timeIntervalSince1970),
                String($0.canResume),
            ].joined(separator: ":")
        } ?? "none"
        return [
            snapshot.phase.rawValue,
            direction,
            fraction,
            failure,
            String(saved),
            String(unsaved),
            unsavedDigest,
            String(snapshot.itemCount),
            String(snapshot.isTextOnly),
            resumption,
        ].joined(separator: "-")
    }

    private static func resumableDeliveryKey(
        for snapshot: PhoneContentTransferSnapshot
    ) -> String {
        [
            snapshot.phase.rawValue,
            snapshot.direction?.rawValue ?? "none",
            snapshot.resumption?.transferId ?? "none",
        ].joined(separator: "|")
    }

    private static func terminalDeliveryKey(
        for snapshot: PhoneContentTransferSnapshot
    ) -> String {
        let unsavedNames = snapshot.failure?.unsavedFileNames ?? []
        return [
            snapshot.phase.rawValue,
            snapshot.direction?.rawValue ?? "none",
            snapshot.isTextOnly ? "text" : "files",
            snapshot.failure?.reason.rawValue ?? "none",
            String(snapshot.failure?.savedFileCount ?? 0),
            String(unsavedNames.count),
            digest(unsavedNames.joined(separator: "\u{1f}")),
        ].joined(separator: "|")
    }

    private static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .prefix(8)
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
#endif
