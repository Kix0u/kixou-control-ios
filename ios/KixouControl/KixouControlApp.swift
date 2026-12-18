import SwiftUI

@main
struct KixouControlApp: App {
    @UIApplicationDelegateAdaptor(KixouAppDelegate.self) private var appDelegate
    @StateObject private var api = KixouAPI()

    init() {
        // Aurora chrome: transparent navigation bars over the aurora backdrop,
        // amber glass segmented controls. Applied once at launch.
        KixouAppearance.apply()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(api)
                .preferredColorScheme(.dark)
        }
    }
}
