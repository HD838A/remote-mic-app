import Foundation
import Testing
@testable import RemoteMic

@Suite("Bridge app model action regression", .serialized)
@MainActor
struct BridgeAppModelActionRegressionTests {
    private static func profile() -> CustomApplicationProfile {
        CustomApplicationProfile(
            displayName: "Example Agent",
            bundleIdentifier: "com.example.agent",
            applicationPath: "/Applications/Example Agent.app",
            focusStrategy: .recordedAccessibility
        )
    }

    private func makeSettings() throws -> (AppSettings, UserDefaults, String) {
        let suiteName = "BridgeAppModelActionRegression.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = .english
        // Action feedback is off by default; these tests cover the enabled path.
        settings.showActionFeedback = true
        settings.showActionSuccessFeedback = true
        return (settings, defaults, suiteName)
    }

    private func waitForFeedback() async throws {
        try await Task.sleep(nanoseconds: 30_000_000)
    }

    @Test func pendingApplicationOpensThroughBridgeAndSkipsFocus() async throws {
        let (settings, defaults, suiteName) = try makeSettings()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let profile = Self.profile()
        settings.addCustomApplicationProfile(profile)
        defaults.set([profile.id.uuidString], forKey: "portableTransferPendingApplications")
        var sent: [(ButtonAction, UUID?, Bool)] = []
        let model = BridgeAppModel(
            settings: settings,
            externalActionSender: { action, _, _, applicationProfile, focusAllowed, completion in
                sent.append((action, applicationProfile?.id, focusAllowed))
                completion(true)
                return true
            },
            customApplicationURLResolver: { _ in
                URL(fileURLWithPath: "/Applications/Example Agent.app")
            }
        )
        ActionFeedbackCenter.shared.resetMergeStateForTesting()

        let handled = model.performExternalConfiguredAction(ConfiguredButtonAction(
            action: .openCustomApplication,
            shortcut: nil,
            applicationProfileID: profile.id
        ))

        #expect(handled)
        #expect(sent.count == 1)
        #expect(sent.first?.0 == .openCustomApplication)
        #expect(sent.first?.1 == profile.id)
        #expect(sent.first?.2 == false)
        try await waitForFeedback()
        #expect(ActionFeedbackCenter.shared.presentation?.kind == .success)
        #expect(ActionFeedbackCenter.shared.presentation?.title.contains("Example Agent") == true)
        ActionFeedbackCenter.shared.dismiss()
    }

    @Test func missingApplicationThroughBridgeReturnsFailureAndShowsNotice() async throws {
        let (settings, defaults, suiteName) = try makeSettings()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let profile = Self.profile()
        settings.addCustomApplicationProfile(profile)
        var sentCount = 0
        let model = BridgeAppModel(
            settings: settings,
            externalActionSender: { _, _, _, _, _, completion in
                sentCount += 1
                completion(true)
                return true
            },
            customApplicationURLResolver: { _ in nil }
        )
        ActionFeedbackCenter.shared.resetMergeStateForTesting()

        let handled = model.performExternalConfiguredAction(ConfiguredButtonAction(
            action: .openCustomApplication,
            shortcut: nil,
            applicationProfileID: profile.id
        ))

        #expect(!handled)
        #expect(sentCount == 0)
        try await waitForFeedback()
        #expect(ActionFeedbackCenter.shared.presentation?.kind == .failure)
        #expect(ActionFeedbackCenter.shared.presentation?.context == "Target app not found")
        #expect(ActionFeedbackCenter.shared.presentation?.title.contains("Example Agent") == true)
        ActionFeedbackCenter.shared.dismiss()
    }

    @Test func actionSenderFailureThroughBridgeShowsNotice() async throws {
        let (settings, defaults, suiteName) = try makeSettings()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let profile = Self.profile()
        settings.addCustomApplicationProfile(profile)
        let model = BridgeAppModel(
            settings: settings,
            externalActionSender: { _, _, _, _, _, completion in
                completion(false)
                return false
            },
            customApplicationURLResolver: { _ in
                URL(fileURLWithPath: "/Applications/Example Agent.app")
            }
        )
        ActionFeedbackCenter.shared.resetMergeStateForTesting()

        let handled = model.performExternalConfiguredAction(ConfiguredButtonAction(
            action: .openCustomApplication,
            shortcut: nil,
            applicationProfileID: profile.id
        ))

        #expect(!handled)
        try await waitForFeedback()
        #expect(ActionFeedbackCenter.shared.presentation?.kind == .failure)
        #expect(ActionFeedbackCenter.shared.presentation?.context == "Target app isn’t running")
        ActionFeedbackCenter.shared.dismiss()
    }

    @Test func toggleDarkModeReportsAutomationPermissionAndExecutionOutcomes() async throws {
        let (settings, defaults, suiteName) = try makeSettings()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var outcomes: [SystemAppearanceToggleOutcome] = []
        var openedAutomationSettings = false
        let model = BridgeAppModel(
            settings: settings,
            appearanceToggle: { _, completion in
                completion(outcomes.removeFirst())
            }
        )
        ActionFeedbackCenter.shared.resetMergeStateForTesting()
        ActionFeedbackCenter.shared.configureStandardActions(
            openSystemSettings: {},
            openAutomationSettings: { openedAutomationSettings = true },
            reselectAction: {}
        )
        let configured = ConfiguredButtonAction(action: .toggleDarkMode, shortcut: nil)

        outcomes = [.toggled(isDark: true)]
        #expect(model.performExternalConfiguredAction(configured))
        try await waitForFeedback()
        #expect(ActionFeedbackCenter.shared.presentation?.kind == .success)
        ActionFeedbackCenter.shared.dismiss()

        outcomes = [.permissionDenied]
        #expect(model.performExternalConfiguredAction(configured))
        try await waitForFeedback()
        let permissionFailure = ActionFeedbackCenter.shared.presentation
        #expect(permissionFailure?.kind == .failure)
        #expect(permissionFailure?.context == "Automation permission is missing")
        #expect(permissionFailure?.detail?.contains("System Events") == true)
        #expect(permissionFailure?.action == .openAutomationSettings)
        ActionFeedbackCenter.shared.perform(.openAutomationSettings)
        #expect(openedAutomationSettings)
        ActionFeedbackCenter.shared.dismiss()

        outcomes = [.failed]
        #expect(model.performExternalConfiguredAction(configured))
        try await waitForFeedback()
        #expect(ActionFeedbackCenter.shared.presentation?.kind == .failure)
        #expect(ActionFeedbackCenter.shared.presentation?.context == "Action failed")
        ActionFeedbackCenter.shared.dismiss()

        outcomes = [.timedOut]
        #expect(model.performExternalConfiguredAction(configured))
        try await waitForFeedback()
        #expect(ActionFeedbackCenter.shared.presentation?.kind == .failure)
        #expect(ActionFeedbackCenter.shared.presentation?.context == "Action failed")
        ActionFeedbackCenter.shared.dismiss()
    }

    @Test func selectingToggleDarkModeRequestsAutomationAuthorizationBeforeUse() throws {
        let (settings, defaults, suiteName) = try makeSettings()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var requestedOperationID: String?
        var authorizationOutcome: SystemAppearanceAuthorizationOutcome?
        var toggleCalls = 0
        let model = BridgeAppModel(
            settings: settings,
            appearanceToggle: { _, _ in toggleCalls += 1 },
            appearanceAuthorizationRequest: { operationID, completion in
                requestedOperationID = operationID
                completion(.authorized(isDark: true))
            }
        )

        model.requestSystemAppearanceAuthorization { outcome in
            authorizationOutcome = outcome
        }

        #expect(requestedOperationID?.isEmpty == false)
        #expect(authorizationOutcome == .authorized(isDark: true))
        #expect(toggleCalls == 0)
    }
}
