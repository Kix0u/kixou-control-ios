import SwiftUI

/// One-tap macros. The chip row lives on the home screen; this file holds the
/// shared chip and the editor used to create or tweak a scene.
struct SceneChip: View {
    @EnvironmentObject var api: KixouAPI
    let scene: KixouScene
    var onEdit: (KixouScene) -> Void
    var onDelete: (KixouScene) -> Void

    var body: some View {
        Button {
            KixouHaptics.tap()
            Task { await api.applyScene(scene) }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: scene.symbol)
                        .font(.title3)
                        .foregroundStyle(scene.tone.color)
                    Spacer(minLength: 0)
                    if scene.builtin == true {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
                Text(scene.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(1)
                Text(scene.actions.summary)
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: 138, alignment: .leading)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(KixouPressStyle())
        .contextMenu {
            Button {
                onEdit(scene)
            } label: {
                Label(T("Modifier"), systemImage: "slider.horizontal.3")
            }
            Button {
                Task { await api.duplicateScene(scene) }
            } label: {
                Label("Dupliquer", systemImage: "plus.square.on.square")
            }
            if let index = api.scenes.firstIndex(of: scene) {
                Button {
                    move(from: index, by: -1)
                } label: {
                    Label(T("Déplacer à gauche"), systemImage: "arrow.left")
                }
                .disabled(index == 0)
                Button {
                    move(from: index, by: 1)
                } label: {
                    Label(T("Déplacer à droite"), systemImage: "arrow.right")
                }
                .disabled(index >= api.scenes.count - 1)
            }
            if scene.builtin != true {
                Button(role: .destructive) {
                    onDelete(scene)
                } label: {
                    Label(T("Supprimer"), systemImage: "trash")
                }
            }
        }
    }

    private func move(from index: Int, by offset: Int) {
        let target = index + offset
        guard api.scenes.indices.contains(index), api.scenes.indices.contains(target) else { return }
        var ordered = api.scenes
        ordered.swapAt(index, target)
        Task { await api.reorderScenes(ordered) }
    }
}

struct SceneEditorView: View {
    @EnvironmentObject var api: KixouAPI
    @Environment(\.dismiss) private var dismiss

    let existing: KixouScene?
    var prefill = false

    @State private var name = ""
    @State private var icon = "sparkles"
    @State private var color = "cyan"
    @State private var actions = SceneActions()
    @State private var didLoad = false
    @State private var saving = false

    private let icons = [
        "sparkles", "gamecontroller.fill", "brain.head.profile", "moon.stars.fill",
        "leaf.fill", "display", "speaker.wave.2.fill", "wifi", "bolt.fill",
        "person.fill", "film.fill", "music.note", "terminal.fill", "shield.fill"
    ]
    private let colors = ["cyan", "green", "orange", "purple", "red", "yellow", "blue"]

    private var tone: KixouTone {
        switch color {
        case "green": return .green
        case "orange": return .orange
        case "purple": return .purple
        case "red": return .red
        case "yellow": return .yellow
        default: return .cyan
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(T("Identité")) {
                    TextField(T("Nom de la scène"), text: $name)
                        .textInputAutocapitalization(.words)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(T("Icône"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 8) {
                            ForEach(icons, id: \.self) { symbol in
                                Button {
                                    icon = symbol
                                } label: {
                                    Image(systemName: symbol)
                                        .font(.body)
                                        .frame(width: 34, height: 34)
                                        .foregroundStyle(icon == symbol ? Color.white : KixouTheme.secondary)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(icon == symbol ? tone.color : Color(.tertiarySystemFill))
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(symbol)
                                .accessibilityAddTraits(icon == symbol ? .isSelected : AccessibilityTraits())
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(T("Couleur"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            ForEach(colors, id: \.self) { key in
                                Button {
                                    color = key
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(sceneTone(key).color)
                                            .frame(width: 26, height: 26)
                                        if color == key {
                                            Image(systemName: "checkmark")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(key)
                                .accessibilityAddTraits(color == key ? .isSelected : AccessibilityTraits())
                            }
                        }
                    }
                }

                Section(T("Profil")) {
                    Picker(T("Profil de puissance"), selection: $actions.profile) {
                        Text(T("Ne pas toucher")).tag(String?.none)
                        Text(T("SUPRÊME")).tag(String?.some("SUPREME_ECO"))
                        Text("ULTRA-ECO").tag(String?.some("ULTRA_ECO"))
                        Text("LIGHT-ECO").tag(String?.some("LIGHT_ECO"))
                        Text("STOCK").tag(String?.some("STOCK_GAMING"))
                    }
                }

                Section {
                    triState(T("Mode nuit"), value: $actions.nightMode)
                } header: {
                    Text(T("Action mode nuit"))
                } footer: {
                    Text(T("S'applique au lancement de la scène. Pour régler le mode nuit ou son horaire quotidien : Outils PC › Mode nuit."))
                }

                Section(T("Écran et son")) {
                    triState(T("Écran allumé"), value: $actions.screenOn)
                    if actions.brightness != nil {
                        SliderRow(title: T("Luminosité"),
                                  valueLabel: "\(actions.brightness ?? 0) %",
                                  value: Binding(
                                    get: { Double(actions.brightness ?? 50) },
                                    set: { actions.brightness = Int($0) }
                                  ),
                                  range: 0...100, step: 5)
                    } else {
                        addButton(T("Définir la luminosité")) { actions.brightness = 60 }
                    }
                    if actions.volume != nil {
                        SliderRow(title: T("Volume"),
                                  valueLabel: "\(actions.volume ?? 0) %",
                                  value: Binding(
                                    get: { Double(actions.volume ?? 50) },
                                    set: { actions.volume = Int($0) }
                                  ),
                                  range: 0...100, step: 5)
                    } else {
                        addButton(T("Définir le volume")) { actions.volume = 50 }
                    }
                    triState(T("Couper le son"), value: $actions.audioMute)
                }

                Section(T("Périphériques")) {
                    triState(T("RGB éteint"), value: $actions.rgbBlackout)
                    triState(T("LED châssis éteinte"), value: $actions.chassisLedOff)
                    triState(T("Bouton power verrouillé"), value: $actions.powerButtonLock)
                    triState(T("Bluetooth coupé"), value: $actions.bluetoothOff)
                    triState(T("Webcam coupée"), value: $actions.webcamOff)
                }

                Section(T("Réseau (QoS)")) {
                    Picker(T("Plafond de débit"), selection: $actions.qosCap) {
                        Text(T("Ne pas toucher")).tag(String?.none)
                        Text(T("Sans plafond")).tag(String?.some("uncapped"))
                        Text("10 Mbps").tag(String?.some("10mbps"))
                        Text("5 Mbps").tag(String?.some("5mbps"))
                        Text("1 Mbps").tag(String?.some("1mbps"))
                        Text("100 kbps").tag(String?.some("100kbps"))
                    }
                    triState(T("Priorité QoS"), value: $actions.qosVip)
                    triState(T("Suspendre les MAJ Windows"), value: $actions.pauseUpdates)
                }
            }
            .tint(KixouTheme.accent)
            .navigationTitle(existing == nil ? T("Nouvelle scène") : T("Modifier la scène"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(T("Annuler")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "…" : T("Enregistrer")) { save() }
                        .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .task {
                guard !didLoad else { return }
                didLoad = true
                if let existing {
                    name = existing.name
                    icon = existing.symbol
                    color = existing.color ?? "cyan"
                    actions = existing.actions
                } else if prefill, let current = await api.fetchCurrentSceneActions() {
                    actions = current
                }
            }
        }
    }

    private func save() {
        saving = true
        Task {
            let ok = await api.saveScene(
                id: existing?.id,
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                icon: icon,
                color: color,
                actions: actions
            )
            saving = false
            if ok { dismiss() }
        }
    }

    private func addButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: "plus.circle")
        }
    }

    private func triState(_ title: String, value: Binding<Bool?>) -> some View {
        HStack {
            Text(title)
                .font(.body)
            Spacer()
            Picker(title, selection: value) {
                Text(T("Ignorer")).tag(Bool?.none)
                Text(T("Oui")).tag(Bool?.some(true))
                Text(T("Non")).tag(Bool?.some(false))
            }
            .pickerStyle(.segmented)
            .frame(width: 190)
            .labelsHidden()
        }
    }

    private func sceneTone(_ key: String) -> KixouTone {
        switch key {
        case "green": return .green
        case "orange": return .orange
        case "purple": return .purple
        case "red": return .red
        case "yellow": return .yellow
        default: return .cyan
        }
    }
}
