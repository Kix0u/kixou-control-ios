import SwiftUI

@main
struct KixouControlApp: App {
    @UIApplicationDelegateAdaptor(KixouAppDelegate.self) private var appDelegate
    @StateObject private var api = KixouAPI()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(api)
                .preferredColorScheme(.dark)
        }
    }
}
