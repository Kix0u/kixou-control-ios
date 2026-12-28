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
                    EmptyStateRow(text: T("Aucun MobileGestalt chargé. Touchez « Lire l'appareil » ou « Importer » pour commencer."))
                    Button {
                        showRespring = true
                    } label: {
                        Label(T("Respring (NeoSpring)"), systemImage: "arrow.clockwise")
                    }
                }
            } else {
                Section {
                    Picker(T("Catégorie"), selection: $category) {
                        ForEach(CapabilityCategory.allCases, id: \.self) { value in
                            Text(value.title).tag(value)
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
        .navigationTitle(T("Préréglages"))
        .navigationBarTitleDisplayMode(.inline)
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
        .alert(T("Confirmer Internal Build"), isPresented: $pendingBuildConfirm) {
            Button(T("Annuler"), role: .cancel) {}
            Button(T("Activer"), role: .destructive) {
                gestalt.choices["storage"] = .enable
            }
        } message: {
            Text(T("Internal Build modifie l'indicateur de tout le système, pas seulement les informations de stockage. Certains services peuvent changer de comportement. Vous pourrez restaurer la valeur d'origine enregistrée."))
        }
        .alert(T("Annuler les modifications ?"), isPresented: $showClearConfirm) {
            Button(T("Non"), role: .cancel) {}
            Button(T("Annuler les modifications"), role: .destructive) { gestalt.clearStaged() }
        } message: {
            Text(T("Toutes les modifications en attente seront perdues. Le document revient à son état chargé."))
        }
        .task {
            if !gestalt.hasDocument { await gestalt.connect() }
        }
    }

    // MARK: - Document

    private var documentSection: some View {
        Section {
            KITInfoRow(label: T("Nom affiché"), value: gestalt.displayedName)
            KITInfoRow(label: "Source",
                       value: gestalt.sourceIsDevice
                        ? T("MobileGestalt de l'appareil")
                        : (gestalt.isLocalDocument ? (gestalt.snapshot?.name ?? T("fichier local")) : "—"))
            KITInfoRow(label: T("État"), value: gestalt.status)
            Button {
                Task { await gestalt.connect() }
            } label: {
                Label(T("Lire l'appareil"), systemImage: "arrow.down.circle")
            }
            .disabled(gestalt.isBusy)
            Button {
                showImporter = true
            } label: {
                Label(T("Importer un plist"), systemImage: "square.and.arrow.down")
            }
            Button {
                if let item = gestalt.exportDocument() { exportItem = item }
            } label: {
                Label(T("Exporter le plist"), systemImage: "square.and.arrow.up")
            }
            .disabled(!gestalt.hasDocument)
            if gestalt.isLocalDocument {
                KITNotice(text: T("Fichier local : les modifications restent dans l'app. « Écrire sur l'appareil » n'accepte qu'un plist de cet appareil avec la même disposition de cache."),
                          tone: .yellow, icon: "info.circle.fill")
                Button {
                    Task { await gestalt.restoreLocalToDevice() }
                } label: {
                    Label(T("Écrire sur l'appareil"), systemImage: "arrow.up.to.line")
                }
                .disabled(!gestalt.canRestoreLocalToDevice)
            }
            if gestalt.isBusy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(T("Traitement…"))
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
        if capability.id == "siriOnDevice" && option == .disable { return T("Restaurer l'original") }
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
                Picker(T("Choix"), selection: binding) {
                    ForEach(capability.availableChoices) { option in
                        Text(choiceTitle(capability, option)).tag(option)
                    }
                }
                .pickerStyle(.segmented)
            } else {
                Picker(T("Choix"), selection: binding) {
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
                    Label(T("Restaurer"), systemImage: "arrow.uturn.backward")
                }
            }
        } header: {
            HStack(spacing: 6) {
                Text(capability.title)
                if capability.caution {
                    Text(T("PRUDENCE"))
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
            Picker(T("Mise en page"), selection: $gestalt.subtype) {
                Text(T("Conserver")).tag(0)
                Text("iPhone 14 Pro · 2556").tag(2556)
                Text(T("iPhone 14 Pro Max · 2796")).tag(2796)
                Text("iPhone Air · 2736").tag(2736)
                Text("iPhone 16 Pro · 2622").tag(2622)
                Text(T("iPhone 16 Pro Max · 2868")).tag(2868)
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
                Text(T("Mise en page Dynamic Island"))
                Text(T("PRUDENCE"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(KixouTheme.red)
            }
        } footer: {
            Text(T("Changer la mise en page active aussi la capacité Dynamic Island. La valeur est écrite dans ArtworkDeviceSubType."))
        }
        .disabled(gestalt.artworkEditingError != nil)
    }

    // MARK: - Device name

    private var deviceNameSection: some View {
        Section(T("Nom de l'appareil")) {
            ToggleRow(title: T("Changer le nom du modèle"),
                      subtitle: T("Modifie le nom affiché dans les réglages et les informations de l'appareil."),
                      isOn: $gestalt.changesName)
            if gestalt.changesName {
                TextField(T("Nom du modèle"), text: $gestalt.modelName)
            }
        }
    }

    // MARK: - Region / model

    private var regionSection: some View {
        Section {
            Picker(T("Région"), selection: $gestalt.regionID) {
                ForEach(RegionPreset.all.map {
                    NamedOption(id: $0.id, title: $0.id == "keep" ? T("Conserver") : "\($0.title) — \($0.code) (\($0.info))")
                }) { option in
                    Text(option.title).tag(option.id)
                }
            }
            Picker(T("Région de vente"), selection: $gestalt.regionCodeID) {
                ForEach(RegionPreset.all.map {
                    NamedOption(id: $0.id, title: $0.id == "keep" ? T("Conserver") : "\($0.title) — \($0.info)")
                }) { option in
                    Text(option.title).tag(option.id)
                }
            }
            Picker(T("Numéro de modèle"), selection: $gestalt.modelID) {
                ForEach(ModelPreset.all.map { NamedOption(id: $0.id, title: $0.title) }) { option in
                    Text(option.title).tag(option.id)
                }
            }
            if gestalt.canRestore(ModelPreset.restoration) {
                Button {
                    Task { await gestalt.restoreCapability(ModelPreset.restoration) }
                } label: {
                    Label(T("Restaurer le numéro de modèle"), systemImage: "arrow.uturn.backward")
                }
            }
        } header: {
            Text(T("Région et numéro de modèle"))
        } footer: {
            Text(T("La région modifie regionCode, regionInfo et l'ancien champ région. Le numéro de modèle modifie ModelNumber."))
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
            Picker(T("Options de cache"),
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
                    Label(T("Restaurer les options d'origine"), systemImage: "arrow.uturn.backward")
                }
            }
        } header: {
            Text(T("Réseau et cache"))
        } footer: {
            Text(T("Green-tea, not-green-tea et WAPI sont stockés dans CacheData, à des décalages propres à la disposition du cache de l'appareil. Les autres octets du cache ne sont pas modifiés."))
        }
    }

    // MARK: - Apply

    private var applySection: some View {
        Section {
            if gestalt.changeCount == 0 {
                Text(T("Aucune modification en attente. Choisissez un préréglage, une région ou éditez un champ dans MG Control."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(T("Une sauvegarde complète est créée avant l'écriture. Le plist est relu et comparé après écriture ; en cas d'échec, l'ancien fichier est restauré."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    KixouHaptics.tap()
                    Task { await gestalt.apply() }
                } label: {
                    Label(gestalt.sourceIsDevice ? T("Appliquer sur l'appareil") : T("Enregistrer le fichier local"),
                          systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(KixouTheme.green)
                .disabled(gestalt.isBusy)
                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Label(T("Annuler les modifications"), systemImage: "arrow.uturn.backward")
                }
            }
            if gestalt.needsRespring {
                KITNotice(text: T("Un respring ou un redémarrage est nécessaire pour voir les changements."), tone: .orange)
            }
            Button {
                showRespring = true
            } label: {
                Label(gestalt.needsRespring ? T("Respring maintenant") : T("Respring (NeoSpring)"), systemImage: "arrow.clockwise")
            }
        } header: {
            Text(gestalt.changeCount > 0 ? T("Appliquer (%@ modif.)", String(describing: gestalt.changeCount)) : T("Appliquer"))
        }
    }
}
