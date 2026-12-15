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
            drawSymbol(
                "checkmark",
                in: rect,
                background: .systemGreen,
                foreground: .white
            )
        case .failed:
            drawSymbol(
                "exclamationmark",
                in: rect,
                background: .systemRed,
                foreground: .white
            )
        case .preparing, .sending, .receiving, .finishing:
            let progress = min(1, max(0, fraction ?? 0))
            let background = NSBezierPath(ovalIn: rect)
            NSColor.systemBlue.withAlphaComponent(0.18).setStroke()
            background.lineWidth = lineWidth
            background.stroke()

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
            NSColor.systemBlue.setStroke()
            progressPath.stroke()
        case .unavailable, .ready:
            let path = NSBezierPath(ovalIn: rect)
            path.lineWidth = lineWidth
            NSColor.secondaryLabelColor.withAlphaComponent(0.32).setStroke()
            path.stroke()
        }
        return image
    }

    private static func drawSymbol(
        _ symbolName: String,
        in rect: NSRect,
        background: NSColor,
        foreground: NSColor
    ) {
        let circle = NSBezierPath(ovalIn: rect)
        background.setFill()
        circle.fill()

        let configuration = NSImage.SymbolConfiguration(
            paletteColors: [foreground]
        )
        guard let symbol = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: nil
        )?.withSymbolConfiguration(configuration) else {
            return
        }
        let symbolSize = rect.width * 0.54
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
    private static let activeCategoryIdentifier =
        "sayall.content-transfer.active"
    private static let finishingCategoryIdentifier =
        "sayall.content-transfer.finishing"
    private static let terminalCategoryIdentifier =
        "sayall.content-transfer.terminal"
    private static let openDetailsActionIdentifier =
        "sayall.content-transfer.open-details"
    private static let stopActionIdentifier =
        "sayall.content-transfer.stop"
    private static let maximumCachedAttachments = 8
    private let center = UNUserNotificationCenter.current()
    private let lock = NSLock()
    private var authorizationPromptInFlight = false
    private var pendingAuthorizationCompletions: [(Bool) -> Void] = []
    private var authorizationState: AuthorizationState = .unknown
    private var authorizationGeneration: UInt64 = 0
    private var lastSignature: String?
    private var lastDeliveredSignature: String?
    private var latestSnapshot: PhoneContentTransferSnapshot?
    private var latestCopy: NotificationCopy?
    private var localizedCategoryLanguage: String?
    private var deliveryScheduled = false
    private var deliveryGeneration: UInt64 = 0
    var onOpenDetails: (() -> Void)?
    var onCancel: (() -> Void)?

    private enum AuthorizationState {
        case unknown
        case checking
        case allowed
        case denied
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
        localization: LocalizationStore
    ) {
        registerCategoryIfNeeded(localization: localization)
        guard Self.isVisible(snapshot) else {
            lock.lock()
            let wasVisible = lastSignature != nil || latestSnapshot != nil
            lastSignature = nil
            lastDeliveredSignature = nil
            latestSnapshot = nil
            latestCopy = nil
            authorizationState = .unknown
            authorizationGeneration &+= 1
            lock.unlock()
            guard wasVisible else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.deliveryScheduled = false
                self.deliveryGeneration &+= 1
                self.center.removeDeliveredNotifications(
                    withIdentifiers: [Self.identifier]
                )
                self.center.removePendingNotificationRequests(
                    withIdentifiers: [Self.identifier]
                )
            }
            return
        }

        let copy = Self.copy(for: snapshot, localization: localization)
        let signature = Self.signature(for: snapshot)
        lock.lock()
        let shouldUpdate = lastSignature != signature
        if shouldUpdate {
            let previousPhase = latestSnapshot?.phase
            if snapshot.isTransferActive,
               previousPhase == nil
                || previousPhase == .succeeded
                || previousPhase == .failed {
                authorizationState = .unknown
                authorizationGeneration &+= 1
            }
            lastSignature = signature
            latestSnapshot = snapshot
            latestCopy = copy
        }
        lock.unlock()
        guard shouldUpdate else { return }

        DispatchQueue.main.async { [weak self] in
            self?.scheduleDeliveryOnMain()
        }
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

    private func deliver(
        _ snapshot: PhoneContentTransferSnapshot,
        copy: NotificationCopy
    ) {
        let content = UNMutableNotificationContent()
        content.title = copy.title
        content.body = copy.body
        content.sound = Self.isTerminal(snapshot) ? .default : nil
        content.threadIdentifier = "sayall.content-transfer"
        if Self.isTerminal(snapshot) {
            content.categoryIdentifier = Self.terminalCategoryIdentifier
        } else if snapshot.isCancellable {
            content.categoryIdentifier = Self.activeCategoryIdentifier
        } else {
            content.categoryIdentifier = Self.finishingCategoryIdentifier
        }
        content.userInfo = ["terminal": Self.isTerminal(snapshot)]

        if let attachment = makeAttachment(for: snapshot) {
            content.attachments = [attachment]
        }

        let request = UNNotificationRequest(
            identifier: Self.identifier,
            content: content,
            trigger: nil
        )
        center.add(request)
    }

    private func scheduleDeliveryOnMain() {
        guard !deliveryScheduled else { return }
        lock.lock()
        guard latestSnapshot != nil,
              lastSignature != nil,
              lastSignature != lastDeliveredSignature
        else {
            lock.unlock()
            return
        }
        let state = authorizationState
        lock.unlock()

        switch state {
        case .denied, .checking:
            return
        case .unknown:
            lock.lock()
            guard latestSnapshot != nil,
                  authorizationState == .unknown
            else {
                lock.unlock()
                return
            }
            authorizationState = .checking
            authorizationGeneration &+= 1
            let generation = authorizationGeneration
            lock.unlock()
            requestAuthorizationIfNeeded { [weak self] granted in
                guard let self else { return }
                self.lock.lock()
                let isCurrent = self.authorizationState == .checking
                    && self.authorizationGeneration == generation
                    && self.latestSnapshot != nil
                if isCurrent {
                    self.authorizationState = granted ? .allowed : .denied
                }
                self.lock.unlock()
                guard isCurrent, granted else { return }
                DispatchQueue.main.async { [weak self] in
                    self?.scheduleDeliveryOnMain()
                }
            }
        case .allowed:
            let immediate: Bool
            lock.lock()
            immediate = latestSnapshot.map(Self.isTerminal) ?? false
            lock.unlock()
            deliveryScheduled = true
            deliveryGeneration &+= 1
            let generation = deliveryGeneration
            DispatchQueue.main.asyncAfter(
                deadline: .now() + (immediate ? 0 : 0.08)
            ) { [weak self] in
                guard let self,
                      self.deliveryScheduled,
                      self.deliveryGeneration == generation
                else {
                    return
                }
                self.deliveryScheduled = false
                self.deliverLatestIfNeeded()
            }
        }
    }

    private func deliverLatestIfNeeded() {
        lock.lock()
        guard let snapshot = latestSnapshot,
              let copy = latestCopy,
              let signature = lastSignature,
              signature != lastDeliveredSignature,
              authorizationState == .allowed
        else {
            lock.unlock()
            return
        }
        lastDeliveredSignature = signature
        lock.unlock()
        deliver(snapshot, copy: copy)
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
        let action = UNNotificationAction(
            identifier: Self.openDetailsActionIdentifier,
            title: localization.text("content_transfer.notification.open_details"),
            options: [.foreground]
        )
        let stop = UNNotificationAction(
            identifier: Self.stopActionIdentifier,
            title: localization.text("content_transfer.notification.stop"),
            options: [.destructive]
        )
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.activeCategoryIdentifier,
                actions: [stop, action],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: Self.finishingCategoryIdentifier,
                actions: [action],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: Self.terminalCategoryIdentifier,
                actions: [action],
                intentIdentifiers: [],
                options: []
            )
        ])
    }

    private func makeAttachment(
        for snapshot: PhoneContentTransferSnapshot
    ) -> UNNotificationAttachment? {
        guard let image = ContentTransferBadgeRenderer.image(
            phase: snapshot.phase,
            fraction: snapshot.fraction,
            size: 128
        ),
        let tiff = image.tiffRepresentation,
        let bitmap = NSBitmapImageRep(data: tiff),
        let png = bitmap.representation(using: .png, properties: [:])
        else {
            return nil
        }
        let directory = Self.attachmentDirectory
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let url = directory.appendingPathComponent(
                "\(Self.signature(for: snapshot)).png"
            )
            try png.write(to: url, options: .atomic)
            pruneAttachments(in: directory, keeping: url)
            return try UNNotificationAttachment(
                identifier: "sayall-content-transfer",
                url: url,
                options: nil
            )
        } catch {
            return nil
        }
    }

    private static var attachmentDirectory: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "SayAllContentTransferNotifications",
                isDirectory: true
            )
    }

    private func pruneAttachments(in directory: URL, keeping currentURL: URL) {
        let keys: Set<URLResourceKey> = [
            .contentModificationDateKey,
            .isRegularFileKey,
        ]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let sorted = files
            .filter {
                (try? $0.resourceValues(forKeys: keys).isRegularFile) == true
            }
            .sorted { lhs, rhs in
                let leftDate = try? lhs.resourceValues(
                    forKeys: keys
                ).contentModificationDate
                let rightDate = try? rhs.resourceValues(
                    forKeys: keys
                ).contentModificationDate
                return (leftDate ?? .distantPast) > (rightDate ?? .distantPast)
            }
        let retained = Set(
            [currentURL]
                + Array(sorted.prefix(Self.maximumCachedAttachments - 1))
        )
        for file in sorted where !retained.contains(file) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler:
            @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let isTerminal = notification.request.content.userInfo["terminal"] as? Bool == true
        completionHandler(isTerminal ? [.banner, .list, .sound] : [.banner, .list])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.actionIdentifier == Self.openDetailsActionIdentifier
            || response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            DispatchQueue.main.async { [weak self] in
                self?.onOpenDetails?()
            }
        } else if response.actionIdentifier == Self.stopActionIdentifier {
            DispatchQueue.main.async { [weak self] in
                self?.onCancel?()
            }
        }
        completionHandler()
    }

    private static func isVisible(_ snapshot: PhoneContentTransferSnapshot) -> Bool {
        switch snapshot.phase {
        case .preparing, .sending, .receiving, .finishing, .succeeded, .failed:
            return true
        case .unavailable, .ready:
            return false
        }
    }

    private static func isTerminal(_ snapshot: PhoneContentTransferSnapshot) -> Bool {
        snapshot.phase == .succeeded || snapshot.phase == .failed
    }

    private static func signature(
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
        ].joined(separator: "-")
    }

    private static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .prefix(8)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private struct NotificationCopy {
        let title: String
        let body: String
    }

    private static func copy(
        for snapshot: PhoneContentTransferSnapshot,
        localization: LocalizationStore
    ) -> NotificationCopy {
        NotificationCopy(
            title: title(for: snapshot, localization: localization),
            body: body(for: snapshot, localization: localization)
        )
    }

    private static func title(
        for snapshot: PhoneContentTransferSnapshot,
        localization: LocalizationStore
    ) -> String {
        switch snapshot.phase {
        case .preparing:
            return localization.text("content_transfer.notification.preparing")
        case .sending:
            return localization.text(
                snapshot.isTextOnly
                    ? "content_transfer.notification.sending_text"
                    : "content_transfer.notification.sending"
            )
        case .receiving:
            return localization.text(
                snapshot.isTextOnly
                    ? "content_transfer.notification.receiving_text"
                    : "content_transfer.notification.receiving"
            )
        case .finishing:
            return localization.text("content_transfer.notification.finishing")
        case .succeeded:
            if snapshot.isTextOnly {
                return snapshot.direction == .receiving
                    ? localization.text(
                        "content_transfer.notification.text_to_mac"
                    )
                    : localization.text(
                        "content_transfer.notification.text_to_iphone"
                    )
            }
            return snapshot.direction == .receiving
                ? localization.text("content_transfer.notification.received")
                : localization.text("content_transfer.notification.sent")
        case .failed:
            return snapshot.direction == .receiving
                ? localization.text(
                    "content_transfer.notification.receive_failed"
                )
                : localization.text(
                    "content_transfer.notification.send_failed"
                )
        case .unavailable, .ready:
            return ""
        }
    }

    private static func body(
        for snapshot: PhoneContentTransferSnapshot,
        localization: LocalizationStore
    ) -> String {
        switch snapshot.phase {
        case .preparing, .sending, .receiving, .finishing:
            return localization.text(
                "content_transfer.notification.foreground"
            )
        case .succeeded:
            if snapshot.isTextOnly {
                return localization.text(
                    "content_transfer.notification.text_private"
                )
            }
            return snapshot.direction == .receiving
                ? localization.text(
                    "content_transfer.notification.saved_to_mac"
                )
                : localization.text(
                    "content_transfer.notification.saved_to_iphone"
                )
        case .failed:
            return failureDescription(snapshot, localization: localization)
        case .unavailable, .ready:
            return ""
        }
    }

    private static func failureDescription(
        _ snapshot: PhoneContentTransferSnapshot,
        localization: LocalizationStore
    ) -> String {
        let reason = ContentTransferFailureCopy.reason(
            snapshot.failure,
            localization: localization
        )
        guard let failure = snapshot.failure else { return reason }
        let saved = ContentTransferFailureCopy.savedCount(
            failure,
            isTextOnly: snapshot.isTextOnly,
            localization: localization
        )
        guard !failure.unsavedFileNames.isEmpty else {
            return [reason, saved].joined(separator: "\n")
        }
        let names = failure.unsavedFileNames
            .prefix(2)
            .map { notificationName($0) }
            .joined(separator: "、")
        let suffix = failure.unsavedFileNames.count > 2
            ? String(
                format: localization.text("content_transfer.unsaved_more"),
                failure.unsavedFileNames.count - 2
            )
            : ""
        let unsaved = String(
            format: localization.text("content_transfer.unsaved"),
            names + suffix
        )
        let details = localization.text("content_transfer.menu.open_details")
        return [reason, saved, unsaved, details].joined(separator: "\n")
    }

    private static func notificationName(_ name: String) -> String {
        let limit = 48
        guard name.count > limit else { return name }
        return String(name.prefix(limit - 1)) + "…"
    }
}
