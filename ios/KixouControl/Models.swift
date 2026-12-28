import Foundation

// MARK: - Telemetry

struct TelemetrySnapshot: Decodable {
    var timestamp: Double?
    var type: String?
    var profile: String?
    var power: PowerMetrics?
    var cpu: CPUMetrics?
    var gpu: GPUMetrics?
    var memory: MemoryMetrics?
    var storage: StorageMetrics?
    var network: NetworkMetrics?
    var peripherals: PeripheralStatus?
    var gpuLocked: Bool?
    var secondaryNicsDisabled: Bool?
    var nightMode: Bool?
    var watchdogAlert: WatchdogAlert?
    var watchdogEventCount: Int?
    var qosEnabled: Bool?
    var qos: QoSLive?
    var endpoints: EndpointContext?
    var server: ServerInfo?
    var automationEnabled: Bool?
    var alertsEnabled: Bool?
    /// Wall power source: a local plug measurement or the CPU + GPU estimate.
    var powerMeter: PowerMeterSnapshot?
    var powerTarget: PowerTargetSnapshot?
}

struct PowerMetrics: Decodable {
    var totalWallWatts: Double?
    var cpuPackageWatts: Double?
    var cpuCoreWatts: Double?
    var cpuSocWatts: Double?
    var gpuBoardWatts: Double?
    var miscPlatformWatts: Double?
    var cumulativeWhSaved: Double?
    var lifetimeWhSaved: Double?
    var baselineWatts: Double?
    /// "meter" when a local smart plug measured this value, "estimate" otherwise.
    var source: String?
    var measuredWatts: Double?

    var isMeasured: Bool { (source ?? "estimate") == "meter" }
}

struct CPUMetrics: Decodable {
    var model: String?
    var totalUsagePct: Double?
    var vcoreVolts: Double?
    var packageTempC: Double?
    var ccd0TempC: Double?
    var ccd1TempC: Double?
    var fanRpm: Double?
    var avgFrequencyMhz: Double?
    var parkedThreadsCount: Int?
    var activeThreadsCount: Int?
    var threads: [ThreadMetric] = []
}

struct ThreadMetric: Decodable, Identifiable {
    var threadId: Int
    var ccd: Int?
    var usagePct: Double?
    var frequencyMhz: Double?
    var frequencyHz: Double?
    var isParked: Bool?

    var id: Int { threadId }
    var displayFrequency: Double { frequencyMhz ?? frequencyHz ?? 0 }
}

struct GPUMetrics: Decodable {
    var model: String?
    var coreTempC: Double?
    var hotspotTempC: Double?
    var vramTempC: Double?
    var coreClockMhz: Double?
    var memoryClockMhz: Double?
    var pstate: String?
    var fanSpeedPct: Double?
    var fanRpm: Double?
    var powerWatts: Double?
    var powerLimitWatts: Double?
    var utilizationPct: Double?
    var memoryControllerPct: Double?
    var busInterfacePct: Double?
    var vramUsedMb: Double?
    var vramTotalMb: Double?
    var vramFreeMb: Double?
    var vramPercent: Double?
    var pcieGen: Int?
    var pcieWidth: Int?
    var driverVersion: String?
}

struct MemoryMetrics: Decodable {
    var totalMb: Double?
    var usedMb: Double?
    var availableMb: Double?
    var percent: Double?
    var swapTotalMb: Double?
    var swapUsedMb: Double?
    var swapPercent: Double?
}

struct StorageMetrics: Decodable {
    var nvmeTempC: Double?
    var readMbps: Double?
    var writeMbps: Double?
}

struct NetworkMetrics: Decodable {
    var upstreamInterface: String?
    var upstreamRxMbps: Double?
    var upstreamTxMbps: Double?
    var hotspotInterface: String?
    var hotspotRxMbps: Double?
    var hotspotTxMbps: Double?
    var hotspotTotalMbps: Double?
    var hotspotStatus: String?
    var activeClientsCount: Int?
}

struct PeripheralStatus: Decodable {
    var hardLockScreen: Bool?
    var mouseMode1Blocked: Bool?
    var keyboardMode1Blocked: Bool?
    var mouseMode2Cut: Bool?
    var keyboardMode2Cut: Bool?
    var bluetoothDisabled: Bool?
    var webcamDisabled: Bool?
    var audioMuted: Bool?
    var screenOff: Bool?
    var rgbBlackout: Bool?
    var refreshRate60hz: Bool?
    var powerButtonLocked: Bool?
    var chassisLedOff: Bool?
}

struct WatchdogAlert: Decodable {
    var level: String?
    var message: String?
}

struct QoSLive: Decodable {
    var enabled: Bool?
    var cap: String?
    var wuPaused: Bool?
    var hotspotMbps: Double?
    var pcMbps: Double?
    var totalMbps: Double?
}

struct EndpointContext: Decodable {
    var lanIp: String?
    var hotspotIp: String?
    var ethernetMac: String?
    var wolBroadcast: String?
    var networkCategory: String?
    var networkMode: String?
}

struct ServerInfo: Decodable {
    var version: String?
}

// MARK: - Bootstrap / status

struct BootstrapPayload: Decodable {
    var profile: String?
    var peripherals: PeripheralStatus?
    var gpuLocked: Bool?
    var secondaryNicsDisabled: Bool?
    var night: NightStatus?
    var watchdog: WatchdogStatus?
    var qos: QoSStatus?
    var hotspot: HotspotInfo?
    var network: EndpointContext?
    var scenes: [KixouScene] = []
    var push: ApnsStatus?
    var version: String?
}

struct HealthPayload: Decodable {
    var status: String?
    var service: String?
    var timestamp: Double?
    var profile: String?
    var nightMode: Bool?
    var version: String?
}

struct AuthStatus: Decodable {
    var authRequired: Bool?
    var paired: Bool?
}

// MARK: - Hotspot

struct HotspotClient: Decodable, Identifiable {
    var ip: String?
    var mac: String?
    var hostname: String?
    var type: String?

    var id: String { (mac ?? ip ?? UUID().uuidString).lowercased() }
}

struct HotspotInfo: Decodable {
    var status: String?
    var state: String?
    var ssid: String?
    var passphrase: String?
    var band: String?
    var bandCode: Int?
    var clients: [HotspotClient] = []
    var clientCount: Int?
    var ip: String?
    var gateway: String?
}

struct HotspotShare: Decodable, Identifiable {
    var available: Bool?
    var reason: String?
    var ssid: String
    var passphrase: String
    var security: String?
    var band: String?
    var payload: String?

    var id: String { "\(ssid)-\(payload ?? "")" }
}

struct DropzoneShare: Decodable {
    var status: String?
    var filename: String
    var path: String
    var expiresAt: Int
    var expiresIn: Int
    var size: Int?
}

struct HotspotEvent: Decodable, Identifiable {
    var timestamp: String?
    var type: String?
    var message: String?

    var id: String { "\(timestamp ?? "")-\(type ?? "")-\(message ?? "")" }
}

struct HotspotWhitelistResponse: Decodable {
    var whitelist: [String] = []
    var clients: [HotspotClient] = []
    var unknownClients: [HotspotClient] = []
}

struct BboxResult: Decodable {
    var status: String?
    var ssid: String?
    var passphrase: String?
    var band: String?
}

struct NetworkEndpoints: Decodable {
    var status: String?
    var lanIp: String?
    var hotspotIp: String?
    var lanUrl: String?
    var hotspotUrl: String?
    var mdnsUrl: String?
    var mac: String?
    var wolBroadcast: String?
    var wolReady: Bool?
    var category: String?
    var mode: String?
}

struct NetworkModeResult: Decodable {
    var status: String?
    var code: String?
    var message: String?
    var mode: String?
    var lanUrl: String?
    var clientIp: String?
    var lanIp: String?
}

struct HotspotEventsResponse: Decodable {
    var events: [HotspotEvent] = []
}

struct PingResult: Decodable {
    var target: String?
    var ok: Bool?
    var latencyMs: Int?
    var error: String?
}

struct ClipboardResponse: Decodable {
    var text: String?
}

struct SimpleStatus: Decodable {
    var status: String?
    var error: String?
}

// MARK: - QoS

struct QoSStatus: Decodable {
    var qosEnabled: Bool?
    var activeProfile: String?
    var capPreset: String?
    var updatesPaused: Bool?
    var wuPaused: Bool?
    var hotspotMbps: Double?
    var pcTotalMbps: Double?
    var totalWanMbps: Double?
}

// MARK: - Wi-Fi security

struct WifiClient: Decodable, Identifiable {
    var ip: String?
    var mac: String?
    var vendor: String?
    var name: String?
    var status: String?
    var firstSeen: String?
    var isActive: Bool?

    var id: String { (mac ?? ip ?? UUID().uuidString).lowercased() }
}

struct WifiSecurityOverview: Decodable {
    var strictWhitelistMode: Bool?
    var activeClients: [WifiClient] = []
    var clientCount: Int?
    var unknownCount: Int?
    var blockedCount: Int?
    var hasIntruderAlert: Bool?
    var alertMessage: String?
    var allKnownDevices: [WifiClient] = []
}

// MARK: - Automation

struct AutomationIdleRule: Decodable {
    var enabled: Bool?
    var minutes: Double?
    var profile: String?
}

struct AutomationEmptyRule: Decodable {
    var enabled: Bool?
    var minutes: Double?
    var screenOff: Bool?
    var profile: String?
}

struct AutomationRules: Decodable {
    var enabled: Bool?
    var returnWake: Bool?
    var idle: AutomationIdleRule?
    var emptyHotspot: AutomationEmptyRule?
}

// MARK: - Hardware limits

struct GpuLimits: Decodable {
    var minWatts: Double?
    var maxWatts: Double?
    var defaultWatts: Double?
    var currentWatts: Double?
    var configuredWatts: Double?
    var active: Bool?
}

struct CpuLimits: Decodable {
    var maxPercent: Double?
    var configuredPercent: Double?
    var boostEnabled: Bool?
    var configuredBoost: Bool?
}

struct HardwareLimitsStatus: Decodable {
    var gpu: GpuLimits?
    var cpu: CpuLimits?
}

// MARK: - Watchdog

struct WatchdogConfig: Decodable {
    var enabled: Bool?
    var warnCpuC: Double?
    var warnGpuC: Double?
    var critCpuC: Double?
    var critGpuC: Double?
    var shutdownCpuC: Double?
    var shutdownGpuC: Double?
    var autoKillRunaway: Bool?
    var runawayThresholdPct: Double?
    var runawayDurationSec: Double?
}

struct WatchdogEvent: Decodable, Identifiable {
    var timestamp: Double?
    var formattedTime: String?
    var type: String?
    var severity: String?
    var message: String?

    var id: String { "\(timestamp ?? 0)-\(type ?? "")-\(message ?? "")" }
}

struct WatchdogStatus: Decodable {
    var config: WatchdogConfig?
    var activeAlert: WatchdogAlert?
    var eventCount: Int?
    var recentEvents: [WatchdogEvent] = []
}

// MARK: - Night mode

struct NightConfig: Decodable {
    var scheduleEnabled: Bool?
    var startTime: String?
    var endTime: String?
    var restoreMode: String?
}

struct NightStatus: Decodable {
    var isNightMode: Bool?
    var isNightModeActive: Bool?
    var manualOverride: Bool?
    var scheduleEnabled: Bool?
    var startTime: String?
    var endTime: String?
    var restoreMode: String?
    var config: NightConfig?
}

// MARK: - Screen / input

struct ScreenMonitor: Decodable, Identifiable {
    var left: Double?
    var top: Double?
    var width: Double?
    var height: Double?

    var id: String { "\(left ?? 0)-\(top ?? 0)-\(width ?? 0)-\(height ?? 0)" }
    var label: String { "\(Int(width ?? 0))×\(Int(height ?? 0))" }
}

struct MonitorsResponse: Decodable {
    var monitors: [ScreenMonitor] = []
}

// MARK: - Scenes

struct SceneActions: Codable, Hashable {
    var profile: String?
    var nightMode: Bool?
    var screenOn: Bool?
    var brightness: Int?
    var volume: Int?
    var rgbBlackout: Bool?
    var chassisLedOff: Bool?
    var powerButtonLock: Bool?
    var audioMute: Bool?
    var bluetoothOff: Bool?
    var webcamOff: Bool?
    var qosCap: String?
    var qosVip: Bool?
    var pauseUpdates: Bool?

    var summary: String {
        var parts: [String] = []
        if let profile {
            switch profile {
            case "SUPREME_ECO": parts.append(T("SUPRÊME"))
            case "ULTRA_ECO": parts.append("ULTRA-ECO")
            case "LIGHT_ECO": parts.append("LIGHT-ECO")
            default: parts.append("STOCK")
            }
        }
        if nightMode == true { parts.append(T("nuit")) }
        if screenOn == false { parts.append(T("écran off")) }
        if rgbBlackout == true { parts.append("RGB off") }
        if let qosCap, qosCap != "uncapped" { parts.append(qosCap) }
        return parts.isEmpty ? T("Actions personnalisées") : parts.joined(separator: " · ")
    }
}

struct KixouScene: Decodable, Identifiable, Hashable {
    var id: String
    var name: String
    var icon: String?
    var color: String?
    var builtin: Bool?
    var actions: SceneActions = SceneActions()

    var symbol: String { icon?.nilIfEmpty ?? "sparkles" }
    var tone: KixouTone {
        switch (color ?? "cyan").lowercased() {
        case "green": return .green
        case "orange": return .orange
        case "purple": return .purple
        case "red": return .red
        case "yellow": return .yellow
        default: return .cyan
        }
    }
}

struct ScenesResponse: Decodable {
    var scenes: [KixouScene] = []
}

struct SceneMutationResponse: Decodable {
    var status: String?
    var scene: KixouScene?
    var scenes: [KixouScene] = []
}

// MARK: - Native push (APNs)

struct ApnsDeviceSummary: Decodable, Hashable {
    var platform: String?
    var environment: String?
    var tokenSuffix: String?
}

struct ApnsStatus: Decodable, Hashable {
    var configured: Bool = false
    var environment: String?
    var topic: String?
    var deviceCount: Int = 0
    var devices: [ApnsDeviceSummary] = []
}

struct ApnsRegistrationResponse: Decodable {
    var status: String?
    var deviceCount: Int?
}

// MARK: - Apps / processes / terminal

struct RemoteAppItem: Decodable, Identifiable {
    var id: String
    var name: String
    var icon: String?
    var processName: String?
    var isRunning: Bool?
    var ramMb: Double?
    var pids: [Int] = []
    var isCustom: Bool?
}

struct AppsResponse: Decodable {
    var apps: [RemoteAppItem] = []
}

struct ProcessItem: Decodable, Identifiable {
    var pid: Int
    var name: String
    var cpuPercent: Double?
    var memoryMb: Double?
    var gpuPercent: Double?
    var vramMb: Double?
    var sharedGpuMb: Double?
    var threads: Int?
    var hasWindow: Bool?
    var uptimeSec: Int?
    var status: String?

    var id: Int { pid }
}

struct ProcessCPUUsage: Decodable {
    var percent: Double?
    var threads: Int?
    var physicalCores: Int?
    var frequencyMhz: Int?
    var model: String?
}

struct ProcessUsageSummary: Decodable {
    var cpu: ProcessCPUUsage?
    var memory: MemoryMetrics?
    var gpu: GPUMetrics?
    var processCount: Int?
}

struct ProcessesPayload: Decodable {
    var processes: [ProcessItem] = []
    var summary: ProcessUsageSummary?
}

struct TerminalResult: Decodable {
    var output: String?
    var cwd: String?
    var returncode: Int?
    var durationSec: Double?
}

// MARK: - Dropzone

struct DropzoneFile: Decodable, Identifiable {
    var name: String
    var filename: String?
    var sizeBytes: Int?
    var sizeMb: Double?
    var mtime: Double?
    var formattedTime: String?
    var mimeType: String?
    var modified: String?

    var id: String { name }
    var displayName: String { filename ?? name }
    var displaySize: String {
        if let mb = sizeMb, mb >= 1 { return String(format: "%.2f MB", mb) }
        return "\(max(0, (sizeBytes ?? 0) / 1024)) KB"
    }
    var displayDate: String { modified ?? formattedTime ?? "" }
}

struct DiskGuard: Decodable {
    var freeGb: Double?
    var totalGb: Double?
    var usedPct: Double?
    var canUpload: Bool?
    var thresholdGb: Double?
}

struct DropzoneResponse: Decodable {
    var files: [DropzoneFile] = []
    var guardInfo: DiskGuard?

    enum CodingKeys: String, CodingKey {
        case files
        case guardInfo = "guard"
    }
}

// MARK: - Energy

struct EnergyPoint: Decodable, Identifiable {
    var t: Int
    var kwh: Double?
    var avgW: Double?
    var peakW: Double?

    var id: Int { t }
    var date: Date { Date(timeIntervalSince1970: TimeInterval(t)) }
}

struct EnergyTotals: Decodable {
    var kwh: Double?
    var avgW: Double?
    var peakW: Double?
    var samples: Int?
    var costEur: Double?
}

struct EnergyConfig: Decodable {
    var tariffEurKwh: Double?
}

struct EnergySummary: Decodable {
    var range: String?
    var days: Int?
    var bucketSeconds: Int?
    var series: [EnergyPoint] = []
    var window: EnergyTotals?
    var today: EnergyTotals?
    var week: EnergyTotals?
    var tariffEurKwh: Double?
    var config: EnergyConfig?
}

struct EnergySavings: Decodable {
    var currentW: Double?
    var baselineW: Double?
    var savedW: Double?
    var savedKwhDay: Double?
    var savedEurDay: Double?
    var savedEurMonth: Double?
    var cumulativeWhSaved: Double?
    var lifetimeWhSaved: Double?
    var kwhPrice: Double?
}

/// Éco-score : pourcentage de la consommation stock économisé (0 à 100).
enum EcoScore {
    static func value(savedW: Double?, baselineW: Double?) -> Int {
        guard let savedW, let baselineW, baselineW > 0 else { return 0 }
        return max(0, min(100, Int((savedW / baselineW) * 100)))
    }
}

// MARK: - Alerts / HTTPS / diagnostics

struct AlertEvents: Decodable {
    var thermal: Bool?
    var intruder: Bool?
    var hotspot: Bool?
    var clientJoin: Bool?
    var boot: Bool?
}

struct PushStatus: Decodable {
    var subscriptions: Int?
    var publicKey: String?
}

struct AlertsConfig: Decodable {
    var enabled: Bool?
    var telegramToken: String?
    var telegramChat: String?
    var discordWebhook: String?
    var ntfyTopic: String?
    var ntfyServer: String?
    var events: AlertEvents?
    var push: PushStatus?
}

struct HttpsStatus: Decodable {
    var enabled: Bool?
    var port: Int?
    var lanUrl: String?
    var hotspotUrl: String?
    var mdnsUrl: String?
    var sans: [String] = []
    var expires: String?
    var needsRegeneration: Bool?
    var missingIps: [String] = []
    var caDownload: String?
}

struct DiagnosticDetail: Decodable, Identifiable {
    var name: String
    var status: String?
    var value: String?

    var id: String { "\(name)-\(value ?? "")" }
}

struct DiagnosticSuite: Decodable, Identifiable {
    var title: String?
    var status: String?
    var details: [DiagnosticDetail] = []

    // Stable id: a fresh UUID on every read broke ForEach identity.
    var id: String { title ?? details.first?.name ?? "suite" }
}

struct DiagnosticsReport: Decodable {
    var timestamp: Double?
    var formattedTime: String?
    var isAdmin: Bool?
    var verdict: String?
    var suites: [String: DiagnosticSuite] = [:]
}

struct DryRunCheck: Decodable, Identifiable {
    var name: String
    var ok: Bool
    var detail: String?

    var id: String { name }
}

struct DryRunResult: Decodable {
    var ok: Bool?
    var checks: [DryRunCheck] = []
}

// MARK: - Multi-server profiles / speed test

struct ServerProfile: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var host: String
    var port: String
    var useHTTPS: Bool
    /// Stored in the Keychain under ``api_token_<id>``, never in UserDefaults.
    var hasToken: Bool = false
}

struct SpeedTestResult: Equatable {
    var downloadMbps: Double
    var uploadMbps: Double
    var latencyMs: Double
    var payloadBytes: Int
    var date = Date()
}

// MARK: - UI models

struct ChartPoint: Identifiable {
    let id = UUID()
    let date: Date
    let value: Double
}

struct ToastMessage: Identifiable, Equatable {
    enum Tone: Equatable { case success, warning, error, info }
    let id = UUID()
    let text: String
    let tone: Tone
}

/// Cinq onglets de la coque Kixou. « Tweaks » est le module fusionné WorkSlop
/// + Erosion + GestaltX ; « Autre » ne garde que deux entrées (Control Center
/// et la sous-liste des outils PC). Chaque écran a une seule entrée.
enum KixouTab: String, CaseIterable, Identifiable {
    case home
    case apps
    case power
    case modules
    case autre

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Console"
        case .apps: return "Apps"
        case .power: return T("Puissance")
        case .modules: return "Tweaks"
        case .autre: return T("Autre")
        }
    }

    var icon: String {
        switch self {
        case .home: return "gauge.with.dots.needle.50percent"
        case .apps: return "square.grid.2x2"
        case .power: return "bolt"
        case .modules: return "wrench.and.screwdriver"
        case .autre: return "ellipsis.circle"
        }
    }
}
