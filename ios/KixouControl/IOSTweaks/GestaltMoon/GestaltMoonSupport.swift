// SPDX-License-Identifier: GPL-3.0-only
// GestaltMoon — Copyright (C) 2026 eliyaabouei-cloud (XS Max Hype), GNU GPL v3.
// Adapté à KixouControl : l'accès passe par KITAccess (worse_query) et les
// sauvegardes par Application Support/KixouTweaks/GestaltMoon.

import Foundation
import Darwin

/// Texte GestaltMoon : la clé est le texte anglais d'origine ; en français on
/// renvoie la traduction de GestaltMoonStrings.fr, en anglais la clé telle quelle.
func GMText(_ key: String) -> String {
    KixouLanguageStore.shared.isEnglish ? key : (GestaltMoonStrings.fr[key] ?? key)
}

/// Applications installées (identifiant + nom) pour les badges et les conteneurs.
enum GMApps {
    static func installed() -> [(id: String, name: String)] {
        let raw = GXCustomizationAccess.launchApplicationInventory(false)
        let items = raw["applications"] as? [[String: Any]] ?? []
        return items.compactMap { item -> (id: String, name: String)? in
            guard let id = item["identifier"] as? String, !id.isEmpty else { return nil }
            if let installed = item["installed"] as? NSNumber, !installed.boolValue { return nil }
            let name = (item["name"] as? String) ?? id
            return (id, name)
        }
    }

    static func name(for id: String) -> String? {
        installed().first(where: { $0.id == id })?.name
    }
}

/// Shim compatible avec l'API `Hotd0g` de GestaltMoon, branché sur KITAccess
/// (worse_query) : mêmes opérations fichiers, sans le transport siriactionsd.
enum Hotd0g {
    /// UF_IMMUTABLE (sys/stat.h).
    private static let immutableFlag: UInt32 = 0x00000002

    static var hasBroadToken: Bool { KITRuntime.isSupported() }

    static func autoDiscoverCarrier() {}

    static func grant(_ path: String) throws {
        guard !path.isEmpty else { throw KITFailure(T("Chemin vide.")) }
        guard KITAccess.shared.grant(path) else {
            throw KITFailure(T("Accès refusé : %@", String(describing: path)))
        }
    }

    static func readOptional(_ path: String) throws -> Data? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        return try Data(contentsOf: URL(fileURLWithPath: path))
    }

    static func write(_ path: String, _ data: Data) throws {
        try grant((path as NSString).deletingLastPathComponent)
        let url = URL(fileURLWithPath: path)
        try data.write(to: url)
        guard try Data(contentsOf: url) == data else {
            throw KITFailure(T("Vérification d'écriture échouée : %@", String(describing: (path as NSString).lastPathComponent)))
        }
    }

    static func remove(_ path: String) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return }
        try fm.removeItem(atPath: path)
    }

    static func isLocked(_ path: String) -> Bool? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return (info.st_flags & immutableFlag) != 0
    }

    static func setLocked(_ path: String, _ locked: Bool) throws {
        try grant((path as NSString).deletingLastPathComponent)
        guard chflags(path, locked ? immutableFlag : 0) == 0 else {
            throw KITFailure(T("Impossible de %@ %@.", String(describing: locked ? T("verrouiller") : T("déverrouiller")), String(describing: (path as NSString).lastPathComponent)))
        }
    }
}

/// Petites vérifications de fichiers partagées par les stores GestaltMoon :
/// un fichier absent est distinct d'un fichier illisible ou d'un marqueur vide.
enum StoredFile {
    static func readIfPresent(_ url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    static func dictionary(_ data: Data, at url: URL) throws -> [String: Any] {
        let value = try PropertyListSerialization.propertyList(from: data, format: nil)
        guard let dictionary = value as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: url])
        }
        return dictionary
    }
}
