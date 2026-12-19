import SwiftUI

@main
struct KixouControlApp: App {
    @UIApplicationDelegateAdaptor(KixouAppDelegate.self) private var appDelegate
    @StateObject private var api = KixouAPI()

    init() {
        // Native iOS chrome: system navigation bars and controls, system tint.
        KixouAppearance.apply()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(api)
        }
    }
}
