import Testing
@testable import RemoteMic

@Suite("Public diagnostic reasons")
struct PublicDiagnosticReasonTests {
    @Test func bluetoothUnavailableSplitsSystemStates() {
        #expect(BluetoothUnavailablePublicReason.reason(forStatusKey: "bluetooth.status.off")
            == "bluetooth_powered_off")
        #expect(BluetoothUnavailablePublicReason.reason(forStatusKey: "bluetooth.status.permission_denied")
            == "bluetooth_permission_denied")
        #expect(BluetoothUnavailablePublicReason.reason(forStatusKey: "bluetooth.status.unsupported")
            == "bluetooth_unsupported")
        #expect(BluetoothUnavailablePublicReason.reason(forStatusKey: "bluetooth.status.resetting")
            == "bluetooth_resetting")
        #expect(BluetoothUnavailablePublicReason.reason(forStatusKey: "bluetooth.status.initializing")
            == "bluetooth_initializing")
        // 未登记的状态继续落在通用 reason 上，不因为新增拆分而丢事件。
        #expect(BluetoothUnavailablePublicReason.reason(forStatusKey: "bluetooth.status.unavailable")
            == "bluetooth_unavailable")
        #expect(BluetoothUnavailablePublicReason.reason(forStatusKey: "unknown")
            == "bluetooth_unavailable")
    }

    @Test func voiceKeyFailuresHaveStableReasons() {
        #expect(VoiceKeyPressFailure.pendingDown.rawValue == "voice_key_pending_down")
        #expect(VoiceKeyPressFailure.sourcePrepare.rawValue == "voice_key_source_prepare_failed")
        #expect(VoiceKeyPressFailure.injectDenied.rawValue == "voice_key_inject_denied")
        #expect(VoiceKeyPressFailure.injectFailed.rawValue == "voice_key_inject_failed")
    }

    /// 新增 reason 必须同时进入 `PublicDiagnosticEvent` 的白名单，否则事件会被
    /// `init?` 静默丢弃，Sentry 上反而看不到拆分后的结果。
    @Test func schemaAcceptsSplitReasons() {
        for reason in [
            "voice_key_pending_down",
            "voice_key_source_prepare_failed",
            "voice_key_inject_denied",
            "voice_key_inject_failed",
            "voice_key_neutralization_unconfirmed",
        ] {
            #expect(PublicDiagnosticEvent(
                component: "voice",
                action: "session",
                phase: "rejected",
                result: "failed",
                reason: reason,
                source: "bluetooth",
                remoteModelFamily: "xiaomi",
                audioDeviceKind: "sayall_virtual",
                voiceTool: "doubao"
            ) != nil)
        }

        for reason in [
            "bluetooth_powered_off",
            "bluetooth_permission_denied",
            "bluetooth_unsupported",
            "bluetooth_resetting",
            "bluetooth_initializing",
            "bluetooth_unavailable",
        ] {
            #expect(PublicDiagnosticEvent(
                component: "remote",
                action: "connection",
                phase: "failed",
                result: "unavailable",
                reason: reason,
                source: "bluetooth",
                remoteModelFamily: "xiaomi"
            ) != nil)
        }

        // 旧 reason 保持可用，未升级的构建仍能上报。
        #expect(PublicDiagnosticEvent(
            component: "voice",
            action: "session",
            phase: "rejected",
            result: "failed",
            reason: "voice_key_press_failed",
            source: "bluetooth",
            remoteModelFamily: "xiaomi",
            audioDeviceKind: "sayall_virtual",
            voiceTool: "doubao"
        ) != nil)
    }
}
