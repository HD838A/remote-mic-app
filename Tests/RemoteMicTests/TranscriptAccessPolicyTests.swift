import CryptoKit
import Foundation
import Testing
@testable import RemoteMic

@Suite("Transcript access policy")
struct TranscriptAccessPolicyTests {
    @Test func disabledOrEmptyPolicyAllowsNothing() {
        let disabled = TranscriptAccessPolicy(
            isEnabled: false,
            isRecordingEnabled: true,
            allowedBundleIdentifiers: ["com.example.allowed"]
        )
        #expect(!disabled.isAllowed(bundleIdentifier: "com.example.allowed"))
        #expect(!disabled.canRecord(bundleIdentifier: "com.example.allowed"))

        let empty = TranscriptAccessPolicy(
            isEnabled: true,
            isRecordingEnabled: true,
            allowedBundleIdentifiers: []
        )
        #expect(!empty.isAllowed(bundleIdentifier: "com.example.allowed"))
        #expect(!empty.canRecord(bundleIdentifier: "com.example.allowed"))
    }

    @Test func requiresExactTrimmedApplicationIdentifier() {
        let policy = TranscriptAccessPolicy(
            isEnabled: true,
            isRecordingEnabled: false,
            allowedBundleIdentifiers: ["com.example.allowed"]
        )
        #expect(policy.isAllowed(bundleIdentifier: "com.example.allowed"))
        #expect(policy.isAllowed(bundleIdentifier: " com.example.allowed "))
        #expect(!policy.isAllowed(bundleIdentifier: "com.example.Allowed"))
        #expect(!policy.isAllowed(bundleIdentifier: "com.example.allowed.helper"))
        #expect(!policy.isAllowed(bundleIdentifier: ""))
    }

    @Test func recordingRequiresBothMasterAndRecordingSwitches() {
        let allowed = "com.example.allowed"
        let recordingOff = TranscriptAccessPolicy(
            isEnabled: true,
            isRecordingEnabled: false,
            allowedBundleIdentifiers: [allowed]
        )
        #expect(recordingOff.isAllowed(bundleIdentifier: allowed))
        #expect(!recordingOff.canRecord(bundleIdentifier: allowed))

        let recordingOn = TranscriptAccessPolicy(
            isEnabled: true,
            isRecordingEnabled: true,
            allowedBundleIdentifiers: [allowed]
        )
        #expect(recordingOn.canRecord(bundleIdentifier: allowed))
        #expect(!recordingOn.canRecord(bundleIdentifier: "com.example.other"))
    }

    @Test func excludedIdentifierMatchingIsCaseInsensitiveAndHandlesEmptyInput() {
        let salt = "test-salt"
        let value = "restricted"
        let digest = SHA256.hash(data: Data((salt + ":" + value).utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        let digests: Set<String> = [digest]
        let lengths: Set<Int> = [value.count]

        #expect(TranscriptAccessPolicy.isExcluded(
            bundleIdentifier: "com.Example.RestrictedApp",
            digests: digests,
            lengths: lengths,
            salt: salt
        ))
        #expect(!TranscriptAccessPolicy.isExcluded(
            bundleIdentifier: "com.example.allowed",
            digests: digests,
            lengths: lengths,
            salt: salt
        ))
        #expect(TranscriptAccessPolicy.isExcluded(
            bundleIdentifier: "   ",
            digests: [],
            lengths: [],
            salt: salt
        ))
    }

    @Test func sanitizationTrimsDeduplicatesSortsAndDropsInvalidIdentifiers() {
        let overlong = String(repeating: "a", count: 501)
        let sanitized = TranscriptAccessPolicy.sanitizedAllowedBundleIdentifiers([
            " com.example.beta ",
            "com.example.alpha",
            "com.example.alpha",
            "",
            "   ",
            overlong,
        ])
        #expect(sanitized == ["com.example.alpha", "com.example.beta"])
    }

    @Test func freshSettingsDefaultOffAndMigrateToCurrentPolicyVersion() throws {
        let suiteName = "RemoteMicTests.TranscriptAccessPolicyFresh.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(!settings.localTranscriptHistoryEnabled)
        #expect(!settings.localOriginalAudioRecordingEnabled)
        #expect(settings.localTranscriptAllowedBundleIdentifiers.isEmpty)
        #expect(defaults.integer(forKey: "localTranscript.policyVersion")
            == AppSettings.currentLocalTranscriptPolicyVersion)
    }

    @Test func existingSettingsAreForcedOffOnce() throws {
        let suiteName = "RemoteMicTests.TranscriptAccessPolicyMigration.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: "localTranscriptHistoryEnabled")
        defaults.set(true, forKey: "localOriginalAudioRecordingEnabled")
        defaults.set(["com.example.previously-allowed"],
            forKey: "localTranscript.allowedBundleIdentifiers")

        let migrated = AppSettings(defaults: defaults)
        #expect(!migrated.localTranscriptHistoryEnabled)
        #expect(!migrated.localOriginalAudioRecordingEnabled)
        #expect(migrated.localTranscriptAllowedBundleIdentifiers.isEmpty)
        #expect(defaults.integer(forKey: "localTranscript.policyVersion")
            == AppSettings.currentLocalTranscriptPolicyVersion)

        migrated.localTranscriptHistoryEnabled = true
        migrated.addAllowedTranscriptApplications(["com.example.allowed"])
        let restored = AppSettings(defaults: defaults)
        #expect(restored.localTranscriptHistoryEnabled)
        #expect(restored.localTranscriptAllowedBundleIdentifiers == ["com.example.allowed"])
    }

    @Test func turningMasterOffAlsoTurnsRecordingOff() throws {
        let suiteName = "RemoteMicTests.TranscriptAccessPolicyRecording.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.localTranscriptHistoryEnabled = true
        settings.localOriginalAudioRecordingEnabled = true

        settings.localTranscriptHistoryEnabled = false
        #expect(!settings.localOriginalAudioRecordingEnabled)

        let restored = AppSettings(defaults: defaults)
        #expect(!restored.localTranscriptHistoryEnabled)
        #expect(!restored.localOriginalAudioRecordingEnabled)
    }
}
