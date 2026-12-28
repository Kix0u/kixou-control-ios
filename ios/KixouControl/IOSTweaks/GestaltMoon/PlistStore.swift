// SPDX-License-Identifier: GPL-3.0-only
// GestaltMoon — PlistStore.swift (eliyaabouei-cloud, GNU GPL v3).
// Édition directe des préférences avec instantané par clé. Le domaine n'est
// jamais remplacé en entier par une sauvegarde : d'autres réglages ont pu
// changer entre-temps. Adapté à Kixou Tweaks iOS (accès worse_query).

import Foundation

enum PlistDomain: String, CaseIterable {
    case globalPreferences = ".GlobalPreferences"
    case camera = "com.apple.camera"
    case sharingd = "com.apple.sharingd"
    case coreAnimation = "com.apple.coreanimation"
    case pasteboard = "com.apple.Pasteboard"
    case accessibility = "com.apple.Accessibility"
    case safari = "com.apple.mobilesafari"
    case coreMotion = "com.apple.CoreMotion"
    case appStore = "com.apple.AppStore"
    case backboardd = "com.apple.backboardd"
    case wifiUI = "com.apple.wifi.ui"
    case softwareUpdateServices = "com.apple.softwareupdateservicesd"
    case demoSettings = "com.apple.demo-settings"
    // Domaines des profils de diagnostic (écran Expérimental).
    case mobileBluetoothDebug = "com.apple.MobileBluetooth.debug"
    case coreCaptureBT = "com.apple.corecapture.configure.bt"
    case apsd = "com.apple.apsd"
    case persistentConnection = "com.apple.persistentconnection"
    case assistantLogging = "com.apple.assistant.logging"
    case voiceTrigger = "com.apple.voicetrigger"
    case voiceServicesLogging = "com.apple.voiceserviceslogging"
    case commcenter = "com.apple.commcenter"
    case ccPerformanceTrace = "com.apple.control-center.PerformanceTraceModule"
    case coreAudioCAReporting = "com.apple.coreaudio.careporting"
    case tailspin = "com.apple.tailspin"
    case powerlogd = "com.apple.powerlogd"
    case locationd = "com.apple.locationd"
    case gpsd = "gpsd"
    case homed = "com.apple.homed"
    case tapToRadar = "com.apple.TapToRadar"
    case wifiApp = "com.apple.wifi.app"
    case chronod = "com.apple.chronod"

    var fileName: String { rawValue + ".plist" }
}

enum PlistStoreError: LocalizedError {
    case io(String)
    var errorDescription: String? {
        switch self {
        case .io(let s): return GMText("Read/write failed: ") + s
        }
    }
}

final class PlistStore {
    static let shared = PlistStore()

    let accessMethod = "worse_query · Library/Preferences"
    private let recordKey = "KixouGestaltMoon.prefs.written.v1"

    // MARK: - Clés écrites par GestaltMoon (pour la restauration)

    private func recordedKeys(_ domain: PlistDomain) -> [String] {
        let map = UserDefaults.standard.dictionary(forKey: recordKey) as? [String: [String]] ?? [:]
        return map[domain.rawValue] ?? []
    }

    private func snapshotURL(_ domain: PlistDomain) -> URL {
        KITDevice.appSupport
            .appendingPathComponent("GestaltMoon/PreferenceBackups", isDirectory: true)
            .appendingPathComponent(domain.fileName)
    }

    /// Un tableau vide note une clé absente à l'origine. Un élément conserve
    /// sa valeur plist exacte, y compris un false explicite ou une collection vide.
    private func originals(_ domain: PlistDomain) throws -> [String: [Any]] {
        let url = snapshotURL(domain)
        guard let data = try StoredFile.readIfPresent(url) else {
            return [:]
        }
        guard let values = try StoredFile.dictionary(data, at: url) as? [String: [Any]],
              !values.isEmpty, values.values.allSatisfy({ $0.count <= 1 }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return values
    }

    private func snapshot(_ domain: PlistDomain, keys: [String], current: [String: Any]) throws {
        var saved = try originals(domain)
        let legacy = Set(recordedKeys(domain))
        for key in keys where saved[key] == nil && !legacy.contains(key) {
            saved[key] = current[key].map { [$0] } ?? []
        }
        guard !saved.isEmpty else {
            return
        }
        let url = snapshotURL(domain)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let bytes = try PropertyListSerialization.data(fromPropertyList: saved, format: .binary, options: 0)
        try bytes.write(to: url, options: .atomic)
    }

    private func clearRecorded(_ domain: PlistDomain) {
        var map = UserDefaults.standard.dictionary(forKey: recordKey) as? [String: [String]] ?? [:]
        map.removeValue(forKey: domain.rawValue)
        UserDefaults.standard.set(map, forKey: recordKey)
    }

    // MARK: - Lecture / écriture directe des plists système

    /// Lit la vraie préférence sous /private/var/mobile/Library/Preferences/.
    func value(forKey key: String, domain: PlistDomain) -> Any? {
        readDiskDictionary(domain)?[key]
    }

    /// Lit tout le dictionnaire du domaine en une fois.
    func dictionary(for domain: PlistDomain) -> [String: Any] {
        readDiskDictionary(domain) ?? [:]
    }

    private func readDiskDictionary(_ domain: PlistDomain) -> [String: Any]? {
        guard (try? Hotd0g.grant("/private/var/mobile/Library")) != nil else { return nil }
        let path = "/private/var/mobile/Library/Preferences/" + domain.fileName
        guard let data = FileManager.default.contents(atPath: path),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let parsed = obj as? [String: Any] else { return nil }
        return parsed
    }

    func hasBackup(_ domain: PlistDomain) -> Bool {
        !recordedKeys(domain).isEmpty || FileManager.default.fileExists(atPath: snapshotURL(domain).path)
    }

    // MARK: - Écriture

    /// Réglage utilisateur (OFF par défaut) : quand il est activé, l'écriture
    /// est réaffirmée plusieurs fois pour battre cfprefsd, puis relue.
    static let reassertDefaultsKey = "kixou_gm_reassert_writes"

    /// Écrit `changes` dans le plist du domaine. Renvoie true si le système a
    /// remis les anciennes valeurs juste après (seulement en mode réaffirmé).
    @discardableResult
    func write(_ domain: PlistDomain, changes: [String: Any?], log: (String) -> Void) throws -> Bool {
        guard !changes.isEmpty else { return false }
        for (key, value) in changes {
            log("set \(key) = \(value.map { "\($0)" } ?? "<remove>") in \(domain.fileName)")
        }
        try writeFileFallback(domain, changes: changes, captureOriginals: true, log: log)
        guard UserDefaults.standard.bool(forKey: Self.reassertDefaultsKey) else { return false }
        reinforce(domain, changes: changes, log: log)
        let didRevert = systemReverted(domain, changes: changes)
        if didRevert { log(T("⚠ %@ : le système a remis les anciennes valeurs", String(describing: domain.fileName))) }
        return didRevert
    }

    private func systemReverted(_ domain: PlistDomain, changes: [String: Any?]) -> Bool {
        Thread.sleep(forTimeInterval: 1.0)
        let url = URL(fileURLWithPath: "/private/var/mobile/Library/Preferences/" + domain.fileName)
        guard let data = try? Data(contentsOf: url),
              let dict = try? StoredFile.dictionary(data, at: url) else { return false }
        for (key, value) in changes {
            if let value {
                if !Self.plistEqual(dict[key], value) { return true }
            } else if dict[key] != nil {
                return true
            }
        }
        return false
    }

    private static func plistEqual(_ a: Any?, _ b: Any?) -> Bool {
        guard let a = a as? NSObject else { return b == nil }
        guard let b = b as? NSObject else { return false }
        return a.isEqual(b)
    }

    private func reinforce(_ domain: PlistDomain, changes: [String: Any?], log: (String) -> Void) {
        for round in 1...6 {
            Thread.sleep(forTimeInterval: 0.4)
            do {
                try writeFileFallback(domain, changes: changes, captureOriginals: false, log: { _ in })
            } catch {
                log(T("réaffirmation %@ échouée : %@", String(describing: round), String(describing: error.localizedDescription)))
                break
            }
        }
        log(T("réaffirmé %@ clé(s) dans %@ sur plusieurs tours", String(describing: changes.count), String(describing: domain.fileName)))
    }

    private func writeFileFallback(_ domain: PlistDomain, changes: [String: Any?],
                                   captureOriginals: Bool, log: (String) -> Void) throws {
        do {
            try Hotd0g.grant("/private/var/mobile/Library")
        } catch {
            throw PlistStoreError.io(T("accès Library refusé : %@", String(describing: error.localizedDescription)))
        }
        let path = "/private/var/mobile/Library/Preferences/" + domain.fileName
        let url = URL(fileURLWithPath: path)
        let existing = try StoredFile.readIfPresent(url)
        var dict = try existing.map { try StoredFile.dictionary($0, at: url) } ?? [:]
        if captureOriginals {
            try snapshot(domain, keys: Array(changes.keys), current: dict)
        }
        for (key, value) in changes {
            if let value {
                dict[key] = value
            } else {
                dict.removeValue(forKey: key)
            }
        }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0) else {
            throw PlistStoreError.io(T("encodage impossible de %@", String(describing: domain.fileName)))
        }
        do {
            try data.write(to: url)
        } catch {
            throw PlistStoreError.io(T("%@ non inscriptible : %@", String(describing: domain.fileName), String(describing: error.localizedDescription)))
        }
        guard try Data(contentsOf: url) == data else {
            throw PlistStoreError.io(T("vérification échouée : %@", String(describing: domain.fileName)))
        }
        log(T("%@ clé(s) écrite(s) dans %@ — redémarrage requis", String(describing: changes.count), String(describing: domain.fileName)))
    }

    // MARK: - Restauration

    @discardableResult
    func restore(_ domain: PlistDomain, log: (String) -> Void) throws -> Bool {
        let saved = try originals(domain)
        var changes: [String: Any?] = [:]
        for key in recordedKeys(domain) {
            changes.updateValue(nil, forKey: key)
        }
        for (key, values) in saved {
            changes.updateValue(values.first, forKey: key)
        }
        guard !changes.isEmpty else {
            return false
        }
        try writeFileFallback(domain, changes: changes, captureOriginals: false, log: log)
        if !saved.isEmpty {
            try FileManager.default.removeItem(at: snapshotURL(domain))
        }
        clearRecorded(domain)
        return true
    }

    // MARK: - Diagnostics

    func diagnostics() -> String {
        var lines: [String] = [T("accès : %@", String(describing: accessMethod))]
        for domain in PlistDomain.allCases {
            let saved = (try? originals(domain)) ?? [:]
            let recorded = Set(recordedKeys(domain)).union(saved.keys).sorted()
            lines.append(T("%@ : écrites=%@", String(describing: domain.rawValue), String(describing: recorded.count)))
            var sample: [String] = []
            for key in recorded.prefix(6) {
                if let v = value(forKey: key, domain: domain) { sample.append("\(key)=\(v)") }
            }
            if !sample.isEmpty { lines.append("   " + sample.joined(separator: ", ")) }
        }
        return lines.joined(separator: "\n")
    }
}
