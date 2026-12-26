import AppKit
import DisplayCore
import XCTest

@testable import ScreenPilot

@MainActor enum ControlFixture {
    static func make(hardware: HardwareClient? = nil) -> DisplayStore {
        let store = WorkspaceFixture.make(count: 4, hardware: hardware)
        for index in store.displays.indices {
            let previous = store.displays[index]
            let name = ["内置显示屏", "Studio 4K", "Portrait", "Studio 4K"][index]
            let d = DisplayModel(
                key: previous.key, number: previous.number, name: name,
                builtIn: index == 0, frame: previous.frame, isMain: previous.isMain, detail: previous.detail)
            d.probing = false
            d.duplicateIndex = index == 1 ? 1 : index == 3 ? 2 : nil
            if index != 2 {
                let hp = [83, 75, 0, 71][index]
                d.brightness = Double(hp)
                d.maximum = 100
                d.hardwarePercent = Double(hp)
                d.mode = .hardware
                d.readings[.brightness] = MonitorReading(raw: hp, maximum: 100, code: 16, percent: Double(hp))
                if index != 0 {
                    let vol = index == 1 ? 0 : 50
                    d.readings[.volume] = MonitorReading(raw: vol, maximum: 100, code: 98, percent: Double(vol))
                    d.readings[.contrast] = MonitorReading(raw: 75, maximum: 100, code: 18, percent: 75)
                }
            }
            store.displays[index] = d
        }
        return store
    }
}

@MainActor final class MonitorControlTests: XCTestCase {
    func testDisplayGroupsRespectAllMenuChoicesAndDeviceCapabilities() async {
        let s = ControlFixture.make()
        let a = AppDelegate(store: s)
        let pointer = CGPoint(x: -420, y: 150)
        let groups = a.sliderGroups(at: pointer)
        XCTAssertEqual(groups.map { $0[0].title }, ["Studio 4K (1)", "Portrait", "Studio 4K (2)", "内置显示屏"])
        XCTAssertEqual(groups.map { $0[0].menuChannels(s.controls).count }, [2, 1, 2, 1])
        s.controls.showContrast = true
        XCTAssertEqual(s.displays[1].menuChannels(s.controls), [.brightness, .volume, .contrast])
        s.controls.menuLayout = .current
        XCTAssertEqual(a.sliderGroups(at: pointer).first?.first?.title, "Portrait")
        s.controls.showApple = false
        s.controls.menuLayout = .merged
        XCTAssertEqual(a.sliderGroups(at: pointer).first?.count, 3)
        s.controls.showBrightness = false
        XCTAssertEqual(a.sliderGroups(at: pointer).first?.count, 2)
        s.controls.showVolume = false
        s.controls.showContrast = false
        s.controls.presence = .available
        XCTAssertFalse(a.menuIsVisible)
        s.blackout(s.displays[0])
        XCTAssertTrue(a.menuIsVisible)
        s.restoreAll()
        s.controls.presence = .hidden
        XCTAssertFalse(a.menuIsVisible)
        s.controls.presence = .always
        XCTAssertTrue(a.menuIsVisible)
    }

    func testRoutingModifiersAndMissingTargetsAreNotRedirectedToAnotherScreen() async {
        let s = ControlFixture.make()
        func route(_ key: MediaKey, _ flags: NSEvent.ModifierFlags = [], nativeVolume: Bool = false) -> KeyRouting
            .Target?
        {
            KeyRouting.resolve(
                key: key, flags: flags, preferences: s.controls, displays: s.displays,
                cursor: CGPoint(x: 1950, y: 300), focused: CGRect(x: -920, y: 200, width: 1040, height: 600),
                audioName: "Studio 4K", nativeVolume: nativeVolume)
        }
        XCTAssertEqual(route(.brightnessUp)?.screens.map(\.number), [2])
        XCTAssertEqual(route(.brightnessUp, [.control])?.screens.map(\.number), [1])
        XCTAssertEqual(route(.brightnessUp, [.control, .command])?.screens.map(\.number), [2, 3, 4])
        XCTAssertEqual(route(.brightnessDown, [.option, .shift])?.fine, true)
        XCTAssertEqual(route(.brightnessUp, [.control, .command, .option])?.key, .contrastUp)
        XCTAssertNil(route(.brightnessDown, [.option]))
        XCTAssertNil(route(.volumeUp, nativeVolume: true))
        s.controls.brightnessTarget = .window
        XCTAssertEqual(route(.brightnessUp)?.screens.map(\.number), [3])
        XCTAssertNil(route(.contrastDown))
        s.controls.volumeTarget = .audio
        XCTAssertNil(route(.volumeDown), "Duplicate device names must never pick a random port")
        s.displays[1].tuning.audioDeviceName = "Other"
        XCTAssertEqual(route(.volumeUp)?.screens.map(\.number), [4])
        s.displays[3].tuning.keyboardEnabled = false
        XCTAssertNil(route(.volumeDown))
        s.controls.volumeTarget = .all
        XCTAssertEqual(route(.volumeUp)?.screens.map(\.number), [2])
        s.displays[1].isDisconnected = true
        XCTAssertNil(route(.mute))
    }

    func testLatestIntentSurvivesSlowDeviceAndDoesNotSpawnMoreWorkers() async throws {
        let q = AdjustmentQueue()
        let d = DeviceKey(id: 99, uuid: "mock", location: "test")
        var sent: [Int] = []
        q.submit(for: d, channel: .brightness, immediate: true) {
            sent.append(1)
            try? await Task.sleep(for: .milliseconds(95))
        }
        for _ in 0..<100 where sent.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        for i in 2...201 {
            q.submit(for: d, channel: .brightness, immediate: true) { sent.append(i) }
        }
        await q.wait(d, .brightness)
        XCTAssertEqual(sent, [1, 201])
        XCTAssertFalse(q.contains(d, .brightness))
        q.submit(for: d, channel: .volume, immediate: false) { sent.append(300) }
        q.cancelAll()
        try await Task.sleep(for: .milliseconds(110))
        XCTAssertEqual(sent, [1, 201])
    }

    func testProfileValidationRejectsCrossFeatureCodesOrInvertedBounds() async throws {
        let current = ChannelTuning()
        var fields = CalibrationDraft(current)
        fields.low = "50"
        fields.high = "20"
        XCTAssertThrowsError(try fields.validated(channel: .brightness, base: current, reading: nil))
        fields.high = "95"
        fields.codes = "60"
        XCTAssertThrowsError(try fields.validated(channel: .brightness, base: current, reading: nil))
        fields.codes = "10, 6B"
        XCTAssertEqual(try fields.validated(channel: .brightness, base: current, reading: nil).minimum, 50)
        fields.high = "102"
        let probe = MonitorReading(raw: 90, maximum: 100, code: 16, percent: 90)
        XCTAssertThrowsError(try fields.validated(channel: .brightness, base: current, reading: probe))
    }

    func testPerScreenGammaDimmingPreservesCalibrationAndForeignChanges() async throws {
        let key = DeviceKey(id: 77, uuid: "fixture", location: "mock")
        let base = GammaDimming.Table(red: [0, 0.4, 1], green: [0, 0.45, 1], blue: [0, 0.5, 0.9])
        var current = base
        var writes = 0
        let gamma = GammaDimming(
            read: { _ in current },
            write: { _, next in
                current = next
                writes += 1
                return true
            })
        XCTAssertTrue(gamma.dim(key, percent: 60))
        XCTAssertTrue(gamma.dim(key, percent: 50))
        XCTAssertTrue(current.matches(base.scaled(0.5)))
        gamma.restoreAll()
        XCTAssertTrue(current.matches(base))
        XCTAssertTrue(gamma.dim(key, percent: 30))
        current = base.scaled(0.9)
        XCTAssertFalse(gamma.dim(key, percent: 20))
        gamma.restoreAll()
        XCTAssertTrue(current.matches(base.scaled(0.9)))
        XCTAssertEqual(writes, 4)
        XCTAssertFalse(gamma.dim(key, percent: 0))
    }

    func testUpdateTagsAndControlPreferencesRoundtrip() async throws {
        XCTAssertEqual(UpdateChecker.version("v1.10.0"), [1, 10, 0])
        XCTAssertNil(UpdateChecker.version("garbage"))
        XCTAssertNil(UpdateChecker.version("v2.3.0-beta"))
        var options = ControlPreferences()
        options.menuLayout = .current
        options.style = .icons
        options.snap = true
        options.showApple = false
        options.shortcuts[.mute] = MediaShortcut(keyCode: 46, modifiers: [.command, .shift])
        let data = try JSONEncoder().encode(options)
        XCTAssertEqual(try JSONDecoder().decode(ControlPreferences.self, from: data), options)
    }
}

extension MonitorControlTests {
    func testStationaryGroupThumbHasNoCommit() async {
        XCTAssertFalse(ControlSlider.changed(from: 50, to: 50))
        XCTAssertFalse(ControlSlider.changed(from: 50, to: 50.000001))
        XCTAssertTrue(ControlSlider.changed(from: 50, to: 51))
    }

    func testSleepNeedsAnAdjustablePanelBeforeChangingAnyOutput() async {
        let store = ControlFixture.make()
        store.displays[0].tuning.brightness.enabled = false
        XCTAssertTrue(store.canUseOnlyBuiltIn)
        XCTAssertFalse(store.canUseSleep)
        await store.onlyBuiltIn(sleep: true)
        XCTAssertTrue(store.banner.contains("内置屏亮度"))
        XCTAssertNil(store.connection.directory)
        XCTAssertEqual(store.liveDisplays.count, 4)
    }

    func testChangingACalibrationCannotRestoreAnOldVolume() async {
        let s = ControlFixture.make()
        let d = s.displays[3]
        d.mutedLevel = 57
        d.tuning.volume.curve = 4
        var new = d.tuning
        new.volume.curve = 0.25
        await s.applyTuning(new, to: d)
        XCTAssertNil(d.mutedLevel)
        XCTAssertFalse(d.isMuted)
    }

    func testGammaRestoreFailureRemainsRetriable() async {
        let key = DeviceKey(id: 45, uuid: "test", location: "fixture")
        let base = GammaDimming.Table(red: [0,1], green: [0,1], blue: [0,1])
        var current = base
        var failed = false
        let gamma = GammaDimming(read: { _ in failed ? nil : current },
                                 write: { _, next in current = next; return true })
        XCTAssertTrue(gamma.dim(key, percent: 5))
        failed = true
        XCTAssertFalse(gamma.dim(key, percent: 8))
        XCTAssertFalse(gamma.restore(key))
        XCTAssertEqual(gamma.restoreAll(), [key])
        failed = false
        XCTAssertTrue(gamma.restoreAll().isEmpty)
        XCTAssertTrue(current.matches(base))
    }

    func testShortcutRecordingDoesNotSynchronizeOtherScreens() async {
        let store = ControlFixture.make()
        store.controls.syncApple = true
        store.recordingShortcut = true
        store.nativeChanged(id: store.displays[0].id, percent: 90)
        store.nativeChanged(id: store.displays[0].id, percent: 30)
        XCTAssertEqual(store.displays[1].brightness, 75)
        XCTAssertEqual(store.displays[2].brightness, 100)
    }
}
