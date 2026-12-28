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
    static var groups: [WorkSlopGroup] { [
        WorkSlopGroup(
            id: "liquid-glass",
            title: "Liquid Glass",
            icon: "sparkles",
            catalogSection: "Liquid Glass",
            blurb: T("Effets de verre de l'interface : lisibilité, dock, widgets, réfraction."),
            footer: T("Restauration partielle sur iOS 26, sauvegarde complète → modifier → restaurer sur iOS 27 — le même découpage que le bureau.")),
        WorkSlopGroup(
            id: "springboard",
            title: "SpringBoard",
            icon: "square.grid.2x2",
            catalogSection: "SpringBoard",
            blurb: T("Comportement du bureau : verrouillage, luminosité, alertes, parallaxe."),
            footer: T("Restauration partielle : seuls les fichiers choisis sont envoyés, sans effacement.")),
        WorkSlopGroup(
            id: "daemons",
            title: "Daemons",
            icon: "gearshape.2",
            catalogSection: "Daemons",
            blurb: T("Services d'arrière-plan désactivables : télémétrie, OTA, analytique, synchronisation."),
            footer: T("Les bascules de daemons écrivent la même liste « disabled » que gère le bureau.")),
        WorkSlopGroup(
            id: "recommended",
            title: T("Recommandés"),
            icon: "star",
            catalogSection: "Recommended",
            blurb: T("Le lot analytique « Recommandé » du bureau, en interrupteurs séparés."),
            footer: T("Lot du bureau : analyse, suivi et journalisation regroupés.")),
        WorkSlopGroup(
            id: "internal",
            title: "Apple Internal",
            icon: "hammer",
            catalogSection: "Internal Options",
            blurb: T("Options internes d'Apple : version dans la barre d'état, RTL/LTR, thermique, icônes cachées."),
            footer: T("Options internes : elles écrivent des clés de préférences documentées par le bureau.")),
        WorkSlopGroup(
            id: "posterboard",
            title: "PosterBoard",
            icon: "rectangle.on.rectangle",
            catalogSection: "PosterBoard",
            blurb: T("Fonds d'écran et diaporamas : fichiers .tendies et modèles .batter."),
            footer: T("Jusqu'à 5 fichiers .tendies par application (limite du bureau).")),
        WorkSlopGroup(
            id: "custom-icons",
            title: T("Icônes personnalisées"),
            icon: "app.dashed",
            catalogSection: "Custom Icons",
            blurb: T("Tes propres icônes d'apps et la galerie iOS 18 (Light, Dark, Tinted)."),
            footer: T("Les icônes préparées sont écrites comme web clips par le même payload que les thèmes d'icônes du bureau.")),
        WorkSlopGroup(
            id: "airflit",
            title: "AirFlit",
            icon: "creditcard",
            catalogSection: "",
            blurb: T("Thèmes de code d'accès (.passthm) et images de carte Wallet, méthode AirCard."),
            footer: T("iOS 18.0 – 27.2 bêta 2 uniquement : au-delà, Apple a corrigé la faille utilisée.")),
    ] }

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
    static var lockedGate: String { T("Verrouillé : importe le fichier d'appairage (.plist) et démarre le tunnel VPN (LocalDevVPN) pour activer et appliquer les tweaks.") }

    static func routeLabel(_ feature: Feature) -> String {
        switch feature.route {
        case .fullBackup:
            return T("Sauvegarde complète → modifier → restaurer (méthode iOS 27).")
        case .partialRestore:
            if feature.reachesIOS27 {
                return T("Restauration partielle — max iOS 26. Sur iOS 27, passe par sauvegarde complète → modifier → restaurer.")
            }
            return T("Restauration partielle — max iOS 26.")
        }
    }

    static func phaseLabel(_ phase: RestorePhaseID) -> String {
        switch phase {
        case .backup: return T("Sauvegarde complète")
        case .payload: return T("Envoi du payload")
        case .modify: return "Modification"
        case .restore: return T("Restauration complète")
        case .restart: return T("Redémarrage")
        }
    }

    /// French wording for the engine errors shown in the Résultat section
    /// (engine details such as device replies stay verbatim).
    static func restoreError(_ error: RestoreError) -> String {
        switch error {
        case .alreadyInFlight:
            return T("Une application est déjà en cours. Attendez la fin ou annulez-la : deux exécutions ne se cumulent jamais.")
        case .cancelled:
            return T("Exécution annulée.")
        case .versionUnknown:
            return T("Version iOS illisible : l'exécution est refusée plutôt que devinée.")
        case .nothingStaged:
            return T("Aucun tweak préparé : prépare au moins un tweak avant d'appliquer.")
        case .osVersionNotSupported(let version, let build):
            let b = (build?.isEmpty == false) ? " (build \(build ?? ""))" : ""
            return T("Version non prise en charge : l'iPhone annonce iOS %@%@, hors de la liste iOS 27.0 (bêtas 1–9, RC, stable) et 27.0.1. Rien n'a été appliqué.", String(describing: version), String(describing: b))
        case .versionOutsidePartialRange(let major):
            return T("La restauration partielle couvre iOS 16–26 ; l'iPhone annonce iOS %@, qui passe par le moteur complet iOS 27.", String(describing: major))
        case .prerequisitesFailed(let checks):
            let bad = checks.filter { !$0.isOK }.map { $0.name }.joined(separator: ", ")
            return T("Contrôles préalables en échec : %@.", String(describing: bad))
        case .stalled(let phase):
            return T("Bloqué en phase « %@ » : aucun progrès depuis 10 minutes. Arrêt au lieu d'attendre indéfiniment.", String(describing: phaseLabel(phase)))
        case .ioStalled(let phase, let operation, let seconds):
            return T("L'iPhone n'a plus signalé de progrès (%@) pendant %@ s en phase « %@ ». Transfert abandonné pour éviter un blocage.", String(describing: operation), String(describing: seconds), String(describing: phaseLabel(phase)))
        case .diskSpaceInsufficient(let needed, let available):
            return T("Espace libre insuffisant pour une sauvegarde complète : il faut %@ octets, il en reste %@.", String(describing: needed), String(describing: available))
        case .unimplemented(let what, let needed):
            return T("Non pris en charge ici : %@. Élément manquant : %@.", String(describing: what), String(describing: needed))
        case .modifyFailed(let reason):
            return T("Échec de la phase Modification : %@", String(describing: reason))
        case .phaseFailed(let phase, let message):
            return T("Échec de la phase « %@ » : %@", String(describing: phaseLabel(phase)), String(describing: message))
        }
    }

    /// French wording for a refused pairing file (same checks and order as
    /// `PairingStore.format(of:)`), shown in the device section note.
    static func pairingDiagnosis(_ data: Data) -> String {
        guard let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
            return T("Fichier refusé : ce n'est pas une liste de propriétés (plist). Exportez un nouveau fichier de pairage et réessayez.")
        }
        guard let dict = obj as? [String: Any] else {
            return T("Fichier refusé : ce plist n'est pas un dictionnaire — un fichier d'appairage doit contenir des clés et des valeurs.")
        }
        if dict.isEmpty {
            return T("Fichier refusé : le fichier de pairage est vide. Exportez-le de nouveau et réessayez.")
        }
        let hasIdentifier = (dict["identifier"] as? String)?.isEmpty == false
        let hasHostID = (dict["HostID"] as? String)?.isEmpty == false
        if hasIdentifier {
            return T("Fichier refusé : il ressemble à un fichier RemotePairing, mais private_key ou public_key manque. Réexporte le fichier d'appairage.")
        }
        if hasHostID {
            return T("Fichier refusé : il ressemble à un fichier d'appairage lockdown, mais il n'a aucun certificat ni clé. Réappaire l'appareil et exporte un nouveau fichier.")
        }
        return T("Fichier refusé : ce plist n'est pas un enregistrement d'appairage reconnu (fichier lockdown avec certificats, ou RemotePairing iOS 17+ avec identifier, private_key et public_key).")
    }

    static func variantTitle(_ variant: IconVariant) -> String {
        switch variant {
        case .light: return T("Galerie · Clair")
        case .dark: return T("Galerie · Sombre")
        case .tinted: return T("Galerie · Teinté")
        case .tintedGreen: return T("Teinté · Vert")
        case .tintedYellow: return T("Teinté · Jaune")
        case .tintedBlue: return T("Teinté · Bleu")
        case .tintedWhite: return T("Teinté · Blanc")
        case .tintedGray: return T("Teinté · Gris")
        case .tintedBrown: return T("Teinté · Marron")
        case .tintedCream: return T("Teinté · Crème")
        }
    }
}

// MARK: - Shared small views

/// Check / cross line used by the Apply preflight and the device section.
struct WorkSlopCheckRow: View {
    let title: String
    let ok: Bool
    var detail: String? = nil
    var info: Bool = false

    private var tint: Color {
        if info { return KixouTheme.accent }
        return ok ? KixouTheme.green : KixouTheme.red
    }

    private var symbol: String {
        if info { return "info.circle.fill" }
        return ok ? "checkmark.circle.fill" : "xmark.circle.fill"
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.subheadline)
                .foregroundStyle(tint)
                .frame(width: 20)
            Text(title)
                .font(.body)
                .foregroundStyle(KixouTheme.text)
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(KixouTheme.secondary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
            }
        }
        .frame(minHeight: 32)
    }
}

// MARK: - Feature row (toggle + details sheet)

/// One tweak of the WorkSlop catalog: a native toggle that only unlocks when
/// the device gate is open and the iOS version is in the feature's window,
/// plus a Détails sheet that names what is written.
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
                    lines.append(T("Écrit %@ dans %@ (%@).", String(describing: key), String(describing: w.filePath), String(describing: w.domain.rawValue)))
                } else if let target = w.fileTarget {
                    lines.append(T("Cible : %@ dans %@ (%@).", String(describing: target), String(describing: w.filePath), String(describing: w.domain.rawValue)))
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
        lines.append(T("Prise en charge : %@.", String(describing: feature.window.label)))
        return lines.joined(separator: "\n\n")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Toggle(isOn: Binding(
                get: { selection.isOn(feature.id) },
                set: { on in
                    selection.set(feature.id, on)
                    KixouHaptics.tap()
                })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(feature.title)
                        .font(.body)
                        .foregroundStyle(KixouTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(feature.subtitle)
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !availability.isEnabled {
                        Text("Requiert \(feature.window.label)")
                            .font(.caption2)
                            .foregroundStyle(KixouTheme.orange)
                    }
                }
            }
            .tint(KixouTheme.accent)
            .disabled(!toggleEnabled)

            Button {
                KixouHaptics.tap()
                showInfo = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.body)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(T("Détails de %@", String(describing: feature.title)))
        }
        .opacity(availability.isEnabled ? 1 : 0.55)
        .padding(.vertical, 2)
        .sheet(isPresented: $showInfo) {
            NavigationStack {
                List {
                    Section("Tweak") {
                        Text(feature.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                    Section(T("Ce qui est écrit")) {
                        Text(explanation)
                            .font(.footnote)
                            .foregroundStyle(KixouTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .navigationTitle(feature.title)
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
