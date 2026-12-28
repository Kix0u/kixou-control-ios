import SwiftUI
import Charts

/// Puissance : formulaire natif en sections (énergie & mesures, relevé, limites,
/// graphes, matrice silicon, protection thermique). Le profil et le mode nuit
/// se pilotent depuis Console ; les détails de l'énergie sont dans Énergie.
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

    var body: some View {
        List {
            energyLinksSection
            metricsSection
            limitsSection
            consumptionSection
            temperaturesSection
            hotspotSection
            siliconSection
            watchdogSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle(T("Puissance"))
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

    private var energyLinksSection: some View {
        Section(T("Énergie & mesures")) {
            NavigationLink {
                EnergyView()
            } label: {
                Label(T("Énergie"), systemImage: "chart.bar.fill")
            }
            NavigationLink {
                PowerMeterView()
            } label: {
                Label(T("Prise connectée"), systemImage: "powerplug")
            }
            NavigationLink {
                TargetPowerView()
            } label: {
                Label(T("Cible de puissance"), systemImage: "target")
            }
            NavigationLink {
                AppEnergyView()
            } label: {
                Label(T("Énergie par app"), systemImage: "chart.bar.xaxis")
            }
        }
    }

    private var profileLabel: String {
        switch api.profile {
        case "SUPREME_ECO": return T("SUPRÊME")
        case "ULTRA_ECO": return "ULTRA-ECO"
        case "LIGHT_ECO": return "LIGHT-ECO"
        default: return "STOCK"
        }
    }

    // MARK: - Relevé

    private var metricsSection: some View {
        Section {
            MetricRow(label: T("Profil actif"), value: profileLabel, tone: .cyan)
            MetricRow(label: T("Puissance murale"),
                      value: Fmt.watts(power?.totalWallWatts, digits: 1))
            MetricRow(label: "CPU package",
                      value: Fmt.watts(power?.cpuPackageWatts, digits: 1))
            MetricRow(label: T("Vcore · température"),
                      value: "\(Fmt.number(cpu?.vcoreVolts, digits: 2)) V · \(Fmt.celsius(cpu?.packageTempC))")
            MetricRow(label: "GPU board",
                      value: Fmt.watts(power?.gpuBoardWatts, digits: 1))
            MetricRow(label: T("P-state · horloges"),
                      value: "\(gpu?.pstate ?? "P8") · \(Fmt.int(gpu?.coreClockMhz))/\(Fmt.int(gpu?.memoryClockMhz)) MHz")
            MetricRow(label: T("Threads en veille"),
                      value: "\(cpu?.parkedThreadsCount ?? 22) / 24")
        } header: {
            Text(T("Relevé"))
        } footer: {
            Text(T("Le profil actif se change dans Console."))
        }
    }

    // MARK: - Limites

    private var limitsSection: some View {
        Section(T("Limites matérielles")) {
            SliderRow(title: "Power limit GPU",
                      valueLabel: "\(Int(gpuWatts)) W",
                      value: $gpuWatts,
                      range: gpuMin...gpuMax,
                      step: 5,
                      tint: KixouTheme.accent)
            SliderRow(title: T("CPU max"),
                      valueLabel: "\(Int(cpuPercent)) %",
                      value: $cpuPercent,
                      range: 5...100,
                      step: 5,
                      tint: KixouTheme.accent)
            ToggleRow(title: "CPU Boost",
                      subtitle: T("Désactiver réduit les pics de consommation"),
                      badge: cpuBoost ? T("Activé") : T("Désactivé"),
                      badgeTone: cpuBoost ? .green : .neutral,
                      isOn: $cpuBoost)
            HStack(spacing: 10) {
                ActionButton(title: T("Appliquer"), icon: "checkmark") {
                    Task {
                        await api.setGpuLimit(gpuWatts)
                        await api.setCpuLimit(percent: cpuPercent, boost: cpuBoost)
                        applyLimits()
                    }
                }
                ActionButton(title: T("Réinitialiser"), icon: "arrow.uturn.backward", filled: false) {
                    Task {
                        await api.resetLimits()
                        applyLimits()
                    }
                }
            }
        }
    }

    // MARK: - Graphes

    private var consumptionSection: some View {
        Section("Consommation") {
            chart(series: [
                ("Wall", api.wallHistory, KixouTheme.accent),
                ("CPU", api.cpuPowerHistory, KixouTheme.accentSecondary),
                ("GPU", api.gpuPowerHistory, KixouTheme.purple)
            ], unit: "W", height: 180)
        }
    }

    private var temperaturesSection: some View {
        Section(T("Températures")) {
            chart(series: [
                ("CPU", api.cpuTempHistory, KixouTheme.accent),
                ("GPU", api.gpuTempHistory, KixouTheme.accentSecondary),
                ("NVMe", api.nvmeTempHistory, KixouTheme.green)
            ], unit: "°C", height: 150)
        }
    }

    private var hotspotSection: some View {
        Section(T("Débit hotspot")) {
            chart(series: [
                ("Descendant", api.netRxHistory, KixouTheme.accent),
                ("Montant", api.netTxHistory, KixouTheme.accentSecondary)
            ], unit: "Mbps", height: 150)
        }
    }

    private func chart(series: [(String, [ChartPoint], Color)], unit: String, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ForEach(series.indices, id: \.self) { index in
                    HStack(spacing: 4) {
                        Circle()
                            .fill(series[index].2)
                            .frame(width: 7, height: 7)
                        Text(series[index].0)
                            .font(.caption)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
                Spacer()
                Text(unit)
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
            }

            Chart {
                ForEach(series.indices, id: \.self) { index in
                    ForEach(series[index].1) { point in
                        LineMark(
                            x: .value("Temps", point.date),
                            y: .value(T("Valeur"), point.value)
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
                        .font(.caption2)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine()
                    AxisValueLabel()
                        .font(.caption2)
                }
            }
            .frame(height: height)
        }
    }

    // MARK: - Matrice silicon

    private var siliconSection: some View {
        let threads = displayThreads
        let parked = threads.filter { $0.isParked ?? true }.count
        return Section {
            Text(T("CCD 0 — cœurs 0 à 5"))
                .font(.caption)
                .foregroundStyle(KixouTheme.secondary)
            threadGrid(Array(threads.prefix(12)))
            Text(T("CCD 1 — cœurs 6 à 11"))
                .font(.caption)
                .foregroundStyle(KixouTheme.secondary)
                .padding(.top, 4)
            threadGrid(Array(threads.dropFirst(12)))
        } header: {
            Text(T("Matrice silicon"))
        } footer: {
            Text(T("%@ threads actifs · %@ en C6", String(describing: threads.count - parked), String(describing: parked)))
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
                .font(.caption2.weight(.semibold))
            Text(parked ? "C6" : "\(Int(thread.usagePct ?? 0)) %")
                .font(.caption2.monospacedDigit())
        }
        .foregroundStyle(parked ? KixouTheme.secondary : KixouTheme.accent)
        .frame(maxWidth: .infinity, minHeight: 40)
        .background(parked ? Color(.tertiarySystemFill) : KixouTheme.accent.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Protection thermique

    private var watchdogSection: some View {
        let alert = api.telemetry.watchdogAlert ?? api.watchdog.activeAlert
        let level = (alert?.level ?? "normal").lowercased()
        return Section {
            if let message = alert?.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(level == "critical" ? KixouTheme.red : KixouTheme.orange)
            }

            SliderRow(title: T("Seuil d'alerte"),
                      valueLabel: "\(Int(warnTemp)) / \(Int(warnTemp + 2)) °C",
                      value: $warnTemp, range: 55...85, step: 1, tint: KixouTheme.orange)
            SliderRow(title: T("Clamp critique"),
                      valueLabel: "\(Int(critTemp)) / \(Int(critTemp + 2)) °C",
                      value: $critTemp, range: 65...90, step: 1, tint: KixouTheme.orange)
            SliderRow(title: T("Arrêt d'urgence"),
                      valueLabel: "\(Int(shutdownTemp)) / \(Int(shutdownTemp - 2)) °C",
                      value: $shutdownTemp, range: 75...95, step: 1, tint: KixouTheme.red)
            ToggleRow(title: T("Auto-kill des tâches runaway"),
                      subtitle: T("Plus de 80 % CPU pendant 30 s"),
                      badge: autoKill ? T("Activé") : T("Désactivé"),
                      badgeTone: autoKill ? .red : .neutral,
                      isOn: $autoKill, danger: true)
            HStack(spacing: 10) {
                ActionButton(title: T("Enregistrer"), icon: "checkmark") {
                    Task {
                        await api.saveWatchdog(warn: warnTemp, crit: critTemp, shutdown: shutdownTemp, autoKill: autoKill)
                        applyWatchdog()
                    }
                }
                ActionButton(title: T("Vider le log"), icon: "trash", filled: false) {
                    Task { await api.clearWatchdogLog() }
                }
            }

            if api.watchdog.recentEvents.isEmpty {
                EmptyStateRow(text: T("Aucun incident thermique détecté"))
            } else {
                ForEach(api.watchdog.recentEvents.prefix(8)) { event in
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
            }
        } header: {
            Text(T("Protection thermique"))
        } footer: {
            Text(level == "critical" ? T("Alerte critique") : (level == "warning" ? T("Alerte") : T("Surveillance active")))
        }
    }
}
