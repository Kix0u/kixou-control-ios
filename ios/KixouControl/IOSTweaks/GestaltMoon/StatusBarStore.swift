// SPDX-License-Identifier: GPL-3.0-only
//
//  StatusBarStore.swift
//  Barre d'état GestaltMoon : configuration, préréglages, écriture vérifiée de
//  statusBarOverrides (struct classique) ou StatusBarOverrides.archive (iOS 27+),
//  sauvegarde et restauration. Porté de GestaltMoon (eliyaabouei-cloud), Samae
//  (Mikasa-san) et Facet (huami1314), GNU GPL v3.
//  Adapté à KixouControl : Hotd0g (KITAccess), sauvegardes dans Application
//  Support/KixouTweaks/GestaltMoon, textes via GMText.
//

import Foundation

enum StatusBarStoreError: LocalizedError {
    case io(String)

    var errorDescription: String? {
        switch self {
        case .io(let s): return GMText("Read/write failed: ") + s
        }
    }
}

/// L'ensemble des remplacements visibles par l'utilisateur. Chaque drapeau
/// `…On` conditionne sa valeur.
struct StatusBarConfig: Equatable, Codable {
    var carrierOn = false
    var carrier = ""
    var cellularType = 10
    var secondaryCarrierOn = false
    var secondaryCarrier = ""
    var timeOn = false
    var time = ""
    var batteryOn = false
    var battery = 100
    var gsmOn = false
    var gsmBars = 4
    var secondaryGsmOn = false
    var secondaryGsmBars = 4
    var wifiOn = false
    var wifiBars = 3
    var breadcrumbOn = false
    var breadcrumb = ""
    var hideVPN = false
    var hideLocation = false
    var hideRotationLock = false
    var hideAlarm = false
    var hideRingerSilence = false
    var hideQuietMode = false
    var hideBluetooth = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        carrierOn = try c.decodeIfPresent(Bool.self, forKey: .carrierOn) ?? false
        carrier = try c.decodeIfPresent(String.self, forKey: .carrier) ?? ""
        cellularType = try c.decodeIfPresent(Int.self, forKey: .cellularType) ?? 10
        secondaryCarrierOn = try c.decodeIfPresent(Bool.self, forKey: .secondaryCarrierOn) ?? false
        secondaryCarrier = try c.decodeIfPresent(String.self, forKey: .secondaryCarrier) ?? ""
        timeOn = try c.decodeIfPresent(Bool.self, forKey: .timeOn) ?? false
        time = try c.decodeIfPresent(String.self, forKey: .time) ?? ""
        batteryOn = try c.decodeIfPresent(Bool.self, forKey: .batteryOn) ?? false
        battery = try c.decodeIfPresent(Int.self, forKey: .battery) ?? 100
        gsmOn = try c.decodeIfPresent(Bool.self, forKey: .gsmOn) ?? false
        gsmBars = try c.decodeIfPresent(Int.self, forKey: .gsmBars) ?? 4
        secondaryGsmOn = try c.decodeIfPresent(Bool.self, forKey: .secondaryGsmOn) ?? false
        secondaryGsmBars = try c.decodeIfPresent(Int.self, forKey: .secondaryGsmBars) ?? 4
        wifiOn = try c.decodeIfPresent(Bool.self, forKey: .wifiOn) ?? false
        wifiBars = try c.decodeIfPresent(Int.self, forKey: .wifiBars) ?? 3
        breadcrumbOn = try c.decodeIfPresent(Bool.self, forKey: .breadcrumbOn) ?? false
        breadcrumb = try c.decodeIfPresent(String.self, forKey: .breadcrumb) ?? ""
        hideVPN = try c.decodeIfPresent(Bool.self, forKey: .hideVPN) ?? false
        hideLocation = try c.decodeIfPresent(Bool.self, forKey: .hideLocation) ?? false
        hideRotationLock = try c.decodeIfPresent(Bool.self, forKey: .hideRotationLock) ?? false
        hideAlarm = try c.decodeIfPresent(Bool.self, forKey: .hideAlarm) ?? false
        hideRingerSilence = try c.decodeIfPresent(Bool.self, forKey: .hideRingerSilence) ?? false
        hideQuietMode = try c.decodeIfPresent(Bool.self, forKey: .hideQuietMode) ?? false
        hideBluetooth = try c.decodeIfPresent(Bool.self, forKey: .hideBluetooth) ?? false
    }

    var isEmpty: Bool { self == StatusBarConfig() }

    var hasHiddenIcons: Bool {
        hideVPN || hideLocation || hideRotationLock || hideAlarm
            || hideRingerSilence || hideQuietMode || hideBluetooth
    }

    var hasCarrierName: Bool {
        (carrierOn && !carrier.isEmpty) || (secondaryCarrierOn && !secondaryCarrier.isEmpty)
    }

    var hasAnyArchiveOverride: Bool {
        hasCarrierName
            || (timeOn && !time.isEmpty)
            || batteryOn
            || gsmOn
            || secondaryGsmOn
            || wifiOn
            || (breadcrumbOn && !breadcrumb.isEmpty)
            || hasHiddenIcons
    }

    /// N'annule qu'un remplacement déjà appliqué. Un champ texte incomplet doit
    /// passer par la validation au lieu de déclencher une restauration.
    func removesLastOverride(from previous: StatusBarConfig) -> Bool {
        previous.hasAnyArchiveOverride && !hasAnyArchiveOverride
            && !carrierOn && !secondaryCarrierOn && !timeOn && !breadcrumbOn
    }

    /// Remplit la structure C lue par SpringBoard (statusBarOverrides classique).
    func toNative() -> GestaltMoonStatusBarConfig {
        var c = GestaltMoonStatusBarConfig()
        c.overrideCarrier = carrierOn ? 1 : 0
        c.overrideSecondaryCarrier = secondaryCarrierOn ? 1 : 0
        c.overrideTime = timeOn ? 1 : 0
        c.overrideBattery = batteryOn ? 1 : 0
        c.batteryCapacity = Int32(battery)
        c.overrideGSMBars = gsmOn ? 1 : 0
        c.gsmBars = Int32(gsmBars)
        c.overrideSecondaryGSMBars = secondaryGsmOn ? 1 : 0
        c.secondaryGsmBars = Int32(secondaryGsmBars)
        c.overrideWiFiBars = wifiOn ? 1 : 0
        c.wifiBars = Int32(wifiBars)
        c.overrideBreadcrumb = breadcrumbOn ? 1 : 0
        setCString(carrier, into: &c.carrier)
        setCString(secondaryCarrier, into: &c.secondaryCarrier)
        setCString(time, into: &c.timeText)
        setCString(breadcrumb, into: &c.breadcrumb)
        return c
    }
}

/// Copie une chaîne Swift dans un tableau C `char[]` fixe, tronquée à la taille.
private func setCString<T>(_ s: String, into dest: inout T) {
    withUnsafeMutableBytes(of: &dest) { raw in
        guard let base = raw.baseAddress else { return }
        let cap = raw.count
        memset(base, 0, cap)
        let bytes = Array(s.utf8.prefix(cap - 1))
        bytes.withUnsafeBytes { src in
            if let s = src.baseAddress { memcpy(base, s, bytes.count) }
        }
    }
}

/// Un préréglage nommé de la barre d'état.
struct StatusPreset: Codable, Identifiable, Equatable {
    let name: String
    let config: StatusBarConfig

    var id: String { name.lowercased() }
}

extension StatusBarConfig {
    /// Le menu « Réinitialiser un élément » et les préréglages partagent le
    /// même ensemble de commutateurs visibles (clés = textes GestaltMoon).
    static let items: [(String, WritableKeyPath<StatusBarConfig, Bool>)] = [
        ("Carrier name", \.carrierOn), ("Second SIM name", \.secondaryCarrierOn),
        ("Clock text", \.timeOn), ("Battery percentage", \.batteryOn),
        ("Cellular bars", \.gsmOn), ("Second SIM bars", \.secondaryGsmOn),
        ("Wi-Fi bars", \.wifiOn), ("Hide VPN", \.hideVPN),
        ("Hide Location", \.hideLocation), ("Hide Rotation Lock", \.hideRotationLock),
        ("Hide Alarm", \.hideAlarm), ("Hide Silent Bell", \.hideRingerSilence),
        ("Hide Focus", \.hideQuietMode), ("Hide Bluetooth", \.hideBluetooth),
    ]

    func validated(archive: Bool) throws -> StatusBarConfig {
        guard (0...100).contains(battery), (0...4).contains(gsmBars),
              (0...4).contains(secondaryGsmBars), (0...3).contains(wifiBars),
              (0...15).contains(cellularType),
              [carrier, secondaryCarrier, time, breadcrumb].allSatisfy({
                  $0.utf8.count <= 1024 && !$0.contains("\0")
              }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var value = self
        // Le fil d'Ariane n'a pas de champ dans l'écran : jamais activé par un préréglage.
        value.breadcrumbOn = false
        value.breadcrumb = ""
        // Les icônes masquées n'existent que dans l'archive (iOS 27+).
        if !archive {
            value.hideVPN = false
            value.hideLocation = false
            value.hideRotationLock = false
            value.hideAlarm = false
            value.hideRingerSilence = false
            value.hideQuietMode = false
            value.hideBluetooth = false
        }
        return value
    }
}

/// Règles de validation des préréglages (noms uniques ≤ 48 caractères).
enum StatusPresetRules {
    static let byteLimit = 2 * 1024 * 1024

    static func validated(_ presets: [StatusPreset], archive: Bool) throws -> [StatusPreset] {
        var names = Set<String>()
        return try presets.map { preset in
            let name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 48, names.insert(name.lowercased()).inserted else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return StatusPreset(name: name, config: try preset.config.validated(archive: archive))
        }
    }
}

/// Contrôle préalable de l'archive avant de l'écrire : un bplist binaire
/// NSKeyedArchiver bien formé, dont la projection des opérateurs se relit.
extension StatusBarArchive {
    static func validate(_ data: Data) -> String? {
        guard data.count >= 64, data.starts(with: Data("bplist00".utf8)) else {
            return "not a binary plist"
        }
        var fmt = PropertyListSerialization.PropertyListFormat.xml
        guard let raw = try? PropertyListSerialization.propertyList(from: data, options: [], format: &fmt),
              fmt == .binary,
              let top = raw as? [String: Any],
              (top["$archiver"] as? String) == "NSKeyedArchiver",
              let objects = top["$objects"] as? [Any], !objects.isEmpty else {
            return "binary plist round-trip failed"
        }
        guard carrierNames(from: data) != nil else {
            return "carrier projection unarchive failed"
        }
        return nil
    }
}

final class StatusBarStore {
    static let shared = StatusBarStore()

    private let fm = FileManager.default
    private let springBoardDir = "/private/var/mobile/Library/SpringBoard"
    private let file = "/private/var/mobile/Library/SpringBoard/statusBarOverrides"
    private let archiveFile = StatusBarArchive.path

    /// iOS 27+ lit StatusBarOverrides.archive à la place de la structure classique.
    var usesArchive: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))
    }
    let accessMethod = "worse_query (KITAccess)"

    private var backupDir: URL {
        KITDevice.appSupport.appendingPathComponent("GestaltMoon/StatusBarBackup", isDirectory: true)
    }

    private var backupURL: URL { backupDir.appendingPathComponent("statusBarOverrides") }

    private var archiveBackupURL: URL { backupDir.appendingPathComponent("StatusBarOverrides.archive") }

    var hasBackup: Bool {
        fm.fileExists(atPath: (usesArchive ? archiveBackupURL : backupURL).path)
    }

    /// Photographie le fichier de remplacement courant avant la première écriture.
    private func backupOriginalIfNeeded(_ log: (String) -> Void) throws {
        try? Hotd0g.grant(springBoardDir)
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: backupURL.path) {
            if let data = try Hotd0g.readOptional(file) {
                try data.write(to: backupURL, options: .atomic)
                log("backed up original statusBarOverrides (\(data.count)B)")
            } else {
                try Data().write(to: backupURL, options: .atomic)
                log("no original statusBarOverrides; recorded empty backup")
            }
        }
        if !fm.fileExists(atPath: archiveBackupURL.path) {
            if let data = try Hotd0g.readOptional(archiveFile) {
                try data.write(to: archiveBackupURL, options: .atomic)
                log("backed up original StatusBarOverrides.archive (\(data.count)B)")
            } else {
                try Data().write(to: archiveBackupURL, options: .atomic)
                log("no original StatusBarOverrides.archive; recorded empty backup")
            }
        }
    }

    func apply(_ config: StatusBarConfig, log: (String) -> Void) throws {
        try backupOriginalIfNeeded(log)

        if usesArchive {
            guard config.hasAnyArchiveOverride else {
                throw StatusBarStoreError.io(GMText("Enable at least one status bar override before applying."))
            }
            guard let data = StatusBarArchive.data(from: config) else {
                throw StatusBarStoreError.io(GMText("could not build StatusBarOverrides.archive"))
            }
            // Contrôle préalable : ne jamais confier à SpringBoard une archive
            // malformée ou d'une mauvaise sous-classe (risque de crash-loop).
            if let problem = StatusBarArchive.validate(data) {
                throw StatusBarStoreError.io(T("Archive de barre d'état refusée par la validation : %@", String(describing: problem)))
            }
            try writeVerified(archiveFile, data, name: "StatusBarOverrides.archive", log: log)
            return
        }

        let data = GestaltMoonStatusBarOverrideData(config.toNative())
        try writeVerified(file, data, name: "statusBarOverrides", log: log)
    }

    private func writeVerified(_ path: String, _ data: Data, name: String, log: (String) -> Void) throws {
        try Hotd0g.write(path, data)
        // Relu pour confirmer que SpringBoard verra bien nos octets.
        if let readback = try Hotd0g.readOptional(path), readback == data {
            log("wrote + verified \(name) (\(data.count)B)")
        } else {
            throw StatusBarStoreError.io(GMText("verification failed: ") + name)
        }
    }

    func restore(log: (String) -> Void) throws {
        try? Hotd0g.grant(springBoardDir)
        // iOS stock n'a ni statusBarOverrides ni StatusBarOverrides.archive.
        // Supprimer les deux directement évite de réécrire une sauvegarde
        // périmée capturée après une réinstallation ou un changement d'identifiant.
        try Hotd0g.remove(file)
        log("removed statusBarOverrides")
        try Hotd0g.remove(archiveFile)
        log("removed StatusBarOverrides.archive (reboot required; do not respring)")

        let activePath = usesArchive ? archiveFile : file
        if try Hotd0g.readOptional(activePath) != nil {
            let name = usesArchive ? "StatusBarOverrides.archive" : "statusBarOverrides"
            throw StatusBarStoreError.io(GMText("verification failed: ") + name)
        }
        try? fm.removeItem(at: backupURL)
        try? fm.removeItem(at: archiveBackupURL)
    }

    /// Supprime de force les fichiers de remplacement (les deux formats) pour
    /// que SpringBoard revienne à la vraie barre d'état. Contrairement à
    /// `restore`, ignore toute sauvegarde : c'est l'action « réinitialiser ».
    func resetOverrides(log: (String) -> Void) throws {
        try? Hotd0g.grant(springBoardDir)
        try? Hotd0g.remove(file)
        try? Hotd0g.remove(archiveFile)
        log("deleted status bar override files")
        let activePath = usesArchive ? archiveFile : file
        if try Hotd0g.readOptional(activePath) != nil {
            let name = (activePath as NSString).lastPathComponent
            throw StatusBarStoreError.io(T("Suppression impossible : %@", String(describing: name)))
        }
    }

    /// Restauration légère sans toucher au format inactif ni rejouer de vieilles
    /// sauvegardes (utilisée quand le dernier remplacement vient d'être annulé).
    func restoreActiveOverride(log: (String) -> Void) throws {
        try? Hotd0g.grant(springBoardDir)
        let destination = usesArchive ? archiveFile : file
        let name = (destination as NSString).lastPathComponent
        try Hotd0g.remove(destination)
        guard try Hotd0g.readOptional(destination) == nil else {
            throw StatusBarStoreError.io(GMText("verification failed: ") + name)
        }
        try? fm.removeItem(at: usesArchive ? archiveBackupURL : backupURL)
        log("removed and verified \(name)")
    }

    func diagnostics() -> String {
        try? Hotd0g.grant(springBoardDir)
        var lines: [String] = []
        lines.append(T("Accès : %@", String(describing: accessMethod)))
        let route = usesArchive ? "StatusBarOverrides.archive (iOS 27+)" : T("struct classique")
        lines.append(T("Route : %@", String(describing: route)))
        do {
            let current = try Hotd0g.readOptional(file)
            let size = current.map { "\($0.count)B" } ?? T("absent")
            lines.append("statusBarOverrides: \(size) (struct \(GestaltMoonStatusBarOverrideDataSize())B)")
        } catch {
            lines.append("statusBarOverrides: " + T("échec de lecture : %@", String(describing: error.localizedDescription)))
        }
        do {
            let archive = try Hotd0g.readOptional(archiveFile)
            if let archive {
                let summary: String
                if let names = StatusBarArchive.carrierNames(from: archive) {
                    summary = "carrier=\(names.primary ?? "-")/\(names.secondary ?? "-")"
                } else {
                    summary = T("décodage des opérateurs impossible")
                }
                lines.append("StatusBarOverrides.archive: \(archive.count)B \(summary)")
            } else {
                lines.append("StatusBarOverrides.archive: " + T("absent"))
            }
        } catch {
            lines.append("StatusBarOverrides.archive: " + T("échec de lecture : %@", String(describing: error.localizedDescription)))
        }
        lines.append(T("Sauvegarde : %@", String(describing: hasBackup)))
        return lines.joined(separator: "\n")
    }
}

/// Accumule les lignes de journal d'une tâche hors du thread principal.
final class LineCollector {
    private let lock = NSLock()
    private var lines: [String] = []

    func add(_ line: String) {
        lock.lock()
        lines.append(line)
        lock.unlock()
    }

    var snapshot: [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }
}

@MainActor
final class StatusBarModel: ObservableObject {
    @Published var config = StatusBarConfig()
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var log: [String] = []
    @Published var alertMessage: String?
    @Published var diagnostics = ""
    /// Contrôle si l'alerte propose un respring NeoSpring. Doit rester faux
    /// après une restauration iOS 27+ (un respring ferait réécrire l'ancien
    /// remplacement par systemstatusd).
    @Published var offerRespring = false

    private var applied = StatusBarConfig()
    @Published private(set) var presets: [StatusPreset] = []
    @Published private(set) var presetError: String?

    private var presetsURL: URL {
        configURL.deletingLastPathComponent().appendingPathComponent("status-presets.json")
    }

    /// Ne publie qu'après l'enregistrement atomique. Un fichier existant
    /// corrompu ne doit pas devenir une liste vide au prochain enregistrement.
    func replacePresets(_ values: [StatusPreset]) throws {
        guard presetError == nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let checked = try StatusPresetRules.validated(values, archive: usesArchive)
        let data = try JSONEncoder().encode(checked)
        guard data.count <= StatusPresetRules.byteLimit else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        try FileManager.default.createDirectory(at: presetsURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: presetsURL, options: .atomic)
        presets = checked
    }

    /// Persisté en fichier plutôt qu'en UserDefaults : un respring juste après
    /// Apply peut perdre une écriture non synchronisée, et les interrupteurs
    /// revenaient à zéro alors que le remplacement était appliqué.
    private var configURL: URL {
        KITDevice.appSupport.appendingPathComponent("GestaltMoon/statusBar-config.json")
    }

    private func loadConfig() -> StatusBarConfig? {
        guard let data = try? Data(contentsOf: configURL),
              let saved = try? JSONDecoder().decode(StatusBarConfig.self, from: data) else { return nil }
        return saved
    }

    private func saveConfig(_ config: StatusBarConfig) {
        try? FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(config) {
            try? data.write(to: configURL, options: .atomic)
        }
    }

    var usesArchive: Bool { StatusBarStore.shared.usesArchive }

    // Les préférences enregistrées peuvent survivre à l'archive ou venir d'un
    // autre encodeur.
    var canApply: Bool {
        config != applied || (usesArchive && config.hasCarrierName)
    }

    init() {
        do {
            if let data = try StoredFile.readIfPresent(presetsURL) {
                let saved = try JSONDecoder().decode([StatusPreset].self, from: data)
                presets = try StatusPresetRules.validated(saved, archive: usesArchive)
            }
        } catch {
            presetError = error.localizedDescription
        }
        if let saved = loadConfig() {
            config = saved
            applied = saved
        }
    }

    func apply() async {
        guard !busy else { return }
        let desired = config
        let restoringLast = desired.removesLastOverride(from: applied)
        busy = true
        busyTitle = restoringLast ? GMText("Restoring…") : GMText("Applying changes…")
        log = []
        let collector = LineCollector()
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                let store = StatusBarStore.shared
                if restoringLast {
                    try store.restoreActiveOverride(log: { collector.add($0) })
                } else {
                    try store.apply(desired, log: { collector.add($0) })
                }
                return .success(())
            } catch {
                collector.add("❌ \(error.localizedDescription)")
                return .failure(error)
            }
        }.value
        busy = false
        log = collector.snapshot
        switch result {
        case .success:
            applied = desired
            saveConfig(desired)
            if restoringLast && usesArchive {
                offerRespring = false
                alertMessage = GMText("Original status bar restored. Restart your device without refreshing SpringBoard.")
                return
            }
            offerRespring = true
            if StatusBarStore.shared.usesArchive {
                alertMessage = GMText("Status bar overrides written. Refresh SpringBoard to apply. When restoring later, reboot immediately without respringing.")
            } else {
                alertMessage = GMText("Status bar overrides written. Refresh SpringBoard to apply.")
            }
        case .failure(let error):
            offerRespring = false
            alertMessage = GMText("Failed: ") + error.localizedDescription
        }
    }

    func restoreOriginal() async {
        guard !busy else { return }
        busy = true
        busyTitle = GMText("Restoring…")
        log = []
        let collector = LineCollector()
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do { try StatusBarStore.shared.restore(log: { collector.add($0) }); return .success(()) }
            catch { collector.add("❌ \(error.localizedDescription)"); return .failure(error) }
        }.value
        busy = false
        log = collector.snapshot
        switch result {
        case .success:
            config = StatusBarConfig()
            applied = config
            try? FileManager.default.removeItem(at: configURL)
            if StatusBarStore.shared.usesArchive {
                offerRespring = false
                alertMessage = GMText("Status bar archive removed. Reboot your device immediately without respringing — respringing causes SpringBoard to write the old override back from systemstatusd.")
            } else {
                offerRespring = true
                alertMessage = GMText("Status bar restored. Refresh SpringBoard to apply.")
            }
        case .failure(let error):
            offerRespring = false
            alertMessage = GMText("Failed: ") + error.localizedDescription
        }
    }

    func resetArchive() async {
        guard !busy else { return }
        busy = true
        busyTitle = GMText("Resetting…")
        log = []
        let collector = LineCollector()
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do { try StatusBarStore.shared.resetOverrides(log: { collector.add($0) }); return .success(()) }
            catch { collector.add("❌ \(error.localizedDescription)"); return .failure(error) }
        }.value
        busy = false
        log = collector.snapshot
        switch result {
        case .success:
            config = StatusBarConfig()
            applied = config
            if StatusBarStore.shared.usesArchive {
                offerRespring = false
                alertMessage = GMText("Status bar override deleted. Reboot your device without respringing to apply.")
            } else {
                offerRespring = true
                alertMessage = GMText("Status bar override deleted. Refresh SpringBoard to apply.")
            }
        case .failure(let error):
            offerRespring = false
            alertMessage = GMText("Failed: ") + error.localizedDescription
        }
    }

    func runDiagnostics() async {
        guard !busy else { return }
        busy = true
        busyTitle = GMText("Running diagnostics…")
        diagnostics = await Task.detached { StatusBarStore.shared.diagnostics() }.value
        busy = false
    }
}
