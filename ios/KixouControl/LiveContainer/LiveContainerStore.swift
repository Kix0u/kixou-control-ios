import Foundation
import SwiftUI
import ZIPFoundation

/// Une app invitée installée dans Control Center par LiveContainer.
struct GuestApp: Identifiable {
    let id: String
    let name: String
    let bundleID: String
    let version: String
    let icon: UIImage?
    let dataUUID: String?
    let lastLaunched: Date?
    let is32bit: Bool
    let isJITNeeded: Bool

    var isSupported: Bool { !is32bit && !isJITNeeded }
}

/// Message d'erreur affiché tel quel dans une alerte.
struct LiveContainerMessage: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Module LiveContainer : apps invitées dans Documents/Applications, conteneurs
/// de données dans Documents/Data/Application, tweaks dans Documents/Tweaks,
/// certificat de signature repris de Control Center et lancement par le boot
/// LiveContainer (main.swift → KixouLiveContainerBoot).
final class LiveContainerStore: ObservableObject {
    static let shared = LiveContainerStore()

    enum CertificateState: Equatable {
        case missing
        case ready(team: String, name: String)
        case mismatch(team: String, expected: String)

        var isReady: Bool {
            if case .ready = self { return true }
            return false
        }
    }

    @Published private(set) var apps: [GuestApp] = []
    @Published private(set) var certificateState: CertificateState = .missing
    @Published private(set) var busyMessage: String?
    @Published var alertTitle = ""
    @Published var alertMessage: String?

    private let fm = FileManager.default
    private let defaults = UserDefaults.standard
    private static let containerFolders = [
        "Documents", "Library/Caches", "Library/Preferences",
        "Library/Application Support", "Library/Cookies", "SystemData", "tmp",
    ]

    private init() {}

    // MARK: Chemins

    static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var appsURL: URL { documentsURL.appendingPathComponent("Applications", isDirectory: true) }
    static var dataURL: URL { documentsURL.appendingPathComponent("Data/Application", isDirectory: true) }
    static var tweaksURL: URL { documentsURL.appendingPathComponent("Tweaks", isDirectory: true) }

    /// Vrai si cette version de Control Center embarque SideStore
    /// (Frameworks/SideStoreApp.framework, construit par la CI à partir des
    /// sources SideStore/).
    static var hasBuiltInSideStore: Bool {
        FileManager.default.fileExists(atPath: Bundle.main.bundleURL
            .appendingPathComponent("Frameworks/SideStoreApp.framework/SideStore").path)
    }

    private var appsDirectory: URL { Self.appsURL }
    private var dataDirectory: URL { Self.dataURL }

    // MARK: Lecture

    /// Relit les apps et le certificat. `showBootError` affiche l'erreur
    /// laissée par KixouLiveContainerBoot quand le dernier lancement invité a
    /// échoué.
    @MainActor
    func refresh(showBootError: Bool = false) {
        ensureDirectories()
        apps = loadApps()
        refreshCertificate()
        if showBootError, let error = defaults.string(forKey: "error"), !error.isEmpty {
            defaults.removeObject(forKey: "error")
            presentAlert(title: "Lancement impossible", message: readable(error))
        }
    }

    @MainActor
    private func presentAlert(title: String, message: String) {
        alertTitle = title
        alertMessage = message
    }

    /// Traduit les messages connus du moteur LiveContainer, garde les autres.
    private func readable(_ raw: String) -> String {
        switch raw {
        case "lc.signer.noCertificateFoundErr":
            return "Certificat de signature manquant. Touche « Utiliser le certificat de signature » puis relance l'app."
        case "lc.signer.latestCertificateInvalidErr":
            return "La signature de l'app n'a pas été acceptée par iOS. Vérifie le certificat puis touche « Ré-signer »."
        case "The app you tried to install is encrypted. Please provide decrypted app.":
            return "Cette app est chiffrée (achat App Store). Utilise un IPA déchiffré."
        default:
            return raw
        }
    }

    private func loadApps() -> [GuestApp] {
        let urls = (try? fm.contentsOfDirectory(at: appsDirectory, includingPropertiesForKeys: nil)) ?? []
        let loaded: [GuestApp] = urls.compactMap { url in
            guard url.pathExtension == "app", let info = LCAppInfo(bundlePath: url.path) else { return nil }
            let name = info.displayName() ?? url.deletingPathExtension().lastPathComponent
            return GuestApp(id: url.lastPathComponent,
                            name: name,
                            bundleID: info.bundleIdentifier() ?? "—",
                            version: info.version() ?? "—",
                            icon: info.iconIsDarkIcon(true) ?? info.iconIsDarkIcon(false),
                            dataUUID: info.dataUUID,
                            lastLaunched: info.lastLaunched,
                            is32bit: info.is32bit,
                            isJITNeeded: info.isJITNeeded)
        }
        return loaded.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    @MainActor
    private func refreshCertificate() {
        guard let data = LCUtils.certificateData(),
              let password = LCSharedUtils.certificatePassword(), !password.isEmpty,
              let team = KixouLCCertificateTeamID(data, password), !team.isEmpty else {
            certificateState = .missing
            return
        }
        if let expected = LCSharedUtils.teamIdentifier(), !expected.isEmpty, expected != team {
            certificateState = .mismatch(team: team, expected: expected)
        } else {
            let name = SigningIdentityStore.shared.selected?.info.certificate.name ?? "Certificat importé"
            certificateState = .ready(team: team, name: name)
        }
    }

    // MARK: Certificat

    /// Échec de synchronisation du certificat de Control Center.
    private enum CertificateSyncFailure: LocalizedError {
        case unreadable(String)
        case mismatch(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let message), .mismatch(let message): return message
            }
        }
    }

    /// Enregistre le certificat coché dans Control Center › Certificats pour
    /// LiveContainer (défauts standard et suite de l'app group) et le prépare
    /// pour le SideStore intégré (`SideStoreCertificateSeeder`), après
    /// contrôle de l'équipe. Ne montre pas d'alerte : l'appelant décide.
    @MainActor
    private func syncSelectedControlCenterCertificate() throws -> (name: String, team: String) {
        guard let identity = SigningIdentityStore.shared.selected else {
            throw CertificateSyncFailure.unreadable("Aucun certificat sélectionné dans Control Center › Certificats.")
        }
        let files: SigningFiles
        let data: Data
        do {
            files = try SigningIdentityStore.shared.files(for: identity)
            data = try Data(contentsOf: URL(fileURLWithPath: files.p12Path))
        } catch {
            throw CertificateSyncFailure.unreadable(error.localizedDescription)
        }
        guard let team = KixouLCCertificateTeamID(data, files.password), !team.isEmpty else {
            throw CertificateSyncFailure.unreadable("Le certificat n'a pas d'identifiant d'équipe exploitable.")
        }
        if let expected = LCSharedUtils.teamIdentifier(), !expected.isEmpty, expected != team {
            certificateState = .mismatch(team: team, expected: expected)
            throw CertificateSyncFailure.mismatch("Ce certificat appartient à l'équipe \(team), alors que Control Center est signé par l'équipe \(expected). Choisis un certificat de la même équipe ou réinstalle Control Center signé avec ce certificat.")
        }
        saveCertificate(data: data, password: files.password)
        _ = SideStoreCertificateSeeder.stageSelectedCertificate()
        return (identity.info.certificate.name, team)
    }

    /// Reprend le certificat coché dans Control Center › Certificats et
    /// l'enregistre pour LiveContainer (suite de l'app group et défauts
    /// standard) et pour le SideStore intégré, après contrôle de l'équipe.
    @MainActor
    func applyControlCenterCertificate() {
        guard SigningIdentityStore.shared.selected != nil else {
            presentAlert(title: "Aucun certificat",
                         message: "Importe d'abord un certificat avec « Importer un certificat… », puis reviens ici.")
            return
        }
        do {
            let synced = try syncSelectedControlCenterCertificate()
            KixouHaptics.success()
            presentAlert(title: "Certificat enregistré",
                         message: "\(synced.name) · équipe \(synced.team) — utilisé par LiveContainer\(Self.hasBuiltInSideStore ? " et le SideStore intégré" : "")")
        } catch CertificateSyncFailure.mismatch(let message) {
            presentAlert(title: "Certificat incompatible", message: message)
        } catch {
            presentAlert(title: "Certificat illisible", message: error.localizedDescription)
        }
    }

    /// Enregistre le certificat pour LiveContainer (défauts standard et suite
    /// de l'app group) et relit l'état.
    @MainActor
    private func saveCertificate(data: Data, password: String) {
        defaults.set(data, forKey: "LCCertificateData")
        defaults.set(password, forKey: "LCCertificatePassword")
        let suiteName = LCSharedUtils.appGroupID()
        if let suiteName, !suiteName.isEmpty, suiteName != "Unknown",
           let suite = UserDefaults(suiteName: suiteName) {
            suite.set(data, forKey: "LCCertificateData")
            suite.set(password, forKey: "LCCertificatePassword")
        }
        refreshCertificate()
    }

    /// Reprend le certificat créé par le SideStore intégré (entrées Keychain
    /// du service com.kdt.livecontainer) pour signer les apps invitées.
    @MainActor
    func applyBuiltInSideStoreCertificate() {
        guard Self.hasBuiltInSideStore else {
            presentAlert(title: "SideStore absent",
                         message: "Cette version de Control Center n'inclut pas SideStore.")
            return
        }
        guard let certificate = LiveContainerCertificate.builtInCertificate else {
            presentAlert(title: "Aucun certificat SideStore",
                         message: "Ouvre SideStore, connecte-toi avec ton identifiant Apple pour qu'il crée son certificat, puis reviens ici.")
            return
        }
        guard let team = KixouLCCertificateTeamID(certificate.data, certificate.password), !team.isEmpty else {
            presentAlert(title: "Certificat illisible",
                         message: "Le certificat de SideStore n'a pas d'identifiant d'équipe exploitable.")
            return
        }
        if let expected = LCSharedUtils.teamIdentifier(), !expected.isEmpty, expected != team {
            certificateState = .mismatch(team: team, expected: expected)
            presentAlert(title: "Certificat incompatible",
                         message: "Le certificat de SideStore appartient à l'équipe \(team), alors que Control Center est signé par l'équipe \(expected).")
            return
        }
        saveCertificate(data: certificate.data, password: certificate.password)
        KixouHaptics.success()
        presentAlert(title: "Certificat SideStore enregistré",
                     message: "SideStore et Control Center signent avec le même certificat · équipe \(team)")
    }

    // MARK: Import

    /// Décompresse un IPA, l'installe dans Documents/Applications et le signe
    /// avec le certificat enregistré.
    @MainActor
    func install(from source: URL) async {
        guard certificateState.isReady else {
            presentAlert(title: "Certificat requis",
                         message: "Enregistre d'abord un certificat de signature : les apps invitées doivent être signées pour être lancées.")
            return
        }
        guard busyMessage == nil else { return }
        busyMessage = "Lecture de l'IPA…"
        let staging = fm.temporaryDirectory.appendingPathComponent("LCInstall-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: staging)
            busyMessage = nil
        }
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            let extract = staging.appendingPathComponent("unzipped", isDirectory: true)
            try fm.createDirectory(at: extract, withIntermediateDirectories: true)
            do {
                try await Self.unzip(source, to: extract)
            } catch {
                throw LiveContainerMessage("Lecture de l'IPA impossible : \(error.localizedDescription)")
            }
            let payload = extract.appendingPathComponent("Payload", isDirectory: true)
            let payloadItems = (try? fm.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)) ?? []
            guard let bundleURL = payloadItems.first(where: { $0.pathExtension == "app" }) else {
                throw LiveContainerMessage("Aucun dossier .app dans Payload. Choisis un IPA non chiffré.")
            }
            guard let info = LCAppInfo(bundlePath: bundleURL.path),
                  let bundleID = info.bundleIdentifier(), !bundleID.isEmpty else {
                throw LiveContainerMessage("Info.plist illisible : cet IPA n'est pas une app iOS valide.")
            }
            let displayName = info.displayName() ?? bundleID
            let plist = NSDictionary(contentsOf: bundleURL.appendingPathComponent("Info.plist"))
            guard let executableName = plist?.object(forKey: "CFBundleExecutable") as? String,
                  fm.fileExists(atPath: bundleURL.appendingPathComponent(executableName).path) else {
                throw LiveContainerMessage("Exécutable introuvable dans l'app : l'IPA est incomplet.")
            }

            let folder = Self.folderName(for: bundleID)
            let destination = appsDirectory.appendingPathComponent(folder, isDirectory: true)
            // Réinstallation : on garde le conteneur de données existant.
            var container = ""
            if fm.fileExists(atPath: destination.path) {
                if let previous = LCAppInfo(bundlePath: destination.path)?.dataUUID, !previous.isEmpty,
                   fm.fileExists(atPath: containerURL(previous).path) {
                    container = previous
                }
                try fm.removeItem(at: destination)
            }
            if container.isEmpty {
                container = UUID().uuidString
                makeContainer(folder: container, bundleID: bundleID)
            }

            busyMessage = "Installation de \(displayName)…"
            try fm.moveItem(at: bundleURL, to: destination)
            try? fm.setAttributes([.posixPermissions: 0o755],
                                  ofItemAtPath: destination.appendingPathComponent(executableName).path)
            guard let installed = LCAppInfo(bundlePath: destination.path) else {
                try? fm.removeItem(at: destination)
                throw LiveContainerMessage("Impossible de relire l'app installée.")
            }
            installed.relativeBundlePath = folder
            installed.spoofSDKVersion = true
            installed.installationDate = Date()
            installed.dataUUID = container

            busyMessage = "Signature de \(displayName)…"
            let (success, error) = await patchAndSign(installed, force: false)
            guard success else {
                try? fm.removeItem(at: destination)
                throw LiveContainerMessage(readable(error ?? "La signature a échoué."))
            }
            apps = loadApps()
            KixouHaptics.success()
            presentAlert(title: "App installée", message: "\(displayName) est prête. Ouvre-la pour la lancer.")
        } catch {
            presentAlert(title: "Import impossible", message: error.localizedDescription)
        }
    }

    private static func folderName(for bundleID: String) -> String {
        let cleaned = String(bundleID.map { ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "." || ch == "-" || ch == "_") ? ch : "_"
        })
        return (cleaned.isEmpty ? "app" : cleaned) + ".app"
    }

    private static func unzip(_ source: URL, to destination: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try FileManager.default.unzipItem(at: source, to: destination)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: Lancement

    /// Signe l'app si besoin, enregistre l'app et son conteneur comme cible du
    /// prochain boot puis demande à iOS de relancer Control Center : le
    /// processus est tué et KixouLiveContainerBoot démarre l'app invitée.
    @MainActor
    func launch(appID: String) {
        guard busyMessage == nil else { return }
        guard certificateState.isReady else {
            presentAlert(title: "Certificat requis",
                         message: "Enregistre d'abord un certificat de signature dans la section Certificat.")
            return
        }
        guard let info = LCAppInfo(bundlePath: appURL(appID).path), let name = info.displayName() else {
            presentAlert(title: "App introuvable", message: "Cette app n'est plus installée. Actualise la liste.")
            return
        }
        guard !info.is32bit, !info.isJITNeeded else {
            presentAlert(title: "App non prise en charge",
                         message: "Cette app a besoin de JIT ou d'un émulateur 32 bits. Control Center ne les gère pas.")
            return
        }
        ensureDirectories()
        let container = ensureContainer(for: info)
        busyMessage = "Vérification de \(name)…"
        Task { @MainActor in
            let (success, error) = await patchAndSign(info, force: false)
            guard success else {
                busyMessage = nil
                presentAlert(title: "Signature impossible", message: readable(error ?? "La signature a échoué."))
                return
            }
            info.lastLaunched = Date()
            let selected = info.relativeBundlePath ?? appID
            defaults.set(selected, forKey: "selected")
            defaults.set(container, forKey: "selectedContainer")
            defaults.removeObject(forKey: "error")
            busyMessage = "Ouverture de \(name)…"
            if !LCSharedUtils.launchToGuestApp(withClassicMode: 0) {
                defaults.removeObject(forKey: "selected")
                defaults.removeObject(forKey: "selectedContainer")
                busyMessage = nil
                presentAlert(title: "Lancement impossible",
                             message: "iOS n'a pas voulu relancer Control Center sur l'app invitée.")
            }
        }
    }

    /// Ouvre le SideStore intégré : le boot LiveContainer démarre
    /// SideStoreApp.framework à la place de l'interface de Control Center.
    @MainActor
    func openBuiltInSideStore() {
        guard busyMessage == nil else { return }
        guard Self.hasBuiltInSideStore else {
            presentAlert(title: "SideStore absent",
                         message: "Cette version de Control Center n'inclut pas SideStore.")
            return
        }
        // Le SideStore intégré reprend le certificat coché dans Control Center
        // au lancement ; sans certificat coché, il garde celui de son Keychain.
        if SigningIdentityStore.shared.selected != nil {
            _ = try? syncSelectedControlCenterCertificate()
        }
        defaults.set("builtinSideStore", forKey: "selected")
        defaults.removeObject(forKey: "selectedContainer")
        defaults.removeObject(forKey: "error")
        busyMessage = "Ouverture de SideStore…"
        if !LCSharedUtils.launchToGuestApp(withClassicMode: 0) {
            defaults.removeObject(forKey: "selected")
            defaults.removeObject(forKey: "selectedContainer")
            busyMessage = nil
            presentAlert(title: "Lancement impossible",
                         message: "iOS n'a pas voulu relancer Control Center sur SideStore.")
        }
    }

    /// Re-signe l'app avec le certificat enregistré.
    @MainActor
    func resignApp(appID: String) {
        guard busyMessage == nil else { return }
        guard certificateState.isReady else {
            presentAlert(title: "Certificat requis",
                         message: "Enregistre d'abord un certificat de signature dans la section Certificat.")
            return
        }
        guard let info = LCAppInfo(bundlePath: appURL(appID).path), let name = info.displayName() else {
            presentAlert(title: "App introuvable", message: "Cette app n'est plus installée. Actualise la liste.")
            return
        }
        busyMessage = "Re-signature de \(name)…"
        Task { @MainActor in
            let (success, error) = await patchAndSign(info, force: true)
            busyMessage = nil
            apps = loadApps()
            if success {
                KixouHaptics.success()
                presentAlert(title: "App re-signée", message: "\(name) est signée avec le certificat enregistré.")
            } else {
                presentAlert(title: "Signature impossible", message: readable(error ?? "La signature a échoué."))
            }
        }
    }

    // MARK: Données et suppression

    /// Efface le conteneur de données de l'app et en crée un vide.
    @MainActor
    func resetData(appID: String) {
        guard let info = LCAppInfo(bundlePath: appURL(appID).path) else { return }
        if let old = info.dataUUID, !old.isEmpty {
            try? fm.removeItem(at: containerURL(old))
        }
        let folder = UUID().uuidString
        makeContainer(folder: folder, bundleID: info.bundleIdentifier() ?? "")
        info.dataUUID = folder
        apps = loadApps()
        presentAlert(title: "Données réinitialisées",
                     message: "L'app reste installée et repart avec un stockage vide.")
    }

    /// Supprime l'app invitée et son conteneur de données.
    @MainActor
    func removeApp(appID: String) {
        let url = appURL(appID)
        if let info = LCAppInfo(bundlePath: url.path), let old = info.dataUUID, !old.isEmpty {
            try? fm.removeItem(at: containerURL(old))
        }
        try? fm.removeItem(at: url)
        apps = loadApps()
    }

    // MARK: Outils

    @MainActor
    private func patchAndSign(_ appInfo: LCAppInfo, force: Bool) async -> (Bool, String?) {
        await withCheckedContinuation { (continuation: CheckedContinuation<(Bool, String?), Never>) in
            appInfo.patchExecAndSignIfNeed(completionHandler: { success, error in
                continuation.resume(returning: (success, error))
            }, progressHandler: { _ in
            }, forceSign: force)
        }
    }

    private func appURL(_ id: String) -> URL {
        appsDirectory.appendingPathComponent(id, isDirectory: true)
    }

    private func containerURL(_ folder: String) -> URL {
        dataDirectory.appendingPathComponent(folder, isDirectory: true)
    }

    private func ensureDirectories() {
        for directory in [Self.appsURL, Self.dataURL, Self.tweaksURL] {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    /// Crée un conteneur de données avec ses dossiers de base et son
    /// LCContainerInfo.plist (sans isolation Keychain ni App Group).
    private func makeContainer(folder: String, bundleID: String) {
        let container = containerURL(folder)
        createContainerFolders(container)
        let info: [String: Any] = [
            "appIdentifier": bundleID,
            "name": folder,
            "keychainGroupId": 0,
            "isolateAppGroup": false,
            "spoofIdentifierForVendor": false,
        ]
        _ = (info as NSDictionary).write(to: container.appendingPathComponent("LCContainerInfo.plist"), atomically: true)
    }

    private func createContainerFolders(_ container: URL) {
        for sub in Self.containerFolders {
            try? fm.createDirectory(at: container.appendingPathComponent(sub, isDirectory: true),
                                    withIntermediateDirectories: true)
        }
    }

    /// Renvoie le conteneur par défaut de l'app, en le créant au besoin.
    private func ensureContainer(for info: LCAppInfo) -> String {
        if let existing = info.dataUUID, !existing.isEmpty, fm.fileExists(atPath: containerURL(existing).path) {
            createContainerFolders(containerURL(existing))
            return existing
        }
        let folder = UUID().uuidString
        makeContainer(folder: folder, bundleID: info.bundleIdentifier() ?? "")
        info.dataUUID = folder
        return folder
    }
}
