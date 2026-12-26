import AppKit
import DisplayCore
import SwiftUI
import XCTest

@testable import ScreenPilot

/// Read only the fixture window's accessibility tree. The view must update in
/// place when the language changes, without replacing its store or its host.
@MainActor final class PanelLanguageTests: XCTestCase {
    // macOS 15 can expose the name on an enclosing group, as a title or as help.
    // SwiftUI nodes do not always declare full NSAccessibility conformance.
    private func names(_ node: AnyObject, depth: Int = 0) -> [String] {
        guard depth < 30 else { return [] }
        let own = [node.accessibilityLabel?(), node.accessibilityTitle?(), node.accessibilityHelp?()]
        let children: [Any] = node.accessibilityChildren?() ?? []
        return own.compactMap { $0 } + children.flatMap { names($0 as AnyObject, depth: depth + 1) }
    }

    private func check(_ view: some View, _ english: String, _ chinese: String) async throws {
        let prefs = try XCTUnwrap(UserDefaults(suiteName: "test.screenpilot." + UUID().uuidString))
        let panel = view.environment(\.accessibilityEnabled, true).defaultAppStorage(prefs)
        let window = AppDelegate.workspaceWindow(size: CGSize(width: 760, height: 840), content: panel)
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        for language in [InterfaceLanguage.english, .simplifiedChinese, .english] {
            L10n.use(language)
            let expected = language == .english ? english : chinese
            let previous = language == .english ? chinese : english
            let deadline = ProcessInfo.processInfo.systemUptime + 2
            var labels: [String]
            repeat {
                host.layoutSubtreeIfNeeded()
                labels = names(host)
                if labels.contains(where: { $0.contains(expected) })
                    && !labels.contains(where: { $0.contains(previous) })
                {
                    break
                }
                try await Task.sleep(for: .milliseconds(40))
            } while ProcessInfo.processInfo.systemUptime < deadline
            XCTAssertTrue(labels.contains { $0.contains(expected) }, "Missing \(expected)")
            XCTAssertFalse(labels.contains { $0.contains(previous) }, "Stale \(previous)")
            XCTAssertFalse(window.isVisible)
        }
    }

    func testLivePanelLanguageSwitch() async throws {
        guard ProcessInfo.processInfo.environment["SCREENPILOT_SNAPSHOT_DIR"] != nil else {
            throw XCTSkip("Set SCREENPILOT_SNAPSHOT_DIR to test offscreen panel language changes.")
        }
        _ = NSApplication.shared
        let original = L10n.preference
        defer { L10n.use(original) }
        let store = ControlFixture.make()
        let display = store.displays[1]
        let alias = "书房 · Studio (2)"
        display.alias = alias
        let bridge = store.windowsBridge
        try await check(MenuPreferencesPanel(store: store), "Show percentages", "显示百分比")
        try await check(
            KeyboardPreferencesPanel(store: store, mediaKeys: store.mediaKeys, audio: store.audio),
            "Check media key permissions again", "重新检查媒体键权限")
        try await check(DisplayTuningPanel(store: store), "Identify Displays", "识别屏幕")
        try await check(NetworkDiagnosticsPanel(bridge: bridge), "Pause LAN Link", "暂停局域网联动")
        try await check(WindowsBridgePanel(bridge: bridge), "Save Pairing", "保存配对")
        try await check(
            USBSettingsPanel(automation: store.inputAutomation, bridge: bridge, mapped: true, windowVisible: false),
            "Shared keyboard", "共享键盘")
        try await check(HostPanel(store: store, navigation: AppNavigation()), "Pair Windows", "配对 Windows")
        try await check(OutputPresetPanel(store: store), "New Preset", "新建预设")
        try await check(
            TuningEditor(store: store, display: display, audio: store.audio, expanded: true),
            "Apply Settings", "应用设置")
        XCTAssertEqual(display.alias, alias)
    }
}
