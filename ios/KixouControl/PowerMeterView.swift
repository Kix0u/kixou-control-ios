import SwiftUI

/// Local smart-plug configuration and live reading.
///
/// The PC estimates its wall power from the CPU and GPU dies. A plug turns that
/// estimate into a measurement, and every figure built on it (savings, eco
/// score, target regulator) becomes true instead of modelled.
struct PowerMeterView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var enabled = false
    @State private var driver = "tasmota"
    @State private var host = ""
    @State private var username = ""
    @State private var password = ""
    @State private var testing = false
    @State private var saving = false
    @State private var didLoad = false

    private var meter: PowerMeterStatus { api.powerMeter }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                readingCard
                configCard
                referenceCard
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
        .navigationTitle("Prise connectée")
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
        await api.fetchPowerMeter()
        apply(meter: api.powerMeter)
    }

    private func apply(meter: PowerMeterStatus) {
        enabled = meter.enabled ?? false
        driver = (meter.driver ?? "tasmota").lowercased() == "shelly" ? "shelly" : "tasmota"
        host = meter.host ?? ""
        username = meter.username ?? ""
    }

    // MARK: - Live reading

    private var readingCard: some View {
        KixouCard(title: "Mesure murale",
                  icon: "power",
                  badge: meter.stateLabel,
                  badgeTone: meter.tone) {
            HStack(alignment: .firstTextBaseline, spacing: KixouSpace.xs) {
                Text(Fmt.number(meter.watts, digits: 1))
                    .font(KixouType.mono(40, weight: .semibold))
                    .foregroundStyle(meter.isLive ? KixouTheme.text : KixouTheme.muted)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                Text("W")
                    .font(KixouType.mono(14))
                    .foregroundStyle(KixouTheme.muted)
                Spacer(minLength: KixouSpace.s)
                MeasurementBadge(source: meter.isLive ? "meter" : "estimate",
                                 age: meter.ageSeconds)
            }

            Hairline()

            MetricRow(label: "Tension", value: meter.voltage.map { "\(Fmt.number($0, digits: 0)) V" } ?? "—")
            MetricRow(label: "Compteur de la prise",
                      value: meter.totalKwh.map { "\(Fmt.number($0, digits: 2)) kWh" } ?? "—")
            MetricRow(label: "Type", value: meter.driverLabel)

            if let error = meter.error, !error.isEmpty {
                Hairline()
                HStack(alignment: .top, spacing: KixouSpace.s) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(KixouTheme.orange)
                    Text(error)
                        .font(KixouType.note)
                        .foregroundStyle(KixouTheme.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text("Une valeur fraîche remplace l'estimation dans le dashboard, l'historique, les économies et la régulation de puissance.")
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Configuration

    private var configCard: some View {
        KixouCard(title: "Configuration", icon: "slider.horizontal.3") {
            HStack {
                Text("Prise")
                    .font(KixouType.body)
                    .foregroundStyle(KixouTheme.text)
                Spacer()
            }
            Picker("Prise", selection: $driver) {
                Text("Tasmota").tag("tasmota")
                Text("Shelly").tag("shelly")
            }
            .pickerStyle(.segmented)

            field(title: "Adresse (IP ou nom)", text: $host, placeholder: "192.168.1.50 ou prise.local")
            field(title: "Utilisateur (facultatif)", text: $username, placeholder: "admin")

            VStack(alignment: .leading, spacing: KixouSpace.xs) {
                Text("Mot de passe")
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
                SecureField(meter.hasPassword == true ? "Conservé — laisser vide" : "Mot de passe de la prise",
                            text: $password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(KixouType.mono(14))
                    .padding(.horizontal, KixouSpace.m)
                    .frame(minHeight: 46)
                    .background(KixouTheme.cardRaised,
                                in: RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                            .strokeBorder(KixouTheme.stroke, lineWidth: 1)
                    }
            }

            ToggleRow(title: "Activer la prise",
                      subtitle: "Lecture toutes les 5 s sur le réseau local, sans cloud.",
                      isOn: $enabled)

            HStack(spacing: KixouSpace.s) {
                ActionButton(title: saving ? "Enregistrement…" : "Enregistrer",
                             icon: "checkmark",
                             tone: .cyan) {
                    Task { await save() }
                }
                .disabled(saving)

                ActionButton(title: testing ? "Test…" : "Tester",
                             icon: "bolt",
                             tone: .neutral,
                             filled: false) {
                    Task { await test() }
                }
                .disabled(testing)
            }

            Text("Tasmota : commande Status 8. Shelly : API RPC du firmware gen2, avec repli sur /status (gen1).")
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func field(title: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: KixouSpace.xs) {
            Text(title)
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.muted)
            TextField(placeholder, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .font(KixouType.mono(14))
                .padding(.horizontal, KixouSpace.m)
                .frame(minHeight: 46)
                .background(KixouTheme.cardRaised,
                            in: RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                        .strokeBorder(KixouTheme.stroke, lineWidth: 1)
                }
        }
    }

    private func save() async {
        saving = true
        await api.savePowerMeter(enabled: enabled,
                                 driver: driver,
                                 host: host,
                                 username: username,
                                 password: password)
        password = ""
        apply(meter: api.powerMeter)
        saving = false
    }

    private func test() async {
        testing = true
        await api.testPowerMeter()
        testing = false
    }

    // MARK: - Reference

    private var referenceCard: some View {
        KixouCard(title: "Pourquoi une prise", icon: "info.circle") {
            Text("Sans prise, la puissance murale est calculée : puissance CPU + puissance GPU + 12 à 20 W de plateforme. L'estimation suffit pour comparer deux profils, pas pour annoncer une consommation exacte.")
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)

            Hairline()

            MetricRow(label: "Baseline stock comparée", value: "115 W")
            MetricRow(label: "Fréquence de lecture", value: "5 s")
            MetricRow(label: "Réseau", value: "LAN uniquement")
        }
    }
}
