import SwiftUI
import UniformTypeIdentifiers

// MARK: - File types

extension UTType {
    /// AirFlit passcode theme (ZIP with per-digit PNGs), declared in Info.plist.
    static var passthmFile: UTType { UTType("com.kixou.control.passthm") ?? .zip }
    /// PosterBoard wallpaper package.
    static var tendiesFile: UTType { UTType(filenameExtension: "tendies") ?? .data }
    /// PosterBoard template package.
    static var batterFile: UTType { UTType(filenameExtension: "batter") ?? .data }
}

// MARK: - Catalog (Kixou DA, French)

/// One WorkSlop group as shown in the hub. The id matches the WorkSlop
/// routing (`custom-icons` and `airflit` open their own screens); the
/// other groups list `FeatureCatalog` features for `catalogSection`.
struct WorkSlopGroup: Identifiable, Hashable {
    let id: String
    let title: String
    let icon: String
    let catalogSection: String
    let blurb: String
    let footer: String
}

enum WorkSlopCatalog {
    static let groups: [WorkSlopGroup] = [
        WorkSlopGroup(
            id: "liquid-glass",
            title: "Liquid Glass",
            icon: "sparkles",
            catalogSection: "Liquid Glass",
            blurb: "Effets de verre de l'interface : lisibilité, dock, widgets, réfraction.",
            footer: "Restauration partielle sur iOS 26, sauvegarde complète → modifier → restaurer sur iOS 27 — le même découpage que le bureau."),
        WorkSlopGroup(
            id: "springboard",
            title: "SpringBoard",
            icon: "square.grid.2x2",
            catalogSection: "SpringBoard",
            blurb: "Comportement du bureau : verrouillage, luminosité, alertes, parallaxe.",
            footer: "Restauration partielle : seuls les fichiers choisis sont envoyés, sans effacement."),
        WorkSlopGroup(
            id: "daemons",
            title: "Daemons",
            icon: "gearshape.2",
            catalogSection: "Daemons",
            blurb: "Services d'arrière-plan désactivables : télémétrie, OTA, analytique, synchronisation.",
            footer: "Les bascules de daemons écrivent la même liste « disabled » que gère le bureau."),
        WorkSlopGroup(
            id: "recommended",
            title: "Recommandés",
            icon: "star",
            catalogSection: "Recommended",
            blurb: "Le lot analytique « Recommandé » du bureau, en interrupteurs séparés.",
            footer: "Lot du bureau : analyse, suivi et journalisation regroupés."),
        WorkSlopGroup(
            id: "internal",
            title: "Apple Internal",
            icon: "hammer",
            catalogSection: "Internal Options",
            blurb: "Options internes d'Apple : version dans la barre d'état, RTL/LTR, thermique, icônes cachées.",
            footer: "Options internes : elles écrivent des clés de préférences documentées par le bureau."),
        WorkSlopGroup(
            id: "posterboard",
            title: "PosterBoard",
            icon: "rectangle.on.rectangle",
            catalogSection: "PosterBoard",
            blurb: "Fonds d'écran et diaporamas : fichiers .tendies et modèles .batter.",
            footer: "Jusqu'à 5 fichiers .tendies par application (limite du bureau)."),
        WorkSlopGroup(
            id: "custom-icons",
            title: "Icônes personnalisées",
            icon: "app.dashed",
            catalogSection: "Custom Icons",
            blurb: "Tes propres icônes d'apps et la galerie iOS 18 (Light, Dark, Tinted).",
            footer: "Les icônes préparées sont écrites comme web clips par le même payload que les thèmes d'icônes du bureau."),
        WorkSlopGroup(
            id: "airflit",
            title: "AirFlit",
            icon: "creditcard",
            catalogSection: "",
            blurb: "Thèmes de code d'accès (.passthm) et images de carte Wallet, méthode AirCard.",
            footer: "iOS 18.0 – 27.2 bêta 2 uniquement : au-delà, Apple a corrigé la faille utilisée."),
    ]

    static func group(_ id: String) -> WorkSlopGroup {
        groups.first(where: { $0.id == id }) ?? groups[0]
    }

    /// How many items a row shows as its badge.
    static func count(for group: WorkSlopGroup, stagedIcons: Int) -> Int {
        switch group.id {
        case "custom-icons":
            return IOS18IconCatalog.tintedIcons.count + max(0, stagedIcons)
        case "airflit":
            return 2
        default:
            return FeatureCatalog.features(in: group.catalogSection).count
        }
    }
}

// MARK: - French wording helpers

enum WorkSlopText {
    static let lockedGate = "Verrouillé : importe le fichier d'appairage (.plist) et démarre le tunnel VPN (LocalDevVPN) pour activer et appliquer les tweaks."

    static func routeLabel(_ feature: Feature) -> String {
        switch feature.route {
        case .fullBackup:
            return "Sauvegarde complète → modifier → restaurer (méthode iOS 27)."
        case .partialRestore:
            if feature.reachesIOS27 {
                return "Restauration partielle — max iOS 26. Sur iOS 27, passe par sauvegarde complète → modifier → restaurer."
            }
            return "Restauration partielle — max iOS 26."
        }
    }

    static func phaseLabel(_ phase: RestorePhaseID) -> String {
        switch phase {
        case .backup: return "Sauvegarde complète"
        case .payload: return "Envoi du payload"
        case .modify: return "Modification"
        case .restore: return "Restauration complète"
        case .restart: return "Redémarrage"
        }
    }

    /// French wording for the engine errors shown in the Résultat card
    /// (engine details such as device replies stay verbatim).
    static func restoreError(_ error: RestoreError) -> String {
        switch error {
        case .alreadyInFlight:
            return "Une application est déjà en cours. Attends la fin ou annule-la : deux exécutions ne se cumulent jamais."
        case .cancelled:
            return "Exécution annulée."
        case .versionUnknown:
            return "Version iOS illisible : l'exécution est refusée plutôt que devinée."
        case .nothingStaged:
            return "Aucun tweak préparé : prépare au moins un tweak avant d'appliquer."
        case .osVersionNotSupported(let version, let build):
            let b = (build?.isEmpty == false) ? " (build \(build!))" : ""
            return "Version non prise en charge : l'iPhone annonce iOS \(version)\(b), hors de la liste iOS 27.0 (bêtas 1–9, RC, stable) et 27.0.1. Rien n'a été appliqué."
        case .versionOutsidePartialRange(let major):
            return "La restauration partielle couvre iOS 16–26 ; l'iPhone annonce iOS \(major), qui passe par le moteur complet iOS 27."
        case .prerequisitesFailed(let checks):
            let bad = checks.filter { !$0.isOK }.map { $0.name }.joined(separator: ", ")
            return "Contrôles préalables en échec : \(bad)."
        case .stalled(let phase):
            return "Bloqué en phase « \(phaseLabel(phase)) » : aucun progrès depuis 10 minutes. Arrêt au lieu d'attendre indéfiniment."
        case .ioStalled(let phase, let operation, let seconds):
            return "L'iPhone n'a plus signalé de progrès (\(operation)) pendant \(seconds) s en phase « \(phaseLabel(phase)) ». Transfert abandonné pour éviter un blocage."
        case .diskSpaceInsufficient(let needed, let available):
            return "Espace libre insuffisant pour une sauvegarde complète : il faut \(needed) octets, il en reste \(available)."
        case .unimplemented(let what, let needed):
            return "Non pris en charge ici : \(what). Élément manquant : \(needed)."
        case .modifyFailed(let reason):
            return "Échec de la phase Modification : \(reason)"
        case .phaseFailed(let phase, let message):
            return "Échec de la phase « \(phaseLabel(phase)) » : \(message)"
        }
    }

    /// French wording for a refused pairing file (same checks and order as
    /// `PairingStore.format(of:)`), shown in the device card note.
    static func pairingDiagnosis(_ data: Data) -> String {
        guard let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
            return "Fichier refusé : ce n'est pas une liste de propriétés (plist). Exporte un nouveau fichier d'appairage et réessaie."
        }
        guard let dict = obj as? [String: Any] else {
            return "Fichier refusé : ce plist n'est pas un dictionnaire — un fichier d'appairage doit contenir des clés et des valeurs."
        }
        if dict.isEmpty {
            return "Fichier refusé : le fichier d'appairage est vide. Exporte-le de nouveau et réessaie."
        }
        let hasIdentifier = (dict["identifier"] as? String)?.isEmpty == false
        let hasHostID = (dict["HostID"] as? String)?.isEmpty == false
        if hasIdentifier {
            return "Fichier refusé : il ressemble à un fichier RemotePairing, mais private_key ou public_key manque. Réexporte le fichier d'appairage."
        }
        if hasHostID {
            return "Fichier refusé : il ressemble à un fichier d'appairage lockdown, mais il n'a aucun certificat ni clé. Réappaire l'appareil et exporte un nouveau fichier."
        }
        return "Fichier refusé : ce plist n'est pas un enregistrement d'appairage reconnu (fichier lockdown avec certificats, ou RemotePairing iOS 17+ avec identifier, private_key et public_key)."
    }

    static func variantTitle(_ variant: IconVariant) -> String {
        switch variant {
        case .light: return "Galerie · Clair"
        case .dark: return "Galerie · Sombre"
        case .tinted: return "Galerie · Teinté"
        case .tintedGreen: return "Teinté · Vert"
        case .tintedYellow: return "Teinté · Jaune"
        case .tintedBlue: return "Teinté · Bleu"
        case .tintedWhite: return "Teinté · Blanc"
        case .tintedGray: return "Teinté · Gris"
        case .tintedBrown: return "Teinté · Marron"
        case .tintedCream: return "Teinté · Crème"
        }
    }
}

// MARK: - Shared small views

/// Hairline used between rows inside a card.
struct WorkSlopDivider: View {
    var body: some View {
        Rectangle()
            .fill(KixouTheme.stroke)
            .frame(height: 1)
            .padding(.vertical, 2)
    }
}

/// Check / cross line used by the Apply preflight and the device card.
struct WorkSlopCheckRow: View {
    let title: String
    let ok: Bool
    var detail: String? = nil
    var info: Bool = false

    var body: some View {
        HStack(spacing: KixouSpace.m) {
            Image(systemName: info ? "info.circle.fill" : (ok ? "checkmark.circle.fill" : "xmark.circle.fill"))
                .font(.system(size: 15))
                .foregroundStyle(info ? KixouTheme.accent : (ok ? KixouTheme.green : KixouTheme.red))
                .frame(width: 18)
            Text(title)
                .font(.system(size: 14))
                .foregroundStyle(KixouTheme.text)
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .font(KixouType.mono(11))
                    .foregroundStyle(KixouTheme.muted)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
            }
        }
        .frame(minHeight: 28)
    }
}

/// Labelled text field in the console style.
struct WorkSlopField: View {
    let title: String
    @Binding var text: String
    var placeholder: String = ""
    var mono: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased())
                .font(KixouType.micro)
                .tracking(1.1)
                .foregroundStyle(KixouTheme.muted)
            TextField(placeholder, text: $text)
                .font(mono ? .system(size: 13, design: .monospaced) : .system(size: 14))
                .foregroundStyle(KixouTheme.text)
                .textInputAutocapitalization(mono ? .never : .words)
                .autocorrectionDisabled(mono)
                .padding(.horizontal, 12)
                .frame(minHeight: 42)
                .background(KixouTheme.cardRaised,
                            in: RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                        .strokeBorder(KixouTheme.stroke, lineWidth: 1)
                }
        }
    }
}

// MARK: - Feature row (toggle + details sheet)

/// One tweak of the WorkSlop catalog, in the Kixou console style: a toggle
/// that only unlocks when the device gate is open and the iOS version is in
/// the feature's window, plus a Détails sheet that names what is written.
struct WorkSlopFeatureRow: View {
    let feature: Feature
    @EnvironmentObject private var selection: SelectionStore
    @EnvironmentObject private var status: StatusStore
    @State private var showInfo = false

    private var availability: Availability {
        feature.availability(for: DeviceInfo.iosVersion)
    }

    private var toggleEnabled: Bool {
        availability.isEnabled && status.unlocked
    }

    private var explanation: String {
        var lines: [String] = [feature.subtitle]
        if let spec = PayloadSpecCatalog.all.first(where: { $0.featureID == feature.id }) {
            for w in spec.writes {
                if let key = w.key {
                    lines.append("Écrit \(key) dans \(w.filePath) (\(w.domain.rawValue)).")
                } else if let target = w.fileTarget {
                    lines.append("Cible : \(target) dans \(w.filePath) (\(w.domain.rawValue)).")
                }
                if let condition = w.condition {
                    lines.append(condition)
                }
            }
            if let note = spec.note {
                lines.append(note)
            }
        }
        lines.append("Route : \(WorkSlopText.routeLabel(feature))")
        lines.append("Prise en charge : \(feature.window.label).")
        return lines.joined(separator: "\n\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: KixouSpace.xs) {
            Toggle(isOn: Binding(
                get: { selection.isOn(feature.id) },
                set: { on in
                    selection.set(feature.id, on)
                    KixouHaptics.tap()
                })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(feature.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(KixouTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(feature.subtitle)
                        .font(KixouType.note)
                        .foregroundStyle(KixouTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if !availability.isEnabled {
                        Text("Requiert \(feature.window.label)")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(KixouTheme.orange)
                    }
                }
            }
            .tint(KixouTheme.accent)
            .disabled(!toggleEnabled)

            HStack(spacing: 6) {
                Text("Route : \(feature.route == .partialRestore ? "partielle" : "complète")")
                    .font(.system(size: 10))
                    .foregroundStyle(KixouTheme.muted)
                Spacer(minLength: 0)
                Button {
                    KixouHaptics.tap()
                    showInfo = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 11, weight: .medium))
                        Text("Détails")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(KixouTheme.accent)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 28)
                    .background(KixouTheme.cardRaised, in: Capsule())
                    .overlay(Capsule().strokeBorder(KixouTheme.stroke, lineWidth: 1))
                }
                .buttonStyle(KixouPressStyle())
            }
        }
        .opacity(availability.isEnabled ? 1 : 0.6)
        .padding(.vertical, 6)
        .sheet(isPresented: $showInfo) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: KixouSpace.m) {
                        Text(feature.title)
                            .font(KixouType.headline)
                            .foregroundStyle(KixouTheme.text)
                        Text(explanation)
                            .font(.system(size: 13))
                            .foregroundStyle(KixouTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(KixouTheme.gutter)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.hidden)
                .background(KixouBackground())
                .navigationTitle("Détails du tweak")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("OK") { showInfo = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }
}
