#if SAYALL_CONTENT_TRANSFER
import AppKit
import Foundation
import SayAllMacRemoteCore
import Testing
@testable import RemoteMic

@Suite("Content transfer host")
struct ContentTransferHostTests {
    @Test func resumableSnapshotStaysPausedAndExposesResumption() {
        let expiresAt = Date(timeIntervalSince1970: 1_800_000_000)
        let resumption = PhoneContentTransferResumption(
            transferId: "transfer-1",
            direction: .sending,
            fraction: 0.42,
            itemCount: 3,
            expiresAt: expiresAt,
            canResume: true
        )
        let snapshot = PhoneContentTransferSnapshot(
            phase: .resumable,
            direction: .sending,
            fraction: 0.1,
            itemCount: 3,
            isTextOnly: false,
            failure: nil,
            isPhoneReady: true,
            resumption: resumption
        )

        #expect(!snapshot.canStartSending)
        #expect(!snapshot.isTransferActive)
        #expect(!snapshot.isCancellable)
        #expect(snapshot.resumption == resumption)
        #expect(resumption.fraction == 0.42)
    }

    @Test func resumablePresentationFollowsPhoneReadinessAndDirection() throws {
        let fixture = try makeLocalization(.simplifiedChinese)
        defer { fixture.cleanup() }
        let expiresAt = Date(timeIntervalSince1970: 1_800_000_000)
        let sending = resumableSnapshot(
            direction: .sending,
            fraction: 0.42,
            expiresAt: expiresAt,
            isPhoneReady: true
        )

        let ready = ContentTransferPresentation.make(
            snapshot: sending,
            isPhoneConnected: true,
            localization: fixture.localization
        )
        #expect(ready.title == "可继续传输")
        #expect(ready.detail.contains("传输已中断"))
        #expect(ready.detail.contains(try #require(ready.retention)))
        #expect(ready.fraction == 0.42)
        #expect(ready.isPaused)
        #expect(ready.isHUDVisible)
        #expect(ready.canResume)
        #expect(ready.canDiscard)
        #expect(!ready.canSend)
        #expect(!ready.canStop)
        #expect(ready.tone == .paused)

        let hudReady = ContentTransferPresentation.make(
            snapshot: sending,
            isPhoneConnected: true,
            localization: fixture.localization,
            surface: .hud
        )
        #expect(hudReady.title == "传输已中断")
        #expect(hudReady.detail.contains("可继续发送到 iPhone"))
        #expect(hudReady.canResume)

        let unready = ContentTransferPresentation.make(
            snapshot: resumableSnapshot(
                direction: .sending,
                fraction: 0.42,
                expiresAt: expiresAt,
                isPhoneReady: false
            ),
            isPhoneConnected: true,
            localization: fixture.localization
        )
        #expect(unready.title == "可继续传输")
        #expect(unready.detail == "在 iPhone 上打开无线麦 SayAll 后可继续")
        #expect(!unready.canResume)
        #expect(unready.canDiscard)

        let hudUnready = ContentTransferPresentation.make(
            snapshot: resumableSnapshot(
                direction: .sending,
                fraction: 0.42,
                expiresAt: expiresAt,
                isPhoneReady: false
            ),
            isPhoneConnected: true,
            localization: fixture.localization,
            surface: .hud
        )
        #expect(hudUnready.title == "传输已中断")
        #expect(hudUnready.detail == "在 iPhone 上打开无线麦 SayAll 后可继续")
        #expect(!hudUnready.canResume)

        let receiving = ContentTransferPresentation.make(
            snapshot: resumableSnapshot(
                direction: .receiving,
                fraction: 0.42,
                expiresAt: expiresAt,
                isPhoneReady: false
            ),
            isPhoneConnected: true,
            localization: fixture.localization
        )
        #expect(receiving.title == "接收已中断")
        #expect(receiving.detail.contains("等待 iPhone 继续发送"))
        #expect(!receiving.canResume)
        #expect(receiving.canDiscard)

        let hudReceiving = ContentTransferPresentation.make(
            snapshot: resumableSnapshot(
                direction: .receiving,
                fraction: 0.42,
                expiresAt: expiresAt,
                isPhoneReady: false
            ),
            isPhoneConnected: true,
            localization: fixture.localization,
            surface: .hud
        )
        #expect(hudReceiving.title == "接收已中断")
        #expect(hudReceiving.detail.contains("等待 iPhone 继续发送"))
        #expect(hudReceiving.canDiscard)
        #expect(!hudReceiving.canResume)

        let unavailable = ContentTransferPresentation.make(
            snapshot: .unavailable,
            isPhoneConnected: true,
            localization: fixture.localization
        )
        #expect(unavailable.title == "发送到 iPhone")
        #expect(unavailable.detail == "等待 iPhone 回到无线麦 SayAll")
        #expect(unavailable.sendTitle == "发送到 iPhone")
        #expect(unavailable.sendDetail == "等待 iPhone 回到无线麦 SayAll")
        #expect(!unavailable.isHUDVisible)

        let succeeded = ContentTransferPresentation.make(
            snapshot: PhoneContentTransferSnapshot(
                phase: .succeeded,
                direction: .sending,
                fraction: 1,
                itemCount: 1,
                isTextOnly: false,
                failure: nil,
                isPhoneReady: true
            ),
            isPhoneConnected: true,
            localization: fixture.localization
        )
        #expect(succeeded.title == "已发送到 iPhone")
        #expect(succeeded.sendTitle == "发送到 iPhone")
        #expect(succeeded.sendDetail == "文件、文件夹或剪贴板")

        let disconnected = ContentTransferPresentation.make(
            snapshot: .unavailable,
            isPhoneConnected: false,
            localization: fixture.localization
        )
        #expect(disconnected.sendTitle == "发送到 iPhone")
        #expect(disconnected.sendDetail == "请先连接 iPhone")
    }

    @Test func failureCopyKeepsDetailsBoundedAndHonorsResumeUnavailable() throws {
        let chinese = try makeLocalization(.simplifiedChinese)
        defer { chinese.cleanup() }
        let english = try makeLocalization(.english)
        defer { english.cleanup() }
        let failure = PhoneContentTransferFailure(
            reason: .storageFull,
            savedFileCount: 3,
            unsavedFileNames: ["IMG_1.HEIC", "项目资料.zip", "Photo-03.HEIC"]
        )

        let chineseSummary = ContentTransferFailureCopy.summary(
            failure,
            isTextOnly: false,
            localization: chinese.localization
        )
        #expect(chineseSummary.contains("原因：存储空间不足"))
        #expect(chineseSummary.contains("IMG_1.HEIC、项目资料.zip"))
        #expect(chineseSummary.contains("等 1 个"))
        #expect(!chineseSummary.contains("Photo-03.HEIC"))

        let englishSummary = ContentTransferFailureCopy.summary(
            failure,
            isTextOnly: false,
            localization: english.localization
        )
        #expect(englishSummary == "Reason: Not enough storage · Not saved: IMG_1.HEIC, 项目资料.zip and 1 more")
        #expect(
            ContentTransferFailureCopy.notificationBody(
                failure,
                isTextOnly: false,
                localization: chinese.localization
            ) == "原因：存储空间不足；已保存 3 个文件，3 个没有保存"
        )
        #expect(
            ContentTransferFailureCopy.notificationBody(
                failure,
                isTextOnly: true,
                localization: chinese.localization
            ) == "原因：存储空间不足\n文字没有复制"
        )

        let resumeUnavailable = ContentTransferPresentation.make(
            snapshot: PhoneContentTransferSnapshot(
                phase: .failed,
                direction: .sending,
                fraction: nil,
                itemCount: 3,
                isTextOnly: false,
                failure: PhoneContentTransferFailure(
                    reason: .resumeUnavailable,
                    savedFileCount: 1,
                    unsavedFileNames: ["a.txt"]
                ),
                isPhoneReady: true
            ),
            isPhoneConnected: true,
            localization: chinese.localization
        )
        #expect(resumeUnavailable.title == "发送失败")
        #expect(resumeUnavailable.detail == "无法继续此传输，请重新发送")
        #expect(!resumeUnavailable.isHUDVisible)
        #expect(resumeUnavailable.ringStyle == .failure)
        #expect(resumeUnavailable.canSend)

        let protocolFailures: [
            (PhoneContentTransferFailureReason, String, String)
        ] = [
            (.unauthorized, "设备未获授权，请重新连接", "Device is not authorized. Reconnect it."),
            (.stale, "传输已过期，请重新发送", "Transfer state expired. Send it again."),
            (.conflict, "文件冲突，无法保存", "File conflict. Could not save."),
        ]
        for (reason, chineseCopy, englishCopy) in protocolFailures {
            let failure = PhoneContentTransferFailure(
                reason: reason,
                savedFileCount: 0,
                unsavedFileNames: []
            )
            #expect(
                ContentTransferFailureCopy.reason(
                    failure,
                    localization: chinese.localization
                ) == chineseCopy
            )
            #expect(
                ContentTransferFailureCopy.reason(
                    failure,
                    localization: english.localization
                ) == englishCopy
            )
        }
    }

    @Test func notificationPolicyOnlyEmitsOneResumableNoticeAcrossReadinessChanges() throws {
        let fixture = try makeLocalization(.simplifiedChinese)
        defer { fixture.cleanup() }
        let expiresAt = Date(timeIntervalSince1970: 1_800_000_000)
        let readySnapshot = resumableSnapshot(
            direction: .sending,
            fraction: 0.42,
            expiresAt: expiresAt,
            isPhoneReady: true
        )
        let ready = try #require(
            ContentTransferNotificationController.payload(
                for: readySnapshot,
                isPhoneConnected: true,
                localization: fixture.localization
            )
        )
        #expect(ready.category == .resumableSendReady)
        #expect(ready.title == "传输已中断")
        #expect(!ready.hasSound)

        let waiting = try #require(
            ContentTransferNotificationController.payload(
                for: resumableSnapshot(
                    direction: .sending,
                    fraction: 0.42,
                    expiresAt: expiresAt,
                    isPhoneReady: false
                ),
                isPhoneConnected: true,
                localization: fixture.localization
            )
        )
        #expect(waiting.category == .resumableSendWaiting)
        #expect(waiting.signature == ready.signature)

        let receiving = try #require(
            ContentTransferNotificationController.payload(
                for: resumableSnapshot(
                    direction: .receiving,
                    fraction: 0.42,
                    expiresAt: expiresAt,
                    isPhoneReady: false
                ),
                isPhoneConnected: true,
                localization: fixture.localization
            )
        )
        #expect(receiving.category == .resumableReceive)

        #expect(
            ContentTransferNotificationController.payload(
                for: PhoneContentTransferSnapshot(
                    phase: .sending,
                    direction: .sending,
                    fraction: 0.5,
                    itemCount: 2,
                    isTextOnly: false,
                    failure: nil,
                    isPhoneReady: true
                ),
                isPhoneConnected: true,
                localization: fixture.localization
            ) == nil
        )
        #expect(
            ContentTransferNotificationController.payload(
                for: PhoneContentTransferSnapshot(
                    phase: .failed,
                    direction: .sending,
                    fraction: 0.5,
                    itemCount: 2,
                    isTextOnly: false,
                    failure: PhoneContentTransferFailure(
                        reason: .cancelled,
                        savedFileCount: 0,
                        unsavedFileNames: []
                    ),
                    isPhoneReady: true
                ),
                isPhoneConnected: true,
                localization: fixture.localization
            ) == nil
        )

        let succeeded = try #require(
            ContentTransferNotificationController.payload(
                for: PhoneContentTransferSnapshot(
                    phase: .succeeded,
                    direction: .sending,
                    fraction: 1,
                    itemCount: 2,
                    isTextOnly: false,
                    failure: nil,
                    isPhoneReady: true
                ),
                isPhoneConnected: true,
                localization: fixture.localization
            )
        )
        #expect(succeeded.category == .terminal)
        #expect(succeeded.hasSound)

        let receivedFiles = try #require(
            ContentTransferNotificationController.payload(
                for: PhoneContentTransferSnapshot(
                    phase: .succeeded,
                    direction: .receiving,
                    fraction: 1,
                    itemCount: 2,
                    isTextOnly: false,
                    failure: nil,
                    isPhoneReady: true
                ),
                isPhoneConnected: true,
                localization: fixture.localization
            )
        )
        #expect(receivedFiles.category == .receiveSuccess)
        #expect(receivedFiles.title == "接收完成")
        #expect(
            receivedFiles.body
                == "已校验并保存到「下载」中的「SayAll」文件夹。"
        )

        let failed = try #require(
            ContentTransferNotificationController.payload(
                for: PhoneContentTransferSnapshot(
                    phase: .failed,
                    direction: .sending,
                    fraction: 0.5,
                    itemCount: 2,
                    isTextOnly: false,
                    failure: PhoneContentTransferFailure(
                        reason: .storageFull,
                        savedFileCount: 1,
                        unsavedFileNames: ["a.txt"]
                    ),
                    isPhoneReady: true
                ),
                isPhoneConnected: true,
                localization: fixture.localization
            )
        )
        #expect(failed.category == .terminal)
        #expect(failed.hasSound)
    }

    @Test func deliveredResumableNotificationIsNotResentWhenPhoneBecomesReady() throws {
        let fixture = try makeLocalization(.simplifiedChinese)
        defer { fixture.cleanup() }
        let expiresAt = Date(timeIntervalSince1970: 1_800_000_000)
        let waiting = try #require(
            ContentTransferNotificationController.payload(
                for: resumableSnapshot(
                    direction: .sending,
                    fraction: 0.42,
                    expiresAt: expiresAt,
                    isPhoneReady: false
                ),
                isPhoneConnected: true,
                localization: fixture.localization
            )
        )
        let ready = try #require(
            ContentTransferNotificationController.payload(
                for: resumableSnapshot(
                    direction: .sending,
                    fraction: 0.42,
                    expiresAt: expiresAt,
                    isPhoneReady: true
                ),
                isPhoneConnected: true,
                localization: fixture.localization
            )
        )

        #expect(waiting.signature == ready.signature)
        #expect(waiting.category == .resumableSendWaiting)
        #expect(ready.category == .resumableSendReady)
        #expect(waiting != ready)
        #expect(waiting.deliveryFingerprint == ready.deliveryFingerprint)
        #expect(
            !ContentTransferNotificationController.shouldDeliver(
                incoming: ready,
                lastDelivered: waiting
            )
        )
        #expect(
            !ContentTransferNotificationController.shouldDeliver(
                incoming: waiting,
                lastDelivered: waiting
            )
        )
        #expect(
            !ContentTransferNotificationController.shouldDeliver(
                incoming: ready,
                lastDelivered: ready
            )
        )
        #expect(
            !ContentTransferNotificationController.shouldDeliver(
                incoming: waiting,
                lastDelivered: ready
            )
        )
    }

    @Test func terminalNotificationIsStableAcrossLocalizationChanges() throws {
        let chinese = try makeLocalization(.simplifiedChinese)
        defer { chinese.cleanup() }
        let english = try makeLocalization(.english)
        defer { english.cleanup() }
        let success = PhoneContentTransferSnapshot(
            phase: .succeeded,
            direction: .sending,
            fraction: 1,
            itemCount: 2,
            isTextOnly: false,
            failure: nil,
            isPhoneReady: true
        )
        let successChinese = try #require(
            ContentTransferNotificationController.payload(
                for: success,
                isPhoneConnected: true,
                localization: chinese.localization
            )
        )
        let successEnglish = try #require(
            ContentTransferNotificationController.payload(
                for: success,
                isPhoneConnected: true,
                localization: english.localization
            )
        )
        #expect(successChinese.title != successEnglish.title)
        #expect(successChinese.deliveryFingerprint == successEnglish.deliveryFingerprint)
        #expect(
            !ContentTransferNotificationController.shouldDeliver(
                incoming: successEnglish,
                lastDelivered: successChinese
            )
        )

        let failed = PhoneContentTransferSnapshot(
            phase: .failed,
            direction: .sending,
            fraction: 0.5,
            itemCount: 2,
            isTextOnly: false,
            failure: PhoneContentTransferFailure(
                reason: .storageFull,
                savedFileCount: 1,
                unsavedFileNames: ["a.txt"]
            ),
            isPhoneReady: true
        )
        let failureChinese = try #require(
            ContentTransferNotificationController.payload(
                for: failed,
                isPhoneConnected: true,
                localization: chinese.localization
            )
        )
        let failureEnglish = try #require(
            ContentTransferNotificationController.payload(
                for: failed,
                isPhoneConnected: true,
                localization: english.localization
            )
        )
        #expect(failureChinese.title != failureEnglish.title)
        #expect(failureChinese.deliveryFingerprint == failureEnglish.deliveryFingerprint)
        #expect(
            !ContentTransferNotificationController.shouldDeliver(
                incoming: failureEnglish,
                lastDelivered: failureChinese
            )
        )
        let differentFailure = try #require(
            ContentTransferNotificationController.payload(
                for: PhoneContentTransferSnapshot(
                    phase: .failed,
                    direction: .sending,
                    fraction: 0.5,
                    itemCount: 2,
                    isTextOnly: false,
                    failure: PhoneContentTransferFailure(
                        reason: .ioError,
                        savedFileCount: 1,
                        unsavedFileNames: ["a.txt"]
                    ),
                    isPhoneReady: true
                ),
                isPhoneConnected: true,
                localization: english.localization
            )
        )
        #expect(
            ContentTransferNotificationController.shouldDeliver(
                incoming: differentFailure,
                lastDelivered: failureEnglish
            )
        )
    }

    @Test func resumableNotificationIgnoresProgressOnlyChanges() throws {
        let fixture = try makeLocalization(.simplifiedChinese)
        defer { fixture.cleanup() }
        let expiresAt = Date(timeIntervalSince1970: 1_800_000_000)
        let first = try #require(
            ContentTransferNotificationController.payload(
                for: resumableSnapshot(
                    direction: .sending,
                    fraction: 0.42,
                    expiresAt: expiresAt,
                    isPhoneReady: false
                ),
                isPhoneConnected: true,
                localization: fixture.localization
            )
        )
        let progressed = try #require(
            ContentTransferNotificationController.payload(
                for: resumableSnapshot(
                    direction: .sending,
                    fraction: 0.5,
                    expiresAt: expiresAt,
                    isPhoneReady: false
                ),
                isPhoneConnected: true,
                localization: fixture.localization
            )
        )

        #expect(first.signature != progressed.signature)
        #expect(first.deliveryFingerprint == progressed.deliveryFingerprint)
        #expect(
            !ContentTransferNotificationController.shouldDeliver(
                incoming: progressed,
                lastDelivered: first
            )
        )
    }

    @Test func textNotificationCopyReflectsDirection() throws {
        let fixture = try makeLocalization(.simplifiedChinese)
        defer { fixture.cleanup() }

        let received = try #require(
            ContentTransferNotificationController.payload(
                for: PhoneContentTransferSnapshot(
                    phase: .succeeded,
                    direction: .receiving,
                    fraction: 1,
                    itemCount: 1,
                    isTextOnly: true,
                    failure: nil,
                    isPhoneReady: true
                ),
                isPhoneConnected: true,
                localization: fixture.localization
            )
        )
        #expect(received.title == "文字已复制到剪贴板")
        #expect(received.body == "来自 iPhone · 现在可直接粘贴")
        #expect(received.category == .terminal)

        let sent = try #require(
            ContentTransferNotificationController.payload(
                for: PhoneContentTransferSnapshot(
                    phase: .succeeded,
                    direction: .sending,
                    fraction: 1,
                    itemCount: 1,
                    isTextOnly: true,
                    failure: nil,
                    isPhoneReady: true
                ),
                isPhoneConnected: true,
                localization: fixture.localization
            )
        )
        #expect(sent.title == "已在 iPhone 上复制")
        #expect(sent.body == "现在可直接粘贴")
    }

    @Test func hudLayoutKeepsTopRightAndClampsToVisibleScreen() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 356, height: 132)

        #expect(
            ContentTransferHUDLayout.defaultFrame(
                visibleFrame: visible,
                size: size
            ) == CGRect(x: 1068, y: 752, width: 356, height: 132)
        )
        #expect(
            ContentTransferHUDLayout.defaultFrame(
                visibleFrame: CGRect(x: 0, y: 0, width: 320, height: 600),
                size: size
            ) == CGRect(x: 16, y: 452, width: 288, height: 132)
        )
        #expect(
            ContentTransferHUDLayout.clampedFrame(
                CGRect(x: -100, y: -100, width: 356, height: 132),
                visibleFrame: visible
            ) == CGRect(x: 16, y: 16, width: 356, height: 132)
        )
        #expect(
            ContentTransferHUDLayout.clampedFrame(
                CGRect(x: 2_000, y: 2_000, width: 356, height: 132),
                visibleFrame: visible
            ) == CGRect(x: 1068, y: 752, width: 356, height: 132)
        )
        #expect(
            ContentTransferHUDLayout.anchoredFrame(
                previousFrame: CGRect(x: 100, y: 200, width: 356, height: 132),
                newSize: CGSize(width: 356, height: 180)
            ) == CGRect(x: 100, y: 152, width: 356, height: 180)
        )

        let screens = [
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: 1440, y: 0, width: 1920, height: 1080),
        ]
        #expect(
            ContentTransferHUDLayout.screenIndex(
                for: CGRect(x: 1600, y: 200, width: 356, height: 132),
                screens: screens
            ) == 1
        )
        #expect(
            ContentTransferHUDLayout.mainScreenIndex(screenFrames: Array(screens.reversed()))
                == 1
        )
        #expect(
            ContentTransferHUDLayout.originDisplayID(
                statusItemDisplayID: 2,
                keyWindowDisplayID: 1,
                availableDisplayIDs: [1, 2]
            ) == 2
        )
        #expect(
            ContentTransferHUDLayout.originDisplayID(
                statusItemDisplayID: nil,
                keyWindowDisplayID: 1,
                availableDisplayIDs: [1, 2]
            ) == 1
        )
        #expect(
            ContentTransferHUDLayout.originDisplayID(
                statusItemDisplayID: 9,
                keyWindowDisplayID: 1,
                availableDisplayIDs: [1, 2]
            ) == 1
        )
        #expect(
            ContentTransferHUDLayout.originDisplayID(
                statusItemDisplayID: nil,
                keyWindowDisplayID: nil,
                availableDisplayIDs: [1, 2]
            ) == nil
        )
    }

    @Test func hudScreenMemoryPersistsAndClears() throws {
        let suiteName = "RemoteMicTests.ContentTransferHost.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { TestUserDefaults.cleanupForTesting(suiteName) }

        #expect(ContentTransferHUDScreenMemory.load(defaults: defaults) == nil)
        ContentTransferHUDScreenMemory.save(
            displayID: 42,
            origin: CGPoint(x: 120, y: -80),
            defaults: defaults
        )
        let loaded = try #require(
            ContentTransferHUDScreenMemory.load(defaults: defaults)
        )
        #expect(loaded.displayID == 42)
        #expect(loaded.origin == CGPoint(x: 120, y: -80))

        ContentTransferHUDScreenMemory.clear(defaults: defaults)
        #expect(ContentTransferHUDScreenMemory.load(defaults: defaults) == nil)
    }

    @Test func activeAndTerminalStatesDriveHUDAndSendGates() throws {
        let fixture = try makeLocalization(.english)
        defer { fixture.cleanup() }

        let active = ContentTransferPresentation.make(
            snapshot: PhoneContentTransferSnapshot(
                phase: .sending,
                direction: .sending,
                fraction: 0.5,
                itemCount: 2,
                isTextOnly: false,
                failure: nil,
                isPhoneReady: true
            ),
            isPhoneConnected: true,
            localization: fixture.localization
        )
        #expect(active.isHUDVisible)
        #expect(active.canStop)
        #expect(!active.canSend)
        #expect(active.fraction == 0.5)

        let offlineResumable = ContentTransferPresentation.make(
            snapshot: resumableSnapshot(
                direction: .sending,
                fraction: 0.5,
                expiresAt: Date(timeIntervalSince1970: 1_800_000_000),
                isPhoneReady: true
            ),
            isPhoneConnected: false,
            localization: fixture.localization
        )
        #expect(offlineResumable.isHUDVisible)
        #expect(!offlineResumable.canResume)
        #expect(offlineResumable.canDiscard)
        #expect(!offlineResumable.canSend)

        let completed = ContentTransferPresentation.make(
            snapshot: PhoneContentTransferSnapshot(
                phase: .succeeded,
                direction: .sending,
                fraction: 1,
                itemCount: 2,
                isTextOnly: false,
                failure: nil,
                isPhoneReady: true
            ),
            isPhoneConnected: true,
            localization: fixture.localization
        )
        #expect(!completed.isHUDVisible)
        #expect(completed.ringStyle == .success)
        #expect(!completed.canStop)
        #expect(completed.canSend)
        #expect(completed.tone == .success)
    }
}

private struct LocalizationFixture {
    let localization: LocalizationStore
    let defaults: TestUserDefaults
    let suiteName: String

    func cleanup() {
        defaults.removePersistentDomain(forName: suiteName)
    }
}

private func makeLocalization(_ language: AppLanguage) throws -> LocalizationFixture {
    let suiteName = "RemoteMicTests.ContentTransferHost.\(UUID().uuidString)"
    let defaults = try #require(TestUserDefaults(suiteName: suiteName))
    let settings = AppSettings(defaults: defaults)
    settings.applicationLanguage = language
    let localization = LocalizationStore(
        settings: settings,
        resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
    )
    return LocalizationFixture(
        localization: localization,
        defaults: defaults,
        suiteName: suiteName
    )
}

private func resumableSnapshot(
    direction: PhoneContentTransferDirection,
    fraction: Double,
    expiresAt: Date,
    isPhoneReady: Bool
) -> PhoneContentTransferSnapshot {
    PhoneContentTransferSnapshot(
        phase: .resumable,
        direction: direction,
        fraction: fraction,
        itemCount: 3,
        isTextOnly: false,
        failure: nil,
        isPhoneReady: isPhoneReady,
        resumption: PhoneContentTransferResumption(
            transferId: "transfer-1",
            direction: direction,
            fraction: fraction,
            itemCount: 3,
            expiresAt: expiresAt,
            canResume: direction == .sending
        )
    )
}
#endif
