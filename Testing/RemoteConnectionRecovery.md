# 遥控器有限恢复与手动连接测试

- 适用：连接页当前候选 Head；本轮新增「连接新的设备」入口；macOS；产品行为以 `feature/remote-connection-lifecycle/PRODUCT_SPEC.md` 为准。
- 状态：自动化与生产 UI 证据见 PR；以下真实设备用例尚未验收，不代表兼容或发布通过。2026-11-23 补充选中设备睡眠唤醒与语音键恢复候选，真实 RC003 + 第三方语音工具仍待验收。2026-12-06 补充用户在场屏幕唤醒主动恢复与辅助恢复一次有界重试，见用例 11。2026-12-13 补充用例 12（稳定 Ready 后的短唤醒不累计暂停、系统 HID 重连后自动恢复），基于 v2.0.21，真实设备待验收。

## 测试前准备

1. 准备真实 RC001、RC003 及已配对的 Mac，完成蓝牙、输入监控和辅助功能授权。
2. 分别在两只遥控器上保留不同的普通按键映射，确认已完成至少一次真实语音连接。
3. 准备已配置正确麦克风和 Fn 行为的目标语音工具。
4. 在 App 内打开日志入口，记录开始和结束时间。需要反馈时只发送脱敏诊断或项目支持的加密日志，不粘贴设备身份或语音内容。

## 用例 1：旧档案长期离线

1. RC003 保持连接，RC001 关机或离开范围。
2. 重启候选 App，等待至少十分钟，不重复打开连接页。
3. 检查 RC001 位于“连接过的设备”且显示未连接，原型号和映射仍保留。
4. 在 RC003 上执行普通按键和第一轮完整语音。

预期：RC001 不出现每分钟盲连；发现窗口结束后无周期连接尝试；RC003 正常工作。
失败：旧档案固定间隔连接超时、日志持续增长、映射丢失或在线设备被断开。

## 用例 2：设备返回与单设备手动恢复

1. 让离线 RC001 开机并返回范围。
2. 分别在发现窗口内、窗口结束后、仅系统 HID 连接且不广播时操作。
3. 自动恢复未出现时打开连接页，点击 RC001 对应的“连接”。
4. 确认其成功后复用原档案，第一次按键和语音即成功。

预期：有可观察出现事件时立即进入有限恢复；未观察到时可直接手动操作，不等待分钟级退避。
失败：必须重启电脑或 App；没有手动入口；第二、第三次语音才可用；新建重复档案。
分别记录：出现到观察、观察到发起、发起到 Ready、按下到首个 PCM 和可观察首字的时间。无法观察的阶段写未知。

## 用例 3：预算耗尽与取消

1. 让刚在线的设备断开并保持不可达，观察自动恢复。
2. 等待最多三次或总计 60 秒的预算结束。
3. 重复前台切换、广播观察、蓝牙关闭再打开和睡眠唤醒。
4. 点击该设备“连接”，在连接过程中取消；五秒后再次重试。

预期：真实握手失败耗尽后显示自动连接已暂停；重复广播、前台和后台事件不重置失败预算。系统睡眠/唤醒本身不消耗失败预算：选中设备睡眠前 Ready 时，唤醒后允许一次免预算恢复；语音键在链路未就绪时允许一次免预算恢复。手动操作最长 30 秒且至多一次握手，取消后无迟到 Ready。重复点击不启动并行连接。
失败：自动无限重试、主计时被每次扫描重置、取消后仍报成功、重试按钮永远无法恢复、选中设备唤醒后仍永久暂停，或按语音键静默无恢复。

## 用例 4：坏设备与多设备隔离

1. 让其中一台持续握手失败，同时让另一台正常出现。
2. 在正常设备收音时，对另一台执行连接、失败和取消。
3. 让故障设备短暂 Ready 后反复断开，再测试每次 Ready 超过三十秒的周期掉线。

预期：发现不被坏候选占住；正常设备的普通键、Fn 和音频不被另一台的状态取消。短暂 Ready 不刷新预算，十分钟内六次自动连接上限仍生效。
失败：错误设备串线、当前语音被结束、尾字丢失、恢复计数永远从零开始。

## 用例 5：改名、蓝牙和权限

1. 在系统设置中给已登记设备改名，然后重新连接。
2. 分别测试蓝牙关闭、权限不足、系统睡眠和会话恢复；对选中设备连续睡眠/唤醒至少 7 次。
3. 检查页面原因和系统设置入口，恢复条件后使用未耗尽预算、语音键或手动恢复。

预期：改名不改变身份和映射；外来硬件仍不误识别；蓝牙或权限阻断时不做无效连接；系统睡眠没有新扫描；选中设备每次真实唤醒最多一次免预算恢复，语音键可在暂停后触发一轮恢复，不要求重启 App；历史未选中设备仍保持暂停。
失败：改名后拒绝原设备、错误匹配其他型号、关闭蓝牙仍尝试连接、耗尽设备被系统通知自动复活、选中设备唤醒后仍暂停，或语音键无恢复。

## 用例 6：页面和稳定回归

1. 在生产最小整窗 1067 × 760 中，检查连接页和按键页之间的导航及滚动。
2. 核对中英文、浅深色、全部断开、一在线一离线、恢复中、失败和暂停。
3. 全部断开时确认直接展开“连接过的设备”，没有指向同一列表的重复查看按钮。
4. 用鼠标及键盘操作连接、取消、重试和折叠；主卡片继续只显示在线设备。
5. 对普通按键、极速语音按下/释放、快速连续两句、异常断连和睡眠后第一次语音执行稳定回归。

预期：中文不低于 12pt；主要操作、失败原因可达；名称可辨认；无窗口几何变化。正常语音不 flush，尾包自然排空。
失败：入口不可见、文字被缩小或裁切、操作错误设备、首次语音失败或首尾音损失。
Apple、Chromecast 和手机/网页/Watch 入口分别回归，不以小米通过替代其他来源。

苹果遥控器补充：使用无会员权益的账号，在已安装 Siri Remote 组件的环境中点击“启用”，确认可连接并使用普通按键和触摸；重启后启用状态保留。不可用时“重试”仍可操作，会员提示不能挡住启用或重试。语音权益单独按 [会员门禁用例](MembershipAndButtonProfiles.md#用例八siri-remote-语音会员门禁) 验证。公开兼容层不能证明私有组件与真实设备结果。

## 用例 7：连接新的设备入口

1. 使用没有历史设备档案的测试账户打开连接页。
2. 确认“设备”卡片显示“连接新的设备”，下方“连接过的设备”显示空状态；没有 Apple Remote 卡片时入口仍然可见。
3. 点击“连接新的设备”，确认重新进入设置向导，而不是启动第二套独立配对流程。
4. 取消或完成向导后返回连接页，确认已有连接、按键映射、语音输出和其他本地设置未被清除。
5. 使用有历史设备的账户重复检查：入口始终位于“连接过的设备”列表上方，列表折叠后入口仍可见。
6. 在中英文、浅深色和 1067 × 760 窗口中检查文案、换行和滚动；除设备卡片内的型号或名称外，页面不应再使用“遥控器”泛称。

预期：没有设备卡片或历史档案时仍有明确的“连接新的设备”入口；入口使用无边框平面行，不是虚线框或卡中卡；点击后进入现有设置向导；列表折叠、向导取消或完成都不会删除已有配置；中文不小于 12pt，主要操作不被裁切。

失败：入口依赖 Apple Remote 卡片出现、点击后没有进入向导、进入后清除已有配置、列表折叠时入口消失、页面在其他位置使用“遥控器”泛称，或 1067 × 760 下入口被裁切。

## 用例 8：重新配对后旧 identifier 与新 HID 身份分裂

1. 使用 RC001 或 RC003，保留一个已有档案和独立按键映射；在 macOS 蓝牙设置中移除并重新配对同一只遥控器，或制造系统 CoreBluetooth identifier 变化。
2. 重启 App，确认当前 HID 普通按键仍能被识别，连接页进入恢复。若当前 identifier 没有广播名称或语音服务，确认扫描路径仍能通过 HID 指纹命中，不被 `ignored_unrelated` 过滤。
3. 检查日志：出现 `BLE IDENTITY phase=completed result=replaced reason=hid_fingerprint_match`，并记录 `previous_recovery`；随后 `BLE CONNECTING` 使用当前 identifier，而不是旧 identifier。
4. 等待 `BLE READY`，确认档案数量不变、原映射、自定义名称、选中状态和音量仍保留；第一次普通按键和语音直接可用。
5. 先让旧 identifier 的自动重连预算耗尽（日志出现暂停），再完成重新配对。确认新 identifier 仍会发起 `BLE CONNECTING`，不会因旧预算已暂停而永久不连接；`previous_recovery` 只记录旧状态。
6. 准备一台没有历史档案的新设备并连接，确认没有 HID 指纹命中时仍创建新档案，不覆盖旧档案。
7. 准备两台同型号、同名遥控器，确认各自 HID 指纹唯一；任一台重新配对不会把另一台的 identifier 写进错误档案。
8. 让当前 identifier 已被另一条档案占用，确认不替换并记录 `result=skipped reason=identifier_owned`，不串台。
9. 在语音进行中或首个语音启动等待中触发同一发现，确认不替换、不结束当前语音。
10. 构造一条只有 BLE identifier、没有 HID 指纹的历史重复档案。确认本次不会猜测合并它；记录为已知边界，后续需独立修复或在现有界面允许时手动清理。

预期：HID 指纹唯一命中且当前 identifier 未被占用时，只更新原档案的 BLE 字段并复用原档案；旧 identifier 的重连停止，旧恢复预算不迁移，当前 identifier 建立新桥。新设备、重复指纹、identifier 冲突、语音进行中和只有 BLE 的历史重复档案都保持原行为。

失败：生成重复档案、覆盖其他档案、丢失映射或选中状态、继续重连旧 identifier、迁移已暂停的旧预算导致新 identifier 不连接、替换后不尝试当前 identifier、语音被中断，或当前 identifier 仍连接失败时把失败伪装成成功。

## 用例 9：周边蓝牙设备多时的连接页滚动

1. 在周围有至少 20 台其他 BLE 设备（耳机、手表、音箱、键盘等）的环境中打开连接页。
2. 在 20 秒发现窗口内和结束后分别纵向滚动连接页，再切到按键页滚动。
3. 观察界面是否持续掉帧、卡顿或输入延迟；记录开始和结束时间。
4. 检查日志：发现窗口结束时应有 `BLE DISCOVERY_WINDOW phase=completed ... ignored_unrelated=<n>`；`BLE ADOPT IGNORED` 只应出现在通过第一层候选过滤的设备上，不得为每台无关设备逐条输出。
5. 保持已保存遥控器稳定在线，退出并重新打开连接页，确认原遥控器仍直接可用；再点击“查找遥控器”或进入添加新遥控器向导，确认手动扫描仍能发现已知型号的新遥控器。

预期：滚动过程中不出现持续主线程卡顿；无关 BLE 广播只在扫描结束时汇总计数；已保存身份、已知名称和 ATVV 服务候选仍进入统一准入判定；稳定连接时不再自动开发现窗口，手动查找和添加新遥控器仍能扫描。

失败：每台无关设备仍产生 `BLE ADOPT IGNORED`；`ignored_unrelated` 无界增长或跨扫描累加；已保存遥控器或已知型号新遥控器不再被发现；稳定连接时仍自动开 `BLE DISCOVERY_WINDOW phase=started`；滚动仍明显掉帧。

自动化只证明过滤策略与接线；真实 CoreBluetooth 回调频率、滚动帧率和设备发现仍需现场验证。

## 用例 10：稳定连接时的自动发现抑制

1. 连接并保存一台小米遥控器，等待日志出现 `BLE READY`，确认目标桥稳定在线。
2. 切到其他 App 再回到 SayAll，或退出并重新进入连接页；等待至少 30 秒。
3. 检查日志：稳定连接期间不应出现新的自动 `BLE DISCOVERY_WINDOW phase=started window_ms=20000`；如需验证，记录页面出现时间和日志时间。
4. 点击“查找遥控器”或进入添加新遥控器向导，确认手动扫描仍出现 `BLE DISCOVERY_WINDOW phase=started`，并能发现已知型号的新遥控器。
5. 断开或移走已保存遥控器，确认目标桥按自己的重连路径扫描，不依赖发现桥。

预期：目标桥处于连接、重连或 ready 时，自动发现窗口被抑制；手动查找和 onboarding 添加新遥控器仍能启动 20 秒窗口；已保存遥控器的连接不受影响。

失败：稳定连接时切回 App 或打开连接页仍自动出现 `BLE DISCOVERY_WINDOW phase=started`；手动查找或 onboarding 无法启动扫描；抑制自动发现后已保存遥控器断开无法重连。

自动化只证明守卫接线和源码路径；真实页面切换、日志和手动扫描仍需现场验证。

## 用例 11：选中设备睡眠唤醒与语音键恢复

1. 选中 RC003，等待 `BLE READY`，确认目标语音工具可用。
2. 让 Mac 睡眠/唤醒 7 次（合盖或系统睡眠），每次间隔约 40 秒。
3. 每次唤醒后按遥控器语音键说一句短句；记录按下到首个 PCM、可观察首字和松键尾字。第一次按语音键必须直接产生语音，不能以第二次或第三次成功作为通过。
4. 制造一次语音链路未就绪（暂停或断开），不打开设置页，直接按遥控器语音键。
5. 检查日志：屏幕唤醒后选中设备未连接时应有 `SYSTEM AUDIO user_wake_voice_link recovery requested` 和 `BLE RECOVERY phase=requested ... recovery_trigger=screen_wake`；不应出现 `wake_not_eligible` 或因 `budget_paused` 跳过。链路未就绪时另有 `VOICE KEY reconnect_requested reason=voice_link_down` 和 `BLE RECOVERY ... recovery_trigger=voice_key`。
6. 让一次屏幕唤醒恢复的首次握手失败，确认日志出现 `BLE RECOVERY_RETRY trigger=screen_wake attempt=2`，第二次握手成功后 `BLE RECOVERY_WINDOW ... result=ready attempts=2`。两次都失败时应出现 `result=paused attempts=2`，不能静默。
7. 在 `BLE RECOVERY_RETRY` 的 2 秒等待期间让 Mac 睡眠，唤醒后确认日志出现 `BLE RECOVERY phase=resumed result=scheduled reason=suspension_interrupted`，并继续握手；不能只等旧轮次超时。
8. 在第二次握手刚开始时让 Mac 睡眠，唤醒后确认旧轮次出现 `BLE RECOVERY phase=resumed result=exhausted reason=suspension_interrupted`，随后本次亮屏启动新的 `recovery_trigger=screen_wake` 轮次，`BLE RECOVERY_ATTEMPT` 从 1 重新开始；不能直接停在 `paused`。
9. 制造“会话离开 → 熄屏 → 亮屏 → 会话恢复”。亮屏时应出现 `SYSTEM AUDIO user_wake_voice_link recovery deferred`；会话恢复时应出现 `deferred_consumed=true` 并实际启动恢复。第一次语音直接可用。
10. 让遥控器不可达，连续制造 6 次真实握手失败；确认后台自动重连仍暂停，不出现无限重试。
11. 在暂停状态打开菜单栏，确认显示“自动连接已暂停”，点击“重新连接”可以恢复。

预期：选中设备不会因正常睡眠/唤醒进入永久暂停；屏幕唤醒后先恢复语音链路，第一次按语音键不需要重按、手动连接或重启 App；屏幕唤醒辅助恢复最多两次握手，语音键仍按一次辅助恢复加一次重试；睡眠取消排队重试后能在恢复时重新调度；第二次握手被睡眠取消且预算已用尽时，本次亮屏能启动新的有界恢复；亮屏与会话恢复分先后时不漏掉这次唤醒；唤醒恢复失败后后续暗唤醒不再重复握手；历史设备仍受限；首字和尾字完整。
失败：必须重启或打开设置页；第一次按语音键只建立连接；屏幕唤醒后选中设备未连接却没有 `recovery_trigger=screen_wake`；恢复失败后无 `BLE RECOVERY_RETRY` 或静默停在暂停；恢复状态为 active 但没有握手执行、只能等超时；第二次握手被睡眠取消后直接进入 `paused` 而没有新的用户在场轮次；亮屏与会话恢复后没有消费延迟唤醒；每次唤醒启动多轮；后台无限重试；历史设备被唤醒；首字丢失或尾字被截断。

真实设备、第三方工具和睡眠矩阵未完成时只能标记候选；自动化不能替代首字/尾字和文字上屏。

## 用例 12：长时间闲置与多次短唤醒后，系统已连上遥控器但 App 仍显示未连接

适用：`fix/remote-recovery-after-idle-sleep-20261126` 候选（2026-12-13 合入 v2.0.21 `6a1251c0`）及之后版本。现场来源与根因见 [Bug 记录](../Bugs/2026-11-26-remote-recovery-paused-after-idle-wakes.md)。

1. 选中 RC003，等待 `BLE READY`，确认一次完整语音和文字上屏。
2. 不碰遥控器，让 Mac 自然进入睡眠；每次只短暂唤醒（亮屏后约 1 分钟内再睡），累计至少 7 次。笔记本优先合盖；`system_did_wake` 先于 `screen_did_wake` 的顺序由用例 11 的延迟唤醒路径承接，本用例只核对失败窗口不累计。
3. 每次唤醒后查看连接页，确认遥控器不会变成「自动连接已暂停」。
4. 把遥控器带离蓝牙范围或关机至少 10 分钟，让自动恢复真实失败到暂停；然后带回或开机，不打开连接页，按任意普通键。
5. 按键后检查连接页状态，再按语音键说一句短句；记录按下到首个 PCM、可观察首字和松键尾字。
6. 在暂停状态下点击「取消连接」之后再让系统 HID 重连，确认取消结果保留，不自动恢复。
7. 连续开关遥控器或制造 HID 反复断连，30 秒内只允许一次在场恢复握手。

预期：
- 第 2–3 步：连接 Ready 超过 30 秒再睡眠的情况下，唤醒后的 `BLE RECOVERY_WINDOW ... phase=started` 记录 `automatic_attempt_history=0`，任何一次唤醒都不出现 `result=paused attempts=0`。
- 第 4–5 步：`HID CONNECTED` 后出现 `BLE RECOVERY phase=requested trigger=device_presence ... previous_status=paused source=hid_connected`，随后 `BLE RECOVERY_WINDOW ... recovery_trigger=device_presence` 和 `BLE READY`；第一次语音即成功，首尾完整。
- 第 6 步：HID 重连只走普通启动，日志为 `BLE RECOVERY phase=skipped trigger=automatic reason=not_waiting source=bridge_start`，没有 `trigger=device_presence` 请求，保持已取消。
- 第 7 步：冷却内的第二次 HID 连接记录 `reason=cooldown`，不发起新握手；真实握手失败仍受三次/60 秒和十分钟六次上限约束。

失败：短唤醒后进入暂停；系统已连上遥控器、按键有响应但 App 仍显示未连接且需要手动点击；用户取消被 HID 重连覆盖；HID 抖动引发连续握手；第二次及以后语音才可用；首字丢失或尾字截断。

## 自动化与证据边界

- `RemoteConnectionRecoveryTests` 使用虚拟时间验证预算、冷却、短暂 Ready、周期掉线、取消、迟到结果、多设备独立性，以及系统唤醒/屏幕唤醒/语音键在暂停后的辅助恢复和一次有界重试。用例 12 新增：回放现场 12 次短唤醒（每次 Ready 约 70 秒）不进入暂停、短暂 Ready 仍受三次上限、设备在场（`device_presence`）解除暂停且 30 秒冷却并保留失败历史、用户取消不被在场覆盖。
- `VoiceKeyDiagnosticTests` 验证语音键下沿触发一次恢复意图、重复报告和设备上沿不重复触发；`BluetoothLifecycleTests` 验证 `system_wake`、`screen_wake` 触发、`RemoteWakeRecoveryPolicy` 资格（含睡前未 Ready 的用户在场唤醒）、挂起中断重调度策略、亮屏与会话恢复分先后的延迟唤醒接线、HID 在场恢复接线，以及重试日志的下一次尝试编号。
- `SiriRemoteActivationTests.explicitEnableWithoutMembershipSurvivesRelaunch` 使用无会员配置验证显式启用与持久化，不授予语音权益；真实 Free 账号、组件、按键与触摸仍待现场验收。
- `BluetoothLifecycleTests` 验证既有发现、扫描、代次和会话门禁；`BluetoothDiscoveryScanPolicy` 用例覆盖无关广播过滤、身份快照和稳定连接时的自动发现抑制；新增 `RemoteIdentityReconciliationPolicy` 用例覆盖唯一 HID 命中、identifier 冲突、重复指纹、私有/未知型号和发现桥接线，并静态确认替换路径不迁移旧恢复预算、会清理旧桥状态。`AppLoggerTests` 验证密集拒绝事件的聚合上限。
- `RemoteDeviceNameIntegrationTests` 验证替换 BLE identifier 后档案 ID、HID、型号、自定义名称、系统名称、硬件身份、映射、选中状态和持久化不变，且已被其他档案占用的 identifier 不写入。
- 已暂停的旧恢复预算迁移、`identifier_owned` 跳过和只有 BLE 的历史重复档案属于策略/静态验证边界；真实 CoreBluetooth 事件顺序与真实遥控器仍待现场验收。
- 生产 `SettingsView` 的隔离夹具截图只证明页面渲染；夹具不会发起真实蓝牙或录音。
- `SettingsScreenshotRenderer` 的 connection 场景分别覆盖空档案和离线档案，检查“设备”卡片、连接新的设备入口、空状态和列表；真实窗口截图覆盖中英文与浅深色。点击后进入真实设置向导仍需交互验收。
- 模拟、策略测试与构建不能证明真实 CoreBluetooth 的发现时机、功耗、首字、尾音和第三方工具文字结果。
- 本 PR 只改 macOS；Windows 未修改，跨平台等价验收仍未完成。

## 日志判定

核对 `BLE DISCOVERY_WINDOW`、`BLE RECOVERY_WINDOW`、`BLE RECOVERY_ATTEMPT`、`BLE CONNECTING`、`BLE READY` 和 `BLE DISCONNECTED`。
系统唤醒、屏幕唤醒和语音键恢复额外核对 `recovery_trigger=system_wake|screen_wake|voice_key|device_presence|automatic|manual`、`automatic_attempt_history=<n>`、`BLE RECOVERY phase=skipped ... reason=wake_not_eligible|budget_paused|cooldown`、`BLE RECOVERY phase=resumed result=scheduled|exhausted reason=suspension_interrupted`、`BLE RECOVERY_RETRY trigger=... attempt=2`（下一次尝试编号）、`VOICE KEY reconnect_requested|reconnect_skipped`。屏幕唤醒但会话仍挂起时核对 `user_wake_voice_link recovery deferred`，会话恢复时核对 `deferred_consumed=true`。HID 在场恢复核对 `BLE RECOVERY phase=requested|skipped trigger=device_presence previous_status=<status> source=hid_connected`。免预算恢复不得增加十分钟失败计数；真实握手失败仍按 `BLE RECOVERY_ATTEMPT` 计数。
使用窗口 operation_id 与 attempt_id 关联请求、尝试和唯一终态。Ready 只证明本地握手，不能代替最终文字上屏。
等待或暂停时不应出现周期超时；`BLE REJECTED` 与 `BLE ADOPT IGNORED` 只应来自通过第一层候选过滤的设备。普通无关设备在扫描结束时只汇总为 `ignored_unrelated=<n>`，不得逐设备刷屏。
