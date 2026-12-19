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
            return "Tu peux ajouter jusqu'à \(WallpaperVideos.maximumVideos) vidéos."
        }
        let limit = ignoreLimit ? WallpaperVideos.extendedDuration : WallpaperVideos.maximumDuration
        let duration: Double
        do {
            duration = try await WallpaperVideos.duration(of: url)
        } catch {
            try? FileManager.default.removeItem(at: url)
            TweakLogStore.shared.log("[vidéos] durée illisible pour \(url.lastPathComponent) (\(error.localizedDescription))")
            return "La vidéo n'a pas pu être lue."
        }
        guard duration.isFinite, duration > 0 else {
            try? FileManager.default.removeItem(at: url)
            return "La vidéo n'a pas pu être lue."
        }
        guard duration <= limit + 0.05 else {
            try? FileManager.default.removeItem(at: url)
            TweakLogStore.shared.log("[vidéos] vidéo trop longue \(url.lastPathComponent) (\(duration) s, limite \(limit) s)")
            return "La vidéo importée est trop longue. Elle doit durer \(Int(limit)) secondes ou moins."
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
                let label = "Génération de la vidéo \(index + 1) sur \(selected.count)…"
                progress = label
                let source = video.url
                let reverses = video.autoReverses
                try await Task.detached(priority: .userInitiated) {
                    try await WallpaperVideos.makeDescriptor(from: source, autoReverses: reverses, in: directory) { done, total in
                        Task { @MainActor [weak self] in
                            self?.progress = label + " Image \(done) sur ~\(total)"
                        }
                    }
                }.value
            }
            progress = "Enregistrement du paquet…"
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "fr_FR")
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            let name = "Wallpaper vidéo \(formatter.string(from: Date()))"
            let pack = try poster.addGeneratedPack(from: directory, name: name)
            imported = true
            if apply {
                progress = "Application…"
                guard !pbContainerPath.isEmpty else {
                    message = "Paquet enregistré. Recherche le conteneur PosterBoard puis applique-le dans Wallpapers PosterBoard."
                    await discardQueuedVideos(selected)
                    return false
                }
                let ok = await poster.apply([pack], pbContainerPath: pbContainerPath)
                if ok {
                    message = "Wallpaper vidéo ajouté. Ouvre la galerie de wallpapers pour le choisir. S'il n'apparaît pas, fais Clear Collections puis redémarre PosterBoard ou fais un respring."
                } else {
                    message = "Le paquet est enregistré dans Wallpapers PosterBoard. Applique-le depuis cet écran. Si l'ajout échoue, fais Clear Collections puis réessaie."
                }
                await discardQueuedVideos(selected)
                return ok
            }
            message = "Wallpaper vidéo enregistré dans la liste Wallpapers PosterBoard. Applique-le quand tu veux."
            await discardQueuedVideos(selected)
            return false
        } catch is CancellationError {
            if imported { await discardQueuedVideos(selected) }
            return false
        } catch {
            message = error.localizedDescription + (imported ? "\n\nLe paquet est enregistré. Applique-le depuis Wallpapers PosterBoard après un Clear Collections." : "")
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
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                introCard
                videosCard
                optionsCard
                actionsCard
                Text("Chaque vidéo devient un wallpaper image par image (30 i/s maximum, 2796 px maximum) dans un paquet CollectionsPoster. Le paquet est ajouté à la liste Wallpapers PosterBoard sans remplacer les wallpapers existants. Si un wallpaper n'apparaît pas, fais Clear Collections puis réapplique.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, KixouSpace.page)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(KixouBackground())
        .navigationTitle("Wallpapers vidéo")
        .navigationBarTitleDisplayMode(.inline)
        .photosPicker(isPresented: $showPicker, selection: $pickerItems, maxSelectionCount: max(1, remaining), matching: .videos)
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            pickerItems = []
            Task { await load(items) }
        }
        .kitAlert("Wallpapers vidéo", message: $model.message)
        .alert("Créer et appliquer ?", isPresented: $confirmApply) {
            Button("Annuler", role: .cancel) {}
            Button("Appliquer") {
                Task {
                    applied = await model.createVideoWallpaper(apply: true, poster: poster, pbContainerPath: locator.posterContainerPath)
                }
            }
        } message: {
            Text("Cela ajoute de nouveaux wallpapers sans remplacer les wallpapers existants.")
        }
        .alert("Wallpaper vidéo appliqué", isPresented: $applied) {
            Button("Plus tard", role: .cancel) {}
            Button("Ouvrir PosterBoard") { poster.openPosterBoard() }
        } message: {
            Text("PosterBoard va s'ouvrir. Force sa fermeture depuis le sélecteur d'apps s'il ne se met pas à jour.")
        }
        .task {
            if locator.pbHash.isEmpty && !locator.isFetching { await locator.refresh() }
        }
        .onDisappear {
            if !model.busy { model.clearAll() }
        }
    }

    private var introCard: some View {
        KixouCard(title: "Vidéos", icon: "video.badge.plus",
                  badge: "\(model.videos.count) / \(WallpaperVideos.maximumVideos)", badgeTone: .purple) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Choisis jusqu'à \(WallpaperVideos.maximumVideos) vidéos courtes pour créer un wallpaper animé. Chaque vidéo est convertie en images puis ajoutée à la liste Wallpapers PosterBoard.")
                    .font(.system(size: 12))
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    MiniButton(title: "Choisir des vidéos", icon: "video.badge.plus", tone: .purple) {
                        showPicker = true
                    }
                    .disabled(remaining == 0 || loading || model.busy)
                    if loading { ProgressView().tint(KixouTheme.accent) }
                }
            }
        }
    }

    @ViewBuilder
    private var videosCard: some View {
        if model.videos.isEmpty {
            KixouCard {
                EmptyStateRow(text: "Aucune vidéo choisie.\nAjoute une vidéo pour créer un wallpaper animé.")
            }
        } else {
            KixouCard(title: "Vidéos sélectionnées", icon: "film",
                      badge: "\(model.videos.count) / \(WallpaperVideos.maximumVideos)", badgeTone: .purple) {
                VStack(spacing: 10) {
                    ForEach($model.videos) { $video in
                        videoRow(video: $video)
                    }
                }
            }
        }
    }

    private func videoRow(video: Binding<WallpaperVideo>) -> some View {
        let value = video.wrappedValue
        return HStack(alignment: .center, spacing: 12) {
            LoopingVideoPlayer(url: value.url)
                .frame(width: 62, height: 104)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 8) {
                Text(String(format: "%.1f s", value.duration))
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(KixouTheme.secondary)
                Toggle(isOn: video.autoReverses) {
                    Text("Aller-retour")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(KixouTheme.text)
                }
                .tint(KixouTheme.accent)
            }
            Spacer(minLength: 4)
            Button {
                KixouHaptics.tap()
                model.remove(value)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(KixouTheme.red)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(KixouTheme.cardRaised.opacity(0.7)))
            }
            .disabled(model.busy)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(KixouTheme.cardRaised.opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(KixouTheme.stroke, lineWidth: 1)
        )
    }

    private var optionsCard: some View {
        KixouCard(title: "Options", icon: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $ignoreDurationLimit) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ignorer la limite de 12 secondes")
                            .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(KixouTheme.text)
                        Text("Autorise des vidéos jusqu'à \(Int(WallpaperVideos.extendedDuration)) secondes. Les wallpapers plus longs sont plus lourds et peuvent ne pas se charger dans PosterBoard.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(KixouTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(KixouTheme.accent)
                Text("Limite actuelle : \(limitSeconds) secondes par vidéo.")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(KixouTheme.secondary)
            }
        }
    }

    private var actionsCard: some View {
        KixouCard(title: "Créer", icon: "checkmark.seal") {
            VStack(alignment: .leading, spacing: 10) {
                if let progress = model.progress {
                    KITNotice(text: progress, tone: .purple, icon: "hourglass")
                }
                ActionButton(title: model.busy ? "Traitement…" : "Créer et appliquer", icon: "checkmark.circle.fill", tone: .green) {
                    KixouHaptics.tap()
                    confirmApply = true
                }
                .disabled(model.videos.isEmpty || model.busy || loading)
                ActionButton(title: "Enregistrer dans la liste", icon: "tray.and.arrow.down", tone: .purple, filled: false) {
                    Task {
                        _ = await model.createVideoWallpaper(apply: false, poster: poster, pbContainerPath: locator.posterContainerPath)
                    }
                }
                .disabled(model.videos.isEmpty || model.busy || loading)
                if locator.pbHash.isEmpty {
                    KITNotice(text: "Conteneur PosterBoard introuvable. Tu peux créer le paquet puis l'appliquer depuis Wallpapers PosterBoard après une recherche du conteneur.", tone: .yellow, icon: "info.circle.fill")
                }
                if model.busy || poster.isBusy { ProgressView().tint(KixouTheme.accent) }
            }
        }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        loading = true
        defer { loading = false }
        var problems: [String] = []
        for item in items {
            do {
                guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                    problems.append("La vidéo n'a pas pu être lue.")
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
            model.message = "Import vidéo impossible\n\n" + Array(Set(problems)).sorted().joined(separator: "\n")
        }
    }
}
