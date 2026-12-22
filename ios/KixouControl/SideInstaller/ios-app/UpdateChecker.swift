import Foundation

/// Kixou Control's update banner used to compare this build against FrizzleM's
/// SideInstaller releases and offer that project's IPA, another app. Kixou
/// Control updates from its own rolling `ci-latest` release instead
/// (`CIUpdateChecker`, Settings › Update), so `check()` no longer asks GitHub
/// and the banner stays hidden. `version`, `isNewer` and `installPageURL` stay
/// for the release notes and links that still use them.
@MainActor
final class UpdateChecker: ObservableObject {

    /// Kixou Control's repository page, which the banners and About open.
    static let installPageURL = "https://github.com/Kix0u/kixou-control-ios"
    /// Kixou Control's own unsigned IPA from the rolling release, for the
    /// banner's other two ways should it ever show again: signed with the
    /// Apple ID's certificate, or installed in LiveContainer.
    static let releaseIPAURL =
        "https://github.com/Kix0u/kixou-control-ios/releases/download/ci-latest/KixouControl.ipa"

    /// The newest version GitHub advertises, once fetched.
    @Published private(set) var latestVersion: String?
    /// True once a newer version is found, until the banner is dismissed.
    @Published private(set) var showBanner = false

    /// This build's marketing version, e.g. "0.5.0".
    let currentVersion =
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"

    /// Kept for the Install screen's `.task`: Kixou Control has no upstream
    /// SideInstaller release to compare against (see `CIUpdateChecker`).
    func check() async {
        showBanner = false
    }

    /// "v1.5.3" → "1.5.3". Nil for an empty tag.
    nonisolated static func version(fromTag tag: String) -> String? {
        var v = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.first == "v" || v.first == "V" { v.removeFirst() }
        return v.isEmpty ? nil : v
    }

    /// Close the banner for this launch.
    func dismiss() { showBanner = false }

    /// Compare dotted versions numerically, so "0.10.0" > "0.9.0". Anything
    /// after a "-" (e.g. "-beta.1") is ignored.
    nonisolated static func isNewer(_ lhs: String, than rhs: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            let core = v.split(separator: "-", maxSplits: 1).first ?? ""
            return core.split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = parts(lhs)
        let b = parts(rhs)
        for i in 0..<max(a.count, b.count) {
            let l = i < a.count ? a[i] : 0
            let r = i < b.count ? b[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}


// MARK: - Builds published by GitHub Actions

/// Checks the rolling `ci-latest` pre-release that the iOS workflow republishes
/// after every green build of `main`, and points at its IPA so the app can
/// install it over this copy through the normal install pipeline.
@MainActor
final class CIUpdateChecker: ObservableObject {

    /// The pre-release the workflow keeps up to date.
    static let releaseRepo = "Kix0u/kixou-control-ios"
    static let releaseTag = "ci-latest"
    static let assetName = "KixouControl.ipa"
    static let releaseAPIURL =
        "https://api.github.com/repos/Kix0u/kixou-control-ios/releases/tags/ci-latest"

    enum Status: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String, build: Int, url: URL)
        case failed(String)
    }

    @Published private(set) var status: Status = .idle

    /// This build's version (e.g. "4.4") and build number (e.g. "33").
    let currentVersion =
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"
    let currentBuild =
        Int((Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "") ?? 0

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
        }
        let assets: [Asset]
        let body: String?
    }

    /// Asks GitHub for the rolling release; one fetch at a time.
    func check() async {
        guard status != .checking else { return }
        status = .checking
        guard let url = URL(string: Self.releaseAPIURL) else {
            status = .failed("Adresse GitHub invalide.")
            return
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        req.setValue("Control Center", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                status = .failed(code == 404
                    ? "Aucun build CI publié pour l'instant : le workflow GitHub Actions publiera l'IPA à son prochain passage sur main."
                    : "GitHub a répondu \(code). Réessayez plus tard.")
                return
            }
            let release = try JSONDecoder().decode(Release.self, from: data)
            guard let asset = release.assets.first(where: { $0.name == Self.assetName }),
                  let download = URL(string: asset.browser_download_url) else {
                status = .failed("La release \(Self.releaseTag) ne contient pas \(Self.assetName).")
                return
            }
            let info = Self.fields(in: release.body ?? "")
            guard let build = Int(info["build"] ?? "") else {
                status = .failed("Le numéro de build est illisible dans la release \(Self.releaseTag).")
                return
            }
            let version = info["version"] ?? currentVersion
            status = build > currentBuild
                ? .available(version: version, build: build, url: download)
                : .upToDate
        } catch {
            status = .failed("Impossible de joindre GitHub : \(error.localizedDescription)")
        }
    }

    /// Reads the `clé: valeur` lines the workflow writes in the release notes
    /// (`version: 4.4`, `build: 33`, `commit: …`).
    nonisolated static func fields(in body: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in body.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = String(parts[0]).trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if ["version", "build", "commit"].contains(key), !value.isEmpty { out[key] = value }
        }
        return out
    }
}
