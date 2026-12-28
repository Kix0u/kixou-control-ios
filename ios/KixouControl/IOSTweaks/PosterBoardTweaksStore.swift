// SPDX-License-Identifier: GPL-3.0-only
// PosterBoard wallpaper tweaks adapted from Erosion PBHandler / PosterBoardView
// (lunginspector, GNU GPL v3) and GestaltX's Clear Collections (Pocket Poster).
import Foundation
import SwiftUI
import Combine
import ObjectiveC.runtime
import Darwin

enum PBPath: String, Codable, CaseIterable, Identifiable {
    case wpKit, mercury, photos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wpKit: return "Collections"
        case .mercury: return "Mercury"
        case .photos: return T("Photos / Vidéos")
        }
    }

    var relativePath: String {
        switch self {
        case .wpKit: return "Library/Application Support/PRBPosterExtensionDataStore/61/Extensions/com.apple.WallpaperKit.CollectionsPoster/descriptors"
        case .mercury: return "Library/Application Support/PRBPosterExtensionDataStore/61/Extensions/com.apple.MercuryPoster/descriptors"
        case .photos: return "Library/Application Support/PRBPosterExtensionDataStore/61/Extensions/com.apple.PhotosUIPrivate.PhotosPosterProvider/descriptors"
        }
    }
}

struct TendiesPack: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var folderName: String
    var descrNames: [String]
    var isOn = false
    var target: PBPath = .wpKit
}

/// Clear Collections — re-applies the current system language through
/// Settings' IPSettingsUtilities so PosterBoard rebuilds its collections.
enum PosterCollections {
    static func currentLanguage() -> String? {
        UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first ?? Locale.preferredLanguages.first
    }

    static func reset(language: String) -> Bool {
        if objc_getClass("IPSettingsUtilities") == nil {
            _ = dlopen("/System/Library/PrivateFrameworks/InternationalSupport.framework/InternationalSupport", RTLD_NOW)
        }
        guard let cls = objc_getClass("IPSettingsUtilities") as? NSObject else { return false }
        let selector = NSSelectorFromString("setLanguage:")
        guard cls.responds(to: selector) else { return false }
        _ = cls.perform(selector, with: language)
        return true
    }
}

@MainActor
final class PosterBoardTweaksStore: ObservableObject {
    @Published var packs: [TendiesPack] = [] {
        didSet { if loaded { persist() } }
    }
    @Published var isBusy = false
    @Published var message: String?
    @Published var lastActionSucceeded = false

    private let defaults = UserDefaults.standard
    private let storageKey = "kit_posterboard_packs"
    private var loaded = false

    init() {
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([TendiesPack].self, from: data) {
            packs = decoded
        }
        loaded = true
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(packs) { defaults.set(data, forKey: storageKey) }
    }

    var wallpapersRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Tweaks/PosterBoard", isDirectory: true)
    }

    var packsFolder: URL { wallpapersRoot.appendingPathComponent("Wallpapers", isDirectory: true) }

    func ensureFolders() {
        let fm = FileManager.default
        try? fm.createDirectory(at: packsFolder, withIntermediateDirectories: true)
    }

    var enabledDescriptorCount: Int {
        packs.filter(\.isOn).reduce(0) { $0 + $1.descrNames.count }
    }

    // MARK: - Import

    func importTendies(from url: URL) async {
        guard !isBusy else { return }
        isBusy = true
        message = nil
        defer { isBusy = false }
        ensureFolders()
        let root = packsFolder
        let result: Result<TendiesPack, Error> = await Task.detached(priority: .userInitiated) {
            do { return .success(try Self.makePack(from: url, packsRoot: root)) }
            catch { return .failure(error) }
        }.value
        switch result {
        case .success(let pack):
            packs.append(pack)
            lastActionSucceeded = true
            message = T("Paquet importé : %@ (%@ wallpaper%@).", String(describing: pack.name), String(describing: pack.descrNames.count), String(describing: pack.descrNames.count > 1 ? "s" : ""))
            TweakLogStore.shared.log("[posterboard] import \(pack.name) → \(pack.target.rawValue)")
        case .failure(let error):
            lastActionSucceeded = false
            message = T("Import .tendies impossible : %@", String(describing: error.localizedDescription))
            TweakLogStore.shared.log(T("[posterboard] import échoué : %@", String(describing: error.localizedDescription)))
        }
    }

    private nonisolated static func makePack(from source: URL, packsRoot: URL) throws -> TendiesPack {
        let fm = FileManager.default
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let raw = fm.temporaryDirectory.appendingPathComponent("ImportedTendies_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: raw) }
        try KITZip.extract(source, to: raw)

        var rootURLs = try fm.contentsOfDirectory(at: raw, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
        guard !rootURLs.isEmpty else { throw KITFailure(T("Archive vide.")) }
        // Some packs nest everything inside a single top-level folder.
        if let nested = rootURLs.first(where: {
            !$0.lastPathComponent.localizedCaseInsensitiveContains("descriptor")
                && !$0.lastPathComponent.localizedCaseInsensitiveContains("container")
                && !$0.lastPathComponent.localizedCaseInsensitiveContains("__MACOSX")
        }) {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: nested.path, isDirectory: &isDir), isDir.boolValue,
               let children = try? fm.contentsOfDirectory(at: nested, includingPropertiesForKeys: nil, options: .skipsHiddenFiles),
               !children.isEmpty {
                rootURLs = children
            }
        }

        var target = PBPath.wpKit
        var descriptorURLs: [URL] = []

        for dir in rootURLs {
            let name = dir.lastPathComponent.lowercased()
            guard name.contains("descriptor") || name.contains("ordered-descriptor") || name.contains("video-descriptor") else { continue }
            if name.contains("video-descriptor") { target = .photos }
            if let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
                if children.contains(where: { $0.lastPathComponent == "VideoCAML" }) { target = .photos }
                descriptorURLs = children
                break
            }
        }

        if descriptorURLs.isEmpty, let container = rootURLs.first(where: { $0.lastPathComponent.localizedCaseInsensitiveContains("container") }) {
            for candidate in [PBPath.wpKit, .mercury, .photos] {
                let url = container.appendingPathComponent(candidate.relativePath)
                if fm.fileExists(atPath: url.path),
                   let children = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
                    target = candidate
                    descriptorURLs = children
                    break
                }
            }
        }

        guard !descriptorURLs.isEmpty else {
            throw KITFailure(T("Aucun descriptor trouvé dans l'archive .tendies."))
        }
        guard descriptorURLs.count <= 50 else { throw KITFailure(T("Trop de wallpapers dans ce paquet (50 maximum).")) }

        let name = source.deletingPathExtension().lastPathComponent
        let folderName = "ImportedTendies_\(name)_\(UUID().uuidString)"
        let destination = packsRoot.appendingPathComponent(folderName, isDirectory: true)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        var pack = TendiesPack(name: name, folderName: folderName, descrNames: [], target: target)
        for url in descriptorURLs {
            let descrName = target == .mercury ? url.lastPathComponent : UUID().uuidString
            let destURL = destination.appendingPathComponent(descrName)
            try fm.copyItem(at: url, to: destURL)
            pack.descrNames.append(descrName)
            if target != .mercury { randomizeWPIds(destURL) }
        }
        return pack
    }

    private nonisolated static func randomizeWPIds(_ descrURL: URL) {
        let fm = FileManager.default
        let identifier = Int.random(in: 9999...99999)
        var files: [URL] = []
        if let enumerator = fm.enumerator(at: descrURL, includingPropertiesForKeys: [.isRegularFileKey],
                                           options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            for case let fileURL as URL in enumerator {
                if (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                    files.append(fileURL)
                }
            }
        }
        for url in files {
            switch url.lastPathComponent {
            case "com.apple.posterkit.provider.descriptor.identifier":
                try? String(identifier).data(using: .utf8)?.write(to: url)
            case "com.apple.posterkit.provider.contents.userInfo":
                setPlistValue(url, key: "wallpaperRepresentingIdentifier", value: identifier)
            case "Wallpaper.plist":
                setPlistValue(url, key: "identifier", value: identifier)
            default:
                break
            }
        }
    }

    private nonisolated static func setPlistValue(_ url: URL, key: String, value: Any) {
        guard let data = FileManager.default.contents(atPath: url.path),
              var dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else { return }
        dict[key] = value
        guard let newData = try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0) else { return }
        try? newData.write(to: url)
    }

    // MARK: - Imported packs

    func deletePack(_ pack: TendiesPack) {
        try? FileManager.default.removeItem(at: packsFolder.appendingPathComponent(pack.folderName))
        packs.removeAll { $0.id == pack.id }
    }

    func clearImports() {
        try? FileManager.default.removeItem(at: packsFolder)
        packs = []
        ensureFolders()
    }

    // MARK: - Generated packs (video wallpapers)

    /// Adds a pack whose descriptors were generated locally (video wallpapers).
    func addGeneratedPack(from sourceDirectory: URL, name: String) throws -> TendiesPack {
        ensureFolders()
        let pack = try Self.makeGeneratedPack(from: sourceDirectory, name: name, packsRoot: packsFolder)
        packs.append(pack)
        lastActionSucceeded = true
        message = T("Paquet vidéo enregistré : %@ (%@ wallpaper%@).", String(describing: pack.name), String(describing: pack.descrNames.count), String(describing: pack.descrNames.count > 1 ? "s" : ""))
        TweakLogStore.shared.log(T("[posterboard] paquet généré %@ → %@", String(describing: pack.name), String(describing: pack.target.rawValue)))
        return pack
    }

    private nonisolated static func makeGeneratedPack(from sourceDirectory: URL, name: String, packsRoot: URL) throws -> TendiesPack {
        let fm = FileManager.default
        let folders = try fm.contentsOfDirectory(at: sourceDirectory, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !folders.isEmpty else { throw KITFailure(T("Aucun wallpaper généré.")) }
        guard folders.count <= 50 else { throw KITFailure(T("Trop de wallpapers dans ce paquet (50 maximum).")) }
        let safeName = name.isEmpty ? "Video" : name
        let folderName = "Generated_\(safeName)_\(UUID().uuidString)"
        let destination = packsRoot.appendingPathComponent(folderName, isDirectory: true)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        var pack = TendiesPack(name: name, folderName: folderName, descrNames: [], target: .wpKit)
        for url in folders {
            let descrName = UUID().uuidString
            let destURL = destination.appendingPathComponent(descrName)
            try fm.copyItem(at: url, to: destURL)
            pack.descrNames.append(descrName)
            randomizeWPIds(destURL)
        }
        return pack
    }

    // MARK: - Apply / reset

    /// Installs the selected descriptor folders in the PosterBoard container.
    func apply(_ enabled: [TendiesPack], pbContainerPath: String) async -> Bool {
        guard !isBusy else { return false }
        guard !pbContainerPath.isEmpty else {
            message = T("Conteneur PosterBoard introuvable. Lancez la recherche du conteneur puis réessayez.")
            return false
        }
        guard !enabled.isEmpty else { return false }
        isBusy = true
        lastActionSucceeded = false
        message = nil
        defer { isBusy = false }
        let container = pbContainerPath
        let root = packsFolder
        let outcome: Result<Int, Error> = await Task.detached(priority: .userInitiated) {
            do { return .success(try Self.install(enabled, container: container, packsRoot: root)) }
            catch { return .failure(error) }
        }.value
        switch outcome {
        case .success(let count):
            lastActionSucceeded = true
            message = T("%@ wallpaper%@ appliqué%@. PosterBoard va s'ouvrir : forcez sa fermeture depuis le sélecteur d'apps s'il ne se met pas à jour.", String(describing: count), String(describing: count > 1 ? "s" : ""), String(describing: count > 1 ? "s" : ""))
            TweakLogStore.shared.log(T("[posterboard] %@ wallpaper(s) appliqué(s)", String(describing: count)))
            return true
        case .failure(let error):
            message = T("Application impossible : %@", String(describing: error.localizedDescription))
            TweakLogStore.shared.log(T("[posterboard] échec apply : %@", String(describing: error.localizedDescription)))
            return false
        }
    }

    private nonisolated static func install(_ packs: [TendiesPack], container: String, packsRoot: URL) throws -> Int {
        let fm = FileManager.default
        _ = KITAccess.shared.grant(container)
        guard fm.fileExists(atPath: container) else { throw KITFailure(T("conteneur PosterBoard absent ou accès refusé")) }
        var installed = 0
        for pack in packs {
            let targetDir = URL(fileURLWithPath: container).appendingPathComponent(pack.target.relativePath, isDirectory: true)
            // Make sure the target descriptor folder exists and is writable.
            if !fm.fileExists(atPath: targetDir.path) {
                try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            }
            if !KITAccess.shared.grant(targetDir.path) {
                _ = KITAccess.shared.grantChain(targetDir.path)
            }
            guard fm.fileExists(atPath: targetDir.path) else {
                throw KITFailure(T("accès refusé à %@", String(describing: pack.target.title)))
            }
            let sourceDir = packsRoot.appendingPathComponent(pack.folderName, isDirectory: true)
            for name in pack.descrNames {
                let source = sourceDir.appendingPathComponent(name)
                guard fm.fileExists(atPath: source.path) else { continue }
                let destName = pack.target == .mercury ? source.lastPathComponent : UUID().uuidString
                let dest = targetDir.appendingPathComponent(destName)
                do {
                    try fm.copyItem(at: source, to: dest)
                    installed += 1
                } catch {
                    throw KITFailure(T("copie de %@ : %@", String(describing: name), String(describing: error.localizedDescription)))
                }
            }
        }
        return installed
    }

    func resetWallpapers(_ kind: PBPath, pbContainerPath: String) async -> Bool {
        guard !pbContainerPath.isEmpty else {
            message = T("Conteneur PosterBoard introuvable.")
            return false
        }
        isBusy = true
        defer { isBusy = false }
        let container = pbContainerPath
        let ok: Bool = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let target = URL(fileURLWithPath: container).appendingPathComponent(kind.relativePath, isDirectory: true)
            _ = KITAccess.shared.grant(container)
            if !KITAccess.shared.grant(target.path) {
                _ = KITAccess.shared.grantChain(target.path)
            }
            guard let contents = try? fm.contentsOfDirectory(at: target, includingPropertiesForKeys: nil) else {
                // Dossier déjà absent : il n'y a rien à réinitialiser.
                return !fm.fileExists(atPath: target.path)
            }
            for url in contents { try? fm.removeItem(at: url) }
            return true
        }.value
        message = ok ? T("Wallpapers %@ réinitialisés.", String(describing: kind.title)) : T("Réinitialisation %@ impossible (accès refusé).", String(describing: kind.title))
        return ok
    }

    func resetAllWallpapers(pbContainerPath: String) async {
        var allOK = true
        for kind in PBPath.allCases {
            let ok = await resetWallpapers(kind, pbContainerPath: pbContainerPath)
            if !ok { allOK = false }
        }
        if allOK { message = T("Tous les wallpapers PosterBoard ont été réinitialisés. Rouvrez PosterBoard ou faites un respring.") }
    }

    /// Pocket Poster "Reset Collections": re-applies the current language.
    func clearCollections() {
        guard let language = PosterCollections.currentLanguage() else {
            message = T("La langue système n'a pas pu être lue. Changez la langue dans Réglages puis revenez pour rafraîchir les collections.")
            return
        }
        if PosterCollections.reset(language: language) {
            message = T("Collections effacées. PosterBoard va se rafraîchir. Appliquez vos wallpapers à nouveau.")
            TweakLogStore.shared.log("[posterboard] Clear Collections (\(language))")
        } else {
            message = T("L'API de langue n'a pas pu être appelée. Dans Réglages → Général → Langue et région, changez de langue puis revenez.")
        }
    }

    func openPosterBoard() { _ = KITOpenApplication("com.apple.PosterBoard") }
    func openPhone() { _ = KITOpenApplication("com.apple.mobilephone") }
}
