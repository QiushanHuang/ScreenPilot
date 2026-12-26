import Foundation

/// Translate only documented replies at the app boundary. In particular,
/// ConnectionGuard must still see the original "Commit failed: 1001" to retry.
/// Unknown driver and system messages are preserved verbatim.
enum NativeDiagnostics {
    static func message(_ raw: String) -> String { failure(raw).message }

    static func failure(_ raw: String) -> HardwareFailure {
        switch raw {
        // DisplayBridge
        case "显示器不支持该功能":
            return HardwareFailure("This display does not support this control.", raw)
        case "读回值或范围无效":
            return HardwareFailure("The display reported an invalid value or range.", raw)
        case "没有有效 DDC 回执（可能不支持或 DDC/CI 未开启）":
            return HardwareFailure("No valid DDC response. DDC/CI may be unsupported or disabled.", raw)
        case "请先检测并确定唯一的 VCP 代码":
            return HardwareFailure("Detect the display first to identify a single VCP code.", raw)
        case "不支持的控制值":
            return HardwareFailure("Unsupported control value.", raw)
        case "无法验证显示器控制范围，请重新检测":
            return HardwareFailure("Could not verify the control range. Detect the display again.", raw)
        case "DDC 写入失败":
            return HardwareFailure("DDC write failed.", raw)
        case "命令已发送，请观察屏幕确认":
            return HardwareFailure("Command sent. Check the display to confirm.", raw)
        case "命令已发送，但无法读回结果，请重新检测":
            return HardwareFailure("Command sent, but the result could not be read. Detect the display again.", raw)
        case "原生亮度超出范围":
            return HardwareFailure("Native brightness is out of range.", raw)
        case "原生亮度设置失败":
            return HardwareFailure("Could not set native brightness.", raw)
        case "命令已发送，但无法读回亮度":
            return HardwareFailure("Command sent, but brightness could not be read back.", raw)
        case "读取失败":
            return HardwareFailure("Could not read the display.", raw)
        case "内置屏仅支持原生亮度":
            return HardwareFailure("The built-in display supports only native brightness.", raw)
        case "请先确认 Apple 外接屏的亮度控制方式":
            return HardwareFailure("Check the brightness control method for the external Apple display first.", raw)
        case "系统原生亮度接口不可用，请重新检测":
            return HardwareFailure("Native brightness control is unavailable. Detect the display again.", raw)
        case "此型号电源控制曾造成雪花屏，已禁用":
            return HardwareFailure("Power control is disabled because it caused visual static on this model.", raw)
        case "当前连接没有可用 DDC 通道":
            return HardwareFailure("DDC is unavailable over this connection.", raw)
        case "DDC 选项或控制代码无效":
            return HardwareFailure("Invalid DDC options or control code.", raw)
        case "实时调节仅支持设置亮度":
            return HardwareFailure("Only brightness supports live adjustment.", raw)
        case "显示器已改变或标识不唯一，请刷新后重试":
            return HardwareFailure("The display changed or could not be uniquely identified. Refresh and try again.", raw)
        case "Missing command": return HardwareFailure("Missing command.", "缺少控制命令")
        case "Invalid list arguments": return HardwareFailure("Invalid display list arguments.", "显示器列表参数无效")
        case "Missing exact device identity": return HardwareFailure("Missing display identity.", "缺少完整的显示器标识")
        case "Invalid display ID": return HardwareFailure("Invalid display ID.", "显示器 ID 无效")
        case "Unknown command": return HardwareFailure("Unknown command.", "未知的控制命令")
        case "Unknown feature": return HardwareFailure("Unknown display control.", "未知的显示器控制功能")
        case "Invalid probe arguments": return HardwareFailure("Invalid detection arguments.", "检测参数无效")
        case "Invalid value": return HardwareFailure("Invalid control value.", "控制值无效")

        // ConnectionProbe
        case "Expected snapshot / capture / disable / restore":
            return HardwareFailure("Missing display connection command.", "缺少显示器连接命令")
        case "Missing lease file":
            return HardwareFailure("Missing recovery file.", "缺少恢复文件")
        case "Lease exists; use a new file":
            return HardwareFailure("The recovery file already exists. Use a new file.", "恢复文件已存在，请使用新文件")
        case "No boot session identity":
            return HardwareFailure("Could not identify the current boot session.", "无法识别本次系统启动会话")
        case "Cannot save recovery lease":
            return HardwareFailure("Could not save the recovery record.", "无法保存恢复记录")
        case "Missing, stale or different-boot recovery lease":
            return HardwareFailure(
                "The recovery record is missing, expired, or from a previous boot.",
                "恢复记录缺失、已过期或来自上次系统启动")
        case "Invalid display snapshot":
            return HardwareFailure("Invalid display snapshot.", "显示布局快照无效")
        case "No display enable API":
            return HardwareFailure("Display output control is unavailable.", "系统不支持控制显示器输出")
        case "Missing UUID": return HardwareFailure("Missing display UUID.", "缺少显示器 UUID")
        case "Duplicate UUID": return HardwareFailure("Duplicate display UUID.", "显示器 UUID 重复")
        case "Target is missing or mirrored":
            return HardwareFailure("The display is missing or mirrored.", "目标屏幕不存在或处于镜像模式")
        case "Target changed or last active screen":
            return HardwareFailure("The display changed or is the last active screen.", "目标屏幕已更换，或仅剩这块屏幕正在输出")
        case "Target identity changed":
            return HardwareFailure("The display identity changed.", "目标显示器标识已改变")
        case "Cannot lock display transaction":
            return HardwareFailure("Could not lock the display configuration.", "无法锁定显示配置")
        case "Recovery is in progress":
            return HardwareFailure("Display recovery is in progress.", "正在恢复显示器")
        case "Cannot begin display transaction":
            return HardwareFailure("Could not start configuring displays.", "无法开始配置显示器")
        case "Identity changed during restore; refusing another display":
            return HardwareFailure(
                "The display identity changed during recovery. The replacement was left untouched.",
                "恢复时显示器标识已改变，已停止操作以免影响其他屏幕")

        // ConnectionGuard
        case "恢复请求失败或超时":
            return HardwareFailure("The recovery request failed or timed out.", raw)
        case "屏幕已尝试连接，但布局尚未完全恢复":
            return HardwareFailure("Reconnection was attempted, but the layout was not fully restored.", raw)
        default:
            return codedFailure(raw) ?? HardwareFailure(message: raw)
        }
    }

    private static func codedFailure(_ raw: String) -> HardwareFailure? {
        let prefix = "接口未响应（"
        let suffix = "），请检查 DDC/CI 与线缆"
        if raw.hasPrefix(prefix), raw.hasSuffix(suffix) {
            let code = raw.dropFirst(prefix.count).dropLast(suffix.count)
            guard code.hasPrefix("0x"), code.count == 10,
                code.dropFirst(2).allSatisfy({ $0.isASCII && $0.isHexDigit })
            else { return nil }
            return HardwareFailure("The interface did not respond (\(code)). Check DDC/CI and the cable.", raw)
        }
        // The native helper prints a signed CGError with %d. Match the entire
        // field so an unrelated system message with a similar prefix survives.
        func number(after prefix: String) -> String? {
            guard raw.hasPrefix(prefix) else { return nil }
            let text = raw.dropFirst(prefix.count)
            guard let code = Int32(text), String(code) == text else { return nil }
            return String(code)
        }
        if let code = number(after: "Configure failed: ") {
            return HardwareFailure("Could not configure the display (error \(code)).", "配置显示器失败（错误码 \(code)）")
        }
        if let code = number(after: "Commit failed: ") {
            return HardwareFailure("Could not apply the display changes (error \(code)).", "应用显示配置失败（错误码 \(code)）")
        }
        return nil
    }
}
