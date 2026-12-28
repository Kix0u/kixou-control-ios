import SwiftUI

/// Local smart-plug configuration and live reading. Native grouped `List`.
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
        List {
            readingSection
            configSection
            referenceSection
        }
        .navigationTitle(T("Prise connectée"))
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

    private var readingSection: some View {
        Section {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(Fmt.number(meter.watts, digits: 1))
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .foregroundStyle(meter.isLive ? KixouTheme.text : KixouTheme.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                Text("W")
                    .font(.title3)
                    .foregroundStyle(KixouTheme.secondary)
                Spacer(minLength: 8)
                MeasurementBadge(source: meter.isLive ? "meter" : "estimate",
                                 age: meter.ageSeconds)
            }
            MetricRow(label: T("Tension"), value: meter.voltage.map { "\(Fmt.number($0, digits: 0)) V" } ?? "—")
            MetricRow(label: T("Compteur de la prise"),
                      value: meter.totalKwh.map { "\(Fmt.number($0, digits: 2)) kWh" } ?? "—")
            MetricRow(label: "Type", value: meter.driverLabel)

            if let error = meter.error, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.orange)
            }
        } header: {
            HStack {
                Text(T("Mesure murale"))
                Spacer()
                TechBadge(text: meter.stateLabel, tone: meter.tone)
            }
        } footer: {
            Text(T("Une valeur fraîche remplace l'estimation dans le dashboard, l'historique, les économies et la régulation de puissance."))
        }
    }

    // MARK: - Configuration

    private var configSection: some View {
        Section {
            Picker(T("Prise"), selection: $driver) {
                Text("Tasmota").tag("tasmota")
                Text("Shelly").tag("shelly")
            }
            .pickerStyle(.segmented)

            TextField(T("192.168.1.50 ou prise.local"), text: $host)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .font(.body.monospaced())
            TextField(T("Utilisateur (facultatif)"), text: $username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField(meter.hasPassword == true ? T("Conservé — laisser vide") : T("Mot de passe de la prise"),
                        text: $password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            Toggle(T("Activer la prise"), isOn: $enabled)
                .tint(KixouTheme.green)

            HStack(spacing: 8) {
                ActionButton(title: saving ? T("Enregistrement…") : T("Enregistrer"),
                             icon: "checkmark",
                             tone: .cyan, compact: true) {
                    Task { await save() }
                }
                .disabled(saving)

                ActionButton(title: testing ? T("Test…") : T("Tester"),
                             icon: "bolt",
                             tone: .neutral,
                             filled: false, compact: true) {
                    Task { await test() }
                }
                .disabled(testing)
            }
        } header: {
            Text("Configuration")
        } footer: {
            Text(T("Lecture toutes les 5 s sur le réseau local, sans cloud. Tasmota : commande Status 8. Shelly : API RPC du firmware gen2, avec repli sur /status (gen1)."))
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

    private var referenceSection: some View {
        Section {
            Text(T("Sans prise, la puissance murale est calculée : puissance CPU + puissance GPU + 12 à 20 W de plateforme. L'estimation suffit pour comparer deux profils, pas pour annoncer une consommation exacte."))
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)
            MetricRow(label: T("Baseline stock comparée"), value: "115 W")
        } header: {
            Text(T("Pourquoi une prise"))
        }
    }
}
