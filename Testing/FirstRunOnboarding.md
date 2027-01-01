# 首次使用设置向导测试手册

## Chromecast 引导恢复（2026-12-27）

适用范围：含 Chromecast 私有包的构建恢复 Onboarding 控制来源页的 Chromecast 入口和既有 Chromecast 引导。只改动 Chromecast 相关显示与进行中向导续接恢复；小米、苹果、手机 App、微信小程序的卡片、顺序、门禁、样式和其他步骤不变。

1. 使用包含 Chromecast 实现的构建打开控制来源页，展开“更多控制方式”。预期：同时包含 Mac Remote Package 时显示 3 项，Chromecast 语音遥控器排在首位，其后仍是手机 App / Apple Watch 和小程序；只包含 Chromecast Package 时仅显示 1 项 Chromecast；公开构建仍不显示 Chromecast。
2. 选择 Chromecast 并继续。预期：右栏显示 `ChromecastConnectionPhoto()` 实拍图；权限页、两步首次连接引导、虚拟音频、语音工具手势、语音测试、Chromecast 普通按键列表和完成页沿用当前 main 的现有门禁与布局。
3. 向导中断或重新进入已保存的控制来源页时，若已选 Chromecast 且构建支持，停在本页并保持“更多控制方式”展开和选中。从设置或连接页主动重新运行向导时沿用现有流程：来源重置为未选择，重新选择 Chromecast 后展开并保持选中。
4. 在公开构建或缺少 Chromecast 实现的构建中注入已选 `.chromecastRemote`。预期：回到控制来源页并重置为未选择，且不出现 Chromecast 卡片。
5. 使用 `REMOTE_MIC_ONBOARDING_SCREENSHOT_CONTROL_SOURCE=chromecast_remote` 生成中英文、浅色/深色的生产离屏截图，逐页检查控制来源、权限、连接、音频、语音工具、语音测试、普通按键和完成页；确认无裁切、无旧版样式、无非 Chromecast 功能变化。

失败判定：含 Chromecast 实现的构建仍隐藏 Chromecast；公开构建出现 Chromecast；其他来源顺序、样式或门禁改变；已保存的 Chromecast 续接状态被重置；后续页面显示旧版布局或把 Chromecast 门禁串给其他来源。

### 本轮结果（2026-12-27 Chromecast 引导恢复）

- 最新主线同步（2027-01-01）：合并 `origin/main@299d259097705b31f3cabaa68be880037a9fcc96`（merge commit `45768fb8`），并复跑以下验证。
- 自动化：公开与包含 Chromecast 私有包两种模式的 `swift test --disable-keychain --filter OnboardingFlowTests` 均为 158 tests / 1 suite PASS，覆盖构建能力可见性、已选 Chromecast 续接保留、无包回退清除、Chromecast 连接引导与普通按键列表。公开完整套件 2192 tests / 152 suites PASS；含 Chromecast 私有包完整套件 2198 tests / 153 suites 中 2197 项通过，唯一失败为既有的环境敏感用例 `BuildSigningTests.releaseControlPlaneFixtureHasExecutableRegressionCoverage`（注入 `SAYALL_CHROMECAST_PACKAGE_PATH` 时发布夹具未清除该变量；公开模式同一用例 PASS，本次未改发布脚本）。
- 构建与静态检查：公开构建和含 Chromecast 私有包构建均通过；`git diff --check`、`scripts/check-repository-boundaries.sh`、`scripts/verify-localizations.sh`、`plutil -lint Resources/Info.plist`、`scripts/verify-repository-governance.sh origin/main`、`SKIP_SWIFT_PACKAGE_BUILD=1 ./scripts/test.sh`（50 项通过）均通过。
- 截图：生产 `OnboardingScreenshotRenderer` 在含 Chromecast 私有包构建中生成中英文 × 浅色/深色 4 组 × 9 页 = 36 张 PNG，均为 `2040 × 1600`；逐页检查中文浅色 9 页，并检查英文浅色、英文深色、中文深色的控制来源页。控制来源页默认展开“更多控制方式”并选中 Chromecast，连接页显示 Chromecast 配对引导与实拍图，后续页面无裁切。截图保存在仓库外持久证据目录，不提交进仓库。
- 真实环境边界：本轮未重新执行真实 Chromecast 设备蓝牙配对、ATVV 语音、虚拟音频和第三方工具文字上屏验收，完成前保持候选。

## 旧通用工具重跑向导（2026-12-27）

1. 从没有独立工具字段且已启用全局 Fn 点按的旧配置升级。在「关于」中重跑向导，仍使用「语音输入工具」。左侧应显示「按一次说话」，右侧第 2 步提示检查 Fn 点按，不增加手势按钮。
2. 点完四项并继续。小米遥控器仍按住收音，工具侧收到开始和结束各一次 Fn 点按。移动端核对按一次开始、再按一次结束。完成语音上屏验证和向导后重启，检查工具、Fn 点按及自动切换设置。分别在试用时取消和中断后重开，检查原设置。
3. 换到 Vokie 时默认按住。取消重跑后恢复原通用点按。主动选择「切换为按住说话」后再重跑，不得复活点按。
4. 本轮按流程变更核对公开构建九页生产清单和中英文浅深色截图。离屏测试模拟验证完成，未代替实体遥控器、系统授权及真实上屏验收。

## Vokie 新配置与升级兼容（2026-12-27）

本次涉及向导工具选择和语音测试。按生产清单覆盖完整流程，旧记录中的双模式选择不再作为新配置验收条件。

1. 分别从实体遥控器和移动来源进入向导，选择 Vokie。确认没有手势选择器，提示把 Vokie 的按住说话设为 Fn。
2. 进入语音测试，核对按住与松开提示、麦克风、权限和真实上屏。失败时不能通过。返回换到 Typeless 后必须重新核对。
3. 用已完成向导且全局 Fn 点按开启的旧 Vokie 配置升级。重跑前后保持原触发方式。仅有旧手势记录、全局点按关闭时仍使用按住。重跑中切换工具并关闭向导，重启核对工具、触发键与自动切换设置。
4. 对照公开构建的九页中英文浅色与深色截图。离屏回放覆盖新配置、返回与取消。真实遥控器、移动客户端、系统授权和第三方上屏待现场验收。

> 执行本手册或修改 Onboarding 前，先完整阅读跨平台产品规范 [`feature/first-run-onboarding/PRODUCT_SPEC.md`](../feature/first-run-onboarding/PRODUCT_SPEC.md) 和 [macOS 平台适配](../feature/first-run-onboarding/platform-macos.md)。未来 Windows 测试应从同一产品规范出发，并使用 [Windows 平台适配](../feature/first-run-onboarding/platform-windows.md) 建立独立测试手册。

## 自动切换输入法文案统一（2026-12-26）

适用版本为包含本修改的 `main` 或对应候选；验证分支为 `fix/onboarding-voice-input-label-20261226`，起点 `origin/main` 为 `9e608eb18904afa221d2a59f918d5c06f1e3f9c0`。影响分类：纯文案与本地化变化，不改变流程、能力门禁、持久化或共享布局。Onboarding 自动切换卡的“语音输入法”行标签与失败提示改为直接引用正式“语音输入”页的同一本地化键 `voice_input.auto_switch.target_label` / `voice_input.auto_switch.failed_hint_target_label`；缺失目标提示和语音测试页确认文案中的“目标输入法”统一改为“语音输入法”；移除旧键 `voice_input.auto_switch.target` 与 `voice_input.auto_switch.failed_hint`。

### 验证步骤

1. 在 `1020 × 772` 使用生产离屏入口生成语音工具页的未保存默认态、显式关闭和目标不可识别状态，覆盖中文/英文、浅色/深色。预期：自动切换卡的目标行标签为“语音输入法 / Voice input source”，与正式“语音输入”页一致；缺失目标时的底部提示为“请选择可用的语音输入法 / Choose an available voice input source”；页面无裁切或 `380pt` 列宽回退。
2. 生成语音测试页的中英文、浅色/深色截图，检查第三条确认项。预期：中文显示“语音输入前会自动切换到语音输入法；我已确认语音输入工具可以正常使用”，英文显示“Auto-switch changes to the voice input source before voice input; I confirmed Voice Input Tool is ready to use”；配置无效时仍显示原警告并阻止继续。
3. 检查 `Localizable.strings` 中英文键一致，且 Onboarding 与设置页均引用 `voice_input.auto_switch.target_label` 与 `voice_input.auto_switch.failed_hint_target_label`；旧文案和旧键不再出现在用户可见界面或 Onboarding 源码。

失败判定：Onboarding 仍显示“目标输入法 / Target input source”，两个页面使用不同标签本地化键，英文文案未同步，语音测试确认项仍包含旧称呼，或截图出现裁切、布局变化、警告门禁变化，均判定失败。

### 自动化与真实环境边界

- 本轮结果见末尾“本轮结果（2026-12-26 文案统一）”。
- 真实系统输入法切换、TCC 权限、蓝牙遥控器、虚拟音频设备和第三方语音工具文字上屏仍未在本轮重新验收；本改动保持候选。

### 本轮结果（2026-12-26 文案统一）

- 自动化：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter 'OnboardingFlowTests|LocalizationTests|VoiceInputSettingsTests|AutomaticInputSourceSettingsTests|SettingsPageRegressionTests'` 318 项 / 6 suites 通过；完整 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain` 2021 项 / 138 suites 通过；`SKIP_SWIFT_PACKAGE_BUILD=1 ./scripts/test.sh` 50 项通过；`SAYALL_PRIVATE_PLATFORM_MODE=public CONFIGURATION=release ./scripts/build-app.sh` 通过。
- 静态检查：`git diff --check`、`scripts/check-repository-boundaries.sh`、`scripts/verify-localizations.sh`、`plutil -lint Resources/Info.plist` 与 `scripts/verify-repository-governance.sh origin/main` 通过。
- 截图：生产 `OnboardingScreenshotRenderer` 在 `1020 × 772` 生成 8 组九页 PNG（共 72 张，`2040 × 1600`），覆盖中英文浅色/深色默认态、中英文浅色显式关闭和当前来源不可识别状态；另由生产 `SettingsScreenshotRenderer` 生成中英文浅色参考图 2 张（`1067 × 760`，`2134 × 1520`）。索引 14 张，见 [`manifest.json`](../Screenshots/2026-12-26-onboarding-voice-input-label/manifest.json)。逐张检查确认目标行标签为“语音输入法 / Voice input source”，缺失目标底部提示和语音测试确认项同步使用“语音输入法”，四张卡片仍为 `380pt` 左对齐、页面无裁切，中文最终字号不小于 12pt；设置页参考图与上一构建逐字节一致。
- 真实设备与未覆盖边界：本轮未重新执行真实系统输入法切换、TCC 权限、蓝牙遥控器、虚拟音频和第三方文字上屏验收；文案与本地化一致性由自动化与离屏生产视图证明，完成前保持候选。

## 自动切换输入法首次默认同步（2026-12-26）

适用版本为包含本修改的 `main` 或对应候选；验证分支为 `fix/voice-input-auto-switch-default-20261225`，起点 `origin/main` 为 `d22daae91e410e1d5633e33536ce5fed27b5be72`。影响分类：流程、持久化与共享状态变化，不改变页面布局、卡片宽度或页头。未显式保存自动切换开关或目标字段时，自动切换默认开启，目标默认使用启动或进入页面时当前可选择的系统输入法；旧输入法选择继续优先；显式关闭、已保存目标和导入配置保持不变。Onboarding 语音工具页与正式「语音输入」设置页调用同一 `BridgeAppModel` / `AppSettings` 首次默认入口。

### 验证步骤

1. 使用全新偏好域（不保存自动切换开关或目标）进入 Onboarding 语音工具页。预期：自动切换开关默认开启，目标默认选中当前可选系统输入法，目标列表对应项勾选；底部提示和语音测试页门禁使用该目标；日志出现 `VOICE INPUT auto_switch_default phase=completed result=enabled source=current_input_source target_configured=true`，不包含输入源名称或 ID。
2. 在当前输入源无法识别或不可选择时进入页面。预期：自动切换开启但目标留空，工具选择页和语音测试页显示同一缺少目标警告并阻止继续；日志 `target_configured=false`，不猜测目标。
3. 关闭自动切换后退出并重新进入 Onboarding / 设置页并重启 App。预期：保持关闭和原目标，不自动重新开启；重新打开开关且目标为空时预填当前可选输入法。
4. 准备旧版本选择具体输入法的配置（无自动切换字段）和已保存自动切换开关/目标/导入配置。预期：旧输入法目标优先并保持；显式关闭、已保存目标、导入缺失字段写入的关闭状态不被默认逻辑覆盖；不再要求已完成引导或构建号升级。
5. 使用生产离屏入口在 `1020 × 772` 生成语音工具页在未保存默认态、显式关闭、缺少目标、目标不可用和 Vokie 选中态的中英文浅色/深色截图。预期：布局与 2026-12-25 的 `380pt` 基线一致，默认态开关开启并显示当前目标；显式关闭态仍显示锁定目标控件；无裁切、重叠或页面内部滚动，中文不小于 12pt。
6. 使用真实 RC003、虚拟麦克风和“语音输入工具”完成一次真实旅程：在未保存配置下进入向导确认默认开启和当前目标；完成真实语音与文字上屏，确认语音开始前切换到语音输入法并在结束后恢复；覆盖极速按下/释放、连续会话、异常中断和返回重跑关闭。

失败判定：未保存设置时仍默认关闭或目标不是当前可选输入法；显式关闭、已保存目标或导入配置被默认逻辑覆盖；重新进入或重启后再次自动开启；目标缺少或不可用时仍允许继续；Onboarding 与设置页默认结果不一致；日志包含输入法名称或 ID；布局回归、裁切或低于 12pt 中文，均判定失败。

### 自动化与真实环境边界

- 自动化、公开构建、静态检查与离屏截图结果见本节末尾「本轮结果」。
- 真实系统输入法切换、TCC 权限、蓝牙遥控器、虚拟音频设备、音频首尾完整性和第三方语音工具文字上屏仍必须在真实环境验收；完成前保持候选，不将截图或自动化写成真机通过。

### 本轮结果（2026-12-26）

- 构建与测试：`SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain` 通过；定向 `VoiceInputSettingsTests|AutomaticInputSourceSettingsTests|OnboardingFlowTests|SettingsPageRegressionTests` 300 项 / 4 个 suite 通过；完整 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain` 2020 项 / 138 个 suite 通过；`SKIP_SWIFT_PACKAGE_BUILD=1 ./scripts/test.sh` 50 项通过；`SAYALL_PRIVATE_PLATFORM_MODE=public CONFIGURATION=release ./scripts/build-app.sh` 通过。
- 静态检查：`git diff --check`、`scripts/check-repository-boundaries.sh`、`scripts/verify-localizations.sh`、`plutil -lint Resources/Info.plist` 与 `scripts/verify-repository-governance.sh origin/main` 通过。
- 截图：生产 `OnboardingScreenshotRenderer` 在 `1020 × 772` 生成 10 组九页 PNG（共 90 张，`2040 × 1600`），覆盖未保存默认态（中英文浅色/深色）、显式关闭（中英文浅色）、目标列表展开、当前来源无法识别的默认警告（中英文浅色，含语音测试页）与 Vokie 选中态。索引 11 张 `06-voice-tool.png` / `07-voice-test.png`，见 [`manifest.json`](../Screenshots/2026-12-26-voice-input-auto-switch-default/manifest.json)。逐张检查确认默认态开关开启且目标为当前输入法，显式关闭态保留锁定目标控件，缺少目标警告不裁切，四张卡片仍为 `380pt` 左对齐、页头未变，中文不小于 12pt；显式关闭的中文/英文浅色 `06-voice-tool.png` 与 2026-12-25 基线逐字节一致。
- 真实设备与未覆盖边界：本轮未执行真实 RC003、系统权限、真实系统输入法切换、虚拟音频和第三方文字上屏；共享默认与门禁仅由自动化、公开构建和离屏生产视图证明，完成前保持候选。

## 语音工具页列宽调整（2026-12-25）

适用版本为包含本修改的 `main` 或对应候选；验证分支为 `feat/onboarding-tool-column-width-20261219`，起点 `origin/main` 为 `64924ffc40301443c12c787906f3d0659259b119`。影响分类：局部布局变化。仅将语音输入工具选择页的卡片列宽由 `300pt` 调整为 `380pt`，保持左对齐和既有卡片间距；页头 `onboardingPageHeader` 保持原样，与其他 Onboarding 页面一致。页面顺序、文案、门禁、持久化、语音键生命周期、输入法切换和日志均不变。

### 验证步骤

1. 在 `1020 × 772` 使用生产离屏入口生成 `06-voice-tool.png`，覆盖 `zh-Hans` 与 `en` 的浅色、深色。预期：“语音输入工具”、自动切换输入法、Vokie 和已安装的 Typeless 四张卡片共用 `380pt` 左对齐列宽（Retina 2x 为 `760px`），左边缘与页头文字对齐；页头标题、说明的字号、位置和宽度不变，与其他页面一致；卡片无裁切、重叠或页面内部滚动，中文最终字号不小于 12pt。
2. 覆盖自动切换关闭、开启、缺少目标、目标不可用、展开目标列表和关闭“语音输入结束后恢复原输入法”状态。预期：自动切换卡片、警告和目标行都保持在同一 `380pt` 列宽内且左对齐；警告文字完整显示；目标列表仍以浮层覆盖下方卡片，不推动下方卡片和底部导航。
3. 覆盖选择 Vokie、选择 Typeless、全部识别工具未安装，以及支持两种手势的控制来源搭配 Vokie。预期：Vokie 不显示手势选择器。卡片和橙色“未检测到工具”警告都使用 `380pt` 左对齐列宽，不出现裁切或错位。
4. 与调整前的 `300pt` 基线截图对比。预期：除 `06-voice-tool.png` 外，其余页面保持原布局；页头区域和底部导航区域逐像素一致，其他页面不受本次列宽修改影响。

失败判定：页头宽度、位置或字号随列宽变化；卡片不是 `380pt`、未保持左对齐或四张卡片宽度不一致；其他 Onboarding 页面布局变化；任何状态出现文字裁切、重叠、内部滚动或中文小于 12pt；浅色或深色对比不一致；目标列表展开推动下方卡片或底部导航；真实开关、门禁、持久化或输入法切换逻辑被改变，均判定失败。

### 自动化与真实环境边界

- 自动化在 `OnboardingFlowTests` 中锁定 `OnboardingStyle.voiceToolColumnWidth == 380`，并断言共享页头 `onboardingPageHeader` 不引用该列宽；既有测试继续覆盖四张卡片、自动切换卡片、目标列表浮层、手势选项和页头接入。
- 生产离屏截图只证明 `1020 × 772` 静态布局、文案、浅色/深色外观和截图夹具中的合成输入法；不读取或修改本机系统输入法。真实窗口鼠标点击、Esc 收起、VoiceOver、TCC 权限、蓝牙遥控器、虚拟音频设备和第三方语音工具文字上屏仍须在真实环境验收。
- 本次不修改运行时行为、持久化或日志链路，脱敏日志边界保持不变。

### 本轮结果（2026-12-25）

- 构建与测试：`SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain` 通过；定向 `OnboardingFlowTests` 154 项 / 1 个 suite 通过；完整 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain` 2016 项 / 138 个 suite 通过；`SKIP_SWIFT_PACKAGE_BUILD=1 ./scripts/test.sh` 50 项通过。
- 静态检查：`git diff --check`、`scripts/check-repository-boundaries.sh`、`scripts/verify-localizations.sh`、`plutil -lint Resources/Info.plist` 和 `scripts/verify-repository-governance.sh origin/main` 通过。
- 截图：生产离屏入口在 `1020 × 772` 生成 4 组完整九页（36 张 PNG）和 29 组语音工具页状态（均为 `2040 × 1600` PNG）；共 33 张 `06-voice-tool.png` 证据记录在 [`manifest.json`](../Screenshots/2026-12-25-onboarding-tool-column-width/manifest.json)。逐张检查确认四张卡片与警告、手势区域均为 `380pt` 左对齐，无裁切、重叠、内部滚动或低于 12pt 的中文，浅色和深色对比一致；首张卡片像素边界为 `x=96..855`（`760px`，即 `380pt`），调整前为 `x=96..695`（`600px`，即 `300pt`）。页头与底部区域与调整前逐像素一致；除 `06-voice-tool.png` 外其余页面中 7 页逐像素一致，`04-remote.png` 的少量差异来自等待连接呼吸动画相位（同一版本重复渲染也出现同量差异），与本次修改无关。
- 真实设备与未覆盖边界：本轮未重新执行真实窗口鼠标/Esc、VoiceOver、系统输入法切换、TCC 权限、蓝牙遥控器、虚拟音频和第三方文字上屏验收；本改动为局部静态布局调整，保持候选，需在真实环境按上述步骤复验。

## 小米遥控器型号识别暂停恢复（2026-12-19）

适用版本为包含本修改的 `main` 或对应候选；起点 `origin/main` 为 `ef1a49f6ad76720cb6863cbce2b33e580446e760`。影响分类：恢复时机与 Onboarding 型号确认，不改变页面布局、文案或步骤顺序。

### 验证步骤

1. 准备未完成 Onboarding 的测试偏好域，选择小米 RC003（或 RC001）并进入遥控器步骤；让遥控器保持关机或远离，等待 3 次自动 `BLE CONNECTING` 超时并出现 `BLE RECOVERY_WINDOW ... result=paused attempts=3`。
2. 打开遥控器并按下系统已配对的普通键，等待日志出现 `HID CONNECTED` 与 `SETTINGS REMOTE_IDENTITY phase=completed result=linked reason=hid_fingerprint_match`、`BLE IDENTITY ... model=unknown`。确认此时仍出现 `BLE RECOVERY phase=skipped trigger=automatic reason=budget_paused source=bridge_start`。
3. 在“正在识别 小米蓝牙遥控器 2 Pro”页面再按普通键；也可以返回上一步再进入遥控器步骤。
4. 检查日志并观察页面：应出现 `ONBOARDING XIAOMI_IDENTITY recovery=requested reason=pending_model_identity`，随后出现 `BLE RECOVERY_WINDOW ... manual=true`、`BLE CONNECTING`、`BLE MODEL identified=rc003 modelNumber=RC003` 与 `BLE READY`；暂存按键应按所选型号结算，页面不再停留在“正在识别”。
5. 让遥控器在手动恢复窗口内仍不可达，确认只产生一次手动握手、失败后至少 5 秒内连续按键不重复发起；确认语音会话进行中不会触发该恢复。
6. 在已识别型号的正常设备上退出并重进遥控器步骤，确认不出现多余的 `ONBOARDING XIAOMI_IDENTITY recovery=requested` 或手动恢复窗口。

预期：未知型号档案绑定 BLE identifier 后，显式按键或重进步骤能触发一次 manual 有界重连并最终读取 DIS 型号；不重置自动失败历史、不循环重连、不改变已知型号设备行为。
失败：仍持续输出 `pending_model_identity` 且无 `ONBOARDING XIAOMI_IDENTITY`；触发后没有 `BLE CONNECTING` / `BLE MODEL`；连续按键绕过冷却并发多个恢复；语音会话被中断或已知型号设备触发恢复。

### 自动化与真实环境边界

- `OnboardingFlowTests` 覆盖 `OnboardingXiaomiIdentityRecoveryPolicy` 的型号、BLE identifier、连接状态、忙碌、冷却、语音会话与空型号分支，并通过源码接线断言检查三处 Onboarding 调用及 `connectBluetoothIdentifier(identifier, manual: true)`。
- 自动化只证明策略与接线；真实 CoreBluetooth 超时、系统 HID 与 BLE 连接顺序、RC001/RC003 首次配对、忽略设备后重配对和实际页面推进仍需现场验收。

### 本轮结果（2026-12-19）

- 自动化：定向 `OnboardingFlowTests` 154 项通过；公开模式完整 `swift test --disable-keychain` 1945 项 / 135 个 suite 通过；临时移除 pendingIdentity 恢复调用后接线用例 1 项断言失败，恢复后通过。
- 静态检查：`git diff --check`、`verify-repository-governance.sh origin/main`、`check-repository-boundaries.sh` 通过。
- 真实设备与未覆盖边界：上述自动化只验证策略与接线；真实 CoreBluetooth 握手超时、系统 HID 与 BLE 连接顺序、RC001 / RC003 首次配对、忽略设备后重配对及真实页面推进仍待现场验收。

## Onboarding 视觉样式统一与自动切换输入法卡片调整（2026-12-18）

> 列宽更新：2026-12-25 起四张工具卡片的列宽从 `300pt` 调整为 `380pt`（页头保持原样），现行列宽验证见本手册顶部「语音工具页列宽调整（2026-12-25）」；本节其余视觉样式、目标列表浮层和点击收起规则仍为现行。

适用版本为包含本修改的 `main` 或对应候选；验证分支为 `feat/onboarding-style-unification-20261218`。影响分类为共享布局、视觉样式与局部交互变化：九页 Onboarding 统一页面间距、卡片内边距/圆角、选中描边和左侧图标徽标；完成状态改为右侧绿色勾选，不再把左侧图标改成绿色；音频页和完成页只保留一张恢复卡；“语音输入工具”、自动切换输入法、Vokie 和已安装的 Typeless 四张卡片当时统一收窄至 `300pt` 列宽（2026-12-25 调整为 `380pt`），自动切换输入法卡片紧邻放在“语音输入工具”卡片下方，目标输入法列表改为无分割线的浮层，最多同屏显示 6 项，点击窗口内其他任意区域或按 Esc 收起；语音测试页音量标签显式跟随应用语言。步骤顺序、门禁、持久化、语音键生命周期、系统输入法切换实现和日志内容不变。

### 验证步骤

1. 在 `1020 × 772` 使用生产离屏入口生成中英文、浅色和深色完整九页流程。预期：页头标题与说明间距 `6pt`、主要区域 `14pt`、同组卡片 `10pt`、卡片内边距 `12pt`、卡片圆角 `12pt`、选中描边 `1.5pt`；左侧信息图标统一为 `32 × 32pt` 圆角方底（强调色前景与 `10%` 强调色底），警告/恢复卡为橙色，错误状态为红色；完成状态只在右侧显示绿色勾选；设备照片、步骤编号与紧凑进度格保持原有角色。中文最终字号不小于 12pt，九页均无裁切、重叠或页面内部滚动。
2. 进入语音工具页默认态。预期：“语音输入工具”、自动切换输入法、Vokie 和已安装的 Typeless 四张卡片左右边缘完全对齐，共用 `380pt` 列宽；自动切换输入法卡片紧贴“语音输入工具”卡片下方；Vokie 和已安装的 Typeless 位于其后；关闭状态目标行显示“开启后可选择 / Enable to choose”，不被截断。
3. 分别打开自动切换、制造缺少目标和目标不可用，检查工具选择页与语音测试页。预期：警告显示在同一张自动切换卡或语音测试配置卡内，样式与恢复警告一致；目标按钮在不可用时显示简短“不可用 / Unavailable”，不出现省略号截断；两页仍阻止继续。
4. 在开启状态点击目标行展开列表。预期：列表以浮层向下覆盖 Vokie/Typeless 等下方卡片，不使用行间分割线；最多同屏显示 6 项，第 7 项起在列表内部滚动；展开列表、关闭开关或警告叠加都不推动下方卡片和底部导航；选择某项后立即更新并收起；点击窗口内目标按钮和列表以外的任意区域（另一栏、页脚、空白处、其他卡片）或按 Esc 收起。
5. 选择 Vokie 或 Typeless。预期：自动切换卡片和展开列表消失；重新选择“语音输入工具”后卡片恢复且列表保持收起。
6. 进入无已选设备的音频页与语音测试页。预期：音频页只显示一张带“重新检查设备”“复制设置诊断”的橙色恢复卡，不再同时出现内容重复的中性摘要卡；设备已选且就绪时仍显示中性状态卡；语音测试页的恢复信息留在状态行内；完成页运行环境变化时只显示一张带“修复受影响项目”的恢复卡。
7. 检查语音测试页底部增益卡。预期：标题显示当前应用语言的“音量 / Volume”，不出现本地化键名；增益说明、滑块与百分比完整可见，不越过底部导航；与连接页仍使用同一个 `OutputVolumeSlider` 和同一份音量设置。
8. 在真实窗口用鼠标和键盘复验：展开列表后分别点击左栏空白、右栏、页脚、其他工具卡和窗口外区域，确认除目标按钮与列表内部外任意位置都能关闭列表；按 Esc 也能收起；点击整张卡片不同区域触发对应动作；回到真实自动切换旅程，确认本次仅改界面布局和展示文案，不改变系统输入法切换时机、音频尾音或恢复设置。

失败判定：任一页面使用不同卡片圆角/内边距或左侧图标颜色规则；完成态仍改变左侧图标颜色；四张工具卡片宽度不一致、仍拉满左栏或自动切换卡片不在“语音输入工具”正下方；目标列表仍有行间分割线、展开后推动下方卡片或底部导航、超过 6 项不滚动；英文短文案在 `380pt` 列宽下截断或警告状态裁切下方卡片；不可用目标仍省略号截断；同一页面同时出现重复摘要卡与恢复卡；语音测试页显示本地化键名、裁切增益卡或依赖页面内部滚动；中文小于 12pt；浅色/深色对比不一致；点击窗口内其他区域或按 Esc 无法收起列表；真实开关、门禁或输入法切换逻辑被改变，均判定失败。

### 自动化与真实环境边界

- 自动化覆盖视觉 token、页头与图标徽标接入、四张卡片共用 `380pt` 列宽、自动切换卡位置、无分割线目标列表、窗口级鼠标监听与 Esc 收起、音频/完成页恢复卡去重、语音测试音量标题本地化和既有输入法切换门禁。
- 生产离屏截图只证明 `1020 × 772` 静态布局、文案、浅色/深色外观和截图夹具中的 6 个合成输入法；不读取或修改本机系统输入法。真实窗口鼠标点击/Esc、VoiceOver、TCC 权限、蓝牙遥控器、虚拟音频设备和第三方语音工具文字上屏仍须在真实环境验收。
- 本轮不修改输入法切换、音频或语音键运行时日志链路；现有脱敏日志边界保持不变。

### 本轮结果（2026-12-18）

- 构建与测试：合并最新 `origin/main` `b073b8159997f42803402eb96bea863ce824ee77` 后，`SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain` 通过；定向 `OnboardingFlowTests`、`LocalizationTests` 167 项 / 3 个 suite 通过；完整 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain` 1936 项 / 135 个 suite 通过；`SKIP_SWIFT_PACKAGE_BUILD=1 ./scripts/test.sh` 50 项通过。合并前后语音工具、权限和音频截图 SHA-256 一致。
- 静态检查：`verify-repository-governance.sh`、`check-repository-boundaries.sh`、`verify-localizations.sh`、`plutil -lint`、`git diff --check` 通过。`verify-english-copy.py` 仍报告仓库既有 44 项问题，本次新增和修改的行不在其内。
- 截图：生产离屏入口在 `1020 × 772` 生成 72 张 PNG（`2040 × 1600`）：中英文、浅色/深色完整九页流程 36 张，Vokie 选中态 4 张，自动切换开启、缺少目标、目标不可用各 8 张（工具页与语音测试页），目标列表展开 4 张，展开且目标不可用 4 张。逐张检查四张工具/自动切换卡片均为 `300pt` 同宽、文字无截断、警告状态下下方卡片不被裁切、展开 6 个输入法时列表浮层覆盖下方卡片且无分割线；其他页面无裁切、无页面内部滚动。索引见 [`Screenshots/2026-12-18-onboarding-style-unification/manifest.json`](../Screenshots/2026-12-18-onboarding-style-unification/manifest.json)。
- 真实设备与未覆盖边界：本改动为公开构建 ad-hoc 离屏证据，真实窗口鼠标点击/Esc 交互、真实系统输入法切换、RC003 语音、受支持虚拟音频和第三方文字上屏尚未在本轮重新验收；真实窗口外部点击收起由 `NSEvent` 本地监听实现，仍需现场点击复验。沿用上一节待完成的实机验收步骤，本改动保持候选，不宣称真实用户体验已全部通过。

## 手机 App 下载页入口与关闭图标（2026-12-18）

适用分支为 `feat/android-download-qr-20261218`，起点 `origin/main` 为 `f8b45c3a7d25c2a1bc6d3225a7c52cdf32c063cf`。影响分类：局部 UI、文案和辅助功能变化。首次使用向导手机 App 页下载态显示一张统一的手机 App 下载二维码，编码 `https://sayall.app/mobile/`，下方“打开 SayAll iOS 和 Android 下载页”按钮打开同一页面；设置页移动端行在标题后显示可点击的“下载 iOS 或 Android App”胶囊入口并打开同一页面，不再显示 App Store、Google Play 或复制按钮；可关闭重跑时右上角改为圆形灰色关闭图标。中文界面文案不使用 `/` 斜杠连接词语，统一改用“和”或自然中文表达；全 App 不再出现“不支持语音输入”或“Android 当前支持按键与触控”等旧能力限制文案。连接二维码、会员门禁、权限、音频、持久化和 Onboarding 步骤不变；个人中心分享卡、微信小程序连接码、支付和社区二维码不变。

### 验证步骤

1. 在 `1020 × 772` 生成向导手机 App 页下载态完整九页，覆盖中文、英文、浅色和深色（`CONTROL_SOURCE=apple_companion`）。预期：下载态显示“iOS 和 Android 下载二维码”徽标、一张 `220 × 220` 白底黑码二维码和“打开 SayAll iOS 和 Android 下载页”按钮；二维码下方不显示重复的“此二维码仅用于下载…”说明，也不显示旧的 Android 能力受限文案；不显示 App Store 徽章或第二张下载二维码。等待连接态只显示“手机 App 连接二维码”，不显示下载页二维码。
2. 检查二维码载荷与打开按钮。预期：下载二维码只编码 `https://sayall.app/mobile/`，按钮打开同一地址；自动化校验 `AppLinks.mobileDownloadPage` 与 `MobileDownloadQRCode.payload()`，并实际解码生成图像。
3. 在 `1067 × 760` 生产最小窗口打开“连接与语音”，覆盖中英文、浅色和深色。预期：移动端第一行“无线麦 SayAll App”后显示可点击的“下载 iOS 或 Android App”胶囊入口，点击打开 `https://sayall.app/mobile/`；行内不显示“打开 App Store”“打开 Google Play”、复制按钮或复制下拉菜单；帮助文案不再写 Android 仅支持按键与触控；英文为 `Download iOS or Android App`，中文最终字号不小于 12pt，入口不截断、不挤压右侧状态和连接按钮。
4. 在 `03-permissions`、`05-audio`、`07-voice-test`、`08-controls` 等复用手机 App 右栏的页面检查下载态布局。预期：单张下载二维码、打开按钮和可见状态卡完整显示，无截断、重叠、内部滚动或小于 12pt 的中文；英文布局不截断；中文文案不含 `/` 斜杠或“不支持语音输入”。
5. 生成可关闭重跑状态截图（`REMOTE_MIC_ONBOARDING_SCREENSHOT_RERUN_FROM_MAIN=1`，中英文、浅色/深色）。预期：首次用户不显示关闭入口；重跑时右上角只显示圆形灰色关闭图标，不使用带文字和边框的按钮，不遮挡阶段导航、进度条或页面内容；点击后返回主页面并恢复进入前配置。
6. 使用 VoiceOver 逐个检查下载二维码、打开按钮、设置页下载入口和关闭图标。预期：下载二维码读出“iOS 和 Android 下载二维码”和仅用于下载、不能连接这台 Mac 的提示；打开按钮读出“打开 SayAll iOS 和 Android 下载页”；设置页入口读出“下载 iOS 或 Android App”并具备链接特征；关闭图标读出“关闭 / Close”；徽标不重复朗读。
7. 使用真实手机相机或扫码工具核对下载二维码。页面上线前记录 `https://sayall.app/mobile/` 的实际可访问性，不把尚未上线本身判定为失败；上线后复验扫码、打开按钮和设置页入口都进入该下载页，不触发连接。同时回归手机 App 连接二维码、会员门禁和 Onboarding 原步骤。

失败判定：下载态仍显示两张下载二维码、App Store 徽章、已删除的重复说明或旧 Android 能力限制文案；下载二维码未编码 `https://sayall.app/mobile/`、缺少打开按钮或按钮地址不一致；中文界面出现 `/` 斜杠或“不支持语音输入”；设置页仍显示 App Store、Google Play 或复制按钮，或下载入口地址错误；关闭入口仍为带文字按钮而不是圆形灰色图标；徽标/说明/VoiceOver 缺失或重复；布局截断或重叠；中文小于 12pt；或连接、会员和向导门禁回退，均不通过。

### 自动化与真实环境边界

- 自动化覆盖 URL 常量、`MobileDownloadQRCode` payload 与实际图像解码、共享中性组件、单一下载二维码和打开按钮接线、设置页下载入口及四按钮移除、双语文案、VoiceOver 标签、关闭图标样式与 Onboarding 回归。
- 离屏截图只证明静态布局和文案；`https://sayall.app/mobile/` 页面可用性、真实扫码跳转、Android 真机安装、VoiceOver 实际朗读、连接和动态邀请必须在真实环境中验收。

### 本轮结果

- 自动化：`swift test --disable-keychain` 完整运行通过 1936 项测试 / 135 个 suite；随后将手势学习步骤计数改为无斜杠本地化文案，并再次运行定向 `QRCodeStyleTests`、`OnboardingFlowTests`、`LocalizationTests`、`SettingsPageRegressionTests` 262 项 / 5 个 suite 与 `SettingsPageRegressionTests`、`RemoteButtonInteractionTests`、`LocalizationTests` 150 项 / 4 个 suite 通过。`LocalizationTests` 新增断言锁定全部简体中文文案不含 `/` 且不出现旧限制文案；`OnboardingFlowTests` 锁定统一下载二维码、已删除的重复说明与能力说明、更新后的 Android 语音支持文案和圆形灰色关闭图标；`QRCodeStyleTests` 实际解码 `MobileDownloadQRCode` 生成图像得到 `https://sayall.app/mobile/`。
- 构建与静态检查：私有平台 `2.24.0` 集成构建通过（Developer ID 本地测试，未公证，不是发布候选；`verify-app.sh` 通过）；`scripts/verify-localizations.sh`、`scripts/verify-repository-governance.sh`、`plutil -lint` 和 `git diff --check` 通过。
- 截图：使用生产离屏入口生成并检查 76 张 PNG。设置页连接 4 张（`1067 × 760`，PNG `2134 × 1520`，中文/英文 × 浅色/深色）显示“下载 iOS 或 Android App”胶囊入口，帮助文案不含 Android 仅支持按键与触控的旧说明，无截断或重叠；向导下载态 36 张（`2040 × 1600`，完整九页 × 中文/英文 × 浅色/深色）在手机页显示“iOS 和 Android 下载二维码”徽标、`220 × 220` 二维码和“打开 SayAll iOS 和 Android 下载页”按钮，不显示重复的仅下载说明、旧能力限制文案、App Store 徽章或第二张下载二维码；控制来源页显示“手机和 Apple Watch App”和更新后的语音支持说明；可关闭重跑 36 张（`2040 × 1600`）显示右上角圆形灰色关闭图标且无遮挡。截图保存在仓库外 `/Users/andy/SayAllEvidence/android-download-qr-20261218/evidence`，待 PR 附件归档。
- 未覆盖边界：`https://sayall.app/mobile/` 尚未上线，真实相机扫码跳转、Android 真机安装与真实语音输入、VoiceOver 实听、设置页链接真实打开和带私有邀请的连接态截图尚未验收；本轮不宣称真机或正式页面验收完成。

## 二维码中性身份样式（2026-12-18）

适用分支为 `feat/qr-code-styles-20261218`，起点 `origin/main` 为 `ec848c9dd40d88e82d927caa03df80197497b983`，已同步最新 `origin/main` `bd0fd0305fafd94fcde3947111bc4e2221a7834c`。影响分类：局部 UI、文案和辅助功能变化。设置页连接卡、向导手机 App 页和个人中心分享卡统一使用中性胶囊徽标、图标和简短说明；不改二维码内容、邀请格式、连接协议、会员门禁、权限、音频、持久化或 Onboarding 步骤。微信小程序连接码、支付二维码和社区二维码保持不变。

### 验证步骤

1. 在 `1067 × 760` 生产最小窗口打开“连接与语音”，展开手机 App 等待态，覆盖中文、英文、浅色和深色。使用 `REMOTE_MIC_SETTINGS_SCREENSHOT_PHONE_REMOTE_INVITATION=waiting` 与 `REMOTE_MIC_SETTINGS_SCREENSHOT_SECTION=connection` 生成生产视图截图。预期：二维码上方或文字列顶部显示中性胶囊徽标“手机 App 连接二维码”，标题为“用无线麦 SayAll App 连接这台 Mac”，说明写明仅用于连接这台 Mac、找不到时再扫描手机 App 连接二维码，短时有效并自动更新；`132 × 132` 二维码保持白底黑码和完整静区；没有截断、重叠或小于 12pt 的中文。
2. 在 `1020 × 772` 生成向导手机 App 页的下载态和等待态，覆盖中文、英文、浅色和深色。等待态设置 `REMOTE_MIC_ONBOARDING_SCREENSHOT_PHONE_REMOTE_INVITATION=waiting`。预期：下载态显示一张 `220 × 220` 的“iOS 和 Android 下载二维码”（编码 `https://sayall.app/mobile/`）和“打开 SayAll iOS 和 Android 下载页”按钮，不显示重复的下载说明或旧 Android 能力限制文案；等待态显示“手机 App 连接二维码”徽标、“用无线麦 SayAll App 扫码连接”、仅用于连接的说明和短时更新说明，二维码为 `220 × 220`。
3. 在个人中心展开“分享无线麦 SayAll App”并检查中文、英文、浅色和深色。使用 `REMOTE_MIC_SETTINGS_SCREENSHOT_SECTION=statistics` 与 `REMOTE_MIC_SETTINGS_SCREENSHOT_EXPAND_SHARE=1` 生成截图。预期：收起按钮为“显示官网分享二维码”；展开卡片显示“官网分享二维码”徽标、标题“扫码打开官网，或复制链接”和“此二维码仅用于打开官网，不能连接这台 Mac”；`144 × 144` 二维码、完整官网链接、`utm_source=mac_share` 和复制按钮保持原有行为；`1067 × 760` 真实最小窗口和 `800 × 650` 压力截图都完整可读。
4. 使用 VoiceOver 和键盘导航逐个检查三类二维码。预期：二维码读出“手机 App 连接二维码”“iOS 和 Android 下载二维码”“官网分享二维码”，并分别读出仅用于连接、下载、打开官网的提示；徽标不重复朗读，标题、说明和复制按钮仍可访问。
5. 对三种样式分别检查二维码本体。预期：二维码始终为黑码白底，静区未被徽标、边框或颜色覆盖；不使用整体颜色或用户主题色区分用途。
6. 使用真实手机相机或扫码工具核对三类二维码去向：手机 App 连接二维码进入当前动态邀请并可由 iOS 和 Android App 连接；下载页二维码只编码 `https://sayall.app/mobile/`，打开按钮使用同一地址（页面正式上线前记录可访问性，上线后复验下载页，不触发连接）；官网分享二维码只打开对应语言的官网链接并带 `utm_source=mac_share`。同时回归动态二维码刷新、取消等待、重新开启、iOS 和 Android 共用邀请、会员门禁和 Onboarding 原步骤。
7. 确认微信小程序连接码、会员支付二维码、抖音和小红书社区二维码没有因本次修改改变样式或行为。

失败判定：仍出现“下载码”“连接码”“官网分享码”“此码”等含糊简称；三类二维码没有独立图标与文字徽标，或通过整体颜色/主题色区分；二维码内容、链接、静区或白底被改动；徽标、说明或辅助功能标签缺失、重复朗读或被截断；中文小于 12pt；下载二维码与连接二维码仍能混淆用途；或连接、会员、向导门禁和既有二维码路径回退，均不通过。

### 自动化与真实环境边界

- 自动化覆盖共享组件、三类视图接线、中英文文案、辅助功能标签和截图夹具。
- 离屏截图只证明静态布局、文案和外观；真实手机扫码、系统相机跳转、下载页打开、官网跳转、VoiceOver 实际朗读和动态邀请连接必须在真实设备上验收。
- 本轮不改二维码 payload、连接逻辑或日志链路，因此不新增运行日志；失败时只记录 App 版本、语言、外观、窗口尺寸、页面和可见现象，不记录二维码原文、邀请 ID、令牌或 IP。

### 本轮结果（2026-12-18）

- 自动化：合并最新 `origin/main` 后执行 `swift test --disable-keychain`，1930 项测试 / 135 个 suite 通过；定向测试 `QRCodeStyleTests`、`OnboardingFlowTests`、`SettingsPageRegressionTests`、`LocalizationTests`、`AppSharingTests` 共 264 项 / 6 个 suite 通过。覆盖共享中性组件、三类视图接线、中英文明确文案、禁用含糊简称、VoiceOver 标签/提示和设置页等待连接截图夹具。
- 构建与静态检查：私有平台 `2.24.0` 集成构建通过（ad-hoc 本地证据，不是发布候选）；`verify-repository-governance.sh`、`check-repository-boundaries.sh`、`verify-localizations.sh`、`plutil -lint` 与 `git diff --check` 通过。
- 截图：在提交 `9c9492c77a7a4ef89e003e655eb1e3a3f42c01c3` 使用生产离屏入口生成并逐张检查 88 张 PNG。设置页 16 张：连接等待二维码 4 张（`1067 × 760`）、官网分享展开 4 张与折叠 4 张（`1067 × 760`）、官网分享 `800 × 650` 离屏压力 4 张；向导 72 张：下载态与等待连接态各 36 张（中英文、浅色/深色、九页完整流程）。设置页连接/分享与向导手机 App 右栏的徽标、标题、说明、官网链接、复制按钮、状态卡和页脚完整显示，无截断、重叠或小于 12pt 的中文；二维码保持黑码白底与静区。索引见 [`Screenshots/2026-12-18-qr-code-identity/manifest.json`](../Screenshots/2026-12-18-qr-code-identity/manifest.json)。`800 × 650` 仅用于离屏 harness 窄宽压力检查，不代表生产最小窗口验收。
- 真实设备与未覆盖边界：真实手机相机扫码、系统相机跳转、下载页打开、官网跳转、VoiceOver 实际朗读和动态邀请连接尚未在真实设备上验收；本改动保持候选，需按上述验证步骤 2 与 6 在现场补充。

## 语音输入工具选择与自动切换输入法（2026-12-18）

> 历史记录：本节对应 2026-12-18 分支当时的验证。自动切换“默认关闭”和仅在构建升级时启用当前目标的行为已由 2026-12-26 起共享首次默认开启取代，现行验证以顶部「自动切换输入法首次默认同步（2026-12-26）」为准。

适用版本为包含本修改的 `main` 或对应候选；验证分支为 `feat/onboarding-voice-input-tool-20261218`。影响分类为流程、能力门禁、持久化与共享布局变化：语音工具页改为紧凑纵向卡片，顺序为“语音输入工具”、Vokie、已安装的 Typeless；首次进入默认选中“语音输入工具”。选择“语音输入工具”时只支持按住/松开，并显示当前系统输入法及复用正式设置/运行时的自动切换输入法卡片；自动切换配置无效时同时阻止工具选择页和语音测试页继续。

### 验证步骤

1. 清空 Onboarding 状态或全新安装后进入语音工具页。预期：依次显示“语音输入工具”、Vokie、已安装的 Typeless；首次进入默认选中“语音输入工具”；未安装 Typeless 时不显示该卡片。旧版已移除的工具值或无法识别的保存值回退到“语音输入工具”；旧版曾选择具体输入法时，按 `Testing/VoiceInputSettings.md` 的升级迁移用例确认自动切换默认开启且目标为升级前选择的输入法；没有旧输入法记录的已完成老用户按同一手册确认构建升级首次启动时使用当前输入法为目标。
2. 已完成用户从设置页重新运行向导并进入语音工具页。预期：已有 Vokie 或 Typeless 正式选择保持不变；选择其他工具后点击右上角“关闭”，进入前的正式语音工具、自动切换开关、目标输入法和恢复原输入法设置全部恢复。
3. 在语音工具页分别选择“语音输入工具”、Vokie、Typeless。预期：三种工具均不显示手势选择按钮。新选 Vokie 只引导按住说话。选择“语音输入工具”时显示当前系统输入法、自动切换输入法卡片和“语音输入结束后恢复原输入法”选项；选择 Vokie/Typeless 时自动切换卡片消失。
4. 在“语音输入工具”下检查自动切换卡片。预期：默认关闭；关闭时目标行显示“开启后可选择”。打开开关且尚未设置目标时，如果当前输入法在可选项内，目标自动预填为当前输入法；点击目标行展开列表，选择后立即更新目标并收起列表；恢复原输入法默认勾选，可取消并恢复。
5. 分别制造缺少目标、目标当前不可用和运行时确认失败。预期：工具选择页卡片内和语音测试页配置卡显示同一条警告；即使步骤与勾选全部完成，“继续”仍不可用。重新选择可用目标或关闭自动切换后警告消失，继续门禁恢复。
6. 进入语音测试页检查确认项。预期：自动切换开启且配置有效时，第三条确认文案说明语音输入前会切换到目标输入法；配置无效时显示相同警告并阻止继续；切换工具、控制来源或解析后的手势后旧勾选失效。
7. 检查实现边界。预期：向导直接复用现有 `BridgeAppModel` 自动切换设置入口、`SystemInputSourceCatalog`、`OnboardingInputSourceSwitcher` 和既有自动切换运行时，不新增向导专用切换状态机；日志不记录输入法 ID、名称或用户输入。
8. 使用生产离屏入口在 `1020 × 772` 生成中英文、浅色/深色的完整九页流程，以及语音工具页的自动切换关闭、开启、展开列表、缺少目标、目标不可用和展开并带警告状态，另覆盖 Vokie 选中态。预期：所有页面完整显示，展开列表与警告叠加时仍不裁切底部导航、不依赖页面内部滚动；中文文字不小于 12pt；浅色/深色对比和视觉体系一致。
9. 使用真实 RC003、受支持虚拟音频设备和“语音输入工具”完成一次真实旅程：在设置中开启自动切换并选择另一系统输入法，完成真实语音和文字上屏，确认语音开始前切换到目标输入法、音频完整、结束后按设置恢复原输入法；再覆盖极速按下/释放、连续会话、异常中断和返回重跑关闭。真实录音与输入法切换证据必须与静态截图分开记录。

### 失败判定

工具顺序或默认选择错误；未安装 Typeless 仍显示；重跑关闭未恢复工具或自动切换设置；语音输入工具仍提供按一次手势；Vokie/Typeless 显示自动切换卡片；开启自动切换后未预填当前可选输入法；目标无效时任一页面仍允许继续或两页警告不同；向导自建输入法切换状态机或读取第三方输入法私有数据；离屏页面出现裁切、内部滚动、低于 12pt 中文或浅深色不一致；日志包含输入法 ID、名称、路径或用户内容，均判定失败。

### 真实环境与验证边界

流程自动化与生产离屏截图只证明状态机、设置复用、门禁和静态布局。真实系统输入法切换、TCC 权限、蓝牙遥控器、虚拟音频设备、音频首尾完整性和第三方语音工具文字上屏必须在签名候选包上实机验收；真实设备验收完成前，本改动只能作为候选，不能宣称完整用户体验已通过。

### 自动化与构建结果

- 公开模式 `SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain`：通过。
- 定向测试 `OnboardingFlowTests`、`OnboardingVoicePairingPlanTests`、`LocalizationTests`：177 项 / 4 个 suite 通过。
- 完整测试 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain`：1926 项 / 134 个 suite 通过。
- 项目自检 `SKIP_SWIFT_PACKAGE_BUILD=1 ./scripts/test.sh`：50 项通过；自检编译列表已纳入 `InputSourceCatalog.swift`，与新增 `OnboardingInputSourceSnapshot` 的类型依赖保持一致。
- `verify-repository-governance.sh`、`check-repository-boundaries.sh`、`verify-localizations.sh` 与 `git diff --check` 通过。`verify-english-copy.py` 报告 44 项仓库既有文案问题，均不在本次新增或修改的行。

### 截图与静态检查结果

- 生产离屏入口在 `1020 × 772` 生成 72 张 PNG（2040 × 1600）：中英文、浅色/深色完整九页流程 36 张，Vokie 选中态 4 张，自动切换开启、缺少目标、目标不可用状态各 8 张（工具选择页与语音测试页），目标列表展开 4 张，目标列表展开且目标不可用 4 张。逐张检查无裁切、无内部滚动，目标列表展开叠加警告时底部导航完整，中文最终字号不小于 12pt。索引见 [`Screenshots/2026-12-18-onboarding-voice-input-tool/manifest.json`](../Screenshots/2026-12-18-onboarding-voice-input-tool/manifest.json)。
- 截图使用合成输入法名称与 ID，只证明静态布局、警告和门禁文案；没有读取或修改本机系统输入法。

### 真实设备验收结果

- 尚未完成真实 RC003、受支持虚拟音频设备与第三方“语音输入工具”的系统输入法切换、音频首尾完整和文字上屏验收；本改动仍为候选，需在签名候选包上按验证步骤 9 执行。
## Android App 共享连接入口（2026-12-11，历史记录）

> 历史记录：本节描述的双平台商店按钮和双下载二维码已被 2026-12-18 的统一下载页入口取代，现行步骤见本手册顶部“手机 App 下载页入口与关闭图标（2026-12-18）”。

适用版本为包含本修改的 `main` 或对应候选；验证分支为 `feat/mobile-app-android-entry-20261211`。影响分类为局部 UI 与能力文案变化：设置页把 iOS 手机行合并为“无线麦 SayAll App”，增加 Android 入口和双平台复制操作；首次使用向导的手机 App 页增加 Android 下载入口与当前能力说明。步骤顺序、会员门禁、动态邀请格式、iOS/Watch 语音门禁和普通按键门禁不变。

### 验证步骤

1. 在 `1067 × 760` 生产最小窗口打开“连接与语音”，覆盖中文/英文、浅色/深色。预期：移动端仍为三行；第一行显示“无线麦 SayAll App”和 `iOS / Android` 标识；操作依次为“打开 App Store”、复制按钮、“打开 Google Play”、复制按钮，不出现复制下拉菜单。不得新增独立 Android 连接行。
2. 检查英文 `Open App Store` / `Open Google Play`、平台标识和帮助文案。预期：四个按钮完整显示，不截断、不重叠，不挤压右侧状态和连接按钮；中文最终字号不小于 12pt。
3. 分别打开两个商店入口并点击各自的复制按钮。预期：iOS 使用对应语言的 App Store 正式链接；设置页 Android 使用 `https://play.google.com/store/apps/details?id=app.sayall.android`，两个复制按钮分别复制对应商店链接。
4. 使用生产离屏入口在 `1020 × 772` 分别生成下载降级态和等待连接态，覆盖中文/英文、浅色/深色。等待连接态设置 `REMOTE_MIC_ONBOARDING_SCREENSHOT_PHONE_REMOTE_INVITATION=waiting` 注入一次性测试邀请。预期：下载降级态保留 App Store 静态二维码和徽章；等待连接态只显示唯一动态连接二维码；两种状态都必须保留 Android 下载按钮，能力说明写明“按键与触控，暂不支持语音输入”。
5. 检查会员门禁和动态二维码分支。预期：会员门禁先于二维码；用户开启手机连接后，iOS 与 Android 使用同一个 `PhoneRemoteInvitationQRCode.image(for:)` 动态邀请，不生成 Android 专用二维码；扫码说明同时提到 iOS 和 Android。
6. 覆盖下载降级、等待、已连接、会员阻断和连接恢复状态。预期：下载入口、二维码和状态卡均不使用内部测试术语；静态 App Store 二维码不被描述为连接二维码。
7. 使用真实 Android 真机执行 [AndroidAppConnection.md](AndroidAppConnection.md)：蒲公英安装、会员门禁、电脑页或扫码、首次批准、按键、触控、取消等待、断网重连和升级回归。
8. 回归 iOS/Apple Watch 的自动发现、扫码、语音、文字上屏和完成门禁；Android 只能证明按键与触控，不能代替语音证据。

失败判定：仍显示独立 Android 连接行；仍显示复制下拉菜单；任一链接或复制按钮缺失、复制到错误链接；英文按钮被截断；Android 被写成支持语音；向导出现第二个 Android 专用配对码；Android 证据可通过语音测试或完成页；或 iOS/Watch 原语音、二维码和会员门禁回退，均不通过。

验证范围：自动化覆盖正式 URL、设置页合并行与四个按钮、向导双下载二维码、唯一动态二维码路径、平台中立文案和 Android 能力说明。生产截图只证明静态布局与文案；真实 Android 安装、会员、扫码、批准、按键、触控、断网恢复和升级仍须真机验收。

本轮结果：`swift build --disable-keychain` 通过；`OnboardingFlowTests`、`SettingsPageRegressionTests`、`LocalizationTests` 共 237 项定向测试通过；最终完整 `swift test --disable-keychain` 1866 项 / 134 个 suite 通过。带固定私有 `2.22.3` 构件的集成构建通过，仅用于 UI 证据，使用 ad-hoc 签名，不代表发布候选。生产视图截图覆盖设置页 `1067 × 760` 和向导 `1020 × 772` 的中文/英文、浅色/深色：设置页 4 张 PNG 为 `2134 × 1520`，向导 40 张 PNG 为 `2040 × 1600`（36 张完整流程加 4 张等待动态二维码状态）；设置页第一行、两个下载按钮、复制菜单、动态二维码和 Android 下载入口均完整显示。完整 44 张证据的尺寸、SHA-256、附件 URL 和查看边界见 [`Screenshots/2026-12-11-mobile-app-android-entry/manifest.json`](../Screenshots/2026-12-11-mobile-app-android-entry/manifest.json)。等待态使用合成的短时邀请夹具，只证明静态布局；真实 Android 安装、会员权益、动态码扫码和共享连接现场验收仍待完成。

2026-12-18 同步最新主线后的复核：合并 `origin/main` `b5fc545acf0bbfcb41f2e882ee627ef3d3d39e97`（合并提交 `a222c4d1beab1641d12cb1d52be337232a84aeae`），保留主线新增的关闭按钮、语音输入和文案句号规则。Code review 发现设置页同时显示右侧“连接”按钮时，英文 `Copy Link` 菜单会被挤压成纯图标；已将下载/复制操作行移到状态与连接按钮下方，中英文 `1067 × 760` 复验完整显示。公开 `swift build --disable-keychain` 通过；完整 `swift test --disable-keychain` 1850 项 / 130 个 suite 通过；布局修复后定向 `OnboardingFlowTests`、`SettingsPageRegressionTests`、`LocalizationTests` 共 252 项通过。原 44 张截图仍来自功能实现 Commit `e839e5ea`，受影响页面的文案未变，设置页操作行位置按 review 修复调整；真实 Android 与 iOS/Watch 现场验收仍待完成。

## 连接页右栏去重、遥控器放大、配对动画与文案收紧（2026-11-20）

适用版本为包含本修改的 `main` 或对应候选；验证分支为 `codex/onboarding-remote-pairing-animation-ui-20261121`。影响分类为局部 UI 与文案变化：连接页右栏移除与左栏重复的连接检查面板；小米实体遥控器图在 `1020 × 772` 窗口内由 `190 × 285 pt` 放大到 `300 × 450 pt`，苹果遥控器图由 `1.8× / 190 × 360 pt` 放大到 `2.5× / 300 × 450 pt`；小米遥控器尚未连接时 Home 与 Menu 同步呼吸，苹果遥控器尚未连接时返回与音量加同步呼吸；连接页文案去掉末尾句号。步骤顺序、连接判定、普通按键门禁、音频、持久化和语音键生命周期均不变。

### 验证步骤

1. 使用生产离屏入口生成中文、英文、浅色和深色的 `04-remote.png`，分别覆盖 `xiaomi_remote` 与 `siri_remote`。预期：右栏底部不再出现“连接检查”面板，左栏状态卡仍然显示连接和按键结果。
2. 分别选择小米蓝牙遥控器 2 Pro 和小米蓝牙遥控器 2。预期：两者都显示唤醒和 Home + Menu 两步；2 Pro 的唤醒步骤为“长按 TV 键约 2 秒，直到遥控器底部白灯开始闪烁”，小米蓝牙遥控器 2 的唤醒步骤只保留“长按 TV 键约 2 秒”，不出现白灯提示。型号未知时同样使用不带白灯的短唤醒文案。
3. 检查右栏遥控器图。预期：小米和苹果遥控器都明显大于修改前，完整落在 `1020 × 772` 内容区内，不被裁切，底部留白不挤压左栏或底部导航。
4. 在未连接状态进入两种小米连接页。预期：Home 与 Menu 两颗键同时出现同相位高亮并持续呼吸；高亮中心与按键中心重合。RC001 与 RC003 都必须显示动画。
5. 在未连接状态进入苹果遥控器连接页。预期：返回与音量加两颗键同时出现同相位高亮并持续呼吸；高亮中心与按键中心重合，不得亮到音量减、TV 或播放键。
6. 开启“减弱动态效果”后重新进入连接页。预期：两组高亮都保留静态显示，不播放呼吸动画。
7. 连接所选遥控器并收到普通按键。预期：配对高亮停止，左栏状态卡继续按原门禁更新。
8. 检查连接页所有静态文案和状态说明。预期：末尾不加句号；内部句子标点保留。苹果遥控器第 5 步写“名称可能是一串序列号或‘蓝牙设备’”。
9. 在 `1020 × 772` 和更大的窗口尺寸分别检查两种遥控器。预期：遥控器图保持居中，高亮始终贴合按键；窗口放大或缩小时不得出现圆环漂移。
10. 依次进入权限、音频、语音测试和普通按键页。预期：这些页面的右栏检查面板不受本次修改影响。
11. 切换到 iPhone / Apple Watch 或 Web 远程控制方式并进入连接页。预期：右栏同样不再重复连接检查，二维码、会员入口和原有状态卡不被裁切。

失败判定：右栏仍显示“连接检查”或两项检查；小米蓝牙遥控器 2 仍显示白灯步骤，或它的唤醒步骤被整条删除；遥控器仍为旧尺寸、被裁切或挤压导航；动画只覆盖一颗键、位置偏移、窗口缩放后漂移或连接后仍继续播放；减弱动态效果下仍播放动画；连接页文案仍以句号结尾；其他页面的右栏面板被误删；iPhone / Web 连接页出现空白面板或布局跳动，均判定失败。

验证边界：离屏截图只能证明静态布局、文案和高亮位置。真实窗口中的动画流畅度、减弱动态效果、真实 RC001 / RC003 / Apple Remote 连接、普通按键观察以及 iPhone / Web 连接仍须现场验收。本轮公开构建不包含 iPhone / Web 控制来源，未生成这两条路径的截图；苹果遥控器截图使用本地私有源码包构建，公开构建不编译该分支。另发现苹果遥控器英文五步卡在默认 `1020 × 772` 下会把“打开蓝牙连接”推到滚动区底部并部分裁切；这是左栏既有布局，标签变长后仍需按离屏截图复验，本轮未修改布局。

### 本轮结果

- 公开构建 `swift build --disable-keychain`：通过。
- 设置 `SAYALL_SIRI_REMOTE_PACKAGE_PATH` 的苹果遥控器构建：通过。
- `swift test --disable-keychain --filter OnboardingFlowTests`：124 项通过，包含 RC001 / RC003 唤醒文案差异和连接页末尾句号检查。
- `swift test --disable-keychain --filter LocalizationTests`：10 项通过，四组去句号文案的中英文资源与测试期望一致。
- 生产离屏入口生成 RC003 四张、RC001 一张、苹果遥控器四张，另用临时 `1400 × 1000` 内容尺寸生成小米和苹果遥控器各一张缩放核对图；全部为 PNG，默认窗口图 `2040 × 1600`，缩放核对图 `2800 × 2056`。逐张查看确认右栏检查面板已移除、遥控器放大、高亮同相位且中心落在按键本体上，默认尺寸和大窗口下位置一致。
- RC003 四张按中文浅色、中文深色、英文浅色、英文深色顺序的 SHA-256 为 `96e7dec03d97c0bd6f3d6cc14b59039c1aabc89ff56e8c84c51e58d7da8945b1`、`5646fc3ca5758447f431012b1909dcc71bc7719707d477264a7a0f2e701ac7b9`、`9e688873a57893c054ba7c5b91b6efce0f02b91afdf98d144de87b18df2bc81d`、`4b8e30fc671971ae32326d189bc1e303247455becc58bacae27892abc54e9ae0`；RC001 核对图为 `c9c878b10863f55c57044850171d3cbba40f23501b692c93e14772835ebb7359`。
- 苹果遥控器四张按同一顺序的 SHA-256 为 `64abc5ac95173ac16d6bc083b6224843dc1903419c88234eb2d4fd7bd4f538bc`、`9ecf2a2227e53c76ff4def9b6c3e22ad55b3dd1ccbe7fec3ed6324a48c280046`、`5f6ccdedbc4f8e113055fed67efd097a7a42f24890f4938b5e6c8882fd90abb8`、`61223ecc0264a1277a316205024e5d82b88e885b49e8608866a7c51794c729a6`。
- 缩放核对图 SHA-256 为小米 `ecdc073df0526934a3a161a158b071de3e3bc65a019464c868151d7796f59bc8`、苹果 `0e29d86b7cdcb40cfae7cb7ffbb404ed7b24466dbe57bea10b89a5101cd090d1`。原始字节保存在仓库外目录 `/Users/andy/SayAllEvidence/onboarding-remote-pairing-animation-20261120/`，索引见 [`Screenshots/2026-11-20-onboarding-remote-pairing-animation/manifest.json`](../Screenshots/2026-11-20-onboarding-remote-pairing-animation/manifest.json)。
- 动画在连接成功后的停止、真实窗口流畅度、减弱动态效果、苹果遥控器英文五步卡的既有裁切、iPhone / Web 连接页布局和真实遥控器现场均未在本轮验证。

## 语音测试松键结束判定修复（2026-11-19）

适用版本为包含本修改的 `main` 或对应候选；验证分支为 `fix/onboarding-voice-test-end-20261119`。影响分类为 Onboarding 流程行为变化：`voiceTest` 松键后必须结束本次尝试并进入文字等待，不改变页面布局、文案或音频链路。

### 自动化与构建

- `./scripts/test.sh`：通过，`RESULT passed=50 failed=0`；新增的语音流策略断言通过，应用 `swift build --disable-keychain` 成功。
- `xcrun swift test --disable-keychain --filter OnboardingFlowTests`：本机仅安装 Command Line Tools，缺少完整 XCTest 和 Testing/Foundation cross-import overlay，未能运行；该用例由 CI 执行。
- `SAYALL_PRIVATE_PLATFORM_MODE=public ./scripts/build-app.sh`：通过（`Build complete! (163.34s)`，`SANITIZE RELEASE PATHS result=passed`，ad-hoc 签名）。
- CI：Public Swift tests and dual-architecture build、Apple Silicon、Intel Ventura、Repository governance 全部通过。运行：https://github.com/HD838A/remote-mic-app/actions/runs/44472820670
- 回归覆盖点：`isStreaming=false` 且来源已清空时仍执行 `endVoiceAttempt()`；开始语音仍要求来源被接受；未开始的松键事件不产生动作。

### 生产页面检查与截图

- 本修复不改变静态布局，但属于 Onboarding 流程行为变化。按门禁仍需覆盖 `voiceTest` 页面的完成流程截图（中英文、浅色/深色），并在 PR 附件或持久链接提供。
- 在截图和真机验收补齐前，PR 保持 Draft，不标记 Ready。

### 真实设备验收

- 使用小米 RC003 或 RC001、`MiRemoteV 2ch` 和语音输入工具完成一次真实语音测试。
- 预期：松键后侧边“语音键已按下并松开”完成，外部工具文字出现，页面允许进入 `controls`。
- 失败判定：日志仍显示 `ONBOARDING TRANSCRIPT_TARGET ... phase=recording`，或侧边第一项不完成，或应用不进入文字等待。
- 2026-11-19 实测（Build 176）：attempt 1 通过，`audio_received/scheduled/played=20400`，`focus_loss_count=0`，`transcript_wait_ms=728`；随后 `controls` 和 `complete` 通过，Onboarding 完成。该构建使用与 PR 相同行为修复的最小补丁；策略重构由 CI 覆盖。
- 2026-11-21 已合入 `main`（合并提交 `08e0dae5`）。独立 build 413 在 RC003 上复验通过，证据见该 Bug 记录。

### 验证边界

- 单元测试只证明状态转换策略；真实遥控器信号、语音输入工具上屏时机、权限变化和完整 Onboarding 旅程仍需真机验收。
- 模拟事件、单元测试和构建不能替代真实遥控器与第三方输入法的文字上屏证据。

## 小米 HID 先到的验证（2026-11-21）

在系统蓝牙完成配对后，先按确定或方向键，再等待 BLE 语音链路握手。选中的型号确认后，向导应能将已收集的普通按键计入当前遥控器，并继续到音频设置。同型号的另一只遥控器、无法确认身份的报告和语音键都不能代替这一枚按键。RC001 和 RC003 分别验证首次配对及重跑向导。档案登记、迁移和映射保留由公开自动化覆盖，真实配对和向导旅程待验收。

## 小米遥控器型号拆分与输入法指引更新（2026-11-18）

适用版本为包含本修改的 `main` 或对应候选；验证分支为 `codex/onboarding-remote-models-20261118`。影响分类为控制来源选择、能力门禁、共享布局和工具页右栏内容变化。

### 控制设备页

1. 使用同时包含小米和苹果遥控器支持的构建进入控制设备页。预期：实体遥控器顺序为小米蓝牙遥控器 2 Pro、小米蓝牙遥控器 2、苹果遥控器 Type-C、苹果遥控器 Lightning。
2. 公开构建（无苹果遥控器 Package）预期只显示前两张小米卡片。
3. 在 `1020 × 772` 窗口检查中文、英文、浅色和深色。预期：4 行卡片、“更多控制方式”和“继续”均在首屏可见，左栏不依赖内部滚动；型号名称保持单行；中文最终字号不小于 12pt。
4. 逐张点击 4 张卡片。预期：选中态、右栏真机图和连接页目标同步切换；不会因为另一只遥控器已连接而显示错误的已连接状态。
5. 未选择小米型号时“继续”不可用。选择任一小米型号或苹果型号后可以继续。

### RC003 已连接、选择 RC001

1. 先让 RC003 连接并完成至少一次普通按键。保持 RC003 在线。
2. 如果 RC001 已配对但未连接，在控制设备页选择“小米蓝牙遥控器 2”，进入连接页。
3. 预期：连接页显示“正在查找小米蓝牙遥控器 2”，右栏显示 RC001 真机图；App 对 RC001 档案发起定向连接，而不是把 RC003 的已连接状态当成 RC001。
4. 唤醒 RC001 并按普通键。预期：无需重启 App，RC001 连接并识别为小米蓝牙遥控器 2；普通按键只计入所选型号。
5. 反向执行：RC001 已连接时选择 RC003，预期相同。
6. 两只同时连接后切换卡片。预期：普通按键、语音和完成门禁只接受所选型号；按另一只的普通键或语音键不计数、不点亮成功状态，也不把选择切走。
7. 如果新遥控器的档案型号尚未识别，第一份普通按键可显示“正在识别遥控器型号”。预期：型号确认前不能通过；确认是所选型号后继续，确认是另一型号时要求重新唤醒正确遥控器。

### 语音与恢复

1. RC001 和 RC003 分别完成一次真实语音文字上屏。预期：首字、尾字完整，正常松键不丢尾音，语音键生命周期不变。
2. 覆盖极速按下/释放、连续两次会话、录音中断连并重连。预期：每次会话独立，异常中断有明确终态。
3. 按另一只已识别小米遥控器的语音键。预期：不进入当前语音会话、不触发输入法、不点亮成功状态，日志记录脱敏的型号不匹配原因。
4. 返回、退出续接、从关于页重跑。预期：型号选择保存和恢复正确，旧语音配置、音频设备和按键映射不被清除。

### 输入工具右栏

完成设置后，对照“连接 → 语音设备”和“按键 → 语音键”两处提示，检查语音快捷键和操作说明是否一致。

语音测试页选择其他语音工具时，核对长按 Fn、麦克风和输入法提示三项。第三项应说明可切换输入法、打开全局快捷键或开启全局唤起语音。切换工具后清除确认，Typeless 和 Vokie 不显示输入法提示。

1. 选择其他语音工具，确认只显示通用指引，不打开外部设置。
2. 确认第 1 步提示麦克风选择 SayAll，第 2 步提示将“按住说话”或“长按模式”的快捷键设为 Fn。
3. 第 4 步须同时显示微信 App 和飞书 App 的快捷键图，分别验证放大和关闭。
4. 中英文、浅色和深色下检查所有可见卡片等高，官网链接和未安装提示完整显示。其他语音工具卡片的推荐语须醒目。分别选择 Typeless 和其他语音工具，核对右侧图标与单行、多行文字的垂直中心一致。

### 截图入口

- 控制来源页：`REMOTE_MIC_ONBOARDING_SCREENSHOT_CONTROL_SOURCE=xiaomi_remote`，用 `REMOTE_MIC_ONBOARDING_SCREENSHOT_REMOTE_MODEL=rc001|rc003` 选择预置型号；新增 `REMOTE_MIC_ONBOARDING_SCREENSHOT_XIAOMI_MODEL=none` 可生成未选择型号的状态。
- 工具页：`REMOTE_MIC_ONBOARDING_SCREENSHOT_VOICE_TOOL=other`，`REMOTE_MIC_ONBOARDING_SCREENSHOT_GUIDE_STEP=1|3` 分别查看第 2 步和第 4 步。
- 语言和外观：`REMOTE_MIC_ONBOARDING_SCREENSHOT_LANGUAGE=zh-Hans|en`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_APPEARANCE=light|dark`。
- HID 独占提示：`REMOTE_MIC_ONBOARDING_SCREENSHOT_HID_BUSY=karabiner|other` 注入已连接的遥控器和对应占用文案，只影响截图进程。
- 检查 PNG 格式、尺寸和 SHA-256；截图字节保存在仓库外持久目录，仓库只保留索引。

### 失败判定

- 仍显示合并的“小米蓝牙遥控器 2 / 2 Pro”卡片。
- 4 张卡顺序错误，或 `1020 × 772` 首屏需要滚动才能看到“继续”。
- 选择 RC001 后仍以 RC003 的连接、按键或语音通过。
- RC003 已连接时无法发起 RC001 连接，或必须重启 App。
- 按错遥控器仍点亮连接、按键或语音成功状态。
- 语音键生命周期、首字、尾字、连续会话或异常恢复出现回退。

### 验证边界

自动化覆盖卡片顺序、型号持久化、控制来源门禁、事件归属纯策略、右栏分组资源和放大层状态。离屏截图只证明静态布局和文案；真实 RC001/RC003 连接、HID/ATVV 事件、第三方输入法文字上屏和飞书写字板设置仍须实机验收。

本轮结果（2026-11-18）：公开模式 `swift build --disable-keychain` 通过；`OnboardingFlowTests` 119 项、`LocalizationTests` 10 项通过；完整 `swift test --disable-keychain` 1522 项 / 112 个 suite 通过。生产离屏入口生成 17 张证据图（PNG，2040 × 1600），覆盖 RC001/RC003 选中态、公开 2 卡与完整 4 卡布局、连接页状态、语音输入工具/微信第 2 步和第 4 步微信 + 飞书分组，中文/英文/浅色/深色；逐张查看确认无文字裁切、无重叠、4 卡顺序正确、RC001 与 RC003 右栏真机图不同且与选中型号一致。索引见 [`Screenshots/2026-11-18-onboarding-remote-models/manifest.json`](../Screenshots/2026-11-18-onboarding-remote-models/manifest.json)，原始字节保存在仓库外持久目录，PR 附件待上传。真实 RC003 已连接时连接 RC001、双设备切换、按错遥控器拒绝和两型号语音文字上屏仍未在本轮完成，不能以静态截图替代。

## 欢迎页隐藏 AI 配置提示入口（2026-11-15）

适用版本为包含本修改的 `main` 或对应候选；验证分支为 `codex/hide-onboarding-ai-prompt-20261115`。本次只隐藏欢迎页底部的“让 AI 工具帮我配置”按钮，不改无屏配置命令、提示词生成逻辑、步骤顺序、完成门禁、持久化或语音链路。影响分类为局部 UI 变化。

1. 使用生产 `OnboardingView` 离屏入口分别生成中文、英文、浅色和深色的欢迎页。预期：`01-welcome.png` 底部只有“开始设置”主按钮，不显示“让 AI 工具帮我配置”、复制成功或复制失败文案，也不留下空白按钮位。
2. 在真实窗口进入欢迎页，按 Tab 检查可聚焦控件。预期：只能聚焦“开始设置”；不存在隐藏的 AI 配置按钮，焦点顺序和窗口几何不变。
3. 从欢迎页进入控制设备页，再返回欢迎页。预期：AI 配置入口仍不显示；返回、步骤进度和恢复位置保持原行为。
4. 运行 `swift test --disable-keychain --filter OnboardingFlowTests` 和生产离屏控件回归。预期：欢迎页可交互控件集合只有 `continue`；无屏配置命令、提示词生成和原有步骤门禁测试仍通过。

失败判定：欢迎页仍显示 AI 配置入口、出现空白按钮位、残留复制成功或失败提示、键盘焦点落到不可见控件，或步骤导航、门禁和持久化发生变化，均判定失败。

验证范围：自动化覆盖欢迎页可交互控件集合与既有配置门禁；离屏截图覆盖中英文、浅色和深色的欢迎页布局。真实窗口键盘操作和外部 AI 工具对提示词的实际完成能力仍须现场验收；本次隐藏入口不代表提示词质量已经通过验收。

本轮结果：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter OnboardingFlowTests` 通过 111 项测试，`swift build --disable-keychain` 构建通过。生产离屏入口生成中文浅色、中文深色、英文浅色和英文深色欢迎页，均为 PNG、2040 × 1600；逐张查看确认底部只保留右侧“开始设置”，没有 AI 配置入口、复制结果文案、空白按钮位、裁切或错位。四张图按中文浅色、中文深色、英文浅色、英文深色顺序的 SHA-256 分别为 `75f718f5518c0d1c7c2cb25eb80bbab492d16182aa22d086daa4ada4afe3116b`、`916df2367362ec5c029d7815547eadb3eeee9a24fc9789bbe2db095c10955ce8`、`93004a9c8e4797aad61ebfdcb1085aa8b50e830119a115f37bae47adef57ce1a` 和 `f7c19c58f4dd1c68b1d6d9adba18e0e51982c8b025f0464ca0be273c560c19a4`，原始文件保存在仓库外持久目录 `.screenshot-workdir/onboarding-hide-ai-prompt-20261115/`（位于本仓库父目录）。真实窗口 Tab 焦点、返回恢复和外部 AI 工具实际完成能力未在本轮验证；本次只证明入口已隐藏，不代表提示词质量通过验收。

## 附近连接等待的系统睡眠回归（2026-11-12）

适用版本为包含本修复的 `main` 或对应版本 / Build；当前真机记录为 build 352。影响分类为连接生命周期变化。自动化验证附近资源暂停/恢复，并运行现有引导流程回归。生产完成门槛保持原定义。

选择 iPhone / Apple Watch 来源，在等待连接时让 Mac 系统睡眠。唤醒后完成新的发现或扫码、授权、普通按键、真实收音、正常松键与文字上屏。再覆盖返回、退出续接、关于页重跑，以及睡眠恢复前取消等待。步骤、预期结果和失败判定见 [附近连接用例八](NearbyMobileWaitingCancellation.md#用例八空闲等待期间系统睡眠与恢复)。

本轮完整流程截图、真实权限、iPhone / Watch 及目标语音工具旅程待验收。自动化、构建和旧版本现场结果分别记录，不代替本轮真实结果。

2026-11-13 build 352：已有 iPhone 连接时空闲睡眠/唤醒自动重连、音量 +、唤醒后语音、连续三轮和 Watch 两次回归已通过；完整流程截图、整夜功耗和实际资源撤销仍待验收。

## RC003 语音键与手动输入（PR #909 历史记录）

2026-11-10 维护者要求撤回 PR #909。下列步骤和 build 314 结果属于撤回前的历史证据。当前实现恢复 F5 单一语音映射及原手动输入判定；撤回后的 Intel 语音、极速按放、连续会话和断连恢复须重新验收。

使用本 PR 的签名候选包。在原现场的 RC003 上断开并重连，清除本次对照用的临时 HID 映射，再进入首次使用语音测试。

1. 在语音输入工具与 SayAll 选择同一虚拟麦克风。进入语音测试后立即按放语音键，再录一段短句。预期：输入框没有字母 `i`，一次按放对应一次语音会话，首字和尾字完整。
2. 快速按放至少 10 次，录制至少 10 段短句，再快速连续说两句。录音中断开设备并重新连接。预期：按放及时，连续会话独立，重连后的第一段语音正常。按[语音键测试手册](VoiceKeyModes.md)回归普通 F5 和 Fn 点按模式。
3. 完成一段有真实音频但未产生转写的会话。分别使用普通键入、Cmd+V 和 Ctrl+Y 恢复先前用 Ctrl+K 剪下的文本。预期：这些操作均不能让测试通过。仅 Fn/Globe 键本身不会触发手动输入失败。
4. 返回、退出并续接，再从关于页重跑。预期：语音工具真实写入前不能继续，完成后可进入设置，旧配置保留。

失败判定：漏出 `i`、首次语音失败、按放迟滞、重复触发、缺首尾字、断连后卡住或手动文字通过门禁。复制诊断并记录按下至首个 PCM 和可观察首字的耗时、会话终态与中断样本数。诊断不包含按键内容或文字正文。

验证范围：自动化覆盖 Fn 例外、物理编辑判定和 HID 映射恢复。AppKit 最小实验覆盖 Ctrl+Y 确实插入文本。改后构建的真实权限、遥控器、音频和目标输入法结果须单独记录。

build 314 本机结果：Apple Silicon 用户实测报告无漏字母 `i`、重复触发或首尾字缺失。日志确认 11 段正常收尾且中断样本为 0。STREAM_START 到首个 PCM 为 11–181 毫秒。原生 Fn 路径的硬件按下时间在应用日志中仍为 unknown。录音中断开的终态、重连首句和 Intel 现场复验独立记录。

生产离屏入口已生成六种来源或代际、两种语言及两种外观的基础页面，共 216 张。已逐张查看四张 RC003 语音测试页，核对布局和状态卡。[截图索引](../Screenshots/2026-11-09-rc003-onboarding-voice-gate/manifest.json) 记录该批 PR 附件。

## 引导图支持点击放大（2026-11-03）

适用分支：`feat/onboarding-guide-image-zoom`。本次只改右栏引导图的查看方式与一处步骤标题，同时删除从未接线的 Vokie 配对摘要卡；不改变步骤判定门槛和语音链路。

2. 点击缩略图任意位置。预期：出现覆盖整窗的遮罩与放大的图片卡片，缩略图右上角的放大角标仍在原位，关闭按钮固定在卡片右上角。
3. 点击遮罩空白处。预期：放大层关闭，回到原页面，步骤选择、勾选状态和底部导航都不变。
4. 再次打开放大层，点击右上角关闭按钮或按 Esc。预期：同样关闭，不触发页面导航。
6. 浅色、深色外观各复验一次：遮罩、卡片底色、关闭按钮对比度与中文/英文说明文字都正常。

失败判定：缩略图点不动、放大层盖不住整窗、点遮罩或关闭按钮关不掉、关闭后页面状态被重置、竖版长图被裁切或反向压扁，均为失败。

验证范围：自动化覆盖「缩略图可点 → 放大层出现 → 关闭后消失」的状态迁移；实际鼠标点击与滚动仍须在真实窗口完成，离屏渲染只能证明版式。离屏入口为 `REMOTE_MIC_ONBOARDING_SCREENSHOT_GUIDE_ZOOM=<资源名>`（与 `Resources/Onboarding` 中的文件名一致，例如 `system-fn`），配合 `REMOTE_MIC_ONBOARDING_SCREENSHOT_GUIDE_STEP` 使用；该值只在截图构建中注入，不写入用户配置。

本轮结果：公开宿主全量 1201 项测试通过；`OnboardingFlowTests` 定向用例通过，含新增 `guideScreenshotOpensZoomOverlayAndCloses()`。中英文浅色、深色放大层各渲染 9 张离屏图并逐张查看 `06-voice-tool.png`，横版与竖版版式均无裁切，步骤 1 标题中英文都不换行溢出。删除的无调用视图与 `VokieDeepLink` 带走了 6 个文案键和 `vokieLaunchDoesNotClaimShortcutSynchronization()`，`sayall://launch` 回流解析与日志保持不变。真实鼠标点击、滚动和 Esc 关闭仍待签名候选包人工复验。

## 苹果遥控器音频授权恢复（2026-10-25）

适用分支：`codex/siri-authorization-recovery-20261025`。本次修改授权恢复入口及失败提示，不修改正常语音按下/释放、音频数据或完成门槛。

1. 使用包含苹果遥控器组件的签名安装包，准备真实遥控器、受支持虚拟音频设备和语音工具。
2. 在音频授权时取消，然后退出并重启 App。预期：不自动弹出授权窗口；语音测试页输入框旁立即显示授权待处理和“重新授权”。不必先按语音键，不必滚动找恢复卡。
3. 点击“重新授权”。预期：执行一次用户主动的音频准备，必要时显示系统授权。取消后恢复入口保留；再次点击可以重试。
4. 允许授权。预期：准备期间不能显示已收音或通过；准备成功后仍须录音并由语音工具写入文字，才能继续。
5. 模拟或复现零音频失败。预期：输入框旁显示“没有收到语音声音”和“重试语音音频”，不再显示“正在接收声音”。
6. 使用小米遥控器、已有授权的苹果遥控器及可用的手机来源回归。预期：不显示无关授权入口；首字、尾字、连续会话、返回与重启恢复保持原行为。

失败判定：恢复操作被隐藏、自动弹出授权、取消后失去重试入口、授权后假通过、无音频仍显示接收中，均为失败。

验证范围：自动化覆盖恢复状态、生产控件及门禁；截图覆盖本次新增状态的中英文、浅色与深色。实际系统授权、两代苹果遥控器及第三方文字上屏仍须由签名候选包完成，不能用离屏截图替代。日志收集沿用本手册入口；只记录状态、计数与原因码，不记录语音和文字内容。

本轮结果：公开宿主 1040 项全量测试、Siri 编译开关下的 120 项定向测试通过。私有 Siri Remote Package 的 105 项测试通过。四组生产离屏截图各 9 张，均为 PNG、2040 × 1600，并逐张查看授权待处理的语音测试页。四张页面证据保存在 [`Screenshots/onboarding-siri-authorization-recovery/`](../Screenshots/onboarding-siri-authorization-recovery/)。输入框旁保留“复制诊断”操作。现场重新选择苹果遥控器并授权后已有文字，可以继续；该结果证明现有准备接口可恢复，不是新候选包的真机验收。真实系统授权保存失败的底层原因、不同遥控器代际和第三方工具仍待签名候选包验收。

## 苹果遥控器语音测试组件缺失（2026-11-18）

适用范围：本机 Siri Remote helper / LaunchDaemon 未安装的升级、自定义安装或 PKG 未勾选组件环境；Installer 收据可以存在或不存在。

测试前准备：

1. 使用隔离测试机或虚拟机制造“App 已安装、Siri Remote 系统组件缺失”的状态，并分别覆盖 Installer 收据存在和不存在；不要手工删除用户机器的系统文件。
2. 准备真实 A2854 或 A2540 遥控器、受支持虚拟音频设备和语音工具。
3. 打开 `~/Library/Logs/RemoteMic/runtime.log`。

操作步骤：

1. 进入苹果遥控器语音测试页。预期：输入框旁显示“Siri Remote 组件未安装”和“安装组件”，不得显示“重新授权”。
2. 点击“安装组件”。预期：请求一次管理员授权；安装期间不能显示已收音或通过。
3. 在管理员授权窗口点击取消。预期：页面保留“安装组件”，不会自动重复弹窗，也不会误报为普通授权失败。
4. 再次点击“安装组件”并允许授权。预期：系统 helper 和 LaunchDaemon 安装完成；页面离开组件缺失状态，随后才按真实授权、音频和文字门禁判断结果。
5. 在已安装组件的环境重新进入语音测试页。预期：不再显示“安装组件”；授权待处理时仍显示“重新授权”。
6. 使用已安装组件的苹果遥控器完成一次真实语音文字测试，并回归小米遥控器、手机或网页来源。预期：这些来源不出现组件安装入口，首字、尾字、连续会话和返回恢复保持原行为。

失败判定：组件缺失仍显示“重新授权”、点击安装没有管理员授权、取消后入口消失、安装成功但仍显示组件缺失、未安装却显示已就绪、安装入口出现在非苹果遥控器来源，或真实语音文字未完成却被标记通过。

验证范围：自动化覆盖失败原因优先级、恢复控件和生产门禁；离屏截图只证明静态 UI。真实管理员授权、SMJobBless、LaunchDaemon 状态、两代遥控器和第三方文字上屏必须由签名候选包人工验收，不能用单元测试或截图替代。

日志重点核对：`APPLE REMOTE COMPONENT_INSTALL phase=requested action=install source=onboarding`、语音结果原因码 `voice.component_missing`，以及 `SIRI REMOTE COMPONENT state trigger=startup|status|onboarding_voice_test`。该状态行只包含 `build_supported`、`installer_receipt_present`、`helper_present`、`launch_daemon_present`、`component_installed`、`enabled`、`needs_user_action` 和 `audio_status`；用户复制的诊断摘要包含同一组脱敏字段。无需让用户执行 `test -x` 或检查系统路径，直接用上述日志字段判断组件是否安装。日志不得包含设备身份、用户内容、路径或凭据。

本轮结果：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter OnboardingFlowTests` 通过 114 项；增加 `SAYALL_SIRI_REMOTE_ENABLED` 编译开关后，`OnboardingFlowTests`、`SiriRemoteActivationTests`、`LocalizationTests` 与 `AppleRemoteComponentInstallationTests` 共 133 项通过。中英文浅色、深色各生成一组生产离屏截图，`07-voice-test.png` 均为 PNG、2040 × 1600；逐张查看确认显示“Siri Remote 组件未安装”和“安装组件”，没有“重新授权”，按钮、复制诊断与底部导航未裁切。四张截图的 SHA-256 分别为 `1db4c8c9cfe1b53342b7a3fb67441b771923bc5366af6017dea5dfc79f7621df`（中文浅色）、`fc3eaa6ec75d780c7178bf9bb38424690ca13fc93251997273f152bd88fa839f`（中文深色）、`1be21086673e4ed19e92d1fb7c9e0031c18a8182eb2ea5c0964ca2ab8fca43f7`（英文浅色）、`db13dedbcb49847d7e9b8ae57618fed02f5b53007aacc6ea1e20b20ed8b84b31`（英文深色），原始文件保存在仓库外 `/Users/andy/Develop/Src/AISrc/.screenshot-workdir/onboarding-siri-component-missing-20261118/`。真实管理员授权、SMJobBless 取消/允许、helper 安装完成和两代遥控器语音仍待签名候选包验收。

## `.sayall` 文件打开与首次 Onboarding

适用范围：用户首次安装 SayAll 后，从 Finder 双击键位方案 `.sayall` 文件。

1. 准备一个有效的 `.sayall` 文件，并确认 SayAll 尚未完成 Onboarding。
2. 双击文件。预期：SayAll 启动并显示 Onboarding；文件请求不会立即写入配置。
3. 完成 Onboarding。预期：向导结束后自动进入“键位方案”页面的导入预览，并显示该文件的内容。
4. 取消导入。预期：方案不写入，用户回到“键位方案”页面。
5. 确认导入。预期：方案写入当前配置，并显示导入结果。
6. 在 SayAll 已运行且 Onboarding 已完成时再次双击文件。预期：直接进入“键位方案”页面的导入预览。
7. 先切到“连接”或“设置”，再双击文件。预期：进入“键位方案”并显示预览。
8. 取消后再次双击同一文件。预期：重新显示预览，取消操作不写入配置。
9. 打开现有 `sayall://launch` 回流。预期：保持原回流行为，不触发文件导入。

请求仅在本次 App 进程内暂存。退出 App 后，应再次双击文件。同次打开多个文件时只处理首个 `.sayall`；向导期间再次打开文件时以最新请求为准。

失败判定：Finder 不能把 `.sayall` 交给 SayAll、Onboarding 完成后文件请求丢失、未完成 Onboarding 时绕过向导写入配置、取消后仍写入方案，或重复打开造成重复导入，均判定失败。

自动化可以验证文件类型声明、请求暂存和清理。真实 Finder 双击、首次安装 Onboarding、导入预览和保存仍需在签名安装包上完成。

2026-10-19 审查修正：生产 `SettingsView` 挂载测试已复现旧版漏读请求；修正后覆盖挂载前请求、挂载后请求和同文件重试。文件先切到“键位方案”，再由该页面挂载后的任务提交；不改变现有导入预览、取消、保存和会员校验。构建和自动化不代表真实安装验收。

本轮公开完整测试 902 项、私有完整测试 910 项通过。最终定向测试公开和私有各 5 项通过，另覆盖未完成向导时保留请求，以及拒绝非文件 URL 和其他后缀。市场校验、Apple Silicon Release 构建和 `verify-app.sh` 通过。生产交互入口使用隔离数据，实际查看全部绑定并取消，列表仍只有默认方案。中文浅色截图为 [导入预览](../Screenshots/design-drafts/sayall-file-import/import-preview-macos-zh-light.jpg)，JPEG、2040 × 1544，SHA-256 为 `fc89e381433628332c618ac932c2939d23ec4a1e2211bd2d2588a600630c76e8`。缺少深色和完整向导截图，以及签名安装、真实完整向导、确认保存、重启重读和会员状态验收；PR 保持 Draft。详见 [审查记录](../Bugs/2026-10-19-sayall-file-import.html)。

## 2026-10-24 苹果遥控器配对步骤补全为五步

适用分支：`codex/siri-pairing-steps`。只改连接页（`04-remote`）左栏那张「首次连接苹果遥控器」步骤卡的文案与渲染方式，不改连接判定、蓝牙发现、遥控器动作或任何门禁。

### 原文案漏掉的两个必做动作

旧文案只有三步：开蓝牙 → 按住返回 + 音量加 → 名称可能不是「苹果遥控器」。它把两个最常见的失败原因整个跳过了：

1. **遥控器会自己连回原来的 Apple TV。** 用户拿起来按配对组合，遥控器优先连回电视，Mac 这一侧永远看不到它。
2. **它以前连过别的 Mac，蓝牙列表里还留着那条记录。** 遥控器只会认一个「家」：它以前跟哪台 Mac 配过，就往那台连；换到这台 Mac，按配对组合也不会重新出现。必须先去**那台** Mac 的蓝牙设置里把它移除，这台 Mac 上有旧记录也要一起删。

所以卡片从三步扩到五步，两步都是「先排掉干扰，再配对」：

1. 先关掉它原来配对的 Apple TV，否则遥控器会自动连回去。
2. 打开 Mac 的「系统设置 → 蓝牙」。
3. 如果它以前连过别的 Mac，先到那台 Mac 的蓝牙设置里把它移除；这台 Mac 上有旧记录也要一起删——这一步必须做。
4. 按住 TV 键和音量减键约 5 秒，重置遥控器。
5. 按住返回键和音量加键约 5 秒，等它出现在列表里再连接。名称可能是一串序列号，不要只看名字。

### 相对用户口述步骤的两处调整

- **「打开系统设置 → 蓝牙」从第 4 步提到第 2 步。** 用户口述的顺序是「先忽略旧设备（第 2 步）→ 重置（第 3 步）→ 打开蓝牙连接（第 4 步）」，但第 2 步说的「在 Mac 蓝牙设置中忽略旧设备」本来就要求先打开这个页面，第 4 步再「打开」一次是重复动作。合并后五个动作一个不少，顺序变成「关电视 → 开蓝牙 → 移除旧设备 → 重置 → 进配对」。
- **「忽略」改成「移除」。** macOS 蓝牙设置里对已配对设备没有「忽略」这个按钮，实际菜单项是「移除」（iOS 才叫「忽略此设备」）。文案跟着系统叫法写，用户才不会在界面上找一个不存在的词。
- **第 3 步写的是「别的 Mac」，不是「这台 Mac」。** 遥控器以前配对的是哪台 Mac，就会往哪台连——用户手上这台可能是全新的，也可能有旧记录，所以两处都要处理：先去那台 Mac 上移除，本机上有的旧记录也一起删。

### 页面说明同步去计数

`onboarding.remote.detail` 原来写「首次连接请先完成下面两步」。小米遥控器确实是两步，但这一页面对苹果遥控器时是五步，同一句话会自相矛盾。改成「首次连接请先按下面的步骤配对」——不写数量，步数由 `physicalRemotePairingGuide.steps` 决定。英文原本就没有写数量，不需要改。

### 结构改动

步骤从「三个固定字段（`firstStep` / `secondStep` / `thirdStep: String?`）」改成 `PhysicalRemotePairingGuide { title, steps: [String] }`，视图用 `ForEach(Array(steps.enumerated()))` 渲染 `1.circle.fill` … `N.circle.fill`。原来的三元组写死了最多三步，加第四步就得改视图；数组版本小米两步、Chromecast 两步、苹果遥控器五步共用同一段渲染代码。

旧键 `onboarding.remote.siri_pairing.first` / `.second` / `.third` 删除，换成 `.step1` … `.step5`，中英同步。

### 自动化与构建

- `swift build --disable-keychain --disable-sandbox` 公开构建通过。
- `swift test --disable-keychain --disable-sandbox --filter OnboardingFlowTests`：93 项通过。新增 `siriPairingGuideLandsEveryStepInBothLanguages()`：断言五步、逐个核对中英两份 strings 都有对应键（防止界面直接吐出键名）、断言三个旧键已删除、断言文案里保留「这一步必须做」和「名称可能是一串序列号」、并反向锁定说明句不再出现「下面两步」。`controlSourcePresentationUsesSourceSpecificPairingAndButtons()` 改为比对 `steps` 数组。

### 离屏渲染证据

苹果遥控器来源在公开构建里不参与编译（`OnboardingFlow.swift` 的 `#if SAYALL_SIRI_REMOTE_ENABLED`），所以这几张图用 `-Xswiftc -DSAYALL_SIRI_REMOTE_ENABLED` + `_SIRI_REMOTE_INSTALLED=1` + `_CONTROL_SOURCE=siri_remote` 构建渲染；**这只是构建配置差异，仓库代码没有为此改动**。三张图（中文浅色 / 中文深色 / 英文浅色，`04-remote.png`，2040 × 1600）逐张看过：五步完整、没有被裁切，下方两张状态卡、「打开蓝牙连接」和「继续」都在首屏内。图已随分支提交到 [Screenshots/onboarding-siri-pairing-steps/](../Screenshots/onboarding-siri-pairing-steps/)，`manifest.json` 记录 SHA-256、字节数与尺寸。

英文这版比中文长，第一次渲染时把「Open Bluetooth Connection」按钮顶出了可视区（左栏是 `ScrollView`，不算丢内容，但首屏看不全）。压缩英文措辞与页面说明（每步控制在两行内）之后重新渲染，现已完整落在 1020 × 772 内。中文版一直放得下。

### 生产页面检查

1. 完整构建选苹果遥控器进入连接页，确认卡片是五行，序号 1–5 连续，没有断号。
2. 确认说明句不再出现「两步/三项」这类数量。
3. 逐行核对：关 Apple TV、开蓝牙、移除旧设备（含「这一步必须做」）、TV + 音量减重置、返回 + 音量加配对（含「名称可能是一串序列号」）。
4. 切英文，确认五步都换行整齐、没有单词被截断，底部「Continue」完整可见。
5. 切深色，确认卡片底色与文字对比度正常。
6. 切到小米 / Chromecast 遥控器来源，确认那两条路径仍是两步，没有因为改成数组而多渲染空行。

### 失败判定与边界

- 卡片只剩三步、或仍写「下面两步」，判定失败（原来的问题被改回去了）。
- 五步里少了「移除旧设备」或少了「关闭原配对的 Apple TV」，判定失败（两处都是实测必做项）。
- 步骤序号断号、跳号，或第四、第五步没有圆形序号，判定失败。
- 首屏看不到「继续」，或状态卡被裁掉需要滚动才能看全，判定失败。
- 截图只证明静态文案与版式，不能代替真机配对：真实遥控器连回 Apple TV、旧配对记录残留、蓝牙列表里显示序列号这三种情况都仍需实机验收。

## 2026-10-24 引导页权限轮询降频回归

适用分支：`codex/onboarding-permission-poll-interval-20261024`。本次把引导页的周期权限查询从 1 Hz 降到 2 s，并且只在 App 处于前台时查询；不改变权限项、门禁判定、页面顺序、连接、音频、持久化和遥控器动作语义。

变更分类：权限刷新时机变化。权限的判定逻辑与门禁规则都没有变，改的只是「多久查一次」和「App 在后台时查不查」，因此按权限行为变化验证，覆盖首次进入、退出续接和关于页重跑三条路径。

周期刷新退到后台：App 在后台时不再做周期权限查询，用户从系统设置改完权限回到 App 时 `NSApplication.didBecomeActiveNotification` 会立即触发一次刷新，权限状态不会漏。离屏截图渲染没有前台会话，由宿主显式开启周期刷新，渲染结果与生产一致。

### 自动化与构建

- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build --build-tests --disable-keychain --disable-sandbox`：构建通过。
- 定向 `swift test --disable-keychain --disable-sandbox --filter OnboardingFlowTests`：78 项通过，其中 2 项为本次新增的轮询间隔与后台跳过断言。
- 修复前对照：新用例在旧实现（1 Hz、无后台判定）下失败 5 条断言，恢复修复后全部通过。
- 全量 `swift test --disable-keychain --disable-sandbox`：950 项 / 74 个套件，949 项通过，1 项失败。失败项为 `releaseControlPlaneFixtureHasExecutableRegressionCoverage()`，报错 `Missing required command: rg`——本机未安装 ripgrep 的环境缺件。该用例断言 `scripts/` 下发布控制面的可执行回归覆盖，本次改动的文件清单不含 `scripts/`，与本次改动零重叠，属于环境缺件而非回归。

### 生产页面检查

1. 进入权限页。预期：界面持续可交互，权限项显示真实状态。
2. 停留在权限页约 5 秒。预期：权限状态保持刷新，不会因为间隔变长而出现停滞。
3. 切到系统设置改一项权限，再切回 SayAll。预期：回到前台的瞬间权限状态立刻更新，不必等满一个轮询周期。
4. 切到其他 App 停留一分钟，再切回 SayAll。预期：权限状态与切走之前一致；App 在后台期间不做周期查询是预期行为。
5. 退出并续接，再从关于页重跑。预期：步骤与配置符合产品规范，旧配置保留。

### 失败判定与边界

- 回到前台后权限状态没有立即更新、停留页面时权限状态不再刷新、缺失权限被放行，均判定失败。
- 退出续接丢配置、关于页重跑步数不对，均判定失败。
- 轮询间隔从 1 s 变成 2 s 后，用户可见的权限状态感知延迟上限相应变大；引导页已经订阅 `didBecomeActiveNotification`，实际场景的感知延迟不受影响。
- 本轮未做真实系统权限撤销/恢复与完整续接旅程的真机验收。离屏截图与自动化不能替代这些验收。

### 截图证据

离屏入口：`REMOTE_MIC_ONBOARDING_SCREENSHOT_DIR`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_LANGUAGE=zh-Hans|en`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_APPEARANCE=light|dark`，来源为 `Sources/RemoteMic/OnboardingScreenshotRenderer.swift` 的生产 `OnboardingView`。生产 `pages(for:)` 输出 9 页；中英文 × 浅色/深色共 4 组，合计 36 张 PNG，均为 2040 × 1600（Retina 2x）。

本分支渲染结果与 `origin/main` 基线**逐字节一致**（9/9 页，差异 0 张），证明本次改动不影响引导页任何页面的渲染。渲染机的裸调试可执行文件没有 app bundle identifier，系统无法为它解析蓝牙授权，因此权限页的蓝牙行显示为未授权；这是渲染环境的状态，不是渲染缺陷。

## 2026-10-24 权限查询线程与 event tap 挂载回归

适用分支：`codex/fix-event-tap-main-thread-20261024`（PR #731，Draft）。本次把引导页的权限查询与两条 1 Hz 权限轮询的判定从主线程迁到后台串行队列，并把 event tap 的 Mach port source 挂到专用 RunLoop；不改变权限项、门禁判定、页面顺序、连接、音频、持久化和遥控器动作语义。

变更分类：权限行为变化。权限的「来源」变了——引导页构造期不再同步查询，而是等后台快照回填；快照返回前权限门禁保持关闭，缺失权限仍阻止继续，流程、步数与产物不变。因此按权限行为变化验证，覆盖首次进入、退出续接和关于页重跑三条路径。

### 自动化与构建

- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build --build-tests --disable-keychain --disable-sandbox`：构建通过（`Build complete!`）。
- 定向 `swift test --disable-keychain --disable-sandbox --filter 'HIDPermissionPollTests|PermissionStatusProbeTests|AppleSiriRemoteAdapterTests|HIDPermissionRevocationTests|EventTapPortTests'`：23 项 / 4 套件全部通过。
- 全量 `swift test --disable-keychain --disable-sandbox`：959 项 / 76 套件，958 项通过，1 项失败。失败项为 `releaseControlPlaneFixtureHasExecutableRegressionCoverage()`，报错 `Missing required command: rg`——本机未安装 ripgrep 的环境缺件。该用例断言 `scripts/` 下发布控制面的可执行回归覆盖，本次改动的文件清单不含 `scripts/`，与本次改动零重叠，属于环境缺件而非回归。

### 生产页面检查

1. 进入权限页。预期：界面持续可交互，不因权限查询卡住；后台快照返回后三项权限显示真实状态。
2. 在快照返回前尝试继续。预期：权限门禁仍关闭，缺失权限阻止继续——不得因为「尚未拿到快照」而放行。
3. 撤销并恢复蓝牙、输入监控和辅助功能权限。预期：撤销后门禁关闭；恢复后重新检查可以放行。
4. 退出并续接，再从关于页重跑。预期：步骤、步数与产物符合产品规范，旧配置保留。
5. 连接真实遥控器，快速按下和释放语音键，再连续录音。预期：按放及时，首字和尾字完整，第三方语音工具正常显示文字。

### 失败判定与边界

- 权限快照未返回就放行、快照返回后状态不更新、引导页构造期卡顿，均判定失败。
- 真实系统输入出现停顿（鼠标能动但键盘与点击不响应），判定失败——这是本次修复的原始问题。
- 遥控器按键延迟、首尾字丢失、连续录音截断，均判定失败。
- 退出续接丢配置、关于页重跑步数不对，均判定失败。
- 本轮未做真实权限撤销/恢复验收、完整续接旅程、真机遥控器长跑与文字上屏验收。离屏截图与自动化不能替代这些验收，PR 保持 Draft。
- 按键路径上的同步权限判定本次不改：遥控器每次按键仍会在主线程触发两次同步 TCC 查询，详见 [Bug 记录](../Bugs/2026-10-24-event-tap-blocks-system-input.md)。该项涉及「撤销后立即拒绝执行动作」的权限语义，另立工作项。

### 截图证据

离屏入口：`REMOTE_MIC_ONBOARDING_SCREENSHOT_DIR`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_LANGUAGE=zh-Hans|en`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_APPEARANCE=light|dark`，来源为 `Sources/RemoteMic/OnboardingScreenshotRenderer.swift` 的生产 `OnboardingView`。生产 `pages(for:)` 输出 9 页：欢迎、控制来源、权限、遥控器、音频、语音工具、语音测试、按键设置、完成；中英文 × 浅色/深色共 4 组，合计 36 张 PNG，均为 2040 × 1600（Retina 2x）。

原图与 SHA-256 清单位于本地持久目录 `/path/to/user-home/.codex/worktrees/3d70/pr731-evidence/`，不随源码提交。证据在提交 `3ef42676` 上重新生成；其后的 `d0ad9999` 与 `a2701bdf` 只改文档与测试代码，未触及截图内容。

渲染机的裸调试可执行文件没有 app bundle identifier，系统无法为它解析蓝牙授权，因此权限页的蓝牙行显示为未授权、页面据此禁用「继续」；带 bundle id 的正式安装包不受此限制。本轮不证明正式包的蓝牙行状态。

## 2026-10-24 连接页去掉重复下载入口、权限勾选项改统一样式、App 统一叫 iOS App

适用分支：`codex/onboarding-membership-sheet`。三处都只动呈现与文案，不改 `OnboardingFlowPolicy`、不改权限判定、不改连接链路。

1. **「连接 iPhone 或 Apple Watch」页删掉左栏的下载按钮。** 原来标题下面紧跟一个 `onboardingLink(id: "iphone.install")` 按钮「从 App Store 安装无线麦 SayAll」，而同一屏右栏已经是同一件事的入口（App Store 下载二维码 + 官方徽章）。左栏再去掉一层，正文下面直接接「等待 iPhone 或 Apple Watch」状态卡。文案键 `onboarding.apple_companion.install` 中英同步删除，不留死键；`remotePageDoesNotRepeatTheAppStoreInstallLink()` 反向锁定：`iPhoneRemoteContent` 段落里不得再出现 `onboardingLink` 或 `iOSAppStore`。
2. **权限页第 4 项的状态标记改成和其余三项一样的圆形。** 原来是自绘的 20pt 圆角方框，和上面三个 19pt 圆勾并排时会被读成两类不同控件。现在统一用 `checkmark.circle.fill` / `circle`，19pt，绿色 / `secondary`。整行的强调底色、描边和「整行可点」都不变。`iphoneAppPermissionRowUsesTheSameStatusMarkAsOtherPermissions()` 锁定形状与尺寸，并禁止 `checkboxMark` 这个自绘函数再长回来。
3. **同一个 App 统一叫 iOS App。** 文案里既有「iPhone App」又有「iOS App」，iPhone 只是它运行的其中一台设备，写死设备名会把 iPad 用户挡在门外。

### 文案改动（中英同步，逐条）

| 键 | 改前 | 改后 |
| --- | --- | --- |
| `onboarding.permissions.iphone_app_installed.title` | 我已安装 iPhone App | 我已安装 iOS App |
| `onboarding.control_method.iphone_app.title` | 使用 iPhone App | 使用 iOS App |
| `onboarding.remote_availability.no_remote.detail` | 下一步选择 iPhone App 或微信小程序完成体验。 | 下一步选择 iOS App 或微信小程序完成体验。 |
| `onboarding.apple_companion.connection_detail` | 保持 iPhone App 或 Apple Watch App 打开… | 保持 iOS App 或 Apple Watch App 打开… |
| `onboarding.control_source.apple_companion.title` | iPhone / Apple Watch App | iOS / watchOS App |
| `onboarding.iphone_remote.scan` | 在 iPhone 无线麦 SayAll 中扫描二维码… | 在 iOS 无线麦 SayAll 中扫描二维码… |
| `onboarding.iphone_remote.appstore_qr` | 扫描二维码下载 iPhone 无线麦 SayAll App | 扫描二维码下载 iOS 无线麦 SayAll App |
| `connection.phone.qr_title` | 备用方式：使用 iPhone App 扫码连接 | 备用方式：使用 iOS App 扫码连接 |
| `onboarding.apple_companion.install` | 从 App Store 安装无线麦 SayAll | （删除） |

刻意**没改**的是指设备的那些：「连接 iPhone 或 Apple Watch」「请在已连接的 iPhone 或 Apple Watch 上按一个普通控制键」「iPhone / Apple Watch 已连接」「没有 iPhone 时」。它们说的是连接的是哪台设备，不是 App 的名字。`onboardingCallsTheCompanionAppIOSApp()` 断言两份 strings 里不再出现 `iPhone App` / `iPhone app`。

### 自动化与构建

- `swift build --disable-keychain --disable-sandbox` 公开构建通过。
- `swift test --disable-keychain --disable-sandbox --filter OnboardingFlowTests`：90 项通过（本次新增 3 条、改写 1 条）。
- `swift test --disable-keychain --disable-sandbox --filter LocalizationTests`：8 项通过（中英 key 集合一致，本次净删 1 个键）。
- `plutil -lint` 两份 strings 均 OK。

### 离屏渲染证据

`历史截图证据已按仓库清理规则移出` 四张图按新实现重渲（浅色未勾选 / 浅色已勾选 / 深色未勾选 / 英文未勾选）；SHA-256 与字节数已在当时记录。连接页去按钮后的形态见 `历史截图证据已按仓库清理规则移出`（历史截图证据已按仓库清理规则移出）（同一份构建、`_CONTROL_METHOD=iphone_app`）：标题 → 说明 → 「等待 iPhone 或 Apple Watch」状态卡 → 「等待控制按键」→ 「所选控制方式还没有连接」，不再有安装按钮；右栏二维码、App Store 徽章与「扫描二维码下载 iOS 无线麦 SayAll App」都在。

### 生产页面检查

1. iPhone 路径走到连接页，确认左栏标题下直接是等待连接的状态卡，没有「从 App Store 安装」按钮；右栏二维码与 App Store 徽章仍在。
2. 权限页第 4 项标题为「我已安装 iOS App」；右侧是圆圈，勾选前后与上面三项同形（空圆 → 绿色实心勾）。
3. 切英文：该项为「I already installed the iOS app」，控制方式卡片为「iOS App」，连接页副标题为「iOS / watchOS App」。
4. 通读一遍向导，确认没有残留「iPhone App」字样；指设备的「iPhone 或 Apple Watch」应保留。

### 失败判定与边界

- 连接页左栏又出现下载/安装按钮（同一屏两个下载入口），判定失败。
- 权限页第 4 项右侧又变回方框或其他形状，或与上面三项不同尺寸，判定失败。
- 任何页面仍出现「iPhone App」/「the iPhone app」，判定失败。
- 把「iPhone 或 Apple Watch」这类设备指代也改成 iOS，导致用户不知道要拿哪台设备，判定失败。
- 截图只证明静态形态，不能代替真机勾选、真实连接与下载跳转验收。

## 2026-10-23 会员开通弹窗尺寸回归

适用分支：`codex/onboarding-membership-sheet`。本次只修 Onboarding 里「点击开通会员功能」的呈现尺寸，不改会员判定、连接门禁、购买流程和任何文案。

缺陷现象：在完整构建里点击 Onboarding 右栏的「点击开通会员功能」，弹出的窗口只有「关闭」按钮，会员中心和购买入口不可见，用户因此完全无法开通会员。

根因：`.sheet` 里的内容为 `VStack { 关闭按钮; membershipFeature.settingsView() }`，没有给出任何尺寸约束；而会员中心以整页尺寸设计，内部 `GeometryReader` 用 `contentWidth = min(920, max(0, viewportWidth - 48))` 推算内容宽度，再 `.frame(width: contentWidth)`。可用宽度不足 48pt 时内容宽度被算成 0，整个会员中心被压成不可见。

修复：给 `settingsView()` 加 `.frame(minWidth: 900, minHeight: 620)`。宽度上界刻意小于 Onboarding 窗口最小宽度 980（900 + 两侧 20pt padding = 940），否则窗口缩到最小时 sheet 会溢出窗口，把位于最右侧的「关闭」按钮推到窗口之外。

尺寸证据（`NSHostingView.fittingSize` 实测）：修复前 97 × 82，与截图中那个只剩「关闭」按钮的小方块一致；修复后 940 × 696。对照组「`settingsView()` 返回 `EmptyView`」为 90 × 64，与本次实测的 97 × 82 不同，可据此区分「内容被压扁」和「会员模块未初始化」两种原因。

### 自动化与构建

- `swift build --disable-keychain --disable-sandbox` 公开构建通过。
- `swift test --disable-keychain --disable-sandbox --filter OnboardingFlowTests`：77 项通过，其中新增 `membershipSheetGivesTheMembershipCenterAnExplicitSize()` 静态断言，防止再次移除尺寸约束。

### 生产页面检查

1. 完整构建走到权限页，右栏出现「点击开通会员功能」，点击后弹窗应为接近 940 × 696 的窗口。
2. 弹窗内能看到会员中心内容：套餐、登录入口和购买按钮，且可滚动，不被裁切。
3. 关闭按钮仍在弹窗右上角，始终可见，且不在滚动区域内；点击后回到 Onboarding 且不丢失当前步骤。
4. 按 Esc 也能关闭弹窗。未设置 `interactiveDismissDisabled`，因此交互式关闭必须保留；如果加入了禁用逻辑，需同步本手册和失败判定。
5. 把 Onboarding 窗口缩到最小宽度（980）后再打开弹窗，关闭按钮仍须完整落在窗口内，不能被推到窗口边缘之外。
6. 在未登录状态点击购买，应弹出登录流程，而不是空白或直接关闭；登录弹窗的 Esc 只关闭登录弹窗，不应连带关闭会员中心。

### 失败判定与边界

- 弹窗仍为小方块、只有「关闭」按钮、会员内容不可见、内容被裁切成细条、点击购买没有任何反应，均判定失败。
- 弹窗打开后无法关闭（关闭按钮不可见、Esc 无效、关闭后卡在空白页），属于阻塞级失败：用户会被困在 Onboarding 里出不来。
- 只验证尺寸约束属于回归防护，不能证明真实购买成功。真实登录、支付和会员开通仍需在正式签名安装包上用真实账号验收；本机无法准备带签名的私有 artifacts，公共构建又不包含会员能力，因此本次未做真实购买验收。

## 2026-10-23 权限页新增「我已安装 iOS App」勾选项

适用分支：`codex/onboarding-membership-sheet`。本次在权限页左栏加一行必选勾选项，不改右栏二维码、会员提示、弹窗，也不改任何权限判定。

位置：权限清单的第 4 项，**在三条系统权限之下**，与权限行同一列、同一 10pt 间距，读起来是清单里多出来的一项，而不是另一块卡片。

同一轮还移除了原来紧跟其后的那张「iPhone 或 Apple Watch 连接将在下一页检查」提示卡（`statusCard(icon: "network", …)`）：它和勾选项的「已确认，下一页会用真实连接验证」说的是同一件事，留着等于同一句话讲两遍。卡片的 6 个文案键（`onboarding.permissions.apple_companion.*`、`onboarding.permissions.web_remote.*`、`onboarding.permissions.mobile_network.*`）一并删除，不留死键；`permissionsPageNoLongerShowsTheNextPageCheckCard()` 反向锁定，防止它长回来。

形态（设计稿方案 C，两态）：

- 未勾选：整块染 `accentColor` 6.5% 并加 1pt `accentColor` 18% 内描边，左侧 32pt 圆底 `iphone` 图标，标题「我已安装 iOS App」14pt semibold，说明「还差这一步：勾选后才能继续」12pt，右侧 19pt 空圆（`circle`，`secondary` 色）——与上面三项权限行同一形态。
- 已勾选：底色褪回与权限行相同的 `primary` 3.5%，去掉描边，图标与右侧园形标记转绿（`#30b350` 量级，`checkmark.circle.fill`），说明改成「已确认，下一页会用真实连接验证」。
- 强调块用的是 App 自己的 `accentColor`，不是设计稿里的系统蓝 `#007aff`：权限行图标本来就用 `accentColor`，固定蓝会和整页冲突。这台机器上的 accent 是珊瑚红，所以截图里偏红。

只在 `onboardingControlMethod == .iPhoneApp` 时显示：实体遥控器和网页遥控路径不装这个 App，出现该行会被误读成第四项系统权限。

勾选前「继续」禁用。判定放在 `OnboardingFlowPolicy.canContinue` 而不是视图里，条件为 `controlMethod != .iPhoneApp || phoneAppInstallConfirmed`；参数默认 `true`，所以 `FirstUseDiagnostics` 这类不关心勾选的调用方行为不变。

勾选状态是 `@State`，不写 `AppSettings`：它确认的是「这台 iPhone 上装过 App」，重进向导重新确认更安全。为离屏截图能拍到第二种状态，`OnboardingView.init` 增加 `initialPhoneAppInstalled`（与 `initialInputMethodGuideStep` 同一套写法），渲染器入口是 `REMOTE_MIC_ONBOARDING_SCREENSHOT_PHONE_APP_INSTALLED=1`。

实现细节：走 `onboardingToggle`（离屏探针读得到值、也能直接置值），配 `.toggleStyle(.button)` + `.buttonStyle(.plain)` 去掉系统 Switch 并让整行可点。右侧状态标记最初是自绘的 20pt 圆角方框（更像「复选框」、也更接近设计稿），但与上面三项的 19pt 圆形并排时会被读成两类不同控件，已改为与 `permissionRow` 完全相同的 `checkmark.circle.fill` / `circle`。

### 自动化与构建

- `swift build --disable-keychain --disable-sandbox` 公开构建通过。
- `swift test --disable-keychain --disable-sandbox --filter OnboardingFlowTests`：80 项通过，含本次新增三条：
  - `iphoneAppConfirmationGatesThePermissionsStepOnlyOnTheIPhonePath()`：三项权限全开、只差勾选时 iPhone 路径不能继续；勾选后可以；实体遥控器与网页遥控不受影响；不传参数时保持原行为。
  - `iphoneAppConfirmationRowIsAToggleOnTheIPhonePathOnly()`：托管生产视图后，iPhone 路径注册了 `permission.iphone-app-installed` 开关、初值 false、`invoke` 后变 true；实体遥控器路径没有这个开关；`initialPhoneAppInstalled: true` 能预置已勾选。
  - `permissionsPageNoLongerShowsTheNextPageCheckCard()`：权限段落里不再出现 `statusCard(`，视图与两份 strings 都不再引用被删的 6 个文案键。
- `swift test --disable-keychain --disable-sandbox --filter LocalizationTests`：中英文 key 集合一致（本次新增 3 个键、删除 6 个键，两边同步）。

### 离屏渲染证据

四张图都取自权限页（`03-permissions.png`），用同一份构建产物、同一入口渲染（`_CONTROL_METHOD=iphone_app` + `_CONTROL_SOURCE=apple_companion`），尺寸 2040 × 1600（窗口 frame，内容区 1020 × 772）：

| 文件 | 外观 / 语言 / 状态 | SHA-256 |
| --- | --- | --- |
| `installed-checkbox-zh-hans-light-pending.png`（历史截图证据已按仓库清理规则移出） | 浅色 / 中文 / 未勾选 | `5a4e5a6c3ce66659b519b92a411c0aeb19c26f4f39650b8ec9a078d064863fb6` |
| `installed-checkbox-zh-hans-light-confirmed.png`（历史截图证据已按仓库清理规则移出） | 浅色 / 中文 / 已勾选 | `9aa054579cfebda400b01cb8748b3902866bfd43455b1df5d8ac647e534abd16` |
| `installed-checkbox-zh-hans-dark-pending.png`（历史截图证据已按仓库清理规则移出） | 深色 / 中文 / 未勾选 | `b68d522cf5fd646ec003b29d4a81e2e4faa6a632aeb90e18195338b9c2157494` |
| `installed-checkbox-en-light-pending.png`（历史截图证据已按仓库清理规则移出） | 浅色 / 英文 / 未勾选 | `5c33f9e25a9c7085bced3666ef27f364a3e56ae50eca786cabb0e7fad300fae2` |

渲染环境没有蓝牙权限，所以四张图里「继续」都是禁用的，且勾选项下方会出现橙色的「还需要蓝牙权限」运行期提示卡（这不是固定内容，权限开启后消失）；「勾选后解锁继续」由上面的纯函数用例证明，不由截图证明。

### 生产页面检查

1. 完整构建、选择 iPhone 来源进入权限页，确认左栏清单是 4 项，第 4 项在「辅助功能」之下、是清单的最后一项（它下面不应再有「iPhone 或 Apple Watch 连接将在下一页检查」那张卡），与上面三项左边线对齐、间距一致。
2. 未勾选时该行底色明显比其余三行更亮/更染，且有一条细描边；右侧是空圆圈（与上面三项同形），说明文字为「还差这一步：勾选后才能继续」。
3. 点这一行任意位置（图标、标题、空白处都要试），确认整行都能勾选，不是只有右侧圆圈能点。
4. 勾选后确认底色立刻褪回与权限行一致、图标变绿、右侧圆圈变成绿色实心带白勾、说明变成「已确认，下一页会用真实连接验证」；再次点击可取消勾选。
5. 三项权限都开、只差这一项时，确认「继续」是禁用的；勾选后立刻变成可点。
6. 关闭向导重新进入，确认该行回到未勾选——这个状态不该落盘。
7. 切到实体遥控器或网页遥控路径的权限页，确认这一行不出现。
8. 切深色外观，确认未勾选态仍能与其余三行区分（靠底色与描边），勾选后与其余三行一致。

### 失败判定与边界

- 该行出现在三条权限之上、被挤进右栏、与权限行间距不一致或左边线参差，均判定失败。
- 勾选项下面又冒出「iPhone 或 Apple Watch 连接将在下一页检查」那张卡（同一句话说两遍），判定失败。
- 只有右侧圆圈能点、点标题或行内空白没有反应，说明点击目标没覆盖整行，判定失败。
- 右侧标记与上面三项权限行不同形（矩形、方框、白底勾等），判定失败。
- 勾选前后底色没有变化，或勾选后仍然保留强调底色与描边，判定失败。
- 三项权限全开、未勾选时「继续」仍可点，或勾选后仍不可点，判定失败。
- 实体遥控器/网页遥控路径出现该行，或该行出现后拦住这两条路径的「继续」，判定失败。
- 重进向导后仍保持勾选，说明状态被持久化，判定失败。
- 截图只能证明布局、配色与两态切换，不能代替真机勾选、（真实权限齐全时）继续按钮解锁和真实 iPhone 连接验证。

## 2026-10-23 语音测试页核对卡改为按实际手势与工具能力生成
切换工具后重新确认快捷键和麦克风。仅以测试输入框实际收到的文字判断成功。
## 2026-10-23 iPhone 右栏 App Store 下载二维码回归

适用分支：`codex/onboarding-appstore-qr`。本次把 iPhone 连接页右栏的占位内容替换为随包交付的 App Store 下载二维码，二维码下方加入 Apple 官方 App Store 徽章，并补充对应中英文说明文案；不改动流程、能力门禁、权限、连接、音频、持久化和左栏 App Store 入口。

变更分类：局部截图渲染与文案变化，不改变用户旅程和门禁判定，因此按定向验证执行，覆盖受影响来源、语言和外观，并做构建与生产清单一致性检查。

二维码静区为约 2 个模块（生成画布 440 × 440，模块整数倍缩放，余量平分到四周）。不要把静区调回 10 个模块以上：过大的白边会让 220pt 显示尺寸下的二维码明显缩小，这也是本次修复的原始问题。

### 自动化与构建

- `swift build --disable-keychain --disable-sandbox` 公开构建通过。
- `swift test --disable-keychain --disable-sandbox --filter OnboardingFlowTests`：76 项通过。
- `swift test --disable-keychain --disable-sandbox --filter LocalizationTests`：8 项通过，中英文 key 集合一致。
- 生产清单一致性：`scripts/build-app.sh` 以 `ditto` 整目录拷贝 `Resources/Onboarding`，`scripts/verify-app.sh` 逐个校验该目录下的 PNG 出现在 App bundle 中；本次新增 6 张 PNG 无需修改打包脚本。

### 生产页面检查

1. 公开构建选择 iPhone 来源，进入连接页，确认右栏显示 App Store 下载二维码，白色衬底完整，图片不被裁切或拉伸。
2. 确认二维码四周白边紧凑：二维码图案与白色卡片边缘的距离应明显小于二维码宽度的十分之一，不能出现大片空白把二维码挤小。
3. 确认二维码下方显示 Apple 官方 App Store 徽章：中文界面为 black 变体的“App Store 下载”，英文界面为 black 变体的“Download on the App Store”，徽章比例不变形、描边和圆角完整、未被裁切或重新着色。
4. 中文确认说明文案为“扫描二维码下载 iPhone 无线麦 SayAll App”，英文确认为“Scan this code to download SayAll for iPhone”。
5. 用二维码扫描工具核对内容：中文指向 `https://apps.apple.com/app/%E6%97%A0%E7%BA%BF%E9%BA%A6/id6797208067`，英文指向 `https://apps.apple.com/app/sayall/id6797208067`，与左栏“从 App Store 安装”入口指向同一链接。
6. 切换浅色和深色外观，确认深色下二维码仍有白色衬底，徽章切换为 white 变体且文字可辨认，中文字号不小于 12pt，右栏内容整体居中不贴顶。
7. 完整构建进入同一页面，确认右栏仍优先显示当前监听周期的动态配对二维码，静态下载二维码只作为无动态邀请码时的降级显示。

### 失败判定与边界

- 右栏空白、没有二维码、显示成 iPhone 插画、二维码内容与语言不匹配、中文界面出现英文二维码或反之、深色下二维码缺少白色衬底且无法识别，均判定失败。
- 二维码四周仍是大片白边、徽章缺失或显示成自绘图标、徽章被拉伸变形/改色/加边框、浅色外观用了 white 变体或深色外观用了 black 变体导致看不清，均判定失败。
- 徽章必须使用 Apple 官方 Marketing 资源原样缩放，不得自行重绘或替换为 SF Symbols。
- 离屏截图和二维码解码只能证明静态界面与链接内容，不能代替真实 App Store 跳转、真实 iPhone 安装与真实扫码连接验收。

### 截图证据

离屏入口：`REMOTE_MIC_ONBOARDING_SCREENSHOT_DIR`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_LANGUAGE=zh-Hans|en`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_APPEARANCE=light|dark`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_CONTROL_SOURCE=apple_companion`，来源为 `Sources/RemoteMic/OnboardingScreenshotRenderer.swift` 的生产 `OnboardingView`。受影响的 `04-remote.png` 记录如下（PNG，2040 × 1600，Retina 2x）。四张截图已随本次改动提交到 `历史截图证据已按仓库清理规则移出`；源文件与截图指纹已在当时核对：

| 语言 | 外观 | 文件 | SHA-256 |
| --- | --- | --- | --- |
| zh-Hans | light | `04-remote.png` | `3e61e9388e9bfaa7f9275d8bf299e4b005eb0273902d5a6570192933fa8e86c4` |
| zh-Hans | dark | `04-remote.png` | `18aecf812c3b161e3f03c9e786b1570b0943922e2534c5e27183781c766955bf` |
| en | light | `04-remote.png` | `9b5e8721353811d95148d46b51956999504b3a8e7c722a2cfceb945103e5a1ac` |
| en | dark | `04-remote.png` | `584d5e5fe1ea4704f504670b17307ae251ce99133830587241a125157eeaeeba` |

随包交付的静态素材（均位于 `Resources/Onboarding/`，PNG）：

| 文件 | 尺寸 | SHA-256 |
| --- | --- | --- |
| `appstore-download-qr-zh-hans.png` | 440 × 440 | `f6025aaa0dfdf11f6cec71bde66a35ed90e5ac88298bfc7427c724939667e385` |
| `appstore-download-qr-en.png` | 440 × 440 | `f59e0c08e1911a5652fac973a757409cd4ce5157046f0ae43845a83df04aab80` |
| `appstore-badge-zh-hans-light.png` | 480 × 176 | `e71fe977f1565c66e4bf2fa137116a2052fe1ebcfe12ac5d13a030746604002e` |
| `appstore-badge-zh-hans-dark.png` | 480 × 176 | `43213832f6f731cec3afb9bb433d81aa8d70b7e25942ee5d4f4e0d89809ad812` |
| `appstore-badge-en-light.png` | 480 × 160 | `254e8909c0213b29961e775925f0829fe5b736dca4be41edd419e110ba9d9d16` |
| `appstore-badge-en-dark.png` | 480 × 160 | `07193fd96b36ffdf46bc1cc008146f731b10747f1f8835a23c56aca50851cd00` |

二维码由 CoreImage `qrCodeGenerator`（`correctionLevel M`）生成后用 `CIDetector` 回验内容；徽章取自 Apple Marketing Tools 官方 badge 服务（`tools.applemediaservices.com/api/badges/download-on-the-app-store/<black|white>/<en-us|zh-cn>`），SVG 原样栅格化为 480px 宽，不改色、不改比例。

## 2026-10-19 无屏配置应用定位回归

适用分支：`codex/fix-agent-app-location`。本次只修改欢迎页复制的终端命令。页面、权限、连接、语音与持久化实现没有变化。

1. 准备标准安装目录中的 SayAll，同时保留标准目录外的旧测试副本。
2. 分别检查中文和英文复制内容。命令只检查系统和当前用户的 Applications 目录，不调用 Spotlight。
3. 运行 `swift test --disable-keychain --filter OnboardingFlowTests`。应用定位用例执行复制内容中的 shell，模拟文件可执行状态，不启动 App、不修改配置。
4. 核对选择顺序：系统 SayAll.app、系统无线麦SayAll.app、当前用户 SayAll.app、当前用户无线麦SayAll.app。不可执行的候选必须被跳过。
5. 标准目录没有可执行候选时，命令必须退出 1，并返回 status=not_found、reason=installed_app。Agent 应确认安装位置，不得改用测试副本或下载归档。
6. 现场配置时，确认执行的是安装副本。继续核对 `--agent-configure --verify --json`，并完成真实权限、按键、音频和文字上屏；不得把 configured 当作真实语音通过。

失败判定：选择标准目录外的副本、忽略可执行性、两种语言行为不同、缺失安装时仍尝试启动，或把配置准备报告为真实验证完成。

验证结果和边界：旧命令在新增回归用例中失败；修复后的测试、构建及本机只读定位结果见 [Bug 记录](../Bugs/2026-10-19-agent-app-location.html)。复制命令不受界面语言以外的外观状态影响；本次不改生产页面清单或渲染。自动化不替代真实语音验收，也不证明运行中的 App 已重新加载配置。

## 2026-10-17 Onboarding 布局与来源显示回归

> 历史记录：Chromecast 隐藏策略已于 2026-12-27 按构建能力恢复，当前验收以本手册顶部“Chromecast 引导恢复（2026-12-27）”为准。

适用范围：右栏布局、控制来源选择页和微信小程序连接页。该变更属于流程共享布局与用户可见文案变化，必须执行离屏生产截图、自动化测试和真实窗口检查。

### 自动化检查

- 使用 `swift test --disable-keychain --filter OnboardingFlowTests`。
- 确认来源可见性策略隐藏 Chromecast，但保留其他来源和运行时枚举。
- 确认右栏使用可用高度居中布局，左栏滚动使用隐藏指示器。
- 确认中文显示“下一步生成二维码”，英文显示“Next, generate a QR code”。

### 生产页面检查

1. 在 `1020 × 772` 窗口打开控制来源页。
2. 展开“更多控制方式”，确认内容可以滚动访问，页面不显示滚动条或滚动轨道。
3. 确认列表中没有 Chromecast 卡片；确认小米、已安装的 Siri Remote、iPhone 和微信小程序来源仍按当前构建能力显示。
4. 进入欢迎页、权限页、连接页和完成页，确认右栏主图、说明和状态卡在可用高度内整体居中。内容较高时可以滚动，初始位置不能贴在顶部。
5. 进入“允许无线麦连接和控制 Mac”页，在二维码尚未生成状态确认右侧文案为“下一步生成二维码”；英文确认文案为“Next, generate a QR code”。
6. 切换浅色和深色外观，并重复第 2 至第 5 步。中文字号不得小于 12pt，右栏不得裁切。

### 失败判定与边界

- 出现 Chromecast 卡片、滚动条、右栏内容贴顶或旧二维码文案，均判定失败。
- 自动化测试和离屏截图只能证明页面结构、可见性和文案。真实微信扫码、真实控制设备连接和系统权限仍需现场验证。

## 2026-10-16 会员与安装状态回归

适用分支：`codex/onboarding-membership-siri-audio-20261015`。本次包含来源门禁和持久化变化，按流程类验证；纯截图与单元测试不能替代真实旅程。

- 准备：保留原音频选择与 Siri Remote 开关；分别使用不含 Siri Package 的公开构建、包含 Package 且有/无 Installer 收据的构建。
- 无收据：欢迎后不显示两代苹果遥控器。旧流程保存 Siri 来源时恢复到选择页，不临时开启服务。
- 有收据：两代入口可选；会员、非会员和有效离线租约均需完成相同的真实连接、PCM、正常结束、文字上屏和普通按键门禁。
- 临时启用：进入前关闭，选择后开启；退出后续接、切换来源、返回和重试都不改写进入前快照。非会员完成后关闭；私有组件返回已授权时保留开启。完成动作不得中断活动语音。
- 原已启用：重跑向导，三种会员状态均保留原开关。未选择苹果遥控器时不得新增启用。
- 音频：分别枚举 SayAll、MiRemoteV 2ch 和 BlackHole 2ch，核对选择行、已选状态、工具核对卡和重新进入后的 UID。新旧 SayAll 使用原稳定 UID；同名物理设备不能通过。不重装驱动，不覆盖旧选择。
- 页面：对当前构建全部来源生成中英文、浅色/深色完整九页；另覆盖 PKG 缺失、旧设备名、会员试用完成提示。按下方生产清单逐张检查 `1020 × 772` 内容尺寸和窗口 chrome，记录 PNG 尺寸及 SHA-256。
- 现场：分别执行首次进入、退出续接、关于页重跑、真实 Siri 语音、极速按下/释放、连续会话、异常恢复和完成后设置开关检查。记录首字耗时、尾音完整及 `interrupted_samples=0`；RC003 稳定语音基线仍需回归。

本轮自动化结果：公开仓库 `swift test --disable-keychain --disable-sandbox` 通过 885 项、68 个 suite；包含 Siri Package 的定向 Onboarding、Localization 和音频设备测试通过 97 项、8 个 suite。`git diff --check` 与仓库治理检查通过。Release `SayAll.app` 已通过 `scripts/verify-app.sh` 和 `codesign --verify --deep --strict`。

本轮离屏结果：生产隐藏入口生成 108 张基础 PNG（小米来源、Siri 第 6/7 代、中文/英文、浅色/深色），另生成 PKG 缺失旧设备名和 Siri 临时试用状态 72 张。每张为 2040 × 1600 PNG。证据目录为 `/path/to/user-home/.codex/worktrees/03ed/onboarding-evidence-20261016`，清单为 `manifest.sha256.json`。已逐张检查窗口 chrome、标题、导航、状态卡、右栏、裁切、对比度和中文字号。静态截图不证明真实权限、蓝牙、音频、Siri Remote 或第三方文字上屏。
- 日志：检查 `ONBOARDING SIRI_REMOTE` 的 availability、started、temporarily_enabled、completed，以及停用的 `membership_required` 或保留原因；不含收据正文、设备身份或用户文字。

失败判定：无收据仍有入口、非会员绕过真实语音门禁、完成后遗漏临时开关清理、关闭老用户开关、覆盖音频选择、提前截断语音或状态日志与实际结果不一致。

自动化与截图结果在本次 PR 中记录。真实 Installer、权限、蓝牙、音频、第三方文字及候选包旅程尚待实机验收；不沿用历史验收结论。

## 适用范围

会员连接授权：Phone/Web 入口在未登录、非会员或授权过期时显示私有组件提供的会员按钮，不展示可用连接码。登录有效 Plus 后才进入原配对、批准和连接流程。会员弹窗关闭后返回向导。验证退出、租约过期和切换服务环境时旧入口失效，详见 [CompanionMembership](CompanionMembership.md)。必须覆盖完整生产流程截图及中英/明暗；当前拆分 PR 的自动化通过，完整截图和真机验收仍待补充，不能由 QR 静态截图代替。

- 版本：当前待验证的无线麦SayAll.app 控制设备前置选择与 Fn 统一 Onboarding
- 来源：当前 PR 或已合入 `main` 的精确 Commit；发布流程不使用候选分支作为普通发布入口
- 平台：macOS 14 及以上
- 功能状态：本手册定义当前 Onboarding 的完整回归要求；具体 Commit 已完成和未完成的自动化、截图、双架构 CI、正式签名、系统设置、真实遥控器、Nearby、网页版及第三方语音工具验收，必须在对应 PR 中按实际结果填写，不能沿用本文中的历史候选结论。
- 目标：确认只有真正全新安装需要完整设置向导；欢迎后先选择当前构建实际支持的控制设备，再按固定顺序选择输入工具；Onboarding 临时固定 Fn，只有真实连接、按键、语音和文字上屏通过后才持久化。

> 历史候选状态：Onboarding Fn-only 按键策略曾在候选分支完成本地流程自动化、58 张浅色/深色生产截图、设置页浅深色截图和 Release 构建；当时仍待双架构 CI、正式签名改名权限连续性、系统设置真实跳转、实体遥控器、iPhone Nearby、手机 Safari 网页版及第三方语音工具现场验收。该记录不能替代当前 Commit 的验证结果。

> `1.9.18 (171)` 可靠性候选修复权限页返回后被已连接遥控器立即自动送回的问题，并将语音测试的文字目标改为可验证的 AppKit first responder；诊断按单次语音 attempt 记录一个终态和脱敏时延。

> `v1.8.14 (106)` 候选在原流程上增加单一主要修复动作、脱敏设置诊断、失败码与阶段耗时记录，以及完成页定向回跳；新增用例见 [`FirstUseSuccess.md`](FirstUseSuccess.md)。

> 本手册中带具体版本、日期或旧分支名称的段落是历史复现与验证证据，不覆盖顶部适用范围、跨平台产品规范和当前 PR 的真实验证结果。

## 正式移动 App 与小程序连接入口

本次分类为连接流程与能力变化。完整旅程门禁保留。

1. 选择手机 App，检查 App Store 与 Android 下载入口分别打开正式页面。中英文 App Store 链接分别对应无线麦和 SayAll，不再使用 TestFlight；Android 使用既有蒲公英正式页面。
2. 检查 iOS 自动发现和 Android“电脑”页选择；找不到 Mac 时，两个平台都使用同一个动态连接二维码。静态 App Store 二维码只用于下载 iOS App。
3. 选择微信小程序 SayAll，使用微信扫描动态小程序码。打开后自动连接，无数字验证码和 Mac 批准；本页不提供浏览器或固定码。
4. 断网、取码超时、图片无效与码过期时，检查失败提示和重试。返回、关闭、退出续接、切换来源和服务环境时，旧码不得恢复旧连接。
5. 连接状态仍由真实生产会话决定；普通按键、完整音频和第三方文字上屏门禁保持不变。其他来源在线不能代替小程序完成检查。Android 只支持按键与触控，不得单独通过语音门禁。
6. 生成当前启用来源的完整生产流程截图。分别检查中英文、浅色和深色。截图只证明界面，不能代替微信、Android、权限、音频或文字实测。

自动化、构建、截图、部署和真实验收分别在 PR 记录。未执行的真实旅程必须标为待验证。

## 虚拟麦克风名称回归

本次分支为 `codex/sayall-audio-name-20261003`。名称专项步骤见 [VirtualMicrophoneNaming.md](VirtualMicrophoneNaming.md)。

1. 新安装选择 SayAll。页面、语音配置摘要及第三方麦克风期望值必须显示 SayAll。
2. 旧安装选择 MiRemoteV 2ch。上述位置必须继续显示旧名，不得仅替换界面文字。
3. 升级后检查音频选择、完成状态和按键映射。保存值不得改变；已完成用户不得被强制重跑。
4. 从关于页重跑，检查返回、退出续接、缺失设备阻断、取消恢复、真实语音文字门禁和完成后进入设置。
5. 对两种名称分别覆盖小米、iPhone 和网页来源。公开构建不含手机或网页实现时，使用版本清单固定的私有 Package；不得把缺失来源的截图当作完整覆盖。
6. 生成生产隐藏入口的中英文浅深完整流程截图，并补充旧名称状态。按当前页面清单覆盖；历史 58 张清单不能替代当前流程。逐图检查标题、导航、右栏、状态卡、裁切、对比度和中文字号。
7. 名称变化不降低真实音频和文字验收门槛。Fn 极速按下/释放、连续会话及异常恢复仍须实机执行。

自动化、截图、构建和实机结果分别记录；未执行的实机项目保持待验证。

## 测试前准备

1. 分别准备新安装 SayAll 和旧安装 MiRemoteV 2ch 的测试 Mac，并保留 BlackHole 2ch；保留蓝牙扬声器或其他普通输出设备，用于确认只有这些受支持虚拟设备可以通过向导。另按构建能力准备 RC003、苹果遥控器第 6 / 7 代、Chromecast 语音遥控器、iPhone、安装蒲公英构建的 Android 手机、Apple Watch、可用 Safari 的手机，以及 Typeless、Vokie 和至少一个其他语音工具。
2. 退出其他 Remote Mic 实例，备份需要保留的个性化设置。
3. 使用独立测试账号或清除本 App 的 Onboarding 测试键，确保进入全新流程；不要删除用户正式配置。
4. 打开 `~/Library/Logs/RemoteMic/runtime.log`，记录每个失败用例的大致时间。
5. 窗口保持 `1020 × 772`，分别使用中文和英文执行布局检查。

## 苹果遥控器主动启用与授权恢复

- 全新配置或旧设备档案均不自动启用苹果遥控器。
- 启动、设备发现和回到前台不得弹出 Siri 授权窗口。
- 在控制来源页主动选择苹果遥控器后，才允许请求安装和首次音频授权。
- 取消后保存等待状态。退出再启动不得自动准备音频或新增窗口。
- 点击重新连接或语音失败恢复后可以再次请求。
- 在遥控器卡片内点击停用后，Siri 音频和 HID 服务停止。重新启用不得接受旧进程的迟到回调。
- 未启用的苹果遥控器卡片显示启用按钮；取消授权后显示重试按钮。
- 卡片不增加说明文字。遥控器图上方不得添加任何元素。
- 遥控器卡片最多三行，右侧不显示对勾；启用、重试与语音会员入口都排在第三行内，不单独占用右侧一列。
- 上述操作不能直接满足连接、真实音频或文字上屏门禁。
- 普通小米、手机和网页分支不得因此启用 Siri 服务。
- 自动化、截图、构建和真实系统授权分别记录；本轮实机验收仍未完成。

## 逐控件回归矩阵

流程自动化必须分为两层：进程内离屏交互和真实环境验收。进程内层复用生产 `OnboardingView`，在屏幕外的 `NSWindow` 中加载页面，并通过仅供测试注入的 action probe 驱动生产 `Button`、`Link`、`Toggle` action，检查状态更新和导航断言；它不使用屏幕坐标、`CGEvent` 或外部辅助功能点击，因此锁屏、屏幕熄灭或当前用户未登录都不应阻止这层测试。`真实环境` 仍记录需要权限、遥控器、手机或第三方工具的结果；它不能用离屏测试替代。

当前 PR 的 `OnboardingFlowTests.offscreenOnboardingRegistersAndDrivesEveryInteractiveControl` 逐页覆盖生产 Onboarding 中的所有可点击控件：欢迎、返回/继续、实体设备、更多控制方式展开、备用来源、按住/按一次、五个输入工具、权限行、音频设备、语音测试确认、重新打开、失败恢复、诊断复制和完成动作。系统设置、真实硬件、第三方 App 启动结果和真实文字上屏仍按下表进入现场层。

如果外部 UI 自动化工具报告“Mac 已锁定”或无法取得辅助功能权限，只能将其记录为该自动化通道不可用，不能把“解锁 Mac”列为 Onboarding 的产品前置条件，也不能因此修改用户流程。需要屏幕级坐标、系统权限弹窗、真实蓝牙/音频或第三方 App 文字上屏的用例，单独安排在已登录的现场验收中。

下表的“本机 UI”是控件覆盖清单，不表示必须让用户解锁后才能执行；能由进程内离屏 harness 驱动的控件应归入自动化结果，只有系统弹窗、外部 App、真实硬件和真实文字上屏才进入现场验收。

| 页面 | 可点击控件 | 点击后必须观察到 | 自动化边界 | 本机 UI | 真实环境 |
| --- | --- | --- | --- | --- | --- |
| 欢迎 | 返回（首屏不显示）、开始设置 | 进入控制设备页；无旁路 | 导航顺序、持久化 | 需点击 | 无 |
| 控制来源 | 小米、苹果第 6/7 代卡片 | 只显示当前 Package 支持的实体设备；卡片左侧和右栏使用真图 | Package 过滤、资源解析 | 需逐项点击 | 连接需真机 |
| 控制来源 | 更多控制方式、Chromecast、手机 App（iOS 和 Android）与 Watch、网页版 | 默认折叠；展开后才能选择当前构建支持的备用方式；iOS、Android 和小程序均支持语音输入 | 折叠状态、Package 过滤 | 需逐项点击 | 连接需真机 |
| 控制来源 | 按住说话、按一次说话 | 只选择模式；不提前启动语音 | 支持模式门禁 | 需逐项点击 | 各硬件需真机 |
| 输入工具 | 右栏步骤 1/2/3/4、Vokie 官网 | 每个工具均显示匹配步骤；Vokie 打开官方页面，浅色/深色使用对应截图 | 步骤路由、资源解析、URL 门禁 | 需逐项点击 | 第三方设置需真机 |
| 权限 | 蓝牙、输入监控、辅助功能三整行 | 打开正确系统设置；授权后回到本页刷新 | 权限门禁 | 需点击 | TCC 状态需真机 |
| 连接 | 打开蓝牙连接、重新连接、重新检测按键 | 打开对应入口或重新启动当前来源；实体遥控器、手机 App/Watch、网页版分别显示对应恢复说明，不因点击直接通过 | 恢复去重、来源映射 | 需点击 | 遥控器需真机 |
| 手机 App | 点击“下载 iOS 或 Android App”打开统一下载页；向导下载态扫码下载；连接后扫码 | 打开同一 `https://sayall.app/mobile/` 页面；连接状态仍由真实会话决定；iOS、Android 和小程序均支持语音输入 | URL/连接门禁 | 需点击 | iPhone/Android/Watch 需真机 |
| 网页 | 重新生成二维码 | 生成新二维码并保持当前页面 | WSS 状态机 | 需点击 | 手机浏览器需真机 |
| 音频 | 每个 MiRemoteV 2ch/BlackHole 2ch 行 | 选中设备并刷新输出状态 | 支持设备过滤 | 需逐项点击 | 音频设备需真机 |
| 音频 | 重新检查、安装指南 | 刷新设备列表或打开公开指南 | 恢复动作 | 需点击 | 驱动状态需真机 |
| 语音测试 | 输入框、音量滑块、重新测试 | 输入框保持焦点；音量说明可理解；0–1000% 调整立即作用于下一次语音；与连接页是同一个值与同一个控件；新会话清理旧草稿 | first responder、手动输入拒绝、音量持久化与 PCM 放大 | 需点击 | 真实语音需真机 |
| 语音测试 | 重新打开（Vokie/Typeless 未运行） | 尝试拉起工具；拉起失败仍阻止继续 | runtime gate | 需点击 | 工具运行状态需真机 |
| 语音测试 | 三个确认复选框 | 每项独立切换；未确认不能继续 | 组合门禁 | 需逐项点击 | 第三方设置需真机 |
| 失败恢复 | 当前失败项的恢复按钮、复制诊断 | 执行对应恢复动作；复制内容不含用户文字 | 失败码映射、日志 | 需逐项点击 | 依赖失败条件 |
| 普通按键 | 三个不同普通按键 | 去重计数；完成后继续可用 | 按键计数逻辑 | 需点击 | 遥控器/手机需真机 |
| 完成 | 打开无线麦 | 关闭向导进入主设置页；设置保留 | 完成版本持久化 | 需点击 | 真实流程需真机 |
| 所有页面 | 返回、继续 | 返回只回退一步；继续只在真实门禁满足时可用 | 导航和门禁 | 需逐页点击 | 完整旅程需真机 |

页面上不得展示测试矩阵中的“自动化边界”“本机 UI”“真实环境”等栏目；这些内容只存在于本手册和 PR 验证记录中。

普通用户页面不得展示原始 HID/监听器状态、`Radio`、待验证、未完成、不确定等研发术语。辅助功能说明不得绑定 Typeless 或任一特定输入工具；Apple 设备连接状态必须同时覆盖 iPhone 和 Apple Watch。

## 用例：语音工具安装状态与语音触发键
确认可手动选择其他语音工具，测试快捷键时不切换系统输入源。
## 用例：单页控制来源与 Package 门禁

1. 公开仓独立构建只显示小米蓝牙遥控器 2 / 2 Pro，不显示苹果遥控器、Chromecast、Apple App 或网页。
2. 分别使用仅 Siri、仅 Chromecast、仅 Mac Remote 与完整 Package 构建，确认只增加对应入口；完整包显示小米与两代苹果四个实体遥控器卡片和 Chromecast、Apple 设备 App、网页三个备用入口。
3. 实体遥控器位于主区域且小米强化推荐；iPhone/Apple Watch 合并成一个入口，App 与网页视觉弱化。
4. Chromecast、Apple 设备 App、Web 均可选择 hold/toggle；小米和 Siri 首版只显示 hold。iPhone 与 Apple Watch 分别连接，并验证本次所选模式进入日志和实际会话。
5. 每个来源后续只能由自身的连接、普通按键、语音开始、PCM、停止和文字通过，其他同时在线来源不能代替。

失败判定：缺少 Package 的入口仍可见、Siri 暴露未验证 toggle、App/网页没有 hold/toggle 两种选择、或来源串用通过门禁，均视为失败。

## 用例：SayAll 回流 Deep Link

1. 从浏览器或测试 App 打开 `sayall://launch`，确认 SayAll 激活并恢复当前窗口。
2. 分别回调 `source=vokie&status=received|configured|partial|ready|failed`，确认只写入 `DEEPLINK SAYALL` 日志并刷新输入工具可用性，界面不出现新的提示或状态文字；即使 `ready` 也不能通过真实语音测试。
3. 重复回调、未知 source/status、超长或含空格 reason，确认忽略非法值且不崩溃、不原样记录任意文本。

失败判定：Deep Link 直接把 Binding 标成 verified、绕过 PCM/停止/文字门禁、记录原始查询串或用户文本，均视为失败。

## 用例：升级用户不重复进入 Onboarding

1. 在隔离偏好域中写入任一旧版本应用配置（例如旧的 `buttonBindings`、`selectedAudioDeviceUID` 或 `peripheralIdentifier`），不写入 `launch.lastLaunchedBuild`、Sparkle 启动标记和 `onboarding.*` 状态。
2. 使用当前版本首次启动，确认直接进入主设置页，`onboardingCompletedVersion` 被迁移为当前版本，不显示欢迎页。
3. 使用完全空的偏好域首次启动，确认仍进入完整 Onboarding；在欢迎页退出后再次启动，确认恢复原步骤而不是被误判为非首次安装。
4. 使用已完成 Onboarding 的用户升级，确认只进入主设置页；若权限缺失，沿用权限修复页，不重跑完整向导。
5. 额外覆盖已存在 `onboarding.migrationVersion`、但没有安装状态迁移标记的旧用户，确认仍按已有配置跳过完整 Onboarding。

失败判定：已有旧配置的用户进入欢迎页、真正全新的用户第二次启动被自动标记完成、或主动“重新运行设置向导”被该判断阻止，均视为失败。

自动化边界：状态机、持久化、公开 API 检测和页面源码可自动测试；第三方输入法真实注册、Command 快捷键是否被目标 App 接受、真实遥控器/手机语音文字上屏，以及 Sparkle/PKG 升级仍需用户真机验收。

## 用例 0：旧安装迁移与全新安装边界

1. 在测试账号安装并正常启动 `1.8.7 (68)`，保留至少一项可辨认的连接、按键或界面设置。
2. 通过 Sparkle 升级到 `1.8.10 (102)` 候选并首次启动。
3. 确认直接进入主面板，不显示欢迎页，且原有设置仍保留。
4. 使用没有任何无线麦偏好记录的新测试账号首次启动同一候选，停留在欢迎页后退出并再次启动。
5. 确认全新账号两次启动都处于 Onboarding，不能进入主面板。
6. 在新账号选择语音工具并进入任一中间步骤，退出并升级到更高测试 Build，确认恢复原步骤。
7. 完成向导后从“关于”页主动选择“重新运行设置向导”，再次启动并确认仍进入欢迎页。

预期结果：旧版本已经安装使用的用户只进行一次无界面迁移并直接使用 App；真正全新安装、中途未完成和主动重新运行三种状态均不会被旧安装证据误跳过。

失败判定：旧用户被要求重新设置、旧设置丢失、全新用户第二次启动绕过向导、中途进度被标记完成，或主动重新运行后直接返回主面板。

升级用户补充：如果完成更新后的首次启动实时发现蓝牙、输入监控或辅助功能缺失，应直接打开现有设置窗口的“设置”页并定位到“权限与隐私”区，让用户补授权；不重置 Onboarding 完成状态，也不要求重跑遥控器、音频、语音或普通按键步骤。权限全部正常时仍保持原更新完成页面行为。

## 用例 1：启动门禁、不可跳过与恢复

1. 全新状态启动 App。
2. 启动后不移动窗口，确认 Onboarding 以完整 `1020 × 772` 窗口显示在 macOS 系统居中位置，四边均未超出菜单栏、Dock 或屏幕边缘。
3. 检查顶部只显示“准备 › 设置 › 试一下”，页面没有步骤编号、总数、百分比、“跳过”或“稍后继续”。
4. 在欢迎页关闭窗口，再从菜单栏打开；应仍停留在欢迎页。
5. 选择一个语音工具、当前有无遥控器及必要的手机控制方式并进入权限页，退出 App 后重新启动。
6. 确认直接恢复到权限页，语音工具、遥控器状态和最终控制方式都保留，不能看到主设置页。
7. 在任一未满足门禁的页面尝试继续。

预期结果：未完成当前流程版本时每次启动都显示完整且居中的向导；关闭窗口和退出 App 只保存当前位置，不构成旁路；缺少实时条件时主按钮禁用。

失败判定：窗口从屏幕角落出现、任一边越出当前屏幕可用区域、页面被窗口边缘裁切、能打开主设置页、存在跳过/稍后入口、重启回到错误页面、只点击系统设置就被判定成功，或欢迎页出现前主动弹出系统权限。

2026-08-24 窗口回归记录：正式 1.9.8 (131) 的隔离 Bundle ID 空偏好域稳定复现 `980 × 764 @ (755,252)`，右侧和底部越界；修复版空偏好域首次启动、写入原始异常 `1 × 1` autosave frame 后重启，以及已完成 Onboarding 的设置页，均得到系统居中的 `1020 × 772 @ (246,59)`。欢迎页真实窗口截图完整，无内部滚动或裁切。外接显示器、低于设计最小尺寸的缩放分辨率和 Intel Mac 仍需单独复验。

## 用例 2：输入工具与安装状态
检查工具的选择、保存和恢复。旧选择不可用时应能继续使用其他语音工具，无需安装指定输入法。
## 用例 2B：单页控制来源、Package 门禁与分支隔离

1. 使用公开仓独立构建进入控制来源页，确认只显示“小米蓝牙遥控器 2 / 2 Pro”。
2. 分别注入 Apple Remote、Chromecast、Mac Remote Package；确认只增加对应入口。完整包显著显示小米、苹果第 6 代、苹果第 7 代；Chromecast、Apple 设备 App、网页版收在默认折叠的“更多控制方式”。
3. 不选择任何来源时不能继续；小米遥控器始终带推荐标记，但不得自动替用户覆盖已明确选择的其他来源。
4. 小米和 Siri 只使用已验证 hold 能力；Chromecast、Apple 设备 App、Web 提供 hold/toggle。iPhone、Apple Watch、Web 分别选择两种模式并确认配对摘要与日志一致。
5. 对推荐路径核对“来源能力 × 工具模式 × 默认快捷键”的解析结果；对学习路径进入权限页后捕获当前快捷键，并明确选择该工具采用 hold 或 toggle。
6. 进入后续页后返回控制来源页，确认 staged 配置被丢弃并恢复进入 Onboarding 前的正式语音键、Fn 点按和 Chromecast 模式。
7. 改选来源后，确认旧来源的连接、普通按键和语音状态不能直接让新来源通过。
8. 只有公开构建且已存在小米遥控器生产连接时可自动选择小米并进入权限页；完整包存在多个实体选项时不得猜测型号或自动跳过选择页。
9. 从“设置”页重新运行向导，确认控制来源恢复为未选择，但现有受信任设备、按键映射、音频选择和正式语音配置仍保留。

预期结果：控制来源在一个页面完成，实体硬件为主、App/Web 为备用；页面只显示当前构建真正包含的能力。新配置先 staged，真实语音文字验证后才 verified；同一时间只有所选来源能点亮连接、普通按键和语音检查。

失败判定：缺少 Package 的入口仍出现、页面退回两层选择、Siri 暴露未验证 toggle、iPhone/Watch/Web 缺少 hold/toggle、选择或重跑立即覆盖正式配置、返回不回滚、未连接时提前触发权限、其他在线来源可代替通过，或完整包自动猜错实体型号。

## 用例 3：所有控制来源开启完整权限并完成学习

分别在当前构建可见的每个实体遥控器、Apple 设备 App 和网页版分支，对蓝牙、输入监控和辅助功能执行“未决定 → 拒绝 → 从系统设置恢复 → 允许”：

1. 点击每一行唯一的权限操作。
2. 拒绝权限并返回 App，确认该行仍未通过且不能继续。
3. 从页面打开正确的系统设置，允许权限，再切回 App。
4. 如系统要求重启 App，退出并重启，确认仍恢复到权限页并重新检测。
5. 三项均显示已授权后，依次点击蓝牙、输入监控和辅助功能整张卡片，确认分别打开系统设置中的蓝牙、输入监控和辅助功能隐私页。
6. 每次返回 App 后确认权限仍显示已授权，点击卡片本身没有改变状态、重新触发无序弹窗或打断现有蓝牙连接。
7. 三项权限完成后确认 staged 配置仍固定为 Fn；返回工具或控制来源页、退出未完成流程时正式快捷键不被覆盖。
8. 对“来源只支持 hold、工具使用 toggle+Fn”的组合确认开启 Fn 点按转换；toggle+右 Command 等当前硬件无法转换的组合必须明确拒绝，不能静默改键。

预期结果：每个可见来源都必须在三项权限全部实时有效后才能继续；未授权和已授权状态下整张权限卡都可进入对应系统设置；Apple 设备 App/网页版页面额外说明本地网络会在下一页通过真实连接验证；返回前台或重启后自动刷新。学习路径只捕获用户主动按下的公开键盘事件，不读取第三方工具配置。

失败判定：任一来源缺少任一权限仍通过、Apple 设备 App/网页版没有显示完整三项权限、已授权卡片无法点击、打开错误设置页、点击已授权蓝牙导致连接重建、状态不刷新、学习前即可继续、捕获不支持的修饰键仍通过，或系统权限窗口连续无序弹出。

### 正式签名改名权限连续性

1. 在独立测试账号安装正式 Developer ID 签名的旧版 `Remote Mic.app`，完成蓝牙、输入监控和辅助功能授权，并逐项完成真实功能验证。
2. 不清除 TCC、不手动移除旧权限，通过正式升级路径安装同一 Team 和 Bundle ID 的 `SayAll.app`。
3. 首次启动后检查系统设置中的三项权限，并验证蓝牙连接、实体按键和辅助功能动作。
4. 从 Onboarding 或“关于”页重新运行向导，确认权限页直接显示三项已授权，且三张卡仍可打开对应系统设置。

预期结果：正式升级前后保持 `com.hd838a.RemoteMic`、`RemoteMic` 可执行文件和相同 Developer ID designated requirement 时，仅 App 文件名或显示名从 Remote Mic/无线麦变为 SayAll/无线麦不会要求重新授权。

失败判定：同一正式代码身份升级后权限条目丢失、真实能力不可用、必须删除权限记录或重启机器才能恢复，或新包的 Bundle ID、Team ID、designated requirement 与旧包不同。

验证边界：本地 ad-hoc 包没有正式 Team ID，不能继承正式包权限，不能用于本用例的通过判定；第三方重签名包同样不在支持范围内。

## 用例 4：遥控器连接与实体按键

1. 从系统蓝牙中取消 RC003 配对，进入连接页。
2. 确认页面明确显示首次连接顺序：先长按 TV 键约 2 秒，直到遥控器底部白灯闪烁；再同时长按 Home + Menu 进入蓝牙配对。
3. 确认 App 显示等待连接且不能继续。
4. 按页面提示激活遥控器并完成系统配对，等待 App 实际连接。
5. 只连接但不按键，确认仍不能继续。
6. 确认按键卡在任何输入到达前就明确要求短按圆盘中间确定键或方向键，并明确写明不要按麦克风/语音键；不能只显示“按键功能已连接”。
7. 按下并松开麦克风/语音键，确认页面立即显示“刚才按的是语音键”和正确操作，仍不能继续；复制诊断，确认语音键计数增加、普通控制键计数仍为零、最后输入为 `voice`。
8. 按一个普通实体按键，确认纠正状态消失、页面显示已收到并允许继续；复制诊断，确认普通控制键计数增加、最后输入为 `control`。
9. 在系统蓝牙已连接、语音连接仍显示准备中的状态按普通实体键，确认页面改为“已识别实体遥控器”并允许进入音频页；保持 App 运行，确认后台继续恢复语音连接。
10. 到语音测试页按住语音键；如果语音 bridge 尚未 Ready，确认仍不能通过开始、PCM、停止和文字门禁，恢复后再完成一次真实语音。
11. 断开遥控器、重新连接后重复。

预期结果：首次连接说明完整显示且顺序明确；系统蓝牙列表中的“已连接”不能替代 App 实际连接；普通键与语音键的操作提示、即时反馈和诊断事实明确区分。必须收到生产 HID 链路验证的普通实体按键事件。该按键可以在连接页证明实体控制已识别，但不能替代后续真实语音链路验证，完成页仍要求当前语音连接可用。

失败判定：遗漏 TV 键激活或 Home + Menu 配对提示、按键名称或顺序错误、文字裁切，等待状态没有明确排除语音键、误按语音键后仍显示无响应或允许继续、诊断无法区分误按语音键与完全无输入、未收到生产遥控器按键即可继续、普通键盘能冒充遥控器、语音键误算普通按键、HID 按键已收到后仍必须重启才能继续、没有真实语音流却完成，按键被两只遥控器重复计数，或重新查找导致 App 卡死。

## 用例 4A：未完成 Onboarding 用户升级后的首次连接恢复

1. 在 `1.8.8 (100)` 或 `1.8.9 (101)` 明确开始但不完成 Onboarding，停留在遥控器页并保持 RC003 已配对。
2. 通过与用户一致的 Sparkle 更新路径升级到包含本修复的候选版，不清除向导进度。
3. 首次启动后进入 Onboarding 遥控器页，按一个普通实体按键。
4. 如果页面短暂出现“已收到实体按键”但仍显示正在查找，保持 App 运行并等待自动恢复，不执行重启。
5. 连接后按普通按键，再执行一次普通 `STREAM_START → AUDIO → STREAM_STOP` 语音输入。
6. 断开遥控器并返回该页，点击“重新查找”，确认即使此前没有可重连的 bridge 也会重新启动发现。

预期结果：实体按键已到达但 BLE 尚未 Ready 时只触发一次恢复，不因连续按键反复重连；无需重启 App 即转为已连接；普通按键和 RC003 语音基线保持正常。日志在空 bridge 恢复时出现一次 `BLE RECONNECT starting_missing_bridges`。

失败判定：状态一直停留到重启、每次按键都中断并重新建立连接、点击“重新查找”仍无新连接尝试、连接恢复后普通按键或语音失效，或稳定已连接状态被额外重连。

## 用例 4B：新配对遥控器发现与部分 HID service 恢复

1. 保持 App 停留在 Onboarding 遥控器页，从页面打开系统蓝牙设置。
2. 取消旧遥控器配对，再配对一只新的 RC003；确认系统显示已连接。
3. 不退出 App，直接切回 Onboarding，观察页面是否开始新的 discovery 并显示新遥控器。
4. 按方向、确定和音量键，确认无线麦均收到普通按键；再按语音键完成一次普通 `STREAM_START → AUDIO → STREAM_STOP`。
5. 如同时保留 RC001 与 RC003，交替按两只遥控器，确认各自只驱动自己的配置。
6. 检查日志：允许出现某个旧 service 写入失败，但当前安全设备应出现 `power_suppressed=true suppression_scope=locations=`，且不再因 `matched=2 applied=1` 拒绝全部 HID。
7. 按一次已映射的电源键，确认只执行配置动作且系统不锁屏、不弹关机确认。
8. 制造按键监听失败或撤销权限，确认“等待实体按键”卡片显示生产 HID 错误；恢复条件后点击“重新检测按键”，无需重启 App 即重新建立监听。

预期结果：从系统设置返回后无需重启 App 即发现新设备并重建 HID；部分失败只隔离不安全 Location，安全遥控器普通按键继续工作，电源键保护保持有效；按键失败原因和重试入口在当前页可见。

失败判定：仍需重启才能显示、BLE Ready 后普通按键无响应、安全设备也被全局拒绝、失败设备仍被 App 接管，或出现锁屏/关机系统动作。

## 用例 4B-1：未绑定遥控器的首份 HID 报告

1. 使用新的 macOS 测试用户或隔离偏好域启动未完成 Onboarding 的候选版，确保遥控器 Profile 尚无 HID fingerprint。
2. 连接一只 RC001 或 RC003，确认 BLE Ready、输入监控和辅助功能均正常。
3. 检查日志出现 `HID DEVICE probing mode=monitored`，且在按键前不会因为系统枚举顺序直接绑定 Profile。
4. 短按方向键或 OK 键，确认日志依次出现 `HID CONNECTED mode=probed`、`HID REPORT accepted` 和 `HID EDGE pressed=`，页面立即显示已收到按键并允许继续。
5. 点击“重新检测按键”、断开后重连并重复，确认不再持续出现 `discovery_waiting_for_report` 且无需重启 App。
6. 同时连接两只尚未绑定的遥控器，先按第二只，再按第一只；确认第一份真实报告决定对应 Profile，随后新的 discovery 仍能识别剩余遥控器，两只设备不会重复执行同一动作。
7. 按电源键，确认只执行配置动作且 Mac 不锁屏、不弹关机确认。

预期结果：discovery 会以非独占模式探测所有安全候选，首份真实报告选择实际操作的设备，不再形成“等待报告后才打开设备”的闭环；双遥控器隔离、电源键保护和首按不丢失保持不变。

失败判定：日志只有重复 `HID DEVICE deferred reason=discovery_waiting_for_report`、系统响应按键但 App 无任何 `HID REPORT`、系统枚举的第一只遥控器错误抢占 Profile、首个按键被消耗、两只遥控器重复执行，或电源键触发系统动作。

## 用例 4B-2：第三方输入工具占用 HID

1. 在没有第三方 HID 工具接管遥控器的环境中完成用例 4B-1，确认普通按键可被发现。
2. 安装并运行 Karabiner-Elements，在“设备”中找到“小米蓝牙语音遥控器”，开启该设备的 “Modify events”。重新进入 Onboarding 遥控器页并点击重新检测。
3. 确认恢复卡标题显示“遥控器被其他输入工具占用”，详情给出该工具的处理步骤，按钮仍为“重新检测按键”；不得只显示“还没有收到控制按键”或泛化的权限失败。日志出现 `reason=exclusive_access` 和 `karabiner_installed=true`。
4. 关闭 Karabiner-Elements 中该设备的 “Modify events”，或将该设备设为 “Ignore”，回到 SayAll 后点击重新检测。
5. 确认无需重启 App 即可出现 `HID DEVICE probing`、`HID CONNECTED` 和真实 `HID REPORT`，普通按键可以继续 Onboarding。
6. 在 Karabiner-Elements 已安装但没有管理该遥控器的环境中重复，确认不会因为“已安装”本身阻止正常连接。
7. 使用其他 HID 映射工具占用设备，确认显示通用占用提示，不把根因错误归因于 Karabiner-Elements。

预期结果：只有真实 `kIOReturnExclusiveAccess` 才触发第三方占用提示；Karabiner-Elements 安装状态只决定是否补充专项操作步骤，关闭占用后可以通过重新检测恢复。

失败判定：没有区分独占错误、把 Karabiner 安装误判为正在占用、要求重启 App、仍显示权限错误，或关闭 “Modify events” 后无法恢复。

## 用例 4C：手机 App（iOS / Android）与无手机网页版

### iOS App

1. 选择“使用手机 App”，进入连接页并检查 App Store 和 Android 下载入口。
2. 完整构建确认右栏显示当前监听周期的动态配对二维码；公开构建确认右栏显示随包交付的 App Store 下载二维码（见“iPhone 右栏 App Store 下载二维码回归”）。保持 iOS App 在前台并扫描二维码，核对校验码并在 Mac 批准首次连接。
3. 只连接不按键，确认不能继续；在 iPhone 遥控器按一个普通按键后才允许继续。
4. 断开并重新连接，确认无需重启 Mac App；同时保持实体遥控器在线，确认实体按键不能代替 iPhone 通过。
5. 拒绝 iPhone 相机权限或让二维码过期，确认 iPhone 仍自动使用 Nearby/Bonjour 发现，不要求开关 Wi-Fi 或重启手机。

### Android App

1. 从“下载 Android App”打开蒲公英正式页面并安装当前构建；记录 APK 版本。
2. 在“电脑”页选择这台 Mac，或扫描与 iOS 共用的动态连接二维码；核对两位码并在 Mac 批准首次连接。
3. 只连接不按键，确认不能继续；在 Android 按一个普通控制键后确认按键门禁；测试触控移动、单击、拖动和断线释放。
4. 确认 Android 不出现语音入口，也不能完成语音测试或完成页；详细步骤见 [AndroidAppConnection.md](AndroidAppConnection.md)。

### 没有手机的网页版

1. 使用本地测试包前先确认 Bundle 已包含发布流程注入的 Web Relay 配置；选择“使用网页版”，确认右栏生成二维码；用手机 Safari 扫码，点击连接 Mac，并在 Mac 批准本次连接。
2. 只建立网页连接不按键，确认不能继续；在网页版按一个普通按键后才允许继续。
3. 关闭浏览器页面后重新生成二维码并重连，确认无需重启 Mac App。
4. 同时保持手机 App 或实体遥控器在线，确认它们的按键不能代替网页版通过。

预期结果：iOS 与 Android 使用同一个邀请格式；iOS 优先使用二维码中的局域网地址直连当前 Mac 监听周期，失败时自动回退 Nearby/Bonjour；Android 的端点选择与回退必须以真机结果为证据，不能由 Mac 源码推断；网页版使用真实 WSS 会话。连接和普通按键都来自当前所选方式。没有手机 App 的用户不需要安装 App 即可继续，但不能跳过真实连接。

失败判定：Android 无法解析共享二维码、出现第二套配对码、Android 被写成支持语音；iOS 二维码无法生成或扫码失败后不再自动发现；页面要求必须有 iPhone；只显示已连接即可继续；其他来源按键误通过；首次批准无反馈；断连后只能重启恢复；或网页版另开 Sheet/Popover 才能完成主要步骤，均不通过。

## 用例 5：音频回环设备选择

1. 同时安装 MiRemoteV 2ch 和 BlackHole 2ch，进入音频页并点击重新检查。
2. 确认页面只展示 MiRemoteV 2ch 和 BlackHole 2ch；蓝牙扬声器、Beosound 和其他普通系统输出不会成为 Onboarding 选项。
3. 分别选中 MiRemoteV 2ch 与 BlackHole 2ch，确认两者都能满足设备选择门禁；实体遥控器路径仍需等待所选设备音频输出就绪。
4. 保持主设置中选中 Beosound、蓝牙扬声器或其他普通设备，确认向导要求改选受支持虚拟音频设备且不能继续。
5. iPhone App 和网页版分别选中 MiRemoteV 2ch 与 BlackHole 2ch；不开始手机语音，确认页面说明“语音开始时连接音频”并允许进入真实语音测试，而不是要求先说一次话。
6. 将当前选中的受支持设备删除或停用，再点击重新检查，确认实体、iPhone 和网页三条路径都不能继续；改选仍存在的另一种受支持设备后恢复。
7. 停留在本页切换到音频驱动安装或系统工具，重新启用虚拟音频设备后直接切回无线麦，不点击按钮，确认页面自动刷新。
8. 明确区分两端配置：本页选择 `MiRemoteV 2ch` 或 `BlackHole 2ch` 只代表 SayAll 把遥控器/手机声音输出到该设备；随后还必须在Typeless 或其他语音工具自己的设置中，把同一个设备选为麦克风。本页选择成功不得被描述为已经修改第三方工具麦克风。
9. 对 MiRemoteV 2ch 分别把 input/output scope 主声道设为 `mute=1 / volume=0` 和 `mute=0 / volume=0.19`，再开始测试音或真实语音；确认 SayAll 只对该受支持虚拟设备自动解除静音并把低于 `0.2` 的音量恢复为 `1.0`。重复设置为 `volume=0.20` 和 `0.25`，确认 SayAll 不覆盖阈值及以上音量。若使用测试命令，必须先保存原值并在测试结束后读回确认已恢复。
10. 对不公开 mute/volume 属性的受支持虚拟设备，确认属性状态记录为 `unknown`，设备不会仅因此被错误拒绝；对普通扬声器、实体麦克风和未知设备，确认 SayAll 不写入其静音或音量属性。
11. 断开所选实体遥控器的语音连接，但保持普通按键 HID 可用，重新进入音频页。确认页面自动准备已选中的受支持设备，第三项「音频输出正常」自动勾选，不需要点击「重试音频设置」；复制诊断确认 `audio_output_ready=true`、`audio_gate=ready_required`、`failure=none`。离开音频页后确认输出被释放；重新进入时再次自动准备。若自动配置失败，确认原有恢复卡和「重试音频设置」出现，并且点击后真的发起配置，不再空操作。

预期结果：三条路径都要求 MiRemoteV 2ch 或 BlackHole 2ch 存在且被实际选中。明确静音或音量低于 `0.2` 的受支持虚拟设备在配置或语音开始前自动恢复，阈值及以上音量不变；无法恢复时设备不能被标为 Ready。实体遥控器还要求持续音频输出就绪，但页面进入时必须自动准备所选设备，不能要求用户先点一次重试；iPhone/网页版使用按需输出，手机开始语音时才连接所选虚拟设备，并由下一步的真实声音、停止和文字测试确认完整链路。

失败判定：BlackHole 2ch 无法选择或继续、Beosound/扬声器等普通设备可以通过、受支持设备未选择或已失效仍可继续、实体遥控器输出未就绪仍继续、音频页进入后不自动准备而要求用户先点重试、点击「重试音频设置」没有产生新的 `AUDIO CONFIGURE`、iPhone/网页版必须先开始一次语音才能离开音频页、静音/低音量修复后仍被报告为 Ready、`volume>=0.2` 被覆盖、普通实体设备的静音/音量被修改，或向导修改/删除用户主设置中的其他音频设备。

## 用例 6：真实端到端语音文字

对Typeless 和其他工具分别执行，并分别使用实体遥控器、iPhone App 和网页版：

1. 从音频页进入语音测试页，确认出现不可忽略的“输入工具还必须选择同一个麦克风”检查卡。卡片必须同时显示 SayAll 当前选择的设备和语音工具名称，并明确说明 SayAll 音频页不会修改第三方工具设置。
2. 确认输入框附近显示“调整音量”说明和 0–1000% 滑块，步长 20%；100% 表示原始音量，调高会同时放大人声和环境噪声。
3. 先保持当前值说一句正常音量的话，再把音量调到 200–400%，说一句小声或气声的话；确认滑块值变化后立即用于下一次语音，不需要离开页面或重启音频。
4. 切到设置页“连接与语音”，确认同一个音量值同步显示（两处渲染的是同一个 `OutputVolumeSlider`），改动任一侧另一侧立刻跟随。
5. 打开「音频 MIDI 设置」确认 SayAll 设备的自身音量仍为 100%：滑块只改送往语音工具的样本幅度，不改写虚拟声卡的设备音量。
6. 核对快捷键、触发方式和音频设备。
7. 打开所选语音工具的公开设置界面，把语音识别键和麦克风设为卡片显示的值，再逐项勾选用户确认。切换语音工具或返回音频页改选设备后，原确认必须自动失效；未重新确认时，即使文字测试通过也不能继续。
8. 确认语音输入工具可以接收测试音频。
9. 不点击输入框，确认光标已经位于输入框内；光标与占位符的文字起点应对齐。
10. 按本次来源与 Binding 的真实语义开始语音：hold 模式按住并在说完后松开，toggle 模式按一次开始、再次按一次停止；说“无线麦已经连接成功”。
11. 切换到另一个 App，再返回无线麦；不点击输入框，重复一次语音输入。
12. 点击“重新测试文字输入”，不再手动点击输入框，重复一次语音输入。
13. 观察实时检查：语音键完整按下并松开、收到所选来源真实声音、当前选择的音频回环设备正常、文字出现。
14. 保持另一种控制方式同时在线并发起语音，确认不能替当前所选方式点亮开始、样本或结束检查。
15. 分别制造以下失败：只触发会话但不产生音频、音频设备失效、开始后不松开、没有文字上屏。
16. 完成一次有开始、PCM 和松开结束但没有文字的语音会话，然后直接用 Mac 键盘在输入框中键入或粘贴文字；确认“文字已经出现”仍未通过，并提示重新测试语音输入。
17. 不点击重试直接开始下一次真实语音；确认新会话开始时旧的手动文字被清空，真实语音写入后才能继续。
18. 在语音过程中确认输入框出现临时文字后松开语音键；预期输入框仍保留这段文字，输入法临时组合态被提交为普通文字，不需要按回车或再次点击输入框，且“继续”可以按正常流程判断。
19. 对Typeless 和其他工具重复第 14–16 步；若任一工具无法继续，记录故障时间和 `runtime.log`。日志允许记录无线麦自身 PID 以区分实例，但不得包含输入事件来源 PID、键码、输入文字或前台 App。
20. 使用“活动监视器”记录无线麦进程 CPU，在语音测试页可见、完成向导后的设置页可见、设置窗口打开后再关闭三种状态下，各执行一次至少 30 秒的连续真实语音。
21. 分别记录三种状态的平均 CPU、峰值 CPU、音频批次数、样本数和 `enqueue_failures`；如果仍持续接近占满一个 CPU 核心，再采集同一时段的 Time Profiler 调用树。
22. 完成一次“开始、PCM、松开结束均正常但没有文字”的会话，确认松开后的 10 秒等待窗口内不显示终态失败；窗口结束后只出现一个原因，不再依次出现 `voice.no_samples → voice.session_not_ended → voice.no_transcript`。
23. 在每个 Onboarding 步骤进入、通过、阻断、重试、恢复和完成时检查 `runtime.log` 已实时出现对应的 `ONBOARDING STEP` 或 `ONBOARDING EVENT`；再复制 Onboarding 诊断，确认剪贴板和日志都包含同一份 `diagnostic_schema=3` 摘要。日志中应出现 `ONBOARDING DIAGNOSTICS BEGIN`、逐行 `FIELD` 和 `END`，当前 attempt 包含 App/Build/系统完整身份、`voice_attempt`、`voice_trigger_path`、输入框焦点丢失次数/维度/恢复/截止状态、首样本延迟、会话时长、文字等待时长，以及 `voice_audio_generation`、音频路线、收到/调度/实际播放/中断/pending 样本、入队失败、所选/实际设备稳定类型和绑定状态。
24. 制造一次中间瞬时失焦但十秒截止前已恢复的会话，确认不会被归类为 `voice.input_target_focus_lost`；截止时仍失焦才允许使用该失败码。
25. 制造一次 SayAll 音频完整送达、焦点稳定但没有文字的会话，确认日志为 `voice.external_tool_no_commit`、`voice_probable_cause_confirmed=false`、`voice_external_tool_microphone_observable=false`，并把 `microphone_matches_selected_device` 列为首个检查项。
26. 制造入队失败、实际设备绑定错误、播放中断和截止时仍 pending，分别确认归类为 `voice.audio_delivery_failed`，且不会被第三方工具失败覆盖；正常排空中的 pending 不得在十秒截止前提前失败。
27. 快速连续执行两次语音，确认第二次的 `voice_audio_generation` 不同，上一会话迟到的播放完成/中断数量不会进入第二次。

预期结果：首次进入、从其他 App 返回以及点击重试后，原生 `NSTextView` 都由当前窗口确认成为 `firstResponder`；无需额外点击即可让所选语音工具写入文字。只有当前所选来源的会话开始、PCM 样本数量大于零、松开后会话结束、所选 MiRemoteV 2ch 或 BlackHole 2ch 有效、单次 attempt 进入 `passed` 且文字由语音工具写入时才允许继续。进行中的正常阶段不写失败历史，每次 attempt 只产生一个 `passed` 或 `failed` 终态。每次会话的首个非空音频批次即可点亮样本检查，后续批次不会造成约 60 Hz 的整棵设置视图无效化；连续语音期间进程 CPU 不应再持续接近占满一个核心。只有确认来自 HID 系统且无用户进程来源的物理 `keyDown` 会标记手动输入。合成、combined/private、未知来源或缺少 CGEvent 的文字全部 fail-open。无线麦不读取第三方语音工具内部状态，也不记录音频内容、输入框文字或长度、输入事件来源 PID、键码、蓝牙地址、设备 UID 或前台 App。

补充运行状态与配对切换检查：

28. 对 Vokie 和 Typeless 分别关闭目标 App，再返回语音测试页；确认 SayAll 尝试在后台打开目标 App，并显示可理解的运行状态提示。若自动启动失败或目标仍未运行，页面阻止完成并提供“重新打开”；启动后状态应自动刷新，随后仍必须通过真实语音会话和文字确认。
29. 在支持的控制来源上切换 hold/toggle；确认旧试用 Binding 被恢复，新的配对摘要和无线麦 Fn/点按转换状态同步，继续按钮按当前状态重新计算。
30. 选择 Typeless 或 Vokie 后进入语音测试页；确认 SayAll 尝试后台启动目标 App，但不抢走输入框焦点。自动拉起失败、状态未知或目标 App 仍未运行时，页面提供“重新打开”并阻止完成；目标运行后门禁自动恢复。

补充失败判定：语音键松开后已经显示的文字消失，或必须按回车/再次点击输入框才能保留文字，均视为失败；目标 Vokie/Typeless 未运行时没有主动拉起、拉起失败后仍允许完成，或没有提供“重新打开”，均视为失败。

自动化兼容门禁：Onboarding 文字监听必须保持 macOS 13 可编译，Intel Ventura Release 构建不得使用仅 macOS 14 可用的双参数 `onChange` 重载。

失败判定：没有显示双端配置区别、未确认第三方工具麦克风仍能继续、切换工具/设备后旧确认仍有效、把用户勾选伪装成自动检测、页面显示焦点边框但 `NSWindow.firstResponder` 不是当前输入框、返回 App 或重试后必须再次手动点击、光标与占位符错位、只有 `STREAM_START` 就通过、没有语音文字仍通过、终态失败后迟到文字绕过新 attempt 直接继续、一次 attempt 写入多个失败、瞬时失焦恢复仍误报为持续失焦、正常 pending 被提前判失败、连续 generation 计数串线、键盘输入可以点亮文字检查、任一真实语音工具的文字被误判为手输、未知来源被强制阻塞、松开后仍在收音、连续语音期间 CPU 仍稳定接近占满一个核心、文字出现在其他窗口却误判，或日志包含音频内容、测试文字或长度、输入事件来源 PID、键码、设备 UID/自定义名称或前台 App。

## 用例 7：三个普通按键与完成

1. 在按键页使用当前所选控制方式重复按同一个普通按键三次。
2. 确认只算一个已体验按键且不能继续。
3. 再按两个不同普通按键。
4. 进入完成页，点击“打开无线麦”。
5. 确认进入当前侧边栏第一项（当前顺序为“按键”）；退出并重启不再出现向导。调整侧边栏顺序后，此处应自动进入调整后的第一项，而不是固定进入某个页面。
6. 在主面板记录当前语音输出设备、按键映射、Dock、启动和预发布更新设置。
7. 在“关于”页点击“重新运行设置向导”，确认立即回到欢迎页，重启后仍处于向导。
8. 重新完成向导并返回主面板，确认第 6 步记录的现有设置仍保留。
9. 再运行三次流程，在完成页分别撤销当前分支必要权限、断开实体遥控器/iPhone/网页版、停用所选音频输出，确认“打开无线麦”立即禁用；恢复对应实时条件后按钮自动可用。
10. 停留在完成页退出并重启 App；确认不会因之前语音/三个按键的视图临时状态清零而永久卡死，但当前分支权限、控制连接和音频仍必须有效。
11. iPhone/网页版完成真实语音后保持手机语音已停止，确认按需音频已经释放时“打开无线麦”仍可点击；移除所选音频设备后按钮必须立即禁用。

预期结果：“关于”页明确说明重新运行只用于复查权限、控制方式、语音输出设备和语音输入，不会清除现有连接、按键映射或其他设置；最终进入主界面前再次确认当前分支权限、控制连接和音频仍可用。

失败判定：重复同一按键可通过、语音键被计入、运行时已经失效仍能完成、视图重建后无恢复路径、完成按钮不进入设置、完成版本未保存、重新运行仍可绕过向导，或重新运行后现有用户配置丢失。

补充检查：普通按键页必须忽略已有映射。先在设置中为一个方向键配置单击、双击或长按动作，再从“关于”重新运行 Onboarding；进入普通按键页后按下该键，确认只点亮本次普通按键观察，不执行原动作，也不读取或覆盖原配置。分别对小米、苹果、Chromecast、iPhone/Apple Watch 和 Web 分支检查；重复同一键仍只计一次。

补充检查：实体遥控器已连接但普通按键无事件时，在密码输入或安全键盘应用保持安全输入开启约 3 秒，确认页面显示“系统安全输入可能影响遥控器按键”及“重新检测”，不显示进程、PID 或内部术语。退出该应用后点击“重新检测”，确认 HID 重新应用；安全输入释放后仍必须收到真实普通按键才能继续。iPhone/Apple Watch 和 Web 分支不显示该提示。

## 用例 8：布局、语言与稳定功能回归

- [ ] 中文与英文在 `1020 × 772` 下逐页检查，无文字或按钮裁切，无意外窗口尺寸变化。
- [ ] 英文工具卡使用 Voice Input Tool、Vokie 和 Typeless。
- [ ] 使用生产离屏入口分别设置 `REMOTE_MIC_ONBOARDING_SCREENSHOT_LANGUAGE=zh-Hans` 与 `en`，两种语言均生成浅色、深色的适用页面集合；重点检查连接页恢复操作、输入工具卡与四个步骤、自动切换输入法卡片（未保存设置时默认开启且目标为当前输入法、显式关闭、展开列表、缺少目标、目标不可用）、语音测试确认卡、输入框、增益滑块和底部导航全部可见。
- [ ] 逐页检查普通用户可见的标题、正文、状态卡、按钮、提示、错误信息和帮助文案，只描述当前状态、实际影响与下一步操作，不出现“待真机验证”“需要兼容性验收”“待回归”“自动化/CI 已通过”“候选实现”“开发中”“验证中”等研发、测试或内部验收用语。
- [ ] 未完成真实环境验收的能力未显示为支持、推荐或可正常使用；已经公开但当前不可用的能力只显示用户能理解的“暂不支持”“暂时无法使用”及可执行的替代方案或后续操作，技术原因码和验收状态仅保留在日志、复制诊断和内部验证证据中。
- [ ] 按下方生产页面与场景清单检查本次适用的完整或定向集合，确认没有遗漏、重复或多余文件。正常状态页面在 `1020 × 772` 下完整可见；右栏视觉内容统一下移，底部提示、继续按钮和主要修复动作不得裁切。
- [ ] 所有中文文字最终显示字号不低于 12pt。
- [ ] 浅色、深色、降低透明度和增强对比度下内容可读。
- [ ] 语音测试输入框在浅色、深色下的占位符字体、光标和正文起点对齐，中文字号不低于 12pt。
- [ ] 各工具的第 3 项均显示“去除系统 Fn 占用”、当前公开状态和打开键盘设置按钮；截图模式只渲染状态，不修改系统设置。
- [ ] 输入工具页不显示快捷键配置来源、学习路径或 Command/Option 选择；固定排序和卡片说明在浅色/深色下完整可读。
- [ ] 浅色模式左右均为浅色体系；深色模式左右均为深色体系，不出现黑白分栏。
- [ ] 键盘 Tab、Return、Space 和 VoiceOver 可到达选择卡、权限按钮、返回与继续。
- [ ] 完成后依次打开连接与语音、按键映射、统计、设置，确认权限与隐私、通用、诊断与日志区、页头、主要控件和滚动正常。
- [ ] RC003 普通 `STREAM_START → AUDIO → STREAM_STOP` 语音基线正常。
- [ ] 设置页可见、设置窗口关闭和 Onboarding 语音测试页三种状态的 30 秒连续语音 CPU 已记录，且不再持续接近占满一个核心。
- [ ] 普通按键默认动作、自定义快捷键、双击、长按和多遥控器行为未变化。
- [ ] 菜单栏状态、Sparkle 更新和“启动时自动打开主面板”在已完成用户中保持原行为。

### 英文文案回归（2026-10-03）

- [ ] 英文使用 `voice button`、`voice typing app`、`Up Arrow` 和 `Single Press`；实体按键操作不写成鼠标 click。
- [ ] 按住与按一次两种语音模式分别检查恢复提示。提示引用页面当前操作指引，不强制要求另一种模式。
- [ ] iPhone、Apple Watch 与 Web 首次连接批准弹窗的标题、正文、按钮和校验码辅助功能标签跟随 App 语言。分别检查允许、拒绝、停止等待；确认可信设备保存规则不变。
- [ ] Reflections 的删除当前应用操作显示 `Delete History for This App`；它只删除该应用的历史。单条历史数量显示 `1 entry`，多条显示 `entries`。导出录音的默认文件名跟随 App 语言。
- [ ] macOS 蓝牙与本地网络用途说明覆盖支持的设备；Apple Remote 系统授权说明按系统语言显示。系统权限授权仍需现场检查。

本次改动只修正文案及语言选择。离屏入口使用隔离偏好；其截图和流程自动化不证明真实连接、音频或第三方工具文字上屏成功。

## 生产页面与场景清单

页面以 `Sources/RemoteMic/OnboardingScreenshotRenderer.swift` 的 `pages(for:)` 为来源。执行前从该函数提取步骤和输出名称，按当前 Commit 自动计数并与实际 PNG 文件名集合核对；不能只比较总数。当前页面对应如下，代码增删时同步此表。

| 页面步骤 | 输出文件 |
| --- | --- |
| welcome | `01-welcome.png` |
| remoteAvailability | `02-control-source.png` |
| permissions | `03-permissions.png` |
| remote | `04-remote.png` |
| audio | `05-audio.png` |
| voiceTool | `06-voice-tool.png` |
| voiceTest | `07-voice-test.png` |
| controls | `08-controls.png` |
| complete | `09-complete.png` |

| 矩阵维度 | 适用集合 |
| --- | --- |
| 来源 | 公开包：xiaomi_remote，并用 `REMOTE_MIC_ONBOARDING_SCREENSHOT_REMOTE_MODEL=rc001|rc003` 区分所选型号；完整包另含 siri_remote 的 generation_6 / generation_7、chromecast_remote、apple_companion、web_remote；以实际 Package 能力为准；Siri 是否显示只看构建是否包含实现，组件是否安装只决定语音测试页是否显示安装入口 |
| 语言 | zh-Hans、en |
| 外观 | light、dark |
| 工具附加状态 | 五种工具、右栏四步、可观察的安装/运行状态、Fn 占用、Vokie partial/failed；只用生产入口支持的状态注入，不能把不支持的注入写为通过 |
| 来源附加状态 | 更多方式折叠/展开、连接恢复、误按语音键、Siri 组件已安装/未安装、会员试用完成提示及当前变更影响的状态 |

`apple_companion` 的静态下载态同时覆盖 App Store 二维码、Android 下载入口和 Android 当前仅支持按键与触控的说明；动态连接态使用 iOS/Android 共用的邀请，不新增第二个 Android 二维码状态。

基础数量为各启用来源的页面数总和 × 语言数 × 外观数。附加状态单独列出并去重，不混入基础数量。完整验证覆盖整张矩阵；定向验证在 PR 列出受影响单元和排除理由，并核对完整清单未改变。逐文件记录格式、像素尺寸、SHA-256、Commit、来源、语言、外观和状态。

规则调整本身不代表重新完成产品验收。下方带日期的截图记录只证明当时 Commit 和环境。

## 用例 9：锁屏离屏截图隐藏入口

1. 保持 Mac 锁屏或不依赖当前屏幕读取权限。
2. 使用生产隐藏入口构建一次 App，并通过 `REMOTE_MIC_ONBOARDING_SCREENSHOT_DIR`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_APPEARANCE=light|dark` 生成截图；第 2 页为 `02-control-source.png`，第 6 页为 `06-voice-tool.png`。
3. 公开构建设置 `REMOTE_MIC_ONBOARDING_SCREENSHOT_CONTROL_SOURCE=xiaomi_remote`，按生产页面清单生成适用语言和外观集合；需要指定小米型号真机图时设置 `REMOTE_MIC_ONBOARDING_SCREENSHOT_REMOTE_MODEL=rc001|rc003`。
4. 包含 Siri 的截图构建用 `REMOTE_MIC_ONBOARDING_SCREENSHOT_SIRI_COMPONENT_INSTALLED=1|0` 注入系统 helper 组件存在/缺失；组件缺失不得隐藏来源，只影响语音测试页的“安装组件”状态。可用 `REMOTE_MIC_ONBOARDING_SCREENSHOT_SIRI_REMOTE_TRIAL=1` 渲染非会员临时启用的完成提示；这些值仅用于隔离截图，不写入系统。完整 Package 构建分别设置 `REMOTE_MIC_ONBOARDING_SCREENSHOT_CONTROL_SOURCE=xiaomi_remote|siri_remote|chromecast_remote|apple_companion|web_remote`；Apple 来源再用 `REMOTE_MIC_ONBOARDING_SCREENSHOT_APPLE_REMOTE_GENERATION=generation_6|generation_7` 分开生成。按本次构建实际支持的来源、语言和外观生成完整集合，数量由清单推导。
5. 对输入工具页额外覆盖“语音输入工具”、Typeless、Vokie，以及 available/not-installed/unknown；每个工具用 `REMOTE_MIC_ONBOARDING_SCREENSHOT_GUIDE_STEP=0...3` 覆盖右栏四项步骤，Vokie 必须分别生成浅色/深色步骤截图。“语音输入工具”另覆盖未设置自动切换字段的默认态（默认开启且目标为当前输入法）、`REMOTE_MIC_ONBOARDING_SCREENSHOT_AUTO_INPUT_SOURCE=off|on|missing|unavailable`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_AUTO_INPUT_LIST=expanded` 和 `REMOTE_MIC_ONBOARDING_SCREENSHOT_AUTO_INPUT_RESTORE=off`，检查展开目标列表与警告同时出现时仍不裁切。语音测试页另覆盖 Vokie/Typeless 未运行与运行中状态。引导图放大层用 `REMOTE_MIC_ONBOARDING_SCREENSHOT_GUIDE_ZOOM=<资源名>` 单独出图，横版与竖版各一组。
6. 分别覆盖当前可见工具，确认固定排序、单行卡片标题、Fn staged 配置和右栏步骤无裁切。
7. 对旧正式配置设置 `REMOTE_MIC_ONBOARDING_SCREENSHOT_VOICE_KEY_MODE=left_command|right_command|right_option`，确认重新运行不会在欢迎或工具选择时立即覆盖；旧 Fn-only 迁移提示不得再被当作现行配置规则。
8. 逐张用图像查看工具检查窗口 chrome、标题、导航、状态卡、右栏、裁切、对比度和中文字号，并在执行前后核对用户正式 Onboarding 进度未变化。
   - 连接失败卡必须完整显示在底部导航上方；重点检查 Chromecast 浅色/深色 `04-remote.png`。
   - 连接失败说明必须只指向当前来源；实体遥控器、Apple 设备和网页版不得互相混写。
   - 实体遥控器按键卡只显示用户可执行的操作，不显示“监听状态”或“按键映射未启用”等内部状态。
9. 不设置截图环境变量正常启动 App，确认不会显示截图入口、额外窗口或调试菜单。

预期结果：锁屏状态仍能从生产 `OnboardingView` 生成全部页面；每张为有效 PNG、像素尺寸有效并记录 SHA-256；浅色和深色分别保持一致视觉体系；公开包与完整包入口严格按编译能力区分；隐藏入口不修改正式偏好，也不影响正常启动。

失败判定：依赖屏幕录制权限、输出设计稿或重绘图、缺少任一页面、左右黑白分栏、正式向导进度变化，或普通用户能在界面中发现截图入口。

当前完整包截图记录（2026-09-23）：使用包含小米遥控器、Siri Remote、Chromecast 遥控器、iPhone / Apple Watch App 与 Web 遥控器入口的生产 `OnboardingView` 隐藏离屏入口，为五个来源分别生成浅色和深色各 9 张，共 90 张。输出目录为 `历史截图证据已按仓库清理规则移出`；每张 PNG 均为 `2040 × 1608`，按文件名排序后对逐文件 SHA-256 清单再次计算得到组合 SHA-256 `53982846f8d396a8cb3ad6ff0987c2b43e4c736169bd8d65b6a6fc74c3a96938`。90 张图片已逐张查看窗口 chrome、标题、阶段导航、状态卡、右栏、底部导航、裁切、对比度和中文字号；同时重点复核 Chromecast 浅色/深色 `05-remote.png`、来源专属恢复文案、Apple Watch 状态、Web 二维码内容、权限说明和普通用户页面中的内部测试术语，静态页面检查通过。该记录只证明本次构建的静态布局、外观和文案，不替代 TCC 权限弹窗与恢复、真实遥控器、iPhone / Apple Watch Nearby、Web WSS、MiRemoteV / BlackHole 音频、第三方输入工具快捷键与运行状态，以及松开语音键后文字真实保留在输入框中的现场验收。

当前公开构建增益布局复核记录（2026-09-24）：使用公开能力构建的生产 `OnboardingView` 隐藏离屏入口生成小米遥控器分支浅色/深色各 9 张，共 18 张。输出目录为 `Screenshots/design-drafts/onboarding-tool-binding-fixes/ui-audit-light-2` 与 `ui-audit-dark-2`；每张 PNG 均为 `2040 × 1608`，逐张检查了标题、阶段导航、左侧内容、右栏真实遥控器图片、继续按钮、底部提示、浅深色对比度和中文字号，重点确认语音测试页的输入框、增益说明、滑块、当前 dB 值及底部导航均未裁切；欢迎页中文标题也已调整为自然两行，避免孤立单字。按文件名排序后的 SHA-256 清单组合哈希为 `c169997869333b24884a282c59122c3f0e19e5a6a28f2b64a27516799f5e50f3`。该记录仍不替代真实遥控器、权限、音频和第三方输入工具文字上屏验收。

RC001 真机图切换复核记录（2026-11-14）：生产公开包 `2.0.0 (320)` 使用 `OnboardingScreenshotRenderer`，设置 `REMOTE_MIC_ONBOARDING_SCREENSHOT_REMOTE_MODEL=rc001`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_CONTROL_SOURCE=xiaomi_remote`，生成简体中文浅色/深色各 9 张。窗口内容为 `1020 × 772`，每张 PNG 为 `2040 × 1600`；逐张检查了 `02-control-source.png` 的来源卡缩略图和 `04-remote.png` 的右栏主图，确认显示 RC001 的红色电源键、无外圈麦克风键和底部 NFC 标识，标题、导航、状态卡、裁切、对比度和中文字号正常。浅色 `02-control-source.png` / `04-remote.png` 的 SHA-256 分别为 `77729d1c8cb470471e653a25f292074d581997f3b385251ff514c8ee4eabfb8a` / `6a18d05fecd5d8e12570fde1756c0edd7702baefc623587910b394790def036e`；深色分别为 `d4ba71e150cd2c73cf22357b6ed16420500f1124154f760a09f1a985f979dee9` / `1591385015f1436efdbee13d3a588e41d84ac6ed732a82adbf487909c0290871`。RC003 基线继续显示描边电源键与麦克风外圈，浅色 `04-remote.png` 的 SHA-256 为 `6839b2c9089451e7c7b5e6771a2bc4cdc25dba949915b094aee04731a74c89ec`。截图字节保存在仓库外持久证据目录，PR 附件待补；该记录只证明静态 UI，真实 RC001/RC003 连接后的 DIS 型号识别与图片切换仍需现场验收。

同型号第二只遥控器按键校验修复记录（2026-12-04）：RC001 系列存在 RC001-PM 与 RC001-MS 两只实体遥控器，型号目录都把 DIS `RC001` 归入同一个 `rc001` 型号。原实现在遥控器步骤除了按型号匹配（`OnboardingXiaomiEventPolicy.disposition`）之外，还要求按键必须来自 `profileID(forXiaomiModel:)` 返回的第一个档案；第二只同型号遥控器的按键会被静默忽略，遥控器步骤无法通过。本次改为 `OnboardingXiaomiEventPolicy.acceptsConfirmedButton`：小米来源接受任意已确认的同型号档案（型号匹配由 disposition 保证），其他控制来源保持原有「必须是该型号主档案」的限制，并新增 `ONBOARDING REMOTE_INPUT accepted=same_model_secondary_profile` 日志。同一修复还覆盖语音测试的两处「第一个档案」假设：向导不再在遥控器步骤后把选中档案强制切回该型号第一个档案（当前选中同型号档案时保持不变），语音会话按型号采纳（`acceptsVoiceSessionProfile`），同型号第二只遥控器的语音测试不再被判为来源不一致。验证分类：流程/能力门禁变化。自动化：`OnboardingFlowTests` 通过（新增用例覆盖按键主档案、同型号第二档案、无档案、非小米来源，以及语音会话主型号、异型号、无档案、无所选型号）；全量公开测试 1777 项 / 129 套件通过；`swift build --disable-keychain` 通过；`verify-repository-governance.sh` 与 `check-repository-boundaries.sh` 通过。页面布局与文案未变，本次只改按键与语音校验逻辑，未重新出图；真实两只同型号遥控器分别通过遥控器步骤与语音测试的现场验收待完成，需在测试包上分别用两只遥控器执行。

历史候选截图记录（2026-08-31，非当前门禁结果）：实体遥控器浅色/深色各 9 张，iPhone App 浅色/深色各 10 张，网页版浅色/深色各 10 张，共 58 张；均由生产 `OnboardingView` 离屏入口生成并逐张查看。设置页另生成中文/英文、浅色/深色各 7 张（`800 × 650` 离屏压力尺寸），用于检查主设置页布局和按键模式相关内容。截图均保存在当时的本地证据目录，不代表当前 PR 已完成这些检查。

历史候选自动化记录（2026-08-31，非当前门禁结果）：Onboarding/虚拟音频定向测试 63 项通过，完整 `swift test` 435 项、37 个 suite 通过，`scripts/test.sh` 44 项项目自检通过，`swift build -c release` 通过。这里保留的是当时的原始命令记录；当前在 macOS 本地重跑 SwiftPM 命令必须添加 `--disable-keychain`。现有 deprecated API warning 不属于当次改动引入的失败。

## 通用回归补充

以下项目用于后续 Onboarding 修改的逐项回归，不属于普通用户界面文案：

- [ ] 右栏四个步骤初始均未选中；逐项点击 1、2、3、4 后继续按钮才恢复可用，不能因为默认高亮而跳过首次点击。
- [ ] 步骤门禁阻止继续时，页面明确提示用户查看右栏；提示只说明下一步动作，不显示“待验证”“测试中”“CI”或其他内部状态。
- [ ] 逐一点击返回、继续、卡片、权限入口、刷新、重试、展开/收起和底部提示相关控件，确认删除某段文案没有连带删除连接、音频选择或真实门禁能力。
- [ ] Secure Input 场景只验证公开布尔状态、实体遥控器普通按键等待和重新检测；页面与日志均不出现 PID、前台进程、IORegistry 或第三方私有状态。
- [ ] 离屏截图逐页检查窗口、标题、右栏、底部区域、按钮、对比度、中文字号和裁切；同时记录截图不能替代权限、真实硬件、音频、第三方工具和最终文字上屏验收。
- [ ] 本地交付验证 `SayAll.app` 的 Bundle 结构、资源、签名和启动行为，不把 SwiftPM 的 `RemoteMic` 可执行文件直接作为用户测试包。

## 日志收集

可从“文件 → 打开日志所在文件夹”直接打开目录，也可右键菜单栏图标选择“显示日志”，然后提供 `runtime.log`。即使 Onboarding 未完成，文件菜单入口也必须可用。记录问题发生时间、macOS 版本、所选语音工具、所选控制方式、权限状态、连接状态和实际结果。

日志中的“收到事件”“解码成功”或“入队成功”都不能单独证明向导通过；必须同时核对页面实时状态和最终文字结果。不要提供音频、输入框文字、蓝牙地址、外设标识或其他个人信息。

每次进入页面应有 `ONBOARDING STEP entered=<step>`，用于确认失败发生在哪个步骤；遥控器页还应结合 `BLE ...`、`VOICE FN MAPPING ...`、`HID PERMISSIONS ...` 和 `HID START ...` 的事件顺序判断，不能只看最终一个状态。

权限页返回应依次出现 `reason=user_back` 和 `auto_route_suppressed=true`。语音页应使用 `ONBOARDING TRANSCRIPT_TARGET` 核对输入框是否挂载、窗口是否为 key、是否为 first responder，并使用同一个 `attempt` 的 `ONBOARDING VOICE_ATTEMPT started/terminal` 判断最终结果；`boundary=external_tool_internal_state_unavailable` 表示无线麦自身音频与输入目标均可观察，但不能读取第三方语音工具内部识别或提交状态。

## 自动化、代理实测与用户实测边界

- 自动化覆盖步骤顺序、阶段、所有门禁、流程版本、当前位置、语音工具、控制来源、Binding 的 staged/verified/rollback、完成和重新运行持久化。
- 自动化覆盖公开构建只显示小米遥控器，以及编译宏对应的 Siri、Chromecast、Apple 设备 App、Web 入口；私有 Package 本身是否真实可连接仍需对应构建与现场验收。
- 自动化覆盖实体遥控器/Apple 设备 App/网页版的权限差异、普通按键来源和语音来源接线；它不能证明真实 Watch/iPhone Nearby、WSS、二维码、首次批准或手机麦克风可用。
- 自动化覆盖 Apple 设备 App/网页版在音频未持续运行但设备仍已选择时可进入语音测试和完成页，同时保证实体遥控器仍要求持续 Ready、所有路径在设备缺失时仍失败；真实手机/手表语音按需建链和释放仍需现场验收。
- 自动化覆盖旧 Build 和 Sparkle 启动证据迁移、全新安装重复启动、跨 Build 更新、中途续接和主动重新运行；真实 Sparkle 升级后的偏好与窗口结果仍需执行用例 0。
- 自动化覆盖“已收到 HID 按键但 BLE 未连接”只请求一次恢复，以及 `reconnect()` 在 bridge 尚未创建时进入蓝牙启动分支；它不是真实 CoreBluetooth 回调或 Sparkle 升级验收。
- 自动化覆盖固定 Fn staged Binding、来源转换、Fn 点按和 Chromecast 原生 toggle；它不能证明第三方工具真实接受注入的按键，也不能替代 iPhone/Watch/Web 对实际 hold/toggle 模式的协议上报。
- 自动化覆盖“语音 bridge Ready 或生产 HID 普通按键任一成立即可识别实体控制”，但普通键盘和系统蓝牙列表状态均不在该证据链中；它不能替代 RC001 / RC003 真实时序和后续语音基线。
- 自动化覆盖从系统蓝牙设置返回时刷新 discovery，以及多个 HID service 部分成功时按 Location ID 只监听安全设备；它不能替代真实新配对、双遥控器、电源键锁屏保护和 IOHID 热插拔验收。
- 自动化覆盖遥控器页回到前台时同时刷新 BLE/HID、音频页回到前台重新枚举设备、HID 错误与重试入口接线，以及完成页对当前权限/BLE/音频的最终重验；它不能模拟真实系统设置、驱动安装和硬件时序。
- 编译与单元测试不能证明真实系统权限、RC003、苹果遥控器第 6 / 7 代、Chromecast、iPhone/Watch Nearby、手机 Safari 网页版、MiRemoteV 2ch、BlackHole 2ch、Typeless、Vokie 或文字上屏。自动化可以证明两种受支持虚拟设备通过、普通输出被拒绝，但第三方工具真实写入仍需现场验收。
- 本次 Onboarding 策略固定使用 Fn；第三方工具内部快捷键、模式、麦克风和冲突状态仍不可观察，必须由用户确认并通过真实文字上屏。
- 代理可在有图形会话时检查页面布局和基础交互，但不能替代用户机器上的权限历史、真实硬件和第三方 App 配置。
- 代理可在锁屏状态通过隐藏离屏入口验证生产页面的静态布局和浅色/深色外观；这不证明权限弹窗、遥控器、驱动或文字上屏链路真实通过。
- 用例 2～8 的真实设备与第三方工具结果全部通过后，才能把功能状态改为“已完成”。

## Issue #106 回归：映射关闭时返回键

对已有实体遥控器配置关闭“自定义按键功能”，在普通文本框按返回键。预期只读取并执行返回键退格动作，方向、音量等其它按键仍由 macOS 系统托管；没有输入监控或辅助功能权限时应显示权限提示。

## 2026-10-18 产品名称文案核对

- 范围：中文产品名改为“无线麦 SayAll”，英文产品名为 `SayAll`，中文分享文案为“无线麦 SayAll App”。同步权限提示和用户复制的配置说明。
- 分类：纯文案；未修改页面清单、布局、权限请求、连接、语音键、音频、配置命令和持久化。
- 检查：本地化键与格式占位符保持一致；配置说明中的命令、Bundle ID 和历史 App 路径保持原值；公开 SwiftPM 构建通过。
- 截图：生产离屏入口生成中文/英文、浅色/深色共 36 张截图，生产页面清单保持一致；抽查权限、语音测试、输入工具和完成页。截图仅证明静态显示，不表示真实权限或语音输入已验证。
- 真实环境：未执行真实权限、遥控器、音频或第三方输入工具验收。该记录不表示新安装包或发布验收通过。

## 2026-10-18 私有构建交互测试预期修正

- 范围：只修正离屏交互测试；生产页面、权限、连接、语音和持久化不变。
- 原因：接入 Chromecast Package 后，可编译来源包含 Chromecast；产品规范要求向导隐藏该选项。旧测试错误要求点击隐藏控件。
- 回归：确认离屏控件中没有 Chromecast；逐一点击其余可见来源，并核对选择结果。保留来源可见性策略的独立测试。
- 边界：自动化只验证生产视图的控件接线；不代表真实设备或第三方工具验收。

## 完整备份导入的验证边界（2026-10-20）

完整配置备份保留用户选择的语音工具和正式语音触发键。
备份不迁移向导完成状态、临时试用状态或已通过验证的证据。
此改动只扩充备份内容，不改变向导页面、生产清单或通过条件。
自动化检查工具选择往返、旧格式兼容和向导期间保留 Finder 请求。
新 Mac 仍须完成本机权限、连接、真实音频和文字上屏验证。


### 2026-10-24 权限降频二次审查

- 分类：权限与运行状态调度。权限轮询保持前台 2 秒；安全输入、Fn 配置和语音工具运行态保持原有 1 秒检查。回到前台立即刷新权限。
- 自动化：接线回归在原实现失败 5 条断言，修复后全量 950 项通过。双架构 Release 构建通过。生产页面清单、语言与布局未改。
- 现场补验：在权限页切到系统设置修改权限，再返回 App；权限行应立即更新。停留按键页退出系统安全输入，提示应按原节奏恢复；停留语音测试页退出或启动所选工具，运行态应按原节奏更新。
- 本轮未重做完整截图或首次进入、续接、关于页重跑与真实设备/语音旅程。旧截图不作为本次行为验收证据。

### 2026-10-24 合入前复核：权限降频

- 主线 `914ac4cd` 合并后，公开全量 979 项通过。随后同步 #736，只涉及诊断代码与索引；引导页生产代码保持相同。
- 当前公开构建生产清单为 9 页。中英文、浅深外观共 36 张 PNG 已重新生成，全部为 2040 × 1600，并保存 SHA-256 清单。已查看四张全页联系表，未见标题、导航、主要控件或右栏裁切。
- 截图使用生产 `OnboardingView`；离屏状态不代表真实设备已连接、音频可用或文字已上屏。
- 用户报告已测试快速按放、连续语音、首尾字。尚未确认测试包的精确来源；权限撤销/恢复、前后台变化及退出续接仍未验收。本项保持 Draft。

### 2026-10-24 异步权限查询二次审查

- 分类：权限查询调度变化。引导页每次查询完成后才允许再次查询，避免慢 TCC IPC 期间积累回调；页面清单和布局未改变。
- 自动化：公开构建全量 961 项测试通过；双架构 Release 构建通过。延迟回调回归确认取消订阅后不通知替换订阅，且 100 次 tick 只保留一次在途查询。
- 现场补验：停留权限页，撤销并恢复蓝牙、输入监控、辅助功能；返回前台后状态应恢复。查询变慢时 UI 应可操作，恢复后不得突发重复查询。仍须完成首次进入、退出续接、关于页重跑及真实按键/语音旅程。
- 本轮没有重做完整页面截图或真实权限/设备验收。现有截图只证明此前静态布局；本轮不表示安装包或发布验收完成。

## 2026-10-25 手机 / 手表连接改为要会员，并把会员入口提到二维码前面

适用分支：`codex/companion-membership-gate`。只改「连接 iPhone 或 Apple Watch」这一屏的会员门禁呈现与连接前的门禁记录，不改连接协议、蓝牙发现、按键映射、语音链路、权限项或持久化。

### 原来的问题：点了没反应

手机与手表这条连接要走会员权益。原来被门禁挡住时，`enablePhoneRemoteConnection()` 只是静默 `return`：不写状态、不记日志、`phoneRemoteServer` 根本没启动。界面上却还是照旧显示 App Store 下载二维码，用户扫了、装了、也连不上——因为那张二维码是「下载 App」，而连接服务压根没起来。

小程序（微信）路径早就有会员状态：`enableWebRemoteConnection()` 被挡住时置 `webRemoteState = .membershipRequired`，右栏改画会员提示。手机路径缺的正是这一段。

还有一层：即使把状态补上，右栏的分支顺序是「邀请二维码 → App Store 二维码 → 会员门禁 → 占位图标」。App Store 二维码永远存在，会员分支永远轮不到；而那个分支当时还额外要求 `membershipFeature.supportsRemoteSessionAuthorization`（公开构建里没有私有会员模块，恒为 `false`），两重原因叠在一起，会员提示在任何构建里都显示不出来。

### 产品结论与做法

iPhone / Apple Watch 连接要会员（与小程序路径一致）。做法：

1. **模型层记录门禁结果**。新增 `PhoneRemoteSessionState`（`idle` / `membershipRequired`），`enablePhoneRemoteConnection()` 先判会员权益：挡住就置 `.membershipRequired` 并写 `PHONE REMOTE blocked_by_membership` 日志，再返回。会员门禁排在 `guard started` 之前——门禁是产品结论，与运行时是否已启动无关；先判运行时的话状态永远记不下来，界面也就没有东西可显示。原来那条只发 `objectWillChange.send()` 的静默路径一并去掉。
2. **右栏把门禁提到二维码前面**。`model.phoneRemoteState == .membershipRequired` 时先画会员入口，其下保留 App Store 下载二维码（这一屏同时回答「为什么连不上」和「App 去哪下」）。邀请二维码与占位图标的画法不变，App Store 那段抽成 `appStoreDownloadEntry()`，两个分支共用。
3. **会员入口全 App 只有一个**。手机 / 手表路径复用私有会员模块提供的那一个「会员功能，点击开通」按钮（`companionMembershipRequiredView`，与小程序路径是同一个视图），仓库不再另画一个不依赖私有模块的通用会员按钮——两个入口会让用户不知道该点哪个，两套文案也会互相打架。私有模块画不出付费墙时（公开构建）该视图退化为空视图，这是既有行为，不额外兜底。
4. **左栏也写明「这是会员功能」，并去掉两张做不到的指引**。与小程序页面同一做法：小程序路径的左栏状态卡标题在会员态会换成「此连接需要 Plus 会员」（`webRemoteConnectionTitle`），iPhone / Apple Watch 路径原先无论什么状态都写「等待 iPhone 或 Apple Watch」。现在：
   - **标题**由 `appleCompanionConnectionTitle` 决定：已连接 →「Apple 设备已连接」；门禁 →「此连接是会员功能」；其余 →「等待 iPhone 或 Apple Watch」。
   - **说明**由 `appleCompanionConnectionDetail` 决定：门禁 →「开通会员后即可连接；右侧按钮可直接开通。」；其余保持原来的「保持 iOS App 或 Apple Watch App 打开，并完成当前 Mac 的连接。」——原本这句在门禁下指的是用户做不到的事（连接服务没启动）。
   - 第二张卡「请在已连接的 iPhone 或 Apple Watch 上按一个普通控制键」在门禁态隐掉，理由同上：没有设备能按键。
   - 橙色恢复卡在门禁态隐掉：`shouldShowStandaloneRecoveryCard` 里加一条只命中「`.remote` + `.iPhoneApp` + `.membershipRequired`」的提前返回。它的补救办法是「重新打开 App 再连一次」，连接服务没启动时重连还是会被挡。

   左栏说明与右栏按钮讲的是同一件事的两面，不是重复展示会员限制说明。

这一轮只做呈现层修正：不改会员弹窗文案、不改连接协议。新增两个本地化键（`onboarding.apple_companion.membership_title` / `membership_detail`，中英各两条）。门禁态下的「重试连接」按钮是同一分支的后续补充，见下一节。

### 门禁态下的重试入口（同一分支后续补充）

**问题：开通会员后这一页没有下一步。** 原来的说明写「开通会员后即可连接；右侧按钮可直接开通」，但开通并关闭会员中心后，`phoneRemoteState` 会一直停在 `.membershipRequired`：

- `enablePhoneRemoteConnection()` 只在 `prepareForStep` 里被调用，而 `prepareForStep` 只由 `.onAppear` 和 `.onChange(of: settings.onboardingStep)` 触发。
- 关闭 `.sheet` 不会重跑 `.onAppear`，也不会触发 `didBecomeActive`——sheet 是同一个 App 的子窗口，App 全程处于 active。
- `BridgeAppModel` 里对 `canUseCompanionConnections` 的订阅只处理反方向（`!allowed` 时 `disablePhoneRemoteConnection()`），权益变为可用时没有任何动作；`canStartCompanionConnection` 本身是 computed，不是 `@Published`。
- 这一步的「下一步」按钮此时是灰的（`OnboardingFlowPolicy.canContinue` 要求 `remoteConnected && remoteButtonObserved`），页面上也没有重试按钮。

所以用户只能切到别的 App 再回来、返回上一步再前进，或者重开 App 才会重试。若购买流程把 App 挤到后台（系统支付弹窗、跳浏览器），回到前台会碰巧被 `didBecomeActive` 救回来——但那是运气，不是设计。

**对照小程序：它没有这个问题。** `webRemoteContent` 一直留着一个条件按钮（`OnboardingView.swift` 的 `id: "web.retry"`，文案「重新生成二维码」），条件是 `!model.webRemoteState.isEnabled`。而 `WebRemoteSessionState.isEnabled` 把 `.membershipRequired` / `.plusRequired` 都算作 `false`（`RemoteCompatibility.swift`），所以**会员态下这个按钮照样在**：用户开完会员回来点一下，`enableWebRemoteConnection()` 重新过门禁、这次放行、生成新二维码。设置页也是同一思路（`canStartCompanionConnection` 为真时按钮从会员入口换成「连接」）。

**做法：照小程序的机制补。** 左栏在 `model.phoneRemoteState == .membershipRequired` 时显示一个 `id: "phone.retry"` 的按钮，动作为 `model.enablePhoneRemoteConnection()`——重新过门禁，不是新开一条连接路径，也不是第二个会员入口。

文案同步按「状态 + 权益」两个输入判断，新增 `appleCompanionConnectionIsBlocked = model.phoneRemoteState == .membershipRequired && !membershipFeature.canStartCompanionConnection`：

- 权益已放开、但状态还停在门禁（等着点重试）时，标题回到「等待 iPhone 或 Apple Watch」、说明回到「保持 iOS App 或 Apple Watch App 打开，并完成当前 Mac 的连接」。只看状态的话，开通成功回到这页仍会写「此连接是会员功能」，与事实矛盾。
- 第二张按键卡仍按 `!= .membershipRequired` 隐藏：重试之前连接服务没有启动，按键依然做不到；重试成功后状态变成 `.idle`，这张卡与橙色恢复卡按各自原有条件回来。

新增一个本地化键 `onboarding.apple_companion.retry`（中英各一条）。

### 小程序那屏的文案也跟着权益走，并补一次性正向监听

小程序页面原来的文案只看 `webRemoteState`：`.membershipRequired` / `.plusRequired` 一律写「此连接需要 Plus 会员」，说明恒为「二维码是临时的；连接成功前请保持此页面打开。」。开通会员后 `webRemoteState` 不会变，文案也就不会变——刚开完会员的人回来仍然看到「需要 Plus」，而说明里那句「二维码是临时的」在门禁态下指的是一个还不存在的二维码。

现在两边都按「状态 + 权益」判断：

- 新增 `webRemoteConnectionIsBlocked`。`.plusRequired` 是服务端判定，**一律算被挡**（本地权益显示可用也过不去，文案必须继续说清原因）；`.membershipRequired` 才看 `membershipFeature.canStartCompanionConnection`。
- 标题：被挡 →「此连接需要 Plus 会员」；权益已放开、只差重新生成会话 →「下一步生成二维码」（复用 `onboarding.web_remote.preparing`）。原来标题这一格写死的 `return localization.text("connection.web.plus_required_title")` 已去掉。
- 说明：被挡 → 新增的 `onboarding.web_remote.membership_detail`（「开通会员后即可连接；右侧按钮可直接开通。」）；其余仍是原来的二维码说明。状态卡的 detail 从写死改成 `webRemoteConnectionDetail`。
- 设置页的同一处也一起修：`webRemoteStatusText` 把 `.membershipRequired` 从 `.plusRequired` 里拆出来，权益可用时写「尚未开启」而不是「此连接需要 Plus 会员」；`webRemoteStatusTint` 在权益可用时给次要色而不是橙色（那只是「还没建会话」，不是错误）。旁边的按钮本来就会在权益允许时变成「连接」。

**正向监听：只在需要时挂一条，命中即断。** 新增 `armPhoneRemoteMembershipRetry()` / `armWebRemoteMembershipRetry()`：

- 挂载点：`enablePhoneRemoteConnection()` / `enableWebRemoteConnection()` 被门禁挡住的分支，以及服务端把会话判成 `.membershipRequired` 的 `recordRemoteSessionFailure`。
- 语义：`membershipFeature.$canUseCompanionConnections` → `removeDuplicates()` → `first(where: { $0 })`，只等「放开」这一个事件，命中后把 cancellable 置 nil 再调 `enable*` 重连，订阅随即结束。不是常驻订阅——没开会员的用户不会一直挂着一条监听。
- 权益此刻已经放开时不挂：`first(where:)` 会立刻命中当前值，重试若再被拒绝（例如服务端仍判 plusRequired）就会重新挂上再重试一次，形成死循环。这条守卫是这套机制成立的前提。
- 取消点：`disablePhoneRemoteConnection()`（放在 `guard isPhoneRemoteConnectionEnabled` **之前**——门禁态下这个值是 `false`，被 guard 挡住就漏掉了）、`disableWebRemoteConnection()`、App stop 的重置块、切换服务环境。同一个 target 重复 arm 不会叠加。
- 保留 `web.retry` / `phone.retry` 两个手动按钮：自动重试被守卫拦下（权益已放开但服务端仍拒绝、或 `started` 还没置真）时，用户仍有可点的入口。

净效果：开通会员后两条路径都会自己继续——`canUseCompanionConnections` 一变真，文案先跟着变（`OnboardingView` 是 `@ObservedObject`，`canUseCompanionConnections` 是 `@Published`），紧接着一次性监听命中、自动重连，二维码/邀请码直接出来；用户不需要点按钮、切后台或重开 App。

新增一个本地化键 `onboarding.web_remote.membership_detail`（中英各一条）。

### 自动化与构建

- `swift build --build-tests --disable-keychain --disable-sandbox` 公开构建通过。
- `swift test --disable-keychain --disable-sandbox --filter OnboardingFlowTests`：106 项通过（基线 92 项 + 新增 14 项）：
  - `phoneRemoteMembershipGateIsShownBeforeTheAppStoreQRCode()`：断言会员分支在源码里排在 App Store 二维码分支之前，且不再受 `supportsRemoteSessionAuthorization` 约束。
  - `phoneRemoteConnectionRecordsTheMembershipBlockInsteadOfFailingSilently()`：断言 `enablePhoneRemoteConnection()` 会写 `.membershipRequired` 与日志、不再有 `objectWillChange.send()` 的静默路径，且门禁判定排在 `guard started` 之前。
  - `phoneRemoteConnectionIsBlockedByMembership()`：模型级验证没有会员权益时连接请求确实被记为门禁状态。
  - `theMembershipEntryIsTheOnlyOneInTheApp()`：断言仓库里不再有第二个会员按钮（无 `genericMembershipRequiredView`、无仓库自有的会员文案键），手机路径与小程序路径共用同一个入口。
  - `iphoneRemotePageEntersTheMembershipState()`：离屏托管真实生产视图，断言这一屏确实进入 `.membershipRequired`、交互探针里没有任何仓库自有的会员动作，且恢复卡的 `recovery.remoteNotFound` 动作没有注册（即橙色卡确实没画出来）。
  - `appleCompanionPageSaysItIsAMemberFeatureInTheLeftColumn()`：断言左栏标题与说明都改由门禁判断决定、不再写死「等待…」与「保持 App 打开并完成连接」，第二张卡由 `!= .membershipRequired` 条件包裹，左栏有 `phone.retry` 且动作为 `enablePhoneRemoteConnection()`，门禁文案同时看状态与权益，小程序那套写法仍在。
  - `membershipGateSuppressesTheRecoveryCard()`：断言 `shouldShowStandaloneRecoveryCard` 里有「`.iPhoneApp` + `.membershipRequired`」的提前返回，且物理遥控器那条既有判断没被改掉。
  - `appleCompanionMembershipCopyExistsInBothLanguages()`：断言三个键（标题、说明、重试按钮）中英都在且是具体文案。
  - `iphoneRemotePageOffersTheRetryThatTheMiniProgramPageHas()`：离屏托管两个真实页面，断言手机页在门禁态下注册了 `phone.retry`、小程序页注册了 `web.retry`——两边重试入口都在，这是「模仿小程序」的落点。
  - `appleCompanionRetryGoesThroughTheMembershipGateAgain()`：模型级验证再调一次 `enablePhoneRemoteConnection()` 会重新过门禁（没有权益仍是门禁态；有权益则不再是），确认按钮不是空接线。
  - `webRemotePageSwitchesItsCopyWithTheMembershipEntitlement()`：断言小程序那屏的标题与说明都改由 `webRemoteConnectionIsBlocked` 决定、状态卡 detail 不再写死、`web.retry` 条件照旧、`.plusRequired` 仍一律算被挡。
  - `webRemoteMembershipCopyExistsInBothLanguages()`：断言小程序新增的开通说明与「下一步生成二维码」两句中英都在。
  - `membershipRetryListensOnceAndIsDisarmedAfterwards()`：断言两个 arm 函数都用 `first(where:)` 只等一次、权益已放开时提前返回、命中后置 nil；并断言 `disablePhoneRemoteConnection()` 的取消在 `guard` 之前。
  - `membershipRetryIsArmedOnlyWhileTheGateBlocks()`：模型级验证初始没有监听、门禁态下挂上、反复调用不叠加、`disable` 后断开。
- `swift test --disable-keychain --disable-sandbox --filter LocalizationTests`：8 项通过（中英键集合一致、无空值、无占位符）。

### 离屏渲染证据

四张图（中文浅色 / 中文深色 / 英文浅色 / 英文深色，`04-remote.png`，2040 × 1600）存放在 [Screenshots/onboarding-companion-membership-gate/](../Screenshots/onboarding-companion-membership-gate/)，已按补上重试按钮后的实现重渲（SHA-256 与字节数见该目录 `manifest.json`）。逐张看过：左栏只有一张状态卡（标题「此连接是会员功能」，说明「开通会员后即可连接；右侧按钮可直接开通。」），卡下是「重试连接」按钮（英文 Retry connection，浅色深色都清晰、没被裁切），第二张按键卡与橙色恢复卡都不在；右栏会员按钮、二维码、App Store 徽章、连接检查面板都完整落在 1020 × 772 内，没有裁切；深色下文字对比度正常；英文说明折成两行且完整可读。门禁态下左栏内容本来就少，下方留白是正常的。

这四张是用私有构件构建（`SAYALL_PRIVATE_ARTIFACT_PACKAGE_PATH`）渲染的：公开构建没有私有会员模块，付费墙视图会退化成 `EmptyView`，右栏只会剩二维码，看不到会员按钮。左栏的重试按钮与两句文案是仓库自有代码，在公开构建里同样渲染，可用同一入口单独检查左栏版式。

同一套环境在基线 `16f4cbb7` 上渲染作对照：改动前右栏顶部没有会员按钮，只有 App Store 下载二维码——正是「分支顺序把会员那一行遮住」的样子。

未覆盖的中间态：权益已开通、`phoneRemoteState` 还停在门禁（左栏文案回到「等待 iPhone 或 Apple Watch」+ 重试按钮）。这一态要求 `canStartCompanionConnection == true`，需要真实会员权益，渲染环境里拿不到；它由 `appleCompanionRetryGoesThroughTheMembershipGateAgain()` 与上面的文案单测覆盖，没有截图。

### 生产页面检查

1. 完整构建选 iPhone / Apple Watch 进入连接页，确认右栏顶部出现「会员功能，点击开通」，而不是只有一张扫不上的二维码。
2. 确认左栏状态卡标题是「此连接是会员功能」、说明是「开通会员后即可连接；右侧按钮可直接开通。」，而不是「等待 iPhone 或 Apple Watch」+「保持 App 打开并完成当前 Mac 的连接」。
3. 确认左栏不再出现第二张「请按一个普通控制键」的卡，也没有橙色恢复卡（「重新打开并连接」+「重新连接」+「复制设置诊断」）。
4. 点「开通会员」，确认会员中心能打开、能完成购买（真机验收）。
5. 购买后回到引导页，确认左栏标题/说明已经回到「等待 iPhone 或 Apple Watch」+「保持 App 打开并完成连接」，而且**不用点任何东西**连接服务就自己起来、右栏直接变成邀请二维码（一次性正向监听命中）；「重试连接」按钮仍在，作为手动兜底。第二张按键卡与恢复卡按各自原有条件恢复显示。
5a. 不开会员、直接点「重试连接」，确认页面仍停在会员态（不闪出二维码、不报错），日志出现 `PHONE REMOTE blocked_by_membership`。
5b. 小程序路径重复一遍：进入「用微信连接这台 Mac」页，会员态下左栏是「此连接需要 Plus 会员」+「开通会员后即可连接；右侧按钮可直接开通。」+「重新生成二维码」；开通后返回，确认文案自动变成「下一步生成二维码」+「二维码是临时的…」，并自动生成二维码（日志 `reason=membership_granted_auto_retry`），不需要再点按钮。
5c. 设置页的小程序那一行：权益可用而会话还没建时应显示「尚未开启」（次要色），不是「此连接需要 Plus 会员」，按钮为「连接」。
5d. 在门禁态下退出引导（返回上一步或关掉 App 窗口），确认没有残留的一次性监听（没有反复重试、没有重复日志）。
6. 确认 App Store 二维码仍在（没有把下载入口弄丢），且文案与右栏一致。
7. 确认全 App 只有这一个会员入口：小程序路径与手机路径显示同一个按钮，界面上没有第二个「开通会员」。
8. 切英文与深色，确认会员入口与左栏两句文案换行整齐、底部「连接检查」完整可见。

### 失败判定与边界

- 右栏看不到会员入口、或只看到二维码没有原因，判定失败（原问题没修好）。
- 左栏状态卡仍写「等待 iPhone 或 Apple Watch」，或说明仍写「保持 App 打开并完成连接」，判定失败（没告诉用户这是会员功能、还指了一条做不到的路）。
- 门禁态下仍能看到橙色恢复卡或第二张按键卡，判定失败。
- 点「开通会员」没反应或弹出空窗，判定失败。
- 门禁态下左栏没有「重试连接」按钮，判定失败（开通会员后这一页没有下一步）。
- 开通会员回到这页仍写「此连接是会员功能」，判定失败（文案与事实矛盾）。
- 开通会员后还要手动点按钮才连上，判定失败（一次性正向监听没生效）。
- 小程序那屏开通后仍写「此连接需要 Plus 会员」，或设置页那一行仍写同一句，判定失败。
- 日志里 `membership_granted_auto_retry` / `reason=membership_granted_auto_retry` 出现多次，或用户已经离开该路径后仍在重试，判定失败（监听没断开）。
- 界面上出现两个会员入口，判定失败。
- 会员入口 + 二维码 + 连接检查面板有任何一项被挤出窗口，判定失败。
- 开通会员后第二张按键卡与恢复卡没有按原条件回来，判定失败（抑制只应作用于门禁态）。
- 截图只证明静态版式与按钮接线；真实购买、真实会员状态、真实 iPhone / Apple Watch 连接都仍需实机验收。

## 2026-11-07 Siri Remote 音频门禁按来源裁决

适用分支：`fix/siri-remote-onboarding-audio-gate`。本次只改音频页与完成页的就绪门禁判定，不改设备筛选、驱动安装、HID/蓝牙连接或语音音频实时链路。

### 前置

- 目标机器只连一只苹果遥控器（Siri Remote 第 6/7 代），**不要**同时连小米遥控器或 Chromecast：它们的桥会让虚拟音频引擎常驻，从而掩盖本条缺陷。
- 已安装受支持的虚拟音频设备（`MiRemoteV 2ch` 或新安装的 `SayAll`），且没有其他 App 独占。

### 步骤

1. 从关于页重新运行设置向导，控制来源选苹果遥控器，音频页选中受支持设备。
2. 确认左栏第三项是「语音开始时连接音频」而不是「音频输出正常」，且已经勾选；「继续」可用，不需要先按语音键。
3. 直接点「继续」进入语音工具页与语音测试页；按住遥控器语音键说一句话，确认文字上屏。
4. 走到完成页，确认右栏「音频检查」不再出现「语音输出还没有准备好」恢复卡，点完成能回到主页面。
5. 复制诊断，确认 `audio_gate=on_demand`，且 `failure=none`；`audio_output_ready` 在语音开始前为 `false` 属正常。
6. 换一台连着小米遥控器的机器重复第 1、4 步：左栏第三项必须仍是「音频输出正常」，`audio_gate=ready_required`，小米桥 Ready 时才能继续。
7. 在 Siri 机器的音频页把所选设备从系统里卸载（或让驱动 Load 失败）后点「重新检查」：设备消失时必须回到「不能继续」，并出现“所选设备不可用”的恢复入口。

### 失败判定

- 只有一只 Siri Remote 时第三项仍显示「音频输出正常」并保持未勾选，判定失败（本缺陷未修好）。
- 按语音键之后才能继续，判定失败（门禁仍在等输出提前就绪）。
- 设备被卸载/消失后仍能继续，判定失败（按需不等于放弃设备选择）。
- 小米遥控器路径变成「语音开始时连接音频」，判定失败（改动扩大到了桥接实体遥控器）。
- 完成页仍出现「语音输出还没有准备好」，判定失败。
- 静态截图或单元测试只能证明判定分支与接线，真实 Siri Remote 重跑、语音按键上屏和完成页仍需现场验收。

### 结果（2026-11-08）

- 真机复验**通过**：机器上只连一只苹果遥控器，从关于页重新运行设置向导，音频页不再停在「音频输出正常」未勾选，可以继续并走完后续流程。
- 观察到本次唯一应有的差异：音频页第三项显示「语音开始时连接音频」并已勾选。
- 未复核：小米遥控器/Chromecast 的真机对照、诊断摘要中 `audio_gate` 的实际取值、干净机器首次安装（需管理员认证）。

## 2026-11-25 Siri Remote 组件可用性按真实安装状态裁决

> 2026-11-29 后续变更：C 状态现在也显示苹果遥控器来源；组件仍不默认安装。本节 C 的旧预期仅适用于 2026-11-25 分支，现行规则见下节。

适用分支：`fix/onboarding-siri-remote-availability-20261125`。本次只改控制设备页的来源可用性判定与求值时机，不改组件安装实现、SMJobBless 授权、PKG 收据写入、会员门禁或语音链路。

### 前置

- 准备三种机器状态，禁止手工删除其他用户的系统文件：
  - A：PKG 安装且勾选 Siri Remote 组件（`pkgutil --pkg-info com.hd838a.RemoteMic.siri-remote` 成功）。
  - B：App 内安装组件（连接页「安装组件」完成授权），`/Library/PrivilegedHelperTools` 与 `/Library/LaunchDaemons` 有对应文件，但没有 Installer 收据。
  - C：两者都没有。

### 步骤

1. 三种状态分别从连接页点「连接新设备」进入向导，停在控制设备页。
2. 检查「实体遥控器」分组出现的卡片，并查看日志 `ONBOARDING SIRI_REMOTE phase=availability` 的 `receipt_present`、`component_available`、`available`。
3. 在 B 状态下先走完向导，再回到设置页重新进入一次向导，确认卡片仍存在（组件已安装不应只在首次可见）。
4. 在状态 A 手工触发一次组件缺失（隔离机器上移除 helper），确认仍能看到苹果遥控器入口，语音测试页给出「安装组件」而不是「重新授权」。
5. 在 B 状态直接点苹果遥控器卡片的「启用」，确认不再弹出「去下载安装包」提示。

### 预期

- A 与 B 都在控制设备页显示两代苹果遥控器；C 不显示。
- B 的日志为 `receipt_present=false component_available=true available=true`，A 为 `receipt_present=true`。
- 状态 A 下组件缺失时仍是「安装组件」入口，可重新安装。
- B 下点卡片「启用」直接启用，不出现下载安装包提示。

### 失败判定

- B 状态看不到苹果遥控器，或日志 `component_available=false`（本缺陷未修好）。
- C 状态出现苹果遥控器（收据或 helper 残留被当成可用）。
- 半装状态（只有 helper、没有 LaunchDaemon，或反向）被当成可用。
- 公开构建出现苹果遥控器来源。
- 状态 A 下组件缺失时回到「重新授权」文案。

### 结果

自动化见 [Bugs/2026-11-25-onboarding-siri-remote-hidden-without-installer-receipt.md](../Bugs/2026-11-25-onboarding-siri-remote-hidden-without-installer-receipt.md)。真实 PKG 与 App 内安装两条路径的现场验收尚未完成，静态截图和单元测试不能替代。

## 2026-11-29 未安装组件时仍显示苹果遥控器来源

适用分支：`fix/onboarding-apple-remote-visible-20261129`。本次只改控制设备页的来源可见性：构建包含苹果遥控器实现时始终显示两代入口；组件仍按需安装，不改 PKG 默认勾选、SMJobBless 授权、音频、会员或语音链路。

### 前置

- 准备包含 Apple Package 的签名或隔离构建，并分别测试以下状态；不要手工删除用户机器的系统文件：
  - A：PKG 勾选 Siri Remote 组件，Installer 收据存在，helper / LaunchDaemon 存在。
  - B：App 内安装组件，helper / LaunchDaemon 存在，但无 Installer 收据。
  - C：Installer 收据、helper 和 LaunchDaemon 都不存在。
- 另准备公开构建（无 Apple Package），确认苹果遥控器来源仍隐藏。
- 打开运行日志，记录 App 版本、Build、macOS 版本和三种组件状态。

### 步骤

1. 状态 C 进入控制设备页，确认两代苹果遥控器卡片出现；查看日志 `ONBOARDING SIRI_REMOTE phase=availability` 的 `receipt_present=false`、`component_installed=false`、`source_visible=true`。
2. 在 C 状态选择苹果遥控器并继续到语音测试页；预期显示“安装组件”，不显示“重新授权”。点击后才请求一次管理员授权。
3. 在管理员授权窗口取消一次，确认“安装组件”入口保留且不自动重复弹窗；再次点击并允许授权，确认组件安装完成。
4. 状态 A、B 分别进入控制设备页，确认两代苹果遥控器卡片仍显示；B 的日志为 `receipt_present=false component_installed=true source_visible=true`，A 的 `receipt_present=true`。
5. 公开构建进入控制设备页，确认只有小米卡片，无苹果入口。
6. 回归小米遥控器、已安装组件的苹果遥控器、连接、普通按键、音频、语音测试和完成路径；确认 PKG 默认仍不勾选组件，向导不会自动安装组件。

### 预期

- A、B、C 都显示两代苹果遥控器；C 的语音测试页显示“安装组件”，组件只在用户点击后安装。
- 来源可见性不再依赖 Installer 收据或 helper；收据和 helper 只决定组件安装状态。
- 公开构建仍隐藏苹果遥控器；未选择组件的用户不会被默认安装或静默安装。
- 日志使用 `receipt_present`、`component_installed`、`source_visible`；不得再把 `component_available` 或 `available` 当作来源可见性字段。

### 失败判定

- C 状态看不到苹果遥控器卡片。
- 进入向导、选择苹果遥控器或打开语音测试页时自动安装组件、弹出管理员授权，或 PKG 组件被默认勾选。
- 组件缺失却显示“重新授权”；组件已安装仍显示“安装组件”。
- 公开构建出现苹果遥控器来源；半装 helper / LaunchDaemon 被当成已安装。
- 小米、已安装组件苹果遥控器或语音门禁回归失败。

### 本轮结果

- 自动化：合并 `origin/main@706fe0b3` 后，公开模式 `swift build --disable-keychain` 通过；公开完整测试 1766 项 / 128 套件通过；`OnboardingFlowTests` 公开 130 项通过。加 `-Xswiftc -DSAYALL_SIRI_REMOTE_ENABLED` 后，独立 scratch path 的 `OnboardingFlowTests` 132 项通过，包含 `siriRemoteWithoutInstalledComponentKeepsSourceVisible` 和 `missingSiriRemoteComponentUsesInstallRecovery`；公开构建仍由 `publicBuildRemovesSiriRemoteCardsAndRepairsSavedSelection` 覆盖。
- 截图：生产离屏入口用公开兼容构建加 `-DSAYALL_SIRI_REMOTE_ENABLED` 生成 missing/installed × 中英 × 浅深 × 九页共 72 张 PNG，全部 2040 × 1600。`missing/*/09-complete.png` 四张与 installed 字节相同并显示语音检查通过，组件缺失时不可达，已排除；有效证据 68 张，组合 SHA-256 `87315a188c62b212147938f5ecd54a40c53f89cb024613e1ef238d6cbf944a73`，索引见 [`manifest.json`](../Screenshots/2026-11-29-onboarding-siri-visible-no-component/manifest.json)，原始字节在 `/Users/andy/SayAllEvidence/onboarding-siri-visible-no-component-20261129/` 和 PR 附件。截图源提交为 `4788350e`（合并 #1256 前）；#1256 的 HID 独占提示只在注入状态显示，不改变本次来源页和语音测试页截图的状态。
- 已逐张检查：`02-control-source` 的四张卡片（两代苹果 + 两代小米）在 missing/installed 都可见，苹果卡片可选；`07-voice-test` 在 missing 显示“安装组件 / Install Component”，installed 显示正常语音测试；其余页面无额外裁切、重叠或中文字号问题。苹果图片是公开兼容层占位图，不是私有 Siri Remote 真实产品图。
- 已知边界：英文 `04-remote` 的 `Open Bluetooth Connection` 按钮在首屏底部被既有布局裁切（中文页正常）；本 PR 未改布局，按独立工作项处理。真实管理员授权、取消/允许、组件安装完成、两代苹果遥控器真机语音和第三方文字上屏仍须签名候选包验收；静态截图和单元测试不能替代。

## 2026-11-26 页脚教程二维码入口

适用分支：`feat/community-help-qr-20261126`。本次只在每一步页脚左侧增加只读教程入口，并复用设置页的同一个二维码浮层；不改向导步骤、门禁、权限、设备、音频或持久化。完整步骤、失败判定和设置页用例见 [`CommunityHelpEntries.md`](CommunityHelpEntries.md)。

### 前置

- 使用公开模式本地测试包，或生产 `OnboardingView` 离屏入口；不要使用旧包。
- 手机安装抖音和小红书；真实扫码验收必须用手机。
- 覆盖中文/英文、浅色/深色和 `1020 × 772` 画布。

### 步骤

1. 从设置页「通用」→「重新运行设置向导」进入欢迎页。
2. 检查页脚左侧：二维码图标和「配置有问题？扫码关注抖音、小红书，了解教程」完整显示；右侧「开始设置」按钮位置不变。
3. 点击入口：打开浮层，标题「配置有问题？」、说明、两张二维码、卡片标题、扫码提示和右上角 x 关闭按钮完整；点击遮罩空白处、按 Esc 或右上角 x 都能退出。
4. 关闭后焦点回到入口；点「开始设置」仍按原门禁进入下一步。
5. 走到语音工具页的「继续」禁用态：页脚提示和入口换行但不重叠，主按钮不被挤出。
6. 中文/英文、浅色/深色各重复一次；中文不小于 12pt，英文入口最多两行。

### 预期

- 入口只读，不写设置、不重置向导、不触发连接或权限检查。
- 浮层与设置页入口完全相同；断网时二维码仍显示。
- 日志包含 `COMMUNITY_HELP action=requested|presented|closed source=onboarding`，不含二维码内容或用户内容。

### 失败判定

- 入口缺失、被裁切、中文小于 12pt，或挤占右侧主按钮，判定失败。
- 点击不打开浮层，或点击遮罩、Esc/「关闭」不能退出，或关闭后焦点不回到入口，判定失败。
- 打开浮层 后向导步骤、设备、权限或音频状态变化，判定失败。
- 断网时二维码缺失或发起网络请求，判定失败。

### 结果（2026-11-26）

- 公开模式构建通过；本地公开测试包 Build 444 通过 `verify-app.sh`。
- 定向测试 232 项通过，包含欢迎页新 `community-help` 离屏探针的注册与驱动；完整公开测试 1705 项 / 124 个 suite 通过。
- 真实窗口中文浅色：欢迎页入口可见，点击后浮层完整显示并可关闭；浮层截图见 [`CommunityHelpEntries.md`](CommunityHelpEntries.md#截图证据)。
- 生产离屏截图：欢迎页中文/英文 × 浅色/深色各一张，PNG 2040 × 1600；逐张查看入口、主按钮、换行和中文字号，无裁切或重叠。
- 真实手机扫码、英文/深色真实窗口逐项点击和断网状态仍待现场验收；截图不能替代。

## 权限拖动卡（2026-11-27）

适用分支：`feat/permission-drag-helper-20261127`。本次在保持权限门禁、步骤顺序、设备连接、音频和持久化不变的前提下，在输入监控/辅助功能打开系统设置后增加真实 App 拖动卡。完整案例、日志、回退和证据见 [`PermissionDragHelper.md`](PermissionDragHelper.md)。

### 验证步骤

1. 进入权限页，点击「输入监控」。预期：系统设置打开，拖动卡在列表下方，真实 app 图标和文件名完整，左边缘对齐列表，不覆盖权限行和 `+ / −`。
2. 把卡片拖入列表。预期：出现 40 × 40 拖影；松手后显示检查中/等待授权。
3. 系统密码或 Touch ID 弹窗出现。预期：卡片隐藏，弹窗完整可操作；取消后卡片重新出现，完成授权后自动关闭。
4. 点击「辅助功能」（macOS 27.0–27.2 显示为「设备控制和数据访问」，macOS 27.3 及以后显示为「系统与 App 保护覆盖」）。预期：macOS 27.2 及更早版本在长列表外侧显示拖动卡，优先右侧，空间不足时左侧或安全区，不覆盖任何权限行；macOS 27.3 及以后显示“系统与 App 保护覆盖”的分步引导卡，见 [`PermissionDragHelper.md`](PermissionDragHelper.md)。
5. 关闭系统设置，或在设置页「打开系统设置」。预期：卡片关闭；设置页复用同一动作，不新增按钮、不写设置。
6. 已授权后再次点击权限行。预期：系统设置仍可打开，但不显示拖动卡。
7. 浅色/深色、中文/英文、主屏/副屏各重复一次。预期：系统语义色、强调色、文字和布局正确；中文不小于 12 pt，英文不截断。

### 预期

- 拖动卡使用真实 bundle 图标、文件名和 `NSDraggingItem` 的 bundle URL；不使用 512 px 源图作为拖影。
- 卡片不覆盖权限行、开关、`+ / −` 或系统授权弹窗；找不到系统设置窗口时有安全区回退和「重新打开系统设置」。
- 权限门禁、继续条件、设备连接、音频、向导进度和现有「打开系统设置」按钮不变。
- 日志包含 `PERMISSION_HELPER action=requested|shown|hidden|drag_started|drag_ended|permission_granted|closed`，不含路径、窗口坐标、用户内容或第三方 App 私有状态。

### 失败判定

- 不出现卡片，或卡片覆盖权限行/开关/`+ / −`/系统授权弹窗，判定失败。
- 拖入后没有检查/等待状态，或授权成功后卡片不关闭，判定失败。
- 已授权后仍出现拖动卡，或卡片改变向导步骤、继续门禁、设备、音频或持久化，判定失败。
- 找不到窗口时没有回退，或关闭/重开/系统设置关闭路径不能收起卡片，判定失败。
- 中文小于 12 pt、英文截断、浅色/深色不可读，或副屏/Dock 安全区外，判定失败。

### 验证边界

- 单元测试和离屏截图只证明布局计算、资源/文案和接线；真实权限、真实拖动、Touch ID/密码、系统设置窗口、多显示器和正式签名 TCC 仍须现场验收。
- 正式签名升级后的权限连续性按发布流程和 `MacPreviewPermissionContinuity.md` 单独验证；ad-hoc 测试副本不能替代。

## 2026-12-16 移动来源按一次工具自动启用 Fn 点按

适用分支：`fix/mobile-voice-fn-tap-20261216`。本次修改 Onboarding 配对计划与提示显示条件：iPhone / Apple Watch 与微信小程序只上报语音会话开始/停止，不直接驱动目标 App 的 Fn 点按；选择 Typeless 时，`OnboardingVoicePairingPlan` 自动启用 Fn 点按转换；来源本身支持按一次手势时不再显示“遥控器只能按住”。不修改页面布局、来源可见性或真实语音链路。产品规则同步到 [`PRODUCT_SPEC.md`](../feature/first-run-onboarding/PRODUCT_SPEC.md) 与 [`platform-macos.md`](../feature/first-run-onboarding/platform-macos.md)。

### 验证分类

流程/能力门禁变化（配对计划与提示条件）。受影响范围：移动来源（iPhone / Apple Watch、微信小程序）× Typeless / Vokie / 其他工具的按一次与按住选择；未改变权限、连接、音频或持久化协议。

### 自动化

- `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter 'OnboardingVoicePairingPlanTests|OnboardingFlowTests'`：145 项、2 个套件通过。新增 `mobileSourcesEnableFnTapForToggleBindingsWithoutNativeFnDrive`、`mobileToggleToolPairingStagesFnTapForBothMobileSources`，并断言移动来源提示条件。
- 公开完整测试运行 1833 项 / 130 个套件；`releaseControlPlaneFixtureHasExecutableRegressionCoverage` 的发布控制面 Python 计时断言在并发 Release 构建负载下失败（19.8s > 15s），其余 1832 项通过；空载单独重跑该用例通过（299.5s）。该用例不涉及 Onboarding，但完整公开测试尚未在空载下一次整体通过。
- `SKIP_SWIFT_PACKAGE_BUILD=1 scripts/test.sh`：50 项自检通过；`verify-repository-governance.sh origin/main` 与 `check-repository-boundaries.sh` 通过。

### 离屏截图

- 使用公开兼容构建 `dist/SayAll.app` 的生产 `OnboardingView` 隐藏离屏入口，设置 `REMOTE_MIC_ONBOARDING_SCREENSHOT_CONTROL_SOURCE=apple_companion|web_remote`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_VOICE_TOOL=typeless`、中英、浅深，生成 2 来源 × 2 语言 × 2 外观 × 9 页 = 72 张 PNG，全部 `2040 × 1600`。
- 证据索引见 [`manifest.json`](../Screenshots/2026-12-16-onboarding-mobile-fn-tap/manifest.json)，原始字节在 `/Users/andy/SayAllEvidence/onboarding-mobile-fn-tap-20261216/full`；组合 SHA-256 `37be620c03f01fc1d277b2faf682ad66ea7ad5191d889681c13560a22aa7da8c`。
- 已逐张检查 8 张 `07-voice-test.png`：显示“按一下语音键开始说话，再按一下结束”/英文对应文案，不显示“遥控器只能按住”；抽查 `06-voice-tool`、`09-complete` 无裁切、重叠或中文字号问题。
- 公开兼容构建限制：不包含移动来源私有控制来源，`02-control-source` 仅显示小米来源；Web 来源右栏为公开占位（显示“下一步生成二维码”）。完整私有构建的来源卡、真实连接和真实语音/文字验收待完成。

### 构建与真实环境边界

- `SAYALL_PRIVATE_PLATFORM_MODE=public zsh scripts/build-app.sh`：Release 构建、资源组装和 ad-hoc 签名通过。
- 未执行真实 iPhone / Apple Watch / 微信小程序 / Android App 连接、真实音频、Typeless / Vokie 文字上屏和完整私有构建；离屏截图与单元测试不能替代这些现场验收。

## 2026-12-17 语音测试手势提示与重跑整体关闭

适用分支：`fix/onboarding-gesture-close-20261217`。本次包含两项同属 Onboarding 的修改：

1. 修复语音测试页在只能按住的遥控器（小米、苹果）配按一次工具时，顶部把工具侧手势显示成“按一下语音键开始说话，再按一下结束”的错误；顶部和失败恢复提示改为控制设备的实际操作手势，第一条勾选继续确认工具侧设置。
2. 已进入过主页面的用户从设置页“重新运行设置向导”或连接页“添加新设备”重新运行 Onboarding 时，顶部右上角显示“关闭”按钮；关闭后恢复进入前的正式配置并回到对应设置或连接页。首次用户不显示该按钮。
3. 全路径审计补齐语音测试、手势选择、重启恢复和完成页门禁：Typeless/Vokie/其他工具都必须完成配置核对；手势变化使旧勾选失效；只显示来源与工具都支持的手势；旧不兼容绑定回退文档默认计划，显式新选择优先于旧手势；重启停在语音测试页时重新暂存配对计划；只有单次 `passed` attempt 的非手动文字才点亮“文字已经出现”；完成页再次核对 SayAll 语音配置。

影响分类：流程/能力变化（新增整体关闭路径、持久化重跑快照、语音测试与完成页门禁、手势选择和重启恢复）和受影响页面文案变化。产品规则同步到 [`PRODUCT_SPEC.md`](../feature/first-run-onboarding/PRODUCT_SPEC.md)、[`platform-macos.md`](../feature/first-run-onboarding/platform-macos.md) 与 [`design-qa.md`](../design-qa.md)。

### 验证步骤

1. 首次安装或未完成 Onboarding 的用户进入欢迎页和语音测试页。预期：顶部没有关闭入口；未完成时调用重跑接口也不会出现关闭能力。
2. 已完成并进入主页面的用户从“设置 → 重新运行设置向导”进入 Onboarding。预期：从欢迎页到完成页，顶部右上角持续显示圆形灰色关闭图标（无文字、无按钮边框）；点击后回到设置页，恢复进入前的语音工具、控制来源、语音键、Fn 点按、小米型号和手势配置；不写入新的完成事件。
3. 已完成用户从“连接 → 添加新设备”进入 Onboarding 后点击“关闭”。预期：回到连接页；配置恢复和步骤 2 一致。
4. 在重跑中改变语音工具、控制来源，进入语音测试暂存 Fn 点按配置，并通过语音测试点击“继续”（覆盖正式 verified Binding）后再点击“关闭”。预期：正式语音键、Fn 点按、Chromecast 模式、已验证 Binding、小米型号选择、语音工具、音频设备选择、输出音量、自定义映射开关和用户按键映射恢复到重跑前；重跑中临时启用的苹果遥控器恢复为进入前状态。
5. 重跑过程中退出并重新启动 App。预期：仍显示保存的 Onboarding 页面，顶部仍有“关闭”按钮；关闭后仍能恢复进入前配置和对应返回页面。
6. 重跑中正常走完全部步骤。预期：正常提交新配置并清除关闭入口；之后再次从设置或连接页重跑时重新出现关闭按钮。
7. 小米遥控器 + Typeless 进入语音测试页。预期：顶部显示“按住语音键说话，说完松开”/“Hold the voice button while speaking, then release it”；第一条勾选确认 Typeless 为“按一下开始，再按一下结束”；下方显示“遥控器只能按住，无线麦 SayAll 会换算成一次点按；工具里仍选‘按一下’”。
8. 小米遥控器 + 其他语音工具 + 已保存“按一次”绑定进入语音测试页。预期：顶部仍显示按住；第一条勾选仍为工具侧按一下；桥接小字保留。
9. 小米遥控器 + 其他语音工具 + 默认按住配置进入语音测试页。预期：顶部显示按住；第一条勾选为“按住说话”或“长按模式”快捷键设为 Fn；不显示桥接小字。
10. 小米遥控器 + Typeless 触发语音未开始/未结束恢复提示。预期：提示按按住/松开描述，不出现“按一下开始、再按一下结束”。
11. 支持按一次的来源（iPhone / Apple Watch、Web）配合按一次工具。预期：顶部继续显示“按一下语音键开始说话，再按一下结束”，不显示“遥控器只能按住”。
12. 中文、英文、浅色、深色下检查 `1020 × 772` 窗口。预期：圆形灰色关闭图标位于顶部右上角，不显示文字或带边框按钮样式，不遮挡阶段导航、进度条、红黄绿窗口按钮或页面内容；中文最终显示字号不小于 12pt；页面无裁切或内部滚动。
13. 分别在 iPhone / Apple Watch、网页版来源下选择 Typeless 和 Vokie。预期：Typeless 不显示“按住/按一次”按钮；新选 Vokie 时只显示按住说话指引，不显示手势按钮；未选择控制来源时不显示手势按钮。
14. 在语音测试页分别测试 Typeless、Vokie 和其他语音工具：不勾选第一条语音工具确认、第二条麦克风确认，其他工具不勾选输入法确认，或 SayAll 语音配置/音频输出/工具运行状态不满足时，“继续”不可用且页面状态与未满足项一致。用手动键盘输入文字不能让“文字已经出现”通过。
15. 构造一次语音会话，确认在单次 attempt 未进入 `passed` 前“文字已经出现”不点亮；文字先于松键出现且音频随后排空时，排空完成后应立即通过；若十秒截止已记为失败，迟到文字不得重新点亮通过。
16. 在语音测试页暂存计划后强制退出并重启 App；预期仍停在语音测试页，重新进入时会暂存当前配对计划，真实测试通过后提交 verified Binding；从普通按键页返回语音测试页也保留可提交状态。重跑中执行相同操作后点击“关闭”，仍恢复进入前配置。
17. 保留 Vokie 旧手势记录，在设置中切换为按住说话后重跑向导。配对计划和语音测试提示均应为按住说话。若旧 Binding 与当前工具/来源不兼容（如 Typeless + 按住），预期回退到文档默认计划而不是空计划。仅在真实测试通过后更新 verified Binding。
18. 在完成页前模拟 SayAll 自身语音键配置与当前配对计划不一致，并分别模拟权限、连接、音频能力退化。预期：完成页阻止继续；能力退化时“修复受影响项目”分别回到权限、遥控器或音频页，能力正常而语音配置异常时回到语音测试页。

### 失败判定

- 只支持按住的遥控器上，语音测试页顶部或恢复提示再次出现“按一下语音键开始说话，再按一下结束”或“按一下开始”，判定失败。
- 桥接场景缺少“遥控器只能按住”换算说明，或把工具侧按一下勾选误删，判定失败。
- 首次用户出现关闭入口，或任何用户能从关闭入口进入未完成的主页面，判定失败。
- 关闭后没有恢复重跑前的语音工具、控制来源、语音键、Fn 点按或小米型号，或错误写入完成事件，判定失败。
- 从设置页或连接页重跑后关闭没有回到对应页面，或重跑中启用的苹果遥控器未恢复进入前状态，判定失败。
- 关闭入口仍为带文字或边框的按钮、不是圆形灰色图标，遮挡顶部导航、进度条、窗口按钮或页面内容，或中文小于 12pt，判定失败。
- Typeless 或未选择来源时仍显示无效手势按钮、手势切换后旧工具侧勾选未失效、显式新手势被旧 verified Binding 覆盖或旧不兼容 Binding 让配对计划为空，判定失败。
- 未勾选核对卡、SayAll 配置异常、音频/工具未就绪或单次 attempt 未进入 `passed` 时“继续”可用，或失败后迟到文字仍点亮“文字已经出现”，判定失败。
- 重启停在语音测试页后无 staged Binding 可提交，或完成页对 SayAll 语音配置异常仍允许完成，判定失败。

### 自动化与构建结果

- `swift build --disable-keychain`：通过。
- `swift test --disable-keychain`：当前提交 1849 项 / 130 个套件通过。
- `swift test --disable-keychain --filter 'OnboardingFlowTests|OnboardingVoicePairingPlanTests|FirstUse|LocalizationTests'`：173 项、5 个套件通过。新增或更新 `holdOnlyRemoteShowsHoldInstructionWhileToolCheckboxStaysToggle`、`voiceTestCompletionRequiresConfigurationConfirmationForEveryTool`、`verifiedTranscriptRequiresPassedAttempt`、`changingResolvedVoiceGestureRequiresReconfirmingToolSetup`、`gestureChoicesOnlyShowModesSupportedByBothSourceAndTool`、`explicitPreferredGestureOverridesOlderVerifiedBindingGesture`、`incompatibleSavedBindingFallsBackToDocumentedOnboardingPlan`、`resumingAtVoiceTestRestagesPairingPlan`、`completionRequiresSayAllVoiceConfigurationStillReady`、`rerunFromMainSurfaceCanCloseAndRestoresSavedConfiguration`、`freshnessAndRelaunchRulesForRerunClose`、`rerunFromMainSurfaceShowsCloseButtonAndReturnsToMainSurface`、`voiceTestGestureCheckboxFollowsTheResolvedGesture` 和 `completedUpdateOpensPermissionRepairOnlyWhenARequiredPermissionIsMissing`。其中 `rerunFromMainSurfaceCanCloseAndRestoresSavedConfiguration` 覆盖重跑中已通过语音验证（覆盖正式 verified Binding 并删除试用快照）后关闭，仍恢复原 verified Binding、语音键、Fn 点按、Chromecast 模式、音频设备、输出音量、自定义映射开关和向导状态；全路径审计测试覆盖核对卡、单次 `passed` attempt、手势交集、显式手势优先、旧绑定回退、重启暂存和完成页复核。
- `SAYALL_PRIVATE_PLATFORM_MODE=public zsh scripts/build-app.sh`：Release 构建、资源组装与 ad-hoc 签名通过。
- `SKIP_SWIFT_PACKAGE_BUILD=1 scripts/test.sh`：50 项自检通过（`RESULT passed=50 failed=0`）。
- `bash scripts/verify-repository-governance.sh`：通过。
- 合并最新主线 `2398963d` 后（合并提交 `d7aed6da`）：目标测试 173 项 / 5 个套件、`SKIP_SWIFT_PACKAGE_BUILD=1 scripts/test.sh` 50 项和治理检查再次通过；该次主线合并只更新 2.1.0 发布元数据与 release 脚本。

### 离屏截图

- 使用公开构建 `dist/SayAll.app` 的生产 `OnboardingView` 隐藏离屏入口（`Sources/RemoteMic/OnboardingScreenshotRenderer.swift`），设置 `REMOTE_MIC_ONBOARDING_SCREENSHOT_DIR`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_LANGUAGE=zh-Hans|en`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_APPEARANCE=light|dark`。
- 重跑状态：`REMOTE_MIC_ONBOARDING_SCREENSHOT_RERUN_FROM_MAIN=1`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_VOICE_TOOL=other`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_CONTROL_SOURCE=xiaomi_remote`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_PREFERRED_GESTURE=toggle`，共 2 语言 × 2 外观 × 9 页 = 36 张 PNG，全部 `2040 × 1600`。逐张通过 3×3 联系表检查窗口 chrome、阶段导航、右上角“关闭”按钮、状态卡、右栏、裁切、对比度和中文字号；另单独查看中文浅色与英文深色 `07-voice-test.png` 原图，确认顶部为按住提示，第一条勾选为工具侧按一下，桥接小字完整。
- 定向核对 6 张：首次用户中文浅色/英文深色的欢迎页与语音测试页（均无关闭按钮，默认按住模式），以及重跑默认按住模式的中文浅色/英文深色语音测试页（有关闭按钮、按住提示、无桥接小字）。
- 全路径审计补充 3 张（`focused/`，PNG，2040 × 1600）：`REMOTE_MIC_ONBOARDING_SCREENSHOT_RERUN_FROM_MAIN=1`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_CONTROL_SOURCE=apple_companion`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_VOICE_TOOL=typeless|vokie`，分别生成中文浅色 Typeless、英文深色 Typeless 和中文浅色 Vokie 的 `06-voice-tool.png`。逐张查看确认：Typeless 不显示无效手势按钮；Vokie 显示“按住说话 / 按一次说话”；标题、导航、右栏、关闭按钮和中英文文字无裁切。
- 证据索引见 [`manifest.json`](../Screenshots/2026-12-17-onboarding-gesture-close/manifest.json)；原始字节保存在仓库外目录 `/Users/andy/SayAllEvidence/onboarding-gesture-close-20261217/`，共 45 张，组合 SHA-256 `ab875258dd28dc0ec677d7095af7d9c1a3ba81b818f605681dcd32285e5535bc`。新增 3 张已作为 `github-pr-media` 补充评论附件上传到 PR #1383（`issuecomment-7808317670`）。

### 验证边界

- 单元测试与离屏截图只证明状态恢复、门禁、按钮显隐、文案和静态布局。
- 未在本轮执行真实小米遥控器按住/松开、真实 Typeless/其他语音工具文字上屏、真实设置页/连接页点击关闭后的窗口切换现场、苹果遥控器组件启用与会员权益现场；这些仍需签名候选包和真机验收。

## 2026-12-19 语音测试文字等待窗口延长

适用分支：`fix/onboarding-transcript-deadline-20261219`。基于最新 `origin/main` `8ac4e6a4`，把松开语音键后等待第三方工具提交文字的上限从 3 秒延长到 10 秒；不改变终态失败后迟到文字不得重新点亮通过的规则，不改界面布局、文案、移动 Fn 点按、音频排空或 HID 路径。

### 验证分类

流程/能力门禁变化（文字等待超时窗口）。受影响范围：Onboarding 语音测试页的所有控制来源和语音工具，重点是 Typeless 等出字超过 3 秒的第三方工具。

### 自动化

- `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter 'OnboardingFlowTests|OnboardingVoicePairingPlanTests'`：163 项、2 个套件通过。
- 新增 `voiceTranscriptDeadlineAllowsSlowTypelessTranscription`：断言 `FirstUseVoiceAttemptPolicy.transcriptDeadlineSeconds >= 10`，并确认 `OnboardingView` 使用该策略常量而不是硬编码 3 秒。
- `SKIP_SWIFT_PACKAGE_BUILD=1 scripts/test.sh`：50 项通过；`verify-repository-governance.sh origin/main` 与 `check-repository-boundaries.sh` 通过。
- 证据与根因记录见 [`Bugs/2026-12-19-onboarding-transcript-deadline.md`](../Bugs/2026-12-19-onboarding-transcript-deadline.md)。

### 构建与离屏截图

- `SAYALL_PRIVATE_PLATFORM_MODE=public zsh scripts/build-app.sh`：Release 构建、资源组装与 ad-hoc 签名通过。
- 使用公开构建 `dist/SayAll.app` 的生产 `OnboardingView` 隐藏离屏入口，设置 `REMOTE_MIC_ONBOARDING_SCREENSHOT_CONTROL_SOURCE=apple_companion|web_remote`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_VOICE_TOOL=typeless`、中英、浅深，生成 2 来源 × 2 语言 × 2 外观 × 9 页共 72 张 PNG，全部 `2040 × 1600`。
- 逐张检查 8 张受影响语音测试页 `07-voice-test.png`：最新主线样式下标题、顶部手势提示、核对卡、输入框、右侧实时检查和底部按钮无裁切或重叠。
- 证据索引见 [`manifest.json`](../Screenshots/2026-12-19-onboarding-transcript-deadline/manifest.json)，原始字节在 `/Users/andy/SayAllEvidence/onboarding-transcript-deadline-20261219/full`，组合 SHA-256 `f1faa86a12047f9216fa98cdf9cac1353a55716ec8609a0e219285753bf3231f`。公开兼容构建不包含移动来源私有卡片，`02-control-source` 仅显示公开可用的小米来源，Web 来源右栏显示“下一步生成二维码”占位。

### 真实环境边界

- 本轮没有执行真实 Typeless 复测；用户反馈多次出字超过 3 秒，需用签名候选包确认文字在 3～10 秒内出现时“文字已经出现”自动勾选且“继续”可用。
- 超过 10 秒仍无文字时仍按既有规则显示失败；迟到文字不得重新点亮通过。
- 真实 iPhone、Apple Watch、微信小程序、Android App 连接、音频、Typeless / Vokie 文字上屏和完整私有构建仍未验收；离屏截图与单元测试不能替代现场验收。
