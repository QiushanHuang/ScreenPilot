import AppKit
import XCTest

@testable import ScreenPilot

private final class FakeBrightnessSource: BrightnessSignalSource, @unchecked Sendable {
    private let lock = NSLock()
    private var callbacks: [UInt32: Signal] = [:]
    private var next: UInt32 = 1
    private var levels: [CGDirectDisplayID: Float] = [:]
    private var count = 0
    private let invalidID: CGDirectDisplayID?
    private let beforeRead: (@Sendable () -> Void)?

    init(failing id: CGDirectDisplayID? = nil, beforeRead: (@Sendable () -> Void)? = nil) {
        invalidID = id
        self.beforeRead = beforeRead
    }

    var installed: Int { lock.withLock { callbacks.count } }
    var reads: Int { lock.withLock { count } }

    func register(_ display: CGDirectDisplayID, signal: @escaping Signal) -> UInt32? {
        guard display != invalidID else { return nil }
        return lock.withLock {
            let token = next
            next += 1
            callbacks[token] = signal
            return token
        }
    }
    func unregister(_ display: CGDirectDisplayID, token: UInt32) {
        let _ = lock.withLock { callbacks.removeValue(forKey: token) }
    }
    func read(_ display: CGDirectDisplayID) -> Float? {
        XCTAssertFalse(Thread.isMainThread)
        let result = lock.withLock { count += 1; return levels[display] }
        beforeRead?()
        return result
    }
    func set(_ display: CGDirectDisplayID, ratio: Float) {
        lock.withLock { levels[display] = ratio }
    }
    func signal(_ token: UInt32) -> Signal? { lock.withLock { callbacks[token] } }
}

@MainActor final class NativeBrightnessObserverTests: XCTestCase {
    func testNotificationBurstsReadCurrentValuesAndCoalescePerDisplay() async throws {
        let source = FakeBrightnessSource()
        let observer = NativeBrightnessObserver(source: source)
        var received: [CGDirectDisplayID: Double] = [:]
        let changed = expectation(description: "Values on two screens")
        changed.expectedFulfillmentCount = 2
        observer.onChange = { id, percent in
            XCTAssertTrue(Thread.isMainThread)
            received[id] = percent
            changed.fulfill()
        }
        XCTAssertEqual(source.installed, 0)
        XCTAssertTrue(observer.observe([1, 2]))
        XCTAssertTrue(observer.observe([2, 1]))
        XCTAssertEqual(source.installed, 2)
        XCTAssertEqual(source.reads, 0)
        let first = try XCTUnwrap(source.signal(1)), second = try XCTUnwrap(source.signal(2))
        source.set(1, ratio: 0.5)
        source.set(2, ratio: 0.25)
        for _ in 0..<100 { first(); second() }
        source.set(1, ratio: 0.61)
        await fulfillment(of: [changed], timeout: 2)
        XCTAssertEqual(received[1] ?? 0, 61, accuracy: 0.001)
        XCTAssertEqual(received[2] ?? 0, 25, accuracy: 0.001)
        XCTAssertEqual(source.reads, 2)
        XCTAssertTrue(observer.observe([]))
        XCTAssertEqual(source.installed, 0)
    }

    func testPartialRegistrationRollsBackAndQueuedSignalsDoNotEscape() async throws {
        let source = FakeBrightnessSource(failing: 9)
        let observer = NativeBrightnessObserver(source: source)
        XCTAssertFalse(observer.observe([0]))
        XCTAssertFalse(observer.observe([7, 9]))
        XCTAssertEqual(source.installed, 0)
        XCTAssertTrue(observer.observe([4]))
        let stale = try XCTUnwrap(source.signal(2))
        source.set(4, ratio: 0.9)
        observer.onChange = { _, _ in XCTFail("Cancelled callback escaped into the replacement session") }
        stale()
        observer.stop()
        XCTAssertTrue(observer.observe([4]))
        stale()
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertEqual(source.reads, 0)
        XCTAssertEqual(source.installed, 1)
        observer.stop()
        observer.stop()
        XCTAssertEqual(source.installed, 0)
    }

    func testInFlightReadIsDiscardedWhenDisplayNumberIsReused() async throws {
        let started = expectation(description: "First read started")
        let unblock = DispatchSemaphore(value: 0)
        let source = FakeBrightnessSource {
            started.fulfill()
            _ = unblock.wait(timeout: .now() + 2)
        }
        let observer = NativeBrightnessObserver(source: source)
        observer.onChange = { _, _ in XCTFail("Old brightness should not be delivered") }
        source.set(4, ratio: 0.9)
        XCTAssertTrue(observer.observe([4]))
        try XCTUnwrap(source.signal(1))()
        await fulfillment(of: [started], timeout: 2)
        observer.stop()
        XCTAssertTrue(observer.observe([4]))
        unblock.signal()
        try await Task.sleep(for: .milliseconds(100))
        observer.stop()
    }

    func testBusyUIReceivesOnlyTheLatestCoalescedLevel() async throws {
        let read = DispatchSemaphore(value: 0)
        let source = FakeBrightnessSource { read.signal() }
        let worker = DispatchQueue(label: "test.native-brightness.ui-blocked")
        let observer = NativeBrightnessObserver(source: source, workQueue: worker)
        XCTAssertTrue(observer.observe([2]))
        let signal = try XCTUnwrap(source.signal(1))
        var delivered: [Double] = []
        observer.onChange = { _, percent in delivered.append(percent) }
        // Simulate a busy main run loop while two worker snapshots complete.
        for level: Float in [0.25, 0.75] {
            source.set(2, ratio: level)
            signal()
            XCTAssertEqual(read.wait(timeout: .now() + 2), .success)
            worker.sync {} // The read finished publishing its result into the pending slot.
        }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(delivered, [75])
        observer.stop()
    }

    func testBadOrRedundantReadsNeverBecomeChanges() async throws {
        let source = FakeBrightnessSource()
        let observer = NativeBrightnessObserver(source: source)
        XCTAssertTrue(observer.observe([8]))
        let signal = try XCTUnwrap(source.signal(1))
        var received: [Double] = []
        observer.onChange = { _, percent in received.append(percent) }
        for ratio: Float in [-1, .infinity, .nan, 1.1, 0, 0, 1] {
            let before = source.reads
            source.set(8, ratio: ratio)
            signal()
            for _ in 0..<60 where before == source.reads { try await Task.sleep(for: .milliseconds(10)) }
        }
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(received, [0, 100])
        observer.stop()
    }
}
