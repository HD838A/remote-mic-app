# Sparkle 更新后 Siri Remote helper 仍为旧版本

- 时间：2026-12-23
- 状态：候选修复，等待私有平台新版本 pin、真实 Sparkle 更新、管理员授权和实体语音验收
- 影响范围：从 2.0.x 通过 Sparkle 应用内更新到 2.1.0/2.1.1、已启用苹果遥控器语音的用户
- 功能点：App 更新后的 Siri Remote helper 升级与恢复
- 简单描述：Sparkle 只替换 App，系统 helper 仍停在旧版本；点击卡片“启用”只重新校验，不能安装新 helper，表现为闪一下后继续语音异常

## 原始记录

用户提供的另一台 Mac 脱敏日志，包含 `2.1.0 (662)`、`2.1.1 (674)` 和更早正常工作的 `2.0.23 (581)`：

```text
APP BUILD ... ver=2.1.1 build=674 ... private_platform_version=2.28.0
APPLE REMOTE HCI upgrade phase=failed reason=authorization_helper_upgrade_version_mismatch
APPLE REMOTE AUDIO packet_stream phase=failed reason=authorization_helper_upgrade_version_mismatch
SIRI REMOTE COMPONENT ... helper_present=true launch_daemon_present=true component_installed=true enabled=true needs_user_action=true audio_status=unavailable:authorization_helper_upgrade_version_mismatch
REMOTE CARD_ACTION phase=requested action=enable source=user
SIRI REMOTE ACTIVATION phase=requested source=user_action
APPLE REMOTE AUDIO packet_stream phase=preparing_hci
APPLE REMOTE HCI upgrade phase=checking
APPLE REMOTE HCI upgrade phase=failed reason=authorization_helper_upgrade_version_mismatch
REMOTE CARD_STATUS ... state=voice_failed
```

2.1.1 启动时已经执行 2026-12-22 的静默复核：

```text
SIRI REMOTE ACTIVATION phase=revalidate result=requested source=startup needs_user_action=true audio_status=unavailable:authorization_user_action_required
APPLE REMOTE AUDIO component=starting helper=present
SIRI REMOTE COMPONENT ... needs_user_action=true audio_status=unavailable:authorization_helper_upgrade_version_mismatch
```

2.1.0 两次会话共出现 39 次、2.1.1 会话出现 11 次 `authorization_helper_upgrade_version_mismatch`；每次点击启用都在约 1 秒内回到同一失败状态。2.0.23 会话曾正常到达 `ready` 和 `starting`。

## 调查

- 2.0.22/2.0.23 固定私有平台 2.22.4，helper 版本要求为 3；2.1.0/2.1.1 固定 2.28.0，helper 版本要求提升为 4。
- 2.28.0 的 helper 升级路径只校验磁盘版本，不再在 App 内调用 `SMJobBless` 或 `SMJobRemove`；注释明确把安装交给 Installer PKG。
- 2.1.1 公网 Apple Silicon 安装 PKG 内的 Siri Remote 组件 helper 嵌入版本为 4；App 内嵌的两份 helper 也都是版本 4。
- 用户日志显示 helper 和 LaunchDaemon 均存在，因此版本不匹配来自已安装 helper 低于版本 4（旧 PKG helper 也可能没有嵌入版本）；远程机器上的具体 helper 版本无法从日志直接读取，属于推断。
- 2026-12-22 的修复只覆盖“等待用户操作标记残留”的启动复核，不能升级真正过旧的 helper；2.1.1 日志证明复核已执行，但随后仍失败于版本不匹配。

## 根因

Sparkle 应用内更新只替换 App 包，不更新 `/Library/PrivilegedHelperTools/com.hd838a.SayAll.AppleRemoteHCIService` 与对应 LaunchDaemon。2.1.0/2.1.1 的私有平台 2.28.0 又移除了 App 内用户授权安装/修复路径，因此升级后 App 需要 helper 版本 4，而系统仍是版本 3 或无版本；卡片“启用”只能再次校验并失败。2.28.0 同时移除了“磁盘已是新版本但运行进程仍是旧版本”的用户修复路径。

## 修复

- 私有平台恢复用户授权的 helper 安装与一次性修复：静默启动只校验；显式用户操作可验证 App 内 helper 签名、版本和授权客户端后先 `SMJobRemove` 旧 job 再 `SMJobBless`，旧 job 移除失败时仍尝试 `SMJobBless`，避免旧 job 阻止升级，失败或取消不伪报成功；磁盘已新但运行进程过旧或无法查询运行版本时，用户授权路径执行一次 `SMJobRemove` + `SMJobBless`，不循环。
- 公开宿主在 App 完成更新后的首次启动，把一次用户授权的 helper 恢复排在静默复核之后：静默复核通过则丢弃恢复请求且不弹窗；发现 helper 版本过旧、缺失、运行版本不匹配或 helper 不可达时自动发起一次恢复；用户取消后保留等待状态，后续普通启动不重复弹窗。静默复核期间按语音键后松开不会丢掉已排队的更新恢复。显式启用、重试、Onboarding 安装组件和 Onboarding 完成后的语音键恢复继续可请求一次安装或修复。
- 同步更新产品规范、测试手册、日志字段和 `TODO.md`。

## 验证

- 私有 helper 升级与自愈定向测试：35 项 / 2 套件通过，覆盖静默失败、用户授权安装/修复、取消、并发、不可信拒绝、运行版本修复和元数据一致性。
- 私有完整包测试：146 项 / 14 套件通过；私有 UI-only 构建通过。
- 公开定向测试：公开模式 10 项通过；含私有源 83 项 / 13 套件通过。
- 公开完整测试：2002 项 / 138 套件通过。
- 私有平台新版本 tag 与公开 `config/release-dependencies.json` pin 更新：尚未执行；公开仓当前仍固定旧私有平台版本。
- 真实 Sparkle 更新、管理员授权允许/取消、旧 PKG helper 升级、运行中旧进程修复、实体 A2540/A2854 语音和第三方文字上屏：尚未执行，必须用正式签名并公证的候选包验收。

## 边界

- 模拟测试、构建、签名和安装包检查只能证明各自边界；不能替代真实 Sparkle 升级、管理员授权和真实音频文字验收。
- 远程机器上旧 helper 的精确版本和更新方式（Sparkle 或 PKG 是否勾选组件）无法从日志确认；需要真实升级路径复验。
- 本轮不改变音频同意记录、HCI 临时状态格式、helper 路径、服务标识或卸载流程。
