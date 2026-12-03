import SwiftUI
import Foundation

struct NightView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var scheduleEnabled = false
    @State private var startTime = NightView.date(hour: 23, minute: 30)
    @State private var endTime = NightView.date(hour: 7, minute: 0)
    @State private var restoreMode = "STOCK_RESTORE"

    @State private var brightness: Double = 50
    @State private var volume: Double = 50
    @State private var rgbHex = "00FF66"
    @State private var powerAction = "shutdown"

    @State private var automationEnabled = false
    @State private var idleEnabled = false
    @State private var idleMinutes: Double = 15
    @State private var emptyEnabled = false
    @State private var emptyMinutes: Double = 30
    @State private var returnWake = true
    @State private var didLoad = false

    private var nightActive: Bool { api.isNightActive }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                nightHero
                schedulerCard
                displayCard
                inputCard
                subsystemsCard
                mediaCard
                automationCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
        .navigationTitle("Mode Nuit")
        .navigationBarTitleDisplayMode(.large)
        .refreshable { await loadAll() }
        .task {
            if !didLoad {
                didLoad = true
                await loadAll()
            }
        }
    }

    private func loadAll() async {
        await api.fetchNight()
        await api.fetchBootstrap()
        await api.fetchAutomation()
        syncNight()
        syncAutomation()
    }

    private func syncNight() {
        let status = api.night
        scheduleEnabled = status.scheduleEnabled ?? status.config?.scheduleEnabled ?? false
        startTime = NightView.date(from: status.startTime ?? status.config?.startTime ?? "23:30")
        endTime = NightView.date(from: status.endTime ?? status.config?.endTime ?? "07:00")
        restoreMode = status.restoreMode ?? status.config?.restoreMode ?? "STOCK_RESTORE"
    }

    private func syncAutomation() {
        let rules = api.automation
        automationEnabled = rules.enabled ?? false
        idleEnabled = rules.idle?.enabled ?? false
        idleMinutes = rules.idle?.minutes ?? 15
        emptyEnabled = rules.emptyHotspot?.enabled ?? false
        emptyMinutes = rules.emptyHotspot?.minutes ?? 30
        returnWake = rules.returnWake ?? true
    }

    // MARK: - Hero

    private var nightHero: some View {
        KixouCard(title: "Mode nuit silencieux", icon: "moon",
                  badge: nightActive ? "Actif" : "Prêt",
                  badgeTone: nightActive ? .green : .neutral) {
            Button {
                Task { await api.toggleNightMode(!nightActive) }
            } label: {
                Label(nightActive ? "Quitter le mode nuit" : "Activer le mode nuit",
                      systemImage: nightActive ? "sun.max" : "moon")
                    .font(.system(size: 15, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(nightActive ? KixouTheme.cardRaised : KixouTheme.accent,
                                in: RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                            .strokeBorder(nightActive ? KixouTheme.stroke : Color.clear, lineWidth: 1)
                    }
                    .foregroundStyle(nightActive ? KixouTheme.text : Color(hex: 0x14100A))
            }
            .buttonStyle(KixouPressStyle())

            VStack(alignment: .leading, spacing: 8) {
                checklistItem("Écrans coupés (hard-lock)")
                checklistItem("Ryzen verrouillé 1.8 GHz · 22 threads C6")
                checklistItem("RTX 4060 Ti P8 · 210/405 MHz · 0 RPM")
                checklistItem("RGB & LEDs éteintes (#000000)")
                checklistItem("Codec audio Realtek muet (D3 sleep)")
                checklistItem("Clavier & souris gelés")
                checklistItem("Hotspot Wi-Fi 6 & serveur actifs")
            }
        }
    }

    private func checklistItem(_ text: String) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(KixouTheme.muted)
                .frame(width: 4, height: 4)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(KixouTheme.secondary)
        }
        .frame(minHeight: 20)
    }

    // MARK: - Scheduler

    private var schedulerCard: some View {
        KixouCard(title: "Scheduler minuit", icon: "calendar.badge.clock", badge: "24/7", badgeTone: .cyan) {
            ToggleRow(title: "Automatisation quotidienne",
                      subtitle: "Active et libère le mode silencieux selon l'horaire",
                      isOn: $scheduleEnabled)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Début")
                        .font(.system(size: 12))
                        .foregroundStyle(KixouTheme.secondary)
                    DatePicker("", selection: $startTime, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .datePickerStyle(.compact)
                        .tint(KixouTheme.cyan)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Fin")
                        .font(.system(size: 12))
                        .foregroundStyle(KixouTheme.secondary)
                    DatePicker("", selection: $endTime, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .datePickerStyle(.compact)
                        .tint(KixouTheme.cyan)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Action au réveil")
                    .font(.system(size: 12))
                    .foregroundStyle(KixouTheme.secondary)
                Picker("Action au réveil", selection: $restoreMode) {
                    Text("Restaurer 100 % stock").tag("STOCK_RESTORE")
                    Text("Rester en LIGHT-ECO").tag("LIGHT_ECO")
                    Text("Arrêt complet").tag("SHUTDOWN")
                    Text("Mise en veille").tag("SLEEP")
                }
                .pickerStyle(.menu)
                .tint(KixouTheme.cyan)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            ActionButton(title: "Enregistrer l'horaire", icon: "checkmark.circle.fill", tone: .cyan) {
                Task {
                    await api.saveNightSchedule(enabled: scheduleEnabled,
                                                start: NightView.timeString(startTime),
                                                end: NightView.timeString(endTime),
                                                restore: restoreMode)
                    syncNight()
                }
            }
        }
    }

    // MARK: - Display

    private var displayCard: some View {
        KixouCard(title: "Écran & moniteur", icon: "display", badge: "DDC/CI", badgeTone: .neutral) {
            HStack(spacing: 8) {
                ActionButton(title: "Éteindre", icon: "moon.fill", tone: .red) {
                    Task { await api.setScreen(on: false) }
                }
                ActionButton(title: "Réveiller", icon: "sun.max.fill", tone: .green) {
                    Task { await api.setScreen(on: true) }
                }
            }

            ToggleRow(title: "Hard-lock écrans éteints",
                      subtitle: "Blackout persistant, ignore les réveils souris",
                      badge: (api.peripherals.hardLockScreen ?? false) ? "LOCKED" : "OFF",
                      badgeTone: (api.peripherals.hardLockScreen ?? false) ? .red : .neutral,
                      isOn: Binding(
                        get: { api.peripherals.hardLockScreen ?? false },
                        set: { value in Task { await api.setHardLock(value) } }
                      ), danger: true)

            ToggleRow(title: "Switch 60 Hz éco",
                      subtitle: "Réduit la charge du moteur d'affichage GPU",
                      badge: (api.peripherals.refreshRate60hz ?? false) ? "60 HZ" : "NATIVE",
                      badgeTone: (api.peripherals.refreshRate60hz ?? false) ? .green : .neutral,
                      isOn: Binding(
                        get: { api.peripherals.refreshRate60hz ?? false },
                        set: { value in Task { await api.setRefreshRate60(value) } }
                      ))

            SliderRow(title: "Luminosité DDC/CI",
                      valueLabel: "\(Int(brightness)) %",
                      value: $brightness, range: 0...100, step: 1,
                      tint: KixouTheme.cyan) { editing in
                if !editing { Task { await api.setBrightness(Int(brightness)) } }
            }
        }
    }

    // MARK: - Input

    private var inputCard: some View {
        KixouCard(title: "Clavier & souris", icon: "keyboard", badge: "0 W USB", badgeTone: .red) {
            ToggleRow(title: "Souris — gel safe (Mode A)",
                      subtitle: "Win32 BlockInput + blocage des réveils",
                      isOn: Binding(get: { api.peripherals.mouseMode1Blocked ?? false },
                                    set: { value in Task { await api.setMouseBlock(value) } }),
                      danger: true)
            ToggleRow(title: "Souris — coupure USB (Mode B)",
                      subtitle: "Désactivation PnP, capteur optique hors tension",
                      badge: "0 W", badgeTone: .red,
                      isOn: Binding(get: { api.peripherals.mouseMode2Cut ?? false },
                                    set: { value in Task { await api.setMouseCutoff(value) } }),
                      danger: true)
            ToggleRow(title: "Clavier — gel safe (Mode A)",
                      subtitle: "Gel d'entrée et désarmement des réveils",
                      isOn: Binding(get: { api.peripherals.keyboardMode1Blocked ?? false },
                                    set: { value in Task { await api.setKeyboardBlock(value) } }),
                      danger: true)
            ToggleRow(title: "Clavier — coupure USB (Mode B)",
                      subtitle: "Désactivation composite, coupe RGB et switches",
                      badge: "0 W", badgeTone: .red,
                      isOn: Binding(get: { api.peripherals.keyboardMode2Cut ?? false },
                                    set: { value in Task { await api.setKeyboardCutoff(value) } }),
                      danger: true)
        }
    }

    // MARK: - Subsystems

    private var subsystemsCard: some View {
        KixouCard(title: "Sous-systèmes", icon: "powerplug", badge: "CUTOFFS", badgeTone: .orange) {
            ToggleRow(title: "Webcam", subtitle: "Désactivation PnP caméra pour confidentialité & énergie",
                      badge: "0 W", badgeTone: .red,
                      isOn: Binding(get: { api.peripherals.webcamDisabled ?? false },
                                    set: { value in Task { await api.setWebcam(value) } }),
                      danger: true)
            ToggleRow(title: "Radio Bluetooth", subtitle: "Désactivation PnP de l'adaptateur Bluetooth",
                      badge: "0 W", badgeTone: .red,
                      isOn: Binding(get: { api.peripherals.bluetoothDisabled ?? false },
                                    set: { value in Task { await api.setBluetooth(value) } }),
                      danger: true)
            ToggleRow(title: "Muet audio DAC / haut-parleurs",
                      subtitle: "Le codec Realtek entre en D3 cold sleep",
                      isOn: Binding(get: { api.peripherals.audioMuted ?? false },
                                    set: { value in Task { await api.setAudioMute(value) } }),
                      danger: true)
            ToggleRow(title: "Cartes réseau secondaires",
                      subtitle: "Désactive VMnet1, VMnet8 et Ethernet USB",
                      badge: (api.telemetry.secondaryNicsDisabled ?? api.bootstrap.secondaryNicsDisabled ?? false) ? "OFF" : "ON",
                      badgeTone: .red,
                      isOn: Binding(get: { api.telemetry.secondaryNicsDisabled ?? api.bootstrap.secondaryNicsDisabled ?? false },
                                    set: { value in Task { await api.setSecondaryNics(value) } }),
                      danger: true)
            ToggleRow(title: "Blackout RGB & LEDs",
                      subtitle: "LEDs #000000, USB suspend, NVMe APST 100 ms",
                      isOn: Binding(get: { api.peripherals.rgbBlackout ?? false },
                                    set: { value in Task { await api.setRgbBlackout(value) } }),
                      danger: true)
            HStack(spacing: 8) {
                Text("Couleur RGB")
                    .font(.kixou(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(KixouTheme.muted)
                Spacer(minLength: 4)
                ForEach(["00FF66", "00B4FF", "B000FF", "FF6B00", "FFFFFF"], id: \.self) { hex in
                    Button {
                        rgbHex = hex
                        Task { await api.setRgbColor(hex) }
                    } label: {
                        Circle()
                            .fill(Color(hex: UInt32(hex, radix: 16) ?? 0xFFFFFF))
                            .frame(width: 18, height: 18)
                            .overlay(
                                Circle().strokeBorder(rgbHex.uppercased() == hex
                                                      ? KixouTheme.text
                                                      : KixouTheme.stroke,
                                                      lineWidth: rgbHex.uppercased() == hex ? 2 : 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
                TextField("#RRGGBB", text: $rgbHex)
                    .font(.kixou(size: 10, weight: .medium, design: .monospaced))
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.center)
                    .frame(width: 78)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7).fill(KixouTheme.cardRaised))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(KixouTheme.stroke, lineWidth: 1))
                    .onSubmit { Task { await api.setRgbColor(rgbHex) } }
            }
            ToggleRow(title: "Bouton d'allumage",
                      subtitle: "Verrouille le bouton du boîtier",
                      badge: (api.peripherals.powerButtonLocked ?? false) ? "LOCKED" : "ACTIVE",
                      badgeTone: (api.peripherals.powerButtonLocked ?? false) ? .orange : .green,
                      isOn: Binding(get: { api.peripherals.powerButtonLocked ?? false },
                                    set: { value in Task { await api.setPowerButtonLock(value) } }),
                      danger: true)
            HStack(spacing: 8) {
                Text("Action du bouton power")
                    .font(.kixou(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(KixouTheme.muted)
                Spacer(minLength: 4)
                Picker("Action", selection: $powerAction) {
                    Text("Rien").tag("nothing")
                    Text("Veille").tag("sleep")
                    Text("Hiberner").tag("hibernate")
                    Text("Arrêter").tag("shutdown")
                }
                .pickerStyle(.menu)
                .tint(KixouTheme.orange)
                .onChange(of: powerAction) { _, value in
                    Task { await api.setPowerButtonAction(value) }
                }
            }
            ToggleRow(title: "LED bouton & boîtier",
                      subtitle: "Coupe l'éclairage du bouton et de la carte mère",
                      badge: (api.peripherals.chassisLedOff ?? false) ? "0 W OFF" : "ON",
                      badgeTone: (api.peripherals.chassisLedOff ?? false) ? .orange : .green,
                      isOn: Binding(get: { api.peripherals.chassisLedOff ?? false },
                                    set: { value in Task { await api.setChassisLed(value) } }),
                      danger: true)
        }
    }

    // MARK: - Media

    private var mediaCard: some View {
        KixouCard(title: "Média & volume", icon: "speaker.wave.2.fill", badge: "REALTEK", badgeTone: .neutral) {
            SliderRow(title: "Volume master",
                      valueLabel: "\(Int(volume)) %",
                      value: $volume, range: 0...100, step: 2,
                      tint: KixouTheme.cyan) { editing in
                if !editing { Task { await api.setVolume(Int(volume)) } }
            }
            HStack(spacing: 8) {
                mediaButton("backward.fill", action: "prev", tone: .neutral)
                mediaButton("playpause.fill", action: "playpause", tone: .cyan)
                mediaButton("forward.fill", action: "next", tone: .neutral)
                mediaButton("speaker.slash.fill", action: "mute", tone: .red)
            }
        }
    }

    private func mediaButton(_ icon: String, action: String, tone: KixouTone) -> some View {
        Button {
            Task { await api.sendMediaKey(action) }
        } label: {
            Image(systemName: icon)
                .font(.kixou(size: 15, weight: .medium))
                .foregroundStyle(tone == .neutral ? KixouTheme.text : tone.color)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(tone == .neutral ? KixouTheme.cardRaised : tone.background)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Automation

    private var automationCard: some View {
        KixouCard(title: "Règles automatiques", icon: "gearshape.2.fill",
                  badge: automationEnabled ? "ON" : "OFF",
                  badgeTone: automationEnabled ? .green : .neutral) {
            ToggleRow(title: "Moteur d'automatisation",
                      subtitle: "Les actions manuelles restent prioritaires 90 s",
                      isOn: $automationEnabled)

            ToggleRow(title: "Inactivité → LIGHT-ECO",
                      subtitle: "Bascule après \(Int(idleMinutes)) min sans clavier/souris",
                      isOn: $idleEnabled)
            SliderRow(title: "Seuil d'inactivité", valueLabel: "\(Int(idleMinutes)) min",
                      value: $idleMinutes, range: 5...60, step: 5, tint: KixouTheme.orange)

            ToggleRow(title: "Hotspot vide → écrans off",
                      subtitle: "ULTRA-ECO après \(Int(emptyMinutes)) min sans client",
                      isOn: $emptyEnabled)
            SliderRow(title: "Seuil sans client", valueLabel: "\(Int(emptyMinutes)) min",
                      value: $emptyMinutes, range: 5...120, step: 5, tint: KixouTheme.orange)

            ToggleRow(title: "Réveil au retour d'un client",
                      subtitle: "Rallume les écrans et restaure le profil",
                      isOn: $returnWake)

            ActionButton(title: "Enregistrer les règles", icon: "checkmark.circle.fill", tone: .cyan) {
                Task {
                    await api.saveAutomation(enabled: automationEnabled,
                                             idleEnabled: idleEnabled,
                                             idleMinutes: idleMinutes,
                                             emptyEnabled: emptyEnabled,
                                             emptyMinutes: emptyMinutes,
                                             returnWake: returnWake)
                    syncAutomation()
                }
            }
        }
    }

    // MARK: - Date helpers

    static func date(hour: Int, minute: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    }

    static func date(from string: String) -> Date {
        let parts = string.split(separator: ":")
        let hour = Int(parts.first ?? "23") ?? 23
        let minute = Int(parts.last ?? "30") ?? 30
        return date(hour: hour, minute: minute)
    }

    static func timeString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
