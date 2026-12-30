import AppKit
import Carbon
import CoreGraphics
import Foundation
import Testing
@testable import RemoteMic

@Suite("Preferred input source monitor", .serialized)
struct PreferredInputSourceMonitorTests {
    @Test func latePhysicalUpAllowsRouteRefreshOnlyAfterRestore() {
        var current = "original"
        var finishes = [String]()
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { current = $0; return .selected },
            automaticTarget: { AutomaticInputSourceTarget(inputSourceID: "target", restoresPrevious: true) },
            prepareAutomaticInputSource: { current = $0; return .selected },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { _ in }
        )
        monitor.onInputSourceIdle = { finishes.append(current) }
        monitor.handleFunctionKeyPressed(true)
        #expect(monitor.hasPhysicalFunctionKeyDown)
        #expect(monitor.beginVoiceSession())
        monitor.endVoiceSession()
        monitor.finishAfterAudioDrain(reason: "test")
        #expect(monitor.hasPendingInputSourceWork)
        #expect(current == "target" && finishes.isEmpty)
        monitor.handleFunctionKeyPressed(false)
        monitor.handleFunctionKeyPressed(false)
        #expect(!monitor.hasPendingInputSourceWork)
        #expect(!monitor.hasPhysicalFunctionKeyDown)
        #expect(finishes == ["original"])
    }

    @Test func physicalFunctionKeyUpWithoutManagedSessionNotifiesIdle() {
        var current = "original"
        var idleCount = 0
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { current = $0; return .selected },
            automaticTarget: { AutomaticInputSourceTarget(inputSourceID: "target", restoresPrevious: true) },
            prepareAutomaticInputSource: { current = $0; return .selected },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { _ in }
        )
        monitor.onInputSourceIdle = { idleCount += 1 }
        monitor.handleFunctionKeyPressed(true)
        #expect(monitor.hasPhysicalFunctionKeyDown)
        monitor.handleFunctionKeyPressed(false)
        monitor.handleFunctionKeyPressed(false)
        #expect(!monitor.hasPhysicalFunctionKeyDown)
        #expect(idleCount == 1)
    }

    @Test func catalogUsesSystemEnabledInputSourcesNotification() {
        #expect(
            SystemInputSourceCatalog.enabledInputSourcesDidChangeNotification.rawValue
                == kTISNotifyEnabledKeyboardInputSourcesChanged as String
        )
    }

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

    @Test func preparationFailureLogsSelectionDiagnosticsWithoutSourceIdentifiers() throws {
        var logs: [String] = []
        let outcome = InputSourceSwitchOutcome(
            result: .failed,
            targetPresent: true,
            targetEnabled: true,
            targetSelectCapable: true,
            targetKeyboardInputSource: true,
            osStatus: -50
        )
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { "com.apple.keylayout.ABC" },
            restoreInputSource: { _ in .selected },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: "com.apple.keylayout.US",
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { _ in outcome },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { logs.append($0) }
        )

        #expect(!monitor.beginVoiceSession())
        let line = try #require(logs.first { $0.contains("source_prepare phase=requested") })
        #expect(line.contains("result=failed"))
        #expect(line.contains("target_present=true"))
        #expect(line.contains("target_enabled=true"))
        #expect(line.contains("target_select_capable=true"))
        #expect(line.contains("target_keyboard=true"))
        #expect(line.contains("error_domain=os_status"))
        #expect(line.contains("error_code=-50"))
        #expect(!line.contains("com.apple.keylayout"))
    }

    @Test func unavailablePreparationDistinguishesDisabledTarget() {
        var logs: [String] = []
        let outcome = InputSourceSwitchOutcome(
            result: .unavailable,
            targetPresent: true,
            targetEnabled: false,
            targetSelectCapable: true,
            targetKeyboardInputSource: true,
            osStatus: nil
        )
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { "com.apple.keylayout.ABC" },
            restoreInputSource: { _ in .selected },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: "com.apple.keylayout.US",
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { _ in outcome },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { logs.append($0) }
        )

        #expect(!monitor.beginVoiceSession())
        #expect(logs.contains {
            $0.contains("source_prepare phase=requested")
                && $0.contains("result=unavailable")
                && $0.contains("target_present=true")
                && $0.contains("target_enabled=false")
                && $0.contains("error_domain=none")
        })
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
