import SwiftUI

/// One-page monthly report: energy, cost, CO2, daily bars and the average wall
/// power per profile. Native grouped `List`.
struct ReportView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var days = 30
    @State private var didLoad = false

    private var report: MonthlyReport? { api.monthlyReport }

    var body: some View {
        List {
            Section {
                Picker(T("Période"), selection: $days) {
                    Text(T("30 jours")).tag(30)
                    Text(T("90 jours")).tag(90)
                }
                .pickerStyle(.segmented)
                .onChange(of: days) { _, value in
                    Task { await api.fetchMonthlyReport(days: value) }
                }
            } header: {
                Text(T("Période"))
            } footer: {
                Text(T("%@ échantillons", String(describing: report?.samples ?? 0)))
            }

            Section {
                MetricRow(label: T("Énergie"),
                          value: "\(Fmt.number(report?.kwh, digits: 2)) kWh")
                MetricRow(label: T("Coût"),
                          value: "\(Fmt.number(report?.costEur, digits: 2)) €")
                MetricRow(label: "CO₂",
                          value: "\(Fmt.number(report?.co2Kg, digits: 2)) kg",
                          tone: .green)
                MetricRow(label: T("Moyenne"),
                          value: "\(Fmt.number(report?.avgW, digits: 0)) W",
                          tone: .orange)
                MetricRow(label: "Pic",
                          value: "\(Fmt.number(report?.peakW, digits: 0)) W",
                          monospaced: true)
            } header: {
                HStack {
                    Text("Bilan")
                    Spacer()
                    Text(T("référence 115 W"))
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                }
            } footer: {
                Text(T("CO₂ : %@ g/kWh · modifiable dans Énergie.", String(describing: Fmt.number(report?.co2GPerKwh, digits: 0))))
            }

            Section(T("kWh par jour")) {
                let points = Array((report?.series ?? []).suffix(21))
                let peak = max(points.compactMap { $0.kwh }.max() ?? 0, 0.01)
                if points.isEmpty {
                    EmptyStateRow(text: T("Pas encore d'historique d'énergie sur la période."))
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .bottom, spacing: 3) {
                            ForEach(points) { point in
                                let value = point.kwh ?? 0
                                VStack(spacing: 0) {
                                    Spacer(minLength: 0)
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .fill(value > 0 ? KixouTheme.accent : Color(.tertiarySystemFill))
                                        .frame(height: max(2, CGFloat(value / peak) * 110))
                                }
                                .frame(maxWidth: .infinity, alignment: .bottom)
                            }
                        }
                        .frame(height: 118, alignment: .bottom)

                        HStack {
                            Text(points.first?.date ?? "")
                            Spacer()
                            Text(points.last?.date ?? "")
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(KixouTheme.secondary)

                        Text(T("Pic journalier : %@ kWh", Fmt.number(peak, digits: 2)))
                            .font(.footnote)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section {
                let profiles = report?.profiles ?? []
                if profiles.isEmpty {
                    EmptyStateRow(text: T("Aucun profil enregistré sur la période."))
                } else {
                    ForEach(profiles) { profile in
                        MetricRow(label: profile.title,
                                  value: T("%@ W · %@ relevés", String(describing: Fmt.number(profile.avgW, digits: 1)), String(describing: profile.samples ?? 0)),
                                  tone: (profile.avgW ?? 0) < 115 ? .green : .orange)
                    }
                }
            } header: {
                Text(T("Puissance moyenne par profil"))
            } footer: {
                Text(T("Chaque échantillon de 10 s est tagué avec le profil actif : la moyenne est mesurée, pas estimée."))
            }

            Section {
                ActionButton(title: T("Partager l'image du rapport"),
                             icon: "square.and.arrow.up",
                             tone: .cyan) {
                    Task { await api.downloadMonthlyReport(days: days) }
                }
            }
        }
        .navigationTitle(T("Rapport mensuel"))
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
        await api.fetchMonthlyReport(days: days)
    }
}
