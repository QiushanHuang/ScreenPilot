import XCTest
import DisplayCore

final class InternalOnlyTests:XCTestCase {
    func testUnmappedScreenCannotVetoPhysicalOutputs() throws {
        let screens=(1...4).map { DeviceKey(id:UInt32($0),uuid:UUID().uuidString,location:"port-\($0)") }
        let extra=DeviceKey(id:20,uuid:"unmapped-20",location:"")
        let live=screens+[extra]
        let external=Array(live.dropFirst())
        let plan=InternalOnlyPlan(external:external,live:live)
        XCTAssertEqual(plan.overlays,[extra])
        var preset=OutputPreset(name:"test",targets:plan.targets,recovery:.manual)
        XCTAssertEqual(try preset.resolve(among:live),Array(screens.dropFirst()))
        preset.targets.append(OutputTarget(uuid:extra.uuid,location:""))
        XCTAssertThrowsError(try preset.resolve(among:live))
        XCTAssertEqual(ControlPolicy.rawBrightness(percent:InternalOnlyPlan.sleepPercent,maximum:1000),63)
    }
}
