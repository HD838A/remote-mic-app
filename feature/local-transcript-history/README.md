# 本地语音转写记录

## 为什么开发

用户完成语音输入后，转写文字通常只存在于目标应用中，无线麦自身无法按时间回看。该功能提供一个默认关闭、完全本地的独立记录入口，方便用户按应用和日期查看自己实际输入过的文字。

## 用户功能

- 在侧边栏“统计”下方打开“回眸”（英文为 “Reflections”）。
- “记录回眸”（英文为 “Save to Reflections”）是总开关，默认关闭。关闭时不记录文字，也不保存原始录音；已有记录仍保留在磁盘上，但页面不显示。
- 开启后必须在唯一的“允许保存历史的 App”应用列表中添加至少一个 App。该列表同时承担添加、移除和按 App 筛选；只有明确添加的 App 才会被读取和保存，未添加的 App 不读取、不保存，也不显示。
- 选项为空时，页面显示空状态和“添加 App”入口；记录开关仍可关闭。点击添加 App 会先提示并非所有 App 都能记录文字，确认后才打开系统选择器。删除 App 会同时删除该 App 的全部文字和原始录音（移到废纸篓），并停止保存新记录。
- 新完成的语音输入按目标 App 和语音结束时的本机日期分组。页面只显示允许列表内的 App 和记录，支持复制单条记录、删除单条记录、删除某个 App 的全部记录和删除全部记录。
- 删除全部记录会删除本机全部回眸文字和录音，包括当前没有显示的记录。删除内容移到废纸篓，可手动恢复。
- 关闭总开关只停止保存新记录，不删除已有记录；重新开启后需要继续使用同一允许列表。

## 范围与非目标

本功能只接入 Mac 已有的公共语音开始/结束生命周期，不修改蓝牙、ATVV、PCM、Fn 注入、iOS、Watch 或网页协议。它不提供云同步、全文搜索、智能后处理、跨设备同步或服务端备份。可授权的只读 MCP 由独立功能档案 [`本地 Agent 访问集成`](../sayall-mcp-integration/) 记录，仍不改变本功能的写入和删除链路；MCP 读取同样受允许列表过滤。

## 关键设计与开发过程

语音开始时通过 Accessibility 保存安全可编辑目标的最小快照；组合动作刚切换 App、输入焦点尚未稳定时，会在 1.25 秒内短时重试，不阻塞音频。语音结束后最多等待 8 秒，只接受原选区处的一段连续新增或替换，并在文字稳定约 900ms 后保存。若已观察到合法候选，用户快速发送、切走焦点或立即开始下一段语音时会先结算该候选；下一段开始前还会进行一次最终安全快照，避免文字刚出现而轮询尚未来得及执行。尚未观察到候选、目标 App 改变或周围文字发生无关变化时仍放弃本次捕获。密码、Token、搜索框、地址栏和设置类输入区域不会记录。

允许列表是唯一授权来源：Bundle ID 必须与列表项精确匹配，匹配前去除首尾空白。内部保留一个以 SHA-256 摘要形式存储的 Bundle ID 子串黑名单，黑名单表不保存关键字明文；匹配大小写不敏感，命中黑名单的标识不能加入允许列表。摘要只是避免源码直接暴露关键字，不是密钥保护；能运行本机代码的人仍可用字典反推低熵关键字。匹配与失败关闭行为由 [`Testing/LocalTranscriptHistory.md`](../../Testing/LocalTranscriptHistory.md) 覆盖。没有任何自动发现或自动添加。

首次升级到当前策略版本时，所有用户的总开关、录音开关和允许列表会被强制关闭/清空一次，已有归档文件不删除。之后用户重新开启并添加 App 才会继续记录。

数据使用版本化 JSON，路径为：

`~/Library/Application Support/RemoteMic/Transcripts/v1/<app-key>/<YYYY-MM-DD>.json`

目录权限为 `0700`，正文文件权限为 `0600`，原子写入。MCP 允许列表快照保存在同目录的 `policy.json`（`0600`）；其中包含允许的 App 目录 key，Helper 在解码前跳过未允许目录。文件缺失、损坏或版本不匹配时，MCP 读取按空结果失败关闭。删除单条记录会先把原日期文件移到 macOS 废纸篓再重写剩余内容；按 App 或全部删除会把对应目录移到废纸篓。

详细研究和实施计划保存在私有产品资料库，不复制到公开源码仓库。

## 涉及文件

- `Sources/RemoteMic/AppSettings.swift`：保存总开关、录音开关、允许列表和策略版本；执行默认关闭迁移。
- `Sources/RemoteMic/TranscriptAccessPolicy.swift`：Bundle ID 允许列表、内部黑名单和录音门禁。
- `Sources/RemoteMic/TranscriptCaptureCoordinator.swift`：安全输入框快照、文字稳定等待和本次差异提取。
- `Sources/RemoteMic/TranscriptArchiveStore.swift`：按 App/日期落盘、加载和可恢复删除。
- `Sources/RemoteMic/BridgeAppModel.swift`：按允许列表决定是否开始捕获/录音，切换目标时取消，并写入 MCP 策略快照。
- `Sources/RemoteMic/TranscriptHistorySection.swift`：唯一应用列表（添加、移除、筛选）、可折叠日期时间线、录音回放、复制和删除界面。
- `Sources/RemoteMic/SettingsView.swift`：回眸页面、统计日历过滤和录音开关状态。
- `Sources/SayAllMCPKit/SayAllMCPTranscriptAccessPolicy.swift`：MCP 策略文件读写与失败关闭。
- `Sources/SayAllMCPKit/SayAllMCPHistoryStore.swift`：按策略过滤应用和记录。
- `Resources/*/Localizable.strings`：中英文界面文字。
- `Tests/RemoteMicTests/Transcript*Tests.swift`、`Tests/RemoteMicTests/SayAllMCPHistoryStoreTests.swift`：策略、迁移、MCP 过滤和 UI 回归。

## 隐私与兼容边界

保存内容仅包括本次新增转写文字、开始/结束时间、目标 App 名称、Bundle ID、输入来源和本地日期元数据。原始录音仅在“保存原始录音”开启时保存，并与对应回眸文字关联。不会保存输入框全文、前后文、窗口标题、文档名、URL、设备标识或 API Key，也不会上传。功能不依赖私有 AI 组件；未安装私有组件或没有 API Key 时仍可运行。

Accessibility 不提供统一的跨应用“语音结果事件”，因此当前实现只覆盖能够读取文本值和选区的安全标准输入区域。使用自绘编辑器、Web contenteditable、跨进程输入面板，或文字出现前就切换目标时可能放弃保存，避免误记录其他内容。

## 验证与当前状态

当前状态：允许列表、默认关闭迁移、录音门禁、删除全部（包含隐藏记录）、统计日历过滤和 MCP 过滤已完成实现。自动化、构建和真实语音流程验收结果记录在本次分支的 PR 中。

自动化覆盖按 App/日期写入、排序、`0600/0700` 权限、可恢复删除、默认关闭及迁移、允许列表规范化、摘要黑名单匹配、录音开关依赖、MCP 策略缺失/禁用/失败关闭，以及关闭总开关后不再捕获。真实 RC003、Nearby iOS、Watch、Web 和第三方 App 文字上屏仍需按测试手册验收。

人工测试步骤见 [`Testing/LocalTranscriptHistory.md`](../../Testing/LocalTranscriptHistory.md)。

尚未完成全部真实设备、第三方 App、前后台、跨日和不同系统版本验收，因此不能标记为已真机通过。
