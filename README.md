# Kixou Control Center

Centre de contrôle Windows 11 pour un PC « ultra basse consommation » : profils
CPU/GPU, limites matérielles, hotspot Wi-Fi 6, réseau, écran distant, fichiers,
énergie, surveillance thermique — pilotable depuis un **dashboard web (PWA)**,
un **terminal TUI** ou une **application iOS native** (`Control Center`).

---

## Sommaire

- [Fonctions](#fonctions)
- [Prérequis](#prérequis)
- [Installation](#installation)
- [Démarrage](#démarrage)
- [Authentification](#authentification)
- [Accès depuis l'iPhone](#accès-depuis-liphone)
- [Widgets, contrôles et Siri](#widgets-contrôles-et-siri)
- [Structure du dépôt](#structure-du-dépôt)
- [Scripts utiles](#scripts-utiles)
- [Sécurité](#sécurité)

---

## Fonctions

| Domaine | Détail |
| --- | --- |
| **Énergie** | Profils `ultra-eco` / `light-eco` / `stock`, limites CPU (PBO, courbe, threads parqués) et GPU (verrouillage P-State, power limit), historique 24 h / 7 j, tarif, CO₂ et économies vs baseline, Wh par application, **cible de puissance** régulée, rapport mensuel PNG, export CSV. |
| **Mesure** | **Prise connectée locale** (Tasmota / Shelly, HTTP sur le LAN, sans cloud) : puissance murale réelle à la place de l'estimation, badge `MESURÉ` / `ESTIMÉ`, contrôle de la prise depuis le dashboard et l'iPhone. |
| **Télémétrie** | CPU (threads, fréquences, températures), RAM/swap, GPU (VRAM, charge cœur / contrôleur mémoire / bus PCIe, températures, fréquences, ventilateur, PCIe, via NVML et LibreHardwareMonitor), NVMe, consommation au mur, débit réseau, clients connectés. Flux WebSocket + repli HTTP. |
| **Apps** | Gestionnaire de processus : CPU, RAM, GPU et VRAM par application, tri, recherche, filtre « fenêtres visibles », fin de tâche, réduction du bloatware. |
| **Réseau** | Double réseau (LAN Bbox + hotspot PC), mDNS `kixou.local`, Wake-on-LAN, QoS, sécurité Wi-Fi, whitelist d'appareils, ping, journal, redémarrage du hotspot, **QR de partage Wi-Fi** pour les invités. |
| **Écran** | Capture temps réel, clic/tactile, trackpad, clavier, topologie d'affichage, lanceur d'applications, terminal PowerShell. |
| **Lean 4** | Atelier de code dans le dashboard / PWA et l'app iOS native : éditeur mobile, barre de symboles Lean (∀, →, λ…), exemples prêts, exécution sur le PC (`#eval`, `#check`, théorèmes, `def main`), arrêt, erreurs avec ligne et colonne, brouillon local (et jusqu'à 40 fichiers enregistrés dans la PWA). |
| **Fichiers** | Dropzone (upload avec progression, téléchargement, ouverture PC, suppression), **liens de partage signés et éphémères (QR)** et presse-papiers partagé. |
| **Système** | Verrouillage, veille, hibernation, redémarrage, arrêt programmé, arrêt d'urgence, diagnostics, alertes, HTTPS local, sauvegarde/restauration complète (scènes, profils, limites, automatisations, alertes, appareils) et **journal d'audit** de chaque changement de profil (source, avant, après). |
| **Mode nuit** | Planificateur, coupure écran, cutoffs clavier/souris, sous-systèmes, média, automatisation. |
| **Surveillance** | Watchdog thermique, détection d'intrusion Wi-Fi, alertes Telegram / Discord / ntfy et notifications Web Push. |

---

## Mesure, cible et rapports

Trois réglages dépassent le simple pilotage des profils :

| Fonction | Route | Effet |
| --- | --- | --- |
| **Prise connectée** | `GET/POST /api/power/meter`, `POST /api/power/meter/test` | Lit la puissance murale réelle d'une prise Tasmota ou Shelly du LAN. Tant qu'aucune prise ne répond, l'estimation CPU + GPU reste utilisée. |
| **Cible de puissance** | `GET/POST /api/power/target` | Maintient la consommation sous un plafond en watts en montant ou descendant d'un cran (STOCK → LIGHT → ULTRA → SUPREME). Le mode nuit et le watchdog thermique restent prioritaires. |
| **Rapport** | `GET /api/report/month`, `/api/report/month.png` | Totaux du mois (kWh, coût, CO₂), barres journalières et puissance moyenne par profil, en JSON ou en PNG d'une page. |

L'énergie par application est disponible sur `GET /api/energy/apps` (Wh du
jour, classés) et l'historique des changements sur `GET /api/audit`.

---

## Prérequis

- **Windows 11** (droits administrateur pour les pilotes, le hotspot et les limites matérielles).
- **Python 3.11+** (le venv du dépôt est créé avec 3.11).
- Facultatif : carte Wi-Fi MediaTek MT7921 (hotspot), GPU NVIDIA/AMD (limites et capteurs),
  LibreHardwareMonitor et OpenRGB (fournis dans `bin/`), Lean 4 via Elan pour l'onglet Lean.

---

## Installation

PowerShell **en administrateur**, à la racine du dépôt :

```powershell
.\install_setup.ps1
```

Le script vérifie le matériel, crée `.venv`, installe `requirements.txt`, récupère
les capteurs Ring-0, ouvre les ports du pare-feu (TCP 8080, UDP 5353) et crée les
raccourcis du Bureau / menu Démarrer.

Installation manuelle équivalente :

```powershell
py -3.11 -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
```

---

## Démarrage

```powershell
python main.py                          # interface visuelle (s'attache au service)
python main.py --service --boot-stock   # service permanent, sans fenêtre
python main.py --boot-policy            # politique boot unique (STOCK + WOL), puis sortie
python main.py --headless               # serveur seul (compatibilité)
python main.py --port 9090              # port personnalisé
python main.py --mode ultra-eco
```

`main.py` est désormais un **front-end** : au lancement visuel il détecte le
service d'arrière-plan (`127.0.0.1:8080/api/health`), le démarre s'il est absent
puis s'y attache. Fermer la TUI ou la fenêtre ne coupe donc ni le serveur, ni la
télémétrie, ni l'historique de consommation.

Deux tâches planifiées portent l'architecture :

| Tâche | Déclencheur | Rôle |
| --- | --- | --- |
| `Kixou_Boot_Orchestrator` | Au démarrage, `SYSTEM` | Politique unique : profil `STOCK` de sécurité + Wake-on-LAN, puis sortie. Le profil de démarrage choisi par l'utilisateur est appliqué ensuite par le service. |
| `Kixou_Control_Center_Service` | À l'ouverture de session, utilisateur, niveau élevé | Superviseur du serveur permanent (`scripts/kixou_background_service.ps1`), redémarrage auto et verrou d'instance unique (`logs/kixou_server.lock`). |

Le serveur tourne volontairement **dans la session de l'utilisateur** : un
service `SYSTEM` resterait en session 0, où la dropzone, le presse-papiers et la
capture d'écran ne voient pas le vrai bureau. Conséquence : la télémétrie et
l'historique démarrent à l'ouverture de session Windows, tandis que le profil
`STOCK` et le Wake-on-LAN sont appliqués dès le démarrage, avant toute
connexion. **Chaque démarrage Windows repart en profil `STOCK`** (marqueur lié à
`psutil.boot_time()`) par défaut, même si un profil éco était actif avant
l'arrêt. Un **profil au démarrage** optionnel (`STOCK_GAMING`, `LIGHT_ECO` ou
`ULTRA_ECO`, réglé depuis le dashboard ou l'iPhone) est appliqué juste après
cette restauration de sécurité, une fois par démarrage, et reste actif aux
démarrages suivants. Le profil choisi pour un réveil à distance reste prioritaire
sur lui.

Le serveur écoute sur `0.0.0.0:8080` et publie :

| URL | Usage |
| --- | --- |
| `http://<IP LAN>:8080` | Dashboard depuis le réseau Bbox |
| `http://192.168.137.1:8080` | Dashboard via le hotspot du PC |
| `http://kixou.local:8080` | mDNS (Bonjour `_http._tcp`) |
| `https://<IP>:8443` | HTTPS local (Service Worker, PWA, Web Push) |

Au démarrage, `main.py` affiche aussi le **jeton d'appairage** et une **URL
d'appairage en un tap** (`http://…:8080/?token=…`). La TUI affiche les mêmes
informations dans son hub QR.

### Réveil du PC éteint (Wake-on-LAN)

Le PC ne peut pas se réveiller lui-même : quand il est en S5, aucun processus
Kixou ne tourne. L'application iOS envoie donc elle-même le **paquet magique**
en UDP depuis le Wi-Fi de la maison (MAC et diffusion apprises à la dernière
connexion, `Bouton « Réveiller »` dans la bannière hors-ligne et l'onglet
Réseau). Côté Windows, le service arme la carte Realtek 2.5GbE
(`WakeOnMagicPacket`, `S5WakeOnLan`, `powercfg /deviceenablewake`) et désactive
le démarrage rapide, qui empêche le réveil depuis S5.

---

## Authentification

Toute la surface de contrôle (REST + WebSocket) est protégée par un **jeton
partagé** généré au premier lancement dans `auth_token.txt` (gitignoré, ACL
utilisateur via `icacls`).

Trois façons de présenter le jeton :

| Client | Moyen |
| --- | --- |
| App iOS, scripts, `curl` | En-tête `X-Kixou-Token: <jeton>` |
| Dashboard web | Cookie `kixou_token` posé par `POST /api/auth/login` |
| Appairage | Paramètre `?token=<jeton>`, converti en cookie puis retiré de l'URL |

Restent publics : le shell HTML, `/static/*`, `/ping`, `/api/health`,
`/api/auth/status`, `/api/auth/login` et les liens de partage signés `/d/*`
(HMAC + expiration, sans jeton). Le WebSocket non authentifié est fermé
avec le code `4401` (et non un 403 HTTP) pour que les clients puissent réagir.

Garde-fous :

- comparaison à temps constant (`hmac.compare_digest`) ;
- **8 échecs max par minute et par IP**, puis `429` ;
- CORS supprimé, sauf `/api/health` (sonde de roaming iPhone) ;
- **rotation** : supprimer `auth_token.txt` et redémarrer le serveur ; tous les
  clients doivent être ré-appairés.

Vérification automatisée (client ASGI headless, 19 contrôles) :

```powershell
python scripts/check_auth.py
```

---

## Accès depuis l'iPhone

Deux clients sont disponibles :

1. **PWA Safari** — ouvrir l'URL d'appairage, saisir le jeton, puis
   *Partager → Sur l'écran d'accueil*. L'icône, le mode plein écran, le Service
   Worker et les notifications Web Push sont pris en charge (HTTPS requis pour
   le push).
2. **App native `Control Center`** — SwiftUI, iOS 27+, iPhone uniquement.
   Voir [`ios/README.md`](ios/README.md) : jeton dans le Keychain, Face ID sur
   les actions critiques, découverte Bonjour + balayage Box/hotspot, **appairage
   par QR code**, widgets,
   contrôles du Centre de contrôle, Live Activity et actions Siri.

   Depuis la version **2.1**, cinq écrans couvrent la mesure et les rapports :
   prise connectée (Tasmota / Shelly, bouton de test), puissance cible (curseur
   en watts et cran courant), énergie par application (Wh du jour), rapport
   mensuel (kWh, coût, CO₂, partage du PNG) et journal d'audit. L'accueil
   affiche un badge `MESURÉ` / `ESTIMÉ` sur le cadran de puissance murale.

   Depuis la version **2.2**, l'écran **Lean 4** (*Autre → Outils →
   Lean 4*) permet d'écrire et de lancer du code Lean 4 sur le PC depuis
   l'iPhone : exemples, symboles, brouillon local, Exécuter / Arrêter et
   résultat détaillé.

   Depuis la version **3.1**, l'écran **Tweaks iOS** regroupe MobileGestalt, les
   wallpapers PosterBoard, le clavier du Téléphone, la configuration de
   l'écran verrouillé et un explorateur de fichiers. La version **3.2** ajoute
   les wallpapers vidéo, les images de lancement des apps et la bibliothèque
   audio des apps. La version **4.0** refond toute l'app : barre d'onglets
   flottante à cinq destinations (**Console**, **Apps**, **Puissance**,
   **Modules**, **Autre**) et annuaire **Autre** qui rassemble toutes les
   catégories, tous les onglets et tous les écrans. La version **4.1** fusionne
   **WorkSlop**, **Erosion** et **GestaltX** dans un seul onglet **Tweaks** :
   appareil et accès, MobileGestalt, thèmes et système, tweaks iPhone WorkSlop,
   aide et conteneurs. La version **4.2** refait toute l'interface en SwiftUI
   natif : `TabView` système, `List`/`Form` groupées, contrôles iOS standards
   (boutons, interrupteurs, sélecteurs, curseurs), thème clair/sombre système.
   Les tweaks Windows ont été retirés du dashboard web et du backend.

---

## Exécuter du code Lean depuis le téléphone

L'onglet **Lean** du dashboard web / PWA, comme l'écran **Lean 4** de l'app iOS
native (*Autre → Outils → Lean 4*), transforme le téléphone en éditeur Lean 4.

Dans le dashboard / PWA :

- éditeur monospace avec numéros de ligne, indentation automatique après `by`, `=>`, `do`,
  touche Tab (2 espaces) et raccourci `Ctrl/⌘ + Entrée` pour exécuter ;
- barre de symboles à insérer au curseur (`∀`, `→`, `↔`, `λ`, `≤`, `≠`, `∧`, `∨`, `⟨`, `⟩`, `:=`,
  `=>`, `by`, `#eval`, `#check`, `sorry`) pour éviter les claviers difficiles ;
- six exemples intégrés (découverte, fonctions, preuves, induction, programme `main`, `sorry`) ;
- bouton **Arrêter** pendant un calcul, sortie colorée (erreurs, avertissements, informations)
  avec `Main.lean:ligne:colonne` ;
- brouillon sauvegardé automatiquement et jusqu'à 40 fichiers enregistrés dans le stockage
  local du téléphone (rien n'est envoyé ailleurs qu'au PC appairé).

Dans l'app iOS native (2.2) :

- éditeur monospace, brouillon local, menu de six exemples et barre de 16 symboles
  (ajoutés en fin de code) ;
- boutons **Exécuter** et **Arrêter**, attente automatique si le PC travaille déjà ;
- résultat avec durée, mode (`vérification` ou `main exécuté`), avertissements, erreurs
  et bouton **Copier**.

Le code part vers le PC et s'exécute avec le Lean 4 installé localement :

- `#eval`, `#check`, `example` et `theorem` sont vérifiés par `lean` ;
- si le code définit `def main`, le moteur lance `lean --run Main.lean` et affiche la sortie du programme.

| Route | Rôle |
| --- | --- |
| `GET /api/lean/status` | Disponibilité, version de Lean, calcul en cours, limites. |
| `POST /api/lean/run` | `{ "code": "#eval 2 + 2" }` → sortie, diagnostics, durée, statut. |
| `POST /api/lean/stop` | Arrête le calcul en cours (arbre de processus compris). |

Garde-fous : un seul calcul à la fois, délai de 20 s depuis l'onglet ou l'écran iOS (réglable
jusqu'à 60 s côté API avec `timeout_sec`), 30 000 caractères de code, sortie lue au fil de l'eau et plafonnée
à 60 000 caractères (le surplus est jeté sans remplir le disque), mémoire Lean limitée à 2 Go,
dossier temporaire supprimé après chaque exécution. Comme le terminal PowerShell distant, le code
Lean s'exécute avec les droits du compte Windows : le jeton d'accès protège l'API et le PC doit
rester sur un réseau de confiance.

### Installer Lean 4 (si absent)

Le moteur détecte Lean dans `KIXOU_LEAN_BIN`, le `PATH`, `%USERPROFILE%\.elan\bin`,
`%ELAN_HOME%\bin`, `.elan\bin` du dépôt et `%LOCALAPPDATA%\Programs\lean\bin`. Pour installer
Lean 4 avec Elan (gestionnaire officiel des versions Lean) :

```powershell
curl.exe -O --location https://elan.lean-lang.org/elan-init.ps1
powershell -ExecutionPolicy Bypass -f elan-init.ps1
Remove-Item elan-init.ps1
```

Choisir `1` à l'invite : Elan et la version stable de Lean s'installent dans
`%USERPROFILE%\.elan`. Une fois Lean installé, rouvrir l'onglet Lean du dashboard ou
l'écran Lean 4 de l'app iOS : le badge passe à `LEAN 4.x.y` et le bouton **Exécuter**
s'active. Sur iPhone, l'écran Lean 4 est aussi disponible dans la PWA installée sur
l'écran d'accueil.

> Après une mise à jour du code, redémarrer le service Kixou (ou le PC) pour charger le nouvel
> onglet et le nouveau script `dashboard.lean.js`.

---

## Tweaks iOS (application iOS)

Le module **Tweaks iOS** vit uniquement dans l'app iOS native (dossier
`ios/KixouControl/IOSTweaks/`, onglet **Tweaks** ou annuaire Autre). Depuis la
version **4.1**, l'onglet Tweaks est le hub unique qui fusionne WorkSlop,
Erosion et GestaltX ; depuis le build 60, il porte aussi **GestaltMoon**
(préférences cachées, pastilles d'app, résolution d'écran, restrictions et
supervision, tonalités d'appel, Liquid Glass de X), complété au build 62 par la
barre d'état, les préréglages d'écran d'accueil, le fond d'écran CarPlay, le
nettoyeur et les actions système. Le dashboard web et le
backend Python n'exposent plus aucun tweak Windows.

- **MobileGestalt** : lecture du cache système via `worse_query` et l'App Group
  signé, préréglages Affichage (Dynamic Island, Always-On, HDR, PWM, Liquid
  Glass…), Appareil (carillon, limite de charge, boutons…), iPad (Stage
  Manager, Apple Pencil), Intelligence (Apple Intelligence, Siri, audio,
  traduction, Photos) et Avancé (menus internes, Internal Build, SRD), région
  et région de vente, numéro de modèle, nom du modèle, mise en page Dynamic
  Island, WAPI et options de cache `CacheData`. Revue avant / après,
  sauvegarde vérifiée avant écriture, relecture comparée et restauration de
  l'ancien fichier en cas d'échec.
- **MG Control** : éditeur de champs `CacheExtra` typés (string, integer, real,
  boolean, date, data, array, dictionary), recherche, ajout, renommage,
  suppression, import et export de plist.
- **Sauvegardes** : sauvegardes automatiques avant chaque écriture, valeurs
  d'origine conservées, liste, restauration, ouverture locale, export,
  suppression, restauration de l'identité matérielle (produit, carte, CPU,
  numéro de modèle) depuis une sauvegarde vérifiée.
- **PosterBoard** : import de paquets `.tendies`, sélection (15 wallpapers
  maximum), application dans le conteneur PosterBoard, réinitialisation des
  descriptors Collections / Mercury / Photos, Clear Collections, ouverture de
  PosterBoard.
- **Wallpapers vidéo** : jusqu'à 5 vidéos courtes (12 s par défaut, 60 s en
  option) converties image par image (VideoCAML, 30 i/s max) en wallpapers
  CollectionsPoster, enregistrées dans la liste PosterBoard puis appliquées.
- **Images de lancement** : remplacement de l'image de lancement des apps
  (`Library/SplashBoard/Snapshots`), aperçu, choix d'une photo, sauvegarde dans
  Photos, restauration des originaux sauvegardés.
- **Audio des apps** : remplacement des sons de notification des apps
  (`Sound` / `Sounds`), écoute du son actuel et du remplaçant, sauvegarde
  `.bak` avant écriture, restauration, création d'un son par nom exact.
- **Dialer Themer** : import d'un thème ZIP, aperçu des touches, taille
  d'origine ou personnalisée, écriture dans `TelephonyUI-10`, réinitialisation.
- **Configuration** : note sous l'heure de l'écran verrouillé
  (`SharedDeviceConfiguration.plist`) et supervision
  (`CloudConfigurationDetails.plist`).
- **Fichiers** : racines (Média, Bibliothèque, conteneurs, groupes système,
  groupes d'apps, démons, plugins), favoris, aller à un dossier, import,
  export, renommage, suppression, création de dossier, extraction ZIP, édition
  de texte et de plist XML.
- **Apple Intelligence** : localisation des assets `UAF.FM.*` dans
  `AssetsV2` (MobileAsset, accès direct ou pathleak) et suppression manuelle
  (purge MobileAsset, fichiers `.asset` si l'accès est accordé, repli
  `ResetAssetSets` UAF), avec rapport par étape et repli documenté (langue
  Siri).
- **Journal et respring** : journal MobileGestalt et journal général
  (`worse_query`, modules), respring NeoSpring.
- **GestaltMoon** (build 60) : préférences cachées SpringBoard / Appareil
  photo / Expérimental / Liquid Glass / Mises à jour logicielles, pastilles
  d'app (FrontBoard SQLite), résolution d'écran (`Displays.json` + valeur
  personnalisée), restrictions et supervision (`UserSettings.plist`,
  `CloudConfigurationDetails.plist`), tonalités d'appel silencieuses
  (AirBeep) avec verrouillage, et Liquid Glass de X (Twitter) sans injection.
- **GestaltMoon, reste (build 62)** : barre d'état (opérateur, second SIM,
  horloge, batterie, barres, Wi-Fi, icônes masquées, préréglages ; struct
  `statusBarOverrides` ou archive `StatusBarOverrides.archive` sur iOS 27+),
  préréglages d'écran d'accueil (`IconState.plist` + `DesiredIconState.plist`),
  fond d'écran CarPlay (cache `.cpbitmap` Sombre / Clair, sauvegarde et
  restauration), nettoyeur (caches par app et `Library/Logs`), actions système
  (neutraliser Screen Time Agent, clés watchOS de `com.apple.NanoRegistry.plist`).

Compatibilité : `worse_query` fonctionne sur iOS 27.0 à 27.2.x et 27.3 bêta 1
(build `24C5037i`) ; iOS 26 garde un support partiel (wallpapers, Dialer,
configuration, fichiers). Le moteur est repris de **GestaltX** (huamidev),
**Erosion** (lunginspector) et **GestaltMoon** (eliyaabouei-cloud, avec les
tonalités AirBeep de LinkPass888), sous licence GNU GPL v3 ; les notices et
textes de licence sont dans `ios/KixouControl/IOSTweaks/ThirdPartyNotices.txt`
et `ios/KixouControl/IOSTweaks/Licenses/`.

---

## Langue de l'application iOS

Depuis le build 61, l'app iOS parle **français** (par défaut) et **anglais** :
la section *Langue* de Réglages › Connexion au PC bascule toute l'interface
immédiatement, sans redémarrage, widget compris. Les 2 454 chaînes anglaises
sont dans `ios/KixouControl/Resources/EnglishStrings.json` (copie widget dans
`ios/KixouWidgets/Resources/`), chargées par `KixouLocalization.swift` (`T()`,
`KixouLanguageStore`) ; GestaltMoon réutilise ses clés anglaises d'origine via
`GMText`. La terminologie anglaise reprend celle des dépôts sources (GestaltX,
Erosion, Pocket Poster, WorkSlop, SideStore/SideInstaller, LiveContainer).
Les métadonnées système (App Intents, phrases Siri, noms des contrôles et
widgets dans les galeries) sont localisées à part, en dix langues — français,
anglais et les huit langues de SideInstaller (espagnol, italien, vietnamien,
chinois simplifié, japonais, coréen, portugais, turc) — dans
`ios/KixouControl/Resources/{fr,en,es,it,vi,zh-Hans,ja,ko,pt,tr}.lproj/`
(`Localizable.strings`, `AppShortcuts.strings`) et
`ios/KixouWidgets/Resources/{fr,en,es,it,vi,zh-Hans,ja,ko,pt,tr}.lproj/Localizable.strings` ;
elles suivent la langue de l'iPhone, pas le sélecteur de l'app, et reprennent
la terminologie des tables `*Strings.swift` de SideInstaller.

---

## Widgets, contrôles et Siri

L'app iOS embarque une extension WidgetKit et des App Intents :

- **Widget** (petit / moyen) : CPU, températures, consommation, profil et
  clients connectés. Sans App Group effectif (build sideloadé), l'adresse et le
  jeton se saisissent directement dans la configuration du widget.
- **Contrôles du Centre de contrôle** : verrouiller le PC, basculer le mode nuit
  (état réel synchronisé avec le PC) et appliquer le profil `ULTRA_ECO`.
- **Live Activity** : « PC en direct » dans la Dynamic Island et sur l'écran
  verrouillé (CPU, GPU, RAM, température, watts, Mode nuit, Éco/Stock, Son,
  Écran, Verrouiller, bouton Réessayer hors ligne, alerte chaleur) et compte à
  rebours de l'arrêt programmé avec bouton Annuler.
- **Siri / Raccourcis** : « État du PC », « Verrouille le PC », « Éteins le PC »
  (confirmation obligatoire), « Active le mode nuit », plus les 7 actions
  SideInstaller (position, itinéraires, apps sideloadées, pairage, Loopback) ;
  titres, descriptions et phrases sont localisés dans ces dix langues selon
  la langue de l'iPhone.
- **Appairage** : *Réglages → Scanner le QR d'appairage* lit l'URL `?token=…`
  affichée par le PC et configure hôte, port, HTTPS et jeton d'un coup.
- **Partage invités** : *Réseau → Partager le Wi-Fi (QR)* affiche le QR
  `WIFI:` du hotspot ; *Fichiers → Partager* crée un lien signé valable
  10 minutes, affiché en QR et copiable.

---

## Structure du dépôt

| Chemin | Rôle |
| --- | --- |
| `main.py` | Front-end visuel + service permanent : serveur web, mDNS, HTTPS, watchdogs, TUI/headless. |
| `core/` | Moteurs : télémétrie, CPU/GPU, réseau, hotspot, QoS, écran, fichiers, énergie, alertes, auth. |
| `core/lean_runner.py` | Exécution Lean 4 isolée (détection Elan, `--json`, `--run`, délai, arrêt, sortie bornée). |
| `ui/web_dashboard.py` | API FastAPI (REST + WebSocket) et service du dashboard. |
| `ui/tui_dashboard.py` | Interface Textual (hub QR, journal, état). |
| `ui/static/` | Dashboard web (HTML/CSS/JS, manifest PWA, Service Worker). |
| `ios/` | App iOS native (dont l'atelier Lean 4 et les Tweaks iOS), extension widget et projet XcodeGen. |
| `scripts/` | `check_auth.py`, superviseur du service permanent, enregistrement/activation de la tâche de démarrage, pare-feu, optimisation Windows. |
| `tests/` | Suite `pytest` (état partagé, liens signés, contrat des routes). |
| `bin/` | Outils tiers (OpenRGB, LibreHardwareMonitor). |
| `lib/` | Assemblies .NET de LibreHardwareMonitor chargées par `pythonnet` (copiées depuis `bin/` par `install_setup.ps1`, non suivies par Git). |
| `install_setup.ps1`, `*.bat` | Installation, lancement administrateur, restauration d'urgence. |

Les fichiers d'état (`*_config.json`, `energy_history.db`), les journaux
(`logs/`), le jeton, les certificats et les clés VAPID sont **générés localement
et ignorés par Git**.

---

## Scripts utiles

| Script | Usage |
| --- | --- |
| `install_setup.ps1` | Installation complète (admin). |
| `Lancer_Kixou_Admin.bat` | Lancement élevé du Control Center. |
| `scripts/check_auth.py` | Test de l'authentification sans navigateur. |
| `scripts/check_share.py` | Test des liens de partage signés et du QR Wi-Fi (sans navigateur). |
| `scripts/apply_task_elevated.ps1` | (Ré)enregistre les deux tâches (démarrage système + service utilisateur) avec UAC et écrit un rapport. |
| `scripts/activate_now.ps1` | Bascule la machine vers le service de session utilisateur sans redémarrage (UAC). |
| `scripts/register_background_task.ps1` | Enregistrement `ScheduledTasks` des deux tâches (appelé par `core.boot_manager --register`). |
| `boot_rollback.ps1` | Retour à un démarrage Windows stock. |
| `emergency_restore.bat` | Restauration matérielle complète (100 % stock). |

---

## Tests

```powershell
pip install -r requirements-dev.txt   # pytest + httpx (en plus du runtime)
python -m pytest tests -q
```

Les tests purs (état partagé, liens signés, schéma de télémétrie) tournent
partout ; ceux qui importent le dashboard complet sont ignorés hors Windows.
La CI (`.github/workflows/lint.yml`) exécute `ruff`, `compileall` et `pytest`.

---

## Sécurité

- Ne jamais committer `auth_token.txt`, `certs/`, `vapid_private.pem` ni les
  fichiers d'état : ils sont dans `.gitignore`.
- Les anciennes clés CA/serveur/VAPID ayant été exposées dans l'historique
  public, elles doivent être considérées comme compromises : supprimer
  `certs/` et `vapid_private.pem` pour les régénérer.
- Le dashboard est prévu pour un réseau de confiance (LAN domestique ou hotspot
  dédié) ; le jeton protège l'accès, pas le chiffrement du transport. Activer
  HTTPS pour le push et les navigateurs stricts.
