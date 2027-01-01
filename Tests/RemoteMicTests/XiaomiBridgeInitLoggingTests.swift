import Foundation
import Testing
@testable import RemoteMic

@Suite("Xiaomi bridge init logging")
struct XiaomiBridgeInitLoggingTests {
    @Test func bridgeInitializationFailureBranchesWriteStableStageLogs() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/XiaomiBluetoothBridge.swift"),
            encoding: .utf8
        )

        #expect(source.contains("BLE INIT phase=completed stage=service_discovery result=completed"))
        #expect(source.contains("reason=voice_service_discovery_failed"))
        #expect(source.contains("reason=voice_service_missing"))
        #expect(source.contains("reason=services_discovered"))
        #expect(source.contains("BLE INIT phase=completed stage=characteristic_discovery result=completed"))
        #expect(source.contains("reason=voice_channel_discovery_failed"))
        #expect(source.contains("reason=voice_channel_incomplete"))
        #expect(source.contains("reason=voice_channel_ready"))
        #expect(source.contains("BLE INIT phase=completed stage=notification_subscription result=completed"))
        #expect(source.contains("reason=voice_channel_subscription_failed"))
        #expect(source.contains("reason=voice_channel_subscription_inactive"))
        #expect(source.contains("reason=notification_subscribed"))
        #expect(source.contains("stage=initialization_timeout"))
        #expect(source.contains("reason=voice_service_timeout"))
        #expect(source.contains("stage=capabilities"))
        #expect(source.contains("reason=invalid_voice_response"))

        let serviceFailureRange = try #require(source.range(of: "reason=voice_service_missing"))
        let serviceFailureTail = source[serviceFailureRange.lowerBound...]
        #expect(serviceFailureTail.contains("service_count="))
        let characteristicFailureRange = try #require(source.range(of: "reason=voice_channel_incomplete"))
        let characteristicFailureTail = source[characteristicFailureRange.lowerBound...]
        #expect(characteristicFailureTail.contains("transmit="))
        #expect(characteristicFailureTail.contains("audio="))
        #expect(characteristicFailureTail.contains("control="))
        let subscriptionFailureRange = try #require(source.range(of: "reason=voice_channel_subscription_inactive"))
        let subscriptionFailureTail = source[subscriptionFailureRange.lowerBound...]
        #expect(subscriptionFailureTail.contains("role="))
    }
}
