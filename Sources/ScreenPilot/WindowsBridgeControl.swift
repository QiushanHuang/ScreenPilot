import Foundation
import Security
import DisplayCore

@MainActor final class WindowsBridgeControl: ObservableObject {
    @Published private(set) var host=UserDefaults.standard.string(forKey:"bridge.host") ?? ""
    @Published private(set) var port=UserDefaults.standard.integer(forKey:"bridge.port")
    @Published var status="尚未连接 Windows"
    @Published var busy=false
    @Published var paused=UserDefaults.standard.bool(forKey:"bridge.paused") {
        didSet { UserDefaults.standard.set(paused,forKey:"bridge.paused"); if paused { generation=UUID();inFlight?.cancel();status="局域网联动已暂停" } else { status="局域网联动已恢复" } }
    }
    private var machine=BridgeDiscovery.label(UserDefaults.standard.string(forKey:"bridge.machine"))
    private var generation=UUID()
    private var inFlight:Task<BridgeResponse,Error>?
    @Published private(set) var paired=false
    private let service="studio.qiushan.ScreenPilot.WindowsBridge"
    init() { paired=BridgeProtocol.isPrivateIPv4(host) && (1024...65535).contains(port) }
    private var query:[String:Any] { [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:"paired-windows"] }
    private func readKey()->Data? {
        var q=query; q[kSecReturnData as String]=true; q[kSecMatchLimit as String]=kSecMatchLimitOne
        var result:CFTypeRef?; guard SecItemCopyMatching(q as CFDictionary,&result)==errSecSuccess,let data=result as? Data,data.count==32 else { return nil }; return data
    }
    @discardableResult func save(code:String) -> Bool {
        do {
            let pair=try BridgePairing(code:code)
            var result=SecItemUpdate(query as CFDictionary,[kSecValueData as String:pair.key] as CFDictionary)
            if result==errSecItemNotFound {
                var attributes=query; attributes[kSecValueData as String]=pair.key
                result=SecItemAdd(attributes as CFDictionary,nil)
            }
            guard result==errSecSuccess else { throw BridgeFailure("无法将配对密钥保存到钥匙串（\(result)）") }
            generation=UUID()
            machine=nil
            UserDefaults.standard.removeObject(forKey:"bridge.machine")
            host=pair.host; port=pair.port; paired=true
            UserDefaults.standard.set(host,forKey:"bridge.host"); UserDefaults.standard.set(port,forKey:"bridge.port")
            status="配对已保存，点击测试连接"
            return true
        } catch { status=error.localizedDescription; return false }
    }
    func updateAddress(_ address:String) async {
        let candidate=address.trimmingCharacters(in:.whitespacesAndNewlines)
        guard paired,!paused,!busy,BridgeProtocol.isPrivateIPv4(candidate),let key=readKey() else {
            status="请检查局域网地址、配对和暂停状态";return
        }
        busy=true
        defer { busy=false;inFlight=nil }
        let task=Task { try await BridgeClient.send(host:candidate,port:port,key:key,action:.health) }
        inFlight=task
        do {
            _=try await task.value
            guard !paused else { return }
            host=candidate
            UserDefaults.standard.set(candidate,forKey:"bridge.host")
            status="已验证并更新 Windows 地址"
        } catch { status=error.localizedDescription }
    }
    func check() async {
        do { _=try await perform(.health); status="Windows 程序已连接，签名校验通过" }
        catch { status=error.localizedDescription }
    }
    func returnToMac() async throws {
        for _ in 0..<90 where busy { try await Task.sleep(nanoseconds:100_000_000) }
        _=try await perform(.switchToMac)
        status="Windows 已发送切回 HDMI 1 的命令；请观察屏幕"
    }
    func arrival() async throws -> BridgeResponse { try await perform(.arrivals) }
    private func perform(_ action:BridgeAction) async throws -> BridgeResponse {
        guard !paused else { throw BridgeFailure("局域网联动已暂停") }
        guard !busy,paired,let key=readKey() else { throw BridgeFailure("请先在设置中配对 Windows 程序") }
        busy=true; defer { busy=false }
        let old=host, currentGeneration=generation
        let read:BridgeAction = action == .switchToMac ? .health : action

        func exchange(_ address:String,_ request:BridgeAction) async throws -> BridgeResponse {
            guard !paused,generation==currentGeneration else { throw CancellationError() }
            let task=Task { try await BridgeClient.send(host:address,port:port,key:key,action:request) }
            inFlight=task
            defer { inFlight=nil }
            let reply=try await task.value
            guard !paused,generation==currentGeneration else { throw CancellationError() }
            return reply
        }

        var address=old
        let reply:BridgeResponse
        do {
            reply=try await exchange(old,read)
        } catch {
            guard !paused,generation==currentGeneration,let machine else { throw error }
            var verified:(String,BridgeResponse)?
            for candidate in await BridgeDiscovery.candidates(for:machine) where candidate != old {
                if let response=try? await exchange(candidate,read) {
                    verified=(candidate,response)
                    break
                }
            }
            guard let verified else { throw error }
            (address,reply)=verified
            host=address
            UserDefaults.standard.set(address,forKey:"bridge.host")
            ControlTrace.log("paired_address_rediscovered",operation:"network")
        }
        if let name=BridgeDiscovery.label(reply.machine),name != machine {
            machine=name
            UserDefaults.standard.set(name,forKey:"bridge.machine")
        }
        // A timed-out switch may already have executed. Retry only the read phase.
        if action == .switchToMac { return try await exchange(address,.switchToMac) }
        return reply
    }
}
