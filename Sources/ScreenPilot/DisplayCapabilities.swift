import DisplayCore
import Foundation

extension DisplayModel {
    // @Published otherwise invalidates all observers even for an unchanged
    // value. Continue to probe the device and publish every actual transition.
    fileprivate func publishIfChanged<T: Equatable>(_ key: ReferenceWritableKeyPath<DisplayModel, T>, _ value: T) {
        if self[keyPath: key] != value { self[keyPath: key] = value }
    }

    func calibration(_ channel: ControlChannel, code: Int) -> ChannelTuning? {
        if channel == .brightness && appleControl {
            return ChannelTuning(enabled: tuning.brightness.enabled)
        }
        return tuning[channel].calibrated(for: channel, code: code)
    }

    func validatedReading(_ channel: ControlChannel, raw: Int, maximum: Int, code: Int) -> MonitorReading? {
        guard let calibration = calibration(channel, code: code),
            let percent = calibration.percent(raw: raw, deviceMaximum: maximum)
        else { return nil }
        return MonitorReading(raw: raw, maximum: maximum, code: code, percent: percent)
    }

    func read(_ channel: ControlChannel, feature: FeatureRead?) -> MonitorReading? {
        guard tuning[channel].enabled, let feature, feature.ok, let raw = feature.current,
            let maximum = feature.maximum
        else { return nil }
        return validatedReading(channel, raw: raw, maximum: maximum, code: feature.code ?? channel.defaultCode)
    }

    func probeFeatures(options: ControlPreferences, manual: Bool) -> [String] {
        if builtIn { return tuning.brightness.enabled ? ["brightness"] : [] }
        if !tuning.ddcEnabled || (tuning.readAttempts == 0 && !manual) {
            return (nativeBrightness || appleCandidate) && tuning.brightness.enabled ? ["brightness"] : []
        }
        var features = [String]()
        if tuning.brightness.enabled { features.append("brightness") }
        if tuning.volume.enabled && (options.needsVolume || manual) {
            features.append("volume")
            if tuning.allowMute { features.append("mute") }
        }
        if tuning.contrast.enabled && (options.needsContrast || manual) { features.append("contrast") }
        features += ["input", "power"]
        return features
    }
}

extension DisplayStore {
    func clearHardwareReadings(_ d: DisplayModel) {
        if !d.readings.isEmpty { d.readings.removeAll() }
        d.brightnessAwaitingReadback = false
        d.publishIfChanged(\.maximum, nil)
        d.publishIfChanged(\.hardwarePercent, nil)
        d.publishIfChanged(\.input, nil)
        d.publishIfChanged(\.power, nil)
        d.publishIfChanged(\.inputSupported, false)
        d.publishIfChanged(\.powerSupported, false)
        d.publishIfChanged(\.hardwareMute, nil)
        d.publishIfChanged(\.mutedLevel, nil)
        d.publishIfChanged(\.mode, .software)
        d.brightness = d.shade.dimPercent
    }

    func probe(_ display: DisplayModel, epoch: UUID, manual: Bool = false) async {
        guard epoch == generation, displays.contains(where: { $0 === display }), !display.isDisconnected else { return }
        display.publishIfChanged(\.error, nil)
        display.publishIfChanged(\.actionNote, nil)
        display.publishIfChanged(\.probing, true)
        defer { if epoch == generation { display.probing = false } }
        guard ControlPolicy.canWrite(display.key, among: liveKeys) else {
            clearHardwareReadings(display)
            display.publishIfChanged(\.probeDiagnostics, ProbeDiagnostics(note: .noIdentity, rows: [.note]))
            return
        }
        let features = display.probeFeatures(options: controls, manual: manual)
        guard !features.isEmpty else {
            clearHardwareReadings(display)
            let status: ProbeDiagnostics.Note = display.tuning.ddcEnabled ? .manualOnly : .ddcDisabled
            display.publishIfChanged(\.probeDiagnostics, ProbeDiagnostics(note: status, rows: [.note]))
            return
        }
        let tuning = display.tuning
        let pinNative =
            display.builtIn
            || ((!tuning.ddcEnabled || (tuning.readAttempts == 0 && !manual))
                && (display.nativeBrightness || display.appleCandidate))
        let options = tuning.options(features: features, native: pinNative ? true : nil)
        do {
            let result = try await hardware.call("probe", key: display.key, options: options, startPermit: discoveryStart)
            guard epoch == generation, !Task.isCancelled, display.tuning == tuning,
                displays.contains(where: { $0 === display }), !display.isDisconnected
            else { return }
            display.publishIfChanged(\.nativeBrightness, display.builtIn || result.native == true)
            var values: [ControlChannel: MonitorReading] = [:]
            if features.contains("brightness") {
                values[.brightness] = display.read(.brightness, feature: result.brightness)
            }
            if !display.builtIn && tuning.ddcEnabled {
                if features.contains("volume") { values[.volume] = display.read(.volume, feature: result.volume) }
                if features.contains("contrast") {
                    values[.contrast] = display.read(.contrast, feature: result.contrast)
                }
            }
            if display.readings[.volume]?.maximum != values[.volume]?.maximum
                || display.readings[.volume]?.code != values[.volume]?.code
            {
                display.publishIfChanged(\.mutedLevel, nil)
            }
            display.publishIfChanged(\.readings, values)
            display.brightnessAwaitingReadback = false
            display.publishIfChanged(\.hardwarePercent, values[.brightness]?.percent)
            display.publishIfChanged(\.maximum, values[.brightness]?.maximum)
            if values[.volume]?.raw != 0 { display.publishIfChanged(\.mutedLevel, nil) }
            if features.contains("mute"), result.mute?.ok == true, let raw = result.mute?.current, raw == 1 || raw == 2
            {
                display.publishIfChanged(\.hardwareMute, raw == 1)
                display.publishIfChanged(\.mutedLevel, nil)
            } else {
                display.publishIfChanged(\.hardwareMute, nil)
            }
            display.publishIfChanged(\.inputSupported, features.contains("input") && result.input?.ok == true)
            display.publishIfChanged(\.powerSupported, features.contains("power") && result.power?.ok == true)
            display.publishIfChanged(\.input, display.inputSupported ? result.input?.current : nil)
            display.publishIfChanged(\.power, display.powerSupported ? result.power?.current : nil)
            let status: ProbeDiagnostics.Note
            if let hp = display.hardwarePercent {
                // Do not discard an active software shade when a screen comes
                // back online. A clean connection uses the latest HDR state.
                if display.preferredMode == .software || display.shade.dimPercent == 100 {
                    display.publishIfChanged(\.mode, display.preferredMode)
                }
                if display.mode == .hardware {
                    if display.usesHybrid && hp > 0 && display.shade.dimPercent < 100 {
                        display.shade.dimPercent = 100
                        updateOverlay(display)
                    }
                    display.brightness =
                        display.usesHybrid
                        ? tuning.brightnessPercent(hardware: hp, software: display.shade.dimPercent) : hp
                }
                if display.mode == .software { display.brightness = display.shade.dimPercent }
                status = display.mode == .software ? .software : display.appleControl ? .nativeRead : .ddcRead
            } else {
                display.publishIfChanged(\.mode, .software)
                display.brightness = display.shade.dimPercent
                status = .unverified
            }
            func detail(_ channel: ControlChannel, _ feature: FeatureRead?) -> ProbeDiagnostics.Row? {
                guard features.contains(channel.rawValue) else { return nil }
                if let reading = values[channel] {
                    return .reading(channel, reading.raw, reading.maximum)
                }
                return .invalidReading(channel, feature?.error)
            }
            var lines: [ProbeDiagnostics.Row] = []
            lines.reserveCapacity(7)
            let readings: [FeatureRead?] = [result.brightness, result.volume, result.contrast]
            if readings.contains(where: { $0?.error?.contains("0xe0114000") == true }) {
                lines.append(.linkIssue)
            }
            if display.isExternalHDR { lines.append(.hdr) }
            if let row = detail(.brightness, result.brightness) { lines.append(row) }
            if let row = detail(.volume, result.volume) { lines.append(row) }
            if let row = detail(.contrast, result.contrast) { lines.append(row) }
            if features.contains("input") {
                lines.append(display.inputSupported ? .input(display.input) : .inputFailure(result.input?.error))
            }
            if features.contains("power") {
                lines.append(display.powerSupported ? .power : .powerFailure(result.power?.error))
            }
            display.publishIfChanged(\.probeDiagnostics, ProbeDiagnostics(note: status, rows: lines))
        } catch {
            guard epoch == generation, !Task.isCancelled else { return }
            clearHardwareReadings(display)
            display.publishIfChanged(\.probeDiagnostics, .failed(error, manual: manual))
            if manual { display.error = error.localizedDescription }
        }
    }

    func inspectDisplay(_ display: DisplayModel, manual: Bool = true) async {
        guard !scanning, !connectionBusy, !hostSwitchBusy, !display.isDisconnected,
            !display.probing, !display.busy, displays.contains(where: { $0 === display })
        else { return }
        await probe(display, epoch: generation, manual: manual)
        availabilityDidChange?()
    }

    /// Editing preferences never changes a monitor value. Refresh only a screen
    /// whose readable features or calibration changed.
    func applyTuning(_ tuning: DisplayTuning, to display: DisplayModel) async {
        guard displays.contains(where: { $0 === display }), !display.busy, !display.probing,
            !scanning, !connectionBusy, !hostSwitchBusy, !display.isDisconnected
        else { return }
        let previous = display.tuning
        guard previous != tuning else { return }
        if previous.volume != tuning.volume || previous.allowMute != tuning.allowMute {
            // A saved UI percentage belongs to its original calibration only.
            // Reusing it after a curve/range change could jump to a loud level.
            display.mutedLevel = nil
        }
        display.tuning = tuning
        if display.key.hasPhysicalIdentity, let data = try? JSONEncoder().encode(tuning) {
            defaults?.set(data, forKey: "display.tuning.v1." + display.storageKey)
        }
        if previous.avoidGamma != tuning.avoidGamma { updateOverlay(display) }
        let refresh =
            previous.ddcEnabled != tuning.ddcEnabled || previous.allowMute != tuning.allowMute
            || previous.readAttempts != tuning.readAttempts || previous.extendedDelay != tuning.extendedDelay
            || previous.crossover != tuning.crossover || ControlChannel.allCases.contains { previous[$0] != tuning[$0] }
        if refresh {
            if !tuning.brightness.enabled || previous.crossover != tuning.crossover || !tuning.ddcEnabled {
                display.shade.dimPercent = 100
                if display.mode == .software { display.brightness = 100 }
                updateOverlay(display)
            }
            await inspectDisplay(display, manual: false)
        }
        if defaults != nil { updatePolling() }
        availabilityDidChange?()
    }
}
