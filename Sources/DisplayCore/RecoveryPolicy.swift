import Foundation
public enum RecoveryPolicy {
    /// A failed layout transaction may have already reconnected every output.
    /// Accept the current layout only after two identical, complete snapshots.
    public static func outputsRecovered(saved:[TopologyEntry],first:[TopologyEntry],second:[TopologyEntry]) -> Bool {
        let required=saved.filter { $0.active != 0 }.map(\.uuid)
        guard !required.isEmpty,Set(required).count==required.count,
              required.allSatisfy({ UUID(uuidString:$0) != nil && $0 != "00000000-0000-0000-0000-000000000000" }) else { return false }
        let ordered=second.sorted { $0.uuid<$1.uuid }
        guard first.sorted(by:{ $0.uuid<$1.uuid })==ordered else { return false }
        return required.allSatisfy { uuid in
            let matches=ordered.filter { $0.uuid==uuid }
            guard matches.count==1,let item=matches.first else { return false }
            return item.active != 0 && item.width>0 && item.height>0 && item.mode != 0
        }
    }
    public static func shouldRestore(parentAlive: Bool, requested: Bool, kept: Bool, now: TimeInterval, deadline: TimeInterval) -> Bool { !parentAlive || requested || (!kept && now >= deadline) }
}
public struct TopologyEntry: Codable, Equatable, Sendable {
    public let id: UInt32
    public let uuid: String
    public let active: Int
    public let main: Int
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public let rotation: Double
    public let mode: UInt32
    public let mirrors: UInt32
}
public struct TopologyLease: Decodable { public let displays: [TopologyEntry] }
public struct TopologyReply: Decodable { public let ok: Bool; public let error: String?; public let displays: [TopologyEntry]? }
