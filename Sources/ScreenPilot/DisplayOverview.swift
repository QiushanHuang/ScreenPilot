import DisplayCore
import SwiftUI

struct DisplayOverview: View {
    @ObservedObject var store: DisplayStore
    var layout = WorkspaceLayout()
    var configureSleep: () -> Void = {}
    let scrollTo: (DeviceKey) -> Void
    @State private var selected: DeviceKey?
    @State private var hover: DeviceKey?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if store.displays.isEmpty {
            if store.scanning {
                ProgressView(L("Looking for displays…", "正在查找显示器…")).frame(maxWidth: .infinity, minHeight: 220)
            } else {
                ContentUnavailableView {
                    Label(L("No Displays Found", "没有检测到显示器"), systemImage: "display")
                } actions: {
                    Button(L("Detect Again", "重新检测")) { Task { await store.refresh() } }
                }
            }
        } else {
            let live = store.liveDisplays
            VStack(alignment: .leading, spacing: layout.compact ? 9 : 12) {
                if !live.isEmpty {
                    HStack(spacing: 0) {
                        DesktopDiagram(
                            displays: live, highlighted: hover ?? selected, hover: $hover, compact: layout.compact
                        ) {
                            key in
                            selected = key
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { scrollTo(key) }
                        }
                        if live.contains(where: \.builtIn) {
                            Divider().padding(.vertical, 16)
                            WorkspaceActions(store: store, configureSleep: configureSleep).frame(
                                width: L10n.isEnglish ? 255 : 238)
                        }
                    }
                    .frame(height: layout.compact ? 122 : live.count == 1 ? 134 : 166)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .panel()
                    .padding(.bottom, layout.compact ? 2 : 5)
                }
                HStack(spacing: 8) {
                    Text(L("Per Display", "逐屏控制")).font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(
                        .isHeader)
                    Spacer()
                    if store.displays.contains(where: store.supportsDisconnect) && store.displays.count > 1 {
                        Text(L("After stopping output", "停止输出后")).font(.callout).foregroundStyle(AppPalette.secondary)
                        Picker(
                            L("Output recovery", "停止输出后的恢复方式"),
                            selection: Binding(
                                get: { store.outputRecovery }, set: { store.updateStoppedRecovery($0) }
                            )
                        ) {
                            Text(L("Restore in 15s", "15 秒后恢复")).tag(OutputRecoveryMode.preview)
                            Text(L("Manual", "手动恢复")).tag(OutputRecoveryMode.manual)
                        }
                        .labelsHidden().fixedSize()
                        .disabled(store.outputBusy)
                        .help(
                            L(
                                "Applies to Stop Output, Laptop Only and any currently stopped outputs.",
                                "默认用于逐屏停止和仅用内置屏。更改也会影响当前已停止的输出。"))
                    }
                }
                .padding(.horizontal, 2)
                ForEach(store.displays, id: \.key) { display in
                    DisplayRow(
                        display: display, store: store, narrow: layout.narrow,
                        tightControls: layout.tightControls && L10n.isEnglish
                    )
                    .padding(.horizontal, layout.narrow ? 12 : 16)
                    .padding(.vertical, layout.compact ? 11 : 14)
                    .panel(selected: (hover ?? selected) == display.key)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(
                        L("Display \(display.number), \(display.title)", "屏幕 \(display.number)，\(display.title)")
                    )
                    .id(display.key)
                }
            }
            .accessibilityElement(children: .contain)
            .onChange(of: store.liveKeys) {
                selected = nil
                hover = nil
            }
        }
    }
}

private struct WorkspaceActions: View {
    @ObservedObject var store: DisplayStore
    let configureSleep: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if store.displays.contains(where: { !$0.builtIn }) {
                let fallback = store.liveDisplays.contains { !$0.builtIn && !store.supportsDisconnect($0) }
                WorkspaceButton(
                    title: L("Laptop Only", "仅用内置屏"), icon: "laptopcomputer",
                    detail: fallback
                        ? L("Covers unidentified displays", "未识别的外屏将软件黑屏") : L("Windows may move.", "停止外屏输出，桌面可能重排")
                ) {
                    Task { await store.onlyBuiltIn() }
                }
                .disabled(!store.canUseOnlyBuiltIn)
                Divider().padding(.horizontal, 10)
            }
            HStack(spacing: 2) {
                WorkspaceButton(
                    title: store.sleepActive ? L("Exit Sleep Mode", "退出睡眠模式") : L("Sleep Mode", "睡眠模式"),
                    icon: store.sleepActive ? "sunrise" : "moon.stars",
                    detail: store.sleepSession?.interrupted == true
                        ? L("Retry recovery", "再次点击以完成恢复")
                        : store.sleepActive ? store.sleepSettings.recovery.title : store.sleepSettings.summary
                ) {
                    if store.sleepActive { store.restoreAll() } else { Task { await store.onlyBuiltIn(sleep: true) } }
                }
                .disabled(store.sleepActive ? store.returningFromSleep : !store.canUseSleep)
                .accessibilityIdentifier("workspace.sleep")
                .help(
                    store.sleepActive
                        ? L("Restore output and apply your selected recovery behavior.", "恢复输出，并应用你选择的亮度恢复方式。")
                        : L(
                            "Your Mac stays awake. Choose brightness and external display actions in Sleep settings.",
                            "Mac 继续运行。在睡眠设置中可指定亮度和外屏动作。"))
                Button(action: configureSleep) {
                    Image(systemName: "slider.horizontal.3").frame(width: 27, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(AppPalette.accent)
                .accessibilityIdentifier("workspace.sleep.settings")
                .accessibilityLabel(L("Sleep and recovery settings", "睡眠与恢复设置"))
                .help(L("Sleep and recovery settings", "睡眠与恢复设置"))
            }
        }
        .padding(10)
    }
}

private struct WorkspaceButton: View {
    let title: String
    let icon: String
    let detail: String
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium))
                    .foregroundStyle(AppPalette.accent).frame(width: 25)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Text(detail).font(.system(size: 11)).foregroundStyle(AppPalette.secondary).fixedSize(
                        horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9).frame(maxHeight: 74)
            .background(hovering && enabled ? AppPalette.tint : Color.clear, in: RoundedRectangle(cornerRadius: 11))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
    }
}

private struct DesktopDiagram: View {
    let displays: [DisplayModel]
    let highlighted: DeviceKey?
    @Binding var hover: DeviceKey?
    let compact: Bool
    let select: (DeviceKey) -> Void

    var body: some View {
        GeometryReader { geo in
            let frames = DisplayMap.placements(displays.map(\.frame), in: geo.size)
            ForEach(Array(zip(displays, frames)), id: \.0.key) { display, frame in
                DiagramButton(display: display, frame: frame, highlighted: highlighted == display.key) {
                    select(display.key)
                }
                .onHover { hovering in
                    if hovering { hover = display.key } else if hover == display.key { hover = nil }
                }
                .position(x: frame.midX, y: frame.midY)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, compact ? 10 : 17)
        .background {
            Canvas { context, size in
                var points = Path()
                for x in stride(from: 8.0, to: size.width, by: 16) {
                    for y in stride(from: 9.0, to: size.height, by: 16) {
                        points.addEllipse(in: CGRect(x: x, y: y, width: 1.5, height: 1.5))
                    }
                }
                context.fill(points, with: .color(AppPalette.accent.opacity(0.16)))
            }
            .background(AppPalette.accent.opacity(0.03))
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Display layout", "屏幕布局"))
    }
}

private struct DiagramButton: View {
    @ObservedObject var display: DisplayModel
    let frame: CGRect
    let highlighted: Bool
    let select: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(9, frame.height / 6), style: .continuous)
        Button(action: select) {
            ZStack {
                if display.shade.blackedOut {
                    Color(white: 0.1)
                } else {
                    ScreenArtwork(main: display.isMain)
                }
                if display.isMain {
                    Capsule().fill(.white.opacity(0.90)).frame(width: frame.width * 0.65, height: 2.5)
                        .frame(maxHeight: .infinity, alignment: .top).padding(.top, 5)
                }
                VStack(spacing: 1) {
                    Text("\(display.number)")
                        .font(.system(size: min(26, frame.height * 0.44), weight: .semibold, design: .rounded))
                    if frame.height > 73 && frame.width > 64 {
                        Text(
                            display.shade.blackedOut
                                ? L("Blackout", "黑屏") : display.isMain ? L("Main", "主屏") : display.title
                        )
                        .font(.system(size: 11, weight: .medium)).lineLimit(1).padding(.horizontal, 6)
                    }
                }
                .foregroundStyle(.white)
            }
            .frame(width: frame.width, height: frame.height)
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(
                    highlighted ? AppPalette.accent : .black.opacity(0.36), lineWidth: highlighted ? 3 : 1.5)
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            L("Display \(display.number), \(display.title)", "屏幕 \(display.number)，\(display.title)")
                + (display.isMain ? L(", main display", "，主屏") : "")
        )
        .accessibilityIdentifier("diagram.\(display.number)")
        .accessibilityHint(L("Go to the controls for this display.", "定位到这块屏幕的控制行"))
        .accessibilityAddTraits(highlighted ? .isSelected : [])
        .help(L("Show \(display.number) · \(display.title)", "定位到 \(display.number) · \(display.title)"))
    }
}

/// A static, resolution-independent desktop motif. No polling, live desktop capture or animation.
private struct ScreenArtwork: View {
    let main: Bool

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let deep = main ? Color(red: 0.02, green: 0.24, blue: 0.24) : Color(red: 0.10, green: 0.19, blue: 0.27)
            let cool = main ? Color(red: 0.02, green: 0.53, blue: 0.43) : Color(red: 0.27, green: 0.46, blue: 0.53)
            context.fill(
                Path(rect),
                with: .linearGradient(
                    Gradient(colors: [cool, deep]), startPoint: .zero,
                    endPoint: CGPoint(x: size.width, y: size.height)))
            context.scaleBy(x: size.width, y: size.height)
            for (index, offset) in [0.0, 0.17, 0.32].enumerated() {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: 0.68 + offset))
                path.addCurve(
                    to: CGPoint(x: 1, y: 0.16 + offset),
                    control1: CGPoint(x: 0.52, y: 1.1 + offset),
                    control2: CGPoint(x: 0.72, y: 0.18 + offset))
                path.addLine(to: CGPoint(x: 1, y: 1))
                path.addLine(to: CGPoint(x: 0, y: 1))
                path.closeSubpath()
                context.fill(path, with: .color(index == 1 ? deep.opacity(0.5) : .mint.opacity(0.18)))
            }
        }
    }
}
