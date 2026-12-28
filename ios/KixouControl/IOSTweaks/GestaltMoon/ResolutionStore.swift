// SPDX-License-Identifier: GPL-3.0-only
// GestaltMoon — ResolutionStore.swift (eliyaabouei-cloud, GNU GPL v3).
// Change la résolution de rendu via canvas_width / canvas_height dans
// com.apple.iokit.IOMobileGraphicsFamily.plist. Adapté à Kixou Tweaks iOS
// (worse_query, sauvegarde dans Application Support/KixouTweaks/GestaltMoon).

import Foundation
import UIKit

enum ResolutionError: LocalizedError {
    case outOfBounds
    case verifyFailed
    case io(String)

    var errorDescription: String? {
        switch self {
        case .outOfBounds:
            return GMText("Resolution is out of the safe range (320×480 to 4096×4096).")
        case .verifyFailed:
            return GMText("The resolution override could not be verified after writing.")
        case .io(let s):
            return GMText("Read/write failed: ") + s
        }
    }
}

/// Une résolution de rendu connue, chargée depuis Displays.json.
struct DisplayPreset: Codable, Identifiable, Hashable {
    struct Model: Codable, Hashable { let name: String; let ids: [String] }
    let width: Int
    let height: Int
    var models: [Model] = []

    var id: String { "\(width) × \(height)" }
    var names: String { models.map(\.name).joined(separator: ", ") }

    static let catalog: [DisplayPreset] = {
        guard let url = Bundle.main.url(forResource: "Displays", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let rows = try? JSONDecoder().decode([DisplayPreset].self, from: data) else { return [] }
        return rows.sorted { $0.width < $1.width }
    }()
}

enum ResolutionStore {
    static let plistPath = "/private/var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist"
    private static let libraryRoot = "/private/var/mobile/Library"
    private static var plistURL: URL { URL(fileURLWithPath: plistPath) }

    private static let fm = FileManager.default

    private static var backupDir: URL {
        KITDevice.appSupport.appendingPathComponent("GestaltMoon/ResolutionBackup", isDirectory: true)
    }
    private static var backupFile: URL { backupDir.appendingPathComponent("IOMobileGraphicsFamily.plist") }
    /// Marque que le plist n'existait pas avant la première modification :
    /// Restaurer supprime alors le fichier au lieu d'en écrire un vide.
    private static var absentMarker: URL { backupDir.appendingPathComponent(".was-absent") }

    static var hasBackup: Bool {
        fm.fileExists(atPath: backupFile.path) || fm.fileExists(atPath: absentMarker.path)
    }

    /// Résolution native de l'appareil en pixels.
    @MainActor
    static var nativePreset: DisplayPreset {
        let b = (UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen.nativeBounds) ?? .zero
        let w = Int(min(b.width, b.height)), h = Int(max(b.width, b.height))
        if let known = DisplayPreset.catalog.first(where: { $0.width == w && $0.height == h }) { return known }
        return DisplayPreset(width: w, height: h, models: [])
    }

    // MARK: - Lecture

    private static func readDict() throws -> [String: Any] {
        try? Hotd0g.grant(libraryRoot)
        guard fm.fileExists(atPath: plistPath), let data = try? Data(contentsOf: plistURL), !data.isEmpty else { return [:] }
        guard let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return [:] }
        return dict
    }

    static func currentOverride() -> (width: Int, height: Int)? {
        guard let dict = try? readDict(),
              let w = dict["canvas_width"] as? Int, let h = dict["canvas_height"] as? Int else { return nil }
        return (w, h)
    }

    // MARK: - Écriture

    static func setResolution(width: Int, height: Int, log: (String) -> Void = { _ in }) throws {
        guard width >= 320, height >= 480, width <= 4096, height <= 4096 else { throw ResolutionError.outOfBounds }
        try Hotd0g.grant(libraryRoot)
        try backupIfNeeded(log: log)

        var dict = (try? readDict()) ?? [:]
        let existed = fm.fileExists(atPath: plistPath)
        dict["canvas_width"] = width
        dict["canvas_height"] = height
        guard let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0) else {
            throw ResolutionError.io(T("encodage du plist"))
        }
        do { try data.write(to: plistURL) }
        catch { throw ResolutionError.io(error.localizedDescription) }
        log(existed ? T("plist résolution mis à jour → %@×%@", String(describing: width), String(describing: height))
                    : T("plist résolution créé → %@×%@", String(describing: width), String(describing: height)))

        guard let check = try? Data(contentsOf: plistURL), check == data else {
            throw ResolutionError.verifyFailed
        }
    }

    private static func backupIfNeeded(log: (String) -> Void) throws {
        guard !hasBackup else { return }
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        if fm.fileExists(atPath: plistPath), let data = try? Data(contentsOf: plistURL), !data.isEmpty {
            try data.write(to: backupFile, options: .atomic)
            log(T("plist résolution d'origine sauvegardé"))
        } else {
            try Data().write(to: absentMarker, options: .atomic)
            log(T("plist résolution noté absent à l'origine"))
        }
    }

    /// Restaure le plist d'origine (ou supprime le fichier s'il était absent).
    static func restore(log: (String) -> Void = { _ in }) throws {
        try Hotd0g.grant(libraryRoot)
        if let data = try? Data(contentsOf: backupFile) {
            try data.write(to: plistURL)
            log(T("plist résolution d'origine restauré"))
        } else if fm.fileExists(atPath: absentMarker.path) {
            if (try? fm.removeItem(atPath: plistPath)) == nil { try Hotd0g.remove(plistPath) }
            log(T("plist résolution supprimé (absent à l'origine)"))
        } else {
            throw ResolutionError.io(GMText("No resolution backup is available."))
        }
    }

    /// Supprime le plist pour revenir à la résolution native, sans tenir
    /// compte de la sauvegarde. La sauvegarde est effacée aussi.
    static func resetResolution(log: (String) -> Void = { _ in }) throws {
        try Hotd0g.grant(libraryRoot)
        if fm.fileExists(atPath: plistPath) {
            if (try? fm.removeItem(atPath: plistPath)) == nil { try Hotd0g.remove(plistPath) }
        }
        log(T("plist résolution supprimé"))
        if fm.fileExists(atPath: plistPath) {
            throw ResolutionError.io(GMText("could not delete the resolution plist"))
        }
        try? fm.removeItem(at: backupFile)
        try? fm.removeItem(at: absentMarker)
    }
}
