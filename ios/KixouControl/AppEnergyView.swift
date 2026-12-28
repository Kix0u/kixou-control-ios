import SwiftUI

/// Ranked watt-hours per application for the current day. Native grouped `List`.
struct AppEnergyView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var didLoad = false
    @State private var reloading = false

    private var report: AppEnergyReport? { api.appEnergy }
    private var rows: [AppEnergyRow] { report?.apps ?? [] }
    private var peak: Double { max(rows.first?.wh ?? 0, 0.0001) }

    var body: some View {
        List {
            Section {
                MetricRow(label: T("Total CPU + GPU"),
                          value: "\(Fmt.number(report?.totalWh, digits: 1)) Wh",
                          tone: .green)
                MetricRow(label: "Applications",
                          value: "\(rows.count)",
                          monospaced: true)
                MetricRow(label: T("Échantillons"),
                          value: "\(report?.samples ?? 0)",
                          monospaced: true)
            } header: {
                HStack {
                    Text(T("Aujourd'hui"))
                    Spacer()
                    if !analysedLabel.isEmpty {
                        Text(analysedLabel)
                            .font(.caption)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
            }

            Section {
                if rows.isEmpty {
                    EmptyStateRow(text: T("Pas encore de mesure. Le collecteur échantillonne toutes les 10 s quand le PC tourne."))
                } else {
                    ForEach(rows) { row in
                        rowView(row)
                    }
                }
                HStack(spacing: 8) {
                    ActionButton(title: T("Actualiser"), icon: "arrow.clockwise", tone: .neutral,
                                 filled: false, compact: true) {
                        Task { await loadAll() }
                    }
                    .disabled(reloading)
                    ActionButton(title: T("Remettre à zéro"), icon: "arrow.counterclockwise", tone: .orange,
                                 filled: false, compact: true) {
                        Task { await api.resetAppEnergy() }
                    }
                }
            } header: {
                HStack {
                    Text("Classement")
                    Spacer()
                    TechBadge(text: "Wh", tone: .green)
                }
            } footer: {
                Text(T("Répartition : part CPU et part GPU de chaque application, sommées en watt-heures. Les services système sans usage CPU n'apparaissent pas."))
            }
        }
        .navigationTitle(T("Énergie par app"))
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
        reloading = true
        await api.fetchAppEnergy()
        reloading = false
    }

    private var analysedLabel: String {
        guard let hours = report.flatMap({ $0.windowHours }) else { return "" }
        return T("%@ h analysées", String(describing: Fmt.number(hours, digits: 1)))
    }

    private func rowView(_ row: AppEnergyRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.name)
                    .font(.body)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(Fmt.number(row.wh, digits: 2)) Wh")
                    .font(.subheadline.monospacedDigit())
                Text("\(Fmt.number(row.sharePct, digits: 0)) %")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(KixouTheme.secondary)
                    .frame(width: 38, alignment: .trailing)
            }

            ShareBar(fraction: (row.wh ?? 0) / peak)

            HStack(spacing: 12) {
                Text("CPU \(Fmt.number(row.cpuW, digits: 2)) W")
                Text("GPU \(Fmt.number(row.gpuW, digits: 2)) W")
                Spacer(minLength: 0)
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(KixouTheme.secondary)
        }
        .padding(.vertical, 2)
    }
}
