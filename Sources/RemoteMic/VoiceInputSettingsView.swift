import SwiftUI

/// Dedicated Voice Input settings page.
///
/// The page owns the tool/mode guide and the voice-key controls that used to be
/// shown inside the Mapping page. It only sends public shortcuts through the
/// existing Fn-tap session; it never reads or edits a third-party app.
struct VoiceInputSettingsView: View {
    @ObservedObject var model: BridgeAppModel
    @ObservedObject var settings: AppSettings
    @EnvironmentObject private var localization: LocalizationStore

    @State private var isCapturingTrigger = false
    @State private var triggerErrorKey: String?
    @State private var triggerCaptureID = UUID()

    private let columnSpacing: CGFloat = 0
    private let contentPadding: CGFloat = 22

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                pageHeader
                voiceKeyPanel
                guidePanel
            }
            .padding(.horizontal, contentPadding)
            .padding(.top, 8)
            .padding(.bottom, contentPadding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color(nsColor: .controlBackgroundColor).ignoresSafeArea())
        .onChange(of: settings.voiceInputTool) { _ in
            isCapturingTrigger = false
            triggerErrorKey = nil
        }
        .onChange(of: settings.voiceInputMode) { _ in
            isCapturingTrigger = false
            triggerErrorKey = nil
        }
    }

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("voice_input.title")
                .font(.system(size: 24, weight: .semibold))
            Text("voice_input.subtitle")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var voiceKeyPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("voice_input.voice_key.title")
                            .font(.system(size: 13, weight: .semibold))
                        Text("voice_input.voice_key.detail")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 16)
                    Picker("voice_input.voice_key.title", selection: Binding(
                        get: { settings.voiceKeyMode },
                        set: { model.setVoiceKeyMode($0) }
                    )) {
                        ForEach(VoiceKeyMode.allCases) { mode in
                            Text(LocalizedStringKey(mode.localizationKey)).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .tint(Color.accentColor)
                    .fixedSize(horizontal: true, vertical: false)
                }

                if settings.voiceKeyMode != .function, settings.voiceInputTool.requiresFunctionTap {
                    NoticeInline(
                        tier: .warning,
                        title: LocalizedMessage("voice_input.voice_key.fn_required.title").text(using: localization),
                        text: localization.text("voice_input.voice_key.fn_required.detail"),
                        action: NoticeAction(title: localization.text("voice_input.voice_key.fn_required.action")) {
                            model.setVoiceKeyMode(.function)
                        }
                    )
                }

                #if SAYALL_CHROMECAST_ENABLED
                if settings.selectedRemoteProfile?.model.isChromecastRemote == true {
                    Divider()
                    chromecastVoiceModeControl
                }
                #endif
            }
        }
    }

    private var guidePanel: some View {
        GlassPanel {
            HStack(alignment: .top, spacing: columnSpacing) {
                toolColumn
                columnDivider
                triggerColumn
                columnDivider
                instructionsColumn
            }
            .padding(.vertical, 4)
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
        VStack(alignment: .leading, spacing: 12) {
            columnHeader(
                number: 1,
                title: "voice_input.column.tool.title",
                detail: "voice_input.column.tool.detail"
            )
            VStack(spacing: 7) {
                ForEach(VoiceInputTool.allCases) { tool in
                    toolButton(tool)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func toolButton(_ tool: VoiceInputTool) -> some View {
        let selected = settings.voiceInputTool == tool
        let blocked = model.isVoiceTriggerShortcutEditingBlocked
        return Button {
            model.setVoiceInputTool(tool)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .stroke(selected ? Color.accentColor : Color.secondary.opacity(0.45), lineWidth: selected ? 5 : 1.5)
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(Color(nsColor: .controlBackgroundColor)))
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(tool.titleKey))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(LocalizedStringKey(tool.detailKey))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? Color.accentColor.opacity(0.09) : Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 10)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(selected ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.08))
            }
            .opacity(blocked ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .disabled(blocked)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var triggerColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            columnHeader(
                number: 2,
                title: "voice_input.column.trigger.title",
                detail: triggerColumnDetail
            )
            if let website = settings.voiceInputTool.websiteURL {
                Link(destination: website) {
                    HStack(spacing: 5) {
                        Text("voice_input.website")
                            .foregroundStyle(.secondary)
                        Text(website.host ?? website.absoluteString)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
            }
            if settings.voiceInputTool == .typeless {
                typelessModeCards
            } else if settings.voiceInputTool == .other {
                customTriggerCard(title: "voice_input.custom.title")
            } else {
                holdModeInfo
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var triggerColumnDetail: LocalizedStringKey {
        switch settings.voiceInputTool {
        case .typeless:
            "voice_input.column.trigger.typeless_detail"
        case .other:
            "voice_input.column.trigger.custom_detail"
        default:
            "voice_input.column.trigger.hold_detail"
        }
    }

    private var typelessModeCards: some View {
        VStack(spacing: 7) {
            ForEach(VoiceInputMode.allCases) { mode in
                typelessModeButton(mode)
            }
            if settings.voiceInputMode == .custom {
                customTriggerCard(title: "voice_input.custom.title")
            }
            triggerPreview
        }
    }

    private func typelessModeButton(_ mode: VoiceInputMode) -> some View {
        let selected = settings.voiceInputMode == mode
        let enabled = fnTapReadyForVoiceInput && !model.isVoiceTriggerShortcutEditingBlocked
        return Button {
            model.setVoiceInputMode(mode)
        } label: {
            HStack(alignment: .top, spacing: 9) {
                Text(LocalizedStringKey(mode.titleKey))
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 68, alignment: .leading)
                    .multilineTextAlignment(.leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(modeSubtitle(mode))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? Color.accentColor.opacity(0.09) : Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 10)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(selected ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.08))
            }
            .opacity(enabled ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var fnTapReadyForVoiceInput: Bool {
        settings.voiceKeyMode == .function && settings.voiceFnTapModeEnabled
    }

    private func modeSubtitle(_ mode: VoiceInputMode) -> LocalizedStringKey {
        switch mode {
        case .dictation: "voice_input.mode.dictation.subtitle"
        case .translate: "voice_input.mode.translate.subtitle"
        case .ask: "voice_input.mode.ask.subtitle"
        case .custom:
            settings.voiceTriggerShortcut == nil
                ? "voice_input.mode.custom.subtitle"
                : LocalizedStringKey(settings.voiceTriggerShortcut!.displayName(using: localization))
        }
    }

    @ViewBuilder
    private var triggerPreview: some View {
        if let shortcut = previewStartShortcut {
            VStack(alignment: .leading, spacing: 7) {
                Text("voice_input.preview.title")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 7) {
                    shortcutChip(shortcut.displayName(using: localization), accent: true)
                    Text("→")
                        .foregroundStyle(.secondary)
                    shortcutChip(previewEndShortcut, accent: true)
                }
                Text("voice_input.preview.start_end")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var previewStartShortcut: CustomKeyboardShortcut? {
        settings.voiceInputTool.triggerPlan(
            mode: settings.voiceInputMode,
            customShortcut: settings.voiceTriggerShortcut
        ).startShortcut
    }

    private var previewEndShortcut: String {
        settings.voiceInputTool.triggerPlan(
            mode: settings.voiceInputMode,
            customShortcut: settings.voiceTriggerShortcut
        ).stopsWithFunctionKey ? "fn" : (settings.voiceTriggerShortcut?.displayName(using: localization) ?? "fn")
    }

    private func shortcutChip(_ text: String, accent: Bool) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                accent ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(accent ? Color.accentColor.opacity(0.3) : Color.primary.opacity(0.12))
            }
    }

    private var holdModeInfo: some View {
        VStack(alignment: .leading, spacing: 8) {
            NoticeInline(
                tier: .tip,
                title: LocalizedMessage("voice_input.hold.title").text(using: localization),
                text: localization.text("voice_input.hold.detail")
            )
            triggerPreview
        }
    }

    private var instructionsColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            columnHeader(
                number: 3,
                title: "voice_input.column.instructions.title",
                detail: "voice_input.column.instructions.detail"
            )
            if settings.voiceInputTool.requiresFunctionTap {
                fnTapControl
            }
            instructionSection(title: "voice_input.setup.title", steps: setupSteps)
            instructionSection(title: "voice_input.use.title", steps: useSteps)
            relationshipNote
            if settings.voiceInputTool == .other {
                VStack(alignment: .leading, spacing: 3) {
                    Text("voice_input.relationship.custom.title")
                        .font(.system(size: 12, weight: .semibold))
                    Text("voice_input.relationship.custom.detail")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var fnTapControl: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("voice_input.fn_tap.title")
                    .font(.system(size: 13, weight: .semibold))
                Text("voice_input.fn_tap.detail")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(
                get: { settings.voiceFnTapModeEnabled },
                set: { model.setVoiceFnTapModeEnabled($0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(settings.voiceKeyMode != .function)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.accentColor.opacity(0.2))
        }
    }

    private func instructionSection(title: LocalizedStringKey, steps: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 7) {
                        Text("\(index + 1).")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.accentColor)
                        Text(step)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.top, 2)
    }

    private var setupSteps: [String] {
        guard let toolName = localizedToolName else { return [] }
        let mic = String(
            format: localization.text("voice_input.steps.microphone"),
            toolName
        )
        switch settings.voiceInputTool {
        case .typeless:
            switch settings.voiceInputMode {
            case .dictation:
                return [
                    mic,
                    localization.text("voice_input.steps.typeless_keep_fn"),
                    localization.text("voice_input.steps.typeless_enable_fn_tap"),
                ]
            case .translate:
                return [
                    mic,
                    localization.text("voice_input.steps.typeless_translate_shortcut"),
                    localization.text("voice_input.steps.typeless_enable_fn_tap"),
                ]
            case .ask:
                return [
                    mic,
                    localization.text("voice_input.steps.typeless_ask_shortcut"),
                    localization.text("voice_input.steps.typeless_enable_fn_tap"),
                ]
            case .custom:
                return [
                    mic,
                    localization.text("voice_input.steps.custom_shortcut"),
                    localization.text("voice_input.steps.typeless_enable_fn_tap"),
                ]
            }
        case .other:
            return [
                mic,
                localization.text("voice_input.steps.custom_shortcut"),
                localization.text("voice_input.steps.enable_fn_tap"),
            ]
        case .qianwen:
            let alignment = settings.voiceKeyMode == .rightOption
                ? localization.text("voice_input.steps.qianwen_aligned")
                : String(
                    format: localization.text("voice_input.steps.hold_align_key"),
                    localization.text(settings.voiceKeyMode.localizationKey),
                    toolName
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
                    localization.text(settings.voiceKeyMode.localizationKey),
                    toolName
                ),
            ]
        }
    }

    private var useSteps: [String] {
        guard let toolName = localizedToolName else { return [] }
        switch settings.voiceInputTool {
        case .typeless:
            return [
                localization.text("voice_input.steps.hold_remote"),
                localization.text("voice_input.steps.speak_release"),
                localization.text("voice_input.steps.typeless_finish"),
            ]
        case .other:
            return [
                localization.text("voice_input.steps.hold_remote"),
                localization.text("voice_input.steps.speak_release"),
                localization.text("voice_input.steps.custom_finish"),
            ]
        default:
            return [
                localization.text("voice_input.steps.hold_remote"),
                localization.text("voice_input.steps.speak_release"),
                String(format: localization.text("voice_input.steps.hold_finish"), toolName),
            ]
        }
    }

    @ViewBuilder
    private var relationshipNote: some View {
        if settings.voiceInputTool == .typeless {
            let isCombo = settings.voiceInputMode == .translate || settings.voiceInputMode == .ask
            let isCustom = settings.voiceInputMode == .custom
            VStack(alignment: .leading, spacing: 3) {
                Text(isCombo
                    ? "voice_input.relationship.combo.title"
                    : isCustom
                        ? "voice_input.relationship.custom.title"
                        : "voice_input.relationship.dictation.title")
                    .font(.system(size: 12, weight: .semibold))
                Text(isCombo
                    ? "voice_input.relationship.combo.detail"
                    : isCustom
                        ? "voice_input.relationship.custom.detail"
                        : "voice_input.relationship.dictation.detail")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isCustom ? Color.orange.opacity(0.08) : Color.accentColor.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 10)
            )
        }
    }

    private var customTriggerCard: some View {
        customTriggerCard(title: "voice_input.custom.title")
    }

    private func customTriggerCard(title: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if !isCapturingTrigger {
                    Button(settings.voiceTriggerShortcut == nil
                        ? "voice_input.custom.record"
                        : "voice_input.custom.record_again") {
                        triggerErrorKey = nil
                        triggerCaptureID = UUID()
                        isCapturingTrigger = true
                    }
                    .compatibilityButtonStyle(.standard)
                    .controlSize(.small)
                    if settings.voiceTriggerShortcut != nil {
                        Button("voice_input.custom.clear") {
                            if model.setVoiceTriggerShortcut(nil) {
                                triggerErrorKey = nil
                            }
                        }
                        .compatibilityButtonStyle(.standard)
                        .controlSize(.small)
                    }
                }
            }
            Text(settings.voiceTriggerShortcut?.displayName(using: localization)
                ?? localization.text("voice_input.custom.unset"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            if isCapturingTrigger {
                HStack {
                    Text("voice_input.custom.recording")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                    Spacer()
                    Button("common.action.cancel") {
                        isCapturingTrigger = false
                    }
                    .compatibilityButtonStyle(.standard)
                    .controlSize(.small)
                }
                ShortcutCaptureView(
                    allowsModifierChord: true,
                    onCapture: { shortcut in
                        guard shortcut.isValidVoiceTriggerShortcut else {
                            triggerErrorKey = "connection.voice_trigger_shortcut.error.modifier_required"
                            isCapturingTrigger = false
                            return
                        }
                        guard model.setVoiceTriggerShortcut(shortcut) else {
                            triggerErrorKey = "connection.voice_trigger_shortcut.error.voice_active"
                            isCapturingTrigger = false
                            return
                        }
                        triggerErrorKey = nil
                        isCapturingTrigger = false
                    },
                    onFailure: { failure in
                        isCapturingTrigger = false
                        triggerErrorKey = failure == .accessibilityPermissionRequired
                            ? "shortcut.editor.permission_required"
                            : "shortcut.editor.capture_unavailable"
                        if failure == .accessibilityPermissionRequired {
                            _ = KeyboardInjector.requestAccessibilityAccess()
                        }
                    }
                )
                .id(triggerCaptureID)
                .frame(height: 1)
            }
            if let triggerErrorKey {
                Text(LocalizedStringKey(triggerErrorKey))
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("voice_input.custom.detail")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.08))
        }
        .disabled(model.isVoiceTriggerShortcutEditingBlocked || !fnTapReadyForVoiceInput)
        .onChange(of: model.isVoiceTriggerShortcutEditingBlocked) { blocked in
            if blocked { isCapturingTrigger = false }
        }
        .onChange(of: fnTapReadyForVoiceInput) { ready in
            if !ready { isCapturingTrigger = false }
        }
    }

    private func columnHeader(number: Int, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text("\(number)")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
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

    #if SAYALL_CHROMECAST_ENABLED
    private var chromecastVoiceModeControl: some View {
        let capabilities = model.selectedRemoteVoiceCapabilities
        let offeredModes = ChromecastVoiceMode.allCases.filter { mode in
            mode != .toggle || capabilities.supportsToggleVoiceRecording
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text("chromecast.mode.title")
                .font(.system(size: 12, weight: .medium))
            Picker("", selection: Binding(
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
            .frame(maxWidth: 320, alignment: .leading)
            .disabled(!settings.chromecastEnabled)
            Text(LocalizedStringKey(model.effectiveChromecastVoiceMode.detailLocalizationKey))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    #endif
}
