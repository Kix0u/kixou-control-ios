import AppIntents
import Foundation
import SwiftUI
import WidgetKit

// MARK: - Client

enum KixouControlError: LocalizedError {
    case notPaired
    case badURL
    case invalidResponse
    case unauthorized
    case server(String)

    var errorDescription: String? {
        switch self {
        case .notPaired:
            return T("Ouvre Control Center et appaire l'app (adresse + jeton).")
        case .badURL:
            return T("Adresse du PC invalide.")
        case .invalidResponse:
            return T("Réponse du PC illisible.")
        case .unauthorized:
            return T("Jeton d'accès invalide : ré-appaire l'app.")
        case .server(let message):
            return message
        }
    }
}

/// Minimal client used by the Control Center controls. It reads the shared
/// App Group settings (written by the app) instead of the Keychain, because an
/// extension cannot read the app's keychain items without an extra entitlement.
enum KixouControlClient {
    private static func url(_ path: String) throws -> URL {
        let host = KixouShared.host
        guard !host.isEmpty else { throw KixouControlError.notPaired }
        let base = KixouShared.baseURL(host: host, port: KixouShared.port,
                                       useHTTPS: KixouShared.useHTTPS)
        guard let url = URL(string: base + path) else { throw KixouControlError.badURL }
        return url
    }

    static func get(_ path: String) async throws -> Data {
        var request = URLRequest(url: try url(path))
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        applyToken(to: &request)
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(data: data, response: response)
        return data
    }

    static func post(_ path: String, body: [String: Any] = [:]) async throws {
        var request = URLRequest(url: try url(path))
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        applyToken(to: &request)
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(data: data, response: response)
    }

    private static func applyToken(to request: inout URLRequest) {
        let token = KixouShared.token
        if !token.isEmpty {
            request.setValue(token, forHTTPHeaderField: "X-Kixou-Token")
        }
    }

    private static func validate(data: Data, response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            throw KixouControlError.invalidResponse
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw KixouControlError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            throw KixouControlError.server(object?["error"] as? String ?? "HTTP \(http.statusCode)")
        }
    }
}

// MARK: - Intents

struct KixouLockControlIntent: AppIntent {
    static var title: LocalizedStringResource { LocalizedStringResource(stringLiteral: T("Verrouiller le PC")) }
    static var description = IntentDescription(LocalizedStringResource(stringLiteral: T("Verrouille la session Windows du PC.")))

    func perform() async throws -> some IntentResult {
        try await KixouControlClient.post("/api/system/lock")
        return .result()
    }
}

struct KixouNightModeControlIntent: SetValueIntent {
    static var title: LocalizedStringResource { LocalizedStringResource(stringLiteral: T("Mode nuit")) }
    static var description = IntentDescription(LocalizedStringResource(stringLiteral: T("Active ou coupe le mode nuit du PC.")))

    @Parameter(title: LocalizedStringResource(stringLiteral: T("Activer")))
    var value: Bool

    init() {}

    func perform() async throws -> some IntentResult {
        // The backend expects `enabled` (see ToggleRequest in web_dashboard.py).
        try await KixouControlClient.post("/api/night/toggle", body: ["enabled": value])
        return .result()
    }
}

struct KixouEcoControlIntent: AppIntent {
    static var title: LocalizedStringResource { LocalizedStringResource(stringLiteral: T("Profil éco")) }
    static var description = IntentDescription(LocalizedStringResource(stringLiteral: T("Applique le profil ULTRA_ECO au PC.")))

    func perform() async throws -> some IntentResult {
        try await KixouControlClient.post("/api/profile", body: ["profile": "ULTRA_ECO"])
        return .result()
    }
}

/// Reads the real night-mode state so the toggle shows the PC's current value.
struct KixouNightValueProvider: ControlValueProvider {
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool {
        let data = try await KixouControlClient.get("/api/night/status")
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return object?["is_night_mode"] as? Bool ?? false
    }
}

// MARK: - Audio / RGB

struct KixouAudioControlIntent: SetValueIntent {
    static var title: LocalizedStringResource { LocalizedStringResource(stringLiteral: T("Son du PC")) }
    static var description = IntentDescription(LocalizedStringResource(stringLiteral: T("Active ou coupe le son du PC.")))

    @Parameter(title: LocalizedStringResource(stringLiteral: T("Son activé")))
    var value: Bool

    init() {}

    func perform() async throws -> some IntentResult {
        // The backend flag is `muted`, so the control value is inverted.
        try await KixouControlClient.post("/api/peripherals/audio", body: ["enabled": !value])
        return .result()
    }
}

struct KixouAudioValueProvider: ControlValueProvider {
    var previewValue: Bool { true }

    func currentValue() async throws -> Bool {
        let data = try await KixouControlClient.get("/api/telemetry")
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let peripherals = object?["peripherals"] as? [String: Any]
        return !(peripherals?["audio_muted"] as? Bool ?? false)
    }
}

struct KixouRgbControlIntent: SetValueIntent {
    static var title: LocalizedStringResource { LocalizedStringResource(stringLiteral: T("RGB du PC")) }
    static var description = IntentDescription(LocalizedStringResource(stringLiteral: T("Active ou coupe le RGB du PC.")))

    @Parameter(title: LocalizedStringResource(stringLiteral: T("RGB activé")))
    var value: Bool

    init() {}

    func perform() async throws -> some IntentResult {
        try await KixouControlClient.post("/api/peripherals/rgb-blackout", body: ["enabled": !value])
        return .result()
    }
}

struct KixouRgbValueProvider: ControlValueProvider {
    var previewValue: Bool { true }

    func currentValue() async throws -> Bool {
        let data = try await KixouControlClient.get("/api/telemetry")
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let peripherals = object?["peripherals"] as? [String: Any]
        return !(peripherals?["rgb_blackout"] as? Bool ?? false)
    }
}

// MARK: - Controls

struct KixouLockControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "KixouLockControl") {
            ControlWidgetButton(action: KixouLockControlIntent()) {
                Label(T("Verrouiller"), systemImage: "lock.fill")
            }
        }
        .displayName(LocalizedStringResource(stringLiteral: T("Verrouiller le PC")))
        .description(LocalizedStringResource(stringLiteral: T("Verrouille la session Windows.")))
    }
}

struct KixouNightModeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(
            kind: "KixouNightModeControl",
            provider: KixouNightValueProvider()
        ) { isOn in
            ControlWidgetToggle(isOn: isOn, action: KixouNightModeControlIntent()) {
                Label(T("Mode nuit"), systemImage: "moon.fill")
            }
        }
        .displayName(LocalizedStringResource(stringLiteral: T("Mode nuit")))
        .description(LocalizedStringResource(stringLiteral: T("Active ou coupe le mode nuit du PC.")))
    }
}

struct KixouAudioControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(
            kind: "KixouAudioControl",
            provider: KixouAudioValueProvider()
        ) { isOn in
            ControlWidgetToggle(isOn: isOn, action: KixouAudioControlIntent()) {
                Label(T("Son du PC"), systemImage: "speaker.wave.2.fill")
            }
        }
        .displayName(LocalizedStringResource(stringLiteral: T("Son du PC")))
        .description(LocalizedStringResource(stringLiteral: T("Active ou coupe le son du PC.")))
    }
}

struct KixouRgbControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(
            kind: "KixouRgbControl",
            provider: KixouRgbValueProvider()
        ) { isOn in
            ControlWidgetToggle(isOn: isOn, action: KixouRgbControlIntent()) {
                Label(T("RGB du PC"), systemImage: "lightspectrum.horizontal")
            }
        }
        .displayName(LocalizedStringResource(stringLiteral: T("RGB du PC")))
        .description(LocalizedStringResource(stringLiteral: T("Active ou coupe le RGB du PC.")))
    }
}

struct KixouEcoControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "KixouEcoControl") {
            ControlWidgetButton(action: KixouEcoControlIntent()) {
                Label(T("Profil éco"), systemImage: "leaf.fill")
            }
        }
        .displayName(LocalizedStringResource(stringLiteral: T("Profil éco")))
        .description(LocalizedStringResource(stringLiteral: T("Applique le profil ULTRA_ECO au PC.")))
    }
}

// MARK: - Scenes

struct KixouSceneControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "KixouSceneControl") {
            ControlWidgetButton(action: KixouSceneIntent(sceneID: "focus")) {
                Label(T("Scène Focus"), systemImage: "brain.head.profile")
            }
        }
        .displayName(LocalizedStringResource(stringLiteral: T("Scène Focus")))
        .description(LocalizedStringResource(stringLiteral: T("Applique la scène Focus (profil LIGHT-ECO, RGB coupé).")))
    }
}
