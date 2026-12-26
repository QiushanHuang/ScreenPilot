import XCTest
@testable import DisplayCore
final class BridgeIntegrationTests:XCTestCase {
    func testSignedRequestAndResponseAgainstPythonFixture() async throws {
        guard let host=ProcessInfo.processInfo.environment["SCREENPILOT_BRIDGE_TEST_HOST"] else { throw XCTSkip("Run with the local signed bridge fixture") }
        let key=Data((0..<32).map(UInt8.init))
        let health=try await BridgeClient.send(host:host,port:43872,key:key,action:.health)
        XCTAssertEqual(health.ready,true)
        let command=try await BridgeClient.send(host:host,port:43872,key:key,action:.switchToMac)
        XCTAssertEqual(command.sent,true)
        do { _=try await BridgeClient.send(host:host,port:43872,key:Data(repeating:255,count:32),action:.switchToMac); XCTFail("Unpaired key was accepted") }
        catch { XCTAssertFalse(error.localizedDescription.isEmpty) }
        do { _=try await BridgeClient.send(host:host,port:43872,key:key,action:.health); XCTFail("Forged response was accepted") }
        catch { XCTAssertTrue(error.localizedDescription.contains("校验失败")) }
        let arrival=try await BridgeClient.send(host:host,port:43872,key:key,action:.arrivals)
        XCTAssertEqual(arrival.arrivalID,"test-event")
        XCTAssertEqual(arrival.arrivalTime,123)

        let pending = Task { try await BridgeClient.send(host: host, port: 43872, key: key, action: .arrivals) }
        try await Task.sleep(for: .milliseconds(500))
        let started = ContinuousClock.now
        pending.cancel()
        do {
            _ = try await pending.value
            XCTFail("An interrupted request returned success")
        } catch is CancellationError {}
        XCTAssertLessThan(started.duration(to: .now), .seconds(1))

        let waiting = ContinuousClock.now
        do {
            _ = try await BridgeClient.send(host: host, port: 43872, key: key, action: .health)
            XCTFail("No reply was sent")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("超时"))
            XCTAssertGreaterThanOrEqual(waiting.duration(to: .now), .milliseconds(2900))
            XCTAssertLessThan(waiting.duration(to: .now), .seconds(6))
        }
    }
}
