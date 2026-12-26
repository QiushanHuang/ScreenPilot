import AppKit
import DisplayCore
import XCTest

@testable import ScreenPilot

/// Real Process handoff with inert helpers in an isolated directory.
@MainActor final class RecoverySessionTests: XCTestCase {
    private func fixture(exitEarly: Bool = false) throws -> (URL, DisplayStore) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let helper = root.appendingPathComponent("helper")
        let guardian = root.appendingPathComponent("guardian")
        let script = #"""
            #!/bin/sh
            cd "$(dirname "$0")" || exit 1
            echo "$1" >> calls
            if [ "$1" = capture ]; then
                printf '{"created":1,"displays":[]}' > "$2"
            fi
            n=80
            while test -e "wait-$1" && test "$n" -gt 0; do
                sleep 0.03
                n=$((n-1))
            done
            echo '{"ok":true,"displays":[]}'
            """#
        let watcher = #"""
            #!/bin/sh
            cd "$3" || exit 1
            echo ready > ready
            n=120
            while test "$n" -gt 0; do
                if test -e restore; then
                    echo restore >> ../calls
                    echo '{"ok":true}' > result.json
                    exit 0
                fi
                sleep 0.03
                n=$((n-1))
            done
            exit 1
            """#
        try script.write(to: helper, atomically: true, encoding: .utf8)
        try (exitEarly ? "#!/bin/sh\nexit 1\n" : watcher).write(to: guardian, atomically: true, encoding: .utf8)
        for script in [helper, guardian] {
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        }
        let tools = ConnectionDriver.Tools(root: root, helper: helper, guardExecutable: guardian)
        return (root, WorkspaceFixture.make(tools: tools))
    }

    private func calls(_ root: URL) -> [String] {
        let text = try? String(contentsOf: root.appendingPathComponent("calls"), encoding: .utf8)
        return (text ?? "").split(separator: "\n").map(String.init)
    }

    private func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<200 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out waiting for fixture transition")
    }

    func testSleepRestoresLevelsAfterTheIndependentGuardReleasesItsLease() async throws {
        let (root, store) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        store.sleepSettings.panel = .software
        store.sleepSettings.level = 19
        let portrait = store.displays[2]
        store.setBrightness(46, for: portrait)
        await store.onlyBuiltIn(sleep: true)
        XCTAssertTrue(store.sleepActive)
        XCTAssertEqual(store.connectionUUIDs.count, 2)
        XCTAssertEqual(store.displays[0].brightness, 19)
        XCTAssertFalse(store.connectionPreview)
        store.restoreAll()
        XCTAssertTrue(store.returningFromSleep)
        try await waitUntil { !store.connectionBusy && store.connection.directory == nil && !store.sleepActive }
        XCTAssertEqual(self.calls(root), ["capture", "disable", "disable", "restore"])
        XCTAssertEqual(store.liveDisplays.count, 3)
        XCTAssertEqual(store.displays.map(\.brightness), [64, 78, 46])
        XCTAssertEqual(store.displays[0].mode, .hardware)
    }

    func testEmergencyRestoreDuringCaptureNeverDisables() async throws {
        let (root, store) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let latch = root.appendingPathComponent("wait-capture")
        try Data().write(to: latch)
        let work = Task { await store.disconnect(store.displays[1]) }
        try await waitUntil { self.calls(root) == ["capture"] }
        XCTAssertNil(store.connection.directory)
        store.restoreAll()
        try FileManager.default.removeItem(at: latch)
        await work.value
        try await waitUntil { store.connection.directory == nil && !store.connectionBusy }
        XCTAssertEqual(calls(root), ["capture", "restore"])
        XCTAssertTrue(store.connectionUUIDs.isEmpty)
    }

    func testEmergencyRecoveryAfterFirstWriteDoesNotRunNextPresetStep() async throws {
        let (root, store) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let latch = root.appendingPathComponent("wait-disable")
        try Data().write(to: latch)
        let preset = OutputPreset(
            name: "两块", targets: store.displays.dropFirst().map { OutputTarget($0.key) }, recovery: .manual)
        let work = Task { await store.applyOutputPreset(preset) }
        try await waitUntil { self.calls(root).contains("disable") }
        store.restoreAll()
        XCTAssertTrue(store.connectionBusy)
        try FileManager.default.removeItem(at: latch)
        await work.value
        try await waitUntil { store.connection.directory == nil && !store.connectionBusy }
        XCTAssertEqual(calls(root), ["capture", "disable", "restore"])
        XCTAssertTrue(store.connectionUUIDs.isEmpty)
        XCTAssertEqual(store.liveDisplays.count, 3)
    }

    func testStaleMenuConfirmationCannotKeepANewerPreview() async throws {
        _ = NSApplication.shared
        let (root, store) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = AppDelegate(store: store)
        let menu = NSMenu()
        await store.disconnect(store.displays[2], recovery: .preview)
        let first = try XCTUnwrap(store.connection.deadline)
        app.menuNeedsUpdate(menu)
        let item = try XCTUnwrap(menu.items.first { $0.title == "保持停止输出" })
        app.menuDidClose(menu)
        store.updateStoppedRecovery(.preview)
        let second = try XCTUnwrap(store.connection.deadline)
        XCTAssertNotEqual(first, second)
        NSApp.sendAction(try XCTUnwrap(item.action), to: app, from: item)
        XCTAssertTrue(store.connectionPreview)
        XCTAssertEqual(store.connection.deadline, second)
        if store.connectionPreview {
            app.menuNeedsUpdate(menu)
            let current = try XCTUnwrap(menu.items.first { $0.title == "保持停止输出" })
            app.menuDidClose(menu)
            NSApp.sendAction(try XCTUnwrap(current.action), to: app, from: current)
            XCTAssertFalse(store.connectionPreview)
            XCTAssertNil(store.connection.deadline)
        }
        store.restoreAll()
        try await waitUntil { !store.connectionBusy && store.connection.directory == nil }
    }

    func testDeadGuardCannotDisableAnyDisplay() async throws {
        let (root, store) = try fixture(exitEarly: true)
        defer { try? FileManager.default.removeItem(at: root) }
        await store.disconnect(store.displays[1])
        try await waitUntil { store.connectionRecoveryFailed }
        XCTAssertEqual(calls(root), ["capture"])
        XCTAssertFalse(store.displays[1].isDisconnected)
        XCTAssertFalse(store.connectionBusy)
        XCTAssertNotNil(store.connection.directory)
    }

    func testHeldLeaseSurvivesUnrelatedFailedInputCommand() async throws {
        let (root, store) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        await store.disconnect(store.displays[2], recovery: .manual)
        let lease = try XCTUnwrap(store.connection.directory)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lease.appendingPathComponent("keep").path))
        await store.switchToWindows(store.displays[1], mode: .disconnect)
        XCTAssertNotNil(store.displays[1].error)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lease.appendingPathComponent("restore").path))
        XCTAssertEqual(store.connectionUUIDs, [store.displays[2].key.uuid])
        store.restoreAll()
        try await waitUntil { !store.connectionBusy && store.connection.directory == nil }
        XCTAssertEqual(calls(root), ["capture", "disable", "restore"])
    }
}
