import SwiftUI

/// Target wall power: the user picks a watt ceiling and the regulator walks the
/// profile ladder until the measurement passes under it. Native grouped `List`.
struct TargetPowerView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var enabled = false
    @State private var targetWatts: Double = 45
    @State private var hysteresisWatts: Double = 5
    @State private var saving = false
    @State private var didLoad = false

    private var status: PowerTargetStatus { api.powerTarget }
    private var measured: Bool { api.telemetry.power?.isMeasured == true || api.powerMeter.isLive }

    var body: some View {
        List {
            statusSection
            settingsSection
            if !measured { meterSection }
            explanationSection
        }
        .navigationTitle(T("Cible de puissance"))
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
        await api.fetchPowerTarget()
        await api.fetchPowerMeter()
        apply(status: api.powerTarget)
    }

    private func apply(status: PowerTargetStatus) {
        enabled = status.enabled ?? false
        targetWatts = min(200, max(15, status.targetWatts ?? 45))
        hysteresisWatts = min(20, max(1, status.hysteresisWatts ?? 5))
    }

    // MARK: - Status

    private var statusSection: some View {
        Section {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(Fmt.number(status.currentW ?? api.telemetry.power?.totalWallWatts, digits: 1))
                    .font(.system(size: 38, weight: .semibold, design: .rounded))
                    .foregroundStyle(KixouTheme.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                Text("W")
                    .font(.title3)
                    .foregroundStyle(KixouTheme.secondary)
                Spacer(minLength: 8)
                MeasurementBadge(source: api.telemetry.power?.source)
            }

            Text(T("Cible %@ W · marge ± %@ W", String(describing: Fmt.number(targetWatts, digits: 0)), String(describing: Fmt.number(hysteresisWatts, digits: 0))))
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)

            if !status.ladder.isEmpty {
                LadderRail(ladder: status.ladder, rung: status.rung ?? 0)
                    .padding(.vertical, 2)
                MetricRow(label: T("Profil courant"),
                          value: status.profile ?? "—",
                          monospaced: true)
            }

            if let blocked = status.blockedLabel {
                Label(blocked, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.orange)
            } else if let reason = status.reasonLabel {
                Label(reason, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.yellow)
            } else if let step = status.lastStep, step != "none" {
                Label(step == "down" ? T("Dernier mouvement : un cran plus économe.")
                                     : T("Dernier mouvement : un cran plus puissant."),
                      systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
            }
        } header: {
            HStack {
                Text(T("Régulation"))
                Spacer()
                TechBadge(text: enabled ? "ACTIVE" : T("ARRÊTÉE"), tone: enabled ? .green : .neutral)
            }
        }
    }

    // MARK: - Settings

    private var settingsSection: some View {
        Section {
            ToggleRow(title: T("Réguler automatiquement"),
                      subtitle: T("Descend d'un cran au-dessus de la cible, remonte après 60 s sous la cible."),
                      isOn: $enabled)

            SliderRow(title: T("Puissance cible"),
                      valueLabel: "\(Fmt.number(targetWatts, digits: 0)) W",
                      value: $targetWatts,
                      range: 15...200,
                      step: 1,
                      onEditingChanged: { editing in
                          if !editing { Task { await save() } }
                      })

            SliderRow(title: T("Marge (anti-oscillation)"),
                      valueLabel: "± \(Fmt.number(hysteresisWatts, digits: 0)) W",
                      value: $hysteresisWatts,
                      range: 1...20,
                      step: 1,
                      tint: KixouTheme.accentSecondary,
                      onEditingChanged: { editing in
                          if !editing { Task { await save() } }
                      })

            ActionButton(title: saving ? T("Enregistrement…") : T("Appliquer"),
                         icon: "checkmark",
                         tone: .cyan) {
                Task { await save() }
            }
            .disabled(saving)
        } header: {
            Text(T("Plafond"))
        }
    }

    private func save() async {
        saving = true
        await api.savePowerTarget(enabled: enabled,
                                  targetWatts: targetWatts,
                                  hysteresisWatts: hysteresisWatts)
        apply(status: api.powerTarget)
        saving = false
    }

    private var meterSection: some View {
        Section {
            Text(T("La régulation suit la puissance murale. Sans prise connectée elle suit l'estimation, qui ignore l'écran et les périphériques."))
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)
            NavigationLink {
                PowerMeterView()
            } label: {
                Label(T("Configurer une prise"), systemImage: "power")
            }
        } header: {
            HStack {
                Text(T("Mesure"))
                Spacer()
                TechBadge(text: T("ESTIMÉ"), tone: .neutral)
            }
        }
    }

    private var explanationSection: some View {
        Section(T("Comment ça marche")) {
            VStack(alignment: .leading, spacing: 8) {
                Text(T("1. La puissance murale est comparée à la cible plus la marge."))
                Text(T("2. Deux cycles au-dessus (20 s) font descendre d'un cran : STOCK → LIGHT → ULTRA → SUPRÊME."))
                Text(T("3. Six cycles sous la cible (60 s) font remonter d'un cran, pour ne pas rester bridé sans raison."))
                Text(T("4. Le régulateur s'arrête pendant le mode nuit ou une alerte thermique."))
            }
            .font(.footnote)
            .foregroundStyle(KixouTheme.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
