import DisplayCore
import SwiftUI

struct USBSettingsPanel: View {
    @ObservedObject var automation: InputAutomation
    @ObservedObject var bridge: WindowsBridgeControl
    let mapped: Bool
    let windowVisible: Bool

    private var prerequisite: String? {
        if !bridge.paired { return "请先配对 Windows 程序" }
        if bridge.paused { return "联动已暂停，请先恢复局域网联动" }
        if !mapped { return "请先在主机切换页检查共享显示器映射" }
        if !automation.canEnable { return "请选择与触发条件相符的共享接口" }
        return nil
    }

    var body: some View {
        PanelSection("USB 自动切换", icon: "keyboard") {
            HStack(spacing: 6) {
                Text("跟随键鼠接入切换主机")
                InfoTip(
                    title: "USB 自动切换",
                    message: "两端需完成局域网配对并启用自动切换。接入 Mac 切到 HDMI 1，接入 Windows 切到 HDMI 2。拔出和启动不切屏，自动切换遵循「切到 Windows 后」设置。")
                Spacer()
                if automation.inventory.scanning { ProgressView().controlSize(.small) }
                Toggle("启用自动切换", isOn: $automation.enabled)
                    .labelsHidden().toggleStyle(.switch)
                    .disabled(!automation.enabled && (!automation.inventory.watching || prerequisite != nil))
                    .onChange(of: automation.enabled) { automation.configure() }
            }
            if let issue = automation.inventory.issue {
                HStack {
                    ActionMessage(text: issue, warning: true)
                    Spacer()
                    Button("重试") { automation.inventory.retry() }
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
                    Text("触发条件")
                    Picker("触发条件", selection: $automation.modeRaw) {
                        Text("键盘接入").tag("keyboard")
                        Text("鼠标接入").tag("mouse")
                        Text("任一接入").tag("either")
                        Text("两者都接入").tag("both")
                    }.labelsHidden().pickerStyle(.menu).onChange(of: automation.modeRaw) { automation.configure() }
                }
                if automation.mode != .mouse {
                    picker("共享键盘", keyboard: true, selection: $automation.keyboardID)
                }
                if automation.mode != .keyboard {
                    picker("共享鼠标", keyboard: false, selection: $automation.mouseID)
                }
            }
            HStack(spacing: 4) {
                Toggle("跟随同型号接收器（任意 USB 接口）", isOn: $automation.anyPort)
                    .onChange(of: automation.anyPort) { automation.configure() }
                InfoTip(title: "设备识别", message: "只读取连接信息，不读取按键内容。同名接收器按接口位置区分。可先关闭自动切换，操作 USB 切换器，观察哪些接口消失和出现。")
            }
        }
        .onChange(of: windowVisible, initial: true) { automation.setSettingsVisible(windowVisible) }
        .onDisappear { automation.setSettingsVisible(false) }
    }

    private func picker(_ title: String, keyboard: Bool, selection: Binding<String>) -> some View {
        GridRow {
            Text(title)
            Picker(title + "接口", selection: selection) {
                Text("不监控").tag("")
                ForEach(automation.inventory.devices.filter { $0.keyboard == keyboard }) { device in
                    Text(device.label).tag(device.id)
                }
                if !selection.wrappedValue.isEmpty
                    && !automation.inventory.devices.contains(where: { $0.id == selection.wrappedValue })
                {
                    Text(automation.anyPort ? "同型号 · " + selection.wrappedValue : "已选接口当前未连接").tag(
                        selection.wrappedValue)
                }
            }
            .labelsHidden().accessibilityLabel(title + "接口").onChange(of: selection.wrappedValue) {
                automation.configure()
            }
        }
    }
}
