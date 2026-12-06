# 重复档案合并丢失迁移的按住模式

- 时间：2026-11-29
- 状态：已修复，待新构建真机复验
- 影响范围：同一遥控器存在 HID/BLE 重复档案，且主档缺少某个迁移生成的按住模式、旧档仍保留该模式
- 用户反馈：下键已配置「单击 = 鼠标向下」「双击 = Simplenote」「按住 = 重复单击动作」，但按住仍不移动鼠标

## 现象与证据

- 现场运行 `/Applications/SayAll.app` `2.0.12 (Build 471)`，该版本已包含运行时修复 `d721f3fb`。
- 用户手动重新选择下键「按住 = 重复单击动作」后，连续移动立即恢复。运行时快照和双击识别不是剩余故障。
- 活动档案的下键单击为 `mouseMoveDown`、距离 `20`，双击为打开 Simplenote，但 `buttonInteractionSettings.modes` 没有 `down`，`migratedRepeatButtons` 也没有 `down`。
- 合并前快照中的同一设备旧档案保留 `down = repeatSingle`，并在 `migratedRepeatButtons` 中包含 `down`。
- 新增回归 `duplicateHIDMergeKeepsMissingMigratedHoldMode` 在修复前失败：
  `settings.interactionSnapshot(for: .down).mode` 实际为 `.once`，期望 `.repeatSingle`；
  合并后也没有下键迁移标记。

## 根因

- `AppSettings.deduplicateRemoteProfiles` 对同身份档案调用 `mergingRemoteProfile(kept, with: discarded)`。
- `mergingInteractionSettings` 在旧档 `hasCustomInteractionSettings(discarded) == false` 时直接返回主档。
- 迁移生成的 `repeatSingle` 被归类为“非自定义交互设置”，即使主档完全没有该按键的按住模式，也不会补入。
- 主档自身没有下键按住：它的迁移跳过了带双击的按键。合并后只剩 `.once`，按住不会启动鼠标连续移动。
- 从历史快照合并的 `mergingRecoveredInteractionSettings` 有同样的早退条件；纯迁移快照会在恢复时丢失同一按住模式。本修复同时覆盖运行期去重和历史恢复两条路径。

## 修复

- 交互设置改为真正的按字段补齐：旧档的 `modes` 和手势时间只在主档缺失或仍为默认值时带入。
- 主档显式保存的按住值优先，包括显式 `once`；不会被旧档的迁移重复值覆盖或恢复。
- 只有旧档中带迁移标记且值为 `repeatSingle` 的模式才保留迁移标记；显式模式不会伪装成迁移值。
- 主档和旧档都为空时仍返回空，不改变既有配置形状。
- 历史快照恢复也改为补齐缺失模式和时间，不再因旧快照只有迁移模式而整段跳过。
- 新增回归：
  - `duplicateHIDMergeKeepsMissingMigratedHoldMode`：合并后补齐下键迁移 `repeatSingle`，并恢复鼠标连续移动所需的运行时模式；
  - `duplicateHIDMergeDoesNotRestoreExplicitlyClearedHoldMode`：主档显式 `once` 不被旧档迁移值覆盖；
  - `recoveryPreservesMigratedHoldModeMissingFromActiveProfile`：从合并前快照恢复时同样补齐下键迁移按住。

## 验证

- 修复前定向测试失败，实际 `.once`；修复后三个新增测试通过。
- `RemoteProfilePersistenceTests|RemoteProfileContinuityTests|RemoteButtonInteractionTests` 共 123 项通过。
- 公开模式全量测试通过：1762 项测试、128 个套件（`--no-parallel`）。
- `scripts/test.sh` 自测 50 项通过；`git diff --check`、仓库边界检查和治理检查结果随 PR 记录。
- 未修改用户配置；已损坏的活动档案不会自动改写，用户手动设置的按住值保持有效。
- 当前 `/Applications/SayAll.app` 2.0.12 (Build 471) 不包含本修复；必须安装包含本提交的新构建后再做 RC003 真机复验。

## 边界

- 不改变同型号不同设备的隔离规则；只有稳定硬件身份相同的重复档案才会进入合并。
- 不扩大合并冲突判定：双方都存在且不同的自定义交互设置仍不会被自动合并。
- 真机仍需验证：合并后按住方向键超过双击窗口后连续移动、松键立即停止、单独双击仍打开 Simplenote，以及重启后保持。
