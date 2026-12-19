import SwiftUI

/// Onglet « Modules » : les deux modules iPhone de l'app, Tweaks iOS et
/// WorkSlop, avec l'état de chacun et un accès direct à tous leurs écrans.
struct ModulesView: View {
    @EnvironmentObject var api: KixouAPI
    @EnvironmentObject var router: KixouRouter
    @EnvironmentObject private var workSlopSelection: SelectionStore
    @EnvironmentObject private var workSlopStatus: StatusStore
    @EnvironmentObject private var workSlopIconStage: IconStage

    private var supportTone: KixouTone {
        if !KITRuntime.isSupported() { return .red }
        return KITRuntime.wqSupported() ? .green : .yellow
    }

    private var hasStagedIcons: Bool {
        workSlopIconStage.entries.contains { !$0.bundleID.isEmpty }
    }

    private var stagedCount: Int {
        workSlopSelection.staged.count + (hasStagedIcons ? 1 : 0)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                ConsoleHeader(eyebrow: "Kixou · Modules iPhone",
                              title: "Modules",
                              subtitle: "Tweaks iOS, WorkSlop et personnalisation de l'iPhone",
                              trailing: AnyView(ConnectionStatusButton()))
                tweaksHero
                tweaksScreens
                workSlopHero
                workSlopScreens
                exploreCard
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            workSlopStatus.pairingChanged()
        }
    }

    // MARK: - Tweaks iOS

    private var tweaksHero: some View {
        KixouCard(accent: KixouTheme.accent) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    KixouIconTile(icon: "wrench.and.screwdriver", tone: .cyan, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tweaks iOS")
                            .font(.system(size: 20, weight: .heavy, design: .rounded))
                            .foregroundStyle(KixouTheme.text)
                        Text("MobileGestalt, thèmes et fichiers système")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(KixouTheme.muted)
                    }
                    Spacer(minLength: 6)
                    TechBadge(text: KITRuntime.supportLabel, tone: supportTone)
                }
                Text("Préréglages MobileGestalt, éditeur de champs, sauvegardes, wallpapers PosterBoard et vidéo, images de lancement, audio des apps, Dialer Themer, configuration et explorateur de fichiers.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                MetricRow(label: "Modèle", value: KITRuntime.machine, monospaced: true)
                MetricRow(label: "Version iOS", value: KITRuntime.versionLabel, monospaced: true)
                KixouNavButton(title: "Ouvrir Tweaks iOS", icon: "wrench.and.screwdriver") {
                    IOSTweaksHomeView()
                }
            }
        }
    }

    private var tweaksScreens: some View {
        KixouCard(title: "Écrans Tweaks iOS", icon: "square.grid.2x2") {
            VStack(spacing: 0) {
                tweakRow("Préréglages", "Affichage, appareil, région, WAPI et cache",
                         icon: "wand.and.stars", route: .presets, tone: .cyan)
                Hairline()
                tweakRow("Modifications", "Avant / après avant d'appliquer",
                         icon: "list.bullet.clipboard", route: .changes, tone: .orange)
                Hairline()
                tweakRow("MG Control", "Éditeur de champs CacheExtra typés",
                         icon: "square.and.pencil", route: .fields, tone: .purple)
                Hairline()
                tweakRow("Sauvegardes", "Restaurer, exporter ou importer MobileGestalt",
                         icon: "externaldrive.badge.timemachine", route: .backups, tone: .green)
                Hairline()
                tweakRow("Journal", "Écritures vérifiées et journal worse_query",
                         icon: "text.alignleft", route: .logs)
                Hairline()
                tweakRow("Wallpapers PosterBoard", "Paquets .tendies et Clear Collections",
                         icon: "photo.on.rectangle.angled", route: .poster, tone: .purple)
                Hairline()
                tweakRow("Wallpapers vidéo", "Vidéos courtes en wallpapers animés",
                         icon: "video.badge.plus", route: .videos, tone: .purple)
                Hairline()
                tweakRow("Images de lancement", "Écrans de lancement des apps",
                         icon: "app.badge", route: .launchImages, tone: .cyan)
                Hairline()
                tweakRow("Audio des apps", "Sons de notification des apps",
                         icon: "speaker.wave.2", route: .appAudio, tone: .orange)
                Hairline()
                tweakRow("Dialer Themer", "Thèmes ZIP du clavier Téléphone",
                         icon: "phone.dialpad", route: .dialer, tone: .green)
                Hairline()
                tweakRow("Configuration", "Footnote d'écran verrouillé et supervision",
                         icon: "lock.rectangle.stack", route: .config, tone: .orange)
                Hairline()
                tweakRow("Fichiers iOS", "Groupes, conteneurs, plists et texte",
                         icon: "folder.badge.gearshape", route: .files, tone: .cyan)
            }
        }
    }

    private func tweakRow(_ title: String, _ subtitle: String, icon: String, route: TweakRoute,
                          tone: KixouTone = .neutral) -> some View {
        NavigationLink {
            IOSTweaksHomeView(initialRoute: route)
        } label: {
            KixouLinkRow(title: title, subtitle: subtitle, icon: icon, tone: tone)
        }
        .buttonStyle(KixouPressStyle())
    }

    // MARK: - WorkSlop

    private var workSlopHero: some View {
        KixouCard(accent: KixouTheme.purple) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    KixouIconTile(icon: "wand.and.stars", tone: .purple, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("WorkSlop")
                            .font(.system(size: 20, weight: .heavy, design: .rounded))
                            .foregroundStyle(KixouTheme.text)
                        Text("Tweaks iPhone, icônes, PosterBoard et AirFlit")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(KixouTheme.muted)
                    }
                    Spacer(minLength: 6)
                    TechBadge(text: workSlopStatus.unlocked ? "DÉVERROUILLÉ" : "VERROUILLÉ",
                              tone: workSlopStatus.unlocked ? .green : .orange)
                }
                MetricRow(label: "Appairage",
                          value: workSlopStatus.pairingImported ? "Importé" : "Absent",
                          tone: workSlopStatus.pairingImported ? .green : .neutral)
                MetricRow(label: "Tunnel VPN",
                          value: workSlopStatus.vpnDetected ? "Détecté" : "Absent",
                          tone: workSlopStatus.vpnDetected ? .green : .neutral)
                MetricRow(label: "Tweaks préparés",
                          value: "\(stagedCount)",
                          tone: stagedCount > 0 ? .cyan : .neutral)
                KixouNavButton(title: hasStagedIcons || stagedCount > 0 ? "Ouvrir WorkSlop (\(stagedCount))" : "Ouvrir WorkSlop",
                               icon: "wand.and.stars") {
                    workSlopDestination(nil)
                }
            }
        }
    }

    private var workSlopScreens: some View {
        KixouCard(title: "Écrans WorkSlop", icon: "wand.and.stars") {
            VStack(spacing: 0) {
                workSlopRow("Appliquer", "Envoie les tweaks et icônes préparés",
                            icon: "play.circle", route: .apply, tone: .green)
                ForEach(Array(WorkSlopCatalog.groups.enumerated()), id: \.element.id) { _, group in
                    Hairline()
                    workSlopRow(group.title, group.blurb, icon: group.icon, route: workSlopRoute(for: group))
                }
                Hairline()
                workSlopRow("Guide de configuration", "Tunnel VPN LocalDevVPN et fichier d'appairage",
                            icon: "book.fill", route: .guide)
                Hairline()
                workSlopRow("À propos et risques", "Méthode iOS 26 / iOS 27, crédits et licence",
                            icon: "info.circle", route: .about)
            }
        }
    }

    private func workSlopRoute(for group: WorkSlopGroup) -> WorkSlopRoute {
        switch group.id {
        case "custom-icons": return .icons
        case "airflit": return .airFlit
        default: return .group(group.id)
        }
    }

    private func workSlopRow(_ title: String, _ subtitle: String, icon: String, route: WorkSlopRoute,
                             tone: KixouTone = .neutral) -> some View {
        NavigationLink {
            workSlopDestination(route)
        } label: {
            KixouLinkRow(title: title, subtitle: subtitle, icon: icon, tone: tone)
        }
        .buttonStyle(KixouPressStyle())
    }

    private func workSlopDestination(_ route: WorkSlopRoute?) -> some View {
        WorkSlopHomeView(initialRoute: route)
            .environmentObject(workSlopSelection)
            .environmentObject(workSlopStatus)
            .environmentObject(workSlopIconStage)
    }

    // MARK: - Annuaire

    private var exploreCard: some View {
        Button {
            KixouHaptics.tap()
            router.select(.autre)
        } label: {
            KixouCard {
                KixouLinkRow(title: "Autre · toutes les catégories",
                             subtitle: "Console, Apps, Puissance, Réseau, Énergie, outils et réglages",
                             icon: "square.grid.2x2",
                             badge: "Tout",
                             tone: .cyan)
            }
        }
        .buttonStyle(KixouPressStyle())
    }
}
