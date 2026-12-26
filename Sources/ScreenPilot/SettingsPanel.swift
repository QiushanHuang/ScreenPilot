import DisplayCore
import SwiftUI

struct SettingsTabs: View {
    @Binding var category: SettingsCategory
    var narrow = false
    var body: some View {
        Picker(L("Settings section", "设置分类"), selection: $category) {
            Text(L("General", "通用")).tag(SettingsCategory.general)
            Text(L("Menu Bar", "菜单栏")).tag(SettingsCategory.menu)
            Text(L(narrow ? "Keys" : "Keyboard", "键盘")).tag(SettingsCategory.keyboard)
            Text(L(narrow ? "Displays" : "Per Display", "逐屏控制")).tag(SettingsCategory.displays)
            Text(L("Sleep", "睡眠与恢复")).tag(SettingsCategory.sleep)
            Text(L(narrow ? "USB" : "USB & Pairing", "USB 与配对")).tag(SettingsCategory.pairing)
            Text(L("Diagnostics", "诊断")).tag(SettingsCategory.diagnostics)
        }
        .labelsHidden().pickerStyle(.segmented).controlSize(narrow ? .small : .regular)
        .frame(maxWidth: 769, alignment: .leading)
        .frame(maxWidth: 1220, alignment: .leading).frame(maxWidth: .infinity)
        .accessibilityIdentifier("settings.categories")
    }
}

/// Both layouts have one stable child tree. Changing width keeps a draft,
/// keyboard focus and the current settings section intact.
struct SettingsColumns<Content: View>: View {
    let wide: Bool
    @ViewBuilder var content: Content

    var body: some View {
        let layout =
            wide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        layout { content }
    }
}

struct SettingsPanel: View {
    @ObservedObject var store: DisplayStore
    @ObservedObject var navigation: AppNavigation
    var columns = false
    @AppStorage("appearance.mode") private var appearance = "system"
    @AppStorage("appearance.showDockIcon") private var dockIcon = true
    @State private var confirmingSleep = false
    @State private var sleeping = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch navigation.category {
            case .general:
                SettingsColumns(wide: columns) {
                    VStack(spacing: 16) {
                        PanelSection(L("Language & Appearance", "外观与窗口"), icon: "circle.lefthalf.filled") {
                            PreferenceChoice(L("Language", "语言")) {
                                Picker(
                                    L("Language", "语言"),
                                    selection: Binding(
                                        get: { L10n.preference }, set: { store.setInterfaceLanguage($0) }
                                    )
                                ) {
                                    ForEach(InterfaceLanguage.allCases, id: \.self) { lang in
                                        Text(lang.displayName).tag(lang)
                                    }
                                }.pickerStyle(.menu).accessibilityIdentifier("settings.language")
                            }
                            PreferenceChoice(L("Appearance", "应用外观")) {
                                Picker(L("Appearance", "应用外观"), selection: $appearance) {
                                    Text(L("System", "跟随系统")).tag("system")
                                    Text(L("Light", "浅色")).tag("light")
                                    Text(L("Dark", "深色")).tag("dark")
                                }.pickerStyle(.menu)
                            }
                            Divider()
                            PreferenceToggle(
                                L("Show in Dock", "在 Dock 中显示应用"), isOn: $dockIcon,
                                info: L(
                                    "When hidden, use the menu bar to return. ⌘H hides the window and keeps display controls running.",
                                    "关闭后仍可从菜单栏打开。⌘H 隐藏窗口，屏幕控制继续运行。"))
                        }
                        PanelSection(L("Startup & Sync", "启动与同步"), icon: "arrow.triangle.2.circlepath") {
                            StartupPreference(preview: store.defaults == nil)
                            Divider()
                            PreferenceToggle(
                                L("Sync external brightness with Apple displays", "外屏跟随 Apple 原生亮度变化"),
                                isOn: $store.controls.syncApple,
                                info: L(
                                    "Adjust external displays by the same amount when macOS changes the built-in or Apple display brightness. Starting levels stay independent.",
                                    "内置屏或 Apple 屏通过系统改变亮度时，按变化量调整外屏，保留每块屏幕的亮度差。不会在启动时强行拉齐。"))
                            if store.controls.syncApple && !store.nativeNotificationsAvailable && !store.scanning {
                                ActionMessage(
                                    text: L(
                                        "Native brightness notifications aren’t available. Try merged controls in the menu bar.",
                                        "未检测到可监听的原生亮度变化，可直接使用菜单栏合并控制。"), warning: true)
                            }
                        }
                    }
                    VStack(spacing: 16) {
                        PanelSection(L("Output & Recovery", "输出与恢复"), icon: "display.2") {
                            HStack(spacing: 5) {
                                Text(L("After stopping output", "停止输出后"))
                                InfoTip(
                                    title: L("Recovery", "恢复方式"),
                                    message: L(
                                        "Changes apply to outputs that are already off. Restore them from the sidebar or menu bar. ScreenPilot also requests reconnection on quit.",
                                        "更改也会应用到已停止输出的屏幕。可随时从侧栏或菜单栏恢复，退出时仍会尝试恢复。"))
                                Spacer()
                                RecoveryPicker(
                                    mode: Binding(
                                        get: { store.outputRecovery }, set: { store.updateStoppedRecovery($0) }),
                                    compact: true
                                ).disabled(store.outputBusy)
                            }
                            Divider()
                            HostModePicker(compact: true)
                        }
                        PanelSection(L("macOS Displays", "系统显示器"), icon: "macwindow") {
                            HStack(spacing: 12) {
                                Button(L("Display Settings", "打开系统显示器设置")) {
                                    NSWorkspace.shared.open(
                                        URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")!)
                                }
                                Spacer()
                                Button(L("Sleep All Displays…", "让所有显示器休眠…")) { confirmingSleep = true }.disabled(
                                    sleeping)
                            }
                        }
                    }
                }
                AboutScreenPilot()
            case .menu:
                MenuPreferencesPanel(store: store, columns: columns)
            case .keyboard:
                KeyboardPreferencesPanel(store: store, mediaKeys: store.mediaKeys, audio: store.audio, columns: columns)
            case .displays:
                DisplayTuningPanel(store: store, columns: columns)
            case .sleep:
                SleepSettingsPanel(store: store, columns: columns)
            case .pairing:
                WindowsBridgePanel(bridge: store.windowsBridge)
                USBSettingsPanel(
                    automation: store.inputAutomation, bridge: store.windowsBridge,
                    mapped: store.sharedDisplays.count == 1, windowVisible: navigation.windowVisible)
            case .diagnostics:
                PanelSection(L("Display Diagnostics", "显示器诊断"), icon: "stethoscope") {
                    ForEach(store.displays, id: \.key) { display in
                        DiagnosticRow(store: store, display: display)
                    }
                    Divider()
                    Text(
                        L(
                            "For external hardware controls, enable DDC/CI. Availability depends on the monitor, cable and dock.",
                            "外屏需开启 DDC/CI，控制能力取决于显示器、线缆与扩展坞。")
                    )
                    .font(.callout).foregroundStyle(AppPalette.secondary)
                }
                NetworkDiagnosticsPanel(bridge: store.windowsBridge)
            }
        }
        .alert(L("Put all displays to sleep?", "让所有显示器休眠？"), isPresented: $confirmingSleep) {
            Button(L("Sleep All", "全部休眠")) { sleepDisplays() }
            Button(L("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(
                L(
                    "Your Mac stays awake. Move the mouse or press a key to wake the displays.",
                    "Mac 会继续运行。移动鼠标或按键可以唤醒屏幕。"))
        }
    }

    private func sleepDisplays() {
        sleeping = true
        Task {
            defer { sleeping = false }
            do {
                let result = try await Task.detached {
                    try ProcessRunner.run(
                        executable: URL(fileURLWithPath: "/usr/bin/pmset"), arguments: ["displaysleepnow"])
                }.value
                store.bannerText =
                    result.code == 0 && !result.timedOut
                    ? InterfaceMessage("Asked macOS to put the displays to sleep.", "已请求系统显示器休眠")
                    : InterfaceMessage("Couldn’t put the displays to sleep.", "系统显示器休眠请求失败")
            } catch {
                store.bannerText =
                    InterfaceMessage("Display sleep failed. ", "系统休眠请求失败，") + InterfaceMessage(error: error)
            }
        }
    }
}

private struct AboutScreenPilot: View {
    private let releases = "https://github.com/QiushanHuang/ScreenPilot/releases"
    var body: some View {
        let version =
            Bundle.main.bundleIdentifier == "studio.qiushan.ScreenPilot"
            ? Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String : nil
        HStack(spacing: 10) {
            BrandMark().frame(width: 30, height: 28).accessibilityHidden(true)
            Text("ScreenPilot" + (version.map { " " + $0 } ?? "")).font(.callout.weight(.medium))
            Spacer()
            Link(
                L("Release Notes ↗", "更新说明 ↗"),
                destination: URL(string: releases + (version.map { "/tag/v" + $0 } ?? ""))!
            )
            .accessibilityLabel(L("Read the release notes on GitHub", "在 GitHub 查看版本更新说明"))
            Divider().frame(height: 13)
            Link(
                L("User Guide ↗", "使用指南 ↗"),
                destination: URL(string: "https://github.com/QiushanHuang/ScreenPilot#" + L("english", "chinese"))!
            )
            .accessibilityLabel(L("Open the English user guide on GitHub", "在 GitHub 打开中文使用指南"))
        }
        .foregroundStyle(AppPalette.secondary).padding(.horizontal, 8)
    }
}

private struct DiagnosticRow: View {
    @ObservedObject var store: DisplayStore
    @ObservedObject var display: DisplayModel
    @State private var previewing = false
    @State private var previewResult: Bool?

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                Text(display.probeDetail.isEmpty ? display.note : display.probeDetail)
                if !display.builtIn && display.mode == .software && display.tuning.avoidGamma {
                    Button(
                        previewing
                            ? L("Previewing…", "正在预览调暗…") : L("Preview 80% dimming for 3 seconds", "预览 80% 软件亮度 · 3 秒")
                    ) {
                        previewing = true
                        Task {
                            let confirmed = await store.previewSoftwareDim(on: display)
                            previewResult = confirmed
                            previewing = false
                        }
                    }
                    .disabled(
                        previewing || display.brightness != 100 || store.outputBusy || store.competingController
                            || !display.canAdjust
                    )
                    .help(
                        L(
                            "Available at 100% software brightness. Only this screen dims, then returns after 3 seconds.",
                            "软件亮度为 100% 时可用。仅临时调暗这块屏幕，3 秒后恢复。"))
                    if !previewing {
                        if display.brightness != 100 {
                            Text(L("Set software brightness to 100% to preview.", "软件亮度为 100% 时可预览。"))
                        } else if let previewResult {
                            Text(
                                previewResult
                                    ? L("Preview ended. Overlay removed.", "预览已结束，遮罩已移除。")
                                    : L(
                                        "Preview interrupted. The connection or brightness may have changed.",
                                        "预览未完成，屏幕连接或亮度状态可能已变化。"))
                        }
                    }
                }
                Text(
                    L(
                        "UUID  \(display.key.uuid)\nPort  \(display.key.location)",
                        "UUID  \(display.key.uuid)\n连接位置  \(display.key.location)")
                )
                .font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
            }
            .font(.callout).foregroundStyle(AppPalette.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
        } label: {
            HStack {
                Text("\(display.number) · \(display.title)").lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(display.isDisconnected ? L("Output stopped", "已停止输出") : display.methodDescription)
                    .font(.callout).foregroundStyle(AppPalette.secondary)
            }
        }
    }
}
