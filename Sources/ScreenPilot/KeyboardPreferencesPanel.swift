import AppKit
import DisplayCore
import SwiftUI

struct KeyboardPreferencesPanel: View {
    @ObservedObject var store: DisplayStore
    @ObservedObject var mediaKeys: MediaKeys
    @ObservedObject var audio: AudioOutput
    var columns = false
    @State private var recording: Recording?

    private struct Recording: Identifiable {
        let key: MediaKey
        var id: MediaKey { key }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if store.competingController {
                ActionMessage(
                    text: L(
                        "MonitorControl is running. Keyboard control and brightness sync will resume when you quit it.",
                        "检测到 MonitorControl 正在运行，已暂停键盘控制与亮度同步。退出它后自动恢复。"), warning: true)
            }
            if store.controls.needsStandardKeys {
                HStack(spacing: 12) {
                    Image(systemName: mediaKeys.authorized ? "checkmark.shield" : "hand.raised")
                        .font(.title2).foregroundStyle(AppPalette.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            mediaKeys.authorized
                                ? L("Accessibility access granted", "已获辅助功能权限")
                                : L("Media keys need Accessibility access", "标准媒体键需要辅助功能权限")
                        ).font(.headline)
                        Text(
                            mediaKeys.authorized
                                ? L("ScreenPilot handles only the keys you enable.", "仅处理已启用的控制键")
                                : L(
                                    "Until you grant access, macOS handles media keys. Custom shortcuts work without this permission.",
                                    "授权前由系统处理。自定义组合键不需要此权限。")
                        )
                        .font(.callout).foregroundStyle(AppPalette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if !mediaKeys.authorized {
                        Button(L("Grant Access…", "前往授权…")) {
                            mediaKeys.requestPermission()
                            if !mediaKeys.authorized {
                                NSWorkspace.shared.open(
                                    URL(
                                        string:
                                            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                                    )!)
                            }
                        }.buttonStyle(.borderedProminent).disabled(store.defaults == nil)
                    }
                    Button {
                        mediaKeys.refreshPermission()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel(L("Check media key permissions again", "重新检查媒体键权限")).help(
                        L("Check permissions again", "重新检查权限")
                    ).disabled(store.defaults == nil)
                }
                .padding(16).panel()
            }
            if let issue = mediaKeys.issue { ActionMessage(text: issue, warning: true) }
            SettingsColumns(wide: columns) {
                PanelSection(L("Brightness & Contrast", "亮度与对比度"), icon: "sun.max") {
                    source(
                        L("Keys", "控制按键"), selection: $store.controls.brightnessKeys,
                        standard: L("Standard brightness keys", "标准亮度键"))
                    if store.controls.brightnessKeys != .off {
                        target(L("Target display", "控制的屏幕"), selection: $store.controls.brightnessTarget, audio: false)
                        if store.controls.brightnessKeys.standard {
                            PreferenceToggle(
                                L("Also use F14 and F15", "同时支持 F14 和 F15"), isOn: $store.controls.alternateKeys,
                                info: L(
                                    "Some external keyboards send these keys for Scroll Lock and Pause. Turn this off if the keys conflict.",
                                    "兼容部分外接键盘的 Scroll Lock 与 Pause 键。有冲突时可以关闭。"))
                            HStack(spacing: 8) {
                                Text(
                                    L(
                                        "⌃ Built-in    ⌃⌘ External    ⇧⌥ Fine    ⌃⌥⌘ Contrast",
                                        "⌃ 内置屏    ⌃⌘ 外屏    ⇧⌥ 细调    ⌃⌥⌘ 对比度")
                                )
                                .font(.callout).foregroundStyle(AppPalette.secondary)
                                .accessibilityLabel(
                                    L(
                                        "Control for the built-in display, Control Command for external displays, Shift Option for fine adjustments, Control Option Command for contrast",
                                        "Control 调内置屏，Control Command 调外屏，Shift Option 细调，Control Option Command 调对比度"))
                                InfoTip(
                                    title: L("Brightness Key Modifiers", "亮度键组合"),
                                    message:
                                        L(
                                            "Hold Control for the built-in display, Control and Command for all external displays, or Shift and Option for fine adjustments. Hold Control, Option and Command with a brightness key to adjust contrast.",
                                            "按住 Control 调内置屏，Control 和 Command 调全部外屏，Shift 和 Option 细调。Control、Option 和 Command 同按亮度键可调对比度。"
                                        )
                                )
                            }
                        }
                        Divider()
                        PreferenceToggle(
                            L("Use fine steps by default", "默认精细调节"), isOn: $store.controls.fineBrightness,
                            info: L(
                                "Each press adjusts about 1/64 of the range, or 1/16 when off. Actual precision depends on the display.",
                                "每次调整约 1/64。关闭后约为 1/16，硬件实际精度取决于显示器。"))
                        PreferenceToggle(
                            L("Show only backlight levels in the overlay", "浮层仅显示背光刻度"),
                            isOn: $store.controls.hardwareScale,
                            info: L(
                                "With hybrid dimming, the overlay uses its full scale for the hardware backlight. Software dimming appears at zero.",
                                "混合调光时，软件调暗区域对应浮层的零刻度，整个浮层用于表示硬件背光。"))
                        if store.controls.brightnessKeys.custom {
                            shortcuts([.brightnessDown, .brightnessUp, .contrastDown, .contrastUp])
                        }
                    }
                }
                PanelSection(L("External Volume & Mute", "外屏音量与静音"), icon: "speaker.wave.2") {
                    source(
                        L("Keys", "控制按键"), selection: $store.controls.volumeKeys,
                        standard: L("Standard volume and mute keys", "标准音量和静音键"))
                    if store.controls.volumeKeys != .off {
                        target(L("Target display", "控制的屏幕"), selection: $store.controls.volumeTarget, audio: true)
                        PreferenceToggle(L("Use fine steps by default", "默认精细调节"), isOn: $store.controls.fineVolume)
                        if store.controls.volumeKeys.standard {
                            let current = audio.name.isEmpty ? L("Detecting audio output…", "正在识别声音输出") : audio.name
                            Label(
                                current
                                    + (audio.hasNativeVolume
                                        ? L("  ·  macOS handles the volume keys", "  ·  标准音量键由系统处理")
                                        : L("  ·  Volume keys can control the display", "  ·  可使用显示器音量键")),
                                systemImage: "hifispeaker"
                            )
                            .font(.callout).foregroundStyle(AppPalette.secondary).fixedSize(
                                horizontal: false, vertical: true)
                        }
                        if store.controls.volumeTarget == .audio {
                            Text(
                                L(
                                    "If speakers share a name, enter the audio device name in Per Display. ScreenPilot sends commands only for a unique match.",
                                    "同名音箱请在逐屏控制里指定音频设备名。匹配不唯一时不会发送命令。")
                            )
                            .font(.callout).foregroundStyle(AppPalette.secondary)
                        }
                        if store.controls.volumeKeys.custom { shortcuts([.volumeDown, .volumeUp, .mute]) }
                    }
                }
            }
        }
        .onAppear { if store.defaults != nil { mediaKeys.refreshPermission() } }
        .sheet(item: $recording, onDismiss: { store.recordingShortcut = false }) { item in
            ShortcutSheet(store: store, action: item.key)
        }
        .onDisappear { store.recordingShortcut = false }
    }

    private func source(_ label: String, selection: Binding<KeySource>, standard: String) -> some View {
        PreferenceChoice(label) {
            Picker(label, selection: selection) {
                Text(L("Off", "关闭")).tag(KeySource.off)
                Text(standard).tag(KeySource.standard)
                Text(L("Custom shortcuts", "自定义快捷键")).tag(KeySource.custom)
                Text(L("Standard keys and shortcuts", "标准键和自定义快捷键")).tag(KeySource.both)
            }
        }
    }

    private func target(_ label: String, selection: Binding<ControlTarget>, audio: Bool) -> some View {
        PreferenceChoice(label) {
            Picker(label, selection: selection) {
                Text(L("Under the pointer", "鼠标所在屏幕")).tag(ControlTarget.pointer)
                Text(L("With the active window", "前台窗口所在屏幕")).tag(ControlTarget.window)
                Text(L("Main display", "主屏")).tag(ControlTarget.main)
                Text(L("All supported displays", "所有可控屏幕")).tag(ControlTarget.all)
                if audio { Text(L("Match audio device name", "按音频设备名称匹配")).tag(ControlTarget.audio) }
            }
        }.help(
            L(
                "If the active window is unavailable, the display under the pointer is used. Displays with keyboard control turned off are skipped.",
                "前台窗口无法读取时使用鼠标所在屏幕。逐屏关闭键盘控制的屏幕会被跳过。"))
    }

    private func shortcuts(_ actions: [MediaKey]) -> some View {
        VStack(spacing: 10) {
            Divider()
            ForEach(actions, id: \.self) { action in
                HStack {
                    Text(action.displayName)
                    Spacer()
                    Button(store.controls.shortcuts[action]?.title ?? L("Record Shortcut…", "录制快捷键…")) {
                        store.recordingShortcut = true
                        recording = Recording(key: action)
                    }
                    .accessibilityLabel(L("Record shortcut for \(action.displayName)", "录制\(action.displayName)快捷键"))
                    .accessibilityValue(store.controls.shortcuts[action]?.title ?? L("Unassigned", "未设置"))
                    Button {
                        store.controls.shortcuts[action] = nil
                    } label: {
                        Image(systemName: "xmark.circle")
                    }.buttonStyle(.borderless).disabled(store.controls.shortcuts[action] == nil)
                        .accessibilityLabel(L("Clear shortcut for \(action.displayName)", "清除\(action.displayName)快捷键"))
                }
            }
        }
    }
}

private struct ShortcutSheet: View {
    @ObservedObject var store: DisplayStore
    let action: MediaKey
    @Environment(\.dismiss) private var dismiss
    @State private var captured: MediaShortcut?
    @State private var issue: RecordingIssue?

    private enum RecordingIssue {
        case unavailable
        case conflict(MediaKey)

        var message: String {
            switch self {
            case .unavailable:
                L("This key is unavailable. Try another combination.", "此按键不可用，请换一个组合键")
            case .conflict(let key):
                L("This shortcut is already assigned to “\(key.displayName)”.", "此按键已分配给「\(key.displayName)」")
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(action.displayName).font(.title2.bold())
            Text(L("Press a key combination or a function key. Press Esc to cancel.", "按下组合键，或直接按一个功能键。Esc 取消。"))
                .foregroundStyle(.secondary)
            ZStack {
                Text(captured?.title ?? L("Waiting for keys…", "等待按键…")).font(.title3.monospaced())
                ShortcutRecorder { event in
                    if event.keyCode == 53 {
                        dismiss()
                        return
                    }
                    captured = nil
                    guard let shortcut = MediaShortcut(event: event) else {
                        issue = .unavailable
                        return
                    }
                    if let other = store.controls.shortcuts.first(where: { $0.key != action && $0.value == shortcut }) {
                        issue = .conflict(other.key)
                        return
                    }
                    issue = nil
                    captured = shortcut
                }
            }
            .frame(maxWidth: .infinity, minHeight: 64, maxHeight: 64).panel()
            if let issue { ActionMessage(text: issue.message, warning: true) }
            HStack {
                Spacer()
                Button(L("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Save", "保存")) {
                    if let captured { store.controls.shortcuts[action] = captured }
                    dismiss()
                }
                .buttonStyle(.borderedProminent).disabled(captured == nil)
            }
        }.padding(24).frame(width: 402)
    }
}

private struct ShortcutRecorder: NSViewRepresentable {
    let capture: (NSEvent) -> Void
    func makeNSView(context: Context) -> RecorderView {
        let view = RecorderView()
        view.capture = capture
        return view
    }
    func updateNSView(_ view: RecorderView, context: Context) { view.capture = capture }

    final class RecorderView: NSView {
        var capture: ((NSEvent) -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.window?.makeFirstResponder(self)
            }
        }
        override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }
        override func keyDown(with event: NSEvent) { if !event.isARepeat { capture?(event) } }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self else { return false }
            keyDown(with: event)
            return true
        }
    }
}
