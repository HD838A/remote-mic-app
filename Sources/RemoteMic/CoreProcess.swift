import AppKit
import Darwin
import Foundation

/// 后台核心进程：只运行 BLE、HID、音频与配置链路，不创建窗口、菜单栏或
/// SwiftUI 视图。设置窗口关闭后由 UI 进程拉起它并退出；再次打开设置时
/// 由 UI 进程接管，核心进程退出。
@MainActor
enum CoreProcess {
    static let launchArgument = "--core"

    static var supportDirectoryURL: URL? {
        ApplicationInstanceGuard.defaultLockURL()?.deletingLastPathComponent()
    }

    static var pidFileURL: URL? {
        supportDirectoryURL?.appendingPathComponent(".core.pid")
    }

    static var readyFileURL: URL? {
        supportDirectoryURL?.appendingPathComponent(".core.ready")
    }

    /// 以 `--core` 启动时运行核心循环并返回 true；普通 UI 启动返回 false。
    static func runIfRequested() -> Bool {
        guard ProcessInfo.processInfo.arguments.contains(launchArgument) else {
            return false
        }
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let delegate = CoreProcessDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) {
            application.run()
        }
        return true
    }

    static func runningCorePID() -> pid_t? {
        guard let url = pidFileURL,
              let text = try? String(contentsOf: url, encoding: .utf8),
              let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              isCoreProcess(pid: pid)
        else { return nil }
        return pid
    }

    /// 核对 PID 确实属于本 App 以 `--core` 启动的进程，避免 PID 文件残留时
    /// 对复用了同一 PID 的无关进程发送信号。
    static func isCoreProcess(pid: pid_t) -> Bool {
        guard pid > 1, pid != getpid() else { return false }
        guard kill(pid, 0) == 0 || errno == EPERM else { return false }
        guard let expectedPath = Bundle.main.executableURL?.resolvingSymlinksInPath().path,
              let actualPath = executablePath(of: pid),
              actualPath == expectedPath
        else { return false }
        guard let arguments = processArguments(of: pid) else { return false }
        return arguments.contains(launchArgument)
    }

    private static func executablePath(of pid: pid_t) -> String? {
        // proc_pidpath 的最大路径长度为 4 * MAXPATHLEN。
        var buffer = [CChar](repeating: 0, count: 4 * 1024)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func processArguments(of pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0,
              size > MemoryLayout<Int32>.size
        else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, u_int(mib.count), &buffer, &size, nil, 0) == 0 else { return nil }
        let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 0 else { return nil }
        var offset = MemoryLayout<Int32>.size
        while offset < buffer.count, buffer[offset] != 0 { offset += 1 }
        while offset < buffer.count, buffer[offset] == 0 { offset += 1 }
        var arguments: [String] = []
        for _ in 0..<Int(argc) {
            while offset < buffer.count, buffer[offset] == 0 { offset += 1 }
            let start = offset
            while offset < buffer.count, buffer[offset] != 0 { offset += 1 }
            guard offset > start else { break }
            arguments.append(String(decoding: buffer[start..<offset], as: UTF8.self))
            offset += 1
        }
        return arguments
    }

    /// UI 启动时如果核心进程在跑，先让它退出，由当前进程接管。
    /// 返回 false 表示无法确认旧核心已退出，调用方不应再启动第二份 runtime。
    @discardableResult
    static func stopRunningCore() -> Bool {
        guard pidFileURL != nil else { return true }
        guard let pid = runningCorePID() else {
            removeStaleCoreFiles()
            return true
        }
        kill(pid, SIGTERM)
        if waitForProcessExit(pid: pid, timeout: 2) {
            waitForRunningApplicationTermination(pid: pid, timeout: 1)
            removeStaleCoreFiles()
            return true
        }
        AppLogger.shared.write("CORE PROCESS phase=stop result=timeout pid=\(pid)")
        kill(pid, SIGKILL)
        if waitForProcessExit(pid: pid, timeout: 1) {
            waitForRunningApplicationTermination(pid: pid, timeout: 1)
            removeStaleCoreFiles()
            return true
        }
        AppLogger.shared.write("CORE PROCESS phase=stop result=failed pid=\(pid)")
        return false
    }

    private static func waitForProcessExit(pid: pid_t, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if kill(pid, 0) != 0 && errno != EPERM { return true }
            usleep(20_000)
        }
        return false
    }

    private static func waitForRunningApplicationTermination(pid: pid_t, timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            guard let application = NSRunningApplication(processIdentifier: pid) else { return }
            if application.isTerminated { return }
            usleep(20_000)
        }
    }

    static func writePID() {
        guard let url = pidFileURL else { return }
        try? "\(getpid())".write(to: url, atomically: true, encoding: .utf8)
    }

    static func writeReady() {
        guard let url = readyFileURL else { return }
        try? "\(getpid())".write(to: url, atomically: true, encoding: .utf8)
    }

    static func removePID() {
        removeFileIfOwned(pidFileURL)
        removeFileIfOwned(readyFileURL)
    }

    private static func removeFileIfOwned(_ url: URL?) {
        guard let url,
              let text = try? String(contentsOf: url, encoding: .utf8),
              text.trimmingCharacters(in: .whitespacesAndNewlines) == "\(getpid())"
        else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func removeStaleCoreFiles() {
        if let url = pidFileURL {
            try? FileManager.default.removeItem(at: url)
        }
        if let url = readyFileURL {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// 核心进程取得与 UI 相同的实例锁，确保任意时刻只有一个进程运行 runtime。
    static func acquireInstanceLock(timeout: TimeInterval) -> ApplicationInstanceLock? {
        guard let url = ApplicationInstanceGuard.defaultLockURL() else { return nil }
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            switch ApplicationInstanceLock.acquire(at: url) {
            case let .acquired(lock):
                return lock
            case .alreadyLocked:
                if Date() >= deadline { return nil }
                usleep(20_000)
            case let .failed(reason):
                AppLogger.shared.write("CORE PROCESS phase=lock result=failed reason=\(reason)")
                return nil
            }
        }
    }

    private static func isCoreReady(pid: pid_t) -> Bool {
        guard let url = readyFileURL,
              let text = try? String(contentsOf: url, encoding: .utf8),
              let readyPID = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              readyPID == pid
        else { return false }
        return isCoreProcess(pid: pid)
    }

    /// UI 进程关窗后：拉起核心进程，等它取得实例锁并真正启动 runtime 后返回 true。
    /// 超时或子进程提前退出时终止子进程并返回 false，调用方应恢复自己的 runtime。
    static func handOffToCore() -> Bool {
        guard let executable = Bundle.main.executableURL else { return false }
        // UI 持有实例锁期间不应有核心进程；清掉上次崩溃残留的就绪标记，
        // 避免把旧 PID 文件误判为本次交接成功。
        removeStaleCoreFiles()
        let process = Process()
        process.executableURL = executable
        process.arguments = [launchArgument]
        do {
            try process.run()
        } catch {
            AppLogger.shared.write("CORE HANDOFF phase=spawn result=failed")
            return false
        }
        let pid = process.processIdentifier
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if isCoreReady(pid: pid) {
                AppLogger.shared.write("CORE HANDOFF phase=ready pid=\(pid)")
                return true
            }
            if !process.isRunning {
                break
            }
            usleep(20_000)
        }
        AppLogger.shared.write("CORE HANDOFF phase=ready result=timeout")
        terminate(process: process, pid: pid)
        removeStaleCoreFiles()
        return false
    }

    private static func terminate(process: Process, pid: pid_t) {
        guard process.isRunning else { return }
        process.terminate()
        let deadline = Date().addingTimeInterval(1)
        while process.isRunning && Date() < deadline {
            usleep(20_000)
        }
        if process.isRunning {
            kill(pid, SIGKILL)
            process.waitUntilExit()
        }
    }
}

@MainActor
private final class CoreProcessDelegate: NSObject, NSApplicationDelegate {
    private let model = BridgeAppModel()
    private var instanceLock: ApplicationInstanceLock?
    private var signalSources: [DispatchSourceSignal] = []
    private var workspaceAudioLifecycleObservers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        CoreProcess.writePID()
        installTerminationHandlers()
        installWorkspaceAudioLifecycleObservers()
        // 与正常 App 启动一致：核心进程也需要写 HID 语音键映射的授权，
        // 否则关窗交接后会得到 write_not_authorized，Fn 映射被还原。
        HardwareMappingWriteAuthorization.authorize()
        AppLogger.shared.write("CORE PROCESS phase=launched pid=\(getpid())")
        guard let lock = CoreProcess.acquireInstanceLock(timeout: 3) else {
            AppLogger.shared.write("CORE PROCESS phase=blocked result=instance_lock_unavailable")
            CoreProcess.removePID()
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
            return
        }
        instanceLock = lock
        model.privateFeature.refreshAccessIfNeeded()
        model.macroFeature.refreshAccessIfNeeded()
        if OnboardingLaunchPolicy.shouldStartRuntime(
            isComplete: model.settings.isOnboardingComplete,
            step: model.settings.onboardingStep
        ) {
            model.startIfNeeded()
            CoreProcess.writeReady()
        }
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        // 核心进程没有窗口：用户再次打开 App 时，拉起 UI 进程并退出自己。
        guard let executable = Bundle.main.executableURL else { return true }
        let process = Process()
        process.executableURL = executable
        do {
            try process.run()
        } catch {
            AppLogger.shared.write("CORE PROCESS phase=reopen result=spawn_failed")
            return true
        }
        DispatchQueue.main.async {
            NSApp.terminate(nil)
        }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        for observer in workspaceAudioLifecycleObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        workspaceAudioLifecycleObservers.removeAll()
        model.stop()
        CoreProcess.removePID()
        instanceLock = nil
        AppLogger.shared.write("CORE PROCESS phase=terminated pid=\(getpid())")
        AppLogger.shared.flush()
    }

    private func installWorkspaceAudioLifecycleObservers() {
        let notificationCenter = NSWorkspace.shared.notificationCenter
        let events: [(Notification.Name, SystemAudioLifecycleEvent)] = [
            (NSWorkspace.screensDidSleepNotification, .screenDidSleep),
            (NSWorkspace.screensDidWakeNotification, .screenDidWake),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionDidResignActive),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionDidBecomeActive),
            (NSWorkspace.willSleepNotification, .systemWillSleep),
            (NSWorkspace.didWakeNotification, .systemDidWake),
        ]
        workspaceAudioLifecycleObservers = events.map { name, event in
            notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.model.handleSystemAudioLifecycle(event)
                    if event == .systemDidWake {
                        self.model.privateFeature.refreshAccessIfNeeded()
                        self.model.macroFeature.refreshAccessIfNeeded()
                    }
                }
            }
        }
    }

    private func installTerminationHandlers() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                NSApp.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
