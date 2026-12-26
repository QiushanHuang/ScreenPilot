import AppKit
import DisplayCore
import Foundation

extension AppDelegate {
    var menuIsVisible: Bool {
        switch store.controls.presence {
        case .always: return true
        case .hidden: return false
        case .available:
            return store.connectionRecoveryFailed || !store.connectionUUIDs.isEmpty
                || store.displays.contains {
                    $0.shade.blackedOut || !$0.menuChannels(store.controls).isEmpty
                }
        }
    }

    func updateMenuVisibility() {
        let show = menuIsVisible
        if statusItem?.isVisible != show { statusItem?.isVisible = show }
        applyDockAppearance()
    }

    func startControlServices() {
        let controllerID = "app.monitorcontrol.MonitorControl"
        store.mediaKeys.onKey = { [weak store] key, flags in store?.handleKey(key, flags: flags) == true }
        store.mediaKeys.onShortcut = { [weak store] key in store?.handleKey(key, flags: [], custom: true) == true }
        store.nativeObserver.onChange = { [weak store] id, value in store?.nativeChanged(id: id, percent: value) }
        store.audio.start()
        store.controlsDidChange = { [weak self] previous in
            guard let self else { return }
            let current = self.store.controls
            if current.brightnessKeys != previous.brightnessKeys || current.volumeKeys != previous.volumeKeys
                || current.alternateKeys != previous.alternateKeys || current.shortcuts != previous.shortcuts
            {
                self.store.configureKeys()
            }
            self.updateMenuVisibility()
            if (current.needsVolume && !previous.needsVolume) || (current.needsContrast && !previous.needsContrast) {
                self.store.requestAdditionalReadings()
            }
        }
        store.availabilityDidChange = { [weak self] in
            guard let self else { return }
            self.updateMenuVisibility()
            if !self.store.scanning { self.store.updateNativeObservation() }
        }
        func peerIsRunning() -> Bool {
            !NSRunningApplication.runningApplications(withBundleIdentifier: controllerID).isEmpty
        }
        store.competingController = peerIsRunning()
        store.configureKeys()
        let center = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            let token = center.addObserver(forName: event, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                    app.bundleIdentifier == controllerID
                else { return }
                Task { @MainActor in
                    guard let self else { return }
                    self.store.competingController = !NSRunningApplication.runningApplications(
                        withBundleIdentifier: controllerID
                    ).isEmpty
                    self.store.configureKeys()
                    self.store.updateNativeObservation()
                }
            }
            workspaceObservation.append(token)
        }
        updateMenuVisibility()
    }

    func stopControlServices() {
        workspaceObservation.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservation.removeAll()
        store.controlsDidChange = nil
        store.availabilityDidChange = nil
        store.mediaKeys.stop()
        store.audio.stop()
        store.nativeObserver.stop()
        store.hud.dismiss()
        store.refreshChannelsTask?.cancel()
    }

    @objc func checkUpdates() { updater.check() }

    @objc func openControlPreferences() {
        navigation.settings(.menu)
        showWindow()
    }
}

extension DisplayStore {
    func requestAdditionalReadings() {
        guard defaults != nil else { return }
        refreshChannelsTask?.cancel()
        refreshChannelsTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard let self else { return }
            let epoch = self.generation
            for d in self.liveDisplays where !d.builtIn && d.tuning.ddcEnabled && d.tuning.readAttempts > 0 {
                guard !Task.isCancelled, self.generation == epoch else { return }
                let missingVolume = self.controls.needsVolume && d.tuning.volume.enabled && d.readings[.volume] == nil
                let missingContrast =
                    self.controls.needsContrast && d.tuning.contrast.enabled && d.readings[.contrast] == nil
                if missingVolume || missingContrast { await self.inspectDisplay(d, manual: false) }
            }
        }
    }
}

/// Checks only on an explicit menu action. Downloads and installation stay
/// separate from the check, and the destination is always the project page.
@MainActor final class UpdateChecker {
    private var checking = false
    private let releases = URL(string: "https://github.com/QiushanHuang/ScreenPilot/releases")!
    private struct Release: Decodable { let tag_name: String }

    static func version(_ tag: String) -> [Int]? {
        let text = tag.first == "v" ? tag.dropFirst() : tag[...]
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let values = parts.compactMap { part -> Int? in
            guard (1...8).contains(part.count), part.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            return Int(part)
        }
        return values.count == 3 ? values : nil
    }

    func check() {
        guard !checking else { return }
        checking = true
        Task {
            defer { checking = false }
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 8
            config.timeoutIntervalForResource = 12
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }
            let alert = NSAlert()
            let local = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
            do {
                let target = URL(string: "https://api.github.com/repos/QiushanHuang/ScreenPilot/releases/latest")!
                let (data, response) = try await session.data(from: target)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                let latest = try JSONDecoder().decode(Release.self, from: data).tag_name
                guard let a = Self.version(local), let b = Self.version(latest) else {
                    throw URLError(.cannotParseResponse)
                }
                alert.messageText =
                    a.lexicographicallyPrecedes(b)
                    ? L("Update Available", "有可用更新") : L("You’re Up to Date", "没有更新的公开版本")
                alert.informativeText = L(
                    "Installed \(local)  ·  Latest \(latest)", "当前版本 \(local)  ·  最新公开版本 \(latest)")
            } catch {
                alert.messageText = L("Couldn’t Check for Updates", "未能检查更新")
                alert.informativeText = L("Try again later or view releases in your browser.", "请稍后重试，或在浏览器中查看公开发布记录。")
            }
            alert.addButton(withTitle: L("OK", "好"))
            alert.addButton(withTitle: L("View Releases…", "查看发布记录…"))
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(releases) }
        }
    }
}
