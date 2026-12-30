import Foundation
import Testing
@testable import RemoteMic

@Suite("Main thread stall diagnostics")
struct MainThreadStallMonitorTests {
    private let defaultObservation = MainThreadStallObservation(
        lastPhase: "hid.process",
        lastPhaseMilliseconds: 180,
        recentPhases: ["hid.process", "shortcut.send"]
    )

    @Test func ignoresHeartbeatGapBelowThreshold() {
        var tracker = MainThreadStallTracker()
        let lines = tracker.evaluate(
            nowMilliseconds: 260,
            lastHeartbeatMilliseconds: 100,
            observation: defaultObservation
        ) { ["should-not-sample"] }
        #expect(lines.isEmpty)
        #expect(tracker.active == nil)
    }

    @Test func ignoresHugeGapLikelyCausedBySystemSleep() {
        var tracker = MainThreadStallTracker()
        let lines = tracker.evaluate(
            nowMilliseconds: 12_500,
            lastHeartbeatMilliseconds: 100,
            observation: defaultObservation
        ) { ["should-not-sample"] }
        #expect(lines.isEmpty)
        #expect(tracker.active == nil)
    }

    @Test func detectsSamplesAndEndsStallWithBoundedSamples() {
        var tracker = MainThreadStallTracker()
        var sampleCalls = 0
        let sample: () -> [String] = {
            sampleCalls += 1
            return ["RemoteMic!handle+0x10", "CoreFoundation+0x20"]
        }

        #expect(tracker.evaluate(
            nowMilliseconds: 100,
            lastHeartbeatMilliseconds: 0,
            observation: defaultObservation,
            sample: sample
        ).isEmpty)

        let detected = tracker.evaluate(
            nowMilliseconds: 250,
            lastHeartbeatMilliseconds: 50,
            observation: defaultObservation,
            sample: sample
        )
        #expect(detected.count == 2)
        #expect(detected[0].contains("MAIN STALL phase=detected stall_id=1"))
        #expect(detected[0].contains("threshold_ms=200"))
        #expect(detected[0].contains("elapsed_ms=200"))
        #expect(detected[0].contains("last_phase=hid.process"))
        #expect(detected[0].contains("last_phase_ms=180"))
        #expect(detected[0].contains("recent=hid.process>shortcut.send"))
        #expect(detected[1].contains("MAIN STALL phase=sample stall_id=1"))
        #expect(detected[1].contains("frames=RemoteMic!handle+0x10|CoreFoundation+0x20"))
        #expect(sampleCalls == 1)

        let second = tracker.evaluate(
            nowMilliseconds: 400,
            lastHeartbeatMilliseconds: 50,
            observation: defaultObservation,
            sample: sample
        )
        #expect(second.count == 1)
        #expect(second[0].contains("phase=sample"))
        #expect(second[0].contains("elapsed_ms=350"))
        #expect(sampleCalls == 2)

        let third = tracker.evaluate(
            nowMilliseconds: 900,
            lastHeartbeatMilliseconds: 50,
            observation: defaultObservation,
            sample: sample
        )
        #expect(third.count == 1)
        #expect(third[0].contains("elapsed_ms=850"))
        #expect(sampleCalls == 3)

        let fourth = tracker.evaluate(
            nowMilliseconds: 2_000,
            lastHeartbeatMilliseconds: 50,
            observation: defaultObservation,
            sample: sample
        )
        #expect(fourth.count == 1)
        #expect(fourth[0].contains("elapsed_ms=1950"))
        #expect(sampleCalls == 4)

        // 采样点 [0, 300, 800, 1800] 全部用完后不再调用采样。
        let quiet = tracker.evaluate(
            nowMilliseconds: 2_100,
            lastHeartbeatMilliseconds: 50,
            observation: defaultObservation,
            sample: sample
        )
        #expect(quiet.isEmpty)
        #expect(sampleCalls == 4)

        let ended = tracker.evaluate(
            nowMilliseconds: 2_200,
            lastHeartbeatMilliseconds: 1_150,
            observation: defaultObservation,
            sample: sample
        )
        #expect(ended.count == 1)
        #expect(ended[0].contains("MAIN STALL phase=ended stall_id=1"))
        #expect(ended[0].contains("duration_ms=1050"))
        #expect(ended[0].contains("threshold_ms=200"))
        #expect(ended[0].contains("last_phase=hid.process"))
        #expect(tracker.active == nil)
        #expect(sampleCalls == 4)
    }

    @Test func resumesRecoveredStallWithoutAnotherHeartbeatStart() {
        var tracker = MainThreadStallTracker()
        let detected = tracker.evaluate(
            nowMilliseconds: 260,
            lastHeartbeatMilliseconds: 50,
            observation: defaultObservation
        ) { [] }
        #expect(detected.contains { $0.contains("phase=detected") })
        // 恢复后下一拍心跳只比开始多 50 ms：卡顿实际时长为 0。
        let ended = tracker.evaluate(
            nowMilliseconds: 300,
            lastHeartbeatMilliseconds: 100,
            observation: defaultObservation
        ) { [] }
        #expect(ended.count == 1)
        #expect(ended[0].contains("duration_ms=0"))
    }

    @Test func rateLimitsLoggedStallsButKeepsTracking() {
        var configuration = MainThreadStallConfiguration()
        configuration.maximumLoggedStallsPerMinute = 2
        var tracker = MainThreadStallTracker(configuration: configuration)
        var sampleCalls = 0
        let sample: () -> [String] = {
            sampleCalls += 1
            return ["Frame"]
        }

        func runStall(now: UInt64, heartbeatStart: UInt64) -> [String] {
            let detected = tracker.evaluate(
                nowMilliseconds: now,
                lastHeartbeatMilliseconds: heartbeatStart,
                observation: defaultObservation,
                sample: sample
            )
            let ended = tracker.evaluate(
                nowMilliseconds: now + 100,
                lastHeartbeatMilliseconds: heartbeatStart + 250,
                observation: defaultObservation,
                sample: sample
            )
            return detected + ended
        }

        let first = runStall(now: 300, heartbeatStart: 100)
        #expect(first.contains { $0.contains("stall_id=1") && $0.contains("phase=detected") })
        let second = runStall(now: 800, heartbeatStart: 400)
        #expect(second.contains { $0.contains("stall_id=2") && $0.contains("phase=detected") })
        #expect(sampleCalls == 2)

        // 第三次超过每分钟上限：不写日志、不采样，但状态仍在推进。
        let third = runStall(now: 1_300, heartbeatStart: 700)
        #expect(third.isEmpty)
        #expect(tracker.active == nil)
        #expect(sampleCalls == 2)

        // 窗口过去后恢复记录，stall_id 仍递增。
        let fourth = runStall(now: 61_200, heartbeatStart: 60_800)
        #expect(fourth.contains { $0.contains("stall_id=4") && $0.contains("phase=detected") })
        #expect(sampleCalls == 3)
    }

    @Test func formatsFramesAndRecentPhasesSafely() {
        #expect(MainThreadStallTracker.formatFrames([], limit: 20) == "unavailable")
        #expect(MainThreadStallTracker.formatFrames(
            ["RemoteMic!foo bar+0x1", "A\nB", "C"],
            limit: 2
        ) == "RemoteMic!foo_bar+0x1|A_B")
        #expect(MainThreadStallTracker.formatRecent([]) == "none")
        #expect(MainThreadStallTracker.formatRecent(["a b", "c"]) == "a_b>c")
    }

    @Test @MainActor func enableThenDisableStopsTimersAndLeavesNoResidualLogging() async throws {
        let lock = NSLock()
        var logs: [String] = []
        var configuration = MainThreadStallConfiguration()
        configuration.thresholdMilliseconds = 5_000
        let monitor = MainThreadStallMonitor(configuration: configuration, log: { line in
            lock.lock(); logs.append(line); lock.unlock()
        })
        #expect(!monitor.isEnabled)

        monitor.setEnabled(true)
        #expect(monitor.isEnabled)
        try await Task.sleep(nanoseconds: 120_000_000)

        monitor.setEnabled(false)
        #expect(!monitor.isEnabled)
        lock.lock(); let stoppedCount = logs.count; let snapshot = logs; lock.unlock()
        #expect(snapshot.contains { $0.contains("MAIN STALL DIAGNOSTICS phase=started") })
        #expect(snapshot.contains { $0.contains("MAIN STALL DIAGNOSTICS phase=stopped") })

        // 关闭后看门狗与心跳不再运行，也不会再写任何日志。
        try await Task.sleep(nanoseconds: 150_000_000)
        lock.lock(); let afterStop = logs.count; lock.unlock()
        #expect(afterStop == stoppedCount)
    }

    @Test func monitorIsDisabledByDefault() {
        let monitor = MainThreadStallMonitor(log: { _ in })
        #expect(!monitor.isEnabled)
        // 关闭状态下打点与再次关闭都不会启动定时器或产生日志。
        monitor.setEnabled(false)
        #expect(!monitor.isEnabled)
    }

    @Test @MainActor func settingDefaultsOffPersistsLocallyAndDoesNotTravelWithExport() throws {
        let name = "MainThreadStallMonitorTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.mainThreadStallDiagnosticsEnabled)

        settings.mainThreadStallDiagnosticsEnabled = true
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.mainThreadStallDiagnosticsEnabled)

        settings.mainThreadStallDiagnosticsEnabled = false
        let reloadedOff = AppSettings(defaults: defaults)
        #expect(!reloadedOff.mainThreadStallDiagnosticsEnabled)

        // 开启状态导出/导入到另一台机器时不随配置迁移。
        settings.mainThreadStallDiagnosticsEnabled = true
        let data = try settings.exportedConfigurationData()
        let targetName = "MainThreadStallMonitorTests.target.\(UUID().uuidString)"
        let targetDefaults = try #require(TestUserDefaults(suiteName: targetName))
        defer { targetDefaults.removePersistentDomain(forName: targetName) }
        let target = AppSettings(defaults: targetDefaults)
        try target.importConfiguration(from: data)
        #expect(!target.mainThreadStallDiagnosticsEnabled)
    }

    @Test func developerMenuCopyIsLocalized() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let expected: [String: [String: String]] = [
            "zh-Hans": [
                "menu.developer": "开发",
                "menu.developer.main_thread_stall": "卡顿检测",
            ],
            "en": [
                "menu.developer": "Developer",
                "menu.developer.main_thread_stall": "Stall Detection",
            ],
        ]
        for (language, keys) in expected {
            let url = root.appendingPathComponent("Resources/\(language).lproj/Localizable.strings")
            let copy = try #require(PropertyListSerialization.propertyList(
                from: Data(contentsOf: url),
                format: nil
            ) as? [String: String])
            for (key, value) in keys {
                #expect(copy[key] == value)
            }
        }
    }
}
