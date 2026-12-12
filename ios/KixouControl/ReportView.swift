import SwiftUI

/// One-page monthly report: energy, cost, CO2, daily bars and the average wall
/// power per profile. The same page is rendered as a PNG on the PC, so the
/// phone can share it without rebuilding the layout.
struct ReportView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var days = 30
    @State private var tariffText = ""
    @State private var co2Text = ""
    @State private var didLoad = false

    private var report: MonthlyReport? { api.monthlyReport }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                rangeCard
                kpiSection
                dailyCard
                profilesCard
                settingsCard
                ActionButton(title: "Partager l'image du rapport",
                             icon: "square.and.arrow.up",
                             tone: .cyan) {
                    Task { await api.downloadMonthlyReport(days: days) }
                }
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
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

    // MARK: - Range

    private var rangeCard: some View {
        KixouCard(title: "Période", icon: "calendar",
                  badge: "\(report?.samples ?? 0) échantillons",
                  badgeTone: .neutral) {
            Picker("Période", selection: $days) {
                Text("30 jours").tag(30)
                Text("90 jours").tag(90)
            }
            .pickerStyle(.segmented)
            .onChange(of: days) { _, value in
                Task { await api.fetchMonthlyReport(days: value) }
            }
        }
    }

    // MARK: - KPIs

    private var kpiSection: some View {
        VStack(alignment: .leading, spacing: KixouSpace.s) {
            ConsoleSectionHeader(title: "Bilan", trailing: "baseline 115 W")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: KixouSpace.s),
                                GridItem(.flexible(), spacing: KixouSpace.s)],
                      spacing: KixouSpace.s) {
                MetricTile(label: "Énergie",
                           value: Fmt.number(report?.kwh, digits: 2),
                           unit: "kWh",
                           detail: "sur la période")
                MetricTile(label: "Coût",
                           value: Fmt.number(report?.costEur, digits: 2),
                           unit: "€",
                           detail: "au tarif actuel")
                MetricTile(label: "CO₂",
                           value: Fmt.number(report?.co2Kg, digits: 2),
                           unit: "kg",
                           detail: "\(Fmt.number(report?.co2GPerKwh, digits: 0)) g/kWh",
                           tone: .green)
                MetricTile(label: "Moyenne",
                           value: Fmt.number(report?.avgW, digits: 0),
                           unit: "W",
                           detail: "pic \(Fmt.number(report?.peakW, digits: 0)) W",
                           tone: .orange)
            }
        }
    }

    // MARK: - Daily bars

    private var dailyCard: some View {
        KixouCard(title: "kWh par jour", icon: "chart.bar.fill") {
            let points = Array((report?.series ?? []).suffix(21))
            let peak = max(points.compactMap { $0.kwh }.max() ?? 0, 0.01)
            if points.isEmpty {
                EmptyStateRow(text: "Pas encore d'historique d'énergie sur la période.")
            } else {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(points) { point in
                        let value = point.kwh ?? 0
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(value > 0 ? KixouTheme.accent : KixouTheme.cardRaised)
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
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(KixouTheme.muted)

                Text("Pic journalier : \(Fmt.number(peak, digits: 2)) kWh")
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
            }
        }
    }

    // MARK: - Profiles

    private var profilesCard: some View {
        KixouCard(title: "Puissance moyenne par profil", icon: "bolt.horizontal") {
            let profiles = report?.profiles ?? []
            if profiles.isEmpty {
                EmptyStateRow(text: "Aucun profil enregistré sur la période.")
            } else {
                VStack(spacing: KixouSpace.s) {
                    ForEach(profiles) { profile in
                        MetricRow(label: profile.title,
                                  value: "\(Fmt.number(profile.avgW, digits: 1)) W · \(profile.samples ?? 0) relevés",
                                  tone: (profile.avgW ?? 0) < 115 ? .green : .orange)
                    }
                }
            }
            Text("Chaque échantillon de 10 s est tagué avec le profil actif : la moyenne est mesurée, pas estimée.")
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Settings

    private var settingsCard: some View {
        KixouCard(title: "Tarif et CO₂", icon: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: KixouSpace.xs) {
                Text("Prix du kWh (€)")
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
                TextField("0.2516", text: $tariffText)
                    .keyboardType(.decimalPad)
                    .font(KixouType.mono(15))
                    .padding(.horizontal, KixouSpace.m)
                    .frame(minHeight: 46)
                    .background(KixouTheme.cardRaised,
                                in: RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous))
            }

            VStack(alignment: .leading, spacing: KixouSpace.xs) {
                Text("Intensité carbone (gCO₂/kWh)")
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
                TextField("56", text: $co2Text)
                    .keyboardType(.numberPad)
                    .font(KixouType.mono(15))
                    .padding(.horizontal, KixouSpace.m)
                    .frame(minHeight: 46)
                    .background(KixouTheme.cardRaised,
                                in: RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous))
            }

            ActionButton(title: "Enregistrer", icon: "checkmark", tone: .cyan) {
                let tariff = Double(tariffText.replacingOccurrences(of: ",", with: ".")) ?? 0.2516
                let co2 = Double(co2Text.replacingOccurrences(of: ",", with: ".")) ?? 56
                Task {
                    await api.saveEnergySettings(tariff: tariff, co2GPerKwh: co2)
                    await loadAll()
                }
            }

            Text("56 gCO₂/kWh est l'ordre de grandeur du réseau français. Ajuste la valeur si ton fournisseur publie un chiffre annuel.")
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
