import AppKit
import Foundation

/// Tools exposed by the dedicated Voice Input page.
///
/// The page only offers Vokie, Typeless, and the manual “other” entry. Doubao,
/// WeType, Chatterfly, and Qianwen remain decodable solely so previously stored
/// values and old configuration files do not fail to load; they are never shown
/// or selectable on the settings page.
enum VoiceInputTool: String, Codable, CaseIterable, Identifiable {
    case vokie
    case typeless
    case qianwen
    case doubao
    case weixin
    case chatterfly
    case other

    static let settingsPageTools: [Self] = [.other, .vokie, .typeless]

    var id: String { rawValue }

    var isVisibleInSettingsPage: Bool { Self.settingsPageTools.contains(self) }

    /// Legacy or unsupported values resolve to the generic voice-input tool.
    /// Only Vokie and Typeless keep a previously selected non-default tool.
    var settingsPageResolution: Self {
        switch self {
        case .vokie, .typeless, .other: self
        case .qianwen, .doubao, .weixin, .chatterfly: .other
        }
    }

    /// System input-source IDs for removed input-method tools. Used only when
    /// migrating an existing user's saved selection into automatic switching.
    var legacyInputSourceID: String? {
        switch self {
        case .doubao: "com.bytedance.inputmethod.doubaoime.pinyin"
        case .weixin: "com.tencent.inputmethod.wetype.pinyin"
        case .chatterfly: "com.tencent.inputmethod.chatterfly.pinyin"
        case .vokie, .typeless, .qianwen, .other: nil
        }
    }

    var titleKey: String { "voice_input.tool.\(rawValue).title" }
    var detailKey: String { "voice_input.tool.\(rawValue).detail" }

    var websiteURL: URL? {
        switch self {
        case .vokie: AppLinks.vokieWebsite
        case .typeless: AppLinks.typelessWebsite
        case .qianwen, .doubao, .weixin, .chatterfly, .other: nil
        }
    }

    /// Applications are detected through Launch Services. No third-party bundle
    /// contents or private preference files are read.
    var applicationBundleIdentifier: String? {
        switch self {
        case .vokie: "com.vokie.desktop"
        case .typeless: "now.typeless.desktop"
        case .qianwen, .doubao, .weixin, .chatterfly, .other: nil
        }
    }

    var isApplication: Bool { applicationBundleIdentifier != nil }

    var settingsDestination: VoiceInputToolSettingsDestination {
        switch self {
        case .typeless: return .applicationMenu
        case .vokie: return .applicationOnly
        case .qianwen, .doubao, .weixin, .chatterfly, .other: return .manual
        }
    }

    func installationState(
        applicationURL: (String) -> URL?
    ) -> VoiceInputToolInstallationState {
        guard let applicationBundleIdentifier else { return .manual }
        return applicationURL(applicationBundleIdentifier) == nil ? .notInstalled : .installed
    }

    static func pageTools() -> [VoiceInputTool] {
        settingsPageTools
    }

    var requiresFunctionTap: Bool {
        self == .typeless
    }

    /// Vokie can also use a saved toggle binding, but selecting it defaults to hold.
    var supportsSavedFnTap: Bool {
        requiresFunctionTap || self == .vokie
    }

    /// Choosing Qianwen in a legacy configuration also selected Right Option.
    var preferredVoiceKeyMode: VoiceKeyMode? {
        self == .qianwen ? .rightOption : nil
    }

    var onboardingTool: OnboardingVoiceTool? {
        switch self {
        case .vokie: .vokie
        case .typeless: .typeless
        case .other: .other
        case .qianwen, .doubao, .weixin, .chatterfly: nil
        }
    }

    static func initial(for onboarding: OnboardingVoiceTool) -> Self {
        switch onboarding {
        case .vokie: .vokie
        case .typeless: .typeless
        case .other, .unselected: .other
        }
    }
}

enum VoiceInputMode: String, Codable, CaseIterable, Identifiable {
    case dictation
    case translate
    case ask
    case custom

    var id: String { rawValue }

    var titleKey: String { "voice_input.mode.\(rawValue).title" }
    var tagKey: String { "voice_input.mode.\(rawValue).tag" }
    var icon: String {
        switch self {
        case .dictation: "说"
        case .translate: "译"
        case .ask: "问"
        case .custom: "自"
        }
    }
}

enum VoiceInputToolInstallationState: Equatable {
    case installed
    case notInstalled
    case manual
}

enum VoiceInputToolSettingsDestination: Equatable {
    /// The tool exposes a normal Settings/Preferences menu item. SayAll can
    /// activate the app and press that public menu item through Accessibility.
    case applicationMenu
    /// The app is installed, but no public Settings entry was observed. SayAll
    /// can open the app and leave the user to its visible UI.
    case applicationOnly
    /// The user supplied a tool SayAll cannot discover or open.
    case manual
}

/// What a tool needs for one voice session. The caller still gates this on the
/// current voice key mode and Fn-tap preference.
struct VoiceInputTriggerPlan: Equatable {
    let startShortcut: CustomKeyboardShortcut?
    let stopsWithFunctionKey: Bool
    let requiresFunctionTap: Bool

    static let hold = Self(
        startShortcut: nil,
        stopsWithFunctionKey: false,
        requiresFunctionTap: false
    )
}

extension VoiceInputTool {
    func triggerPlan(
        mode: VoiceInputMode,
        customShortcut: CustomKeyboardShortcut?
    ) -> VoiceInputTriggerPlan {
        switch self {
        case .typeless:
            switch mode {
            case .dictation:
                return .init(startShortcut: nil, stopsWithFunctionKey: true, requiresFunctionTap: true)
            case .translate:
                return .init(
                    startShortcut: .typelessTranslateStart,
                    stopsWithFunctionKey: true,
                    requiresFunctionTap: true
                )
            case .ask:
                return .init(
                    startShortcut: .typelessAskStart,
                    stopsWithFunctionKey: true,
                    requiresFunctionTap: true
                )
            case .custom:
                let shortcut = customShortcut?.isValidVoiceTriggerShortcut == true ? customShortcut : nil
                return .init(
                    startShortcut: shortcut,
                    stopsWithFunctionKey: shortcut?.modifierFlags.contains(.function) ?? true,
                    requiresFunctionTap: true
                )
            }
        case .other:
            // 语音输入工具只使用当前语音键的按住/松开语义。
            // 自定义触发快捷键录入暂不提供。
            return .hold
        case .vokie, .doubao, .weixin, .qianwen, .chatterfly:
            return .hold
        }
    }
}

extension CustomKeyboardShortcut {
    /// Typeless 翻译：Fn + Left Shift 启动，结束时仍发送普通 Fn。
    static let typelessTranslateStart = CustomKeyboardShortcut(
        keyCode: 56,
        modifierFlags: [.function, .shift],
        keyLabel: "Shift"
    )

    /// Typeless 问任何问题：Fn + Space 启动，结束时仍发送普通 Fn。
    static let typelessAskStart = CustomKeyboardShortcut(
        keyCode: 49,
        modifierFlags: [.function],
        keyLabel: "Space"
    )
}
