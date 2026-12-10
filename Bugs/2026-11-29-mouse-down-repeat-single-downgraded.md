# 下键鼠标按住被双击配置降级为单次

- 时间：2026-11-29
- 状态：运行时降级已修复；2.0.12 现场复验又发现档案合并丢失同一按住模式，见[后续记录](./2026-11-29-profile-merge-drops-migrated-hold-mode.md)
- 影响范围：具有旧迁移 `repeatSingle`、同时配置了双击的鼠标移动按键
- 用户反馈：下键已配置「单击 = 鼠标向下」「双击 = Simplenote」「按住 = 重复单击动作」，但按住不移动鼠标

## 现象与证据

- 当前运行包：`/Applications/SayAll.app`，`2.0.11 (Build 461)`。
- 实际活动映射位于 `unifiedBaseBindings`，不是旧的 `buttonBindings`；下键为 `mouseMoveDown`，距离 `20`，双击为 `openCustomApplication`。
- `buttonInteractionSettings.modes.down = repeatSingle`，同时 `migratedRepeatButtons` 包含 `down`。
- 新增回归 `migratedMouseRepeatSingleSurvivesDoubleClick` 在修复前失败：
  `settings.interactionSnapshot(for: .down).mode` 实际为 `.once`，期望 `.repeatSingle`。
- 根因位于 `Sources/RemoteMic/AppSettings.swift` 的 `interactionSnapshot(for:profileID:opaque:)`：旧的迁移重复模式只要遇到 `recognizesDouble` 就被降级为 `.once`，没有区分鼠标连续动作和键盘一次性动作。
- 降级后 `RemoteButtonInteractionController` 不再启动鼠标 motion；按住时没有连续移动，松手最多只补一次 20 点移动。双击第二下仍会打开 Simplenote，进一步掩盖单击移动。

## 修复

- 只在单击动作不是鼠标移动时，才因迁移重复 + 双击把 `repeatSingle` 降级为 `once`。
- 鼠标移动保留 `repeatSingle`；已有交互控制器会在双击窗口结束后启动连续移动，双击仍可被识别。
- 新增回归覆盖：
  - 迁移 `repeatSingle` + 鼠标单击 + 双击 → 运行时仍为 `repeatSingle`；
  - 迁移 `repeatSingle` + 键盘单击 + 双击 → 运行时仍退回 `once`，避免恢复旧的键盘一次性动作。

## 验证

- 修复前定向测试失败；修复后 `migratedMouseRepeatSingleSurvivesDoubleClick` 通过。
- `RemoteButtonInteractionTests` 全组 44 项通过。
- 公开全量重跑通过：1759 项测试、128 个套件；首次运行出现 1 个未定位的瞬时失败，重跑同命令全通过。
- 公开本地包构建 `Build 468` 成功，已安装到 `~/Applications/SayAll.app`；该构建来自本工作树，`dirty=true`，用于现场复验。
- 待补：RC003 真机复验；当前运行中的 `/Applications` Build 461 不含本修复，必须替换为包含本提交的新构建后才可现场验证。
- 2026-11-29 后续：v2.0.12 (Build 471) 已包含本运行时修复，但现场按住仍不移动。活动档案缺少下键 `repeatSingle`，合并前旧档仍有该值；第二个缺陷已由[重复档案合并记录](./2026-11-29-profile-merge-drops-migrated-hold-mode.md)修复。用户手动设置按住后移动恢复，说明本运行时规则本身有效。

## 边界

- 不改用户的按键、双击、距离或按住配置；修复只在运行时解析时生效。
- 不改变键盘动作在双击存在时的旧降级规则。
- 真机仍需验证：按住超过双击窗口后连续移动、单独双击打开 Simplenote、松键立即停止。
