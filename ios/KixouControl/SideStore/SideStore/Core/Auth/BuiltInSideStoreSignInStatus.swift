import Foundation

/// Kixou Control : résultat de la connexion automatique du SideStore intégré
/// et choix de compte fait à la main dans SideStore, écrits pour Control
/// Center.
///
/// Le SideStore intégré tient ses identifiants Apple de Control Center et se
/// connecte tout seul au démarrage (`LaunchViewController`) ou à l'étape
/// « Apple ID » de l'onboarding. Il note aussi ici une déconnexion ou un
/// compte choisi à la main (formulaire de connexion, compte importé) : Control
/// Center respecte ce choix au lieu de réimposer son compte Apple. Le tout
/// est écrit dans son dossier partagé
/// (`Application Support/SideStoreShared/kixou-account-status.json`), que
/// Control Center lit sous `<SideStore>/Library/Application Support/`
/// (`BuiltInSideStoreAccountStatus`, côté app). Le transfert du compte y est
/// déjà écrit par Control Center : ce fichier ne change que les parties
/// `signIn` et `manual`, sans toucher à `handoff`. Il ne contient ni email,
/// ni mot de passe, ni jeton.
/// Hors SideStore intégré (SideStore autonome), rien n'est écrit.
enum BuiltInSideStoreSignInStatus {
    /// Nom du fichier partagé (même valeur dans `BuiltInSideStoreAccountStatus`).
    static let fileName = "kixou-account-status.json"

    /// Choix fait à la main dans le SideStore intégré, respecté par Control
    /// Center : déconnexion demandée, ou compte choisi à la main (connexion au
    /// formulaire ou compte importé).
    enum ManualChoice: String {
        case signedOut
        case signedIn
    }

    /// Fichier dans le dossier partagé du SideStore intégré, ou nil hors
    /// SideStore intégré. Le HOME du SideStore intégré est
    /// `<Documents de Control Center>/SideStore`, donc son Application Support
    /// est le même dossier que celui que Control Center lit.
    private static var fileURL: URL? {
        guard Bundle.Info.isBuiltInSideStoreHost else { return nil }
        let fm = FileManager.default
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let folder = base.appendingPathComponent("SideStoreShared", isDirectory: true)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(fileName)
    }

    private static func readRoot(at url: URL) -> [String: Any] {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        return root
    }

    private static func writeRoot(_ root: [String: Any], to url: URL) {
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Enregistre le résultat de la dernière connexion automatique (réussie ou
    /// arrêtée, avec le message d'erreur). Sans effet hors SideStore intégré.
    static func record(succeeded: Bool, message: String? = nil) {
        guard let url = fileURL else { return }
        var root = readRoot(at: url)
        var entry: [String: Any] = [
            "succeeded": succeeded,
            "at": Date().timeIntervalSinceReferenceDate,
        ]
        if let message, !message.isEmpty { entry["message"] = message }
        root["signIn"] = entry
        writeRoot(root, to: url)
    }

    /// Oublie le résultat affiché : une déconnexion dans SideStore le rend caduc.
    static func clear() {
        guard let url = fileURL else { return }
        var root = readRoot(at: url)
        guard root.removeValue(forKey: "signIn") != nil else { return }
        writeRoot(root, to: url)
    }

    /// Enregistre un choix de compte fait à la main dans le SideStore intégré.
    /// Control Center ne remplace plus ce compte par le sien tant que
    /// l'utilisateur n'a pas touché « Revenir au compte de Control Center ».
    /// Sans effet hors SideStore intégré.
    static func recordManualChoice(_ choice: ManualChoice) {
        guard let url = fileURL else { return }
        var root = readRoot(at: url)
        root["manual"] = [
            "kind": choice.rawValue,
            "at": Date().timeIntervalSinceReferenceDate,
        ]
        writeRoot(root, to: url)
    }

    /// Message lisible pour Control Center quand la connexion automatique
    /// s'arrête sur `error`.
    static func failureMessage(for error: Error) -> String {
        if error is CancellationError { return "Connexion annulée." }
        let description = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return description.isEmpty ? String(describing: error) : description
    }
}
