import Combine
import Foundation
import Testing
@testable import RemoteMic

@Suite("Keypress settings refresh observation")
struct SettingsRefreshObservationTests {
    private func makeSettings() throws -> (settings: AppSettings, defaults: UserDefaults, suite: String) {
        let suite = "SettingsRefreshObservationTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        return (AppSettings(defaults: defaults), defaults, suite)
    }

    @Test func repeatingSameSelectionDoesNotPublishBridgeChanges() throws {
        let (settings, defaults, suite) = try makeSettings()
        defer { defaults.removePersistentDomain(forName: suite) }
        _ = settings.registerHIDRemote(fingerprint: "settings-refresh-a")
        let second = settings.registerHIDRemote(fingerprint: "settings-refresh-b")
        let model = BridgeAppModel(settings: settings)
        model.selectRemoteProfile(second)
        #expect(settings.selectedRemoteProfileID == second)

        var changes = 0
        let subscription = model.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }

        // 每次按键的 onButtonPressed 都会用同一档案调用 selectRemoteProfile。
        model.selectRemoteProfile(second)
        model.selectRemoteProfile(second)

        #expect(changes == 0)
        #expect(settings.selectedRemoteProfileID == second)
    }

    @Test func switchingToProfileWithSameConnectionStateDoesNotPublishBridgeChanges() throws {
        let (settings, defaults, suite) = try makeSettings()
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = settings.registerHIDRemote(fingerprint: "settings-refresh-a")
        let second = settings.registerHIDRemote(fingerprint: "settings-refresh-b")
        let model = BridgeAppModel(settings: settings)
        model.selectRemoteProfile(second)

        var changes = 0
        let subscription = model.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }

        // 切换档案仍然生效，但连接集合与状态文本都没变时不重新发布。
        model.selectRemoteProfile(first)

        #expect(settings.selectedRemoteProfileID == first)
        #expect(changes == 0)
    }

    @Test func selectionThatChangesConnectionStatusStillPublishes() throws {
        let (settings, defaults, suite) = try makeSettings()
        defer { defaults.removePersistentDomain(forName: suite) }
        _ = settings.registerHIDRemote(fingerprint: "settings-refresh-a")
        let second = settings.registerHIDRemote(fingerprint: "settings-refresh-b")
        let model = BridgeAppModel(settings: settings)
        let initialStatus = model.connectionStatus

        var changes = 0
        let subscription = model.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }

        model.selectRemoteProfile(second)

        #expect(changes > 0)
        #expect(model.connectionStatus != initialStatus)
    }
}
