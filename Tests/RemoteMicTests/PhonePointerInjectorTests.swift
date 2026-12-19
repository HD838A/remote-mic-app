#if SAYALL_PHONE_POINTER_EVENTS
import CoreGraphics
import XCTest
@testable import RemoteMic
import SayAllMacRemoteCore

final class PhonePointerInjectorTests: XCTestCase {
    private final class Recorder {
        var posted: [(type: CGEventType, point: CGPoint)] = []
        var scrolls: [(dx: Double, dy: Double)] = []
#if SAYALL_PHONE_TRACKPAD_SWIPES
        var swipes: [(fingers: Int, direction: PhoneTrackpadSwipeDirection)] = []
#endif
        var promptCount = 0
    }

    private func makeInjector(
        recorder: Recorder,
        trusted: @escaping () -> Bool = { true },
        cursor: @escaping () -> CGPoint? = { CGPoint(x: 100, y: 100) },
        bounds: @escaping () -> [CGRect] = {
            [CGRect(x: 0, y: 0, width: 1_000, height: 800)]
        },
        swipeSucceeds: Bool = true
    ) -> PhonePointerInjector {
        var dependencies = PhonePointerInjector.Dependencies(
            accessibilityTrusted: trusted,
            cursorLocation: cursor,
            displayBounds: bounds,
            postEvent: { type, point in
                recorder.posted.append((type, point))
                return true
            },
            postScroll: { dx, dy in
                recorder.scrolls.append((dx, dy))
                return true
            },
            requestAccessibility: {
                recorder.promptCount += 1
            },
            logger: { _ in }
        )
#if SAYALL_PHONE_TRACKPAD_SWIPES
        dependencies.performSwipe = { fingers, direction in
            recorder.swipes.append((fingers, direction))
            return swipeSucceeds
        }
#endif
        return PhonePointerInjector(dependencies: dependencies)
    }

    func testMoveUsesRelativeDeltaAndClampsToDisplayBounds() {
        let recorder = Recorder()
        var cursor = CGPoint(x: 990, y: 790)
        let injector = makeInjector(
            recorder: recorder,
            cursor: { cursor }
        )

        XCTAssertEqual(
            injector.handle(.move(dx: 100, dy: 100)),
            .applied
        )
        XCTAssertEqual(recorder.posted.count, 1)
        XCTAssertEqual(recorder.posted[0].type, .mouseMoved)
        XCTAssertEqual(recorder.posted[0].point, CGPoint(x: 999, y: 799))

        cursor = CGPoint(x: 1, y: 1)
        XCTAssertEqual(
            injector.handle(.move(dx: -100, dy: -100)),
            .applied
        )
        XCTAssertEqual(recorder.posted[1].point, CGPoint(x: 0, y: 0))
    }

    func testScrollAccumulatesFractionalDeltasIntoPixelEvents() {
        let recorder = Recorder()
        let injector = makeInjector(recorder: recorder)

        XCTAssertEqual(injector.handle(.scroll(dx: 0.4, dy: -0.6)), .applied)
        XCTAssertEqual(recorder.scrolls.count, 0)

        XCTAssertEqual(injector.handle(.scroll(dx: 0.7, dy: -0.5)), .applied)
        XCTAssertEqual(recorder.scrolls.count, 1)
        XCTAssertEqual(recorder.scrolls[0].dx, 1)
        XCTAssertEqual(recorder.scrolls[0].dy, -1)
    }

#if SAYALL_PHONE_TRACKPAD_SWIPES
    func testSwipeDirectionMapsToMacButtonActions() {
        XCTAssertEqual(
            PhonePointerInjector.buttonAction(for: .up),
            .missionControl
        )
        XCTAssertEqual(
            PhonePointerInjector.buttonAction(for: .down),
            .applicationWindows
        )
        XCTAssertEqual(
            PhonePointerInjector.buttonAction(for: .left),
            .spaceLeft
        )
        XCTAssertEqual(
            PhonePointerInjector.buttonAction(for: .right),
            .spaceRight
        )
    }

    func testSwipeMapsThreeAndFourFingersForAllDirections() {
        let recorder = Recorder()
        let injector = makeInjector(recorder: recorder)
        let directions: [PhoneTrackpadSwipeDirection] = [.up, .down, .left, .right]

        for fingers in 3...4 {
            for direction in directions {
                XCTAssertEqual(
                    injector.handle(.swipe(fingers: fingers, direction: direction)),
                    .applied
                )
            }
        }

        XCTAssertEqual(recorder.swipes.count, 8)
        XCTAssertEqual(recorder.swipes[0].fingers, 3)
        XCTAssertEqual(recorder.swipes[0].direction, .up)
        XCTAssertEqual(recorder.swipes[7].fingers, 4)
        XCTAssertEqual(recorder.swipes[7].direction, .right)
    }

    func testSwipeRejectsUnsupportedFingerCount() {
        let recorder = Recorder()
        let injector = makeInjector(recorder: recorder)

        XCTAssertEqual(
            injector.handle(.swipe(fingers: 2, direction: .up)),
            .unavailable
        )
        XCTAssertEqual(
            injector.handle(.swipe(fingers: 5, direction: .down)),
            .unavailable
        )
        XCTAssertTrue(recorder.swipes.isEmpty)
    }

    func testSwipeFailureReturnsUnavailable() {
        let recorder = Recorder()
        let injector = makeInjector(
            recorder: recorder,
            swipeSucceeds: false
        )

        XCTAssertEqual(
            injector.handle(.swipe(fingers: 3, direction: .right)),
            .unavailable
        )
        XCTAssertEqual(recorder.swipes.count, 1)
        XCTAssertEqual(recorder.swipes[0].fingers, 3)
        XCTAssertEqual(recorder.swipes[0].direction, .right)
    }
#endif

    func testPressedStateFollowsButtonEvents() {
        let recorder = Recorder()
        let injector = makeInjector(recorder: recorder)

        XCTAssertFalse(injector.isPressed)
        XCTAssertEqual(injector.handle(.button(.left, .press)), .applied)
        XCTAssertTrue(injector.isPressed)
        XCTAssertEqual(injector.handle(.button(.left, .release)), .applied)
        XCTAssertFalse(injector.isPressed)
    }

    func testNegativeDisplayOriginUsesMultiDisplayUnion() {
        let recorder = Recorder()
        let injector = makeInjector(
            recorder: recorder,
            cursor: { CGPoint(x: -1_900, y: -100) },
            bounds: {
                [CGRect(x: -1_920, y: -200, width: 1_920, height: 1_080)]
            }
        )

        XCTAssertEqual(
            injector.handle(.move(dx: -100, dy: -100)),
            .applied
        )
        XCTAssertEqual(recorder.posted[0].point, CGPoint(x: -1_920, y: -200))
    }

    func testDiagonalDisplayGapClampsToNearestRealDisplay() {
        let recorder = Recorder()
        var cursor = CGPoint(x: 1_190, y: 890)
        let displays = [
            CGRect(x: 0, y: 0, width: 1_000, height: 800),
            CGRect(x: 1_200, y: 900, width: 800, height: 600),
        ]
        let injector = makeInjector(
            recorder: recorder,
            cursor: { cursor },
            bounds: { displays }
        )

        XCTAssertEqual(injector.handle(.move(dx: 0, dy: 0)), .applied)
        XCTAssertEqual(recorder.posted[0].point, CGPoint(x: 1_200, y: 900))

        cursor = CGPoint(x: 1_300, y: 950)
        XCTAssertEqual(injector.handle(.move(dx: 10, dy: 10)), .applied)
        XCTAssertEqual(recorder.posted[1].point, CGPoint(x: 1_310, y: 960))
    }

    func testPressMoveReleaseUsesDragEvents() {
        let recorder = Recorder()
        let injector = makeInjector(recorder: recorder)

        XCTAssertEqual(injector.handle(.button(.left, .press)), .applied)
        XCTAssertEqual(recorder.posted.map(\.type), [.leftMouseDown])

        XCTAssertEqual(injector.handle(.move(dx: 20, dy: 10)), .applied)
        XCTAssertEqual(recorder.posted.last?.type, .leftMouseDragged)

        XCTAssertEqual(injector.handle(.button(.left, .release)), .applied)
        XCTAssertEqual(recorder.posted.last?.type, .leftMouseUp)

        XCTAssertEqual(injector.handle(.move(dx: 1, dy: 1)), .applied)
        XCTAssertEqual(recorder.posted.last?.type, .mouseMoved)
    }

    func testDuplicatePressAndReleaseAreIdempotent() {
        let recorder = Recorder()
        let injector = makeInjector(recorder: recorder)

        XCTAssertEqual(injector.handle(.button(.left, .press)), .applied)
        XCTAssertEqual(injector.handle(.button(.left, .press)), .applied)
        XCTAssertEqual(recorder.posted.map(\.type), [.leftMouseDown])

        XCTAssertEqual(injector.handle(.button(.left, .release)), .applied)
        XCTAssertEqual(injector.handle(.button(.left, .release)), .applied)
        XCTAssertEqual(recorder.posted.map(\.type), [.leftMouseDown, .leftMouseUp])
    }

    func testReleaseAllReleasesPressedButtonOnlyOnce() {
        let recorder = Recorder()
        let injector = makeInjector(recorder: recorder)

        XCTAssertEqual(injector.handle(.button(.left, .press)), .applied)
        injector.releaseAll(reason: "test")
        injector.releaseAll(reason: "test")

        XCTAssertEqual(recorder.posted.map(\.type), [.leftMouseDown, .leftMouseUp])
    }

    func testReleaseAllStillAttemptsReleaseWhenPermissionIsRevoked() {
        let recorder = Recorder()
        var trusted = true
        let injector = makeInjector(
            recorder: recorder,
            trusted: { trusted }
        )

        XCTAssertEqual(injector.handle(.button(.left, .press)), .applied)
        trusted = false
        XCTAssertEqual(injector.handle(.move(dx: 1, dy: 1)), .permissionDenied)
        injector.releaseAll(reason: "permission_revoked")
        XCTAssertEqual(recorder.posted.map(\.type), [.leftMouseDown, .leftMouseUp])

        trusted = true
        XCTAssertEqual(injector.handle(.move(dx: 1, dy: 1)), .applied)
        XCTAssertEqual(
            recorder.posted.map(\.type),
            [.leftMouseDown, .leftMouseUp, .leftMouseUp, .mouseMoved]
        )
    }

    func testFailedReleaseIsRetriedBeforeTheNextEvent() {
        let recorder = Recorder()
        var failRelease = false
        let injector = PhonePointerInjector(dependencies: .init(
            accessibilityTrusted: { true },
            cursorLocation: { CGPoint(x: 100, y: 100) },
            displayBounds: {
                [CGRect(x: 0, y: 0, width: 1_000, height: 800)]
            },
            postEvent: { type, point in
                recorder.posted.append((type, point))
                return !(type == .leftMouseUp && failRelease)
            },
            requestAccessibility: {},
            logger: { _ in }
        ))

        XCTAssertEqual(injector.handle(.button(.left, .press)), .applied)
        failRelease = true
        XCTAssertEqual(injector.handle(.button(.left, .release)), .unavailable)

        failRelease = false
        XCTAssertEqual(injector.handle(.move(dx: 1, dy: 1)), .applied)
        XCTAssertEqual(
            recorder.posted.map(\.type),
            [.leftMouseDown, .leftMouseUp, .leftMouseUp, .mouseMoved]
        )
    }

    func testPendingReleaseRetriesWithoutInterruptingIdleState() {
        let recorder = Recorder()
        var trusted = true
        let injector = makeInjector(
            recorder: recorder,
            trusted: { trusted }
        )

        XCTAssertEqual(injector.handle(.button(.left, .press)), .applied)
        trusted = false
        XCTAssertEqual(
            injector.handle(.button(.left, .release)),
            .permissionDenied
        )
        trusted = true
        injector.retryPendingRelease(reason: "permission_restored")
        XCTAssertEqual(
            recorder.posted.map(\.type),
            [.leftMouseDown, .leftMouseUp, .leftMouseUp]
        )

        XCTAssertEqual(injector.handle(.move(dx: 1, dy: 1)), .applied)
        XCTAssertEqual(recorder.posted.last?.type, .mouseMoved)
    }

    func testReleaseWhilePermissionIsRevokedRetriesAfterRegrant() {
        let recorder = Recorder()
        var trusted = true
        let injector = makeInjector(
            recorder: recorder,
            trusted: { trusted }
        )

        XCTAssertEqual(injector.handle(.button(.left, .press)), .applied)
        trusted = false
        XCTAssertEqual(
            injector.handle(.button(.left, .release)),
            .permissionDenied
        )
        XCTAssertEqual(recorder.posted.map(\.type), [.leftMouseDown, .leftMouseUp])

        trusted = true
        XCTAssertEqual(injector.handle(.button(.left, .press)), .applied)
        XCTAssertEqual(
            recorder.posted.map(\.type),
            [.leftMouseDown, .leftMouseUp, .leftMouseUp, .leftMouseDown]
        )
    }

    func testPermissionDeniedDoesNotPostAndPromptsOnce() {
        let recorder = Recorder()
        let prompted = expectation(description: "accessibility prompt")
        let injector = PhonePointerInjector(dependencies: .init(
            accessibilityTrusted: { false },
            cursorLocation: { CGPoint(x: 100, y: 100) },
            displayBounds: {
                [CGRect(x: 0, y: 0, width: 1_000, height: 800)]
            },
            postEvent: { type, point in
                recorder.posted.append((type, point))
                return true
            },
            requestAccessibility: {
                recorder.promptCount += 1
                prompted.fulfill()
            },
            logger: { _ in }
        ))

        XCTAssertEqual(injector.handle(.move(dx: 1, dy: 1)), .permissionDenied)
        XCTAssertEqual(injector.handle(.move(dx: 1, dy: 1)), .permissionDenied)
        wait(for: [prompted], timeout: 1)

        XCTAssertTrue(recorder.posted.isEmpty)
        XCTAssertEqual(recorder.promptCount, 1)
    }

    func testBridgeWiresPointerEventsAndReleasesOnStop() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(source.contains("phoneRemoteServer.onPointerEvent"))
        XCTAssertTrue(source.contains("phoneRemoteServer.onPointerReleaseAll"))
        XCTAssertTrue(source.contains("siriRemoteCursorFeedback.showPhonePointer"))
        XCTAssertTrue(source.contains("siriRemoteCursorFeedback.hidePhonePointer"))
        XCTAssertTrue(source.contains("private func releasePhonePointer"))
        XCTAssertTrue(source.contains("releasePhonePointer(reason: \"app_stop\")"))
        XCTAssertTrue(source.contains("releasePhonePointer(reason: \"environment_changed\")"))
        XCTAssertTrue(source.contains("releasePhonePointer(reason: \"app_hidden\")"))
        XCTAssertTrue(source.contains("NSWorkspace.screensDidSleepNotification"))
        XCTAssertTrue(source.contains("phonePointerInjector.retryPendingRelease(reason: \"permission_restored\")"))
    }

    func testEventCreationFailureReturnsUnavailable() {
        let recorder = Recorder()
        let injector = PhonePointerInjector(dependencies: .init(
            accessibilityTrusted: { true },
            cursorLocation: { CGPoint(x: 100, y: 100) },
            displayBounds: {
                [CGRect(x: 0, y: 0, width: 1_000, height: 800)]
            },
            postEvent: { _, _ in false },
            requestAccessibility: {},
            logger: { _ in }
        ))

        XCTAssertEqual(injector.handle(.move(dx: 1, dy: 1)), .unavailable)
        XCTAssertEqual(injector.handle(.button(.left, .press)), .unavailable)
        XCTAssertTrue(recorder.posted.isEmpty)
    }
}
#endif
