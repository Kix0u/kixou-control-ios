// SPDX-License-Identifier: GPL-3.0-only
//
//  CleanerStore.swift
//  Libère de l'espace en vidant les caches par app (Library/Caches + tmp) et
//  le dossier Logs système. Les tailles sont mesurées avant suppression pour
//  que l'interface montre ce que chaque élément libérera. Tout l'accès passe
//  par Hotd0g (KITAccess). Porté de GestaltMoon (eliyaabouei-cloud) / Samae
//  (Mikasa-san), GNU GPL v3 ; adapté à KixouControl (GMApps pour les noms et
//  conteneurs LaunchServices, TweakLogStore pour le journal).
//

import Foundation
import Darwin

/// Famille de conteneurs à laquelle appartient un cache.
enum CacheKind: String, CaseIterable {
    case appData, appGroups, extensions

    var title: String {
        switch self {
        case .appData: return GMText("App Data")
        case .appGroups: return GMText("App Groups")
        case .extensions: return GMText("Extensions")
        }
    }
    var root: String {
        switch self {
        case .appData: return "/private/var/mobile/Containers/Data/Application"
        case .appGroups: return "/private/var/mobile/Containers/Shared/AppGroup"
        case .extensions: return "/private/var/mobile/Containers/Data/PluginKitPlugin"
        }
    }
    func targets(_ container: String) -> [String] {
        switch self {
        case .appData, .extensions: return [container + "/Library/Caches", container + "/tmp"]
        case .appGroups: return [container + "/Library/Caches"]
        }
    }
}

struct AppCacheItem: Identifiable {
    let kind: CacheKind
    let bundleID: String
    let displayName: String
    let container: String
    let bytes: Int64
    var id: String { container }
}

/// Journal du nettoyeur (thread principal pour TweakLogStore).
private func cleanerLog(_ message: String) {
    DispatchQueue.main.async { TweakLogStore.shared.log("[gm-cleaner] " + message) }
}

enum CleanerStore {
    static let logsPath = "/private/var/mobile/Library/Logs"
    private static let fm = FileManager.default
    private static let minReported: Int64 = 64 * 1024   // ignore les caches minuscules

    // MARK: - Tailles

    /// Taille totale des fichiers ordinaires sous `path` (récursif). L'appelant
    /// doit avoir accordé l'accès d'abord (un octroi couvre le sous-arbre).
    static func directorySize(_ path: String) -> Int64 {
        guard let en = fm.enumerator(atPath: path) else { return 0 }
        var total: Int64 = 0
        for case let sub as String in en {
            let full = path + "/" + sub
            var st = stat()
            if lstat(full, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG {
                total += Int64(st.st_size)
            }
        }
        return total
    }

    /// Identifiant d'app d'un conteneur de données : d'abord l'identité inscrite
    /// par le conteneur lui-même sur disque (fiable, même pour les apps que
    /// LaunchServices ne liste pas) ; puis le plist de préférences de l'app
    /// confronté aux identifiants connus ; puis le nom de plist DNS inversé
    /// non-Apple le plus long. L'appelant accorde le conteneur avant.
    static func bundleID(forContainer path: String, known: Set<String>,
                         lsContainers: [String: String] = [:]) -> String? {
        if let id = containerIdentity(path) { return id }
        if let id = lsContainers[normalizedContainerPath(path)] { return id }
        let prefs = path + "/Library/Preferences"
        if let names = try? fm.contentsOfDirectory(atPath: prefs) {
            let stems = names.filter { $0.hasSuffix(".plist") }.map { String($0.dropLast(6)) }
            if let hit = stems.first(where: { known.contains($0) }) { return hit }
            if let guess = stems.filter({ $0.contains(".") && !$0.hasPrefix("com.apple.") })
                                .max(by: { $0.count < $1.count }) { return guess }
        }
        return nil
    }

    private static func normalizedContainerPath(_ path: String) -> String {
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        if p.hasPrefix("/var/") { p = "/private" + p }
        return p
    }

    /// Identité qu'un conteneur de données inscrit pour lui-même : le plist de
    /// métadonnées (MCMMetadataIdentifier), puis le xattr d'identité. Le
    /// conteneur doit avoir été accordé au préalable.
    private static func containerIdentity(_ path: String) -> String? {
        ContainerLookup.identity(of: path)
    }

    // MARK: - Noms lisibles

    /// Extrait le premier jeton DNS inversé d'un domaine de préférence ou de
    /// groupe bruité et retire les préfixes d'enveloppe (group., FBPreferencesKit_).
    /// Renvoie nil s'il n'y a pas de jeton DNS inversé (p. ex. UUID nu).
    private static func normalizedBundleID(_ raw: String) -> String? {
        var t = raw
        if t.hasPrefix("group.") { t = String(t.dropFirst(6)) }
        if let r = t.range(of: "FBPreferencesKit_") { t = String(t[r.upperBound...]) }
        let pattern = "[A-Za-z][A-Za-z0-9_-]*(?:[.][A-Za-z0-9_@-]+)+"
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(t.startIndex..., in: t)
        guard let m = re.firstMatch(in: t, options: [], range: range),
              let rr = Range(m.range, in: t) else { return nil }
        return String(t[rr])
    }

    /// Nom affiché d'un conteneur à partir de son identifiant enregistré :
    /// l'identifiant exact (puis les préfixes de plus en plus courts) contre
    /// les noms LaunchServices. Extensions et app groups gardent leur propre
    /// libellé au lieu de ressembler à des lignes d'app en double.
    static func resolveName(rawID: String?, uuid: String, kind: CacheKind,
                            lsNames: [String: String]) -> String {
        let short = String(uuid.prefix(8))
        guard let raw = rawID, let norm = normalizedBundleID(raw) else {
            switch kind {
            case .appGroups: return T("Groupe %@", String(describing: short))
            case .extensions: return T("Extension %@", String(describing: short))
            case .appData: return T("App %@", String(describing: short))
            }
        }
        let isGroup = raw.hasPrefix("group.") || raw.hasPrefix("systemgroup.")
        let labels = norm.split(separator: ".").map(String.init)
        var depth = labels.count
        var matched: (name: String, depth: Int)?
        while depth >= 2 {
            let prefix = labels.prefix(depth).joined(separator: ".")
            if let n = lsNames[prefix], !n.isEmpty {
                matched = (n, depth)
                break
            }
            depth -= 1
        }
        if let matched {
            if isGroup { return matched.name + " (" + GMText("App Group") + ")" }
            if matched.depth < labels.count {
                let suffix = extensionLabel(Array(labels.dropFirst(matched.depth)))
                if !suffix.isEmpty { return matched.name + " – " + suffix }
            }
            return matched.name
        }
        if isGroup { return raw }
        // Extensions sans app parente dans la table : repli sur le nom de bundle.
        return GMApps.friendlyName(for: norm)
    }

    /// « NotificationServiceExtension » → « Notification Service » ; « widget » →
    /// « Widget ». Évite d'afficher le suffixe brut de classe d'une extension.
    private static func extensionLabel(_ parts: [String]) -> String {
        guard let last = parts.last, !last.isEmpty else { return "" }
        var value = last
        if value.hasSuffix("Extension"), value.count > "Extension".count {
            value = String(value.dropLast("Extension".count))
        }
        value = value.replacingOccurrences(of: "_", with: " ")
        var spaced = ""
        for (index, ch) in value.enumerated() {
            if index > 0 && ch.isUppercase { spaced.append(" ") }
            spaced.append(ch)
        }
        spaced = spaced.trimmingCharacters(in: .whitespacesAndNewlines)
        if spaced.isEmpty { spaced = last }
        return String(spaced.prefix(1)).uppercased() + String(spaced.dropFirst())
    }

    // MARK: - Analyse

    /// Chaque conteneur avec un cache non négligeable, groupé par type, du plus
    /// gros au plus petit.
    static func scanAppCaches(progress: (Int, Int) -> Void = { _, _ in },
                              log: (String) -> Void = cleanerLog) -> [AppCacheItem] {
        let lsNames = GMApps.names()
        let lsContainers = GMApps.containerMap()
        let known = Set(GMApps.displayNameMap().keys).union(lsNames.keys)
        log("LaunchServices store: \(lsNames.count) app name(s)")

        // Accorder le parent Containers une fois : un seul octroi de sous-arbre
        // couvre Data/Application, Shared/AppGroup et Data/PluginKitPlugin.
        try? Hotd0g.grant("/private/var/mobile/Containers")

        // Pré-lister tous les conteneurs pour connaître le total d'avance et
        // afficher une barre de progression déterminée.
        var plan: [(kind: CacheKind, uuid: String)] = []
        for kind in CacheKind.allCases {
            try? Hotd0g.grant(kind.root)
            guard let uuids = try? fm.contentsOfDirectory(atPath: kind.root) else {
                log("\(kind.rawValue): could not list \(kind.root)"); continue
            }
            log("\(kind.rawValue): \(uuids.count) containers")
            for uuid in uuids { plan.append((kind, uuid)) }
        }
        let total = plan.count
        var done = 0
        progress(done, total)

        let ownHome = normalizedContainerPath(NSHomeDirectory())
        var items: [AppCacheItem] = []
        for entry in plan {
            let kind = entry.kind
            let container = kind.root + "/" + entry.uuid
            try? Hotd0g.grant(container)   // un octroi couvre le sous-arbre
            let normalized = normalizedContainerPath(container)
            if normalized == ownHome {
                log("\(kind.rawValue): skipping own container \(entry.uuid)")
                done += 1
                progress(done, total)
                continue
            }
            // Jamais suivre un conteneur racine symlinké.
            var containerStat = stat()
            if lstat(container, &containerStat) != 0 || (containerStat.st_mode & S_IFMT) != S_IFDIR {
                log("\(kind.rawValue): skipping non-directory container \(entry.uuid)")
                done += 1
                progress(done, total)
                continue
            }
            let bytes = kind.targets(container).reduce(0) { $0 + directorySize($1) }
            done += 1
            progress(done, total)
            guard bytes >= minReported else { continue }
            let rawID = bundleID(forContainer: container, known: known, lsContainers: lsContainers)
                ?? lsContainers[normalized]
            let name = resolveName(rawID: rawID, uuid: entry.uuid, kind: kind, lsNames: lsNames)
            items.append(AppCacheItem(kind: kind, bundleID: rawID ?? entry.uuid,
                                      displayName: name, container: container, bytes: bytes))
        }
        log("found \(items.count) item(s) with cache ≥ 64 KB")
        return items.sorted { $0.bytes > $1.bytes }
    }

    static func logsSize() -> Int64 {
        try? Hotd0g.grant(logsPath)
        return directorySize(logsPath)
    }

    // MARK: - Nettoyage

    /// Vide le cache/tmp d'une app. Renvoie les octets libérés (sa taille mesurée).
    @discardableResult
    static func cleanAppCache(_ item: AppCacheItem) -> Int64 {
        try? Hotd0g.grant(item.container)
        let targets = item.kind.targets(item.container)
        let before = targets.reduce(0) { $0 + directorySize($1) }
        for target in targets { purgeContents(target) }
        return before
    }

    /// Vide le dossier Logs système. Renvoie les octets libérés.
    @discardableResult
    static func cleanLogs() -> Int64 {
        try? Hotd0g.grant(logsPath)
        let before = directorySize(logsPath)
        purgeContents(logsPath)
        return before
    }

    // MARK: - Aides de suppression

    /// Retire tout l'intérieur de `dir` mais garde `dir` lui-même.
    private static func purgeContents(_ dir: String) {
        try? Hotd0g.grant(dir)
        var st = stat()
        guard lstat(dir, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return }
        guard let children = try? fm.contentsOfDirectory(atPath: dir) else { return }
        for child in children { removeTree(dir + "/" + child) }
    }

    /// Retire récursivement un fichier ou dossier. Utilise unlink/rmdir directs :
    /// l'extension sandbox consommée est valable pour tout le processus, donc
    /// ces appels voient l'accès comme les écritures du shim, ce que
    /// FileManager n'obtient pas toujours.
    private static func removeTree(_ path: String) {
        var st = stat()
        guard lstat(path, &st) == 0 else { return }
        if (st.st_mode & S_IFMT) == S_IFDIR {
            try? Hotd0g.grant(path)
            if let kids = try? fm.contentsOfDirectory(atPath: path) {
                for k in kids { removeTree(path + "/" + k) }
            }
            if rmdir(path) != 0 { try? fm.removeItem(atPath: path) }
        } else {
            if unlink(path) != 0 { try? Hotd0g.remove(path) }
        }
    }
}
