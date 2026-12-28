import SwiftUI
import PhotosUI
import ZIPFoundation

/// AirFlit view model: owns the passcode/wallet apply flow.
/// @MainActor like AirCard's AppViewModel — the blocking FFI calls
/// run on detached tasks, UI state stays on the main actor.
@MainActor
final class AirFlitViewModel: ObservableObject {
    @Published var passthmURL: URL?
    @Published var passthmFileCount: Int = 0
    @Published var walletCardID: String = ""
    @Published var walletImage: UIImage?
    @Published var running = false
    @Published var progress: Double = 0
    @Published var logLines: [String] = []
    @Published var result: String?
    @Published var resultOK = false
    @Published var hasPairingFile = PairingStore.isImported

    var iosOK: Bool {
        let v = DeviceInfo.iosVersion
        return AirFlitEngine.isSupported(major: v.major, minor: v.minor,
                                         build: DeviceInfoEx.buildNumber)
    }

    // MARK: - Passcode theme (.passthm)

    /// Imports a .passthm theme file (zip with keypad PNGs).
    /// Validates it contains PNG entries, stores a copy in Documents.
    func loadPassthm(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let dest = docs.appendingPathComponent("airflit_theme.passthm")
            let data = try Data(contentsOf: url)
            // Validate: must be a zip with PNG entries
            guard let archive = Archive(data: data, accessMode: .read) else {
                resultOK = false
                result = T("Fichier .passthm invalide (pas une archive zip).")
                return
            }
            var pngCount = 0
            for entry in archive {
                let name = entry.path
                if name.hasPrefix("/") || name.split(separator: "/").contains("..") { continue }
                if entry.type != .symlink && name.lowercased().hasSuffix(".png") { pngCount += 1 }
            }
            guard pngCount > 0 else {
                resultOK = false
                result = T("Fichier .passthm invalide (aucune image PNG).")
                return
            }
            try data.write(to: dest, options: .atomic)
            passthmURL = dest
            passthmFileCount = pngCount
            resultOK = true
            result = T("Thème .passthm chargé : %@ images de touches.", String(describing: pngCount))
        } catch {
            resultOK = false
            result = T("Impossible de charger le .passthm : %@", String(describing: error.localizedDescription))
        }
    }

    func applyPasscodeTheme() {
        guard !running else { return }
        // AirCard method: .passthm file only. No single-image mode.
        guard let themeURL = passthmURL else {
            resultOK = false
            result = T("Importez d'abord un fichier de thème .passthm.")
            return
        }
        let themeCount = passthmFileCount
        running = true
        progress = 0
        result = nil
        logLines = ["[AirFlit] Staging passcode theme…"]
        Task { @MainActor in
            do {
                // Blocking FFI work runs on a background thread with
                // Sendable data only. It returns log lines;
                // all UI state is touched here on the main actor.
                let bgLog: [String] = try await Task.detached(
                    priority: .userInitiated
                ) { () -> [String] in
                    var log: [String] = []
                    // .passthm mode: extract the theme zip directly,
                    // preserving per-digit PNGs and their names.
                    let stage = try AirFlitEngine.makeStagingDir(prefix: "airflit_passthm") { dir in
                        guard let archive = Archive(url: themeURL, accessMode: .read) else {
                            throw AirFlitEngine.AirFlitError.writeFailed("Cannot read .passthm")
                        }
                        var n = 0
                        for entry in archive {
                            let name = entry.path
                            // Zip-slip guard (same rule as PosterBoardExtractor):
                            // skip absolute paths, parent traversals and symlinks.
                            if name.hasPrefix("/") || name.split(separator: "/").contains("..")
                                || entry.type == .symlink {
                                log.append("[AirFlit] Skipped unsafe entry '\(name)'")
                                continue
                            }
                            let destURL = dir.appendingPathComponent(name)
                            // The resolved destination must stay inside the staging dir.
                            let dirPrefix = dir.standardizedFileURL.path.hasSuffix("/")
                                ? dir.standardizedFileURL.path
                                : dir.standardizedFileURL.path + "/"
                            guard destURL.standardizedFileURL.path.hasPrefix(dirPrefix),
                                  destURL.standardizedFileURL.path != dir.standardizedFileURL.path else {
                                log.append("[AirFlit] Skipped entry outside staging dir '\(name)'")
                                continue
                            }
                            // Create subdirectories as needed
                            let parent = destURL.deletingLastPathComponent()
                            try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
                            _ = try archive.extract(entry, to: destURL)
                            n += 1
                        }
                        log.append("[AirFlit] Extracted \(n) files from .passthm (\(themeCount) PNGs)")
                    }
                    defer { try? FileManager.default.removeItem(at: stage) }
                    // Write to all TelephonyUI versions (same as AirCard)
                    for target in ["/var/mobile/Library/Caches/TelephonyUI-10",
                                   "/var/mobile/Library/Caches/TelephonyUI-9",
                                   "/var/mobile/Library/Caches/TelephonyUI-8"] {
                        log.append("[AirFlit] Writing to \((target as NSString).lastPathComponent)…")
                        try AirFlitEngine.writeDirectory(
                            sourceDir: stage,
                            targetDir: target
                        ) { line in log.append("  " + line) }
                    }
                    return log
                }.value
                progress = 1.0
                logLines.append(contentsOf: bgLog)
                logLines.append("[AirFlit] Done.")
                resultOK = true
                result = T("Thème de code appliqué. Verrouille l'iPhone pour le voir.")
                running = false
            } catch {
                let msg = error.localizedDescription
                resultOK = false
                result = msg
                logLines.append("[AirFlit] Failed: \(msg)")
                running = false
            }
        }
    }

    // MARK: - Wallet skin

    func applyWalletSkin() {
        guard let image = walletImage, !running else { return }
        let cardID = walletCardID.trimmingCharacters(in: .whitespaces)
        guard !cardID.isEmpty else { return }
        // The ID becomes a path component under Passes/Cards: accept only
        // plain file-name-safe identifiers (no '/', no '..', no absolute path).
        let allowedCardID = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        guard cardID != ".", cardID != "..",
              cardID.unicodeScalars.allSatisfy({ allowedCardID.contains($0) }) else {
            resultOK = false
            result = T("Identifiant de carte invalide : lettres, chiffres, points, tirets et soulignés uniquement.")
            return
        }
        // All UIImage work (resizing) happens here on the main actor.
        // The result [String: Data] is Sendable and safe to ferry
        // into the detached task.
        let skins = AirFlitImages.prepareCardSkins(from: image)
        guard !skins.isEmpty else {
            resultOK = false
            result = T("Impossible de générer les visuels de carte.")
            return
        }
        running = true
        progress = 0
        result = nil
        logLines = ["[AirFlit] Generating card skins…"]
        Task { @MainActor in
            do {
                let bgLog: [String] = try await Task.detached(
                    priority: .userInitiated
                ) { () -> [String] in
                    var log: [String] = []
                    let stage = try AirFlitEngine.makeStagingDir(prefix: "airflit_card") { dir in
                        for (name, data) in skins {
                            try? data.write(to: dir.appendingPathComponent(name))
                        }
                        log.append("[AirFlit] Staged \(skins.count) skin files")
                    }
                    defer { try? FileManager.default.removeItem(at: stage) }
                    let target = "/var/mobile/Library/Passes/Cards/\(cardID).pkpass"
                    log.append("[AirFlit] Injecting skins into \(cardID.prefix(12))…")
                    try AirFlitEngine.writeDirectory(sourceDir: stage, targetDir: target) { line in
                        log.append("  " + line)
                    }
                    log.append("[AirFlit] Invalidating pass cache…")
                    let invStage = try AirFlitEngine.makeStagingDir(prefix: "airflit_inv") { dir in
                        AirFlitImages.stageCacheInvalidation(into: dir)
                    }
                    defer { try? FileManager.default.removeItem(at: invStage) }
                    for ext in [".cache", ".pkcache"] {
                        let cacheTarget = "/var/mobile/Library/Passes/Cards/\(cardID)\(ext)"
                        try AirFlitEngine.writeDirectory(sourceDir: invStage, targetDir: cacheTarget)
                    }
                    return log
                }.value
                progress = 1.0
                logLines.append(contentsOf: bgLog)
                logLines.append("[AirFlit] Done.")
                resultOK = true
                result = T("Visuel Wallet appliqué. Force la fermeture de l'app Wallet pour le voir.")
                running = false
            } catch {
                let msg = error.localizedDescription
                resultOK = false
                result = msg
                logLines.append("[AirFlit] Failed: \(msg)")
                running = false
            }
        }
    }
}
