import AppKit
import DisplayCore
import SwiftUI

struct NetworkDiagnosticsPanel: View {
    @ObservedObject var bridge: WindowsBridgeControl
    @State private var running = false
    @State private var result = ""
    @State private var reportReady = false
    @State private var exportIssue: String?
    @State private var check: Task<Void, Never>?
    var body: some View {
        PanelSection(L("Network Diagnostics", "局域网与网络诊断"), icon: "network") {
            PreferenceToggle(L("Pause LAN Link", "暂停局域网联动"), isOn: $bridge.paused)
            Text(
                bridge.paused
                    ? L("Brightness, Blackout and Stop Output remain available while paused.", "暂停后仍可调节亮度、黑屏和停止输出。")
                    : bridge.summary
            ).font(.callout).foregroundStyle(
                .secondary)
            HStack {
                Button(running ? L("Checking…", "检查中…") : L("Check Network & Apple Connection", "检查网络（含 Apple 连接）")) {
                    run()
                }.disabled(running)
                    .help(
                        L(
                            "Check local networking and the HTTPS connection to apple.com without switching displays",
                            "检查本机网络状态和到 apple.com 的 HTTPS 连接，不切换显示器"))
                if running { ProgressView().controlSize(.small) }
                if reportReady { Button(L("Export Results…", "导出结果…")) { export() } }
                Spacer()
            }
            if reportReady {
                if let exportIssue {
                    ActionMessage(text: L("Export failed. \(exportIssue)", "导出失败，\(exportIssue)"), warning: true)
                }
                Text(
                    L(
                        "The report may include local addresses and network interfaces. Review it before sharing.",
                        "报告可能含本机地址和网络接口。分享前请检查内容。")
                )
                .font(.callout).foregroundStyle(AppPalette.secondary)
                DisclosureGroup(L("View Results", "查看诊断结果")) {
                    Text(result).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(
                        maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .onDisappear {
            check?.cancel()
            check = nil
            running = false
        }
    }

    private func run() {
        guard !running else { return }
        running = true
        reportReady = false
        exportIssue = nil
        check = Task {
            var sections = ["ScreenPilot network diagnostics \(Date())"]
            let commands: [(String, String, [String])] = [
                ("Network", "/usr/sbin/scutil", ["--nwi"]),
                ("Default route", "/sbin/route", ["-n", "get", "default"]),
                (
                    "Direct HTTPS", "/usr/bin/curl",
                    [
                        "--noproxy", "*", "-sS", "-I", "--connect-timeout", "4", "--max-time", "7",
                        "https://www.apple.com",
                    ]
                ),
            ]
            // An in-flight command is bounded. Leaving this page prevents
            // starting any remaining probes or publishing obsolete results.
            for (name, path, args) in commands {
                guard !Task.isCancelled else { return }
                let section = await Task.detached(priority: .utility) {
                    do {
                        let response = try ProcessRunner.run(
                            executable: URL(fileURLWithPath: path), arguments: args, timeout: 8)
                        return "\n[\(name)] exit=\(response.code) timeout=\(response.timedOut)\n"
                            + String(decoding: response.output, as: UTF8.self)
                    } catch { return name + ": " + error.localizedDescription }
                }.value
                sections.append(section)
            }
            guard !Task.isCancelled else { return }
            result = sections.joined(separator: "\n")
            reportReady = true
            running = false
            check = nil
        }
    }
    func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ScreenPilot-Mac-network.txt"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try result.write(to: url, atomically: true, encoding: .utf8)
                exportIssue = nil
            } catch { exportIssue = error.localizedDescription }
        }
    }
}
