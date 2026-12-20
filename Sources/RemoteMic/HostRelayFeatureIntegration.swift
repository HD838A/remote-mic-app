import AppKit
import Combine
import Foundation
import SayAllMacRemoteCore
import SwiftUI

#if canImport(SayAllHostRelay)
import SayAllHostRelay
#endif

/// 多电脑共享（Plus）在公开宿主的接入缝。
/// 公开构建没有私有包时，这里全部退化为不可用，不包含协议、加密或私有界面。
final class HostRelayFeatureIntegration: ObservableObject {
    @Published private(set) var isAvailable = false
    var onForwardedVoiceStartFailed: ((RemoteVoiceStartResult) -> Void)?
    var onForwardedVoiceInterrupted: (() -> Void)?

    #if canImport(SayAllHostRelay)
    private static let quickSwitchDefaultsKey = "SayAll.HostRelay.v1.quickSwitchShortcut"
    private var controller: HostRelayController?
    private var approvalPresenter: HostRelayApprovalPresenter?
    private var subscriptions = Set<AnyCancellable>()
    private var localeIdentifier: String
    private let defaults: UserDefaults
    private let quickSwitchModel = HostRelayQuickSwitchModel()
    private let quickSwitchHUD = HostRelayQuickSwitchHUD()
    private let quickSwitchMonitor = HostRelayQuickSwitchShortcutMonitor()
    private let quickSwitchRecorder = HostRelayQuickSwitchShortcutRecorder()
    private var quickSwitchShortcut: CustomKeyboardShortcut
    private var quickSwitchPendingTargetID: String?
    #endif

    init(
        membershipFeature: MembershipFeatureIntegration,
        localeIdentifier: String = Locale.current.identifier
    ) {
        #if canImport(SayAllHostRelay)
        self.localeIdentifier = localeIdentifier
        let defaults = UserDefaults.standard
        self.defaults = defaults
        let shortcut = Self.loadQuickSwitchShortcut(from: defaults)
            ?? .hostRelayQuickSwitchDefault
        self.quickSwitchShortcut = shortcut
        quickSwitchModel.shortcutLabel = shortcut.hostRelayQuickSwitchLabel

        let controller = HostRelayController(
            membershipAllowed: { [weak membershipFeature] in
                membershipFeature?.canStartHostRelay ?? false
            }
        )
        controller.onLog = { message in
            AppLogger.shared.write(message)
        }
        controller.onForwardedVoiceStartFailed = { [weak self] result in
            self?.onForwardedVoiceStartFailed?(Self.mapVoiceResult(result))
        }
        controller.onForwardedVoiceInterrupted = { [weak self] in
            self?.onForwardedVoiceInterrupted?()
        }
        self.controller = controller
        self.approvalPresenter = HostRelayApprovalPresenter(
            controller: controller,
            localization: HostRelayLocalization(localeIdentifier: localeIdentifier)
        )

        quickSwitchModel.onToggleRecording = { [weak self] in
            self?.toggleQuickSwitchRecording()
        }
        quickSwitchMonitor.onPress = { [weak self] in
            self?.toggleTargetFromQuickSwitch()
        }

        membershipFeature.$canUseHostRelay
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak controller] _ in
                controller?.refreshMembership()
            }
            .store(in: &subscriptions)
        controller.$isMembershipAllowed
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshQuickSwitchRegistration()
            }
            .store(in: &subscriptions)
        controller.$trustedTargets
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshQuickSwitchRegistration()
            }
            .store(in: &subscriptions)
        controller.$activeTargetID
            .receive(on: RunLoop.main)
            .sink { [weak self] activeTargetID in
                self?.handleQuickSwitchActiveTargetChange(activeTargetID)
            }
            .store(in: &subscriptions)
        controller.$targetConnections
            .receive(on: RunLoop.main)
            .sink { [weak self] states in
                self?.handleQuickSwitchConnectionStates(states)
            }
            .store(in: &subscriptions)

        controller.start()
        isAvailable = true
        #else
        _ = membershipFeature
        _ = localeIdentifier
        #endif
    }

    deinit {
        #if canImport(SayAllHostRelay)
        quickSwitchRecorder.stop()
        quickSwitchMonitor.unregister()
        quickSwitchHUD.hide()
        controller?.stop()
        #endif
    }

    func updateLocaleIdentifier(_ identifier: String) {
        #if canImport(SayAllHostRelay)
        guard identifier != localeIdentifier else { return }
        localeIdentifier = identifier
        quickSwitchModel.errorMessage = nil
        refreshQuickSwitchRegistration()
        guard let controller, controller.pendingApproval == nil else { return }
        approvalPresenter = HostRelayApprovalPresenter(
            controller: controller,
            localization: HostRelayLocalization(localeIdentifier: identifier)
        )
        #endif
    }

    func connectionPanel(
        localeIdentifier: String,
        onOpenMembership: @escaping () -> Void
    ) -> AnyView? {
        #if canImport(SayAllHostRelay)
        guard let controller else { return nil }
        return AnyView(
            HostRelayConnectionPanel(
                controller: controller,
                localization: HostRelayLocalization(localeIdentifier: localeIdentifier),
                onOpenMembership: onOpenMembership,
                quickSwitch: quickSwitchModel
            )
        )
        #else
        _ = localeIdentifier
        _ = onOpenMembership
        return nil
        #endif
    }

    func configureTargetCallbacks(
        onButton: @escaping (RemoteButton, RemoteButtonPhase) -> Void,
        onButtonReset: @escaping () -> Void,
        onVoiceStart: @escaping (UInt64, @escaping (RemoteVoiceStartResult) -> Void) -> Void,
        onVoiceStop: @escaping (UInt64) -> Void,
        onAudio: @escaping ([Int16]) -> Void,
        onPointer: @escaping (PhonePointerEvent) -> PhonePointerEventResult
    ) {
        #if canImport(SayAllHostRelay)
        controller?.onTargetButton = { button, phase in
            guard let mappedButton = RemoteButton(rawValue: button.rawValue),
                  let mappedPhase = RemoteButtonPhase(rawValue: phase.rawValue)
            else { return }
            onButton(mappedButton, mappedPhase)
        }
        controller?.onTargetButtonReset = onButtonReset
        controller?.onTargetVoiceStart = { requestID, completion in
            onVoiceStart(requestID) { result in
                completion(Self.mapVoiceResult(result))
            }
        }
        controller?.onTargetVoiceStop = onVoiceStop
        controller?.onTargetAudio = onAudio
        controller?.onTargetPointer = { event in
            guard let mapped = Self.mapPointerEvent(event) else { return .unavailable }
            switch onPointer(mapped) {
            case .applied: return .applied
            case .permissionDenied: return .permissionDenied
            case .unavailable: return .unavailable
            }
        }
        #else
        _ = onButton
        _ = onButtonReset
        _ = onVoiceStart
        _ = onVoiceStop
        _ = onAudio
        _ = onPointer
        #endif
    }

    var isForwardingToRemoteTarget: Bool {
        #if canImport(SayAllHostRelay)
        controller?.isForwardingToRemoteTarget ?? false
        #else
        false
        #endif
    }

    @discardableResult
    func forwardButton(_ button: RemoteButton, phase: RemoteButtonPhase) -> Bool {
        #if canImport(SayAllHostRelay)
        guard let hostButton = HostRelayButton(rawValue: button.rawValue),
              let hostPhase = HostRelayButtonPhase(rawValue: phase.rawValue)
        else { return false }
        return controller?.forwardButton(hostButton, phase: hostPhase) ?? false
        #else
        _ = button
        _ = phase
        return false
        #endif
    }

    @discardableResult
    func forwardVoiceStart() -> Bool {
        #if canImport(SayAllHostRelay)
        return controller?.forwardVoiceStart() ?? false
        #else
        return false
        #endif
    }

    @discardableResult
    func forwardVoiceSamples(_ samples: [Int16]) -> Bool {
        #if canImport(SayAllHostRelay)
        return controller?.forwardAudio(samples) ?? false
        #else
        _ = samples
        return false
        #endif
    }

    func forwardVoiceStop() {
        #if canImport(SayAllHostRelay)
        controller?.forwardVoiceStop()
        #endif
    }

    @discardableResult
    func forwardTouchFeedback(_ feedback: SiriRemoteTouchFeedbackKind) -> Bool {
        #if canImport(SayAllHostRelay)
        guard let controller, controller.isForwardingToRemoteTarget else { return false }
        switch feedback {
        case let .pointerMoved(deltaX, deltaY, _):
            return controller.forwardPointer(.move(dx: deltaX, dy: deltaY))
        case let .scrolled(pixels, _):
            return controller.forwardPointer(.scroll(dx: 0, dy: pixels))
        case .clicked:
            let press = controller.forwardPointer(.button(.left, .press))
            let release = controller.forwardPointer(.button(.left, .release))
            return press && release
        }
        #else
        _ = feedback
        return false
        #endif
    }

    #if canImport(SayAllHostRelay)
    // MARK: - Quick switch

    private func refreshQuickSwitchRegistration() {
        guard let controller else { return }
        let shouldRegister = controller.isMembershipAllowed && !controller.trustedTargets.isEmpty
        guard shouldRegister else {
            quickSwitchMonitor.unregister()
            cancelQuickSwitchRecording()
            quickSwitchPendingTargetID = nil
            quickSwitchModel.errorMessage = nil
            return
        }
        guard quickSwitchMonitor.currentShortcut != quickSwitchShortcut else { return }
        if quickSwitchMonitor.register(quickSwitchShortcut) {
            if !quickSwitchModel.isRecording {
                quickSwitchModel.errorMessage = nil
            }
        } else {
            quickSwitchModel.errorMessage = quickSwitchLocalized("quick_switch.error.unavailable")
        }
    }

    private func toggleQuickSwitchRecording() {
        if quickSwitchModel.isRecording {
            finishQuickSwitchRecording()
            return
        }
        guard let controller,
              controller.isMembershipAllowed,
              !controller.trustedTargets.isEmpty
        else { return }
        quickSwitchModel.errorMessage = nil
        quickSwitchModel.isRecording = true
        quickSwitchRecorder.onKeyDown = { [weak self] event in
            self?.handleQuickSwitchRecording(event)
        }
        quickSwitchRecorder.start()
    }

    private func cancelQuickSwitchRecording() {
        quickSwitchRecorder.stop()
        quickSwitchRecorder.onKeyDown = nil
        quickSwitchModel.isRecording = false
    }

    private func finishQuickSwitchRecording() {
        cancelQuickSwitchRecording()
        quickSwitchModel.errorMessage = nil
        refreshQuickSwitchRegistration()
    }

    private func handleQuickSwitchRecording(_ event: NSEvent) {
        if event.keyCode == 53 {
            finishQuickSwitchRecording()
            return
        }
        let shortcut = CustomKeyboardShortcut(event: event)
        guard shortcut.isHostRelayQuickSwitchCombination else {
            quickSwitchModel.errorMessage = quickSwitchLocalized("quick_switch.error.combination")
            return
        }
        quickSwitchRecorder.stop()
        quickSwitchRecorder.onKeyDown = nil
        quickSwitchModel.isRecording = false
        guard quickSwitchMonitor.register(shortcut) else {
            quickSwitchModel.errorMessage = quickSwitchLocalized("quick_switch.error.unavailable")
            _ = quickSwitchMonitor.register(quickSwitchShortcut)
            return
        }
        quickSwitchShortcut = shortcut
        if let data = try? JSONEncoder().encode(shortcut) {
            defaults.set(data, forKey: Self.quickSwitchDefaultsKey)
        }
        quickSwitchModel.shortcutLabel = shortcut.hostRelayQuickSwitchLabel
        quickSwitchModel.errorMessage = nil
        AppLogger.shared.write(
            "HOST RELAY quick_switch_shortcut result=changed label=\(shortcut.hostRelayQuickSwitchLabel)"
        )
    }

    private func toggleTargetFromQuickSwitch() {
        guard let controller, !quickSwitchModel.isRecording else { return }
        switch controller.toggleTarget() {
        case .switchedToLocal:
            quickSwitchPendingTargetID = nil
            showQuickSwitchHUD("quick_switch.hud.local")
        case let .connecting(target):
            quickSwitchPendingTargetID = target.id
            showQuickSwitchHUD("quick_switch.hud.connecting", target.name)
        case let .unavailable(reason):
            quickSwitchPendingTargetID = nil
            showQuickSwitchHUD(
                "quick_switch.hud.failed",
                quickSwitchFailureText(reason)
            )
        }
    }

    private func handleQuickSwitchActiveTargetChange(_ activeTargetID: String?) {
        guard let pending = quickSwitchPendingTargetID,
              let activeTargetID else { return }
        quickSwitchPendingTargetID = nil
        guard activeTargetID == pending else { return }
        let name = controller?.trustedTargets.first(where: { $0.id == pending })?.name ?? pending
        showQuickSwitchHUD("quick_switch.hud.switched", name)
    }

    private func handleQuickSwitchConnectionStates(
        _ states: [String: HostRelayTargetConnectionState]
    ) {
        guard let pending = quickSwitchPendingTargetID,
              let state = states[pending] else { return }
        if state == .idle {
            quickSwitchPendingTargetID = nil
            return
        }
        guard case let .failed(reason) = state else { return }
        quickSwitchPendingTargetID = nil
        showQuickSwitchHUD(
            "quick_switch.hud.failed",
            quickSwitchFailureText(reason)
        )
    }

    private func quickSwitchFailureText(_ reason: String) -> String {
        let key: String
        switch reason {
        case "plus_required": key = "quick_switch.error.plus_required"
        case "no_target": key = "quick_switch.error.no_target"
        case "not_found": key = "quick_switch.error.not_found"
        case "connect_failed": key = "quick_switch.error.connect_failed"
        case "connection_lost": key = "quick_switch.error.connection_lost"
        case "receiving_disabled": key = "quick_switch.error.receiving_disabled"
        case "user_denied": key = "quick_switch.error.user_denied"
        case "denied": key = "quick_switch.error.denied"
        case "busy": key = "quick_switch.error.busy"
        case "identity_mismatch": key = "quick_switch.error.identity_mismatch"
        case "identity_invalid": key = "quick_switch.error.identity_invalid"
        default: key = "quick_switch.error.generic"
        }
        return quickSwitchLocalized(key)
    }

    private func quickSwitchLocalized(_ key: String) -> String {
        HostRelayLocalization(localeIdentifier: localeIdentifier).text(key)
    }

    private func showQuickSwitchHUD(_ key: String, _ argument: String? = nil) {
        let localization = HostRelayLocalization(localeIdentifier: localeIdentifier)
        let text = argument.map { localization.text(key, $0) } ?? localization.text(key)
        quickSwitchHUD.show(text)
    }

    private static func loadQuickSwitchShortcut(
        from defaults: UserDefaults
    ) -> CustomKeyboardShortcut? {
        guard let data = defaults.data(forKey: quickSwitchDefaultsKey),
              let shortcut = try? JSONDecoder().decode(CustomKeyboardShortcut.self, from: data),
              shortcut.isHostRelayQuickSwitchCombination
        else { return nil }
        return shortcut
    }

    private static func mapVoiceResult(_ result: HostRelayVoiceStartResult) -> RemoteVoiceStartResult {
        switch result {
        case .started: return .started
        case .busy: return .busy
        case .unavailable: return .unavailable
        }
    }

    private static func mapVoiceResult(_ result: RemoteVoiceStartResult) -> HostRelayVoiceStartResult {
        switch result {
        case .started: return .started
        case .busy: return .busy
        default: return .unavailable
        }
    }

    private static func mapPointerEvent(_ event: HostRelayPointerEvent) -> PhonePointerEvent? {
        switch event {
        case let .move(dx, dy):
            return .move(dx: dx, dy: dy)
        case let .button(button, phase):
            guard button == .left else { return nil }
            return .button(.left, phase == .press ? .press : .release)
        case let .scroll(dx, dy):
            return .scroll(dx: dx, dy: dy)
        }
    }
    #endif
}
