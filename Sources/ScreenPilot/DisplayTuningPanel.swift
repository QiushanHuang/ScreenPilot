import AppKit
import DisplayCore
import SwiftUI

struct DisplayTuningPanel: View {
    @ObservedObject var store: DisplayStore
    var columns = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("每块显示器单独保存").font(.callout).foregroundStyle(AppPalette.secondary)
                Spacer()
                Button {
                    store.identify()
                } label: {
                    Label("识别屏幕", systemImage: "number.square")
                }
                .disabled(store.liveDisplays.isEmpty || store.scanning)
            }
            if store.displays.isEmpty {
                ContentUnavailableView("未检测到屏幕", systemImage: "display")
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
            HStack(spacing: 12) {
                Image(systemName: display.builtIn ? "laptopcomputer" : "display")
                    .font(.system(size: 23)).foregroundStyle(AppPalette.accent)
                    .frame(width: 44, height: 44).background(AppPalette.tint, in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(display.number) · \(display.title)").font(.headline).lineLimit(1).help(display.title)
                    Text(display.isDisconnected ? "已停止输出" : display.methodDescription)
                        .font(.callout).foregroundStyle(AppPalette.secondary)
                }
                Spacer(minLength: 0)
                if display.probing { ProgressView().controlSize(.small) }
                Button("检测") { Task { await store.inspectDisplay(display) } }
                    .help("只读查询这块屏幕支持的控制项目").accessibilityLabel("检测 \(display.title)")
                    .disabled(!display.appleControl && !display.tuning.ddcEnabled)
                Button("配置…") { editing = true }
                    .accessibilityLabel("配置 \(display.title)")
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
                                .accessibilityValue(usable ? "可用" : "未启用或未读取")
                        }
                    }
                    Spacer(minLength: 0)
                    Label(display.tuning.keyboardEnabled ? "允许键盘控制" : "键盘控制关闭", systemImage: "keyboard")
                        .font(.callout).foregroundStyle(AppPalette.secondary)
                }
                if display.tuning.brightness.enabled && !display.hardwareAvailable && !display.builtIn
                    && display.tuning.ddcEnabled && !display.probing
                {
                    Text(display.tuning.readAttempts == 0 ? "自动读取已关闭，可点击检测。" : "暂未读到硬件亮度，软件调暗仍可使用。详情见诊断。")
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
        if probing { return "正在检测控制能力…" }
        let type = builtIn ? "内置" : "外接"
        let method: String
        if !tuning.brightness.enabled {
            method = "亮度控制关闭"
        } else if mode == .software {
            method = isExternalHDR ? "HDR · 软件遮罩" : tuning.avoidGamma || appleControl ? "软件遮罩" : "软件伽马，必要时使用遮罩"
        } else if appleControl {
            method = "Apple 原生背光"
        } else {
            method = usesHybrid ? "DDC 与软件混合调光" : "DDC 硬件背光"
        }
        return "\(type)  ·  \(method)"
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
                throw HardwareFailure(message: "\(channel.label)范围需要填写非负整数，留空可自动识别")
            }
            return n
        }
        guard let selected = channel.parseCodes(codes) else {
            let names = channel.allowedCodes.map { String(format: "%02X", $0) }.joined(separator: "、")
            throw HardwareFailure(message: "\(channel.label)只允许 \(names)，多个代码用逗号分隔且不能重复")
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
                throw HardwareFailure(message: "\(channel.label)最小值应低于最大值，且不能超出设备量程")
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
                    Text(display.methodDescription).font(.callout).foregroundStyle(AppPalette.secondary)
                }
                Spacer()
                Button("重置设置…") { confirmingReset = true }
            }.padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: advanced ? 8 : 14) {
                    PreferenceToggle("允许键盘控制此屏幕", isOn: $draft.keyboardEnabled)
                    PreferenceToggle("允许调整亮度", isOn: $draft.brightness.enabled)
                    if !display.builtIn {
                        PreferenceToggle(
                            "使用硬件 DDC 控制", isOn: $draft.ddcEnabled,
                            info: "关闭后不再读写此屏的 DDC 背光、音量、对比度、电源和输入源。仍可软件调暗或恢复输出。"
                        )
                        .disabled(!display.key.hasPhysicalIdentity)
                        PreferenceToggle(
                            "隐藏音量浮层", isOn: $draft.hideVolumeOSD,
                            info: "屏幕管家接管音量键后由本应用显示浮层。这里可关闭该浮层，不更改系统其他声音设备。"
                        )
                        .disabled(!ddc)
                        PreferenceToggle(
                            "避免修改伽马值", isOn: $draft.avoidGamma,
                            info: "默认采用遮罩。关闭此项后，软件调暗优先缩放这块屏幕的色彩表，可能与调色或护眼工具冲突。"
                        )
                        .disabled(display.appleControl)
                        Divider()
                        DisclosureGroup("高级选项", isExpanded: $advanced) {
                            advancedOptions.padding(.top, 14)
                        }.font(.headline)
                    }
                    if !display.key.hasPhysicalIdentity {
                        ActionMessage(text: "当前屏幕没有稳定硬件标识，设置只对本次连接生效。", warning: true)
                    }
                }
                .font(.body).padding(.horizontal, 20).padding(.vertical, advanced ? 12 : 20)
            }
            Divider()
            VStack(alignment: .leading, spacing: 9) {
                if stale {
                    ActionMessage(text: "屏幕连接已变化，请关闭并重新选择。", warning: true)
                } else if case .failure(let error) = validation {
                    ActionMessage(text: error.localizedDescription, warning: true)
                }
                HStack {
                    if saving { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving)
                    Button("应用设置") {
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
        .alert("重置这块屏幕的控制设置？", isPresented: $confirmingReset) {
            Button("重置") {
                draft = DisplayTuning()
                inputs = Self.rows(draft)
                customCount = false
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("重置后点“应用设置”生效。屏幕名称、共享映射、预设和其他屏幕不变。")
        }
        .alert("应用兼容性设置？", isPresented: $confirmRisk) {
            Button("继续") { save() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("延长 DDC 读取可能导致设备响应变慢或卡住。伽马调暗可能与其他色彩工具冲突。可恢复全部并重置此屏设置。")
        }
    }

    private var advancedOptions: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text("软件与背光交接点")
                InfoTip(title: "交接点", message: "设为 0% 时只调背光。低于交接点时，背光保持在校准下限，继续用软件调暗。")
                Slider(value: $draft.crossover, in: 0...90)
                    .accessibilityLabel("软件与背光交接点")
                Text("\(Int(draft.crossover))%").monospacedDigit().frame(width: 42, alignment: .trailing)
            }.disabled(!ddc || display.appleControl || !draft.brightness.enabled)
            HStack(spacing: 10) {
                Text("音频设备名")
                TextField("自动匹配显示器名称", text: $draft.audioDeviceName)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("覆盖音频设备名称")
                Button("获取当前") { draft.audioDeviceName = audio.name }.disabled(audio.name.isEmpty)
                    .help(audio.name.isEmpty ? "未检测到音频输出" : audio.name)
            }.disabled(!ddc)
            PreferenceToggle(
                "允许 DDC 静音指令", isOn: $draft.allowMute,
                info: "仅在读到有效静音状态时使用。否则在量程允许时用音量归零和恢复替代。"
            )
            .disabled(!ddc || !draft.volume.enabled)
            HStack {
                Text("DDC 读取")
                Spacer()
                Picker(
                    "DDC 读取模式",
                    selection: Binding(
                        get: { customCount ? -1 : draft.readAttempts },
                        set: {
                            customCount = $0 == -1
                            if $0 >= 0 { draft.readAttempts = $0 }
                            if customCount { draft.readAttempts = max(1, draft.readAttempts) }
                        })
                ) {
                    Text("手动检测").tag(0)
                    Text("快速 · 1 次").tag(1)
                    Text("常规 · 最多 3 次").tag(3)
                    Text("兼容 · 最多 5 次").tag(5)
                    Text("自定义").tag(-1)
                }.labelsHidden().fixedSize()
                if customCount {
                    Stepper("\(draft.readAttempts) 次", value: $draft.readAttempts, in: 1...5)
                        .fixedSize().accessibilityLabel("读取次数")
                }
            }.disabled(!ddc)
            PreferenceToggle("延长 DDC 读取等待", isOn: $draft.extendedDelay).disabled(!ddc)
            Divider()
            HStack {
                Text("校准通道").font(.callout.weight(.medium))
                Spacer()
                Picker("校准项目", selection: $calibration) {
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
                if channel != .brightness { Toggle("允许调节\(channel.label)", isOn: $profile.enabled) }
                Spacer()
                Text(reading.map { "读回 \($0.raw) / \($0.maximum)" } ?? "尚无有效读数")
                    .font(.caption).foregroundStyle(AppPalette.secondary).monospacedDigit()
            }
            HStack(spacing: 10) {
                Text("最小值")
                TextField("自动", text: $fields.low).accessibilityLabel("\(channel.label)最小值").frame(width: 68)
                Text("最大值")
                TextField("自动", text: $fields.high).accessibilityLabel("\(channel.label)最大值").frame(width: 68)
                Spacer()
                Toggle("反转", isOn: $profile.inverted)
            }
            HStack {
                Text("调节曲线")
                Slider(value: $profile.curve, in: ChannelTuning.curveRange)
                    .accessibilityLabel("\(channel.label)调节曲线")
                Text(String(format: "%.2f", profile.curve)).monospacedDigit().frame(width: 38)
                Button("线性") { profile.curve = 1 }
            }
            HStack(spacing: 6) {
                Text("VCP 代码")
                InfoTip(title: "VCP 代码", message: "填写十六进制值。亮度支持 10 和 6B，音量 62，对比度 12。留空自动选择，多个亮度代码按顺序尝试，写入只使用已验证的代码。")
                TextField(String(format: "默认 0x%02X", channel.defaultCode), text: $fields.codes)
                    .accessibilityLabel("\(channel.label) VCP 代码")
            }
        }.textFieldStyle(.roundedBorder)
    }
}
