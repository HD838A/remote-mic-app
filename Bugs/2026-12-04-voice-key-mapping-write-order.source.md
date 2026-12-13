---
title: 休眠唤醒后语音键映射未生效：先写单条语音表，并先于设备打开写入
template: doc
subtitle: 候选修复，等待 Intel 真机验证
source: issue #1294 · issue #1295
---
- 时间：2026-12-04
- 状态：候选修复，等待 Intel 真机验证
- 影响范围：Intel MacBook Pro，macOS 14.2.1。SayAll 2.0.18（build 496、498）。小米蓝牙遥控器 2 Pro（RC003）。语音输入法。语音键模式为 Fn。
- 功能点：语音键 `F5→Fn` 映射、HID 设备接管、系统唤醒恢复
- 简单描述：休眠唤醒后按住语音键，系统收到未映射的 F5，语音工具不启动。重启 App 后恢复。
- 原始记录：issue #1294 的会话 `5DE5D5D6`、`F1B0B1E6` 与测试包 499。`Bugs/2026-11-30-voice-key-stays-f5-after-system-wake.md`。PR #982 的现场记录。

## 错误证据

| 观察 | 结果 |
| --- | --- |
| 映射写入与回读 | `applied=1 matched=1 voice_readback=matched` |
| 系统输出 | F5 按下，约 83 ms 重复一次，带 Fn 位 |
| Fn 边沿 | `VOICE KEY fn_observe` 为 0 条 |
| 遥控器 HID 报告 | 只有 F5，`usage_count=1` |
| 故障时重写映射 | 无效 |
| 重启 App | 恢复 |
| 映射表 13 条（含 `0x0C`） | 从启动起就失效 |

## 日志结论与缺口

故障形态是未映射的 F5。
Fn 位是功能键行自带的标志，不表示 Fn 被按住。
83 ms 是系统按键重复的间隔。Fn 是修饰键，不会重复。
回读一致不能证明映射已生效。

缺口有两项。没有 Intel 故障态的系统日志和服务枚举快照。原因没有在真机上确认。

## 机制

以下事实来自 Apple 开源的 IOHIDFamily 代码。

- 生效的映射保存在内核键盘过滤器的内存表里，每个 HID 服务一张表。只有属性写入到达这张表时，映射才更新。
- 服务重建后，内存表是空的。回读读取的是服务上存储的属性，不是内存表。
- 2024-03 之后的系统源码含一项检查。表里有字母或标点源键时，写入进程必须通过输入监控权限检查，否则整张表被丢弃。14.0 的源码没有这项检查。14.2.1 没有公开源码。
- 普通键表里的 TV 键是 `0x35`，属于标点键。`0x0C` 是字母 i。
- Command 键按住时，F5 不重映射。遥控器没有 Command 键，本问题不涉及。

## 根因假设与待做实验

| 假设 | 内容 | 状态 |
| --- | --- | --- |
| H1 写入顺序 | 启动时先写语音映射，再打开设备，这个顺序有效。唤醒后先打开设备，再写普通键表。 | 待真机确认 |
| H2 整表被丢弃 | 唤醒后语音映射与普通键表一起写入。整张表可能被系统丢弃。 | 新系统确认有此检查，14.2.1 未确认 |
| H3 服务不一致 | 写入的服务不是派发按键事件的服务。 | 未排除 |

在 Intel 测试机的故障态做三个实验。

1. 查内核日志。有输出时支持 H2。
   ```
   log show --last 30m --info --predicate 'eventMessage CONTAINS "Insufficient permissions"'
   ```
2. 写入单条语音表，然后立即按语音键。恢复时支持 H1 或 H2，不恢复时支持 H3。
   ```
   hidutil property --matching '{"VendorID":10007,"ProductID":12984}' --set '{"UserKeyMapping":[{"HIDKeyboardModifierMappingSrc":0x70000003E,"HIDKeyboardModifierMappingDst":0xFF000003}]}'
   ```
3. 按 Mac 键盘的 F5。日志出现同样的 `fn_combo_observe` 时，证实 Fn 位是功能键行自带的标志。

## 最小修复

1. `RemoteVoiceFunctionMapper.apply()` 先写只含语音键的表，再写合并表。合并写入失败时写回原表。
2. `HIDRemoteMonitor` 在打开 HID 设备之前写入映射，涉及 `probeDevice` 和 `activateDevice`。
3. 设备激活时先写语音映射，再写普通键映射。语音键按住期间不写语音映射，因为此时设备可能被再次激活。

第二次提交修正了第 3 项。本机测试发现第一次提交有一个副作用。右 Option 模式每次开始语音都会重新接管设备。语音开始的头 270 毫秒内，语音映射被多写 3 次。

不做三项。不加入 `0x0C → Fn`。不改软件 Fn 注入。不改按键时序和音频路径。

## 复验与回归

| 验证 | 结果 |
| --- | --- |
| 定向自动化 | 150 项、6 个套件通过 |
| 全量自动化 | 1766 项、130 个套件通过 |
| SelfTest | 50 项通过 |
| 构建与静态检查 | 公开构建通过，仓库边界与治理检查通过 |
| Apple Silicon 本机 | 用户自测 |
| Intel 休眠唤醒 | 2026-12-05 首次反馈：唤回后第一次按语音键只启动连接，第二次起正常语音输入。详见下方真机复验 |

新增用例覆盖三项：写入顺序、中和模式的写入顺序、合并写入失败后的回退。
手工验证步骤见 `Testing/VoiceKeyModes.md` 用例 2B 第 8 步。

## 真机复验：Intel（2026-12-05）

用户反馈，按原意整理：

- 打开 App 后语音键可用。
- 休眠 10 分钟后唤醒，第一次按语音键会启动连接。
- 第二次按下开始，语音输入正常。

与修复前对比：修复前唤醒后语音键失效，重写映射无效，只有重启 App 才能恢复（issue #1294、#1295 的现场）。

本次反馈说明唤醒后语音链路可以恢复。但第一次按键被用于建立连接，没有产生语音输入。

待确认的事项需要该机器的日志：

- 第一次按键是否有 `VOICE FN MAPPING applied=true`、`HID CONNECTED`、`ATVV STREAM accepted`。
- 第一次按键是否产生 `ATVV AUDIO phase=completed`，以及完成行中的样本数。
- 第二次按键的映射回读是否与第一次相同。

本次只记录反馈，不改代码。

## 真机复验：Apple Silicon 上的同一模式（2026-12-06）

用户报告两台 RC001 同时连接。一台睡眠，卡片停在“状态确认中”。另一台当时语音不可用。再次试按后，两台语音都可用。

发布版 2.0.18 (509) 的加密日志解密后的证据：

| 时间（UTC） | 事件 |
| --- | --- |
| 12:11:18 | 使用中的 RC001 按语音键：`VOICE KEY reconnect_requested reason=voice_link_down`。随后重连以 `bridge_failed` 结束，恢复窗口暂停 |
| 12:19:28 | 再按语音键：`voice_link_down`，只建立链路。`ATVV STREAM accepted model=rc001`，`duration_ms=49`，`samples=0`，`route=none` |
| 12:20:02 | `ATVV STREAM accepted model=rc001`，2175 ms，32160 样本，`route=virtual_audio`，`completion=normal` |
| 12:20:07 | `ATVV STREAM accepted model=rc001`，2204 ms，31920 样本，`route=virtual_audio`，`completion=normal` |

结论：

- 唤醒后第一次按键用于重连、不产生语音，这个模式在 Apple Silicon 上也出现，与 Intel 反馈一致。
- 链路建立后语音完整送达虚拟设备。两台 RC001 都可以正常使用。
- “状态确认中”的是睡眠中的另一台 RC001。未使用的睡眠遥控器不会完成确认，属于预期。
- 日志中重复出现 `SETTINGS REMOTE_PROFILE_PAIR ... model=rc001 reason=identity_mismatch group_count=2`。两台 RC001 同时连接时，它表示两个档案分组不合并。是否影响使用需要单独确认。

本次仍然只记录，不改代码。

## 未覆盖边界

- Intel 真机只取得一次唤醒反馈。同一模式已在 Apple Silicon 上用日志确认。Intel 机没有对应日志，不能表述为 Intel 特有问题已修复。
- 整张表被系统丢弃时，普通键中和不生效，继续由会话 tap 拦截。
- 在这类系统上，退出 App 后语音映射可能继续有效，直到遥控器重新连接。这是原有行为。
