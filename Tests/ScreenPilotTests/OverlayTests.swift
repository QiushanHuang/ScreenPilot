import AppKit
import XCTest

@testable import ScreenPilot

@MainActor final class OverlayTests: XCTestCase {
    func testDimmingReusesPanelAndOnlyBlackoutInterceptsMouseEvents() async throws {
        _ = NSApplication.shared
        // Capture the real panel before presentation. Never order it onto a display.
        var panels: [NSPanel] = []
        let controller = OverlayController { panels.append($0) }
        let d = WorkspaceFixture.make().displays[2]
        d.frame = CGRect(x: 0, y: 0, width: 500, height: 320)
        func update() { controller.update(d, restore: {}, keep: {}) }
        for step in 1...240 {
            d.shade.dimPercent = 100 - Double(step) / 3
            update()
        }
        XCTAssertEqual(panels.count, 1)
        let panel = try XCTUnwrap(panels.first)
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertNil(panel.contentView)
        XCTAssertEqual(panel.alphaValue, 0.8, accuracy: 0.001)
        d.shade.blackedOut = true
        d.blackoutDeadline = Date().addingTimeInterval(12)
        update()
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertNotNil(panel.contentView)
        XCTAssertEqual(panel.alphaValue, 1)
        d.shade.blackedOut = false
        d.blackoutDeadline = nil
        update()
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertNil(panel.contentView)
        XCTAssertEqual(panels.count, 1)
        XCTAssertEqual(panel.alphaValue, 0.8, accuracy: 0.001)
        d.shade.restore()
        update()
        XCTAssertEqual(controller.count, 0)
    }
}
