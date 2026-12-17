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
| **Tweaks** | Réglages réversibles du PC : mode sombre, transparence, vitesse des animations, glisser-plein écran, barre des tâches (alignement, secondes, recherche, widgets, Task View, fin de tâche), extensions de fichiers, documents récents, mode jeu, note d'écran de verrouillage, **résolution d'écran**, **34 services Windows** (arrêt / démarrage) et **nettoyage des caches** + plantages récents. Sauvegarde automatique des valeurs d'origine, restauration par réglage ou globale, journal d'audit. |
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

   Depuis la version **2.2**, l'écran **Lean 4** (*Apps → Outils et réglages →
   Lean 4*) permet d'écrire et de lancer du code Lean 4 sur le PC depuis
   l'iPhone : exemples, symboles, brouillon local, Exécuter / Arrêter et
   résultat détaillé.

   Depuis la version **2.3**, l'écran **Tweaks** (*Console → Tweaks* ou
   *Apps → Outils et réglages → Tweaks*) affiche l'état des sauvegardes, le
   catalogue réversible, la résolution d'écran, les services Windows et
   l'entretien (caches, plantages récents).

---

## Exécuter du code Lean depuis le téléphone

L'onglet **Lean** du dashboard web / PWA, comme l'écran **Lean 4** de l'app iOS
native (*Apps → Outils et réglages → Lean 4*), transforme le téléphone en éditeur Lean 4.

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

## Tweaks PC (réglages réversibles)

Le 10e onglet **Tweaks** du dashboard / PWA et l'écran **Tweaks** de l'app iOS
native (2.3) proposent un catalogue de réglages réversibles du PC. Seules les
fonctions utiles à Windows sont reprises, sans simulation.

- **Affichage** : mode sombre, transparence, vitesse des animations
  (instantanée / rapide / normale), glisser-plein écran, résolution d'écran
  (modes réellement pris en charge, retour à l'original).
- **Barre des tâches** : alignement à gauche, secondes, recherche, widgets,
  Task View, « Fin de tâche », redémarrage de l'explorateur.
- **Système** : extensions de fichiers, documents récents, mode jeu, note de
  l'écran de verrouillage (administrateur requis).
- **Services (daemons)** : 34 services Windows en liste blanche, arrêt ou
  démarrage immédiat.
- **Entretien** : nettoyage des caches temporaires et rapports d'erreurs WER,
  liste des plantages récents.

Chaque valeur d'origine est sauvegardée automatiquement dans
`tweaks_state.json` avant la première écriture. On restaure un réglage seul ou
tout d'un coup (résolution comprise). Chaque action part dans le journal
d'audit (`tweak_apply`, `tweak_revert`, `tweak_restore`, …).

| Route | Rôle |
| --- | --- |
| `GET /api/tweaks` | Catalogue, valeurs, sauvegardes et compteur de modifications. |
| `POST /api/tweaks/apply` / `revert` / `restore` | Appliquer, restaurer un réglage, tout restaurer. |
| `POST /api/tweaks/restart-explorer` | Relancer l'explorateur Windows. |
| `GET/POST /api/tweaks/display`, `POST /api/tweaks/display/restore` | Lire les modes, changer la résolution, restaurer l'originale. |
| `GET /api/tweaks/services`, `POST /api/tweaks/services/{name}` | Lister les 34 services, `start` ou `stop`. |
| `GET /api/tweaks/cache`, `POST /api/tweaks/cache/clean` | Scanner ou nettoyer les caches. |
| `GET /api/tweaks/crashes` | Plantages récents (archives WER). |

---

## Widgets, contrôles et Siri

L'app iOS embarque une extension WidgetKit et des App Intents :

- **Widget** (petit / moyen) : CPU, températures, consommation, profil et
  clients connectés. Sans App Group effectif (build sideloadé), l'adresse et le
  jeton se saisissent directement dans la configuration du widget.
- **Contrôles du Centre de contrôle** : verrouiller le PC, basculer le mode nuit
  (état réel synchronisé avec le PC) et appliquer le profil `ULTRA_ECO`.
- **Live Activity** : compte à rebours de l'arrêt programmé sur l'écran verrouillé
  et dans la Dynamic Island ; elle disparaît à l'annulation ou au redémarrage.
- **Siri / Raccourcis** : « État du PC », « Verrouille le PC », « Éteins le PC »
  (confirmation obligatoire), « Active le mode nuit ».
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
| `core/pc_tweaks.py` | Tweaks réversibles du PC : registre + sauvegarde, 34 services Windows, résolution d'écran, caches, plantages WER. |
| `ui/web_dashboard.py` | API FastAPI (REST + WebSocket) et service du dashboard. |
| `ui/tui_dashboard.py` | Interface Textual (hub QR, journal, état). |
| `ui/static/` | Dashboard web (HTML/CSS/JS, manifest PWA, Service Worker). |
| `ios/` | App iOS native (dont l'atelier Lean 4 et les Tweaks PC), extension widget et projet XcodeGen. |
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
