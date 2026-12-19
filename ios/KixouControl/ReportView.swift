import SwiftUI

/// One-page monthly report: energy, cost, CO2, daily bars and the average wall
/// power per profile. Native grouped `List`.
struct ReportView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var days = 30
    @State private var tariffText = ""
    @State private var co2Text = ""
    @State private var didLoad = false

    private var report: MonthlyReport? { api.monthlyReport }

    var body: some View {
        List {
            Section {
                Picker("Période", selection: $days) {
                    Text("30 jours").tag(30)
                    Text("90 jours").tag(90)
                }
                .pickerStyle(.segmented)
                .onChange(of: days) { _, value in
                    Task { await api.fetchMonthlyReport(days: value) }
                }
            } header: {
                Text("Période")
            } footer: {
                Text("\(report?.samples ?? 0) échantillons")
            }

            Section {
                MetricRow(label: "Énergie",
                          value: "\(Fmt.number(report?.kwh, digits: 2)) kWh")
                MetricRow(label: "Coût",
                          value: "\(Fmt.number(report?.costEur, digits: 2)) €")
                MetricRow(label: "CO₂",
                          value: "\(Fmt.number(report?.co2Kg, digits: 2)) kg",
                          tone: .green)
                MetricRow(label: "Moyenne",
                          value: "\(Fmt.number(report?.avgW, digits: 0)) W",
                          tone: .orange)
                MetricRow(label: "Pic",
                          value: "\(Fmt.number(report?.peakW, digits: 0)) W",
                          monospaced: true)
            } header: {
                HStack {
                    Text("Bilan")
                    Spacer()
                    Text("baseline 115 W")
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                }
            } footer: {
                Text("CO₂ : \(Fmt.number(report?.co2GPerKwh, digits: 0)) g/kWh.")
            }

            Section("kWh par jour") {
                let points = Array((report?.series ?? []).suffix(21))
                let peak = max(points.compactMap { $0.kwh }.max() ?? 0, 0.01)
                if points.isEmpty {
                    EmptyStateRow(text: "Pas encore d'historique d'énergie sur la période.")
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

                        Text("Pic journalier : \(Fmt.number(peak, digits: 2)) kWh")
                            .font(.footnote)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section {
                let profiles = report?.profiles ?? []
                if profiles.isEmpty {
                    EmptyStateRow(text: "Aucun profil enregistré sur la période.")
                } else {
                    ForEach(profiles) { profile in
                        MetricRow(label: profile.title,
                                  value: "\(Fmt.number(profile.avgW, digits: 1)) W · \(profile.samples ?? 0) relevés",
                                  tone: (profile.avgW ?? 0) < 115 ? .green : .orange)
                    }
                }
            } header: {
                Text("Puissance moyenne par profil")
            } footer: {
                Text("Chaque échantillon de 10 s est tagué avec le profil actif : la moyenne est mesurée, pas estimée.")
            }

            Section {
                LabeledContent("Prix du kWh (€)") {
                    TextField("0.2516", text: $tariffText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                }
                LabeledContent("Intensité carbone (gCO₂/kWh)") {
                    TextField("56", text: $co2Text)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                }
                Button {
                    let tariff = Double(tariffText.replacingOccurrences(of: ",", with: ".")) ?? 0.2516
                    let co2 = Double(co2Text.replacingOccurrences(of: ",", with: ".")) ?? 56
                    Task {
                        await api.saveEnergySettings(tariff: tariff, co2GPerKwh: co2)
                        await loadAll()
                    }
                } label: {
                    Label("Enregistrer", systemImage: "checkmark")
                }
            } header: {
                Text("Tarif et CO₂")
            } footer: {
                Text("56 gCO₂/kWh est l'ordre de grandeur du réseau français. Ajuste la valeur si ton fournisseur publie un chiffre annuel.")
            }

            Section {
                ActionButton(title: "Partager l'image du rapport",
                             icon: "square.and.arrow.up",
                             tone: .cyan) {
                    Task { await api.downloadMonthlyReport(days: days) }
                }
            }
        }
        .navigationTitle("Rapport mensuel")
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
        let loaded = api.monthlyReport
        tariffText = String(format: "%.4f", loaded?.tariffEurKwh ?? api.energyConfig.tariffEurKwh ?? 0.2516)
        co2Text = String(format: "%.0f", loaded?.co2GPerKwh ?? 56)
    }
}
