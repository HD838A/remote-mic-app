# 遥控器普通按键无响应时缺少运行期安全输入记录

## 现场证据

在 Apple Silicon、macOS 26 和小米 RC001 上，蓝牙语音键可用，普通按键未进入 HID 动作分发。输入监控和辅助功能均已授权。独占打开返回 `kIOReturnNotPrivileged`，随后非独占打开成功。复现窗口里，macOS 安全输入为开启状态，分别观察 IOHID manager 与 device 的报告回调，两者均未收到普通按键报告。该机器尚缺同一会话中安全输入关闭后的真机对照。

上游 [#1317](https://github.com/HD838A/remote-mic-app/issues/1317) 在另一台 macOS 27 机器上记录了类似现象，并观察到安全输入释放后 HID 报告自行恢复。[Apple TN2150](https://developer.apple.com/library/archive/technotes/tn2150/_index.html) 说明安全输入会限制按键拦截。

## 源码缺口与修改

首次引导与进程启动已有安全输入信号。运行期共享轮询原先只报告权限变化。只要输入监控和辅助功能仍为授权，安全输入的开启和释放都不会留下记录，故障窗口无法与 HID 报告对照。

复用共享轮询和公开的 `IsSecureEventInputEnabled()`，后台读取布尔值。仅在有需要输入监控和辅助功能的遥控器监听订阅时采样。首个样本以及后续发生变化的样本各记一条 `HID SECURE INPUT`。取消监听后丢弃与已取消订阅关联的样本。日志只含阶段和布尔值。Secure Input 与权限撤销独立，开关均不会触发释放监听、改写按键映射或修改语音链路。

## 验证

- 定向命令：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter HIDPermissionPollTests`。
- 回归覆盖后台采样、多个订阅共享一次采样、输入监控专用订阅无需采样、状态跳变去重、权限回调不变，以及监听重连时忽略上一轮在途结果。
- 真机对照见 [实体遥控器按键偶发无响应诊断手册](../Testing/HIDIntermittentButtonDiagnostics.md#运行期安全输入真机对照)。这次修改尚未使用现场遥控器验证释放安全输入后 TV 或电源键动作、实际重连或重启。
