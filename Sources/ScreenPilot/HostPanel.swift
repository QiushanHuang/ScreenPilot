import DisplayCore
import SwiftUI

struct HostPanel: View {
    @ObservedObject var store: DisplayStore
    @ObservedObject var navigation: AppNavigation

    var body: some View {
        let shared = store.sharedDisplays
        VStack(alignment: .leading, spacing: 16) {
            PanelSection(L("Shared Displays", "共享显示器"), icon: "display.2") {
                if shared.isEmpty {
                    HStack(spacing: 18) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("Mac on HDMI 1, Windows on HDMI 2", "Mac 接 HDMI 1，Windows 接 HDMI 2")).font(.headline)
                            Text(
                                L(
                                    "Use the display buttons to test switching both ways. Then follow the guide to register the display and build the app with its mapping.",
                                    "先用显示器按键确认可以双向切换，再按指南登记屏幕并构建带映射的应用。")
                            )
                            .font(.callout).foregroundStyle(AppPalette.secondary).fixedSize(
                                horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Link(
                            L("Setup Guide ↗", "配置指南 ↗"),
                            destination: URL(
                                string: "https://github.com/QiushanHuang/ScreenPilot/blob/main/docs/hardware-setup.md")!
                        )
                        .fixedSize().accessibilityLabel(
                            L("Open the shared display setup guide in your browser", "在浏览器中打开共享显示器配置指南"))
                    }
                }
                if shared.count > 1 {
                    ActionMessage(
                        text: L(
                            "Windows supports one shared display. Keep a single mapping to switch back to Mac or use automatic USB switching.",
                            "Windows 端只能指定一块共享屏。请只保留一块共享屏映射，再使用切回 Mac 和 USB 联动。"), warning: true)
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
            Text(L("After switching to Windows", "切到 Windows 后"))
            InfoTip(
                title: L("Host Switching & Layout", "主机切换与布局"),
                message: L(
                    "This setting applies to manual and automatic USB switching. Keeping the Mac connected maintains its display output. Stopping output may rearrange windows. Switching back to Mac reconnects the display first.",
                    "手动和 USB 自动切换共用此设置。保持连接时，Mac 仍向该屏输出。断开可能使窗口重排，切回 Mac 时会先重连。"))
            Spacer()
            let picker = Picker(L("After switching to Windows", "切到 Windows 后"), selection: $mode) {
                Text(L("Stay connected", "保持连接")).tag(HostLayoutMode.keep.rawValue)
                Text(L("Stop Mac output", "断开 Mac 输出")).tag(HostLayoutMode.disconnect.rawValue)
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
                Text("\(display.number) · \(display.title)").lineLimit(1).truncationMode(.middle).help(display.title)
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
            .accessibilityLabel(
                L("Switch \(display.title) to Windows on HDMI 2", "将 \(display.title) 切到 Windows HDMI 2")
            )
            .help(
                disconnect
                    ? L(
                        "Switch to Windows and stop Mac output. macOS may rearrange windows. Keep at least one display active.",
                        "切到 Windows 后断开 Mac 输出，可能重排窗口，至少保留一块屏幕")
                    : L("Switch to Windows and keep Mac output active", "切到 Windows，保持 Mac 输出"))
            Button {
                Task { await store.switchToMac(display) }
            } label: {
                Label("Mac · HDMI 1", systemImage: "laptopcomputer")
            }
            .disabled(!store.canSwitchToMac(display))
            .accessibilityLabel(L("Switch \(display.title) back to Mac on HDMI 1", "将 \(display.title) 切回 Mac HDMI 1"))
            .help(
                !bridge.paired
                    ? L("Pair the Windows app first.", "请先配对 Windows 程序")
                    : bridge.paused
                        ? L("LAN Link paused", "局域网联动已暂停")
                        : L(
                            "Ask Windows to switch back to Mac, restoring output first if needed",
                            "通过 Windows 切回 Mac，必要时会先恢复输出"))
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
        PanelSection(L("USB & Pairing", "USB 与配对"), icon: "cable.connector") {
            HStack {
                VStack(alignment: .leading, spacing: 8) {
                    Label(
                        bridge.paused || bridge.paired
                            ? bridge.summary
                            : L("Pair the Windows app to switch back to Mac.", "切回 Mac 前需配对 Windows 程序"),
                        systemImage: bridge.paused ? "pause.circle" : bridge.paired ? "network" : "link")
                    Label(
                        mapped
                            ? (automation.enabled
                                ? L("Automatic USB switching is on", "USB 自动切换已开启")
                                : L("Automatic USB switching is off", "USB 自动切换已关闭"))
                            : L("USB switching needs exactly one shared display mapping.", "USB 切换需要唯一的共享屏映射"),
                        systemImage: "keyboard"
                    )
                    .foregroundStyle(AppPalette.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(
                    bridge.paired ? L("Set Up USB & Pairing…", "配置 USB 与配对…") : L("Pair Windows…", "配对 Windows…"),
                    action: configure
                )
                .buttonStyle(.borderedProminent).controlSize(.large).fixedSize()
            }
            if bridge.paused { Button(L("Resume LAN Link", "恢复局域网联动")) { bridge.paused = false } }
        }
    }
}
