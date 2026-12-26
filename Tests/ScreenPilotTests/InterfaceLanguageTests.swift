import AppKit
import DisplayCore
import XCTest

@testable import ScreenPilot

@MainActor final class InterfaceLanguageTests: XCTestCase {
    func testSystemLanguageResolutionAndInvalidPreference() throws {
        XCTAssertEqual(InterfaceLanguage.system.resolved(preferredLanguages: ["zh-Hans-CN"]), .simplifiedChinese)
        XCTAssertEqual(InterfaceLanguage.system.resolved(preferredLanguages: ["zh_Hant_TW"]), .simplifiedChinese)
        XCTAssertEqual(InterfaceLanguage.system.resolved(preferredLanguages: ["de-DE", "en-GB", "zh"]), .english)
        XCTAssertEqual(InterfaceLanguage.system.resolved(preferredLanguages: ["de-DE"]), .english)
        XCTAssertEqual(InterfaceLanguage.english.resolved(preferredLanguages: ["zh-CN"]), .english)
        XCTAssertEqual(InterfaceLanguage.simplifiedChinese.resolved(preferredLanguages: ["en"]), .simplifiedChinese)
        let domain = "test.screenpilot.language." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { preferences.removePersistentDomain(forName: domain) }
        XCTAssertEqual(InterfaceLanguage.load(preferences), .system)
        preferences.set("fr", forKey: InterfaceLanguage.defaultsKey)
        XCTAssertEqual(InterfaceLanguage.load(preferences), .system)
        preferences.set(InterfaceLanguage.english.rawValue, forKey: InterfaceLanguage.defaultsKey)
        XCTAssertEqual(InterfaceLanguage.load(preferences), .english)
    }

    func testAppMenusNamesAndFeedbackSwitchWithoutChangingState() async throws {
        _ = NSApplication.shared
        let old = L10n.preference
        defer { L10n.use(old) }
        L10n.use(.simplifiedChinese)
        let store = ControlFixture.make()
        let app = AppDelegate(store: store)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let alias = "屏幕管家 · Work"
        let external = store.displays[1]
        external.alias = alias
        external.issueText = InterfaceMessage(error: HardwareFailure("Read failed", "读取失败"))
        let keys = store.displays.map(\.key)
        let levels = store.displays.map(\.brightness)
        let session = store.controlSession
        let generation = store.generation
        let paired = store.windowsBridge.pairingSession
        let automation = store.inputAutomation.session
        let setup = store.controls
        let name = "书房 · Study"
        XCTAssertTrue(store.saveScene(name: name))
        let scene = try XCTUnwrap(store.scenes.first?.id)
        var refreshed = 0
        store.languageDidChange = {
            refreshed += 1
            app.menuCards.discard()
        }
        defer { store.languageDidChange = nil }
        store.windowsBridge.statusText = InterfaceMessage("Paired", "已配对")
        store.inputAutomation.inventory.devices = [
            USBInputDevice(id: "demo", label: "A · 接口 1", keyboard: true, englishLabel: "A · Port 1")
        ]
        func switchTo(_ language: InterfaceLanguage) throws {
            let items = try XCTUnwrap(app.languageMenu().submenu?.items)
            XCTAssertEqual(items.count, 3)
            app.changeLanguage(try XCTUnwrap(items.first { $0.representedObject as? String == language.rawValue }))
            let active = app.languageMenu().submenu?.items.filter { $0.state == .on }
            XCTAssertEqual(active?.count, 1)
            XCTAssertEqual(active?.first?.representedObject as? String, language.rawValue)
        }

        for language in [InterfaceLanguage.english, .simplifiedChinese, .english] {
            try switchTo(language)
            let english = language == .english
            XCTAssertEqual(Page.displays.title, english ? "Displays" : "显示器")
            XCTAssertEqual(store.displays.first?.title, english ? "Built-in Display" : "内置显示屏")
            XCTAssertEqual(external.title, alias)
            XCTAssertEqual(external.error, english ? "Read failed" : "读取失败")
            XCTAssertEqual(store.windowsBridge.status, english ? "Paired" : "已配对")
            XCTAssertEqual(store.inputAutomation.inventory.devices[0].label, english ? "A · Port 1" : "A · 接口 1")
            app.menuNeedsUpdate(menu)
            let titles = menu.items.map(\.title)
            XCTAssertTrue(titles.contains(english ? "Restore All" : "恢复所有屏幕"))
            XCTAssertTrue(titles.contains(english ? "Sleep & Recovery…" : "睡眠与恢复…"))
            XCTAssertTrue(titles.contains(english ? "Sleep Mode · Built-in 6%" : "睡眠模式 · 内置屏 6%"))
            XCTAssertTrue(titles.contains(alias))
            XCTAssertTrue(menu.items.compactMap(\.submenu).contains(where: { $0.items.contains { $0.title == name } }))
            app.menuDidClose(menu)
        }
        try switchTo(.english)
        XCTAssertEqual(refreshed, 3)
        XCTAssertEqual(store.displays.map(\.key), keys)
        XCTAssertEqual(store.displays.map(\.brightness), levels)
        XCTAssertEqual(store.controlSession, session)
        XCTAssertEqual(store.generation, generation)
        XCTAssertEqual(store.windowsBridge.pairingSession, paired)
        XCTAssertEqual(store.inputAutomation.session, automation)
        XCTAssertEqual(store.scenes.first?.id, scene)
        XCTAssertEqual(store.controls, setup)
    }

    func testLanguageChangeDuringSleepPreservesCapturedLevels() async throws {
        let old = L10n.preference
        defer { L10n.use(old) }
        L10n.use(.english)
        let s = WorkspaceFixture.make(count: 1)
        s.sleepSettings.panel = .software
        s.sleepSettings.level = 32
        await s.onlyBuiltIn(sleep: true)
        let capture = try XCTUnwrap(s.sleepSession)
        s.setInterfaceLanguage(.simplifiedChinese)
        XCTAssertTrue(capture === s.sleepSession)
        XCTAssertEqual(s.displays[0].brightness, 32)
        XCTAssertEqual(capture.builtInLevel, 64)
        XCTAssertTrue(s.banner.contains("睡眠模式"))
        s.restoreAll()
        for _ in 0..<200 where s.sleepActive { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(s.sleepActive)
        XCTAssertEqual(s.displays[0].brightness, 64)
        s.setInterfaceLanguage(.english)
        XCTAssertTrue(s.banner.contains("Sleep Mode ended"))
    }
}
