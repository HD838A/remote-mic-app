---
title: PKG 未选苹果遥控器组件时 Onboarding 不显示来源
subtitle: 2026-11-29 修复记录
template: doc
---
Lead: 用户安装 PKG 时未勾选可选的苹果遥控器组件，Onboarding 控制设备页就完全没有苹果遥控器。用户即使手上有苹果遥控器，也不知道第一步该做什么。修复后只要构建支持苹果遥控器，来源始终显示；组件仍由用户在语音测试页按需安装。

## 现象

- 首次安装 PKG 时，安装器的「苹果遥控器 Siri Remote」组件默认不勾选；只有检测到旧版已安装收据时才自动勾选。
- 用户未勾选该组件，随后连接苹果遥控器并进入 Onboarding。控制设备页的「实体遥控器」只有小米蓝牙遥控器 2 Pro 和小米蓝牙遥控器 2。
- 「更多控制方式」只包含构建启用的 iPhone / Apple Watch 和网页入口；没有苹果遥控器，也没有「安装组件」或下载组件的入口。
- 如果用户之前保存过苹果遥控器选择，进入向导时会被重置到控制来源页，仍然看不到苹果遥控器。
- 设置 → 连接与语音已有组件安装模块，但用户必须先发现设置页，Onboarding 没有给出任何提示。

## 根因

### 证据

- `packaging/virtual-mic-driver/distribution/apple-silicon.xml` 和 `intel.xml` 的 `siri-remote` choice 使用 `start_selected="siriRemoteSupportWasPreviouslyInstalled()"`；首次安装时该函数返回 false，因此组件默认不安装。
- `Sources/RemoteMic/OnboardingFlow.swift` 的 `availableControlSources` 原先只在 `siriRemoteComponentAvailable` 为 true 时追加 `.siriRemote`。
- `OnboardingBuildCapabilities.isSiriRemoteComponentAvailable` 用 Installer 收据或 helper + LaunchDaemon 判断组件状态。两者都不存在时返回 false，直接过滤掉苹果遥控器来源。
- `OnboardingPhysicalRemoteCard.ordered(availableSources:)` 只在来源包含 `.siriRemote` 时生成两代苹果遥控器卡片；`OnboardingView` 的「更多控制方式」只读取 `.appleCompanion` 和 `.webRemote`，没有苹果遥控器兜底入口。
- `OnboardingView.prepareForStep` 在已保存来源为 `.siriRemote` 且来源不可用时调用 `selectControlSource(.unselected)` 并退回控制来源页。
- `feature/first-run-onboarding/platform-macos.md` 和 `PRODUCT_SPEC.md` 当时明确要求「收据缺失时隐藏卡片」。因此这是规范层面的死路，不只是代码漂移。

### 判断

Installer 收据和 helper 表示的是「可选组件是否已安装」，不是「当前构建是否实现苹果遥控器」。构建能力由 `SAYALL_SIRI_REMOTE_ENABLED` 和 Apple Package 决定；组件缺失应当决定是否显示安装操作，而不是让用户看不到来源。PKG 默认不勾选组件，导致首次安装且使用苹果遥控器的用户稳定落入这个死路。

2026-11-25 的修复已接受 App 内安装 helper、但无 Installer 收据的状态；它没有覆盖「收据和 helper 都不存在」的情况。两个状态共享同一个错误前提：把安装状态当成来源可见性门禁。

## 修复

1. `OnboardingBuildCapabilities.availableControlSources` 改为只看构建能力：`SAYALL_SIRI_REMOTE_ENABLED` 时始终追加 `.siriRemote`，不再接收组件可用性参数。
2. `OnboardingView` 删除来源可见性的组件覆盖参数；组件安装状态仍通过 `siriRemoteComponentInstalledOverride` 和 `model.isSiriRemoteHelperInstalled` 供语音测试页使用。
3. Onboarding 可用性日志改为 `receipt_present`、`component_installed`、`source_visible`，明确区分组件安装状态和来源可见性。
4. 组件安装保持用户主动触发：语音测试页只在组件缺失时显示「安装组件」，点击后走现有 `installSiriRemoteComponentForOnboarding()` 和 SMJobBless；PKG 默认勾选不变，不增加自动安装或启动时安装。
5. 离屏截图入口删除 `REMOTE_MIC_ONBOARDING_SCREENSHOT_SIRI_REMOTE_INSTALLED`；`REMOTE_MIC_ONBOARDING_SCREENSHOT_SIRI_COMPONENT_INSTALLED` 继续控制语音测试页的安装状态。
6. 同步更新 `feature/first-run-onboarding/PRODUCT_SPEC.md`、`platform-macos.md`、`Testing/FirstRunOnboarding.md`、`Testing/SiriRemoteComponentInstall.md`、`TODO.md` 和自动化测试。

## 验证

- 构建与自动化（2026-11-29，合并 `origin/main@706fe0b3` 后）：公开模式 `swift build --disable-keychain` 通过；公开完整 `swift test --disable-keychain` 1766 项 / 128 套件通过；`OnboardingFlowTests` 公开 130 项通过。加 `-Xswiftc -DSAYALL_SIRI_REMOTE_ENABLED` 后，独立 scratch path 的 `OnboardingFlowTests` 132 项通过，包含 `siriRemoteWithoutInstalledComponentKeepsSourceVisible` 和 `missingSiriRemoteComponentUsesInstallRecovery`；公开构建用例 `publicBuildRemovesSiriRemoteCardsAndRepairsSavedSelection` 通过。
- 截图：生产离屏入口用公开兼容构建加 `-DSAYALL_SIRI_REMOTE_ENABLED` 生成 missing/installed × 中英 × 浅深 × 九页共 72 张 2040 × 1600 PNG。missing 的 `09-complete` 四张与 installed 字节相同并显示语音检查通过，组件缺失时不可达，排除后有效证据 68 张；索引、逐文件 SHA-256 和组合哈希见 [`manifest.json`](../Screenshots/2026-11-29-onboarding-siri-visible-no-component/manifest.json)，原始字节在 `/Users/andy/SayAllEvidence/onboarding-siri-visible-no-component-20261129/`。截图源提交为 `4788350e`；#1256 的 HID 独占提示不影响这些截图状态。
- 截图结论：控制来源页四张卡片在未安装组件时仍显示，苹果卡片可选；语音测试页在 missing 显示“安装组件 / Install Component”，installed 显示正常语音测试。其余页面无额外裁切、重叠或中文字号问题。
- 已知限制：私有 Siri Remote UI 包与当前源码版本不匹配（缺少所需类型）。截图使用公开兼容层占位遥控器图；它不影响来源可见性结论，但不能作为真实产品图证据。英文 `04-remote` 的“Open Bluetooth Connection”按钮被既有布局裁切，本 PR 未改，需独立修复。
- 待现场验收：签名候选包上的真实管理员授权、取消/允许、组件安装完成、两代苹果遥控器连接与语音文字上屏。PKG 默认仍不勾选组件，向导不会自动安装。

## 边界

- 本次不改变 PKG 的组件默认值，不自动安装 helper，不改变 SMJobBless 授权、组件签名、音频、会员、HID 或语音键生命周期。
- 公开构建仍不包含苹果遥控器实现，来源和卡片继续隐藏。
- 构建支持但组件缺失时，用户可以选择苹果遥控器并完成连接与普通按键；语音测试页仍要求先安装组件，再通过真实音频和文字门禁。
- 真实管理员授权、取消/允许、组件安装完成仍须用签名候选包验收。两代苹果遥控器真机语音和第三方文字上屏也须现场验收。单元测试和离屏截图不能替代。
