import Foundation

// MARK: - Valeurs flexibles

/// The backend sends booleans, strings or numbers depending on the tweak kind.
enum TweakValue: Decodable, Equatable {
    case bool(Bool)
    case int(Int)
    case text(String)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(String.self) {
            self = .text(value)
        } else {
            self = .text("")
        }
    }

    var boolValue: Bool {
        switch self {
        case .bool(let value): return value
        case .int(let value): return value != 0
        case .text(let value): return value == "1" || value.lowercased() == "true"
        }
    }

    var textValue: String {
        switch self {
        case .bool(let value): return value ? "1" : "0"
        case .int(let value): return String(value)
        case .text(let value): return value
        }
    }

    /// JSON-compatible payload for POST /api/tweaks/apply.
    var payload: Any {
        switch self {
        case .bool(let value): return value
        case .int(let value): return value
        case .text(let value): return value
        }
    }
}

// MARK: - Catalogue (GET /api/tweaks, POST /api/tweaks/apply|revert|restore)

struct TweakSection: Decodable, Identifiable, Equatable {
    var id: String
    var title: String
}

struct TweakOption: Decodable, Identifiable, Equatable {
    var id: String
    var label: String
    var detail: String?
}

struct TweakItem: Decodable, Identifiable, Equatable {
    var id: String
    var section: String
    var title: String
    var detail: String
    var kind: String
    var value: TweakValue?
    var modified: Bool?
    var needsExplorer: Bool?
    var requiresAdmin: Bool?
    var options: [TweakOption]?
    var maxLength: Int?
    var placeholder: String?
}

struct TweaksSnapshot: Decodable, Equatable {
    var available: Bool?
    var sections: [TweakSection]?
    var tweaks: [TweakItem]?
    var modifiedCount: Int?
    var backupCount: Int?
    var hasBackup: Bool?
    var needsExplorerRestart: Bool?
    var explorerRestartAvailable: Bool?
    var adminHint: String?

    var isAvailable: Bool { available != false }
    var items: [TweakItem] { tweaks ?? [] }
    var sectionList: [TweakSection] { sections ?? [] }
    var changed: Int { modifiedCount ?? items.filter { $0.modified == true }.count }
    var saved: Int { backupCount ?? 0 }
}

// MARK: - Résolution d'écran

struct TweakDisplayMode: Decodable, Equatable, Identifiable {
    var width: Int
    var height: Int
    var refresh: Int?

    var id: String { "\(width)x\(height)" }
    var label: String { "\(width) × \(height)" }
    var detail: String { "\(refresh ?? 0) Hz" }
}

struct TweakDisplayStatus: Decodable, Equatable {
    var available: Bool?
    var current: TweakDisplayMode?
    var modes: [TweakDisplayMode]?
    var original: TweakDisplayMode?
    var modified: Bool?

    var isAvailable: Bool { available != false }
    var isModified: Bool { modified == true }
    var modeList: [TweakDisplayMode] { modes ?? [] }
}

// MARK: - Services (daemons)

struct TweakServiceItem: Decodable, Identifiable, Equatable {
    var name: String
    var title: String
    var detail: String
    var group: String?
    var status: String?
    var running: Bool?

    var id: String { name }
    var isRunning: Bool { running == true }
    var groupName: String { (group?.isEmpty == false ? group : nil) ?? "Autres" }
}

struct TweakServicesStatus: Decodable, Equatable {
    var ok: Bool?
    var available: Bool?
    var services: [TweakServiceItem]?
    var error: String?
}

// MARK: - Caches et plantages

struct TweakCacheTarget: Decodable, Identifiable, Equatable {
    var id: String
    var title: String
    var detail: String
    var bytes: Int?
    var files: Int?
    var available: Bool?
}

struct TweakCacheStatus: Decodable, Equatable {
    var ok: Bool?
    var available: Bool?
    var targets: [TweakCacheTarget]?
    var totalBytes: Int?
    var totalFiles: Int?
    var freedBytes: Int?
    var deletedFiles: Int?
    var skipped: Int?

    var targetList: [TweakCacheTarget] { targets ?? [] }
}

struct TweakCrashItem: Decodable, Identifiable, Equatable {
    var app: String?
    var kind: String?
    var timestamp: Double?
    var time: String?

    var id: String { "\(timestamp ?? 0)-\(app ?? "")-\(kind ?? "")" }
}

struct TweakCrashStatus: Decodable, Equatable {
    var available: Bool?
    var items: [TweakCrashItem]?
}
