# Sparkle 更新灰度测试手册

## 适用范围

- 适用版本：包含 `sparkle:phasedRolloutInterval` 的 Preview 和 Stable 候选。首个实测候选为 `2.1.6` Build `712`。
- 规则入口：[`RELEASING.md`](../RELEASING.md#sparkle-更新灰度)。
- 相关手册：[`MacReleaseBranchLifecycle.md`](MacReleaseBranchLifecycle.md)、[`AboutUpdateCenter.md`](AboutUpdateCenter.md)、[`CloudflareDownloadCDN.md`](CloudflareDownloadCDN.md)。

## 测试前准备

1. 记录候选 Tag、版本、Build、源码 Commit、staging Run/attempt 和 `phased_rollout_interval` 输入。未显式传入时按默认 `86400` 记录。
2. 下载候选两份 appcast（`appcast.xml`、`appcast-intel.xml`）和 `candidate-provenance.json`。
3. 确认当前 `releases/latest` 与 stable 频道指向同一正式版，且不是本次 Pre-release。
4. 准备当前稳定版 App。分组标识持久化在 App 用户默认值中；测试使用隔离测试用户或测试计划允许的默认值调整，不批量修改生产用户偏好。

## 用例 1：staged appcast 字段与签名

1. 检查两份 appcast 的 `<item>`：`sparkle:version`、`sparkle:shortVersionString`、`enclosure` 与 manifest 一致；记录 `pubDate`，并与构建或 staging 时间核对。
2. 当 `phased_rollout_interval` 非 0 时，确认两份 appcast 各恰好有一个 `<sparkle:phasedRolloutInterval>N</sparkle:phasedRolloutInterval>`，且 `N` 等于输入值。
3. 当输入为 `0` 时，确认两份 appcast 都没有该元素。
4. 运行 `scripts/verify-staged-release-assets.sh <manifest> <public-dir>`，确认通过。
5. 确认两份 appcast 都包含 Sparkle 签名块（`sparkle-signatures`），且 staging Run 中 `notarize-release.sh` 的 `sign_update --verify` 步骤成功。

预期结果：字段值等于 dispatch 输入，两架构一致，元素位于 `<item>` 内；签名字节未被修改。

失败判定：字段缺失、重复、格式错误、两架构不一致，或 `verify-staged-release-assets.sh` 失败。

## 用例 2：Preview publication 与频道字节

1. Preview publication 成功后，请求 `/mac/channels/preview/appcast.xml` 与 `/mac/channels/preview/appcast-intel.xml`。
2. 记录状态码、`Cache-Control`、`x-sayall-feed-sha256` 和响应体；与 GitHub 固定 Tag appcast 比较 SHA-256 和逐字节内容。
3. 检查 stable 两份频道仍返回发布前记录的正式版，且未被本次 Preview 发布修改。

预期结果：preview 两份返回 `200`、`Cache-Control: no-cache` 和匹配的 `x-sayall-feed-sha256`；响应体与固定 Tag 完全一致，保留 `sparkle:phasedRolloutInterval` 和 Sparkle 签名；stable 字节保持不变。

失败判定：preview 返回非 200、响应体不同、`x-sayall-feed-sha256` 不匹配、字段被剥离、stable 被修改或指向 Pre-release。

## 用例 3：Stable promotion 字段保留

1. 按 [`MacReleaseBranchLifecycle.md`](MacReleaseBranchLifecycle.md) 用例 7 晋升一个已发布 Pre-release。
2. 比较晋升前后的 GitHub 资产、appcast 和 provenance 名称、大小与 SHA-256。
3. stable 频道同步后，请求 `/mac/channels/stable/appcast.xml` 与 `/mac/channels/stable/appcast-intel.xml`，与固定 Tag 逐字节比较。

预期结果：晋升只修改 Release 分类；appcast 字节不变，`sparkle:phasedRolloutInterval` 原样保留；stable 两份与固定 Tag 一致。

失败判定：晋升重签、重建、剥离字段，或 stable 频道字节不同。

## 用例 4：客户端后台检查与手动绕过

1. 使用稳定版 App 和正式版默认设置，等待后台自动检查或关于页信息查询完成。
2. 在未命中分组的时间窗内（`now < pubDate + group × interval`），观察后台检查结果。
3. 点击“检查更新”，观察是否立即显示候选版本。
4. 在预览偏好下重复检查。

预期结果：

- 后台检查与关于页信息查询按组延迟。未命中分组时显示“已是最新版本”，不弹错误。
- 手动“检查更新”绕过灰度，立即显示候选版本和更新说明。
- 预览版只手动检查，不受灰度影响。

失败判定：后台检查绕过分组直接提示更新、手动检查被延迟或隐藏、预览版触发自动检查，或未命中分组时显示错误。

## 用例 5：紧急全量（`0`）

1. 用 `SPARKLE_PHASED_ROLLOUT_INTERVAL=0` 或 `phased_rollout_interval=0` 构建并发布新的 Preview。
2. 检查两份 appcast 均不包含 `sparkle:phasedRolloutInterval`。
3. 晋升正式版后，确认后台检查和手动检查都立即看到新版本。

预期结果：字段完全缺失，所有稳定版客户端不再受组延迟限制。

失败判定：appcast 仍包含字段、元素为空或自闭合、两架构不一致，或后台检查仍按组延迟。

## 专项核对

- [ ] 两份 appcast 的字段与 dispatch 输入一致，且 `verify-staged-release-assets.sh` 通过。
- [ ] Preview 频道两份 appcast 与固定 Tag 字节一致。
- [ ] Stable promotion 不改变 appcast 字节和字段。
- [ ] 手动“检查更新”绕过灰度；后台检查按组延迟；预览版不受影响。
- [ ] `0` 值不写入字段，紧急版本全量可见。

## 日志与证据收集

保存 `candidate-provenance.json`、两份 appcast、GitHub Release 资产摘要、preview/stable 频道响应头与 SHA-256、`verify-staged-release-assets.sh` 输出和客户端检查结果。不要保存 Sparkle 私钥、签名密钥或用户默认值中的分组标识。

## 自动化、代理实测与用户实测边界

自动化覆盖字段校验、双架构一致性、Preview publication 与 Stable promotion 的控制面静态门禁，以及 stable 频道字节比较 fixture。代理实测覆盖真实 `generate_appcast`、签名、公证、Preview publication 和 preview 频道同步；Stable promotion 尚未实测，需发布运行时验收。真实用户分组延迟和手动检查需在真实 App 与生产 feed 上验收，不能由 fixture 替代。

## 已执行记录

### 2026-12-29：2.1.6 Preview（Build 712）

- 源码 Commit：`2b16c791842aa2a5ae6d092a2768203ebb3a6029`（`origin/main`）。
- Staging Run：`52461547337`；Publication Run：`52469105680`；Release `v2.1.6` 为 Pre-release。
- 两份 appcast 均包含 `<sparkle:phasedRolloutInterval>86400</sparkle:phasedRolloutInterval>`；`pubDate` 为 2026-12-29 06:36:05 UTC（Apple Silicon）和 06:36:03 UTC（Intel）。
- Cloudflare preview 频道返回 `200`、`Cache-Control: no-cache`，两份响应体与 `x-sayall-feed-sha256` 均与 GitHub 固定 Tag appcast 一致：
  - `appcast.xml`：`c78aa685e1e2a335312408911b62320c4dbe6fe90b8053bcbbd700336e2e64cc`
  - `appcast-intel.xml`：`0d8c7dd2eb3d0eaa308a38b0bbb034b28a48aa8f22c8d035642db1c7d418c188`
- stable 频道仍为 `2.0.22`，不带 `sparkle:phasedRolloutInterval`。
- 未执行：真实客户端分组延迟与手动检查验收、Stable promotion 后的字段保留实测。
