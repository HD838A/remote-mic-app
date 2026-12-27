import Combine
import Foundation
#if SAYALL_CHROMECAST_ENABLED && canImport(SayAllChromecast)
import SayAllChromecast
#endif
import SwiftUI

#if canImport(SayAllMacroRemoteMic)
import SayAllMacroCore
import SayAllMacroRemoteMic
#endif
#if canImport(SayAllButtonProfiles)
import SayAllButtonProfiles
#endif
#if SAYALL_SIRI_REMOTE_ENABLED && canImport(SayAllSiriRemote)
import SayAllSiriRemote
#endif

#if canImport(SayAllMacroRemoteMic) && SAYALL_MACRO_BACKGROUND_ITEM_PERMISSION
private extension SettingsBackgroundItemState {
    init(_ permission: MacroBackgroundItemPermission) {
        switch permission {
        case .unknown:
            self = .unknown
        case .notConfigured:
            self = .notConfigured
        case .enabled:
            self = .enabled
        case .disabled:
            self = .disabled
        case .unavailable:
            self = .unavailable
        }
    }
}
#endif

struct ButtonProfileHostAction: Equatable {
    let id: String
    let title: String
    let detail: String?
    let systemImage: String
    let payload: Data
    let isAvailable: Bool
    let mouseMoveDistance: Int?
}

struct ButtonProfileHostActionSection: Equatable {
    let id: String
    let title: String
    let actions: [ButtonProfileHostAction]
}

enum MappingDisplayValue<Value> {
    case explicit(Value)
    case inherited
    case unavailable
}

struct MappingBindingDisplay {
    let configured: ConfiguredButtonAction?
    let compact: String
    let detailed: String
    let isEditable: Bool
}

final class MacroFeatureIntegration: ObservableObject {
    @Published private(set) var mappingImportGeneration = 0
    @Published private(set) var isFeatureVisible = false
    @Published private(set) var isButtonProfilesVisible = false
    @Published private(set) var shouldShowEnrollment = false
    @Published private(set) var isEditorActive = false
    @Published private(set) var backgroundItemPermission: SettingsBackgroundItemState = .unknown
    private var subscriptions = Set<AnyCancellable>()
    private var enrollmentRevealRequested = false
    private var isPortableEditorActive = false
    private var isBindingEditorActive = false
    private var isMigratingLegacyShortcutBindings = false
    private var attemptedLegacyShortcutMigrationKeys = Set<String>()
    private var backgroundItemPermissionScreenshotFixture: SettingsBackgroundItemState?

#if canImport(SayAllMacroRemoteMic)
    private let feature: SayAllMacroRemoteMicFeature
#endif
#if canImport(SayAllButtonProfiles)
    private let buttonProfilesFeature: SayAllButtonProfilesFeature
#endif

    init(localeIdentifier: String = Locale.current.identifier) {
        #if canImport(SayAllMacroRemoteMic)
        #if SAYALL_MACRO_HOST_SHORTCUTS
        feature = SayAllMacroRemoteMicFeature(localeIdentifier: localeIdentifier, inputFocuser: {
            try await KeyboardInjector.focusFrontmostComposerForMacro()
        }, keyboardShortcutPerformer: {
            Self.performKeyboardShortcut(keyCode: $0, modifiers: $1, deviceModifierFlags: $2)
        }, diagnosticLogger: AppLogger.shared.write)
        #elseif SAYALL_MACRO_INPUT_FOCUS
        feature = SayAllMacroRemoteMicFeature(localeIdentifier: localeIdentifier, inputFocuser: {
            try await KeyboardInjector.focusFrontmostComposerForMacro()
        }, diagnosticLogger: AppLogger.shared.write)
        #else
        feature = SayAllMacroRemoteMicFeature(localeIdentifier: localeIdentifier, diagnosticLogger: AppLogger.shared.write)
        #endif
        #endif
#if canImport(SayAllButtonProfiles)
        #if SAYALL_MACRO_HOST_SHORTCUTS
        buttonProfilesFeature = SayAllButtonProfilesFeature(
            localeIdentifier: localeIdentifier, keyboardShortcutPerformer: {
                Self.performKeyboardShortcut(keyCode: $0, modifiers: $1, deviceModifierFlags: $2)
            }, diagnosticLogger: AppLogger.shared.write
        )
        #else
        buttonProfilesFeature = SayAllButtonProfilesFeature(
            localeIdentifier: localeIdentifier,
            diagnosticLogger: AppLogger.shared.write
        )
        #endif
        #if SAYALL_TEST_BUTTON_PROFILES_FREE
        // 本地测试包没有会员模块，默认决策会让按键方案整页只读（去编辑点了没反应）。
        buttonProfilesFeature.updateButtonProfilesAccess(.allowed(validUntil: .distantFuture))
        #endif
#endif
        #if canImport(SayAllMacroRemoteMic)
        feature.$isFeatureVisible
            .removeDuplicates()
            .assign(to: &$isFeatureVisible)
        feature.$shouldShowEnrollment
            .removeDuplicates()
            .sink { [weak self] value in
                guard let self else { return }
                self.shouldShowEnrollment = value || self.enrollmentRevealRequested
            }
            .store(in: &subscriptions)
        #endif
#if canImport(SayAllButtonProfiles)
        isButtonProfilesVisible = true
        buttonProfilesFeature.$isButtonProfileBindingEditorActive
            .removeDuplicates()
            .sink { [weak self] active in
                self?.setEditorActive(active)
            }
            .store(in: &subscriptions)
#endif
    }

    #if canImport(SayAllMacroRemoteMic) && SAYALL_MACRO_HOST_SHORTCUTS
    static func performKeyboardShortcut(
        keyCode: UInt16, modifiers: [String], deviceModifierFlags: UInt64,
        accessibilityTrusted: () -> Bool = { KeyboardInjector.isAccessibilityTrusted },
        shortcutSender: (CustomKeyboardShortcut) -> Bool = {
            KeyboardInjector.send(.customShortcut, shortcut: $0)
        },
        operatingSystemVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> MacroActionExecutionOutcome {
        guard let shortcut = KeyboardInjector.recordedShortcut(
            keyCode: keyCode, modifiers: modifiers, deviceModifierFlags: deviceModifierFlags
        ) else { return .failed("快捷键配置无效") }
        guard accessibilityTrusted() else {
            let era = AccessibilityPermissionEra.resolve(
                operatingSystemVersion: operatingSystemVersion
            )
            return .permissionDenied("需要\(era.displayTitle(isEnglish: false))权限")
        }
        return shortcutSender(shortcut)
            ? .userResultUnknown("快捷键已提交，目标App结果未知") : .failed("快捷键投递失败")
    }
    #endif

    var hasPendingPortableImport: Bool {
        #if canImport(SayAllMacroRemoteMic)
        return feature.portableTransfer.hasPendingImport
        #else
        return false
        #endif
    }

    var libraryActions: [ButtonLibraryAction] {
        #if canImport(SayAllMacroRemoteMic) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        feature.libraryActions.map { ButtonLibraryAction(id: $0.id, name: $0.name, stepCount: $0.stepCount) }
        #else
        []
        #endif
    }

    /// 组合动作执行器的最终事件。只在私有组件存在时产生；公开构建不会触发。
    var onMacroExecutionEvent: ((String, String, String, Int) -> Void)?

    var hasLoadedMacroLibrary: Bool {
        #if canImport(SayAllMacroRemoteMic) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        feature.hasLoadedLibrary
        #else
        false
        #endif
    }

    func macroName(id: String?) -> String? {
        guard let id else { return nil }
        return libraryActions.first(where: { $0.id == id })?.name
    }

    func macroStepCount(id: String?) -> Int? {
        guard let id else { return nil }
        return libraryActions.first(where: { $0.id == id })?.stepCount
    }

    func hasMacro(id: String?) -> Bool {
        guard let id else { return false }
        return libraryActions.contains(where: { $0.id == id })
    }

    var supportsMappingProfileAutosave: Bool {
        #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_PROFILE_AUTOSAVE
        true
        #else
        false
        #endif
    }

    func mappingProfiles(device: UUID?) -> [ButtonMappingProfile] {
        #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_PROFILE_AUTOSAVE
        buttonProfilesFeature.displayProfiles().map {
            ButtonMappingProfile(id: $0.id,
                name: buttonProfilesFeature.profileDisplayName($0),
                isDefault: buttonProfilesFeature.isDefaultProfile($0.id))
        }
        #elseif canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        // Older private components still expose the read-only profile list. Missing the
        // autosave interface must not hide profiles that the component can display.
        let permitsAccess = buttonProfilesFeature.buttonProfilesAccessDecision.permitsAccess
        let profiles = permitsAccess
            ? buttonProfilesFeature.profiles(for: device)
            : buttonProfilesFeature.allProfiles
        return profiles.map {
            ButtonMappingProfile(id: $0.id,
                name: buttonProfilesFeature.profileDisplayName($0),
                isDefault: $0.usesGeneratedDefaultName ||
                    (permitsAccess && !buttonProfilesFeature.isButtonProfileEditable(profile: $0.id)))
        }
        #else
        []
        #endif
    }

    func reloadMappingProfiles() -> Bool {
        #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_PROFILE_AUTOSAVE
        let result = buttonProfilesFeature.reloadMappingProfiles().success
        objectWillChange.send()
        return result
        #else
        false
        #endif
    }

    /// 只重读组合动作库，让键位方案页显示最新的组合动作名。
    ///
    /// 键位方案页的绑定文案来自按键方案组件自己那份宏库快照。同一进程内改名会由
    /// 组件内部的通知刷新；跨进程写入收不到通知，宿主在进入按键页时主动重读一次。
    func reloadButtonProfileMacroLibrary() {
        #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_PROFILE_MACRO_RELOAD
        Task { await buttonProfilesFeature.reloadMacroLibrary() }
        #endif
    }

    func displayProfileBinding(device: UUID?, profile: UUID, button: RemoteButton,
                               trigger: ButtonTrigger) -> MappingDisplayValue<MappingBindingDisplay> {
        #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_PROFILE_AUTOSAVE
        switch buttonProfilesFeature.displayBinding(profile: profile, button: button.rawValue, trigger: trigger.rawValue) {
        case .inherited: return .inherited
        case .unavailable: return .unavailable
        case let .explicit(binding, text):
            let configured: ConfiguredButtonAction?
            let editable: Bool
            switch binding {
            case let .host(reference):
                guard let decoded = MappingHostBindingCodec.decode(reference.payload) else { return .unavailable }
                configured = decoded.configured
                editable = decoded.isEditable
            case let .macro(reference):
                configured = .init(action: .combinationAction, shortcut: nil, macroID: reference.macroID)
                // A stale pinned version is still an existing macro: keep the binding
                // editable so the user can explicitly replace it with the current version.
                // Copy and display keep the pinned reference until the picker writes again.
                editable = feature.savedMacroVersion(id: reference.macroID) != nil
            case .shortcut, .focus:
                // Shortcut and focus references are first-class, executable profile
                // bindings. Their text is resolved by the profile component, and the
                // host can decode them into the same action model used by the editor.
                // Only an unresolved reference is unavailable and clear-only.
                guard let action = decodedProfileAction(binding) else { return .unavailable }
                configured = action
                editable = true
            }
            return .explicit(.init(configured: configured, compact: text.text.compact,
                detailed: text.text.detailed, isEditable: editable))
        }
        #elseif canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        // Older private components have no autosave display interface. They can still show
        // the values read-only, including for non-members through `allProfiles`.
        guard let binding = rawProfileBinding(device: device, profile: profile,
            button: button, trigger: trigger) else {
            return .inherited
        }
        guard let configured = decodedProfileAction(binding) else {
            return .unavailable
        }
        let resolution = profileBindingResolution(device: device, profile: profile,
            button: button, trigger: trigger)
        if let resolution, !resolution.isAvailable {
            return .unavailable
        }
        return .explicit(.init(configured: configured,
            compact: resolution?.compact ?? "", detailed: resolution?.detailed ?? "",
            isEditable: false))
        #else
        return .unavailable
        #endif
    }

    #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
    private func decodedProfileAction(_ binding: RemoteMicButtonProfileBinding) -> ConfiguredButtonAction? {
        switch binding {
        case let .host(reference):
            return MappingHostBindingCodec.decode(reference.payload)?.configured
        case let .macro(reference):
            guard libraryActions.contains(where: { $0.id == reference.macroID }) else { return nil }
            return .init(action: .combinationAction, shortcut: nil, macroID: reference.macroID)
        case let .shortcut(key):
            guard let shortcut = buttonProfilesFeature.shortcut(id: key) else { return nil }
            var flags = NSEvent.ModifierFlags(rawValue: UInt(shortcut.deviceModifierFlags ?? 0))
            for modifier in shortcut.modifiers {
                switch modifier {
                case "command": flags.insert(.command)
                case "shift": flags.insert(.shift)
                case "option": flags.insert(.option)
                case "control": flags.insert(.control)
                case "function": flags.insert(.function)
                default: return nil
                }
            }
            #if SAYALL_BUTTON_PROFILE_BINDING_TEXT
            let keyLabel = buttonProfilesFeature.shortcutLabel(id: key) ?? ""
            #else
            let keyLabel = ""
            #endif
            return .init(action: .customShortcut,
                shortcut: CustomKeyboardShortcut(keyCode: shortcut.keyCode, modifierFlags: flags,
                    keyLabel: keyLabel))
        case .focus:
            return .init(action: .focusInput, shortcut: nil)
        }
    }
    #endif

    func displayProfileHoldMode(profile: UUID, button: RemoteButton) -> MappingDisplayValue<RemoteButtonHoldMode> {
        #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_PROFILE_AUTOSAVE
        switch buttonProfilesFeature.displayHoldMode(profile: profile, button: button.rawValue) {
        case let .explicit(raw): return RemoteButtonHoldMode(rawValue: raw).map { .explicit($0) } ?? .unavailable
        case .inherited: return .inherited
        case .unavailable: return .unavailable
        }
        #elseif canImport(SayAllButtonProfiles) && SAYALL_BUTTON_HOLD_MODES
        guard buttonProfilesFeature.allProfiles.contains(where: { $0.id == profile }) else {
            return .unavailable
        }
        guard let raw = legacyProfileHoldMode(profile: profile, button: button) else {
            return .inherited
        }
        return RemoteButtonHoldMode(rawValue: raw).map { .explicit($0) } ?? .unavailable
        #else
        return .unavailable
        #endif
    }

    func profileHoldModeMatches(_ mode: RemoteButtonHoldMode, profile: UUID, button: RemoteButton) -> Bool {
        if case let .explicit(stored) = displayProfileHoldMode(profile: profile, button: button) { return stored == mode }
        return false
    }

    func profileBindingMatches(_ configured: ConfiguredButtonAction?, profile: UUID,
                               button: RemoteButton, trigger: ButtonTrigger) -> Bool {
        #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_PROFILE_AUTOSAVE
        switch buttonProfilesFeature.displayBinding(profile: profile, button: button.rawValue, trigger: trigger.rawValue) {
        case .inherited: return configured == nil
        case let .explicit(stored, _):
            guard let configured, let requested = mappingProfileBinding(configured, displayName: nil) else { return false }
            switch (stored, requested) {
            case let (.host(lhs), .host(rhs)):
                // Display names are localized independently of the persisted action payload.
                guard let decoded = MappingHostBindingCodec.decode(lhs.payload) else { return false }
                return lhs.id == rhs.id && decoded.isEditable && decoded.configured == configured
            default: return stored == requested
            }
        case .unavailable: return false
        }
        #else
        return false
        #endif
    }

    func writeProfileHoldMode(_ mode: RemoteButtonHoldMode, profile: UUID, button: RemoteButton) -> Bool {
        #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_PROFILE_AUTOSAVE
        guard supportsProfileHoldMode(mode) else { return false }
        let result = buttonProfilesFeature.writeHoldMode(mode.rawValue, profile: profile, button: button.rawValue)
        objectWillChange.send()
        return result.success
        #else
        false
        #endif
    }

    func createMappingProfile(named name: String, copying source: UUID?, bindings: [UnifiedButtonBinding], holdModes: [String: String], displayNames: [String: String] = [:]) -> UUID? {
        let holdModes = holdModes.filter { supportsProfileHoldMode(rawValue: $0.value) }
        #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_PROFILE_AUTOSAVE
        let result: RemoteMicButtonProfileCreationResult
        if let source {
            result = buttonProfilesFeature.duplicateProfile(source, named: name)
        } else {
            var values: [RemoteMicButtonBindingKey: RemoteMicButtonProfileBinding] = [:]
            for value in bindings {
                guard let button = RemoteMicMacroButton(rawValue: value.button.rawValue),
                      let trigger = RemoteMicMacroTrigger(rawValue: value.trigger.rawValue),
                      let binding = mappingProfileBinding(value.configured,
                          displayName: displayNames["\(value.button.rawValue).\(value.trigger.rawValue)"])
                else { return nil }
                values[.init(button: button, trigger: trigger)] = binding
            }
            result = buttonProfilesFeature.createProfile(named: name, bindings: values, holdModes: holdModes)
        }
        objectWillChange.send()
        return result.profileID
        #elseif canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        return createLegacyMappingProfile(named: name, copying: source,
            bindings: bindings, holdModes: holdModes, displayNames: displayNames)
        #else
        return nil
        #endif
    }

    #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
    /// Older components create an empty profile and persist each override through the
    /// single-binding API. Read back every write and roll back a partial profile.
    private func createLegacyMappingProfile(named name: String, copying source: UUID?,
                                            bindings: [UnifiedButtonBinding],
                                            holdModes: [String: String],
                                            displayNames: [String: String]) -> UUID? {
        guard let id = createMappingProfile(named: name) else { return nil }
        var expectedBindings: [(RemoteButton, ButtonTrigger, ConfiguredButtonAction)] = []
        var expectedRawBindings: [(RemoteButton, ButtonTrigger, RemoteMicButtonProfileBinding)] = []
        var expectedHolds: [(RemoteButton, String)] = []

        if let source {
            for button in RemoteButton.allCases where supportsProfileButton(button.rawValue) {
                for trigger in ButtonTrigger.allCases {
                    guard let binding = rawProfileBinding(device: nil, profile: source,
                        button: button, trigger: trigger) else { continue }
                    setRawProfileBinding(binding, profile: id, button: button, trigger: trigger)
                    expectedRawBindings.append((button, trigger, binding))
                }
                if supportsProfileHoldModes,
                   let hold = legacyProfileHoldMode(profile: source, button: button),
                   supportsProfileHoldMode(rawValue: hold) {
                    expectedHolds.append((button, hold))
                }
            }
        } else {
            for value in bindings {
                guard let button = RemoteButton(rawValue: value.button.rawValue),
                      let trigger = ButtonTrigger(rawValue: value.trigger.rawValue) else {
                    deleteMappingProfile(id)
                    return nil
                }
                setProfileBinding(value.configured, profile: id, button: button, trigger: trigger,
                    displayName: displayNames["\(value.button.rawValue).\(value.trigger.rawValue)"])
                expectedBindings.append((button, trigger, value.configured))
            }
            for (rawButton, rawMode) in holdModes {
                guard let button = RemoteButton(rawValue: rawButton) else { continue }
                expectedHolds.append((button, rawMode))
            }
        }

        // The 2.9.0 component stores only these hold modes. Other modes stay inherited
        // from the base mapping, which keeps the same behavior for the copied profile.
        let legacyHoldModes: Set<String> = ["once", "repeatLong", "repeatSingle"]
        if supportsProfileHoldModes {
            for (button, rawMode) in expectedHolds where legacyHoldModes.contains(rawMode) {
                guard let mode = RemoteButtonHoldMode(rawValue: rawMode) else { continue }
                setProfileHoldMode(mode, profile: id, button: button)
            }
        }

        for (button, trigger, expected) in expectedBindings {
            guard profileBinding(device: nil, profile: id, button: button, trigger: trigger) == expected else {
                deleteMappingProfile(id)
                return nil
            }
        }
        for (button, trigger, expected) in expectedRawBindings {
            guard rawProfileBinding(device: nil, profile: id, button: button, trigger: trigger) == expected else {
                deleteMappingProfile(id)
                return nil
            }
        }
        if supportsProfileHoldModes {
            for (button, rawMode) in expectedHolds where legacyHoldModes.contains(rawMode) {
                guard profileHoldMode(profile: id, button: button) == rawMode else {
                    deleteMappingProfile(id)
                    return nil
                }
            }
        }
        objectWillChange.send()
        return id
    }
    #endif

    #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_PROFILE_AUTOSAVE
    private func mappingProfileBinding(_ configured: ConfiguredButtonAction, displayName: String?) -> RemoteMicButtonProfileBinding? {
        if configured.action == .combinationAction {
            guard let id = configured.macroID, let version = feature.savedMacroVersion(id: id) else { return nil }
            return .macro(MacroReference(macroID: id, version: version))
        }
        guard let data = try? JSONEncoder().encode(configured) else { return nil }
        return .host(Self.remoteHostActionReference(
            id: "host.action.\(configured.action.rawValue)",
            displayName: displayName ?? configured.action.rawValue,
            payload: data,
            mouseMoveDistance: configured.isMouseMove ? configured.resolvedMouseMoveDistance : nil
        ))
    }
    #endif

    func writeProfileBinding(_ configured: ConfiguredButtonAction?, profile: UUID, button: RemoteButton,
                             trigger: ButtonTrigger, displayName: String?) -> Bool {
        #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_PROFILE_AUTOSAVE
        let binding: RemoteMicButtonProfileBinding?
        if let configured {
            guard let value = mappingProfileBinding(configured, displayName: displayName) else { return false }
            binding = value
        } else { binding = nil }
        let result = buttonProfilesFeature.writeBinding(binding, profile: profile, button: button.rawValue, trigger: trigger.rawValue)
        objectWillChange.send()
        return result.success
        #else
        return false
        #endif
    }

    func prepareMappingDevice(_ device: UUID?) {
        #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        buttonProfilesFeature.prepareMappingDevice(device)
        #endif
    }

    func activeMappingProfileID(device: UUID?) -> UUID? {
        #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        buttonProfilesFeature.activeProfileID(for: device)
        #else
        nil
        #endif
    }

    /// 键位方案只能覆盖 10 个普通按键；组件版本不支持该查询时一律按“不支持”处理，
    /// 由按键页保持只读基础映射的现有行为。
    func supportsProfileButton(_ button: String) -> Bool {
        #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        buttonProfilesFeature.supportsProfileButton(button)
        #else
        false
        #endif
    }

    /// 默认方案继承基础映射且拒绝写入，按键页需要据此隐藏或禁用编辑。
    func isMappingProfileEditable(_ profile: UUID?) -> Bool {
        #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        buttonProfilesFeature.isButtonProfileEditable(profile: profile)
        #else
        false
        #endif
    }

    /// Write permission comes from the profile provider. Display access is independent.
    var canUseMappingProfiles: Bool {
        #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        buttonProfilesFeature.buttonProfilesAccessDecision.permitsAccess
        #else
        // 没有私有组件就没有方案，也就没有可拦的写入。
        true
        #endif
    }

    /// 「保存为键位方案」先建空方案，再逐条写入当前基础映射。
    func createMappingProfile(named name: String) -> UUID? {
        #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        buttonProfilesFeature.createProfile(named: name)
        #else
        nil
        #endif
    }

    /// 写入中途失败时回滚刚创建的方案。
    func deleteMappingProfile(_ profile: UUID) {
        #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        _ = buttonProfilesFeature.deleteProfile(profile)
        #endif
    }

    var supportsProfileHoldModes: Bool {
        #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_HOLD_MODES
        true
        #else
        false
        #endif
    }

    /// Hold modes the profile component can persist. Older components store only
    /// repeat behaviors; newer components expose the directional hold marker.
    var supportedProfileHoldModes: [RemoteButtonHoldMode] {
        #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_HOLD_MODES
        #if SAYALL_BUTTON_PROFILE_DIRECTIONAL_HOLD
        [.once, .repeatSingle, .repeatLong, .singleHold, .longHold]
        #else
        [.once, .repeatSingle, .repeatLong]
        #endif
        #else
        []
        #endif
    }

    var supportsDirectionalProfileHoldModes: Bool {
        supportedProfileHoldModes.contains(.singleHold)
    }

    func supportsProfileHoldMode(_ mode: RemoteButtonHoldMode) -> Bool {
        supportedProfileHoldModes.contains(mode)
    }

    func supportsProfileHoldMode(rawValue: String) -> Bool {
        RemoteButtonHoldMode(rawValue: rawValue).map(supportsProfileHoldMode) ?? false
    }

    func profileHoldMode(profile: UUID? = nil, button: RemoteButton) -> String? {
        #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_HOLD_MODES
        buttonProfilesFeature.holdMode(profile: profile, button: button.rawValue)
        #else
        nil
        #endif
    }

    func setProfileHoldMode(_ mode: RemoteButtonHoldMode, profile: UUID, button: RemoteButton) {
        #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_HOLD_MODES
        buttonProfilesFeature.setHoldMode(mode.rawValue, profile: profile, button: button.rawValue)
        objectWillChange.send()
        #endif
    }

    func profileBinding(device: UUID?, profile: UUID? = nil, button: RemoteButton,
                        trigger: ButtonTrigger) -> ConfiguredButtonAction? {
        #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        guard let binding = buttonProfilesFeature.binding(device: device, profile: profile,
            button: button.rawValue, trigger: trigger.rawValue) else { return nil }
        switch binding {
        case let .host(reference):
            // A profile reference that cannot be decoded, or whose action cannot run,
            // must not turn the physical button into a dead key. Returning nil lets the
            // base mapping execute; the mapping page renders the same fallback.
            guard let decoded = try? JSONDecoder().decode(
                ConfiguredButtonAction.self,
                from: reference.payload
            ), decoded.action == .disabled || decoded.normalizedForExecution.action != .disabled
            else { return nil }
            if decoded.action == .combinationAction {
                guard let macroID = decoded.macroID else { return nil }
                #if canImport(SayAllMacroRemoteMic)
                if feature.hasLoadedLibrary, feature.savedMacroVersion(id: macroID) == nil {
                    return nil
                }
                #else
                return nil
                #endif
            }
            return decoded
        case let .macro(reference):
            #if canImport(SayAllMacroRemoteMic)
            // The macro library loads asynchronously. Treat a miss as invalid only after
            // the initial read finishes, otherwise startup would execute a wrong base action.
            if feature.hasLoadedLibrary, feature.savedMacroVersion(id: reference.macroID) == nil {
                return nil
            }
            #else
            // A macro reference is meaningless without the macro component; fall back
            // to the base mapping instead of leaving the button unresponsive.
            return nil
            #endif
            return ConfiguredButtonAction(action: .combinationAction, shortcut: nil, macroID: reference.macroID)
        case let .shortcut(key):
            guard let shortcut = buttonProfilesFeature.shortcut(id: key) else { return nil }
            var flags = NSEvent.ModifierFlags(rawValue: UInt(shortcut.deviceModifierFlags ?? 0))
            for modifier in shortcut.modifiers {
                switch modifier {
                case "command": flags.insert(.command)
                case "shift": flags.insert(.shift)
                case "option": flags.insert(.option)
                case "control": flags.insert(.control)
                case "function": flags.insert(.function)
                default: return nil
                }
            }
            #if SAYALL_BUTTON_PROFILE_BINDING_TEXT
            // 私有组件提供真实键名；缺了它按键页只会显示修饰键符号。
            let keyLabel = buttonProfilesFeature.shortcutLabel(id: key) ?? ""
            #else
            let keyLabel = ""
            #endif
            return ConfiguredButtonAction(action: .customShortcut,
                shortcut: CustomKeyboardShortcut(keyCode: shortcut.keyCode, modifierFlags: flags, keyLabel: keyLabel))
        case .focus:
            // Focus targets live in the private component. Reuse its display resolution so a
            // deleted focus profile falls back instead of silently focusing an unrelated target.
            #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_PROFILE_AUTOSAVE
            if let profileID = profile ?? buttonProfilesFeature.activeProfileID(for: device),
               case .unavailable = buttonProfilesFeature.displayBinding(
                   profile: profileID,
                   button: button.rawValue,
                   trigger: trigger.rawValue
               ) {
                return nil
            }
            #endif
            return ConfiguredButtonAction(action: .focusInput, shortcut: nil)
        }
        #else
        return nil
        #endif
    }

    /// Raw legacy binding access for read-only display and exact copies. The old
    /// `binding` API hides profiles from non-members, while `allProfiles` keeps the
    /// display data available. Writes still go through the normal access-checked path.
    #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
    func rawProfileBinding(device: UUID?, profile: UUID?, button: RemoteButton,
                           trigger: ButtonTrigger) -> RemoteMicButtonProfileBinding? {
        guard let profile else { return nil }
        guard let value = buttonProfilesFeature.allProfiles.first(where: {
            $0.id == profile && ($0.remoteProfileID == nil || $0.remoteProfileID == device)
        }), let button = RemoteMicMacroButton(rawValue: button.rawValue),
           let trigger = RemoteMicMacroTrigger(rawValue: trigger.rawValue) else { return nil }
        return value.bindings[.init(button: button, trigger: trigger)]
    }

    func setRawProfileBinding(_ binding: RemoteMicButtonProfileBinding?, profile: UUID,
                              button: RemoteButton, trigger: ButtonTrigger) {
        buttonProfilesFeature.setBinding(binding, profile: profile,
            button: button.rawValue, trigger: trigger.rawValue)
        objectWillChange.send()
    }

    func legacyProfileHoldMode(profile: UUID, button: RemoteButton) -> String? {
        guard let value = buttonProfilesFeature.allProfiles.first(where: { $0.id == profile }),
              !value.usesGeneratedDefaultName else { return nil }
        if buttonProfilesFeature.buttonProfilesAccessDecision.permitsAccess,
           !buttonProfilesFeature.isButtonProfileEditable(profile: profile) {
            return nil
        }
        return value.holdModes?[button.rawValue]
    }
    #endif

    /// Screenshot/test helper: load profiles synchronously before rendering.
    func loadProfilesForScreenshot() {
        #if canImport(SayAllButtonProfiles) && SAYALL_SCREENSHOT_PROFILE_SEED
        try? buttonProfilesFeature.loadProfilesSynchronously()
        #endif
    }

    /// 方案绑定的显示文案，与键位方案页共用私有组件里同一份格式化结果。
    ///
    /// 返回 nil 有两种含义，调用方都应当回落到基础映射：
    /// 方案没有覆盖这个按键，或私有组件还没提供这套 API。
    func profileBindingText(device: UUID?, profile: UUID? = nil, button: RemoteButton,
                            trigger: ButtonTrigger) -> (compact: String, detailed: String)? {
        guard let resolution = profileBindingResolution(device: device, profile: profile,
            button: button, trigger: trigger) else { return nil }
        return (resolution.compact, resolution.detailed)
    }

    func profileBindingResolution(device: UUID?, profile: UUID? = nil, button: RemoteButton,
                                  trigger: ButtonTrigger) -> (compact: String, detailed: String,
                                                               isAvailable: Bool)? {
        #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_PROFILE_BINDING_TEXT
        guard let resolved = buttonProfilesFeature.resolvedBindingText(
            profile: profile, button: button.rawValue, trigger: trigger.rawValue
        ) else { return nil }
        return (resolved.text.compact, resolved.text.detailed, resolved.source != .unavailable)
        #else
        return nil
        #endif
    }

    func setProfileBinding(_ configured: ConfiguredButtonAction?, profile: UUID,
                           button: RemoteButton, trigger: ButtonTrigger, displayName: String? = nil) {
        #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        let binding: RemoteMicButtonProfileBinding?
        if let configured {
            if configured.action == .combinationAction, let id = configured.macroID,
               let version = feature.savedMacroVersion(id: id) {
                binding = .macro(MacroReference(macroID: id, version: version))
            } else {
                guard let data = try? JSONEncoder().encode(configured) else { return }
                binding = .host(Self.remoteHostActionReference(
                    id: "host.action.\(configured.action.rawValue)",
                    displayName: displayName ?? configured.action.rawValue,
                    payload: data,
                    mouseMoveDistance: configured.isMouseMove ? configured.resolvedMouseMoveDistance : nil
                ))
            }
        } else { binding = nil }
        buttonProfilesFeature.setBinding(binding, profile: profile, button: button.rawValue, trigger: trigger.rawValue)
        #endif
    }

    func executeMacro(id: String?) -> Bool {
        #if canImport(SayAllMacroRemoteMic) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        guard let id else { return false }
        let accepted = feature.executeMacro(id: id)
        AppLogger.shared.write("BUTTON ACTION phase=\(accepted ? "submitted" : "failed") result=\(accepted ? "accepted" : "unavailable_or_busy")")
        return accepted
        #else
        return false
        #endif
    }

    func configurePortableTransfer(settings: AppSettings, beforeApply: @escaping (Data) throws -> Void) {
        #if canImport(SayAllMacroRemoteMic)
        feature.onMacroDeleted = { [weak self, weak settings] macroID in
            settings?.removeMacroReferences(to: macroID)
            #if canImport(SayAllButtonProfiles)
            _ = self?.buttonProfilesFeature.removeMacroReferences(to: macroID) { [weak settings] payload in
                guard let settings,
                      let configured = try? JSONDecoder().decode(ConfiguredButtonAction.self, from: payload)
                else { return false }
                return configured.action == .combinationAction && configured.macroID == macroID
            }
            #endif
        }
        #if canImport(SayAllButtonProfiles)
        buttonProfilesFeature.onMacroDeleted = { [weak self, weak settings] macroID in
            settings?.removeMacroReferences(to: macroID)
            _ = self?.buttonProfilesFeature.removeMacroReferences(to: macroID) { payload in
                guard let configured = try? JSONDecoder().decode(ConfiguredButtonAction.self, from: payload)
                else { return false }
                return configured.action == .combinationAction && configured.macroID == macroID
            }
        }
        #endif
        NotificationCenter.default.publisher(for: RemoteMicPortableTransferController.didCommit)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.mappingImportGeneration &+= 1 }
            .store(in: &subscriptions)
        feature.portableTransfer.hostAdapter = settings.portableHostAdapter(beforeApply: beforeApply)
        feature.portableTransfer.validateConfigurationHostAction = AppSettings.validateConfigurationAction
        #if SAYALL_UNIFIED_BUTTON_CONFIGURATION
        feature.portableTransfer.exportMacroBindings = nil
        feature.portableTransfer.prepareMacroBindings = nil
        #endif
        feature.portableTransfer.$isPresenting.sink { [weak self] active in
            guard let self else { return }
            self.isPortableEditorActive = active
            self.isEditorActive = active || self.isBindingEditorActive
        }.store(in: &subscriptions)
        feature.portableTransfer.logEvent = { AppLogger.shared.write($0) }
        #if canImport(SayAllButtonProfiles)
        buttonProfilesFeature.configurePortableTransfer(feature.portableTransfer)
        #endif
        do { try feature.portableTransfer.recover() }
        catch { AppLogger.shared.write("TRANSFER RECOVERY phase=failed result=recovery_required") }
        #endif
    }

    func portableTransferView(profileID: UUID?, model: XiaomiRemoteModel?, applicationsOnly: Bool = false) -> AnyView {
        #if canImport(SayAllMacroRemoteMic)
        return feature.portableTransferView(selectedRemoteProfileID: profileID,
            remoteModel: AppSettings.portableRemoteModel(model), applicationsOnly: applicationsOnly)
        #else
        return AnyView(EmptyView())
        #endif
    }

    func configurationTransferView(profileID: UUID?, model: XiaomiRemoteModel?) -> AnyView {
        #if canImport(SayAllMacroRemoteMic)
        return AnyView(RemoteMicPortableTransferView(controller: feature.portableTransfer,
            remoteProfileID: profileID, remoteModel: AppSettings.portableRemoteModel(model),
            defaultKinds: [.macro, .application, .buttonProfile, .hostSettings],
            showsEntryButtons: false, defaultExportPurpose: .personalBackup))
        #else
        return AnyView(EmptyView())
        #endif
    }

    func exportedCompleteConfigurationData(settings: AppSettings) throws -> Data {
        #if canImport(SayAllMacroRemoteMic)
        let components = try feature.portableTransfer.exportConfigurationArchive()
        #else
        let components: Data? = nil
        #endif
        return try MacConfigurationBackup(host: settings.completeConfigurationSnapshot(), components: components)
            .encoded(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.0",
                build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "development")
    }

    func validateConfigurationArchive(_ data: Data?) throws {
        guard let data else { return }
        #if canImport(SayAllMacroRemoteMic)
        try feature.portableTransfer.validateConfigurationArchive(data)
        #else
        throw AppConfigurationError.unsupportedVersion
        #endif
    }

    func restoreConfigurationArchive(_ data: Data?, hostAfter: Data) throws -> Bool {
        #if canImport(SayAllMacroRemoteMic)
        // A backup without private modules must not leave unrelated existing actions active.
        try feature.portableTransfer.restoreConfigurationArchive(data ?? Data("{}".utf8), hostAfter: hostAfter)
        return true
        #else
        guard data == nil else { throw AppConfigurationError.unsupportedVersion }
        return false
        #endif
    }

    func requestConfigurationImport(from url: URL) -> Bool {
        #if canImport(SayAllMacroRemoteMic)
        guard url.pathExtension.lowercased() == "sayall" else { return false }
        feature.portableTransfer.requestedOperation = .importFile(url,
            scope: [.macro, .application, .buttonProfile, .hostSettings])
        return true
        #else
        return false
        #endif
    }

    func requestButtonProfileImport(from url: URL) -> Bool {
        #if canImport(SayAllMacroRemoteMic) && canImport(SayAllButtonProfiles)
        guard url.isFileURL, url.pathExtension.lowercased() == "sayall" else { return false }
        feature.portableTransfer.requestedOperation = .importFile(url, scope: [.buttonProfile])
        return true
        #else
        return false
        #endif
    }

    private lazy var deviceProfileInventoryLoaded: Bool = {
        #if canImport(SayAllButtonProfiles) && SAYALL_BUTTON_PROFILE_AUTOSAVE
        return buttonProfilesFeature.reloadMappingProfiles().success
        #elseif canImport(SayAllButtonProfiles)
        return false
        #else
        return true
        #endif
    }()

    private func deviceScopedConfigurationReferences() -> Set<UUID>? {
        guard deviceProfileInventoryLoaded else { return nil }
        var references = Set<UUID>()
        #if canImport(SayAllButtonProfiles)
        references.formUnion(buttonProfilesFeature.allProfiles.compactMap(\.remoteProfileID))
        #endif
        #if canImport(SayAllMacroRemoteMic) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        guard feature.hasLoadedLibrary else { return nil }
        references.formUnion(feature.legacyBindings.compactMap { $0.device })
        #elseif canImport(SayAllMacroRemoteMic)
        return nil
        #endif
        return references
    }

    func attachBindings(to settings: AppSettings, onProfileChange: @escaping (UUID?) -> Void) {
        settings.privateRemoteProfileReferences = { [weak self] in
            self?.deviceScopedConfigurationReferences()
        }
        settings.interactionModeOverride = { [weak self, weak settings] _, button in
            guard settings?.customMappingEnabled == true else { return nil }
            return self?.profileHoldMode(button: button)
        }
        settings.configuredActionOverride = { [weak self, weak settings] device, button, trigger in
            guard let settings, settings.customMappingEnabled else { return nil }
            return self?.profileBinding(device: device, button: button, trigger: trigger)
        }
        #if canImport(SayAllMacroRemoteMic) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        feature.executionEvents.receive(on: DispatchQueue.main).sink { [weak self] event in
            AppLogger.shared.write("MACRO ACTION operation_id=\(event.0) phase=\(event.1) result=\(event.2) elapsed_ms=\(event.3)")
            self?.onMacroExecutionEvent?(event.0, event.1, event.2, event.3)
        }.store(in: &subscriptions)
        feature.changes.receive(on: DispatchQueue.main).sink { [weak self, weak settings] in
            guard let self, let settings else { return }
            DispatchQueue.main.async {
                self.migrateLegacyBindingsIfLoaded(to: settings)
                self.objectWillChange.send()
            }
        }.store(in: &subscriptions)
        // The controller can finish its initial read before this subscription is installed.
        // Check the already-loaded state so migration does not depend on timing.
        migrateLegacyBindingsIfLoaded(to: settings)
        #endif
        #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        var lastActiveProfiles: [UUID?: UUID] = [:]
        var lastProfileBindings: [UUID?: [RemoteMicButtonProfile]] = [:]
        buttonProfilesFeature.changes.receive(on: DispatchQueue.main).sink { [weak self, weak settings] in
            DispatchQueue.main.async {
                guard let self, let settings else { return }
                #if SAYALL_BUTTON_PROFILE_AUTOSAVE && SAYALL_BUTTON_PROFILE_BINDING_TEXT
                self.migrateLegacyShortcutBindingsIfNeeded()
                #endif
                let devices: [UUID?] = [nil] + settings.remoteDeviceProfiles.map { Optional($0.id) }
                for device in devices {
                    let active = self.activeMappingProfileID(device: device)
                    let profiles = self.buttonProfilesFeature.profiles(for: device)
                    if active != lastActiveProfiles[device] || profiles != lastProfileBindings[device] {
                        lastActiveProfiles[device] = active
                        lastProfileBindings[device] = profiles
                        onProfileChange(device)
                    }
                }
                self.objectWillChange.send()
                settings.objectWillChange.send()
            }
        }.store(in: &subscriptions)
        // The controller can finish its initial read before this subscription is installed.
        #if SAYALL_BUTTON_PROFILE_AUTOSAVE && SAYALL_BUTTON_PROFILE_BINDING_TEXT
        migrateLegacyShortcutBindingsIfNeeded()
        #endif
        #endif
    }

    #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION && SAYALL_BUTTON_PROFILE_AUTOSAVE && SAYALL_BUTTON_PROFILE_BINDING_TEXT
    /// Rewrites resolvable legacy shortcut references into self-contained host actions.
    /// Unresolved references are left untouched so the mapping page can keep warning and let
    /// the user re-record or import the missing shortcut instead of silently losing intent.
    func migrateLegacyShortcutBindingsIfNeeded() {
        guard !isMigratingLegacyShortcutBindings,
              !hasPendingPortableImport,
              buttonProfilesFeature.buttonProfilesAccessDecision.permitsAccess
        else { return }
        #if canImport(SayAllMacroRemoteMic)
        guard !feature.portableTransfer.isSaving else { return }
        #endif
        let candidates = legacyShortcutCandidates()
        guard !candidates.isEmpty else { return }
        // Do not mark unresolved refs: the shortcut library may still be loading, and a later
        // change event must be allowed to retry them.
        let resolvable = candidates.filter {
            legacyShortcutMigrationPayload(profileKey: $0.profileKey) != nil
        }
        guard !resolvable.isEmpty else { return }
        isMigratingLegacyShortcutBindings = true
        defer { isMigratingLegacyShortcutBindings = false }

        // Reload the profile document first: a just-committed import may still be waiting for
        // the controller's asynchronous reload. Writing the old in-memory document would
        // overwrite the imported profiles.
        guard buttonProfilesFeature.reloadMappingProfiles().success else {
            // Do not let a persistent reload failure re-trigger from its own change event.
            attemptedLegacyShortcutMigrationKeys.formUnion(resolvable.map(\.migrationKey))
            AppLogger.shared.write(
                "BUTTON PROFILE MIGRATION operation_id=\(UUID().uuidString) " +
                    "action=make_shortcut_self_contained phase=completed result=failed " +
                    "reason=reload_failed candidates=\(resolvable.count)"
            )
            return
        }
        let profiles = buttonProfilesFeature.allProfiles
        let operationID = UUID().uuidString
        var candidatesCount = 0
        var migrated = 0
        var unresolved = 0
        var failed = 0
        for profile in profiles where buttonProfilesFeature.isButtonProfileEditable(profile: profile.id) {
            for (key, binding) in profile.bindings {
                guard case let .shortcut(profileKey) = binding else { continue }
                let migrationKey = Self.legacyShortcutMigrationKey(profile: profile, key: key)
                guard !attemptedLegacyShortcutMigrationKeys.contains(migrationKey) else {
                    continue
                }
                guard let migration = legacyShortcutMigrationPayload(profileKey: profileKey) else {
                    unresolved += 1
                    continue
                }
                // Mark before the write: a failed write also emits a change event, and retrying
                // the same key from that self-triggered event would create an unbounded loop.
                attemptedLegacyShortcutMigrationKeys.insert(migrationKey)
                candidatesCount += 1
                let result = buttonProfilesFeature.writeBinding(
                    .host(migration.reference),
                    profile: profile.id,
                    button: key.button.rawValue,
                    trigger: key.trigger.rawValue
                )
                if result.success { migrated += 1 } else { failed += 1 }
            }
        }
        guard candidatesCount > 0 || unresolved > 0 else { return }
        let result = failed > 0 || unresolved > 0 ? "partial" : "passed"
        AppLogger.shared.write(
            "BUTTON PROFILE MIGRATION operation_id=\(operationID) " +
                "action=make_shortcut_self_contained phase=completed result=\(result) " +
                "profiles=\(profiles.count) candidates=\(candidatesCount) migrated=\(migrated) " +
                "unresolved=\(unresolved) failed=\(failed)"
        )
    }

    private struct LegacyShortcutCandidate {
        let profile: RemoteMicButtonProfile
        let key: RemoteMicButtonBindingKey
        let profileKey: String
        let migrationKey: String
    }

    private func legacyShortcutCandidates() -> [LegacyShortcutCandidate] {
        buttonProfilesFeature.allProfiles.flatMap { profile -> [LegacyShortcutCandidate] in
            guard buttonProfilesFeature.isButtonProfileEditable(profile: profile.id) else {
                return []
            }
            return profile.bindings.compactMap { entry -> LegacyShortcutCandidate? in
                guard case let .shortcut(profileKey) = entry.value else { return nil }
                let migrationKey = Self.legacyShortcutMigrationKey(profile: profile, key: entry.key)
                guard !attemptedLegacyShortcutMigrationKeys.contains(migrationKey) else {
                    return nil
                }
                return LegacyShortcutCandidate(
                    profile: profile,
                    key: entry.key,
                    profileKey: profileKey,
                    migrationKey: migrationKey
                )
            }
        }
    }

    private func legacyShortcutMigrationPayload(
        profileKey: String
    ) -> (reference: RemoteMicHostActionReference, configured: ConfiguredButtonAction)? {
        guard let shortcut = buttonProfilesFeature.shortcut(id: profileKey),
              let keyLabelForDisplay = buttonProfilesFeature.shortcutLabel(id: profileKey),
              let configured = configuredShortcutAction(
                  keyCode: shortcut.keyCode,
                  modifiers: shortcut.modifiers,
                  deviceModifierFlags: shortcut.deviceModifierFlags,
                  keyLabel: keyLabelForDisplay
              ),
              let payload = try? JSONEncoder().encode(configured)
        else { return nil }
        let reference = Self.remoteHostActionReference(
            id: "host.action.customShortcut",
            displayName: Self.shortcutDisplayName(
                keyLabel: keyLabelForDisplay,
                modifierFlags: configured.shortcut?.modifierFlags ?? []
            ),
            payload: payload,
            mouseMoveDistance: nil
        )
        return (reference, configured)
    }

    private static func legacyShortcutMigrationKey(
        profile: RemoteMicButtonProfile,
        key: RemoteMicButtonBindingKey
    ) -> String {
        "\(profile.id.uuidString).\(key.button.rawValue).\(key.trigger.rawValue)"
    }

    /// Converts one local shortcut record into the same executable action the mapping editor
    /// writes. Unknown modifiers stay unresolved instead of producing a different key.
    private func configuredShortcutAction(
        keyCode: UInt16,
        modifiers: [String],
        deviceModifierFlags: UInt64?,
        keyLabel: String
    ) -> ConfiguredButtonAction? {
        var flags = NSEvent.ModifierFlags(rawValue: UInt(deviceModifierFlags ?? 0))
        for modifier in modifiers {
            switch modifier {
            case "command": flags.insert(.command)
            case "shift": flags.insert(.shift)
            case "option": flags.insert(.option)
            case "control": flags.insert(.control)
            case "function": flags.insert(.function)
            default: return nil
            }
        }
        return ConfiguredButtonAction(
            action: .customShortcut,
            shortcut: CustomKeyboardShortcut(
                keyCode: keyCode,
                modifierFlags: flags,
                keyLabel: keyLabel
            )
        )
    }

    /// Host payload text is the fallback shown by the private profile page and the phone remote
    /// when the opaque payload cannot be rendered. Include modifiers so migration does not turn
    /// a visible `⌘C` into a bare `C`.
    private static func shortcutDisplayName(
        keyLabel: String,
        modifierFlags: NSEvent.ModifierFlags
    ) -> String {
        let name = keyLabel.isEmpty ? "Custom Shortcut" : keyLabel
        var prefix = ""
        if modifierFlags.contains(.control) { prefix += "⌃" }
        if modifierFlags.contains(.option) { prefix += "⌥" }
        if modifierFlags.contains(.shift) { prefix += "⇧" }
        if modifierFlags.contains(.command) { prefix += "⌘" }
        if modifierFlags.contains(.function) { prefix += "fn " }
        return prefix + name
    }
    #endif

    #if canImport(SayAllMacroRemoteMic) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
    private func migrateLegacyBindingsIfLoaded(to settings: AppSettings) {
        guard feature.hasLoadedLibrary else { return }
        let legacy = feature.legacyBindings.compactMap { value -> UnifiedButtonBinding? in
            guard let button = RemoteButton(rawValue: value.button),
                  let trigger = ButtonTrigger(rawValue: value.trigger) else { return nil }
            return UnifiedButtonBinding(
                remoteProfileID: value.device,
                button: button,
                trigger: trigger,
                configured: ConfiguredButtonAction(
                    action: .combinationAction,
                    shortcut: nil,
                    macroID: value.macroID
                )
            )
        }
        do { try settings.migrateLegacyMacroBindings(legacy) }
        catch { AppLogger.shared.write("BUTTON CONFIGURATION phase=failed result=migration_backup_failed") }
    }
    #endif

    #if canImport(SayAllMacroRemoteMic) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
    private func bindingUsages(_ settings: AppSettings) -> [RemoteMicBindingUsage] {
        let localization = LocalizationStore(settings: settings)
        /// 绑定所属设备的显示名；没有设备归属时返回 nil，由调用方只保留作用域文案，
        /// 避免出现「基础映射 · 基础映射」这种重复前缀。
        func deviceTitle(_ id: UUID?) -> String? {
            guard let id, let profile = settings.remoteDeviceProfiles.first(where: { $0.id == id }) else {
                return nil
            }
            return RemoteDeviceNamePolicy.displayName(for: profile, among: settings.remoteDeviceProfiles,
                defaultName: localization.text(profile.displayNameFallbackKey))
        }
        /// 方案条目的作用域前缀：方案绑在某个设备下时用设备名，
        /// 没有设备时用「键位方案」。这里不能回落到「基础映射」——
        /// 那是基础映射作用域的文案，出现在方案条目上会让人以为
        /// 这个动作配在基础映射里，而不是配在方案里。
        func profileScopeName(_ id: UUID?) -> String {
            MacroUsageScopeTitle.profile(
                deviceName: deviceTitle(id),
                profileScopeLabel: localization.text("button_mapping.profile_scope_label"))
        }
        var usages = settings.unifiedBaseBindings.compactMap { binding -> RemoteMicBindingUsage? in
            guard binding.configured.action == .combinationAction, let id = binding.configured.macroID else { return nil }
            return RemoteMicBindingUsage(
                id: "base.\(binding.remoteProfileID?.uuidString ?? "default").\(binding.button.rawValue).\(binding.trigger.rawValue)",
                macroID: id, title: MacroUsageScopeTitle.base(
                    deviceName: deviceTitle(binding.remoteProfileID),
                    baseLabel: localization.text("button_mapping.base_profile"))
                    + " · " + binding.button.displayName(using: localization) + " · " + binding.trigger.displayName(using: localization),
                device: binding.remoteProfileID, profile: nil, button: binding.button.rawValue, trigger: binding.trigger.rawValue)
        }
        func appendLegacy(_ bindings: [RemoteButton: [ButtonTrigger: ConfiguredButtonAction]], device: UUID?) {
            for (button, triggers) in bindings {
                for (trigger, configured) in triggers {
                    guard configured.action == .combinationAction, let id = configured.macroID,
                          !usages.contains(where: { $0.device == device && $0.profile == nil && $0.button == button.rawValue && $0.trigger == trigger.rawValue && $0.macroID == id })
                    else { continue }
                    usages.append(RemoteMicBindingUsage(
                        id: "secondary.\(device?.uuidString ?? "default").\(button.rawValue).\(trigger.rawValue).\(id)",
                        macroID: id, title: MacroUsageScopeTitle.base(
                            deviceName: deviceTitle(device),
                            baseLabel: localization.text("button_mapping.base_profile"))
                            + " · " + button.displayName(using: localization) + " · " + trigger.displayName(using: localization),
                        device: device, profile: nil, button: button.rawValue, trigger: trigger.rawValue))
                }
            }
        }
        appendLegacy(settings.secondaryButtonBindings, device: settings.selectedRemoteProfileID)
        for profile in settings.remoteDeviceProfiles {
            appendLegacy(profile.mappings.parsedSecondaryButtonBindings, device: profile.id)
        }
        #if canImport(SayAllButtonProfiles)
        for profile in buttonProfilesFeature.allProfiles {
            for (key, binding) in profile.bindings {
                let id: String?
                switch binding {
                case let .macro(reference): id = reference.macroID
                case let .host(reference):
                    let configured = try? JSONDecoder().decode(ConfiguredButtonAction.self, from: reference.payload)
                    id = configured?.action == .combinationAction ? configured?.macroID : nil
                case .shortcut, .focus: id = nil
                }
                guard let id else { continue }
                usages.append(RemoteMicBindingUsage(id: "\(profile.id).\(key.button.rawValue).\(key.trigger.rawValue)",
                    macroID: id, title: profileScopeName(profile.remoteProfileID) + " · " + buttonProfilesFeature.profileDisplayName(profile) + " · " + (RemoteButton(rawValue: key.button.rawValue)?.displayName(using: localization) ?? key.button.rawValue) + " · " + (ButtonTrigger(rawValue: key.trigger.rawValue)?.displayName(using: localization) ?? key.trigger.rawValue),
                    device: profile.remoteProfileID, profile: profile.id, button: key.button.rawValue, trigger: key.trigger.rawValue))
            }
        }
        #endif
        // Keep legacy private-package bindings visible until they are migrated or cleaned.
        // Unified bindings with the same physical key already represent the active entry.
        let unifiedKeys = Set(usages.filter { $0.profile == nil }.map { "\($0.device?.uuidString ?? "default")|\($0.button)|\($0.trigger)|\($0.macroID)" })
        for legacy in feature.legacyBindings {
            let key = "\(legacy.device?.uuidString ?? "default")|\(legacy.button)|\(legacy.trigger)|\(legacy.macroID)"
            guard !unifiedKeys.contains(key) else { continue }
            let buttonTitle = RemoteButton(rawValue: legacy.button)?.displayName(using: localization) ?? legacy.button
            let triggerTitle = ButtonTrigger(rawValue: legacy.trigger)?.displayName(using: localization) ?? legacy.trigger
            usages.append(RemoteMicBindingUsage(
                id: "legacy.\(legacy.device?.uuidString ?? "default").\(legacy.button).\(legacy.trigger)",
                macroID: legacy.macroID,
                title: ([localization.text("settings.section.macros"), deviceTitle(legacy.device)] + [buttonTitle, triggerTitle])
                    .compactMap { $0 }
                    .joined(separator: " · "),
                device: legacy.device, profile: nil, button: legacy.button, trigger: legacy.trigger))
        }
        return usages.sorted { $0.id < $1.id }
    }
    #endif

    var sectionTitle: String {
        #if canImport(SayAllMacroRemoteMic)
        feature.sectionTitle
        #else
        ""
        #endif
    }

    var sectionSystemImage: String {
        #if canImport(SayAllMacroRemoteMic)
        feature.sectionSystemImage
        #else
        "command.square"
        #endif
    }

    var buttonProfilesSectionTitle: String {
        #if canImport(SayAllButtonProfiles)
        buttonProfilesFeature.buttonProfilesSectionTitle
        #else
        ""
        #endif
    }

    var buttonProfilesSectionSystemImage: String {
        #if canImport(SayAllButtonProfiles)
        buttonProfilesFeature.buttonProfilesSectionSystemImage
        #else
        "rectangle.3.group"
        #endif
    }

    func updateLocaleIdentifier(_ identifier: String) {
        #if canImport(SayAllMacroRemoteMic)
        feature.updateLocaleIdentifier(identifier)
        objectWillChange.send()
        #endif
        #if canImport(SayAllButtonProfiles)
        buttonProfilesFeature.updateLocaleIdentifier(identifier)
        objectWillChange.send()
        #endif
    }

    func refreshAccessIfNeeded(force: Bool = false) {
#if canImport(SayAllMacroRemoteMic)
        feature.refreshAccessIfNeeded(force: force)
#endif
#if canImport(SayAllButtonProfiles)
        buttonProfilesFeature.refreshAccessIfNeeded(force: force)
#endif
    }

    var supportsBackgroundItemPermission: Bool {
        #if canImport(SayAllMacroRemoteMic) && SAYALL_MACRO_BACKGROUND_ITEM_PERMISSION
        true
        #else
        backgroundItemPermissionScreenshotFixture != nil
        #endif
    }

    func setBackgroundItemPermissionForScreenshot(_ state: SettingsBackgroundItemState) {
        backgroundItemPermissionScreenshotFixture = state
        backgroundItemPermission = state
    }

    @MainActor
    @discardableResult
    func recheckBackgroundItemPermission() async -> SettingsBackgroundItemState {
        if let backgroundItemPermissionScreenshotFixture {
            backgroundItemPermission = backgroundItemPermissionScreenshotFixture
            return backgroundItemPermissionScreenshotFixture
        }
        #if canImport(SayAllMacroRemoteMic) && SAYALL_MACRO_BACKGROUND_ITEM_PERMISSION
        let permission = await feature.recheckBackgroundItemPermission()
        let state = SettingsBackgroundItemState(permission)
        backgroundItemPermission = state
        return state
        #else
        backgroundItemPermission = .unknown
        return .unknown
        #endif
    }

    func openBackgroundItemSettings() {
        #if canImport(SayAllMacroRemoteMic) && SAYALL_MACRO_BACKGROUND_ITEM_PERMISSION
        feature.openBackgroundItemSettings()
        #endif
    }

    func updateButtonProfilesAccess(_ decision: HostButtonProfilesAccessDecision) {
        #if canImport(SayAllButtonProfiles)
        #if SAYALL_TEST_BUTTON_PROFILES_FREE
        buttonProfilesFeature.updateButtonProfilesAccess(
            .allowed(validUntil: .distantFuture)
        )
        #else
        let packageDecision: ButtonProfilesAccessDecision
        switch decision {
        case let .allowed(validUntil):
            packageDecision = .allowed(validUntil: validUntil)
        case let .temporarilyOffline(validUntil):
            packageDecision = .temporarilyOffline(validUntil: validUntil)
        case .authorized:
            #if SAYALL_PROFILES_AUTHORIZED_ACCESS
            packageDecision = .authorized
            #else
            packageDecision = .unavailable
            #endif
        case .requiresPlus:
            packageDecision = .requiresPlus
        case .unavailable:
            packageDecision = .unavailable
        }
        buttonProfilesFeature.updateButtonProfilesAccess(packageDecision)
        #endif
        #endif
    }

    func setEditorActive(_ active: Bool) {
        isBindingEditorActive = active && (isFeatureVisible || isButtonProfilesVisible)
        isEditorActive = isBindingEditorActive || isPortableEditorActive
    }

    func activeButtonProfileTitle(
        remoteProfileID: UUID?,
        button: String,
        trigger: String
    ) -> String? {
        #if canImport(SayAllButtonProfiles)
        return buttonProfilesFeature.activeBindingDisplayName(
            remoteProfileID: remoteProfileID,
            button: button,
            trigger: trigger
        )
        #else
        return nil
        #endif
    }

    var buttonProfileChanges: AnyPublisher<Void, Never> {
        #if canImport(SayAllButtonProfiles)
        return buttonProfilesFeature.changes
        #else
        return Empty().eraseToAnyPublisher()
        #endif
    }

    func revealEnrollment() {
#if canImport(SayAllMacroRemoteMic)
        enrollmentRevealRequested = true
        shouldShowEnrollment = true
#endif
    }

    func settingsView(
        selectedRemoteProfileID: UUID?,
        remoteModel: XiaomiRemoteModel?,
        configuredActionTitle: @escaping (String, String) -> String?,
        settings: AppSettings? = nil,
        onEditBinding: @escaping (UUID?, UUID?, RemoteButton, ButtonTrigger) -> Void = { _, _, _, _ in },
        onBindToButton: @escaping () -> Void = {}
    ) -> AnyView {
        #if SAYALL_UNIFIED_BUTTON_CONFIGURATION && canImport(SayAllMacroRemoteMic)
        #if SAYALL_MACRO_MISSING_BINDING_CLEANUP
        return feature.settingsView(
            selectedRemoteProfileID: selectedRemoteProfileID,
            remotePresentation: combinationActionsRemotePresentation(for: remoteModel),
            configuredActionTitle: configuredActionTitle,
            usages: settings.map(bindingUsages) ?? [],
            onEditBinding: { usage in
                guard let button = RemoteButton(rawValue: usage.button),
                      let trigger = ButtonTrigger(rawValue: usage.trigger) else { return }
                onEditBinding(usage.device, usage.profile, button, trigger)
            },
            onBindToButton: onBindToButton,
            onRemoveMissingBindings: { [weak self] usages in
                guard let self, let settings else { return false }
                #if canImport(SayAllButtonProfiles)
                guard self.buttonProfilesFeature.canCleanMacroReferences else { return false }
                #endif
                guard !settings.corruptedSettingKeys.contains("unifiedBaseBindings") else { return false }
                let macroIDs = Set(usages.map(\.macroID))
                for macroID in macroIDs {
                    settings.removeMacroReferences(to: macroID)
                    _ = self.feature.removeMacroReferences(to: macroID)
                    #if canImport(SayAllButtonProfiles)
                    _ = self.buttonProfilesFeature.removeMacroReferences(to: macroID) { payload in
                        guard let configured = try? JSONDecoder().decode(ConfiguredButtonAction.self, from: payload)
                        else { return false }
                        return configured.action == .combinationAction && configured.macroID == macroID
                    }
                    #endif
                }
                let remaining = self.bindingUsages(settings).contains { macroIDs.contains($0.macroID) }
                    || self.feature.legacyBindings.contains { macroIDs.contains($0.macroID) }
                return !remaining
            })
        #else
        return feature.settingsView(
            selectedRemoteProfileID: selectedRemoteProfileID,
            remotePresentation: combinationActionsRemotePresentation(for: remoteModel),
            configuredActionTitle: configuredActionTitle,
            usages: settings.map(bindingUsages) ?? [],
            onEditBinding: { usage in
                guard let button = RemoteButton(rawValue: usage.button),
                      let trigger = ButtonTrigger(rawValue: usage.trigger) else { return }
                onEditBinding(usage.device, usage.profile, button, trigger)
            },
            onBindToButton: onBindToButton)
        #endif
        #else

        #if canImport(SayAllMacroRemoteMic)
        #if SAYALL_MACRO_REMOTE_CAPABILITIES
        feature.settingsView(
            selectedRemoteProfileID: selectedRemoteProfileID,
            remotePresentation: combinationActionsRemotePresentation(for: remoteModel),
            configuredActionTitle: configuredActionTitle,
            onBindingEditorActivityChanged: { [weak self] active in
                self?.setEditorActive(active)
            }
        )
        #else
        feature.settingsView(
            selectedRemoteProfileID: selectedRemoteProfileID,
            configuredActionTitle: configuredActionTitle,
            onBindingEditorActivityChanged: { [weak self] active in
                self?.setEditorActive(active)
            }
        )
        #endif
        #else
        AnyView(EmptyView())
        #endif
        #endif
    }

    func enrollmentView() -> AnyView {
        #if canImport(SayAllMacroRemoteMic)
        feature.enrollmentView()
        #else
        AnyView(EmptyView())
        #endif
    }

    #if canImport(SayAllButtonProfiles)
    private static func remoteHostActionReference(
        id: String,
        displayName: String,
        payload: Data,
        mouseMoveDistance: Int?
    ) -> RemoteMicHostActionReference {
        #if SAYALL_BUTTON_PROFILE_MOUSE_DISTANCE
        return RemoteMicHostActionReference(
            id: id,
            displayName: displayName,
            payload: payload,
            mouseMoveDistance: mouseMoveDistance
        )
        #else
        return RemoteMicHostActionReference(
            id: id,
            displayName: displayName,
            payload: payload
        )
        #endif
    }
    #endif

    func buttonProfilesView(
        selectedRemoteProfileID: UUID?,
        remoteModel: XiaomiRemoteModel?,
        hostActionSections: [ButtonProfileHostActionSection],
        settings: AppSettings? = nil,
        holdSummaryProvider: ((UUID, String) -> String)? = nil,
        holdModeProvider: ((UUID, String) -> String?)? = nil,
        onChooseApplication: ((@escaping (String) -> Void) -> Void)? = nil,
        onEditKeys: @escaping (UUID) -> Void = { _ in },
        onChooseCustomApplication: ((@escaping (String, String, Data) -> Void) -> Void)? = nil,
        chromecastReservedControlIDs: Set<String> = ["left", "right", "select"],
        membershipNotice: AnyView = AnyView(EmptyView())
    ) -> AnyView {
        #if canImport(SayAllButtonProfiles)
        let mappedHostActionSections = hostActionSections.map { section in
            RemoteMicHostActionSection(
                id: section.id,
                title: section.title,
                actions: section.actions.map { action in
                    RemoteMicHostActionDescriptor(
                        reference: Self.remoteHostActionReference(
                            id: action.id,
                            displayName: action.title,
                            payload: action.payload,
                            mouseMoveDistance: action.mouseMoveDistance
                        ),
                        detail: action.detail,
                        systemImage: action.systemImage,
                        isAvailable: action.isAvailable
                    )
                }
            )
        }
        let summaries = settings.map { baseBindingSummaries($0, remoteProfileID: selectedRemoteProfileID) } ?? []
        let applicationCallback: ((@escaping (RemoteMicHostActionReference) -> Void) -> Void)? =
            onChooseCustomApplication.map { callback in
                { (completion: @escaping (RemoteMicHostActionReference) -> Void) in
                    callback { id, displayName, payload in
                        completion(Self.remoteHostActionReference(
                            id: id,
                            displayName: displayName,
                            payload: payload,
                            mouseMoveDistance: nil
                        ))
                    }
                }
            }
        #if SAYALL_MACRO_REMOTE_CAPABILITIES
        let presentation = buttonProfilesRemotePresentation(
            for: remoteModel,
            chromecastReservedControlIDs: chromecastReservedControlIDs
        )
        #if SAYALL_BUTTON_PROFILE_RESOLVED_HOLD
        return buttonProfilesFeature.buttonProfilesView(
            selectedRemoteProfileID: selectedRemoteProfileID,
            remotePresentation: presentation,
            hostActionSections: mappedHostActionSections,
            baseBindingSummaries: summaries,
            holdSummaryProvider: holdSummaryProvider,
            holdModeProvider: holdModeProvider,
            onChooseApplication: onChooseApplication,
            onEditKeys: onEditKeys,
            membershipNotice: membershipNotice,
            onChooseCustomApplication: applicationCallback
        )
        #else
        return buttonProfilesFeature.buttonProfilesView(
            selectedRemoteProfileID: selectedRemoteProfileID,
            remotePresentation: presentation,
            hostActionSections: mappedHostActionSections,
            baseBindingSummaries: summaries,
            holdSummaryProvider: holdSummaryProvider,
            onChooseApplication: onChooseApplication,
            onEditKeys: onEditKeys,
            membershipNotice: membershipNotice,
            onChooseCustomApplication: applicationCallback
        )
        #endif
        #else
        #if SAYALL_BUTTON_PROFILE_RESOLVED_HOLD
        return buttonProfilesFeature.buttonProfilesView(
            selectedRemoteProfileID: selectedRemoteProfileID,
            hostActionSections: mappedHostActionSections,
            baseBindingSummaries: summaries,
            holdSummaryProvider: holdSummaryProvider,
            holdModeProvider: holdModeProvider,
            onChooseApplication: onChooseApplication,
            onEditKeys: onEditKeys,
            onChooseCustomApplication: applicationCallback
        )
        #else
        return buttonProfilesFeature.buttonProfilesView(
            selectedRemoteProfileID: selectedRemoteProfileID,
            hostActionSections: mappedHostActionSections,
            baseBindingSummaries: summaries,
            holdSummaryProvider: holdSummaryProvider,
            onChooseApplication: onChooseApplication,
            onEditKeys: onEditKeys,
            onChooseCustomApplication: applicationCallback
        )
        #endif
        #endif
        #else
        return AnyView(EmptyView())
        #endif
    }

    #if canImport(SayAllButtonProfiles) && canImport(SayAllMacroRemoteMic)
    private func baseBindingSummaries(
        _ settings: AppSettings,
        remoteProfileID: UUID?
    ) -> [SayAllButtonProfiles.RemoteMicBaseBindingSummary] {
        let localization = LocalizationStore(settings: settings)
        return SayAllButtonProfiles.RemoteMicButtonProfileContract.commonButtons.flatMap { profileButton in
            guard let button = RemoteButton(rawValue: profileButton.rawValue) else {
                return [SayAllButtonProfiles.RemoteMicBaseBindingSummary]()
            }
            return ButtonTrigger.allCases.compactMap { trigger in
                let configured = settings.configuredBaseAction(
                    for: button,
                    trigger: trigger,
                    profileID: remoteProfileID
                )
                guard configured.action != .disabled else { return nil }
                return SayAllButtonProfiles.RemoteMicBaseBindingSummary(
                    button: profileButton.rawValue,
                    trigger: trigger.rawValue,
                    displayName: baseBindingTitle(
                        settings: settings,
                        localization: localization,
                        configured: configured
                    )
                )
            }
        }
    }

    private func baseBindingTitle(
        settings: AppSettings,
        localization: LocalizationStore,
        configured: ConfiguredButtonAction
    ) -> String {
        if configured.action == .combinationAction {
            return feature.libraryActions.first { $0.id == configured.macroID }?.name
                ?? localization.text("button_mapping.macro_unavailable")
        }
        if configured.action == .customShortcut, let shortcut = configured.shortcut {
            return shortcut.visualDisplayName(using: localization)
        }
        if configured.action == .openCustomApplication {
            return settings.customApplicationProfile(id: configured.applicationProfileID)?.displayName
                ?? localization.text("custom_application.not_configured")
        }
        // 与按键页、方案页共用同一套动作语义名，不再单独特判方向符号与音量短标签。
        return configured.action.displayName(using: localization)
    }
    #endif

    #if SAYALL_MACRO_REMOTE_CAPABILITIES && canImport(SayAllMacroRemoteMic)
    private func combinationActionsRemotePresentation(
        for model: XiaomiRemoteModel?
    ) -> SayAllMacroRemoteMic.RemoteMicRemotePresentation {
        switch model {
        case .rc001:
            return SayAllMacroRemoteMic.RemoteMicRemotePresentation.xiaomiRC001(displayName: "RC001")
        case .rc003, .unknown, nil:
            return SayAllMacroRemoteMic.RemoteMicRemotePresentation.xiaomiRC003(displayName: "RC003")
        case .chromecastVoiceRemote:
            #if SAYALL_CHROMECAST_ENABLED && canImport(SayAllChromecast)
            let anchors = Dictionary(uniqueKeysWithValues: ChromecastMappingCanvas.placements.compactMap { placement in
                RemoteMicMacroButton(rawValue: placement.controlID == "select" ? "ok" : placement.controlID)
                    .map { ($0, placement.anchor) }
            })
            return RemoteMicRemotePresentation(
                capabilities: RemoteMicRemoteModelCatalog.capabilities(for: RemoteMicRemoteModelID.chromecastVoiceRemote)!,
                displayName: "Chromecast Voice Remote", image: ChromecastMappingCanvas.remoteImage,
                aspectRatio: ChromecastMappingCanvas.remoteSize.width / ChromecastMappingCanvas.remoteSize.height,
                anchors: anchors)
            #else
            return RemoteMicRemotePresentation(
                capabilities: RemoteMicRemoteModelCatalog.capabilities(for: RemoteMicRemoteModelID.chromecastVoiceRemote)!,
                displayName: "Chromecast Voice Remote", image: nil, aspectRatio: 155.0 / 510.0, anchors: [:])
            #endif
        case .appleSiriRemoteA2854, .appleSiriRemoteA2540:
            #if SAYALL_SIRI_REMOTE_ENABLED && canImport(SayAllSiriRemote)
            let siriModel: SayAllSiriRemoteModel = model == .appleSiriRemoteA2540
                ? .a2540
                : .a2854
            let source = SayAllSiriRemoteDevicePresentation.presentation(for: siriModel)
            let capabilities = SayAllMacroRemoteMic.RemoteMicRemoteModelCatalog.capabilities(
                for: source.model.stableModelID
            )!
            let anchors = Dictionary(uniqueKeysWithValues: source.anchors.compactMap {
                controlID, anchor in
                combinationActionsMacroButton(forSiriControlID: controlID).map { ($0, anchor) }
            })
            return SayAllMacroRemoteMic.RemoteMicRemotePresentation(
                capabilities: capabilities,
                displayName: source.displayName,
                image: source.image,
                aspectRatio: source.aspectRatio,
                anchors: anchors
            )
            #else
            let modelID = model == .appleSiriRemoteA2540
                ? SayAllMacroRemoteMic.RemoteMicRemoteModelID.appleSiriRemoteA2540
                : SayAllMacroRemoteMic.RemoteMicRemoteModelID.appleSiriRemoteA2854
            return SayAllMacroRemoteMic.RemoteMicRemotePresentation(
                capabilities: SayAllMacroRemoteMic.RemoteMicRemoteModelCatalog.capabilities(for: modelID)!,
                displayName: "Siri Remote",
                image: nil,
                aspectRatio: 423.0 / 1510.0,
                anchors: [:]
            )
            #endif
        }
    }

    private func combinationActionsMacroButton(
        forSiriControlID controlID: String
    ) -> SayAllMacroRemoteMic.RemoteMicMacroButton? {
        switch controlID {
        case "power": .power
        case "up": .up
        case "left": .left
        case "select": .ok
        case "right": .right
        case "down": .down
        case "back": .back
        case "tv": .tv
        case "play_pause": .playPause
        case "volume_up": .volumeUp
        case "mute": .mute
        case "volume_down": .volumeDown
        default: nil
        }
    }

    #if canImport(SayAllButtonProfiles)
    private func buttonProfilesRemotePresentation(
        for model: XiaomiRemoteModel?,
        chromecastReservedControlIDs: Set<String>
    ) -> SayAllButtonProfiles.RemoteMicRemotePresentation {
        let source = combinationActionsRemotePresentation(for: model)
        guard model == .chromecastVoiceRemote else { return source }
        let reserved = Set(chromecastReservedControlIDs.compactMap {
            RemoteMicMacroButton(rawValue: $0 == "select" ? "ok" : $0)
        })
        return RemoteMicRemotePresentation(
            capabilities: RemoteMicRemoteCapabilities(modelID: source.capabilities.modelID,
                configurableButtons: RemoteMicRemoteModelCatalog.chromecastButtons, reservedButtons: reserved),
            displayName: source.displayName, image: source.image,
            aspectRatio: source.aspectRatio, anchors: source.anchors)
    }
    #endif
    #endif

    /// 私有按键方案当前有没有给这个按键/触发方式配东西。
    ///
    /// 统一按键配置下 `hasActiveBinding` 恒为 false（那条执行路径不再由私有绑定接管，
    /// 私有方案改由 `configuredActionOverride` 生效）。直接拿它判断「有没有绑定」会得出
    /// 相反的结论，诊断日志会一直报 missing。这里单独问私有组件一次，**只用于日志**，
    /// 不参与任何执行或按键手势判定。
    func hasProfileBinding(button: RemoteButton, trigger: ButtonTrigger) -> Bool {
        #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        return buttonProfilesFeature.binding(device: nil, profile: nil,
            button: button.rawValue, trigger: trigger.rawValue) != nil
        #else
        return false
        #endif
    }

    func hasActiveBinding(profileID: UUID?, button: RemoteButton, trigger: ButtonTrigger) -> Bool {
        #if SAYALL_UNIFIED_BUTTON_CONFIGURATION
        return false
        #else
        #if canImport(SayAllButtonProfiles)
        if buttonProfilesFeature.hasActiveBinding(remoteProfileID: profileID, button: button.rawValue, trigger: trigger.rawValue) { return true }
        #endif
        #if canImport(SayAllMacroRemoteMic)
        return feature.hasActiveBinding(remoteProfileID: profileID, button: button.rawValue, trigger: trigger.rawValue)
        #else
        return false
        #endif
        #endif
    }

    func noteButtonInteraction(button: RemoteButton) {
#if canImport(SayAllMacroRemoteMic)
        feature.noteButtonInteraction(button: button.rawValue)
#endif
#if canImport(SayAllButtonProfiles)
        buttonProfilesFeature.noteButtonInteraction(button: button.rawValue)
#endif
    }

    @discardableResult
    func executeBoundMacro(
        profileID: UUID?,
        button: RemoteButton,
        trigger: ButtonTrigger
    ) -> Bool {
        #if canImport(SayAllMacroRemoteMic)
        feature.executeBoundMacro(
            remoteProfileID: profileID,
            button: button.rawValue,
            trigger: trigger.rawValue
        )
        #else
        false
        #endif
    }

    @discardableResult
    func executeBoundAction(profileID: UUID?, button: RemoteButton, trigger: ButtonTrigger,
                           hostActionPerformer: (Data) -> Bool,
                           shortcutPerformer: (UInt16, [String]) -> Bool,
                            exactShortcutPerformer: ((UInt16,[String],UInt64) -> Bool)? = nil) -> Bool {
        #if SAYALL_UNIFIED_BUTTON_CONFIGURATION
        return false
        #else
        #if canImport(SayAllButtonProfiles)
        if buttonProfilesFeature.executeBoundAction(remoteProfileID: profileID, button: button.rawValue,
            trigger: trigger.rawValue, hostActionPerformer: hostActionPerformer, shortcutPerformer: shortcutPerformer,
            exactShortcutPerformer: exactShortcutPerformer) { return true }
        #endif
        return executeBoundMacro(profileID: profileID, button: button, trigger: trigger)
        #endif
    }

    func stop() {
#if canImport(SayAllMacroRemoteMic)
        feature.stop()
#endif
#if canImport(SayAllButtonProfiles)
        buttonProfilesFeature.stop()
#endif
    }
}
