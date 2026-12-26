import DisplayCore
import Foundation

@MainActor final class ConnectionDriver {
    private(set) var directory: URL?
    private(set) var lease: URL?
    private var guardProcess: Process?
    private(set) var deadline: Date?
    var onGuardExit: (() -> Void)?
    private var logHandle: FileHandle?
    private var preparing = false
    private let queue = DispatchQueue(label: "studio.qiushan.screenpilot.connection", qos: .userInitiated)
    struct Tools {
        let root: URL
        let helper: URL
        let guardExecutable: URL

        static var installed: Tools {
            let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("ScreenPilot/Recovery", isDirectory: true)
            let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            func bundled(_ name: String, fallback: URL) -> URL {
                let url = Bundle.main.resourceURL?.appendingPathComponent(name)
                return url.flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil } ?? fallback
            }
            return Tools(
                root: root,
                helper: bundled(
                    "DisplayConnection", fallback: local.appendingPathComponent(".build/native/ConnectionProbe")),
                guardExecutable: bundled(
                    "ConnectionGuard",
                    fallback: Bundle.main.executableURL!
                        .deletingLastPathComponent().appendingPathComponent("ConnectionGuard")))
        }
    }
    private let tools: Tools?
    init(tools: Tools?) { self.tools = tools }

    private func checkGuard() throws {
        guard let dir = directory, guardProcess?.isRunning == true,
            FileManager.default.fileExists(atPath: dir.appendingPathComponent("ready").path),
            !["restore", "restoring", "result.json"].contains(where: {
                FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path)
            })
        else {
            throw HardwareFailure(
                "The recovery helper is unavailable or already restoring displays. No further outputs were stopped.",
                "恢复程序未就绪或已开始恢复，未继续停止输出")
        }
    }

    private func call(_ args: [String]) async throws -> TopologyReply {
        guard let exe = tools?.helper else { throw HardwareFailure("The display helper is unavailable.", "未加载显示控制组件") }
        return try await withCheckedThrowingContinuation { c in
            queue.async {
                do {
                    let r = try ProcessRunner.run(executable: exe, arguments: args, timeout: 6)
                    let reply = try JSONDecoder().decode(TopologyReply.self, from: r.output)
                    guard !r.timedOut, r.code == 0, reply.ok else {
                        throw reply.error.map(NativeDiagnostics.failure)
                            ?? HardwareFailure("The display connection timed out.", "显示器连接操作超时")
                    }
                    c.resume(returning: reply)
                } catch { c.resume(throwing: error) }
            }
        }
    }
    func prepare() async throws {
        guard let tools else { throw HardwareFailure("The display helper is unavailable.", "未加载显示控制组件") }
        if directory != nil {
            try checkGuard()
            return
        }
        guard !preparing else { throw HardwareFailure("The recovery helper is starting.", "正在准备恢复程序") }
        preparing = true
        defer { preparing = false }
        let dir = tools.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let snapshot = dir.appendingPathComponent("lease.json")
        _ = try await call(["capture", snapshot.path])
        directory = dir
        lease = snapshot
        do { try launchGuard() } catch {
            directory = nil
            lease = nil
            throw error
        }
        for _ in 0..<30 {
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent("ready").path) {
                try checkGuard()
                return
            }
            guard guardProcess?.isRunning == true else { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try requestRestore()
        throw HardwareFailure("The recovery helper did not start. The display remains active.", "独立恢复程序未就绪，未关闭屏幕")
    }
    private func launchGuard() throws {
        guard let dir = directory, let lease, let tools else {
            throw HardwareFailure("The recovery helper or recovery record is missing.", "缺少恢复组件或记录")
        }
        let p = Process()
        p.executableURL = tools.guardExecutable
        p.arguments = [tools.helper.path, lease.path, dir.path, String(ProcessInfo.processInfo.processIdentifier)]
        let log = dir.appendingPathComponent("guard-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600])
        logHandle = try FileHandle(forWritingTo: log)
        p.standardOutput = logHandle
        p.standardError = logHandle
        p.terminationHandler = { [weak self] process in
            Task { @MainActor [weak self] in
                guard let self, self.guardProcess === process else { return }
                self.onGuardExit?()
            }
        }
        try p.run()
        guardProcess = p
    }
    func disable(_ uuid: String) async throws {
        guard let lease else { throw HardwareFailure("No recovery record is available.", "没有恢复记录") }
        try refreshLease()
        try armPreview()
        try checkGuard()
        _ = try await call(["disable", lease.path, uuid])
    }
    private func refreshLease() throws {
        guard let lease else { return }
        guard var object = try JSONSerialization.jsonObject(with: Data(contentsOf: lease)) as? [String: Any] else {
            throw HardwareFailure("Invalid recovery record.", "恢复记录无效")
        }
        if object["originalCreated"] == nil { object["originalCreated"] = object["created"] }
        object["created"] = Date().timeIntervalSince1970
        try JSONSerialization.data(withJSONObject: object).write(to: lease, options: .atomic)
    }
    private func armPreview() throws {
        try checkGuard()
        guard let directory else { throw HardwareFailure("The recovery record is missing.", "缺少恢复记录") }
        let target = Date().addingTimeInterval(15)
        try Data(String(target.timeIntervalSince1970).utf8).write(
            to: directory.appendingPathComponent("deadline"), options: .atomic)
        let keep = directory.appendingPathComponent("keep")
        if FileManager.default.fileExists(atPath: keep.path) { try FileManager.default.removeItem(at: keep) }
        deadline = target
    }
    func enable(_ uuid: String) async throws {
        guard let lease else { throw HardwareFailure("No recovery record is available.", "没有恢复记录") }
        try refreshLease()
        _ = try await call(["enable", lease.path, uuid])
        let result = try await call(["snapshot"])
        guard result.displays?.contains(where: { $0.uuid == uuid && $0.active != 0 }) == true else {
            throw HardwareFailure("The reconnected display has not been detected yet.", "重新连接后尚未检测到此屏幕")
        }
    }
    func snapshot() async throws -> [TopologyEntry] {
        guard let displays = try await call(["snapshot"]).displays else {
            throw HardwareFailure("Could not read the display layout.", "没有显示布局回读")
        }
        return displays
    }
    func setRecovery(_ mode: OutputRecoveryMode) throws {
        if mode.automaticallyRestores { try armPreview() } else { try keepOff() }
    }
    func keepOff() throws {
        try checkGuard()
        guard let directory else { throw HardwareFailure("The recovery record is missing.", "缺少恢复记录") }
        try Data("keep".utf8).write(to: directory.appendingPathComponent("keep"), options: .atomic)
        deadline = nil
    }
    private func requestRestore() throws {
        guard let directory else { return }
        try Data("restore".utf8).write(to: directory.appendingPathComponent("restore"), options: .atomic)
    }
    func retryRestore() throws {
        guard let directory else { return }
        if guardProcess?.isRunning != true {
            let result = directory.appendingPathComponent("result.json")
            if FileManager.default.fileExists(atPath: result.path) {
                try FileManager.default.moveItem(
                    at: result, to: directory.appendingPathComponent("result-\(UUID().uuidString).json"))
            }
            try launchGuard()
        }
        try requestRestore()
    }
    func result() -> (ok: Bool, error: HardwareFailure?)? {
        guard let directory, let data = try? Data(contentsOf: directory.appendingPathComponent("result.json")),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return (object["ok"] as? Bool == true, (object["error"] as? String).map(NativeDiagnostics.failure))
    }
    func finish() {
        directory = nil
        lease = nil
        deadline = nil
        guardProcess = nil
        try? logHandle?.close()
        logHandle = nil
    }
}
