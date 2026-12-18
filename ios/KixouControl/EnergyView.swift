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
                VStack(alignment: .leading, spacing: KixouSpace.section) {
                    ConsoleHeader(eyebrow: "Kixou · Énergie",
                                  title: "Énergie",
                                  subtitle: "Consommation, coût et économies",
                                  trailing: AnyView(ConnectionStatusButton()))
                    scoreCard
                    rangeCard
                    chartCard
                    totalsCard
                    windowCard
                    tariffCard
                    savingsCard
                    reportCard
                }
                .padding(.horizontal, KixouTheme.gutter)
                .padding(.top, KixouSpace.xs)
                .padding(.bottom, KixouSpace.xxl)
            }
            .scrollIndicators(.hidden)
            .background(KixouBackground())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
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
        async let energy: Void = api.fetchEnergy(days: days)
        async let meter: Void = api.fetchPowerMeter()
        _ = await (energy, meter)
        tariffText = String(format: "%.4f", api.energyConfig.tariffEurKwh ?? 0.2516)
    }

    // MARK: - Mesure et rapport

    /// Says whether the figures come from a plug or from the CPU + GPU model,
    /// and gives a way to configure one without leaving the tab.
    private var sourceRow: some View {
        HStack(spacing: KixouSpace.s) {
            MeasurementBadge(source: api.telemetry.power?.source,
                             age: api.powerMeter.ageSeconds)
            Text(api.telemetry.power?.isMeasured == true ? "Prise connectée" : "Estimation CPU + GPU + plateforme")
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            NavigationLink {
                PowerMeterView()
            } label: {
                Text("Configurer")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(KixouTheme.accent)
            }
        }
    }

    private var reportCard: some View {
        KixouCard(title: "Rapport mensuel", icon: "doc.text", badge: "30 jours", badgeTone: .neutral) {
            Text("Une page : kWh, coût, CO₂, barres journalières et puissance moyenne par profil.")
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: KixouSpace.s) {
                NavigationLink {
                    ReportView()
                } label: {
                    HStack(spacing: 6) {
                        Text("Ouvrir")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(KixouTheme.accent.opacity(0.12)))
                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(KixouTheme.accent.opacity(0.28), lineWidth: 1))
                    .foregroundStyle(KixouTheme.accent)
                }
                .buttonStyle(KixouPressStyle())

                ActionButton(title: "PNG", icon: "square.and.arrow.up", tone: .cyan, compact: true) {
                    Task { await api.downloadMonthlyReport() }
                }
                .frame(width: 108)
            }
        }
    }

    // MARK: - Score

    private var ecoScore: Int {
        guard let savings = api.savings,
              let saved = savings.savedW,
              let baseline = savings.baselineW,
              baseline > 0 else { return 0 }
        return max(0, min(100, Int((saved / baseline) * 100)))
    }

    private var scoreCard: some View {
        let score = ecoScore
        let tone: KixouTone = score >= 60 ? .green : score >= 30 ? .yellow : .orange
        let day = api.savings?.savedEurDay ?? 0
        return KixouCard(title: "Score éco") {
            HStack(spacing: 18) {
                ScoreRing(score: score, size: 116, tint: tone.color)

                VStack(alignment: .leading, spacing: 5) {
                    Text(score >= 60 ? "Très économe" : score >= 30 ? "Économie modérée" : "Proche du stock")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(tone.color)
                    Text("\(Fmt.number(api.savings?.savedW, digits: 0)) W économisés sur une base de \(Fmt.number(api.savings?.baselineW, digits: 0)) W.")
                        .font(.system(size: 12))
                        .foregroundStyle(KixouTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Le score compare la consommation instantanée au PC stock.")
                        .font(.system(size: 10))
                        .foregroundStyle(KixouTheme.muted.opacity(0.8))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Hairline()

            HStack(spacing: 12) {
                projection(label: "Jour", value: day)
                projection(label: "Mois", value: day * 30)
                projection(label: "An", value: day * 365)
            }

            Hairline()
            sourceRow

            Text("Projection linéaire au tarif actuel. Le cumul réel dépend des profils et du temps d'utilisation.")
                .font(.system(size: 10))
                .foregroundStyle(KixouTheme.muted)
        }
    }

    private func projection(label: String, value: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .tracking(1.0)
                .foregroundStyle(KixouTheme.muted)
            Text(Fmt.eur(value, digits: 2))
                .font(.system(size: 16, weight: .medium, design: .monospaced))
                .foregroundStyle(KixouTheme.green)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Range

    private var rangeCard: some View {
        KixouCard(title: "Historique") {
            KixouSegmented(options: [("24 heures", 1), ("7 jours", 7)], selection: $days)
                .onChange(of: days) { _, value in
                    Task { await api.fetchEnergy(days: value) }
                }

            HStack(alignment: .top, spacing: 16) {
                figure(label: "Énergie",
                       value: Fmt.number(summary?.window?.kwh, digits: 2),
                       unit: "kWh",
                       detail: "Sur la période")
                Rectangle()
                    .fill(KixouTheme.stroke)
                    .frame(width: 1, height: 52)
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

    private func figure(label: String, value: String, unit: String?, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .tracking(1.0)
                .foregroundStyle(KixouTheme.muted)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 24, weight: .medium, design: .monospaced))
                    .foregroundStyle(KixouTheme.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let unit {
                    Text(unit)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(KixouTheme.muted)
                }
            }
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(KixouTheme.muted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                            .font(.system(size: 11, design: .monospaced))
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
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(KixouTheme.muted)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine().foregroundStyle(KixouTheme.stroke)
                        AxisValueLabel()
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(KixouTheme.muted)
                    }
                }
                .frame(height: 200)
            }
        }
    }

    // MARK: - Totals

    private var totalsCard: some View {
        KixouCard(title: "Aujourd'hui et semaine") {
            HStack(alignment: .top, spacing: 16) {
                totalsColumn(title: "Aujourd'hui", totals: summary?.today)
                Rectangle()
                    .fill(KixouTheme.stroke)
                    .frame(width: 1, height: 74)
                totalsColumn(title: "7 derniers jours", totals: summary?.week)
            }
        }
    }

    private func totalsColumn(title: String, totals: EnergyTotals?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .tracking(1.0)
                .foregroundStyle(KixouTheme.muted)
            Text(Fmt.kwh(totals?.kwh, digits: 2))
                .font(.system(size: 22, weight: .medium, design: .monospaced))
                .foregroundStyle(KixouTheme.text)
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Text(Fmt.eur(totals?.costEur, digits: 2))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(KixouTheme.muted)
            Text("Moy. \(Fmt.number(totals?.avgW, digits: 0)) W · Pic \(Fmt.number(totals?.peakW, digits: 0)) W")
                .font(.system(size: 11))
                .foregroundStyle(KixouTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var windowCard: some View {
        KixouCard(title: "Fenêtre analysée") {
            VStack(spacing: 10) {
                MetricRow(label: "Moyenne", value: Fmt.watts(summary?.window?.avgW, digits: 0))
                MetricRow(label: "Pic", value: Fmt.watts(summary?.window?.peakW, digits: 0))
                MetricRow(label: "Échantillons (10 s)",
                          value: "\(summary?.window?.samples ?? 0)")
            }
        }
    }

    // MARK: - Tariff

    private var tariffCard: some View {
        KixouCard(title: "Tarif électrique") {
            HStack(spacing: 12) {
                TextField("0.2516", text: $tariffText)
                    .keyboardType(.decimalPad)
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(KixouTheme.cardRaised.opacity(0.85)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(KixouTheme.stroke, lineWidth: 1))
                ActionButton(title: "Enregistrer", compact: true) {
                    let value = Double(tariffText.replacingOccurrences(of: ",", with: ".")) ?? 0.2516
                    Task { await api.saveEnergyTariff(value) }
                }
                .frame(width: 128)
            }
            Text("Le tarif convertit les kWh en euros sur les cartes de coût et dans le CSV.")
                .font(.system(size: 11))
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Savings

    private var savingsCard: some View {
        let savings = api.savings
        return KixouCard(title: "Économies vs stock 115 W") {
            VStack(spacing: 10) {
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
}
