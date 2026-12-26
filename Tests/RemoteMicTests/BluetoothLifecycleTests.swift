import Foundation
import Testing
@testable import RemoteMic

@Suite("Bluetooth lifecycle")
struct BluetoothLifecycleTests {
    @Test func systemSuspensionOnlyRestartsAnInterruptedConnectionCycle() {
        var readyState = BluetoothSystemSuspensionState()
        let didSuspendReady = readyState.suspend(phase: .ready(1))
        #expect(didSuspendReady)
        #expect(readyState.isSuspended)
        let didResumeReady = readyState.resume()
        let readyNeedsConnectionCycle = readyState.consumeConnectionCycleNeeded()
        #expect(didResumeReady)
        #expect(!readyNeedsConnectionCycle)
        #expect(!readyState.isSuspended)

        var scanningState = BluetoothSystemSuspensionState()
        let didSuspendScanning = scanningState.suspend(phase: .scanning(2))
        let didResumeScanning = scanningState.resume()
        let scanningNeedsConnectionCycle = scanningState.consumeConnectionCycleNeeded()
        #expect(didSuspendScanning)
        #expect(didResumeScanning)
        #expect(scanningNeedsConnectionCycle)

        var disconnectedWhileSleeping = BluetoothSystemSuspensionState()
        let didSuspendBeforeDisconnect = disconnectedWhileSleeping.suspend(phase: .ready(3))
        disconnectedWhileSleeping.markConnectionCycleNeeded()
        let didResumeAfterDisconnect = disconnectedWhileSleeping.resume()
        let disconnectNeedsConnectionCycle = disconnectedWhileSleeping.consumeConnectionCycleNeeded()
        #expect(didSuspendBeforeDisconnect)
        #expect(didResumeAfterDisconnect)
        #expect(disconnectNeedsConnectionCycle)
    }

    @Test func systemSuspensionTransitionsAreIdempotent() {
        var state = BluetoothSystemSuspensionState()

        let firstSuspend = state.suspend(phase: .waitingReconnect(4))
        let duplicateSuspend = state.suspend(phase: .ready(4))
        let firstResume = state.resume()
        let duplicateResume = state.resume()
        let firstConsume = state.consumeConnectionCycleNeeded()
        let duplicateConsume = state.consumeConnectionCycleNeeded()

        #expect(firstSuspend)
        #expect(!duplicateSuspend)
        #expect(firstResume)
        #expect(!duplicateResume)
        #expect(firstConsume)
        #expect(!duplicateConsume)
    }

    @Test func systemSuspensionIsWiredBeforeBluetoothStartAndAudioEarlyReturns() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let bridgeSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/XiaomiBluetoothBridge.swift"),
            encoding: .utf8
        )

        #expect(modelSource.contains("bridge.setSystemSuspended("))
        #expect(modelSource.contains("setBluetoothSystemSuspended("))
        #expect(bridgeSource.contains("guard !systemSuspension.isSuspended else"))
        #expect(bridgeSource.contains("BLE SYSTEM_SUSPENSION"))
        #expect(bridgeSource.contains("BLE CONNECT deferred reason=system_suspended"))
        #expect(bridgeSource.contains("reconnectDelayAfterFailure("))
    }

    @Test func batteryPollingOnlyRunsWithoutAnActiveNotificationSubscription() {
        #expect(BluetoothBatteryPollingPolicy.interval == 300)
        #expect(BluetoothBatteryPollingPolicy.shouldPoll(
            supportsNotifications: false,
            isNotifying: false
        ))
        #expect(BluetoothBatteryPollingPolicy.shouldPoll(
            supportsNotifications: true,
            isNotifying: false
        ))
        #expect(!BluetoothBatteryPollingPolicy.shouldPoll(
            supportsNotifications: true,
            isNotifying: true
        ))
    }

    @Test func batteryRefreshIsWiredToPollingAndForegroundMetadataRefresh() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let bridgeSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/XiaomiBluetoothBridge.swift"),
            encoding: .utf8
        )

        #expect(modelSource.contains("bridge.refreshBatteryTelemetry(reason: reason.rawValue)"))
        #expect(bridgeSource.contains("BLE BATTERY polling_started"))
        #expect(bridgeSource.contains("BLE BATTERY refresh_requested"))
        #expect(bridgeSource.contains("stopBatteryPolling(reason: \"system_suspended\")"))
    }

    @Test func onlySystemWakeForcesBluetoothRecovery() {
        #expect(BluetoothWakeRecoveryPolicy.shouldForceReconnect(
            event: .systemDidWake,
            started: true
        ))
        #expect(!BluetoothWakeRecoveryPolicy.shouldForceReconnect(
            event: .screenDidWake,
            started: true
        ))
        #expect(!BluetoothWakeRecoveryPolicy.shouldForceReconnect(
            event: .systemDidWake,
            started: false
        ))
    }

    @Test func userWakeRecoversSelectedVoiceLinkBeforeTheFirstPress() {
        // A real screen wake with the user present recovers a down voice link
        // even when the automatic budget is paused.
        #expect(BluetoothWakeRecoveryPolicy.shouldRecoverSelectedVoiceLinkAfterUserWake(
            event: .screenDidWake,
            started: true,
            displayAsleep: false,
            selectedRemoteConfigured: true,
            selectedRemoteConnected: false,
            voiceLinkActive: false
        ))
        // The screen-wake notification itself is the user-present signal; the
        // display state may still lag at this point.
        #expect(BluetoothWakeRecoveryPolicy.shouldRecoverSelectedVoiceLinkAfterUserWake(
            event: .screenDidWake,
            started: true,
            displayAsleep: true,
            selectedRemoteConfigured: true,
            selectedRemoteConnected: false,
            voiceLinkActive: false
        ))
        // Clamshell wake: the system wake arrives after the display is already on.
        #expect(BluetoothWakeRecoveryPolicy.shouldRecoverSelectedVoiceLinkAfterUserWake(
            event: .systemDidWake,
            started: true,
            displayAsleep: false,
            selectedRemoteConfigured: true,
            selectedRemoteConnected: false,
            voiceLinkActive: false
        ))
        // A maintenance dark wake must not start a handshake.
        #expect(!BluetoothWakeRecoveryPolicy.shouldRecoverSelectedVoiceLinkAfterUserWake(
            event: .systemDidWake,
            started: true,
            displayAsleep: true,
            selectedRemoteConfigured: true,
            selectedRemoteConnected: false,
            voiceLinkActive: false
        ))
        // A healthy selected link is never rebuilt.
        #expect(!BluetoothWakeRecoveryPolicy.shouldRecoverSelectedVoiceLinkAfterUserWake(
            event: .screenDidWake,
            started: true,
            displayAsleep: false,
            selectedRemoteConfigured: true,
            selectedRemoteConnected: true,
            voiceLinkActive: false
        ))
        // Active audio is never interrupted.
        #expect(!BluetoothWakeRecoveryPolicy.shouldRecoverSelectedVoiceLinkAfterUserWake(
            event: .screenDidWake,
            started: true,
            displayAsleep: false,
            selectedRemoteConfigured: true,
            selectedRemoteConnected: false,
            voiceLinkActive: true
        ))
        // No Bluetooth voice target: nothing to recover.
        #expect(!BluetoothWakeRecoveryPolicy.shouldRecoverSelectedVoiceLinkAfterUserWake(
            event: .screenDidWake,
            started: true,
            displayAsleep: false,
            selectedRemoteConfigured: false,
            selectedRemoteConnected: false,
            voiceLinkActive: false
        ))
        // Not started or not a wake event: no recovery.
        #expect(!BluetoothWakeRecoveryPolicy.shouldRecoverSelectedVoiceLinkAfterUserWake(
            event: .screenDidWake,
            started: false,
            displayAsleep: false,
            selectedRemoteConfigured: true,
            selectedRemoteConnected: false,
            voiceLinkActive: false
        ))
        #expect(!BluetoothWakeRecoveryPolicy.shouldRecoverSelectedVoiceLinkAfterUserWake(
            event: .sessionDidBecomeActive,
            started: true,
            displayAsleep: false,
            selectedRemoteConfigured: true,
            selectedRemoteConnected: false,
            voiceLinkActive: false
        ))
    }

    @Test func suspendedRecoveryIsRescheduledAfterResume() {
        #expect(BluetoothSuspendedRecoveryPolicy.shouldMarkInterrupted(
            isReady: false,
            recoveryActive: true
        ))
        #expect(!BluetoothSuspendedRecoveryPolicy.shouldMarkInterrupted(
            isReady: true,
            recoveryActive: true
        ))
        #expect(!BluetoothSuspendedRecoveryPolicy.shouldMarkInterrupted(
            isReady: false,
            recoveryActive: false
        ))
        #expect(BluetoothSuspendedRecoveryPolicy.shouldReschedule(
            interrupted: true,
            shouldRun: true,
            isReady: false,
            recoveryActive: true
        ))
        #expect(!BluetoothSuspendedRecoveryPolicy.shouldReschedule(
            interrupted: false,
            shouldRun: true,
            isReady: false,
            recoveryActive: true
        ))
        #expect(!BluetoothSuspendedRecoveryPolicy.shouldReschedule(
            interrupted: true,
            shouldRun: false,
            isReady: false,
            recoveryActive: true
        ))
        #expect(!BluetoothSuspendedRecoveryPolicy.shouldReschedule(
            interrupted: true,
            shouldRun: true,
            isReady: true,
            recoveryActive: true
        ))
        #expect(!BluetoothSuspendedRecoveryPolicy.shouldReschedule(
            interrupted: true,
            shouldRun: true,
            isReady: false,
            recoveryActive: false
        ))
    }

    @Test func userWakeRecoveryIsWiredBeforeTheFirstVoicePress() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let bridgeSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/XiaomiBluetoothBridge.swift"),
            encoding: .utf8
        )

        #expect(modelSource.contains("BluetoothWakeRecoveryPolicy.shouldRecoverSelectedVoiceLinkAfterUserWake("))
        #expect(modelSource.contains("recoverSelectedBluetoothVoiceLinkAfterUserWake()"))
        #expect(modelSource.contains("if shouldRecoverUserWake {"))
        #expect(modelSource.contains("else if !changed {"))
        #expect(modelSource.contains("pendingUserWakeVoiceLinkRecoveryEvent"))
        #expect(modelSource.contains("deferred_consumed=true"))
        #expect(modelSource.contains("recoveryTrigger: .screenWake"))
        #expect(modelSource.contains("bridge.start(trigger: recoveryTrigger)"))
        #expect(bridgeSource.contains("trigger == .screenWake"))
        #expect(bridgeSource.contains("userPresent: trigger == .screenWake"))
        #expect(bridgeSource.contains("BLE RECOVERY phase=requested trigger=screen_wake"))
        #expect(bridgeSource.contains("BLE RECOVERY_RETRY trigger="))
        #expect(bridgeSource.contains("attempt=\\(recovery.attemptCount + 1)"))
        #expect(bridgeSource.contains("recoveryInterruptedBySuspension"))
        #expect(bridgeSource.contains("BLE RECOVERY phase=resumed result=scheduled"))
        #expect(bridgeSource.contains("canResumeInterruptedAttempt(at: now)"))
        #expect(bridgeSource.contains("BLE RECOVERY phase=resumed result=exhausted"))
        #expect(bridgeSource.contains("reason=recovery_active"))
    }

    @Test func sessionResumeRecoversVoiceLinkOnlyWhenNoBridgeIsReady() {
        // 同机多账户切回：有已配置的桥、一台都没就绪、没有活跃语音 → 需要主动恢复。
        #expect(BluetoothWakeRecoveryPolicy.shouldRecoverVoiceLinkAfterResume(
            started: true,
            configuredBridgeCount: 2,
            readyBridgeCount: 0,
            voiceLinkActive: false
        ))

        // 任一桥已就绪 → 完全空操作，不打断健康连接。
        #expect(!BluetoothWakeRecoveryPolicy.shouldRecoverVoiceLinkAfterResume(
            started: true,
            configuredBridgeCount: 2,
            readyBridgeCount: 1,
            voiceLinkActive: false
        ))

        // 正在进行的语音会话 → 不介入。
        #expect(!BluetoothWakeRecoveryPolicy.shouldRecoverVoiceLinkAfterResume(
            started: true,
            configuredBridgeCount: 2,
            readyBridgeCount: 0,
            voiceLinkActive: true
        ))

        // 没有已配置的桥 → 不凭空启动连接。
        #expect(!BluetoothWakeRecoveryPolicy.shouldRecoverVoiceLinkAfterResume(
            started: true,
            configuredBridgeCount: 0,
            readyBridgeCount: 0,
            voiceLinkActive: false
        ))

        // 未启动 → 不恢复。
        #expect(!BluetoothWakeRecoveryPolicy.shouldRecoverVoiceLinkAfterResume(
            started: false,
            configuredBridgeCount: 2,
            readyBridgeCount: 0,
            voiceLinkActive: false
        ))
    }

    @Test func sessionResumeRecoveryIsWiredIntoTheSystemAudioLifecycle() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )

        // 会话切回前台后必须能走到蓝牙语音链路恢复，并把触发原因写成稳定枚举。
        #expect(source.contains("BluetoothWakeRecoveryPolicy.shouldRecoverVoiceLinkAfterResume("))
        #expect(source.contains("recoverBluetoothVoiceLink(reason: \"session_activated\")"))
        #expect(source.contains("recoverBluetoothVoiceLink(reason: \"system_wake\", trigger: .systemWake)"))
        // 恢复入口不能退回成「系统唤醒专用」的旧命名。
        #expect(!source.contains("recoverBluetoothAfterSystemWake"))
        #expect(!source.contains("recoverAfterSystemWake"))
    }

    @Test func voiceKeyIntentIsWiredToAssistedRecovery() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )

        #expect(source.contains("monitor.onVoiceUsageDown ="))
        #expect(source.contains("handleHIDVoiceUsageDown(profileID:"))
        #expect(source.contains("bridge.reconnectNow(trigger: .voiceKey)"))
        #expect(source.contains("VOICE KEY reconnect_requested reason=voice_link_down"))
    }

    @Test func everyBridgeFirstReadyReappliesHIDMappingsButDuplicateReadyDoesNot() {
        #expect(BridgeAppModel.shouldReapplyHIDSettings(
            previousState: nil,
            currentState: .ready("first")
        ))
        #expect(BridgeAppModel.shouldReapplyHIDSettings(
            previousState: .connecting,
            currentState: .ready("first")
        ))
        #expect(!BridgeAppModel.shouldReapplyHIDSettings(
            previousState: .ready("first"),
            currentState: .ready("duplicate")
        ))
        #expect(!BridgeAppModel.shouldReapplyHIDSettings(
            previousState: .ready("first"),
            currentState: .reconnecting
        ))
        #expect(BridgeAppModel.shouldReapplyHIDSettings(
            previousState: .reconnecting,
            currentState: .ready("reconnected")
        ))

        let firstBridgeState = BluetoothBridgeState.ready("first")
        let secondBridgePreviousState: BluetoothBridgeState? = nil
        #expect(BridgeAppModel.shouldReapplyHIDSettings(
            previousState: secondBridgePreviousState,
            currentState: .ready("second")
        ))
        #expect(firstBridgeState == .ready("first"))
    }

    @Test func missingHIDServiceUsesFiniteReadyOnlyRecoveryDelays() {
        let delays = (0 ... 5).map {
            HIDMappingRecoveryPolicy.retryDelay(
                forAttempt: $0,
                started: true,
                readyBridgeCount: 1,
                hasMatchingServices: false
            )
        }

        #expect(delays == [0.5, 1, 2, 4, 8, nil])
        #expect(HIDMappingRecoveryPolicy.retryDelay(
            forAttempt: 0,
            started: false,
            readyBridgeCount: 1,
            hasMatchingServices: false
        ) == nil)
        #expect(HIDMappingRecoveryPolicy.retryDelay(
            forAttempt: 0,
            started: true,
            readyBridgeCount: 0,
            hasMatchingServices: false
        ) == nil)
        #expect(HIDMappingRecoveryPolicy.retryDelay(
            forAttempt: 0,
            started: true,
            readyBridgeCount: 1,
            hasMatchingServices: true
        ) == nil)
    }

    /// 设备匹配先于 HID 服务可枚举：这一次失败发生时蓝牙桥可能还没回到 ready，
    /// 但设备已经匹配本身就是它在位的证据，重试不能因此被丢掉。
    @Test func deviceVerificationRetryDoesNotRequireAReadyBridge() {
        let delays = (0 ... 5).map {
            HIDMappingRecoveryPolicy.deviceVerificationRetryDelay(
                forAttempt: $0,
                started: true,
                hasMatchingServices: false
            )
        }

        #expect(delays == [0.5, 1, 2, 4, 8, nil])
        #expect(HIDMappingRecoveryPolicy.deviceVerificationRetryDelay(
            forAttempt: 0,
            started: false,
            hasMatchingServices: false
        ) == nil)
        // 服务已经能枚举出来时不需要重试，否则会无谓重启整套 HID 监视。
        #expect(HIDMappingRecoveryPolicy.deviceVerificationRetryDelay(
            forAttempt: 0,
            started: true,
            hasMatchingServices: true
        ) == nil)
    }

    /// 小米 2 Pro 现场：服务都在，但系统瞬时多枚举出一份重复服务，写入后回读不一致。
    /// 这类失败必须也进入有限退避重试，否则一次失败就让整场会话不接管按键。
    /// 与 `deviceVerificationRetryDelay` 的区别是**不能**用 `hasMatchingServices` 当门槛。
    @Test func verificationFailureRetriesEvenWhenServicesExist() {
        let delays = (0 ... 5).map {
            HIDMappingRecoveryPolicy.verificationFailedRetryDelay(
                forAttempt: $0,
                started: true
            )
        }

        #expect(delays == [0.5, 1, 2, 4, 8, nil])
        #expect(HIDMappingRecoveryPolicy.verificationFailedRetryDelay(
            forAttempt: 0,
            started: false
        ) == nil)
        // 负索引与越界都必须收敛，不能无限重试。
        #expect(HIDMappingRecoveryPolicy.verificationFailedRetryDelay(
            forAttempt: -1,
            started: true
        ) == nil)
    }

    /// 2.0.12 现场：唤醒后蓝牙没有发生 ready 跃迁，`applyHIDSettings` 不会执行，
    /// 语音键保持原始 F5。唤醒本身必须触发一次有界补写，且不依赖蓝牙状态；
    /// 屏幕唤醒、睡前挂起和应用停止都不应排程。
    @Test func userVisibleWakeReappliesVoiceKeyMappingWithoutABluetoothTransition() {
        #expect(VoiceFunctionMappingWakeRecoveryPolicy.shouldSchedule(
            event: .screenDidWake,
            started: true,
            customMappingEnabled: true,
            isSuspended: false,
            displayAsleep: false
        ))
        // 睡眠期间的维护性暗唤醒不点亮屏幕：现场 5 小时里有 503 次 system_did_wake、
        // 只有 12 次 screen_did_wake，不能让整夜产生上千次空写。
        #expect(!VoiceFunctionMappingWakeRecoveryPolicy.shouldSchedule(
            event: .systemDidWake,
            started: true,
            customMappingEnabled: true,
            isSuspended: false,
            displayAsleep: true
        ))
        // 屏幕已经点亮时（合盖接外显）systemDidWake 仍然是有效触发。
        #expect(VoiceFunctionMappingWakeRecoveryPolicy.shouldSchedule(
            event: .systemDidWake,
            started: true,
            customMappingEnabled: true,
            isSuspended: false,
            displayAsleep: false
        ))
        #expect(!VoiceFunctionMappingWakeRecoveryPolicy.shouldSchedule(
            event: .systemDidWake,
            started: false,
            customMappingEnabled: true,
            isSuspended: false,
            displayAsleep: false
        ))
        #expect(!VoiceFunctionMappingWakeRecoveryPolicy.shouldSchedule(
            event: .screenDidWake,
            started: true,
            customMappingEnabled: false,
            isSuspended: false,
            displayAsleep: false
        ))
        #expect(!VoiceFunctionMappingWakeRecoveryPolicy.shouldSchedule(
            event: .systemWillSleep,
            started: true,
            customMappingEnabled: true,
            isSuspended: false,
            displayAsleep: false
        ))
        #expect(!VoiceFunctionMappingWakeRecoveryPolicy.shouldSchedule(
            event: .screenDidSleep,
            started: true,
            customMappingEnabled: true,
            isSuspended: false,
            displayAsleep: true
        ))

        let delays = (0 ... 4).map {
            VoiceFunctionMappingWakeRecoveryPolicy.retryDelay(
                forAttempt: $0,
                started: true
            )
        }
        #expect(delays == [0.5, 2, 5, 10, nil])
        #expect(VoiceFunctionMappingWakeRecoveryPolicy.retryDelay(
            forAttempt: 0,
            started: false
        ) == nil)
        #expect(VoiceFunctionMappingWakeRecoveryPolicy.retryDelay(
            forAttempt: -1,
            started: true
        ) == nil)
    }

    @Test func mappingRecoveryWaitsForUnlockAfterDisplayWake() {
        let sequences: [[SystemAudioLifecycleEvent]] = [
            [.sessionDidResignActive, .sessionDidBecomeActive],
            [.sessionDidResignActive, .screenDidSleep, .screenDidWake, .sessionDidBecomeActive],
            [.screenDidSleep, .sessionDidResignActive, .sessionDidBecomeActive, .screenDidWake],
            [.sessionDidResignActive, .systemWillSleep, .screenDidSleep,
             .systemDidWake, .screenDidWake, .sessionDidBecomeActive],
        ]
        for events in sequences {
            var state = SystemAudioSuspensionState()
            var scheduled: [SystemAudioLifecycleEvent] = []
            for event in events {
                state.apply(event)
                if VoiceFunctionMappingWakeRecoveryPolicy.shouldSchedule(
                    event: event,
                    started: true,
                    customMappingEnabled: true,
                    isSuspended: state.isSuspended,
                    displayAsleep: state.reasons.contains(.screenSleeping)
                ) {
                    scheduled.append(event)
                }
            }
            #expect(scheduled == Array(events.suffix(1)), "events=\(events)")
        }
    }

    @Test func sessionActivationRequiresVisibleDisplayAndEnabledMapping() {
        for (started, enabled, asleep) in [(true, true, true), (false, true, false), (true, false, false)] {
            #expect(!VoiceFunctionMappingWakeRecoveryPolicy.shouldSchedule(
                event: .sessionDidBecomeActive,
                started: started,
                customMappingEnabled: enabled,
                isSuspended: false,
                displayAsleep: asleep
            ))
        }
    }

    /// 唤醒补写必须接在系统生命周期入口上，且早于 `changed` 早退；
    /// 否则没有配对睡眠事件的唤醒仍然不会写回语音键映射。
    @Test func systemWakeVoiceMappingReapplyIsWiredIntoTheLifecycle() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )

        #expect(source.contains("VoiceFunctionMappingWakeRecoveryPolicy.shouldSchedule("))
        // 必须把显示器是否睡眠传进去，否则暗唤醒也会排程。
        #expect(source.contains("displayAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0"))
        #expect(source.contains("scheduleVoiceFunctionMappingWakeRecovery()"))
        #expect(source.contains("VOICE FN MAPPING wake_recovery phase=scheduled"))
        #expect(source.contains("cancelVoiceFunctionMappingWakeRecovery(reason: \"app_stop\")"))
        // 语音进行中不得改写映射，否则可能打断已经按住的 Fn。
        #expect(source.contains("cancelVoiceFunctionMappingWakeRecovery(reason: \"voice_active\")"))
    }

    @Test func generationAndPhaseRejectStaleCallbacks() {
        let phase = BluetoothLifecyclePhase.connecting(1)
        #expect(phase.acceptsDidConnect(generation: 1))
        #expect(phase.acceptsDidFailToConnect(generation: 1))
        #expect(phase.acceptsDisconnect(generation: 1))
        #expect(!phase.acceptsDisconnect(generation: 2))
        #expect(!phase.acceptsDidConnect(generation: 2))
        #expect(BluetoothLifecyclePhase.disconnecting(1)
            .acceptsDidFailToConnect(generation: 1))
    }

    @Test func initializationCapabilitiesAndReadyAreDistinct() {
        #expect(BluetoothLifecyclePhase.discovering(1)
            .acceptsInitializationCallback(generation: 1))
        #expect(!BluetoothLifecyclePhase.discovering(1)
            .acceptsCapabilities(generation: 1))
        #expect(BluetoothLifecyclePhase.awaitingCapabilities(1)
            .acceptsCapabilities(generation: 1))
        #expect(!BluetoothLifecyclePhase.awaitingCapabilities(1)
            .acceptsProtocolData(generation: 1))
        #expect(BluetoothLifecyclePhase.ready(1)
            .acceptsProtocolData(generation: 1))
    }

    @Test func automaticReconnectBackoffDoublesAndCapsAtSixtySeconds() {
        var policy = BluetoothReconnectPolicy()

        let delays = (0 ..< 7).map { _ in
            policy.nextAutomaticDelay(
                bypassCachedTarget: false,
                jitterUnit: 0.5
            )
        }

        #expect(delays == [3, 6, 12, 24, 48, 60, 60])
        #expect(policy.consecutiveFailureCount == 7)
    }

    @Test func flappingShortLivedConnectionsKeepBackoffGrowing() {
        // 现场回归（2026-12-16 夜间日志）：ATVV 通道与 HID monitor 对同一台遥控器
        // 互相挤下线，每 5-12 秒一轮「连接成功→断开」。旧实现把退避清零挂在
        // CAPS 成功的那一刻，于是每轮都被当成一次成功，指数退避从未生效
        // （实测 300-670 轮/小时，整夜把 wifibt 唤醒上千次）。
        // 修复后的契约：只有活过稳定窗口的连接才能在断开时清零计数；
        // 短命连接必须让计数继续滚雪球。
        var policy = BluetoothReconnectPolicy()
        var uptime: TimeInterval = 1000

        let delays = (0 ..< 6).map { _ in
            uptime += 2
            policy.markConnected(at: uptime)
            uptime += 2
            let stable = policy.markDisconnected(at: uptime)
            #expect(!stable)
            return policy.nextAutomaticDelay(
                bypassCachedTarget: false,
                jitterUnit: 0.5
            )
        }

        #expect(delays == [3, 6, 12, 24, 48, 60])
        #expect(policy.consecutiveFailureCount == 6)
    }

    @Test func stableConnectionResetsBackoffWhenItEnds() {
        var policy = BluetoothReconnectPolicy()
        _ = policy.nextAutomaticDelay(bypassCachedTarget: false, jitterUnit: 0.5)
        _ = policy.nextAutomaticDelay(bypassCachedTarget: false, jitterUnit: 0.5)
        #expect(policy.consecutiveFailureCount == 2)

        policy.markConnected(at: 100)
        let stable = policy.markDisconnected(at: 100 + policy.connectionStabilityWindow + 1)
        #expect(stable)
        #expect(policy.consecutiveFailureCount == 0)

        let delay = policy.nextAutomaticDelay(bypassCachedTarget: false, jitterUnit: 0.5)
        #expect(delay == 3)
    }

    @Test func automaticReconnectJitterIsBoundedAndDeterministicForTests() {
        var firstLowJitterPolicy = BluetoothReconnectPolicy()
        var firstHighJitterPolicy = BluetoothReconnectPolicy()
        var lowJitterPolicy = BluetoothReconnectPolicy()
        var highJitterPolicy = BluetoothReconnectPolicy()
        var cappedLowJitterPolicy = BluetoothReconnectPolicy()
        var cappedHighJitterPolicy = BluetoothReconnectPolicy()

        let firstLowDelay = firstLowJitterPolicy.nextAutomaticDelay(
            bypassCachedTarget: false,
            jitterUnit: 0
        )
        let firstHighDelay = firstHighJitterPolicy.nextAutomaticDelay(
            bypassCachedTarget: false,
            jitterUnit: 1
        )
        _ = lowJitterPolicy.nextAutomaticDelay(bypassCachedTarget: false, jitterUnit: 0.5)
        _ = highJitterPolicy.nextAutomaticDelay(bypassCachedTarget: false, jitterUnit: 0.5)

        let lowDelay = lowJitterPolicy.nextAutomaticDelay(
            bypassCachedTarget: false,
            jitterUnit: 0
        )
        let highDelay = highJitterPolicy.nextAutomaticDelay(
            bypassCachedTarget: false,
            jitterUnit: 1
        )
        for _ in 0 ..< 5 {
            _ = cappedLowJitterPolicy.nextAutomaticDelay(
                bypassCachedTarget: false,
                jitterUnit: 0.5
            )
            _ = cappedHighJitterPolicy.nextAutomaticDelay(
                bypassCachedTarget: false,
                jitterUnit: 0.5
            )
        }
        let cappedLowDelay = cappedLowJitterPolicy.nextAutomaticDelay(
            bypassCachedTarget: false,
            jitterUnit: 0
        )
        let cappedHighDelay = cappedHighJitterPolicy.nextAutomaticDelay(
            bypassCachedTarget: false,
            jitterUnit: 1
        )

        #expect(abs(firstLowDelay - 2.7) < 0.000_001)
        #expect(abs(firstHighDelay - 3.3) < 0.000_001)
        #expect(abs(lowDelay - 5.4) < 0.000_001)
        #expect(abs(highDelay - 6.6) < 0.000_001)
        #expect(abs(cappedLowDelay - 54) < 0.000_001)
        #expect(abs(cappedHighDelay - 60) < 0.000_001)
    }

    @Test func failedCachedTargetIsBypassedBetweenProbesOrUntilReset() {
        var policy = BluetoothReconnectPolicy()
        #expect(policy.allowsCachedTargetRetrieval)

        let delay = policy.nextAutomaticDelay(
            bypassCachedTarget: true,
            jitterUnit: 0.5
        )

        #expect(delay == 3)
        #expect(!policy.allowsCachedTargetRetrieval)
        _ = policy.nextAutomaticDelay(bypassCachedTarget: false, jitterUnit: 0.5)
        #expect(!policy.allowsCachedTargetRetrieval)

        policy.reset()

        #expect(policy.consecutiveFailureCount == 0)
        #expect(policy.allowsCachedTargetRetrieval)
        #expect(policy.nextAutomaticDelay(
            bypassCachedTarget: false,
            jitterUnit: 0.5
        ) == 3)
    }

    @Test func cachedTargetProbeRecoversAfterTransientWakeFailureWithoutResettingBackoff() {
        var policy = BluetoothReconnectPolicy()
        let initialProbe = policy.shouldRetrieveCachedTarget(at: 0)
        #expect(initialProbe)
        _ = policy.nextAutomaticDelay(bypassCachedTarget: true, jitterUnit: 0.5, uptime: 8)

        let beforeCooldown = policy.shouldRetrieveCachedTarget(at: 67.999)
        let afterCooldown = policy.shouldRetrieveCachedTarget(at: 68)
        let duplicateProbe = policy.shouldRetrieveCachedTarget(at: 68)
        #expect(!beforeCooldown)
        #expect(afterCooldown)
        #expect(!duplicateProbe)
        #expect(!policy.allowsCachedTargetRetrieval)
        #expect(policy.consecutiveFailureCount == 1)

        // An offline device keeps the existing backoff after the probe fails.
        let delay = policy.nextAutomaticDelay(bypassCachedTarget: true, jitterUnit: 0.5, uptime: 76)
        #expect(delay == 6)
        let beforeSecondCooldown = policy.shouldRetrieveCachedTarget(at: 135.999)
        let afterSecondCooldown = policy.shouldRetrieveCachedTarget(at: 136)
        #expect(!beforeSecondCooldown)
        #expect(afterSecondCooldown)
        #expect(policy.consecutiveFailureCount == 2)
    }

    @Test func repeatedScanFailuresCannotPermanentlyDisableCachedTargetProbes() {
        var policy = BluetoothReconnectPolicy()
        _ = policy.nextAutomaticDelay(bypassCachedTarget: true, jitterUnit: 0.5, uptime: 8)
        for attempt in 1...38 {
            let uptime = 8 + Double(attempt) * 80
            let probe = policy.shouldRetrieveCachedTarget(at: uptime)
            let duplicate = policy.shouldRetrieveCachedTarget(at: uptime)
            #expect(probe)
            #expect(!duplicate)
            _ = policy.nextAutomaticDelay(bypassCachedTarget: false, jitterUnit: 0.5, uptime: uptime)
        }
        #expect(policy.consecutiveFailureCount == 39)
        #expect(!policy.allowsCachedTargetRetrieval)
        #expect(BluetoothScanRecoveryPolicy.shouldStartScanTimeout(
            hasSavedTarget: true
        ))
        policy.reset()
        let manualProbe = policy.shouldRetrieveCachedTarget(at: 0)
        #expect(manualProbe)
        #expect(policy.consecutiveFailureCount == 0)
    }

    @Test func cachedProbeIsWiredToTheProductionDiscoveryPath() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent(
            "Sources/RemoteMic/XiaomiBluetoothBridge.swift"
        ), encoding: .utf8)
        #expect(source.contains("reconnectPolicy.shouldRetrieveCachedTarget(at: ProcessInfo.processInfo.systemUptime)"))
        #expect(source.contains("reason=cached_target_cooldown_elapsed"))
    }

    @Test func scanTimeoutStartsForEverySavedTarget() {
        // 没有已保存身份是首次发现，保持持续扫描；有已保存身份就必须有窗口，
        // 让唤醒后可能失效的缓存直连重新走发现（含系统已连接候选）。
        #expect(!BluetoothScanRecoveryPolicy.shouldStartScanTimeout(hasSavedTarget: false))
        #expect(BluetoothScanRecoveryPolicy.shouldStartScanTimeout(hasSavedTarget: true))
        #expect(BluetoothScanRecoveryPolicy.scanWindow > 0)
    }

    @Test func scanRecoveryIsWiredWithoutTheCachedTargetGate() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent(
            "Sources/RemoteMic/XiaomiBluetoothBridge.swift"
        ), encoding: .utf8)
        #expect(!source.contains("VoiceRemoteDiscoveryPolicy.shouldQuerySystemConnectedCandidates"))
        #expect(source.contains("VoiceRemoteDiscovery.run(retrieveCachedTarget:"))
        #expect(source.contains("central.retrieveConnectedPeripherals(withServices: [serviceUUID])"))
        #expect(source.contains("BluetoothScanRecoveryPolicy.handleTimeout("))
        #expect(source.contains("result=retrying reason=scan_window_expired"))
        #expect(source.contains("self.scheduleReconnect()"))
        #expect(source.contains("discoveryOperationID = PublicDiagnosticEvent.newOperationID()"))
        #expect(source.contains("BLE DISCOVERY operation_id="))
        #expect(source.contains("BLE SCAN TIMEOUT operation_id="))
        #expect(source.contains("BLE READY operation_id="))
    }

    @Test(arguments: [false, true])
    func discoveryUsesSystemTargetAfterCacheMissOrRejection(cachedPresent: Bool) {
        let target = UUID()
        let other = UUID()
        var events: [String] = []
        var adopted: UUID?
        VoiceRemoteDiscovery.run(retrieveCachedTarget: {
            events.append("cache")
            return cachedPresent ? other : nil
        }, retrieveConnectedCandidates: {
            events.append("system")
            return [other, target]
        }, adopt: { candidate, source in
            events.append(source.rawValue)
            let decision = VoiceRemoteAdmission.decide(
                identifier: candidate,
                targetIdentifier: target,
                advertisesVoiceService: true,
                name: "MI RC",
                advertisedName: nil
            )
            if decision.isAdopted { adopted = candidate }
            return decision.isAdopted
        }, startScan: {
            events.append("scan")
        })
        var expected = ["cache"]
        if cachedPresent { expected.append("target_identifier") }
        expected += ["system", "connected_peripheral", "connected_peripheral"]
        #expect(events == expected)
        #expect(adopted == target)
    }

    @Test func adoptedCacheSkipsSystemQueryAndScan() {
        var events: [String] = []
        VoiceRemoteDiscovery.run(retrieveCachedTarget: {
            events.append("cache")
            return 1
        }, retrieveConnectedCandidates: {
            events.append("system")
            return [2]
        }, adopt: { candidate, source in
            events.append(source.rawValue)
            return candidate == 1
        }, startScan: {
            events.append("scan")
        })
        #expect(events == ["cache", "target_identifier"])
    }

    @Test(arguments: [false, true])
    func missingSystemTargetStartsScan(hasOtherCandidate: Bool) {
        let target = UUID()
        var events: [String] = []
        VoiceRemoteDiscovery.run(retrieveCachedTarget: {
            events.append("cache")
            return Optional<UUID>.none
        }, retrieveConnectedCandidates: {
            events.append("system")
            return hasOtherCandidate ? [UUID()] : []
        }, adopt: { candidate, _ in
            events.append("admission")
            return VoiceRemoteAdmission.decide(
                identifier: candidate,
                targetIdentifier: target,
                advertisesVoiceService: true,
                name: "MI RC",
                advertisedName: nil
            ).isAdopted
        }, startScan: {
            events.append("scan")
        })
        #expect(events == (hasOtherCandidate
            ? ["cache", "system", "admission", "scan"]
            : ["cache", "system", "scan"]))
    }

    @Test func expiredScanRetriesWithBackoffThenDiscoversAgain() {
        var phase = BluetoothLifecyclePhase.scanning(1)
        var reconnect = BluetoothReconnectPolicy()
        var delays: [TimeInterval] = []
        var events: [String] = []
        for generation in UInt64(1) ... UInt64(2) {
            VoiceRemoteDiscovery.run(retrieveCachedTarget: { Optional<Int>.none }, retrieveConnectedCandidates: {
                events.append("system")
                return []
            }, adopt: { _, _ in false }, startScan: {
                events.append("scan")
            })
            BluetoothScanRecoveryPolicy.handleTimeout(
                lifecycle: phase, generation: generation, shouldRun: true, isSystemSuspended: false
            ) {
                events.append("retry")
                delays.append(reconnect.nextAutomaticDelay(bypassCachedTarget: false, jitterUnit: 0.5))
                phase = .waitingReconnect(generation)
            }
            // An already queued callback must become ineffective after the phase changes.
            BluetoothScanRecoveryPolicy.handleTimeout(
                lifecycle: phase, generation: generation, shouldRun: true, isSystemSuspended: false
            ) {
                events.append("duplicate_retry")
            }
            phase = .scanning(generation + 1)
        }
        #expect(events == ["system", "scan", "retry", "system", "scan", "retry"])
        #expect(delays == [3, 6])
        #expect(reconnect.consecutiveFailureCount == 2)
    }

    @Test func scanTimeoutCannotRetryAfterConnectionCancellationOrGenerationChange() {
        let states: [(BluetoothLifecyclePhase, Bool, Bool)] = [
            (.connecting(1), true, false),
            (.discovering(1), true, false),
            (.ready(1), true, false),
            (.scanning(2), true, false),
            (.stopped, false, false),
            (.scanning(1), true, true),
        ]
        var retries = 0
        for (phase, shouldRun, suspended) in states {
            BluetoothScanRecoveryPolicy.handleTimeout(
                lifecycle: phase, generation: 1, shouldRun: shouldRun, isSystemSuspended: suspended
            ) {
                retries += 1
            }
        }
        #expect(retries == 0)
    }

    @Test func scanWindowExpiresOnlyTheCurrentScanningAttempt() {
        let generation: UInt64 = 11
        #expect(BluetoothScanRecoveryPolicy.scanWindow > 0)
        #expect(BluetoothScanRecoveryPolicy.shouldExpireScan(
            lifecycle: .scanning(generation),
            generation: generation,
            shouldRun: true,
            isSystemSuspended: false
        ))
        // 已经连上（进入 discovering）时窗口作废。
        #expect(!BluetoothScanRecoveryPolicy.shouldExpireScan(
            lifecycle: .discovering(generation),
            generation: generation,
            shouldRun: true,
            isSystemSuspended: false
        ))
        // 旧 generation 的窗口不能终结新一轮 attempt。
        #expect(!BluetoothScanRecoveryPolicy.shouldExpireScan(
            lifecycle: .scanning(generation + 1),
            generation: generation,
            shouldRun: true,
            isSystemSuspended: false
        ))
        #expect(!BluetoothScanRecoveryPolicy.shouldExpireScan(
            lifecycle: .scanning(generation),
            generation: generation,
            shouldRun: false,
            isSystemSuspended: false
        ))
        // 系统挂起期间不结束 attempt（休眠期间暂停扫描与重连）。
        #expect(!BluetoothScanRecoveryPolicy.shouldExpireScan(
            lifecycle: .scanning(generation),
            generation: generation,
            shouldRun: true,
            isSystemSuspended: true
        ))
    }

    @Test func connectGateNamesEverySkipReason() {
        let generation: UInt64 = 21
        func reason(
            shouldRun: Bool = true,
            suspended: Bool = false,
            sameCentral: Bool = true,
            hasPeripheral: Bool = false,
            lifecycle: BluetoothLifecyclePhase = .scanning(21)
        ) -> String? {
            BluetoothConnectGate.skipReason(
                shouldRun: shouldRun,
                isSystemSuspended: suspended,
                isSameCentral: sameCentral,
                hasPeripheral: hasPeripheral,
                lifecycle: lifecycle,
                generation: generation
            )
        }

        // 只有全部满足才允许连接。
        #expect(reason() == nil)
        // 每条前置条件都必须能被单独指名，否则日志仍然无法二分。
        #expect(reason(shouldRun: false) == "not_running")
        #expect(reason(suspended: true) == "system_suspended")
        #expect(reason(sameCentral: false) == "central_replaced")
        #expect(reason(hasPeripheral: true) == "peripheral_busy")
        // 阶段不对时要带上阶段名：connecting（已有连接在飞）与 ready（已经连上）不是一回事。
        #expect(reason(lifecycle: .connecting(generation)) == "lifecycle_connecting")
        #expect(reason(lifecycle: .ready(generation)) == "lifecycle_ready")
        #expect(reason(lifecycle: .waitingReconnect(generation)) == "lifecycle_waiting_reconnect")
        // 旧 generation 的扫描不算本轮的扫描。
        #expect(reason(lifecycle: .scanning(generation + 1)) == "lifecycle_scanning")
    }

    @Test func scanCannotRestartAfterLifecycleLeftScanning() {
        let generation: UInt64 = 21
        #expect(BluetoothScanRecoveryPolicy.canStartScan(
            lifecycle: .scanning(generation),
            generation: generation
        ))
        // 采纳候选时 connect() 若被前置条件跳过，发现流程仍会走到 startScan；
        // 此时不能再开扫描，否则 state 与 lifecycle 分叉。
        #expect(!BluetoothScanRecoveryPolicy.canStartScan(
            lifecycle: .connecting(generation),
            generation: generation
        ))
        #expect(!BluetoothScanRecoveryPolicy.canStartScan(
            lifecycle: .scanning(generation + 1),
            generation: generation
        ))
        #expect(!BluetoothScanRecoveryPolicy.canStartScan(
            lifecycle: .stopped,
            generation: generation
        ))
    }

    @Test func adoptionReportsWhetherTheConnectionActuallyStarted() throws {
        // `adopt()` 是私有的，且依赖真实 CBPeripheral，纯测试够不到；但「没发起连接不能
        // 报成已采纳」这条契约必须有人守，否则下次重构很容易又退回无条件 return true。
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent(
            "Sources/RemoteMic/XiaomiBluetoothBridge.swift"
        ), encoding: .utf8)
        #expect(source.contains("return connect("))
        #expect(source.contains("BluetoothConnectGate.skipReason("))
        #expect(source.contains("BLE CONNECT skipped"))
        #expect(source.contains("BluetoothScanRecoveryPolicy.canStartScan("))
        #expect(source.contains("BLE CANDIDATES FILTERED"))
        #expect(source.contains("BLE ADOPT IGNORED"))
    }

    @Test func poweredOffCancelsWaitingReconnectUntilBluetoothReturns() {
        let generation: UInt64 = 7
        let poweredOff = BluetoothCentralRecoveryPolicy.transition(
            from: .waitingReconnect(generation),
            generation: generation,
            event: .poweredOff,
            shouldRun: true
        )

        #expect(poweredOff == BluetoothCentralRecoveryTransition(
            phase: .waitingBluetoothPower(generation),
            shouldCancelScheduledReconnect: true,
            shouldDiscover: false,
            shouldStartFreshConnectionCycle: false,
            shouldReleaseCentral: false
        ))

        let poweredOn = BluetoothCentralRecoveryPolicy.transition(
            from: poweredOff.phase,
            generation: generation,
            event: .poweredOn,
            shouldRun: true
        )

        #expect(poweredOn == BluetoothCentralRecoveryTransition(
            phase: .stopped,
            shouldCancelScheduledReconnect: true,
            shouldDiscover: false,
            shouldStartFreshConnectionCycle: true,
            shouldReleaseCentral: false
        ))
    }

    @Test func resettingOrDirectPowerRecoveryClearsTheCapturedWait() {
        let generation: UInt64 = 9
        let resetting = BluetoothCentralRecoveryPolicy.transition(
            from: .waitingReconnect(generation),
            generation: generation,
            event: .resetting,
            shouldRun: true
        )
        let poweredOn = BluetoothCentralRecoveryPolicy.transition(
            from: .waitingReconnect(generation),
            generation: generation,
            event: .poweredOn,
            shouldRun: true
        )

        #expect(resetting == BluetoothCentralRecoveryTransition(
            phase: .waitingBluetoothPower(generation),
            shouldCancelScheduledReconnect: true,
            shouldDiscover: false,
            shouldStartFreshConnectionCycle: false,
            shouldReleaseCentral: false
        ))
        #expect(poweredOn == BluetoothCentralRecoveryTransition(
            phase: .stopped,
            shouldCancelScheduledReconnect: true,
            shouldDiscover: false,
            shouldStartFreshConnectionCycle: true,
            shouldReleaseCentral: false
        ))
    }

    @Test func stoppedBridgeReleasesTheRetainedManagerAcrossPowerChanges() {
        let generation: UInt64 = 10

        for event in [BluetoothCentralRecoveryEvent.poweredOff, .resetting, .poweredOn] {
            let transition = BluetoothCentralRecoveryPolicy.transition(
                from: .disconnecting(generation),
                generation: generation,
                event: event,
                shouldRun: false
            )

            #expect(transition == BluetoothCentralRecoveryTransition(
                phase: .stopped,
                shouldCancelScheduledReconnect: true,
                shouldDiscover: false,
                shouldStartFreshConnectionCycle: false,
                shouldReleaseCentral: true
            ))
        }
    }

    @Test func unavailableBluetoothCancelsAWaitingReconnectAndReleasesTheManager() {
        let generation: UInt64 = 12

        for event in [BluetoothCentralRecoveryEvent.unauthorized, .unsupported] {
            let transition = BluetoothCentralRecoveryPolicy.transition(
                from: .waitingReconnect(generation),
                generation: generation,
                event: event,
                shouldRun: true
            )

            #expect(transition == BluetoothCentralRecoveryTransition(
                phase: .stopped,
                shouldCancelScheduledReconnect: true,
                shouldDiscover: false,
                shouldStartFreshConnectionCycle: false,
                shouldReleaseCentral: true
            ))
        }
    }

    @Test func freshCycleBoundaryRejectsCallbacksFromTheFinishedAttempt() {
        let finishedGeneration: UInt64 = 11
        let recovery = BluetoothCentralRecoveryPolicy.transition(
            from: .waitingReconnect(finishedGeneration),
            generation: finishedGeneration,
            event: .poweredOn,
            shouldRun: true
        )

        #expect(recovery.shouldStartFreshConnectionCycle)
        #expect(!recovery.shouldDiscover)

        let freshPhase = BluetoothLifecyclePhase.scanning(finishedGeneration + 1)
        #expect(!freshPhase.acceptsDidConnect(generation: finishedGeneration))
        #expect(!freshPhase.acceptsDidFailToConnect(generation: finishedGeneration))
        #expect(!freshPhase.acceptsDisconnect(generation: finishedGeneration))
    }

    @Test func microphoneRequiresConfirmed16kReadySession() {
        #expect(!ATVVSessionGate.canOpenMicrophone(
            phase: .awaitingCapabilities(1),
            generation: 1,
            capabilitiesConfirmed: true,
            sampleRate: 16_000
        ))
        #expect(!ATVVSessionGate.canOpenMicrophone(
            phase: .ready(1),
            generation: 1,
            capabilitiesConfirmed: false,
            sampleRate: 16_000
        ))
        #expect(!ATVVSessionGate.canOpenMicrophone(
            phase: .ready(1),
            generation: 1,
            capabilitiesConfirmed: true,
            sampleRate: 8_000
        ))
        #expect(ATVVSessionGate.canOpenMicrophone(
            phase: .ready(1),
            generation: 1,
            capabilitiesConfirmed: true,
            sampleRate: 16_000
        ))
    }

    @Test func directRemoteStreamIsAllowedUnlessAHostOpenWasJustCancelled() {
        let now = Date(timeIntervalSince1970: 1_000)

        #expect(ATVVSessionGate.cancelledOpenDate(
            microphoneOpened: false,
            streaming: false,
            now: now
        ) == nil)
        #expect(ATVVSessionGate.cancelledOpenDate(
            microphoneOpened: true,
            streaming: true,
            now: now
        ) == nil)

        let cancelledAt = ATVVSessionGate.cancelledOpenDate(
            microphoneOpened: true,
            streaming: false,
            now: now
        )
        #expect(cancelledAt == now)
        #expect(ATVVSessionGate.shouldIgnoreStreamAfterCancelledOpen(
            cancelledAt: cancelledAt,
            now: now.addingTimeInterval(1)
        ))
        #expect(!ATVVSessionGate.shouldIgnoreStreamAfterCancelledOpen(
            cancelledAt: nil,
            now: now
        ))
        #expect(!ATVVSessionGate.shouldIgnoreStreamAfterCancelledOpen(
            cancelledAt: cancelledAt,
            now: now.addingTimeInterval(2)
        ))
    }

    @Test func nameMatcherAcceptsApprovedCandidateNames() {
        #expect(XiaomiVoiceRemoteNameMatcher.matches("MI RC"))
        #expect(XiaomiVoiceRemoteNameMatcher.matches("mi rc"))
        #expect(XiaomiVoiceRemoteNameMatcher.matches("  MI RC  "))
        #expect(XiaomiVoiceRemoteNameMatcher.matches("Xiaomi Bluetooth Remote 2"))
        #expect(XiaomiVoiceRemoteNameMatcher.matches("xiaomi bluetooth remote 2"))
        #expect(XiaomiVoiceRemoteNameMatcher.matches("Xiaomi Bluetooth Remote 2 Pro"))
        #expect(XiaomiVoiceRemoteNameMatcher.matches("xiaomi bluetooth remote 2 pro"))
        #expect(XiaomiVoiceRemoteNameMatcher.matches("小米蓝牙语音遥控器"))
        #expect(XiaomiVoiceRemoteNameMatcher.matches(" 小米蓝牙语音遥控器 "))
    }

    @Test func nameMatcherRejectsBlankNilAndSimilarNonTargetNames() {
        #expect(!XiaomiVoiceRemoteNameMatcher.matches(nil))
        #expect(!XiaomiVoiceRemoteNameMatcher.matches(""))
        #expect(!XiaomiVoiceRemoteNameMatcher.matches("   "))
        #expect(!XiaomiVoiceRemoteNameMatcher.matches("Mi Mouse"))
        #expect(!XiaomiVoiceRemoteNameMatcher.matches("小米蓝牙遥控器"))
        #expect(!XiaomiVoiceRemoteNameMatcher.matches("MI RC2"))
        #expect(!XiaomiVoiceRemoteNameMatcher.matches("小米"))
    }

    @Test func remoteIdentityFingerprintMatchesTheHIDUniqueIDFormat() throws {
        let identifier = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000000"))
        #expect(RemoteIdentityFingerprint.fingerprint(for: identifier) ==
            "12b9377cbe7e5c94e8a70d9d23929523d14afa954793130f8a3959c7b849aca8")
    }

    @Test func remoteIdentityFingerprintAcceptsSystemLiteralCaseVariants() throws {
        let identifier = try #require(UUID(uuidString: "ABCDEF01-2345-6789-ABCD-EF0123456789"))
        let candidates = RemoteIdentityFingerprint.candidates(for: identifier)
        #expect(candidates == [
            "5c56c744211d5bac25c31355d2561f3236216467d4258d77ef89b75d4c1e40e1",
            "5927dbb3765a5914ecb95d06939655d9561d0fc47041902a9600b818d81cc6fa"
        ])

        // 系统把 PhysicalDeviceUniqueID 写成小写字面量时，HID 档案里存的是小写哈希。
        // 只认大写变体会静默不修：现场仍是「重配后连不上」，日志里却没有任何 BLE IDENTITY。
        let mappings = RemoteDeviceMappings(
            buttonBindings: [:],
            buttonShortcuts: [:],
            secondaryButtonBindings: [:]
        )
        let lowercaseOnly = RemoteDeviceProfile(
            model: .rc003,
            bluetoothIdentifier: UUID(),
            hidFingerprint: "5927dbb3765a5914ecb95d06939655d9561d0fc47041902a9600b818d81cc6fa",
            mappings: mappings
        )
        #expect(RemoteIdentityReconciliationPolicy.replacement(
            for: identifier,
            hidFingerprints: candidates,
            profiles: [lowercaseOnly]
        ) != nil)
        // 只给大写变体时仍然不匹配——说明这条用例真的覆盖了大小写差异，而不是断言恒真。
        #expect(RemoteIdentityReconciliationPolicy.replacement(
            for: identifier,
            hidFingerprints: [RemoteIdentityFingerprint.fingerprint(for: identifier)],
            profiles: [lowercaseOnly]
        ) == nil)
    }

    @Test func staleBluetoothIdentityIsReplacedOnlyForAUniqueHIDMatch() {
        let current = UUID()
        let old = UUID()
        let fingerprint = RemoteIdentityFingerprint.fingerprint(for: current)
        let mappings = RemoteDeviceMappings(
            buttonBindings: [:],
            buttonShortcuts: [:],
            secondaryButtonBindings: [:]
        )
        let profile = RemoteDeviceProfile(
            model: .rc003,
            bluetoothIdentifier: old,
            hidFingerprint: fingerprint,
            mappings: mappings
        )

        let match = RemoteIdentityReconciliationPolicy.replacement(
            for: current,
            hidFingerprints: [fingerprint],
            profiles: [profile]
        )
        #expect(match == .init(profileID: profile.id, previousIdentifier: old))

        // 新 identifier 已被另一条档案占用时不能抢。
        let owner = RemoteDeviceProfile(
            model: .rc001,
            bluetoothIdentifier: current,
            hidFingerprint: "different",
            mappings: mappings
        )
        #expect(RemoteIdentityReconciliationPolicy.replacement(
            for: current,
            hidFingerprints: [fingerprint],
            profiles: [profile, owner]
        ) == nil)

        // 重复 HID 指纹说明身份不唯一，不能自动替换。
        let duplicate = RemoteDeviceProfile(
            model: .rc003,
            bluetoothIdentifier: UUID(),
            hidFingerprint: fingerprint,
            mappings: mappings
        )
        #expect(RemoteIdentityReconciliationPolicy.replacement(
            for: current,
            hidFingerprints: [fingerprint],
            profiles: [profile, duplicate]
        ) == nil)

        // 私有适配器档案和未知型号不参与旧 identifier 替换；未知型号的首次绑定由
        // `linkCandidate` 处理，不能把两种身份路径混在一起。
        for model in [XiaomiRemoteModel.appleSiriRemoteA2854, .chromecastVoiceRemote, .unknown] {
            let ineligibleProfile = RemoteDeviceProfile(
                model: model,
                bluetoothIdentifier: old,
                hidFingerprint: fingerprint,
                mappings: mappings
            )
            #expect(RemoteIdentityReconciliationPolicy.replacement(
                for: current,
                hidFingerprints: [fingerprint],
                profiles: [ineligibleProfile]
            ) == nil)
        }

        // 已是当前 identifier 或没有 BLE 字段时不需要替换。
        #expect(RemoteIdentityReconciliationPolicy.replacement(
            for: current,
            hidFingerprints: [fingerprint],
            profiles: [RemoteDeviceProfile(
                model: .rc003,
                bluetoothIdentifier: current,
                hidFingerprint: fingerprint,
                mappings: mappings
            )]
        ) == nil)
        #expect(RemoteIdentityReconciliationPolicy.replacement(
            for: current,
            hidFingerprints: [fingerprint],
            profiles: [RemoteDeviceProfile(
                model: .rc003,
                hidFingerprint: fingerprint,
                mappings: mappings
            )]
        ) == nil)
    }

    @Test func hidOnlyUnknownProfileLinksToTheMatchingBLEIdentifier() {
        let current = UUID()
        let old = UUID()
        let fingerprint = RemoteIdentityFingerprint.fingerprint(for: current)
        let mappings = RemoteDeviceMappings(
            buttonBindings: [:],
            buttonShortcuts: [:],
            secondaryButtonBindings: [:]
        )
        let hidOnly = RemoteDeviceProfile(
            model: .unknown,
            hidFingerprint: fingerprint,
            mappings: mappings
        )

        #expect(RemoteIdentityReconciliationPolicy.linkCandidate(
            for: current,
            hidFingerprints: [fingerprint],
            profiles: [hidOnly]
        ) == hidOnly.id)

        // 当前 identifier 已被其他档案占用时不能抢。
        let owner = RemoteDeviceProfile(
            model: .rc001,
            bluetoothIdentifier: current,
            mappings: mappings
        )
        #expect(RemoteIdentityReconciliationPolicy.linkCandidate(
            for: current,
            hidFingerprints: [fingerprint],
            profiles: [hidOnly, owner]
        ) == nil)

        // 重复 HID 指纹无法证明唯一物理设备。
        let duplicate = RemoteDeviceProfile(
            model: .unknown,
            hidFingerprint: fingerprint,
            mappings: mappings
        )
        #expect(RemoteIdentityReconciliationPolicy.linkCandidate(
            for: current,
            hidFingerprints: [fingerprint],
            profiles: [hidOnly, duplicate]
        ) == nil)

        // 已有 BLE 字段应走替换路径，不走首次绑定。
        let alreadyLinked = RemoteDeviceProfile(
            model: .unknown,
            bluetoothIdentifier: old,
            hidFingerprint: fingerprint,
            mappings: mappings
        )
        #expect(RemoteIdentityReconciliationPolicy.linkCandidate(
            for: current,
            hidFingerprints: [fingerprint],
            profiles: [alreadyLinked]
        ) == nil)

        // Apple / Chromecast 使用私有适配器，不参与小米 BLE 绑定。
        for model in [XiaomiRemoteModel.appleSiriRemoteA2854, .chromecastVoiceRemote] {
            let privateProfile = RemoteDeviceProfile(
                model: model,
                hidFingerprint: fingerprint,
                mappings: mappings
            )
            #expect(RemoteIdentityReconciliationPolicy.linkCandidate(
                for: current,
                hidFingerprints: [fingerprint],
                profiles: [privateProfile]
            ) == nil)
        }
    }

    @Test func existingBridgeLinksBeforeReconnectAndRefreshesItsCard() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let start = try #require(modelSource.range(of: "private func connectBluetoothIdentifier"))
        let end = try #require(modelSource.range(
            of: "private func reconcileStaleRemoteIdentity",
            range: start.upperBound..<modelSource.endIndex
        ))
        let connect = modelSource[start.lowerBound..<end.lowerBound]
        let reconcile = try #require(connect.range(of: "reconcileStaleRemoteIdentity(for: identifier)"))
        let bridgeLookup = try #require(connect.range(of: "if let bridge = bluetoothBridges[identifier]"))

        #expect(reconcile.lowerBound < bridgeLookup.lowerBound)
        #expect(connect.contains("registerBluetoothBridgeIfNeeded(bridge)"))
        #expect(connect.contains("refreshBluetoothPresentation()"))
    }

    @Test func discoveryBridgeReconcilesTheStaleIdentityBeforeAdmission() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let bridgeSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/XiaomiBluetoothBridge.swift"),
            encoding: .utf8
        )
        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )

        #expect(bridgeSource.contains("reconcileCandidateIdentifier?(candidate.identifier) == true"))
        #expect(bridgeSource.contains("reconcileCandidateIdentifier?(peripheral.identifier) == true"))
        #expect(bridgeSource.contains("discoveredCandidate(candidate.identifier)"))
        #expect(bridgeSource.contains("discoveredCandidate(peripheral.identifier)"))
        #expect(modelSource.contains("reconcileCandidateIdentifier: { [weak self] identifier in"))
        #expect(modelSource.contains("reconcileStaleRemoteIdentity(for: identifier, allowLink: false) != nil"))
        #expect(modelSource.contains(
            "REMOTE PROFILE phase=failed result=missing reason=ready_bridge_without_identifier"
        ))

        let start = try #require(modelSource.range(of: "private func reconcileStaleRemoteIdentity"))
        let end = try #require(modelSource.range(
            of: "private func startBluetoothDiscoveryIfNeeded",
            range: start.upperBound..<modelSource.endIndex
        ))
        let reconcile = modelSource[start.lowerBound..<end.lowerBound]
        #expect(reconcile.contains("RemoteIdentityReconciliationPolicy.linkCandidate"))
        #expect(reconcile.contains("if allowLink, let profileID"))
        #expect(reconcile.contains("settings.linkBluetoothIdentifier(for: profileID, with: identifier)"))
        #expect(reconcile.contains("result=linked"))
        #expect(reconcile.contains("remoteRecoveryBudgets.removeValue(forKey: previousIdentifier)"))
        #expect(reconcile.contains("remoteRecoveryBudgets.removeValue(forKey: identifier)"))
        #expect(!reconcile.contains("remoteRecoveryBudgets[identifier] = budget"))
        #expect(reconcile.contains("bluetoothBridgeStates.removeValue"))
        #expect(reconcile.contains("pendingBluetoothVoiceStartIdentifier == nil"))
        #expect(reconcile.contains("RemoteIdentityFingerprint.candidates(for: identifier)"))
        // 「identifier 已被别的档案占用」由 policy 唯一决定。这里曾有一份 `.first(where:)`
        // 的重复判断：指纹重复时会打出 reason=identifier_owned，把「不唯一」误报成「被占用」。
        #expect(!reconcile.contains("reason=identifier_owned"))

        // stop() 会把 .stopped 同步回调给 delegate 并重新写回 bluetoothBridgeStates。
        // 移除必须排在 stop() 之后，否则留下的孤儿状态会被 `allStates.first` 兜底选中，
        // 把卡片文案钉在「已停止」。
        let stop = try #require(reconcile.range(of: "staleBridge.stop()"))
        let remove = try #require(reconcile.range(
            of: "bluetoothBridgeStates.removeValue(forKey: ObjectIdentifier(staleBridge))"
        ))
        #expect(stop.lowerBound < remove.lowerBound)
    }

    @Test func discoveryScanInspectsOnlyPlausibleCandidates() {
        let target = UUID()
        let other = UUID()

        #expect(BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: target,
            targetIdentifier: target,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: nil,
            peripheralName: nil
        ))
        #expect(!BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: target,
            knownIdentifiers: [],
            advertisesVoiceService: true,
            advertisedName: "Xiaomi Bluetooth Remote 2",
            peripheralName: "Xiaomi Bluetooth Remote 2"
        ))
        #expect(BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: nil,
            knownIdentifiers: [other],
            advertisesVoiceService: false,
            advertisedName: nil,
            peripheralName: nil
        ))
        #expect(BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: true,
            advertisedName: nil,
            peripheralName: nil
        ))
        #expect(BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: "Xiaomi Bluetooth Remote 2",
            peripheralName: nil
        ))
        #expect(BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: nil,
            peripheralName: "小米蓝牙语音遥控器"
        ))
        #expect(BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: "Chromecast Remote",
            peripheralName: nil
        ))
        #expect(!BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: "AirPods Pro",
            peripheralName: "AirPods Pro"
        ))
        #expect(!BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: nil,
            peripheralName: "Apple Watch"
        ))
        #expect(!BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: "OpenFit Air by Shokz",
            peripheralName: "OpenFit Air by Shokz"
        ))
    }

    @Test func discoveryScanPolicyIsWiredBeforeAdmission() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent(
            "Sources/RemoteMic/XiaomiBluetoothBridge.swift"
        ), encoding: .utf8)
        #expect(source.contains("BluetoothDiscoveryScanPolicy.shouldInspect("))
        #expect(source.contains("ignoredUnrelatedDiscoveryCount &+= 1"))
        #expect(source.contains("ignored_unrelated="))
        #expect(source.contains("BLE ADOPT IGNORED"))
    }

    @Test func discoveryScanUsesIdentitySnapshots() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent(
            "Sources/RemoteMic/XiaomiBluetoothBridge.swift"
        ), encoding: .utf8)
        #expect(source.contains("ignoredUnrelatedDiscoveryCount = 0\n        refreshDiscoveryIdentitySnapshots()"))
        #expect(source.contains("excludedIdentifiersSnapshot = excludedIdentifiers()"))
        #expect(source.contains("knownIdentifiersSnapshot = knownIdentifiers()"))
        #expect(source.contains("knownIdentifiers: knownIdentifiersSnapshot"))
        #expect(!source.contains("knownIdentifiers: knownIdentifiers()"))
        #expect(!source.contains("excludedIdentifiers().contains"))
    }

    @Test func connectedTargetSuppressesAutomaticDiscovery() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let modelSource = try String(contentsOf: root.appendingPathComponent(
            "Sources/RemoteMic/BridgeAppModel.swift"
        ), encoding: .utf8)
        let bridgeSource = try String(contentsOf: root.appendingPathComponent(
            "Sources/RemoteMic/XiaomiBluetoothBridge.swift"
        ), encoding: .utf8)
        let onboardingSource = try String(contentsOf: root.appendingPathComponent(
            "Sources/RemoteMic/OnboardingView.swift"
        ), encoding: .utf8)
        #expect(modelSource.contains("private var hasBusyBluetoothTarget"))
        #expect(modelSource.contains("manual || !hasBusyBluetoothTarget"))
        #expect(modelSource.contains("bridge.isConnectionBusy"))
        #expect(modelSource.contains("cancelAutomaticDiscovery()"))
        #expect(bridgeSource.contains("func cancelAutomaticDiscovery()"))
        #expect(bridgeSource.contains("!discoveryWasManual"))
        #expect(bridgeSource.contains("if manual, discoveryWindowStartedAt != nil"))
        #expect(bridgeSource.contains("discoveryWasManual = true"))
        #expect(onboardingSource.contains("model.findRemoteDevices()"))
    }
}
