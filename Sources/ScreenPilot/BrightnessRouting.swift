import DisplayCore
import Foundation

/// A successful DDC read proves the register exists. It does not prove that
/// the active image mode uses it. Choose the route again after every probe.
enum BrightnessPreference: String, CaseIterable {
    case automatic, hardware, software

    func resolve(hasHardware: Bool, appleControl: Bool, hdrEnabled: Bool) -> BrightnessMode {
        guard hasHardware else { return .software }
        switch self {
        case .automatic: return (hdrEnabled && !appleControl) ? .software : .hardware
        case .hardware: return .hardware
        case .software: return .software
        }
    }

    static func storage(_ key: DeviceKey) -> String {
        "brightness.preference.v1." + key.uuid + "|" + key.location
    }

    static func load(for key: DeviceKey, from defaults: UserDefaults?) -> Self {
        guard key.hasPhysicalIdentity, let text = defaults?.string(forKey: storage(key)) else { return .automatic }
        return Self(rawValue: text) ?? .automatic
    }

    var title: String {
        switch self {
        case .automatic: "自动"
        case .hardware: "硬件背光"
        case .software: "软件调暗"
        }
    }
}

extension DisplayModel {
    var isExternalHDR: Bool { hdrEnabled && !appleControl }
    var preferredMode: BrightnessMode {
        brightnessPreference.resolve(hasHardware: hardwareAvailable, appleControl: appleControl, hdrEnabled: hdrEnabled)
    }
    var brightnessMethod: String {
        switch mode {
        case .software: return isExternalHDR ? "HDR 软件调暗" : "软件亮度"
        case .hardware: return usesHybrid ? "混合亮度" : "背光亮度"
        }
    }
    var menuMethod: String {
        switch mode {
        case .software: return isExternalHDR ? "HDR · 软件" : "软件"
        case .hardware: return usesHybrid ? "混合" : appleControl ? "原生" : "背光"
        }
    }
    var brightnessHelp: String {
        if isExternalHDR {
            return "这块屏幕已开启 HDR。部分屏幕会返回新的背光数值，但画面亮度不变。自动模式使用软件遮罩，保留 HDR 和硬件背光。"
        }
        return "软件调暗只改变画面，背光功耗不变。如果背光数值改变但画面不变，可以单独为这块屏幕选择软件调暗。"
    }
}

extension DisplayStore {
    func chooseBrightness(_ preference: BrightnessPreference, for display: DisplayModel) {
        guard canAdjust(.brightness, on: display), !display.busy, !hostSwitchBusy,
            preference != .hardware || display.hardwareAvailable
        else { return }
        display.brightnessPreference = preference
        if display.mode != display.preferredMode {
            selectMode(display.preferredMode, for: display)
        }
        if display.key.hasPhysicalIdentity && ControlPolicy.canWrite(display.key, among: liveKeys) {
            let key = BrightnessPreference.storage(display.key)
            defaults?.set(preference.rawValue, forKey: key)
        }
        display.error = nil
    }
}
