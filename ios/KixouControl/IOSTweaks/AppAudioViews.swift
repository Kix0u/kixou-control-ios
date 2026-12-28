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
            TweakLogStore.shared.log(T("[audio] scan %@ échoué : %@", String(describing: app.id), String(describing: error.localizedDescription)))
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
            TweakLogStore.shared.log(T("[audio] sélection %@/%@ échouée : %@", String(describing: app.id), String(describing: entry.path), String(describing: error.localizedDescription)))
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
            message = T("Son remplacé.")
            return true
        } catch {
            TweakLogStore.shared.log(T("[audio] création %@/%@ échouée : %@", String(describing: app.id), String(describing: name), String(describing: error.localizedDescription)))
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
                throw CustomizationFailure(T("Ce format audio n'est pas pris en charge."))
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
            message = restore ? T("Son d'origine restauré.") : T("Son remplacé.")
        } catch {
            TweakLogStore.shared.log(T("[audio] %@ %@/%@ échouée : %@", String(describing: restore ? T("restauration") : "application"), String(describing: app.id), String(describing: selection.entry.path), String(describing: error.localizedDescription)))
            message = error.localizedDescription
        }
    }

    func openApp(_ app: LaunchArtworkApp) {
        if !KITOpenApplication(app.id) {
            message = T("L'app n'a pas pu être ouverte. Ouvrez-la manuellement.")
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
        List {
            Section {
                Text(T("Remplace les sons de notification d'une app. La liste montre les apps dont un dossier Sound ou Sounds contient déjà des fichiers audio."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if catalog.scanning && catalog.applications.isEmpty {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(T("Recherche des sons de notification…"))
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
            } else {
                Section(T("Sons existants")) {
                    if existingApps.isEmpty {
                        EmptyStateRow(text: search.isEmpty
                                      ? T("Aucune app avec des sons de notification trouvée.")
                                      : T("Aucune app ne correspond à la recherche."))
                    } else {
                        ForEach(existingApps) { app in
                            NavigationLink {
                                AppSoundFilesView(app: app)
                            } label: {
                                KixouLinkRow(title: app.name, subtitle: app.id, icon: "speaker.wave.2", tone: .orange)
                            }
                        }
                    }
                }
            }
            Section {
                Text(T("Ces apps n'ont pas de son détecté dans Sound ou Sounds. Vous pouvez quand même ouvrir l'app pour créer un son personnalisé avec son nom exact."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    withAnimation { showOther.toggle() }
                } label: {
                    Label(showOther ? T("Masquer les apps") : T("Afficher les apps"),
                          systemImage: showOther ? "chevron.up" : "chevron.down")
                }
                if showOther {
                    if otherApps.isEmpty {
                        EmptyStateRow(text: T("Aucune autre app."))
                    } else {
                        ForEach(otherApps) { app in
                            NavigationLink {
                                AppSoundFilesView(app: app)
                            } label: {
                                KixouLinkRow(title: app.name, subtitle: app.id, icon: "app", tone: .cyan)
                            }
                        }
                    }
                }
            } header: {
                HStack(spacing: 6) {
                    Text(T("Autres apps"))
                    Spacer(minLength: 4)
                    TechBadge(text: "\(catalog.otherApps.count)")
                }
            }
            Section {
                Text(T("Les fichiers modifiés sont sauvegardés à côté de l'original (.bak) et peuvent être restaurés. Les formats MP3, FLAC et AAC ne sont pas convertis : importez un son du même format, de la même fréquence et du même nombre de canaux."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .searchable(text: $search, prompt: Text(T("Rechercher une app")))
        .navigationTitle(T("Audio des apps"))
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
        .task { catalog.refresh() }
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
        List {
            Section {
                KITInfoRow(label: T("Nom"), value: app.name)
                KITInfoRow(label: T("Identifiant"), value: app.id)
                Button {
                    model.openApp(app)
                } label: {
                    Label(T("Ouvrir l'app"), systemImage: "arrow.up.right.square")
                }
                Button {
                    Task { await model.scan(app) }
                } label: {
                    Label(T("Relire"), systemImage: "arrow.clockwise")
                }
                .disabled(model.busy)
                if model.busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(T("Traitement…"))
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
            } header: {
                Text(verbatim: "App")
            }
            Section {
                if model.partial {
                    KITNotice(text: T("Certains dossiers n'ont pas pu être lus ou la limite de lecture est atteinte."), tone: .yellow, icon: "info.circle.fill")
                }
                if model.files.isEmpty {
                    EmptyStateRow(text: model.busy ? T("Lecture des sons…") : T("Aucun son trouvé dans Library/Sounds, Library/Sound, Sounds ou Sound."))
                } else if filteredFiles.isEmpty {
                    EmptyStateRow(text: T("Aucun son ne correspond au filtre."))
                } else {
                    ForEach(filteredFiles) { entry in
                        NavigationLink {
                            AppSoundEditorView(app: app, entry: entry)
                        } label: {
                            KixouLinkRow(title: (entry.path as NSString).lastPathComponent,
                                         subtitle: entry.group.map { $0 + " / " + entry.path } ?? entry.path,
                                         icon: "speaker.wave.2", badge: KITFormat.bytes(Int(entry.bytes)), tone: .orange)
                        }
                    }
                }
            } header: {
                Text(T("Sons (%@)", String(describing: model.files.count)))
            } footer: {
                if !model.files.isEmpty {
                    Text(T("Tous les sons listés ne sont pas forcément le son de notification actuel. Écoute-les avant de remplacer celui qui convient."))
                }
            }
            Section {
                Text(T("Pour remplacer un son de notification inclus dans l'app et absent de la liste, saisissez son nom de fichier exact avec son extension (ex. sms-received.caf), puis choisissez un audio. Le son est écrit dans Library/Sounds."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField(T("Nom exact (ex. received.caf)"), text: $newName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    showNamedImporter = true
                } label: {
                    Label(T("Choisir un audio"), systemImage: "square.and.arrow.down")
                }
                .disabled(model.busy || trimmedName.isEmpty)
                if model.draftNamed != nil {
                    KITNotice(text: T("Audio prêt. Créez le remplacement pour l'écrire dans Library/Sounds."), tone: .purple, icon: "checkmark.circle.fill")
                    Button {
                        model.play(replacement: true)
                    } label: {
                        Label(T("Écouter"), systemImage: "play.fill")
                    }
                    Button(role: .destructive) {
                        model.discard()
                    } label: {
                        Label("Abandonner", systemImage: "xmark")
                    }
                    Button {
                        confirmCreate = true
                    } label: {
                        Label(T("Créer le remplacement"), systemImage: "checkmark.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(KixouTheme.green)
                    .disabled(model.busy || trimmedName.isEmpty)
                }
            } header: {
                Text(T("Nouveau son"))
            }
            Section {
                Text(T("« Restaurer » supprime un fichier ajouté ou remet l'original sauvegardé. Ouvrez l'app après modification pour entendre le nouveau son."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .searchable(text: $search, prompt: Text(T("Filtrer les sons")))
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
        .kitAlert(T("Audio des apps"), message: $model.message)
        .alert(T("Créer ce remplacement ?"), isPresented: $confirmCreate) {
            Button(T("Annuler"), role: .cancel) {}
            Button(T("Créer")) {
                let name = trimmedName
                Task {
                    if await model.createNamed(name, app: app) {
                        newName = ""
                        await model.scan(app)
                    }
                }
            }
        } message: {
            Text(T("Le son est écrit dans Library/Sounds/%@. Un fichier .bak mémorise qu'aucun original existait.", String(describing: trimmedName)))
        }
        .onAppear {
            Task { await model.scan(app) }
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
        List {
            Section(T("Son")) {
                KITInfoRow(label: "App", value: app.name)
                KITInfoRow(label: T("Chemin"), value: entry.group.map { $0 + " / " + entry.path } ?? entry.path)
                KITInfoRow(label: T("Taille"), value: KITFormat.bytes(Int(entry.bytes)))
                if let duration = model.selection?.duration {
                    KITInfoRow(label: T("Durée"), value: String(format: "%.2f s", duration))
                }
                if model.selection?.canRestore == true {
                    KITNotice(text: T("Une sauvegarde d'origine est disponible pour ce son."), tone: .green, icon: "checkmark.circle.fill")
                }
            }
            Section(T("Écouter et choisir")) {
                if model.busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(T("Traitement…"))
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
                Button {
                    model.play(replacement: false)
                } label: {
                    Label(T("Écouter le son actuel"), systemImage: "play.fill")
                }
                .disabled(model.selection == nil || model.busy)
                Button {
                    showImporter = true
                } label: {
                    Label(T("Choisir un audio"), systemImage: "square.and.arrow.down")
                }
                .disabled(model.selection == nil || model.busy)
                if model.draft != nil {
                    KITNotice(text: T("Nouvel audio prêt. Écoutez-le puis appliquez le remplacement."), tone: .purple, icon: "music.note")
                    Button {
                        model.play(replacement: true)
                    } label: {
                        Label(T("Écouter le remplaçant"), systemImage: "play.fill")
                    }
                    .disabled(model.busy)
                    Button(role: .destructive) {
                        model.discard()
                    } label: {
                        Label("Abandonner", systemImage: "xmark")
                    }
                    .disabled(model.busy)
                }
            }
            Section(T("Appliquer")) {
                Button {
                    KixouHaptics.tap()
                    confirmsApply = true
                } label: {
                    Label(model.busy ? T("Traitement…") : T("Appliquer le remplacement"), systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(KixouTheme.green)
                .disabled(model.draft == nil || model.busy)
                Button {
                    confirmsRestore = true
                } label: {
                    Label(T("Restaurer l'original"), systemImage: "arrow.uturn.backward")
                }
                .disabled(model.selection?.canRestore != true || model.busy)
            }
            Section {
                Text(T("Le remplacement garde le format, la fréquence et le nombre de canaux du son d'origine. L'original est copié dans un fichier .bak à côté du son avant toute écriture."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .navigationTitle((entry.path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result {
                Task { await model.choose(url) }
            } else if case .failure(let error) = result, (error as NSError).code != CocoaError.userCancelled.rawValue {
                model.message = error.localizedDescription
            }
        }
        .kitAlert(T("Audio des apps"), message: $model.message)
        .alert(T("Appliquer ce remplacement ?"), isPresented: $confirmsApply) {
            Button(T("Annuler"), role: .cancel) {}
            Button(T("Appliquer")) { Task { await model.apply(app) } }
        } message: {
            Text(T("Le son de notification est remplacé. L'original est sauvegardé à côté du fichier."))
        }
        .alert(T("Restaurer le son d'origine ?"), isPresented: $confirmsRestore) {
            Button(T("Annuler"), role: .cancel) {}
            Button(T("Restaurer")) { Task { await model.apply(app, restore: true) } }
        } message: {
            Text(T("Le fichier d'origine est remis en place ou le son ajouté est supprimé."))
        }
        .task { await model.select(entry, app: app) }
        .onDisappear { model.stop() }
    }
}
