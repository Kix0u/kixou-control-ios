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
        List {
            if files.currentPath.isEmpty {
                rootsView
            } else {
                locationSection
                if !files.favorites.isEmpty { favoritesSection }
                contentSection
            }
        }
        .navigationTitle(T("Fichiers"))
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
        .kitAlert(T("Fichiers"), message: $files.message)
        .alert(T("Aller au dossier"), isPresented: $showGoTo) {
            TextField("/var/mobile/...", text: $goToPath)
            Button(T("Annuler"), role: .cancel) {}
            Button(T("Ouvrir")) {
                let path = goToPath
                Task { await files.open(path) }
            }
        } message: {
            Text(T("Saisissez un chemin absolu. L'accès est demandé avec worse_query si nécessaire."))
        }
        .alert(T("Nouveau dossier"), isPresented: $showNewFolder) {
            TextField(T("Nom du dossier"), text: $newFolderName)
            Button(T("Annuler"), role: .cancel) {}
            Button(T("Créer")) {
                let name = newFolderName
                Task { await files.createFolder(named: name) }
            }
        } message: {
            Text(T("Le dossier est créé dans %@.", String(describing: files.currentPath)))
        }
        .alert(T("Renommer"), isPresented: Binding(
            get: { pendingRename != nil }, set: { if !$0 { pendingRename = nil } }
        )) {
            TextField(T("Nouveau nom"), text: $renameText)
            Button(T("Annuler"), role: .cancel) { pendingRename = nil }
            Button(T("Renommer")) {
                if let item = pendingRename {
                    let name = renameText
                    Task { await files.rename(item, to: name) }
                }
                pendingRename = nil
            }
        } message: {
            Text(T("Nouveau nom pour %@.", String(describing: pendingRename?.name ?? "")))
        }
        .alert(T("Supprimer cet élément ?"), isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        )) {
            Button(T("Annuler"), role: .cancel) { pendingDelete = nil }
            Button(T("Supprimer"), role: .destructive) {
                if let item = pendingDelete { Task { _ = await files.delete(item) } }
                pendingDelete = nil
            }
        } message: {
            Text(pendingDelete.map { T("%@ sera supprimé définitivement. Cette action est irréversible.", String(describing: $0.name)) } ?? "")
        }
    }

    // MARK: - Roots / favorites

    @ViewBuilder
    private var rootsView: some View {
        Section("Racines") {
            ForEach(KitRoot.all) { root in
                Button {
                    Task { await files.open(root.path) }
                } label: {
                    KixouLinkRow(title: root.name, subtitle: root.path, icon: root.icon, tone: .cyan)
                }
                .buttonStyle(.plain)
            }
        }
        if !files.favorites.isEmpty {
            Section("Favoris") {
                ForEach(files.favorites) { favorite in
                    Button {
                        Task { await files.open(favorite.path) }
                    } label: {
                        KixouLinkRow(title: favorite.name, subtitle: favorite.path, icon: "star.fill", tone: .yellow)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        Section {
            Text(T("Les dossiers protégés sont ouverts avec worse_query (extension de sandbox). Les listes des groupes système et des conteneurs peuvent utiliser pathleak : règle l'intensité (inode max) dans l'onglet Tweaks → Conteneurs."))
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                goToPath = ""
                showGoTo = true
            } label: {
                Label(T("Aller à un dossier"), systemImage: "arrow.right.to.line")
            }
        } header: {
            Text(T("Accès"))
        }
    }

    private var favoritesSection: some View {
        Section("Favoris") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(files.favorites) { favorite in
                        Button {
                            Task { await files.open(favorite.path) }
                        } label: {
                            Label(favorite.name, systemImage: "star.fill")
                                .font(.subheadline)
                                .lineLimit(1)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    // MARK: - Location

    private var locationSection: some View {
        Section {
            Text(files.currentPath)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(KixouTheme.text)
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let parent = files.parentPath {
                        Button {
                            Task { await files.open(parent) }
                        } label: {
                            Label(T("Retour"), systemImage: "chevron.left")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Button {
                        files.currentPath = ""
                        files.items = []
                    } label: {
                        Label("Racines", systemImage: "internaldrive")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button {
                        files.toggleFavorite(path: files.currentPath,
                                             name: URL(fileURLWithPath: files.currentPath).lastPathComponent.isEmpty
                                                ? files.currentPath
                                                : URL(fileURLWithPath: files.currentPath).lastPathComponent)
                    } label: {
                        Label(files.isFavorite(files.currentPath) ? T("Retirer le favori") : "Favori",
                              systemImage: files.isFavorite(files.currentPath) ? "star.slash" : "star")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button {
                        goToPath = files.currentPath
                        showGoTo = true
                    } label: {
                        Label(T("Aller à"), systemImage: "arrow.right.to.line")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button {
                        newFolderName = ""
                        showNewFolder = true
                    } label: {
                        Label(T("Nouveau dossier"), systemImage: "folder.badge.plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button {
                        showImporter = true
                    } label: {
                        Label(T("Importer"), systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button {
                        Task { await files.reload() }
                    } label: {
                        Label(T("Rafraîchir"), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        } header: {
            HStack(spacing: 6) {
                Text(T("Dossier actuel"))
                if files.isFavorite(files.currentPath) {
                    Spacer(minLength: 4)
                    TechBadge(text: "FAVORI", tone: .yellow)
                }
            }
        }
    }

    // MARK: - Items

    @ViewBuilder
    private var contentSection: some View {
        Section {
            if files.isBusy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(T("Lecture…"))
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.secondary)
                }
            } else if files.items.isEmpty {
                EmptyStateRow(text: T("Dossier vide ou illisible. Vérifiez l'accès ou augmentez l'intensité pathleak."))
            } else {
                ForEach(files.items) { item in
                    itemRow(item)
                }
            }
        } header: {
            Text(T("Contenu (%@ élément%@)", String(describing: files.items.count), String(describing: files.items.count > 1 ? "s" : "")))
        }
    }

    private func subtitle(_ item: KitFileItem) -> String {
        var parts: [String] = []
        if item.isSymlink { parts.append("lien") }
        if item.isDirectory { parts.append(T("dossier")) } else { parts.append(KITFormat.bytes(item.size)) }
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
            files.message = T("Aperçu non disponible pour %@. Utilisez le menu pour exporter, renommer ou supprimer.", String(describing: item.name))
        }
    }

    private func itemRow(_ item: KitFileItem) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                primaryAction(item)
            } label: {
                HStack(spacing: 12) {
                    KixouIconTile(icon: item.icon, tone: item.isDirectory ? .cyan : (item.isPlist ? .purple : .neutral), size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.body)
                            .foregroundStyle(KixouTheme.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(subtitle(item))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(KixouTheme.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
                if item.isDirectory {
                    Button { Task { await files.open(item.path) } } label: { Label(T("Ouvrir"), systemImage: "folder") }
                } else if item.isText || item.isPlist {
                    Button { openEditor(item) } label: { Label(T("Éditer"), systemImage: "pencil") }
                }
                if item.ext == "zip" {
                    Button { Task { await files.extractZip(item) } } label: { Label(T("Extraire le ZIP"), systemImage: "doc.zipper") }
                }
                if !item.isDirectory {
                    Button {
                        Task {
                            if let export = await files.export(item) { exportItem = export }
                        }
                    } label: { Label(T("Exporter"), systemImage: "square.and.arrow.up") }
                }
                Button {
                    renameText = item.name
                    pendingRename = item
                } label: { Label(T("Renommer"), systemImage: "pencil") }
                Button {
                    files.toggleFavorite(path: item.path, name: item.name)
                } label: {
                    Label(files.isFavorite(item.path) ? T("Retirer des favoris") : T("Ajouter aux favoris"),
                          systemImage: files.isFavorite(item.path) ? "star.slash" : "star")
                }
                Divider()
                Button(role: .destructive) {
                    pendingDelete = item
                } label: { Label(T("Supprimer"), systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body)
                    .foregroundStyle(KixouTheme.accent)
            }
            .accessibilityLabel(T("Actions pour %@", String(describing: item.name)))
        }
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
                    KITNotice(text: T("Édition XML du plist. Le plist est validé avant écriture ; en cas d'erreur, rien n'est enregistré."),
                              tone: .yellow, icon: "info.circle.fill")
                }
                TextEditor(text: $text)
                    .font(.system(.footnote, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text("\(item.path) · \(KITFormat.bytes(Data(text.utf8).count))")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(KixouTheme.secondary)
                    .lineLimit(2)
                if saving {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(T("Enregistrement…"))
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
            }
            .padding(16)
            .background(KixouBackground())
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(T("Annuler")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(T("Enregistrer")) {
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
                    .fontWeight(.semibold)
                    .disabled(saving)
                }
            }
        }
        .presentationDetents([.large])
    }
}
