import Foundation
import Darwin

public struct ProcessResult: Sendable { public var code: Int32; public var output: Data; public var timedOut: Bool }

public enum ProcessRunner {
    static let maximumOutputBytes = 32 * 1024 * 1024

    /// Merges stdout and stderr. Responses over 32 MiB fail with EFBIG
    /// rather than being silently truncated or consuming unbounded memory.
    public static func run(executable: URL, arguments: [String], timeout: TimeInterval = 4) throws -> ProcessResult {
        let pipe = Pipe()
        let capture = try OutputCapture(pipe.fileHandleForReading)
        let process = Process(), ended = DispatchSemaphore(value: 0)
        process.executableURL = executable; process.arguments = arguments
        process.standardOutput = pipe; process.standardError = pipe
        process.terminationHandler = { _ in ended.signal() }
        try process.run()
        let expired = ended.wait(timeout: .now() + max(0.05, timeout)) == .timedOut
        if expired {
            if process.isRunning { process.terminate() }
            if ended.wait(timeout: .now() + 0.2) == .timedOut, process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                _ = ended.wait(timeout: .now() + 0.2)
            }
        }
        return ProcessResult(code: expired ? -1 : process.terminationStatus, output: try capture.finish(), timedOut: expired)
    }
}

// Drain while the helper runs so a full pipe cannot block its exit. Keep reads
// and final collection on one serial queue. An inherited writer can outlive the
// direct child, so the final drain must never wait for EOF.
private final class OutputCapture: @unchecked Sendable {
    private let queue = DispatchQueue(label: "studio.qiushan.screenpilot.process-output")
    private let source: DispatchSourceRead
    private let fd: Int32
    private var bytes = Data()
    private var buffer = [UInt8](repeating: 0, count: 16 * 1024)
    private var failure: POSIXError?

    init(_ reader: FileHandle) throws {
        fd = reader.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in _ = self?.readChunk() }
        source.setCancelHandler { try? reader.close() }
        source.activate()
    }

    deinit { source.cancel() }

    func finish() throws -> Data {
        try queue.sync {
            defer { source.cancel() }
            while !source.isCancelled && readChunk() {}
            if let failure { throw failure }
            return bytes
        }
    }

    private func readChunk() -> Bool {
        let count = Darwin.read(fd, &buffer, buffer.count)
        if count > 0 {
            guard bytes.count + count <= ProcessRunner.maximumOutputBytes else {
                failure = POSIXError(.EFBIG)
                source.cancel()
                return false
            }
            bytes.append(buffer, count: count)
            return true
        }
        if count < 0 {
            if errno == EAGAIN { return false }
            if errno == EINTR { return true }
            failure = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        source.cancel()
        return false
    }
}

public final class OperationPermit: @unchecked Sendable {
    private let lock=NSLock()
    private var cancelled=false
    public init() {}
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    private var cancellation: (@Sendable () -> Void)?

    // Cancellation and registration can race. Deliver exactly once, outside the lock.
    func onCancellation(_ handler: @escaping @Sendable () -> Void) {
        lock.lock()
        if cancelled {
            lock.unlock()
            handler()
        } else {
            cancellation = handler
            lock.unlock()
        }
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let handler = cancellation
        cancellation = nil
        lock.unlock()
        handler?()
    }
}
