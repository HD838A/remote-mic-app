import Foundation
import Testing
@testable import RemoteMic

@Suite("mSBC decoder")
struct MSBCDecoderTests {
    /// Synthetic 440 Hz sine encoded to mSBC with ffmpeg (no human voice).
    /// Six frames (342 bytes) and their verified PCM (720 samples).
    private static let framesBase64 =
        "rQAAXrdlRUR+7ttgO7bYUQ22LEKNs31BewzA5hENtAO7bWzu2327ttvu7bR7u20a7ttuO7bfju20rQAAn7AAAABy4VVAIVVV1UVXyeVVzY5VSqRVUSaFVrFRVf4uVWC8lVAuFVU4sVXqZVV2bJVTcyVUrQAAn7AAAAALAFVnPFVf/VVWS8lVB0EVT/IVXgqVV5G5VUT2VUFbVVjRlVf91VWiplVDYFVTJsVUrQAAn7AAAADVaVV7ZJVVOmVUBzFVfQhVf0ZVWxzlVFZVVSZIVXIyFV9PpVWMJVUAJVVbQhVfi5lUrQAAn7AAAADAMlVH1FVRuMVW7BFV+o1VXLhVUAhVVXVRVfJ5VXNjlVKpFVRJoVWsVFV/i5VYLyVUrQAAn7AAAAAC4VVTixVeplVXZslVNzJVQsAVWc8VV/9VVZLyVUHQRVP8hVeCpVXkblVRPZVQVtVU"
    private static let pcmBase64 =
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQABAAEAAQABAAAAAAAAAAAAAAAAAAEAAQACAAIAAgADAAQAAwABAP7//P/5//f/9v/4//n/+v/2//D/7//y/wIAEgAbACIAIQAlACcAGQAKAPz//f8HAPz/CwAPAAcALgAXAAgAIgAKAAQA/v/V/w0A9P8xAL8CjwXaBz8KGQzFDegOyQ8eEM4PNw8IDpIMiApACNkFJwNyAKz99/pf+BP2HPSA8kXxavAM8CfwwfDL8UPzHvVM9735WvwT/9IBgwQSB20JgQtADZkOhw/9D/gPeA+FDiQNXAs+CdsGQwSKAcb+DPxv+QT33/QQ86TxpfAb8ArwcPBL8ZfyR/RS9qb4NPvk/acAZgMMBoQIvAqfDCMOOg/dDwYQsw/pDqwNBQwCCrUHLQV+Ar3//vxY+tz3nfWv8x3y9vBB8APwQPD18B/yr/Od9dv3WPoA/b//fwIvBbQH/wkADKIN3g6pD/sP0g80DyEOogzDCpMIIAZ9A8AA/v1L+7z4ZfZY9KLyVPF18AvwG/Cj8KPxD/Pe9AT3bvkH/L7+ggE2BM0GLwlMCxQNdw5sD+0P8Q9/D5QOOQ16C2UJCQd3BMIBAP9F/Kf5OPcN9Tbzv/G38CLwBvBm8D3xgfIt9DP2hPgN+779gAA/A+MFWwiUCnoMAw4gD8kP+w+0D/UOxQ0qDDMK7AdqBb4C//8//ZT6FPjQ9dnzP/IO8UzwA/A08N7w+/GE82z1pvcd+sL8gf9BAvEEfAfMCdMLfw3FDpwP+Q/fD0kPPg7HDPIKyQhcBr0DAQE//or7+Pic9oX0xPJs8YLwD/AX8JbwiPHq8rD0zfYu+cb7fv5CAfoDlQb+CCAL7wxcDlkP4w/1D40PrQ5eDakLmwlCB7IEAQJA/4P84vlv9zz1XfPe8cvwLPAE8FjwIfFd8gD0AfZM+NL6gP1AAP8CpwUjCGIKUQzjDQwPwA//D8EPCw/hDVEMYwolCKcFAANCAIH90fpM+AD2//Nd8iHxVvAF8C7wy/De8V3zPPVs99/5gvxA/wICswREB5oJqAtdDawOiw/1D+UPXA9dDvAMIgv8CJIG+QNAAX7+yfsz+dD2tPTs8onxlPAT8A7wgfBs8cfyhvSb9vb4ifs+/gABuwNaBsgI8wrKDEEOSA/eD/oPmg/DDn8N0wvMCXsH8gRDAoD/wfwd+qX3bPWG8/3x4PA38AXwSvAK8Tvy1vPN9RP4lvpC/QEAvwJrBesHMQonDMEN8g60D/0PzA8iDwUOfQyUCloI4gU+A38Avv0P+4T4M/Yt9IDyOvFk8AfwIvC28MHxOfMO9Tf3pPlD/P/+wgF2BAgHZAl7CzsNlA5+D/EP6Q9qD3gOFQ1PCzMJ0QY6BIIBvv4G/Gv5Avff9BHzpPGn8B3wC/Bz8FLxofJW9GX2vvhO+//9wAB9Ax0GkQjECqMMIQ41D9QP/A+oD98OpA0ADP8JtAcuBX8Cv/8A/Vn63fed9a7zHPL08EDwAvA/8PXwHvKv85312/dY+gD9v/9/Ai8FtAf/CQAMog3eDqkP+w/SDzQPIQ6iDMMKkwggBn0DwAD+/Uv7vPhl9lj0ovJU8XXwC/Ab8KPwo/EP8970BPdu+Qf8vv6CATYEzQYvCUwLFA13DmwP7Q/xD38PlA45DXoLZQkJB3cEwgEA/0X8p/k49w31NvO/8bfwIvAG8GbwPfGB8i30M/aE+A37vv2AAD8D4wVbCJQKegwDDiAPyQ/7D7QP9Q7FDSoMMwrsB2oFvgL//z/9lPoU+ND12fM/8g7xTPAD8DTw3vD78YTzbPWm9x36wvyB/0EC8QR8B8wJ0wt/DcUOnA/5D98PSQ8+DscM8grJCFwGvQMBAT/+ivv4+Jz2hfTE8mzxgvAP8Bfw"

    private func frames() -> [Data] {
        let raw = Data(base64Encoded: Self.framesBase64)!
        return stride(from: 0, to: raw.count - 56, by: 57).map {
            raw.subdata(in: ($0)..<($0 + 57))
        }
    }

    private func expectedPCM() -> [Int16] {
        let raw = Data(base64Encoded: Self.pcmBase64)!
        return stride(from: 0, to: raw.count - 1, by: 2).map {
            Int16(bitPattern: UInt16(raw[$0]) | UInt16(raw[$0 + 1]) << 8)
        }
    }

    @Test func decodesSyntheticVectorExactly() {
        let decoder = MSBCDecoder()
        var pcm: [Int16] = []
        for frame in frames() {
            let samples = decoder.decode(frame: frame)
            #expect(samples?.count == 120)
            pcm.append(contentsOf: samples ?? [])
        }
        #expect(decoder.framesDecoded == 6)
        #expect(decoder.framesRejected == 0)
        #expect(pcm == expectedPCM())
    }

    @Test func rejectsBadSyncTruncationAndCRC() {
        let decoder = MSBCDecoder()
        var badSync = frames()[0]
        badSync[0] = 0x9C
        #expect(decoder.decode(frame: badSync) == nil)

        #expect(decoder.decode(frame: Data(count: 56)) == nil)
        #expect(decoder.decode(frame: Data()) == nil)

        // CRC 覆盖帧头描述字节与 scale factors（第 4..7 字节），改坏此处必须被拒绝；
        // 改坏采样数据区不影响 CRC（那是解码质量问题，不是帧合法性问题）。
        var badCRC = frames()[0]
        badCRC[5] ^= 0xFF
        #expect(decoder.decode(frame: badCRC) == nil)
        #expect(decoder.framesRejected == 4)
    }

    @Test func resetRestoresDeterministicOutput() {
        let decoder = MSBCDecoder()
        var first: [Int16] = []
        for frame in frames() { first.append(contentsOf: decoder.decode(frame: frame) ?? []) }
        decoder.reset()
        var second: [Int16] = []
        for frame in frames() { second.append(contentsOf: decoder.decode(frame: frame) ?? []) }
        #expect(first == second)
    }
}
