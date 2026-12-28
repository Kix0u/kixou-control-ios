// SPDX-License-Identifier: GPL-3.0-only
//
//  HomePresetStore.swift
//  Préréglages d'écran d'accueil GestaltMoon : enregistre et restaure
//  IconState.plist + DesiredIconState.plist sous un nom. Extrait du store
//  d'IconThemeStore de Samae (Mikasa-san) / GestaltMoon (eliyaabouei-cloud),
//  GNU GPL v3 ; adapté à KixouControl (sauvegardes dans Application
//  Support/KixouTweaks/GestaltMoon/HomePresets, accès via Hotd0g/KITAccess).
//

import Foundation
import Darwin

enum HomePresetError: LocalizedError {
    case invalidInput(String)
    case io(String)

    var errorDescription: String? {
        switch self {
        case .invalidInput(let s): return s
        case .io(let s): return GMText("Read/write failed: ") + s
        }
    }
}

final class HomePresetStore {
    static let shared = HomePresetStore()

    private let fm = FileManager.default
    private let libraryRoot = "/private/var/mobile/Library"
    private let iconStatePath = "/private/var/mobile/Library/SpringBoard/IconState.plist"
    private let desiredIconStatePath = "/private/var/mobile/Library/SpringBoard/DesiredIconState.plist"

    struct HomePreset: Identifiable, Hashable {
        let name: String
        let date: Date
        var id: String { name }
    }

    /// Dossier des préréglages : Application Support/KixouTweaks/GestaltMoon/HomePresets.
    private var presetsDir: URL {
        KITDevice.appSupport.appendingPathComponent("GestaltMoon/HomePresets", isDirectory: true)
    }

    /// Même emplacement que les enregistrements de thème d'icônes de GestaltMoon
    /// (absent ici tant qu'aucun thème WebClip n'est appliqué).
    private var recordsURL: URL {
        KITDevice.appSupport.appendingPathComponent("GestaltMoon/IconTheme/records.json")
    }

    func listPresets() -> [HomePreset] {
        let dirs = (try? fm.contentsOfDirectory(
            at: presetsDir, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles])) ?? []
        return dirs.compactMap { url -> HomePreset? in
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return HomePreset(name: url.lastPathComponent, date: date)
        }.sorted { $0.date > $1.date }
    }

    /// Photographie l'IconState.plist et le DesiredIconState.plist courants (et
    /// les enregistrements d'icônes thémées s'ils existent) sous un nom, pour
    /// restaurer tout l'écran d'accueil plus tard.
    @discardableResult
    func savePreset(name: String, log: (String) -> Void = { _ in }) throws -> HomePreset {
        try Hotd0g.grant(libraryRoot)
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw HomePresetError.invalidInput(GMText("Enter a name for this Home Screen.")) }
        let safe = clean.replacingOccurrences(of: "/", with: "-")
        guard safe != ".", safe != "..", !safe.hasPrefix(".") else {
            throw HomePresetError.invalidInput(GMText("Enter a name for this Home Screen."))
        }
        let dir = presetsDir.appendingPathComponent(safe, isDirectory: true)
        try? fm.createDirectory(at: presetsDir, withIntermediateDirectories: true)
        try? fm.removeItem(at: dir)
        do { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        catch { throw HomePresetError.io(error.localizedDescription) }
        var saved = 0
        for (path, file) in [(iconStatePath, "IconState.plist"), (desiredIconStatePath, "DesiredIconState.plist")] {
            if let data = fm.contents(atPath: path) {
                do { try data.write(to: dir.appendingPathComponent(file), options: .atomic) }
                catch { throw HomePresetError.io(error.localizedDescription) }
                saved += 1
            }
        }
        guard saved > 0 else { throw HomePresetError.io(GMText("Could not read the current Home Screen state.")) }
        if let recs = try? Data(contentsOf: recordsURL) {
            try? recs.write(to: dir.appendingPathComponent("records.json"), options: .atomic)
        }
        log("saved Home Screen preset \(safe) (\(saved) layout file(s))")
        return HomePreset(name: safe, date: Date())
    }

    /// Réécrit l'IconState.plist sauvegardé d'un préréglage sur l'appareil via Hotd0g.
    func restorePreset(name: String, log: (String) -> Void = { _ in }) throws {
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else {
            throw HomePresetError.io(GMText("That Home Screen backup is missing."))
        }
        try Hotd0g.grant(libraryRoot)
        let dir = presetsDir.appendingPathComponent(name, isDirectory: true)
        guard fm.fileExists(atPath: dir.path) else { throw HomePresetError.io(GMText("That Home Screen backup is missing.")) }
        var wrote = 0
        for (path, file) in [(iconStatePath, "IconState.plist"), (desiredIconStatePath, "DesiredIconState.plist")] {
            let src = dir.appendingPathComponent(file)
            guard let data = try? Data(contentsOf: src) else { continue }
            _ = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            try writeRawFile(path, data: data)
            wrote += 1
            log("restored \(file)")
        }
        guard wrote > 0 else { throw HomePresetError.io(GMText("That Home Screen backup is empty.")) }
        let recSrc = dir.appendingPathComponent("records.json")
        if let recs = try? Data(contentsOf: recSrc) {
            try? fm.createDirectory(at: recordsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? recs.write(to: recordsURL, options: .atomic)
        }
    }

    func deletePreset(name: String) {
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else { return }
        try? fm.removeItem(at: presetsDir.appendingPathComponent(name, isDirectory: true))
    }

    /// Écriture brute sur place (open/write/fsync) pour garder l'inode et les
    /// permissions des fichiers SpringBoard, plutôt qu'un remplacement atomique.
    private func writeRawFile(_ path: String, data: Data) throws {
        let file = (path as NSString).lastPathComponent
        let fd = open(path, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
        guard fd >= 0 else {
            throw HomePresetError.io("\(file): \(String(cString: strerror(errno)))")
        }
        defer { close(fd) }
        var ok = true
        data.withUnsafeBytes { raw in
            var remaining = raw.count
            var base = raw.baseAddress
            while remaining > 0 {
                let n = Darwin.write(fd, base, remaining)
                if n <= 0 { ok = false; break }
                remaining -= n
                base = base?.advanced(by: n)
            }
        }
        if !ok || fsync(fd) != 0 {
            throw HomePresetError.io("write \(file): \(String(cString: strerror(errno)))")
        }
    }
}
