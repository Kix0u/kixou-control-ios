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
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                ConsoleHeader(eyebrow: "Kixou · Silicon",
                              title: "Puissance",
                              subtitle: "Profils, limites, thermiques et énergie",
                              trailing: AnyView(ConnectionStatusButton()))
                ProfileRail(current: api.profile) { profile in
                    Task { await api.setProfile(profile) }
                }
                energyLinksCard
                metricsCard
                limitsCard
                consumptionChart
                temperaturesChart
                hotspotChart
                siliconCard
                watchdogCard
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
    }

    private func loadAll() async {
        async let telemetry: Void = api.fetchTelemetry()
        async let limits: Void = api.fetchLimits()
        async let watchdog: Void = api.fetchWatchdog()
        _ = await (telemetry, limits, watchdog)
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

    // MARK: - Énergie & mesures

    /// Raccourcis vers toutes les mesures et l'énergie : l'onglet Puissance
    /// devient aussi le point d'entrée de l'ancien onglet Énergie.
    private var energyLinksCard: some View {
        KixouCard(title: "Énergie & mesures", icon: "chart.xyaxis.line") {
            VStack(spacing: 4) {
                NavigationLink {
                    EnergyView()
                } label: {
                    KixouLinkRow(title: "Énergie", subtitle: "Consommation, coût et économies",
                                 icon: "chart.bar.fill", tone: .green)
                }
                .buttonStyle(KixouPressStyle())
                Hairline()
                NavigationLink {
                    PowerMeterView()
                } label: {
                    KixouLinkRow(title: "Prise connectée", subtitle: "Mesurer la puissance réelle du PC",
                                 icon: "power", tone: .green)
                }
                .buttonStyle(KixouPressStyle())
                Hairline()
                NavigationLink {
                    TargetPowerView()
                } label: {
                    KixouLinkRow(title: "Cible de puissance", subtitle: "Plafond en watts appliqué par paliers",
                                 icon: "target", tone: .cyan)
                }
                .buttonStyle(KixouPressStyle())
                Hairline()
                NavigationLink {
                    AppEnergyView()
                } label: {
                    KixouLinkRow(title: "Énergie par app", subtitle: "Quelles applications coûtent des Wh",
                                 icon: "chart.bar.fill", tone: .orange)
                }
                .buttonStyle(KixouPressStyle())
                Hairline()
                NavigationLink {
                    ReportView()
                } label: {
                    KixouLinkRow(title: "Rapport mensuel", subtitle: "kWh, coût, CO₂ et image à partager",
                                 icon: "doc.text", tone: .green)
                }
                .buttonStyle(KixouPressStyle())
            }
        }
    }

    // MARK: - Metrics

    private var metricsCard: some View {
        KixouCard(title: "Relevé", badge: api.profile.replacingOccurrences(of: "_", with: "-"), badgeTone: .cyan) {
            VStack(spacing: 16) {
                PowerDial(watts: power?.totalWallWatts, size: 190)
                    .frame(maxWidth: .infinity)

                BaselineRail(watts: power?.totalWallWatts)
                Hairline()

                VStack(spacing: 10) {
                    MetricRow(label: "Puissance murale",
                              value: Fmt.watts(power?.totalWallWatts, digits: 1))
                    MetricRow(label: "CPU package",
                              value: Fmt.watts(power?.cpuPackageWatts, digits: 1))
                    MetricRow(label: "Vcore · température",
                              value: "\(Fmt.number(cpu?.vcoreVolts, digits: 2)) V · \(Fmt.celsius(cpu?.packageTempC))")
                    MetricRow(label: "GPU board",
                              value: Fmt.watts(power?.gpuBoardWatts, digits: 1))
                    MetricRow(label: "P-state · horloges",
                              value: "\(gpu?.pstate ?? "P8") · \(Fmt.int(gpu?.coreClockMhz))/\(Fmt.int(gpu?.memoryClockMhz)) MHz")
                    MetricRow(label: "Threads parked",
                              value: "\(cpu?.parkedThreadsCount ?? 22) / 24")
                    MetricRow(label: "Hotspot",
                              value: "\(Fmt.number(network?.hotspotTotalMbps, digits: 1)) Mbps · \(network?.activeClientsCount ?? 1) client(s)")
                    MetricRow(label: "Énergie économisée",
                              value: "\(Fmt.number(power?.lifetimeWhSaved ?? power?.cumulativeWhSaved, digits: 1)) Wh",
                              tone: .green)
                }
            }
        }
    }

    // MARK: - Limits

    private var limitsCard: some View {
        KixouCard(title: "Limites matérielles") {
            SliderRow(title: "Power limit GPU",
                      valueLabel: "\(Int(gpuWatts)) W",
                      value: $gpuWatts,
                      range: gpuMin...gpuMax,
                      step: 5,
                      tint: KixouTheme.accent)
            Hairline()
            SliderRow(title: "CPU max",
                      valueLabel: "\(Int(cpuPercent)) %",
                      value: $cpuPercent,
                      range: 5...100,
                      step: 5,
                      tint: KixouTheme.accent)
            Hairline()
            ToggleRow(title: "CPU Boost",
                      subtitle: "Désactiver réduit les pics de consommation",
                      badge: cpuBoost ? "Activé" : "Désactivé",
                      badgeTone: cpuBoost ? .green : .neutral,
                      isOn: $cpuBoost)
            HStack(spacing: 10) {
                ActionButton(title: "Appliquer", icon: "checkmark") {
                    Task {
                        await api.setGpuLimit(gpuWatts)
                        await api.setCpuLimit(percent: cpuPercent, boost: cpuBoost)
                        applyLimits()
                    }
                }
                ActionButton(title: "Réinitialiser", icon: "arrow.uturn.backward", filled: false) {
                    Task {
                        await api.resetLimits()
                        applyLimits()
                    }
                }
            }
        }
    }

    // MARK: - Charts

    private var consumptionChart: some View {
        chartCard(
            title: "Consommation",
            series: [
                ("Wall", api.wallHistory, KixouTheme.accent),
                ("CPU", api.cpuPowerHistory, KixouTheme.accentSecondary),
                ("GPU", api.gpuPowerHistory, KixouTheme.purple)
            ],
            unit: "W",
            height: 200
        )
    }

    private var temperaturesChart: some View {
        chartCard(
            title: "Températures",
            series: [
                ("CPU", api.cpuTempHistory, KixouTheme.accent),
                ("GPU", api.gpuTempHistory, KixouTheme.accentSecondary),
                ("NVMe", api.nvmeTempHistory, KixouTheme.green)
            ],
            unit: "°C",
            height: 132
        )
    }

    private var hotspotChart: some View {
        chartCard(
            title: "Débit hotspot",
            series: [
                ("Descendant", api.netRxHistory, KixouTheme.accent),
                ("Montant", api.netTxHistory, KixouTheme.accentSecondary)
            ],
            unit: "Mbps",
            height: 132
        )
    }

    private func chartCard(title: String, series: [(String, [ChartPoint], Color)],
                           unit: String, height: CGFloat) -> some View {
        KixouCard(title: title) {
            HStack(spacing: 14) {
                ForEach(series.indices, id: \.self) { index in
                    HStack(spacing: 5) {
                        Circle()
                            .fill(series[index].2)
                            .frame(width: 5, height: 5)
                        Text(series[index].0)
                            .font(.system(size: 11))
                            .foregroundStyle(KixouTheme.muted)
                    }
                }
                Spacer()
                Text(unit)
                    .font(.system(size: 11, design: .monospaced))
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
                        .lineStyle(StrokeStyle(lineWidth: index == 0 ? 1.8 : 1.2,
                                               lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.catmullRom)
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                    AxisValueLabel(format: .dateTime.hour().minute())
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(KixouTheme.muted)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(KixouTheme.stroke)
                    AxisValueLabel()
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(KixouTheme.muted)
                }
            }
            .frame(height: height)
        }
    }

    // MARK: - Silicon matrix

    private var siliconCard: some View {
        let threads = displayThreads
        let parked = threads.filter { $0.isParked ?? true }.count
        return KixouCard(title: "Matrice silicon",
                         badge: "\(threads.count - parked) actifs · \(parked) en C6",
                         badgeTone: .neutral) {
            VStack(alignment: .leading, spacing: 10) {
                Text("CCD 0 — cœurs 0 à 5")
                    .font(.system(size: 11))
                    .foregroundStyle(KixouTheme.muted)
                threadGrid(Array(threads.prefix(12)))
                Text("CCD 1 — cœurs 6 à 11")
                    .font(.system(size: 11))
                    .foregroundStyle(KixouTheme.muted)
                    .padding(.top, 6)
                threadGrid(Array(threads.dropFirst(12)))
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
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
            ForEach(threads) { thread in
                threadCell(thread)
            }
        }
    }

    private func threadCell(_ thread: ThreadMetric) -> some View {
        let parked = thread.isParked ?? true
        return VStack(spacing: 2) {
            Text("T\(thread.threadId)")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(parked ? KixouTheme.muted : KixouTheme.accent)
            Text(parked ? "C6" : "\(Int(thread.usagePct ?? 0)) %")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(parked ? KixouTheme.muted.opacity(0.65) : KixouTheme.text)
        }
        .frame(maxWidth: .infinity, minHeight: 46)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(parked
                      ? AnyShapeStyle(Color.white.opacity(0.035))
                      : AnyShapeStyle(LinearGradient(colors: [KixouTheme.accent.opacity(0.32), KixouTheme.accent.opacity(0.10)],
                                                     startPoint: .top, endPoint: .bottom)))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(parked ? KixouTheme.stroke : KixouTheme.accent.opacity(0.42), lineWidth: 1)
        }
    }

    // MARK: - Watchdog

    private var watchdogCard: some View {
        let alert = api.telemetry.watchdogAlert ?? api.watchdog.activeAlert
        let level = (alert?.level ?? "normal").lowercased()
        return KixouCard(title: "Protection thermique",
                         badge: level == "critical" ? "Critique" : level == "warning" ? "Alerte" : "Actif",
                         badgeTone: level == "critical" ? .red : level == "warning" ? .orange : .green) {
            if let message = alert?.message {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(level == "critical" ? KixouTheme.red : KixouTheme.orange)
                    Text(message)
                        .font(.system(size: 13))
                        .foregroundStyle(level == "critical" ? KixouTheme.red : KixouTheme.orange)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((level == "critical" ? KixouTheme.red : KixouTheme.orange).opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            SliderRow(title: "Seuil d'alerte",
                      valueLabel: "\(Int(warnTemp)) / \(Int(warnTemp + 2)) °C",
                      value: $warnTemp, range: 55...85, step: 1, tint: KixouTheme.orange)
            Hairline()
            SliderRow(title: "Clamp critique",
                      valueLabel: "\(Int(critTemp)) / \(Int(critTemp + 2)) °C",
                      value: $critTemp, range: 65...90, step: 1, tint: KixouTheme.orange)
            Hairline()
            SliderRow(title: "Arrêt d'urgence",
                      valueLabel: "\(Int(shutdownTemp)) / \(Int(shutdownTemp - 2)) °C",
                      value: $shutdownTemp, range: 75...95, step: 1, tint: KixouTheme.red)
            Hairline()
            ToggleRow(title: "Auto-kill des tâches runaway",
                      subtitle: "Plus de 80 % CPU pendant 30 s",
                      badge: autoKill ? "Activé" : "Désactivé",
                      badgeTone: autoKill ? .red : .neutral,
                      isOn: $autoKill, danger: true)
            HStack(spacing: 10) {
                ActionButton(title: "Enregistrer", icon: "checkmark") {
                    Task {
                        await api.saveWatchdog(warn: warnTemp, crit: critTemp, shutdown: shutdownTemp, autoKill: autoKill)
                        applyWatchdog()
                    }
                }
                ActionButton(title: "Vider le log", icon: "trash", filled: false) {
                    Task { await api.clearWatchdogLog() }
                }
            }

            if api.watchdog.recentEvents.isEmpty {
                EmptyStateRow(text: "Aucun incident thermique détecté")
            } else {
                VStack(spacing: 8) {
                    ForEach(api.watchdog.recentEvents.prefix(8)) { event in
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
}
