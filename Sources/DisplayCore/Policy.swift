import Foundation
public struct DeviceKey: Codable, Hashable, Sendable {
    public var id: UInt32
    public var uuid: String
    public var location: String
    public init(id: UInt32, uuid: String, location: String) { self.id = id; self.uuid = uuid; self.location = location }
    public var hasPhysicalIdentity: Bool {
        UUID(uuidString: uuid) != nil && uuid != "00000000-0000-0000-0000-000000000000" && !location.isEmpty
    }
}
public enum ControlPolicy {
    public static func canWrite(_ target: DeviceKey, among devices: [DeviceKey]) -> Bool {
        guard !target.uuid.isEmpty, !target.location.isEmpty else { return false }
        // Any device sharing even one field must be the unique exact match.
        // This also rejects a replacement at the same port or display ID.
        var found = false
        for device in devices {
            let id = device.id == target.id
            let uuid = device.uuid == target.uuid
            let location = device.location == target.location
            guard id || uuid || location else { continue }
            guard !found, id && uuid && location else { return false }
            found = true
        }
        return found
    }
    public static func rawBrightness(percent: Double, maximum: Int) -> Int? {
        guard percent.isFinite, maximum > 0, maximum <= 65535 else { return nil }
        return Int((min(100, max(0, percent)) * Double(maximum) / 100).rounded())
    }
    public static func brightnessPercent(current: Int, maximum: Int) -> Double? {
        guard maximum > 0, maximum <= 65535, current >= 0, current <= maximum else { return nil }
        return Double(current) / Double(maximum) * 100
    }
}
