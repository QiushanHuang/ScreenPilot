import CoreGraphics
import Darwin
import Foundation

protocol BrightnessSignalSource: AnyObject, Sendable {
    typealias Signal = @Sendable () -> Void
    func register(_ display: CGDirectDisplayID, signal: @escaping Signal) -> UInt32?
    func unregister(_ display: CGDirectDisplayID, token: UInt32)
    func read(_ display: CGDirectDisplayID) -> Float?
}

/// No registration until explicitly requested. A topology change must start a
/// fresh observation session even if macOS assigns the same display numbers.
@MainActor final class NativeBrightnessObserver {
    var onChange: ((CGDirectDisplayID, Double) -> Void)?
    private let source: any BrightnessSignalSource
    private let workQueue: DispatchQueue
    private var subscriptions: [CGDirectDisplayID: (token: UInt32, reader: BrightnessReader)] = [:]
    private var session = UUID()
    private var levels: [CGDirectDisplayID: Double] = [:]

    init(source: any BrightnessSignalSource = DisplayServicesSource.shared,
         workQueue: DispatchQueue = DispatchQueue(label: "studio.qiushan.ScreenPilot.brightness-changes", qos: .userInitiated)) {
        self.source = source
        self.workQueue = workQueue
    }

    @discardableResult
    func observe(_ ids: Set<CGDirectDisplayID>) -> Bool {
        if ids == Set(subscriptions.keys) { return true }
        stop()
        guard !ids.contains(0) else { return false }
        let active = session
        for id in ids.sorted() {
            let reader = BrightnessReader(id: id, source: source, queue: workQueue) { [weak self] percent in
                guard let self, self.session == active, self.subscriptions[id] != nil else { return }
                if let old = self.levels[id], abs(old - percent) < 0.001 { return }
                self.levels[id] = percent
                self.onChange?(id, percent)
            }
            guard let token = source.register(id, signal: { [weak reader] in reader?.signal() }) else {
                reader.cancel()
                stop()
                return false
            }
            subscriptions[id] = (token, reader)
        }
        return true
    }

    func stop() {
        session = UUID()
        for (id, entry) in subscriptions {
            entry.reader.cancel()
            source.unregister(id, token: entry.token)
        }
        subscriptions.removeAll()
        levels.removeAll()
    }

    deinit {
        for (id, entry) in subscriptions {
            entry.reader.cancel()
            Task { @MainActor [source] in source.unregister(id, token: entry.token) }
        }
    }
}

/// Use a bounded window from the first signal, so continuous updates cannot
/// starve delivery. Do not enqueue a main-thread task per raw notification.
private final class BrightnessReader: @unchecked Sendable {
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var active = true
    private var scheduled = false
    private var publicationPending = false
    private var latest: Double?
    private let id: CGDirectDisplayID
    private let source: any BrightnessSignalSource
    private let receive: @MainActor @Sendable (Double) -> Void

    init(id: CGDirectDisplayID, source: any BrightnessSignalSource, queue: DispatchQueue,
         receive: @escaping @MainActor @Sendable (Double) -> Void) {
        self.id = id
        self.queue = queue
        self.source = source
        self.receive = receive
    }

    func signal() {
        let enqueue = lock.withLock {
            guard active, !scheduled else { return false }
            scheduled = true
            return true
        }
        guard enqueue else { return }
        queue.asyncAfter(deadline: .now() + .milliseconds(70)) { [weak self] in self?.capture() }
    }

    private func capture() {
        guard lock.withLock({ scheduled = false; return active }) else { return }
        let value = source.read(id)
        // While a menu or another main-thread task is busy, retain only the
        // latest sample. A failed read also invalidates a queued old value.
        let enqueue = lock.withLock {
            guard active else { return false }
            guard let value, value.isFinite, (0...1).contains(value) else {
                latest = nil
                return false
            }
            latest = Double(value) * 100
            guard !publicationPending else { return false }
            publicationPending = true
            return true
        }
        guard enqueue else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let level = self.lock.withLock {
                self.publicationPending = false
                defer { self.latest = nil }
                return self.active ? self.latest : nil
            }
            if let level { self.receive(level) }
        }
    }

    func cancel() {
        lock.withLock { active = false }
    }
}

/// DisplayServices is private and can be absent on future macOS versions.
/// Resolve the complete read-only API lazily, then keep the framework loaded
/// for the process lifetime so a late callback cannot enter an unloaded image.
private final class DisplayServicesSource: BrightnessSignalSource, @unchecked Sendable {
    private typealias Register = @convention(c) (UInt32, UInt32, CFNotificationCallback) -> Int32
    private typealias Unregister = @convention(c) (UInt32, UInt32) -> Int32
    private typealias Read = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32

    private struct API: Sendable {
        let register: Register
        let unregister: Unregister
        let read: Read

        init?() {
            let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
            guard let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { return nil }
            guard let register = dlsym(handle, "DisplayServicesRegisterForBrightnessChangeNotifications"),
                  let unregister = dlsym(handle, "DisplayServicesUnregisterForBrightnessChangeNotifications"),
                  let read = dlsym(handle, "DisplayServicesGetBrightness") else {
                dlclose(handle)
                return nil
            }
            self.register = unsafeBitCast(register, to: Register.self)
            self.unregister = unsafeBitCast(unregister, to: Unregister.self)
            self.read = unsafeBitCast(read, to: Read.self)
        }
    }

    private static let api = API()
    static let shared = DisplayServicesSource()
    private init() {}
    private let lock = NSLock()
    private var nextToken: UInt32 = 0
    private var callbacks: [UInt32: Signal] = [:]

    // This API passes a 32-bit observer identifier through an opaque pointer.
    // Never dereference it or the version-dependent notification payload.
    private static let callback: CFNotificationCallback = { _, observer, _, _, _ in
        guard let observer, let token = UInt32(exactly: UInt(bitPattern: observer)) else { return }
        let state = DisplayServicesSource.shared
        let notify = state.lock.withLock { state.callbacks[token] }
        notify?()
    }

    private func reserve(_ signal: @escaping Signal) -> UInt32? {
        lock.withLock {
            guard nextToken != .max else { return nil }
            nextToken += 1
            callbacks[nextToken] = signal
            return nextToken
        }
    }

    private func release(_ token: UInt32) {
        _ = lock.withLock { callbacks.removeValue(forKey: token) }
    }

    func register(_ display: CGDirectDisplayID, signal: @escaping Signal) -> UInt32? {
        guard let api = Self.api, let token = reserve(signal) else { return nil }
        guard api.register(display, token, Self.callback) == 0 else {
            release(token)
            return nil
        }
        return token
    }

    func unregister(_ display: CGDirectDisplayID, token: UInt32) {
        release(token)
        _ = Self.api?.unregister(display, token)
    }

    func read(_ display: CGDirectDisplayID) -> Float? {
        var value: Float = .nan
        guard Self.api?.read(display, &value) == 0 else { return nil }
        return value
    }
}
