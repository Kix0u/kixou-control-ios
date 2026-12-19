import SwiftUI
import UniformTypeIdentifiers

/// PosterBoard wallpapers: import .tendies packs, select up to 15 wallpapers,
/// apply to the PosterBoard container, reset descriptor folders, Clear
/// Collections and open PosterBoard. Adapted from Erosion (GPL-3.0).
struct PosterBoardTweaksView: View {
    @EnvironmentObject private var poster: PosterBoardTweaksStore
    @EnvironmentObject private var locator: ContainerLocator
    @State private var showImporter = false
    @State private var showAppliedAlert = false
    @State private var pendingDelete: TendiesPack?
    @State private var pendingResetAll = false
    @State private var pendingClearCollections = false
    @State private var pendingClearImports = false

    private var enabledCount: Int { poster.enabledDescriptorCount }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                containerCard
                if poster.packs.isEmpty {
                    KixouCard {
                        VStack(spacing: 12) {
                            EmptyStateRow(text: "Aucun paquet .tendies importé.\nImporte un paquet pour appliquer des wallpapers personnalisés.")
                            ActionButton(title: "Importer un .tendies", icon: "square.and.arrow.down", tone: .purple) {
                                showImporter = true
                            }
                        }
                    }
                } else {
                    KixouCard(title: "Paquets importés", icon: "photo.stack",
                              badge: "\(poster.packs.count) PAQUET\(poster.packs.count > 1 ? "S" : "")", badgeTone: .purple) {
                        VStack(spacing: 10) {
                            ForEach($poster.packs) { $pack in
                                packRow(pack: $pack)
                            }
                        }
                    }
                }
                actionsCard
                Text("Clear Collections réapplique la langue système actuelle via IPSettingsUtilities pour que PosterBoard reconstruise ses collections. Si un wallpaper n'apparaît pas, fais Clear Collections puis réapplique. Réinitialiser supprime les descriptors des trois dossiers (Collections, Mercury, Photos).")
                    .font(.system(size: 11.5))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, KixouSpace.page)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(KixouBackground())
        .navigationTitle("Wallpapers")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result {
                Task { await poster.importTendies(from: url) }
            }
        }
        .kitAlert("PosterBoard", message: $poster.message)
        .alert("Wallpapers appliqués", isPresented: $showAppliedAlert) {
            Button("Plus tard", role: .cancel) {}
            Button("Ouvrir PosterBoard") { poster.openPosterBoard() }
        } message: {
            Text("PosterBoard va s'ouvrir. Force sa fermeture depuis le sélecteur d'apps s'il ne se met pas à jour. Si aucun wallpaper n'apparaît, fais Clear Collections puis réapplique.")
        }
        .alert("Supprimer ce paquet ?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        )) {
            Button("Annuler", role: .cancel) { pendingDelete = nil }
            Button("Supprimer", role: .destructive) {
                if let pack = pendingDelete { poster.deletePack(pack) }
                pendingDelete = nil
            }
        } message: {
            Text("Le paquet importé est supprimé de l'app. Les wallpapers déjà appliqués restent sur l'appareil.")
        }
        .alert("Réinitialiser les wallpapers ?", isPresented: $pendingResetAll) {
            Button("Annuler", role: .cancel) {}
            Button("Réinitialiser", role: .destructive) {
                Task { await poster.resetAllWallpapers(pbContainerPath: locator.posterContainerPath) }
            }
        } message: {
            Text("Les descriptors des dossiers Collections, Mercury et Photos sont supprimés du conteneur PosterBoard. Rouvre PosterBoard ou fais un respring.")
        }
        .alert("Clear Collections ?", isPresented: $pendingClearCollections) {
            Button("Annuler", role: .cancel) {}
            Button("Clear Collections", role: .destructive) { poster.clearCollections() }
        } message: {
            Text("La langue système actuelle est réappliquée pour que PosterBoard reconstruise ses collections. L'écran peut se rafraîchir brièvement.")
        }
        .alert("Vider les imports ?", isPresented: $pendingClearImports) {
            Button("Annuler", role: .cancel) {}
            Button("Vider", role: .destructive) { poster.clearImports() }
        } message: {
            Text("Tous les paquets importés dans l'app sont supprimés. Les wallpapers déjà appliqués ne changent pas.")
        }
        .task {
            if locator.pbHash.isEmpty && !locator.isFetching { await locator.refresh() }
        }
    }

    private var containerCard: some View {
        KixouCard(title: "Conteneur PosterBoard", icon: "shippingbox",
                  badge: locator.pbHash.isEmpty ? "INTROUVABLE" : "PRÊT",
                  badgeTone: locator.pbHash.isEmpty ? .red : .green) {
            VStack(alignment: .leading, spacing: 10) {
                KITInfoRow(label: "Hash", value: locator.pbHash.isEmpty ? "—" : locator.pbHash)
                if let note = locator.note {
                    Text(note)
                        .font(.system(size: 11.5))
                        .foregroundStyle(KixouTheme.muted)
                }
                HStack(spacing: 8) {
                    ActionButton(title: locator.isFetching ? "Recherche…" : "Rechercher", icon: "magnifyingglass",
                                 tone: .cyan, compact: true) {
                        Task {
                            await locator.refresh()
                            if let last = locator.note {
                                poster.message = last
                            }
                        }
                    }
                    .disabled(locator.isFetching)
                    MiniButton(title: "Ouvrir PosterBoard", icon: "arrow.up.right.square", tone: .purple) {
                        poster.openPosterBoard()
                    }
                }
                if locator.isFetching { ProgressView().tint(KixouTheme.accent) }
            }
        }
    }

    private func toggle(_ pack: Binding<TendiesPack>) {
        var value = pack.wrappedValue
        if value.isOn {
            value.isOn = false
            pack.wrappedValue = value
            return
        }
        let already = poster.packs.filter(\.isOn).reduce(0) { $0 + $1.descrNames.count }
        let total = already + value.descrNames.count
        if total > 15 {
            poster.message = "Maximum 15 wallpapers à la fois (\(total) demandés). Décoche un autre paquet avant d'activer celui-ci."
            return
        }
        if total > 5 {
            poster.message = "Plus de 5 wallpapers sélectionnés : certains peuvent ne pas s'afficher correctement. Tu peux quand même appliquer."
        }
        value.isOn = true
        pack.wrappedValue = value
    }

    private func packRow(pack: Binding<TendiesPack>) -> some View {
        let value = pack.wrappedValue
        return HStack(alignment: .center, spacing: 10) {
            Button {
                KixouHaptics.tap()
                toggle(pack)
            } label: {
                HStack(spacing: 12) {
                    KixouIconTile(icon: value.target == .photos ? "play.rectangle" : (value.target == .mercury ? "sparkles" : "photo"),
                                  tone: value.isOn ? .purple : .neutral, size: 34)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(value.name)
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(KixouTheme.text)
                            .lineLimit(1)
                        Text("\(value.descrNames.count) wallpaper\(value.descrNames.count > 1 ? "s" : "") · \(value.target.title)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(KixouTheme.muted)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: value.isOn ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(value.isOn ? KixouTheme.accent : KixouTheme.muted.opacity(0.6))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(KixouPressStyle())
            Menu {
                Button(role: .destructive) {
                    pendingDelete = value
                } label: { Label("Supprimer le paquet", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(KixouTheme.secondary)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.white.opacity(0.06)))
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(value.isOn ? KixouTheme.purple.opacity(0.10) : KixouTheme.cardRaised.opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(value.isOn ? KixouTheme.purple.opacity(0.4) : KixouTheme.stroke, lineWidth: 1)
        )
    }

    private var actionsCard: some View {
        KixouCard(title: "Actions", icon: "play.circle",
                  badge: enabledCount > 0 ? "\(enabledCount) / 15" : nil,
                  badgeTone: enabledCount > 5 ? .orange : .purple) {
            VStack(alignment: .leading, spacing: 10) {
                if enabledCount > 0 {
                    Text("\(enabledCount) wallpaper\(enabledCount > 1 ? "s" : "") sélectionné\(enabledCount > 1 ? "s" : ""). L'application copie les descriptors dans le conteneur PosterBoard.")
                        .font(.system(size: 12))
                        .foregroundStyle(KixouTheme.secondary)
                }
                ActionButton(title: poster.isBusy ? "Traitement…" : "Appliquer les wallpapers", icon: "checkmark.circle.fill",
                             tone: .green) {
                    KixouHaptics.tap()
                    Task {
                        let ok = await poster.apply(poster.packs.filter(\.isOn),
                                                    pbContainerPath: locator.posterContainerPath)
                        if ok { showAppliedAlert = true }
                    }
                }
                .disabled(enabledCount == 0 || poster.isBusy || locator.pbHash.isEmpty)
                if locator.pbHash.isEmpty {
                    KITNotice(text: "Lance la recherche du conteneur avant d'appliquer.", tone: .yellow, icon: "info.circle.fill")
                }
                HStack(spacing: 8) {
                    MiniButton(title: "Importer", icon: "square.and.arrow.down", tone: .purple) { showImporter = true }
                    MiniButton(title: "Clear Collections", icon: "arrow.clockwise.circle", tone: .orange) {
                        pendingClearCollections = true
                    }
                    MiniButton(title: "Réinitialiser", icon: "trash", tone: .red) {
                        pendingResetAll = true
                    }
                    .disabled(locator.pbHash.isEmpty || poster.isBusy)
                }
                HStack(spacing: 8) {
                    MiniButton(title: "Vider les imports", icon: "xmark.bin", tone: .red) {
                        pendingClearImports = true
                    }
                    .disabled(poster.packs.isEmpty)
                    Spacer(minLength: 0)
                }
                if poster.isBusy { ProgressView().tint(KixouTheme.accent) }
            }
        }
    }
}
