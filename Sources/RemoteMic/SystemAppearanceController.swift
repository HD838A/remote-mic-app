import AppKit
import Carbon
import Foundation

enum SystemAppearanceToggleOutcome: Equatable, Sendable {
    case toggled(isDark: Bool)
    case permissionDenied
    case timedOut
    case failed

    var didToggle: Bool {
        if case .toggled = self { return true }
        return false
    }
}

enum SystemAppearanceAuthorizationOutcome: Equatable, Sendable {
    case authorized(isDark: Bool)
    case permissionDenied
    case timedOut
    case failed
}

enum SystemAppearanceAutomationStatus: Equatable, Sendable {
    case granted
    case denied
    case notDetermined
    case unknown
}

struct SystemAppearanceCommandResult: Equatable, Sendable {
    let exitCode: Int32?
    let timedOut: Bool
    let standardOutput: String
    let standardError: String

    static let launchFailed = SystemAppearanceCommandResult(
        exitCode: nil,
        timedOut: false,
        standardOutput: "",
        standardError: ""
    )
}

/// 切换 macOS 系统浅色/深色外观。
///
/// macOS 没有公开的外观写入 API；这里使用系统自带 System Events 的
/// `appearance preferences`（与系统「外观」设置同一路径）。`osascript`
/// 放在串行后台队列执行，连续按键按顺序逐个切换且不阻塞主线程；首次使用
/// 由系统弹出「自动化」授权提示，拒绝后返回 `permissionDenied`。
enum SystemAppearanceController {
    typealias CommandRunner = (
        _ executableURL: URL,
        _ arguments: [String],
        _ timeout: TimeInterval
    ) -> SystemAppearanceCommandResult
    typealias Toggle = (
        _ operationID: String,
        _ completion: @escaping (SystemAppearanceToggleOutcome) -> Void
    ) -> Void
    typealias AuthorizationRequest = (
        _ operationID: String,
        _ completion: @escaping (SystemAppearanceAuthorizationOutcome) -> Void
    ) -> Void

    static let osascriptURL = URL(fileURLWithPath: "/usr/bin/osascript")
    static let automationSettingsURL =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
    static let toggleScript = """
    tell application "System Events"
        tell appearance preferences
            set dark mode to not dark mode
            return dark mode
        end tell
    end tell
    """
    /// 只读查询：用于在设置页选择动作时提前触发「自动化」授权提示，
    /// 不改变当前系统外观。
    static let authorizationScript = """
    tell application "System Events"
        tell appearance preferences
            return dark mode
        end tell
    end tell
    """
    /// 首次「自动化」授权提示显示期间 `osascript` 会等待用户选择；
    /// 超时只用于回收卡死的子进程。
    static let commandTimeout: TimeInterval = 60
    static let permissionDeniedErrorCode = "-1743"
    private static let systemEventsBundleIdentifier = "com.apple.systemevents"

    private static let queue = DispatchQueue(
        label: "RemoteMic.system-appearance",
        qos: .userInitiated
    )
    private static let statusQueue = DispatchQueue(
        label: "RemoteMic.system-appearance.status",
        qos: .utility
    )

    static func fetchAutomationStatus(
        completion: @escaping (SystemAppearanceAutomationStatus) -> Void
    ) {
        statusQueue.async {
            let status = automationStatus()
            DispatchQueue.main.async {
                completion(status)
            }
        }
    }

    /// 查询「自动化 → 系统事件」权限状态。必须在后台队列调用；
    /// `askUserIfNeeded=false`，不会触发系统授权提示。
    static func automationStatus() -> SystemAppearanceAutomationStatus {
        guard ensureSystemEventsRunning() else { return .unknown }
        var address = AEAddressDesc()
        let bundleIdentifier = Array(systemEventsBundleIdentifier.utf8)
        let createStatus = bundleIdentifier.withUnsafeBufferPointer { buffer in
            AECreateDesc(
                DescType(typeApplicationBundleID),
                buffer.baseAddress,
                buffer.count,
                &address
            )
        }
        guard createStatus == noErr else { return .unknown }
        defer { AEDisposeDesc(&address) }
        let status = AEDeterminePermissionToAutomateTarget(
            &address,
            AEEventClass(typeWildCard),
            AEEventID(typeWildCard),
            false
        )
        return classifyAutomationStatus(status)
    }

    static func classifyAutomationStatus(_ status: OSStatus) -> SystemAppearanceAutomationStatus {
        switch Int(status) {
        case 0:
            return .granted
        case Int(errAEEventNotPermitted):
            return .denied
        case Int(errAEEventWouldRequireUserConsent):
            return .notDetermined
        default:
            return .unknown
        }
    }

    private static func ensureSystemEventsRunning() -> Bool {
        if !NSRunningApplication.runningApplications(
            withBundleIdentifier: systemEventsBundleIdentifier
        ).isEmpty {
            return true
        }
        guard let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: systemEventsBundleIdentifier
        ) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        let launched = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in
            launched.signal()
        }
        _ = launched.wait(timeout: .now() + 2)
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            if !NSRunningApplication.runningApplications(
                withBundleIdentifier: systemEventsBundleIdentifier
            ).isEmpty {
                return true
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }

    static func toggle(
        operationID: String = UUID().uuidString,
        completion: @escaping (SystemAppearanceToggleOutcome) -> Void
    ) {
        toggle(
            operationID: operationID,
            runner: runCommand,
            logger: { AppLogger.shared.write($0) },
            completion: completion
        )
    }

    static func toggle(
        operationID: String = UUID().uuidString,
        runner: @escaping CommandRunner,
        logger: @escaping (String) -> Void = { _ in },
        completion: @escaping (SystemAppearanceToggleOutcome) -> Void
    ) {
        logger(
            "SYSTEM APPEARANCE operation_id=\(operationID) phase=requested action=toggle_dark_mode"
        )
        execute(script: toggleScript, runner: runner) { classified, elapsedMilliseconds in
            switch classified.outcome {
            case let .toggled(isDark):
                logger(
                    "SYSTEM APPEARANCE operation_id=\(operationID) phase=completed " +
                        "result=toggled dark_mode=\(isDark) elapsed_ms=\(elapsedMilliseconds)"
                )
            case .permissionDenied:
                logger(
                    "SYSTEM APPEARANCE operation_id=\(operationID) phase=completed " +
                        "result=failed reason=automation_denied error_domain=appleevents " +
                        "error_code=\(permissionDeniedErrorCode) elapsed_ms=\(elapsedMilliseconds)"
                )
            case .timedOut:
                logger(
                    "SYSTEM APPEARANCE operation_id=\(operationID) phase=completed " +
                        "result=timed_out reason=command_timeout " +
                        "timeout_ms=\(Int(commandTimeout * 1_000)) elapsed_ms=\(elapsedMilliseconds)"
                )
            case .failed:
                logger(
                    "SYSTEM APPEARANCE operation_id=\(operationID) phase=completed " +
                        "result=failed reason=\(classified.failureReason ?? "unknown") " +
                        "elapsed_ms=\(elapsedMilliseconds)"
                )
            }
            DispatchQueue.main.async {
                completion(classified.outcome)
            }
        }
    }

    static func requestAuthorization(
        operationID: String = UUID().uuidString,
        completion: @escaping (SystemAppearanceAuthorizationOutcome) -> Void
    ) {
        requestAuthorization(
            operationID: operationID,
            runner: runCommand,
            logger: { AppLogger.shared.write($0) },
            completion: completion
        )
    }

    static func requestAuthorization(
        operationID: String = UUID().uuidString,
        runner: @escaping CommandRunner,
        logger: @escaping (String) -> Void = { _ in },
        completion: @escaping (SystemAppearanceAuthorizationOutcome) -> Void
    ) {
        logger(
            "SYSTEM APPEARANCE operation_id=\(operationID) phase=requested action=request_authorization"
        )
        execute(script: authorizationScript, runner: runner) { classified, elapsedMilliseconds in
            let outcome: SystemAppearanceAuthorizationOutcome
            switch classified.outcome {
            case let .toggled(isDark):
                outcome = .authorized(isDark: isDark)
                logger(
                    "SYSTEM APPEARANCE operation_id=\(operationID) phase=completed " +
                        "result=authorized dark_mode=\(isDark) elapsed_ms=\(elapsedMilliseconds)"
                )
            case .permissionDenied:
                outcome = .permissionDenied
                logger(
                    "SYSTEM APPEARANCE operation_id=\(operationID) phase=completed " +
                        "result=failed reason=automation_denied error_domain=appleevents " +
                        "error_code=\(permissionDeniedErrorCode) elapsed_ms=\(elapsedMilliseconds)"
                )
            case .timedOut:
                outcome = .timedOut
                logger(
                    "SYSTEM APPEARANCE operation_id=\(operationID) phase=completed " +
                        "result=timed_out reason=command_timeout " +
                        "timeout_ms=\(Int(commandTimeout * 1_000)) elapsed_ms=\(elapsedMilliseconds)"
                )
            case .failed:
                outcome = .failed
                logger(
                    "SYSTEM APPEARANCE operation_id=\(operationID) phase=completed " +
                        "result=failed reason=\(classified.failureReason ?? "unknown") " +
                        "elapsed_ms=\(elapsedMilliseconds)"
                )
            }
            DispatchQueue.main.async {
                completion(outcome)
            }
        }
    }

    private struct Classification {
        let outcome: SystemAppearanceToggleOutcome
        let failureReason: String?
    }

    private static func execute(
        script: String,
        runner: @escaping CommandRunner,
        completion: @escaping (Classification, Int) -> Void
    ) {
        let started = ProcessInfo.processInfo.systemUptime
        queue.async {
            let commandResult = runner(osascriptURL, ["-e", script], commandTimeout)
            let elapsedMilliseconds = max(
                0,
                Int((ProcessInfo.processInfo.systemUptime - started) * 1_000)
            )
            completion(classify(commandResult), elapsedMilliseconds)
        }
    }

    private static func classify(_ result: SystemAppearanceCommandResult) -> Classification {
        if result.timedOut {
            return Classification(outcome: .timedOut, failureReason: "command_timeout")
        }
        guard let exitCode = result.exitCode else {
            return Classification(outcome: .failed, failureReason: "launch_failed")
        }
        guard exitCode == 0 else {
            if result.standardError.contains(permissionDeniedErrorCode) {
                return Classification(outcome: .permissionDenied, failureReason: nil)
            }
            return Classification(
                outcome: .failed,
                failureReason: "exit_nonzero exit_code=\(exitCode)"
            )
        }
        let output = result.standardOutput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch output {
        case "true":
            return Classification(outcome: .toggled(isDark: true), failureReason: nil)
        case "false":
            return Classification(outcome: .toggled(isDark: false), failureReason: nil)
        default:
            return Classification(outcome: .failed, failureReason: "unexpected_output")
        }
    }

    static func runCommand(
        executableURL: URL,
        arguments: [String],
        timeout: TimeInterval
    ) -> SystemAppearanceCommandResult {
        let process = Process()
        let standardOutput = Pipe()
        let standardError = Pipe()
        let completion = DispatchSemaphore(value: 0)
        process.executableURL = executableURL
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = standardOutput
        process.standardError = standardError
        process.terminationHandler = { _ in completion.signal() }

        do {
            try process.run()
        } catch {
            return .launchFailed
        }

        let timedOut = completion.wait(timeout: .now() + timeout) == .timedOut
        if timedOut {
            process.terminate()
            if completion.wait(timeout: .now() + .milliseconds(100)) == .timedOut,
               process.isRunning {
                Darwin.kill(process.processIdentifier, SIGKILL)
                _ = completion.wait(timeout: .now() + .milliseconds(100))
            }
        }

        let output = standardOutput.fileHandleForReading.readDataToEndOfFile()
        let errorOutput = standardError.fileHandleForReading.readDataToEndOfFile()
        return SystemAppearanceCommandResult(
            exitCode: timedOut ? nil : process.terminationStatus,
            timedOut: timedOut,
            standardOutput: String(decoding: output, as: UTF8.self),
            standardError: String(decoding: errorOutput, as: UTF8.self)
        )
    }
}
