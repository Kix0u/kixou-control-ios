//
//  KixouCertificateBridge.swift
//  SideStore
//
//  Kixou Control: lets Control Center hand its own signing certificate
//  (p12 + password) to the built-in SideStore.
//

import Foundation
import SideSign

/// Called from SideStoreSupport (`KixouSyncStagedCertificate`) at load time,
/// before SideStore's UI runs, once the SideStore hooks are installed.
@objc(KixouSideStoreCertificateBridge)
public final class KixouSideStoreCertificateBridge: NSObject {
    /// Adopts the PKCS#12 certificate `p12Data` (opened with `password`) as
    /// SideStore's active signing certificate. It goes through SideStore's own
    /// CertificateManager, so the Keychain items (`signingCertificate` and
    /// `signingCertificatePassword`, service `com.kdt.livecontainer` while the
    /// hooks are active), the `importedCert_<serial>` entry and the metadata
    /// follow SideStore's conventions (p12 re-encrypted with the serial number
    /// as password).
    ///
    /// The `KixouControlCertificateInUse` flag tells
    /// `CertificateProvisioningFlow` to keep this certificate instead of
    /// creating or revoking one at Apple.
    ///
    /// Returns the certificate serial number, or nil on failure. Main thread.
    @objc(adoptCertificateWithP12Data:password:)
    public static func adoptCertificate(p12Data: Data, password: String) -> String? {
        guard !p12Data.isEmpty else {
            debugLog("[KixouCertificateBridge] adoptCertificate: empty p12 data.")
            return nil
        }

        let cert: ALTCertificate
        do {
            do {
                cert = try CertificateManager.parse(p12Data, password: password.isEmpty ? nil : password)
            } catch {
                // Some exports carry an empty password that only the nil-password
                // initialiser accepts.
                cert = try CertificateManager.parse(p12Data, password: nil)
            }
        } catch {
            debugLog("[KixouCertificateBridge] adoptCertificate: can't read the p12: \(error)")
            return nil
        }

        do {
            try CertificateManager.shared.setActiveCertificate(cert)
            UserDefaults.standard.set(true, forKey: "KixouControlCertificateInUse")
            debugLog("[KixouCertificateBridge] adoptCertificate: Control Center certificate adopted (serial \(cert.serialNumber)).")
            return cert.serialNumber
        } catch {
            debugLog("[KixouCertificateBridge] adoptCertificate: setActiveCertificate failed: \(error)")
            return nil
        }
    }
}
