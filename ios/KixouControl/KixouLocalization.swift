import Foundation
import SwiftUI

/// Langue de l'interface de l'application (Réglages › Langue).
enum KixouLanguage: String, CaseIterable, Identifiable {
    case fr
    case en

    var id: String { rawValue }

    /// Nom affiché dans le sélecteur, toujours dans la langue elle-même.
    var label: String { self == .fr ? "Français" : "English" }
}

/// Stocke la langue choisie ; partagée avec le widget via l'App Group quand il existe.
final class KixouLanguageStore: ObservableObject {
    static let shared = KixouLanguageStore()
    static let defaultsKey = "kixou_language"

    @Published var language: KixouLanguage {
        didSet { persist() }
    }

    private init() {
        if let raw = KixouLanguageStore.storedValue(), let stored = KixouLanguage(rawValue: raw) {
            language = stored
        } else {
            language = .fr
        }
    }

    var isEnglish: Bool { language == .en }

    private static func stores() -> [UserDefaults] {
        var list: [UserDefaults] = []
        if let group = UserDefaults(suiteName: KixouShared.appGroup) { list.append(group) }
        list.append(.standard)
        return list
    }

    private static func storedValue() -> String? {
        for store in stores() {
            if let value = store.string(forKey: defaultsKey) { return value }
        }
        return nil
    }

    private func persist() {
        for store in Self.stores() {
            store.set(language.rawValue, forKey: Self.defaultsKey)
        }
    }
}

/// Table anglaise : clés = texte français d'origine, valeurs = anglais.
/// Chargée depuis Resources/EnglishStrings.json, livré dans le bundle de l'app
/// (copie identique dans ios/KixouWidgets/Resources pour l'extension).
enum KixouEnglishStrings {
    static let map: [String: String] = {
        guard let url = Bundle.main.url(forResource: "EnglishStrings", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            return [:]
        }
        return parsed
    }()
}

/// Traduit un texte français vers l'anglais quand la langue de l'app est
/// English ; sinon renvoie le texte français. Les arguments remplissent les
/// marqueurs `%@` de la traduction (`String(format:)`).
func T(_ fr: String, _ args: CVarArg...) -> String {
    let translated = KixouLanguageStore.shared.isEnglish ? (KixouEnglishStrings.map[fr] ?? fr) : fr
    guard !args.isEmpty else { return translated }
    return String(format: translated, arguments: args)
}
