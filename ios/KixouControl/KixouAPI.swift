import Foundation
import Combine
import UIKit

@MainActor
final class KixouAPI: ObservableObject {
    @Published var serverHost: String {
        didSet { UserDefaults.standard.set(serverHost, forKey: "kixou_host") }
    }
    @Published var serverPort: String {
        didSet { UserDefaults.standard.set(serverPort, forKey: "kixou_port") }
    }

    @Published var snapshot = TelemetrySnapshot()
    @Published var hotspotInfo = HotspotInfo()
    @Published var events: [HotspotEvent] = []
    @Published var whitelist: [String] = []
    @Published var pingResult: PingResult?
    @Published var dryRun: DryRunResult?
    @Published var savings: EnergySavings?
    @Published var processes: [ProcessItem] = []
    @Published var apps: [RemoteAppItem] = []
    @Published var nightActive = false
    @Published var clipboardText = ""
    @Published var terminalOutput = ""
    @Published var screenImage: UIImage?
    @Published var exportedConfigText: String?
    @Published var isConnected = false
    @Published var lastError: String?

    private var timer: Timer?

    init() {
        self.serverHost = UserDefaults.standard.string(forKey: "kixou_host") ?? "192.168.137.1"
        self.serverPort = UserDefaults.standard.string(forKey: "kixou_port") ?? "8080"
        startPolling()
    }

    var baseURL: String { "http://\(serverHost):\(serverPort)" }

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
            self.snapshot = try JSONDecoder().decode(TelemetrySnapshot.self, from: data)
            self.isConnected = true
            self.lastError = nil
        } catch {
            self.isConnected = false
            self.lastError = error.localizedDescription
        }
    }

    // MARK: - Power & System
    func setProfile(_ profile: String) async {
        await postJSON(path: "/api/profile", body: ["profile": profile])
        await fetchTelemetry()
    }

    func emergencyShutdown() async { await postJSON(path: "/api/system/emergency-shutdown", body: [:]) }
    func systemSleep() async { await postJSON(path: "/api/system/sleep", body: [:]) }
    func systemLock() async { await postJSON(path: "/api/system/lock", body: [:]) }
    func systemReboot() async { await postJSON(path: "/api/system/reboot", body: [:]) }

    func toggleNightMode(_ enable: Bool) async {
        await postJSON(path: "/api/night/toggle", body: ["active": enable])
        await fetchNightStatus()
    }

    func fetchNightStatus() async {
        if let res: NightStatus = await getJSON(path: "/api/night/status") {
            self.nightActive = res.active ?? false
        }
    }

    func setGpuLimit(watts: Int) async {
        await postJSON(path: "/api/limits/gpu", body: ["power_limit_w": watts])
    }

    func resetLimits() async {
        await postJSON(path: "/api/limits/reset", body: [:])
    }

    // MARK: - Display, Peripherals & Media
    func setScreen(on: Bool) async { await postJSON(path: on ? "/api/display/screen-on" : "/api/display/screen-off", body: [:]) }
    func setHardLock(_ locked: Bool) async { await postJSON(path: "/api/display/hard-lock", body: ["locked": locked]) }
    func setBrightness(_ level: Int) async { await postJSON(path: "/api/display/brightness", body: ["level": level]) }
    func setAudioMute(_ muted: Bool) async { await postJSON(path: "/api/peripherals/audio-mute", body: ["muted": muted]) }
    func setBluetooth(_ disabled: Bool) async { await postJSON(path: "/api/peripherals/bluetooth", body: ["disabled": disabled]) }
    func setWebcam(_ disabled: Bool) async { await postJSON(path: "/api/peripherals/webcam", body: ["disabled": disabled]) }
    func setRgbBlackout(_ off: Bool) async { await postJSON(path: "/api/peripherals/rgb-blackout", body: ["off": off]) }
    func setMouseBlock(_ blocked: Bool) async { await postJSON(path: "/api/peripherals/mouse-block", body: ["blocked": blocked]) }
    func setKeyboardBlock(_ blocked: Bool) async { await postJSON(path: "/api/peripherals/keyboard-block", body: ["blocked": blocked]) }
    func setVolume(_ vol: Int) async { await postJSON(path: "/api/media/volume", body: ["level": vol]) }
    func sendMediaKey(_ key: String) async { await postJSON(path: "/api/media/key", body: ["key": key]) }

    // MARK: - Clipboard & Screen Peek
    func fetchClipboard() async {
        guard let url = URL(string: "\(baseURL)/api/clipboard") else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let txt = obj["text"] as? String {
            self.clipboardText = txt
        }
    }

    func pushClipboard(_ text: String) async {
        await postJSON(path: "/api/clipboard", body: ["text": text])
    }

    func fetchScreenFrame() async {
        guard let url = URL(string: "\(baseURL)/api/screen/frame") else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let img = UIImage(data: data) {
            self.screenImage = img
        }
    }

    // MARK: - Hotspot & Network
    func fetchHotspotInfo() async {
        if let info: HotspotInfo = await getJSON(path: "/api/hotspot/info") {
            self.hotspotInfo = info
        }
    }

    func hotspotAction(_ action: String) async {
        await postJSON(path: "/api/hotspot/\(action)", body: [:])
        await fetchHotspotInfo()
    }

    func fetchHotspotEvents() async {
        guard let url = URL(string: "\(baseURL)/api/network/hotspot/events?limit=30") else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let decoded = try? JSONDecoder().decode([String: [HotspotEvent]].self, from: data) {
            self.events = decoded["events"] ?? []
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

    func runPing(target: String = "1.1.1.1") async {
        self.pingResult = await getJSON(path: "/api/network/ping?target=\(target)")
    }

    // MARK: - Apps, Processes & Terminal
    func fetchApps() async {
        guard let url = URL(string: "\(baseURL)/api/apps/list") else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let decoded = try? JSONDecoder().decode([String: [RemoteAppItem]].self, from: data) {
            self.apps = decoded["apps"] ?? []
        }
    }

    func launchApp(_ id: String) async { await postJSON(path: "/api/apps/launch/\(id)", body: [:]); await fetchApps() }
    func killApp(_ id: String) async { await postJSON(path: "/api/apps/kill/\(id)", body: [:]); await fetchApps() }

    func fetchProcesses() async {
        guard let url = URL(string: "\(baseURL)/api/processes/top") else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let decoded = try? JSONDecoder().decode([String: [ProcessItem]].self, from: data) {
            self.processes = decoded["processes"] ?? []
        }
    }

    func killProcess(pid: Int) async { await postJSON(path: "/api/processes/kill", body: ["pid": pid]); await fetchProcesses() }
    func shedBloat() async { await postJSON(path: "/api/processes/shed-bloat", body: [:]); await fetchProcesses() }
    func restoreBloat() async { await postJSON(path: "/api/processes/restore-bloat", body: [:]); await fetchProcesses() }

    func runTerminal(_ cmd: String) async {
        guard let url = URL(string: "\(baseURL)/api/terminal/exec") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["command": cmd])
        if let (data, _) = try? await URLSession.shared.data(for: req),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let out = (obj["stdout"] as? String ?? "") + "\n" + (obj["stderr"] as? String ?? "")
            self.terminalOutput = out.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    // MARK: - Diagnostics, Savings & Config
    func runRestoreDryRun() async { self.dryRun = await getJSON(path: "/api/system/restore-dryrun") }
    func fetchSavings() async { self.savings = await getJSON(path: "/api/energy/savings?kwh_price=0.25") }

    func exportConfig() async {
        guard let url = URL(string: "\(baseURL)/api/config/export") else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let text = String(data: data, encoding: .utf8) {
            self.exportedConfigText = text
        }
    }

    // MARK: - Helpers
    private func getJSON<T: Decodable>(path: String) async -> T? {
        guard let url = URL(string: "\(baseURL)\(path)") else { return nil }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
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
