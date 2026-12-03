import Foundation
import UIKit
import UserNotifications

extension Notification.Name {
    /// Carries the hex APNs device token registered by the system.
    static let kixouPushToken = Notification.Name("kixou.push.token")
    /// Carries the error string when APNs registration fails.
    static let kixouPushTokenFailed = Notification.Name("kixou.push.token.failed")
    /// Carries a ``KixouNotificationRoute`` raw value when the user taps a
    /// notification (local or APNs). ContentView turns it into a deep link.
    static let kixouNotificationRoute = Notification.Name("kixou.notification.route")
}

/// Destinations reachable from a notification or a widget deep link.
enum KixouNotificationRoute: String, Identifiable {
    case screen
    case files
    case energy
    case system
    case night

    var id: String { rawValue }
}

/// Bridges the system notification callbacks to the SwiftUI app.
/// Watchdog and intruder alerts are mirrored locally while the app runs, and
/// the APNs device token is forwarded to `KixouAPI` for server-side push.
final class KixouAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "thermal", actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: "intruder", actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: "hotspot", actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: "boot", actions: [], intentIdentifiers: [])
        ])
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

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        if let route = info["route"] as? String {
            NotificationCenter.default.post(name: .kixouNotificationRoute, object: route)
        }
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

    func alert(title: String, body: String, identifier: String,
               category: String = "thermal",
               route: KixouNotificationRoute = .screen) {
        guard authorized, identifier != lastIdentifier else { return }
        lastIdentifier = identifier

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = category
        content.userInfo = ["route": route.rawValue]

        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        )
    }
}
