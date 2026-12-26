import AppKit
import ApplicationServices
import DisplayCore

@MainActor
enum KeyRouting {
    struct Target {
        let key: MediaKey
        let screens: [DisplayModel]
        let fine: Bool
    }

    static func resolve(
        key: MediaKey, flags: NSEvent.ModifierFlags, preferences: ControlPreferences,
        displays: [DisplayModel], cursor: CGPoint, focused: CGRect?,
        audioName: String, nativeVolume: Bool, custom: Bool = false
    ) -> Target? {
        guard !key.isAudio || custom || !nativeVolume else { return nil }
        var command = key
        var scope = key.isAudio ? preferences.volumeTarget : preferences.brightnessTarget
        var fine = key.isAudio ? preferences.fineVolume : preferences.fineBrightness
        var override: Bool?
        var modifiers = flags.intersection([.control, .option, .command, .shift])
        if key.channel == .brightness && modifiers.isSuperset(of: [.control, .command, .option]) {
            command = key.increases ? .contrastUp : .contrastDown
            if modifiers.contains(.shift) { fine = true }
            modifiers = []
        } else {
            if modifiers.isSuperset(of: [.option, .shift]) {
                fine = true
                modifiers.subtract([.option, .shift])
            }
            if key.channel == .brightness && modifiers == [.control] {
                override = true
                modifiers = []
            } else if key.channel == .brightness && modifiers == [.control, .command] {
                override = false
                modifiers = []
            }
        }
        // Let system preference shortcuts and unknown modifier combinations pass.
        guard modifiers.isEmpty else { return nil }
        let live = displays.filter { !$0.isDisconnected }
        let chosen: [DisplayModel]
        if let override {
            chosen = live.filter { $0.builtIn == override }
        } else {
            if scope == .window && focused == nil { scope = .pointer }
            switch scope {
            case .pointer:
                let hits = live.filter { $0.frame.contains(cursor) }
                chosen = hits.count == 1 ? hits : hits.filter(\.isMain)
            case .main: chosen = live.filter(\.isMain)
            case .window:
                guard let focused else { return nil }
                let areas = live.map { ($0, $0.frame.intersection(focused)) }.filter { !$0.1.isEmpty }
                if let hit = areas.max(by: { $0.1.width * $0.1.height < $1.1.width * $1.1.height }) {
                    chosen = [hit.0]
                } else {
                    chosen = []
                }
            case .audio:
                let name = audioName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return nil }
                let matches = live.filter { display in
                    let alias = display.tuning.audioDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let names = alias.isEmpty ? [display.systemName, display.title] : [alias]
                    return names.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
                }
                // Two identical monitor speakers must be disambiguated explicitly.
                chosen = matches.count == 1 ? matches : []
            case .all: chosen = live
            }
        }
        let valid = chosen.filter {
            $0.tuning.keyboardEnabled && $0.available(command.channel) && !$0.commandBusy && !$0.probing
                && !$0.shade.blackedOut && !$0.mutePending
        }
        return valid.isEmpty ? nil : Target(key: command, screens: valid, fine: fine)
    }

    // Only window geometry is needed. Bound AX calls so an unresponsive
    // foreground app cannot stall the event tap on every repeat.
    private static var focusCache: (pid: pid_t, time: TimeInterval, frame: CGRect?)?
    static func focusedFrame() -> CGRect? {
        guard AXIsProcessTrusted(), let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            return nil
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = focusCache, cached.pid == pid && now - cached.time < 0.18 { return cached.frame }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.018)
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedWindowAttribute as CFString, &result) == .success,
            let result, CFGetTypeID(result) == AXUIElementGetTypeID()
        else {
            focusCache = (pid, now, nil)
            return nil
        }
        let window = result as! AXUIElement
        AXUIElementSetMessagingTimeout(window, 0.018)
        let names = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
        var array: CFArray?
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXUIElementCopyMultipleAttributeValues(window, names, [], &array) == .success,
            let values = array as? [AnyObject], values.count == 2,
            values.allSatisfy({ CFGetTypeID($0) == AXValueGetTypeID() }),
            AXValueGetValue(values[0] as! AXValue, .cgPoint, &point),
            AXValueGetValue(values[1] as! AXValue, .cgSize, &size),
            let top = NSScreen.screens.first?.frame.maxY
        else {
            focusCache = (pid, now, nil)
            return nil
        }
        let frame = CGRect(x: point.x, y: top - point.y - size.height, width: size.width, height: size.height)
        focusCache = (pid, now, frame)
        return frame
    }
}

extension DisplayStore {
    func configureKeys() {
        guard defaults != nil else { return }
        guard !competingController && !recordingShortcut else {
            mediaKeys.stop()
            return
        }
        mediaKeys.configure(
            brightness: controls.brightnessKeys.standard, volume: controls.volumeKeys.standard,
            alternate: controls.alternateKeys, shortcuts: controls.activeShortcuts)
    }

    func handleKey(_ key: MediaKey, flags: NSEvent.ModifierFlags, custom: Bool = false) -> Bool {
        guard !competingController, !scanning, !connectionBusy, !hostSwitchBusy, !recordingShortcut else {
            return false
        }
        let scope = key.isAudio ? controls.volumeTarget : controls.brightnessTarget
        guard
            let plan = KeyRouting.resolve(
                key: key, flags: flags, preferences: controls, displays: displays,
                cursor: NSEvent.mouseLocation, focused: scope == .window ? KeyRouting.focusedFrame() : nil,
                audioName: audio.name, nativeVolume: audio.hasNativeVolume, custom: custom)
        else { return false }
        var handled = false
        let muteAll = plan.screens.contains { !$0.isMuted }
        for d in plan.screens {
            let channel = plan.key.channel
            guard canAdjust(channel, on: d) else { continue }
            var value = d.percentage(channel)
            var muted = d.isMuted
            if plan.key == .mute {
                if muted != muteAll {
                    guard toggleMute(d) else { continue }
                    muted = muteAll
                }
            } else {
                let floor = channel == .brightness && (d.mode == .software || d.appleControl) ? 5.0 : 0
                if channel == .brightness && d.mode == .software {
                    value = SliderSteps.adjusted(value, increasing: plan.key.increases, fine: plan.fine, minimum: floor)
                } else {
                    guard let reading = d.readings[channel],
                        let profile = d.calibration(channel, code: reading.code),
                        let next = profile.steppedPercent(
                            from: value, increasing: plan.key.increases, fine: plan.fine,
                            deviceMaximum: reading.maximum, minimum: floor,
                            crossover: channel == .brightness && d.usesHybrid ? d.tuning.crossover : 0)
                    else { continue }
                    value = next
                }
                if d.percentage(channel) != value { adjust(channel, to: value, on: d) }
                if channel == .volume { muted = d.hardwareMute == true || value == 0 }
            }
            handled = true
            if channel == .volume && d.tuning.hideVolumeOSD { continue }
            let osd =
                channel == .brightness && d.usesHybrid && controls.hardwareScale
                ? d.tuning.brightnessLevels(for: value).hardware : value
            hud.show(on: d.id, key: plan.key, value: osd, fine: plan.fine, muted: channel == .volume && muted)
        }
        return handled
    }

    func updateNativeObservation() {
        guard defaults != nil else { return }
        let sources = liveDisplays.filter { $0.appleControl && $0.hardwareAvailable && $0.tuning.brightness.enabled }
        syncBaseline = Dictionary(
            uniqueKeysWithValues: sources.compactMap { display in
                display.hardwarePercent.map { (display.key, $0) }
            })
        let ok = nativeObserver.observe(Set(sources.map(\.id)))
        let available = ok && !sources.isEmpty
        if available != nativeNotificationsAvailable { nativeNotificationsAvailable = available }
    }

    /// Preserve each external screen's starting offset. App-originated writes
    /// already update their intended targets and must not recursively fan out.
    func nativeChanged(id: CGDirectDisplayID, percent: Double) {
        guard (0...100).contains(percent), !scanning,
            let d = liveDisplays.first(where: { $0.id == id && $0.appleControl }),
            !suppressNativeSync.contains(d.key), let maximum = d.maximum
        else { return }
        let start = syncBaseline[d.key]
        syncBaseline[d.key] = percent
        if abs((d.hardwarePercent ?? -1) - percent) > 0.001 {
            d.hardwarePercent = percent
            if d.mode == .hardware { d.brightness = percent }
            d.readings[.brightness] = MonitorReading(
                raw: Int((percent * Double(maximum) / 100).rounded()), maximum: maximum,
                code: 0x10, percent: percent)
        }
        // Never fan out a panel notification across a changing set of recovery targets.
        guard !sleepActive, controls.syncApple, !competingController, !recordingShortcut, let start, abs(percent - start) > 0.05,
            !hostSwitchBusy, !connectionBusy
        else { return }
        for target in liveDisplays where !target.appleControl && canAdjust(.brightness, on: target) {
            let floor = target.mode == .software ? 5.0 : 0
            let next = min(100, max(floor, target.brightness + (percent - start)))
            if next != target.brightness { setBrightness(next, for: target) }
        }
    }
}
