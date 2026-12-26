import AppKit
import SwiftUI
import XCTest

@testable import ScreenPilot

/// Operate only the fixture's own offscreen accessibility tree. No global
/// event injection, Accessibility permission, or hardware controls are used.
@MainActor final class InteractionTests: XCTestCase {
    // Some SwiftUI elements implement the public AppKit accessibility selectors
    // without declaring formal conformance to the entire NSAccessibility protocol.
    private func elements(_ item: AnyObject, depth: Int = 0) -> [AnyObject] {
        guard depth < 30 else { return [] }
        let children: [Any] = item.accessibilityChildren?() ?? []
        return [item] + children.flatMap { elements($0 as AnyObject, depth: depth + 1) }
    }

    func testCloseReleasesDashboardAndPreservesNavigation() async throws {
        _ = NSApplication.shared
        let app = AppDelegate(store: WorkspaceFixture.make())
        app.navigation.settings(.menu)
        weak var host: NSView?
        autoreleasepool {
            let content = Dashboard(store: app.store, navigation: app.navigation)
            let window = AppDelegate.workspaceWindow(size: CGSize(width: 920, height: 680), content: content)
            window.delegate = app
            app.window = window
            app.navigation.windowVisible = true
            host = window.contentView
            host?.layoutSubtreeIfNeeded()
            XCTAssertNotNil(host)
            window.close()
        }
        for _ in 0..<25 where host != nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNil(host)
        XCTAssertNil(app.window)
        XCTAssertFalse(app.navigation.windowVisible)
        XCTAssertEqual(app.navigation.page, .settings)
        XCTAssertEqual(app.navigation.category, .menu)
        XCTAssertEqual(app.store.displays.count, 3)
    }

    func testSettingsTabRemainsVisibleAndNewSectionStartsAtTop() async throws {
        guard ProcessInfo.processInfo.environment["SCREENPILOT_SNAPSHOT_DIR"] != nil else {
            throw XCTSkip("Set SCREENPILOT_SNAPSHOT_DIR for the offscreen scrolling check.")
        }
        _ = NSApplication.shared
        let nav = AppNavigation()
        nav.settings(.menu)
        let content = Dashboard(store: ControlFixture.make(), navigation: nav)
            .environment(\.accessibilityEnabled, true)
        let window = AppDelegate.workspaceWindow(size: CGSize(width: 760, height: 540), content: content)
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        func settle() async throws {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(90))
            host.layoutSubtreeIfNeeded()
        }
        func find(_ view: NSView) -> NSScrollView? {
            if let s = view as? NSScrollView, s.frame.width > 320 { return s }
            for child in view.subviews { if let s = find(child) { return s } }
            return nil
        }
        try await settle()
        let scroll = try XCTUnwrap(find(host))
        let doc = try XCTUnwrap(scroll.documentView)
        let viewport = scroll.contentView
        let initial = viewport.bounds.minY
        XCTAssertGreaterThan(doc.bounds.height, viewport.bounds.height + 80)
        viewport.scroll(to: CGPoint(x: 0, y: initial + 100))
        scroll.reflectScrolledClipView(viewport)
        try await settle()
        XCTAssertGreaterThan(viewport.bounds.minY, initial + 50)
        func tabs(_ view: NSView) -> NSSegmentedControl? {
            if let picker = view as? NSSegmentedControl, picker.segmentCount == SettingsCategory.allCases.count { return picker }
            for child in view.subviews { if let picker = tabs(child) { return picker } }
            return nil
        }
        let picker = try XCTUnwrap(tabs(host))
        XCTAssertFalse(picker.isDescendant(of: scroll))
        let origin = picker.convert(picker.bounds, to: host).origin
        nav.category = .displays
        try await settle()
        let updated = try XCTUnwrap(tabs(host))
        XCTAssertEqual(updated.convert(updated.bounds, to: host).origin, origin)
        XCTAssertEqual(try XCTUnwrap(find(host)).contentView.bounds.minY, initial, accuracy: 1)
    }

    func testNavigationDimmingAndRestore() async throws {
        _ = NSApplication.shared
        let store = WorkspaceFixture.make()
        let navigation = AppNavigation()
        let view = Dashboard(store: store, navigation: navigation).environment(\.accessibilityEnabled, true)
        let window = AppDelegate.workspaceWindow(size: CGSize(width: 920, height: 680), content: view)
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        // AppKit can expose only native controls in an offscreen NSScrollView.
        // Host its production content separately to drive the SwiftUI elements.
        var focused: [UInt32] = []
        let detail = AppDelegate.workspaceWindow(
            size: CGSize(width: 682, height: 622),
            content: DisplayOverview(store: store) { focused.append($0.id) }.environment(\.accessibilityEnabled, true))
        defer { detail.close() }
        // Give the fixtures a window-server presentation without accepting
        // user events or exposing a test window over the desktop.
        for panel in [window, detail] {
            panel.alphaValue = 0
            panel.ignoresMouseEvents = true
            panel.orderBack(nil)
        }
        let controls = try XCTUnwrap(detail.contentView)
        func settle() async throws {
            host.layoutSubtreeIfNeeded()
            controls.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(90))
            host.layoutSubtreeIfNeeded()
            controls.layoutSubtreeIfNeeded()
        }
        func element(_ identifier: String) async throws -> AnyObject {
            let root = identifier.hasPrefix("page.") || identifier == "recovery.all" ? host : controls
            let deadline = ProcessInfo.processInfo.systemUptime + 2
            var tree: [AnyObject]
            repeat {
                root.layoutSubtreeIfNeeded()
                tree = elements(root)
                if let match = tree.first(where: { $0.accessibilityIdentifier?() == identifier }) { return match }
                try await Task.sleep(for: .milliseconds(40))
            } while ProcessInfo.processInfo.systemUptime < deadline
            let observed = tree.prefix(50).map { node in
                let role = node.accessibilityRole?()?.rawValue ?? "unknown"
                return role + "=" + (node.accessibilityIdentifier?() ?? node.accessibilityLabel?() ?? "-")
            }.joined(separator: ", ")
            return try XCTUnwrap(nil, "Missing \(identifier) in fixture. Visible elements: \(observed)")
        }
        func press(_ identifier: String) async throws {
            let control = try await element(identifier)
            XCTAssertTrue(control.accessibilityPerformPress?() == true, identifier)
        }
        func slider(for display: DisplayModel) throws -> AnyObject {
            // On macOS 15 the native AXSlider has no identifier. Resolve the
            // single brightness slider inside this display's AXGroup, using
            // its sibling blackout control as the anchor. Never use global
            // slider order, which need not match the display list.
            let anchor = "display.\(display.number).blackout"
            let identifier = "display.\(display.number).brightness"
            let tree = elements(controls)
            let row = tree.last { item in
                guard item.accessibilityRole?() == .group else { return false }
                let ids = elements(item).compactMap { $0.accessibilityIdentifier?() }
                return ids.filter { $0.hasSuffix(".blackout") } == [anchor]
            }
            let group = try XCTUnwrap(row, "No unique display row for \(anchor)")
            let children = elements(group)
            let sliders = children.filter { $0.accessibilityRole?() == .slider }
            XCTAssertEqual(sliders.count, 1, "Expected only brightness in this fixture row")
            let slider = try XCTUnwrap(sliders.first)
            if let id = slider.accessibilityIdentifier?(), !id.isEmpty {
                XCTAssertEqual(id, identifier)
                XCTAssertFalse((slider.accessibilityLabel?() ?? "").isEmpty)
            } else {
                // Depending on the OS, native controls expose a title or
                // inherit the accessible name of the containing display row.
                let names: [String?] = [
                    slider.accessibilityLabel?(), slider.accessibilityTitle?(), slider.accessibilityHelp?(),
                    group.accessibilityLabel?(), group.accessibilityTitle?(),
                ]
                let exposed = names.compactMap { $0 }
                XCTAssertTrue(
                    exposed.contains { $0.contains(display.title) },
                    "Missing screen name for \(identifier). AX names \(exposed)")
            }
            return slider
        }
        try await settle()
        for display in store.displays {
            XCTAssertEqual(try slider(for: display).accessibilityRole?(), .slider)
            try await press("diagram.\(display.number)")
        }
        XCTAssertEqual(focused, store.displays.map(\.id))
        let d = store.displays[2]
        let unchanged = store.displays.prefix(2).map(\.brightness)
        let brightness = try slider(for: d)
        let before = d.brightness
        XCTAssertEqual(before, 100)
        XCTAssertEqual(d.shade.dimPercent, before)
        // A native macOS 15 slider can return false after applying the
        // decrement. Invoke it exactly once and check both observable effects.
        let reported = try XCTUnwrap(brightness.accessibilityPerformDecrement?())
        try await settle()
        XCTAssertLessThan(d.brightness, before, "No change after AX decrement (reported \(reported))")
        XCTAssertEqual(d.shade.dimPercent, d.brightness, accuracy: 0.0001)
        XCTAssertEqual(store.displays.prefix(2).map(\.brightness), unchanged)
        try await press("display.3.blackout")
        try await settle()
        XCTAssertTrue(d.preview)
        try await press("recovery.all")
        try await settle()
        XCTAssertFalse(d.shade.blackedOut)
        XCTAssertEqual(d.brightness, 100)
        for page in [Page.presets, .hosts, .settings, .displays] {
            try await press("page.\(page.rawValue)")
            try await settle()
            XCTAssertEqual(navigation.page, page)
        }
    }
}
