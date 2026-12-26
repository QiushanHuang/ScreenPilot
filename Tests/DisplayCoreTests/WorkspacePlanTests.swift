import XCTest
import DisplayCore

final class WorkspacePlanTests: XCTestCase {
    private let keys = (1...3).map {
        DeviceKey(id: UInt32($0), uuid: UUID().uuidString, location: "port\($0)")
    }

    func testEditingNeedsConfirmedPortAndRemainingDisplay() throws {
        let selected = Array(keys.prefix(2))
        let preset = OutputPreset(name: "工作", targets: selected.map(OutputTarget.init), recovery: .preview)
        XCTAssertEqual(try preset.pending(known: keys, stopped: []), selected)
        XCTAssertEqual(try preset.pending(known: keys, stopped: [keys[0].uuid]), [keys[1]])
        XCTAssertEqual(try preset.pending(known: keys, stopped: Set(selected.map(\.uuid))), [])
        XCTAssertThrowsError(try preset.pending(known: keys, stopped: [keys[2].uuid]))
        XCTAssertThrowsError(try preset.pending(known: selected, stopped: []))
        var changed = keys
        changed[0].location = "different"
        XCTAssertThrowsError(try preset.pending(known: changed, stopped: [keys[0].uuid]))
        changed[0].uuid = keys[1].uuid
        XCTAssertThrowsError(try preset.pending(known: changed, stopped: []))
    }

    func testUnidentifiedAndDuplicateTargetsCannotBeSaved() {
        for bad in [DeviceKey(id: 6, uuid: "unmapped-6", location: ""),
                    DeviceKey(id: 6, uuid: UUID().uuidString, location: keys[0].location),
                    DeviceKey(id: 6, uuid: "00000000-0000-0000-0000-000000000000", location: "port6")] {
            let preset = OutputPreset(name: "工作", targets: [OutputTarget(bad)], recovery: .preview)
            XCTAssertThrowsError(try preset.pending(known: keys + [bad], stopped: []))
        }
        let duplicated = OutputPreset(name: "工作", targets: Array(repeating: OutputTarget(keys[0]), count: 2), recovery: .manual)
        XCTAssertThrowsError(try duplicated.pending(known: keys, stopped: [keys[0].uuid]))
    }

    func testRelativePositionAndSizeArePreservedOnMap() {
        let bounds = CGSize(width: 440, height: 142)
        let frames = [CGRect(x: 0, y: 0, width: 1600, height: 900),
                      CGRect(x: -900, y: 0, width: 900, height: 1600),
                      CGRect(x: 0, y: 900, width: 1600, height: 900)]
        let result = DisplayMap.placements(frames, in: bounds)
        XCTAssertEqual(result.count, 3)
        XCTAssertLessThan(result[1].maxX, result[0].minX)
        XCTAssertLessThan(result[2].maxY, result[0].minY)
        XCTAssertGreaterThan(result[1].height, result[1].width)
        XCTAssertTrue(result.allSatisfy { CGRect(origin: .zero, size: bounds).contains($0) })
        XCTAssertTrue(DisplayMap.placements([], in: bounds).isEmpty)
    }

    func testMirrorsAndTinyFramesUseSeparateHitTargets() {
        for frames in [[CGRect.zero, CGRect.zero],
                       Array(repeating: CGRect(x: 0, y: 0, width: 1500, height: 900), count: 3),
                       [CGRect(x: 0, y: 0, width: 1, height: 2), CGRect(x: 5, y: 0, width: 3200, height: 2400)]] {
            let result = DisplayMap.placements(frames, in: CGSize(width: 400, height: 140))
            XCTAssertEqual(result.count, frames.count)
            for (index, rect) in result.enumerated() {
                XCTAssertGreaterThanOrEqual(rect.width, 28)
                XCTAssertTrue(result.dropFirst(index+1).allSatisfy { !rect.intersects($0) })
            }
        }
    }
}
