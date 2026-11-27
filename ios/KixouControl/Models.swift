import Foundation

struct TelemetrySnapshot: Codable {
    var profile: String?
    var cpu_temp_c: Double?
    var gpu_temp_c: Double?
    var cpu_power_w: Double?
    var gpu_power_w: Double?
    var cpu_usage_pct: Double?
    var ram_used_gb: Double?
    var ram_total_gb: Double?
    var hotspot_total_mbps: Double?
    var active_clients_count: Int?
}

struct HotspotClient: Codable, Identifiable {
    var id: String { mac ?? ip ?? UUID().uuidString }
    let ip: String?
    let mac: String?
    let hostname: String?
}

struct HotspotInfo: Codable {
    var state: String?
    var ssid: String?
    var passphrase: String?
    var ip: String?
    var clients: [HotspotClient]?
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

struct ProcessItem: Codable, Identifiable {
    var id: Int { pid }
    let pid: Int
    let name: String
    let cpu_percent: Double?
    let memory_mb: Double?
}

struct RemoteAppItem: Codable, Identifiable {
    let id: String
    let name: String
    let running: Bool?
}

struct NightStatus: Codable {
    let active: Bool?
    let enabled: Bool?
}

struct DropzoneFile: Codable, Identifiable {
    var id: String { name }
    let name: String
    let size_bytes: Int?
}

struct SceneItem: Codable, Identifiable {
    let id: String
    let name: String
    let description: String?
}

struct QosStatus: Codable {
    let vip_mode: Bool?
    let game_throttling: Bool?
    let updates_paused: Bool?
    let hotspot_mbps: Double?
    let pc_mbps: Double?
}

struct WatchdogStatus: Codable {
    let running: Bool?
    let cpu_threshold_c: Double?
    let gpu_threshold_c: Double?
    let events: [String]?
}

struct WifiDevice: Codable, Identifiable {
    var id: String { mac ?? ip ?? UUID().uuidString }
    let ip: String?
    let mac: String?
    let hostname: String?
    let trusted: Bool?
    let blocked: Bool?
}

struct AutomationRule: Codable, Identifiable {
    let id: String
    let name: String
    let enabled: Bool?
}
