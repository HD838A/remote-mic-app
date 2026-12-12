import AppKit
import Foundation

/// Tools exposed by the dedicated Voice Input page.
///
/// This list is intentionally separate from `OnboardingVoiceTool`: onboarding only
/// shows tools whose installation can be confirmed through public system APIs,
/// while the settings page also offers documented guide entries for other tools.
enum VoiceInputTool: String, Codable, CaseIterable, Identifiable {
    case vokie
    case typeless
    case doubao
    case weixin
    case qianwen
    case chatterfly
    case other

    var id: String { rawValue }

    var titleKey: String { "voice_input.tool.\(rawValue).title" }
    var detailKey: String { "voice_input.tool.\(rawValue).detail" }

    var websiteURL: URL? {
        switch self {
        case .vokie: AppLinks.vokieWebsite
        case .typeless: AppLinks.typelessWebsite
        case .doubao: AppLinks.doubaoInputMethod
        case .weixin: AppLinks.wechatInputMethod
        case .qianwen: AppLinks.qianwenInputMethod
        case .chatterfly: AppLinks.chatterflyWebsite
        case .other: nil
        }
    }

    var requiresFunctionTap: Bool {
        self == .typeless || self == .other
    }

    /// Choosing this tool also selects the key the tool expects by default.
    /// Qianwen ships with Right Option; the other tools keep the user's key.
    var preferredVoiceKeyMode: VoiceKeyMode? {
        self == .qianwen ? .rightOption : nil
    }

    var onboardingTool: OnboardingVoiceTool? {
        switch self {
        case .vokie: .vokie
        case .typeless: .typeless
        case .doubao: .doubao
        case .weixin: .weixin
        case .qianwen, .chatterfly, .other: .other
        }
    }

    static func initial(for onboarding: OnboardingVoiceTool) -> Self {
        switch onboarding {
        case .vokie: .vokie
        case .typeless: .typeless
        case .doubao: .doubao
        case .weixin: .weixin
        case .other: .other
        case .unselected: .typeless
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
        case .dictation: "Fn"
        case .translate: "译"
        case .ask: "问"
        case .custom: "自"
        }
    }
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
            let shortcut = customShortcut?.isValidVoiceTriggerShortcut == true ? customShortcut : nil
            return .init(
                startShortcut: shortcut,
                stopsWithFunctionKey: shortcut?.modifierFlags.contains(.function) ?? true,
                requiresFunctionTap: true
            )
        case .vokie, .doubao, .weixin, .qianwen, .chatterfly:
            return .hold
        }
    }
}

extension CustomKeyboardShortcut {
    /// Typeless 翻译：Fn + Left Shift 启动，结束时仍发送普通 Fn。
    static let typelessTranslateStart = CustomKeyboardShortcut(
        keyCode: 56,
        modifierFlags: [.function],
        keyLabel: "Shift"
    )

    /// Typeless 问任何问题：Fn + Space 启动，结束时仍发送普通 Fn。
    static let typelessAskStart = CustomKeyboardShortcut(
        keyCode: 49,
        modifierFlags: [.function],
        keyLabel: "Space"
    )
}
