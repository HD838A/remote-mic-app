# 虚拟麦克风启动时提前放行或丢失录音开头

## 证据范围

[PR #1482](https://github.com/HD838A/remote-mic-app/pull/1482) 记录 2.1.5 的 12 次会话。解码、播放和录音样本总量相符。小米有一次前段回调不足和低电平。苹果有一次录音中的重复开头在归档里只出现一次。现场没有记录目标工具开始读音频的时间。

以下缺陷来自 [PR #1483](https://github.com/HD838A/remote-mic-app/pull/1483) 候选代码。2.1.5 没有这个门控。不能用候选代码的缺陷解释旧版本的所有丢字现象。

## 复现和原因

在 `e6349fca` 上添加三条回归测试。三条均失败。

1. 先缓存 PCM，再在准备期间传入读端已打开或不可观测。原实现先判断读端，导致准备完成前放行。
2. 在准备期间依次缓存两批共 4 个样本，限制为 3 个。就绪后首次轮询仍等待。原实现只在追加下一批时检查上限。
3. 偏好为 SayAll，当前设备为 BlackHole。原实现继续选择偏好设备。

代码复核还发现，回眸在输出时才追加样本。等待读端期间取消会丢失尚未追加的开头。苹果配置缓冲超过 32,000 个样本时会删除最早的样本。若 HAL 查询迟迟不返回，计时器会跳过截止时间检查。

## 修复范围

- 会话建立后，苹果按到达顺序记录启动前缀和后续音频。配置迟迟未完成且超过容量时，保留已录开头，明确中断输出。快速重按延续同一会话时复用放行状态。
- 小米保留原配置队列和 Fn 点按路径。按住模式在读端等待前将准备期前缀交给录音，后续按批次记录。停止先提交完整缓冲，再等待自然排空。
- 会话和输出就绪后才观察当前设备。忽略过期回调。查询未完成时仍检查截止时间。不能观察时放行。异常取消记录 `completion=forced`、原因、操作编号和中断样本数。

## 验证

在公开模式下执行以下命令。

```sh
export SAYALL_PRIVATE_PLATFORM_MODE=public
swift test --disable-keychain --filter 'VoiceStartResponsivenessTests|RemoteVoiceFunctionMapperTests|ATVVProtocolTests|ATVVAudioDiagnosticsTests|TestUserDefaultsTests'
swift test --disable-keychain
swift build --disable-keychain
```

公开构建通过。定向测试 6 个套件共 116 项通过。全量测试 139 个套件共 2,085 项通过。测试前后测试偏好文件清单一致。

定向用例覆盖提前放行、配置超限、前缀只录一次、设备优先级、未知读端、停止和取消。接入顺序包含源码断言。实际读端可能属于其他进程。800 ms 是候选等待预算，尚无证据证明它适合目标工具。按[语音键测试手册](../Testing/VoiceKeyModes.md)完成实机验收前保留 Draft。小米上游到达率、低电平与 ADPCM 状态仍待独立验证。
