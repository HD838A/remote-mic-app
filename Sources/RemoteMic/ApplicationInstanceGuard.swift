import AppKit
import Darwin
import Foundation

enum ApplicationInstanceLockAcquisition {
    case acquired(ApplicationInstanceLock)
    case alreadyLocked
    case failed(String)
}

final class ApplicationInstanceLock {
    private let fileDescriptor: Int32

    private init(fileDescriptor: Int32) {
        self.fileDescriptor = fileDescriptor
    }

    deinit {
        _ = flock(fileDescriptor, LOCK_UN)
        _ = Darwin.close(fileDescriptor)
    }

    static func acquire(at lockURL: URL) -> ApplicationInstanceLockAcquisition {
        do {
            try FileManager.default.createDirectory(
                at: lockURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        } catch {
            let cocoaError = error as NSError
            return .failed(
                "create_directory domain=\(cocoaError.domain) code=\(cocoaError.code)"
            )
        }

        let descriptor = lockURL.path.withCString { path in
            Darwin.open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        }
        guard descriptor >= 0 else {
            return .failed("open errno=\(errno)")
        }
        _ = fchmod(descriptor, S_IRUSR | S_IWUSR)

        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let lockError = errno
            _ = Darwin.close(descriptor)
            if lockError == EWOULDBLOCK || lockError == EAGAIN {
                return .alreadyLocked
            }
            return .failed("flock errno=\(lockError)")
        }
        return .acquired(ApplicationInstanceLock(fileDescriptor: descriptor))
    }
}

enum ApplicationInstanceGuard {
    static let fallbackBundleIdentifier = "com.hd838a.RemoteMic"

    static func existingApplication(
        bundleIdentifier: String,
        currentProcessIdentifier: pid_t = getpid(),
        requiresFinishedLaunch: Bool = false
    ) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .first {
                !$0.isTerminated &&
                    $0.processIdentifier != currentProcessIdentifier &&
                    (!requiresFinishedLaunch || $0.isFinishedLaunching)
            }
    }

    static func defaultLockURL(fileManager: FileManager = .default) -> URL? {
        fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("RemoteMic", isDirectory: true)
            .appendingPathComponent(".app-instance.lock", isDirectory: false)
    }
}

/// 只有持有单实例锁的主进程才允许改写真实遥控器的系统按键映射。
///
/// `UserKeyMapping` 是整机共享的 HID 服务状态：第二个 App 实例、测试宿主或
/// 嵌入同一模块的辅助进程若也写入（例如 Fn 点按模式的中和映射），会把正在
/// 运行的主实例的 `F5 → Fn` 覆盖成别的值，而主实例只在启动/连接/唤醒时写
/// 映射，不会主动核对。2026-12-03 现场就是另一个无版本进程把 F5 中和为 0
/// 后退出，小米遥控器语音键在系统层被丢弃，苹果遥控器因为走软件 Fn 注入
/// 不受影响。授权默认关闭，由 `RemoteMicApp.main` 在取得（或无法确定）
/// 单实例锁后显式开启；单元测试直接构造映射器时不受这里影响。
enum HardwareMappingWriteAuthorization {
    private static let stateLock = NSLock()
    private static var authorized = false

    static var isAuthorized: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return authorized
    }

    static func authorize() {
        stateLock.lock()
        authorized = true
        stateLock.unlock()
    }

    /// 仅测试用于恢复默认值，产品代码不得调用。
    static func resetForTesting() {
        stateLock.lock()
        authorized = false
        stateLock.unlock()
    }
}
