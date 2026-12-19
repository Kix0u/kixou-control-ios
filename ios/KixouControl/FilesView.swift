import SwiftUI
import UIKit
import Foundation
import UniformTypeIdentifiers
import QuickLook

struct FilesView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var showImporter = false
    @State private var fileToDelete: String?
    @State private var showDeleteConfirm = false
    @State private var shareLink: FileShareLink?
    @State private var didLoad = false
    @State private var previewURL: URL?
    @State private var renameTarget: String?
    @State private var renameText = ""
    @State private var showRename = false
    @State private var executeTarget: String?
    @State private var showExecuteConfirm = false

    var body: some View {
        List {
            storageSection
            uploadSection
            filesSection
            clipboardSection
        }
        .navigationTitle("Fichiers")
        .navigationBarTitleDisplayMode(.large)
        .refreshable { await api.fetchDropzone() }
        .task {
            if !didLoad {
                didLoad = true
                await api.fetchDropzone()
            }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.item],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                Task { await api.uploadDropzoneFiles(urls) }
            }
        }
        .confirmationDialog("Supprimer ce fichier ?",
                            isPresented: $showDeleteConfirm,
                            titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) {
                if let name = fileToDelete {
                    Task { await api.deleteDropzoneFile(name) }
                }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text(fileToDelete ?? "")
        }
        .confirmationDialog("Exécuter ce fichier sur le PC ?",
                            isPresented: $showExecuteConfirm,
                            titleVisibility: .visible) {
            Button("Exécuter", role: .destructive) {
                if let name = executeTarget {
                    Task { await api.executeDropzoneFile(name) }
                }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("\(executeTarget ?? "")\nLe fichier sera lancé avec les droits du serveur Kixou.")
        }
        .alert("Renommer le fichier", isPresented: $showRename) {
            TextField("Nouveau nom", text: $renameText)
            Button("Renommer") {
                if let target = renameTarget {
                    let newName = renameText
                    Task { _ = await api.renameDropzoneFile(target, to: newName) }
                }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text(renameTarget ?? "")
        }
        .sheet(item: $shareLink) { link in
            FileShareSheet(link: link)
        }
        .quickLookPreview($previewURL)
    }

    // MARK: - Disk guard

    private var storageSection: some View {
        let guardInfo = api.diskGuard
        let used = guardInfo?.usedPct ?? 0
        let canUpload = guardInfo?.canUpload ?? true
        let barTint = used > 90 ? KixouTheme.red : (used > 75 ? KixouTheme.orange : KixouTheme.green)
        return Section {
            MetricRow(label: "Espace libre",
                      value: "\(Fmt.number(guardInfo?.freeGb, digits: 1)) Go",
                      tone: canUpload ? .green : .red)
            MetricRow(label: "Espace total",
                      value: "\(Fmt.number(guardInfo?.totalGb, digits: 0)) Go")
            MetricRow(label: "Seuil d'alerte",
                      value: "\(Fmt.number(guardInfo?.thresholdGb, digits: 1)) Go")
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: min(max(used, 0), 100), total: 100)
                    .tint(barTint)
                Text(canUpload
                     ? "Uploads autorisés · \(Fmt.number(used, digits: 0)) % utilisé"
                     : "Uploads bloqués — libérez de l'espace sur le PC")
                    .font(.footnote)
                    .foregroundStyle(canUpload ? KixouTheme.secondary : KixouTheme.red)
            }
        } header: {
            HStack {
                Text("Garde disque")
                Spacer()
                TechBadge(text: canUpload ? "SAFE" : "FULL", tone: canUpload ? .green : .red)
            }
        }
    }

    // MARK: - Upload

    private var uploadSection: some View {
        let canUpload = api.diskGuard?.canUpload ?? true
        return Section {
            Button {
                showImporter = true
            } label: {
                Label("Choisir un fichier", systemImage: "icloud.and.arrow.up")
            }
            .disabled(!canUpload)

            if api.isUploading {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(api.uploadedFileName ?? "Envoi…")
                            .font(.subheadline)
                            .lineLimit(1)
                        Spacer()
                        Text("\(Int(api.uploadProgress * 100)) %")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: api.uploadProgress)
                }
            }

            Button {
                Task { await api.openDropzoneFolder() }
            } label: {
                Label("Ouvrir le dossier sur le PC", systemImage: "folder")
            }
            Button {
                Task { await api.fetchDropzone() }
            } label: {
                Label("Actualiser la liste", systemImage: "arrow.clockwise")
            }
        } header: {
            HStack {
                Text("Envoyer vers le PC")
                Spacer()
                TechBadge(text: api.isUploading ? "ENVOI" : "DROPZONE",
                          tone: api.isUploading ? .orange : .purple)
            }
        } footer: {
            Text(canUpload
                 ? "Le fichier arrive dans le Dropzone du PC."
                 : "Les envois sont bloqués tant que le disque du PC est plein.")
        }
    }

    // MARK: - Files

    private var filesSection: some View {
        Section {
            if api.dropzoneFiles.isEmpty {
                EmptyStateRow(text: "Le Dropzone est vide.")
            } else {
                ForEach(api.dropzoneFiles) { file in
                    fileRow(file)
                }
            }
        } header: {
            HStack {
                Text("Fichiers du Dropzone")
                Spacer()
                Text("\(api.dropzoneFiles.count)")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func fileRow(_ file: DropzoneFile) -> some View {
        let name = file.filename ?? file.name
        let nameToDelete = name
        return HStack(spacing: 12) {
            Image(systemName: fileIcon(name))
                .font(.body)
                .foregroundStyle(KixouTheme.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.displayName)
                    .font(.body)
                    .lineLimit(1)
                Text("\(file.displaySize) · \(file.displayDate)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Menu {
                Button {
                    Task { previewURL = await api.previewDropzoneFile(name) }
                } label: {
                    Label("Aperçu QuickLook", systemImage: "eye")
                }
                Button {
                    Task { await api.downloadDropzoneFile(name) }
                } label: {
                    Label("Télécharger sur l'iPhone", systemImage: "arrow.down.circle")
                }
                Button {
                    Task { await api.openDropzoneFile(name) }
                } label: {
                    Label("Ouvrir sur le PC", systemImage: "play.rectangle")
                }
                Button {
                    Task { shareLink = await api.createDropzoneShare(name) }
                } label: {
                    Label("Partager", systemImage: "square.and.arrow.up")
                }
                Divider()
                Button {
                    renameTarget = name
                    renameText = name
                    showRename = true
                } label: {
                    Label("Renommer", systemImage: "pencil")
                }
                Button {
                    executeTarget = name
                    showExecuteConfirm = true
                } label: {
                    Label("Exécuter sur le PC", systemImage: "bolt.fill")
                }
                Divider()
                Button(role: .destructive) {
                    fileToDelete = name
                    showDeleteConfirm = true
                } label: {
                    Label("Supprimer", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Actions pour \(file.displayName)")
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                fileToDelete = nameToDelete
                showDeleteConfirm = true
            } label: {
                Label("Supprimer", systemImage: "trash")
            }
            Button {
                Task { await api.downloadDropzoneFile(name) }
            } label: {
                Label("Télécharger", systemImage: "arrow.down.circle")
            }
        }
    }

    private func fileIcon(_ name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "gif", "webp", "heic": return "photo.fill"
        case "mp4", "mov", "mkv", "avi", "webm": return "film.fill"
        case "mp3", "wav", "flac", "m4a": return "music.note"
        case "zip", "rar", "7z", "tar", "gz": return "archivebox.fill"
        case "pdf": return "doc.richtext.fill"
        case "exe", "msi", "bat", "ps1": return "gearshape.2.fill"
        case "txt", "md", "log", "json", "csv": return "doc.text.fill"
        default: return "doc.fill"
        }
    }

    // MARK: - Clipboard

    private var clipboardSection: some View {
        Section {
            TextEditor(text: $api.clipboardText)
                .font(.system(.footnote, design: .monospaced))
                .frame(minHeight: 110)
                .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))

            HStack(spacing: 8) {
                Button {
                    Task { await api.fetchClipboard() }
                } label: {
                    Label("Lire le PC", systemImage: "arrow.down.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    Task { await api.pushClipboard(api.clipboardText) }
                } label: {
                    Label("Copier dans Windows", systemImage: "arrow.up.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }

            HStack(spacing: 8) {
                Button {
                    if let text = UIPasteboard.general.string {
                        api.clipboardText = text
                        api.showToast("Collé depuis l'iPhone", tone: .info)
                    }
                } label: {
                    Label("Coller", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    UIPasteboard.general.string = api.clipboardText
                    api.showToast("Copié sur l'iPhone", tone: .info)
                } label: {
                    Label("Copier", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer(minLength: 0)
            }
        } header: {
            HStack {
                Text("Presse-papiers partagé")
                Spacer()
                TechBadge(text: "SYNC", tone: .purple)
            }
        }
    }
}
