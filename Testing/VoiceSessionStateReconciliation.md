# 语音会话状态同步测试手册

## 适用范围

- 日期：2026-12-27。
- 分支：`feat/voice-state-reconciliation-20261223`。
- 基线：创建基线 `origin/main@488d0d6c`；已合并 `origin/main@61e1cafa`（merge commit `ce028795`），并于 2027-01-01 再次合并最新 `origin/main@299d259097705b31f3cabaa68be880037a9fcc96`（merge commit `45768fb8`）；实现提交以 PR head 为准。
- 目标：验证宿主以 SayAll 虚拟麦克风 UID（`MiRemoteV2ch_UID`）为锚点观察 CoreAudio 输入流，并用同一套状态机约束 Chromecast 语音键驱动。
- 覆盖：CoreAudio 进程监听、开始/停止确认、外部开始/结束、开始超时（3.0 秒）、停止超时（2.5 秒）、停止超时后的用户重试、短按串行、按住模式、Vokie 双麦克风作用域、设备不匹配。
- 不在本阶段范围：移动端协议与界面、自定义快捷键校准页面、输入源自动切换策略的修改。
- 相关方案：私有仓 PR #876 `docs/architecture/voice-session-generic-reconciliation-20261223.am.md`。
- 跨平台基础约束见 [`Testing/HardwareCompatibilityContract.md`](HardwareCompatibilityContract.md)；语音完整性门槛见 [`Testing/HardwareVoiceAudioContract.md`](HardwareVoiceAudioContract.md)；日志格式与解密边界见 [`Testing/RuntimeLogging.md`](RuntimeLogging.md)。

## 实现边界

### 已接入

| 模块 | 位置 | 行为 |
| --- | --- | --- |
| CoreAudio 活动监听 | `Sources/RemoteMic/VoiceInputActivityMonitor.swift` | 在专用串行队列读取进程输入流与输入设备 UID；先检查 `kAudioProcessPropertyIsRunningInput`，再读取 PID、bundle ID 与输入设备；排除宿主 PID 及自身 bundle 前缀；连续采样去抖；属性监听为主、1.0 秒轮询兜底；主线程只读缓存快照，需要即时复核时异步读取并在主队列回调；只记录聚合计数与布尔值。 |
| 通用状态机 | `Sources/RemoteMic/VoiceSessionStateReconciler.swift` | `Idle → Starting → Recording → Stopping → Idle`；开始超时进入 `Uncertain(start)`，停止超时进入 `Uncertain(stop)`；外部开始/结束、旧操作号隔离、超时后不自动重复发送开关键。 |
| Chromecast 语音键 | `Sources/RemoteMic/BridgeAppModel.swift` | 开始前检查活跃状态；外部已活跃时点按模式直接采纳、不发送开始键；`Uncertain(start|stop)` 下再次按键先异步复核 CoreAudio，避免用旧样本误发开始或停止键；停止排空完成后异步复核 CoreAudio，仅在活跃时发送停止键；开始超时后复核发现已活跃则恢复录音，仍空闲才释放修饰键并收尾；非正常收尾立即关闭宿主请求的远端流，避免排空等待期间继续推流；停止超时且复核仍活跃时只重试一次停止键；启动短按未松开时先完成松开再发送停止短按。 |
| 生命周期 | `BridgeAppModel.startIfNeeded()` / `stop()` / `syncChromecastRuntimeState()` | 监听只在已启动、已包含 Chromecast 私有包且 Chromecast 开关开启时运行；关闭开关或退出应用时停止监听、取消超时并复位状态机。 |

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

本地测试包固定命名为 `SayAll.app`，通过宿主仓 `scripts/package-local-test-app.sh` 构建，不手拼命令。构建前设置 `SAYALL_PRIVATE_SOURCE_ROOT=<私有仓路径>`；测试包是测试产物，必须记录 `source_commit` 与是否 `dirty`，不得冒用 Tag，也不得作为分发候选。

日志由宿主 `AppLogger` 写入 `~/Library/Logs/RemoteMic/`。普通回退日志为 `runtime.log`；启用诊断公钥时为加密 `.rmlog`，按 [`Testing/RuntimeLogging.md`](RuntimeLogging.md) 的流程采集，解密遵守 `sayall-membership-ops` 的权限与审计规则。日志中不应出现第三方 bundle ID、进程名、设备名称、PID、音频内容或听写文本。

需要核对的稳定日志前缀：

```text
VOICE INPUT ACTIVITY phase=changed state=recording|other_device|idle ...
VOICE SESSION RECONCILE phase=start_requested|adopted|start_confirmed|start_ignored|stop_requested|stop_skipped|stop_wait|stop_confirmed|start_timed_out|stop_timed_out|stop_unconfirmed|stop_retry_requested|external_start|external_stop|external_end|recovered|device_mismatch|abandoned|reset|activity_changed ...
CHROMECAST VOICE fn_drive=taps|hold|adopt phase=start_tap|start_released|start_press|stop_tap|stop_skipped|start_skipped ...
CHROMECAST VOICE phase=started|uncertain|ended|stop_retry|attention|start_timeout|deferred|completed ...
```

## 前置条件

1. 按私有仓 PR #876 探针记录，先在目标工具中选择 SayAll 虚拟麦克风作为输入设备。
2. Vokie 必须在两个麦克风作用域都选择 SayAll：设置 → 麦克风 → 默认麦克风，以及「闪记和旁听」。
3. 目标工具的语音快捷键与宿主「语音输入」设置一致；Chromecast 语音模式与目标工具能力匹配。
4. 界面上有可输入文本框并保持焦点，便于观察工具是否真的开始/停止识别。
5. 使用包含 Chromecast 私有包的本地测试包，并确认 `~/Library/Logs/RemoteMic/` 可读取。
6. 记录待测包 `Info.plist` 中的版本与 Build、构建记录的 `source_commit` 和 `dirty` 状态；本地包不冒用发布 Tag。

## 用例

### 1. 正常点按开始与结束

适用：豆包、Typeless、微信输入法等只认点按/免按模式的工具。

1. 确认工具当前空闲，并已选择 SayAll。
2. 按 Chromecast 语音键一次开始。
3. 观察文本框出现语音面板/电平变化，随后停止说话。
4. 再按一次结束。

预期：

- 开始日志出现 `VOICE SESSION RECONCILE phase=start_requested ... result=send_start`，随后出现 `phase=start_confirmed ... result=recording`。
- 开始后 Chromecast 会话处于活跃状态，音频正常进入工具；First audio 不被 CoreAudio 查询或超时计时阻塞。
- 结束日志出现 `phase=stop_requested ... result=send_stop`，随后 `phase=stop_confirmed ... result=idle`。
- 文本框不再继续增长，工具录音面板消失。

### 2. 正常按住开始与结束

适用：Vokie PTT 等支持长按的按住模式。

1. 将 Chromecast 语音模式设为「按住说话」，目标工具支持长按。
2. 按住 Chromecast 语音键说话。
3. 松开语音键。

预期：

- 开始时只发送按下，不发送延迟松开；日志出现 `CHROMECAST VOICE fn_drive=hold phase=start_press`。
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
2. 在工具界面或工具自身超时/输入法切换中结束录音；典型场景是目标工具处于免按/点按模式时按键盘任意键结束。

预期：

- 监听发出 `VOICE INPUT ACTIVITY ... target_device_active=false`。
- 状态机发出 `phase=external_stop ... result=observed`，宿主会话收尾。
- 若当时按键仍按住，宿主会释放按键；不会额外发送停止点按把工具重新打开。
- 状态复位后，下一次按键可以正常开始新会话。

### 5. 开始超时

1. 使用不响应快捷键的目标工具或错误快捷键，使开始后 SayAll 始终不活跃。
2. 按 Chromecast 语音键开始，等待超过 3.0 秒。
3. 可选：在超时后让工具才开始录音，观察恢复与外部开始路径。

预期：

- 日志出现 `phase=start_timed_out ... result=uncertain`。
- 超时处理先读取 CoreAudio 最新状态；最新样本未活跃时在后台读取一次当前状态，不阻塞主线程。
- 仍空闲时：释放按住模式的修饰键或取消未完成的开始短按，日志为 `CHROMECAST VOICE phase=start_timeout result=released|release_failed|not_held`；宿主以 `cancelled.start_timeout` 收尾本次音频会话，不假装开始成功，并立即关闭宿主请求的远端流，避免音频/电平图在已收尾会话里继续。
- 复核发现目标设备已活跃时：不释放修饰键、不结束会话，状态恢复为 `Recording`，日志出现 `phase=recovered ... result=recording`；下一次结束按正常停止处理。
- 超时后若 CoreAudio 才变为活跃：按外部开始/恢复处理，不自动补发开始键；下一次用户操作再决定停止或采纳。
- 若在超时处理完成前再次按键且状态仍为 `Uncertain(start)`，运行时会先异步复核 CoreAudio，再用本次复核结果决定采纳活跃录音还是发送开始键；不得使用旧快照误翻转已活跃的工具。
- 不自动重复发送开始键。

### 6. 停止超时与再次按键重试

1. 正常开始录音后，让目标工具保持输入流不关闭，或模拟停止键未生效。
2. 结束 Chromecast 语音会话，等待超过 2.5 秒。
3. 保持工具仍活跃，再按一次 Chromecast 语音键。
4. 另测：等待工具实际停止（CoreAudio 空闲）后，再按一次 Chromecast 语音键。

预期：

- 第一次等待超过 2.5 秒后，日志出现 `phase=stop_timed_out ... result=uncertain` 与 `CHROMECAST VOICE phase=uncertain result=stop_timeout action=user_stop_again`；宿主不自动重发停止键。
- 超时期间若监听继续报告活跃，状态保持 `Uncertain(stop)`，日志出现 `phase=stop_unconfirmed ... result=still_active`；不得把仍活跃的旧会话当作新会话开始。
- 超时后再次按键时，先异步复核 CoreAudio，不在主线程阻塞：
  - 仍活跃：状态机返回 `retryStop`，日志出现 `phase=stop_retry_requested`，只发送一次停止手势（点按模式为停止短按；按住模式在键已松开时先按下再松开重发停止手势），日志 `CHROMECAST VOICE phase=stop_retry result=sent`；本次按键不发送开始键，也不启动新的宿主录音。
  - 已空闲：状态回到 `Idle`，随后按正常开始路径发送开始键并启动新会话。
- 停止重试后工具仍持续活跃，最多在下一次停止超时再次进入 `Uncertain(stop)`，不自动循环发送。

### 7. CoreAudio 已空闲时结束

1. 先通过外部方式结束工具录音，使 CoreAudio 已回到空闲。
2. 在宿主尚未收到/处理外部结束的极短窗口内结束会话，或直接在空闲状态调用结束路径。

预期：

- 出现 `phase=stop_requested ... result=skip_inactive` 或 `phase=stop_skipped ... result=already_inactive`。
- 停止排空完成后会在后台复核 CoreAudio；复核为已空闲时不发送停止点按，避免把工具从空闲翻转为录音。
- 按住模式仍释放可能按住的修饰键。
- 没有匹配的宿主会话时（`Idle` 或 `ExternalActive`），结束请求不得关闭外部新开始的录音。

### 8. 极快按下后立即结束（短按串行）

1. 点按模式开始后，在 120ms 内立即再次按结束。
2. 观察按键日志和工具状态。

预期：

- 先完成开始短按的松开，再发送停止短按的按下与松开；不会出现两个按下重叠或只发送一次点按。
- 日志依次出现 `phase=start_tap`、`phase=stop_tap`，没有遗留修饰键。
- 极快结束若 CoreAudio 还处于空闲且尚未确认活跃，可能跳过停止点按；之后若观察到活跃应转为外部活跃，下一次结束仍可收尾。详见方案 E1/E2。
- 若开始后 3.0 秒仍未确认活跃，按用例 5 处理；超时复核可能恢复为 `Recording`，也可能释放按键并收尾。

### 9. 停止排空中快速再按

1. 开始录音后按结束，宿主进入音频排空。
2. 在排空完成前再次按语音键。
3. 另测：停止超时或外部结束之后，在旧排空尚未回调时再次按键。

预期：

- 旧会话仍处于 `Recording` 且操作号匹配时：旧排空被取消，续用同一会话；日志出现 `CHROMECAST VOICE phase=resumed ... reason=rapid_repress`。不会发送新的开始键；旧停止回调不能停止新会话或释放新的按键状态。
- 旧会话已不在 `Recording`（例如 `Uncertain` 或外部已结束）时：运行时不续用旧会话，取消旧排空、释放旧按键并记录 `phase=restarted reason=session_not_recording`，然后按新会话路径处理；旧停止回调带旧操作号，不会改动新会话。
- 若排空已经完成、状态机处于 `Stopping`，快速再按会作为新会话发送开始键；旧超时回调带旧 operation ID，不会改动新会话。

### 10. 设备不匹配

1. 让目标工具录音，但把工具输入设备改为内置麦克风而不是 SayAll。
2. 触发一次开始并向宿主请求开始会话。

预期：

- `VOICE INPUT ACTIVITY` 报告 `state=other_device`，`target_device_active=false`。
- 状态不进入 `Recording`；日志出现 `VOICE SESSION RECONCILE phase=device_mismatch operation_id=<id> ... result=other_device_active target_active=false`。
- 若 Chromecast 正在尝试开始，日志出现 `CHROMECAST VOICE phase=attention result=check_input_device operation_id=<id>`。
- 本阶段没有新增提示页面；验收时检查日志，并把工具输入设备改回 SayAll 后重试。

### 11. Vokie 双麦克风作用域

1. 打开 Vokie 设置 → 麦克风。
2. 将默认麦克风改回非 SayAll，再选择 SayAll。
3. 将「闪记和旁听」麦克风也选择 SayAll。
4. 分别测试 Fn 长按（PTT）和 Option+Space 切换录音（需先按私有仓探针说明切到 ABC 输入源）。

预期：

- 两个作用域都使用 SayAll 时，两种路径都能观察到开始/结束；只配置一个作用域时，另一路径应表现为设备不匹配或无可观察转换，不得误判为恢复成功。
- Vokie 双设备同时活跃时，活跃进程计数与目标进程计数符合实际；不得因进程名或 bundle ID 猜测目标。

### 12. 移动端、Watch、Web 和小程序兼容

1. 使用现有移动端/手表/Web/小程序客户端，不修改客户端版本。
2. 分别执行开始、停止和弱网/取消操作。

预期：

- 客户端仍走既有 `voiceStart` / `voiceStop` 协议，行为与本功能合入前一致。
- 宿主日志和界面不出现协议字段新增或破坏性变化。
- CoreAudio 监听只在宿主自身需要时运行；移动端协议优化（sessionId、voiceReady、租约等）留待第二阶段。

### 13. 无私有包构建

```bash
SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain
```

预期：

- 公开兼容构建编译并运行，不需要私有 Chromecast 包。
- Chromecast 语音链路保持惰性；不会访问私有包或产生 Chromecast 语音键事件。
- 公开模式下 CoreAudio 监听不启动，不枚举系统音频进程。

### 14. 关闭 Chromecast 开关与退出应用

1. 开启 Chromecast 并触发一次语音会话后，关闭 Chromecast 开关。
2. 重新开启后可再次开始语音会话。
3. 语音会话进行中退出应用。

预期：

- 关闭开关后监听停止、状态机复位、Chromecast 运行时停止；不会继续轮询 CoreAudio。
- 重新开启后监听重新开始，首次快照可正常采用。
- 退出时释放可能按住的 Fn/修饰键，取消延迟松开与超时任务；下一次启动不会继承旧会话状态。

## 失败判定

满足任一条件即判定本手册验收失败：

1. 任一预期日志缺失、状态与用例不符，或出现未说明的状态迁移。
2. 开始/停止超时后自动重复发送开始键或停止键，或把仍活跃的旧会话当作新会话开始。
3. Fn 或其他修饰键卡住；快速按结束留下按住状态；点按模式出现两个按下重叠。
4. CoreAudio 已空闲仍发送停止点按，或工具已外部结束仍被重新唤醒。
5. 开始路径在主线程同步执行 CoreAudio 查询，导致明显卡顿或首帧音频延迟。
6. 监听在公开构建、关闭 Chromecast 开关或应用退出后仍运行。
7. 日志出现第三方 bundle ID、进程名、PID、设备名称、音频内容、听写文本、用户账号、Token 或 Secret。
8. 公开模式或含私有包模式任一构建失败；单元测试失败；移动端/Watch/Web/小程序出现协议回归。
9. 真实设备结果与构建、自动化结论混用，或把本地测试包当作分发候选。

## 回归检查

每次改动本功能后至少执行：

```bash
# 定向单元测试
SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain \
  --filter 'VoiceInputActivityMonitorTests|VoiceSessionStateReconcilerTests|ChromecastIntegrationTests|ATVVProtocolTests|VoiceFunctionKeyLatchTests'

# 公开模式构建与完整测试
SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain
SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain

# 含 Chromecast 私有包构建
SAYALL_PRIVATE_PLATFORM_MODE=public \
SAYALL_CHROMECAST_PACKAGE_PATH=<私有仓>/packages/audio-input-kit/chromecast \
swift build --disable-keychain

# 仓库治理与格式
scripts/verify-repository-governance.sh origin/main
scripts/check-repository-boundaries.sh
scripts/verify-localizations.sh
scripts/test.sh --list
git diff --check
```

自动化覆盖边界：

- `VoiceInputActivityMonitorTests`：CoreAudio 分类器（自有 PID、bundle 前缀边界、其他设备、空 UID、无设备进程）、异步读取、去抖、轮询、停止后迟到回调隔离、`readActivityNow` 不改写已发送状态、`latestObservedSnapshot` 语义。
- `VoiceSessionStateReconcilerTests`：开始/采纳/忙/忽略、开始与停止超时、外部开始与结束、`Uncertain(stop)` 重试、旧操作号隔离、设备不匹配日志、复位。
- `ChromecastIntegrationTests`：语音会话状态闭环的源码契约、第三方目标禁用检查、现有 Chromecast 按键与语音链路回归。
- `ATVVProtocolTests`：Chromecast 语音调用点与既有 ATVV 行为契约。
- `VoiceFunctionKeyLatchTests`：独立 owner 的按下/松开与 `isHeld(by:)`。
- 真机按键、真实工具授权和实际 CoreAudio 进程行为仍须按用例 1–12 人工验收；自动化不能替代。

## 日志与隐私核对

- 允许记录：`operation_id`、`source`、状态迁移、`target_active`、`other_active`、`active_processes`、`target_processes`、超时毫秒数、固定结果 token。
- 禁止记录：第三方 bundle ID、进程名、PID、设备名称、音频内容、听写文本、用户账号、Token、Secret。
- 收集：按 [`Testing/RuntimeLogging.md`](RuntimeLogging.md) 记录日志目录、文件权限与版本信息；加密 `.rmlog` 使用受控解密流程，不把私钥或解密内容提交到仓库。
- 核对重点：`VOICE SESSION RECONCILE` 与 `CHROMECAST VOICE` 每条记录都应能通过 `operation_id` 关联；`VOICE INPUT ACTIVITY` 只出现聚合计数和状态 token。

## 验收边界

- 自动化：CoreAudio 分类器、监控去抖/轮询/异步复核、状态机迁移、Chromecast 接线契约已由单元测试覆盖。
- 构建：公开模式与含 Chromecast 私有包模式分别验证；二者不能互相替代。
- 真机：需按本手册在真实 Chromecast 遥控器与真实输入工具上验收；探针历史结果只作为基线，不代替本版本验收。
- 测试、构建、部署和真实设备验收的结论必须分别记录。
- 已知未完成项：
  - 校准/设备不匹配/停止超时的用户界面提示尚待可操作 HTML 设计稿确认。
  - 移动端协调器接入与第二阶段协议（sessionId、voiceReady、幂等、租约）未在本阶段实现。
  - `Uncertain` 后没有自动释放/重发开关的 UI 状态提示；当前通过日志与下一次用户操作闭环。

## 本次自动化与构建记录

日期：2026-12-27。以下结论只代表本机自动化与构建，不代表真实遥控器/输入工具验收。测试源码为已合并最新 `origin/main@61e1cafa` 的分支工作树（merge commit `ce028795`）；基线 `origin/main@488d0d6c`；实现 Commit 以 PR head 为准，验证时工作树干净（`dirty=false`）。本次未构建本地测试包。

同步最新主线后复核：#1471（Fn 点按持久化与 Vokie 默认按住）、#1472（升级输入源处理）、#1455/#1457（默认输出重连与音频路由日志）等提交已合入；合并无冲突。主线在 `BridgeAppModel` 中新增的 Chromecast 在途音频恢复门禁与现有 `chromecastVoiceActive`、`chromecastVoiceStopping`、`pendingChromecastVoiceStart` 状态兼容；本次未改动本功能接口，仅合并主线并重跑验证。

| 项目 | 命令 | 结果 |
| --- | --- | --- |
| 定向状态机/监听/接线测试（公开模式） | `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter 'VoiceInputActivityMonitorTests|VoiceSessionStateReconcilerTests|ChromecastIntegrationTests|ATVVProtocolTests|VoiceFunctionKeyLatchTests'` | PASS（85 tests / 6 suites） |
| 定向状态机/监听/接线测试（含 Chromecast 私有包） | `SAYALL_PRIVATE_PLATFORM_MODE=public SAYALL_CHROMECAST_PACKAGE_PATH=<私有仓>/packages/audio-input-kit/chromecast swift test --disable-keychain --filter 'VoiceInputActivityMonitorTests|VoiceSessionStateReconcilerTests|ChromecastIntegrationTests|ATVVProtocolTests|VoiceFunctionKeyLatchTests'` | PASS（85 tests / 6 suites） |
| 公开宿主构建 | `SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain` | PASS |
| 公开宿主完整测试 | `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain` | PASS（2079 tests / 140 suites） |
| 含 Chromecast 私有包完整测试 | `SAYALL_PRIVATE_PLATFORM_MODE=public SAYALL_CHROMECAST_PACKAGE_PATH=<私有仓>/packages/audio-input-kit/chromecast swift test --disable-keychain` | 2084/2085 PASS；`BuildSigningTests.releaseControlPlaneFixtureHasExecutableRegressionCoverage` 失败：脚本 `scripts/test-macos-release-flow.sh` 的 `env -u` 列表未清除 `SAYALL_CHROMECAST_PACKAGE_PATH`，注入该变量时发布门禁夹具结果与公开模式不同。公开模式同一测试 PASS；未修改发布脚本。 |
| 含 Chromecast 私有包构建 | `SAYALL_PRIVATE_PLATFORM_MODE=public SAYALL_CHROMECAST_PACKAGE_PATH=<私有仓>/packages/audio-input-kit/chromecast swift build --disable-keychain` | PASS |
| 仓库治理检查 | `scripts/verify-repository-governance.sh origin/main` | PASS |
| 仓库边界检查 | `scripts/check-repository-boundaries.sh` | PASS |
| 本地化检查 | `scripts/verify-localizations.sh` | PASS（2 directories） |
| 独立自检 | `SKIP_SWIFT_PACKAGE_BUILD=1 scripts/test.sh` | PASS（50 passed / 0 failed） |
| 差异格式检查 | `git diff --check` | PASS |
| 真实 Chromecast 与输入工具验收 | 按本手册用例 1–14 | 待执行 |

## 最新主线同步复跑（2027-01-01）

合并 `origin/main@299d259097705b31f3cabaa68be880037a9fcc96`（merge commit `45768fb8`）。`VoiceFunctionKeyLatch` 合并冲突采用主线 `contains(_:)` API，Chromecast 调用与源码契约测试同步更新；`OnboardingView`、`OnboardingFlowTests`、`ChromecastIntegrationTests` 等自动合并结果已复核。验证时工作树干净（`dirty=false`），未构建本地测试包。

| 项目 | 命令 | 结果 |
| --- | --- | --- |
| 定向语音/Chromecast 测试（公开模式） | `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter 'VoiceInputActivityMonitorTests|VoiceSessionStateReconcilerTests|ChromecastIntegrationTests|ATVVProtocolTests|VoiceFunctionKeyLatchTests|VoiceStartResponsivenessTests|SoftwareFnTriggerRecoveryPolicyTests|RemoteVoiceFunctionMapperTests|VoiceMappingHealthPolicyTests'` | PASS（178 tests / 10 suites） |
| 定向语音/Chromecast 测试（含 Chromecast 私有包） | `SAYALL_PRIVATE_PLATFORM_MODE=public SAYALL_CHROMECAST_PACKAGE_PATH=<私有仓>/packages/audio-input-kit/chromecast swift test --disable-keychain --filter 'VoiceInputActivityMonitorTests|VoiceSessionStateReconcilerTests|ChromecastIntegrationTests|ATVVProtocolTests|VoiceFunctionKeyLatchTests|VoiceStartResponsivenessTests|SoftwareFnTriggerRecoveryPolicyTests|RemoteVoiceFunctionMapperTests|VoiceMappingHealthPolicyTests'` | PASS（178 tests / 10 suites） |
| Onboarding 定向测试（公开 / 含 Chromecast 私有包） | `swift test --disable-keychain --filter OnboardingFlowTests` | 均 PASS（158 tests / 1 suite） |
| 公开宿主完整测试 | `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain` | PASS（2192 tests / 152 suites） |
| 含 Chromecast 私有包完整测试 | `SAYALL_PRIVATE_PLATFORM_MODE=public SAYALL_CHROMECAST_PACKAGE_PATH=<私有仓>/packages/audio-input-kit/chromecast swift test --disable-keychain` | 2197/2198 PASS；`BuildSigningTests.releaseControlPlaneFixtureHasExecutableRegressionCoverage` 失败：脚本 `scripts/test-macos-release-flow.sh` 的 `env -u` 列表仍未清除 `SAYALL_CHROMECAST_PACKAGE_PATH`，注入该变量时发布门禁夹具结果与公开模式不同。公开模式同一测试 PASS；未修改发布脚本。 |
| 公开 / 含 Chromecast 私有包构建 | 对应模式 `swift build --disable-keychain` | PASS |
| 仓库治理、边界、本地化、plist、自检与差异格式 | `scripts/verify-repository-governance.sh origin/main`、`scripts/check-repository-boundaries.sh`、`scripts/verify-localizations.sh`、`plutil -lint Resources/Info.plist`、`SKIP_SWIFT_PACKAGE_BUILD=1 scripts/test.sh`、`git diff --check` | PASS（自检 50 passed / 0 failed） |
| 真实 Chromecast 与输入工具验收 | 按本手册用例 1–14 | 待执行 |

## 回滚边界

- 本功能不新增持久化配置键、数据库迁移或协议字段；回滚只需回退对应提交。
- 回滚后 Chromecast 恢复原有开环快捷键驱动；旧版本不会读取新代码或新配置。
- 升级边界：旧版本仍可启动和收发语音；新版本不改变已有设置文件格式。
