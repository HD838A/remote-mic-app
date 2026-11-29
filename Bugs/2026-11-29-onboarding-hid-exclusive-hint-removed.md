# 遥控器 HID 被独占时 Onboarding 不再说明原因，用户无法完成普通按键检查

- 时间：2026-11-29
- 状态：候选修复；自动化与生产视图离屏渲染通过，真实 Karabiner-Elements 独占环境待验收
- 影响范围：macOS；2.0.0 之后所有版本；实体小米遥控器且本机同时运行 Karabiner-Elements 或其他 HID 映射工具
- 功能点：Onboarding 遥控器页、HID 独占错误展示、普通按键门禁

## 现场证据

用户提供 2026-11-29 的加密 `.rmlog`（2.0.12，build 471，macOS 27，arm64）。受控解密后共 354 条记录，会话时间为 12:20:41–12:21:03 UTC。

- 遥控器蓝牙已连接：`BLE MODEL identified=rc003`、`BLE BATTERY level=80`、`remote action=connection phase=completed result=connected`。
- HID 设备反复打开失败：`HID MANAGER OPEN BLOCKED reason=exclusive_access karabiner_installed=true result=-536870203`，`HID DEVICE PROBE BLOCKED / FAILED monitor=-536870203`；`-536870203` 即 `kIOReturnExclusiveAccess`。
- 权限正常：`HID PERMISSIONS input=true accessibility=true`，排除输入监控或辅助功能未授权。
- App 判定：`REMOTE CARD_READINESS ... buttons=unknown button_reason=hid_monitor_missing hid_monitor=false`。
- Onboarding 只收到语音键：`ONBOARDING REMOTE_INPUT observed=voice voice_count=1/2/3 control_count=0`，随后 `ONBOARDING EVENT kind=blocked step=remote failure=remote.button_not_ready`。
- 用户点过恢复卡动作：`12:20:54.967 kind=retry step=remote failure=remote.button_not_ready`，紧接着重新应用 HID 设置，仍返回 `-536870203`。
- 该步骤已持续 `elapsed_ms=581597`（约 9 分 42 秒），说明用户反复尝试仍未通过。

界面侧只有两类固定文案：

- 按键卡：`onboarding.remote.button_waiting` / `onboarding.remote.button_waiting_detail`，按过语音键后变为“刚才按的是语音键”。
- 恢复卡：`onboarding.recovery.remote.button_not_ready.title/detail/action`，详情为“重新建立连接，然后按当前控制界面上的任意普通按键”。

两者都不提“另一个输入工具占用”，而设置 → 连接与语音里的 `connection.voice_key_compatibility.karabiner_detail` 在 Onboarding 中不可见。

## 回归来源

2026-08-20 的 `7186a472`（fix: explain exclusive HID ownership during onboarding）把未收到按键时的按键卡详情设为 `model.hidStatus`，独占错误会原样显示在 Onboarding 遥控器页。

2026-09-24 的 `b9cd6815`（feat(onboarding): finalize device and voice tool onboarding）为满足 `PRODUCT_SPEC.md` “不能只显示监听已连接等技术状态”，删除了 `onboarding.remote.listener_status` 和 `model.hidStatus.text(using: localization)`，并在 `Tests/RemoteMicTests/OnboardingFlowTests.swift` 增加断言禁止恢复这两处引用。

删除后没有替代的用户可理解提示，但 `Testing/FirstRunOnboarding.md` 用例 4B-2（“确认页面显示『遥控器被其他输入工具占用』……点击重新检测”）、`feature/first-run-onboarding/README.md` 和 `testing.md` 仍保留该预期，文档与实现从 2026-09-24 起不一致。

## 修复

- 新增纯策略 `OnboardingHIDBusyPolicy`：只在 `.remote` 步骤、小米实体遥控器来源、尚未收到普通按键，且 HID 状态为 `button_mapping.error.exclusive_access(.karabiner)` 时返回提示；等待设备、已连接、权限错误和 Siri / Chromecast / 手机 / 网页来源都不触发。
- 复用已有的恢复卡作为唯一修复动作：独占时把标题换成“遥控器被其他输入工具占用”，详情换成对应工具的处理步骤，按钮仍是“重新检测按键”（`model.applyHIDSettings()`）；不新增第二张卡或第二个重试入口。
- 新增专属文案 `onboarding.remote.hid_busy.*`，避免把设置页的长句和“监听状态”技术字段搬回引导页；设置页的 `connection.voice_key_compatibility.*` 保持不变。
- `OnboardingScreenshotRenderer` 增加 `REMOTE_MIC_ONBOARDING_SCREENSHOT_HID_BUSY=karabiner|other` 注入点，并在注入时把遥控器视为已连接；只用于生产 `OnboardingView` 的离屏截图，不进入正常启动路径。

## 自动化验证

- `swift test --filter OnboardingFlowTests`：新增策略用例覆盖独占、通用占用、等待设备、已连接、权限、已收到按键、非遥控器步骤和非小米来源；同时保留“禁止恢复原始监听状态文案”的静态断言。
- `swift test --filter OnboardingFlowTests` 与完整 `swift test` 结果记录在交付说明。

## 真机边界

自动化只能证明状态映射与视图引用。真实 `kIOReturnExclusiveAccess` 仍需要在本机运行 Karabiner-Elements、对“小米蓝牙语音遥控器”开启 “Modify events” 后现场确认警告卡出现，并在关闭 “Modify events” 或设为 “Ignore” 后通过“重新检测按键”恢复。公开仓库不读取 Karabiner 私有配置，也不把安装状态当作占用证据。
