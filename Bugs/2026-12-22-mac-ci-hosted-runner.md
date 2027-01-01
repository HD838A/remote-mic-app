# macOS CI 等待 GitHub 托管运行器后被取消

## 证据和边界

2026-12-22，[#1431](https://github.com/HD838A/remote-mic-app/actions/runs/51017517258/job/157509168908) 和 [#1444](https://github.com/HD838A/remote-mic-app/actions/runs/51070842966/job/157691003372) 的文件分类成功。公开构建作业等待约 15 分钟后取消。两次的运行器编号均为 0，运行器名称为空，执行步骤为 0。GitHub 的失败注解均为 `The job was not acquired by Runner of type hosted even after multiple attempts`。

原工作流中，Apple Silicon 和 Intel Ventura 的汇总检查均要求同一个公开作业成功。该作业未取得运行器，两项检查随之失败。没有执行 Swift 编译或测试。运行器未接单的底层原因未知。延长构建步骤的时间限制无法处理该阶段。

## 恢复规则

`mac-ci-recovery.yml` 在 GitHub 托管的 Ubuntu 上处理已结束的 macOS CI。仅当来源工作流、分类结果、作业状态、运行器、执行步骤和 GitHub 注解都吻合时，才可重跑。恢复任务仅检出默认分支事件 SHA 下的决策脚本。PR 测试任务只读，不参与重跑。

按来源仓库、分支和提交核对仍开放且目标为 main 的 PR。推送仅接受 main 或 hotfix 分支当前提交。跳过手动触发、人工取消、已被替代的运行、实际测试失败及不明确的错误。提交前复核尝试编号。首次运行算一次，最多三次。只请求[重跑上游作业和依赖它的检查](https://docs.github.com/en/rest/actions/workflow-runs#re-run-a-job-from-a-workflow-run)。恢复请求被接受不代表验证成功。仍须检查原运行和两个架构的最终结果。

## 验证

- `python3 scripts/test-mac-ci-recovery.py -v` 使用模拟响应检查重跑范围、第二次尝试、上限、取消、过期或关闭的 PR、重复事件及接口失败。
- `actionlint .github/workflows/mac-ci-recovery.yml` 检查工作流。
- 对原运行元数据进行只读回放，拦截所有 POST。开放的 #1431 只请求重跑作业 157509168908。已合并的 #1444 被跳过。[实际 Swift 测试失败](https://github.com/HD838A/remote-mic-app/actions/runs/50885771230/job/157069123311)的作业也被跳过。
- 合入默认分支后，用下一次符合条件的真实失败检查恢复日志中的运行编号、尝试编号和作业编号。确认同一运行增加一次尝试，检查分类结果、双架构门禁和最终状态。第三次仍失败时应保留失败并核对 GitHub 服务状态。合入前无法验证真实事件投递与写权限。
