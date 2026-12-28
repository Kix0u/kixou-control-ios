import Foundation

// MARK: - Local smart plug

/// Answer of `GET/POST /api/power/meter`.
///
/// ``state`` is `disabled`, `waiting`, `ok` or `offline`. A reading older than
/// the backend threshold is dropped, so ``watts`` being present means the value
/// is fresh enough to replace the estimate.
struct PowerMeterStatus: Decodable {
    var enabled: Bool?
    var configured: Bool?
    var driver: String?
    var host: String?
    var username: String?
    var hasPassword: Bool?
    var state: String?
    var watts: Double?
    var voltage: Double?
    var totalKwh: Double?
    var measuredAt: Double?
    var ageSeconds: Double?
    var error: String?

    var isLive: Bool { state == "ok" && watts != nil }

    var stateLabel: String {
        switch (state ?? "disabled").lowercased() {
        case "ok": return T("Connectée")
        case "waiting": return T("En attente")
        case "offline": return "Injoignable"
        default: return T("Désactivée")
        }
    }

    var tone: KixouTone {
        switch (state ?? "disabled").lowercased() {
        case "ok": return .green
        case "waiting": return .yellow
        case "offline": return .red
        default: return .neutral
        }
    }

    var driverLabel: String {
        (driver ?? "").lowercased() == "shelly" ? "Shelly" : "Tasmota"
    }
}

struct PowerMeterTestResult: Decodable {
    var ok: Bool?
    var watts: Double?
    var error: String?
}

/// Light block carried by the live telemetry snapshot.
struct PowerMeterSnapshot: Decodable {
    var enabled: Bool?
    var state: String?
    var watts: Double?
    var ageSeconds: Double?

    var measured: Bool { (state ?? "") == "ok" && watts != nil }
}

// MARK: - Target wall power

struct PowerTargetStatus: Decodable {
    var enabled: Bool?
    var targetWatts: Double?
    var hysteresisWatts: Double?
    var profile: String?
    var ladder: [String] = []
    var rung: Int?
    var minRung: Bool?
    var currentW: Double?
    var lastStep: String?
    var lastChange: Double?
    var reason: String?
    var blockedBy: String?

    /// Human explanation of why the regulator is idle, if it is.
    var blockedLabel: String? {
        switch (blockedBy ?? "").lowercased() {
        case "night_mode": return T("Mode nuit actif : la régulation laisse la main.")
        case "thermal_clamp": return T("Protection thermique active : la régulation attend.")
        default: return nil
        }
    }

    var reasonLabel: String? {
        (reason ?? "").lowercased() == "no_measurement"
            ? T("Aucune mesure fraîche : branche une prise ou attends le prochain relevé.")
            : nil
    }
}

/// Light block carried by the live telemetry snapshot.
struct PowerTargetSnapshot: Decodable {
    var enabled: Bool?
    var targetWatts: Double?
    var hysteresisWatts: Double?
    var rung: Int?
    var reason: String?
    var lastStep: String?
}

// MARK: - Energy per application

struct AppEnergyRow: Decodable, Identifiable {
    var name: String
    var wh: Double?
    var sharePct: Double?
    var cpuW: Double?
    var gpuW: Double?

    var id: String { name }
}

struct AppEnergyReport: Decodable {
    var date: String?
    var samples: Int?
    var windowHours: Double?
    var totalWh: Double?
    var apps: [AppEnergyRow] = []
}

// MARK: - Monthly report

struct MonthlyReportPoint: Decodable, Identifiable {
    var date: String
    var kwh: Double?
    var avgW: Double?
    var peakW: Double?

    var id: String { date }
}

struct MonthlyReportProfile: Decodable, Identifiable {
    var profile: String
    var samples: Int?
    var avgW: Double?
    var peakW: Double?

    var id: String { profile }

    var title: String {
        switch profile {
        case "SUPREME_ECO": return T("Suprême")
        case "ULTRA_ECO": return T("Ultra éco")
        case "LIGHT_ECO": return T("Light éco")
        case "STOCK_GAMING", "STOCK": return "Stock"
        default: return profile
        }
    }
}

struct MonthlyReport: Decodable {
    var days: Int?
    var since: Int?
    var kwh: Double?
    var costEur: Double?
    var co2Kg: Double?
    var avgW: Double?
    var peakW: Double?
    var samples: Int?
    var tariffEurKwh: Double?
    var co2GPerKwh: Double?
    var series: [MonthlyReportPoint] = []
    var profiles: [MonthlyReportProfile] = []
}

// MARK: - Audit log

/// Loose JSON value so an audit entry never fails to decode: `before` and
/// `after` are a profile name, a number, a whole config object or null.
enum KixouJSONValue: Decodable, Hashable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: KixouJSONValue])
    case array([KixouJSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: KixouJSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([KixouJSONValue].self) {
            self = .array(value)
        } else {
            self = .null
        }
    }

    var display: String {
        switch self {
        case .string(let value):
            return value
        case .number(let value):
            guard value.isFinite else { return String(value) }
            if value == value.rounded() {
                // Int(Double) traps outside its range (e.g. a wild 1e30 value).
                return abs(value) < 9e15 ? String(Int(value)) : String(format: "%.0f", value)
            }
            return String(format: "%.2f", value)
        case .bool(let value):
            return value ? T("oui") : T("non")
        case .null:
            return "—"
        case .array(let values):
            return values.map(\.display).joined(separator: ", ")
        case .object(let values):
            return values.keys.sorted()
                .compactMap { key in values[key].map { "\(key): \($0.display)" } }
                .joined(separator: ", ")
        }
    }
}

struct AuditEntry: Decodable, Identifiable {
    var ts: Double?
    var source: String?
    var action: String?
    var detail: String?
    var before: KixouJSONValue?
    var after: KixouJSONValue?

    var id: String { "\(ts ?? 0)-\(source ?? "")-\(action ?? "")-\(detail ?? "")" }

    var sourceLabel: String {
        switch (source ?? "engine").lowercased() {
        case "dashboard": return "Dashboard"
        case "regulator": return T("Régulateur")
        case "tui": return "Terminal"
        case "automation": return T("Automatisation")
        case "watchdog": return "Watchdog"
        case "boot": return T("Démarrage")
        default: return "Moteur"
        }
    }

    var transition: String? {
        guard let before, let after else { return nil }
        let left = before.display
        let right = after.display
        guard left != right else { return nil }
        return "\(left) → \(right)"
    }
}

struct AuditResponse: Decodable {
    var entries: [AuditEntry] = []
}
