#if SAYALL_CONTENT_TRANSFER
import AppKit
import SayAllMacRemoteCore
import SwiftUI

enum ContentTransferHUDLayout {
    static let panelWidth: CGFloat = 356
    static let margin: CGFloat = 16

    static func defaultFrame(
        visibleFrame: CGRect,
        size: CGSize
    ) -> CGRect {
        let width = min(panelWidth, max(1, visibleFrame.width - margin * 2))
        let height = min(max(1, size.height), max(1, visibleFrame.height - margin * 2))
        return CGRect(
            x: visibleFrame.maxX - margin - width,
            y: visibleFrame.maxY - margin - height,
            width: width,
            height: height
        )
    }

    static func clampedFrame(
        _ frame: CGRect,
        visibleFrame: CGRect
    ) -> CGRect {
        let width = min(frame.width, max(1, visibleFrame.width - margin * 2))
        let height = min(frame.height, max(1, visibleFrame.height - margin * 2))
        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - margin - width)
        let minY = visibleFrame.minY + margin
        let maxY = max(minY, visibleFrame.maxY - margin - height)
        return CGRect(
            x: min(max(frame.origin.x, minX), maxX),
            y: min(max(frame.origin.y, minY), maxY),
            width: width,
            height: height
        )
    }

    static func anchoredFrame(
        previousFrame: CGRect,
        newSize: CGSize
    ) -> CGRect {
        CGRect(
            x: previousFrame.maxX - newSize.width,
            y: previousFrame.maxY - newSize.height,
            width: newSize.width,
            height: newSize.height
        )
    }

    static func screenIndex(
        for frame: CGRect,
        screens: [CGRect]
    ) -> Int? {
        guard !screens.isEmpty else { return nil }
        var best: (index: Int, area: CGFloat)?
        for (index, screen) in screens.enumerated() {
            let intersection = screen.intersection(frame)
            let area = intersection.isNull
                ? 0
                : intersection.width * intersection.height
            if area > (best?.area ?? 0) {
                best = (index, area)
            }
        }
        if let best, best.area > 0 {
            return best.index
        }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return screens.enumerated().min { lhs, rhs in
            distance(from: center, to: lhs.element) < distance(from: center, to: rhs.element)
        }?.offset
    }

    static func mainScreenIndex(screenFrames: [CGRect]) -> Int? {
        screenFrames.firstIndex { $0.origin == .zero } ?? (screenFrames.isEmpty ? nil : 0)
    }

    static func originDisplayID(
        statusItemDisplayID: CGDirectDisplayID?,
        keyWindowDisplayID: CGDirectDisplayID?,
        availableDisplayIDs: [CGDirectDisplayID]
    ) -> CGDirectDisplayID? {
        [statusItemDisplayID, keyWindowDisplayID]
            .compactMap { $0 }
            .first(where: availableDisplayIDs.contains)
    }

    private static func distance(
        from point: CGPoint,
        to frame: CGRect
    ) -> CGFloat {
        let dx = max(max(frame.minX - point.x, 0), point.x - frame.maxX)
        let dy = max(max(frame.minY - point.y, 0), point.y - frame.maxY)
        return dx * dx + dy * dy
    }
}

enum ContentTransferHUDScreenMemory {
    private static let displayIDKey = "SayAll.contentTransfer.hud.displayID"
    private static let originXKey = "SayAll.contentTransfer.hud.originX"
    private static let originYKey = "SayAll.contentTransfer.hud.originY"

    static func load(
        defaults: UserDefaults = .standard
    ) -> (displayID: CGDirectDisplayID, origin: CGPoint)? {
        guard let number = defaults.object(forKey: displayIDKey) as? NSNumber,
              defaults.object(forKey: originXKey) != nil,
              defaults.object(forKey: originYKey) != nil
        else {
            return nil
        }
        return (
            displayID: number.uint32Value,
            origin: CGPoint(
                x: defaults.double(forKey: originXKey),
                y: defaults.double(forKey: originYKey)
            )
        )
    }

    static func save(
        displayID: CGDirectDisplayID,
        origin: CGPoint,
        defaults: UserDefaults = .standard
    ) {
        defaults.set(NSNumber(value: displayID), forKey: displayIDKey)
        defaults.set(Double(origin.x), forKey: originXKey)
        defaults.set(Double(origin.y), forKey: originYKey)
    }

    static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: displayIDKey)
        defaults.removeObject(forKey: originXKey)
        defaults.removeObject(forKey: originYKey)
    }
}

struct ContentTransferHUDView: View {
    let presentation: ContentTransferPresentation
    let appName: String
    let nowText: String
    let continueTitle: String
    let discardTitle: String
    let stopTitle: String
    let onStop: () -> Void
    let onResume: () -> Void
    let onDiscard: () -> Void
    let onDrag: (CGSize) -> Void
    let onDragEnded: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            main
            actionRow
        }
        .padding(.horizontal, 13)
        .padding(.top, 11)
        .padding(.bottom, 12)
        .frame(width: ContentTransferHUDLayout.panelWidth, alignment: .leading)
        .background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.09), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(spacing: 7) {
            ZStack(alignment: .leading) {
                HStack(spacing: 7) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 21, height: 21)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    Text(appName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                ContentTransferHUDDragHandle(
                    onDrag: onDrag,
                    onDragEnded: onDragEnded
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: 24)

            Text(nowText)
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    private var main: some View {
        HStack(alignment: .center, spacing: 9) {
            ContentTransferRing(
                fraction: presentation.fraction,
                style: ringStyle,
                size: 30,
                accessibilityLabel: presentation.ringAccessibilityLabel
            )
            VStack(alignment: .leading, spacing: 3) {
                Text(presentation.title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(presentation.detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 7)
    }

    @ViewBuilder
    private var actionRow: some View {
        if presentation.canStop || presentation.isPaused {
            VStack(spacing: 0) {
                Divider()
                    .opacity(0.55)
                HStack(spacing: 8) {
                    Spacer(minLength: 8)
                    if presentation.canStop {
                        Button(stopTitle, action: onStop)
                            .buttonStyle(
                                ContentTransferHUDButtonStyle(role: .destructive)
                            )
                    }
                    if presentation.isPaused {
                        if presentation.canDiscard {
                            Button(discardTitle, action: onDiscard)
                                .buttonStyle(
                                    ContentTransferHUDButtonStyle(
                                        role: .destructive
                                    )
                                )
                        }
                        if presentation.direction == .sending {
                            Button(continueTitle, action: onResume)
                                .buttonStyle(
                                    ContentTransferHUDButtonStyle(role: .primary)
                                )
                                .disabled(!presentation.canResume)
                                .opacity(presentation.canResume ? 1 : 0.4)
                        }
                    }
                }
                .padding(.top, 8)
            }
            .padding(.top, 10)
        }
    }

    private var ringStyle: ContentTransferRingStyle {
        presentation.ringStyle
    }
}

private struct ContentTransferHUDButtonStyle: ButtonStyle {
    enum Role {
        case primary
        case destructive
    }

    let role: Role

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, role == .primary ? 10 : 6)
            .frame(minHeight: 26)
            .background(
                backgroundColor(isPressed: configuration.isPressed),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .opacity(configuration.isPressed ? 0.72 : 1)
            .contentShape(Rectangle())
    }

    private var foregroundColor: Color {
        switch role {
        case .primary: return .white
        case .destructive: return .red
        }
    }

    private func backgroundColor(isPressed: Bool) -> Color {
        switch role {
        case .primary:
            return Color(red: 0.13, green: 0.4, blue: 0.76)
                .opacity(isPressed ? 0.82 : 1)
        case .destructive:
            return Color.primary.opacity(isPressed ? 0.07 : 0)
        }
    }
}

private struct ContentTransferHUDDragHandle: NSViewRepresentable {
    let onDrag: (CGSize) -> Void
    let onDragEnded: () -> Void

    func makeNSView(context: Context) -> ContentTransferHUDDragView {
        let view = ContentTransferHUDDragView()
        view.onDrag = onDrag
        view.onDragEnded = onDragEnded
        return view
    }

    func updateNSView(
        _ nsView: ContentTransferHUDDragView,
        context: Context
    ) {
        nsView.onDrag = onDrag
        nsView.onDragEnded = onDragEnded
    }
}

private final class ContentTransferHUDDragView: NSView {
    var onDrag: ((CGSize) -> Void)?
    var onDragEnded: (() -> Void)?
    private var mouseDownLocation: NSPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownLocation = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        guard let mouseDownLocation else { return }
        let current = NSEvent.mouseLocation
        onDrag?(
            CGSize(
                width: current.x - mouseDownLocation.x,
                height: current.y - mouseDownLocation.y
            )
        )
    }

    override func mouseUp(with event: NSEvent) {
        guard mouseDownLocation != nil else { return }
        mouseDownLocation = nil
        onDragEnded?()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }
}

@MainActor
final class ContentTransferHUDController {
    private var panel: ContentTransferHUDPanel?
    private var hostingView: NSHostingView<AnyView>?
    private var latestSnapshot: PhoneContentTransferSnapshot?
    private var latestLocalization: LocalizationStore?
    private var preferredDisplayID: CGDirectDisplayID?
    private var preferredOrigin: CGPoint?
    private var sessionDisplayID: CGDirectDisplayID?
    private var initiationDisplayID: CGDirectDisplayID?
    private var dragStartFrame: NSRect?
    private var latestMeasuredSize: CGSize?
    private var wasPhoneConnected: Bool?
    private var screenObserver: NSObjectProtocol?
    private let defaults: UserDefaults

    var onStop: (() -> Void)?
    var onResume: (() -> Void)?
    var onDiscard: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let memory = ContentTransferHUDScreenMemory.load(defaults: defaults) {
            preferredDisplayID = memory.displayID
            preferredOrigin = memory.origin
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleScreenConfigurationChange()
            }
        }
    }

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    func prepareForInitiation(on screen: NSScreen?) {
        initiationDisplayID = screen.flatMap(Self.displayID)
    }

    func update(
        _ snapshot: PhoneContentTransferSnapshot,
        isPhoneConnected: Bool,
        localization: LocalizationStore
    ) {
        let previousPhoneConnected = wasPhoneConnected
        let didDisconnect = previousPhoneConnected == true && !isPhoneConnected
        wasPhoneConnected = isPhoneConnected
        if didDisconnect {
            clearPreferredScreen()
        }
        latestSnapshot = snapshot
        latestLocalization = localization

        let presentation = ContentTransferPresentation.make(
            snapshot: snapshot,
            isPhoneConnected: isPhoneConnected,
            localization: localization,
            surface: .hud
        )
        guard presentation.isHUDVisible else {
            dragStartFrame = nil
            sessionDisplayID = nil
            switch snapshot.phase {
            case .unavailable, .succeeded, .failed:
                initiationDisplayID = nil
            case .ready, .preparing, .sending, .receiving, .finishing, .resumable:
                break
            }
            panel?.orderOut(nil)
            return
        }

        let host = ensureHostingView()
        host.rootView = AnyView(
            ContentTransferHUDView(
                presentation: presentation,
                appName: localization.text("app.name"),
                nowText: localization.text("content_transfer.hud.now"),
                continueTitle: localization.text(
                    "content_transfer.resume.continue"
                ),
                discardTitle: localization.text(
                    "content_transfer.resume.discard"
                ),
                stopTitle: localization.text(
                    snapshot.direction == .receiving
                        ? "content_transfer.stop_receiving"
                        : "content_transfer.stop_sending"
                ),
                onStop: { [weak self] in self?.onStop?() },
                onResume: { [weak self] in self?.onResume?() },
                onDiscard: { [weak self] in self?.onDiscard?() },
                onDrag: { [weak self] delta in self?.handleDrag(delta) },
                onDragEnded: { [weak self] in self?.handleDragEnded() }
            )
        )
        host.layoutSubtreeIfNeeded()
        let size = measuredSize(for: host)
        latestMeasuredSize = size
        guard dragStartFrame == nil else { return }
        let wasPanelVisible = panel?.isVisible == true
        let previousFrame = wasPanelVisible ? panel?.frame : nil
        let panel = ensurePanel()
        let targetFrame = frame(
            for: size,
            previousFrame: previousFrame,
            forceMainScreen: !isPhoneConnected && preferredDisplayID == nil
        )
        panel.setFrame(targetFrame, display: true)
        host.frame = NSRect(origin: .zero, size: targetFrame.size)
        panel.orderFrontRegardless()
    }

    private func measuredSize(for host: NSHostingView<AnyView>) -> CGSize {
        let fitting = host.fittingSize
        let width = ContentTransferHUDLayout.panelWidth
        let height = fitting.height > 1 ? fitting.height : 132
        return CGSize(width: width, height: height)
    }

    private func frame(
        for size: CGSize,
        previousFrame: NSRect?,
        forceMainScreen: Bool
    ) -> NSRect {
        let screens = NSScreen.screens
        let main = mainScreen(in: screens)
        let preferredDisplayMissing = preferredDisplayID.map { preferredID in
            !screens.contains(where: { Self.displayID(for: $0) == preferredID })
        } ?? false
        let sessionDisplayMissing = sessionDisplayID.map { displayID in
            !screens.contains(where: { Self.displayID(for: $0) == displayID })
        } ?? false

        if forceMainScreen {
            initiationDisplayID = nil
            sessionDisplayID = main.flatMap(Self.displayID)
            let visibleFrame = main?.visibleFrame
                ?? NSRect(origin: .zero, size: size)
            return ContentTransferHUDLayout.defaultFrame(
                visibleFrame: visibleFrame,
                size: size
            )
        }

        if let initiationDisplayID {
            self.initiationDisplayID = nil
            if let screen = screens.first(where: {
                Self.displayID(for: $0) == initiationDisplayID
            }) {
                sessionDisplayID = initiationDisplayID
                if preferredDisplayID != initiationDisplayID {
                    let target = ContentTransferHUDLayout.defaultFrame(
                        visibleFrame: screen.visibleFrame,
                        size: size
                    )
                    rememberPreferredFrame(
                        displayID: initiationDisplayID,
                        origin: target.origin
                    )
                    return target
                }
            }
        }

        if preferredDisplayMissing {
            clearPreferredScreen()
            sessionDisplayID = main.flatMap(Self.displayID)
            let visibleFrame = main?.visibleFrame
                ?? NSRect(origin: .zero, size: size)
            return ContentTransferHUDLayout.defaultFrame(
                visibleFrame: visibleFrame,
                size: size
            )
        }

        if let preferredDisplayID,
           let screen = screens.first(where: {
               Self.displayID(for: $0) == preferredDisplayID
           }) {
            if let preferredOrigin {
                if let previousFrame,
                   !previousFrame.isEmpty,
                   previousFrame.size != size {
                    let anchored = ContentTransferHUDLayout.anchoredFrame(
                        previousFrame: previousFrame,
                        newSize: size
                    )
                    let clamped = ContentTransferHUDLayout.clampedFrame(
                        anchored,
                        visibleFrame: screen.visibleFrame
                    )
                    rememberPreferredFrame(
                        displayID: preferredDisplayID,
                        origin: clamped.origin
                    )
                    return clamped
                }
                let proposed = NSRect(
                    origin: preferredOrigin,
                    size: size
                )
                let clamped = ContentTransferHUDLayout.clampedFrame(
                    proposed,
                    visibleFrame: screen.visibleFrame
                )
                if clamped.origin != preferredOrigin {
                    rememberPreferredFrame(
                        displayID: preferredDisplayID,
                        origin: clamped.origin
                    )
                }
                return clamped
            }
            return ContentTransferHUDLayout.defaultFrame(
                visibleFrame: screen.visibleFrame,
                size: size
            )
        }

        if !sessionDisplayMissing,
           let sessionDisplayID,
           let screen = screens.first(where: {
               Self.displayID(for: $0) == sessionDisplayID
           }) {
            if let previousFrame,
               !previousFrame.isEmpty,
               previousFrame.size != size {
                let anchored = ContentTransferHUDLayout.anchoredFrame(
                    previousFrame: previousFrame,
                    newSize: size
                )
                return ContentTransferHUDLayout.clampedFrame(
                    anchored,
                    visibleFrame: screen.visibleFrame
                )
            }
            return ContentTransferHUDLayout.defaultFrame(
                visibleFrame: screen.visibleFrame,
                size: size
            )
        }
        sessionDisplayID = nil

        let preferred = ActionFeedbackScreenResolver.preferredScreen()
            ?? main
        let visibleFrame = preferred?.visibleFrame
            ?? NSRect(origin: .zero, size: size)
        sessionDisplayID = preferred.flatMap(Self.displayID)
        if let previousFrame,
           !previousFrame.isEmpty,
           previousFrame.size != size {
            let anchored = ContentTransferHUDLayout.anchoredFrame(
                previousFrame: previousFrame,
                newSize: size
            )
            return ContentTransferHUDLayout.clampedFrame(
                anchored,
                visibleFrame: visibleFrame
            )
        }
        return ContentTransferHUDLayout.defaultFrame(
            visibleFrame: visibleFrame,
            size: size
        )
    }

    private func handleDrag(_ delta: CGSize) {
        guard let panel else { return }
        if dragStartFrame == nil {
            dragStartFrame = panel.frame
        }
        guard let dragStartFrame else { return }
        let proposed = NSRect(
            x: dragStartFrame.origin.x + delta.width,
            y: dragStartFrame.origin.y + delta.height,
            width: dragStartFrame.width,
            height: dragStartFrame.height
        )
        let screens = NSScreen.screens
        let frames = screens.map(\.frame)
        if let index = ContentTransferHUDLayout.screenIndex(
            for: proposed,
            screens: frames
        ) {
            let clamped = ContentTransferHUDLayout.clampedFrame(
                proposed,
                visibleFrame: screens[index].visibleFrame
            )
            panel.setFrame(clamped, display: true)
        }
    }

    private func handleDragEnded() {
        guard let panel else { return }
        dragStartFrame = nil
        let screens = NSScreen.screens
        let frames = screens.map(\.frame)
        guard let index = ContentTransferHUDLayout.screenIndex(
            for: panel.frame,
            screens: frames
        ) else {
            return
        }
        let screen = screens[index]
        let size = latestMeasuredSize ?? panel.frame.size
        let proposed = size == panel.frame.size
            ? panel.frame
            : ContentTransferHUDLayout.anchoredFrame(
                previousFrame: panel.frame,
                newSize: size
            )
        let clamped = ContentTransferHUDLayout.clampedFrame(
            proposed,
            visibleFrame: screen.visibleFrame
        )
        panel.setFrame(clamped, display: true)
        hostingView?.frame = NSRect(origin: .zero, size: clamped.size)
        let displayID = Self.displayID(for: screen)
        sessionDisplayID = displayID
        if let displayID {
            rememberPreferredFrame(
                displayID: displayID,
                origin: clamped.origin
            )
        } else {
            preferredDisplayID = nil
            preferredOrigin = nil
            ContentTransferHUDScreenMemory.clear(defaults: defaults)
        }
    }

    private func handleScreenConfigurationChange() {
        guard dragStartFrame == nil else { return }
        guard let snapshot = latestSnapshot,
              let localization = latestLocalization
        else {
            return
        }
        let isPhoneConnected = wasPhoneConnected ?? false
        let presentation = ContentTransferPresentation.make(
            snapshot: snapshot,
            isPhoneConnected: isPhoneConnected,
            localization: localization
        )
        guard presentation.isHUDVisible, let panel else {
            sessionDisplayID = nil
            return
        }
        let target = frame(
            for: panel.frame.size,
            previousFrame: panel.frame,
            forceMainScreen: !isPhoneConnected && preferredDisplayID == nil
        )
        panel.setFrame(target, display: true)
    }

    private func clearPreferredScreen() {
        initiationDisplayID = nil
        preferredDisplayID = nil
        preferredOrigin = nil
        sessionDisplayID = nil
        ContentTransferHUDScreenMemory.clear(defaults: defaults)
    }

    private func rememberPreferredFrame(
        displayID: CGDirectDisplayID,
        origin: CGPoint
    ) {
        preferredDisplayID = displayID
        preferredOrigin = origin
        sessionDisplayID = displayID
        ContentTransferHUDScreenMemory.save(
            displayID: displayID,
            origin: origin,
            defaults: defaults
        )
    }

    private func mainScreen(in screens: [NSScreen]) -> NSScreen? {
        if let index = ContentTransferHUDLayout.mainScreenIndex(
            screenFrames: screens.map(\.frame)
        ) {
            return screens[index]
        }
        return NSScreen.main ?? screens.first
    }

    static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        (
            screen.deviceDescription[
                NSDeviceDescriptionKey("NSScreenNumber")
            ] as? NSNumber
        )?.uint32Value
    }

    private func ensureHostingView() -> NSHostingView<AnyView> {
        if let hostingView { return hostingView }
        let host = ContentTransferHUDHostingView(
            rootView: AnyView(EmptyView())
        )
        host.autoresizingMask = [.width, .height]
        hostingView = host
        return host
    }

    private func ensurePanel() -> ContentTransferHUDPanel {
        if let panel { return panel }
        let panel = ContentTransferHUDPanel(
            contentRect: NSRect(
                x: 0,
                y: 0,
                width: ContentTransferHUDLayout.panelWidth,
                height: 132
            ),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.worksWhenModal = true
        panel.isExcludedFromWindowsMenu = true
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle,
        ]
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovable = false
        panel.isMovableByWindowBackground = false

        let container = NSView(
            frame: NSRect(
                x: 0,
                y: 0,
                width: ContentTransferHUDLayout.panelWidth,
                height: 132
            )
        )
        container.autoresizingMask = [.width, .height]
        let host = ensureHostingView()
        host.frame = container.bounds
        container.addSubview(host)
        panel.contentView = container
        self.panel = panel
        return panel
    }
}

private final class ContentTransferHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class ContentTransferHUDHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}
#endif
