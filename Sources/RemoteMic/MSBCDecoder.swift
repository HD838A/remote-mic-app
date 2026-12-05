import Foundation

/// 宽带语音 mSBC 解码器（单声道、16 kHz、8 子带、15 块、bitpool 26、每帧 57 字节 ->
/// 120 个 16-bit PCM 样本）。
///
/// 实现移植自 google/libsbc（Apache-2.0）的定点解码路径，只保留 mSBC 固定参数的
/// 单声道分支：帧头/CRC、loudness 比特分配、去量化、DCT-8 合成滤波与窗函数表。
/// 上游版权与许可见 `THIRD_PARTY_NOTICES.md` 的 libsbc 条目；本文件按同一许可证署名。
///
/// 与上游一致，CRC 或帧结构不合法时整帧拒绝（返回 nil 并计数），不输出伪造样本；
/// 解码器持有合成滤波状态，会话之间必须 `reset()`，不得跨会话串用旧状态生成样本。
final class MSBCDecoder {
    /// 单帧固定参数（Bluetooth HFP mSBC）。
    static let frameByteCount = 57
    static let samplesPerFrame = 120
    private static let subbands = 8
    private static let blocks = 15
    private static let bitpool = 26

    private(set) var framesDecoded = 0
    private(set) var framesRejected = 0

    // 合成滤波状态：v[odd/even][subband][10]，idx 为循环位置。
    private var v: [[[Int16]]] = Array(
        repeating: Array(repeating: Array(repeating: 0, count: 10), count: 8),
        count: 2
    )
    private var idx = 0

    init() {}

    func reset() {
        v = Array(
            repeating: Array(repeating: Array(repeating: 0, count: 10), count: 8),
            count: 2
        )
        idx = 0
    }

    /// 解一帧 57 字节 mSBC 数据，合法帧返回恰好 120 个样本。
    func decode(frame data: Data) -> [Int16]? {
        guard data.count == Self.frameByteCount, data.first == 0xAD else {
            framesRejected += 1
            return nil
        }
        let bytes = Array(data)
        // 帧头 4 字节：sync(0xAD)、reserved(2)、CRC(1)。scale factors 从第 4 字节起。
        guard Self.computeCRC(bytes: bytes) == bytes[3] else {
            framesRejected += 1
            return nil
        }
        var reader = BitReader(bytes: bytes, bitOffset: 32)
        var scaleFactors = [Int](repeating: 0, count: Self.subbands)
        for isb in 0..<Self.subbands {
            guard let value = reader.read(4) else {
                framesRejected += 1
                return nil
            }
            scaleFactors[isb] = value
        }
        let nbits = Self.computeNBits(scaleFactors: scaleFactors)
        let maxScf = scaleFactors.max() ?? 0
        let sbScale = (15 - maxScf) - (17 - 16)

        var sbSamples = [Int16](repeating: 0, count: Self.blocks * Self.subbands)
        for iblk in 0..<Self.blocks {
            for isb in 0..<Self.subbands {
                let nbit = nbits[isb]
                let index = iblk * Self.subbands + isb
                guard nbit > 0 else {
                    sbSamples[index] = 0
                    continue
                }
                guard let raw = reader.read(nbit) else {
                    framesRejected += 1
                    return nil
                }
                let scaled = (Int64((raw << 1) | 1)) * Int64(Self.rangeScale[nbit - 1])
                let shift = 28 - ((scaleFactors[isb] + 1) + sbScale)
                // 与上游一致取低 16 位截断（设计动态范围保证不溢出，截断只是兜底语义对齐）。
                sbSamples[index] = Int16(truncatingIfNeeded: (scaled - (1 << 28)) >> shift)
            }
        }

        var pcm = [Int16](repeating: 0, count: Self.samplesPerFrame)
        for iblk in 0..<Self.blocks {
            let blockSamples = Array(sbSamples[(iblk * Self.subbands)..<((iblk + 1) * Self.subbands)])
            synthesizeBlock(blockSamples, scale: sbScale, into: &pcm, blockIndex: iblk)
        }
        framesDecoded += 1
        return pcm
    }

    // MARK: - Bit allocation (loudness, 16 kHz, 8 subbands)

    private static let rangeScale: [Int32] = [
        0x0FFFFFFF, 0x05555556, 0x02492492, 0x01111111,
        0x00842108, 0x00410410, 0x00204081, 0x00101010,
        0x00080402, 0x00040100, 0x00020040, 0x00010010,
        0x00008004, 0x00004001, 0x00002000, 0x00001000,
    ]

    private static func computeNBits(scaleFactors: [Int]) -> [Int] {
        let loudnessOffset = [-2, 0, 0, 0, 0, 0, 0, 1]
        var bitneeds = [Int](repeating: 0, count: subbands)
        var maxBitneed = 0
        for isb in 0..<subbands {
            let scf = scaleFactors[isb]
            var bitneed = scf != 0 ? scf - loudnessOffset[isb] : -5
            if bitneed > 0 { bitneed >>= 1 }
            bitneeds[isb] = bitneed
            maxBitneed = max(maxBitneed, bitneed)
        }

        var bitcount = 0
        var bitslice = maxBitneed + 1
        var bc = 0
        while bc < bitpool {
            let bs = bitslice
            bitslice -= 1
            bitcount = bc
            if bitcount == bitpool { break }
            for isb in 0..<subbands {
                let bn = bitneeds[isb]
                bc += (bn >= bs && bn < bs + 15 ? 1 : 0) + (bn == bs ? 1 : 0)
            }
        }

        var nbits = [Int](repeating: 0, count: subbands)
        for isb in 0..<subbands {
            let nbit = bitneeds[isb] - bitslice
            nbits[isb] = nbit < 2 ? 0 : (nbit > 16 ? 16 : nbit)
        }
        for isb in 0..<subbands where bitcount < bitpool {
            let n = (nbits[isb] != 0 && nbits[isb] < 16) ? 1
                : (bitneeds[isb] == bitslice + 1 && bitpool > bitcount + 1) ? 2 : 0
            nbits[isb] += n
            bitcount += n
        }
        for isb in 0..<subbands where bitcount < bitpool {
            let n = nbits[isb] < 16 ? 1 : 0
            nbits[isb] += n
            bitcount += n
        }
        return nbits
    }

    // MARK: - CRC-8 (poly 0x1D, init 0x0F)

    /// 按生成多项式 0x1D 现场生成查找表，避免手抄表出错。
    private static let crcTable: [UInt8] = (0...255).map { seed in
        var crc = UInt8(seed)
        for _ in 0..<8 {
            crc = (crc & 0x80) != 0 ? UInt8(truncatingIfNeeded: (UInt16(crc) << 1) ^ 0x1D) : crc << 1
        }
        return crc
    }

    private static func computeCRC(bytes: [UInt8]) -> UInt8 {
        // CRC 覆盖帧头描述字节（bytes 1...2）与 scale factors（bytes 4...7，共 32 bit）。
        var crc: UInt8 = 0x0F
        crc = crcTable[Int(crc ^ bytes[1])]
        crc = crcTable[Int(crc ^ bytes[2])]
        for i in 4..<8 {
            crc = crcTable[Int(crc ^ bytes[i])]
        }
        return crc
    }

    // MARK: - Synthesis filterbank

    private static let window8: [[Int16]] = [
        [0, -132, -371, -848, -4456, -9631, 4456, -848, 371, -132,
         0, -132, -371, -848, -4456, -9631, 4456, -848, 371, -132],
        [-10, -138, -526, -580, -5438, -9528, 3486, -1004, 229, -117,
         -10, -138, -526, -580, -5438, -9528, 3486, -1004, 229, -117],
        [-22, -131, -685, -192, -6395, -9224, 2561, -1063, 108, -97,
         -22, -131, -685, -192, -6395, -9224, 2561, -1063, 108, -97],
        [-36, -106, -835, 322, -7287, -8734, 1711, -1042, 12, -75,
         -36, -106, -835, 322, -7287, -8734, 1711, -1042, 12, -75],
        [-54, -59, -960, 959, -8078, -8078, 959, -960, -59, -54,
         -54, -59, -960, 959, -8078, -8078, 959, -960, -59, -54],
        [-75, 12, -1042, 1711, -8734, -7287, 322, -835, -106, -36,
         -75, 12, -1042, 1711, -8734, -7287, 322, -835, -106, -36],
        [-97, 108, -1063, 2561, -9224, -6395, -192, -685, -131, -22,
         -97, 108, -1063, 2561, -9224, -6395, -192, -685, -131, -22],
        [-117, 229, -1004, 3486, -9528, -5438, -580, -526, -138, -10,
         -117, 229, -1004, 3486, -9528, -5438, -580, -526, -138, -10],
    ]

    private static let cos16: [Int32] = [8192, 8035, 7568, 6811, 5793, 4551, 3135, 1598]

    private func sat16(_ value: Int32) -> Int16 {
        Int16(clamping: value)
    }

    /// 8 子带一帧块的合成：DCT-8 写入双缓冲，再加窗输出 8 个 PCM 样本。
    private func synthesizeBlock(_ input: [Int16], scale: Int, into pcm: inout [Int16], blockIndex: Int) {
        let dctIdx = idx != 0 ? 10 - idx : 0
        let odd = dctIdx & 1

        let s07 = Int32((Int(input[0]) + Int(input[7])) >> 1)
        let d07 = Int32((Int(input[0]) - Int(input[7])) >> 1)
        let s16 = Int32((Int(input[1]) + Int(input[6])) >> 1)
        let d16 = Int32((Int(input[1]) - Int(input[6])) >> 1)
        let s25 = Int32((Int(input[2]) + Int(input[5])) >> 1)
        let d25 = Int32((Int(input[2]) - Int(input[5])) >> 1)
        let s34 = Int32((Int(input[3]) + Int(input[4])) >> 1)
        let d34 = Int32((Int(input[3]) - Int(input[4])) >> 1)

        var a0 = ((s07 + s34) - (s25 + s16)) * Self.cos16[4]
        var b3 = (-(s07 + s34) - (s25 + s16)) << 13
        var a2 = (s07 - s34) * Self.cos16[6] + (s25 - s16) * Self.cos16[2]
        var b1 = (s34 - s07) * Self.cos16[2] + (s25 - s16) * Self.cos16[6]
        var a1 = d07 * Self.cos16[5] - d16 * Self.cos16[1] + d25 * Self.cos16[7] + d34 * Self.cos16[3]
        var b2 = -d07 * Self.cos16[1] - d16 * Self.cos16[3] - d25 * Self.cos16[5] - d34 * Self.cos16[7]
        var a3 = d07 * Self.cos16[7] - d16 * Self.cos16[5] + d25 * Self.cos16[3] - d34 * Self.cos16[1]
        var b0 = -d07 * Self.cos16[3] + d16 * Self.cos16[7] + d25 * Self.cos16[1] + d34 * Self.cos16[5]

        let shr = 12 + scale
        let rounding = Int32(1) << (shr - 1)
        a0 = (a0 + rounding) >> shr; b0 = (b0 + rounding) >> shr
        a1 = (a1 + rounding) >> shr; b1 = (b1 + rounding) >> shr
        a2 = (a2 + rounding) >> shr; b2 = (b2 + rounding) >> shr
        a3 = (a3 + rounding) >> shr; b3 = (b3 + rounding) >> shr

        v[odd][0][dctIdx] = sat16(a0);  v[odd][7][dctIdx] = sat16(-a1)
        v[odd][1][dctIdx] = sat16(a1);  v[odd][6][dctIdx] = sat16(-a2)
        v[odd][2][dctIdx] = sat16(a2);  v[odd][5][dctIdx] = sat16(-a3)
        v[odd][3][dctIdx] = sat16(a3);  v[odd][4][dctIdx] = 0

        v[1 - odd][0][dctIdx] = sat16(-a0); v[1 - odd][7][dctIdx] = sat16(b0)
        v[1 - odd][1][dctIdx] = sat16(b0);  v[1 - odd][6][dctIdx] = sat16(b1)
        v[1 - odd][2][dctIdx] = sat16(b1);  v[1 - odd][5][dctIdx] = sat16(b2)
        v[1 - odd][3][dctIdx] = sat16(b2);  v[1 - odd][4][dctIdx] = sat16(b3)

        for i in 0..<Self.subbands {
            var s: Int32 = 0
            for j in 0..<10 {
                s += Int32(v[odd][i][j]) * Int32(Self.window8[i][idx + j])
            }
            pcm[blockIndex * Self.subbands + i] = sat16((s + (1 << 12)) >> 13)
        }
        idx = idx < 9 ? idx + 1 : 0
    }

    /// MSB-first 位读取器，越界返回 nil（整帧拒绝而不是补零解码）。
    private struct BitReader {
        let bytes: [UInt8]
        var bitPosition: Int

        init(bytes: [UInt8], bitOffset: Int) {
            self.bytes = bytes
            self.bitPosition = bitOffset
        }

        mutating func read(_ count: Int) -> Int? {
            guard count > 0, bitPosition + count <= bytes.count * 8 else { return nil }
            var value = 0
            for _ in 0..<count {
                let byte = bytes[bitPosition / 8]
                let bit = (byte >> (7 - (bitPosition % 8))) & 1
                value = (value << 1) | Int(bit)
                bitPosition += 1
            }
            return value
        }
    }
}
