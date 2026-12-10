import Foundation
import Testing
@testable import RemoteMic

@Suite("Voice tool panel observation")
struct VoiceToolPanelObserverTests {
    @Test func summaryCountsOnlySessionsWithAPanel() throws {
        var summary = VoiceToolPanelObserver.Summary()
        summary.observe(VoiceToolPanelObserver.Reading(), offsetMilliseconds: 0)
        summary.observe(
            VoiceToolPanelObserver.Reading(processFound: true, windows: 1, textElements: 1, longestText: 5),
            offsetMilliseconds: 400
        )
        summary.observe(
            VoiceToolPanelObserver.Reading(processFound: true, windows: 1, textElements: 4, longestText: 1),
            offsetMilliseconds: 2_100
        )
        summary.observe(VoiceToolPanelObserver.Reading(processFound: true), offsetMilliseconds: 2_350)

        #expect(summary.samples == 4)
        #expect(summary.readings == 2)
        #expect(summary.maximumWindows == 1)
        #expect(summary.maximumTextElements == 4)
        #expect(summary.longestText == 5)
        #expect(summary.wideWindowSeen == false)
        let line = summary.encoded
        #expect(line.contains("panel_samples=4 panel_seen=true"))
        #expect(line.contains("panel_first_seen_ms=400 panel_last_seen_ms=2100"))
        #expect(line.contains("panel_windows_max=1 panel_wide_window_seen=false"))
        #expect(line.contains("panel_text_elements_max=4 panel_longest_text=5"))
    }

    @Test func wideWindowIsReportedSeparately() {
        var summary = VoiceToolPanelObserver.Summary()
        summary.observe(
            VoiceToolPanelObserver.Reading(
                processFound: true, windows: 1, wideWindows: 1, textElements: 3, longestText: 6
            ),
            offsetMilliseconds: 1_000
        )
        #expect(summary.wideWindowSeen == true)
        #expect(summary.encoded.contains("panel_wide_window_seen=true"))
    }

    @Test func finishLogsOneLineAfterTheTail() throws {
        let harness = PanelHarness()
        harness.readings = [panel(windows: 1, longestText: 5)]

        harness.observer.start(bundleIdentifier: "com.example.inputmethod")
        harness.scheduler.advance(by: 1)
        harness.observer.finish()
        // 松开后的尾段继续观察，然后只输出一行。
        harness.scheduler.advance(by: 1.4)
        #expect(harness.logs.isEmpty)
        harness.scheduler.advance(by: 0.2)

        #expect(harness.logs.count == 1)
        let line = try #require(harness.logs.first)
        #expect(line.hasPrefix("VOICE PANEL OBSERVATION result=observed reason=voice_session_end "))
        #expect(line.contains("panel_read_failures=0 panel_samples="))
        #expect(line.contains("panel_seen=true"))
        #expect(line.contains("panel_longest_text=5"))
    }

    @Test func unavailableObservationIsReportedOnce() {
        let harness = PanelHarness()
        harness.readResult = nil

        harness.observer.start(bundleIdentifier: "com.example.inputmethod")
        harness.scheduler.advance(by: 2)

        #expect(harness.logs == ["VOICE PANEL OBSERVATION result=unavailable reason=accessibility_denied"])
    }

    @Test func missingProcessIsNotReportedAsAnAbsentPanel() {
        let harness = PanelHarness()
        harness.readings = [VoiceToolPanelObserver.Reading()]

        harness.observer.start(bundleIdentifier: "com.example.inputmethod")

        #expect(harness.logs == ["VOICE PANEL OBSERVATION result=unavailable reason=process_not_found"])
    }

    @Test func nextSessionReportsThePreviousOneAsSuperseded() {
        let harness = PanelHarness()
        harness.readings = [panel(windows: 1)]

        harness.observer.start(bundleIdentifier: "com.example.inputmethod")
        harness.observer.start(bundleIdentifier: "com.example.inputmethod")

        #expect(harness.logs.contains { $0.contains("reason=superseded") })
    }

    @Test func processBundleIdentifierDropsTheInputMode() {
        #expect(VoiceToolPanelObserver.processBundleIdentifier(
            inputSourceID: "com.bytedance.inputmethod.doubaoime.pinyin"
        ) == "com.bytedance.inputmethod.doubaoime")
    }

    @Test func voiceStartAndStopAreWiredToTheObserver() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        // 输入法面板只在语音期间观察，并在语音结束后收尾。
        #expect(source.contains("voiceToolPanelObserver.start("))
        #expect(source.contains("voiceToolPanelObserver.finish()"))
        #expect(source.contains("voiceToolPanelObserver.cancel(reason: \"app_stop\")"))
    }

    private func panel(windows: Int, longestText: Int = 0) -> VoiceToolPanelObserver.Reading {
        VoiceToolPanelObserver.Reading(
            processFound: true, windows: windows, textElements: windows, longestText: longestText
        )
    }
}

private final class PanelHarness {
    var readings: [VoiceToolPanelObserver.Reading] = []
    var readResult: VoiceToolPanelObserver.Reading?
    var logs: [String] = []
    let scheduler = PanelManualScheduler()

    lazy var observer = VoiceToolPanelObserver(
        schedule: scheduler.schedule,
        clock: { [unowned self] in scheduler.currentTime },
        read: { [unowned self] _ in
            // 每次读取返回队列中的下一项；只剩一项时重复它。
            guard var value = readings.first else { return readResult }
            if readings.count > 1 { readings.removeFirst() }
            return value
        },
        log: { [unowned self] in logs.append($0) }
    )
}

private final class PanelManualScheduler {
    private struct Entry {
        let id: Int
        let deadline: TimeInterval
        let operation: () -> Void
    }

    private(set) var currentTime: TimeInterval = 0
    private var nextID = 0
    private var entries: [Entry] = []
    private var cancelledIDs = Set<Int>()

    lazy var schedule: VoiceToolPanelObserver.Scheduler = { [unowned self] delay, operation in
        nextID += 1
        let id = nextID
        entries.append(Entry(id: id, deadline: currentTime + delay, operation: operation))
        return VoiceFnTapScheduledTask { [weak self] in
            self?.cancelledIDs.insert(id)
        }
    }

    func advance(by interval: TimeInterval) {
        let target = currentTime + interval
        while let next = entries
            .filter({ !cancelledIDs.contains($0.id) && $0.deadline <= target })
            .min(by: { $0.deadline < $1.deadline })
        {
            entries.removeAll { $0.id == next.id }
            currentTime = next.deadline
            next.operation()
        }
        currentTime = target
    }
}
