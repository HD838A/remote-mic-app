import Foundation
import Testing
@testable import RemoteMic

/// 苹果遥控器语音键必须遵守“语音键模拟 Fn 点按”：
/// 按住式工具（豆包输入法、Vokie 按住）持续按住 Fn 到遥控器松键；
/// 点按式工具（Typeless）在按下时立即发一次短 Fn 点按，
/// 音频自然排空后再发一次结束点按。
@Suite("Apple Remote Typeless Fn tap")
struct AppleRemoteTypelessFnTapTests {
    private static var source: String {
        get throws {
            let root = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            return try String(
                contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
                encoding: .utf8
            )
        }
    }

    @Test func appleRemoteVoiceStartsShortFnTapWhenFnTapModeEnabled() throws {
        let source = try Self.source
        let start = try #require(source.range(of: "private func beginAppleRemoteVoice"))
        let stop = try #require(source.range(
            of: "private func endAppleRemoteVoice",
            range: start.upperBound..<source.endIndex
        ))
        let function = source[start.lowerBound..<stop.lowerBound]

        // 按住路径保留原来的立即按下。
        #expect(function.contains("updateVoiceKeyState("))
        // 点按模式在按下后按点按时长自动松开，而不是等遥控器松键。
        let fnTap = try #require(function.range(
            of: "appleRemoteVoiceFnTapActive = settings.voiceFnTapModeEnabled"
        ))
        let schedule = try #require(function.range(of: "scheduleAppleRemoteVoiceFnTapRelease()"))
        #expect(fnTap.lowerBound < schedule.lowerBound)
        #expect(function.contains("APPLE REMOTE VOICE fn_drive=taps phase=start_tap"))

        let helperStart = try #require(source.range(
            of: "private func scheduleAppleRemoteVoiceFnTapRelease()"
        ))
        let helperEnd = try #require(source.range(
            of: "private func completeAppleRemoteVoiceFnTap()",
            range: helperStart.upperBound..<source.endIndex
        ))
        let helper = source[helperStart.lowerBound..<helperEnd.lowerBound]
        #expect(helper.contains(
            "releaseVoiceKeyIfNeeded(owner: .appleRemote, forceSoftware: true)"
        ))
        #expect(helper.contains("deadline: .now() + Self.appleRemoteVoiceFnTapDuration"))
        #expect(helper.contains("APPLE REMOTE VOICE fn_drive=taps phase=start_released"))
        #expect(source.contains(
            "private static let appleRemoteVoiceFnTapDuration: TimeInterval = 0.12"
        ))
    }

    @Test func appleRemoteVoicePostsStopTapAfterAudioDrainAndKeepsHoldPath() throws {
        let source = try Self.source
        let stopStart = try #require(source.range(of: "private func completeAppleRemoteVoiceStop"))
        let stopEnd = try #require(source.range(
            of: "private func scheduleAppleRemoteVoiceFnTapRelease()",
            range: stopStart.upperBound..<source.endIndex
        ))
        let stopSource = source[stopStart.lowerBound..<stopEnd.lowerBound]
        let stopTap = try #require(stopSource.range(
            of: "released = completeAppleRemoteVoiceFnTap()"
        ))
        let holdRelease = try #require(stopSource.range(
            of: "released = releaseVoiceKeyIfNeeded(owner: .appleRemote, forceSoftware: true)"
        ))
        #expect(stopTap.lowerBound < holdRelease.lowerBound)
        #expect(stopSource.contains("appleRemoteVoiceFnTapActive = false"))

        let helperStart = try #require(source.range(
            of: "private func completeAppleRemoteVoiceFnTap()"
        ))
        let helperEnd = try #require(source.range(
            of: "private func receiveAppleRemoteAudio(",
            range: helperStart.upperBound..<source.endIndex
        ))
        let helper = source[helperStart.lowerBound..<helperEnd.lowerBound]
        // 结束点按是一次完整的按下 / 松开；
        // 极短按下先补完开始点按的松开。
        let firstRelease = try #require(helper.range(
            of: "releaseVoiceKeyIfNeeded(owner: .appleRemote, forceSoftware: true)"
        ))
        let press = try #require(helper.range(
            of: "updateVoiceKeyState(",
            range: firstRelease.upperBound..<helper.endIndex
        ))
        let finalRelease = try #require(helper.range(
            of: "releaseVoiceKeyIfNeeded(owner: .appleRemote, forceSoftware: true)",
            range: press.upperBound..<helper.endIndex
        ))
        #expect(firstRelease.lowerBound < press.lowerBound)
        #expect(press.lowerBound < finalRelease.lowerBound)
        #expect(helper.contains("APPLE REMOTE VOICE fn_drive=taps phase=stop_tap"))
    }

    @Test func fullRemoteResetClosesActiveFnTapSession() throws {
        let source = try Self.source
        let resetStart = try #require(source.range(of: "private func resetAllAppleRemoteState("))
        let resetEnd = try #require(source.range(
            of: "private func refreshAppleRemoteActiveButtons()",
            range: resetStart.upperBound..<source.endIndex
        ))
        let resetSource = source[resetStart.lowerBound..<resetEnd.lowerBound]
        #expect(resetSource.contains("if appleRemoteVoiceFnTapActive {"))
        #expect(resetSource.contains("completeAppleRemoteVoiceFnTap()"))
        #expect(resetSource.contains("appleRemoteVoiceFnTapActive = false"))
    }
}
