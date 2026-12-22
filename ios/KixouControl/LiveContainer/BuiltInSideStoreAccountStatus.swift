import Foundation
import Combine

/// État lisible, pour Control Center, du compte Apple transmis au SideStore
/// intégré et du résultat de sa connexion automatique à Apple.
///
/// Control Center écrit le transfert (`recordHandoff`) juste avant d'ouvrir le
/// SideStore intégré ; le SideStore intégré écrit le résultat de sa connexion
/// automatique avec `BuiltInSideStoreSignInStatus` (côté SideStore, même
/// fichier JSON). Le fichier vit dans le dossier partagé du SideStore intégré
/// (`Application Support/SideStoreShared`, son HOME étant
/// `<Documents>/SideStore`), que Control Center lit sous
/// `<Documents>/SideStore/Library/Application Support/` sans entitlement.
/// Le compte affiché comme présent dans SideStore et sa session viennent du
/// trousseau (`BuiltInSideStoreAccount.current`), pas de ce fichier ; le
/// fichier garde l'email transféré et les deux résultats, sans mot de passe
/// ni jeton.
enum BuiltInSideStoreAccountStatus {
    /// Nom du fichier partagé (même valeur dans `BuiltInSideStoreSignInStatus`).
    static let fileName = "kixou-account-status.json"

    /// Ce qu'a fait le dernier transfert du compte de Control Center.
    enum HandoffKind: String {
        /// Compte transmis (premier transfert ou mot de passe mis à jour).
        case handed
        /// Autre compte : l'ancien a été remplacé et ses jetons effacés.
        case replaced
        /// Le SideStore intégré avait déjà ce compte et ce mot de passe.
        case unchanged
        /// Rien transmis : Control Center n'a pas de compte actif avec un mot de passe.
        case noAccount
        /// Le trousseau a refusé l'écriture.
        case keychainError
    }

    struct Handoff: Equatable {
        let kind: HandoffKind
        let email: String?
        let message: String?
        let date: Date

        /// Phrase courte pour l'écran.
        var summary: String {
            switch kind {
            case .handed:
                return email.map { "Compte transmis : \($0)" } ?? "Compte transmis"
            case .replaced:
                return email.map { "Compte remplacé : \($0)" } ?? "Compte remplacé"
            case .unchanged:
                return "Déjà à jour"
            case .noAccount:
                return "Rien transmis : aucun compte actif n'a de mot de passe enregistré"
            case .keychainError:
                return message.map { "Refusé par le trousseau (\($0))" } ?? "Refusé par le trousseau"
            }
        }
    }

    struct SignIn: Equatable {
        let succeeded: Bool
        let message: String?
        let date: Date

        /// « Réussie » ou « Échouée ».
        var summary: String { succeeded ? "Réussie" : "Échouée" }
    }

    struct Snapshot: Equatable {
        var handoff: Handoff?
        var signIn: SignIn?

        static let empty = Snapshot(handoff: nil, signIn: nil)
    }

    // MARK: - Fichier partagé

    private static var folderURL: URL {
        BuiltInSideStorePairing.sideStoreHomeURL
            .appendingPathComponent("Library/Application Support/SideStoreShared", isDirectory: true)
    }

    private static var fileURL: URL { folderURL.appendingPathComponent(fileName) }

    private static func readRoot() -> [String: Any] {
        guard let data = try? Data(contentsOf: fileURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        return root
    }

    private static func writeRoot(_ root: [String: Any]) {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // L'état affiché est un confort : le journal garde la trace d'un échec.
        }
    }

    /// Enregistre le résultat du transfert fait par `openBuiltInSideStore()`.
    /// Un nouveau compte ou un nouveau mot de passe efface le résultat de la
    /// connexion automatique précédente : il ne décrit plus ce compte.
    static func recordHandoff(_ outcome: BuiltInSideStoreAccount.Outcome) {
        var root = readRoot()
        var entry: [String: Any] = ["at": Date().timeIntervalSinceReferenceDate]
        switch outcome {
        case let .staged(email, changedAccount):
            entry["kind"] = changedAccount ? HandoffKind.replaced.rawValue : HandoffKind.handed.rawValue
            entry["email"] = email
            root.removeValue(forKey: "signIn")
        case let .unchanged(email):
            entry["kind"] = HandoffKind.unchanged.rawValue
            entry["email"] = email
        case .noAccount:
            entry["kind"] = HandoffKind.noAccount.rawValue
        case let .keychainError(status):
            entry["kind"] = HandoffKind.keychainError.rawValue
            entry["message"] = "code \(status)"
        }
        root["handoff"] = entry
        writeRoot(root)
    }

    /// Relit l'état écrit par Control Center et par le SideStore intégré.
    static func load() -> Snapshot {
        let root = readRoot()
        var snapshot = Snapshot.empty
        if let entry = root["handoff"] as? [String: Any],
           let rawKind = entry["kind"] as? String,
           let kind = HandoffKind(rawValue: rawKind),
           let at = entry["at"] as? TimeInterval {
            snapshot.handoff = Handoff(
                kind: kind,
                email: entry["email"] as? String,
                message: entry["message"] as? String,
                date: Date(timeIntervalSinceReferenceDate: at)
            )
        }
        if let entry = root["signIn"] as? [String: Any],
           let succeeded = entry["succeeded"] as? Bool,
           let at = entry["at"] as? TimeInterval {
            snapshot.signIn = SignIn(
                succeeded: succeeded,
                message: entry["message"] as? String,
                date: Date(timeIntervalSinceReferenceDate: at)
            )
        }
        return snapshot
    }
}

/// État observé par les écrans de Control Center : le fichier partagé et le
/// trousseau du SideStore intégré, relus à l'affichage de l'écran.
final class BuiltInSideStoreAccountStatusModel: ObservableObject {
    static let shared = BuiltInSideStoreAccountStatusModel()

    @Published private(set) var snapshot = BuiltInSideStoreAccountStatus.Snapshot.empty
    @Published private(set) var current = BuiltInSideStoreAccount.Current.none

    private init() {}

    @MainActor
    func refresh() {
        snapshot = BuiltInSideStoreAccountStatus.load()
        current = BuiltInSideStoreAccount.current
    }
}
