// SPDX-License-Identifier: GPL-3.0-only
// File browser support for Kixou Tweaks iOS. Root list and pathleak container
// enumeration follow Erosion (lunginspector, GNU GPL v3); the UI is native
// Kixou Aurora.
import Foundation
import SwiftUI
import Combine
import UIKit

struct KitFileItem: Identifiable, Hashable {
    var id: String { path }
    let name: String
    let path: String
    let isDirectory: Bool
    let isSymlink: Bool
    let size: Int
    let modified: Date?

    var url: URL { URL(fileURLWithPath: path) }
    var ext: String { url.pathExtension.lowercased() }
    var isPlist: Bool { ext == "plist" }
    var isText: Bool {
        ["txt", "md", "log", "json", "xml", "conf", "cfg", "ini", "sh", "swift", "m", "h", "strings", "csv", "js", "css", "html", "plist"].contains(ext)
            || name.hasPrefix(".")
    }
    var icon: String {
        if isDirectory { return "folder.fill" }
        if isPlist { return "list.bullet.rectangle" }
        if ["png", "jpg", "jpeg", "heic", "gif", "webp"].contains(ext) { return "photo" }
        if isText { return "doc.text" }
        return "doc"
    }
}

struct KitRoot: Identifiable, Hashable {
    let name: String
    let path: String
    let icon: String
    var id: String { path }

    static var all: [KitRoot] {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].path
        return [
            KitRoot(name: "Ma bibliothèque (app)", path: documents, icon: "folder"),
            KitRoot(name: "Média", path: "/var/mobile/Media", icon: "photo.on.rectangle"),
            KitRoot(name: "Bibliothèque système", path: "/var/mobile/Library", icon: "books.vertical"),
            KitRoot(name: "Conteneurs d'apps", path: "/var/mobile/Containers/Data/Application", icon: "square.stack.3d.up"),
            KitRoot(name: "Groupes d'apps", path: "/var/mobile/Containers/Shared/AppGroup", icon: "square.stack"),
            KitRoot(name: "Groupes système", path: "/var/containers/Shared/SystemGroup", icon: "gearshape.2"),
            KitRoot(name: "Démons internes", path: "/var/mobile/Containers/Data/InternalDaemon", icon: "cpu"),
            KitRoot(name: "Plugins", path: "/var/mobile/Containers/Data/PluginKitPlugin", icon: "puzzlepiece.extension")
        ]
    }
}

struct FavoriteFolder: Codable, Identifiable, Hashable {
    let name: String
    let path: String
    var id: String { path }
}

@MainActor
final class FileBrowserStore: ObservableObject {
    @Published var currentPath = ""
    @Published var items: [KitFileItem] = []
    @Published var favorites: [FavoriteFolder] = []
    @Published var isBusy = false
    @Published var message: String?
    @Published var maxInode: Int {
        didSet { defaults.set(maxInode, forKey: "kit_containerMaxInode") }
    }

    private let defaults = UserDefaults.standard
    private let favoritesKey = "kit_file_favorites"
    static let maxTextSize = 2 * 1024 * 1024

    init() {
        let saved = defaults.integer(forKey: "kit_containerMaxInode")
        maxInode = saved > 0 ? saved : 7_500_000
        if let data = defaults.data(forKey: favoritesKey),
           let decoded = try? JSONDecoder().decode([FavoriteFolder].self, from: data) {
            favorites = decoded
        }
    }

    private func saveFavorites() {
        if let data = try? JSONEncoder().encode(favorites) { defaults.set(data, forKey: favoritesKey) }
    }

    func isFavorite(_ path: String) -> Bool { favorites.contains { $0.path == path } }

    func toggleFavorite(path: String, name: String) {
        if let index = favorites.firstIndex(where: { $0.path == path }) {
            favorites.remove(at: index)
        } else {
            favorites.append(FavoriteFolder(name: name, path: path))
        }
        saveFavorites()
    }

    var parentPath: String? {
        guard !currentPath.isEmpty, currentPath != "/" else { return nil }
        let parent = (currentPath as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent
    }

    // MARK: - Listing

    func open(_ path: String) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        let normalized: String = {
            var p = path.trimmingCharacters(in: .whitespacesAndNewlines)
            if p.isEmpty { return "" }
            while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
            return p
        }()
        guard !normalized.isEmpty else { return }
        let limit = maxInode
        do {
            let listed = try await Task.detached(priority: .userInitiated) {
                try Self.list(path: normalized, limit: limit)
            }.value
            currentPath = normalized
            items = listed
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }

    func reload() async {
        guard !currentPath.isEmpty else { return }
        await open(currentPath)
    }

    nonisolated static func list(path: String, limit: Int) throws -> [KitFileItem] {
        let fm = FileManager.default
        let access = KITAccess.shared
        _ = access.grant(path)
        var fullPaths: [String] = []
        if let names = try? fm.contentsOfDirectory(atPath: path) {
            fullPaths = names.map { path == "/" ? "/" + $0 : path + "/" + $0 }
        }
        if fullPaths.isEmpty {
            // Protected SystemGroup / container roots: enumerate with pathleak.
            let leaked: [String] = pathleak(path, UInt64(limit)) ?? []
            var seen = Set<String>()
            for full in leaked where !full.isEmpty {
                let parent = URL(fileURLWithPath: full).deletingLastPathComponent().path
                guard parent == path || path == "/", seen.insert(full).inserted else { continue }
                fullPaths.append(full)
            }
            if fullPaths.isEmpty {
                throw KITFailure("Dossier introuvable ou accès refusé. Augmente l'intensité pathleak dans les réglages ou ouvre un autre dossier.")
            }
        }
        var result: [KitFileItem] = []
        for full in fullPaths {
            let url = URL(fileURLWithPath: full)
            var isDir = false
            var isSymlink = false
            var size = 0
            var modified: Date?
            if let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]) {
                isDir = values.isDirectory ?? false
                isSymlink = values.isSymbolicLink ?? false
                size = values.fileSize ?? 0
                modified = values.contentModificationDate
            } else {
                var isDirectory: ObjCBool = false
                if fm.fileExists(atPath: full, isDirectory: &isDirectory) { isDir = isDirectory.boolValue }
            }
            if isSymlink {
                let destination = try? fm.destinationOfSymbolicLink(atPath: full)
                var targetIsDir: ObjCBool = false
                if let destination {
                    let resolved = destination.hasPrefix("/") ? destination : url.deletingLastPathComponent().appendingPathComponent(destination).path
                    if fm.fileExists(atPath: resolved, isDirectory: &targetIsDir) { isDir = targetIsDir.boolValue }
                }
            }
            result.append(KitFileItem(name: url.lastPathComponent, path: full, isDirectory: isDir,
                                      isSymlink: isSymlink, size: size, modified: modified))
        }
        return result.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: - Mutations

    private func sanitizedName(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else { return nil }
        return name
    }

    private func uniquePath(in directory: String, name: String) -> String {
        let fm = FileManager.default
        var candidate = directory + "/" + name
        guard fm.fileExists(atPath: candidate) else { return candidate }
        let url = URL(fileURLWithPath: name)
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var index = 2
        while true {
            let next = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
            candidate = directory + "/" + next
            if !fm.fileExists(atPath: candidate) { return candidate }
            index += 1
        }
    }

    func createFolder(named raw: String) async {
        guard let name = sanitizedName(raw), !currentPath.isEmpty else {
            message = "Nom de dossier invalide."
            return
        }
        let folder = currentPath
        let outcome: String? = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            guard KITAccess.shared.grant(folder) else { return "Accès refusé à ce dossier." }
            let target = folder + "/" + name
            guard !fm.fileExists(atPath: target) else { return "Un élément porte déjà ce nom." }
            do { try fm.createDirectory(atPath: target, withIntermediateDirectories: false); return nil }
            catch { return error.localizedDescription }
        }.value
        message = outcome
        if outcome == nil { await reload() }
    }

    func importFile(from url: URL) async {
        guard !isBusy, !currentPath.isEmpty else { return }
        isBusy = true
        defer { isBusy = false }
        let folder = currentPath
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let outcome: String? = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            guard KITAccess.shared.grant(folder) else { return "Accès refusé au dossier de destination." }
            let destination = URL(fileURLWithPath: folder).appendingPathComponent(url.lastPathComponent)
            guard !fm.fileExists(atPath: destination.path) else { return "Un fichier porte déjà ce nom dans le dossier." }
            do {
                let data = try Data(contentsOf: url)
                guard data.count <= 64 * 1024 * 1024 else { return "Fichier trop volumineux (64 Mo maximum)." }
                try data.write(to: destination, options: .atomic)
                return nil
            } catch { return error.localizedDescription }
        }.value
        message = outcome ?? "Fichier importé : \(url.lastPathComponent)."
        if outcome == nil { await reload() }
    }

    func rename(_ item: KitFileItem, to raw: String) async {
        guard let name = sanitizedName(raw), name != item.name else {
            message = "Nom invalide ou inchangé."
            return
        }
        let parent = item.url.deletingLastPathComponent().path
        let target = parent + "/" + name
        let outcome: String? = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            guard KITAccess.shared.grant(parent) else { return "Accès refusé au dossier parent." }
            guard !fm.fileExists(atPath: target) else { return "Un élément porte déjà ce nom." }
            do { try fm.moveItem(atPath: item.path, toPath: target); return nil }
            catch { return error.localizedDescription }
        }.value
        message = outcome ?? "Renommé en \(name)."
        if outcome == nil { await reload() }
    }

    func delete(_ item: KitFileItem) async -> Bool {
        let parent = item.url.deletingLastPathComponent().path
        let outcome: String? = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            guard KITAccess.shared.grant(parent) else { return "Accès refusé : impossible de supprimer." }
            do { try fm.removeItem(atPath: item.path); return nil }
            catch { return error.localizedDescription }
        }.value
        message = outcome ?? "Supprimé : \(item.name)."
        if outcome == nil {
            await reload()
            return true
        }
        return false
    }

    // MARK: - Read / write

    func readText(_ item: KitFileItem) async -> String? {
        isBusy = true
        defer { isBusy = false }
        let path = item.path
        let isPlist = item.isPlist
        let result: Result<String, Error> = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            _ = KITAccess.shared.grant(path)
            guard let data = fm.contents(atPath: path) else {
                return .failure(KITFailure("Fichier illisible."))
            }
            guard data.count <= Self.maxTextSize else {
                return .failure(KITFailure("Fichier trop volumineux pour l'éditeur (2 Mo maximum)."))
            }
            if isPlist, let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
                if let xml = try? PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0),
                   let text = String(data: xml, encoding: .utf8) {
                    return .success(text)
                }
            }
            if let text = String(data: data, encoding: .utf8) { return .success(text) }
            return .failure(KITFailure("Ce fichier n'est pas du texte UTF-8 lisible."))
        }.value
        switch result {
        case .success(let text): return text
        case .failure(let error):
            message = error.localizedDescription
            return nil
        }
    }

    func writeText(_ text: String, to item: KitFileItem) async -> Bool {
        let data = Data(text.utf8)
        guard data.count <= Self.maxTextSize else {
            message = "Contenu trop volumineux (2 Mo maximum)."
            return false
        }
        if item.isPlist || text.hasPrefix("<?xml") && text.contains("<plist") {
            guard let _ = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
                message = "Plist XML invalide : vérifie les balises avant d'enregistrer."
                return false
            }
        }
        let path = item.path
        let parent = item.url.deletingLastPathComponent().path
        let outcome: String? = await Task.detached(priority: .userInitiated) {
            guard KITAccess.shared.grant(parent) else { return "Accès refusé : impossible d'enregistrer." }
            do {
                try data.write(to: URL(fileURLWithPath: path), options: .atomic)
                guard try Data(contentsOf: URL(fileURLWithPath: path)) == data else {
                    return "La vérification après écriture a échoué."
                }
                return nil
            } catch { return error.localizedDescription }
        }.value
        if let outcome { message = outcome; return false }
        message = "Enregistré : \(item.name)."
        return true
    }

    func export(_ item: KitFileItem) async -> KITExport? {
        let path = item.path
        let name = item.name
        let result: Result<KITExport, Error> = await Task.detached(priority: .userInitiated) {
            _ = KITAccess.shared.grant(path)
            guard let data = FileManager.default.contents(atPath: path) else {
                return .failure(KITFailure("Fichier illisible."))
            }
            do { return .success(try KITTemp.write(data, name: name)) }
            catch { return .failure(error) }
        }.value
        switch result {
        case .success(let export): return export
        case .failure(let error):
            message = error.localizedDescription
            return nil
        }
    }

    func extractZip(_ item: KitFileItem) async {
        guard !item.isDirectory, item.ext == "zip" else { return }
        isBusy = true
        defer { isBusy = false }
        let parent = item.url.deletingLastPathComponent().path
        let destination = parent + "/" + item.url.deletingPathExtension().lastPathComponent
        let path = item.path
        let outcome: String? = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            guard KITAccess.shared.grant(parent) else { return "Accès refusé au dossier parent." }
            var target = destination
            var index = 2
            while fm.fileExists(atPath: target) { target = destination + " (\(index))"; index += 1 }
            do {
                try KITZip.extract(URL(fileURLWithPath: path), to: URL(fileURLWithPath: target))
                return nil
            } catch { return error.localizedDescription }
        }.value
        message = outcome ?? "Archive extraite dans \(URL(fileURLWithPath: destination).lastPathComponent)."
        if outcome == nil { await reload() }
    }
}
