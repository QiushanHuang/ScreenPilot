import AppKit
import DisplayCore
import SwiftUI

private final class ShadePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
@MainActor final class OverlayController {
    private var windows: [UInt32: NSPanel] = [:]
    private let present: (@MainActor (NSPanel) -> Void)?
    init(preview: Bool = false, present: @escaping @MainActor (NSPanel) -> Void = { $0.orderFrontRegardless() }) {
        self.present = preview ? nil : present
    }
    private var badges: [NSPanel] = []
    private var identifyTask: Task<Void, Never>?
    var count: Int { windows.count }
    func hasDimmingPanel(for display: DisplayModel, opacity: Double) -> Bool {
        guard let p = windows[display.id] else { return false }
        return p.isVisible && p.ignoresMouseEvents && p.frame == display.frame &&
            abs(p.alphaValue - opacity) < 0.005
    }
    func update(_ display: DisplayModel, gammaApplied: Bool = false, restore: @escaping () -> Void, keep: @escaping () -> Void) {
        guard let present else { return }
        let opacity = display.shade.opacity
        guard !display.isDisconnected, !gammaApplied, opacity > 0 else {
            windows.removeValue(forKey: display.id)?.close()
            return
        }
        let existing = windows[display.id]
        let panel = existing ?? makePanel(frame: display.frame)
        if existing == nil { windows[display.id] = panel }
        if panel.frame != display.frame { panel.setFrame(display.frame, display: true) }

        // An empty panel already has an opaque black background. Only a real
        // blackout needs a SwiftUI tree to handle recovery and confirmation.
        if display.shade.blackedOut {
            panel.ignoresMouseEvents = false
            panel.contentView = NSHostingView(
                rootView: BlackoutSurface(
                    number: display.number, deadline: display.blackoutDeadline, restore: restore, keep: keep))
        } else if existing == nil || !panel.ignoresMouseEvents {
            panel.ignoresMouseEvents = true
            panel.contentView = nil
        }
        if panel.alphaValue != opacity { panel.alphaValue = opacity }
        if existing == nil { present(panel) }
    }
    private func makePanel(frame: CGRect) -> NSPanel {
        let p = ShadePanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.backgroundColor = .black
        p.isOpaque = true
        p.hasShadow = false
        p.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        return p
    }
    func removeMissing(_ ids: Set<UInt32>) {
        for key in Array(windows.keys) where !ids.contains(key) { windows.removeValue(forKey: key)?.close() }
    }
    func removeAll() {
        identifyTask?.cancel()
        identifyTask = nil
        windows.values.forEach { $0.close() }
        windows.removeAll()
        badges.forEach { $0.close() }
        badges.removeAll()
    }
    func identify(_ displays: [DisplayModel]) {
        guard let present else { return }
        identifyTask?.cancel()
        badges.forEach { $0.close() }
        badges.removeAll()
        for d in displays {
            let rect = CGRect(x: d.frame.midX - 115, y: d.frame.midY - 85, width: 230, height: 170)
            let p = makePanel(frame: rect)
            p.backgroundColor = .clear
            p.isOpaque = false
            p.ignoresMouseEvents = true
            p.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
            p.contentView = NSHostingView(
                rootView: VStack(spacing: 6) {
                    Text("\(d.number)").font(.system(size: 68, weight: .bold, design: .rounded))
                    Text(d.title).font(.system(size: 16, weight: .medium)).lineLimit(1)
                    Text(d.isMain ? L("Main Display", "主显示器") : L("Display", "显示器")).font(.caption).foregroundStyle(.secondary)
                }.foregroundStyle(.white).frame(width: 230, height: 170).background(
                    .black.opacity(0.85), in: RoundedRectangle(cornerRadius: 24)))
            present(p)
            badges.append(p)
        }
        identifyTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
            self?.badges.forEach { $0.close() }
            self?.badges.removeAll()
        }
    }
}
private struct BlackoutSurface: View {
    let number: Int
    let deadline: Date?
    let restore: () -> Void
    let keep: () -> Void
    var body: some View {
        ZStack {
            Color.black.contentShape(Rectangle()).onTapGesture(perform: restore)
                .accessibilityLabel(L("Restore Display", "恢复屏幕")).accessibilityAddTraits(.isButton).accessibilityAction { restore() }
            if let deadline {
                VStack(spacing: 12) {
                    Image(systemName: "moon.fill").font(.system(size: 28)).foregroundStyle(.mint)
                    Text(L("Display \(number) is blacked out", "屏幕 \(number) 已黑屏")).font(.title2.weight(.semibold))
                    Countdown(deadline: deadline)
                    Text(L("Click anywhere to restore the picture, even after choosing Keep.", "保持后，点击屏幕即可恢复")).font(.callout).foregroundStyle(.secondary)
                    HStack(spacing: 14) {
                        Button(L("Restore Display", "恢复屏幕"), action: restore).buttonStyle(.bordered)
                        Button(L("Keep Blackout", "保持黑屏"), action: keep).buttonStyle(.borderedProminent).tint(.mint)
                    }
                    Text(L("You can also restore all displays from the menu bar.", "也可从菜单栏恢复所有屏幕")).font(.caption).foregroundStyle(.secondary)
                }.padding(28).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
            }
        }.preferredColorScheme(.dark).ignoresSafeArea()
    }
}

/// Only the label ticks and only while a timed preview is visible.
struct Countdown: View {
    let deadline: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = max(0, Int(ceil(deadline.timeIntervalSince(context.date))))
            Label(seconds == 0 ? L("Restoring…", "正在恢复…") : L("Restoring in \(seconds)s", "\(seconds) 秒后恢复"), systemImage: "timer")
                .monospacedDigit()
        }
    }
}
