# Preview staging 冷 Swift 编译超过 600 秒超时

- 时间：2026-12-29
- 状态：已修复，等待受保护 staging 复验
- 影响范围：Mac Preview / Stable 受保护 staging 的冷构建
- 功能点：发布签名与双架构构建
- 简单描述：两条架构的 `app-swift-build` 在 600 秒预算处超时，staging 未生成签名产物
- 原始记录：[Run 52445374972](https://github.com/HD838A/remote-mic-app/actions/runs/52445374972)

## 证据

Run `52445374972`（源码 `8d5bfdf1`，版本 2.1.6 Build 712）的 `Sign, notarize, staple, and verify both variants` 在 2026-12-29 04:16:37Z 失败。阶段状态记录显示：

- `lane=intel stage=app-swift-build result=timeout elapsed=600s exit=124 limit=600s`
- `lane=apple-silicon stage=app-swift-build result=timeout elapsed=600s exit=124 limit=600s`
- 两条 lane 的 `app-build` 随之外层超时，未生成签名产物。

前两次成功 staging 的同一阶段已经贴近上限：

- Run `51904491768`（2.1.2）：`app-swift-build` 为 555 秒和 559 秒。
- Run `52087526000`（2.1.3）：`app-swift-build` 为 590 秒和 598 秒。

本次源码相对 2.1.3 增加了语音启动门控和宿主模型改动，冷编译时间超过 600 秒。失败日志没有网络或签名错误，退出码 124 表明是阶段预算超时。

## 根因与修复

根因是 `scripts/notarize-release.sh` 的固定 Swift 编译预算 `600` 秒已低于当前源码在 GitHub 托管 `xcode-27` runner 上的冷编译耗时。修复只调整内部阶段预算，不放宽签名、公证或来源门禁：

- Swift 编译：`600` → `900` 秒。
- App 组装外层：`900` → `1080` 秒（保持大于 Swift 编译预算）。
- 单架构 lane：`1140` → `1500` 秒。
- signed-release supervisor：`1200` → `1620` 秒。
- GitHub step 仍为 30 分钟（`1800` 秒），高于 supervisor。

同步更新 `RELEASING.md`、`Testing/MacSignedReleaseTimeout.md`、`Testing/MacReleaseRegression.md` 和 `scripts/test-macos-release-flow.sh` 的预算断言。

## 验证

- `./scripts/test-macos-release-flow.sh metadata`：通过。
- `./scripts/test-macos-release-flow.sh flow`：78 项 Python 测试、macOS 发布流程夹具、本地化门禁夹具和 13 项 Node 测试通过。
- `./scripts/verify-repository-governance.sh`、`git diff --check`：通过。
- 未覆盖边界：本次修复尚未在受保护 staging 上复验；合入后需使用同一版本 2.1.6 / Build 712 重新 staging，确认双架构冷构建在 900 秒预算内完成签名、公证和产物上传。
