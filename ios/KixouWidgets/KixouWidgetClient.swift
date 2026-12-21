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

    struct Memory: Decodable {
        var percent: Double?
    }

    struct Peripherals: Decodable {
        var audioMuted: Bool?
        var screenOff: Bool?
    }

    struct Network: Decodable {
        var activeClientsCount: Int?
    }

    var profile: String?
    var nightMode: Bool?
    var cpu: CPU?
    var gpu: GPU?
    var power: Power?
    var memory: Memory?
    var peripherals: Peripherals?
    var network: Network?

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()
}

struct KixouWidgetScene: Decodable, Identifiable {
    var id: String
    var name: String
    var icon: String?
    var color: String?
    var builtin: Bool?

    var symbol: String { (icon?.isEmpty == false) ? icon! : "sparkles" }
}

struct KixouWidgetScenes: Decodable {
    var scenes: [KixouWidgetScene] = []
}

enum KixouWidgetClient {
    /// Fetches the live snapshot with the shared token.
    static func fetch(host: String, port: String, token: String, useHTTPS: Bool) async throws -> KixouWidgetSnapshot {
        let data = try await request("/api/telemetry", host: host, port: port, token: token, useHTTPS: useHTTPS)
        return try KixouWidgetSnapshot.decoder.decode(KixouWidgetSnapshot.self, from: data)
    }

    /// Fetches the saved scenes so the widget can offer one-tap macros.
    static func fetchScenes(host: String, port: String, token: String, useHTTPS: Bool) async throws -> [KixouWidgetScene] {
        let data = try await request("/api/scenes", host: host, port: port, token: token, useHTTPS: useHTTPS)
        return try KixouWidgetSnapshot.decoder.decode(KixouWidgetScenes.self, from: data).scenes
    }

    private static func request(_ path: String, host: String, port: String,
                                token: String, useHTTPS: Bool) async throws -> Data {
        let base = KixouShared.baseURL(host: host, port: port, useHTTPS: useHTTPS)
        guard !host.isEmpty, let url = URL(string: base + path) else {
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
        return data
    }
}
