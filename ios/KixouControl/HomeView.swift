import SwiftUI

struct HomeView: View {
    @EnvironmentObject var api: KixouAPI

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

    private let profiles: [(id: String, title: String, subtitle: String, icon: String)] = [
        ("SUPREME_ECO", "SUPRÊME", "1,2 GHz · 25 %", "leaf"),
        ("ULTRA_ECO", "ULTRA-ECO", "22 threads parked", "leaf"),
        ("LIGHT_ECO", "LIGHT-ECO", "6 threads actifs", "leaf"),
        ("STOCK_GAMING", "STOCK", "Gaming complet", "flame")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    instrumentCard
                    scenesCard
                    quickAccess
                    telemetryCard
                    profileCard
                    energyCard
                    protectionCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .background(KixouBackground())
            .navigationTitle("Control Center")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ConnectionStatusButton()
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
    }

    private func loadAll() async {
        await api.fetchTelemetry()
        await api.fetchBootstrap()
        await api.fetchNight()
        await api.fetchWatchdog()
        await api.fetchLimits()
        await api.fetchEnergy(days: 1)
        await api.fetchScenes()
    }

    // MARK: - Scenes

    private var scenesCard: some View {
        KixouCard(title: "Scènes", icon: "sparkles",
                  badge: "\(api.scenes.count)",
                  badgeTone: .cyan) {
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
            }

            HStack(spacing: 8) {
                ActionButton(title: "Nouvelle scène", icon: "plus", tone: .cyan, filled: false) {
                    editingScene = nil
                    prefillScene = false
                    showSceneEditor = true
                }
                ActionButton(title: "État actuel", icon: "camera.fill", tone: .purple, filled: false) {
                    editingScene = nil
                    prefillScene = true
                    showSceneEditor = true
                }
            }
        }
    }

    // MARK: - Instrument

    private var instrumentCard: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Kixou Station")
                        .font(.system(size: 13))
                        .foregroundStyle(KixouTheme.secondary)
                    Text(profileTitle)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(KixouTheme.text)
                }
                Spacer()
                HStack(spacing: 6) {
                    StatusDot(active: api.isConnected)
                    Text(api.isConnected ? "En ligne" : "Hors ligne")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(api.isConnected ? KixouTheme.green : KixouTheme.red)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Fmt.number(power?.totalWallWatts, digits: 1))
                        .font(.system(size: 56, weight: .medium, design: .monospaced))
                        .foregroundStyle(KixouTheme.text)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                    Text("W")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(KixouTheme.muted)
                }
                Text("consommation murale")
                    .font(.system(size: 13))
                    .foregroundStyle(KixouTheme.muted)
            }

            BaselineRail(watts: power?.totalWallWatts)

            HStack(spacing: 16) {
                instrumentStat(value: Fmt.celsius(cpu?.packageTempC),
                               label: "CPU \(Fmt.percent(cpu?.totalUsagePct))")
                instrumentStat(value: Fmt.celsius(gpu?.coreTempC),
                               label: "GPU \(gpu?.pstate ?? "P8")")
                instrumentStat(value: "\(network?.activeClientsCount ?? 0)",
                               label: "clients")
            }

            HStack(spacing: 12) {
                Button {
                    KixouHaptics.tap()
                    Task { await api.toggleNightMode(!api.isNightActive) }
                } label: {
                    Label(api.isNightActive ? "Quitter le mode nuit" : "Mode nuit",
                          systemImage: api.isNightActive ? "sun.max" : "moon")
                        .font(.system(size: 15, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(KixouTheme.cardRaised,
                                    in: RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                                .strokeBorder(KixouTheme.stroke, lineWidth: 1)
                        }
                        .foregroundStyle(KixouTheme.text)
                }
                .buttonStyle(KixouPressStyle())

                Button {
                    KixouHaptics.warning()
                    showEmergency = true
                } label: {
                    Label("Arrêter", systemImage: "power")
                        .font(.system(size: 15, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(KixouTheme.red.opacity(0.10),
                                    in: RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                                .strokeBorder(KixouTheme.red.opacity(0.28), lineWidth: 1)
                        }
                        .foregroundStyle(KixouTheme.red)
                }
                .buttonStyle(KixouPressStyle())
            }
        }
        .padding(20)
        .background(KixouTheme.card, in: RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous)
                .strokeBorder(KixouTheme.stroke, lineWidth: 1)
        }
    }

    private func instrumentStat(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.system(size: 15, weight: .medium, design: .monospaced))
                .foregroundStyle(KixouTheme.text)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(KixouTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var profileTitle: String {
        switch api.profile {
        case "SUPREME_ECO": return "Profil SUPRÊME"
        case "ULTRA_ECO": return "Profil ULTRA-ECO"
        case "LIGHT_ECO": return "Profil LIGHT-ECO"
        default: return "Profil STOCK"
        }
    }

    // MARK: - Quick actions

    private var quickAccess: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: "Accès rapide")
            VStack(spacing: 0) {
                NavigationLink { NightView() } label: {
                    quickRow(title: "Mode nuit", detail: "Silence et économie", icon: "moon")
                }
                Divider().overlay(KixouTheme.stroke)
                NavigationLink { ScreenView() } label: {
                    quickRow(title: "Écran distant", detail: "Capture, trackpad et clavier", icon: "display")
                }
                Divider().overlay(KixouTheme.stroke)
                NavigationLink { FilesView() } label: {
                    quickRow(title: "Fichiers", detail: "Dropzone et presse-papiers", icon: "folder")
                }
                Divider().overlay(KixouTheme.stroke)
                NavigationLink { SystemView() } label: {
                    quickRow(title: "Système", detail: "Boot, alertes et diagnostic", icon: "gearshape")
                }
            }
            .background(KixouTheme.card, in: RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous)
                    .strokeBorder(KixouTheme.stroke, lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous))
        }
    }

    private func quickRow(title: String, detail: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(KixouTheme.muted)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15))
                    .foregroundStyle(KixouTheme.text)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(KixouTheme.muted.opacity(0.7))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    // MARK: - Telemetry

    private var telemetryCard: some View {
        KixouCard(title: "Télémétrie") {
            VStack(spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    figure(label: "CPU",
                           value: Fmt.number(power?.cpuPackageWatts, digits: 1),
                           unit: "W",
                           detail: "\(Fmt.int(cpu?.packageTempC)) °C · \(Fmt.number(cpu?.totalUsagePct, digits: 0)) %")
                    Divider().overlay(KixouTheme.stroke)
                    figure(label: "GPU",
                           value: Fmt.number(power?.gpuBoardWatts, digits: 1),
                           unit: "W",
                           detail: "\(Fmt.int(gpu?.coreTempC)) °C · \(gpu?.pstate ?? "P8")")
                }
                Divider().overlay(KixouTheme.stroke)
                HStack(alignment: .top, spacing: 16) {
                    figure(label: "Hotspot",
                           value: Fmt.number(network?.hotspotTotalMbps, digits: 1),
                           unit: "Mbps",
                           detail: "\(network?.activeClientsCount ?? 0) client(s)")
                    Divider().overlay(KixouTheme.stroke)
                    figure(label: "Économisé",
                           value: Fmt.number(power?.lifetimeWhSaved ?? power?.cumulativeWhSaved, digits: 1),
                           unit: "Wh",
                           detail: "Cumul",
                           tone: .green)
                }
            }
        }
    }

    private func figure(label: String, value: String, unit: String?, detail: String,
                        tone: KixouTone = .neutral) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(KixouTheme.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 24, weight: .medium, design: .monospaced))
                    .foregroundStyle(tone == .neutral ? KixouTheme.text : tone.color)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let unit {
                    Text(unit)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(KixouTheme.muted)
                }
            }
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(KixouTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Profile

    private var profileCard: some View {
        Menu {
            ForEach(profiles.indices, id: \.self) { index in
                let profile = profiles[index]
                Button {
                    KixouHaptics.tap()
                    Task { await api.setProfile(profile.id) }
                } label: {
                    Label("\(profile.title) — \(profile.subtitle)",
                          systemImage: api.profile == profile.id ? "checkmark.circle" : profile.icon)
                }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "cpu")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(KixouTheme.muted)
                    .frame(width: 20)
                Text("Profil de puissance")
                    .font(.system(size: 15))
                    .foregroundStyle(KixouTheme.text)
                Spacer(minLength: 8)
                Text(profileTitle.replacingOccurrences(of: "Profil ", with: ""))
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(KixouTheme.accent)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(KixouTheme.muted)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .background(KixouTheme.card, in: RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous)
                    .strokeBorder(KixouTheme.stroke, lineWidth: 1)
            }
        }
    }

    // MARK: - Energy

    private var energyCard: some View {
        KixouCard(title: "Énergie") {
            HStack(alignment: .top, spacing: 16) {
                figure(label: "Économie",
                       value: Fmt.number(api.savings?.savedW, digits: 0),
                       unit: "W",
                       detail: "vs stock \(Fmt.number(api.savings?.baselineW, digits: 0)) W",
                       tone: .green)
                Divider().overlay(KixouTheme.stroke)
                figure(label: "Par mois",
                       value: Fmt.number(api.savings?.savedEurMonth, digits: 2),
                       unit: "€",
                       detail: "Base 30 jours")
            }
        }
    }

    // MARK: - Protection

    private var protectionCard: some View {
        let alert = api.telemetry.watchdogAlert ?? api.watchdog.activeAlert
        let level = (alert?.level ?? "normal").lowercased()
        return KixouCard(title: "Protection thermique",
                         badge: level == "critical" ? "Critique" : level == "warning" ? "Alerte" : "OK",
                         badgeTone: level == "critical" ? .red : level == "warning" ? .orange : .green) {
            if let message = alert?.message {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(level == "critical" ? KixouTheme.red : KixouTheme.orange)
                    Text(message)
                        .font(.system(size: 14))
                        .foregroundStyle(level == "critical" ? KixouTheme.red : KixouTheme.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(KixouTheme.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Aucune alerte thermique")
                            .font(.system(size: 15))
                            .foregroundStyle(KixouTheme.text)
                        Text("Arrêt d'urgence à \(Fmt.int(api.watchdog.config?.shutdownCpuC ?? 90)) °C")
                            .font(.system(size: 12))
                            .foregroundStyle(KixouTheme.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if !api.watchdog.recentEvents.isEmpty {
                Divider().overlay(KixouTheme.stroke)
                VStack(spacing: 8) {
                    ForEach(api.watchdog.recentEvents.prefix(3)) { event in
                        HStack(alignment: .top, spacing: 10) {
                            Text(event.formattedTime ?? Fmt.clock(event.timestamp))
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(KixouTheme.muted)
                            Text(event.message ?? event.type ?? "")
                                .font(.system(size: 13))
                                .foregroundStyle(KixouTheme.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }
}
