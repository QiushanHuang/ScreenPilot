import Combine
import DisplayCore

/// A snapshot of the last detection, independent of the interface language.
/// Store only the values shown in diagnostics, not the full helper response.
struct ProbeDiagnostics: Equatable {
    enum Note: Equatable {
        case detecting, noIdentity, ddcDisabled, manualOnly
        case nativeRead, ddcRead, nativeVerified, ddcVerified
        case software, unverified, softwareAvailable
        case literal(String)
    }

    enum Row: Equatable {
        case note, linkIssue, hdr
        case reading(ControlChannel, Int, Int)
        case invalidReading(ControlChannel, String?)
        case input(Int?), inputFailure(String?)
        case power, powerFailure(String?)
        case failure(HardwareFailure, manual: Bool)
    }

    var note: Note = .detecting
    var rows: [Row] = []

    static func failed(_ error: Error, manual: Bool = false) -> Self {
        Self(note: .softwareAvailable, rows: [.failure(HardwareFailure(capturing: error), manual: manual)])
    }
}

extension DisplayModel {
    var note: String {
        get {
            switch probeDiagnostics.note {
            case .detecting: return L("Checking display controls…", "正在检测控制能力…")
            case .noIdentity: return L("Software dimming · Display identity unavailable", "软件调暗 · 硬件标识不可用")
            case .ddcDisabled: return L("DDC disabled", "已停用 DDC")
            case .manualOnly: return L("Automatic detection is off. Detect the display manually.", "未自动读取，请按需检测")
            case .nativeRead: return L("Native backlight · Read", "原生背光 · 已读取")
            case .ddcRead: return L("DDC backlight · Read", "DDC 背光 · 已读取")
            case .nativeVerified: return L("Native backlight · Verified", "原生背光 · 已验证")
            case .ddcVerified: return L("DDC backlight · Verified", "DDC 背光 · 已验证")
            case .software: return brightnessMethod
            case .unverified: return L("Software dimming · Hardware brightness unverified", "软件调暗 · 硬件亮度未验证")
            case .softwareAvailable: return L("Software dimming available", "软件调暗可用")
            case .literal(let text): return text
            }
        }
        set { probeDiagnostics.note = .literal(newValue) }
    }

    var probeDetail: String {
        get { probeDiagnostics.rows.map(renderProbeRow).joined(separator: "\n") }
        set {
            probeDiagnostics.rows = newValue.isEmpty ? [] : [.failure(HardwareFailure(message: newValue), manual: false)]
        }
    }

    /// Do not overwrite a later command error when the language changes.
    func refreshProbeLanguage() {
        if case .failure(let failure, manual: true)? = probeDiagnostics.rows.first,
            let error, failure.matches(error), error != failure.message
        {
            self.error = failure.message
        } else {
            objectWillChange.send()
        }
    }

    private func renderProbeRow(_ row: ProbeDiagnostics.Row) -> String {
        switch row {
        case .note: return note
        case .linkIssue:
            return L(
                "macOS detected this display, but the connection blocked control requests. If DDC/CI is on, try a direct DisplayPort connection.",
                "系统已识别这块屏幕，但此连接未能传递控制请求。若 DDC/CI 已开启，可尝试直连 DisplayPort。")
        case .hdr: return L("HDR on  ·  Using \(brightnessMethod)", "HDR 已开启  ·  当前使用\(brightnessMethod)")
        case .reading(let channel, let value, let maximum):
            return "\(channel.label)  \(value) / \(maximum)"
        case .invalidReading(let channel, let raw):
            let reason = raw.map(NativeDiagnostics.message) ?? L("Readback or range check failed.", "未通过读回或范围检查")
            return "\(channel.label)  \(reason)"
        case .input(let value):
            return L("Input  ", "输入  ") + inputName(value)
        case .inputFailure(let raw):
            return L("Input  ", "输入  ") + (raw.map(NativeDiagnostics.message) ?? L("Not available", "不适用"))
        case .power:
            return L("Power  Readback succeeded. Check the display to confirm.", "电源  读回正常，实际结果需观察")
        case .powerFailure(let raw):
            return L("Power  ", "电源  ") + (raw.map(NativeDiagnostics.message) ?? L("Not available", "不适用"))
        case .failure(let failure, _):
            return failure.message
        }
    }
}
