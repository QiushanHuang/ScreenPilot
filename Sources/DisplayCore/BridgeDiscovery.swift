import Foundation
import Darwin

public enum BridgeDiscovery {
    // Accept a single Windows machine label from an authenticated response.
    public static func label(_ value:String?) -> String? {
        guard let value, (1...63).contains(value.utf8.count),
              value.first != "-", value.last != "-",
              value.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else { return nil }
        return value.lowercased()
    }

    public static func candidates(for machine:String) async -> [String] {
        guard let name=label(machine) else { return [] }
        return await Task.detached(priority:.utility) {
            var candidates=[String]()
            for host in [name+".local.",name] {
                var hints=addrinfo()
                hints.ai_family=AF_INET
                hints.ai_socktype=SOCK_STREAM
                var result:UnsafeMutablePointer<addrinfo>?
                guard getaddrinfo(host,nil,&hints,&result)==0,let result else { continue }
                defer { freeaddrinfo(result) }
                var next:UnsafeMutablePointer<addrinfo>?=result
                while let entry=next {
                    next=entry.pointee.ai_next
                    var text=[CChar](repeating:0,count:Int(INET_ADDRSTRLEN))
                    guard getnameinfo(entry.pointee.ai_addr,entry.pointee.ai_addrlen,&text,socklen_t(text.count),nil,0,NI_NUMERICHOST)==0 else { continue }
                    let ip=String(cString:text)
                    if BridgeProtocol.isPrivateIPv4(ip), !candidates.contains(ip) { candidates.append(ip) }
                }
            }
            return candidates
        }.value
    }
}
