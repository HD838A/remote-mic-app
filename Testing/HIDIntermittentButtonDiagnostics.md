# 实体遥控器按键偶发无响应诊断手册

## 适用范围

- 分支：`fix/bug-1.9.0-test-permission-history-hid-20260819`
- 适用版本：包含 2026-08-19 HID 分层诊断的无线麦SayAll.app 候选包
- 重点设备：小米 RC003；其他已支持实体遥控器可作稳定基线

## 测试前准备

1. 确认输入监控和辅助功能已授权，自定义按键映射已开启。
2. 为 OK 键配置一个结果明确、可重复执行的普通动作，例如回车。
3. 打开 `~/Library/Logs/RemoteMic/runtime.log`，记录测试开始时间，不要清空其他用户日志。
4. 同时确认遥控器语音键可正常开始、传输并停止，以区分 BLE 语音链路与 HID 按键链路。

## 用例 1：正常 OK 单击基线

1. 在普通文本输入框中短按并松开 OK 键 10 次，每次间隔至少 1 秒。
2. 每次应只执行一次配置动作。
3. 每次日志应依次出现可对应的 `HID REPORT accepted`、`HID EDGE pressed=ok`、`HID GESTURE button=ok` 和 `HID BUTTON button=ok`；松开时应出现 `HID EDGE ... released=ok`。macOS 27 构建的 accepted/rejected 行还带 `path=device|manager`；`path=manager` 且出现 `HID REPORT PATH fallback=manager reason=device_silent` 表示 device 回调静默但 manager 兜底仍在工作。

失败判定：动作缺失、重复，或日志在任意一层中断。

## 用例 1B：重连、服务重建或唤醒后的 OK 单次执行

适用：包含 2026-12-25 普通键原生中和重写修复的候选包。

1. 为 OK 单击配置一个结果明确、可重复执行的动作，例如「全选」或自定义快捷键；不要配置成与原生 Return 相同的动作，便于观察双发。
2. 先按一次 OK，确认只执行一次配置动作，没有额外 Return 或第二次动作。
3. 分别执行：BLE 断开重连、关闭再打开自定义映射、锁屏解锁、系统睡眠唤醒、退出并重新打开 App。
4. 每种场景后立即按一次 OK，等待 20 秒再按一次；每次只执行一次配置动作。
5. 同时按实体键盘 Return，确认键盘输入不受影响。

失败判定：OK 执行两次（配置动作加原生 Return）、配置动作缺失、需要重启 App 才恢复，或实体键盘 Return 被吞。

日志判读：每次设备激活、重连或恢复后应出现 `HID NATIVE MAPPING phase=prepare result=verified ... written=1`；默认写入表为 `desired=10 readback=10`（不含 TV 标点源键 `0x35`）。若重连后仍出现 `written=0`，说明没有重新写入内核投递表；OK 按下时出现 `HID FILTER miss type=10 event=key36 edge=down` 说明原生 Return 仍泄漏，判失败。语音键按住期间的设备重新接管若回读一致，允许 `written=0`（避免额外写整表打断已按住的键）；语音结束后的激活、重连或恢复仍必须 `written=1`。

## 用例 2：连续使用与语音交替

1. 连续完成 20 轮“按住语音键说一句并松开 → 等待文字上屏 → 短按 OK”。
2. 交替执行方向键、菜单键和 OK 键，持续至少 5 分钟。
3. 所有按键应按现有配置执行，实体 Mac 键盘保持可用，语音链路不应因新增日志受影响。

失败判定：OK 偶发无动作、其他按键行为变化、实体键盘受阻或语音异常。

## 故障日志判读

- 没有任何新的 `HID REPORT`：报告未进入 App 的 IOHID 回调范围，优先检查真实设备、系统 HID/权限和监听生命周期。
- `HID REPORT callback_rejected`：查看 `reason` 与系统错误码。
- `HID REPORT rejected reason=...`：按原因检查监听状态、权限、位置或设备路由。
- `parse_failed`：报告到达但格式未被当前解析器接受。
- 有 `accepted`，没有 `HID EDGE pressed=ok`：解析出的 usage 没有形成新的 OK 按下边沿，检查 report 内容变化或残留按下状态。
- 有 `HID EDGE pressed=ok`，没有 `HID GESTURE`：检查手势等待、释放事件和辅助动作配置。
- 有 `HID GESTURE`，没有 `HID BUTTON`：检查动作执行前置条件或 `HID ACTION failed`。
- 有 `HID BUTTON button=ok` 但界面无结果：HID 链路已执行到动作层，应转查目标 App、辅助功能注入和前台焦点。

## 稳定功能回归

- RC003 普通方向、返回、菜单、主页、TV 和音量键。
- 单击、双击、长按及允许连发的方向键。
- 遥控器语音 `STREAM_START → AUDIO → STREAM_STOP`。
- MacBook 实体方向键与普通键盘输入。
- 断连、重连、权限关闭后重新授权。

## 日志与隐私

提交完整 `runtime.log`，并注明故障发生的本地时间、按键、预期动作、实际结果、遥控器型号以及当时语音是否正常。诊断日志不包含原始 HID payload、设备指纹、蓝牙地址、输入文字或语音内容。

## 验证边界

自动化和私有模拟能够验证代码分层与既有行为回归，不能替代真实 RC003 固件、macOS IOHID 回调、输入监控/辅助功能权限历史和目标 App 行为。只有真机再次出现故障并获得分层日志后，才能确认精确根因与正式行为修复。

## 2026-10-20 菜单与音量键候选回归

1. 把专用方案的音量加、减分别设为 Page Up、Page Down。
2. 在目标 App 连续单击两个音量键，再按住和松开。
3. 分别检查独占和非独占 HID 模式。
4. 确认 App 翻页，系统音量不变。
5. 切回系统音量映射，确认音量仍可调整。
6. 松键或断连后，确认电脑键盘的音量键正常。
7. 将菜单键设为自定义动作，确认没有额外弹出系统上下文菜单。
8. 按住菜单或音量键时断连，确认电脑对应键仍正常。
9. 保留左右原生映射时，确认单击和按住仍正常。

模拟测试覆盖全部有原生事件的按键、两种模式、重复报告、合成标记、松键和断连。
实体遥控器与系统音量显示尚未完成验收。
细节见 `Bugs/2026-10-20-profile-import-focus-volume-debug.html`。

## 用例 5：快速 TV、音量自定义与源头映射恢复

适用：包含 TV/音量事件级兜底修复的 macOS 包；现场 Build 267 不含本次改动。
测试设备需包含反馈所用的 Intel Mac 和 Xiaomi 遥控器。
Siri Remote 和 Chromecast 同时执行以下适用的普通按键用例。
Windows 与网络控制入口未修改，保留稳定基线检查。

1. 开启自定义映射和对应权限，将音量减配置为逗号。
2. 关闭该键的双击、长按动作，并开启快速连按。
3. 在微信输入框中慢按十次，再快速完整点击十次。
4. 每次只输入一个逗号；系统音量不得变化。
5. 给 TV 配置打开 App，关闭次级手势并开启快速连按。
6. 在微信中慢按十次，再快速完整点击十次。
7. 配置动作应执行，输入框不得新增圆点或其他字符。
8. 长按音量减后松开，等待五秒；系统音量不得持续变化。
9. 改回默认音量动作，确认每次点击只变化一次。
10. 确认普通键盘逗号、反引号、音量和 Fn 语音正常。
11. 按住遥控器键时断连，再重连；首击应正常且无残留动作。
12. 连接第二只受支持遥控器，确认两只设备不串用配置。

恢复检查须分别执行，不能用一次重启代替：

- 关闭自定义映射：接管的普通键恢复系统原有行为；重新开启后自定义动作正常。
- 正常退出 App：原有系统映射恢复；重新打开后首击正常。
- 强制退出 App 后重新打开：读取恢复记录；正常退出后原映射仍可恢复。
- 撤销权限：停止接管并尝试恢复；重新授权后首击正常。
- 重启系统及重新连接：不能把旧服务记录恢复到新服务。
- 如原来有外部映射，退出后应恢复；运行期间外部新改的映射应保留。

失败判定：额外圆点、额外音量变化、原动作丢失、普通键盘受阻，或松键后仍连发。
恢复失败、恢复到错误设备、Fn 或原映射被覆盖也判失败。

保留复现时间对应的 `~/Library/Logs/RemoteMic/*.rmlog`，通过私有渠道提供。
检查 `HID NATIVE MAPPING phase=prepare result=verified ... desired=10 readback=10 written=1` 早于设备激活；写入表不得包含 TV 标点源键 `0x35`，TV 由事件 tap 兜底。
每次重连、服务重建或唤醒恢复后都必须重新写入；`written=0` 只说明属性回读一致，不能证明内核键盘过滤器的投递表已生效。
这里的 verified 只证明 UserKeyMapping 回读一致。
`native_delivery=unobserved` 不代表真实系统事件已经被验证。
TV 不在内核中和表时，TV 和音量仍必须登记事件级兜底。
对应原生事件应记录 `HID FILTER suppressed`。
退出、关闭映射和权限撤销后检查 `phase=restore` 的结果。
失败时检查 `reason`、`attempted`、`restored`、`failed` 和 `pending`。
同时保留 `HID REPORT`、`HID FILTER` 与 `HID BUTTON` 的先后关系。
配置动作已提交，不能替代微信输入结果和系统音量的检查。

自动化覆盖模拟服务映射、异常恢复、TV/音量兜底拦截及同码普通键盘保护。
代理尚未在反馈设备执行此流程，也未改动本机系统映射。
真实原始报告、系统音量、微信文字和双设备隔离仍待现场验收。

### 用例 5 的跨硬件补充

- 小米全部十二键各慢按、快按十次，方向键另测按住连发。
- 左右默认动作必须执行一次，不能因屏蔽原生动作而失效。
- 苹果遥控器逐型号测试普通键、触摸和独立语音。
- Chromecast 测试方向、确认、返回、音量、静音及专用键。
- 各类设备分别在按住时关闭映射、撤销权限、退出和断连。
- 重新准备失败时，已按住动作必须取消；恢复后首击正常。
- 三类设备同时连接时，分别退出和重连，不能跨家族恢复映射。
- 对每类设备按键期间，穿插电脑键盘的同码输入，不能被吞。
- 按普通键执行 App 动作后，立即完成一次语音输入。
- 首字、尾字和松键响应必须保持稳定。

自动化结果见 Bug 记录。全部型号的真实用户流程仍待验收。
属性回读与模拟结果不能作为真机通过记录。

## 用例 6：原生事件早于拦截登记（Intel 重点）

适用：把 HID 报告迁到专用线程并提前登记之后的包。Build 268 及更早版本不含本次改动。
必须在 Intel Mac 上执行，Apple Silicon 不能替代；同一缺陷在 Apple Silicon 上通常不表现。

1. 开启自定义映射和所需权限，把音量加配置为逗号、音量减配置为句号。
2. 关闭这两键的双击与长按动作。
3. 在微信输入框慢按音量加十次，再快速完整点击十次。
4. 每次只出现一个逗号，系统音量不得变化，屏幕不得出现音量指示浮层。
5. 音量减重复第 3、4 步，预期只出现句号且音量不变化。
6. 按住音量加两秒后松开，等待五秒；音量不得持续变化。
7. 每次遥控器音量操作后，立即按一次电脑键盘的音量键；键盘音量必须正常生效。
8. 连续快速点两次音量加，然后立刻按电脑键盘音量加；键盘音量必须正常生效。
9. 在设置页快速关闭再打开一次「按键映射」，然后立刻按电脑键盘音量加；键盘音量必须正常生效。
10. 穿插电脑键盘的逗号、反引号与 Fn 语音输入，确认未被吞掉。
11. 断开并重新连接遥控器，重复第 3、4 步，首击同样只能出现一个逗号。

日志判读：

- 启动日志先确认 `HID REPORT runloop mode=dedicated`。若出现
  `HID REPORT runloop mode=main reason=dedicated_thread_unavailable`，
  说明这个包仍跑在主线程旧路径上，本次结果不能用来判定修复。
- 提前登记在报告线程完成且不写日志，判读要看命中行的 `armed_by`：
  `HID FILTER suppressed … armed_by=prearm` 表示报告线程的提前登记命中，
  这是修复生效的直接证据；`armed_by=arm` 表示仍走主线程登记。
  正常情况下按下边沿绝大多数应为 `armed_by=prearm`。
- 对应原生事件必须是 `HID FILTER suppressed`；**按下边沿**出现 `passed_through` 或 `miss` 即判失败。
  松开边沿的 `miss` 属已知残留（build 269 实测 23/226，约 10%），音量与动作都不受影响，不计失败。
- 出现 `HID FILTER phase=arm_order ... result=already_passed_through` 即判失败：
  该行表示原生按下先到、登记随后才到，Build 268 现场日志里这一行对应的差值是 199 ms。
- 对照同一秒内的 `HID REPORT accepted` 时间戳与原生事件时间戳：
  修复后两者应在数毫秒内；若仍相差 100 ms 以上，说明报告投递仍被阻塞。
- 本版本已移除 `native_delivery=observed` 观察日志，不要再等这一行。
  判断设备级映射是否仍在投递原生事件，改为看同窗是否有 `HID FILTER suppressed`：
  有拦截就说明系统仍在产生原生音量事件，拦截全靠事件级兜底。
- 提前登记按主线程同一套门禁判定：若日志里被拒绝的设备（`target_fingerprint_mismatch`、
  `excluded_fingerprint`）随后出现音量原生事件被吞，属于门禁失效，判失败。
- 第 7 步是本版本新增的重点：报告线程的提前登记与主线程共用同一个事件级拦截判据
  （`needsEventLevelArm`）。若遥控器音量键操作后，电脑键盘的音量键被吞掉一次，
  说明两条路径的判据又分叉了，判失败。同一按下的重复记录也会导致这个现象，
  对应回归见 `prearmFollowedByMainThreadArmRegistersOneRecordOnly`。
- 第 8 步覆盖快速连按的配对：第一次松键不得清掉第二次按下仍需的认领，
  对应回归见 `twoNativeDownsBeforeMainThreadArmsKeepTheirOwnClaims`。
- 第 9 步覆盖监视器重启：关闭映射会结束本次提前登记会话，但共享的拦截器
  仍在运行，重启后不得有陈旧登记留下吞掉键盘音量键，
  对应回归见 `staleSnapshotFromASharedMonitorCannotPrearmAfterStop`。

失败判定：任何一个逗号之外还出现音量变化、音量浮层、额外字符、键盘音量被吞，或松键后音量连发。
删除映射后的恢复回归仍按用例 5 执行。

## 用例 7：方向键单次按下只移动一格（Intel 重点）

适用：2026-11-07 之后把方向键纳入事件级兜底的包。更早的包方向键只靠源头映射，
在独占失败、映射回读一致的 Intel 机器上一次按下会移动两格。
必须分别在 Intel 与 Apple Silicon Mac 上执行；2026-11-28 Apple Silicon 现场已确认
源头映射回读通过后原生方向键仍可能泄漏，不能再假设 Apple Silicon 不需要兜底。

注意：方向键兜底现在默认在所有架构启用。日志应出现 `HID FILTER directional_fallback=true`；
若仍没有 `HID FILTER arm events=key1xx`，按修复缺失继续定位。

1. 前置确认：日志里 `HID CONNECTED mode=monitored`、
   `HID NATIVE MAPPING phase=prepare result=verified`，即非独占且映射回读一致。
2. 左、右、上、下各短按 10 次，每次间隔至少 1 秒；每次只移动一格。
3. 按住左方向键 2 秒后松开：按配置的重复策略移动，松开立即停止，速度不得翻倍。
4. 每次方向键操作后立刻按一次电脑键盘的方向键，键盘必须正常生效；
   连续两次都被吞判失败，仅紧邻窗口期的一次被吞不算失败。
5. 触发 Command-Tab 会话后按左右键，高亮每次只移动一格。
6. 反向边界：关闭「按键映射」或在映射未生效的设备上，默认左右动作仍应由系统原生事件完成，
   每次按下同样只移动一格（不得变成零格）。

日志判读：

- 每次按下应出现 `HID FILTER arm events=key123`（或 key124/125/126）。
- 泄漏的原生按下应是 `HID FILTER suppressed event=key1xx … armed_by=prearm|arm`；
  `armed_by=prearm` 表示报告线程提前登记命中，是本修复生效的直接证据。
- 出现 `HID FILTER phase=arm_order … result=already_passed_through` 即判失败：
  原生方向键仍跑在登记之前。
- 出现 `HID FILTER phase=arm result=passthrough event=key1xx edge=down reason=held_same_key`：
  说明按下的这一刻，电脑键盘上同一颗方向键还按着没松，这次遥控器按下放弃了事件级登记
  （判据不变，属已知边界）。此时若同时看到原生方向键未被吞（双跳），按已记录的边界处理，
  不要当成修复失效；先松开键盘方向键再复测一次即可区分。
- 完全没有 `suppressed` 时先别判通过：说明这台机器上映射确实阻断了原生投递，
  双跳另有原因，按 `Bugs/2026-11-07-intel-directional-double-step.md` 重新定位。

失败判定：任一次按下移动两格、按住速度翻倍、透传会话变成零格，或键盘方向键连续被吞。

## 用例 8：macOS 27 device 级报告回调与 native mapping 共存

适用：包含 2026-11-14 macOS 27 修复的 2.0.0 候选包。必须在 macOS 27 上使用真实 RC003 或 RC001 执行。

前置确认日志：

```text
HID REPORT path=device+manager
HID REPORT device_callback registered path=device
HID NATIVE MAPPING phase=prepare result=verified
HID CONNECTED mode=monitored
```

1. 方向键、OK、音量加/减各短按 10 次，每次间隔至少 1 秒；每次只能产生一次动作。
2. TV 键短按和快速连按；不得弹出额外系统界面或向输入框写入字符。TV 的 `0x35` 标点源不在内核中和表，必须由事件 tap 拦住原生 keyCode 10/50；同时用实体键盘的 `§` 键确认不受影响。
3. Power 键短按；不得锁屏或睡眠。
4. 按住左/右方向键 2 秒后松开；按住期间按配置连发，松开立即停止，速度不得翻倍。
5. 语音键按住、松开、连续两轮；语音链路应保持正常。
6. 退出并重新打开 App，重复步骤 1；断连后重连，重复步骤 1。
7. 操作后用 Mac 键盘方向键和音量键做对照，键盘不得被吞。

日志判读：

- 每个普通按键按下应出现一次 `HID REPORT accepted`，随后出现对应 `HID EDGE pressed=...` 和 `HID BUTTON ...`；松开出现 `HID EDGE ... released=...`。
- 同一物理按下出现两条 `HID REPORT accepted` 或两个 `HID BUTTON` 判失败，说明 device/manager 去重失效。
- 完全没有 `HID REPORT accepted`，但 `HID CONNECTED` 和 `device_callback registered` 存在，且也没有 `path=manager` 的 accepted，判失败：两条路径都没有投递。
- 出现 `HID FILTER suppressed` 不作为 macOS 27 修复的通过条件；本路径依赖 native mapping 在事件产生前阻断，事件 tap 只保留兜底。
- `HID REPORT rejected reason=excluded_fingerprint` 来自发现监视器让位，属正常；其他拒绝原因按故障处理。

失败判定：任一按键无动作、重复动作、TV/Power 原生动作泄露、语音异常，或键盘同码按键被吞。

## 2026-11-15 macOS 27 device 回调静默与 manager 兜底

适用：包含 `HID REPORT PATH` 日志和双路径实际投递去重的构建。

1. 启动 App，确认遥控器已连接。启动后立即短按方向键、OK 和菜单键各 3 次。
2. 等待至少 20 秒，再重复上述按键。此窗口覆盖 BLE ready 触发的第二次 HID 监视器启动。
3. 点击连接页“立即重新连接”，连接恢复后立即重复上述按键。
4. 让 Mac 睡眠 30 秒后唤醒，等待遥控器重新连接，再重复上述按键。
5. 快速连续短按同一个键 10 次，并按住方向键 2 秒后松开。

预期：

- 每次物理按下只执行一次动作，不得重复。
- 每次按下出现一条 `HID REPORT accepted ... path=device` 或 `path=manager`。
- 同一份物理报告最多出现一条 accepted，不得同时出现 device 和 manager 两条 accepted。
- 如果 device 路径静默，允许出现 `HID REPORT PATH fallback=manager reason=device_silent`；按键仍必须正常执行。
- device 路径恢复后出现 `HID REPORT PATH device_delivery=recovered`。
- 持续按键时，`HID REPORT PATH WINDOW` 最多每 10 秒一行。
- `HID REPORT PATH watchdog result=candidate` 和 `callback_reregistered` 最多每 60 秒一次，每个 HID 监视器实例最多 3 次；不得无限重试。
- 日志不得包含原始 HID payload、设备 UUID、HID 指纹、输入文字或语音内容。

失败判定：

- `HID CONNECTED` 和 `device_callback registered` 存在，但没有任何 accepted，且 manager 路径也没有 accepted。
- 同一物理按下出现两条 accepted 或两个 `HID BUTTON`。
- `HID REPORT PATH WINDOW` 每 10 秒超过一行，或每次报告都出现 fallback/watchdog 行，造成日志爆炸。
- 断连重连、睡眠唤醒或快速连按后出现丢键、重复动作、TV/Power 原生动作泄露或键盘同码按键被吞。

自动化只验证去重策略与既有按键行为；真实 macOS 27 IOHID 投递、睡眠唤醒和 RC001/RC003 手势仍需真机执行。

## HID 会话关闭与重建

适用范围为 #1444 候选及后续构建。分别在 macOS 26 和 27 上执行。准备 RC003、已授权的输入监控和辅助功能、可观察的 OK 键动作以及可用的语音工具。按 [运行日志手册](RuntimeLogging.md) 收集脱敏日志。记录系统版本、构建号、轮次和失败时刻。

1. 断开 RC003，再恢复蓝牙连接。连接完成后立即按下并松开 OK 键。切换设备档案并重复，累计 100 轮。每轮首次按键应只执行一次，应用不应崩溃或卡住。
2. 按住方向键时断开，再重连。连发应随断开停止。新连接第一次按下和松开应正常。第二只遥控器的状态应保持独立。
3. 分别测试睡眠唤醒、关闭再开启映射、撤销并恢复权限。每次恢复后重复第一步的单次操作。Mac 键盘的音量键和方向键应正常。
4. 在 macOS 26 核对 manager 投递。在 macOS 27 核对双路径去重。若发生设备回调重挂，manager 路径应继续可用。按上节执行静默恢复验证。
5. 重连后执行 10 次极速语音按下和释放、连续两句以及收音中断连恢复。逐次检查首字、尾字和目标语音工具文字上屏。

同一 `HID SESSION operation_id` 应从 `opening` 到 `open`，停止后从 `cancelling` 到 `closed`。运行中持续缺少关闭记录、出现 `close_failed`、崩溃、漏键、重复动作、卡键、跨会话动作或语音首尾缺失均判失败。保留对应崩溃报告。进程退出截断日志时，记录证据缺口。

默认自动化覆盖线程停止和无目标设备的 manager 重建。连接测试遥控器并授予输入监控权限后，可执行以下非独占检查。它会重复匹配、打开和关闭 100 轮。它不写原生映射，不主动断开蓝牙。实际重连、按键投递和语音结果仍需按上述步骤验证。

```sh
SAYALL_PRIVATE_PLATFORM_MODE=public SAYALL_TEST_CONNECTED_HID=1 swift test --disable-keychain --filter HIDReportSessionTests
```
