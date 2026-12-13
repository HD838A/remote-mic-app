# macOS Stable promotion 在 feed 同步前要求 stable channel 已更新

## 状态

已修复。自动化回归覆盖 workflow 顺序、promote 阶段不再等待 stable channel，以及 sync 后的稳定 feed 字节校验。本次没有重新执行真实的 Stable promotion；下一次正式晋升是首次现场验证。

## 影响范围

- `macOS Stable Promotion` workflow（`.github/workflows/mac-stable-promote.yml`）。
- 晋升本体已经把目标 Release 从 Pre-release 改为 Stable 并设为 `releases/latest`，但 workflow 在同一个 Run 内失败，随后跳过 feed sync。
- `v2.0.21` 的 Tag、Release 资产、appcast 和 provenance 未被重新构建、签名、上传或替换。

## 错误证据

- 正式版：`v2.0.21`，`releases/latest` 指向 `v2.0.21`。
- 失败 Run：`48775200546` attempt 1，workflow `mac-stable-promote v2.0.21`，失败 Job 为 `Promote an existing Preview without rebuilding`，失败 step 为 `Promote and verify the selected Preview`。
- 失败信息：

```text
Cloudflare stable channel differs from the promoted candidate: appcast.xml
```

- 此时 `gh release edit` 已成功，目标 Release 已变为 Stable；但 workflow 的 feed sync step 尚未执行。
- 私有 sync Run `48783422685` 成功后，稳定频道已更新；同一 public Run `48775200546` attempt 2 成功。
- 已核对 attempt 1 的失败 step 和当前 `releases/latest`，与上述顺序一致。

## 根因

1. `scripts/promote-preview-release.sh` 在唯一远端突变 `gh release edit` 之后，立即轮询 Cloudflare stable 频道，要求 `appcast.xml`、`appcast-intel.xml` 已等于固定 Tag 资产。
2. `mac-stable-promote.yml` 把 `sync-update-feeds.mjs` 排在 promote step 之后，因此第一次执行时 stable channel 还没有被更新。
3. 顺序自相矛盾：promote 阶段等待一个尚未发生的 feed 变更，失败后 workflow 不会进入 sync step。

这与已修复的 Preview publication 顺序问题同源，见 `Bugs/2026-11-16-preview-publication-feed-order.md`。

## 修复

- 移除 `promote-preview-release.sh` 中 mutation 后等待 Cloudflare stable 频道的循环。
- 保留 release 分类、stable latest、资产集合、provenance、来源绑定，以及 GitHub 固定 Tag 与 `releases/latest` appcast 的逐字节验证。
- `mac-stable-promote.yml` 固定顺序为 preflight → promote/verify → sync → stable feed verify。
- 新增 `scripts/verify-stable-update-feed.mjs`：在 sync 成功后，对有界重试内的 `appcast.xml` 和 `appcast-intel.xml` 校验 Cloudflare stable 字节与固定 Tag 资产一致；失败则明确输出 appcast 名称并让 workflow 失败。
- Release 已经 Stable、仅 feed 待同步时，promote 只做只读复验，随后仍执行 sync 和 stable feed verify。

## 验证命令

```bash
scripts/test-macos-release-flow.sh flow
node --test scripts/test-update-feed-sync.mjs
node --test scripts/test-stable-update-feed.mjs
node --check scripts/verify-stable-update-feed.mjs
bash -n scripts/promote-preview-release.sh
zsh -n scripts/test-macos-release-flow.sh
```

本地结果：上述命令通过。静态回归同时确认 promote 脚本不再包含 `download.sayall.app/mac/channels/stable`，且 workflow 的 verify step 位于 sync step 之后。

## 验证边界

- 自动化覆盖脚本逻辑、固定 workflow 顺序和失败信息；未在本次重新执行真实 Stable promotion。
- 下一次正式晋升仍需观察：mutation 后 GitHub appcast 验证通过、sync 成功、Cloudflare 两份 stable appcast 在重试窗口内切换完成。
- 本修复不修改 Tag、Release 资产、appcast 内容、Cloudflare 配置、`updates.json` 或 stable latest。
