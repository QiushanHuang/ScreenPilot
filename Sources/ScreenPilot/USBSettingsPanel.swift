import DisplayCore
import SwiftUI

struct USBSettingsPanel: View {
    @ObservedObject var automation: InputAutomation
    @ObservedObject var bridge: WindowsBridgeControl
    let mapped: Bool
    let windowVisible: Bool

    private var prerequisite: String? {
        if !bridge.paired { return L("Pair the Windows app first.", "请先配对 Windows 程序") }
        if bridge.paused { return L("Resume LAN Link first.", "联动已暂停，请先恢复局域网联动") }
        if !mapped { return L("Check the shared display mapping in Switch Hosts.", "请先在主机切换页检查共享显示器映射") }
        if !automation.canEnable { return L("Choose shared USB devices that match the trigger.", "请选择与触发条件相符的共享接口") }
        return nil
    }

    var body: some View {
        PanelSection(L("Automatic USB Switching", "USB 自动切换"), icon: "keyboard") {
            HStack(spacing: 6) {
                Text(L("Switch hosts when a keyboard or mouse connects", "跟随键鼠接入切换主机"))
                InfoTip(
                    title: L("Automatic USB Switching", "USB 自动切换"),
                    message: L(
                        "Pair both computers over the LAN and enable automatic switching on both. Connecting to the Mac selects HDMI 1. Connecting to Windows selects HDMI 2. Disconnecting a device or starting the app leaves the input unchanged. The “After switching to Windows” setting also applies.",
                        "两端需完成局域网配对并启用自动切换。接入 Mac 切到 HDMI 1，接入 Windows 切到 HDMI 2。拔出和启动不切屏，自动切换遵循「切到 Windows 后」设置。"))
                Spacer()
                if automation.inventory.scanning { ProgressView().controlSize(.small) }
                Toggle(L("Enable automatic switching", "启用自动切换"), isOn: $automation.enabled)
                    .labelsHidden().toggleStyle(.switch)
                    .disabled(!automation.enabled && (!automation.inventory.watching || prerequisite != nil))
                    .onChange(of: automation.enabled) { automation.configure() }
            }
            if let issue = automation.inventory.issue {
                HStack {
                    ActionMessage(text: issue, warning: true)
                    Spacer()
                    Button(L("Retry", "重试")) { automation.inventory.retry() }
                }
            } else if let problem = bridge.arrivalProblem {
                ActionMessage(text: problem, warning: true)
            } else {
                Text(prerequisite ?? automation.status)
                    .font(.callout).foregroundStyle(AppPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 13) {
                GridRow {
                    Text(L("Trigger", "触发条件"))
                    Picker(L("Trigger", "触发条件"), selection: $automation.modeRaw) {
                        Text(L("Keyboard connects", "键盘接入")).tag("keyboard")
                        Text(L("Mouse connects", "鼠标接入")).tag("mouse")
                        Text(L("Either connects", "任一接入")).tag("either")
                        Text(L("Both connect", "两者都接入")).tag("both")
                    }.labelsHidden().pickerStyle(.menu).onChange(of: automation.modeRaw) { automation.configure() }
                }
                if automation.mode != .mouse {
                    picker(L("Shared keyboard", "共享键盘"), keyboard: true, selection: $automation.keyboardID)
                }
                if automation.mode != .keyboard {
                    picker(L("Shared mouse", "共享鼠标"), keyboard: false, selection: $automation.mouseID)
                }
            }
            HStack(spacing: 4) {
                Toggle(L("Match this receiver model on any USB port", "跟随同型号接收器（任意 USB 接口）"), isOn: $automation.anyPort)
                    .onChange(of: automation.anyPort) { automation.configure() }
                InfoTip(
                    title: L("Device Identification", "设备识别"),
                    message: L(
                        "ScreenPilot reads connection details only. Keystrokes stay private. Ports distinguish receivers with the same name. To identify yours, turn off automatic switching, toggle the USB switch and see which devices appear or disappear.",
                        "只读取连接信息，不读取按键内容。同名接收器按接口位置区分。可先关闭自动切换，操作 USB 切换器，观察哪些接口消失和出现。"))
            }
        }
        .onChange(of: windowVisible, initial: true) { automation.setSettingsVisible(windowVisible) }
        .onDisappear { automation.setSettingsVisible(false) }
    }

    private func picker(_ title: String, keyboard: Bool, selection: Binding<String>) -> some View {
        let portTitle = L("\(title) port", "\(title)接口")
        return GridRow {
            Text(title)
            Picker(portTitle, selection: selection) {
                Text(L("Do not monitor", "不监控")).tag("")
                ForEach(automation.inventory.devices.filter { $0.keyboard == keyboard }) { device in
                    Text(device.label).tag(device.id)
                }
                if !selection.wrappedValue.isEmpty
                    && !automation.inventory.devices.contains(where: { $0.id == selection.wrappedValue })
                {
                    Text(
                        automation.anyPort
                            ? L("Same model · \(selection.wrappedValue)", "同型号 · \(selection.wrappedValue)")
                            : L("Selected port disconnected", "已选接口当前未连接")
                    ).tag(
                        selection.wrappedValue)
                }
            }
            .labelsHidden().accessibilityLabel(portTitle).onChange(of: selection.wrappedValue) {
                automation.configure()
            }
        }
    }
}
