import AppKit
import DisplayCore
import XCTest

@testable import ScreenPilot

@MainActor final class BrightnessDragTests: XCTestCase {
    /// This fixture implements the actual two-phase protocol: a submission is
    /// not a readback, and get must use the exact channel without the live flag.
    private func stub() throws -> (URL, HardwareClient) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appendingPathComponent("mock")
        let body = #"""
            #!/bin/sh
            cd "$(dirname "$0")" || exit 2
            case "$1" in
            list)
                hdr="$(cat hdr 2>/dev/null || printf false)"
                printf '{"ok":true,"displays":[{"id":31,"name":"Panel","uuid":"12345678-1111-1111-1111-FFFFFFFFFFFF","location":"cable","builtIn":0,"vendor":64,"model":23,"hdr":%s}]}\n' "$hdr";;
            probe)
                echo '{"ok":true,"native":false,"brightness":{"ok":true,"code":16,"current":84,"maximum":100},"volume":{"ok":true,"code":98,"current":10,"maximum":100}}';;
            set)
                test "$5" = brightness || exit 1
                case "$8" in *'"liveBrightness":true'*) ;; *) exit 3;; esac
                echo "set $6" >> requests
                printf '%s' "$6" > level
                echo '{"ok":true,"submitted":true,"verified":false,"native":false,"code":16,"maximum":100}';;
            get)
                test "$5" = brightness || exit 1
                case "$7" in *'"liveBrightness":true'*) exit 4;; esac
                echo get >> requests
                if test -f broken; then echo '{"ok":false,"error":"read failed"}'; exit 1; fi
                value="$(cat level)"
                test ! -f stale || value=61
                printf '{"ok":true,"current":%s,"maximum":100,"native":false,"code":16}\n' "$value";;
            *) exit 2;;
            esac
            """#
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        return (folder, HardwareClient(executable: script))
    }

    private func requests(_ root: URL) -> [String] {
        let text = try? String(contentsOf: root.appendingPathComponent("requests"), encoding: .utf8)
        return (text ?? "").split(separator: "\n").map(String.init)
    }

    func testModeFollowsLiveHDRNotVendorNameOrBrightnessReadability() async throws {
        let (dir, client) = try stub()
        defer { try? FileManager.default.removeItem(at: dir) }
        let d0 = ScreenDescriptor(
            id: 31, name: "A future monitor", builtIn: false,
            frame: CGRect(x: 0, y: 0, width: 1200, height: 800), isMain: true, detail: "Test")
        let store = DisplayStore(preview: true, hardware: client, screens: { [d0] })
        let hdr = dir.appendingPathComponent("hdr")
        try Data("true".utf8).write(to: hdr)
        await store.refresh()
        let d = try XCTUnwrap(store.displays.first)
        XCTAssertTrue(d.isExternalHDR)
        XCTAssertTrue(d.hardwareAvailable)
        XCTAssertEqual(d.mode, .software)
        XCTAssertTrue(d.available(.volume))
        store.dragBrightness(62, on: d)
        XCTAssertEqual(d.shade.opacity, 0.38, accuracy: 0.0001)
        XCTAssertTrue(requests(dir).isEmpty)
        store.restoreAll()
        try Data("false".utf8).write(to: hdr)
        await store.refresh()
        XCTAssertTrue(store.displays[0] === d)
        XCTAssertEqual(d.mode, .hardware)
        XCTAssertEqual(d.brightness, 84)
        store.chooseBrightness(.software, for: d)
        await store.refresh()
        XCTAssertEqual(d.mode, .software)
        try Data("true".utf8).write(to: hdr)
        store.chooseBrightness(.hardware, for: d)
        await store.refresh()
        XCTAssertEqual(d.mode, .hardware)
        store.chooseBrightness(.automatic, for: d)
        XCTAssertEqual(d.mode, .software)
        XCTAssertTrue(requests(dir).isEmpty, "Mode selection may not write hardware")
    }

    func testNativeBrightnessAndUnmappedScreensStayOnTheirOwnRoutes() async {
        let plan = BrightnessPreference.automatic
        XCTAssertEqual(plan.resolve(hasHardware: true, appleControl: true, hdrEnabled: true), .hardware)
        XCTAssertEqual(plan.resolve(hasHardware: false, appleControl: false, hdrEnabled: false), .software)
        XCTAssertEqual(
            BrightnessPreference.hardware.resolve(hasHardware: false, appleControl: false, hdrEnabled: true), .software)
        let a = DeviceKey(id: 4, uuid: UUID().uuidString, location: "port")
        let b = DeviceKey(id: 4, uuid: UUID().uuidString, location: "port")
        XCTAssertNotEqual(BrightnessPreference.storage(a), BrightnessPreference.storage(b))
    }

    func testBurstCommitsLastLevelEvenIfTheMenuClosesBeforeMouseUp() async throws {
        let (dir, client) = try stub()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ControlFixture.make(hardware: client)
        let d = store.displays[1]
        let other = store.displays[3]
        let app = AppDelegate(store: store)
        _ = NSApplication.shared
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        store.dragBrightness(70, on: d)
        for _ in 0..<100 where requests(dir).isEmpty { try await Task.sleep(for: .milliseconds(3)) }
        XCTAssertEqual(d.hardwarePercent, 75)
        for p in 0..<150 { store.dragBrightness(70 - Double(p) / 10, on: d) }
        store.dragBrightness(53, on: d)
        app.menuDidClose(menu)
        await store.waitForBrightness(d)
        XCTAssertEqual(requests(dir), ["set 70", "set 53", "get"])
        XCTAssertEqual(d.brightness, 53)
        XCTAssertEqual(d.hardwarePercent, 53)
        XCTAssertNil(d.error)
        XCTAssertFalse(d.busy)
        XCTAssertEqual(other.brightness, 71)
    }

    func testNoBlindRewriteOrFalseSuccessForStaleOrMissingReadback() async throws {
        for kind in ["stale", "broken"] {
            let (dir, client) = try stub()
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = ControlFixture.make(hardware: client)
            let d = store.displays[1]
            try Data().write(to: dir.appendingPathComponent(kind))
            store.dragBrightness(52, on: d)
            await store.waitForBrightness(d)
            XCTAssertNotNil(d.error)
            XCTAssertEqual(requests(dir).filter { $0.hasPrefix("set ") }, ["set 52"])
            XCTAssertEqual(d.brightness, kind == "stale" ? 61 : 75)
            XCTAssertFalse(d.busy)
        }
    }

    func testReplacedDisplayCannotReceiveOrPublishAPendingLevel() async throws {
        let (dir, client) = try stub()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ControlFixture.make(hardware: client)
        let previous = store.displays[1]
        store.dragBrightness(74, on: previous)
        for _ in 0..<100 where requests(dir).isEmpty { try await Task.sleep(for: .milliseconds(3)) }
        let newKey = DeviceKey(id: previous.id, uuid: UUID().uuidString, location: "replacement")
        let next = DisplayModel(
            key: newKey, number: 2, name: previous.systemName, builtIn: false, frame: previous.frame,
            isMain: false, detail: "")
        store.displays[1] = next
        store.dragBrightness(73, on: previous)
        await store.waitForBrightness(previous)
        XCTAssertEqual(requests(dir), ["set 74"])
        XCTAssertEqual(next.brightness, 100)
        XCTAssertNil(next.hardwarePercent)
    }
}

extension BrightnessDragTests {
    func testPointerJitterInTheSameRawLevelDoesNotLaunchMoreHelpers() async throws {
        let (dir, client) = try stub()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ControlFixture.make(hardware: client)
        let d = store.displays[1]
        for i in 1...40 { store.dragBrightness(75 + Double(i) / 100, on: d) }
        await store.waitForBrightness(d)
        XCTAssertTrue(requests(dir).isEmpty)
        store.dragBrightness(75.7, on: d)
        await store.waitForBrightness(d)
        XCTAssertEqual(requests(dir), ["set 76", "get"])
        XCTAssertEqual(d.hardwarePercent, 76)
    }

    func testUpgradeHandoffIsBoundToOneRecentSoftwareScreenAndNeverWritesHardware() async throws {
        let (dir, client) = try stub()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ControlFixture.make(hardware: client)
        let d = store.displays[2]
        let entry = DisplayStore.ShadeHandoff(key: d.key, level: 95.14, capturedAt: 100)
        let wrong = DisplayStore.ShadeHandoff(key: store.displays[1].key, level: 95, capturedAt: 100)
        XCTAssertFalse(store.inheritShade(wrong, now: 101))
        XCTAssertFalse(store.inheritShade(entry, now: 140))
        XCTAssertFalse(store.inheritShade(.init(key: d.key, level: 0, capturedAt: 100), now: 101))
        XCTAssertTrue(store.inheritShade(entry, now: 102))
        XCTAssertEqual(d.shade.opacity, 0.0486, accuracy: 0.001)
        XCTAssertFalse(store.inheritShade(entry, now: 105))
        XCTAssertTrue(requests(dir).isEmpty)
    }
}
