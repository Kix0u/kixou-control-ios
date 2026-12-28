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
                .accessibilityLabel("Respring")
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
                flashNote("Import annulé.")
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
                EmptyStateRow(text: "Outil inconnu.")
            }
        case .badges: BadgesView()
        case .resolution: ResolutionView()
        case .restrictions: ProfileTweaksView()
        case .callTones: CallTonesView()
        case .xGlass: XGlassView()
        }
    }

    // MARK: - Appareil & accès

    private var deviceAccessSection: some View {
        Section {
            HStack(spacing: 8) {
                KixouStatusDot(active: status.pairingImported)
                Text("Fichier d'appairage")
                Spacer(minLength: 8)
                Text(status.pairingImported ? "Importé" : "Absent")
                    .foregroundStyle(KixouTheme.secondary)
            }
            HStack(spacing: 8) {
                KixouStatusDot(active: status.vpnDetected)
                Text("Tunnel VPN")
                Spacer(minLength: 8)
                Text(status.vpnDetected ? "Détecté" : "Absent")
                    .foregroundStyle(KixouTheme.secondary)
            }
            MetricRow(label: "Modèle", value: KITRuntime.machine, monospaced: true)
            MetricRow(label: "iOS", value: KITRuntime.versionLabel, monospaced: true)

            if gestalt.needsRespring {
                KITNotice(text: "Des changements attendent un respring ou un redémarrage pour apparaître.")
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
                Label(status.pairingImported ? "Réimporter le pairing" : "Importer le pairing",
                      systemImage: "key.fill")
            }
            if status.pairingImported {
                Button(role: .destructive) {
                    deletePairing()
                } label: {
                    Label("Supprimer le pairing", systemImage: "trash")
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
                Label(status.probing ? "Vérification…" : "Rafraîchir",
                      systemImage: "arrow.clockwise")
            }
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text("Appareil & accès")
                Spacer()
                TechBadge(text: status.unlocked ? "PRÊT" : "VERROUILLÉ",
                          tone: status.unlocked ? .green : .orange)
            }
        } footer: {
            Text("Le pairing de cet onglet sert uniquement aux tweaks (fichier lockdown). Pour installer et signer des apps, le pairage est dans Control Center › Pairage.")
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
                KixouLinkRow(title: "Préréglages",
                             subtitle: "Affichage, appareil, iPad, Intelligence, avancé. Région, WAPI et cache.",
                             icon: "wand.and.stars",
                             tone: .cyan)
            }
            NavigationLink(value: TweakRoute.changes) {
                KixouLinkRow(title: "Modifications",
                             subtitle: "Avant / après des champs et des options de cache avant d'appliquer.",
                             icon: "list.bullet.clipboard",
                             badge: gestalt.changeCount > 0 ? "\(gestalt.changeCount)" : nil,
                             tone: .orange)
            }
            NavigationLink(value: TweakRoute.fields) {
                KixouLinkRow(title: "MG Control",
                             subtitle: "Éditeur de champs CacheExtra typés, ajout, renommage, suppression.",
                             icon: "square.and.pencil", tone: .purple)
            }
            NavigationLink(value: TweakRoute.backups) {
                KixouLinkRow(title: "Sauvegardes",
                             subtitle: "Sauvegardes automatiques avant écriture, restauration, export.",
                             icon: "externaldrive.badge.timemachine",
                             badge: "\(gestalt.backups.count)", tone: .green)
            }
            NavigationLink(value: TweakRoute.logs) {
                KixouLinkRow(title: "Journal MobileGestalt",
                             subtitle: "Lecture, différences, écritures vérifiées et journal worse_query.",
                             icon: "text.alignleft",
                             badge: "\(gestalt.logs.count)", tone: .neutral)
            }
        } header: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("MobileGestalt")
                Spacer()
                TechBadge(text: gestalt.hasDocument ? (gestalt.sourceIsDevice ? "PRÊT" : "LOCAL") : "NON CHARGÉ",
                          tone: gestalt.hasDocument ? .green : .orange)
            }
        }
    }

    // MARK: - Thèmes & système (Erosion / GestaltX)

    private var themingSection: some View {
        Section("Thèmes & système") {
            NavigationLink(value: TweakRoute.poster) {
                KixouLinkRow(title: "Wallpapers PosterBoard",
                             subtitle: "Paquets .tendies, apply, reset et Clear Collections.",
                             icon: "photo.on.rectangle.angled",
                             badge: poster.packs.isEmpty ? nil : "\(poster.packs.count)",
                             tone: .purple)
            }
            NavigationLink(value: TweakRoute.videos) {
                KixouLinkRow(title: "Wallpapers vidéo",
                             subtitle: "Transforme jusqu'à 5 vidéos courtes en wallpapers animés (VideoCAML).",
                             icon: "video.badge.plus", tone: .purple)
            }
            NavigationLink(value: TweakRoute.launchImages) {
                KixouLinkRow(title: "Images de lancement",
                             subtitle: "Remplace l'écran de lancement des apps (SplashBoard).",
                             icon: "app.badge", tone: .cyan)
            }
            NavigationLink(value: TweakRoute.appAudio) {
                KixouLinkRow(title: "Audio des apps",
                             subtitle: "Remplace les sons de notification des apps.",
                             icon: "speaker.wave.2", tone: .orange)
            }
            NavigationLink(value: TweakRoute.dialer) {
                KixouLinkRow(title: "Dialer Themer",
                             subtitle: "Thèmes ZIP pour le clavier de l'app Téléphone.",
                             icon: "phone.dialpad",
                             badge: dialer.hasTheme ? "\(dialer.themedCount) touches" : nil,
                             tone: .green)
            }
            NavigationLink(value: TweakRoute.config) {
                KixouLinkRow(title: "Écran verrouillé et supervision",
                             subtitle: "Footnote sous l'heure et profil de supervision (MDM).",
                             icon: "text.below.photo", tone: .orange)
            }
            NavigationLink(value: TweakRoute.files) {
                KixouLinkRow(title: "Fichiers système",
                             subtitle: "Groupes, conteneurs, plists et texte, import / export.",
                             icon: "folder.badge.gearshape", tone: .cyan)
            }
            NavigationLink(value: TweakRoute.intelligence) {
                KixouLinkRow(title: "Apple Intelligence",
                             subtitle: "Localise les modèles UAF_FM sur l'iPhone et tente leur suppression manuelle.",
                             icon: "sparkles", tone: .purple)
            }
            Button {
                KixouHaptics.tap()
                showRespring = true
            } label: {
                KixouLinkRow(title: "Respring",
                             subtitle: "Redémarrez SpringBoard (NeoSpring) pour voir les changements.",
                             icon: "arrow.clockwise", tone: .orange)
            }
        }
    }

    // MARK: - GestaltMoon

    private var gestaltMoonSection: some View {
        Section("GestaltMoon") {
            NavigationLink(value: TweakRoute.hiddenPrefs) {
                KixouLinkRow(title: "Préférences cachées",
                             subtitle: "SpringBoard, appareil photo, expérimental, Liquid Glass, mises à jour logicielles.",
                             icon: "eye.slash", tone: .purple)
            }
            NavigationLink(value: TweakRoute.badges) {
                KixouLinkRow(title: "Pastilles d'app",
                             subtitle: "Définit ou efface la pastille de chaque app (base FrontBoard).",
                             icon: "app.badge.fill", tone: .red)
            }
            NavigationLink(value: TweakRoute.resolution) {
                KixouLinkRow(title: "Résolution d'écran",
                             subtitle: "Préréglages Displays.json ou largeur × hauteur personnalisée.",
                             icon: "rectangle.and.arrow.up.right.and.arrow.down.left", tone: .cyan)
            }
            NavigationLink(value: TweakRoute.restrictions) {
                KixouLinkRow(title: "Restrictions et supervision",
                             subtitle: "Interrupteurs allow* des profils de configuration (UserSettings, supervision).",
                             icon: "lock.doc", tone: .orange)
            }
            NavigationLink(value: TweakRoute.callTones) {
                KixouLinkRow(title: "Tonalités d'appel",
                             subtitle: "Silencie les tonalités d'enregistrement d'appel, sauvegarde, verrouille.",
                             icon: "phone.badge.waveform", tone: .green)
            }
            NavigationLink(value: TweakRoute.xGlass) {
                KixouLinkRow(title: "Liquid Glass de X",
                             subtitle: "Active le redesign Liquid Glass de X (Twitter), sans injection.",
                             icon: "bird", tone: .cyan)
            }
        }
    }

    // MARK: - WorkSlop · Appliquer

    private var applySection: some View {
        Section {
            if selection.staged.isEmpty && !hasStagedIcons {
                Text("Choisissez des tweaks dans les catégories ci-dessous. Rien n'est envoyé avant « Appliquer ».")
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
                        .accessibilityLabel("Retirer \(feature.title)")
                    }
                }
                if hasStagedIcons {
                    Text("Icônes personnalisées : \(iconStage.entries.count) — à gérer dans « Icônes personnalisées → Mes icônes ».")
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.secondary)
                }
                Button {
                    selection.clear()
                    KixouHaptics.warning()
                } label: {
                    Label(hasStagedIcons ? "Désélectionner les tweaks" : "Tout désélectionner",
                          systemImage: "xmark.circle")
                }
            }
            NavigationLink(value: TweakRoute.apply) {
                Label(applyTitle, systemImage: "play.fill")
            }
            .disabled(!canApply)
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text("Appliquer")
                Spacer()
                if stagedCount > 0 {
                    TechBadge(text: "\(stagedCount) préparé(s)", tone: .cyan)
                }
            }
        } footer: {
            Text(applyHint)
        }
    }

    private var applyTitle: String {
        if stagedCount == 0 { return "Appliquer (prépare d'abord des tweaks)" }
        if !status.pairingImported { return "Appliquer (importez le pairing d'abord)" }
        if !status.vpnDetected { return "Appliquer (tunnel VPN absent)" }
        return "Appliquer (\(stagedCount))"
    }

    private var applyHint: String {
        if !status.unlocked { return "Importez le fichier d'appairage et démarrez le tunnel VPN pour déverrouiller l'application." }
        if stagedCount == 0 { return "Les tweaks préparés restent sur l'iPhone jusqu'à l'application." }
        return "Vérifiez les contrôles et la méthode dans Appliquer avant de lancer."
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
            Text("Hashes des conteneurs de données PosterBoard et Téléphone. La recherche lit d'abord leurs attributs, puis énumère les inodes avec pathleak si nécessaire.")
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)
            TextField("Hash conteneur PosterBoard", text: $locator.pbHash)
                .font(.subheadline.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Hash conteneur Téléphone", text: $locator.mpHash)
                .font(.subheadline.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Stepper(value: $locator.maxInode, in: 100_000...15_000_000, step: 500_000) {
                LabeledContent("Intensité pathleak") {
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
                Label(locator.isFetching ? "Recherche…" : "Rechercher les conteneurs",
                      systemImage: "magnifyingglass")
            }
            .disabled(locator.isFetching)
            Button(role: .destructive) {
                locator.pbHash = ""
                locator.mpHash = ""
            } label: {
                Label("Effacer les hashes", systemImage: "xmark")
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
                    TechBadge(text: "recherche…", tone: .orange)
                }
            }
        }
    }

    // MARK: - Aide

    private var helpSection: some View {
        Section("Aide & sécurité") {
            NavigationLink(value: TweakRoute.guide) {
                Label("Guide de configuration", systemImage: "book")
            }
            NavigationLink(value: TweakRoute.about) {
                Label("À propos et risques", systemImage: "info.circle")
            }
        }
    }

    // MARK: - Pairing WorkSlop

    private func deletePairing() {
        do {
            try FileManager.default.removeItem(at: PairingStore.fileURL)
            status.pairingChanged()
            KixouHaptics.warning()
            flashNote("Fichier d'appairage supprimé du conteneur de l'app.")
        } catch {
            flashNote("Impossible de supprimer le fichier d'appairage : \(error.localizedDescription)")
        }
    }

    private func flashNote(_ note: String) {
        pairingNote = note
    }

    private func importPairing(from url: URL) -> String {
        let allowedExtensions = ["mobiledevicepairing", "mobiledevicepair", "plist", "xml"]
        guard allowedExtensions.contains(url.pathExtension.lowercased()) else {
            KixouHaptics.error()
            return "Seul un fichier d'appairage (.mobiledevicepairing, .mobiledevicepair, .plist ou .xml) est accepté — rien n'a été enregistré."
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            KixouHaptics.error()
            return "Le fichier n'a pas pu être lu — rien n'a été enregistré."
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
                return "Fichier d'appairage enregistré (format lockdown classique)."
            case .remotePairing:
                return "Fichier d'appairage enregistré (format RemotePairing iOS 17+)."
            }
        } catch {
            KixouHaptics.error()
            return "Impossible d'enregistrer le fichier d'appairage : \(error.localizedDescription)"
        }
    }
}
