# 移动语音未使用 Typeless 翻译和问答预设

## 证据和原因

移动语音只接收是否点按 Fn 的布尔值。即使 Mac 已选择翻译或问答，移动端仍按普通听写启动。通过注入按键记录器和手动调度器检查首个触发事件，没有读取第三方数据或用户日志。

## 修复

宿主只为 Typeless 传递当前模式。移动会话在等待目标前固定启动预设，复用现有触发方案、音频缓存、排空和失败处理。旧自定义模式不引入任意快捷键。结束只发普通 Fn 点按。

## 验证

运行 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter 'MobileVoiceInputSessionTests|VoiceFnTapSessionControllerTests|VoiceInputSettingsTests'`。覆盖手机、手表和云端来源的组合键、尾音、连续会话及失败恢复。按键提交不证明目标工具收到或完成处理。真机连接和文字见[移动语音测试手册](../Testing/MobileTypelessFnTap.md)，本次未实测。

延迟就绪回放同时覆盖听写、翻译和问答。移动预设提交只记录稳定模式和提交结果，不能据此推断第三方上屏。
