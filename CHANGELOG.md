# Changelog

Toutes les évolutions notables du Control Center. Format inspiré de
[Keep a Changelog](https://keepachangelog.com/fr/1.1.0/) ; le projet n'a pas
encore de version numérotée, les sections sont datées.

## 2026-11-29

### Application iOS

- **Refonte native** : `TabView` système à cinq onglets (Accueil, Puissance,
  Réseau, Énergie, Plus), grands titres, matériaux translucides et barre
  d'onglets Liquid Glass à la place de la barre custom.
- **Nouvel accueil** : carte hero avec consommation murale, jauge CPU,
  températures, clients hotspot, actions rapides (nuit, écran, fichiers,
  système), sélecteur de profil et résumé énergie.
- **Composants repensés** : cartes en matériau, KPI, boutons, toggles, sliders
  et badges alignés sur les contrôles iOS ; typographie Dynamic Type native.
- Les écrans Nuit, Écran, Fichiers et Système sont désormais poussés depuis
  l'accueil ou l'onglet Plus, avec retour système.
- Statut de connexion et réglages accessibles depuis la barre de navigation de
  chaque onglet.
- **Direction instrument** : palette encre unique, un seul accent ambre, chiffres
  en mono tabulaire et rail de consommation mesuré contre la baseline stock de
  115 W. Les dégradés mesh, halos colorés, tuiles KPI multicolores et badges en
  pastille sont supprimés.
- **Lisibilité** : plus aucun texte sous 11 pt, cibles tactiles à 44 pt, titres
  de section en casse de phrase, une seule famille de caractères.
- **Découverte du PC** : la recherche couvre désormais le réseau de la Box en
  plus du hotspot. En complément de Bonjour, l'app sonde `/api/health` sur la
  passerelle du hotspot, sur `kixou.local` et sur le sous-réseau Wi-Fi courant
  (repli quand le routeur bloque le multicast), avec la source affichée pour
  chaque serveur trouvé.

### Scènes, streaming et notifications

- **Scènes (macros)** : `core/scenes.py` persiste quatre scènes par défaut
  (`Gaming`, `Focus`, `Nuit`, `Éco max`) dans `scenes.json`, avec validation
  pure et actions partielles (une clé absente ne touche à rien). Routes
  `GET/POST /api/scenes`, `GET /api/scenes/current`, `POST /api/scenes/capture`,
  `DELETE /api/scenes/{id}` et `POST /api/scenes/{id}/apply`. L'application
  enchaîne nuit → profil → écran/luminosité/volume → périphériques → QoS.
- **Écran iOS** : rangée de scènes sur l'accueil (appui = application immédiate,
  appui long = modifier/supprimer), éditeur complet avec capteur d'état courant.
- **Widgets et Centre de contrôle** : widget « Scènes » (petit/moyen) et
  contrôle « Scène Focus », tous deux sans ouvrir l'app.
- **Streaming d'écran fluide** : WebSocket `/ws/screen` poussant des JPEG
  binaires (auth par en-tête, cookie ou `?token=`), plafond 1–15 fps, indices
  `fps`/`quality`/`monitor`/`paused`, capture hors boucle d'événements.
  L'app garde le socket ouvert, mesure le FPS réel et se reconnecte seule.
- **Notifications push APNs** : `core/push_apns.py` (JWT ES256, HTTP/2 via
  `httpx` + `h2`) enregistre les appareils dans `push_devices.json` et relaie
  les alertes du hub. Routes `GET /api/push/apns/status` et
  `POST /api/push/apns/register|unregister|test`. Configuration par
  `KIXOU_APNS_*` ; sans clés, l'état reste `not_configured` sans erreur.

### Corrigé

- **Clic sur l'écran distant (web)** : le dashboard envoyait `x_pct`/`y_pct`
  en fraction 0–1 alors que l'API attend des pourcentages 0–100 ; les clics
  tombaient donc près du coin supérieur gauche. Les coordonnées sont
  désormais converties (`× 100`).
- **Molette iOS** : l'app envoyait ±120 « clics », saturés à ±20 par le
  serveur ; elle envoie maintenant ±3 crans, un pas de défilement normal.
- **Sélecteur de moniteur iOS** : l'entrée « Tous » (index 0, bureau virtuel
  combiné) était en réalité ramenée à l'écran principal par le flux ; elle est
  retirée, seuls les vrais moniteurs sont proposés.
- **Clic tactile iOS** : la conversion tient compte du letterbox de l'image
  (`scaledToFit`) pour viser le pixel réellement touché.
- **Flux `/ws/screen`** : une erreur de capture transitoire ne ferme plus le
  socket ; le serveur réessaie au tick suivant. Côté iOS, une réponse 403/404
  (route absente, serveur non redémarré) est signalée et retentée lentement au
  lieu de boucler toutes les 1,5 s ; un jeton invalide ouvre l'écran
  d'appairage au lieu de marteler le serveur.
- **Saisie de texte distante** : `send_text_string` utilise `SendInput` en
  Unicode (accents, ponctuation) au lieu de PowerShell `SendKeys`, qui
  interprétait `+ ^ % ~ ( ) { } [ ]` comme des raccourcis ; le repli PowerShell
  échappe désormais ces caractères. Une touche inconnue renvoie enfin une
  erreur au lieu d'un faux succès.

### Ajouté

- **État partagé atomique** (`core/state_store.py`) : un seul verrou par
  fichier, lecture tolérante au BOM et écriture `tmp` + `os.replace`. Le
  planificateur de nuit et le limiteur QoS ne peuvent plus perdre de clés ni
  laisser un JSON tronqué.
- **Liens de partage signés** (`core/share_links.py`) et **profil matériel**
  (`core/system_profile.py`) extraits en modules testables ; le dashboard, le
  TUI et la télémétrie ne codent plus en dur le CPU/GPU/NIC.
- **Tests `pytest`** (`tests/`) : état partagé, liens signés, schéma de
  télémétrie et contrat des routes (dont la régression `/api/power/profile`).
  CI `lint.yml` exécute désormais `ruff`, `compileall` et `pytest`.
- En-têtes de sécurité HTTP (nosniff, DENY, Referrer/Permissions-Policy, CSP,
  HSTS en HTTPS) et cookie de session `Secure` lorsqu'il est servi en TLS.
- WebSocket : indices de visibilité, envois concurrents bornés à 4 s, purge des
  clients morts et un hub par boucle d'événements (HTTP + HTTPS).
- Dropzone : plafond de taille configurable (`KIXOU_MAX_UPLOAD_GB`), refus des
  extensions exécutables (`KIXOU_ALLOW_EXECUTE=1` pour forcer), stockage
  résolu via `KIXOU_DROPZONE`.

### Modifié

- `main.py` propage `--port` au dashboard : tous les liens générés (LAN,
  hotspot, mDNS, appairage) respectent le port réel au lieu de `:8080`.
- Règles pare-feu (script d'installation, déblocage et démarrage) limitées à
  `LocalSubnet`, avec ajout explicite de `Kixou_HTTPS_8443`.
- `Info.plist` iOS : `NSAllowsArbitraryLoads` retiré, seul le réseau local est
  autorisé (`NSAllowsLocalNetworking`).
- Télémétrie : un seul `psutil.cpu_percent()` par échantillon, nombre de
  threads déduit du profil, index SQLite redondant supprimé.
- Watchdog thermique : scan des processus toutes les ~6 s au lieu de 2 s.
- `sw.js` : nom de cache dérivé de l'empreinte des assets (invalidation auto).
- Import de configuration validé par schéma (clés inconnues ignorées, types
  vérifiés).
- Écritures JSON atomiques généralisées (`atomic_write_json`) pour les alertes,
  l'automatisation, les limites matérielles, l'historique d'énergie, la sécurité
  Wi-Fi, les applications personnalisées et l'état de démarrage : plus de
  fichier tronqué si le processus est interrompu pendant une sauvegarde.
- Terminal applicatif : répertoire de travail par défaut = dossier utilisateur
  (ou `KIXOU_TERMINAL_CWD`) au lieu d'un chemin de profil codé en dur.
- Dashboard : reconnexion WebSocket avec jitter pour éviter les tempêtes de
  reconnexion quand plusieurs onglets sont ouverts.

## 2026-11-28

### Ajouté

- **Contrôles du Centre de contrôle iOS** : verrouiller le PC, basculer le mode
  nuit (avec état réel lu depuis `/api/night/status`) et appliquer le profil
  `ULTRA_ECO` directement depuis la galerie de contrôles.
- **Appairage par QR code** : l'app scanne l'URL `?token=…` affichée par le PC
  et remplit hôte, port, schéma et jeton (`NSCameraUsageDescription`).
- **Partage invités** : QR `WIFI:` du hotspot (SSID + mot de passe) et liens de
  partage de fichiers signés HMAC, valables 10 minutes, affichés en QR.
- **Live Activity « arrêt programmé »** : compte à rebours sur l'écran verrouillé
  et dans la Dynamic Island ; se ferme à l'annulation, au redémarrage ou à
  l'arrêt d'urgence (`NSSupportsLiveActivities`).
- `SECURITY.md` (modèle de menace, signalement, rotation des secrets) et
  `CHANGELOG.md`.
- Lint Python en CI (`ruff` + `compileall`) et configuration `ruff.toml`
  volontairement limitée aux erreurs d'exécution.

### Corrigé

- `ui/web_dashboard.py` : `subprocess` et `re` n'étaient pas importés et les
  endpoints de démarrage utilisaient `boot_mgr` (nom inexistant) au lieu de
  `boot_manager` — ils répondaient donc en erreur 500.
- Mode nuit : l'App Intent Siri envoyait `is_enabled`, le backend attend
  `enabled` (les deux sont acceptés, mais le contrat est désormais explicite).

## 2026-11-27

### Ajouté

- Authentification par jeton partagé (en-tête, cookie, `?token=`), rate limit
  8 échecs/min/IP, fermeture WebSocket `4401`.
- App iOS : Keychain, Face ID, découverte Bonjour, bannière d'appairage,
  Dynamic Type.
- Widget WidgetKit (petit/moyen) et quatre App Intents Siri en français.
- Build iOS non signé sur GitHub Actions (`xcode-27`), IPA téléchargeable en
  artefact, vérification de l'extension embarquée.
