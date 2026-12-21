# 老版本输入法选择升级后未迁移到自动切换输入法

- 时间：2026-12-21
- 状态：候选修复完成；待真实旧版本安装升级与现场日志复测
- 影响范围：macOS 2.1.0 的「语音输入」页、自动切换输入法、旧版本输入法工具选择
- 功能点：老用户升级后的自动切换默认开启与目标输入法迁移

## 现场证据

- 用户反馈：
  - 老用户升级后应打开自动切换输入法，「语音输入法」应为其升级前选择的输入法。
  - 另一个现场用户打开自动切换后，切换页面再返回时开关显示为关闭。
- 用户提供的 2.1.0 (Build 649) 会话日志已按内部支持流程只读解密（不导出私钥、不输出用户内容）：
  - 会话初始状态为自动切换关闭、目标未配置。
  - `seq=234` 出现 `VOICE INPUT auto_switch enabled=true`，即用户开启自动切换。
  - `seq=237` 出现 `VOICE INPUT auto_target configured=true`，即设置目标。
  - `seq=255` 出现 `VOICE INPUT auto_switch enabled=false`，即显式关闭自动切换。
  - `seq=285` 返回语音输入页时目标仍为已配置状态；关闭状态按设计隐藏目标控件。
- 截图确认：自动切换开关关闭，目标控件显示带锁的「开启后可选择」；目标并非未保存，而是关闭状态按设计隐藏。
- 页面切换开关问题调查：
  - 代码中 `automaticInputSourceSwitchEnabled` 的运行时写入只有 `BridgeAppModel.swift:6285` 一处，UI 调用点只有设置页开关按钮和 Onboarding 开关。
  - `SettingsView` 切换侧边栏页面只重建 `selectedPage`，`settings` 对象和持久化值不变；`VoiceInputSettingsView` 没有在 `onDisappear` 重置自动切换。
  - 使用生产 `SettingsView` 隔离配置交互模式真实点击开关、侧边栏页面并返回，开关保持开启。
  - 因此该日志能确认 `seq=255` 有一次显式关闭动作，但不能证明侧边栏页面切换会关闭开关；页面切换误触发或误触仍需用户录屏与同版本新日志复现。

## 根因

1. [VoiceInputSettings.swift](../Sources/RemoteMic/VoiceInputSettings.swift) 中旧版本输入法工具（历史版本曾保存为 `voiceInputTool` 或 `onboardingVoiceTool` 的输入法选择）通过 `settingsPageResolution` 回退为 `.other`，不再保留旧选择对应的系统输入源 ID。
2. 历史实现曾为这些输入法工具定义系统输入源 ID，但当前设置页和向导不再使用；`AppSettings` 初始化也没有把旧输入法选择迁移到 `automaticInputSourceSwitchEnabled` 和 `automaticInputSourceTargetID`。
3. 当前缺省读取为自动切换关闭、目标为空，所以老用户升级后即使升级前选择了具体输入法，也会显示「语音输入工具」且自动切换关闭、目标锁定。
4. 2.0.22/2.0.23 已移除具体输入法工具，只保存 `onboardingVoiceTool` 的 `unselected`/`typeless`/`vokie`/`other`，并且没有 `voiceInputTool` 与自动切换字段。旧迁移只处理能映射到历史输入法的值，因此这两个版本的已完成老用户升级后同样保持自动切换关闭、目标为空。
5. 页面切换问题的根因尚未确认：当前代码和隔离交互复现均不支持“切换侧边栏页面主动关闭开关”；不会用推测性改动覆盖用户显式关闭的设置。

## 最小修复

- `VoiceInputTool` 增加 `legacyInputSourceID`，只为仍可解码的历史输入法工具提供对应系统输入源 ID，不新增页面入口或第三方访问。
- `AppSettings` 初始化增加一次性升级迁移：
  - 仅当 `automaticInputSourceSwitchEnabled` 尚未保存、目标输入源 ID 为空，且旧 `voiceInputTool`（优先）或旧 `onboardingVoiceTool` 能映射到历史输入法时执行。
  - 写入自动切换开启和目标输入源 ID；记录 `VOICE INPUT auto_switch_migration phase=completed result=enabled source=legacy_input_method`，不记录输入法名称或输入源 ID。
  - 用户之后关闭自动切换会保存 `false`，后续启动不满足“尚未保存”条件，不会再次自动开启。
  - 全新安装、当前已显式选择 Vokie/Typeless/语音输入工具、旧工具仅兼容读取且没有系统输入源映射、已有自动切换字段或旧配置导入均不触发旧输入法值迁移。
- `AppSettings.recordLaunchAndDetectCompletedUpdate` 增加构建升级首次启动迁移：
  - 检测到构建号升级、启动前已完成引导（`onboarding.completedVersion > 0`）、自动切换开关/目标均未保存，且前置旧输入法值迁移未写入目标时执行一次。
  - 通过公开 Text Input Source Services 读取当前系统输入源；在当前可选择列表内时设为目标，否则目标留空但自动切换仍开启。记录 `VOICE INPUT auto_switch_migration phase=completed result=enabled source=current_input_source target_configured=<bool>`，不记录输入源名称或 ID。
  - 写入迁移版本 `voiceInput.autoSwitchMigrationVersion=1`；全新安装首次启动也记录该版本，因此全新安装后续升级、未完成引导、同构建号重启或已保存自动切换字段均不会误触发。
  - 旧输入法值迁移优先于当前输入法迁移，已有旧输入法记录时目标不被当前输入法覆盖。
- 不修改页面切换时的设置绑定，不覆盖用户已保存的关闭状态；页面切换问题保留为待复现项。

## 验证

- 定向测试：`VoiceInputSettingsTests` 49 项/2 suites 通过，覆盖旧向导值与旧语音输入页值的迁移、优先级、只迁移一次、关闭后不重复开启、2.0.22/2.0.23 已完成老用户升级使用当前输入法、当前输入源不可用时目标留空、现代工具选择/已保存设置/非升级启动/未完成引导/全新安装后续升级不迁移。
- 完整公开测试 1979 项/137 suites 通过；公开构建、仓库治理、仓库边界、本地化与 `git diff --check` 结果见 PR。
- 真实旧版本升级实测（2026-12-21，隔离 bundle ID 与偏好域，不修改正式配置）：
  - 下载公开 v2.0.22 (Build 561) 与 v2.0.23 (Build 581) 安装包，使用独立 bundle ID 的 ad-hoc 重签副本；先写入已完成引导的最小旧配置并运行旧版，让旧版自行写入 `launch.lastLaunchedBuild=561/581`，确认无自动切换字段与 `voiceInputTool`。
  - 替换为 Build 651（`942f61e3`）启动后，两个版本均写入 `automaticInputSourceSwitchEnabled=1`、非空 `automaticInputSourceTargetID`（与公开 Text Input Source Services 读取的当前输入源一致）和 `voiceInput.autoSwitchMigrationVersion=1`，`voiceInputTool` 仍不存在；`runtime.log` 出现 `VOICE INPUT auto_switch_migration phase=completed result=enabled source=current_input_source target_configured=true`。
  - 显式关闭自动切换后重启，开关保持关闭、目标保留，且不再出现迁移日志。
  - 全新安装 Build 651 首次启动记录迁移版本但不开启自动切换；模拟完成引导后升级到 Build 652，仍不开启、不迁移。
  - 实测期间临时退出正式 SayAll，测试完成后已重新启动正式 Build 651；真实正式偏好域未修改。
- 现场验收边界：真实旧版本升级路径的配置迁移已用真实旧版/新版二进制实测；真实语音会话的输入源切换、恢复与文字上屏仍需在真实设备和目标输入法上验收。页面切换丢失开关如再次出现，需要复现录屏和对应新日志定位。
