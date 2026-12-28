// SPDX-License-Identifier: GPL-3.0-only
// Video wallpapers screen adapted from GestaltX CustomizationViews /
// WallpaperVideosView and Pocket Poster VideoView (leminlimez, GNU GPL v3)
// for Kixou Tweaks iOS.
import PhotosUI
import SwiftUI

@MainActor
final class WallpaperVideosStore: ObservableObject {
    @Published var videos: [WallpaperVideo] = []
    @Published private(set) var busy = false
    @Published private(set) var progress: String?
    @Published var message: String?

    func addVideo(_ url: URL, ignoreLimit: Bool) async -> String? {
        guard videos.count < WallpaperVideos.maximumVideos else {
            try? FileManager.default.removeItem(at: url)
            return T("Vous pouvez ajouter jusqu'à %@ vidéos.", String(describing: WallpaperVideos.maximumVideos))
        }
        let limit = ignoreLimit ? WallpaperVideos.extendedDuration : WallpaperVideos.maximumDuration
        let duration: Double
        do {
            duration = try await WallpaperVideos.duration(of: url)
        } catch {
            try? FileManager.default.removeItem(at: url)
            TweakLogStore.shared.log(T("[vidéos] durée illisible pour %@ (%@)", String(describing: url.lastPathComponent), String(describing: error.localizedDescription)))
            return T("La vidéo n'a pas pu être lue.")
        }
        guard duration.isFinite, duration > 0 else {
            try? FileManager.default.removeItem(at: url)
            return T("La vidéo n'a pas pu être lue.")
        }
        guard duration <= limit + 0.05 else {
            try? FileManager.default.removeItem(at: url)
            TweakLogStore.shared.log(T("[vidéos] vidéo trop longue %@ (%@ s, limite %@ s)", String(describing: url.lastPathComponent), String(describing: duration), String(describing: limit)))
            return T("La vidéo importée est trop longue. Elle doit durer %@ secondes ou moins.", String(describing: Int(limit)))
        }
        videos.append(WallpaperVideo(url: url, duration: duration))
        return nil
    }

    func remove(_ video: WallpaperVideo) {
        videos.removeAll { $0.id == video.id }
        DispatchQueue.main.async {
            try? FileManager.default.removeItem(at: video.url)
        }
    }

    func clearAll() {
        let urls = videos.map(\.url)
        videos = []
        DispatchQueue.main.async {
            for url in urls { try? FileManager.default.removeItem(at: url) }
        }
    }

    /// Génère un descripteur par vidéo, l'ajoute à la liste PosterBoard et l'applique si demandé.
    func createVideoWallpaper(apply: Bool, poster: PosterBoardTweaksStore, pbContainerPath: String) async -> Bool {
        guard !busy, !videos.isEmpty else { return false }
        busy = true
        defer {
            busy = false
            progress = nil
        }
        let selected = videos
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("KixouTweaks-VideoWallpaper-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var imported = false
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for (index, video) in selected.enumerated() {
                let label = T("Génération de la vidéo %@ sur %@…", String(describing: index + 1), String(describing: selected.count))
                progress = label
                let source = video.url
                let reverses = video.autoReverses
                try await Task.detached(priority: .userInitiated) {
                    try await WallpaperVideos.makeDescriptor(from: source, autoReverses: reverses, in: directory) { done, total in
                        Task { @MainActor [weak self] in
                            self?.progress = label + T(" Image %@ sur ~%@", String(describing: done), String(describing: total))
                        }
                    }
                }.value
            }
            progress = T("Enregistrement du paquet…")
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "fr_FR")
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            let name = T("Wallpaper vidéo %@", String(describing: formatter.string(from: Date())))
            let pack = try poster.addGeneratedPack(from: directory, name: name)
            imported = true
            if apply {
                progress = T("Application…")
                guard !pbContainerPath.isEmpty else {
                    message = T("Paquet enregistré. Recherchez le conteneur PosterBoard puis appliquez-le dans Wallpapers PosterBoard.")
                    await discardQueuedVideos(selected)
                    return false
                }
                let ok = await poster.apply([pack], pbContainerPath: pbContainerPath)
                if ok {
                    message = T("Wallpaper vidéo ajouté. Ouvrez la galerie de wallpapers pour le choisir. S'il n'apparaît pas, faites Clear Collections puis redémarrez PosterBoard ou faites un respring.")
                } else {
                    message = T("Le paquet est enregistré dans Wallpapers PosterBoard. Appliquez-le depuis cet écran. Si l'ajout échoue, faites Clear Collections puis réessayez.")
                }
                await discardQueuedVideos(selected)
                return ok
            }
            message = T("Wallpaper vidéo enregistré dans la liste Wallpapers PosterBoard. Appliquez-le quand vous voulez.")
            await discardQueuedVideos(selected)
            return false
        } catch is CancellationError {
            if imported { await discardQueuedVideos(selected) }
            return false
        } catch {
            message = error.localizedDescription + (imported ? T("\n\nLe paquet est enregistré. Appliquez-le depuis Wallpapers PosterBoard après un Clear Collections.") : "")
            if imported { await discardQueuedVideos(selected) }
            return false
        }
    }

    private func discardQueuedVideos(_ selected: [WallpaperVideo]) async {
        videos.removeAll { item in selected.contains { $0.id == item.id } }
        await Task.yield()
        try? await Task.sleep(nanoseconds: 80_000_000)
        for video in selected { try? FileManager.default.removeItem(at: video.url) }
    }
}

struct WallpaperVideosView: View {
    @EnvironmentObject private var poster: PosterBoardTweaksStore
    @EnvironmentObject private var locator: ContainerLocator
    @StateObject private var model = WallpaperVideosStore()
    @AppStorage("kit_video_ignoreDurationLimit") private var ignoreDurationLimit = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showPicker = false
    @State private var loading = false
    @State private var confirmApply = false
    @State private var applied = false

    private var remaining: Int { max(0, WallpaperVideos.maximumVideos - model.videos.count) }
    private var limitSeconds: Int { Int(ignoreDurationLimit ? WallpaperVideos.extendedDuration : WallpaperVideos.maximumDuration) }

    var body: some View {
        List {
            Section {
                Text(T("Choisissez jusqu'à %@ vidéos courtes pour créer un wallpaper animé. Chaque vidéo est convertie en images puis ajoutée à la liste Wallpapers PosterBoard.", String(describing: WallpaperVideos.maximumVideos)))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    showPicker = true
                } label: {
                    Label(T("Choisir des vidéos"), systemImage: "video.badge.plus")
                }
                .disabled(remaining == 0 || loading || model.busy)
                if loading {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(T("Chargement…"))
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
            } header: {
                HStack(spacing: 6) {
                    Text(T("Vidéos"))
                    Spacer(minLength: 4)
                    TechBadge(text: "\(model.videos.count) / \(WallpaperVideos.maximumVideos)", tone: .purple)
                }
            }

            if model.videos.isEmpty {
                Section {
                    EmptyStateRow(text: T("Aucune vidéo choisie. Ajoutez une vidéo pour créer un wallpaper animé."))
                }
            } else {
                Section(T("Vidéos sélectionnées")) {
                    ForEach($model.videos) { $video in
                        videoRow(video: $video)
                    }
                }
            }

            Section {
                Toggle(isOn: $ignoreDurationLimit) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(T("Ignorer la limite de 12 secondes"))
                        Text(T("Les wallpapers plus longs sont plus lourds et peuvent ne pas se charger dans PosterBoard."))
                            .font(.caption)
                            .foregroundStyle(KixouTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } header: {
                Text("Options")
            } footer: {
                Text(T("Limite actuelle : %@ secondes par vidéo.", String(describing: limitSeconds)))
            }

            Section(T("Créer")) {
                if let progress = model.progress {
                    KITNotice(text: progress, tone: .purple, icon: "hourglass")
                }
                Button {
                    KixouHaptics.tap()
                    confirmApply = true
                } label: {
                    Label(T("Créer et appliquer"), systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(KixouTheme.green)
                .disabled(model.videos.isEmpty || model.busy || loading)
                Button {
                    Task {
                        _ = await model.createVideoWallpaper(apply: false, poster: poster, pbContainerPath: locator.posterContainerPath)
                    }
                } label: {
                    Label(T("Enregistrer dans la liste"), systemImage: "tray.and.arrow.down")
                }
                .disabled(model.videos.isEmpty || model.busy || loading)
                if locator.pbHash.isEmpty {
                    KITNotice(text: T("Conteneur PosterBoard introuvable. Vous pouvez créer le paquet puis l'appliquer depuis Wallpapers PosterBoard après une recherche du conteneur."), tone: .yellow, icon: "info.circle.fill")
                }
                if model.busy || poster.isBusy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(T("Traitement…"))
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
            }

            Section {
                Text(T("Chaque vidéo devient un wallpaper image par image (30 i/s maximum, 2796 px maximum) dans un paquet CollectionsPoster."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .navigationTitle(T("Wallpapers vidéo"))
        .navigationBarTitleDisplayMode(.inline)
        .photosPicker(isPresented: $showPicker, selection: $pickerItems, maxSelectionCount: max(1, remaining), matching: .videos)
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            pickerItems = []
            Task { await load(items) }
        }
        .kitAlert(T("Wallpapers vidéo"), message: $model.message)
        .alert(T("Créer et appliquer ?"), isPresented: $confirmApply) {
            Button(T("Annuler"), role: .cancel) {}
            Button(T("Appliquer")) {
                Task {
                    applied = await model.createVideoWallpaper(apply: true, poster: poster, pbContainerPath: locator.posterContainerPath)
                }
            }
        } message: {
            Text(T("Cela ajoute de nouveaux wallpapers sans remplacer les wallpapers existants."))
        }
        .alert(T("Wallpaper vidéo appliqué"), isPresented: $applied) {
            Button(T("Plus tard"), role: .cancel) {}
            Button(T("Ouvrir PosterBoard")) { poster.openPosterBoard() }
        } message: {
            Text(T("PosterBoard va s'ouvrir. Forcez sa fermeture depuis le sélecteur d'apps s'il ne se met pas à jour."))
        }
        .task {
            if locator.pbHash.isEmpty && !locator.isFetching { await locator.refresh() }
        }
        .onDisappear {
            if !model.busy { model.clearAll() }
        }
    }

    private func videoRow(video: Binding<WallpaperVideo>) -> some View {
        let value = video.wrappedValue
        return HStack(alignment: .center, spacing: 12) {
            LoopingVideoPlayer(url: value.url)
                .frame(width: 58, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 6) {
                Text(String(format: "%.1f s", value.duration))
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(KixouTheme.secondary)
                Toggle(isOn: video.autoReverses) {
                    Text(T("Aller-retour"))
                        .font(.subheadline)
                }
            }
            Spacer(minLength: 4)
            Button(role: .destructive) {
                KixouHaptics.tap()
                model.remove(value)
            } label: {
                Image(systemName: "trash")
                    .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .disabled(model.busy)
            .accessibilityLabel(T("Retirer la vidéo"))
        }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        loading = true
        defer { loading = false }
        var problems: [String] = []
        for item in items {
            do {
                guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                    problems.append(T("La vidéo n'a pas pu être lue."))
                    continue
                }
                if let problem = await model.addVideo(movie.url, ignoreLimit: ignoreDurationLimit) {
                    problems.append(problem)
                }
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        if !problems.isEmpty {
            model.message = T("Import vidéo impossible\n\n") + Array(Set(problems)).sorted().joined(separator: "\n")
        }
    }
}
