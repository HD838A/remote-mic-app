# 语音会话状态同步测试手册

## 适用范围

- 日期：2026-12-23。
- 目标：验证宿主以 SayAll 虚拟麦克风 UID（`MiRemoteV2ch_UID`）为锚点观察 CoreAudio 输入流，并用同一套状态机约束 Chromecast 语音键驱动。
- 覆盖：CoreAudio 进程监听、开始/停止确认、外部开始/结束、超时进入 `Uncertain`、短按串行、按住模式、Vokie 双麦克风作用域、设备不匹配。
- 不在本阶段范围：移动端协议与界面、自定义快捷键校准页面、输入源自动切换策略的修改。
- 相关方案：私有仓 PR #876 `docs/architecture/voice-session-generic-reconciliation-20261223.html`。
- 跨平台基础约束见 [`Testing/HardwareCompatibilityContract.md`](HardwareCompatibilityContract.md)；语音完整性门槛见 [`Testing/HardwareVoiceAudioContract.md`](HardwareVoiceAudioContract.md)。

## 实现边界

### 已接入

| 模块 | 位置 | 行为 |
| --- | --- | --- |
| CoreAudio 活动监听 | `Sources/RemoteMic/VoiceInputActivityMonitor.swift` | 读取进程输入流与输入设备 UID；排除宿主 PID 及自身 bundle 前缀；连续采样去抖；属性监听为主、低频轮询兜底；只记录聚合计数与布尔值。 |
| 通用状态机 | `Sources/RemoteMic/VoiceSessionStateReconciler.swift` | `Idle → Starting → Recording → Stopping → Idle`，超时进入 `Uncertain`；外部开始/结束、旧操作号隔离、超时后不重复发送开关键。 |
| Chromecast 语音键 | `Sources/RemoteMic/BridgeAppModel.swift` | 开始前检查活跃状态；外部已活跃时点按模式直接采纳、不发送开始键；停止前确认活跃，空闲时跳过停止点按；开始超时释放修饰键；启动短按未松开时先完成松开再发送停止短按。 |
| 生命周期 | `BridgeAppModel.startIfNeeded()` / `stop()` | 监听随应用启停；应用退出时取消超时与延迟松开，复位状态机。 |

### 本阶段未接入

| 项目 | 说明 |
| --- | --- |
| 移动端、Watch、Web、小程序 | 客户端协议与界面不改；Mac 端 mobile 语音链仍走现有按住/Fn 点按路径。监听仍会观察真实 SayAll 输入流。 |
| 校准页面与提示 UI | 复用现有「语音输入」设置作为快捷键/模式/工具能力来源；自定义快捷键校准和「检查麦克风」提示页面需要先出可操作 HTML 设计稿并经确认，本阶段未修改页面。设备不匹配与超时先写入脱敏日志。 |
| 输入源自动切换 | 不新增或修改输入源切换策略；录制中不切换输入源。 |

## 本地构建与日志

```bash
# 开源宿主 / 无私有包
SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain
SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain

# 含 Chromecast 私有包
SAYALL_PRIVATE_PLATFORM_MODE=public \
SAYALL_CHROMECAST_PACKAGE_PATH=<私有仓>/packages/audio-input-kit/chromecast \
swift build --disable-keychain
```

本地测试包按仓库规则使用宿主仓 `scripts/package-local-test-app.sh` 构建，不手拼命令。测试包是测试产物，必须记录 `source_commit` 与 `dirty`，不得作为分发候选。

观察日志（日志中不应出现第三方 bundle ID、进程名、设备名称、PID、音频内容或听写文本）：

```text
VOICE INPUT ACTIVITY phase=changed state=recording|other_device|idle ...
VOICE SESSION RECONCILE phase=start_requested|adopted|start_confirmed|stop_requested|stop_skipped|stop_confirmed|start_timed_out|stop_timed_out|external_start|external_stop|recovered|device_mismatch ... (result=uncertain 表示超时)
CHROMECAST VOICE fn_drive=taps|hold|adopt phase=start_tap|start_released|stop_tap|stop_skipped ...
```

## 前置条件

1. 按私有仓 PR #876 探针记录，先在目标工具中选择 SayAll 虚拟麦克风作为输入设备。
2. Vokie 必须在两个麦克风作用域都选择 SayAll：设置 → 麦克风 → 默认麦克风，以及「闪记和旁听」。
3. 目标工具的语音快捷键与宿主「语音输入」设置一致；Chromecast 语音模式与目标工具能力匹配。
4. 界面上有可输入文本框并保持焦点，便于观察工具是否真的开始/停止识别。
5. 使用包含 Chromecast 私有包的本地测试包，并确认日志可见。

## 用例

### 1. 正常点按开始与结束

适用：豆包、Typeless、微信输入法等只认点按/免按模式的工具。

1. 确认工具当前空闲，并已选择 SayAll。
2. 按 Chromecast 语音键一次开始。
3. 观察文本框出现语音面板/电平变化，随后停止说话。
4. 再按一次结束。

预期：

- 开始日志出现 `VOICE SESSION RECONCILE phase=start_requested ... result=send_start`，随后出现 `phase=start_confirmed ... result=recording`。
- 开始后 `isChromecastVoiceActive` 为真，音频正常进入工具。
- 结束日志出现 `phase=stop_requested ... result=send_stop`，随后 `phase=stop_confirmed ... result=idle`。
- 文本框不再继续增长，工具录音面板消失。

### 2. 正常按住开始与结束

适用：Vokie PTT 等支持长按的按住模式。

1. 将 Chromecast 语音模式设为「按住说话」，目标工具支持长按。
2. 按住 Chromecast 语音键说话。
3. 松开语音键。

预期：

- 开始时只发送按下，不发送延迟松开；日志 `fn_drive=hold`。
- 松开时发送抬起；`phase=stop_confirmed` 后目标工具停止。
- 若目标工具在松开前已自行停止，宿主仍会释放修饰键，不会留下按住的 Fn。

### 3. 工具已在外部录音时开始

1. 在目标工具里手动启动录音（或让其它触发方式启动），确认 SayAll 输入流活跃。
2. 按 Chromecast 语音键开始宿主会话。

预期：

- 开始日志为 `phase=adopted ... result=existing_target_activity`，并出现 `CHROMECAST VOICE fn_drive=adopt phase=start_skipped`。
- 不再发送第二次开始快捷键；工具不会因为重复开关而停止录音。
- 宿主音频正常进入已开启的工具；下一次结束会发送一次停止键并回到空闲。

### 4. 录音中外部结束

1. 通过 Chromecast 开始录音，确认工具正在使用 SayAll。
2. 在工具界面或工具自身超时/输入法切换中结束录音。

预期：

- 监听发出 `VOICE INPUT ACTIVITY ... target_device_active=false`。
- 状态机发出 `phase=external_stop ... result=observed`，宿主会话收尾。
- 若当时按键仍按住，宿主会释放按键；不会额外发送停止点按把工具重新打开。
- 状态复位后，下一次按键可以正常开始新会话。

### 5. 开始超时

1. 使用不响应快捷键的目标工具或错误快捷键，使开始后 SayAll 始终不活跃。
2. 按 Chromecast 语音键开始，等待超过 1.5 秒。

预期：

- 日志出现 `phase=start_timed_out ... result=uncertain`。
- 按住模式已按下的修饰键被释放；点按模式不会留下按住状态。
- 不自动重复发送开始键；宿主以 `cancelled.start_timeout` 收尾本次音频会话，不假装开始成功。
- 若 CoreAudio 仍空闲，收尾后状态回到 `Idle`；若工具随后才变为活跃，按外部开始处理，下一次用户操作再决定停止。
- 若在音频排空期间观察到活跃，结束路径会复核 CoreAudio 并按规则发送一次停止键或跳过。

### 6. 停止超时

1. 正常开始录音后，让目标工具保持输入流不关闭，或模拟停止键未生效。
2. 结束 Chromecast 语音会话，等待超过 1.5 秒。

预期：

- 日志出现 `phase=stop_timed_out ... result=uncertain` 与 `CHROMECAST VOICE phase=uncertain result=stop_timeout action=user_stop_again`。
- 宿主不会再次发送开关指令，避免把工具重新翻转。
- 用户再次按结束前，状态机会先复核 CoreAudio；活跃时才允许再次发送停止键，空闲时保持空闲。

### 7. CoreAudio 已空闲时结束

1. 先通过外部方式结束工具录音，使 CoreAudio 已回到空闲。
2. 在宿主尚未收到/处理外部结束的极短窗口内结束会话，或直接在空闲状态调用结束路径。

预期：

- 出现 `phase=stop_requested ... result=skip_inactive` 或 `phase=stop_skipped ... result=already_inactive`。
- 点按模式不发送停止点按，避免把工具从空闲翻转为录音。
- 按住模式仍释放可能按住的修饰键。

### 8. 极快按下后立即结束（短按串行）

1. 点按模式开始后，在 120ms 内立即再次按结束。
2. 观察按键日志和工具状态。

预期：

- 先完成开始短按的松开，再发送停止短按的按下与松开；不会出现两个按下重叠或只发送一次点按。
- 日志依次出现 `phase=start_tap`、`phase=stop_tap`，没有遗留修饰键。
- 极快结束若 CoreAudio 还处于空闲且尚未确认活跃，可能跳过停止点按；之后若观察到活跃应转为外部活跃，下一次结束仍可收尾。详见方案 E1/E2。

### 9. 停止排空中快速再按

1. 开始录音后按结束，宿主进入音频排空。
2. 在排空完成前再次按语音键。

预期：

- 旧排空被取消，续用同一会话；日志出现 `CHROMECAST VOICE phase=resumed ... reason=rapid_repress`。
- 不会发送新的开始键；旧停止回调不能停止新会话或释放新的按键状态。
- 若排空已经完成、状态机处于 `Stopping`，快速再按会作为新会话发送开始键；旧超时回调带旧 operation ID，不会改动新会话。

### 10. 设备不匹配

1. 让目标工具录音，但把工具输入设备改为内置麦克风而不是 SayAll。
2. 触发一次开始并向宿主请求开始会话。

预期：

- `VOICE INPUT ACTIVITY` 报告 `state=other_device`，`target_device_active=false`。
- 状态不进入 `Recording`；日志出现 `VOICE SESSION RECONCILE phase=device_mismatch ...`。
- 若 Chromecast 正在尝试开始，日志出现 `CHROMECAST VOICE phase=attention result=check_input_device`。
- 本阶段没有新增提示页面；验收时检查日志，并把工具输入设备改回 SayAll 后重试。

### 11. Vokie 双麦克风作用域

1. 打开 Vokie 设置 → 麦克风。
2. 将默认麦克风改回非 SayAll，再选择 SayAll。
3. 将「闪记和旁听」麦克风也选择 SayAll。
4. 分别测试 Fn 长按（PTT）和 Option+Space 切换录音（需先按私有仓探针说明切到 ABC 输入源）。

预期：

- 两个作用域都使用 SayAll 时，两种路径都能观察到开始/结束。
- 只配置一个作用域时，另一路径应表现为设备不匹配或无可观察转换，不得误判为恢复成功。

### 12. 移动端、Watch、Web 和小程序兼容

1. 使用现有移动端/手表/Web/小程序客户端，不修改客户端版本。
2. 分别执行开始、停止和弱网/取消操作。

预期：

- 客户端仍走既有 `voiceStart` / `voiceStop` 协议，行为与本功能合入前一致。
- 宿主日志和界面不出现协议字段新增或破坏性变化。
- CoreAudio 监听仍能观察到工具真实输入状态；移动端协议优化（sessionId、voiceReady、租约等）留待第二阶段。

### 13. 无私有包构建

```bash
SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain
```

预期：

- 公开兼容构建编译并运行，不需要私有 Chromecast 包。
- Chromecast 语音链路保持惰性；不会访问私有包或产生 Chromecast 语音键事件。

## 日志与隐私核对

- 允许记录：`operation_id`、`source`、状态迁移、`target_active`、`other_active`、`active_processes`、`target_processes`、超时毫秒数、固定结果 token。
- 禁止记录：第三方 bundle ID、进程名、PID、设备名称、音频内容、听写文本、用户账号、Token、Secret。
- 回归检查：`Tests/RemoteMicTests/VoiceInputActivityMonitorTests.swift`、`VoiceSessionStateReconcilerTests.swift`、`ChromecastIntegrationTests.swift` 中的 `productionVoiceReconciliationContainsNoThirdPartyTargets`。

## 验收边界

- 自动化：CoreAudio 分类器、监控去抖/轮询/决策快照、状态机迁移、Chromecast 接线契约已由单元测试覆盖。
- 构建：公开模式与含 Chromecast 私有包模式分别验证；二者不能互相替代。
- 真机：需按本手册在真实 Chromecast 遥控器与真实输入工具上验收；探针历史结果只作为基线，不代替本版本验收。
- 测试、构建、部署和真实设备验收的结论必须分别记录。
- 已知未完成项：
  - 校准/设备不匹配/停止超时的用户界面提示尚待可操作 HTML 设计稿确认。
  - 移动端协调器接入与第二阶段协议（sessionId、voiceReady、幂等、租约）未在本阶段实现。
  - `Uncertain` 后没有自动释放/重发开关的 UI 状态提示；当前通过日志与下一次用户操作闭环。

## 本次自动化与构建记录

日期：2026-12-23。以下结论只代表本机自动化与构建，不代表真实遥控器/输入工具验收。

| 项目 | 命令 | 结果 |
| --- | --- | --- |
| 公开宿主构建 | `SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain` | PASS |
| 公开宿主完整测试 | `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain` | PASS（2034 tests / 140 suites） |
| 含 Chromecast 私有包构建 | `SAYALL_PRIVATE_PLATFORM_MODE=public SAYALL_CHROMECAST_PACKAGE_PATH=<私有仓>/packages/audio-input-kit/chromecast swift build --disable-keychain` | PASS |
| 定向状态机/监听/接线测试 | 同上环境 `swift test --disable-keychain --filter 'VoiceInputActivityMonitorTests|VoiceSessionStateReconcilerTests|ChromecastIntegrationTests|ATVVProtocolTests'` | PASS（73 tests / 5 suites） |
| 仓库治理检查 | `scripts/verify-repository-governance.sh` | PASS |
| 差异格式检查 | `git diff --check` | PASS |
| 真实 Chromecast 与输入工具验收 | 按本手册用例 1–11 | 待执行 |

## 回滚边界

- 本功能不新增持久化配置键、数据库迁移或协议字段；回滚只需回退对应提交。
- 回滚后 Chromecast 恢复原有开环快捷键驱动；旧版本不会读取新代码或新配置。
- 升级边界：旧版本仍可启动和收发语音；新版本不改变已有设置文件格式。
