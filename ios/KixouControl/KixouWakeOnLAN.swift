import Foundation
import Darwin

/// Wake-on-LAN sender for the iPhone.
///
/// The PC cannot answer while it is fully off, so the app sends the magic
/// packet itself on the local network. The target MAC and the directed
/// broadcast address are remembered from the last successful connection.
enum KixouWakeOnLAN {
    static let defaultBroadcast = "255.255.255.255"
    static let defaultPort: UInt16 = 9

    /// Accepts `AA:BB:CC:DD:EE:FF`, `AA-BB-...` or `AABBCCDDEEFF`.
    static func normalize(_ mac: String) -> String? {
        let digits = mac.uppercased().filter { $0.isHexDigit }
        guard digits.count == 12 else { return nil }
        var pairs: [String] = []
        var index = digits.startIndex
        for _ in 0..<6 {
            let next = digits.index(index, offsetBy: 2)
            pairs.append(String(digits[index..<next]))
            index = next
        }
        return pairs.joined(separator: ":")
    }

    /// 6 x 0xFF followed by 16 repetitions of the 6-byte MAC address.
    static func packet(for mac: String) -> Data? {
        guard let normalized = normalize(mac) else { return nil }
        let bytes = normalized.split(separator: ":").compactMap { UInt8($0, radix: 16) }
        guard bytes.count == 6 else { return nil }
        var data = Data(repeating: 0xFF, count: 6)
        for _ in 0..<16 { data.append(contentsOf: bytes) }
        return data
    }

    /// Directed broadcast of an IPv4 address (default /24, e.g. 192.168.1.255).
    static func broadcastAddress(for ip: String, prefix: Int = 24) -> String {
        let parts = ip.split(separator: ".").compactMap { UInt32($0) }
        guard parts.count == 4, parts.allSatisfy({ $0 <= 255 }) else {
            return defaultBroadcast
        }
        let value = (parts[0] << 24) | (parts[1] << 16) | (parts[2] << 8) | parts[3]
        let bits = UInt32(max(1, min(32, prefix)))
        let mask: UInt32 = bits == 32 ? 0xFFFFFFFF : (0xFFFFFFFF << (32 - bits)) & 0xFFFFFFFF
        let broadcast = (value & mask) | (~mask & 0xFFFFFFFF)
        return [24, 16, 8, 0].map { String((broadcast >> UInt32($0)) & 0xFF) }.joined(separator: ".")
    }

    /// Sends the packet to the directed broadcast and to 255.255.255.255.
    @discardableResult
    static func send(
        mac: String,
        broadcast: String,
        port: UInt16 = defaultPort,
        repeats: Int = 3
    ) -> Bool {
        guard let payload = packet(for: mac) else { return false }

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))

        let targets = [broadcast, defaultBroadcast]
        var sentAny = false

        payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            for _ in 0..<max(1, repeats) {
                for target in targets {
                    var addr = sockaddr_in()
                    addr.sin_family = sa_family_t(AF_INET)
                    addr.sin_port = port.bigEndian
                    addr.sin_addr.s_addr = inet_addr(target)
                    let length = socklen_t(MemoryLayout<sockaddr_in>.size)
                    let sent = withUnsafePointer(to: &addr) { pointer in
                        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                            sendto(fd, base, payload.count, 0, sockaddrPointer, length)
                        }
                    }
                    if sent >= 0 { sentAny = true }
                }
                usleep(120_000)
            }
        }

        return sentAny
    }
}
