import Foundation
public enum OutputRecoveryMode:String,Codable,CaseIterable,Sendable {
    case preview,manual
    public var automaticallyRestores:Bool { self == .preview }
}
public struct OutputTarget:Codable,Hashable,Sendable {
    public let uuid:String
    public let location:String
    public init(uuid:String,location:String) { self.uuid=uuid;self.location=location }
    public init(_ key: DeviceKey) { self.init(uuid: key.uuid, location: key.location) }
}
public struct OutputPreset:Codable,Identifiable,Sendable {
    public var id=UUID()
    public var name:String
    public var targets:[OutputTarget]
    public var recovery:OutputRecoveryMode
    public init(name:String,targets:[OutputTarget],recovery:OutputRecoveryMode) { self.name=name;self.targets=targets;self.recovery=recovery }
    /// The editor, menu and executor must agree, including on ports of retained outputs.
    /// An empty plan means all of the (valid) targets are already stopped.
    public func pending(known: [DeviceKey], stopped: Set<String>) throws -> [DeviceKey] {
        let selected = try resolve(among: known)
        guard selected.allSatisfy(\.hasPhysicalIdentity) else {
            throw BridgeFailure("Could not identify the display. Select it again.", "无法确认屏幕身份，请重新选择")
        }
        let remaining = selected.filter { !stopped.contains($0.uuid) }
        guard remaining.count < known.filter({ !stopped.contains($0.uuid) }).count else {
            throw BridgeFailure("Keep at least one display active.", "至少需要保留一块正在输出的屏幕")
        }
        return remaining
    }
    public func resolve(among devices:[DeviceKey]) throws -> [DeviceKey] {
        guard !targets.isEmpty else { throw BridgeFailure("Select at least one display.", "请至少选择一块屏幕") }
        var result:[DeviceKey]=[]
        for target in targets {
            let matches=devices.filter { $0.uuid==target.uuid && $0.location==target.location }
            guard matches.count==1,let device=matches.first,ControlPolicy.canWrite(device,among:devices),!result.contains(device) else {
                throw BridgeFailure(
                    "A display in this preset is disconnected, has changed ports, or cannot be uniquely identified. Select it again.",
                    "预设中的显示器未连接、接口已改变或身份不唯一，请重新选择")
            }
            result.append(device)
        }
        guard result.count<devices.count else { throw BridgeFailure("Keep at least one display active.", "至少需要保留一块正在输出的屏幕") }
        return result
    }
}
public struct BridgePollPolicy {
    public private(set) var delay:Double=2
    public init() {}
    public mutating func failed() { delay=min(30,delay*2) }
    public mutating func succeeded() { delay=2 }
}

/// Only for the live shortcut. Saved presets still require every identity to match.
public struct InternalOnlyPlan {
    public let targets:[OutputTarget]
    public let overlays:[DeviceKey]
    public static let sleepPercent=100.0 / 16
    public init(external:[DeviceKey],live:[DeviceKey]) {
        let safe=external.filter { $0.hasPhysicalIdentity && ControlPolicy.canWrite($0,among:live) }
        targets=safe.map { OutputTarget(uuid:$0.uuid,location:$0.location) }
        overlays=external.filter { !safe.contains($0) }
    }
}
