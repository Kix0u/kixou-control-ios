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
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    rangeCard
                    chartCard
                    windowCard
                    totalsCard
                    tariffCard
                    savingsCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .background(KixouBackground())
            .navigationTitle("Énergie")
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
    }

    private func loadAll() async {
        await api.fetchEnergy(days: days)
        tariffText = String(format: "%.4f", api.energyConfig.tariffEurKwh ?? 0.2516)
    }

    // MARK: - Range

    private var rangeCard: some View {
        KixouCard(title: "Historique") {
            Picker("Période", selection: $days) {
                Text("24 heures").tag(1)
                Text("7 jours").tag(7)
            }
            .pickerStyle(.segmented)
            .onChange(of: days) { _, value in
                Task { await api.fetchEnergy(days: value) }
            }

            HStack(alignment: .top, spacing: 16) {
                figure(label: "Énergie",
                       value: Fmt.number(summary?.window?.kwh, digits: 2),
                       unit: "kWh",
                       detail: "Sur la période")
                Divider().overlay(KixouTheme.stroke)
                figure(label: "Coût",
                       value: Fmt.number(summary?.window?.costEur, digits: 2),
                       unit: "€",
                       detail: "Au tarif actuel")
            }

            ActionButton(title: "Exporter le CSV (7 j)", icon: "square.and.arrow.up", filled: false) {
                Task { await api.downloadEnergyCSV(days: 7) }
            }
        }
    }

    // MARK: - Chart

    private var chartCard: some View {
        KixouCard(title: "Puissance moyenne") {
            if series.isEmpty {
                EmptyStateRow(text: "Pas encore de données. Le collecteur échantillonne toutes les 10 s.")
            } else {
                if let average = summary?.window?.avgW {
                    HStack(spacing: 6) {
                        Rectangle()
                            .fill(KixouTheme.strokeStrong)
                            .frame(width: 14, height: 1)
                        Text("moyenne \(Fmt.number(average, digits: 0)) W")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(KixouTheme.muted)
                    }
                }

                Chart {
                    ForEach(series) { point in
                        AreaMark(
                            x: .value("Temps", point.date),
                            y: .value("Watts", point.avgW ?? 0)
                        )
                        .foregroundStyle(
                            LinearGradient(colors: [KixouTheme.accent.opacity(0.18), KixouTheme.accent.opacity(0)],
                                           startPoint: .top, endPoint: .bottom)
                        )
                        .interpolationMethod(.catmullRom)

                        LineMark(
                            x: .value("Temps", point.date),
                            y: .value("Watts", point.avgW ?? 0)
                        )
                        .foregroundStyle(KixouTheme.accent)
                        .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.catmullRom)
                    }

                    if let average = summary?.window?.avgW {
                        RuleMark(y: .value("Moyenne", average))
                            .foregroundStyle(KixouTheme.strokeStrong)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisValueLabel(format: axisFormat)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(KixouTheme.muted)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine().foregroundStyle(KixouTheme.stroke)
                        AxisValueLabel()
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(KixouTheme.muted)
                    }
                }
                .frame(height: 200)
            }
        }
    }

    // MARK: - Window

    private var windowCard: some View {
        KixouCard(title: "Fenêtre analysée") {
            VStack(spacing: 12) {
                MetricRow(label: "Moyenne", value: Fmt.watts(summary?.window?.avgW, digits: 0))
                MetricRow(label: "Pic", value: Fmt.watts(summary?.window?.peakW, digits: 0))
                MetricRow(label: "Échantillons (10 s)",
                          value: "\(summary?.window?.samples ?? 0)")
            }
        }
    }

    // MARK: - Totals

    private var totalsCard: some View {
        KixouCard(title: "Aujourd'hui et semaine") {
            HStack(alignment: .top, spacing: 16) {
                totalsColumn(title: "Aujourd'hui", totals: summary?.today)
                Divider().overlay(KixouTheme.stroke)
                totalsColumn(title: "7 derniers jours", totals: summary?.week)
            }
        }
    }

    private func totalsColumn(title: String, totals: EnergyTotals?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(KixouTheme.secondary)
            Text(Fmt.kwh(totals?.kwh, digits: 2))
                .font(.system(size: 22, weight: .medium, design: .monospaced))
                .foregroundStyle(KixouTheme.text)
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Text(Fmt.eur(totals?.costEur, digits: 2))
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(KixouTheme.muted)
            Text("Moy. \(Fmt.number(totals?.avgW, digits: 0)) W · Pic \(Fmt.number(totals?.peakW, digits: 0)) W")
                .font(.system(size: 12))
                .foregroundStyle(KixouTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Tariff

    private var tariffCard: some View {
        KixouCard(title: "Tarif électrique") {
            HStack(spacing: 12) {
                TextField("0.2516", text: $tariffText)
                    .keyboardType(.decimalPad)
                    .font(.system(size: 15, design: .monospaced))
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(KixouTheme.cardRaised,
                                in: RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous))
                ActionButton(title: "Enregistrer", compact: true) {
                    let value = Double(tariffText.replacingOccurrences(of: ",", with: ".")) ?? 0.2516
                    Task { await api.saveEnergyTariff(value) }
                }
                .frame(width: 128)
            }
            Text("Le tarif convertit les kWh en euros sur les cartes de coût et dans le CSV.")
                .font(.system(size: 12))
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Savings

    private var savingsCard: some View {
        let savings = api.savings
        return KixouCard(title: "Économies vs stock 115 W") {
            VStack(spacing: 12) {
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
    }

    private func figure(label: String, value: String, unit: String?, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(KixouTheme.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 24, weight: .medium, design: .monospaced))
                    .foregroundStyle(KixouTheme.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let unit {
                    Text(unit)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(KixouTheme.muted)
                }
            }
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(KixouTheme.muted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
