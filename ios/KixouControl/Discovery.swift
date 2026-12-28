import Foundation
import Combine
import Darwin

/// Zero-config server discovery.
///
/// Four complementary paths, because home routers love to break at least one
/// of them (multicast filtering, AP isolation, VPN adapters, wrong subnet):
///
/// 1. Bonjour `_http._tcp` (works on most Box LANs and on the PC hotspot) ;
/// 2. the PC's UDP beacon on port 5354 (`KIXOU1 {...}`), which is plain
///    broadcast and survives routers that drop mDNS multicast ;
/// 3. a fast direct sweep of every active iPhone subnet, probing
///    `/api/health` so a filtered LAN still finds the PC ;
/// 4. remembered addresses: the hotspot gateway, `kixou.local` and the last
///    server that worked are probed first.
final class KixouDiscovery: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    enum Source: String {
        case box = "Box LAN"
        case hotspot = "Hotspot"
        case mdns = "mDNS"
        case bonjour = "Bonjour"

        /// Display order: direct LAN first, then hotspot, then name aliases.
        var rank: Int {
            switch self {
            case .box: return 0
            case .hotspot: return 1
            case .mdns: return 2
            case .bonjour: return 3
            }
        }

        var title: String {
            switch self {
            case .box: return T("PC sur la Box")
            case .hotspot: return "Hotspot PC"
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
    @Published var progress = ""

    private var browser: NetServiceBrowser?
    private var scanTask: Task<Void, Never>?
    private var beacon: KixouBeaconListener?
    private var generation = 0
    private let probeSession: URLSession

    private let hotspotHost = "192.168.137.1"
    private let mdnsHost = "kixou.local"
    private let defaultPort = 8080
    private let beaconPort: UInt16 = 5354

    override init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.45
        config.timeoutIntervalForResource = 0.8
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
        progress = T("Recherche du PC…")
        startBonjour()
        startBeacon()
        scanTask = Task { [weak self] in
            guard let self else { return }
            await self.probeKnownHosts()
            await self.scanLocalSubnets()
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
        beacon?.stop()
        beacon = nil
        scanTask?.cancel()
        scanTask = nil
        isSearching = false
        progress = ""
    }

    private func finish() {
        // Keep the Bonjour browser and the beacon alive until the sheet
        // closes: late resolutions are still merged after the sweep.
        isSearching = false
        progress = services.isEmpty
            ? T("Aucun PC trouvé. Vérifiez qu'il est allumé et sur le même réseau.")
            : T("%@ adresse(s) trouvée(s).", String(describing: services.count))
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

    // MARK: - UDP beacon

    private func startBeacon() {
        let listener = KixouBeaconListener(port: beaconPort, probeTargets: Self.probeTargets())
        listener.onBeacon = { [weak self] host, port in
            guard let self else { return }
            let found = Found(name: Source.box.title, host: host, port: port, source: .box)
            DispatchQueue.main.async { self.merge([found]) }
        }
        beacon = listener
        listener.start()
    }

    /// Global broadcast plus the directed broadcast of each active subnet:
    /// routers that drop `255.255.255.255` often still forward the latter.
    private static func probeTargets() -> [String] {
        var targets = ["255.255.255.255"]
        for subnet in activeSubnets() {
            let directed = "\(subnet.prefix).255"
            if !targets.contains(directed) {
                targets.append(directed)
            }
        }
        return targets
    }

    // MARK: - Direct probing

    private struct Target {
        let host: String
        let port: Int
        let source: Source
    }

    /// Probes the stable addresses first: the last working server, the Windows
    /// hotspot gateway and the universal mDNS alias.
    private func probeKnownHosts() async {
        var targets: [Target] = []
        let defaults = UserDefaults.standard
        if let lastHost = defaults.string(forKey: "kixou_last_host"), !lastHost.isEmpty {
            let lastPort = Int(defaults.string(forKey: "kixou_last_port") ?? "") ?? defaultPort
            targets.append(Target(host: lastHost, port: lastPort, source: Self.source(for: lastHost)))
        }
        if !targets.contains(where: { $0.host == hotspotHost }) {
            targets.append(Target(host: hotspotHost, port: defaultPort, source: .hotspot))
        }
        if !targets.contains(where: { $0.host == mdnsHost }) {
            targets.append(Target(host: mdnsHost, port: defaultPort, source: .mdns))
        }

        let found = await withTaskGroup(of: Found?.self) { group -> [Found] in
            for target in targets {
                group.addTask { [weak self] in
                    guard let self else { return nil }
                    return await self.probe(host: target.host, port: target.port, source: target.source)
                }
            }
            var results: [Found] = []
            for await result in group {
                if let result { results.append(result) }
            }
            return results
        }
        guard !Task.isCancelled, !found.isEmpty else { return }
        await MainActor.run { self.merge(found) }
    }

    /// Sweeps the iPhone's current /24 so the PC is found even when the router
    /// drops both Bonjour multicast and UDP broadcast.
    private func scanLocalSubnets() async {
        guard !Task.isCancelled else { return }
        let subnets = Self.activeSubnets().filter {
            $0.prefix != "192.168.137" && $0.prefix != "172.20.10"
        }
        guard !subnets.isEmpty else { return }
        await MainActor.run { [weak self] in
            guard let self else { return }
            self.progress = T("Balayage de %@…", String(describing: subnets.map { $0.prefix + ".x" }.joined(separator: ", ")))
        }
        for subnet in subnets {
            guard !Task.isCancelled else { return }
            let hosts = subnet.hosts.filter { $0 != subnet.address }
            guard !hosts.isEmpty else { continue }
            await sweep(hosts: hosts)
        }
    }

    private func sweep(hosts: [String]) async {
        let limit = 48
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
        request.timeoutInterval = 0.45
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

    /// Returns the IPv4 /24 of every active Wi-Fi/Ethernet iPhone interface,
    /// ignoring cellular and VPN tunnels.
    private static func activeSubnets() -> [Subnet] {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var subnets: [Subnet] = []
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
            if subnets.contains(where: { $0.prefix == prefix }) { continue }
            let hosts = (1...254).map { "\(prefix).\($0)" }
            subnets.append(Subnet(address: address, prefix: prefix, hosts: hosts))
        }
        return subnets
    }

    private static func source(for host: String) -> Source {
        if host.hasPrefix("192.168.137.") { return .hotspot }
        if host == "kixou.local" { return .mdns }
        return .box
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

// MARK: - UDP beacon listener

/// Listens for the PC's `KIXOU1 {"service":"kixou","port":8080}` datagrams on
/// UDP 5354 and reports the sender's IPv4 address. Broadcast reaches the PC
/// even when the router filters mDNS multicast or the VPN steals DNS.
final class KixouBeaconListener {
    private let port: UInt16
    private let probeTargets: [String]
    private let queue = DispatchQueue(label: "com.kixou.discovery.beacon")
    private let lock = NSLock()
    private var socketFD: Int32 = -1
    private var stopped = true

    /// Called from a background queue with the sender IP and the server port.
    var onBeacon: ((String, Int) -> Void)?

    private static let prefix = "KIXOU1 "
    private static let probe = Data("KIXOU?".utf8)

    init(port: UInt16, probeTargets: [String] = ["255.255.255.255"]) {
        self.port = port
        self.probeTargets = probeTargets
    }

    deinit {
        stop()
    }

    func start() {
        lock.lock()
        let alreadyRunning = !stopped
        stopped = false
        lock.unlock()
        guard !alreadyRunning else { return }
        queue.async { [weak self] in
            self?.run()
        }
    }

    func stop() {
        lock.lock()
        stopped = true
        let fd = socketFD
        socketFD = -1
        lock.unlock()
        if fd >= 0 {
            close(fd)
        }
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func run() {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return }
        lock.lock()
        socketFD = fd
        lock.unlock()

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = INADDR_ANY
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            close(fd)
            lock.lock()
            socketFD = -1
            lock.unlock()
            return
        }

        sendProbe(fd)
        var lastProbe = Date()

        var buffer = [UInt8](repeating: 0, count: 2048)
        while !isStopped {
            // Re-probe regularly: broadcast reception may be filtered on iOS
            // (multicast entitlement) while the PC's unicast answer is not.
            if Date().timeIntervalSince(lastProbe) >= 2.0 {
                lastProbe = Date()
                sendProbe(fd)
            }
            var sender = sockaddr_storage()
            var senderLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let count = withUnsafeMutablePointer(to: &sender) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &buffer, buffer.count, 0, $0, &senderLength)
                }
            }
            if count <= 0 { continue }
            let data = Data(buffer[0..<count])
            guard let serverPort = KixouBeaconListener.parse(data),
                  let host = KixouBeaconListener.host(from: sender) else { continue }
            onBeacon?(host, serverPort)
        }
        // `stop()` may already have closed the descriptor; only close it once.
        lock.lock()
        let shouldClose = socketFD == fd
        if shouldClose { socketFD = -1 }
        lock.unlock()
        if shouldClose { close(fd) }
    }

    private func sendProbe(_ fd: Int32) {
        for target in probeTargets {
            var address = in_addr()
            guard inet_pton(AF_INET, target, &address) == 1 else { continue }
            var destination = sockaddr_in()
            destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            destination.sin_family = sa_family_t(AF_INET)
            destination.sin_port = port.bigEndian
            destination.sin_addr = address
            _ = KixouBeaconListener.probe.withUnsafeBytes { raw in
                withUnsafePointer(to: &destination) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(fd, raw.baseAddress, raw.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }
    }

    static func parse(_ data: Data) -> Int? {
        guard let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            text.hasPrefix(prefix) else { return nil }
        let json = String(text.dropFirst(prefix.count))
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)),
              let body = object as? [String: Any],
              (body["service"] as? String)?.lowercased() == "kixou",
              let port = body["port"] as? Int,
              (1...65535).contains(port) else { return nil }
        return port
    }

    static func host(from storage: sockaddr_storage) -> String? {
        var storage = storage
        return withUnsafePointer(to: &storage) { pointer -> String? in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sock in
                guard sock.pointee.sa_family == sa_family_t(AF_INET) else { return nil }
                return sock.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin -> String? in
                    var addr = sin.pointee.sin_addr
                    var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    guard inet_ntop(AF_INET, &addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else {
                        return nil
                    }
                    return String(cString: buffer)
                }
            }
        }
    }
}
