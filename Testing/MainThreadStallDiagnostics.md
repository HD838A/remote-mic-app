# 主线程卡顿检测（开发诊断）

## 适用范围

- 适用版本：包含 `MainThreadStallMonitor` 的构建（默认关闭；入口不进入设置页）。
- 目的：在 Intel Mac 等出现「按键处理延迟、连发停顿」的机器上，定位主线程到底被哪段代码阻塞，为后续修复闩锁/重复定时器提供依据。
- 对应方案：PR「主线程卡顿检测（开发诊断）」。

## 开启与关闭

1. 菜单栏 -> 状态栏图标下拉菜单 -> 「开发」->「卡顿检测」。
2. 勾选即开启，再次点击关闭；开关状态只存在本机 `UserDefaults`（`mainThreadStallDiagnosticsEnabled`），默认关闭，不随配置导出/导入，也不在设置页显示。
3. 开机/重启时按已保存状态自动恢复；退出应用时自动停止。
4. 所有版本（含本地包、测试包）默认值均为关闭，需要采集时手动开启。

## 采集流程

1. 开启「卡顿检测」，确认 `runtime.log` 出现 `MAIN STALL DIAGNOSTICS phase=started ...`。
2. 复现问题：连续快按绑定为自定义快捷键的按键；按住退格键 2–4 秒。
3. 结束后通过正常方式导出/取回日志；关闭开关会写入 `MAIN STALL DIAGNOSTICS phase=stopped`。

## 日志字段

| 日志 | 含义 |
| --- | --- |
| `MAIN STALL DIAGNOSTICS phase=started` | 检测启动；带阈值、心跳间隔、采样时间点、帧数上限、限流值 |
| `MAIN STALL phase=detected stall_id=N ...` | 发现卡顿；`elapsed_ms` 为距最后一次正常心跳的时长，`last_phase` 为卡顿前最后进入的阶段，`last_phase_ms` 为该阶段已持续时间，`recent` 为最近阶段序列 |
| `MAIN STALL phase=sample stall_id=N elapsed_ms=... frames=...` | 主线程栈采样；`模块!符号+偏移` 或 `模块+偏移`，最多 20 帧 |
| `MAIN STALL phase=ended stall_id=N duration_ms=...` | 心跳恢复；`duration_ms` 为估计阻塞时长（心跳间隔差减一个心跳周期） |
| `MAIN STALL DIAGNOSTICS phase=resync gap_ms=...` | 心跳缺口超过 10 秒（休眠、调试器暂停或极长阻塞），只重置基线不记卡顿 |

阶段标签（仅开启时打点）：

| 标签 | 位置 |
| --- | --- |
| `hid.process` | 主线程处理一次 HID 报告（`HIDRemoteMonitor.process`） |
| `shortcut.send` | 快捷键注入序列（`ShortcutEventSequence.send`） |
| `action.perform` | 按键动作执行（`RemoteButtonInteraction.fire`） |
| `repeat.tick` | 按住重复的每一拍（`RemoteButtonInteraction.scheduleRepeat`） |

## 开销与限流

- 关闭时：不创建心跳/看门狗定时器，阶段打点只做一次加锁开关检查后返回。
- 开启时：主线程每 50 ms 写一个单调时钟毫秒值；看门狗在独立串行队列每 50 ms 检查一次。仅在心跳缺口 ≥ 200 ms 时采样主线程栈，挂起窗口内不分配内存、不拿锁。
- 每分钟最多记录 20 次卡顿；单次最多 1 条 detected + 4 条 sample（0/300/800/1800 ms）+ 1 条 ended。
- 日志只含时间、阶段名、模块/符号与偏移，不含按键、文本、语音或设备标识。

## 判定建议

1. `last_phase=hid.process` 且采样栈停在 `RemoteMic!...` 的某个同步调用：定点优化该调用。
2. 采样栈停在系统框架（IOHID/CoreGraphics/Audio 等）：主线程被系统调用阻塞，考虑把闩锁解锁判定和重复定时器改为时间戳/独立队列驱动。
3. 采样栈在空闲等待（`mach_msg2_trap` 等）但事件仍晚到：问题在 HID 报告投递链路而非主线程忙。
