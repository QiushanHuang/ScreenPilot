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
        PanelSection("Windows 配对", icon: "desktopcomputer") {
            if bridge.paused {
                HStack {
                    ActionMessage(text: "局域网联动已暂停")
                    Spacer()
                    Button("恢复联动") { bridge.paused = false }
                }
            }
            if bridge.paired {
                HStack {
                    Label("\(bridge.host):\(bridge.port)", systemImage: "network")
                        .textSelection(.enabled).font(.body.monospacedDigit())
                    Spacer()
                    Button("测试连接") { Task { await bridge.check() } }.disabled(bridge.paused || bridge.busy)
                    Button(changingPairing ? "取消替换" : "替换配对…") {
                        changingPairing.toggle()
                        code = ""
                    }.disabled(bridge.busy)
                }
            }
            if !bridge.paired || changingPairing {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 5) {
                        Text("在 Windows 托盘打开配对，复制 SP1 配对码。")
                            .font(.callout).foregroundStyle(AppPalette.secondary)
                        InfoTip(title: "Windows 配对", message: "密钥保存在 Mac 钥匙串。配对码包含密钥，请勿分享或发送截图。")
                    }
                    HStack {
                        SecureField("粘贴 SP1 配对码", text: $code).textFieldStyle(.roundedBorder)
                            .accessibilityLabel("Windows 配对码")
                            .onSubmit(submitPairing)
                        Button(bridge.paired ? "确认替换…" : "保存配对", action: submitPairing)
                            .buttonStyle(.borderedProminent).disabled(!canSubmit)
                    }
                }
            }
            HStack {
                if !bridge.paired {
                    Text("还没有 Windows 程序？").foregroundStyle(AppPalette.secondary).font(.callout)
                }
                Button("导出 Windows 工具包…") { exportPackage() }
                if bridge.busy { ProgressView().controlSize(.small) }
            }
            if bridge.paired {
                DisclosureGroup("Windows 地址已变更") {
                    HStack {
                        TextField("新的局域网 IPv4", text: $address)
                        Button("验证并更新") { Task { await bridge.updateAddress(address) } }
                            .disabled(bridge.paused || bridge.busy || address.isEmpty)
                    }
                }
            }
            if !bridge.status.isEmpty {
                Text(bridge.status).font(.callout).foregroundStyle(AppPalette.secondary).textSelection(.enabled)
            }
        }
        .alert("替换 Windows 配对？", isPresented: $confirmingReplacement) {
            Button("替换配对", role: .destructive) { savePairing() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("当前保存的配对密钥将被替换，无法撤销。替换后请测试连接。")
        }
    }
    private var canSubmit: Bool { !bridge.busy && !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private func submitPairing() {
        guard canSubmit else { return }
        if bridge.paired {
            do {
                _ = try BridgePairing(code: code)
                confirmingReplacement = true
            } catch { bridge.status = error.localizedDescription }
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
            bridge.status = "当前构建未包含 Windows 工具包"
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ScreenPilot-WindowsBridge.zip"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                try await Task.detached { try Data(contentsOf: source).write(to: url, options: .atomic) }.value
                bridge.status = "已导出工具包，在 Windows 解压后运行 ScreenPilotBridge.exe 或 Build-and-Run.cmd"
            } catch { bridge.status = "导出失败，" + error.localizedDescription }
        }
    }
}
