import Foundation
import Combine

/// Zero-config server discovery over Bonjour (`_http._tcp`).
///
/// The backend already advertises `kixou.local`, so the app can find the PC
/// without the user typing an IP address.
final class KixouDiscovery: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    struct Found: Identifiable, Equatable {
        let name: String
        let host: String
        let port: Int
        var id: String { "\(host):\(port)" }
    }

    @Published var services: [Found] = []
    @Published var isSearching = false

    private var browser: NetServiceBrowser?

    func start() {
        stop()
        services = []
        isSearching = true
        let browser = NetServiceBrowser()
        browser.delegate = self
        browser.searchForServices(ofType: "_http._tcp.", inDomain: "local.")
        self.browser = browser
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            self?.isSearching = false
        }
    }

    func stop() {
        browser?.stop()
        browser = nil
        isSearching = false
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        service.delegate = self
        service.resolve(withTimeout: 4)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let host = sender.hostName else { return }
        let clean = host.hasSuffix(".") ? String(host.dropLast()) : host
        let found = Found(name: sender.name, host: clean, port: sender.port)
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.services.contains(where: { $0.id == found.id }) else { return }
            self.services.append(found)
        }
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        // Ignore services that cannot be resolved (printers, TVs, ...).
    }
}
