import DisplayCore
import Foundation

/// A probe may try several ordered candidates. A write must be pinned to the
/// code (or native route) that was actually read for that display.
struct DDCOptions: Encodable, Equatable, Sendable {
    var attempts = 1
    var extendedDelay = false
    var brightnessCodes = [0x10]
    var volumeCodes = [0x62]
    var contrastCodes = [0x12]
    var features = ["brightness", "input", "power"]
    var nativeBrightness: Bool?
    var liveBrightness = false

    // The helper waits between reads. Give larger probes time for their
    // configured retry budget, while retaining a hard deadline on the process.
    var probeTimeout: TimeInterval {
        let count = features.count + (features.contains("brightness") ? max(0, brightnessCodes.count - 1) : 0)
        let perRead = extendedDelay ? 0.19 : 0.13
        let total = Double(count) * (0.08 + perRead * Double(attempts))
        return min(10, max(4, 2 + total))
    }
}

struct BridgeDevice: Decodable {
    let id: UInt32
    let uuid: String
    let location: String
    let name: String
    let builtIn: Int
    let vendor: UInt32?
    let model: UInt32?
    let hdr: Bool?
    var key: DeviceKey { DeviceKey(id: id, uuid: uuid, location: location) }
}
struct FeatureRead: Decodable {
    let ok: Bool
    let current: Int?
    let maximum: Int?
    let error: String?
    let code: Int?
    var percent: Double? {
        guard ok, let current, let maximum else { return nil }
        return ControlPolicy.brightnessPercent(current: current, maximum: maximum)
    }
}
struct BridgeReply: Decodable {
    let ok: Bool
    let error: String?
    let displays: [BridgeDevice]?
    let brightness: FeatureRead?
    let volume: FeatureRead?
    let contrast: FeatureRead?
    let mute: FeatureRead?
    let input: FeatureRead?
    let power: FeatureRead?
    let code: Int?
    let native: Bool?
    let current: Int?
    let maximum: Int?
    let verified: Bool?
    let unchanged: Bool?
    let submitted: Bool?
}
struct HardwareFailure: LocalizedError, Equatable {
    let english, chinese: String
    var message: String { L(english, chinese) }
    var errorDescription: String? { message }
    init(_ english: String, _ chinese: String) {
        self.english = english
        self.chinese = chinese
    }
    init(message: String) { self.init(message, message) }
    init(capturing error: Error) {
        self = error as? HardwareFailure ?? HardwareFailure(message: error.localizedDescription)
    }
    func matches(_ value: String) -> Bool { value == english || value == chinese }
}
final class HardwareClient {
    // Independent display probes may overlap. Enumeration and every write
    // remain barriers, including late work from a cancelled topology.
    private let queue = DispatchQueue(label: "studio.qiushan.screenpilot.hardware",
                                      qos: .userInitiated, attributes: .concurrent)
    private let executable: URL
    init(executable override: URL? = nil) {
        if let override {
            executable = override
            return
        }
        if let resources = Bundle.main.resourceURL,
            FileManager.default.isExecutableFile(atPath: resources.appendingPathComponent("DisplayBridge").path)
        {
            executable = resources.appendingPathComponent("DisplayBridge")
        } else {
            executable = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
                ".build/native/DisplayBridge")
        }
    }
    func call(
        _ command: String, key: DeviceKey? = nil, feature: String? = nil, value: Int? = nil,
        options: DDCOptions? = nil, startPermit: OperationPermit? = nil
    ) async throws -> BridgeReply {
        var arguments = [command]
        if let key { arguments += [String(key.id), key.uuid, key.location] }
        if let feature { arguments.append(feature) }
        if let value { arguments.append(String(value)) }
        if let options {
            guard (1...5).contains(options.attempts) else {
                throw HardwareFailure("Choose 1 to 5 DDC read attempts.", "DDC 读取次数应为 1 至 5 次")
            }
            arguments += ["--ddc-options", String(decoding: try JSONEncoder().encode(options), as: UTF8.self)]
        }
        let timeout = command == "probe" ? options?.probeTimeout ?? 4 : 4
        let args = arguments
        let path = executable
        let permit = OperationPermit()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async(flags: command == "probe" ? [] : .barrier) {
                    do {
                        // Check supersession only here. Once the helper starts,
                        // a submitted write still needs its acknowledgement.
                        guard !permit.isCancelled, startPermit?.isCancelled != true else { throw CancellationError() }
                        let result = try ProcessRunner.run(executable: path, arguments: args, timeout: timeout)
                        guard !permit.isCancelled else { throw CancellationError() }
                        guard !result.timedOut else {
                            throw HardwareFailure(
                                "The display timed out. Check the connection and detect displays again.",
                                "显示器响应超时，请检查连接后重新检测")
                        }
                        let reply: BridgeReply
                        do { reply = try JSONDecoder().decode(BridgeReply.self, from: result.output) } catch {
                            throw HardwareFailure("The display helper returned invalid data.", "控制组件返回无效数据")
                        }
                        guard result.code == 0, reply.ok else {
                            throw reply.error.map(NativeDiagnostics.failure) ?? HardwareFailure("Display command failed.", "显示器操作失败")
                        }
                        continuation.resume(returning: reply)
                    } catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: {
            permit.cancel()
        }
    }
}
