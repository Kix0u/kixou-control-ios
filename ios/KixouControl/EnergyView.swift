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
                VStack(spacing: 16) {
                    rangeCard
                    windowCard
                    chartCard
                    totalsCard
                    tariffCard
                    savingsCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 28)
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
        KixouCard(title: "Historique", icon: "calendar",
                  badge: days == 1 ? "24 H" : "7 JOURS",
                  badgeTone: .cyan) {
            Picker("Période", selection: $days) {
                Text("24 heures").tag(1)
                Text("7 jours").tag(7)
            }
            .pickerStyle(.segmented)
            .onChange(of: days) { _, value in
                Task { await api.fetchEnergy(days: value) }
            }

            HStack(spacing: 8) {
                KpiCard(label: "Échantillons", value: "\(summary?.window?.samples ?? 0)",
                        unit: nil, detail: "Toutes les 10 s", icon: "waveform.path.ecg", tone: .purple)
                KpiCard(label: "Tarif", value: Fmt.number(summary?.tariffEurKwh, digits: 3),
                        unit: "€/kWh", detail: "Configurable", icon: "eurosign.circle", tone: .orange)
            }

            ActionButton(title: "Exporter le CSV (7 j)", icon: "square.and.arrow.up", tone: .cyan, filled: false) {
                Task { await api.downloadEnergyCSV(days: 7) }
            }
        }
    }

    // MARK: - Window

    private var windowCard: some View {
        KixouCard(title: "Fenêtre analysée", icon: "clock.arrow.circlepath",
                  badge: summary?.range?.uppercased() ?? "—", badgeTone: .green) {
            TwoColumnGrid {
                KpiCard(label: "Énergie", value: Fmt.number(summary?.window?.kwh, digits: 2),
                        unit: "kWh", detail: "Sur la période", icon: "bolt.fill", tone: .cyan)
                KpiCard(label: "Coût", value: Fmt.number(summary?.window?.costEur, digits: 2),
                        unit: "€", detail: "Au tarif actuel", icon: "eurosign.circle.fill", tone: .orange)
                KpiCard(label: "Moyenne", value: Fmt.number(summary?.window?.avgW, digits: 0),
                        unit: "W", detail: "Puissance murale", icon: "gauge.with.dots.needle.33percent", tone: .green)
                KpiCard(label: "Pic", value: Fmt.number(summary?.window?.peakW, digits: 0),
                        unit: "W", detail: "Maximum observé", icon: "arrow.up.right", tone: .red)
            }
        }
    }

    // MARK: - Chart

    private var chartCard: some View {
        KixouCard(title: "Puissance moyenne", icon: "chart.xyaxis.line",
                  badge: "\(series.count) PTS", badgeTone: .neutral) {
            if series.isEmpty {
                EmptyStateRow(text: "Pas encore de données. Le collecteur échantillonne toutes les 10 s.")
            } else {
                Chart {
                    ForEach(series) { point in
                        AreaMark(
                            x: .value("Temps", point.date),
                            y: .value("Watts", point.avgW ?? 0)
                        )
                        .foregroundStyle(
                            LinearGradient(colors: [KixouTheme.cyan.opacity(0.5), KixouTheme.cyan.opacity(0.02)],
                                           startPoint: .top, endPoint: .bottom)
                        )
                        .interpolationMethod(.catmullRom)

                        LineMark(
                            x: .value("Temps", point.date),
                            y: .value("Watts", point.avgW ?? 0)
                        )
                        .foregroundStyle(KixouTheme.cyan)
                        .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.catmullRom)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisValueLabel(format: axisFormat)
                            .foregroundStyle(KixouTheme.muted)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine().foregroundStyle(KixouTheme.stroke)
                        AxisValueLabel().foregroundStyle(KixouTheme.muted)
                    }
                }
                .frame(height: 170)
            }
        }
    }

    // MARK: - Totals

    private var totalsCard: some View {
        KixouCard(title: "Aujourd'hui & semaine", icon: "calendar.badge.clock",
                  badge: "TOTAL", badgeTone: .purple) {
            HStack(spacing: 10) {
                totalsColumn(title: "Aujourd'hui", totals: summary?.today, tone: .cyan)
                totalsColumn(title: "7 derniers jours", totals: summary?.week, tone: .purple)
            }
        }
    }

    private func totalsColumn(title: String, totals: EnergyTotals?, tone: KixouTone) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased())
                .font(.kixou(size: 8.5, weight: .heavy, design: .rounded))
                .foregroundStyle(KixouTheme.muted)
            Text(Fmt.kwh(totals?.kwh, digits: 2))
                .font(.kixou(size: 19, weight: .heavy, design: .rounded))
                .foregroundStyle(tone.color)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Text(Fmt.eur(totals?.costEur, digits: 2))
                .font(.kixou(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(KixouTheme.text)
            Text("Moy. \(Fmt.number(totals?.avgW, digits: 0)) W · Pic \(Fmt.number(totals?.peakW, digits: 0)) W")
                .font(.kixou(size: 8.5, weight: .medium, design: .rounded))
                .foregroundStyle(KixouTheme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(tone.background))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tone.color.opacity(0.2), lineWidth: 1))
    }

    // MARK: - Tariff

    private var tariffCard: some View {
        KixouCard(title: "Tarif électrique", icon: "eurosign.circle",
                  badge: "€/kWh", badgeTone: .orange) {
            HStack(spacing: 8) {
                TextField("0.2516", text: $tariffText)
                    .keyboardType(.decimalPad)
                    .font(.kixou(size: 13, weight: .semibold, design: .monospaced))
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(KixouTheme.cardRaised))
                ActionButton(title: "Enregistrer", icon: "checkmark.circle.fill", tone: .orange, compact: true) {
                    let value = Double(tariffText.replacingOccurrences(of: ",", with: ".")) ?? 0.2516
                    Task { await api.saveEnergyTariff(value) }
                }
                .frame(width: 120)
            }
            Text("Le tarif sert à convertir les kWh en euros pour les cartes de coût et le CSV.")
                .font(.kixou(size: 9, weight: .regular, design: .rounded))
                .foregroundStyle(KixouTheme.muted)
        }
    }

    // MARK: - Savings

    private var savingsCard: some View {
        let savings = api.savings
        return KixouCard(title: "Économies vs stock 180 W", icon: "leaf.fill",
                         badge: "ECO", badgeTone: .green) {
            TwoColumnGrid {
                KpiCard(label: "Économie instantanée", value: Fmt.number(savings?.savedW, digits: 0),
                        unit: "W", detail: "Actuel \(Fmt.number(savings?.currentW, digits: 0)) W",
                        icon: "bolt.slash.fill", tone: .green)
                KpiCard(label: "Par jour", value: Fmt.number(savings?.savedKwhDay, digits: 2),
                        unit: "kWh", detail: Fmt.eur(savings?.savedEurDay, digits: 2),
                        icon: "sun.max.fill", tone: .cyan)
                KpiCard(label: "Par mois", value: Fmt.number(savings?.savedEurMonth, digits: 2),
                        unit: "€", detail: "Base 30 jours", icon: "calendar", tone: .orange)
                KpiCard(label: "Baseline", value: Fmt.number(savings?.baselineW, digits: 0),
                        unit: "W", detail: "PC gaming stock", icon: "desktopcomputer", tone: .purple)
            }
        }
    }
}
