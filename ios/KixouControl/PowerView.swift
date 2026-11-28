import SwiftUI
import Charts

struct PowerView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var gpuWatts: Double = 115
    @State private var gpuMin: Double = 60
    @State private var gpuMax: Double = 200
    @State private var cpuPercent: Double = 100
    @State private var cpuBoost = true

    @State private var warnTemp: Double = 70
    @State private var critTemp: Double = 80
    @State private var shutdownTemp: Double = 90
    @State private var autoKill = false
    @State private var didLoad = false

    private var snapshot: TelemetrySnapshot { api.telemetry }
    private var power: PowerMetrics? { snapshot.power }
    private var cpu: CPUMetrics? { snapshot.cpu }
    private var gpu: GPUMetrics? { snapshot.gpu }
    private var network: NetworkMetrics? { snapshot.network }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    scenesCard
                    profilesCard
                    kpiGrid
                    limitsCard
                    chartCard(
                        title: "Consommation",
                        icon: "bolt.fill",
                        series: [
                            ("Wall", api.wallHistory, KixouTheme.cyan),
                            ("CPU", api.cpuPowerHistory, KixouTheme.green),
                            ("GPU", api.gpuPowerHistory, KixouTheme.orange)
                        ],
                        unit: "W"
                    )
                    chartCard(
                        title: "Températures",
                        icon: "thermometer.medium",
                        series: [
                            ("CPU", api.cpuTempHistory, KixouTheme.cyan),
                            ("GPU", api.gpuTempHistory, KixouTheme.orange),
                            ("NVMe", api.nvmeTempHistory, KixouTheme.purple)
                        ],
                        unit: "°C"
                    )
                    chartCard(
                        title: "Débit Hotspot",
                        icon: "wifi",
                        series: [
                            ("Down", api.netRxHistory, KixouTheme.green),
                            ("Up", api.netTxHistory, KixouTheme.cyan)
                        ],
                        unit: "Mbps"
                    )
                    siliconCard
                    watchdogCard
                }
                .padding(14)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.hidden)
            .background(KixouBackground())
            .navigationTitle("Puissance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await loadAll() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .tint(KixouTheme.cyan)
                }
            }
            .refreshable { await loadAll() }
            .task {
                if !didLoad {
                    didLoad = true
                    await loadAll()
                }
            }
        }
    }

    private func loadAll() async {
        await api.fetchTelemetry()
        await api.fetchScenes()
        await api.fetchLimits()
        await api.fetchWatchdog()
        applyLimits()
        applyWatchdog()
    }

    private func applyLimits() {
        let gpuLimits = api.limits.gpu
        gpuMin = gpuLimits?.minWatts ?? 60
        gpuMax = max(gpuMin + 5, gpuLimits?.maxWatts ?? 200)
        gpuWatts = min(gpuMax, max(gpuMin, gpuLimits?.currentWatts ?? gpuLimits?.configuredWatts ?? 115))
        cpuPercent = min(100, max(5, api.limits.cpu?.maxPercent ?? 100))
        cpuBoost = api.limits.cpu?.boostEnabled ?? true
    }

    private func applyWatchdog() {
        guard let config = api.watchdog.config else { return }
        warnTemp = config.warnCpuC ?? 70
        critTemp = config.critCpuC ?? 80
        shutdownTemp = config.shutdownCpuC ?? 90
        autoKill = config.autoKillRunaway ?? false
    }

    // MARK: - Scenes

    private var scenesCard: some View {
        KixouCard(title: "Scènes", icon: "sparkles", badge: api.lastScene?.uppercased() ?? "AUCUNE",
                  badgeTone: api.lastScene == nil ? .neutral : .cyan) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8),
                                GridItem(.flexible(), spacing: 8),
                                GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(displayScenes) { scene in
                    Button {
                        Task { await api.applyScene(scene.id) }
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: sceneSymbol(scene.icon))
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(scene.id == api.lastScene ? KixouTheme.cyan : KixouTheme.muted)
                            Text(scene.label ?? scene.id.capitalized)
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .foregroundStyle(KixouTheme.text)
                                .lineLimit(1)
                            Text(scene.hint ?? "")
                                .font(.system(size: 8, weight: .medium, design: .rounded))
                                .foregroundStyle(KixouTheme.muted)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .frame(height: 22)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(scene.id == api.lastScene ? KixouTheme.cyan.opacity(0.12) : KixouTheme.cardRaised)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(scene.id == api.lastScene ? KixouTheme.cyan.opacity(0.4) : KixouTheme.stroke,
                                                      lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var displayScenes: [SceneItem] {
        if !api.scenes.isEmpty { return api.scenes }
        return [
            SceneItem(id: "gaming", label: "Gaming", icon: "gamepad", hint: "Stock complet", active: false),
            SceneItem(id: "work", label: "Travail", icon: "briefcase", hint: "Light eco", active: false),
            SceneItem(id: "night", label: "Nuit", icon: "moon", hint: "Silence total", active: false),
            SceneItem(id: "away", label: "Absence", icon: "shield", hint: "Ultra eco", active: false),
            SceneItem(id: "stream", label: "Stream", icon: "cast", hint: "Latence min.", active: false)
        ]
    }

    private func sceneSymbol(_ icon: String?) -> String {
        switch icon ?? "" {
        case "gamepad": return "gamecontroller.fill"
        case "briefcase": return "briefcase.fill"
        case "moon": return "moon.stars.fill"
        case "shield": return "shield.lefthalf.filled"
        case "cast": return "dot.radiowaves.left.and.right"
        default: return "sparkles"
        }
    }

    // MARK: - Profiles

    private var profilesCard: some View {
        KixouCard(title: "Profil de puissance", icon: "cpu", badge: profileLabel, badgeTone: profileTone) {
            HStack(spacing: 8) {
                profileButton(title: "ULTRA-ECO", subtitle: "22 threads parked", profile: "ULTRA_ECO", tone: .green)
                profileButton(title: "LIGHT-ECO", subtitle: "6 threads actifs", profile: "LIGHT_ECO", tone: .orange)
                profileButton(title: "STOCK", subtitle: "Gaming complet", profile: "STOCK_GAMING", tone: .cyan)
            }
        }
    }

    private func profileButton(title: String, subtitle: String, profile: String, tone: KixouTone) -> some View {
        let active = isProfile(profile)
        return Button {
            Task { await api.setProfile(profile) }
        } label: {
            VStack(spacing: 3) {
                Text(title)
                    .font(.system(size: 9.5, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(subtitle)
                    .font(.system(size: 7.5, weight: .medium, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .opacity(0.75)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(active ? tone.color : tone.color.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(tone.color.opacity(active ? 0 : 0.35), lineWidth: 1)
                    )
            )
            .foregroundStyle(active ? Color.black.opacity(0.82) : tone.color)
        }
        .buttonStyle(.plain)
    }

    private var profileLabel: String {
        switch api.profile {
        case "ULTRA_ECO": return "ULTRA-ECO"
        case "LIGHT_ECO": return "LIGHT-ECO"
        default: return "STOCK"
        }
    }

    private var profileTone: KixouTone {
        switch api.profile {
        case "ULTRA_ECO": return .green
        case "LIGHT_ECO": return .orange
        default: return .cyan
        }
    }

    private func isProfile(_ profile: String) -> Bool {
        if profile == "STOCK_GAMING" {
            return api.profile == "STOCK_GAMING" || api.profile == "STOCK"
        }
        return api.profile == profile
    }

    // MARK: - KPIs

    private var kpiGrid: some View {
        TwoColumnGrid {
            KpiCard(label: "Wall Power", value: Fmt.number(power?.totalWallWatts, digits: 1),
                    unit: "W", detail: "Baseline stock 115 W", icon: "bolt.fill", tone: .cyan)
            KpiCard(label: "Énergie économisée", value: Fmt.number(power?.cumulativeWhSaved, digits: 1),
                    unit: "Wh", detail: "Delta cumulé", icon: "leaf.fill", tone: .green)
            KpiCard(label: "CPU Package", value: Fmt.number(power?.cpuPackageWatts, digits: 1),
                    unit: "W", detail: "Vcore \(Fmt.number(cpu?.vcoreVolts, digits: 2)) V · \(Fmt.int(cpu?.packageTempC)) °C",
                    icon: "cpu", tone: .green)
            KpiCard(label: "GPU Board", value: Fmt.number(power?.gpuBoardWatts, digits: 1),
                    unit: "W", detail: "\(gpu?.pstate ?? "P8") · \(Fmt.int(gpu?.coreTempC)) °C · \(Fmt.int(gpu?.coreClockMhz))/\(Fmt.int(gpu?.memoryClockMhz)) MHz",
                    icon: "rectangle.inset.filled.and.person.filled", tone: .orange)
            KpiCard(label: "Threads parked", value: "\(cpu?.parkedThreadsCount ?? 22)",
                    unit: "/ 24", detail: "Deep hardware C6 sleep", icon: "square.grid.3x3.fill", tone: .purple)
            KpiCard(label: "Hotspot Wi-Fi 6", value: Fmt.number(network?.hotspotTotalMbps, digits: 1),
                    unit: "Mbps", detail: "\(network?.activeClientsCount ?? 1) client(s) actif(s)", icon: "wifi", tone: .cyan)
        }
    }

    // MARK: - Limits

    private var limitsCard: some View {
        KixouCard(title: "Limites matérielles", icon: "slider.horizontal.3",
                  badge: (api.limits.gpu?.configuredWatts != nil || api.limits.cpu?.configuredPercent != nil) ? "CUSTOM" : "AUTO",
                  badgeTone: (api.limits.gpu?.configuredWatts != nil || api.limits.cpu?.configuredPercent != nil) ? .orange : .green) {
            SliderRow(title: "Power limit GPU",
                      valueLabel: "\(Int(gpuWatts)) W",
                      value: $gpuWatts,
                      range: gpuMin...gpuMax,
                      step: 5,
                      tint: KixouTheme.orange)
            SliderRow(title: "CPU max",
                      valueLabel: "\(Int(cpuPercent)) %",
                      value: $cpuPercent,
                      range: 5...100,
                      step: 5,
                      tint: KixouTheme.green)
            ToggleRow(title: "CPU Boost", subtitle: "Désactiver réduit les pics de consommation",
                      badge: cpuBoost ? "ON" : "OFF", badgeTone: cpuBoost ? .green : .orange,
                      isOn: $cpuBoost)
            HStack(spacing: 8) {
                ActionButton(title: "Appliquer", icon: "checkmark.circle.fill", tone: .cyan) {
                    Task {
                        await api.setGpuLimit(gpuWatts)
                        await api.setCpuLimit(percent: cpuPercent, boost: cpuBoost)
                        applyLimits()
                    }
                }
                ActionButton(title: "Réinitialiser", icon: "arrow.uturn.backward", tone: .orange, filled: false) {
                    Task {
                        await api.resetLimits()
                        applyLimits()
                    }
                }
            }
        }
    }

    // MARK: - Charts

    private func chartCard(title: String, icon: String,
                           series: [(String, [ChartPoint], Color)], unit: String) -> some View {
        KixouCard(title: title, icon: icon, badge: "60 PTS", badgeTone: .neutral) {
            HStack(spacing: 12) {
                ForEach(series.indices, id: \.self) { index in
                    HStack(spacing: 4) {
                        Circle().fill(series[index].2).frame(width: 5, height: 5)
                        Text(series[index].0)
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(KixouTheme.muted)
                    }
                }
                Spacer()
                Text(unit)
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(KixouTheme.muted)
            }

            Chart {
                ForEach(series.indices, id: \.self) { index in
                    ForEach(series[index].1) { point in
                        LineMark(
                            x: .value("Temps", point.date),
                            y: .value("Valeur", point.value)
                        )
                        .foregroundStyle(series[index].2)
                        .lineStyle(StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.catmullRom)
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                    AxisValueLabel(format: .dateTime.hour().minute())
                        .foregroundStyle(KixouTheme.muted)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(KixouTheme.stroke)
                    AxisValueLabel().foregroundStyle(KixouTheme.muted)
                }
            }
            .frame(height: 138)
        }
    }

    // MARK: - Silicon matrix

    private var siliconCard: some View {
        KixouCard(title: "Ryzen 9 5900X Silicon Matrix", icon: "cpu", badge: "ZEN 3 · 12C/24T", badgeTone: .green) {
            VStack(alignment: .leading, spacing: 6) {
                Text("CCD 0 — Cores 0..5 (Threads 0..11)")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(KixouTheme.muted)
                threadGrid(Array(displayThreads.prefix(12)))
                Text("CCD 1 — Cores 6..11 (Threads 12..23) [FULL C6]")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(KixouTheme.muted)
                    .padding(.top, 4)
                threadGrid(Array(displayThreads.dropFirst(12)))
            }
        }
    }

    private var displayThreads: [ThreadMetric] {
        if let threads = cpu?.threads, !threads.isEmpty { return threads }
        return (0..<24).map { index in
            ThreadMetric(threadId: index, ccd: index < 12 ? 0 : 1,
                         usagePct: index < 2 ? 2 : 0,
                         frequencyMhz: index < 2 ? 1800 : 0,
                         frequencyHz: nil,
                         isParked: index >= 2)
        }
    }

    private func threadGrid(_ threads: [ThreadMetric]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 6), spacing: 5) {
            ForEach(threads) { thread in
                threadCell(thread)
            }
        }
    }

    private func threadCell(_ thread: ThreadMetric) -> some View {
        let parked = thread.isParked ?? true
        return VStack(spacing: 1) {
            Text("T\(thread.threadId)")
                .font(.system(size: 7.5, weight: .heavy, design: .monospaced))
                .foregroundStyle(parked ? KixouTheme.muted : KixouTheme.cyan)
            Text(parked ? "C6" : "\(Int(thread.usagePct ?? 0))%")
                .font(.system(size: 6.5, weight: .bold, design: .monospaced))
                .foregroundStyle(parked ? KixouTheme.muted.opacity(0.7) : KixouTheme.text)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(parked ? KixouTheme.cardRaised.opacity(0.55) : KixouTheme.cyan.opacity(0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(parked ? KixouTheme.stroke : KixouTheme.cyan.opacity(0.35), lineWidth: 0.7)
                )
        )
    }

    // MARK: - Watchdog

    private var watchdogCard: some View {
        let alert = api.telemetry.watchdogAlert ?? api.watchdog.activeAlert
        let level = (alert?.level ?? "normal").lowercased()
        return KixouCard(title: "Thermal Watchdog", icon: "shield.checkered",
                         badge: level == "critical" ? "CRITICAL" : level == "warning" ? "WARNING" : "PROTECTED",
                         badgeTone: level == "critical" ? .red : level == "warning" ? .orange : .green) {
            if let message = alert?.message {
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(level == "critical" ? KixouTheme.red : KixouTheme.orange)
                    Text(message)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(level == "critical" ? KixouTheme.red : KixouTheme.orange)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9).fill((level == "critical" ? KixouTheme.red : KixouTheme.orange).opacity(0.1)))
            }

            SliderRow(title: "Seuil d'alerte (CPU/GPU)",
                      valueLabel: "\(Int(warnTemp)) °C / \(Int(warnTemp + 2)) °C",
                      value: $warnTemp, range: 55...85, step: 1, tint: KixouTheme.orange)
            SliderRow(title: "Clamp critique",
                      valueLabel: "\(Int(critTemp)) °C / \(Int(critTemp + 2)) °C",
                      value: $critTemp, range: 65...90, step: 1, tint: KixouTheme.orange)
            SliderRow(title: "Arrêt d'urgence (15 s)",
                      valueLabel: "\(Int(shutdownTemp)) °C / \(Int(shutdownTemp - 2)) °C",
                      value: $shutdownTemp, range: 75...95, step: 1, tint: KixouTheme.red)
            ToggleRow(title: "Auto-kill des tâches runaway",
                      subtitle: "> 80 % CPU pendant plus de 30 s",
                      badge: autoKill ? "ON" : "OFF", badgeTone: autoKill ? .red : .neutral,
                      isOn: $autoKill, danger: true)
            HStack(spacing: 8) {
                ActionButton(title: "Enregistrer", icon: "checkmark.circle.fill", tone: .cyan) {
                    Task {
                        await api.saveWatchdog(warn: warnTemp, crit: critTemp, shutdown: shutdownTemp, autoKill: autoKill)
                        applyWatchdog()
                    }
                }
                ActionButton(title: "Vider le log", icon: "trash", tone: .orange, filled: false) {
                    Task { await api.clearWatchdogLog() }
                }
            }

            if api.watchdog.recentEvents.isEmpty {
                EmptyStateRow(text: "Aucun incident thermique détecté.")
            } else {
                VStack(spacing: 5) {
                    ForEach(api.watchdog.recentEvents.prefix(8)) { event in
                        HStack(alignment: .top, spacing: 6) {
                            Text(event.formattedTime ?? Fmt.clock(event.timestamp))
                                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(KixouTheme.muted)
                            Text(event.message ?? event.type ?? "")
                                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                .foregroundStyle(KixouTheme.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }
}
