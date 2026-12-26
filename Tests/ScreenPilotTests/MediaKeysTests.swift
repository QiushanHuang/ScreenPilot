import AppKit
import Carbon
import XCTest

@testable import ScreenPilot

@MainActor
final class MediaKeysTests: XCTestCase {
    func testOnlyDisplayAndSoundPacketsAreEligible() async {
        let pairs: [(Int, MediaKey)] = [
            (0, .volumeUp), (1, .volumeDown), (2, .brightnessUp), (3, .brightnessDown), (7, .mute)
        ]
        for (code, key) in pairs {
            let down = (code << 16) | 0x0A00
            XCTAssertEqual(MediaStroke.system(subtype: 8, data: down)?.key, key)
            XCTAssertEqual(MediaStroke.system(subtype: 8, data: down)?.phase, .pressed)
            XCTAssertEqual(MediaStroke.system(subtype: 8, data: down | 1)?.phase, .repeated)
            XCTAssertEqual(MediaStroke.system(subtype: 8, data: (code << 16) | 0x0B00)?.phase, .released)
            XCTAssertNil(MediaStroke.system(subtype: 7, data: down))
            XCTAssertNil(MediaStroke.system(subtype: 8, data: code << 16))
        }
        for key in [4, 5, 6, 8, 10, 14, 16, 17, 18, 19, 65535] {
            XCTAssertNil(MediaStroke.system(subtype: 8, data: (key << 16) | 0x0A00))
        }
        for keyCode in 0..<128 where keyCode != kVK_F14 && keyCode != kVK_F15 {
            XCTAssertNil(MediaStroke.alternate(code: keyCode, pressed: true, repeated: false))
        }
        XCTAssertEqual(MediaStroke.alternate(code: kVK_F14, pressed: true, repeated: false)?.key, .brightnessDown)
        XCTAssertEqual(MediaStroke.alternate(code: kVK_F15, pressed: true, repeated: false)?.key, .brightnessUp)
    }

    func testOnlyHandledPressOwnsRepeatsAndRelease() async throws {
        let down = try XCTUnwrap(MediaStroke.system(subtype: 8, data: 0x020A00))
        let repeated = try XCTUnwrap(MediaStroke.system(subtype: 8, data: 0x020A01))
        let up = try XCTUnwrap(MediaStroke.system(subtype: 8, data: 0x020B00))
        let otherUp = try XCTUnwrap(MediaStroke.alternate(code: kVK_F15, pressed: false, repeated: false))
        var gate = MediaPresses()
        var routed = 0
        XCTAssertFalse(gate.consume(down) { false })
        XCTAssertFalse(gate.consume(repeated) { routed += 1; return true })
        XCTAssertFalse(gate.consume(up) { XCTFail(); return true })
        XCTAssertEqual(routed, 0)
        XCTAssertTrue(gate.consume(down) { routed += 1; return true })
        XCTAssertTrue(gate.consume(repeated) { routed += 1; return true })
        XCTAssertFalse(gate.consume(otherUp) { XCTFail(); return false })
        XCTAssertTrue(gate.consume(up) { XCTFail(); return false })
        XCTAssertFalse(gate.consume(up) { XCTFail(); return false })
        XCTAssertEqual(routed, 2)
    }

    func testMuteDoesNotToggleOnRepeat() async throws {
        var gate = MediaPresses()
        let mute = try XCTUnwrap(MediaStroke.system(subtype: 8, data: 0x070A00))
        let repeated = try XCTUnwrap(MediaStroke.system(subtype: 8, data: 0x070A01))
        XCTAssertTrue(gate.consume(mute) { true })
        XCTAssertTrue(gate.consume(repeated) { XCTFail(); return true })
    }

    func testShortcutRoundTripAndReservedKeys() async throws {
        let binding = MediaShortcut(keyCode: UInt16(kVK_ANSI_R), modifiers: [.control, .option, .capsLock])
        XCTAssertTrue(binding.isValid)
        XCTAssertEqual(binding.modifiers, [.control, .option])
        XCTAssertTrue(binding.title.contains("⌃"))
        XCTAssertTrue(binding.title.contains("⌥"))
        let encoded = try JSONEncoder().encode([MediaKey.contrastUp: binding])
        let loaded = try JSONDecoder().decode([MediaKey: MediaShortcut].self, from: encoded)
        XCTAssertEqual(loaded[.contrastUp], binding)
        XCTAssertFalse(MediaShortcut(keyCode: UInt16(kVK_ANSI_R), modifiers: [.control, .command, .option]).isValid)
        XCTAssertFalse(MediaShortcut(keyCode: UInt16(kVK_ANSI_R), modifiers: []).isValid)
        XCTAssertFalse(MediaShortcut(keyCode: UInt16(kVK_ANSI_R), modifiers: .shift).isValid)
        XCTAssertFalse(MediaShortcut(keyCode: UInt16(kVK_ANSI_Q), modifiers: .command).isValid)
        XCTAssertFalse(MediaShortcut(keyCode: UInt16(kVK_Escape), modifiers: .command).isValid)
        XCTAssertTrue(MediaShortcut(keyCode: UInt16(kVK_F16), modifiers: []).isValid)
    }

    func testExplicitShortcutHasPriorityAndAnUnhandledShortcutDoesNotDispatchTwice() async {
        let controls = MediaKeys()
        var standard = 0, custom = 0
        controls.onKey = { key, flags in
            XCTAssertEqual(key, .volumeUp)
            XCTAssertTrue(flags.isEmpty)
            standard += 1
            return true
        }
        XCTAssertTrue(controls.routeShortcut(.volumeUp))
        controls.onShortcut = { key in
            XCTAssertEqual(key, .volumeUp)
            custom += 1
            return false
        }
        XCTAssertFalse(controls.routeShortcut(.volumeUp))
        XCTAssertEqual(standard, 1)
        XCTAssertEqual(custom, 1)
    }

    func testDisabledConfigurationHasNoListenersOrPermissionRequest() async {
        let keys = MediaKeys()
        keys.configure(brightness: false, volume: false, alternate: true)
        XCTAssertFalse(keys.active)
        XCTAssertNil(keys.issue)
        keys.stop()
    }
}

private final class MockOutputSource: OutputAudioSource, @unchecked Sendable {
    private let lock = NSLock()
    private var starts: [Receiver] = []
    private var stops = 0

    func start(_ receive: @escaping Receiver) { lock.withLock { starts.append(receive) } }
    func stop() { lock.withLock { stops += 1 } }
    var stopCount: Int { lock.withLock { stops } }
    var sessions: [Receiver] { lock.withLock { starts } }
}

extension MediaKeysTests {
    func testOutputChangesAreDrivenByRouteAndStaleEventsAreIgnored() async throws {
        let source = MockOutputSource()
        let audio = AudioOutput(source: source)
        XCTAssertTrue(audio.name.isEmpty)
        XCTAssertTrue(audio.hasNativeVolume)
        XCTAssertTrue(source.sessions.isEmpty)
        audio.start()
        audio.start()
        XCTAssertEqual(source.sessions.count, 1)
        let old = try XCTUnwrap(source.sessions.first)
        old(.init(name: "显示器 HDMI", hasNativeVolume: false))
        XCTAssertFalse(audio.hasNativeVolume)
        XCTAssertEqual(audio.name, "显示器 HDMI")
        old(.init(name: "耳机", hasNativeVolume: true))
        XCTAssertTrue(audio.hasNativeVolume)
        XCTAssertEqual(audio.name, "耳机")
        old(.init(name: "", hasNativeVolume: false))
        XCTAssertTrue(audio.hasNativeVolume)
        audio.stop()
        audio.stop()
        XCTAssertEqual(source.stopCount, 1)
        audio.start()
        old(.init(name: "过期设备", hasNativeVolume: false))
        XCTAssertTrue(audio.hasNativeVolume)
        XCTAssertTrue(audio.name.isEmpty)
        XCTAssertEqual(source.sessions.count, 2)
        source.sessions[1](.init(name: "外接显示器", hasNativeVolume: false))
        XCTAssertFalse(audio.hasNativeVolume)
        audio.stop()
        XCTAssertTrue(audio.name.isEmpty)
        XCTAssertTrue(audio.hasNativeVolume)
    }

    func testFeedbackReusesHiddenPanelAndKeepsFocusAndMouseOnOriginalApp() async throws {
        _ = NSApplication.shared
        var panels: [NSPanel] = []
        let hud = ControlHUD(frameForDisplay: { id in
            guard id == 1 || id == 2 else { return nil }
            return CGRect(x: id == 1 ? -1440 : 0, y: -100, width: 1440, height: 900)
        }, present: { panels.append($0) })
        hud.show(on: 3, key: .volumeUp, value: 35, fine: true)
        XCTAssertTrue(panels.isEmpty)
        for index in 0...100 {
            hud.show(on: 1, key: .brightnessUp, value: Double(index), fine: false)
        }
        XCTAssertEqual(panels.count, 1)
        let panel = try XCTUnwrap(panels.first)
        let meter = try XCTUnwrap(panel.contentView)
        XCTAssertEqual(panel.frame.midX, -720)
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(meter.accessibilityLabel(), "亮度")
        XCTAssertEqual(meter.accessibilityValue() as? String, "100%")
        hud.show(on: 1, key: .mute, value: 45, fine: true, muted: true)
        XCTAssertEqual(meter.accessibilityLabel(), "音量")
        XCTAssertEqual(meter.accessibilityValue() as? String, "静音")
        hud.show(on: 2, key: .contrastDown, value: 45, fine: true)
        XCTAssertEqual(panels.count, 2)
        XCTAssertEqual(panels.last?.frame.midX, 720)
        XCTAssertTrue(panels.allSatisfy { !$0.isVisible })
        hud.dismiss()
        hud.show(on: 1, key: .volumeUp, value: 10, fine: true)
        XCTAssertEqual(panels.count, 3)
        hud.dismiss()
    }

    func testFeedbackExpiresWithoutRecurringUpdates() async throws {
        _ = NSApplication.shared
        var presentations = 0
        let hud = ControlHUD(
            frameForDisplay: { _ in CGRect(x: 0, y: 0, width: 720, height: 500) },
            lifetime: 0.05, present: { _ in presentations += 1 })
        hud.show(on: 7, key: .brightnessDown, value: 32, fine: true)
        XCTAssertEqual(presentations, 1)
        try await Task.sleep(for: .milliseconds(250))
        hud.show(on: 7, key: .volumeDown, value: 95, fine: false)
        XCTAssertEqual(presentations, 2)
        hud.dismiss()
    }
}
