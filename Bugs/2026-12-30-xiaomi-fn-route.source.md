---
title: 小米遥控器已在目标输入法时仍使用软件 Fn
template: doc
subtitle: 自动切换输入法开启时，按下前确定 F5 映射
source: 2026-12-30 · macOS · RC003 · 2.1.6（712）脱敏日志和版本对比
---
## 现象与证据

用户在豆包输入法使用免按快捷键 Fn，长按快捷键留空，麦克风自动检测。用户反馈，第一句可以唤醒，补说时偶尔无法唤醒。用户还报告在微信中有时要按两次回车。

1.9.21 使用原生 F5 → Fn。2.1.6 的通用 Fn 按住路径只根据开关、工具和按键模式申请中和 F5。即使已经选中目标输入法，也会走软件 Fn。

现场 33 次小米语音均走软件 Fn。6 次启动切换了输入法，1 次复用尚未恢复的会话，26 次已经位于目标。软件按下和释放均记录为已提交。20 次回车动作也有本地提交记录。

日志没有豆包的唤醒结果、麦克风选择或微信的候选与发送状态。可以确认按键路径与旧版不同。无法据此确定某一次失败的外部原因。保留原有回车逻辑。

## 候选修复

小米 RC001 和 RC003 共用语音映射。仅在通用工具、自动切换开启、Fn 按住模式下调整选择逻辑。

| 状态 | 处理 |
| --- | --- |
| 空闲且已选中目标 | 预置原生 Fn。按下时只读核验 F5→Fn，核验失败则拒绝本次语音并安排空闲修复。蓝牙启动和排队重放都不补发软件 Fn |
| 需要切换或目标待确认 | 预置 F5 中和。启动时只读核验，准备好输入法后再发软件 Fn。期望软件路径但映射仍未中和时拒绝本次语音 |
| 软件或原生映射无法确认 | 拒绝本次注入并记录原因。空闲后修复 |
| 按住、排队、排空或恢复中 | 保持路径。释放按软件键持有者配对。恢复结束后重新读取当前输入法。普通键按住不取消唤醒或原生映射修复 |
| 输入法通知晚于原生按下 | 保留已发生的原生触发。记录 late_switch，不再补发 |

动态切换路由时先写单条语音映射，再写完整合并表，避免 macOS 15 在缺少 Input Monitoring 时整表丢弃但仍能保留 F5 投递。最终表和回滚都保留完整普通键映射。逐服务检查读回。失败时回滚已写入的服务和当前服务的单条写入。沿用现有首段缓冲、尾音排空和恢复窗口。不变更用户配置、快捷键或音频时长。

## 验证与限制

用模拟 HID 服务交替切换映射，检查每次写入的普通键和多服务失败回滚。用启动队列、按键持有状态和音频缓冲验证已释放按键的重放、重复停止及首尾样本顺序。模拟实体 Fn 在音频排空后才松开，检查恢复完成通知。

在公开构建模式运行 `SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain` 和 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain`。结果见对应 PR。

系统输入法通知、HID 和蓝牙启动没有共同的原子时序。原生 Fn 可在蓝牙尾音播放结束前抬起。模拟服务无法证明内核实际投递、豆包收到快捷键或输入框保留首尾字。需按 Testing/VoiceKeyModes.md 和 Testing/VoiceInputSettings.md 执行真机验收。本轮按用户明确指示完成代码审阅、自动化修复后合入；截至合入尚未执行 RC001 / RC003 真机验收，合入不代表真机验收完成。

## Code review 复核（2026-12-30）

对独立 PR 做静态审查时确认 4 项失败分支，并先用模拟服务和源断言复现：

1. 非中和标记不等于原生 Fn 已生效。原生写入失败、外部改写或回滚失败后，原实现仍按 native 启动，跳过注入和拒绝。现在按下前只读核验 F5→Fn，并要求目标输入法是当前输入法；未确认时返回 `unconfirmed`，拒绝本次语音并安排空闲修复。
2. 路由切换原来只写完整表，绕过 macOS 15 的单条语音写入保护。现在先写单条语音映射，再写合并表；合并写失败时恢复当前服务和先前已写服务，最终保留普通键映射。
3. 原生切到软件映射失败后，原实现继续把按键锁定为 native，原生 Fn 已进入旧输入法。现在按下前同时检查当前输入法与目标输入法；期望软件路径但映射未中和时返回 `unconfirmed`，拒绝本次语音并修复。
4. 唤醒恢复和原生键修复把普通键按住纳入 `voiceKeyIsActive`，导致取消整条修复链。现在这两条修复只在真实语音活跃时取消；普通键按住只阻止路由切换。

复现时定向断言中未确认 native、失败切换仍按 native、整表跳过单条写入、普通键取消修复四项均成立。修复后定向 79 项测试通过；补全日志后定向 81 项测试通过；第二轮复核后 5 个定向套件共 98 项通过，全量公开测试结果见 PR。

## 日志补全

- 按下锁定记录 `cause`、`target_match`、`pending_target`、`neutralized`、`native_readback`、`services_verified`、`verify_ms`、`mapping_applied` 和 `mapping_operation_id`；软件路径也记录 `neutralized`、`pending_target`、`target_unavailable` 或 `target_mismatch` 原因，拒绝行补充 `cause` 与 `mapping_operation_id`。软件启动就绪日志记录 `verify_ms` 和降级原因。
- 路由切换记录 `write_not_authorized`、`not_applied`、`no_service` 或 `service_state_unconfirmed` 失败原因。回滚记录 `route`、失败 `stage`、服务数、表写入数、写入/读回接受状态和 `restored=x/y`；成功记录 `services_written` 与 `table_writes`。
- 映射忙延后记录 `busy_reason` 并重新置 pending；空闲修复记录 `phase=repair result=deferred|started|completed|incomplete`、`mapping_ready`、原语音 `operation_id` 以及原样重放的 `allow_mode_fallback` / `restart_siri`；路由重试耗尽记录 `result=exhausted` 后转入完整映射修复。
- 蓝牙启动在按键状态和活动诊断校验通过后才记录 `phase=started`、`route`、`replay`、`released` 和 `mapping_operation_id`；排队日志记录 `fn_route`，重放标记 `replay=true`；`VoiceFnTapSessionController` 回到空闲后异步触发一次路由恢复。

## 合入前复核（2026-12-30）

- 远端 CI 失败复现为两项：`scripts/test.sh` 的显式源文件列表缺少 `VoiceMappingHealthPolicy.swift`，导致 `XiaomiFnRoute` 不在作用域；回滚日志字符串在一次性编译时触发 Swift 类型检查超时。已补入源文件列表，并把回滚日志拆成独立子表达式。`SKIP_SWIFT_PACKAGE_BUILD=1 ./scripts/test.sh` 自测 50 项通过，类型检查通过。
- 恢复链补齐：修复分支因映射忙延后时重新置 `xiaomiRouteRefreshPending`；排队重放或软件启动降级后由 `startBluetoothVoice` 的 defer 重新置 pending；Fn 点击清理回到空闲后异步恢复路由；空闲路由重试耗尽后转入完整 `applyHIDSettings` 修复，避免损坏映射拖到下一次真实按键才处理。
- 保留忙碌期间被延后的 `applyHIDSettings` 参数 `allowVoiceKeyModeFallback` 与 `restartSiriRemote`，修复时原样重放；修复日志按实际映射状态区分 `completed` / `incomplete`，并记录 `mapping_ready`。
- `phase=started` 后移到真实按键提交和活动会话校验之后；原生映射读回耗时记录为 `verify_ms`，需在真机确认没有造成首字延迟回退。
- 新增多服务“先前服务已写成功、当前服务 merged 写入失败”回滚回归，以及无托管会话时物理 Fn 抬起触发空闲回调的回归；定向 5 个套件共 98 项通过。
- 仍有自动化无法覆盖的边界。包括物理 F5 已按下，但 HID 报告与蓝牙 voice start 都尚未到达的极短窗口。还包括原生 Fn 抬键早于尾音结束，以及 macOS 15 单条写入后合并表被丢弃时的实际投递。豆包输入法首尾字和普通键实机结果也需要真实环境确认。上述项目均保留给 `Testing/VoiceKeyModes.md` 2B 真机验收。
