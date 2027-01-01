# 运行日志运维验收

## 适用范围

本手册验证当前 `.rmlog` 会话文件、顺序元数据、公钥缺失回退和普通运行日志的脱敏边界。`.rmlog` 是二进制加密文件，不能用 Finder 直接打开，也不能把它当作 UTF-8 `runtime.log` 阅读。

## 测试前准备

1. 记录待测版本、Build 和 App 进程 PID；退出其他 SayAll 实例。
2. 不清空或覆盖 `~/Library/Logs/RemoteMic/`，保留既有文件用于回收和权限检查。
3. 本地测试使用临时目录和测试公钥；测试私钥只在测试进程内存中生成，不写入仓库。
4. 所有 SwiftPM 命令使用 `--disable-keychain`。

## 用例 1：会话文件与权限

1. 在配置了测试/构建公钥的包中启动 App，触发一次普通设置操作。
2. 查看 `~/Library/Logs/RemoteMic/` 中新出现的 `sayall.app-YYYY-MM-DD-session-XXXXXXXX.rmlog`。
3. 检查目录权限为 `0700`、文件权限为 `0600`，文件头为 `RMLG2`。
4. 重启 App，再触发一次操作，确认创建新的 session 文件，不覆盖旧文件。

预期：文件正文不能直接读出 `APP`、用户文字或其他明文；解密后每条记录包含 UTC 时间、`pid`、`ver`、`build` 和单调递增 `seq`。不同进程追加时不能产生交叉或半条记录。

失败判定：出现明文回退、权限过宽、第二次启动覆盖旧文件、记录缺少 `seq`，或日志目录出现用户目录之外的路径/身份信息。

## 用例 2：公钥缺失使用普通日志

1. 使用未注入 `SAYALL_DIAGNOSTIC_PUBLIC_KEY_BASE64` 且 Bundle 没有 `SayAllDiagnosticPublicKey` 的本地包启动。
2. 触发普通日志和一次类型化环境事件。
3. 检查日志目录与系统开发日志。

预期：不创建 `.rmlog`；日志写入 `~/Library/Logs/RemoteMic/runtime.log`。普通日志仍只包含脱敏的稳定字段，目录权限为 `0700`、文件权限为 `0600`。系统开发日志最多记录 `encryption_public_key_missing` 等稳定原因。App 不崩溃，Sentry 仍不会因为缺少本地公钥而自动启动。

## 用例 3：内部包必须拒绝缺失或无效公钥

1. 不设置 `SAYALL_DIAGNOSTIC_PUBLIC_KEY_BASE64`，以 `REQUIRE_DIAGNOSTIC_PUBLIC_KEY=1` 运行 `scripts/build-app.sh`。
2. 分别传入无效 Base64、解码后不是 32 字节的值，重复构建。
3. 使用有效的 32 字节 Curve25519 公钥完成构建，再以 `REQUIRE_DIAGNOSTIC_PUBLIC_KEY=1 scripts/verify-app.sh /path/to/SayAll.app` 验证最终 App。
4. 从最终 App 的 `Info.plist` 移除或损坏 `SayAllDiagnosticPublicKey`，确认最终验证失败。

预期：前三种无效输入都在签名和上传前失败；有效公钥被写入最终 `Info.plist` 且最终 App 验证通过；最终资产缺失或损坏该字段时不得继续作为内部测试包分发。验证输出不得打印公钥或对应私钥。

## 用例 4：顺序、控制字符和大小上限

运行：

```bash
swift test --disable-keychain --filter AppLoggerTests
```

预期测试覆盖：加密记录、普通日志回退、内部测试解密、`seq` 顺序、控制字符归一化、诊断摘要的 BEGIN/FIELD/END 顺序、文件大小上限和 XCTest 进程禁用共享日志。

失败判定：任何测试失败，或为了测试读取了生产用户文件。

单段默认上限为 10 MB，即 10,000,000 字节，包含文件头、长度字段与 AES-GCM 开销。定向回归先写入超过 2 MiB 的测试记录，确认仍为一个文件；再写入超过 10 MB 的总量，确认生成下一段、每段不超过上限，且全部记录均能按连续序号解密。文件名日期表示会话启动日期，跨日后继续使用同一会话的 part 编号。

### 交错重复发现日志

1. 在隔离测试中交替输入多个 central 的电源观察、扫描观察以及 Chromecast 发现和不可用状态，持续超过 60 秒。
2. 插入连接失败、实际 Ready、正常语音终态和类型化诊断事件，再显式 flush。
3. 解密并合计首条观察与 `repeat_count`，核对输入总数。

预期：每种观察的首次记录可见，交错重复进入 60 秒摘要。摘要包含准确计数、首末时间和最后观察，连接序号更新保留在最后观察中。最多 32 组，淘汰前结算计数。失败、Ready 和语音终态逐条保留且前面的摘要先结算。下轮发现重新输出首条。Chromecast 保留结构化连接及宿主状态，省去重复本地化文案。

失败判定：计数不符、关键事件被合并、缺少恢复后首次记录、组数无界增长，或加密、轮转和序号校验失败。

2026-11-11 候选使用生成的 5,518 次电源抖动测试，以及用户授权日志的本地回放。回放输入 87,819 条，按已移除的文案入口扣除 11,043 条后，生产日志器输出 19,561 条、5,162,921 字节。该结果验证记录减量，不证明系统蓝牙抖动已消除。真实睡眠与硬件行为验收单独记录。

## 用例 5：内部解密工具边界

1. 由受控支持环境取得与构建公钥对应的私钥，不将私钥复制到用户机器或公开仓库。
2. 使用内部工具解析 `RMLG2` 头、解包文件密钥，再按长度前缀和 `seq` 顺序解密 AES-GCM 记录。
3. 篡改一条记录或关联数据后再次解密。

预期：原文件可按时间和 `seq` 顺序读取；篡改记录验证失败并停止该记录，不把损坏内容当作成功日志。公开 App 只负责加密，不具备解密能力。

## 用例 6：普通日志隐私

触发权限、蓝牙、音频、输入工具和语音会话的成功、失败、取消、超时、重试与恢复路径，并由内部工具查看解密结果。

预期：只出现稳定分类、错误 domain/code、计数、样本数和耗时；不出现用户语音、文字、剪贴板、路径、窗口标题、BLE 地址/名称、CoreAudio UID、第三方 App 私有配置或凭据。`received`、`decoded`、`enqueued` 不得被记成最终成功。

## 用例 7：公开构建不包含私有诊断传输

确认公开仓库没有 Sentry 依赖、DSN 注入或私有 Package 路径：

```dotenv
SAYALL_DIAGNOSTIC_PUBLIC_KEY_BASE64=
```

执行：

```bash
swift test --disable-keychain --filter DiagnosticLogUploaderTests
```

预期：公开构建返回 `serviceNotConfigured`，不调用私有传输、不初始化 Sentry、不读取本地 `.rmlog`，本地日志不被删除。

## 用例 8：Sentry 发送内容（需受控 DSN）

只有在私有 Package 和私有受控构建环境提供测试 DSN 后执行；不使用生产账号或真实用户数据。公开仓库本身不执行该用例。

1. 在安全事件存储中放入一个批准的环境快照、一个未批准的公开事件，以及可选私有 provider 的安全记录。
2. 点击“发送诊断信息”或调用上传器测试入口。
3. 在 Sentry 测试项目检查事件。

预期只产生批准的 `PUBLIC_EVENT` 和通过独立 schema 校验的 `PRIVATE_EVENT`。公开字段限于 `LOGGING.md` 白名单；公开事件跨重启测试见 [加密诊断验收用例 H](EncryptedDiagnosticLogs.md#用例-h公开事件跨重启与发送确认)；私有事件只包含通用信封、稳定业务阶段、粗粒度状态、原因码、重试、耗时和短生命周期关联号。无 User、Tags、Contexts、附件、崩溃、Session、性能、网络、Breadcrumb、IP、Bundle ID、路径、身份或真实业务对象标识。

以下情况必须被拒绝：公开事件未知字段、重复保留字段、换行、URL、路径、自由文本、邮箱、Token、验证码、原始订单/支付标识、checkout URL、价格、精确权益到期时间、Bundle/Package 名称、BLE 名称和 `localizedDescription`。发送失败不得把私有记录标记为已上传。

## 自动化与人工边界

- 自动化可证明格式、字段白名单、加密写入、公钥缺失回退、DSN 缺失和 Sentry 发送器调用边界。
- 2026-09-27 已在受控测试项目完成真实网络发送、控制台字段检查、私有事件成功确认、重复发送去重和内部工具解密测试；仓库 `.env` 仍保持 DSN 与公钥为空。
- 仍需在生产环境单独验收生产私钥保管/轮换，以及真实用户主动提供现场日志后的支持流程。
- 全量回归命令：

```bash
swift test --disable-keychain
swift build --disable-keychain
git diff --check
```

## 用例 9：RC003 音频链路诊断与日志预算

适用范围：PR 653 的日志补全候选。蓝牙回调仍在主线程。原尾部缺失问题未修复。

自动化命令：

```bash
swift test --disable-keychain --disable-sandbox --filter ATVVAudioDiagnosticsTests
```

预期：接受和拒绝计数完整，停流后尾包进入唯一终态。配置或 Fn 缓冲未排程时，不得因播放器 pending 为零而宣称成功。输出超时与共享 generation 标为未知。诊断不发送协议命令，不 flush，不修改 Fn。

日志预算：新 ATVV 诊断每 10 秒最多一条 progress，每段最多 12 条 progress；started、first_pcm、trigger_context、stopping、completed 各最多一次。software_trigger 的 down/up 各最多一次；receive_stalled、receive_resumed 各最多一次。该模块每段最多 21 条；其他组件沿用既有事件行并补关联字段。20,000 个拒绝包及有效 PCM 包回放，各自总诊断文本小于 16 KB。含软件键、重复静默和恢复的完整 20,000 包回放小于 20 KB。上述数字不代表整个 App 的日志大小上限。

补充自动化预期：

- 不发送 STOP 且不再投递音频时，两秒观察器输出一次 receive_stalled，终态保持 pending。它不关闭麦克风、不松键、不清缓存。
- 回调恢复时输出一次 receive_resumed；再次停收只累计 silence_episodes。停止后观察器不继续写日志。
- 主线程观察任务迟到时，observation_max_lag_ms 记录该任务自身迟到。callback_wait_ms 与 transport_arrival 仍为 unknown。
- 软件键按会话关联 down/up。software_down_to_first_pcm_ms 和 software_up_to_last_playback_ms 使用单调时钟。后一个值为正，表示尾音播放晚于软件键提交。
- 按键提交失败后重试成功时，最终字段记录成功和失败次数，边沿日志不重复。始终标记 target_response=unknown。
- 配置缓冲上限 32,000 样本、Command 缓冲上限 8,000 样本沿用主线。超过上限时分别累计 buffer_configuration_overflow_samples 和 buffer_command_overflow_samples。
- 缓冲取消和配置失败分别计数。dropped_samples 必须包含这些损失；确认丢失时不得写 completion=normal。

真实环境步骤：

1. 使用真实 RC003 与目标语音工具，记录版本、Build 和测试时段。
2. 分别说短句、10 秒和 30 秒长句；正常松键后等候 10 秒。
3. 快速连续录制三段，核对每段首字和尾字。
4. 在录音中断开遥控器，再连接并录制一段。
5. 分别测试输出已就绪与冷启动配置、录音启用与禁用、Fn 模式启用与关闭，以及左右 Command 和 Right Option。
6. 使用现有诊断入口收集加密 rmlog，由内部支持环境按 seq 解密。

每步预期：用户行为与主线相同；每段可沿 operation_id 关联入口、拒绝、解码、路由、播放和录音结果。断连有异常原因，恢复使用新的关联号。正常结果只证明已收到的样本完整播放，外部工具结果仍须人工核对。

失败判定：逐音频包输出、同段多个终态、尾包丢弃未入账、缓冲被记为播放成功、下一段样本被计为上一段成功，或日志出现文字、音频、设备身份、路径和凭据。

未知边界：主线程回调前排队、无线到达、真实硬件按下和外部工具收音不可观察。Fn 只记录全局可见事件时间。现有公开转写捕获只记录 text_present，不记录正文，也不自动启用捕获。

2026-10-13 初版：定向 101 项 / 6 套及全量 857 项 / 67 套通过，构建通过。补充日志版：定向 99 项 / 5 套通过；本次全量 863 项 / 67 套和构建通过。本轮自动化覆盖上述账目与体积规则；真实设备、首字延迟、尾字完整、第三方工具文字和加密现场采集尚未验收。Bug 记录见 [RC003 诊断](../Bugs/2026-10-13-rc003-audio-delivery-rate-shortfall.md)。

## 用例 10：语音键映射、Fn 观察与来源

适用于语音键诊断补充后的构建。使用原日志目录和现有加密日志收集入口，记录测试时间、版本与 Build。

1. 启动包并复制首次使用诊断。核对启动的 `APP BUILD` 和复制内容中的 `source_revision`、`build_channel`、`source_dirty`、`private_platform_version`。预期为产物已写入的值，旧包或字段缺失时为 unknown。
2. 在开启普通按键映射且输入监控、辅助功能均有效的前提下，按放遥控器语音键。查看 `HID VOICE_USAGE source_kind=f5|letter_i edge=down|up`。重复按住报告只产生一次边沿；字段不含原始报告、设备身份或任意键值。该分类只证明遥控器报告被观察到。
3. 核对最近 `VOICE FN MAPPING` 的 `operation_id`、`voice_readback` 和 `voice_readback_verified_services`。写入成功而回读不一致必须显示 mismatched。回读一致仍须保留 `native_delivery=unknown`。
4. 在 SayAll 自身窗口和其他 App 输入框分别按放真实 Fn，再做一段遥控器语音。预期 ATVV 的 `trigger_context` 与终态含相同映射操作号，以及模式、触发路径和 `fn_event_tap_running`。`fn_source=session_tap_unattributed` 只说明现有事件 tap 看到 Fn，无法归属某只设备；最近按下年龄需要与本段时间核对。
5. 关闭映射或撤销权限、取消录音、断连后恢复，并快速连续录两段。预期停止或 tap 禁用清空旧 Fn 观察，下一段的 Fn 释放不会成为上一段的释放证据。无观察时为 `fn_down_observed=false` 和 unknown 耗时，不能直接判定投递失败。
6. 通过目标工具可见界面确认收音和文字结果，并与日志分开记录。正常音频仍要求零 interrupted、零 pending 和 normal 结束。`target_response`、`transcript_commit`、`external_capture` 继续如实为 unknown。

失败判定包括来源字段输出无效值、一般键或原始报告进入日志、回读被误记为系统 Fn 送达、前一会话混入下一会话边沿，以及增加语音开始等待、改变正常结束排空或重复触发。

自动化命令为 `swift test --disable-keychain --filter 'VoiceKeyDiagnosticTests|ATVVAudioDiagnosticsTests|ShortcutLifecycleTests|RemoteVoiceFunctionMapperTests|PreferredInputSourceMonitorTests'`。模拟事件与构建仅证明各自边界。Intel 实机 Fn、正常首尾字和目标工具文字须独立验收。

## 用例 11：Typeless Fn 组合诊断

适用于 2026-11-20 之后包含 Fn 诊断的构建。本用例不要求用户做 A/B 测试；按正常方式使用 SayAll 和 Typeless，故障后导出诊断日志。

1. 启动 App，确认 `VOICE KEY fn_snapshot source=launch` 出现。未授予辅助功能时应为 `result=skipped reason=accessibility_denied`，不能写 `result=observed`。
2. 按一次物理 Fn，再按 `Fn + T`，然后松开。确认 `fn_observe` 的按下、`fn_combo_observe` 和松开三条都可按时间对应；普通按键不得产生 Fn 行。
3. 如果开启“用所选麦克风说话”，重复第 2 步，并确认出现 `source=hid_tap` 的 `fn_observe`。
4. 退出 App，确认 `source=terminate_begin` 和 `source=terminate_end` 均出现。
5. 在 Typeless 中复现快捷键失效后，导出诊断日志并记录时间、版本、Build、macOS 版本、Typeless 版本和是否开启 Mac 麦克风。

预期日志：

```text
VOICE KEY fn_snapshot source=launch result=observed fn_flag=false key63_down=false secure_input=false system_fn_usage=do_nothing voice_key_mode=fn voice_fn_tap=false voice_tool=<tool>
VOICE KEY fn_observe source=session_tap tap=session phase=observed synthetic=false pressed=true event_timestamp_ns=<n>
VOICE KEY fn_combo_observe source=session_tap tap=session phase=observed synthetic=false primary_kind=unclassified event_timestamp_ns=<n>
VOICE KEY fn_observe source=session_tap tap=session phase=observed synthetic=false pressed=false event_timestamp_ns=<n>
```

失败判定：普通输入被写成 Fn 观察、记录按键码或字符、方向键/Home 等伪 Fn 键生成组合行、未授权却写 `result=observed`、只有 `fn_submit edge=down` 没有 `edge=up` 却被写成功，或把 `fn_submit result=submitted` 写成 Typeless 已触发。

判定顺序：

- `key63_down=true` 且前一会话有 `fn_submit edge=down` 没有 `edge=up`，或有 `fn_observe pressed=true` 没有对应的 `pressed=false`：Fn 残留（软件注入或遥控器硬件映射）。
- `fn_observe` 的 HID 层存在、session 层缺失：事件在 HID 与 session 之间被消费。
- HID 和 session 都存在，`SHORTCUT CAPTURE has_function=true`：SayAll 已观察到 Fn，失败点在外部工具或其上游。
- `system_fn_usage=assigned` 或 `secure_input=true`：外部系统配置或安全输入边界。

自动化命令：

```bash
SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain \
  --filter 'FnKeyDiagnosticsTests|KeyboardEventSuppressorTests|ShortcutCaptureMonitorTests|VoiceKeyModeTests'
```

自动化只证明字段、分类和保守结果；真实物理 Fn、Typeless 和遥控器仍需现场日志。日志只包含稳定枚举、布尔值、计数和进程内时间戳，不包含按键内容、字符、前台 App、设备身份或第三方私有状态。

## 用例 12：语音有声音但没有文字的归因日志

适用于 2026-12-05 之后包含输入框文字长度时间线的构建。2026-12-12 起不再包含输入法面板观察器；日志中不应再出现 `VOICE PANEL OBSERVATION`。前提是音频终态为 `completion=normal`，并且目标工具对语音有反应。按正常方式复现一次“有声音、没有文字”，然后导出日志。

1. 每次语音会话应有一行 `TRANSCRIPT CAPTURE target_ready ... field_role=<角色>`。
2. 有文字时，`TRANSCRIPT CAPTURE saved` 行的 `text_changes` 大于 0，`text_final_characters` 等于 `characters`。
3. 没有文字时，`TRANSCRIPT CAPTURE canceled` 行应显示 `text_changes=0`。如果 `text_changes` 大于 0，先看 `text_decreases` 和 `text_last_change_ms`。`text_decreases` 大于 0 不表示文字丢失。语音输入工具会在语音过程中修改已输出的文字。如果结束时 `text_final_characters` 等于 `text_initial_characters`，说明语音输入工具写过文字，又把它改回原样，最终没有留下文字。
4. 出现 `canceled reason=discontinuous_after_finish` 时，记录 `text_before_characters`、`text_after_characters`、`selection_before` 和 `selection_after`。这四个值说明输入框里变化的位置和长度。
5. 核对语音开始和结束时的 `VOICE KEY fn_snapshot`。`option_pressed`、`command_pressed`、`shift_pressed`、`control_pressed` 在语音结束时都应为 `false`。

预期日志（无文字的一次会话）：

```text
TRANSCRIPT CAPTURE target_ready retry=false field_role=AXTextArea
TRANSCRIPT CAPTURE canceled reason=timeout text_changes=0 text_decreases=0 text_first_change_ms=none text_last_change_ms=none text_initial_characters=<n> text_final_characters=<n> text_max_characters=<n> text_selection_location=<n> text_selection_length=<n> text_focus_changed_samples=0 text_unavailable_samples=0
```

失败判定：日志出现输入框文字；`text_changes=0` 时输出 `text_first_change_ms` 的数值；日志再次出现 `VOICE PANEL OBSERVATION` 或对输入法进程做 AX 轮询。

归因边界：`text_changes=0` 只证明文字没有到达被观察的输入框。它不能单独区分输入法没有识别出文字和识别后没有提交。下结论前必须结合用户看到的面板结果和输入框时间线；不得读取或要求输入法面板内部文字。

自动化命令：

```bash
SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain \
  --filter 'TranscriptCaptureCoordinatorTests|FnKeyDiagnosticsTests'
```

日志量：每次语音会话只增加 `TRANSCRIPT CAPTURE` 行上的长度、光标和焦点字段，不产生输入法面板观察行，也不按 250 毫秒轮询第三方进程的 AX 树。

## 用例 13：软件 Fn 首按闭环恢复日志

适用于 2026-12-31 之后包含首按恢复的候选构建。前提：Fn 按住模式、语音输入工具「其他」、开启自动切换输入法；仅使用测试短句。关联字段为 `operation_id`，不记录输入法名称、系统输入源 ID 或用户内容。

1. 彻底退出 App，把当前输入法切到其他来源，启动后首次按住语音键并朗读带明显首词/尾词的短句。
   - 正常无回漏或读端很快打开：核对 `VOICE KEY fn_submit mode=fn edge=down ... target_response=unknown` 后出现 `VOICE START GATE phase=released ... reason=reader_opened ... prefix_enqueued=true prefix_preserved=true reader_confirmed=true target_delivery=unknown target_response=unknown first_pcm_to_release_ms=<n>`；不得出现 `fn_trigger_retry`，也不得重复 `fn_submit edge=down`。
   - 首次合成 Fn 回漏且读端关闭：按顺序出现 `VOICE KEY fn_trigger_ack phase=echo_observed attempt=1 echo_ms=<n>` → 最多一次 `VOICE KEY fn_trigger_retry phase=started attempt=1 reason=target_reader_not_opened reader_state=false buffered_prefix_samples=<n> buffered_prefix_batches=<n>` → `VOICE KEY fn_trigger_retry phase=retry_down attempt=1 ...` → `VOICE START GATE phase=released reason=reader_opened ... prefix_enqueued=true prefix_preserved=true reader_confirmed=true` → `VOICE KEY fn_trigger_ack phase=completed ... attempt=1 trigger_attempts=2 result=reader_opened ... prefix_preserved=true target_delivery=unknown target_response=unknown`。
   - `prefix_enqueued=true` 只证明前缀按顺序进入本机虚拟音频队列；`prefix_preserved=true` 还要求读端已确认打开。`target_delivery=unknown` 与 `target_response=unknown` 始终表示第三方消费和文字上屏未观察。
2. 在首次回漏后的 grace、重试 gap 或等待读端期间松开语音键。
   - 预期：先看到 `VOICE KEY fn_trigger_retry phase=scheduled ... reason=normal_release`（如仍在恢复），前缀入队并排空后才出现 `fn_submit edge=up`、`voice_key_release phase=scheduled/settled` 与 `source_restore`；不得在读取 `VOICE START GATE` 之前出现 `AUDIO DRAIN ... reason=no_pending` 或 `source_restore`。
   - 预期：尚未观察到回漏且读端未确认时，正常松键同样会延迟到 gate 放行或硬上限（最长 1200 ms）；该等待只用于保护松键后才打开读端的首字，不触发 `fn_trigger_retry`。
3. 让读端始终不打开直到首批 PCM 的硬上限，另测恢复期间断开蓝牙和退出 App。
   - 预期：出现 `VOICE START GATE phase=released ... reason=timeout|buffer_overflow ... prefix_enqueued=<true|false> prefix_preserved=false ... completion=forced undelivered_prefix_samples=<n>`，以及 `VOICE KEY fn_trigger_retry phase=exhausted ... result=reader_not_opened completion=forced reason=<timeout|buffer_overflow> retry_used=<true|false> prefix_enqueued=<true|false> prefix_preserved=false target_delivery=unknown target_response=unknown buffered_prefix_samples=<n> undelivered_prefix_samples=<n>`；没有 PCM 的观察窗口到期记录 `result=observation_expired ... prefix_preserved=false completion=unknown`，不得写成强制终止；硬取消出现 `VOICE KEY fn_trigger_retry phase=cancelled ... completion=forced undelivered_prefix_samples=<n>`。不得出现 `fn_trigger_ack phase=completed` 或 `target_response=delivered`。
   - 预期：配置失败等路径在缓冲为空时结束门控，也会清除恢复状态并出现 `fn_trigger_retry phase=cancelled ... buffered_prefix_samples=0 undelivered_prefix_samples=0`，不遗留待执行恢复。
4. 回归已选中目标的已就绪会话、Fn 点按、原生 Fn、Command/Option、Apple Remote、Chromecast、手机和网页语音。
   - 预期：没有软件 Fn 回漏的路径不出现 `fn_trigger_retry`；`reader_confirmed` 仅对实际观察到读端打开写 `true`，无法观察写 `unknown`，其余写 `false`。`target_response` 始终为 `unknown`。

失败判定：同一会话重试超过一次、未回漏或读端已打开/未知仍重试、先 flush/恢复输入源后放行前缀、前缀样本丢失或重复、入队失败却写 `prefix_preserved=true`、读端未确认或硬失败仍写 `prefix_preserved=true` 或 `target_delivery` 为已送达、把 reader 打开/音频入队/样本计数写成文字上屏成功，或在日志出现输入法名称、输入源 ID、音频、转写文字、路径、设备身份和凭据。

自动化命令：

```bash
SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain \
  --filter 'SoftwareFnTriggerRecoveryPolicyTests|VoiceStartResponsivenessTests'
```

自动化只证明策略、门控和源码接线；真实 RC001/RC003、豆包冷启动首次上屏、首字/尾字完整性仍须按 [`VoiceKeyModes.md`](VoiceKeyModes.md) 与 [`VoiceInputSettings.md`](VoiceInputSettings.md) 实测。
