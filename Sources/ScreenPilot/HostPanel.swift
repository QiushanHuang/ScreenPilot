import DisplayCore
import SwiftUI

struct HostPanel: View {
    @ObservedObject var store: DisplayStore
    @ObservedObject var navigation: AppNavigation

    var body: some View {
        let shared = store.sharedDisplays
        VStack(alignment: .leading, spacing: 16) {
            PanelSection("共享显示器", icon: "display.2") {
                if shared.isEmpty {
                    HStack(spacing: 18) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Mac 接 HDMI 1，Windows 接 HDMI 2").font(.headline)
                            Text("先用显示器按键确认可以双向切换，再按指南登记屏幕并构建带映射的应用。")
                                .font(.callout).foregroundStyle(AppPalette.secondary).fixedSize(
                                    horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Link(
                            "配置指南 ↗",
                            destination: URL(
                                string: "https://github.com/QiushanHuang/ScreenPilot/blob/main/docs/hardware-setup.md")!
                        )
                        .fixedSize().accessibilityLabel("在浏览器中打开共享显示器配置指南")
                    }
                }
                if shared.count > 1 {
                    ActionMessage(text: "Windows 端只能指定一块共享屏。请只保留一块共享屏映射，再使用切回 Mac 和 USB 联动。", warning: true)
                }
                ForEach(shared, id: \.key) { display in
                    HostDisplayRow(store: store, display: display)
                }
                if !shared.isEmpty {
                    Divider()
                    HostModePicker()
                }
            }
            HostConnectionSummary(
                bridge: store.windowsBridge, automation: store.inputAutomation, mapped: shared.count == 1
            ) {
                navigation.settings(.pairing)
            }
        }
    }
}

struct HostModePicker: View {
    var compact = false
    @AppStorage("host.layoutMode") private var mode = HostLayoutMode.keep.rawValue

    var body: some View {
        HStack(spacing: 5) {
            Text("切到 Windows 后")
            InfoTip(title: "主机切换与布局", message: "手动和 USB 自动切换共用此设置。保持连接时，Mac 仍向该屏输出。断开可能使窗口重排，切回 Mac 时会先重连。")
            Spacer()
            let picker = Picker("切到 Windows 后", selection: $mode) {
                Text("保持连接").tag(HostLayoutMode.keep.rawValue)
                Text("断开 Mac 输出").tag(HostLayoutMode.disconnect.rawValue)
            }
            .labelsHidden().fixedSize()
            if compact { picker.pickerStyle(.menu) } else { picker.pickerStyle(.segmented) }
        }
    }
}

private struct HostDisplayRow: View {
    @ObservedObject var store: DisplayStore
    @ObservedObject var display: DisplayModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("\(display.number) · \(display.title)").lineLimit(1).help(display.title)
                Spacer(minLength: 0)
                if display.busy { ProgressView().controlSize(.small) }
                HostButtons(store: store, display: display, bridge: store.windowsBridge)
            }
            .controlSize(.large)
            DisplayFeedback(display: display)
        }
    }
}

struct HostButtons: View {
    @ObservedObject var store: DisplayStore
    @ObservedObject var display: DisplayModel
    @ObservedObject var bridge: WindowsBridgeControl
    @AppStorage("host.layoutMode") private var mode = HostLayoutMode.keep.rawValue

    var body: some View {
        let disconnect = mode == HostLayoutMode.disconnect.rawValue
        HStack(spacing: 10) {
            Button {
                Task { await store.switchToWindows(display, mode: disconnect ? .disconnect : .keep) }
            } label: {
                Label("Windows · HDMI 2", systemImage: "desktopcomputer")
            }
            .disabled(!store.canSwitchToWindows(display, disconnect: disconnect))
            .accessibilityLabel("将 \(display.title) 切到 Windows HDMI 2")
            .help(disconnect ? "切到 Windows 后断开 Mac 输出，可能重排窗口，至少保留一块屏幕" : "切到 Windows，保持 Mac 输出")
            Button {
                Task { await store.switchToMac(display) }
            } label: {
                Label("Mac · HDMI 1", systemImage: "laptopcomputer")
            }
            .disabled(!store.canSwitchToMac(display))
            .accessibilityLabel("将 \(display.title) 切回 Mac HDMI 1")
            .help(!bridge.paired ? "请先配对 Windows 程序" : bridge.paused ? "局域网联动已暂停" : "通过 Windows 切回 Mac，必要时会先恢复输出")
        }
        .fixedSize()
    }
}

private struct HostConnectionSummary: View {
    @ObservedObject var bridge: WindowsBridgeControl
    @ObservedObject var automation: InputAutomation
    let mapped: Bool
    let configure: () -> Void

    var body: some View {
        PanelSection("USB 与配对", icon: "cable.connector") {
            HStack {
                VStack(alignment: .leading, spacing: 8) {
                    Label(
                        bridge.paused || bridge.paired ? bridge.summary : "切回 Mac 前需配对 Windows 程序",
                        systemImage: bridge.paused ? "pause.circle" : bridge.paired ? "network" : "link")
                    Label(
                        mapped ? (automation.enabled ? "USB 自动切换已开启" : "USB 自动切换已关闭") : "USB 切换需要唯一的共享屏映射",
                        systemImage: "keyboard"
                    )
                    .foregroundStyle(AppPalette.secondary)
                }
                Spacer()
                Button(bridge.paired ? "配置 USB 与配对…" : "配对 Windows…", action: configure)
                    .buttonStyle(.borderedProminent).controlSize(.large).fixedSize()
            }
            if bridge.paused { Button("恢复局域网联动") { bridge.paused = false } }
        }
    }
}
