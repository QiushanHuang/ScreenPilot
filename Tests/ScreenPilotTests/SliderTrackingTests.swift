import AppKit
import DisplayCore
import SwiftUI
import XCTest

@testable import ScreenPilot

/// Drive the production menu content in an invisible, mouse-transparent window.
/// Events go directly to this test window. No global event injection, display
/// access, system menu presentation or Accessibility permission is needed.
@MainActor final class SliderTrackingTests: XCTestCase {
    private enum Gesture { case move, click, returnToStart }

    private func elements(_ item: AnyObject) -> [AnyObject] {
        let children: [Any] = item.accessibilityChildren?() ?? []
        return [item] + children.flatMap { elements($0 as AnyObject) }
    }

    private func track(_ indices: [Int], hdr: Bool = false, lowMixed: Bool = false, gesture: Gesture = .move)
        async throws
    {
        guard ProcessInfo.processInfo.environment["SCREENPILOT_SNAPSHOT_DIR"] != nil else {
            throw XCTSkip("Set SCREENPILOT_SNAPSHOT_DIR to exercise AppKit pointer tracking.")
        }
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let helper = folder.appendingPathComponent("mock")
        let script = #"""
            #!/bin/sh
            test "$1" = set && test "$5" = brightness || exit 1
            echo "$2 $6" >> "$0.log"
            printf '{"ok":true,"current":%s,"maximum":100,"verified":true}\n' "$6"
            """#
        try script.write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let store = ControlFixture.make(hardware: HardwareClient(executable: helper))
        let targets = indices.map { store.displays[$0] }
        if hdr {
            targets[0].hdrEnabled = true
            store.chooseBrightness(.automatic, for: targets[0])
            XCTAssertEqual(targets[0].mode, .software)
        }
        if lowMixed {
            targets[0].brightness = 0
            targets[0].hardwarePercent = 0
            targets[0].readings[.brightness] = MonitorReading(raw: 0, maximum: 100, code: 16, percent: 0)
            store.dragBrightness(5, on: targets[1])
        }
        let before = store.displays.map(\.brightness)
        let height = MenuSliders.height(1)
        let view = MenuSliders(store: store, group: SliderGroup(targets), channels: [.brightness])
            .frame(width: 312, height: height).environment(\.accessibilityEnabled, true)
        let window = NSWindow(
            contentRect: CGRect(x: 100, y: 150, width: 312, height: height),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        let host = NSHostingView(rootView: view)
        window.contentView = host
        // An unordered window drops pointer events entirely.
        window.orderBack(nil)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        let name = "display.\(targets.count == 1 ? targets[0].number : 0).brightness"
        // This isolated menu fixture has exactly one slider. macOS 15 can
        // expose it as a native AXSlider without the SwiftUI identifier.
        let sliders = elements(host).filter { $0.accessibilityRole?() == .slider }
        XCTAssertEqual(sliders.count, 1)
        let slider = try XCTUnwrap(sliders.first)
        if let id = slider.accessibilityIdentifier?(), !id.isEmpty { XCTAssertEqual(id, name) }
        let frame = window.convertFromScreen(try XCTUnwrap(slider.accessibilityFrame?()))
        let original = targets.map(\.brightness).reduce(0, +) / Double(targets.count)
        let floor = targets.contains { $0.appleControl || $0.mode == .software } ? 5.0 : 0
        func send(_ type: NSEvent.EventType, _ value: Double) async throws {
            let position = (value - floor) / (100 - floor)
            let point = CGPoint(x: frame.minX + 10 + (frame.width - 20) * position, y: frame.midY)
            let event = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
                    pressure: type == .leftMouseUp ? 0 : 1))
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(80))
        }
        func writes() -> [[Int]] {
            let raw = try? String(contentsOf: helper.appendingPathExtension("log"), encoding: .utf8)
            return (raw ?? "").split(separator: "\n").map { $0.split(separator: " ").compactMap { Int($0) } }
        }

        let thumb = max(original, floor)
        try await send(.leftMouseDown, thumb)
        if gesture == .click {
            try await send(.leftMouseUp, thumb)
            for d in targets { await store.waitForBrightness(d) }
            XCTAssertTrue(writes().isEmpty)
            XCTAssertEqual(store.displays.map(\.brightness), before)
            return
        }
        try await send(.leftMouseDragged, 58)
        try await send(.leftMouseDragged, 44)
        for d in targets { await store.waitForBrightness(d) }
        let held = targets.map(\.brightness)
        let during = writes()
        try await send(.leftMouseDragged, 51)
        try await send(.leftMouseUp, gesture == .returnToStart ? thumb : 62)
        for d in targets { await store.waitForBrightness(d) }
        for (idx, d) in zip(indices, targets) {
            let end = gesture == .returnToStart ? before[idx] : 62
            XCTAssertEqual(d.brightness, end, accuracy: 2, "Mouse-up position must win on \(d.title)")
            XCTAssertNil(d.error)
            if d.mode == .hardware {
                XCTAssertTrue(during.contains { $0.first == Int(d.id) }, "No hardware write while dragging \(d.title)")
                XCTAssertEqual(d.hardwarePercent, d.brightness)
            } else {
                XCTAssertEqual(d.shade.dimPercent, end, accuracy: 2)
            }
        }
        for mid in held {
            XCTAssertEqual(mid, 44, accuracy: 2, "Brightness must change while the pointer is still down")
        }
        for (idx, d) in store.displays.enumerated() where !indices.contains(idx) {
            XCTAssertEqual(d.brightness, before[idx])
        }
        let ids = Set(targets.filter { $0.mode == .hardware }.map { Int($0.id) })
        XCTAssertTrue(writes().allSatisfy { $0.count == 2 && ids.contains($0[0]) })
    }

    func testMenuTracksExternalBuiltInAndSoftwareBeforeMouseUp() async throws {
        for index in [3, 0, 2] { try await track([index]) }
        try await track([3], hdr: true)
    }

    func testReopeningAfterBackgroundChangeRefreshesVisibleSliders() async throws {
        guard ProcessInfo.processInfo.environment["SCREENPILOT_SNAPSHOT_DIR"] != nil else {
            throw XCTSkip("Set SCREENPILOT_SNAPSHOT_DIR for the offscreen menu check.")
        }
        _ = NSApplication.shared
        let store = ControlFixture.make()
        let owner = AppDelegate(store: store)
        let menu = NSMenu()
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 312, height: 120),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let target = store.displays[2]
        func attach() throws -> NSView {
            owner.menuNeedsUpdate(menu)
            let v = try XCTUnwrap(menu.items.first { $0.title == target.title }?.view)
            window.contentView?.addSubview(v)
            return v
        }
        func pixels(_ v: NSView) async throws -> (track: Data, value: Data) {
            try await Task.sleep(for: .milliseconds(40))
            v.layoutSubtreeIfNeeded()
            func capture(_ rect: CGRect) throws -> Data {
                let rep = try XCTUnwrap(v.bitmapImageRepForCachingDisplay(in: rect))
                v.cacheDisplay(in: rect, to: rep)
                return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            }
            return try (
                capture(CGRect(x: 48, y: 0, width: 200, height: v.bounds.height)),
                capture(CGRect(x: 254, y: 0, width: 54, height: v.bounds.height))
            )
        }
        let first = try attach()
        let initial = try await pixels(first)
        first.removeFromSuperview()
        owner.menuDidClose(menu)
        store.dragBrightness(31, on: target)
        let second = try attach()
        XCTAssertTrue(second === first)
        let dimmed = try await pixels(second)
        XCTAssertNotEqual(initial.track, dimmed.track)
        XCTAssertNotEqual(initial.value, dimmed.value)
        store.dragBrightness(100, on: target)
        let restored = try await pixels(second)
        XCTAssertEqual(initial.track, restored.track)
        XCTAssertEqual(initial.value, restored.value)
        second.removeFromSuperview()
        owner.menuDidClose(menu)
    }

    func testMixedGroupReturnsToClampedThumbOrigin() async throws {
        try await track([1, 2], lowMixed: true, gesture: .click)
        try await track([1, 2], lowMixed: true, gesture: .returnToStart)
    }

    func testMergedMenuRespectsOriginalLevelsAndFinalPosition() async throws {
        try await track([1, 3], gesture: .click)
        try await track([1, 3], gesture: .returnToStart)
        try await track([1, 3])
    }
}
