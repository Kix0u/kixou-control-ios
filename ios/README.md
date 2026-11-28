# Kixou Control â€” application iOS native

Application SwiftUI (iOS 17+) qui pilote le Kixou Control Center depuis l'iPhone,
avec les mÃªmes fonctions que le dashboard web : puissance, mode nuit, rÃ©seau/hotspot,
Ã©cran distant, fichiers, Ã©nergie et systÃ¨me.

## Compilation

PrÃ©requis : macOS, Xcode 15 ou plus rÃ©cent, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
cd ios/KixouControl
xcodegen generate
open KixouControl.xcodeproj
```

Dans Xcode :

1. SÃ©lectionner le target `KixouControl`.
2. Onglet *Signing & Capabilities* â†’ choisir votre Team (le bundle id est
   `com.kixou.control`, modifiable dans `project.yml`).
3. Choisir un iPhone (ou simulateur) et lancer.

L'iPhone doit Ãªtre connectÃ© au hotspot Wi-Fi du PC (ou au mÃªme rÃ©seau Bbox).
Au premier lancement, iOS demande l'autorisation Â« RÃ©seau local Â» : elle est
indispensable pour joindre `192.168.137.1` / `kixou.local`.

## Connexion

L'Ã©cran d'accueil (icÃ´ne engrenage) permet de rÃ©gler :

- l'adresse du PC (`192.168.137.1` par dÃ©faut) et le port (`8080`) ;
- le mode HTTPS (port `8443`) ;
- des raccourcis Hotspot / mDNS / HTTPS ;
- un QR code et la copie de l'URL courante ;
- le transport live actif (WebSocket ou repli HTTP) ;
- un test de connexion immÃ©diat.

L'adresse et le port sont mÃ©morisÃ©s dans `UserDefaults`.

## Architecture

| Fichier | RÃ´le |
| --- | --- |
| `KixouControlApp.swift` | Point d'entrÃ©e SwiftUI, injection de `KixouAPI`. |
| `ContentView.swift` | En-tÃªte (Ã©tat LIVE/OFFLINE, rÃ©glages, arrÃªt d'urgence), barre d'onglets, Ã©cran de connexion. |
| `KixouAPI.swift` | Client HTTP complet (URLSession), flux WebSocket `/ws/telemetry` avec repli polling 2,5 s, historique des graphes, upload multipart avec progression, toasts, notifications locales. |
| `Models.swift` | ModÃ¨les `Codable` alignÃ©s sur les rÃ©ponses rÃ©elles de `ui/web_dashboard.py`. |
| `Theme.swift` | Palette sombre Kixou, cartes, KPI, badges, boutons, sliders, toasts, retour haptique, feuille de partage. |
| `Formatters.swift` | Formatage watts / Â°C / % / Mbps / â‚¬ / kWh / octets. |
| `Notifications.swift` | Notifications locales natives (watchdog thermique, intrusion Wi-Fi) et affichage en premier plan. |
| `QRCodeView.swift` | QR code CoreImage de l'URL du serveur. |
| `Assets.xcassets` | IcÃ´ne d'application 1024 px et couleur d'accent. |
| `PowerView.swift` | ScÃ¨nes, profils, KPI, limites GPU/CPU, graphes, matrice 24 threads, watchdog. |
| `NightView.swift` | Mode nuit, planificateur, Ã©cran, cutoffs clavier/souris, sous-systÃ¨mes, mÃ©dia, automatisation. |
| `NetworkView.swift` | Double rÃ©seau, catÃ©gorie, endpoints, WOL, hotspot, SSID Bbox, sÃ©curitÃ© Wi-Fi, whitelist, QoS, ping, journal. |
| `ScreenView.swift` | Capture d'Ã©cran + clic tactile, trackpad, clavier, topologie d'affichage, lanceur d'apps, terminal PowerShell. |
| `FilesView.swift` | Dropzone (garde disque, upload, tÃ©lÃ©chargement, ouverture PC, suppression) et presse-papiers partagÃ©. |
| `EnergyView.swift` | Historique 24 h / 7 j, KPI, graphe, tarif, export CSV, Ã©conomies vs baseline. |
| `SystemView.swift` | RedÃ©marrage, veille/hibernation/verrouillage, arrÃªt programmÃ©, processus, diagnostics, restauration, alertes, HTTPS, config. |

## Fonctionnement rÃ©seau

- Toutes les requÃªtes passent par `URLSession` en HTTP(S) direct vers le PC.
- `Info.plist` autorise le cleartext LAN (`NSAllowsArbitraryLoads` +
  `NSAllowsLocalNetworking`) et documente l'accÃ¨s au rÃ©seau local.
- La tÃ©lÃ©mÃ©trie arrive en prioritÃ© par le WebSocket `/ws/telemetry`. Si le flux
  se coupe, l'app bascule automatiquement sur un polling HTTP (`/api/telemetry`)
  toutes les 2,5 s puis retente le WebSocket.
- Les actions renvoient un toast de succÃ¨s/erreur avec retour haptique ; les
  erreurs HTTP du backend (`{"error": ...}`) sont affichÃ©es telles quelles.
- Une banniÃ¨re Â« PC injoignable Â» apparaÃ®t sous l'en-tÃªte avec un bouton de
  reconnexion immÃ©diat.

## Couverture fonctionnelle

Tous les endpoints utilisÃ©s par le dashboard web sont exposÃ©s dans `KixouAPI` :
profils et limites, affichage et pÃ©riphÃ©riques, mÃ©dia, mode nuit et planificateur,
watchdog, scÃ¨nes et automatisation, hotspot (config, Bbox, whitelist, events,
auto-start), rÃ©seau (mode, catÃ©gorie, WOL, ping, endpoints), QoS, sÃ©curitÃ© Wi-Fi,
Ã©cran (frame, clic, clavier, texte, souris, boutons, molette, topologie, peek),
apps (liste, lancement, fermeture, apps personnalisÃ©es), terminal, dropzone
(liste, upload, download, suppression, ouverture), presse-papiers, Ã©nergie
(summary, config, CSV, savings), alertes (config, test), HTTPS (status, gÃ©nÃ©ration,
CA), diagnostics, dry-run de restauration, export/import de configuration,
processus (top, kill, shed/restore bloat) et alimentation systÃ¨me (reboot, shutdown,
cancel, sleep, hibernate, lock, emergency shutdown).

Les alertes thermiques du watchdog et les intrusions Wi-Fi sont aussi relayÃ©es en
notifications locales iOS lorsque l'app est active. Le backend n'expose pas encore
d'APNs : les notifications en arriÃ¨re-plan restent assurÃ©es par le Web Push du
dashboard web et les canaux Telegram / Discord / ntfy.
