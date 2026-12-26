import DisplayCore
import AppKit
@preconcurrency import ApplicationServices
import Carbon
import Combine

enum MediaKey: String, CaseIterable, Codable, Hashable, Sendable {
    case brightnessDown, brightnessUp, volumeDown, volumeUp, mute, contrastDown, contrastUp
}

/// One explicitly chosen physical shortcut. No typed text or unmodified character is stored.
struct MediaShortcut: Codable, Hashable, Sendable {
    let keyCode: UInt16
    private let mask: UInt
    private static let supported: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
    var modifiers: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: mask).intersection(Self.supported) }

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.mask = modifiers.intersection(Self.supported).rawValue
    }

    /// Called only by the focused shortcut recorder, never by the media-key tap.
    init?(event: NSEvent) {
        guard event.type == .keyDown, !event.isARepeat else { return nil }
        self.init(keyCode: event.keyCode, modifiers: event.modifierFlags)
        if !isValid { return nil }
    }

    private static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]
    private static let special: [Int: String] = [
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_DownArrow: "↓", kVK_UpArrow: "↑",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_ANSI_KeypadPlus: "＋", kVK_ANSI_KeypadMinus: "−",
        kVK_ANSI_KeypadMultiply: "×", kVK_ANSI_KeypadDivide: "÷",
    ]
    private static let ansi: [Int: String] = {
        // Physical ANSI key positions, independent of the current input method.
        let rows = [(0x00, "ASDFHGZXCV"), (0x0B, "BQWERYT123465=97-80]OU[IP"),
                    (0x25, "LJ'K;\\,/NM."), (0x32, String(UnicodeScalar(96)))]
        var names: [Int: String] = [:]
        for (offset, row) in rows {
            for (index, character) in row.enumerated() { names[offset + index] = String(character) }
        }
        return names
    }()
    private var keyName: String? {
        let code = Int(keyCode)
        if code == kVK_Space { return L("Space", "空格") }
        if let i = Self.functionKeys.firstIndex(of: code) { return "F\(i + 1)" }
        return Self.special[code] ?? Self.ansi[code]
    }

    var isValid: Bool {
        let code = Int(keyCode)
        guard keyName != nil, modifiers.rawValue == mask else { return false }
        if code == kVK_ANSI_R, modifiers == [.control, .option, .command] { return false }
        if modifiers == .command,
           [kVK_ANSI_A, kVK_ANSI_C, kVK_ANSI_H, kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_Q, kVK_ANSI_R,
            kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Z, kVK_ANSI_Comma, kVK_ANSI_0,
            kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_Space].contains(code) { return false }
        return Self.functionKeys.contains(code) || !modifiers.intersection([.control, .option, .command]).isEmpty
    }

    var title: String {
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return symbols.compactMap { modifiers.contains($0.0) ? $0.1 : nil }.joined() + (keyName ?? L("Unknown", "未识别"))
    }

    fileprivate var carbonModifiers: UInt32 {
        var bits = 0
        if modifiers.contains(.control) { bits |= controlKey }
        if modifiers.contains(.option) { bits |= optionKey }
        if modifiers.contains(.shift) { bits |= shiftKey }
        if modifiers.contains(.command) { bits |= cmdKey }
        return UInt32(bits)
    }
}

struct MediaStroke: Equatable {
    enum Phase { case pressed, repeated, released }
    let key: MediaKey
    let phase: Phase
    fileprivate let alternative: Bool

    static func system(subtype: Int, data: Int) -> MediaStroke? {
        // IOKit/hidsystem: NX_SUBTYPE_AUX_CONTROL_BUTTONS, NX_KEYTYPE_*, NX_KEYDOWN/UP.
        guard subtype == 8 else { return nil }
        let key: MediaKey
        switch (data >> 16) & 0xffff {
        case 0: key = .volumeUp
        case 1: key = .volumeDown
        case 2: key = .brightnessUp
        case 3: key = .brightnessDown
        case 7: key = .mute
        default: return nil
        }
        let phase: Phase
        switch (data >> 8) & 0xff {
        case 10: phase = data & 1 == 0 ? .pressed : .repeated
        case 11: phase = .released
        default: return nil
        }
        return MediaStroke(key: key, phase: phase, alternative: false)
    }

    static func alternate(code: Int, pressed: Bool, repeated: Bool) -> MediaStroke? {
        guard code == kVK_F14 || code == kVK_F15 else { return nil }
        return MediaStroke(key: code == kVK_F14 ? .brightnessDown : .brightnessUp,
                           phase: pressed ? (repeated ? .repeated : .pressed) : .released, alternative: true)
    }
}

/// A missed press must not claim subsequent repeats or the key-up. Differentiate
/// F14/F15 from the media key even if both are held at the same time.
struct MediaPresses {
    private struct Button: Hashable {
        let key: MediaKey
        let alternative: Bool
    }
    private var held = Set<Button>()

    mutating func consume(_ stroke: MediaStroke, route: () -> Bool) -> Bool {
        let button = Button(key: stroke.key, alternative: stroke.alternative)
        switch stroke.phase {
        case .released: return held.remove(button) != nil
        case .pressed:
            held.remove(button)
            guard route() else { return false }
            held.insert(button)
            return true
        case .repeated:
            guard held.contains(button) else { return false }
            if stroke.key == .mute { return true }
            if route() { return true }
            held.remove(button)
            return false
        }
    }
}

@MainActor
final class MediaKeys: ObservableObject {
    var onKey: ((MediaKey, NSEvent.ModifierFlags) -> Bool)?
    var onShortcut: ((MediaKey) -> Bool)?
    @Published private(set) var authorized = false
    @Published private var issueText: InterfaceMessage?
    var issue: String? { issueText?.text }
    @Published private(set) var active = false

    private let hooks = KeyHooks()
    private var brightness = false
    private var volume = false
    private var alternate = false
    private var shortcuts: [MediaKey: MediaShortcut] = [:]
    private var presses = MediaPresses()
    private var customIssue: InterfaceMessage?
    private var tapIssue: InterfaceMessage?
    private var pausedBySystem = false
    private var heldShortcut: UInt32?
    private var repeatTask: Task<Void, Never>?

    func configure(brightness: Bool, volume: Bool, alternate: Bool, shortcuts: [MediaKey: MediaShortcut] = [:]) {
        hooks.owner = self
        let enableAlt = brightness && alternate
        let nativeChanged = brightness != self.brightness || volume != self.volume || enableAlt != self.alternate
        let customChanged = self.shortcuts != shortcuts || (enableAlt != self.alternate && !shortcuts.isEmpty)
        self.brightness = brightness
        self.volume = volume
        self.alternate = enableAlt
        self.shortcuts = shortcuts
        if customChanged {
            endRepeat()
            customIssue = hooks.installShortcuts(shortcuts, alternate: enableAlt)
        }
        if nativeChanged {
            pausedBySystem = false
            hooks.stopNative()
            presses = MediaPresses()
            tapIssue = nil
            if brightness || volume { refreshPermission() }
        }
        publishState()
    }

    /// The only prompting code path. Call synchronously from a user action.
    func requestPermission() {
        pausedBySystem = false
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        refreshPermission()
    }

    /// Recheck on activation or an explicit retry, never by polling.
    func refreshPermission() {
        let trusted = AXIsProcessTrusted()
        if authorized != trusted { authorized = trusted }
        if !trusted || !(brightness || volume) {
            pausedBySystem = false
            hooks.stopNative()
            presses = MediaPresses()
            tapIssue = nil
        } else if !pausedBySystem && (hooks.tap == nil || !hooks.isEnabled) {
            presses = MediaPresses()
            tapIssue = hooks.installNative(alternate: alternate)
                ? nil : InterfaceMessage("Media keys are inactive. Check Accessibility permission and try again.", "系统未开启媒体键控制，请检查辅助功能授权后重试")
        }
        publishState()
    }

    func stop() {
        configure(brightness: false, volume: false, alternate: false)
        hooks.stop()
        endRepeat()
        presses = MediaPresses()
        tapIssue = nil
        customIssue = nil
        publishState()
    }

    deinit {
        repeatTask?.cancel()
        Task { @MainActor [hooks] in hooks.stop() }
    }

    private func publishState() {
        let issues = [tapIssue, customIssue].compactMap { $0 }
        let next = issues.isEmpty ? nil : InterfaceMessage(issues.map(\.english).joined(separator: " "),
                                                         issues.map(\.chinese).joined(separator: "。"))
        if issueText != next { issueText = next }
        let running = hooks.isEnabled || !hooks.commands.isEmpty
        if active != running { active = running }
    }

    fileprivate func handle(_ type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            presses = MediaPresses()
            if type == .tapDisabledByTimeout, let tap = hooks.tap, authorized && AXIsProcessTrusted() {
                CGEvent.tapEnable(tap: tap, enable: true)
            } else {
                pausedBySystem = type == .tapDisabledByUserInput
                hooks.stopNative()
                tapIssue = InterfaceMessage("macOS paused media key control. Check permission before enabling it again.", "系统已暂停媒体键控制，请检查授权后重新启用")
            }
            publishState()
            return false
        }
        let stroke: MediaStroke
        if type.rawValue == NSEvent.EventType.systemDefined.rawValue {
            guard let native = NSEvent(cgEvent: event), native.type == .systemDefined,
                  let decoded = MediaStroke.system(subtype: Int(native.subtype.rawValue), data: native.data1)
            else { return false }
            stroke = decoded
        } else {
            // Never construct an NSEvent or inspect text for a normal key.
            guard alternate, type == .keyDown || type == .keyUp else { return false }
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            guard code == kVK_F14 || code == kVK_F15,
                  let decoded = MediaStroke.alternate(code: code, pressed: type == .keyDown,
                                                       repeated: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
            else { return false }
            stroke = decoded
        }
        switch stroke.key {
        case .brightnessUp, .brightnessDown: guard brightness else { return false }
        case .volumeUp, .volumeDown, .mute: guard volume else { return false }
        default: return false
        }
        let flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
            .intersection([.control, .option, .shift, .command])
        return presses.consume(stroke) { onKey?(stroke.key, flags) == true }
    }

    func routeShortcut(_ action: MediaKey) -> Bool {
        onShortcut?(action) ?? onKey?(action, []) ?? false
    }

    fileprivate func customKey(_ id: UInt32, down: Bool) -> Bool {
        guard let action = hooks.commands[id] else { return false }
        guard down else {
            if heldShortcut == id { endRepeat() }
            return true
        }
        guard heldShortcut != id else { return true }
        endRepeat()
        guard routeShortcut(action) else { return false }
        heldShortcut = id
        guard action != .mute else { return true }
        // Carbon hot keys have no dependable repeat stream. This task exists only
        // during a hold. Stop after a full fine-scale sweep even if release is lost.
        repeatTask = Task { [weak self] in
            defer {
                if !Task.isCancelled, self?.heldShortcut == id { self?.endRepeat() }
            }
            do {
                try await Task.sleep(for: .milliseconds(380))
                for _ in 0..<64 {
                    guard let self, self.heldShortcut == id, self.routeShortcut(action) else { return }
                    try await Task.sleep(for: .milliseconds(67))
                }
            } catch {}
        }
        return true
    }

    private func endRepeat() {
        repeatTask?.cancel()
        repeatTask = nil
        heldShortcut = nil
    }
}

/// All callbacks are scheduled on the main run loop. The owner is weak and the
/// hook object outlives the main-thread teardown, including if the owner goes away.
@MainActor private final class KeyHooks {
    weak var owner: MediaKeys?
    private(set) var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var carbon: EventHandlerRef?
    private var hotKeys: [EventHotKeyRef] = []
    private(set) var commands: [UInt32: MediaKey] = [:]
    private var nextID: UInt32 = 0
    private static let signature: OSType = 0x53504D4B // SPMK, distinct from SPIL recovery

    var isEnabled: Bool {
        guard let tap else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    func installNative(alternate: Bool) -> Bool {
        stopNative()
        let sys = NSEvent.EventType.systemDefined.rawValue
        var mask = CGEventMask(1) << sys
        if alternate { mask |= (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) }
        let ref = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: mask,
                                           callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let hooks = Unmanaged<KeyHooks>.fromOpaque(context).takeUnretainedValue()
            let handled = MainActor.assumeIsolated { hooks.owner?.handle(type, event: event) == true }
            return handled ? nil : Unmanaged.passUnretained(event)
        }, userInfo: ref) else { return false }
        guard let runSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port)
            return false
        }
        tap = port
        source = runSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        guard isEnabled else { stopNative(); return false }
        return true
    }

    func stopNative() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        source = nil
        tap = nil
    }

    func installShortcuts(_ shortcuts: [MediaKey: MediaShortcut], alternate: Bool) -> InterfaceMessage? {
        stopShortcuts()
        guard !shortcuts.isEmpty else { return nil }
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let ref = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var binding = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &binding) == noErr
            else { return OSStatus(eventNotHandledErr) }
            let hooks = Unmanaged<KeyHooks>.fromOpaque(context).takeUnretainedValue()
            let down = GetEventKind(event) == kEventHotKeyPressed
            let handled = MainActor.assumeIsolated {
                binding.signature == KeyHooks.signature && hooks.owner?.customKey(binding.id, down: down) == true
            }
            return handled ? noErr : OSStatus(eventNotHandledErr)
        }, events.count, &events, ref, &carbon)
        guard status == noErr else { return InterfaceMessage("Couldn’t register the shortcut. Try again.", "无法注册快捷键，请重试") }

        var failed: [String] = []
        for action in MediaKey.allCases {
            guard let binding = shortcuts[action] else { continue }
            guard binding.isValid, !(alternate && [kVK_F14, kVK_F15].contains(Int(binding.keyCode))) else {
                failed.append(binding.title)
                continue
            }
            nextID &+= 1
            let hotID = EventHotKeyID(signature: Self.signature, id: nextID)
            var hotKey: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(binding.keyCode), binding.carbonModifiers, hotID,
                                             GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &hotKey)
            guard status == noErr, let hotKey else { failed.append(binding.title); continue }
            hotKeys.append(hotKey)
            commands[hotID.id] = action
        }
        if commands.isEmpty { stopShortcuts() }
        return failed.isEmpty ? nil : InterfaceMessage("Choose a different shortcut for " + failed.joined(separator: ", "),
                                                       "快捷键无效或已占用，请更换 " + failed.joined(separator: "、"))
    }

    private func stopShortcuts() {
        hotKeys.forEach { UnregisterEventHotKey($0) }
        hotKeys.removeAll()
        commands.removeAll()
        if let carbon { RemoveEventHandler(carbon) }
        carbon = nil
    }

    func stop() {
        stopNative()
        stopShortcuts()
    }
}
