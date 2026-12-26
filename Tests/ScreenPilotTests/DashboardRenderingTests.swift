import AppKit
import DisplayCore
import SwiftUI
import XCTest

@testable import ScreenPilot

/// Opt-in offscreen rendering of production views. The fixture has no HID
/// observer, network task, physical brightness helper, or real overlay windows.
@MainActor final class DashboardRenderingTests: XCTestCase {
    func testRenderWorkspace() async throws {
        guard let folder = ProcessInfo.processInfo.environment["SCREENPILOT_SNAPSHOT_DIR"] else {
            throw XCTSkip("Set SCREENPILOT_SNAPSHOT_DIR to render the local fixture")
        }
        let preference = L10n.preference
        defer { L10n.use(preference) }
        for language in [InterfaceLanguage.simplifiedChinese, .english] {
            L10n.use(language)
            let root = URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(language.rawValue)
            try await renderWorkspace(at: root)
        }
    }

    private func renderWorkspace(at root: URL) async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let size = CGSize(width: 1180, height: 820)
        let small = CGSize(width: 760, height: 540)
        let nav = AppNavigation()
        let store = WorkspaceFixture.make()
        if L10n.isEnglish {
            store.displays[1].alias = "Studio · Work"
            store.displays[2].alias = "Reading"
        }
        let prefs = UserDefaults(suiteName: "test.screenpilot." + UUID().uuidString)!
        prefs.register(defaults: ["appearance.mode": "system"])
        let view = Dashboard(store: store, navigation: nav).defaultAppStorage(prefs)
        try await render(view, size, "displays", root)
        try await render(view, CGSize(width: 1140, height: 800), "window", root, titled: true)
        try await render(
            BrightnessControl(display: store.displays[1], store: store, quick: true)
                .padding(.horizontal, 16).tint(AppPalette.accent), CGSize(width: 306, height: 58), "quick", root)
        try await render(view, size, "dark", root, dark: true)
        try await render(view, small, "narrow", root)
        try await render(view, CGSize(width: 920, height: 680), "laptop", root, titled: true)
        try await render(Dashboard(store: WorkspaceFixture.make(count: 1), navigation: nav), size, "single", root)

        nav.page = .presets
        try await render(view, size, "presets-empty", root)
        XCTAssertTrue(
            store.saveOutputPreset(
                name: L("Laptop workspace", "只保留内置屏"),
                targets: Set(store.displays.dropFirst().map { OutputTarget($0.key) }),
                recovery: .preview))
        XCTAssertTrue(store.saveScene(name: L("Evening reading", "夜间阅读")))
        try await render(view, size, "presets", root)
        try await render(
            PresetEditor(store: store, preset: store.outputPresets[0]), CGSize(width: 510, height: 420), "editor", root)
        try await render(SceneEditor(store: store), CGSize(width: 456, height: 310), "scene", root)

        nav.page = .hosts
        try await render(view, small, "hosts", root)
        try await render(
            Dashboard(store: WorkspaceFixture.make(mapped: false), navigation: nav), size, "hosts-empty", root)
        nav.settings(.general)
        try await render(view, size, "settings", root)
        try await render(view, small, "general-small", root)
        nav.settings(.pairing)
        store.inputAutomation.inventory.devices = [
            USBInputDevice(id: "1234", label: L("Keyboard · Test device", "有线键盘 · 测试设备"), keyboard: true)
        ]
        try await render(view, size, "pairing", root)
        try await render(view, small, "pairing-narrow", root)
        nav.settings(.diagnostics)
        try await render(view, small, "diagnostics", root, dark: true)

        nav.page = .displays
        let stopped = store.displays[1]
        stopped.stoppedInputs = store.verifiedInputs(for: stopped)
        stopped.isDisconnected = true
        store.connectionUUIDs = [stopped.key.uuid]
        store.displays[0].alias = "名字非常长的同型号显示器（笔记本内置屏幕）"
        store.blackout(store.displays[2])
        try await render(view, size, "recovery", root, dark: true)
        store.connectionRecoveryFailed = true
        stopped.error = "重新连接后未检测到此屏幕，请重试或检查线缆。"
        try await render(view, small, "failure", root)
        store.restoreAll(restoreDisconnected: false)
        try await renderControls(root, prefs: prefs)
    }

    private func renderControls(_ root: URL, prefs: UserDefaults) async throws {
        let store = ControlFixture.make()
        store.displays[3].hdrEnabled = true
        store.chooseBrightness(.automatic, for: store.displays[3])
        let nav = AppNavigation()
        let content = Dashboard(store: store, navigation: nav).defaultAppStorage(prefs)
        let size = CGSize(width: 1140, height: 800)
        try await render(content, size, "four-screens", root, titled: true)
        try await render(content, CGSize(width: 760, height: 540), "four-small", root, titled: true)
        try await render(content, size, "four-dark", root, dark: true, titled: true)
        try await render(content, CGSize(width: 872, height: 645), "four-breakpoint", root, titled: true)
        try await render(content, CGSize(width: 920, height: 680), "four-laptop", root, titled: true)
        let owner = AppDelegate(store: store)
        let groups = owner.sliderGroups(at: .zero)
        let preview = VStack(spacing: 0) {
            ForEach(groups.indices, id: \.self) { i in
                let channels = groups[i][0].menuChannels(store.controls)
                MenuSliders(store: store, group: SliderGroup(groups[i]), channels: channels)
                    .frame(width: 312, height: MenuSliders.height(channels.count))
            }
        }
        let height = groups.reduce(CGFloat(0)) { $0 + MenuSliders.height($1[0].menuChannels(store.controls).count) }
        try await render(preview, CGSize(width: 312, height: height), "quick-controls", root)
        try await render(preview, CGSize(width: 312, height: height), "quick-dark", root, dark: true)
        store.controls.showContrast = true
        store.controls.menuLayout = .merged
        try await render(
            MenuSliders(store: store, group: SliderGroup(store.displays), channels: ControlChannel.allCases),
            CGSize(width: 312, height: MenuSliders.height(3)), "merged", root)
        store.controls.menuLayout = .individual
        for (category, name) in [
            (SettingsCategory.menu, "preferences"), (.keyboard, "keyboard"), (.displays, "tuning"), (.sleep, "sleep"),
        ] {
            nav.settings(category)
            try await render(content, size, name, root)
            try await render(content, CGSize(width: 1060, height: 640), "\(name)-breakpoint", root, dark: true)
            try await render(content, CGSize(width: 760, height: 540), "\(name)-small-window", root)
        }
        var options = SleepSettings()
        options.panel = .software
        options.level = 18
        options.external = .blackout
        options.recovery = .fixed
        options.restoredLevel = 72
        store.setSleepSettings(options)
        try await render(content, size, "sleep-custom", root)
        nav.page = .displays
        await store.onlyBuiltIn(sleep: true)
        try await render(content, size, "sleep-active", root, dark: true)
        store.restoreAll(resumeSleep: false)
        try await render(
            TuningEditor(store: store, display: store.displays[1], audio: store.audio, expanded: true),
            CGSize(width: 610, height: 704), "advanced", root)
        try await render(
            TuningEditor(store: store, display: store.displays[0], audio: store.audio),
            CGSize(width: 610, height: 266), "built-in", root, dark: true)
    }

    private func render<V: View>(
        _ content: V, _ size: CGSize, _ name: String, _ root: URL, dark: Bool = false, titled: Bool = false
    ) async throws {
        let rect = CGRect(origin: .zero, size: size)
        let window: NSWindow
        if titled {
            window = AppDelegate.workspaceWindow(size: size, content: content)
        } else {
            window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let host = NSHostingView(
                rootView: content.frame(width: size.width, height: size.height)
                    .background(AppPalette.canvas).environment(\.colorScheme, dark ? .dark : .light))
            host.frame = rect
            window.contentView = host
        }
        defer { window.close() }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = try XCTUnwrap(window.contentView)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        XCTAssertEqual(host.bounds.size, size)
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 2048)
        try png.write(to: root.appendingPathComponent(name + ".png"))
    }
}
