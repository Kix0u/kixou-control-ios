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
                throw CustomizationFailure(T("Cette image est inutilisable. Choisissez une autre image."))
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
                throw CustomizationFailure(T("Autorisez KixouControl à ajouter des photos dans Réglages, puis réessayez."))
            }
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = "\(app.id.prefix(120))-launch.png"
                request.addResource(with: .photo, data: png, options: options)
            }
            message = T("L'image de lancement a été enregistrée dans Photos.")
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
            message = T("Image de lancement enregistrée. Fermez puis rouvrez l'app pour la voir.")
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
            message = T("Image d'origine restaurée. Les images de lancement régénérées par iOS n'ont pas été modifiées.")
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
        List {
            Section {
                Text(T("Remplace l'image affichée brièvement au lancement d'une app (SplashBoard). Choisissez une photo : elle est recadrée aux dimensions de chaque image de lancement de l'app."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if catalog.scanning && catalog.applications.isEmpty {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(T("Lecture des apps…"))
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
            } else if filtered.isEmpty {
                Section {
                    EmptyStateRow(text: T("Aucune image de lancement lisible. Ouvrez l'app une fois, fermez-la, puis relisez."))
                }
            } else {
                Section("Applications (\(filtered.count))") {
                    ForEach(filtered) { app in
                        NavigationLink {
                            LaunchArtworkEditorView(app: app)
                        } label: {
                            KixouLinkRow(title: app.name, subtitle: app.id, icon: "app.badge", tone: .cyan)
                        }
                    }
                }
            }
            Section {
                Text(T("Seules les apps dont les images de lancement sont lisibles apparaissent. iOS peut régénérer ces images. Les originaux sont sauvegardés à côté des fichiers (.bak) et seules les images modifiées par KixouControl sont restaurées."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .searchable(text: $search, prompt: Text(T("Rechercher une app")))
        .navigationTitle(T("Images de lancement"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    catalog.refresh(force: true)
                } label: {
                    Label(T("Relire"), systemImage: "arrow.clockwise")
                }
                .disabled(catalog.scanning)
            }
        }
        .task {
            await catalog.migrateBackups()
            catalog.refresh()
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
        List {
            Section {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemFill))
                    if let data = model.preview, let image = UIImage(data: data) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 180, height: previewHeight)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "photo")
                                .font(.title2)
                                .foregroundStyle(KixouTheme.secondary)
                            Text(T("Aucun aperçu"))
                                .font(.footnote)
                                .foregroundStyle(KixouTheme.secondary)
                        }
                        .frame(height: previewHeight)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: previewHeight + 16)
            } header: {
                HStack(spacing: 6) {
                    Text(T("Aperçu"))
                    if model.draft != nil {
                        Spacer(minLength: 4)
                        TechBadge(text: T("NOUVELLE IMAGE"), tone: .purple)
                    }
                }
            }
            Section(T("Images de lancement")) {
                KITInfoRow(label: "App", value: app.name)
                KITInfoRow(label: T("Identifiant"), value: app.id)
                KITInfoRow(label: "Images", value: model.state == nil ? "—" : "\(model.state?.count ?? 0)")
                KITInfoRow(label: T("Restauration"), value: (model.state?.canRestore ?? false) ? T("disponible") : T("aucune image modifiée"))
                if model.state?.count == 0 {
                    KITNotice(text: T("Aucune image de lancement trouvée. Ouvrez l'app une fois, fermez-la, puis relisez."), tone: .yellow, icon: "info.circle.fill")
                }
            }
            Section("Actions") {
                if model.busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(T("Traitement…"))
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
                Button {
                    showsPhotos = true
                } label: {
                    Label(T("Choisir une photo"), systemImage: "photo.on.rectangle")
                }
                .disabled(model.state == nil || (model.state?.count ?? 0) == 0 || model.busy)
                Button {
                    Task { await model.saveCurrent(app) }
                } label: {
                    Label(T("Enregistrer dans Photos"), systemImage: "square.and.arrow.down")
                }
                .disabled(model.state == nil || (model.state?.count ?? 0) == 0 || model.busy)
                if model.draft != nil {
                    KITNotice(text: T("Nouvelle image prête. Appliquez-la pour remplacer les images de lancement de l'app."), tone: .purple, icon: "photo.badge.checkmark")
                    Button {
                        KixouHaptics.tap()
                        asksApply = true
                    } label: {
                        Label(T("Appliquer l'image"), systemImage: "checkmark.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(KixouTheme.green)
                    .disabled(model.busy)
                    Button(role: .destructive) {
                        model.discard()
                    } label: {
                        Label("Abandonner", systemImage: "xmark")
                    }
                    .disabled(model.busy)
                }
                Button {
                    asksRestore = true
                } label: {
                    Label(T("Restaurer l'original"), systemImage: "arrow.uturn.backward")
                }
                .disabled(model.state?.canRestore != true || model.busy)
                Button {
                    Task { await model.load(app) }
                } label: {
                    Label(T("Relire"), systemImage: "arrow.clockwise")
                }
                .disabled(model.busy)
            }
            Section {
                Text(T("L'image est affichée brièvement pendant l'ouverture de l'app. Fermez l'app ciblée avant d'appliquer."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .photosPicker(isPresented: $showsPhotos, selection: $selectedPhoto, matching: .images, preferredItemEncoding: .compatible)
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            selectedPhoto = nil
            Task { await model.choose(item) }
        }
        .kitAlert(T("Images de lancement"), message: $model.message)
        .alert(T("Appliquer cette image ?"), isPresented: $asksApply) {
            Button(T("Annuler"), role: .cancel) {}
            Button(T("Appliquer")) { Task { await model.apply(app) } }
        } message: {
            Text(T("L'image remplace toutes les images de lancement de %@. Les originaux sont sauvegardés.", String(describing: app.name)))
        }
        .alert(T("Restaurer l'original ?"), isPresented: $asksRestore) {
            Button(T("Annuler"), role: .cancel) {}
            Button(T("Restaurer")) { Task { await model.restore(app) } }
        } message: {
            Text(T("Seules les images de lancement modifiées par KixouControl seront restaurées."))
        }
        .task { await model.load(app) }
    }
}
