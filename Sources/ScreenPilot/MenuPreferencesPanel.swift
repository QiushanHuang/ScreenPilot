import AppKit
import DisplayCore
import ServiceManagement
import SwiftUI

struct PreferenceToggle: View {
    let title: String
    @Binding var value: Bool
    var info: String? = nil

    init(_ title: String, isOn: Binding<Bool>, info: String? = nil) {
        self.title = title
        _value = isOn
        self.info = info
    }
    var body: some View {
        HStack(spacing: 5) {
            Toggle(isOn: $value) {
                Text(title).fixedSize(horizontal: false, vertical: true)
            }.toggleStyle(.checkbox)
            if let info { InfoTip(title: title, message: info) }
            Spacer(minLength: 0)
        }
    }
}

struct PreferenceChoice<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }
    var body: some View {
        HStack(spacing: 10) {
            Text(title).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            content().labelsHidden().fixedSize().accessibilityLabel(title)
        }
    }
}

struct MenuPreferencesPanel: View {
    @ObservedObject var store: DisplayStore
    var columns = false
    @AppStorage("appearance.showDockIcon") private var dock = true

    var body: some View {
        SettingsColumns(wide: columns) {
            VStack(spacing: 16) {
                PanelSection(L("Menu Bar Access", "菜单入口"), icon: "menubar.rectangle") {
                    PreferenceChoice(L("Menu bar icon", "菜单栏图标")) {
                        Picker(L("Menu bar icon", "菜单栏图标"), selection: $store.controls.presence) {
                            Text(L("Always show", "始终显示")).tag(MenuPresence.always)
                            Text(L("When sliders are available", "有可用滑块时显示")).tag(MenuPresence.available)
                            Text(L("Always hide", "始终隐藏")).tag(MenuPresence.hidden)
                        }
                    }
                    if !dock && store.controls.presence != .always {
                        ActionMessage(
                            text: L(
                                "When the menu bar icon is hidden, ScreenPilot stays in the Dock so you can reopen it and restore your displays.",
                                "菜单栏入口隐藏时，Dock 会保留入口，方便重新打开和恢复屏幕。"))
                    }
                    Divider()
                    PreferenceChoice(L("Settings, Updates & Quit", "设置、更新与退出")) {
                        Picker(L("Menu actions", "菜单操作样式"), selection: $store.controls.style) {
                            Text(L("Text", "文字")).tag(ActionStyle.text)
                            Text(L("Icons", "图标")).tag(ActionStyle.icons)
                            Text(L("Hidden", "隐藏")).tag(ActionStyle.hidden)
                        }.pickerStyle(.menu)
                    }
                    PreferenceChoice(L("Multiple displays", "多块屏幕")) {
                        Picker(L("Multi-display sliders", "多屏滑块"), selection: $store.controls.menuLayout) {
                            Text(L("Each display", "每块屏幕")).tag(MenuLayout.individual)
                            Text(L("Current display", "当前屏幕")).tag(MenuLayout.current)
                            Text(L("Combined", "合并控制")).tag(MenuLayout.merged)
                        }.pickerStyle(.menu)
                    }
                    if store.controls.menuLayout == .merged {
                        ActionMessage(
                            text: L(
                                "Sliders show the average. Drag to set all supported displays to the same value.",
                                "显示当前平均值，拖动时统一设置可控屏幕。"))
                    } else if store.controls.menuLayout == .current {
                        ActionMessage(
                            text: L(
                                "Only the display under the pointer appears when you open the menu.",
                                "打开菜单时，只显示鼠标所在屏幕的可用滑块。"))
                    }
                }
                PanelSection(L("Slider Behavior", "滑块与刻度"), icon: "ruler") {
                    PreferenceToggle(
                        L("Snap to tick marks", "靠近刻度时吸附"), isOn: $store.controls.snap,
                        info: L(
                            "Sliders snap near 0%, 25%, 50%, 75% and 100%. Hold Shift and Option for fine brightness adjustments.",
                            "在 0%、25%、50%、75% 和 100% 附近吸附。按住 Shift 和 Option 调整亮度时可细调。"))
                    PreferenceToggle(L("Show tick marks", "显示刻度"), isOn: $store.controls.showTicks)
                    PreferenceToggle(L("Show percentages", "显示百分比"), isOn: $store.controls.showPercent)
                }
            }
            VStack(spacing: 16) {
                PanelSection(L("Visible Sliders", "显示的滑块"), icon: "slider.horizontal.3") {
                    PreferenceToggle(L("Brightness", "亮度"), isOn: $store.controls.showBrightness)
                    PreferenceToggle(
                        L("Include built-in and Apple displays", "包含内置屏和原生 Apple 显示器"), isOn: $store.controls.showApple
                    )
                    .padding(.leading, 18).disabled(!store.controls.showBrightness)
                    Divider()
                    PreferenceToggle(
                        L("Volume", "音量"), isOn: $store.controls.showVolume,
                        info: L(
                            "Available on external displays with DDC volume control. Click the speaker to mute or restore sound.",
                            "只显示支持 DDC 音量的外屏。点击扬声器图标可请求静音或恢复音量。"))
                    PreferenceToggle(
                        L("Contrast", "对比度"), isOn: $store.controls.showContrast,
                        info: L(
                            "Requires DDC contrast control. Some picture modes lock this setting.",
                            "需要显示器支持 DDC 对比度，部分预设画面模式会锁定这一项。"))
                }
                SliderExample(preferences: store.controls)
            }
        }
    }
}

/// The example uses the production tick positions and snapping policy, but
/// intentionally has no DisplayStore or real display target.
private struct SliderExample: View {
    let preferences: ControlPreferences
    @State private var level = 68.0
    @State private var dragging = false

    var body: some View {
        PanelSection(L("Try the Slider", "试拖滑块"), icon: "hand.draw") {
            HStack(spacing: 8) {
                Image(systemName: "sun.max.fill").foregroundStyle(AppPalette.secondary).accessibilityHidden(true)
                Slider(
                    value: Binding(
                        get: { level },
                        set: {
                            level = preferences.snap && dragging ? SliderSteps.snap($0) : $0
                        }), in: 0...100, onEditingChanged: { dragging = $0 }
                )
                .accessibilityLabel(L("Preview brightness slider", "试拖亮度滑块"))
                .accessibilityValue("\(Int(level.rounded()))%")
                .background {
                    if preferences.showTicks {
                        SliderTicks(floor: 0).fill(AppPalette.secondary.opacity(0.65))
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                if preferences.showPercent {
                    Text("\(Int(level.rounded()))%").monospacedDigit().frame(width: 42, alignment: .trailing)
                }
            }
            Text(
                L(
                    "Try the tick marks, snapping and percentage display without changing screen brightness.",
                    "仅预览刻度、吸附和百分比，不会调节屏幕。")
            )
            .font(.callout).foregroundStyle(AppPalette.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct StartupPreference: View {
    let preview: Bool
    @State private var registered = false
    @State private var pending = false
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PreferenceToggle(L("Open at login", "登录时启动"), isOn: Binding(get: { registered }, set: update))
                .disabled(preview)
            if pending {
                Button(L("Allow in System Settings…", "在系统设置中允许登录项…")) { SMAppService.openSystemSettingsLoginItems() }
            }
            if let issue {
                ActionMessage(text: L("Couldn’t update the login item. \(issue)", "未能更改登录项，\(issue)"), warning: true)
            }
        }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private func refresh() {
        guard !preview else { return }
        let status = SMAppService.mainApp.status
        pending = status == .requiresApproval
        registered = status == .enabled || pending
    }
    private func update(_ enable: Bool) {
        guard !preview else { return }
        issue = nil
        do {
            if enable { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { issue = error.localizedDescription }
        refresh()
    }
}
