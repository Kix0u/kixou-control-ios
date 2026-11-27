import Foundation
import Combine

struct TelemetrySnapshot: Codable {
    var profile: String?
    var cpu_temp_c: Double?
    var gpu_temp_c: Double?
    var cpu_power_w: Double?
    var gpu_power_w: Double?
    var hotspot_total_mbps: Double?
    var active_clients_count: Int?
}

struct HotspotEvent: Codable, Identifiable {
    var id: String { "\(timestamp)-\(type)-\(message)" }
    let timestamp: String
    let type: String
    let message: String
}

struct PingResult: Codable {
    let target: String
    let ok: Bool
    let latency_ms: Int?
}

struct DryRunCheck: Codable, Identifiable {
    var id: String { name }
    let name: String
    let ok: Bool
    let detail: String
}

struct DryRunResult: Codable {
    let ok: Bool
    let checks: [DryRunCheck]
}

struct EnergySavings: Codable {
    let current_w: Double
    let baseline_w: Double
    let saved_w: Double
    let saved_kwh_day: Double
    let saved_eur_day: Double
    let saved_eur_month: Double
}

@MainActor
final class KixouAPI: ObservableObject {
    @Published var serverHost: String {
        didSet { UserDefaults.standard.set(serverHost, forKey: "kixou_host") }
    }
    @Published var serverPort: String {
        didSet { UserDefaults.standard.set(serverPort, forKey: "kixou_port") }
    }
    @Published var snapshot = TelemetrySnapshot()
    @Published var events: [HotspotEvent] = []
    @Published var pingResult: PingResult?
    @Published var dryRun: DryRunResult?
    @Published var savings: EnergySavings?
    @Published var whitelist: [String] = []
    @Published var exportedConfigText: String?
    @Published var isConnected = false
    @Published var lastError: String?

    private var timer: Timer?

    init() {
        self.serverHost = UserDefaults.standard.string(forKey: "kixou_host") ?? "192.168.137.1"
        self.serverPort = UserDefaults.standard.string(forKey: "kixou_port") ?? "8080"
        startPolling()
    }

    var baseURL: String {
        "http://\(serverHost):\(serverPort)"
    }

    func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { await self?.refreshAll() }
        }
        Task { await refreshAll() }
    }

    func refreshAll() async {
        await fetchTelemetry()
        await fetchSavings()
    }

    func fetchTelemetry() async {
        guard let url = URL(string: "\(baseURL)/api/telemetry") else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let decoded = try JSONDecoder().decode(TelemetrySnapshot.self, from: data)
            self.snapshot = decoded
            self.isConnected = true
            self.lastError = nil
        } catch {
            self.isConnected = false
            self.lastError = error.localizedDescription
        }
    }

    func setProfile(_ profile: String) async {
        await postJSON(path: "/api/profile", body: ["profile": profile])
        await fetchTelemetry()
    }

    func emergencyShutdown() async {
        await postJSON(path: "/api/system/emergency-shutdown", body: [:])
    }

    func fetchHotspotEvents() async {
        guard let url = URL(string: "\(baseURL)/api/network/hotspot/events?limit=30") else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let decoded = try? JSONDecoder().decode([String: [HotspotEvent]].self, from: data) {
            self.events = decoded["events"] ?? []
        }
    }

    func runPing(target: String = "1.1.1.1") async {
        guard let url = URL(string: "\(baseURL)/api/network/ping?target=\(target)") else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let decoded = try? JSONDecoder().decode(PingResult.self, from: data) {
            self.pingResult = decoded
        }
    }

    func runRestoreDryRun() async {
        guard let url = URL(string: "\(baseURL)/api/system/restore-dryrun") else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let decoded = try? JSONDecoder().decode(DryRunResult.self, from: data) {
            self.dryRun = decoded
        }
    }

    func fetchSavings() async {
        guard let url = URL(string: "\(baseURL)/api/energy/savings?kwh_price=0.25") else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let decoded = try? JSONDecoder().decode(EnergySavings.self, from: data) {
            self.savings = decoded
        }
    }

    func fetchWhitelist() async {
        guard let url = URL(string: "\(baseURL)/api/network/hotspot/whitelist") else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let wl = obj["whitelist"] as? [String] {
            self.whitelist = wl
        }
    }

    func saveWhitelist(_ macs: [String]) async {
        await postJSON(path: "/api/network/hotspot/whitelist", body: ["whitelist": macs])
        await fetchWhitelist()
    }

    func exportConfig() async {
        guard let url = URL(string: "\(baseURL)/api/config/export") else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let text = String(data: data, encoding: .utf8) {
            self.exportedConfigText = text
        }
    }

    private func postJSON(path: String, body: [String: Any]) async {
        guard let url = URL(string: "\(baseURL)\(path)") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        _ = try? await URLSession.shared.data(for: req)
    }
}
