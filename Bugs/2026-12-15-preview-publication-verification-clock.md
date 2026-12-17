# Preview publication 的公开验证计时从 feed hook 之前开始

## 状态

修复验证中。`v2.0.23` 的 staging、资产和真实 Sparkle UI attestation 已完成；publication 在 feed 同步后因公开验证窗口过期而把候选回退为 Draft。

## 影响范围

- macOS Preview publication workflow 的公开验证阶段。
- 候选 Release、Tag 和已上传资产保持不变；失败时 workflow 按既有设计回退为 Draft。
- stable feed 和 `releases/latest` 未改变。

## 错误证据

publication run `49555221163` attempt 1：

```text
2026-12-15T13:50:37 PUBLIC RELEASE HOOK STARTED
2026-12-15T14:02:44 PUBLIC RELEASE HOOK PASS
2026-12-15T14:02:44 Public verification deadline exceeded; retracting candidate
```

feed 同步实际耗时约 12 分钟。同步成功后没有剩余公开验证时间，脚本立即回退候选，而不是执行 GitHub 和 CDN 字节验证。

attempt 3 重试仍在 feed 同步完成后失败，说明这不是单次网络抖动。

## 根因

`scripts/publish-preview-release.sh` 在公开 Release 之前设置 `public_verification_deadline = SECONDS + 300`。随后执行可长达数分钟的 feed 同步 hook。hook 完成时，固定 300 秒窗口已经过期。

## 修复

- 把公开验证窗口的起始时间移动到 feed 同步 hook 完成之后。
- 保留既有总发布 deadline 和失败回退行为。
- 新增回归测试：hook 运行时间长于公开验证窗口，验证脚本仍能完成公开字节和频道校验。

## 验证

- `python3.14 scripts/test-private-platform.py PublicationFlowTests`：13 tests passed。
- `./scripts/test-macos-release-flow.sh`：78 tests passed，release flow fixtures passed。
- PR CI 和合入后 publication run 待完成。
- 发布成功后核对 `v2.0.23` 非 Draft、preview feed 为 `2.0.23`、stable feed 和 `releases/latest` 保持 `v2.0.22`。

## 验证边界

本修复只调整公开验证计时的起点，不重新构建、不重新签名，也不改变 staging 资产、UI attestation、feed 同步内容或 stable 渠道。若 feed 同步失败或总 publication deadline 耗尽，候选仍保持 Draft 并报告失败。
