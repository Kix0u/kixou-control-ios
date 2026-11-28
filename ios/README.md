# Control Center — application iOS native

Application SwiftUI (iOS 27+) qui pilote le Kixou Control Center depuis l'iPhone,
avec les mêmes fonctions que le dashboard web : puissance, mode nuit, réseau/hotspot,
écran distant, fichiers, énergie et système.

## Compatibilité

- **iOS 27 minimum**, iPhone 15 et plus récents (arm64).
- iPhone uniquement (`TARGETED_DEVICE_FAMILY = 1`), portrait.
- Dynamic Island et encoches gérés par les safe areas SwiftUI.
- Accès réseau local et résolution de `kixou.local` déclarés dans `Info.plist`
  (`NSLocalNetworkUsageDescription`, Bonjour `_http._tcp` / `_https._tcp`).

## Compilation

Prérequis : macOS, Xcode 27 ou plus récent (SDK iOS 27), [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
cd ios/KixouControl
xcodegen generate
open KixouControl.xcodeproj
```

Dans Xcode :

1. Sélectionner le target `KixouControl`.
2. Onglet *Signing & Capabilities* → choisir votre Team (le bundle id est
   `com.kixou.control`, modifiable dans `project.yml`).
3. Choisir un iPhone (ou simulateur) et lancer.

L'iPhone doit être connecté au hotspot Wi-Fi du PC (ou au même réseau Bbox).
Au premier lancement, iOS demande l'autorisation « Réseau local » : elle est
indispensable pour joindre `192.168.137.1` / `kixou.local`.

## Connexion

L'écran d'accueil (icône engrenage) permet de régler :

- l'adresse du PC (`192.168.137.1` par défaut) et le port (`8080`) ;
- le mode HTTPS (port `8443`) ;
- des raccourcis Hotspot / mDNS / HTTPS ;
- un QR code et la copie de l'URL courante ;
- le transport live actif (WebSocket ou repli HTTP) ;
- un test de connexion immédiat.

L'adresse et le port sont mémorisés dans `UserDefaults`.

## Architecture

| Fichier | Rôle |
| --- | --- |
| `KixouControlApp.swift` | Point d'entrée SwiftUI, injection de `KixouAPI`. |
| `ContentView.swift` | En-tête (état LIVE/OFFLINE, réglages, arrêt d'urgence), barre d'onglets, écran de connexion. |
| `KixouAPI.swift` | Client HTTP complet (URLSession), flux WebSocket `/ws/telemetry` avec repli polling 2,5 s, historique des graphes, upload multipart avec progression, toasts, notifications locales. |
| `Models.swift` | Modèles `Codable` alignés sur les réponses réelles de `ui/web_dashboard.py`. |
| `Theme.swift` | Palette sombre Kixou, cartes, KPI, badges, boutons, sliders, toasts, retour haptique, feuille de partage. |
| `Formatters.swift` | Formatage watts / °C / % / Mbps / € / kWh / octets. |
| `Notifications.swift` | Notifications locales natives (watchdog thermique, intrusion Wi-Fi) et affichage en premier plan. |
| `QRCodeView.swift` | QR code CoreImage de l'URL du serveur. |
| `Assets.xcassets` | Icône d'application 1024 px et couleur d'accent. |
| `PowerView.swift` | Profils, KPI, limites GPU/CPU, graphes, matrice 24 threads, watchdog. |
| `NightView.swift` | Mode nuit, planificateur, écran, cutoffs clavier/souris, sous-systèmes, média, automatisation. |
| `NetworkView.swift` | Double réseau, catégorie, endpoints, WOL, hotspot, SSID Bbox, sécurité Wi-Fi, whitelist, QoS, ping, journal. |
| `ScreenView.swift` | Capture d'écran + clic tactile, trackpad, clavier, topologie d'affichage, lanceur d'apps, terminal PowerShell. |
| `FilesView.swift` | Dropzone (garde disque, upload, téléchargement, ouverture PC, suppression) et presse-papiers partagé. |
| `EnergyView.swift` | Historique 24 h / 7 j, KPI, graphe, tarif, export CSV, économies vs baseline. |
| `SystemView.swift` | Redémarrage, veille/hibernation/verrouillage, arrêt programmé, processus, diagnostics, restauration, alertes, HTTPS, config. |

## Branding

L'icône et le logo sont générés par `ios/tools/make_branding.py` (Pillow) :

- `AppIcon-1024.png` : icône opaque 1024×1024, plein cadre (iOS applique le masque arrondi) ;
- `ControlCenterLogo.imageset` : marque transparente 1x/2x/3x utilisée dans l'en-tête.

Relancer `python ios/tools/make_branding.py` après une modification de la palette.

## Fonctionnement réseau

- Toutes les requêtes passent par `URLSession` en HTTP(S) direct vers le PC.
- `Info.plist` autorise le cleartext LAN (`NSAllowsArbitraryLoads` +
  `NSAllowsLocalNetworking`) et documente l'accès au réseau local.
- La télémétrie arrive en priorité par le WebSocket `/ws/telemetry`. Si le flux
  se coupe, l'app bascule automatiquement sur un polling HTTP (`/api/telemetry`)
  toutes les 2,5 s puis retente le WebSocket.
- Les actions renvoient un toast de succès/erreur avec retour haptique ; les
  erreurs HTTP du backend (`{"error": ...}`) sont affichées telles quelles.
- Une bannière « PC injoignable » apparaît sous l'en-tête avec un bouton de
  reconnexion immédiat.

## Couverture fonctionnelle

Tous les endpoints utilisés par le dashboard web sont exposés dans `KixouAPI` :
profils et limites, affichage et périphériques, média, mode nuit et planificateur,
watchdog, automatisation, hotspot (config, Bbox, whitelist, events,
auto-start), réseau (mode, catégorie, WOL, ping, endpoints), QoS, sécurité Wi-Fi,
écran (frame, clic, clavier, texte, souris, boutons, molette, topologie, peek),
apps (liste, lancement, fermeture, apps personnalisées), terminal, dropzone
(liste, upload, download, suppression, ouverture), presse-papiers, énergie
(summary, config, CSV, savings), alertes (config, test), HTTPS (status, génération,
CA), diagnostics, dry-run de restauration, export/import de configuration,
processus (top, kill, shed/restore bloat) et alimentation système (reboot, shutdown,
cancel, sleep, hibernate, lock, emergency shutdown).

Les alertes thermiques du watchdog et les intrusions Wi-Fi sont aussi relayées en
notifications locales iOS lorsque l'app est active. Le backend n'expose pas encore
d'APNs : les notifications en arrière-plan restent assurées par le Web Push du
dashboard web et les canaux Telegram / Discord / ntfy.
