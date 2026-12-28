// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 huamidev (GestaltX)
// Adapted for Kixou Tweaks iOS: French labels, same MobileGestalt keys and ids.
// Public MobileGestalt key mappings cross-checked against MGKeys, Nugget and mond.
import Foundation

enum CapabilityCategory: String, CaseIterable, Identifiable, Hashable {
    case display = "Affichage"
    case device = "Appareil"
    case ipad = "iPad"
    case intelligence = "Intelligence"
    case advanced = "Avancé"

    var id: String { rawValue }

    /// Libellé affiché, traduit par T() (la rawValue reste stable : identifiant).
    var title: String {
        switch self {
        case .display: return T("Affichage")
        case .device: return T("Appareil")
        case .ipad: return "iPad"
        case .intelligence: return "Intelligence"
        case .advanced: return T("Avancé")
        }
    }

    var symbol: String {
        switch self {
        case .display: "display"
        case .device: "iphone"
        case .ipad: "ipad.landscape"
        case .intelligence: "sparkles"
        case .advanced: "wrench.and.screwdriver"
        }
    }

    var subtitle: String {
        switch self {
        case .display: T("Dynamic Island, Always-On et Liquid Glass")
        case .device: T("Charge, boutons et identité de l'appareil")
        case .ipad: T("Stage Manager et compatibilité iPad")
        case .intelligence: T("Région et capacités des modèles génératifs")
        case .advanced: T("Fonctions internes et recherche")
        }
    }
}

struct Capability: Identifiable {
    let id: String
    let category: CapabilityCategory
    let title: String
    let detail: String
    let keys: [String]
    var caution = false
    /// Valeurs par clé pour les presets qui n'écrivent pas un booléen 1
    /// (parallaxe à 0, compteur flipbook, SiriMode à 2…).
    var values: [String: Any]? = nil

    var availableChoices: [PresetChoice] {
        // Conserve le type de capacité Siri propre à l'appareil et permet de
        // récupérer les anciennes surcharges.
        id == "siriOnDevice" ? [.keep, .disable, .removeAdded] : PresetChoice.allCases
    }

    var requiresEnableConfirmation: Bool { id == "storage" }

    var effectHint: String {
        switch id {
        case "ai", "siriAIMode", "siriOnDevice", "audioIntelligence", "personalTranslator", "photosCleanUp",
             "handwritingSynthesis", "alwaysListeningSiri":
            T("Redémarrage requis. Apple Intelligence dépend aussi de l'appareil et de la région.")
        case "pencil":
            T("Redémarrez l'appareil puis rouvrez Réglages. Le matériel Apple Pencil reste nécessaire.")
        case "bootChime", "chargeLimit", "tapToWake", "cameraControl", "actionButton",
             "internal", "storage", "srd", "aodHighLuminance", "aodFlipbook", "aodFlipbookCount",
             "pwm", "displayPort", "collisionSOS", "internalSettings":
            T("Un redémarrage de l'appareil peut être nécessaire.")
        default:
            T("Faites un respring d'abord. Redémarrez l'appareil si le changement n'apparaît pas.")
        }
    }

    var enabled: Any {
        if id == "ipadApps" { return [1, 2] }
        return NSNumber(value: 1)
    }

    func apply(_ choice: PresetChoice, to document: inout GestaltDocument, restoringFrom snapshot: DocumentSnapshot) {
        guard choice != .keep, availableChoices.contains(choice) else { return }
        for key in keys {
            switch choice {
            case .keep: break
            case .enable: document.set(values?[key] ?? enabled, for: key)
            case .disable: document.set(snapshot.originalValue(for: key), for: key)
            case .removeAdded: document.set(nil, for: key)
            }
        }
        if id == "dynamicIsland", choice == .disable || choice == .removeAdded {
            restoreDynamicIslandLayout(in: &document, from: snapshot)
        }
    }

    func restoreDynamicIslandLayout(in document: inout GestaltDocument, from snapshot: DocumentSnapshot) {
        guard id == "dynamicIsland", var artwork = document.extra[GestaltKeys.artwork] as? [String: Any] else { return }
        let original = snapshot.originalValue(for: GestaltKeys.artwork)
        let originalArtwork = original as? [String: Any]
        // La mise en page et le nom du modèle partagent ce dictionnaire. On ne
        // restaure que le membre de mise en page pour garder les autres édits.
        artwork["ArtworkDeviceSubType"] = originalArtwork?["ArtworkDeviceSubType"]
        document.set(artwork.isEmpty && original == nil ? nil : artwork, for: GestaltKeys.artwork)
    }

    static var all: [Self] { [
        // MARK: Affichage
        .init(id: "dynamicIsland", category: .display, title: "Dynamic Island",
              detail: T("Active la capacité Dynamic Island alternative et sa mise en page."),
              keys: ["YlEtTtHlNesRBMal1CqRaA"]),
        .init(id: "aod", category: .display, title: "Always-On Display",
              detail: T("Le rendu dépend de la dalle. Peut augmenter la consommation et le risque de marquage."),
              keys: ["2OOJf1VhaM7NxfRok3HbWQ", "j8/Omm6s1lsmTDFsXjsBfA"], caution: true),
        .init(id: "aodVibrancy", category: .display, title: T("Vibrance AOD"),
              detail: T("Ajuste les capacités de rendu de l'Always-On Display."),
              keys: ["ykpu7qyhqFweVMKtxNylWA"]),
        .init(id: "aodHighLuminance", category: .display, title: T("AOD haute luminosité"),
              detail: T("Autorise l'Always-On Display à atteindre une luminosité plus élevée."),
              keys: ["7brdL5xrEUWnlF9C0kdg5A"]),
        .init(id: "aodFlipbook", category: .display, title: T("Flipbook Always-On"),
              detail: T("Active les widgets flipbook AOD sur l'écran verrouillé."),
              keys: ["aoJSd/MXk7M40NgXTM6x+g"]),
        .init(id: "aodFlipbookCount", category: .display, title: T("Nombre d'entrées flipbook AOD"),
              detail: T("Fixe le nombre d'entrées AOD autorisées. Expérimental ; la plage dépend de la version."),
              keys: ["qqrspu7CpuPdZwSDxNY+Fg"], caution: true,
              values: ["qqrspu7CpuPdZwSDxNY+Fg": NSNumber(value: 3)]),
        .init(id: "parallax", category: .display, title: T("Désactiver la parallaxe du fond d'écran"),
              detail: T("Empêche le fond d'écran de bouger avec les mouvements de l'appareil."),
              keys: ["UIParallaxCapability"], values: ["UIParallaxCapability": NSNumber(value: 0)]),
        .init(id: "hdrPhotoDisplay", category: .display, title: T("Affichage HDR des photos"),
              detail: T("Active le rendu HDR réel pour les photos."),
              keys: ["a1r7npIrhXsZ7SmKRKC1eA"]),
        .init(id: "pwm", category: .display, title: "Pulse Width Modulation",
              detail: T("Déclare le support PWM de l'écran. Le comportement réel dépend de la dalle."),
              keys: ["6IejgN+1Fmu5/QrZFOIeNw"], caution: true),
        .init(id: "displayPort", category: .display, title: T("Sortie DisplayPort"),
              detail: T("Déclare le support DisplayPort. Le matériel compatible reste nécessaire."),
              keys: ["CoWnN4xo783YGn4wLrUatA"], caution: true),
        .init(id: "liquidGlass", category: .display, title: T("Liquid Glass basse consommation"),
              detail: T("Utilise le rendu basse performance sur iOS 26 et plus."),
              keys: ["SAGvsp6O6kAQ4fEfDJpC4Q"]),

        // MARK: Appareil
        .init(id: "bootChime", category: .device, title: T("Carillon de démarrage et d'arrêt"),
              detail: T("Expose le son de démarrage et d'arrêt."), keys: ["QHxt+hGLaBPbQJbXiUJX3w"]),
        .init(id: "chargeLimit", category: .device, title: T("Limite de charge"),
              detail: T("Affiche les réglages de limite de charge. Le contrôle réel dépend du matériel."),
              keys: ["37NVydb//GP/GrhuTN+exg"]),
        .init(id: "tapToWake", category: .device, title: "Tap to Wake",
              detail: T("Expose le réveil par toucher là où il est masqué."),
              keys: ["yZf3GTRMGTuwSV/lD7Cagw"]),
        .init(id: "cameraControl", category: .device, title: "Camera Control",
              detail: T("Affiche les réglages Camera Control. N'ajoute pas de bouton physique."),
              keys: ["CwvKxM2cEogD3p+HYgaW0Q", "oOV1jhJbdV3AddkcCg0AEA"]),
        .init(id: "actionButton", category: .device, title: T("Bouton Action"),
              detail: T("Affiche la page des réglages du bouton Action."),
              keys: ["cT44WE1EohiwRzhsZ8xEsw"]),
        .init(id: "collisionSOS", category: .device, title: T("Détection de collision (SOS)"),
              detail: T("Affiche la détection de collision dans SOS. Le support matériel reste nécessaire."),
              keys: ["HCzWusHQwZDea6nNhaKndw"]),
        .init(id: "audioMix", category: .device, title: "Audio Mix",
              detail: T("Active Audio Mix pour les médias compatibles."),
              keys: ["aVL5GE3tx0LSCI/ErfrJGA"]),
        .init(id: "spatialFaceTimeAudio", category: .device, title: T("Audio spatial FaceTime"),
              detail: T("Active la lecture audio spatiale pour FaceTime."),
              keys: ["/EVOCjM/Nmb2roP5ebtEFA"]),

        // MARK: iPad
        .init(id: "pencil", category: .ipad, title: "Apple Pencil",
              detail: T("Expose les réglages Apple Pencil. Le support matériel reste nécessaire."),
              keys: ["yhHcB0iH0d1XzPO/CFd3ow"]),
        .init(id: "stageManager", category: .ipad, title: "Stage Manager",
              detail: T("Expose le support Stage Manager. La mise en page varie selon l'appareil."),
              keys: ["qeaj75wk3HF4DwQ8qbIi7g"], caution: true),
        .init(id: "ipadApps", category: .ipad, title: T("Compatibilité apps iPad"),
              detail: T("Autorise les types de compatibilité iPad sur iPhone."),
              keys: ["9MZ5AdH43csAUajl/dU+IQ"]),

        // MARK: Intelligence
        .init(id: "ai", category: .intelligence, title: T("Capacité Apple Intelligence"),
              detail: T("Active les modèles génératifs. La disponibilité dépend aussi du matériel, de la région et des services Apple."),
              keys: ["A62OafQ85EJAiiqKn4agtg"]),
        .init(id: "siriAIMode", category: .intelligence, title: T("Mode Siri AI"),
              detail: T("Fixe SiriMode à 2 sans simuler le matériel. Expérimental ; téléchargements et disponibilité non garantis."),
              keys: [GestaltKeys.siriMode], caution: true,
              values: [GestaltKeys.siriMode: NSNumber(value: 2)]),
        .init(id: "siriOnDevice", category: .intelligence, title: T("Siri sur l'appareil"),
              detail: T("Siri utilise une capacité propre à l'appareil. La modifier peut casser l'interface Siri d'Apple Intelligence. Gardez la valeur actuelle ou restaurez l'original enregistré."),
              keys: ["K/R1GfGfCkXvEhaPS2Vrng"], caution: true),
        .init(id: "audioIntelligence", category: .intelligence, title: T("Intelligence audio"),
              detail: T("Déclare la capacité d'intelligence audio d'iOS 27."),
              keys: ["rb2tKZxlj0Gm2tBmUQSLqQ"], caution: true),
        .init(id: "personalTranslator", category: .intelligence, title: T("Traducteur personnel"),
              detail: T("Déclare la capacité de traduction personnelle."),
              keys: ["M1n2sAqf33NAOgZRGxQYBA"], caution: true),
        .init(id: "photosCleanUp", category: .intelligence, title: T("Nettoyage Photos"),
              detail: T("Déclare la capacité de retouche (Clean Up) de Photos."),
              keys: ["XNCjqOupLM/S8fNyxRNQTA"], caution: true),
        .init(id: "handwritingSynthesis", category: .intelligence, title: T("Synthèse d'écriture"),
              detail: T("Déclare la capacité du modèle de synthèse d'écriture."),
              keys: ["YgYIIViDt1kgzyIsIV61vA"], caution: true),
        .init(id: "alwaysListeningSiri", category: .intelligence, title: T("Hey Siri en écoute permanente"),
              detail: T("Déclare le support de l'écoute permanente de Hey Siri."),
              keys: ["TusANsf9Lfe3P/9fIXXSrQ"], caution: true),

        // MARK: Avancé
        .init(id: "internal", category: .advanced, title: T("Fonctions internes Apple"),
              detail: T("Expose les menus internes. Certains services système peuvent changer de comportement."),
              keys: ["EqrsVvjcYDdxHBiQmGhAWw"], caution: true),
        .init(id: "storage", category: .advanced, title: "Internal Build",
              detail: T("Change l'indicateur InternalBuild de tout le système, pas seulement les infos de stockage. Certains services peuvent changer. Restaurer remet la valeur d'origine enregistrée."),
              keys: ["LBJfwOEzExRxzlAnSuI7eg"], caution: true),
        .init(id: "srd", category: .advanced, title: "Security Research Device",
              detail: T("Change l'indicateur SRD. Ne transformez pas l'appareil en vrai SRD Apple."),
              keys: ["XYlJKKkj2hztRP1NWWnhlw"], caution: true),
        .init(id: "internalSettings", category: .advanced, title: T("Bundle de réglages interne"),
              detail: T("Expose le bundle de réglages interne d'Apple. Certains services peuvent changer."),
              keys: ["Oji6HRoPi7rH7HPdWVakuw"], caution: true),
    ] }
}

enum PresetChoice: Int, CaseIterable, Identifiable {
    case keep, enable, disable, removeAdded
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .keep: "Conserver"
        case .enable: T("Activer")
        case .disable: T("Désactiver (original)")
        case .removeAdded: T("Retirer les champs ajoutés")
        }
    }
}

struct RegionPreset: Identifiable {
    let id: String
    let title: String
    let code: String
    let info: String
    static var all: [Self] { [
        .init(id: "keep", title: T("Conserver"), code: "", info: ""),
        .init(id: "US", title: T("États-Unis"), code: "LL", info: "LL/A"),
        .init(id: "HK", title: "Hong Kong", code: "ZA", info: "ZA/A"),
        .init(id: "JP", title: T("Japon"), code: "J", info: "J/A"),
        .init(id: "CN", title: T("Chine (continentale)"), code: "CH", info: "CH/A"),
        .init(id: "TW", title: T("Taïwan"), code: "TA", info: "TA/A"),
        .init(id: "UK", title: T("Royaume-Uni"), code: "B", info: "B/A"),
        .init(id: "CA", title: "Canada", code: "C", info: "C/A")
    ] }
}

struct ModelPreset: Identifiable {
    static var restoration: Capability {
        Capability(id: "modelNumber", category: .intelligence, title: T("Numéro de modèle"),
                                        detail: "", keys: [GestaltKeys.modelNumber])
    }
    let id: String
    let title: String
    let value: String
    static var all: [Self] { [
        .init(id: "keep", title: T("Conserver"), value: ""),
        .init(id: "A3472", title: T("A3472 — 18 Pro · États-Unis"), value: "A3472"),
        .init(id: "A3713", title: T("A3713 — 18 Pro · Canada / Japon"), value: "A3713"),
        .init(id: "A3714", title: T("A3714 — 18 Pro · Autres régions"), value: "A3714"),
        .init(id: "A3715", title: T("A3715 — 18 Pro · Chine continentale"), value: "A3715"),
        .init(id: "A3473", title: T("A3473 — 18 Pro Max · États-Unis"), value: "A3473"),
        .init(id: "A3716", title: T("A3716 — 18 Pro Max · Canada / Japon"), value: "A3716"),
        .init(id: "A3717", title: T("A3717 — 18 Pro Max · Autres régions"), value: "A3717"),
        .init(id: "A3718", title: T("A3718 — 18 Pro Max · Chine continentale"), value: "A3718"),
        .init(id: "A3260", title: T("A3260 — Air · États-Unis / Canada"), value: "A3260"),
        .init(id: "A3516", title: T("A3516 — Air · Japon"), value: "A3516"),
        .init(id: "A3517", title: T("A3517 — Air · Autres régions"), value: "A3517"),
        .init(id: "A3518", title: T("A3518 — Air · Chine continentale"), value: "A3518")
    ] }
}

struct FieldDraft: Identifiable {
    let id = UUID()
    var originalKey: String?
    var key = ""
    var kind = PlistValueKind.string
    var text = ""
    private let originalValue: Any?
    private let originalText: String?

    init(originalKey: String? = nil, key: String = "", kind: PlistValueKind = .string,
         text: String = "", originalValue: Any? = nil) {
        self.originalKey = originalKey; self.key = key; self.kind = kind; self.text = text
        self.originalValue = originalValue
        self.originalText = originalValue == nil ? nil : text
    }

    func parsedValue() throws -> Any {
        // Les formats texte peuvent perdre en précision (dates imbriquées dans
        // un tableau ou dictionnaire XML). Un édit sans changement ou un
        // renommage garde la valeur exacte qui a rempli l'éditeur.
        if let originalValue, kind == PlistValueKind.detect(originalValue),
           text == originalText {
            return originalValue
        }
        return try kind.parse(text)
    }
}
