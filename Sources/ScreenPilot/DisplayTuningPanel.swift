import AppKit
import DisplayCore
import SwiftUI

struct DisplayTuningPanel: View {
    @ObservedObject var store: DisplayStore
    var columns = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("Settings are saved per display.", "每块显示器单独保存")).font(.callout).foregroundStyle(
                    AppPalette.secondary)
                Spacer()
                Button {
                    store.identify()
                } label: {
                    Label(L("Identify Displays", "识别屏幕"), systemImage: "number.square")
                }
                .disabled(store.liveDisplays.isEmpty || store.scanning)
            }
            if store.displays.isEmpty {
                ContentUnavailableView(L("No displays detected", "未检测到屏幕"), systemImage: "display")
            }
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: columns ? 2 : 1),
                spacing: 12
            ) {
                ForEach(store.displays, id: \.key) { d in
                    TuningSummary(store: store, display: d)
                }
            }
        }
    }
}

private struct TuningSummary: View {
    @ObservedObject var store: DisplayStore
    @ObservedObject var display: DisplayModel
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                Image(systemName: display.builtIn ? "laptopcomputer" : "display")
                    .font(.system(size: 23)).foregroundStyle(AppPalette.accent)
                    .frame(width: 44, height: 44).background(AppPalette.tint, in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(display.number) · \(display.title)").font(.headline).lineLimit(1)
                        .truncationMode(.middle).help(display.title)
                    Text(display.isDisconnected ? L("Output stopped", "已停止输出") : display.methodDescription)
                        .font(.callout).foregroundStyle(AppPalette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if display.probing { ProgressView().controlSize(.small) }
                Button(L("Detect", "检测")) { Task { await store.inspectDisplay(display) } }
                    .help(
                        L("Check which controls this display supports without changing its settings", "只读查询这块屏幕支持的控制项目")
                    ).accessibilityLabel(L("Detect controls for \(display.title)", "检测 \(display.title)"))
                    .disabled(!display.appleControl && !display.tuning.ddcEnabled)
                Button(L("Configure…", "配置…")) { editing = true }
                    .accessibilityLabel(L("Configure \(display.title)", "配置 \(display.title)"))
            }
            .disabled(
                display.probing || display.busy || display.isDisconnected || store.scanning || store.connectionBusy
                    || store.hostSwitchBusy)
            if !display.isDisconnected {
                Divider()
                HStack(spacing: 14) {
                    ForEach(ControlChannel.allCases, id: \.self) { channel in
                        if !display.builtIn || channel == .brightness {
                            let usable = display.available(channel)
                            Label(channel.label, systemImage: usable ? "checkmark.circle.fill" : "minus.circle")
                                .font(.callout).foregroundStyle(usable ? AppPalette.accent : AppPalette.secondary)
                                .accessibilityValue(
                                    usable ? L("Available", "可用") : L("Disabled or no reading", "未启用或未读取"))
                        }
                    }
                    Spacer(minLength: 0)
                    Label(
                        display.tuning.keyboardEnabled ? L("Keyboard on", "允许键盘控制") : L("Keyboard off", "键盘控制关闭"),
                        systemImage: "keyboard"
                    )
                    .font(.callout).foregroundStyle(AppPalette.secondary)
                }
                if display.tuning.brightness.enabled && !display.hardwareAvailable && !display.builtIn
                    && display.tuning.ddcEnabled && !display.probing
                {
                    Text(
                        display.tuning.readAttempts == 0
                            ? L("Automatic reads are off. Click Detect to check.", "自动读取已关闭，可点击检测。")
                            : L(
                                "No backlight reading yet. Software Dimming is still available. See Diagnostics for details.",
                                "暂未读到硬件亮度，软件调暗仍可使用。详情见诊断。")
                    )
                    .font(.callout).foregroundStyle(AppPalette.secondary)
                }
            }
        }
        .padding(17).panel()
        .sheet(isPresented: $editing) { TuningEditor(store: store, display: display, audio: store.audio) }
    }
}

extension DisplayModel {
    var methodDescription: String {
        if probing { return L("Checking controls…", "正在检测控制能力…") }
        let type = builtIn ? L("Built-in", "内置") : L("External", "外接")
        let method: String
        if !tuning.brightness.enabled {
            method = L("Brightness control off", "亮度控制关闭")
        } else if mode == .software {
            method =
                isExternalHDR
                ? L("HDR overlay", "HDR · 软件遮罩")
                : tuning.avoidGamma || appleControl
                    ? L("Dimming overlay", "软件遮罩") : L("Gamma with overlay fallback", "软件伽马，必要时使用遮罩")
        } else if appleControl {
            method = L("Apple backlight", "Apple 原生背光")
        } else {
            method = usesHybrid ? L("DDC + software dimming", "DDC 与软件混合调光") : L("DDC backlight", "DDC 硬件背光")
        }
        return "\(type) · \(method)"
    }
}

struct CalibrationDraft {
    var low: String
    var high: String
    var codes: String
    init(_ tuning: ChannelTuning) {
        low = tuning.minimum.map(String.init) ?? ""
        high = tuning.maximum.map(String.init) ?? ""
        codes = tuning.codesText
    }
    func validated(channel: ControlChannel, base: ChannelTuning, reading: MonitorReading?) throws -> ChannelTuning {
        func number(_ text: String) throws -> Int? {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return nil }
            guard trimmed.allSatisfy(\.isNumber), let n = Int(trimmed), (0...65535).contains(n) else {
                throw HardwareFailure(
                    message: L(
                        "Enter nonnegative whole numbers for \(channel.label) or leave the fields blank for automatic detection.",
                        "\(channel.label)范围需要填写非负整数，留空可自动识别"))
            }
            return n
        }
        guard let selected = channel.parseCodes(codes) else {
            let names = channel.allowedCodes.map { String(format: "%02X", $0) }.joined(separator: L(", ", "、"))
            throw HardwareFailure(
                message: L(
                    "Valid \(channel.label) codes are \(names). Separate codes with commas and avoid duplicates.",
                    "\(channel.label)只允许 \(names)，多个代码用逗号分隔且不能重复"))
        }
        var result = base
        result.minimum = try number(low)
        result.maximum = try number(high)
        result.codes = selected
        for code in selected.isEmpty ? [channel.defaultCode] : selected {
            let maximum = code == reading?.code ? reading?.maximum ?? 65535 : 65535
            guard let profile = result.calibrated(for: channel, code: code),
                profile.rawRange(deviceMaximum: maximum) != nil
            else {
                throw HardwareFailure(
                    message: L(
                        "The \(channel.label) minimum must be below the maximum. Both values must be within the display’s range.",
                        "\(channel.label)最小值应低于最大值，且不能超出设备量程"))
            }
        }
        return result
    }
}

/// Keep edits local until the user confirms. A changed cable or a replaced
/// display invalidates the whole draft, even if the system reuses a number.
struct TuningEditor: View {
    @ObservedObject var store: DisplayStore
    @ObservedObject var display: DisplayModel
    @ObservedObject var audio: AudioOutput
    @Environment(\.dismiss) private var dismiss
    @State private var draft: DisplayTuning
    @State private var inputs: [ControlChannel: CalibrationDraft]
    @State private var advanced = false
    @State private var calibration = ControlChannel.brightness
    @State private var confirmingReset = false
    @State private var confirmRisk = false
    @State private var saving = false
    @State private var customCount: Bool

    init(store: DisplayStore, display: DisplayModel, audio: AudioOutput, expanded: Bool = false) {
        self.store = store
        self.display = display
        self.audio = audio
        _draft = State(initialValue: display.tuning)
        _inputs = State(initialValue: Self.rows(display.tuning))
        _advanced = State(initialValue: expanded)
        _customCount = State(initialValue: [2, 4].contains(display.tuning.readAttempts))
    }

    private static func rows(_ tuning: DisplayTuning) -> [ControlChannel: CalibrationDraft] {
        Dictionary(uniqueKeysWithValues: ControlChannel.allCases.map { ($0, CalibrationDraft(tuning[$0])) })
    }
    private var stale: Bool { display.isDisconnected || !store.displays.contains { $0 === display } }
    private var ddc: Bool { !display.builtIn && draft.ddcEnabled }
    private var validated: Result<DisplayTuning, Error> {
        Result {
            var value = draft
            value.audioDeviceName = String(
                value.audioDeviceName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(128))
            for channel in ControlChannel.allCases {
                guard let row = inputs[channel], !display.builtIn else { continue }
                value[channel] = try row.validated(
                    channel: channel, base: draft[channel], reading: display.readings[channel])
            }
            return value
        }
    }

    var body: some View {
        let validation = validated
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                Image(systemName: display.builtIn ? "laptopcomputer" : "display")
                    .font(.system(size: 26)).foregroundStyle(AppPalette.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(display.number) · \(display.title)").font(.title2.bold()).lineLimit(1)
                        .truncationMode(.middle).help(display.title)
                    Text(display.methodDescription).font(.callout).foregroundStyle(AppPalette.secondary)
                }
                Spacer()
                Button(L("Reset Settings…", "重置设置…")) { confirmingReset = true }
            }.padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: advanced ? 8 : 14) {
                    PreferenceToggle(
                        L("Allow keyboard control for this display", "允许键盘控制此屏幕"), isOn: $draft.keyboardEnabled)
                    PreferenceToggle(L("Allow brightness adjustments", "允许调整亮度"), isOn: $draft.brightness.enabled)
                    if !display.builtIn {
                        PreferenceToggle(
                            L("Use DDC hardware controls", "使用硬件 DDC 控制"), isOn: $draft.ddcEnabled,
                            info: L(
                                "Turn off DDC to stop reading or changing this display’s backlight, volume, contrast, power and input. You can still use Software Dimming and restore output.",
                                "关闭后不再读写此屏的 DDC 背光、音量、对比度、电源和输入源。仍可软件调暗或恢复输出。")
                        )
                        .disabled(!display.key.hasPhysicalIdentity)
                        PreferenceToggle(
                            L("Hide volume overlay", "隐藏音量浮层"), isOn: $draft.hideVolumeOSD,
                            info: L(
                                "Hide the overlay ScreenPilot shows when it handles volume keys. This leaves other system audio devices unchanged.",
                                "屏幕管家接管音量键后由本应用显示浮层。这里可关闭该浮层，不更改系统其他声音设备。")
                        )
                        .disabled(!ddc)
                        PreferenceToggle(
                            L("Avoid gamma changes", "避免修改伽马值"), isOn: $draft.avoidGamma,
                            info: L(
                                "ScreenPilot uses an overlay by default. Turn this off to dim using the display’s color table first. This may conflict with color calibration or eye comfort apps.",
                                "默认采用遮罩。关闭此项后，软件调暗优先缩放这块屏幕的色彩表，可能与调色或护眼工具冲突。")
                        )
                        .disabled(display.appleControl)
                        Divider()
                        DisclosureGroup(L("Advanced Options", "高级选项"), isExpanded: $advanced) {
                            advancedOptions.padding(.top, 14)
                        }.font(.headline)
                    }
                    if !display.key.hasPhysicalIdentity {
                        ActionMessage(
                            text: L(
                                "This display has no stable hardware ID. Settings apply only to this connection.",
                                "当前屏幕没有稳定硬件标识，设置只对本次连接生效。"), warning: true)
                    }
                }
                .font(.body).padding(.horizontal, 20).padding(.vertical, advanced ? 12 : 20)
            }
            Divider()
            VStack(alignment: .leading, spacing: 9) {
                if stale {
                    ActionMessage(
                        text: L(
                            "The display connection changed. Close this window and select the display again.",
                            "屏幕连接已变化，请关闭并重新选择。"), warning: true)
                } else if case .failure(let error) = validation {
                    ActionMessage(text: error.localizedDescription, warning: true)
                }
                HStack {
                    if saving { ProgressView().controlSize(.small) }
                    Spacer()
                    Button(L("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving)
                    Button(L("Apply Settings", "应用设置")) {
                        if (!draft.avoidGamma && display.tuning.avoidGamma)
                            || (draft.extendedDelay && !display.tuning.extendedDelay)
                        {
                            confirmRisk = true
                        } else {
                            save()
                        }
                    }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(
                        stale || saving || display.busy || display.probing || store.scanning || store.connectionBusy
                            || store.hostSwitchBusy || (try? validation.get()) == nil)
                }
            }.padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(
            width: 610,
            height: display.builtIn ? 266 : advanced ? min(704, (NSScreen.main?.visibleFrame.height ?? 800) - 88) : 406
        )
        .background(AppPalette.canvas).tint(AppPalette.accent)
        .alert(L("Reset controls for this display?", "重置这块屏幕的控制设置？"), isPresented: $confirmingReset) {
            Button(L("Reset", "重置")) {
                draft = DisplayTuning()
                inputs = Self.rows(draft)
                customCount = false
            }
            Button(L("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(
                L(
                    "Click Apply Settings to confirm the reset. Display names, shared mappings, presets and other displays stay unchanged.",
                    "重置后点“应用设置”生效。屏幕名称、共享映射、预设和其他屏幕不变。"))
        }
        .alert(L("Apply compatibility settings?", "应用兼容性设置？"), isPresented: $confirmRisk) {
            Button(L("Continue", "继续")) { save() }
            Button(L("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(
                L(
                    "A longer DDC read delay may slow or stall the display. Gamma dimming can conflict with color tools. Use Restore All and reset this display’s settings if needed.",
                    "延长 DDC 读取可能导致设备响应变慢或卡住。伽马调暗可能与其他色彩工具冲突。可恢复全部并重置此屏设置。"))
        }
    }

    private var advancedOptions: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(L("Dimming crossover", "软件与背光交接点"))
                InfoTip(
                    title: L("Dimming Crossover", "交接点"),
                    message: L(
                        "At 0%, only the backlight changes. Below the crossover, the backlight stays at its calibrated minimum and Software Dimming takes over.",
                        "设为 0% 时只调背光。低于交接点时，背光保持在校准下限，继续用软件调暗。"))
                Slider(value: $draft.crossover, in: 0...90)
                    .accessibilityLabel(L("Dimming crossover", "软件与背光交接点"))
                Text("\(Int(draft.crossover))%").monospacedDigit().frame(width: 42, alignment: .trailing)
            }.disabled(!ddc || display.appleControl || !draft.brightness.enabled)
            HStack(spacing: 10) {
                Text(L("Audio device", "音频设备名"))
                TextField(L("Match display name automatically", "自动匹配显示器名称"), text: $draft.audioDeviceName)
                    .textFieldStyle(.roundedBorder).accessibilityLabel(L("Override audio device name", "覆盖音频设备名称"))
                Button(L("Use Current", "获取当前")) { draft.audioDeviceName = audio.name }.disabled(audio.name.isEmpty)
                    .help(audio.name.isEmpty ? L("No audio output detected", "未检测到音频输出") : audio.name)
            }.disabled(!ddc)
            PreferenceToggle(
                L("Allow DDC mute commands", "允许 DDC 静音指令"), isOn: $draft.allowMute,
                info: L(
                    "Used only when the display reports a valid mute state. Otherwise, ScreenPilot sets volume to zero and restores it if the volume range allows.",
                    "仅在读到有效静音状态时使用。否则在量程允许时用音量归零和恢复替代。")
            )
            .disabled(!ddc || !draft.volume.enabled)
            HStack {
                Text(L("DDC reads", "DDC 读取"))
                Spacer()
                Picker(
                    L("DDC read mode", "DDC 读取模式"),
                    selection: Binding(
                        get: { customCount ? -1 : draft.readAttempts },
                        set: {
                            customCount = $0 == -1
                            if $0 >= 0 { draft.readAttempts = $0 }
                            if customCount { draft.readAttempts = max(1, draft.readAttempts) }
                        })
                ) {
                    Text(L("Manual detection", "手动检测")).tag(0)
                    Text(L("Fast · 1 read", "快速 · 1 次")).tag(1)
                    Text(L("Normal · Up to 3 reads", "常规 · 最多 3 次")).tag(3)
                    Text(L("Compatible · Up to 5 reads", "兼容 · 最多 5 次")).tag(5)
                    Text(L("Custom", "自定义")).tag(-1)
                }.labelsHidden().fixedSize()
                if customCount {
                    let count = draft.readAttempts
                    let title = L(count == 1 ? "1 read" : "\(count) reads", "\(count) 次")
                    Stepper(title, value: $draft.readAttempts, in: 1...5)
                        .fixedSize().accessibilityLabel(L("Read attempts", "读取次数")).accessibilityValue(title)
                }
            }.disabled(!ddc)
            PreferenceToggle(L("Wait longer for DDC reads", "延长 DDC 读取等待"), isOn: $draft.extendedDelay).disabled(!ddc)
            Divider()
            HStack {
                Text(L("Calibration", "校准通道")).font(.callout.weight(.medium))
                Spacer()
                Picker(L("Calibration channel", "校准项目"), selection: $calibration) {
                    ForEach(ControlChannel.allCases, id: \.self) { Text($0.label).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            CalibrationControls(
                channel: calibration, reading: display.readings[calibration],
                profile: Binding(get: { draft[calibration] }, set: { draft[calibration] = $0 }),
                fields: Binding(
                    get: { inputs[calibration] ?? CalibrationDraft(draft[calibration]) },
                    set: { inputs[calibration] = $0 })
            )
            .id(calibration).disabled(!ddc || (calibration == .brightness && display.appleControl))
        }.font(.body)
    }

    private func save() {
        guard !stale, let value = try? validated.get() else { return }
        saving = true
        Task {
            await store.applyTuning(value, to: display)
            saving = false
            if !stale && display.tuning == value { dismiss() }
        }
    }
}

private struct CalibrationControls: View {
    let channel: ControlChannel
    let reading: MonitorReading?
    @Binding var profile: ChannelTuning
    @Binding var fields: CalibrationDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                if channel != .brightness {
                    Toggle(
                        L("Allow \(channel.label.lowercased()) adjustments", "允许调节\(channel.label)"),
                        isOn: $profile.enabled)
                }
                Spacer()
                Text(
                    reading.map { L("Readback \($0.raw) / \($0.maximum)", "读回 \($0.raw) / \($0.maximum)") }
                        ?? L("No valid reading yet", "尚无有效读数")
                )
                .font(.caption).foregroundStyle(AppPalette.secondary).monospacedDigit()
            }
            HStack(spacing: 10) {
                Text(L("Minimum", "最小值"))
                TextField(L("Auto", "自动"), text: $fields.low).accessibilityLabel(
                    L("Minimum \(channel.label)", "\(channel.label)最小值")
                ).frame(width: 68)
                Text(L("Maximum", "最大值"))
                TextField(L("Auto", "自动"), text: $fields.high).accessibilityLabel(
                    L("Maximum \(channel.label)", "\(channel.label)最大值")
                ).frame(width: 68)
                Spacer()
                Toggle(L("Invert", "反转"), isOn: $profile.inverted)
            }
            HStack {
                Text(L("Response curve", "调节曲线"))
                Slider(value: $profile.curve, in: ChannelTuning.curveRange)
                    .accessibilityLabel(L("\(channel.label) response curve", "\(channel.label)调节曲线"))
                Text(String(format: "%.2f", profile.curve)).monospacedDigit().frame(width: 38)
                Button(L("Linear", "线性")) { profile.curve = 1 }
            }
            HStack(spacing: 6) {
                Text(L("VCP codes", "VCP 代码"))
                InfoTip(
                    title: L("VCP codes", "VCP 代码"),
                    message: L(
                        "Use hexadecimal codes. Brightness supports 10 and 6B, volume 62, and contrast 12. Leave blank for automatic selection. Brightness codes are tried in order. Only verified codes are used for writes.",
                        "填写十六进制值。亮度支持 10 和 6B，音量 62，对比度 12。留空自动选择，多个亮度代码按顺序尝试，写入只使用已验证的代码。"))
                TextField(String(format: L("Default 0x%02X", "默认 0x%02X"), channel.defaultCode), text: $fields.codes)
                    .accessibilityLabel(L("\(channel.label) VCP codes", "\(channel.label) VCP 代码"))
            }
        }.textFieldStyle(.roundedBorder)
    }
}
