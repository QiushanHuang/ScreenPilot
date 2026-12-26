import AppKit
import DisplayCore
import Foundation

enum MenuPresence: String, Codable, CaseIterable {
    case always, available, hidden
}

enum MenuLayout: String, Codable, CaseIterable {
    case individual, current, merged
}

enum ActionStyle: String, Codable, CaseIterable {
    case text, icons, hidden
}

enum KeySource: String, Codable, CaseIterable {
    case off, standard, custom, both
    var standard: Bool { self == .standard || self == .both }
    var custom: Bool { self == .custom || self == .both }
}

enum ControlTarget: String, Codable, CaseIterable {
    case pointer, main, window, all, audio
}

struct ControlPreferences: Codable, Equatable {
    static let storageKey = "controls.preferences.v1"
    var presence = MenuPresence.always
    var style = ActionStyle.text
    var menuLayout = MenuLayout.individual
    var showBrightness = true
    var showApple = true
    var showVolume = true
    var showContrast = false
    var snap = false
    var showTicks = true
    var showPercent = true
    var brightnessKeys = KeySource.standard
    var volumeKeys = KeySource.standard
    var alternateKeys = true
    var brightnessTarget = ControlTarget.pointer
    var volumeTarget = ControlTarget.pointer
    var fineBrightness = false
    var fineVolume = false
    var hardwareScale = false
    var syncApple = false
    var shortcuts: [MediaKey: MediaShortcut] = [:]

    static func load(_ defaults: UserDefaults?) -> Self {
        guard let data = defaults?.data(forKey: storageKey),
            var value = try? JSONDecoder().decode(Self.self, from: data)
        else { return Self() }
        if value.brightnessTarget == .audio { value.brightnessTarget = .pointer }
        value.shortcuts = value.shortcuts.filter { $0.value.isValid }
        return value
    }

    var activeShortcuts: [MediaKey: MediaShortcut] {
        shortcuts.filter { ($0.key.isAudio ? volumeKeys : brightnessKeys).custom && $0.value.isValid }
    }

    var needsContrast: Bool {
        showContrast || brightnessKeys.standard || activeShortcuts.keys.contains(where: { $0.channel == .contrast })
    }
    var needsVolume: Bool { showVolume || volumeKeys != .off }
    var needsStandardKeys: Bool { brightnessKeys.standard || volumeKeys.standard }

    func visible(_ channel: ControlChannel, apple: Bool) -> Bool {
        switch channel {
        case .brightness: return showBrightness && (showApple || !apple)
        case .contrast: return showContrast
        case .volume: return showVolume
        }
    }
}

extension MediaKey {
    var isAudio: Bool { self == .volumeUp || self == .volumeDown || self == .mute }
    var channel: ControlChannel {
        switch self {
        case .volumeUp, .volumeDown, .mute: .volume
        case .contrastUp, .contrastDown: .contrast
        case .brightnessUp, .brightnessDown: .brightness
        }
    }
    var increases: Bool { self == .brightnessUp || self == .volumeUp || self == .contrastUp }
    var displayName: String {
        switch self {
        case .brightnessUp: L("Brightness Up", "调高亮度")
        case .brightnessDown: L("Brightness Down", "调低亮度")
        case .contrastUp: L("Contrast Up", "提高对比度")
        case .contrastDown: L("Contrast Down", "降低对比度")
        case .volumeUp: L("Volume Up", "增大音量")
        case .volumeDown: L("Volume Down", "减小音量")
        case .mute: L("Mute or Unmute", "切换静音")
        }
    }
}

extension ControlChannel {
    var label: String {
        switch self {
        case .brightness: L("Brightness", "亮度")
        case .volume: L("Volume", "音量")
        case .contrast: L("Contrast", "对比度")
        }
    }
    var symbol: String {
        switch self {
        case .brightness: "sun.max.fill"
        case .volume: "speaker.wave.2.fill"
        case .contrast: "circle.lefthalf.filled"
        }
    }
}

extension DisplayTuning {
    static func load(for key: String, from defaults: UserDefaults?) -> Self {
        guard let data = defaults?.data(forKey: "display.tuning.v1." + key),
            let tuning = try? JSONDecoder().decode(Self.self, from: data)
        else { return Self() }
        return tuning
    }

    func options(features: [String], native: Bool? = nil) -> DDCOptions {
        DDCOptions(
            attempts: max(1, min(readAttempts, 5)), extendedDelay: extendedDelay,
            brightnessCodes: self[.brightness].resolvedCodes(for: .brightness) ?? [0x10],
            volumeCodes: self[.volume].resolvedCodes(for: .volume) ?? [0x62],
            contrastCodes: self[.contrast].resolvedCodes(for: .contrast) ?? [0x12],
            features: features, nativeBrightness: native)
    }
}

struct MonitorReading: Equatable {
    let raw: Int
    let maximum: Int
    let code: Int
    let percent: Double
}

extension DisplayModel {
    var appleControl: Bool { builtIn || nativeBrightness }
    var defaultName: String { builtIn ? L("Built-in Display", "内置显示屏") : systemName }
    var controlName: String {
        if !alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return alias }
        return duplicateIndex.map { defaultName + " (\($0))" } ?? defaultName
    }
    var usesHybrid: Bool { mode == .hardware && !appleControl && tuning.crossover > 0 }
    var isMuted: Bool { hardwareMute == true || mutedLevel != nil }
    var volumeLabel: String {
        if !tuning.allowMute { return L("Set volume to zero", "音量降至零") }
        return hardwareMute == nil
            ? L("Mute unavailable. Set volume to zero.", "未读到静音指令，使用音量归零") : L("Mute on display", "硬件静音")
    }
    func percentage(_ channel: ControlChannel) -> Double {
        if channel == .brightness { return brightness }
        return pendingValues[channel] ?? readings[channel]?.percent ?? 0
    }
    func available(_ channel: ControlChannel) -> Bool {
        guard !isDisconnected && tuning[channel].enabled else { return false }
        switch channel {
        case .brightness: return !shade.blackedOut
        case .volume, .contrast: return !builtIn && tuning.ddcEnabled && readings[channel] != nil
        }
    }
    func menuChannels(_ options: ControlPreferences) -> [ControlChannel] {
        guard !shade.blackedOut else { return [] }
        return [.brightness, .volume, .contrast].filter {
            options.visible($0, apple: appleControl) && available($0)
        }
    }
}
