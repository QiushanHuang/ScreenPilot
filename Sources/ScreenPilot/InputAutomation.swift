import Foundation
import Combine
import DisplayCore

@MainActor final class InputAutomation: ObservableObject {
    let inventory: USBInventory
    @Published var enabled: Bool
    @Published var anyPort: Bool
    @Published var keyboardID: String
    @Published var mouseID: String
    @Published var modeRaw: String
    var status: String { statusText.text }
    @Published var statusText = InterfaceMessage("Only device connections are monitored. Keystrokes and pointer movement stay private.", "只检测设备接入，不读取按键或鼠标内容")
    @Published private(set) var session = UUID()
    var onMac: ((String) -> Void)?
    private let defaults: UserDefaults?
    private var settingsVisible = false
    private var linkAvailable: Bool
    private var active: Bool { enabled && linkAvailable }
    private var observer = USBInputObserver(time: ProcessInfo.processInfo.systemUptime)
    private var lastDispatch: TimeInterval = -.infinity
    private var delayed: Task<Void, Never>?
    private var inventoryObserver: AnyCancellable?

    convenience init(preview: Bool = false, linkAvailable: Bool = true) {
        self.init(defaults: preview ? nil : .standard, inventory: USBInventory(preview: preview), linkAvailable: linkAvailable)
    }

    init(defaults: UserDefaults?, inventory: USBInventory, linkAvailable: Bool = true) {
        self.linkAvailable = linkAvailable
        self.defaults = defaults
        self.inventory = inventory
        enabled = defaults?.bool(forKey: "usb.auto.enabled") ?? false
        anyPort = defaults?.bool(forKey: "usb.anyPort") ?? false
        keyboardID = defaults?.string(forKey: "usb.keyboard") ?? ""
        mouseID = defaults?.string(forKey: "usb.mouse") ?? ""
        modeRaw = defaults?.string(forKey: "usb.mode") ?? "either"
        if enabled && !canEnable {
            enabled = false
            statusText = InterfaceMessage("Select your shared keyboard or mouse first.", "请先选择共享键盘或鼠标接口")
        }
        inventoryObserver = inventory.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        inventory.changed = { [weak self] time in self?.devicesChanged(at: time) }
        inventory.setMonitoring(active)
    }

    deinit { delayed?.cancel() }

    var mode: InputTriggerMode { InputTriggerMode(rawValue: modeRaw) ?? .either }
    var canEnable: Bool {
        switch mode {
        case .keyboard: return !keyboardID.isEmpty
        case .mouse: return !mouseID.isEmpty
        case .either: return !keyboardID.isEmpty || !mouseID.isEmpty
        case .both: return !keyboardID.isEmpty && !mouseID.isEmpty
        }
    }

    func setSettingsVisible(_ visible: Bool) {
        settingsVisible = visible
        inventory.setMonitoring(active || visible)
    }

    func setLinkAvailable(_ available: Bool) {
        linkAvailable = available
        delayed?.cancel()
        let now = ProcessInfo.processInfo.systemUptime
        observer.reset(time: now)
        inventory.setMonitoring(active || settingsVisible)
        if active && inventory.watching { devicesChanged(at: now) }
    }

    func configure() {
        session = UUID()
        if enabled && !canEnable {
            enabled = false
            statusText = InterfaceMessage("Select your shared keyboard or mouse first.", "请先选择共享键盘或鼠标接口")
        } else {
            statusText = enabled ? InterfaceMessage("On. Waiting for the next connection. Unplugging won’t switch inputs.", "已启用，等待下一次接入，拔出不会切换") : InterfaceMessage("Automatic switching is off. Connect a device to see it in the list.", "自动切换关闭，可观察设备列表变化")
        }
        defaults?.set(anyPort, forKey: "usb.anyPort")
        defaults?.set(enabled, forKey: "usb.auto.enabled")
        defaults?.set(keyboardID, forKey: "usb.keyboard")
        defaults?.set(mouseID, forKey: "usb.mouse")
        defaults?.set(modeRaw, forKey: "usb.mode")
        delayed?.cancel()
        let now = ProcessInfo.processInfo.systemUptime
        observer.reset(time: now)
        inventory.setMonitoring(active || settingsVisible)
        if active && inventory.watching { devicesChanged(at: now) }
    }

    func resetAfterWake() {
        session = UUID()
        delayed?.cancel()
        observer.reset(time: ProcessInfo.processInfo.systemUptime)
        if active && inventory.watching { inventory.confirm() }
    }

    var triggerPresent: Bool {
        let keyboard = inventory.devices.contains {
            $0.keyboard && InputArrivalGate.matches($0.id, selection: keyboardID, anyPort: anyPort)
        }
        let mouse = inventory.devices.contains {
            !$0.keyboard && InputArrivalGate.matches($0.id, selection: mouseID, anyPort: anyPort)
        }
        switch mode {
        case .keyboard: return keyboard
        case .mouse: return mouse
        case .either: return keyboard || mouse
        case .both: return keyboard && mouse
        }
    }

    private func devicesChanged(at time: TimeInterval) {
        guard active, !inventory.preview else { return }
        delayed?.cancel()
        guard inventory.watching else { observer.reset(time: time); return }
        let action = observer.observe(inventory.devices, keyboardID: keyboardID, mouseID: mouseID,
                                      anyPort: anyPort, mode: mode, time: time)
        switch action {
        case .idle: break
        case .verify:
            delayed = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(1100), tolerance: .milliseconds(50)) }
                catch { return }
                guard let self, self.active, !Task.isCancelled else { return }
                self.inventory.confirm()
            }
        case .trigger:
            // Samples are timestamped on the USB queue. A busy main thread can
            // deliver several old samples together, so also space actual requests.
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastDispatch >= InputArrivalGate.cooldown else {
                statusText = InterfaceMessage("Ignored a repeated connection during the cooldown.", "自动切换冷却中，已忽略重复接入")
                return
            }
            lastDispatch = now
            statusText = InterfaceMessage("Device connected to Mac. Requesting HDMI 1…", "Mac 检测到键鼠接入，正在请求切回 HDMI 1")
            if defaults != nil {
                ControlTrace.log("usb_local_request", operation: "usb", fields: ["target": "hdmi1", "network": true])
            }
            onMac?("usb_mac_lan")
        }
    }
}
