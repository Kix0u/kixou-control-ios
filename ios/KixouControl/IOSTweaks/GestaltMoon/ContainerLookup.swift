// SPDX-License-Identifier: GPL-3.0-only
//
//  ContainerLookup.swift
//  Lit l'identité qu'un conteneur enregistre pour lui-même (métadonnées
//  ContainerManager puis xattr containermanager.identity) : c'est la méthode
//  du nettoyeur de caches. Réduit ici à cette seule lecture ; tout passe par
//  Hotd0g et le conteneur doit avoir été accordé avant l'appel.
//

import Foundation
import Darwin

enum ContainerLookup {
    // MARK: - Identity

    /// L'identifiant qu'un conteneur enregistre pour lui-même (bundle id de
    /// l'app pour un conteneur de données, identifiant du groupe pour un
    /// conteneur d'app group). Essaie le plist de métadonnées, puis le xattr
    /// d'identité, puis tout jeton DNS inversé du xattr. Le conteneur doit
    /// avoir été accordé au préalable.
    static func identity(of container: String) -> String? {
        let meta = container + "/.com.apple.mobile_container_manager.metadata.plist"
        if let data = try? Hotd0g.readOptional(meta),
           let d = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
           let bid = d["MCMMetadataIdentifier"] as? String, bid.contains(".") {
            return bid
        }
        let attr = "com.apple.containermanager.identity"
        let len = getxattr(container, attr, nil, 0, 0, 0)
        guard len > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: len)
        guard getxattr(container, attr, &buf, len, 0, 0) == len else { return nil }
        let data = Data(buf)
        if let d = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
           let bid = d["MCMMetadataIdentifier"] as? String, bid.contains(".") {
            return bid
        }
        if let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) {
            return firstReverseDNS(in: text)
        }
        return nil
    }

    /// Premier identifiant DNS inversé d'un blob, en sautant les clés propres
    /// à ContainerManager, pour renvoyer l'identifiant d'app encodé dans le xattr.
    static func firstReverseDNS(in text: String) -> String? {
        guard let re = try? NSRegularExpression(
            pattern: "[A-Za-z][A-Za-z0-9-]*(?:[.][A-Za-z0-9_-]+)+") else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        for m in re.matches(in: text, options: [], range: range) {
            guard let r = Range(m.range, in: text) else { continue }
            let tok = String(text[r])
            if tok.hasPrefix("com.apple.containermanager") || tok.contains("mobile_container") { continue }
            return tok
        }
        return nil
    }
}
