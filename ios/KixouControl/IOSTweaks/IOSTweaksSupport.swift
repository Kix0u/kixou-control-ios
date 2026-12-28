import Foundation
import SwiftUI
import UIKit
import ZIPFoundation

// MARK: - Messages (français)

/// Traduit les messages du moteur MobileGestalt (issus de GestaltX, GPL-3.0)
/// et fournit les erreurs communes du module Tweaks iOS.
enum KITMessage {
    private static var french: [String: String] { [
        "Choose a MobileGestalt plist with a CacheExtra dictionary.": T("Choisissez un plist MobileGestalt contenant un dictionnaire CacheExtra."),
        "Enter a valid whole number.": T("Saisissez un nombre entier valide."),
        "Enter a finite decimal number.": T("Saisissez un nombre décimal fini."),
        "Use true or false for a Boolean value.": T("Utilisez true ou false pour une valeur booléenne."),
        "Enter an ISO 8601 date, such as 2026-11-09T12:00:00Z.": T("Saisissez une date ISO 8601, par exemple 2026-11-09T12:00:00Z."),
        "Enter valid Base64 data.": T("Saisissez des données Base64 valides."),
        "Enter an XML plist array or dictionary fragment.": T("Saisissez un fragment de plist XML (tableau ou dictionnaire)."),
        "The edited document is not a valid property list.": T("Le document modifié n'est pas une liste de propriétés valide."),
        "Device identity fields cannot be changed in the system plist. Open a local file to edit these fields.": T("Les champs d'identité de l'appareil ne peuvent pas être modifiés dans le plist système. Ouvrez un fichier local pour les modifier."),
        "The selected added fields must be removed before applying.": T("Les champs ajoutés sélectionnés doivent être retirés avant d'appliquer."),
        "This backup does not belong to this device. Open it as a local file instead.": T("Cette sauvegarde n'appartient pas à cet appareil. Ouvrez-la comme fichier local."),
        "The write did not match the readback.": T("L'écriture ne correspond pas à la relecture."),
        "The write failed. The previous file was restored and verified.": T("L'écriture a échoué. Le fichier précédent a été restauré et vérifié."),
        "The original file could not be restored.": T("Le fichier d'origine n'a pas pu être restauré."),
        "Write verification and recovery failed. Keep the backup and recover the device file before trying again.": T("La vérification et la récupération ont échoué. Gardez la sauvegarde et récupérez le fichier de l'appareil avant de réessayer."),
        "MobileGestalt changed since it was loaded. Refresh before applying your edits.": T("MobileGestalt a changé depuis sa lecture. Relisez-le avant d'appliquer vos modifications."),
        "The backup could not be verified. No system write was started.": T("La sauvegarde n'a pas pu être vérifiée. Aucune écriture système n'a été lancée."),
        "The backup could not be verified.": T("La sauvegarde n'a pas pu être vérifiée."),
        "This plist uses a different system cache layout and cannot be restored.": T("Ce plist utilise une autre disposition du cache système et ne peut pas être restauré."),
        "This plist's device proof could not be verified on this device.": T("Ce plist n'appartient pas à cet appareil."),
        "This plist belongs to another device and cannot be imported.": T("Ce plist appartient à un autre appareil et ne peut pas être importé."),
        "A verified original hardware backup matching this device and cache is required.": T("Une sauvegarde matérielle d'origine vérifiée, correspondant à cet appareil et à ce cache, est requise."),
        "The signed app has no usable App Group. Enable its App Group capability and sign it again.": T("L'app signée n'a aucun groupe d'apps utilisable. Activez la capacité App Group et signez-la à nouveau."),
        "MobileGestalt access was denied. Check the OS version and App Group signing.": T("Accès à MobileGestalt refusé. Vérifiez la version d'iOS et la signature de l'App Group."),
        "Unable to resolve this device's MobileGestalt cache layout.": T("Impossible de résoudre la disposition du cache MobileGestalt de cet appareil."),
        "The cache layout or values do not match this preset.": T("La disposition du cache ou les valeurs ne correspondent pas à ce préréglage."),
        "This preset changes unrelated cache bytes.": T("Ce préréglage modifie des octets du cache sans rapport."),
        "The original value belongs to a different cache layout. A matching backup is needed to restore it.": T("La valeur d'origine appartient à une autre disposition de cache. Une sauvegarde correspondante est requise pour la restaurer."),
        "Original values could not be read. No system changes were made.": T("Les valeurs d'origine n'ont pas pu être lues. Aucune modification système n'a été faite."),
        "The original-value record belongs to a different device.": T("Le registre des valeurs d'origine appartient à un autre appareil."),
        "Original values could not be saved and verified. No system write was started.": T("Les valeurs d'origine n'ont pas pu être enregistrées et vérifiées. Aucune écriture système n'a été lancée."),
        "Read the device MobileGestalt before restoring a plist.": T("Lisez le MobileGestalt de l'appareil avant de restaurer un plist."),
        "The artwork field is not a dictionary. Edit it in MG Control before using these presets.": T("Le champ Artwork n'est pas un dictionnaire. Modifiez-le dans MG Control avant d'utiliser ces préréglages."),
        "Enter a field key.": T("Saisissez une clé de champ."),
        "That key already exists. Edit the existing field instead.": T("Cette clé existe déjà. Modifiez le champ existant."),
        "Load a document first.": T("Charge d'abord un document."),
        "Enter a model name before applying.": T("Saisissez un nom de modèle avant d'appliquer."),
        "Save or discard your current changes before opening another plist.": T("Enregistrez ou annulez vos modifications en cours avant d'ouvrir un autre plist."),
        "This backup already matches the device. No changes were made.": T("Cette sauvegarde correspond déjà à l'appareil. Aucune modification n'a été faite."),
        "The system settings file is not a valid dictionary.": T("Le fichier de réglages système n'est pas un dictionnaire valide.")
    ] }

    static func localized(_ key: String) -> String {
        french[key] ?? key
    }
}

struct KITFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// MARK: - Runtime

/// Constantes d'appareil et fenêtres de support de worse_query.
enum KITRuntime {
    static let version = ProcessInfo.processInfo.operatingSystemVersion

    static let build: String = {
        var size = 0
        sysctlbyname("kern.osversion", nil, &size, nil, 0)
        guard size > 0 else { return "?" }
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname("kern.osversion", &buffer, &size, nil, 0)
        let value = String(cString: buffer)
        return value.isEmpty ? "?" : value
    }()

    static let machine: String = {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: system.machine) { raw in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
    }()

    static var versionLabel: String {
        "iOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion) (\(build))"
    }

    /// MobileGestalt et le cache système demandent iOS 27.x (worse_query).
    /// Sur iOS 26, worse_query fonctionne pour config, Dialer, wallpapers et
    /// fichiers : ces modules se gardent avec `isSupported()`, pas avec ceci.
    static func wqSupported() -> Bool {
        switch version.majorVersion {
        case 27:
            if version.minorVersion > 2 { return build == "24C5037i" }
            return true
        default:
            return false
        }
    }

    /// Fenêtre globale d'Erosion : 26.0–26.7.3, 27.0–27.2.x, 27.3 bêta 1.
    static func isSupported() -> Bool {
        switch version.majorVersion {
        case 26:
            if version.minorVersion == 7 && version.patchVersion > 3 { return false }
            if version.minorVersion > 7 { return false }
            return true
        case 27:
            if version.minorVersion > 2 { return build == "24C5037i" }
            return true
        default:
            return false
        }
    }

    static var supportHint: String {
        if isSupported() && wqSupported() {
            return T("MobileGestalt, wallpapers, Dialer, config et fichiers disponibles.")
        }
        if isSupported() {
            return T("iOS 26 : wallpapers, Dialer, config et fichiers via worse_query. MobileGestalt demande iOS 27.")
        }
        return T("worse_query est corrigé sur cette version d'iOS (27.3 bêta 2 ou plus récent, ou avant iOS 26). Les modifications système ne fonctionneront pas.")
    }
}

// MARK: - Journal

/// Journal partagé du module (exploit, écritures, erreurs) affiché dans l'écran Journal.
final class TweakLogStore: ObservableObject {
    static let shared = TweakLogStore()
    @Published private(set) var lines: [String] = []

    private let quietLock = NSLock()
    private var quietDepth = 0
    private var quietHidden = 0

    private init() {
        NotificationCenter.default.addObserver(forName: Notification.Name("KixouTweaks.worse_query.log"),
                                               object: nil, queue: .main) { [weak self] note in
            guard let message = note.userInfo?["message"] as? String else { return }
            self?.relayWQ(message)
        }
    }

    /// Relaie une ligne interne de worse_query, sauf pendant une phase calme
    /// où elle est seulement comptée (résumé en une ligne à la fin).
    private func relayWQ(_ message: String) {
        quietLock.lock()
        let quiet = quietDepth > 0
        if quiet { quietHidden += 1 }
        quietLock.unlock()
        if quiet { return }
        log("[wq] " + message)
    }

    /// Début d'une phase où les lignes `[wq]` détaillées sont regroupées.
    func beginQuietWQ() {
        quietLock.lock()
        quietDepth += 1
        quietLock.unlock()
    }

    /// Fin de la phase calme : ajoute une seule ligne de résumé.
    func endQuietWQ(_ context: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.quietLock.lock()
            self.quietDepth = max(0, self.quietDepth - 1)
            let hidden = self.quietDepth == 0 ? self.quietHidden : 0
            if self.quietDepth == 0 { self.quietHidden = 0 }
            self.quietLock.unlock()
            if hidden > 0 {
                self.log(T("[wq] %@ ligne(s) worse_query masquée(s) pendant %@", String(describing: hidden), String(describing: context)))
            }
        }
    }

    func log(_ text: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let line = "[\(formatter.string(from: Date()))] \(text)"
        if Thread.isMainThread {
            append(line)
        } else {
            DispatchQueue.main.async { [weak self] in self?.append(line) }
        }
    }

    private func append(_ line: String) {
        lines.append(line)
        if lines.count > 3000 { lines.removeFirst(lines.count - 3000) }
    }

    func clear() { lines = [] }
}

// MARK: - Accès sandbox (worse_query)

/// Obtient et conserve les extensions de sandbox worse_query par chemin.
final class KITAccess {
    static let shared = KITAccess()

    private let lock = NSLock()
    private var handles: [String: Int64] = [:]
    private var cachedGroups: [String]?

    private init() {}

    func usableGroups() -> [String] {
        lock.lock()
        if let cached = cachedGroups {
            lock.unlock()
            return cached
        }
        lock.unlock()
        let signed = GXEntitlementsReader.usableAppGroups()
        let groups = signed.isEmpty ? ["group.com.kixou.control"] : signed
        lock.lock()
        cachedGroups = groups
        lock.unlock()
        return groups
    }

    static func reason(_ code: Int64) -> String {
        switch code {
        case -1: return T("groupe d'apps inaccessible")
        case -2: return T("fonctions privées introuvables")
        case -3: return T("création de requête impossible")
        case -4: return T("lien vers Caches impossible à mettre en place")
        case -5: return T("requête refusée par containermanagerd")
        case -6: return T("extension refusée par le noyau")
        case -255: return T("chemin introuvable")
        default: return "code \(code)"
        }
    }

    /// Appelle worse_query en essayant chaque App Group signé.
    func acquire(_ path: String) -> Int64 {
        var rejection: Int64 = -1
        for group in usableGroups() {
            var handle = worse_query(path, group, false, false)
            if handle == -4, let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
                try? FileManager.default.createDirectory(at: root.appendingPathComponent("Library/Caches"),
                                                         withIntermediateDirectories: true)
                handle = worse_query(path, group, false, false)
            }
            if handle >= 0 { return handle }
            rejection = handle
        }
        TweakLogStore.shared.log(T("[wq] accès refusé : %@ (%@)", String(describing: path), String(describing: Self.reason(rejection))))
        return rejection
    }

    /// Accorde (et garde) l'accès en lecture/écriture à un dossier ou fichier.
    @discardableResult
    func grant(_ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        let fm = FileManager.default
        if fm.fileExists(atPath: path) {
            if fm.isWritableFile(atPath: path) && fm.isReadableFile(atPath: path) { return true }
        }
        lock.lock()
        if let existing = handles[path], existing >= 0 {
            lock.unlock()
            return true
        }
        lock.unlock()
        let handle = acquire(path)
        guard handle >= 0 else { return false }
        lock.lock()
        handles[path] = handle
        lock.unlock()
        TweakLogStore.shared.log(T("[wq] accès accordé : %@", String(describing: path)))
        return true
    }

    /// Accorde l'accès au chemin ou, s'il n'existe pas encore, au plus proche
    /// dossier parent existant.
    @discardableResult
    func grantChain(_ path: String) -> Bool {
        var current = path
        while current.count > 1 {
            if grant(current) { return true }
            let parent = (current as NSString).deletingLastPathComponent
            if parent == current { break }
            current = parent
        }
        return false
    }
}

// MARK: - Archive ZIP

enum KITZip {
    /// Extrait une archive ZIP dans un dossier neuf, en refusant les chemins
    /// absolus, les remontées « .. » et les liens symboliques.
    static func extract(_ source: URL, to destination: URL) throws {
        guard let archive = Archive(url: source, accessMode: .read) else {
            throw KITFailure(T("Archive illisible ou corrompue."))
        }
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        var count = 0
        for entry in archive {
            count += 1
            guard count <= 4000 else { throw KITFailure(T("Archive trop volumineuse (plus de 4000 fichiers).")) }
            let relative = entry.path
            // Validation lexicale du chemin relatif : pas de chemin absolu,
            // pas de remontée « .. », pas de lien symbolique.
            let parts = relative.split(separator: "/", omittingEmptySubsequences: true)
            guard !relative.hasPrefix("/"), !parts.contains(".."), entry.type != .symlink else {
                throw KITFailure(T("Archive refusée : chemins dangereux ou liens symboliques."))
            }
            // Ignore les métadonnées macOS (resource forks, .DS_Store).
            if let first = parts.first, first == "__MACOSX" || first == ".DS_Store" { continue }
            if let last = parts.last, last.hasPrefix("._") { continue }
            guard entry.uncompressedSize <= 256 * 1024 * 1024 else {
                throw KITFailure(T("Fichier trop volumineux dans l'archive."))
            }
            // Le chemin est relatif et sans « .. » : la cible reste dans le
            // dossier d'extraction (la comparaison de chemins normalisés
            // pouvait échouer sur iOS selon le préfixe /private/var).
            let target = destination.appendingPathComponent(relative)
            if entry.type == .directory {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) { try? fm.removeItem(at: target) }
            _ = fm.createFile(atPath: target.path, contents: nil)
            let handle = try FileHandle(forWritingTo: target)
            do {
                let crc = try archive.extract(entry, bufferSize: 64 * 1024) { data in
                    try handle.write(contentsOf: data)
                }
                try handle.close()
                guard crc == entry.checksum else { throw KITFailure(T("Archive corrompue : somme de contrôle invalide.")) }
            } catch {
                try? handle.close()
                throw error
            }
        }
    }
}

// MARK: - Export temporaire

/// Fichier temporaire prêt à être partagé par la feuille de partage iOS.
struct KITExport: Identifiable {
    let id = UUID()
    let url: URL
}

enum KITTemp {
    static func write(_ data: Data, name: String) throws -> KITExport {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KixouTweaksExport", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return KITExport(url: url)
    }
}

// MARK: - Conteneurs PosterBoard / Téléphone

/// Retrouve les conteneurs de données de PosterBoard et du Téléphone, soit par
/// lecture directe des attributs étendus, soit par énumération pathleak des
/// inodes (réglage « intensité »).
@MainActor
final class ContainerLocator: ObservableObject {
    nonisolated static let appContainers = "/var/mobile/Containers/Data/Application"
    nonisolated static let containersRoot = "/var/mobile/Containers"
    nonisolated static let posterBundle = "com.apple.PosterBoard"
    nonisolated static let phoneBundle = "com.apple.mobilephone"

    @Published var pbHash: String { didSet { defaults.set(pbHash, forKey: "kit_pbContainerHash") } }
    @Published var mpHash: String { didSet { defaults.set(mpHash, forKey: "kit_mpContainerHash") } }
    @Published var maxInode: Int { didSet { defaults.set(maxInode, forKey: "kit_containerMaxInode") } }
    @Published var isFetching = false
    @Published var note: String?

    private let defaults = UserDefaults.standard

    init() {
        pbHash = defaults.string(forKey: "kit_pbContainerHash") ?? ""
        mpHash = defaults.string(forKey: "kit_mpContainerHash") ?? ""
        let saved = defaults.integer(forKey: "kit_containerMaxInode")
        maxInode = saved > 0 ? saved : 7_500_000
        quickLookup()
    }

    func path(for hash: String) -> String {
        hash.isEmpty ? "" : "\(Self.appContainers)/\(hash)"
    }

    var posterContainerPath: String { path(for: pbHash) }
    var phoneContainerPath: String { path(for: mpHash) }

    @discardableResult
    private nonisolated static func grant(_ path: String, _ label: String) -> Bool {
        let ok = KITAccess.shared.grant(path)
        TweakLogStore.shared.log(T("[conteneurs] %@ : accès %@ → %@", String(describing: label), String(describing: path), String(describing: ok ? T("accordé") : T("refusé"))))
        return ok
    }

    private nonisolated static func listNames(_ label: String) -> [String] {
        do {
            let names = try FileManager.default.contentsOfDirectory(atPath: appContainers)
            TweakLogStore.shared.log("[conteneurs] \(label) : liste → \(names.count) conteneurs")
            return names
        } catch {
            TweakLogStore.shared.log(T("[conteneurs] %@ : liste refusée (%@)", String(describing: label), String(describing: error.localizedDescription)))
            return []
        }
    }

    /// Lit l'identité de chaque conteneur (attribut étendu, sinon dossiers
    /// connus) et retient PosterBoard et Téléphone.
    private nonisolated static func match(names: [String], poster: String, phone: String,
                                          label: String) -> (poster: String, phone: String) {
        var posterHash = poster
        var phoneHash = phone
        var readable = 0
        var probed = 0
        for name in names {
            let full = appContainers + "/" + name
            var bundle = KITBundleIDForPath(full)
            if bundle != nil {
                readable += 1
            } else if let guess = KITProbeBundleID(full) {
                bundle = guess
                probed += 1
            }
            guard let bundle else { continue }
            if bundle == posterBundle && posterHash.isEmpty { posterHash = name }
            if bundle == phoneBundle && phoneHash.isEmpty { phoneHash = name }
        }
        TweakLogStore.shared.log(T("[conteneurs] %@ : identité %@/%@, repli dossiers %@, PosterBoard %@, Téléphone %@", String(describing: label), String(describing: readable), String(describing: names.count), String(describing: probed), String(describing: posterHash.isEmpty ? "absent" : posterHash), String(describing: phoneHash.isEmpty ? "absent" : phoneHash)))
        return (posterHash, phoneHash)
    }

    /// Journalise ce que l'app voit d'un conteneur (attributs, accès, plist).
    private nonisolated static func logDiagnostics(_ names: [String], _ label: String) {
        for name in names.prefix(2) {
            let full = appContainers + "/" + name
            if let diag = KITIdentityDiagnostics(full) {
                TweakLogStore.shared.log("[conteneurs] \(label) diag \(name) : \(diag)")
            }
        }
    }

    /// Lecture rapide sans pathleak : accorde l'accès au dossier des
    /// conteneurs (worse_query), puis parcourt les attributs des conteneurs.
    /// Si rien n'est trouvé, accorde aussi l'accès à /var/mobile/Containers.
    func quickLookup() {
        guard pbHash.isEmpty || mpHash.isEmpty else { return }
        // Regroupe les lignes internes `[wq]` en un seul résumé.
        TweakLogStore.shared.beginQuietWQ()
        defer { TweakLogStore.shared.endQuietWQ(T("la recherche rapide")) }
        Self.grant(Self.appContainers, T("rapide 1/3"))
        var names = Self.listNames(T("rapide 1/3"))
        var found = Self.match(names: names, poster: pbHash, phone: mpHash, label: T("rapide 1/3"))
        let missing = (pbHash.isEmpty && found.poster.isEmpty) || (mpHash.isEmpty && found.phone.isEmpty)
        if missing {
            Self.grant(Self.containersRoot, T("rapide 2/3"))
            let more = Self.listNames(T("rapide 2/3"))
            if !more.isEmpty {
                names = more
                found = Self.match(names: names, poster: pbHash, phone: mpHash, label: T("rapide 2/3"))
            }
        }
        if pbHash.isEmpty && !found.poster.isEmpty { pbHash = found.poster }
        if mpHash.isEmpty && !found.phone.isEmpty { mpHash = found.phone }
        TweakLogStore.shared.log(T("[conteneurs] rapide 3/3 : PosterBoard %@, Téléphone %@", String(describing: pbHash.isEmpty ? T("introuvable") : pbHash), String(describing: mpHash.isEmpty ? T("introuvable") : mpHash)))
    }

    private nonisolated static func scan(limit: Int) -> (poster: String, phone: String) {
        TweakLogStore.shared.beginQuietWQ()
        defer { TweakLogStore.shared.endQuietWQ(T("la recherche des conteneurs")) }
        var poster = ""
        var phone = ""
        // 1-2. Accès worse_query au dossier des conteneurs, puis liste.
        var parentAccess = grant(appContainers, "1/6")
        var names = listNames("2/6")
        // 3. Liste refusée ou vide : accès à /var/mobile/Containers, qui
        //    couvre le dossier et tous les conteneurs qu'il contient.
        var rootTried = false
        if names.isEmpty {
            rootTried = true
            parentAccess = grant(containersRoot, "3/6") || parentAccess
            names = listNames("3/6")
        }
        // 4. Lecture de l'identité de chaque conteneur.
        if !names.isEmpty {
            let m = match(names: names, poster: "", phone: "", label: "4/6")
            poster = m.poster
            phone = m.phone
            if poster.isEmpty || phone.isEmpty { logDiagnostics(names, "4/6") }
        }
        // 5. Toujours rien : accès /var/mobile/Containers s'il n'a pas encore
        //    été demandé, puis énumération pathleak des inodes.
        if poster.isEmpty || phone.isEmpty {
            if !rootTried {
                rootTried = true
                parentAccess = grant(containersRoot, "5/6") || parentAccess
                let more = listNames("5/6")
                if !more.isEmpty {
                    let m = match(names: more, poster: poster, phone: phone, label: "5/6")
                    poster = m.poster
                    phone = m.phone
                }
            }
        }
        if poster.isEmpty || phone.isEmpty {
            let leaked: [String] = pathleak(appContainers, UInt64(limit)) ?? []
            TweakLogStore.shared.log(T("[conteneurs] 5/6 : pathleak → %@ entrées (inode max %@), accès parent %@", String(describing: leaked.count), String(describing: limit), String(describing: parentAccess ? T("oui") : T("non"))))
            var examined = 0, direct = 0, targeted = 0, denied = 0, unreadable = 0
            var diagLogged = 0
            for full in leaked {
                examined += 1
                let hash = URL(fileURLWithPath: full).lastPathComponent
                // Lecture sans accès supplémentaire : attribut étendu, puis
                // repli par dossiers connus.
                var foundBundle = KITBundleIDForPath(full) ?? KITProbeBundleID(full)
                if foundBundle != nil {
                    direct += 1
                } else {
                    // Accès ciblé au conteneur (worse_query) seulement si
                    // aucun accès parent n'a été obtenu, et au maximum pour
                    // 16 conteneurs : le journal reste lisible.
                    if !parentAccess && targeted + denied < 16 {
                        if KITAccess.shared.grant(full) {
                            foundBundle = KITBundleIDForPath(full) ?? KITProbeBundleID(full)
                            if foundBundle != nil { targeted += 1 }
                        } else {
                            denied += 1
                        }
                    }
                    if foundBundle == nil {
                        unreadable += 1
                        if diagLogged < 2, let diag = KITIdentityDiagnostics(full) {
                            diagLogged += 1
                            TweakLogStore.shared.log("[conteneurs] 5/6 diag \(hash) : \(diag)")
                        }
                        continue
                    }
                }
                guard let bundle = foundBundle else { continue }
                if bundle == posterBundle && poster.isEmpty { poster = hash }
                if bundle == phoneBundle && phone.isEmpty { phone = hash }
                if !poster.isEmpty && !phone.isEmpty { break }
            }
            TweakLogStore.shared.log(T("[conteneurs] 5/6 : pathleak → examinés %@/%@, identité directe %@, accès ciblé %@, refusés %@, illisibles %@", String(describing: examined), String(describing: leaked.count), String(describing: direct), String(describing: targeted), String(describing: denied), String(describing: unreadable)))
        }
        TweakLogStore.shared.log(T("[conteneurs] 6/6 : PosterBoard %@, Téléphone %@", String(describing: poster.isEmpty ? T("introuvable") : poster), String(describing: phone.isEmpty ? T("introuvable") : phone)))
        return (poster, phone)
    }

    /// Recherche complète (attributs puis pathleak jusqu'à l'inode maximale).
    func refresh() async {
        guard !isFetching else { return }
        isFetching = true
        note = nil
        TweakLogStore.shared.log(T("[conteneurs] recherche (inode max %@)…", String(describing: maxInode)))
        let limit = maxInode
        let found = await Task.detached(priority: .userInitiated) { Self.scan(limit: limit) }.value
        if !found.poster.isEmpty { pbHash = found.poster }
        if !found.phone.isEmpty { mpHash = found.phone }
        isFetching = false
        if pbHash.isEmpty && mpHash.isEmpty {
            note = T("Conteneurs introuvables. Vérifiez l'accès worse_query dans le Journal ou augmentez l'intensité puis relancez.")
        } else if pbHash.isEmpty {
            note = T("PosterBoard introuvable. Vérifiez l'accès worse_query dans le Journal ou augmentez l'intensité puis relancez.")
        } else if mpHash.isEmpty {
            note = T("Conteneur du Téléphone introuvable. Vérifiez l'accès worse_query ou augmentez l'intensité puis relancez.")
        } else {
            note = T("Conteneurs PosterBoard et Téléphone trouvés.")
        }
        TweakLogStore.shared.log("[conteneurs] \(note ?? "")")
    }

}

// MARK: - Appareil et stockage du module

enum KITDevice {
    /// Identifiant stable de l'installation (même clé que les sauvegardes MobileGestalt).
    static var identifier: String {
        let defaults = UserDefaults.standard
        if let existing = defaults.string(forKey: "KixouTweaks.installationID"), !existing.isEmpty { return existing }
        let value = UUID().uuidString
        defaults.set(value, forKey: "KixouTweaks.installationID")
        return value
    }

    /// Dossier privé du module : KixouTweaks/ dans Application Support.
    static var appSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KixouTweaks", isDirectory: true)
    }
}

// MARK: - Formatage

enum KITFormat {
    static func bytes(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }

    static func date(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    static func shortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "dd/MM HH:mm"
        return formatter.string(from: date)
    }
}
