import Foundation
import Testing
@testable import RemoteMic

@Suite("System appearance toggle")
struct SystemAppearanceControllerTests {
    private final class Locked<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Value

        init(_ value: Value) {
            self.value = value
        }

        func withLock<T>(_ body: (inout Value) -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return body(&value)
        }
    }

    private struct Invocation {
        var executableURL: URL?
        var arguments: [String] = []
        var timeout: TimeInterval?
        var logs: [String] = []
    }

    private static func success(_ output: String) -> SystemAppearanceCommandResult {
        SystemAppearanceCommandResult(
            exitCode: 0,
            timedOut: false,
            standardOutput: output,
            standardError: ""
        )
    }

    private static func toggle(
        _ runner: @escaping SystemAppearanceController.CommandRunner,
        operationID: String = "op-toggle",
        logs: Locked<Invocation>
    ) async -> SystemAppearanceToggleOutcome {
        await withCheckedContinuation { continuation in
            SystemAppearanceController.toggle(
                operationID: operationID,
                runner: runner,
                logger: { line in logs.withLock { $0.logs.append(line) } },
                completion: { continuation.resume(returning: $0) }
            )
        }
    }

    private static func requestAuthorization(
        _ runner: @escaping SystemAppearanceController.CommandRunner,
        operationID: String = "op-authorize",
        logs: Locked<Invocation>
    ) async -> SystemAppearanceAuthorizationOutcome {
        await withCheckedContinuation { continuation in
            SystemAppearanceController.requestAuthorization(
                operationID: operationID,
                runner: runner,
                logger: { line in logs.withLock { $0.logs.append(line) } },
                completion: { continuation.resume(returning: $0) }
            )
        }
    }

    @Test func toggleRunsSystemEventsAppleScriptAndReportsDarkState() async {
        let invocation = Locked(Invocation())
        let outcome = await Self.toggle({ executableURL, arguments, timeout in
            invocation.withLock {
                $0.executableURL = executableURL
                $0.arguments = arguments
                $0.timeout = timeout
            }
            return Self.success("true\n")
        }, operationID: "op-toggle-1", logs: invocation)

        #expect(outcome == .toggled(isDark: true))
        #expect(SystemAppearanceController.toggleScript.contains("tell application \"System Events\""))
        #expect(SystemAppearanceController.toggleScript.contains("set dark mode to not dark mode"))
        invocation.withLock { state in
            #expect(state.executableURL == URL(fileURLWithPath: "/usr/bin/osascript"))
            #expect(state.arguments == ["-e", SystemAppearanceController.toggleScript])
            #expect(state.timeout == SystemAppearanceController.commandTimeout)
            #expect(state.logs.count == 2)
            #expect(state.logs[0].contains(
                "SYSTEM APPEARANCE operation_id=op-toggle-1 phase=requested action=toggle_dark_mode"
            ))
            #expect(state.logs[1].contains(
                "SYSTEM APPEARANCE operation_id=op-toggle-1 phase=completed result=toggled dark_mode=true"
            ))
            #expect(state.logs[1].contains("elapsed_ms="))
        }
    }

    @Test func toggleReportsLightResult() async {
        let invocation = Locked(Invocation())
        let outcome = await Self.toggle({ _, _, _ in
            Self.success("false\n")
        }, operationID: "op-toggle-light", logs: invocation)

        #expect(outcome == .toggled(isDark: false))
        invocation.withLock { state in
            #expect(state.logs.contains { $0.contains("result=toggled dark_mode=false") })
        }
    }

    @Test func permissionDenialIsClassifiedWithoutLoggingRawSystemMessage() async {
        let invocation = Locked(Invocation())
        let outcome = await Self.toggle({ _, _, _ in
            SystemAppearanceCommandResult(
                exitCode: 1,
                timedOut: false,
                standardOutput: "",
                standardError: "execution error: Not authorized to send Apple events to System Events. (-1743)\n"
            )
        }, operationID: "op-toggle-denied", logs: invocation)

        #expect(outcome == .permissionDenied)
        invocation.withLock { state in
            let logs = state.logs.joined(separator: "\n")
            #expect(logs.contains("phase=completed result=failed reason=automation_denied"))
            #expect(logs.contains("error_domain=appleevents"))
            #expect(logs.contains("error_code=-1743"))
            #expect(!logs.contains("Not authorized"))
            #expect(!logs.contains("execution error"))
        }
    }

    @Test func authorizationRequestUsesReadOnlyScriptAndReportsGranted() async {
        let invocation = Locked(Invocation())
        let outcome = await Self.requestAuthorization({ executableURL, arguments, timeout in
            invocation.withLock {
                $0.executableURL = executableURL
                $0.arguments = arguments
                $0.timeout = timeout
            }
            return Self.success("false\n")
        }, operationID: "op-authorize-1", logs: invocation)

        #expect(outcome == .authorized(isDark: false))
        #expect(!SystemAppearanceController.authorizationScript.contains("set dark mode"))
        #expect(SystemAppearanceController.authorizationScript.contains("return dark mode"))
        invocation.withLock { state in
            #expect(state.executableURL == URL(fileURLWithPath: "/usr/bin/osascript"))
            #expect(state.arguments == ["-e", SystemAppearanceController.authorizationScript])
            #expect(state.timeout == SystemAppearanceController.commandTimeout)
            #expect(state.logs.count == 2)
            #expect(state.logs[0].contains(
                "SYSTEM APPEARANCE operation_id=op-authorize-1 phase=requested action=request_authorization"
            ))
            #expect(state.logs[1].contains(
                "SYSTEM APPEARANCE operation_id=op-authorize-1 phase=completed result=authorized dark_mode=false"
            ))
        }
    }

    @Test func authorizationRequestClassifiesDenialTimeoutAndFailure() async {
        let denied = Locked(Invocation())
        let deniedOutcome = await Self.requestAuthorization({ _, _, _ in
            SystemAppearanceCommandResult(
                exitCode: 1,
                timedOut: false,
                standardOutput: "",
                standardError: "execution error: Not authorized to send Apple events to System Events. (-1743)\n"
            )
        }, operationID: "op-authorize-denied", logs: denied)
        #expect(deniedOutcome == .permissionDenied)
        denied.withLock { state in
            let logs = state.logs.joined(separator: "\n")
            #expect(logs.contains("action=request_authorization"))
            #expect(logs.contains("result=failed reason=automation_denied"))
            #expect(logs.contains("error_code=-1743"))
            #expect(!logs.contains("Not authorized"))
        }

        let timedOut = Locked(Invocation())
        let timedOutOutcome = await Self.requestAuthorization({ _, _, _ in
            SystemAppearanceCommandResult(
                exitCode: nil,
                timedOut: true,
                standardOutput: "",
                standardError: ""
            )
        }, operationID: "op-authorize-timeout", logs: timedOut)
        #expect(timedOutOutcome == .timedOut)
        timedOut.withLock { state in
            #expect(state.logs.contains { $0.contains("result=timed_out reason=command_timeout") })
        }

        let failed = Locked(Invocation())
        let failedOutcome = await Self.requestAuthorization({ _, _, _ in
            SystemAppearanceCommandResult(
                exitCode: 3,
                timedOut: false,
                standardOutput: "",
                standardError: "private stderr text"
            )
        }, operationID: "op-authorize-failed", logs: failed)
        #expect(failedOutcome == .failed)
        failed.withLock { state in
            let logs = state.logs.joined(separator: "\n")
            #expect(logs.contains("result=failed reason=exit_nonzero exit_code=3"))
            #expect(!logs.contains("private stderr text"))
        }
    }

    @Test func timeoutAndCommandFailuresMapToStableOutcomes() async {
        struct FailureCase {
            let result: SystemAppearanceCommandResult
            let expected: SystemAppearanceToggleOutcome
            let logFragment: String
            let forbiddenLogFragment: String?
        }
        let cases = [
            FailureCase(
                result: SystemAppearanceCommandResult(
                    exitCode: nil,
                    timedOut: true,
                    standardOutput: "",
                    standardError: ""
                ),
                expected: .timedOut,
                logFragment: "result=timed_out reason=command_timeout timeout_ms=60000",
                forbiddenLogFragment: nil
            ),
            FailureCase(
                result: SystemAppearanceCommandResult(
                    exitCode: 2,
                    timedOut: false,
                    standardOutput: "",
                    standardError: "private stderr text"
                ),
                expected: .failed,
                logFragment: "result=failed reason=exit_nonzero exit_code=2",
                forbiddenLogFragment: "private stderr text"
            ),
            FailureCase(
                result: SystemAppearanceCommandResult(
                    exitCode: 0,
                    timedOut: false,
                    standardOutput: "weird output",
                    standardError: ""
                ),
                expected: .failed,
                logFragment: "result=failed reason=unexpected_output",
                forbiddenLogFragment: "weird output"
            ),
            FailureCase(
                result: .launchFailed,
                expected: .failed,
                logFragment: "result=failed reason=launch_failed",
                forbiddenLogFragment: nil
            ),
        ]

        for failureCase in cases {
            let invocation = Locked(Invocation())
            let outcome = await Self.toggle({ _, _, _ in failureCase.result }, logs: invocation)
            #expect(outcome == failureCase.expected)
            invocation.withLock { state in
                let logs = state.logs.joined(separator: "\n")
                #expect(logs.contains(failureCase.logFragment))
                if let forbidden = failureCase.forbiddenLogFragment {
                    #expect(!logs.contains(forbidden))
                }
                #expect(state.logs.count == 2)
            }
        }
    }

    @Test func automationPermissionStatusMapsSystemEventsAuthorizationStates() {
        #expect(SystemAppearanceController.classifyAutomationStatus(0) == .granted)
        #expect(SystemAppearanceController.classifyAutomationStatus(-1743) == .denied)
        #expect(SystemAppearanceController.classifyAutomationStatus(-1744) == .notDetermined)
        #expect(SystemAppearanceController.classifyAutomationStatus(-600) == .unknown)
        #expect(SystemAppearanceController.classifyAutomationStatus(-1) == .unknown)
        #expect(
            SystemAppearanceController.automationSettingsURL ==
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        )
    }

    @MainActor
    @Test func rapidTogglesRunOneAtATime() async {
        let tracker = Locked((active: 0, maximumActive: 0))
        let outcomes = await withCheckedContinuation { continuation in
            var collected: [SystemAppearanceToggleOutcome] = []
            for index in 0..<2 {
                SystemAppearanceController.toggle(
                    operationID: "op-serial-\(index)",
                    runner: { _, _, _ in
                        tracker.withLock { state in
                            state.active += 1
                            state.maximumActive = max(state.maximumActive, state.active)
                        }
                        Thread.sleep(forTimeInterval: 0.03)
                        tracker.withLock { $0.active -= 1 }
                        return Self.success("false")
                    },
                    completion: { outcome in
                        collected.append(outcome)
                        if collected.count == 2 {
                            continuation.resume(returning: collected)
                        }
                    }
                )
            }
        }
        #expect(outcomes == [.toggled(isDark: false), .toggled(isDark: false)])
        #expect(tracker.withLock { $0.maximumActive } == 1)
    }
}
