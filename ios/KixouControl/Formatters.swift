import Foundation

enum Fmt {
    static func number(_ value: Double?, digits: Int = 1, fallback: String = "--") -> String {
        guard let value, value.isFinite else { return fallback }
        return String(format: "%.\(digits)f", value)
    }

    static func int(_ value: Double?, fallback: String = "--") -> String {
        guard let value, value.isFinite else { return fallback }
        let rounded = value.rounded()
        // Int(Double) traps outside its range (e.g. a wild 1e30 JSON value).
        guard abs(rounded) < 9e15 else { return String(format: "%.0f", value) }
        return String(Int(rounded))
    }

    static func watts(_ value: Double?, digits: Int = 1) -> String {
        "\(number(value, digits: digits)) W"
    }

    static func celsius(_ value: Double?) -> String {
        "\(int(value)) °C"
    }

    static func percent(_ value: Double?, digits: Int = 0) -> String {
        "\(number(value, digits: digits)) %"
    }

    static func eur(_ value: Double?, digits: Int = 2) -> String {
        "\(number(value, digits: digits)) €"
    }

    static func kwh(_ value: Double?, digits: Int = 2) -> String {
        "\(number(value, digits: digits)) kWh"
    }

    static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    static func clock(_ timestamp: Double?) -> String {
        guard let timestamp else { return "--:--" }
        return time(Date(timeIntervalSince1970: timestamp))
    }

    static func bytes(_ value: Int?) -> String {
        guard let value else { return "--" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(value))
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension Bool {
    var onOff: String { self ? "ON" : "OFF" }
}
