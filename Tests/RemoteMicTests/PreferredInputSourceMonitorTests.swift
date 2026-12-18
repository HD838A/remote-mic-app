import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import RemoteMic

@Suite("Preferred input source monitor", .serialized)
struct PreferredInputSourceMonitorTests {
    @Test func globalMonitorIgnoresSyntheticVoiceKeyEdges() throws {
        let source = CGEventSource(stateID: .privateState)
        let syntheticCG = try #require(
            CGEvent(keyboardEventSource: source, virtualKey: 63, keyDown: true)
        )
        syntheticCG.type = .flagsChanged
        syntheticCG.flags = [.maskSecondaryFn]
        syntheticCG.setIntegerValueField(
            .eventSourceUserData,
            value: KeyboardInjector.syntheticEventMarker
        )
        let synthetic = try #require(NSEvent(cgEvent: syntheticCG))
        #expect(!PreferredInputSourceMonitor.shouldReportFunctionModifierEvent(synthetic))

        let physicalCG = try #require(
            CGEvent(keyboardEventSource: source, virtualKey: 63, keyDown: true)
        )
        physicalCG.type = .flagsChanged
        physicalCG.flags = [.maskSecondaryFn]
        let physical = try #require(NSEvent(cgEvent: physicalCG))
        #expect(PreferredInputSourceMonitor.shouldReportFunctionModifierEvent(physical))
    }

    @Test func productionRuntimeStartsOnlyWithInputMonitoringAndStopsCleanly() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )

        #expect(source.contains("let permissionSnapshot = HIDPermissionSnapshot.current"))
        #expect(source.contains("if started, permissionSnapshot.inputMonitoringGranted"))
        #expect(source.contains("preferredInputSourceMonitor.start()"))
        #expect(source.contains("preferredInputSourceMonitor.stop()"))

        let switcherSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/PreferredInputSourceMonitor.swift"),
            encoding: .utf8
        )
        #expect(!switcherSource.contains("TISSelectInputSource"))
        #expect(!switcherSource.contains("TISEnableInputSource"))
    }
}
