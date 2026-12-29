import Foundation
import Darwin

enum WakeOnLAN {
    static func buildMagicPacket(macAddress: String) -> Data? {
        let cleaned = macAddress
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ".", with: "")

        guard cleaned.count == 12 else { return nil }

        var macBytes: [UInt8] = []
        macBytes.reserveCapacity(6)
        var index = cleaned.startIndex
        for _ in 0..<6 {
            let nextIndex = cleaned.index(index, offsetBy: 2)
            let byteString = String(cleaned[index..<nextIndex])
            guard let byte = UInt8(byteString, radix: 16) else { return nil }
            macBytes.append(byte)
            index = nextIndex
        }

        var packet = Data(capacity: 102)
        packet.append(contentsOf: repeatElement(UInt8(0xFF), count: 6))
        for _ in 0..<16 {
            packet.append(contentsOf: macBytes)
        }
        return packet
    }

    static func wake(macAddress: String, ipAddress: String?) {
        guard let packet = buildMagicPacket(macAddress: macAddress) else { return }

        var targets: [String] = ["255.255.255.255"]
        if let ip = ipAddress?.trimmingCharacters(in: .whitespacesAndNewlines), !ip.isEmpty {
            let parts = ip.split(separator: ".")
            if parts.count == 4 {
                targets.append("\(parts[0]).\(parts[1]).\(parts[2]).255")
            }
            targets.append(ip)
        }

        let uniqueTargets = Array(Set(targets))

        DispatchQueue.global(qos: .userInitiated).async {
            for burst in 0..<3 {
                for host in uniqueTargets {
                    sendUDP(packet: packet, to: host, port: 9)
                }
                if burst < 2 {
                    Thread.sleep(forTimeInterval: 0.08)
                }
            }
        }
    }

    private static func sendUDP(packet: Data, to host: String, port: UInt16) {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return }
        defer { close(fd) }

        var broadcast: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &broadcast, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { return }

        packet.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            withUnsafePointer(to: &addr) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockAddrPtr in
                    _ = sendto(fd, base, packet.count, 0, sockAddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }
}
