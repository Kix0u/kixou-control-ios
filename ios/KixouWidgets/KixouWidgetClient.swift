import Foundation

/// Subset of `/api/telemetry` needed by the widget.
struct KixouWidgetSnapshot: Decodable {
    struct CPU: Decodable {
        var totalUsagePct: Double?
        var packageTempC: Double?
    }

    struct GPU: Decodable {
        var coreTempC: Double?
        var utilizationPct: Double?
    }

    struct Power: Decodable {
        var totalWallWatts: Double?
    }

    struct Network: Decodable {
        var activeClientsCount: Int?
    }

    var profile: String?
    var nightMode: Bool?
    var cpu: CPU?
    var gpu: GPU?
    var power: Power?
    var network: Network?

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()
}

enum KixouWidgetClient {
    /// Fetches the live snapshot with the shared token.
    static func fetch(host: String, port: String, token: String, useHTTPS: Bool) async throws -> KixouWidgetSnapshot {
        let base = KixouShared.baseURL(host: host, port: port, useHTTPS: useHTTPS)
        guard !host.isEmpty, let url = URL(string: base + "/api/telemetry") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if !token.isEmpty {
            request.setValue(token, forHTTPHeaderField: "X-Kixou-Token")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return try KixouWidgetSnapshot.decoder.decode(KixouWidgetSnapshot.self, from: data)
    }
}
