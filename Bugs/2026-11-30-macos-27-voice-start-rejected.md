# macOS 27 机器语音启动全部被拒，公开诊断无法区分失败阶段

- 时间：2026-11-30
- 状态：调查中；已把公开诊断 reason 拆成可区分阶段，等待该机 `runtime.log` 或下一次上传
- 影响范围：macOS 27 arm64；SayAll 2.0.12 (471)；小米遥控器；语音工具
- 功能点：语音键软件按下、蓝牙连接状态、公开诊断事件
- 简单描述：一台 macOS 27 机器在一批 147 条公开事件里 0 次语音成功，21 次 `voice_key_press_failed` 与 21 次 `bridge_failed` 同期出现；上传本身只有合并后的 reason，无法定位到具体失败阶段。
- 原始记录：Sentry `sayall/sayall-mac-prod` Logs，接收时间 2026-11-30 04:28（北京时间），`app_version=2.0.12 app_build=471 os_major=27 cpu_architecture=arm64`。

## 现场证据

该批次（`voice_tool=[已匿名化]`、`audio_device_kind=sayall_virtual`、`build_channel=public`、`remote_model_family=xiaomi`）的分布：

| 事件 | 次数 |
| --- | --- |
| `voice session started/accepted` | 0 |
| `voice session rejected/failed/voice_key_press_failed` | 21 |
| `remote connection failed/bridge_failed` | 21 |
| `remote connection failed/unavailable/bluetooth_unavailable` | 9 |
| `remote connection completed/connected/ready` | 7 |
| `audio configure completed/ready/recovery` | 50 |

同一上传窗口里另有一台 2.0.15 (491)、同样是 macOS 27 的机器，有 28 次语音成功、6 次 `voice_key_press_failed`，两条事件流按环境快照分开。

## 能确定的事实

1. `voice_key_press_failed` 只在蓝牙语音流已经建立之后的拒绝分支产生（`handleBluetoothVoiceStart` → `updateVoiceKeyState(streaming: true)` 返回 `false`）。所以遥控器音频链路当时是通的，失败发生在「软件按下语音键」这一步。
2. 该 reason 在公开事件里是合并值，内部至少对应三个分支：
   - `pending_down`：上一次待定按键没有清理（只在非 Fn 模式可达）；
   - `source_prepare_failed`：切换预配置输入源失败（只在非 Fn 模式可达）；
   - `event_submit_failed`：`KeyboardInjector.setVoiceKeyPressed` 返回 `false`。`CGEvent` 构造几乎不会失败，实际等价于辅助功能未生效。
3. `bluetooth_unavailable` 同样是合并值，`XiaomiBluetoothBridge` 的关闭、权限拒绝、unsupported、resetting、initializing、unavailable 六种状态都落在这一条。

## 不能确定的部分

- 这台机器用的是 Fn 模式还是修饰键模式。Fn 模式下只有「流开始时按键已经松开」才会走软件注入路径，21 次蓝牙失败正好可能造成这个时序。
- 21 次拒绝与 21 次 `bridge_failed` 是不是同一次尝试的两端。数量接近 1:1，但公开事件没有顺序、没有错误码，不能据此判断因果。
- `bluetooth_unavailable` 具体是用户关闭蓝牙、TCC 蓝牙权限被拒，还是 macOS 27 的蓝牙栈在 resetting。

## 处理

- 公开诊断拆分（本记录配套改动，只改诊断，不改按键行为）：
  - `voice_key_press_failed` 拆为 `voice_key_pending_down`、`voice_key_source_prepare_failed`、`voice_key_inject_denied`、`voice_key_inject_failed`；蓝牙路径按 `failureSink` 回报的实际分支填写，拿不到时继续用原值兜底。
  - `bluetooth_unavailable` 拆为 `bluetooth_powered_off`、`bluetooth_permission_denied`、`bluetooth_unsupported`、`bluetooth_resetting`、`bluetooth_initializing`，未知状态仍用原值。
  - `PublicDiagnosticEvent` 白名单同步新增组合，并加测试确保新 reason 不会被 `init?` 静默丢弃。
- 不修改语音键按下/释放时序、蓝牙重连策略或任何用户可见行为。

## 验证

- 定向：`--filter 'PublicDiagnosticReasonTests|ATVVAudioDiagnosticsTests|AppLoggerTests|DiagnosticLogUploaderTests|BluetoothLifecycleTests'`，126 项 / 5 套件通过。
- 新增测试覆盖状态键映射、reason 稳定性，以及新组合在 schema 中的可用性。
- 全量公开测试：1769 项 / 129 套件通过。

## 下一步

1. 该机下一次复现后重新发送诊断，Sentry 上应直接看到具体阶段。
2. 或取 `~/Library/Logs/RemoteMic/runtime.log`，看 `VOICE KEY start_rejected reason=...`、`VOICE KEY fn_submit ... reason=accessibility_denied`、`HID PERMISSIONS accessibility=...`、`BLE ... reason=permission_denied`。
3. 确认是权限、输入源还是蓝牙栈之后，再决定是否需要产品侧修复。
