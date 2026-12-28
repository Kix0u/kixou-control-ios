import SwiftUI
import Foundation
import Charts

struct EnergyView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var days = 1
    @State private var tariffText = ""
    @State private var co2Text = ""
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
            tariffSection
            savingsSection
            reportSection
        }
        .navigationTitle(T("Énergie"))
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
        async let report: Void = api.fetchMonthlyReport(days: 30)
        _ = await (energy, meter, report)
        tariffText = String(format: "%.4f", api.energyConfig.tariffEurKwh ?? 0.2516)
        co2Text = String(format: "%.0f", api.monthlyReport?.co2GPerKwh ?? 56)
    }

    // MARK: - Score

    private var ecoScore: Int {
        EcoScore.value(savedW: api.savings?.savedW, baselineW: api.savings?.baselineW)
    }

    private var scoreSection: some View {
        let score = ecoScore
        let tone: KixouTone = score >= 60 ? .green : score >= 30 ? .yellow : .orange
        return Section {
            HStack(spacing: 16) {
                ScoreRing(score: score, size: 92, tint: tone.color)
                VStack(alignment: .leading, spacing: 4) {
                    Text(score >= 60 ? T("Très économe") : score >= 30 ? T("Économie modérée") : T("Proche du stock"))
                        .font(.headline)
                        .foregroundStyle(tone.color)
                    Text(T("%@ W économisés sur une base de %@ W.", String(describing: Fmt.number(api.savings?.savedW, digits: 0)), String(describing: Fmt.number(api.savings?.baselineW, digits: 0))))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 2)
        } header: {
            Text(T("Score éco"))
        } footer: {
            Text(T("Le score compare la consommation instantanée au PC stock. Le détail des économies est plus bas."))
        }
    }

    // MARK: - Source

    private var sourceSection: some View {
        Section(T("Mesure")) {
            HStack(spacing: 8) {
                MeasurementBadge(source: api.telemetry.power?.source,
                                 age: api.powerMeter.ageSeconds)
                Text(api.telemetry.power?.isMeasured == true ? T("Prise connectée") : T("Estimation CPU + GPU + plateforme"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Historique

    private var historySection: some View {
        Section {
            KixouSegmented(options: [(T("24 heures"), 1), (T("7 jours"), 7)], selection: $days)
                .onChange(of: days) { _, value in
                    Task { await api.fetchEnergy(days: value) }
                }
            ActionButton(title: T("Exporter le CSV (7 j)"), icon: "square.and.arrow.up", filled: false) {
                Task { await api.downloadEnergyCSV(days: 7) }
            }
        } header: {
            Text(T("Historique"))
        } footer: {
            Text(T("La période choisie s'applique au graphique de puissance moyenne ci-dessous."))
        }
    }

    // MARK: - Chart

    private var chartSection: some View {
        Section {
            if series.isEmpty {
                EmptyStateRow(text: T("Pas encore de données. Le collecteur échantillonne toutes les 10 s."))
            } else {
                if let average = summary?.window?.avgW {
                    Text(T("Moyenne %@ W", String(describing: Fmt.number(average, digits: 0))))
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
                        RuleMark(y: .value(T("Moyenne"), average))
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
            Text(T("Puissance moyenne"))
        }
    }

    // MARK: - Totals

    private var totalsSection: some View {
        Section(T("Aujourd'hui et 7 derniers jours")) {
            totalsRow(title: T("Aujourd'hui"), totals: summary?.today)
            Divider()
            totalsRow(title: T("7 derniers jours"), totals: summary?.week)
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
            Text(T("Moy. %@ W · Pic %@ W", String(describing: Fmt.number(totals?.avgW, digits: 0)), String(describing: Fmt.number(totals?.peakW, digits: 0))))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    // MARK: - Tariff

    private var tariffSection: some View {
        Section {
            LabeledContent(T("Prix du kWh (€)")) {
                TextField("0.2516", text: $tariffText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
            }
            LabeledContent(T("Intensité carbone (gCO₂/kWh)")) {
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
                    tariffText = String(format: "%.4f", api.energyConfig.tariffEurKwh ?? tariff)
                    co2Text = String(format: "%.0f", api.monthlyReport?.co2GPerKwh ?? co2)
                }
            } label: {
                Label(T("Enregistrer"), systemImage: "checkmark")
            }
        } header: {
            Text(T("Tarif et CO₂"))
        } footer: {
            Text(T("Le tarif convertit les kWh en euros sur les cartes de coût, dans le rapport et le CSV. 56 gCO₂/kWh est l'ordre de grandeur du réseau français."))
        }
    }

    // MARK: - Savings

    private var savingsSection: some View {
        let savings = api.savings
        let day = savings?.savedEurDay ?? 0
        return Section {
            MetricRow(label: T("Actuel"), value: Fmt.watts(savings?.currentW, digits: 0))
            MetricRow(label: T("Par jour"),
                      value: "\(Fmt.kwh(savings?.savedKwhDay, digits: 2)) · \(Fmt.eur(day, digits: 2))")
            MetricRow(label: T("Par mois"),
                      value: Fmt.eur(savings?.savedEurMonth, digits: 2), tone: .green)
            MetricRow(label: T("Projection an"),
                      value: Fmt.eur(day * 365, digits: 2), tone: .green)
            MetricRow(label: T("Cumul"),
                      value: "\(Fmt.number(savings?.lifetimeWhSaved, digits: 1)) Wh", tone: .green)
        } header: {
            Text(T("Économies vs stock"))
        } footer: {
            Text(T("Référence : PC stock 115 W. Projection annuelle linéaire au tarif actuel ; le cumul réel dépend des profils et du temps d'utilisation."))
        }
    }

    // MARK: - Report

    private var reportSection: some View {
        Section {
            Text(T("Une page : kWh, coût, CO₂, barres journalières et puissance moyenne par profil."))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            NavigationLink {
                ReportView()
            } label: {
                Label(T("Ouvrir le rapport mensuel"), systemImage: "doc.text")
            }
            Button {
                Task { await api.downloadMonthlyReport() }
            } label: {
                Label(T("Télécharger le PNG"), systemImage: "square.and.arrow.up")
            }
        } header: {
            Text(T("Rapport mensuel"))
        }
    }
}
