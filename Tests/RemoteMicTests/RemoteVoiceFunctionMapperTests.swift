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

    @Test func commandBluetoothStreamRequiresCompleteCurrentNeutralization() {
        let original = [HIDUsageMapping(source: 0x0000_0007_0000_0004, destination: 5)]
        let first = MappingServiceBox(registryID: 1, mappings: original)
        let second = MappingServiceBox(registryID: 2, mappings: original, acceptsWrites: false)
        var services: [RemoteVoiceMappingService] = []
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }) { services }

        #expect(!mapper.apply(neutralizeVoiceKey: true))
        #expect(BridgeAppModel.bluetoothVoiceStartFailure(
            mode: .leftCommand,
            accessibilityGranted: true, isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized
        ) == .notNeutralized)
        #expect(BridgeAppModel.bluetoothVoiceStartFailure(
            mode: .function,
            accessibilityGranted: true, isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized
        ) == nil)
        #expect(BridgeAppModel.bluetoothVoiceStartFailure(
            mode: .function,
            voiceFnTapModeEnabled: true,
            accessibilityGranted: true, isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized
        ) == .notNeutralized)

        services = [first.service, second.service]
        #expect(!mapper.apply(neutralizeVoiceKey: true))
        #expect(BridgeAppModel.bluetoothVoiceStartFailure(
            mode: .rightCommand,
            accessibilityGranted: true, isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized
        ) == .notNeutralized)

        second.acceptsWrites = true
        #expect(mapper.apply(neutralizeVoiceKey: true))
        #expect(BridgeAppModel.bluetoothVoiceStartFailure(
            mode: .leftCommand,
            accessibilityGranted: true, isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized
        ) == nil)
        #expect(BridgeAppModel.bluetoothVoiceStartFailure(
            mode: .rightCommand,
            accessibilityGranted: true, isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized
        ) == nil)
        #expect(BridgeAppModel.bluetoothVoiceStartFailure(
            mode: .function,
            voiceFnTapModeEnabled: true,
            accessibilityGranted: true, isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized
        ) == nil)

        let newlyEnumeratedFailure = MappingServiceBox(
            registryID: 3,
            mappings: original,
            acceptsWrites: false
        )
        services.append(newlyEnumeratedFailure.service)
        #expect(!mapper.apply(neutralizeVoiceKey: true))
        #expect(BridgeAppModel.bluetoothVoiceStartFailure(
            mode: .rightCommand,
            accessibilityGranted: true, isVoiceKeyNeutralized: mapper.isVoiceKeyNeutralized
        ) == .notNeutralized)
    }

    @Test(arguments: [XiaomiFnRoute.native, .software])
    func releasedQueuedPressPreservesItsTriggerAndBothEndsOfPCM(_ route: XiaomiFnRoute) throws {
        let box = MappingServiceBox(registryID: 81, mappings: RemoteNativeKeyMapper.kernelMappings)
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }, serviceProvider: { [box.service] })
        #expect(mapper.apply(neutralizeVoiceKey: route == .software, preservePowerKeyMapping: true))
        let captured = XiaomiFnRoute.atPress(
            automatic: true,
            current: route == .native ? "target" : "other",
            target: "target",
            neutralized: mapper.isVoiceKeyNeutralized,
            nativeVerified: mapper.verify(expectedNeutralized: false).isHealthy
        )
        var queue = BluetoothVoiceStartupQueue()
        let diagnostic = ATVVAudioDiagnostics(operationID: 5)
        let began = queue.begin(diagnostic, fnRoute: captured)
        let prefix = queue.append([11, 22], to: diagnostic)
        let tail = queue.append([33, 44], to: diagnostic)
        let stopped = queue.stop(diagnostic, reason: .remoteRelease)
        #expect(began && stopped && prefix == true && tail == true)
        let queued = queue.takeFirst()
        let entry = try #require(queued)
        #expect(entry.fnRoute == route)
        #expect(!XiaomiFnRoute.forceSoftwareOnReplay(
            route: entry.fnRoute, released: entry.stopReason != nil, tap: false
        ))
        var latch = VoiceFunctionKeyLatch()
        var edges = [VoiceFunctionKeyTransition]()
        func deliver(_ down: Bool, _ selected: XiaomiFnRoute?) {
            guard XiaomiFnRoute.needsSoftwareHold(route: selected, streaming: down, latch: latch),
                  let edge = latch.transition(streaming: down, owner: .bluetooth) else { return }
            edges.append(edge)
        }
        deliver(true, entry.fnRoute)
        deliver(true, entry.fnRoute)
        var gate = VoiceStartAudioGate()
        gate.begin(source: .xiaomiBluetooth, deviceUID: "test", now: 0)
        let buffered = gate.append(entry.samples, now: 0.01)
        let flushed = gate.flushForStop(reason: .stopped, now: 0.03)
        let duplicate = gate.flushForStop(reason: .stopped, now: 0.04)
        #expect(buffered == .buffered)
        #expect(flushed?.samples == [11, 22, 33, 44])
        #expect(duplicate == nil)
        deliver(false, nil) // disconnect or completed drain
        deliver(false, nil)
        #expect(!latch.isHeld)
        #expect(edges == (route == .native ? [] : [.press, .release]))
    }

    @Test func unverifiedNativeMappingIsRejectedAtPress() {
        let box = MappingServiceBox(registryID: 91, mappings: [], acceptsWrites: false)
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }, serviceProvider: { [box.service] })
        #expect(!mapper.apply(neutralizeVoiceKey: false))
        #expect(!mapper.isVoiceKeyNeutralized)
        #expect(!mapper.verify(expectedNeutralized: false).isHealthy)
        #expect(XiaomiFnRoute.atPress(
            automatic: true,
            current: "target",
            target: "target",
            neutralized: mapper.isVoiceKeyNeutralized,
            nativeVerified: mapper.verify(expectedNeutralized: false).isHealthy
        ) == .unconfirmed)
    }

    @Test func failedNativeToSoftwareSwitchRejectsPressUntilRepaired() {
        let box = MappingServiceBox(registryID: 92, mappings: RemoteNativeKeyMapper.kernelMappings)
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }, serviceProvider: { [box.service] })
        #expect(mapper.apply(neutralizeVoiceKey: false, preservePowerKeyMapping: true))
        box.acceptsWrites = false
        var route = XiaomiFnRoute.native
        let changed = route.reconcile(
            current: "other", target: "target", busy: false, install: mapper.switchFnRoute
        )
        #expect(!changed)
        #expect(route == .native)
        #expect(XiaomiFnRoute.atPress(
            automatic: true,
            current: "other",
            target: "target",
            neutralized: mapper.isVoiceKeyNeutralized,
            nativeVerified: mapper.verify(expectedNeutralized: false).isHealthy
        ) == .unconfirmed)
    }

    @Test func switchRouteWritesVoiceEntryAloneBeforeMergedTable() {
        let tvKey = HIDUsageMapping(source: 0x0000_0007_0000_0035, destination: 0)
        let neutral = RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey
        let box = MappingServiceBox(registryID: 93, mappings: [tvKey, neutral])
        var lines = [String]()
        let mapper = RemoteVoiceFunctionMapper(
            diagnosticLogger: { lines.append($0) },
            canWrite: { true },
            serviceProvider: { [box.service] }
        )
        #expect(mapper.apply(neutralizeVoiceKey: true, preservePowerKeyMapping: true))
        box.writes.removeAll()
        #expect(mapper.switchFnRoute(.native))
        #expect(box.writes == [
            [RemoteVoiceFunctionMappingPolicy.remoteVoiceKey],
            [tvKey, RemoteVoiceFunctionMappingPolicy.remoteVoiceKey],
        ])
        #expect(lines.contains {
            $0.contains("phase=completed") &&
                $0.contains("result=route_verified") &&
                $0.contains("route=native") &&
                $0.contains("services=1") &&
                $0.contains("services_written=1") &&
                $0.contains("table_writes=2") &&
                $0.contains("native_delivery=unknown")
        })
    }

    @Test func switchRouteRestoresVoiceOnlyWriteWhenMergedWriteFails() {
        let tvKey = HIDUsageMapping(source: 0x0000_0007_0000_0035, destination: 0)
        let neutral = RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey
        var mappings = [tvKey, neutral]
        var rejectNextMergedWrite = false
        var writes = [[HIDUsageMapping]]()
        let service = RemoteVoiceMappingService(
            registryID: 94,
            readMappings: { mappings },
            setMappings: { value in
                writes.append(value)
                if rejectNextMergedWrite, value.count > 1 {
                    rejectNextMergedWrite = false
                    return false
                }
                mappings = value
                return true
            }
        )
        var lines = [String]()
        let mapper = RemoteVoiceFunctionMapper(
            diagnosticLogger: { lines.append($0) },
            canWrite: { true },
            serviceProvider: { [service] }
        )
        #expect(mapper.apply(neutralizeVoiceKey: true, preservePowerKeyMapping: true))
        writes.removeAll()
        rejectNextMergedWrite = true
        #expect(!mapper.switchFnRoute(.native))
        #expect(mappings == [tvKey, neutral])
        #expect(mapper.verify(expectedNeutralized: true).isHealthy)
        #expect(writes == [
            [RemoteVoiceFunctionMappingPolicy.remoteVoiceKey],
            [tvKey, RemoteVoiceFunctionMappingPolicy.remoteVoiceKey],
            [tvKey, neutral],
        ])
        #expect(lines.contains {
            $0.contains("phase=rollback") &&
                $0.contains("result=restored") &&
                $0.contains("reason=route_write") &&
                $0.contains("route=native") &&
                $0.contains("stage=merged_write") &&
                $0.contains("services=1") &&
                $0.contains("written=0") &&
                $0.contains("table_writes=1") &&
                $0.contains("voice_only_accepted=true") &&
                $0.contains("merged_accepted=false") &&
                $0.contains("readback_matched=false") &&
                $0.contains("restored=1/1")
        })
    }

    @Test func switchRouteGuardFailuresLogStableReasons() {
        var lines = [String]()
        var authorized = false
        var services = [RemoteVoiceMappingService]()
        let mapper = RemoteVoiceFunctionMapper(
            diagnosticLogger: { lines.append($0) },
            canWrite: { authorized },
            serviceProvider: { services }
        )

        #expect(!mapper.switchFnRoute(.native))
        #expect(lines.contains {
            $0.contains("phase=switch result=skipped reason=write_not_authorized") &&
                $0.contains("route=native") &&
                $0.contains("operation_id=0")
        })

        authorized = true
        #expect(!mapper.switchFnRoute(.native))
        #expect(lines.contains {
            $0.contains("phase=switch result=failed reason=not_applied") &&
                $0.contains("route=native")
        })

        let box = MappingServiceBox(registryID: 95, mappings: RemoteNativeKeyMapper.kernelMappings)
        services = [box.service]
        #expect(mapper.apply(neutralizeVoiceKey: true, preservePowerKeyMapping: true))
        services = []
        #expect(!mapper.switchFnRoute(.native))
        #expect(lines.contains {
            $0.contains("phase=switch result=failed reason=no_service") &&
                $0.contains("services=0")
        })

        services = [box.service]
        box.mappings = []
        #expect(!mapper.switchFnRoute(.native))
        #expect(lines.contains {
            $0.contains("phase=switch result=failed reason=service_state_unconfirmed") &&
                $0.contains("services=1") &&
                $0.contains("missing_original=0") &&
                $0.contains("invalid_voice_entries=1")
        })
    }

    @Test func externalReplacementDuringPressDoesNotRepairLiveMapping() {
        let box = MappingServiceBox(registryID: 82, mappings: [])
        var authorized = true
        let mapper = RemoteVoiceFunctionMapper(canWrite: { authorized }, serviceProvider: { [box.service] })
        #expect(mapper.apply(neutralizeVoiceKey: true))
        let writes = box.writeCount
        box.mappings = [RemoteVoiceFunctionMappingPolicy.remoteVoiceKey]
        #expect(!mapper.ensureNeutralizedMapping(allowRepair: false))
        authorized = false
        #expect(!mapper.switchFnRoute(.software))
        #expect(box.writeCount == writes)
        #expect(box.mappings == [RemoteVoiceFunctionMappingPolicy.remoteVoiceKey])
    }

    @Test func sourceChangesNeverDropOrdinaryMappingsEvenDuringWrites() {
        let ordinary = RemoteNativeKeyMapper.kernelMappings
        let box = MappingServiceBox(registryID: 21, mappings: ordinary)
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }, serviceProvider: { [box.service] })
        #expect(mapper.apply(neutralizeVoiceKey: true, preservePowerKeyMapping: true))
        box.writes.removeAll()
        let nativeVoice = RemoteVoiceFunctionMappingPolicy.remoteVoiceKey
        let neutralVoice = RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey
        var expectedWrites = [[HIDUsageMapping]]()
        for _ in 0..<3 {
            #expect(mapper.switchFnRoute(.native))
            expectedWrites.append([nativeVoice])
            expectedWrites.append(ordinary + [nativeVoice])
            #expect(!mapper.isVoiceKeyNeutralized)
            #expect(mapper.switchFnRoute(.software))
            expectedWrites.append([neutralVoice])
            expectedWrites.append(ordinary + [neutralVoice])
            #expect(mapper.isVoiceKeyNeutralized)
        }
        #expect(box.writes == expectedWrites)
        mapper.restore()
        #expect(box.mappings == ordinary)
    }

    @Test func rejectedSwitchRestoresPreviousRouteOnAllServices() {
        let a = MappingServiceBox(registryID: 31, mappings: [])
        let b = MappingServiceBox(registryID: 32, mappings: [])
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }, serviceProvider: { [a.service, b.service] })
        #expect(mapper.apply(neutralizeVoiceKey: true, preservePowerKeyMapping: true))
        b.acceptsWrites = false
        #expect(!mapper.switchFnRoute(.native))
        #expect(mapper.isVoiceKeyNeutralized)
        #expect(mapper.verify(expectedNeutralized: true).isHealthy)
        b.acceptsWrites = true
        #expect(mapper.switchFnRoute(.native))
        #expect(mapper.verify(expectedNeutralized: false).isHealthy)
    }

    @Test func rejectedMergedSwitchRestoresEveryService() {
        let tvKey = HIDUsageMapping(source: 0x0000_0007_0000_0035, destination: 0)
        let a = MappingServiceBox(registryID: 35, mappings: [tvKey])
        let b = MappingServiceBox(registryID: 36, mappings: [tvKey])
        let mapper = RemoteVoiceFunctionMapper(canWrite: { true }, serviceProvider: { [a.service, b.service] })
        #expect(mapper.apply(neutralizeVoiceKey: true, preservePowerKeyMapping: true))
        b.rejectNextMergedWrite = true
        #expect(!mapper.switchFnRoute(.native))
        #expect(mapper.isVoiceKeyNeutralized)
        #expect(mapper.verify(expectedNeutralized: true).isHealthy)
        #expect(mapper.switchFnRoute(.native))
        #expect(mapper.verify(expectedNeutralized: false).isHealthy)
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

    @Test func ensureNeutralizedMappingReusesHealthyReadbackWithoutWriting() {
        var lines: [String] = []
        let unrelated = HIDUsageMapping(source: 0x0000_0007_0000_0004, destination: 5)
        let service = MappingServiceBox(
            registryID: 1,
            mappings: [unrelated, RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey]
        )
        let mapper = RemoteVoiceFunctionMapper(
            diagnosticLogger: { lines.append($0) },
            canWrite: { true },
            serviceProvider: { [service.service] }
        )

        #expect(mapper.ensureNeutralizedMapping())
        #expect(service.writeCount == 0)
        #expect(mapper.isApplied)
        #expect(mapper.isVoiceKeyNeutralized)
        #expect(mapper.matchedServiceCount == 1)
        #expect(mapper.voiceMappingReadbackMatched == true)
        #expect(lines.contains { $0.contains("result=verified_no_write") && $0.contains("writes=0") })
    }

    @Test func ensureNeutralizedMappingReusesHealthyReadbackWithoutWriteAuthorization() {
        var lines: [String] = []
        let service = MappingServiceBox(
            registryID: 1,
            mappings: [RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey]
        )
        let mapper = RemoteVoiceFunctionMapper(
            diagnosticLogger: { lines.append($0) },
            canWrite: { false },
            serviceProvider: { [service.service] }
        )

        #expect(mapper.ensureNeutralizedMapping())
        #expect(service.writeCount == 0)
        #expect(mapper.isVoiceKeyNeutralized)
        #expect(lines.contains { $0.contains("result=verified_no_write") })
    }

    @Test func ensureNeutralizedMappingFallsBackToWritesOnMismatch() {
        var lines: [String] = []
        let original = [HIDUsageMapping(source: 0x0000_0007_0000_0004, destination: 5)]
        let healthy = MappingServiceBox(
            registryID: 1,
            mappings: original + [RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey]
        )
        let stale = MappingServiceBox(
            registryID: 2,
            mappings: original + [RemoteVoiceFunctionMappingPolicy.remoteVoiceKey]
        )
        let mapper = RemoteVoiceFunctionMapper(
            diagnosticLogger: { lines.append($0) },
            canWrite: { true },
            serviceProvider: { [healthy.service, stale.service] }
        )

        #expect(mapper.ensureNeutralizedMapping())
        #expect(healthy.writeCount > 0)
        #expect(stale.writeCount > 0)
        #expect(mapper.isVoiceKeyNeutralized)
        #expect(healthy.mappings.contains(RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey))
        #expect(stale.mappings.contains(RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey))
        #expect(lines.contains {
            $0.contains("phase=verify result=mismatch reason=readback_mismatch") &&
                $0.contains("writes=fallback")
        })
    }

    @Test func ensureNeutralizedMappingFailsCleanlyWhenFallbackWritesAreRejected() {
        var lines: [String] = []
        let original = [RemoteVoiceFunctionMappingPolicy.remoteVoiceKey]
        let service = MappingServiceBox(
            registryID: 1,
            mappings: original,
            acceptsWrites: false
        )
        let mapper = RemoteVoiceFunctionMapper(
            diagnosticLogger: { lines.append($0) },
            canWrite: { true },
            serviceProvider: { [service.service] }
        )

        #expect(!mapper.ensureNeutralizedMapping())
        #expect(!mapper.isApplied)
        #expect(!mapper.isVoiceKeyNeutralized)
        #expect(service.mappings == original)
        #expect(lines.contains { $0.contains("writes=fallback") })
    }

    @Test func ensureNeutralizedMappingThenRestoreResetsStateWithoutWrites() {
        let service = MappingServiceBox(
            registryID: 1,
            mappings: [RemoteVoiceFunctionMappingPolicy.neutralRemoteVoiceKey]
        )
        let mapper = RemoteVoiceFunctionMapper(
            diagnosticLogger: { _ in },
            canWrite: { true },
            serviceProvider: { [service.service] }
        )

        #expect(mapper.ensureNeutralizedMapping())
        #expect(mapper.isVoiceKeyNeutralized)
        mapper.restore()
        #expect(service.writeCount == 0)
        #expect(!mapper.isApplied)
        #expect(!mapper.isVoiceKeyNeutralized)
    }

    @Test func ensureNeutralizedMappingFailsWhenNoServiceExists() {
        let mapper = RemoteVoiceFunctionMapper(
            diagnosticLogger: { _ in },
            canWrite: { true },
            serviceProvider: { [] }
        )

        #expect(!mapper.ensureNeutralizedMapping())
        #expect(!mapper.isApplied)
        #expect(!mapper.isVoiceKeyNeutralized)
        #expect(mapper.matchedServiceCount == 0)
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
    var rejectNextMergedWrite = false
    var writeCount = 0
    var writes: [[HIDUsageMapping]] = []

    init(
        registryID: UInt64?,
        locationID: UInt32? = nil,
        mappings: [HIDUsageMapping],
        acceptsWrites: Bool = true
    ) {
        self.registryID = registryID
        self.locationID = locationID
        self.mappings = mappings
        self.acceptsWrites = acceptsWrites
    }

    lazy var service = RemoteVoiceMappingService(
        registryID: registryID,
        locationID: locationID,
        readMappings: { [unowned self] in mappings },
        setMappings: { [unowned self] mappings in
            writeCount += 1
            writes.append(mappings)
            guard acceptsWrites else { return false }
            if rejectNextMergedWrite, mappings.count > 1 {
                rejectNextMergedWrite = false
                return false
            }
            self.mappings = mappings
            return true
        }
    )
}
