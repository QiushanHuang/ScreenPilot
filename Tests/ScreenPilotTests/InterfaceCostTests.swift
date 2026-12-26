#if SCREENPILOT_MEASURE_INTERFACE
    import AppKit
    import SwiftUI
    import XCTest

    @testable import ScreenPilot

    /// Run via scripts/measure-interface.py. Measures offscreen UI work, not
    /// compositor latency, physical displays or the installed app's idle cost.
    @MainActor final class InterfaceCostTests: XCTestCase {
        private struct Sample: Encodable {
            let name: String
            let count: Int
            let wallMS, cpuMS, rssMiB, peakRSSMiB, footprintMiB: Double
        }

        private func measureBatch(_ name: String, count: Int, work: () async throws -> Void) async throws -> Sample {
            var before = rusage()
            var after = rusage()
            func cpu(_ usage: rusage) -> Double {
                let user = usage.ru_utime
                let kernel = usage.ru_stime
                return Double(user.tv_sec + kernel.tv_sec) * 1000 + Double(user.tv_usec + kernel.tv_usec) / 1000
            }
            XCTAssertEqual(getrusage(RUSAGE_SELF, &before), 0)
            let start = DispatchTime.now().uptimeNanoseconds
            try await work()
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            XCTAssertEqual(getrusage(RUSAGE_SELF, &after), 0)
            var info = rusage_info_v4()
            let result = withUnsafeMutablePointer(to: &info) { ptr in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
                }
            }
            XCTAssertEqual(result, 0)
            let mib = 1_048_576.0
            // On Darwin ru_maxrss is the process lifetime high-water mark in bytes.
            return Sample(
                name: name, count: count, wallMS: Double(elapsed) / 1e6, cpuMS: cpu(after) - cpu(before),
                rssMiB: Double(info.ri_resident_size) / mib, peakRSSMiB: Double(after.ru_maxrss) / mib,
                footprintMiB: Double(info.ri_phys_footprint) / mib)
        }

        func testOffscreenInterface() async throws {
            let path = try XCTUnwrap(ProcessInfo.processInfo.environment["SCREENPILOT_INTERFACE_REPORT"])
            _ = NSApplication.shared
            let store = ControlFixture.make()
            let target = try XCTUnwrap(store.displays.first { $0.mode == .software })
            XCTAssertNil(store.defaults)
            let owner = AppDelegate(store: store)
            let menu = NSMenu()
            menu.autoenablesItems = false
            let panel = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 340, height: 620),
                styleMask: .borderless, backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            defer { panel.close() }
            let stack = try XCTUnwrap(panel.contentView)
            func openMenu() {
                owner.menuNeedsUpdate(menu)
                var y: CGFloat = 0
                for view in menu.items.compactMap(\.view) {
                    view.setFrameOrigin(NSPoint(x: 0, y: y))
                    stack.addSubview(view)
                    y += view.frame.height
                }
                stack.layoutSubtreeIfNeeded()
                XCTAssertEqual(stack.subviews.count, 4)
            }
            func closeMenu() {
                for view in stack.subviews { view.removeFromSuperview() }
                owner.menuDidClose(menu)
            }
            var samples = [Sample]()
            samples.append(
                try await measureBatch("first-menu", count: 1) {
                    openMenu()
                    closeMenu()
                })
            for _ in 0..<2 {
                openMenu()
                closeMenu()
            }
            try await Task.sleep(for: .milliseconds(100))
            samples.append(
                try await measureBatch("menu", count: 30) {
                    for _ in 0..<30 {
                        autoreleasepool {
                            openMenu()
                            closeMenu()
                        }
                        await Task.yield()
                    }
                })
            openMenu()
            try await Task.sleep(for: .milliseconds(100))
            samples.append(
                try await measureBatch("brightness", count: 120) {
                    for i in 0..<120 {
                        let level = Double(30 + abs(60 - i))
                        store.dragBrightness(level, on: target)
                        await Task.yield()
                        stack.layoutSubtreeIfNeeded()
                        XCTAssertEqual(target.shade.dimPercent, level)
                    }
                })
            closeMenu()

            let nav = owner.navigation
            let prefs = try XCTUnwrap(UserDefaults(suiteName: "test.screenpilot." + UUID().uuidString))
            let dashboard = Dashboard(store: store, navigation: nav).defaultAppStorage(prefs)
            let window = AppDelegate.workspaceWindow(size: CGSize(width: 1140, height: 800), content: dashboard)
            defer { window.close() }
            let host = try XCTUnwrap(window.contentView)
            host.layoutSubtreeIfNeeded()
            func tour() async {
                for page in [Page.presets, .hosts, .settings, .displays] {
                    nav.page = page
                    await Task.yield()
                    host.layoutSubtreeIfNeeded()
                    if page == .settings {
                        for category in [SettingsCategory.menu, .keyboard, .displays, .pairing, .diagnostics, .general]
                        {
                            nav.category = category
                            await Task.yield()
                            host.layoutSubtreeIfNeeded()
                        }
                    }
                }
            }
            await tour()
            try await Task.sleep(for: .milliseconds(100))
            samples.append(
                try await measureBatch("navigation", count: 50) {
                    for _ in 0..<5 { await tour() }
                })
            // AppKit can keep transient drawing resources after rapid page changes.
            samples.append(
                try await measureBatch("settle", count: 1) {
                    try await Task.sleep(for: .seconds(3))
                })
            XCTAssertFalse(panel.isVisible || window.isVisible)
            try JSONEncoder().encode(samples).write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }
#endif
