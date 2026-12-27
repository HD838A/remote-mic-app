# 升级或重启后 Fn 点按变为按住

## 证据与原因

在 2.1.2 源码中，用内存偏好模拟 2.0.22 在不同向导工具下的全局 Fn 点按开关。新增测试在修复前报告 7 处失败。移动会话回放中，重启前开始和结束各点按一次，重启后变成一次按住和松开。没有使用真实用户日志。

启动时只按工具是否强制要求点按来清理已保存状态。Vokie 允许两种手势，旧版也允许在未选定具体工具时手动开启点按。

## 修复与验证

区分新选择的默认行为和已保存的点按。旧版没有 Vokie 专属开关。普通导入和完整备份恢复均检查实际的全局 Fn 点按值。非 Fn 和已明确选择通用按住模式的配置不启用点按。

使用 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter 'VoiceInputSettingsTests|VoiceFnTapSessionControllerTests|MobileVoiceInputSessionTests|VoiceKeyModeTests|CompleteConfigurationBackupTests'` 检查升级、重启、导入、快速会话、取消和断连恢复。未复验实体遥控器、系统权限及第三方上屏，见[测试手册](../Testing/VoiceInputSettings.md)。

## 复核

2.0.22 的向导手势、验证绑定和全局 Fn 点按分别保存。2.1.2 初始化时关闭点按没有触发属性观察器，不能据此断言旧值已丢失。按原始 Fn 点按值恢复，不从向导绑定推测。若用户已关闭，不重新开启。非 Fn 残留值在加载时清除，临时缺少辅助功能权限不清除偏好。

旧版完整备份缺少独立工具字段时沿用备份的向导工具。旧通用点按再导出时增加可选标记，避免和新版明确选择按住的通用配置混淆。导入前和写入时共用相同规则，防止录音中误改触发方式。新选 Vokie 只引导按住，原有点按提供显式退出操作。

## 备用麦克风复核

回放旧向导已验证点按、用户切换为按住、重启并使用备用麦克风的流程。修复前，麦克风优先使用历史手势，松键仍处于收音状态。现在 Vokie 和通用工具使用当前触发方式，保留原验证记录。运行 `MacMicrophoneInputTests` 验证松键进入停止流程，真机复验见[备用麦克风测试手册](../Testing/MacMicrophoneInput.md)。

## 重跑向导与权限复核

在 Swift 6.4 下分别以 `-Onone` 和 `-O` 编译 v2.1.2 的原版 AppSettings，使用内存偏好写入旧版 Vokie 或通用工具、已完成向导和全局点按。初始化、记录升级并重开后，运行时关闭点按，保存值仍为 true。对照实验中，还有其他存储属性未初始化时，第二次给带观察器的 @Published 属性赋值未触发 didSet。主动关闭会写入 false。该验证未运行真实安装升级，也不推断已被覆盖的偏好。

离屏复现旧通用工具从工具页继续时试用手势变成 hold，完成后重启点按丢失，取消则保留。原因是向导只生成通用按住方案，且重新选择工具会写入新版独立字段。现在根据重跑快照保留原来的 Fn 点按和旧配置身份。工具卡片、检查步骤与试用方案一致。新配置、主动关闭或换到 Vokie 不继承旧通用点按。

缺少辅助功能权限时，蓝牙语音原来只报告映射未就绪。现在优先判断权限，拒绝本次启动并提供设置入口。权限丢失或旧配置暂时无法完成映射时保留偏好。检查 `VOICE FN TAP mode_pending_permission`、`voice_key_inject_denied`、`HID PERMISSIONS changed` 和下一次启动结果。未读取用户现场日志。

另用生产会话控制器模拟组合键发出后、开始收音前撤销授权。结束点按失败时，原回调同步禁用会话，又一次进入同一清理分支。限制回调深度的实验连续三次报告 `stopTapFailed starting(1)`。调整为先清掉待结束的触发状态，再回调。相同实验只报告一次 `stopTapFailed idle`。未用真实组合键触发系统权限变化。

公开模式运行 `swift test --disable-keychain --filter 'OnboardingFlowTests|VoiceFnTapSessionControllerTests|RemoteVoiceFunctionMapperTests|ActionFeedbackCenterTests'`。权限、映射和按键由测试替身模拟，实际授权、蓝牙和文字上屏待按手册复验。
