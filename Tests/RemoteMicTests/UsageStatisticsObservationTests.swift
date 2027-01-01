import Combine
import Foundation
import Testing
@testable import RemoteMic

@Suite("Usage statistics observation")
struct UsageStatisticsObservationTests {
    private func makeSettings() throws -> (settings: AppSettings, defaults: UserDefaults, suite: String) {
        let suite = "UsageStatisticsObservationTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        return (AppSettings(defaults: defaults), defaults, suite)
    }

    @Test func buttonPressOnlyNotifiesStatisticsObserver() throws {
        let (settings, defaults, suite) = try makeSettings()
        defer { defaults.removePersistentDomain(forName: suite) }
        var settingsChanges = 0
        var statisticsChanges = 0
        let settingsSubscription = settings.objectWillChange.sink { settingsChanges += 1 }
        let statisticsSubscription = settings.usageStatisticsNotifier.objectWillChange.sink {
            statisticsChanges += 1
        }
        defer {
            settingsSubscription.cancel()
            statisticsSubscription.cancel()
        }

        settings.recordButtonPress()

        #expect(settingsChanges == 0)
        #expect(statisticsChanges == 1)
        #expect(settings.usageStatistics(for: .total).buttonPressCount == 1)

        settings.recordButtonPress()

        #expect(settingsChanges == 0)
        #expect(statisticsChanges == 2)
        #expect(settings.usageStatistics(for: .total).buttonPressCount == 2)
    }

    @Test func voiceDurationOnlyNotifiesStatisticsObserver() throws {
        let (settings, defaults, suite) = try makeSettings()
        defer { defaults.removePersistentDomain(forName: suite) }
        var settingsChanges = 0
        var statisticsChanges = 0
        let settingsSubscription = settings.objectWillChange.sink { settingsChanges += 1 }
        let statisticsSubscription = settings.usageStatisticsNotifier.objectWillChange.sink {
            statisticsChanges += 1
        }
        defer {
            settingsSubscription.cancel()
            statisticsSubscription.cancel()
        }

        settings.recordVoiceDuration(1.5)

        #expect(settingsChanges == 0)
        #expect(statisticsChanges == 1)
        #expect(settings.usageStatistics(for: .total).voiceDuration == 1.5)
        #expect(settings.voiceSessionRanking.count == 1)
    }
}
