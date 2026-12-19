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
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                headerCard
                if !gestalt.hasDocument {
                    KixouCard {
                        EmptyStateRow(text: "Aucun MobileGestalt chargé.\nTouches « Lire l'appareil » ou « Importer » pour commencer.")
                    }
                } else {
                    KITCategoryChips(
                        options: CapabilityCategory.allCases.map { (title: $0.rawValue, tag: $0) },
                        selection: $category
                    )
                    ForEach(Capability.all.filter { $0.category == category }) { capability in
                        capabilityCard(capability)
                    }
                    if category == .display { dynamicIslandLayoutCard }
                    if category == .device { deviceNameCard }
                    regionCard
                    cacheCard
                    applyCard
                }
            }
            .padding(.horizontal, KixouSpace.page)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(KixouBackground())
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
                        .foregroundStyle(KixouTheme.accent)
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

    // MARK: - Header

    private var headerCard: some View {
        KixouCard(
            title: "Document",
            icon: "doc.badge.gearshape",
            badge: gestalt.sourceIsDevice ? "APPAREIL" : (gestalt.isLocalDocument ? "FICHIER LOCAL" : nil),
            badgeTone: gestalt.sourceIsDevice ? .green : .yellow
        ) {
            VStack(alignment: .leading, spacing: 10) {
                KITInfoRow(label: "Nom affiché", value: gestalt.displayedName)
                KITInfoRow(label: "Source",
                           value: gestalt.sourceIsDevice
                            ? "MobileGestalt de l'appareil"
                            : (gestalt.isLocalDocument ? (gestalt.snapshot?.name ?? "fichier local") : "—"))
                KITInfoRow(label: "État", value: gestalt.status)
                KITInfoRow(label: "Modifications en attente", value: "\(gestalt.changeCount)")
                HStack(spacing: 8) {
                    ActionButton(title: "Lire l'appareil", icon: "arrow.down.circle", tone: .cyan, compact: true) {
                        Task { await gestalt.connect() }
                    }
                    .disabled(gestalt.isBusy)
                    MiniButton(title: "Importer", icon: "square.and.arrow.down") { showImporter = true }
                    MiniButton(title: "Exporter", icon: "square.and.arrow.up") {
                        if let item = gestalt.exportDocument() { exportItem = item }
                    }
                    .disabled(!gestalt.hasDocument)
                }
                if gestalt.isLocalDocument {
                    KITNotice(text: "Fichier local : les modifications restent dans l'app. « Écrire sur l'appareil » n'accepte qu'un plist de cet appareil avec la même disposition de cache.",
                              tone: .yellow, icon: "info.circle.fill")
                    ActionButton(title: "Écrire sur l'appareil", icon: "arrow.up.to.line", tone: .orange, compact: true) {
                        Task { await gestalt.restoreLocalToDevice() }
                    }
                    .disabled(!gestalt.canRestoreLocalToDevice)
                }
                if gestalt.isBusy { ProgressView().tint(KixouTheme.accent) }
            }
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

    private func capabilityCard(_ capability: Capability) -> some View {
        let binding = Binding<PresetChoice>(
            get: { gestalt.choices[capability.id] ?? .keep },
            set: { setChoice($0, for: capability) }
        )
        return KixouCard(
            title: capability.title,
            icon: capability.category.symbol,
            badge: capability.caution ? "PRUDENCE" : nil,
            badgeTone: capability.caution ? .red : .neutral
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text(capability.detail)
                    .font(.system(size: 12.5))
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
                    .tint(KixouTheme.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(capability.effectHint)
                    .font(.system(size: 11))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if gestalt.canRestore(capability) {
                    HStack {
                        Spacer()
                        MiniButton(title: "Restaurer", icon: "arrow.uturn.backward", tone: .orange) {
                            Task { await gestalt.restoreCapability(capability) }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Dynamic Island layout

    private var dynamicIslandLayoutCard: some View {
        KixouCard(title: "Mise en page Dynamic Island", icon: "capsule", badge: "PRUDENCE", badgeTone: .red) {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Mise en page", selection: $gestalt.subtype) {
                    Text("Conserver").tag(0)
                    Text("iPhone 14 Pro · 2556").tag(2556)
                    Text("iPhone 14 Pro Max · 2796").tag(2796)
                    Text("iPhone Air · 2736").tag(2736)
                    Text("iPhone 16 Pro · 2622").tag(2622)
                    Text("iPhone 16 Pro Max · 2868").tag(2868)
                }
                .pickerStyle(.menu)
                .tint(KixouTheme.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onChange(of: gestalt.subtype) { _, value in
                    if value != 0 { gestalt.choices["dynamicIsland"] = .keep }
                }
                Text("Changer la mise en page active aussi la capacité Dynamic Island. La valeur est écrite dans ArtworkDeviceSubType.")
                    .font(.system(size: 11))
                    .foregroundStyle(KixouTheme.muted)
                if let error = gestalt.artworkEditingError {
                    KITNotice(text: error.localizedDescription, tone: .red)
                }
            }
        }
        .disabled(gestalt.artworkEditingError != nil)
    }

    // MARK: - Device name

    private var deviceNameCard: some View {
        KixouCard(title: "Nom de l'appareil", icon: "pencil.line") {
            VStack(alignment: .leading, spacing: 10) {
                ToggleRow(title: "Changer le nom du modèle",
                          subtitle: "Modifie le nom affiché dans les réglages et les informations de l'appareil.",
                          isOn: $gestalt.changesName)
                if gestalt.changesName {
                    KITTextField(placeholder: "Nom du modèle", text: $gestalt.modelName, monospaced: false)
                }
            }
        }
    }

    // MARK: - Region / model

    private func menuPicker(_ label: String, selection: Binding<String>, options: [NamedOption]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased())
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .tracking(1.2)
                .foregroundStyle(KixouTheme.muted)
            Picker(label, selection: selection) {
                ForEach(options) { option in
                    Text(option.title).tag(option.id)
                }
            }
            .pickerStyle(.menu)
            .tint(KixouTheme.accent)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var regionCard: some View {
        KixouCard(title: "Région et numéro de modèle", icon: "globe.europe.africa") {
            VStack(alignment: .leading, spacing: 12) {
                menuPicker("Région", selection: $gestalt.regionID, options: RegionPreset.all.map {
                    NamedOption(id: $0.id, title: $0.id == "keep" ? "Conserver" : "\($0.title) — \($0.code) (\($0.info))")
                })
                menuPicker("Région de vente", selection: $gestalt.regionCodeID, options: RegionPreset.all.map {
                    NamedOption(id: $0.id, title: $0.id == "keep" ? "Conserver" : "\($0.title) — \($0.info)")
                })
                menuPicker("Numéro de modèle", selection: $gestalt.modelID, options: ModelPreset.all.map {
                    NamedOption(id: $0.id, title: $0.title)
                })
                if gestalt.canRestore(ModelPreset.restoration) {
                    HStack {
                        Spacer()
                        MiniButton(title: "Restaurer le numéro de modèle", icon: "arrow.uturn.backward", tone: .orange) {
                            Task { await gestalt.restoreCapability(ModelPreset.restoration) }
                        }
                    }
                }
                Text("La région modifie regionCode, regionInfo et l'ancien champ région. Le numéro de modèle modifie ModelNumber.")
                    .font(.system(size: 11))
                    .foregroundStyle(KixouTheme.muted)
            }
        }
    }

    // MARK: - Cache options / WAPI

    private var cacheCard: some View {
        KixouCard(title: "Réseau et cache", icon: "antenna.radiowaves.left.and.right") {
            VStack(alignment: .leading, spacing: 12) {
                Text("WAPI")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(KixouTheme.muted)
                Picker("WAPI", selection: Binding(get: { gestalt.wapiChoice }, set: { gestalt.stageWAPI($0) })) {
                    ForEach(WAPIChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
                Text("Options FaceTime Audio / cache")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(KixouTheme.muted)
                Picker("Options de cache",
                       selection: Binding(get: { gestalt.cacheOptionChoice }, set: { gestalt.stageCacheOption($0) })) {
                    ForEach(CacheOptionChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
                if gestalt.canRestoreCacheOption {
                    HStack {
                        Spacer()
                        MiniButton(title: "Restaurer les options d'origine", icon: "arrow.uturn.backward", tone: .orange) {
                            Task { await gestalt.restoreCacheOption() }
                        }
                    }
                }
                Text("Green-tea, not-green-tea et WAPI sont stockés dans CacheData, à des décalages propres à la disposition du cache de l'appareil. Les autres octets du cache ne sont pas modifiés.")
                    .font(.system(size: 11))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Apply

    private var applyCard: some View {
        KixouCard(title: "Appliquer", icon: "checkmark.seal",
                  badge: gestalt.changeCount > 0 ? "\(gestalt.changeCount) MODIF." : nil,
                  badgeTone: .green) {
            VStack(alignment: .leading, spacing: 12) {
                if gestalt.changeCount == 0 {
                    Text("Aucune modification en attente. Choisis un préréglage, une région ou édite un champ dans MG Control.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(KixouTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Une sauvegarde complète est créée avant l'écriture. Le plist est relu et comparé après écriture ; en cas d'échec, l'ancien fichier est restauré.")
                        .font(.system(size: 12))
                        .foregroundStyle(KixouTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    ActionButton(
                        title: gestalt.sourceIsDevice ? "Appliquer sur l'appareil" : "Enregistrer le fichier local",
                        icon: "checkmark.circle.fill",
                        tone: .green
                    ) {
                        KixouHaptics.tap()
                        Task { await gestalt.apply() }
                    }
                    .disabled(gestalt.isBusy)
                    MiniButton(title: "Annuler les modifications", icon: "arrow.uturn.backward", tone: .orange) {
                        showClearConfirm = true
                    }
                }
                if gestalt.needsRespring {
                    KITNotice(text: "Un respring ou un redémarrage est nécessaire pour voir les changements.", tone: .orange)
                    ActionButton(title: "Respring maintenant", icon: "arrow.clockwise", tone: .cyan, compact: true) {
                        showRespring = true
                    }
                }
            }
        }
    }
}
