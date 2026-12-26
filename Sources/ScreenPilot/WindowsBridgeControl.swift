import DisplayCore
import Foundation
import Security

@MainActor final class WindowsBridgeControl: ObservableObject {
    @Published private(set) var host: String
    @Published private(set) var port: Int
    @Published var statusText: InterfaceMessage = ""
    var status: String { statusText.text }
    @Published private(set) var pairingSession = UUID()
    @Published private(set) var arrivalConnected = false
    @Published private(set) var busy = false
    @Published private var arrivalIssue: InterfaceMessage?
    var arrivalProblem: String? { arrivalIssue?.text }
    @Published var paused: Bool {
        didSet {
            guard oldValue != paused else { return }
            pairingSession = UUID()
            defaults?.set(paused, forKey: "bridge.paused")
            if paused {
                invalidateRequests()
                statusText = ""
            } else {
                statusText = InterfaceMessage("LAN Link resumed", "局域网联动已恢复")
            }
        }
    }
    private let defaults: UserDefaults?
    private var machine: String?
    private var generation = UUID()
    private var inFlight: Task<BridgeResponse, Error>?
    private var polling = false
    @Published private(set) var paired: Bool

    init(preview: Bool = false) {
        let defaults: UserDefaults? = preview ? nil : .standard
        self.defaults = defaults
        let host = defaults?.string(forKey: "bridge.host") ?? ""
        let port = defaults?.integer(forKey: "bridge.port") ?? 0
        self.host = host
        self.port = port
        self.machine = BridgeDiscovery.label(defaults?.string(forKey: "bridge.machine"))
        self.paused = defaults?.bool(forKey: "bridge.paused") ?? false
        self.paired = BridgeProtocol.isPrivateIPv4(host) && (1024...65535).contains(port)

    }

    private func invalidateRequests() {
        generation = UUID()
        inFlight?.cancel()
        inFlight = nil
        polling = false
        if busy { busy = false }
        if arrivalConnected { arrivalConnected = false }
        if arrivalProblem != nil { arrivalIssue = nil }
    }

    func cancelArrival() {
        if polling { invalidateRequests() }
        if arrivalProblem != nil { arrivalIssue = nil }
        if arrivalConnected { arrivalConnected = false }
    }

    var summary: String {
        if paused { return L("LAN Link paused", "局域网联动已暂停") }
        if !paired { return L("Windows isn’t paired", "尚未配对 Windows") }
        if let arrivalProblem { return arrivalProblem }
        if arrivalConnected { return L("LAN connected", "局域网已连接") }
        return status.isEmpty ? L("Pairing saved. You can test the connection.", "已保存配对，可测试连接") : status
    }

    func reportArrivalProblem(_ message: InterfaceMessage) {
        if arrivalConnected { arrivalConnected = false }
        let detail = InterfaceMessage("LAN Link unavailable. Try again later. ", "联动暂不可用，稍后重试。") + message
        if arrivalIssue != detail { arrivalIssue = detail }
    }

    nonisolated private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "studio.qiushan.ScreenPilot.WindowsBridge",
            kSecAttrAccount as String: "paired-windows",
        ]
    }

    // Keychain I/O can block. Never do it on the main actor during background checks.
    private func readKey() async -> Data? {
        guard defaults != nil else { return nil }
        return await Task.detached(priority: .utility) {
            var q = Self.query
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
                let data = result as? Data, data.count == 32
            else { return nil }
            return data
        }.value
    }

    @discardableResult func save(code: String) -> Bool {
        guard !busy, defaults != nil else { return false }
        do {
            let pair = try BridgePairing(code: code)
            var result = SecItemUpdate(Self.query as CFDictionary, [kSecValueData as String: pair.key] as CFDictionary)
            if result == errSecItemNotFound {
                var attributes = Self.query
                attributes[kSecValueData as String] = pair.key
                result = SecItemAdd(attributes as CFDictionary, nil)
            }
            guard result == errSecSuccess else { throw BridgeFailure("Couldn’t save the pairing key in Keychain (\(result)).", "无法将配对密钥保存到钥匙串（\(result)）") }
            invalidateRequests()
            pairingSession = UUID()
            machine = nil
            UserDefaults.standard.removeObject(forKey: "bridge.machine")
            host = pair.host
            port = pair.port
            paired = true
            UserDefaults.standard.set(host, forKey: "bridge.host")
            UserDefaults.standard.set(port, forKey: "bridge.port")
            statusText = InterfaceMessage("Pairing saved. Choose Test Connection to verify it.", "配对已保存，点击测试连接")
            return true
        } catch {
            statusText = InterfaceMessage(error: error)
            return false
        }
    }
    func updateAddress(_ address: String) async {
        let candidate = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard paired, !paused, !busy, BridgeProtocol.isPrivateIPv4(candidate) else {
            statusText = InterfaceMessage("Check the local address and pairing. Make sure LAN Link is active.", "请检查局域网地址、配对和暂停状态")
            return
        }
        cancelArrival()
        let session = generation
        busy = true
        defer {
            if session == generation {
                busy = false
                inFlight = nil
            }
        }
        let key = await readKey()
        guard session == generation, !paused else { return }
        guard let key else {
            statusText = InterfaceMessage("Couldn’t read the pairing key.", "无法读取配对密钥")
            return
        }
        let task = Task { try await BridgeClient.send(host: candidate, port: port, key: key, action: .health) }
        inFlight = task
        do {
            _ = try await task.value
            guard session == generation, !paused else { return }
            host = candidate
            defaults?.set(candidate, forKey: "bridge.host")
            statusText = InterfaceMessage("Windows address verified and updated.", "已验证并更新 Windows 地址")
            pairingSession = UUID()
        } catch {
            if session == generation { statusText = InterfaceMessage(error: error) }
        }
    }

    func check() async {
        do {
            _ = try await perform(.health)
            statusText = InterfaceMessage("Windows app connected. Signature verified.", "Windows 程序已连接，签名校验通过")
        } catch is CancellationError { return } catch { statusText = InterfaceMessage(error: error) }
    }

    func returnToMac(while valid: @escaping @MainActor () -> Bool) async throws {
        for _ in 0..<90 where busy {
            guard valid() else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard valid() else { throw CancellationError() }
        _ = try await perform(.switchToMac, valid: valid)
        statusText = InterfaceMessage("Windows requested HDMI 1. Check the picture.", "Windows 已发送切回 HDMI 1 的命令，请观察屏幕")
    }

    func arrival() async throws -> BridgeResponse {
        let response = try await perform(.arrivals)
        if !arrivalConnected {
            arrivalConnected = true
            if arrivalProblem != nil { arrivalIssue = nil }
        }
        return response
    }

    private func perform(_ action: BridgeAction, valid: @escaping @MainActor () -> Bool = { true }) async throws
        -> BridgeResponse
    {
        guard !paused else { throw BridgeFailure("LAN Link paused", "局域网联动已暂停") }
        guard !busy, paired else { throw BridgeFailure("Pair the Windows app in Settings first.", "请先在设置中配对 Windows 程序") }
        if action == .arrivals {
            guard !polling else { throw CancellationError() }
            polling = true
        } else {
            // Interactive actions take priority. A silent GET must never block the controls.
            if polling { invalidateRequests() }
            busy = true
        }
        let old = host
        let currentGeneration = generation
        defer {
            if generation == currentGeneration {
                if action == .arrivals { polling = false } else { busy = false }
            }
        }
        let savedKey = await readKey()
        guard generation == currentGeneration, !paused else { throw CancellationError() }
        guard let key = savedKey else { throw BridgeFailure("Couldn’t read the key. Check pairing in Settings.", "无法读取配对密钥，请在设置中检查配对") }
        let read: BridgeAction = action == .switchToMac ? .health : action

        func exchange(_ address: String, _ request: BridgeAction) async throws -> BridgeResponse {
            guard !paused, generation == currentGeneration, valid() else { throw CancellationError() }
            let task = Task {
                guard !Task.isCancelled, valid(), !paused, generation == currentGeneration else {
                    throw CancellationError()
                }
                return try await BridgeClient.send(host: address, port: port, key: key, action: request)
            }
            inFlight = task
            defer { if generation == currentGeneration { inFlight = nil } }
            let reply = try await task.value
            guard !paused, generation == currentGeneration else { throw CancellationError() }
            return reply
        }

        var address = old
        let reply: BridgeResponse
        do {
            reply = try await exchange(old, read)
        } catch {
            guard !paused, generation == currentGeneration, valid(), !(error is CancellationError) else {
                throw CancellationError()
            }
            guard let machine else { throw error }
            var verified: (String, BridgeResponse)?
            for candidate in await BridgeDiscovery.candidates(for: machine) where candidate != old {
                if let response = try? await exchange(candidate, read) {
                    verified = (candidate, response)
                    break
                }
            }
            guard !paused, generation == currentGeneration else { throw CancellationError() }
            guard let verified else { throw error }
            (address, reply) = verified
            host = address
            UserDefaults.standard.set(address, forKey: "bridge.host")
            ControlTrace.log("paired_address_rediscovered", operation: "network")
        }
        if let name = BridgeDiscovery.label(reply.machine), name != machine {
            machine = name
            UserDefaults.standard.set(name, forKey: "bridge.machine")
        }
        // A timed-out switch may already have executed. Retry only the read phase.
        if action == .switchToMac { return try await exchange(address, .switchToMac) }
        return reply
    }
}
