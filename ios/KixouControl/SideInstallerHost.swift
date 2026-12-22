import SwiftUI

/// Side Installer side of Kixou: the backend copied verbatim from
/// FrizzleM/SideInstaller (`SideInstaller/ios-app`, `SideInstaller/rust-core`)
/// with Kixou's own screens on top (`SideInstallerUI.swift`,
/// `SideInstallerToolsUI.swift`).
///
/// `SideInstallerApp.swift` stays in the repo as the exact upstream copy but
/// is left out of the build because it declares the app's `@main`. This file
/// does the same launch work and handles the links and files Side Installer
/// opens.
@MainActor
enum SideInstallerRuntime {
    /// SideInstaller's launch work, run once when Kixou starts.
    static let bootstrap: Void = {
        // A pairing code still up from a run that was killed means nothing now.
        PairingLiveActivity.shared.endLeftovers()
        PairingNotification.shared.reset()
        // So is an install's progress.
        InstallActivity.shared.endLeftovers()
        // iOS hands over the last crash's diagnostic now, for Report a problem.
        CrashDiagnostics.shared.start()
        // Drawn now so the first tap already has its sound.
        SoundEffects.prepare()
    }()

    /// Handles `sideinstaller://` links and the files Side Installer opens.
    /// Kixou's own documents (.tendies, .batter, .passthm) are left alone.
    static func handle(_ url: URL) {
        guard url.isFileURL else {
            Engine.shared.receiveLink(url)
            return
        }
        let ext = url.pathExtension.lowercased()
        if ["mobiledevicepairing", "mobiledevicepair", "plist", "xml"].contains(ext) {
            // Pairing files (`UTType.pairingFileTypes`, like the auto-import).
            Task { await Engine.shared.importPairingFile(from: url) }
        } else if ext == "ipa" {
            Engine.shared.installSource = .custom
            Task { await Engine.shared.importCustomIPA(from: url) }
        }
    }
}
