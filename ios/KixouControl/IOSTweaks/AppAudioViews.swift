// SPDX-License-Identifier: GPL-3.0-only
// App Audio Library screen adapted from GestaltX AppSoundViews.swift
// (Copyright (C) 2026 huamidev) for Kixou Tweaks iOS (Aurora UI, French).
// The GestaltX notification-sound capture (device console / pairing) is not
// included; a sound can still be overridden by its exact filename.
import SwiftUI
import AVFAudio
import UniformTypeIdentifiers

@MainActor
final class AppSoundCatalogModel: ObservableObject {
    @Published private(set) var applications: [LaunchArtworkApp] = []
    @Published private(set) var scanning = false

    private let catalog: LaunchArtworkCatalogStore
    private let sounds = AppSoundStore(
        storage: KITDevice.appSupport.appendingPathComponent("Audio", isDirectory: true),
        device: KITDevice.identifier
    )
    private var installed: [String: LaunchArtworkApp] = [:]
    private var existing: Set<String> = []
    private var scannedExisting: Set<String> = []
    private let defaults = UserDefaults.standard
    private var existingCacheKey: String { "KixouTweaks.audioLibrary.existing.\(KITDevice.identifier)" }
    private var scannedCacheKey: String { "KixouTweaks.audioLibrary.scanned.\(KITDevice.identifier)" }
    private var catalogTask: Task<Void, Never>?

    init() {
        let backend = LaunchArtworkCatalogStore.Backend(inventory: LaunchArtworkCatalogStore.Backend.device.inventory, verify: { candidate in
            #if os(iOS) && !targetEnvironment(simulator)
            guard let path = GXCustomizationAccess.applicationContainer(for: candidate.app.id, hint: candidate.container) else {
                return LaunchArtworkAvailability(available: false, retryable: true)
            }
            return LaunchArtworkAvailability(available: !path.isEmpty)
            #else
            return LaunchArtworkAvailability(available: false)
            #endif
        })
        catalog = LaunchArtworkCatalogStore(
            storage: KITDevice.appSupport.appendingPathComponent("AudioCatalog-v2", isDirectory: true),
            device: KITDevice.identifier,
            backend: backend
        )
        existing = Set(defaults.stringArray(forKey: existingCacheKey) ?? [])
        scannedExisting = Set(defaults.stringArray(forKey: scannedCacheKey) ?? [])
    }

    func refresh(force: Bool = false) {
        guard catalogTask == nil else { return }
        if force { scannedExisting.removeAll() }
        scanning = true
        catalogTask = Task {
            for await event in catalog.events(force: force) {
                if Task.isCancelled { break }
                switch event {
                case .snapshot(let apps):
                    installed = Dictionary(apps.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
                case .upsert(let app):
                    installed[app.id] = app
                case .remove(let id):
                    installed[id] = nil
                    existing.remove(id)
                    scannedExisting.remove(id)
                }
                recompute()
            }
            await scanExisting()
            saveScanCache()
            scanning = false
            catalogTask = nil
        }
    }

    var otherApps: [LaunchArtworkApp] {
        installed.values.filter { !existing.contains($0.id) }.sorted(by: LaunchArtworkAppOrder.before)
    }

    private func scanExisting() async {
        let candidates = installed.values
            .filter { !scannedExisting.contains($0.id) }
            .sorted(by: LaunchArtworkAppOrder.before)
        for app in candidates {
            if Task.isCancelled { return }
            do {
                let result = try await sounds.scan(app)
                if result.files.isEmpty { existing.remove(app.id) }
                else { existing.insert(app.id) }
                if !result.partial { scannedExisting.insert(app.id) }
                recompute()
            } catch is CancellationError {
                return
            } catch {
                // Laisse l'app non scannée et garde l'état connu précédent.
            }
        }
    }

    private func recompute() {
        applications = installed.values.filter { existing.contains($0.id) }.sorted(by: LaunchArtworkAppOrder.before)
    }

    private func saveScanCache() {
        defaults.set(Array(existing), forKey: existingCacheKey)
        defaults.set(Array(scannedExisting), forKey: scannedCacheKey)
    }
}

@MainActor
final class AppSoundModel: ObservableObject {
    @Published private(set) var files: [AppSoundEntry] = []
    @Published private(set) var partial = false
    @Published private(set) var busy = false
    @Published private(set) var selection: AppSoundSelection?
    @Published private(set) var draft: Data?
    @Published private(set) var draftNamed: Data?
    @Published var message: String?

    private var player: AVAudioPlayer?
    private let store = AppSoundStore(
        storage: KITDevice.appSupport.appendingPathComponent("Audio", isDirectory: true),
        device: KITDevice.identifier
    )

    func scan(_ app: LaunchArtworkApp) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let result = try await store.scan(app)
            files = result.files
            partial = result.partial
        } catch {
            TweakLogStore.shared.log("[audio] scan \(app.id) échoué : \(error.localizedDescription)")
            message = error.localizedDescription
        }
    }

    func select(_ entry: AppSoundEntry, app: LaunchArtworkApp) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        stop()
        draft = nil
        selection = nil
        do {
            selection = try await store.select(entry, app: app)
        } catch {
            TweakLogStore.shared.log("[audio] sélection \(app.id)/\(entry.path) échouée : \(error.localizedDescription)")
            message = error.localizedDescription
        }
    }

    func choose(_ url: URL) async {
        guard !busy, let selection else { return }
        busy = true
        defer { busy = false }
        stop()
        do { draft = try await store.prepare(url, selection: selection) }
        catch { message = error.localizedDescription }
    }

    func chooseNamed(_ url: URL, name: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        stop()
        do { draftNamed = try await store.prepareNamed(url, name: name) }
        catch { message = error.localizedDescription }
    }

    func createNamed(_ name: String, app: LaunchArtworkApp) async -> Bool {
        guard !busy, let data = draftNamed else { return false }
        busy = true
        defer { busy = false }
        stop()
        do {
            try await store.createNamed(name, data: data, app: app)
            draftNamed = nil
            message = "Son remplacé."
            return true
        } catch {
            TweakLogStore.shared.log("[audio] création \(app.id)/\(name) échouée : \(error.localizedDescription)")
            message = error.localizedDescription
            return false
        }
    }

    func play(replacement: Bool) {
        let data: Data?
        if replacement { data = draft ?? draftNamed } else { data = selection?.current.data }
        guard let data else { return }
        do {
            stop()
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            player = try AVAudioPlayer(data: data)
            guard player?.play() == true else {
                throw CustomizationFailure("Ce format audio n'est pas pris en charge.")
            }
        } catch {
            message = error.localizedDescription
        }
    }

    func stop() {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func discard() {
        stop()
        draft = nil
        draftNamed = nil
    }

    func apply(_ app: LaunchArtworkApp, restore: Bool = false) async {
        guard !busy, let selection else { return }
        busy = true
        defer { busy = false }
        stop()
        do {
            if restore {
                try await store.restore(selection, app: app)
            } else if let draft {
                try await store.apply(draft, selection: selection, app: app)
            } else {
                return
            }
            draft = nil
            let result = try await store.scan(app)
            files = result.files
            partial = result.partial
            if let entry = files.first(where: { $0.id == selection.entry.id }) {
                self.selection = try await store.select(entry, app: app)
            } else {
                self.selection = nil
            }
            message = restore ? "Son d'origine restauré." : "Son remplacé."
        } catch {
            TweakLogStore.shared.log("[audio] \(restore ? "restauration" : "application") \(app.id)/\(selection.entry.path) échouée : \(error.localizedDescription)")
            message = error.localizedDescription
        }
    }

    func openApp(_ app: LaunchArtworkApp) {
        if !KITOpenApplication(app.id) {
            message = "L'app n'a pas pu être ouverte. Ouvre-la manuellement."
        }
    }
}

struct AppAudioLibraryView: View {
    @StateObject private var catalog = AppSoundCatalogModel()
    @State private var search = ""
    @State private var showOther = false

    private func filtered(_ apps: [LaunchArtworkApp]) -> [LaunchArtworkApp] {
        guard !search.isEmpty else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.id.localizedCaseInsensitiveContains(search)
        }
    }

    private var existingApps: [LaunchArtworkApp] { filtered(catalog.applications) }
    private var otherApps: [LaunchArtworkApp] { filtered(catalog.otherApps) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                introCard
                if catalog.scanning && catalog.applications.isEmpty {
                    KixouCard {
                        HStack(spacing: 10) {
                            ProgressView().tint(KixouTheme.accent)
                            Text("Recherche des sons de notification…")
                                .font(.system(size: 12.5))
                                .foregroundStyle(KixouTheme.secondary)
                        }
                    }
                } else {
                    existingCard
                }
                otherCard
                Text("Les fichiers modifiés sont sauvegardés à côté de l'original (.bak) et peuvent être restaurés. Les formats MP3, FLAC et AAC ne sont pas convertis : importe un son du même format, de la même fréquence et du même nombre de canaux. Les apps absentes de la liste peuvent être ouvertes dans « Autres apps » pour ajouter un son par son nom exact.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, KixouSpace.page)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(KixouBackground())
        .navigationTitle("Audio des apps")
        .navigationBarTitleDisplayMode(.inline)
        .task { catalog.refresh() }
    }

    private var introCard: some View {
        KixouCard(title: "App Audio Library", icon: "speaker.wave.2",
                  badge: catalog.scanning ? "RECHERCHE…" : "\(catalog.applications.count) APP\(catalog.applications.count > 1 ? "S" : "")",
                  badgeTone: .orange) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Remplace les sons de notification d'une app. La liste montre les apps dont un dossier Sound ou Sounds contient déjà des fichiers audio.")
                    .font(.system(size: 12))
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                KITTextField(placeholder: "Rechercher une app", text: $search, monospaced: false)
                HStack(spacing: 8) {
                    MiniButton(title: "Relire", icon: "arrow.clockwise", tone: .orange) {
                        catalog.refresh(force: true)
                    }
                    .disabled(catalog.scanning)
                    if catalog.scanning { ProgressView().tint(KixouTheme.accent) }
                }
            }
        }
    }

    private var existingCard: some View {
        KixouCard(title: "Sons existants", icon: "waveform") {
            if existingApps.isEmpty {
                EmptyStateRow(text: search.isEmpty
                              ? "Aucune app avec des sons de notification trouvée."
                              : "Aucune app ne correspond à la recherche.")
            } else {
                VStack(spacing: 4) {
                    ForEach(Array(existingApps.enumerated()), id: \.element.id) { index, app in
                        appRow(app, icon: "speaker.wave.2", tone: .orange)
                        if index < existingApps.count - 1 { Hairline() }
                    }
                }
            }
        }
    }

    private var otherCard: some View {
        KixouCard(title: "Autres apps", icon: "square.grid.2x2",
                  badge: "\(catalog.otherApps.count)", badgeTone: .neutral) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Ces apps n'ont pas de son détecté dans Sound ou Sounds. Tu peux quand même ouvrir l'app pour créer un son personnalisé avec son nom exact.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                MiniButton(title: showOther ? "Masquer les apps" : "Afficher les apps",
                           icon: showOther ? "chevron.up" : "chevron.down") {
                    withAnimation(.snappy(duration: 0.2)) { showOther.toggle() }
                }
                if showOther {
                    if otherApps.isEmpty {
                        EmptyStateRow(text: "Aucune autre app.")
                    } else {
                        VStack(spacing: 4) {
                            ForEach(Array(otherApps.enumerated()), id: \.element.id) { index, app in
                                appRow(app, icon: "app", tone: .cyan)
                                if index < otherApps.count - 1 { Hairline() }
                            }
                        }
                    }
                }
            }
        }
    }

    private func appRow(_ app: LaunchArtworkApp, icon: String, tone: KixouTone) -> some View {
        NavigationLink {
            AppSoundFilesView(app: app)
        } label: {
            KixouLinkRow(title: app.name, subtitle: app.id, icon: icon, tone: tone)
        }
        .buttonStyle(KixouPressStyle())
    }
}

private struct AppSoundFilesView: View {
    let app: LaunchArtworkApp
    @StateObject private var model = AppSoundModel()
    @State private var search = ""
    @State private var newName = ""
    @State private var showNamedImporter = false
    @State private var confirmCreate = false

    private var trimmedName: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var filteredFiles: [AppSoundEntry] {
        guard !search.isEmpty else { return model.files }
        return model.files.filter { $0.path.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                infoCard
                filesCard
                newSoundCard
                Text("Un son inclus dans l'app (absent de la liste) peut être remplacé par un fichier du même nom placé dans Library/Sounds. « Restaurer » supprime ce fichier ajouté ou remet l'original sauvegardé. Ouvre l'app après modification pour entendre le nouveau son.")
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
        .fileImporter(isPresented: $showNamedImporter, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result {
                let name = trimmedName
                Task { await model.chooseNamed(url, name: name) }
            } else if case .failure(let error) = result, (error as NSError).code != CocoaError.userCancelled.rawValue {
                model.message = error.localizedDescription
            }
        }
        .kitAlert("Audio des apps", message: $model.message)
        .alert("Créer ce remplacement ?", isPresented: $confirmCreate) {
            Button("Annuler", role: .cancel) {}
            Button("Créer") {
                let name = trimmedName
                Task {
                    if await model.createNamed(name, app: app) {
                        newName = ""
                        await model.scan(app)
                    }
                }
            }
        } message: {
            Text("Le son est écrit dans Library/Sounds/\(trimmedName). Un fichier .bak mémorise qu'aucun original existait.")
        }
        .onAppear {
            Task { await model.scan(app) }
        }
    }

    private var infoCard: some View {
        KixouCard(title: "App", icon: "app",
                  badge: "\(model.files.count) SON\(model.files.count > 1 ? "S" : "")", badgeTone: .orange) {
            VStack(alignment: .leading, spacing: 10) {
                KITInfoRow(label: "Nom", value: app.name)
                KITInfoRow(label: "Identifiant", value: app.id)
                HStack(spacing: 8) {
                    MiniButton(title: "Ouvrir l'app", icon: "arrow.up.right.square", tone: .cyan) {
                        model.openApp(app)
                    }
                    MiniButton(title: "Relire", icon: "arrow.clockwise", tone: .orange) {
                        Task { await model.scan(app) }
                    }
                    .disabled(model.busy)
                    if model.busy { ProgressView().tint(KixouTheme.accent) }
                }
            }
        }
    }

    private var filesCard: some View {
        KixouCard(title: "Sons", icon: "waveform") {
            VStack(alignment: .leading, spacing: 10) {
                if model.files.count > 6 {
                    KITTextField(placeholder: "Filtrer les sons", text: $search, monospaced: false)
                }
                if model.partial {
                    KITNotice(text: "Certains dossiers n'ont pas pu être lus ou la limite de lecture est atteinte.", tone: .yellow, icon: "info.circle.fill")
                }
                if model.files.isEmpty {
                    EmptyStateRow(text: model.busy ? "Lecture des sons…" : "Aucun son trouvé dans Library/Sounds, Library/Sound, Sounds ou Sound.")
                } else if filteredFiles.isEmpty {
                    EmptyStateRow(text: "Aucun son ne correspond au filtre.")
                } else {
                    VStack(spacing: 4) {
                        ForEach(Array(filteredFiles.enumerated()), id: \.element.id) { index, entry in
                            NavigationLink {
                                AppSoundEditorView(app: app, entry: entry)
                            } label: {
                                KixouLinkRow(title: (entry.path as NSString).lastPathComponent,
                                             subtitle: entry.group.map { $0 + " / " + entry.path } ?? entry.path,
                                             icon: "speaker.wave.2", badge: KITFormat.bytes(Int(entry.bytes)), tone: .orange)
                            }
                            .buttonStyle(KixouPressStyle())
                            if index < filteredFiles.count - 1 { Hairline() }
                        }
                    }
                }
                if !model.files.isEmpty {
                    Text("Tous les sons listés ne sont pas forcément le son de notification actuel. Écoute-les avant de remplacer celui qui convient.")
                        .font(.system(size: 11))
                        .foregroundStyle(KixouTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var newSoundCard: some View {
        KixouCard(title: "Nouveau son", icon: "plus.circle") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Pour remplacer un son de notification inclus dans l'app et absent de la liste, saisis son nom de fichier exact avec son extension (ex. sms-received.caf), puis choisis un audio. Le son est écrit dans Library/Sounds.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                KITTextField(placeholder: "Nom exact (ex. received.caf)", text: $newName, monospaced: false)
                HStack(spacing: 8) {
                    MiniButton(title: "Choisir un audio", icon: "square.and.arrow.down", tone: .purple) {
                        showNamedImporter = true
                    }
                    .disabled(model.busy || trimmedName.isEmpty)
                    if model.draftNamed != nil {
                        MiniButton(title: "Écouter", icon: "play.fill", tone: .cyan) { model.play(replacement: true) }
                        MiniButton(title: "Abandonner", icon: "xmark", tone: .red) { model.discard() }
                    }
                }
                if model.draftNamed != nil {
                    KITNotice(text: "Audio prêt. Crée le remplacement pour l'écrire dans Library/Sounds.", tone: .purple, icon: "checkmark.circle.fill")
                    ActionButton(title: "Créer le remplacement", icon: "checkmark.circle.fill", tone: .green, compact: true) {
                        confirmCreate = true
                    }
                    .disabled(model.busy || trimmedName.isEmpty)
                }
            }
        }
    }
}

private struct AppSoundEditorView: View {
    let app: LaunchArtworkApp
    let entry: AppSoundEntry
    @StateObject private var model = AppSoundModel()
    @State private var showImporter = false
    @State private var confirmsApply = false
    @State private var confirmsRestore = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                infoCard
                listenCard
                applyCard
                Text("Le remplacement garde le format, la fréquence et le nombre de canaux du son d'origine. Les formats MP3, FLAC et AAC doivent être importés tels quels. L'original est copié dans un fichier .bak à côté du son avant toute écriture.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, KixouSpace.page)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(KixouBackground())
        .navigationTitle((entry.path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result {
                Task { await model.choose(url) }
            } else if case .failure(let error) = result, (error as NSError).code != CocoaError.userCancelled.rawValue {
                model.message = error.localizedDescription
            }
        }
        .kitAlert("Audio des apps", message: $model.message)
        .alert("Appliquer ce remplacement ?", isPresented: $confirmsApply) {
            Button("Annuler", role: .cancel) {}
            Button("Appliquer") { Task { await model.apply(app) } }
        } message: {
            Text("Le son de notification est remplacé. L'original est sauvegardé à côté du fichier.")
        }
        .alert("Restaurer le son d'origine ?", isPresented: $confirmsRestore) {
            Button("Annuler", role: .cancel) {}
            Button("Restaurer") { Task { await model.apply(app, restore: true) } }
        } message: {
            Text("Le fichier d'origine est remis en place ou le son ajouté est supprimé.")
        }
        .task { await model.select(entry, app: app) }
        .onDisappear { model.stop() }
    }

    private var infoCard: some View {
        KixouCard(title: "Son", icon: "waveform") {
            VStack(alignment: .leading, spacing: 10) {
                KITInfoRow(label: "App", value: app.name)
                KITInfoRow(label: "Chemin", value: entry.group.map { $0 + " / " + entry.path } ?? entry.path)
                KITInfoRow(label: "Taille", value: KITFormat.bytes(Int(entry.bytes)))
                if let duration = model.selection?.duration {
                    KITInfoRow(label: "Durée", value: String(format: "%.2f s", duration))
                }
                if model.selection?.canRestore == true {
                    KITNotice(text: "Une sauvegarde d'origine est disponible pour ce son.", tone: .green, icon: "checkmark.circle.fill")
                }
            }
        }
    }

    private var listenCard: some View {
        KixouCard(title: "Écouter et choisir", icon: "play.circle") {
            VStack(alignment: .leading, spacing: 10) {
                if model.busy {
                    HStack(spacing: 8) {
                        ProgressView().tint(KixouTheme.accent)
                        Text("Traitement…")
                            .font(.system(size: 12))
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
                ActionButton(title: "Écouter le son actuel", icon: "play.fill", tone: .cyan, compact: true) {
                    model.play(replacement: false)
                }
                .disabled(model.selection == nil || model.busy)
                ActionButton(title: "Choisir un audio", icon: "square.and.arrow.down", tone: .purple, filled: false, compact: true) {
                    showImporter = true
                }
                .disabled(model.selection == nil || model.busy)
                if model.draft != nil {
                    KITNotice(text: "Nouvel audio prêt. Écoute-le puis applique le remplacement.", tone: .purple, icon: "music.note")
                    ActionButton(title: "Écouter le remplaçant", icon: "play.fill", tone: .cyan, compact: true) {
                        model.play(replacement: true)
                    }
                    .disabled(model.busy)
                    MiniButton(title: "Abandonner", icon: "xmark", tone: .red) { model.discard() }
                        .disabled(model.busy)
                }
            }
        }
    }

    private var applyCard: some View {
        KixouCard(title: "Appliquer", icon: "checkmark.seal") {
            VStack(alignment: .leading, spacing: 10) {
                ActionButton(title: model.busy ? "Traitement…" : "Appliquer le remplacement", icon: "checkmark.circle.fill", tone: .green) {
                    KixouHaptics.tap()
                    confirmsApply = true
                }
                .disabled(model.draft == nil || model.busy)
                MiniButton(title: "Restaurer l'original", icon: "arrow.uturn.backward", tone: .orange) {
                    confirmsRestore = true
                }
                .disabled(model.selection?.canRestore != true || model.busy)
            }
        }
    }
}
