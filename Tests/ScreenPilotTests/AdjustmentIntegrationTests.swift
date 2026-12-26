import AppKit
import DisplayCore
import XCTest

@testable import ScreenPilot

/// The mock has no display interfaces. It records only the data Swift gives
/// the helper. All device IDs belong to WorkspaceFixture.
@MainActor final class AdjustmentIntegrationTests: XCTestCase {
    private func stub() throws -> (URL, DisplayStore) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = dir.appendingPathComponent("helper")
        let body = #"""
            #!/bin/sh
            printf '%s %s %s %s\n' "$1" "$5" "$6" "$8" >> "$0.log"
            if [ "$1" = "probe" ]; then
                echo '{"ok":true,"native":false,"brightness":{"code":16,"current":50,"maximum":100,"ok":true},"volume":{"code":98,"current":20,"maximum":100,"ok":true},"contrast":{"code":18,"current":75,"maximum":100,"ok":true},"mute":{"code":141,"current":2,"maximum":2,"ok":true}}'
                exit
            fi
            if test -f "$0.fail"; then
                echo '{"ok":false,"error":"模拟失败"}'
                exit 1
            fi
            case "$5" in
                brightness) code=16;max=100;;
                volume) code=98;max=100;;
                contrast) code=18;max=100;;
                mute) code=141;max=2;;
                *) exit 4;;
            esac
            printf '{"ok":true,"native":false,"current":%s,"maximum":%s,"verified":true,"code":%s}\n' "$6" "$max" "$code"
            """#
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        return (dir, ControlFixture.make(hardware: HardwareClient(executable: script)))
    }

    private func requests(_ dir: URL) -> [String] {
        let path = dir.appendingPathComponent("helper.log")
        let text = try? String(contentsOf: path, encoding: .utf8)
        return (text ?? "").split(separator: "\n").map(String.init)
    }

    func testMultipleChannelsReadbackAndFailedWrite() async throws {
        let (dir, s) = try stub()
        defer { try? FileManager.default.removeItem(at: dir) }
        let d = s.displays[1]
        d.tuning.allowMute = true
        await s.inspectDisplay(d)
        XCTAssertEqual(d.percentage(.volume), 20)
        XCTAssertEqual(d.hardwareMute, false)
        d.tuning.contrast.minimum = 10
        d.tuning.contrast.maximum = 90
        d.tuning.contrast.inverted = true
        s.adjust(.contrast, to: 25, on: d, immediate: true)
        await s.adjustments.wait(d.key, .contrast)
        XCTAssertEqual(d.readings[.contrast]?.raw, 70)
        XCTAssertEqual(d.percentage(.contrast), 25)
        XCTAssertTrue(s.toggleMute(d))
        await s.adjustments.wait(d.key, .volume)
        XCTAssertTrue(d.isMuted)
        XCTAssertTrue(s.toggleMute(d))
        await s.adjustments.wait(d.key, .volume)
        XCTAssertFalse(d.isMuted)
        try Data().write(to: dir.appendingPathComponent("helper.fail"))
        s.adjust(.volume, to: 40, on: d, immediate: true)
        XCTAssertEqual(d.percentage(.volume), 40)
        await s.adjustments.wait(d.key, .volume)
        XCTAssertEqual(d.percentage(.volume), 20)
        XCTAssertNotNil(d.error)
        XCTAssertFalse(d.busy)
        XCTAssertEqual(requests(dir).filter { $0.contains("set mute") }.count, 2)
        XCTAssertTrue(requests(dir).contains { $0.hasPrefix("set contrast 70 ") })
    }

    func testSafeZeroAndRecoveryFallback() async throws {
        let (dir, s) = try stub()
        defer { try? FileManager.default.removeItem(at: dir) }
        let d = s.displays[3]
        d.tuning.volume.inverted = true
        XCTAssertFalse(s.toggleMute(d))
        d.tuning.volume.inverted = false
        d.tuning.volume.minimum = 20
        XCTAssertFalse(s.toggleMute(d))
        XCTAssertTrue(requests(dir).isEmpty)
        d.tuning.volume.minimum = nil
        XCTAssertTrue(s.toggleMute(d))
        await s.adjustments.wait(d.key, .volume)
        XCTAssertEqual(d.mutedLevel, 50)
        XCTAssertEqual(d.readings[.volume]?.raw, 0)
        XCTAssertTrue(s.toggleMute(d))
        await s.adjustments.wait(d.key, .volume)
        XCTAssertNil(d.mutedLevel)
        XCTAssertEqual(d.readings[.volume]?.raw, 50)
        XCTAssertEqual(requests(dir).count, 2)
    }

    func testSoftwareRangeAvoidsRepeatingMinimumBacklightWrite() async throws {
        let (dir, s) = try stub()
        defer { try? FileManager.default.removeItem(at: dir) }
        let d = s.displays[1]
        d.tuning.crossover = 30
        s.setBrightness(12, for: d, immediate: true)
        await s.waitForBrightness(d)
        XCTAssertEqual(d.hardwarePercent, 0)
        XCTAssertEqual(d.brightness, 12, accuracy: 0.001)
        XCTAssertLessThan(d.shade.dimPercent, 100)
        s.setBrightness(7, for: d, immediate: true)
        await s.waitForBrightness(d)
        XCTAssertEqual(d.brightness, 7, accuracy: 0.001)
        XCTAssertEqual(requests(dir).count, 1)
        s.setBrightness(65, for: d, immediate: true)
        await s.waitForBrightness(d)
        XCTAssertEqual(d.shade.dimPercent, 100)
        XCTAssertEqual(d.hardwarePercent, 50)
        XCTAssertEqual(requests(dir).count, 2)
    }

    func testSkipUnsupportedAndManualReadPolicy() async throws {
        let (dir, s) = try stub()
        defer { try? FileManager.default.removeItem(at: dir) }
        let d = s.displays[1]
        var profile = d.tuning
        profile.ddcEnabled = false
        await s.applyTuning(profile, to: d)
        XCTAssertFalse(d.hardwareAvailable)
        XCTAssertFalse(d.available(.volume))
        XCTAssertTrue(s.sharedDisplays.isEmpty)
        XCTAssertTrue(requests(dir).isEmpty)
        s.adjust(.volume, to: 20, on: d)
        profile.ddcEnabled = true
        profile.readAttempts = 0
        await s.applyTuning(profile, to: d)
        XCTAssertTrue(requests(dir).isEmpty)
        await s.inspectDisplay(d)
        XCTAssertTrue(d.hardwareAvailable)
        XCTAssertTrue(d.available(.volume))
        XCTAssertEqual(requests(dir).count, 1)
        XCTAssertTrue(requests(dir)[0].hasPrefix("probe "))
    }

    func testPreviewRestoresOnlyTheUnchangedSoftwareTarget() async throws {
        let (dir, s) = try stub()
        defer { try? FileManager.default.removeItem(at: dir) }
        let d = s.displays[2]
        _ = await s.previewSoftwareDim(on: d, duration: .milliseconds(2))
        XCTAssertEqual(d.brightness, 100)
        XCTAssertEqual(d.shade.opacity, 0)
        let task = Task { await s.previewSoftwareDim(on: d, duration: .milliseconds(80)) }
        for _ in 0..<80 where d.brightness != 80 { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(d.brightness, 80)
        s.setBrightness(63, for: d)
        _ = await task.value
        XCTAssertEqual(d.brightness, 63)
        _ = await s.previewSoftwareDim(on: s.displays[0], duration: .milliseconds(2))
        XCTAssertTrue(requests(dir).isEmpty)
        XCTAssertEqual(s.displays[0].brightness, 83)
    }

    func testNativeAndExternalUpdatesOnlySynchronizeWhenRequested() async throws {
        let (dir, s) = try stub()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = s.displays[0]
        let target = s.displays[1]
        s.nativeChanged(id: source.id, percent: 80)
        s.nativeChanged(id: source.id, percent: 65)
        XCTAssertEqual(target.brightness, 75)
        s.controls.syncApple = true
        s.nativeChanged(id: source.id, percent: 55)
        await s.waitForBrightness(target)
        await s.waitForBrightness(s.displays[3])
        XCTAssertEqual(target.brightness, 65)
        XCTAssertEqual(s.displays[2].brightness, 90)
        s.competingController = true
        s.nativeChanged(id: source.id, percent: 40)
        XCTAssertEqual(target.brightness, 65)
        XCTAssertEqual(requests(dir).count, 2)
    }
}
