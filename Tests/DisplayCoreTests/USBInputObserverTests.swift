import XCTest
@testable import DisplayCore

final class USBInputObserverTests: XCTestCase {
    private let keyboard = "1133:504B:00000011:6"
    private let second = "1133:504B:00000022:6"
    private let mouse = "1133:504B:00000011:2"
    private var observer = USBInputObserver(time: 0)

    private func device(_ id: String, _ instances: Set<UInt64> = [1]) -> USBInputDevice {
        USBInputDevice(id: id, label: "Receiver", keyboard: id.hasSuffix(":6"), instances: instances)
    }

    private func step(_ devices: [USBInputDevice], at time: Double,
                      anyPort: Bool = false, mode: InputTriggerMode = .keyboard) -> USBInputObserver.Action {
        observer.observe(devices, keyboardID: keyboard, mouseID: mouse, anyPort: anyPort, mode: mode, time: time)
    }

    func testDelayedFirstSnapshotAndStartupChangesOnlyEstablishBaseline() {
        XCTAssertEqual(step([device(keyboard)], at: 10), .idle)
        XCTAssertEqual(step([device(keyboard)], at: 11.1), .idle)
        observer.reset(time: 12)
        XCTAssertEqual(step([], at: 12), .idle)
        XCTAssertEqual(step([device(keyboard)], at: 14.9), .idle)
        XCTAssertEqual(step([device(keyboard)], at: 16), .idle)
    }

    func testNoFollowUpOnRemovalOrUnselectedDeviceAndNoFireAfterUnplug() {
        XCTAssertEqual(step([device(keyboard)], at: 0), .idle)
        XCTAssertEqual(step([], at: 4), .idle)
        XCTAssertEqual(step([device(second), device(mouse)], at: 5), .idle)
        XCTAssertEqual(step([device(keyboard)], at: 6), .verify)
        XCTAssertEqual(step([], at: 6.6), .idle)
        XCTAssertEqual(step([], at: 8), .idle)
    }

    func testCoalescedReplugOnSamePortMustSettleAndRespectCooldown() {
        XCTAssertEqual(step([device(keyboard)], at: 0), .idle)
        XCTAssertEqual(step([device(keyboard, [2])], at: 4), .verify)
        XCTAssertEqual(step([device(keyboard, [3])], at: 4.8), .verify)
        XCTAssertEqual(step([device(keyboard, [3])], at: 5.1), .verify)
        XCTAssertEqual(step([device(keyboard, [3])], at: 5.9), .trigger)
        XCTAssertEqual(step([device(keyboard, [3])], at: 6), .idle)
        XCTAssertEqual(step([device(keyboard, [4])], at: 7), .verify)
        XCTAssertEqual(step([device(keyboard, [4])], at: 8.1), .idle)
        XCTAssertEqual(step([device(keyboard, [4])], at: 11), .idle)
    }

    func testPartialReplacementAndUnavailableIdentityAreNotReplugs() {
        XCTAssertEqual(step([device(keyboard, [1, 2])], at: 0), .idle)
        XCTAssertEqual(step([device(keyboard, [2, 3])], at: 4), .idle)
        XCTAssertEqual(step([device(keyboard, [0])], at: 6), .idle)
        XCTAssertEqual(step([device(keyboard, [4])], at: 8), .idle)
        XCTAssertEqual(step([device(keyboard, [5]), device(mouse)], at: 10, mode: .mouse), .verify)
        XCTAssertEqual(step([device(keyboard, [6]), device(mouse)], at: 11.1, mode: .mouse), .trigger)
        XCTAssertEqual(step([device(keyboard, [7]), device(mouse)], at: 17, mode: .mouse), .idle)
    }

    func testResetAfterFailureDropsPendingAndRetainsTriggerConditions() {
        XCTAssertEqual(step([], at: 0, anyPort: true, mode: .both), .idle)
        XCTAssertEqual(step([device(second)], at: 4, anyPort: true, mode: .both), .idle)
        let attached = [device(second), device(mouse)]
        XCTAssertEqual(step(attached, at: 5, anyPort: true, mode: .both), .verify)
        observer.reset(time: 5.5)
        XCTAssertEqual(step(attached, at: 10, anyPort: true, mode: .both), .idle)
        XCTAssertEqual(step([], at: 11, anyPort: true, mode: .both), .idle)
        XCTAssertEqual(step(attached, at: 12, anyPort: true, mode: .both), .verify)
        XCTAssertEqual(step(attached, at: 13.1, anyPort: true, mode: .both), .trigger)
    }
}
