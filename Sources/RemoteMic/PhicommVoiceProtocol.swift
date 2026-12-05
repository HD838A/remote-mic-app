import Foundation

/// 斐讯 T1/N1 原装语音遥控器的 BLE 协议（Realtek 方案）。
///
/// 全部参数来自 2026-12-05 本机真机抓包（见 `Testing/PhicommVoiceRemote.md`），
/// 不是第三方文档转述：第三方资料把控制包写成 `07 FC …`，真机实测为
/// `07 03 01/00`，以真机为准。
enum PhicommVoiceProtocol {
    /// 语音私有服务（标准服务之外的厂商服务）。
    static let serviceUUID = "1920"
    /// 遥控器 -> 主机：控制包与音频包共用同一条通知特征。
    static let voiceCharacteristicUUID = "2B00"
    /// 主机 -> 遥控器：本产品不使用（遥控器自主推流，无开麦命令）。
    static let commandCharacteristicUUID = "2B01"

    static let batteryServiceUUID = "180F"
    static let batteryLevelUUID = "2A19"
    static let deviceInformationServiceUUID = "180A"
    static let pnpIDUUID = "2A50"

    /// 广播/系统蓝牙名（真机实测）。
    static let advertisedName = "斐讯遥控器"
    /// DIS PnP ID 解析出的 SIG 厂商/产品（真机实测 `01 5D 00 01 00 00 00`）。
    static let vendorID: UInt16 = 0x005D
    static let productID: UInt16 = 0x0001

    /// 一个 BLE 音频包的字节数：两帧各 60 字节。
    static let audioPacketByteCount = 120
    /// 每帧在包内的步长：2 字节包头 + 57 字节 mSBC 帧 + 1 字节填充。
    static let frameStride = 60
    static let frameHeaderByteCount = 2
    /// mSBC 帧长（解码器输入）。
    static let msbcFrameByteCount = 57
    /// 每帧解出的样本数（16 kHz，120 样本 = 7.5 ms；两帧一包 = 15 ms）。
    static let samplesPerFrame = 120
    static let sampleRate = 16_000
}

/// `2B00` 上 20 字节控制/状态包的解析结果。
enum PhicommControlPacket: Equatable {
    /// 语音键按下、开始推流：`07 03 01 …`
    case voiceStart
    /// 语音键松开、结束推流：`07 03 00 …`
    case voiceEnd
    /// 周期状态包：`0E 00 00 01 …`（用途未完全确认，疑似电量/状态；不参与会话判定）。
    case periodicStatus
    /// 其它 20 字节包或长度不符的包。
    case unknown

    static func parse(_ data: Data) -> PhicommControlPacket {
        let bytes = Array(data)
        guard bytes.count == 20 else { return .unknown }
        if bytes[0] == 0x07, bytes[1] == 0x03 {
            if bytes[2] == 0x01 { return .voiceStart }
            if bytes[2] == 0x00 { return .voiceEnd }
            return .unknown
        }
        if bytes[0] == 0x0E { return .periodicStatus }
        return .unknown
    }
}

/// 把 120 字节 BLE 音频包切成 57 字节 mSBC 帧。
enum PhicommAudioFraming {
    /// 切帧结果：有效帧与被拒绝的包计数分开报告，不把坏包静默当音频。
    struct Extraction: Equatable {
        var frames: [Data] = []
        var rejectedPackets = 0
    }

    static func extractFrames(from packet: Data) -> Extraction {
        var result = Extraction()
        guard packet.count == PhicommVoiceProtocol.audioPacketByteCount else {
            result.rejectedPackets = 1
            return result
        }
        let bytes = Array(packet)
        for segmentStart in stride(from: 0, to: bytes.count, by: PhicommVoiceProtocol.frameStride) {
            // 每段固定形态：[0x01][序号][0xAD …57 字节 mSBC…][0x00]。
            // 序号字节在 0x08/0xC8 等值之间交替，只校验恒定字节，序号原样忽略。
            guard bytes[segmentStart] == 0x01,
                  bytes[segmentStart + 2] == 0xAD,
                  bytes[segmentStart + PhicommVoiceProtocol.frameStride - 1] == 0x00
            else {
                result.rejectedPackets = 1
                result.frames = []
                return result
            }
            let frameStart = segmentStart + PhicommVoiceProtocol.frameHeaderByteCount
            let frameEnd = frameStart + PhicommVoiceProtocol.msbcFrameByteCount
            result.frames.append(Data(bytes[frameStart..<frameEnd]))
        }
        return result
    }
}

/// 斐讯设备的发现准入判定（纯函数）。
///
/// 与小米 ATVV 的准入分开维护：小米只认 DIS 型号串；斐讯的 DIS 串是
/// Realtek 模板占位值（真机实测 `RTKBee…`），永远认不出来，因此斐讯
/// 只认「广播名 / PnP VID-PID / 语音服务」三类证据，且都只作连接前预筛，
/// 最终身份以连上后读到的 PnP ID 与服务表为准，不靠广播名直接建档。
enum PhicommAdmissionDecision: Equatable {
    case adoptRecognizedName
    case adoptPnPID
    case ignore
    case rejectUnrecognizedName(String)

    var isAdopted: Bool {
        switch self {
        case .adoptRecognizedName, .adoptPnPID: return true
        case .ignore, .rejectUnrecognizedName: return false
        }
    }

    var logReason: String {
        switch self {
        case .adoptRecognizedName: return "recognized_name"
        case .adoptPnPID: return "pnp_id"
        case .ignore: return "ignore"
        case .rejectUnrecognizedName: return "unrecognized_name"
        }
    }
}

enum PhicommAdmission {
    static func decide(
        advertisesVoiceService: Bool,
        name: String?,
        pnpVendorID: UInt16?,
        pnpProductID: UInt16?
    ) -> PhicommAdmissionDecision {
        if let pnpVendorID, let pnpProductID {
            return (pnpVendorID == PhicommVoiceProtocol.vendorID
                && pnpProductID == PhicommVoiceProtocol.productID)
                ? .adoptPnPID
                : .ignore
        }
        let normalized = name?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if normalized == PhicommVoiceProtocol.advertisedName {
            return .adoptRecognizedName
        }
        guard advertisesVoiceService else { return .ignore }
        if !normalized.isEmpty {
            return .rejectUnrecognizedName(normalized)
        }
        return .ignore
    }

    /// 从 DIS PnP ID（`2A50`）原始数据解析 SIG VID/PID。
    /// 布局：[来源(1)][VID 小端(2)][PID 小端(2)][版本(2)]；来源 1 = Bluetooth SIG。
    static func parsePnPID(_ data: Data) -> (vendorID: UInt16, productID: UInt16)? {
        let bytes = Array(data)
        guard bytes.count >= 5, bytes[0] == 0x01 else { return nil }
        let vid = UInt16(bytes[1]) | UInt16(bytes[2]) << 8
        let pid = UInt16(bytes[3]) | UInt16(bytes[4]) << 8
        return (vid, pid)
    }
}

/// 斐讯语音会话状态机（纯逻辑，无 CoreBluetooth 依赖）。
///
/// 会话生命周期与跨硬件合同对齐：
/// - `voiceStart` 后立即进入 streaming（遥控器自主推流，不等待主机开麦）；
/// - `voiceEnd` 进入 draining，尾包继续接受，直到桥层确认排空才 completed(normal)；
/// - 断连/超时在 streaming/draining 中结束一律 completed(forced)，并带中断样本数，
///   不得把异常丢失记成正常完成；
/// - 重复 start、无会话的 end、旧 generation 的迟到包全部计数后忽略。
struct PhicommVoiceSessionMachine {
    enum State: Equatable {
        case idle
        case streaming(generation: UInt64)
        case draining(generation: UInt64)
    }

    enum Event: Equatable {
        case started(generation: UInt64)
        case draining(generation: UInt64)
        case completedNormal(generation: UInt64, samples: Int)
        case completedForced(generation: UInt64, reason: String, interruptedSamples: Int)
        case ignored(reason: String)
    }

    private(set) var state: State = .idle
    private(set) var generation: UInt64 = 0
    /// 当前会话已接受的样本数（帧数 × 120）。
    private(set) var sessionSamples = 0
    private(set) var sessionPackets = 0
    private(set) var duplicateStarts = 0
    private(set) var unmatchedEnds = 0
    private(set) var latePackets = 0

    var isStreaming: Bool {
        if case .streaming = state { return true }
        return false
    }

    mutating func handleControl(_ packet: PhicommControlPacket) -> Event {
        switch (state, packet) {
        case (.idle, .voiceStart):
            generation &+= 1
            sessionSamples = 0
            sessionPackets = 0
            state = .streaming(generation: generation)
            return .started(generation: generation)
        case (.streaming, .voiceStart), (.draining, .voiceStart):
            duplicateStarts += 1
            return .ignored(reason: "duplicate_start")
        case (.streaming(let g), .voiceEnd):
            state = .draining(generation: g)
            return .draining(generation: g)
        case (.draining, .voiceEnd):
            return .ignored(reason: "duplicate_end")
        case (.idle, .voiceEnd):
            unmatchedEnds += 1
            return .ignored(reason: "unmatched_end")
        case (_, .periodicStatus), (_, .unknown):
            return .ignored(reason: "non_session_packet")
        }
    }

    /// 接受一个音频包切出的帧数；返回本包新增样本数，非会话期返回 0 并计数。
    @discardableResult
    mutating func acceptAudio(frames: Int) -> Int {
        switch state {
        case .streaming, .draining:
            let samples = frames * PhicommVoiceProtocol.samplesPerFrame
            sessionSamples += samples
            sessionPackets += 1
            return samples
        case .idle:
            latePackets += 1
            return 0
        }
    }

    /// draining 中尾包排空完成（桥层以最后一个尾包后的静默窗口判定）。
    mutating func finishDraining() -> Event {
        guard case .draining(let g) = state else {
            return .ignored(reason: "not_draining")
        }
        state = .idle
        return .completedNormal(generation: g, samples: sessionSamples)
    }

    /// 断连、超时、桥停止等异常终止。
    mutating func forceStop(reason: String) -> Event {
        switch state {
        case .streaming(let g), .draining(let g):
            state = .idle
            return .completedForced(
                generation: g, reason: reason, interruptedSamples: sessionSamples
            )
        case .idle:
            return .ignored(reason: "not_streaming")
        }
    }
}
