import Foundation
import SayAllMacRemoteCore
import Testing
@testable import RemoteMic

@Suite("Web remote auto recovery policy")
struct WebRemoteAutoRecoveryPolicyTests {
    private func joinURL() throws -> URL {
        try #require(URL(string: "https://relay.example.test/?session=synthetic#token=synthetic"))
    }

    @Test func consumesAtMostThreeAutomaticRetriesUntilReset() {
        var policy = WebRemoteAutoRecoveryPolicy()
        #expect(policy.remainingAutomaticRetries == 3)
        let first = policy.consumeAutomaticRetry()
        let second = policy.consumeAutomaticRetry()
        let third = policy.consumeAutomaticRetry()
        let fourth = policy.consumeAutomaticRetry()
        #expect(first)
        #expect(second)
        #expect(third)
        #expect(!fourth)
        #expect(policy.remainingAutomaticRetries == 0)

        policy.reset()
        #expect(policy.remainingAutomaticRetries == 3)
        let resumed = policy.consumeAutomaticRetry()
        #expect(resumed)
    }

    @Test func closingDialogPausesAndResetsRecoveryUntilReopened() {
        var policy = WebRemoteAutoRecoveryPolicy()
        let beforeClose = policy.consumeAutomaticRetry()
        #expect(beforeClose)
        #expect(policy.canAutomaticallyRecover)

        policy.closeDialog()
        #expect(policy.remainingAutomaticRetries == 3)
        #expect(!policy.canAutomaticallyRecover)
        let whileClosed = policy.consumeAutomaticRetry()
        #expect(!whileClosed)

        policy.openDialog()
        #expect(policy.canAutomaticallyRecover)
        let afterOpen = policy.consumeAutomaticRetry()
        #expect(afterOpen)
        #expect(policy.remainingAutomaticRetries == 2)
    }

    @Test @MainActor func closingMacWebRemoteDialogCancelsScheduledRenewal() throws {
        let suiteName = "WebRemoteAutoRecoveryPolicyTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = BridgeAppModel(settings: AppSettings(defaults: defaults))
        let url = try joinURL()
        model._testConfigureWebRemoteAutoRecovery(
            state: .waitingForPhone(
                joinURL: url,
                pairingCode: "1234",
                expiresAt: Date().addingTimeInterval(30)
            ),
            active: true
        )

        model.webRemoteSessionDidOpen()
        #expect(model._testWebRemoteAutoRecoveryWorkScheduled)
        model.webRemoteSessionDidClose()
        #expect(!model._testWebRemoteAutoRecoveryWorkScheduled)
        #expect(model._testWebRemoteAutoRecoveryRemaining == 3)
        #expect(model._testWebRemoteAutoRecoveryPaused)
    }

    @Test @MainActor func closingMacWebRemoteDialogInvalidatesInFlightAutomaticRenewal() async throws {
        let suiteName = "WebRemoteAutoRecoveryPolicyTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let membership = MembershipFeatureIntegration(configuration: nil)
        membership.applyScreenshotState(
            isFeatureVisible: true,
            accessDecision: .allowed(validUntil: Date().addingTimeInterval(3_600)),
            canStartCompanionConnection: true
        )
        var authorizationStarted = false
        var pendingAuthorization: CheckedContinuation<HostRemoteSessionAuthorization, Error>?
        let webSocketURL = try #require(URL(string: "wss://relay.example.test/ws"))
        let joinURL = try joinURL()
        membership._testSetRemoteSessionAuthorization {
            authorizationStarted = true
            return try await withCheckedThrowingContinuation { continuation in
                pendingAuthorization = continuation
            }
        }
        let model = BridgeAppModel(
            settings: AppSettings(defaults: defaults),
            membershipFeature: membership
        )
        model._testSetStarted(true)
        model._testConfigureWebRemoteAutoRecovery(
            state: .waitingForPhone(
                joinURL: joinURL,
                pairingCode: "1234",
                expiresAt: Date().addingTimeInterval(5)
            ),
            active: true
        )

        model.webRemoteSessionDidOpen()
        for _ in 0..<100 where !authorizationStarted {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(authorizationStarted)
        #expect(model.webRemoteState == .connecting)

        model.webRemoteSessionDidClose()
        #expect(model.webRemoteState == .disabled)

        pendingAuthorization?.resume(returning: HostRemoteSessionAuthorization(
            access: .authorized,
            webSocketURL: webSocketURL,
            sessionID: "session-test",
            creatorToken: "creator-test",
            joinURL: joinURL,
            pairingCode: "1234",
            expiresAt: Date().addingTimeInterval(600)
        ))
        pendingAuthorization = nil
        try await Task.sleep(nanoseconds: 100_000_000)

        #expect(model._testWebRemoteClientStartedGeneration == nil)
        #expect(model.webRemoteState == .disabled)
    }

    @Test func classifiesSessionCreationFailures() {
        #expect(WebRemoteAutoRecoveryPolicy.isTransient(.networkUnavailable))
        #expect(WebRemoteAutoRecoveryPolicy.isTransient(.invalidResponse))
        #expect(!WebRemoteAutoRecoveryPolicy.isTransient(.signInRequired))
        #expect(!WebRemoteAutoRecoveryPolicy.isTransient(.deviceBindingRequired))
        #expect(!WebRemoteAutoRecoveryPolicy.isTransient(.plusRequired))
        #expect(!WebRemoteAutoRecoveryPolicy.isTransient(.upgradeRequired))
        #expect(!WebRemoteAutoRecoveryPolicy.isTransient(.unavailable))
    }

    @Test func schedulesRenewalBeforePendingQRExpires() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let url = try joinURL()
        let far = WebRemoteSessionState.waitingForPhone(
            joinURL: url,
            pairingCode: "1234",
            expiresAt: now.addingTimeInterval(60)
        )
        #expect(WebRemoteAutoRecoveryPolicy.renewalDelay(for: far, now: now) == 45)

        let near = WebRemoteSessionState.waitingForPhone(
            joinURL: url,
            pairingCode: "1234",
            expiresAt: now.addingTimeInterval(5)
        )
        #expect(WebRemoteAutoRecoveryPolicy.renewalDelay(for: near, now: now) == 0)

        let missingExpiry = WebRemoteSessionState.waitingForPhone(
            joinURL: url,
            pairingCode: "1234",
            expiresAt: nil
        )
        #expect(WebRemoteAutoRecoveryPolicy.renewalDelay(for: missingExpiry, now: now) == nil)
        #expect(WebRemoteAutoRecoveryPolicy.renewalDelay(
            for: .connected(deviceName: "微信小程序"),
            now: now
        ) == nil)
    }

    @Test func retriesTransientFailuresAndPendingQRFailures() throws {
        let url = try joinURL()
        let waiting = WebRemoteSessionState.waitingForPhone(
            joinURL: url,
            pairingCode: "1234",
            expiresAt: nil
        )
        #expect(WebRemoteAutoRecoveryPolicy.shouldRetryFailure(
            previousState: waiting,
            failureIsTransient: false
        ))
        #expect(WebRemoteAutoRecoveryPolicy.shouldRetryFailure(
            previousState: .connecting,
            failureIsTransient: true
        ))
        #expect(!WebRemoteAutoRecoveryPolicy.shouldRetryFailure(
            previousState: .connecting,
            failureIsTransient: false
        ))
        #expect(WebRemoteAutoRecoveryPolicy.shouldRetryFailure(
            previousState: .connected(deviceName: "微信小程序"),
            failureIsTransient: true
        ))
        #expect(WebRemoteAutoRecoveryPolicy.shouldRetryRelayFailure(previousState: .connecting))
        #expect(WebRemoteAutoRecoveryPolicy.shouldRetryRelayFailure(previousState: waiting))
        #expect(!WebRemoteAutoRecoveryPolicy.shouldRetryRelayFailure(
            previousState: .awaitingApproval(
                joinURL: url,
                pairingCode: "1234",
                deviceName: "微信小程序"
            )
        ))
        #expect(!WebRemoteAutoRecoveryPolicy.shouldRetryRelayFailure(
            previousState: .connected(deviceName: "微信小程序")
        ))
        #expect(WebRemoteAutoRecoveryPolicy.canCompleteAutomaticStart(
            auto: false,
            state: .awaitingApproval(
                joinURL: url,
                pairingCode: "1234",
                deviceName: "微信小程序"
            )
        ))
        #expect(WebRemoteAutoRecoveryPolicy.canCompleteAutomaticStart(
            auto: true,
            state: .connecting
        ))
        #expect(!WebRemoteAutoRecoveryPolicy.canCompleteAutomaticStart(
            auto: true,
            state: .awaitingApproval(
                joinURL: url,
                pairingCode: "1234",
                deviceName: "微信小程序"
            )
        ))
        #expect(!WebRemoteAutoRecoveryPolicy.canCompleteAutomaticStart(
            auto: true,
            state: waiting
        ))
    }
}
