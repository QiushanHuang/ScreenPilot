import DisplayCore
import SwiftUI

struct SleepSettingsPanel: View {
    @ObservedObject var store: DisplayStore
    let columns: Bool

    private var options: SleepSettings { store.sleepSettings }
    private func setting<Value>(_ path: WritableKeyPath<SleepSettings, Value>) -> Binding<Value> {
        Binding(
            get: { store.sleepSettings[keyPath: path] },
            set: { value in
                var next = store.sleepSettings
                next[keyPath: path] = value
                store.setSleepSettings(next)
            })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Label(
                    store.sleepActive
                        ? L("Sleep Mode is on", "睡眠模式已开启")
                        : L("Your Mac stays awake in Sleep Mode.", "睡眠模式只调整屏幕，Mac 会继续运行。"),
                    systemImage: store.sleepActive ? "moon.stars.fill" : "moon.stars"
                )
                .font(.callout.weight(.medium)).foregroundStyle(AppPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if store.sleepActive {
                    Button(L("Exit Sleep Mode", "退出睡眠模式")) { store.restoreAll() }
                        .buttonStyle(.borderedProminent).disabled(store.returningFromSleep)
                }
                Button(L("Reset Defaults", "恢复默认设置")) { store.setSleepSettings(SleepSettings()) }
                    .disabled(options == SleepSettings() || store.returningFromSleep)
                    .help(L("Reset sleep preferences only. This won’t change your displays.", "仅重置睡眠与恢复偏好，不会立即调节屏幕。"))
            }
            SettingsColumns(wide: columns) {
                PanelSection(L("When Sleep Mode Starts", "进入睡眠模式"), icon: "moon.stars") {
                    PreferenceChoice(L("Built-in display", "内置屏")) {
                        Picker(L("Built-in display", "内置屏"), selection: setting(\.panel)) {
                            ForEach(SleepSettings.Panel.allCases, id: \.self) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }.pickerStyle(.menu).accessibilityIdentifier("sleep.panel")
                    }
                    if options.panel != .unchanged {
                        LevelSetting(
                            title: L("Sleep brightness", "睡眠亮度"), id: "sleep.level",
                            value: setting(\.level))
                        if options.panel == .software {
                            hint(
                                L(
                                    "A temporary cover dims the picture without changing the backlight.",
                                    "只用遮罩调暗画面，不改变硬件背光。"))
                        }
                    }
                    Divider()
                    PreferenceChoice(L("External displays", "外接屏幕")) {
                        Picker(L("External displays", "外接屏幕"), selection: setting(\.external)) {
                            ForEach(SleepSettings.External.allCases, id: \.self) { action in
                                Text(action.title).tag(action)
                            }
                        }.pickerStyle(.menu).accessibilityIdentifier("sleep.external")
                    }
                    hint(options.external.detail)
                    if store.sleepActive {
                        hint(L("Changes here take effect next time.", "此处设置将在下次进入睡眠模式时生效。"))
                    } else if !store.canUseSleep {
                        ActionMessage(text: unavailable, warning: true)
                    }
                }
                PanelSection(L("When Sleep Mode Ends", "退出睡眠模式"), icon: "sunrise") {
                    PreferenceChoice(L("Brightness", "亮度恢复方式")) {
                        Picker(L("Brightness on restore", "亮度恢复方式"), selection: setting(\.recovery)) {
                            ForEach(SleepSettings.Recovery.allCases, id: \.self) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }.pickerStyle(.menu).accessibilityIdentifier("sleep.recovery")
                    }
                    if options.recovery == .fixed {
                        LevelSetting(
                            title: L("Restore to", "恢复亮度"), id: "sleep.restoreLevel",
                            value: setting(\.restoredLevel))
                    }
                    hint(options.recovery.detail)
                    Divider()
                    Label(L("Restore All", "恢复所有屏幕"), systemImage: "arrow.counterclockwise")
                        .font(.callout.weight(.semibold))
                    hint(
                        L(
                            "Use the sidebar, menu bar or the recovery shortcut. Only displays from this sleep session are matched. Ordinary recovery outside Sleep Mode leaves hardware brightness alone.",
                            "可从侧栏、菜单栏或恢复快捷键退出。只匹配本次睡眠前的屏幕，其他时候恢复画面不会改动硬件背光。"))
                    if store.recoveryShortcutAvailable {
                        Text("⌃ ⌥ ⌘ R").font(.system(.callout, design: .rounded).weight(.semibold))
                            .foregroundStyle(AppPalette.accent)
                            .accessibilityLabel("Control Option Command R")
                    }
                }
                .disabled(store.returningFromSleep)
            }
        }
    }

    private var unavailable: String {
        if !store.liveDisplays.contains(where: \.builtIn) {
            return L("Connect a built-in display to use Sleep Mode.", "睡眠模式需要正在输出的内置屏。")
        }
        if options.panel == .unchanged {
            return L("Select at least one action on an active display.", "请为正在输出的屏幕选择至少一项操作。")
        }
        return L("Check that built-in brightness is enabled and the display is ready.", "请确认内置屏就绪，并在逐屏控制中允许调整其亮度。")
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(AppPalette.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// A drag is local until mouse-up. No preference writes for intermediate values.
private struct LevelSetting: View {
    let title: String
    let id: String
    @Binding var value: Double
    @State private var drag: Double?
    private var percent: String { "\(Int((drag ?? value).rounded()))%" }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text(percent).monospacedDigit().font(.body.weight(.semibold))
                    .foregroundStyle(AppPalette.accent)
                Stepper(title, value: $value, in: SleepSettings.range, step: 1)
                    .labelsHidden().accessibilityValue(percent)
            }
            HStack {
                Image(systemName: "sun.min").accessibilityHidden(true)
                Slider(
                    value: Binding(
                        get: { drag ?? value },
                        set: { next in
                            if drag != nil { drag = next.rounded() } else { value = next.rounded() }
                        }
                    ), in: SleepSettings.range
                ) { editing in
                    if editing {
                        drag = value
                    } else if let level = drag {
                        value = level
                        drag = nil
                    }
                }
                .accessibilityLabel(title).accessibilityValue(percent).accessibilityIdentifier(id)
                Image(systemName: "sun.max.fill").accessibilityHidden(true)
            }.foregroundStyle(AppPalette.secondary)
        }
    }
}
