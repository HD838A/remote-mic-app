# 语音键模式测试手册

## 适用范围

- 适用版本：当前待验证 PR 或已合入 `main` 的精确 Commit；原功能分支 `codex/voice-key-command-modes` 只作为历史审计来源。
- 适用系统：Apple Silicon 使用 macOS 14 或更高版本；Intel 使用 macOS 13 或更高版本。
- 功能范围：Fn/地球键（默认）、左 Command 长按、右 Command 长按、左 Option 长按、右 Option 长按，以及既有 Fn 点按兼容模式。
- 本手册不把模拟 HID、单元测试、构建、签名或截图视为 RC003、iPhone、Apple Watch、微信小程序、Android App、系统权限或第三方语音应用的真实环境验收。

## 测试前准备

1. 安装待测“无线麦SayAll.app”，记录版本、Build、分支、Commit、Mac 架构和 macOS 版本。
   - 预期：App 能正常启动，版本信息与待测提交一致。
2. 准备 RC003（小米蓝牙遥控器 2 Pro）；如需多设备用例，再准备第二个可独立连接的 RC003。
   - 预期：每个设备都能单独连接并完成一次稳定 Fn 语音。
3. 准备 `MiRemoteV 2ch` 或另一个已经验证的回环音频设备，并准备“设备缺失”测试条件。
   - 预期：设备可用时能看到输入电平；缺失时 SayAll 明确报告不可用，不静默吞掉语音。
4. 分别准备并记录版本与快捷键设置：Typeless，以及一个明确声明支持独立左/右 Command 或 Option 长按的测试 App。
   - 预期：每个 App 的语音快捷键与本轮选择的 SayAll 模式一致；不把“普通 Command”支持误写为“能区分左右 Command”。
5. 准备已授权的 iPhone、Apple Watch、微信小程序和 Android App 会话；每个入口均需能够单独开始、传输和停止语音。
6. 先记录输入监控、辅助功能和音频设备的初始状态；测试权限变化前保存一份 `runtime.log` 基线。

## 首次语音与快速重按专项（macOS，PR #1483）

使用同一台 Mac 和同一个目标输入框，分别测试 A2854 和 RC003。以 2.1.5 为对照。开启允许保存的本地回眸录音。关闭小米 Fn 点按，选择 Fn 按住模式。检查语音工具与无线麦 SayAll 使用同一个虚拟设备。记录提交、模式、输入法是否发生切换和读端状态。

1. 分别在冷启动、已就绪、目标工具已打开输入流三种条件下按下即说。每种条件至少测 10 次。每次说首尾容易区分的短句，另测重复开头和长句。对照回眸录音、归档和实际输入框。首字、尾字和重复次数都应正确。
2. 在输入法切换时快速按下再松开。分别在配置中、采集收尾中和播放排空中重按。检查两段音频顺序、触发键释放、首尾字和操作编号。苹果延续会话时不得重新等待。小米连续两次流必须各自完成。
3. 分别测试读端晚开、无读端、设备从 SayAll 切换到 BlackHole、目标进程输入状态不可观测。检查门控原因。软件 Fn 按住且启用首按恢复时首批 PCM 后等待预算最长 1200 ms，其余路径为 800 ms；没有 PCM 时观察预算为 1200 ms。无法观测时应直接放行。记录调度偏差。无读端用例只验回退及回眸录音。
4. 等待读端时断开、退出或切换硬件，然后重新开始。确认异常中断有原因、操作编号与中断样本数，下一次无旧音频或挂键。恢复 RC003 Fn 点按后复测一次。确认走原点按路径。再测权限或 HID 监听不可用时的回退。

按操作编号和音频代次关联脱敏日志，检查 `VOICE START GATE`、首个有效 PCM、首字可观察耗时和播放完成。按[硬件音频合同](HardwareVoiceAudioContract.md)核对正常排空。记录不可观察项。日志不含录音、原文或设备身份。小米另核对前四个窗口的到达率、解码量、写入量和电平。

首次输入失败、明显增加首字延迟、遗漏或重复、乱序、正常停止中断、跨会话混音或恢复失败均判失败。自动化仅验证状态转换和接入顺序。上述实机、权限和第三方工具结果待验证。

## 用例 1：设置界面与配置

1. 在真实生产设置窗口 `1067 × 760` 中打开“按键映射”，逐一点击所有受影响的侧边栏入口，再返回映射页。
   - 预期：侧边栏、页头、遥控器卡片和纵向滚动均完整可达；页面不再常驻语音键设置面板，窗口几何不被页面改变。
2. 点击画布上的语音键卡片。
   - 预期：直接进入侧边栏「语音输入」页；按键页不出现第二份语音键设置面板，也没有“锁定当前按键”开关。
3. 返回按键页，先打开任一普通按键的编辑器，再查看语音键卡片。
   - 预期：按键页只编辑普通按键；语音键模式和 Fn 点按只在「语音输入」页修改，不在两张页面各留一份可写控件。
4. 依次按下实体遥控器的普通按键（方向键、返回、主页、菜单等）。
   - 预期：对应卡片只显示橙色按下态，选中高亮不跟着移动（原“锁定当前按键”的行为固定生效，页面上不再有该开关）。
5. 分别使用中文和英文检查映射页。
   - 预期：无横向裁切，中文最终显示字号不小于 12pt。
6. 使用项目截图 harness 在 `800 × 650` 压力尺寸渲染映射页。
   - 预期：仅用于发现布局溢出，不表述为生产 App 支持 `800 × 650` 真实窗口。
7. 在「语音输入」页依次选择 Fn/地球键、左 Command、右 Command、左 Option、右 Option。
   - 预期：Fn 模式可设置“语音键模拟 Fn 点按”；修饰键模式停用该开关，并显示权限与目标 App 兼容性说明。
8. 关闭并重新打开 App。
   - 预期：所选模式持久化；默认和旧版本仍为 Fn/地球键。
9. 导出配置并检查 JSON；再导入不含 `voiceKeyMode` 的旧配置。
   - 预期：新配置包含当前模式；旧配置回退 Fn/地球键且不丢失其他设置。
9. 确认「语音输入」页没有“短按语音键定位输入框”开关。
   - 预期：语音键设置只包含语音触发模式及 Fn 点按兼容设置。
10. 在语音进行中导入一个会改变语音键模式或 Fn 点按状态的配置。
   - 预期：整次导入被拒绝，语音键和其他配置均保持原值；结束语音后可重新导入。

失败判定：控件缺失或裁切、左右 Command 显示为同一个选项、中文小于 12pt、旧配置被拒绝、默认变为 Command、Command 与 Fn 点按同时启用、被拒绝的导入仍修改了任一配置。

## 用例 2A：语音键极速响应边界

1. 在其他目标语音 App 中点击输入框，按下 RC003 语音键后立即讲话并释放。
   - 预期：按下后立即开始语音会话，释放后立即结束；不等待双击窗口或长按阈值，不触发输入框聚焦副作用。
2. 连续执行三次短语音，再执行一次约 10 秒长语音。
   - 预期：每次均形成完整且唯一的 `STREAM_START → AUDIO → STREAM_STOP`，首段和尾音不丢失。
3. 在普通按键上配置双击或长按动作后，重复步骤 1～2。
   - 预期：普通按键的手势识别不影响语音键响应。

失败判定：语音键按下后出现可感知等待、短按被解释为聚焦、释放后会话延迟结束、首个会话失败或音频重复。

## 用例 2B：RC003 Fn 稳定基线

1. 选择 Fn/地球键并关闭 Fn 点按，聚焦语音输入工具的目标输入框。
2. 执行短于 1 秒、约 10 秒、连续三次以及重连后的第一次语音。
3. 核对一次完整事件序列：`STREAM_START → AUDIO → STREAM_STOP`，不得要求预先主动发送 `MIC_OPEN`。
   - 预期：每次只形成一组 Fn 按下/释放，首段和尾音完整，文字只上屏一次。
4. 重复普通遥控器按键、音量、返回和自定义映射。
   - 预期：现有稳定功能与正式版等价。

### 2B 补充验证（小米自动切换输入法）

使用 RC003 和 RC001。选择「语音输入工具」、Fn 按住、自动切换。将豆包输入法设为目标。分别验证豆包免按快捷键 Fn（长按快捷键留空、麦克风自动检测）和正常按住说话。后者需选用支持按住的工具配置。仅使用测试文本和未发送草稿。

1. 当前已经选中目标。连续输入 10 句，包含补说、短按和切到微信后立即按键。核对每次物理操作只触发一次，日志为 `VOICE INPUT fn_route phase=locked route=native`，并带 `target_match=true`、`neutralized=false`、`native_readback=matched`、`services_verified=x/y`、`verify_ms`、`mapping_operation_id`；不补发软件 Fn。检查实际唤醒和结束状态。若原生映射读回失败，本次操作应记录 `fn_mapping_unconfirmed`、`cause=no_service|readback_mismatch` 并拒绝音频；空闲后出现 `phase=repair result=started|completed|incomplete`，下一次重试恢复。
2. 切换到另一输入法，等系统选中后再按。预期 `route=software`，并带 `cause=neutralized|pending_target|target_unavailable|target_mismatch` 与软件就绪 `verify_ms`；目标激活并完成就绪等待后仅提交一次按下。确认尾音排空后才抬键。分别在恢复窗口内重按、窗口后重按、关闭恢复后重按。窗口内保持原路径。关闭恢复并完成收尾后，下一次在目标输入法用原生 Fn。
3. 交替切换输入法并立即按键。覆盖按住时切换、冷启动排队后松开、断连和重连、权限撤销与恢复。按操作号核对映射、按键、音频和释放。发现 `late_switch`、`fn_mapping_unconfirmed`、`busy_reason`、`phase=switch` 或回滚时，记录时间、外部结果和下一次能否恢复。候选路径与当前/目标输入法不一致或映射未确认时，本次语音必须拒绝音频并记录 `fn_mapping_unconfirmed` 与 `cause=target_mismatch|pending_target|target_unavailable`；不得继续播放音频或补发软件 Fn。松开按键后确认空闲修复完成；出现 `phase=route result=exhausted` 后应再出现 `phase=repair result=started|completed|incomplete`。排队重放应出现 `VOICE INPUT fn_route phase=started ... replay=true released=...`；映射切换成功/失败应记录服务数、表写入数和失败阶段。缺失或重复触发、残留 Fn 均判失败。
4. 每句使用不同首字和尾字。核对目标文字和实际音频，检查首尾、重复和丢样。另在按住方向键或 OK 时切换输入法，检查方向、OK、返回、音量、回车和自定义键均无漏发、双发或原生穿透。在屏幕唤醒后的补写窗口内按住方向键或 OK，松开后补写应继续完成，不得因普通键按住取消整条修复链。验证关闭自动切换、Fn 点按、Command/Option、苹果和 Chromecast 的原有行为。

### 冷启动首次按住与首字完整性

2026-12-31 首按候选修复。使用真实 RC003 / RC001 和真实豆包输入法；关闭豆包全局快捷键。仅使用测试短句，不发送草稿。

1. 每次彻底退出 App，把当前系统输入法切到其他来源，再启动 App。启动后第一次直接按住遥控器语音键，分别朗读首字/首词可立即辨认且彼此不同的短句并松开。连续冷启动 10 次。
   - 预期：10 次首次按住全部唤起豆包语音并把文字提交到目标输入框；首字/首词完整且只出现一次，尾字不丢，不能以第二次或第三次成功替代。
   - 预期：每次按操作号核对 `source_prepare` → `source_ready_settle` → 首次 `VOICE KEY fn_submit ... edge=down`。仅在首次合成 Fn 回漏且读端关闭时出现 `VOICE KEY fn_trigger_ack phase=echo_observed`、最多一次 `fn_trigger_retry phase=started` / `phase=retry_down`，最终 `VOICE START GATE phase=released reason=reader_opened ... prefix_enqueued=true prefix_preserved=true reader_confirmed=true`。
2. 在冷启动首按的回漏后，分别于 80 ms grace 内、重试 gap 内和等待读端期间松开语音键。
   - 预期：正常松键不立即 flush 首段音频，仍完成至多一次有界补救；前缀按原顺序恰好一次送入虚拟设备并排空后，才出现 `fn_submit edge=up`、`voice_key_release phase=settled`、`source_restore`。首字不因提前释放而丢失或重复。读端未确认时，未观察到回漏的正常松键也会延迟到 gate 放行或硬上限（最长 1200 ms），且不触发重试。
3. 在读端始终未打开的条件运行到硬上限，并另测恢复期间断连或退出 App。
   - 预期：本机录音资产保留；日志出现 `VOICE START GATE ... prefix_preserved=false completion=forced undelivered_prefix_samples=<n>` 和 `VOICE KEY fn_trigger_retry phase=exhausted ... completion=forced`；硬取消不留下 Fn 按下状态，不伪造成功，下一次会话无旧音频或挂键。
4. 对已选中目标输入法的已就绪连续会话、Fn 点按、原生 Fn、Command/Option、Apple Remote、Chromecast、手机和网页语音各做回归。
   - 预期：正常已就绪会话不增加等待、不重复发送 Fn、不重复上屏；其余路径不因恢复策略改变行为或增加日志字段。

失败判定：冷启动首次按住未唤起、首字或首词缺失/重复、尾字截断、正常松键提前 flush 或提前恢复输入源、恢复期间残留 Fn、硬失败被写成成功、已就绪会话重复发送 Fn，或出现重复文字。

映射读回、事件提交或样本数一致均不能代替目标输入法和输入框的实测。以下单独验证 F5 → Fn 的用例，先关闭自动切换或确认已稳定选中目标。

### 2B-1：睡前遥控器已断开（无 ready 跃迁）

5. 先让遥控器久置断开，直到连接页不再显示已连接；再让 Mac 完成一次真实休眠与唤醒。
6. 按遥控器电源键恢复，直到方向键已经能控制 Mac。
   - 预期：即使蓝牙桥在睡前不是 Ready、唤醒后没有 ready 跃迁，也必须重新写入 `F5 → Fn`；日志出现 `VOICE FN MAPPING wake_recovery phase=scheduled` 与 `phase=applied ... matched>=1`。
   - 预期：屏幕唤醒后选中设备未连接时，先出现 `SYSTEM AUDIO user_wake_voice_link recovery requested` 和 `BLE RECOVERY phase=requested ... recovery_trigger=screen_wake`，不得因 `wake_not_eligible` 或 `budget_paused` 跳过。
7. 不点击“立即重新连接”，直接在目标输入框执行唤醒后的第一次语音。
   - 预期：第一次就触发目标语音输入并收到完整音频，不能以第二次或第三次成功作为通过。
8. 检查本次 `runtime.log`。
   - 预期：出现 `VOICE FN MAPPING wake_recovery phase=completed attempts=4`；语音链路在第一次按键前已有 `recovery_trigger=screen_wake` 的恢复记录。

### 2B-2：睡前遥控器保持 Ready（唤醒重连）

5. 保持遥控器 Ready（连接页显示已连接），让 Mac 完成一次真实休眠与唤醒。
6. 按遥控器电源键恢复，直到方向键已经能控制 Mac。
   - 预期：出现 `BLE RECOVERY ... trigger=system_wake` 或用户在场屏幕唤醒的 `recovery_trigger=screen_wake`，并在 ready 跃迁时重新应用 Fn 和电源键映射；`VOICE FN MAPPING wake_recovery` 允许先写入。
7. 不点击“立即重新连接”，执行唤醒后的第一次语音。
   - 预期：第一次就触发目标语音输入并收到完整音频，不能以第二次或第三次成功作为通过。
8. 检查本次 `runtime.log` 的先后顺序（2B-1 同样检查）。
   - 预期：设备重新接管时，`VOICE FN MAPPING applied=...` 出现在 `HID CONNECTED` 之前。映射写入先于设备打开，与启动时的顺序一致（2026-12-04，issue #1294）。
   - 预期：唤醒后的第一次语音不得触发系统听写，输入框不得出现非预期字符。
   - 预期：语音键按住期间设备重新接管且映射回读一致时，不得连续出现额外的 `HID NATIVE MAPPING phase=write`（允许 `phase=prepare ... written=0`）；语音结束后的下一次激活、重连或恢复仍须 `written=1`，默认写入 `desired=10 readback=10`（不含 TV 标点源键 `0x35`），避免多写整表打断已按住的键，也避免含标点源的整表被系统丢弃。

两条用例必须分别执行：2.0.10 起「睡前是否 Ready」走不同的重连路径，只跑其中一条覆盖不到另一条。

失败判定：必须点击“立即重新连接”、出现 `HID MAPPING RECOVERY exhausted`、第二次或第三次才成功、第一次按键只建立连接、屏幕唤醒后选中设备未连接却没有 `recovery_trigger=screen_wake`、Fn 卡住、首段或尾音丢失、音频重复、稳定普通按键行为改变、唤醒后第一次语音触发系统听写或留下非预期字符；2B-1 出现 `wake_not_eligible` 后整场没有任何 `VOICE FN MAPPING` 行，或 `matched=0` 之后没有有限次数的 `HID MAPPING RECOVERY`，同样判失败。

### 2C：运行中映射被外部改写后的自愈（2026-12-03）

1. 保持 RC001/RC003 已连接、语音键为 Fn/地球键并关闭 Fn 点按，先完成一次正常语音。
2. 不重启 SayAll，用另一个进程把遥控器键盘服务上的 `F5` 目标改写成中和值 `0`：
   `hidutil property --matching '{"VendorID":10007,"ProductID":12984}' --set '{"UserKeyMapping":[{"HIDKeyboardModifierMappingSrc":0x70000003E,"HIDKeyboardModifierMappingDst":0}]}'`
   - 该命令会覆盖该服务当前的 `UserKeyMapping`；只在测试机使用，测试后重启 SayAll 恢复。
   - 步骤 6 的测试宿主默认不能执行真实写入；不要用它执行本步骤。
3. 按一次语音键并松开。外部改写后的第一次按键允许丢失；松开后检查日志：
   - 预期：出现 `VOICE FN MAPPING health phase=check result=mismatched trigger=voice_usage`；
   - 随后出现 `phase=repair result=repaired`，且 `services` 与 `verified` 数量一致；
   - 不等待固定 15 秒，也不要求重启 App。
4. 再按一次语音键。
   - 预期：第一次就触发目标语音工具并收到完整音频。
   - 如果距步骤 3 的修复不足 30 秒，日志可能只出现 `phase=check result=deferred reason=cooldown`；这是冷却正常，不影响第二次按键。
5. 距步骤 3 的修复至少等待 30 秒，再在语音进行中重复步骤 2，并保持按键按住。
   - 如果不足 30 秒，预期只出现 `phase=check result=deferred reason=cooldown`，本次不修复；等待冷却结束后再按键。
   - 冷却结束后，预期不得在按住期间出现 `phase=repair result=started`；等待松开和音频结束后再修复，或在超时后取消并在下一次按键重试。
6. 启动一个绕过单实例锁的测试宿主并退出，检查日志。
   - 预期：测试宿主只记录 `VOICE FN MAPPING phase=completed result=skipped reason=write_not_authorized`；
   - 不得出现 `VOICE FN MAPPING rollback` 或任何真实映射写入。

失败判定：必须重启 App 才能恢复、松开后没有 `check result=mismatched` 或修复日志、按住期间发生映射写入、第二次按键仍失败、测试宿主仍写入或回滚真实映射、修复日志出现但语音键仍不可用（此时按 `native_delivery=unknown` 边界另行排查）。

### 输出冷启动期间的连续语音和设备隔离

1. 让 A 开始录音并故意选用需重新启动的虚拟输出。在 A 仍等待输出或正在说话时尝试 B。B 应拒绝本次，A 的语音键和 PCM 继续。A 松键后确认首尾字与正常排空，B 的下一次操作可开始。
2. A 在输出尚未就绪时完成第一句并立即说第二句。两句的 PCM 和松键分别记录。第一句正常排空后才开始投递第二句，两句的首尾字都应在同一目标工具中确认。
3. 第一次输出超时后成功、两次均失败、等待时蓝牙断开分别复验。失败和断开清理旧操作，恢复后的首次按键可用。日志按操作编号检查 `completion=forced` 与 `interrupted_samples`，正常松键不得清空待播 PCM。

自动化验证操作隔离、FIFO 顺序、缓存上限与回调接线。RC001/RC003、默认 Fn、Fn 点按、Command/Option 和第三方工具的文本提交仍需实机验证。

## 用例 3：Typeless Fn 点按回归

1. 选择 Fn/地球键并开启 Fn 点按，确保 Typeless 与 SayAll 使用同一回环设备。
2. 按住 RC003 语音键讲话并松开，覆盖短句、约 10 秒和快速重试。
   - 预期：开始时一次 Fn tap，音频排空后一次配对 Fn tap；遥控器仍必须物理按住才能采音。
3. 切到任一 Command 模式后重复。
   - 预期：Fn 点按关闭，不再额外发送 Fn tap。

失败判定：只发送一次 tap、排空前提前结束、切到 Command 后仍发送 Fn tap、映射不完整时仍允许 Fn 点按会话开始。

## 用例 4：RC003 左右 Command 与 Option 长按

分别对左 Command、右 Command、左 Option 和右 Option 执行：

1. 在明确支持对应侧 Command 或 Option 的测试 App 中设置语音快捷键，选择相同 SayAll 模式并重新连接 RC003。
2. 执行短于 1 秒、约 10 秒、连续三次和重连后的第一次语音。
   - 预期：只产生一次正确侧的 keyDown 和一次无修饰 flags 的 keyUp，音频和文字完整。
3. 按住期间短暂按普通字母键或遥控器普通键。
   - 预期：记录目标 App 是否触发修饰键组合；SayAll 不应额外重复修饰键，但此模式本身存在组合键冲突风险。
4. 分别在Typeless 中按其真实快捷键能力测试。
   - 预期：只有明确支持对应侧 Command 或 Option 长按的 App 才应通过；不支持是兼容性结论，不得伪装为 SayAll 已兼容。

失败判定：keyDown/keyUp 不配对、左右侧发送错误、一次会话重复发送、松开后修饰键仍影响键盘、音频链路被阻断。

## 专项用例：RC003 HID 晚到恢复（全模式）

分别选择以下配置执行完整矩阵：Fn/地球键、Fn/地球键并开启 Fn 点按、左 Command、右 Command。

1. 在 Fn 点按已开启时退出 SayAll，让遥控器久置进入休眠，再先启动 SayAll、后唤醒遥控器。
   - 预期：HID service 尚未出现期间设置开关仍保持开启，日志出现 `VOICE FN TAP mode_pending_mapping reason=no_matching_service`；此时不得发送软件 Fn，HID 恢复完成后自动启用，不要求用户重新打开开关。
2. 每种配置下都让遥控器久置断开，或让 Mac 完成一次真实休眠与唤醒；按遥控器电源键恢复，直到方向键已经能控制 Mac。
   - 预期：RC003 重新进入 BLE Ready；即使 HID service 晚于 Ready 出现，SayAll 也会在有限恢复窗口内重新应用当前所选模式和电源键映射，不会强制切回 Fn。
3. 不点击“立即重新连接”，直接执行恢复后的第一次语音。
   - 预期：Fn/地球键产生一组 Fn 按下/释放；Fn 点按先中和 F5 并产生配对 tap；左/右 Command 和左/右 Option 先中和 F5，再分别产生正确侧的按下/释放。每种模式的第一次语音都必须收到完整音频，不能以第二次或第三次成功作为通过。
4. 检查本次 `runtime.log`。
   - 预期：如果首次 Ready 出现 `VOICE FN MAPPING ... matched=0`，随后出现有限次数的 `HID MAPPING RECOVERY scheduled`，并在首次语音前以 `completed` 结束；不得持续轮询或出现无条件切换 `voiceKeyMode=fn`。
5. 记录输入监控、辅助功能和目标第三方 App 的实际结果。
   - 预期：Fn 硬件映射不依赖辅助功能；Fn 点按和左右 Command 按既有权限门禁工作。权限不足应明确提示，不得把模式静默改成 Fn。

失败判定：`matched=0` 时 Fn 点按开关自行关闭、必须手动重新开启、必须点击“立即重新连接”、出现 `HID MAPPING RECOVERY exhausted`、当前选择被改成 Fn、第一次语音失败、左右 Command 侧别错误、F5 未中和、按键未释放、首段或尾音丢失。

## 用例 5：iPhone、Apple Watch、微信小程序与 Android App

对四个入口分别执行以下矩阵（网页版已下线，不作为适用入口）：

1. 关闭“语音键模拟 Fn 点按”后，Fn/地球键模式开始、讲话、停止，重复两次并覆盖停止后立即重新开始。
   - 预期：保持既有 Fn 长按稳定基线，不要求 RC003 连接。
2. 打开“语音键模拟 Fn 点按”后重复步骤 1。
   - 预期：每次会话只在开始时注入一次 Fn 点按，尾音排空后再注入一次配对的 Fn 点按，不整段保持 Fn；Typeless 正常开始和结束。移动来源的 Fn 点按不依赖 RC003 的 HID 映射。
3. 左 Command、右 Command、左 Option 和右 Option 模式分别重复。
   - 预期：与 RC003 使用同一侧别和成对生命周期；左、右 Option 也必须保持侧别；不会额外发送 Fn 点按。
4. SayAll 在前台、后台各执行一次；目标 App 在前台、后台各执行一次。
   - 预期：SayAll 后台仍按既有授权工作；目标 App 不在前台时不保证接收文字，但不得留下按键或输入源会话。

失败判定：入口互相串线、停止错误来源时释放当前来源、Fn 稳定路径回归、打开 Fn 点按后仍整段保持 Fn 或发送多余点按、未连接 RC003 时移动 Fn 点按不可用、后台后按键卡住或音频会话无法清理。

## 用例 6：多来源与输入源重叠

1. 在 Command 模式先开始 RC003，再开始 iPhone、Watch、微信小程序或 Android App；先停止 RC003。
   - 预期：Command 仍保持按下，输入源不恢复，移动语音继续；最后一个来源停止后才发送 keyUp。
2. 反向执行：先开始移动来源，再开始 RC003，并先停止移动来源。
   - 预期：同上；同一来源重复 start/stop 不增加额外边沿。
3. 在显式 Command 语音会话仍活动时，按下并释放实体键盘 Fn。
   - 预期：Fn owner 结束后不得提前恢复显式语音会话持有的输入源；Command 最终停止时只恢复一次。
4. 在任一来源活动时断开另一个来源。
   - 预期：只清理断开的 owner；剩余来源仍可完成当前语音。
5. 开启 Fn 点按后先开始 RC003 语音，再开始移动语音；再反向执行。
   - 预期：Fn 点按模式下同一时刻只允许一个 Fn 点按语音会话；后到的移动来源返回 busy，后到的实体遥控器语音被拒绝，不出现两组交错 Fn 边沿。关闭 Fn 点按后仍按本用例第 1–2 条处理。

失败判定：第一个来源停止就 keyUp、输入源提前恢复、最后停止后不释放、恢复两次、剩余来源音频被错误终止、Fn 点按模式重叠时两套点按交错。

## 用例 7：权限缺失、恢复与会话中撤回

1. 缺少辅助功能时选择 Command 并尝试 RC003、iPhone、Watch、微信小程序、Android App。
   - 预期：提示授权；软件 Command 注入失败时拒绝本次开始并清理，不留下 keyDown。
2. 在不重启 App 的情况下恢复辅助功能后重试。
   - 预期：设置自动重新应用，下一次会话正常。
3. Command 会话中撤回辅助功能。
   - 预期：现有 Command 被强制释放；后续开始被拒绝，直到权限恢复。
4. 默认 Fn 模式下，通过 iPhone、Watch、微信小程序或 Android App 开始软件 Fn 长按，再撤回辅助功能。
   - 预期：即使没有开启普通按键映射和 Fn 点按，也必须触发清理并释放软件 Fn。
5. 缺少、恢复和会话中撤回输入监控。
   - 预期：实体 Fn 输入源监听按权限状态启动或停止；停止时恢复受管理输入源，不留下会话。

失败判定：权限变化只能重启后生效、撤权后修饰键卡住、默认 Fn 移动路径不清理、权限失败仍报告语音已开始。

## 用例 8：RC003 与 HID 中和边界

1. RC003 未连接时选择 Command，再使用移动语音。
   - 预期：移动来源可按软件 Command 路径工作；设置保留。
2. RC003 蓝牙语音可见但没有匹配 HID service 时按语音键。
   - 预期：保留用户 Command 选择，但拒绝并关闭本次 RC003 microphone stream，不发送软件 Command；日志标记 `voice_key_not_neutralized`。
3. 使用两个 RC003：第一个已 Ready 后连接第二个；再覆盖 `reconnecting → ready` 与重复 `ready → ready`。
   - 预期：每个设备第一次 Ready 和重连 Ready 都重新应用 HID；重复 Ready 通知不重复重启设置。
4. 在可构造环境中制造部分 HID 中和失败。
   - 预期：事务回滚，Command RC003 流被拒绝；不得在未完全中和时发送软件 Command。
5. 中和恢复后执行第一次语音。
   - 预期：第一次即成功，不能以第二次或第三次成功作为通过。

失败判定：未中和仍发送 Command、第二台设备不重应用、部分成功被当作完全成功、重连后第一次失败。

## 用例 9：音频设备缺失与恢复

1. 在回环设备可用时，对 Fn、左 Command、右 Command 各完成一次语音。
   - 预期：设备状态就绪，音频完整。
2. 移除或禁用所选回环设备，再尝试所有入口。
   - 预期：开始被拒绝并关闭本次流，不发送或遗留语音键。
3. 恢复设备并刷新，不重启 App 再试。
   - 预期：音频和语音键生命周期恢复正常。

失败判定：设备缺失仍报告开始成功、按键已按下但音频不可用、设备恢复后必须重启、尾音排空失败。

## 稳定功能回归

- 普通按键映射、双击、长按、应用打开和自定义快捷键保持原行为。
- 默认 Fn、Fn 点按、RC003 普通 `STREAM_START → AUDIO → STREAM_STOP`、iPhone、Watch、微信小程序、Android App 的既有语音路径均需回归。
- 切换模式、断连、退出 App、关闭映射和权限变化后，不得留下 Command、Fn、输入源或音频会话。
- 配置导入导出、旧配置默认值、中英文资源和设置窗口全部侧边栏入口保持可用。

## 2026-12-17 设置页 Fn 点按开关可见性

适用分支：`fix/mobile-voice-fn-tap-20261216`。设置页始终显示「语音键模拟 Fn 点按」；Chromecast 档案下在开关下方显示说明，小米档案下不显示。

- 自动化：`SettingsPageRegressionTests.voiceFnTapSwitchStaysVisibleWithChromecastExplanation` 与 `VoiceInputCapabilityMatrixTests` 通过；断言开关不再被能力门禁隐藏，并校验中英文说明文案。
- 截图：生产 `SettingsView` 离屏入口在 `1067 × 760` 生成 Chromecast / 小米 × 中英 × 浅深共 8 张，在 `800 × 650` 压力尺寸生成 Chromecast 中英 × 浅深共 4 张；逐张检查开关、说明、换行、中文字号和底部恢复默认，索引见 [`manifest.json`](../Screenshots/2026-12-17-settings-fn-tap-chromecast-note/manifest.json)。
- 边界：截图使用公开兼容构建加 `-DSAYALL_CHROMECAST_ENABLED`，不是完整私有构建；真实设置窗口逐一点击全部侧边栏入口、真实 Chromecast 连接、移动语音和 Typeless / Vokie 文字上屏仍未验收。

## 自动化、代理与用户实测边界

- 自动化已覆盖：枚举与迁移、左右键码与 flags、owner-aware keyDown/keyUp、失败回滚、每个 Bridge Ready 策略、F5 映射事务、配置导入原子门禁、输入源多 owner、软件 Fn 单次补救策略与首段前缀完整性、设置页布局门禁；部分 BridgeAppModel 权限/回调接线仍是源码范围断言，运行环境未加载 `REMOTE_MIC_HARDWARE_SIMULATION_PATH`，不等于硬件事件回放。
- 2026-12-31 首按候选修复：新增 `SoftwareFnTriggerRecoveryPolicyTests` 与门控/源码接线回归，定向 50 项 / 2 suites、完整公开测试 2151 项 / 148 suites、公开构建和项目自测 50 项通过；真实 RC001/RC003 与豆包冷启动 10 次首次首字/尾字验收未完成，见 [Bug 记录](../Bugs/2026-12-31-first-press-voice-input-not-opened.md)。
- 代理截图可以证明生产 SwiftUI 视图在指定渲染尺寸没有明显裁切，但不能替代真实窗口点击、系统权限、音频设备、前后台和第三方 App 行为。
- 模拟 HID 只能证明映射事务和状态机；不能证明 RC003 固件、第二台真实设备或真实 F5 事件顺序。
- 未执行的 RC003、iPhone、Apple Watch、微信小程序、Android App、Typeless、左右 Command 测试 App、真实权限与前后台用例必须标记为“未验收”。

## 日志收集

1. 记录测试开始和结束时间，复制 `~/Library/Logs/RemoteMic/runtime.log` 对应片段。
2. 重点检查：`ATVV STREAM`、`MOBILE VOICE`、`VOICE KEY`、`VOICE FN MAPPING`、`VOICE INPUT`、`HID PERMISSIONS`、`CONFIGURATION IMPORT`、音频设备准备和 cleanup。
3. 关联来源、事件先后与最终结果；“收到事件”“解码成功”或“入队成功”不等于用户语音已经可用。
4. 分享日志前移除语音内容、转写文字、设备地址、UUID、账号、令牌和密钥。
