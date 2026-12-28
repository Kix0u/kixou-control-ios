// SPDX-License-Identifier: GPL-3.0-only
// Adapted from GestaltX GestaltManager.swift (Copyright (C) 2026 huamidev)
// for Kixou Tweaks iOS: local file import/export, no share inbox, French UI.
import Foundation
import SwiftUI
import Combine
import UIKit

@MainActor
final class GestaltTweaksStore: ObservableObject {
    @Published private(set) var snapshot: DocumentSnapshot?
    @Published private(set) var working: GestaltDocument?
    @Published private(set) var isBusy = false
    @Published private(set) var status = T("Lecture du MobileGestalt…")
    @Published private(set) var deviceAccessible = false
    @Published private(set) var backups: [BackupRecord] = []
    @Published private(set) var logs: [String] = []
    @Published var message: String?
    @Published var needsRespring = false
    @Published var choices: [String: PresetChoice] = [:]
    @Published var regionID = "keep"
    @Published var regionCodeID = "keep"
    @Published var modelID = "keep"
    @Published var changesName = false
    @Published var modelName = ""
    @Published var subtype = 0
    @Published private(set) var wapiChoice: WAPIChoice = .keep
    @Published private(set) var cacheOptionChoice: CacheOptionChoice = .keep

    private let files: GestaltFileStore
    private var logObserver: NSObjectProtocol?

    init() {
        let defaults = UserDefaults.standard
        let deviceID = defaults.string(forKey: "KixouTweaks.installationID") ?? UUID().uuidString
        defaults.set(deviceID, forKey: "KixouTweaks.installationID")
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KixouTweaks/Backups", isDirectory: true)
        files = GestaltFileStore(deviceURL: URL(fileURLWithPath: GestaltKeys.devicePath), backupDirectory: directory,
                                 deviceID: deviceID, acquire: {
            #if targetEnvironment(simulator)
            throw GestaltFailure("MobileGestalt access was denied. Check the OS version and App Group signing.")
            #else
            let target = (GestaltKeys.devicePath as NSString).deletingLastPathComponent
            let signedGroups = GXEntitlementsReader.usableAppGroups()
            guard !signedGroups.isEmpty else {
                throw GestaltFailure("The signed app has no usable App Group. Enable its App Group capability and sign it again.")
            }
            var rejection: Int64 = -1
            for signedGroup in signedGroups {
                var handle = worse_query(target, signedGroup, false, false)
                if handle == -4, let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: signedGroup) {
                    try? FileManager.default.createDirectory(at: root.appendingPathComponent("Library/Caches"),
                                                             withIntermediateDirectories: true)
                    handle = worse_query(target, signedGroup, false, false)
                }
                if handle >= 0 { return handle }
                rejection = handle
            }
            if rejection == -1 {
                throw GestaltFailure("The signed app has no usable App Group. Enable its App Group capability and sign it again.")
            }
            throw GestaltFailure("MobileGestalt access was denied. Check the OS version and App Group signing.")
            #endif
        }, release: { worse_query_release($0) }, eventSink: { text in
            NotificationCenter.default.post(name: Notification.Name("KixouTweaks.worse_query.log"), object: nil,
                                            userInfo: ["message": text])
        })
        logObserver = NotificationCenter.default.addObserver(forName: Notification.Name("KixouTweaks.worse_query.log"),
                                                              object: nil, queue: nil) { [weak self] notification in
            guard let text = notification.userInfo?["message"] as? String else { return }
            DispatchQueue.main.async { [weak self] in self?.log("[worse_query] " + text) }
        }
    }

    deinit { if let logObserver { NotificationCenter.default.removeObserver(logObserver) } }

    // MARK: - Preview

    var changeKeys: [String] {
        guard let before = snapshot?.document.extra, let after = preview?.extra else { return [] }
        return Set(before.keys).union(after.keys).filter { key in
            switch (before[key], after[key]) {
            case (nil, nil): return false
            case (nil, _), (_, nil): return true
            case (let a?, let b?): return !GestaltDocument.valuesEqual(a, b)
            }
        }.sorted()
    }

    var cacheDataChanges: [CachedBooleanChange] {
        guard let original = snapshot?.document, let edited = preview else { return [] }
        return DeviceCacheOptions.changes(from: original, to: edited)
    }

    var changeCount: Int { changeKeys.count + cacheDataChanges.count }
    var hasDocument: Bool { snapshot != nil }
    var sourceIsDevice: Bool { snapshot?.source == .device }
    var isLocalDocument: Bool { snapshot?.source == .local }

    var artworkEditingError: GestaltFailure? {
        guard let working, !working.canEditArtwork else { return nil }
        return GestaltFailure("The artwork field is not a dictionary. Edit it in MG Control before using these presets.")
    }

    var displayedName: String {
        working?.artwork["ArtworkDeviceProductDescription"] as? String
            ?? working?.extra["Z/dqyWS6OZTRy10UcmUAhw"] as? String
            ?? UIDevice.current.model
    }

    var preview: GestaltDocument? {
        guard var doc = working, let snapshot else { return nil }
        for capability in Capability.all {
            capability.apply(choices[capability.id] ?? .keep, to: &doc, restoringFrom: snapshot)
        }
        if subtype != 0, doc.setArtwork(NSNumber(value: subtype), for: "ArtworkDeviceSubType") {
            doc.set(NSNumber(value: true), for: "YlEtTtHlNesRBMal1CqRaA")
        }
        if changesName,
           doc.setArtwork(modelName.trimmingCharacters(in: .whitespacesAndNewlines), for: "ArtworkDeviceProductDescription") {
            doc.set(modelName.trimmingCharacters(in: .whitespacesAndNewlines), for: "Z/dqyWS6OZTRy10UcmUAhw")
            doc.set(modelName.trimmingCharacters(in: .whitespacesAndNewlines), for: "bbtR9jQx50Fv5Af/affNtA")
        }
        doc.applyRegion(salesRegion: RegionPreset.all.first { $0.id == regionID },
                        regionCode: RegionPreset.all.first { $0.id == regionCodeID })
        doc.applyModel(ModelPreset.all.first { $0.id == modelID })
        return doc
    }

    private func log(_ text: String) {
        let time = Date.now.formatted(date: .omitted, time: .standard)
        logs.append("[\(time)] \(text)")
        if logs.count > 1000 { logs.removeFirst(logs.count - 1000) }
    }

    private func failed(_ error: Error) {
        message = error.localizedDescription
        log(error.localizedDescription)
    }

    private func accept(_ loaded: DocumentSnapshot) {
        snapshot = loaded
        working = loaded.document
        choices = [:]
        regionID = "keep"
        regionCodeID = "keep"
        modelID = "keep"
        changesName = false
        subtype = 0
        cacheOptionChoice = .keep
        wapiChoice = .keep
        modelName = loaded.document.artwork["ArtworkDeviceProductDescription"] as? String ?? ""
    }

    func clearStaged() {
        if let snapshot { accept(snapshot) }
    }

    // MARK: - Cache options / WAPI

    func stageCacheOption(_ choice: CacheOptionChoice) {
        guard !isBusy, var document = working, let snapshot else { return }
        do {
            let flags: CachedOptionFlags
            switch choice {
            case .keep: flags = try DeviceCacheOptions.flags(in: snapshot.document)
            case .enable: flags = .enabled
            case .restoreOriginal: flags = try snapshot.originalCachedOptionFlags()
            }
            try document.setCacheOptions(flags)
            working = document
            cacheOptionChoice = choice
        } catch { failed(error) }
    }

    func stageWAPI(_ choice: WAPIChoice) {
        guard !isBusy, var document = working, let snapshot else { return }
        do {
            let value: Bool
            switch choice {
            case .keep: value = try DeviceCacheOptions.wapi(in: snapshot.document)
            case .disable: value = false
            case .restoreOriginal: value = try snapshot.originalWAPI()
            }
            try document.setWAPI(value)
            working = document
            wapiChoice = choice
        } catch { failed(error) }
    }

    var canRestoreCacheOption: Bool {
        guard !isBusy, let snapshot, let working,
              let original = try? snapshot.originalCachedOptionFlags(),
              let current = try? DeviceCacheOptions.flags(in: working) else { return false }
        return cacheOptionChoice != .keep || current != original
    }

    func restoreCacheOption() async {
        guard !isBusy, let before = snapshot, let pending = working else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            var restored = before.document
            try restored.setCacheOptions(before.originalCachedOptionFlags())
            let result: DocumentSnapshot
            if restored.matches(before.document) {
                result = before
            } else {
                logChanges(from: before.document, to: restored, prefix: "[restore-option] ")
                result = try await files.commit(restored, expected: before)
                needsRespring = result.source == .device
                message = result.source == .device
                    ? T("Écriture vérifiée. Certaines fonctions demandent un redémarrage de l'appareil.")
                    : T("Modifications locales enregistrées. Exportez le plist pour garder une copie.")
            }
            snapshot = result
            working = before.rebasingPendingEdits(pending, onto: result.document, excluding: [], preservingCacheData: false)
            if let value = try? DeviceCacheOptions.wapi(in: pending),
               (try? DeviceCacheOptions.wapi(in: before.document)) != value {
                try working?.setWAPI(value)
            }
            cacheOptionChoice = .keep
            log(T("[restore-option] Valeurs d'origine restaurées."))
            await reloadBackups()
        } catch {
            failed(error)
            await reloadBackups()
        }
    }

    // MARK: - Capabilities

    func canRestore(_ capability: Capability) -> Bool {
        guard !isBusy, let snapshot, let working else { return false }
        if (choices[capability.id] ?? .keep) != .keep { return true }
        if capability.id == "dynamicIsland" && subtype != 0 { return true }
        if capability.id == "dynamicIsland" {
            var restored = working
            capability.restoreDynamicIslandLayout(in: &restored, from: snapshot)
            if !restored.matches(working) { return true }
        }
        if capability.id == ModelPreset.restoration.id && modelID != "keep" { return true }
        return capability.keys.contains { key in
            switch (snapshot.originalValue(for: key), working.extra[key]) {
            case (nil, nil): false
            case (let a?, let b?): !GestaltDocument.valuesEqual(a, b)
            default: true
            }
        }
    }

    func restoreCapability(_ capability: Capability) async {
        guard !isBusy, let before = snapshot, let pending = working else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            var restored = before.document
            let removesAdded = choices[capability.id] == .removeAdded
            let absentKeys = removesAdded ? Set(capability.keys) : Set<String>()
            capability.apply(removesAdded ? .removeAdded : .disable, to: &restored, restoringFrom: before)
            let result: DocumentSnapshot
            if restored.matches(before.document) && absentKeys.isEmpty {
                result = before
            } else {
                for line in diffLines(before.document.extra, restored.extra) { log("[restore-field] " + line) }
                result = try await files.commit(restored, expected: before, originallyAbsentKeys: absentKeys)
                needsRespring = result.source == .device
                message = result.source == .device
                    ? T("Valeurs d'origine restaurées. Un redémarrage peut être nécessaire.")
                    : T("Modifications locales enregistrées.")
            }
            snapshot = result
            var rebased = before.rebasingPendingEdits(pending, onto: result.document, excluding: Set(capability.keys))
            capability.restoreDynamicIslandLayout(in: &rebased, from: before)
            working = rebased
            choices[capability.id] = .keep
            if capability.id == "dynamicIsland" { subtype = 0 }
            if capability.id == ModelPreset.restoration.id { modelID = "keep" }
            log(T("[restore-field] %@ : valeurs d'origine restaurées.", String(describing: capability.title)))
            await reloadBackups()
        } catch {
            failed(error)
            await reloadBackups()
        }
    }

    func clearLog() { logs = [] }

    // MARK: - Logging helpers

    private func describe(_ value: Any?) -> String {
        guard let value else { return "∅" }
        if let data = value as? Data { return T("%@ octets", String(describing: data.count)) }
        let text = PlistValueKind.detect(value).text(for: value)
        return text.count > 80 ? String(text.prefix(80)) + "…" : text
    }

    private func diffLines(_ before: [String: Any], _ after: [String: Any], prefix: String = "") -> [String] {
        enum Difference { case line(String), nested([String]) }
        var changes: [(key: String, value: Difference)] = []
        func path(_ key: String) -> String { prefix.isEmpty ? key : prefix + "." + key }
        var matched = 0
        for (key, oldValue) in before {
            guard let newValue = after[key] else {
                changes.append((key, .line(T("- %@  (avant : %@)", String(describing: path(key)), String(describing: describe(oldValue))))))
                continue
            }
            matched += 1
            if let oldDict = oldValue as? [String: Any], let newDict = newValue as? [String: Any] {
                let nested = diffLines(oldDict, newDict, prefix: path(key))
                if !nested.isEmpty { changes.append((key, .nested(nested))) }
            } else if !GestaltDocument.valuesEqual(oldValue, newValue) {
                changes.append((key, .line("~ \(path(key)) : \(describe(oldValue)) → \(describe(newValue))")))
            }
        }
        if matched < after.count {
            for (key, value) in after where before[key] == nil {
                changes.append((key, .line("+ \(path(key)) = \(describe(value))")))
            }
        }
        changes.sort { $0.key < $1.key }
        var lines: [String] = []
        for (_, difference) in changes {
            switch difference {
            case .line(let line): lines.append(line)
            case .nested(let nested): lines.append(contentsOf: nested)
            }
        }
        return lines
    }

    private func summarize(_ document: GestaltDocument) -> [String] {
        var lines = [T("CacheExtra : %@ clés", String(describing: document.extra.count))]
        if let cacheData = document.root["CacheData"] as? Data { lines.append(T("CacheData : %@ octets", String(describing: cacheData.count))) }
        do {
            let layout = try MobileGestaltCacheLayout.resolve(in: document)
            lines.append(T("Disposition du cache : %@, %@ emplacements", String(describing: layout.uuid), String(describing: layout.slotCount)))
            lines.append(String(format: T("green-tea : index %d, décalage 0x%X ; not-green-tea : index %d, décalage 0x%X"),
                                layout.greenTeaIndex, layout.greenTeaOffset, layout.notGreenTeaIndex, layout.notGreenTeaOffset))
        } catch { lines.append(T("Décalages du cache : ") + error.localizedDescription) }
        if let model = document.artwork["ArtworkDeviceProductDescription"] as? String { lines.append(T("nom du modèle : %@", String(describing: model))) }
        if let subtype = document.artwork["ArtworkDeviceSubType"] { lines.append("subtype : \(describe(subtype))") }
        if let region = document.extra[GestaltKeys.regionCode] as? String { lines.append(T("code région : %@", String(describing: region))) }
        for key in [GestaltKeys.regionInfo, GestaltKeys.legacyRegionInfo] {
            if let info = document.extra[key] as? String { lines.append(T("info région : %@", String(describing: info))) }
        }
        if let product = document.extra[GestaltKeys.productType] as? String { lines.append(T("type de produit : %@", String(describing: product))) }
        return lines
    }

    private func logChanges(from original: GestaltDocument, to edited: GestaltDocument, prefix: String) {
        for line in diffLines(original.root, edited.root) { log(prefix + line) }
        for change in DeviceCacheOptions.changes(from: original, to: edited) {
            log(prefix + "CacheData.\(change.name) @\(String(format: "0x%X", change.offset)) : \(change.before) → \(change.after)")
        }
    }

    // MARK: - Device / files

    func connect(showErrorAlert: Bool = true) async {
        guard !isBusy else { return }
        isBusy = true
        status = T("Lecture du MobileGestalt…")
        log(T("[lecture] accès à MobileGestalt"))
        defer { isBusy = false }
        do {
            let result = try await files.loadDevice()
            accept(result)
            deviceAccessible = true
            status = T("MobileGestalt lu")
            log(T("[lecture] plist : %@ octets", String(describing: result.data.count)))
            for line in summarize(result.document) { log(T("[lecture] ") + line) }
            log(T("MobileGestalt de l'appareil lu."))
        } catch {
            deviceAccessible = false
            status = T("Accès refusé")
            if showErrorAlert { failed(error) } else { log(error.localizedDescription) }
        }
        await reloadBackups()
    }

    func openLocal(_ url: URL) async {
        guard !isBusy else { return }
        guard changeCount == 0 else {
            message = KITMessage.localized("Save or discard your current changes before opening another plist.")
            return
        }
        isBusy = true
        defer { isBusy = false }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            guard (values.fileSize ?? 0) <= 16 * 1024 * 1024 else {
                throw KITFailure(T("Choisissez un plist de moins de 16 Mo."))
            }
            let data = try Data(contentsOf: url)
            let result = try await files.loadLocal(data: data, name: url.lastPathComponent)
            accept(result)
            status = T("Fichier local ouvert")
            needsRespring = false
            log(T("[open] %@ : %@ octets", String(describing: url.lastPathComponent), String(describing: result.data.count)))
            for line in summarize(result.document) { log("[open] " + line) }
            message = T("Fichier local ouvert : %@. Les modifications restent locales jusqu'à l'export ou l'écriture sur l'appareil.", String(describing: url.lastPathComponent))
        } catch { failed(error) }
    }

    var canRestoreLocalToDevice: Bool {
        snapshot?.source == .local && changeCount == 0 && !isBusy && deviceAccessible
    }

    /// Writes the locally opened plist (same device, same cache layout) to the device.
    func restoreLocalToDevice() async {
        guard canRestoreLocalToDevice, let imported = snapshot else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let live = try await files.loadDevice()
            let restored = try await files.restoreLocalDocument(imported, expected: live)
            let changed = !restored.document.matches(live.document)
            accept(restored)
            needsRespring = needsRespring || changed
            status = T("Écriture vérifiée sur l'appareil")
            message = changed
                ? T("Plist écrit et vérifié sur l'appareil. Un redémarrage peut être nécessaire.")
                : KITMessage.localized("This backup already matches the device. No changes were made.")
            log(T("[restore] plist local écrit sur l'appareil"))
            await reloadBackups()
        } catch {
            failed(error)
            await reloadBackups()
        }
    }

    // MARK: - Field editing

    func stage(_ draft: FieldDraft) throws {
        let preservesKey = draft.originalKey == draft.key && working?.extra[draft.key] != nil
        let key = preservesKey ? draft.key : draft.key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard preservesKey || !key.isEmpty else { throw GestaltFailure("Enter a field key.") }
        guard var doc = working else { throw GestaltFailure("Load a document first.") }
        if draft.originalKey != key && doc.extra[key] != nil {
            throw GestaltFailure("That key already exists. Edit the existing field instead.")
        }
        let value = try draft.parsedValue()
        if let originalKey = draft.originalKey, originalKey != key { doc.set(nil, for: originalKey) }
        doc.set(value, for: key)
        working = doc
        let changedKeys = Set([key, draft.originalKey].compactMap { $0 })
        for capability in Capability.all where !changedKeys.isDisjoint(with: capability.keys) {
            choices[capability.id] = .keep
        }
        if !changedKeys.isDisjoint(with: [GestaltKeys.regionCode, GestaltKeys.regionInfo, GestaltKeys.legacyRegionInfo]) {
            regionID = "keep"; regionCodeID = "keep"
        }
        resetLayoutPresets(overriddenBy: changedKeys)
        if changedKeys.contains(GestaltKeys.modelNumber) { modelID = "keep" }
        if !changedKeys.isDisjoint(with: [GestaltKeys.artwork, "Z/dqyWS6OZTRy10UcmUAhw", "bbtR9jQx50Fv5Af/affNtA"]) {
            changesName = false
        }
    }

    func removeField(_ key: String) {
        working?.set(nil, for: key)
        for capability in Capability.all where capability.keys.contains(key) { choices[capability.id] = .keep }
        if [GestaltKeys.regionCode, GestaltKeys.regionInfo, GestaltKeys.legacyRegionInfo].contains(key) {
            regionID = "keep"; regionCodeID = "keep"
        }
        resetLayoutPresets(overriddenBy: [key])
        if key == GestaltKeys.modelNumber { modelID = "keep" }
        if [GestaltKeys.artwork, "Z/dqyWS6OZTRy10UcmUAhw", "bbtR9jQx50Fv5Af/affNtA"].contains(key) { changesName = false }
    }

    private func resetLayoutPresets(overriddenBy keys: Set<String>) {
        if !keys.isDisjoint(with: [GestaltKeys.artwork, "YlEtTtHlNesRBMal1CqRaA"]) { subtype = 0 }
        if keys.contains(GestaltKeys.artwork),
           [.disable, .removeAdded].contains(choices["dynamicIsland"] ?? .keep) {
            choices["dynamicIsland"] = .keep
        }
    }

    // MARK: - Apply

    func apply() async {
        guard !isBusy, let snapshot, let edited = preview else { return }
        if (changesName || subtype != 0), let error = artworkEditingError { failed(error); return }
        guard changeCount > 0 else { return }
        if changesName && modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            failed(GestaltFailure("Enter a model name before applying."))
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            log(T("[apply] source=%@ champs=%@", String(describing: snapshot.source.rawValue), String(describing: changeCount)))
            logChanges(from: snapshot.document, to: edited, prefix: "[diff] ")
            let absentKeys = Set(Capability.all.filter { choices[$0.id] == .removeAdded }.flatMap(\.keys))
            let result = try await files.commit(edited, expected: snapshot, originallyAbsentKeys: absentKeys)
            accept(result)
            needsRespring = result.source == .device
            status = result.source == .device ? T("Écriture vérifiée sur l'appareil") : T("Modifications locales enregistrées")
            message = result.source == .device
                ? T("Écriture vérifiée. Certaines fonctions demandent un redémarrage de l'appareil.")
                : T("Modifications locales enregistrées. Exportez le plist pour garder une copie.")
            log(status)
            await reloadBackups()
        } catch {
            failed(error)
            await reloadBackups()
        }
    }

    // MARK: - Backups

    func backup() async {
        guard !isBusy, let snapshot else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await files.backup(snapshot)
            log(T("Sauvegarde enregistrée"))
            message = T("Sauvegarde enregistrée.")
            await reloadBackups()
        } catch { failed(error) }
    }

    func reloadBackups() async {
        do { backups = try await files.backups() } catch { failed(error) }
    }

    func restoreHardwareIdentity(from record: BackupRecord? = nil) async {
        guard !isBusy, let before = snapshot else { return }
        guard changeCount == 0 else {
            failed(GestaltFailure("Save or discard your current changes before opening another plist."))
            return
        }
        guard before.source == .device else {
            message = T("La restauration matérielle demande le MobileGestalt de l'appareil.")
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let physical = GXCopyPhysicalHardwareIdentity()
            guard let product = physical["hw.machine"], let board = physical["hw.model"] else {
                throw KITFailure(T("L'identité matérielle de cet appareil n'a pas pu être vérifiée."))
            }
            let live = try await files.loadDevice()
            let result: DocumentSnapshot
            if let record {
                result = try await files.restoreHardwareIdentity(from: record, expected: live,
                                                                 physicalProduct: product, physicalBoard: board)
            } else {
                result = try await files.restoreHardwareIdentityFromOriginal(before.document, expected: live,
                                                                             physicalProduct: product, physicalBoard: board)
            }
            logChanges(from: live.document, to: result.document, prefix: "[restore-hardware] ")
            let changed = !result.document.matches(live.document)
            accept(result)
            needsRespring = needsRespring || changed
            message = (changed
                ? T("Identité matérielle d'origine restaurée et vérifiée.")
                : KITMessage.localized("This backup already matches the device. No changes were made."))
                + T(" Un redémarrage peut être nécessaire.")
            await reloadBackups()
        } catch {
            failed(error)
            await reloadBackups()
        }
    }

    /// Restores the hardware identity fields from the locally opened plist.
    func restoreHardwareIdentityFromLocal() async {
        guard !isBusy, let imported = snapshot, imported.source == .local else { return }
        guard changeCount == 0 else {
            failed(GestaltFailure("Save or discard your current changes before opening another plist."))
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let physical = GXCopyPhysicalHardwareIdentity()
            guard let product = physical["hw.machine"], let board = physical["hw.model"] else {
                throw KITFailure(T("L'identité matérielle de cet appareil n'a pas pu être vérifiée."))
            }
            let live = try await files.loadDevice()
            let result = try await files.restoreHardwareIdentityFromOriginal(imported.document, expected: live,
                                                                             physicalProduct: product, physicalBoard: board)
            logChanges(from: live.document, to: result.document, prefix: "[restore-hardware] ")
            let changed = !result.document.matches(live.document)
            accept(result)
            needsRespring = needsRespring || changed
            message = (changed
                ? T("Identité matérielle d'origine restaurée et vérifiée.")
                : KITMessage.localized("This backup already matches the device. No changes were made."))
                + T(" Un redémarrage peut être nécessaire.")
            await reloadBackups()
        } catch {
            failed(error)
            await reloadBackups()
        }
    }

    func restore(_ record: BackupRecord) async {
        guard !isBusy, let snapshot else { return }
        guard changeCount == 0 else {
            message = KITMessage.localized("Save or discard your current changes before opening another plist.")
            return
        }
        if snapshot.source == .device && record.source != .device {
            message = T("Cette sauvegarde n'appartient pas à cet appareil. Ouvrez-la comme fichier local.")
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let data = try await files.backupData(record)
            let restored = try GestaltDocument(data: data)
            log(T("[restore] %@ · %@ octets · raison=%@", String(describing: record.filename), String(describing: record.byteCount), String(describing: record.reason)))
            logChanges(from: snapshot.document, to: restored, prefix: "[restore-diff] ")
            let result = try await files.commit(restored, expected: snapshot, restoring: record)
            let changed = !result.document.matches(snapshot.document)
            accept(result)
            needsRespring = result.source == .device && (needsRespring || changed)
            message = result.source == .device
                ? (changed
                    ? T("Sauvegarde restaurée et vérifiée. Un redémarrage peut être nécessaire.")
                    : KITMessage.localized("This backup already matches the device. No changes were made."))
                : T("Sauvegarde ouverte comme document local.")
            log(message ?? "")
            await reloadBackups()
        } catch {
            failed(error)
            await reloadBackups()
        }
    }

    func openBackup(_ record: BackupRecord) async {
        guard !isBusy else { return }
        guard changeCount == 0 else {
            message = KITMessage.localized("Save or discard your current changes before opening another plist.")
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let data = try await files.backupData(record)
            accept(try await files.loadLocal(data: data, name: record.filename))
            status = T("Fichier local ouvert")
        } catch { failed(error) }
    }

    func deleteBackup(_ record: BackupRecord) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await files.deleteBackup(record)
            await reloadBackups()
        } catch { failed(error) }
    }

    func exportBackup(_ record: BackupRecord) async -> KITExport? {
        do {
            let data = try await files.backupData(record)
            return try KITTemp.write(data, name: record.filename)
        } catch {
            failed(error)
            return nil
        }
    }

    func exportDocument() -> KITExport? {
        guard let doc = preview else { return nil }
        do {
            let data = try doc.encoded()
            return try KITTemp.write(data, name: "MobileGestalt-Kixou.plist")
        } catch {
            failed(error)
            return nil
        }
    }
}
