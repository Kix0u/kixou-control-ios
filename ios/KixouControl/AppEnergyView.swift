import SwiftUI

/// Ranked watt-hours per application for the current day.
///
/// Every 10 s the PC splits its CPU package power and GPU board power across the
/// running processes, then accumulates the result per application name.
struct AppEnergyView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var didLoad = false
    @State private var reloading = false

    private var report: AppEnergyReport? { api.appEnergy }
    private var rows: [AppEnergyRow] { report?.apps ?? [] }
    private var peak: Double { max(rows.first?.wh ?? 0, 0.0001) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                totalsSection
                rankingCard
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
        .navigationTitle("Énergie par app")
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

    private var totalsSection: some View {
        VStack(alignment: .leading, spacing: KixouSpace.s) {
            ConsoleSectionHeader(title: "Aujourd'hui", trailing: analysedLabel)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: KixouSpace.s),
                                GridItem(.flexible(), spacing: KixouSpace.s)],
                      spacing: KixouSpace.s) {
                MetricTile(label: "Total CPU + GPU",
                           value: Fmt.number(report?.totalWh, digits: 1),
                           unit: "Wh",
                           detail: "aujourd'hui",
                           tone: .green)
                MetricTile(label: "Applications",
                           value: "\(rows.count)",
                           unit: nil,
                           detail: "\(report?.samples ?? 0) échantillons")
            }
        }
    }

    private var analysedLabel: String {
        guard let hours = report.flatMap({ $0.windowHours }) else { return "" }
        return "\(Fmt.number(hours, digits: 1)) h analysées"
    }

    private var rankingCard: some View {
        KixouCard(title: "Classement", icon: "chart.bar.fill",
                  badge: "Wh", badgeTone: .green) {
            if rows.isEmpty {
                EmptyStateRow(text: "Pas encore de mesure. Le collecteur échantillonne toutes les 10 s quand le PC tourne.")
            } else {
                VStack(spacing: KixouSpace.m) {
                    ForEach(rows) { row in
                        rowView(row)
                    }
                }
            }

            Hairline()

            Text("Répartition : part CPU et part GPU de chaque application, sommées en watt-heures. Les services système sans usage CPU n'apparaissent pas.")
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: KixouSpace.s) {
                ActionButton(title: "Actualiser", icon: "arrow.clockwise", tone: .neutral,
                             filled: false, compact: true) {
                    Task { await loadAll() }
                }
                .disabled(reloading)
                ActionButton(title: "Remettre à zéro", icon: "arrow.counterclockwise", tone: .orange,
                             filled: false, compact: true) {
                    Task { await api.resetAppEnergy() }
                }
            }
        }
    }

    private func rowView(_ row: AppEnergyRow) -> some View {
        VStack(alignment: .leading, spacing: KixouSpace.xs) {
            HStack(alignment: .firstTextBaseline, spacing: KixouSpace.s) {
                Text(row.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(1)
                Spacer(minLength: KixouSpace.xs)
                Text("\(Fmt.number(row.wh, digits: 2)) Wh")
                    .font(KixouType.mono(12))
                    .foregroundStyle(KixouTheme.text)
                    .monospacedDigit()
                Text("\(Fmt.number(row.sharePct, digits: 0)) %")
                    .font(KixouType.mono(11))
                    .foregroundStyle(KixouTheme.muted)
                    .frame(width: 38, alignment: .trailing)
            }

            ShareBar(fraction: (row.wh ?? 0) / peak)

            HStack(spacing: KixouSpace.m) {
                Text("CPU \(Fmt.number(row.cpuW, digits: 2)) W")
                Text("GPU \(Fmt.number(row.gpuW, digits: 2)) W")
                Spacer(minLength: 0)
            }
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(KixouTheme.muted)
        }
    }
}
