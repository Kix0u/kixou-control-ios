import SwiftUI

/// Console v2 home: one dial, one profile rail, four commands, four live
/// figures, then the supporting cards. Everything else lives one level down.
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: KixouSpace.section) {
                    ConsoleHeader(eyebrow: "Kixou · Station 01",
                                  title: "Console",
                                  subtitle: profileTitle,
                                  trailing: AnyView(ConnectionStatusButton()))
                    heroCard
                    ProfileRail(current: api.profile) { profile in
                        Task { await api.setProfile(profile) }
                    }
                    commandsSection
                    liveSection
                    measurementSection
                    scenesSection
                    protectionSection
                    energySection
                }
                .padding(.horizontal, KixouTheme.gutter)
                .padding(.top, KixouSpace.xs)
                .padding(.bottom, KixouSpace.xxl)
            }
            .scrollIndicators(.hidden)
            .background(KixouBackground())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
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
        async let telemetry: Void = api.fetchTelemetry()
        async let bootstrap: Void = api.fetchBootstrap()
        async let night: Void = api.fetchNight()
        async let watchdog: Void = api.fetchWatchdog()
        async let limits: Void = api.fetchLimits()
        async let energy: Void = api.fetchEnergy(days: 1)
        async let scenes: Void = api.fetchScenes()
        async let tweaks: Void = api.fetchTweaks()
        _ = await (telemetry, bootstrap, night, watchdog, limits, energy, scenes, tweaks)
    }

    private var profileTitle: String {
        switch api.profile {
        case "SUPREME_ECO": return "Profil SUPRÊME · 1,2 GHz · 25 %"
        case "ULTRA_ECO": return "Profil ULTRA-ECO · 22 threads en C6"
        case "LIGHT_ECO": return "Profil LIGHT-ECO · 6 threads actifs"
        default: return "Profil STOCK · gaming complet"
        }
    }

    // MARK: - Hero

    private var heroCard: some View {
        VStack(spacing: 18) {
            HStack(spacing: 8) {
                StatusPill(text: api.isConnected ? "PC en ligne" : "PC hors ligne",
                           active: api.isConnected)
                MeasurementBadge(source: power?.source)
                Spacer(minLength: 4)
                Text(api.isNightActive ? "NUIT" : "SURVEILLANCE")
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(1.3)
                    .foregroundStyle(api.isNightActive ? KixouTheme.accent : KixouTheme.muted)
            }

            PowerDial(watts: power?.totalWallWatts)

            HStack(spacing: 0) {
                heroStat(label: "CPU",
                         value: Fmt.celsius(cpu?.packageTempC),
                         detail: Fmt.percent(cpu?.totalUsagePct))
                heroDivider
                heroStat(label: "GPU",
                         value: Fmt.celsius(gpu?.coreTempC),
                         detail: gpu?.pstate ?? "P8")
                heroDivider
                heroStat(label: "CLIENTS",
                         value: "\(network?.activeClientsCount ?? 0)",
                         detail: "hotspot")
            }

            HStack(spacing: 10) {
                Button {
                    KixouHaptics.tap()
                    Task { await api.toggleNightMode(!api.isNightActive) }
                } label: {
                    Label(api.isNightActive ? "Quitter la nuit" : "Mode nuit",
                          systemImage: api.isNightActive ? "sun.max" : "moon.stars")
                        .font(.system(size: 14, weight: .medium))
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
                    Label("Arrêt", systemImage: "power")
                        .font(.system(size: 14, weight: .medium))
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
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x181B21), KixouTheme.card],
                                     startPoint: .top,
                                     endPoint: .bottom))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(KixouTheme.stroke, lineWidth: 1)
        }
    }

    private func heroStat(label: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 9, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(KixouTheme.muted)
            Text(value)
                .font(.system(size: 15, weight: .medium, design: .monospaced))
                .foregroundStyle(KixouTheme.text)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(detail)
                .font(.system(size: 10))
                .foregroundStyle(KixouTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heroDivider: some View {
        Rectangle()
            .fill(KixouTheme.stroke)
            .frame(width: 1, height: 38)
            .padding(.horizontal, 10)
    }

    // MARK: - Commands

    private var commandsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ConsoleSectionHeader(title: "Commandes")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)], spacing: 10) {
                NavigationLink { NightView() } label: {
                    CommandTile(title: "Mode nuit",
                                detail: "Silence, écrans, périphériques",
                                icon: "moon.stars",
                                badge: api.isNightActive ? "Actif" : nil,
                                tone: api.isNightActive ? .cyan : .neutral)
                }
                .buttonStyle(KixouPressStyle())

                NavigationLink { ScreenView() } label: {
                    CommandTile(title: "Écran distant",
                                detail: "Capture, trackpad, clavier",
                                icon: "display",
                                badge: api.isConnected ? "Live" : nil,
                                tone: .green)
                }
                .buttonStyle(KixouPressStyle())

                NavigationLink { FilesView() } label: {
                    CommandTile(title: "Fichiers",
                                detail: "Dropzone et presse-papiers",
                                icon: "folder")
                }
                .buttonStyle(KixouPressStyle())

                NavigationLink { SystemView() } label: {
                    CommandTile(title: "Système",
                                detail: "Boot, processus, diagnostic",
                                icon: "gearshape")
                }
                .buttonStyle(KixouPressStyle())

                NavigationLink { TweaksView() } label: {
                    CommandTile(title: "Tweaks",
                                detail: "Réglages réversibles du PC",
                                icon: "wrench.and.screwdriver",
                                badge: tweaksBadge,
                                tone: .cyan)
                }
                .buttonStyle(KixouPressStyle())
            }
        }
    }

    private var tweaksBadge: String? {
        let changed = api.tweaks?.changed ?? 0
        return changed > 0 ? "\(changed) mod." : nil
    }

    // MARK: - Live

    private var liveSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ConsoleSectionHeader(title: "Live", trailing: "échantillon 10 s")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)], spacing: 10) {
                MetricTile(label: "CPU package",
                           value: Fmt.number(power?.cpuPackageWatts, digits: 1),
                           unit: "W",
                           detail: "\(Fmt.celsius(cpu?.packageTempC)) · \(Fmt.percent(cpu?.totalUsagePct))")
                MetricTile(label: "GPU board",
                           value: Fmt.number(power?.gpuBoardWatts, digits: 1),
                           unit: "W",
                           detail: "\(Fmt.celsius(gpu?.coreTempC)) · \(gpu?.pstate ?? "P8")")
                MetricTile(label: "Hotspot",
                           value: Fmt.number(network?.hotspotTotalMbps, digits: 1),
                           unit: "Mbps",
                           detail: "\(network?.activeClientsCount ?? 0) client(s)")
                MetricTile(label: "Économisé",
                           value: Fmt.number(power?.lifetimeWhSaved ?? power?.cumulativeWhSaved, digits: 1),
                           unit: "Wh",
                           detail: "cumul à vie",
                           tone: .green)
                MetricTile(label: "VRAM",
                           value: Fmt.number(gpu?.vramPercent, digits: 0),
                           unit: "%",
                           detail: "\(Fmt.number((gpu?.vramUsedMb ?? 0) / 1024, digits: 1)) / \(Fmt.number((gpu?.vramTotalMb ?? 0) / 1024, digits: 1)) Go",
                           tone: .orange)
                MetricTile(label: "RAM",
                           value: Fmt.number(snapshot.memory?.percent, digits: 0),
                           unit: "%",
                           detail: "\(Fmt.number((snapshot.memory?.usedMb ?? 0) / 1024, digits: 1)) / \(Fmt.number((snapshot.memory?.totalMb ?? 0) / 1024, digits: 1)) Go",
                           tone: .green)
            }
        }
    }

    // MARK: - Mesure

    private var measurementSection: some View {
        let measured = api.telemetry.power?.isMeasured == true
        return VStack(alignment: .leading, spacing: 10) {
            ConsoleSectionHeader(title: "Mesure", trailing: measured ? "prise" : "estimée")
            KixouCard(title: "Puissance murale", icon: "power",
                      badge: measured ? "MESURÉ" : "ESTIMÉ",
                      badgeTone: measured ? .green : .neutral) {
                MetricRow(label: "Murale", value: Fmt.watts(power?.totalWallWatts, digits: 1))
                MetricRow(label: "Source",
                          value: measured
                            ? (api.powerMeter.driverLabel.isEmpty ? "Prise locale" : api.powerMeter.driverLabel)
                            : "Estimation CPU + GPU")
                if let target = api.telemetry.powerTarget, target.enabled == true {
                    MetricRow(label: "Cible",
                              value: Fmt.watts(target.targetWatts, digits: 0),
                              tone: .green)
                }

                HStack(spacing: 10) {
                    NavigationLink {
                        PowerMeterView()
                    } label: {
                        linkPill("Prise")
                    }
                    .buttonStyle(KixouPressStyle())

                    NavigationLink {
                        TargetPowerView()
                    } label: {
                        linkPill("Cible")
                    }
                    .buttonStyle(KixouPressStyle())

                    NavigationLink {
                        AppEnergyView()
                    } label: {
                        linkPill("Wh par app")
                    }
                    .buttonStyle(KixouPressStyle())
                }
            }
        }
    }

    private func linkPill(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(KixouTheme.cardRaised,
                        in: RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                    .strokeBorder(KixouTheme.stroke, lineWidth: 1)
            }
            .foregroundStyle(KixouTheme.text)
    }

    // MARK: - Scenes

    private var scenesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ConsoleSectionHeader(title: "Scènes", trailing: "\(api.scenes.count)")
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
        }
    }

    // MARK: - Protection

    private var protectionSection: some View {
        let alert = api.telemetry.watchdogAlert ?? api.watchdog.activeAlert
        let level = (alert?.level ?? "normal").lowercased()
        let color = level == "critical" ? KixouTheme.red : (level == "warning" ? KixouTheme.orange : KixouTheme.green)
        return KixouCard(title: "Protection thermique",
                         badge: level == "critical" ? "Critique" : level == "warning" ? "Alerte" : "OK",
                         badgeTone: level == "critical" ? .red : level == "warning" ? .orange : .green) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: alert == nil ? "checkmark.shield" : "exclamationmark.triangle")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(color)
                VStack(alignment: .leading, spacing: 3) {
                    Text(alert?.message ?? "Aucune alerte thermique")
                        .font(.system(size: 14))
                        .foregroundStyle(alert == nil ? KixouTheme.text : color)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Arrêt d'urgence à \(Fmt.int(api.watchdog.config?.shutdownCpuC ?? 90)) °C")
                        .font(.system(size: 11))
                        .foregroundStyle(KixouTheme.muted)
                }
                Spacer(minLength: 0)
            }

            if !api.watchdog.recentEvents.isEmpty {
                Hairline()
                VStack(spacing: 8) {
                    ForEach(api.watchdog.recentEvents.prefix(2)) { event in
                        HStack(alignment: .top, spacing: 10) {
                            Text(event.formattedTime ?? Fmt.clock(event.timestamp))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(KixouTheme.muted)
                            Text(event.message ?? event.type ?? "")
                                .font(.system(size: 12))
                                .foregroundStyle(KixouTheme.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .lineLimit(2)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Energy

    private var energySection: some View {
        KixouCard(title: "Énergie", badge: "vs stock 115 W", badgeTone: .green) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Économie")
                        .font(.system(size: 11))
                        .foregroundStyle(KixouTheme.muted)
                    Text("\(Fmt.number(api.savings?.savedW, digits: 0)) W")
                        .font(.system(size: 24, weight: .medium, design: .monospaced))
                        .foregroundStyle(KixouTheme.green)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text("instantanée")
                        .font(.system(size: 11))
                        .foregroundStyle(KixouTheme.muted)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 3) {
                    Text("Par mois")
                        .font(.system(size: 11))
                        .foregroundStyle(KixouTheme.muted)
                    Text(Fmt.eur(api.savings?.savedEurMonth, digits: 2))
                        .font(.system(size: 24, weight: .medium, design: .monospaced))
                        .foregroundStyle(KixouTheme.text)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text("projection")
                        .font(.system(size: 11))
                        .foregroundStyle(KixouTheme.muted)
                }
            }
        }
    }
}
