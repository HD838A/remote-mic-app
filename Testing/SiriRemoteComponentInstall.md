# Siri Remote 组件安装模块

- 适用版本/分支：本 PR 或已合入 `main` 的精确 Commit；历史分支只作为对应 PR 的审计证据。
- 适用页面：设置 → 连接与语音，左侧设备列表下方；以及 Onboarding 苹果遥控器语音测试页的组件缺失状态。
- 产品行为以 [遥控器连接生命周期规范](../feature/remote-connection-lifecycle/PRODUCT_SPEC.md) 为准。

## 测试前准备

1. 准备一台未安装 Siri Remote 系统 helper / LaunchDaemon、但已安装无线麦 SayAll 的测试 Mac；优先使用独立测试机或虚拟机，不要在用户机器上手工删除系统文件。
2. 准备真实 A2854 或 A2540、目标语音工具和受支持的虚拟音频设备。
3. 打开运行日志：`~/Library/Logs/RemoteMic/runtime.log`。
4. 记录 App 版本、Build、macOS 版本、遥控器型号和组件安装前状态。

## 用例 1：升级用户看到安装模块

1. 在未安装 Siri Remote 组件的环境打开“连接与语音”。
2. 查看左侧“连接过的设备”下方。

预期：

- 出现普通面板样式的“安装 Siri Remote 组件”模块。
- 模块说明只要求一次管理员授权，不出现下载 PKG、会员或旧版本说明。
- 模块与左侧其他面板一致，没有强调色。
- 不显示卸载按钮。
- 遥控器卡片、按键映射、语音设置和其他页面保持原样。

失败判定：模块缺失；模块使用强调色；出现“启用”“卸载”或其他卡片动作；改动左侧历史设备卡。

## 用例 2：安装成功

1. 点击“安装组件”。
2. 在系统管理员授权窗口允许一次授权。
3. 等待安装完成。

预期：

- 授权前按钮禁用并显示等待授权状态。
- 系统 helper 和 LaunchDaemon 安装完成。
- 模块自动且完全消失，不显示“已安装”或卸载按钮。
- 已有的小米、Chromecast 设备、按键映射和语音设置不受影响。
- 重新启动 App 后模块仍不显示。

失败判定：授权后模块仍显示；出现卸载按钮；安装失败却报告成功；模块隐藏但 helper/LaunchDaemon 缺失。

## 用例 3：取消与重试

1. 在管理员授权窗口点击取消。
2. 返回 App 查看模块。
3. 点击“重试”并允许授权。

预期：

- 取消后模块保留，按钮改为“重试”，并说明取消后不会自动重复弹窗。
- 重新启动 App 后不自动弹出授权窗口；启动只做静默版本与授权复核。
- 只有用户再次点击“重试”或（Onboarding 完成后）按下苹果遥控器语音键才重新请求授权。
- 重试成功后模块完全消失。

失败判定：取消后自动反复弹窗；取消后模块消失但组件未安装；重试没有重新请求授权。

## 用例 4：已安装环境

1. 使用已安装 Siri Remote 系统 helper 和 LaunchDaemon 的环境打开“连接与语音”。
2. 检查左侧设备列表下方。

预期：

- 不显示安装模块。
- 不显示卸载按钮。
- 遥控器卡片和其他页面保持原样。

失败判定：组件已安装仍显示安装模块；出现卸载入口。

## 用例 5：回归

1. 连接 RC001、RC003 或其他已支持的小米遥控器，验证连接、普通按键和语音。
2. 连接 Chromecast 语音遥控器，验证连接和语音。
3. 打开“按键映射”、语音设置、输出设备和手机连接。
4. 重复中文/英文、浅色/深色和最小生产窗口 `1067 × 760`。

预期：

- 本次只新增安装模块，不改变遥控器卡片、按键、触摸、语音、音频输出、会员入口和手机连接。
- 模块不遮挡左侧历史设备或右侧语音设置。
- 中文文字不小于 12pt，英文不截断关键说明。
- 面板在 `1067 × 760` 下可完整查看和滚动。

失败判定：任一既有设备或语音路径回退；模块导致页头、卡片或右侧面板位移；文字被裁切；新增卸载按钮。

## 用例 6：Onboarding 语音测试页入口

1. 在组件缺失的环境进入苹果遥控器语音测试页；Installer 收据存在或不存在都要覆盖。
2. 查看输入框旁的恢复操作。
3. 点击“安装组件”，分别执行取消和允许管理员授权。

预期：

- 页面显示“Siri Remote 组件未安装”和“安装组件”，不显示“重新授权”。
- 点击后请求一次管理员授权；取消后保留安装入口，允许后 helper / LaunchDaemon 安装完成。
- 安装完成后不再显示组件缺失；随后仍按真实授权、音频和文字门禁判断。

失败判定：组件缺失仍显示“重新授权”、安装入口缺失或点击无反应、取消后入口消失、安装成功后仍显示组件缺失。

## 用例 7：等待状态静默复核与自动恢复

1. 在已启用苹果遥控器且 `siriRemoteNeedsUserAction=true` 的环境中，让已安装 helper 更新到当前版本（或先用旧 helper 制造等待状态，再完成 helper 更新）。
2. 完全退出并重新启动 App，不点击“启用”或“重试”。
3. 查看遥控器卡片和日志，再按一次 Siri 语音键。
4. 另测静默复核进行中立即点击“重试”或按语音键：复核未通过时用户操作应继续执行，不丢失。

预期：

- 启动不弹出系统安装或音频授权窗口。
- 日志出现 `SIRI REMOTE ACTIVATION phase=revalidate result=requested source=startup`、`APPLE REMOTE AUDIO packet_stream phase=ready result=authorized` 和 `SIRI REMOTE ACTIVATION phase=recovered result=cleared source=ready`。
- 卡片不再显示“启用”，语音链路恢复可用；语音键首按进入采集，不再只报 `unavailable:helper_not_running`。
- helper 仍过旧或仍缺授权时，启动复核保持静默并保留“启用/重试”；卡片状态不伪报成功。
- 静默复核期间的用户操作先记录 `SIRI REMOTE ACTIVATION phase=deferred result=waiting_for_revalidation source=...`；复核得到 `ready` 时操作视为已满足，复核未通过时继续出现 `SIRI REMOTE ACTIVATION phase=requested source=...`（语音键同时出现 `APPLE REMOTE VOICE phase=recovering`），不得被静默复核吞掉。

失败判定：已更新 helper 后仍需点击“启用”才能恢复；启动弹出系统窗口；等待状态没有清除；语音键首按仍只返回 `helper_not_running`；静默复核进行中点击重试或按语音键后没有任何后续启动日志。

## 用例 8：等待状态下的语音键恢复

1. 保持 `siriRemoteNeedsUserAction=true` 或音频状态为 `unavailable:helper_not_running`，确认 Onboarding 已完成。
2. 按一次 Siri 语音键，观察日志、系统窗口和卡片状态。
3. 如出现系统授权窗口，分别执行取消和允许；再次按语音键确认恢复。

预期：

- 日志出现 `APPLE REMOTE VOICE phase=recovering result=start_requested reason=siri_remote_activation_needed` 和 `SIRI REMOTE ACTIVATION phase=requested source=voice_key`。
- 助手已安装且授权有效时，启动音频服务并完成首按采集；助手在采集重试期间变为 `ready` 时出现 `APPLE REMOTE VOICE phase=started result=retry_succeeded ... reason=audio_status_ready`。
- 即使固定重试预算已经耗尽，只要语音键仍按住且助手随后变为 `ready`，仍应立即开始采集并记录 `retry_succeeded ... reason=audio_status_ready`；用户已经松键时不得再启动采集。
- 仍缺授权时按系统流程请求一次授权；取消后保留等待状态，不循环弹窗；允许后音频恢复。
- Onboarding 未完成时，语音键不触发新的授权恢复，仍使用页面的显式“重新授权/安装组件”入口。

失败判定：语音键仍只重复 `audio_capture_not_ready` 且不启动助手；后台自动弹窗；取消后反复请求授权；助手已就绪但采集仍等待固定重试；固定重试耗尽后助手变为 `ready` 仍不采集；松键后仍开始采集。

## 用例 9：Sparkle 更新后的旧 helper 自动恢复

1. 准备已启用苹果遥控器、已完成 Onboarding、已安装旧 helper（版本 3 或无嵌入版本）的测试机。
2. 通过真实 Sparkle UI 更新到包含本修复的候选版，允许 Sparkle 重启 App。
3. 观察首次启动的静默复核、管理员授权窗口和卡片状态。
4. 分别执行取消和允许；取消后重启 App，再点击“重试”或按语音键。

预期：

- 首次启动出现 `SIRI REMOTE ACTIVATION phase=completed_update result=checking`，静默复核发现旧 helper 后记录 `phase=completed_update result=upgrade_requested`，随后出现 `phase=requested source=completed_update` 和一次管理员安装授权窗口。
- 允许授权后 helper 更新为当前版本，日志出现 `APPLE REMOTE HCI upgrade phase=ready result=installed_version_verified` 与 `APPLE REMOTE AUDIO packet_stream phase=ready result=authorized`；卡片不再显示“启用/重试”，语音键首按可采集。
- 如果更新前 helper 已是当前版本，首次启动记录 `phase=completed_update result=helper_current`，不出现管理员授权窗口。
- 取消授权后保留等待状态和“启用/重试”；重启 App 不自动重复弹窗；点击重试或按语音键可再次请求授权并恢复。
- 未启用苹果遥控器或 Onboarding 未完成时，Sparkle 更新后不自动请求 helper 安装。

失败判定：Sparkle 更新后旧 helper 没有恢复入口；首次启动反复弹窗；取消后自动重复弹窗；helper 未更新却显示 ready；必须重新运行完整 PKG 才能恢复。

## 日志收集

记录每个用例的开始/结束时间和对应日志。重点核对：

- `APPLE REMOTE COMPONENT_INSTALL phase=requested action=install source=connection_page`
- `APPLE REMOTE COMPONENT_INSTALL phase=requested action=install source=onboarding`
- `SIRI REMOTE COMPONENT state trigger=startup|status|onboarding_voice_test|install_requested`，包含 `installer_receipt_present`、`helper_present`、`launch_daemon_present`、`component_installed`、`enabled`、`needs_user_action` 和 `audio_status`

无需要求用户执行 `test -x` 或检查系统路径；以上状态行和复制诊断摘要已经提供判断所需的信息。
- `SIRI REMOTE ACTIVATION phase=changed enabled=true`
- `SIRI REMOTE ACTIVATION phase=revalidate result=requested source=startup`
- `SIRI REMOTE ACTIVATION phase=completed_update result=checking|upgrade_requested|helper_current|not_helper_upgrade`
- `SIRI REMOTE ACTIVATION phase=requested source=completed_update`
- `SIRI REMOTE ACTIVATION phase=deferred result=waiting_for_revalidation source=...`
- `SIRI REMOTE ACTIVATION phase=requested source=voice_key`
- `SIRI REMOTE ACTIVATION phase=recovered result=cleared source=ready`
- `APPLE REMOTE VOICE phase=recovering result=start_requested reason=siri_remote_activation_needed`
- `APPLE REMOTE VOICE phase=started result=retry_succeeded ... reason=audio_status_ready`
- `APPLE REMOTE HCI upgrade phase=checking`
- `APPLE REMOTE HCI upgrade phase=ready result=installed_version_verified`
- `APPLE REMOTE HCI upgrade phase=repair_requested reason=running_version_mismatch`
- `APPLE REMOTE HCI upgrade phase=repair_completed result=restarted`
- `SIRI REMOTE AUDIO phase=ready result=capture_available`
- 取消或失败时的 `authorization_helper_upgrade_*`、`authorization_helper_repair_*` 原因码和等待状态。

日志不得包含设备名、设备标识、用户内容、路径或凭据。

## 自动化与真实环境边界

- `AppleRemoteComponentInstallationTests` 验证 helper 与 LaunchDaemon 双路径检测。
- 公开全量 Swift 测试和 `scripts/verify-localizations.sh` 验证编译、文案和既有回归。
- 生产设置页离屏入口使用 `REMOTE_MIC_SETTINGS_SCREENSHOT_APPLE_REMOTE_COMPONENT=missing|installed`、`REMOTE_MIC_SETTINGS_SCREENSHOT_SECTION=connection`、尺寸 `1067 × 760` 生成静态截图；只证明布局和状态，不证明真实安装。
- 真实管理员授权、SMJobBless、Sparkle 升级、真实 A2854/A2540 语音、取消/重试和不同 macOS 版本必须在签名并公证的测试包上人工验收；未完成前只能标记为候选。
- 组件级卸载不在本模块范围，已记录在 `TODO.md`，不提供按钮，也不在测试中执行卸载。
