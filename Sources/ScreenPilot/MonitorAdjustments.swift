import DisplayCore
import Foundation

extension DisplayStore {
    func cancelAdjustments() {
        adjustments.cancelAll()
        suppressNativeSync.removeAll()
        for d in displays {
            if d.writingBrightness { d.writingBrightness = false }
            if d.mutePending { d.mutePending = false }
            if !d.pendingValues.isEmpty { d.pendingValues.removeAll() }
            if d.mode == .hardware, let hardware = d.hardwarePercent {
                d.brightness =
                    d.usesHybrid
                    ? d.tuning.brightnessPercent(hardware: hardware, software: d.shade.dimPercent) : hardware
            }
        }
    }

    func waitForBrightness(_ display: DisplayModel) async {
        await adjustments.wait(display.key, .brightness)
    }

    func selectMode(_ mode: BrightnessMode, for display: DisplayModel) {
        guard !display.isDisconnected, !display.probing, !display.commandBusy,
            displays.contains(where: { $0 === display }), display.tuning.brightness.enabled,
            mode != .hardware || display.hardwareAvailable
        else { return }
        adjustments.cancel(display.key, .brightness)
        display.writingBrightness = false
        suppressNativeSync.remove(display.key)
        display.mode = mode
        if mode == .hardware {
            display.shade.dimPercent = 100
            let hp = display.hardwarePercent ?? 100
            display.brightness = display.usesHybrid ? display.tuning.brightnessPercent(hardware: hp, software: 100) : hp
            updateOverlay(display)
        } else {
            display.brightness = display.shade.dimPercent
        }
    }

    func canAdjust(_ channel: ControlChannel, on display: DisplayModel) -> Bool {
        !scanning && !connectionBusy && !display.probing && !display.commandBusy && display.available(channel)
            && (channel == .brightness || !display.shade.blackedOut) && !(channel == .volume && display.mutePending)
            && displays.contains { $0 === display }
    }

    func adjust(_ channel: ControlChannel, to percent: Double, on display: DisplayModel, immediate: Bool = false) {
        guard canAdjust(channel, on: display) else { return }
        if channel == .brightness {
            setBrightness(percent, for: display, immediate: immediate)
        } else {
            schedule(channel, percent: percent, on: display, immediate: immediate)
        }
    }

    /// A gesture always submits the latest desired level. Its worker outlives
    /// the menu view, so losing a mouse-up event cannot lose the final value.
    func dragBrightness(_ percent: Double, on display: DisplayModel) {
        guard percent.isFinite, (0...100).contains(percent), abs(percent - display.brightness) > 0.0001,
            canAdjust(.brightness, on: display)
        else { return }
        rememberBrightnessEdit(display)
        applyBrightness(percent, to: display, immediate: true, live: true)
    }

    func setBrightness(
        _ percent: Double, for display: DisplayModel, immediate: Bool = false, live: Bool = false,
        restoringSleep: Bool = false
    ) {
        guard percent.isFinite, (0...100).contains(percent), display.tuning.brightness.enabled,
            !display.isDisconnected, !display.probing, !display.commandBusy,
            displays.contains(where: { $0 === display })
        else { return }
        if !restoringSleep { rememberBrightnessEdit(display) }
        applyBrightness(percent, to: display, immediate: immediate, live: live)
    }

    // Both callers validate the range and the live target synchronously.
    // A scene may intentionally change the level beneath a blackout.
    private func applyBrightness(_ percent: Double, to display: DisplayModel, immediate: Bool, live: Bool) {
        if display.mode == .software {
            if display.updateSoftwareBrightness(max(5, percent)) { updateOverlay(display) }
            return
        }
        schedule(.brightness, percent: percent, on: display, immediate: immediate, live: live)
    }

    private func schedule(
        _ channel: ControlChannel, percent: Double, on d: DisplayModel,
        immediate: Bool, rememberVolume: Double? = nil, live: Bool = false
    ) {
        guard (0...100).contains(percent), d.tuning[channel].enabled, !d.isDisconnected,
            let maximum = channel == .brightness ? d.maximum : d.readings[channel]?.maximum
        else { return }
        let code = d.readings[channel]?.code ?? channel.defaultCode
        let hybrid = channel == .brightness && d.usesHybrid
        let levels = hybrid ? d.tuning.brightnessLevels(for: percent) : (hardware: percent, software: 100.0)
        guard let calibration = d.calibration(channel, code: code),
            let raw = calibration.raw(percent: levels.hardware, deviceMaximum: maximum)
        else {
            guard ControlPolicy.canWrite(d.key, among: liveKeys) else { return }
            d.issueText = InterfaceMessage(
                "Invalid calibration for \(channel.label). Check the display settings.",
                "\(channel.label)校准范围无效，请检查显示器设置")
            return
        }
        // Reuse the calibrated target for jitter filtering and the command.
        // Different shades at one hybrid hardware level must remain distinct.
        if live, channel == .brightness, d.error == nil,
            !d.brightnessAwaitingReadback || adjustments.contains(d.key, .brightness)
        {
            let old = hybrid ? d.tuning.brightnessLevels(for: d.brightness) : (hardware: d.brightness, software: 100.0)
            if old.software == levels.software,
                calibration.raw(percent: old.hardware, deviceMaximum: maximum) == raw
            {
                return
            }
        }
        guard ControlPolicy.canWrite(d.key, among: liveKeys) else { return }
        let epoch = generation
        let capturedTuning = d.tuning
        let native = d.appleControl && channel == .brightness
        guard native || d.tuning.ddcEnabled else { return }
        let software = levels.software
        if d.error != nil { d.error = nil }
        if channel == .brightness {
            d.brightness = percent
            if native { suppressNativeSync.insert(d.key) }
        } else {
            d.pendingValues[channel] = percent
        }
        adjustments.submit(for: d.key, channel: channel, immediate: immediate) { [weak self, weak d] in
            guard let self, let d, self.generation == epoch, !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled && epoch == self.generation && !self.adjustments.hasNext(d.key, channel) {
                    if channel == .brightness {
                        d.writingBrightness = false
                        self.suppressNativeSync.remove(d.key)
                        if let hp = d.hardwarePercent {
                            d.brightness =
                                d.usesHybrid
                                ? d.tuning.brightnessPercent(hardware: hp, software: d.shade.dimPercent) : hp
                        }
                    } else {
                        d.pendingValues.removeValue(forKey: channel)
                    }
                }
            }
            guard !d.commandBusy, !d.isDisconnected, !d.probing, d.tuning == capturedTuning,
                channel != .brightness || d.mode == .hardware,
                self.displays.contains(where: { $0 === d }), ControlPolicy.canWrite(d.key, among: self.liveKeys)
            else { return }
            if channel == .brightness && !d.writingBrightness { d.writingBrightness = true }
            do {
                let reading: MonitorReading
                // Inside the software part of a hybrid range the same minimum
                // hardware value is already verified. Only the shade changes.
                if channel == .brightness, d.usesHybrid, !d.brightnessAwaitingReadback, let known = d.readings[channel],
                    known.raw == raw, known.maximum == maximum, known.code == code
                {
                    reading = known
                } else {
                    var options = d.tuning.options(features: [channel.rawValue], native: native)
                    switch channel {
                    case .brightness: options.brightnessCodes = [code]
                    case .volume: options.volumeCodes = [code]
                    case .contrast: options.contrastCodes = [code]
                    }
                    options.liveBrightness = live && channel == .brightness
                    let start = options.liveBrightness ? self.adjustments.permitStart(d.key, channel) : nil
                    let response = try await self.hardware.call(
                        "set", key: d.key, feature: channel.rawValue, value: raw, options: options, startPermit: start)
                    var result = response
                    let submitted = response.submitted == true
                    if submitted {
                        guard options.liveBrightness, response.maximum == maximum, response.native == native,
                            native || response.code == code
                        else {
                            throw HardwareFailure(
                                "The backlight channel or range changed. Detect the display again.", "背光通道或量程已变化，请重新检测")
                        }
                        guard !Task.isCancelled, self.generation == epoch else { return }
                        d.brightnessAwaitingReadback = true
                        guard let final = try await self.readAfterDrag(d, options: options, epoch: epoch) else {
                            return
                        }
                        result = final
                    }
                    guard !Task.isCancelled, epoch == self.generation, !d.isDisconnected,
                        self.displays.contains(where: { $0 === d })
                    else { return }
                    guard let current = result.current, let maximum = result.maximum,
                        result.code == nil || result.code == code,
                        result.native == nil || result.native == native,
                        let actual = d.validatedReading(channel, raw: current, maximum: maximum, code: code)
                    else {
                        throw HardwareFailure(
                            "Couldn’t verify \(channel.label). Detect the display again.", "\(channel.label)未能读回，请重新检测")
                    }
                    reading = actual
                    d.readings[channel] = reading
                    if channel == .brightness {
                        d.hardwarePercent = actual.percent
                        d.maximum = actual.maximum
                        d.brightnessAwaitingReadback = false
                        if native { self.syncBaseline[d.key] = actual.percent }
                    }
                    let verified =
                        submitted
                        ? (actual.maximum == response.maximum && abs(actual.raw - raw) <= (native ? 10 : 0))
                        : result.verified == true
                    guard verified else {
                        throw HardwareFailure(
                            "The display reported a different \(channel.label) value. Showing the reported value.",
                            "\(channel.label)回读与目标不符，已显示实际值")
                    }
                }
                if channel == .brightness {
                    if d.shade.dimPercent != software {
                        d.shade.dimPercent = software
                        self.updateOverlay(d)
                    }
                    d.probeDiagnostics.note = native ? .nativeVerified : .ddcVerified
                } else if channel == .volume {
                    d.mutedLevel = reading.raw == 0 ? rememberVolume : nil
                }
                if !self.adjustments.hasNext(d.key, channel) { d.error = nil }
            } catch {
                guard !Task.isCancelled, epoch == self.generation, !self.adjustments.hasNext(d.key, channel) else {
                    return
                }
                d.issueText = InterfaceMessage(error: error)
            }
        }
    }

    /// Wait for the panel to settle only at a pause or the end of a drag.
    /// The next hardware write still has to pass its own identity and range
    /// preflight. A missing or late acknowledgement never causes a blind retry.
    private func readAfterDrag(_ display: DisplayModel, options: DDCOptions, epoch: UUID) async throws -> BridgeReply? {
        let native = options.nativeBrightness == true
        let channel = ControlChannel.brightness
        func current() -> Bool {
            !Task.isCancelled && epoch == generation && !display.isDisconnected && display.mode == .hardware
                && !adjustments.hasNext(display.key, channel) && displays.contains { $0 === display }
                && ControlPolicy.canWrite(display.key, among: liveKeys)
        }
        try await Task.sleep(for: .milliseconds(native ? 12 : 50))
        guard current() else { return nil }
        try await Task.sleep(for: .milliseconds(native ? 68 : 70))
        guard current() else { return nil }
        var read = options
        read.liveBrightness = false
        let result = try await hardware.call(
            "get", key: display.key, feature: channel.rawValue, options: read,
            startPermit: adjustments.permitStart(display.key, channel))
        guard current() else { return nil }
        guard result.native == native, native || result.code == options.brightnessCodes.first else {
            throw HardwareFailure(
                "Backlight came from a different channel. Detect the display again.", "背光回读与目标通道不一致，请重新检测")
        }
        return result
    }

    @discardableResult func toggleMute(_ d: DisplayModel) -> Bool {
        guard canAdjust(.volume, on: d), !adjustments.contains(d.key, .volume),
            ControlPolicy.canWrite(d.key, among: liveKeys), let reading = d.readings[.volume]
        else { return false }
        if d.tuning.allowMute, let wasMuted = d.hardwareMute {
            let target = wasMuted ? 2 : 1
            let epoch = generation
            d.mutePending = true
            d.error = nil
            adjustments.submit(for: d.key, channel: .volume, immediate: true) { [weak self, weak d] in
                guard let self, let d else { return }
                defer { if !Task.isCancelled { d.mutePending = false } }
                guard self.generation == epoch, !d.isDisconnected, self.displays.contains(where: { $0 === d }),
                    d.tuning.allowMute && d.tuning.ddcEnabled, ControlPolicy.canWrite(d.key, among: self.liveKeys)
                else { return }
                do {
                    let reply = try await self.hardware.call(
                        "set", key: d.key, feature: "mute", value: target,
                        options: d.tuning.options(features: ["mute"]))
                    guard !Task.isCancelled, epoch == self.generation else { return }
                    if let value = reply.current, [1, 2].contains(value) { d.hardwareMute = value == 1 }
                    guard reply.verified == true && reply.current == target else {
                        throw HardwareFailure("Couldn’t verify mute. Detect the display again.", "静音状态未确认，请重新检测")
                    }
                    d.mutedLevel = nil
                } catch {
                    if !Task.isCancelled && epoch == self.generation { d.issueText = InterfaceMessage(error: error) }
                }
            }
            return true
        }
        // An inverted or offset scale can make logical zero LOUDER. In that
        // case do not claim mute and do not send an arbitrary replacement.
        guard let volume = d.calibration(.volume, code: reading.code),
            volume.raw(percent: 0, deviceMaximum: reading.maximum) == 0
        else {
            d.issueText = InterfaceMessage(
                "This calibration can’t safely set volume to zero. Use the display’s mute command.",
                "当前音量校准不能安全归零，请使用显示器的静音指令")
            return false
        }
        if let saved = d.mutedLevel {
            schedule(.volume, percent: saved, on: d, immediate: true)
        } else {
            guard reading.raw > 0 else {
                d.issueText = InterfaceMessage("Volume is already zero. Drag the slider to raise it.", "音量已为零，可拖动滑块调高")
                return false
            }
            schedule(.volume, percent: 0, on: d, immediate: true, rememberVolume: reading.percent)
        }
        return true
    }
}
