import SwiftUI

/// Console : accueil natif en liste groupée. Profil + consommation en tête,
/// chiffres live, mesure, pilotage des écrans, scènes, protection et énergie.
struct HomeView: View {
    @EnvironmentObject var api: KixouAPI
    @EnvironmentObject var router: KixouRouter

    @State private var didLoad = false
    @State private var showEmergency = false
    @State private var showSceneEditor = false
    @State private var editingScene: KixouScene?
    @State private var prefillScene = false

    private var snapshot: TelemetrySnapshot { api.telemetry }
    private var power: PowerMetrics? { snapshot.power }
    private var cpu: CPUMetrics? { snapshot.cpu }
    private var gpu: GPUMetrics? { snapshot.gpu }
    private var network: NetworkMetrics? { snapshot.network }

    var body: some View {
        List {
            profileSection
            liveActivitySection
            liveSection
            measurementSection
            exploreSection
            scenesSection
            protectionSection
            energySection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Console")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ConnectionStatusButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    KixouHaptics.warning()
                    showEmergency = true
                } label: {
                    Image(systemName: "power")
                }
                .accessibilityLabel("Arrêt d'urgence")
            }
        }
        .refreshable { await loadAll() }
        .task {
            if !didLoad {
                didLoad = true
                await loadAll()
            }
        }
        .confirmationDialog("Éteindre le PC instantanément ?",
                            isPresented: $showEmergency,
                            titleVisibility: .visible) {
            Button("Éteindre maintenant", role: .destructive) {
                Task { await api.emergencyShutdown() }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("shutdown /s /f /t 0 — le serveur et le hotspot s'arrêteront immédiatement.")
        }
        .sheet(isPresented: $showSceneEditor) {
            SceneEditorView(existing: editingScene, prefill: prefillScene)
                .environmentObject(api)
        }
    }

    private func loadAll() async {
        async let telemetry: Void = api.fetchTelemetry()
        async let bootstrap: Void = api.fetchBootstrap()
        async let night: Void = api.fetchNight()
        async let watchdog: Void = api.fetchWatchdog()
        async let limits: Void = api.fetchLimits()
        async let energy: Void = api.fetchEnergy(days: 1)
        async let scenes: Void = api.fetchScenes()
        _ = await (telemetry, bootstrap, night, watchdog, limits, energy, scenes)
    }

    private var profileTitle: String {
        switch api.profile {
        case "SUPREME_ECO": return "Profil SUPRÊME · 1,2 GHz · 25 %"
        case "ULTRA_ECO": return "Profil ULTRA-ECO · 22 threads en C6"
        case "LIGHT_ECO": return "Profil LIGHT-ECO · 6 threads actifs"
        default: return "Profil STOCK · gaming complet"
        }
    }

    // MARK: - Profil

    private var profileSection: some View {
        Section {
            VStack(spacing: 14) {
                PowerDial(watts: power?.totalWallWatts, size: 170)
                ProfileRail(current: api.profile) { profile in
                    Task { await api.setProfile(profile) }
                }
                HStack(spacing: 8) {
                    StatusPill(text: api.isConnected ? "PC en ligne" : "PC hors ligne",
                               active: api.isConnected)
                    MeasurementBadge(source: power?.source)
                    Spacer(minLength: 4)
                    if api.isNightActive {
                        TechBadge(text: "NUIT", tone: .purple)
                    }
                }
                HStack(spacing: 10) {
                    ActionButton(title: api.isNightActive ? "Quitter la nuit" : "Mode nuit",
                                 icon: api.isNightActive ? "sun.max.fill" : "moon.stars.fill",
                                 filled: false) {
                        KixouHaptics.tap()
                        Task { await api.toggleNightMode(!api.isNightActive) }
                    }
                    ActionButton(title: "Arrêt", icon: "power", tone: .red, filled: false) {
                        KixouHaptics.warning()
                        showEmergency = true
                    }
                }
            }
            .padding(.vertical, 6)
        } footer: {
            Text(profileTitle)
        }
    }

    // MARK: - Live Activity (Dynamic Island)

    private var liveActivitySection: some View {
        Section {
            Toggle(isOn: $api.liveActivityOn) {
                Label("PC en direct (Dynamic Island)", systemImage: "rectangle.topthird.inset.filled")
            }
            .tint(KixouTheme.accent)
        } header: {
            Text("Live Activity")
        } footer: {
            Text("CPU, GPU, température et consommation dans la Dynamic Island et sur l'écran verrouillé, avec Mode nuit, Éco/Stock et Verrouiller.")
        }
    }

    // MARK: - Live

    private var liveSection: some View {
        Section("Live") {
            MetricRow(label: "CPU package",
                      value: "\(Fmt.number(power?.cpuPackageWatts, digits: 1)) W · \(Fmt.celsius(cpu?.packageTempC)) · \(Fmt.percent(cpu?.totalUsagePct))",
                      tone: .cyan)
            MetricRow(label: "GPU board",
                      value: "\(Fmt.number(power?.gpuBoardWatts, digits: 1)) W · \(Fmt.celsius(gpu?.coreTempC)) · \(gpu?.pstate ?? "P8")",
                      tone: .orange)
            MetricRow(label: "Hotspot",
                      value: "\(Fmt.number(network?.hotspotTotalMbps, digits: 1)) Mbps · \(network?.activeClientsCount ?? 0) client(s)",
                      tone: .green)
            MetricRow(label: "VRAM",
                      value: "\(Fmt.number(gpu?.vramPercent, digits: 0)) % · \(Fmt.number((gpu?.vramUsedMb ?? 0) / 1024, digits: 1)) / \(Fmt.number((gpu?.vramTotalMb ?? 0) / 1024, digits: 1)) Go",
                      tone: .orange)
            MetricRow(label: "RAM",
                      value: "\(Fmt.number(snapshot.memory?.percent, digits: 0)) % · \(Fmt.number((snapshot.memory?.usedMb ?? 0) / 1024, digits: 1)) / \(Fmt.number((snapshot.memory?.totalMb ?? 0) / 1024, digits: 1)) Go",
                      tone: .green)
            MetricRow(label: "Économisé",
                      value: "\(Fmt.number(power?.lifetimeWhSaved ?? power?.cumulativeWhSaved, digits: 1)) Wh · cumul à vie",
                      tone: .green)
        }
    }

    // MARK: - Mesure

    private var measurementSection: some View {
        let measured = api.telemetry.power?.isMeasured == true
        return Section {
            MetricRow(label: "Puissance murale", value: Fmt.watts(power?.totalWallWatts, digits: 1))
            MetricRow(label: "Source",
                      value: measured
                        ? (api.powerMeter.driverLabel.isEmpty ? "Prise locale" : api.powerMeter.driverLabel)
                        : "Estimation CPU + GPU")
            if let target = api.telemetry.powerTarget, target.enabled == true {
                MetricRow(label: "Cible",
                          value: Fmt.watts(target.targetWatts, digits: 0),
                          tone: .green)
            }
            NavigationLink {
                PowerMeterView()
            } label: {
                Label("Prise connectée", systemImage: "powerplug")
            }
            NavigationLink {
                TargetPowerView()
            } label: {
                Label("Cible de puissance", systemImage: "target")
            }
            NavigationLink {
                AppEnergyView()
            } label: {
                Label("Énergie par app", systemImage: "chart.bar.fill")
            }
        } header: {
            Text("Mesure")
        } footer: {
            Text(measured ? "Valeur mesurée par la prise locale." : "Valeur estimée à partir du CPU et du GPU.")
        }
    }

    // MARK: - Explorer

    private var exploreSection: some View {
        Section("Pilotage") {
            NavigationLink { NightView() } label: {
                Label("Mode nuit", systemImage: "moon.stars")
            }
            NavigationLink { ScreenView() } label: {
                Label("Écran distant", systemImage: "display")
            }
            NavigationLink { FilesView() } label: {
                Label("Fichiers", systemImage: "folder")
            }
            NavigationLink { SystemView() } label: {
                Label("Système", systemImage: "gearshape")
            }
            NavigationLink { EnergyView() } label: {
                Label("Énergie", systemImage: "chart.bar")
            }
            NavigationLink { NetworkView() } label: {
                Label("Réseau", systemImage: "wifi")
            }
        }
    }

    // MARK: - Scènes

    private var scenesSection: some View {
        Section {
            if api.scenes.isEmpty {
                EmptyStateRow(text: "Aucune scène configurée.")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(api.scenes) { scene in
                            SceneChip(scene: scene,
                                      onEdit: { value in
                                          editingScene = value
                                          showSceneEditor = true
                                      },
                                      onDelete: { value in
                                          Task { await api.deleteScene(value) }
                                      })
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            }
            HStack(spacing: 10) {
                MiniButton(title: "Nouvelle", icon: "plus") {
                    editingScene = nil
                    prefillScene = false
                    showSceneEditor = true
                }
                MiniButton(title: "État actuel", icon: "camera") {
                    editingScene = nil
                    prefillScene = true
                    showSceneEditor = true
                }
                Spacer(minLength: 0)
            }
        } header: {
            Text("Scènes")
        }
    }

    // MARK: - Protection

    private var protectionSection: some View {
        let alert = api.telemetry.watchdogAlert ?? api.watchdog.activeAlert
        let level = (alert?.level ?? "normal").lowercased()
        let color = level == "critical" ? KixouTheme.red : (level == "warning" ? KixouTheme.orange : KixouTheme.green)
        return Section {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: alert == nil ? "checkmark.shield" : "exclamationmark.triangle")
                    .foregroundStyle(color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(alert?.message ?? "Aucune alerte thermique")
                        .font(.body)
                        .foregroundStyle(KixouTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Arrêt d'urgence à \(Fmt.int(api.watchdog.config?.shutdownCpuC ?? 90)) °C")
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                }
                Spacer(minLength: 0)
            }
            ForEach(api.watchdog.recentEvents.prefix(2)) { event in
                HStack(alignment: .top, spacing: 10) {
                    Text(event.formattedTime ?? Fmt.clock(event.timestamp))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(KixouTheme.secondary)
                    Text(event.message ?? event.type ?? "")
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .lineLimit(2)
                }
            }
        } header: {
            Text("Protection thermique")
        } footer: {
            Text(level == "critical" ? "Alerte critique" : (level == "warning" ? "Alerte" : "Surveillance active"))
        }
    }

    // MARK: - Énergie

    private var energySection: some View {
        Section("Énergie") {
            MetricRow(label: "Économie instantanée",
                      value: "\(Fmt.number(api.savings?.savedW, digits: 0)) W",
                      tone: .green)
            MetricRow(label: "Par mois",
                      value: Fmt.eur(api.savings?.savedEurMonth, digits: 2),
                      tone: .green)
        }
    }
}
