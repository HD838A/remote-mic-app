# 未选输出设备时连接页仍提示语音已就绪

2026-12-29 的两份 2.0.22 Build 561 日志显示，13:57:39（北京时间）设置变更触发重新绑定，随后出现 `no_selected_device` 和 `voice_reason=audio_selection_empty`。此后有 17 次 `audio_output_unavailable`。14:03:19 才观察到硬件变化。不能据此认定合盖或用户主动操作清空了选择。

在主线 `fdd018d2` 用已连接遥控器和空输出选择复现。卡片只显示「语音异常」，连接页只看是否正在传输，空闲时仍显示「语音已就绪」。

本次按现有选择、输出错误和恢复按钮是否可见显示提示。选择器赋值记录空值变化与事件类别，屏幕配置通知单独记录。两者仅供对时，配置结果仍看 `AUDIO REBIND`。不改变音频逻辑，也未解决选择为何变空。

公开构建下运行 `swift test --disable-keychain --disable-sandbox --filter 'RemoteDeviceCardStatusTests|SettingsPageRegressionTests|AudioSelectionRecoveryTests|VirtualMicrophoneTests|LocalizationTests|TestUserDefaultsTests'`。用实际设置视图核对中英文提示。真实设备录音和第三方识别待[现场验证](../Testing/MiRemoteVAudioStaleRecovery.md)。
