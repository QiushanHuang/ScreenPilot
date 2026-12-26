import Combine
import XCTest
import DisplayCore
@testable import ScreenPilot

private final class SimulatedUSBSource: USBEventSource {
    private let lock = NSLock()
    private var send: ((Int) -> Void)?
    private var samples: [[USBInputDevice]?]
    private var reads = 0
    private let registrationWorks: Bool
    private let stopped: XCTestExpectation?

    init(_ samples: [[USBInputDevice]?], registrationWorks: Bool = true, stopped: XCTestExpectation? = nil) {
        self.samples = samples
        self.registrationWorks = registrationWorks
        self.stopped = stopped
    }

    var scanCount: Int { lock.withLock { reads } }
    func notify(_ count: Int = 1) { lock.withLock { send }?(count) }

    func install(on queue: DispatchQueue, changed: @escaping @Sendable () -> Void) -> Bool {
        XCTAssertFalse(Thread.isMainThread)
        lock.withLock {
            send = { count in
                queue.async { for _ in 0..<count { changed() } }
            }
        }
        return registrationWorks
    }

    func scan() -> [USBInputDevice]? {
        XCTAssertFalse(Thread.isMainThread)
        return lock.withLock {
            reads += 1
            guard !samples.isEmpty else { XCTFail("Unexpected USB scan"); return nil }
            return samples.removeFirst()
        }
    }

    func stop() {
        XCTAssertFalse(Thread.isMainThread)
        lock.withLock { send = nil }
        stopped?.fulfill()
    }
}

@MainActor final class USBInventoryTests: XCTestCase {
    let keyboard = USBInputDevice(id: "0011:0022:00000001:6", label: "Keyboard", keyboard: true)
    let mouse = USBInputDevice(id: "0011:0022:00000002:2", label: "Mouse", keyboard: false)

    private func sample(_ inventory: USBInventory, _ action: () -> Void) async {
        let received = expectation(description: "Main-thread inventory update")
        inventory.changed = { _ in
            XCTAssertTrue(Thread.isMainThread)
            received.fulfill()
        }
        action()
        await fulfillment(of: [received], timeout: 3)
        inventory.changed = nil
    }

    func testPausedLinkStopsMonitoringButSettingsCanStillListDevices() async {
        let stopped = expectation(description: "Paused link released the watcher")
        let ready = expectation(description: "Visible settings populated")
        let source = SimulatedUSBSource([[keyboard]], stopped: stopped)
        var starts = 0
        let inventory = USBInventory { starts += 1; return source }
        let automation = InputAutomation(defaults: nil, inventory: inventory, linkAvailable: false)
        automation.keyboardID = keyboard.id
        automation.enabled = true
        automation.configure()
        XCTAssertEqual(starts, 0)
        let token = inventory.$watching.filter { $0 }.first().sink { _ in ready.fulfill() }
        automation.setSettingsVisible(true)
        await fulfillment(of: [ready], timeout: 3)
        token.cancel()
        XCTAssertEqual(starts, 1)
        automation.setLinkAvailable(true)
        automation.setSettingsVisible(false)
        XCTAssertTrue(inventory.watching)
        automation.setLinkAvailable(false)
        await fulfillment(of: [stopped], timeout: 3)
        XCTAssertFalse(inventory.watching)
        XCTAssertTrue(automation.enabled, "Pausing must preserve the user's preference")
    }

    func testPreviewHasNoLiveSource() async {
        let automation = InputAutomation(preview: true)
        XCTAssertFalse(automation.enabled)
        XCTAssertTrue(automation.keyboardID.isEmpty)
        automation.inventory.devices = [keyboard]
        automation.keyboardID = keyboard.id
        automation.enabled = true
        automation.configure()
        automation.setSettingsVisible(true)
        automation.inventory.retry()
        automation.setSettingsVisible(false)
        XCTAssertTrue(automation.inventory.watching)
        XCTAssertFalse(automation.inventory.scanning)
        XCTAssertEqual(automation.inventory.devices, [keyboard])
    }

    func testMonitoringIsSharedAndReleasedWhenNeitherSettingsNorAutomationNeedsIt() async {
        let stopped = expectation(description: "Watcher released")
        let ready = expectation(description: "Settings populated")
        let source = SimulatedUSBSource([[keyboard]], stopped: stopped)
        var starts = 0
        let inventory = USBInventory { starts += 1; return source }
        let automation = InputAutomation(defaults: nil, inventory: inventory)
        let token = inventory.$watching.filter { $0 }.first().sink { _ in ready.fulfill() }
        XCTAssertEqual(starts, 0)
        automation.setSettingsVisible(true)
        automation.setSettingsVisible(true)
        await fulfillment(of: [ready], timeout: 3)
        token.cancel()
        XCTAssertEqual(inventory.devices, [keyboard])
        automation.keyboardID = keyboard.id
        automation.enabled = true
        automation.configure()
        automation.setSettingsVisible(false)
        XCTAssertTrue(inventory.watching)
        XCTAssertEqual(starts, 1)
        automation.enabled = false
        automation.configure()
        await fulfillment(of: [stopped], timeout: 3)
        XCTAssertFalse(inventory.watching)
        XCTAssertTrue(inventory.devices.isEmpty)
        XCTAssertEqual(source.scanCount, 1)
    }

    func testNotificationBurstIsOneScanAndUnchangedConfirmationReachesGate() async {
        let source = SimulatedUSBSource([[], [keyboard], [keyboard]])
        let inventory = USBInventory { source }
        await sample(inventory) { inventory.setMonitoring(true) }
        await sample(inventory) { source.notify(100) }
        XCTAssertEqual(inventory.devices, [keyboard])
        XCTAssertEqual(source.scanCount, 2) // initial snapshot plus one batch
        await sample(inventory) { inventory.confirm() }
        XCTAssertEqual(source.scanCount, 3)
        inventory.setMonitoring(false)
    }

    func testSelectedArrivalFiresOnceAndDisableDropsPendingConfirmation() async {
        let source = SimulatedUSBSource([[]])
        let inventory = USBInventory { source }
        let automation = InputAutomation(defaults: nil, inventory: inventory)
        var requests: [String] = []
        automation.onMac = { requests.append($0) }
        let ready = expectation(description: "Baseline delivered")
        let token = inventory.$watching.filter { $0 }.first().sink { _ in ready.fulfill() }
        automation.keyboardID = keyboard.id
        automation.enabled = true
        automation.configure()
        await fulfillment(of: [ready], timeout: 3)
        token.cancel()
        let now = ProcessInfo.processInfo.systemUptime
        inventory.devices = [keyboard]
        inventory.changed?(now + 4)
        XCTAssertTrue(requests.isEmpty)
        inventory.changed?(now + 5.1)
        inventory.changed?(now + 6)
        XCTAssertEqual(requests, ["usb_mac_lan"])
        inventory.devices = []
        inventory.changed?(now + 10)
        inventory.devices = [keyboard]
        inventory.changed?(now + 11)
        // A backlog of worker events must not issue requests back to back.
        inventory.changed?(now + 12.1)
        XCTAssertEqual(requests, ["usb_mac_lan"])
        inventory.devices = []
        inventory.changed?(now + 18)
        inventory.devices = [keyboard]
        inventory.changed?(now + 19)
        automation.enabled = false
        automation.configure()
        inventory.changed?(now + 20.1)
        XCTAssertEqual(requests, ["usb_mac_lan"])
    }

    func testRapidCloseAndReopenRejectsQueuedResultsFromOldSession() async {
        var sources = [SimulatedUSBSource([[keyboard]]), SimulatedUSBSource([[mouse]])]
        let inventory = USBInventory { sources.removeFirst() }
        var deliveries: [[USBInputDevice]] = []
        let fresh = expectation(description: "New session observed")
        inventory.changed = { [weak inventory] _ in
            guard let inventory else { return }
            deliveries.append(inventory.devices)
            if inventory.devices == [self.mouse] { fresh.fulfill() }
        }
        inventory.setMonitoring(true)
        inventory.setMonitoring(false)
        inventory.setMonitoring(true)
        await fulfillment(of: [fresh], timeout: 3)
        XCTAssertEqual(deliveries, [[mouse]])
        inventory.setMonitoring(false)
    }

    func testRegistrationFailureReleasesResourcesAndReadFailureCanRecover() async {
        let stopped = expectation(description: "Partial registration released")
        let failing = SimulatedUSBSource([], registrationWorks: false, stopped: stopped)
        let working = SimulatedUSBSource([nil, [keyboard], nil, nil, [mouse]])
        var sources = [failing, working]
        let inventory = USBInventory { sources.removeFirst() }
        await sample(inventory) { inventory.setMonitoring(true) }
        await fulfillment(of: [stopped], timeout: 3)
        XCTAssertFalse(inventory.watching)
        XCTAssertNotNil(inventory.issue)
        XCTAssertEqual(failing.scanCount, 0)
        await sample(inventory) { inventory.retry() }
        XCTAssertTrue(inventory.watching)
        XCTAssertNil(inventory.issue)
        XCTAssertEqual(inventory.devices, [keyboard])
        await sample(inventory) { working.notify() }
        XCTAssertFalse(inventory.watching)
        XCTAssertNotNil(inventory.issue)
        XCTAssertTrue(inventory.devices.isEmpty)
        await sample(inventory) { working.notify() }
        XCTAssertTrue(inventory.watching)
        XCTAssertNil(inventory.issue)
        XCTAssertEqual(inventory.devices, [mouse])
        inventory.setMonitoring(false)
    }
}
