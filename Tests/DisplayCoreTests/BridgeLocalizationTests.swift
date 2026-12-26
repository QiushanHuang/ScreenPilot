import DisplayCore
import XCTest

final class BridgeLocalizationTests: XCTestCase {
    func testPairingAndPresetErrorsFollowTheCurrentLanguage() throws {
        let original = L10n.preference
        defer { L10n.use(original) }
        L10n.use(.simplifiedChinese)
        var pairing: BridgeFailure?
        XCTAssertThrowsError(try BridgePairing(code: "SP1|incomplete")) { pairing = $0 as? BridgeFailure }
        let codeError = try XCTUnwrap(pairing)
        let key = DeviceKey(id: 44, uuid: UUID().uuidString, location: "port")
        let name = "书房 / Home Office"
        let preset = OutputPreset(name: name, targets: [OutputTarget(key)], recovery: .manual)
        var failure: BridgeFailure?
        XCTAssertThrowsError(try preset.resolve(among: [key])) { failure = $0 as? BridgeFailure }
        let lastDisplay = try XCTUnwrap(failure)
        XCTAssertTrue(codeError.localizedDescription.contains("配对码无效"))
        XCTAssertEqual(lastDisplay.message, "至少需要保留一块正在输出的屏幕")

        L10n.use(.english)
        XCTAssertTrue(codeError.localizedDescription.contains("SP1 code from the Windows app"))
        XCTAssertEqual(lastDisplay.localizedDescription, "Keep at least one display active.")
        XCTAssertEqual(preset.name, name)
        XCTAssertEqual(BridgeFailure(name).message, name)

        L10n.use(.simplifiedChinese)
        XCTAssertEqual(lastDisplay.localizedDescription, "至少需要保留一块正在输出的屏幕")
    }
}
