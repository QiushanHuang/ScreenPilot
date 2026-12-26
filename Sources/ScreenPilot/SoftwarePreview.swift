import DisplayCore
import Foundation

extension DisplayStore {
    /// A local upgrade can hand a still-active shade to the next process.
    /// No disk persistence, hardware writes, or replay on an ordinary launch.
    struct ShadeHandoff: Codable {
        let key: DeviceKey
        let level: Double
        let capturedAt: TimeInterval
    }

    @discardableResult
    func inheritShade(_ handoff: ShadeHandoff, now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        guard (0...25).contains(now - handoff.capturedAt), (5..<100).contains(handoff.level),
            handoff.key.hasPhysicalIdentity, ControlPolicy.canWrite(handoff.key, among: liveKeys),
            let d = liveDisplays.first(where: { $0.key == handoff.key }), d.mode == .software,
            d.tuning.avoidGamma, canAdjust(.brightness, on: d), d.shade.opacity == 0, !d.busy
        else { return false }
        setBrightness(handoff.level, for: d)
        return true
    }

    func inheritShades(_ value: String) {
        guard value.utf8.count <= 16_384, let data = Data(base64Encoded: value),
            let entries = try? JSONDecoder().decode([ShadeHandoff].self, from: data),
            entries.count <= 32, Set(entries.map(\.key)).count == entries.count
        else { return }
        for entry in entries { inheritShade(entry) }
    }

    /// A short, deliberately software-only verification. Never select a monitor
    /// by its ordinal or change a hardware value. Respect user changes mid-test.
    func previewSoftwareDim(on d: DisplayModel, duration: Duration = .seconds(3)) async -> Bool {
        guard canAdjust(.brightness, on: d), !d.builtIn, !d.busy, !hostSwitchBusy, d.mode == .software,
            d.tuning.avoidGamma, d.brightness == 100, d.shade.dimPercent == 100,
            ControlPolicy.canWrite(d.key, among: liveKeys), !competingController
        else { return false }
        let operation = UUID().uuidString
        let before = overlays.count
        setBrightness(80, for: d)
        let shown = overlays.hasDimmingPanel(for: d, opacity: 0.2) && overlays.count == before + 1
        let start = ProcessInfo.processInfo.systemUptime
        if defaults != nil {
            ControlTrace.log(
                "shade_preview_started", operation: operation,
                fields: ["visible": shown, "softwarePercent": 80, "coversBefore": before])
        }
        do { try await Task.sleep(for: duration) } catch { /* also restore on cancellation */  }
        let unchanged =
            displays.contains { $0 === d } && d.mode == .software && d.shade.dimPercent == 80 && d.brightness == 80
        if unchanged {
            // A refresh may be probing the same display. Removal must not wait
            // for hardware readiness, or disturb an intervening blackout.
            d.shade.dimPercent = 100
            d.brightness = 100
            updateOverlay(d)
        }
        let cleared = d.shade.opacity == 0 && !overlays.hasDimmingPanel(for: d, opacity: 0.2)
        if defaults != nil {
            ControlTrace.log(
                "shade_preview_ended", operation: operation,
                fields: [
                    "elapsed": ProcessInfo.processInfo.systemUptime - start, "cleared": cleared,
                    "unchanged": unchanged, "coversAfter": overlays.count,
                ])
        }
        return shown && cleared
    }

    func verifyRequestedPreview(_ env: [String: String]) async {
        guard let uuid = env["SCREENPILOT_PREVIEW_UUID"], let location = env["SCREENPILOT_PREVIEW_LOCATION"],
            !uuid.isEmpty, !location.isEmpty,
            let d = liveDisplays.first(where: { $0.key.uuid == uuid && $0.key.location == location })
        else { return }
        ControlTrace.log(
            "preview_capabilities", operation: "software-preview",
            fields: [
                "displays": liveDisplays.count,
                "hardwareBrightness": liveDisplays.filter(\.hardwareAvailable).count,
                "volume": liveDisplays.filter { $0.available(.volume) }.count,
                "contrast": liveDisplays.filter { $0.available(.contrast) }.count,
                "keyboardAuthorized": mediaKeys.authorized,
                "keyboardActive": mediaKeys.active,
                "nativeNotifications": nativeNotificationsAvailable,
                "otherController": competingController,
                "software": d.mode == .software,
            ])
        _ = await previewSoftwareDim(on: d)
    }
}
