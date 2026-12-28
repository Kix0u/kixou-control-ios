# Control Center — application iOS native

Application SwiftUI (iOS 27+) qui pilote le Kixou Control Center depuis l'iPhone
et l'iPad, avec les mêmes fonctions que le dashboard web : puissance, mode nuit, réseau/hotspot,
écran distant, fichiers, énergie, système, atelier Lean 4 et tweaks iOS (MobileGestalt, wallpapers, clavier, configuration, fichiers).

Le nom affiché sur l'écran d'accueil est **Control Center** ; les identifiants
techniques restent `com.kixou.control` (app) et `com.kixou.control.widgets`
(extension widget).

Version courante : **4.4** (build 64).

**Langue** : français par défaut ; la section *Langue* de Réglages › Connexion
au PC (Français / English) bascule toute l'interface en anglais immédiatement,
sans redémarrage (`KixouLocalization.swift`, `Resources/EnglishStrings.json`,
helper `T()`, `GMText` pour GestaltMoon) ; le widget lit le même choix via
l'App Group. Les métadonnées système (App Intents, phrases Siri, noms des
contrôles et widgets) ont leurs propres tables système en 10 langues — `fr`,
`en` et les 8 langues de SideInstaller (`es`, `it`, `vi`, `zh-Hans`, `ja`,
`ko`, `pt`, `tr`) — (`Resources/*.lproj/Localizable.strings` dans l'app et le
widget, `Resources/*.lproj/AppShortcuts.strings` dans l'app) et suivent la
langue système de l'iPhone, pas le sélecteur de l'app.

L'icône de l'app est le **Sceau K** : un disque ambre avec un K évidé. Les
sources sont dans `brand/logo/` et le guide dans `brand/guidelines.md`.
`AppIcon-1024.png` est un PNG 1024 RGB sans alpha ; `ControlCenterLogo.imageset`
contient le sceau transparent (128/256/384).

## Navigation (refonte native 4.2)

L'app utilise un `TabView` système à cinq onglets : **Console**, **Apps**,
**Puissance**, **Tweaks** et **Autre**, identiques sur iPhone et sur iPad.
Chaque onglet porte sa propre `NavigationStack` avec grands titres, barre
d'outils native et bouton retour système ; le thème suit le mode clair/sombre
de l'appareil (couleurs sémantiques iOS, accent `systemBlue`, aucun halo ni
dégradé). Tous les écrans racine sont des `List` groupées (`insetGrouped`) :
profil, valeurs mesurées, liens de navigation et actions sont des lignes
natives. `KixouRouter` garde l'onglet actif pour les raccourcis internes.

- **Console** (`HomeView`) : consommation murale et profil, chiffres live,
  mesure, pilotage (Mode nuit, Écran distant, Fichiers, Système, Énergie,
  Réseau), scènes, protection thermique et énergie.
- **Apps** (`AppsView`) : totaux système, carte graphique, énergie par app et
  liste des applications avec recherche `.searchable`, tri dans un `Menu` et
  fermeture de processus.
- **Puissance** (`PowerView`) : profil, raccourcis énergie et mesures, relevé,
  limites matérielles (curseurs et interrupteurs natifs), trois graphes
  `Charts`, matrice silicon et protection thermique.
- **Tweaks** (`IOSTweaksHomeView`) : module unique fusionnant **WorkSlop**,
  **Erosion**, **GestaltX** et **GestaltMoon** en sections natives — Appareil &
  accès (pairing `.plist`, tunnel VPN, rafraîchir, respring), MobileGestalt
  (Préréglages, Modifications, MG Control, Sauvegardes, Journal), Thèmes &
  système (PosterBoard, wallpapers vidéo, images de lancement, audio des apps,
  Dialer Themer, configuration, fichiers système), GestaltMoon (préférences
  cachées, pastilles d'app, résolution d'écran, restrictions et supervision,
  tonalités d'appel, Liquid Glass de X, barre d'état, préréglages d'écran
  d'accueil, fond d'écran CarPlay, nettoyeur, actions système), Appliquer
  (tweaks préparés + icônes),
  Tweaks iPhone (huit groupes WorkSlop), Conteneurs et Aide.
- **Autre** (`AutreView`) : annuaire universel en sections avec recherche
  `.searchable` — toutes les catégories, tous les onglets et tous les écrans
  (Pilotage, Tweaks, Outils, Mesures & énergie, Système & application),
  connexion et version.

Tous les écrans secondaires (Énergie, Réseau, Mode nuit, Écran distant,
Fichiers, Scènes, Lean 4, Système, Audit, Rapport, Prise connectée, Cible de
puissance, Énergie par app, et toutes les vues Tweaks / WorkSlop) sont en
`List`/`Form` natives avec contrôles SwiftUI standards (`NavigationLink`,
`Button`, `Toggle`, `Picker`, `Stepper`, `Slider`, `TextField`). Le hub Tweaks
accepte `initialRoute` (`TweakRoute` couvre les écrans Erosion / GestaltX et
WorkSlop) et réapplique tous ses objets d'environnement sur chaque
destination.

Ce qui suit (refontes 2.0 à 4.0) garde la trace des étapes précédentes :

La refonte 2.0 remplace la direction « instrument » par une **Console** : fond
graphite, un seul accent ambre, titres de section en micro-capitales, chiffres
tabulaires et cadran 270° pour la consommation murale. Le design system vit
dans `Theme.swift` (`ConsoleHeader`, `PowerDial`, `ProfileRail`, `MetricTile`,
`CommandTile`, `ScoreRing`, `StatusPill`).

La **refonte 2.1** pose une échelle unique : `KixouSpace` (grille de 4 pt)
pour les marges et les gouttières, `KixouType` (display, headline, body, note,
mono) pour la typographie. Trois composants nouveaux portent les mesures :
`MeasurementBadge` (MESURÉ / ESTIMÉ), `ShareBar` (barre de part) et
`LadderRail` (crans du régulateur). `KixouLinkRow` uniformise les lignes du hub.
Les écrans appliquent ces jetons au lieu de valeurs locales.

## Mesures & énergie (2.1)

Cinq écrans s'ajoutent au hub **Plus**, onglet par onglet :

| Écran | Rôle | Routes |
| --- | --- | --- |
| **Prise connectée** (`PowerMeterView`) | Tasmota ou Shelly sur le LAN, mesure réelle de la puissance murale, test de connexion, état MESURÉ/ESTIMÉ. | `GET/POST /api/power/meter`, `POST /api/power/meter/test` |
| **Cible de puissance** (`TargetPowerView`) | Plafond en watts (15–200 W) et marge, rail des profils, raison du blocage. | `GET/POST /api/power/target` |
| **Énergie par app** (`AppEnergyView`) | Classement des watt-heures par application, part CPU et GPU. | `GET /api/energy/apps`, `POST /api/energy/apps/reset` |
| **Rapport mensuel** (`ReportView`) | kWh, coût, CO₂, barres journalières, moyenne par profil, partage de l'image PNG du PC. | `GET /api/report/month`, `GET /api/report/month.png` |
| **Journal d'audit** (`AuditView`) | Qui a changé quel réglage, avec l'ancienne et la nouvelle valeur. | `GET /api/audit`, `POST /api/audit/clear` |

L'encart « Énergie & mesures » de l'onglet **Puissance** et l'annuaire
**Autre** donnent accès à ces écrans. La Console porte un badge MESURÉ/ESTIMÉ
sur le cadran et une carte **Mesure** (prise, cible, Wh par app). L'écran
Énergie indique la source des chiffres et ajoute la carte **Rapport mensuel**.
L'onglet Apps ouvre le classement en Wh.

Une mesure par prise remplace l'estimation partout : télémétrie, historique,
économies, score éco et régulation. Sans prise, la valeur reste calculée
(CPU + GPU + 12 à 20 W de plateforme) et le badge l'affiche.

## Atelier Lean 4 (2.2)

L'écran **Lean 4** (`LeanView.swift`), accessible depuis *Autre → Outils →
Lean 4* (annuaire `AutreView`), envoie le code au PC qui l'exécute avec le
Lean 4 installé localement :

- éditeur monospace avec brouillon conservé sur l'iPhone (`kixou_lean_draft`
dans `UserDefaults`) ;
- menu de six exemples (découverte, fonctions, preuves, induction, `main`,
`sorry`) et barre de 16 symboles Lean ajoutés en fin de code ;
- boutons **Exécuter** (`POST /api/lean/run`, 20 s maximum) et **Arrêter**
(`POST /api/lean/stop`) ;
- résultat coloré (OK, erreur, délai, arrêté, occupé), durée, mode
(`vérification` ou `main exécuté`), nombre d'avertissements et d'erreurs, et
copie de la sortie ;
- état Lean via `GET /api/lean/status` : version, disponibilité et calcul déjà
en cours sur le PC, rafraîchi toutes les 2,5 s tant que le PC travaille.

Un seul calcul tourne à la fois sur le PC. Les actions Lean ne passent pas par
la file hors ligne : elles ont besoin du PC en direct. `project.yml` passe
l'app et le widget en version **2.2** (build 8).

## Tweaks iOS (3.2)

Le module `ios/KixouControl/IOSTweaks/` remplace les anciens Tweaks PC
(supprimés du backend, du dashboard web et de l'app). Depuis la 4.1, il porte
le hub fusionné **Tweaks** (WorkSlop · Erosion · GestaltX) et s'ouvre depuis
l'onglet **Tweaks** ou l'annuaire **Autre**, dans la DA Aurora 4 et en
français. Toutes les fonctions sont locales à l'iPhone : aucune
route `/api/tweaks*` n'existe plus.

- **Compatibilité** : carte d'état (version, build, modèle, support). Le moteur
  `worse_query` couvre iOS 27.0–27.2.x et 27.3 bêta 1 (`24C5037i`) ; iOS 26
  reste partiel. La fenêtre globale est 26.0–26.7.3, 27.0–27.2.x, 27.3 bêta 1.
- **MobileGestalt** (`GestaltPresetsView`, `GestaltChangesView`,
  `GestaltFieldsView`, `GestaltBackupsView`, `GestaltLogsView`,
  `GestaltTweaksStore`) : lecture du plist système via `worse_query` et l'App
  Group signé (`group.com.kixou.control` à défaut), préréglages classés
  Affichage / Appareil / iPad / Intelligence / Avancé (mêmes clés et mêmes ids
  que GestaltX), région + région de vente + numéro de modèle, nom du modèle,
  mise en page Dynamic Island, WAPI et options de cache `CacheData`, revue
  avant / après, application avec sauvegarde préalable, relecture vérifiée et
  rollback, restauration par préréglage, sauvegardes (créer, restaurer, ouvrir
  en local, exporter, supprimer), restauration de l'identité matérielle, import
  / export de plist local, écriture d'un plist local vérifié sur l'appareil,
  journal détaillé.
- **MG Control** : éditeur de champs `CacheExtra` typés avec recherche, ajout,
  renommage, suppression et validation avant écriture.
- **Wallpapers PosterBoard** (`PosterBoardTweaksView`,
  `PosterBoardTweaksStore`) : import `.tendies` (extraction ZIPFoundation),
  paquets persistés, sélection (15 wallpapers max), application dans
  `PRBPosterExtensionDataStore/61/Extensions/...`, réinitialisation des trois
  dossiers de descriptors (Collections, Mercury, Photos), Clear Collections
  (réapplication de la langue via `IPSettingsUtilities`), ouverture de
  PosterBoard.
- **Wallpapers vidéo** (`WallpaperVideosView`, `WallpaperVideosStore`,
  `Engine/WallpaperVideos.swift`) : jusqu'à 5 vidéos choisies dans Photos
  (12 s par défaut, 60 s avec l'option), aperçu en boucle, aller-retour,
  conversion image par image avec le modèle `Resources/VideoCAML` (30 i/s,
  2796 px max) en descripteurs CollectionsPoster ajoutés aux paquets
  PosterBoard, puis application.
- **Images de lancement** (`LaunchArtworkViews`, `Engine/LaunchArtwork*`,
  `Engine/ContainerOriginals.swift`, `Engine/SharedApplicationInventory.swift`) :
  inventaire des apps avec images SplashBoard lisibles (base LaunchServices
  CSStore + conteneurs), aperçu, photo choisie dans Photos recadrée aux
  dimensions de chaque image, sauvegarde `.bak` avec xattr propriétaire,
  restauration, enregistrement dans Photos.
- **Audio des apps** (`AppAudioViews`, `Engine/AppSound*`) : liste des apps
  avec fichiers audio dans `Sound` / `Sounds` et groupes d'apps, écoute
  (`AVAudioPlayer`), conversion au format, fréquence et canaux du son cible,
  remplacement avec sauvegarde `.bak`, restauration, création d'un son par nom
  exact dans `Library/Sounds`, ouverture de l'app. La capture des sons via
  console d'appareil / appairage de GestaltX n'est pas incluse.
- **Dialer Themer** (`DialerThemerView`, `DialerThemeStore`) : import ZIP,
  détection `regcode`, aperçu des 12 touches, tailles prédéfinies ou
  personnalisée (50–2500 px), écriture des six variantes par touche dans
  `TelephonyUI-10`, réinitialisation, ouverture du Téléphone.
- **Configuration** (`ConfigTweaksView`, `ConfigTweaksStore`) : footnote
  d'écran verrouillé (`SharedDeviceConfiguration.plist`) et supervision
  (`CloudConfigurationDetails.plist`), aperçu, respring automatique optionnel,
  réinitialisation.
- **Fichiers** (`FileBrowserTweaksView`, `FileBrowserSupport`) : racines,
  favoris, aller à un dossier, intensité pathleak (inode max), import, export,
  renommage, suppression, nouveau dossier, extraction ZIP, édition de texte et
  de plist XML avec validation.
- **Apple Intelligence** (`AppleIntelligenceView`, `AppleIntelligenceStore`,
  `Engine/KITMobileAsset.h/.m`) : localise les assets `UAF.FM.GenerativeModels`,
  `UAF.FM.Overrides` et `UAF.FM.Visual` (dossiers `AssetsV2`, copies
  préinstallées en lecture seule), interroge MobileAsset (états, tailles),
  liste les `.asset` par accès direct ou pathleak, puis tente la suppression
  (`MAAsset purgeSync`, suppression des `.asset` si l'accès est accordé, repli
  `ResetAssetSets` via UnifiedAssetFramework) avec rapport par étape et repli
  documenté (langue Siri). `KixouControl.entitlements` déclare l'entitlement
  privé `com.apple.private.assets.accessible-asset-types` pour les trois types
  `UAF.FM.*` : inerte sur iOS stock, honoré seulement si la méthode de
  signature le conserve (TrollStore, jailbreak, profil qui l'accorde).
- **GestaltMoon (build 60, complété au build 62)** (`IOSTweaks/GestaltMoon/`) : fonctions de
  l'app GestaltMoon (eliyaabouei-cloud, GPL-3.0) portées sur l'accès
  `worse_query` de Kixou, avec libellés français d'origine
  (`GestaltMoonStrings.fr`, helper `GMText`) et sauvegardes dans
  `Application Support/KixouTweaks/GestaltMoon/` :
  - **Préférences cachées** (`HiddenPrefsHomeView`, `SpringBoardTweaksView`,
    `SpringBoardModel`, `PlistStore`, `SpringBoardCatalog`,
    `SpringBoardProfiles`, `SoftwareUpdateCatalog`) : cinq outils — Réglages
    système, Appareil photo, Expérimental (profils de diagnostic Apple),
    Liquid Glass et Mises à jour logicielles (`com.apple.softwareupdateservicesd`) —
    interrupteurs, curseurs, champs texte et tri-état ; instantané par clé
    avant la première écriture, restauration, relecture, diagnostics, option
    « Réappliquer les réglages » (`kixou_gm_reassert_writes`) qui réécrit
    plusieurs fois et prévient si le système remet les anciennes valeurs.
  - **Pastilles d'app** (`BadgesView`, `BadgeStore`, `BadgeModel`) : lecture et
    écriture de `SBApplicationBadgeKey` dans
    `FrontBoard/applicationState.db` (SQLite), recherche, définition ou
    effacement par app, tout effacer, sauvegarde de la base avant écriture,
    respring proposé.
  - **Résolution d'écran** (`ResolutionView`, `ResolutionStore`) : préréglages
    `Resources/Displays.json` (26 résolutions d'iPhone/iPad), valeur
    personnalisée 320×480 à 4096×4096, écriture vérifiée de `canvas_width` /
    `canvas_height` dans `com.apple.iokit.IOMobileGraphicsFamily.plist`,
    sauvegarde de l'original (ou marqueur d'absence), restauration et retour à
    la résolution native.
  - **Restrictions et supervision** (`ProfileTweaksView`, `ProfileStore`,
    `GMProfileModel`) : interrupteurs booléens `restrictedBool` de
    `UserSettings.plist` et drapeaux de `CloudConfigurationDetails.plist` dans
    le groupe système `configurationprofiles`, écriture limitée aux clés
    modifiées, sauvegarde des originaux, restauration.
  - **Tonalités d'appel** (`CallTonesView`, `ToneStore`, `ToneModel`) : remplace
    `StartDisclosureWithTone.m4a`, `StartDisclosure.caf` et `StopDisclosure.caf`
    (`CallServices/Greetings/default`) par les silences `Resources/SilentTones/`
    (AirBeep), sauvegarde des originaux, restauration, verrouillage par
    drapeau immuable (`chflags`).
  - **Liquid Glass de X** (`XGlassView`, `GlassStore`, `TwitterGlass`) : active
    ou coupe le redesign Liquid Glass de X (Twitter) en modifiant l'archive
    `TFSFeatureSwitches` et le drapeau `T1LiquidGlassRedesignPersistedGate`
    dans le conteneur de l'app (via `GXCustomizationAccess`, bail
    `worse_query` tenu pendant l'opération), vérification après écriture et
    retour arrière automatique, aucune injection ni re-signature.
  - **Barre d'état (build 62)** (`StatusBarView`, `StatusBarStore`,
    `StatusBarArchive`, `BinaryPlist`, `StatusBar.h/.m`) : opérateur principal
    et second SIM, type de réseau, horloge, pourcentage de batterie, barres
    cellulaire / second SIM / Wi-Fi, icônes masquées (VPN, localisation,
    verrouillage d'orientation, alarme, sonnerie coupée, Focus, Bluetooth,
    iOS 27+), aperçu, préréglages nommés, réinitialisation d'un élément et
    diagnostic. Écrit `statusBarOverrides` (struct C de GestaltMoon/Nugget) ou
    `StatusBarOverrides.archive` (archive binaire `NSKeyedArchiver`
    reconstruite et validée avant écriture, relue après), sauvegarde l'original
    avant la première écriture, restaure les deux formats ; pas de respring
    proposé sur iOS 27 après une archive (redémarrage requis).
  - **Préréglages d'écran d'accueil (build 62)** (`HomePresetView`,
    `HomePresetModel`, `HomePresetStore`) : enregistre `IconState.plist` +
    `DesiredIconState.plist` sous un nom, liste, applique (écriture brute
    `open`/`write`/`fsync`, respring proposé) et supprime.
  - **Fond d'écran CarPlay (build 62)** (`CarPlayWallpaperView`,
    `CarPlayWallpaperStore`, `CPBitmapTemplate`, `CCBitmapWriter.h/.m`) :
    emplacements Sombre / Clair du cache `com.apple.CarPlayWallpaper`, aperçus,
    photo au `PhotosPicker` rendue à la taille exacte (écrivain CPBitmap
    système sinon modèle CPBitmap), ordre des canaux BGRA/RGBA, sauvegarde de
    l'original et restauration, guide de démarrage rapide.
  - **Nettoyeur (build 62)** (`CleanerView`, `CleanerModel`, `CleanerStore`,
    `ContainerLookup`) : caches par app (Données d'app, Groupes d'apps,
    Extensions : `Library/Caches` + `tmp`), analyse avec progression,
    nettoyage par app ou global, dossier `Library/Logs` (taille, analyse,
    nettoyage).
  - **Actions système (build 62)** (`SystemActionsView`,
    `SystemActionsStore`) : neutraliser / restaurer Screen Time Agent
    (`ScreenTimeAgent.plist` et `com.apple.ScreenTimeAgent.plist` déplacés en
    `.bak`), activer la compatibilité watchOS / restaurer
    `com.apple.NanoRegistry.plist` (clés d'appairage), sauvegarde avant
    modification.
  - Non repris de GestaltMoon : notes Wallet / code / Dialer (déjà couverts
    par AirFlit, PosterBoard, Dialer Themer et Erosion), thèmes d'icônes
    WebClip.
  - **Non vérifié sur iPhone** (la CI ne fait que compiler) : écriture réelle
    des plists, lecture/écriture SQLite des pastilles, changement de résolution,
    tonalités, verrouillage, interrupteur X, fichiers SpringBoard de la barre
    d'état, archive iOS 27, conteneur CarPlay et rendu CPBitmap, caches et
    préférences système, et effets après respring ou redémarrage.
- **Moteur** (`IOSTweaks/Engine/`) : `worse_query` (Taj C / forcequit),
  `pathleak`, helpers GestaltX (`GXCacheDirectory`, `GXMobileGestaltImage`,
  `GXEntitlementsReader`, `GXDeviceIdentity`, `GXCustomizationAccess`,
  `GXLaunchServicesDatabase`, `GXLaunchServicesParser`), `GestaltDocument.swift`
  (adapté : groupe `group.com.kixou.control`, messages français,
  `restoreLocalDocument`, `restoreHardwareIdentityFromOriginal`),
  `DeviceCacheOptions.swift`, `MobileGestaltCacheLayout.swift`,
  `Capabilities.swift` (traduit), `KITHelpers.h/.m` (bundle ID par xattr,
  ouverture d'app), `CustomizationSupport.swift`, `ContainerOriginals.swift`,
  `LaunchArtworkCatalog/Files/Images/Store.swift`, `AppSoundCodec/Files/Store.swift`,
  `NeoSpringView.swift` (respring).
- **Projet** : bridging header `IOSTweaks/Engine/KixouTweaks-Bridging-Header.h`
  et `HEADER_SEARCH_PATHS` vers `IOSTweaks/Engine` dans `project.yml` ; sources
  incluses automatiquement par `path: .` ; modèle `IOSTweaks/Resources/VideoCAML`
  ajouté comme référence de dossier. Version app + widget **3.2** (build 14).
- **Correctif (build 14)** : les six objets d'environnement (`GestaltTweaksStore`,
  `ContainerLocator`, `PosterBoardTweaksStore`, `DialerThemeStore`,
  `ConfigTweaksStore`, `FileBrowserStore`) sont réappliqués dans
  `IOSTweaksHomeView` sur chaque vue poussée par `navigationDestination` ; sans
  cela, ouvrir Préréglages ou un autre écran du menu arrêtait l'app
  (`EnvironmentObject.error()`, SIGTRAP).
- **Licences** : code repris de GestaltX (huamidev), Erosion (lunginspector),
  Pocket Poster (leminlimez) et GestaltMoon (eliyaabouei-cloud, avec les
  tonalités AirBeep de LinkPass888), GNU GPL v3, en-têtes SPDX conservés ;
  notices dans `IOSTweaks/ThirdPartyNotices.txt` et textes dans
  `IOSTweaks/Licenses/` (dont `GestaltMoon-GPL-3.0.txt`).
- **Non inclus** : Appairage / console d'appareil et capture des sons de
  notification de GestaltX (tunnel LocalDevVPN), extension de partage. Depuis la
  4.1, ces écrans sont fusionnés avec WorkSlop dans le hub unique `Tweaks`
  (`IOSTweaksHomeView`).

## LiveContainer (4.4)

Le module `ios/KixouControl/LiveContainer/` fusionne le code de
[LiveContainer](https://github.com/LiveContainer/LiveContainer) (AGPL-3.0,
voir `LiveContainer/LICENSE`, `LiveContainer/LICENSES/` et
`LiveContainer/ThirdPartyNotices.txt`) pour lancer des apps iOS invitées
depuis Control Center sans les installer.

- **Écran** : `Autre › LiveContainer` (`LiveContainerView`) affiche l'état du
  certificat, la liste des certificats importés dans Control Center (toucher
  pour choisir celui qui signe), l'import d'un certificat (`.p12` +
  `.mobileprovision`, `CertificateImportSheet`), l'import d'un `.p12` seul
  avec son mot de passe, la liste des apps invitées et
  l'import d'IPA ; le détail d'une app propose Lancer, « Mettre à jour avec
  un IPA… », Ré-signer, Réinitialiser les données et Supprimer. Réimporter
  l'IPA d'une app déjà installée (ou « Mettre à jour avec un IPA… » depuis son
  détail) remplace l'ancienne version par la nouvelle sans effacer le
  conteneur de données ni les réglages LiveContainer de l'app (`applyUpdate` :
  même `dataUUID`, `LCAppInfo.plist` repris sans les données de patch de
  l'ancien binaire) ; un IPA d'une autre app est refusé et l'ancienne version
  est remise en place si la signature échoue. Le certificat choisi ou importé est
  appliqué automatiquement à LiveContainer et à SideStore. La section
  « SideStore intégré » montre aussi le compte Apple et la session de
  SideStore, le dernier transfert depuis Control Center et le résultat de la
  connexion automatique (`BuiltInSideStoreAccountStatusRows`).
- **Lancement** : `main.swift` appelle `KixouLiveContainerBoot` avant
  `KixouControlApp.main()`. « Lancer » patche et signe l'app
  (`LCAppInfo.patchExecAndSignIfNeed` + `CodeSigner`), écrit `selected` et
  `selectedContainer` puis demande à iOS de relancer Control Center : le
  processus est tué et le boot démarre l'app invitée (sans JIT). Pour revenir
  à Control Center, forcer sa fermeture dans le sélecteur d'apps puis le
  rouvrir. Une erreur de lancement est enregistrée sous `error` et affichée au
  démarrage suivant de l'interface.
- **Certificat** : le certificat choisi dans Control Center
  (`SigningIdentityStore`) est enregistré pour LiveContainer
  (`LCCertificateData`, `LCCertificatePassword`) après contrôle de l'équipe
  (`LCSharedUtils.teamIdentifier()`), et synchronisé avec SideStore (`Documents/SideStore/KixouCertificate.plist`).
  Un `.p12` seul (sans `.mobileprovision`) peut aussi être importé depuis
  `Autre › LiveContainer` : il est validé, enregistré pour les apps invitées
  et déposé pour SideStore. Obligatoire depuis iOS 26.
- **SideStore intégré** : les sources du fork SideStore `LiveContainerSupport`
  (https://github.com/LiveContainer/SideStore, AGPL-3.0) sont vendorées dans
  `ios/KixouControl/SideStore/` (sous-modules SideSign et minimuxer compris).
  La CI les compile avec leur `AltStore.xcodeproj` (scheme `SideStore`, non
  signé), transforme `SideStore.app` en `Frameworks/SideStoreApp.framework`
  (binaire passé en dylib par `ios/tools/patch_sidestore_executable.c`,
  `LCAppInfo.plist` copié, `CFBundleIdentifier` réécrit en
  `com.kixou.control.SideStoreApp` pour que le signeur SideInstaller ne prenne
  pas Control Center pour LiveContainer + SideStore) et embarque
  `SideStoreSupport.framework` (cible
  séparée, dlopenée au lancement). « Ouvrir SideStore » écrit `selected =
  builtinSideStore` puis relance Control Center ; `KixouLiveContainerBoot`
  démarre SideStore à la place de l'interface, avec son stockage dans
  `Documents/SideStore`. « Utiliser le certificat de SideStore (intégré) »
  lit le certificat SideStore dans le Keychain (service `com.kdt.livecontainer`,
  comme `SideInstaller`) et l'enregistre pour les apps invitées. `Info.plist`
  déclare les schémas `sidestore` / `sidestore-com.kixou.control`,
  `ALTAppGroups` et les intents `RefreshAllIntent` / `ViewAppIntent`.
  - **Conteneur de données** : le fork SideStore résout lui-même son répertoire
    partagé (`altstoreSharedDirectory`) dans son bac à sable
    (`<Documents/SideStore>/Library/Application Support/SideStoreShared`) et
    ses réglages partagés vers `com.kdt.livecontainer.shared`, car l'IPA non
    signé n'a pas de droit App Group signé. `SideStoreSupport` redirige aussi
    `containerURL(forSecurityApplicationGroupIdentifier:)` vers ce dossier (en
    secours) : plus d'erreur « App Group Container Inaccessible ».
  - **Certificat** : l'adoption se fait dans `CertificateManager.init()` du fork
    SideStore (aucun appel Swift/Keychain pendant le `+load`) : il lit
    `KixouCertificate.plist`, appelle `setActiveCertificate` et ne supprime le
    fichier qu'après succès (sinon il reste pour le prochain lancement).
    SideStore signe donc avec le certificat de Control Center sans en créer ni
    en révoquer ; le drapeau `KixouControlCertificateInUse` le protège dans
    `CertificateProvisioningFlow`.
  - **Démarrage** : la base CoreData est ajoutée une seule fois, `DatabaseManager.start()`
    partage l'essai et l'erreur réelle (Retry effectif), et `prepareDatabase()` ne
    crée pas les sources AltStore / apps / extensions pour l'hôte intégré : plus
    d'erreur « Can't add the same store twice » ni « Unable to Launch SideStore ».
    Le certificat préparé n'est plus effacé au premier lancement
    (`AppDelegate`/`MaintenanceManager`), le tunnel loopback démarre au boot via
    `si_wireguard_start()` (`LCBootstrap`), et l'onboarding propose Loopback au
    lieu de LocalDevVPN.
  - **Compte Apple** : `BuiltInSideStoreAccount.sync()` copie l'Apple ID actif de
    Control Center et son mot de passe dans le trousseau du SideStore intégré
    (service `com.kdt.livecontainer`, clés `appleIDEmailAddress` et
    `appleIDPassword`) juste avant son lancement ; le SideStore intégré se
    connecte tout seul avec ce compte (`AuthManager.needsControlCenterSignIn`,
    `SignInFlowHandler`) et oublie les jetons de l'ancien compte s'il change.
    Si l'utilisateur se déconnecte (Réglages › Sign Out, Reset adi.pb) ou
    choisit un autre compte à la main dans le SideStore intégré (formulaire de
    connexion, compte importé), ce choix est enregistré dans la partie
    `manual` du fichier partagé (`BuiltInSideStoreSignInStatus.recordManualChoice`)
    et respecté : `openBuiltInSideStore()` ne transmet plus le compte de Control
    Center. « Revenir au compte de Control Center »
    (`LiveContainerStore.returnBuiltInSideStoreToControlCenterAccount`) efface
    ce choix et retransmet le compte actif.
    L'écran LiveContainer et l'écran Compte Apple affichent le compte et la
    session présents dans ce trousseau (`BuiltInSideStoreAccount.current`),
    le dernier transfert et le résultat de la connexion automatique
    (`BuiltInSideStoreAccountStatus`), relus dans le fichier partagé
    `Library/Application Support/SideStoreShared/kixou-account-status.json`
    que le SideStore intégré complète lui-même (`BuiltInSideStoreSignInStatus`).
  - **Pairage** : `BuiltInSideStorePairing.sync()` copie les fichiers de pairage
    dans `Documents/SideStore/Documents/`, remet `isPairingReset = false`, le
    protocole actif et les réglages anisette dans les préférences SideStore ; il
    est appelé à l'ouverture du SideStore intégré, au lancement et à chaque
    rafraîchissement de `PairingManager`. Un fichier de pairage déposé dans
    Fichiers › Control Center (`Documents`) est importé automatiquement (le plus
    récent, sans réimport grâce à une empreinte taille/date/hash), et le pairage
    peut être exporté depuis Réglages Control Center › Pairage ou l'onglet Pairage.
- **Stockage** : apps dans `Documents/Applications/<bundleid>.app`, conteneurs
  dans `Documents/Data/Application/<UUID>/` (Documents, Library, SystemData,
  tmp, `LCContainerInfo.plist`), tweaks dans `Documents/Tweaks` (visible dans
  Fichiers › Control Center).
- **Dépendances** : litehook (MIT, `litehook.c` compilé dans l'app),
  TweakLoader (cible `library.dynamic` embarquée dans `Frameworks/`, jamais
  liée à l'app), `CydiaSubstrate.framework` (ElleKit), SwiftASN1 1.6.0 pour
  les certificats PKCS#12, SideStore + SideSign + minimuxer,
  `SideStoreSupport.framework` et `SideStoreCertificateSeeder` pour SideStore
  intégré. La cible `SideStore`
  du projet XcodeGen construit SideStore à part (CI) ; le build SideStore
  télécharge aussi AnisetteKit, CodeSignKit, KeychainAccess, Nuke, ZIPFoundation,
  OpenSSL et Unicorn.
- **Non inclus** : multitâche, LiveProcess, ShareExtension, LaunchAppExtension,
  widget et SideBackup de SideStore, JIT et émulateur 32 bits ; les apps
  32 bits, chiffrées ou achetées sur l'App Store sont refusées. Sans
  LiveProcess, le rafraîchissement SideStore en arrière-plan et son widget ne
  sont pas portés.
- **Limite de test** : la CI compile seulement (build non signé) ; le
  lancement réel d'une app invitée, la signature, les tweaks et SideStore
  intégré (ouverture sans l'erreur de conteneur, reprise du certificat de
  Control Center, connexion Apple, installation d'apps) ne sont pas vérifiés
  par la CI.

## WorkSlop (2.4)

Le module **WorkSlop** (`ios/KixouControl/WorkSlop/`, hub et routes dans
`IOSTweaks/IOSTweaksHomeView.swift`) est fusionné avec Erosion et GestaltX dans
l'onglet **Tweaks** (4.1) et regroupe toutes
les fonctions de WorkSlop Mobile, réécrites dans la DA Aurora 4 (nuit
polaire, accent cyan, libellés en français) au-dessus du moteur WorkSlop copié dans
`ios/KixouControl/WorkSlop/` :

- **Appareil** : import / suppression du fichier d'appairage `.plist` (formats
  lockdown classique et RemotePairing iOS 17+ reconnus, raison du refus en
  français), état du tunnel VPN, modèle et version iOS, sondage lockdownd ;
- **Tweaks iPhone** : huit groupes (Liquid Glass, SpringBoard, Daemons,
  Recommandés, Apple Internal, PosterBoard, Icônes personnalisées, AirFlit) ;
  chaque tweak est un interrupteur verrouillé tant que l'appairage et le
  tunnel ne sont pas réunis, avec une fiche **Détails** (clés écrites, route,
  fenêtre iOS) ;
- **Icônes personnalisées** : éditeur (image Photos, nom, bundle ID) et
  galeries iOS 18 Clair / Sombre / Teinté + 7 teintes, préparation en un tap ;
- **PosterBoard** : import et suppression des `.tendies` et des modèles
  `.batter` (jetons de type déclarés dans `Info.plist`) ;
- **AirFlit** : thèmes de code d'accès `.passthm` et image de carte Wallet
  (méthode AirCard via `AirliftFFI`, gardé par `#if canImport(AirliftFFI)`) ;
- **Appliquer** : contrôles avant application, attestation Localiser désactivé,
  acceptation du risque bootloop sur iOS 27, mot de passe de sauvegarde
  optionnel (jamais enregistré), progression par phase, annulation réelle
  (tâche annulée + moteur), journal et feuille de redémarrage.

Le moteur choisit la route selon iOS : restauration partielle (sparse) sur
iOS 16–26, sauvegarde complète → payload → modification → restauration →
redémarrage sur iOS 27. `project.yml` ajoute `ZIPFoundation`, `libsqlite3.tbd`
et `WorkSlop/Frameworks/AirliftFFI.xcframework` (téléchargé par le workflow
CI, mis en cache selon `.github/airlift-ffi.pin`, jamais commité) ; les
entitlements privés `mobilebackup.allow-full-backup` et `lockdown.enable-ssh`
sont ajoutés (inertes sur iOS stock, honorés sous TrollStore / jailbreak).
`project.yml` passe l'app et le widget en version **2.4** (build 10).

## Refonte visuelle Aurora (3.0)

La refonte 3.0 remplace la direction Console par **Aurora**, appliquée à tout
l'écran (six onglets, écrans secondaires, formulaires, onboarding, widgets) :

- **Palette** (`KixouTheme`) : fond encre `#05060D`, cartes nuit `#0F1222` →
  `#1A2038`, accent ambre unique `#FFB454` (dégradé `accentGradient`),
  partenaire iris `#7C83FF`, mint `#3DDC97`, corail `#FF5C7A`. Les teintes
  natives (AccentColor, segments, contrôles) suivent l'ambre.
- **Fond** (`KixouBackground`) : trois halos fixes (ambre en haut à gauche, iris
  à droite, mint en bas) et un voile sombre. Aucune animation en continu : le
  banc reste sobre en énergie.
- **Cartes en verre** (`KixouCard`) : rayon 28, dégradé vertical, filet dégradé
  lumineux en haut, ombre douce, en-tête avec tuile d'icône dégradée
  (`KixouIconTile`) et badge capsule (`TechBadge`).
- **Bento** : `MetricTile`, `CommandTile`, `KpiCard` (tuiles à halo teinté,
  chiffres arrondis gras), `KixouSegmented` (sélecteur en verre à segment
  ambre), `ProfileRail` (rail segmenté), `LadderRail`.
- **Jauges** : `PowerDial` (arc 270° à halo et pastille d'économies),
  `ScoreRing` dégradé, `BaselineRail` à curseur lumineux, `ShareBar`.
- **Contrôles** : `ActionButton` en dégradé ambre (ou rouge/corail),
  `MiniButton` en capsule de verre, `KixouLinkRow` à tuile d'icône et chevron
  cerclé, `EmptyStateRow`, `StatusPill`, `MeasurementBadge`, `ToastOverlay`.
- **Typographie** : titres et grands chiffres en arrondi (`design: .rounded`),
  données en monospace, en-têtes d'écran `ConsoleHeader` (pastille d'eyebrow,
  titre 34 pt dégradé).
- **Chrome** (`KixouAppearance.apply()` au lancement) : barres de navigation
  transparentes sur le fond aurore, segments ambre.
- **Écrans retravaillés** : Console (carte héros en verre, 4 commandes bento +
  rangée Tweaks, statistiques en tuiles), Apps (lignes de processus en verre),
  Puissance (matrice silicon et courbes aux nouvelles couleurs), Réseau
  (en-tête Console, tuiles de mode et de statistiques), Énergie (sélecteur
  ambre, rapport), Plus (lignes `KixouLinkRow`), Mode nuit (bouton héros),
  onboarding (orbe lumineuse, carte de texte en verre, bouton dégradé),
  éditeur de scènes (`SceneChip` en verre, formulaire), réglages de connexion
  (fond aurore), feuille d'ajout d'app (`.kixouFormStyle()`), bannières,
  bouton de connexion, et widgets / Live Activity aux couleurs Aurora.
- **Écrans secondaires** (Système, Fichiers, Tweaks iOS, Lean, Rapports, Audit,
  etc.) : ils héritent de la palette, des cartes, des boutons et des champs
  Aurora, et le titre de navigation passe en mode compact ; leurs petits
  contrôles faits main gardent leur mise en page d'origine.
- **Inchangés** : l'icône de l'app, le logo et la structure des six onglets.

`project.yml` passe l'app et le widget en version **3.1** (build 12).

## Compatibilité

- **iOS 27 minimum**, iPhone et iPad (arm64).
- iPhone et iPad (`TARGETED_DEVICE_FAMILY = 1,2`), portrait et paysage ; iPad
  accepte aussi le portrait inversé. L'interface s'adapte aux écrans larges.
- Dynamic Island et encoches gérés par les safe areas SwiftUI.
- Accès réseau local et résolution de `kixou.local` déclarés dans `Info.plist`
  (`NSLocalNetworkUsageDescription`, Bonjour `_http._tcp` / `_https._tcp`).
- Face ID / Touch ID via `NSFaceIDUsageDescription` (actions critiques).
- Caméra via `NSCameraUsageDescription` (scan du QR d'appairage).
- Live Activities (`NSSupportsLiveActivities`), Dynamic Island comprise.

## Compilation

### GitHub Actions (sans Mac)

Le workflow `.github/workflows/ios.yml` se déclenche à chaque modification de
`ios/**` (ou manuellement) sur un runner `xcode-27` :

0. récupération de `AirliftFFI.xcframework` (clone sparse de
   `Mak5er/AirCard-iOS`, commit épinglé dans `.github/airlift-ffi.pin`,
   cache `actions/cache`) puis copie dans `ios/KixouControl/WorkSlop/Frameworks/` ;
1. `xcodegen generate` ;
2. `xcodebuild` en Release, arm64, **non signé** (`CODE_SIGNING_ALLOWED=NO`) ;
3. publication de l'artefact **`KixouControl-ipa`** contenant
   `Payload/KixouControl.app` (extension `PlugIns/KixouWidgets.appex` incluse).

L'IPA n'est pas signé : le ré-signer avec Sideloadly, AltStore ou un compte
développeur avant installation.

### macOS local

Prérequis : macOS, Xcode 27 ou plus récent (SDK iOS 27),
[XcodeGen](https://github.com/yonaskolb/XcodeGen), et
`WorkSlop/Frameworks/AirliftFFI.xcframework` présent (même clone sparse que
l'étape 0 du workflow CI) avant `xcodegen generate`.

```bash
cd ios/KixouControl
git clone --depth 1 --filter=blob:none --sparse https://github.com/Mak5er/AirCard-iOS.git /tmp/aircard
(cd /tmp/aircard && git sparse-checkout set AirliftFFI.xcframework && git checkout --quiet)
mkdir -p WorkSlop/Frameworks && cp -R /tmp/aircard/AirliftFFI.xcframework WorkSlop/Frameworks/
xcodegen generate
open KixouControl.xcodeproj
```

Dans Xcode :

1. Sélectionner le target `KixouControl`.
2. Onglet *Signing & Capabilities* → choisir votre Team (bundle id modifiable
   dans `project.yml`).
3. Choisir un iPhone (ou simulateur) et lancer.

L'iPhone doit être connecté au hotspot Wi-Fi du PC (ou au même réseau Bbox).
Au premier lancement, iOS demande l'autorisation « Réseau local » : elle est
indispensable pour joindre `192.168.137.1` / `kixou.local`.

## Appairage et authentification

Le backend exige un **jeton partagé** pour tous les endpoints et le WebSocket :

- il est généré au premier démarrage du PC dans `auth_token.txt` et affiché
  dans le terminal (avec une URL d'appairage `?token=…`) ;
- dans l'app : *Réglages → Jeton d'accès* (coller le jeton, bouton « Coller le
  jeton »), ou **scan du QR code** d'appairage affiché par le PC
  (*Réglages → Scanner le QR d'appairage*) ; l'URL `?token=…` remplit aussi
  l'hôte, le port et le schéma HTTP(S) ;
- le jeton est conservé dans le **trousseau iOS** (`KixouKeychain`), jamais dans
  `UserDefaults` ;
- toutes les requêtes HTTP envoient `X-Kixou-Token`, le WebSocket utilise
  `?token=…` ;
- une réponse `401` (ou une fermeture WebSocket `4401`) affiche la bannière
  « Jeton d'accès requis » et ouvre l'écran de connexion ;
- le jeton est synchronisé avec le widget via l'App Group `group.com.kixou.control`.

Les liens de partage de fichiers (`/d/<token>`) sont publics par conception :
signature HMAC et expiration côté serveur, sans jeton d'accès. Ils sont révoqués
en même temps que le jeton (rotation).

Le bouton **Révoquer et régénérer le jeton** (*Réglages → Jeton d'accès*)
appelle `POST /api/auth/rotate` : le PC écrit un nouveau secret dans
`auth_token.txt`, l'app le remplace immédiatement dans le trousseau et tous les
autres clients appairés doivent saisir le nouveau jeton. Aucun redémarrage du
serveur n'est nécessaire.

Supprimer `auth_token.txt` côté PC force un ré-appairage de tous les clients.

## Face ID

Les actions destructrices (arrêt, redémarrage, veille, hibernation, verrouillage,
kill de processus) passent par `KixouBiometrics` (`LocalAuthentication`,
politique `.deviceOwnerAuthentication`) :

- si l'iPhone n'a ni code ni biométrie configurés, l'app laisse passer pour ne
  jamais s'enfermer dehors ;
- l'option est activée par défaut et désactivable dans les réglages
  (« Face ID pour les actions critiques ») ;
- les App Intents Siri n'appellent pas Face ID : Raccourcis gère sa propre
  confirmation (et l'arrêt demande une confirmation explicite).

## Découverte du PC

`KixouDiscovery` combine trois stratégies pour trouver le PC, que l'iPhone
soit sur le réseau de la Box ou sur le hotspot :

- **Bonjour** (`NetServiceBrowser`) liste les services `_http._tcp` du réseau
  local ;
- **balise UDP** (`KixouBeaconListener`) écoute le port 5354 : le PC diffuse
  `KIXOU1 {json}` toutes les 3 s et répond immédiatement à une sonde `KIXOU?`
  (envoyée en broadcast et en unicast). C'est le chemin le plus rapide et il
  fonctionne même quand le routeur filtre le multicast ;
- **balayage direct** : sonde `/api/health` sur la passerelle du hotspot
  (`192.168.137.1`), sur `kixou.local`, puis sur les 254 adresses de **chaque**
  sous-réseau actif de l'iPhone (Wi-Fi de la Box et hotspot), 48 en parallèle.

Chaque serveur trouvé affiche sa source (Box LAN, Hotspot, balise, mDNS,
Bonjour) et remplit l'adresse et le port dans les réglages : plus besoin de
taper l'IP. L'app mémorise le dernier serveur joignable et relance seule la
découverte au lancement ou au retour au premier plan si le PC ne répond pas.

## Réveil du PC (Wake-on-LAN)

Quand le PC est éteint, l'app ne peut joindre aucun serveur : elle envoie
elle-même le paquet magique (`KixouWakeOnLAN.swift`) en UDP broadcast depuis
le Wi-Fi de la maison. La MAC Ethernet et l'adresse de diffusion `/24` sont
mémorisées à la dernière connexion ; le bouton **Réveiller** apparaît dans la
bannière « PC injoignable » et dans l'onglet Réseau. Côté PC, la tâche de
démarrage arme la carte Realtek (`WakeOnMagicPacket`, `S5WakeOnLan`) et
désactive le démarrage rapide pour que le réveil depuis S5 fonctionne.

**Profil au réveil** : le sélecteur « Profil au réveil » (bannière et onglet
Réseau) mémorise `Ne rien changer`, `Stock`, `Light éco` ou `Ultra éco`. Après
l'envoi du paquet magique, l'app sonde `/api/health` toutes les 3 s (jusqu'à
3 min, en essayant l'adresse enregistrée, l'IP LAN connue puis
`kixou.local`) et poste le profil choisi sur `/api/profile` dès que le PC
répond. Le réglage est conservé dans `UserDefaults` ; une tâche d'arrière-plan
iOS laisse le temps nécessaire si l'app est mise en veille juste après le
réveil. Le PC démarre toujours en stock, puis bascule sur le profil demandé.

Le choix est aussi recopié sur le PC (`POST /api/system/wake-profile`) quand
l'app est connectée : si iOS tue l'app pendant le démarrage, le service
applique quand même le profil juste après le rétablissement stock, **une seule
fois**, puis remet le réglage à `Ne rien changer` pour ne pas peser sur les
redémarrages suivants. Le même sélecteur existe sur le dashboard web.

**Profil au démarrage** : le sélecteur « Profil au démarrage » (onglet Réseau)
choisit le profil que le PC adopte à **chaque** démarrage : `Stock`,
`Light éco` ou `Ultra éco`. Le choix est mémorisé dans `UserDefaults` et
recopié sur le PC (`POST /api/system/boot-profile`), puis relu via
`GET /api/system/boot-profile` à la connexion pour rester synchronisé avec le
dashboard web. Contrairement au profil au réveil (one-shot), il est durable ;
le profil au réveil reste prioritaire sur lui. Par défaut, le PC démarre en
`Stock`.

**Profil au démarrage** : juste au-dessus, le sélecteur « Profil au démarrage »
choisit le profil appliqué à **chaque** démarrage Windows (`Stock`, `Light éco`,
`Ultra éco`). Il est mémorisé dans `UserDefaults` et recopié sur le PC
(`POST /api/system/boot-profile`) ; le service l'applique une fois par boot,
après la restauration de sécurité stock. Contrairement au profil au réveil, ce
choix reste actif aux démarrages suivants, et le profil au réveil reste
prioritaire sur lui.

## Widgets

Cible `KixouWidgets` (WidgetKit, `AppIntentConfiguration`) :

- familles **petit** et **moyen** ;
- contenu : profil, CPU, températures, consommation, clients connectés, mode nuit ;
- widget **Scènes** : les quatre premières scènes du PC, applicables d'un geste
  via un App Intent (`POST /api/scenes/{id}/apply`) ;
- rafraîchissement ~15 min (2 min en cas d'erreur réseau) ;
- configuration par widget : adresse, port et jeton (repli si l'App Group n'est
  pas disponible).

L'app pousse ses réglages dans l'App Group et demande un rechargement du widget
(`KixouShared`, debounce) après chaque changement de connexion.

> **Build sideloadé** : sans profil de provisionnement autorisant
> `group.com.kixou.control`, l'extension ne peut pas lire les réglages de l'app.
> Saisir alors l'adresse et le jeton dans la configuration du widget (appui long
> sur le widget → *Modifier le widget*).

## Contrôles du Centre de contrôle

Six `ControlWidget` sont exposés par la même extension (`KixouControls.swift`) :

| Contrôle | Type | Endpoint |
| --- | --- | --- |
| **Verrouiller le PC** | bouton | `POST /api/system/lock` |
| **Mode nuit** | interrupteur (état lu sur le PC) | `POST /api/night/toggle`, `GET /api/night/status` |
| **Son du PC** | interrupteur (état lu sur la télémétrie) | `POST /api/peripherals/audio`, `GET /api/telemetry` |
| **RGB du PC** | interrupteur (état lu sur la télémétrie) | `POST /api/peripherals/rgb-blackout`, `GET /api/telemetry` |
| **Profil éco** | bouton | `POST /api/profile` (`ULTRA_ECO`) |
| **Scène Focus** | bouton | `POST /api/scenes/focus/apply` |

Ils lisent l'adresse et le jeton depuis l'App Group (`KixouShared`) : ils
fonctionnent donc **sans ouvrir l'app**. L'app recharge le contrôle concerné
après un changement (`ControlCenter.shared.reloadControls(ofKind:)`).

## Scènes (macros)

Une scène regroupe les réglages que l'on répète (« Gaming », « Focus »,
« Nuit », « Éco max »). Le backend les valide et les stocke dans `scenes.json`
(`core/scenes.py`) ; l'app ne fait qu'envoyer des actions.

- `GET /api/scenes` : liste des scènes ;
- `GET /api/scenes/current` : photo de l'état matériel courant, au format
  actions ;
- `POST /api/scenes` : création ou mise à jour (`id` optionnel) ;
- `POST /api/scenes/capture` : enregistre l'état courant comme nouvelle scène ;
- `DELETE /api/scenes/{id}` : suppression (les scènes intégrées restent
  modifiables mais sont protégées dans l'UI) ;
- `POST /api/scenes/reorder` : nouvel ordre d'affichage (`{"ids": [...]}`) ;
- `POST /api/scenes/{id}/apply` : application immédiate.

Les actions sont **partielles** : une clé absente laisse le réglage intact.
L'ordre d'application est nuit → profil → écran/luminosité/volume →
périphériques (RGB, LED, bouton power, Bluetooth, webcam) → QoS.

Dans l'app, la rangée de scènes vit sur l'accueil (`ScenesView.swift`) :
appui simple = appliquer, appui long = modifier, dupliquer, déplacer ou
supprimer, et « État actuel » ouvre l'éditeur pré-rempli avec la configuration
du PC. La duplication crée une copie modifiable, même depuis une scène intégrée.

## Flux d'écran

`ScreenView` ouvre un WebSocket persistant `GET /ws/screen` (auth par
en-tête, cookie ou `?token=`). Le serveur envoie d'abord un message `ready`,
puis des images JPEG binaires ; l'app peut envoyer des hints JSON
`{"fps":…,"quality":…,"monitor":…,"paused":…}` pour ajuster le flux.

- plafond 1–15 fps, qualité `low` / `medium` / `high`, moniteur `0` = « Tous »
  (bureau virtuel combiné) ;
- la capture tourne dans un thread dédié côté serveur ;
- le client mesure le FPS réel et affiche un badge `LIVE` / `n FPS` ;
- **qualité adaptative** (activée par défaut) : sous 3 fps l'app repasse en
  `low`, puis revient en `medium` après deux mesures stables au-dessus de 9 fps ;
- **trackpad réel** : un doigt déplace le curseur, deux doigts défilent,
  appui simple = clic gauche, appui long = clic droit ;
- **plein écran** : pincer pour zoomer (1×–4×), appui long = clic droit, bouton
  `1,0×` pour réinitialiser ;
- **clavier matériel** : un interrupteur capture les touches d'un clavier
  Bluetooth / physique (entrée, échap, tab, flèches, suppression…) et les envoie
  au PC ; le clavier logiciel reste disponible ;
- **presse-papiers** : bouton « Coller » pour envoyer le texte iOS au PC ;
- reconnexion automatique et bouton Pause/Reprendre ;
- **repli HTTP** : si aucune trame n'arrive en 3 s (socket bloqué par le
  routeur, un VPN ou le pare-feu), l'app interroge `GET /api/screen/frame`
  jusqu'à 2 fps et affiche le badge `CAPTURE` ; elle revient au WebSocket dès
  qu'il repart ;
- si le serveur ne connaît pas encore `/ws/screen` (build plus ancien), l'app
  affiche « redémarrez le serveur Kixou » et réessaie lentement ; un jeton
  invalide (close 4401 / HTTP 401) ouvre l'écran d'appairage ;
- repli « Peek 3 s » pour une capture ponctuelle.

## Notifications push (APNs)

`core/push_apns.py` relaie les alertes du hub (watchdog thermique, intrusion,
seuils) vers l'iPhone via APNs : JWT ES256, HTTP/2 (`httpx` + `h2`) et
registre `push_devices.json`.

Côté serveur, les clés sont lues dans l'environnement :

| Variable | Rôle |
| --- | --- |
| `KIXOU_APNS_KEY_PATH` | chemin vers la clé `AuthKey_XXXXXXXXXX.p8` |
| `KIXOU_APNS_KEY_ID` | identifiant de la clé APNs (10 caractères) |
| `KIXOU_APNS_TEAM_ID` | identifiant d'équipe Apple |
| `KIXOU_APNS_TOPIC` | bundle de l'app (`com.kixou.control` par défaut) |
| `KIXOU_APNS_ENV` | `sandbox` (défaut) ou `production` |

Sans clés, `GET /api/push/apns/status` renvoie `configured: false` et les
envois sont simplement ignorés — le reste du hub continue de fonctionner.

Côté app, « Activer les notifications » demande l'autorisation puis
`registerForRemoteNotifications()` ; le jeton reçu est envoyé à
`POST /api/push/apns/register`. Un bouton « Tester » déclenche
`POST /api/push/apns/test`. L'entitlement `aps-environment` est présent dans
`KixouControl.entitlements` (à passer en `production` pour un build distribué).

Les notifications locales sont catégorisées (`thermal`, `intruder`, `hotspot`,
`boot`) et embarquent une destination (`route`) : toucher une alerte thermique
ouvre l'écran distant, une intrusion ouvre l'onglet Système. Le delegate relaie
la route à `ContentView`, qui bascule d'onglet ou présente l'écran concerné.

## Hors ligne, profils de serveurs et onboarding

- **File d'attente hors ligne** : quand une action idempotente échoue pour une
  erreur réseau, elle est stockée dans `UserDefaults` et rejouée automatiquement
  à la reconnexion (`/api/health` de nouveau joignable). Les actions
  destructrices ou positionnelles (arrêt, redémarrage, terminal, kill, exécution
  de fichier, rotation de jeton…) ne sont jamais rejouées. La bannière affiche
  le nombre d'actions en attente avec un bouton « Rejouer ».
- **Profils de serveurs** : *Réglages → Serveurs enregistrés* mémorise plusieurs
  adresses (hotspot, Box, PC distant) avec leur port, leur schéma et leur jeton
  dans le trousseau. Un appui bascule immédiatement la connexion ; le profil
  actif est coché et peut être supprimé.
- **Onboarding** : au premier lancement, trois pages expliquent la connexion au
  hotspot, l'appairage par jeton / QR et les fonctions principales (écran,
  scènes, file hors ligne). « Passer » ou la dernière page marque l'app comme
  configurée (`kixou_onboarded`).

## Fichiers : aperçu, renommage, exécution

- import multiple (`allowsMultipleSelection`) avec envoi séquentiel et la même
  barre de progression ;
- **QuickLook** sur n'importe quel fichier du dropzone (téléchargement dans le
  dossier temporaire puis aperçu natif) ;
- menu contextuel : ouvrir sur le PC, partager (lien HMAC), renommer
  (`POST /api/dropzone/rename`), exécuter (`POST /api/dropzone/execute/{name}`)
  après confirmation, supprimer ;
- le renommage refuse les séparateurs de chemin et les collisions côté serveur.

## Test de débit et score éco

- **Débit iPhone ↔ PC** (*Réseau → Test de débit*) : latence sur `/api/health`,
  téléchargement de 2 Mo incompressibles (`GET /api/network/speedtest`) et envoi
  du même volume (`POST /api/network/speedtest`), affichés en Mbps.
- **Score éco** (*Énergie*) : pourcentage de watts économisés par rapport à la
  baseline stock, avec projections jour / mois / an au tarif courant.
- **Processus** : recherche locale par nom et tri par CPU, RAM ou nom.
- **Configuration** : import d'un fichier JSON via le sélecteur iOS en plus du
  collage de texte.

## Live Activity (Dynamic Island)

`KixouActivity.swift` définit deux Live Activities, dont les attributs sont
partagés entre l'app et l'extension (`ios/KixouWidgets`) :

- **Arrêt programmé** : démarrée après `POST /api/system/shutdown` avec un
  délai > 0. Compte à rebours `Text(timerInterval:)` sur l'écran verrouillé et
  dans la Dynamic Island (régions compacte, minimale et étendue), heure
  d'extinction, et bouton **Annuler** (`KixouShutdownCancelIntent`) qui appelle
  `/api/system/shutdown-cancel` puis referme l'activité ; si le PC est
  injoignable, l'îlot affiche l'erreur. L'activité est aussi terminée au
  redémarrage, à l'arrêt d'urgence ou à l'annulation depuis l'app. Rendu dans
  `ios/KixouWidgets/KixouShutdownActivity.swift`.
- **PC en direct** : activée par le commutateur *Console → PC en direct*.
  L'îlot étendu et l'écran verrouillé montrent CPU, GPU, RAM, température
  (rouge à partir de 85 °C ; l'îlot compact affiche alors la température),
  watts, profil et mode nuit, avec cinq actions qui parlent au PC directement
  (`KixouPcLiveIntents.swift`) : Nuit, Éco/Stock (bascule STOCK ↔ ULTRA_ECO
  depuis n'importe quel profil), Son (muet), Écran (veille / réveil des
  moniteurs) et Verrouiller. Hors ligne, un bouton **Réessayer** relit
  `/api/telemetry` sans ouvrir l'app. Rendu dans
  `ios/KixouWidgets/KixouPcActivityWidget.swift`.

## Partage invités

Deux écrans de partage, sans exposer le jeton d'accès :

- **Wi-Fi** (*Réseau → Partager le Wi-Fi (QR)*) : `GET /api/hotspot/share`
  renvoie le SSID et le mot de passe, l'app génère le QR standard
  `WIFI:T:WPA;S:…;P:…;;`. Si Windows masque le mot de passe
  (`••••••••`), l'app l'indique au lieu d'afficher un QR faux.
- **Fichiers** (*Fichiers → icône Partager*) : `POST /api/dropzone/share`
  crée un lien signé HMAC valable 10 minutes (`/d/<token>`), affiché en QR,
  copiable et partageable via la feuille iOS. Toute personne sur le même
  réseau peut télécharger le fichier jusqu'à expiration ; le lien est révoqué
  si le jeton d'accès change.

## Siri et Raccourcis

`Intents.swift` expose quatre App Intents (et leurs phrases Siri, dans
`SideInstallerShortcuts`) :

| Action | Effet |
| --- | --- |
| **État du PC** | Lit `/api/telemetry` et dicte profil, CPU, températures, consommation. |
| **Verrouiller le PC** | `POST /api/system/lock`. |
| **Éteindre le PC** | Confirmation obligatoire puis `POST /api/system/shutdown`. |
| **Mode nuit** | Active ou coupe le mode nuit (`/api/night/toggle`). |

Les intents lisent directement `UserDefaults` + trousseau (sans passer par l'UI)
et signalent un jeton manquant par un dialogue explicite.

**Localisation** : les titres, descriptions, titres de paramètres, catégories,
mots-clés, résumés, entités et énumérations des App Intents (Kixou, Side
Installer et SideStore intégré) sont des clés des tables
`Resources/{fr,en,es,it,vi,zh-Hans,ja,ko,pt,tr}.lproj/Localizable.strings` de
l'app ; celles du widget et des contrôles sont dans
`ios/KixouWidgets/Resources/{fr,en,es,it,vi,zh-Hans,ja,ko,pt,tr}.lproj/Localizable.strings`.
Les 15 phrases des 10 raccourcis du `AppShortcutsProvider` sont localisées par
`ios/KixouControl/Resources/{fr,en,es,it,vi,zh-Hans,ja,ko,pt,tr}.lproj/AppShortcuts.strings`
(jetons `${applicationName}`, `${place}`, `${app}`). Les 8 langues SideInstaller
(`es, it, vi, zh-Hans, ja, ko, pt, tr`) reprennent la terminologie des tables
`*Strings.swift` de SideInstaller (`SpanishStrings.swift`, …, `TurkishStrings.swift`),
et les 15 clés d'interface que ces tables traduisent déjà (Name, Version, App,
Release, Stable, Nightly, Install, Pairing, Device, etc.) gardent leur valeur
mot pour mot. `zh-Hans` couvre le chinois simplifié et `pt` toutes les variantes
du portugais (traduction brésilienne), comme la table de l'app. Le système
choisit la langue d'après la langue de l'iPhone (ou la langue par app), pas le
sélecteur *Langue* de l'app. `appintentsmetadataprocessor` ne lit que les
littéraux du code : les littéraux source restent donc en français pour Kixou et
en anglais pour SideInstaller, et chaque clé existe dans les dix tables. Les
littéraux SwiftUI de l'app qui égalent une clé (`Version`, `Port`, `App`,
`Stable`, `Nightly`, `Bundle ID`, …) passent par `String(...)` ou
`Text(verbatim:)` pour rester dans la langue de l'écran.

Côté CI, `Metadata.appintents` de l'app n'est plus remplacé par celui de
SideStoreApp : `extract.actionsdata` fusionne les actions de SideStore
(`RefreshAllIntent`, `RefreshAllAppsWidgetIntent`) avec celles de l'app, en
gardant le `AppShortcutsProvider` et ses 10 raccourcis.

## Architecture

| Fichier | Rôle |
| --- | --- |
| `KixouControlApp.swift` | Point d'entrée SwiftUI, injection de `KixouAPI`. |
| `KixouShell.swift` | Coque Kixou : `KixouRouter` (onglet actif), `KixouActionFace`, `KixouNavButton` et `KixouNavValueButton`. |
| `ContentView.swift` | Coque native : `TabView` système à cinq onglets (Console, Apps, Puissance, Tweaks, Autre) avec `NavigationStack` par onglet, bannières hors-ligne / appairage natives, bouton de connexion en barre d'outils, écran de réglages. |
| `WorkSlop/Views/WorkSlopTweaksView.swift` | Un groupe de tweaks (interrupteurs + fiche Détails) et l'accès aux fichiers PosterBoard. |
| `WorkSlop/Views/WorkSlopIconsView.swift` | Icônes personnalisées : éditeur et galeries iOS 18 (Clair, Sombre, Teinté, 7 teintes). |
| `WorkSlop/Views/WorkSlopPosterBoardView.swift` | Fichiers PosterBoard : import / suppression `.tendies` et `.batter`. |
| `WorkSlop/Views/WorkSlopAirFlitView.swift` | AirFlit : thème `.passthm` et image de carte Wallet (méthode AirCard). |
| `WorkSlop/Views/WorkSlopApplyView.swift` | Appliquer : contrôles, attestations, exécution du moteur, progression, annulation, journal, redémarrage. |
| `WorkSlop/Views/WorkSlopHelpViews.swift` | Guide de configuration, fiche tunnel VPN, à propos / risques / crédits / licence. |
| `WorkSlop/Views/WorkSlopSupport.swift` | Catalogue des groupes FR, textes d'aide et lignes partagées du thème Console. |
| `KixouAPI.swift` | Client HTTP complet (URLSession) avec jeton, profils de serveurs, file hors ligne, flux WebSocket `/ws/telemetry` (+ `?token=`) avec repli polling 2,5 s, flux d'écran `/ws/screen`, qualité adaptative, scènes (tri/duplication), enregistrement APNs, gestion `401`/`4401`, historique des graphes, upload multipart, test de débit, terminal (ANSI/historique/favoris), toasts. |
| `Models.swift` | Modèles `Codable` alignés sur les réponses réelles de `ui/web_dashboard.py`. |
| `Theme.swift` | Design system natif iOS : couleurs sémantiques clair/sombre (`systemGroupedBackground`, `label`, `separator`, `systemBlue`), cartes = sections groupées, boutons SwiftUI `.borderedProminent`/`.bordered`, `ProgressView`, `Picker` segmenté, `Toggle`/`Slider` natifs, toasts en matériau système, retour haptique, feuille de partage, police `Font.kixou` (Dynamic Type). |
| `Formatters.swift` | Formatage watts / °C / % / Mbps / € / kWh / octets. |
| `Notifications.swift` | Notifications locales natives catégorisées (watchdog thermique, intrusion Wi-Fi), deep links vers les écrans, affichage en premier plan et pont du jeton APNs vers `KixouAPI`. |
| `OnboardingView.swift` | Parcours de premier lancement : connexion, appairage, fonctions principales. |
| `Keychain.swift` | Lecture/écriture du jeton dans le trousseau (`kSecClassGenericPassword`). |
| `Biometrics.swift` | Porte Face ID / Touch ID pour les actions critiques. |
| `Discovery.swift` | Découverte du PC : Bonjour `_http._tcp` + balayage `/api/health` du hotspot et du sous-réseau Box. |
| `KixouShared.swift` | Réglages partagés app ↔ widget via l'App Group (avec repli `UserDefaults.standard`). |
| `KixouActivity.swift` | Attributs et pilotage des Live Activities « arrêt programmé » et « PC en direct » (`ActivityKit`). |
| `QRScannerView.swift` | Scanner AVFoundation, feuille d'appairage et parsing de l'URL `?token=…`. |
| `ShareViews.swift` | Feuilles « Partager le Wi-Fi » (QR `WIFI:`) et « Partager le fichier » (lien signé + QR). |
| `Intents.swift` | App Intents Siri/Raccourcis (métadonnées localisées dans `Resources/{fr,en,es,it,vi,zh-Hans,ja,ko,pt,tr}.lproj/Localizable.strings`). |
| `QRCodeView.swift` | QR code CoreImage de l'URL du serveur. |
| `Assets.xcassets` | Icône d'application 1024 px, couleur d'accent, logo. |
| `HomeView.swift` | Console native en `List` groupée : consommation murale et profil, live, mesure, pilotage, scènes, protection thermique et énergie. |
| `AppsView.swift` | Onglet Applications natif : totaux système, carte graphique, énergie par app, liste avec `.searchable`, tri et actions dans un `Menu`, fermeture de processus. |
| `AutreView.swift` | Onglet Autre (ex-`MoreView`) : annuaire universel en sections natives avec `.searchable` (toutes les catégories, tous les onglets et tous les écrans), connexion et version. |
| `PowerView.swift` | Onglet Puissance natif : profil segmenté, relevé, limites GPU/CPU, graphes `Charts`, matrice 24 threads, watchdog. |
| `NightView.swift` | Mode nuit, planificateur, écran, cutoffs clavier/souris, sous-systèmes, média, automatisation. |
| `NetworkView.swift` | Double réseau, catégorie, endpoints, WOL, hotspot, SSID Bbox, sécurité Wi-Fi, whitelist, QoS, ping, test de débit, journal. |
| `ScreenView.swift` | Flux d'écran temps réel (`/ws/screen`) + clic tactile, trackpad 1/2 doigts, clavier logiciel et matériel, zoom plein écran, qualité adaptative, lanceur d'apps, terminal PowerShell avec historique et favoris. |
| `ScenesView.swift` | Rangée de scènes de l'accueil (appui = appliquer) et éditeur complet avec capture de l'état courant. |
| `FilesView.swift` | Dropzone (garde disque, upload multiple, téléchargement, QuickLook, renommage, exécution, ouverture PC, suppression) et presse-papiers partagé. |
| `LeanView.swift` | Atelier Lean 4 : éditeur monospace, exemples, symboles, Exécuter / Arrêter et résultat détaillé. |
| `LeanSupport.swift` | Modèles `Decodable` de l'API Lean (`LeanStatus`, `LeanRunResult`, `LeanStopResult`) et catalogue d'exemples / symboles. |
| `IOSTweaks/IOSTweaksHomeView.swift` | Hub fusionné **Tweaks** (onglet Tweaks, poussé depuis Autre) : WorkSlop + Erosion + GestaltX — appareil et accès (pairing, tunnel VPN, respring), MobileGestalt, thèmes et système, Appliquer, groupes WorkSlop, aide, conteneurs ; `TweakRoute` unique (Erosion / GestaltX + WorkSlop) et `initialRoute`. |
| `IOSTweaks/GestaltPresetsView.swift` | Préréglages MobileGestalt : catégories, Dynamic Island, nom, région / modèle, WAPI / cache, apply, import / export. |
| `IOSTweaks/GestaltChangesView.swift` | Revue avant / après des champs et des indicateurs CacheData. |
| `IOSTweaks/GestaltFieldsView.swift` | MG Control : liste, recherche et éditeur typé des champs CacheExtra. |
| `IOSTweaks/GestaltBackupsView.swift` | Sauvegardes : créer, restaurer, ouvrir, exporter, supprimer, identité matérielle. |
| `IOSTweaks/GestaltLogsView.swift` | Journal MobileGestalt et journal général. |
| `IOSTweaks/GestaltTweaksStore.swift` | Magasin MobileGestalt (lecture, apply, restauration, sauvegardes). |
| `IOSTweaks/PosterBoardTweaksView.swift`, `PosterBoardTweaksStore.swift` | Wallpapers PosterBoard : import `.tendies`, apply, reset, Clear Collections, paquets vidéo générés. |
| `IOSTweaks/WallpaperVideosView.swift`, `WallpaperVideos.swift` | Wallpapers vidéo : choix Photos, aperçu en boucle, conversion VideoCAML, création du paquet. |
| `IOSTweaks/LaunchArtworkViews.swift` | Images de lancement : liste des apps, aperçu, photo, apply, restauration, sauvegarde Photos. |
| `IOSTweaks/AppAudioViews.swift` | Audio des apps : liste des sons, écoute, remplacement, restauration, nouveau son par nom exact. |
| `IOSTweaks/DialerThemerView.swift`, `DialerThemeStore.swift` | Dialer Themer : thèmes ZIP, aperçu, tailles, apply, reset. |
| `IOSTweaks/ConfigTweaksView.swift`, `ConfigTweaksStore.swift` | Footnote écran verrouillé et supervision. |
| `IOSTweaks/FileBrowserTweaksView.swift`, `FileBrowserSupport.swift` | Explorateur de fichiers, favoris, édition texte / plist, import / export. |
| `IOSTweaks/IOSTweaksComponents.swift`, `IOSTweaksSupport.swift`, `NeoSpringView.swift` | Composants UI, journal, accès worse_query, ZIP, conteneurs, respring. |
| `IOSTweaks/GestaltMoon/` | Fusion GestaltMoon : préférences cachées (SpringBoard, Appareil photo, Expérimental, Liquid Glass, Mises à jour logicielles), pastilles d'app (FrontBoard SQLite), résolution d'écran (Displays.json), restrictions / supervision (profils de configuration), tonalités d'appel (AirBeep), Liquid Glass de X, barre d'état (statusBarOverrides / StatusBarOverrides.archive), préréglages d'écran d'accueil, fond d'écran CarPlay (CPBitmap), nettoyeur de caches et de journaux, actions système (Screen Time, NanoRegistry) ; `GestaltMoonStrings.swift` (français), `GestaltMoonSupport.swift` (Hotd0g sur worse_query), `Resources/Displays.json`, `Resources/SilentTones/`. |
| `IOSTweaks/Engine/` | Moteur : worse_query, pathleak, helpers GestaltX / LaunchServices, LaunchArtwork, AppSound, ContainerOriginals, CustomizationSupport, GestaltDocument, Capabilities, bridging header, KITHelpers ; `Resources/VideoCAML` et licences. |
| `EnergyView.swift` | Anneau de score éco, projections jour / mois / an, historique 24 h / 7 j, graphe, totaux, tarif, export CSV et économies vs baseline. |
| `SystemView.swift` | Redémarrage, veille/hibernation/verrouillage, arrêt programmé, processus (recherche/tri), diagnostics, restauration, alertes, HTTPS, config (texte + fichier JSON). |
| `../KixouWidgets/KixouStatusWidget.swift` | Widget WidgetKit (provider, configuration, vues). |
| `../KixouWidgets/KixouWidgetClient.swift` | Lecture de `/api/telemetry` avec jeton pour le widget. |
| `../KixouWidgets/KixouControls.swift` | Contrôles du Centre de contrôle (verrouillage, mode nuit, profil éco, scène Focus). |
| `../KixouWidgets/KixouScenesWidget.swift` | Widget « Scènes » et App Intent d'application d'une scène. |
| `../KixouWidgets/KixouShutdownActivity.swift` | Rendu et bouton Annuler de la Live Activity « arrêt programmé » (écran verrouillé + Dynamic Island). |
| `../KixouWidgets/KixouPcActivityWidget.swift` | Rendu de la Live Activity « PC en direct » : métriques, actions, alerte chaleur, réessai hors ligne. |
| `../KixouWidgets/KixouPcLiveIntents.swift` | Boutons de la Dynamic Island (Nuit, Éco/Stock, Son, Écran, Verrouiller, Réessayer) et relecture de la télémétrie. |

## Branding

L'icône et le logo sont générés par `ios/tools/make_branding.py` (Pillow) :

- `AppIcon-1024.png` : icône opaque 1024×1024, plein cadre (iOS applique le masque arrondi) ;
- `ControlCenterLogo.imageset` : marque transparente 1x/2x/3x utilisée dans l'en-tête.

Relancer `python ios/tools/make_branding.py` après une modification de la palette.

## Fonctionnement réseau

- Toutes les requêtes passent par `URLSession` en HTTP(S) direct vers le PC,
  avec l'en-tête `X-Kixou-Token`.
- `Info.plist` autorise le cleartext LAN (`NSAllowsArbitraryLoads` +
  `NSAllowsLocalNetworking`) et documente l'accès au réseau local.
- La télémétrie arrive en priorité par le WebSocket `/ws/telemetry?token=…`.
  Si le flux se coupe, l'app bascule automatiquement sur un polling HTTP
  (`/api/telemetry`) toutes les 2,5 s puis retente le WebSocket.
- Une réponse `401`/`403` ou une fermeture `4401` déclenche l'écran d'appairage ;
  aucune reconnexion n'est tentée tant que le jeton n'est pas saisi.
- Les actions renvoient un toast de succès/erreur avec retour haptique ; les
  erreurs HTTP du backend (`{"error": ...}`) sont affichées telles quelles.
- Une bannière « PC injoignable » apparaît sous l'en-tête avec un bouton de
  reconnexion immédiat. Une fois masquée (×), elle reste cachée pendant le
  délai réglé dans « Connexion au PC » › « Bandeau « PC injoignable » »
  (1 à 240 minutes, 15 par défaut, `KixouAPI.offlineBannerReappearMinutes`),
  même si le texte d'erreur change entre-temps, puis revient d'elle-même si le
  PC ne répond toujours pas (`offlineBannerHiddenAt`,
  `waitForOfflineBannerReappear`). Si la réapparition est désactivée
  (`KixouAPI.offlineBannerReappears`), elle ne revient qu'après une reconnexion
  au PC ou au prochain lancement de l'app (le réglage reste désactivé). Les deux réglages sont mémorisés
  (`kixou_offline_banner_minutes`, `kixou_offline_banner_reappears`).

## Couverture fonctionnelle

Tous les endpoints utilisés par le dashboard web sont exposés dans `KixouAPI` :
profils et limites, affichage et périphériques (audio on/off, RGB libre
`#RRGGBB`, action du bouton power), média, mode nuit et planificateur,
watchdog, automatisation, hotspot (config, Bbox, whitelist, events,
auto-start), réseau (mode, catégorie, WOL, ping, endpoints, test de débit), QoS,
sécurité Wi-Fi,
écran (frame, clic, clavier, texte, souris, boutons, molette, topologie, peek),
apps (liste, lancement, fermeture, apps personnalisées), terminal (ANSI,
historique, favoris), dropzone (liste, upload multiple, download, QuickLook,
renommage, exécution, suppression, ouverture), presse-papiers, énergie
(summary, config, CSV, savings, score éco), alertes (config, test), HTTPS
(status, génération, CA), diagnostics, dry-run de restauration, export/import de
configuration (texte ou fichier), rotation du jeton, réordonnancement et
duplication de scènes, processus (top, recherche/tri, kill, shed/restore bloat)
et alimentation système (reboot, shutdown, cancel, sleep, hibernate, lock,
emergency shutdown) et Lean 4 (status, run, stop). Les écrans Tweaks iOS
(MobileGestalt, PosterBoard, Dialer, Configuration, Fichiers) fonctionnent
localement sur l'iPhone, sans appel au backend.

Les alertes thermiques du watchdog et les intrusions Wi-Fi sont aussi relayées en
notifications locales iOS lorsque l'app est active. Le backend n'expose pas
d'APNs : les notifications en arrière-plan restent assurées par le Web Push du
dashboard web et les canaux Telegram / Discord / ntfy.
