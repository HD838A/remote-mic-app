import CoreAudio
import Foundation

struct AudioRouteIODevice: Equatable {
    let id: AudioDeviceID
    let kind: String

    var diagnostic: String {
        "\(kind)#\(id)"
    }

    static func listDiagnostic(_ devices: [AudioRouteIODevice]) -> String {
        devices.isEmpty ? "none" : devices.map(\.diagnostic).joined(separator: ",")
    }
}

struct AudioRouteIOAggregate: Equatable {
    let id: AudioDeviceID
    let processRunning: Bool
    let somewhereRunning: Bool
    let subdevices: [AudioRouteIODevice]

    var diagnostic: String {
        "id=\(id) process_running=\(processRunning) somewhere_running=\(somewhereRunning) " +
            "subdevices=[\(AudioRouteIODevice.listDiagnostic(subdevices))]"
    }
}

struct AudioRouteIOOutputProcess: Equatable {
    let bundleIdentifier: String
    let outputs: [AudioRouteIODevice]

    var diagnostic: String {
        "bundle=\(bundleIdentifier) outputs=[\(AudioRouteIODevice.listDiagnostic(outputs))]"
    }
}

struct AudioRouteIOObservation: Equatable {
    var processIOAvailable = false
    var processOutputRunning: Bool?
    var processOutputs: [AudioRouteIODevice] = []
    var ownAggregates: [AudioRouteIOAggregate] = []
    var otherOutputProcesses: [AudioRouteIOOutputProcess] = []
    var otherOutputProcessCount = 0
    var defaultOutput: AudioRouteIODevice?
    var defaultSystemOutput: AudioRouteIODevice?

    var diagnostic: String {
        let processIO: String
        let otherProcesses: String
        if processIOAvailable {
            processIO = "process_io=available " +
                "process_output_running=\(Self.optionalBoolean(processOutputRunning)) " +
                "process_outputs={\(AudioRouteIODevice.listDiagnostic(processOutputs))}"
            let otherProcessList = otherOutputProcesses.isEmpty
                ? "none"
                : otherOutputProcesses.map(\.diagnostic).joined(separator: "|")
            otherProcesses = "other_output_process_count=\(otherOutputProcessCount) " +
                "other_output_processes=[\(otherProcessList)]"
        } else {
            processIO = "process_io=unavailable process_output_running=unknown process_outputs=unavailable"
            otherProcesses = "other_output_process_count=unknown other_output_processes=unavailable"
        }
        let aggregates = ownAggregates.isEmpty
            ? "none"
            : ownAggregates.map(\.diagnostic).joined(separator: "|")
        return "\(processIO) own_aggregates=[\(aggregates)] \(otherProcesses) " +
            "default_output_kind=\(defaultOutput?.diagnostic ?? "none") " +
            "default_system_output_kind=\(defaultSystemOutput?.diagnostic ?? "none")"
    }

    private static func optionalBoolean(_ value: Bool?) -> String {
        value.map(String.init) ?? "unknown"
    }
}

enum AudioRouteIODeviceClassifier {
    static func classify(
        info: AudioDeviceInfo,
        transport: AudioDevicePropertyID?,
        inputChannels: Int,
        outputChannels: Int
    ) -> String {
        if info.uid.hasPrefix("CADefaultDeviceAggregate-") {
            return "private_aggregate"
        }
        switch VirtualAudioDeviceDiagnosticKind.classify(info) {
        case .miRemoteV2ch:
            return "sayall_virtual"
        case .blackHole2ch:
            return "blackhole_virtual"
        case .other, .unavailable:
            break
        }
        switch transport {
        case kAudioDeviceTransportTypeAggregate:
            return "aggregate"
        case kAudioDeviceTransportTypeBuiltIn:
            if outputChannels > 0 && inputChannels == 0 { return "built_in_speaker" }
            if inputChannels > 0 && outputChannels == 0 { return "built_in_microphone" }
            return "built_in"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return "bluetooth"
        case kAudioDeviceTransportTypeVirtual:
            return "virtual"
        case kAudioDeviceTransportTypeUSB:
            return "usb"
        default:
            return "other"
        }
    }
}
