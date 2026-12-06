# 运行中 F5→Fn 映射失效，小米遥控器语音键无反应

- 时间：2026-12-03
- 状态：根因假设已记录，最小修复完成；真实设备验收待现场完成
- 影响范围：macOS 27 arm64；SayAll 2.0.18 (496) 本地测试包；小米蓝牙遥控器 2（RC001）与 2 Pro（RC003）；豆包输入法；同一台机器上苹果遥控器语音正常
- 功能点：语音键 `F5 → Fn` 原生映射、HID 按键映射写入者边界

## 日志证据

主会话 `sayall.app-2026-12-03-session-8F545479.rmlog` 在 20:46 启动时写入三次映射：

```text
12:46:12.457Z VOICE FN MAPPING ... operation_id=1 ... result=write_observed
12:46:14.665Z VOICE FN MAPPING ... operation_id=2 ... result=write_observed
12:46:15.257Z VOICE FN MAPPING ... operation_id=3 ... result=write_observed
```

之后到 22:39 没有任何 `VOICE FN MAPPING` 写入。22:02 明文 fallback `runtime.log` 记录了一个没有 `APP INSTANCE` 行的进程：

```text
14:02:10.537Z pid=2664 ver=unknown build=unknown seq=0
LOGGING mode=plaintext reason=encryption_public_key_missing

14:02:10.538Z pid=2664 ver=unknown build=unknown seq=1
VOICE FN MAPPING rollback matched=2 applied=1 restored=1 operation_id=1
phase=completed result=rollback_writes_observed
```

`matched=2 applied=1 restored=1` 说明这次 apply 只成功写入一个服务，并对该服务执行了回滚写入。`restored=1` 只表示 `setMappings` 返回成功，不能证明系统实际恢复，也不能排除更早的其他写入。

故障时段主进程仍能看到原始 F5：

```text
14:38:57.492Z HID VOICE_USAGE source_kind=f5 edge=down
14:38:57.492Z HID VOICE_USAGE source_kind=f5 edge=up
```

ATVV 诊断仍显示 `voice_mapping_operation_id=3`、`voice_mapping_applied=true`，但这是启动时的缓存状态，不是实时回读。

## 根因假设

22:02 的外部进程确实走到了 `RemoteVoiceFunctionMapper` 的 apply/rollback 路径。该日志说明这次 apply 只成功写入一个服务并执行回滚；不能证明回滚写入实际生效，也不能排除更早的其他写入或 HID 服务重枚举。

主进程启动后只在启动、连接、模式切换和唤醒时写映射，运行期间不核对；这是失效状态一直保留的直接条件。

现场在 22:39 之后、重启之前执行：

```text
hidutil property --matching '{"VendorID":10007,"ProductID":12984}' --get UserKeyMapping
```

回读两台遥控器的 F5 目标为 `0`。现有日志无法区分以下可能：

- 外部写入没有完整回滚；
- 更早的另一次外部写入；
- HID 服务重新枚举时 macOS 丢掉 `UserKeyMapping`（与 2026-11-30 唤醒问题类似）。

最小修复核对实际状态，不依赖具体原因。

## 最小修复

1. `RemoteVoiceFunctionMapper.verify(expectedNeutralized:)` 只读核对每个服务的 F5 项，要求**恰好一条**且等于期望值。
2. 主进程在 HID 语音键释放后调度核对；不一致时等按键和音频结束后，只重写语音映射，不调用完整的 `applyVoiceFunctionMapping`。
3. 映射失效后的第一次按键允许丢失；松开后修复，下一次按键必须成功。
4. `RemoteVoiceFunctionMapper` 的 `apply`/`restore` 增加写入门禁，默认关闭；`RemoteMicApp.main` 取得单实例锁（或锁本身不可用）后开启。测试宿主默认不能写真实 HID 服务。
5. 不使用 15 秒周期轮询，不在按键按下时同步读取 IOKit。

## 验证

- `SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain`：通过。
- 定向：`RemoteVoiceFunctionMapperTests|VoiceKeyDiagnosticTests|VoiceMappingHealthPolicyTests|RemoteNativeKeyMapperTests|BluetoothLifecycleTests`，93 项通过。
- 全量公开测试：1781 项 / 130 套件通过。
- `scripts/test.sh` 自测：50 项通过。
- `check-repository-boundaries.sh` 与 `verify-repository-governance.sh`：通过。
- 真实硬件：按 `Testing/VoiceKeyModes.md` 用例 2C 执行。

## 未覆盖

- 日志不能证明外部进程的具体身份；只能证明它走到了 mapper 的写入/回滚路径。
- 22:02 的外部写入与最终 `F5 → 0` 的因果关系未证明；最小实验是在测试机执行测试宿主 apply/回滚前后各运行 `hidutil --matching ... --get UserKeyMapping`。如果前后一致，优先排查 HID 服务重枚举。
- 运行期核对只能证明映射属性已恢复，不能证明 macOS 一定把 Fn 交付给目标 App（`native_delivery=unknown`）。
- 真实 RC003 的“映射失效 → 松开后修复 → 下一次按键成功”仍需现场确认。
