import Combine
import DisplayCore
import SwiftUI

/// Brightness publishes while tracking. Drafts isolate the pointer from slow
/// readbacks. Other channels commit on release, and keys bypass pointer snap.
struct ControlSlider: View {
    let store: DisplayStore
    let targets: [DisplayModel]
    let channel: ControlChannel
    let compact: Bool
    let showValue: Bool
    let previewValue: ((Double?) -> Void)?
    let tracking: SliderGroup?

    // The parent observes the display(s). Copy all visible inputs into the
    // value of the child, so SwiftUI can skip unchanged channels but cannot
    // compare two snapshots solely by the same display object references.
    private let value: Double
    private let floor: Double
    private let enabled: Bool
    private let title: String
    private let muted: Bool
    private let mutePending: Bool
    private let showTicks: Bool
    private let modes: [BrightnessMode]

    init(
        store: DisplayStore, targets: [DisplayModel], channel: ControlChannel,
        compact: Bool = true, showValue: Bool = true, previewValue: ((Double?) -> Void)? = nil,
        tracking: SliderGroup? = nil
    ) {
        self.store = store
        self.targets = targets
        self.channel = channel
        self.compact = compact
        self.showValue = showValue && store.controls.showPercent
        self.showTicks = store.controls.showTicks
        self.previewValue = previewValue
        self.tracking = tracking
        value =
            targets.count == 1
            ? targets[0].percentage(channel)
            : targets.reduce(0) { $0 + $1.percentage(channel) } / Double(max(1, targets.count))
        floor = channel == .brightness && targets.contains { $0.appleControl || $0.mode == .software } ? 5 : 0
        enabled =
            (tracking?.generation == nil || tracking?.generation == store.generation) && !targets.isEmpty
            && targets.allSatisfy { store.canAdjust(channel, on: $0) }
        title = targets.count == 1 ? targets[0].title : L("\(targets.count) displays", "\(targets.count) 块屏幕")
        muted = channel == .volume && !targets.isEmpty && targets.allSatisfy { $0.isMuted }
        mutePending = channel == .volume && targets.contains { $0.pendingValues[.volume] != nil }
        modes = targets.map(\.mode)
    }

    @State private var draft: Double?
    @State private var original: Double?
    @State private var startLevels: [DeviceKey: Double] = [:]
    @State private var moved = false

    private var currentGroup: Bool { tracking?.generation == nil || tracking?.generation == store.generation }
    private var number: String { "\(Int((draft ?? value).rounded()))%" }
    private var audioIcon: String {
        if muted { return "speaker.slash.fill" }
        switch draft ?? value {
        case ..<1: return "speaker.fill"
        case ..<35: return "speaker.wave.1.fill"
        case ..<68: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }
    private var name: String {
        if channel == .brightness && targets.count == 1 && targets[0].mode == .software {
            return L("Software Dimming", "软件亮度")
        }
        return channel.label
    }

    var body: some View {
        HStack(spacing: compact ? 6 : 8) {
            if channel == .volume {
                Button {
                    guard currentGroup else { return }
                    let shouldMute = !muted
                    for d in targets where d.isMuted != shouldMute { store.toggleMute(d) }
                } label: {
                    Image(systemName: audioIcon).frame(width: 24, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(
                    muted
                        ? L("Unmute", "恢复声音")
                        : targets.count == 1 ? targets[0].volumeLabel : L("Mute selected displays", "静音所选显示器")
                )
                .accessibilityLabel((muted ? L("Unmute ", "恢复声音，") : L("Mute ", "静音，")) + title)
                .disabled(!enabled || mutePending)
            } else {
                Image(systemName: channel == .brightness && !compact ? "sun.min" : channel.symbol)
                    .frame(width: compact ? 24 : 14).accessibilityHidden(true)
            }
            Slider(
                value: Binding(get: { max(floor, draft ?? value) }, set: valueChanged),
                in: floor...100, onEditingChanged: editing
            )
            .accessibilityLabel(L("\(name) on \(title)", "\(title)的\(name)"))
            .accessibilityValue(number)
            .accessibilityIdentifier("display.\(targets.count == 1 ? targets[0].number : 0).\(channel.rawValue)")
            .help(
                targets.count > 1
                    ? L(
                        "Shows the average. Drag to set the same level for all eligible displays.",
                        "当前为各屏平均值，拖动后统一设置\(name)") : "\(title) · \(name)"
            )
            .disabled(!enabled)
            .background {
                if showTicks {
                    SliderTicks(floor: floor)
                        .fill(AppPalette.secondary.opacity(0.65))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            if !compact {
                Image(systemName: "sun.max.fill").frame(width: 14).accessibilityHidden(true)
            }
            if showValue {
                Text(number).font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit()
                    .frame(width: 38, alignment: .trailing).accessibilityHidden(true)
            }
        }
        .font(.system(size: 12)).foregroundStyle(AppPalette.secondary)
        .onChange(of: draft) { previewValue?(draft) }
        .onChange(of: enabled) {
            if !enabled {
                draft = nil
                original = nil
            }
        }
        .onChange(of: modes) {
            draft = nil
            original = nil
        }
    }

    private func valueChanged(_ value: Double) {
        guard enabled, currentGroup else { return }
        let dragging = draft != nil
        let atStart = dragging && !Self.changed(from: original, to: value)
        // NSSlider also sends its starting value on mouse-down. Snapping
        // that sample could change all members of a merged group on a click.
        if atStart && !moved { return }
        let next =
            atStart
            ? (original ?? value) : (store.controls.snap && dragging ? max(floor, SliderSteps.snap(value)) : value)
        if dragging {
            if !Self.changed(from: draft, to: next) { return }
            moved = true
            draft = next
        }
        if channel == .brightness && dragging {
            for display in targets {
                // Returning the merged thumb to its origin restores the initial
                // per-screen offsets, rather than setting everything to the mean.
                guard let start = startLevels[display.key] else { continue }
                let level = atStart || !Self.changed(from: original, to: next) ? start : next
                store.dragBrightness(level, on: display)
            }
        } else if !dragging {
            for display in targets { store.adjust(channel, to: next, on: display) }
        }
    }

    static func changed(from original: Double?, to next: Double) -> Bool {
        guard let original else { return false }
        return abs(original - next) > 0.0001
    }

    private func editing(_ active: Bool) {
        tracking?.isTracking = active
        if active {
            if enabled && currentGroup {
                // Mixed native/software groups can average below the allowed
                // slider minimum. A click at the visible stop is still a no-op.
                let start = max(floor, value)
                draft = start
                original = start
                moved = false
                startLevels = Dictionary(
                    targets.map { ($0.key, $0.percentage(channel)) }, uniquingKeysWith: { first, _ in first })
            }
        } else if let next = draft {
            defer {
                draft = nil
                original = nil
                moved = false
                startLevels.removeAll(keepingCapacity: true)
            }
            // Brightness has already been submitted and its final readback
            // belongs to the store. Never repeat a failed setting here.
            guard channel != .brightness, enabled, currentGroup, Self.changed(from: original, to: next) else { return }
            for d in targets where d.percentage(channel) != next {
                store.adjust(channel, to: next, on: d, immediate: true)
            }
        }
    }
}

/// A single shape avoids a geometry reader and five subviews per slider.
struct SliderTicks: Shape {
    let floor: Double
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for tick in SliderSteps.ticks {
            let fraction = max(0, (tick - floor) / (100 - floor))
            let x = rect.minX + 8 + max(0, rect.width - 16) * fraction
            path.addRect(CGRect(x: x - 0.75, y: rect.midY - 5.5, width: 1.5, height: 11))
        }
        return path
    }
}

/// A cached view must not observe the store or its displays between openings.
/// Listen for changes only while attached, then refresh once when reattached.
@MainActor final class SliderGroup: ObservableObject {
    let displays: [DisplayModel]
    let generation: UUID?
    private var observers: [AnyCancellable] = []
    private var lastOpening: [VisibleState] = []
    private var changedWhileOpen = false

    // Compare just the inputs used by the cards at the next opening. No
    // polling or updates while hidden, and no snapshots on each drag sample.
    private struct VisibleState: Equatable {
        let title: String
        let number: Int
        let mode: BrightnessMode
        let method: String
        let levels: [Double]
        let available: [Bool]
        let muted, pendingMute, busy, probing: Bool
        let volumeLabel: String
        let error: String?
        let ticks, percent: Bool
        @MainActor init(_ d: DisplayModel, _ store: DisplayStore) {
            title = d.title
            number = d.number
            mode = d.mode
            method = d.menuMethod
            levels = ControlChannel.allCases.map { d.percentage($0) }
            available = ControlChannel.allCases.map { channel in
                store.controls.visible(channel, apple: d.appleControl) && store.canAdjust(channel, on: d)
            }
            muted = d.isMuted
            pendingMute = d.pendingValues[.volume] != nil
            busy = d.busy
            probing = d.probing
            volumeLabel = d.volumeLabel
            error = d.error
            ticks = store.controls.showTicks
            percent = store.controls.showPercent
        }
    }
    var isTracking = false
    var isObserving: Bool { !observers.isEmpty }
    init(_ displays: [DisplayModel], store: DisplayStore? = nil) {
        self.displays = displays
        generation = store?.generation
        observe(store)
    }
    func observe(_ store: DisplayStore?) {
        guard observers.isEmpty else { return }
        let current = store.map { source in displays.map { VisibleState($0, source) } } ?? []
        let refresh = changedWhileOpen || current != lastOpening
        lastOpening = current
        changedWhileOpen = false
        let redraw: (()) -> Void = { [weak self] _ in
            self?.changedWhileOpen = true
            self?.objectWillChange.send()
        }
        if let store { observers.append(store.objectWillChange.sink(receiveValue: redraw)) }
        for display in displays { observers.append(display.objectWillChange.sink(receiveValue: redraw)) }
        if refresh { objectWillChange.send() }
    }
    func suspend() { observers.removeAll(keepingCapacity: true) }
}

struct MenuSliders: View {
    let store: DisplayStore
    @ObservedObject var group: SliderGroup
    let channels: [ControlChannel]

    var body: some View {
        let ds = group.displays
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                if let d = ds.first, ds.count == 1 {
                    Text("\(d.number)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(AppPalette.accent)
                        .frame(minWidth: 19, minHeight: 18)
                        .background(AppPalette.selected, in: RoundedRectangle(cornerRadius: 5))
                        .accessibilityLabel(L("Display \(d.number)", "屏幕 \(d.number)"))
                } else {
                    Image(systemName: "display.2").foregroundStyle(AppPalette.accent).accessibilityHidden(true)
                }
                Text(ds.count > 1 ? L("All Displays", "全部显示器") : ds.first?.title ?? L("Display", "显示器"))
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 2)
                if ds.contains(where: { $0.error != nil }) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(AppPalette.warning)
                        .help(ds.compactMap(\.error).joined(separator: "\n"))
                        .accessibilityLabel(ds.compactMap(\.error).joined(separator: "，"))
                }
                if ds.contains(where: { $0.busy || $0.probing }) { ProgressView().controlSize(.mini) }
                if ds.count > 1 {
                    Text(L("\(ds.count) displays", "\(ds.count) 块")).font(.caption).foregroundStyle(.secondary)
                } else if let d = ds.first, channels.contains(.brightness) {
                    Text(d.menuMethod).help(d.brightnessHelp)
                        .font(.caption).foregroundStyle(AppPalette.secondary)
                }
            }
            .frame(height: 18)
            ForEach(channels, id: \.self) { channel in
                let targets =
                    ds.count == 1
                    ? ds
                    : ds.filter {
                        store.controls.visible(channel, apple: $0.appleControl) && $0.available(channel)
                            && !$0.shade.blackedOut
                    }
                ControlSlider(store: store, targets: targets, channel: channel, tracking: group)
                    .frame(height: 22)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(AppPalette.surface.opacity(0.8), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .padding(.horizontal, 9).padding(.vertical, 3)
        .tint(AppPalette.accent)
    }

    static func height(_ count: Int) -> CGFloat { CGFloat(38 + count * 26) }
}
