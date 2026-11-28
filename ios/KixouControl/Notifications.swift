import Foundation
import UIKit
import UserNotifications

/// Shows Kixou alerts as native iOS notifications while the app is running.
/// The backend only exposes browser Web Push (VAPID), so the app mirrors the
/// watchdog and intruder alerts locally instead of registering for APNs.
final class KixouAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

@MainActor
final class KixouNotifications {
    static let shared = KixouNotifications()

    private var authorized = false
    private var requested = false
    private var lastIdentifier: String?

    func requestAuthorization() {
        guard !requested else { return }
        requested = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, _ in
            Task { @MainActor in self?.authorized = granted }
        }
    }

    func alert(title: String, body: String, identifier: String) {
        guard authorized, identifier != lastIdentifier else { return }
        lastIdentifier = identifier

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        )
    }
}
