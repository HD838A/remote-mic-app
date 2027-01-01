import Foundation

/// UI-only state for the dismissible shortcut hint shown after switching voice
/// tools or the automatic input-source target. It never reads or changes a
/// third-party app's settings.
enum VoiceInputSwitchHint: Equatable {
    case tool(previous: VoiceInputTool, current: VoiceInputTool)
    case targetInputSource(previousID: String, currentID: String, previousName: String)

    var id: String {
        switch self {
        case let .tool(previous, current):
            return "tool:\(previous.rawValue)->\(current.rawValue)"
        case let .targetInputSource(previousID, currentID, _):
            return "target:\(previousID)->\(currentID)"
        }
    }

    var logKind: String {
        switch self {
        case .tool: return "tool"
        case .targetInputSource: return "input_source"
        }
    }

    var previousTool: VoiceInputTool? {
        guard case let .tool(previous, _) = self else { return nil }
        return previous
    }

    var currentTool: VoiceInputTool? {
        guard case let .tool(_, current) = self else { return nil }
        return current
    }

    var previousTargetName: String? {
        guard case let .targetInputSource(_, _, previousName) = self else { return nil }
        return previousName
    }
}

/// Remembers dismissals for the lifetime of the settings page view so the same
/// transition does not keep asking after the user already handled it.
struct VoiceInputSwitchHintState: Equatable {
    private(set) var activeHint: VoiceInputSwitchHint?
    private(set) var isExpanded = false
    private(set) var dismissedIDs: Set<String> = []

    @discardableResult
    mutating func present(_ hint: VoiceInputSwitchHint) -> Bool {
        guard !dismissedIDs.contains(hint.id) else {
            if activeHint?.id == hint.id {
                activeHint = nil
                isExpanded = false
            }
            return false
        }
        activeHint = hint
        isExpanded = false
        return true
    }

    mutating func toggleExpanded() -> Bool? {
        guard activeHint != nil else { return nil }
        isExpanded.toggle()
        return isExpanded
    }

    @discardableResult
    mutating func dismiss() -> VoiceInputSwitchHint? {
        guard let hint = activeHint else { return nil }
        dismissedIDs.insert(hint.id)
        activeHint = nil
        isExpanded = false
        return hint
    }

    mutating func clearTargetHint() {
        guard let hint = activeHint, case .targetInputSource = hint else { return }
        activeHint = nil
        isExpanded = false
    }
}

/// Explicit fixtures used only by the offscreen production settings renderer.
/// Normal launches do not set these variables.
struct VoiceInputSettingsScreenshotFixture {
    static let sourceIDPrefix = "screenshot.source."

    let inputSourceNames: [String]?
    let currentInputSourceIndex: Int
    let currentInputSourceNameOverride: String?
    let previousToolForHint: VoiceInputTool?
    let previousTargetNameForHint: String?
    let expandsHint: Bool
    let expandsInputSourceList: Bool

    static var current: VoiceInputSettingsScreenshotFixture? {
        let environment = ProcessInfo.processInfo.environment
        let names = environment["REMOTE_MIC_SETTINGS_SCREENSHOT_INPUT_SOURCE_NAMES"]?
            .split(separator: "|")
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let currentName = environment["REMOTE_MIC_SETTINGS_SCREENSHOT_CURRENT_INPUT_SOURCE_NAME"]
        let currentIndex = environment["REMOTE_MIC_SETTINGS_SCREENSHOT_CURRENT_INPUT_SOURCE_INDEX"]
            .flatMap(Int.init) ?? 0
        let previousTool = environment["REMOTE_MIC_SETTINGS_SCREENSHOT_SWITCH_HINT_PREVIOUS_TOOL"]
            .flatMap(VoiceInputTool.init(rawValue:))
        let previousTarget = environment["REMOTE_MIC_SETTINGS_SCREENSHOT_SWITCH_HINT_PREVIOUS_TARGET"]
            .flatMap { $0.isEmpty ? nil : $0 }
        let expandsHint = environment["REMOTE_MIC_SETTINGS_SCREENSHOT_SWITCH_HINT_EXPANDED"] == "1"
        let expandsList = environment["REMOTE_MIC_SETTINGS_SCREENSHOT_INPUT_SOURCE_LIST_EXPANDED"] == "1"
        guard names != nil || currentName != nil || previousTool != nil || previousTarget != nil
                || expandsHint || expandsList else { return nil }
        return VoiceInputSettingsScreenshotFixture(
            inputSourceNames: names,
            currentInputSourceIndex: currentIndex,
            currentInputSourceNameOverride: currentName,
            previousToolForHint: previousTool,
            previousTargetNameForHint: previousTarget,
            expandsHint: expandsHint,
            expandsInputSourceList: expandsList
        )
    }

    var inputSources: [SystemInputSource]? {
        guard let inputSourceNames else { return nil }
        return inputSourceNames.enumerated().map { index, name in
            SystemInputSource(id: Self.sourceIDPrefix + String(index), name: name)
        }
    }

    var currentInputSourceID: String? {
        guard let inputSourceNames, !inputSourceNames.isEmpty else { return nil }
        let index = min(max(0, currentInputSourceIndex), inputSourceNames.count - 1)
        return Self.sourceIDPrefix + String(index)
    }

    var targetInputSourceID: String? {
        guard let sources = inputSources, !sources.isEmpty else { return nil }
        guard sources.count > 1 else { return sources[0].id }
        let current = min(max(0, currentInputSourceIndex), sources.count - 1)
        return sources[current == 0 ? 1 : 0].id
    }
}
