import Foundation
import IOKit
import DisplayCore

@MainActor final class USBInventory: ObservableObject {
    @Published var devices: [USBInputDevice] = []
    @Published private(set) var watching = false
    @Published private(set) var scanning = false
    @Published private var issueText: InterfaceMessage?
    var issue: String? { issueText?.text }
    var changed: ((TimeInterval) -> Void)?
    let preview: Bool
    private let makeSource: () -> USBEventSource
    private var requested = false
    private var monitor: USBMonitor?

    init(preview: Bool = false, makeSource: @escaping () -> USBEventSource = { IOKitUSBSource() }) {
        self.preview = preview
        self.makeSource = makeSource
        watching = preview
    }

    deinit { monitor?.stop() }

    func setMonitoring(_ needed: Bool) {
        guard !preview, needed != requested else { return }
        requested = needed
        if needed {
            retry()
        } else {
            monitor?.stop()
            monitor = nil
            watching = false
            scanning = false
            issueText = nil
            devices = []
        }
    }

    func retry() {
        guard requested, !scanning, !watching else { return }
        monitor?.stop()
        let source = USBMonitor(source: makeSource()) { [weak self] sender, result in
            guard let self, self.monitor === sender else { return }
            self.receive(result)
        }
        monitor = source
        scanning = true
        issueText = nil
        source.start()
    }

    func confirm() { monitor?.confirm() }

    private func receive(_ result: USBMonitor.Update) {
        if scanning { scanning = false }
        switch result {
        case let .snapshot(list, time, confirmation):
            let baseline = !watching
            let different = list != devices
            guard baseline || different || confirmation else { return }
            if issue != nil { issueText = nil }
            if baseline { watching = true }
            if different { devices = list }
            changed?(time)
        case .registrationFailed, .readFailed:
            watching = false
            if !devices.isEmpty { devices = [] }
            if case .registrationFailed = result {
                issueText = InterfaceMessage("Couldn’t monitor USB devices. Try again.", "无法监听 USB 设备，请重试")
            } else {
                issueText = InterfaceMessage("Couldn’t read USB devices. Local switching paused.", "暂时无法读取 USB 设备，已暂停本机联动")
            }
            changed?(ProcessInfo.processInfo.systemUptime)
        }
    }
}

protocol USBEventSource: AnyObject {
    // Install, notify, read and release all run on the supplied serial queue.
    func install(on queue: DispatchQueue, changed: @escaping @Sendable () -> Void) -> Bool
    func stop()
    func scan() -> [USBInputDevice]?
}

// Registration, callbacks and teardown are serialized on the same worker.
// stop() retains the callback context until both iterators and the port are gone.
private final class USBMonitor: @unchecked Sendable {
    enum Update: Sendable {
        case snapshot([USBInputDevice], time: TimeInterval, confirmation: Bool)
        case registrationFailed, readFailed
    }
    typealias Receiver = @MainActor @Sendable (USBMonitor, Update) -> Void

    private static let queue = DispatchQueue(label: "studio.qiushan.ScreenPilot.usb", qos: .utility)
    private let source: USBEventSource
    private let receiver: Receiver
    private var installed = false
    private var pending: DispatchWorkItem?

    init(source: USBEventSource, receiver: @escaping Receiver) {
        self.source = source
        self.receiver = receiver
    }

    func start() {
        Self.queue.async { [self] in
            installed = source.install(on: Self.queue) { [weak self] in self?.scheduleRefresh() }
            guard installed else {
                source.stop()
                emit(.registrationFailed)
                return
            }
            refresh()
        }
    }

    func stop() {
        Self.queue.async { [self] in
            pending?.cancel()
            pending = nil
            if installed { source.stop(); installed = false }
        }
    }

    func confirm() {
        Self.queue.async { [self] in
            pending?.cancel()
            pending = nil
            refresh(confirmation: true)
        }
    }

    private func emit(_ update: Update) {
        DispatchQueue.main.async { self.receiver(self, update) }
    }

    private func scheduleRefresh() {
        guard installed, pending == nil else { return }
        // A composite receiver can publish several HID collections at once.
        // Use a bounded window from the first notification, even in a long burst.
        let time = ProcessInfo.processInfo.systemUptime
        let job = DispatchWorkItem { [weak self] in
            self?.pending = nil
            self?.refresh(time: time)
        }
        pending = job
        Self.queue.asyncAfter(deadline: .now() + .milliseconds(40), execute: job)
    }

    private func refresh(time: TimeInterval = ProcessInfo.processInfo.systemUptime, confirmation: Bool = false) {
        guard installed else { return }
        // A topology change may invalidate the iterator mid-read. Never publish a partial list.
        guard let list = source.scan() ?? source.scan() else { emit(.readFailed); return }
        emit(.snapshot(list, time: time, confirmation: confirmation))
    }
}

private final class IOKitUSBSource: USBEventSource {
    private var port: IONotificationPortRef?
    private var added: io_iterator_t = 0, removed: io_iterator_t = 0
    fileprivate var changed: (@Sendable () -> Void)?

    func install(on queue: DispatchQueue, changed: @escaping @Sendable () -> Void) -> Bool {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return false }
        self.port = port
        self.changed = changed
        IONotificationPortSetDispatchQueue(port, queue)
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, IOServiceMatching("IOHIDDevice"),
                                               drainUSBNotification, context, &added) == KERN_SUCCESS,
              IOServiceAddMatchingNotification(port, kIOTerminatedNotification, IOServiceMatching("IOHIDDevice"),
                                               drainUSBNotification, context, &removed) == KERN_SUCCESS else { return false }
        // Empty both iterators to arm notifications without treating existing devices as arrivals.
        drainUSBNotification(nil, added)
        drainUSBNotification(nil, removed)
        return true
    }

    func stop() {
        changed = nil
        if added != 0 { IOObjectRelease(added); added = 0 }
        if removed != 0 { IOObjectRelease(removed); removed = 0 }
        if let port { IONotificationPortDestroy(port); self.port = nil }
    }

    func scan() -> [USBInputDevice]? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &iterator) == KERN_SUCCESS else { return nil }
        guard iterator != 0 else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [String: USBInputDevice] = [:]
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            defer { IOObjectRelease(service) }
            // Avoid copying large HID property tables for built-in and Bluetooth devices.
            let transport = IORegistryEntryCreateCFProperty(service, "Transport" as CFString,
                                                            kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
            if let transport, transport != "USB" { continue }
            var properties: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let p = properties?.takeRetainedValue() as? [String: Any] else {
                if transport == "USB" { return nil }
                continue
            }
            guard p["Transport"] as? String == "USB", (p["PrimaryUsagePage"] as? NSNumber)?.intValue == 1,
                  let usage = (p["PrimaryUsage"] as? NSNumber)?.intValue, usage == 2 || usage == 6 else { continue }
            let vendor = (p["VendorID"] as? NSNumber)?.uint32Value ?? 0
            let product = (p["ProductID"] as? NSNumber)?.uint32Value ?? 0
            let location = (p["LocationID"] as? NSNumber)?.uint32Value ?? 0
            guard vendor != 0, location != 0 else { continue }
            let id = String(format: "%04X:%04X:%08X:%d", vendor, product, location, usage)
            let name = p["Product"] as? String
            let label = (name ?? "USB 设备") + String(format: " · %04X:%04X · 接口 %08X", vendor, product, location)
            let english = (name ?? "USB device") + String(format: " · %04X:%04X · Port %08X", vendor, product, location)
            var instance: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(service, &instance) != KERN_SUCCESS { instance = 0 }
            found[id, default: USBInputDevice(id: id, label: label, keyboard: usage == 6, englishLabel: english)].instances.insert(instance)
        }
        guard IOIteratorIsValid(iterator) != 0 else { return nil }
        return found.values.sorted { $0.id < $1.id }
    }
}

private func drainUSBNotification(_ context: UnsafeMutableRawPointer?, _ iterator: io_iterator_t) {
    while true {
        let object = IOIteratorNext(iterator)
        if object == 0 { break }
        IOObjectRelease(object)
    }
    guard let context else { return }
    Unmanaged<IOKitUSBSource>.fromOpaque(context).takeUnretainedValue().changed?()
}
