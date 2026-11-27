import SwiftUI

@main
struct KixouControlApp: App {
    @StateObject private var api = KixouAPI()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(api)
                .preferredColorScheme(.dark)
        }
    }
}
