import Foundation

/// Stages Control Center's selected certificate for the built-in SideStore.
///
/// The built-in SideStore starts with HOME = Documents/SideStore, in the same
/// sandbox. At launch, its own `CertificateManager` (vendored SideStore fork)
/// reads `KixouCertificate.plist` (p12 + password), adopts the certificate
/// through `setActiveCertificate` and sets `KixouControlCertificateInUse`.
/// `SideStoreSupport` only installs the hooks that make SideStore's Keychain
/// and preferences land in the right places. So SideStore signs with Control
/// Center's certificate instead of creating one of its own.
enum SideStoreCertificateSeeder {
    /// Fichier lu par le SideStore intégré au démarrage (HOME =
    /// Documents/SideStore) : clés `p12` (Data) et `password` (String).
    private static var stagedURL: URL {
        LiveContainerStore.documentsURL
            .appendingPathComponent("SideStore", isDirectory: true)
            .appendingPathComponent("KixouCertificate.plist")
    }

    /// Writes a .p12 and its password to Documents/SideStore/KixouCertificate.plist
    /// for the built-in SideStore. Returns true when the file is written.
    @MainActor
    @discardableResult
    static func stage(p12 data: Data, password: String) -> Bool {
        guard !data.isEmpty else { return false }
        let staged = stagedURL
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: staged.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            let plist: [String: Any] = ["p12": data, "password": password]
            let body = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            try body.write(to: staged, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Writes the selected Control Center certificate to
    /// Documents/SideStore/KixouCertificate.plist. Removes any stale staged
    /// file first. Returns the certificate's display name, or nil when Control
    /// Center has no selected certificate or its files can't be read.
    @MainActor
    static func stageSelectedCertificate() -> String? {
        let fm = FileManager.default
        try? fm.removeItem(at: stagedURL)
        guard let identity = SigningIdentityStore.shared.selected,
              let files = try? SigningIdentityStore.shared.files(for: identity),
              let data = try? Data(contentsOf: URL(fileURLWithPath: files.p12Path)),
              stage(p12: data, password: files.password) else {
            return nil
        }
        return identity.info.displayName
    }
}
