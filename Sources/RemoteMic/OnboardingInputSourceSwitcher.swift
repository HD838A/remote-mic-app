import AppKit
import Carbon
import Foundation

enum OnboardingInputSourceSwitchResult: String, Equatable {
    case notApplicable
    case selected
    case notSelected = "not_selected"
    case unavailable
    case failed
}

/// Outcome plus privacy-safe diagnostics for a system input-source operation.
/// It intentionally carries no source ID or localized name for logging.
struct InputSourceSwitchOutcome: Equatable {
    let result: OnboardingInputSourceSwitchResult
    let targetPresent: Bool
    let targetEnabled: Bool?
    let targetSelectCapable: Bool?
    let targetKeyboardInputSource: Bool?
    let osStatus: Int32?

    static let selected = InputSourceSwitchOutcome(
        result: .selected,
        targetPresent: true,
        targetEnabled: true,
        targetSelectCapable: true,
        targetKeyboardInputSource: true,
        osStatus: noErr
    )
    static let failed = InputSourceSwitchOutcome(
        result: .failed,
        targetPresent: true,
        targetEnabled: nil,
        targetSelectCapable: nil,
        targetKeyboardInputSource: nil,
        osStatus: nil
    )
    static let unavailable = InputSourceSwitchOutcome(
        result: .unavailable,
        targetPresent: false,
        targetEnabled: nil,
        targetSelectCapable: nil,
        targetKeyboardInputSource: nil,
        osStatus: nil
    )
    static let notApplicable = InputSourceSwitchOutcome(
        result: .notApplicable,
        targetPresent: false,
        targetEnabled: nil,
        targetSelectCapable: nil,
        targetKeyboardInputSource: nil,
        osStatus: nil
    )
    static let notSelected = InputSourceSwitchOutcome(
        result: .notSelected,
        targetPresent: true,
        targetEnabled: nil,
        targetSelectCapable: nil,
        targetKeyboardInputSource: nil,
        osStatus: nil
    )

    var diagnosticFields: String {
        let enabled = targetEnabled.map { $0 ? "true" : "false" } ?? "unknown"
        let selectable = targetSelectCapable.map { $0 ? "true" : "false" } ?? "unknown"
        let keyboard = targetKeyboardInputSource.map { $0 ? "true" : "false" } ?? "unknown"
        let errorFields: String
        if let osStatus, osStatus != noErr {
            errorFields = AppLogger.errorFields(domain: "os_status", code: Int(osStatus))
        } else {
            errorFields = "error_domain=none error_code=0"
        }
        return "target_present=\(targetPresent ? "true" : "false") " +
            "target_enabled=\(enabled) target_select_capable=\(selectable) " +
            "target_keyboard=\(keyboard) \(errorFields)"
    }
}

enum OnboardingSystemFunctionKeyUsage: Equatable {
    case available
    case assigned
    case unknown

    static var current: Self {
        guard let defaults = UserDefaults(suiteName: "com.apple.HIToolbox"),
              let value = defaults.object(forKey: "AppleFnUsageType") as? NSNumber
        else {
            return .unknown
        }
        return value.intValue == 0 ? .available : .assigned
    }
}

enum OnboardingInputSourceSwitcher {
    static func applicationURL(for voiceTool: OnboardingVoiceTool) -> URL? {
        if let bundleIdentifier = voiceTool.applicationBundleIdentifier {
            return NSWorkspace.shared.urlForApplication(
                withBundleIdentifier: bundleIdentifier
            )
        }

        if let launchURL = voiceTool.publicLaunchURL {
            return NSWorkspace.shared.urlForApplication(toOpen: launchURL)
        }

        return nil
    }

    static func runtimeState(
        for voiceTool: OnboardingVoiceTool
    ) -> OnboardingVoiceToolRuntimeState {
        guard OnboardingVoiceToolRuntimePolicy.requiresRunningApplication(for: voiceTool) else {
            return .notApplicable
        }
        guard let applicationURL = applicationURL(for: voiceTool) else {
            return .unknown
        }

        let bundleIdentifier = Bundle(url: applicationURL)?.bundleIdentifier
        let isRunning = NSWorkspace.shared.runningApplications.contains { application in
            if let bundleIdentifier,
               application.bundleIdentifier == bundleIdentifier {
                return true
            }
            return application.bundleURL?.standardizedFileURL == applicationURL.standardizedFileURL
        }
        return isRunning ? .running : .notRunning
    }

    @discardableResult
    static func launchApplication(
        for voiceTool: OnboardingVoiceTool,
        activates: Bool,
        completion: ((Bool) -> Void)? = nil
    ) -> Bool {
        guard let applicationURL = applicationURL(for: voiceTool) else {
            completion?(false)
            return false
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = activates
        NSWorkspace.shared.openApplication(at: applicationURL, configuration: configuration) { app, error in
            completion?(app != nil && error == nil)
        }
        return true
    }

    static func availability(
        for voiceTool: OnboardingVoiceTool
    ) -> OnboardingVoiceToolAvailability {
        let profile = VoiceToolAdapterProfile.profile(for: voiceTool)
        if let bundleIdentifier = voiceTool.applicationBundleIdentifier {
            return NSWorkspace.shared.urlForApplication(
                withBundleIdentifier: bundleIdentifier
            ) == nil ? .notInstalled : .available
        }

        if profile.installationProbe == .publicURLScheme {
            guard let launchURL = voiceTool.publicLaunchURL else { return .unknown }
            return NSWorkspace.shared.urlForApplication(toOpen: launchURL) == nil
                ? .notInstalled
                : .available
        }

        return profile.installationProbe == .none ? .unknown : .available
    }

    static func prepareForVoiceSession(
        targetID: String
    ) -> InputSourceSwitchOutcome {
        selectInputSource(targetID: targetID)
    }

    static func currentInputSourceID() -> String? {
        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        return stringProperty(kTISPropertyInputSourceID, from: current)
    }

    static func selectEnabledInputSource(
        withID targetID: String
    ) -> InputSourceSwitchOutcome {
        selectInputSource(targetID: targetID)
    }

    private static func selectInputSource(
        targetID: String
    ) -> InputSourceSwitchOutcome {
        if let source = inputSource(withID: targetID, includeAllInstalled: false) {
            let properties = properties(of: source)
            let status = TISSelectInputSource(source)
            return InputSourceSwitchOutcome(
                result: status == noErr ? .selected : .failed,
                targetPresent: true,
                targetEnabled: properties.enabled,
                targetSelectCapable: properties.selectable,
                targetKeyboardInputSource: properties.keyboard,
                osStatus: status
            )
        }
        if let source = inputSource(withID: targetID, includeAllInstalled: true) {
            let properties = properties(of: source)
            return InputSourceSwitchOutcome(
                result: .unavailable,
                targetPresent: true,
                targetEnabled: properties.enabled,
                targetSelectCapable: properties.selectable,
                targetKeyboardInputSource: properties.keyboard,
                osStatus: nil
            )
        }
        return .unavailable
    }

    private static func properties(
        of source: TISInputSource
    ) -> (enabled: Bool?, selectable: Bool?, keyboard: Bool) {
        (
            enabled: boolProperty(kTISPropertyInputSourceIsEnabled, from: source),
            selectable: boolProperty(kTISPropertyInputSourceIsSelectCapable, from: source),
            keyboard: stringProperty(kTISPropertyInputSourceCategory, from: source)
                == (kTISCategoryKeyboardInputSource as String)
        )
    }

    private static func inputSource(
        withID targetID: String,
        includeAllInstalled: Bool
    ) -> TISInputSource? {
        let sources = TISCreateInputSourceList(nil, includeAllInstalled).takeRetainedValue() as NSArray
        for sourceObject in sources {
            let source = sourceObject as! TISInputSource
            if stringProperty(kTISPropertyInputSourceID, from: source) == targetID {
                return source
            }
        }
        return nil
    }

    private static func stringProperty(
        _ key: CFString,
        from source: TISInputSource
    ) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFTypeRef>
            .fromOpaque(pointer)
            .takeUnretainedValue() as? String
    }

    private static func boolProperty(
        _ key: CFString,
        from source: TISInputSource
    ) -> Bool? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return (Unmanaged<CFTypeRef>
            .fromOpaque(pointer)
            .takeUnretainedValue() as? NSNumber)?.boolValue
    }
}
