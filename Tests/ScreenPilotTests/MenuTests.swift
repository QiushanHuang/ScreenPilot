import AppKit
import DisplayCore
import XCTest

@testable import ScreenPilot

@MainActor final class MenuTests: XCTestCase {
    func testQuickControlsAndRecoveryDoNotRetargetRemovedScreens() async throws {
        _ = NSApplication.shared
        let store = WorkspaceFixture.make()
        let app = AppDelegate(store: store)
        let menu = NSMenu()
        menu.autoenablesItems = false
        app.menuNeedsUpdate(menu)
        XCTAssertEqual(menu.items.compactMap(\.view).count, 3)
        XCTAssertTrue(menu.items.contains { $0.title == "恢复所有屏幕" && $0.isEnabled })
        let dim = try XCTUnwrap(menu.items.first { $0.title == "单屏黑屏" }?.submenu)
        let command = try XCTUnwrap(dim.items.first { $0.title.hasPrefix("黑屏") })
        app.blackoutMenu(command)
        XCTAssertTrue(store.displays[0].preview)
        app.menuNeedsUpdate(menu)
        XCTAssertEqual(menu.items.compactMap(\.view).count, 2)
        let restore = try XCTUnwrap(menu.items.first { $0.title.hasPrefix("恢复画面") })
        store.restore(store.displays[0])
        app.restoreMenu(restore)
        XCTAssertFalse(store.displays[0].shade.blackedOut, "A stale restore must never toggle back to black")
        let old = store.displays.removeFirst()
        store.displays.insert(
            DisplayModel(
                key: DeviceKey(id: old.id, uuid: UUID().uuidString, location: "new"),
                number: 1, name: "替换屏幕", builtIn: false, frame: old.frame,
                isMain: true, detail: ""), at: 0)
        app.blackoutMenu(command)
        XCTAssertFalse(store.displays[0].shade.blackedOut)
    }

    func testOldMenuCannotBlackOutReplacementWithSameTransientKey() async throws {
        _ = NSApplication.shared
        let s = WorkspaceFixture.make(count: 1)
        let app = AppDelegate(store: s)
        let menu = NSMenu()
        func unmapped() -> DisplayModel {
            let d = DisplayModel(
                key: DeviceKey(id: 81, uuid: "unmapped-81", location: ""),
                number: 1, name: "Portrait", builtIn: false,
                frame: .init(x: 0, y: 0, width: 500, height: 700), isMain: false, detail: "")
            d.probing = false
            return d
        }
        let old = unmapped()
        s.displays = [old]
        app.menuNeedsUpdate(menu)
        let item = try XCTUnwrap(
            menu.items.first { $0.title == "单屏黑屏" }?.submenu?.items.first { $0.title.hasPrefix("黑屏") })
        app.menuDidClose(menu)
        s.displays = [unmapped()]
        XCTAssertEqual(old.key, s.displays[0].key)
        app.blackoutMenu(item)
        XCTAssertFalse(s.displays[0].shade.blackedOut)
        s.restoreAll()
    }

    func testWarmMenuInvalidatesBindingsWhenTargetOrChannelsChange() async throws {
        _ = NSApplication.shared
        let store = ControlFixture.make()
        let app = AppDelegate(store: store)
        let menu = NSMenu()
        menu.autoenablesItems = false
        func open() -> [NSView] {
            app.menuNeedsUpdate(menu)
            return menu.items.compactMap(\.view)
        }
        let initial = open()
        XCTAssertEqual(initial.count, 4)
        XCTAssertEqual(app.menuCards.observingCount, 4)
        app.menuDidClose(menu)
        XCTAssertTrue(menu.items.allSatisfy { $0.view == nil })
        XCTAssertEqual(app.menuCards.observingCount, 0)
        let warm = open()
        XCTAssertTrue(initial.elementsEqual(warm, by: { $0 === $1 }))
        app.menuDidClose(menu)
        store.displays[1] = ControlFixture.make().displays[1]
        let replaced = open()
        XCTAssertFalse(initial[0] === replaced[0], "A matching display name must not rebind a different instance")
        XCTAssertTrue(initial[1] === replaced[1])
        app.menuDidClose(menu)
        store.controls.showContrast = true
        let extended = open()
        XCTAssertFalse(replaced[0] === extended[0])
        XCTAssertGreaterThan(extended[0].frame.height, replaced[0].frame.height)
        app.menuDidClose(menu)
        store.controls.menuLayout = .merged
        XCTAssertEqual(open().count, 1)
        app.menuDidClose(menu)
        app.menuCards.discard()
        XCTAssertEqual(app.menuCards.retainedCount, 0)
    }

    func testMenuPoolDropsIdleCards() async throws {
        _ = NSApplication.shared
        let pool = MenuCardPool(lifetime: .milliseconds(20))
        let s = ControlFixture.make()
        let menu = NSMenu()
        pool.populate(menu, store: s, groups: [s.displays])
        pool.close(menu)
        XCTAssertEqual(pool.observingCount, 0)
        XCTAssertEqual(pool.retainedCount, 1)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(pool.retainedCount, 0)
    }

    func testInvalidPresetsAndUnavailableActionsAreDisabled() async throws {
        _ = NSApplication.shared
        let store = WorkspaceFixture.make(count: 1)
        store.outputPresets = [
            OutputPreset(name: "全部", targets: [OutputTarget(store.displays[0].key)], recovery: .manual)
        ]
        let menu = NSMenu()
        menu.autoenablesItems = false
        let app = AppDelegate(store: store)
        app.menuNeedsUpdate(menu)
        let submenu = try XCTUnwrap(menu.items.first { $0.title == "预设与场景" }?.submenu)
        let command = try XCTUnwrap(submenu.items.first { $0.title.hasPrefix("全部") })
        XCTAssertFalse(command.isEnabled)
        XCTAssertFalse(menu.items.contains { $0.title.hasPrefix("仅用内置屏") })
    }
}
