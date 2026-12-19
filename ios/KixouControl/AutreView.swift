import SwiftUI

// MARK: - Catalogue de l'annuaire

/// Une entrée de l'annuaire universel « Autre » : un onglet, un écran ou un
/// réglage, rangé dans une catégorie.
private struct AutreItem: Identifiable {
    let id: String
    let category: String
    let title: String
    let subtitle: String
    let icon: String
    let tone: KixouTone
    let target: AutreTarget
}

private enum AutreTarget {
    case tab(KixouTab)
    case tweak(TweakRoute?)
    case energy
    case network
    case night
    case screen
    case files
    case lean
    case audit
    case report
    case powerMeter
    case targetPower
    case appEnergy
    case system
    case settings
}

/// Toutes les catégories de l'application, dans l'ordre d'affichage. Chaque
/// onglet, chaque écran et chaque sous-écran du module fusionné Tweaks
/// (WorkSlop · Erosion · GestaltX) y figure : rien n'est laissé de côté.
private enum AutreCatalog {
    static let categories: [String] = [
        "Pilotage", "Tweaks", "Outils", "Mesures & énergie", "Système & application"
    ]

    static let items: [AutreItem] = {
        var list: [AutreItem] = [
            // MARK: Pilotage (onglets + écrans majeurs)
            AutreItem(id: "tab-console", category: "Pilotage", title: "Console",
                      subtitle: "Tableau de bord, jauge murale, scènes et protection",
                      icon: "rectangle.grid.2x2.fill", tone: .cyan, target: .tab(.home)),
            AutreItem(id: "tab-apps", category: "Pilotage", title: "Applications",
                      subtitle: "Processus, CPU, RAM, GPU et VRAM",
                      icon: "square.grid.2x2.fill", tone: .cyan, target: .tab(.apps)),
            AutreItem(id: "tab-power", category: "Pilotage", title: "Puissance",
                      subtitle: "Profils, limites, courbes et thermiques",
                      icon: "bolt.fill", tone: .cyan, target: .tab(.power)),
            AutreItem(id: "tab-tweaks", category: "Pilotage", title: "Tweaks",
                      subtitle: "Module fusionné WorkSlop · Erosion · GestaltX",
                      icon: "wrench.and.screwdriver", tone: .cyan, target: .tab(.modules)),
            AutreItem(id: "energy", category: "Pilotage", title: "Énergie",
                      subtitle: "Consommation, coût et économies",
                      icon: "chart.bar.fill", tone: .green, target: .energy),
            AutreItem(id: "network", category: "Pilotage", title: "Réseau",
                      subtitle: "Hotspot, double réseau et diagnostic",
                      icon: "wifi", tone: .cyan, target: .network),

            // MARK: Tweaks (WorkSlop · Erosion · GestaltX)
            AutreItem(id: "tweaks-hub", category: "Tweaks", title: "Tweaks iPhone",
                      subtitle: "Ouvrir le module fusionné WorkSlop · Erosion · GestaltX",
                      icon: "wrench.and.screwdriver", tone: .cyan, target: .tweak(nil)),
            AutreItem(id: "tweaks-presets", category: "Tweaks", title: "Préréglages",
                      subtitle: "Affichage, appareil, iPad, Intelligence, avancé, région et WAPI",
                      icon: "wand.and.stars", tone: .cyan, target: .tweak(.presets)),
            AutreItem(id: "tweaks-changes", category: "Tweaks", title: "Modifications",
                      subtitle: "Avant / après des champs et options de cache",
                      icon: "list.bullet.clipboard", tone: .orange, target: .tweak(.changes)),
            AutreItem(id: "tweaks-fields", category: "Tweaks", title: "MG Control",
                      subtitle: "Éditeur de champs CacheExtra typés",
                      icon: "square.and.pencil", tone: .purple, target: .tweak(.fields)),
            AutreItem(id: "tweaks-backups", category: "Tweaks", title: "Sauvegardes",
                      subtitle: "Restaurer, exporter ou importer MobileGestalt",
                      icon: "externaldrive.badge.timemachine", tone: .green, target: .tweak(.backups)),
            AutreItem(id: "tweaks-logs", category: "Tweaks", title: "Journal",
                      subtitle: "Écritures vérifiées et journal worse_query",
                      icon: "text.alignleft", tone: .neutral, target: .tweak(.logs)),
            AutreItem(id: "tweaks-poster", category: "Tweaks", title: "Wallpapers PosterBoard",
                      subtitle: "Paquets .tendies, apply, reset et Clear Collections",
                      icon: "photo.on.rectangle.angled", tone: .purple, target: .tweak(.poster)),
            AutreItem(id: "tweaks-videos", category: "Tweaks", title: "Wallpapers vidéo",
                      subtitle: "Transforme des vidéos courtes en wallpapers animés",
                      icon: "video.badge.plus", tone: .purple, target: .tweak(.videos)),
            AutreItem(id: "tweaks-launch", category: "Tweaks", title: "Images de lancement",
                      subtitle: "Remplace l'écran de lancement des apps (SplashBoard)",
                      icon: "app.badge", tone: .cyan, target: .tweak(.launchImages)),
            AutreItem(id: "tweaks-audio", category: "Tweaks", title: "Audio des apps",
                      subtitle: "Remplace les sons de notification des apps",
                      icon: "speaker.wave.2", tone: .orange, target: .tweak(.appAudio)),
            AutreItem(id: "tweaks-dialer", category: "Tweaks", title: "Dialer Themer",
                      subtitle: "Thèmes ZIP pour le clavier de l'app Téléphone",
                      icon: "phone.dialpad", tone: .green, target: .tweak(.dialer)),
            AutreItem(id: "tweaks-config", category: "Tweaks", title: "Configuration",
                      subtitle: "Footnote d'écran verrouillé et supervision",
                      icon: "lock.rectangle.stack", tone: .orange, target: .tweak(.config)),
            AutreItem(id: "tweaks-files", category: "Tweaks", title: "Fichiers système",
                      subtitle: "Groupes, conteneurs, plists et texte",
                      icon: "folder.badge.gearshape", tone: .cyan, target: .tweak(.files)),
            AutreItem(id: "workslop-apply", category: "Tweaks", title: "Appliquer",
                      subtitle: "Envoyer les tweaks et icônes préparés",
                      icon: "play.circle", tone: .green, target: .tweak(.apply)),
            AutreItem(id: "workslop-guide", category: "Tweaks", title: "Guide de configuration",
                      subtitle: "Tunnel VPN LocalDevVPN et fichier d'appairage",
                      icon: "book.fill", tone: .neutral, target: .tweak(.guide)),
            AutreItem(id: "workslop-about", category: "Tweaks", title: "À propos et risques",
                      subtitle: "Méthode iOS 26 / iOS 27, crédits et licence",
                      icon: "info.circle", tone: .neutral, target: .tweak(.about)),

            // MARK: Outils
            AutreItem(id: "night", category: "Outils", title: "Mode nuit",
                      subtitle: "Silence, écrans, périphériques et planification",
                      icon: "moon.stars", tone: .cyan, target: .night),
            AutreItem(id: "screen", category: "Outils", title: "Écran distant",
                      subtitle: "Capture, trackpad, clavier et apps",
                      icon: "display", tone: .green, target: .screen),
            AutreItem(id: "files", category: "Outils", title: "Fichiers",
                      subtitle: "Dropzone, partage et presse-papiers",
                      icon: "folder", tone: .cyan, target: .files),
            AutreItem(id: "lean", category: "Outils", title: "Lean 4",
                      subtitle: "Écrire et exécuter du code Lean sur le PC",
                      icon: "chevron.left.forwardslash.chevron.right", tone: .cyan, target: .lean),
            AutreItem(id: "audit", category: "Outils", title: "Journal d'audit",
                      subtitle: "Qui a changé quel réglage, avant et après",
                      icon: "list.bullet", tone: .neutral, target: .audit),

            // MARK: Mesures & énergie
            AutreItem(id: "report", category: "Mesures & énergie", title: "Rapport mensuel",
                      subtitle: "kWh, coût, CO₂ et image à partager",
                      icon: "doc.text", tone: .green, target: .report),
            AutreItem(id: "power-meter", category: "Mesures & énergie", title: "Prise connectée",
                      subtitle: "Mesurer la puissance réelle du PC",
                      icon: "power", tone: .green, target: .powerMeter),
            AutreItem(id: "target-power", category: "Mesures & énergie", title: "Cible de puissance",
                      subtitle: "Plafond en watts appliqué par paliers",
                      icon: "target", tone: .cyan, target: .targetPower),
            AutreItem(id: "app-energy", category: "Mesures & énergie", title: "Énergie par app",
                      subtitle: "Quelles applications coûtent des Wh",
                      icon: "chart.bar.fill", tone: .orange, target: .appEnergy),

            // MARK: Système & application
            AutreItem(id: "system", category: "Système & application", title: "Système et réglages",
                      subtitle: "Boot, processus, alertes et diagnostic",
                      icon: "gearshape", tone: .neutral, target: .system),
            AutreItem(id: "settings", category: "Système & application", title: "Connexion et sécurité",
                      subtitle: "Serveur, jeton, profils, QR et découverte",
                      icon: "network", tone: .cyan, target: .settings)
        ]

        // Catégories de tweaks WorkSlop, ajoutées dynamiquement.
        for group in WorkSlopCatalog.groups {
            let route: TweakRoute
            switch group.id {
            case "custom-icons": route = .icons
            case "airflit": route = .airFlit
            default: route = .group(group.id)
            }
            list.append(AutreItem(id: "workslop-\(group.id)", category: "Tweaks",
                                  title: group.title, subtitle: group.blurb,
                                  icon: group.icon, tone: .purple, target: .tweak(route)))
        }
        return list
    }()
}

// MARK: - Écran « Autre »

/// Annuaire universel de l'application : la catégorie « Autre » rassemble
/// absolument toutes les catégories, tous les onglets et tous les écrans,
/// avec une recherche, la connexion et les informations de l'app.
struct AutreView: View {
    @EnvironmentObject var api: KixouAPI
    @EnvironmentObject var router: KixouRouter
    @EnvironmentObject private var workSlopSelection: SelectionStore
    @EnvironmentObject private var workSlopStatus: StatusStore
    @EnvironmentObject private var workSlopIconStage: IconStage

    @State private var query = ""
    @State private var showSettings = false

    private var filteredItems: [AutreItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return AutreCatalog.items }
        return AutreCatalog.items.filter {
            $0.title.localizedCaseInsensitiveContains(needle)
                || $0.subtitle.localizedCaseInsensitiveContains(needle)
                || $0.category.localizedCaseInsensitiveContains(needle)
        }
    }

    private var visibleCategories: [String] {
        let hits = filteredItems
        return AutreCatalog.categories.filter { category in
            hits.contains { $0.category == category }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                ConsoleHeader(eyebrow: "Kixou · Annuaire",
                              title: "Autre",
                              subtitle: "Toutes les catégories, tous les onglets et tous les écrans.",
                              trailing: AnyView(ConnectionStatusButton()))
                summaryCard
                searchField
                if visibleCategories.isEmpty {
                    KixouCard {
                        EmptyStateRow(text: "Aucun écran ne correspond à « \(query) ».")
                    }
                } else {
                    ForEach(visibleCategories, id: \.self) { category in
                        categoryCard(category)
                    }
                }
                connectionCard
                aboutCard
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showSettings) {
            ConnectionSettingsView()
                .environmentObject(api)
        }
        .task {
            await api.fetchPowerMeter()
            await api.fetchPowerTarget()
            await api.fetchLeanStatus()
        }
    }

    // MARK: - En-tête

    private var summaryCard: some View {
        KixouCard(accent: KixouTheme.accent) {
            HStack(spacing: 12) {
                KixouIconTile(icon: "square.grid.2x2", tone: .cyan, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tout l'app, au même endroit")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(KixouTheme.text)
                    Text("\(AutreCatalog.categories.count) catégories · \(AutreCatalog.items.count) écrans et onglets")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(KixouTheme.muted)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(KixouTheme.muted)
            TextField("Rechercher un écran, une catégorie…", text: $query)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(KixouTheme.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Effacer la recherche")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(KixouTheme.card.opacity(0.92)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(KixouTheme.strokeStrong, lineWidth: 1))
    }

    // MARK: - Catégories

    private func categoryMeta(_ category: String) -> (icon: String, tone: KixouTone) {
        switch category {
        case "Pilotage": return ("rectangle.grid.2x2.fill", .cyan)
        case "Tweaks": return ("wrench.and.screwdriver", .cyan)
        case "Outils": return ("hammer", .orange)
        case "Mesures & énergie": return ("chart.xyaxis.line", .green)
        default: return ("gearshape", .neutral)
        }
    }

    private func categoryCard(_ category: String) -> some View {
        let entries = filteredItems.filter { $0.category == category }
        let meta = categoryMeta(category)
        return KixouCard(title: category, icon: meta.icon, badge: "\(entries.count)", badgeTone: meta.tone) {
            VStack(spacing: 4) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Hairline() }
                    row(item)
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ item: AutreItem) -> some View {
        switch item.target {
        case .tab(let tab):
            Button {
                KixouHaptics.tap()
                router.select(tab)
            } label: {
                rowLabel(item)
            }
            .buttonStyle(KixouPressStyle())
        case .settings:
            Button {
                KixouHaptics.tap()
                showSettings = true
            } label: {
                rowLabel(item)
            }
            .buttonStyle(KixouPressStyle())
        default:
            NavigationLink {
                destination(for: item.target)
            } label: {
                rowLabel(item)
            }
            .buttonStyle(KixouPressStyle())
        }
    }

    private func rowLabel(_ item: AutreItem) -> some View {
        KixouLinkRow(title: item.title, subtitle: item.subtitle, icon: item.icon, tone: item.tone)
    }

    @ViewBuilder
    private func destination(for target: AutreTarget) -> some View {
        switch target {
        case .tab, .settings:
            EmptyView()
        case .tweak(let route):
            IOSTweaksHomeView(initialRoute: route)
                .environmentObject(workSlopSelection)
                .environmentObject(workSlopStatus)
                .environmentObject(workSlopIconStage)
        case .energy:
            EnergyView()
                .environmentObject(api)
        case .network:
            NetworkView()
                .environmentObject(api)
        case .night:
            NightView()
                .environmentObject(api)
        case .screen:
            ScreenView()
                .environmentObject(api)
        case .files:
            FilesView()
                .environmentObject(api)
        case .lean:
            LeanView()
                .environmentObject(api)
        case .audit:
            AuditView()
                .environmentObject(api)
        case .report:
            ReportView()
                .environmentObject(api)
        case .powerMeter:
            PowerMeterView()
                .environmentObject(api)
        case .targetPower:
            TargetPowerView()
                .environmentObject(api)
        case .appEnergy:
            AppEnergyView()
                .environmentObject(api)
        case .system:
            SystemView()
                .environmentObject(api)
        }
    }

    // MARK: - Connexion & application

    private var connectionCard: some View {
        KixouCard(title: "Connexion", icon: "network",
                  badge: api.isConnected ? "En ligne" : "Hors ligne",
                  badgeTone: api.isConnected ? .green : .red) {
            Button {
                KixouHaptics.tap()
                showSettings = true
            } label: {
                KixouLinkRow(title: "Serveur et sécurité",
                             subtitle: api.baseURL,
                             icon: "lock.shield",
                             tone: .cyan)
            }
            .buttonStyle(KixouPressStyle())

            Hairline()

            HStack(spacing: 8) {
                Image(systemName: api.useHTTPS ? "lock.fill" : "exclamationmark.triangle")
                    .font(.system(size: 11))
                    .foregroundStyle(api.useHTTPS ? KixouTheme.green : KixouTheme.orange)
                Text(api.useHTTPS ? "Transport chiffré (HTTPS)" : "Transport HTTP : le jeton circule en clair sur le LAN.")
                    .font(.system(size: 11))
                    .foregroundStyle(api.useHTTPS ? KixouTheme.muted : KixouTheme.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var aboutCard: some View {
        KixouCard(title: "Application", icon: "info.circle") {
            HStack {
                Text("Version")
                    .font(.system(size: 13))
                    .foregroundStyle(KixouTheme.secondary)
                Spacer()
                Text("v" + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "4.1")
                     + " (" + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") + ")")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(KixouTheme.accent)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 24)
                    .background(Capsule().fill(KixouTheme.accent.opacity(0.12)))
            }
            Text("Kixou Control Center · pilotage local du PC et de l'iPhone depuis l'iPhone et l'iPad.")
                .font(.system(size: 11))
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
