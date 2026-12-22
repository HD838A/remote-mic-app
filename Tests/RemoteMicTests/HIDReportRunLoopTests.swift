import Foundation
import Testing
import os
@testable import RemoteMic

@Suite("HID report run loop")
struct HIDReportRunLoopTests {
    @Test func aTimedOutStopDoesNotLoseTheInFlightCallback() throws {
        let worker = HIDReportRunLoop()
        let loop = try #require(worker.start())
        let entered = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) {
            entered.signal()
            _ = resume.wait(timeout: .now() + 5)
        }
        CFRunLoopWakeUp(loop)
        try #require(entered.wait(timeout: .now() + 2) == .success)
        #expect(!worker.stop(waitTimeout: 0))
        #expect(!worker.stop(waitTimeout: 0))
        resume.signal()
        #expect(worker.stop(waitTimeout: 2))
        #expect(worker.stop(waitTimeout: 0))
    }

    @Test func startPublishesARunLoopAndStopReportsTheThreadExited() {
        let reportRunLoop = HIDReportRunLoop()
        #expect(reportRunLoop.start(timeout: 2) != nil)
        // 停止必须能被观察到：线程真正退出才允许返回 `true`，
        // 否则「专用线程是否还在驻留」只能靠日志猜。
        #expect(reportRunLoop.stop(waitTimeout: 2))
    }

    /// 非正超时的结果必须由实现保证，而不是由线程调度决定。
    ///
    /// 之前这里会偶发失败：工作线程可能在 `ready.wait(timeout: .now() + 0)` 之前就
    /// signal，让等待立刻成功，于是 `start` 返回了 run loop。CI 上连续两次复现。
    @Test func nonPositiveTimeoutNeverReportsSuccess() {
        for timeout in [TimeInterval(0), -1] {
            let reportRunLoop = HIDReportRunLoop()
            #expect(reportRunLoop.start(timeout: timeout) == nil)
            // 撤销之后仍能正常启动，说明没有留下占住状态的僵尸线程。
            #expect(reportRunLoop.start(timeout: 2) != nil)
            #expect(reportRunLoop.stop(waitTimeout: 2))
        }
    }

    @Test func readyTimeoutCancelsTheWorkerSoRestartStillWorks() {
        let reportRunLoop = HIDReportRunLoop()
        // 0 秒超时必然等不到就绪：此时必须撤销工作线程并返回 nil，
        // 而不是把一条线程留在原地。
        #expect(reportRunLoop.start(timeout: 0) == nil)
        // 撤销之后仍能重新启动，说明超时路径没有留下占住状态的僵尸线程。
        #expect(reportRunLoop.start(timeout: 2) != nil)
        #expect(reportRunLoop.stop(waitTimeout: 2))
    }

    @Test func stoppingAnIdleRunLoopIsSafe() {
        let reportRunLoop = HIDReportRunLoop()
        // 未启动、已停止、重复停止都不应阻塞或崩溃。
        #expect(reportRunLoop.stop(waitTimeout: 0.5))
        #expect(reportRunLoop.start(timeout: 2) != nil)
        #expect(reportRunLoop.stop(waitTimeout: 2))
        #expect(reportRunLoop.stop(waitTimeout: 0.5))
    }
}

@Suite("HID report session", .serialized)
@MainActor
struct HIDReportSessionTests {
    // 使用真实 IOKit manager，匹配不存在的产品，避免接管现场遥控器。
    private let matching = ["VendorID": 0xFFFF, "ProductID": 0xFFFF]

    @Test func cancellationKeepsTheOwnerAliveUntilTheReportThreadCloses() throws {
        let entered = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let closed = DispatchSemaphore(value: 0)
        var session: HIDReportSession? = HIDReportSession(
            eventSuppressor: KeyboardEventSuppressor(),
            directionalNativeFallback: false
        ) { message in
            if message.contains("phase=open result=") {
                #expect(!Thread.isMainThread)
                entered.signal()
                #expect(resume.wait(timeout: .now() + 5) == .success)
            } else if message.contains("phase=closed") {
                #expect(!Thread.isMainThread)
                closed.signal()
            }
        }
        let owner = { [weak session] in session }
        session?.prearmSession.begin(.init())
        session?.start(matching: matching)
        try #require(entered.wait(timeout: .now() + 2) == .success)
        session?.cancel()
        session = nil
        #expect(owner() != nil)
        #expect(owner()?.prearmSession.current() == nil)
        #expect(closed.wait(timeout: .now()) == .timedOut)
        resume.signal()
        #expect(closed.wait(timeout: .now() + 2) == .success)
    }

    @Test func rebuildingNeverOpensBeforeThePreviousManagerCloses() throws {
        let finished = DispatchSemaphore(value: 0)
        let phases = OSAllocatedUnfairLock(initialState: [String]())
        let suppressor = KeyboardEventSuppressor()
        for index in 0..<100 {
            let session = HIDReportSession(
                eventSuppressor: suppressor,
                directionalNativeFallback: false
            ) { message in
                if message.contains("phase=opening") {
                    phases.withLock { $0.append("open-\(index)") }
                } else if message.contains("phase=closed") {
                    phases.withLock { $0.append("close-\(index)") }
                    if index == 99 { finished.signal() }
                }
            }
            session.start(matching: matching)
            session.cancel()
        }
        try #require(finished.wait(timeout: .now() + 10) == .success)
        let actual = phases.withLock { $0 }
        #expect(actual == (0..<100).flatMap { ["open-\($0)", "close-\($0)"] })
    }

    // 手动启用。只做非独占打开，不写原生映射，也不触发按键动作。
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SAYALL_TEST_CONNECTED_HID"] == "1"))
    func connectedDeviceCanBeReopenedAfterEachCancellation() async throws {
        let closed = DispatchGroup()
        let suppressor = KeyboardEventSuppressor()
        for _ in 0..<100 {
            let session = HIDReportSession(
                eventSuppressor: suppressor,
                directionalNativeFallback: false
            ) { line in
                if line.contains("phase=closed") || line.contains("phase=close_failed") {
                    #expect(line.contains("phase=closed result=success"))
                    closed.leave()
                }
            }
            let timeout = Task { @MainActor in
                try await Task.sleep(for: .seconds(3))
                session.cancel()
            }
            closed.enter()
            session.start()
            defer {
                timeout.cancel()
                session.cancel()
            }
            var opened = false
            for await event in session.events {
                if case let .opened(result) = event {
                    try #require(result == 0)
                }
                guard case let .matched(result, device) = event else { continue }
                try #require(result == 0)
                if case .probed(0) = await session.open(device.id, access: .probe) {
                    opened = true
                }
                break
            }
            try #require(opened)
        }
        let completed = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: closed.wait(timeout: .now() + 3) == .success)
            }
        }
        #expect(completed)
    }

    @Test func unknownDeviceCannotOpenOrPromote() async {
        let session = HIDReportSession(
            eventSuppressor: KeyboardEventSuppressor(),
            directionalNativeFallback: false,
            diagnosticLogger: { _ in }
        )
        session.start(matching: matching)
        defer { session.cancel() }
        for access in [HIDReportSession.Access.probe, .activate(allowManagerFallback: true)] {
            guard case .gone = await session.open(1, access: access) else {
                Issue.record("失效的设备编号不能改变当前会话")
                return
            }
        }
    }
}
