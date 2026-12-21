import SwiftUI

// L'entrée du processus est main.swift : LiveContainer démarre d'abord (app
// invitée ou non), puis appelle KixouControlApp.main() pour l'interface.
struct KixouControlApp: App {
    @UIApplicationDelegateAdaptor(KixouAppDelegate.self) private var appDelegate
    @StateObject private var api = KixouAPI()

    init() {
        // Native iOS chrome: system navigation bars and controls, system tint.
        KixouAppearance.apply()
        // Side Installer: same launch work as SideInstallerApp.init().
        _ = SideInstallerRuntime.bootstrap
    }

    var body: some Scene {
        WindowGroup {
            KixouContentView()
                .environmentObject(api)
                // Side Installer: `sideinstaller://` links, imported IPAs and
                // pairing files, at the app level so they work from any tab.
                .onOpenURL { url in
                    SideInstallerRuntime.handle(url)
                }
        }
    }
}
