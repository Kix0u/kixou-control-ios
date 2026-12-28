// SPDX-License-Identifier: GPL-3.0-only
// GestaltMoon — ToneStore.swift (eliyaabouei-cloud, GNU GPL v3).
// Rend muettes les tonalités d'avertissement d'enregistrement d'appel, avec
// sauvegarde / restauration / verrouillage. Approche et fichiers silencieux
// issus de LinkPass888/AirBeep (GPL-3.0), qui crédite YiHoooong/AirliftSilence.
// Les tonalités vivent dans /private/var/mobile/Library/CallServices/Greetings/default.

import Foundation

enum ToneStoreError: LocalizedError {
    case io(String)
    case missingBackup
    case missingAsset
    case locked

    var errorDescription: String? {
        switch self {
        case .io(let s): return GMText("Read/write failed: ") + s
        case .missingBackup: return GMText("No original tone backup is available.")
        case .missingAsset: return GMText("The bundled silent tones are missing.")
        case .locked: return GMText("The tone files are locked. Unlock them first.")
        }
    }
}

struct ToneFileSpec {
    let name: String
    let systemPath: String
    let resource: String
    let ext: String
    let optional: Bool
}

final class ToneStore {
    static let shared = ToneStore()

    private let fm = FileManager.default

    let files: [ToneFileSpec] = [
        ToneFileSpec(name: "StartDisclosureWithTone.m4a",
                     systemPath: "/private/var/mobile/Library/CallServices/Greetings/default/StartDisclosureWithTone.m4a",
                     resource: "AirBeepStartSilence", ext: "m4a", optional: false),
        ToneFileSpec(name: "StartDisclosure.caf",
                     systemPath: "/private/var/mobile/Library/CallServices/Greetings/default/StartDisclosure.caf",
                     resource: "AirBeepStartSilence", ext: "caf", optional: true),
        ToneFileSpec(name: "StopDisclosure.caf",
                     systemPath: "/private/var/mobile/Library/CallServices/Greetings/default/StopDisclosure.caf",
                     resource: "AirBeepStopSilence", ext: "caf", optional: true),
    ]

    private var backupDir: URL {
        KITDevice.appSupport.appendingPathComponent("GestaltMoon/ToneBackups", isDirectory: true)
    }

    /// Accorde l'accès worse_query au dossier des tonalités (et à Library en repli).
    private func grantAccess() {
        if (try? Hotd0g.grant("/private/var/mobile/Library/CallServices/Greetings/default")) == nil {
            try? Hotd0g.grant("/private/var/mobile/Library")
        }
    }

    // MARK: - État

    var hasBackup: Bool {
        files.contains { !$0.optional && fm.fileExists(atPath: backupDir.appendingPathComponent($0.name).path) }
    }

    private func silentData(_ spec: ToneFileSpec) -> Data? {
        guard let url = Bundle.main.url(forResource: spec.resource, withExtension: spec.ext) else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Lit un fichier de tonalité sans échouer s'il est absent ou remplacé par
    /// un dossier par un autre outil.
    private func readToneFile(_ path: String) throws -> Data? {
        do {
            return try Hotd0g.readOptional(path)
        } catch {
            let ns = error as NSError
            if ns.domain == NSPOSIXErrorDomain && ns.code == Int(EISDIR) {
                return nil
            }
            if error.localizedDescription.contains("Is a directory") || error.localizedDescription.contains("errno 21") {
                return nil
            }
            throw error
        }
    }

    /// Vrai quand toutes les tonalités présentes et lisibles sont égales au silence fourni.
    func isSilenced() -> Bool {
        grantAccess()
        var sawOne = false
        for spec in files {
            let current = try? readToneFile(spec.systemPath)
            guard let bytes = current ?? nil else {
                if spec.optional { continue }
                return false
            }
            guard let silent = silentData(spec) else { return false }
            sawOne = true
            if bytes != silent { return false }
        }
        return sawOne
    }

    func isLocked() -> Bool {
        grantAccess()
        for spec in files {
            if Hotd0g.isLocked(spec.systemPath) == true { return true }
        }
        return false
    }

    // MARK: - Opérations

    private func backupIfNeeded(_ log: (String) -> Void) throws {
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        for spec in files {
            let dest = backupDir.appendingPathComponent(spec.name)
            if fm.fileExists(atPath: dest.path) { continue }
            guard let data = try readToneFile(spec.systemPath) else {
                continue // absent (tonalité optionnelle ou non fournie)
            }
            try data.write(to: dest, options: .atomic)
            log(T("sauvegardé %@", String(describing: spec.name)))
        }
    }

    func silence(log: (String) -> Void) throws {
        grantAccess()
        if isLocked() { throw ToneStoreError.locked }
        try backupIfNeeded(log)
        var silencedCount = 0
        for spec in files {
            guard (try readToneFile(spec.systemPath)) != nil else {
                if spec.optional { continue }
                throw ToneStoreError.io(spec.name + " " + GMText("is missing"))
            }
            guard let silent = silentData(spec) else {
                if spec.optional { continue }
                throw ToneStoreError.missingAsset
            }
            try Hotd0g.write(spec.systemPath, silent)
            if try readToneFile(spec.systemPath) != silent {
                throw ToneStoreError.io(GMText("verification failed: ") + spec.name)
            }
            silencedCount += 1
            log(T("silencié %@", String(describing: spec.name)))
        }
        if silencedCount == 0 {
            throw ToneStoreError.io(GMText("No modifiable disclosure tone files were found."))
        }
    }

    func restore(log: (String) -> Void) throws {
        grantAccess()
        if isLocked() { throw ToneStoreError.locked }
        // Vérifie chaque original disponible avant de lancer une restauration
        // potentiellement partielle.
        var originals: [(ToneFileSpec, Data)] = []
        var missing: [String] = []
        for spec in files {
            let src = backupDir.appendingPathComponent(spec.name)
            guard let data = try StoredFile.readIfPresent(src), !data.isEmpty else {
                if !spec.optional || fm.fileExists(atPath: src.path) {
                    missing.append(spec.name)
                }
                continue
            }
            originals.append((spec, data))
        }
        guard !originals.isEmpty else {
            throw ToneStoreError.missingBackup
        }
        for (spec, data) in originals {
            try Hotd0g.write(spec.systemPath, data)
            guard try readToneFile(spec.systemPath) == data else {
                throw ToneStoreError.io(GMText("verification failed: ") + spec.name)
            }
            log(T("restauré %@", String(describing: spec.name)))
        }
        // D'anciennes versions ont pu ne sauvegarder que quelques originaux :
        // ils restent récupérables, mais on le signale.
        if !missing.isEmpty {
            throw ToneStoreError.io(missing.joined(separator: ", ") + " " + GMText("is missing"))
        }
    }

    func setLocked(_ locked: Bool, log: (String) -> Void) throws {
        grantAccess()
        for spec in files {
            let present = ((try? readToneFile(spec.systemPath)) ?? nil) != nil
            guard present else { continue }
            try Hotd0g.setLocked(spec.systemPath, locked)
            log("\(locked ? "verrouillé" : "déverrouillé") \(spec.name)")
        }
    }
}

@MainActor
final class ToneModel: ObservableObject {
    @Published var silenced = false
    @Published var locked = false
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var message: String?
    @Published var hasBackup = false

    func refresh() async {
        guard !busy else { return }
        let store = ToneStore.shared
        let snap: (Bool, Bool, Bool) = await Task.detached { (store.isSilenced(), store.isLocked(), store.hasBackup) }.value
        silenced = snap.0
        locked = snap.1
        hasBackup = snap.2
    }

    private func run(_ title: String, _ body: @escaping ((String) -> Void) throws -> Void,
                     success: String) async {
        guard !busy else { return }
        busy = true
        busyTitle = title
        message = nil
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                try body { TweakLogStore.shared.log("[gm-tones] " + $0) }
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value
        busy = false
        switch result {
        case .success:
            KixouHaptics.success()
            message = success
        case .failure(let error):
            KixouHaptics.error()
            message = GMText("Failed: ") + error.localizedDescription
        }
        await refresh()
    }

    func silence() async {
        await run(T("Silenciation…"),
                  { log in try ToneStore.shared.silence(log: log) },
                  success: GMText("The recording tones are now silent."))
    }

    func restore() async {
        await run(T("Restauration…"),
                  { log in try ToneStore.shared.restore(log: log) },
                  success: GMText("The original recording tones were restored."))
    }

    func setLocked(_ value: Bool) async {
        await run(value ? T("Verrouillage…") : T("Déverrouillage…"),
                  { log in try ToneStore.shared.setLocked(value, log: log) },
                  success: value ? GMText("Tone files locked.") : GMText("Tone files unlocked."))
    }
}
