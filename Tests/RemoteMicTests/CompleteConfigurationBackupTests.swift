import Foundation
import Testing
@testable import RemoteMic

@Suite("Complete macOS configuration backup")
struct CompleteConfigurationBackupTests {
    private func settings() throws -> (AppSettings, UserDefaults, String) {
        let name = "SayAll.CompleteBackup.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: name))
        return (AppSettings(defaults: defaults), defaults, name)
    }

    @Test @MainActor func failedRestoreKeepsProvisionalTargetLocalToThisMac() throws {
        let (target, defaults, _) = try settings()
        let model = BridgeAppModel(settings: target)
        defaults.set("561", forKey: "launch.lastLaunchedBuild")
        let abc = "com.apple.keylayout.ABC"
        _ = target.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "688", sparkleHadLaunchedBefore: true, currentSelectableInputSourceID: { abc }
        )
        let key = "voiceInput.pendingUpgradeInputSource"
        var exported = try #require(JSONSerialization.jsonObject(
            with: target.completeConfigurationSnapshot()
        ) as? [String: Any])
        #expect(exported[key] == nil)

        let (source, _, _) = try settings()
        source.automaticInputSourceTargetID = "different"
        source.configurationSupplementSnapshot = { Data("[]".utf8) }
        let backup = try MacConfigurationBackup(host: source.completeConfigurationSnapshot(), components: nil)
        target.configurationSupplementValidate = { _ in }
        var attempted = false
        target.configurationSupplementApply = { _ in
            attempted = true
            throw AppConfigurationError.invalidValues
        }
        #expect(throws: AppConfigurationError.invalidValues) {
            try model.restoreCompleteConfiguration(backup)
        }
        try #require(attempted)
        let restarted = AppSettings(defaults: defaults)
        #expect(restarted.automaticInputSourceTargetID == abc)
        restarted.resolveUpgradeInputSourceIfNeeded { "voice" }
        #expect(restarted.automaticInputSourceTargetID == "voice")

        exported[key] = true
        let external = try JSONSerialization.data(withJSONObject: exported)
        try source.applyPortableLocalSnapshot(source.validatedCompleteConfigurationSnapshot(external))
        source.resolveUpgradeInputSourceIfNeeded { "unrelated" }
        #expect(source.automaticInputSourceTargetID == abc)
    }

    @Test func exportsAndRestoresEveryDeviceAndUnreferencedAppConfiguration() throws {
        let (source, defaults, name) = try settings()
        defer { defaults.removePersistentDomain(forName: name) }
        let first = source.registerBluetoothRemote(identifier: UUID())
        let second = source.registerBluetoothRemote(identifier: UUID())
        source.selectRemoteProfile(first)
        source.buttonShortcuts[.home] = .init(keyCode: 8, modifierFlags: .command, keyLabel: "C")
        source.setBaseBinding(.init(action: .combinationAction, shortcut: nil, macroID: "macro.nested"),
            for: .home, trigger: .doubleClick, profileID: first)
        source.selectRemoteProfile(second)
        source.buttonShortcuts[.menu] = .init(keyCode: 9, modifierFlags: .command, keyLabel: "V")
        source.setBaseBinding(.init(action: .commandPaste, shortcut: nil),
            for: .menu, trigger: .longPress, profileID: second)
        let app = CustomApplicationProfile(displayName: "Unused app", bundleIdentifier: "com.example.unused", applicationPath: "")
        source.addCustomApplicationProfile(app)
        source.gainDB = 17
        source.setOnboardingVoiceTool(.other)
        source.localTranscriptHistoryEnabled = true
        source.localOriginalAudioRecordingEnabled = true
        source.addAllowedTranscriptApplications([
            " com.example.unused ",
            "com.example.unused",
            "",
        ])
        source.siriRemoteScrollArrowReversed = true
        source.siriRemoteCursorFeedbackVisible = false
        source.siriRemoteTouchEnabled = false
        source.mouseCursorIndicatorEnabled = false
        source.chromecastSystemReservedExceptions = ["left", "right"]
        source.voiceInputTool = .typeless
        source.voiceKeyMode = .function
        source.voiceFnTapModeEnabled = true
        source.voiceInputMode = .custom
        source.automaticInputSourceSwitchEnabled = true
        source.automaticInputSourceTargetID = "com.apple.keylayout.ABC"
        source.restorePreviousInputSourceEnabled = false
        source.voiceTriggerShortcut = CustomKeyboardShortcut(
            keyCode: 63,
            modifierFlags: [.function, .shift],
            keyLabel: "Fn"
        )
        let data = try MacConfigurationBackup(host: source.completeConfigurationSnapshot(), components: nil)
            .encoded(version: "2.0.0", build: "255")
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(root["platform"] as? String == "macOS")
        #expect(root["product"] as? String == "SayAll")
        #expect((root["source"] as? [String: String])?["build"] == "255")
        #expect(!String(decoding: data, as: UTF8.self).contains("bluetoothIdentifier"))
        let backup = try MacConfigurationBackup.decode(data)
        let (destination, targetDefaults, targetName) = try settings()
        defer { targetDefaults.removePersistentDomain(forName: targetName) }
        let validated = try destination.validatedCompleteConfigurationSnapshot(backup.host)
        try destination.applyPortableLocalSnapshot(validated)
        #expect(destination.remoteDeviceProfiles.map(\.id) == source.remoteDeviceProfiles.map(\.id))
        #expect(destination.selectedRemoteProfileID == second)
        #expect(destination.unifiedBaseBindings == source.unifiedBaseBindings)
        #expect(destination.customApplicationProfiles.map(\.id) == [app.id])
        #expect(destination.gainDB == 17)
        #expect(destination.onboardingVoiceTool == .other)
        #expect(destination.localTranscriptHistoryEnabled)
        #expect(destination.localOriginalAudioRecordingEnabled)
        #expect(destination.localTranscriptAllowedBundleIdentifiers == ["com.example.unused"])
        #expect(destination.siriRemoteScrollArrowReversed)
        #expect(!destination.siriRemoteCursorFeedbackVisible)
        #expect(!destination.siriRemoteTouchEnabled)
        #expect(!destination.mouseCursorIndicatorEnabled)
        #expect(destination.chromecastSystemReservedExceptions == ["left", "right"])
        #expect(destination.effectiveVoiceTriggerShortcut?.isModifierChord == true)
        #expect(destination.voiceInputTool == .typeless)
        #expect(destination.voiceInputMode == .custom)
        #expect(destination.voiceFnTapModeEnabled)
        #expect(destination.voiceTriggerShortcut == source.voiceTriggerShortcut)
        #expect(destination.automaticInputSourceSwitchEnabled)
        #expect(destination.automaticInputSourceTargetID == "com.apple.keylayout.ABC")
        #expect(!destination.restorePreviousInputSourceEnabled)
        destination.selectRemoteProfile(first)
        #expect(destination.buttonShortcuts[.home]?.keyCode == 8)
        destination.selectRemoteProfile(second)
        #expect(destination.buttonShortcuts[.menu]?.keyCode == 9)
        let restarted = AppSettings(defaults: targetDefaults)
        #expect(restarted.remoteDeviceProfiles == destination.remoteDeviceProfiles)
        #expect(restarted.unifiedBaseBindings == source.unifiedBaseBindings)
        #expect(restarted.customApplicationProfiles.map(\.id) == [app.id])
        #expect(restarted.voiceTriggerShortcut == source.voiceTriggerShortcut)
        #expect(restarted.voiceInputTool == .typeless)
        #expect(restarted.voiceInputMode == .custom)
        #expect(restarted.voiceFnTapModeEnabled)
    }

    @Test(arguments: [OnboardingVoiceTool.vokie, .typeless, .other])
    func prePickerBackupUsesSourceToolAfterRestart(_ tool: OnboardingVoiceTool) throws {
        let (source, _, _) = try settings()
        source.setOnboardingVoiceTool(tool)
        source.voiceFnTapModeEnabled = true
        var json = try #require(JSONSerialization.jsonObject(with: source.portableLocalSnapshot()) as? [String: Any])
        for field in ["configuration", "preferences"] {
            var fields = try #require(json[field] as? [String: Any])
            fields.removeValue(forKey: "voiceInputTool")
            fields.removeValue(forKey: "voiceInputMode")
            json[field] = fields
        }
        let (target, defaults, _) = try settings()
        target.setOnboardingVoiceTool(tool == .other ? .vokie : .other)
        try target.applyPortableLocalSnapshot(JSONSerialization.data(withJSONObject: json))
        let restarted = AppSettings(defaults: defaults)
        #expect(restarted.voiceInputTool == .initial(for: tool))
        #expect(restarted.voiceFnTapModeEnabled)
    }

    @Test(arguments: [true, false])
    func restoringGenericBackupPreservesOnlyLegacyTap(legacy: Bool) throws {
        let (source, sourceDefaults, sourceName) = try settings()
        defer { sourceDefaults.removePersistentDomain(forName: sourceName) }
        source.voiceInputTool = .other
        source.voiceKeyMode = .function
        source.voiceFnTapModeEnabled = true
        var json = try #require(
            JSONSerialization.jsonObject(with: source.portableLocalSnapshot()) as? [String: Any]
        )
        if legacy {
            var configuration = try #require(json["configuration"] as? [String: Any])
            configuration.removeValue(forKey: "voiceInputTool")
            configuration.removeValue(forKey: "voiceInputMode")
            configuration["voiceFnTapModeEnabled"] = true
            json["configuration"] = configuration
            if var preferences = json["preferences"] as? [String: Any] {
                preferences.removeValue(forKey: "voiceInputTool")
                preferences.removeValue(forKey: "voiceInputMode")
                json["preferences"] = preferences
            }
        }
        let (destination, targetDefaults, targetName) = try settings()
        defer { targetDefaults.removePersistentDomain(forName: targetName) }
        try destination.applyPortableLocalSnapshot(JSONSerialization.data(withJSONObject: json))
        #expect(destination.voiceInputTool == .other)
        #expect(destination.voiceFnTapModeEnabled == legacy)
        #expect(AppSettings(defaults: targetDefaults).voiceFnTapModeEnabled == legacy)
    }

    @Test func restoringConfigurationWithoutPreferencesCarriesToolAndMode() throws {
        let (source, sourceDefaults, sourceName) = try settings()
        defer { sourceDefaults.removePersistentDomain(forName: sourceName) }
        source.voiceInputTool = .typeless
        source.voiceInputMode = .translate
        source.voiceKeyMode = .function
        source.voiceFnTapModeEnabled = true
        let (destination, targetDefaults, targetName) = try settings()
        defer { targetDefaults.removePersistentDomain(forName: targetName) }
        var envelope = try #require(
            JSONSerialization.jsonObject(with: source.portableLocalSnapshot()) as? [String: Any]
        )
        envelope.removeValue(forKey: "preferences")
        envelope["selectedRemoteProfileID"] = destination.selectedRemoteProfileID?.uuidString ?? ""
        try destination.applyPortableLocalSnapshot(JSONSerialization.data(withJSONObject: envelope))
        #expect(destination.voiceInputTool == .typeless)
        #expect(destination.voiceInputMode == .translate)
        #expect(destination.voiceFnTapModeEnabled)
    }

    @Test func rejectsOtherPlatformsUnknownReadersAndOldAppsBeforeWriting() throws {
        let (settings, defaults, name) = try settings()
        defer { defaults.removePersistentDomain(forName: name) }
        let data = try MacConfigurationBackup(host: settings.completeConfigurationSnapshot(), components: nil)
            .encoded(version: "2.0.0", build: "255")
        let before = try settings.portableLocalSnapshot()
        #expect(throws: (any Error).self) { try MacConfigurationBackup.decode(data, platform: "Windows") }
        #expect(throws: (any Error).self) { try MacConfigurationBackup.decode(data, version: "1.9.21") }
        #expect(throws: (any Error).self) { try settings.importConfiguration(from: data) }
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["platform"] = "Windows"
        #expect(throws: (any Error).self) { try MacConfigurationBackup.decode(JSONSerialization.data(withJSONObject: json)) }
        json["platform"] = "macOS"
        var requirements = try #require(json["requirements"] as? [String: String])
        requirements["reader"] = "unknown-reader/1"
        json["requirements"] = requirements
        #expect(throws: (any Error).self) { try MacConfigurationBackup.decode(JSONSerialization.data(withJSONObject: json)) }
        requirements["reader"] = "sayall-macos-configuration/1"
        json["requirements"] = requirements
        json["schemaVersion"] = 2
        #expect(throws: (any Error).self) { try MacConfigurationBackup.decode(JSONSerialization.data(withJSONObject: json)) }
        #expect(try settings.portableLocalSnapshot() == before)
    }

    @Test func routesByContentsRatherThanTheSharedExtension() throws {
        func document(_ format: String, _ type: String) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["format": format, "type": type])
        }
        #expect(try ConfigurationImportDestination.detect(document("sayall-transfer", "personalBackup")) == .settings)
        #expect(try ConfigurationImportDestination.detect(document("sayall-transfer", "buttonProfile")) == .buttonProfiles)
        #expect(try ConfigurationImportDestination.detect(document(MacConfigurationBackup.format, "personalBackup")) == .settings)
        #expect(throws: (any Error).self) { try ConfigurationImportDestination.detect(document("unknown", "buttonProfile")) }
        #expect(throws: (any Error).self) { try ConfigurationImportDestination.detect(Data("broken".utf8)) }

        var legacy: [String: Any] = [
            "formatVersion": 1, "gainDB": 7, "selectedAudioDeviceUID": "synthetic",
            "customMappingEnabled": true, "buttonBindings": [String: Any](),
            "buttonShortcuts": [String: Any](), "secondaryButtonBindings": [String: Any](),
            "applicationLanguage": "system", "showDockIcon": true,
        ]
        #expect(try ConfigurationImportDestination.detect(JSONSerialization.data(withJSONObject: legacy)) == .settings)
        legacy["formatVersion"] = 3
        #expect(throws: (any Error).self) {
            try ConfigurationImportDestination.detect(JSONSerialization.data(withJSONObject: legacy))
        }
        legacy["formatVersion"] = 1
        legacy.removeValue(forKey: "buttonBindings")
        #expect(throws: (any Error).self) {
            try ConfigurationImportDestination.detect(JSONSerialization.data(withJSONObject: legacy))
        }
    }

    @Test func regularPortableHostImportPersistsNewMappingsInsteadOfOldDeviceSnapshot() throws {
        let (settings, defaults, name) = try settings()
        defer { defaults.removePersistentDomain(forName: name) }
        var envelope = try #require(JSONSerialization.jsonObject(with: settings.portableLocalSnapshot()) as? [String: Any])
        var configuration = try #require(envelope["configuration"] as? [String: Any])
        var bindings = try #require(configuration["buttonBindings"] as? [String: String])
        bindings[RemoteButton.home.rawValue] = ButtonAction.commandCopy.rawValue
        configuration["buttonBindings"] = bindings
        envelope["configuration"] = configuration
        try settings.applyPortableLocalSnapshot(JSONSerialization.data(withJSONObject: envelope))
        let restarted = AppSettings(defaults: defaults)
        #expect(restarted.buttonBindings[.home] == .commandCopy)
        #expect(restarted.selectedRemoteProfile?.mappings.buttonBindings[RemoteButton.home.rawValue] == .commandCopy)
    }
}
