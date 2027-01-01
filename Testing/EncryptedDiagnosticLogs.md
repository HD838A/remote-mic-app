# 加密诊断日志与 Sentry 验收

## 适用范围

验证本地加密日志、公钥缺失回退、内部解密边界和用户主动安全诊断上传。日志生命周期、顺序、轮转和隐私的权威手册是 [`RuntimeLogging.md`](RuntimeLogging.md)；本手册只补充受控 Sentry 和私有事件边界，不另建一套日志验收标准。公开仓库不包含 Sentry SDK 或 DSN；真实网络发送只在私有 Package 和私有受控构建中执行。生产构建仍不得从仓库读取 DSN 或私钥。

## 设计不变量

1. 配置有效公钥时，App 每次启动创建独立 `.rmlog` session 文件，正文使用 AES-GCM 加密；公钥缺失时回退到脱敏的普通 `runtime.log`。
2. 文件密钥只存在于当前进程内存，并由构建公钥包裹；解密私钥不在 App、本地 `.env` 或公开仓库中。
3. Sentry 不读取 `.rmlog`，不解密本地日志，不上传整份日志。
4. 未点击发送时不初始化 Sentry、不产生网络请求。
5. 当前批准的公开事件是设置读取、环境、权限、连接、音频配置、语音会话和 Onboarding 语音测试；语音会话覆盖小米、苹果遥控器、Chromecast、iPhone、Apple Watch 和 Web 来源的开始、拒绝、结束/失败时序，并携带聚合音频完整性指标。
6. 可选私有模块只能通过独立 provider 提供类型化 `PRIVATE_EVENT`；公开宿主不读取私有原始日志或维护私有业务事件目录。私有 provider 按自身容量持久化安全记录，并报告保留边界；宿主每批最多发送 256 条，只有发送成功后才按记录 ID 标记该批。安全会员事件可同时进入统一加密日志。
7. 不上传用户内容、账号身份、邮箱、Token、验证码、原始订单/支付标识、checkout URL、价格、精确权益到期时间、路径、设备身份、第三方 App 私有状态或凭据。允许上传不关联身份的稳定业务阶段、粗粒度状态、原因码和短生命周期关联号。

## 测试前准备

- 使用最新分支构建；所有 SwiftPM 命令加 `--disable-keychain`。
- 保留用户日志目录原有内容，不清空、不覆盖、不永久删除。
- 单元测试使用临时目录和进程内生成的测试私钥；不使用真实生产日志。
- 检查根目录 `.env` 中 `REMOTE_MIC_SENTRY_DSN=` 与 `SAYALL_DIAGNOSTIC_PUBLIC_KEY_BASE64=` 均为空。

## 用例 A：加密文件

1. 启动注入测试公钥的 App，触发设置切换、音频操作和一条类型化环境事件。
2. 查看 `~/Library/Logs/RemoteMic/` 新文件，确认文件名形如 `sayall.app-YYYY-MM-DD-session-XXXXXXXX.rmlog`。
3. 用 `file`、十六进制查看器或文本编辑器检查文件正文。

预期：文件以 `RMLG2` 开头，正文不能直接读出事件正文、输入文字或用户语音；目录权限为 `0700`，文件权限为 `0600`。重启后生成新 session 文件，旧文件不被覆盖。

## 用例 B：公钥缺失

1. 移除环境变量和 Bundle 中的诊断公钥。
2. 启动 App 并触发普通日志。

预期：不创建 `.rmlog`，回退到 `~/Library/Logs/RemoteMic/runtime.log` 的普通日志；普通日志仍只包含脱敏稳定字段，不把公钥或密钥写入正文。系统开发日志只允许出现 `encryption_public_key_missing` 等稳定原因。App 可继续运行。

## 用例 C：顺序与完整性

执行：

```bash
swift test --disable-keychain --filter AppLoggerTests
```

预期通过：

- AES-GCM 记录可由测试私钥按 session 头解包；
- `seq` 从零递增且解密顺序稳定；
- 控制字符和换行被归一化为单行；
- 诊断摘要保持 BEGIN、FIELD、END 顺序；
- 文件大小上限生效；
- 公钥缺失时回退到脱敏的普通 `runtime.log`，不生成 `.rmlog`，也不写入公钥或密钥。

## 用例 D：公开构建缺少私有传输

执行：

```bash
swift test --disable-keychain --filter DiagnosticLogUploaderTests
```

预期：

- 公开构建返回 `serviceNotConfigured`；
- 没有调用私有传输；
- 不读取 `.rmlog`；
- 不初始化 Sentry；
- 不删除或修改本地日志。

## 用例 E：Sentry 白名单过滤

仅在私有 Package 和受控测试 DSN 可用时执行，禁止使用生产账号和真实用户数据。

1. 准备一个批准的环境事件、一个批准的语音会话事件、一个可选私有 provider 的安全记录和一个未批准的公开事件。
2. 触发上传。
3. 检查 Sentry 测试项目中收到的日志正文和属性。

预期只收到批准的 `PUBLIC_EVENT` 环境/语音事件和通过独立 schema 校验的 `PRIVATE_EVENT`。公开正文字段必须来自白名单；设置错误只显示稳定分类，例如 `remote_profiles_data_corrupted`，不包含解码错误正文或原始型号值；私有记录只允许通用信封和最多 32 个单行 token 属性。应用写入的自定义属性只允许 `diagnostic.user_initiated=true`、`diagnostic.schema_version=1` 和非负的 `diagnostic.sequence`；Sentry 平台仍可附加时间、severity、trace、payload size 和 SDK 版本等非用户元数据。同一个 `operation_id` 的 started/completed（或 failed/rejected）事件应能还原一次语音会话，并可按 `source` 与 `remote_model_family` 区分硬件或移动来源。

下面的内容必须被拒绝或永不生成：

- `PUBLIC_EVENT` 的未知字段、任意记录的重复保留字段、换行、空格值、URL、路径和自由文本；
- 邮箱、Token、Cookie、验证码、原始订单/支付标识、checkout URL、价格和精确权益到期时间；
- Bundle ID、Package 名称/路径、BLE 名称/MAC、CoreAudio UID、主机名/IP；
- `localizedDescription`、用户输入、语音转写和音频数据；
- Sentry User、Tags、Contexts、附件、崩溃、Session、性能、网络和 Breadcrumb。

## 用例 F：失败与恢复

1. 在 DSN 为空、事件为空、DSN 格式非法和 sender 抛错四种状态下触发上传。
2. 在 Sentry 受控测试环境断网后重试。
3. 使用 fake 私有 provider 检查待发送记录的读取次数和已上传标记。
4. 检查本地日志目录。

预期：界面只显示“未配置”“没有安全诊断事件”或“发送失败”等普通用户可理解的状态；DSN 缺失时不读取私有 provider；发送失败或记录被拒绝时不标记已上传；成功时只标记真正发送的记录 ID；失败不删除本地 `.rmlog`，重复点击不会并发启动多个上传。

## 用例 G：私有事件跨重启与上限

在包含私有 Package 的受控构建中执行：

1. 产生登录、绑定、订单、Checkout、订单轮询和权益刷新等安全业务事件后退出 App。
2. 重新启动，确认 provider 仍能读取未上传记录。
3. 模拟超过 provider 保留时间和容量的记录，再次读取。
4. 模拟一次发送失败，再模拟一次发送成功。

预期：跨重启只保留未上传且未过期的记录；超过 256 条的快照分批发送，达到 provider 容量时有明确淘汰统计；失败后记录仍在；成功后仅对应记录 ID 被标记。Sentry 正文可以看到稳定业务阶段、粗粒度状态、原因码、重试和耗时，但不能看到身份、真实订单/支付对象、URL、价格或错误正文。

## 用例 H：公开事件跨重启与发送确认

使用隔离配置及合成数据，保留现有用户设置。

1. 写入无法解码的合成遥控器配置，启动候选 App。
2. 退出 App，再启动，点击“发送诊断信息”。
3. 在受控测试 Sentry 中检查 `settings.load` 失败事件。
4. 断网后发送新的安全事件，再恢复网络重试。
5. 成功后重复发送，确认上一批事件不再出现。
6. 检查安全事件存储的文件权限与目录权限。

预期：重启后可发送此前的配置错误；失败保留待发送事件。
成功后只移除本批事件。文件权限为 `0600`，目录权限为 `0700`。
最多保留 1024 条、14 天，普通 `.rmlog` 不读取、不上传、不删除。
丢失未过期事件、失败后清空、重复上传已确认事件或上传原始错误正文均判定失败。

自动化：`swift test --disable-keychain --filter PublicDiagnosticEventStoreTests`。
覆盖重启、容量、过期、权限、白名单、发送失败保留与成功确认。
此次实际 App 重启与 Sentry 网络验收仍待完成。

## 证据与边界

- 自动化证据：`AppLoggerTests`、`DiagnosticLogUploaderTests`、私有 Package 事件存储测试、全量 `swift test --disable-keychain` 和 `swift build --disable-keychain`。
- 内部工具证据：受控私钥可以读取测试 `.rmlog`；公开 App 不含私钥。内部工具以 `0600` 原子创建明文，拒绝覆盖已有文件和符号链接。
- 2026-09-27 受控 E2E：测试 App 首轮主动发送 20 条安全诊断事件，其中 8 条为跨重启保留的类型化私有事件；发送成功后 pending 归零，再次发送显示没有可发送事件。Sentry 查询确认 `email=`、`token=`、`order_id=`、`payment_id=`、`checkout_url=`、`bundle=`、`/Users/`、`package_path=` 和 `device.name=` 均为零命中，展开事件没有 Sentry User。项目端 Data Scrubber、Default Scrubbers 和“禁止存储 IP”均已开启；开关保存后发送的新合成事件同样没有 IP 字段或 Sentry User。
- 本地文件证据：目录权限为 `0700`、文件权限为 `0600`、头部为 `RMLG2\n`，`strings` 无法读出事件正文；内部工具成功按顺序解密，明文验收文件随后移入废纸篓。
- 尚未完成：生产私钥的正式保管、备份与轮换，以及真实用户主动提供现场 `.rmlog` 后的受控支持流程验收。真实日志或密钥不得提交仓库。

## 2026-10-15 完整性和容量回归

- 使用测试公钥连续生成超过 2 MiB 的日志，确认仍为单段；继续超过单段上限后，每段不超过 `10,000,000` 字节，每段独立解密，全部唯一事件可还原。
- 多次重启后，日志目录保留最近 14 天、目标不超过 32 MiB、16 段。只把精确匹配的非活动普通日志文件移入废纸篓；不移动其他文件或符号链接。活动文件保护或退休失败须报告，目标不是整机磁盘硬上限。
- 连续相同状态合并后保留首条、重复数量和起止时间；后续失败前先输出摘要。请求、错误、终态和私有事件不采样。
- 准备 600 条安全记录，确认发送批次为 256、256、88。第二批失败后只确认第一批，重试发送剩余记录。
- 私有存储损坏或确认失败时，“发送诊断信息”必须返回失败，不能把部分发送报告为完整成功。
- 本轮自动化与构建结果见对应 Bug 记录；真实安装升级和生产 Sentry 接收另行验收。
