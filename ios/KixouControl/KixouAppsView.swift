import SwiftUI

/// Applications : liste native avec recherche, tri et fin de tâche.
struct KixouAppsView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var query = ""
    @State private var sort = "load"
    @State private var windowsOnly = false

    private var summary: ProcessUsageSummary? { api.processSummary }
    private var gpu: GPUMetrics? { summary?.gpu ?? api.telemetry.gpu }
    private var memory: MemoryMetrics? { summary?.memory ?? api.telemetry.memory }

    var body: some View {
        List {
            Section(T("Système")) {
                MetricRow(label: "CPU",
                          value: "\(Fmt.number(summary?.cpu?.percent, digits: 0)) % · \(cpuDetail)",
                          tone: .cyan)
                MetricRow(label: "RAM",
                          value: "\(Fmt.number(memory?.percent, digits: 0)) % · \(ramDetail)",
                          tone: .green)
                MetricRow(label: "GPU",
                          value: "\(Fmt.number(gpu?.utilizationPct, digits: 0)) % · \(gpu?.model ?? "Carte graphique")",
                          tone: .orange)
                MetricRow(label: "VRAM",
                          value: "\(Fmt.number(gpu?.vramPercent, digits: 0)) % · \(vramDetail)",
                          tone: .purple)
            }

            Section(T("Carte graphique")) {
                MetricRow(label: T("Charge GPU"), value: Fmt.percent(gpu?.utilizationPct), tone: .orange)
                MetricRow(label: T("Contrôleur mémoire"), value: Fmt.percent(gpu?.memoryControllerPct))
                MetricRow(label: T("Bus PCIe"), value: Fmt.percent(gpu?.busInterfacePct))
                MetricRow(label: "VRAM", value: "\(vramDetail) · \(Fmt.percent(gpu?.vramPercent))", tone: .purple)
                MetricRow(label: T("Température cœur"), value: Fmt.celsius(gpu?.coreTempC))
                MetricRow(label: "Hot spot", value: Fmt.celsius(gpu?.hotspotTempC), tone: .orange)
                MetricRow(label: T("Température VRAM"), value: Fmt.celsius(gpu?.vramTempC))
                MetricRow(label: T("Cœur / mémoire"), value: clocksText)
                MetricRow(label: T("Puissance / limite"), value: powerText)
                MetricRow(label: T("Ventilateur"), value: fanText)
                MetricRow(label: T("Lien PCIe"), value: pcieText)
            }

            Section {
                Toggle(T("Fenêtres visibles uniquement"), isOn: $windowsOnly)
                if filteredProcesses.isEmpty {
                    EmptyStateRow(text: T("Aucune application pour ce filtre."))
                } else {
                    ForEach(Array(filteredProcesses.prefix(60))) { proc in
                        processRow(proc)
                    }
                }
            } header: {
                Text("Applications (\(filteredProcesses.count))")
            } footer: {
                Text(T("La VRAM par app vient des compteurs Windows (WDDM). Une valeur à 0 signifie que le pilote ne publie pas la mesure."))
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $query, prompt: Text(T("Rechercher une app")))
        .navigationTitle("Applications")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ConnectionStatusButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Tri", selection: $sort) {
                        Text(T("Charge")).tag("load")
                        Text("CPU").tag("cpu")
                        Text("RAM").tag("memory")
                        Text("GPU").tag("gpu")
                        Text("VRAM").tag("vram")
                        Text(T("Nom")).tag("name")
                    }
                    Divider()
                    Button {
                        Task { await api.fetchProcesses() }
                    } label: {
                        Label(T("Actualiser"), systemImage: "arrow.clockwise")
                    }
                    Button(role: .destructive) {
                        Task { await api.shedBloat() }
                    } label: {
                        Label(T("Réduire le bloat"), systemImage: "scissors")
                    }
                    Button {
                        Task { await api.restoreBloat() }
                    } label: {
                        Label(T("Restaurer le bloat"), systemImage: "arrow.uturn.backward")
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel(T("Tri et actions"))
            }
        }
        .refreshable {
            await api.fetchProcesses()
        }
        .task {
            await api.fetchProcesses()
        }
    }

    // MARK: - Détails système

    private var cpuDetail: String {
        let threads = summary?.cpu?.threads ?? 0
        guard threads > 0 else { return T("En attente du relevé") }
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

    private var clocksText: String {
        "\(Int(gpu?.coreClockMhz ?? 0)) / \(Int(gpu?.memoryClockMhz ?? 0)) MHz"
    }

    private var powerText: String {
        "\(Fmt.number(gpu?.powerWatts, digits: 1)) / \(Fmt.number(gpu?.powerLimitWatts, digits: 0)) W"
    }

    private var fanText: String {
        let pct = Int(gpu?.fanSpeedPct ?? 0)
        if let rpm = gpu?.fanRpm, rpm > 0 {
            return T("%@ %% · %@ tr/min", String(describing: pct), String(describing: Int(rpm)))
        }
        return "\(pct) %"
    }

    private var pcieText: String {
        if let gen = gpu?.pcieGen, let width = gpu?.pcieWidth, gen > 0, width > 0 {
            return "Gen\(gen) × \(width)"
        }
        return "—"
    }

    // MARK: - Ligne application

    private func processRow(_ proc: ProcessItem) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(proc.name)
                        .font(.body)
                        .foregroundStyle(KixouTheme.text)
                        .lineLimit(1)
                    if proc.hasWindow == true {
                        Image(systemName: "macwindow")
                            .font(.caption2)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
                Text(detail(proc))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(KixouTheme.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Button(role: .destructive) {
                KixouHaptics.warning()
                Task { await api.killProcess(pid: proc.pid) }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(T("Fermer %@", String(describing: proc.name)))
        }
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
