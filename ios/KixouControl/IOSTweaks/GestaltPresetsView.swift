import SwiftUI
import UniformTypeIdentifiers

private struct NamedOption: Identifiable {
    let id: String
    let title: String
}

struct GestaltPresetsView: View {
    @EnvironmentObject private var gestalt: GestaltTweaksStore
    @State private var category: CapabilityCategory = .display
    @State private var showImporter = false
    @State private var exportItem: KITExport?
    @State private var showRespring = false
    @State private var pendingBuildConfirm = false
    @State private var showClearConfirm = false

    var body: some View {
        List {
            documentSection
            if !gestalt.hasDocument {
                Section {
                    EmptyStateRow(text: "Aucun MobileGestalt chargé. Touche « Lire l'appareil » ou « Importer » pour commencer.")
                }
            } else {
                Section {
                    Picker("Catégorie", selection: $category) {
                        ForEach(CapabilityCategory.allCases, id: \.self) { value in
                            Text(value.rawValue).tag(value)
                        }
                    }
                }
                ForEach(Capability.all.filter { $0.category == category }) { capability in
                    capabilitySection(capability)
                }
                if category == .display { dynamicIslandLayoutSection }
                if category == .device { deviceNameSection }
                regionSection
                cacheSection
                applySection
            }
        }
        .navigationTitle("Préréglages")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        Task { await gestalt.connect() }
                    } label: { Label("Lire l'appareil", systemImage: "arrow.down.circle") }
                    Button {
                        showImporter = true
                    } label: { Label("Importer un plist", systemImage: "square.and.arrow.down") }
                    Button {
                        if let item = gestalt.exportDocument() { exportItem = item }
                    } label: { Label("Exporter le plist", systemImage: "square.and.arrow.up") }
                        .disabled(!gestalt.hasDocument)
                    if gestalt.changeCount > 0 {
                        Button {
                            showClearConfirm = true
                        } label: { Label("Annuler les modifications", systemImage: "arrow.uturn.backward") }
                    }
                    Divider()
                    Button {
                        showRespring = true
                    } label: { Label("Respring (NeoSpring)", systemImage: "arrow.clockwise") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result {
                Task { await gestalt.openLocal(url) }
            }
        }
        .sheet(item: $exportItem) { item in
            ShareSheet(items: [item.url])
                .presentationDetents([.medium, .large])
        }
        .fullScreenCover(isPresented: $showRespring) { NeoSpringView() }
        .kitAlert("MobileGestalt", message: $gestalt.message)
        .alert("Confirmer Internal Build", isPresented: $pendingBuildConfirm) {
            Button("Annuler", role: .cancel) {}
            Button("Activer", role: .destructive) {
                gestalt.choices["storage"] = .enable
            }
        } message: {
            Text("Internal Build modifie l'indicateur de tout le système, pas seulement les informations de stockage. Certains services peuvent changer de comportement. Tu pourras restaurer la valeur d'origine enregistrée.")
        }
        .alert("Annuler les modifications ?", isPresented: $showClearConfirm) {
            Button("Non", role: .cancel) {}
            Button("Annuler les modifications", role: .destructive) { gestalt.clearStaged() }
        } message: {
            Text("Toutes les modifications en attente seront perdues. Le document revient à son état chargé.")
        }
        .task {
            if !gestalt.hasDocument { await gestalt.connect() }
        }
    }

    // MARK: - Document

    private var documentSection: some View {
        Section {
            KITInfoRow(label: "Nom affiché", value: gestalt.displayedName)
            KITInfoRow(label: "Source",
                       value: gestalt.sourceIsDevice
                        ? "MobileGestalt de l'appareil"
                        : (gestalt.isLocalDocument ? (gestalt.snapshot?.name ?? "fichier local") : "—"))
            KITInfoRow(label: "État", value: gestalt.status)
            KITInfoRow(label: "Modifications en attente", value: "\(gestalt.changeCount)")
            Button {
                Task { await gestalt.connect() }
            } label: {
                Label("Lire l'appareil", systemImage: "arrow.down.circle")
            }
            .disabled(gestalt.isBusy)
            Button {
                showImporter = true
            } label: {
                Label("Importer un plist", systemImage: "square.and.arrow.down")
            }
            Button {
                if let item = gestalt.exportDocument() { exportItem = item }
            } label: {
                Label("Exporter le plist", systemImage: "square.and.arrow.up")
            }
            .disabled(!gestalt.hasDocument)
            if gestalt.isLocalDocument {
                KITNotice(text: "Fichier local : les modifications restent dans l'app. « Écrire sur l'appareil » n'accepte qu'un plist de cet appareil avec la même disposition de cache.",
                          tone: .yellow, icon: "info.circle.fill")
                Button {
                    Task { await gestalt.restoreLocalToDevice() }
                } label: {
                    Label("Écrire sur l'appareil", systemImage: "arrow.up.to.line")
                }
                .disabled(!gestalt.canRestoreLocalToDevice)
            }
            if gestalt.isBusy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Traitement…")
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
        } header: {
            Text("Document")
        }
    }

    // MARK: - Capabilities

    private func setChoice(_ value: PresetChoice, for capability: Capability) {
        if capability.requiresEnableConfirmation && value == .enable && gestalt.choices[capability.id] != .enable {
            pendingBuildConfirm = true
            return
        }
        gestalt.choices[capability.id] = value
        if capability.id == "dynamicIsland" && value != .keep { gestalt.subtype = 0 }
    }

    private func choiceTitle(_ capability: Capability, _ option: PresetChoice) -> String {
        if capability.id == "siriOnDevice" && option == .disable { return "Restaurer l'original" }
        return option.title
    }

    @ViewBuilder
    private func capabilitySection(_ capability: Capability) -> some View {
        let binding = Binding<PresetChoice>(
            get: { gestalt.choices[capability.id] ?? .keep },
            set: { setChoice($0, for: capability) }
        )
        Section {
            Text(capability.detail)
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if capability.availableChoices.count <= 3 {
                Picker("Choix", selection: binding) {
                    ForEach(capability.availableChoices) { option in
                        Text(choiceTitle(capability, option)).tag(option)
                    }
                }
                .pickerStyle(.segmented)
            } else {
                Picker("Choix", selection: binding) {
                    ForEach(capability.availableChoices) { option in
                        Text(choiceTitle(capability, option)).tag(option)
                    }
                }
                .pickerStyle(.menu)
            }
            if gestalt.canRestore(capability) {
                Button {
                    Task { await gestalt.restoreCapability(capability) }
                } label: {
                    Label("Restaurer", systemImage: "arrow.uturn.backward")
                }
            }
        } header: {
            HStack(spacing: 6) {
                Text(capability.title)
                if capability.caution {
                    Text("PRUDENCE")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(KixouTheme.red)
                }
            }
        } footer: {
            Text(capability.effectHint)
        }
    }

    // MARK: - Dynamic Island layout

    private var dynamicIslandLayoutSection: some View {
        Section {
            Picker("Mise en page", selection: $gestalt.subtype) {
                Text("Conserver").tag(0)
                Text("iPhone 14 Pro · 2556").tag(2556)
                Text("iPhone 14 Pro Max · 2796").tag(2796)
                Text("iPhone Air · 2736").tag(2736)
                Text("iPhone 16 Pro · 2622").tag(2622)
                Text("iPhone 16 Pro Max · 2868").tag(2868)
            }
            .pickerStyle(.menu)
            .onChange(of: gestalt.subtype) { _, value in
                if value != 0 { gestalt.choices["dynamicIsland"] = .keep }
            }
            if let error = gestalt.artworkEditingError {
                KITNotice(text: error.localizedDescription, tone: .red)
            }
        } header: {
            HStack(spacing: 6) {
                Text("Mise en page Dynamic Island")
                Text("PRUDENCE")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(KixouTheme.red)
            }
        } footer: {
            Text("Changer la mise en page active aussi la capacité Dynamic Island. La valeur est écrite dans ArtworkDeviceSubType.")
        }
        .disabled(gestalt.artworkEditingError != nil)
    }

    // MARK: - Device name

    private var deviceNameSection: some View {
        Section("Nom de l'appareil") {
            ToggleRow(title: "Changer le nom du modèle",
                      subtitle: "Modifie le nom affiché dans les réglages et les informations de l'appareil.",
                      isOn: $gestalt.changesName)
            if gestalt.changesName {
                TextField("Nom du modèle", text: $gestalt.modelName)
            }
        }
    }

    // MARK: - Region / model

    private var regionSection: some View {
        Section {
            Picker("Région", selection: $gestalt.regionID) {
                ForEach(RegionPreset.all.map {
                    NamedOption(id: $0.id, title: $0.id == "keep" ? "Conserver" : "\($0.title) — \($0.code) (\($0.info))")
                }) { option in
                    Text(option.title).tag(option.id)
                }
            }
            Picker("Région de vente", selection: $gestalt.regionCodeID) {
                ForEach(RegionPreset.all.map {
                    NamedOption(id: $0.id, title: $0.id == "keep" ? "Conserver" : "\($0.title) — \($0.info)")
                }) { option in
                    Text(option.title).tag(option.id)
                }
            }
            Picker("Numéro de modèle", selection: $gestalt.modelID) {
                ForEach(ModelPreset.all.map { NamedOption(id: $0.id, title: $0.title) }) { option in
                    Text(option.title).tag(option.id)
                }
            }
            if gestalt.canRestore(ModelPreset.restoration) {
                Button {
                    Task { await gestalt.restoreCapability(ModelPreset.restoration) }
                } label: {
                    Label("Restaurer le numéro de modèle", systemImage: "arrow.uturn.backward")
                }
            }
        } header: {
            Text("Région et numéro de modèle")
        } footer: {
            Text("La région modifie regionCode, regionInfo et l'ancien champ région. Le numéro de modèle modifie ModelNumber.")
        }
    }

    // MARK: - Cache options / WAPI

    private var cacheSection: some View {
        Section {
            Picker("WAPI", selection: Binding(get: { gestalt.wapiChoice }, set: { gestalt.stageWAPI($0) })) {
                ForEach(WAPIChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            Picker("Options de cache",
                   selection: Binding(get: { gestalt.cacheOptionChoice }, set: { gestalt.stageCacheOption($0) })) {
                ForEach(CacheOptionChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            if gestalt.canRestoreCacheOption {
                Button {
                    Task { await gestalt.restoreCacheOption() }
                } label: {
                    Label("Restaurer les options d'origine", systemImage: "arrow.uturn.backward")
                }
            }
        } header: {
            Text("Réseau et cache")
        } footer: {
            Text("Green-tea, not-green-tea et WAPI sont stockés dans CacheData, à des décalages propres à la disposition du cache de l'appareil. Les autres octets du cache ne sont pas modifiés.")
        }
    }

    // MARK: - Apply

    private var applySection: some View {
        Section {
            if gestalt.changeCount == 0 {
                Text("Aucune modification en attente. Choisis un préréglage, une région ou édite un champ dans MG Control.")
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Une sauvegarde complète est créée avant l'écriture. Le plist est relu et comparé après écriture ; en cas d'échec, l'ancien fichier est restauré.")
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    KixouHaptics.tap()
                    Task { await gestalt.apply() }
                } label: {
                    Label(gestalt.sourceIsDevice ? "Appliquer sur l'appareil" : "Enregistrer le fichier local",
                          systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(KixouTheme.green)
                .disabled(gestalt.isBusy)
                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Label("Annuler les modifications", systemImage: "arrow.uturn.backward")
                }
            }
            if gestalt.needsRespring {
                KITNotice(text: "Un respring ou un redémarrage est nécessaire pour voir les changements.", tone: .orange)
                Button {
                    showRespring = true
                } label: {
                    Label("Respring maintenant", systemImage: "arrow.clockwise")
                }
            }
        } header: {
            Text(gestalt.changeCount > 0 ? "Appliquer (\(gestalt.changeCount) modif.)" : "Appliquer")
        }
    }
}
