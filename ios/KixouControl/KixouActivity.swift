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
        /// Dernier échec du bouton « Annuler » ; nil sinon.
        var cancelError: String? = nil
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
                label: T("Arrêt programmé")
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

// MARK: - "PC en direct" (Dynamic Island)

/// Attributes of the "PC en direct" Live Activity: the PC's live numbers in
/// the Dynamic Island and on the Lock Screen, with quick actions.
///
/// Compiled into the app, which starts and updates it (`KixouPcLiveActivity`),
/// and into the widget extension, which draws it and runs its buttons.
struct KixouPcActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// False when the last call to the PC failed.
        var connected: Bool
        var cpuUsage: Double?
        var gpuUsage: Double?
        var cpuTemp: Double?
        var gpuTemp: Double?
        var watts: Double?
        /// `STOCK_GAMING`, `LIGHT_ECO`, `ULTRA_ECO` or `SUPREME_ECO`.
        var profile: String
        var nightMode: Bool
        /// When the state was read, so old data is easy to spot.
        var updatedAt: Date
        /// RAM use in percent; nil on an older activity state.
        var ramUsage: Double? = nil
        /// True when the PC sound is muted.
        var audioMuted: Bool? = nil
        /// True when the PC monitors are off.
        var screenOff: Bool? = nil

        static let offline = ContentState(
            connected: false, cpuUsage: nil, gpuUsage: nil, cpuTemp: nil,
            gpuTemp: nil, watts: nil, profile: "STOCK_GAMING", nightMode: false,
            updatedAt: .distantPast
        )
    }
}

/// Drives the "PC en direct" Live Activity from the app. Updates are
/// throttled so one-second telemetry ticks don't flood ActivityKit.
@MainActor
enum KixouPcLiveActivity {
    /// Where the user's on/off choice is remembered, in `UserDefaults.standard`.
    static let enabledKey = "kixou_live_activity"

    private static let minInterval: TimeInterval = 2
    private static var lastPush = Date.distantPast
    private static var pending: KixouPcActivityAttributes.ContentState?
    private static var flushTask: Task<Void, Never>?

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    static var isActive: Bool { !Activity<KixouPcActivityAttributes>.activities.isEmpty }

    /// Starts the activity, or updates it when one already runs, right away.
    static func start(_ state: KixouPcActivityAttributes.ContentState) {
        pending = state
        flushTask?.cancel()
        flushTask = Task { await push(forceStart: true) }
    }

    /// Updates the running activity, at most once every two seconds. The
    /// latest state always wins.
    static func sync(_ state: KixouPcActivityAttributes.ContentState) {
        guard isEnabled, isActive else { return }
        pending = state
        guard flushTask == nil else { return }
        schedule(after: max(0, minInterval - Date().timeIntervalSince(lastPush)))
    }

    /// Called by the Live Activity's buttons: pushes their answer at once,
    /// even while a throttled update is still waiting.
    static func force(_ state: KixouPcActivityAttributes.ContentState) {
        pending = state
        flushTask?.cancel()
        flushTask = Task { await push(forceStart: false) }
    }

    /// Removes the activity and forgets pending updates.
    static func end() {
        flushTask?.cancel()
        flushTask = nil
        pending = nil
        lastPush = .distantPast
        Task {
            for activity in Activity<KixouPcActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    private static func schedule(after delay: TimeInterval) {
        flushTask = Task {
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard !Task.isCancelled else { return }
            await push(forceStart: false)
        }
    }

    private static func push(forceStart: Bool) async {
        guard let state = pending else {
            flushTask = nil
            return
        }
        pending = nil
        lastPush = Date()
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(15))
        if let activity = Activity<KixouPcActivityAttributes>.activities.first {
            await activity.update(content)
        } else if forceStart, ActivityAuthorizationInfo().areActivitiesEnabled {
            _ = try? Activity.request(attributes: KixouPcActivityAttributes(),
                                      content: content, pushType: nil)
        }
        flushTask = nil
        // A newer state arrived while this one was being pushed.
        if pending != nil {
            schedule(after: max(0, minInterval - Date().timeIntervalSince(lastPush)))
        }
    }
}
