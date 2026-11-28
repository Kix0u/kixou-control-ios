import Foundation

/// Settings shared with the widget extension through the App Group.
///
/// Sideloaded builds without the App Group entitlement fall back to a private
/// store, so the widget also accepts an explicit address/token in its own
/// configuration sheet.
enum KixouShared {
    static let appGroup = "group.com.kixou.control"

    static let defaults: UserDefaults = UserDefaults(suiteName: appGroup) ?? .standard

    static var host: String { defaults.string(forKey: "host") ?? "" }
    static var port: String { defaults.string(forKey: "port") ?? "8080" }
    static var token: String { defaults.string(forKey: "token") ?? "" }
    static var useHTTPS: Bool { defaults.bool(forKey: "https") }

    static func save(host: String, port: String, token: String, useHTTPS: Bool) {
        defaults.set(host, forKey: "host")
        defaults.set(port, forKey: "port")
        defaults.set(token, forKey: "token")
        defaults.set(useHTTPS, forKey: "https")
    }

    static func baseURL(host: String, port: String, useHTTPS: Bool) -> String {
        "\(useHTTPS ? "https" : "http")://\(host):\(port)"
    }
}
