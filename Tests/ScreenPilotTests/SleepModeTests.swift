import AppKit
import DisplayCore
import XCTest

@testable import ScreenPilot

/// Actual production routing with injected displays and a recorder that
/// understands brightness only. No screen, system setting or DDC write.
@MainActor final class SleepModeTests: XCTestCase {
    private func software() -> DisplayStore {
        let store = ControlFixture.make()
        for (display, level) in zip(store.displays, [83.0, 62, 47, 75]) {
            display.maximum = nil
            display.hardwarePercent = nil
            display.readings = [:]
            display.mode = .software
            store.setBrightness(level, for: display)
        }
        store.sleepSettings.external = .blackout
        store.sleepSettings.level = 14
        return store
    }

    private func hardware() throws -> (URL, DisplayStore) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appendingPathComponent("brightness")
        let body = #"""
            #!/bin/sh
            cd "$(dirname "$0")" || exit 2
            test "$1" = set && test "$5" = brightness || exit 3
            echo "$2 $6" >> commands
            if test -e fail; then echo '{"ok":false,"error":"readback failed"}'; exit 1; fi
            if test -e slow; then sleep 0.12; fi
            printf '{"ok":true,"verified":true,"current":%s,"maximum":100}\n' "$6"
            """#
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let store = ControlFixture.make(hardware: HardwareClient(executable: script))
        store.sleepSettings.external = .unchanged
        store.sleepSettings.level = 17
        store.setBrightness(55, for: store.displays[2])
        return (folder, store)
    }

    private func writes(_ folder: URL) -> [String] {
        let text = try? String(contentsOf: folder.appendingPathComponent("commands"), encoding: .utf8)
        return (text ?? "").split(separator: "\n").map(String.init)
    }

    private func finish(_ store: DisplayStore) async throws {
        for _ in 0..<250 where store.sleepActive { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(store.sleepActive)
        XCTAssertFalse(store.returningFromSleep)
    }

    func testDefaultsValidationAndStoredChoices() throws {
        let domain = "test.screenpilot.sleep." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let initial = SleepSettings.load(defaults)
        XCTAssertEqual(initial.level, InternalOnlyPlan.sleepPercent)
        XCTAssertEqual(initial.external, .stop)
        XCTAssertEqual(initial.recovery, .previous)
        var saved = initial
        saved.level = -9
        saved.restoredLevel = 122
        saved.external = .blackout
        saved.panel = .software
        saved.recovery = .matchBuiltIn
        defaults.set(try JSONEncoder().encode(saved), forKey: SleepSettings.defaultsKey)
        let decoded = SleepSettings.load(defaults)
        XCTAssertEqual(decoded.level, 5)
        XCTAssertEqual(decoded.restoredLevel, 100)
        XCTAssertEqual(decoded.external, .blackout)
        XCTAssertEqual(decoded.panel, .software)
        XCTAssertEqual(decoded.recovery, .matchBuiltIn)
        saved.level = .nan
        XCTAssertEqual(saved.normalized().level, initial.level)
        defaults.set(Data("garbage".utf8), forKey: SleepSettings.defaultsKey)
        XCTAssertEqual(SleepSettings.load(defaults), initial)
    }

    func testSleepBlackoutRestoreAndNoSecondSnapshot() async throws {
        let s = software()
        let levels = s.displays.map(\.brightness)
        await s.onlyBuiltIn(sleep: true)
        XCTAssertTrue(s.sleepActive)
        XCTAssertEqual(s.displays.first?.brightness, 14)
        XCTAssertTrue(s.displays.dropFirst().allSatisfy { $0.shade.blackedOut && !$0.preview })
        XCTAssertNil(s.connection.directory)
        await s.onlyBuiltIn(sleep: true)
        s.restoreAll()
        try await finish(s)
        XCTAssertEqual(s.displays.map(\.brightness), levels)
        XCTAssertFalse(s.displays.contains { $0.shade.blackedOut })
        s.restoreAll()
        XCTAssertTrue(s.displays.allSatisfy { $0.shade.dimPercent == 100 }, "No replay outside a sleep session")
    }

    func testRecoveryPoliciesUseThePreSleepPanelLevelOrFixedLevel() async throws {
        for (policy, expected) in [(SleepSettings.Recovery.matchBuiltIn, 83.0), (.fixed, 71.0), (.clearOnly, 100.0)] {
            let s = software()
            await s.onlyBuiltIn(sleep: true)
            var options = s.sleepSettings
            options.recovery = policy
            options.restoredLevel = 71
            s.setSleepSettings(options)
            XCTAssertEqual(s.displays[0].brightness, 14, "Preference changes must never move a screen")
            s.restoreAll()
            try await finish(s)
            XCTAssertEqual(s.displays.map(\.brightness), Array(repeating: expected, count: 4))
        }
    }

    func testUnchangedPanelAndNoOpConfiguration() async throws {
        let s = software()
        s.sleepSettings.panel = .unchanged
        s.sleepSettings.external = .unchanged
        XCTAssertFalse(s.canUseSleep)
        await s.onlyBuiltIn(sleep: true)
        XCTAssertFalse(s.sleepActive)
        s.sleepSettings.external = .blackout
        XCTAssertTrue(s.canUseSleep)
        await s.onlyBuiltIn(sleep: true)
        XCTAssertEqual(s.displays[0].brightness, 83)
        XCTAssertTrue(s.displays[1].shade.blackedOut)
        s.restoreAll()
        try await finish(s)
    }

    func testReconnectWaitsForStableTargetsAndNeverRetargetsMovedScreens() async throws {
        let s = software()
        await s.onlyBuiltIn(sleep: true)
        let before = s.displays
        s.scanning = true
        s.restoreAll()
        XCTAssertTrue(s.returningFromSleep)
        XCTAssertEqual(before[0].brightness, 100)
        func replacement(_ i: Int, id: UInt32, moved: Bool) -> DisplayModel {
            let d = before[i]
            let key = DeviceKey(id: id, uuid: d.key.uuid, location: moved ? "other-port" : d.key.location)
            let next = DisplayModel(
                key: key, number: d.number, name: d.systemName, builtIn: d.builtIn, frame: d.frame,
                isMain: d.isMain, detail: d.detail)
            next.probing = false
            return next
        }
        s.displays[1] = replacement(1, id: 777, moved: false)
        s.displays[2] = replacement(2, id: before[2].id, moved: true)
        s.displays[3].tuning.brightness.enabled = false
        s.scanning = false
        try await finish(s)
        XCTAssertEqual(s.displays.map(\.brightness), [83, 62, 100, 100])
    }

    func testManualEditAndUnverifiedDisplayCannotBeOverwrittenAfterReconnect() async throws {
        let s = software()
        await s.onlyBuiltIn(sleep: true)
        s.hostSwitchBusy = true
        s.restoreAll()
        s.dragBrightness(55, on: s.displays[1])
        let d = s.displays[2]
        let duplicate = DisplayModel(
            key: d.key, number: 5, name: d.systemName, builtIn: false,
            frame: d.frame, isMain: false, detail: "")
        duplicate.probing = false
        s.displays.append(duplicate)
        s.hostSwitchBusy = false
        try await finish(s)
        XCTAssertEqual(s.displays.map(\.brightness), [83, 55, 100, 75, 100])
    }

    func testHardwareRestoresOnlyChangedValuesAndUsesCurrentHDRRoute() async throws {
        let (root, s) = try hardware()
        defer { try? FileManager.default.removeItem(at: root) }
        let levels = s.displays.map(\.brightness)
        await s.onlyBuiltIn(sleep: true)
        XCTAssertEqual(writes(root), ["10001 17"])
        XCTAssertEqual(s.displays[0].hardwarePercent, 17)
        s.displays[1].hdrEnabled = true
        s.restoreAll()
        try await finish(s)
        XCTAssertEqual(s.displays.map(\.brightness), levels)
        XCTAssertEqual(s.displays[1].mode, .software)
        XCTAssertEqual(s.displays[1].shade.dimPercent, 75)
        XCTAssertEqual(writes(root), ["10001 17", "10001 83"])
        XCTAssertEqual(s.displays[0].hardwarePercent, 83)
        XCTAssertEqual(s.displays[1].brightnessPreference, .automatic)
    }

    func testSoftwareOnlyDoesNotWriteBacklightAndQuitDoesNotReplay() async throws {
        let (root, s) = try hardware()
        defer { try? FileManager.default.removeItem(at: root) }
        s.sleepSettings.panel = .software
        await s.onlyBuiltIn(sleep: true)
        XCTAssertEqual(s.displays[0].shade.dimPercent, 17)
        XCTAssertEqual(s.displays[0].hardwarePercent, 83)
        s.restoreAll()
        try await finish(s)
        XCTAssertEqual(s.displays[0].mode, .hardware)
        XCTAssertEqual(s.displays[0].brightness, 83)
        XCTAssertTrue(writes(root).isEmpty)
        s.sleepSettings.recovery = .fixed
        await s.onlyBuiltIn(sleep: true)
        s.restoreAll(resumeSleep: false)
        XCTAssertFalse(s.sleepActive)
        XCTAssertTrue(writes(root).isEmpty)
    }

    func testRestoreWhileSleepWriteIsAlreadyInFlightCannotTrustTheOldReadback() async throws {
        let (root, s) = try hardware()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root.appendingPathComponent("slow"))
        let action = Task { await s.onlyBuiltIn(sleep: true) }
        for _ in 0..<200 where writes(root).isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(writes(root), ["10001 17"])
        s.restoreAll()
        await action.value
        try await finish(s)
        XCTAssertEqual(writes(root), ["10001 17", "10001 83"], "A stale pre-sleep reading must not suppress recovery")
        XCTAssertEqual(s.displays[0].hardwarePercent, 83)
    }

    func testSecondEmergencyRestoreCancelsWaitingBrightnessRecovery() async throws {
        let (root, s) = try hardware()
        defer { try? FileManager.default.removeItem(at: root) }
        await s.onlyBuiltIn(sleep: true)
        s.scanning = true
        s.restoreAll()
        XCTAssertTrue(s.returningFromSleep)
        s.restoreAll()
        s.scanning = false
        try await finish(s)
        XCTAssertEqual(writes(root), ["10001 17"])
        XCTAssertEqual(s.displays[2].shade.dimPercent, 100)
    }

    func testNativeSyncDoesNotSendToANewDisplayWhileReconnecting() async throws {
        let (root, s) = try hardware()
        defer { try? FileManager.default.removeItem(at: root) }
        await s.onlyBuiltIn(sleep: true)
        s.controls.syncApple = true
        s.scanning = true
        s.restoreAll()
        let key = DeviceKey(id: 472, uuid: UUID().uuidString, location: "new-port")
        let replacement = DisplayModel(
            key: key, number: 2, name: "New", builtIn: false, frame: .zero,
            isMain: false, detail: "")
        replacement.probing = false
        s.displays[1] = replacement
        s.scanning = false
        s.nativeChanged(id: s.displays[0].id, percent: 12)
        try await finish(s)
        XCTAssertEqual(replacement.brightness, 100)
        XCTAssertEqual(replacement.shade.dimPercent, 100)
        XCTAssertEqual(s.displays[2].brightness, 55)
        XCTAssertEqual(writes(root), ["10001 17", "10001 83"])
    }

    func testSleepNeverCapturesAnUnverifiedSliderTarget() async throws {
        let (root, s) = try hardware()
        defer { try? FileManager.default.removeItem(at: root) }
        let external = s.displays[1]
        s.setBrightness(31, for: external)
        XCTAssertTrue(s.adjustments.contains(external.key, .brightness))
        await s.onlyBuiltIn(sleep: true)
        XCTAssertFalse(s.sleepActive)
        await s.waitForBrightness(external)
        XCTAssertEqual(writes(root), ["10002 31"])
        external.brightnessAwaitingReadback = true
        await s.onlyBuiltIn(sleep: true)
        XCTAssertFalse(s.sleepActive)
        XCTAssertEqual(writes(root), ["10002 31"])
    }

    func testKeepCurrentReinstatesOnlyTheMatchingSoftwarePanelAfterLayoutCleanup() async throws {
        let s = software()
        s.sleepSettings.panel = .unchanged
        let panel = s.displays[0]
        s.sleepSession = SleepSession(store: s, changedConnections: true)
        s.restoreAll(restoreDisconnected: false)
        XCTAssertEqual(panel.shade.dimPercent, 100)
        await s.applySleepLevel(s.sleepSettings, panel: panel, detail: "")
        XCTAssertEqual(panel.shade.dimPercent, 83)
        XCTAssertEqual(s.displays[1].shade.dimPercent, 100)
        s.restoreAll()
        try await finish(s)
        XCTAssertEqual(s.displays.map(\.brightness), [83, 62, 47, 75])
    }

    func testTopologyInterruptRetainsTheSnapshotButDoesNotRetryAnUnknownWrite() async throws {
        let (root, s) = try hardware()
        defer { try? FileManager.default.removeItem(at: root) }
        await s.onlyBuiltIn(sleep: true)
        let original = s.displays
        try Data().write(to: root.appendingPathComponent("slow"))
        s.restoreAll()
        for _ in 0..<200 where writes(root).count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(writes(root), ["10001 17", "10001 83"])
        s.topologyChanged()
        await s.refresh()
        for _ in 0..<100 where s.sleepSession?.interrupted != true { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(s.sleepSession?.interrupted == true)
        XCTAssertFalse(s.returningFromSleep)
        XCTAssertEqual(s.sleepSession?.builtInLevel, 83)
        XCTAssertEqual(writes(root), ["10001 17", "10001 83"])
        // Simulate the completed rescan, including confirmation of the first write.
        original[0].hardwarePercent = 83
        original[0].brightness = 83
        s.displays = original
        s.restoreAll()
        try await finish(s)
        XCTAssertEqual(s.displays[2].brightness, 55)
        XCTAssertEqual(writes(root), ["10001 17", "10001 83"])
    }

    func testFailedRestoreReportsErrorWithoutRepeatingTheWrite() async throws {
        let (root, s) = try hardware()
        defer { try? FileManager.default.removeItem(at: root) }
        await s.onlyBuiltIn(sleep: true)
        try Data().write(to: root.appendingPathComponent("fail"))
        s.restoreAll()
        try await finish(s)
        XCTAssertNotNil(s.displays[0].error)
        XCTAssertEqual(s.displays[0].hardwarePercent, 17)
        XCTAssertEqual(writes(root), ["10001 17", "10001 83"])
    }
}
