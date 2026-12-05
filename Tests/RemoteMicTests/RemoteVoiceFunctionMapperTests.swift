import Testing
@testable import RemoteMic

@Suite("Xiaomi RC001/RC003 hardware Fn mapping")
struct RemoteVoiceFunctionMapperTests {
    @Test(arguments: [XiaomiRemoteModel.rc001, .rc003])
    func bothXiaomiModelsUseTheSharedVoiceMappingPolicy(_ model: XiaomiRemoteModel) {
        #expect(!model.usesPrivateAdapter)
        #expect(!model.supportsToggleVoiceRecording)

        let mapped = RemoteVoiceFunctionMappingPolicy.applying(to: [])
        #expect(mapped == [RemoteVoiceFunctionMappingPolicy.remoteVoiceKey])
    }

    @Test func softwareFunctionModeRequiresCompleteNeutralization() {
        #expect(!BridgeAppModel.canStartBluetoothVoice(
            mode: .functionSoftware,
            isVoiceKeyNeutralized: false,
            isNeutralizationConfirmed: true
        ))
        #expect(BridgeAppModel.canStartBluetoothVoice(
            mode: .functionSoftware,
            isVoiceKeyNeutralized: true,
            isNeutralizationConfirmed: true
        ))
        #expect(!BridgeAppModel.canStartBluetoothVoice(
            mode: .functionSoftware,
            voiceFnTapModeEnabled: true,
            isVoiceKeyNeutralized: false,
            isNeutralizationConfirmed: true
        ))
        #expect(BridgeAppModel.canStartBluetoothVoice(
            mode: .functionSoftware,
            voiceFnTapModeEnabled: true,
            isVoiceKeyNeutralized: true,
            isNeutralizationConfirmed: true
        ))
        #expect(!BridgeAppModel.canStartBluetoothVoice(
            mode: .functionSoftware,
            isVoiceKeyNeutralized: true,
            isNeutralizationConfirmed: false
        ))
        #expect(BridgeAppModel.canStartBluetoothVoice(
            mode: .functionSoftware,
            isVoiceKeyNeutralized: true,
            isNeutralizationConfirmed: true
        ))
    }

    @Test func softwareFunctionStartRequiresConfirmedReadback() {
        let oldMapping = [
            HIDUsageMapping(
                source: RemoteVoiceFunctionMappingPolicy.remoteVoiceKey.source,
                destination: 0x0000_00FF_0000_0003
            )
        ]
        let box = MappingServiceBox(registryID: 1, mappings: oldMapping, appliesWrites: false)
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }) { [box.service] }

        // 写入返回成功但回读仍是旧的 F5→Fn：中和未确认，软件 Fn 不得启动。
        #expect(mapper.apply(neutralizeVoiceKey: true))
        #expect(mapper.isVoiceKeyNeutralized)
        #expect(mapper.voiceMappingReadbackMatched == false)
        #expect(!mapper.isVoiceKeyNeutralizationConfirmed)
        #expect(!BridgeAppModel.canStartBluetoothVoice(
            mode: .functionSoftware,
            isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized,
            isNeutralizationConfirmed: mapper.isVoiceKeyNeutralizationConfirmed
        ))

        box.appliesWrites = true
        #expect(mapper.apply(neutralizeVoiceKey: true))
        #expect(mapper.isVoiceKeyNeutralizationConfirmed)
        #expect(BridgeAppModel.canStartBluetoothVoice(
            mode: .functionSoftware,
            isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized,
            isNeutralizationConfirmed: mapper.isVoiceKeyNeutralizationConfirmed
        ))
    }

    @Test func softwareFnStartRewriteOnlyAppliesToTheNextPress() {
        let oldMapping = [
            HIDUsageMapping(
                source: RemoteVoiceFunctionMappingPolicy.remoteVoiceKey.source,
                destination: 0x0000_00FF_0000_0003
            )
        ]
        let box = MappingServiceBox(registryID: 1, mappings: oldMapping, appliesWrites: false)
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }) { [box.service] }

        // 切换模式：写入被接受，回读仍旧 → 选择保留，第一次按压不得启动软件 Fn。
        #expect(mapper.apply(neutralizeVoiceKey: true))
        #expect(!mapper.isVoiceKeyNeutralizationConfirmed)
        #expect(!BridgeAppModel.canStartBluetoothVoice(
            mode: .functionSoftware,
            isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized,
            isNeutralizationConfirmed: mapper.isVoiceKeyNeutralizationConfirmed
        ))

        // 第一次按下的 STREAM_START 重写成功，但只对第二次按压生效。
        box.appliesWrites = true
        #expect(mapper.apply(neutralizeVoiceKey: true))
        #expect(mapper.isVoiceKeyNeutralizationConfirmed)
        #expect(BridgeAppModel.canStartBluetoothVoice(
            mode: .functionSoftware,
            isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized,
            isNeutralizationConfirmed: mapper.isVoiceKeyNeutralizationConfirmed
        ))
    }

    @Test func serviceReplacementInvalidatesThePreviousConfirmation() {
        let first = MappingServiceBox(registryID: 1, mappings: [])
        var services = [first.service]
        var logs: [String] = []
        let mapper = RemoteVoiceFunctionMapper(
            diagnosticLogger: { logs.append($0) },
            canWrite: { true },
            serviceProvider: { services }
        )

        #expect(mapper.apply(neutralizeVoiceKey: true))
        #expect(mapper.isVoiceKeyNeutralizationConfirmed)

        // HID 服务重枚举：新服务仍是 F5→Fn，本次重写回读失败。
        let second = MappingServiceBox(
            registryID: 2,
            mappings: [
                HIDUsageMapping(
                    source: RemoteVoiceFunctionMappingPolicy.remoteVoiceKey.source,
                    destination: 0x0000_00FF_0000_0003
                )
            ],
            appliesWrites: false
        )
        services = [second.service]
        #expect(mapper.apply(neutralizeVoiceKey: true))
        #expect(!mapper.isVoiceKeyNeutralizationConfirmed)
        #expect(logs.contains {
            $0.contains("confirmation_invalidated reason=services_changed")
        })

        // 旧确认不能单独放行；当前复核也失败。
        #expect(!BridgeAppModel.softwareFnStartIsConfirmed(
            pressConfirmed: true,
            currentConfirmed: mapper.isVoiceKeyNeutralizationConfirmed,
            pressServiceRegistryIDs: [1],
            currentServiceRegistryIDs: mapper.currentServiceRegistryIDs
        ))
        #expect(!BridgeAppModel.softwareFnStartIsConfirmed(
            pressConfirmed: false,
            currentConfirmed: true,
            pressServiceRegistryIDs: [2],
            currentServiceRegistryIDs: mapper.currentServiceRegistryIDs
        ))
        #expect(BridgeAppModel.softwareFnStartIsConfirmed(
            pressConfirmed: true,
            currentConfirmed: true,
            pressServiceRegistryIDs: [2],
            currentServiceRegistryIDs: mapper.currentServiceRegistryIDs
        ))
    }

    @Test func serviceReplacementRejectsTheFirstPressEvenAfterASuccessfulRewrite() {
        let first = MappingServiceBox(registryID: 1, mappings: [])
        var services = [first.service]
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }) { services }

        #expect(mapper.apply(neutralizeVoiceKey: true))
        #expect(mapper.isVoiceKeyNeutralizationConfirmed)
        let pressConfirmed = mapper.isVoiceKeyNeutralizationConfirmed
        let pressRegistryIDs = mapper.confirmedServiceRegistryIDs

        // 新服务仍是 F5→Fn，但本次重写成功。
        let second = MappingServiceBox(
            registryID: 2,
            mappings: [
                HIDUsageMapping(
                    source: RemoteVoiceFunctionMappingPolicy.remoteVoiceKey.source,
                    destination: 0x0000_00FF_0000_0003
                )
            ],
            appliesWrites: true
        )
        services = [second.service]
        #expect(mapper.apply(neutralizeVoiceKey: true))
        #expect(mapper.isVoiceKeyNeutralizationConfirmed)
        #expect(mapper.confirmedServiceRegistryIDs == Set([2]))

        // 旧确认来自服务 1；即使服务 2 已重写成功，本次按压仍拒绝。
        #expect(!BridgeAppModel.softwareFnStartIsConfirmed(
            pressConfirmed: pressConfirmed,
            currentConfirmed: mapper.isVoiceKeyNeutralizationConfirmed,
            pressServiceRegistryIDs: pressRegistryIDs,
            currentServiceRegistryIDs: mapper.currentServiceRegistryIDs
        ))
        // 下一次按压使用服务 2 的确认。
        #expect(BridgeAppModel.softwareFnStartIsConfirmed(
            pressConfirmed: mapper.isVoiceKeyNeutralizationConfirmed,
            currentConfirmed: mapper.isVoiceKeyNeutralizationConfirmed,
            pressServiceRegistryIDs: mapper.confirmedServiceRegistryIDs,
            currentServiceRegistryIDs: mapper.currentServiceRegistryIDs
        ))
    }

    @Test func commandBluetoothStreamRequiresCompleteCurrentNeutralization() {
        let original = [HIDUsageMapping(source: 0x0000_0007_0000_0004, destination: 5)]
        let first = MappingServiceBox(registryID: 1, mappings: original)
        let second = MappingServiceBox(registryID: 2, mappings: original, acceptsWrites: false)
        var services: [RemoteVoiceMappingService] = []
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }) { services }

        #expect(!mapper.apply(neutralizeVoiceKey: true))
        #expect(!BridgeAppModel.canStartBluetoothVoice(
            mode: .leftCommand,
            isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized,
            isNeutralizationConfirmed: true
        ))
        #expect(BridgeAppModel.canStartBluetoothVoice(
            mode: .function,
            isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized,
            isNeutralizationConfirmed: true
        ))
        #expect(!BridgeAppModel.canStartBluetoothVoice(
            mode: .function,
            voiceFnTapModeEnabled: true,
            isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized,
            isNeutralizationConfirmed: true
        ))

        services = [first.service, second.service]
        #expect(!mapper.apply(neutralizeVoiceKey: true))
        #expect(!BridgeAppModel.canStartBluetoothVoice(
            mode: .rightCommand,
            isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized,
            isNeutralizationConfirmed: true
        ))

        second.acceptsWrites = true
        #expect(mapper.apply(neutralizeVoiceKey: true))
        #expect(BridgeAppModel.canStartBluetoothVoice(
            mode: .leftCommand,
            isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized,
            isNeutralizationConfirmed: true
        ))
        #expect(BridgeAppModel.canStartBluetoothVoice(
            mode: .rightCommand,
            isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized,
            isNeutralizationConfirmed: true
        ))
        #expect(BridgeAppModel.canStartBluetoothVoice(
            mode: .function,
            voiceFnTapModeEnabled: true,
            isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized,
            isNeutralizationConfirmed: true
        ))

        let newlyEnumeratedFailure = MappingServiceBox(
            registryID: 3,
            mappings: original,
            acceptsWrites: false
        )
        services.append(newlyEnumeratedFailure.service)
        #expect(!mapper.apply(neutralizeVoiceKey: true))
        #expect(!BridgeAppModel.canStartBluetoothVoice(
            mode: .rightCommand,
            isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized,
            isNeutralizationConfirmed: true
        ))
    }

    @Test func replacesOnlyTheRemoteF5Mapping() {
        let unrelated = HIDUsageMapping(
            source: 0x0000_0007_0000_0004,
            destination: 0x0000_0007_0000_0005
        )
        let stale = HIDUsageMapping(
            source: RemoteVoiceFunctionMappingPolicy.remoteVoiceKey.source,
            destination: 0x0000_0007_0000_00E1
        )

        #expect(
            RemoteVoiceFunctionMappingPolicy.applying(to: [unrelated, stale]) == [
                unrelated,
                RemoteVoiceFunctionMappingPolicy.remoteVoiceKey,
            ]
        )
    }

    @Test func isIdempotentAndRoundTripsItsProperty() {
        let mapping = RemoteVoiceFunctionMappingPolicy.remoteVoiceKey
        #expect(RemoteVoiceFunctionMappingPolicy.applying(to: [mapping]) == [mapping])
        #expect(HIDUsageMapping(property: mapping.property) == mapping)
    }

    @Test func suppressesRemotePowerAsHarmlessF20WithoutChangingOtherMappings() {
        let unrelated = HIDUsageMapping(
            source: 0x0000_0007_0000_0004,
            destination: 0x0000_0007_0000_0005
        )
        let stalePower = HIDUsageMapping(
            source: RemoteVoiceFunctionMappingPolicy.suppressedRemotePowerKey.source,
            destination: 0x0000_0007_0000_006E
        )

        #expect(RemoteVoiceFunctionMappingPolicy.suppressedRemotePowerKey == HIDUsageMapping(
            source: 0x0000_0007_0000_0066,
            destination: 0x0000_0007_0000_006F
        ))
        #expect(RemoteVoiceFunctionMappingPolicy.applying(
            to: [unrelated, stalePower],
            powerMapping: RemoteVoiceFunctionMappingPolicy.suppressedRemotePowerKey
        ) == [
            unrelated,
            RemoteVoiceFunctionMappingPolicy.remoteVoiceKey,
            RemoteVoiceFunctionMappingPolicy.suppressedRemotePowerKey,
        ])
    }

    @Test func restorePreservesUnrelatedChangesMadeWhileRunning() {
        let originalVoice = HIDUsageMapping(
            source: RemoteVoiceFunctionMappingPolicy.remoteVoiceKey.source,
            destination: 0x0000_0007_0000_00E1
        )
        let changedUnrelated = HIDUsageMapping(
            source: 0x0000_0007_0000_0004,
            destination: 0x0000_0007_0000_0006
        )
        let originalPower = HIDUsageMapping(
            source: RemoteVoiceFunctionMappingPolicy.suppressedRemotePowerKey.source,
            destination: 0x0000_0007_0000_006D
        )

        #expect(
            RemoteVoiceFunctionMappingPolicy.restoring(
                originalVoiceMapping: originalVoice,
                originalPowerMapping: originalPower,
                in: [
                    changedUnrelated,
                    RemoteVoiceFunctionMappingPolicy.remoteVoiceKey,
                    RemoteVoiceFunctionMappingPolicy.suppressedRemotePowerKey,
                ]
            ) == [changedUnrelated, originalVoice, originalPower]
        )
        #expect(
            RemoteVoiceFunctionMappingPolicy.restoring(
                originalVoiceMapping: nil,
                originalPowerMapping: nil,
                in: [
                    changedUnrelated,
                    RemoteVoiceFunctionMappingPolicy.remoteVoiceKey,
                    RemoteVoiceFunctionMappingPolicy.suppressedRemotePowerKey,
                ]
            ) == [changedUnrelated]
        )
    }

    @Test func neutralizationRequiresEveryTargetAndRollsBackPartialSuccess() {
        let original = [HIDUsageMapping(source: 0x0000_0007_0000_0004, destination: 5)]
        let first = MappingServiceBox(registryID: 1, mappings: original)
        let second = MappingServiceBox(registryID: 2, mappings: original, acceptsWrites: false)
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }) { [first.service, second.service] }

        #expect(!mapper.apply(neutralizeVoiceKey: true))
        #expect(!mapper.isVoiceKeyNeutralized)
        #expect(first.mappings == original)
        // voice-only write, merged write, then the rollback write
        #expect(first.writeCount == 3)
        // both writes are refused, so there is nothing to undo
        #expect(second.writeCount == 2)
    }

    /// 唤醒后服务上已经有普通键条目。整表含 TV 键（`0x35`，标点键），macOS 15 起可能被
    /// 系统整体丢弃，而属性回读仍然一致。单条语音表不含这类源键，所以总是先写它。
    @Test func writesTheVoiceEntryAloneBeforeTheMergedTable() {
        let tvKey = HIDUsageMapping(source: 0x0000_0007_0000_0035, destination: 0)
        let okKey = HIDUsageMapping(source: 0x0000_0007_0000_0028, destination: 0)
        let box = MappingServiceBox(registryID: 1, mappings: [tvKey, okKey])
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }) { [box.service] }

        #expect(mapper.apply())
        #expect(box.writes == [
            [RemoteVoiceFunctionMappingPolicy.remoteVoiceKey],
            [tvKey, okKey, RemoteVoiceFunctionMappingPolicy.remoteVoiceKey],
        ])
        #expect(box.mappings == box.writes.last)
    }

    @Test func neutralizationWritesTheNeutralVoiceEntryAloneFirst() {
        let tvKey = HIDUsageMapping(source: 0x0000_0007_0000_0035, destination: 0)
        let box = MappingServiceBox(registryID: 1, mappings: [tvKey])
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }) { [box.service] }

        #expect(mapper.apply(neutralizeVoiceKey: true))
        #expect(box.writes == [
            [RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey],
            [tvKey, RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey],
        ])
    }

    @Test func voiceOnlyWriteIsUndoneWhenTheMergedWriteFails() {
        let tvKey = HIDUsageMapping(source: 0x0000_0007_0000_0035, destination: 0)
        let original = [tvKey]
        var mappings = original
        // voice-only write, merged write, undo write
        var writeResults = [true, false, true]
        let service = RemoteVoiceMappingService(
            registryID: 1,
            readMappings: { mappings },
            setMappings: { value in
                guard let result = writeResults.first else { return false }
                writeResults.removeFirst()
                guard result else { return false }
                mappings = value
                return true
            }
        )
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }) { [service] }

        #expect(!mapper.apply())
        #expect(!mapper.isApplied)
        #expect(mappings == original)
        #expect(writeResults.isEmpty)
    }

    @Test func neutralizationFailsWhenThereIsNoCompleteTargetService() {
        let missingID = MappingServiceBox(registryID: nil, mappings: [])
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }) { [missingID.service] }

        #expect(!mapper.apply(neutralizeVoiceKey: true))
        #expect(mapper.hasMatchingServices)
        #expect(!mapper.isApplied)
        #expect(!mapper.isVoiceKeyNeutralized)
        #expect(missingID.writeCount == 0)
    }

    @Test func reportsWhenNoMatchingRemoteServiceIsPresent() {
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }) { [] }

        #expect(!mapper.apply(neutralizeVoiceKey: true))
        #expect(!mapper.hasMatchingServices)
        #expect(mapper.matchedServiceCount == 0)
        #expect(!mapper.isVoiceKeyNeutralized)
    }

    @Test func failedRollbackKeepsTheOriginalMappingForLaterRestore() {
        let original = [HIDUsageMapping(source: 0x0000_0007_0000_0004, destination: 5)]
        var firstMappings = original
        var firstWriteResults = [true, true, false, true]
        let first = RemoteVoiceMappingService(
            registryID: 1,
            readMappings: { firstMappings },
            setMappings: { mappings in
                guard !firstWriteResults.isEmpty else { return false }
                guard firstWriteResults.removeFirst() else { return false }
                firstMappings = mappings
                return true
            }
        )
        let second = MappingServiceBox(registryID: 2, mappings: original, acceptsWrites: false)
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }) { [first, second.service] }

        #expect(!mapper.apply(neutralizeVoiceKey: true))
        #expect(firstMappings == [
            original[0],
            RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey,
        ])

        mapper.restore()

        #expect(firstMappings == original)
    }

    @Test func partialPowerSuppressionOnlyAllowsFullyMappedDeviceLocations() {
        let first = MappingServiceBox(registryID: 1, locationID: 101, mappings: [])
        let duplicateFailure = MappingServiceBox(
            registryID: 2,
            locationID: 101,
            mappings: [],
            acceptsWrites: false
        )
        let safe = MappingServiceBox(registryID: 3, locationID: 202, mappings: [])
        let unknown = MappingServiceBox(registryID: 4, locationID: nil, mappings: [])
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }) {
            [first.service, duplicateFailure.service, safe.service, unknown.service]
        }

        #expect(mapper.apply(suppressPowerKey: true))
        #expect(mapper.isPowerKeySuppressed)
        #expect(mapper.powerSuppressedLocationIDs == Set([202]))
    }

    @Test func powerSuppressionWithoutADeviceLocationFailsClosed() {
        let unknown = MappingServiceBox(registryID: 1, locationID: nil, mappings: [])
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }) { [unknown.service] }

        #expect(mapper.apply(suppressPowerKey: true))
        #expect(!mapper.isPowerKeySuppressed)
        #expect(mapper.powerSuppressedLocationIDs == nil)
    }

    @Test func mappingServiceRetainsItsHIDClientOwnerForItsLifetime() {
        var owner: MappingServiceOwner? = MappingServiceOwner()
        let ownerReference = WeakMappingServiceOwnerReference(owner)
        var service: RemoteVoiceMappingService? = RemoteVoiceMappingService(
            registryID: 1,
            retainedOwner: owner,
            readMappings: { [] },
            setMappings: { _ in true }
        )

        owner = nil

        #expect(service?.registryID == 1)
        #expect(ownerReference.value != nil)

        service = nil

        #expect(ownerReference.value == nil)
    }

    @Test func verifyRequiresExactlyOneExpectedVoiceMapping() {
        let fn = RemoteVoiceFunctionMappingPolicy.remoteVoiceKey
        let neutral = RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey
        let service = MappingServiceBox(registryID: 1, mappings: [fn, neutral])
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }) { [service.service] }

        let expectedFirst = mapper.verify(expectedNeutralized: false)
        #expect(expectedFirst.serviceCount == 1)
        #expect(expectedFirst.verifiedCount == 0)
        #expect(!expectedFirst.isHealthy)

        service.mappings = [neutral, fn]
        let expectedSecond = mapper.verify(expectedNeutralized: false)
        #expect(expectedSecond.verifiedCount == 0)
        #expect(!expectedSecond.isHealthy)

        service.mappings = [fn]
        #expect(mapper.verify(expectedNeutralized: false).isHealthy)
        #expect(service.writeCount == 0)
    }

    @Test func unauthorizedMapperDoesNotWriteVoiceMappings() {
        var lines: [String] = []
        let service = MappingServiceBox(registryID: 1, mappings: [])
        let mapper = RemoteVoiceFunctionMapper(
            diagnosticLogger: { lines.append($0) },
            canWrite: { false },
            serviceProvider: { [service.service] }
        )

        #expect(!mapper.apply(neutralizeVoiceKey: true))
        #expect(service.writeCount == 0)
        #expect(mapper.mappingOperationID == 0)

        mapper.restore()
        #expect(service.writeCount == 0)
        #expect(lines.contains { $0.contains("result=skipped reason=write_not_authorized") })
    }
}

private final class MappingServiceOwner {}

private final class WeakMappingServiceOwnerReference {
    weak var value: MappingServiceOwner?

    init(_ value: MappingServiceOwner?) {
        self.value = value
    }
}

private final class MappingServiceBox {
    let registryID: UInt64?
    let locationID: UInt32?
    var mappings: [HIDUsageMapping]
    var acceptsWrites: Bool
    var appliesWrites: Bool
    var writeCount = 0
    var writes: [[HIDUsageMapping]] = []

    init(
        registryID: UInt64?,
        locationID: UInt32? = nil,
        mappings: [HIDUsageMapping],
        acceptsWrites: Bool = true,
        appliesWrites: Bool = true
    ) {
        self.registryID = registryID
        self.locationID = locationID
        self.mappings = mappings
        self.acceptsWrites = acceptsWrites
        self.appliesWrites = appliesWrites
    }

    lazy var service = RemoteVoiceMappingService(
        registryID: registryID,
        locationID: locationID,
        readMappings: { [unowned self] in mappings },
        setMappings: { [unowned self] mappings in
            writeCount += 1
            writes.append(mappings)
            guard acceptsWrites else { return false }
            if appliesWrites { self.mappings = mappings }
            return true
        }
    )
}
