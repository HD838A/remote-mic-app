import Foundation
import Testing
@testable import RemoteMic

@Suite("Backup microphone routing")
struct BackupMicrophoneRoutingTests {
    private typealias Decision = BackupMicrophoneRouting.Decision

    @Test func modeDefaultsToManualAndPersists() throws {
        let name = "BackupMicrophoneRoutingTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(AppSettings(defaults: defaults).backupMicrophoneMode == .manual)
        AppSettings(defaults: defaults).backupMicrophoneMode = .onDemand
        #expect(AppSettings(defaults: defaults).backupMicrophoneMode == .onDemand)
    }

    @Test func manualModeNeverCaptures() {
        var routing = BackupMicrophoneRouting()
        #expect(routing.update(mode: .manual, consumerActive: true, remoteBusy: false, now: 0)
            == Decision(capture: false, feed: false))
    }

    @Test func alwaysOnKeepsCapturingAndYieldsToTheRemote() {
        var routing = BackupMicrophoneRouting()
        #expect(routing.update(mode: .alwaysOn, consumerActive: false, remoteBusy: false, now: 0)
            == Decision(capture: true, feed: true))
        #expect(routing.update(mode: .alwaysOn, consumerActive: false, remoteBusy: true, now: 1)
            == Decision(capture: true, feed: false))
        #expect(routing.update(mode: .alwaysOn, consumerActive: false, remoteBusy: false, now: 2)
            == Decision(capture: true, feed: true))
    }

    @Test func onDemandStaysOffUntilAnAppListens() {
        var routing = BackupMicrophoneRouting()
        #expect(routing.update(mode: .onDemand, consumerActive: false, remoteBusy: false, now: 0)
            == Decision(capture: false, feed: false))
        #expect(routing.update(mode: .onDemand, consumerActive: true, remoteBusy: false, now: 1)
            == Decision(capture: true, feed: true))
        #expect(routing.owner == .backup)
    }

    @Test func remoteOnlySessionNeverStartsTheBackupMicrophone() {
        var routing = BackupMicrophoneRouting()
        // The remote's voice button is pressed first, then the app starts listening.
        #expect(!routing.update(mode: .onDemand, consumerActive: false, remoteBusy: true, now: 0).capture)
        #expect(!routing.update(mode: .onDemand, consumerActive: true, remoteBusy: true, now: 0.2).capture)
        #expect(routing.owner == .remote)
        // The button is released while the app is still listening for a moment.
        #expect(!routing.update(mode: .onDemand, consumerActive: true, remoteBusy: false, now: 3).capture)
        #expect(!routing.update(mode: .onDemand, consumerActive: false, remoteBusy: false, now: 3.2).capture)
        #expect(!routing.update(mode: .onDemand, consumerActive: false, remoteBusy: false, now: 4).capture)
        #expect(routing.owner == .none)
    }

    @Test func remoteInterruptsABackupSessionAndHandsItBack() {
        var routing = BackupMicrophoneRouting()
        _ = routing.update(mode: .onDemand, consumerActive: true, remoteBusy: false, now: 0)
        #expect(routing.update(mode: .onDemand, consumerActive: true, remoteBusy: true, now: 1)
            == Decision(capture: true, feed: false))
        #expect(routing.update(mode: .onDemand, consumerActive: true, remoteBusy: false, now: 2)
            == Decision(capture: true, feed: true))
    }

    @Test func briefListenerGapKeepsTheSameSession() {
        var routing = BackupMicrophoneRouting()
        _ = routing.update(mode: .onDemand, consumerActive: true, remoteBusy: false, now: 0)
        #expect(routing.update(mode: .onDemand, consumerActive: false, remoteBusy: false, now: 1).capture)
        #expect(routing.update(mode: .onDemand, consumerActive: false, remoteBusy: false, now: 1.3).capture)
        #expect(routing.update(mode: .onDemand, consumerActive: true, remoteBusy: false, now: 1.4).capture)
        #expect(routing.update(mode: .onDemand, consumerActive: false, remoteBusy: false, now: 2).capture)
        #expect(!routing.update(mode: .onDemand, consumerActive: false, remoteBusy: false, now: 2.6).capture)
    }

    @Test func nextSessionAfterARemoteSessionCanUseTheBackupMicrophone() {
        var routing = BackupMicrophoneRouting()
        _ = routing.update(mode: .onDemand, consumerActive: true, remoteBusy: true, now: 0)
        _ = routing.update(mode: .onDemand, consumerActive: false, remoteBusy: false, now: 1)
        _ = routing.update(mode: .onDemand, consumerActive: false, remoteBusy: false, now: 2)
        #expect(routing.update(mode: .onDemand, consumerActive: true, remoteBusy: false, now: 3)
            == Decision(capture: true, feed: true))
    }
}
