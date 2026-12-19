import SwiftUI
import UniformTypeIdentifiers

/// File browser: roots, favorites, go-to folder, import, export, rename,
/// delete, plist (XML) and text editing, ZIP extraction.
struct FileBrowserTweaksView: View {
    @EnvironmentObject private var files: FileBrowserStore
    @State private var showImporter = false
    @State private var exportItem: KITExport?
    @State private var editing: KitFileItem?
    @State private var editorText = ""
    @State private var pendingDelete: KitFileItem?
    @State private var pendingRename: KitFileItem?
    @State private var renameText = ""
    @State private var showGoTo = false
    @State private var goToPath = ""
    @State private var showNewFolder = false
    @State private var newFolderName = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                if files.currentPath.isEmpty {
                    rootsView
                } else {
                    locationCard
                    if !files.favorites.isEmpty { favoritesStrip }
                    contentView
                }
            }
            .padding(.horizontal, KixouSpace.page)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(KixouBackground())
        .navigationTitle("Fichiers")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result {
                Task { await files.importFile(from: url) }
            }
        }
        .sheet(item: $exportItem) { item in
            ShareSheet(items: [item.url])
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $editing) { item in
            FileTextEditorSheet(item: item, initialText: editorText) { newText in
                await files.writeText(newText, to: item)
            }
        }
        .kitAlert("Fichiers", message: $files.message)
        .alert("Aller au dossier", isPresented: $showGoTo) {
            TextField("/var/mobile/...", text: $goToPath)
            Button("Annuler", role: .cancel) {}
            Button("Ouvrir") {
                let path = goToPath
                Task { await files.open(path) }
            }
        } message: {
            Text("Saisis un chemin absolu. L'accès est demandé avec worse_query si nécessaire.")
        }
        .alert("Nouveau dossier", isPresented: $showNewFolder) {
            TextField("Nom du dossier", text: $newFolderName)
            Button("Annuler", role: .cancel) {}
            Button("Créer") {
                let name = newFolderName
                Task { await files.createFolder(named: name) }
            }
        } message: {
            Text("Le dossier est créé dans \(files.currentPath).")
        }
        .alert("Renommer", isPresented: Binding(
            get: { pendingRename != nil }, set: { if !$0 { pendingRename = nil } }
        )) {
            TextField("Nouveau nom", text: $renameText)
            Button("Annuler", role: .cancel) { pendingRename = nil }
            Button("Renommer") {
                if let item = pendingRename {
                    let name = renameText
                    Task { await files.rename(item, to: name) }
                }
                pendingRename = nil
            }
        } message: {
            Text("Nouveau nom pour \(pendingRename?.name ?? "").")
        }
        .alert("Supprimer cet élément ?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        )) {
            Button("Annuler", role: .cancel) { pendingDelete = nil }
            Button("Supprimer", role: .destructive) {
                if let item = pendingDelete { Task { _ = await files.delete(item) } }
                pendingDelete = nil
            }
        } message: {
            Text(pendingDelete.map { "\($0.name) sera supprimé définitivement. Cette action est irréversible." } ?? "")
        }
    }

    // MARK: - Roots / favorites

    private var rootsView: some View {
        VStack(alignment: .leading, spacing: KixouSpace.section) {
            KixouCard(title: "Racines", icon: "internaldrive", badge: "EXPLORATEUR", badgeTone: .cyan) {
                VStack(spacing: 4) {
                    ForEach(KitRoot.all) { root in
                        Button {
                            Task { await files.open(root.path) }
                        } label: {
                            KixouLinkRow(title: root.name, subtitle: root.path, icon: root.icon, tone: .cyan)
                        }
                        .buttonStyle(KixouPressStyle())
                        if root.id != KitRoot.all.last?.id { Hairline() }
                    }
                }
            }
            if !files.favorites.isEmpty {
                KixouCard(title: "Favoris", icon: "star.fill", badge: "\(files.favorites.count)", badgeTone: .yellow) {
                    VStack(spacing: 4) {
                        ForEach(files.favorites) { favorite in
                            Button {
                                Task { await files.open(favorite.path) }
                            } label: {
                                KixouLinkRow(title: favorite.name, subtitle: favorite.path, icon: "star.fill", tone: .yellow)
                            }
                            .buttonStyle(KixouPressStyle())
                            if favorite.id != files.favorites.last?.id { Hairline() }
                        }
                    }
                }
            }
            KixouCard(title: "Accès", icon: "key.horizontal") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Les dossiers protégés sont ouverts avec worse_query (extension de sandbox). Les listes des groupes système et des conteneurs peuvent utiliser pathleak : règle l'intensité (inode max) dans le hub Tweaks iOS → Conteneurs.")
                        .font(.system(size: 12))
                        .foregroundStyle(KixouTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Stepper(value: $files.maxInode, in: 100_000...15_000_000, step: 500_000) {
                        HStack {
                            Text("Intensité pathleak (inode max)")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(KixouTheme.secondary)
                            Spacer()
                            Text("\(files.maxInode)")
                                .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(KixouTheme.accent)
                        }
                    }
                    ActionButton(title: "Aller à un dossier", icon: "arrow.right.to.line", tone: .cyan, compact: true) {
                        goToPath = ""
                        showGoTo = true
                    }
                }
            }
        }
    }

    private var favoritesStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(files.favorites) { favorite in
                    Button {
                        Task { await files.open(favorite.path) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "star.fill").font(.system(size: 10, weight: .bold))
                            Text(favorite.name)
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background(Capsule().fill(KixouTheme.yellow.opacity(0.12)))
                        .overlay(Capsule().strokeBorder(KixouTheme.yellow.opacity(0.3), lineWidth: 1))
                        .foregroundStyle(KixouTheme.yellow)
                    }
                    .buttonStyle(KixouPressStyle())
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - Location card

    private var locationCard: some View {
        KixouCard(title: "Dossier actuel", icon: "folder.fill",
                  badge: files.isFavorite(files.currentPath) ? "FAVORI" : nil, badgeTone: .yellow) {
            VStack(alignment: .leading, spacing: 10) {
                Text(files.currentPath)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if let parent = files.parentPath {
                            MiniButton(title: "Retour", icon: "chevron.left") {
                                Task { await files.open(parent) }
                            }
                        }
                        MiniButton(title: "Racines", icon: "internaldrive") {
                            files.currentPath = ""
                            files.items = []
                        }
                        MiniButton(title: "Favori", icon: files.isFavorite(files.currentPath) ? "star.slash" : "star",
                                   tone: files.isFavorite(files.currentPath) ? .yellow : .neutral) {
                            files.toggleFavorite(path: files.currentPath,
                                                 name: URL(fileURLWithPath: files.currentPath).lastPathComponent.isEmpty
                                                    ? files.currentPath
                                                    : URL(fileURLWithPath: files.currentPath).lastPathComponent)
                        }
                        MiniButton(title: "Aller à", icon: "arrow.right.to.line", tone: .cyan) {
                            goToPath = files.currentPath
                            showGoTo = true
                        }
                        MiniButton(title: "Nouveau dossier", icon: "folder.badge.plus", tone: .green) {
                            newFolderName = ""
                            showNewFolder = true
                        }
                        MiniButton(title: "Importer", icon: "square.and.arrow.down", tone: .purple) {
                            showImporter = true
                        }
                        MiniButton(title: "Rafraîchir", icon: "arrow.clockwise") {
                            Task { await files.reload() }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    // MARK: - Items

    private var contentView: some View {
        VStack(alignment: .leading, spacing: 10) {
            if files.isBusy {
                KixouCard { ProgressView().tint(KixouTheme.accent) }
            } else if files.items.isEmpty {
                KixouCard { EmptyStateRow(text: "Dossier vide ou illisible.\nVérifie l'accès ou augmente l'intensité pathleak.") }
            } else {
                ConsoleSectionHeader(title: "Contenu", trailing: "\(files.items.count) élément\(files.items.count > 1 ? "s" : "")")
                LazyVStack(spacing: 8) {
                    ForEach(files.items) { item in
                        itemRow(item)
                    }
                }
            }
        }
    }

    private func subtitle(_ item: KitFileItem) -> String {
        var parts: [String] = []
        if item.isSymlink { parts.append("lien") }
        if item.isDirectory { parts.append("dossier") } else { parts.append(KITFormat.bytes(item.size)) }
        if let date = item.modified { parts.append(KITFormat.shortDate(date)) }
        return parts.joined(separator: " · ")
    }

    private func openEditor(_ item: KitFileItem) {
        Task {
            if let text = await files.readText(item) {
                editorText = text
                editing = item
            }
        }
    }

    private func primaryAction(_ item: KitFileItem) {
        KixouHaptics.tap()
        if item.isDirectory {
            Task { await files.open(item.path) }
        } else if item.isText || item.isPlist {
            openEditor(item)
        } else if item.ext == "zip" {
            Task { await files.extractZip(item) }
        } else {
            files.message = "Aperçu non disponible pour \(item.name). Utilise le menu pour exporter, renommer ou supprimer."
        }
    }

    private func itemRow(_ item: KitFileItem) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                primaryAction(item)
            } label: {
                HStack(spacing: 12) {
                    KixouIconTile(icon: item.icon, tone: item.isDirectory ? .cyan : (item.isPlist ? .purple : .neutral), size: 34)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name)
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(KixouTheme.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(subtitle(item))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(KixouTheme.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(KixouPressStyle())
            Menu {
                if item.isDirectory {
                    Button { Task { await files.open(item.path) } } label: { Label("Ouvrir", systemImage: "folder") }
                } else if item.isText || item.isPlist {
                    Button { openEditor(item) } label: { Label("Éditer", systemImage: "pencil") }
                }
                if item.ext == "zip" {
                    Button { Task { await files.extractZip(item) } } label: { Label("Extraire le ZIP", systemImage: "doc.zipper") }
                }
                if !item.isDirectory {
                    Button {
                        Task {
                            if let export = await files.export(item) { exportItem = export }
                        }
                    } label: { Label("Exporter", systemImage: "square.and.arrow.up") }
                }
                Button {
                    renameText = item.name
                    pendingRename = item
                } label: { Label("Renommer", systemImage: "pencil") }
                Button {
                    files.toggleFavorite(path: item.path, name: item.name)
                } label: {
                    Label(files.isFavorite(item.path) ? "Retirer des favoris" : "Ajouter aux favoris",
                          systemImage: files.isFavorite(item.path) ? "star.slash" : "star")
                }
                Divider()
                Button(role: .destructive) {
                    pendingDelete = item
                } label: { Label("Supprimer", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(KixouTheme.secondary)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.white.opacity(0.06)))
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(KixouTheme.card.opacity(0.85))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(KixouTheme.stroke, lineWidth: 1)
        )
    }
}

/// Text / XML plist editor with validation handled by the store.
struct FileTextEditorSheet: View {
    let item: KitFileItem
    let onSave: (String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var saving = false

    init(item: KitFileItem, initialText: String, onSave: @escaping (String) async -> Bool) {
        self.item = item
        self.onSave = onSave
        _text = State(initialValue: initialText)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                if item.isPlist {
                    KITNotice(text: "Édition XML du plist. Le plist est validé avant écriture ; en cas d'erreur, rien n'est enregistré.",
                              tone: .yellow, icon: "info.circle.fill")
                }
                TextEditor(text: $text)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(KixouTheme.text)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(KixouTheme.cardRaised.opacity(0.85))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(KixouTheme.stroke, lineWidth: 1)
                    )
                Text("\(item.path) · \(KITFormat.bytes(Data(text.utf8).count))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(2)
                if saving { ProgressView().tint(KixouTheme.accent) }
            }
            .padding(16)
            .background(KixouBackground())
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Annuler") { dismiss() }
                        .foregroundStyle(KixouTheme.secondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Enregistrer") {
                        guard !saving else { return }
                        saving = true
                        let newText = text
                        Task {
                            let ok = await onSave(newText)
                            saving = false
                            if ok {
                                KixouHaptics.success()
                                dismiss()
                            } else {
                                KixouHaptics.error()
                            }
                        }
                    }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(saving ? KixouTheme.muted : KixouTheme.accent)
                    .disabled(saving)
                }
            }
        }
        .presentationDetents([.large])
    }
}
