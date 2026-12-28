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

/// Résultat de l'import d'un certificat .p12 seul (sans .mobileprovision).
struct StandaloneP12ImportResult {
    let name: String
    let team: String
    let sideStoreStaged: Bool

    /// Texte de confirmation affiché dans la feuille d'import.
    var summary: String {
        var parts = [T("%@%@ : les apps invitées sont signées avec ce certificat.", String(describing: name), String(describing: team.isEmpty ? "" : T(" · équipe %@", String(describing: team))))]
        if LiveContainerStore.hasBuiltInSideStore {
            parts.append(sideStoreStaged
                ? T("Le SideStore intégré l'utilisera à son prochain lancement.")
                : T("Le certificat n'a pas pu être préparé pour le SideStore intégré : rouvre SideStore puis réessaie l'import."))
        }
        return parts.joined(separator: " ")
    }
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

    /// Dossier Documents de Control Center, là où `LCBootstrap` lit les apps
    /// invitées et le SideStore intégré. Il se trouve sous `LC_HOME_PATH`
    /// quand Control Center tourne comme app invitée d'un LiveContainer
    /// externe (l'hôte y range ses invités) ; sinon c'est le dossier Documents
    /// du processus. Même motif que `PairingTargets.documentsFolder`.
    static var documentsURL: URL {
        if let home = getenv("LC_HOME_PATH").map({ String(cString: $0) }), !home.isEmpty {
            return URL(fileURLWithPath: home, isDirectory: true)
                .appendingPathComponent("Documents", isDirectory: true)
        }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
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
        if showBootError, let raw = BootErrorFile.take() {
            presentAlert(title: T("Lancement impossible"), message: readable(raw))
        } else if showBootError, let error = defaults.string(forKey: "error"), !error.isEmpty {
            defaults.removeObject(forKey: "error")
            presentAlert(title: T("Lancement impossible"), message: readable(error))
        }
    }

    @MainActor
    private func presentAlert(title: String, message: String) {
        alertTitle = title
        alertMessage = message
    }

    /// Traduit et raccourcit les messages du moteur LiveContainer
    /// (`BootErrorFormatter` retire les piles d'appel et les longs dumps).
    private func readable(_ raw: String) -> String {
        BootErrorFormatter.readable(raw)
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
        // Un .p12 peut avoir un mot de passe vide : seul le fichier compte.
        guard let data = LCUtils.certificateData(),
              let password = LCSharedUtils.certificatePassword() else {
            certificateState = .missing
            return
        }
        var rawTeam: NSString?
        guard KixouLCInspectPKCS12(data, password, &rawTeam) else {
            certificateState = .missing
            return
        }
        let team = (rawTeam as String?)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let expected = LCSharedUtils.teamIdentifier(), !expected.isEmpty, !team.isEmpty, expected != team {
            certificateState = .mismatch(team: team, expected: expected)
        } else {
            let saved = defaults.string(forKey: Self.certificateNameKey)
            let name = saved.flatMap { $0.isEmpty ? nil : $0 }
                ?? SigningIdentityStore.shared.selected?.info.certificate.name
                ?? T("Certificat importé")
            certificateState = .ready(team: team.isEmpty ? T("inconnue") : team, name: name)
        }
    }

    /// Nom lisible du certificat enregistré (affiché dans la section Certificat).
    private static let certificateNameKey = "LCCertificateName"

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
            throw CertificateSyncFailure.unreadable(T("Aucun certificat sélectionné dans Control Center › Certificats."))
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
            throw CertificateSyncFailure.unreadable(T("Le certificat n'a pas d'identifiant d'équipe exploitable."))
        }
        if let expected = LCSharedUtils.teamIdentifier(), !expected.isEmpty, expected != team {
            certificateState = .mismatch(team: team, expected: expected)
            throw CertificateSyncFailure.mismatch(T("Ce certificat appartient à l'équipe %@, alors que Control Center est signé par l'équipe %@. Choisissez un certificat de la même équipe ou réinstallez Control Center signé avec ce certificat.", String(describing: team), String(describing: expected)))
        }
        let name = identity.info.certificate.name
        saveCertificate(data: data, password: files.password, name: name)
        _ = SideStoreCertificateSeeder.stageSelectedCertificate()
        return (name, team)
    }

    /// Reprend sans alerte le certificat nouvellement coché dans Control Center
    /// (sélection dans la liste ou import via « Importer un certificat… »).
    /// Il est enregistré tout de suite pour LiveContainer et préparé pour le
    /// SideStore intégré ; une alerte n'est montrée qu'en cas d'échec.
    @MainActor
    func autoApplySelectedControlCenterCertificate() {
        guard SigningIdentityStore.shared.selected != nil else { return }
        do {
            _ = try syncSelectedControlCenterCertificate()
            KixouHaptics.success()
        } catch CertificateSyncFailure.mismatch(let message) {
            presentAlert(title: T("Certificat incompatible"), message: message)
        } catch {
            presentAlert(title: T("Certificat illisible"), message: error.localizedDescription)
        }
    }

    /// Vérifie qu'un certificat est prêt, sans alerte. S'il n'y en a pas,
    /// reprend celui coché dans Control Center (sélection ou import) et le
    /// prépare pour le SideStore intégré. Ne remplace jamais un certificat
    /// déjà prêt (par exemple un .p12 importé seul).
    @MainActor
    @discardableResult
    func ensureCertificateReady() -> Bool {
        refreshCertificate()
        if certificateState.isReady { return true }
        guard SigningIdentityStore.shared.selected != nil else { return false }
        if (try? syncSelectedControlCenterCertificate()) != nil {
            refreshCertificate()
        }
        return certificateState.isReady
    }

    /// Reprend le certificat coché dans Control Center › Certificats et
    /// l'enregistre pour LiveContainer (suite de l'app group et défauts
    /// standard) et pour le SideStore intégré, après contrôle de l'équipe.
    ///
    /// Sans certificat coché dans Control Center › Certificats, un .p12
    /// importé directement dans LiveContainer (section Certificat) est déjà
    /// prêt : il n'y a pas « aucun certificat » à signaler. On le ré-enregistre
    /// et on le restage pour le SideStore intégré, avec un message qui dit d'où
    /// il vient.
    @MainActor
    func applyControlCenterCertificate() {
        if SigningIdentityStore.shared.selected != nil {
            do {
                let synced = try syncSelectedControlCenterCertificate()
                KixouHaptics.success()
                presentAlert(title: T("Certificat enregistré"),
                             message: T("%@ · équipe %@ — utilisé par LiveContainer%@", String(describing: synced.name), String(describing: synced.team), String(describing: Self.hasBuiltInSideStore ? T(" et le SideStore intégré") : "")))
            } catch CertificateSyncFailure.mismatch(let message) {
                presentAlert(title: T("Certificat incompatible"), message: message)
            } catch {
                presentAlert(title: T("Certificat illisible"), message: error.localizedDescription)
            }
            return
        }
        refreshCertificate()
        switch certificateState {
        case .ready(let team, let name):
            guard let data = LCUtils.certificateData(),
                  let password = LCSharedUtils.certificatePassword() else {
                presentAlert(title: T("Certificat illisible"),
                             message: T("Le certificat enregistré pour LiveContainer n'a pas pu être relu. Réimportez le fichier .p12 dans la section Certificat."))
                return
            }
            saveCertificate(data: data, password: password, name: name)
            let staged = SideStoreCertificateSeeder.stage(p12: data, password: password)
            KixouHaptics.success()
            var message = T("%@ · équipe %@ : ce certificat a été importé directement dans LiveContainer (section Certificat), pas dans Control Center › Certificats. LiveContainer signe déjà avec lui.", String(describing: name), String(describing: team))
            if Self.hasBuiltInSideStore {
                message += staged
                    ? T(" Le SideStore intégré l'utilisera à son prochain lancement.")
                    : T(" Impossible de le préparer pour le SideStore intégré : rouvre Control Center puis réessaie.")
            }
            presentAlert(title: T("Certificat déjà prêt"), message: message)
        case .mismatch(let team, let expected):
            presentAlert(title: T("Certificat incompatible"),
                         message: T("Le certificat enregistré appartient à l'équipe %@, alors que Control Center est signé par l'équipe %@. Choisissez un certificat de la même équipe ou réinstallez Control Center signé avec ce certificat.", String(describing: team), String(describing: expected)))
        case .missing:
            presentAlert(title: T("Aucun certificat"),
                         message: T("Aucun certificat dans Control Center › Certificats ni dans LiveContainer. Importez un certificat (.p12 seul ou avec son profil), puis revenez ici."))
        }
    }

    /// Enregistre le certificat pour LiveContainer (défauts standard et suite
    /// de l'app group) et relit l'état.
    @MainActor
    private func saveCertificate(data: Data, password: String, name: String) {
        defaults.set(data, forKey: "LCCertificateData")
        defaults.set(password, forKey: "LCCertificatePassword")
        defaults.set(name, forKey: Self.certificateNameKey)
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
            presentAlert(title: T("SideStore absent"),
                         message: T("Cette version de Control Center n'inclut pas SideStore."))
            return
        }
        guard let certificate = LiveContainerCertificate.builtInCertificate else {
            // SideStore n'a pas encore son propre certificat dans le Keychain.
            // Si un certificat est déjà prêt (p.12 importé seul ou certificat
            // de Control Center synchronisé), il lui est déjà fourni à chaque
            // lancement : ne pas laisser croire qu'il n'y a aucun certificat.
            refreshCertificate()
            if case .ready(let team, let name) = certificateState,
               let data = LCUtils.certificateData(),
               let password = LCSharedUtils.certificatePassword() {
                let staged = SideStoreCertificateSeeder.stage(p12: data, password: password)
                presentAlert(title: T("Certificat déjà fourni au SideStore intégré"),
                             message: T("Le SideStore intégré n'a pas encore créé son propre certificat dans le Keychain : il utilise %@ · équipe %@, le certificat prêt ci-dessus, qui lui est fourni à chaque lancement.%@ Ouvrez SideStore et connectez-vous avec votre identifiant Apple seulement si vous voulez qu'il crée le sien.", String(describing: name), String(describing: team), String(describing: staged ? "" : T(" Impossible de le préparer maintenant : rouvrez Control Center puis réessayez."))))
                return
            }
            presentAlert(title: T("Aucun certificat SideStore"),
                         message: T("Le SideStore intégré n'a pas encore de certificat dans le Keychain. Ouvrez SideStore, connectez-vous avec votre identifiant Apple pour qu'il crée le sien, puis revenez ici — ou importez un certificat .p12 dans la section Certificat."))
            return
        }
        guard let team = KixouLCCertificateTeamID(certificate.data, certificate.password), !team.isEmpty else {
            presentAlert(title: T("Certificat illisible"),
                         message: T("Le certificat de SideStore n'a pas d'identifiant d'équipe exploitable."))
            return
        }
        if let expected = LCSharedUtils.teamIdentifier(), !expected.isEmpty, expected != team {
            certificateState = .mismatch(team: team, expected: expected)
            presentAlert(title: T("Certificat incompatible"),
                         message: T("Le certificat de SideStore appartient à l'équipe %@, alors que Control Center est signé par l'équipe %@.", String(describing: team), String(describing: expected)))
            return
        }
        saveCertificate(data: certificate.data, password: certificate.password, name: "Certificat SideStore")
        KixouHaptics.success()
        presentAlert(title: T("Certificat SideStore enregistré"),
                     message: T("SideStore et Control Center signent avec le même certificat · équipe %@", String(describing: team)))
    }

    // MARK: Import

    /// Importe un certificat .p12 seul (sans .mobileprovision) : il signe les
    /// apps invitées et, s'il est intégré, le SideStore. Le fichier est
    /// contrôlé (mot de passe, équipe) puis enregistré pour LiveContainer et
    /// copié dans `Documents/SideStore/KixouCertificate.plist` pour SideStore.
    @MainActor
    func importStandaloneP12(data: Data, password: String) throws -> StandaloneP12ImportResult {
        guard !data.isEmpty else {
            throw LiveContainerMessage(T("Fichier .p12 vide ou illisible."))
        }
        var rawTeam: NSString?
        guard KixouLCInspectPKCS12(data, password, &rawTeam) else {
            throw LiveContainerMessage(T("Mot de passe incorrect ou fichier .p12 illisible."))
        }
        let team = (rawTeam as String?)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let expected = LCSharedUtils.teamIdentifier(), !expected.isEmpty, !team.isEmpty, expected != team {
            certificateState = .mismatch(team: team, expected: expected)
            throw LiveContainerMessage(T("Ce certificat appartient à l'équipe %@, alors que Control Center est signé par l'équipe %@. Choisissez un certificat de la même équipe.", String(describing: team), String(describing: expected)))
        }
        let name = team.isEmpty ? "Certificat .p12" : "Certificat .p12 (\(team))"
        saveCertificate(data: data, password: password, name: name)
        let staged = SideStoreCertificateSeeder.stage(p12: data, password: password)
        return StandaloneP12ImportResult(name: name, team: team, sideStoreStaged: staged)
    }

    /// IPA décompressé et contrôlé, prêt à être installé.
    private struct StagedIPA {
        let bundleURL: URL
        let bundleID: String
        let displayName: String
        let executableName: String
    }

    /// Décompresse un IPA et l'installe dans Documents/Applications, signé
    /// avec le certificat enregistré. Si une app du même identifiant est déjà
    /// installée, elle est mise à jour sans perdre ses données
    /// (`applyUpdate`).
    @MainActor
    func install(from source: URL) async {
        guard ensureCertificateReady() else {
            presentAlert(title: T("Certificat requis"),
                         message: T("Enregistrez d'abord un certificat de signature (fichier .p12 seul ou certificat avec profil) : les apps invitées doivent être signées pour être lancées."))
            return
        }
        guard busyMessage == nil else { return }
        busyMessage = T("Lecture de l'IPA…")
        let staging = fm.temporaryDirectory.appendingPathComponent("LCInstall-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: staging)
            busyMessage = nil
        }
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let ipa = try await prepareIPA(from: source, staging: staging)
            if let existing = installedApp(matchingBundleID: ipa.bundleID) {
                try await applyUpdate(ipa, appID: existing.id, previous: existing.info, staging: staging)
            } else {
                try await applyFreshInstall(ipa)
            }
        } catch {
            presentAlert(title: T("Import impossible"), message: error.localizedDescription)
        }
    }

    /// Met à jour une app invitée avec l'IPA d'une nouvelle version de la
    /// même app : l'ancienne version est remplacée, mais le conteneur de
    /// données (documents, réglages, caches) et les réglages LiveContainer
    /// (dossier de tweaks, langue, mode classique…) sont conservés. Un IPA
    /// d'une autre app est refusé ; si la signature échoue, l'ancienne
    /// version est remise en place.
    @MainActor
    func update(appID: String, from source: URL) async {
        guard ensureCertificateReady() else {
            presentAlert(title: T("Certificat requis"),
                         message: T("Enregistrez d'abord un certificat de signature (fichier .p12 seul ou certificat avec profil) : les apps invitées doivent être signées pour être lancées."))
            return
        }
        guard busyMessage == nil else { return }
        guard let previous = LCAppInfo(bundlePath: appURL(appID).path),
              let currentName = previous.displayName() else {
            presentAlert(title: T("App introuvable"), message: T("Cette app n'est plus installée. Actualisez la liste."))
            return
        }
        let currentBundleID = previous.bundleIdentifier() ?? "Unknown"
        busyMessage = T("Lecture de l'IPA…")
        let staging = fm.temporaryDirectory.appendingPathComponent("LCUpdate-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: staging)
            busyMessage = nil
        }
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let ipa = try await prepareIPA(from: source, staging: staging)
            guard ipa.bundleID == currentBundleID else {
                throw LiveContainerMessage(T("Cet IPA n'est pas une mise à jour de %@ : il contient « %@ » (%@) au lieu de l'app « %@ ». Choisissez l'IPA de la même app.", String(describing: currentName), String(describing: ipa.displayName), String(describing: ipa.bundleID), String(describing: currentBundleID)))
            }
            try await applyUpdate(ipa, appID: appID, previous: previous, staging: staging)
        } catch {
            presentAlert(title: T("Mise à jour impossible"), message: error.localizedDescription)
        }
    }

    /// App déjà installée qui porte cet identifiant (`id` = nom du dossier
    /// dans Applications) et son info LiveContainer.
    private func installedApp(matchingBundleID bundleID: String) -> (id: String, info: LCAppInfo)? {
        let urls = (try? fm.contentsOfDirectory(at: appsDirectory, includingPropertiesForKeys: nil)) ?? []
        for url in urls where url.pathExtension == "app" {
            guard let info = LCAppInfo(bundlePath: url.path), info.bundleIdentifier() == bundleID else { continue }
            return (url.lastPathComponent, info)
        }
        return nil
    }

    /// Décompresse l'IPA dans `staging` et contrôle son Info.plist et son
    /// exécutable.
    private func prepareIPA(from source: URL, staging: URL) async throws -> StagedIPA {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let extract = staging.appendingPathComponent("unzipped", isDirectory: true)
        try fm.createDirectory(at: extract, withIntermediateDirectories: true)
        do {
            try await Self.unzip(source, to: extract)
        } catch {
            throw LiveContainerMessage(T("Lecture de l'IPA impossible : %@", String(describing: error.localizedDescription)))
        }
        let payload = extract.appendingPathComponent("Payload", isDirectory: true)
        let payloadItems = (try? fm.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)) ?? []
        guard let bundleURL = payloadItems.first(where: { $0.pathExtension == "app" }) else {
            throw LiveContainerMessage(T("Aucun dossier .app dans Payload. Choisissez un IPA non chiffré."))
        }
        guard let info = LCAppInfo(bundlePath: bundleURL.path),
              let bundleID = info.bundleIdentifier(), !bundleID.isEmpty, bundleID != "Unknown" else {
            throw LiveContainerMessage(T("Info.plist illisible : cet IPA n'est pas une app iOS valide."))
        }
        let displayName = info.displayName() ?? bundleID
        let plist = NSDictionary(contentsOf: bundleURL.appendingPathComponent("Info.plist"))
        guard let executableName = plist?.object(forKey: "CFBundleExecutable") as? String,
              fm.fileExists(atPath: bundleURL.appendingPathComponent(executableName).path) else {
            throw LiveContainerMessage(T("Exécutable introuvable dans l'app : l'IPA est incomplet."))
        }
        return StagedIPA(bundleURL: bundleURL, bundleID: bundleID, displayName: displayName, executableName: executableName)
    }

    /// Installe une app absente de la liste avec un nouveau conteneur vide.
    @MainActor
    private func applyFreshInstall(_ ipa: StagedIPA) async throws {
        let folder = Self.folderName(for: ipa.bundleID)
        let destination = appsDirectory.appendingPathComponent(folder, isDirectory: true)
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        let container = UUID().uuidString
        makeContainer(folder: container, bundleID: ipa.bundleID)
        busyMessage = T("Installation de %@…", String(describing: ipa.displayName))
        try fm.moveItem(at: ipa.bundleURL, to: destination)
        try? fm.setAttributes([.posixPermissions: 0o755],
                              ofItemAtPath: destination.appendingPathComponent(ipa.executableName).path)
        guard let installed = LCAppInfo(bundlePath: destination.path) else {
            try? fm.removeItem(at: destination)
            try? fm.removeItem(at: containerURL(container))
            throw LiveContainerMessage(T("Impossible de relire l'app installée."))
        }
        installed.relativeBundlePath = folder
        installed.spoofSDKVersion = true
        installed.installationDate = Date()
        installed.dataUUID = container

        busyMessage = T("Signature de %@…", String(describing: ipa.displayName))
        let (success, error) = await patchAndSign(installed, force: false)
        guard success else {
            try? fm.removeItem(at: destination)
            try? fm.removeItem(at: containerURL(container))
            throw LiveContainerMessage(readable(error ?? T("La signature a échoué.")))
        }
        apps = loadApps()
        KixouHaptics.success()
        presentAlert(title: T("App installée"), message: T("%@ est prête. Ouvrez-la pour la lancer.", String(describing: ipa.displayName)))
    }

    /// Remplace l'app `appID` par la version de `ipa` en gardant son conteneur
    /// de données et ses réglages LiveContainer. L'ancienne version est
    /// déplacée dans `staging` puis remise en place si la signature échoue.
    @MainActor
    private func applyUpdate(_ ipa: StagedIPA, appID: String, previous: LCAppInfo, staging: URL) async throws {
        let destination = appURL(appID)
        let oldVersion = previous.version() ?? "—"
        let container = ensureContainer(for: previous)
        let backup = staging.appendingPathComponent("backup.app", isDirectory: true)
        try fm.moveItem(at: destination, to: backup)
        do {
            busyMessage = T("Mise à jour de %@…", String(describing: ipa.displayName))
            try fm.moveItem(at: ipa.bundleURL, to: destination)
            // Reprend les réglages LiveContainer de l'ancienne version sans
            // les données de patch de l'ancien binaire : la nouvelle version
            // est patchée et signée à neuf.
            var saved = (NSDictionary(contentsOf: backup.appendingPathComponent("LCAppInfo.plist")) as? [String: Any]) ?? [:]
            for key in ["LCPatchRevision", "segCountMismatch", "LCTweakLoaderCantInject",
                        "LCClassicModeCache", "is32bit", "isJITNeeded", "classicMode",
                        "dontInjectTweakLoader"] {
                saved.removeValue(forKey: key)
            }
            _ = (saved as NSDictionary).write(to: destination.appendingPathComponent("LCAppInfo.plist"), atomically: true)
            guard let installed = LCAppInfo(bundlePath: destination.path) else {
                throw LiveContainerMessage(T("Impossible de relire l'app installée."))
            }
            installed.relativeBundlePath = appID
            installed.spoofSDKVersion = true
            installed.dataUUID = container
            busyMessage = T("Signature de %@…", String(describing: ipa.displayName))
            let (success, error) = await patchAndSign(installed, force: false)
            guard success else {
                throw LiveContainerMessage(readable(error ?? T("La signature a échoué.")))
            }
            try? fm.removeItem(at: backup)
            apps = loadApps()
            KixouHaptics.success()
            presentAlert(title: T("App mise à jour"),
                         message: T("%@ passe de la version %@ à la version %@. Les données de l'app sont conservées.", String(describing: ipa.displayName), String(describing: oldVersion), String(describing: installed.version() ?? "—")))
        } catch {
            // Remet l'ancienne version en place : l'app et ses données restent
            // utilisables.
            try? fm.removeItem(at: destination)
            do {
                try fm.moveItem(at: backup, to: destination)
            } catch let restoreError {
                Engine.shared.log("⚠️ LiveContainer: couldn't restore the previous version of \(appID) after a failed update (\(restoreError.localizedDescription)).")
            }
            apps = loadApps()
            throw error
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
        guard ensureCertificateReady() else {
            presentAlert(title: T("Certificat requis"),
                         message: T("Enregistrez d'abord un certificat de signature dans la section Certificat (fichier .p12 seul ou certificat avec profil)."))
            return
        }
        guard let info = LCAppInfo(bundlePath: appURL(appID).path), let name = info.displayName() else {
            presentAlert(title: T("App introuvable"), message: T("Cette app n'est plus installée. Actualisez la liste."))
            return
        }
        guard !info.is32bit, !info.isJITNeeded else {
            presentAlert(title: T("App non prise en charge"),
                         message: T("Cette app a besoin de JIT ou d'un émulateur 32 bits. Control Center ne les gère pas."))
            return
        }
        ensureDirectories()
        let container = ensureContainer(for: info)
        busyMessage = T("Vérification de %@…", String(describing: name))
        Task { @MainActor in
            let (success, error) = await patchAndSign(info, force: false)
            guard success else {
                busyMessage = nil
                presentAlert(title: T("Signature impossible"), message: readable(error ?? T("La signature a échoué.")))
                return
            }
            info.lastLaunched = Date()
            let selected = info.relativeBundlePath ?? appID
            defaults.set(selected, forKey: "selected")
            defaults.set(container, forKey: "selectedContainer")
            defaults.removeObject(forKey: "error")
            busyMessage = T("Ouverture de %@…", String(describing: name))
            if !LCSharedUtils.launchToGuestApp(withClassicMode: 0) {
                defaults.removeObject(forKey: "selected")
                defaults.removeObject(forKey: "selectedContainer")
                busyMessage = nil
                presentAlert(title: T("Lancement impossible"),
                             message: T("iOS n'a pas voulu relancer Control Center sur l'app invitée."))
            }
        }
    }

    /// Ouvre le SideStore intégré : le boot LiveContainer démarre
    /// SideStoreApp.framework à la place de l'interface de Control Center.
    @MainActor
    func openBuiltInSideStore() {
        guard busyMessage == nil else { return }
        guard Self.hasBuiltInSideStore else {
            presentAlert(title: T("SideStore absent"),
                         message: T("Cette version de Control Center n'inclut pas SideStore."))
            return
        }
        // Le SideStore intégré reprend le certificat actif (certificat .p12
        // importé seul ou certificat Control Center synchronisé), préparé
        // juste avant le lancement. Sans certificat prêt, il reprend celui
        // coché dans Control Center s'il y en a un ; sinon il garde celui de
        // son Keychain.
        if certificateState.isReady,
           let data = LCUtils.certificateData(),
           let password = LCSharedUtils.certificatePassword() {
            _ = SideStoreCertificateSeeder.stage(p12: data, password: password)
        } else {
            _ = ensureCertificateReady()
        }
        // Le fichier de pairage de Control Center est copié dans le SideStore
        // intégré (un fichier par protocole + réglages) avant son lancement :
        // son onboarding le montre comme détecté (« Pairing file detected and
        // loaded. ») et son démarrage le charge, sans que l'utilisateur ait à
        // choisir un fichier.
        _ = BuiltInSideStorePairing.sync()
        // Le compte Apple actif de Control Center (Réglages › Compte) est
        // copié dans le trousseau du SideStore intégré : il se connecte avec
        // le même compte, sans redemander l'email ni le mot de passe. Si
        // l'utilisateur s'est déconnecté ou a choisi un autre compte à la main
        // dans le SideStore intégré, ce choix est respecté : Control Center ne
        // transmet pas son compte tant qu'il n'a pas touché « Revenir au
        // compte de Control Center » (`returnBuiltInSideStoreToControlCenterAccount`).
        if let manual = BuiltInSideStoreAccountStatus.load().manual {
            Engine.shared.log(manual.kind == .signedOut
                ? "Account: built-in SideStore was signed out by hand; keeping it signed out, Control Center's Apple ID is not handed over."
                : "Account: built-in SideStore uses an account chosen by hand; keeping it, Control Center's Apple ID is not handed over.")
        } else {
            handOffBuiltInSideStoreAccount()
        }
        defaults.set("builtinSideStore", forKey: "selected")
        defaults.removeObject(forKey: "selectedContainer")
        defaults.removeObject(forKey: "error")
        busyMessage = T("Ouverture de SideStore…")
        if !LCSharedUtils.launchToGuestApp(withClassicMode: 0) {
            defaults.removeObject(forKey: "selected")
            defaults.removeObject(forKey: "selectedContainer")
            busyMessage = nil
            presentAlert(title: T("Lancement impossible"),
                         message: T("iOS n'a pas voulu relancer Control Center sur SideStore."))
        }
    }

    /// Copie le compte Apple actif de Control Center dans le trousseau du
    /// SideStore intégré et enregistre le résultat pour l'écran d'état
    /// (`BuiltInSideStoreAccountStatus`).
    @MainActor
    private func handOffBuiltInSideStoreAccount() {
        let accountOutcome = BuiltInSideStoreAccount.sync()
        BuiltInSideStoreAccountStatus.recordHandoff(accountOutcome)
        logBuiltInSideStoreAccountOutcome(accountOutcome)
    }

    /// Écrit au journal le résultat du transfert du compte au SideStore intégré.
    @MainActor
    private func logBuiltInSideStoreAccountOutcome(_ accountOutcome: BuiltInSideStoreAccount.Outcome) {
        switch accountOutcome {
        case let .staged(email, changedAccount):
            let masked = LogRedactor.maskAppleID(email)
            Engine.shared.log(changedAccount
                ? "Account: replaced the built-in SideStore's Apple ID with Control Center's (\(masked)); its old session tokens are cleared."
                : "Account: handed Control Center's Apple ID (\(masked)) to the built-in SideStore.")
        case .unchanged:
            break
        case .noAccount:
            Engine.shared.log(T("⚠️ Account: Control Center has no active Apple ID with a saved password, so nothing is handed to the built-in SideStore."))
        case let .keychainError(status):
            Engine.shared.log("⚠️ Account: couldn't hand Control Center's Apple ID to the built-in SideStore (Keychain error \(status)).")
        }
    }

    /// Efface le choix manuel fait dans le SideStore intégré (déconnexion ou
    /// autre compte) et lui transmet de nouveau le compte Apple actif de
    /// Control Center : il se connectera avec à sa prochaine ouverture. Si le
    /// compte n'a pas pu être transmis (aucun compte actif avec mot de passe,
    /// refus du trousseau), le choix manuel est conservé.
    @MainActor
    func returnBuiltInSideStoreToControlCenterAccount() {
        guard Self.hasBuiltInSideStore else { return }
        guard BuiltInSideStoreAccountStatus.load().manual != nil else { return }
        let accountOutcome = BuiltInSideStoreAccount.sync()
        switch accountOutcome {
        case .staged, .unchanged:
            BuiltInSideStoreAccountStatus.clearManualChoice()
            BuiltInSideStoreAccountStatus.recordHandoff(accountOutcome)
            logBuiltInSideStoreAccountOutcome(accountOutcome)
        case .noAccount, .keychainError:
            Engine.shared.log("⚠️ Account: couldn't return the built-in SideStore to Control Center's Apple ID; its manual choice is kept.")
        }
        BuiltInSideStoreAccountStatusModel.shared.refresh()
    }

    /// Re-signe l'app avec le certificat enregistré.
    @MainActor
    func resignApp(appID: String) {
        guard busyMessage == nil else { return }
        guard ensureCertificateReady() else {
            presentAlert(title: T("Certificat requis"),
                         message: T("Enregistrez d'abord un certificat de signature dans la section Certificat (fichier .p12 seul ou certificat avec profil)."))
            return
        }
        guard let info = LCAppInfo(bundlePath: appURL(appID).path), let name = info.displayName() else {
            presentAlert(title: T("App introuvable"), message: T("Cette app n'est plus installée. Actualisez la liste."))
            return
        }
        busyMessage = T("Re-signature de %@…", String(describing: name))
        Task { @MainActor in
            let (success, error) = await patchAndSign(info, force: true)
            busyMessage = nil
            apps = loadApps()
            if success {
                KixouHaptics.success()
                presentAlert(title: T("App re-signée"), message: T("%@ est signée avec le certificat enregistré.", String(describing: name)))
            } else {
                presentAlert(title: T("Signature impossible"), message: readable(error ?? T("La signature a échoué.")))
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
        presentAlert(title: T("Données réinitialisées"),
                     message: T("L'app reste installée et repart avec un stockage vide."))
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
