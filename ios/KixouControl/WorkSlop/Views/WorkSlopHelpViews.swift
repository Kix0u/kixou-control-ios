import SwiftUI

// MARK: - Setup guide

/// Step-by-step: tunnel app + pairing file, in the Kixou console style.
struct WorkSlopSetupGuideView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                guideCard(
                    "1 — Installer l'app de tunnel",
                    icon: "network",
                    lines: [
                        "WorkSlop parle au service lockdownd de cet iPhone via un tunnel VPN local (une interface utun qui pointe vers 127.0.0.1). Une app iOS ne peut pas ouvrir ce tunnel elle-même : une app séparée s'en charge.",
                        "Installe LocalDevVPN (l'app de tunnel que WorkSlop détecte).",
                        "Ouvre LocalDevVPN et active sa configuration loopback (IP du tunnel 127.0.0.1). Garde-la active pendant que tu utilises WorkSlop.",
                    ])
                guideCard(
                    "2 — Exporter un fichier d'appairage",
                    icon: "key.fill",
                    lines: [
                        "La session du tunnel s'authentifie avec un fichier d'appairage. Exporte-le depuis un ordinateur :",
                        "Option A : lance « idevicepair pair » sur un Mac/PC, puis copie le .plist généré sur cet iPhone (AirDrop / Fichiers).",
                        "Option B : utilise l'app Jitterbug pour appairer et exporter le fichier d'appairage.",
                        "Astuce : sur iOS 17+ l'export peut être un fichier RemotePairing (identifier/private_key/public_key). WorkSlop l'accepte à l'import, mais la montée en TLS de ce format reste non vérifiée — si Appliquer échoue à la poignée de main, réexporte un fichier d'appairage lockdown classique.",
                    ])
                guideCard(
                    "3 — L'importer ici",
                    icon: "square.and.arrow.down",
                    lines: [
                        "Onglet WorkSlop → « Importer » dans la carte Appareil, puis choisis le fichier.",
                        "Un fichier invalide est refusé à l'import avec la raison exacte (pas un plist, vide, clés manquantes) — rien n'est enregistré tant que ce n'est pas un enregistrement d'appairage reconnu.",
                    ])
                guideCard(
                    "4 — Vérifier, puis Appliquer",
                    icon: "play.circle",
                    lines: [
                        "Dans la carte Appareil, rafraîchis l'état : « Fichier d'appairage » et « Tunnel VPN » doivent être verts.",
                        "Ouvre Appliquer : chaque ligne de contrôle doit être verte avant que « Appliquer maintenant » s'active.",
                        "Si une exécution échoue, la section Résultat nomme la phase en échec (sauvegarde / restauration / poignée de main / tunnel) avec l'erreur de l'appareil — envoie ce texte exact pour demander de l'aide.",
                    ])
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
        .navigationTitle("Guide de configuration")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func guideCard(_ title: String, icon: String, lines: [String]) -> some View {
        KixouCard(title: title, icon: icon) {
            VStack(alignment: .leading, spacing: KixouSpace.s) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 13))
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
            ScrollView {
                VStack(alignment: .leading, spacing: KixouSpace.section) {
                    KixouCard(title: "Ce qu'est le tunnel", icon: "network") {
                        VStack(alignment: .leading, spacing: KixouSpace.s) {
                            Text("WorkSlop tourne sur le même iPhone qu'il modifie. Pour livrer un payload, il doit parler au service lockdownd de ce téléphone, et iOS ne laisse pas une app ouvrir cette connexion directement : le trafic doit passer par un tunnel VPN local (une interface utun) qui revient dans le téléphone.")
                                .font(.system(size: 13))
                                .foregroundStyle(KixouTheme.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Ce n'est PAS un VPN Internet : aucun trafic ne quitte ton iPhone, rien n'est routé vers un serveur, ta navigation reste intacte. Le tunnel est juste un pont loopback vers cet appareil, et ton fichier d'appairage authentifie la session.")
                                .font(.system(size: 13))
                                .foregroundStyle(KixouTheme.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    KixouCard(title: "Apps qui ouvrent le tunnel", icon: "checkmark.shield") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("LocalDevVPN")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(KixouTheme.text)
                            Text("Ouvre le tunnel loopback que WorkSlop détecte.")
                                .font(KixouType.note)
                                .foregroundStyle(KixouTheme.muted)
                        }
                    }
                    Text("WorkSlop détecte seulement le tunnel : il ne voit ni ne route ton trafic Internet.")
                        .font(KixouType.note)
                        .foregroundStyle(KixouTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, KixouTheme.gutter)
                .padding(.top, KixouSpace.xs)
                .padding(.bottom, KixouSpace.xxl)
            }
            .scrollIndicators(.hidden)
            .background(KixouBackground())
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
/// WorkSlop features, in the Kixou console style.
struct WorkSlopAboutView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                KixouCard(title: "Risques", icon: "exclamationmark.triangle", badge: "À LIRE", badgeTone: .orange) {
                    VStack(alignment: .leading, spacing: KixouSpace.s) {
                        aboutLine("Appliquer des tweaks sur iOS 27 est expérimental et risqué. iOS 27 peut mettre l'iPhone en bootloop (bloqué sur le logo Apple, il ne démarre plus).")
                        aboutLine("Une sauvegarde complète de toutes tes données est prise avant toute écriture, mais une sauvegarde ne répare pas tous les dégâts. L'auteur de WorkSlop (adnan.120hz) n'est pas responsable des dommages, bootloops ou pertes de données.")
                        aboutLine("Ta sauvegarde ne doit PAS être chiffrée, sinon l'application est refusée avant toute écriture.")
                        aboutLine("Localiser mon iPhone doit être désactivé avant une application et réactivé après. Une restauration en cours ne s'interrompt pas toujours à mi-chemin — ne force pas la fermeture de l'app pendant qu'elle tourne.")
                    }
                }
                KixouCard(title: "Comment utiliser", icon: "list.number") {
                    VStack(alignment: .leading, spacing: KixouSpace.s) {
                        aboutLine("1. Importe ton fichier d'appairage (.plist) dans la carte Appareil. Sur iOS 26 il vient d'un ordinateur (iDevice Pair / Apple Configurator) ; sans lui rien ne peut être livré.")
                        aboutLine("2. Démarre un tunnel VPN loopback avec LocalDevVPN jusqu'à ce que « Tunnel VPN » soit détecté. Ce n'est pas un VPN Internet : aucun trafic ne quitte ton iPhone.")
                        aboutLine("3. Ouvre une catégorie de tweaks et prépare ceux que tu veux avec les interrupteurs.")
                        aboutLine("4. De retour sur WorkSlop, touche Appliquer. Vérifie que Localiser est désactivé, puis suis la progression. À la fin, redémarre l'iPhone à la main et vérifie tes tweaks.")
                    }
                }
                KixouCard(title: "iOS 26 et iOS 27", icon: "iphone.gen3") {
                    VStack(alignment: .leading, spacing: KixouSpace.s) {
                        aboutLine("iOS 16 à 26 : restauration partielle (sparse). Seuls les fichiers préparés sont livrés — pas de sauvegarde complète, pas d'effacement, pas de redémarrage par l'app.")
                        aboutLine("iOS 27 : sauvegarde complète → payload → modification → restauration, avec toutes tes données (la méthode WorkSlop Desktop). Le téléphone redémarre pendant la méthode ; s'il ne revient pas, force le redémarrage (Volume +, Volume −, maintien du bouton latéral).")
                    }
                }
                KixouCard(title: "Crédits", icon: "person.2") {
                    VStack(alignment: .leading, spacing: KixouSpace.s) {
                        aboutLine("Tweaks iPhone, icônes, PosterBoard et AirFlit : WorkSlop Mobile par adnan.120hz.")
                        Link("TikTok @adnan.120hz", destination: URL(string: "https://www.tiktok.com/@adnan.120hz")!)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(KixouTheme.accent)
                        aboutLine("Pack d'icônes iOS 18 : catwithabaloon (v2.0).")
                        aboutLine("Contributeurs du moteur amont : awesomenull, Wind0ws11Aero, LeminLimez, mak5er, skadz108, rooootdev, neonmodder123, 0xjohnnydev, iTechExpert, Mikasa-san.")
                        aboutLine("Intégration dans Control Center : onglet WorkSlop, interface reconstruite dans la direction artistique Console de Kixou.")
                    }
                }
                KixouCard(title: "Licence", icon: "doc.text") {
                    VStack(alignment: .leading, spacing: KixouSpace.s) {
                        aboutLine("WorkSlop Mobile est un logiciel libre, sous licence GNU Affero General Public License v3.0 ou ultérieure.")
                        Link("Lire la licence complète (AGPL-3.0)",
                             destination: URL(string: "https://www.gnu.org/licenses/agpl-3.0.html")!)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(KixouTheme.accent)
                        aboutLine("Version WorkSlop intégrée : 16.0 · Cet appareil : iOS \(DeviceInfoEx.versionWithBuild).")
                    }
                }
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
        .navigationTitle("À propos")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func aboutLine(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(KixouTheme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
