import Foundation

/// The pairing record the user imports once; the app stores it in its
/// own container and uses it to open the local lockdown session for
/// the backup/restore engine.
///
/// Two real-world shapes exist:
/// - legacy idevicepair lockdown records (DeviceCertificate /
///   HostPrivateKey / RootCertificate, ...), and
/// - iOS 17+ RemotePairing records (identifier, private_key,
///   public_key, alt_irk — no certificates at all).
///
/// Nothing here talks to the device yet: import + validation only. The
/// loopback restore engine is wired behind this store once its
/// verification spike passes.
/// Pairing record format, detected from the record's keys.
enum PairingFormat: Sendable {
    /// Classic idevicepair lockdown record (HostID + certificate/key material).
    case legacy
    /// iOS 17+ RemotePairing record (identifier / private_key / public_key / alt_irk).
    case remotePairing
}

enum PairingStore {
    static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("pairing.plist")
    }

    static var isImported: Bool {
        // An empty file is not a pairing record: it would show as OK until
        // the handshake fails.
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value else { return false }
        return size > 0
    }

    /// Detects which known pairing-record shape the data has, or nil when
    /// it matches neither. Two real-world shapes exist:
    /// - legacy idevicepair lockdown records (HostID + DeviceCertificate /
    ///   HostPrivateKey / RootCertificate / RootPrivateKey / SystemBUID), and
    /// - iOS 17+ RemotePairing records (identifier, private_key,
    ///   public_key, alt_irk — no certificates at all).
    ///
    /// History: a fixed key list once rejected every iOS 17+ RemotePairing
    /// file (they carry no DeviceCertificate/HostPrivateKey/RootCertificate)
    /// — the import accepted nothing and the next launch reported "no
    /// pairing record". Exactly backwards, and invisible. The fix is not
    /// "accept anything non-empty" either (that let garbage .plists through
    /// and moved the failure to handshake time): it is to recognise BOTH
    /// known shapes explicitly and reject the rest with a reason.
    static func format(of data: Data) -> PairingFormat? {
        guard let obj = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil),
              let dict = obj as? [String: Any], !dict.isEmpty else { return nil }

        // iOS 17+ RemotePairing: identifier + private_key + public_key
        // (alt_irk is optional).
        let hasIdentifier = (dict["identifier"] as? String)?.isEmpty == false
        if hasIdentifier && dict["private_key"] != nil && dict["public_key"] != nil {
            return .remotePairing
        }

        // Legacy lockdown record: HostID plus certificate/key material.
        let hasHostID = (dict["HostID"] as? String)?.isEmpty == false
        let hasCertMaterial = dict["DeviceCertificate"] != nil
            || dict["HostCertificate"] != nil
            || dict["RootCertificate"] != nil
            || dict["HostPrivateKey"] != nil
            || dict["RootPrivateKey"] != nil
        if hasHostID && hasCertMaterial {
            return .legacy
        }
        // Lenient tail: very old minimal records with HostID + SystemBUID
        // but no embedded certs (certs fetched at pair time).
        if hasHostID && (dict["SystemBUID"] as? String)?.isEmpty == false {
            return .legacy
        }
        return nil
    }

    static func save(_ data: Data) throws {
        try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
    }
}
