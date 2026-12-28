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
        List {
            containerSection
            if poster.packs.isEmpty {
                Section {
                    EmptyStateRow(text: T("Aucun paquet .tendies importé. Importez un paquet pour appliquer des wallpapers personnalisés."))
                }
            } else {
                Section(T("Paquets importés (%@)", String(describing: poster.packs.count))) {
                    ForEach($poster.packs) { $pack in
                        packRow(pack: $pack)
                    }
                }
            }
            actionsSection
            Section {
                Text(T("Clear Collections reconstruit les collections PosterBoard ; Réinitialiser supprime les descriptors des dossiers Collections, Mercury et Photos."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .navigationTitle("Wallpapers")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result {
                Task { await poster.importTendies(from: url) }
            }
        }
        .kitAlert("PosterBoard", message: $poster.message)
        .alert(T("Wallpapers appliqués"), isPresented: $showAppliedAlert) {
            Button(T("Plus tard"), role: .cancel) {}
            Button(T("Ouvrir PosterBoard")) { poster.openPosterBoard() }
        } message: {
            Text(T("PosterBoard va s'ouvrir. Forcez sa fermeture depuis le sélecteur d'apps s'il ne se met pas à jour. Si aucun wallpaper n'apparaît, faites Clear Collections puis réappliquez."))
        }
        .alert(T("Supprimer ce paquet ?"), isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        )) {
            Button(T("Annuler"), role: .cancel) { pendingDelete = nil }
            Button(T("Supprimer"), role: .destructive) {
                if let pack = pendingDelete { poster.deletePack(pack) }
                pendingDelete = nil
            }
        } message: {
            Text(T("Le paquet importé est supprimé de l'app. Les wallpapers déjà appliqués restent sur l'appareil."))
        }
        .alert(T("Réinitialiser les wallpapers ?"), isPresented: $pendingResetAll) {
            Button(T("Annuler"), role: .cancel) {}
            Button(T("Réinitialiser"), role: .destructive) {
                Task { await poster.resetAllWallpapers(pbContainerPath: locator.posterContainerPath) }
            }
        } message: {
            Text(T("Les descriptors des dossiers Collections, Mercury et Photos sont supprimés du conteneur PosterBoard. Rouvrez PosterBoard ou faites un respring."))
        }
        .alert("Clear Collections ?", isPresented: $pendingClearCollections) {
            Button(T("Annuler"), role: .cancel) {}
            Button("Clear Collections", role: .destructive) { poster.clearCollections() }
        } message: {
            Text(T("La langue système actuelle est réappliquée pour que PosterBoard reconstruise ses collections. L'écran peut se rafraîchir brièvement."))
        }
        .alert(T("Vider les imports ?"), isPresented: $pendingClearImports) {
            Button(T("Annuler"), role: .cancel) {}
            Button(T("Vider"), role: .destructive) { poster.clearImports() }
        } message: {
            Text(T("Tous les paquets importés dans l'app sont supprimés. Les wallpapers déjà appliqués ne changent pas."))
        }
        .task {
            if locator.pbHash.isEmpty && !locator.isFetching { await locator.refresh() }
        }
    }

    private var containerSection: some View {
        Section {
            KITInfoRow(label: "Hash", value: locator.pbHash.isEmpty ? "—" : locator.pbHash)
            if let note = locator.note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
            }
            Button {
                Task {
                    await locator.refresh()
                    if let last = locator.note {
                        poster.message = last
                    }
                }
            } label: {
                Label(T("Rechercher le conteneur"), systemImage: "magnifyingglass")
            }
            .disabled(locator.isFetching)
            Button {
                poster.openPosterBoard()
            } label: {
                Label(T("Ouvrir PosterBoard"), systemImage: "arrow.up.right.square")
            }
            if locator.isFetching {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(T("Recherche…"))
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
        } header: {
            HStack(spacing: 6) {
                Text(T("Conteneur PosterBoard"))
                Spacer(minLength: 4)
                TechBadge(text: locator.pbHash.isEmpty ? T("INTROUVABLE") : T("PRÊT"),
                          tone: locator.pbHash.isEmpty ? .red : .green)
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
            poster.message = T("Maximum 15 wallpapers à la fois (%@ demandés). Décochez un autre paquet avant d'activer celui-ci.", String(describing: total))
            return
        }
        if total > 5 {
            poster.message = T("Plus de 5 wallpapers sélectionnés : certains peuvent ne pas s'afficher correctement. Vous pouvez quand même appliquer.")
        }
        value.isOn = true
        pack.wrappedValue = value
    }

    @ViewBuilder
    private func packRow(pack: Binding<TendiesPack>) -> some View {
        let value = pack.wrappedValue
        HStack(alignment: .center, spacing: 8) {
            Button {
                KixouHaptics.tap()
                toggle(pack)
            } label: {
                HStack(spacing: 12) {
                    KixouIconTile(icon: value.target == .photos ? "play.rectangle" : (value.target == .mercury ? "sparkles" : "photo"),
                                  tone: value.isOn ? .purple : .neutral, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(value.name)
                            .font(.body)
                            .foregroundStyle(KixouTheme.text)
                            .lineLimit(1)
                        Text("\(value.descrNames.count) wallpaper\(value.descrNames.count > 1 ? "s" : "") · \(value.target.title)")
                            .font(.caption)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: value.isOn ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(value.isOn ? KixouTheme.accent : KixouTheme.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
                Button(role: .destructive) {
                    pendingDelete = value
                } label: { Label(T("Supprimer le paquet"), systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body)
                    .foregroundStyle(KixouTheme.accent)
            }
            .accessibilityLabel(T("Actions du paquet %@", String(describing: value.name)))
        }
    }

    private var actionsSection: some View {
        Section {
            Button {
                KixouHaptics.tap()
                Task {
                    let ok = await poster.apply(poster.packs.filter(\.isOn),
                                                pbContainerPath: locator.posterContainerPath)
                    if ok { showAppliedAlert = true }
                }
            } label: {
                Label(T("Appliquer les wallpapers"), systemImage: "checkmark.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(KixouTheme.green)
            .disabled(enabledCount == 0 || poster.isBusy || locator.pbHash.isEmpty)
            if locator.pbHash.isEmpty {
                KITNotice(text: T("Lancez la recherche du conteneur avant d'appliquer."), tone: .yellow, icon: "info.circle.fill")
            }
            Button {
                showImporter = true
            } label: {
                Label(T("Importer un paquet"), systemImage: "square.and.arrow.down")
            }
            Button {
                pendingClearCollections = true
            } label: {
                Label("Clear Collections", systemImage: "arrow.clockwise")
            }
            Button(role: .destructive) {
                pendingResetAll = true
            } label: {
                Label(T("Réinitialiser les wallpapers"), systemImage: "trash")
            }
            .disabled(locator.pbHash.isEmpty || poster.isBusy)
            Button(role: .destructive) {
                pendingClearImports = true
            } label: {
                Label(T("Vider les imports"), systemImage: "xmark.bin")
            }
            .disabled(poster.packs.isEmpty)
            if poster.isBusy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(T("Traitement…"))
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
        } header: {
            HStack(spacing: 6) {
                Text("Actions")
                if enabledCount > 0 {
                    Spacer(minLength: 4)
                    TechBadge(text: "\(enabledCount) / 15", tone: enabledCount > 5 ? .orange : .purple)
                }
            }
        } footer: {
            Text(T("L'application copie les descriptors sélectionnés dans le conteneur PosterBoard."))
        }
    }
}
