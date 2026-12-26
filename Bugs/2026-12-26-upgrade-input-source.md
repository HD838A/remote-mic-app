# 升级时的键盘布局误作语音目标

## 证据

用内存配置模拟从 Build 561 升级。首次启动时为 ABC 或没有可用来源，回到编辑器后再取得可用输入法。旧逻辑已保存开关，后续默认入口拒绝重试，目标仍为 ABC 或空。空目标会阻止软件触发。未读取用户日志。

## 原因和修复

启动时的输入源可能属于更新界面。仅对升级自动填入的 Apple 键盘布局或空目标记录待确认标志。在通用语音首次准备输入源前复核，读取失败时允许重试。明确选择、开关变更和配置导入取消待确认状态。日志只记录结果。

## 验证

执行 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter 'VoiceInputSettingsTests|AutomaticInputSourceSettingsTests|PreferredInputSourceMonitorTests'`。覆盖启动、重启、缺失来源、显式选择、恢复和快速会话。真实系统切换和第三方工具上屏见[测试手册](../Testing/VoiceInputSettings.md)，本次未实测。

## 复核

重跑向导的快照包含待确认状态，关闭时按原值恢复。旧版本已经保存的 ABC 无法与手动选择可靠区分，不自动覆盖。首次语音仍选中 ABC 时即完成确认。

移动语音的 Fn 点按不经过按住路径。现在在输入目标就绪后、首次按键前复核和准备来源，失败时阻止按键。排空后完成结束点按，沿用现有提交窗口恢复原来源。Typeless、Vokie、Mac 麦克风不触发通用工具切换。
