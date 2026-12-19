// SPDX-License-Identifier: GPL-3.0-only
// App Launch Images screen adapted from GestaltX LaunchArtworkViews.swift
// (Copyright (C) 2026 huamidev) for Kixou Tweaks iOS (Aurora UI, French).
import SwiftUI
import Combine
import PhotosUI
import Photos
import UIKit

@MainActor
final class LaunchArtworkCatalogModel: ObservableObject {
    @Published private(set) var applications: [LaunchArtworkApp] = []
    @Published private(set) var scanning = false

    private let catalog: LaunchArtworkCatalogStore
    private var scan: Task<Void, Never>?
    private var pending = false
    private var pendingForce = false

    init() {
        catalog = LaunchArtworkCatalogStore(
            storage: KITDevice.appSupport.appendingPathComponent("LaunchImages/Catalog", isDirectory: true),
            device: KITDevice.identifier
        )
    }

    func migrateBackups() async {
        let store = LaunchArtworkStore(
            storage: KITDevice.appSupport.appendingPathComponent("LaunchImages", isDirectory: true),
            device: KITDevice.identifier
        )
        await store.migrateLegacyBackups()
    }

    func refresh(force: Bool = false) {
        if scan != nil {
            pending = true
            pendingForce = pendingForce || force
            return
        }
        scanning = true
        scan = Task {
            for await event in catalog.events(force: force) {
                if Task.isCancelled { break }
                switch event {
                case .snapshot(let apps):
                    applications = apps
                case .upsert(let app):
                    LaunchArtworkAppOrder.upsert(app, in: &applications)
                case .remove(let id):
                    applications.removeAll { $0.id == id }
                }
            }
            scanning = false
            scan = nil
            if pending {
                let force = pendingForce
                pending = false
                pendingForce = false
                refresh(force: force)
            }
        }
    }
}

@MainActor
final class LaunchArtworkModel: ObservableObject {
    @Published private(set) var state: LaunchArtworkState?
    @Published private(set) var busy = false
    @Published private(set) var draft: Data?
    @Published private(set) var preview: Data?
    @Published var message: String?

    private let store: LaunchArtworkStore

    init() {
        store = LaunchArtworkStore(
            storage: KITDevice.appSupport.appendingPathComponent("LaunchImages", isDirectory: true),
            device: KITDevice.identifier
        )
    }

    func load(_ app: LaunchArtworkApp) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            state = try await store.state(app)
            if draft == nil { preview = state?.preview }
        } catch {
            message = error.localizedDescription
        }
    }

    func choose(_ item: PhotosPickerItem) async {
        guard !busy, let state else { return }
        busy = true
        defer { busy = false }
        do {
            guard let data = try await item.loadTransferable(type: Data.self), data.count <= LaunchArtworkImages.maximumPhoto else {
                throw CustomizationFailure("Cette image est inutilisable. Choisis une autre image.")
            }
            let width = state.width
            let height = state.height
            let thumbnail = try await Task.detached(priority: .userInitiated) {
                let ratio = min(1.0, 900.0 / Double(max(width, height)))
                return try LaunchArtworkImages.render(data, width: max(1, Int(Double(width) * ratio)), height: max(1, Int(Double(height) * ratio)))
            }.value
            draft = data
            preview = thumbnail
        } catch {
            message = error.localizedDescription
        }
    }

    func discard() {
        draft = nil
        preview = state?.preview
    }

    func saveCurrent(_ app: LaunchArtworkApp) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let png = try await store.currentImage(app)
            var authorization = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            if authorization == .notDetermined {
                authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            }
            guard authorization == .authorized || authorization == .limited else {
                throw CustomizationFailure("Autorise KixouControl à ajouter des photos dans Réglages, puis réessaie.")
            }
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = "\(app.id.prefix(120))-launch.png"
                request.addResource(with: .photo, data: png, options: options)
            }
            message = "L'image de lancement a été enregistrée dans Photos."
        } catch {
            message = error.localizedDescription
        }
    }

    func apply(_ app: LaunchArtworkApp) async {
        guard !busy, let draft else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await store.apply(draft, to: app)
            self.draft = nil
            state = try await store.state(app)
            preview = state?.preview
            message = "Image de lancement enregistrée. Ferme puis rouvre l'app pour la voir."
        } catch {
            message = error.localizedDescription
        }
    }

    func restore(_ app: LaunchArtworkApp) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await store.restore(app)
            draft = nil
            state = try await store.state(app)
            preview = state?.preview
            message = "Image d'origine restaurée. Les images de lancement régénérées par iOS n'ont pas été modifiées."
        } catch {
            message = error.localizedDescription
        }
    }
}

struct LaunchArtworkView: View {
    @StateObject private var catalog = LaunchArtworkCatalogModel()
    @State private var search = ""

    private var filtered: [LaunchArtworkApp] {
        guard !search.isEmpty else { return catalog.applications }
        return catalog.applications.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.id.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                introCard
                listCard
                Text("Seules les apps dont les images de lancement sont lisibles apparaissent. iOS peut régénérer ces images. Ferme l'app ciblée avant d'appliquer. Les originaux sont sauvegardés à côté des fichiers (.bak) et seules les images modifiées par KixouControl sont restaurées.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, KixouSpace.page)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(KixouBackground())
        .navigationTitle("Images de lancement")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await catalog.migrateBackups()
            catalog.refresh()
        }
    }

    private var introCard: some View {
        KixouCard(title: "App Launch Images", icon: "app.badge",
                  badge: catalog.scanning ? "LECTURE…" : "\(catalog.applications.count) APP\(catalog.applications.count > 1 ? "S" : "")",
                  badgeTone: .cyan) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Remplace l'image affichée brièvement au lancement d'une app (SplashBoard). Choisis une photo : elle est recadrée aux dimensions de chaque image de lancement de l'app.")
                    .font(.system(size: 12))
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                KITTextField(placeholder: "Rechercher une app", text: $search, monospaced: false)
                HStack(spacing: 8) {
                    MiniButton(title: "Relire", icon: "arrow.clockwise", tone: .cyan) {
                        catalog.refresh(force: true)
                    }
                    .disabled(catalog.scanning)
                    if catalog.scanning { ProgressView().tint(KixouTheme.accent) }
                }
            }
        }
    }

    @ViewBuilder
    private var listCard: some View {
        if catalog.scanning && catalog.applications.isEmpty {
            KixouCard {
                HStack(spacing: 10) {
                    ProgressView().tint(KixouTheme.accent)
                    Text("Lecture des apps…")
                        .font(.system(size: 12.5))
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
        } else if filtered.isEmpty {
            KixouCard {
                EmptyStateRow(text: search.isEmpty
                              ? "Aucune image de lancement lisible.\nOuvre l'app une fois, ferme-la, puis relis."
                              : "Aucune app ne correspond à la recherche.")
            }
        } else {
            KixouCard(title: "Applications", icon: "square.grid.2x2") {
                VStack(spacing: 4) {
                    ForEach(Array(filtered.enumerated()), id: \.element.id) { index, app in
                        NavigationLink {
                            LaunchArtworkEditorView(app: app)
                        } label: {
                            KixouLinkRow(title: app.name, subtitle: app.id, icon: "app.badge", tone: .cyan)
                        }
                        .buttonStyle(KixouPressStyle())
                        if index < filtered.count - 1 { Hairline() }
                    }
                }
            }
        }
    }
}

private struct LaunchArtworkEditorView: View {
    let app: LaunchArtworkApp
    @StateObject private var model = LaunchArtworkModel()
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showsPhotos = false
    @State private var asksApply = false
    @State private var asksRestore = false

    private var previewHeight: CGFloat {
        let width = CGFloat(model.state?.width ?? 1)
        let height = CGFloat(model.state?.height ?? 2)
        return min(420, max(140, 200 * height / max(width, 1)))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                previewCard
                infoCard
                actionsCard
                Text("L'image est affichée brièvement pendant l'ouverture de l'app. Ferme l'app ciblée avant d'appliquer. « Restaurer l'original » ne touche que les images modifiées par KixouControl.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, KixouSpace.page)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(KixouBackground())
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .photosPicker(isPresented: $showsPhotos, selection: $selectedPhoto, matching: .images, preferredItemEncoding: .compatible)
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            selectedPhoto = nil
            Task { await model.choose(item) }
        }
        .kitAlert("Images de lancement", message: $model.message)
        .alert("Appliquer cette image ?", isPresented: $asksApply) {
            Button("Annuler", role: .cancel) {}
            Button("Appliquer") { Task { await model.apply(app) } }
        } message: {
            Text("L'image remplace toutes les images de lancement de \(app.name). Les originaux sont sauvegardés.")
        }
        .alert("Restaurer l'original ?", isPresented: $asksRestore) {
            Button("Annuler", role: .cancel) {}
            Button("Restaurer") { Task { await model.restore(app) } }
        } message: {
            Text("Seules les images de lancement modifiées par KixouControl seront restaurées.")
        }
        .task { await model.load(app) }
    }

    private var previewCard: some View {
        KixouCard(title: "Aperçu", icon: "photo", badge: model.draft != nil ? "NOUVELLE IMAGE" : nil, badgeTone: .purple) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(KixouTheme.cardRaised.opacity(0.7))
                if let data = model.preview, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 200, height: previewHeight)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "photo")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(KixouTheme.muted)
                        Text("Aucun aperçu")
                            .font(.system(size: 12))
                            .foregroundStyle(KixouTheme.muted)
                    }
                    .frame(height: previewHeight)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: previewHeight + 16)
        }
    }

    private var infoCard: some View {
        KixouCard(title: "Images de lancement", icon: "app.badge") {
            VStack(alignment: .leading, spacing: 10) {
                KITInfoRow(label: "App", value: app.name)
                KITInfoRow(label: "Identifiant", value: app.id)
                KITInfoRow(label: "Images", value: model.state == nil ? "—" : "\(model.state?.count ?? 0)")
                KITInfoRow(label: "Restauration", value: (model.state?.canRestore ?? false) ? "disponible" : "aucune image modifiée")
                if model.state?.count == 0 {
                    KITNotice(text: "Aucune image de lancement trouvée. Ouvre l'app une fois, ferme-la, puis relis.", tone: .yellow, icon: "info.circle.fill")
                }
            }
        }
    }

    private var actionsCard: some View {
        KixouCard(title: "Actions", icon: "checkmark.seal") {
            VStack(alignment: .leading, spacing: 10) {
                if model.busy {
                    HStack(spacing: 8) {
                        ProgressView().tint(KixouTheme.accent)
                        Text("Traitement…")
                            .font(.system(size: 12))
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
                ActionButton(title: "Choisir une photo", icon: "photo.on.rectangle", tone: .purple, compact: true) {
                    showsPhotos = true
                }
                .disabled(model.state == nil || (model.state?.count ?? 0) == 0 || model.busy)
                ActionButton(title: "Enregistrer dans Photos", icon: "square.and.arrow.down", tone: .cyan, filled: false, compact: true) {
                    Task { await model.saveCurrent(app) }
                }
                .disabled(model.state == nil || (model.state?.count ?? 0) == 0 || model.busy)
                if model.draft != nil {
                    KITNotice(text: "Nouvelle image prête. Applique-la pour remplacer les images de lancement de l'app.", tone: .purple, icon: "photo.badge.checkmark")
                    ActionButton(title: "Appliquer l'image", icon: "checkmark.circle.fill", tone: .green, compact: true) {
                        KixouHaptics.tap()
                        asksApply = true
                    }
                    .disabled(model.busy)
                    MiniButton(title: "Abandonner", icon: "xmark", tone: .red) { model.discard() }
                        .disabled(model.busy)
                }
                HStack(spacing: 8) {
                    MiniButton(title: "Restaurer l'original", icon: "arrow.uturn.backward", tone: .orange) {
                        asksRestore = true
                    }
                    .disabled(model.state?.canRestore != true || model.busy)
                    MiniButton(title: "Relire", icon: "arrow.clockwise", tone: .cyan) {
                        Task { await model.load(app) }
                    }
                    .disabled(model.busy)
                }
            }
        }
    }
}
