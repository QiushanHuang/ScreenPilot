import DisplayCore
import XCTest

final class WriteIdentityTests: XCTestCase {
    func testEmptyIdentityNeverAuthorizesEvenAnExactMatch() {
        for key in [DeviceKey(id: 1, uuid: "", location: "p"), DeviceKey(id: 1, uuid: "u", location: "")] {
            XCTAssertFalse(ControlPolicy.canWrite(key, among: [key]))
        }
    }

    func testEveryCombinationOfSharedIDsUUIDsAndPortsAgainstIndependentChecks() {
        let target = DeviceKey(id: 1, uuid: "u", location: "p")
        // All eight ways to share zero, one, two or three identity fields,
        // plus an absent slot. Exercise all orderings up to three devices.
        var candidates: [DeviceKey?] = [nil]
        for mask in 0..<8 {
            candidates.append(DeviceKey(id: mask & 1 == 0 ? 1 : 2, uuid: mask & 2 == 0 ? "u" : "v",
                                        location: mask & 4 == 0 ? "p" : "q"))
        }
        for first in candidates {
            for second in candidates {
                for third in candidates {
                    let live = [first, second, third].compactMap { $0 }
                    let unique = live.contains(target) && live.filter { $0.id == target.id }.count == 1
                        && live.filter { $0.uuid == target.uuid }.count == 1
                        && live.filter { $0.location == target.location }.count == 1
                    XCTAssertEqual(ControlPolicy.canWrite(target, among: live), unique, "\(live)")
                }
            }
        }
    }
}
