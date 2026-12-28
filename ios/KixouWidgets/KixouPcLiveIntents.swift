import ActivityKit
import AppIntents
import Foundation

/// Runs one button of the "PC en direct" Live Activity, then pushes the PC's
/// answer back into the activity so the Dynamic Island refreshes even while
/// the app is in the background.
enum KixouPcIntentRunner {
    /// - Parameter optimistic: change applied on top of the fresh state for
    ///   actions the PC applies a moment later (night mode, profile).
    static func perform(
        optimistic: ((inout KixouPcActivityAttributes.ContentState) -> Void)? = nil,
        _ action: () async throws -> Void
    ) async {
        let before = Activity<KixouPcActivityAttributes>.activities.first?.content.state
        do {
            try await action()
            var next: KixouPcActivityAttributes.ContentState
            if let fresh = await freshState() {
                next = fresh
            } else if var fallback = before {
                fallback.connected = true
                next = fallback
            } else {
                return
            }
            optimistic?(&next)
            next.updatedAt = Date()
            await KixouPcLiveActivity.force(next)
        } catch {
            var failed = before ?? KixouPcActivityAttributes.ContentState.offline
            failed.connected = false
            failed.updatedAt = Date()
            await KixouPcLiveActivity.force(failed)
        }
    }

    /// Same `/api/telemetry` read as the Control Center widget, through the
    /// settings shared in the App Group.
    static func freshState() async -> KixouPcActivityAttributes.ContentState? {
        let host = KixouShared.host
        guard !host.isEmpty else { return nil }
        guard let snapshot = try? await KixouWidgetClient.fetch(
            host: host,
            port: KixouShared.port,
            token: KixouShared.token,
            useHTTPS: KixouShared.useHTTPS
        ) else { return nil }
        return KixouPcActivityAttributes.ContentState(
            connected: true,
            cpuUsage: snapshot.cpu?.totalUsagePct,
            gpuUsage: snapshot.gpu?.utilizationPct,
            cpuTemp: snapshot.cpu?.packageTempC,
            gpuTemp: snapshot.gpu?.coreTempC,
            watts: snapshot.power?.totalWallWatts,
            profile: snapshot.profile ?? "STOCK_GAMING",
            nightMode: snapshot.nightMode ?? false,
            updatedAt: Date(),
            ramUsage: snapshot.memory?.percent,
            audioMuted: snapshot.peripherals?.audioMuted,
            screenOff: snapshot.peripherals?.screenOff
        )
    }
}

/// "Nuit": toggles the PC's night mode from the Dynamic Island.
struct KixouPcNightModeIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { LocalizedStringResource(stringLiteral: T("Mode nuit")) }
    static var description = IntentDescription(LocalizedStringResource(stringLiteral: T("Active ou coupe le mode nuit du PC depuis la Dynamic Island.")))

    func perform() async throws -> some IntentResult {
        let current = Activity<KixouPcActivityAttributes>.activities.first?.content.state.nightMode ?? false
        let target = !current
        await KixouPcIntentRunner.perform(optimistic: { $0.nightMode = target }) {
            try await KixouControlClient.post("/api/night/toggle", body: ["enabled": target])
        }
        return .result()
    }
}

/// "Éco" / "Stock": switches the PC between an eco profile and STOCK_GAMING.
struct KixouPcProfileToggleIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { LocalizedStringResource(stringLiteral: T("Profil éco")) }
    static var description = IntentDescription(LocalizedStringResource(stringLiteral: T("Passe le PC en profil éco ou stock depuis la Dynamic Island.")))

    func perform() async throws -> some IntentResult {
        let current = Activity<KixouPcActivityAttributes>.activities.first?.content.state.profile ?? ""
        let target = current == "STOCK_GAMING" ? "ULTRA_ECO" : "STOCK_GAMING"
        await KixouPcIntentRunner.perform(optimistic: { $0.profile = target }) {
            try await KixouControlClient.post("/api/profile", body: ["profile": target])
        }
        return .result()
    }
}

/// "Son": mutes or unmutes the PC from the Dynamic Island.
struct KixouPcAudioIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { LocalizedStringResource(stringLiteral: T("Son du PC")) }
    static var description = IntentDescription(LocalizedStringResource(stringLiteral: T("Coupe ou rétablit le son du PC depuis la Dynamic Island.")))

    func perform() async throws -> some IntentResult {
        let current = Activity<KixouPcActivityAttributes>.activities.first?.content.state.audioMuted ?? false
        let target = !current
        await KixouPcIntentRunner.perform(optimistic: { $0.audioMuted = target }) {
            try await KixouControlClient.post("/api/peripherals/audio", body: ["enabled": target])
        }
        return .result()
    }
}

/// "Écran": turns the PC monitors off or back on from the Dynamic Island.
struct KixouPcScreenIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { LocalizedStringResource(stringLiteral: T("Écran du PC")) }
    static var description = IntentDescription(LocalizedStringResource(stringLiteral: T("Éteint ou rallume les écrans du PC depuis la Dynamic Island.")))

    func perform() async throws -> some IntentResult {
        let current = Activity<KixouPcActivityAttributes>.activities.first?.content.state.screenOff ?? false
        let target = !current
        await KixouPcIntentRunner.perform(optimistic: { $0.screenOff = target }) {
            try await KixouControlClient.post(target ? "/api/display/screen-off" : "/api/display/screen-on")
        }
        return .result()
    }
}

/// "Verrouiller": locks the Windows session from the Dynamic Island.
struct KixouPcLockIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { LocalizedStringResource(stringLiteral: T("Verrouiller le PC")) }
    static var description = IntentDescription(LocalizedStringResource(stringLiteral: T("Verrouille la session Windows depuis la Dynamic Island.")))

    func perform() async throws -> some IntentResult {
        await KixouPcIntentRunner.perform {
            try await KixouControlClient.post("/api/system/lock")
        }
        return .result()
    }
}

/// "Réessayer": reads the PC again while the Dynamic Island shows it offline.
struct KixouPcRefreshIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { LocalizedStringResource(stringLiteral: T("Réessayer")) }
    static var description = IntentDescription(LocalizedStringResource(stringLiteral: T("Relit l'état du PC depuis la Dynamic Island.")))

    func perform() async throws -> some IntentResult {
        if let fresh = await KixouPcIntentRunner.freshState() {
            await KixouPcLiveActivity.force(fresh)
        } else {
            var failed = Activity<KixouPcActivityAttributes>.activities.first?.content.state
                ?? KixouPcActivityAttributes.ContentState.offline
            failed.connected = false
            failed.updatedAt = Date()
            await KixouPcLiveActivity.force(failed)
        }
        return .result()
    }
}
