import Foundation

public struct USBInputDevice: Identifiable, Hashable, Sendable {
    public let id: String
    private let nativeLabel: String
    private let englishLabel: String?
    public var label: String { L(englishLabel ?? nativeLabel, nativeLabel) }
    public let keyboard: Bool
    // Ephemeral IORegistry IDs only. Never persist these as the user's selection.
    public var instances: Set<UInt64>

    public init(id: String, label: String, keyboard: Bool, instances: Set<UInt64> = [], englishLabel: String? = nil) {
        self.id = id
        self.nativeLabel = label
        self.englishLabel = englishLabel
        self.keyboard = keyboard
        self.instances = instances
    }
}

public struct USBInputObserver {
    public enum Action { case idle, verify, trigger }
    private var gate = InputArrivalGate()
    private var previous: [String: Set<UInt64>] = [:]
    private var startupUntil: TimeInterval

    public init(time: TimeInterval) { startupUntil = time + 3 }

    public mutating func reset(time: TimeInterval) {
        gate.reset()
        previous.removeAll()
        startupUntil = time + 3
    }

    public mutating func observe(_ devices: [USBInputDevice], keyboardID: String, mouseID: String,
                                 anyPort: Bool, mode: InputTriggerMode, time: TimeInterval) -> Action {
        var keyboards = Set<String>(), mice = Set<String>(), reattached = Set<String>()
        var current: [String: Set<UInt64>] = [:]
        for device in devices {
            let selected = device.keyboard ? keyboardID : mouseID
            guard InputArrivalGate.matches(device.id, selection: selected, anyPort: anyPort) else { continue }
            if device.keyboard { keyboards.insert(device.id) } else { mice.insert(device.id) }
            current[device.id] = device.instances
            // A rapid unplug/replug can fit in a single notification batch. Require
            // complete replacement, not a label change or a second HID collection.
            if let old = previous[device.id], !old.isEmpty, !device.instances.isEmpty,
               !old.contains(0), !device.instances.contains(0), old.isDisjoint(with: device.instances) {
                reattached.insert(device.id)
            }
        }
        previous = current
        if time < startupUntil { gate.reset() }
        if gate.observe(keyboards: keyboards, mice: mice, mode: mode, enabled: true,
                        time: time, reattached: reattached) { return .trigger }
        return gate.needsConfirmation ? .verify : .idle
    }
}
