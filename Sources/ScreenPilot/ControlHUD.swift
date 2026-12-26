import DisplayCore
import AppKit

/// A single passive panel per affected screen while feedback is visible.
/// Holding a key updates its meter and deadline, without recreating a window.
@MainActor final class ControlHUD {
    typealias ScreenFrame = @MainActor (CGDirectDisplayID) -> CGRect?
    typealias Presenter = @MainActor (NSPanel) -> Void
    private let frameForDisplay: ScreenFrame
    private let present: Presenter
    private let lifetime: TimeInterval
    private var panels: [CGDirectDisplayID: FeedbackPanel] = [:]

    init(
        frameForDisplay: @escaping ScreenFrame = { id in
            NSScreen.screens.first { screen in
                (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
            }?.visibleFrame
        },
        lifetime: TimeInterval = 1.2,
        present: @escaping Presenter = { $0.orderFrontRegardless() }
    ) {
        self.frameForDisplay = frameForDisplay
        self.lifetime = lifetime
        self.present = present
    }

    func show(on displayID: CGDirectDisplayID, key: MediaKey, value: Double, fine: Bool, muted: Bool = false) {
        guard value.isFinite, let area = frameForDisplay(displayID), area.width >= 160, area.height >= 72 else {
            dismiss(on: displayID)
            return
        }
        let width = min(304, area.width - 16), height: CGFloat = 54
        let frame = NSRect(x: area.midX - width / 2,
                           y: area.minY + min(92, (area.height - height) * 0.36),
                           width: width, height: height).integral
        let existing = panels[displayID]
        let panel = existing ?? FeedbackPanel(frame: frame)
        panel.meter.update(key: key, value: value, fine: fine, muted: muted)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if existing == nil {
            panels[displayID] = panel
            present(panel)
            let timer = Timer(timeInterval: lifetime, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss(on: displayID) }
            }
            timer.tolerance = min(0.06, lifetime / 10)
            panel.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        panel.timer?.fireDate = Date().addingTimeInterval(lifetime)
    }

    private func dismiss(on id: CGDirectDisplayID) {
        guard let panel = panels.removeValue(forKey: id) else { return }
        panel.retire()
    }

    func dismiss() {
        panels.values.forEach { $0.retire() }
        panels.removeAll()
    }

    deinit {
        if !panels.isEmpty {
            Task { @MainActor [panels] in panels.values.forEach { $0.retire() } }
        }
    }
}

private final class FeedbackPanel: NSPanel {
    let meter = FeedbackMeter()
    var timer: Timer?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // Draw above ScreenPilot's own dimming surface, matching its identification badge.
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        contentView = meter
    }

    func retire() {
        timer?.invalidate()
        timer = nil
        close()
    }
}

private final class FeedbackMeter: NSView {
    private var position = 0.0
    private var steps = 16
    private var label = ""
    private var symbolName = ""
    private var symbol: NSImage?
    private static let accent = NSColor(srgbRed: 0.47, green: 0.91, blue: 0.77, alpha: 1)

    func update(key: MediaKey, value: Double, fine: Bool, muted: Bool) {
        let percent = min(100, max(0, value))
        let audio = key == .mute || key == .volumeDown || key == .volumeUp
        let silent = audio && muted
        let title: String
        let nextSymbol: String
        switch key {
        case .brightnessUp, .brightnessDown:
            title = L("Brightness", "亮度")
            nextSymbol = "sun.max.fill"
        case .contrastUp, .contrastDown:
            title = L("Contrast", "对比度")
            nextSymbol = "circle.lefthalf.filled"
        case .volumeUp, .volumeDown, .mute:
            title = L("Volume", "音量")
            if silent || percent == 0 { nextSymbol = "speaker.slash.fill" }
            else if percent <= 33 { nextSymbol = "speaker.wave.1.fill" }
            else if percent <= 66 { nextSymbol = "speaker.wave.2.fill" }
            else { nextSymbol = "speaker.wave.3.fill" }
        }
        let nextPosition = silent ? 0 : percent / 100
        let nextSteps = fine ? 64 : 16
        let nextLabel = silent ? L("Muted", "静音") : "\(Int(percent.rounded()))%"
        guard position != nextPosition || steps != nextSteps || symbolName != nextSymbol || label != nextLabel else { return }
        position = nextPosition
        steps = nextSteps
        label = nextLabel
        if symbolName != nextSymbol {
            symbolName = nextSymbol
            let configuration = NSImage.SymbolConfiguration(pointSize: 17, weight: .medium)
                .applying(.init(paletteColors: [.white]))
            symbol = NSImage(systemSymbolName: nextSymbol, accessibilityDescription: title)?
                .withSymbolConfiguration(configuration)
            setAccessibilityElement(true)
            setAccessibilityRole(.progressIndicator)
            setAccessibilityLabel(title)
        }
        setAccessibilityValue(label)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 0.065, green: 0.1, blue: 0.12, alpha: 0.96).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 18, yRadius: 18).fill()
        if let symbol {
            let size = symbol.size
            symbol.draw(in: NSRect(x: 29 - size.width / 2, y: bounds.midY - size.height / 2,
                                   width: size.width, height: size.height))
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = (label as NSString).size(withAttributes: attributes)
        (label as NSString).draw(at: NSPoint(x: bounds.maxX - 16 - size.width, y: bounds.midY - size.height / 2),
                                 withAttributes: attributes)
        let track = CGRect(x: 53, y: bounds.midY - 4, width: bounds.width - 118, height: 8)
        let gap: CGFloat = steps == 16 ? 2 : 1
        let pitch = (track.width + gap) / CGFloat(steps)
        let count = pitch >= gap + 1 ? steps : 1
        let segments = NSBezierPath()
        for index in 0..<count {
            let rect = CGRect(x: track.minX + CGFloat(index) * pitch, y: track.minY,
                              width: count == 1 ? track.width : pitch - gap, height: track.height)
            segments.appendRoundedRect(rect, xRadius: 0.8, yRadius: 0.8)
        }
        NSColor.white.withAlphaComponent(0.25).setFill()
        segments.fill()
        NSGraphicsContext.saveGraphicsState()
        segments.addClip()
        Self.accent.setFill()
        NSRect(x: track.minX, y: track.minY, width: track.width * position, height: track.height).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}
