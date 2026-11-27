import SwiftUI

struct ContentView: View {
    @EnvironmentObject var api: KixouAPI
    @State private var showShutdownConfirm = false

    var body: some View {
        TabView {
            DashboardTab()
                .tabItem { Label("Dashboard", systemImage: "bolt.fill") }

            NetworkTab()
                .tabItem { Label("Hotspot", systemImage: "wifi") }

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

struct DashboardTab: View {
    @EnvironmentObject var api: KixouAPI

    var body: some View {
        NavigationStack {
            List {
                Section("Profils de puissance") {
                    HStack(spacing: 10) {
                        ProfileButton(title: "ULTRA-ECO", color: .green, active: api.snapshot.profile == "ULTRA_ECO") {
                            Task { await api.setProfile("ULTRA_ECO") }
                        }
                        ProfileButton(title: "LIGHT-ECO", color: .orange, active: api.snapshot.profile == "LIGHT_ECO") {
                            Task { await api.setProfile("LIGHT_ECO") }
                        }
                        ProfileButton(title: "STOCK", color: .blue, active: api.snapshot.profile == "STOCK_GAMING" || api.snapshot.profile == "STOCK") {
                            Task { await api.setProfile("STOCK_GAMING") }
                        }
                    }
                }

                Section("Télémétrie") {
                    LabeledContent("CPU", value: String(format: "%.0f°C • %.1f W", api.snapshot.cpu_temp_c ?? 0, api.snapshot.cpu_power_w ?? 0))
                    LabeledContent("GPU", value: String(format: "%.0f°C • %.1f W", api.snapshot.gpu_temp_c ?? 0, api.snapshot.gpu_power_w ?? 0))
                    LabeledContent("Hotspot", value: String(format: "%.1f Mbps • %d clients", api.snapshot.hotspot_total_mbps ?? 0, api.snapshot.active_clients_count ?? 0))
                }

                if let s = api.savings {
                    Section("Économies estimées (0.25 €/kWh)") {
                        LabeledContent("Puissance économisée", value: String(format: "%.1f W", s.saved_w))
                        LabeledContent("Par jour", value: String(format: "%.2f kWh (%.2f €)", s.saved_kwh_day, s.saved_eur_day))
                        LabeledContent("Par mois", value: String(format: "%.2f €", s.saved_eur_month))
                    }
                }
            }
            .navigationTitle("Kixou Control")
        }
    }
}

struct ProfileButton: View {
    let title: String
    let color: Color
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(active ? color : color.opacity(0.2))
                .foregroundColor(active ? .white : color)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}

struct NetworkTab: View {
    @EnvironmentObject var api: KixouAPI
    @State private var wifiSSID = "Bbox-Kixou"
    @State private var wifiPass = ""
    @State private var newMac = ""

    var body: some View {
        NavigationStack {
            List {
                Section("QR Code Wi-Fi Hotspot") {
                    TextField("SSID", text: $wifiSSID)
                    SecureField("Mot de passe", text: $wifiPass)
                    HStack {
                        Spacer()
                        QRCodeView(payload: "WIFI:T:WPA;S:\(wifiSSID);P:\(wifiPass);;")
                        Spacer()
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

                Section("Latence réseau") {
                    Button("Tester Ping (1.1.1.1)") {
                        Task { await api.runPing() }
                    }
                    if let p = api.pingResult {
                        LabeledContent("Résultat", value: p.ok ? "\(p.latency_ms ?? 0) ms" : "Échec")
                    }
                }

                Section("Journal Hotspot") {
                    Button("Actualiser les événements") {
                        Task { await api.fetchHotspotEvents() }
                    }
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
                await api.fetchHotspotEvents()
                await api.fetchWhitelist()
            }
        }
    }
}

struct SystemTab: View {
    @EnvironmentObject var api: KixouAPI

    var body: some View {
        NavigationStack {
            Form {
                Section("Connexion au PC") {
                    TextField("IP du PC", text: $api.serverHost)
                        .keyboardType(.decimalPad)
                    TextField("Port", text: $api.serverPort)
                        .keyboardType(.numberPad)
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
                }
            }
            .navigationTitle("Système")
        }
    }
}
