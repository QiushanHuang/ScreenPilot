import AppKit
import Combine
import DisplayCore
import SwiftUI

@MainActor final class DisplayModel: ObservableObject, Identifiable {
    let id: CGDirectDisplayID
    let key: DeviceKey
    let systemName: String
    let builtIn: Bool
    @Published var alias: String
    @Published var number: Int
    @Published var frame: CGRect
    @Published var detail: String
    @Published var isMain: Bool
    var stoppedInputs: [VerifiedInput] = []
    @Published var isDisconnected = false
    @Published var mode: BrightnessMode = .software
    // A software drag changes both values together. Publish one consistent
    // state to the display row and any open menu group for each sample.
    private struct BrightnessState {
        var level: Double = 100
        var shade = ShadeState()
    }
    @Published private var brightnessState = BrightnessState()
    var brightness: Double {
        get { brightnessState.level }
        set { if brightnessState.level != newValue { brightnessState.level = newValue } }
    }
    var shade: ShadeState {
        get { brightnessState.shade }
        set { if brightnessState.shade != newValue { brightnessState.shade = newValue } }
    }
    func updateSoftwareBrightness(_ level: Double) -> Bool {
        var next = brightnessState
        guard next.shade.dimPercent != level || next.level != level else { return false }
        next.level = level
        next.shade.dimPercent = level
        brightnessState = next
        return true
    }
    @Published var tuning = DisplayTuning()
    @Published var duplicateIndex: Int?
    var appleCandidate = false
    @Published var nativeBrightness = false
    @Published var hdrEnabled = false
    @Published var brightnessPreference: BrightnessPreference = .automatic
    @Published var readings: [ControlChannel: MonitorReading] = [:]
    @Published var pendingValues: [ControlChannel: Double] = [:]
    @Published var hardwareMute: Bool?
    @Published var mutedLevel: Double?
    @Published var mutePending = false
    @Published var hardwarePercent: Double?
    @Published var maximum: Int?
    @Published var input: Int?
    @Published var power: Int?
    @Published var inputSupported = false
    @Published var powerSupported = false
    @Published var probing = true
    @Published var commandBusy = false
    @Published var writingBrightness = false
    var brightnessAwaitingReadback = false
    var busy: Bool { commandBusy || writingBrightness || !pendingValues.isEmpty || mutePending }
    @Published var blackoutDeadline: Date?
    var preview: Bool { blackoutDeadline != nil }
    @Published var actionText: InterfaceMessage?
    var actionNote: String? {
        get { actionText?.text }
        set { actionText = newValue.map(InterfaceMessage.init(literal:)) }
    }
    @Published var probeDiagnostics = ProbeDiagnostics()
    @Published var issueText: InterfaceMessage?
    var error: String? {
        get { issueText?.text }
        set { issueText = newValue.map(InterfaceMessage.init(literal:)) }
    }
    var title: String { controlName }
    var hardwareAvailable: Bool { maximum != nil && hardwarePercent != nil }
    var storageKey: String { key.uuid + "|" + key.location }
    var canAdjust: Bool { !isDisconnected && !probing && !shade.blackedOut }

    init(
        key: DeviceKey, number: Int, name: String, builtIn: Bool, frame: CGRect,
        isMain: Bool, detail: String, alias: String = ""
    ) {
        id = key.id
        self.key = key
        self.number = number
        self.systemName = name
        self.builtIn = builtIn
        self.frame = frame
        self.isMain = isMain
        self.detail = detail
        self.alias = alias
    }

    func saveName() { UserDefaults.standard.set(alias, forKey: "name." + storageKey) }
}

@MainActor final class DisplayStore: ObservableObject {
    @Published var displays: [DisplayModel] = []
    @Published var scanning = false {
        didSet { if !scanning { resumeSleepRecoveryIfReady() } }
    }
    @Published var sleepSettings: SleepSettings
    @Published var sleepSession: SleepSession?
    var sleepRecoveryTask: Task<Void, Never>?
    @Published var bannerText = InterfaceMessage("Looking for displays…", "正在查找显示器…")
    var banner: String {
        get { bannerText.text }
        set { bannerText = InterfaceMessage(literal: newValue) }
    }
    @Published var scenes: [DisplayScene] = []
    @Published var recoveryShortcutAvailable = false
    let defaults: UserDefaults?
    @Published var controls: ControlPreferences {
        didSet {
            guard controls != oldValue else { return }
            if let data = try? JSONEncoder().encode(controls) {
                defaults?.set(data, forKey: ControlPreferences.storageKey)
            }
            controlsDidChange?(oldValue)
        }
    }
    let mediaKeys = MediaKeys()
    let audio = AudioOutput()
    let hud = ControlHUD()
    let nativeObserver = NativeBrightnessObserver()
    let gamma = GammaDimming()
    var controlsDidChange: ((ControlPreferences) -> Void)?
    var languageDidChange: (() -> Void)?
    var availabilityDidChange: (() -> Void)?
    var refreshChannelsTask: Task<Void, Never>?
    var recordingShortcut = false { didSet { if oldValue != recordingShortcut { configureKeys() } } }
    var syncBaseline: [DeviceKey: Double] = [:]
    var suppressNativeSync: Set<DeviceKey> = []
    @Published var competingController = false
    @Published var nativeNotificationsAvailable = false
    private let verifiedInputs: [VerifiedInput]
    private let screenSource: @MainActor () -> [ScreenDescriptor]
    private var fingerprints: [DeviceKey: (vendor: UInt32, model: UInt32)] = [:]

    private static func loadMappings() -> [VerifiedInput] {
        let resource = Bundle.main.resourceURL?.appendingPathComponent("VerifiedInputs.json")
        let source = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
            "Config/VerifiedInputs.json")
        let url = resource.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? source
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([VerifiedInput].self, from: data)) ?? []
    }

    func verifiedInputs(for display: DisplayModel) -> [VerifiedInput] {
        guard display.tuning.ddcEnabled else { return [] }
        if display.isDisconnected { return display.stoppedInputs }
        guard !verifiedInputs.isEmpty else { return [] }
        let live = liveKeys
        guard ControlPolicy.canWrite(display.key, among: live) else { return [] }
        // Hardware reads belong to discovery. Rendering a slider should never query CoreGraphics.
        return verifiedInputs.compactMap { rule in
            if rule.matches(display.key) { return rule }
            guard let device = fingerprints[display.key] else { return nil }
            return rule.bound(to: display.key, vendor: device.vendor, model: device.model, live: live)
        }
    }

    func isShared(_ display: DisplayModel) -> Bool {
        verifiedInputs(for: display).contains { $0.value == 18 }
    }

    var sharedDisplays: [DisplayModel] { displays.filter(isShared) }
    let connection: ConnectionDriver
    @Published var connectionUUIDs = Set<String>()
    var connectionUUID: String? { connectionUUIDs.first }
    @Published var outputRecovery: OutputRecoveryMode {
        didSet { defaults?.set(outputRecovery.rawValue, forKey: "output.recovery") }
    }
    @Published var outputPresets: [OutputPreset] = []
    @Published var connectionPreview = false
    @Published private var changingOutput = false
    @Published private(set) var restoring = false
    @Published private var recoveryIssue: InterfaceMessage?
    var recoveryError: String? { recoveryIssue?.text }
    private var restoreAfterChange = false
    // Unlike the discovery generation, only a user recovery supersedes an
    // entire multi-display action. A normal topology change is expected.
    private(set) var controlSession = UUID()
    var connectionBusy: Bool { changingOutput || restoring }
    @Published var hostSwitchBusy = false {
        didSet { if !hostSwitchBusy { resumeSleepRecoveryIfReady() } }
    }
    private var disconnectedDisplays: [String: DisplayModel] = [:]
    @Published var connectionRecoveryFailed = false
    let windowsBridge: WindowsBridgeControl
    let inputAutomation: InputAutomation
    private var pollingObserver: AnyCancellable?
    private var wakeObserver: NSObjectProtocol?
    struct AutomationSession: Equatable {
        let pairing, input, recovery: UUID
        let target: OutputTarget
    }
    private var pollingSession: AutomationSession?
    var outputBusy: Bool { scanning || connectionBusy || hostSwitchBusy || connectionRecoveryFailed }
    var canUseBuiltIn: Bool { !outputBusy && displays.contains { $0.builtIn && !$0.isDisconnected } }
    var canUseOnlyBuiltIn: Bool { canUseBuiltIn && displays.contains { !$0.builtIn && !$0.isDisconnected } }
    var liveDisplays: [DisplayModel] { displays.filter { !$0.isDisconnected } }
    func supportsDisconnect(_ display: DisplayModel) -> Bool {
        display.key.hasPhysicalIdentity
            && (display.isDisconnected || ControlPolicy.canWrite(display.key, among: liveKeys))
    }
    let hardware: HardwareClient
    let overlays: OverlayController
    private var refreshQueued = false
    private var refreshing = false
    private var settling: Task<Void, Never>?
    private var firstChange: TimeInterval?
    private var settleAt: TimeInterval = 0
    private var pendingDiscovery: OperationPermit?
    private(set) var generation = UUID() {
        didSet {
            pendingDiscovery?.cancel()
            pendingDiscovery = nil
        }
    }
    // Share one start gate across all queued probes for this desktop. Already
    // running helpers still finish, with their replies checked against generation.
    var discoveryStart: OperationPermit {
        if let pendingDiscovery { return pendingDiscovery }
        let permit = OperationPermit()
        pendingDiscovery = permit
        return permit
    }
    let adjustments = AdjustmentQueue()
    private var remoteArrivalTask: Task<Void, Never>?
    private var previewTasks: [UInt32: Task<Void, Never>] = [:]
    private var observed: NSObjectProtocol?
    var liveKeys: [DeviceKey] { displays.compactMap { $0.isDisconnected ? nil : $0.key } }
    init(
        preview: Bool = false, mappings: [VerifiedInput]? = nil, hardware: HardwareClient? = nil,
        connectionTools: ConnectionDriver.Tools? = nil,
        screens: (@MainActor () -> [ScreenDescriptor])? = nil
    ) {
        let preferences: UserDefaults? = preview ? nil : .standard
        self.defaults = preferences
        self.controls = ControlPreferences.load(preferences)
        self.sleepSettings = SleepSettings.load(preferences)
        self.screenSource = screens ?? { preview ? [] : ScreenDescriptor.current() }
        self.hardware = hardware ?? HardwareClient(executable: preview ? URL(fileURLWithPath: "/usr/bin/false") : nil)
        self.overlays = OverlayController(preview: preview)
        self.connection = ConnectionDriver(tools: preview ? connectionTools : .installed)
        self.verifiedInputs = mappings ?? (preview ? [] : Self.loadMappings())
        self.windowsBridge = WindowsBridgeControl(preview: preview)
        self.inputAutomation = InputAutomation(preview: preview, linkAvailable: false)
        self.outputRecovery =
            OutputRecoveryMode(rawValue: preferences?.string(forKey: "output.recovery") ?? "") ?? .preview
        connection.onGuardExit = { [weak self] in self?.guardExited() }
        guard !preview else { return }

        pollingObserver = inputAutomation.$session
            .combineLatest(windowsBridge.$pairingSession)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updatePolling() }
        inputAutomation.onMac = { [weak self] source in self?.localArrival(source: source) }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.inputAutomation.resetAfterWake() }
        }
        if let data = UserDefaults.standard.data(forKey: "output.presets"),
            let saved = try? JSONDecoder().decode([OutputPreset].self, from: data)
        {
            outputPresets = saved
        }
        if let data = UserDefaults.standard.data(forKey: "scenes"),
            let saved = try? JSONDecoder().decode([DisplayScene].self, from: data)
        {
            scenes = saved
        }
        observed = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.topologyChanged() }
        }
    }
    deinit {
        if let observed { NotificationCenter.default.removeObserver(observed) }
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        remoteArrivalTask?.cancel()
        settling?.cancel()
        sleepRecoveryTask?.cancel()
        refreshChannelsTask?.cancel()
    }

    func setInterfaceLanguage(_ next: InterfaceLanguage, preferredLanguages: [String] = Locale.preferredLanguages) {
        let wasEnglish = L10n.isEnglish
        let previous = L10n.preference
        L10n.use(next, preferredLanguages: preferredLanguages)
        if previous != next { defaults?.set(next.rawValue, forKey: InterfaceLanguage.defaultsKey) }
        guard previous != next || wasEnglish != L10n.isEnglish else { return }
        if wasEnglish != L10n.isEnglish {
            hud.dismiss()
            displays.forEach { $0.refreshProbeLanguage() }
        }
        objectWillChange.send()
        languageDidChange?()
    }

    var automationSession: AutomationSession? {
        guard inputAutomation.enabled, windowsBridge.paired, !windowsBridge.paused else { return nil }
        let shared = sharedDisplays
        guard shared.count == 1, let display = shared.first else { return nil }
        return AutomationSession(
            pairing: windowsBridge.pairingSession, input: inputAutomation.session,
            recovery: controlSession, target: OutputTarget(display.key))
    }

    var pollingEnabled: Bool { automationSession != nil }

    private func localArrival(source: String) {
        guard let session = automationSession, let display = sharedDisplays.first else {
            inputAutomation.statusText = InterfaceMessage(
                "Check LAN pairing and map exactly one shared display. No command sent.", "请检查局域网配对和唯一的共享屏幕映射，未发送命令")
            return
        }
        Task { [weak self] in
            guard let self else { return }
            // Allow an in-flight brightness readback to finish. Revalidate the
            // arrival, pairing and screen before doing anything to the layout.
            for _ in 0..<40 where display.writingBrightness && self.automationSession == session {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard self.automationSession == session, self.inputAutomation.triggerPresent else { return }
            guard self.canSwitchToMac(display) else {
                self.inputAutomation.statusText = InterfaceMessage(
                    "A display switch is in progress. No additional command sent.", "显示器正在切换，本次接入未发送命令")
                return
            }
            await self.switchToMac(display, source: source)
        }
    }

    func updatePolling() {
        let current = automationSession
        guard current != pollingSession else { return }
        remoteArrivalTask?.cancel()
        remoteArrivalTask = nil
        windowsBridge.cancelArrival()
        pollingSession = current
        inputAutomation.setLinkAvailable(current != nil)
        guard let session = current else { return }

        remoteArrivalTask = Task { [weak self] in
            var gate = RemoteArrivalGate()
            var policy = BridgePollPolicy()
            var first = true
            while !Task.isCancelled {
                if !first {
                    do { try await Task.sleep(for: .seconds(policy.delay), tolerance: .milliseconds(150)) } catch {
                        return
                    }
                }
                first = false
                guard let self else { return }
                guard self.automationSession == session, !self.windowsBridge.busy, !self.outputBusy else { continue }
                do {
                    let reply = try await self.windowsBridge.arrival()
                    guard !Task.isCancelled else { return }
                    policy.succeeded()
                    guard self.automationSession == session, !self.outputBusy,
                        let display = self.sharedDisplays.first, !display.busy, !display.isDisconnected,
                        gate.accept(
                            id: reply.arrivalID, timestamp: reply.arrivalTime, now: Date().timeIntervalSince1970)
                    else { continue }
                    // Stopping the reader must not cancel a hardware command already in flight.
                    Task { [weak self] in
                        guard let self, self.automationSession == session else { return }
                        let mode =
                            HostLayoutMode(rawValue: self.defaults?.string(forKey: "host.layoutMode") ?? "") ?? .keep
                        guard self.canSwitchToWindows(display, disconnect: mode == .disconnect) else {
                            self.inputAutomation.statusText = InterfaceMessage(
                                "This layout can’t switch safely to Windows. No command sent.",
                                "当前布局无法安全切到 Windows，未发送命令")
                            return
                        }
                        self.inputAutomation.statusText = InterfaceMessage(
                            "Device connected to Windows. Requesting HDMI 2…", "Windows 检测到键鼠接入，正在请求切到 HDMI 2")
                        await self.switchToWindows(display, mode: mode, automatic: true)
                        if self.automationSession == session {
                            self.inputAutomation.statusText =
                                display.issueText ?? display.actionText
                                ?? InterfaceMessage("Connection handled. Check the picture.", "已处理接入，请确认屏幕画面")
                        }
                    }
                } catch is CancellationError {
                    if Task.isCancelled { return }
                } catch {
                    guard !Task.isCancelled, self.automationSession == session else { continue }
                    policy.failed()
                    self.windowsBridge.reportArrivalProblem(InterfaceMessage(error: error))
                }
            }
        }
    }

    // MARK: - Discovery and hot-plug handling

    func topologyChanged() {
        // Clear overlays and invalidate queued writes immediately. Coalesce only the expensive scan.
        let now = ProcessInfo.processInfo.systemUptime
        if firstChange == nil {
            restoreAll(restoreDisconnected: false)
            firstChange = now
        }
        nativeObserver.stop()
        generation = UUID()
        if !scanning { scanning = true }
        // Reuse one sleeper for a burst without pushing detection past 750 ms.
        settleAt = min(now + 0.24, (firstChange ?? now) + 0.75)
        guard settling == nil else { return }
        settling = Task { [weak self] in
            while !Task.isCancelled, let deadline = self?.settleAt {
                let remaining = deadline - ProcessInfo.processInfo.systemUptime
                guard remaining > 0 else { break }
                do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            }
            guard !Task.isCancelled, let self else { return }
            self.settling = nil
            self.firstChange = nil
            await self.refresh()
        }
    }

    func refresh() async {
        guard !refreshing else {
            refreshQueued = true
            return
        }
        settling?.cancel()
        settling = nil
        firstChange = nil
        refreshing = true
        if !scanning { scanning = true }
        refreshQueued = false
        generation = UUID()
        let epoch = generation
        nativeObserver.stop()
        cancelAdjustments()
        defer {
            refreshing = false
            if settling == nil {
                if refreshQueued {
                    Task { [weak self] in await self?.refresh() }
                } else {
                    scanning = false
                    if defaults != nil { updatePolling() }
                    availabilityDidChange?()
                }
            }
        }
        do {
            let reply = try await hardware.call("list", startPermit: discoveryStart)
            guard epoch == generation else { return }
            rebuildDisplays(using: reply.displays ?? [])
            // Keep at most three isolated I/O helpers alive. The per-display
            // identity check rejects duplicate ports before opening a bus.
            await withTaskGroup(of: Void.self) { group in
                var submitted = 0
                for display in liveDisplays {
                    if submitted >= 3 { await group.next() }
                    guard epoch == generation else { break }
                    group.addTask { @MainActor [weak self] in await self?.probe(display, epoch: epoch) }
                    submitted += 1
                }
            }
            guard epoch == generation else { return }
            if !banner.isEmpty { banner = "" }
        } catch {
            guard epoch == generation else { return }
            // Never keep hardware routes or frames from a previous desktop.
            rebuildDisplays(using: [])
            for d in liveDisplays {
                clearHardwareReadings(d)
                d.probing = false
                d.probeDiagnostics = .failed(error)
            }
            bannerText = InterfaceMessage(
                "Hardware detection failed. Blackout and software dimming are still available.", "硬件检测失败，仍可使用黑屏和软件调暗")
        }
        if connectionRecoveryFailed { await reconcileFailedRecovery() }
    }

    private func rebuildDisplays(using devices: [BridgeDevice]) {
        fingerprints.removeAll(keepingCapacity: true)
        for device in devices {
            if let vendor = device.vendor, let model = device.model {
                fingerprints[device.key] = (vendor, model)
            }
        }
        var next = screenSource().enumerated().map { index, screen in
            screen.model(number: index + 1, devices: devices, previous: displays, defaults: defaults)
        }
        let retainedIDs = Set(next.filter { model in displays.contains { $0 === model } }.map(\.id))
        gamma.restoreMissing(keeping: Set(next.map(\.key)))
        overlays.removeMissing(retainedIDs)
        for key in Array(previewTasks.keys) where !retainedIDs.contains(key) {
            previewTasks.removeValue(forKey: key)?.cancel()
        }
        let pending = disconnectedDisplays.values.sorted { $0.number < $1.number }
        for d in pending where !next.contains(where: { $0.key.uuid == d.key.uuid }) {
            d.isDisconnected = true
            d.isMain = false
            d.probing = false
            d.number = next.count + 1
            next.append(d)
        }
        let grouped = Dictionary(grouping: next, by: \.systemName)
        for display in next {
            display.appleCandidate = fingerprints[display.key]?.vendor == 0x0610
            let hdr = devices.first(where: { $0.key == display.key })?.hdr == true
            if display.hdrEnabled != hdr { display.hdrEnabled = hdr }
            let peers = grouped[display.systemName] ?? []
            let index = peers.count > 1 ? peers.firstIndex(where: { $0 === display }).map { $0 + 1 } : nil
            if display.duplicateIndex != index { display.duplicateIndex = index }
            if !displays.contains(where: { $0 === display }), display.key.hasPhysicalIdentity {
                display.tuning = .load(for: display.storageKey, from: defaults)
                display.brightnessPreference = .load(for: display.key, from: defaults)
            }
        }
        displays = next
    }

    // MARK: - Software blackout and emergency recovery

    func blackout(_ display: DisplayModel) {
        guard !display.isDisconnected, displays.contains(where: { $0 === display }) else { return }
        if display.shade.blackedOut {
            restore(display)
            return
        }
        hud.dismiss()
        display.shade.blackedOut = true
        display.blackoutDeadline = Date().addingTimeInterval(12)
        updateOverlay(display)
        availabilityDidChange?()
        previewTasks[display.id]?.cancel()
        previewTasks[display.id] = Task { [weak self, weak display] in
            do { try await Task.sleep(nanoseconds: 12_000_000_000) } catch { return }
            guard let self, let display, display.preview else { return }
            self.restore(display)
        }
    }
    func keepBlackout(_ display: DisplayModel) {
        guard display.preview, display.shade.blackedOut, displays.contains(where: { $0 === display }) else { return }
        previewTasks.removeValue(forKey: display.id)?.cancel()
        display.blackoutDeadline = nil
        updateOverlay(display)
    }
    func restore(_ display: DisplayModel) {
        guard displays.contains(where: { $0 === display }) else { return }
        previewTasks.removeValue(forKey: display.id)?.cancel()
        display.blackoutDeadline = nil
        display.shade.blackedOut = false
        updateOverlay(display)
        availabilityDidChange?()
    }
    func restoreAll(restoreDisconnected: Bool = true, resumeSleep: Bool = true) {
        if restoreDisconnected && !resumeSleep {
            sleepRecoveryTask?.cancel()
            sleepRecoveryTask = nil
            sleepSession = nil
        }
        if restoreDisconnected { requestConnectionRestore() }
        cancelAdjustments()
        let gammaFailures = gamma.restoreAll()
        hud.dismiss()
        previewTasks.values.forEach { $0.cancel() }
        previewTasks.removeAll()
        for d in displays {
            d.shade.restore()
            d.blackoutDeadline = nil
            if d.mode == .software {
                d.brightness = 100
            } else if d.usesHybrid, let hardware = d.hardwarePercent {
                d.brightness = d.tuning.brightnessPercent(hardware: hardware, software: 100)
            }
        }
        overlays.removeAll()
        if !gammaFailures.isEmpty {
            for d in displays where gammaFailures.contains(d.key) {
                d.issueText = InterfaceMessage(
                    "Couldn’t restore the color table. Try Restore All again.", "色彩表未恢复，可再次点击恢复所有屏幕")
            }
            bannerText = InterfaceMessage(
                "Overlays removed. Some color tables have not been restored.", "已移除遮罩，部分屏幕的色彩表尚未恢复")
        } else if restoreDisconnected {
            bannerText =
                restoring || restoreAfterChange
                ? InterfaceMessage("Restoring connections. Overlays removed.", "正在恢复显示连接，软件遮罩已清除")
                : InterfaceMessage("Blackout and dimming cleared.", "已清除软件黑屏与调暗")
        }
        if restoreDisconnected && resumeSleep { beginSleepRecovery() }
    }
    func onlyMain() {
        for d in displays where !d.isDisconnected {
            if d.isMain { restore(d) } else if !d.shade.blackedOut { blackout(d) }
        }
    }
    func updateOverlay(_ display: DisplayModel) {
        let dim = display.shade.dimPercent
        let wantsGamma =
            defaults != nil && !competingController && !display.tuning.avoidGamma && !display.appleControl
            && !display.hdrEnabled
            && !display.isDisconnected && !display.shade.blackedOut && dim < 100
        let handled = wantsGamma && gamma.dim(display.key, percent: dim)
        var skipOverlay = handled
        if !handled {
            if !gamma.restore(display.key, clearConflict: !wantsGamma) {
                // A still-active gamma reduction plus a shade could leave the
                // screen almost black. Only an explicit blackout may cover it.
                skipOverlay = !display.shade.blackedOut
                display.issueText = InterfaceMessage(
                    "Couldn’t restore the color table. Detect the display again or use macOS Displays settings.",
                    "原始色彩表未能恢复，请重新检测或使用系统显示器设置")
            } else if wantsGamma {
                display.actionText = InterfaceMessage(
                    "Gamma dimming unavailable. Using a software overlay.", "无法使用伽马调光，已改用软件遮罩")
            }
        }
        overlays.update(
            display, gammaApplied: skipOverlay,
            restore: { [weak self, weak display] in if let display { self?.restore(display) } },
            keep: { [weak self, weak display] in if let display { self?.keepBlackout(display) } })
    }
    func identify() { overlays.identify(displays.filter { !$0.isDisconnected }) }
    @discardableResult func send(_ feature: String, value: Int, to display: DisplayModel) async -> Bool {
        guard display.tuning.ddcEnabled, !display.busy, !scanning, !connectionBusy, !display.isDisconnected,
            displays.contains(where: { $0 === display }), ControlPolicy.canWrite(display.key, among: liveKeys),
            (feature == "power" && display.powerSupported)
                || (feature == "input"
                    && InputAccess.allows(
                        target: display.key, live: liveKeys, readable: display.inputSupported,
                        verified: verifiedInputs(for: display), value: value))
        else { return false }
        display.commandBusy = true
        display.error = nil
        defer { display.commandBusy = false }
        do {
            _ = try await hardware.call("set", key: display.key, feature: feature, value: value)
            display.actionText = InterfaceMessage("Command sent. Check the display.", "命令已发送 · 请观察显示器确认")
            // A successful write is not a physical-result confirmation.
            return true
        } catch {
            display.issueText = InterfaceMessage(error: error)
            return false
        }
    }

    // MARK: - Output transactions and independent recovery

    func disconnect(_ display: DisplayModel, fromHost: Bool = false, recovery: OutputRecoveryMode? = nil) async {
        guard !outputChangeBlocked(display, fromHost: fromHost) else { return }
        let session = controlSession
        let createdLease = connection.directory == nil
        changingOutput = true
        defer { finishOutputChange() }
        display.error = nil
        var attempted = false
        do {
            try await connection.prepare()
            guard session == controlSession, !Task.isCancelled, !scanning, !connectionRecoveryFailed,
                displays.contains(where: { $0 === display }), supportsDisconnect(display),
                !display.isDisconnected, liveKeys.count > 1
            else {
                if createdLease { restoreAfterChange = true }
                if session == controlSession {
                    display.issueText = InterfaceMessage(
                        "The layout changed. Detect the displays and try again.", "屏幕布局已变化，请重新检测后再试")
                }
                return
            }
            disconnectedDisplays[display.key.uuid] = display
            connectionUUIDs.insert(display.key.uuid)
            display.stoppedInputs = verifiedInputs(for: display)
            display.isDisconnected = true
            restore(display)
            attempted = true
            try await connection.disable(display.key.uuid)
            guard session == controlSession else { return }
            let mode = recovery ?? (fromHost ? .manual : outputRecovery)
            try connection.setRecovery(mode)
            connectionPreview = mode.automaticallyRestores
            banner = ""
        } catch {
            display.issueText = InterfaceMessage(error: error)
            if (createdLease || attempted) && connection.directory != nil && !connectionRecoveryFailed {
                restoreAfterChange = true
            }
        }
    }

    private func outputChangeBlocked(_ display: DisplayModel, fromHost: Bool) -> Bool {
        display.busy || display.isDisconnected || !supportsDisconnect(display) || scanning || connectionBusy
            || connectionRecoveryFailed || (hostSwitchBusy && !fromHost) || liveKeys.count <= 1
            || !displays.contains(where: { $0 === display })
    }

    private func finishOutputChange() {
        changingOutput = false
        defer { resumeSleepRecoveryIfReady() }
        if restoreAfterChange {
            restoreAfterChange = false
            restoreLease()
        }
    }

    func updateStoppedRecovery(_ mode: OutputRecoveryMode) {
        guard !connectionBusy, !hostSwitchBusy, !connectionRecoveryFailed else { return }
        // If updating a live lease fails, leave both the preference and current state alone.
        if !connectionUUIDs.isEmpty {
            do {
                try connection.setRecovery(mode)
                connectionPreview = mode.automaticallyRestores
                bannerText =
                    mode.automaticallyRestores
                    ? InterfaceMessage("Recovery countdown started.", "已启动恢复倒计时")
                    : InterfaceMessage("Output will stay off until you restore it.", "已保持关闭，可随时恢复")
            } catch {
                bannerText = InterfaceMessage(error: error)
                return
            }
        }
        outputRecovery = mode
    }

    func keepDisconnected() {
        do {
            try connection.keepOff()
            connectionPreview = false
            bannerText = InterfaceMessage("Output held. Restore one display or all of them.", "已保持关闭 · 可逐屏恢复或恢复全部")
        } catch {
            disconnectedDisplays.values.forEach { $0.issueText = InterfaceMessage(error: error) }
            requestConnectionRestore()
        }
    }
    func restoreDisconnected(_ display: DisplayModel) async -> Bool {
        guard connectionUUIDs.contains(display.key.uuid), !connectionBusy else { return !display.isDisconnected }
        changingOutput = true
        display.error = nil
        defer { finishOutputChange() }
        do {
            try await connection.enable(display.key.uuid)
            display.isDisconnected = false
            connectionUUIDs.remove(display.key.uuid)
            disconnectedDisplays.removeValue(forKey: display.key.uuid)
            if connectionUUIDs.isEmpty { restoreLease() }
            await refresh()
            bannerText = InterfaceMessage("Reconnected \(display.title)", "已重新连接 \(display.title)")
            return true
        } catch {
            display.issueText = InterfaceMessage(error: error)
            return false
        }
    }
    func requestConnectionRestore() {
        controlSession = UUID()
        restoreLease()
        if defaults != nil { updatePolling() }
    }

    func restoreLease() {
        // Let a bounded in-flight native disable finish before the guard takes
        // its first snapshot. Otherwise a successful restore can precede the write.
        if changingOutput {
            restoreAfterChange = true
            return
        }
        guard !restoring, connection.directory != nil else { return }
        do {
            try connection.retryRestore()
            connectionPreview = false
            restoring = true
            connectionRecoveryFailed = false
            recoveryIssue = nil
        } catch {
            recoveryIssue = InterfaceMessage(error: error)
            disconnectedDisplays.values.forEach { $0.issueText = InterfaceMessage(error: error) }
            connectionRecoveryFailed = true
            restoring = false
        }
    }
    private func reconcileFailedRecovery() async {
        guard connectionRecoveryFailed, !connectionBusy,
            let lease = connection.lease, let data = try? Data(contentsOf: lease),
            let saved = try? JSONDecoder().decode(TopologyLease.self, from: data),
            let first = try? await connection.snapshot()
        else { return }
        do { try await Task.sleep(nanoseconds: 500_000_000) } catch { return }
        guard let second = try? await connection.snapshot(),
            connectionRecoveryFailed, !connectionBusy, connection.lease == lease,
            RecoveryPolicy.outputsRecovered(saved: saved.displays, first: first, second: second)
        else { return }
        for display in disconnectedDisplays.values {
            display.isDisconnected = false
            display.error = nil
        }
        connection.finish()
        disconnectedDisplays.removeAll()
        connectionUUIDs.removeAll()
        connectionRecoveryFailed = false
        recoveryIssue = nil
        connectionPreview = false
        bannerText = InterfaceMessage("All outputs are active. Using the current layout.", "所有屏幕已重新输出 · 已采用当前桌面排列")
        ControlTrace.log(
            "outputs_recovered_current_layout", operation: lease.deletingLastPathComponent().lastPathComponent)
    }
    private func guardExited() {
        guard connection.directory != nil else { return }
        restoring = false
        connectionPreview = false
        let result = connection.result()
        if result?.ok == true {
            recoveryIssue = nil
            disconnectedDisplays.values.forEach { $0.isDisconnected = false }
            connection.finish()
            connectionUUIDs.removeAll()
            disconnectedDisplays.removeAll()
            connectionRecoveryFailed = false
            guard defaults != nil else {
                resumeSleepRecoveryIfReady()
                return
            }
            Task {
                await refresh()
                if !scanning && connection.directory == nil && banner.isEmpty {
                    bannerText = InterfaceMessage("Displays restored. Original layout verified.", "屏幕已恢复 · 原布局已验证")
                }
            }
        } else {
            let reason =
                result?.error.map { InterfaceMessage(error: $0) }
                ?? InterfaceMessage("Recovery stopped unexpectedly. Recovery data was kept.", "恢复程序意外结束，已保留恢复记录")
            recoveryIssue = reason
            connectionRecoveryFailed = true
            disconnectedDisplays.values.forEach { $0.issueText = reason }
            bannerText = reason
            if defaults != nil { Task { await refresh() } }
        }
    }

}
func inputName(_ value: Int?) -> String {
    switch value {
    case 15: return "DisplayPort 1"
    case 16: return "DisplayPort 2"
    case 17: return "HDMI 1"
    case 18: return "HDMI 2"
    case 27: return "USB-C"
    case .some(let n): return L("Input \(n)", "输入 \(n)")
    case nil: return L("Unknown", "未读取")
    }
}
