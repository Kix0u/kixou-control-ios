import Foundation

/// Prépare le pairage du SideStore intégré à partir de celui de Control Center.
///
/// SideStore (nightlies depuis le 20 septembre 2026, dont le fork embarqué)
/// garde un fichier par protocole dans son dossier Documents et ne charge rien
/// tant que son propre import n'a pas mis `isPairingReset` à false et choisi le
/// protocole dans `activePairingProtocol`. Le SideStore intégré a pour HOME
/// `<Documents de Control Center>/SideStore` (`LCBootstrap`) : ses fichiers
/// sont donc lisibles et écrivables par Control Center, sans tunnel ni AFC.
///
/// `sync()` y copie les records du fichier de pairage de Control Center
/// (fusionné, en cours, ou record lockdown en cache) et met à jour ses
/// préférences. Son onboarding puis son démarrage le détectent alors tout
/// seuls : l'utilisateur n'a pas à choisir de fichier.
enum BuiltInSideStorePairing {

    /// Identifiant du SideStore intégré, qui nomme aussi sa plist de
    /// préférences (`LCBootstrap` force ce domaine pour lui).
    static let bundleIdentifier = "com.SideStore.SideStore"

    /// Taille maximale d'un fichier de pairage : quelques Ko en pratique.
    private static let maxBytes = 1 << 20

    /// Racine (HOME) du SideStore intégré.
    static var sideStoreHomeURL: URL {
        LiveContainerStore.documentsURL.appendingPathComponent("SideStore", isDirectory: true)
    }

    /// Dossier Documents du SideStore intégré, où son `PairingFileManager` lit
    /// `PairingFile_Lockdown.plist` et `PairingFile_RemoteRP.plist`.
    static var sideStoreDocumentsURL: URL {
        sideStoreHomeURL.appendingPathComponent("Documents", isDirectory: true)
    }

    /// Plist de préférences du SideStore intégré (`isPairingReset`,
    /// `activePairingProtocol`).
    static var sideStorePreferencesURL: URL {
        sideStoreHomeURL.appendingPathComponent("Library/Preferences", isDirectory: true)
            .appendingPathComponent("\(bundleIdentifier).plist")
    }

    /// Fichiers de pairage de Control Center, du plus complet au plus simple :
    /// le fusionné (RPPairing + lockdown), le fichier en cours, le record
    /// lockdown mis en cache.
    private static var sourceCandidates: [URL] {
        var urls: [URL] = []
        if let merged = CompositePairingFile.existingPath() {
            urls.append(URL(fileURLWithPath: merged))
        }
        urls.append(PrivateStore.pairingFile)
        urls.append(PrivateStore.lockdownPairRecord)
        return urls
    }

    /// Pairage déjà en place pour le SideStore intégré.
    struct Summary: Equatable {
        /// Fichiers présents dans son dossier Documents.
        let files: [String]
        /// Protocole qu'il chargera (`lockdown` ou `rppairing`).
        let activeProtocol: String

        /// Libellé court pour les réglages (« Lockdown », « RPPairing »,
        /// « Lockdown + RPPairing »).
        var label: String {
            var parts: [String] = []
            if files.contains(SideStorePairingHandoff.lockdownFileName) { parts.append("Lockdown") }
            if files.contains(SideStorePairingHandoff.remoteFileName) { parts.append("RPPairing") }
            return parts.isEmpty ? activeProtocol : parts.joined(separator: " + ")
        }
    }

    /// Résume le pairage déjà en place pour le SideStore intégré, ou nil s'il
    /// n'en a aucun.
    static var installedSummary: Summary? {
        let fm = FileManager.default
        var files: [String] = []
        for name in [SideStorePairingHandoff.lockdownFileName, SideStorePairingHandoff.remoteFileName] {
            let path = sideStoreDocumentsURL.appendingPathComponent(name).path
            let size = ((try? fm.attributesOfItem(atPath: path)[.size]) as? Int) ?? 0
            if size > 0 { files.append(name) }
        }
        guard !files.isEmpty else { return nil }
        let hasLockdown = files.contains(SideStorePairingHandoff.lockdownFileName)
        let hasRemote = files.contains(SideStorePairingHandoff.remoteFileName)
        var active = Engine.lockdownWorksOverLoopback
            ? (hasLockdown ? "lockdown" : "rppairing")
            : (hasRemote ? "rppairing" : "lockdown")
        if let data = try? Data(contentsOf: sideStorePreferencesURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let prefs = plist as? [String: Any] {
            if let preferred = prefs["preferredPairingProtocol"] as? String, preferred == "lockdown" || preferred == "rppairing" {
                active = preferred
            } else if let persisted = prefs["activePairingProtocol"] as? String, persisted == "lockdown" || persisted == "rppairing" {
                active = persisted
            }
        }
        return Summary(files: files, activeProtocol: active)
    }

    /// Copie le pairage de Control Center dans le SideStore intégré et règle
    /// ses préférences comme le ferait son propre import. Ne touche à rien
    /// quand Control Center n'a aucun pairage utilisable ; n'écrit que ce qui
    /// change. Renvoie true quand le SideStore intégré a un pairage utilisable
    /// à la fin, fichiers et préférences compris : sans les préférences
    /// (`isPairingReset = false`), SideStore ignore ses fichiers.
    @MainActor
    @discardableResult
    static func sync() -> Bool {
        guard LiveContainerStore.hasBuiltInSideStore else { return false }
        guard let data = sourceData() else { return false }
        let udid = Engine.shared.deviceUDID
            ?? PairingFileKind.of(data: data).udid
            ?? CompositePairingFile.cachedLockdownUDID
        let records: SideStorePairingHandoff.Records
        do {
            records = try SideStorePairingHandoff.split(data, udid: udid)
        } catch {
            return false
        }
        guard let active = records.activeProtocol else { return false }
        if active == "lockdown" && !Engine.lockdownWorksOverLoopback {
            Engine.shared.log("⚠️ Pairing: Control Center's pairing file has no RPPairing record, the only kind the built-in SideStore can use over Loopback on iOS 26.4 and later. Regenerate it under Tools › Pairing.")
        }
        let fm = FileManager.default
        let folder = sideStoreDocumentsURL
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return false
        }
        var wrote = false
        for (name, record) in [(SideStorePairingHandoff.lockdownFileName, records.lockdown),
                               (SideStorePairingHandoff.remoteFileName, records.remote)] {
            guard let record else { continue }
            let url = folder.appendingPathComponent(name)
            if (try? Data(contentsOf: url)) == record { continue }
            do {
                try record.write(to: url, options: .atomic)
                wrote = true
            } catch {
                // Un fichier non écrit ne doit pas passer pour prêt : le test
                // ci-dessous le vérifie.
            }
        }
        let activeName = active == "lockdown"
            ? SideStorePairingHandoff.lockdownFileName
            : SideStorePairingHandoff.remoteFileName
        guard fm.fileExists(atPath: folder.appendingPathComponent(activeName).path) else { return false }
        guard updatePreferences(activeProtocol: active) else { return false }
        if wrote {
            Engine.shared.log("Pairing: handed Control Center's pairing file to the built-in SideStore (\(active)).")
        }
        return true
    }

    /// Premier fichier de pairage utilisable parmi les candidats de Control
    /// Center.
    private static func sourceData() -> Data? {
        let fm = FileManager.default
        for url in sourceCandidates {
            let size = ((try? fm.attributesOfItem(atPath: url.path)[.size]) as? Int) ?? 0
            guard size > 0, size <= maxBytes,
                  let data = try? Data(contentsOf: url) else { continue }
            let kind = PairingFileKind.of(data: data)
            guard kind.isUsable else { continue }
            // Un fichier RPPairing seul : ajoute le record lockdown en cache
            // pour ce même iPhone s'il existe, comme le fait le tunnel.
            if kind.hasRemotePairing, !kind.hasLockdown,
               let udid = kind.udid ?? CompositePairingFile.cachedLockdownUDID,
               let lockdown = CompositePairingFile.cachedLockdownRecord(forUDID: udid),
               let merged = try? CompositePairingFile.merge(lockdown: lockdown,
                                                             rpPairing: data, udid: udid) {
                return merged
            }
            return data
        }
        return nil
    }

    /// Écrit `isPairingReset = false` et `activePairingProtocol` dans les
    /// préférences du SideStore intégré, sans toucher aux autres clés (dont
    /// `preferredPairingProtocol`, choisi par l'utilisateur dans SideStore —
    /// sauf un « lockdown » devenu inutilisable sur iOS 26.4+ quand le
    /// RPPairing vient d'être copié).
    /// Applique aussi les réglages anisette qui évitent -80046 / HTTP 503 à la
    /// connexion Apple (voir `SideStoreAnisetteHandoff`), comme le fait
    /// Control Center en installant SideStore. N'écrit la plist que si une
    /// valeur change. Renvoie true quand les préférences sont à jour (déjà
    /// bonnes, ou écrites).
    @discardableResult
    private static func updatePreferences(activeProtocol: String) -> Bool {
        let fm = FileManager.default
        let url = sideStorePreferencesURL
        var prefs: [String: Any] = [:]
        if let data = try? Data(contentsOf: url),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let dict = plist as? [String: Any] {
            prefs = dict
        }
        // Depuis iOS 26.4, lockdown ne passe pas la boucle locale
        // (`Engine.lockdownWorksOverLoopback`) : un ancien choix « lockdown »
        // dans SideStore l'empêcherait de charger le fichier RPPairing copié.
        let staleLockdownPreference = activeProtocol == "rppairing"
            && !Engine.lockdownWorksOverLoopback
            && (prefs["preferredPairingProtocol"] as? String) == "lockdown"
        let pairingAlreadySet = !staleLockdownPreference
            && (prefs["isPairingReset"] as? Bool) == false
            && (prefs["activePairingProtocol"] as? String) == activeProtocol
        var updated = prefs
        SideStorePairingHandoff.applySettings(to: &updated, activeProtocol: activeProtocol)
        if staleLockdownPreference {
            updated["preferredPairingProtocol"] = "rppairing"
        }
        // Kixou Control: le SideStore intégré n'a jamais reçu cet handoff
        // (réservé à l'installation de SideStore autonome) ; sans lui, la
        // connexion Apple échoue (-80046 / 503) depuis les changements Apple
        // d'octobre-novembre 2026.
        let anisetteChanges = SideStoreAnisetteHandoff.applySettings(to: &updated)
        guard !pairingAlreadySet || !anisetteChanges.isEmpty else { return true }
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: updated, format: .xml, options: 0)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            Engine.shared.log("⚠️ Pairing: couldn't update the built-in SideStore's settings (\(error.localizedDescription)).")
            return false
        }
    }
}
