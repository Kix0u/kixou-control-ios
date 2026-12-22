import Foundation
import Security

/// Transmet au SideStore intégré le compte Apple actif de Control Center.
///
/// Le SideStore intégré (`SideStoreApp.framework`, dans le processus de Control
/// Center) range ses identifiants Apple dans le trousseau sous le service
/// `com.kdt.livecontainer` — l'identifiant que `SideStoreSupport` lui donne —
/// aux comptes `appleIDEmailAddress` et `appleIDPassword` (voir
/// `AltStore/Core/Components/Keychain.swift`). Control Center y copie l'Apple
/// ID actif de Réglages › Compte (`AccountStore`) et son mot de passe juste
/// avant de lancer le SideStore intégré : à son démarrage, SideStore a déjà
/// l'email et le mot de passe, se connecte à Apple avec ce compte sans les
/// redemander, et quand l'Apple ID a changé il oublie les jetons de session de
/// l'ancien compte. Le mot de passe ne passe jamais par un fichier.
///
/// Même lecture du trousseau que `LiveContainerCertificate` : appels
/// `SecItem*` bruts, que LiveContainer ne réécrit pas quand Control Center
/// tourne comme invité (le trousseau du SideStore intégré n'est pas redirigé).
enum BuiltInSideStoreAccount {
    /// Service du trousseau du SideStore intégré.
    private static let service = "com.kdt.livecontainer"
    private static let emailAccount = "appleIDEmailAddress"
    private static let passwordAccount = "appleIDPassword"
    /// Jetons de la session Apple d'une connexion terminée : effacés quand
    /// l'Apple ID change, pour que SideStore se reconnecte avec le nouveau.
    private static let sessionAccounts = ["appleIDAdsid", "appleIDXcodeToken"]

    /// Ce que la copie a fait, pour le journal.
    enum Outcome {
        /// Email (et mot de passe) écrits ; `changedAccount` est vrai quand un
        /// autre Apple ID était en place et que ses jetons ont été effacés.
        case staged(email: String, changedAccount: Bool)
        /// Le SideStore intégré avait déjà ce compte et ce mot de passe.
        case unchanged(email: String)
        /// Control Center n'a pas de compte actif avec un mot de passe enregistré.
        case noAccount
        case keychainError(OSStatus)
    }

    /// Ce que le trousseau du SideStore intégré contient maintenant : le
    /// compte Apple et l'existence d'une session (jetons `adsid` et
    /// `xcodeToken`), pour l'état affiché dans Control Center.
    struct Current: Equatable {
        let email: String?
        let hasSession: Bool

        static let none = Current(email: nil, hasSession: false)
    }

    /// Lit le compte et la session actuellement dans le trousseau du SideStore
    /// intégré, sans le modifier.
    static var current: Current {
        let email = readString(emailAccount)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let adsid = readString(sessionAccounts[0])
        let token = readString(sessionAccounts[1])
        return Current(
            email: (email?.isEmpty == false) ? email : nil,
            hasSession: !(adsid ?? "").isEmpty && !(token ?? "").isEmpty
        )
    }

    /// Copie l'Apple ID actif de Control Center et son mot de passe dans le
    /// trousseau du SideStore intégré. Sans compte actif ou sans mot de passe
    /// enregistré, ne touche à rien.
    @MainActor
    static func sync() -> Outcome {
        let email = AccountStore.shared.activeAppleID
        let password = AccountStore.shared.activePassword
        guard !email.isEmpty, !password.isEmpty else { return .noAccount }

        let storedEmail = readString(emailAccount)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if storedEmail?.caseInsensitiveCompare(email) == .orderedSame {
            if readString(passwordAccount) == password { return .unchanged(email: email) }
            let status = write(password, account: passwordAccount)
            return status == errSecSuccess ? .staged(email: email, changedAccount: false) : .keychainError(status)
        }

        // Un autre Apple ID (ou aucun) : les jetons de session de l'ancien
        // compte sont effacés pour que SideStore se reconnecte avec celui-ci.
        // S'ils ne peuvent pas l'être, on n'écrit rien : le trousseau garde
        // l'ancien compte entier plutôt qu'un compte mêlé à une session.
        for account in sessionAccounts {
            let status = delete(account)
            if status != errSecSuccess { return .keychainError(status) }
        }
        var status = write(email, account: emailAccount)
        if status == errSecSuccess {
            status = write(password, account: passwordAccount)
        }
        guard status == errSecSuccess else { return .keychainError(status) }
        let hadAnotherAccount = storedEmail?.isEmpty == false
        return .staged(email: email, changedAccount: hadAnotherAccount)
    }

    // MARK: - Trousseau

    private typealias CopyMatching = @convention(c) (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus
    private typealias Add = @convention(c) (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus
    private typealias Update = @convention(c) (CFDictionary, CFDictionary) -> OSStatus
    private typealias Delete = @convention(c) (CFDictionary) -> OSStatus

    private struct SecurityAPI {
        let copyMatching: CopyMatching
        let add: Add
        let update: Update
        let delete: Delete
    }

    /// `SecItem*` tel que Security les exporte, sans passer par les pointeurs
    /// de symboles que LiveContainer réécrit pour une app invitée.
    private static let security: SecurityAPI? = {
        guard let handle = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW),
              let copyMatching: CopyMatching = symbol("SecItemCopyMatching", in: handle),
              let add: Add = symbol("SecItemAdd", in: handle),
              let update: Update = symbol("SecItemUpdate", in: handle),
              let delete: Delete = symbol("SecItemDelete", in: handle)
        else { return nil }
        return SecurityAPI(copyMatching: copyMatching, add: add, update: update, delete: delete)
    }()

    private static func symbol<T>(_ name: String, in handle: UnsafeMutableRawPointer) -> T? {
        guard let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }

    /// Un élément du SideStore intégré. `kSecAttrSynchronizableAny` le trouve
    /// qu'il soit synchronisé iCloud ou non ; SideStore les crée synchronisés
    /// (`synchronizable(true)` dans `Keychain.swift`).
    private static func query(account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: kSecAttrSynchronizableAny]
    }

    private static func readString(_ account: String) -> String? {
        guard let api = security else { return nil }
        var q = query(account: account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard api.copyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Écrit une chaîne dans la forme que SideStore donne à ses éléments
    /// (`afterFirstUnlock`, synchronisé iCloud). Renvoie `errSecSuccess` ou le
    /// `OSStatus` qui a arrêté l'écriture.
    private static func write(_ value: String, account: String) -> OSStatus {
        guard let api = security else { return errSecUnimplemented }
        let data = Data(value.utf8)
        let update = api.update(query(account: account) as CFDictionary,
                                [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return errSecSuccess }
        guard update == errSecItemNotFound else { return update }

        var add = query(account: account)
        // `Any` n'est qu'un joker de recherche : l'élément créé est bien
        // synchronisé, comme ceux de SideStore.
        add[kSecAttrSynchronizable as String] = kCFBooleanTrue
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return api.add(add as CFDictionary, nil)
    }

    private static func delete(_ account: String) -> OSStatus {
        guard let api = security else { return errSecUnimplemented }
        let status = api.delete(query(account: account) as CFDictionary)
        return status == errSecItemNotFound ? errSecSuccess : status
    }
}
