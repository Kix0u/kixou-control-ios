// SPDX-License-Identifier: GPL-3.0-only
// Adapted from GestaltX CustomizationFiles.swift (Copyright (C) 2026 huamidev)
// for Kixou Tweaks iOS: shared error type, safe file reads and SHA-256 digests
// used by App Launch Images, App Audio Library and video wallpapers.
import Foundation
import CryptoKit

struct CustomizationFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum CustomizationFiles {
    static let maximumFile = 256 * 1024 * 1024
    static let maximumTotal = 768 * 1024 * 1024

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func relative(_ path: String) throws -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0"),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }), path.utf8.count < 1024 else {
            throw CustomizationFailure(T("Chemin non sûr dans les fichiers."))
        }
        return path
    }

    static func checked(_ relativePath: String, in root: URL, missing: Bool = false) throws -> URL {
        let path = try relative(relativePath)
        let fm = FileManager.default
        let rootValues = try root.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw CustomizationFailure(T("Chemin non sûr dans les fichiers."))
        }
        var next = root
        for part in path.split(separator: "/") {
            next.appendPathComponent(String(part))
            do {
                let values = try next.resourceValues(forKeys: [.isSymbolicLinkKey])
                guard values.isSymbolicLink != true else { throw CustomizationFailure(T("Chemin non sûr dans les fichiers.")) }
            } catch {
                if missing, let attributes = try? fm.attributesOfItem(atPath: next.path),
                   attributes[.type] as? FileAttributeType == .typeSymbolicLink {
                    throw CustomizationFailure(T("Chemin non sûr dans les fichiers."))
                }
                if missing, (error as NSError).code == NSFileReadNoSuchFileError { continue }
                throw error
            }
        }
        return next
    }

    static func read(_ url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size >= 0, size <= maximumFile else {
            throw CustomizationFailure(T("Fichier invalide ou trop volumineux."))
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximumFile + 1) ?? Data()
        guard data.count == size else {
            throw CustomizationFailure(T("Les fichiers ont changé. Relisez avant d'appliquer."))
        }
        return data
    }

    /// Empreintes SHA-256 de tous les fichiers d'un dossier (limite 4000 fichiers).
    static func tree(_ root: URL) throws -> [String: String] {
        guard let iterator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey], options: []) else {
            throw CustomizationFailure(T("Dossier invalide ou trop volumineux."))
        }
        var result: [String: String] = [:], total = 0, count = 0
        for case let url as URL in iterator {
            count += 1
            guard count <= 4000 else { throw CustomizationFailure(T("Dossier invalide ou trop volumineux.")) }
            func normalized(_ path: String) -> String { path.hasPrefix("/var/") ? "/private" + path : path }
            let base = normalized(root.standardizedFileURL.path).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let child = normalized(url.standardizedFileURL.path)
            let prefix = "/" + base + "/"
            guard child.hasPrefix(prefix) else { throw CustomizationFailure(T("Chemin non sûr dans les fichiers.")) }
            let relativePath = String(child.dropFirst(prefix.count))
            _ = try checked(relativePath, in: root)
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
            if values.isDirectory == true { continue }
            guard values.isRegularFile == true else { throw CustomizationFailure(T("Chemin non sûr dans les fichiers.")) }
            let data = try read(url); total += data.count
            guard total <= maximumTotal else { throw CustomizationFailure(T("Dossier invalide ou trop volumineux.")) }
            result[relativePath] = digest(data)
        }
        return result
    }

    static func saveVerified<U: Codable>(_ object: U, to url: URL) throws {
        let data = try PropertyListEncoder().encode(object)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        guard try Data(contentsOf: url) == data else { throw CustomizationFailure(T("Les fichiers d'origine n'ont pas pu être sauvegardés.")) }
    }
}
