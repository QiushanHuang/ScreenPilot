import AppKit
import DisplayCore
import SwiftUI

struct WindowsBridgePanel: View {
    @ObservedObject var bridge: WindowsBridgeControl
    @State private var address = ""
    @State private var code = ""
    @State private var confirmingReplacement = false
    @State private var changingPairing = false
    var body: some View {
        PanelSection(L("Windows Pairing", "Windows 配对"), icon: "desktopcomputer") {
            if bridge.paused {
                HStack {
                    ActionMessage(text: L("LAN Link paused", "局域网联动已暂停"))
                    Spacer()
                    Button(L("Resume LAN Link", "恢复联动")) { bridge.paused = false }
                }
            }
            if bridge.paired {
                HStack {
                    let endpoint = "\(bridge.host):\(bridge.port)"
                    Label(endpoint, systemImage: "network")
                        .textSelection(.enabled).font(.body.monospacedDigit())
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer()
                    Button(L("Test Connection", "测试连接")) { Task { await bridge.check() } }.disabled(
                        bridge.paused || bridge.busy)
                    Button(changingPairing ? L("Cancel Replacement", "取消替换") : L("Replace Pairing…", "替换配对…")) {
                        changingPairing.toggle()
                        code = ""
                    }.disabled(bridge.busy)
                }
            }
            if !bridge.paired || changingPairing {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 5) {
                        Text(
                            L(
                                "In the Windows system tray, open “Pairing and settings” and select “Copy pairing code”.",
                                "在 Windows 托盘打开「配对与设置」，点击「复制网络配对码」。")
                        )
                        .font(.callout).foregroundStyle(AppPalette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        InfoTip(
                            title: L("Windows Pairing", "Windows 配对"),
                            message: L(
                                "The key is stored in your Mac keychain. The code contains this key. Keep it private and avoid sharing screenshots.",
                                "密钥保存在 Mac 钥匙串。配对码包含密钥，请勿分享或发送截图。"))
                    }
                    HStack {
                        SecureField(L("Paste SP1 pairing code", "粘贴 SP1 配对码"), text: $code).textFieldStyle(
                            .roundedBorder
                        )
                        .accessibilityLabel(L("Windows pairing code", "Windows 配对码"))
                        .onSubmit(submitPairing)
                        Button(
                            bridge.paired ? L("Confirm Replacement…", "确认替换…") : L("Save Pairing", "保存配对"),
                            action: submitPairing
                        )
                        .buttonStyle(.borderedProminent).disabled(!canSubmit)
                    }
                }
            }
            HStack {
                if !bridge.paired {
                    Text(L("Need the Windows app?", "还没有 Windows 程序？")).foregroundStyle(AppPalette.secondary).font(
                        .callout)
                }
                Button(L("Export Windows Toolkit…", "导出 Windows 工具包…")) { exportPackage() }
                if bridge.busy { ProgressView().controlSize(.small) }
            }
            if bridge.paired {
                DisclosureGroup(L("Windows Address Changed", "Windows 地址已变更")) {
                    HStack {
                        TextField(L("New local IPv4 address", "新的局域网 IPv4"), text: $address)
                        Button(L("Verify & Update", "验证并更新")) { Task { await bridge.updateAddress(address) } }
                            .disabled(bridge.paused || bridge.busy || address.isEmpty)
                    }
                }
            }
            if !bridge.status.isEmpty {
                Text(bridge.status).font(.callout).foregroundStyle(AppPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .alert(L("Replace Windows pairing?", "替换 Windows 配对？"), isPresented: $confirmingReplacement) {
            Button(L("Replace Pairing", "替换配对"), role: .destructive) { savePairing() }
            Button(L("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(
                L(
                    "This permanently replaces the saved pairing key. Test the connection afterward.",
                    "当前保存的配对密钥将被替换，无法撤销。替换后请测试连接。"))
        }
    }
    private var canSubmit: Bool { !bridge.busy && !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private func submitPairing() {
        guard canSubmit else { return }
        if bridge.paired {
            do {
                _ = try BridgePairing(code: code)
                confirmingReplacement = true
            } catch { bridge.statusText = InterfaceMessage(error: error) }
        } else {
            savePairing()
        }
    }
    private func savePairing() {
        if bridge.save(code: code) {
            code = ""
            changingPairing = false
        }
    }
    private func exportPackage() {
        guard let source = Bundle.main.resourceURL?.appendingPathComponent("WindowsBridge.zip"),
            FileManager.default.fileExists(atPath: source.path)
        else {
            bridge.statusText = InterfaceMessage("This build does not include the Windows toolkit.", "当前构建未包含 Windows 工具包")
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ScreenPilot-WindowsBridge.zip"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                try await Task.detached { try Data(contentsOf: source).write(to: url, options: .atomic) }.value
                bridge.statusText = InterfaceMessage(
                    "Toolkit exported. Unzip it on Windows and run ScreenPilotBridge.exe or Build-and-Run.cmd.",
                    "已导出工具包，在 Windows 解压后运行 ScreenPilotBridge.exe 或 Build-and-Run.cmd")
            } catch {
                bridge.statusText = InterfaceMessage("Export failed. \(error.localizedDescription)", "导出失败，\(error.localizedDescription)")
            }
        }
    }
}
