import Foundation
import AVFoundation
import Testing
@testable import RemoteMic

@Suite("Local recording assets")
struct RecordingAssetStoreTests {
    @Test func metadataUpdateDoesNotEnumerateOtherSessionsOrDependOnCurrentTimeZone() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RecordingLookup-\(UUID())")
        defer { try? FileManager.default.trashItem(at: root, resultingItemURL: nil) }
        let manager = RecordingDirectorySpy()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: -12 * 3_600))
        let sessionID = UUID()
        let startedAt = Date(timeIntervalSince1970: 1_798_768_800)
        let store = RecordingAssetStore(rootDirectoryURL: root)
        let draft = try store.begin(sessionID: sessionID, startedAt: startedAt,
                                    source: .bluetoothRemote, calendar: calendar)
        try Data("synthetic audio".utf8).write(to: draft.temporaryMediaURL)
        let original = try store.commit(draft: draft, endedAt: startedAt.addingTimeInterval(1),
                                        mediaURL: draft.temporaryMediaURL,
                                        applicationName: "Before", bundleIdentifier: "com.example.before")
        // Other sessions include malformed manifests. They must not be read or rewritten.
        let unrelated = root.appendingPathComponent(draft.localDateKey).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)
        let untouched = Data("invalid unrelated manifest".utf8)
        try untouched.write(to: unrelated.appendingPathComponent("manifest.json"))
        let reopened = RecordingAssetStore(rootDirectoryURL: root, fileManager: manager)
        try reopened.updateApplication(sessionID: sessionID,
                                       applicationName: "After", bundleIdentifier: "com.example.after")
        #expect(manager.enumeratedDirectories == [root])
        let updated = try #require(try reopened.loadAll().first)
        #expect(updated.id == original.id)
        #expect(updated.localDateKey == original.localDateKey)
        #expect(updated.timeZoneIdentifier == original.timeZoneIdentifier)
        #expect(updated.sha256 == original.sha256)
        #expect(updated.applicationName == "After")
        #expect(try Data(contentsOf: unrelated.appendingPathComponent("manifest.json")) == untouched)
        try reopened.updateApplication(sessionID: UUID(), applicationName: "Absent", bundleIdentifier: "com.example.absent")
        #expect(try reopened.loadAll().count == 1)
    }

    @Test func metadataLookupDoesNotFollowLinkedDateDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RecordingLink-\(UUID())")
        let external = FileManager.default.temporaryDirectory.appendingPathComponent("RecordingOutside-\(UUID())")
        defer {
            try? FileManager.default.trashItem(at: root, resultingItemURL: nil)
            try? FileManager.default.trashItem(at: external, resultingItemURL: nil)
        }
        let sessionID = UUID()
        let outsideStore = RecordingAssetStore(rootDirectoryURL: external)
        let draft = try outsideStore.begin(sessionID: sessionID, startedAt: Date(), source: .bluetoothRemote)
        try Data("fixture".utf8).write(to: draft.temporaryMediaURL)
        let manifest = try outsideStore.commit(draft: draft, endedAt: Date(), mediaURL: draft.temporaryMediaURL,
                                               applicationName: "Before", bundleIdentifier: "com.example.before")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent(manifest.localDateKey),
                                                   withDestinationURL: external.appendingPathComponent(manifest.localDateKey))
        try RecordingAssetStore(rootDirectoryURL: root).updateApplication(sessionID: sessionID,
            applicationName: "After", bundleIdentifier: "com.example.after")
        #expect(try outsideStore.loadAll().first?.applicationName == "Before")
    }

    @Test func playbackFailuresUseSafeUserMessagesAndStableReasons() {
        #expect(
            RecordingPlaybackFailure.classify(RecordingAssetStoreError.missingAsset) == .missingAsset
        )
        #expect(
            RecordingPlaybackFailure.classify(RecordingAssetStoreError.unsupportedFormat) == .invalidAsset
        )
        #expect(
            RecordingPlaybackFailure.classify(
                NSError(domain: "AVFoundation", code: -1)
            ) == .invalidAsset
        )
        #expect(RecordingPlaybackFailure.missingAsset.logReason == "missing_asset")
        #expect(
            RecordingPlaybackFailure.missingAsset.messageKey ==
                "statistics.transcripts.recording_playback_error.missing"
        )
    }

    @Test func commitsM4AAssetAndKeepsManifestMetadata() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RemoteMicRecordingTests-\(UUID().uuidString)", isDirectory: true)
        let trashRoot = root.appendingPathComponent("Trash", isDirectory: true)
        var trashed: [URL] = []
        let store = RecordingAssetStore(rootDirectoryURL: root, trashItem: { url in
            trashed.append(url)
            try FileManager.default.createDirectory(at: trashRoot, withIntermediateDirectories: true)
            let destination = trashRoot.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: url, to: destination)
        })
        let sessionID = UUID()
        let startedAt = Date(timeIntervalSince1970: 1_767_268_800)
        let draft = try store.begin(
            sessionID: sessionID,
            startedAt: startedAt,
            source: .bluetoothRemote,
            calendar: Calendar(identifier: .gregorian)
        )
        try Data("fixture-audio".utf8).write(to: draft.temporaryMediaURL)
        let manifest = try store.commit(
            draft: draft,
            endedAt: startedAt.addingTimeInterval(2.4),
            mediaURL: draft.temporaryMediaURL,
            applicationName: "Codex",
            bundleIdentifier: "com.openai.codex"
        )

        #expect(manifest.sessionID == sessionID)
        #expect(manifest.applicationName == "Codex")
        #expect(manifest.format == "m4a-aac")
        #expect(manifest.durationMilliseconds == 2_400)
        #expect(manifest.byteCount == Int64("fixture-audio".utf8.count))
        #expect(try store.loadAll() == [manifest])
        #expect(try store.mediaURL(for: manifest).lastPathComponent == "original.m4a")
        #expect(!FileManager.default.fileExists(atPath: draft.temporaryMediaURL.path))
        let originalDiagnostics = try store.integrityDiagnostics(for: manifest)
        #expect(originalDiagnostics.actualByteCount == manifest.byteCount)
        #expect(originalDiagnostics.byteCountMatches)
        #expect(originalDiagnostics.sha256Matches)

        try Data("fixture-Audio".utf8).write(to: store.mediaURL(for: manifest))
        let changedDiagnostics = try store.integrityDiagnostics(for: manifest)
        #expect(changedDiagnostics.byteCountMatches)
        #expect(!changedDiagnostics.sha256Matches)

        try store.updateApplication(
            sessionID: sessionID,
            applicationName: "Notes",
            bundleIdentifier: "com.apple.Notes"
        )
        let updated = try #require(try store.loadAll().first)
        #expect(updated.applicationName == "Notes")

        try store.delete(id: manifest.id)
        #expect(try store.loadAll().isEmpty)
        #expect(trashed.count == 1)
    }

    @Test func originalAudioRecordingSettingDefaultsOff() throws {
        let suiteName = "RemoteMicTests.RecordingSetting.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.localOriginalAudioRecordingEnabled == false)
        settings.localTranscriptHistoryEnabled = true
        settings.localOriginalAudioRecordingEnabled = true
        #expect(AppSettings(defaults: defaults).localOriginalAudioRecordingEnabled)
    }

    @Test func writerProducesReadableAACFile() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("RemoteMicRecording-\(UUID().uuidString).m4a")
        let writer = try VoiceRecordingWriter(url: url)
        writer.append(samples: Array(repeating: Int16(1200), count: 1_600))
        let semaphore = DispatchSemaphore(value: 0)
        var succeeded = false
        writer.finish {
            succeeded = $0
            semaphore.signal()
        }
        #expect(semaphore.wait(timeout: .now() + 3) == .success)
        #expect(succeeded)
        let audioFile = try AVAudioFile(forReading: url)
        #expect(audioFile.fileFormat.sampleRate == 16_000)
        #expect(audioFile.fileFormat.channelCount == 1)
        #expect(audioFile.length > 0)
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    @Test func disablingRecordingDiscardsTheActiveSession() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RemoteMicRecordingCancel-\(UUID().uuidString)", isDirectory: true)
        let trashRoot = root.appendingPathComponent("Trash", isDirectory: true)
        let completion = DispatchSemaphore(value: 0)
        var isEnabled = true
        var commitCount = 0
        var trashedCount = 0
        var finalLog = ""
        let store = RecordingAssetStore(rootDirectoryURL: root, trashItem: { url in
            trashedCount += 1
            try FileManager.default.createDirectory(at: trashRoot, withIntermediateDirectories: true)
            try FileManager.default.moveItem(
                at: url,
                to: trashRoot.appendingPathComponent(UUID().uuidString)
            )
        })
        let coordinator = RecordingAssetCoordinator(
            store: store,
            isEnabled: { isEnabled },
            onCommit: { _ in commitCount += 1 },
            log: { message in
                guard message.contains("saved") || message.contains("canceled") else { return }
                finalLog = message
                completion.signal()
            }
        )

        coordinator.start(
            sessionID: UUID(),
            startedAt: Date(),
            source: .bluetoothRemote
        )
        coordinator.append(samples: Array(repeating: Int16(1200), count: 1_600))
        isEnabled = false
        coordinator.cancel(reason: "feature_disabled")

        #expect(completion.wait(timeout: .now() + 3) == .success)
        #expect(commitCount == 0)
        #expect(trashedCount == 1)
        #expect(try store.loadAll().isEmpty)
        #expect(finalLog == "RECORDING ASSET canceled reason=feature_disabled")
    }

    @Test func metadataFromARecordingDisabledSessionIsNotRetained() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RemoteMicRecordingMetadata-\(UUID().uuidString)", isDirectory: true)
        let completion = DispatchSemaphore(value: 0)
        let sessionID = UUID()
        var isEnabled = false
        var committed: RecordingAssetManifest?
        let coordinator = RecordingAssetCoordinator(
            store: RecordingAssetStore(rootDirectoryURL: root),
            isEnabled: { isEnabled },
            onCommit: { manifest in
                committed = manifest
                completion.signal()
            },
            log: { _ in }
        )

        coordinator.updateApplication(
            sessionID: sessionID,
            applicationName: "Stale App",
            bundleIdentifier: "com.example.stale"
        )
        isEnabled = true
        coordinator.start(
            sessionID: sessionID,
            startedAt: Date(),
            source: .bluetoothRemote
        )
        coordinator.append(samples: Array(repeating: Int16(1200), count: 1_600))
        coordinator.finish(endedAt: Date())

        #expect(completion.wait(timeout: .now() + 3) == .success)
        #expect(committed?.applicationName == nil)
        #expect(committed?.bundleIdentifier == nil)
        try FileManager.default.trashItem(at: root, resultingItemURL: nil)
    }

    @Test func recordingOnlySessionKeepsApplicationMetadata() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RemoteMicRecordingOnlyTests-\(UUID().uuidString)", isDirectory: true)
        let store = RecordingAssetStore(rootDirectoryURL: root)
        let committed = DispatchSemaphore(value: 0)
        var manifest: RecordingAssetManifest?
        let coordinator = RecordingAssetCoordinator(
            store: store,
            isEnabled: { true },
            onCommit: {
                manifest = $0
                committed.signal()
            },
            log: { _ in }
        )
        let sessionID = UUID()
        coordinator.start(
            sessionID: sessionID,
            startedAt: Date(timeIntervalSince1970: 1_767_268_800),
            source: .bluetoothRemote,
            applicationMetadata: FrontmostApplicationMetadata(
                applicationName: "Codex",
                bundleIdentifier: "com.openai.codex"
            )
        )
        coordinator.append(samples: Array(repeating: Int16(1200), count: 1_600))
        coordinator.finish(endedAt: Date(timeIntervalSince1970: 1_767_268_802))

        #expect(committed.wait(timeout: .now() + 3) == .success)
        let committedManifest = try #require(manifest)
        #expect(committedManifest.sessionID == sessionID)
        #expect(committedManifest.applicationName == "Codex")
        #expect(committedManifest.bundleIdentifier == "com.openai.codex")
        try FileManager.default.trashItem(at: root, resultingItemURL: nil)
    }
}

private final class RecordingDirectorySpy: FileManager, @unchecked Sendable {
    var enumeratedDirectories: [URL] = []

    override func contentsOfDirectory(
        at url: URL,
        includingPropertiesForKeys keys: [URLResourceKey]?,
        options mask: FileManager.DirectoryEnumerationOptions = []
    ) throws -> [URL] {
        enumeratedDirectories.append(url)
        return try super.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: mask)
    }
}
