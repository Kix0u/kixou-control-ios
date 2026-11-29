import Foundation
import UIKit
import UserNotifications

extension Notification.Name {
    /// Carries the hex APNs device token registered by the system.
    static let kixouPushToken = Notification.Name("kixou.push.token")
    /// Carries the error string when APNs registration fails.
    static let kixouPushTokenFailed = Notification.Name("kixou.push.token.failed")
}

/// Bridges the system notification callbacks to the SwiftUI app.
/// Watchdog and intruder alerts are mirrored locally while the app runs, and
/// the APNs device token is forwarded to `KixouAPI` for server-side push.
final class KixouAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        NotificationCenter.default.post(name: .kixouPushToken, object: token)
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NotificationCenter.default.post(name: .kixouPushTokenFailed, object: error.localizedDescription)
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
