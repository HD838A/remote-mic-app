import Foundation
import Testing
@testable import RemoteMic

@Suite("Bluetooth ready link guard")
struct BluetoothReadyLinkGuardTests {
    @Test func automaticConnectSkipsAnAlreadyReadyVoiceLink() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let bridgeSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/XiaomiBluetoothBridge.swift"),
            encoding: .utf8
        )

        #expect(bridgeSource.contains("var isVoiceLinkReady: Bool { lifecycle.isReady }"))
        #expect(modelSource.contains("if bridge.isVoiceLinkReady, !manual {"))
        #expect(modelSource.contains("reason=link_ready source=connect_bluetooth_identifier"))
        #expect(modelSource.contains("bridge.reconnectNow(manual: true)"))

        let guardRange = try #require(modelSource.range(of: "if bridge.isVoiceLinkReady, !manual {"))
        let triggerStartRange = try #require(modelSource.range(of: "bridge.start(trigger: recoveryTrigger)"))
        let manualRange = try #require(modelSource.range(of: "bridge.reconnectNow(manual: true)"))
        #expect(guardRange.lowerBound < triggerStartRange.lowerBound)
        #expect(guardRange.lowerBound < manualRange.lowerBound)
    }
}
