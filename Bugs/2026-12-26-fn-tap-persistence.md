# 升级或重启后 Fn 点按变为按住

## 证据与原因

在 2.1.2 源码中，用内存偏好模拟 2.0.22 的独立点按开关和已保存的 Vokie 配置。新增测试在修复前报告 7 处失败。移动会话回放中，重启前开始和结束各点按一次，重启后变成一次按住和松开。没有使用真实用户日志。

启动时只按工具是否强制要求点按来清理已保存状态。Vokie 允许两种手势，旧版也允许在未选定具体工具时手动开启点按。

## 修复与验证

区分新选择的默认行为和已保存的点按。保留旧版独立开关和 Vokie 的有效偏好，普通与完整配置导入均允许恢复 Vokie 点按。非 Fn 和已明确选择通用按住模式的配置不启用点按。

使用 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter 'VoiceInputSettingsTests|VoiceFnTapSessionControllerTests|MobileVoiceInputSessionTests|VoiceKeyModeTests|CompleteConfigurationBackupTests'` 检查升级、重启、导入、快速会话、取消和断连恢复。未复验实体遥控器、系统权限及第三方上屏，见[测试手册](../Testing/VoiceInputSettings.md)。
