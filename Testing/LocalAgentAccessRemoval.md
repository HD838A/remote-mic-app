# 本地 Agent 访问下线测试手册

## 适用范围

适用于 `codex/remove-local-agent-access-20261215` 及后续包含该移除的公开构建。目标版本不再提供本地 Agent 访问，只保留最小 `SayAllMCP` 墓碑 Helper，向旧客户端返回删除提示。

## 下线边界

- 已删除回眸页的“本地 Agent 访问”区、四客户端快速连接、安装提示词、授权列表、历史查询、授权和审计代码。
- App 包内仍保留 `Contents/Helpers/SayAllMCP`，但它只处理 MCP stdio 和返回下线提示，不读取 `Application Support/RemoteMic/Transcripts`、`MCP`、客户端配置或任何用户文件。
- 不自动删除 Codex、Claude Code、Cursor、OpenCode 或 WorkBuddy 的旧配置；用户必须在对应客户端中手动删除 `sayall_history`。
- `Application Support/RemoteMic/MCP` 旧数据不自动清理，用户可手动删除；回眸历史 `Transcripts/v1` 不受影响。
- WorkBuddy 旧连接器由用户在 WorkBuddy 内移除；本 App 不读取或修改 WorkBuddy 私有配置。

## 测试前准备

1. 备份现有 Codex、Claude Code、Cursor、OpenCode 配置，或使用隔离的测试 Mac 用户。
2. 构建公开测试包，并确认 `SayAll.app/Contents/Helpers/SayAllMCP` 存在且可执行。
3. 准备一个只包含 `initialize`、`tools/list` 和 `tools/call` 的本机命令测试；不要把真实令牌写入命令历史或日志。
4. 不修改真实用户的回眸历史；如需验证历史不受影响，只启动 App 并查看现有记录。

## 用例 1：Helper 入口

1. 直接运行 `SayAll.app/Contents/Helpers/SayAllMCP`，不带参数。
2. 再运行 `SayAll.app/Contents/Helpers/SayAllMCP serve`。

预期：

- 无参数时退出码为 `2`，stderr 只显示用法，不写 stdout。
- `serve` 启动后等待 stdin；stderr 只输出一行下线状态，不输出路径、令牌或用户内容。

失败判定：接受 `setup`、`authorize` 等其他子命令，或启动时读取历史/配置文件。

## 用例 2：MCP 初始化提示

1. 向 `serve` 进程写入一行 `initialize` JSON-RPC，`protocolVersion` 使用 `2024-11-05`。
2. 读取 stdout 的第一个 JSON 对象。

预期：

- `result.protocolVersion` 为请求支持的版本。
- `result.serverInfo.name` 为 `sayall-remote-mic-history`。
- `result.instructions` 包含“此 MCP 已经下线，请删除 sayall_history 配置”。
- `result.capabilities.tools` 存在。
- stdout 只有一个 JSON 对象，不混入日志文字。

失败判定：没有 `instructions`、返回历史数据、或 stdout 出现非 JSON 内容。

## 用例 3：工具列表和调用

1. 写入 `tools/list` 请求。
2. 分别写入 `list_transcript_apps`、`query_transcripts` 和任意未知工具的 `tools/call` 请求。

预期：

- `tools/list` 仍返回两个已发布工具名，但描述明确标记为下线。
- 每次 `tools/call` 都返回 `isError: true`，文本包含“此 MCP 已经下线，请删除 sayall_history 配置”。
- 不返回 `structuredContent`、记录、App 名称、Bundle ID、时间、正文或会话 ID。

失败判定：任一工具返回历史数据，或调用后写文件、读目录、启动其他进程。

客户端边界：墓碑保留旧 `outputSchema` 以维持工具契约，但 `tools/call` 只返回 `isError` 文本，不返回 `structuredContent`。少数严格校验输出 Schema 的客户端可能显示通用错误而不是这段文案；此时仍按本手册和 TROUBLESHOOTING 手动删除配置。

## 用例 4：协议边界

1. 发送无 `id` 的 `notifications/initialized`。
2. 发送 `ping`。
3. 发送未知方法 `resources/list`。
4. 发送非法 JSON 和缺少 `jsonrpc` 的请求。

预期：

- 通知不产生响应。
- `ping` 返回空 `result`。
- 未知方法返回 `-32601 Method not found`。
- 非法 JSON 返回 `-32700 Parse error`；缺少协议字段返回 `-32600 Invalid Request`。

失败判定：进程崩溃、stdout 出现调试文字或请求内容被写入日志。

## 用例 5：真实客户端提示

对已安装的 Codex、Claude Code、Cursor、OpenCode 分别执行：

1. 保留或创建一个指向 `Contents/Helpers/SayAllMCP` 的 `sayall_history` 配置。
2. 重新打开客户端，触发 MCP 初始化或工具列表。
3. 记录客户端是否显示 `instructions`、工具调用错误或仅显示通用启动失败。
4. 在客户端中删除 `sayall_history`，重新打开并确认错误消失。

预期：

- 能显示消息的客户端应出现“此 MCP 已经下线，请删除”一类文案。
- 不能显示 `instructions` 的客户端可以只显示工具错误或通用失败；此时按本手册和发布说明手动删除配置。
- 任意客户端都不得返回历史正文或旧授权状态。

失败判定：客户端仍能读取历史、返回旧工具数据，或删除配置后 App 仍尝试恢复旧授权。

## 用例 6：WorkBuddy 旧连接器

1. 在 WorkBuddy 中保留旧连接器配置。
2. 重新打开或触发连接。
3. 按 WorkBuddy 的公开界面删除连接器。

预期：

- 旧连接器不能读取历史；可能显示通用失败或空工具列表。
- App 不读取、不修改 WorkBuddy 的私有配置。
- 删除连接器后不再出现相关错误。

失败判定：App 尝试直接修改 WorkBuddy 配置或读取其私有数据。

## 用例 7：稳定功能回归

1. 打开回眸页，确认历史时间线、按 App 筛选、复制、播放、删除和“全部删除”仍可用。
2. 用遥控器执行一次普通按键和一次语音输入。
3. 退出并重新打开 App。

预期：

- 回眸历史完整，页面底部不再出现本地 Agent 访问区。
- 语音、蓝牙、按键和音频链路与移除前一致。
- 没有恢复旧 MCP 授权或重新显示 Agent 访问入口。

失败判定：回眸历史丢失、页面出现 Agent 区、或语音/按键链路回退。

## 日志收集方式

- Helper：收集 stderr 一行下线状态；不要收集 stdin/stdout 中的完整请求或响应正文。
- App：收集 App 日志中的启动和回眸错误事件；不要包含令牌、路径、历史正文或客户端配置内容。
- 客户端：只记录客户端名称、版本、提示类型和失败阶段，不分享完整配置或返回内容。

## 自动化、代理实测和用户实测边界

- 自动化覆盖：墓碑 Helper 初始化、工具列表、工具调用错误、通知、ping、未知方法和非法请求；回眸页面回归和公开构建。
- 代理实测：本机启动 Helper、发送 JSON-RPC、确认 stdout 纯净；真实客户端是否显示 `instructions` 需要逐客户端确认。
- 用户实测：真实 Codex、Claude Code、Cursor、OpenCode、WorkBuddy 的提示显示、旧配置手动删除和重启后消失。
- 未完成真实客户端或 WorkBuddy 验收时，只能标记为候选，不得声称所有客户端已显示下线提示。
