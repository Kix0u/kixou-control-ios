import SwiftUI

/// Console 4.0 : l'accueil repensé. Une jauge, un rail de profils, la grille
/// de pilotage, la grille « Explorer » qui ouvre toutes les autres catégories,
/// puis les chiffres live, les scènes, la protection et l'énergie.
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
                exploreSection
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

    // MARK: - Hero

    private var heroCard: some View {
        KixouCard(accent: api.isNightActive ? KixouTheme.purple : KixouTheme.accent) {
            VStack(spacing: 18) {
                HStack(spacing: 8) {
                    StatusPill(text: api.isConnected ? "PC en ligne" : "PC hors ligne",
                               active: api.isConnected)
                    MeasurementBadge(source: power?.source)
                    Spacer(minLength: 4)
                    TechBadge(text: api.isNightActive ? "NUIT" : "SURVEILLANCE",
                              tone: api.isNightActive ? .purple : .neutral)
                }

                PowerDial(watts: power?.totalWallWatts, size: 220)

                HStack(spacing: 8) {
                    heroStat(label: "CPU",
                             value: Fmt.celsius(cpu?.packageTempC),
                             detail: Fmt.percent(cpu?.totalUsagePct),
                             icon: "cpu",
                             tone: .cyan)
                    heroStat(label: "GPU",
                             value: Fmt.celsius(gpu?.coreTempC),
                             detail: gpu?.pstate ?? "P8",
                             icon: "display",
                             tone: .orange)
                    heroStat(label: "Clients",
                             value: "\(network?.activeClientsCount ?? 0)",
                             detail: "hotspot",
                             icon: "wifi",
                             tone: .green)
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
        }
    }

    private func heroStat(label: String, value: String, detail: String,
                          icon: String, tone: KixouTone) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(tone.color)
                Text(label.uppercased())
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(KixouTheme.text)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(detail)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(KixouTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(KixouTheme.stroke, lineWidth: 1))
    }

    // MARK: - Commandes

    private var commandsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ConsoleSectionHeader(title: "Pilotage", trailing: "actions directes")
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
            }
        }
    }

    // MARK: - Explorer toutes les catégories

    private var exploreSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ConsoleSectionHeader(title: "Explorer", trailing: "toutes les catégories")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)], spacing: 10) {
                NavigationLink { EnergyView() } label: {
                    CommandTile(title: "Énergie",
                                detail: "Consommation, coût, rapport",
                                icon: "chart.bar",
                                tone: .green)
                }
                .buttonStyle(KixouPressStyle())

                NavigationLink { NetworkView() } label: {
                    CommandTile(title: "Réseau",
                                detail: "Hotspot, double réseau, diagnostic",
                                icon: "wifi",
                                tone: .cyan)
                }
                .buttonStyle(KixouPressStyle())

                NavigationLink { IOSTweaksHomeView() } label: {
                    CommandTile(title: "Tweaks iOS",
                                detail: "MobileGestalt, thèmes, fichiers",
                                icon: "wrench.and.screwdriver",
                                badge: "iOS",
                                tone: .purple)
                }
                .buttonStyle(KixouPressStyle())

                Button {
                    KixouHaptics.tap()
                    router.select(.modules)
                } label: {
                    CommandTile(title: "Modules",
                                detail: "Tweaks iOS et WorkSlop",
                                icon: "square.stack.3d.up.fill",
                                badge: "Hub",
                                tone: .orange)
                }
                .buttonStyle(KixouPressStyle())
            }

            Button {
                KixouHaptics.tap()
                router.select(.autre)
            } label: {
                KixouCard {
                    KixouLinkRow(title: "Autre · toutes les catégories",
                                 subtitle: "Annuaire complet des onglets et des écrans",
                                 icon: "square.grid.2x2",
                                 badge: "Tout",
                                 tone: .cyan)
                }
            }
            .buttonStyle(KixouPressStyle())
        }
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
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
        }
        .frame(maxWidth: .infinity, minHeight: 40)
        .background(Capsule().fill(KixouTheme.accent.opacity(0.10)))
        .overlay(Capsule().strokeBorder(KixouTheme.accent.opacity(0.26), lineWidth: 1))
        .foregroundStyle(KixouTheme.accent)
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
