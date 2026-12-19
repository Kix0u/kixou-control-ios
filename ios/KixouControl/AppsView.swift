import SwiftUI

/// Dedicated app manager: system totals first, then every GPU part, then the
/// process list with per-app CPU, RAM, GPU and VRAM.
struct AppsView: View {
    @EnvironmentObject var api: KixouAPI
    @EnvironmentObject var router: KixouRouter

    @State private var query = ""
    @State private var sort = "load"
    @State private var windowsOnly = false

    private var summary: ProcessUsageSummary? { api.processSummary }
    private var gpu: GPUMetrics? { summary?.gpu ?? api.telemetry.gpu }
    private var memory: MemoryMetrics? { summary?.memory ?? api.telemetry.memory }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                ConsoleHeader(eyebrow: "Kixou · Applications",
                              title: "Apps",
                              subtitle: "CPU · RAM · GPU · VRAM",
                              trailing: AnyView(ConnectionStatusButton()))
                summarySection
                gpuCard
                energyCard
                appsCard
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
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await api.fetchProcesses()
            await api.fetchAppEnergy()
        }
        .onAppear {
            Task {
                await api.fetchProcesses()
                await api.fetchAppEnergy()
            }
        }
    }

    // MARK: - System totals

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ConsoleSectionHeader(title: "Système",
                                 trailing: "\(summary?.processCount ?? api.processes.count) processus")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)], spacing: 10) {
                MetricTile(label: "CPU",
                           value: Fmt.number(summary?.cpu?.percent, digits: 0),
                           unit: "%",
                           detail: cpuDetail)
                MetricTile(label: "RAM",
                           value: Fmt.number(memory?.percent, digits: 0),
                           unit: "%",
                           detail: ramDetail,
                           tone: .green)
                MetricTile(label: "GPU",
                           value: Fmt.number(gpu?.utilizationPct, digits: 0),
                           unit: "%",
                           detail: gpu?.model ?? "Carte graphique",
                           tone: .orange)
                MetricTile(label: "VRAM",
                           value: Fmt.number(gpu?.vramPercent, digits: 0),
                           unit: "%",
                           detail: vramDetail,
                           tone: .purple)
            }
        }
    }

    private var cpuDetail: String {
        let threads = summary?.cpu?.threads ?? 0
        guard threads > 0 else { return "En attente du relevé" }
        return "\(threads) threads · \(summary?.cpu?.frequencyMhz ?? 0) MHz"
    }

    private var ramDetail: String {
        let total = (memory?.totalMb ?? 0) / 1024
        guard total > 0 else { return "—" }
        return "\(Fmt.number((memory?.usedMb ?? 0) / 1024, digits: 1)) / \(Fmt.number(total, digits: 1)) Go"
    }

    private var vramDetail: String {
        let total = (gpu?.vramTotalMb ?? 0) / 1024
        guard total > 0 else { return "—" }
        return "\(Fmt.number((gpu?.vramUsedMb ?? 0) / 1024, digits: 1)) / \(Fmt.number(total, digits: 1)) Go"
    }

    // MARK: - GPU parts

    private var gpuCard: some View {
        KixouCard(title: "Carte graphique", icon: "cpu",
                  badge: gpu?.pstate ?? "GPU", badgeTone: .orange) {
            MetricRow(label: "Charge GPU", value: Fmt.percent(gpu?.utilizationPct), tone: .orange)
            MetricRow(label: "Contrôleur mémoire", value: Fmt.percent(gpu?.memoryControllerPct))
            MetricRow(label: "Bus PCIe", value: Fmt.percent(gpu?.busInterfacePct))
            MetricRow(label: "VRAM", value: "\(vramDetail) · \(Fmt.percent(gpu?.vramPercent))", tone: .purple)
            Hairline()
            MetricRow(label: "Température cœur", value: Fmt.celsius(gpu?.coreTempC))
            MetricRow(label: "Hot spot", value: Fmt.celsius(gpu?.hotspotTempC), tone: .orange)
            MetricRow(label: "Température VRAM", value: Fmt.celsius(gpu?.vramTempC))
            MetricRow(label: "Cœur / mémoire", value: clocksText)
            MetricRow(label: "Puissance / limite", value: powerText)
            MetricRow(label: "Ventilateur", value: fanText)
            MetricRow(label: "Lien PCIe", value: pcieText)
        }
    }

    private var clocksText: String {
        "\(Int(gpu?.coreClockMhz ?? 0)) / \(Int(gpu?.memoryClockMhz ?? 0)) MHz"
    }

    private var powerText: String {
        "\(Fmt.number(gpu?.powerWatts, digits: 1)) / \(Fmt.number(gpu?.powerLimitWatts, digits: 0)) W"
    }

    private var fanText: String {
        let pct = Int(gpu?.fanSpeedPct ?? 0)
        if let rpm = gpu?.fanRpm, rpm > 0 {
            return "\(pct) % · \(Int(rpm)) tr/min"
        }
        return "\(pct) %"
    }

    private var pcieText: String {
        if let gen = gpu?.pcieGen, let width = gpu?.pcieWidth, gen > 0, width > 0 {
            return "Gen\(gen) × \(width)"
        }
        return "—"
    }

    // MARK: - Énergie par application

    private var energyCard: some View {
        NavigationLink {
            AppEnergyView()
        } label: {
            KixouCard(title: "Énergie par application", icon: "chart.bar.fill",
                      badge: "Wh", badgeTone: .green) {
                Text("Les watt-heures de chaque application aujourd'hui, calculés depuis sa part CPU et GPU.")
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: KixouSpace.s) {
                    Text("Ouvrir le classement")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(KixouTheme.accent)
                    Spacer(minLength: 0)
                    Text("\(api.appEnergy?.apps.count ?? 0) app")
                        .font(KixouType.mono(11))
                        .foregroundStyle(KixouTheme.muted)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(KixouTheme.muted)
                }
            }
        }
        .buttonStyle(KixouPressStyle())
    }

    // MARK: - Applications

    private var appsCard: some View {
        KixouCard(title: "Applications", icon: "square.grid.2x2",
                  badge: "\(filteredProcesses.count)", badgeTone: .cyan) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.kixou(size: 10, weight: .medium))
                        .foregroundStyle(KixouTheme.muted)
                    TextField("Rechercher une app…", text: $query)
                        .font(.kixou(size: 10.5, weight: .medium, design: .rounded))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(KixouTheme.cardRaised.opacity(0.85)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(KixouTheme.stroke, lineWidth: 1))

                Picker("Tri", selection: $sort) {
                    Text("Charge").tag("load")
                    Text("CPU").tag("cpu")
                    Text("RAM").tag("memory")
                    Text("GPU").tag("gpu")
                    Text("VRAM").tag("vram")
                    Text("Nom").tag("name")
                }
                .pickerStyle(.menu)
                .tint(KixouTheme.cyan)
            }

            ToggleRow(title: "Fenêtres visibles uniquement",
                      subtitle: "Cache les services sans fenêtre Windows",
                      isOn: $windowsOnly)

            HStack(spacing: 8) {
                ActionButton(title: "Actualiser", icon: "arrow.clockwise", tone: .neutral,
                             filled: false, compact: true) {
                    Task { await api.fetchProcesses() }
                }
                ActionButton(title: "Réduire bloat", icon: "scissors", tone: .orange,
                             filled: false, compact: true) {
                    Task { await api.shedBloat() }
                }
            }

            if filteredProcesses.isEmpty {
                EmptyStateRow(text: "Aucune application pour ce filtre.")
            } else {
                VStack(spacing: 6) {
                    ForEach(Array(filteredProcesses.prefix(40))) { proc in
                        processRow(proc)
                    }
                }
            }

            Text("La VRAM par app vient des compteurs Windows (WDDM). Une valeur à 0 signifie que le pilote ne publie pas la mesure.")
                .font(.system(size: 10))
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func processRow(_ proc: ProcessItem) -> some View {
        HStack(spacing: 10) {
            Text(String(proc.name.prefix(1)).uppercased())
                .font(.system(size: 13, weight: .heavy, design: .rounded))
                .foregroundStyle(KixouTheme.accent)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(KixouTheme.accent.opacity(0.14)))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(KixouTheme.accent.opacity(0.24), lineWidth: 1))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(proc.name)
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(KixouTheme.text)
                        .lineLimit(1)
                    if proc.hasWindow == true {
                        Image(systemName: "macwindow")
                            .font(.system(size: 9))
                            .foregroundStyle(KixouTheme.green)
                    }
                }
                Text(detail(proc))
                    .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
            Spacer(minLength: 4)
            Button {
                KixouHaptics.warning()
                Task { await api.killProcess(pid: proc.pid) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(KixouTheme.red)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(KixouTheme.red.opacity(0.12)))
                    .overlay(Circle().strokeBorder(KixouTheme.red.opacity(0.26), lineWidth: 1))
            }
            .buttonStyle(KixouPressStyle())
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(KixouTheme.stroke, lineWidth: 1))
    }

    private func detail(_ proc: ProcessItem) -> String {
        let vram = proc.vramMb.map { "\(Fmt.number($0, digits: 0)) Mo" } ?? "—"
        return "PID \(proc.pid) · CPU \(Fmt.percent(proc.cpuPercent, digits: 1)) · "
            + "RAM \(Fmt.number(proc.memoryMb, digits: 0)) Mo · "
            + "GPU \(Fmt.percent(proc.gpuPercent, digits: 1)) · VRAM \(vram)"
    }

    private var filteredProcesses: [ProcessItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var list = api.processes
        if windowsOnly {
            list = list.filter { $0.hasWindow == true }
        }
        if !needle.isEmpty {
            list = list.filter {
                $0.name.localizedCaseInsensitiveContains(needle) || String($0.pid).contains(needle)
            }
        }
        switch sort {
        case "cpu":
            return list.sorted { ($0.cpuPercent ?? 0) > ($1.cpuPercent ?? 0) }
        case "memory":
            return list.sorted { ($0.memoryMb ?? 0) > ($1.memoryMb ?? 0) }
        case "gpu":
            return list.sorted { ($0.gpuPercent ?? 0) > ($1.gpuPercent ?? 0) }
        case "vram":
            return list.sorted { ($0.vramMb ?? 0) > ($1.vramMb ?? 0) }
        case "name":
            return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        default:
            return list.sorted {
                (($0.gpuPercent ?? 0) * 2 + ($0.cpuPercent ?? 0))
                    > (($1.gpuPercent ?? 0) * 2 + ($1.cpuPercent ?? 0))
            }
        }
    }
}
