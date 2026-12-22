---
title: Apple Remote helper 升级验收
subtitle: 无线麦SayAll.app App 更新路径候选
template: doc
theme: blueprint
lang: zh
date: 2026-10-04
---

本候选让 App 更新包携带系统 helper 升级所需文件。
苹果遥控器默认关闭。用户主动启用后才准备其服务。
后台恢复不弹安装或音频授权窗口。
组件缺失或过旧时，只有用户主动操作才请求授权。用户可点击卡片内的启用或重试、在向导中操作，或在 Onboarding 完成后按下语音键。

2026-12-22 补充：Onboarding 完成后，已启用的苹果遥控器启动时静默复核 helper 版本与授权，复核通过时自动清除等待状态。

此能力尚未完成真实 Sparkle、系统替换与实体音频验收。

## A 用户预期

| 场景 | 预期结果 |
| --- | --- |
| 未启用的普通用户 | 启动、更新、重启、设备发现均不安装或启动 Siri 服务 |
| 已安装旧 helper，更新 App | 启动保持静默；版本仍过旧时保留等待状态；主动启用或重试时允许一次安装 |
| 已启用且等待操作，Onboarding 完成后按语音键 | 重新复核并请求音频授权，不触发安装；助手可用时首按采集成功 |
| 已安装旧 helper 且已更新为新版本，重启 App | 启动静默复核；版本与授权已满足时自动恢复并清除等待状态，不弹窗，不需要点击启用 |
| 安装完成后重启 App | 不再次请求同版本安装 |
| 系统 helper 已是新版本 | 直接继续，不自动降级 |
| 用户 Cancel | 保存等待状态，停止自动准备，不因连接重试新增窗口 |
| Cancel 后完整重启 App | 保留等待状态；启动只做静默复核，不弹窗；点击重试或（Onboarding 完成后）按下语音键才再次请求授权 |
| 旧内测配置 | 设备档案和旧向导选择不自动开启；需要主动启用一次 |
| 用户关闭功能 | 停止音频和 HID 服务；保留已安装组件及同意记录 |
| 未接入私有 Siri 包 | 不携带升级副本，也不请求安装 |

安装授权与首次音频同意是两项不同操作。
音频同意记录保留后，重启不应再次询问音频授权。
App 必须核对实际运行的 helper，才能准备音频。

## B 本地验证

| 检查 | 结果 |
| --- | --- |
| 前一轮完整社区宿主测试 | 818 项全部通过 |
| 上一轮社区发布 fixture 失败 | 返回 141（SIGPIPE）；单项及前一轮全量复查通过；保留历史日志 |
| 前一轮完整私有集成测试 | 868 项通过，含 Siri 与 Mac Remote 私有包 |
| 本轮三行卡片与激活回归 | 社区与私有集成各 57 项通过 |
| App 打包及本地结构校验 | Apple Silicon Developer ID 构建与结构校验通过 |
| helper 信任与嵌入版本（2026-10-04 历史轮次） | 签名 API 核对双方要求及版本 3，通过 |
| 本轮遥控器卡片截图 | 中英文、浅深色、未启用、重试及多卡片，共 12 张；逐张检查通过 |
| 上一轮 Onboarding 截图 | 180 张已校验尺寸与摘要；部分查看，未完成逐张验收 |
| 2026-12-22 静默复核与语音键恢复 | 定向 8 项、完整公开 1951 项通过；未改动卡片布局，真实 helper 升级与实体语音仍待验收 |
| 实际安装与 Sparkle | 尚未验收 |
| 实体遥控器和最终文字 | 尚未验收 |

helper 的升级副本放在 `Contents/Library/LaunchServices`。
原 `Contents/Helpers` 副本继续供 PKG 使用。

社区和私有集成均使用 `swift test --disable-keychain`。
截图使用生产设置页的隐藏离屏入口，不启动硬件服务。
本轮截图已保存 PNG 尺寸与 SHA-256 清单。
英文型号保持单行截断，并保留完整悬停名称。
语音卡说明的既有截断未在本轮调整。

打包脚本明确构建私有包的 helper 产品。
不得从宿主旧公共产品目录选取同名文件。
App 校验脚本检查两份文件相同、签名有效和元数据存在。
未完成公证的本地候选不用于用户分发。
本地结构校验未启用生产 Web Relay 配置门禁。
发布构建仍须注入生产配置，并执行完整发布校验。

## C 实机步骤

准备：使用正式签名并公证的完整候选 App 更新包。
在 Apple Silicon 与 Intel Ventura 分别测试。
每轮记录 App 版本、系统版本与遥控器型号。
准备旧 PKG 环境及未安装 helper 的独立环境。

1. 从旧版 App 经真实 Sparkle 更新。
2. 确认 App 启动没有自动弹窗。
3. 在向导选择苹果遥控器，或点击遥控器卡片内的启用。
4. 允许一次系统安装授权。
5. 核对新 helper 已运行及真实音频可用。
6. 完全退出并重新启动三次。
7. 确认没有同版本安装或音频授权窗口。

另测首次 Cancel：取消后等待 60 秒，并触发连接恢复。
预期不新增窗口；完全重启后仍不弹窗，启动只做静默复核。
点击卡片内的“重试”或（Onboarding 完成后）按下语音键，才可以再次请求授权。

向导的重新连接及失败恢复也能主动重试。
宿主保存等待用户操作的状态；复核未通过时保留等待状态。

在未安装 helper 的环境中，主动启用后允许安装，无需另找 PKG。
未启用时重复启动三次，系统 helper 必须仍未安装。
分别验证配置缺失、未启用和已启用两种卡片状态；启用后卡片不提供停用入口。
关闭后再次开启，旧音频进程和连接的迟到回调不得改变新状态。

系统 helper 已是新版本时，另测取消首次音频授权。
取消后重启不得再弹；点击卡片内的重试或（Onboarding 完成后）按下语音键可恢复。

已更新 helper 后，不点击任何按钮，完全退出并重启 App。
确认日志出现启动复核、音频就绪和等待状态清除：
`SIRI REMOTE ACTIVATION phase=revalidate result=requested source=startup`
`APPLE REMOTE AUDIO packet_stream phase=ready result=authorized`
`SIRI REMOTE ACTIVATION phase=recovered result=cleared source=ready`
预期卡片不再显示“启用”，语音键首按即可进入采集；不得出现系统安装或音频授权窗口。

保持等待状态并按下语音键。
确认日志出现：
`APPLE REMOTE VOICE phase=recovering result=start_requested reason=siri_remote_activation_needed`
`SIRI REMOTE ACTIVATION phase=requested source=voice_key`
若静默复核仍在进行，先出现 `SIRI REMOTE ACTIVATION phase=deferred result=waiting_for_revalidation`，复核未通过后继续出现上面的启动日志。
助手可用时首按采集成功；助手在采集重试期间或固定重试预算耗尽后变为 `ready` 时，确认出现
`APPLE REMOTE VOICE phase=started result=retry_succeeded reason=audio_status_ready`。
仍缺授权时按系统流程请求一次授权，取消后保留等待状态。

按键页只在遥控器卡片内显示启用或重试按钮；启用且可用时不显示停用按钮。
卡片不增加授权说明文字。
卡片最多三行，右侧不显示对勾。
启用按钮位于卡片右侧，并垂直居中。
遥控器图上方不得添加任何元素。

未启用时，已登记的苹果遥控器卡片仍可显示。
其余设备继续按既有连接规则显示。
回滚旧 App 时，helper 不自动降级。

连续做 10 次极速短按和 3 次正常语音会话。
确认首字快、尾字全、MiRemoteV 2ch 与最终文字正常。
最后执行原卸载 PKG，核对系统配置恢复与废纸篓记录。
RC001、RC003 的稳定语音路径必须保持原行为。

## D 失败与日志

重复安装窗口、旧 helper 仍在运行或没有声音，均判定失败。
安装接口返回成功不能单独证明通过。
仅看到 ready 也不能替代遥控器真实声音与最终文字。
已更新 helper 后仍保留等待状态、仍需点击启用，或启动时出现系统授权窗口，均判定失败。

核对 `APPLE REMOTE HCI upgrade` 的检查与最终结果。
核对 helper 启动版本及音频授权链路。
核对 `SIRI REMOTE ACTIVATION phase=revalidate`、`phase=deferred`、`phase=recovered result=cleared source=ready` 和 `source=voice_key`。
核对 `APPLE REMOTE VOICE phase=recovering` 与 `retry_succeeded ... reason=audio_status_ready`。
收集同一时间段的脱敏日志，不提供密码或授权字节。
本轮尚未改动本机系统 helper。
