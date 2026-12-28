// SPDX-License-Identifier: GPL-3.0-only
// Locate and purge the Apple Intelligence model assets (UAF.FM.*) through
// MobileAsset, UnifiedAssetFramework and the file system when accessible.
import Foundation
import SwiftUI

/// One Apple Intelligence MobileAsset type, its on-disk folder name and the
/// UnifiedAssetFramework set that must be reset to remove it.
struct AppleIntelligenceType: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let assetSets: [String]
}

/// Known Apple Intelligence asset types and their disk locations.
enum AppleIntelligenceCatalog {
    static let assetsV2Root = "/private/var/MobileAsset/AssetsV2"
    static let pathleakRoot = "/var/MobileAsset/AssetsV2"
    static let preinstalledRoots = [
        "/private/var/MobileAsset/PreinstalledAssetsV2/InstallWithOs",
        "/System/Library/PreinstalledAssetsV2/RequiredByOs"
    ]

    static var types: [AppleIntelligenceType] { [
        AppleIntelligenceType(
            id: "com.apple.MobileAsset.UAF.FM.GenerativeModels",
            title: T("Modèles génératifs"),
            detail: T("Modèles Apple Intelligence sur l'appareil (Foundation Models)."),
            assetSets: ["com.apple.modelcatalog"]),
        AppleIntelligenceType(
            id: "com.apple.MobileAsset.UAF.FM.Overrides",
            title: T("Réglages des modèles"),
            detail: T("Adaptations et overrides des modèles génératifs."),
            assetSets: ["com.apple.modelcatalog"]),
        AppleIntelligenceType(
            id: "com.apple.MobileAsset.UAF.FM.Visual",
            title: T("Modèles visuels"),
            detail: T("Génération d'images, Genmoji et Image Playground."),
            assetSets: ["com.apple.MobileAsset.UAF.FM.Visual"])
    ] }

    /// "com.apple.MobileAsset.UAF.FM.Visual" → "com_apple_MobileAsset_UAF_FM_Visual".
    static func folderName(forAssetType type: String) -> String {
        type.replacingOccurrences(of: ".", with: "_")
    }

    static func assetsFolder(for type: AppleIntelligenceType) -> String {
        assetsV2Root + "/" + folderName(forAssetType: type.id)
    }

    static func purposeFolder(for type: AppleIntelligenceType) -> String {
        assetsFolder(for: type) + "/purpose_auto"
    }

    /// True for a MobileAsset folder name (or path) of the UAF_FM_* families.
    static func isAppleIntelligenceFolder(_ name: String) -> Bool {
        let folder = name.split(separator: "/").last.map(String.init) ?? name
        return folder.hasPrefix("com_apple_MobileAsset_UAF_FM_")
    }
}

/// One asset returned by a MobileAsset query.
struct AppleIntelligenceAsset: Identifiable, Hashable {
    let id: String
    let state: Int
    let size: Int?
    let downloadSize: Int?
}

/// Parses the dictionaries returned by the Objective-C MobileAsset bridge.
enum AppleIntelligenceQueryParser {
    static func parse(_ raw: [String: Any]) -> (ok: Bool, code: Int?, error: String?, assets: [AppleIntelligenceAsset]) {
        let ok = raw["ok"] as? Bool ?? false
        let code = raw["code"] as? Int
        let error = raw["error"] as? String
        var assets: [AppleIntelligenceAsset] = []
        for item in raw["assets"] as? [[String: Any]] ?? [] {
            guard let id = item["id"] as? String, !id.isEmpty else { continue }
            let state = item["state"] as? Int ?? 0
            let size = item["size"] as? Int
            let download = item["downloadSize"] as? Int
            assets.append(AppleIntelligenceAsset(id: id, state: state, size: size, downloadSize: download))
        }
        return (ok, code, error, assets)
    }
}

/// Result of one scan for an asset type.
struct AppleIntelligenceScan: Identifiable {
    let type: AppleIntelligenceType
    var id: String { type.id }

    // MobileAsset
    var queryOK = false
    var queryCode: Int?
    var queryError: String?
    var assets: [AppleIntelligenceAsset] = []

    // Disque
    var folderLocated = false
    var locatedPaths: [String] = []
    var accessible = false
    var deepScanned = false

    var totalBytes: Int {
        assets.reduce(0) { $0 + ($1.size ?? $1.downloadSize ?? 0) }
    }
}

@MainActor
final class AppleIntelligenceStore: ObservableObject {
    @Published var scans: [AppleIntelligenceScan]
    @Published var isBusy = false
    @Published var message: String?
    @Published var lastUpdate: Date?

    init() {
        scans = AppleIntelligenceCatalog.types.map { AppleIntelligenceScan(type: $0) }
    }

    private var containerMaxInode: Int {
        let saved = UserDefaults.standard.integer(forKey: "kit_containerMaxInode")
        return saved > 0 ? saved : 7_500_000
    }

    /// Quick pass (MobileAsset query + direct access) or full pass adding the
    /// pathleak scan of /var/MobileAsset/AssetsV2 when direct access is refused.
    func refresh(deep: Bool) async {
        guard !isBusy else { return }
        isBusy = true
        let limit = containerMaxInode
        let result = await Task.detached(priority: .userInitiated) {
            Self.buildScan(deep: deep, maxInode: limit)
        }.value
        scans = result
        lastUpdate = Date()
        isBusy = false
        if deep {
            let located = result.filter { !$0.locatedPaths.isEmpty }.count
            let folders = result.filter { $0.folderLocated }.count
            TweakLogStore.shared.log(T("[ia] recherche disque : %@ dossier(s) UAF_FM, %@ paquet(s) localisé(s)", String(describing: folders), String(describing: located)))
        }
    }

    /// Purges one asset type: MobileAsset purgeSync, direct file deletion when
    /// the sandbox grants access, then UAF ResetAssetSets as a fallback.
    func delete(_ type: AppleIntelligenceType) async {
        guard !isBusy else { return }
        isBusy = true
        message = nil
        let limit = containerMaxInode
        let outcome = await Task.detached(priority: .userInitiated) {
            Self.performDelete(type: type)
        }.value
        let result = await Task.detached(priority: .userInitiated) {
            Self.buildScan(deep: false, maxInode: limit)
        }.value
        scans = result
        lastUpdate = Date()
        isBusy = false
        message = outcome.text
        TweakLogStore.shared.log("[ia] suppression \(type.id) : \(outcome.text.replacingOccurrences(of: "\n", with: " | "))")
        if outcome.ok {
            KixouHaptics.success()
        } else {
            KixouHaptics.error()
        }
    }

    // MARK: - Scan

    nonisolated static func buildScan(deep: Bool, maxInode: Int) -> [AppleIntelligenceScan] {
        let fm = FileManager.default
        var folders = Set<String>()
        if let names = try? fm.contentsOfDirectory(atPath: AppleIntelligenceCatalog.assetsV2Root) {
            for name in names where AppleIntelligenceCatalog.isAppleIntelligenceFolder(name) {
                folders.insert(name)
            }
        }
        if deep && folders.isEmpty {
            let root = AppleIntelligenceCatalog.pathleakRoot
            let leaked: [String] = pathleak(root, UInt64(maxInode)) ?? []
            for full in leaked {
                let name = URL(fileURLWithPath: full).lastPathComponent
                if AppleIntelligenceCatalog.isAppleIntelligenceFolder(name) {
                    folders.insert(name)
                }
            }
        }
        var output: [AppleIntelligenceScan] = []
        for type in AppleIntelligenceCatalog.types {
            var scan = AppleIntelligenceScan(type: type)
            let parsed = AppleIntelligenceQueryParser.parse(KITMobileAssetQuery(type.id))
            scan.queryOK = parsed.ok
            scan.queryCode = parsed.code
            scan.queryError = parsed.error
            scan.assets = parsed.assets

            let folder = AppleIntelligenceCatalog.assetsFolder(for: type)
            let purpose = AppleIntelligenceCatalog.purposeFolder(for: type)
            let folderName = AppleIntelligenceCatalog.folderName(forAssetType: type.id)

            // Accès direct (worse_query si le dossier est protégé).
            _ = KITAccess.shared.grant(folder)
            var children: [String] = []
            if let names = try? fm.contentsOfDirectory(atPath: purpose) {
                scan.accessible = true
                children = names.map { purpose + "/" + $0 }
            } else if let names = try? fm.contentsOfDirectory(atPath: folder) {
                scan.accessible = true
                children = names.map { folder + "/" + $0 }
            }
            scan.locatedPaths = children
                .filter { ($0 as NSString).pathExtension.lowercased() == "asset" }
                .sorted()
            scan.folderLocated = scan.accessible || folders.contains(folderName) || fm.fileExists(atPath: folder)

            // Enumération par inodes quand la lecture directe est refusée.
            if deep && !scan.accessible && scan.folderLocated {
                let target = AppleIntelligenceCatalog.pathleakRoot + "/" + folderName + "/purpose_auto"
                let leaked: [String] = pathleak(target, UInt64(maxInode)) ?? []
                scan.locatedPaths = leaked
                    .filter { ($0 as NSString).pathExtension.lowercased() == "asset" }
                    .map { $0.hasPrefix("/var/") ? "/private" + $0 : $0 }
                    .sorted()
                scan.deepScanned = true
            }
            output.append(scan)
        }
        return output
    }

    // MARK: - Suppression

    nonisolated static func performDelete(type: AppleIntelligenceType) -> (ok: Bool, text: String) {
        var lines: [String] = []
        var ok = false
        var purgedCount = 0

        // 1. MobileAsset : purgeSync de chaque asset du type.
        let parsed = AppleIntelligenceQueryParser.parse(KITMobileAssetQuery(type.id))
        if !parsed.ok {
            lines.append("MobileAsset : \(parsed.error ?? "requête refusée").")
        } else if parsed.assets.isEmpty {
            lines.append(T("MobileAsset : aucun asset au catalogue."))
        } else {
            let response = KITMobileAssetPurge(type.id, parsed.assets.map(\.id))
            let purged = (response["purged"] as? [String]) ?? []
            let failed = (response["failed"] as? [[String: Any]]) ?? []
            purgedCount = purged.count
            if !purged.isEmpty {
                ok = true
                lines.append(T("MobileAsset : %@ asset(s) purgé(s).", String(describing: purged.count)))
            }
            if !failed.isEmpty {
                let codes = Set(failed.compactMap { item -> String? in
                    if let code = item["code"] as? Int { return "\(code)" }
                    if let text = item["error"] as? String { return text }
                    return nil
                }).sorted()
                let detail = codes.isEmpty ? "" : " (code \(codes.joined(separator: ", ")))"
                lines.append(T("MobileAsset : %@ purge(s) refusée(s)%@.", String(describing: failed.count), String(describing: detail)))
            }
            if purged.isEmpty && failed.isEmpty {
                lines.append("MobileAsset : \(response["error"] as? String ?? "asset introuvable").")
            }
        }

        // 2. Fichiers : suppression directe si l'accès est accordé.
        let removed = removeAssetFiles(for: type)
        if !removed.isEmpty {
            ok = true
            lines.append(T("Fichiers : %@ élément(s) supprimé(s).", String(describing: removed.count)))
        }

        // 3. Service UAF en repli quand MobileAsset n'a rien purgé.
        if purgedCount == 0 {
            let response = KITMobileAssetResetAssetSets(type.assetSets, 3.0)
            if response["ok"] as? Bool ?? false {
                ok = true
                let service = response["service"] as? String ?? "UAF"
                lines.append(T("Service UAF : réinitialisation acceptée (%@).", String(describing: service)))
            } else {
                lines.append("Service UAF : \(response["error"] as? String ?? "refusé").")
            }
        }

        if !ok {
            lines.append(T("Aucune suppression effectuée : iOS refuse l'accès aux assets Apple Intelligence depuis cette app. Utilisez le repli « langue Siri » ci-dessous."))
        }
        return (ok, lines.joined(separator: "\n"))
    }

    /// Removes *.asset bundles under AssetsV2/<folder> and purpose_auto when
    /// the sandbox grants access (worse_query); leaves the catalog XML alone.
    nonisolated static func removeAssetFiles(for type: AppleIntelligenceType) -> [String] {
        let fm = FileManager.default
        let folder = AppleIntelligenceCatalog.assetsFolder(for: type)
        let purpose = AppleIntelligenceCatalog.purposeFolder(for: type)
        _ = KITAccess.shared.grant(folder)
        _ = KITAccess.shared.grant(purpose)
        var removed: [String] = []
        for directory in [purpose, folder] {
            guard let names = try? fm.contentsOfDirectory(atPath: directory) else { continue }
            for name in names where (name as NSString).pathExtension.lowercased() == "asset" {
                let path = directory + "/" + name
                do {
                    try fm.removeItem(atPath: path)
                    removed.append(path)
                } catch {
                    TweakLogStore.shared.log(T("[ia] suppression refusée : %@ (%@)", String(describing: path), String(describing: error.localizedDescription)))
                }
            }
        }
        return removed
    }
}
