# 运行中 F5→Fn 映射被外部进程改写为丢弃，小米遥控器语音键失效

- 时间：2026-12-03
- 状态：已确认根因并完成候选修复；真实设备自愈验收待现场完成
- 影响范围：macOS 27 arm64；SayAll 2.0.18 (496) 本地测试包；小米蓝牙遥控器 2（RC001）与 2 Pro（RC003）；豆包输入法；同一台机器上苹果遥控器语音正常
- 功能点：语音键 `F5 → Fn` 原生映射、单实例锁、HID 按键映射写入者边界
- 简单描述：运行数小时后，小米遥控器语音键彻底无反应；音频流与虚拟麦克风均正常，只是系统层收到的语音键是「丢弃」。`hidutil` 实测两台遥控器的 `F5` 目标被写成 `0`，重启 App 后恢复。
- 现场会话：`sayall.app-2026-12-03-session-8F545479.rmlog`（20:46–22:39，含 57 次蓝牙语音会话）

## 现场证据

### 故障时段的 `hidutil` 回读

```text
hidutil property --matching '{"VendorID":10007,"ProductID":12984}' --get UserKeyMapping
HIDKeyboardModifierMappingSrc = 0x70000003E（键盘 F5，遥控器语音键）
HIDKeyboardModifierMappingDst = 0        ← 期望 0xFF00000003（Fn），实际被中和
```

两台遥控器的键盘服务都处于同一状态。`F5 → 0` 是 Fn 点按/修饰键模式使用的「中和」映射；此时系统不会向任何 App 交付 Fn，豆包等工具不会进入听写，而 SayAll 侧按键页、音频页和语音流全部正常。

### 会话日志关键序列（北京时间）

| 时间 | 事件 |
| --- | --- |
| 20:46 | App 启动，`VOICE FN MAPPING applied=true ... neutralized=false matched=2 voice_readback=matched`，随后 57 次 `ATVV STREAM` 全部有解码音频（RMS −28～−33 dBFS，字节级录音可解码） |
| 22:02 | 另一个 SayAll 进程（无版本号、明文日志）记录 `LOGGING mode=plaintext` 与 `VOICE FN MAPPING rollback matched=2 applied=1 restored=1`：它执行中和映射后失败并回滚，只覆盖了其中一个服务 |
| 22:37–22:39 | 用户连续在两个小米遥控器上按键测试，语音流全部建立、音频正常；目标输入框没有出现文字。22:38:42–22:39:52 苹果遥控器 4 次会话走软件 Fn 注入（`VOICE KEY fn_submit ... source=software synthetic=true`）并有文字回读，用户确认可用 |
| 22:39 后 | 用户重启 App，映射恢复为 Fn，语音键立即恢复（用户确认） |

主实例自 20:46 启动后到故障为止**没有任何** `VOICE FN MAPPING` 写入行，也没有任何睡眠/屏幕唤醒事件；它从未察觉映射已被改写。

## 代码事实

1. Fn 模式下小米遥控器的语音键**不做软件注入**：`VoiceKeyMode.usesHardwareMapping` 为真时 `updateVoiceKeyState` 直接返回 `hardware_path_unobserved`，完全依赖 HID 服务上的 `F5 → Fn`（`Sources/RemoteMic/VoiceKeyMode.swift`、`Sources/RemoteMic/BridgeAppModel.swift`）。
2. 苹果遥控器、手机与 Chromecast 均以 `forceSoftware: true` 注入 Fn，因此不受该映射影响——这正是「苹果能用、小米不能用」的架构差异。
3. 映射只在 `applyHIDSettings()`（启动、蓝牙就绪、模式切换）和屏幕唤醒补写中写入；`voice_readback` 只在写入当次回读，`native_delivery=unknown`，运行期间没有复核路径。
4. `UserKeyMapping` 是整机共享的 HID 服务状态；单实例锁只拦 App 主入口，拦不住嵌入同一模块的测试宿主或第二个宽松启动的进程。中和模式（Fn 点按/修饰键）与非中和模式会互相覆盖。
5. 中和映射的语义是「丢弃语音键」：只有配套的软件 Fn 点按流程才让它可工作。写入中和映射的进程若退出、崩溃或只完成一半，物理按键就永久处于失效状态，直到有人重写映射。

## 根因

**外部写入者（第二个 SayAll 进程/测试宿主）把共享 HID 服务上的 `F5` 改写成中和值后没有恢复，主实例只在特定时机写映射、从不复核，于是失效状态一直保留。** 音频链路与界面状态都正常，用户只能通过「按语音键没反应」感知，重启 App 才重新写入。

## 不能确定的部分

- 22:02 的进程身份：日志无版本号、无 `APP INSTANCE` 行，说明它没有走 `RemoteMicApp.main` 的常规启动路径；现有日志无法追溯到更早的首次中和写入者。
- 无法从日志证明 macOS 是否曾把重写后的 Fn 交给目标 App（`native_delivery=unknown` 的诊断边界不变）。

## 最小修复

1. **运行期自愈**：新增 `VoiceMappingHealthPolicy`（期望映射规则、15 秒检查间隔、30 秒修复冷却、语音进行中跳过）与 `RemoteVoiceFunctionMapper.verify()`（只读逐服务核对）。`BridgeAppModel` 在启动后开启周期检查：不一致且当前没有语音时立即重写并记录
   `VOICE FN MAPPING health phase=check result=mismatched` →
   `phase=repair result=started/repaired/repair_failed`。
2. **写入者隔离**：新增 `HardwareMappingWriteAuthorization`，默认关闭，仅 `RemoteMicApp.main` 在取得单实例锁（或锁本身不可用）后开启。`applyHIDSettings`、唤醒补写、HID 监视接管/恢复、退出 `restore` 全部接入；非主进程记录一次 `HID MAPPING WRITE skipped reason=secondary_process` 后不再触碰硬件映射。
3. 不修改语音键按下/释放时序、音频路径与既有写入时机；周期检查只读取服务属性。

## 验证

- `SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain`：通过。
- 定向：`--filter 'VoiceMappingHealthTests|RemoteVoiceFunctionMapperTests|VoiceKeyModeTests'`，50 项 / 3 套件通过。
- 新增测试覆盖：期望映射规则、只读核对（一致/中和/缺项/无服务/与写入结果一致）、修复时机（语音中/冷却/到期）、授权默认值、启动/停止/写入门禁接线。
- 全量公开测试：见本记录配套 PR 的验证段落。

## 未覆盖

- 未在真实遥控器上执行「运行中把 F5 改写为 0 → 等待自愈 → 首次按下即成功」的现场验收；步骤已写入 `Testing/VoiceKeyModes.md` 用例 2C。
- 周期检查只能证明映射属性已恢复，不能证明 macOS 一定把 Fn 交付给目标 App；第三方工具文字上屏仍需真机确认。
