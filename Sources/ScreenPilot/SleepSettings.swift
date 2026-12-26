import DisplayCore
import Foundation

/// Stored separately from output presets and control calibration. Editing
/// these settings never sends a command or starts a recovery timer.
struct SleepSettings: Equatable, Codable {
    static let defaultsKey = "sleep.preferences.v1"
    static let range = 5.0...100.0

    enum Panel: String, CaseIterable, Codable {
        case automatic, software, unchanged
        var title: String {
            switch self {
            case .automatic: L("Automatic", "自动调光")
            case .software: L("Software only", "仅软件调暗")
            case .unchanged: L("Keep current", "保持当前亮度")
            }
        }
    }
    enum External: String, CaseIterable, Codable {
        case stop, blackout, unchanged
        var title: String {
            switch self {
            case .stop: L("Stop output", "停止输出")
            case .blackout: L("Blackout", "软件黑屏")
            case .unchanged: L("Keep on", "保持原状")
            }
        }
        var detail: String {
            switch self {
            case .stop:
                L(
                    "Windows may move. Unidentified displays get a black cover until you restore them.",
                    "窗口可能重排。无法确认身份的外屏只会软件黑屏，直到手动恢复。")
            case .blackout:
                L(
                    "Keeps the layout. The backlight may stay on. Click a cover to show that display.",
                    "保留桌面布局，背光可能仍亮着。点击黑屏可单独恢复画面。")
            case .unchanged:
                L(
                    "Leave all external outputs and their current brightness alone.",
                    "不改变外屏输出和亮度。")
            }
        }
    }
    enum Recovery: String, CaseIterable, Codable {
        case previous, matchBuiltIn, fixed, clearOnly
        var title: String { caption.text }
        var caption: InterfaceMessage {
            switch self {
            case .previous: InterfaceMessage("Previous levels", "恢复各屏原亮度")
            case .matchBuiltIn: InterfaceMessage("Match built-in", "跟随内置屏")
            case .fixed: InterfaceMessage("Set one level", "统一指定亮度")
            case .clearOnly: InterfaceMessage("Picture only", "只恢复画面")
            }
        }
        var detail: String {
            switch self {
            case .previous:
                L(
                    "Restore each display’s brightness from before Sleep Mode. Use the appropriate control for its current connection and HDR mode.",
                    "恢复睡眠前每块屏幕各自的亮度，根据当前连接和 HDR 状态自动选择调光方式。")
            case .matchBuiltIn:
                L(
                    "Use the built-in display’s level from before sleep for every matched display.",
                    "把所有匹配的屏幕调到内置屏进入睡眠前的亮度。")
            case .fixed:
                L(
                    "Use this brightness for all matched displays when leaving Sleep Mode.",
                    "退出睡眠模式时，把匹配的屏幕调至指定亮度。")
            case .clearOnly:
                L(
                    "Reconnect outputs and remove covers. Hardware backlights stay at their current levels, including the dimmed built-in display.",
                    "只重连输出并移除遮罩，保留当前硬件背光。内置屏可能仍然很暗。")
            }
        }
    }

    var panel = Panel.automatic
    var external = External.stop
    var level = InternalOnlyPlan.sleepPercent
    var recovery = Recovery.previous
    var restoredLevel = 75.0

    func normalized() -> Self {
        var value = self
        value.level = Self.clamp(level, fallback: InternalOnlyPlan.sleepPercent)
        value.restoredLevel = Self.clamp(restoredLevel, fallback: 75)
        return value
    }

    private static func clamp(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(range.upperBound, max(range.lowerBound, value))
    }

    static func load(_ defaults: UserDefaults?) -> Self {
        guard let data = defaults?.data(forKey: defaultsKey),
            let saved = try? JSONDecoder().decode(Self.self, from: data)
        else { return Self() }
        return saved.normalized()
    }

    var displayLevel: String { "\(Int(normalized().level.rounded()))%" }
    var menuTitle: String {
        let title = L("Sleep Mode", "睡眠模式")
        return title + " · "
            + (panel == .unchanged ? external.title : L("Built-in \(displayLevel)", "内置屏 \(displayLevel)"))
    }
    var summary: String {
        let level = panel == .unchanged ? L("No dimming", "亮度不变") : L("Built-in \(displayLevel)", "内置屏 \(displayLevel)")
        return level + " · " + external.title
    }
}

/// One session, in memory only. Display numbers and names are never recovery
/// keys. An unverified software display is eligible only until the next scan.
@MainActor final class SleepSession {
    struct Entry {
        let key: DeviceKey
        let original: ObjectIdentifier
        let builtIn: Bool
        let mode: BrightnessMode
        let level: Double
    }

    let entries: [Entry]
    let generation: UUID
    let builtInLevel: Double?
    let changedConnections: Bool
    var recovery: SleepSettings?
    var edited: Set<OutputTarget> = []
    var unconfirmedBacklights: Set<OutputTarget> = []
    var applying = false
    var interrupted = false

    init(store: DisplayStore, changedConnections: Bool) {
        self.generation = store.generation
        self.changedConnections = changedConnections
        let live = store.liveKeys
        entries = store.liveDisplays.compactMap { d in
            guard d.tuning.brightness.enabled, !d.probing, !d.commandBusy, (0...100).contains(d.brightness) else {
                return nil
            }
            if d.key.hasPhysicalIdentity {
                guard ControlPolicy.canWrite(d.key, among: live) else { return nil }
            } else if d.mode != .software {
                return nil
            }
            return Entry(
                key: d.key, original: ObjectIdentifier(d), builtIn: d.builtIn, mode: d.mode, level: d.brightness)
        }
        builtInLevel = entries.first(where: \.builtIn)?.level
    }

    func target(for entry: Entry, in store: DisplayStore) -> DisplayModel? {
        let target = OutputTarget(entry.key)
        guard !edited.contains(target) else { return nil }
        let matching = store.liveDisplays.filter { OutputTarget($0.key) == target && $0.builtIn == entry.builtIn }
        guard matching.count == 1, let d = matching.first else { return nil }
        if entry.key.hasPhysicalIdentity {
            guard ControlPolicy.canWrite(d.key, among: store.liveKeys) else { return nil }
        } else {
            guard generation == store.generation, ObjectIdentifier(d) == entry.original, d.mode == .software else {
                return nil
            }
        }
        return d
    }

    func level(for entry: Entry, using options: SleepSettings) -> Double? {
        switch options.recovery {
        case .previous: entry.level
        case .matchBuiltIn: builtInLevel
        case .fixed: options.restoredLevel
        case .clearOnly: nil
        }
    }
}
