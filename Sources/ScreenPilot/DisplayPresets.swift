import AppKit
import DisplayCore

extension DisplayStore {
    func pendingTargets(_ preset: OutputPreset) throws -> [DeviceKey] {
        try preset.pending(known: displays.map(\.key), stopped: connectionUUIDs)
    }

    @discardableResult
    func saveOutputPreset(
        name: String, targets: Set<OutputTarget>, recovery: OutputRecoveryMode, replacing id: UUID? = nil
    ) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !outputBusy, !trimmed.isEmpty, !targets.isEmpty else { return false }
        let selected = displays.filter { targets.contains(OutputTarget($0.key)) }
        guard selected.count == targets.count else {
            banner = "部分屏幕已不在列表中，请重新选择"
            return false
        }
        var preset = OutputPreset(
            name: trimmed, targets: selected.map { OutputTarget(uuid: $0.key.uuid, location: $0.key.location) },
            recovery: recovery)
        do { _ = try pendingTargets(preset) } catch {
            banner = error.localizedDescription
            return false
        }
        if let id {
            guard let index = outputPresets.firstIndex(where: { $0.id == id }) else {
                banner = "预设已被删除，请重新新建"
                return false
            }
            preset.id = id
            outputPresets[index] = preset
        } else {
            outputPresets.append(preset)
        }
        persistOutputPresets()
        return true
    }
    func deleteOutputPreset(_ id: UUID) {
        outputPresets.removeAll { $0.id == id }
        persistOutputPresets()
    }
    private func persistOutputPresets() {
        if let data = try? JSONEncoder().encode(outputPresets) { defaults?.set(data, forKey: "output.presets") }
    }
    func onlyBuiltIn(sleep: Bool = false) async {
        let session = controlSession
        guard !scanning, !connectionBusy, !hostSwitchBusy, !connectionRecoveryFailed else {
            banner = connectionRecoveryFailed ? "请先恢复显示布局" : "显示器操作进行中，请稍后重试"
            return
        }
        guard let panel = displays.first(where: { $0.builtIn && !$0.isDisconnected }) else {
            banner = "内置屏未在输出，请先打开内置屏"
            return
        }
        guard !sleep || panel.tuning.brightness.enabled else {
            banner = "请先在逐屏控制中允许调整内置屏亮度"
            return
        }
        let external = displays.filter { !$0.builtIn && !$0.isDisconnected }.map(\.key)
        let plan = InternalOnlyPlan(external: external, live: liveKeys)
        let recovery: OutputRecoveryMode = sleep ? .manual : outputRecovery
        if !plan.targets.isEmpty {
            guard await runOutputPreset(OutputPreset(name: "仅用内置屏", targets: plan.targets, recovery: recovery)) else {
                return
            }
        } else if sleep && connectionPreview {
            keepDisconnected()
            guard !connectionPreview, !connectionBusy else { return }
        }
        guard session == controlSession else { return }
        hostSwitchBusy = true
        defer { hostSwitchBusy = false }
        // Screen changes clear overlays and cancel queued brightness writes.
        if !plan.targets.isEmpty { try? await Task.sleep(nanoseconds: 500_000_000) }
        for _ in 0..<150 where scanning && session == controlSession { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard session == controlSession, !Task.isCancelled else { return }
        guard !scanning, !connectionBusy, !connectionRecoveryFailed,
            let current = displays.first(where: { $0.key == panel.key && $0.builtIn && !$0.isDisconnected }),
            CGDisplayIsActive(current.id) != 0,
            external.filter({ !plan.overlays.contains($0) }).allSatisfy({ CGDisplayIsActive($0.id) == 0 })
        else {
            banner = "屏幕布局未稳定或外屏仍在输出，请重新检测"
            return
        }
        restore(current)
        var covered = 0
        for d in displays where !d.builtIn && !d.isDisconnected && plan.overlays.contains(d.key) {
            if !d.shade.blackedOut { blackout(d) }
            if recovery == .manual { keepBlackout(d) }
            covered += 1
        }
        let detail = covered > 0 ? " · 其中 \(covered) 块仅软件黑屏" : ""
        banner = (external.isEmpty ? "当前已仅使用内置屏" : "已处理 \(external.count) 块外屏") + detail
        guard sleep else { return }
        if current.hardwareAvailable && ControlPolicy.canWrite(current.key, among: liveKeys) {
            selectMode(.hardware, for: current)
            setBrightness(InternalOnlyPlan.sleepPercent, for: current)
            await waitForBrightness(current)
            guard session == controlSession else { return }
            guard current.error == nil, abs(current.brightness - InternalOnlyPlan.sleepPercent) < 1,
                abs((current.hardwarePercent ?? 100) - InternalOnlyPlan.sleepPercent) < 1
            else {
                banner = "内置屏亮度未确认，请检查亮度设置"
                return
            }
            banner = "睡眠模式 · 内置屏亮度约 6%" + detail
        } else {
            selectMode(.software, for: current)
            setBrightness(InternalOnlyPlan.sleepPercent, for: current)
            banner = "睡眠模式 · 内置屏仅软件调暗" + detail
        }
    }
    func applyOutputPreset(_ preset: OutputPreset) async {
        _ = await runOutputPreset(preset)
    }
    private func runOutputPreset(_ preset: OutputPreset) async -> Bool {
        guard !scanning, !connectionBusy, !hostSwitchBusy, !connectionRecoveryFailed else {
            banner = "显示器操作进行中，请稍后执行预设"
            return false
        }
        let session = controlSession
        var changedOutput = false
        let priorPreview = connectionPreview
        do {
            let keys = try pendingTargets(preset)
            guard !keys.isEmpty else {
                banner = "预设中的屏幕已经停止输出"
                return false
            }
            hostSwitchBusy = true
            defer { hostSwitchBusy = false }
            var done = 0
            for key in keys {
                for _ in 0..<100 where scanning && session == controlSession {
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                guard session == controlSession else { return false }
                guard !scanning,
                    let display = displays.first(where: { $0.key.uuid == key.uuid && $0.key.location == key.location }),
                    !display.isDisconnected
                else { throw BridgeFailure("屏幕状态发生变化，已停止继续执行") }
                await disconnect(display, fromHost: true, recovery: .manual)
                guard session == controlSession else { return false }
                guard connectionUUIDs.contains(key.uuid), display.error == nil else {
                    throw BridgeFailure(display.error ?? "停止输出未完成")
                }
                changedOutput = true
                done += 1
                banner = "正在执行预设：已停止 \(done) / \(keys.count) 块屏幕"
            }
            try connection.setRecovery(preset.recovery)
            connectionPreview = preset.recovery.automaticallyRestores
            banner = "预设「\(preset.name)」已执行 · \(done) 块屏幕停止输出" + (connectionPreview ? " · 15 秒后恢复" : " · 手动恢复")
            return true
        } catch {
            if changedOutput, priorPreview || preset.recovery.automaticallyRestores, !connectionUUIDs.isEmpty,
                !connectionPreview
            {
                restoreLease()
            }
            banner = "预设未全部完成：" + error.localizedDescription
            return false
        }
    }

    var sceneDisplays: [DisplayModel] {
        let live = liveKeys
        return displays.filter { !$0.isDisconnected && !$0.probing && ControlPolicy.canWrite($0.key, among: live) }
    }

    @discardableResult func saveScene(name: String) -> Bool {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !outputBusy else { return false }
        let entries = sceneDisplays.map {
            SceneEntry(
                uuid: $0.key.uuid, location: $0.key.location, brightness: $0.brightness,
                mode: $0.mode, blackedOut: $0.shade.blackedOut)
        }
        guard !entries.isEmpty else {
            banner = "没有可确认身份的屏幕"
            return false
        }
        scenes.append(DisplayScene(name: String(cleaned.prefix(40)), entries: entries))
        persistScenes()
        return true
    }

    func deleteScene(_ id: UUID) {
        scenes.removeAll { $0.id == id }
        persistScenes()
    }
    private func persistScenes() {
        if let data = try? JSONEncoder().encode(scenes) { defaults?.set(data, forKey: "scenes") }
    }
    func applicableEntries(in scene: DisplayScene) -> [(SceneEntry, DisplayModel)] {
        let live = liveKeys
        return scene.entries.compactMap { entry in
            guard let key = entry.applies(to: live), let display = displays.first(where: { $0.key == key }),
                !display.commandBusy, !display.probing,
                entry.mode != .hardware || display.hardwareAvailable
            else { return nil }
            return (entry, display)
        }
    }

    func apply(_ scene: DisplayScene) {
        guard !outputBusy else { return }
        let matched = applicableEntries(in: scene)
        let skipped = scene.entries.count - matched.count
        for (entry, d) in matched {
            // A recorded DDC level should not silently bypass HDR compatibility
            // or a user's explicit software override on this connection.
            let effective: BrightnessMode =
                entry.mode == .hardware && d.preferredMode == .software ? .software : entry.mode
            selectMode(effective, for: d)
            setBrightness(entry.brightness, for: d)
            if entry.blackedOut && !d.shade.blackedOut { blackout(d) } else if !entry.blackedOut { restore(d) }
        }
        let count = scene.entries.count - skipped
        banner =
            count == 0 ? "没有匹配的屏幕，未应用场景" : "已请求应用「\(scene.name)」" + (skipped > 0 ? " · 已跳过 \(skipped) 块不可用的屏幕" : "")
    }
}
