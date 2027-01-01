import CoreAudio
import Testing
@testable import RemoteMic

struct AudioRouteIODiagnosticsTests {
    @Test
    func classifierDistinguishesSayAllBuiltInAndAggregateDevices() {
        let builtInSpeaker = AudioDeviceInfo(
            id: 85,
            uid: "BuiltInSpeakerDevice",
            name: "MacBook Pro扬声器"
        )
        let builtInMicrophone = AudioDeviceInfo(
            id: 92,
            uid: "BuiltInMicrophoneDevice",
            name: "MacBook Pro麦克风"
        )
        let sayAll = AudioDeviceInfo(id: 97, uid: "MiRemoteV2ch_UID", name: "SayAll")
        let blackHole = AudioDeviceInfo(id: 79, uid: "BlackHole2ch_UID", name: "BlackHole 2ch")
        let privateAggregate = AudioDeviceInfo(
            id: 183,
            uid: "CADefaultDeviceAggregate-79424-0",
            name: "CADefaultDeviceAggregate-79424-0"
        )
        let aggregate = AudioDeviceInfo(id: 184, uid: "custom-aggregate", name: "Multi-Output")
        let bluetooth = AudioDeviceInfo(id: 251, uid: "bluetooth", name: "Bluetooth")

        #expect(AudioRouteIODeviceClassifier.classify(
            info: builtInSpeaker,
            transport: kAudioDeviceTransportTypeBuiltIn,
            inputChannels: 0,
            outputChannels: 2
        ) == "built_in_speaker")
        #expect(AudioRouteIODeviceClassifier.classify(
            info: builtInMicrophone,
            transport: kAudioDeviceTransportTypeBuiltIn,
            inputChannels: 1,
            outputChannels: 0
        ) == "built_in_microphone")
        #expect(AudioRouteIODeviceClassifier.classify(
            info: sayAll,
            transport: kAudioDeviceTransportTypeUSB,
            inputChannels: 2,
            outputChannels: 2
        ) == "sayall_virtual")
        #expect(AudioRouteIODeviceClassifier.classify(
            info: blackHole,
            transport: kAudioDeviceTransportTypeVirtual,
            inputChannels: 2,
            outputChannels: 2
        ) == "blackhole_virtual")
        #expect(AudioRouteIODeviceClassifier.classify(
            info: privateAggregate,
            transport: kAudioDeviceTransportTypeAggregate,
            inputChannels: 1,
            outputChannels: 2
        ) == "private_aggregate")
        #expect(AudioRouteIODeviceClassifier.classify(
            info: aggregate,
            transport: kAudioDeviceTransportTypeAggregate,
            inputChannels: 0,
            outputChannels: 2
        ) == "aggregate")
        #expect(AudioRouteIODeviceClassifier.classify(
            info: bluetooth,
            transport: kAudioDeviceTransportTypeBluetooth,
            inputChannels: 1,
            outputChannels: 2
        ) == "bluetooth")
    }

    @Test
    func observationSeparatesOwnOutputFromOtherProcessOutput() {
        let observation = AudioRouteIOObservation(
            processIOAvailable: true,
            processOutputRunning: true,
            processOutputs: [AudioRouteIODevice(id: 97, kind: "sayall_virtual")],
            ownAggregates: [
                AudioRouteIOAggregate(
                    id: 183,
                    processRunning: false,
                    somewhereRunning: false,
                    subdevices: [
                        AudioRouteIODevice(id: 92, kind: "built_in_microphone"),
                        AudioRouteIODevice(id: 85, kind: "built_in_speaker"),
                    ]
                ),
            ],
            otherOutputProcesses: [
                AudioRouteIOOutputProcess(
                    bundleIdentifier: "com.example.voice",
                    outputs: [AudioRouteIODevice(id: 85, kind: "built_in_speaker")]
                ),
            ],
            otherOutputProcessCount: 1,
            defaultOutput: AudioRouteIODevice(id: 85, kind: "built_in_speaker"),
            defaultSystemOutput: AudioRouteIODevice(id: 85, kind: "built_in_speaker")
        )

        let diagnostic = observation.diagnostic
        #expect(diagnostic.contains("process_io=available"))
        #expect(diagnostic.contains("process_output_running=true"))
        #expect(diagnostic.contains("process_outputs={sayall_virtual#97}"))
        #expect(diagnostic.contains(
            "own_aggregates=[id=183 process_running=false somewhere_running=false " +
                "subdevices=[built_in_microphone#92,built_in_speaker#85]]"
        ))
        #expect(diagnostic.contains(
            "other_output_process_count=1 " +
                "other_output_processes=[bundle=com.example.voice outputs=[built_in_speaker#85]]"
        ))
        #expect(diagnostic.contains("default_output_kind=built_in_speaker#85"))
        #expect(diagnostic.contains("default_system_output_kind=built_in_speaker#85"))
    }

    @Test
    func observationFormatsEmptyListsAndUnavailableProcessIO() {
        let empty = AudioRouteIOObservation(
            processIOAvailable: true,
            processOutputRunning: false,
            processOutputs: [],
            ownAggregates: [],
            otherOutputProcesses: [],
            otherOutputProcessCount: 0
        )
        #expect(empty.diagnostic.contains("process_output_running=false"))
        #expect(empty.diagnostic.contains("process_outputs={none}"))
        #expect(empty.diagnostic.contains("own_aggregates=[none]"))
        #expect(empty.diagnostic.contains("other_output_processes=[none]"))
        #expect(empty.diagnostic.contains("default_output_kind=none"))

        let unavailable = AudioRouteIOObservation()
        #expect(unavailable.diagnostic.contains("process_io=unavailable"))
        #expect(unavailable.diagnostic.contains("process_outputs=unavailable"))
        #expect(unavailable.diagnostic.contains("other_output_process_count=unknown"))
        #expect(unavailable.diagnostic.contains("other_output_processes=unavailable"))
    }
}
