import Combine
import DisplayCore
import XCTest

@testable import ScreenPilot

@MainActor final class DisplayEfficiencyTests: XCTestCase {
    private func fixture() throws -> (URL, DisplayStore) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = dir.appendingPathComponent("fake")
        // A barrier holds the bridge queue until several distinct values have
        // been submitted. No assumptions about the actual bridge latency.
        let source = #"""
            #!/bin/sh
            cd "${0%/*}" || exit 1
            case "$1" in
            hold)
                touch started
                while ! test -f resume; do sleep 0.01; done
                echo '{"ok":true}';;
            list)
                echo list >> log
                echo '{"ok":true,"displays":[]}';;
            probe)
                echo probe >> log
                level=70
                test ! -f changed || level=42
                printf '{"ok":true,"native":false,"brightness":{"ok":true,"code":16,"current":%s,"maximum":100},"input":{"ok":true,"current":18},"power":{"ok":true,"current":1}}\n' "$level";;
            set)
                echo "set $2 $6" >> log
                echo "$6" > "level-$2"
                echo '{"ok":true,"submitted":true,"native":false,"code":16,"maximum":100}';;
            get)
                echo "get $2" >> log
                printf '{"ok":true,"current":%s,"maximum":100,"native":false,"code":16}\n' "$(cat "level-$2")";;
            *) exit 1;;
            esac
            """#
        try source.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        return (dir, ControlFixture.make(hardware: HardwareClient(executable: script)))
    }

    func testSoftwareDragPublishesOneChangePerDistinctVisibleValue() async {
        let store = ControlFixture.make()
        let display = store.displays[2]
        var count = 0
        let subscription = display.objectWillChange.sink { count += 1 }
        defer { subscription.cancel() }
        for index in 1...100 {
            let level = 100 - Double(index) / 2
            store.dragBrightness(level, on: display)
            store.dragBrightness(level, on: display)
            XCTAssertEqual(display.brightness, level)
            XCTAssertEqual(display.shade.dimPercent, level)
        }
        XCTAssertEqual(count, 100)
        store.blackout(display)
        XCTAssertTrue(display.shade.blackedOut)
        store.restore(display)
        XCTAssertFalse(display.shade.blackedOut)
        XCTAssertEqual(display.shade.dimPercent, 50)
        store.restoreAll()
        XCTAssertEqual(display.brightness, 100)
        XCTAssertEqual(display.shade.dimPercent, 100)
    }

    func testUnchangedProbeOnlyPublishesItsProgressAndStillReadsChanges() async throws {
        let (dir, store) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let display = store.displays[1]
        await store.inspectDisplay(display)
        XCTAssertEqual(display.hardwarePercent, 70)
        var count = 0
        let subscription = display.objectWillChange.sink { count += 1 }
        defer { subscription.cancel() }
        await store.inspectDisplay(display)
        XCTAssertEqual(count, 2)
        try Data().write(to: dir.appendingPathComponent("changed"))
        await store.inspectDisplay(display)
        XCTAssertEqual(display.hardwarePercent, 42)
        XCTAssertEqual(display.brightness, 42)
        XCTAssertTrue(display.inputSupported)
        XCTAssertEqual(display.input, 18)
        XCTAssertTrue(display.powerSupported)
        XCTAssertEqual(display.power, 1)
        let diagnostics = display.probeDetail.components(separatedBy: "\n")
        XCTAssertEqual(diagnostics.first, "亮度  42 / 100")
        XCTAssertTrue(diagnostics.contains("输入  " + inputName(18)))
        XCTAssertEqual(diagnostics.last, "电源  读回正常，实际结果需观察")
        XCTAssertFalse(display.probing)
        display.tuning.ddcEnabled = false
        await store.inspectDisplay(display)
        XCTAssertTrue(display.readings.isEmpty)
        XCTAssertNil(display.hardwarePercent)
        XCTAssertFalse(display.probeDetail.contains("输入  "))
        XCTAssertFalse(display.inputSupported)
        XCTAssertFalse(display.powerSupported)
        count = 0
        await store.inspectDisplay(display)
        XCTAssertEqual(count, 2)
    }

    private func blockQueue(_ dir: URL, _ store: DisplayStore) async throws -> (URL, Task<BridgeReply, Error>) {
        let started = dir.appendingPathComponent("started")
        let resume = dir.appendingPathComponent("resume")
        let hold = Task { try await store.hardware.call("hold") }
        for _ in 0..<500 where !FileManager.default.fileExists(atPath: started.path) {
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: started.path))
        return (resume, hold)
    }

    func testBurstInvalidatesUnstartedProbesAndPublishesOneScan() async throws {
        let (dir, store) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (resume, hold) = try await blockQueue(dir, store)
        defer { try? Data().write(to: resume) }
        let panel = store.displays[1]
        let inspection = Task { await store.inspectDisplay(panel) }
        for _ in 0..<500 where !panel.probing { try await Task.sleep(for: .milliseconds(2)) }
        XCTAssertTrue(panel.probing)
        var progress = [Bool]()
        let subscription = store.$scanning.dropFirst().sink { progress.append($0) }
        defer { subscription.cancel() }
        for _ in 0..<100 { store.topologyChanged() }
        XCTAssertTrue(store.scanning)
        try Data().write(to: resume)
        _ = try await hold.value
        await inspection.value
        for _ in 0..<500 where store.scanning { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(progress, [true, false])
        let calls = try String(contentsOf: dir.appendingPathComponent("log"), encoding: .utf8)
        XCTAssertEqual(calls, "list\n")
        XCTAssertTrue(store.displays.isEmpty)
    }

    func testMergedDragSkipsObsoleteWritesWaitingBehindAnotherDisplay() async throws {
        let (dir, store) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (resume, hold) = try await blockQueue(dir, store)
        defer { try? Data().write(to: resume) }
        let panels = [store.displays[1], store.displays[3]]
        for d in panels { store.dragBrightness(68, on: d) }
        for _ in 0..<500 where !panels.allSatisfy(\.writingBrightness) {
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTAssertTrue(panels.allSatisfy(\.writingBrightness))
        for percent in (51...67).reversed() {
            for d in panels { store.dragBrightness(Double(percent), on: d) }
        }
        try Data().write(to: resume)
        _ = try await hold.value
        for d in panels {
            await store.waitForBrightness(d)
            XCTAssertEqual(d.hardwarePercent, 51)
            XCTAssertEqual(d.brightness, 51)
            XCTAssertFalse(d.busy)
            XCTAssertFalse(d.brightnessAwaitingReadback)
            XCTAssertNil(d.error)
        }
        let calls = try String(contentsOf: dir.appendingPathComponent("log"), encoding: .utf8)
        XCTAssertEqual(calls.split(separator: "\n").map(String.init).sorted(),
                       ["get 10002", "get 10004", "set 10002 51", "set 10004 51"])
    }
}
