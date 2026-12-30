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

        let functionStart = try #require(modelSource.range(of: "private func connectBluetoothIdentifier("))
        let nextFunctionStart = try #require(
            modelSource.range(
                of: "private func reconcileStaleRemoteIdentity(",
                range: functionStart.upperBound..<modelSource.endIndex
            )
        )
        let body = modelSource[functionStart.lowerBound..<nextFunctionStart.lowerBound]

        let guardRange = try #require(body.range(of: "if bridge.isVoiceLinkReady, !manual {"))
        #expect(body.contains("BLE RECOVERY phase=skipped"))
        let logRange = try #require(body.range(of: "reason=link_ready source=connect_bluetooth_identifier"))
        let triggerStartRange = try #require(body.range(of: "bridge.start(trigger: recoveryTrigger)"))
        let manualRange = try #require(body.range(of: "bridge.reconnectNow(manual: true)"))
        #expect(guardRange.lowerBound < logRange.lowerBound)
        #expect(logRange.lowerBound < triggerStartRange.lowerBound)
        #expect(guardRange.lowerBound < manualRange.lowerBound)
    }
}
