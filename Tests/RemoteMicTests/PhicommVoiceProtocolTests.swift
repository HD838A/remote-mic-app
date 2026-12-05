import Foundation
import Testing
@testable import RemoteMic

@Suite("Phicomm voice protocol")
struct PhicommVoiceProtocolTests {
    // MARK: - Control packets (real-device byte patterns, 2026-12-05 capture)

    @Test func parsesVoiceStartAndEnd() {
        var start = Data([0x07, 0x03, 0x01, 0x01] as [UInt8])
        start.append(Data(count: 16))
        #expect(PhicommControlPacket.parse(start) == .voiceStart)

        var end = Data([0x07, 0x03, 0x00, 0x01] as [UInt8])
        end.append(Data(count: 16))
        #expect(PhicommControlPacket.parse(end) == .voiceEnd)
    }

    @Test func parsesPeriodicStatusAndRejectsOthers() {
        var status = Data([0x0E, 0x00, 0x00, 0x01] as [UInt8])
        status.append(Data(count: 16))
        #expect(PhicommControlPacket.parse(status) == .periodicStatus)

        #expect(PhicommControlPacket.parse(Data(count: 20)) == .unknown)
        #expect(PhicommControlPacket.parse(Data([0x07, 0x03, 0x01])) == .unknown)
        #expect(PhicommControlPacket.parse(Data(count: 120)) == .unknown)
    }

    // MARK: - Audio framing

    /// Build one synthetic 120-byte packet shaped like the real device stream:
    /// two 60-byte segments, each [0x01][seq][0xAD + 56 bytes][0x00].
    private func syntheticPacket(seqA: UInt8 = 0x08, seqB: UInt8 = 0x38) -> Data {
        var bytes: [UInt8] = []
        for seq in [seqA, seqB] {
            bytes.append(0x01)
            bytes.append(seq)
            bytes.append(0xAD)
            bytes.append(contentsOf: [UInt8](repeating: 0x11, count: 56))
            bytes.append(0x00)
        }
        return Data(bytes)
    }

    @Test func extractsTwoMSBCFramesPerPacket() {
        let result = PhicommAudioFraming.extractFrames(from: syntheticPacket())
        #expect(result.rejectedPackets == 0)
        #expect(result.frames.count == 2)
        #expect(result.frames.allSatisfy { $0.count == 57 })
        #expect(result.frames.allSatisfy { $0.first == 0xAD })
    }

    @Test func rejectsMalformedPacketsWholesale() {
        var badSync = syntheticPacket()
        badSync[2] = 0x9C
        #expect(PhicommAudioFraming.extractFrames(from: badSync).rejectedPackets == 1)
        #expect(PhicommAudioFraming.extractFrames(from: badSync).frames.isEmpty)

        var badTrailer = syntheticPacket()
        badTrailer[119] = 0xFF
        #expect(PhicommAudioFraming.extractFrames(from: badTrailer).rejectedPackets == 1)

        #expect(PhicommAudioFraming.extractFrames(from: Data(count: 119)).rejectedPackets == 1)
        #expect(PhicommAudioFraming.extractFrames(from: Data()).rejectedPackets == 1)
    }

    // MARK: - Admission

    @Test func admissionRecognizesNameAndPnP() {
        #expect(PhicommAdmission.decide(
            advertisesVoiceService: false, name: "斐讯遥控器",
            pnpVendorID: nil, pnpProductID: nil
        ) == .adoptRecognizedName)
        #expect(PhicommAdmission.decide(
            advertisesVoiceService: true, name: "anything",
            pnpVendorID: 0x005D, pnpProductID: 0x0001
        ) == .adoptPnPID)
    }

    @Test func admissionIgnoresForeignPnPAndRejectsUnknownVoiceNames() {
        #expect(PhicommAdmission.decide(
            advertisesVoiceService: true, name: "斐讯遥控器",
            pnpVendorID: 0x2717, pnpProductID: 0x32B8
        ) == .ignore)
        #expect(PhicommAdmission.decide(
            advertisesVoiceService: true, name: "某遥控器",
            pnpVendorID: nil, pnpProductID: nil
        ) == .rejectUnrecognizedName("某遥控器"))
        #expect(PhicommAdmission.decide(
            advertisesVoiceService: false, name: nil,
            pnpVendorID: nil, pnpProductID: nil
        ) == .ignore)
    }

    @Test func parsesPnPIDLittleEndian() {
        let parsed = PhicommAdmission.parsePnPID(
            Data([0x01, 0x5D, 0x00, 0x01, 0x00, 0x00, 0x00])
        )
        #expect(parsed?.vendorID == 0x005D)
        #expect(parsed?.productID == 0x0001)
        #expect(PhicommAdmission.parsePnPID(Data([0x02, 0x5D, 0x00])) == nil)
        #expect(PhicommAdmission.parsePnPID(Data()) == nil)
    }

    // MARK: - Session machine

    @Test func normalSessionLifecycleCountsSamplesAndTail() {
        var machine = PhicommVoiceSessionMachine()
        #expect(machine.handleControl(.voiceStart) == .started(generation: 1))
        #expect(machine.acceptAudio(frames: 2) == 240)
        #expect(machine.handleControl(.voiceEnd) == .draining(generation: 1))
        // Tail packets during draining still count.
        #expect(machine.acceptAudio(frames: 2) == 240)
        #expect(machine.finishDraining() == .completedNormal(generation: 1, samples: 480))
        // Late packets after completion are counted, not delivered.
        #expect(machine.acceptAudio(frames: 2) == 0)
        #expect(machine.latePackets == 1)
    }

    @Test func duplicateAndUnmatchedEdgesAreIgnored() {
        var machine = PhicommVoiceSessionMachine()
        #expect(machine.handleControl(.voiceEnd) == .ignored(reason: "unmatched_end"))
        _ = machine.handleControl(.voiceStart)
        #expect(machine.handleControl(.voiceStart) == .ignored(reason: "duplicate_start"))
        #expect(machine.duplicateStarts == 1)
        #expect(machine.handleControl(.periodicStatus) == .ignored(reason: "non_session_packet"))
    }

    @Test func forcedStopReportsForcedCompletion() {
        var machine = PhicommVoiceSessionMachine()
        _ = machine.handleControl(.voiceStart)
        _ = machine.acceptAudio(frames: 4)
        let event = machine.forceStop(reason: "disconnect")
        #expect(event == .completedForced(generation: 1, reason: "disconnect", interruptedSamples: 480))
        #expect(machine.forceStop(reason: "disconnect") == .ignored(reason: "not_streaming"))
    }

    @Test func generationsAdvancePerSession() {
        var machine = PhicommVoiceSessionMachine()
        _ = machine.handleControl(.voiceStart)
        _ = machine.handleControl(.voiceEnd)
        _ = machine.finishDraining()
        #expect(machine.handleControl(.voiceStart) == .started(generation: 2))
    }
}
