import DisplayCore
import Foundation

/// One worker per control. While a transfer is in flight keep only the newest
/// intent. Repeated keyboard events do not spawn another task or helper.
@MainActor final class AdjustmentQueue {
    private struct Key: Hashable {
        let display: DeviceKey
        let channel: ControlChannel
    }
    private final class Entry {
        var latest: (@MainActor () async -> Void)?
        var worker: Task<Void, Never>?
        var pendingStart: OperationPermit?
    }
    private var entries: [Key: Entry] = [:]

    func submit(
        for display: DeviceKey, channel: ControlChannel, immediate: Bool,
        _ operation: @escaping @MainActor () async -> Void
    ) {
        let id = Key(display: display, channel: channel)
        if let existing = entries[id] {
            existing.pendingStart?.cancel()
            existing.pendingStart = nil
            existing.latest = operation
            return
        }
        let entry = Entry()
        entries[id] = entry
        entry.latest = operation
        entry.worker = Task { [weak self, weak entry] in
            guard let entry else { return }
            defer {
                if self?.entries[id] === entry { self?.entries.removeValue(forKey: id) }
            }
            if !immediate {
                do { try await Task.sleep(for: .milliseconds(85)) } catch { return }
            }
            while !Task.isCancelled, let work = entry.latest {
                entry.latest = nil
                await work()
            }
        }
    }

    func contains(_ key: DeviceKey, _ channel: ControlChannel) -> Bool {
        entries[Key(display: key, channel: channel)] != nil
    }
    func hasNext(_ key: DeviceKey, _ channel: ControlChannel) -> Bool {
        entries[Key(display: key, channel: channel)]?.latest != nil
    }
    // A live write may still be queued behind a different display. A newer
    // sample invalidates only the right to start this helper, never its reply.
    func permitStart(_ key: DeviceKey, _ channel: ControlChannel) -> OperationPermit {
        let permit = OperationPermit()
        if let entry = entries[Key(display: key, channel: channel)], entry.latest == nil, !Task.isCancelled {
            entry.pendingStart = permit
        } else {
            permit.cancel()
        }
        return permit
    }
    func wait(_ key: DeviceKey, _ channel: ControlChannel) async {
        await entries[Key(display: key, channel: channel)]?.worker?.value
    }
    func cancel(_ key: DeviceKey, _ channel: ControlChannel) {
        let entry = entries.removeValue(forKey: Key(display: key, channel: channel))
        entry?.latest = nil
        entry?.pendingStart?.cancel()
        entry?.worker?.cancel()
    }
    func cancelAll() {
        for entry in entries.values {
            entry.latest = nil
            entry.pendingStart?.cancel()
            entry.worker?.cancel()
        }
        entries.removeAll(keepingCapacity: true)
    }
}
