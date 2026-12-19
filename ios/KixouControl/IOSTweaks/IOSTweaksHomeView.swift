import SwiftUI
import UniformTypeIdentifiers

/// Routes unifiées du module Tweaks : les écrans Erosion / GestaltX et les
/// écrans WorkSlop partagent la même pile de navigation.
enum TweakRoute: Hashable {
    // Erosion / GestaltX
    case presets, changes, fields, backups, logs
    case poster, videos, launchImages, appAudio, dialer, config, files
    // WorkSlop
    case apply, group(String), icons, airFlit, guide, about
}

/// Hub fusionné « Tweaks » : réunit WorkSlop, Erosion et GestaltX dans un seul
/// module — accès à l'appareil (pairing, tunnel VPN, MobileGestalt), presets
/// MobileGestalt, thèmes et fichiers, tweaks iPhone WorkSlop et aide.
struct IOSTweaksHomeView: View {
    @StateObject private var gestalt = GestaltTweaksStore()
    @StateObject private var locator = ContainerLocator()
    @StateObject private var poster = PosterBoardTweaksStore()
    @StateObject private var dialer = DialerThemeStore()
    @StateObject private var config = ConfigTweaksStore()
    @StateObject private var files = FileBrowserStore()
    @EnvironmentObject private var selection: SelectionStore
    @EnvironmentObject private var status: StatusStore
    @EnvironmentObject private var iconStage: IconStage
    @State private var showRespring = false
    @State private var deepLink: TweakRoute?
    @State private var importingPairing = false
    @State private var pairingNote: String?
    @State private var showTunnelInfo = false
    @State private var didAppear = false
    @ObservedObject private var tweakLog = TweakLogStore.shared

    /// Route d'arrivée optionnelle : le hub s'ouvre directement sur l'écran
    /// demandé (Préréglages, Wallpapers vidéo, Appliquer…) depuis Autre.
    let initialRoute: TweakRoute?

    init(initialRoute: TweakRoute? = nil) {
        self.initialRoute = initialRoute
        _deepLink = State(initialValue: initialRoute)
    }

    private var hasStagedIcons: Bool {
        iconStage.entries.contains { !$0.bundleID.isEmpty }
    }

    private var stagedTweaks: [Feature] {
        FeatureCatalog.all.filter { selection.staged.contains($0.id) }
    }

    private var stagedCount: Int {
        selection.staged.count + (hasStagedIcons ? 1 : 0)
    }

    private var canApply: Bool {
        status.unlocked && stagedCount > 0
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                ConsoleHeader(
                    eyebrow: "Kixou · Tweaks iPhone",
                    title: "Tweaks",
                    subtitle: "WorkSlop · Erosion · GestaltX — MobileGestalt, thèmes, tweaks iPhone et fichiers.",
                    trailing: AnyView(
                        StatusPill(text: KITRuntime.supportLabel, active: KITRuntime.isSupported())
                    )
                )
                deviceAccessCard
                mobileGestaltCard
                themingCard
                applyCard
                tweaksCard
                helpCard
                containerCard
            }
            .padding(.horizontal, KixouSpace.page)
            .padding(.top, 8)
            .padding(.bottom, 36)
        }
        .background(KixouBackground())
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: TweakRoute.self) { route in
            tweakDestination(route)
        }
        .navigationDestination(item: $deepLink) { route in
            tweakDestination(route)
        }
        .fullScreenCover(isPresented: $showRespring) { NeoSpringView() }
        .kitAlert("Tweaks", message: $gestalt.message)
        .fileImporter(isPresented: $importingPairing,
                      allowedContentTypes: [.propertyList]) { result in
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
        .task {
            if !gestalt.hasDocument && KITRuntime.wqSupported() {
                await gestalt.connect(showErrorAlert: false)
            }
            if KITRuntime.wqSupported() {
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
        // WorkSlop
        case .apply: WorkSlopApplyView()
        case .group(let id): WorkSlopTweaksView(group: WorkSlopCatalog.group(id))
        case .icons: WorkSlopIconsView()
        case .airFlit: WorkSlopAirFlitView()
        case .guide: WorkSlopSetupGuideView()
        case .about: WorkSlopAboutView()
        }
    }

    // MARK: - Appareil & accès

    private var deviceAccessCard: some View {
        KixouCard(title: "Appareil & accès",
                  icon: "iphone",
                  badge: status.unlocked ? "PRÊT" : "VERROUILLÉ",
                  badgeTone: status.unlocked ? .green : .orange) {
            VStack(alignment: .leading, spacing: KixouSpace.m) {
                HStack(spacing: KixouSpace.s) {
                    StatusDot(active: status.pairingImported)
                    Text("Fichier d'appairage")
                        .font(.system(size: 14))
                        .foregroundStyle(KixouTheme.text)
                    Spacer(minLength: 8)
                    Text(status.pairingImported ? "Importé" : "Absent")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(status.pairingImported ? KixouTheme.green : KixouTheme.muted)
                }
                HStack(spacing: KixouSpace.s) {
                    StatusDot(active: status.vpnDetected)
                    Text("Tunnel VPN")
                        .font(.system(size: 14))
                        .foregroundStyle(KixouTheme.text)
                    Spacer(minLength: 8)
                    Text(status.vpnDetected ? "Détecté" : "Absent")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(status.vpnDetected ? KixouTheme.green : KixouTheme.muted)
                }

                Hairline()

                MetricRow(label: "Modèle", value: KITRuntime.machine, monospaced: true)
                MetricRow(label: "iOS", value: KITRuntime.versionLabel, monospaced: true)
                MetricRow(label: "MobileGestalt",
                          value: gestalt.hasDocument ? (gestalt.sourceIsDevice ? "appareil prêt" : "fichier local") : "non chargé",
                          tone: gestalt.hasDocument ? .green : .neutral)
                MetricRow(label: "Sauvegardes", value: "\(gestalt.backups.count)")

                if gestalt.needsRespring {
                    KITNotice(text: "Des changements attendent un respring ou un redémarrage pour apparaître.")
                }
                Text(KITRuntime.supportHint)
                    .font(.system(size: 12))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if !status.unlocked {
                    Text(WorkSlopText.lockedGate)
                        .font(KixouType.note)
                        .foregroundStyle(KixouTheme.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let pairingNote {
                    Text(pairingNote)
                        .font(KixouType.note)
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: KixouSpace.s) {
                    MiniButton(title: status.pairingImported ? "Réimporter" : "Importer",
                               icon: "key.fill",
                               tone: .cyan) {
                        KixouHaptics.tap()
                        importingPairing = true
                    }
                    if status.pairingImported {
                        MiniButton(title: "Supprimer", icon: "trash", tone: .red) {
                            deletePairing()
                        }
                    }
                    Spacer(minLength: 0)
                    MiniButton(title: "Tunnel VPN ?", icon: "info.circle", tone: .neutral) {
                        showTunnelInfo = true
                    }
                }

                HStack(spacing: KixouSpace.s) {
                    MiniButton(title: status.probing ? "Vérification…" : "Rafraîchir",
                               icon: "arrow.triangle.2.circlepath",
                               tone: .neutral) {
                        KixouHaptics.tap()
                        status.refresh()
                        refreshAll()
                    }
                    Spacer(minLength: 0)
                    MiniButton(title: "Respring", icon: "arrow.clockwise", tone: .cyan) {
                        KixouHaptics.tap()
                        showRespring = true
                    }
                }
            }
        }
    }

    private func refreshAll() {
        Task {
            if gestalt.hasDocument && KITRuntime.wqSupported() {
                await gestalt.connect(showErrorAlert: true)
            }
            locator.quickLookup()
            if KITRuntime.wqSupported() { await config.load() }
        }
    }

    // MARK: - MobileGestalt (Erosion / GestaltX)

    private var mobileGestaltCard: some View {
        KixouCard(title: "MobileGestalt", icon: "slider.horizontal.3",
                  badge: gestalt.changeCount > 0 ? "\(gestalt.changeCount) modif." : nil,
                  badgeTone: .cyan) {
            VStack(spacing: 4) {
                navRow("Préréglages", "Affichage, appareil, iPad, Intelligence, avancé. Région, WAPI et cache.",
                       icon: "wand.and.stars", route: .presets,
                       badge: gestalt.changeCount > 0 ? "\(gestalt.changeCount)" : nil, tone: .cyan)
                Hairline()
                navRow("Modifications", "Avant / après des champs et des options de cache avant d'appliquer.",
                       icon: "list.bullet.clipboard", route: .changes,
                       badge: gestalt.changeCount > 0 ? "\(gestalt.changeCount)" : nil, tone: .orange)
                Hairline()
                navRow("MG Control", "Éditeur de champs CacheExtra typés, ajout, renommage, suppression.",
                       icon: "square.and.pencil", route: .fields, tone: .purple)
                Hairline()
                navRow("Sauvegardes", "Sauvegardes automatiques avant écriture, restauration, export.",
                       icon: "externaldrive.badge.timemachine", route: .backups,
                       badge: "\(gestalt.backups.count)", tone: .green)
                Hairline()
                navRow("Journal", "Lecture, différences, écritures vérifiées et journal worse_query.",
                       icon: "text.alignleft", route: .logs,
                       badge: "\(gestalt.logs.count)", tone: .neutral)
            }
        }
    }

    // MARK: - Thèmes & système (Erosion / GestaltX)

    private var themingCard: some View {
        KixouCard(title: "Thèmes & système", icon: "paintbrush.pointed") {
            VStack(spacing: 4) {
                navRow("Wallpapers PosterBoard", "Paquets .tendies, apply, reset et Clear Collections.",
                       icon: "photo.on.rectangle.angled", route: .poster,
                       badge: poster.packs.isEmpty ? nil : "\(poster.packs.count)", tone: .purple)
                Hairline()
                navRow("Wallpapers vidéo", "Transforme jusqu'à 5 vidéos courtes en wallpapers animés (VideoCAML).",
                       icon: "video.badge.plus", route: .videos, tone: .purple)
                Hairline()
                navRow("Images de lancement", "Remplace l'écran de lancement des apps (SplashBoard).",
                       icon: "app.badge", route: .launchImages, tone: .cyan)
                Hairline()
                navRow("Audio des apps", "Remplace les sons de notification des apps.",
                       icon: "speaker.wave.2", route: .appAudio, tone: .orange)
                Hairline()
                navRow("Dialer Themer", "Thèmes ZIP pour le clavier de l'app Téléphone.",
                       icon: "phone.dialpad", route: .dialer,
                       badge: dialer.hasTheme ? "\(dialer.themedCount) touches" : nil, tone: .green)
                Hairline()
                navRow("Écran verrouillé et supervision", "Footnote sous l'heure et profil de supervision (MDM).",
                       icon: "text.below.photo", route: .config, tone: .orange)
                Hairline()
                navRow("Fichiers système", "Groupes, conteneurs, plists et texte, import / export.",
                       icon: "folder.badge.gearshape", route: .files, tone: .cyan)
            }
        }
    }

    // MARK: - WorkSlop · Appliquer

    private var applyCard: some View {
        KixouCard(title: "Appliquer",
                  icon: "play.circle",
                  badge: stagedCount > 0 ? "\(stagedCount) PRÉPARÉ(S)" : nil,
                  badgeTone: .cyan) {
            VStack(alignment: .leading, spacing: KixouSpace.m) {
                if selection.staged.isEmpty && !hasStagedIcons {
                    Text("Choisis des tweaks dans les catégories ci-dessous. Rien n'est envoyé avant « Appliquer ».")
                        .font(.system(size: 13))
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    if !stagedTweaks.isEmpty {
                        VStack(alignment: .leading, spacing: KixouSpace.xs) {
                            ForEach(stagedTweaks) { feature in
                                HStack(spacing: KixouSpace.s) {
                                    Circle()
                                        .fill(KixouTheme.accent)
                                        .frame(width: 5, height: 5)
                                    Text(feature.title)
                                        .font(.system(size: 13))
                                        .foregroundStyle(KixouTheme.text)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Button {
                                        selection.set(feature.id, false)
                                        KixouHaptics.tap()
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(KixouTheme.muted)
                                            .frame(width: 26, height: 26)
                                    }
                                    .buttonStyle(KixouPressStyle())
                                }
                            }
                        }
                    }
                    if hasStagedIcons {
                        Text("Icônes personnalisées : \(iconStage.entries.count) — à gérer dans « Icônes personnalisées → Mes icônes ».")
                            .font(.system(size: 13))
                            .foregroundStyle(KixouTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: KixouSpace.s) {
                        MiniButton(title: hasStagedIcons ? "Désélectionner les tweaks" : "Tout désélectionner",
                                   icon: "xmark.circle",
                                   tone: .neutral) {
                            selection.clear()
                            KixouHaptics.warning()
                        }
                        Spacer(minLength: 0)
                    }
                }

                KixouNavValueButton(title: applyTitle, icon: "play.fill", value: TweakRoute.apply)
                    .disabled(!canApply)
                    .opacity(canApply ? 1 : 0.5)

                Text(applyHint)
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var applyTitle: String {
        if stagedCount == 0 { return "Appliquer (prépare d'abord des tweaks)" }
        if !status.pairingImported { return "Appliquer (importe le pairing d'abord)" }
        if !status.vpnDetected { return "Appliquer (tunnel VPN absent)" }
        return "Appliquer (\(stagedCount))"
    }

    private var applyHint: String {
        if !status.unlocked { return "Importe le fichier d'appairage et démarre le tunnel VPN pour déverrouiller l'application." }
        if stagedCount == 0 { return "Les tweaks préparés restent sur l'iPhone jusqu'à l'application." }
        if DeviceInfo.iosVersion.major >= 27 {
            return "iOS 27 : sauvegarde complète → payload → modification → restauration, puis redémarrage."
        }
        return "iOS 26 et moins : restauration partielle (sparse), sans effacement."
    }

    // MARK: - WorkSlop · Tweaks iPhone

    private var tweaksCard: some View {
        KixouCard(title: "Tweaks iPhone", icon: "wand.and.stars") {
            VStack(spacing: 4) {
                ForEach(Array(WorkSlopCatalog.groups.enumerated()), id: \.element.id) { index, group in
                    if index > 0 { Hairline() }
                    navRow(group.title, group.blurb, icon: group.icon,
                           route: workSlopRoute(for: group),
                           badge: groupBadge(group), tone: .purple)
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

    // MARK: - WorkSlop · Aide

    private var helpCard: some View {
        KixouCard(title: "Aide & sécurité", icon: "book") {
            VStack(spacing: 4) {
                navRow("Guide de configuration", "Tunnel VPN (LocalDevVPN) + fichier d'appairage",
                       icon: "book.fill", route: .guide)
                Hairline()
                navRow("À propos et risques", "Méthode iOS 26 / iOS 27, crédits et licence",
                       icon: "info.circle", route: .about)
            }
        }
    }

    // MARK: - Conteneurs (Erosion / GestaltX)

    private var containerCard: some View {
        KixouCard(title: "Conteneurs", icon: "shippingbox",
                  badge: locator.isFetching ? "recherche…" : nil, badgeTone: .orange) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Hashes des conteneurs de données PosterBoard et Téléphone. La recherche lit d'abord leurs attributs, puis énumère les inodes avec pathleak si nécessaire.")
                    .font(.system(size: 12))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                KITTextField(placeholder: "Hash conteneur PosterBoard", text: $locator.pbHash)
                KITTextField(placeholder: "Hash conteneur Téléphone", text: $locator.mpHash)
                Stepper(value: $locator.maxInode, in: 100_000...15_000_000, step: 500_000) {
                    HStack {
                        Text("Intensité pathleak (inode max)")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(KixouTheme.secondary)
                        Spacer()
                        Text("\(locator.maxInode)")
                            .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(KixouTheme.accent)
                    }
                }
                HStack(spacing: 8) {
                    ActionButton(title: locator.isFetching ? "Recherche…" : "Rechercher",
                                 icon: "magnifyingglass", tone: .cyan, compact: true) {
                        Task {
                            await locator.refresh()
                            if !locator.phoneContainerPath.isEmpty {
                                await dialer.prepare(phoneContainerPath: locator.phoneContainerPath)
                            }
                        }
                    }
                    .disabled(locator.isFetching)
                    MiniButton(title: "Effacer", icon: "xmark", tone: .orange) {
                        locator.pbHash = ""
                        locator.mpHash = ""
                    }
                }
                if let note = locator.note {
                    Text(note)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(KixouTheme.secondary)
                }
                if let last = tweakLog.lines.last {
                    Text(last)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(KixouTheme.muted)
                        .lineLimit(2)
                }
            }
        }
    }

    // MARK: - Ligne de navigation

    private func navRow(_ title: String, _ subtitle: String, icon: String, route: TweakRoute,
                        badge: String? = nil, tone: KixouTone = .neutral) -> some View {
        NavigationLink(value: route) {
            KixouLinkRow(title: title, subtitle: subtitle, icon: icon, badge: badge, tone: tone)
        }
        .buttonStyle(KixouPressStyle())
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
        guard url.pathExtension.lowercased() == "plist" else {
            KixouHaptics.error()
            return "Seul un fichier d'appairage .plist est accepté — rien n'a été enregistré."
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
