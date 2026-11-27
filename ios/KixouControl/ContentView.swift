import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var api: KixouAPI
    @State private var showShutdownConfirm = false

    var body: some View {
        TabView {
            DashboardView()
                .tabItem { Label("Dashboard", systemImage: "bolt.fill") }

            ControlsView()
                .tabItem { Label("Contrôles", systemImage: "slider.horizontal.3") }

            NetworkTab()
                .tabItem { Label("Hotspot", systemImage: "wifi") }

            AppsTerminalView()
                .tabItem { Label("Apps", systemImage: "terminal.fill") }

            SystemTab()
                .tabItem { Label("Système", systemImage: "gearshape.fill") }
        }
        .safeAreaInset(edge: .top) {
            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(api.isConnected ? Color.green : Color.red)
                        .frame(width: 8, height: 8)
                    Text(api.isConnected ? "Connecté" : "Hors ligne")
                        .font(.caption.bold())
                }
                Spacer()
                Button(role: .destructive) {
                    showShutdownConfirm = true
                } label: {
                    Label("ARRÊT URGENCE", systemImage: "power")
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.red)
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
        }
        .confirmationDialog("Éteindre le PC instantanément ?", isPresented: $showShutdownConfirm, titleVisibility: .visible) {
            Button("Éteindre maintenant", role: .destructive) {
                Task { await api.emergencyShutdown() }
            }
            Button("Annuler", role: .cancel) {}
        }
    }
}

struct NetworkTab: View {
    @EnvironmentObject var api: KixouAPI
    @State private var newMac = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Contrôle Hotspot") {
                    LabeledContent("État", value: api.hotspotInfo.state ?? "Inconnu")
                    LabeledContent("SSID", value: api.hotspotInfo.ssid ?? "-")
                    HStack {
                        Button("Démarrer") { Task { await api.hotspotAction("start") } }
                        Spacer()
                        Button("Redémarrer") { Task { await api.hotspotAction("restart") } }
                        Spacer()
                        Button("Couper", role: .destructive) { Task { await api.hotspotAction("stop") } }
                    }
                    .buttonStyle(.bordered)
                    Button("Générer SSID Bbox aléatoire") {
                        Task { await api.hotspotAction("generate-bbox") }
                    }
                }

                if let ssid = api.hotspotInfo.ssid, !ssid.isEmpty {
                    Section("QR Code Wi-Fi") {
                        HStack {
                            Spacer()
                            QRCodeView(payload: "WIFI:T:WPA;S:\(ssid);P:\(api.hotspotInfo.passphrase ?? "");;")
                            Spacer()
                        }
                    }
                }

                Section("Liste blanche MAC") {
                    HStack {
                        TextField("AA:BB:CC:DD:EE:FF", text: $newMac)
                            .textInputAutocapitalization(.never)
                        Button("Ajouter") {
                            let trimmed = newMac.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                            guard !trimmed.isEmpty else { return }
                            var updated = api.whitelist
                            if !updated.contains(trimmed) { updated.append(trimmed) }
                            newMac = ""
                            Task { await api.saveWhitelist(updated) }
                        }
                    }
                    ForEach(api.whitelist, id: \.self) { mac in
                        Text(mac).font(.caption.monospaced())
                    }
                    .onDelete { idx in
                        var updated = api.whitelist
                        updated.remove(atOffsets: idx)
                        Task { await api.saveWhitelist(updated) }
                    }
                }

                Section("QoS & Bande passante") {
                    Toggle("Mode VIP Hotspot", isOn: Binding(
                        get: { api.qosStatus.vip_mode ?? false },
                        set: { v in Task { await api.setQosVip(v) } }
                    ))
                    Toggle("Bridage Jeux", isOn: Binding(
                        get: { api.qosStatus.game_throttling ?? false },
                        set: { v in Task { await api.setQosGameThrottle(v) } }
                    ))
                    Toggle("Pause Windows Update", isOn: Binding(
                        get: { api.qosStatus.updates_paused ?? false },
                        set: { v in Task { await api.pauseUpdates(v) } }
                    ))
                }

                Section("Sécurité Wi-Fi") {
                    Button("Scanner les appareils") { Task { await api.scanWifi() } }
                    ForEach(api.wifiDevices) { dev in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(dev.hostname ?? dev.ip ?? "Appareil").font(.subheadline)
                                Text(dev.mac ?? "").font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(dev.blocked == true ? "Débloquer" : "Bloquer", role: dev.blocked == true ? nil : .destructive) {
                                if let mac = dev.mac {
                                    Task { await api.blockWifi(mac: mac, block: dev.blocked != true) }
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                Section("Latence réseau") {
                    Button("Tester Ping (1.1.1.1)") { Task { await api.runPing() } }
                    if let p = api.pingResult {
                        LabeledContent("Résultat", value: p.ok ? "\(p.latency_ms ?? 0) ms" : "Échec")
                    }
                }

                Section("Journal Hotspot") {
                    Button("Actualiser") { Task { await api.fetchHotspotEvents() } }
                    ForEach(api.events) { ev in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ev.message).font(.subheadline)
                            Text(ev.timestamp).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Hotspot & Réseau")
            .task {
                await api.fetchHotspotInfo()
                await api.fetchHotspotEvents()
                await api.fetchWhitelist()
                await api.fetchQos()
                await api.fetchWifiSecurity()
            }
        }
    }
}

struct SystemTab: View {
    @EnvironmentObject var api: KixouAPI
    @State private var showImport = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Connexion au PC") {
                    TextField("IP du PC", text: $api.serverHost)
                        .keyboardType(.decimalPad)
                    TextField("Port", text: $api.serverPort)
                        .keyboardType(.numberPad)
                }

                Section("Scènes & Automatisation") {
                    ForEach(api.scenes) { sc in
                        Button(sc.name) { Task { await api.applyScene(sc.id) } }
                    }
                    ForEach(api.automationRules) { rule in
                        LabeledContent(rule.name, value: rule.enabled == true ? "Actif" : "Inactif")
                    }
                }

                Section("Watchdog Thermique & Alertes") {
                    LabeledContent("État Watchdog", value: api.watchdogStatus.running == true ? "Actif" : "Arrêté")
                    Button("Effacer le journal Watchdog") { Task { await api.clearWatchdogLog() } }
                    Button("Envoyer une alerte de test") { Task { await api.sendTestAlert() } }
                }

                Section("Alimentation PC") {
                    Button("Verrouiller session Windows") { Task { await api.systemLock() } }
                    Button("Mettre en veille") { Task { await api.systemSleep() } }
                    Button("Redémarrer le PC", role: .destructive) { Task { await api.systemReboot() } }
                }

                Section("Diagnostic Restauration (Dry-Run)") {
                    Button("Vérifier emergency_restore") {
                        Task { await api.runRestoreDryRun() }
                    }
                    if let dry = api.dryRun {
                        ForEach(dry.checks) { c in
                            LabeledContent(c.name, value: c.ok ? "OK (\(c.detail))" : "ERREUR (\(c.detail))")
                        }
                    }
                }

                Section("Sauvegarde Configuration") {
                    Button("Exporter la config JSON") {
                        Task { await api.exportConfig() }
                    }
                    if let txt = api.exportedConfigText {
                        ShareLink(item: txt) {
                            Label("Partager / Enregistrer le JSON", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button("Importer une config JSON") { showImport = true }
                }
            }
            .navigationTitle("Système")
            .task {
                await api.fetchScenes()
                await api.fetchAutomation()
                await api.fetchWatchdog()
            }
            .fileImporter(isPresented: $showImport, allowedContentTypes: [.json]) { result in
                if case .success(let url) = result,
                   url.startAccessingSecurityScopedResource() {
                    defer { url.stopAccessingSecurityScopedResource() }
                    if let str = try? String(contentsOf: url, encoding: .utf8) {
                        Task { await api.importConfig(jsonString: str) }
                    }
                }
            }
        }
    }
}
