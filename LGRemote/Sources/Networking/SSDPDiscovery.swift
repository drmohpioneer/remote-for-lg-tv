import Foundation
import Darwin

struct DiscoveredSSDP: Equatable {
    let ip: String
    let location: String?
    let server: String?
    let usn: String?
    let searchTarget: String?
}

enum SSDPDiscovery {
    static let multicastHost = "239.255.255.250"
    static let multicastPort: UInt16 = 1900

    static func parseResponse(_ raw: String, sourceIP: String) -> DiscoveredSSDP? {
        let lines = raw.components(separatedBy: CharacterSet.newlines)
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        let location = headers["location"]
        let server = headers["server"]
        let usn = headers["usn"]
        let st = headers["st"]

        let combined = [location, server, usn, st]
            .compactMap { $0?.lowercased() }
            .joined(separator: " ")

        let isLG = combined.contains("webos")
            || combined.contains("lge-com")
            || combined.contains("lg smart")
            || combined.contains("webos-second-screen")
            || combined.contains("lge ")

        guard isLG else { return nil }

        return DiscoveredSSDP(
            ip: sourceIP,
            location: location,
            server: server,
            usn: usn,
            searchTarget: st
        )
    }

    static func extractFriendlyName(fromXML xml: String) -> String? {
        guard let startRange = xml.range(of: "<friendlyName>", options: .caseInsensitive),
              let endRange = xml.range(of: "</friendlyName>", options: .caseInsensitive, range: startRange.upperBound..<xml.endIndex) else {
            return nil
        }
        let name = String(xml[startRange.upperBound..<endRange.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    static func subnetHosts(for localIP: String, priorityIP: String? = nil) -> [String] {
        let parts = localIP.split(separator: ".")
        guard parts.count == 4 else {
            return priorityIP.map { [$0] } ?? []
        }
        let prefix = "\(parts[0]).\(parts[1]).\(parts[2])"
        var hosts: [String] = []
        hosts.reserveCapacity(254)

        if let priority = priorityIP?.trimmingCharacters(in: .whitespacesAndNewlines),
           !priority.isEmpty {
            hosts.append(priority)
        }

        for last in 1...254 {
            let candidate = "\(prefix).\(last)"
            if candidate == localIP || candidate == priorityIP {
                continue
            }
            hosts.append(candidate)
        }
        return hosts
    }

    static func localWiFiIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallback: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let interface = current.pointee
            if let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let res = getnameinfo(
                    addr,
                    socklen_t(addr.pointee.sa_len),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if res == 0 {
                    let ip = String(cString: hostname)
                    if !ip.hasPrefix("127.") && !ip.hasPrefix("169.254.") {
                        if name == "en0" {
                            return ip
                        }
                        if fallback == nil {
                            fallback = ip
                        }
                    }
                }
            }
            ptr = interface.ifa_next
        }
        return fallback
    }

    /// Discovers LG webOS TVs using unicast TCP port probing (works on iOS 14+ without Apple's
    /// restricted multicast entitlement), then enriches each hit with unicast SSDP XML details.
    static func discoverTVs(timeout: TimeInterval = 3.0, priorityIP: String? = nil) async -> [TVDevice] {
        let localIP = localWiFiIPv4() ?? "192.168.1.1"
        let candidates = subnetHosts(for: localIP, priorityIP: priorityIP)

        let openHits = await scanPorts(hosts: candidates, batchSize: 64, timeoutMs: 700)
        var devices: [TVDevice] = []

        for hit in openHits {
            var friendlyName = "LG TV"
            var usn: String?
            if let uuid = await webOSIdentity(ip: hit.ip, port: hit.preferredPort) {
                usn = "webos-\(uuid)"
            }
            if let ssdp = await Task.detached(priority: .userInitiated, operation: {
                unicastSSDP(to: hit.ip)
            }).value {
                usn = usn ?? ssdp.usn
                if let location = ssdp.location, let url = URL(string: location) {
                    let config = URLSessionConfiguration.ephemeral
                    config.timeoutIntervalForRequest = 1.5
                    let session = URLSession(configuration: config)
                    if let (data, _) = try? await session.data(from: url),
                       let xml = String(data: data, encoding: .utf8),
                       let parsed = extractFriendlyName(fromXML: xml) {
                        friendlyName = parsed
                    }
                }
            }

            // Something else in the house has the same port open. It is not an LG TV.
            guard let identity = usn else { continue }

            if friendlyName == "LG TV" {
                friendlyName = "LG TV (\(hit.ip))"
            }

            devices.append(
                TVDevice(
                    id: identity,
                    name: friendlyName,
                    ip: hit.ip,
                    mac: nil,
                    port: hit.preferredPort,
                    clientKey: nil
                )
            )
        }

        return devices.sorted { $0.ip < $1.ip }
    }

    /// Asks the device to introduce itself. A webOS TV answers before any pairing; a computer that
    /// merely has the same port open does not.
    static func webOSIdentity(ip: String, port: Int) async -> String? {
        guard let url = URL(string: "\(port == 3001 ? "wss" : "ws")://\(ip):\(port)") else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2
        let session = URLSession(configuration: config, delegate: LocalTVSessionDelegate(allowedHost: ip), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let socket = session.webSocketTask(with: url)
        socket.resume()
        let timeout = Task {
            try? await Task.sleep(for: .seconds(2))
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer { timeout.cancel() }
        guard (try? await socket.send(.string(#"{"type":"hello","id":"hello"}"#))) != nil,
              case .string(let text)? = try? await socket.receive() else { return nil }
        return parseHello(text)
    }

    static func parseHello(_ text: String) -> String? {
        guard let dict = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let payload = dict["payload"] as? [String: Any],
              payload["deviceOS"] as? String == "webOS",
              let uuid = payload["deviceUUID"] as? String, !uuid.isEmpty else { return nil }
        return uuid
    }

    private struct HostPortHit: Sendable {
        let ip: String
        let preferredPort: Int
    }

    /// Tries ports 3000 (plain) and 3001 (newer models) on every address of a batch at the same time,
    /// so the whole home network takes about 3 seconds.
    private static func scanPorts(hosts: [String], batchSize: Int, timeoutMs: Int32) async -> [HostPortHit] {
        await Task.detached(priority: .userInitiated) {
            var found: [HostPortHit] = []
            for start in stride(from: 0, to: hosts.count, by: batchSize) {
                let batch = Array(hosts[start..<min(start + batchSize, hosts.count)])
                let open = openPorts(on: batch, ports: [3000, 3001], timeoutMs: timeoutMs)
                for ip in batch {
                    if open.contains("\(ip):3000") {
                        found.append(HostPortHit(ip: ip, preferredPort: 3000))
                    } else if open.contains("\(ip):3001") {
                        found.append(HostPortHit(ip: ip, preferredPort: 3001))
                    }
                }
            }
            return found
        }.value
    }

    static func openPorts(on hosts: [String], ports: [UInt16], timeoutMs: Int32) -> Set<String> {
        var open = Set<String>()
        var waiting: [(fd: Int32, name: String)] = []
        defer { waiting.forEach { close($0.fd) } }

        for ip in hosts {
            for port in ports {
                let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
                guard fd >= 0 else { continue }
                _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK)

                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                addr.sin_port = port.bigEndian
                guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else { close(fd); continue }

                let result = withUnsafePointer(to: &addr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                if result == 0 {
                    open.insert("\(ip):\(port)")
                    close(fd)
                } else if errno == EINPROGRESS {
                    waiting.append((fd, "\(ip):\(port)"))
                } else {
                    close(fd)
                }
            }
        }

        let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000)
        while !waiting.isEmpty {
            let left = Int32(deadline.timeIntervalSinceNow * 1000)
            guard left > 0 else { break }
            var polls = waiting.map { pollfd(fd: $0.fd, events: Int16(POLLOUT), revents: 0) }
            guard poll(&polls, nfds_t(polls.count), left) > 0 else { break }
            var still: [(fd: Int32, name: String)] = []
            for (index, item) in waiting.enumerated() {
                guard polls[index].revents != 0 else { still.append(item); continue }
                var soError: Int32 = 0
                var len = socklen_t(MemoryLayout<Int32>.size)
                if getsockopt(item.fd, SOL_SOCKET, SO_ERROR, &soError, &len) == 0, soError == 0 {
                    open.insert(item.name)
                }
                close(item.fd)
            }
            waiting = still
        }
        return open
    }

    private static func unicastSSDP(to ip: String) -> DiscoveredSSDP? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var tv = timeval(tv_sec: 0, tv_usec: 600_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = multicastPort.bigEndian
        guard inet_pton(AF_INET, ip, &dest.sin_addr) == 1 else { return nil }

        let query = [
            "M-SEARCH * HTTP/1.1",
            "HOST: \(ip):\(multicastPort)",
            "MAN: \"ssdp:discover\"",
            "MX: 1",
            "ST: urn:lge-com:service:webos-second-screen:1",
            "",
            ""
        ].joined(separator: "\r\n")

        guard let data = query.data(using: .utf8) else { return nil }
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            withUnsafePointer(to: &dest) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    _ = sendto(fd, base, data.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }

        var buffer = [UInt8](repeating: 0, count: 4096)
        var sender = sockaddr_in()
        var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let count = withUnsafeMutablePointer(to: &sender) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                recvfrom(fd, &buffer, buffer.count, 0, sockPtr, &senderLen)
            }
        }
        guard count > 0 else { return nil }
        let raw = String(bytes: buffer[0..<count], encoding: .utf8) ?? ""
        return parseResponse(raw, sourceIP: ip)
    }
}
