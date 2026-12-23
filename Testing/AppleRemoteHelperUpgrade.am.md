---
title: Apple Remote helper 升级验收
subtitle: 无线麦SayAll.app Sparkle 与安装包更新路径
template: doc
theme: blueprint
lang: zh
date: 2026-12-23
---

App 更新包携带系统 helper 升级所需文件。
苹果遥控器默认关闭。用户主动启用后才准备其服务。

Sparkle 只替换 App；新版本首次启动会先静默复核 helper 版本与授权。
若已启用且已完成 Onboarding，复核发现 helper 缺失或过旧时会自动排队一次用户授权的安装或修复；复核通过则不弹窗。
用户也可点击卡片内的启用或重试、在向导中操作，或在 Onboarding 完成后按下语音键请求一次 helper 恢复与所需授权。

2026-12-22 补充：Onboarding 完成后，已启用的苹果遥控器启动时静默复核 helper 版本与授权，复核通过时自动清除等待状态。

2026-12-23 补充：Sparkle 更新后的首次启动自动恢复旧 helper；普通启动和重启仍保持静默。

此能力尚未完成真实 Sparkle、系统替换与实体音频验收。

## A 用户预期

| 场景 | 预期结果 |
| --- | --- |
| 未启用的普通用户 | 启动、更新、重启、设备发现均不安装或启动 Siri 服务 |
| 已启用用户通过 Sparkle 更新 App，helper 过旧 | 首次启动静默复核后自动请求一次管理员授权安装；允许后 helper 更新并恢复语音 |
| 已启用用户通过 Sparkle 更新 App，helper 已是当前版本 | 静默复核通过，不弹管理员授权窗口 |
| 已启用用户通过完整 PKG 更新 App | 安装器替换 helper；App 启动复核通过，不弹额外授权 |
| Sparkle 更新后取消管理员授权 | 保留“启用/重试”和等待状态；后续普通启动不自动弹窗，点击启用/重试或按语音键才再次请求 |
| 已安装旧 helper，普通启动 | 静默复核；版本仍过旧时保留等待状态；主动启用或重试时允许一次安装 |
| 已启用且等待操作，Onboarding 完成后按语音键 | 重新复核并请求所需授权；助手过旧或缺失时允许一次安装/修复，助手可用时首按采集成功 |
| 已安装旧 helper 且已更新为新版本，重启 App | 启动静默复核；版本与授权已满足时自动恢复并清除等待状态，不弹窗，不需要点击启用 |
| 磁盘已是新版本但运行进程仍是旧版本 | 静默路径报告运行版本不匹配；用户授权路径执行一次修复，不循环弹窗 |
| 安装完成后重启 App | 不再次请求同版本安装 |
| 系统 helper 已是新版本 | 直接继续，不自动降级 |
| 用户 Cancel | 保存等待状态，停止自动准备，不因连接重试新增窗口 |
| Cancel 后完整重启 App | 保留等待状态；启动只做静默复核，不弹窗；点击重试、按语音键或下一次更新才再次请求授权 |
| 旧内测配置 | 设备档案和旧向导选择不自动开启；需要主动启用一次 |
| 用户关闭功能 | 停止音频和 HID 服务；保留已安装组件及同意记录 |
| 未接入私有 Siri 包 | 不携带升级副本，也不请求安装 |

安装授权与首次音频同意是两项不同操作。
音频同意记录保留后，重启不应再次询问音频授权。
App 必须核对实际运行的 helper，才能准备音频。

## B 本地验证

| 检查 | 结果 |
| --- | --- |
| 私有 helper 升级与自愈定向测试 | 35 项 / 2 套件通过，含静默失败、用户授权安装/修复、取消、并发、不可信拒绝和运行版本修复 |
| 本轮私有完整包测试 | 146 项 / 14 套件通过 |
| 本轮公开定向测试 | 公开模式 10 项通过；含私有源 83 项 / 13 套件通过 |
| 本轮公开完整测试 | 2002 项 / 138 套件通过 |
| 本轮构建与结构校验 | 私有 UI-only 构建通过；完整 App 构建与结构校验待执行 |
| 实际 Sparkle 更新与管理员授权 | 尚未验收 |
| 实际安装器 helper 替换 | 尚未验收 |
| 实体遥控器和最终文字 | 尚未验收 |

helper 的升级副本放在 `Contents/Library/LaunchServices`。
原 `Contents/Helpers` 副本继续供 PKG 使用。

社区和私有集成均使用 `swift test --disable-keychain`。
截图使用生产设置页的隐藏离屏入口，不启动硬件服务。
本轮不改卡片布局或文案，不新增 UI 截图。

打包脚本明确构建私有包的 helper 产品。
不得从宿主旧公共产品目录选取同名文件。
App 校验脚本检查两份文件相同、签名有效和元数据存在。
未完成公证的本地候选不用于用户分发。
本地结构校验未启用生产 Web Relay 配置门禁。
发布构建仍须注入生产配置，并执行完整发布校验。

## C 实机步骤

准备：使用正式签名并公证的完整候选 App 更新包和 Sparkle 更新包。
在 Apple Silicon 与 Intel Ventura 分别测试。
每轮记录 App 版本、系统版本与遥控器型号。
准备旧 PKG 环境（helper 版本 3 或缺少嵌入版本）及未安装 helper 的独立环境。

### 用例 1：Sparkle 更新自动升级旧 helper

1. 用旧版 App 和旧 helper 启动，确认苹果遥控器已启用且 Onboarding 已完成。
2. 通过真实 Sparkle UI 更新到包含本修复的候选版。
3. 允许 Sparkle 重启 App，观察首次启动。
4. 在管理员授权窗口分别执行取消和允许。
5. 允许后核对 helper 版本、日志、卡片状态和真实语音。
6. 另测静默复核期间按语音键并在复核失败前松开，确认更新恢复不丢失。

预期：

- 允许后日志出现 `SIRI REMOTE ACTIVATION phase=completed_update result=upgrade_requested`、`phase=requested source=completed_update`，随后 helper 升级并出现 `APPLE REMOTE AUDIO packet_stream phase=ready result=authorized`。
- 卡片不再显示“启用/重试”，Siri 语音键首按即可进入采集。
- 取消后卡片保留“启用/重试”，等待状态保留；不重复自动弹窗；再次点击重试或按语音键可恢复。
- 静默复核期间语音键已松开时记录 `phase=deferred result=dropped reason=voice_key_released`，仍继续执行已排队的 `completed_update` 恢复，不丢失本次更新升级机会。
- 如果更新前 helper 已是当前版本，启动静默通过，不出现管理员授权窗口。

### 用例 2：普通启动与重启

1. 完全退出并重新启动三次。
2. 不点击启用或重试。

预期：

- 不出现系统安装或音频授权窗口。
- 已启用且 helper 当前时，日志出现 `SIRI REMOTE ACTIVATION phase=revalidate result=requested source=startup`、`APPLE REMOTE AUDIO packet_stream phase=ready result=authorized` 和 `SIRI REMOTE ACTIVATION phase=recovered result=cleared source=ready`。
- helper 仍过旧或仍缺授权时，启动复核保持静默并保留“启用/重试”；卡片状态不伪报成功。

### 用例 3：显式启用、重试与语音键恢复

1. 在 helper 缺失或过旧的环境点击卡片内的启用/重试，允许一次系统安装授权。
2. 再在等待状态下按一次 Siri 语音键，分别执行取消和允许。
3. 另测静默复核进行中立即点击重试或按语音键。

预期：

- 首次启用/重试请求一次管理员授权并完成 helper 安装/升级；成功后卡片恢复。
- 静默复核期间的用户操作先记录 `SIRI REMOTE ACTIVATION phase=deferred result=waiting_for_revalidation source=...`；复核未通过后继续出现 `SIRI REMOTE ACTIVATION phase=requested source=...`（语音键同时出现 `APPLE REMOTE VOICE phase=recovering`），不得被静默复核吞掉。
- 语音键路径在助手已安装且授权有效时首按采集成功；缺授权时只请求一次系统授权；取消后保留等待状态。
- 助手在采集重试期间或固定重试预算耗尽后变为 `ready` 时，确认出现 `APPLE REMOTE VOICE phase=started result=retry_succeeded reason=audio_status_ready`；用户已松键时不得再启动采集。

### 用例 4：运行进程仍是旧版本或 helper 不可达

1. 让磁盘 helper 已是 v4，但 launchd 仍运行旧 v3 进程（或不提供运行版本查询）。
2. 普通启动 App，观察状态。
3. 点击启用/重试或按语音键，允许一次管理员授权。
4. 另测 helper 不可达/超时后再次点击重试。

预期：

- 静默启动报告 `authorization_helper_upgrade_running_version_mismatch` 或 `authorization_helper_upgrade_running_version_unknown`，不弹管理员授权。
- 用户授权路径记录 `APPLE REMOTE HCI upgrade phase=running_version_mismatch result=repair_requested` 或 `phase=running_version_unknown result=repair_requested`，随后出现 `phase=repair_completed result=restarted`，旧进程退出并恢复。
- helper 不可达/超时后，用户授权路径记录 `phase=repair_requested reason=helper_unreachable` 并尝试一次修复。
- 同一次准备不重复修复；修复失败后不循环弹窗，保留“重试”。

### 用例 5：首次安装与 Onboarding

1. 在未安装 helper 的环境打开 Onboarding 苹果遥控器语音测试页。
2. 分别执行取消和允许管理员授权。
3. 完成后进入设置页，点击启用/重试。

预期：

- 页面显示“Siri Remote 组件未安装”和“安装组件”，不显示“重新授权”。
- 点击后请求一次管理员授权；取消后保留安装入口，允许后 helper / LaunchDaemon 安装完成。
- 普通正式用户未启用时，启动、重启和刷新设备均无 Siri 授权窗口或新系统服务。

### 用例 6：取消与回滚

1. 取消首次音频授权，等待 60 秒并触发连接恢复。
2. 完全退出并重新启动 App。
3. 回滚到旧 App，确认 helper 不降级。

预期：

- 取消音频授权后不新增窗口；重启不弹窗，启动只做静默复核。
- 点击卡片内的“重试”、按语音键或下一次更新才再次请求授权。
- 回滚旧 App 时，helper 不自动降级，旧接口保持兼容。

### 用例 7：语音与卸载回归

1. 连续做 10 次极速短按和 3 次正常语音会话。
2. 确认首字快、尾字全、`MiRemoteV 2ch` 与最终文字正常。
3. 最后执行原卸载 PKG，核对系统配置恢复与废纸篓记录。
4. 回归 RC001、RC003 的稳定语音路径。

预期：

- 快速短按与连续会话首尾完整，无新增弹窗。
- 卸载后无残留系统服务，HCI 配置恢复安装前状态。
- RC001、RC003 行为不回退。

## D 失败与日志

Sparkle 更新后 helper 过旧却没有恢复入口，判定失败。
取消后反复弹窗、普通启动出现管理员授权，判定失败。
系统组件未更新、假 ready 或真实音频不可用，也判定失败。
安装接口返回成功不能单独证明通过。
仅看到 ready 也不能替代遥控器真实声音与最终文字。

核对 `SIRI REMOTE ACTIVATION phase=completed_update` 的 `result=checking|upgrade_requested|helper_current|not_helper_upgrade`。
核对 `SIRI REMOTE ACTIVATION phase=requested source=completed_update`。

核对 `APPLE REMOTE HCI upgrade` 的检查、安装、修复与最终结果。
核对 `SIRI REMOTE ACTIVATION phase=revalidate`、`phase=deferred`、`phase=recovered result=cleared source=ready` 和 `source=voice_key`。
核对 `APPLE REMOTE VOICE phase=recovering` 与 `retry_succeeded ... reason=audio_status_ready`。
收集同一时间段的脱敏日志，不提供密码或授权字节。
本轮尚未改动本机系统 helper。
