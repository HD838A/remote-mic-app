import AppKit
import ApplicationServices
import Foundation

/// Outcomes are deliberately about the public action SayAll performed. They do
/// not claim that a third-party tool accepted a setting or rendered a window.
enum VoiceInputToolActionOutcome: Equatable {
    case inputSourceSwitched
    case applicationOpened
    case settingsOpened
    case applicationOpenedWithoutSettings
    case keyboardSettingsOpened
    case manual
    case permissionRequired
    case unavailable
    case failed
}

/// Public, best-effort actions for the dedicated Voice Input page.
///
/// Boundaries:
/// - Applications are found through Launch Services and activated through
///   `NSWorkspace`.
/// - Application settings are opened only through a visible Settings/Preferences
///   menu item exposed by Accessibility. SayAll does not inspect app bundles or
///   private preference files.
/// - Input methods are switched through the public Text Input Sources API. macOS
///   has no public API for a vendor-specific input-method settings window, so the
///   button opens the system Keyboard settings page instead.
enum VoiceInputToolActionService {
    private static let keyboardSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
    )

    static func availability(for tool: VoiceInputTool) -> VoiceInputToolInstallationState {
        let scenario = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_VOICE_TOOL_AVAILABILITY"
        ]
        if tool == .other, scenario != nil {
            return .manual
        }
        switch scenario {
        case "none":
            return .notInstalled
        case "all":
            return .installed
        case "typeless_missing":
            return tool == .typeless ? .notInstalled : .installed
        case "vokie_missing":
            return tool == .vokie ? .notInstalled : .installed
        default:
            break
        }
        return tool.installationState(
            inputSourceInstalled: { OnboardingInputSourceSwitcher.isInputSourceInstalled(withID: $0) },
            applicationURL: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        )
    }

    static func applicationURL(for tool: VoiceInputTool) -> URL? {
        guard let bundleIdentifier = tool.applicationBundleIdentifier else { return nil }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }

    /// Called when the user selects a tool. Input methods switch the active
    /// input source; app tools open the app. No private data is read.
    static func activate(
        tool: VoiceInputTool,
        completion: @escaping (VoiceInputToolActionOutcome) -> Void
    ) {
        if let inputSourceID = tool.inputSourceID {
            guard OnboardingInputSourceSwitcher.isInputSourceInstalled(withID: inputSourceID) else {
                log(tool: tool, action: "activate", result: "unavailable")
                completion(.unavailable)
                return
            }
            let result = OnboardingInputSourceSwitcher.selectInputSource(withID: inputSourceID)
            let outcome: VoiceInputToolActionOutcome = result == .selected ? .inputSourceSwitched : .failed
            log(tool: tool, action: "activate", result: outcome.logValue)
            completion(outcome)
            return
        }

        guard let inputSourceID = tool.applicationBundleIdentifier,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: inputSourceID)
        else {
            log(tool: tool, action: "activate", result: tool.isApplication ? "unavailable" : "manual")
            completion(tool.isApplication ? .unavailable : .manual)
            return
        }

        openApplication(at: url, tool: tool, action: "activate") { opened in
            completion(opened ? .applicationOpened : .failed)
        }
    }

    /// Opens the most specific public destination available for the tool.
    ///
    /// Typeless exposes a Settings menu item today. Vokie has no Settings menu
    /// item in its visible app menu, so the UI labels it as an app-only action.
    /// Input methods always use the system Keyboard settings page.
    static func openSettings(
        tool: VoiceInputTool,
        completion: @escaping (VoiceInputToolActionOutcome) -> Void
    ) {
        switch tool.settingsDestination {
        case .keyboardSettings:
            guard let inputSourceID = tool.inputSourceID,
                  OnboardingInputSourceSwitcher.isInputSourceInstalled(withID: inputSourceID)
            else {
                log(tool: tool, action: "open_settings", result: "unavailable")
                completion(.unavailable)
                return
            }
            // Opening settings must not change the active input source as a side
            // effect; the explicit switch button owns that transition.
            let opened = openKeyboardSettings()
            let outcome: VoiceInputToolActionOutcome = opened ? .keyboardSettingsOpened : .failed
            log(tool: tool, action: "open_settings", result: outcome.logValue)
            DispatchQueue.main.async {
                completion(outcome)
            }
        case .applicationOnly:
            openSettingsApplicationOnly(tool: tool, completion: completion)
        case .applicationMenu:
            openSettingsThroughApplicationMenu(tool: tool, completion: completion)
        case .manual:
            log(tool: tool, action: "open_settings", result: "manual")
            completion(.manual)
        }
    }

    private static func openSettingsApplicationOnly(
        tool: VoiceInputTool,
        completion: @escaping (VoiceInputToolActionOutcome) -> Void
    ) {
        guard let url = applicationURL(for: tool) else {
            log(tool: tool, action: "open_settings", result: "unavailable")
            completion(.unavailable)
            return
        }
        openApplication(at: url, tool: tool, action: "open_settings") { opened in
            let outcome: VoiceInputToolActionOutcome = opened
                ? .applicationOpenedWithoutSettings
                : .failed
            log(tool: tool, action: "open_settings", result: outcome.logValue)
            DispatchQueue.main.async {
                completion(outcome)
            }
        }
    }

    private static func openSettingsThroughApplicationMenu(
        tool: VoiceInputTool,
        completion: @escaping (VoiceInputToolActionOutcome) -> Void
    ) {
        guard let url = applicationURL(for: tool) else {
            log(tool: tool, action: "open_settings", result: "unavailable")
            completion(.unavailable)
            return
        }

        guard KeyboardInjector.isAccessibilityTrusted else {
            _ = KeyboardInjector.requestAccessibilityAccess()
            openApplication(at: url, tool: tool, action: "open_settings_permission") { _ in
                log(tool: tool, action: "open_settings", result: "permission_required")
                completion(.permissionRequired)
            }
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
            guard error == nil, let app else {
                log(tool: tool, action: "open_settings", result: "application_open_failed")
                DispatchQueue.main.async {
                    completion(.failed)
                }
                return
            }
            // Menu bar state is updated asynchronously after activation. Keep the
            // wait bounded and report "app opened without settings" if the visible
            // menu does not expose a Settings/Preferences item.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                let pressed = pressSettingsMenuItem(processIdentifier: app.processIdentifier)
                let outcome: VoiceInputToolActionOutcome = pressed
                    ? .settingsOpened
                    : .applicationOpenedWithoutSettings
                log(tool: tool, action: "open_settings", result: outcome.logValue)
                completion(outcome)
            }
        }
    }

    private static func openApplication(
        at url: URL,
        tool: VoiceInputTool,
        action: String,
        completion: @escaping (Bool) -> Void
    ) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
            let opened = error == nil && app != nil
            log(tool: tool, action: action, result: opened ? "opened" : "failed")
            DispatchQueue.main.async {
                completion(opened)
            }
        }
    }

    private static func openKeyboardSettings() -> Bool {
        guard let keyboardSettingsURL else { return false }
        return NSWorkspace.shared.open(keyboardSettingsURL)
    }

    private static func pressSettingsMenuItem(processIdentifier: pid_t) -> Bool {
        let appElement = AXUIElementCreateApplication(processIdentifier)
        guard let menuBarValue = copyAttribute(appElement, kAXMenuBarAttribute as CFString) else {
            return false
        }
        let menuBar = menuBarValue as! AXUIElement
        // Skip the Apple menu. Only the target app's own visible menu items are
        // considered, so we cannot accidentally press system settings.
        for menu in children(of: menuBar).dropFirst() {
            if findAndPressSettingsItem(in: menu, depth: 0) {
                return true
            }
        }
        return false
    }

    private static func findAndPressSettingsItem(in element: AXUIElement, depth: Int) -> Bool {
        guard depth <= 4 else { return false }
        let title = (copyAttribute(element, kAXTitleAttribute as CFString) as? String) ?? ""
        let normalized = normalizeMenuTitle(title)
        if ["设置", "settings", "偏好设置", "preferences"].contains(normalized) {
            return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
        }
        for child in children(of: element) {
            if findAndPressSettingsItem(in: child, depth: depth + 1) {
                return true
            }
        }
        return false
    }

    private static func normalizeMenuTitle(_ title: String) -> String {
        title
            .replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "...", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private static func copyAttribute(
        _ element: AXUIElement,
        _ attribute: CFString
    ) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else {
            return nil
        }
        return value
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        (copyAttribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement]) ?? []
    }

    private static func log(
        tool: VoiceInputTool,
        action: String,
        result: String
    ) {
        AppLogger.shared.write(
            "VOICE INPUT TOOL action=\(action) tool=\(tool.rawValue) result=\(result)"
        )
    }
}

private extension VoiceInputToolActionOutcome {
    var logValue: String {
        switch self {
        case .inputSourceSwitched: "input_source_switched"
        case .applicationOpened: "application_opened"
        case .settingsOpened: "settings_opened"
        case .applicationOpenedWithoutSettings: "application_opened_without_settings"
        case .keyboardSettingsOpened: "keyboard_settings_opened"
        case .manual: "manual"
        case .permissionRequired: "permission_required"
        case .unavailable: "unavailable"
        case .failed: "failed"
        }
    }
}
