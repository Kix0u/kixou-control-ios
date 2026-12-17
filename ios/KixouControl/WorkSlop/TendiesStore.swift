import Foundation

// MARK: - Tendies store (PosterBoard imports)

/// Files imported for PosterBoard: `.tendies` wallpapers and `.batter`
/// templates. They stay in the app's Documents folder and ride the next
/// restore payload (PayloadBuilder reads `Tendies` / `Templates` here).
///
/// Ported verbatim from WorkSlop Mobile (`PosterBoardFilesView.swift`).
enum TendiesStore {
    static func dir(kind: String) -> URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(kind, isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func list(kind: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: dir(kind: kind).path))?.sorted() ?? []
    }

    static func save(url: URL, kind: String) -> Bool {
        // No import-time cap: the desktop caps .tendies at 5 per
        // restore, at apply time - imports are never refused,
        // and templates are not capped at all.
        let dest = dir(kind: kind).appendingPathComponent(url.lastPathComponent)
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: url, to: dest)
            return true
        } catch {
            return false
        }
    }

    static func delete(named name: String, kind: String) {
        try? FileManager.default.removeItem(at: dir(kind: kind).appendingPathComponent(name))
    }
}
