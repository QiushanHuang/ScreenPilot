import DisplayCore
import XCTest

@testable import ScreenPilot

@MainActor
enum WorkspaceFixture {
    static func make(
        count: Int = 3, mapped: Bool = true, hardware: HardwareClient? = nil, tools: ConnectionDriver.Tools? = nil
    ) -> DisplayStore {
        let screens: [(String, CGRect, Double)] = [
            ("内置显示屏", CGRect(x: 0, y: 0, width: 1728, height: 1117), 64),
            ("Studio · 主工作区", CGRect(x: 1728, y: 0, width: 2560, height: 1440), 78),
            ("阅读屏", CGRect(x: -1440, y: -300, width: 1440, height: 2560), 100),
            ("另一台相同型号的显示器", CGRect(x: 100, y: 1480, width: 1920, height: 1080), 36),
        ]
        let displays = screens.prefix(count).enumerated().map { index, screen in
            let n = index + 1
            let key = DeviceKey(
                id: UInt32(10000 + n), uuid: "0000000\(n)-1111-1111-1111-FFFFFFFFFFFF", location: "port\(n)")
            let d = DisplayModel(
                key: key, number: n, name: screen.0, builtIn: n == 1, frame: screen.1,
                isMain: n == 1, detail: n == 1 ? "3456 × 2234 · 120 Hz" : "3840 × 2160 · 60 Hz")
            if n != 3 {
                d.mode = .hardware
                d.maximum = 100
                d.hardwarePercent = screen.2
            }
            d.brightness = screen.2
            d.probing = false
            d.note = ""
            d.inputSupported = n == 2
            d.powerSupported = n == 2
            return d
        }
        let rules = displays.filter { mapped && $0.number == 2 }.map {
            VerifiedInput(uuid: $0.key.uuid, location: $0.key.location, value: 18, label: "Windows")
        }
        let store = DisplayStore(preview: true, mappings: rules, hardware: hardware, connectionTools: tools)
        store.displays = displays
        store.recoveryShortcutAvailable = true
        store.banner = ""
        return store
    }
}

@MainActor final class DisplayStoreTests: XCTestCase {
    func testInitialPageAndSettingsLink() async {
        let nav = AppNavigation()
        XCTAssertEqual(nav.page, .displays)
        nav.settings(.pairing)
        XCTAssertEqual(nav.page, .settings)
        XCTAssertEqual(nav.category, .pairing)
    }

    func testPresetsDoNotExecuteOrAllowInvalidEdits() async {
        let store = WorkspaceFixture.make(count: 2)
        let selected = Set(store.displays.map { OutputTarget($0.key) })
        XCTAssertFalse(store.saveOutputPreset(name: "全部", targets: selected, recovery: .manual))
        XCTAssertFalse(store.saveOutputPreset(name: " ", targets: [selected.first!], recovery: .manual))
        XCTAssertTrue(store.saveOutputPreset(name: " 工作 ", targets: [selected.first!], recovery: .preview))
        let id = store.outputPresets[0].id
        XCTAssertFalse(store.saveOutputPreset(name: "覆盖", targets: selected, recovery: .manual, replacing: id))
        XCTAssertEqual(store.outputPresets[0].name, "工作")
        XCTAssertEqual(store.liveDisplays.count, 2)
        XCTAssertNil(store.connection.directory)
        XCTAssertTrue(store.connectionUUIDs.isEmpty)
    }

    func testMissingOutputsCannotProduceEmptyScenesOrFalseSuccess() async {
        let store = WorkspaceFixture.make(count: 1)
        let panel = store.displays[0]
        XCTAssertTrue(store.saveScene(name: "会客"))
        panel.isDisconnected = true
        XCTAssertFalse(store.saveScene(name: "不可用"))
        XCTAssertEqual(store.scenes.count, 1)
        store.apply(store.scenes[0])
        XCTAssertTrue(store.banner.contains("未应用"))
    }

    func testSoftwareBlackoutKeepsPriorDimmingAndEmergencyRecoveryClearsIt() async {
        let store = WorkspaceFixture.make()
        let d = store.displays[2]
        store.setBrightness(43, for: d)
        store.blackout(d)
        XCTAssertTrue(d.preview)
        XCTAssertEqual(d.shade.opacity, 1)
        store.keepBlackout(d)
        XCTAssertFalse(d.preview)
        store.restore(d)
        XCTAssertEqual(d.shade.opacity, 0.57, accuracy: 0.01)
        store.blackout(d)
        store.restoreAll()
        XCTAssertEqual(d.shade.opacity, 0)
        XCTAssertFalse(d.preview)
        XCTAssertEqual(d.brightness, 100)
        XCTAssertEqual(store.overlays.count, 0)
    }

    func testStaleOrUnavailableSliderAndMenuTargetsAreIgnored() async {
        let store = WorkspaceFixture.make()
        let removed = store.displays.removeLast()
        store.setBrightness(40, for: removed)
        store.blackout(removed)
        XCTAssertEqual(removed.brightness, 100)
        XCTAssertFalse(removed.shade.blackedOut)
        let shared = store.sharedDisplays[0]
        XCTAssertTrue(store.canSwitchToWindows(shared, disconnect: true))
        XCTAssertFalse(store.canSwitchToMac(shared))
        XCTAssertFalse(store.pollingEnabled)
        store.displays = [shared]
        XCTAssertFalse(store.canSwitchToWindows(shared, disconnect: true))
        XCTAssertTrue(store.canSwitchToWindows(shared, disconnect: false))
        store.scanning = true
        XCTAssertFalse(store.canSwitchToWindows(shared, disconnect: false))
        XCTAssertFalse(store.canUseOnlyBuiltIn)
    }

    func testHardwareKeyboardBurstAndReadbackUseOneLatestTarget() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = root.appendingPathComponent("mock")
        let script = #"""
            #!/bin/sh
            printf '%s\n' "$6" >> "$0.requests"
            printf '{"ok":true,"current":%s,"maximum":100,"verified":true}\n' "$6"
            """#
        try script.write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
        let store = WorkspaceFixture.make(hardware: HardwareClient(executable: fake))
        let d = store.displays[0]
        for n in 5...92 { store.setBrightness(Double(n), for: d) }
        XCTAssertEqual(d.brightness, 92)
        XCTAssertEqual(d.hardwarePercent, 64)
        for _ in 0..<150 where d.hardwarePercent != 92 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(d.hardwarePercent, 92)
        XCTAssertFalse(d.writingBrightness)
        store.setBrightness(55, for: d)
        store.selectMode(.software, for: d)
        try await Task.sleep(for: .milliseconds(240))
        XCTAssertEqual(try String(contentsOf: fake.appendingPathExtension("requests"), encoding: .utf8), "92\n")
    }
}
