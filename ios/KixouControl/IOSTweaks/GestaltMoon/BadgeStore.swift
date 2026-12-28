// SPDX-License-Identifier: GPL-3.0-only
// GestaltMoon — BadgeStore.swift (eliyaabouei-cloud, GNU GPL v3).
// Lit et modifie les pastilles d'app du Home Screen dans
// /private/var/mobile/Library/FrontBoard/applicationState.db
// (clé SBApplicationBadgeKey). Adapté à Kixou Tweaks iOS (worse_query).

import Foundation
import SQLite3
import SwiftUI

/// SQLITE_TRANSIENT : SQLite copie la chaîne au moment du bind.
private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

enum BadgeError: LocalizedError {
    case access(String)
    case sqlite(String)

    var errorDescription: String? {
        switch self {
        case .access(let s): return s
        case .sqlite(let s): return "SQLite : \(s)"
        }
    }
}

struct AppBadgeItem: Identifiable, Hashable {
    let bundleID: String
    let displayName: String
    var badge: String // vide = aucune pastille

    var id: String { bundleID }
}

final class BadgeStore {
    static let shared = BadgeStore()

    private let fm = FileManager.default
    private let frontBoardDir = "/private/var/mobile/Library/FrontBoard"
    private let dbPath = "/private/var/mobile/Library/FrontBoard/applicationState.db"
    private let badgeKey = "SBApplicationBadgeKey"

    private var backupDir: URL {
        KITDevice.appSupport.appendingPathComponent("GestaltMoon/Badges/Backups", isDirectory: true)
    }

    private var dbBackupURL: URL {
        backupDir.appendingPathComponent("applicationState.db")
    }

    var hasBackup: Bool {
        fm.fileExists(atPath: dbBackupURL.path)
    }

    private func ensureAccess(log: @escaping (String) -> Void) throws {
        do {
            try Hotd0g.grant(frontBoardDir)
            log(T("accès accordé : %@", String(describing: frontBoardDir)))
        } catch {
            try? Hotd0g.grant("/private/var/mobile/Library")
            log(T("accès tenté via /Library"))
        }
        guard fm.fileExists(atPath: dbPath) else {
            throw BadgeError.access(GMText("applicationState.db not found."))
        }
    }

    private func backupIfNeeded(log: @escaping (String) -> Void) {
        guard !hasBackup else { return }
        try? fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: URL(fileURLWithPath: dbPath)) {
            try? data.write(to: dbBackupURL, options: .atomic)
            log(T("applicationState.db sauvegardé (%@ octets)", String(describing: data.count)))
        }
    }

    private func openDB(readWrite: Bool) throws -> OpaquePointer {
        var db: OpaquePointer?
        let flags = readWrite ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY
        let rc = sqlite3_open_v2(dbPath, &db, flags, nil)
        guard rc == SQLITE_OK, let handle = db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "rc=\(rc)"
            if let db { sqlite3_close(db) }
            throw BadgeError.sqlite(msg)
        }
        sqlite3_busy_timeout(handle, 3000)
        return handle
    }

    private func decodeBadgeColumn(_ stmt: OpaquePointer, index: Int32) -> String {
        switch sqlite3_column_type(stmt, index) {
        case SQLITE_INTEGER:
            let v = sqlite3_column_int64(stmt, index)
            return v == 0 ? "" : String(v)
        case SQLITE_FLOAT:
            let v = Int64(sqlite3_column_double(stmt, index))
            return v == 0 ? "" : String(v)
        case SQLITE_TEXT:
            if let cstr = sqlite3_column_text(stmt, index) {
                return String(cString: cstr)
            }
            return ""
        case SQLITE_BLOB:
            guard let bytes = sqlite3_column_blob(stmt, index) else { return "" }
            let len = Int(sqlite3_column_bytes(stmt, index))
            let data = Data(bytes: bytes, count: len)
            if let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) {
                if let n = plist as? NSNumber {
                    return n.int64Value == 0 ? "" : n.stringValue
                }
                if let s = plist as? String {
                    return s
                }
            }
            return ""
        default:
            return ""
        }
    }

    func loadBadges(log: @escaping (String) -> Void) throws -> [AppBadgeItem] {
        try ensureAccess(log: log)
        let db = try openDB(readWrite: false)
        defer { sqlite3_close(db) }

        var badges: [String: String] = [:]
        var knownIDs: Set<String> = []

        // 1. Toutes les entrées SBApplicationBadgeKey actuelles.
        let badgeSQL = """
            SELECT a.application_identifier, kvs.value
            FROM kvs
            JOIN application_identifier_tab a ON kvs.application_identifier = a.id
            JOIN key_tab k ON kvs.key = k.id
            WHERE k.key = ?
            """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, badgeSQL, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, (badgeKey as NSString).utf8String, -1, sqliteTransient)
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let cstr = sqlite3_column_text(stmt, 0) else { continue }
                let bid = String(cString: cstr)
                let val = decodeBadgeColumn(stmt, index: 1)
                if !val.isEmpty {
                    badges[bid] = val
                }
                knownIDs.insert(bid)
            }
        }

        // 2. Tous les identifiants d'app présents dans la base.
        let allSQL = "SELECT application_identifier FROM application_identifier_tab"
        var allStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, allSQL, -1, &allStmt, nil) == SQLITE_OK, let allStmt {
            defer { sqlite3_finalize(allStmt) }
            while sqlite3_step(allStmt) == SQLITE_ROW {
                if let cstr = sqlite3_column_text(allStmt, 0) {
                    let bid = String(cString: cstr)
                    if !bid.isEmpty { knownIDs.insert(bid) }
                }
            }
        }

        // 3. Noms lisibles depuis l'inventaire LaunchServices.
        var names: [String: String] = [:]
        for app in GMApps.installed() {
            names[app.id] = app.name
        }

        let items = knownIDs.map { bid -> AppBadgeItem in
            let fallbackName = bid.split(separator: ".").last.map(String.init) ?? bid
            return AppBadgeItem(
                bundleID: bid,
                displayName: names[bid] ?? fallbackName,
                badge: badges[bid] ?? ""
            )
        }
        // Tri : pastilles présentes d'abord, puis apps nommées, puis alphabétique.
        return items.sorted { a, b in
            let aHas = !a.badge.isEmpty
            let bHas = !b.badge.isEmpty
            if aHas != bHas { return aHas }
            let aNamed = names[a.bundleID] != nil
            let bNamed = names[b.bundleID] != nil
            if aNamed != bNamed { return aNamed }
            return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
        }
    }

    func setBadge(_ value: String, for bundleID: String, log: @escaping (String) -> Void) throws {
        try ensureAccess(log: log)
        backupIfNeeded(log: log)

        let db = try openDB(readWrite: true)
        defer {
            sqlite3_exec(db, "PRAGMA wal_checkpoint(PASSIVE);", nil, nil, nil)
            sqlite3_close(db)
        }

        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "0" {
            let delSQL = """
                DELETE FROM kvs
                WHERE application_identifier IN (SELECT id FROM application_identifier_tab WHERE application_identifier = ?)
                  AND key IN (SELECT id FROM key_tab WHERE key = ?)
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, delSQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw BadgeError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, (bundleID as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, (badgeKey as NSString).utf8String, -1, sqliteTransient)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw BadgeError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            log(T("pastille effacée pour %@", String(describing: bundleID)))
            return
        }

        // S'assure que l'identifiant et la clé existent.
        try execBind1(db, sql: "INSERT OR IGNORE INTO application_identifier_tab (application_identifier) VALUES (?)", text: bundleID)
        try execBind1(db, sql: "INSERT OR IGNORE INTO key_tab (key) VALUES (?)", text: badgeKey)

        guard let appRowID = queryID(db, sql: "SELECT id FROM application_identifier_tab WHERE application_identifier = ?", text: bundleID),
              let keyRowID = queryID(db, sql: "SELECT id FROM key_tab WHERE key = ?", text: badgeKey) else {
            throw BadgeError.sqlite(T("identifiants de ligne introuvables"))
        }

        var exists = false
        var checkStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT 1 FROM kvs WHERE application_identifier = ? AND key = ?", -1, &checkStmt, nil) == SQLITE_OK, let checkStmt {
            defer { sqlite3_finalize(checkStmt) }
            sqlite3_bind_int64(checkStmt, 1, appRowID)
            sqlite3_bind_int64(checkStmt, 2, keyRowID)
            exists = sqlite3_step(checkStmt) == SQLITE_ROW
        }

        let writeSQL = exists
            ? "UPDATE kvs SET value = ? WHERE application_identifier = ? AND key = ?"
            : "INSERT INTO kvs (value, application_identifier, key) VALUES (?, ?, ?)"

        var writeStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, writeSQL, -1, &writeStmt, nil) == SQLITE_OK, let writeStmt else {
            throw BadgeError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(writeStmt) }

        if let num = Int64(trimmed) {
            sqlite3_bind_int64(writeStmt, 1, num)
        } else {
            sqlite3_bind_text(writeStmt, 1, (trimmed as NSString).utf8String, -1, sqliteTransient)
        }
        sqlite3_bind_int64(writeStmt, 2, appRowID)
        sqlite3_bind_int64(writeStmt, 3, keyRowID)

        guard sqlite3_step(writeStmt) == SQLITE_DONE else {
            throw BadgeError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        log(T("pastille '%@' définie pour %@", String(describing: trimmed), String(describing: bundleID)))
    }

    func clearAllBadges(log: @escaping (String) -> Void) throws {
        try ensureAccess(log: log)
        backupIfNeeded(log: log)

        let db = try openDB(readWrite: true)
        defer {
            sqlite3_exec(db, "PRAGMA wal_checkpoint(PASSIVE);", nil, nil, nil)
            sqlite3_close(db)
        }

        let delSQL = "DELETE FROM kvs WHERE key IN (SELECT id FROM key_tab WHERE key = ?)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, delSQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw BadgeError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, (badgeKey as NSString).utf8String, -1, sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw BadgeError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        log(T("toutes les pastilles effacées"))
    }

    private func execBind1(_ db: OpaquePointer, sql: String, text: String) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw BadgeError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, (text as NSString).utf8String, -1, sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw BadgeError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
    }

    private func queryID(_ db: OpaquePointer, sql: String, text: String) -> Int64? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, (text as NSString).utf8String, -1, sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(stmt, 0)
    }
}

@MainActor
final class BadgeModel: ObservableObject {
    @Published var items: [AppBadgeItem] = []
    @Published var busy = false
    @Published var message: String?
    @Published var suggestRespring = false
    @Published var loaded = false

    func load(force: Bool = false) async {
        guard force || !loaded else { return }
        guard !busy else { return }
        busy = true
        let storeLog: (String) -> Void = { TweakLogStore.shared.log("[gm-badges] " + $0) }
        let result: Result<[AppBadgeItem], Error> = await Task.detached(priority: .userInitiated) {
            do {
                let list = try BadgeStore.shared.loadBadges(log: storeLog)
                return .success(list)
            } catch {
                return .failure(error)
            }
        }.value
        busy = false
        switch result {
        case .success(let list):
            items = list
            loaded = true
        case .failure(let err):
            message = GMText("Failed: ") + err.localizedDescription
        }
    }

    func setBadge(_ value: String, for bundleID: String) async {
        guard !busy else { return }
        busy = true
        let storeLog: (String) -> Void = { TweakLogStore.shared.log("[gm-badges] " + $0) }
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                try BadgeStore.shared.setBadge(value, for: bundleID, log: storeLog)
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value
        busy = false
        switch result {
        case .success:
            if let idx = items.firstIndex(where: { $0.bundleID == bundleID }) {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                items[idx].badge = (trimmed == "0") ? "" : trimmed
            }
            suggestRespring = true
            message = GMText("Badge updated. Refresh SpringBoard to apply (or force-restart if it doesn't update).")
        case .failure(let err):
            suggestRespring = false
            message = GMText("Failed: ") + err.localizedDescription
        }
    }

    func clearAll() async {
        guard !busy else { return }
        busy = true
        let storeLog: (String) -> Void = { TweakLogStore.shared.log("[gm-badges] " + $0) }
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                try BadgeStore.shared.clearAllBadges(log: storeLog)
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value
        busy = false
        switch result {
        case .success:
            for i in items.indices { items[i].badge = "" }
            suggestRespring = true
            message = GMText("All badges cleared. Refresh SpringBoard to apply (or force-restart if they don't clear).")
        case .failure(let err):
            suggestRespring = false
            message = GMText("Failed: ") + err.localizedDescription
        }
    }
}
