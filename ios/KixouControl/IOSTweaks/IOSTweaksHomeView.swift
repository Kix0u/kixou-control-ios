import SwiftUI
import UniformTypeIdentifiers

/// Routes unifiées du module Tweaks : les écrans Erosion / GestaltX et les
/// écrans WorkSlop partagent la même pile de navigation.
enum TweakRoute: Hashable {
    // Erosion / GestaltX
    case presets, changes, fields, backups, logs
    case poster, videos, launchImages, appAudio, dialer, config, files, intelligence
    // WorkSlop
    case apply, group(String), icons, airFlit, guide, about
    // GestaltMoon
    case hiddenPrefs, hiddenTool(String), badges, resolution, restrictions, callTones, xGlass
    case statusBar, homePresets, carPlay, cleaner, systemActions
}

/// Hub fusionné « Tweaks » en liste native : appareil et accès (pairing,
/// tunnel VPN, MobileGestalt), MobileGestalt, thèmes et système, WorkSlop
/// (appliquer, groupes de tweaks), conteneurs et aide.
struct IOSTweaksHomeView: View {
    @StateObject private var gestalt = GestaltTweaksStore()
    @StateObject private var locator = ContainerLocator()
    @StateObject private var poster = PosterBoardTweaksStore()
    @StateObject private var dialer = DialerThemeStore()
    @StateObject private var config = ConfigTweaksStore()
    @StateObject private var files = FileBrowserStore()
    @StateObject private var intelligence = AppleIntelligenceStore()
    @EnvironmentObject private var selection: SelectionStore
    @EnvironmentObject private var status: StatusStore
    @EnvironmentObject private var iconStage: IconStage
    @State private var showRespring = false
    @State private var importingPairing = false
    @State private var pairingNote: String?
    @State private var showTunnelInfo = false
    @State private var didAppear = false
    @ObservedObject private var tweakLog = TweakLogStore.shared

    private var hasStagedIcons: Bool {
        iconStage.entries.contains { !$0.bundleID.isEmpty }
    }

    private var stagedTweaks: [Feature] {
        FeatureCatalog.all.filter { selection.staged.contains($0.id) }
    }

    private var stagedCount: Int {
        // « custom-icons » est déjà une entrée de FeatureCatalog : ne pas la
        // compter deux fois quand le toggle est préparé et que des icônes le sont.
        selection.staged.count + (hasStagedIcons && !selection.staged.contains("custom-icons") ? 1 : 0)
    }

    private var canApply: Bool {
        status.unlocked && stagedCount > 0
    }

    var body: some View {
        List {
            deviceAccessSection
            mobileGestaltSection
            themingSection
            gestaltMoonSection
            applySection
            tweaksSection
            containersSection
            helpSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Tweaks")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ConnectionStatusButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    KixouHaptics.tap()
                    showRespring = true
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(T("Respring"))
            }
        }
        .navigationDestination(for: TweakRoute.self) { route in
            tweakDestination(route)
        }
        .fullScreenCover(isPresented: $showRespring) { NeoSpringView() }
        .kitAlert("Tweaks", message: $gestalt.message)
        .fileImporter(isPresented: $importingPairing,
                      allowedContentTypes: Self.pairingContentTypes) { result in
            switch result {
            case .success(let url):
                flashNote(importPairing(from: url))
            case .failure:
                flashNote(T("Import annulé."))
            }
        }
        .sheet(isPresented: $showTunnelInfo) {
            WorkSlopTunnelInfoView()
        }
        .onAppear {
            guard !didAppear else {
                status.pairingChanged()
                return
            }
            didAppear = true
            status.pairingChanged()
            status.refresh()
        }
        .onChange(of: pairingNote) { _, newValue in
            guard let current = newValue else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if pairingNote == current {
                    pairingNote = nil
                }
            }
        }
        .refreshable {
            status.refresh()
            await refreshStores()
        }
        .task {
            if !gestalt.hasDocument && KITRuntime.wqSupported() {
                await gestalt.connect(showErrorAlert: false)
            }
            // Config et Dialer passent par worse_query, qui marche dès iOS 26
            // (seul MobileGestalt demande iOS 27).
            if KITRuntime.isSupported() {
                await config.load()
                if !locator.phoneContainerPath.isEmpty {
                    await dialer.prepare(phoneContainerPath: locator.phoneContainerPath)
                }
            }
        }
    }

    // MARK: - Destinations

    /// Écran poussé pour une route Tweaks. Les objets d'environnement sont
    /// réappliqués par-dessus : une vue poussée par `navigationDestination` ne
    /// reçoit pas toujours ceux posés sur la `NavigationStack` englobante
    /// (crash `EnvironmentObject.error()` dans Préréglages, build 12).
    private func tweakDestination(_ route: TweakRoute) -> some View {
        tweakScreen(route)
            .environmentObject(gestalt)
            .environmentObject(locator)
            .environmentObject(poster)
            .environmentObject(dialer)
            .environmentObject(config)
            .environmentObject(files)
            .environmentObject(intelligence)
            .environmentObject(selection)
            .environmentObject(status)
            .environmentObject(iconStage)
    }

    @ViewBuilder
    private func tweakScreen(_ route: TweakRoute) -> some View {
        switch route {
        // Erosion / GestaltX
        case .presets: GestaltPresetsView()
        case .changes: GestaltChangesView()
        case .fields: GestaltFieldsView()
        case .backups: GestaltBackupsView()
        case .logs: GestaltLogsView()
        case .poster: PosterBoardTweaksView()
        case .videos: WallpaperVideosView()
        case .launchImages: LaunchArtworkView()
        case .appAudio: AppAudioLibraryView()
        case .dialer: DialerThemerView()
        case .config: ConfigTweaksView()
        case .files: FileBrowserTweaksView()
        case .intelligence: AppleIntelligenceView()
        // WorkSlop
        case .apply: WorkSlopApplyView()
        case .group(let id): WorkSlopTweaksView(group: WorkSlopCatalog.group(id))
        case .icons: WorkSlopIconsView()
        case .airFlit: WorkSlopAirFlitView()
        case .guide: WorkSlopSetupGuideView()
        case .about: WorkSlopAboutView()
        // GestaltMoon
        case .hiddenPrefs: HiddenPrefsHomeView()
        case .hiddenTool(let raw):
            if let tool = HiddenPrefsTool(rawValue: raw) {
                SpringBoardTweaksView(tool: tool)
            } else {
                EmptyStateRow(text: T("Outil inconnu."))
            }
        case .badges: BadgesView()
        case .resolution: ResolutionView()
        case .restrictions: ProfileTweaksView()
        case .callTones: CallTonesView()
        case .xGlass: XGlassView()
        case .statusBar: StatusBarView()
        case .homePresets: HomePresetView()
        case .carPlay: CarPlayWallpaperView()
        case .cleaner: CleanerView()
        case .systemActions: SystemActionsView()
        }
    }

    // MARK: - Appareil & accès

    private var deviceAccessSection: some View {
        Section {
            HStack(spacing: 8) {
                KixouStatusDot(active: status.pairingImported)
                Text(T("Fichier d'appairage"))
                Spacer(minLength: 8)
                Text(status.pairingImported ? T("Importé") : "Absent")
                    .foregroundStyle(KixouTheme.secondary)
            }
            HStack(spacing: 8) {
                KixouStatusDot(active: status.vpnDetected)
                Text("Tunnel VPN")
                Spacer(minLength: 8)
                Text(status.vpnDetected ? T("Détecté") : "Absent")
                    .foregroundStyle(KixouTheme.secondary)
            }
            MetricRow(label: T("Modèle"), value: KITRuntime.machine, monospaced: true)
            MetricRow(label: "iOS", value: KITRuntime.versionLabel, monospaced: true)

            if gestalt.needsRespring {
                KITNotice(text: T("Des changements attendent un respring ou un redémarrage pour apparaître."))
            }
            Text(KITRuntime.supportHint)
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)
            if !status.unlocked {
                Text(WorkSlopText.lockedGate)
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.orange)
            }
            if let pairingNote {
                Text(pairingNote)
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
            }

            Button {
                KixouHaptics.tap()
                importingPairing = true
            } label: {
                Label(status.pairingImported ? T("Réimporter le pairing") : T("Importer le pairing"),
                      systemImage: "key.fill")
            }
            if status.pairingImported {
                Button(role: .destructive) {
                    deletePairing()
                } label: {
                    Label(T("Supprimer le pairing"), systemImage: "trash")
                }
            }
            Button {
                showTunnelInfo = true
            } label: {
                Label("Tunnel VPN ?", systemImage: "info.circle")
            }
            Button {
                KixouHaptics.tap()
                refreshAll()
            } label: {
                Label(status.probing ? T("Vérification…") : T("Rafraîchir"),
                      systemImage: "arrow.clockwise")
            }
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text(T("Appareil & accès"))
                Spacer()
                TechBadge(text: status.unlocked ? T("PRÊT") : T("VERROUILLÉ"),
                          tone: status.unlocked ? .green : .orange)
            }
        } footer: {
            Text(T("Le pairing de cet onglet sert uniquement aux tweaks (fichier lockdown). Pour installer et signer des apps, le pairage est dans Control Center › Pairage."))
        }
    }

    private func refreshAll() {
        status.refresh()
        Task { await refreshStores() }
    }

    private func refreshStores() async {
        if gestalt.hasDocument && KITRuntime.wqSupported() {
            await gestalt.connect(showErrorAlert: true)
        }
        locator.quickLookup()
        if KITRuntime.isSupported() { await config.load() }
    }

    /// Fichiers d'appairage acceptés par l'import des tweaks : mêmes
    /// extensions que Control Center › Pairage et WorkSlop (`PairingStore`).
    private static let pairingContentTypes: [UTType] = {
        var types: [UTType] = [.propertyList, .xml]
        for ext in ["mobiledevicepairing", "mobiledevicepair"] {
            types.append(UTType(filenameExtension: ext) ?? .data)
        }
        return types
    }()

    // MARK: - MobileGestalt (Erosion / GestaltX)

    private var mobileGestaltSection: some View {
        Section {
            NavigationLink(value: TweakRoute.presets) {
                KixouLinkRow(title: T("Préréglages"),
                             subtitle: T("Affichage, appareil, iPad, Intelligence, avancé. Région, WAPI et cache."),
                             icon: "wand.and.stars",
                             tone: .cyan)
            }
            NavigationLink(value: TweakRoute.changes) {
                KixouLinkRow(title: "Modifications",
                             subtitle: T("Avant / après des champs et des options de cache avant d'appliquer."),
                             icon: "list.bullet.clipboard",
                             badge: gestalt.changeCount > 0 ? "\(gestalt.changeCount)" : nil,
                             tone: .orange)
            }
            NavigationLink(value: TweakRoute.fields) {
                KixouLinkRow(title: "MG Control",
                             subtitle: T("Éditeur de champs CacheExtra typés, ajout, renommage, suppression."),
                             icon: "square.and.pencil", tone: .purple)
            }
            NavigationLink(value: TweakRoute.backups) {
                KixouLinkRow(title: T("Sauvegardes"),
                             subtitle: T("Sauvegardes automatiques avant écriture, restauration, export."),
                             icon: "externaldrive.badge.timemachine",
                             badge: "\(gestalt.backups.count)", tone: .green)
            }
            NavigationLink(value: TweakRoute.logs) {
                KixouLinkRow(title: T("Journal MobileGestalt"),
                             subtitle: T("Lecture, différences, écritures vérifiées et journal worse_query."),
                             icon: "text.alignleft",
                             badge: "\(gestalt.logs.count)", tone: .neutral)
            }
        } header: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("MobileGestalt")
                Spacer()
                TechBadge(text: gestalt.hasDocument ? (gestalt.sourceIsDevice ? T("PRÊT") : "LOCAL") : T("NON CHARGÉ"),
                          tone: gestalt.hasDocument ? .green : .orange)
            }
        }
    }

    // MARK: - Thèmes & système (Erosion / GestaltX)

    private var themingSection: some View {
        Section(T("Thèmes & système")) {
            NavigationLink(value: TweakRoute.poster) {
                KixouLinkRow(title: "Wallpapers PosterBoard",
                             subtitle: T("Paquets .tendies, apply, reset et Clear Collections."),
                             icon: "photo.on.rectangle.angled",
                             badge: poster.packs.isEmpty ? nil : "\(poster.packs.count)",
                             tone: .purple)
            }
            NavigationLink(value: TweakRoute.videos) {
                KixouLinkRow(title: T("Wallpapers vidéo"),
                             subtitle: T("Transforme jusqu'à 5 vidéos courtes en wallpapers animés (VideoCAML)."),
                             icon: "video.badge.plus", tone: .purple)
            }
            NavigationLink(value: TweakRoute.launchImages) {
                KixouLinkRow(title: T("Images de lancement"),
                             subtitle: T("Remplace l'écran de lancement des apps (SplashBoard)."),
                             icon: "app.badge", tone: .cyan)
            }
            NavigationLink(value: TweakRoute.appAudio) {
                KixouLinkRow(title: T("Audio des apps"),
                             subtitle: T("Remplace les sons de notification des apps."),
                             icon: "speaker.wave.2", tone: .orange)
            }
            NavigationLink(value: TweakRoute.dialer) {
                KixouLinkRow(title: "Dialer Themer",
                             subtitle: T("Thèmes ZIP pour le clavier de l'app Téléphone."),
                             icon: "phone.dialpad",
                             badge: dialer.hasTheme ? T("%@ touches", String(describing: dialer.themedCount)) : nil,
                             tone: .green)
            }
            NavigationLink(value: TweakRoute.config) {
                KixouLinkRow(title: T("Écran verrouillé et supervision"),
                             subtitle: T("Footnote sous l'heure et profil de supervision (MDM)."),
                             icon: "text.below.photo", tone: .orange)
            }
            NavigationLink(value: TweakRoute.files) {
                KixouLinkRow(title: T("Fichiers système"),
                             subtitle: T("Groupes, conteneurs, plists et texte, import / export."),
                             icon: "folder.badge.gearshape", tone: .cyan)
            }
            NavigationLink(value: TweakRoute.intelligence) {
                KixouLinkRow(title: "Apple Intelligence",
                             subtitle: T("Localise les modèles UAF_FM sur l'iPhone et tente leur suppression manuelle."),
                             icon: "sparkles", tone: .purple)
            }
            Button {
                KixouHaptics.tap()
                showRespring = true
            } label: {
                KixouLinkRow(title: T("Respring"),
                             subtitle: T("Redémarrez SpringBoard (NeoSpring) pour voir les changements."),
                             icon: "arrow.clockwise", tone: .orange)
            }
        }
    }

    // MARK: - GestaltMoon

    private var gestaltMoonSection: some View {
        Section("GestaltMoon") {
            NavigationLink(value: TweakRoute.hiddenPrefs) {
                KixouLinkRow(title: T("Préférences cachées"),
                             subtitle: T("SpringBoard, appareil photo, expérimental, Liquid Glass, mises à jour logicielles."),
                             icon: "eye.slash", tone: .purple)
            }
            NavigationLink(value: TweakRoute.badges) {
                KixouLinkRow(title: "Pastilles d'app",
                             subtitle: T("Définit ou efface la pastille de chaque app (base FrontBoard)."),
                             icon: "app.badge.fill", tone: .red)
            }
            NavigationLink(value: TweakRoute.resolution) {
                KixouLinkRow(title: T("Résolution d'écran"),
                             subtitle: T("Préréglages Displays.json ou largeur × hauteur personnalisée."),
                             icon: "rectangle.and.arrow.up.right.and.arrow.down.left", tone: .cyan)
            }
            NavigationLink(value: TweakRoute.restrictions) {
                KixouLinkRow(title: T("Restrictions et supervision"),
                             subtitle: T("Interrupteurs allow* des profils de configuration (UserSettings, supervision)."),
                             icon: "lock.doc", tone: .orange)
            }
            NavigationLink(value: TweakRoute.callTones) {
                KixouLinkRow(title: T("Tonalités d'appel"),
                             subtitle: T("Silencie les tonalités d'enregistrement d'appel, sauvegarde, verrouille."),
                             icon: "phone.badge.waveform", tone: .green)
            }
            NavigationLink(value: TweakRoute.xGlass) {
                KixouLinkRow(title: T("Liquid Glass de X"),
                             subtitle: T("Active le redesign Liquid Glass de X (Twitter), sans injection."),
                             icon: "bird", tone: .cyan)
            }
            NavigationLink(value: TweakRoute.statusBar) {
                KixouLinkRow(title: GMText("Status Bar"),
                             subtitle: GMText("Carrier, battery and bars (dual-SIM)"),
                             icon: "cellularbars", tone: .green)
            }
            NavigationLink(value: TweakRoute.homePresets) {
                KixouLinkRow(title: GMText("Home Screen Presets"),
                             subtitle: T("Enregistre la disposition de l'écran d'accueil sous un nom et la restaure à tout moment."),
                             icon: "square.grid.2x2", tone: .cyan)
            }
            NavigationLink(value: TweakRoute.carPlay) {
                KixouLinkRow(title: GMText("CarPlay Wallpaper"),
                             subtitle: GMText("Replace the CarPlay wallpapers"),
                             icon: "car.fill", tone: .orange)
            }
            NavigationLink(value: TweakRoute.cleaner) {
                KixouLinkRow(title: GMText("Cleaner"),
                             subtitle: GMText("Free app caches and logs"),
                             icon: "internaldrive", tone: .green)
            }
            NavigationLink(value: TweakRoute.systemActions) {
                KixouLinkRow(title: GMText("System Actions"),
                             subtitle: GMText("Screen Time & watchOS compatibility"),
                             icon: "gearshape.2", tone: .orange)
            }
        }
    }

    // MARK: - WorkSlop · Appliquer

    private var applySection: some View {
        Section {
            if selection.staged.isEmpty && !hasStagedIcons {
                Text(T("Choisissez des tweaks dans les catégories ci-dessous. Rien n'est envoyé avant « Appliquer »."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
            } else {
                ForEach(stagedTweaks) { feature in
                    HStack(spacing: 8) {
                        Text(feature.title)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button {
                            selection.set(feature.id, false)
                            KixouHaptics.tap()
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(KixouTheme.secondary)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(T("Retirer %@", String(describing: feature.title)))
                    }
                }
                if hasStagedIcons {
                    Text(T("Icônes personnalisées : %@ — à gérer dans « Icônes personnalisées → Mes icônes ».", String(describing: iconStage.entries.count)))
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.secondary)
                }
                Button {
                    selection.clear()
                    KixouHaptics.warning()
                } label: {
                    Label(hasStagedIcons ? T("Désélectionner les tweaks") : T("Tout désélectionner"),
                          systemImage: "xmark.circle")
                }
            }
            NavigationLink(value: TweakRoute.apply) {
                Label(applyTitle, systemImage: "play.fill")
            }
            .disabled(!canApply)
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text(T("Appliquer"))
                Spacer()
                if stagedCount > 0 {
                    TechBadge(text: T("%@ préparé(s)", String(describing: stagedCount)), tone: .cyan)
                }
            }
        } footer: {
            Text(applyHint)
        }
    }

    private var applyTitle: String {
        if stagedCount == 0 { return T("Appliquer (prépare d'abord des tweaks)") }
        if !status.pairingImported { return T("Appliquer (importez le pairing d'abord)") }
        if !status.vpnDetected { return T("Appliquer (tunnel VPN absent)") }
        return T("Appliquer (%@)", String(describing: stagedCount))
    }

    private var applyHint: String {
        if !status.unlocked { return T("Importez le fichier d'appairage et démarrez le tunnel VPN pour déverrouiller l'application.") }
        if stagedCount == 0 { return T("Les tweaks préparés restent sur l'iPhone jusqu'à l'application.") }
        return T("Vérifiez les contrôles et la méthode dans Appliquer avant de lancer.")
    }

    // MARK: - WorkSlop · Tweaks iPhone

    private var tweaksSection: some View {
        Section("Tweaks iPhone") {
            ForEach(WorkSlopCatalog.groups) { group in
                NavigationLink(value: workSlopRoute(for: group)) {
                    KixouLinkRow(title: group.title,
                                 subtitle: group.blurb,
                                 icon: group.icon,
                                 badge: groupBadge(group),
                                 tone: .purple)
                }
            }
        }
    }

    private func workSlopRoute(for group: WorkSlopGroup) -> TweakRoute {
        switch group.id {
        case "custom-icons": return .icons
        case "airflit": return .airFlit
        default: return .group(group.id)
        }
    }

    private func groupBadge(_ group: WorkSlopGroup) -> String? {
        let count = WorkSlopCatalog.count(for: group, stagedIcons: iconStage.entries.count)
        return count > 0 ? "\(count)" : nil
    }

    // MARK: - Conteneurs (Erosion / GestaltX)

    private var containersSection: some View {
        Section {
            Text(T("Hashes des conteneurs de données PosterBoard et Téléphone. La recherche lit d'abord leurs attributs, puis énumère les inodes avec pathleak si nécessaire."))
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)
            TextField("Hash conteneur PosterBoard", text: $locator.pbHash)
                .font(.subheadline.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField(T("Hash conteneur Téléphone"), text: $locator.mpHash)
                .font(.subheadline.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Stepper(value: $locator.maxInode, in: 100_000...15_000_000, step: 500_000) {
                LabeledContent(T("Intensité pathleak")) {
                    Text("\(locator.maxInode)")
                        .monospacedDigit()
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
            Button {
                Task {
                    await locator.refresh()
                    if !locator.phoneContainerPath.isEmpty {
                        await dialer.prepare(phoneContainerPath: locator.phoneContainerPath)
                    }
                }
            } label: {
                Label(locator.isFetching ? T("Recherche…") : T("Rechercher les conteneurs"),
                      systemImage: "magnifyingglass")
            }
            .disabled(locator.isFetching)
            Button(role: .destructive) {
                locator.pbHash = ""
                locator.mpHash = ""
            } label: {
                Label(T("Effacer les hashes"), systemImage: "xmark")
            }
            if locator.isFetching {
                ProgressView()
            }
            if let note = locator.note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
            }
            if let last = tweakLog.lines.last {
                Text(last)
                    .font(.caption.monospaced())
                    .foregroundStyle(KixouTheme.secondary)
                    .lineLimit(2)
            }
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text("Conteneurs")
                Spacer()
                if locator.isFetching {
                    TechBadge(text: T("recherche…"), tone: .orange)
                }
            }
        }
    }

    // MARK: - Aide

    private var helpSection: some View {
        Section(T("Aide & sécurité")) {
            NavigationLink(value: TweakRoute.guide) {
                Label(T("Guide de configuration"), systemImage: "book")
            }
            NavigationLink(value: TweakRoute.about) {
                Label(T("À propos et risques"), systemImage: "info.circle")
            }
        }
    }

    // MARK: - Pairing WorkSlop

    private func deletePairing() {
        do {
            try FileManager.default.removeItem(at: PairingStore.fileURL)
            status.pairingChanged()
            KixouHaptics.warning()
            flashNote(T("Fichier d'appairage supprimé du conteneur de l'app."))
        } catch {
            flashNote(T("Impossible de supprimer le fichier d'appairage : %@", String(describing: error.localizedDescription)))
        }
    }

    private func flashNote(_ note: String) {
        pairingNote = note
    }

    private func importPairing(from url: URL) -> String {
        let allowedExtensions = ["mobiledevicepairing", "mobiledevicepair", "plist", "xml"]
        guard allowedExtensions.contains(url.pathExtension.lowercased()) else {
            KixouHaptics.error()
            return T("Seul un fichier d'appairage (.mobiledevicepairing, .mobiledevicepair, .plist ou .xml) est accepté — rien n'a été enregistré.")
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            KixouHaptics.error()
            return T("Le fichier n'a pas pu être lu — rien n'a été enregistré.")
        }
        guard let format = PairingStore.format(of: data) else {
            KixouHaptics.error()
            return WorkSlopText.pairingDiagnosis(data)
        }
        do {
            try PairingStore.save(data)
            status.pairingChanged()
            KixouHaptics.success()
            switch format {
            case .legacy:
                return T("Fichier d'appairage enregistré (format lockdown classique).")
            case .remotePairing:
                return T("Fichier d'appairage enregistré (format RemotePairing iOS 17+).")
            }
        } catch {
            KixouHaptics.error()
            return T("Impossible d'enregistrer le fichier d'appairage : %@", String(describing: error.localizedDescription))
        }
    }
}
