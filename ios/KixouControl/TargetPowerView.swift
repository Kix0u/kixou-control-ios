import SwiftUI

/// Target wall power: the user picks a watt ceiling and the regulator walks the
/// profile ladder until the measurement passes under it.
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
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                statusCard
                settingsCard
                if !measured { meterHint }
                explanationCard
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
        .navigationTitle("Cible de puissance")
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

    private var statusCard: some View {
        KixouCard(title: "Régulation",
                  icon: "target",
                  badge: enabled ? "ACTIVE" : "ARRÊTÉE",
                  badgeTone: enabled ? .green : .neutral) {
            HStack(alignment: .firstTextBaseline, spacing: KixouSpace.xs) {
                Text(Fmt.number(status.currentW ?? api.telemetry.power?.totalWallWatts, digits: 1))
                    .font(KixouType.mono(38, weight: .semibold))
                    .foregroundStyle(KixouTheme.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                Text("W")
                    .font(KixouType.mono(14))
                    .foregroundStyle(KixouTheme.muted)
                Spacer(minLength: KixouSpace.s)
                MeasurementBadge(source: api.telemetry.power?.source)
            }

            Text("Cible \(Fmt.number(targetWatts, digits: 0)) W · marge ± \(Fmt.number(hysteresisWatts, digits: 0)) W")
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.secondary)

            if !status.ladder.isEmpty {
                Hairline()
                LadderRail(ladder: status.ladder, rung: status.rung ?? 0)
                HStack {
                    Text("Profil courant")
                        .font(KixouType.note)
                        .foregroundStyle(KixouTheme.muted)
                    Spacer()
                    Text(status.profile ?? "—")
                        .font(KixouType.mono(12))
                        .foregroundStyle(KixouTheme.text)
                }
            }

            if let blocked = status.blockedLabel {
                Hairline()
                hint(blocked, tone: KixouTheme.orange)
            } else if let reason = status.reasonLabel {
                Hairline()
                hint(reason, tone: KixouTheme.yellow)
            } else if let step = status.lastStep, step != "none" {
                Hairline()
                hint(step == "down" ? "Dernier mouvement : un cran plus économe."
                                    : "Dernier mouvement : un cran plus puissant.",
                     tone: KixouTheme.muted)
            }
        }
    }

    private func hint(_ text: String, tone: Color) -> some View {
        HStack(alignment: .top, spacing: KixouSpace.s) {
            Image(systemName: "info.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tone)
            Text(text)
                .font(KixouType.note)
                .foregroundStyle(tone)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Settings

    private var settingsCard: some View {
        KixouCard(title: "Plafond", icon: "slider.horizontal.3") {
            ToggleRow(title: "Réguler automatiquement",
                      subtitle: "Descend d'un cran au-dessus de la cible, remonte après 60 s sous la cible.",
                      isOn: $enabled)

            SliderRow(title: "Puissance cible",
                      valueLabel: "\(Fmt.number(targetWatts, digits: 0)) W",
                      value: $targetWatts,
                      range: 15...200,
                      step: 1,
                      onEditingChanged: { editing in
                          if !editing { Task { await save() } }
                      })

            SliderRow(title: "Marge (anti-oscillation)",
                      valueLabel: "± \(Fmt.number(hysteresisWatts, digits: 0)) W",
                      value: $hysteresisWatts,
                      range: 1...20,
                      step: 1,
                      tint: KixouTheme.accentSecondary,
                      onEditingChanged: { editing in
                          if !editing { Task { await save() } }
                      })

            ActionButton(title: saving ? "Enregistrement…" : "Appliquer",
                         icon: "checkmark",
                         tone: .cyan) {
                Task { await save() }
            }
            .disabled(saving)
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

    private var meterHint: some View {
        KixouCard(title: "Mesure", badge: "ESTIMÉ", badgeTone: .neutral) {
            Text("La régulation suit la puissance murale. Sans prise connectée elle suit l'estimation, qui ignore l'écran et les périphériques.")
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            NavigationLink {
                PowerMeterView()
            } label: {
                KixouLinkRow(title: "Configurer une prise",
                             subtitle: "Tasmota ou Shelly, sur le réseau local",
                             icon: "power",
                             badge: "Conseillé",
                             tone: .green)
            }
            .buttonStyle(KixouPressStyle())
        }
    }

    private var explanationCard: some View {
        KixouCard(title: "Comment ça marche", icon: "info.circle") {
            Text("1. La puissance murale est comparée à la cible plus la marge.\n2. Deux cycles au-dessus (20 s) font descendre d'un cran : STOCK → LIGHT → ULTRA → SUPRÊME.\n3. Six cycles sous la cible (60 s) font remonter d'un cran, pour ne pas rester bridé sans raison.\n4. Le régulateur s'arrête pendant le mode nuit ou une alerte thermique.")
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
