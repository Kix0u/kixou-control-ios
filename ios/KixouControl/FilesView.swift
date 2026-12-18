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
        ScrollView {
            VStack(spacing: 16) {
                guardCard
                uploadCard
                filesCard
                clipboardCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
        .navigationTitle("Fichiers")
        .navigationBarTitleDisplayMode(.inline)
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

    private var guardCard: some View {
        let guardInfo = api.diskGuard
        let used = guardInfo?.usedPct ?? 0
        let canUpload = guardInfo?.canUpload ?? true
        return KixouCard(title: "Garde disque", icon: "internaldrive",
                         badge: canUpload ? "SAFE" : "FULL",
                         badgeTone: canUpload ? .green : .red) {
            HStack(spacing: 10) {
                KpiCard(label: "Libre", value: Fmt.number(guardInfo?.freeGb, digits: 1),
                        unit: "Go", detail: "Seuil \(Fmt.number(guardInfo?.thresholdGb, digits: 1)) Go",
                        icon: "internaldrive.fill", tone: canUpload ? .green : .red)
                KpiCard(label: "Total", value: Fmt.number(guardInfo?.totalGb, digits: 0),
                        unit: "Go", detail: "\(Fmt.number(used, digits: 0)) % utilisé",
                        icon: "externaldrive.fill", tone: .cyan)
            }

            VStack(alignment: .leading, spacing: 5) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(KixouTheme.cardRaised)
                        Capsule()
                            .fill(used > 90 ? KixouTheme.red : used > 75 ? KixouTheme.orange : KixouTheme.green)
                            .frame(width: max(4, geo.size.width * min(max(used, 0), 100) / 100))
                    }
                }
                .frame(height: 7)
                Text(canUpload ? "Uploads autorisés" : "Uploads bloqués — libérez de l'espace sur le PC")
                    .font(.kixou(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(canUpload ? KixouTheme.muted : KixouTheme.red)
            }
        }
    }

    // MARK: - Upload

    private var uploadCard: some View {
        let canUpload = api.diskGuard?.canUpload ?? true
        return KixouCard(title: "Envoyer vers le PC", icon: "arrow.up.doc.fill",
                  badge: api.isUploading ? "UPLOAD" : "DROPZONE",
                  badgeTone: api.isUploading ? .orange : .purple) {
            Button {
                showImporter = true
            } label: {
                VStack(spacing: 7) {
                    Image(systemName: "icloud.and.arrow.up.fill")
                        .font(.kixou(size: 24, weight: .semibold))
                        .foregroundStyle(KixouTheme.purple)
                    Text("Choisir un fichier")
                        .font(.kixou(size: 11.5, weight: .medium, design: .rounded))
                        .foregroundStyle(KixouTheme.text)
                    Text("Le fichier arrive dans le Dropzone du PC")
                        .font(.kixou(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(KixouTheme.muted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(KixouTheme.purple.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                                .foregroundStyle(KixouTheme.purple.opacity(0.4))
                        )
                )
            }
            .buttonStyle(.plain)
            .disabled(!canUpload)
            .opacity(canUpload ? 1 : 0.45)

            if api.isUploading {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(api.uploadedFileName ?? "Envoi…")
                            .font(.kixou(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(KixouTheme.text)
                            .lineLimit(1)
                        Spacer()
                        Text("\(Int(api.uploadProgress * 100)) %")
                            .font(.kixou(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(KixouTheme.purple)
                    }
                    ProgressView(value: api.uploadProgress)
                        .tint(KixouTheme.purple)
                }
            }

            HStack(spacing: 8) {
                ActionButton(title: "Ouvrir le dossier", icon: "folder.fill", tone: .cyan, filled: false) {
                    Task { await api.openDropzoneFolder() }
                }
                ActionButton(title: "Actualiser", icon: "arrow.clockwise", tone: .neutral, filled: false) {
                    Task { await api.fetchDropzone() }
                }
            }
        }
    }

    // MARK: - Files

    private var filesCard: some View {
        KixouCard(title: "Fichiers du Dropzone", icon: "folder.fill",
                  badge: "\(api.dropzoneFiles.count)", badgeTone: .neutral) {
            if api.dropzoneFiles.isEmpty {
                EmptyStateRow(text: "Le Dropzone est vide.")
            } else {
                VStack(spacing: 8) {
                    ForEach(api.dropzoneFiles) { file in
                        fileRow(file)
                    }
                }
            }
        }
    }

    private func fileRow(_ file: DropzoneFile) -> some View {
        let name = file.filename ?? file.name
        return HStack(spacing: 9) {
            Image(systemName: fileIcon(name))
                .font(.kixou(size: 15, weight: .semibold))
                .foregroundStyle(KixouTheme.cyan)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.displayName)
                    .font(.kixou(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(1)
                Text("\(file.displaySize) · \(file.displayDate)")
                    .font(.kixou(size: 8.5, weight: .medium, design: .rounded))
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                Task { await api.downloadDropzoneFile(name) }
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.kixou(size: 15, weight: .semibold))
                    .foregroundStyle(KixouTheme.green)
            }
            .buttonStyle(.plain)
            Menu {
                Button {
                    Task { previewURL = await api.previewDropzoneFile(name) }
                } label: {
                    Label("Aperçu QuickLook", systemImage: "eye")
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
                    .font(.kixou(size: 15, weight: .semibold))
                    .foregroundStyle(KixouTheme.muted)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(KixouTheme.stroke, lineWidth: 1))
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

    private var clipboardCard: some View {
        KixouCard(title: "Presse-papiers partagé", icon: "doc.on.clipboard.fill",
                  badge: "SYNC", badgeTone: .purple) {
            TextEditor(text: $api.clipboardText)
                .font(.kixou(size: 11, weight: .medium, design: .monospaced))
                .scrollContentBackground(.hidden)
                .frame(height: 110)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(KixouTheme.cardRaised.opacity(0.85)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(KixouTheme.stroke, lineWidth: 1))
                .foregroundStyle(KixouTheme.text)

            HStack(spacing: 8) {
                ActionButton(title: "Lire le PC", icon: "arrow.down.doc.fill", tone: .cyan, filled: false) {
                    Task { await api.fetchClipboard() }
                }
                ActionButton(title: "Copier dans Windows", icon: "arrow.up.doc.fill", tone: .purple) {
                    Task { await api.pushClipboard(api.clipboardText) }
                }
            }

            HStack(spacing: 8) {
                MiniButton(title: "Coller", icon: "doc.on.clipboard", tone: .neutral) {
                    if let text = UIPasteboard.general.string {
                        api.clipboardText = text
                        api.showToast("Collé depuis l'iPhone", tone: .info)
                    }
                }
                MiniButton(title: "Copier", icon: "doc.on.doc", tone: .neutral) {
                    UIPasteboard.general.string = api.clipboardText
                    api.showToast("Copié sur l'iPhone", tone: .info)
                }
            }
        }
    }
}
