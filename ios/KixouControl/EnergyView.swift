import SwiftUI
import Foundation
import Charts

struct EnergyView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var days = 1
    @State private var tariffText = ""
    @State private var didLoad = false

    private var summary: EnergySummary? { api.energySummary }
    private var series: [EnergyPoint] { summary?.series ?? [] }
    private var axisFormat: Date.FormatStyle {
        days == 1 ? .dateTime.hour().minute() : .dateTime.day().month()
    }

    var body: some View {
        List {
            scoreSection
            sourceSection
            historySection
            chartSection
            totalsSection
            windowSection
            tariffSection
            savingsSection
            reportSection
        }
        .navigationTitle("Énergie")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { ConnectionStatusButton() }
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
        async let energy: Void = api.fetchEnergy(days: days)
        async let meter: Void = api.fetchPowerMeter()
        _ = await (energy, meter)
        tariffText = String(format: "%.4f", api.energyConfig.tariffEurKwh ?? 0.2516)
    }

    // MARK: - Score

    private var ecoScore: Int {
        guard let savings = api.savings,
              let saved = savings.savedW,
              let baseline = savings.baselineW,
              baseline > 0 else { return 0 }
        return max(0, min(100, Int((saved / baseline) * 100)))
    }

    private var scoreSection: some View {
        let score = ecoScore
        let tone: KixouTone = score >= 60 ? .green : score >= 30 ? .yellow : .orange
        let day = api.savings?.savedEurDay ?? 0
        return Section {
            HStack(spacing: 16) {
                ScoreRing(score: score, size: 92, tint: tone.color)
                VStack(alignment: .leading, spacing: 4) {
                    Text(score >= 60 ? "Très économe" : score >= 30 ? "Économie modérée" : "Proche du stock")
                        .font(.headline)
                        .foregroundStyle(tone.color)
                    Text("\(Fmt.number(api.savings?.savedW, digits: 0)) W économisés sur une base de \(Fmt.number(api.savings?.baselineW, digits: 0)) W.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Le score compare la consommation instantanée au PC stock.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)

            MetricRow(label: "Projection jour", value: Fmt.eur(day, digits: 2), tone: .green)
            MetricRow(label: "Projection mois", value: Fmt.eur(day * 30, digits: 2), tone: .green)
            MetricRow(label: "Projection an", value: Fmt.eur(day * 365, digits: 2), tone: .green)
        } header: {
            Text("Score éco")
        } footer: {
            Text("Projection linéaire au tarif actuel. Le cumul réel dépend des profils et du temps d'utilisation.")
        }
    }

    // MARK: - Source

    private var sourceSection: some View {
        Section("Mesure") {
            HStack(spacing: 8) {
                MeasurementBadge(source: api.telemetry.power?.source,
                                 age: api.powerMeter.ageSeconds)
                Text(api.telemetry.power?.isMeasured == true ? "Prise connectée" : "Estimation CPU + GPU + plateforme")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            NavigationLink {
                PowerMeterView()
            } label: {
                Label("Prise connectée", systemImage: "powerplug")
            }
        }
    }

    // MARK: - Historique

    private var historySection: some View {
        Section("Historique") {
            KixouSegmented(options: [("24 heures", 1), ("7 jours", 7)], selection: $days)
                .onChange(of: days) { _, value in
                    Task { await api.fetchEnergy(days: value) }
                }
            MetricRow(label: "Énergie sur la période",
                      value: "\(Fmt.number(summary?.window?.kwh, digits: 2)) kWh")
            MetricRow(label: "Coût au tarif actuel",
                      value: Fmt.eur(summary?.window?.costEur, digits: 2))
            ActionButton(title: "Exporter le CSV (7 j)", icon: "square.and.arrow.up", filled: false) {
                Task { await api.downloadEnergyCSV(days: 7) }
            }
        }
    }

    // MARK: - Chart

    private var chartSection: some View {
        Section {
            if series.isEmpty {
                EmptyStateRow(text: "Pas encore de données. Le collecteur échantillonne toutes les 10 s.")
            } else {
                if let average = summary?.window?.avgW {
                    Text("Moyenne \(Fmt.number(average, digits: 0)) W")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Chart {
                    ForEach(series) { point in
                        AreaMark(
                            x: .value("Temps", point.date),
                            y: .value("Watts", point.avgW ?? 0)
                        )
                        .foregroundStyle(KixouTheme.accent.opacity(0.12))
                        .interpolationMethod(.catmullRom)

                        LineMark(
                            x: .value("Temps", point.date),
                            y: .value("Watts", point.avgW ?? 0)
                        )
                        .foregroundStyle(KixouTheme.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.catmullRom)
                    }

                    if let average = summary?.window?.avgW {
                        RuleMark(y: .value("Moyenne", average))
                            .foregroundStyle(Color(.separator))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisValueLabel(format: axisFormat)
                            .font(.caption2)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine()
                        AxisValueLabel()
                            .font(.caption2)
                    }
                }
                .frame(height: 200)
            }
        } header: {
            Text("Puissance moyenne")
        }
    }

    // MARK: - Totals

    private var totalsSection: some View {
        Section("Aujourd'hui et 7 derniers jours") {
            totalsRow(title: "Aujourd'hui", totals: summary?.today)
            Divider()
            totalsRow(title: "7 derniers jours", totals: summary?.week)
        }
    }

    private func totalsRow(title: String, totals: EnergyTotals?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("\(Fmt.kwh(totals?.kwh, digits: 2)) · \(Fmt.eur(totals?.costEur, digits: 2))")
                .font(.title3.monospacedDigit())
                .foregroundStyle(KixouTheme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text("Moy. \(Fmt.number(totals?.avgW, digits: 0)) W · Pic \(Fmt.number(totals?.peakW, digits: 0)) W")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private var windowSection: some View {
        Section("Fenêtre analysée") {
            MetricRow(label: "Moyenne", value: Fmt.watts(summary?.window?.avgW, digits: 0))
            MetricRow(label: "Pic", value: Fmt.watts(summary?.window?.peakW, digits: 0))
            MetricRow(label: "Échantillons (10 s)", value: "\(summary?.window?.samples ?? 0)")
        }
    }

    // MARK: - Tariff

    private var tariffSection: some View {
        Section {
            HStack(spacing: 8) {
                TextField("0.2516", text: $tariffText)
                    .keyboardType(.decimalPad)
                    .font(.body.monospacedDigit())
                Button("Enregistrer") {
                    let value = Double(tariffText.replacingOccurrences(of: ",", with: ".")) ?? 0.2516
                    Task { await api.saveEnergyTariff(value) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        } header: {
            Text("Tarif électrique")
        } footer: {
            Text("Le tarif convertit les kWh en euros sur les cartes de coût et dans le CSV.")
        }
    }

    // MARK: - Savings

    private var savingsSection: some View {
        let savings = api.savings
        return Section("Économies vs stock 115 W") {
            MetricRow(label: "Économie instantanée",
                      value: Fmt.watts(savings?.savedW, digits: 0), tone: .green)
            MetricRow(label: "Actuel", value: Fmt.watts(savings?.currentW, digits: 0))
            MetricRow(label: "Par jour",
                      value: "\(Fmt.kwh(savings?.savedKwhDay, digits: 2)) · \(Fmt.eur(savings?.savedEurDay, digits: 2))")
            MetricRow(label: "Par mois",
                      value: Fmt.eur(savings?.savedEurMonth, digits: 2), tone: .green)
            MetricRow(label: "Cumul",
                      value: "\(Fmt.number(savings?.lifetimeWhSaved, digits: 1)) Wh", tone: .green)
            MetricRow(label: "Baseline", value: Fmt.watts(savings?.baselineW, digits: 0))
        }
    }

    // MARK: - Report

    private var reportSection: some View {
        Section {
            Text("Une page : kWh, coût, CO₂, barres journalières et puissance moyenne par profil.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            NavigationLink {
                ReportView()
            } label: {
                Label("Ouvrir le rapport mensuel", systemImage: "doc.text")
            }
            Button {
                Task { await api.downloadMonthlyReport() }
            } label: {
                Label("Télécharger le PNG", systemImage: "square.and.arrow.up")
            }
        } header: {
            Text("Rapport mensuel")
        }
    }
}
