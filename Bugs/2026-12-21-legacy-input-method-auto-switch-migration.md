# 老版本输入法选择升级后未迁移到自动切换输入法

- 时间：2026-12-21
- 状态：候选修复完成；待真实旧版本安装升级与现场日志复测
- 影响范围：macOS 2.1.0 的「语音输入」页、自动切换输入法、旧版本输入法工具选择
- 功能点：老用户升级后的自动切换默认开启与目标输入法迁移

## 现场证据

- 用户反馈：
  - 老用户升级后应打开自动切换输入法，「语音输入法」应为其升级前选择的输入法。
  - 另一个现场用户打开自动切换后，切换页面再返回时开关显示为关闭。
- 用户提供的 2.1.0 (Build 649) 日志已按内部支持流程只读解密（不导出私钥、不输出用户内容）：
  - 启动后的语音输入页事件 `VOICE INPUT source_catalog refresh trigger=appear count=4 target_configured=false target_available=none`，说明该会话没有保存自动切换目标。
  - 该用户随后在 `11:42:03` 触发 `VOICE INPUT auto_switch enabled=true`，在 `11:42:05` 触发 `VOICE INPUT auto_target configured=true`，在 `11:42:16` 触发 `VOICE INPUT auto_switch enabled=false`。
  - `auto_switch enabled=false` 之后 `target_configured=true` 仍保持；`11:42:45` 返回语音输入页时目标仍已保存。
- 截图确认：自动切换开关关闭，目标控件显示带锁的「开启后可选择」；目标并非未保存，而是关闭状态按设计隐藏。
- 页面切换开关问题调查：
  - 代码中 `automaticInputSourceSwitchEnabled` 的运行时写入只有 `BridgeAppModel.swift:6285` 一处，UI 调用点只有设置页开关按钮和 Onboarding 开关。
  - `SettingsView` 切换侧边栏页面只重建 `selectedPage`，`settings` 对象和持久化值不变；`VoiceInputSettingsView` 没有在 `onDisappear` 重置自动切换。
  - 使用生产 `SettingsView` 隔离配置交互模式真实点击开关、侧边栏页面并返回，开关保持开启；该日志中也未出现 Onboarding 日志。
  - 因此该日志能确认 `11:42:16` 有一次显式关闭动作，但不能证明侧边栏页面切换会关闭开关；页面切换误触发或误触仍需用户录屏与同版本新日志复现。

## 根因

1. [VoiceInputSettings.swift](../Sources/RemoteMic/VoiceInputSettings.swift) 中旧版本输入法工具（历史版本曾保存为 `voiceInputTool` 或 `onboardingVoiceTool` 的输入法选择）通过 `settingsPageResolution` 回退为 `.other`，不再保留旧选择对应的系统输入源 ID。
2. 历史实现曾为这些输入法工具定义系统输入源 ID，但当前设置页和向导不再使用；`AppSettings` 初始化也没有把旧输入法选择迁移到 `automaticInputSourceSwitchEnabled` 和 `automaticInputSourceTargetID`。
3. 当前缺省读取为自动切换关闭、目标为空，所以老用户升级后即使升级前选择了具体输入法，也会显示「语音输入工具」且自动切换关闭、目标锁定。
4. 页面切换问题的根因尚未确认：当前代码和隔离交互复现均不支持“切换侧边栏页面主动关闭开关”；不会用推测性改动覆盖用户显式关闭的设置。

## 最小修复

- `VoiceInputTool` 增加 `legacyInputSourceID`，只为仍可解码的历史输入法工具提供对应系统输入源 ID，不新增页面入口或第三方访问。
- `AppSettings` 初始化增加一次性升级迁移：
  - 仅当 `automaticInputSourceSwitchEnabled` 尚未保存、目标输入源 ID 为空，且旧 `voiceInputTool`（优先）或旧 `onboardingVoiceTool` 能映射到历史输入法时执行。
  - 写入自动切换开启和目标输入源 ID；记录 `VOICE INPUT auto_switch_migration phase=completed result=enabled source=legacy_input_method`，不记录输入法名称或输入源 ID。
  - 用户之后关闭自动切换会保存 `false`，后续启动不满足“尚未保存”条件，不会再次自动开启。
  - 全新安装、当前已显式选择 Vokie/Typeless/语音输入工具、旧工具仅兼容读取且没有系统输入源映射、已有自动切换字段或旧配置导入均不触发迁移。
- 不修改页面切换时的设置绑定，不覆盖用户已保存的关闭状态；页面切换问题保留为待复现项。

## 验证

- 定向测试：`VoiceInputSettingsTests` 通过，覆盖旧向导值与旧语音输入页值的迁移、优先级、只迁移一次、关闭后不重复开启、现代工具选择/已保存设置/无映射值不迁移。
- 完整公开测试、公开构建、治理、边界、本地化与 `git diff --check` 结果见 PR。
- 真实升级边界：自动化使用隔离偏好域，不驱动真实旧版本安装升级；仍需在已安装旧版本并选择过具体输入法的 Mac 上安装候选包，确认自动切换开启、目标显示为升级前输入法、真实语音会话切源与文字上屏正常。页面切换丢失开关如再次出现，需要复现录屏和对应新日志定位。
