import Foundation
import IOKit.hid

private func hidDeviceMatched(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice
) {
    guard let context else { return }
    let session = Unmanaged<HIDReportSession>.fromOpaque(context).takeUnretainedValue()
    session.deviceDidMatch(result: result, device: device)
}

private func hidDeviceRemoved(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice
) {
    guard let context else { return }
    let session = Unmanaged<HIDReportSession>.fromOpaque(context).takeUnretainedValue()
    session.deviceDidRemove(device: device)
}

private func processHIDReportCallback(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    reportID: UInt32,
    report: UnsafeMutablePointer<UInt8>,
    reportLength: CFIndex,
    timeStamp: UInt64,
    path: HIDReportCallbackPath
) {
    guard let context else { return }
    let session: HIDReportSession
    if path == .device {
        session = Unmanaged<DeviceRegistration>.fromOpaque(context).takeUnretainedValue().session
    } else {
        session = Unmanaged<HIDReportSession>.fromOpaque(context).takeUnretainedValue()
    }
    guard result == kIOReturnSuccess else {
        session.reportCallbackRejected(
            reason: "io_error",
            result: result,
            reportLength: reportLength,
            path: path
        )
        return
    }
    guard let sender else {
        session.reportCallbackRejected(
            reason: "missing_sender",
            result: result,
            reportLength: reportLength,
            path: path
        )
        return
    }
    guard reportLength > 0 else {
        session.reportCallbackRejected(
            reason: "empty_report",
            result: result,
            reportLength: reportLength,
            path: path
        )
        return
    }
    let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
    let data = Data(bytes: report, count: reportLength)
    session.handleReport(
        from: device,
        reportID: reportID,
        data: data,
        timestampNanoseconds: HIDReportClock.uptimeNanoseconds(fromMachTime: timeStamp),
        path: path
    )
}

private func hidInputReportWithTimeStamp(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    type: IOHIDReportType,
    reportID: UInt32,
    report: UnsafeMutablePointer<UInt8>,
    reportLength: CFIndex,
    timeStamp: UInt64
) {
    processHIDReportCallback(
        context: context,
        result: result,
        sender: sender,
        reportID: reportID,
        report: report,
        reportLength: reportLength,
        timeStamp: timeStamp,
        path: .manager
    )
}

private func hidDeviceInputReportWithTimeStamp(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    type: IOHIDReportType,
    reportID: UInt32,
    report: UnsafeMutablePointer<UInt8>,
    reportLength: CFIndex,
    timeStamp: UInt64
) {
    processHIDReportCallback(
        context: context,
        result: result,
        sender: sender,
        reportID: reportID,
        report: report,
        reportLength: reportLength,
        timeStamp: timeStamp,
        path: .device
    )
}

/// IOKit 按 context 区分回调。设备注册不能复用 manager 的 context，
/// 否则重挂设备时会注销同一设备的 manager 报告。
private final class DeviceRegistration {
    unowned let session: HIDReportSession
    let buffer: UnsafeMutablePointer<UInt8>
    let length: Int

    init(session: HIDReportSession, device: IOHIDDevice) {
        self.session = session
        let maxLength = (IOHIDDeviceGetProperty(
            device, kIOHIDMaxInputReportSizeKey as CFString
        ) as? NSNumber)?.intValue ?? 4_096
        length = max(64, maxLength)
        buffer = .allocate(capacity: length)
    }

    func register(on device: IOHIDDevice, loop: CFRunLoop) {
        IOHIDDeviceRegisterInputReportWithTimeStampCallback(
            device, buffer, length, hidDeviceInputReportWithTimeStamp, Unmanaged.passUnretained(self).toOpaque()
        )
        IOHIDDeviceScheduleWithRunLoop(device, loop, CFRunLoopMode.commonModes.rawValue)
    }

    func unregister(from device: IOHIDDevice) {
        IOHIDDeviceRegisterInputReportWithTimeStampCallback(
            device, buffer, length, nil, Unmanaged.passUnretained(self).toOpaque()
        )
    }

    deinit { buffer.deallocate() }
}

/// 一个监听周期。回调上下文和所有 IOKit 引用由报告线程使用，主线程只消费值事件。
/// 同一轮重建把旧会话的关闭排在新会话的打开之前，避免新旧 manager 同时抢占设备。
final class HIDReportSession {
    struct Device {
        let id: UInt
        let locationID: UInt32?
        let fingerprint: String?
    }

    enum Event {
        case opened(IOReturn)
        case matched(IOReturn, Device)
        case removed(UInt)
        case report(Device, UInt32, Data, UInt64, HIDReportCallbackPath)
    }

    enum Access {
        case probe
        case activate(allowManagerFallback: Bool)
    }

    enum OpenResult {
        case gone
        case probed(IOReturn)
        case promoted
        case activated(seize: IOReturn, monitor: IOReturn?)
    }

    // 主线程分配。关闭任务强持有会话，最后一个关闭任务结束后才能退出报告线程。
    private static weak var sharedWorker: HIDReportRunLoop?
    private let worker: HIDReportRunLoop
    private let loop: CFRunLoop
    private let operationID = UInt64.random(in: 1 ... UInt64.max)
    private let diagnosticLogger: (String) -> Void
    private let eventSuppressor: KeyboardEventSuppressor
    private let directionalNativeFallback: Bool
    let prearmSession = HIDPrearmSession<HIDRemoteMonitor.PrearmRouting>()
    let events: AsyncStream<Event>
    private let output: AsyncStream<Event>.Continuation

    // 下面的可变状态仅在 loop 上访问。设备编号在同一会话中不复用。
    private var manager: IOHIDManager?
    private var nextID: UInt = 0
    private var devices: [UInt: IOHIDDevice] = [:]
    private var probed = Set<UInt>()
    private var active: UInt?
    private var registrations: [UInt: DeviceRegistration] = [:]
    private var reportDeduplicationCache = HIDReportDeduplicationCache()
    private var pathHealth = HIDReportPathHealth()
    private var usesDeviceReportCallback: Bool {
        if #available(macOS 27, *) { return true }
        return false
    }

    init(
        eventSuppressor: KeyboardEventSuppressor,
        directionalNativeFallback: Bool,
        diagnosticLogger: @escaping (String) -> Void
    ) {
        dispatchPrecondition(condition: .onQueue(.main))
        let worker = Self.sharedWorker ?? HIDReportRunLoop()
        Self.sharedWorker = worker
        self.worker = worker
        loop = worker.start() ?? RunLoop.main.getCFRunLoop()
        self.eventSuppressor = eventSuppressor
        self.directionalNativeFallback = directionalNativeFallback
        self.diagnosticLogger = diagnosticLogger
        (events, output) = AsyncStream.makeStream(of: Event.self)
    }

    func start(matching: [String: Int] = [
        kIOHIDVendorIDKey as String: 0x2717,
        kIOHIDProductIDKey as String: 0x32B8,
    ]) {
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [self] in
            let mode = Thread.isMainThread
                ? "main reason=dedicated_thread_unavailable"
                : "dedicated thread=sayall.hid.reports"
            diagnosticLogger("HID REPORT runloop mode=\(mode)")
            diagnosticLogger("HID SESSION operation_id=\(operationID) phase=opening")
            diagnosticLogger("HID REPORT path=\(usesDeviceReportCallback ? "device+manager" : "manager")")
            let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
            self.manager = manager
            IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
            let context = Unmanaged.passUnretained(self).toOpaque()
            IOHIDManagerRegisterDeviceMatchingCallback(manager, hidDeviceMatched, context)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, hidDeviceRemoved, context)
            IOHIDManagerRegisterInputReportWithTimeStampCallback(manager, hidInputReportWithTimeStamp, context)
            IOHIDManagerScheduleWithRunLoop(manager, loop, CFRunLoopMode.commonModes.rawValue)
            let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            diagnosticLogger("HID SESSION operation_id=\(operationID) phase=open result=\(result)")
            output.yield(.opened(result))
        }
        CFRunLoopWakeUp(loop)
    }

    // stop 或 deinit 转交最后的强引用。先撤销 source，再在同一线程关闭和释放。
    // 不依赖 PerformBlock 排空 source，也不允许等待超时的调用者释放回调上下文。
    func cancel() {
        prearmSession.end()
        output.finish()
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [self] in
            guard let manager else { return }
            diagnosticLogger("HID SESSION operation_id=\(operationID) phase=cancelling")
            IOHIDManagerUnscheduleFromRunLoop(manager, loop, CFRunLoopMode.commonModes.rawValue)
            // ManagerClose 会关闭所有仍在枚举表中的设备。提前 DeviceClose 会令它重复关闭。
            for (id, device) in devices {
                registrations[id]?.unregister(from: device)
            }
            let result = IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            self.manager = nil
            devices.removeAll()
            registrations.removeAll()
            active = nil
            probed.removeAll()
            if result == kIOReturnSuccess {
                diagnosticLogger("HID SESSION operation_id=\(operationID) phase=closed result=success")
            } else {
                diagnosticLogger(
                    "HID SESSION operation_id=\(operationID) phase=close_failed error_domain=io_return error_code=\(result)"
                )
            }
        }
        CFRunLoopWakeUp(loop)
    }

    private func descriptor(_ device: IOHIDDevice) -> Device {
        let id: UInt
        if let known = devices.first(where: { $0.value === device }) {
            id = known.key
        } else {
            nextID &+= 1
            id = nextID
            devices[id] = device
        }
        return Device(
            id: id,
            locationID: HIDRemoteMonitor.locationID(for: device),
            fingerprint: HIDRemoteMonitor.fingerprint(for: device)
        )
    }

    fileprivate func deviceDidMatch(result: IOReturn, device: IOHIDDevice) {
        output.yield(.matched(result, descriptor(device)))
    }

    fileprivate func deviceDidRemove(device: IOHIDDevice) {
        guard let id = devices.first(where: { $0.value === device })?.key else { return }
        // 已移除的设备不再由后续 ManagerClose 覆盖。
        if active == id { active = nil }
        probed.remove(id)
        IOHIDDeviceUnscheduleFromRunLoop(device, loop, CFRunLoopMode.commonModes.rawValue)
        registrations[id]?.unregister(from: device)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        registrations[id] = nil
        devices[id] = nil
        output.yield(.removed(id))
    }

    /// 主线程在完成原生按键映射后发起。等待结果只挂起当前事件的消费，不阻塞主线程。
    @MainActor
    func open(_ id: UInt, access: Access) async -> OpenResult {
        await withCheckedContinuation { reply in
            CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [self] in
                guard let device = devices[id] else {
                    reply.resume(returning: .gone)
                    return
                }
                switch access {
                case .probe:
                    let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
                    if result == kIOReturnSuccess {
                        probed.insert(id)
                        registerCallback(id, device)
                    }
                    reply.resume(returning: .probed(result))
                case let .activate(allowManagerFallback):
                    if probed.remove(id) != nil {
                        // 其余探测设备仍归 manager，保留缓冲区到设备移除或 manager 关闭。
                        for other in probed {
                            guard let unused = devices[other] else { continue }
                            IOHIDDeviceUnscheduleFromRunLoop(unused, loop, CFRunLoopMode.commonModes.rawValue)
                        }
                        probed.removeAll()
                        active = id
                        reply.resume(returning: .promoted)
                        return
                    }
                    let seize = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
                    let monitor = seize == kIOReturnSuccess ? nil :
                        IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
                    if seize == kIOReturnSuccess || monitor == kIOReturnSuccess {
                        active = id
                        registerCallback(id, device)
                    } else if allowManagerFallback && monitor != kIOReturnExclusiveAccess {
                        active = id
                    }
                    reply.resume(returning: .activated(seize: seize, monitor: monitor))
                }
            }
            CFRunLoopWakeUp(loop)
        }
    }

    // macOS 27 在写入原生映射后可能停止投递 manager 报告。保留双路径与动态重挂。
    private func registerCallback(_ id: UInt, _ device: IOHIDDevice) {
        guard usesDeviceReportCallback else { return }
        if registrations[id] != nil {
            // 已探测但未被选中的设备只撤销过调度，回调和缓冲区仍有效。
            IOHIDDeviceScheduleWithRunLoop(device, loop, CFRunLoopMode.commonModes.rawValue)
            return
        }
        let registration = DeviceRegistration(session: self, device: device)
        registrations[id] = registration
        registration.register(on: device, loop: loop)
        diagnosticLogger("HID REPORT device_callback registered path=device")
    }

    fileprivate func handleReport(
        from device: IOHIDDevice,
        reportID: UInt32,
        data: Data,
        timestampNanoseconds: UInt64,
        path: HIDReportCallbackPath
    ) {
        // macOS 27 同时投递 manager 与 device 回调。按实际到达的报告去重：
        // 注册成功但不再投递的通道不能阻止另一条通道继续工作。
        let diagnosticsNow = DispatchTime.now().uptimeNanoseconds
        let descriptor = descriptor(device)
        if registrations[descriptor.id] != nil {
            let key = HIDReportDeduplicationKey(devicePointer: descriptor.id, reportID: reportID, data: data)
            let duplicate = reportDeduplicationCache.shouldDrop(key: key, timestampNanoseconds: diagnosticsNow)
            recordPathReport(path: path, duplicate: duplicate, nowNanoseconds: diagnosticsNow)
            if duplicate { return }
        }
        prearmManagedNativeEvents(from: descriptor, reportID: reportID, data: data)
        output.yield(.report(descriptor, reportID, data, timestampNanoseconds, path))
    }

    private func recordPathReport(
        path: HIDReportCallbackPath,
        duplicate: Bool,
        nowNanoseconds: UInt64
    ) {
        let events = pathHealth.record(
            path: path,
            duplicate: duplicate,
            nowNanoseconds: nowNanoseconds,
            recoveryEnabled: usesDeviceReportCallback
        )
        for event in events {
            switch event {
            case .deviceDeliveryConfirmed:
                diagnosticLogger("HID REPORT PATH device_delivery=confirmed")
            case .deviceDeliveryRecovered:
                diagnosticLogger("HID REPORT PATH device_delivery=recovered")
            case .managerFallback:
                diagnosticLogger("HID REPORT PATH fallback=manager reason=device_silent")
            case let .window(window):
                diagnosticLogger(
                    "HID REPORT PATH WINDOW window_ms=\(window.windowMilliseconds) " +
                        "device_reports=\(window.deviceReports) " +
                        "manager_reports=\(window.managerReports) " +
                        "duplicates=\(window.duplicateReports) " +
                        "manager_fallback=\(window.fallbackReports) " +
                        "device_healthy=\(window.deviceHealthy)"
                )
            case let .recoveryCandidate(attempt, managerReports):
                diagnosticLogger(
                    "HID REPORT PATH watchdog result=candidate reason=device_silent " +
                        "attempt=\(attempt) manager_reports=\(managerReports)"
                )
                requestDeviceCallbackRecovery()
            case let .recoveryExhausted(attempts):
                diagnosticLogger(
                    "HID REPORT PATH watchdog result=exhausted reason=device_silent " +
                        "attempts=\(attempts)"
                )
            }
        }
    }

    /// manager 仍在投递、device 连续两个窗口没有投递时，重挂一次 device 回调。
    /// 退避与尝试上限由 `HIDReportPathHealth` 维护；即使重挂失败，manager 通道仍会继续处理报告。
    private func requestDeviceCallbackRecovery() {
        guard let id = active else {
            diagnosticLogger("HID REPORT PATH watchdog result=unavailable reason=no_active_device")
            return
        }
        // 在当前报告返回后重挂。复用同一块缓冲区，不把恢复请求带到新设备。
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self, self.active == id, let device = self.devices[id],
                  let registration = self.registrations[id] else { return }
            registration.unregister(from: device)
            IOHIDDeviceUnscheduleFromRunLoop(device, self.loop, CFRunLoopMode.commonModes.rawValue)
            registration.register(on: device, loop: self.loop)
            self.diagnosticLogger("HID REPORT PATH watchdog result=callback_reregistered reason=device_silent")
        }
    }

    /// 只读取报告字节、设备属性与路由快照，不访问设置对象或界面，
    /// 因此可以安全地运行在 HID 报告线程上。
    ///
    /// 提前登记必须与主线程使用同一套判定：被排除的指纹、非目标设备、
    /// 位置不在白名单或映射已关闭时，主线程不会处理该报告，也就不允许
    /// 提前登记拦截，否则会吞掉用户真实键盘的按键。
    private func prearmManagedNativeEvents(from device: Device, reportID: UInt32, data: Data) {
        guard eventSuppressor.acceptsPrearm else { return }
        guard let ticket = prearmSession.current() else { return }
        let routing = ticket.payload
        guard routing.enabled else { return }
        guard let usages = RemoteHIDReportParser.usages(reportID: reportID, data: data) else {
            return
        }
        var events = Set<RemoteNativeEvent>()
        for usage in usages {
            guard let button = RemoteButton.usageMap[usage],
                  HIDRemoteMonitor.prearmsNativeEvent(
                      for: button,
                      seized: routing.deviceSeized,
                      neutralized: routing.nativeKeysNeutralized,
                      directionalFallback: directionalNativeFallback
                  ) else { continue }
            events.formUnion(button.nativeEvents)
        }
        guard !events.isEmpty else { return }
        guard HIDRemoteMonitor.isLocationAllowed(
            locationID: device.locationID,
            allowedLocationIDs: routing.allowedLocationIDs
        ) else { return }
        guard case .accepted = HIDRemoteMonitor.reportRoutingDecision(
            reportingFingerprint: device.fingerprint,
            activeFingerprint: routing.activeFingerprint,
            targetFingerprint: routing.targetFingerprint,
            excludedFingerprints: routing.excludedFingerprints
        ) else { return }
        // 这两项与 `shouldArmNativeEvent` 同一判据：主线程不登记的事件，
        // 报告线程也不能登记。否则映射已生效的机型会留下过期待匹配记录，
        // 把用户真实键盘上的音量键吞掉一次。
        guard HIDRemoteMonitor.needsEventLevelArm(
            seized: routing.deviceSeized,
            neutralized: routing.nativeKeysNeutralized
        ) else { return }
        // 权限只读快照：报告线程不执行同步 TCC 查询。
        guard routing.permissionsGranted else { return }
        // 校验会话代数与写入必须在同一临界区内完成。共享 suppressor 不随本监视器
        // `stop()` 关闭，若只在上面读过快照，`stop()` 之后回到这里仍会写入陈旧记录。
        prearmSession.perform(ticket) { _ in
            eventSuppressor.prearm(nativeEvents: events)
        }
    }

    fileprivate func reportCallbackRejected(
        reason: String,
        result: IOReturn,
        reportLength: CFIndex,
        path: HIDReportCallbackPath
    ) {
        diagnosticLogger(
            "HID REPORT callback_rejected reason=\(reason) result=\(result) " +
                "bytes=\(max(0, reportLength)) path=\(path.logName)"
        )
    }
}
