import AppKit
import SwiftUI

/// Dedicated Voice Input settings page.
///
/// The page owns the tool/mode guide and the voice-key controls that used to be
/// shown inside the Mapping page. It only sends public shortcuts through the
/// existing Fn-tap session; it never reads or edits a third-party app.
private struct VoiceToolActionFeedback: Equatable {
    let tool: VoiceInputTool
    let outcome: VoiceInputToolActionOutcome
}


private enum VoicePlanTone {
    case ok
    case info
    case warn
}

private struct VoicePlan {
    let tone: VoicePlanTone
    let title: String
    let detail: String
    let blocked: Bool
}

private struct VoiceInputSwitchHintCopy {
    let title: String
    let text: String
    let steps: [String]
    let openTool: VoiceInputTool?
}

private enum SwitchHintActionStyle: Equatable {
    case outlined
    case tinted
    case quiet
}

struct VoiceInputSettingsView: View {
    @ObservedObject var model: BridgeAppModel
    @ObservedObject var settings: AppSettings
    var onOpenMapping: () -> Void = {}
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var installation: [VoiceInputTool: VoiceInputToolInstallationState] = [:]
    @State private var runningTools: Set<VoiceInputTool> = []
    @State private var didEnsureFnTapMode = false
    @State private var accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
    @State private var toolActionFeedback: VoiceToolActionFeedback?
    @State private var availableInputSources: [SystemInputSource] = []
    @State private var currentInputSourceID: String?
    @State private var isInputSourceListExpanded = false
    @State private var switchHintState = VoiceInputSwitchHintState()
    @State private var didApplyScreenshotFixture = false
    @State private var voiceTestText = ""
    @FocusState private var isVoiceTestFieldFocused: Bool

    private let columnSpacing: CGFloat = 0
    private let contentPadding: CGFloat = 28
    private var designAccent: Color { Color(nsColor: .controlAccentColor) }
    private let designGreen = Color(red: 35 / 255, green: 122 / 255, blue: 53 / 255)
    private let designGreenSoft = Color(red: 233 / 255, green: 248 / 255, blue: 236 / 255)
    private let designWarn = Color(red: 125 / 255, green: 82 / 255, blue: 8 / 255)
    private let designWarnSoft = Color(red: 255 / 255, green: 243 / 255, blue: 220 / 255)
    private let designDanger = Color(red: 185 / 255, green: 28 / 255, blue: 28 / 255)

    private var adaptiveGreen: Color {
        colorScheme == .dark
            ? Color(red: 108 / 255, green: 214 / 255, blue: 141 / 255)
            : designGreen
    }

    private var adaptiveWarn: Color {
        colorScheme == .dark
            ? Color(red: 242 / 255, green: 184 / 255, blue: 94 / 255)
            : designWarn
    }

    private var adaptiveDanger: Color {
        colorScheme == .dark
            ? Color(red: 255 / 255, green: 105 / 255, blue: 97 / 255)
            : designDanger
    }

    private var greenSoft: Color {
        colorScheme == .dark ? Color(red: 24 / 255, green: 64 / 255, blue: 38 / 255) : designGreenSoft
    }

    private var warnSoft: Color {
        colorScheme == .dark ? Color(red: 64 / 255, green: 45 / 255, blue: 19 / 255) : designWarnSoft
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                pageHeader
                voiceTestCard
                switchHintCard
                guidePanel
            }
            .padding(.horizontal, contentPadding)
            .padding(.top, 24)
            .padding(.bottom, 30)
            .frame(maxWidth: 1110, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(Color(nsColor: .controlBackgroundColor).ignoresSafeArea())
        .onAppear {
            refreshSystemState(trigger: "appear")
            applyScreenshotFixtureIfNeeded()
            model.applyAutomaticInputSourceSwitchDefaultIfNeeded(
                currentInputSourceID: currentInputSourceID,
                availableInputSourceIDs: Set(availableInputSources.map(\.id))
            )
            normalizeLegacyVoiceInputModeIfNeeded()
            if !didEnsureFnTapMode {
                didEnsureFnTapMode = true
                if settings.voiceInputTool.requiresFunctionTap,
                   settings.voiceKeyMode == .function,
                   !settings.voiceFnTapModeEnabled,
                   !model.isStreaming {
                    model.setVoiceInputTool(settings.voiceInputTool)
                }
            }
            DispatchQueue.main.async {
                isVoiceTestFieldFocused = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemState(trigger: "foreground")
            normalizeLegacyVoiceInputModeIfNeeded()
            ensureFnTapModeIfAccessibilityGranted()
        }
        .onReceive(DistributedNotificationCenter.default().publisher(
            for: SystemInputSourceCatalog.enabledInputSourcesDidChangeNotification
        ).receive(on: RunLoop.main)) { _ in
            refreshInputSources(trigger: "enabled_sources_changed")
        }
        .onReceive(DistributedNotificationCenter.default().publisher(
            for: SystemInputSourceCatalog.selectedInputSourceDidChangeNotification
        ).receive(on: RunLoop.main)) { _ in
            refreshCurrentInputSource()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(
            for: NSWorkspace.didLaunchApplicationNotification
        )) { _ in
            refreshRunningTools()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(
            for: NSWorkspace.didTerminateApplicationNotification
        )) { _ in
            refreshRunningToolsAfterTermination()
        }
        .onChange(of: settings.voiceInputTool) { _ in
            isInputSourceListExpanded = false
            if settings.voiceInputTool != .other {
                switchHintState.clearTargetHint()
            }
        }
        .onChange(of: settings.voiceKeyMode) { _ in
            accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
        }
        .onChange(of: model.isVoiceTriggerShortcutEditingBlocked) { _ in
            normalizeLegacyVoiceInputModeIfNeeded()
        }
        .onChange(of: settings.automaticInputSourceSwitchEnabled) { _ in
            refreshInputSources(trigger: "auto_switch_toggle")
            if !settings.automaticInputSourceSwitchEnabled {
                isInputSourceListExpanded = false
                switchHintState.clearTargetHint()
            }
        }
    }

    private var visibleTools: [VoiceInputTool] {
        VoiceInputTool.pageTools()
    }

    private func installationState(for tool: VoiceInputTool) -> VoiceInputToolInstallationState {
        if let cached = installation[tool] {
            return cached
        }
        let state = VoiceInputToolActionService.availability(for: tool)
        return state
    }

    private func refreshRunningTools() {
        runningTools = Set(VoiceInputTool.allCases.filter { VoiceInputToolActionService.isRunning($0) })
    }

    private func refreshRunningToolsAfterTermination() {
        refreshRunningTools()
        if let feedback = toolActionFeedback,
           feedback.outcome == .applicationOpened,
           !runningTools.contains(feedback.tool) {
            toolActionFeedback = nil
        }
    }

    /// The custom trigger module is no longer shown; old configurations fall back
    /// to the standard Fn dictation mode when the voice-input page opens.
    private func normalizeLegacyVoiceInputModeIfNeeded() {
        guard settings.voiceInputTool == .typeless,
              settings.voiceInputMode == .custom,
              !model.isStreaming,
              !model.isVoiceTriggerShortcutEditingBlocked else { return }
        model.setVoiceInputMode(.dictation)
    }

    /// Re-applies Typeless' automatic Fn-tap setting after the user grants
    /// accessibility from System Settings while the page stays open.
    private func ensureFnTapModeIfAccessibilityGranted() {
        guard settings.voiceInputTool.requiresFunctionTap,
              settings.voiceKeyMode == .function,
              !settings.voiceFnTapModeEnabled,
              !model.isStreaming,
              KeyboardInjector.isAccessibilityTrusted else { return }
        model.setVoiceInputTool(settings.voiceInputTool)
    }

    private func refreshSystemState(trigger: String) {
        var updated: [VoiceInputTool: VoiceInputToolInstallationState] = [:]
        for tool in VoiceInputTool.allCases {
            updated[tool] = VoiceInputToolActionService.availability(for: tool)
        }
        installation = updated
        refreshRunningTools()
        accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
        refreshInputSources(trigger: trigger)

        if !settings.voiceInputTool.isVisibleInSettingsPage {
            model.setVoiceInputTool(.other)
        }
    }

    private func refreshInputSources(trigger: String) {
        let fixture = VoiceInputSettingsScreenshotFixture.current
        let sources = fixture?.inputSources ?? SystemInputSourceCatalog.selectableKeyboardSources()
        availableInputSources = sources
        if let fixtureID = fixture?.currentInputSourceID {
            currentInputSourceID = fixtureID
        } else if fixture?.inputSources == nil {
            currentInputSourceID = OnboardingInputSourceSwitcher.currentInputSourceID()
        }
        let targetAvailable: String
        if let targetID = settings.automaticInputSourceTargetID {
            targetAvailable = sources.contains { $0.id == targetID } ? "true" : "false"
        } else {
            targetAvailable = "none"
        }
        AppLogger.shared.write(
            "VOICE INPUT source_catalog refresh trigger=\(trigger) count=\(sources.count) " +
                "target_configured=\(settings.automaticInputSourceTargetID != nil) " +
                "target_available=\(targetAvailable)"
        )
    }

    private func refreshCurrentInputSource() {
        if let fixtureID = VoiceInputSettingsScreenshotFixture.current?.currentInputSourceID {
            currentInputSourceID = fixtureID
        } else {
            currentInputSourceID = OnboardingInputSourceSwitcher.currentInputSourceID()
        }
    }

    private func toggleAutomaticInputSourceSwitch() {
        if settings.automaticInputSourceSwitchEnabled {
            model.setAutomaticInputSourceSwitchEnabled(false)
            return
        }
        refreshInputSources(trigger: "auto_switch_prefill")
        model.setAutomaticInputSourceSwitchEnabled(
            true,
            currentInputSourceID: currentInputSourceID,
            availableInputSourceIDs: Set(availableInputSources.map(\.id))
        )
    }

    private var selectedRemoteProfile: RemoteDeviceProfile? {
        settings.selectedRemoteProfile
    }

    private var connectedRemoteModels: [XiaomiRemoteModel] {
        settings.remoteDeviceProfiles.compactMap { profile in
            model.isRemoteConnected(profile.id) ? profile.model : nil
        }
    }

    private var showsCurrentRemoteIndicator: Bool {
        RemoteDeviceFamily.requiresCurrentRemoteIndicator(forConnectedModels: connectedRemoteModels)
            && selectedRemoteProfile != nil
    }

    private var selectedRemoteFamilyTitle: String? {
        selectedRemoteProfile.map { localization.text($0.model.deviceFamily.localizationKey) }
    }

    private var selectedRemoteConnected: Bool {
        guard let profile = selectedRemoteProfile else { return false }
        return model.isRemoteConnected(profile.id)
    }

    private var selectedRemoteIsChromecast: Bool {
        selectedRemoteProfile?.model.isChromecastRemote == true
    }

    private var remoteSupportsHold: Bool {
        selectedRemoteConnected
    }

    private var remoteSupportsNativeTap: Bool {
        guard selectedRemoteConnected else { return false }
        if selectedRemoteIsChromecast {
            return model.effectiveChromecastVoiceMode == .toggle
        }
        return model.selectedRemoteVoiceCapabilities.supportsToggleVoiceRecording
    }

    private var remoteSupportsSimulatedTap: Bool {
        selectedRemoteConnected && !remoteSupportsNativeTap
    }

    private var selectedToolName: String {
        localizedName(settings.voiceInputTool)
    }

    private func shortKeyName(_ mode: VoiceKeyMode) -> String {
        localization.text(mode.shortLocalizationKey)
    }

    private var currentShortKeyName: String {
        shortKeyName(settings.voiceKeyMode)
    }

    private var selectedToolInstalled: Bool {
        let state = installationState(for: settings.voiceInputTool)
        return state == .installed || (settings.voiceInputTool == .other && state == .manual)
    }

    private var needsFnTapPermission: Bool {
        settings.voiceKeyMode == .function &&
            (settings.voiceInputTool.requiresFunctionTap || settings.voiceFnTapModeEnabled)
    }

    private var headerSubtitle: String {
        if installationState(for: settings.voiceInputTool) == .notInstalled {
            return String(format: localization.text("voice_input.header.missing"), selectedToolName)
        }
        if settings.usesRestoredFnTap {
            return String(format: localization.text("voice_input.header.toggle"), selectedToolName)
        }
        switch settings.voiceInputTool {
        case .typeless:
            return localization.text("voice_input.header.typeless")
        case .other:
            return localization.text("voice_input.header.other")
        default:
            return String(format: localization.text("voice_input.header.hold"), selectedToolName)
        }
    }

    private var triggerTitle: String {
        switch settings.voiceInputTool {
        case .typeless:
            return localization.text("voice_input.trigger.title.typeless")
        case .other:
            return localization.text("voice_input.trigger.title.other")
        default:
            return String(format: localization.text("voice_input.trigger.title.hold"), selectedToolName)
        }
    }

    private var triggerDetail: String {
        switch settings.voiceInputTool {
        case .typeless:
            return localization.text("voice_input.trigger.hint.typeless")
        case .other:
            return String(format: localization.text("voice_input.trigger.hint.hold"), selectedToolName)
        default:
            return String(format: localization.text("voice_input.trigger.hint.hold"), selectedToolName)
        }
    }

    private var stepsHint: String {
        if !selectedToolInstalled {
            return localization.text("voice_input.steps.hint.missing")
        }
        if !selectedRemoteConnected {
            return localization.text("voice_input.steps.hint.blocked")
        }
        if settings.usesRestoredFnTap || settings.voiceInputTool == .typeless {
            return remoteSupportsNativeTap
                ? localization.text("voice_input.steps.hint.native_tap")
                : String(format: localization.text("voice_input.steps.hint.typeless_sim"), currentShortKeyName)
        }
        return localization.text("voice_input.steps.hint.hold")
    }

    private var voicePlan: VoicePlan {
        if !selectedRemoteConnected {
            return VoicePlan(
                tone: .warn,
                title: localization.text("voice_input.capability.no_remote.title"),
                detail: localization.text("voice_input.capability.no_remote.detail"),
                blocked: true
            )
        }
        if settings.usesRestoredFnTap || settings.voiceInputTool == .typeless {
            if remoteSupportsNativeTap {
                return VoicePlan(
                    tone: .ok,
                    title: localization.text("voice_input.capability.native.title"),
                    detail: localization.text("voice_input.capability.native.detail"),
                    blocked: false
                )
            }
            return VoicePlan(
                tone: .info,
                title: localization.text("voice_input.capability.hold.title"),
                detail: String(
                    format: localization.text("voice_input.capability.sim.detail"),
                    currentShortKeyName
                ),
                blocked: false
            )
        }
        switch settings.voiceInputTool {
        case .other:
            return VoicePlan(
                tone: .ok,
                title: localization.text("voice_input.capability.hold.title"),
                detail: localization.text("voice_input.capability.hold.detail"),
                blocked: false
            )
        default:
            if remoteSupportsHold {
                return VoicePlan(
                    tone: .ok,
                    title: localization.text("voice_input.capability.hold.title"),
                    detail: localization.text("voice_input.capability.hold.detail"),
                    blocked: false
                )
            }
            return VoicePlan(
                tone: .warn,
                title: localization.text("voice_input.capability.no_hold.title"),
                detail: String(
                    format: localization.text("voice_input.capability.no_hold.detail"),
                    selectedToolName
                ),
                blocked: true
            )
        }
    }

    private func selectTool(_ tool: VoiceInputTool) {
        guard !model.isVoiceTriggerShortcutEditingBlocked else { return }
        let previousTool = settings.voiceInputTool
        model.setVoiceInputTool(tool)
        guard settings.voiceInputTool == tool, previousTool != tool else { return }
        toolActionFeedback = nil
        presentSwitchHint(.tool(previous: previousTool, current: tool))
    }

    private func presentSwitchHint(_ hint: VoiceInputSwitchHint) {
        if switchHintState.present(hint) {
            logSwitchHint(hint, phase: "presented")
        } else {
            logSwitchHint(hint, phase: "suppressed", reason: "already_dismissed")
        }
    }

    private func toggleSwitchHintExpansion(_ hint: VoiceInputSwitchHint) {
        guard let expanded = switchHintState.toggleExpanded() else { return }
        logSwitchHint(hint, phase: expanded ? "expanded" : "collapsed")
    }

    private func dismissSwitchHint(_ hint: VoiceInputSwitchHint, reason: String) {
        guard switchHintState.dismiss() != nil else { return }
        logSwitchHint(hint, phase: "dismissed", reason: reason)
    }

    private func logSwitchHint(
        _ hint: VoiceInputSwitchHint,
        phase: String,
        reason: String? = nil
    ) {
        var line = "VOICE INPUT switch_hint phase=\(phase) kind=\(hint.logKind)"
        if let previous = hint.previousTool {
            line += " previous_tool=\(previous.rawValue)"
        }
        if let current = hint.currentTool {
            line += " current_tool=\(current.rawValue)"
        }
        if let reason {
            line += " reason=\(reason)"
        }
        AppLogger.shared.write(line)
    }

    private func switchHintCopy(for hint: VoiceInputSwitchHint) -> VoiceInputSwitchHintCopy {
        let keyName = currentShortKeyName
        switch hint {
        case let .tool(previous, _):
            switch previous {
            case .vokie:
                return VoiceInputSwitchHintCopy(
                    title: localization.text("voice_input.switch_hint.vokie.title"),
                    text: String(
                        format: localization.text("voice_input.switch_hint.vokie.text"),
                        keyName
                    ),
                    steps: [
                        localization.text("voice_input.switch_hint.vokie.step1"),
                        String(
                            format: localization.text("voice_input.switch_hint.vokie.step2"),
                            keyName
                        )
                    ],
                    openTool: .vokie
                )
            case .typeless:
                return VoiceInputSwitchHintCopy(
                    title: localization.text("voice_input.switch_hint.typeless.title"),
                    text: String(
                        format: localization.text("voice_input.switch_hint.typeless.text"),
                        keyName
                    ),
                    steps: [
                        localization.text("voice_input.switch_hint.typeless.step1"),
                        String(
                            format: localization.text("voice_input.switch_hint.typeless.step2"),
                            keyName
                        ),
                        localization.text("voice_input.switch_hint.typeless.step3")
                    ],
                    openTool: .typeless
                )
            default:
                return VoiceInputSwitchHintCopy(
                    title: localization.text("voice_input.switch_hint.other.title"),
                    text: String(
                        format: localization.text("voice_input.switch_hint.other.text"),
                        keyName
                    ),
                    steps: [
                        localization.text("voice_input.switch_hint.other.step1"),
                        String(
                            format: localization.text("voice_input.switch_hint.other.step2"),
                            keyName
                        )
                    ],
                    openTool: nil
                )
            }
        case let .targetInputSource(_, _, previousName):
            return VoiceInputSwitchHintCopy(
                title: String(
                    format: localization.text("voice_input.switch_hint.target.title"),
                    previousName
                ),
                text: String(
                    format: localization.text("voice_input.switch_hint.target.text"),
                    previousName,
                    keyName
                ),
                steps: [
                    String(
                        format: localization.text("voice_input.switch_hint.target.step1"),
                        previousName
                    ),
                    String(
                        format: localization.text("voice_input.switch_hint.target.step2"),
                        keyName
                    )
                ],
                openTool: nil
            )
        }
    }

    private func applyScreenshotFixtureIfNeeded() {
        guard !didApplyScreenshotFixture,
              let fixture = VoiceInputSettingsScreenshotFixture.current else { return }
        didApplyScreenshotFixture = true
        if let previousTool = fixture.previousToolForHint,
           previousTool != settings.voiceInputTool {
            let hint = VoiceInputSwitchHint.tool(
                previous: previousTool,
                current: settings.voiceInputTool
            )
            if switchHintState.present(hint), fixture.expandsHint {
                _ = switchHintState.toggleExpanded()
            }
        } else if let previousTargetName = fixture.previousTargetNameForHint {
            let hint = VoiceInputSwitchHint.targetInputSource(
                previousID: fixture.currentInputSourceID ?? "screenshot.source.previous",
                currentID: fixture.targetInputSourceID ?? "screenshot.source.current",
                previousName: previousTargetName
            )
            if switchHintState.present(hint), fixture.expandsHint {
                _ = switchHintState.toggleExpanded()
            }
        }
        if fixture.expandsInputSourceList {
            refreshInputSources(trigger: "menu_open")
            isInputSourceListExpanded = true
        }
    }

    private var pageHeader: some View {
        HStack(alignment: .bottom, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: localization.text("voice_input.title"))
                    .font(.system(size: 24, weight: .semibold))
                Text(headerSubtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if showsCurrentRemoteIndicator, let selectedRemoteFamilyTitle {
                currentRemoteIndicator(selectedRemoteFamilyTitle)
            }
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 4)
    }

    private func currentRemoteIndicator(_ familyTitle: String) -> some View {
        let connected = selectedRemoteConnected
        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(connected ? adaptiveGreen : Color.secondary.opacity(0.55))
                    .frame(width: 6, height: 6)
                Text(verbatim: localization.text("voice_input.current_remote.label"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(verbatim: familyTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(connected ? designAccent : .secondary)
                if !connected {
                    Text(verbatim: localization.text("voice_input.current_remote.disconnected"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(width: 1, height: 14)
            Button(action: onOpenMapping) {
                Text(verbatim: localization.text("voice_input.current_remote.switch"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(designAccent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            Color.primary.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        }
        .fixedSize()
    }

    private var voiceTestCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(designAccent)
                .frame(width: 34, height: 34)
                .background(
                    designAccent.opacity(colorScheme == .dark ? 0.18 : 0.10),
                    in: Circle()
                )
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: localization.text("voice_input.test.title"))
                    .font(.system(size: 13.5, weight: .semibold))
                ZStack(alignment: .trailing) {
                    TextField(
                        "",
                        text: $voiceTestText,
                        prompt: Text(verbatim: localization.text(settings.usesRestoredFnTap
                            ? "voice_input.test.toggle" : "voice_input.test.placeholder")),
                        axis: .vertical
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(1...3)
                    .focused($isVoiceTestFieldFocused)
                    .padding(.leading, 12)
                    .padding(.trailing, voiceTestText.isEmpty ? 12 : 34)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(
                                isVoiceTestFieldFocused
                                    ? designAccent.opacity(0.65)
                                    : designAccent.opacity(0.22),
                                lineWidth: isVoiceTestFieldFocused ? 1.5 : 1
                            )
                    }
                    .accessibilityLabel(Text(verbatim: localization.text("voice_input.test.field_label")))
                    if !voiceTestText.isEmpty {
                        Button {
                            voiceTestText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 6)
                        .help(Text(verbatim: localization.text("voice_input.test.clear")))
                        .accessibilityLabel(Text(verbatim: localization.text("voice_input.test.clear")))
                    }
                }
            }
        }
        .padding(14)
        .background(
            LinearGradient(
                colors: [
                    designAccent.opacity(colorScheme == .dark ? 0.14 : 0.065),
                    Color(nsColor: .controlBackgroundColor)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(designAccent.opacity(colorScheme == .dark ? 0.25 : 0.18), lineWidth: 1)
        }
    }

    @ViewBuilder
    private var switchHintCard: some View {
        if let hint = switchHintState.activeHint {
            let copy = switchHintCopy(for: hint)
            let expanded = switchHintState.isExpanded
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(designAccent)
                        .frame(width: 26, height: 26)
                        .background(
                            designAccent.opacity(colorScheme == .dark ? 0.22 : 0.10),
                            in: Circle()
                        )
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(copy.title)
                            .font(.system(size: 13, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                        Text(copy.text)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 6) {
                        if let openTool = copy.openTool,
                           installationState(for: openTool) == .installed {
                            switchHintActionButton(
                                title: String(
                                    format: localization.text("voice_input.settings.open_app"),
                                    localizedName(openTool)
                                ),
                                style: .outlined
                            ) {
                                activateTool(openTool)
                            }
                        }
                        switchHintActionButton(
                            title: localization.text(
                                expanded
                                    ? "voice_input.switch_hint.hide_steps"
                                    : "voice_input.switch_hint.show_steps"
                            ),
                            style: .tinted
                        ) {
                            toggleSwitchHintExpansion(hint)
                        }
                        Button {
                            dismissSwitchHint(hint, reason: "close")
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(Text(verbatim: localization.text("voice_input.switch_hint.close")))
                        .accessibilityLabel(Text(verbatim: localization.text("voice_input.switch_hint.close")))
                    }
                    .fixedSize()
                }
                if expanded {
                    Divider()
                        .padding(.top, 9)
                        .padding(.bottom, 8)
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(copy.steps.enumerated()), id: \.offset) { index, step in
                            HStack(alignment: .top, spacing: 8) {
                                Text(verbatim: "\(index + 1)")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(designAccent)
                                    .frame(width: 16, height: 16)
                                    .background(designAccent.opacity(0.13), in: Circle())
                                Text(step)
                                    .font(.system(size: 12))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.leading, 36)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                designAccent.opacity(colorScheme == .dark ? 0.12 : 0.055),
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(designAccent.opacity(colorScheme == .dark ? 0.24 : 0.22), lineWidth: 1)
            }
        }
    }

    private func switchHintActionButton(
        title: String,
        style: SwitchHintActionStyle,
        action: @escaping () -> Void
    ) -> some View {
        let foreground: Color = switch style {
        case .outlined, .tinted: designAccent
        case .quiet: .secondary
        }
        let background: Color = switch style {
        case .outlined, .quiet: .clear
        case .tinted: designAccent.opacity(colorScheme == .dark ? 0.20 : 0.12)
        }
        return Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(foreground)
                .padding(.horizontal, style == .quiet ? 7 : 9)
                .padding(.vertical, 5)
                .background(background, in: RoundedRectangle(cornerRadius: 7))
                .overlay {
                    switch style {
                    case .outlined:
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(designAccent.opacity(0.42), lineWidth: 1)
                    case .tinted, .quiet:
                        EmptyView()
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private var voiceKeySection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: localization.text("voice_input.voice_key.title"))
                .font(.system(size: 13, weight: .semibold))
            voiceKeyModeRows

            if settings.voiceKeyMode != .function, settings.voiceInputTool.requiresFunctionTap {
                compactNotice(
                    tone: .warning,
                    title: localization.text("voice_input.voice_key.fn_required.title"),
                    detail: localization.text("voice_input.voice_key.fn_required.detail"),
                    actionTitle: localization.text("voice_input.voice_key.fn_required.action")
                ) {
                    model.setVoiceKeyMode(.function)
                }
            }

            if (settings.voiceKeyMode.requiresAccessibility || needsFnTapPermission),
               !accessibilityGranted {
                compactNotice(
                    tone: .warning,
                    title: localization.text("voice_input.permission.title"),
                    detail: localization.text(
                        needsFnTapPermission
                            ? "voice_input.permission.fn_tap_detail"
                            : "voice_input.permission.detail"
                    ),
                    actionTitle: localization.text("voice_input.permission.action")
                ) {
                    model.requestAccessibilityPermission(source: .settings)
                    accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
                }
            }

            if model.isChromecastVoiceRemoteAvailable {
                Divider()
                chromecastVoiceModeControl
            }

        }
    }

    private var voiceKeyModeRows: some View {
        VStack(alignment: .leading, spacing: 4) {
            voiceKeyModeRow([.function], single: true)
            voiceKeyModeRow([.leftCommand, .rightCommand])
            voiceKeyModeRow([.leftOption, .rightOption])
        }
    }

    private func voiceKeyModeRow(_ modes: [VoiceKeyMode], single: Bool = false) -> some View {
        Group {
            if single, let mode = modes.first {
                GeometryReader { proxy in
                    HStack(spacing: 4) {
                        voiceKeyModeButton(mode)
                            .frame(width: max(0, (proxy.size.width - 4) / 2))
                    }
                }
                .frame(height: 28)
            } else {
                HStack(spacing: 4) {
                    ForEach(modes) { mode in
                        voiceKeyModeButton(mode)
                    }
                }
            }
        }
    }

    private func voiceKeyModeButton(_ mode: VoiceKeyMode) -> some View {
        let selected = settings.voiceKeyMode == mode
        let blocked = model.isVoiceTriggerShortcutEditingBlocked
        return Button {
            model.setVoiceKeyMode(mode)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: mode.triggerSymbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .accessibilityHidden(true)
                Text(verbatim: localization.text(mode.shortLocalizationKey))
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(selected ? designAccent : .secondary)
            .frame(maxWidth: .infinity, minHeight: 28)
            .background(
                selected ? designAccent.opacity(0.10) : Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 7)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .stroke(
                        selected ? designAccent.opacity(0.55) : Color(nsColor: .separatorColor),
                        lineWidth: 1
                    )
            }
            .opacity(blocked ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .disabled(blocked)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private enum CompactNoticeTone {
        case warning
        case tip
    }

    private func compactNotice(
        tone: CompactNoticeTone,
        title: String,
        detail: String,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        let tint = tone == .warning ? adaptiveWarn : designAccent
        let background = tone == .warning ? warnSoft : designAccent.opacity(0.07)
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: tone == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tone == .warning ? adaptiveWarn : .primary)
                Text(verbatim: detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Button(actionTitle, action: action)
                .compatibilityButtonStyle(.standard)
                .controlSize(.small)
                .font(.system(size: 12))
        }
        .padding(9)
        .background(background, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(tint.opacity(0.28), lineWidth: 1)
        }
    }

    private var guidePanel: some View {
        HStack(alignment: .top, spacing: columnSpacing) {
            toolColumn
            columnDivider
            triggerColumn
            columnDivider
            instructionsColumn
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        }
    }

    private var columnDivider: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .padding(.vertical, 2)
    }

    private var toolColumn: some View {
        VStack(alignment: .leading, spacing: 16) {
            columnHeader(
                number: 1,
                title: localization.text("voice_input.column.tool.title"),
                detail: localization.text("voice_input.column.tool.detail")
            )
            VStack(spacing: 9) {
                ForEach(visibleTools) { tool in
                    toolButton(tool)
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 24)
        .padding(.bottom, 26)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func toolButton(_ tool: VoiceInputTool) -> some View {
        let selected = settings.voiceInputTool == tool
        let blocked = model.isVoiceTriggerShortcutEditingBlocked
        return Button {
            selectTool(tool)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .stroke(selected ? designAccent : Color.secondary.opacity(0.5), lineWidth: selected ? 4 : 1.5)
                    .frame(width: 14, height: 14)
                    .background(Circle().fill(Color(nsColor: .controlBackgroundColor)))
                    .padding(.top, 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: localization.text(tool.titleKey))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(verbatim: localization.text(selected && tool == .other && settings.usesRestoredFnTap
                        ? "onboarding.gesture.toggle" : tool.detailKey))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if selected, tool.isApplication {
                    VStack(alignment: .trailing, spacing: 6) {
                        toolStatusBadge(tool)
                        if showsWebsiteLink(for: tool) {
                            Color.clear
                                .frame(width: 24, height: 16)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? designAccent.opacity(0.07) : Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 13)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .stroke(selected ? designAccent.opacity(0.55) : Color(nsColor: .separatorColor), lineWidth: 1)
            }
            .shadow(color: selected ? designAccent.opacity(0.10) : .clear, radius: 3, y: 1)
            .opacity(blocked ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .disabled(blocked)
        .overlay(alignment: .bottomTrailing) {
            if showsWebsiteLink(for: tool), let website = tool.websiteURL {
                Link(destination: website) {
                    Text(verbatim: localization.text("voice_input.website"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(designAccent)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localization.text("voice_input.website"))
                .disabled(blocked)
                .opacity(blocked ? 0.55 : 1)
                .padding(.trailing, 12)
                .padding(.bottom, 8)
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func showsWebsiteLink(for tool: VoiceInputTool) -> Bool {
        settings.voiceInputTool == tool &&
            tool.isApplication &&
            tool.websiteURL != nil &&
            installationState(for: tool) == .installed
    }

    @ViewBuilder
    private func toolStatusBadge(_ tool: VoiceInputTool) -> some View {
        let state = installationState(for: tool)
        switch state {
        case .installed:
            if runningTools.contains(tool) {
                statusChip(localization.text("voice_input.tool.status.opened"), tone: .ok)
            } else {
                statusChip(localization.text("voice_input.tool.status.not_opened"), tone: .danger)
            }
        case .notInstalled:
            statusChip(localization.text("voice_input.tool.status.not_installed"), tone: .neutral)
        case .manual:
            EmptyView()
        }
    }

    private var triggerColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            columnHeader(
                number: 2,
                title: triggerTitle,
                detail: triggerDetail
            )
            if selectedToolInstalled {
                voiceKeySection
            }
            if selectedToolInstalled {
                if settings.usesRestoredFnTap {
                    Button(localization.text("voice_input.legacy.use_hold")) { model.useHoldForRestoredTap() }
                        .disabled(model.isVoiceTriggerShortcutEditingBlocked)
                }
                if settings.voiceInputTool == .other {
                    automaticInputSourceCard
                } else if settings.voiceInputTool == .typeless {
                    typelessModeCards
                } else {
                    Text(verbatim: localization.text(settings.usesRestoredFnTap
                        ? "voice_input.vokie.toggle" : "voice_input.vokie.hold"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    capabilityCard
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 24)
        .padding(.bottom, 26)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var automaticInputSourceTargetName: String? {
        guard let id = settings.automaticInputSourceTargetID else { return nil }
        return availableInputSources.first(where: { $0.id == id })?.name
    }

    private var selectedVoiceInputMethodName: String {
        if settings.automaticInputSourceSwitchEnabled,
           let name = automaticInputSourceTargetName {
            return name
        }
        return localization.text("voice_input.auto_switch.target_label")
    }

    private var automaticInputSourceShortcutHint: String {
        let targetName: String
        if let name = automaticInputSourceTargetName {
            targetName = name
        } else if settings.automaticInputSourceTargetID == nil {
            targetName = localization.text("voice_input.auto_switch.target_label")
        } else {
            targetName = localization.text("voice_input.auto_switch.shortcut_hint_unavailable_target")
        }
        let keyName = currentShortKeyName
        if settings.usesRestoredFnTap {
            return String(format: localization.text("voice_input.steps.toggle_shortcut"), targetName)
        }
        return String(
            format: localization.text("voice_input.auto_switch.shortcut_hint"),
            targetName,
            keyName,
            keyName
        )
    }

    private var currentInputSourceDisplayName: String {
        if let override = VoiceInputSettingsScreenshotFixture.current?.currentInputSourceNameOverride {
            return override
        }
        guard let id = currentInputSourceID,
              let source = availableInputSources.first(where: { $0.id == id })
        else {
            return localization.text("voice_input.auto_switch.current_unknown")
        }
        return source.name
    }

    private func selectInputSource(_ source: SystemInputSource) {
        let previousID = settings.automaticInputSourceTargetID
        let previousName = automaticInputSourceTargetName
        model.setAutomaticInputSourceTargetID(source.id)
        isInputSourceListExpanded = false
        guard let previousID, previousID != source.id else { return }
        let fallbackName = localization.text("voice_input.switch_hint.target.fallback_name")
        presentSwitchHint(.targetInputSource(
            previousID: previousID,
            currentID: source.id,
            previousName: previousName ?? fallbackName
        ))
    }

    private var automaticInputSourceTargetAvailable: Bool {
        guard let id = settings.automaticInputSourceTargetID else { return false }
        return availableInputSources.contains(where: { $0.id == id })
    }

    private var automaticInputSourceCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: localization.text("voice_input.auto_switch.title"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                Button {
                    toggleAutomaticInputSourceSwitch()
                } label: {
                    Capsule()
                        .fill(
                            settings.automaticInputSourceSwitchEnabled
                                ? designAccent
                                : Color.secondary.opacity(0.25)
                        )
                        .frame(width: 34, height: 20)
                        .overlay(alignment: settings.automaticInputSourceSwitchEnabled ? .trailing : .leading) {
                            Circle()
                                .fill(.white)
                                .frame(width: 16, height: 16)
                                .shadow(color: .black.opacity(0.16), radius: 1, y: 1)
                                .padding(2)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localization.text("voice_input.auto_switch.title"))
                .accessibilityValue(
                    settings.automaticInputSourceSwitchEnabled
                        ? autoSwitchStatusText
                        : localization.text("voice_input.auto_switch.off_hint")
                )
                .disabled(model.isVoiceTriggerShortcutEditingBlocked)
            }

            Divider()

            HStack(alignment: .top, spacing: 8) {
                Text(verbatim: localization.text("voice_input.auto_switch.current"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                HStack(alignment: .top, spacing: 5) {
                    Circle()
                        .fill(designAccent)
                        .frame(width: 6, height: 6)
                        .padding(.top, 4.5)
                    Text(currentInputSourceDisplayName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .layoutPriority(1)
            }
            .accessibilityElement(children: .combine)

            HStack(alignment: .top, spacing: 8) {
                Text(verbatim: localization.text("voice_input.auto_switch.target_label"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.top, 7)
                if settings.automaticInputSourceSwitchEnabled {
                    VStack(alignment: .leading, spacing: 4) {
                        Button {
                            if !isInputSourceListExpanded {
                                refreshInputSources(trigger: "menu_open")
                            }
                            isInputSourceListExpanded.toggle()
                        } label: {
                            HStack(spacing: 6) {
                                Text(
                                    automaticInputSourceTargetName
                                        ?? (settings.automaticInputSourceTargetID == nil
                                            ? localization.text("voice_input.auto_switch.placeholder")
                                            : localization.text("voice_input.auto_switch.unavailable"))
                                )
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(
                                    automaticInputSourceTargetAvailable || settings.automaticInputSourceTargetID == nil
                                        ? Color.primary : adaptiveWarn
                                )
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .rotationEffect(.degrees(isInputSourceListExpanded ? 180 : 0))
                            }
                            .padding(.horizontal, 9)
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .background(
                                Color(nsColor: .textBackgroundColor),
                                in: RoundedRectangle(cornerRadius: 7)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(
                                        automaticInputSourceTargetAvailable || settings.automaticInputSourceTargetID == nil
                                            ? Color(nsColor: .separatorColor)
                                            : adaptiveWarn.opacity(0.55),
                                        lineWidth: 1
                                    )
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(localization.text("voice_input.auto_switch.target_label"))
                        .accessibilityValue(
                            automaticInputSourceTargetName
                                ?? (settings.automaticInputSourceTargetID == nil
                                    ? localization.text("voice_input.auto_switch.placeholder")
                                    : localization.text("voice_input.auto_switch.unavailable"))
                        )
                        .accessibilityAddTraits(isInputSourceListExpanded ? .isSelected : [])

                        if isInputSourceListExpanded {
                            inputSourceDropdownList
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        Text(verbatim: localization.text("voice_input.auto_switch.disabled_target"))
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 4)
                        Image(systemName: "lock")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 9)
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .background(
                        Color(nsColor: .controlBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 7)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                    }
                }
            }

            if settings.automaticInputSourceSwitchEnabled {
                Toggle(isOn: Binding(
                    get: { settings.restorePreviousInputSourceEnabled },
                    set: { model.setRestorePreviousInputSourceEnabled($0) }
                )) {
                    Text(verbatim: localization.text("voice_input.auto_switch.restore"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)

                if automaticInputSourceNeedsAttention {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 11, weight: .medium))
                        Text(autoSwitchStatusText)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(adaptiveWarn)
                }
            }

            Text(attributedInstruction(automaticInputSourceShortcutHint))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(
                    automaticInputSourceNeedsAttention
                        ? adaptiveWarn.opacity(0.35)
                        : Color(nsColor: .separatorColor),
                    lineWidth: 1
                )
        }
        .opacity(model.isVoiceTriggerShortcutEditingBlocked ? 0.55 : 1)
        .disabled(model.isVoiceTriggerShortcutEditingBlocked)
    }

    private var inputSourceDropdownList: some View {
        VStack(alignment: .leading, spacing: 1) {
            if availableInputSources.isEmpty {
                Text(verbatim: localization.text("voice_input.auto_switch.empty"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            } else {
                ForEach(availableInputSources) { source in
                    let selected = source.id == settings.automaticInputSourceTargetID
                    Button {
                        selectInputSource(source)
                    } label: {
                        HStack(spacing: 8) {
                            Text(emphasizedText(source.name))
                                .font(.system(size: 12))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 24)
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            selected ? designAccent.opacity(0.10) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(.top, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 1)
        }
    }

    private var automaticInputSourceNeedsAttention: Bool {
        settings.automaticInputSourceSwitchEnabled &&
            (!automaticInputSourceTargetAvailable || model.automaticInputSourceSwitchFailed)
    }

    private var autoSwitchStatusText: String {
        if settings.automaticInputSourceTargetID == nil {
            return localization.text("voice_input.auto_switch.no_target")
        }
        if !automaticInputSourceTargetAvailable {
            return localization.text("voice_input.auto_switch.unavailable_hint")
        }
        if model.automaticInputSourceSwitchFailed {
            return localization.text("voice_input.auto_switch.failed_hint_target_label")
        }
        return localization.text("voice_input.auto_switch.ready")
    }

    private var capabilityCard: some View {
        let plan = voicePlan
        let tint: Color = plan.tone == .ok
            ? adaptiveGreen
            : plan.tone == .info ? designAccent : adaptiveWarn
        let background: Color = plan.tone == .ok
            ? greenSoft
            : plan.tone == .info ? designAccent.opacity(0.07) : warnSoft
        let icon = plan.tone == .ok ? "checkmark" : plan.tone == .info ? "info" : "exclamationmark"
        return HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 18, height: 18)
                .background(tint.opacity(0.12), in: Circle())
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(plan.title)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(plan.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(tint.opacity(0.25), lineWidth: 1)
        }
    }

    @ViewBuilder
    private var toolAvailabilityCard: some View {
        let tool = settings.voiceInputTool
        let state = installationState(for: tool)
        let toolName = localizedName(tool)
        let needsOpen = tool.isApplication && !runningTools.contains(tool)
        switch state {
        case .notInstalled:
            HStack(alignment: .top, spacing: 8) {
                statusChip(localization.text("voice_input.tool.status.not_installed"), tone: .warn)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: localization.text("voice_input.tool.unavailable.title"), toolName))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(String(
                        format: localization.text("voice_input.tool.unavailable.app_detail"),
                        toolName
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                if let website = tool.websiteURL {
                    Button(localization.text("voice_input.tool.install")) {
                        NSWorkspace.shared.open(website)
                    }
                    .compatibilityButtonStyle(.standard)
                    .controlSize(.small)
                    .font(.system(size: 12))
                }
            }
            .padding(10)
            .background(warnSoft, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(adaptiveWarn.opacity(0.25), lineWidth: 1)
            }
        case .installed:
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .center, spacing: 8) {
                    statusChip(
                        localization.text(
                            runningTools.contains(tool)
                                ? "voice_input.tool.status.opened"
                                : "voice_input.tool.status.installed"
                        ),
                        tone: .ok
                    )
                    Spacer(minLength: 6)
                    if tool.isApplication {
                        toolPrimaryButton(
                            String(
                                format: localization.text("voice_input.settings.open_app"),
                                toolName
                            ),
                            isWarning: needsOpen
                        ) {
                            activateTool(tool)
                        }
                    }
                }
                Text(statusDetailText(for: tool, toolName: toolName))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let feedback = toolActionFeedback, feedback.tool == tool,
                   feedback.outcome == .failed || feedback.outcome == .unavailable {
                    Text(String(
                        format: localization.text(
                            feedback.outcome == .failed
                                ? "voice_input.tool.activate.failed"
                                : "voice_input.tool.activate.unavailable"
                        ),
                        toolName
                    ))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(adaptiveDanger)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if tool.isApplication && tool.settingsDestination == .applicationOnly {
                    Text(String(
                        format: localization.text("voice_input.settings.app_only_hint"),
                        toolName
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
            }
        case .manual:
            VStack(alignment: .leading, spacing: 2) {
                Text(toolName)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(localization.text("voice_input.tool.other.manual_detail"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
            }
        }
    }

    private func toolPrimaryButton(
        _ title: String,
        isWarning: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let warningColor = adaptiveDanger
        return Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isWarning ? warningColor : .primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    isWarning ? warningColor.opacity(0.10) : Color.primary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(
                            isWarning ? warningColor.opacity(0.55) : Color(nsColor: .separatorColor),
                            lineWidth: 1
                        )
                }
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private enum StatusChipTone {
        case ok
        case warn
        case danger
        case neutral
    }

    private func statusChip(_ text: String, tone: StatusChipTone) -> some View {
        let dangerColor = adaptiveDanger
        let color: Color
        let background: Color
        switch tone {
        case .ok:
            color = adaptiveGreen
            background = greenSoft
        case .warn:
            color = adaptiveWarn
            background = warnSoft
        case .danger:
            color = dangerColor
            background = dangerColor.opacity(0.10)
        case .neutral:
            color = .secondary
            background = Color.primary.opacity(0.06)
        }
        return Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(background, in: Capsule())
    }

    private func statusDetailText(for tool: VoiceInputTool, toolName: String) -> String {
        if tool.isApplication {
            return String(format: localization.text("voice_input.tool.installed.app_detail"), toolName)
        }
        return localization.text("voice_input.tool.other.manual_detail")
    }

    private func activateTool(_ tool: VoiceInputTool) {
        VoiceInputToolActionService.activate(tool: tool) { outcome in
            toolActionFeedback = VoiceToolActionFeedback(tool: tool, outcome: outcome)
            refreshSystemState(trigger: "tool_activation")
            if outcome == .applicationOpened {
                runningTools.insert(tool)
            }
        }
    }

    private func localizedName(_ tool: VoiceInputTool) -> String {
        localization.text(tool.titleKey)
    }

    private var typelessModeCards: some View {
        VStack(spacing: 7) {
            ForEach([VoiceInputMode.dictation, .translate, .ask]) { mode in
                typelessModeButton(mode)
            }
        }
    }

    private func typelessModeButton(_ mode: VoiceInputMode) -> some View {
        let selected = settings.voiceInputMode == mode
        let enabled = fnTapReadyForVoiceInput && !model.isVoiceTriggerShortcutEditingBlocked
        return Button {
            model.setVoiceInputMode(mode)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Text(mode.icon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(selected ? designAccent : .secondary)
                    .frame(width: 25, height: 25)
                    .background(
                        selected ? designAccent.opacity(0.12) : Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 8)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: localization.text(mode.titleKey))
                        .font(.system(size: 13, weight: .semibold))
                    Text(verbatim: modeSubtitle(mode))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(designAccent)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? designAccent.opacity(0.07) : Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 12)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(selected ? designAccent.opacity(0.55) : Color(nsColor: .separatorColor), lineWidth: 1)
            }
            .opacity(enabled ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var fnTapReadyForVoiceInput: Bool {
        if settings.voiceInputTool == .other {
            return settings.voiceKeyMode == .function
        }
        guard settings.voiceInputTool.requiresFunctionTap else { return true }
        return settings.voiceKeyMode == .function && settings.voiceFnTapModeEnabled
    }

    private func modeSubtitle(_ mode: VoiceInputMode) -> String {
        let keyName = currentShortKeyName
        switch mode {
        case .dictation:
            return String(
                format: localization.text("voice_input.mode.dictation.subtitle_key"),
                keyName
            )
        case .translate:
            return String(
                format: localization.text("voice_input.mode.translate.subtitle_key"),
                keyName
            )
        case .ask:
            return String(
                format: localization.text("voice_input.mode.ask.subtitle_key"),
                keyName
            )
        case .custom:
            return settings.voiceTriggerShortcut == nil
                ? localization.text("voice_input.mode.custom.subtitle")
                : settings.voiceTriggerShortcut!.displayName(using: localization)
        }
    }

    private func shortcutChip(_ text: String, accent: Bool) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                accent ? designAccent.opacity(0.1) : Color.primary.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(accent ? designAccent.opacity(0.32) : Color.primary.opacity(0.12))
            }
    }

    private var instructionsColumn: some View {
        VStack(alignment: .leading, spacing: 16) {
            columnHeader(
                number: 3,
                title: localization.text("voice_input.column.instructions.title"),
                detail: stepsHint
            )
            if installationState(for: settings.voiceInputTool) != .manual {
                toolAvailabilityCard
            }
            if installationState(for: settings.voiceInputTool) != .notInstalled {
                if voicePlan.blocked {
                    blockedStateCard(
                        title: voicePlan.title,
                        detail: voicePlan.detail,
                        actionTitle: nil,
                        action: nil
                    )
                } else {
                    instructionSection(title: localization.text("voice_input.setup.title"), steps: setupSteps)
                    Divider()
                    instructionSection(title: localization.text("voice_input.use.title"), steps: useSteps)
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 24)
        .padding(.bottom, 26)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func blockedStateCard(
        title: String,
        detail: String,
        actionTitle: String?,
        action: (() -> Void)?
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title)
                .font(.system(size: 13, weight: .semibold))
            Text(verbatim: detail)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .compatibilityButtonStyle(.standard)
                    .controlSize(.small)
                    .font(.system(size: 12))
                    .padding(.top, 4)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(
                    Color(nsColor: .separatorColor),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                )
        }
    }

    private func instructionSection(title: String, steps: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(designAccent)
                    .frame(width: 6, height: 6)
                Text(verbatim: title)
                    .font(.system(size: 12.5, weight: .semibold))
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 6) {
                        Text(verbatim: "\(index + 1).")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(designAccent)
                        Text(attributedInstruction(step))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func attributedInstruction(_ text: String) -> AttributedString {
        var result = AttributedString()
        for (index, part) in text.components(separatedBy: "**").enumerated() {
            var segment = AttributedString(part)
            if index.isMultiple(of: 2) == false {
                segment.inlinePresentationIntent = .stronglyEmphasized
            }
            result.append(segment)
        }
        return result
    }

    private func emphasizedText(_ text: String) -> AttributedString {
        var segment = AttributedString(text)
        segment.inlinePresentationIntent = .stronglyEmphasized
        return segment
    }

    private var setupSteps: [String] {
        guard let toolName = localizedToolName else { return [] }
        let mic = String(
            format: localization.text("voice_input.steps.microphone"),
            toolName
        )
        let keyName = currentShortKeyName
        if settings.usesRestoredFnTap {
            let generic = settings.voiceInputTool == .other
            return [
                generic ? localization.text("voice_input.steps.microphone.other") : mic,
                String(format: localization.text("voice_input.steps.toggle_shortcut"),
                       generic ? selectedVoiceInputMethodName : toolName),
                String(format: localization.text("voice_input.steps.hold_align_key"), keyName),
            ]
        }
        let typelessKeyName = shortKeyName(.function)
        switch settings.voiceInputTool {
        case .typeless:
            switch settings.voiceInputMode {
            case .dictation:
                return [
                    mic,
                    String(format: localization.text("voice_input.steps.typeless_keep_key"), typelessKeyName),
                    String(format: localization.text("voice_input.steps.typeless_select_dictation"), typelessKeyName),
                ]
            case .translate:
                return [
                    mic,
                    String(format: localization.text("voice_input.steps.typeless_translate_shortcut_key"), typelessKeyName),
                    String(format: localization.text("voice_input.steps.typeless_select_translate"), typelessKeyName),
                ]
            case .ask:
                return [
                    mic,
                    String(format: localization.text("voice_input.steps.typeless_ask_shortcut_key"), typelessKeyName),
                    String(format: localization.text("voice_input.steps.typeless_select_ask"), typelessKeyName),
                ]
            case .custom:
                return [
                    mic,
                    String(format: localization.text("voice_input.steps.custom_shortcut"), toolName),
                    String(format: localization.text("voice_input.steps.typeless_select_custom"), typelessKeyName),
                ]
            }
        case .other:
            return [
                localization.text("voice_input.steps.microphone.other"),
                String(format: localization.text("voice_input.steps.hold_shortcut"), selectedVoiceInputMethodName),
                String(
                    format: localization.text("voice_input.steps.hold_align_key"),
                    keyName
                ),
            ]
        case .qianwen:
            let alignment = settings.voiceKeyMode == .rightOption
                ? localization.text("voice_input.steps.qianwen_aligned")
                : String(
                    format: localization.text("voice_input.steps.hold_align_key"),
                    keyName
                )
            return [
                mic,
                localization.text("voice_input.steps.qianwen_default_shortcut"),
                alignment,
            ]
        default:
            return [
                mic,
                String(format: localization.text("voice_input.steps.hold_shortcut"), toolName),
                String(
                    format: localization.text("voice_input.steps.hold_align_key"),
                    keyName
                ),
            ]
        }
    }

    private var useSteps: [String] {
        if settings.voiceInputTool == .typeless || (settings.usesRestoredFnTap && remoteSupportsNativeTap) {
            return [
                localization.text("voice_input.steps.tap_remote"),
                localization.text("voice_input.steps.speak_release"),
                localization.text("voice_input.steps.typeless_finish"),
            ]
        }
        return [
            localization.text("voice_input.steps.hold_remote"),
            localization.text("voice_input.steps.speak_release"),
            localization.text("voice_input.steps.hold_finish"),
        ]
    }

    private func columnHeader(number: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text(verbatim: "\(number)")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 25, height: 25)
                .background(Circle().fill(designAccent))
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title)
                    .font(.system(size: 15, weight: .semibold))
                Text(verbatim: detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var localizedToolName: String? {
        let key = settings.voiceInputTool.titleKey
        let name = localization.text(key)
        return name == key ? nil : name
    }

    private var chromecastVoiceModeControl: some View {
        let capabilities = model.chromecastVoiceCapabilities
        let offeredModes = ChromecastVoiceMode.allCases.filter { mode in
            mode != .toggle || capabilities.supportsToggleVoiceRecording
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: localization.text("chromecast.mode.title"))
                .font(.system(size: 12, weight: .medium))
            Picker("" as String, selection: Binding(
                get: { model.effectiveChromecastVoiceMode },
                set: { newValue in
                    settings.chromecastVoiceMode = newValue
                    model.applyChromecastSettings()
                }
            )) {
                ForEach(offeredModes) { mode in
                    Text(localization.text(mode.localizationKey)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .font(.system(size: 12))
            .frame(maxWidth: 320, alignment: .leading)
            .disabled(!settings.chromecastEnabled || model.isVoiceTriggerShortcutEditingBlocked)
            Text(verbatim: localization.text(model.effectiveChromecastVoiceMode.detailLocalizationKey))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private extension VoiceKeyMode {
    var triggerSymbolName: String {
        switch self {
        case .function: return "globe"
        case .leftCommand, .rightCommand: return "command"
        case .leftOption, .rightOption: return "option"
        }
    }

    var shortLocalizationKey: String {
        "voice_input.trigger.key.short.\(rawValue)"
    }
}
