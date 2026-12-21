import Foundation

/// Stages Control Center's selected certificate for the built-in SideStore.
///
/// The built-in SideStore starts with HOME = Documents/SideStore, in the same
/// sandbox. Its SideStoreSupport reads `KixouCertificate.plist` (p12 +
/// password) at load time and has SideStore adopt the certificate through its
/// own CertificateManager. So SideStore signs with Control Center's
/// certificate instead of creating one of its own.
enum SideStoreCertificateSeeder {
    /// Writes the selected Control Center certificate to
    /// Documents/SideStore/KixouCertificate.plist. Removes any stale staged
    /// file first. Returns the certificate's display name, or nil when Control
    /// Center has no selected certificate or its files can't be read.
    @MainActor
    static func stageSelectedCertificate() -> String? {
        let staged = LiveContainerStore.documentsURL
            .appendingPathComponent("SideStore", isDirectory: true)
            .appendingPathComponent("KixouCertificate.plist")
        let fm = FileManager.default
        try? fm.removeItem(at: staged)
        guard let identity = SigningIdentityStore.shared.selected,
              let files = try? SigningIdentityStore.shared.files(for: identity),
              let data = try? Data(contentsOf: URL(fileURLWithPath: files.p12Path)),
              !data.isEmpty else {
            return nil
        }
        do {
            try fm.createDirectory(at: staged.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            let plist: [String: Any] = ["p12": data, "password": files.password]
            let body = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            try body.write(to: staged, options: .atomic)
        } catch {
            return nil
        }
        return identity.info.displayName
    }
}
