import Foundation

/// Turns a raw LiveContainer boot error (uncaught NSException, dlopen/dyld
/// message, Rust error dump…) into a short French message for an alert.
/// Never returns a call stack or a multi-line dump.
enum BootErrorFormatter {
    static func readable(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return T("L'app invitée n'a pas pu démarrer.") }

        switch trimmed {
        case "lc.signer.noCertificateFoundErr":
            return T("Certificat de signature manquant. Touchez « Utiliser le certificat de signature » puis relancez l'app.")
        case "lc.signer.latestCertificateInvalidErr":
            return T("La signature de l'app n'a pas été acceptée par iOS. Vérifiez le certificat puis touchez « Ré-signer ».")
        case "The app you tried to install is encrypted. Please provide decrypted app.":
            return T("Cette app est chiffrée (achat App Store). Utilisez un IPA déchiffré.")
        default:
            break
        }

        var text = strippingANSI(trimmed)

        // A call stack is never shown: keep only what comes before it.
        if let stack = text.range(of: "Call stack", options: [.caseInsensitive]) {
            text = String(text[..<stack.lowerBound])
        }

        // Drop tree/bullet detail lines and source paths, then join on one line.
        let tree: Set<Character> = ["●", "├", "│", "└", "─", "┌", "┐", "┘", "┬", "┼", "┴", "◦", "·"]
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                guard !line.isEmpty else { return false }
                if line.allSatisfy({ tree.contains($0) || $0 == " " }) { return false }
                if line.hasPrefix("● ") || line.hasPrefix("├") || line.hasPrefix("│") || line.hasPrefix("└") {
                    return false
                }
                if line.contains("vendor/") || line.contains(".rs:") { return false }
                return true
            }
        text = lines.joined(separator: " ")
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !text.isEmpty else { return T("L'app invitée n'a pas pu démarrer.") }

        // Kixou Control: built-in SideStore boot errors are already written in
        // French by LCBootstrap (for example a dlopen failure that mentions
        // "Symbol not found"). Do not turn them into guest-IPA advice.
        if text.hasPrefix("SideStore intégré") {
            return truncated(text)
        }

        if let message = exceptionMessage(text) {
            return truncated(message)
        }

        let lower = text.lowercased()
        if text == "dlopen: an unknown error occurred" {
            return T("L'app invitée n'a pas pu être chargée. Réimportez l'IPA ou touchez « Ré-signer », puis relancez-la.")
        }
        if lower.contains("library not loaded") || lower.contains("symbol not found")
            || lower.contains("image not found") || text.lowercased().hasPrefix("dlopen(") {
            return T("L'app invitée n'a pas pu démarrer : une bibliothèque ou un symbole est introuvable. Réimportez l'IPA ou touchez « Ré-signer ».")
        }
        if lower.contains("code signature") && (lower.contains("invalid") || lower.contains("not valid")) {
            return T("La signature de l'app n'a pas été acceptée par iOS. Vérifiez le certificat puis touchez « Ré-signer ».")
        }

        return truncated(text)
    }

    /// Message for an uncaught-exception summary, or nil for anything else.
    private static func exceptionMessage(_ text: String) -> String? {
        let prefix = T("L'app invitée s'est arrêtée au lancement : ")
        if text.range(of: "Terminating app due to uncaught exception", options: .caseInsensitive) != nil {
            if let reasonStart = text.range(of: "reason: '") {
                let rest = text[reasonStart.upperBound...]
                let reason = rest.split(separator: "'", maxSplits: 1).first.map(String.init) ?? String(rest)
                let clean = reason.trimmingCharacters(in: .whitespacesAndNewlines)
                return clean.isEmpty ? T("L'app invitée s'est arrêtée au lancement.") : prefix + clean
            }
            return T("L'app invitée s'est arrêtée au lancement.")
        }
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let head = String(text[..<colon]).trimmingCharacters(in: .whitespaces)
        let rest = String(text[text.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        guard isExceptionName(head), !rest.isEmpty else { return nil }
        return prefix + rest
    }

    /// "NSInternalInconsistencyException", "NSInvalidArgumentException"…
    private static func isExceptionName(_ token: String) -> Bool {
        guard token.count >= 4, token.count <= 64, token.hasSuffix("Exception") else { return false }
        return token.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    /// Removes ANSI escape sequences (colours from Rust or system logs).
    private static func strippingANSI(_ input: String) -> String {
        input.replacingOccurrences(of: "\u{001B}\\[[0-9;?]*[ -/]*[@-~]",
                                   with: "", options: .regularExpression)
    }

    /// Caps a one-line message to about 300 characters, cutting at a word.
    private static func truncated(_ text: String, limit: Int = 300) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count > limit else { return clean }
        var cut = clean.prefix(limit)
        if let space = cut.lastIndex(of: " "),
           cut.distance(from: cut.startIndex, to: space) > limit / 2 {
            cut = cut[..<space]
        }
        var out = String(cut)
        while let last = out.last, " ,;:.…-".contains(last) {
            out.removeLast()
        }
        return out + "…"
    }
}

/// Fichier où `KixouLiveContainerBoot` dépose la raison d'un lancement invité
/// échoué (voir `bootErrorFilePath` dans `LCBootstrap.m`). Un fichier et non
/// `UserDefaults.standard` : après `NUDGuestHooksInit`, les hooks invités ont
/// remplacé les defaults standard du processus et réidentifié `lcUserDefaults`,
/// si bien que l'UI de Control Center, relancée dans le même processus, ne les
/// lit plus.
enum BootErrorFile {
    static var url: URL? {
        guard let home = getenv("LC_HOME_PATH").map({ String(cString: $0) }), !home.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("tmp", isDirectory: true)
            .appendingPathComponent("kixou-boot-error.txt")
    }

    /// Lit et efface l'erreur en attente, ou nil s'il n'y en a pas.
    static func take() -> String? {
        guard let url,
              let raw = try? String(contentsOf: url, encoding: .utf8),
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        try? FileManager.default.removeItem(at: url)
        return raw
    }
}
