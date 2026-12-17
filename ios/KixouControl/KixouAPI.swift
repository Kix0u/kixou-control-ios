import Foundation
import Combine
import UIKit
import UserNotifications
import WidgetKit

enum APIError: LocalizedError {
    case badURL
    case invalidResponse
    case server(String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "URL invalide"
        case .invalidResponse: return "Réponse invalide du serveur"
        case .server(let message): return message
        case .decoding(let message): return "Décodage impossible : \(message)"
        }
    }
}

/// Power profile applied automatically once a remote wake-up succeeds.
/// Raw values match the backend (`STOCK_GAMING`, `LIGHT_ECO`, `ULTRA_ECO`, `SUPREME_ECO`).
enum WakeProfile: String, CaseIterable, Identifiable {
    case keep = "KEEP"
    case stock = "STOCK_GAMING"
    case lightEco = "LIGHT_ECO"
    case ultraEco = "ULTRA_ECO"
    case supremeEco = "SUPREME_ECO"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keep: return "Ne rien changer"
        case .stock: return "Stock"
        case .lightEco: return "Light éco"
        case .ultraEco: return "Ultra éco"
        case .supremeEco: return "Suprême éco"
        }
    }

    var detail: String {
        switch self {
        case .keep: return "Le PC garde le profil restauré au démarrage."
        case .stock: return "Tous les cœurs et le GPU à pleine puissance."
        case .lightEco: return "Quelques threads parqués, GPU en stock."
        case .ultraEco: return "Threads parqués, GPU P8 et réseau bridé."
        case .supremeEco: return "1,2 GHz, 25 % de throttle, Bluetooth/webcam/RGB coupés."
        }
    }
}

/// Power profile applied automatically at every Windows boot.
/// Raw values match the backend (`STOCK_GAMING`, `LIGHT_ECO`, `ULTRA_ECO`, `SUPREME_ECO`).
enum BootProfile: String, CaseIterable, Identifiable {
    case stock = "STOCK_GAMING"
    case lightEco = "LIGHT_ECO"
    case ultraEco = "ULTRA_ECO"
    case supremeEco = "SUPREME_ECO"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .stock: return "Stock"
        case .lightEco: return "Light éco"
        case .ultraEco: return "Ultra éco"
        case .supremeEco: return "Suprême éco"
        }
    }

    var detail: String {
        switch self {
        case .stock: return "Chaque démarrage repart en stock, tous les cœurs disponibles."
        case .lightEco: return "Quelques threads parqués au démarrage, GPU en stock."
        case .ultraEco: return "Démarrage bridé : threads parqués, GPU P8 et réseau réduit."
        case .supremeEco: return "Démarrage minimal : 1,2 GHz, throttle 25 %, périphériques coupés."
        }
    }
}

@MainActor
final class KixouAPI: ObservableObject {
    // MARK: - Connection
    @Published var serverHost: String {
        didSet {
            UserDefaults.standard.set(serverHost, forKey: "kixou_host")
            if !serverHost.trimmingCharacters(in: .whitespaces).isEmpty {
                UserDefaults.standard.set(serverHost, forKey: "kixou_last_host")
            }
            syncSharedSettings()
        }
    }
    @Published var serverPort: String {
        didSet {
            UserDefaults.standard.set(serverPort, forKey: "kixou_port")
            if !serverPort.trimmingCharacters(in: .whitespaces).isEmpty {
                UserDefaults.standard.set(serverPort, forKey: "kixou_last_port")
            }
            syncSharedSettings()
        }
    }
    @Published var useHTTPS: Bool {
        didSet {
            UserDefaults.standard.set(useHTTPS, forKey: "kixou_https")
            syncSharedSettings()
        }
    }
    /// Shared secret required by the backend (stored in the Keychain).
    @Published var apiToken: String {
        didSet {
            KixouKeychain.set(apiToken, for: "api_token")
            syncSharedSettings()
        }
    }
    /// Set when the backend answers 401: the pairing screen must be opened.
    @Published var authRequired = false
    /// Last known Ethernet MAC and directed broadcast, persisted so the iPhone
    /// can wake the PC even when the backend is unreachable (PC fully off).
    @Published var wolMac: String {
        didSet { UserDefaults.standard.set(wolMac, forKey: "kixou_wol_mac") }
    }
    @Published var wolBroadcast: String {
        didSet { UserDefaults.standard.set(wolBroadcast, forKey: "kixou_wol_broadcast") }
    }
    /// Profile chosen for the next remote wake-up. Remembered across launches
    /// and mirrored on the PC so it survives the app being killed while the PC
    /// boots (the server applies it once, then resets to `KEEP`).
    @Published var wakeProfile: String {
        didSet {
            UserDefaults.standard.set(wakeProfile, forKey: "kixou_wake_profile")
            mirrorWakeProfileToServer()
        }
    }
    /// Profile applied at every Windows boot. Persisted locally and mirrored
    /// on the PC; fetched back on connect so web and iPhone stay in sync.
    @Published var bootProfile: String {
        didSet {
            UserDefaults.standard.set(bootProfile, forKey: "kixou_boot_profile")
            mirrorBootProfileToServer()
        }
    }
    @Published var wakeInProgress = false
    @Published var wakeProgress: String?
    /// Face ID / Touch ID gate for destructive actions.
    @Published var requireBiometrics: Bool {
        didSet { UserDefaults.standard.set(requireBiometrics, forKey: "kixou_biometrics") }
    }
    @Published var isConnected = false
    @Published var isSocketConnected = false
    @Published var isRefreshing = false
    @Published var lastError: String?
    @Published var toast: ToastMessage?

    // MARK: - Live data
    @Published var telemetry = TelemetrySnapshot()
    @Published var bootstrap = BootstrapPayload()
    @Published var savings: EnergySavings?

    // MARK: - Tab data
    @Published var night = NightStatus()
    @Published var watchdog = WatchdogStatus()
    @Published var limits = HardwareLimitsStatus()
    @Published var automation = AutomationRules()

    @Published var hotspotInfo = HotspotInfo()
    @Published var generatedBbox: BboxResult?
    @Published var hotspotEvents: [HotspotEvent] = []
    @Published var whitelist: [String] = []
    @Published var networkEndpoints = NetworkEndpoints()
    @Published var qos = QoSStatus()
    @Published var wifiSecurity = WifiSecurityOverview()
    @Published var pingResult: PingResult?

    @Published var monitors: [ScreenMonitor] = []
    @Published var screenImage: UIImage?
    @Published var isStreamingScreen = false
    @Published var screenStreamFPS: Double = 0
    /// True while frames come from HTTP polling instead of the WebSocket.
    @Published var screenFallbackActive = false
    /// Human-readable reason the live stream is not running (wrong token,
    /// server too old, capture failure…). Cleared on the next frame.
    @Published var screenStreamError: String?
    @Published var apps: [RemoteAppItem] = []
    @Published var processes: [ProcessItem] = []
    @Published var processSummary: ProcessUsageSummary?
    @Published var terminalOutput = "Kixou PowerShell prêt.\n"
    @Published var terminalCwd = "C:\\Users\\valki>"

    @Published var dropzoneFiles: [DropzoneFile] = []
    @Published var diskGuard: DiskGuard?
    @Published var clipboardText = ""
    @Published var isUploading = false
    @Published var uploadProgress: Double = 0
    @Published var uploadedFileName: String?
    @Published var shareURL: URL?

    @Published var energySummary: EnergySummary?
    @Published var energyConfig = EnergyConfig()
    @Published var alertsConfig: AlertsConfig?
    @Published var scenes: [KixouScene] = []
    @Published var apnsStatus = ApnsStatus()
    @Published var httpsStatus: HttpsStatus?
    @Published var diagnostics: DiagnosticsReport?
    @Published var dryRun: DryRunResult?
    @Published var exportedConfigText: String?

    // MARK: - Insights (plug, target, app energy, report, audit)
    @Published var powerMeter = PowerMeterStatus()
    @Published var powerTarget = PowerTargetStatus()
    @Published var appEnergy: AppEnergyReport?
    @Published var monthlyReport: MonthlyReport?
    @Published var auditEntries: [AuditEntry] = []

    // MARK: - Lean 4 studio
    @Published var leanStatus = LeanStatus()
    @Published var leanResult: LeanRunResult?
    @Published var leanRunning = false
    @Published var leanRunError: String?
    @Published var leanStatusError: String?

    // MARK: - Tweaks PC
    @Published var tweaks: TweaksSnapshot?
    @Published var tweaksError: String?
    @Published var tweaksBusy = false
    @Published var tweaksDisplay: TweakDisplayStatus?
    @Published var tweaksServices: [TweakServiceItem] = []
    @Published var tweaksCache: TweakCacheStatus?
    @Published var tweaksCrashes: [TweakCrashItem] = []
    @Published var tweaksCrashesAvailable = true

    // MARK: - iOS extras
    @Published var serverProfiles: [ServerProfile] = []
    @Published var activeProfileID: String?
    @Published var adaptiveQuality: Bool {
        didSet { UserDefaults.standard.set(adaptiveQuality, forKey: "kixou_adaptive_quality") }
    }
    @Published var pendingActionCount = 0
    @Published var speedTest: SpeedTestResult?
    @Published var terminalHistory: [String] = []
    @Published var terminalFavorites: [String] = []


    // MARK: - Chart history
    @Published var wallHistory: [ChartPoint] = []
    @Published var cpuPowerHistory: [ChartPoint] = []
    @Published var gpuPowerHistory: [ChartPoint] = []
    @Published var cpuTempHistory: [ChartPoint] = []
    @Published var gpuTempHistory: [ChartPoint] = []
    @Published var nvmeTempHistory: [ChartPoint] = []
    @Published var netRxHistory: [ChartPoint] = []
    @Published var netTxHistory: [ChartPoint] = []

    private var pollTask: Task<Void, Never>?
    private var socketTask: URLSessionWebSocketTask?
    private var socketReceiveTask: Task<Void, Never>?
    private var screenSocketTask: URLSessionWebSocketTask?
    private var screenSession: URLSession?
    private var screenReceiveTask: Task<Void, Never>?
    private var screenWatchdogTask: Task<Void, Never>?
    private var screenFallbackTask: Task<Void, Never>?
    private var screenLastFrameAt: Date?
    private var screenStreamConfig: (monitor: Int, quality: String, fps: Int) = (1, "medium", 8)
    private var screenFrameTimes: [Date] = []
    private var pushObserver: NSObjectProtocol?
    private var wakeTask: Task<Void, Never>?
    private var wakeGeneration = 0
    private var wakeBackgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var isRunning = false
    private var lastHistoryStamp: Double = 0
    private let maxPoints = 90
    private var decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()
    private var widgetReloadTask: Task<Void, Never>?
    private var lastQualityAdaptation = Date.distantPast
    private var stableHighFPS = 0
    private var queuedActions: [QueuedAction] = []

    private struct QueuedAction: Codable {
        var path: String
        var body: Data
        var label: String
    }


    init() {
        self.serverHost = UserDefaults.standard.string(forKey: "kixou_host") ?? "192.168.137.1"
        self.serverPort = UserDefaults.standard.string(forKey: "kixou_port") ?? "8080"
        self.useHTTPS = UserDefaults.standard.bool(forKey: "kixou_https")
        self.apiToken = KixouKeychain.string(for: "api_token") ?? ""
        self.wolMac = UserDefaults.standard.string(forKey: "kixou_wol_mac") ?? ""
        self.wolBroadcast = UserDefaults.standard.string(forKey: "kixou_wol_broadcast") ?? KixouWakeOnLAN.defaultBroadcast
        self.wakeProfile = UserDefaults.standard.string(forKey: "kixou_wake_profile") ?? WakeProfile.keep.rawValue
        self.bootProfile = UserDefaults.standard.string(forKey: "kixou_boot_profile") ?? BootProfile.stock.rawValue
        self.requireBiometrics = UserDefaults.standard.object(forKey: "kixou_biometrics") as? Bool ?? true
        self.adaptiveQuality = UserDefaults.standard.object(forKey: "kixou_adaptive_quality") as? Bool ?? true
        self.activeProfileID = UserDefaults.standard.string(forKey: "kixou_active_profile")
        self.terminalHistory = UserDefaults.standard.stringArray(forKey: "kixou_terminal_history") ?? []
        self.terminalFavorites = UserDefaults.standard.stringArray(forKey: "kixou_terminal_favorites") ?? []
        self.serverProfiles = KixouAPI.loadServerProfiles()
        self.queuedActions = KixouAPI.loadQueue()
        self.pendingActionCount = queuedActions.count
        KixouShared.save(host: serverHost, port: serverPort, token: apiToken, useHTTPS: useHTTPS)
        observePushToken()
    }

    // MARK: - Server profiles / offline queue persistence

    private static let profilesKey = "kixou_server_profiles"
    private static let queueKey = "kixou_offline_queue"

    private static func loadServerProfiles() -> [ServerProfile] {
        guard let data = UserDefaults.standard.data(forKey: profilesKey),
              let values = try? JSONDecoder().decode([ServerProfile].self, from: data) else { return [] }
        return values
    }

    private func persistServerProfiles() {
        if let data = try? JSONEncoder().encode(serverProfiles) {
            UserDefaults.standard.set(data, forKey: KixouAPI.profilesKey)
        }
    }

    private static func loadQueue() -> [QueuedAction] {
        guard let data = UserDefaults.standard.data(forKey: queueKey),
              let values = try? JSONDecoder().decode([QueuedAction].self, from: data) else { return [] }
        return values
    }

    private func persistQueue() {
        if let data = try? JSONEncoder().encode(queuedActions) {
            UserDefaults.standard.set(data, forKey: KixouAPI.queueKey)
        }
        pendingActionCount = queuedActions.count
    }


    /// Relays the APNs device token emitted by the app delegate to the backend.
    private func observePushToken() {
        pushObserver = NotificationCenter.default.addObserver(
            forName: .kixouPushToken,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let token = notification.object as? String else { return }
            UserDefaults.standard.set(token, forKey: "kixou_apns_token")
            Task { @MainActor in await self?.registerPushToken(token) }
        }
    }

    /// Mirrors the connection settings into the App Group so the widget can
    /// reach the PC, then refreshes the widget (debounced: the token field
    /// fires on every keystroke).
    private func syncSharedSettings() {
        KixouShared.save(host: serverHost, port: serverPort, token: apiToken, useHTTPS: useHTTPS)
        widgetReloadTask?.cancel()
        widgetReloadTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    // MARK: - URL helpers
    var baseURL: String {
        "\(useHTTPS ? "https" : "http")://\(serverHost):\(serverPort)"
    }

    var profile: String {
        telemetry.profile ?? bootstrap.profile ?? "STOCK_GAMING"
    }

    var isNightActive: Bool {
        telemetry.nightMode ?? night.isNightModeActive ?? night.isNightMode ?? false
    }

    /// True once a MAC was learned from the PC and remembered locally.
    var canWakePC: Bool {
        KixouWakeOnLAN.normalize(wolMac) != nil
    }

    var wakeProfileChoice: WakeProfile {
        WakeProfile(rawValue: wakeProfile) ?? .keep
    }

    var bootProfileChoice: BootProfile {
        BootProfile(rawValue: bootProfile) ?? .stock
    }

    var peripherals: PeripheralStatus {
        telemetry.peripherals ?? bootstrap.peripherals ?? PeripheralStatus()
    }

    var currentQoS: QoSLive? { telemetry.qos }

    func showToast(_ text: String, tone: ToastMessage.Tone = .info) {
        switch tone {
        case .success: KixouHaptics.success()
        case .warning: KixouHaptics.warning()
        case .error: KixouHaptics.error()
        case .info: break
        }
        let message = ToastMessage(text: text, tone: tone)
        toast = message
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if self?.toast?.id == message.id {
                self?.toast = nil
            }
        }
    }

    private func fail(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        lastError = message
        showToast(message, tone: .error)
    }

    /// Face ID / Touch ID confirmation for destructive actions.
    func confirmSensitive(_ reason: String) async -> Bool {
        guard requireBiometrics else { return true }
        let allowed = await KixouBiometrics.authenticate(reason: reason)
        if !allowed { showToast("Action annulée", tone: .warning) }
        return allowed
    }

    // MARK: - Live transport (WebSocket + HTTP fallback)
    func start() {
        guard !isRunning else { return }
        isRunning = true
        KixouNotifications.shared.requestAuthorization()
        connectSocket()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                // The WebSocket pushes telemetry every tick. Keep a slow HTTP
                // heartbeat as a safety net, and a fast one when the socket is down.
                if self?.isSocketConnected != true {
                    await self?.fetchTelemetry()
                }
                let delay: UInt64 = self?.isSocketConnected == true ? 10_000_000_000 : 2_500_000_000
                try? await Task.sleep(nanoseconds: delay)
            }
        }
        Task { await bootstrapAll() }
    }

    func stop() {
        isRunning = false
        pollTask?.cancel()
        pollTask = nil
        socketReceiveTask?.cancel()
        socketReceiveTask = nil
        socketTask?.cancel(with: .goingAway, reason: nil)
        socketTask = nil
        isSocketConnected = false
    }

    /// Restarts the live transport (WebSocket + bootstrap) and pulls a fresh
    /// telemetry snapshot. Bound to the "Reconnecter le flux" button in the
    /// connection settings; `isRefreshing` drives its spinner.
    func reconnect() async {
        isRefreshing = true
        defer { isRefreshing = false }
        stop()
        start()
        await fetchTelemetry()
    }

    /// Re-applies the current host/port/TLS/token choice without resetting app state.
    func applyServerSettings() {
        guard isRunning else { return }
        authRequired = false
        connectSocket()
    }

    // MARK: - Multi-server profiles

    /// Saves (or updates) the current connection as a named profile.
    func saveCurrentServerProfile(named name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let id = activeProfileID ?? UUID().uuidString
        let profile = ServerProfile(id: id, name: clean, host: serverHost,
                                    port: serverPort, useHTTPS: useHTTPS,
                                    hasToken: !apiToken.isEmpty)
        if let index = serverProfiles.firstIndex(where: { $0.id == id }) {
            serverProfiles[index] = profile
        } else {
            serverProfiles.append(profile)
        }
        KixouKeychain.set(apiToken, for: "api_token_\(id)")
        activeProfileID = id
        UserDefaults.standard.set(id, forKey: "kixou_active_profile")
        persistServerProfiles()
        showToast("Serveur « \(clean) » enregistré", tone: .success)
    }

    func activateServerProfile(_ profile: ServerProfile) {
        serverHost = profile.host
        serverPort = profile.port
        useHTTPS = profile.useHTTPS
        apiToken = KixouKeychain.string(for: "api_token_\(profile.id)") ?? ""
        activeProfileID = profile.id
        UserDefaults.standard.set(profile.id, forKey: "kixou_active_profile")
        applyServerSettings()
        Task { _ = await testConnection() }
    }

    func deleteServerProfile(_ profile: ServerProfile) {
        serverProfiles.removeAll { $0.id == profile.id }
        KixouKeychain.set("", for: "api_token_\(profile.id)")
        if activeProfileID == profile.id {
            activeProfileID = nil
            UserDefaults.standard.removeObject(forKey: "kixou_active_profile")
        }
        persistServerProfiles()
    }

    /// Rotates the shared secret on the PC. Every other client is revoked.
    @discardableResult
    func rotateAccessToken() async -> Bool {
        struct Response: Decodable { var token: String }
        do {
            let response: Response = try await post("/api/auth/rotate", [:])
            apiToken = response.token
            showToast("Nouveau jeton généré — ré-appaire les autres clients", tone: .success)
            return true
        } catch {
            fail(error)
            return false
        }
    }


    /// Forces a single telemetry round-trip while keeping the busy flag in sync.
    func refreshLive() async {
        isRefreshing = true
        await fetchTelemetry()
        isRefreshing = false
    }

    private var webSocketURL: URL? {
        var components = URLComponents()
        components.scheme = useHTTPS ? "wss" : "ws"
        components.host = serverHost
        components.port = Int(serverPort)
        components.path = "/ws/telemetry"
        if !apiToken.isEmpty {
            components.queryItems = [URLQueryItem(name: "token", value: apiToken)]
        }
        return components.url
    }

    private func connectSocket() {
        socketReceiveTask?.cancel()
        socketReceiveTask = nil
        socketTask?.cancel(with: .goingAway, reason: nil)
        socketTask = nil
        isSocketConnected = false

        guard isRunning, let url = webSocketURL else { return }
        let task = URLSession.shared.webSocketTask(with: url)
        socketTask = task
        task.resume()
        socketReceiveTask = Task { [weak self] in
            await self?.listenSocket(task)
        }
    }

    private func listenSocket(_ task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                guard !Task.isCancelled else { return }
                let data: Data?
                switch message {
                case .string(let text): data = text.data(using: .utf8)
                case .data(let raw): data = raw
                @unknown default: data = nil
                }
                guard let data,
                      let snapshot = try? decoder.decode(TelemetrySnapshot.self, from: data) else { continue }
                isSocketConnected = true
                isConnected = true
                lastError = nil
                telemetry = snapshot
                ingest(snapshot)
            } catch {
                guard !Task.isCancelled else { return }
                isSocketConnected = false
                socketTask = nil
                if let http = task.response as? HTTPURLResponse,
                   http.statusCode == 401 || http.statusCode == 403 {
                    // The token is missing or stale: wait for the user to pair
                    // instead of hammering the server (which rate-limits).
                    authRequired = true
                    lastError = "Jeton d'accès requis"
                }
                scheduleSocketReconnect()
                return
            }
        }
    }

    private func scheduleSocketReconnect() {
        guard isRunning, !authRequired else { return }
        socketReceiveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.connectSocket()
        }
    }

    func bootstrapAll() async {
        await fetchBootstrap()
        await fetchBootProfile()
        await fetchHotspotInfo()
        await fetchNetworkEndpoints()
        await fetchNight()
        await fetchQos()
        await fetchSavings()
        await flushQueuedActions()
    }

    // MARK: - Generic networking
    private func rawRequest(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> (Data, Int) {
        guard let url = URL(string: "\(baseURL)\(path)") else { throw APIError.badURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !apiToken.isEmpty {
            request.setValue(apiToken, forHTTPHeaderField: "X-Kixou-Token")
        }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        return (data, http.statusCode)
    }

    /// Authenticated request for the binary endpoints that bypass `rawRequest`.
    private func authorizedRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        if !apiToken.isEmpty {
            request.setValue(apiToken, forHTTPHeaderField: "X-Kixou-Token")
        }
        return request
    }

    /// Downloads a binary payload (CSV, CA, dropped file) with the access token.
    private func authorizedData(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: authorizedRequest(url))
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 {
                authRequired = true
            } else if (200..<300).contains(http.statusCode) {
                authRequired = false
            }
        }
        return data
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> Data {
        let (data, status) = try await rawRequest(path, method: method, body: body)
        if status == 401 {
            authRequired = true
        } else if (200..<300).contains(status) {
            authRequired = false
        }
        guard (200..<300).contains(status) else {
            var message = "HTTP \(status)"
            if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let error = object["error"] as? String { message = error }
                else if let detail = object["message"] as? String { message = detail }
                else if let detail = object["detail"] as? String { message = detail }
            }
            throw APIError.server(message)
        }
        return data
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        let data = try await request(path)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    private func post<T: Decodable>(_ path: String, _ body: [String: Any] = [:]) async throws -> T {
        let data = try await request(path, method: "POST", body: body)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    @discardableResult
    private func postAction(_ path: String, _ body: [String: Any] = [:], success: String? = nil,
                            queueable: Bool = true) async -> Bool {
        do {
            _ = try await request(path, method: "POST", body: body)
            if let success { showToast(success, tone: .success) }
            return true
        } catch {
            // Keep safe, idempotent actions for the next connection instead of
            // losing them when the iPhone briefly leaves the PC hotspot.
            if queueable, error is URLError, isQueueable(path) {
                enqueue(path: path, body: body, label: success ?? path)
                return false
            }
            fail(error)
            return false
        }
    }

    // MARK: - Offline queue

    /// Destructive or positional actions must never be replayed later.
    private func isQueueable(_ path: String) -> Bool {
        let blocked = [
            "/api/system/shutdown", "/api/system/reboot", "/api/system/sleep",
            "/api/system/hibernate", "/api/system/emergency", "/api/system/lock",
            "/api/terminal", "/api/screen/", "/api/apps/launch", "/api/apps/kill",
            "/api/dropzone/execute", "/api/config/import", "/api/auth/rotate",
            "/api/processes/kill", "/api/system/shed", "/api/system/restore",
            "/api/power/", "/api/tweaks"
        ]
        return !blocked.contains { path.hasPrefix($0) }
    }

    private func enqueue(path: String, body: [String: Any], label: String) {
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        queuedActions.append(QueuedAction(path: path, body: data, label: label))
        persistQueue()
        showToast("Hors ligne : action mise en attente", tone: .warning)
    }

    /// Replays queued actions once the PC answers again. Server-side rejections
    /// (4xx) are dropped so one stale action cannot block the queue forever.
    private func flushQueuedActions() async {
        guard !queuedActions.isEmpty, isConnected else { return }
        let actions = queuedActions
        var remaining: [QueuedAction] = []
        for action in actions {
            do {
                let object = (try? JSONSerialization.jsonObject(with: action.body)) as? [String: Any] ?? [:]
                _ = try await request(action.path, method: "POST", body: object)
            } catch {
                if error is URLError {
                    remaining.append(action)
                }
            }
        }
        let replayed = actions.count - remaining.count
        queuedActions = remaining
        persistQueue()
        if replayed > 0 {
            showToast("\(replayed) action(s) en attente appliquée(s)", tone: .success)
        }
    }

    /// Manual retry exposed by the offline banner.
    func replayQueuedActions() async {
        await flushQueuedActions()
    }


    // MARK: - Health / bootstrap
    @discardableResult
    func testConnection() async -> Bool {
        do {
            let health: HealthPayload = try await get("/api/health")
            isConnected = health.status == "ok"
            lastError = nil
            if let auth: AuthStatus = try? await get("/api/auth/status"), auth.paired == false {
                isConnected = false
                authRequired = true
                lastError = "Jeton d'accès requis"
                showToast("Jeton d'accès requis dans les réglages", tone: .warning)
                return false
            }
            authRequired = false
            if isConnected { showToast("Connecté à Kixou Control Center", tone: .success) }
            return isConnected
        } catch {
            isConnected = false
            fail(error)
            return false
        }
    }

    func fetchTelemetry() async {
        do {
            let snapshot: TelemetrySnapshot = try await get("/api/telemetry")
            telemetry = snapshot
            isConnected = true
            lastError = nil
            ingest(snapshot)
        } catch {
            isConnected = false
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func fetchBootstrap() async {
        if let payload: BootstrapPayload = try? await get("/api/bootstrap") {
            bootstrap = payload
            if let p = payload.peripherals { telemetry.peripherals = p }
            if let n = payload.night { night = n }
            if let w = payload.watchdog { watchdog = w }
            if let q = payload.qos { qos = q }
            if let h = payload.hotspot { hotspotInfo = h }
            if let net = payload.network {
                if let value = net.lanIp {
                    networkEndpoints.lanIp = value
                    let target = KixouWakeOnLAN.broadcastAddress(for: value)
                    if !value.isEmpty, target != KixouWakeOnLAN.defaultBroadcast {
                        wolBroadcast = target
                    }
                }
                if let value = net.wolBroadcast, !value.isEmpty {
                    wolBroadcast = value
                }
                if let value = net.hotspotIp { networkEndpoints.hotspotIp = value }
                if let value = net.ethernetMac {
                    networkEndpoints.mac = value
                    if let normalized = KixouWakeOnLAN.normalize(value) { wolMac = normalized }
                }
                if let value = net.networkCategory { networkEndpoints.category = value }
                if let value = net.networkMode { networkEndpoints.mode = value }
            }
            if let profile = payload.profile { telemetry.profile = profile }
        }
    }

    private func ingest(_ snapshot: TelemetrySnapshot) {
        guard let stamp = snapshot.timestamp, stamp != lastHistoryStamp else { return }
        lastHistoryStamp = stamp
        notifyWatchdog(snapshot.watchdogAlert)
        let date = Date(timeIntervalSince1970: stamp)
        let power = snapshot.power
        let cpu = snapshot.cpu
        let gpu = snapshot.gpu
        let storage = snapshot.storage
        let network = snapshot.network

        append(&wallHistory, ChartPoint(date: date, value: power?.totalWallWatts ?? 0))
        append(&cpuPowerHistory, ChartPoint(date: date, value: power?.cpuPackageWatts ?? 0))
        append(&gpuPowerHistory, ChartPoint(date: date, value: power?.gpuBoardWatts ?? 0))
        append(&cpuTempHistory, ChartPoint(date: date, value: cpu?.ccd0TempC ?? cpu?.packageTempC ?? 0))
        append(&gpuTempHistory, ChartPoint(date: date, value: gpu?.coreTempC ?? 0))
        append(&nvmeTempHistory, ChartPoint(date: date, value: storage?.nvmeTempC ?? 0))
        append(&netRxHistory, ChartPoint(date: date, value: network?.hotspotRxMbps ?? 0))
        append(&netTxHistory, ChartPoint(date: date, value: network?.hotspotTxMbps ?? 0))
    }

    private func append(_ array: inout [ChartPoint], _ point: ChartPoint) {
        array.append(point)
        if array.count > maxPoints { array.removeFirst(array.count - maxPoints) }
    }

    private func notifyWatchdog(_ alert: WatchdogAlert?) {
        guard let alert, let level = alert.level?.lowercased(), level != "normal" else { return }
        let message = alert.message ?? "Température CPU/GPU élevée."
        KixouNotifications.shared.alert(
            title: level == "critical" ? "Alerte thermique critique" : "Alerte thermique",
            body: message,
            identifier: "watchdog-\(level)-\(message)",
            category: "thermal",
            route: .screen
        )
    }

    // MARK: - Power profiles & limits
    func setProfile(_ profile: String) async {
        guard await postAction("/api/profile", ["profile": profile], success: "Profil \(profile.replacingOccurrences(of: "_", with: "-")) appliqué") else { return }
        await fetchTelemetry()
        await fetchBootstrap()
    }

    func fetchLimits() async {
        if let value: HardwareLimitsStatus = try? await get("/api/limits") { limits = value }
    }

    func setGpuLimit(_ watts: Double) async {
        guard await postAction("/api/limits/gpu", ["watts": watts], success: "Plafond GPU : \(Int(watts)) W") else { return }
        await fetchLimits()
    }

    func setCpuLimit(percent: Double, boost: Bool) async {
        guard await postAction("/api/limits/cpu", ["max_percent": percent, "boost": boost], success: "Limites CPU appliquées") else { return }
        await fetchLimits()
    }

    func resetLimits() async {
        guard await postAction("/api/limits/reset", [:], success: "Limites réinitialisées") else { return }
        await fetchLimits()
    }

    // MARK: - Display
    func setScreen(on: Bool) async {
        await postAction(on ? "/api/display/screen-on" : "/api/display/screen-off", [:],
                         success: on ? "Écrans réveillés" : "Écrans éteints")
    }

    func setHardLock(_ enabled: Bool) async {
        await postAction("/api/display/hard-lock", ["enabled": enabled],
                         success: enabled ? "Hard-lock écrans activé" : "Hard-lock désactivé")
        await fetchBootstrap()
    }

    func setBrightness(_ level: Int) async {
        await postAction("/api/display/brightness", ["level": level])
    }

    func setRefreshRate60(_ enabled: Bool) async {
        await postAction("/api/display/refresh-rate", ["enabled": enabled],
                         success: enabled ? "Affichage 60 Hz éco" : "Fréquence native restaurée")
        await fetchBootstrap()
    }

    // MARK: - Peripherals
    func setMouseBlock(_ enabled: Bool) async { await postAction("/api/peripherals/mouse-block", ["enabled": enabled]); await fetchBootstrap() }
    func setKeyboardBlock(_ enabled: Bool) async { await postAction("/api/peripherals/keyboard-block", ["enabled": enabled]); await fetchBootstrap() }
    func setMouseCutoff(_ enabled: Bool) async { await postAction("/api/peripherals/mouse-cutoff", ["enabled": enabled]); await fetchBootstrap() }
    func setKeyboardCutoff(_ enabled: Bool) async { await postAction("/api/peripherals/keyboard-cutoff", ["enabled": enabled]); await fetchBootstrap() }
    func setBluetooth(_ disabled: Bool) async { await postAction("/api/peripherals/bluetooth", ["enabled": disabled]); await fetchBootstrap() }
    func setWebcam(_ disabled: Bool) async { await postAction("/api/peripherals/webcam", ["enabled": disabled]); await fetchBootstrap() }
    func setAudioMute(_ muted: Bool) async { await postAction("/api/peripherals/audio-mute", ["enabled": muted]); await fetchBootstrap() }
    func setSecondaryNics(_ disabled: Bool) async { await postAction("/api/peripherals/secondary-nics", ["enabled": disabled]); await fetchBootstrap() }
    func setRgbBlackout(_ off: Bool) async { await postAction("/api/peripherals/rgb-blackout", ["enabled": off]); await fetchBootstrap() }
    func setRgbColor(_ hex: String) async {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .uppercased()
        guard clean.count == 6 else {
            showToast("Couleur RGB invalide (#RRGGBB)", tone: .warning)
            return
        }
        guard await postAction("/api/peripherals/rgb-color", ["color": clean],
                               success: "RGB réglé sur #\(clean)") else { return }
        await fetchBootstrap()
    }
    func setPowerButtonLock(_ locked: Bool) async { await postAction("/api/peripherals/power-button-lock", ["enabled": locked]); await fetchBootstrap() }
    func setPowerButtonAction(_ action: String) async {
        await postAction("/api/peripherals/power-button-action", ["action": action],
                         success: "Bouton power : \(action)")
        await fetchBootstrap()
    }
    func setChassisLed(_ off: Bool) async { await postAction("/api/peripherals/chassis-led", ["enabled": off]); await fetchBootstrap() }
    func setPowerLed(_ off: Bool) async { await postAction("/api/peripherals/power-led", ["enabled": off]); await fetchBootstrap() }

    // MARK: - Media
    func setVolume(_ level: Int) async {
        await postAction("/api/media/volume", ["level": level])
    }

    func sendMediaKey(_ action: String) async {
        await postAction("/api/media/key", ["action": action])
    }

    // MARK: - Night mode
    func fetchNight() async {
        if let value: NightStatus = try? await get("/api/night/status") { night = value }
    }

    func toggleNightMode(_ enabled: Bool) async {
        guard await postAction("/api/night/toggle", ["enabled": enabled],
                               success: enabled ? "Mode nuit activé" : "Mode nuit désactivé") else { return }
        ControlCenter.shared.reloadControls(ofKind: "KixouNightModeControl")
        await fetchNight()
        await fetchTelemetry()
    }

    func saveNightSchedule(enabled: Bool, start: String, end: String, restore: String) async {
        guard await postAction("/api/night/config", [
            "schedule_enabled": enabled,
            "start_time": start,
            "end_time": end,
            "restore_mode": restore
        ], success: "Horaire nuit enregistré") else { return }
        await fetchNight()
    }

    // MARK: - Watchdog
    func fetchWatchdog() async {
        if let value: WatchdogStatus = try? await get("/api/watchdog/status") { watchdog = value }
    }

    func saveWatchdog(warn: Double, crit: Double, shutdown: Double, autoKill: Bool) async {
        let body: [String: Any] = [
            "warn_cpu_c": warn,
            "warn_gpu_c": warn + 2,
            "crit_cpu_c": crit,
            "crit_gpu_c": crit + 2,
            "shutdown_cpu_c": shutdown,
            "shutdown_gpu_c": shutdown - 2,
            "auto_kill_runaway": autoKill
        ]
        guard await postAction("/api/watchdog/config", body, success: "Seuils watchdog enregistrés") else { return }
        await fetchWatchdog()
    }

    func clearWatchdogLog() async {
        guard await postAction("/api/watchdog/clear-log", [:], success: "Journal watchdog vidé") else { return }
        await fetchWatchdog()
    }

    // MARK: - Automation
    func fetchAutomation() async {
        if let value: AutomationRules = try? await get("/api/automation/rules") { automation = value }
    }

    func saveAutomation(enabled: Bool, idleEnabled: Bool, idleMinutes: Double,
                        emptyEnabled: Bool, emptyMinutes: Double, returnWake: Bool) async {
        let body: [String: Any] = [
            "enabled": enabled,
            "return_wake": returnWake,
            "idle": ["enabled": idleEnabled, "minutes": idleMinutes],
            "empty_hotspot": ["enabled": emptyEnabled, "minutes": emptyMinutes, "screen_off": true]
        ]
        guard await postAction("/api/automation/rules", body, success: "Règles automatiques enregistrées") else { return }
        await fetchAutomation()
    }

    // MARK: - Hotspot
    func fetchHotspotInfo() async {
        if let value: HotspotInfo = try? await get("/api/hotspot/info") { hotspotInfo = value }
    }

    func hotspotAction(_ action: String) async {
        guard await postAction("/api/hotspot/\(action)", [:], success: "Hotspot : \(action)") else { return }
        await fetchHotspotInfo()
    }

    func configureHotspot(ssid: String, passphrase: String, band: String) async {
        guard await postAction("/api/hotspot/config", [
            "ssid": ssid, "passphrase": passphrase, "band": band
        ], success: "Configuration hotspot appliquée") else { return }
        await fetchHotspotInfo()
    }

    func generateBbox(band: String) async {
        do {
            let result: BboxResult = try await post("/api/hotspot/generate-bbox", ["ssid": "Bbox-XXXXXXXX", "band": band])
            generatedBbox = result
            if let ssid = result.ssid {
                showToast("SSID Bbox généré : \(ssid)", tone: .success)
            } else {
                showToast("SSID Bbox généré", tone: .success)
            }
            await fetchHotspotInfo()
        } catch { fail(error) }
    }

    func setHotspotAutostart(_ enabled: Bool) async {
        await postAction("/api/hotspot/auto-start", ["enabled": enabled])
    }

    func fetchHotspotEvents() async {
        if let value: HotspotEventsResponse = try? await get("/api/network/hotspot/events?limit=40") {
            hotspotEvents = value.events
        }
    }

    func fetchWhitelist() async {
        if let value: HotspotWhitelistResponse = try? await get("/api/network/hotspot/whitelist") {
            whitelist = value.whitelist
        }
    }

    func saveWhitelist(_ macs: [String]) async {
        guard await postAction("/api/network/hotspot/whitelist", ["whitelist": macs], success: "Liste blanche enregistrée") else { return }
        whitelist = macs
    }

    // MARK: - Network
    func fetchNetworkEndpoints() async {
        if let value: NetworkEndpoints = try? await get("/api/network/endpoints") {
            networkEndpoints = value
            if let mac = value.mac, let normalized = KixouWakeOnLAN.normalize(mac) {
                wolMac = normalized
            }
            if let broadcast = value.wolBroadcast, !broadcast.isEmpty {
                wolBroadcast = broadcast
            }
        }
    }

    @discardableResult
    func setNetworkMode(_ mode: String, force: Bool = false) async -> NetworkModeResult? {
        do {
            let (data, status) = try await rawRequest("/api/network/mode", method: "POST", body: ["mode": mode, "force": force])
            let result = try? decoder.decode(NetworkModeResult.self, from: data)
            if status >= 300 {
                if let result {
                    showToast(result.message ?? "Basculement refusé", tone: .warning)
                    return result
                }
                throw APIError.server("HTTP \(status)")
            }
            showToast(mode.uppercased().contains("ONLY") ? "Mode LAN uniquement" : "Mode LAN + Hotspot", tone: .success)
            await fetchNetworkEndpoints()
            return result
        } catch {
            fail(error)
            return nil
        }
    }

    func setNetworkCategory(private enabled: Bool) async {
        guard await postAction("/api/network/category", ["category": enabled ? "Private" : "Public"], success: "Profil réseau mis à jour") else { return }
        await fetchNetworkEndpoints()
    }

    func enableWOL() async {
        guard await postAction("/api/network/wol", [:], success: "Wake-on-LAN ré-armé") else { return }
        await fetchNetworkEndpoints()
    }

    /// Sends a real magic packet from the iPhone (works while the PC is off),
    /// then applies the chosen power profile as soon as the server answers.
    func wakePC() async {
        guard let mac = KixouWakeOnLAN.normalize(wolMac) else {
            showToast("MAC inconnue : connecte-toi une fois au PC allumé.", tone: .warning)
            return
        }
        let broadcast = wolBroadcast.isEmpty ? KixouWakeOnLAN.defaultBroadcast : wolBroadcast
        wakeTask?.cancel()
        wakeTask = nil

        let sent = await Task.detached(priority: .userInitiated) {
            KixouWakeOnLAN.send(mac: mac, broadcast: broadcast)
        }.value
        guard sent else {
            showToast("Envoi impossible : vérifie que l'iPhone est sur le Wi-Fi de la maison.", tone: .error)
            return
        }

        let choice = wakeProfileChoice
        guard choice != .keep else {
            showToast("Réveil envoyé à \(mac) via \(broadcast).", tone: .success)
            return
        }

        showToast("Réveil envoyé — \(choice.title) dès que le PC répond.", tone: .success)
        wakeGeneration += 1
        let token = wakeGeneration
        wakeInProgress = true
        wakeProgress = "Réveil du PC…"
        beginWakeBackgroundTask()
        wakeTask = Task { [weak self] in
            await self?.waitForWakeAndApply(choice, token: token)
        }
    }

    /// Polls the PC until it answers after a wake-up, then applies the profile.
    /// Uses a silent probe: the regular `testConnection()` would toast on every
    /// failed attempt while Windows is still booting.
    private func waitForWakeAndApply(_ choice: WakeProfile, token: Int) async {
        let started = Date()
        let deadline = started.addingTimeInterval(180)
        let port = serverPort.isEmpty ? "8080" : serverPort
        var candidates: [String] = []
        for host in [serverHost, networkEndpoints.lanIp ?? "", "kixou.local"] {
            let value = host.trimmingCharacters(in: .whitespaces)
            if !value.isEmpty, !candidates.contains(value) { candidates.append(value) }
        }

        defer {
            // A newer wake request may already own the UI state.
            if wakeGeneration == token {
                wakeInProgress = false
                wakeProgress = nil
                endWakeBackgroundTask()
                wakeTask = nil
            }
        }

        while !Task.isCancelled, Date() < deadline {
            wakeProgress = "Réveil du PC… \(Int(Date().timeIntervalSince(started))) s"
            for host in candidates {
                guard !Task.isCancelled else { return }
                guard await silentHealthCheck(host: host, port: port) else { continue }
                if host != serverHost {
                    serverHost = host
                    serverPort = port
                    applyServerSettings()
                }
                isConnected = true
                lastError = nil
                showToast("PC réveillé · application de \(choice.title)", tone: .success)
                await setProfile(choice.rawValue)
                await fetchNetworkEndpoints()
                return
            }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }

        guard !Task.isCancelled else { return }
        showToast("Le PC n'a pas répondu en 3 min. Vérifie WOL et le réseau.", tone: .warning)
    }

    /// Mirrors the picker on the PC so a choice survives the app being killed
    /// during the boot. Silent: a failure must not toast while the PC is off.
    private func mirrorWakeProfileToServer() {
        guard isRunning, isConnected, !serverHost.isEmpty else { return }
        let profile = wakeProfile
        Task { [weak self] in
            _ = try? await self?.rawRequest("/api/system/wake-profile",
                                            method: "POST",
                                            body: ["profile": profile])
        }
    }

    /// Mirrors the boot-profile picker on the PC so the next Windows boot uses
    /// it even if the iPhone is offline. Silent, like the wake mirror.
    private func mirrorBootProfileToServer() {
        guard isRunning, isConnected, !serverHost.isEmpty else { return }
        let profile = bootProfile
        Task { [weak self] in
            _ = try? await self?.rawRequest("/api/system/boot-profile",
                                            method: "POST",
                                            body: ["profile": profile])
        }
    }

    /// Pulls the boot profile stored on the PC so web and iPhone agree.
    func fetchBootProfile() async {
        struct BootProfileResponse: Decodable { let profile: String? }
        guard let value: BootProfileResponse = try? await get("/api/system/boot-profile"),
              let profile = value.profile,
              BootProfile(rawValue: profile) != nil else { return }
        if bootProfile != profile {
            bootProfile = profile
        }
    }

    /// Unauthenticated `/api/health` probe used while the PC is booting.
    private func silentHealthCheck(host: String, port: String) async -> Bool {
        guard let url = URL(string: "http://\(host):\(port)/api/health") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let service = object["service"] as? String,
                  service.localizedCaseInsensitiveContains("kixou") else { return false }
            return true
        } catch {
            return false
        }
    }

    /// Keeps the polling alive for a few extra seconds if the user backgrounds
    /// the app right after tapping "Réveiller".
    private func beginWakeBackgroundTask() {
        guard wakeBackgroundTask == .invalid else { return }
        wakeBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "KixouWakeApply") { [weak self] in
            Task { @MainActor in self?.endWakeBackgroundTask() }
        }
    }

    private func endWakeBackgroundTask() {
        guard wakeBackgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(wakeBackgroundTask)
        wakeBackgroundTask = .invalid
    }

    func runPing(target: String = "1.1.1.1") async {
        if let value: PingResult = try? await get("/api/network/ping?target=\(target)") {
            pingResult = value
            showToast(value.ok == true ? "Ping : \(value.latencyMs ?? 0) ms" : "Ping échoué",
                      tone: value.ok == true ? .success : .error)
        }
    }

    /// Measures the real iPhone ↔ PC link: latency, download and upload.
    func runSpeedTest(payloadBytes: Int = 2_000_000) async {
        guard let healthURL = URL(string: "\(baseURL)/api/health"),
              let downloadURL = URL(string: "\(baseURL)/api/network/speedtest?bytes=\(payloadBytes)"),
              let uploadURL = URL(string: "\(baseURL)/api/network/speedtest") else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let latencyStart = Date()
            _ = try await URLSession.shared.data(for: authorizedRequest(healthURL))
            let latency = Date().timeIntervalSince(latencyStart) * 1000

            let downloadStart = Date()
            let (downloadData, downloadResponse) = try await URLSession.shared.data(for: authorizedRequest(downloadURL))
            guard let http = downloadResponse as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw APIError.server("Téléchargement de test refusé")
            }
            let downloadSeconds = max(Date().timeIntervalSince(downloadStart), 0.001)
            let downloadMbps = Double(downloadData.count) * 8 / downloadSeconds / 1_000_000

            var uploadRequest = authorizedRequest(uploadURL)
            uploadRequest.httpMethod = "POST"
            uploadRequest.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            let payload = Data(repeating: 0x5A, count: max(64_000, payloadBytes))
            let uploadStart = Date()
            let (_, uploadResponse) = try await URLSession.shared.upload(for: uploadRequest, from: payload)
            guard let upHTTP = uploadResponse as? HTTPURLResponse, (200..<300).contains(upHTTP.statusCode) else {
                throw APIError.server("Envoi de test refusé")
            }
            let uploadSeconds = max(Date().timeIntervalSince(uploadStart), 0.001)
            let uploadMbps = Double(payload.count) * 8 / uploadSeconds / 1_000_000

            speedTest = SpeedTestResult(downloadMbps: downloadMbps,
                                        uploadMbps: uploadMbps,
                                        latencyMs: latency,
                                        payloadBytes: payloadBytes)
            showToast(String(format: "Débit : %.1f ↓ · %.1f ↑ Mbps", downloadMbps, uploadMbps),
                      tone: .success)
        } catch {
            fail(error)
        }
    }

    // MARK: - QoS
    func fetchQos() async {
        if let value: QoSStatus = try? await get("/api/qos/status") { qos = value }
    }

    func setQosVip(_ enabled: Bool) async {
        await postAction("/api/qos/vip", ["enabled": enabled])
        await fetchQos()
    }

    func setQosCap(_ preset: String) async {
        guard await postAction("/api/qos/throttle", ["preset": preset], success: "Plafond arrière-plan : \(preset)") else { return }
        await fetchQos()
    }

    func setPauseUpdates(_ paused: Bool) async {
        await postAction("/api/qos/pause-updates", ["enabled": paused])
        await fetchQos()
    }

    // MARK: - Wi-Fi security
    func fetchWifiSecurity() async {
        if let value: WifiSecurityOverview = try? await get("/api/wifi/security") {
            wifiSecurity = value
            if value.hasIntruderAlert == true {
                let body = value.alertMessage ?? "Un appareil inconnu tente de se connecter au hotspot."
                KixouNotifications.shared.alert(
                    title: "Intrusion Wi-Fi détectée",
                    body: body,
                    identifier: "intruder-\(body)",
                    category: "intruder",
                    route: .system
                )
            }
        }
    }

    func scanWifi() async {
        guard await postAction("/api/wifi/scan", [:], success: "Scan ARP terminé") else { return }
        await fetchWifiSecurity()
    }

    func trustWifi(_ client: WifiClient) async {
        guard let mac = client.mac else { return }
        guard await postAction("/api/wifi/trust", ["mac": mac, "name": client.name ?? ""], success: "Appareil approuvé") else { return }
        await fetchWifiSecurity()
    }

    func blockWifi(_ client: WifiClient) async {
        guard let mac = client.mac else { return }
        guard await postAction("/api/wifi/block", ["mac": mac, "ip": client.ip ?? ""], success: "Appareil bloqué") else { return }
        await fetchWifiSecurity()
    }

    func unblockWifi(_ client: WifiClient) async {
        guard let mac = client.mac else { return }
        guard await postAction("/api/wifi/unblock", ["mac": mac], success: "Appareil débloqué") else { return }
        await fetchWifiSecurity()
    }

    func setStrictWhitelist(_ enabled: Bool) async {
        guard await postAction("/api/wifi/strict-mode", ["enabled": enabled], success: enabled ? "Whitelist stricte activée" : "Whitelist stricte désactivée") else { return }
        await fetchWifiSecurity()
    }

    // MARK: - Screen
    func fetchMonitors() async {
        if let value: MonitorsResponse = try? await get("/api/screen/monitors") { monitors = value.monitors }
    }

    func fetchScreenFrame(monitor: Int = 1, quality: String = "medium", peek: Bool = false) async {
        let path = "/api/screen/frame?monitor=\(monitor)&quality=\(quality)&peek=\(peek ? "true" : "false")"
        do {
            let data = try await request(path)
            if let image = UIImage(data: data) { screenImage = image }
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription
        }
    }

    func peekScreen() async {
        await postAction("/api/screen/peek", [:], success: "Aperçu 3 s")
        await fetchScreenFrame(quality: "low", peek: true)
    }

    // MARK: - Scenes

    func fetchScenes() async {
        if let value: ScenesResponse = try? await get("/api/scenes") {
            scenes = value.scenes
        }
    }

    func applyScene(_ scene: KixouScene) async {
        guard await postAction("/api/scenes/\(scene.id)/apply", [:],
                               success: "Scène « \(scene.name) » appliquée") else { return }
        await fetchBootstrap()
        await fetchScenes()
    }

    func fetchCurrentSceneActions() async -> SceneActions? {
        struct Response: Decodable { var actions: SceneActions }
        let response: Response? = try? await get("/api/scenes/current")
        return response?.actions
    }

    func saveScene(id: String?, name: String, icon: String, color: String,
                   actions: SceneActions) async -> Bool {
        var body: [String: Any] = [
            "name": name,
            "icon": icon,
            "color": color,
            "actions": sceneActionsPayload(actions)
        ]
        if let id { body["id"] = id }
        do {
            let response: SceneMutationResponse = try await post("/api/scenes", body)
            if !response.scenes.isEmpty { scenes = response.scenes }
            showToast(id == nil ? "Scène créée" : "Scène enregistrée", tone: .success)
            return true
        } catch {
            fail(error)
            return false
        }
    }

    func deleteScene(_ scene: KixouScene) async {
        do {
            _ = try await request("/api/scenes/\(scene.id)", method: "DELETE")
            scenes.removeAll { $0.id == scene.id }
            showToast("Scène supprimée", tone: .info)
        } catch {
            fail(error)
        }
    }

    /// Creates a copy of an existing scene (built-in scenes stay untouched).
    func duplicateScene(_ scene: KixouScene) async {
        _ = await saveScene(id: nil,
                            name: "\(scene.name) copie",
                            icon: scene.symbol,
                            color: scene.color ?? "cyan",
                            actions: scene.actions)
    }

    /// Persists the chip order chosen in the home screen.
    func reorderScenes(_ ordered: [KixouScene]) async {
        scenes = ordered
        guard await postAction("/api/scenes/reorder",
                               ["ids": ordered.map(\.id)],
                               success: "Ordre des scènes enregistré") else { return }
        await fetchScenes()
    }

    private func sceneActionsPayload(_ actions: SceneActions) -> [String: Any] {
        var payload: [String: Any] = [:]
        if let value = actions.profile { payload["profile"] = value }
        if let value = actions.nightMode { payload["night_mode"] = value }
        if let value = actions.screenOn { payload["screen_on"] = value }
        if let value = actions.brightness { payload["brightness"] = value }
        if let value = actions.volume { payload["volume"] = value }
        if let value = actions.rgbBlackout { payload["rgb_blackout"] = value }
        if let value = actions.chassisLedOff { payload["chassis_led_off"] = value }
        if let value = actions.powerButtonLock { payload["power_button_lock"] = value }
        if let value = actions.audioMute { payload["audio_mute"] = value }
        if let value = actions.bluetoothOff { payload["bluetooth_off"] = value }
        if let value = actions.webcamOff { payload["webcam_off"] = value }
        if let value = actions.qosCap { payload["qos_cap"] = value }
        if let value = actions.qosVip { payload["qos_vip"] = value }
        if let value = actions.pauseUpdates { payload["pause_updates"] = value }
        return payload
    }

    // MARK: - Native push (APNs)

    func fetchPushStatus() async {
        if let value: ApnsStatus = try? await get("/api/push/apns/status") {
            apnsStatus = value
        }
    }

    func enablePushNotifications() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        var granted = settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
            || settings.authorizationStatus == .ephemeral
        if !granted {
            granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        }
        guard granted else {
            showToast("Notifications refusées dans Réglages iOS", tone: .warning)
            return
        }
        UIApplication.shared.registerForRemoteNotifications()
        showToast("Notifications activées", tone: .success)
    }

    func registerPushToken(_ token: String) async {
        let body: [String: Any] = [
            "token": token,
            "environment": pushEnvironment,
            "platform": "ios"
        ]
        if let data = try? await request("/api/push/apns/register", method: "POST", body: body),
           let response = try? decoder.decode(ApnsRegistrationResponse.self, from: data) {
            apnsStatus.deviceCount = response.deviceCount ?? apnsStatus.deviceCount
        }
    }

    func sendPushTest() async {
        await postAction("/api/push/apns/test", [:], success: "Notification test envoyée")
    }

    private var pushEnvironment: String {
#if DEBUG
        return "sandbox"
#else
        return "production"
#endif
    }

    // MARK: - Live screen stream

    private var screenStreamURL: URL? {
        var components = URLComponents()
        components.scheme = useHTTPS ? "wss" : "ws"
        components.host = serverHost
        components.port = Int(serverPort)
        components.path = "/ws/screen"
        var items = [
            URLQueryItem(name: "monitor", value: "\(screenStreamConfig.monitor)"),
            URLQueryItem(name: "quality", value: screenStreamConfig.quality),
            URLQueryItem(name: "fps", value: "\(screenStreamConfig.fps)")
        ]
        if !apiToken.isEmpty {
            items.append(URLQueryItem(name: "token", value: apiToken))
        }
        components.queryItems = items
        return components.url
    }

    func startScreenStream(monitor: Int = 1, quality: String = "medium", fps: Int = 8) {
        screenStreamConfig = (monitor: monitor, quality: quality, fps: fps)
        stopScreenStream()
        screenStreamError = nil
        screenFrameTimes.removeAll()
        screenLastFrameAt = Date()
        guard let url = screenStreamURL else {
            screenStreamError = "Adresse du PC invalide."
            return
        }
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: configuration)
        let task = session.webSocketTask(with: url)
        // 4K frames at "high" quality can exceed the 1 MB default and would
        // fail every receive, leaving the screen stuck on "Connexion…".
        task.maximumMessageSize = 8 * 1024 * 1024
        screenSession = session
        screenSocketTask = task
        isStreamingScreen = true
        task.resume()
        screenReceiveTask = Task { [weak self] in
            await self?.listenScreenStream(task)
        }
        startScreenWatchdog()
    }

    func stopScreenStream() {
        isStreamingScreen = false
        screenStreamFPS = 0
        screenStreamError = nil
        screenFallbackActive = false
        screenLastFrameAt = nil
        screenWatchdogTask?.cancel()
        screenWatchdogTask = nil
        screenFallbackTask?.cancel()
        screenFallbackTask = nil
        screenReceiveTask?.cancel()
        screenReceiveTask = nil
        screenSocketTask?.cancel(with: .goingAway, reason: nil)
        screenSocketTask = nil
        screenSession?.invalidateAndCancel()
        screenSession = nil
    }

    /// Updates monitor/quality/FPS on the fly without dropping the socket.
    func configureScreenStream(monitor: Int, quality: String, fps: Int = 8) {
        screenStreamConfig = (monitor: monitor, quality: quality, fps: fps)
        screenLastFrameAt = Date()
        guard screenSocketTask != nil else {
            startScreenStream(monitor: monitor, quality: quality, fps: fps)
            return
        }
        let payload: [String: Any] = [
            "type": "config",
            "monitor": monitor,
            "quality": quality,
            "fps": fps
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else { return }
        screenSocketTask?.send(.string(text)) { _ in }
    }

    private func listenScreenStream(_ task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                switch message {
                case .data(let data):
                    let image = await Task.detached(priority: .userInitiated) {
                        UIImage(data: data)
                    }.value
                    guard !Task.isCancelled else { return }
                    if let image {
                        screenImage = image
                        screenLastFrameAt = Date()
                        screenStreamError = nil
                        registerScreenFrame()
                    }
                case .string(let text):
                    guard let data = text.data(using: .utf8),
                          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                    if object["type"] as? String == "ready" {
                        isStreamingScreen = true
                    }
                @unknown default:
                    break
                }
            } catch {
                guard !Task.isCancelled else { return }
                isStreamingScreen = false
                let httpStatus = (task.response as? HTTPURLResponse)?.statusCode
                if task.closeCode.rawValue == 4401 || httpStatus == 401 {
                    // Wrong/missing token: stop hammering the server and let
                    // the pairing screen ask for a fresh token.
                    authRequired = true
                    screenStreamError = "Jeton d'accès requis pour le flux écran."
                    startScreenFallback()
                    return
                }
                // A 403/404 here means the route does not exist: the PC is
                // still running an older build of the server. Retry slowly
                // instead of hammering it, and say why.
                let delay: UInt64
                if httpStatus == 403 || httpStatus == 404 {
                    screenStreamError = "Flux écran indisponible : redémarrez le serveur Kixou."
                    delay = 5_000_000_000
                } else {
                    screenStreamError = "Flux interrompu, reconnexion…"
                    delay = 1_500_000_000
                }
                // The WebSocket may be blocked by the router, a VPN or a
                // firewall while plain HTTP works: keep a live picture thanks
                // to the polling fallback instead of a frozen placeholder.
                startScreenFallback()
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled else { return }
                startScreenStream(monitor: screenStreamConfig.monitor,
                                  quality: screenStreamConfig.quality,
                                  fps: screenStreamConfig.fps)
                return
            }
        }
    }

    // MARK: - HTTP frame fallback

    /// Watches for stalled WebSocket frames and switches to HTTP polling.
    private func startScreenWatchdog() {
        screenWatchdogTask?.cancel()
        screenWatchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard let self, !Task.isCancelled, self.isStreamingScreen else { return }
                let last = self.screenLastFrameAt ?? .distantPast
                let stalled = Date().timeIntervalSince(last) > 3.0
                if stalled && !self.screenFallbackActive {
                    self.startScreenFallback()
                } else if !stalled && self.screenFallbackActive {
                    self.stopScreenFallback()
                }
            }
        }
    }

    private func startScreenFallback() {
        guard screenFallbackTask == nil else { return }
        screenFallbackActive = true
        if screenStreamError == nil {
            screenStreamError = "Flux direct indisponible, capture HTTP utilisée."
        }
        let fps = max(1, min(2, screenStreamConfig.fps))
        screenFallbackTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                guard self.isStreamingScreen else { return }
                await self.fetchScreenFrameFallback(monitor: self.screenStreamConfig.monitor,
                                                    quality: self.screenStreamConfig.quality)
                try? await Task.sleep(nanoseconds: UInt64(1_000_000_000 / fps))
            }
        }
    }

    private func stopScreenFallback() {
        guard screenFallbackTask != nil else { return }
        screenFallbackActive = false
        screenFallbackTask?.cancel()
        screenFallbackTask = nil
        if screenStreamError == "Flux direct indisponible, capture HTTP utilisée." {
            screenStreamError = nil
        }
    }

    private func fetchScreenFrameFallback(monitor: Int, quality: String) async {
        let path = "/api/screen/frame?monitor=\(monitor)&quality=\(quality)"
        do {
            let data = try await request(path)
            guard !Task.isCancelled, isStreamingScreen else { return }
            if let image = UIImage(data: data) {
                screenImage = image
                screenLastFrameAt = Date()
                registerScreenFrame()
            }
        } catch {
            if let apiError = error as? APIError, case .server(let message) = apiError {
                screenStreamError = message
            }
        }
    }

    private func registerScreenFrame() {
        let now = Date()
        screenFrameTimes.append(now)
        screenFrameTimes.removeAll { now.timeIntervalSince($0) > 3 }
        guard screenFrameTimes.count > 2,
              let first = screenFrameTimes.first else { return }
        let span = now.timeIntervalSince(first)
        if span > 0.2 {
            screenStreamFPS = Double(screenFrameTimes.count - 1) / span
            adaptScreenQuality()
        }
    }

    /// Drops to low quality when the link cannot sustain the stream, and
    /// upgrades back to medium after two stable measurements.
    private func adaptScreenQuality() {
        guard adaptiveQuality, isStreamingScreen, !screenFallbackActive,
              screenStreamFPS > 0.5 else { return }
        let now = Date()
        guard now.timeIntervalSince(lastQualityAdaptation) > 6 else { return }
        let current = screenStreamConfig.quality
        if screenStreamFPS < 3, current != "low" {
            lastQualityAdaptation = now
            stableHighFPS = 0
            configureScreenStream(monitor: screenStreamConfig.monitor, quality: "low", fps: 8)
            showToast("Qualité vidéo réduite pour suivre le réseau", tone: .warning)
        } else if screenStreamFPS > 9, current == "low" {
            stableHighFPS += 1
            if stableHighFPS >= 2 {
                lastQualityAdaptation = now
                stableHighFPS = 0
                configureScreenStream(monitor: screenStreamConfig.monitor, quality: "medium", fps: 8)
                showToast("Qualité vidéo restaurée", tone: .success)
            }
        } else {
            stableHighFPS = 0
        }
    }

    func clickScreen(xPct: Double, yPct: Double, button: String = "left", double: Bool = false, monitor: Int = 1) async {
        await postAction("/api/screen/click", [
            "x_pct": xPct, "y_pct": yPct, "button": button, "double": double, "monitor_idx": monitor
        ])
    }

    func sendScreenKey(_ key: String) async {
        await postAction("/api/screen/key", ["key": key])
    }

    func sendScreenText(_ text: String) async {
        guard !text.isEmpty else { return }
        await postAction("/api/screen/text", ["text": text], success: "Texte envoyé")
    }

    func moveMouse(dx: Double, dy: Double) async {
        await postAction("/api/screen/move", ["dx": dx, "dy": dy])
    }

    func scrollMouse(amount: Double) async {
        await postAction("/api/screen/scroll", ["amount": amount])
    }

    func mouseButton(_ button: String = "left", action: String = "click") async {
        await postAction("/api/screen/button", ["button": button, "action": action])
    }

    func setDisplayMode(_ mode: String) async {
        await postAction("/api/screen/display", ["mode": mode], success: "Affichage : \(mode)")
    }

    // MARK: - Apps
    func fetchApps() async {
        if let value: AppsResponse = try? await get("/api/apps/list") { apps = value.apps }
    }

    func launchApp(_ id: String) async {
        guard await postAction("/api/apps/launch/\(id)", [:], success: "Application lancée") else { return }
        await fetchApps()
    }

    func killApp(_ id: String) async {
        guard await postAction("/api/apps/kill/\(id)", [:], success: "Application fermée") else { return }
        await fetchApps()
    }

    func addCustomApp(name: String, path: String) async {
        guard await postAction("/api/apps/custom", ["name": name, "launch_path": path], success: "Application ajoutée") else { return }
        await fetchApps()
    }

    func deleteCustomApp(_ id: String) async {
        guard await postAction("/api/apps/custom/delete/\(id)", [:], success: "Application supprimée") else { return }
        await fetchApps()
    }

    // MARK: - Terminal
    func runTerminal(_ command: String) async {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        rememberTerminalCommand(trimmed)
        terminalOutput += "\n> \(trimmed)\n"
        do {
            let result: TerminalResult = try await post("/api/terminal/exec", ["command": trimmed])
            terminalOutput += cleanTerminalOutput(result.output ?? "(aucune sortie)") + "\n"
            if let cwd = result.cwd { terminalCwd = "\(cwd)>" }
        } catch {
            terminalOutput += "[erreur] \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)\n"
        }
    }

    /// Removes ANSI colour/cursor sequences and normalises carriage returns
    /// produced by progress bars, so the SwiftUI text view stays readable.
    private func cleanTerminalOutput(_ text: String) -> String {
        var value = text.replacingOccurrences(of: "\r\n", with: "\n")
        value = value.replacingOccurrences(of: "\r", with: "\n")
        value = value.replacingOccurrences(
            of: "\u{001B}\\[[0-9;?]*[ -/]*[@-~]",
            with: "",
            options: .regularExpression
        )
        value = value.replacingOccurrences(
            of: "\u{001B}\\][^\u{0007}]*\u{0007}",
            with: "",
            options: .regularExpression
        )
        return value
    }

    private func rememberTerminalCommand(_ command: String) {
        terminalHistory.removeAll { $0 == command }
        terminalHistory.insert(command, at: 0)
        if terminalHistory.count > 60 { terminalHistory.removeLast(terminalHistory.count - 60) }
        UserDefaults.standard.set(terminalHistory, forKey: "kixou_terminal_history")
    }

    func toggleTerminalFavorite(_ command: String) {
        let clean = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if let index = terminalFavorites.firstIndex(of: clean) {
            terminalFavorites.remove(at: index)
            showToast("Favori retiré", tone: .info)
        } else {
            terminalFavorites.insert(clean, at: 0)
            showToast("Commande ajoutée aux favoris", tone: .success)
        }
        UserDefaults.standard.set(terminalFavorites, forKey: "kixou_terminal_favorites")
    }

    func clearTerminalHistory() {
        terminalHistory = []
        UserDefaults.standard.removeObject(forKey: "kixou_terminal_history")
    }

    func killTerminal() async {
        await postAction("/api/terminal/kill", [:], success: "Commande interrompue")
    }

    func clearTerminal() {
        terminalOutput = "Kixou PowerShell prêt.\n"
    }

    // MARK: - Dropzone
    func fetchDropzone() async {
        if let value: DropzoneResponse = try? await get("/api/dropzone/list") {
            dropzoneFiles = value.files
            diskGuard = value.guardInfo
        }
    }

    func deleteDropzoneFile(_ name: String) async {
        guard let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return }
        guard await postAction("/api/dropzone/delete/\(encoded)", [:], success: "Fichier supprimé") else { return }
        await fetchDropzone()
    }

    func openDropzoneFile(_ name: String) async {
        guard let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return }
        await postAction("/api/dropzone/open-file/\(encoded)", [:], success: "Ouverture sur le PC")
    }

    func openDropzoneFolder() async {
        await postAction("/api/dropzone/open-folder", [:], success: "Dossier ouvert sur le PC")
    }

    func renameDropzoneFile(_ name: String, to newName: String) async -> Bool {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.contains("/"), !clean.contains("\\") else {
            showToast("Nom de fichier invalide", tone: .warning)
            return false
        }
        guard await postAction("/api/dropzone/rename",
                               ["filename": name, "new_name": clean],
                               success: "Fichier renommé") else { return false }
        await fetchDropzone()
        return true
    }

    func executeDropzoneFile(_ name: String) async {
        guard let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return }
        guard await postAction("/api/dropzone/execute/\(encoded)", [:],
                               success: "Exécution lancée sur le PC") else { return }
        await fetchDropzone()
    }

    /// Downloads a file to the app's temp folder for QuickLook preview.
    func previewDropzoneFile(_ name: String) async -> URL? {
        guard let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(baseURL)/api/dropzone/download/\(encoded)") else { return nil }
        do {
            let data = try await authorizedData(url)
            let target = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try data.write(to: target, options: .atomic)
            return target
        } catch {
            fail(error)
            return nil
        }
    }

    /// Uploads several files sequentially, keeping the existing progress UI.
    func uploadDropzoneFiles(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        for url in urls {
            await uploadDropzoneFile(url)
        }
    }

    /// Hotspot SSID + passphrase for the Wi-Fi QR code (fetched on demand only).
    func fetchHotspotShare() async -> HotspotShare? {
        do {
            let value: HotspotShare = try await get("/api/hotspot/share")
            if value.available == false {
                let reason = value.reason ?? ""
                showToast(reason.isEmpty ? "Mot de passe du hotspot indisponible" : reason, tone: .error)
                return nil
            }
            return value
        } catch {
            fail(error)
            return nil
        }
    }

    /// Creates a short-lived signed download link for a Dropzone file.
    func createDropzoneShare(_ name: String, ttl: Int = 600) async -> FileShareLink? {
        do {
            let data = try await request("/api/dropzone/share", method: "POST",
                                         body: ["filename": name, "ttl_seconds": ttl])
            let share = try decoder.decode(DropzoneShare.self, from: data)
            guard let url = URL(string: baseURL + share.path) else {
                showToast("Lien de partage invalide", tone: .error)
                return nil
            }
            return FileShareLink(filename: share.filename,
                                 url: url,
                                 expiresAt: Date(timeIntervalSince1970: TimeInterval(share.expiresAt)))
        } catch {
            fail(error)
            return nil
        }
    }

    func uploadDropzoneFile(_ fileURL: URL) async {
        let accessing = fileURL.startAccessingSecurityScopedResource()
        defer { if accessing { fileURL.stopAccessingSecurityScopedResource() } }
        guard let fileData = try? Data(contentsOf: fileURL) else {
            showToast("Lecture du fichier impossible", tone: .error)
            return
        }
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileURL.lastPathComponent)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        guard let url = URL(string: "\(baseURL)/api/dropzone/upload") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if !apiToken.isEmpty {
            request.setValue(apiToken, forHTTPHeaderField: "X-Kixou-Token")
        }

        isUploading = true
        uploadProgress = 0
        uploadedFileName = fileURL.lastPathComponent
        let delegate = UploadDelegate()
        delegate.onProgress = { [weak self] value in
            Task { @MainActor in self?.uploadProgress = value }
        }
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        do {
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                delegate.onComplete = { result in continuation.resume(with: result) }
                session.uploadTask(with: request, from: body).resume()
            }
            _ = data
            uploadProgress = 1
            showToast("Envoyé : \(fileURL.lastPathComponent)", tone: .success)
            await fetchDropzone()
        } catch {
            fail(error)
        }
        session.finishTasksAndInvalidate()
        isUploading = false
    }

    func downloadDropzoneFile(_ name: String) async {
        guard let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(baseURL)/api/dropzone/download/\(encoded)") else { return }
        do {
            let data = try await authorizedData(url)
            let target = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try data.write(to: target, options: .atomic)
            shareURL = target
        } catch { fail(error) }
    }

    // MARK: - Clipboard
    func fetchClipboard() async {
        if let value: ClipboardResponse = try? await get("/api/clipboard") {
            clipboardText = value.text ?? ""
            showToast("Presse-papiers PC lu", tone: .success)
        }
    }

    func pushClipboard(_ text: String) async {
        guard await postAction("/api/clipboard", ["text": text], success: "Texte copié dans Windows") else { return }
    }

    // MARK: - Energy
    func fetchEnergy(days: Int) async {
        if let value: EnergySummary = try? await get("/api/energy/summary?days=\(days)") {
            energySummary = value
            if let config = value.config {
                energyConfig = config
            } else if let tariff = value.tariffEurKwh {
                energyConfig = EnergyConfig(tariffEurKwh: tariff)
            }
        }
        await fetchSavings(price: energyConfig.tariffEurKwh ?? 0.2516)
    }

    func fetchSavings(price: Double = 0.2516) async {
        if let value: EnergySavings = try? await get("/api/energy/savings?kwh_price=\(price)") {
            savings = value
        }
    }

    func saveEnergyTariff(_ tariff: Double) async {
        guard await postAction("/api/energy/config", ["tariff_eur_kwh": tariff], success: "Tarif enregistré") else { return }
        await fetchEnergy(days: energySummary?.days ?? 1)
    }

    func downloadEnergyCSV(days: Int = 7) async {
        guard let url = URL(string: "\(baseURL)/api/energy/export.csv?days=\(days)") else { return }
        do {
            let data = try await authorizedData(url)
            let target = FileManager.default.temporaryDirectory.appendingPathComponent("kixou-energy.csv")
            try data.write(to: target, options: .atomic)
            shareURL = target
        } catch { fail(error) }
    }

    // MARK: - Alerts
    func fetchAlerts() async {
        if let value: AlertsConfig = try? await get("/api/alerts/config") { alertsConfig = value }
    }

    func saveAlerts(enabled: Bool, token: String, chat: String, discord: String,
                    ntfyTopic: String, ntfyServer: String, events: [String: Bool]) async {
        var body: [String: Any] = [
            "enabled": enabled,
            "telegram_chat": chat,
            "ntfy_topic": ntfyTopic,
            "ntfy_server": ntfyServer,
            "events": events
        ]
        // Secrets are masked by the backend on read; only send them when re-entered.
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDiscord = discord.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanToken.isEmpty { body["telegram_token"] = cleanToken }
        if !cleanDiscord.isEmpty { body["discord_webhook"] = cleanDiscord }
        guard await postAction("/api/alerts/config", body, success: "Alertes enregistrées") else { return }
        await fetchAlerts()
    }

    func testAlerts() async {
        guard let result: SimpleStatus = try? await post("/api/alerts/test", [:]) else { return }
        let sent = ["ok", "sent"].contains((result.status ?? "").lowercased())
        showToast(sent ? "Alerte de test envoyée" : "Aucun canal configuré",
                  tone: sent ? .success : .warning)
    }

    // MARK: - HTTPS
    func fetchHttpsStatus() async {
        if let value: HttpsStatus = try? await get("/api/https/status") { httpsStatus = value }
    }

    func generateHTTPS() async {
        guard await postAction("/api/https/generate", [:], success: "Certificat généré") else { return }
        await fetchHttpsStatus()
    }

    func downloadCA() async {
        guard let url = URL(string: "\(baseURL)/api/https/ca") else { return }
        do {
            let data = try await authorizedData(url)
            let target = FileManager.default.temporaryDirectory.appendingPathComponent("kixou-ca.crt")
            try data.write(to: target, options: .atomic)
            shareURL = target
        } catch { fail(error) }
    }

    // MARK: - Diagnostics
    func runDiagnostics() async {
        do {
            let report: DiagnosticsReport = try await get("/api/diagnostics/run")
            diagnostics = report
            let verdict = report.verdict ?? "PASSED"
            showToast("Diagnostics : \(verdict)", tone: verdict == "PASSED" ? .success : verdict == "WARNING" ? .warning : .error)
        } catch { fail(error) }
    }

    func runRestoreDryRun() async {
        if let value: DryRunResult = try? await get("/api/system/restore-dryrun") {
            dryRun = value
            showToast(value.ok == true ? "Restauration d'urgence prête" : "Vérification incomplète",
                      tone: value.ok == true ? .success : .warning)
        }
    }

    // MARK: - Config
    func exportConfig() async {
        do {
            let data = try await request("/api/config/export")
            if let object = try? JSONSerialization.jsonObject(with: data),
               let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
               let text = String(data: pretty, encoding: .utf8) {
                exportedConfigText = text
                let target = FileManager.default.temporaryDirectory.appendingPathComponent("kixou-backup.json")
                try pretty.write(to: target, options: .atomic)
                shareURL = target
                showToast("Configuration exportée", tone: .success)
            }
        } catch { fail(error) }
    }

    func importConfig(jsonString: String) async {
        guard let data = jsonString.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            showToast("JSON invalide", tone: .error)
            return
        }
        guard await postAction("/api/config/import", object, success: "Configuration importée") else { return }
        await bootstrapAll()
    }

    // MARK: - Processes
    func fetchProcesses() async {
        if let value: ProcessesPayload = try? await get("/api/processes?limit=250") {
            processes = value.processes
            processSummary = value.summary
        }
    }

    func killProcess(pid: Int) async {
        guard await confirmSensitive("Confirmer l'arrêt du processus \(pid)") else { return }
        guard await postAction("/api/processes/kill", ["pid": pid], success: "Processus \(pid) terminé") else { return }
        await fetchProcesses()
    }

    func shedBloat() async {
        guard await postAction("/api/processes/shed-bloat", [:], success: "Bloatware réduit") else { return }
        await fetchProcesses()
    }

    func restoreBloat() async {
        guard await postAction("/api/processes/restore-bloat", [:], success: "Services restaurés") else { return }
        await fetchProcesses()
    }

    // MARK: - System power
    func emergencyShutdown() async {
        guard await confirmSensitive("Confirmer l'arrêt d'urgence du PC") else { return }
        _ = await postAction("/api/system/emergency-shutdown", [:])
        KixouLiveActivity.endShutdown()
    }

    func shutdown(timer: Int) async {
        guard await confirmSensitive("Confirmer l'arrêt du PC") else { return }
        let ok = await postAction("/api/system/shutdown", ["timer_seconds": timer],
                                  success: timer > 0 ? "Arrêt programmé dans \(timer / 60) min" : "Arrêt lancé")
        guard ok else { return }
        if timer > 0 {
            KixouLiveActivity.startShutdown(deadline: Date().addingTimeInterval(TimeInterval(timer)))
        } else {
            KixouLiveActivity.endShutdown()
        }
    }

    func cancelShutdown() async {
        let ok = await postAction("/api/system/shutdown-cancel", [:], success: "Arrêt annulé")
        if ok { KixouLiveActivity.endShutdown() }
    }

    func reboot(mode: String) async {
        guard await confirmSensitive("Confirmer le redémarrage du PC") else { return }
        let ok = await postAction("/api/system/reboot", ["mode": mode], success: "Redémarrage lancé")
        if ok { KixouLiveActivity.endShutdown() }
    }

    func sleep() async {
        guard await confirmSensitive("Confirmer la mise en veille") else { return }
        await postAction("/api/system/sleep", [:], success: "Mise en veille…")
    }

    func hibernate() async {
        guard await confirmSensitive("Confirmer l'hibernation") else { return }
        await postAction("/api/system/hibernate", [:], success: "Hibernation…")
    }

    func lockSession() async {
        guard await confirmSensitive("Confirmer le verrouillage de la session") else { return }
        await postAction("/api/system/lock", [:], success: "Session verrouillée")
    }

    // MARK: - Local power meter

    func fetchPowerMeter() async {
        if let value: PowerMeterStatus = try? await get("/api/power/meter") {
            powerMeter = value
        }
    }

    /// Saves the plug. An empty password keeps the one already stored; the
    /// backend only accepts a masked value on read, never on write.
    func savePowerMeter(enabled: Bool, driver: String, host: String,
                        username: String, password: String) async {
        var body: [String: Any] = [
            "enabled": enabled,
            "driver": driver,
            "host": host,
            "username": username
        ]
        let clean = password.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty && !clean.hasPrefix("••••") {
            body["password"] = clean
        }
        do {
            let value: PowerMeterStatus = try await post("/api/power/meter", body)
            powerMeter = value
            showToast(value.configured == true ? "Prise enregistrée" : "Prise désactivée", tone: .success)
        } catch {
            fail(error)
        }
    }

    func testPowerMeter() async {
        do {
            let result: PowerMeterTestResult = try await post("/api/power/meter/test", [:])
            if result.ok == true {
                showToast("Mesure reçue : \(Fmt.watts(result.watts, digits: 1))", tone: .success)
                KixouHaptics.success()
            } else {
                showToast(result.error ?? "Aucune mesure reçue", tone: .warning)
                KixouHaptics.warning()
            }
            await fetchPowerMeter()
        } catch {
            fail(error)
        }
    }

    // MARK: - Energy per application

    func fetchAppEnergy(limit: Int = 14) async {
        if let value: AppEnergyReport = try? await get("/api/energy/apps?limit=\(limit)") {
            appEnergy = value
        }
    }

    func resetAppEnergy() async {
        guard await postAction("/api/energy/apps/reset", [:], success: "Compteur remis à zéro",
                               queueable: false) else { return }
        await fetchAppEnergy()
    }

    // MARK: - Target wall power regulator

    func fetchPowerTarget() async {
        if let value: PowerTargetStatus = try? await get("/api/power/target") {
            powerTarget = value
        }
    }

    func savePowerTarget(enabled: Bool, targetWatts: Double, hysteresisWatts: Double) async {
        let body: [String: Any] = [
            "enabled": enabled,
            "target_watts": targetWatts,
            "hysteresis_watts": hysteresisWatts
        ]
        do {
            let value: PowerTargetStatus = try await post("/api/power/target", body)
            powerTarget = value
            showToast(enabled ? "Régulation activée" : "Régulation désactivée", tone: .success)
        } catch {
            fail(error)
        }
    }

    // MARK: - Monthly report

    func fetchMonthlyReport(days: Int = 30) async {
        if let value: MonthlyReport = try? await get("/api/report/month?days=\(days)") {
            monthlyReport = value
        }
    }

    func downloadMonthlyReport(days: Int = 30) async {
        guard let url = URL(string: "\(baseURL)/api/report/month.png?days=\(days)") else { return }
        do {
            let data = try await authorizedData(url)
            let name = "kixou-rapport-\(days)j.png"
            let target = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try data.write(to: target, options: .atomic)
            shareURL = target
        } catch {
            fail(error)
        }
    }

    func saveEnergySettings(tariff: Double, co2GPerKwh: Double) async {
        let body: [String: Any] = [
            "tariff_eur_kwh": tariff,
            "co2_g_per_kwh": co2GPerKwh
        ]
        guard await postAction("/api/energy/config", body, success: "Tarif enregistré") else { return }
        await fetchMonthlyReport(days: monthlyReport?.days ?? 30)
        await fetchEnergy(days: energySummary?.days ?? 1)
    }

    // MARK: - Lean 4 studio

    func fetchLeanStatus() async {
        do {
            let value: LeanStatus = try await get("/api/lean/status")
            leanStatus = value
            leanStatusError = nil
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            leanStatusError = message
        }
    }

    func runLean(code: String) async {
        guard !leanRunning else { return }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showToast("Écris du code Lean d'abord", tone: .warning)
            return
        }
        guard leanStatus.isAvailable else {
            showToast("Lean n'est pas disponible sur le PC", tone: .error)
            return
        }
        leanRunning = true
        leanRunError = nil
        leanResult = nil
        do {
            let result: LeanRunResult = try await post("/api/lean/run", ["code": code])
            leanResult = result
            if let version = result.version, !version.isEmpty {
                leanStatus.version = version
            }
            switch result.effectiveStatus {
            case "ok":
                if let warnings = result.warningCount, warnings > 0 {
                    showToast(result.message ?? "Code exécuté avec avertissement", tone: .warning)
                } else {
                    showToast("Code Lean exécuté", tone: .success)
                }
            case "stopped":
                break
            case "timeout", "busy":
                showToast(result.message ?? "Exécution interrompue", tone: .warning)
            default:
                showToast(result.message ?? result.error ?? "Le code Lean contient une erreur",
                          tone: .error)
            }
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            leanRunError = message
            showToast(message, tone: .error)
        }
        leanRunning = false
        await fetchLeanStatus()
    }

    func stopLean() async {
        do {
            let result: LeanStopResult = try await post("/api/lean/stop", [:])
            if result.stopped == true {
                showToast("Exécution arrêtée", tone: .warning)
            }
            await fetchLeanStatus()
        } catch {
            fail(error)
        }
    }

    // MARK: - Tweaks PC

    func fetchTweaks() async {
        do {
            let value: TweaksSnapshot = try await get("/api/tweaks")
            tweaks = value
            tweaksError = nil
        } catch {
            tweaksError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func replaceTweak(id: String, value: TweakValue) {
        guard var snapshot = tweaks else { return }
        var items = snapshot.tweaks ?? []
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].value = value
        snapshot.tweaks = items
        tweaks = snapshot
    }

    func applyTweak(id: String, value: TweakValue) async {
        guard !tweaksBusy else { return }
        let previous = tweaks
        replaceTweak(id: id, value: value)
        tweaksBusy = true
        defer { tweaksBusy = false }
        do {
            let snapshot: TweaksSnapshot = try await post("/api/tweaks/apply", ["id": id, "value": value.payload])
            tweaks = snapshot
            tweaksError = nil
            if let item = snapshot.items.first(where: { $0.id == id }) {
                showToast("« \(item.title) » appliqué", tone: .success)
            }
        } catch {
            tweaks = previous
            fail(error)
        }
    }

    func revertTweak(id: String) async {
        guard !tweaksBusy else { return }
        tweaksBusy = true
        defer { tweaksBusy = false }
        do {
            let snapshot: TweaksSnapshot = try await post("/api/tweaks/revert", ["id": id])
            tweaks = snapshot
            tweaksError = nil
            showToast("Valeur d'origine restaurée", tone: .success)
        } catch {
            fail(error)
            await fetchTweaks()
        }
    }

    func restoreTweaks() async {
        guard await confirmSensitive("Confirmer la restauration de tous les tweaks") else { return }
        guard !tweaksBusy else { return }
        tweaksBusy = true
        defer { tweaksBusy = false }
        do {
            let snapshot: TweaksSnapshot = try await post("/api/tweaks/restore", [:])
            tweaks = snapshot
            tweaksError = nil
            showToast("PC remis dans son état d'origine", tone: .success)
            await fetchTweaksDisplay()
        } catch {
            fail(error)
            await fetchTweaks()
        }
    }

    func restartExplorer() async {
        guard await confirmSensitive("Confirmer le redémarrage de l'explorateur Windows") else { return }
        guard !tweaksBusy else { return }
        tweaksBusy = true
        defer { tweaksBusy = false }
        do {
            let snapshot: TweaksSnapshot = try await post("/api/tweaks/restart-explorer", [:])
            tweaks = snapshot
            tweaksError = nil
            showToast("Explorateur Windows relancé", tone: .success)
        } catch {
            fail(error)
            await fetchTweaks()
        }
    }

    func fetchTweaksDisplay() async {
        if let value: TweakDisplayStatus = try? await get("/api/tweaks/display") {
            tweaksDisplay = value
        }
    }

    func applyTweaksDisplay(width: Int, height: Int, refresh: Int? = nil) async {
        guard !tweaksBusy else { return }
        tweaksBusy = true
        defer { tweaksBusy = false }
        var body: [String: Any] = ["width": width, "height": height]
        if let refresh { body["refresh"] = refresh }
        do {
            let value: TweakDisplayStatus = try await post("/api/tweaks/display", body)
            tweaksDisplay = value
            showToast("Résolution \(width) × \(height) appliquée", tone: .success)
        } catch {
            fail(error)
            await fetchTweaksDisplay()
        }
    }

    func restoreTweaksDisplay() async {
        guard await confirmSensitive("Confirmer le retour à la résolution d'origine") else { return }
        guard !tweaksBusy else { return }
        tweaksBusy = true
        defer { tweaksBusy = false }
        do {
            let value: TweakDisplayStatus = try await post("/api/tweaks/display/restore", [:])
            tweaksDisplay = value
            showToast("Résolution d'origine restaurée", tone: .success)
            await fetchTweaks()
        } catch {
            fail(error)
            await fetchTweaksDisplay()
        }
    }

    func fetchTweakServices() async {
        if let value: TweakServicesStatus = try? await get("/api/tweaks/services") {
            tweaksServices = value.services ?? []
        }
    }

    func controlTweakService(name: String, action: String) async {
        guard !tweaksBusy else { return }
        let previous = tweaksServices
        if let index = tweaksServices.firstIndex(where: { $0.name == name }) {
            tweaksServices[index].running = action == "start"
        }
        tweaksBusy = true
        defer { tweaksBusy = false }
        do {
            let value: TweakServicesStatus = try await post("/api/tweaks/services/\(name)", ["action": action])
            if let services = value.services { tweaksServices = services }
            showToast(action == "start" ? "Service démarré" : "Service arrêté", tone: .success)
        } catch {
            tweaksServices = previous
            fail(error)
            await fetchTweakServices()
        }
    }

    func fetchTweaksCache() async {
        if let value: TweakCacheStatus = try? await get("/api/tweaks/cache") {
            tweaksCache = value
        }
    }

    func cleanTweaksCache() async {
        guard await confirmSensitive("Confirmer le nettoyage des caches du PC") else { return }
        guard !tweaksBusy else { return }
        tweaksBusy = true
        defer { tweaksBusy = false }
        do {
            let value: TweakCacheStatus = try await post("/api/tweaks/cache/clean", [:])
            tweaksCache = value
            showToast("\(Fmt.bytes(value.freedBytes)) libérés", tone: .success)
            await fetchTweaksCrashes()
        } catch {
            fail(error)
            await fetchTweaksCache()
        }
    }

    func fetchTweaksCrashes() async {
        if let value: TweakCrashStatus = try? await get("/api/tweaks/crashes?limit=12") {
            tweaksCrashes = value.items ?? []
            tweaksCrashesAvailable = value.available != false
        }
    }

    // MARK: - Audit log

    func fetchAudit(limit: Int = 60) async {
        do {
            let value: AuditResponse = try await get("/api/audit?limit=\(limit)")
            auditEntries = value.entries
        } catch {
            fail(error)
        }
    }

    func clearAudit() async {
        guard await postAction("/api/audit/clear", [:], success: "Journal vidé", queueable: false) else { return }
        auditEntries = []
    }
}

// MARK: - Upload delegate

private final class UploadDelegate: NSObject, URLSessionDataDelegate {
    var onProgress: ((Double) -> Void)?
    var onComplete: ((Result<Data, Error>) -> Void)?
    private var buffer = Data()

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        buffer.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        onProgress?(min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            onComplete?(.failure(error))
        } else {
            onComplete?(.success(buffer))
        }
        onComplete = nil
    }
}
