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
        .navigationTitle("Mode Nuit")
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
            ActionButton(title: nightActive ? "Quitter le mode nuit" : "Activer le mode nuit",
                         icon: nightActive ? "sun.max.fill" : "moon.stars.fill",
                         tone: nightActive ? .neutral : .cyan,
                         filled: !nightActive) {
                Task { await api.toggleNightMode(!nightActive) }
            }
            checklistItem("Écrans coupés (hard-lock)")
            checklistItem("Ryzen verrouillé 1.8 GHz · 22 threads C6")
            checklistItem("RTX 4060 Ti P8 · 210/405 MHz · 0 RPM")
            checklistItem("RGB & LEDs éteintes (#000000)")
            checklistItem("Codec audio Realtek muet (D3 sleep)")
            checklistItem("Clavier & souris gelés")
            checklistItem("Hotspot Wi-Fi 6 & serveur actifs")
        } header: {
            Text("Mode nuit silencieux")
        } footer: {
            Text(nightActive ? "Le mode nuit est actif." : "Prêt à activer.")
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
            ToggleRow(title: "Automatisation quotidienne",
                      subtitle: "Active et libère le mode silencieux selon l'horaire",
                      isOn: $scheduleEnabled)
            DatePicker("Début", selection: $startTime, displayedComponents: .hourAndMinute)
            DatePicker("Fin", selection: $endTime, displayedComponents: .hourAndMinute)
            Picker("Action au réveil", selection: $restoreMode) {
                Text("Restaurer 100 % stock").tag("STOCK_RESTORE")
                Text("Rester en LIGHT-ECO").tag("LIGHT_ECO")
                Text("Arrêt complet").tag("SHUTDOWN")
                Text("Mise en veille").tag("SLEEP")
            }
            .pickerStyle(.menu)
            ActionButton(title: "Enregistrer l'horaire", icon: "checkmark.circle.fill", tone: .cyan) {
                Task {
                    await api.saveNightSchedule(enabled: scheduleEnabled,
                                                start: NightView.timeString(startTime),
                                                end: NightView.timeString(endTime),
                                                restore: restoreMode)
                    syncNight()
                }
            }
        } header: {
            Text("Horaire quotidien")
        } footer: {
            Text("Le mode nuit suit cet horaire automatiquement. Les scènes restent des raccourcis manuels, sans horaire.")
        }
    }

    // MARK: - Display

    private var displaySection: some View {
        Section {
            HStack(spacing: 8) {
                ActionButton(title: "Éteindre", icon: "moon.fill", tone: .red, compact: true) {
                    Task { await api.setScreen(on: false) }
                }
                ActionButton(title: "Réveiller", icon: "sun.max.fill", tone: .green, compact: true) {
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
                      value: $brightness, range: 0...100, step: 1) { editing in
                if !editing { Task { await api.setBrightness(Int(brightness)) } }
            }
        } header: {
            Text("Écran & moniteur · DDC/CI")
        } footer: {
            Text("La luminosité affichée au chargement est une valeur par défaut : la valeur actuelle du PC n'est pas relue.")
        }
    }

    // MARK: - Input

    private var inputSection: some View {
        Section("Clavier & souris") {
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

    private var subsystemsSection: some View {
        Section {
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
            HStack(spacing: 10) {
                Text("Couleur RGB")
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
                TextField("Couleur RGB (#RRGGBB)", text: $rgbHex)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.trailing)
                    .onSubmit { Task { await api.setRgbColor(rgbHex) } }
                Button("Appliquer") {
                    Task { await api.setRgbColor(rgbHex) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            ToggleRow(title: "Bouton d'allumage",
                      subtitle: "Verrouille le bouton du boîtier",
                      badge: (api.peripherals.powerButtonLocked ?? false) ? "LOCKED" : "ACTIVE",
                      badgeTone: (api.peripherals.powerButtonLocked ?? false) ? .orange : .green,
                      isOn: Binding(get: { api.peripherals.powerButtonLocked ?? false },
                                    set: { value in Task { await api.setPowerButtonLock(value) } }),
                      danger: true)
            Picker("Action du bouton power", selection: $powerAction) {
                Text("Rien").tag("nothing")
                Text("Veille").tag("sleep")
                Text("Hiberner").tag("hibernate")
                Text("Arrêter").tag("shutdown")
            }
            .pickerStyle(.menu)
            .onChange(of: powerAction) { _, value in
                Task { await api.setPowerButtonAction(value) }
            }
            ToggleRow(title: "LED bouton & boîtier",
                      subtitle: "Coupe l'éclairage du bouton et de la carte mère",
                      badge: (api.peripherals.chassisLedOff ?? false) ? "0 W OFF" : "ON",
                      badgeTone: (api.peripherals.chassisLedOff ?? false) ? .orange : .green,
                      isOn: Binding(get: { api.peripherals.chassisLedOff ?? false },
                                    set: { value in Task { await api.setChassisLed(value) } }),
                      danger: true)
        } header: {
            Text("Sous-systèmes")
        } footer: {
            Text("L'action du bouton power et la couleur RGB affichées au chargement sont des valeurs par défaut : le PC ne renvoie pas encore ces réglages.")
        }
    }

    // MARK: - Media

    private var mediaSection: some View {
        Section {
            SliderRow(title: "Volume master",
                      valueLabel: "\(Int(volume)) %",
                      value: $volume, range: 0...100, step: 2) { editing in
                if !editing { Task { await api.setVolume(Int(volume)) } }
            }
            HStack(spacing: 8) {
                mediaButton("backward.fill", action: "prev", tone: .neutral, label: "Piste précédente")
                mediaButton("playpause.fill", action: "playpause", tone: .cyan, label: "Lecture et pause")
                mediaButton("forward.fill", action: "next", tone: .neutral, label: "Piste suivante")
                mediaButton("speaker.slash.fill", action: "mute", tone: .red, label: "Muet")
            }
        } header: {
            Text("Média & volume · Realtek")
        } footer: {
            Text("Le volume affiché au chargement est une valeur par défaut : le volume actuel du PC n'est pas relu.")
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
        } header: {
            Text("Règles automatiques")
        } footer: {
            Text(automationEnabled ? "Moteur actif." : "Moteur désactivé.")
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
