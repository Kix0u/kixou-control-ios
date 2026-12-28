import Foundation
import UserNotifications

// MARK: - Phase 5: RESTART (with restart notification)
//
// Tries the lockdown reboot first. If a transport ever throws
// `.unimplemented` (none currently does), the phase degrades HONESTLY:
// it schedules a real local notification telling the user to restart
// manually, and reports `.manualRestartNotified` — never
// `.deviceRebooted`.

enum RestartPhase {
    enum Result: Sendable {
        /// The device rebooted over lockdown. bootVerified=false does NOT
        /// mean bricked — only that it hasn't come back on the wire yet
        /// (still booting, or stuck on the Apple logo). Reported honestly.
        case deviceRebooted(bootVerified: Bool)
        /// No transport: a real local notification was scheduled asking
        /// the user to restart manually. `notificationScheduled` is false
        /// when notifications are denied — also reported honestly.
        case manualRestartNotified(notificationScheduled: Bool)
    }

    static func run(
        transport: DeviceTransport,
        progress: @Sendable (RestoreProgress) -> Void
    ) async throws -> Result {
        progress(RestoreProgress(phase: .restart, fraction: 0.10, message: T("Redémarrage de l'iPhone…")))
        do {
            try await transport.rebootDevice()
        } catch let error as RestoreError {
            // Only the missing-transport case degrades to manual.
            // Anything else is a real failure and propagates.
            guard case .unimplemented = error else { throw error }
            progress(RestoreProgress(phase: .restart, fraction: 0.50, message: T("Programmation du rappel de redémarrage…")))
            let scheduled = await scheduleRestartNotification()
            progress(RestoreProgress(
                phase: .restart,
                fraction: 1.0,
                message: scheduled ? T("Rappel de redémarrage programmé — redémarrez votre iPhone.")
                                   : T("Impossible de programmer le rappel (notifications refusées) — redémarrez votre iPhone manuellement.")
            ))
            return .manualRestartNotified(notificationScheduled: scheduled)
        }

        // The reboot kills this app too — we run ON the device we just
        // rebooted. Post-reboot polling from inside the rebooted device
        // is impossible (the process dies with the reboot), so there is
        // no wait here: the reboot command was accepted (the socket
        // dropped right after Restart), and the user reopens the app
        // after the device boots. bootVerified=false is honest here —
        // never a success claim, never a brick verdict.
        progress(RestoreProgress(
            phase: .restart,
            fraction: 1.0,
            message: T("Commande de redémarrage envoyée — l'app se ferme pendant le redémarrage. ") +
                     T("Rouvrez WorkSlop une fois l'iPhone rallumé ; la sauvegarde complète est conservée sur cet appareil.")
        ))
        return .deviceRebooted(bootVerified: false)
    }

    private static func scheduleRestartNotification() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else { return false }
        case .denied:
            return false
        default:
            break
        }

        let content = UNMutableNotificationContent()
        content.title = T("Redémarrez votre iPhone")
        content.body = T("WorkSlop a terminé d'appliquer les tweaks. Redémarrez maintenant pour que les changements prennent effet.")
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "workslop-restart-reminder",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        )
        do {
            try await center.add(request)
            return true
        } catch {
            return false
        }
    }
}
