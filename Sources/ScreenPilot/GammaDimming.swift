import CoreGraphics
import DisplayCore
import Foundation

/// Per-display, opt-in color-table dimming. Never reset the system's global
/// color configuration or replace a table another app has taken over.
@MainActor final class GammaDimming {
    struct Table {
        var red, green, blue: [Float]
        var usable: Bool {
            red.count >= 2 && red.count <= 4096 && green.count == red.count && blue.count == red.count
                && [red, green, blue].allSatisfy { channel in
                    channel.allSatisfy { $0.isFinite && (0...1).contains($0) } && (channel.last ?? 0) > 0
                }
        }
        func scaled(_ factor: Float) -> Table {
            Table(red: red.map { $0 * factor }, green: green.map { $0 * factor }, blue: blue.map { $0 * factor })
        }
        func matches(_ rhs: Table) -> Bool {
            func close(_ lhs: [Float], _ rhs: [Float]) -> Bool {
                lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { abs($0 - $1) < 0.005 }
            }
            return close(red, rhs.red) && close(green, rhs.green) && close(blue, rhs.blue)
        }
    }
    private struct Saved {
        let base: Table
        let applied: Table
    }
    private var tables: [DeviceKey: Saved] = [:]
    private var conflict = Set<DeviceKey>()
    typealias Read = (DeviceKey) -> Table?
    typealias Write = (DeviceKey, Table) -> Bool
    private let read: Read
    private let write: Write

    init(read: Read? = nil, write: Write? = nil) {
        self.read = read ?? Self.readTable
        self.write = write ?? Self.writeTable
    }

    func dim(_ key: DeviceKey, percent: Double) -> Bool {
        guard (5..<100).contains(percent), !conflict.contains(key),
            let observed = read(key), observed.usable
        else { return false }
        let base: Table
        if let existing = tables[key] {
            guard existing.applied.matches(observed) else {
                tables.removeValue(forKey: key)
                conflict.insert(key)
                return false
            }
            base = existing.base
        } else {
            base = observed
        }
        let next = base.scaled(Float(percent / 100))
        guard write(key, next) else { return false }
        tables[key] = Saved(base: base, applied: next)
        return true
    }

    @discardableResult func restore(_ key: DeviceKey, clearConflict: Bool = true) -> Bool {
        if clearConflict { conflict.remove(key) }
        guard let saved = tables[key] else { return true }
        guard let current = read(key) else { return false }
        if current.matches(saved.applied) && !write(key, saved.base) { return false }
        tables.removeValue(forKey: key)
        return true
    }

    func restoreMissing(keeping keys: Set<DeviceKey>) {
        for key in Array(tables.keys) where !keys.contains(key) {
            restore(key)
            // A display ID may now belong to another device.
            tables.removeValue(forKey: key)
        }
        conflict.formIntersection(keys)
    }
    @discardableResult func restoreAll() -> Set<DeviceKey> {
        for key in Array(tables.keys) { restore(key) }
        conflict.removeAll()
        return Set(tables.keys)
    }

    private typealias InfoFunction = @convention(c) (UInt32) -> Unmanaged<CFDictionary>?
    private static let displayInfo: InfoFunction? = {
        guard let library = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY),
            let symbol = dlsym(library, "CoreDisplay_DisplayCreateInfoDictionary")
        else { return nil }
        return unsafeBitCast(symbol, to: InfoFunction.self)
    }()

    private static func current(_ key: DeviceKey) -> Bool {
        guard key.hasPhysicalIdentity, CGDisplayIsActive(key.id) != 0,
            CGDisplayIsInMirrorSet(key.id) == 0,
            let info = displayInfo?(key.id)?.takeRetainedValue() as? [String: Any],
            let uuid = info["kCGDisplayUUID"] as? String, let path = info["IODisplayLocation"] as? String
        else { return false }
        return uuid == key.uuid && path == key.location
    }

    private static func readTable(_ key: DeviceKey) -> Table? {
        guard current(key) else { return nil }
        let capacity = CGDisplayGammaTableCapacity(key.id)
        guard (2...4096).contains(capacity) else { return nil }
        var red = [Float](repeating: 0, count: Int(capacity))
        var green = red
        var blue = red
        var length: UInt32 = 0
        guard CGGetDisplayTransferByTable(key.id, capacity, &red, &green, &blue, &length) == .success,
            length >= 2, length <= capacity
        else { return nil }
        let n = Int(length)
        return Table(red: Array(red.prefix(n)), green: Array(green.prefix(n)), blue: Array(blue.prefix(n)))
    }
    private static func writeTable(_ key: DeviceKey, _ table: Table) -> Bool {
        guard current(key), table.usable else { return false }
        return CGSetDisplayTransferByTable(key.id, UInt32(table.red.count), table.red, table.green, table.blue)
            == .success
    }
}
