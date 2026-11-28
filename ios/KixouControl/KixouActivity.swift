import ActivityKit
import Foundation

/// Attributes shared between the app (which starts the activity) and the
/// widget extension (which renders it). Compiled into both targets.
struct KixouActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Moment où le PC s'éteindra.
        var deadline: Date
        /// Libellé affiché dans la Live Activity.
        var label: String
    }

    /// "shutdown" aujourd'hui, extensible (watchdog, upload…).
    var kind: String
}

/// Pilote la Live Activity « arrêt programmé » (Dynamic Island incluse).
enum KixouLiveActivity {
    static func startShutdown(deadline: Date) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        Task { @MainActor in
            await endAll()
            let attributes = KixouActivityAttributes(kind: "shutdown")
            let state = KixouActivityAttributes.ContentState(
                deadline: deadline,
                label: "Arrêt programmé"
            )
            let content = ActivityContent(state: state, staleDate: deadline)
            _ = try? Activity.request(attributes: attributes, content: content, pushType: nil)
        }
    }

    static func endShutdown() {
        Task { @MainActor in await endAll() }
    }

    private static func endAll() async {
        for activity in Activity<KixouActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
