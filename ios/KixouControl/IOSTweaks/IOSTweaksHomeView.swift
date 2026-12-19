import SwiftUI

enum TweakRoute: Hashable {
    case presets, changes, fields, backups, logs
    case poster, videos, launchImages, appAudio, dialer, config, files
}

/// Hub of the native "Tweaks iOS" module: MobileGestalt presets, MG Control,
/// backups, PosterBoard wallpapers, Dialer themer, configuration profiles and
/// the file browser, plus container lookup settings and NeoSpring respring.
struct IOSTweaksHomeView: View {
    @StateObject private var gestalt = GestaltTweaksStore()
    @StateObject private var locator = ContainerLocator()
    @StateObject private var poster = PosterBoardTweaksStore()
    @StateObject private var dialer = DialerThemeStore()
    @StateObject private var config = ConfigTweaksStore()
    @StateObject private var files = FileBrowserStore()
    @State private var showRespring = false
    @State private var deepLink: TweakRoute?
    @ObservedObject private var tweakLog = TweakLogStore.shared

    /// Route d'arrivée optionnelle : le hub s'ouvre directement sur l'écran
    /// demandé (Préréglages, Wallpapers vidéo…) depuis Modules ou Autre.
    let initialRoute: TweakRoute?

    init(initialRoute: TweakRoute? = nil) {
        self.initialRoute = initialRoute
        _deepLink = State(initialValue: initialRoute)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                ConsoleHeader(
                    eyebrow: "Tweaks iOS",
                    title: "Tweaks iOS",
                    subtitle: "MobileGestalt, wallpapers, vidéos, images de lancement, audio, clavier, configuration et fichiers.",
                    trailing: AnyView(
                        StatusPill(text: KITRuntime.supportLabel, active: KITRuntime.isSupported())
                    )
                )
                compatibilityCard
                mobileGestaltCard
                themingCard
                configCard
                filesCard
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
        .environmentObject(gestalt)
        .environmentObject(locator)
        .environmentObject(poster)
        .environmentObject(dialer)
        .environmentObject(config)
        .environmentObject(files)
        .fullScreenCover(isPresented: $showRespring) { NeoSpringView() }
        .kitAlert("Tweaks iOS", message: $gestalt.message)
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

    /// Écran poussé pour une route Tweaks iOS. Les objets d'environnement sont
    /// réappliqués par-dessus : une vue poussée par `navigationDestination` ne
    /// reçoit pas toujours ceux posés sur la `NavigationStack` englobante
    /// (crash `EnvironmentObject.error()` dans Préréglages, build 12).
    private func tweakDestination(_ route: TweakRoute) -> some View {
        routeView(route)
            .environmentObject(gestalt)
            .environmentObject(locator)
            .environmentObject(poster)
            .environmentObject(dialer)
            .environmentObject(config)
            .environmentObject(files)
    }

    @ViewBuilder
    private func routeView(_ route: TweakRoute) -> some View {
        switch route {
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
        }
    }

    private var supportTone: KixouTone {
        if !KITRuntime.isSupported() { return .red }
        return KITRuntime.wqSupported() ? .green : .yellow
    }

    private var compatibilityCard: some View {
        KixouCard(title: "Compatibilité", icon: "checkmark.shield", badge: KITRuntime.supportLabel, badgeTone: supportTone) {
            VStack(alignment: .leading, spacing: 10) {
                KITInfoRow(label: "Version", value: KITRuntime.versionLabel)
                KITInfoRow(label: "Modèle", value: KITRuntime.machine)
                KITInfoRow(label: "MobileGestalt",
                           value: gestalt.hasDocument ? (gestalt.sourceIsDevice ? "appareil prêt" : "fichier local") : "non chargé")
                KITInfoRow(label: "Sauvegardes", value: "\(gestalt.backups.count)")
                Hairline()
                Text(KITRuntime.supportHint)
                    .font(.system(size: 12))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if gestalt.needsRespring {
                    KITNotice(text: "Des changements attendent un respring ou un redémarrage pour apparaître.")
                }
                HStack(spacing: 8) {
                    ActionButton(title: "Respring", icon: "arrow.clockwise", tone: .cyan, compact: true) {
                        KixouHaptics.tap()
                        showRespring = true
                    }
                    MiniButton(title: "Rafraîchir", icon: "arrow.triangle.2.circlepath") {
                        Task {
                            if gestalt.hasDocument && KITRuntime.wqSupported() {
                                await gestalt.connect(showErrorAlert: true)
                            }
                            locator.quickLookup()
                            if KITRuntime.wqSupported() { await config.load() }
                        }
                    }
                }
            }
        }
    }

    private var mobileGestaltCard: some View {
        KixouCard(title: "MobileGestalt", icon: "slider.horizontal.3", badge: gestalt.changeCount > 0 ? "\(gestalt.changeCount) modif." : nil, badgeTone: .cyan) {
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

    private var themingCard: some View {
        KixouCard(title: "Thèmes", icon: "paintbrush.pointed") {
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
            }
        }
    }

    private var configCard: some View {
        KixouCard(title: "Configuration", icon: "lock.rectangle.stack") {
            navRow("Écran verrouillé et supervision", "Footnote sous l'heure et profil de supervision (MDM).",
                   icon: "text.below.photo", route: .config, tone: .orange)
        }
    }

    private var filesCard: some View {
        KixouCard(title: "Fichiers", icon: "folder.badge.gearshape") {
            navRow("Explorateur de fichiers", "Groupes système, conteneurs, plists et texte, import / export.",
                   icon: "folder", route: .files, tone: .cyan)
        }
    }

    private var containerCard: some View {
        KixouCard(title: "Conteneurs", icon: "shippingbox", badge: locator.isFetching ? "recherche…" : nil, badgeTone: .orange) {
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
                    ActionButton(title: locator.isFetching ? "Recherche…" : "Rechercher", icon: "magnifyingglass",
                                 tone: .cyan, compact: true) {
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

    private func navRow(_ title: String, _ subtitle: String, icon: String, route: TweakRoute,
                        badge: String? = nil, tone: KixouTone = .neutral) -> some View {
        NavigationLink(value: route) {
            KixouLinkRow(title: title, subtitle: subtitle, icon: icon, badge: badge, tone: tone)
        }
        .buttonStyle(KixouPressStyle())
    }
}
