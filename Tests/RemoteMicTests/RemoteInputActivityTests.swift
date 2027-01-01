import Combine
import Foundation
import Testing
@testable import RemoteMic

@Suite("Remote input activity observation")
struct RemoteInputActivityTests {
    private func makeSettings() throws -> (settings: AppSettings, defaults: UserDefaults, suite: String) {
        let suite = "RemoteInputActivityTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        return (AppSettings(defaults: defaults), defaults, suite)
    }

    @Test func activityChangesDoNotInvalidateBridgeModel() throws {
        let (settings, defaults, suite) = try makeSettings()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = BridgeAppModel(settings: settings)
        var modelChanges = 0
        var activityChanges = 0
        let modelSubscription = model.objectWillChange.sink { modelChanges += 1 }
        let activitySubscription = model.inputActivity.objectWillChange.sink { activityChanges += 1 }
        defer {
            modelSubscription.cancel()
            activitySubscription.cancel()
        }

        model.inputActivity.activeRemoteButtons = [.ok]
        model.inputActivity.activeAppleRemoteControlIDs = ["select"]
        model.inputActivity.activeChromecastControlIDs = ["select"]
        model.inputActivity.lastRemoteButtonPressProfileID = UUID()
        model.inputActivity.lastRemoteButtonPress = .back

        #expect(modelChanges == 0)
        #expect(activityChanges >= 1)
        #expect(model.activeRemoteButtons == [.ok])
        #expect(model.activeAppleRemoteControlIDs == ["select"])
        #expect(model.activeChromecastControlIDs == ["select"])
        #expect(model.lastRemoteButtonPress == .back)
    }

    @Test func repeatedSameButtonStillPublishesForOnboarding() throws {
        let activity = RemoteInputActivity()
        var presses: [RemoteButton] = []
        let subscription = activity.$lastRemoteButtonPress.compactMap { $0 }.sink {
            presses.append($0)
        }
        defer { subscription.cancel() }

        activity.lastRemoteButtonPress = .back
        activity.lastRemoteButtonPress = .back

        #expect(presses == [.back, .back])
    }
}
