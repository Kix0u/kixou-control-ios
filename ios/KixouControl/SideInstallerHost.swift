import SwiftUI

/// Side Installer tab: the app copied verbatim from FrizzleM/SideInstaller
/// (`SideInstaller/ios-app`, `SideInstaller/rust-core`), run inside Kixou.
///
/// `SideInstallerApp.swift` stays in the repo as the exact upstream copy but
/// is left out of the build because it declares the app's `@main`. This file
/// does the same launch work and gives the app root to the Side Installer tab.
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

    /// Handles `sideinstaller://` links and the files SideInstaller opens.
    /// Kixou's own documents (.tendies, .batter, .passthm) are left alone.
    static func handle(_ url: URL) {
        guard url.isFileURL else {
            Engine.shared.receiveLink(url)
            return
        }
        let ext = url.pathExtension.lowercased()
        if ["mobiledevicepairing", "plist"].contains(ext) {
            // `.mobiledevicepairing`/`.plist` are pairing files.
            Task { await Engine.shared.importPairingFile(from: url) }
        } else if ext == "ipa" {
            Engine.shared.installSource = .custom
            Task { await Engine.shared.importCustomIPA(from: url) }
        }
    }
}

/// The Side Installer tab: SideInstaller's setup gate (terms, source, Apple
/// ID) and its `RootView`, with the same environment `SideInstallerApp` gives
/// them.
@MainActor
struct SideInstallerRootView: View {
    @State private var engine = Engine.shared
    // Checks GitHub for a newer release and drives the update banner.
    @StateObject private var updateChecker = UpdateChecker()
    // Held here so every screen redraws when the language setting changes.
    @StateObject private var localizer = Localizer.shared
    // The saved Apple IDs, shared by every screen that signs in.
    @StateObject private var accounts = AccountStore.shared
    /// False until the TOS is accepted on the first setup page.
    @AppStorage(SetupView.acceptedTermsKey) private var hasAcceptedTOS = false
    /// False until account setup is completed or skipped. Never reset, even if
    /// all accounts are removed later.
    @AppStorage("hasCompletedAccountSetup") private var hasCompletedAccountSetup = false

    var body: some View {
        ZStack {
            if hasAcceptedTOS && hasCompletedAccountSetup {
                RootView()
                    .environment(engine)
                    .environmentObject(updateChecker)
                    .environmentObject(localizer)
                    .environmentObject(accounts)
                    .task { await updateChecker.check() }
                    .transition(.opacity)
            } else {
                // The terms, the sideinstaller.net question and the Apple ID,
                // a page each; the pages move among themselves.
                SetupView()
                    .environmentObject(localizer)
                    .environmentObject(accounts)
                    // Zoom past the camera while the app fades in beneath.
                    .transition(.asymmetric(
                        insertion: .identity,
                        removal: .opacity.combined(with: .scale(scale: 1.06))))
                    .zIndex(1)
            }
        }
        .animation(.smooth(duration: 0.5), value: hasCompletedAccountSetup)
        // Every switch in the app clicks on and off.
        .toggleStyle(SoundingToggleStyle())
    }
}
