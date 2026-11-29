import XCTest
@testable import DisplayCore
final class BridgeDiscoveryTests:XCTestCase {
    func testOnlyMachineLabelsFromPairingAreUsedForDiscovery() {
        XCTAssertEqual(BridgeDiscovery.label("My-PC42"),"my-pc42")
        for input in ["host.example","localhost.","../x","-host","pc-","",String(repeating:"a",count:64)] {
            XCTAssertNil(BridgeDiscovery.label(input))
        }
    }
}
