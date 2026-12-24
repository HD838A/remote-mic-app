import Foundation
import Testing

@testable import RemoteMic

@MainActor
@Suite("Voice input activity monitor")
struct VoiceInputActivityMonitorTests {
    // MARK: - Classifier

    @Test func classifierIgnoresHostProcessAndOwnBundlePrefix() {
        let snapshot = VoiceInputActivityClassifier.classify(
            processes: [
                process(pid: 100, bundle: "com.example.host", devices: ["SayAll"]),
                process(pid: 101, bundle: "com.example.host.helper", devices: ["SayAll"]),
                process(pid: 102, bundle: "com.example.other", devices: ["SayAll"]),
            ],
            targetDeviceUID: "SayAll",
            ownPID: 100,
            ownBundleIdentifier: "com.example.host"
        )

        #expect(snapshot.targetDeviceActive)
        #expect(!snapshot.otherDeviceActive)
        #expect(snapshot.activeProcessCount == 1)
        #expect(snapshot.targetDeviceProcessCount == 1)
    }

    @Test func classifierIgnoresOwnPIDIndependentlyOfBundleIdentifierAndRespectsPrefixBoundary() {
        let snapshot = VoiceInputActivityClassifier.classify(
            processes: [
                process(pid: 100, bundle: "com.example.other", devices: ["SayAll"]),
                process(pid: 103, bundle: "com.example.hostile", devices: ["SayAll"]),
            ],
            targetDeviceUID: "SayAll",
            ownPID: 100,
            ownBundleIdentifier: "com.example.host"
        )

        #expect(snapshot.targetDeviceActive)
        #expect(snapshot.activeProcessCount == 1)
        #expect(snapshot.targetDeviceProcessCount == 1)
    }

    @Test func classifierMatchesHelperAndServiceProcessesByDeviceUID() {
        let snapshot = VoiceInputActivityClassifier.classify(
            processes: [
                process(pid: 200, bundle: "com.example.tool.helper", devices: ["SayAll"]),
                process(pid: 201, bundle: "com.example.other.service", devices: ["SayAll"]),
            ],
            targetDeviceUID: "SayAll",
            ownPID: 1,
            ownBundleIdentifier: "com.example.host"
        )

        #expect(snapshot.isRecording)
        #expect(snapshot.activeProcessCount == 2)
        #expect(snapshot.targetDeviceProcessCount == 2)
    }

    @Test func classifierIgnoresActiveProcessesWithoutDevicesAndInactiveProcesses() {
        let snapshot = VoiceInputActivityClassifier.classify(
            processes: [
                VoiceInputProcessActivity(
                    pid: 300,
                    bundleIdentifier: "com.example.no-device",
                    isRunningInput: true,
                    inputDeviceUIDs: []
                ),
                VoiceInputProcessActivity(
                    pid: 301,
                    bundleIdentifier: "com.example.inactive",
                    isRunningInput: false,
                    inputDeviceUIDs: ["SayAll"]
                ),
            ],
            targetDeviceUID: "SayAll",
            ownPID: 1,
            ownBundleIdentifier: "com.example.host"
        )

        #expect(snapshot == .idle)
    }

    @Test func classifierReportsOtherDeviceMismatch() {
        let snapshot = VoiceInputActivityClassifier.classify(
            processes: [
                process(pid: 400, bundle: "com.example.other", devices: ["BuiltInMic"]),
            ],
            targetDeviceUID: "SayAll",
            ownPID: 1,
            ownBundleIdentifier: "com.example.host"
        )

        #expect(!snapshot.targetDeviceActive)
        #expect(snapshot.otherDeviceActive)
        #expect(snapshot.activeProcessCount == 1)
        #expect(snapshot.targetDeviceProcessCount == 0)
    }

    @Test func classifierCountsTargetAndOtherDevicesTogether() {
        let snapshot = VoiceInputActivityClassifier.classify(
            processes: [
                process(pid: 500, bundle: nil, devices: ["SayAll"]),
                process(pid: 501, bundle: nil, devices: ["BuiltInMic"]),
                process(pid: 502, bundle: nil, devices: ["SayAll", "BuiltInMic"]),
            ],
            targetDeviceUID: "SayAll",
            ownPID: 1,
            ownBundleIdentifier: "com.example.host"
        )

        #expect(snapshot.targetDeviceActive)
        #expect(snapshot.otherDeviceActive)
        #expect(snapshot.activeProcessCount == 3)
        #expect(snapshot.targetDeviceProcessCount == 2)
    }

    @Test func classifierReturnsIdleForEmptyTargetDeviceUID() {
        let snapshot = VoiceInputActivityClassifier.classify(
            processes: [process(pid: 600, bundle: nil, devices: ["SayAll"])],
            targetDeviceUID: "",
            ownPID: 1,
            ownBundleIdentifier: "com.example.host"
        )

        #expect(snapshot == .idle)
    }

    // MARK: - Monitor

    @Test func monitorEmitsInitialSnapshotImmediatelyAndConfirmsChanges() {
        let provider = MockProcessProvider(processes: [])
        let scheduler = VoiceSessionTestScheduler()
        var emitted: [VoiceInputActivitySnapshot] = []
        let monitor = makeMonitor(
            provider: provider,
            scheduler: scheduler,
            onActivityChange: { emitted.append($0) }
        )

        monitor.start()
        #expect(provider.isObserving)
        #expect(emitted == [.idle])
        let poll = scheduler.firstActiveIndex(delay: 0.15)
        #expect(poll != nil)

        provider.processes = [process(pid: 700, bundle: nil, devices: ["SayAll"])]
        provider.notifyChange()
        let firstRefresh = scheduler.firstActiveIndex(delay: 0.03)
        #expect(firstRefresh != nil)
        scheduler.fire(firstRefresh!)
        #expect(emitted == [.idle])
        #expect(monitor.latestObservedSnapshot.targetDeviceActive)
        #expect(monitor.currentSnapshot == .idle)

        let confirmation = scheduler.firstActiveIndex(delay: 0.03)
        #expect(confirmation != nil)
        scheduler.fire(confirmation!)
        #expect(emitted.count == 2)
        #expect(emitted.last?.targetDeviceActive == true)
        #expect(monitor.currentSnapshot.targetDeviceActive)
        #expect(monitor.latestObservedSnapshot.targetDeviceActive)

        monitor.stop()
        #expect(!provider.isObserving)
        #expect(monitor.currentSnapshot == .idle)
        #expect(scheduler.activeCount == 0)
    }

    @Test func monitorDropsSingleTransientSample() {
        let provider = MockProcessProvider(processes: [])
        let scheduler = VoiceSessionTestScheduler()
        var emitted: [VoiceInputActivitySnapshot] = []
        let monitor = makeMonitor(
            provider: provider,
            scheduler: scheduler,
            onActivityChange: { emitted.append($0) }
        )

        monitor.start()
        let pollIndex = scheduler.firstActiveIndex(delay: 0.15)!

        provider.processes = [process(pid: 710, bundle: nil, devices: ["SayAll"])]
        provider.notifyChange()
        let firstRefresh = scheduler.firstActiveIndex(delay: 0.03)!
        scheduler.fire(firstRefresh)

        // 在第二次确认前回到空闲：该瞬时活跃不应发出。
        provider.processes = []
        scheduler.fire(pollIndex)

        let remainingRefresh = scheduler.firstActiveIndex(delay: 0.03)
        if let remainingRefresh {
            scheduler.fire(remainingRefresh)
        }

        #expect(emitted == [.idle])
        #expect(monitor.currentSnapshot == .idle)
        #expect(!monitor.latestObservedSnapshot.targetDeviceActive)
        monitor.stop()
    }

    @Test func readActivityNowDoesNotChangeEmittedState() {
        let provider = MockProcessProvider(processes: [])
        let scheduler = VoiceSessionTestScheduler()
        let monitor = makeMonitor(provider: provider, scheduler: scheduler)

        monitor.start()
        provider.processes = [process(pid: 720, bundle: nil, devices: ["BuiltInMic"])]

        var sample: VoiceInputActivitySnapshot?
        monitor.readActivityNow { sample = $0 }
        #expect(sample?.otherDeviceActive == true)
        #expect(sample?.targetDeviceActive == false)
        #expect(monitor.currentSnapshot == .idle)
        monitor.stop()
    }

    @Test func monitorStopIgnoresLateCallbacksAndInFlightReads() {
        let provider = MockProcessProvider(processes: [])
        let scheduler = VoiceSessionTestScheduler()
        var emitted: [VoiceInputActivitySnapshot] = []
        let monitor = makeMonitor(
            provider: provider,
            scheduler: scheduler,
            onActivityChange: { emitted.append($0) }
        )

        monitor.start()
        provider.processes = [process(pid: 730, bundle: nil, devices: ["SayAll"])]
        provider.notifyChange()
        monitor.stop()
        provider.notifyLateChange()
        scheduler.fireAll()
        #expect(emitted == [.idle])
        #expect(!provider.isObserving)

        provider.deferReads = true
        monitor.start()
        monitor.stop()
        provider.completeHeldRead()
        #expect(emitted == [.idle])
    }

    @Test func latestObservedSnapshotTreatsUnconfirmedActiveAsActive() {
        let provider = MockProcessProvider(processes: [])
        let scheduler = VoiceSessionTestScheduler()
        let monitor = makeMonitor(provider: provider, scheduler: scheduler)

        monitor.start()
        provider.processes = [process(pid: 740, bundle: nil, devices: ["SayAll"])]
        provider.notifyChange()
        scheduler.fire(scheduler.firstActiveIndex(delay: 0.03)!)

        #expect(!monitor.currentSnapshot.targetDeviceActive)
        #expect(monitor.latestObservedSnapshot.targetDeviceActive)
        monitor.stop()
    }

    @Test func latestObservedSnapshotUsesUnconfirmedInactiveAndReadActivityNowReadsFreshState() {
        let provider = MockProcessProvider(processes: [])
        let scheduler = VoiceSessionTestScheduler()
        let monitor = makeMonitor(provider: provider, scheduler: scheduler)

        monitor.start()
        provider.processes = [process(pid: 745, bundle: nil, devices: ["SayAll"])]
        provider.notifyChange()
        scheduler.fire(scheduler.firstActiveIndex(delay: 0.03)!)
        scheduler.fire(scheduler.firstActiveIndex(delay: 0.03)!)
        #expect(monitor.currentSnapshot.targetDeviceActive)

        provider.processes = []
        provider.notifyChange()
        scheduler.fire(scheduler.firstActiveIndex(delay: 0.03)!)

        #expect(monitor.currentSnapshot.targetDeviceActive)
        #expect(!monitor.latestObservedSnapshot.targetDeviceActive)
        var sample: VoiceInputActivitySnapshot?
        monitor.readActivityNow { sample = $0 }
        #expect(sample?.targetDeviceActive == false)
        monitor.stop()
    }

    private func process(
        pid: pid_t,
        bundle: String?,
        devices: [String],
        running: Bool = true
    ) -> VoiceInputProcessActivity {
        VoiceInputProcessActivity(
            pid: pid,
            bundleIdentifier: bundle,
            isRunningInput: running,
            inputDeviceUIDs: devices
        )
    }

    private func makeMonitor(
        provider: MockProcessProvider,
        scheduler: VoiceSessionTestScheduler,
        onActivityChange: @escaping (VoiceInputActivitySnapshot) -> Void = { _ in }
    ) -> VoiceInputDeviceActivityMonitor {
        VoiceInputDeviceActivityMonitor(
            provider: provider,
            targetDeviceUID: "SayAll",
            pollInterval: 0.15,
            confirmationSamples: 2,
            schedule: scheduler.scheduler,
            ownPID: 1,
            ownBundleIdentifier: "com.example.host",
            onActivityChange: onActivityChange,
            logger: { _ in }
        )
    }
}

final class MockProcessProvider: VoiceInputProcessProviding {
    var processes: [VoiceInputProcessActivity]
    var deferReads = false
    private(set) var isObserving = false
    private var changeHandler: (() -> Void)?
    private var lastChangeHandler: (() -> Void)?
    private var heldReadCompletions: [([VoiceInputProcessActivity]) -> Void] = []

    init(processes: [VoiceInputProcessActivity]) {
        self.processes = processes
    }

    func readProcesses(completion: @escaping ([VoiceInputProcessActivity]) -> Void) {
        if deferReads {
            heldReadCompletions.append(completion)
        } else {
            completion(processes)
        }
    }

    func startObserving(onChange: @escaping () -> Void) {
        isObserving = true
        changeHandler = onChange
        lastChangeHandler = onChange
    }

    func stopObserving() {
        isObserving = false
        changeHandler = nil
    }

    func notifyChange() {
        changeHandler?()
    }

    func notifyLateChange() {
        lastChangeHandler?()
    }

    func completeHeldRead() {
        guard !heldReadCompletions.isEmpty else { return }
        let completion = heldReadCompletions.removeFirst()
        completion(processes)
    }
}

final class VoiceSessionTestScheduler {
    private struct Entry {
        let id: Int
        let delay: TimeInterval
        let operation: () -> Void
        var cancelled: Bool
    }

    private var entries: [Entry] = []
    private var nextID = 0

    var scheduler: (TimeInterval, @escaping () -> Void) -> VoiceFnTapScheduledTask {
        { [weak self] delay, operation in
            guard let self else { return VoiceFnTapScheduledTask {} }
            let id = self.nextID
            self.nextID += 1
            self.entries.append(Entry(id: id, delay: delay, operation: operation, cancelled: false))
            return VoiceFnTapScheduledTask { [weak self] in
                guard let self,
                      let index = self.entries.firstIndex(where: { $0.id == id })
                else { return }
                self.entries[index].cancelled = true
            }
        }
    }

    var activeCount: Int {
        entries.filter { !$0.cancelled }.count
    }

    func firstActiveIndex(delay: TimeInterval) -> Int? {
        entries.firstIndex { !$0.cancelled && abs($0.delay - delay) < 0.000_1 }
    }

    func fire(_ index: Int) {
        guard entries.indices.contains(index), !entries[index].cancelled else { return }
        let operation = entries[index].operation
        entries[index].cancelled = true
        operation()
    }

    func fireAll() {
        var index = 0
        while index < entries.count {
            if !entries[index].cancelled {
                let operation = entries[index].operation
                entries[index].cancelled = true
                operation()
            }
            index += 1
        }
    }
}
