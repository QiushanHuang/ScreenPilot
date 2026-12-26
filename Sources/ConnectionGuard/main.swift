import Foundation
import Darwin
import DisplayCore

// This process outlives the UI and restores on preview timeout, an explicit
// request, or loss of its parent. It has no DDC or network control path.
let args=CommandLine.arguments
if args.count != 5 { fputs("Expected helper lease controlDirectory parentPID\n",stderr); exit(2) }
let helper=URL(fileURLWithPath:args[1]), leaseURL=URL(fileURLWithPath:args[2]), control=URL(fileURLWithPath:args[3])
guard let parent=Int32(args[4]), parent>1, let original=try? Data(contentsOf:leaseURL),
      let lease=try? JSONDecoder().decode(TopologyLease.self,from:original) else { exit(2) }
let initialDeadline=Date().timeIntervalSince1970+15
let ready=control.appendingPathComponent("ready"), keep=control.appendingPathComponent("keep"), restore=control.appendingPathComponent("restore")
let resultURL=control.appendingPathComponent("result.json")
func refreshLeaseTimestamp() throws {
    var object=try JSONSerialization.jsonObject(with:Data(contentsOf:leaseURL)) as! [String:Any]
    if object["originalCreated"]==nil { object["originalCreated"]=object["created"] }
    // The same guard created for this lease renews it; native code separately
    // verifies boot identity and refuses a different live display UUID.
    object["created"]=Date().timeIntervalSince1970
    try JSONSerialization.data(withJSONObject:object,options:.sortedKeys).write(to:leaseURL,options:.atomic)
    try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:leaseURL.path)
}
func call(_ command: String) throws -> TopologyReply {
    let arguments=command=="snapshot" ? [command] : [command,leaseURL.path]
    let r=try ProcessRunner.run(executable:helper,arguments:arguments,timeout:6)
    let reply=try JSONDecoder().decode(TopologyReply.self,from:r.output)
    if r.timedOut || r.code != 0 || !reply.ok { throw NSError(domain:"ConnectionGuard",code:1,userInfo:[NSLocalizedDescriptionKey:reply.error ?? "恢复请求失败或超时"]) }
    return reply
}
func same(_ list:[TopologyEntry]?) -> Bool {
    guard let list else { return false }
    return list.sorted { $0.uuid<$1.uuid } == lease.displays.sorted { $0.uuid<$1.uuid }
}
func waitForRestore() throws {
    // A process exit is final even when the PID is still present as a zombie.
    // Directory events are only hints. Always read the current lease state.
    let registered = DispatchGroup()
    let ownerExited = DispatchSemaphore(value: 0)
    let changed = DispatchSemaphore(value: 0)
    let queue = DispatchQueue(label: "studio.qiushan.screenpilot.guard", qos: .userInitiated)
    let owner = DispatchSource.makeProcessSource(identifier: parent, eventMask: .exit, queue: queue)
    registered.enter()
    owner.setRegistrationHandler { registered.leave() }
    owner.setEventHandler {
        ownerExited.signal()
        changed.signal()
    }
    owner.activate()
    defer { owner.cancel() }
    let fd = open(control.path, O_EVTONLY | O_CLOEXEC)
    var files: DispatchSourceFileSystemObject?
    if fd >= 0 {
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: queue)
        registered.enter()
        source.setRegistrationHandler { registered.leave() }
        source.setEventHandler { changed.signal() }
        source.setCancelHandler { close(fd) }
        source.activate()
        files = source
    }
    defer { files?.cancel() }
    let watching = registered.wait(timeout: .now() + 0.3) == .success && files != nil
    try Data("armed".utf8).write(to: ready, options: .atomic)
    let deadlineURL = control.appendingPathComponent("deadline")
    func readDeadline() -> TimeInterval {
        guard let raw = try? String(contentsOf: deadlineURL, encoding: .utf8),
              let deadline = Double(raw), deadline.isFinite else { return initialDeadline }
        return deadline
    }

    while true {
        if ownerExited.wait(timeout: .now()) == .success { return }
        let alive = kill(parent, 0) == 0 || errno == EPERM
        let requested = FileManager.default.fileExists(atPath: restore.path)
        // armPreview writes the next deadline BEFORE removing keep. Test the
        // marker first or we could pair an expired date with a newly cleared hold.
        let held = FileManager.default.fileExists(atPath: keep.path)
        let deadline = held ? initialDeadline : readDeadline()
        let now = Date().timeIntervalSince1970
        if RecoveryPolicy.shouldRestore(parentAlive: alive, requested: requested, kept: held,
                                        now: now, deadline: deadline) {
            if !alive || requested { return }
            // Confirmation matters when a user extends a preview at the boundary.
            if FileManager.default.fileExists(atPath: keep.path) || readDeadline() != deadline { continue }
            return
        }

        let check: TimeInterval = watching ? 5 : 0.5
        let delay = held ? check : min(check, max(0, deadline - now))
        _ = changed.wait(wallTimeout: .now() + delay)
    }
}
try waitForRestore()
try Data("restoring".utf8).write(to:control.appendingPathComponent("restoring"),options:.atomic)
var result:[String:Any]
do {
    try refreshLeaseTimestamp()
    // Reconnection and layout restoration must be separate transactions.
    var current=try call("snapshot")
    for attempt in 0..<4 {
        if same(current.displays) { break }
        do { _=try call("restore") }
        catch {
            // WindowServer can reject a transaction while outputs are enumerating.
            guard error.localizedDescription=="Commit failed: 1001",attempt<3 else { throw error }
        }
        Thread.sleep(forTimeInterval:0.6)
        current=try call("snapshot")
    }
    result=["ok":same(current.displays),"layoutRestored":same(current.displays)]
    if !same(current.displays) { result["error"]="屏幕已尝试连接，但布局尚未完全恢复" }
} catch { result=["ok":false,"layoutRestored":false,"error":error.localizedDescription] }
try JSONSerialization.data(withJSONObject:result,options:.prettyPrinted).write(to:resultURL,options:.atomic)
exit(result["ok"] as? Bool == true ? 0 : 1)
