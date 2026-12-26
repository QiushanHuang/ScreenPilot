import AppKit
import DisplayCore
import SwiftUI

extension AppDelegate {
    // Unmapped displays have a transient key based on a recyclable system
    // number. Neither a matching name nor that key can rebind a menu action.
    private struct MenuTarget {
        weak var display: DisplayModel?
        let generation: UUID
        let disconnected: Bool
        var preference: BrightnessPreference?
    }

    private struct OutputPreview {
        let lease: URL
        let deadline: Date
        let stopped: Set<String>
    }

    private func target(_ item: NSMenuItem) -> DisplayModel? {
        guard let saved = item.representedObject as? MenuTarget, saved.generation == store.generation,
            let display = saved.display, saved.disconnected == display.isDisconnected,
            store.displays.contains(where: { $0 === display })
        else { return nil }
        return display
    }

    @objc func blackoutMenu(_ item: NSMenuItem) {
        guard let display = target(item), !display.isDisconnected, !store.scanning,
            !store.connectionBusy, !display.shade.blackedOut
        else { return }
        store.blackout(display)
    }

    @objc func restoreMenu(_ item: NSMenuItem) {
        guard let display = target(item) else { return }
        if display.isDisconnected {
            guard !store.connectionBusy, !store.hostSwitchBusy else { return }
            Task {
                guard target(item) === display, !store.hostSwitchBusy else { return }
                _ = await store.restoreDisconnected(display)
            }
        } else if display.shade.blackedOut {
            store.restore(display)
        }
    }

    @objc func switchWindowsMenu(_ item: NSMenuItem) {
        guard let display = target(item), store.canSwitchToWindows(display, disconnect: hostMode == .disconnect) else {
            return
        }
        Task {
            guard target(item) === display else { return }
            await store.switchToWindows(display, mode: hostMode)
        }
    }

    @objc func switchMacMenu(_ item: NSMenuItem) {
        guard let display = target(item), store.canSwitchToMac(display) else { return }
        Task {
            guard target(item) === display else { return }
            await store.switchToMac(display)
        }
    }

    @objc func sceneMenu(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID, let scene = store.scenes.first(where: { $0.id == id }) else {
            return
        }
        store.apply(scene)
    }

    private var hostMode: HostLayoutMode {
        HostLayoutMode(rawValue: UserDefaults.standard.string(forKey: "host.layoutMode") ?? "") ?? .keep
    }

    func sliderGroups(at point: CGPoint) -> [[DisplayModel]] {
        let live = store.liveDisplays.filter { !$0.menuChannels(store.controls).isEmpty }
        switch store.controls.menuLayout {
        case .individual:
            return live.sorted {
                if $0.builtIn != $1.builtIn { return !$0.builtIn }
                return $0.number < $1.number
            }.map { [$0] }
        case .current:
            return live.first(where: { $0.frame.contains(point) }).map { [[$0]] } ?? []
        case .merged:
            return live.isEmpty ? [] : [live]
        }
    }

    @objc func changeBrightnessRoute(_ item: NSMenuItem) {
        guard let choice = (item.representedObject as? MenuTarget)?.preference,
            let display = target(item), !display.isDisconnected
        else { return }
        store.chooseBrightness(choice, for: display)
    }

    private func routeMenu(_ devices: [DisplayModel]) -> NSMenuItem {
        let root = NSMenuItem(title: "亮度方式", action: nil, keyEquivalent: "")
        root.image = NSImage(systemSymbolName: "sun.max", accessibilityDescription: nil)
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for d in devices {
            let automatic = BrightnessPreference.automatic.resolve(
                hasHardware: d.hardwareAvailable, appleControl: d.appleControl, hdrEnabled: d.hdrEnabled)
            submenu.addItem(.sectionHeader(title: "\(d.title) · \(d.menuMethod)"))
            for option in BrightnessPreference.allCases {
                let title = option == .automatic ? "自动（\(automatic == .hardware ? "硬件背光" : "软件调暗")）" : option.title
                let action = submenu.addItem(
                    withTitle: title, action: #selector(changeBrightnessRoute(_:)), keyEquivalent: "")
                action.representedObject = MenuTarget(
                    display: d, generation: store.generation, disconnected: false, preference: option)
                action.target = self
                action.state = d.brightnessPreference == option ? .on : .off
                action.isEnabled = !d.busy && !store.hostSwitchBusy && store.canAdjust(.brightness, on: d)
                action.toolTip = d.brightnessHelp
            }
        }
        root.submenu = submenu
        return root
    }

    func menuDidClose(_ menu: NSMenu) {
        menuCards.close(menu)
    }

    @objc func keepOutputMenu(_ item: NSMenuItem) {
        guard let preview = item.representedObject as? OutputPreview,
            store.connectionPreview, !store.connectionBusy, !store.hostSwitchBusy,
            preview.lease == store.connection.lease, preview.stopped == store.connectionUUIDs,
            preview.deadline == store.connection.deadline, preview.deadline > Date()
        else { return }
        store.keepDisconnected()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        @discardableResult
        func command(
            _ title: String, _ action: Selector, image: String? = nil,
            display: DisplayModel? = nil, enabled: Bool = true, in parent: NSMenu? = nil
        ) -> NSMenuItem {
            let item = (parent ?? menu).addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            if let display {
                item.representedObject = MenuTarget(
                    display: display, generation: store.generation,
                    disconnected: display.isDisconnected)
            }
            if let image { item.image = NSImage(systemSymbolName: image, accessibilityDescription: nil) }
            return item
        }

        func section(_ title: String, _ image: String) -> NSMenu {
            let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            root.image = NSImage(systemSymbolName: image, accessibilityDescription: nil)
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            root.submenu = submenu
            menu.addItem(root)
            return submenu
        }

        func recovery() {
            let restore = command("恢复所有屏幕", #selector(restoreAll), image: "arrow.counterclockwise")
            if store.recoveryShortcutAvailable {
                restore.keyEquivalent = "r"
                restore.keyEquivalentModifierMask = [.control, .command, .option]
            }
        }

        let paused = store.displays.filter { $0.isDisconnected || $0.shade.blackedOut }
        let needsRecovery = !paused.isEmpty || store.connectionRecoveryFailed || !store.connectionUUIDs.isEmpty
        if needsRecovery {
            recovery()
            if store.connectionPreview, let lease = store.connection.lease, let deadline = store.connection.deadline {
                let keep = command(
                    "保持停止输出", #selector(keepOutputMenu(_:)), image: "pause.circle",
                    enabled: !store.connectionBusy && !store.hostSwitchBusy && deadline > Date())
                keep.representedObject = OutputPreview(lease: lease, deadline: deadline, stopped: store.connectionUUIDs)
                keep.toolTip = "取消这次停止输出的倒计时，之后手动恢复"
            }
            for d in paused {
                command(
                    (d.isDisconnected ? "恢复输出" : "恢复画面") + " · \(d.number) · \(d.title.prefix(30))",
                    #selector(restoreMenu(_:)), image: d.isDisconnected ? "display" : "sun.max", display: d,
                    enabled: !d.isDisconnected || (!store.connectionBusy && !store.hostSwitchBusy))
            }
            menu.addItem(.separator())
        }

        let groups = sliderGroups(at: NSEvent.mouseLocation)
        menuCards.populate(menu, store: store, groups: groups)
        if !groups.isEmpty { menu.addItem(.separator()) }
        command("打开屏幕管家", #selector(showWindow), image: "display.2")
        if !needsRecovery { recovery() }
        let adjustable = groups.joined().filter {
            $0.hardwareAvailable && store.controls.visible(.brightness, apple: $0.appleControl)
                && $0.available(.brightness)
        }
        if !adjustable.isEmpty { menu.addItem(routeMenu(adjustable)) }
        let active = store.liveDisplays.filter { !$0.shade.blackedOut }
        if !active.isEmpty {
            let blackout = section("单屏黑屏", "moon")
            blackout.addItem(.sectionHeader(title: "保留桌面 · 预览 12 秒 · 点击黑屏可恢复"))
            for d in active {
                command(
                    "黑屏 · \(d.number) · \(d.title.prefix(30))", #selector(blackoutMenu(_:)),
                    image: d.builtIn ? "laptopcomputer" : "display", display: d,
                    enabled: !store.scanning && !store.connectionBusy, in: blackout)
            }
        }
        command(
            "识别屏幕", #selector(identify), image: "number.square", enabled: !store.liveDisplays.isEmpty && !store.scanning
        )

        let shared = store.sharedDisplays
        if !shared.isEmpty {
            let hosts = section("主机切换", "arrow.left.arrow.right")
            let disconnect = hostMode == .disconnect
            for d in shared {
                hosts.addItem(.sectionHeader(title: "\(d.number) · \(d.title.prefix(30))"))
                command(
                    "切到 Windows · HDMI 2", #selector(switchWindowsMenu(_:)), image: "desktopcomputer",
                    display: d, enabled: store.canSwitchToWindows(d, disconnect: disconnect), in: hosts
                ).toolTip = disconnect ? "切换后停止这块屏幕的 Mac 输出" : "切换后保留 Mac 桌面"
                command(
                    "切回 Mac · HDMI 1", #selector(switchMacMenu(_:)), image: "laptopcomputer",
                    display: d, enabled: store.canSwitchToMac(d), in: hosts)
            }
        }

        if store.displays.contains(where: \.builtIn) {
            menu.addItem(.separator())
            if store.displays.contains(where: { !$0.builtIn }) {
                let recovery = store.outputRecovery.automaticallyRestores ? "15 秒后恢复输出" : "手动恢复"
                command(
                    "仅用内置屏 · " + recovery, #selector(internalOnlyMenu), image: "laptopcomputer",
                    enabled: store.canUseOnlyBuiltIn)
            }
            command("睡眠模式 · 内置屏约 6%", #selector(sleepMenu), image: "moon.stars", enabled: store.canUseSleep)
        }
        if !store.outputPresets.isEmpty || !store.scenes.isEmpty {
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            if !store.outputPresets.isEmpty {
                submenu.addItem(.sectionHeader(title: "停止输出"))
                for preset in store.outputPresets {
                    let detail = preset.recovery.automaticallyRestores ? "15 秒后恢复" : "手动恢复"
                    let item = submenu.addItem(
                        withTitle: "\(preset.name) · \(detail)", action: #selector(outputPresetMenu(_:)),
                        keyEquivalent: "")
                    item.target = self
                    item.representedObject = preset.id.uuidString
                    item.isEnabled = !store.outputBusy && (try? store.pendingTargets(preset).isEmpty) == false
                }
            }
            if !store.scenes.isEmpty {
                submenu.addItem(.sectionHeader(title: "亮度与黑屏"))
                for scene in store.scenes {
                    let item = submenu.addItem(
                        withTitle: scene.name, action: #selector(sceneMenu(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = scene.id
                    item.isEnabled = !store.outputBusy && !store.applicableEntries(in: scene).isEmpty
                }
            }
            let presets = NSMenuItem(title: "预设与场景", action: nil, keyEquivalent: "")
            presets.image = NSImage(systemSymbolName: "square.stack.3d.up", accessibilityDescription: nil)
            presets.submenu = submenu
            menu.addItem(presets)
        }
        switch store.controls.style {
        case .text:
            menu.addItem(.separator())
            command("设置…", #selector(openControlPreferences), image: "gearshape").keyEquivalent = ","
            command("检查更新…", #selector(checkUpdates), image: "arrow.down.circle")
            command("退出并恢复屏幕", #selector(quit)).keyEquivalent = "q"
        case .icons:
            menu.addItem(.separator())
            let actions = NSMenuItem()
            let view = NSHostingView(
                rootView: FooterActions(
                    settings: { [weak self, weak menu] in
                        menu?.cancelTracking()
                        self?.openControlPreferences()
                    },
                    updates: { [weak self, weak menu] in
                        menu?.cancelTracking()
                        self?.checkUpdates()
                    },
                    quit: { [weak self, weak menu] in
                        menu?.cancelTracking()
                        self?.quit()
                    }
                ))
            view.frame.size = NSSize(width: 312, height: 37)
            actions.view = view
            menu.addItem(actions)
        case .hidden: break
        }
    }
}

private struct FooterActions: View {
    let settings: () -> Void
    let updates: () -> Void
    let quit: () -> Void

    var body: some View {
        HStack(spacing: 15) {
            item("设置", "gearshape", settings)
            item("检查更新", "arrow.down.circle", updates)
            Spacer()
            item("退出并恢复屏幕", "power", quit)
        }.padding(.horizontal, 14)
    }

    private func item(_ name: String, _ symbol: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol).font(.system(size: 15)).frame(width: 28, height: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
}
