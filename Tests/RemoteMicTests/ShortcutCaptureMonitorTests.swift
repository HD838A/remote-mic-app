import AppKit
import CoreGraphics
import Testing
@testable import RemoteMic

@Suite("Shortcut capture monitor")
struct ShortcutCaptureMonitorTests {
    @Test @MainActor func resolvesCommaOnMainAfterReturningFromTheTapThread() throws {
        var pending: [() -> Void] = []
        var resolutionCount = 0
        var captured: [CustomKeyboardShortcut] = []
        let monitor = ShortcutCaptureMonitor(
            onCapture: { captured.append($0) },
            makeShortcut: { event in
                #expect(Thread.isMainThread)
                resolutionCount += 1
                return CustomKeyboardShortcut(event: event)
            },
            dispatchCallback: { pending.append($0) }
        )
        let comma = try #require(keyEvent(keyCode: 43, flags: []))
        let returned = EventTapRunLoop.shared.performAndWait {
            #expect(monitor.handle(type: .keyDown, event: comma))
        }
        #expect(returned)
        #expect(resolutionCount == 0)
        #expect(captured.isEmpty)
        try #require(pending.count == 1)
        pending[0]()
        #expect(resolutionCount == 1)
        #expect(captured.map(\.keyCode) == [43])
        #expect(captured.map(\.keyLabel) == [","])
    }

    @Test func eventTapListensForMainKeysAndModifierChanges() {
        let keyDownMask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let flagsChangedMask = CGEventMask(1 << CGEventType.flagsChanged.rawValue)

        #expect(ShortcutCaptureMonitor.captureEventMask & keyDownMask != 0)
        #expect(ShortcutCaptureMonitor.captureEventMask & flagsChangedMask != 0)
    }

    @Test func capturesAndSuppressesASingleKeyWithoutModifiers() throws {
        var captured: [CustomKeyboardShortcut] = []
        let monitor = ShortcutCaptureMonitor(
            onCapture: { captured.append($0) },
            dispatchCallback: { $0() }
        )
        let space = try #require(keyEvent(keyCode: 49, flags: []))

        #expect(monitor.handle(type: .keyDown, event: space))
        #expect(captured == [
            CustomKeyboardShortcut(
                keyCode: 49,
                modifierFlags: [],
                keyLabel: "Space"
            ),
        ])
    }

    @Test func capturesEveryStandaloneModifierOnRelease() throws {
        for modifier in StandaloneKeyboardModifier.allCases {
            var captured: [CustomKeyboardShortcut] = []
            let monitor = ShortcutCaptureMonitor(
                onCapture: { captured.append($0) },
                dispatchCallback: { $0() }
            )
            let down = try #require(keyEvent(
                keyCode: CGKeyCode(modifier.keyCode),
                flags: modifier.shortcut.cgEventFlags
            ))
            let up = try #require(keyEvent(
                keyCode: CGKeyCode(modifier.keyCode),
                flags: []
            ))

            #expect(monitor.handle(type: .flagsChanged, event: down))
            #expect(captured.isEmpty)
            #expect(monitor.handle(type: .flagsChanged, event: up))
            #expect(captured == [modifier.shortcut])
        }
    }

    @Test func modifierFollowedByMainKeyCapturesTheCombination() throws {
        var captured: [CustomKeyboardShortcut] = []
        let monitor = ShortcutCaptureMonitor(
            onCapture: { captured.append($0) },
            dispatchCallback: { $0() }
        )
        let commandDown = try #require(keyEvent(keyCode: 55, flags: .maskCommand))
        let commandSpace = try #require(keyEvent(keyCode: 49, flags: .maskCommand))
        let commandUp = try #require(keyEvent(keyCode: 55, flags: []))

        #expect(monitor.handle(type: .flagsChanged, event: commandDown))
        #expect(captured.isEmpty)
        #expect(monitor.handle(type: .keyDown, event: commandSpace))
        #expect(captured == [KeyboardShortcutPreset.spotlight.shortcut])
        #expect(monitor.handle(type: .flagsChanged, event: commandUp))
        #expect(captured.count == 1)
    }

    @Test func multipleModifiersWithoutAMainKeyDoNotBecomeAStandaloneShortcut() throws {
        var captured: [CustomKeyboardShortcut] = []
        let monitor = ShortcutCaptureMonitor(
            onCapture: { captured.append($0) },
            dispatchCallback: { $0() }
        )
        let commandDown = try #require(keyEvent(keyCode: 55, flags: .maskCommand))
        let shiftDown = try #require(keyEvent(
            keyCode: 56,
            flags: [.maskCommand, .maskShift]
        ))
        let shiftUp = try #require(keyEvent(keyCode: 56, flags: .maskCommand))
        let commandUp = try #require(keyEvent(keyCode: 55, flags: []))

        #expect(monitor.handle(type: .flagsChanged, event: commandDown))
        #expect(monitor.handle(type: .flagsChanged, event: shiftDown))
        #expect(monitor.handle(type: .flagsChanged, event: shiftUp))
        #expect(monitor.handle(type: .flagsChanged, event: commandUp))
        #expect(captured.isEmpty)
    }

    @Test func capturesAModifierChordOnlyWhenTheRecorderAllowsIt() throws {
        let commandDown = try #require(keyEvent(keyCode: 55, flags: .maskCommand))
        let shiftDown = try #require(keyEvent(
            keyCode: 56,
            flags: [.maskCommand, .maskShift]
        ))
        let shiftUp = try #require(keyEvent(keyCode: 56, flags: .maskCommand))
        let commandUp = try #require(keyEvent(keyCode: 55, flags: []))

        for allowsModifierChord in [false, true] {
            var captured: [CustomKeyboardShortcut] = []
            let monitor = ShortcutCaptureMonitor(
                onCapture: { captured.append($0) },
                allowsModifierChord: allowsModifierChord,
                dispatchCallback: { $0() }
            )

            #expect(monitor.handle(type: .flagsChanged, event: commandDown))
            #expect(monitor.handle(type: .flagsChanged, event: shiftDown))
            #expect(monitor.handle(type: .flagsChanged, event: shiftUp))
            #expect(captured.isEmpty)
            #expect(monitor.handle(type: .flagsChanged, event: commandUp))

            if allowsModifierChord {
                #expect(captured.count == 1)
                #expect(captured.first?.keyCode == 55)
                #expect(captured.first?.modifierFlags == [.command, .shift])
                #expect(captured.first?.isModifierChord == true)
            } else {
                #expect(captured.isEmpty)
            }
        }
    }

    @Test func twoSidesOfTheSameModifierDoNotBecomeAModifierChord() throws {
        var captured: [CustomKeyboardShortcut] = []
        let monitor = ShortcutCaptureMonitor(
            onCapture: { captured.append($0) },
            allowsModifierChord: true,
            dispatchCallback: { $0() }
        )
        let leftShiftDown = try #require(keyEvent(keyCode: 56, flags: .maskShift))
        let rightShiftDown = try #require(keyEvent(keyCode: 60, flags: .maskShift))
        let rightShiftUp = try #require(keyEvent(keyCode: 60, flags: .maskShift))
        let leftShiftUp = try #require(keyEvent(keyCode: 56, flags: []))

        #expect(monitor.handle(type: .flagsChanged, event: leftShiftDown))
        #expect(monitor.handle(type: .flagsChanged, event: rightShiftDown))
        #expect(monitor.handle(type: .flagsChanged, event: rightShiftUp))
        #expect(monitor.handle(type: .flagsChanged, event: leftShiftUp))

        #expect(captured.isEmpty)
    }

    @Test func capturesAndSuppressesAReservedCommandShortcutOnce() throws {
        var captured: [CustomKeyboardShortcut] = []
        let monitor = ShortcutCaptureMonitor(
            onCapture: { captured.append($0) },
            dispatchCallback: { $0() }
        )
        let commandSpace = try #require(keyEvent(keyCode: 49, flags: .maskCommand))

        #expect(monitor.handle(type: .keyDown, event: commandSpace))
        #expect(captured == [
            CustomKeyboardShortcut(
                keyCode: 49,
                modifierFlags: .command,
                keyLabel: "Space"
            ),
        ])

        let secondEvent = try #require(keyEvent(keyCode: 8, flags: .maskCommand))
        #expect(monitor.handle(type: .keyDown, event: secondEvent))
        #expect(captured.count == 1)
    }

    @Test func ignoresAutoRepeatUntilARealKeyDownArrives() throws {
        var captured: [CustomKeyboardShortcut] = []
        let monitor = ShortcutCaptureMonitor(
            onCapture: { captured.append($0) },
            dispatchCallback: { $0() }
        )
        let repeated = try #require(keyEvent(keyCode: 49, flags: .maskCommand))
        repeated.setIntegerValueField(.keyboardEventAutorepeat, value: 1)

        #expect(monitor.handle(type: .keyDown, event: repeated))
        #expect(captured.isEmpty)

        let commandSpace = try #require(keyEvent(keyCode: 49, flags: .maskCommand))
        #expect(monitor.handle(type: .keyDown, event: commandSpace))
        #expect(captured.count == 1)
    }

    @Test func syntheticEventsAreNotCapturedOrSuppressed() throws {
        var captureCount = 0
        let monitor = ShortcutCaptureMonitor(
            onCapture: { _ in captureCount += 1 },
            dispatchCallback: { $0() }
        )
        let synthetic = try #require(keyEvent(keyCode: 49, flags: .maskCommand))
        synthetic.setIntegerValueField(
            .eventSourceUserData,
            value: KeyboardInjector.syntheticEventMarker
        )

        #expect(!monitor.handle(type: .keyDown, event: synthetic))
        #expect(captureCount == 0)
    }

    @Test func resolvingAFunctionCombinationRecordsTheFunctionFlag() throws {
        var logs: [String] = []
        var captured: [CustomKeyboardShortcut] = []
        let monitor = ShortcutCaptureMonitor(
            onCapture: { captured.append($0) },
            makeShortcut: { _ in
                CustomKeyboardShortcut(
                    keyCode: 17,
                    modifierFlags: .function,
                    keyLabel: "T"
                )
            },
            dispatchCallback: { $0() },
            logger: { logs.append($0) }
        )
        let functionT = try #require(keyEvent(keyCode: 17, flags: .maskSecondaryFn))

        #expect(monitor.handle(type: .keyDown, event: functionT))
        #expect(captured.count == 1)
        #expect(logs.contains {
            $0.contains("SHORTCUT CAPTURE phase=resolved result=captured") &&
                $0.contains("has_function=true") &&
                $0.contains("modifier_count=1")
        })
    }

    @Test func capturingNavigationKeyStripsSystemFunctionFlagAndLogsZeroModifiers() throws {
        var logs: [String] = []
        var captured: [CustomKeyboardShortcut] = []
        let monitor = ShortcutCaptureMonitor(
            onCapture: { captured.append($0) },
            dispatchCallback: { $0() },
            logger: { logs.append($0) }
        )
        let pageDown = try #require(keyEvent(keyCode: 121, flags: .maskSecondaryFn))

        #expect(monitor.handle(type: .keyDown, event: pageDown))
        #expect(captured == [
            CustomKeyboardShortcut(
                keyCode: 121,
                modifierFlags: [],
                keyLabel: "Page Down"
            ),
        ])
        #expect(logs.contains {
            $0.contains("SHORTCUT CAPTURE phase=resolved result=captured") &&
                $0.contains("has_function=false") &&
                $0.contains("modifier_count=0")
        })
    }

    @Test func missingAccessibilityPermissionFailsBeforeCreatingAnEventTap() {
        let monitor = ShortcutCaptureMonitor(
            onCapture: { _ in },
            accessibilityTrusted: { false },
            dispatchCallback: { $0() }
        )

        switch monitor.start() {
        case .success:
            Issue.record("Expected Accessibility permission failure")
        case let .failure(failure):
            #expect(failure == .accessibilityPermissionRequired)
        }
    }

    private func keyEvent(
        keyCode: CGKeyCode,
        flags: CGEventFlags
    ) -> CGEvent? {
        let event = CGEvent(
            keyboardEventSource: CGEventSource(stateID: .hidSystemState),
            virtualKey: keyCode,
            keyDown: true
        )
        event?.flags = flags
        return event
    }
}
