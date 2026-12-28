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
        List {
            heroSection
            schedulerSection
            displaySection
            inputSection
            subsystemsSection
            mediaSection
            automationSection
        }
        .navigationTitle(T("Mode Nuit"))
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

    private var heroSection: some View {
        Section {
            ActionButton(title: nightActive ? T("Quitter le mode nuit") : T("Activer le mode nuit"),
                         icon: nightActive ? "sun.max.fill" : "moon.stars.fill",
                         tone: nightActive ? .neutral : .cyan,
                         filled: !nightActive) {
                Task { await api.toggleNightMode(!nightActive) }
            }
            checklistItem(T("Écrans coupés (hard-lock)"))
            checklistItem(T("Ryzen verrouillé 1.8 GHz · 22 threads C6"))
            checklistItem("RTX 4060 Ti P8 · 210/405 MHz · 0 RPM")
            checklistItem(T("RGB & LEDs éteintes (#000000)"))
            checklistItem(T("Codec audio Realtek muet (D3 sleep)"))
            checklistItem(T("Clavier & souris gelés"))
            checklistItem(T("Hotspot Wi-Fi 6 & serveur actifs"))
        } header: {
            Text(T("Mode nuit silencieux"))
        } footer: {
            Text(nightActive ? T("Le mode nuit est actif.") : T("Prêt à activer."))
        }
    }

    private func checklistItem(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .symbolRenderingMode(.hierarchical)
    }

    // MARK: - Scheduler

    private var schedulerSection: some View {
        Section {
            ToggleRow(title: T("Automatisation quotidienne"),
                      subtitle: T("Active et libère le mode silencieux selon l'horaire"),
                      isOn: $scheduleEnabled)
            DatePicker(selection: $startTime, displayedComponents: .hourAndMinute) { Text(T("Début")) }
            DatePicker(selection: $endTime, displayedComponents: .hourAndMinute) { Text(T("Fin")) }
            Picker(T("Action au réveil"), selection: $restoreMode) {
                Text(T("Restaurer 100 % stock")).tag("STOCK_RESTORE")
                Text(T("Rester en LIGHT-ECO")).tag("LIGHT_ECO")
                Text(T("Arrêt complet")).tag("SHUTDOWN")
                Text(T("Mise en veille")).tag("SLEEP")
            }
            .pickerStyle(.menu)
            ActionButton(title: T("Enregistrer l'horaire"), icon: "checkmark.circle.fill", tone: .cyan) {
                Task {
                    await api.saveNightSchedule(enabled: scheduleEnabled,
                                                start: NightView.timeString(startTime),
                                                end: NightView.timeString(endTime),
                                                restore: restoreMode)
                    syncNight()
                }
            }
        } header: {
            Text(T("Horaire quotidien"))
        } footer: {
            Text(T("Le mode nuit suit cet horaire automatiquement. Les scènes restent des raccourcis manuels, sans horaire."))
        }
    }

    // MARK: - Display

    private var displaySection: some View {
        Section {
            HStack(spacing: 8) {
                ActionButton(title: T("Éteindre"), icon: "moon.fill", tone: .red, compact: true) {
                    Task { await api.setScreen(on: false) }
                }
                ActionButton(title: T("Réveiller"), icon: "sun.max.fill", tone: .green, compact: true) {
                    Task { await api.setScreen(on: true) }
                }
            }
            ToggleRow(title: T("Hard-lock écrans éteints"),
                      subtitle: T("Blackout persistant, ignore les réveils souris"),
                      badge: (api.peripherals.hardLockScreen ?? false) ? "LOCKED" : "OFF",
                      badgeTone: (api.peripherals.hardLockScreen ?? false) ? .red : .neutral,
                      isOn: Binding(
                        get: { api.peripherals.hardLockScreen ?? false },
                        set: { value in Task { await api.setHardLock(value) } }
                      ), danger: true)
            ToggleRow(title: T("Switch 60 Hz éco"),
                      subtitle: T("Réduit la charge du moteur d'affichage GPU"),
                      badge: (api.peripherals.refreshRate60hz ?? false) ? "60 HZ" : "NATIVE",
                      badgeTone: (api.peripherals.refreshRate60hz ?? false) ? .green : .neutral,
                      isOn: Binding(
                        get: { api.peripherals.refreshRate60hz ?? false },
                        set: { value in Task { await api.setRefreshRate60(value) } }
                      ))
            SliderRow(title: T("Luminosité DDC/CI"),
                      valueLabel: "\(Int(brightness)) %",
                      value: $brightness, range: 0...100, step: 1) { editing in
                if !editing { Task { await api.setBrightness(Int(brightness)) } }
            }
        } header: {
            Text(T("Écran & moniteur · DDC/CI"))
        } footer: {
            Text(T("La luminosité affichée au chargement est une valeur par défaut : la valeur actuelle du PC n'est pas relue."))
        }
    }

    // MARK: - Input

    private var inputSection: some View {
        Section(T("Clavier & souris")) {
            ToggleRow(title: T("Souris — gel safe (Mode A)"),
                      subtitle: T("Win32 BlockInput + blocage des réveils"),
                      isOn: Binding(get: { api.peripherals.mouseMode1Blocked ?? false },
                                    set: { value in Task { await api.setMouseBlock(value) } }),
                      danger: true)
            ToggleRow(title: T("Souris — coupure USB (Mode B)"),
                      subtitle: T("Désactivation PnP, capteur optique hors tension"),
                      badge: "0 W", badgeTone: .red,
                      isOn: Binding(get: { api.peripherals.mouseMode2Cut ?? false },
                                    set: { value in Task { await api.setMouseCutoff(value) } }),
                      danger: true)
            ToggleRow(title: T("Clavier — gel safe (Mode A)"),
                      subtitle: T("Gel d'entrée et désarmement des réveils"),
                      isOn: Binding(get: { api.peripherals.keyboardMode1Blocked ?? false },
                                    set: { value in Task { await api.setKeyboardBlock(value) } }),
                      danger: true)
            ToggleRow(title: T("Clavier — coupure USB (Mode B)"),
                      subtitle: T("Désactivation composite, coupe RGB et switches"),
                      badge: "0 W", badgeTone: .red,
                      isOn: Binding(get: { api.peripherals.keyboardMode2Cut ?? false },
                                    set: { value in Task { await api.setKeyboardCutoff(value) } }),
                      danger: true)
        }
    }

    // MARK: - Subsystems

    private var subsystemsSection: some View {
        Section {
            ToggleRow(title: "Webcam", subtitle: T("Désactivation PnP caméra pour confidentialité & énergie"),
                      badge: "0 W", badgeTone: .red,
                      isOn: Binding(get: { api.peripherals.webcamDisabled ?? false },
                                    set: { value in Task { await api.setWebcam(value) } }),
                      danger: true)
            ToggleRow(title: T("Radio Bluetooth"), subtitle: T("Désactivation PnP de l'adaptateur Bluetooth"),
                      badge: "0 W", badgeTone: .red,
                      isOn: Binding(get: { api.peripherals.bluetoothDisabled ?? false },
                                    set: { value in Task { await api.setBluetooth(value) } }),
                      danger: true)
            ToggleRow(title: T("Muet audio DAC / haut-parleurs"),
                      subtitle: T("Le codec Realtek entre en D3 cold sleep"),
                      isOn: Binding(get: { api.peripherals.audioMuted ?? false },
                                    set: { value in Task { await api.setAudioMute(value) } }),
                      danger: true)
            ToggleRow(title: T("Cartes réseau secondaires"),
                      subtitle: T("Désactive VMnet1, VMnet8 et Ethernet USB"),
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
            HStack(spacing: 10) {
                Text(T("Couleur RGB"))
                    .font(.body)
                Spacer(minLength: 4)
                ForEach(["00FF66", "00B4FF", "B000FF", "FF6B00", "FFFFFF"], id: \.self) { hex in
                    Button {
                        rgbHex = hex
                        Task { await api.setRgbColor(hex) }
                    } label: {
                        Circle()
                            .fill(Color(hex: UInt32(hex, radix: 16) ?? 0xFFFFFF))
                            .frame(width: 24, height: 24)
                            .overlay(
                                Circle().strokeBorder(rgbHex.uppercased() == hex
                                                      ? KixouTheme.text
                                                      : Color(.separator),
                                                      lineWidth: rgbHex.uppercased() == hex ? 2 : 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Couleur \(hex)")
                }
            }
            HStack(spacing: 8) {
                TextField(T("Couleur RGB (#RRGGBB)"), text: $rgbHex)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.trailing)
                    .onSubmit { Task { await api.setRgbColor(rgbHex) } }
                Button(T("Appliquer")) {
                    Task { await api.setRgbColor(rgbHex) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            ToggleRow(title: T("Bouton d'allumage"),
                      subtitle: T("Verrouille le bouton du boîtier"),
                      badge: (api.peripherals.powerButtonLocked ?? false) ? "LOCKED" : "ACTIVE",
                      badgeTone: (api.peripherals.powerButtonLocked ?? false) ? .orange : .green,
                      isOn: Binding(get: { api.peripherals.powerButtonLocked ?? false },
                                    set: { value in Task { await api.setPowerButtonLock(value) } }),
                      danger: true)
            Picker(T("Action du bouton power"), selection: $powerAction) {
                Text(T("Rien")).tag("nothing")
                Text(T("Veille")).tag("sleep")
                Text("Hiberner").tag("hibernate")
                Text(T("Arrêter")).tag("shutdown")
            }
            .pickerStyle(.menu)
            .onChange(of: powerAction) { _, value in
                Task { await api.setPowerButtonAction(value) }
            }
            ToggleRow(title: T("LED bouton & boîtier"),
                      subtitle: T("Coupe l'éclairage du bouton et de la carte mère"),
                      badge: (api.peripherals.chassisLedOff ?? false) ? "0 W OFF" : "ON",
                      badgeTone: (api.peripherals.chassisLedOff ?? false) ? .orange : .green,
                      isOn: Binding(get: { api.peripherals.chassisLedOff ?? false },
                                    set: { value in Task { await api.setChassisLed(value) } }),
                      danger: true)
        } header: {
            Text(T("Sous-systèmes"))
        } footer: {
            Text(T("L'action du bouton power et la couleur RGB affichées au chargement sont des valeurs par défaut : le PC ne renvoie pas encore ces réglages."))
        }
    }

    // MARK: - Media

    private var mediaSection: some View {
        Section {
            SliderRow(title: T("Volume master"),
                      valueLabel: "\(Int(volume)) %",
                      value: $volume, range: 0...100, step: 2) { editing in
                if !editing { Task { await api.setVolume(Int(volume)) } }
            }
            HStack(spacing: 8) {
                mediaButton("backward.fill", action: "prev", tone: .neutral, label: T("Piste précédente"))
                mediaButton("playpause.fill", action: "playpause", tone: .cyan, label: T("Lecture et pause"))
                mediaButton("forward.fill", action: "next", tone: .neutral, label: T("Piste suivante"))
                mediaButton("speaker.slash.fill", action: "mute", tone: .red, label: T("Muet"))
            }
        } header: {
            Text(T("Média & volume · Realtek"))
        } footer: {
            Text(T("Le volume affiché au chargement est une valeur par défaut : le volume actuel du PC n'est pas relu."))
        }
    }

    private func mediaButton(_ icon: String, action: String, tone: KixouTone, label: String) -> some View {
        Button {
            Task { await api.sendMediaKey(action) }
        } label: {
            Image(systemName: icon)
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.bordered)
        .tint(tone == .neutral ? KixouTheme.accent : tone.color)
        .accessibilityLabel(label)
    }

    // MARK: - Automation

    private var automationSection: some View {
        Section {
            ToggleRow(title: T("Moteur d'automatisation"),
                      subtitle: T("Les actions manuelles restent prioritaires 90 s"),
                      isOn: $automationEnabled)
            ToggleRow(title: T("Inactivité → LIGHT-ECO"),
                      subtitle: T("Bascule après %@ min sans clavier/souris", String(describing: Int(idleMinutes))),
                      isOn: $idleEnabled)
            SliderRow(title: T("Seuil d'inactivité"), valueLabel: T("%@ min", String(describing: Int(idleMinutes))),
                      value: $idleMinutes, range: 5...60, step: 5, tint: KixouTheme.orange)
            ToggleRow(title: T("Hotspot vide → écrans off"),
                      subtitle: T("ULTRA-ECO après %@ min sans client", String(describing: Int(emptyMinutes))),
                      isOn: $emptyEnabled)
            SliderRow(title: T("Seuil sans client"), valueLabel: T("%@ min", String(describing: Int(emptyMinutes))),
                      value: $emptyMinutes, range: 5...120, step: 5, tint: KixouTheme.orange)
            ToggleRow(title: T("Réveil au retour d'un client"),
                      subtitle: T("Rallume les écrans et restaure le profil"),
                      isOn: $returnWake)
            ActionButton(title: T("Enregistrer les règles"), icon: "checkmark.circle.fill", tone: .cyan) {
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
        } header: {
            Text(T("Règles automatiques"))
        } footer: {
            Text(automationEnabled ? T("Moteur actif.") : T("Moteur désactivé."))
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
