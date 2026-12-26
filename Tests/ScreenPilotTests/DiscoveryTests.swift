import DisplayCore
import XCTest

@testable import ScreenPilot

@MainActor final class DiscoveryTests: XCTestCase {
    func testBurstIsCoalescedButCoversAreClearedImmediately() async throws {
        var lists = 0
        let store = DisplayStore(
            preview: true,
            screens: {
                lists += 1
                return []
            })
        let display = WorkspaceFixture.make().displays[2]
        store.displays = [display]
        store.blackout(display)
        for _ in 0..<100 { store.topologyChanged() }
        XCTAssertFalse(display.shade.blackedOut)
        XCTAssertFalse(display.preview)
        XCTAssertTrue(store.scanning)
        XCTAssertEqual(lists, 0)
        for _ in 0..<200 where store.scanning { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(store.scanning)
        XCTAssertEqual(lists, 1)
        XCTAssertTrue(store.displays.isEmpty)
    }

    func testListFailureReusesNeitherOldGeometryNorHardwareIdentity() async throws {
        let previous = WorkspaceFixture.make().displays[1]
        let mapping = VerifiedInput(
            uuid: previous.key.uuid, location: previous.key.location, value: 18, label: "Windows")
        let replacement = ScreenDescriptor(
            id: previous.id, name: "替换屏幕", builtIn: false,
            frame: CGRect(x: -2300, y: 500, width: 2000, height: 1200),
            isMain: true, detail: "2000 × 1200")
        let store = DisplayStore(preview: true, mappings: [mapping], screens: { [replacement] })
        store.displays = [previous]
        XCTAssertEqual(store.sharedDisplays.count, 1)
        await store.refresh()
        let latest = try XCTUnwrap(store.displays.first)
        XCTAssertEqual(latest.frame, replacement.frame)
        XCTAssertEqual(latest.title, replacement.name)
        XCTAssertNotEqual(latest.key, previous.key)
        XCTAssertEqual(latest.mode, .software)
        XCTAssertTrue(latest.canAdjust)
        XCTAssertTrue(store.sharedDisplays.isEmpty)
        XCTAssertFalse(store.supportsDisconnect(latest))
        store.blackout(previous)
        XCTAssertFalse(previous.shade.blackedOut)
    }

    func testPairingAndInputConfigurationHaveIndependentLifetimes() async {
        let store = WorkspaceFixture.make()
        let bridge = store.windowsBridge
        let peer = bridge.pairingSession
        let rules = store.inputAutomation.session
        bridge.paused = true
        bridge.paused = false
        XCTAssertNotEqual(bridge.pairingSession, peer)
        XCTAssertEqual(store.inputAutomation.session, rules)
        store.inputAutomation.configure()
        XCTAssertNotEqual(store.inputAutomation.session, rules)
        let configuration = store.inputAutomation.session
        store.inputAutomation.resetAfterWake()
        XCTAssertNotEqual(store.inputAutomation.session, configuration)
        XCTAssertFalse(store.pollingEnabled)
    }

    func testIdenticalFailuresDoNotInvalidateTheWindowAndStopClearsStatus() async {
        let bridge = WindowsBridgeControl(preview: true)
        var changes = 0
        let observation = bridge.objectWillChange.sink { changes += 1 }
        for _ in 0..<100 { bridge.reportArrivalProblem("不可用") }
        XCTAssertEqual(changes, 1)
        bridge.cancelArrival()
        XCTAssertNil(bridge.arrivalProblem)
        observation.cancel()
    }
}
