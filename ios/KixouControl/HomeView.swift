import SwiftUI

struct HomeView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var didLoad = false
    @State private var showEmergency = false

    private var snapshot: TelemetrySnapshot { api.telemetry }
    private var power: PowerMetrics? { snapshot.power }
    private var cpu: CPUMetrics? { snapshot.cpu }
    private var gpu: GPUMetrics? { snapshot.gpu }
    private var network: NetworkMetrics? { snapshot.network }
    private var cpuLoad: Double { min(100, max(0, cpu?.totalUsagePct ?? 0)) }

    private let profiles: [(id: String, title: String, subtitle: String, icon: String)] = [
        ("ULTRA_ECO", "ULTRA-ECO", "22 threads parked", "leaf.fill"),
        ("LIGHT_ECO", "LIGHT-ECO", "6 threads actifs", "leaf.circle.fill"),
        ("STOCK_GAMING", "STOCK", "Gaming complet", "flame.fill")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    heroCard
                    quickActions
                    liveGrid
                    profileCard
                    energyCard
                    activityCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 28)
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
        }
    }

    private func loadAll() async {
        await api.fetchTelemetry()
        await api.fetchBootstrap()
        await api.fetchNight()
        await api.fetchWatchdog()
        await api.fetchLimits()
        await api.fetchEnergy(days: 1)
    }

    // MARK: - Hero

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("KIXOU STATION")
                        .font(.caption.weight(.semibold))
                        .tracking(1.4)
                        .foregroundStyle(.white.opacity(0.62))
                    Text(heroSubtitle)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                }
                Spacer()
                HStack(spacing: 6) {
                    Circle()
                        .fill(api.isConnected ? KixouTheme.green : KixouTheme.red)
                        .frame(width: 8, height: 8)
                    Text(api.isConnected ? "EN LIGNE" : "HORS LIGNE")
                        .font(.caption2.weight(.bold))
                        .tracking(0.5)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.white.opacity(0.14), in: Capsule())
            }

            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(Fmt.number(power?.totalWallWatts, digits: 0))
                            .font(.system(size: 58, weight: .bold, design: .rounded))
                            .contentTransition(.numericText())
                        Text("W")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    Text("consommation murale")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                }
                Spacer(minLength: 0)
                Gauge(value: cpuLoad, in: 0...100) {
                    Image(systemName: "cpu")
                } currentValueLabel: {
                    Text("\(Int(cpuLoad))%")
                        .font(.caption2.weight(.bold))
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .tint(.white)
                .frame(width: 70, height: 70)
            }

            HStack(spacing: 8) {
                heroStat(icon: "thermometer.medium", value: Fmt.celsius(cpu?.packageTempC), label: "CPU")
                heroStat(icon: "thermometer.high", value: Fmt.celsius(gpu?.coreTempC), label: "GPU")
                heroStat(icon: "wifi", value: "\(network?.activeClientsCount ?? 0)", label: "clients")
            }

            HStack(spacing: 10) {
                Button {
                    KixouHaptics.tap()
                    Task { await api.toggleNightMode(!api.isNightActive) }
                } label: {
                    Label(api.isNightActive ? "Quitter le mode nuit" : "Mode nuit",
                          systemImage: api.isNightActive ? "sun.max.fill" : "moon.stars.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(KixouPressStyle())

                Button {
                    KixouHaptics.warning()
                    showEmergency = true
                } label: {
                    Label("Arrêt", systemImage: "power")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(KixouTheme.red.opacity(0.22), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(KixouTheme.red.opacity(0.35), lineWidth: 1)
                        }
                }
                .buttonStyle(KixouPressStyle())
            }
            .foregroundStyle(.white)
        }
        .padding(20)
        .background {
            ZStack {
                MeshGradient(
                    width: 3,
                    height: 3,
                    points: [
                        SIMD2<Float>(0, 0), SIMD2<Float>(0.5, 0), SIMD2<Float>(1, 0),
                        SIMD2<Float>(0, 0.5), SIMD2<Float>(0.5, 0.5), SIMD2<Float>(1, 0.5),
                        SIMD2<Float>(0, 1), SIMD2<Float>(0.5, 1), SIMD2<Float>(1, 1)
                    ],
                    colors: [
                        Color(hex: 0x0B1220), Color(hex: 0x0E4A5A), Color(hex: 0x111B33),
                        Color(hex: 0x0C3B4A), Color(hex: 0x1D5E6E), Color(hex: 0x3B2C6E),
                        Color(hex: 0x080C14), Color(hex: 0x12203A), Color(hex: 0x1A1230)
                    ]
                )
                LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.55)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1)
        }
        .shadow(color: KixouTheme.cyan.opacity(0.22), radius: 26, y: 14)
    }

    private var heroSubtitle: String {
        guard api.isConnected else { return "En attente du PC" }
        switch api.profile {
        case "ULTRA_ECO": return "Profil ULTRA-ECO"
        case "LIGHT_ECO": return "Profil LIGHT-ECO"
        default: return "Profil STOCK"
        }
    }

    private func heroStat(icon: String, value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2.weight(.semibold))
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.55))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Quick actions

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Accès rapide")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                      spacing: 12) {
                NavigationLink {
                    NightView()
                } label: {
                    quickTile(title: "Mode nuit", subtitle: "Silence & économie",
                              icon: "moon.stars.fill", tone: .purple)
                }
                .buttonStyle(KixouPressStyle())

                NavigationLink {
                    ScreenView()
                } label: {
                    quickTile(title: "Écran distant", subtitle: "Contrôle du PC",
                              icon: "display", tone: .cyan)
                }
                .buttonStyle(KixouPressStyle())

                NavigationLink {
                    FilesView()
                } label: {
                    quickTile(title: "Fichiers", subtitle: "Dropzone & partage",
                              icon: "folder.fill", tone: .orange)
                }
                .buttonStyle(KixouPressStyle())

                NavigationLink {
                    SystemView()
                } label: {
                    quickTile(title: "Système", subtitle: "Boot, alertes, diagnostic",
                              icon: "gearshape.2.fill", tone: .green)
                }
                .buttonStyle(KixouPressStyle())
            }
        }
    }

    private func quickTile(title: String, subtitle: String, icon: String, tone: KixouTone) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tone.color)
                .frame(width: 38, height: 38)
                .background(tone.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(KixouTheme.text)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        }
    }

    // MARK: - Live grid

    private var liveGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Télémétrie live")
            TwoColumnGrid {
                KpiCard(label: "CPU", value: Fmt.number(power?.cpuPackageWatts, digits: 1), unit: "W",
                        detail: "\(Fmt.int(cpu?.packageTempC)) °C · \(Fmt.number(cpu?.totalUsagePct, digits: 0)) %",
                        icon: "cpu", tone: .green)
                KpiCard(label: "GPU", value: Fmt.number(power?.gpuBoardWatts, digits: 1), unit: "W",
                        detail: "\(Fmt.int(gpu?.coreTempC)) °C · \(gpu?.pstate ?? "P8")",
                        icon: "rectangle.inset.filled.and.person.filled", tone: .orange)
                KpiCard(label: "Hotspot", value: Fmt.number(network?.hotspotTotalMbps, digits: 1), unit: "Mbps",
                        detail: "\(network?.activeClientsCount ?? 0) client(s)",
                        icon: "wifi", tone: .cyan)
                KpiCard(label: "Économisé", value: Fmt.number(power?.cumulativeWhSaved, digits: 1), unit: "Wh",
                        detail: "Depuis le démarrage", icon: "leaf.fill", tone: .purple)
            }
        }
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
                          systemImage: api.profile == profile.id ? "checkmark.circle.fill" : profile.icon)
                }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "cpu")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(KixouTheme.accent)
                    .frame(width: 38, height: 38)
                    .background(KixouTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Profil de puissance")
                        .font(.caption)
                        .foregroundStyle(KixouTheme.muted)
                    Text(profileTitle)
                        .font(.headline)
                        .foregroundStyle(KixouTheme.text)
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KixouTheme.muted)
            }
            .padding(16)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(.white.opacity(0.08), lineWidth: 1)
            }
        }
    }

    private var profileTitle: String {
        switch api.profile {
        case "ULTRA_ECO": return "ULTRA-ECO"
        case "LIGHT_ECO": return "LIGHT-ECO"
        default: return "STOCK"
        }
    }

    // MARK: - Energy

    private var energyCard: some View {
        KixouCard(title: "Énergie", icon: "leaf.fill", badge: "ECO", badgeTone: .green) {
            TwoColumnGrid {
                KpiCard(label: "Économie", value: Fmt.number(api.savings?.savedW, digits: 0), unit: "W",
                        detail: "vs stock \(Fmt.number(api.savings?.baselineW, digits: 0)) W",
                        icon: "bolt.slash.fill", tone: .green)
                KpiCard(label: "Par mois", value: Fmt.number(api.savings?.savedEurMonth, digits: 2), unit: "€",
                        detail: "Base 30 jours", icon: "eurosign.circle.fill", tone: .orange)
                KpiCard(label: "Aujourd'hui", value: Fmt.number(api.energySummary?.today?.kwh, digits: 2), unit: "kWh",
                        detail: Fmt.eur(api.energySummary?.today?.costEur, digits: 2),
                        icon: "sun.max.fill", tone: .cyan)
                KpiCard(label: "Puissance moy.", value: Fmt.number(api.energySummary?.today?.avgW, digits: 0), unit: "W",
                        detail: "Pic \(Fmt.number(api.energySummary?.today?.peakW, digits: 0)) W",
                        icon: "gauge.with.dots.needle.33percent", tone: .purple)
            }
        }
    }

    // MARK: - Activity

    private var activityCard: some View {
        let alert = api.telemetry.watchdogAlert ?? api.watchdog.activeAlert
        let level = (alert?.level ?? "normal").lowercased()
        return KixouCard(title: "Protection thermique", icon: "shield.checkered",
                         badge: level == "critical" ? "CRITIQUE" : level == "warning" ? "ALERTE" : "OK",
                         badgeTone: level == "critical" ? .red : level == "warning" ? .orange : .green) {
            if let message = alert?.message {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(level == "critical" ? KixouTheme.red : KixouTheme.orange)
                    Text(message)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(level == "critical" ? KixouTheme.red : KixouTheme.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.shield.fill")
                        .foregroundStyle(KixouTheme.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Aucune alerte thermique")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(KixouTheme.text)
                        Text("Watchdog actif · arrêt d'urgence à \(Fmt.int(api.watchdog.config?.shutdownCpuC ?? 90)) °C")
                            .font(.caption)
                            .foregroundStyle(KixouTheme.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if !api.watchdog.recentEvents.isEmpty {
                Divider().overlay(KixouTheme.stroke)
                VStack(spacing: 8) {
                    ForEach(api.watchdog.recentEvents.prefix(3)) { event in
                        HStack(alignment: .top, spacing: 8) {
                            Text(event.formattedTime ?? Fmt.clock(event.timestamp))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(KixouTheme.muted)
                            Text(event.message ?? event.type ?? "")
                                .font(.caption)
                                .foregroundStyle(KixouTheme.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }
}
