import Foundation
import Combine

/// État lisible, pour Control Center, du compte Apple transmis au SideStore
/// intégré et du résultat de sa connexion automatique à Apple.
///
/// Control Center écrit le transfert (`recordHandoff`) juste avant d'ouvrir le
/// SideStore intégré ; le SideStore intégré écrit le résultat de sa connexion
/// automatique et un éventuel choix fait à la main (déconnexion ou autre
/// compte) avec `BuiltInSideStoreSignInStatus` (côté SideStore, même fichier
/// JSON). Un choix manuel est respecté : Control Center ne transmet plus son
/// compte tant que l'utilisateur n'a pas touché « Revenir au compte de Control
/// Center » (`clearManualChoice`). Le fichier vit dans le dossier partagé du
/// SideStore intégré (`Application Support/SideStoreShared`, son HOME étant
/// `<Documents>/SideStore`), que Control Center lit sous
/// `<Documents>/SideStore/Library/Application Support/` sans entitlement.
/// Le compte affiché comme présent dans SideStore et sa session viennent du
/// trousseau (`BuiltInSideStoreAccount.current`). Ce fichier ne contient que
/// le résultat des opérations, un choix manuel et leurs dates : ni email, ni
/// mot de passe, ni jeton.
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

    /// Choix fait à la main dans le SideStore intégré, que Control Center
    /// respecte au lieu de réimposer son compte Apple.
    enum ManualKind: String {
        /// Déconnexion demandée dans SideStore.
        case signedOut
        /// Connexion ou compte importé à la main dans SideStore.
        case signedIn
    }

    struct Manual: Equatable {
        let kind: ManualKind
        let date: Date

        /// Phrase courte pour l'écran.
        var summary: String {
            switch kind {
            case .signedOut:
                return T("Déconnecté dans SideStore")
            case .signedIn:
                return T("Compte choisi dans SideStore")
            }
        }
    }

    struct Handoff: Equatable {
        let kind: HandoffKind
        let message: String?
        let date: Date

        /// Phrase courte pour l'écran. Le compte lui-même est lu dans le
        /// trousseau (`BuiltInSideStoreAccount.current`), pas dans ce fichier.
        var summary: String {
            switch kind {
            case .handed:
                return T("Compte transmis")
            case .replaced:
                return T("Compte remplacé")
            case .unchanged:
                return T("Déjà à jour")
            case .noAccount:
                return T("Rien transmis : aucun compte actif n'a de mot de passe enregistré")
            case .keychainError:
                return message.map { T("Refusé par le trousseau (%@)", String(describing: $0)) } ?? T("Refusé par le trousseau")
            }
        }
    }

    struct SignIn: Equatable {
        let succeeded: Bool
        let message: String?
        let date: Date

        /// « Réussie » ou « Échouée ».
        var summary: String { succeeded ? T("Réussie") : T("Échouée") }
    }

    struct Snapshot: Equatable {
        var handoff: Handoff?
        var signIn: SignIn?
        var manual: Manual?

        static let empty = Snapshot(handoff: nil, signIn: nil, manual: nil)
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
        case let .staged(_, changedAccount):
            entry["kind"] = changedAccount ? HandoffKind.replaced.rawValue : HandoffKind.handed.rawValue
            root.removeValue(forKey: "signIn")
        case .unchanged:
            entry["kind"] = HandoffKind.unchanged.rawValue
        case .noAccount:
            entry["kind"] = HandoffKind.noAccount.rawValue
        case let .keychainError(status):
            entry["kind"] = HandoffKind.keychainError.rawValue
            entry["message"] = "code \(status)"
        }
        root["handoff"] = entry
        writeRoot(root)
    }

    /// Efface le choix manuel fait dans le SideStore intégré : Control Center
    /// peut de nouveau lui transmettre son compte Apple.
    static func clearManualChoice() {
        var root = readRoot()
        guard root.removeValue(forKey: "manual") != nil else { return }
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
        if let entry = root["manual"] as? [String: Any],
           let rawKind = entry["kind"] as? String,
           let kind = ManualKind(rawValue: rawKind),
           let at = entry["at"] as? TimeInterval {
            snapshot.manual = Manual(kind: kind, date: Date(timeIntervalSinceReferenceDate: at))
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
