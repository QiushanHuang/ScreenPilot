import Foundation
import Network

public struct BridgeFailure: LocalizedError {
    public let english, chinese: String
    public var message: String { L(english, chinese) }
    public var errorDescription: String? { message }
    public init(_ message: String) { self.init(message, message) }
    public init(_ english: String, _ chinese: String) {
        self.english = english
        self.chinese = chinese
    }
}
public struct BridgeResponse: Decodable, Sendable {
    public let ok:Bool
    public let ready:Bool?
    public let sent:Bool?
    public let error:String?
    public let machine:String?
    public let arrivalID:String?
    public let arrivalTime:Double?
}
public enum BridgeAction: Equatable,Sendable {
    case health, switchToMac, arrivals
    var method:String { self == .switchToMac ? "POST" : "GET" }
    var path:String { self == .health ? "/health" : self == .arrivals ? "/usb-arrival" : "/switch-to-mac" }
    var timeout:TimeInterval { self == .switchToMac ? 8 : 3 }
}
public enum BridgeClient {
    public static func send(host:String,port:Int,key:Data,action:BridgeAction) async throws -> BridgeResponse {
        guard BridgeProtocol.isPrivateIPv4(host),(1024...65535).contains(port),key.count==32 else {
            throw BridgeFailure("Invalid pairing address, port, or key.", "配对地址、端口或密钥无效")
        }
        let permit=OperationPermit()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let exchange=BridgeExchange(host:host,port:port,key:key,action:action,permit:permit,continuation:continuation)
                exchange.start()
            }
        } onCancel: { permit.cancel() }
    }
}
private final class BridgeExchange: @unchecked Sendable {
    let queue=DispatchQueue(label:"studio.qiushan.screenpilot.bridge")
    let connection:NWConnection
    let key:Data,action:BridgeAction,permit:OperationPermit,nonce:String
    let host:String,port:Int
    var continuation:CheckedContinuation<BridgeResponse,Error>?
    var data=Data()
    var timer:DispatchSourceTimer?
    init(host:String,port:Int,key:Data,action:BridgeAction,permit:OperationPermit,continuation:CheckedContinuation<BridgeResponse,Error>) {
        self.host=host; self.port=port; self.key=key; self.action=action; self.permit=permit; self.continuation=continuation
        nonce=UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased()
        connection=NWConnection(host:NWEndpoint.Host(host),port:NWEndpoint.Port(rawValue:UInt16(port))!,using:.tcp)
    }
    func start() {
        queue.async { [self] in
            guard !self.permit.isCancelled else {
                self.finish(.failure(CancellationError()))
                return
            }
            self.permit.onCancellation { [weak self] in
                self?.queue.async { [weak self] in self?.finish(.failure(CancellationError())) }
            }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + self.action.timeout)
            timer.setEventHandler {
                let failure = self.action == .switchToMac
                    ? BridgeFailure(
                        "The Windows request timed out. It may have succeeded. Check the display before trying again.",
                        "Windows 请求超时，可能已执行，请观察屏幕后再试")
                    : BridgeFailure("The Windows connection timed out. Check the network and pairing.", "Windows 连接超时，请检查网络与配对")
                self.finish(.failure(failure))
            }
            self.timer=timer; timer.resume()
            self.connection.stateUpdateHandler={ state in
                switch state {
                case .ready:self.sendRequest()
                case .failed(let error):
                    let reason = error.localizedDescription
                    self.finish(.failure(BridgeFailure("Could not connect to Windows. \(reason)", "无法连接 Windows：\(reason)")))
                default:break
                }
            }
            self.connection.start(queue:self.queue)
        }
    }
    func sendRequest() {
        guard continuation != nil, !permit.isCancelled else { return }
        let stamp=String(Int(Date().timeIntervalSince1970))
        let signature=BridgeProtocol.signature(key:key,timestamp:stamp,nonce:nonce,method:action.method,path:action.path)
        let request="\(action.method) \(action.path) HTTP/1.1\r\nHost: \(host):\(port)\r\nContent-Length: 0\r\nX-SP-Time: \(stamp)\r\nX-SP-Nonce: \(nonce)\r\nX-SP-Signature: \(signature)\r\nConnection: close\r\n\r\n"
        connection.send(content:Data(request.utf8),completion:.contentProcessed { error in
            if let error { self.finish(.failure(error)) } else { self.receive() }
        })
    }
    func receive() {
        guard continuation != nil, !permit.isCancelled else { return }
        connection.receive(minimumIncompleteLength:1,maximumLength:8192) { bytes,_,complete,error in
            guard self.continuation != nil else { return }
            if let bytes { self.data.append(bytes) }
            if self.data.count>8192 { self.finish(.failure(BridgeFailure("The Windows response is too large.", "Windows 返回数据超出限制"))); return }
            if self.parse() { return }
            if let error { self.finish(.failure(error)) }
            else if complete {
                self.finish(.failure(BridgeFailure(
                    "Windows closed the connection early. Check the paired Mac address and the Windows app.",
                    "Windows 提前关闭连接，请检查配对 Mac 地址和程序状态")))
            }
            else { self.receive() }
        }
    }
    func parse() -> Bool {
        guard let separator=data.range(of:Data("\r\n\r\n".utf8)) else { return false }
        guard let text=String(data:data[..<separator.lowerBound],encoding:.utf8) else { finish(.failure(BridgeFailure("Invalid response headers.", "响应头无效"))); return true }
        let lines=text.components(separatedBy:"\r\n"), first=lines[0].split(separator:" ")
        guard first.count>=2,first[0].hasPrefix("HTTP/1."),let status=Int(first[1]) else { finish(.failure(BridgeFailure("Invalid response status.", "响应状态无效"))); return true }
        var headers:[String:String]=[:]
        for line in lines.dropFirst() {
            guard let colon=line.firstIndex(of:":") else { finish(.failure(BridgeFailure("Invalid response headers.", "响应头无效"))); return true }
            let name=line[..<colon].lowercased()
            guard headers[name]==nil else { finish(.failure(BridgeFailure("Duplicate response header.", "响应头重复"))); return true }
            headers[name]=line[line.index(after:colon)...].trimmingCharacters(in:.whitespaces)
        }
        guard headers["transfer-encoding"]==nil,let raw=headers["content-length"],let length=Int(raw),(0...4096).contains(length) else { finish(.failure(BridgeFailure("Invalid response length.", "响应长度无效"))); return true }
        guard data.count>=separator.upperBound+length else { return false }
        let body=Data(data[separator.upperBound..<(separator.upperBound+length)])
        let expected=BridgeProtocol.responseSignature(key:key,nonce:nonce,status:status,body:body)
        guard let signature=headers["x-sp-response"],constantTimeEqual(expected,signature) else {
            finish(.failure(BridgeFailure("Could not verify the Windows response. Pair again.", "Windows 响应校验失败，请重新配对")))
            return true
        }
        do {
            let reply=try JSONDecoder().decode(BridgeResponse.self,from:body)
            guard status==200,reply.ok else {
                switch reply.error {
                case "unknown_action":
                    throw BridgeFailure("Update the Windows app.", "Windows 程序需要升级")
                case "authentication_failed":
                    throw BridgeFailure("Authentication failed. Check pairing and both computers’ clocks.", "请求认证失败，请检查配对及两台电脑的时间")
                default:
                    throw BridgeFailure(
                        "Windows could not control the selected display. Check the connection and the Windows app’s output.",
                        "Windows 未能控制选定显示器，请检查连接及程序输出")
                }
            }
            guard action.method == "GET" ? reply.ready==true : reply.sent==true else {
                throw BridgeFailure("Windows returned an incomplete status.", "Windows 返回了不完整的执行状态")
            }
            finish(.success(reply))
        } catch { finish(.failure(error)) }
        return true
    }
    func constantTimeEqual(_ a:String,_ b:String)->Bool {
        let x=Array(a.utf8),y=Array(b.utf8); guard x.count==y.count else { return false }
        return zip(x,y).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) }==0
    }
    func finish(_ result:Result<BridgeResponse,Error>) {
        guard let c=continuation else { return }
        continuation=nil; timer?.setEventHandler {}; timer?.cancel(); timer=nil
        connection.stateUpdateHandler=nil; connection.cancel(); c.resume(with:result)
    }
}
