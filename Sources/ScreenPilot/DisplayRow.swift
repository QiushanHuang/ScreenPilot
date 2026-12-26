import DisplayCore
import SwiftUI

struct DisplayRow: View {
    @ObservedObject var display: DisplayModel
    @ObservedObject var store: DisplayStore
    let narrow: Bool
    @State private var renaming = false
    @State private var draft = ""
    @State private var showTuning = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if narrow {
                VStack(spacing: 9) {
                    HStack(spacing: 12) {
                        identity
                        Spacer(minLength: 0)
                        actions.fixedSize()
                    }
                    controls
                }
            } else {
                HStack(spacing: 15) {
                    identity.frame(width: 196, alignment: .leading)
                    controls.frame(maxWidth: .infinity)
                    actions.fixedSize()
                }
            }
            if store.isShared(display) {
                Divider()
                HStack {
                    Label("主机切换", systemImage: "arrow.left.arrow.right")
                        .font(.callout.weight(.medium)).foregroundStyle(AppPalette.secondary)
                    Spacer()
                    HostButtons(store: store, display: display, bridge: store.windowsBridge)
                }
            }
            DisplayFeedback(display: display)
        }
        .sheet(isPresented: $showTuning) {
            TuningEditor(store: store, display: display, audio: store.audio)
        }
        .sheet(isPresented: $renaming) {
            VStack(alignment: .leading, spacing: 16) {
                Text("重命名屏幕 \(display.number)").font(.title2.bold())
                TextField(display.systemName, text: $draft)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("屏幕名称")
                Text("留空将使用系统名称「\(display.systemName)」").font(.callout).foregroundStyle(AppPalette.secondary)
                HStack {
                    Spacer()
                    Button("取消") { renaming = false }.keyboardShortcut(.cancelAction)
                    Button("保存") {
                        display.alias = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                        display.saveName()
                        renaming = false
                    }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }
            .padding(26).frame(width: 380)
        }
    }

    private var identity: some View {
        HStack(spacing: 12) {
            Text("\(display.number)")
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .foregroundStyle(display.isDisconnected ? AppPalette.secondary : AppPalette.accent)
                .frame(width: 40, height: 40)
                .background(
                    display.isDisconnected ? AppPalette.canvas : AppPalette.tint,
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
                .accessibilityLabel("屏幕 \(display.number)")
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(display.title).font(.system(size: 15, weight: .semibold))
                        .lineLimit(1).truncationMode(.middle).help(display.title)
                    if display.isMain {
                        Text("主屏").font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(AppPalette.tint, in: Capsule()).foregroundStyle(AppPalette.accent).fixedSize()
                    }
                }
                Text(display.detail).monospacedDigit().font(.system(size: 11))
                    .foregroundStyle(AppPalette.secondary).lineLimit(1).help(display.detail)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var controls: some View {
        if display.isDisconnected {
            Label("已停止 Mac 输出", systemImage: "display.trianglebadge.exclamationmark")
                .font(.callout.weight(.medium)).foregroundStyle(AppPalette.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if display.shade.blackedOut {
            HStack {
                if let deadline = display.blackoutDeadline {
                    Countdown(deadline: deadline)
                    Button("保持黑屏") { store.keepBlackout(display) }
                } else {
                    Label("已黑屏，点击屏幕可恢复", systemImage: "moon.fill")
                }
                Spacer(minLength: 0)
            }
            .font(.callout).foregroundStyle(AppPalette.secondary)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                if display.tuning.brightness.enabled { BrightnessControl(display: display, store: store) }
                if store.controls.showVolume && display.available(.volume) {
                    ControlSlider(store: store, targets: [display], channel: .volume)
                }
                if store.controls.showContrast && display.available(.contrast) {
                    ControlSlider(store: store, targets: [display], channel: .contrast)
                }
                if !display.tuning.brightness.enabled && !(store.controls.showVolume && display.available(.volume))
                    && !(store.controls.showContrast && display.available(.contrast))
                {
                    Button("设置显示器控制…") { showTuning = true }.buttonStyle(.link)
                }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if display.isDisconnected {
                Button("恢复输出") { Task { _ = await store.restoreDisconnected(display) } }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("恢复 \(display.title) 的输出")
                    .disabled(store.connectionBusy || store.hostSwitchBusy || store.scanning)
            } else {
                Button {
                    store.blackout(display)
                } label: {
                    Label(
                        display.shade.blackedOut ? "恢复画面" : "黑屏",
                        systemImage: display.shade.blackedOut ? "sun.max" : "moon")
                }
                .accessibilityIdentifier("display.\(display.number).blackout")
                .accessibilityLabel("\(display.shade.blackedOut ? "恢复画面" : "黑屏")，\(display.title)")
                .help(display.shade.blackedOut ? "恢复画面，保留先前调暗程度" : "保留桌面与背光，先预览 12 秒。点击黑屏可恢复。")
                .disabled(!display.shade.blackedOut && (store.scanning || store.connectionBusy))
                if store.displays.count > 1 {
                    Button("停止输出") { Task { await store.disconnect(display) } }
                        .accessibilityLabel("停止 \(display.title) 的 Mac 输出")
                        .help(
                            !store.supportsDisconnect(display)
                                ? "无法确认显示器身份，可用黑屏保留桌面"
                                : store.liveKeys.count <= 1
                                    ? "需保留最后一块正在输出的屏幕"
                                    : "可能重新排列桌面。\(store.outputRecovery.automaticallyRestores ? "15 秒后恢复" : "需手动恢复")。"
                        )
                        .disabled(
                            !store.supportsDisconnect(display) || store.outputBusy || display.busy
                                || store.liveKeys.count <= 1)
                }
            }
            Menu {
                Button("显示器控制…") { showTuning = true }
                    .disabled(display.isDisconnected)
                Button("重命名…") {
                    draft = display.alias
                    renaming = true
                }
                if !display.isDisconnected && (display.powerSupported || display.inputSupported) {
                    Divider()
                    Group {
                        if display.inputSupported {
                            Menu("切换输入源") {
                                ForEach([17, 18, 15, 16, 27], id: \.self) { value in
                                    Button(inputName(value) + "…") { confirm("input", value: value) }
                                }
                            }
                        }
                        if display.powerSupported {
                            Button("硬件休眠…") { confirm("power", value: 4) }
                            Button("尝试唤醒") { Task { await store.send("power", value: 1, to: display) } }
                        }
                    }
                    .disabled(display.busy || store.outputBusy)
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 17)).frame(width: 26, height: 28)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("\(display.title)的更多操作").help("重命名与更多操作")
        }
        .controlSize(.large)
    }

    private func confirm(_ feature: String, value: Int) {
        let alert = NSAlert()
        alert.messageText =
            feature == "input" ? "将「\(display.title)」切换到 \(inputName(value))？" : "让「\(display.title)」休眠？"
        alert.informativeText =
            feature == "input"
            ? "目标接口需要信号。切换后 Mac 可能失去这块屏幕的控制，必要时用显示器按键切回。"
            : "部分显示器需要实体按键唤醒。恢复软件黑屏无法唤醒硬件。"
        alert.addButton(withTitle: feature == "input" ? "切换输入" : "休眠此屏幕")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            Task { await store.send(feature, value: value, to: display) }
        }
    }
}

struct DisplayFeedback: View {
    @ObservedObject var display: DisplayModel
    var body: some View {
        if let error = display.error {
            ActionMessage(text: error, warning: true)
        } else if let message = display.actionNote {
            ActionMessage(text: message)
        }
    }
}

struct BrightnessControl: View {
    @ObservedObject var display: DisplayModel
    @ObservedObject var store: DisplayStore
    var quick = false
    @State private var draft: Double?
    private var percent: Double { draft ?? display.brightness }
    private var mode: String { display.brightnessMethod }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if quick {
                    Text("\(display.number) · \(display.title)").font(.headline).lineLimit(1)
                    Text(display.mode == .hardware ? "背光" : "软件").font(.caption).foregroundStyle(.secondary)
                } else if display.hardwareAvailable {
                    Menu {
                        Picker(
                            "亮度方式",
                            selection: Binding(
                                get: { display.brightnessPreference }, set: { store.chooseBrightness($0, for: display) }
                            )
                        ) {
                            ForEach(BrightnessPreference.allCases, id: \.self) { choice in
                                Text(choice.title).tag(choice)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Text(mode).font(.callout.weight(.medium))
                    }
                    .fixedSize().menuStyle(.borderlessButton)
                    .accessibilityLabel("\(display.title)亮度方式").accessibilityValue(mode)
                    .disabled(display.busy || !store.canAdjust(.brightness, on: display))
                } else {
                    Text(display.probing ? "检测亮度…" : mode).font(.callout.weight(.medium))
                }
                if !quick && display.mode == .software && !display.probing {
                    InfoTip(title: mode, message: display.brightnessHelp)
                }
                Spacer(minLength: 0)
                if display.busy || display.probing { ProgressView().controlSize(.mini) }
                if store.controls.showPercent {
                    Text("\(Int(percent.rounded()))%")
                        .font(.system(size: quick ? 13 : 16, weight: .semibold, design: .rounded)).monospacedDigit()
                }
            }
            .frame(height: 22)
            ControlSlider(
                store: store, targets: [display], channel: .brightness,
                compact: false, showValue: false, previewValue: { draft = $0 })
        }
    }
}
