# 默认输出采样率与麦克风不同时，备用麦克风没有音频

状态：已修复，用户现场复测通过（Build 567）。

## 现象

备用模式为“当应用收听时”。ChatGPT 从 SayAll 虚拟麦克风收音时，SayAll 能识别收听方并启动 USB 麦克风，但没有声音。

## 证据

`runtime.log`（Build 566）：

- 收听方识别正常：`BACKUP MICROPHONE phase=listeners count=1`，随后 `owner=backup`、`phase=started result=capturing`。
- 默认输出为 44.1 kHz 蓝牙音箱、USB 麦克风为 48 kHz 时，采集记录为 `sample_rate_hz=44100`，全部 `samples=0`，2 秒后 `reason=no_audio`。
- 采集记录为 `sample_rate_hz=48000` 的会话绝大多数有首个 PCM。

仓库外的最小实验在同一组设备上交替运行 4 轮，每轮 1.5 秒：

| 采集方式 | 有音频的轮数 |
| --- | --- |
| `AVAudioEngine`，按 `outputFormat` 安装 tap（原实现） | 0 / 4 |
| `AVAudioEngine`，按硬件 `inputFormat` 安装 tap | 1 / 4 |
| `AVCaptureSession` | 4 / 4，首个样本约 70 ms |

## 根因

`AVAudioEngine` 的输入节点同时受默认输出设备影响。绑定所选麦克风后，`outputFormat` 仍是默认输出的采样率，与麦克风实际采样率不同，tap 收不到音频。启动后的配置变更还会停止引擎，因此只改 tap 格式不可靠。

## 修复

- 所有物理输入统一使用已有的 `AVCaptureSession` 路径，移除 `AVAudioEngine` 采集路径。
- 采集中设备断开或会话出错时记录 `device_disconnected` / `runtime_error` 并报告失败。
- 样本在采集队列上直接处理，不再二次排队，避免停止时丢失已收到的最后一批样本。

## 验证

- 全量自动化测试、签名测试、自检与治理检查通过。
- 现场复测：ChatGPT 与 Claude 各两次听写均使用 USB 备用麦克风，首个 PCM 77–117 ms，全部 `completion=normal`；用户确认正常。

## 验证边界

- 自动化测试不能模拟真实设备的采样率组合；该组合由 `Testing/MacMicrophoneInput.md` 的手工用例覆盖。
- 设备断开恢复未做实机验收。
- 备用麦克风收音中途按遥控器语音键的切换未在本次复测中出现。
