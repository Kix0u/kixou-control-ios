import Foundation
import Combine
import Darwin

/// Zero-config server discovery over Bonjour (`_http._tcp`) plus a direct
/// sweep of the current Wi-Fi subnet.
///
/// Bonjour usually finds the PC on both the home box LAN and the PC hotspot,
/// but some routers block multicast or isolate wireless clients. The direct
/// sweep is the fallback: it probes `/api/health` on the hotspot gateway and
/// on every host of the iPhone's current subnet, so the box LAN server is
/// found even when mDNS is filtered.
final class KixouDiscovery: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    enum Source: String {
        case hotspot = "Hotspot"
        case box = "Box LAN"
        case mdns = "mDNS"
        case bonjour = "Bonjour"

        /// Display order: the two direct routes first, then aliases.
        var rank: Int {
            switch self {
            case .hotspot: return 0
            case .box: return 1
            case .mdns: return 2
            case .bonjour: return 3
            }
        }

        var title: String {
            switch self {
            case .hotspot: return "Hotspot PC"
            case .box: return "PC sur la Box"
            case .mdns: return "kixou.local"
            case .bonjour: return "Bonjour"
            }
        }
    }

    struct Found: Identifiable, Equatable {
        let name: String
        let host: String
        let port: Int
        let source: Source
        var id: String { "\(host):\(port)" }
    }

    @Published var services: [Found] = []
    @Published var isSearching = false

    private var browser: NetServiceBrowser?
    private var scanTask: Task<Void, Never>?
    private var generation = 0
    private let probeSession: URLSession

    private let hotspotHost = "192.168.137.1"
    private let mdnsHost = "kixou.local"
    private let defaultPort = 8080

    override init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.6
        config.timeoutIntervalForResource = 1.0
        config.waitsForConnectivity = false
        config.allowsCellularAccess = false
        config.httpMaximumConnectionsPerHost = 8
        probeSession = URLSession(configuration: config)
        super.init()
    }

    // MARK: - Lifecycle

    func start() {
        stop()
        generation += 1
        let token = generation
        services = []
        isSearching = true
        startBonjour()
        scanTask = Task { [weak self] in
            guard let self else { return }
            await self.probeKnownHosts()
            await self.scanLocalSubnet()
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.generation == token else { return }
                self.finish()
            }
        }
    }

    func stop() {
        generation += 1
        browser?.stop()
        browser = nil
        scanTask?.cancel()
        scanTask = nil
        isSearching = false
    }

    private func finish() {
        // Keep the Bonjour browser alive until the sheet closes: late
        // resolutions are still merged even after the direct sweep is done.
        isSearching = false
    }

    // MARK: - Bonjour

    private func startBonjour() {
        let browser = NetServiceBrowser()
        browser.delegate = self
        browser.searchForServices(ofType: "_http._tcp.", inDomain: "local.")
        self.browser = browser
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        service.delegate = self
        service.resolve(withTimeout: 3)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        // Prefer the mDNS host name: it resolves to the interface the iPhone
        // can actually reach, whereas the raw address list may mix LAN and
        // hotspot IPs. Fall back to the first IPv4 if the name is missing.
        let host = sender.hostName?.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            ?? Self.ipv4(from: sender.addresses)
            ?? ""
        guard !host.isEmpty else { return }
        let name = sender.name.isEmpty ? "Kixou Control Center" : sender.name
        let found = Found(name: name, host: host, port: sender.port, source: .bonjour)
        DispatchQueue.main.async { [weak self] in
            self?.merge([found])
        }
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        // Ignore services that cannot be resolved (printers, TVs, ...).
    }

    // MARK: - Direct probing

    /// Probes the two stable addresses first: the Windows hotspot gateway and
    /// the universal mDNS alias (works on the box LAN too).
    private func probeKnownHosts() async {
        async let hotspot = probe(host: hotspotHost, port: defaultPort, source: .hotspot)
        async let mdns = probe(host: mdnsHost, port: defaultPort, source: .mdns)
        let hotspotResult = await hotspot
        let mdnsResult = await mdns
        guard !Task.isCancelled else { return }
        let found = [hotspotResult, mdnsResult].compactMap { $0 }
        guard !found.isEmpty else { return }
        await MainActor.run { self.merge(found) }
    }

    /// Sweeps the iPhone's current /24 (typically the box network) so the PC is
    /// found even when the router drops Bonjour multicast.
    private func scanLocalSubnet() async {
        guard !Task.isCancelled, let subnet = Self.activeWiFiSubnet() else { return }
        // The hotspot gateway is already probed directly; no need to sweep it.
        guard subnet.prefix != "192.168.137", subnet.prefix != "172.20.10" else { return }
        let hosts = subnet.hosts.filter { $0 != subnet.address }
        guard !hosts.isEmpty else { return }

        let limit = 32
        await withTaskGroup(of: Found?.self) { group in
            var iterator = hosts.makeIterator()
            var running = 0
            while running < limit, let host = iterator.next() {
                group.addTask { [weak self] in
                    guard let self else { return nil }
                    return await self.probe(host: host, port: self.defaultPort, source: .box)
                }
                running += 1
            }
            while let result = await group.next() {
                guard !Task.isCancelled else {
                    group.cancelAll()
                    break
                }
                if let result {
                    await MainActor.run { self.merge([result]) }
                }
                if let host = iterator.next() {
                    group.addTask { [weak self] in
                        guard let self else { return nil }
                        return await self.probe(host: host, port: self.defaultPort, source: .box)
                    }
                }
            }
        }
    }

    private func probe(host: String, port: Int, source: Source) async -> Found? {
        guard !Task.isCancelled, let url = URL(string: "http://\(host):\(port)/api/health") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 0.6
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, response) = try await probeSession.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            guard let json = try? JSONSerialization.jsonObject(with: data),
                  let object = json as? [String: Any],
                  let service = object["service"] as? String,
                  service.localizedCaseInsensitiveContains("kixou") else { return nil }
            guard !Task.isCancelled else { return nil }
            return Found(name: source.title, host: host, port: port, source: source)
        } catch {
            return nil
        }
    }

    // MARK: - Merge

    private func merge(_ found: [Found]) {
        var updated = services
        for item in found {
            if let index = updated.firstIndex(where: { $0.id == item.id }) {
                // A Bonjour hit carries a nicer service name: keep it while
                // preserving the "Box LAN" source label.
                if updated[index].source == .box && item.source == .bonjour {
                    updated[index] = Found(name: item.name, host: item.host, port: item.port, source: .box)
                }
            } else {
                updated.append(item)
            }
        }
        updated.sort {
            if $0.source.rank != $1.source.rank { return $0.source.rank < $1.source.rank }
            return $0.host.localizedStandardCompare($1.host) == .orderedAscending
        }
        services = updated
    }

    // MARK: - Network helpers

    private struct Subnet {
        let address: String
        let prefix: String
        let hosts: [String]
    }

    /// Returns the IPv4 /24 of the active Wi-Fi interface, ignoring cellular.
    private static func activeWiFiSubnet() -> Subnet? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = pointer.pointee
            let flags = Int32(interface.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let addr = interface.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else { continue }

            // `en0`/`en1` are the Wi-Fi interfaces on iOS; skip cellular (`pdp_ip*`).
            let name = String(cString: interface.ifa_name)
            guard name.hasPrefix("en") else { continue }
            guard let address = ipv4String(addr), !address.hasPrefix("169.254.") else { continue }

            let octets = address.split(separator: ".").compactMap { Int($0) }
            guard octets.count == 4 else { continue }
            let prefix = "\(octets[0]).\(octets[1]).\(octets[2])"
            let hosts = (1...254).map { "\(prefix).\($0)" }
            return Subnet(address: address, prefix: prefix, hosts: hosts)
        }
        return nil
    }

    private static func ipv4String(_ addr: UnsafeMutablePointer<sockaddr>) -> String? {
        guard addr.pointee.sa_family == UInt8(AF_INET) else { return nil }
        return addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin -> String? in
            var address = sin.pointee.sin_addr
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &address, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else {
                return nil
            }
            return String(cString: buffer)
        }
    }

    /// Extracts the first IPv4 address from a resolved `NetService`.
    private static func ipv4(from addresses: [Data]?) -> String? {
        guard let addresses else { return nil }
        for data in addresses {
            let ip = data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> String? in
                guard let base = raw.baseAddress else { return nil }
                let family = base.assumingMemoryBound(to: sockaddr.self).pointee.sa_family
                guard family == UInt8(AF_INET) else { return nil }
                var address = base.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                guard inet_ntop(AF_INET, &address, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else {
                    return nil
                }
                return String(cString: buffer)
            }
            if let ip { return ip }
        }
        return nil
    }
}
