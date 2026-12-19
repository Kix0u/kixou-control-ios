import SwiftUI

// MARK: - Setup guide

/// Step-by-step: tunnel app + pairing file.
struct WorkSlopSetupGuideView: View {
    var body: some View {
        List {
            guideSection(
                "1 — Installer l'app de tunnel",
                lines: [
                    "WorkSlop parle au service lockdownd de cet iPhone via un tunnel VPN local (une interface utun qui pointe vers 127.0.0.1). Une app iOS ne peut pas ouvrir ce tunnel elle-même : une app séparée s'en charge.",
                    "Installe LocalDevVPN (l'app de tunnel que WorkSlop détecte).",
                    "Ouvre LocalDevVPN et active sa configuration loopback (IP du tunnel 127.0.0.1). Garde-la active pendant que tu utilises WorkSlop."
                ])
            guideSection(
                "2 — Exporter un fichier d'appairage",
                lines: [
                    "La session du tunnel s'authentifie avec un fichier d'appairage. Exporte-le depuis un ordinateur :",
                    "Option A : lance « idevicepair pair » sur un Mac/PC, puis copie le .plist généré sur cet iPhone (AirDrop / Fichiers).",
                    "Option B : utilise l'app Jitterbug pour appairer et exporter le fichier d'appairage.",
                    "Astuce : sur iOS 17+ l'export peut être un fichier RemotePairing (identifier/private_key/public_key). WorkSlop l'accepte à l'import, mais la montée en TLS de ce format reste non vérifiée — si Appliquer échoue à la poignée de main, réexporte un fichier d'appairage lockdown classique."
                ])
            guideSection(
                "3 — L'importer ici",
                lines: [
                    "Onglet Tweaks → « Importer » dans la section Appareil & accès, puis choisis le fichier.",
                    "Un fichier invalide est refusé à l'import avec la raison exacte (pas un plist, vide, clés manquantes) — rien n'est enregistré tant que ce n'est pas un enregistrement d'appairage reconnu."
                ])
            guideSection(
                "4 — Vérifier, puis Appliquer",
                lines: [
                    "Dans la section Appareil & accès, rafraîchis l'état : « Fichier d'appairage » et « Tunnel VPN » doivent être verts.",
                    "Ouvre Appliquer : chaque ligne de contrôle doit être verte avant que « Appliquer maintenant » s'active.",
                    "Si une exécution échoue, la section Résultat nomme la phase en échec (sauvegarde / restauration / poignée de main / tunnel) avec l'erreur de l'appareil — envoie ce texte exact pour demander de l'aide."
                ])
        }
        .navigationTitle("Guide de configuration")
        .navigationBarTitleDisplayMode(.large)
    }

    private func guideSection(_ title: String, lines: [String]) -> some View {
        Section(title) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.subheadline)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Tunnel explainer (sheet)

/// What the loopback VPN tunnel is (and is not), and the app that opens it.
struct WorkSlopTunnelInfoView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Ce qu'est le tunnel") {
                    Text("WorkSlop tourne sur le même iPhone qu'il modifie. Pour livrer un payload, il doit parler au service lockdownd de ce téléphone, et iOS ne laisse pas une app ouvrir cette connexion directement : le trafic doit passer par un tunnel VPN local (une interface utun) qui revient dans le téléphone.")
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Ce n'est PAS un VPN Internet : aucun trafic ne quitte ton iPhone, rien n'est routé vers un serveur, ta navigation reste intacte. Le tunnel est juste un pont loopback vers cet appareil, et ton fichier d'appairage authentifie la session.")
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Section("Apps qui ouvrent le tunnel") {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("LocalDevVPN")
                            .font(.body.weight(.medium))
                        Text("Ouvre le tunnel loopback que WorkSlop détecte.")
                            .font(.caption)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
                Section {
                    Text("WorkSlop détecte seulement le tunnel : il ne voit ni ne route ton trafic Internet.")
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
            .navigationTitle("Tunnel VPN")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - About / risks / credits

/// Risks, how-to, iOS 26 vs iOS 27 method, credits and license of the
/// WorkSlop features.
struct WorkSlopAboutView: View {
    var body: some View {
        List {
            Section("Risques") {
                aboutLine("Appliquer des tweaks sur iOS 27 est expérimental et risqué. iOS 27 peut mettre l'iPhone en bootloop (bloqué sur le logo Apple, il ne démarre plus).")
                aboutLine("Une sauvegarde complète de toutes tes données est prise avant toute écriture, mais une sauvegarde ne répare pas tous les dégâts. L'auteur de WorkSlop (adnan.120hz) n'est pas responsable des dommages, bootloops ou pertes de données.")
                aboutLine("Ta sauvegarde ne doit PAS être chiffrée, sinon l'application est refusée avant toute écriture.")
                aboutLine("Localiser mon iPhone doit être désactivé avant une application et réactivé après. Une restauration en cours ne s'interrompt pas toujours à mi-chemin — ne force pas la fermeture de l'app pendant qu'elle tourne.")
            }

            Section("Comment utiliser") {
                aboutLine("1. Importe ton fichier d'appairage (.plist) dans la section Appareil & accès. Sur iOS 26 il vient d'un ordinateur (iDevice Pair / Apple Configurator) ; sans lui rien ne peut être livré.")
                aboutLine("2. Démarre un tunnel VPN loopback avec LocalDevVPN jusqu'à ce que « Tunnel VPN » soit détecté. Ce n'est pas un VPN Internet : aucun trafic ne quitte ton iPhone.")
                aboutLine("3. Ouvre une catégorie de tweaks et prépare ceux que tu veux avec les interrupteurs.")
                aboutLine("4. De retour sur Tweaks, touche Appliquer. Vérifie que Localiser est désactivé, puis suis la progression. À la fin, redémarre l'iPhone à la main et vérifie tes tweaks.")
            }

            Section("iOS 26 et iOS 27") {
                aboutLine("iOS 16 à 26 : restauration partielle (sparse). Seuls les fichiers préparés sont livrés — pas de sauvegarde complète, pas d'effacement, pas de redémarrage par l'app.")
                aboutLine("iOS 27 : sauvegarde complète → payload → modification → restauration, avec toutes tes données (la méthode WorkSlop Desktop). Le téléphone redémarre pendant la méthode ; s'il ne revient pas, force le redémarrage (Volume +, Volume −, maintien du bouton latéral).")
            }

            Section("Crédits") {
                aboutLine("Tweaks iPhone, icônes, PosterBoard et AirFlit : WorkSlop Mobile par adnan.120hz.")
                Link("TikTok @adnan.120hz", destination: URL(string: "https://www.tiktok.com/@adnan.120hz")!)
                    .font(.subheadline)
                aboutLine("Pack d'icônes iOS 18 : catwithabaloon (v2.0).")
                aboutLine("Contributeurs du moteur amont : awesomenull, Wind0ws11Aero, LeminLimez, mak5er, skadz108, rooootdev, neonmodder123, 0xjohnnydev, iTechExpert, Mikasa-san.")
                aboutLine("Intégration dans Control Center : onglet Tweaks, interface native iOS de Kixou.")
            }

            Section("Licence") {
                aboutLine("WorkSlop Mobile est un logiciel libre, sous licence GNU Affero General Public License v3.0 ou ultérieure.")
                Link("Lire la licence complète (AGPL-3.0)",
                     destination: URL(string: "https://www.gnu.org/licenses/agpl-3.0.html")!)
                    .font(.subheadline)
                aboutLine("Version WorkSlop intégrée : 16.0 · Cet appareil : iOS \(DeviceInfoEx.versionWithBuild).")
            }
        }
        .navigationTitle("À propos")
        .navigationBarTitleDisplayMode(.large)
    }

    private func aboutLine(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(KixouTheme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
