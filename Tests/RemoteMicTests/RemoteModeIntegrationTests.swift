import Foundation
import Testing
@testable import RemoteMic

@Suite("Remote mode integration", .serialized)
@MainActor
struct RemoteModeIntegrationTests {
    private func makeModel() throws -> (
        model: BridgeAppModel,
        membership: MembershipFeatureIntegration,
        defaults: UserDefaults,
        suiteName: String
    ) {
        let suiteName = "RemoteModeIntegration.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        let settings = AppSettings(defaults: defaults)
        let membership = MembershipFeatureIntegration(
            localeIdentifier: "en",
            configuration: nil
        )
        let model = BridgeAppModel(
            settings: settings,
            membershipFeature: membership
        )
        return (model, membership, defaults, suiteName)
    }

    @Test func buttonProfileHostActionForwardsOpeningButtonForRemoteModes() throws {
        let context = try makeModel()
        defer { context.defaults.removePersistentDomain(forName: context.suiteName) }
        var calls: [(ButtonAction, String, String?)] = []
        context.membership.testOpenRemoteModeHandler = { action, source, openingButton in
            calls.append((action, source, openingButton))
            return true
        }

        for action in [ButtonAction.clickMode, .mouseMode] {
            let payload = try JSONEncoder().encode(
                ConfiguredButtonAction(action: action, shortcut: nil)
            )
            #expect(
                context.model.performButtonProfileHostAction(
                    payload,
                    source: "hid:test",
                    openingButton: .ok
                )
            )
        }

        #expect(calls.count == 2)
        #expect(calls[0].0 == .clickMode)
        #expect(calls[0].1 == "hid:test")
        #expect(calls[0].2 == RemoteButton.ok.rawValue)
        #expect(calls[1].0 == .mouseMode)
        #expect(calls[1].1 == "hid:test")
        #expect(calls[1].2 == RemoteButton.ok.rawValue)
    }

    @Test func externalConfiguredActionForwardsOpeningButtonForRemoteModes() throws {
        let context = try makeModel()
        defer { context.defaults.removePersistentDomain(forName: context.suiteName) }
        var calls: [(ButtonAction, String, String?)] = []
        context.membership.testOpenRemoteModeHandler = { action, source, openingButton in
            calls.append((action, source, openingButton))
            return true
        }

        #expect(
            context.model.performExternalConfiguredAction(
                ConfiguredButtonAction(action: .clickMode, shortcut: nil),
                openingButton: .up
            )
        )
        #expect(
            context.model.performExternalConfiguredAction(
                ConfiguredButtonAction(action: .mouseMode, shortcut: nil),
                openingButton: .volumeUp
            )
        )

        #expect(calls.count == 2)
        #expect(calls[0].0 == .clickMode)
        #expect(calls[0].1 == "host_action")
        #expect(calls[0].2 == RemoteButton.up.rawValue)
        #expect(calls[1].0 == .mouseMode)
        #expect(calls[1].2 == RemoteButton.volumeUp.rawValue)
    }
}
