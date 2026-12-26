import DisplayCore
import XCTest

@testable import ScreenPilot

@MainActor final class LocalizedDiagnosticsTests: XCTestCase {
    private func helper() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let script = root.appendingPathComponent("mock")
        let body = #"""
            #!/bin/sh
            echo "$1" >> "$0.calls"
            case "$1" in
            probe)
                if test -f "$0.fail"; then
                    echo '{"ok":false,"error":"当前连接没有可用 DDC 通道"}'
                    exit 1
                fi
                echo '{"ok":true,"native":false,"brightness":{"ok":true,"code":16,"current":62,"maximum":100},"volume":{"ok":false,"error":"接口未响应（0xe0114000），请检查 DDC/CI 与线缆"},"contrast":{"ok":false,"error":"显示器不支持该功能"},"input":{"ok":true,"current":18},"power":{"ok":true,"current":1}}';;
            snapshot)
                echo '{"ok":false,"error":"Commit failed: 1001"}'
                exit 1;;
            *) exit 2;;
            esac
            """#
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        return script
    }

    func testSwitchingLanguagesReusesTheLastProbeWithoutChangingDeviceState() async throws {
        let original = L10n.preference
        defer { L10n.use(original) }
        L10n.use(.simplifiedChinese)
        let script = try helper()
        defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }
        let store = ControlFixture.make(hardware: HardwareClient(executable: script))
        let display = store.displays[1]
        display.alias = "客厅 / HDMI 2"
        display.hdrEnabled = true
        await store.inspectDisplay(display)
        let snapshot = display.probeDiagnostics
        let chinese = display.probeDetail
        XCTAssertTrue(chinese.contains("亮度  62 / 100"))
        XCTAssertTrue(chinese.contains("接口未响应（0xe0114000）"))
        XCTAssertTrue(chinese.contains("输入  HDMI 2"))
        L10n.use(.english)
        display.refreshProbeLanguage()
        let english = display.probeDetail
        XCTAssertTrue(english.contains("Brightness  62 / 100"))
        XCTAssertTrue(english.contains("0xe0114000"))
        XCTAssertTrue(english.contains("DisplayPort"))
        XCTAssertTrue(english.contains("Input  HDMI 2"))
        XCTAssertTrue(english.contains("Power"))
        // ICU may include the shared middle dot separator in the Han script
        // extension. Only actual ideographs indicate an untranslated label.
        XCTAssertNotNil(chinese.range(of: #"\p{Unified_Ideograph}"#, options: .regularExpression))
        XCTAssertNil(english.range(of: #"\p{Unified_Ideograph}"#, options: .regularExpression), english)
        XCTAssertEqual(display.note, display.brightnessMethod)
        XCTAssertEqual(display.alias, "客厅 / HDMI 2")
        XCTAssertEqual(display.mode, .software)
        XCTAssertEqual(display.hardwarePercent, 62)
        L10n.use(.simplifiedChinese)
        display.refreshProbeLanguage()
        XCTAssertEqual(display.probeDiagnostics, snapshot)
        XCTAssertEqual(display.probeDetail, chinese)
        XCTAssertEqual(try String(contentsOf: script.appendingPathExtension("calls"), encoding: .utf8), "probe\n")
    }

    func testManualProbeErrorChangesLanguageWithoutOverwritingANewerError() async throws {
        let original = L10n.preference
        defer { L10n.use(original) }
        L10n.use(.english)
        let script = try helper()
        defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }
        try Data().write(to: script.appendingPathExtension("fail"))
        let store = ControlFixture.make(hardware: HardwareClient(executable: script))
        let display = store.displays[1]
        await store.inspectDisplay(display)
        XCTAssertEqual(display.error, "DDC is unavailable over this connection.")
        L10n.use(.simplifiedChinese)
        display.refreshProbeLanguage()
        XCTAssertEqual(display.probeDetail, "当前连接没有可用 DDC 通道")
        XCTAssertEqual(display.error, display.probeDetail)
        display.error = "Driver / 原始错误 42"
        L10n.use(.english)
        display.refreshProbeLanguage()
        XCTAssertEqual(display.error, "Driver / 原始错误 42")
        XCTAssertEqual(display.probeDetail, "DDC is unavailable over this connection.")
        XCTAssertEqual(try String(contentsOf: script.appendingPathExtension("calls"), encoding: .utf8), "probe\n")
    }

    func testConnectionFailurePreservesTheNativeCode() async throws {
        let original = L10n.preference
        defer { L10n.use(original) }
        L10n.use(.simplifiedChinese)
        let script = try helper()
        let root = script.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: root) }
        let driver = ConnectionDriver(tools: .init(root: root, helper: script, guardExecutable: script))
        do {
            _ = try await driver.snapshot()
            XCTFail("Expected a mock display configuration failure")
        } catch let failure as HardwareFailure {
            XCTAssertEqual(failure.localizedDescription, "应用显示配置失败（错误码 1001）")
            L10n.use(.english)
            XCTAssertEqual(failure.localizedDescription, "Could not apply the display changes (error 1001).")
        }
        XCTAssertEqual(try String(contentsOf: script.appendingPathExtension("calls"), encoding: .utf8), "snapshot\n")
    }

    func testOnlyCompleteHelperMessagesAreTranslated() async {
        let original = L10n.preference
        defer { L10n.use(original) }
        for language in [InterfaceLanguage.english, .simplifiedChinese] {
            L10n.use(language)
            for raw in ["Vendor: 显示器不支持该功能", "Commit failed: 1001 (driver)",
                        "接口未响应（0xZYXWVUTS），请检查 DDC/CI 与线缆", "Unknown display: 客厅"] {
                XCTAssertEqual(NativeDiagnostics.message(raw), raw)
            }
            XCTAssertTrue(NativeDiagnostics.message("Configure failed: -7").contains("-7"))
        }
        XCTAssertEqual(NativeDiagnostics.message("Target changed or last active screen"), "目标屏幕已更换，或仅剩这块屏幕正在输出")
        L10n.use(.english)
        XCTAssertEqual(NativeDiagnostics.message("恢复请求失败或超时"), "The recovery request failed or timed out.")
    }
}
