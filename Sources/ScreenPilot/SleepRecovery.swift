import AppKit
import DisplayCore

extension DisplayStore {
    var sleepActive: Bool { sleepSession != nil }
    var returningFromSleep: Bool { sleepSession?.recovery != nil }

    var canUseSleep: Bool {
        guard !sleepActive, canUseBuiltIn, let builtIn = liveDisplays.first(where: \.builtIn),
            !builtIn.probing, !builtIn.busy
        else { return false }
        if sleepSettings.panel == .unchanged {
            return sleepSettings.external != .unchanged && liveDisplays.contains { !$0.builtIn }
        }
        return builtIn.tuning.brightness.enabled
    }

    func setSleepSettings(_ requested: SleepSettings) {
        let next = requested.normalized()
        guard next != sleepSettings else { return }
        sleepSettings = next
        if let data = try? JSONEncoder().encode(next) {
            defaults?.set(data, forKey: SleepSettings.defaultsKey)
        }
    }

    /// Preview stores have no physical displays. Use their simulated topology.
    func outputIsActive(_ key: DeviceKey) -> Bool {
        if defaults == nil { return liveDisplays.contains { $0.key == key } }
        return CGDisplayIsActive(key.id) != 0
    }

    func applySleepLevel(_ options: SleepSettings, panel: DisplayModel, detail: InterfaceMessage) async {
        guard options.panel != .unchanged else {
            // A real output change removes overlays immediately. Keep Current
            // must reapply the original software shade to the same panel only.
            if let session = sleepSession, session.changedConnections,
                let saved = session.entries.first(where: \.builtIn), saved.mode == .software, saved.level < 100,
                session.target(for: saved, in: self) === panel, canAdjust(.brightness, on: panel)
            {
                if panel.mode != .software { selectMode(.software, for: panel) }
                setBrightness(saved.level, for: panel)
            }
            bannerText = InterfaceMessage("Sleep Mode · Built-in brightness unchanged", "睡眠模式 · 内置屏亮度不变") + detail
            return
        }
        let session = controlSession
        guard canAdjust(.brightness, on: panel), !panel.busy else {
            bannerText = InterfaceMessage("Built-in display is busy. Check its brightness.", "内置屏正忙，请检查当前亮度。")
            return
        }
        let native =
            options.panel == .automatic && panel.preferredMode == .hardware
            && ControlPolicy.canWrite(panel.key, among: liveKeys)
        let mode: BrightnessMode = native ? .hardware : .software
        if panel.mode != mode { selectMode(mode, for: panel) }
        if abs(panel.brightness - options.level) > 0.0001 {
            if native { sleepSession?.unconfirmedBacklights.insert(OutputTarget(panel.key)) }
            setBrightness(options.level, for: panel, immediate: true)
        }
        if native { await waitForBrightness(panel) }
        guard session == controlSession, displays.contains(where: { $0 === panel }) else { return }
        let reported = native ? panel.hardwarePercent : panel.shade.dimPercent
        guard panel.error == nil, let reported, abs(reported - options.level) < 1 else {
            bannerText = InterfaceMessage(
                "Built-in brightness unconfirmed. Check the display settings.", "内置屏亮度未确认，请检查亮度设置")
            return
        }
        if native { sleepSession?.unconfirmedBacklights.remove(OutputTarget(panel.key)) }
        bannerText =
            InterfaceMessage("Sleep Mode · Built-in \(options.displayLevel)", "睡眠模式 · 内置屏 \(options.displayLevel)")
            + (native ? "" : InterfaceMessage(" · Software", " · 软件调暗")) + detail
    }

    func rememberBrightnessEdit(_ display: DisplayModel) {
        guard let session = sleepSession, session.recovery != nil else { return }
        session.edited.insert(OutputTarget(display.key))
    }

    func beginSleepRecovery() {
        guard let session = sleepSession else { return }
        if session.recovery != nil || sleepSettings.recovery == .clearOnly {
            // A second emergency restore can always stop the outstanding work.
            sleepRecoveryTask?.cancel()
            sleepRecoveryTask = nil
            sleepSession = nil
            return
        }
        session.interrupted = false
        session.recovery = sleepSettings.normalized()
        objectWillChange.send()
        resumeSleepRecoveryIfReady()
    }

    /// Reconnection, a pending output write and a display rescan may complete
    /// in any order. Each completion can wake the same single-use request.
    /// No background polling, persistence, or brightness writes on app start.
    func resumeSleepRecoveryIfReady() {
        guard let session = sleepSession, let options = session.recovery, !session.applying,
            sleepRecoveryTask == nil, !outputBusy, connectionUUIDs.isEmpty, connection.directory == nil
        else { return }
        let epoch = generation
        sleepRecoveryTask = Task { [weak self, weak session] in
            // The OS can publish several display notifications after a reconnect.
            if session?.changedConnections == true {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            }
            guard let self, let session, !Task.isCancelled, self.sleepSession === session else { return }
            self.sleepRecoveryTask = nil
            guard !self.outputBusy, self.connectionUUIDs.isEmpty, self.connection.directory == nil else { return }
            guard epoch == self.generation else {
                self.resumeSleepRecoveryIfReady()
                return
            }
            session.applying = true
            var scheduled: [DisplayModel] = []
            var skipped = 0
            for entry in session.entries {
                guard let d = session.target(for: entry, in: self),
                    let target = session.level(for: entry, using: options),
                    self.canAdjust(.brightness, on: d), !d.busy, self.outputIsActive(d.key)
                else {
                    skipped += 1
                    continue
                }
                // Re-evaluate capabilities and HDR on this connection. Preserve a
                // user's explicit route preference and never write a new port.
                let mode = d.preferredMode
                if d.mode != mode { self.selectMode(mode, for: d) }
                let floor = mode == .software || d.appleControl ? 5.0 : 0.0
                let desired = max(floor, target)
                // Cancelling an in-flight helper invalidates its reply, but the
                // physical backlight may already have changed. A cached value
                // from before that command cannot suppress the restore.
                let pending = mode == .hardware && session.unconfirmedBacklights.contains(OutputTarget(d.key))
                if !pending && abs(d.brightness - desired) < 0.0001 && !d.brightnessAwaitingReadback { continue }
                self.setBrightness(desired, for: d, immediate: true, restoringSleep: true)
                scheduled.append(d)
            }
            for display in scheduled { await self.waitForBrightness(display) }
            guard self.sleepSession === session else { return }
            let failed = scheduled.filter { $0.error != nil || $0.brightnessAwaitingReadback }.count
            if epoch != self.generation {
                // Keep the snapshot, but never retry an ambiguous in-flight
                // hardware write automatically. The next user request resolves
                // the targets again using the newly probed device identities.
                session.applying = false
                session.recovery = nil
                session.interrupted = true
                self.objectWillChange.send()
                self.bannerText = InterfaceMessage(
                    "Layout changed. Choose Restore All to finish recovery.",
                    "恢复期间布局有变化，请再次点「恢复所有屏幕」。")
                return
            }
            self.sleepSession = nil
            if failed > 0 || skipped > 0 {
                self.bannerText = InterfaceMessage(
                    "Brightness recovery · Skipped \(skipped) · Unconfirmed \(failed)",
                    "亮度恢复 · 跳过 \(skipped) 块 · 未确认 \(failed) 块")
            } else {
                self.bannerText = InterfaceMessage("Sleep Mode ended · ", "已退出睡眠模式 · ") + options.recovery.caption
            }
        }
    }
}
