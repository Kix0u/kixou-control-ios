// SPDX-License-Identifier: GPL-3.0-only
//
//  SystemActionsStore.swift
//  Actions système ponctuelles : neutraliser ScreenTimeAgent et écrire les clés
//  d'appairage NanoRegistry pour la compatibilité watchOS. Le fichier d'origine
//  est sauvegardé avant toute modification pour pouvoir revenir en arrière.
//  Porté de GestaltMoon (eliyaabouei-cloud) / Samae (Mikasa-san), GNU GPL v3 ;
//  adapté à KixouControl (sauvegardes dans Application Support/KixouTweaks,
//  accès via Hotd0g/KITAccess).
//

import Foundation

enum SystemActionsError: LocalizedError {
    case io(String)
    case verifyFailed

    var errorDescription: String? {
        switch self {
        case .io(let s): return GMText("Read/write failed: ") + s
        case .verifyFailed: return GMText("The file could not be verified after writing.")
        }
    }
}

enum SystemActionsStore {
    private static let fm = FileManager.default
    private static let libraryRoot = "/private/var/mobile/Library"

    /// Les deux fichiers de préférences de l'agent Screen Time. Selon la
    /// version d'iOS, l'un ou l'autre (ou les deux) existe.
    static let screenTimePaths = [
        "/private/var/mobile/Library/Preferences/ScreenTimeAgent.plist",
        "/private/var/mobile/Library/Preferences/com.apple.ScreenTimeAgent.plist",
    ]
    static func screenTimeBakPath(for path: String) -> String { path + ".bak" }
    static let nanoPath = "/private/var/mobile/Library/Preferences/com.apple.NanoRegistry.plist"

    /// Clés d'appairage NanoRegistry qui rétablissent la compatibilité watchOS.
    static let nanoKeys: [String: Any] = [
        "IOS_PAIRING_EOL_MIN_PAIRING_COMPATIBILITY_VERSION_CHIPIDS": "",
        "maxPairingCompatibilityVersion": 37,
        "lastRestoreIdentifier": "CD97EEB8-BCD2-486B-BC13-C384E6B916C4",
        "minPairingCompatibilityVersionWithChipID": 1,
        "lastRestoreIdentifier_state": 0,
        "AdvertisingIdentifierSeed": "85E70251-1960-4DA0-A321-B68AC118FAB5",
        "minPairingCompatibilityVersion": 1,
    ]

    // MARK: - Sauvegardes (Application Support)

    private static var backupDir: URL {
        KITDevice.appSupport.appendingPathComponent("GestaltMoon/SystemActionsBackup", isDirectory: true)
    }
    private static func backupURL(_ name: String) -> URL { backupDir.appendingPathComponent(name) }
    private static func absentMarkerURL(_ name: String) -> URL {
        backupDir.appendingPathComponent(name + ".was-absent")
    }

    static func hasBackup(_ name: String) -> Bool {
        fm.fileExists(atPath: backupURL(name).path) || fm.fileExists(atPath: absentMarkerURL(name).path)
    }

    /// Vrai quand l'un des plists Screen Time a été neutralisé (sauvegarde
    /// dans Application Support, ou un .bak à côté de l'original).
    static func hasAnyScreenTimeBackup() -> Bool {
        for path in screenTimePaths {
            let name = (path as NSString).lastPathComponent
            if hasBackup(name) { return true }
            if fm.fileExists(atPath: screenTimeBakPath(for: path)) { return true }
        }
        return false
    }

    /// Enregistre le fichier courant (ou un marqueur d'absence) une seule fois,
    /// avant la première modification.
    private static func backupOnce(path: String, name: String) throws {
        guard !hasBackup(name) else { return }
        try? fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
            try? data.write(to: backupURL(name))
        } else {
            try? Data().write(to: absentMarkerURL(name))
        }
    }

    // MARK: - Aides d'écriture

    private static func writePlist(_ dict: [String: Any], to path: String) throws {
        try? Hotd0g.grant(libraryRoot)
        guard let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0) else {
            throw SystemActionsError.io("encode plist")
        }
        let url = URL(fileURLWithPath: path)
        do { try data.write(to: url) }
        catch { throw SystemActionsError.io(error.localizedDescription) }
        guard let check = try? Data(contentsOf: url), check == data else {
            throw SystemActionsError.verifyFailed
        }
    }

    private static func readPlist(_ path: String) -> [String: Any] {
        try? Hotd0g.grant(libraryRoot)
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = obj as? [String: Any] else { return [:] }
        return dict
    }

    // MARK: - Actions

    /// Écarte les deux fichiers ScreenTimeAgent.plist en .bak pour que
    /// ScreenTimeAgent ne charge plus ses préférences au prochain démarrage et
    /// reste inactif. Garde aussi une copie de sécurité par fichier dans
    /// Application Support. Idempotent : rappeler quand un .bak existe déjà ne
    /// fait rien pour ce fichier. Réussit dès qu'au moins un des deux fichiers a
    /// été déplacé (ou que les deux l'étaient déjà) ; n'échoue que si tous les
    /// fichiers présents n'ont pas pu être déplacés.
    static func neutralizeScreenTime() throws {
        try? Hotd0g.grant(libraryRoot)
        var anyMoved = false
        var anyPresent = false
        var lastError: Error?
        for path in screenTimePaths {
            let name = (path as NSString).lastPathComponent
            try? backupOnce(path: path, name: name)
            let srcURL = URL(fileURLWithPath: path)
            let bakURL = URL(fileURLWithPath: screenTimeBakPath(for: path))
            if !fm.fileExists(atPath: path) {
                // Déjà déplacé (le .bak existe) ou jamais présent : succès pour
                // ce fichier pour ne pas bloquer toute l'opération.
                if fm.fileExists(atPath: bakURL.path) { anyMoved = true }
                continue
            }
            anyPresent = true
            guard let data = try? Data(contentsOf: srcURL) else {
                lastError = SystemActionsError.io("could not read \(path)"); continue
            }
            if fm.fileExists(atPath: bakURL.path) { try? fm.removeItem(at: bakURL) }
            do { try data.write(to: bakURL, options: .atomic) }
            catch { lastError = SystemActionsError.io("write .bak: \(error.localizedDescription)"); continue }
            do { try fm.removeItem(at: srcURL) }
            catch { lastError = SystemActionsError.io("remove original: \(error.localizedDescription)"); continue }
            guard fm.fileExists(atPath: bakURL.path), !fm.fileExists(atPath: path) else {
                lastError = SystemActionsError.verifyFailed; continue
            }
            anyMoved = true
        }
        // Succès si rien n'était présent à déplacer (déjà neutralisé) ou si au
        // moins un fichier a été déplacé.
        if !anyPresent || anyMoved { return }
        if let e = lastError { throw e }
        throw SystemActionsError.verifyFailed
    }

    /// Crée ou met à jour com.apple.NanoRegistry.plist avec les clés
    /// d'appairage (fusionnées au contenu existant ; le fichier est créé s'il
    /// est absent).
    static func enableWatchCompatibility() throws {
        try? Hotd0g.grant(libraryRoot)
        try backupOnce(path: nanoPath, name: "com.apple.NanoRegistry.plist")
        var dict = readPlist(nanoPath)
        for (k, v) in nanoKeys { dict[k] = v }
        try writePlist(dict, to: nanoPath)
    }

    // MARK: - Restauration

    private static func restore(path: String, name: String) throws {
        try? Hotd0g.grant(libraryRoot)
        let url = URL(fileURLWithPath: path)
        if fm.fileExists(atPath: absentMarkerURL(name).path) {
            try? fm.removeItem(at: url)
            try? fm.removeItem(at: absentMarkerURL(name))
            return
        }
        guard let data = try? Data(contentsOf: backupURL(name)) else { return }
        do { try data.write(to: url) }
        catch { throw SystemActionsError.io(error.localizedDescription) }
        guard let check = try? Data(contentsOf: url), check == data else {
            throw SystemActionsError.verifyFailed
        }
        try? fm.removeItem(at: backupURL(name))
    }

    /// Remet les deux fichiers ScreenTimeAgent.plist en place. Pour chaque
    /// chemin, préfère le .bak créé sur place par neutralize ; se replie sinon
    /// sur la copie d'Application Support. Les fichiers absents sont ignorés.
    static func restoreScreenTime() throws {
        try? Hotd0g.grant(libraryRoot)
        var lastError: Error?
        var anyRestored = false
        for path in screenTimePaths {
            let name = (path as NSString).lastPathComponent
            let srcURL = URL(fileURLWithPath: path)
            let bakURL = URL(fileURLWithPath: screenTimeBakPath(for: path))
            if fm.fileExists(atPath: bakURL.path), let data = try? Data(contentsOf: bakURL) {
                do {
                    try data.write(to: srcURL, options: .atomic)
                    guard let check = try? Data(contentsOf: srcURL), check == data else {
                        throw SystemActionsError.verifyFailed
                    }
                    try? fm.removeItem(at: bakURL)
                    try? fm.removeItem(at: backupURL(name))
                    try? fm.removeItem(at: absentMarkerURL(name))
                    anyRestored = true
                } catch {
                    lastError = SystemActionsError.io("restore from .bak: \(error.localizedDescription)")
                }
                continue
            }
            // Repli sur la sauvegarde d'Application Support.
            do {
                try restore(path: path, name: name)
                if fm.fileExists(atPath: path) || fm.fileExists(atPath: absentMarkerURL(name).path) {
                    anyRestored = true
                }
            } catch { lastError = error }
        }
        if !anyRestored, let e = lastError { throw e }
    }

    static func restoreWatchCompatibility() throws {
        try restore(path: nanoPath, name: "com.apple.NanoRegistry.plist")
    }
}
