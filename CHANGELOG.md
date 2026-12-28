# Changelog

Toutes les évolutions notables du Control Center. Format inspiré de
[Keep a Changelog](https://keepachangelog.com/fr/1.1.0/) ; le projet n'a pas
encore de version numérotée, les sections sont datées.

## 2026-12-28

### Métadonnées Siri dans 10 langues (4.4, build 64)

- **Huit langues SideInstaller en plus** : les tables système des métadonnées
  App Intents, phrases Siri et widgets existent maintenant aussi en espagnol
  (`es`), italien (`it`), vietnamien (`vi`), chinois simplifié (`zh-Hans`),
  japonais (`ja`), coréen (`ko`), portugais (`pt`, traduction brésilienne) et
  turc (`tr`), en plus de `fr` et `en` :
  `ios/KixouControl/Resources/{es,it,vi,zh-Hans,ja,ko,pt,tr}.lproj/Localizable.strings`
  (192 clés) et `AppShortcuts.strings` (15 phrases),
  `ios/KixouWidgets/Resources/{es,it,vi,zh-Hans,ja,ko,pt,tr}.lproj/Localizable.strings`
  (41 clés). La terminologie reprend celle des tables `*Strings.swift` de
  SideInstaller (`SpanishStrings.swift`, …, `TurkishStrings.swift`) ; les 15
  clés d'interface déjà traduites dans ces tables (Name, Speed, Walk, Cycle,
  Drive, Version, App, Release, Stable, Nightly, Install, Pairing, Device,
  connected, Show Developer Mode in Settings) reprennent leur valeur exacte.
  `Start` (point de départ d'un itinéraire) est traduit à part : la table
  SideInstaller l'utilise pour le bouton « Commencer ».
- **Langues système** : `zh-Hans.lproj` couvre le chinois simplifié (le chinois
  traditionnel retombe sur le français, comme les autres langues non fournies) ;
  `pt.lproj` couvre toutes les variantes du portugais avec la traduction
  brésilienne, comme la table de l'app. Les métadonnées suivent toujours la
  langue de l'iPhone (ou la langue par app), pas le sélecteur *Langue* de l'app.
- **Littéraux SwiftUI délocalisés** : `LabeledContent("Version")` (AutreView),
  `TextField("Port")` (KixouContentView), `Picker("Version")` (SideInstallerUI),
  `Text("Stable")` / `Text("Nightly")` (SideInstallerToolsUI),
  `Section("App")` (AppAudioViews), `Text("App")` (LiveContainerView) et trois
  libellés de l'interface SideStore (`Text("Name")`, `Text("Version")`,
  `Label("Import Pairing File")`) passent par `String(...)` ou
  `Text(verbatim:)` : ces textes restent dans la langue de leur écran au lieu
  d'être traduits par les nouvelles tables système.
- La CI vérifie la présence des tables `.lproj` des 10 langues dans l'IPA.
- *Non vérifié sur iPhone (la CI ne fait que compiler)* : rendu réel des titres,
  descriptions et phrases Siri dans les 10 langues.

### Métadonnées Siri localisées (4.4, build 63)

- **Tables système fr / en** : `ios/KixouControl/Resources/{fr,en}.lproj/Localizable.strings`
  (192 clés) et `ios/KixouWidgets/Resources/{fr,en}.lproj/Localizable.strings`
  (41 clés) portent les titres, descriptions, paramètres, catégories, mots-clés,
  résumés de paramètres, entités et énumérations des App Intents, ainsi que les
  noms et descriptions des contrôles et widgets dans les galeries système. Le
  français reste la langue source des métadonnées Kixou (traduites en anglais)
  et l'anglais celle des actions SideInstaller et SideStore (traduites en
  français avec la terminologie de `FrenchStrings.swift`).
- **Phrases Siri** : `ios/KixouControl/Resources/{fr,en}.lproj/AppShortcuts.strings`
  (15 phrases des 10 raccourcis du `AppShortcutsProvider`, jetons
  `${applicationName}`, `${place}` et `${app}` conservés) pour que Siri
  reconnaisse et affiche les phrases dans la langue de l'iPhone.
- **Métadonnées App Intents conservées** : la CI ne remplace plus
  `KixouControl.app/Metadata.appintents` par celui de SideStoreApp ; les actions
  de SideStore (`RefreshAllIntent`, `RefreshAllAppsWidgetIntent`, …) sont
  fusionnées dans `extract.actionsdata`, en gardant les intents Kixou et
  SideInstaller, le `AppShortcutsProvider` et ses 10 raccourcis (plafond Apple).
- **Langue** : ces métadonnées suivent la langue système de l'iPhone (et la
  langue par app des Réglages), pas le sélecteur *Langue* de l'app
  (`KixouLanguageStore`, réservé aux textes rendus par l'app).
- La CI vérifie la présence des tables `.lproj` et des `extract.actionsdata`
  dans l'IPA.
- *Non vérifié sur iPhone (la CI ne fait que compiler)* : rendu réel des titres,
  descriptions et phrases Siri dans Raccourcis, Siri et les galeries de widgets,
  en français et en anglais.

### Reste de GestaltMoon dans Tweaks (4.4, build 62)

- **Cinq outils GestaltMoon manquants** ajoutés à la section « GestaltMoon » du
  hub Tweaks (`IOSTweaks/IOSTweaksHomeView.swift` : routes `statusBar`,
  `homePresets`, `carPlay`, `cleaner`, `systemActions`), sur l'accès
  `worse_query` de Kixou, avec les libellés d'origine (`GMText`) et des
  sauvegardes dans `Application Support/KixouTweaks/GestaltMoon/` :
  - **Barre d'état** (`StatusBarView`, `StatusBarModel`, `StatusBarStore`,
    `StatusBarArchive`, `BinaryPlist`, `StatusPresetsSection`) : opérateur
    (nom principal, second SIM, type de réseau), horloge, pourcentage de
    batterie, barres cellulaire / second SIM / Wi-Fi, icônes masquées (VPN,
    localisation, verrouillage d'orientation, alarme, sonnerie coupée, Focus,
    Bluetooth) sur iOS 27+, aperçu, préréglages nommés, réinitialisation d'un
    élément, diagnostic. Écrit `statusBarOverrides` (struct C, `StatusBar.m`
    de GestaltMoon/Nugget) ou `StatusBarOverrides.archive` (archive binaire
    `NSKeyedArchiver` reconstruite et validée avant écriture, relue après),
    sauvegarde l'original avant la première écriture, restaure les deux
    formats. Pas de respring proposé après une écriture/restauration archive
    iOS 27 (redémarrage requis).
  - **Préréglages d'écran d'accueil** (`HomePresetView`, `HomePresetModel`,
    `HomePresetStore`) : enregistre `IconState.plist` et
    `DesiredIconState.plist` sous un nom, liste, applique (écriture brute
    `open`/`write`/`fsync` + respring proposé) et supprime par glissement.
  - **Fond d'écran CarPlay** (`CarPlayWallpaperView`, `CarPlayWallpaperStore`,
    `CPBitmapTemplate`, `CCBitmapWriter.h/.m`) : emplacements Sombre / Clair
    du cache `com.apple.CarPlayWallpaper`, aperçus, photo au `PhotosPicker`
    rendue à la taille exacte (écrivain CPBitmap système sinon modèle
    `CPBitmapTemplate`), ordre des canaux BGRA/RGBA, sauvegarde de l'original
    et restauration, guide de démarrage rapide.
  - **Nettoyeur** (`CleanerView`, `CleanerModel`, `CleanerStore`,
    `ContainerLookup`) : analyse des caches par app (Données d'app, Groupes
    d'apps, Extensions : `Library/Caches` + `tmp`), taille par élément, tout
    nettoyer ou un par un, dossier `Library/Logs` (taille, analyse,
    nettoyage), progression déterminée, noms résolus par métadonnées de
    conteneur / LaunchServices / Info.plist.
  - **Actions système** (`SystemActionsView`, `SystemActionsStore`) :
    neutraliser / restaurer Screen Time Agent (`ScreenTimeAgent.plist` et
    `com.apple.ScreenTimeAgent.plist` déplacés en `.bak`), activer la
    compatibilité watchOS / restaurer `com.apple.NanoRegistry.plist` (clés
    d'appairage), sauvegarde avant modification.
- Chaînes ajoutées : table anglaise à 2 454 entrées (copie widget identique) ;
  les nouveaux écrans réutilisent les clés anglaises d'origine de
  `GestaltMoonStrings.fr` via `GMText`.
- *Non vérifié sur iPhone (la CI ne fait que compiler)* : écriture réelle des
  fichiers SpringBoard, conteneur CarPlay, caches et préférences système,
  rendu CPBitmap et effets après respring/redémarrage.

### Langue anglaise dans les Réglages (4.4, build 61)

- **Sélecteur de langue** dans Réglages › Connexion au PC : section *Langue*
  (Français / English, `Picker` segmenté lié à `KixouLanguageStore.shared`).
  Le changement s'applique immédiatement à toute l'interface, sans redémarrage
  (`.id(language.language)` sur la racine de `KixouContentView`), et au widget
  via l'App Group (`kixou_language`).
- **Socle de localisation** `KixouLocalization.swift` : `KixouLanguage`,
  `KixouLanguageStore` (ObservableObject partagé), `KixouEnglishStrings`
  (table chargée depuis `Resources/EnglishStrings.json`, 2 434 entrées) et le
  helper global `T(_ fr: String, _ args: CVarArg...)` qui renvoie l'anglais
  quand la langue est English ou le français d'origine sinon ; les marqueurs
  `%@` / `%%` sont remplis par `String(format:)`.
- **Chaînes de l'app** : les littéraux français de l'interface (racine,
  `IOSTweaks/` hors catalogues de données, `WorkSlop/`, `LiveContainer/`
  top-level, widget) passent par `T(...)` — libellés, boutons, titres, alertes,
  toasts, messages d'erreur et formats interpolés (ex. `T("Restauration… %@ %%",
  ...)`). Les identifiants (clés `SBTweak`, `featureID`, slugs, UUID, symboles
  SF, codes pays) restent des littéraux non traduits.
- **Terminologie d'origine** : les traductions anglaises reprennent les termes
  des dépôts sources — GestaltX (*MobileGestalt Editor*, *Capabilities*,
  *Apply Changes*, *Respring Required*, *Session Log*, *Pending Changes*…),
  Erosion (*Config Tweaks*, *Custom Resolution*, *Glass Appearance*, *Revert
  Tweaks*…), Pocket Poster (*wallpaper pack*, *Collections*…), WorkSlop /
  AirFlit / NeoSpring, SideStore / SideInstaller / LiveContainer, Kixou
  Control Center.
- **GestaltMoon** : `GMText(_:)` renvoie la clé anglaise d'origine quand la
  langue est English et `GestaltMoonStrings.fr[key]` en français (l'UI
  GestaltMoon suit donc le sélecteur sans table supplémentaire).
- Le widget (`KixouWidgets`) compile `KixouLocalization.swift` et embarque sa
  copie de `Resources/EnglishStrings.json`.
- Les métadonnées AppIntents / WidgetKit (titres et descriptions d'intents
  Siri, titres de paramètres, noms des contrôles et widgets dans les galeries
  système) restent des littéraux français : `appintentsmetadataprocessor` les
  lit à la compilation et exige une chaîne littérale. Les libellés rendus à
  l'écran (`Label(T(...))`, dialogues, vues du widget) suivent bien la langue.
- *Non vérifié sur iPhone (la CI ne fait que compiler)* : rendu réel du
  sélecteur et bascule live de chaque écran, y compris les vues présentées en
  feuille (Réglages) et le widget.

### Fusion de GestaltMoon dans Tweaks iOS (4.4, build 60)

- **Nouvelle section « GestaltMoon »** dans le hub Tweaks
  (`IOSTweaks/IOSTweaksHomeView.swift` : routes `hiddenPrefs`, `hiddenTool`,
  `badges`, `resolution`, `restrictions`, `callTones`, `xGlass`) qui porte les
  fonctions de l'app GestaltMoon (eliyaabouei-cloud, GPL-3.0) sur l'accès
  `worse_query` de Kixou, avec ses libellés français (`GestaltMoonStrings.fr`,
  helper `GMText`) et des sauvegardes dans
  `Application Support/KixouTweaks/GestaltMoon/` :
  - **Préférences cachées** (`HiddenPrefsHomeView`, `SpringBoardTweaksView`,
    `SpringBoardModel`, `PlistStore`, `SpringBoardCatalog`,
    `SpringBoardProfiles`, `SoftwareUpdateCatalog`) : cinq outils (Réglages
    système, Appareil photo, Expérimental, Liquid Glass, Mises à jour
    logicielles) avec interrupteurs, curseurs, champs texte et tri-état,
    instantané par clé avant écriture, restauration, relecture, diagnostics et
    option « Réappliquer les réglages » (`kixou_gm_reassert_writes`) qui
    réécrit plusieurs fois et signale si iOS remet les anciennes valeurs.
  - **Pastilles d'app** (`BadgesView`, `BadgeStore`, `BadgeModel`) : lit et
    écrit `SBApplicationBadgeKey` dans `FrontBoard/applicationState.db`
    (SQLite) — définir ou vider la pastille par app, tout effacer, sauvegarde
    de la base avant écriture, respring proposé.
  - **Résolution d'écran** (`ResolutionView`, `ResolutionStore`) : préréglages
    `Resources/Displays.json` (26 résolutions) ou valeur personnalisée,
    écriture vérifiée de `canvas_width` / `canvas_height` dans
    `com.apple.iokit.IOMobileGraphicsFamily.plist`, sauvegarde de l'original,
    restauration et retour à la résolution native.
  - **Restrictions et supervision** (`ProfileTweaksView`, `ProfileStore`,
    `GMProfileModel`) : interrupteurs booléens `restrictedBool` de
    `UserSettings.plist` et drapeaux de `CloudConfigurationDetails.plist`,
    sauvegarde et restauration des originaux.
  - **Tonalités d'appel** (`CallTonesView`, `ToneStore`, `ToneModel`) : remplace
    les tonalités d'avertissement d'enregistrement d'appel par les silences
    `Resources/SilentTones/` (AirBeep), sauvegarde, restauration et
    verrouillage par drapeau immuable.
  - **Liquid Glass de X** (`XGlassView`, `GlassStore`, `TwitterGlass`) : active
    ou coupe le redesign Liquid Glass de X (Twitter) par l'archive
    `TFSFeatureSwitches` et le drapeau `T1LiquidGlassRedesignPersistedGate` du
    conteneur de l'app, avec vérification et retour arrière automatique,
    aucune injection ni re-signature.
  - Non repris : barre d'état, icônes CarPlay, préréglages de l'écran
    d'accueil, nettoyeur, actions système (déjà couverts ou dépendants de
    modules absents).
- **Licences et notices** : `ThirdPartyNotices.txt` (section GestaltMoon,
  tonalités AirBeep) et `Licenses/GestaltMoon-GPL-3.0.txt`.
- **Non vérifié sur iPhone** (la CI ne fait que compiler) : écriture réelle
  des plists système, lecture/écriture SQLite des pastilles, changement de
  résolution, silenciation / verrouillage des tonalités, interrupteur X et
  comportement après respring ou redémarrage.
- **Version** : app + widget + Live Activity **4.4** (build 60).

## 2026-12-22

### Bandeau « PC injoignable » : délai de réapparition réglable et option pour le désactiver (4.4, build 59)

- **Réapparition trop rapide corrigée** : le bandeau masqué (×) n'est plus
  comparé au texte d'erreur (`hiddenOfflineBanner`) ; il reste caché pendant un
  délai réel (`offlineBannerHiddenAt`) même si le message d'erreur change entre
  deux tentatives, puis revient de lui-même si le PC ne répond toujours pas
  (`waitForOfflineBannerReappear`, relancé par `.task(id:)` quand le masquage
  ou les réglages changent).
- **Nouveaux réglages** dans « Connexion au PC » (icône engrenage dans la barre
  d'outils), section « Bandeau « PC injoignable » » : « Réapparition
  automatique du bandeau » (activée par défaut ; désactivée, le bandeau masqué
  ne revient qu'après une reconnexion au PC ou au prochain lancement de l'app,
  le réglage restant désactivé) et « Délai avant réapparition » de 1 à 240
  minutes (15 par défaut). Les deux
  choix sont mémorisés dans `UserDefaults` (`kixou_offline_banner_reappears`,
  `kixou_offline_banner_minutes`, propriétés `KixouAPI.offlineBannerReappears`
  et `KixouAPI.offlineBannerReappearMinutes`). La reconnexion au PC réarme le
  bandeau comme avant.
- **Non vérifié sur iPhone** (la CI ne fait que compiler) : masquage du
  bandeau, retour après le délai réglé, absence de retour quand la
  réapparition est désactivée, changement des réglages pendant que le bandeau
  est masqué.
- **Version** : app + widget + Live Activity **4.4** (build 59).

### LiveContainer : mise à jour d'une app avec un IPA sans perdre ses données (4.4, build 58)

- **Option « Mettre à jour avec un IPA… »** : le détail d'une app invitée
  (`LiveContainerAppDetailView`) propose ce bouton, qui ouvre le sélecteur de
  fichiers et appelle `LiveContainerStore.update(appID:from:)`. L'ancienne
  version est remplacée par la nouvelle, mais le conteneur de données
  (`dataUUID` inchangé : documents, réglages, caches) et les réglages
  LiveContainer de l'app (`LCAppInfo.plist` : dossier de tweaks, langue, mode
  classique…) sont conservés ; seules les données de patch de l'ancien binaire
  sont retirées pour que la nouvelle version soit patchée et signée à neuf.
- **Ré-import du même identifiant** : `LiveContainerStore.install(from:)`
  détecte une app déjà installée avec le même identifiant et passe par la
  même mise à jour (`applyUpdate`), avec l'alerte « App mise à jour » qui
  indique l'ancienne et la nouvelle version ; une app absente reste installée
  par `applyFreshInstall` (nouveau conteneur vide, retiré si l'installation
  échoue).
- **Contrôles et retour arrière** : un IPA dont l'identifiant n'est pas celui
  de l'app à mettre à jour est refusé avec un message clair. L'ancienne
  version est déplacée dans un dossier temporaire pendant l'opération : si la
  signature ou le patch échoue, elle est remise en place et l'alerte
  « Mise à jour impossible » s'affiche (ou « Import impossible » lors d'un
  ré-import depuis la liste) ; l'app et ses données restent utilisables.
  L'import d'un IPA sans identifiant lisible (`Unknown`) est aussi refusé.
- **Non vérifié sur iPhone** (la CI ne fait que compiler) : sélection d'un
  IPA depuis le détail d'une app, mise à jour réelle avec conservation des
  données, refus d'un IPA d'une autre app et retour arrière en cas d'échec.
- **Version** : app + widget + Live Activity **4.4** (build 58).

### SideStore intégré : déconnexion et compte choisi à la main respectés (4.4, build 57)

- **Choix manuel respecté** : quand l'utilisateur se déconnecte dans le
  SideStore intégré (Réglages › Sign Out, Réglages › Reset adi.pb ›
  « Reset & Sign Out », Options développeur › Clear Keychain Items ›
  « Clear All ») ou y choisit un autre compte (connexion au formulaire ou
  compte importé), Control Center ne réécrit plus son compte Apple à
  l'ouverture suivante. `LiveContainerStore.openBuiltInSideStore()` lit le
  choix manuel (`BuiltInSideStoreAccountStatus.load().manual`) et saute
  `BuiltInSideStoreAccount.sync()` ; le journal indique « Account: built-in
  SideStore was signed out by hand… » ou « …uses an account chosen by hand… ».
- **Écriture côté SideStore** : `AuthManager.signOut(manual: true)`, passé par
  les deux déconnexions manuelles de Réglages, et
  `SignInOperation.authenticationLoop` (connexion réussie après saisie dans le
  formulaire, suivi par `SignInFlowHandler.hasEnteredCredentialsManually`)
  ainsi que `ImportExport` (compte importé) enregistrent le choix via
  `BuiltInSideStoreSignInStatus.recordManualChoice(_:)` dans la partie
  `manual` du fichier partagé, sans email, mot de passe ni jeton. Hors
  SideStore intégré, rien n'est écrit ; le changement de réglage anisette qui
  déconnecte techniquement n'est pas compté comme un choix manuel.
- **Revenir au compte de Control Center** : l'écran LiveContainer (section
  « SideStore intégré ») et l'écran Compte Apple affichent « Choix manuel dans
  SideStore » (déconnecté ou compte choisi, avec la date) et un bouton
  « Revenir au compte de Control Center » (désactivé sans compte actif avec mot
  de passe). Il retransmet le compte actif
  (`LiveContainerStore.returnBuiltInSideStoreToControlCenterAccount()`), puis
  efface le choix manuel et met à jour l'état ; le SideStore intégré se
  reconnecte à sa prochaine ouverture (les jetons de l'autre compte sont
  effacés). Si le compte n'a pas pu être transmis (refus du trousseau), le
  choix manuel est conservé.
- **Non vérifié sur iPhone** (aucun test possible ici, la CI ne fait que
  compiler) : déconnexion et connexion manuelles dans le SideStore intégré,
  effet du bouton « Revenir au compte de Control Center », affichage des
  nouvelles lignes.
- **Version** : app + widget + Live Activity **4.4** (build 57).

### SideStore intégré : état lisible du compte et de la connexion automatique (4.4, build 56)

- **État affiché dans Control Center** : l'écran LiveContainer (section
  « SideStore intégré ») et l'écran Compte Apple montrent maintenant le compte
  Apple présent dans le trousseau du SideStore intégré, l'état de sa session
  Apple, la date et le résultat du dernier transfert depuis Control Center,
  puis le résultat de la dernière connexion automatique (réussie ou échouée,
  avec son message et sa date). Plus besoin de lire le journal.
- **Fichier partagé** : `BuiltInSideStoreAccountStatus` (Control Center) écrit
  le transfert dans
  `Documents/SideStore/Library/Application Support/SideStoreShared/kixou-account-status.json`
  juste avant le lancement (`LiveContainerStore.openBuiltInSideStore`) ;
  `BuiltInSideStoreSignInStatus` (SideStore intégré, nouveau fichier
  `SideStore/Core/Auth/BuiltInSideStoreSignInStatus.swift`) y écrit le
  résultat de la connexion automatique lancée par `LaunchViewController` ou
  l'étape « Apple ID » de l'onboarding, et l'efface à la déconnexion
  (`AuthManager.signOut`). Le fichier ne contient que ces résultats et leurs
  dates : ni email, ni mot de passe, ni jeton. Hors SideStore intégré, rien
  n'est écrit.
- **Compte relu en direct** : la ligne « Compte dans SideStore » et l'état de
  la session viennent du trousseau du SideStore intégré
  (`BuiltInSideStoreAccount.current`), pas du fichier ; un changement de compte
  ou une déconnexion dans SideStore apparaît à la réouverture de l'écran.
- **Non vérifié sur iPhone** (aucun test possible ici, la CI ne fait que
  compiler) : affichage réel des lignes, écriture et lecture du fichier
  partagé entre Control Center et le SideStore intégré, résultat enregistré
  après la connexion automatique.
- **Version** : app + widget + Live Activity **4.4** (build 56).

### SideStore intégré : même compte Apple que Control Center (4.4, build 55)

- **Le SideStore intégré utilise le compte Apple actif de Control Center**
  (Réglages › Compte, `AccountStore`) au lieu du sien. Juste avant de le
  lancer, `LiveContainerStore.openBuiltInSideStore()` appelle
  `BuiltInSideStoreAccount.sync()` : l'email actif et son mot de passe sont
  copiés dans le trousseau du SideStore intégré (service
  `com.kdt.livecontainer`, comptes `appleIDEmailAddress` et
  `appleIDPassword`, synchronisés iCloud comme ceux que SideStore crée),
  par appels `SecItem*` bruts comme `LiveContainerCertificate`. Aucun fichier
  n'est écrit : le mot de passe ne quitte pas le trousseau.
- **Changement de compte** : si le trousseau du SideStore intégré portait un
  autre Apple ID, ses jetons de session (`appleIDAdsid`, `appleIDXcodeToken`)
  sont effacés pour qu'il se reconnecte avec le compte de Control Center ;
  même compte : seul le mot de passe est mis à jour si besoin, la session est
  gardée.
- **Connexion automatique dans SideStore** : nouveaux états
  `AuthManager.hasAppleSession`, `AuthManager.isSignedIn` et
  `AuthManager.needsControlCenterSignIn` (les deux derniers ne changent rien
  hors SideStore intégré).
  `SignInFlowHandler.credentials()` renvoie une fois l'email et le mot de
  passe du trousseau sans afficher le formulaire (le code de vérification
  Apple à deux facteurs est demandé comme d'habitude) ; si Apple les refuse,
  le formulaire s'affiche prérempli (`AuthenticationViewController`) avec ce
  qui a été essayé.
- **Onboarding et démarrage** : l'étape « Apple ID » lance la connexion
  automatiquement quand elle s'affiche et ne montre « Configured » (étape
  finale) qu'après une connexion terminée, bouton Continuer désactivé pendant
  la connexion ; au démarrage dans l'interface principale
  (`LaunchViewController.transitionToMainInterface`), le SideStore intégré se
  connecte aussi tout seul avec le compte de Control Center s'il n'a pas de
  session.
- **Journal** : Control Center écrit « Account: handed Control Center's Apple
  ID (…) to the built-in SideStore. », « Account: replaced the built-in
  SideStore's Apple ID with Control Center's (…); its old session tokens are
  cleared. » en cas de changement de compte, et un avertissement si aucun
  compte actif n'a de mot de passe enregistré ou si le trousseau refuse
  l'écriture.
- **Non vérifié sur iPhone** (aucun test possible ici, la CI ne fait que
  compiler) : lecture/écriture réelle du trousseau du SideStore intégré depuis
  Control Center, connexion automatique à Apple, 2FA, changement de compte.
- **Version** : app + widget + Live Activity **4.4** (build 55).

### Correctif de build 52 vérifié dans l'IPA : réglage d'export inutile retiré (4.4, build 54)

- **Vérification de l'IPA de build 53** : `SideStoreSupport` n'importe plus
  aucun symbole `LCSharedUtils` et contient bien `NSClassFromString`,
  `SideStoreClient` et `hook_appbundleIdentifier`. La classe `LCSharedUtils`
  est définie dans le binaire principal (`__objc_classlist`, section 47) :
  le runtime Objective-C l'enregistre et `NSClassFromString` la retrouve,
  même si elle n'est pas dans le tri d'export.
- **`LD_EXPORT_SYMBOLS: YES` retiré** : le réglage ajouté en build 52 ne
  change rien (le binaire principal exporte toujours les mêmes 7 701
  symboles Swift/Rust, aucun symbole ObjC) ; le laisser aurait fait croire
  que `LCSharedUtils` est exportée.
- **Version** : app + widget + Live Activity **4.4** (build 54).

### Pairage RPPairing sur iOS 26.4+ et alerte d'échec de boot fiable (4.4, build 53)

- **Pairage du SideStore intégré sur iOS 26.4+ (dont iOS 27)** : le record
  lockdown ne traverse pas la boucle locale depuis iOS 26.4
  (`Engine.lockdownWorksOverLoopback`), seul un record RPPairing se connecte ;
  or `SideStorePairingHandoff` choisissait lockdown dès qu'il existait, et
  `BuiltInSideStorePairing` le copiait en premier. Le protocole actif préfère
  désormais RPPairing quand lockdown ne passe pas par la boucle locale (même
  règle pour l'installation de SideStore par SideInstaller ; Side by Side,
  vers un autre iPhone, garde l'ordre d'avant), et un ancien
  `preferredPairingProtocol = lockdown` est remplacé par `rppairing` quand le
  RPPairing vient d'être copié. Sans record RPPairing, le journal le signale.
- **Alerte « Lancement impossible » après un échec survenu après les hooks
  invités** : `storeBootError` écrivait dans `lcUserDefaults`, alors que
  `NUDGuestHooksInit` a déjà remplacé `UserDefaults.standard` par celui de
  l'app invitée et réidentifié `lcUserDefaults` ; l'UI de Control Center ne
  lisait donc pas l'erreur. L'erreur est maintenant écrite dans
  `<LC_HOME_PATH>/tmp/kixou-boot-error.txt` (`BootErrorFile`), lu et effacé
  par `KixouContentView` et `LiveContainerStore`.
- **Version** : app + widget + Live Activity **4.4** (build 53).

### SideStore intégré : les hooks se chargent enfin (4.4, build 52)

- **Cause de « Unable to Launch SideStore — SideSign.SignerError.invalidApp(cause: "") »** :
  `SideStoreSupport.framework`, chargé par `dlopen` dans `LCBootstrap`,
  référençait `_OBJC_CLASS_$_LCSharedUtils`, une classe du binaire principal
  que les apps Xcode 27 n'exportent plus. Le `dlopen` échouait sans bruit,
  `+[SideStoreClient load]` n'installait jamais les hooks : `Bundle.appbundleIdentifier`
  restait `com.SideStore.SideStore`, `Bundle.Info.isBuiltInSideStoreHost`
  valait faux, et `DatabaseManager.prepareDatabase()` prenait le chemin d'une
  app autonome sans profil de provisionnement (`ALTError(.invalidApp)`).
- **Correctif** : `SideStoreSupport` retrouve `LCSharedUtils` à l'exécution
  (`NSClassFromString`, comme `TweakLoader`) et ne dépend plus que des
  bibliothèques système ; `-Wl,-U,_OBJC_CLASS_$_LCSharedUtils` est supprimé.
  `LCBootstrap` vérifie le résultat du `dlopen` de `SideStoreSupport` et
  affiche l'échec réel au lieu de lancer un SideStore sans hooks.
- **Erreurs de lancement visibles** : l'erreur laissée par
  `KixouLiveContainerBoot` s'affiche dès le retour sur l'écran d'accueil de
  Control Center (`KixouContentView`), et `BootErrorFormatter` ne réécrit plus
  les messages « SideStore intégré » en conseil de réimport d'IPA.
- **CI** : contrôle que `SideStoreSupport` ne référence plus `LCSharedUtils`
  à l'édition de liens (test `nm` sans SIGPIPE sous `pipefail`).
- **Version** : app + widget + Live Activity **4.4** (build 52).

### SideStore intégré réparé, pairage automatique et revue totale du code (4.4, build 51)

- **Démarrage du SideStore intégré** (« Unable to Launch SideStore » /
  `NSCocoaErrorDomain 134081 "Can't add the same store twice"`) :
  `PersistentContainer.loadPersistentStores()` est idempotent (plus de second
  ajout du même store), `DatabaseManager.start()` partage l'essai en cours et
  l'erreur réelle (le bouton « Retry » relance vraiment au lieu de masquer
  l'échec dans une seconde tentative concurrente), `prepareDatabase()` ne crée
  plus les sources AltStore, apps et extensions pour l'hôte intégré (l'échec
  venait de là : Control Center n'a ni profil AltStore ni `InstalledApp` /
  `InstalledExtension`), et `LaunchViewController` ne démarre qu'une fois et
  ne bascule qu'une fois vers l'interface.
- **Certificat conservé et certificat Kixou repris** : au premier lancement en
  hôte intégré, `AppDelegate` et `MaintenanceManager` ne déconnectent plus le
  compte ni n'effacent le trousseau (le certificat préparé par Control Center
  reste en place) ; `CertificateProvisioningFlow` vérifie que le certificat
  réutilisé porte bien l'équipe attendue (nouvelle erreur
  `signingCertificateTeamMismatch`), et `CodeSignValidationFlow` ne tente plus
  de re-signer SideStore dans l'hôte intégré.
- **Tunnel loopback automatique** : `LCBootstrap` appelle `si_wireguard_start()`
  au démarrage du SideStore intégré (le SideStore embarqué ne passe pas par
  `Engine.shared`), ce qui couvre le serveur local utilisé par l'installation.
  L'étape d'onboarding affiche « Loopback (WireGuard) » au lieu de renvoyer
  vers LocalDevVPN, et le dossier de sauvegarde SideStore utilise un chemin
  stable (`com.SideStore.SideStore`).
- **Pairage synchronisé automatiquement** : nouveau `BuiltInSideStorePairing` —
  à l'ouverture du SideStore intégré, à chaque rafraîchissement de
  `PairingManager` et au lancement de Control Center, les fichiers
  `PairingFile_Lockdown.plist` / `PairingFile_RemoteRP.plist` sont copiés dans
  `Documents/SideStore/Documents/`, les préférences SideStore reçoivent
  `isPairingReset = false`, le protocole actif et les réglages anisette. Le
  SideStore intégré détecte donc le pairage dès sa première étape.
- **Import automatique du pairage** : déposer un fichier de pairage dans
  Fichiers › Control Center (`Documents`) suffit — le plus récent candidat
  (`.mobiledevicepairing`, `.mobiledevicepair`, `.plist`, `.xml` reconnus par
  le contenu) est importé au lancement ou au retour dans l'app, avec empreinte
  (taille, date, hash) pour ne jamais réimporter le même fichier ni remplacer
  un pairage actif par un plus ancien.
- **Export du pairage dans les paramètres** : section « Pairage » des
  Réglages Control Center (état du fichier, état du SideStore intégré, export
  par la feuille de partage, import, gestion du pairage) et l'onglet Pairage
  exporte aussi le fichier (version fusionnée Lockdown + RemoteRP).
- **Alerte de certificat LiveContainer** : un `.p12` importé seul, affiché
  « Certificat prêt — … », n'affiche plus « Aucun certificat » : il est
  ré-enregistré et restagé pour le SideStore intégré ; message spécifique pour
  « Utiliser le certificat de SideStore (intégré) » ; mot de passe du
  certificat relu depuis les réglages standard si l'App Group est absent.
- **Mise à jour en place** : l'auto-mise à jour reconnaît Control Center
  (`com.kixou.control` et son préfixe) au lieu de FrizzleM, les sources et
  notes de version pointent vers Kixou, et `SigningIdentityStore.add` restaure
  exactement l'état précédent en cas d'échec.
- **Revue totale du code (vagues de sous-agents)** : corrections dans les 9
  tables de langue (vouvoiement, « pairage »), les aides de pairage (liste
  d'extensions), WorkSlop (icônes, restauration, AirFlit, transferts),
  IOSTweaks (thèmes de clavier, MobileAsset, haptique), SideInstaller
  (`discardDownload`, fin de plist binaire, détection `.p12`, formats `%ld`,
  libération des `plist_t` d'`installation_proxy`, `defer` AFC), API Kixou
  (erreurs HTTP, actions en file, Live Activity), vues Nuit/Réseau (textes
  honnêtes), confirmations destructives et vues LiveContainer.
- **Version** : app + widget + Live Activity **4.4** (build 51).

## 2026-12-21

### Mise à jour de Control Center : signature avec les seuls droits du profil (4.4, build 50)

- **Cause de l'erreur de mise à jour `0xe8008016 (The executable was signed with
  invalid entitlements)`** : le signeur de SideInstaller prenait Control Center
  pour LiveContainer + SideStore dès qu'une app embarque un framework
  `com.SideStore.SideStore` — c'est le cas du SideStore intégré
  (`Frameworks/SideStoreApp.framework`). Il signait donc Control Center et ses
  extensions avec les 128 groupes Keychain de LiveContainer, l'App Group de
  SideStore (`group.com.SideStore.SideStore.<équipe>`) et un
  `ALTCertificate.p12` injecté, droits que le profil de Control Center
  n'accorde pas ; iOS refusait l'installation de la mise à jour.
- **Correctif signeur** : `get_special_app()` du fork isideload ne reconnaît
  plus LiveContainer + SideStore que si le bundle principal est LiveContainer
  (`com.kdt.livecontainer`) ; les autres hôtes, Control Center compris, sont
  signés avec les seuls droits de leur profil (compte Apple ou certificat
  importé). Test Rust `only_livecontainer_with_side_store_is_sidestore_lc`.
- **Mise à jour depuis les builds 47 à 49** : à l'empaquetage CI, le
  `CFBundleIdentifier` de `SideStoreApp.framework` devient
  `com.kixou.control.SideStoreApp`. Les builds déjà installés, dont le signeur
  porte encore l'ancienne règle, signent donc aussi le build 50 correctement :
  « Installer la mise à jour » fonctionne sans réinstallation manuelle. Les
  préférences du SideStore intégré gardent leur domaine
  `com.SideStore.SideStore` (`LCBootstrap`).
- **Version** : app + widget + Live Activity **4.4** (build 50).

### Certificat .p12 seul, adoption SideStore sécurisée et erreurs lisibles (4.4, build 49)

- **Import d'un certificat `.p12` seul** : depuis `Autre › LiveContainer`,
  « Importer un certificat .p12 (sans profil)… » accepte un `.p12` et son mot de passe sans
  `.mobileprovision`. Le certificat est validé (équipe), enregistré pour les
  apps invitées (`LCCertificateData`, `LCCertificatePassword`) et déposé pour
  le SideStore intégré (`Documents/SideStore/KixouCertificate.plist`).
- **Certificat sélectionné appliqué automatiquement** : choisir ou importer un
  certificat dans Control Center le synchronise tout de suite avec LiveContainer
  et SideStore ; l'import d'un IPA et le lancement d'une app invitée
  resynchronisent le certificat sélectionné avant de refuser. Plus d'alerte
  « Certificat requis » alors qu'un certificat est coché.
- **Adoption sécurisée par SideStore intégré** : plus aucun appel Swift ni
  Keychain pendant le `+load` de `SideStoreSupport` (suppression de
  `SideStoreCertificateSync` et de `KixouCertificateBridge`). L'adoption se
  fait dans `CertificateManager.init()` du fork SideStore, et le fichier
  `KixouCertificate.plist` n'est supprimé qu'après le succès de
  `setActiveCertificate` ; en cas d'échec il reste pour le prochain lancement.
- **Pop-up d'erreur géante au lancement** : le gestionnaire d'exceptions de
  `LCBootstrap` n'écrit plus que le nom et le motif court de l'exception dans
  les préférences (la pile complète reste dans les logs système) et
  `LiveContainerStore` résume les erreurs avant affichage : plus de suite
  d'erreurs à défiler dans l'alerte.
- **SideStore intégré, conteneur partagé** : le fork SideStore résout le
  répertoire partagé et les réglages par défaut directement dans son bac à
  sable (`SideStoreShared`, suite `com.kdt.livecontainer.shared`) sans dépendre
  des swizzles de `SideStoreSupport` (qui restent en secours) : plus d'erreur
  « App Group Container Inaccessible ».
- **Export de certificat** : si Apple refuse de créer un App ID générique
  (erreur 1200), le profil de provisionnement est redemandé avec le bundle ID
  de Control Center (`com.kixou.control`) ; à défaut le `.p12` est exporté et
  l'erreur est résumée en une phrase courte (détail complet dans le journal).
- **Version** : app + widget + Live Activity **4.4** (build 49).

### SideStore intégré : certificat de Control Center et conteneur de données (4.4, build 48)

- **Erreur « App Group Container Inaccessible »** : au lancement du SideStore
  intégré, `SideStoreSupport` redirige le conteneur App Group et les réglages
  partagés de SideStore vers un dossier et une suite locaux dans le bac à
  sable (`SideStoreShared`, suite `com.kdt.livecontainer.shared`) : l'IPA non
  signé n'a pas de droit App Group signé, donc
  `containerURL(forSecurityApplicationGroupIdentifier:)` renvoyait `nil` et la
  base Core Data refusait de s'ouvrir.
- **Certificats** : « Ouvrir SideStore » et la synchronisation du certificat
  déposent le certificat sélectionné dans Control Center
  (`SigningIdentityStore`) dans `Documents/SideStore/KixouCertificate.plist` ;
  au démarrage, `KixouSideStoreCertificateBridge` (fork SideStore) appelle
  `CertificateManager.shared.setActiveCertificate` pour l'installer comme
  certificat actif de SideStore (p12 ré-encrypté avec le mot de passe
  SideStore, copie importée et métadonnées comprises). Le drapeau
  `KixouControlCertificateInUse` empêche SideStore de révoquer ou de créer un
  nouveau certificat tant que le certificat de Control Center est actif.
- **Écran `Autre › LiveContainer`** : liste les certificats importés dans
  Control Center pour choisir celui qui signe, permet d'importer un certificat
  (`.p12` + `.mobileprovision`, `CertificateImportSheet`) sans quitter
  l'écran, et synchronise le choix avec les apps invitées et le SideStore
  intégré.
- **Version** : app + widget + Live Activity **4.4** (build 48).

### SideStore intégré à LiveContainer (4.4, build 47)

- **Sources vendorées** : fork SideStore `LiveContainerSupport`
  (https://github.com/LiveContainer/SideStore, AGPL-3.0) copié dans
  `ios/KixouControl/SideStore/` (sous-modules SideSign et minimuxer compris).
  La CI le compile avec son `AltStore.xcodeproj` (scheme `SideStore`, sans
  signature), comme LiveContainer amont.
- **Empaquetage** : `SideStore.app` devient `Frameworks/SideStoreApp.framework` ;
  son binaire est transformé en dylib chargeable par `LCBootstrap` avec
  `ios/tools/patch_sidestore_executable.c` (adapté de LiveContainer #1401) ;
  `LCAppInfo.plist` est copié dans le framework. `SideStoreSupport.framework`
  (hooks NSBundle / Keychain / XPC de SideStore) est une cible séparée,
  embarquée mais jamais liée, dlopenée au lancement de SideStore.
- **Lancement** : `KixouLiveContainerBoot` gère `selected = builtinSideStore`
  (`sideStoreExist`, `isSideStore`) sans certificat Control Center ;
  `Info.plist` déclare les schémas `sidestore` et `sidestore-com.kixou.control`,
  `ALTAppGroups` et les intents `RefreshAllIntent` / `ViewAppIntent`.
- **Écran** : `Autre › LiveContainer` propose « Ouvrir SideStore » et
  « Utiliser le certificat de SideStore (intégré) » (lit le certificat
  SideStore dans le Keychain, service `com.kdt.livecontainer`, et l'enregistre
  pour les apps invitées).
- **SideInstaller** : « Utiliser le certificat de SideStore » lit aussi le
  certificat du SideStore intégré quand Control Center tourne comme hôte.
- **Limites** : sans LiveProcess, le rafraîchissement SideStore en arrière-plan
  et son widget ne sont pas portés ; le build SideStore allonge la CI.
- **Version** : app + widget + Live Activity **4.4** (build 47).

### Correctif LiveContainer : SideInstaller ne se croit plus dans LiveContainer (4.4, build 46)

- **Cause** : `KixouLiveContainerBoot` pose `LC_HOME_PATH` dans le processus
  de Control Center (comme le faisait LiveContainer), et le code SideInstaller
  en déduisait que Control Center tournait en invité dans LiveContainer. Le
  bouton « Utiliser le certificat de SideStore » affichait alors l'alerte
  « Inside LiveContainer… » au lieu d'interroger SideStore.
- **Correctif** : au lancement, `LCBootstrap` marque le mode hôte
  (`KIXOU_LIVECONTAINER_HOST=1` quand `LC_HOME_PATH` n'était pas déjà posé par
  un LiveContainer parent). `Engine.runsInLiveContainer` n'est vrai que si
  cette marque est absente : Control Center n'est vu comme invité que
  lorsqu'un autre LiveContainer l'a lancé. Le dossier des rapports
  (`ProblemReport.reportsFolder`) et la lecture des schémas autorisés
  (`Engine.queryableSchemes`) suivent la même règle.
- **Version** : app + widget + Live Activity **4.4** (build 46).

### Dynamic Island : annulation d'arrêt et nouvelles actions « PC en direct » (4.4, build 44)

- **Arrêt programmé** : bouton « Annuler » dans la Dynamic Island étendue et
  sur l'écran verrouillé (`KixouShutdownCancelIntent`), heure d'extinction
  affichée, erreur visible dans l'îlot si le PC est injoignable.
- **PC en direct — plus de chiffres** : RAM ajoutée à la ligne CPU / GPU /
  TEMP / WATT ; la température passe en rouge et l'îlot compact affiche la
  température au lieu du CPU à partir de 85 °C ; heure de dernière lecture
  (« maj ») sur l'écran verrouillé.
- **PC en direct — plus d'actions** : « Son » (muet / son) et « Écran »
  (veille / réveil des moniteurs) rejoignent Nuit, Éco/Stock et Verrouiller.
  La bascule Éco/Stock repasse bien en STOCK depuis LIGHT_ECO et SUPREME_ECO.
- **Hors ligne** : bouton « Réessayer » dans l'îlot et sur l'écran verrouillé
  (`KixouPcRefreshIntent`) qui relit la télémétrie sans ouvrir l'app.
- **Backend** : `peripherals.screen_off` exposé dans la télémétrie.

### Fusion de LiveContainer — hôte d'apps invitées (4.4, build 45)

- **LiveContainer fusionné** : le code de l'hôte d'apps de
  [LiveContainer](https://github.com/LiveContainer/LiveContainer) (AGPL-3.0)
  est copié dans `ios/KixouControl/LiveContainer/` : boot `LCBootstrap`,
  patch Mach-O `LCMachOUtils`, `LCSharedUtils`, hooks `Tweaks` (UserDefaults,
  Keychain, fichiers, dyld, bundle), `dyld_bypass_validation`, litehook (MIT),
  TweakLoader, `LCAppInfo`, `CodeSigner` et le parseur PKCS#12 (SwiftASN1
  1.6.0). Licences et notices dans `LiveContainer/LICENSE`,
  `LiveContainer/LICENSES/` et `LiveContainer/ThirdPartyNotices.txt`.
- **Entrée du processus** : `main.swift` appelle `KixouLiveContainerBoot`
  (adaptation de `LiveContainerMain` : pas de SideStore intégré, de
  LiveProcess, de multitâche ni de plusieurs copies) puis
  `KixouControlApp.main()` quand aucune app invitée n'est demandée. En mode
  invité, le processus devient l'app invitée (sans JIT).
- **Écran `Autre › LiveContainer`** (`LiveContainerView`,
  `LiveContainerAppDetailView`, `LiveContainerStore`) : état du certificat,
  import d'IPA (ZIPFoundation, remplace libarchive), liste des apps invitées
  avec icône, version et dernier lancement ; détail avec Lancer, Ré-signer,
  Réinitialiser les données et Supprimer. L'erreur d'un lancement invité raté
  est relue dans `UserDefaults` et affichée en français.
- **Signature** : « Utiliser le certificat de signature » reprend le
  certificat coché dans Control Center › Certificats
  (`SigningIdentityStore`), vérifie que son équipe est celle de Control Center
  (`LCSharedUtils.teamIdentifier()`) puis l'enregistre dans la suite App Group
  et les défauts standard (`LCCertificateData`, `LCCertificatePassword`).
  Chaque app est patchée et signée avec `LCAppInfo.patchExecAndSignIfNeed`
  avant son lancement (certificat obligatoire depuis iOS 26).
- **Stockage invité** : `Documents/Applications/<bundleid>.app`,
  `Documents/Data/Application/<UUID>/` (Documents, Library, SystemData, tmp,
  `LCContainerInfo.plist` sans isolation Keychain), `Documents/Tweaks`.
- **TweakLoader et CydiaSubstrate** : nouvelle cible `TweakLoader`
  (`library.dynamic`, non liée à l'app, embarquée dans `Frameworks/`) et
  `CydiaSubstrate.framework` (ElleKit) embarqué et signé ; un script de build
  vérifie leur présence dans le bundle. Le repli de `LAAppGroupPath` crée
  `Documents/LiveContainerShared` si l'App Group n'est pas accordé.
- **Info.plist** : descriptions d'usage manquantes pour les apps invitées
  (micro, contacts, calendriers, rappels, photothèque, mouvement, Bluetooth,
  reconnaissance vocale, Apple Music, santé, Maison, Siri, alarmes, suivi,
  Nearby Interaction, etc.) en français ; ATS inchangé.
- **Garde-fou** : `check_dead_code.py` ignore les déclarations du code amont
  de LiveContainer (dossiers `LiveContainer/LiveContainer`,
  `LiveContainerSwiftUI`, `litehook`, `TweakLoader`) mais continue d'analyser
  la colle Kixou (`LiveContainerStore.swift`, `LiveContainerView.swift`).
- **Non inclus** : multitâche, LiveProcess, SideStore intégré,
  ShareExtension, LaunchAppExtension, JIT et émulateur 32 bits ; les apps
  32 bits, chiffrées ou achetées sur l'App Store sont refusées. Comportement
  réel (lancement d'une app invitée, signature, tweaks) non testé : la CI
  compile seulement, sans signature.
- **Version** : app + widget + Live Activity **4.4** (build 45).

### Entitlement MobileAsset pour Apple Intelligence (4.4, build 43)

- **Entitlement privé** : `KixouControl.entitlements` déclare
  `com.apple.private.assets.accessible-asset-types` pour
  `com.apple.MobileAsset.UAF.FM.GenerativeModels`, `.Overrides` et `.Visual`.
  Inerte sur iOS stock (honoré seulement si la méthode de signature le
  conserve : TrollStore, jailbreak ou profil qui l'accorde) ; les builds CI
  non signés l'ignorent. Sans entitlement effectif, l'écran Apple Intelligence
  garde le même comportement (fichiers `.asset`, service UAF, repli langue
  Siri) et les mêmes codes d'erreur.
- **Version** : app + widget + Live Activity **4.4** (build 43).

## 2026-12-20

### Localise et supprime le paquet Apple Intelligence (4.4, build 42)

- **Apple Intelligence** : nouvel écran Tweaks › Thèmes & système › Apple
  Intelligence (`AppleIntelligenceView`, `AppleIntelligenceStore`,
  `Engine/KITMobileAsset.h/.m`). Il couvre les assets `UAF.FM.GenerativeModels`,
  `UAF.FM.Overrides` et `UAF.FM.Visual` et affiche leurs emplacements
  (`/private/var/MobileAsset/AssetsV2`, copies préinstallées en lecture seule).
- **Localisation** : requête `MAAssetQuery` (MobileAsset) avec état et tailles
  du catalogue, accès direct via `worse_query` puis recherche disque par
  pathleak (`purpose_auto`, `.asset`) quand la lecture est refusée.
- **Suppression manuelle** : confirmation puis `MAAsset purgeSync` par asset,
  suppression directe des `.asset` si l'accès est accordé, repli
  `ResetAssetSets` via UnifiedAssetFramework (`com.apple.siri.uaf.*`), relecture
  et rapport détaillé (codes par étape). Si iOS refuse l'accès, l'écran affiche
  le repli documenté (changer la langue de Siri puis redémarrer l'iPhone).
- **Tests** : `AppleIntelligenceTests` (nom de dossier, catalogue, filtre de
  dossiers, analyse des réponses MobileAsset).
- **Version** : app + widget + Live Activity **4.4** (build 42).

### Passe doublons Outils PC / Connexion, garde-fou et tests (4.4, build 41)

- **Écran distant** : titre aligné sur « Écran distant », section « Flux vidéo »,
  actions « Clic droit » et « Plein écran » retirées (déjà sur l'image et le
  trackpad), menu Favoris retiré (les puces restent), compteur de topologie et
  texte d'état clavier redondants retirés.
- **Fichiers** : message d'envoi bloqué en double retiré, libellés du
  presse-papiers clarifiés (« Envoyer au PC », « Coller (iPhone) »,
  « Copier (iPhone) »).
- **Système** : légende du délai d'arrêt retirée (le picker la donne), ligne
  d'événements d'alertes retirée (les toggles la donnent), badges d'état
  redondants des alertes et APNs retirés, boutons « Tester alertes » et
  « Test push », actions de config clarifiées (« Coller JSON »,
  « Importer JSON »).
- **Lean 4** : message « Exécution en cours » en double retiré, version
  redondante du hint retirée, footer réduit au délai.
- **Journal d'audit** : en-têtes « Historique » et « Derniers changements »
  fusionnés, action sans nom affichée « — ».
- **Connexion au PC** : paragraphe final fusionné dans le footer « Adresses
  rapides », URL retirée de la ligne État (déjà dans Accès rapide), textes de
  révocation du jeton dédoublonnés, état vide de découverte raccourci.
- **Tweaks** : ligne visible « Respring » dans le hub (Thèmes & système) ;
  écran « Configuration » renommé « Écran verrouillé et supervision » comme
  dans le hub.
- **Code mort** : `Fmt.mbps`, `ProcessesResponse`,
  `SharedApplicationInventory.invalidate` supprimés. Côté SideInstaller
  amont : écrans `AboutView`, `CertsView`, `JITView`, `PairingView` supprimés
  et `RootView.swift` réduit à `ToolPopup` ; les composants partagés restent.
- **Garde-fou** : `ios/tools/check_dead_code.py` liste les vues, types, routes
  et fonctions sans référence (hors SideInstaller/ios-app) et tourne dans le
  workflow Lint (job `swift-dead-code`).
- **Tests** : `KixouCoreTests` couvre `Fmt.int/clock/bytes`, le calcul
  `EcoScore` et le décodage de `EnergySummary`, `MonthlyReport` et
  `EnergySavings`.
- **Version** : app + widget + Live Activity **4.4** (build 41).

### Respring visible sans document chargé (4.4, build 40)

- **Préréglages** : le bouton « Respring (NeoSpring) » est aussi affiché
  quand aucun MobileGestalt n'est chargé. Il reste unique : la section
  Appliquer le remplace une fois un document ouvert.
- **Version** : app + widget + Live Activity **4.4** (build 40).

### Respring remis dans Préréglages (4.4, build 39)

- **Préréglages** : bouton « Respring (NeoSpring) » toujours visible (devient
  « Respring maintenant » quand des changements attendent un respring). Le
  menu de barre d'outils retiré au build 38 l'avait fait disparaître.
- **Version** : app + widget + Live Activity **4.4** (build 39).

### Tweaks : doublons retirés et code mort nettoyé (4.4, build 38)

- **Hub Tweaks** : le compteur de modifications MobileGestalt n'est plus répété
  trois fois (gardé sur la ligne Modifications) ; le pied d'Appliquer ne
  réexplique plus la méthode déjà détaillée dans l'écran Appliquer ; la route
  d'arrivée `initialRoute` inutilisée est supprimée.
- **Préréglages** : le menu de la barre d'outils qui doublonnait les boutons
  Document (lire, importer, exporter) et les actions d'application est retiré ;
  la ligne « Modifications en attente » en double est retirée.
- **Modifications** : les compteurs du résumé qui répétaient les en-têtes de
  sections sont retirés.
- **MG Control** : le bouton Enregistrer de la barre d'outils en double du
  bouton du formulaire est retiré.
- **Sauvegardes** : textes d'état et d'identité matérielle raccourcis, règles
  déjà affichées ailleurs retirées.
- **Configuration** : l'avertissement MDM/supervision répété en bas d'écran et
  le pied redondant sont retirés.
- **Wallpapers PosterBoard** : bouton d'import en double à l'état vide retiré,
  compteur de sélection en double retiré, textes Clear Collections/Réinitialiser
  raccourcis, libellés « Traitement… »/« Recherche… » en double retirés.
- **Wallpapers vidéo, images de lancement, audio des apps, Dialer Themer** :
  compteurs, limites, consignes et états « Traitement… » répétés retirés.
- **Fichiers système** : le réglage d'intensité pathleak n'existe plus qu'à un
  endroit (Tweaks › Conteneurs) ; la boutique lit la valeur enregistrée.
- **Appliquer / WorkSlop** : pourcentage de progression en double retiré,
  consigne de redémarrage forcé retirée du texte de succès (déjà dans la
  feuille de redémarrage), paragraphe tunnel en double retiré, textes
  PosterBoard dédoublonnés.
- **Code mort** : `ActivationGate`, `KITRuntime.supportLabel`,
  `KITRuntime.isPad`, `KITRuntime.majorMinor`, `KITAccess.releaseAll`,
  `ContainerLocator.refreshIfNeeded`, `KeypadItem.hasOriginalImage`,
  `FileBrowserStore.uniquePath`, `FileBrowserStore.maxInode`,
  `GestaltDocument.backupExportData`, `GestaltDocument.restoreVerifiedImport`,
  `DeviceStatus.modelOrDash`, `AirFlitImages.stagePasscodeTheme`,
  `Pairing.validate`, `Pairing.diagnose`, `PayloadSpec.byFeatureID`,
  `RestoreTypes.riskWarningTitle`, `RestoreTypes.notSupportedMessage` et tout
  `WorkSlop/NuggetCore` (sept fichiers sans appelant, dont `HostManifests`)
  sont supprimés.
- **Version** : app + widget + Live Activity **4.4** (build 38).

### Nettoyage du code mort (4.4, build 37)

- **KixouAPI** : suppression de `saveEnergyTariff` (remplacé par
  `saveEnergySettings`), de `refreshLive` et de `setPowerLed`, sans appelant.
- **Thème et composants** : suppression des vues et composants jamais
  instanciés (`BaselineRail`, `KpiCard`, `MetricTile`, `CommandTile`,
  `KixouCard`, `ConsoleHeader`, `ConsoleSectionHeader`, `KixouSectionTitle`,
  `Hairline`, `TwoColumnGrid`, `ThreeColumnGrid`, `KixouActionFace`,
  `KixouNavButton`, `KixouNavValueButton`, `KITTextField`, `KITCategoryChips`,
  `KITMenuButton`, `WorkSlopDivider`, `WorkSlopField`).
- **Thème** : suppression des jetons et helpers inutilisés (anciens dégradés,
  rayons de carte, échelle typographique, espacements, `kixouFormStyle`).
- **Navigation** : suppression de `KixouRouter` et de son environnement, aucun
  écran ne l'utilisait pour changer d'onglet.
- **Vérification** : aucune référence restante à `SideInstallerRoute` ni aux
  sections retirées ; le toast d'enregistrement énergie indique bien tarif et
  CO₂.
- **Version** : app + widget + Live Activity **4.4** (build 37).

### Doublons retirés dans Control Center, Énergie et Réseau (4.4, build 36)

- **Control Center — hub** : le sous-titre de Mes apps ne répète plus
  « actualisation » et « rafraîchissement » ; la ligne Sources dit clairement
  qu'elle sert à ajouter des catalogues AltStore.
- **Control Center — Installer** : le texte sous la source ne répète plus le
  flux signature/installation déjà expliqué sous le bouton Installer ; chaque
  texte dit seulement ce qu'il faut faire à son endroit.
- **Control Center — Réglages** : la version n'est plus affichée deux fois
  (Mise à jour et À propos) ; la section Signature devient « Signature
  (certificat importé) » pour la distinguer des certificats Apple ID.
- **Énergie** : le score, les économies et les totaux ne répètent plus les
  mêmes montants ; la section « Fenêtre analysée » en double est retirée ; le
  tarif et le CO₂ se règlent uniquement dans Énergie (le rapport mensuel ne
  les réédite plus).
- **Prise connectée** : les lignes fréquence et réseau qui répétaient le texte
  de configuration sont retirées.
- **Réseau** : la liste des appareils n'apparaît plus deux fois dans Hotspot
  et Sécurité Wi-Fi ; les appareils déjà actifs ne sont plus répétés dans
  « Autres appareils connus » ; le pied du double réseau et le statut QoS en
  double sont retirés ; la liste MAC autorisée est reliée à la whitelist
  stricte par un texte.
- **Version** : app + widget + Live Activity **4.4** (build 36).

### Doublons retirés entre les écrans (4.4, build 35)

- **Console / Puissance** : Console se limite au pilotage rapide (profil, mode
  nuit, Live Activity, scènes). Les sections Live, Protection thermique et
  Énergie qui répétaient Puissance et Énergie sont retirées, ainsi que le
  bouton d'arrêt en double dans la barre d'outils. Puissance ne répète plus le
  sélecteur de profil, la jauge ni le débit hotspot : il affiche le profil
  actif (à changer dans Console) et garde le relevé détaillé, les limites, les
  graphes, la matrice et la protection thermique.
- **Scènes / Mode nuit** : le rôle de chacun est clarifié. L'éditeur de scène
  parle d'« Action mode nuit » (raccourci manuel) ; le Mode nuit garde l'état
  global et son horaire quotidien, renommé « Horaire quotidien », avec un texte
  qui renvoie aux scènes pour les enchaînements manuels.
- **Tweaks / MobileGestalt** : le statut MobileGestalt et le nombre de
  sauvegardes ne sont plus affichés deux fois dans le hub ; le statut passe
  dans l'en-tête de la section MobileGestalt et le pairing Tweaks est distingué
  du pairage Control Center par un texte. Dans Appliquer, les notes qui
  répétaient les contrôles (et se contredisaient sur le redémarrage iOS 27)
  sont supprimées.
- **Connexion** : la feuille s'appelle « Connexion au PC » et la section
  Control Center « Connexion à l'iPhone » pour ne plus confondre les deux. La
  version en double est retirée de la feuille de connexion ; « HTTPS serveur »
  (Système) et « Connexion HTTPS » (app) sont reliés par un texte.
- **Version** : app + widget + Live Activity **4.4** (build 35).

### Navigation réorganisée : une seule entrée par écran (4.4, build 34)

- **Table « Autre » allégée** : elle ne contient plus qu'un annuaire de
  quelques lignes : Control Center et Outils PC. Les outils PC (mode nuit,
  écran distant, réseau, fichiers, système, Lean 4, journal d'audit) sont
  rangés dans une sous-liste en deux sections (Pilotage, Système). La version
  reste affichée en pied de table.
- **Suppression des doublons d'entrée** : plus d'entrées vers les onglets
  Console, Apps, Puissance et Tweaks dans Autre ; plus de section Connexion ni
  de miroir des onglets dans Autre ; les écrans Tweaks restent uniquement dans
  l'onglet Tweaks et les écrans Control Center uniquement dans le hub Control
  Center.
- **Énergie et mesures regroupées** : Énergie, Prise connectée, Cible de
  puissance et Énergie par app n'ont plus qu'une entrée permanente, dans
  Puissance › Énergie & mesures ; le rapport mensuel s'ouvre depuis Énergie.
  Les liens en double de Console, Apps et Autre sont retirés.
- **Console = tableau de bord** : profil, Live Activity, chiffres live, scènes,
  protection thermique et résumé d'énergie, sans les liens de navigation qui
  répétaient les autres onglets.
- **Apps = processus et GPU** : la gestion des processus (réduire et restaurer
  le bloat) n'existe plus qu'ici ; Système ne la répète plus.
- **Control Center** : l'état du tunnel, du Wi-Fi et de l'appareil n'est affiché
  que dans le hub ; Réglages ne garde que la configuration (IP de l'iPhone,
  démarrage automatique du tunnel).
- **Clarté** : le journal MobileGestalt de Tweaks est renommé « Journal
  MobileGestalt » pour ne pas être confondu avec le journal d'audit du PC ni
  le journal d'activité de Control Center.
- **Version** : app + widget + Live Activity **4.4** (build 34).

### Mise à jour de l'app depuis les builds GitHub Actions (4.4, build 33)

- **Release roulante `ci-latest`** : après chaque build réussi de `main`, le
  workflow GitHub Actions publie `KixouControl.ipa` dans une release
  pré-versionnée `ci-latest` (titre, numéro de build, commit et lien du run
  dans les notes). L'artefact de workflow reste disponible.
- **Réglages › Control Center › Mise à jour** : l'écran Réglages et journal
  affiche la version installée, vérifie le dernier build publié et propose
  « Installer la mise à jour » : l'IPA est téléchargé puis installé par-dessus
  cette copie avec le compte Apple ou le certificat importé, sans passer par
  l'app Fichiers ni par l'onglet Installer. La progression, la confirmation
  des App ID, l'annulation et les erreurs s'affichent dans la section ; la
  connexion Apple (2FA, choix d'équipe) y fonctionne aussi.
- **Version** : app + widget + Live Activity **4.4** (build 33).

### Mes apps — actualisation par app : connexion Apple et erreurs visibles (4.4, build 32)

- **Feuilles de connexion Apple dans Mes apps** : l'actualisation se connecte
  à l'Apple ID ; la demande de code à deux facteurs et le choix de l'équipe
  s'affichent maintenant aussi depuis Mes apps (avant, seul l'écran Installer
  les montrait, l'actualisation pouvait rester bloquée).
- **État en direct et raison d'un échec** : chaque ligne suit la tâche en cours
  (en attente, en cours, terminée) et affiche le message d'erreur si
  l'actualisation échoue, au lieu d'un simple « Rien n'a été actualisé ».
- **App sans IPA** : la ligne indique qu'il n'y a pas d'IPA sur l'iPhone pour
  resigner l'app.
- **Version** : app + widget + Live Activity **4.4** (build 32).

### Export des certificats — profil vérifié et feuille avec les apps installées (4.4, build 31)

- **Profil vérifié avant partage** : le `.mobileprovision` généré est lu et
  contrôlé avant d'être écrit puis partagé : il doit contenir le certificat
  exporté et l'UDID de cet iPhone. Sinon il n'est pas partagé et la raison est
  affichée (le `.p12` reste proposé).
- **Feuille d'export** : la saisie du Bundle ID quitte l'alerte pour une
  feuille dédiée : mot de passe du `.p12`, champ Bundle ID libre, et la liste
  des apps installées sur l'iPhone (lue via la connexion à l'appareil) ; un
  appui sur une app remplit son Bundle ID.
- **Version** : app + widget + Live Activity **4.4** (build 31).

### Export des certificats — .mobileprovision pour le bon App ID (4.4, build 30)

- **App ID de l'app à signer** : le champ « Exporter le certificat » demande
  maintenant le Bundle ID de l'app à signer. Le `.mobileprovision` est créé
  pour cet App ID : celui de l'équipe s'il existe déjà, sinon un App ID
  wildcard qui le couvre, sinon l'App ID du Bundle ID est enregistré.
- **Bundle ID vide** : demande un profil wildcard `*` (comptes Apple payants
  uniquement) ; un compte gratuit reçoit un message lui demandant le Bundle ID
  de l'app.
- Plus aucun App ID arbitraire de l'équipe n'est choisi.
- **Version** : app + widget + Live Activity **4.4** (build 30).

### Export des certificats — .mobileprovision avec le .p12 (4.4, build 29)

- **Deux fichiers à l'export** : l'export d'un certificat produit maintenant
  le `.p12` **et** un `.mobileprovision` (profil de développement de l'équipe
  Apple), partagés ensemble vers l'app de signature ou Fichiers.
- **Profil généré depuis Apple** : il utilise l'App ID générique (`*`) quand
  le compte Apple en a un, sinon un App ID existant de l'équipe (celui de
  Control Center en priorité) ; l'iPhone est enregistré dans l'équipe au
  passage pour figurer dans le profil. Si le profil ne peut pas être créé, le
  `.p12` est quand même exporté et la raison est affichée.
- **Version** : app + widget + Live Activity **4.4** (build 29).

### Dynamic Island — Live Activity « PC en direct » (4.4, build 28)

- **PC en direct dans la Dynamic Island** : nouvelle Live Activity (bouton
  dans Console › Live Activity) avec CPU et charge GPU, température,
  consommation murale, profil et mode nuit, mis à jour en direct par la
  télémétrie. Repli « PC injoignable » quand le PC ne répond plus.
- **Actions depuis la Dynamic Island et l'écran verrouillé** : Mode nuit,
  Éco/Stock et Verrouiller, exécutées directement par l'extension (sans ouvrir
  l'app) et qui rafraîchissent aussitôt l'activité.
- **Version** : app + widget + Live Activity **4.4** (build 28).

### Side Installer — thème Kixou partout, zéro sideinstaller.net, bandeaux masquables (4.4, build 27)

- **Plus de `sideinstaller.net`** : l'écran d'installation affiche
  « Téléchargement du certificat… » et « Importer le certificat de signature
  et son profil ? » ; les messages du service de certificats, les journaux,
  les guides Loopback et le contrôle de source parlent du « service de
  certificats » ou de Control Center. Seule la mention de licence, en bas des
  Réglages, nomme encore le moteur SideInstaller (FrizzleM).
- **Thème Kixou partout** : les écrans réutilisés de l'ancien design
  (Personnaliser un IPA et ses sous-pages, Signaler un problème, Loopback)
  passent sur la palette native de Kixou (clair/sombre, fond groupé, boutons
  système, accent bleu).
- **Bandeaux masquables** : les bandeaux « PC injoignable » et « Jeton d'accès
  requis » ont un bouton croix pour les cacher ; ils réapparaissent quand la
  connexion change ou que l'erreur change.
- **Version** : app + widget + Live Activity **4.4** (build 27).

### Side Installer — identité Control Center partout (4.4, build 26)

- **Nom affiché** : tous les textes visibles de l'installateur (écrans,
  titres, consignes, erreurs, journal, notifications, Live Activities,
  descriptions de permissions, raccourcis Siri) disent désormais
  **Control Center** au lieu de Side Installer / SideInstaller. Les
  traductions des neuf langues suivent.
- **Certificats au nom de Control Center** : le nom d'ordinateur envoyé à
  Apple pour créer un certificat de développement est `Control Center`
  (nouveau certificat « Apple Development: Control Center (…) »). Les
  certificats déjà créés sous l'ancien nom restent utilisables ; il faut
  les révoquer puis en recréer un pour qu'ils portent le nouveau nom.
- **Appairage** : nom d'hôte « Control Center », prompt
  « Jumeler avec Control Center » dans Réglages ; Side by Side affiche
  « Control Center (Side by Side) ».
- **Nom de l'app dans Réglages et Fichiers** : « Control Center » (dossiers
  Sur mon iPhone › Control Center), y compris l'extension Live Activity.
- **Side by Side** : les apps proposées restent SideStore, LiveContainer +
  SideStore, AltStore ou un IPA au choix (par exemple Kixou Control Center) ;
  l'ancien téléchargement de SideInstaller n'est plus proposé.
- **Sources** : aucune source tierce n'est ajoutée d'office ; SideStore,
  AltStore et LiveContainer restent proposés en un toucher.
- **Rapport de problème** : l'issue GitHub pointe vers le dépôt du projet et
  le rapport porte le nom Control Center.
- **Version** : app + widget + Live Activity **4.4** (build 26).

### Side Installer — interface Kixou native dans l'annuaire Autre (4.4, build 25)

- **Interface Kixou native** : l'app SideInstaller n'est plus embarquée telle
  quelle. Ses écrans sont réécrits en `List`/`Form` natifs (thème Kixou,
  français, clair/sombre) dans `SideInstallerUI.swift` et
  `SideInstallerToolsUI.swift` : hub Side Installer, installation (source,
  canal, version, IPA personnalisé par fichier ou lien, personnalisation,
  progression, étapes, code de pairage, guides, double authentification,
  choix d'équipe, conflit de certificat, coût en App IDs, liens reçus),
  compte Apple, pairage, mes apps, certificats, JIT, localisation, droits,
  sources, Side by Side, réglages (signature importée, connexion, Anisette,
  IPA téléchargés, journal détaillé) et journal. Tous les managers et le
  backend copiés sont conservés à l'identique.
- **Barre d'onglets à cinq onglets** : l'onglet Side Installer séparé est
  retiré (avec six onglets, iOS rangeait Autre et Side Installer dans la liste
  système « Plus », d'où deux touchers). Side Installer devient une section
  de premier niveau de l'annuaire **Autre** : chaque fonctionnalité s'ouvre
  en un toucher (hub, installer, mes apps, compte Apple, pairage,
  certificats, JIT, localisation, droits, sources, Side by Side, réglages et
  journal).
- **Bandeau « PC injoignable »** : les bandeaux (jeton requis, PC injoignable)
  sont placés au-dessus du `TabView` dans un `VStack` au lieu d'un
  `safeAreaInset` : ils poussent l'écran vers le bas et ne recouvrent plus le
  haut de l'onglet courant.
- **Version** : app + widget + Live Activity **4.4** (build 25).

### Side Installer — onglet intégré, backend copié à l'identique (4.3, build 24)

- **Onglet Side Installer** : nouvel onglet de KixouControl (entre Tweaks et
  Autre) qui affiche l'app SideInstaller complète : installation de SideStore,
  LiveContainer, Madeira ou AltStore et d'IPA personnalisés, écran « My apps »
  (expiration, rafraîchissement), outils (Side by Side, Pairing, JIT,
  Certificats, Droits, Localisation, Sources, Personnalisation, Mobile Data
  Mode), réglages, à propos et assistant de premier lancement (conditions,
  source officielle, compte Apple).
- **Backend exact** : `SideInstaller/rust-core` (Rust, dépendances vendoriées,
  en-têtes C), `SideInstaller/ios-app`, `SideInstaller/ios-live-activity` et
  `SideInstaller/build-rust.sh` sont copiés tels quels depuis
  FrizzleM/SideInstaller (commit `c4681c8`). GitHub Actions compile
  `SideInstallerFFI.xcframework` (mis en cache) ; le projet Xcode lie
  directement la tranche `ios-arm64` avec `-lc++` et importe le module via le
  `rust-core/include/module.modulemap` copié (évite le conflit de
  `module.modulemap` avec AirliftFFI).
- **Intégration** : `SideInstallerHost.swift` reprend le travail de lancement de
  `SideInstallerApp` et fournit la racine à l'onglet ; les liens
  `sideinstaller://` et les fichiers `.ipa` / `.mobiledevicepairing` / `.plist`
  ouverts dans Kixou sont transmis à SideInstaller. `Info.plist` reprend les
  clés de SideInstaller (types de fichiers, schéma d'URL, services Bonjour,
  tâches d'arrière-plan, modes d'arrière-plan audio et localisation,
  descriptions de permission). Les logos des tuiles sont ajoutés au catalogue
  d'assets ; l'icône de l'app reste celle de Kixou.
- **Live Activities** : nouvelle extension `SideInstallerLiveActivity`
  (identifiant `com.kixou.control.LiveActivity`) pour le code d'appairage et la
  progression d'installation.
- **Raccourcis** : un seul `AppShortcutsProvider` (limite Apple de 10
  raccourcis) avec les 7 raccourcis SideInstaller et 3 raccourcis PC de Kixou ;
  « Mode nuit » reste une action dans l'app Raccourcis.
- **Renommages** : types Kixou en collision renommés (`KixouContentView`,
  `KixouAppsView`, `KixouQRCodeView`, `KixouSectionTitle`, `KixouStatusDot`).
- **Version** : app + widgets **4.3** (build 24).

## 2026-12-19

### Tweaks — journal lisible pendant pathleak (4.2, build 23)

- **Accès ciblé seulement si nécessaire** : en recherche pathleak, `worse_query`
  n'est plus accordé à chaque conteneur. Si un accès parent
  (`/var/mobile/Containers/Data/Application` ou `/var/mobile/Containers`) a
  été accordé, la lecture d'identité (attribut étendu puis repli par dossiers)
  se fait directement, sans appel par conteneur. Sinon, l'accès ciblé est
  limité à 16 conteneurs.
- **Journal** : pendant la recherche rapide et la recherche complète, les
  lignes internes `[wq]` détaillées sont regroupées en un seul résumé
  (`[wq] N ligne(s) worse_query masquée(s) pendant …`). Les lignes
  `[conteneurs]` et `diag` restent lisibles. Les App Groups signés sont
  lus une seule fois puis mis en cache.
- **Version** : app + widget **4.2** (build 23).

### Tweaks — diagnostic identité conteneurs (4.2, build 22)

- **Repli par dossiers** : si l'attribut étendu d'identité est illisible,
  PosterBoard est reconnu par ses dossiers (`com.apple.PosterBoard.plist`,
  `PRBPosterExtensionDataStore`, `PosterBoard`) et le Téléphone par les siens
  (`com.apple.mobilephone.plist`, `AddressBook`, `CallHistoryDB`), en
  recherche rapide, liste directe et pathleak.
- **Diagnostic** : le journal affiche `[conteneurs] … diag <hash>` avec la
  version d'iOS, `lstat`, `access` lecture/écriture, résultat de `getxattr`
  pour `identity` et `identifier` (longueur + valeur ou errno), lecture du
  plist de métadonnées et résultat du repli par dossiers.
- **Journal** : capacité portée à 3000 lignes.
- **Version** : app + widget **4.2** (build 22).

### Tweaks — partage du journal (4.2, build 21)

- **Écran Journal** : bouton « Partager » (`ShareLink` natif) à côté de
  « Copier » pour envoyer les lignes affichées (journal général dont
  `[conteneurs]` et `[wq]`, ou journal MobileGestalt).
- **Version** : app + widget **4.2** (build 21).

### Tweaks — diagnostic conteneur PosterBoard (4.2, build 20)

- **Accès conteneurs** : la recherche accorde l'accès `worse_query` à
  `/var/mobile/Containers` en plus de `/var/mobile/Containers/Data/Application`,
  dès que la liste directe ou l'identité des conteneurs manque (recherche
  rapide et recherche complète pathleak).
- **Journal détaillé** : chaque étape est journalisée (`[conteneurs] 1/6 …
  6/6`) — accès demandé et résultat, liste (nombre ou erreur), identité
  lisible, pathleak (entrées, identité directe, accès ciblé, refus), résultat
  final — avec les étapes internes `[wq]` de worse_query.
- **Version** : app + widget **4.2** (build 20).

### Tweaks — import .tendies et conteneur PosterBoard (4.2, build 19)

- **Import .tendies** : `KITZip.extract` valide désormais les chemins de
  l'archive de façon lexicale (chemin relatif, sans « .. », sans lien
  symbolique) au lieu de comparer des chemins normalisés qui échouaient sur
  iOS (« Archive refusée. »). Les métadonnées macOS (`__MACOSX`, `._*`,
  `.DS_Store`) sont ignorées.
- **Conteneur PosterBoard** : en secours de l'accès au dossier des
  conteneurs, la recherche pathleak accorde l'accès ciblé à chaque conteneur
  candidat avant de relire son identité (attributs ou plist de métadonnées).
- **Version** : app + widget **4.2** (build 19).

### Refonte native iOS (4.2)

- **Coque native** : la barre flottante en verre (`KixouDock`) et les onglets
  montés à la main sont remplacés par un `TabView` système à cinq onglets
  (Console, Apps, Puissance, Tweaks, Autre), chacun avec sa `NavigationStack`
  native, ses grands titres et sa barre d'outils. Le mode clair/sombre suit
  le système (plus de forçage sombre).
- **Design system natif** (`Theme.swift`) : palette de couleurs sémantiques
  iOS (`systemGroupedBackground`, `label`, `separator`, `systemBlue`…),
  suppression des halos, dégradés néon, ombres et capsules en verre. Cartes =
  sections groupées ; `ActionButton`/`MiniButton` = boutons SwiftUI
  `.borderedProminent`/`.bordered` ; `ProfileRail`, `KixouSegmented` =
  `Picker` segmenté natif ; `PowerDial`, `BaselineRail`, `ShareBar` =
  `ProgressView` ; `ToggleRow`/`SliderRow` = `Toggle`/`Slider` natifs ;
  `KixouLinkRow` = ligne style Réglages iOS ; `ConsoleHeader` = titre simple.
- **Écrans principaux réécrits en `List`/`Form` natives** : Console (profil,
  consommation, live, mesure, pilotage, scènes, protection, énergie), Apps
  (recherche `.searchable`, tri et actions dans un `Menu`, fermeture de
  processus), Puissance (profil, mesures, limites, graphes, matrice silicon,
  watchdog), Tweaks (hub en sections : appareil et accès, MobileGestalt,
  thèmes et système, appliquer, groupes WorkSlop, conteneurs, aide) et Autre
  (annuaire en sections avec recherche native).
- **Tous les écrans secondaires refaits en SwiftUI natif** : Énergie, Réseau,
  Mode nuit, Écran distant, Fichiers, Scènes, Lean 4, Onboarding, Système et
  réglages, Journal d'audit, Rapport mensuel, Prise connectée, Cible de
  puissance, Énergie par app, QR et partage, et toutes les vues Tweaks
  (MobileGestalt, PosterBoard, wallpapers vidéo, images de lancement, audio
  des apps, Dialer, Configuration, Fichiers système) et WorkSlop (tweaks,
  icônes, AirFlit, appliquer, aide).
- **Version** : app + widget **4.2** (build 18).

### Fusion Tweaks (4.1) — WorkSlop + Erosion + GestaltX

- **Un seul module Tweaks** : l'onglet **Modules** est renommé **Tweaks**
  (icône `wrench.and.screwdriver`) et ouvre le hub fusionné
  `IOSTweaksHomeView`, qui réunit dans une seule page les fonctions de
  **WorkSlop**, **Erosion** et **GestaltX** :
  - **Appareil & accès** : fichier d'appairage `.plist` (importer, réimporter,
    supprimer), tunnel VPN, modèle, version iOS, état MobileGestalt,
    sauvegardes, rafraîchir, fiche tunnel VPN, respring NeoSpring ;
  - **MobileGestalt** : Préréglages, Modifications, MG Control, Sauvegardes,
    Journal ;
  - **Thèmes & système** : Wallpapers PosterBoard, wallpapers vidéo, images de
    lancement, audio des apps, Dialer Themer, écran verrouillé et supervision,
    fichiers système ;
  - **Appliquer** : tweaks préparés et icônes personnalisées, prêt à envoyer ;
  - **Tweaks iPhone** : les huit groupes WorkSlop (Liquid Glass, SpringBoard,
    Daemons, Recommandés, Apple Internal, PosterBoard, Icônes personnalisées,
    AirFlit) ;
  - **Aide & sécurité** : guide de configuration, à propos et risques ;
  - **Conteneurs** : hashes PosterBoard / Téléphone et intensité pathleak.
- **Route unique** : `TweakRoute` est étendue aux écrans WorkSlop (`apply`,
  `group`, `icons`, `airFlit`, `guide`, `about`) ; `WorkSlopRoute` disparaît.
  Une seule pile de navigation sert les trois banques de fonctions et chaque
  destination réapplique tous les objets d'environnement.
- **Fichiers retirés** : `ModulesView.swift` (ancien hub à deux cartes) et
  `WorkSlop/Views/WorkSlopHomeView.swift` (ancien hub WorkSlop), absorbés par
  `IOSTweaksHomeView.swift`.
- **Console et Autre** : la Console renvoie vers l'onglet Tweaks (tuile
  « Tweaks iPhone ») et vers Autre ; l'annuaire `AutreView` fusionne les
  catégories « Tweaks iOS » et « WorkSlop » en une seule catégorie **Tweaks**
  (hub, 12 écrans Erosion / GestaltX, Appliquer, huit groupes WorkSlop, guide,
  à propos) et ouvre chaque écran directement via `TweakRoute`.
- **Coque** : `KixouActionFace` (visage partagé des boutons de navigation) et
  `KixouNavValueButton` (bouton poussant une valeur Hashable) dans
  `KixouShell.swift`.
- **Version** : app + widget **4.1** (build 16).

### Tweaks iOS — correctif conteneur PosterBoard (4.1, build 17)

- **Conteneur PosterBoard introuvable** : `ContainerLocator` lit désormais
  l'accès au dossier des conteneurs via `worse_query` (`KITAccess.grant`)
  avant de lister les conteneurs ou de lire leurs attributs. Sans cette
  extension, la liste et les attributs étaient refusés et le hash restait
  vide. `KITBundleIDForPath` accepte aussi le plist de métadonnées
  `.com.apple.mobile_container_manager.metadata.plist` en repli.
- **Écriture PosterBoard / Téléphone** : `KITAccess.grantChain` accorde
  l'accès au plus proche dossier parent existant ; l'application des
  wallpapers vérifie l'accès réel au dossier cible avant de copier et
  n'annonce plus « accès refusé » sur un dossier absent.
- **Version** : app + widget **4.1** (build 17).

### Refonte totale de l'app iOS (4.0) — Kixou Nova

- **Nouvelle coque** (`ContentView`, `KixouShell`) : barre d'onglets flottante en
  verre (`KixouDock`) à cinq destinations — **Console**, **Apps**, **Puissance**,
  **Modules**, **Autre** — à la place de la barre système à six onglets. Chaque
  onglet visité reste monté (état et position conservés) ; un routeur
  (`KixouRouter`) permet aux écrans de basculer d'onglet.
- **Nouvel onglet Modules** (`ModulesView`) : hub des deux modules iPhone,
  **Tweaks iOS** et **WorkSlop**, avec état, aperçu et accès direct à chacun de
  leurs écrans (Préréglages, MG Control, sauvegardes, wallpapers, vidéo, images
  de lancement, audio, Dialer, configuration, fichiers ; Appliquer, groupes de
  tweaks, icônes, AirFlit, guide, à propos).
- **Nouvel onglet Autre** (`AutreView`, ex-`MoreView`) : annuaire universel
  contenant **absolument toutes les catégories, tous les onglets et tous les
  écrans** de l'app (Pilotage, Tweaks iOS, WorkSlop, Outils, Mesures & énergie,
  Système & application), avec recherche instantanée, connexion et version.
- **Console 4.0** (`HomeView`) : accueil repensé avec la grille « Pilotage »
  (Mode nuit, Écran distant, Fichiers, Système), la grille « Explorer »
  (Énergie, Réseau, Tweaks iOS, Modules) et l'accès à Autre.
- **Puissance** (`PowerView`) : nouvel encart « Énergie & mesures » (Énergie,
  Prise connectée, Cible de puissance, Énergie par app, Rapport mensuel).
  L'onglet Apps renvoie vers Autre à la place du bouton « Outils et réglages ».
- **Écrans poussables** : Puissance, Énergie, Réseau, WorkSlop et Tweaks iOS ne
  portent plus leur propre `NavigationStack` ; ils se poussent dans la pile de
  l'onglet ou de l'annuaire (retour natif). Les hubs Tweaks iOS et WorkSlop
  acceptent une route d'arrivée (`initialRoute`) pour ouvrir un écran direct.
  WorkSlop réapplique ses trois stores sur chaque écran poussé.
- **Thème Aurora 4 « Polaire »** (`Theme.swift`) : nouvelle palette cyan
  électrique sur nuit polaire (accent `#62E4FF`, ambre en partenaire), fond à
  quatre halos, titres Console en dégradé cyan, cartes et boutons réaccordés.
  Tous les écrans héritent du nouveau thème par les jetons partagés.
- **Version** : app + widget **4.0** (build 15).

### Tweaks iOS (3.2) — App Audio Library, App Launch Images et wallpapers vidéo

- **Wallpapers vidéo** (`WallpaperVideosView`, `WallpaperVideosStore`,
  `Engine/WallpaperVideos.swift`, `Resources/VideoCAML`) : jusqu'à 5 vidéos
  choisies dans Photos (12 s par défaut, 60 s avec l'option), aperçu en boucle,
  lecture aller-retour, conversion image par image (30 i/s, 2796 px max) en
  descripteurs CollectionsPoster, ajout dans les paquets PosterBoard puis
  application. Licence Pocket Poster (GPL-3.0) ajoutée.
- **Images de lancement** (`LaunchArtworkView`, `Engine/LaunchArtworkCatalog`,
  `LaunchArtworkFiles`, `LaunchArtworkImages`, `LaunchArtworkStore`,
  `Engine/ContainerOriginals.swift`, `Engine/SharedApplicationInventory.swift`,
  `Engine/GXCustomizationAccess.h/.m`, `GXLaunchServicesDatabase`,
  `GXLaunchServicesParser`) : liste des apps avec images SplashBoard lisibles,
  aperçu, photo recadrée aux dimensions de chaque image, sauvegarde `.bak`
  vérifiée avec xattr propriétaire, restauration, enregistrement dans Photos
  (`NSPhotoLibraryAddUsageDescription`).
- **Audio des apps** (`AppAudioLibraryView`, `AppSoundModel`,
  `Engine/AppSoundCodec.swift`, `AppSoundFiles.swift`, `AppSoundStore.swift`) :
  apps avec sons dans `Sound` / `Sounds` (et groupes d'apps), écoute du son
  actuel et du remplaçant, conversion au format / fréquence / canaux du son
  cible, remplacement avec sauvegarde `.bak`, restauration, création d'un son
  par nom exact dans `Library/Sounds`, ouverture de l'app. La capture via
  console d'appareil / appairage n'est pas incluse.
- **Hub Tweaks iOS** : trois nouvelles routes (`videos`, `launchImages`,
  `appAudio`) dans la carte Thèmes ; `PosterBoardTweaksStore` accepte les
  paquets générés localement ; `KITDevice` (identifiant d'installation et
  dossier `KixouTweaks/` dans Application Support).
- **Correctif (build 14)** : ouvrir un écran du menu Tweaks iOS (Préréglages,
  Champs, Sauvegardes, Journal, PosterBoard, Wallpapers vidéo, Images de
  lancement, Audio des apps, Dialer, Configuration, Fichiers) ne plante plus.
  `IOSTweaksHomeView` réapplique les six objets d'environnement sur chaque vue
  poussée par `navigationDestination` ; sans eux, `EnvironmentObject.error()`
  arrêtait l'app dans `GestaltPresetsView` (SIGTRAP).
- **Version** : app + widget **3.2** (build 14).

### Tweaks iOS (3.1) — remplacement des Tweaks PC

- **Suppression des Tweaks PC** : `core/pc_tweaks.py`, `ui/routers/tweaks.py`,
  `ui/static/js/dashboard.tweaks.js`, `tests/test_pc_tweaks.py`, la section
  `#tab-tweaks` du dashboard, l'onglet et les commandes JS associées, les
  routes `/api/tweaks*` et les vues Swift `TweaksView.swift`,
  `TweaksToolsView.swift`, `TweaksSupport.swift`, ainsi que les méthodes
  `fetchTweaks*` de `KixouAPI.swift`, sont supprimés. Le Service Worker passe en
  `kixou-v3`.
- **Nouveau module iOS `ios/KixouControl/IOSTweaks/`** (écran *Tweaks iOS*
  depuis la Console et le hub Plus) :
  - **MobileGestalt** : préréglages Affichage / Appareil / iPad / Intelligence
    / Avancé (catalogue GestaltX traduit), Dynamic Island (capacité + mise en
    page), nom du modèle, région / région de vente / numéro de modèle, WAPI et
    options de cache `CacheData`, revue avant / après, apply avec sauvegarde
    vérifiée + relecture + rollback, restauration par préréglage.
  - **MG Control** : éditeur de champs `CacheExtra` typés, recherche, ajout,
    renommage, suppression.
  - **Sauvegardes** : liste, restauration, ouverture locale, export,
    suppression, restauration de l'identité matérielle, import / export de plist
    local.
  - **PosterBoard** : import `.tendies`, sélection (15 max), apply, reset des
    descriptors, Clear Collections, ouverture.
  - **Dialer Themer** : import ZIP, aperçu, tailles, apply dans
    `TelephonyUI-10`, reset.
  - **Configuration** : footnote d'écran verrouillé et supervision.
  - **Fichiers** : racines, conteneurs (recherche par attributs puis
    pathleak), favoris, aller à un dossier, import / export, renommage,
    suppression, édition texte / plist XML, extraction ZIP.
  - **Journal et respring** : journal MobileGestalt / général, NeoSpring.
- **Moteur** : reprise de GestaltX (huamidev) et Erosion (lunginspector), GNU
  GPL v3 — `worse_query`, `pathleak`, helpers ObjC, `GestaltDocument`,
  `Capabilities`, intégration via bridging header dans `project.yml`. Notices
  et licences dans `IOSTweaks/ThirdPartyNotices.txt` et `IOSTweaks/Licenses/`.
- **Non inclus** : App Audio Library, App Launch Images et wallpapers vidéo
  (extensions GestaltX v1.0.6–1.1.1).
- **Version** : app + widget **3.1** (build 12).

## 2026-12-17

### Refonte visuelle Aurora de l'app iOS (3.0)

- **Design system** (`ios/KixouControl/Theme.swift` réécrit) : palette Aurora
  (fond encre `#05060D`, cartes `#0F1222` → `#1A2038`, ambre `#FFB454`,
  iris `#7C83FF`, mint `#3DDC97`, corail `#FF5C7A`), fond à trois halos fixes,
  cartes en verre à filet dégradé, tuiles bento `MetricTile` / `CommandTile` /
  `KpiCard`, `KixouIconTile`, `KixouSegmented`, cadran `PowerDial` à halo,
  `ScoreRing` / `BaselineRail` / `ShareBar` dégradés, `ProfileRail` segmenté,
  `ActionButton` en dégradé, `MiniButton` et `TechBadge` en capsules,
  `KixouLinkRow` à tuile d'icône, titres et chiffres arrondis.
- **Chrome global** (`KixouAppearance.apply()` dans `KixouControlApp`) : barres
  de navigation transparentes sur le fond aurore, segments ambre ;
  `AccentColor` passe de cyan à l'ambre ; `kixouFormStyle()` appliqué aux
  formulaires de l'éditeur de scènes et d'ajout d'app, fond aurore sur les
  réglages de connexion. Jeton unique `KixouTheme.onAccent` pour l'encre sur
  les boutons clairs, `muted` éclairci pour le contraste sur les tuiles,
  `ActionButton` à dégradé propre aux tons vert, iris et jaune.
- **Écrans** : Console (carte héros en verre, commandes bento + rangée Tweaks,
  statistiques en tuiles, pastilles de lien), Apps (recherche et lignes de
  processus en verre), Puissance (matrice silicon et courbes aux nouvelles
  couleurs), Réseau (en-tête Console, tuiles de mode, de statistiques et
  préréglages QoS), Énergie (sélecteur ambre, rapport, tarif), Plus (lignes
  `KixouLinkRow`, version), Mode nuit (bouton héros), Scènes (`SceneChip` en
  verre), Onboarding (orbe lumineuse, carte de texte en verre, bouton
  dégradé), bannières et bouton de connexion en verre dépoli, lignes de
  redémarrage Système (`KixouLinkRow`), recherche et puces Tweaks en verre,
  champs Fichiers arrondis 14. Titres de navigation des écrans poussés en mode
  compact. Les écrans secondaires héritent de la palette et des composants ;
  l'icône et le logo ne changent pas.
- **Widgets** (`ios/KixouWidgets`) : teintes `KixouWidgetTint` et dégradés de
  fond alignés sur Aurora (ambre, iris, mint, fond `#1A2038` → `#0F1324`).
  Version app + widget **3.0** (build 11).

### Onglet WorkSlop dans l'app iOS (2.4)

- **Nouvel onglet WorkSlop** (`ios/KixouControl/WorkSlop/Views/`) : 4e onglet
  de la `TabView`, dans la DA Console (graphite, accent ambre, libellés FR).
  Sur iPhone, la barre plafonne à cinq onglets visibles : Réseau et Énergie
  passent dans le menu « Plus » système ; sur iPad les six restent visibles.
  `KixouTab.workslop` ajouté dans `Models.swift`.
- **Moteur repris de WorkSlop Mobile** (`ios/KixouControl/WorkSlop/`, 31
  fichiers + pack d'icônes `iOS18Icons/`, 514 fichiers) : `Feature.swift`,
  `Pairing.swift`, `LockdownProbe.swift`, `PayloadBuilder.swift`,
  `PayloadSpec.swift`, `PosterBoardExtractor.swift`, `AirFlit*`, `IOS18Icons`,
  `Stores.swift`, `NuggetCore/` (9 fichiers), `RestoreEngine/` (12 fichiers).
  Types en collision renommés (`TweakSection` → `TweakCategory`,
  `TweakValue` → `TweakScalar`).
- **Écrans** : carte Appareil (import / suppression du pairing `.plist`,
  tunnel VPN, modèle, iOS, sondage), hub des huit groupes (Liquid Glass,
  SpringBoard, Daemons, Recommandés, Apple Internal, PosterBoard, Icônes
  personnalisées, AirFlit), écran de groupe avec interrupteurs verrouillés
  hors appairage + tunnel et fiche Détails, éditeur d'icônes et galeries
  iOS 18 (Clair, Sombre, Teinté + 7 teintes), fichiers `.tendies` / `.batter`,
  AirFlit (`.passthm` et carte Wallet), écran Appliquer (contrôles,
  attestation Localiser, acceptation du risque bootloop iOS 27, mot de passe
  jamais enregistré, progression par phase, annulation réelle, journal,
  feuille de redémarrage), guide de configuration, fiche tunnel et à propos.
- **Projet** : `ZIPFoundation` (paquet Swift), `libsqlite3.tbd` et
  `AirliftFFI.xcframework` (téléchargé par le workflow CI, cache selon
  `.github/airlift-ffi.pin`, exclu de git) dans `project.yml` ; types
  `.tendies`, `.batter`, `.passthm` dans `Info.plist` ; entitlements privés
  `com.apple.private.mobilebackup.allow-full-backup` et
  `com.apple.private.lockdown.enable-ssh` (inertes sur iOS stock). Version
  app + widget **2.4** (build 10).

### Tweaks PC : réglages réversibles, services, écran et entretien

- **Moteur** (`core/pc_tweaks.py`) :
  catalogue de 14 tweaks réversibles en 3 sections (`display`, `taskbar`, `system`)
  — mode sombre, transparence, vitesse des animations, glisser-plein écran,
  alignement de la barre des tâches, secondes, recherche, widgets, Task View,
  fin de tâche, extensions de fichiers, documents récents, mode jeu, note de
  l'écran de verrouillage — plus 34 services Windows en liste blanche figée,
  4 cibles de cache, résolution d'écran via Win32 (`ChangeDisplaySettingsExW`)
  et plantages récents lus dans les dossiers WER. Sauvegarde automatique des
  valeurs d'origine dans `tweaks_state.json` avant la première écriture,
  restauration par tweak ou globale (résolution comprise), rollback si une
  écriture partielle échoue, journal d'audit (`tweak_apply`, `tweak_revert`,
  `tweak_restore`, `tweak_explorer_restart`, `display_resolution`,
  `display_restore`, `service_*`, `tweaks_cache_clean`). Les réglages propres à
  iOS (exploit, icônes, PosterBoard, Siri, spoof) ne s'appliquent pas à un PC
  et ne sont pas simulés.
- **API** (`ui/routers/tweaks.py`) : `GET /api/tweaks`, `POST /api/tweaks/apply`,
  `/revert`, `/restore`, `/restart-explorer`, `GET/POST /api/tweaks/display`,
  `POST /api/tweaks/display/restore`, `GET /api/tweaks/services`,
  `POST /api/tweaks/services/{name}`, `GET /api/tweaks/cache`,
  `POST /api/tweaks/cache/clean`, `GET /api/tweaks/crashes`, derrière
  l'authentification et la garde anti-CSRF existantes.
- **Tests** (`tests/test_pc_tweaks.py`, `tests/conftest.py`) : catalogue, apply /
  revert / restore, rollback sur écriture partielle, validation, registre
  indisponible, services (liste blanche + `sc.exe`), cache confiné et symlinks,
  WER, résolution, redémarrage de l'explorateur, contrat des routes et codes
  HTTP (401 / 403 / 422 / 400 / 200). État isolé dans les tests.
- **Dashboard / PWA** (`ui/static/js/dashboard.tweaks.js`, onglet **Tweaks**) :
  10e onglet en bas, application immédiate, « Restaurer l'original » par
  réglage et « Restaurer tout », résolution, services par groupe, caches et
  plantages ; le Service Worker sert le nouveau script.
- **App iOS native 2.3** (`TweaksView.swift`, `TweaksToolsView.swift`,
  `TweaksSupport.swift`, `KixouAPI.swift`, `HomeView.swift`, `MoreView.swift`) :
  écran **Tweaks** dans la DA Console (état, catalogue avec recherche et
  filtres, résolution d'écran, services, entretien), mises à jour optimistes,
  Face ID sur les actions sensibles, commande rapide sur la Console et entrée
  dans le hub Plus. Version 2.3 (build 9) de l'app et du widget.

### Atelier Lean 4 sur le téléphone

- **Moteur d'exécution** (`core/lean_runner.py`) : détecte Lean 4 via `KIXOU_LEAN_BIN`, le
  `PATH`, `%USERPROFILE%\.elan\bin`, `%ELAN_HOME%\bin`, `.elan\bin` ou
  `%LOCALAPPDATA%\Programs\lean\bin`. Chaque extrait tourne dans un dossier temporaire
  supprimé ensuite, avec `lean --json` et une limite mémoire de 2 Go. Un `def main` bascule
  automatiquement sur `lean --run Main.lean` (détection insensible aux commentaires, docstrings
  et chaînes, attributs `@[...]` acceptés) ; sinon `#eval`, `#check` et les théorèmes sont
  vérifiés par `lean`. Un seul calcul à la fois, délai de 20 s par défaut (60 s maximum),
  30 000 caractères de code, sortie lue au fil de l'eau et plafonnée à 60 000 caractères
  (le surplus est jeté sans remplir le disque), arrêt de l'arbre de processus
  (`taskkill /T /F` sur Windows, groupe de processus sur POSIX), arrêt aussi à la fermeture
  du serveur FastAPI (lifespan). Toutes les réponses d'exécution (succès, erreur, délai,
  occupation, 400) partagent le même schéma de réponse.
- **API** (`ui/routers/lean.py`) : `GET /api/lean/status`, `POST /api/lean/run`,
  `POST /api/lean/stop`, derrière l'authentification et la garde anti-CSRF existantes.
- **Dashboard / PWA** (`ui/static/js/dashboard.lean.js`, onglet **Lean**) : éditeur monospace
  avec numéros de ligne synchronisés, indentation automatique, Tab et `Ctrl/⌘ + Entrée`,
  barre de 16 symboles Lean insérés au curseur, 6 exemples prêts (dont `main` et `sorry`),
  sortie colorée avec ligne et colonne, boutons Arrêter / Copier / Vider, défilement
  automatique vers le résultat sur mobile. Le brouillon et jusqu'à 40 fichiers sont conservés
  dans le stockage local du téléphone. La barre de navigation passe à 9 onglets.
- **App iOS native 2.2** (`ios/KixouControl/LeanView.swift`, `LeanSupport.swift`, `KixouAPI.swift`,
  `MoreView.swift`) : écran **Lean 4** dans le hub Plus (*Apps → Outils et réglages → Lean 4*)
  avec éditeur monospace, brouillon local, 6 exemples, 16 symboles, Exécuter / Arrêter, résultat
  coloré (durée, mode, avertissements, erreurs) et copie de la sortie. `fetchLeanStatus`,
  `runLean` et `stopLean` appellent `GET /api/lean/status`, `POST /api/lean/run` et
  `POST /api/lean/stop` ; l'écran rafraîchit l'état toutes les 2,5 s quand le PC travaille.
  Version 2.2 (build 8) de l'app et du widget ; l'IPA non signée est reconstruite par GitHub
  Actions au push.
- **Toolchain** : Lean 4.37.1 installé via Elan dans `%USERPROFILE%\.elan` (sans modifier le
  `PATH`) et détecté automatiquement par le moteur.
- **Tests** (`tests/test_lean_runner.py`) : 16 tests, dont 8 avec le vrai compilateur (sortie
  `#eval` / `#check`, erreur localisée, mode `--run`, attribut sur `main`, commentaire contenant
  `def main`, sortie énorme plafonnée, délai dépassé, arrêt en cours) et un test HTTP
  (401, 403 anti-CSRF, 400, 422, schéma complet, transmission de `timeout_sec`).

## 2026-12-12

### Mesure réelle, énergie par application, cible, rapport et audit

- **Prise connectée locale** (`core/power_meter.py`) : Tasmota (`Status 8`) et
  Shelly (RPC gen2 et `status` gen1), interrogés en HTTP sur le LAN, jamais via
  un cloud. Le relevé remplace l'estimation partout — dashboard, historique,
  économies et régulateur — et `power.source` passe à `meter`. Repli immédiat
  sur l'estimation si la prise ne répond pas (relevé périmé après 20 s). Le
  polling vit sur son propre thread : aucun tick de télémétrie n'attend le
  réseau.
- **Énergie par application** (`core/app_energy.py`) : la puissance CPU et GPU
  de chaque échantillon est répartie sur les processus (part CPU `psutil`, part
  GPU WDDM) puis cumulée en Wh par nom d'application, avec remise à zéro
  quotidienne. L'onglet Apps gagne une colonne Wh et un classement.
- **Cible de puissance** (`core/power_target.py`) : un régulateur fait monter ou
  descendre l'échelle STOCK → LIGHT → ULTRA → SUPREME pour rester sous une
  cible en watts, avec hystérésis, deux cycles avant de descendre, six avant de
  remonter, et il s'efface devant le mode nuit ou le watchdog thermique.
- **Rapport mensuel** (`core/monthly_report.py`) : PNG d'une page (kWh, coût,
  CO₂, écart à la baseline, barres journalières, puissance moyenne par profil)
  rendu en ~160 ms, plus `GET /api/report/month` en JSON.
- **CO₂** : `co2_g_per_kwh` (56 g/kWh par défaut, réglable 0–1000) ajouté à la
  configuration énergie, aux agrégats et aux deux clients.
- **Journal d'audit** (`core/audit_log.py`) : chaque changement de profil écrit
  une ligne JSONL (source, valeur avant, valeur après). Une fixture `autouse`
  isole le fichier réel pendant les tests.
- **API** : `/api/power/meter` et `/test`, `/api/power/target`,
  `/api/energy/apps` et `/reset`, `/api/report/month` et `/month.png`,
  `/api/audit`, `/api/audit/clear`, `/api/audit/export.json`.
- **Dashboard** : refonte V4 (échelle d'espacement et typographique, cartes à
  filet ambre, badges compacts, en-têtes de tableau collants, table Apps à sept
  colonnes), nouveau module `dashboard.insights.js`, cartes prise connectée,
  puissance cible, Wh par application, rapport et audit, badge MESURÉ / ESTIMÉ
  sur la puissance murale.
- **App iOS 2.1** : cinq écrans (prise, cible, énergie par application,
  rapport, audit), badge de source de mesure et `Theme.swift` étendu
  (espacement, typographie, `ShareBar`, `LadderRail`, `MeasurementBadge`).
- **Tests** : 331 tests, dont 38 pour les nouveaux modules.

### Correctifs de la passe d'audit

- **Échantillonneur par application 19x plus rapide** : la version initiale
  relisait `cpu_times()` processus par processus (**758 ms de CPU toutes les
  10 s**, soit ~8 % d'un cœur, et les parts CPU restaient à zéro car
  `cpu_percent(interval=None)` a besoin d'un objet `Process` persistant).
  `core/gpu_processes.sample_process_cpu()` lit maintenant le compteur PDH
  `\Process(*)\% Processor Time` en une requête, agrégé par nom d'exécutable :
  **39 ms par cycle**, et les parts sont réelles. Le balayage `cpu_times`
  reste en repli si PDH est absent. Cadence adaptative : 10 s quand un client
  regarde, 60 s sinon.
- **Relevé 0 W refusé** : une prise qui répond `0 W` (socket coupée, redémarrage
  du firmware) est traitée comme une panne et non comme une mesure. Sans ce
  garde-fou, le dashboard affichait 0 W et le compteur d'économies créditait
  ~196 Wh/h fictifs.
- **Thread de la prise arrêté au désabonnement** : `update(enabled=False)`
  appelait `stop()` ; auparavant le polling continuait toutes les 5 s.
- **Journal moins bavard** : le relevé réussi passe en INFO une seule fois (puis
  uniquement au retour de la prise) au lieu d'une ligne toutes les 5 s.
- **Le régulateur respecte un choix manuel** : il ne touche plus au profil
  pendant 10 min après un changement fait à la main (`last_manual_action`
  partagé avec l'automatisation).
- **Journées ancrées sur minuit local** : les barres du rapport ne sont plus
  découpées sur minuit UTC (elles décalaient la soirée en France).
- **Rapport honnête** : l'écart à la baseline est calculé sur les heures
  réellement couvertes, et l'en-tête affiche « X j couverts » à côté de la
  fenêtre demandée.

### Télémétrie — 6x moins de CPU par échantillon

- **Cause** : `core/telemetry_engine.py` relisait **tous** les capteurs
  LibreHardwareMonitor à chaque tick. Mesuré sur la machine de référence :
  `Update()` coûte ~20–170 ms pour le 5900X et ~80 ms pour la 4060 Ti, soit
  **34,5 ms de CPU par seconde** (3,5 % d'un cœur) tant qu'un dashboard ou
  l'app iOS est connecté, pour un PC réglé en ultra basse consommation.
- **Cadence par groupe** : le CPU (puissance, Vcore, températures) est relu
  toutes les 2 s, le GPU toutes les 6 s et le stockage toutes les 10 s
  (`LHM_REFRESH_SECONDS`) ; entre deux relevés, les dernières valeurs sont
  réutilisées. Le GPU garde ses valeurs live par NVML (puissance, temp,
  horloges, VRAM, ventilateur, P-State) ; seul le complément LHM (charge du
  contrôleur mémoire, bus PCIe, temp VRAM) arrive toutes les 6 s.
- **Catalogue de capteurs** : les capteurs sont classés **une fois**
  (`_lhm_sensor_target`, fonction pure et testée) au lieu de convertir trois
  chaînes .NET par capteur à chaque tick.
- **Nœuds inutiles ignorés** : un nœud dont aucun capteur n'est affiché
  (carte mère, chipsets) n'est plus mis à jour du tout.
- **Mesure** (temps CPU du processus, 1 Hz, 12 ticks par passe) :
  34,5 ms → **5,9 ms par tick**, soit 3,5 % → 0,6 % d'un cœur.
- **Tests** : classification des groupes, table de correspondance des
  capteurs (dont l'invariant « une sonde de carte mère ne devient jamais une
  température NVMe ») et throttle par groupe.

## 2026-12-09

### Gestionnaire d'apps et télémétrie GPU

- **Nouvel onglet Apps** (dashboard web et app iOS) : liste des processus avec
  CPU, RAM, GPU et VRAM par application, tri (charge, CPU, RAM, GPU, VRAM, nom),
  recherche, filtre « fenêtres visibles » et fin de tâche.
- **Carte mémoire & GPU** : RAM et swap, VRAM utilisée / totale, charge du cœur,
  du contrôleur mémoire et du bus PCIe, températures cœur / hot spot / VRAM,
  fréquences, puissance et limite, ventilateur, génération et largeur PCIe,
  version du pilote.
- **Mesure réelle par processus** : `core/gpu_processes.py` lit les compteurs
  Windows `GPU Engine` et `GPU Process Memory` via PDH (ctypes), sans lancer
  PowerShell. Repli `nvidia-smi` pour les allocations CUDA.
- **API** : `/api/processes` renvoie aussi un résumé CPU / RAM / GPU / VRAM et
  accepte `limit` et `apps_only`. L'arrêt refuse le PID du serveur.
- **iOS** : l'onglet Apps remplace le hub Plus dans la barre ; les outils et
  réglages restent accessibles en bas de l'onglet Apps. Deux tuiles VRAM et RAM
  s'ajoutent aux relevés de la Console.

### App iOS 2.0 — refonte Console

- **Nouvelle direction visuelle** : fond graphite, un seul accent ambre, cartes
  à filet fin, titres de section en micro-capitales et chiffres tabulaires.
  `Theme.swift` porte la palette, l'échelle typographique et les nouveaux
  composants (`ConsoleHeader`, `PowerDial`, `ProfileRail`, `MetricTile`,
  `CommandTile`, `ScoreRing`, `StatusPill`).
- **Accueil « Console »** : cadran 270° de consommation murale avec pourcentage
  sous la baseline stock, rail de profils à quatre crans, grille de commandes
  (nuit, écran, fichiers, système), quatre tuiles live, scènes, protection
  thermique et énergie.
- **Puissance** : même rail de profils, cadran de relevé, limites GPU/CPU,
  trois graphes, matrice 24 threads et watchdog.
- **Énergie** : anneau de score éco, projections jour / mois / an, historique
  24 h / 7 j, totaux, tarif et économies.
- **Plus** : hub en cartes (contrôle, système, connexion, application) au lieu
  d'une liste.
- **Navigation** : cinq onglets renommés (Console, Puissance, Réseau, Énergie,
  Plus), barre d'onglets opaque et en-têtes personnalisés.
- **Sécurité visible** : avertissement « trafic non chiffré » quand l'app
  utilise HTTP.
- **Chargement** : les requêtes d'accueil et de puissance partent en parallèle
  (`async let`) au lieu d'une séquence.
- **Version** : `MARKETING_VERSION 2.0`, build 6.

### Profils éco — deuxième passe

- **Le profil est un plafond** : une limite CPU sauvegardée à 100 % ne peut
  plus annuler le clamp SUPREME (25 %) ou ULTRA (40 %). La valeur choisie par
  l'utilisateur est conservée et revient avec STOCK.
- **Écran et disques** : ULTRA et SUPREME passent en 60 Hz, baissent la
  luminosité (si DDC/CI la relit) et mettent les disques en veille après 60 s.
  Les valeurs d'origine sont restaurées en LIGHT/STOCK.
- **Shedder intégré** : les services et processus lourds (recherche, télémétrie,
  mises à jour, overlays de jeux) sont suspendus en ULTRA/SUPREME et restaurés
  en LIGHT/STOCK.
- **Quarantaine persistante** : un contrôle toutes les 2 min repin les
  programmes ouverts après le passage en éco, au lieu d'une seule passe.
- **Retour thermique** : après un clamp à 80 °C, le profil d'avant revient
  automatiquement après 3 min sous 65 °C (réglable).
- **Arrêt d'urgence annulable** : le watchdog laisse 60 s au lieu de 5 s et
  expose `POST /api/watchdog/cancel-shutdown` (`shutdown /a`), avec un bouton
  dans le dashboard.
- **Nuit par jour** : le planning accepte une liste de jours (lundi = 0) et une
  option « ne pas démarrer si je suis actif » (10 min d'inactivité).
- **Parking calculé** : les pourcentages de core parking viennent du nombre de
  cœurs physiques, plus d'une valeur figée pour le 5900X.
- **Preuve du gain** : chaque échantillon d'énergie est tagué avec le profil
  actif ; `GET /api/energy/impact` renvoie la puissance murale moyenne par
  profil et l'écart avec STOCK, affiché dans l'onglet Énergie.
- **Tests** : 284 tests passent, dont le plafond des limites, le retour
  thermique, l'annulation d'arrêt, les jours actifs et l'impact par profil.

### Backend

- **Un seul chemin de profil** : `core/power_profiles.apply_profile_now`
  possède désormais la séquence CPU / GPU / réseau / périphériques / limites.
  `main.py`, l'automatisation, le mode nuit, le watchdog thermique et le boot
  passent par lui. Corrige deux écarts : `--mode ultra-eco` pouvait réappliquer
  une limite GPU après le verrou P8, et les bascules automatiques ne coupaient
  pas les périphériques.
- **Dashboard web découpé** : `ui/web_dashboard.py` (3 058 lignes) devient un
  assemblage de `ui/routers/` (auth, télémétrie, puissance, réseau, fichiers,
  écran, système, config) et `dashboard.js` est chargé en modules ordonnés.
  Aucune route ni réponse ne change.
- **Sécurité** : `?token=` n'authentifie plus les routes REST ; il reste
  accepté sur la page d'appairage et pour les WebSockets. Si aucun utilisateur
  interactif n'est trouvé, `auth_token.txt` n'est plus lisible par
  `BUILTIN\Users` mais par les administrateurs et SYSTEM.
- **Tests** : 275 tests passent, dont les 6 tests de routage de profil
  auparavant ignorés ; 12 modules `core/` reçoivent leur première suite et
  l'app iOS gagne une cible XCTest.

## 2026-12-03

### Versions

- **App iOS 1.4** (build 5) : toutes les options de l'app iOS (écran, énergie,
  fichiers, réseau, scènes, réglages), iPad et paysage.
- **Backend 2.5.0** : `core/__init__.py` (rotation du jeton, test de débit,
  couleur RGB, action du bouton power, renommage de fichiers, tri des scènes).
- **App iOS 1.3** (build 4) : profil SUPRÊME, plein écran de l'écran distant,
  curseur visible dans le flux, sauvegarde complète et compteurs d'énergie
  persistants.
- **Backend 2.2.2** : `core/__init__.py` (correctifs énergie, CI et perf).
- **Backend 2.2.3** : `core/__init__.py` (durcissement des entrées, shell et
  requêtes mutantes).
- **Backend 2.3.0** : `core/__init__.py` (profil SUPRÊME et curseur distant).
- **Backend 2.4.0** : `core/__init__.py` (remplacement des appels Windows
  coûteux par les API natives et encodage écran accéléré).

### App iOS 1.4

- **Écran distant** : trackpad natif (1 doigt = curseur, 2 doigts = défilement,
  appui long = clic droit), zoom 1×–4× en plein écran, clavier Bluetooth /
  matériel, bouton « Coller » pour le presse-papiers, qualité adaptative
  (bascule automatique `low`/`medium` selon le FPS réel).
- **Énergie** : score éco sur 100 et projections jour / mois / an au tarif
  courant.
- **Notifications** : catégories `thermal` / `intruder` / `hotspot` / `boot` et
  deep links (alerte thermique → écran distant, intrusion → système).
- **Widgets** : deux nouveaux contrôles Centre de contrôle pour le son et le RGB,
  avec lecture de l'état réel.
- **Fichiers** : import multiple, aperçu QuickLook, renommage et exécution d'un
  fichier du dropzone après confirmation.
- **Réseau** : test de débit iPhone ↔ PC (latence, descendant, montant).
- **Scènes** : duplication et réordonnancement ; **processus** : recherche et
  tri CPU / RAM / nom ; **configuration** : import d'un fichier JSON.
- **Terminal** : suppression des séquences ANSI, historique persistant et
  commandes favorites.
- **Connexion** : rotation du jeton depuis l'app, profils multi-serveurs
  (hotspot, Box, PC distant) et file d'attente hors ligne rejouée à la
  reconnexion (les actions destructrices restent exclues).
- **Nouveaux venus** : onboarding de trois pages au premier lancement.
- **Compatibilité** : iPad (`TARGETED_DEVICE_FAMILY = 1,2`) et paysage sur
  iPhone comme sur iPad.
- **Backend** : `POST /api/auth/rotate`, `GET|POST /api/network/speedtest`,
  `POST /api/scenes/reorder`, `POST /api/dropzone/rename`,
  `POST /api/peripherals/rgb-color`, `POST /api/peripherals/power-button-action`.
- **Tests** : `tests/test_ios_extras.py` couvre la rotation de jeton, le
  réordonnancement, le renommage sécurisé et les contrats de routes.

### Optimisations natives

- **Alimentation** : `core/win_power.py` écrit les valeurs AC/DC, duplique,
  renomme et supprime les profils via `PowrProf.dll` au lieu de lancer
  `powercfg` 25 à 30 fois par changement de profil. `powercfg` ne reste
  qu'en secours si l'appel natif échoue. Les attributs cachés ne sont plus
  déverrouillés : `-ATTRIB_HIDE` ne changeait que la visibilité dans le
  Panneau de configuration, pas la valeur écrite.
- **Périphériques** : `core/win_device.py` active/désactive les nœuds PnP via
  `CfgMgr32`, coupe/réarme le réveil et la gestion d'énergie des NIC via WMI
  (`MSPower_DeviceWakeEnable`, `MSPower_DeviceEnable`) et règle la luminosité
  par `WmiMonitorBrightnessMethods`, sans `pnputil` ni `powercfg
  /devicequery`.
- **Réseau** : `core/win_net.py` lit la table ARP avec `GetIpNetTable`, liste
  les routes et adresses par WMI, active/désactive les cartes par
  `Win32_NetworkAdapter.Enable/Disable`, met à jour les mots-clés Realtek
  existants dans le registre et bascule la catégorie réseau par
  `INetwork::SetCategory`. `core/win_firewall.py` crée les règles 8080 /
  8443 / 5353 / 5354 et les blocages d'intrus par `INetFwPolicy2` ;
  `core/win_services.py` démarre/arrête les services via `psutil` et
  `win32serviceutil`. Plus de `netsh`, `arp -a` ni script PowerShell pour ces
  chemins.
- **GPU** : NVML reste prioritaire ; `nvidia-smi` n'est exécuté qu'en secours
  d'un échec NVML (limite de puissance, verrouillage et reset des horloges).
- **Écran distant** : `core/screen_streamer.py` garde une instance `mss` par
  thread, réduit les frames par `Image.reduce()` quand le ratio est entier et
  encode en JPEG avec `simplejpeg` (libjpeg-turbo) quand il est installé.
  `optimize=True` est désactivé côté Pillow : il ajoutait une seconde passe
  sans gain visible. Mesures locales : 3840×2160 → 1280 passe de ~41 ms à
  ~11 ms, 2560×1440 → 1280 de ~24 ms à ~8 ms.

### Profil éco suprême

- **SUPREME_ECO** : nouveau profil disponible dans le dashboard, la TUI (`S`),
  l'app iOS, les scènes, le profil de démarrage et le profil de réveil.
- **CPU** : plafond à 1,2 GHz, throttle max 25 %, boost/PBO coupé, EPP 100 et
  C6 profond. Le parking reste à 17 % (4 threads) pour ne pas couper la
  liaison ICS/DHCP du hotspot iPhone.
- **Périphériques** : verrouillage du bouton power, LED châssis éteinte,
  Bluetooth, webcam et RGB coupés. Les profils LIGHT/STOCK restaurent ces
  périphériques, y compris après un passage par ULTRA ou SUPRÊME.
- **GPU/réseau** : P8 lockdown, NIC secondaires désactivées et hotspot
  protégé, comme ULTRA-ECO.

### Écran distant

- **Curseur visible** : `mss` 10.x n'inclut pas le curseur sous Windows, donc
  le streamer dessine une flèche blanche à halo noir à la position réelle
  (`GetPhysicalCursorPos`), après redimensionnement de la frame.
- **Plein écran web** : bouton « Plein écran » sur la carte écran, Fullscreen
  API native avec repli CSS pour Safari iOS, bouton de sortie et touche Échap.
- **Plein écran iOS** : bouton d'agrandissement sur l'aperçu, `fullScreenCover`
  avec l'image live, tap-to-click et bouton de fermeture.

### Sauvegarde et restauration complètes

- **Bundle v2** : `GET /api/config/export` exporte désormais tous les réglages
  persistants — `state_backup`, scènes, profils de démarrage et de réveil,
  limites matérielles, automatisations, alertes, tarif énergie, seuils du
  watchdog, mode Wi-Fi et appareils connus (`core/config_bundle.py`).
- **Import sûr** : `POST /api/config/import/preview` valide le fichier et liste
  les fichiers qui changeraient sans rien écrire ; `POST /api/config/import`
  applique l'ensemble d'un seul coup. Un seul fichier invalide annule tout,
  donc une restauration ne peut plus laisser la configuration à moitié écrasée.
- **Rétrocompatible** : les anciens exports v1 (`{"state_backup": …}`) restent
  acceptés, et `state_backup` continue de passer par le sanitizer existant.
- **Secrets** : les jetons d'alerte (Telegram, Discord, ntfy) sont inclus pour
  qu'une sauvegarde soit réellement restaurable. Le bundle porte
  `secrets_included`, et `?include_secrets=false` les vide à la demande.
- **Dashboard** : nouvelle carte « Sauvegarde & restauration » dans l'onglet
  Système (téléchargement, sélection de fichier, aperçu puis confirmation).
- **iOS** : la carte de sauvegarde exporte le nouveau format et documente son
  contenu.

### Énergie

- **Compteur à vie** : les Wh économisés sont persistés dans
  `energy_saved.json` (flush toutes les 60 s et à l'arrêt) au lieu de repartir
  de zéro à chaque redémarrage du service. Le snapshot expose
  `power.lifetime_wh_saved` en plus de `cumulative_wh_saved`.

### Performance

- **Historique d'énergie** : `summary()` ouvre une seule connexion SQLite et
  calcule les trois fenêtres (jour / semaine / période) en un seul scan
  conditionnel, au lieu de quatre connexions et trois scans redondants. Le
  `PRAGMA journal_mode=WAL` n'est plus réappliqué à chaque connexion.
- **Jeton d'accès** : `current_token()` ne relit plus le fichier à chaque
  requête ; il met le jeton en cache et ne le recharge que si `(mtime, taille)`
  change, ce qui préserve la détection d'un jeton régénéré par l'autre compte.

### Sécurité

- **Anti-CSRF** : les requêtes mutantes authentifiées par le cookie du dashboard
  doivent désormais venir de la même origine (`Origin` / `Sec-Fetch-Site`). Un
  client natif ou un script qui envoie `X-Kixou-Token` reste exempté, donc
  l'app iOS et les automatisations ne changent pas. Les WebSockets télémétrie
  et écran appliquent le même contrôle d'origine.
- **Dropzone** : les noms de fichiers sont normalisés (traversée, noms réservés
  Windows `CON`/`NUL`/`COM1`, caractères interdits, point/espaces finaux) et la
  cible doit rester dans le dossier de dépôt, y compris via un lien symbolique.
  L'upload refusé renvoie 400 au lieu d'écrire hors zone.
- **Lancement de fichiers** : la liste noire d'exécution neutralise les
  contournements Windows `evil.exe.`, `evil.exe ` et `evil.exe::$DATA`, et
  couvre les formats de script/installeur supplémentaires (`.pif`, `.cpl`,
  `.msc`, `.jar`, `.url`, `.scf`, `.inf`, `.chm`…).
- **Wi-Fi** : `trust`/`block`/`unblock` valident l'adresse MAC et l'IP avant de
  créer une règle de pare-feu. Une valeur vide ou `any` ne peut plus bloquer
  tout le trafic.
- **PowerShell** : les descriptions d'adaptateurs, le SSID, la phrase de passe
  et le chemin de Python sont échappés comme littéraux (`core/shell_safety.py`).
  Les listes de matériel importées depuis une sauvegarde sont validées
  (chaînes courtes uniquement, sans caractère de contrôle).

### Correctifs et CI

- **Économies d'énergie réparées** : `GET /api/energy/savings` lit le snapshot
  réel (`power.total_wall_watts`) au lieu d'un attribut inexistant ; la carte
  iOS n'affiche plus 0. La baseline est unifiée à 115 W
  (`BASELINE_STOCK_IDLE_WATTS`) sur le web et l'iPhone.
- **Compteur à vie visible** : le dashboard et les vues Home / Power / Énergie
  iOS affichent `lifetime_wh_saved` (repli sur `cumulative_wh_saved`). Seul le
  processus qui possède le serveur écrit le fichier ; la copie télémétrie de
  la TUI reste en lecture seule pour éviter les courses.
- **Script d'optimisation Windows** : les switches survivent à l'élévation UAC
  et le chemin du projet n'est plus codé en dur.
- **CI** : job `pytest-windows` (les tests de routes et de capture jusqu'ici
  ignorés sous Linux), `ruff format --check`, et correction de la dépréciation
  `mss.mss`.
- **Dépôt** : `lib/` retiré du suivi (copie générée de `bin/*.dll`) et
  `bin/lhm.zip` inutilisé supprimé (~12 Mo).

### Profil Éco suprême

- **`SUPREME_ECO`** : nouveau cran sous ULTRA-ECO (`core/cpu_optimizer.py`).
  Plafond 1,2 GHz, throttle max 25 %, boost/PBO coupé, EPP 100 et C6 profond.
- **Hotspot préservé** : le parking reste à 17 % (4 threads / 2 cœurs
  physiques) pour ne pas affamer la pile ICS/DHCP et couper la liaison iPhone.
- **Périphériques** : bouton power verrouillé, LED châssis éteinte, Bluetooth,
  webcam et RGB coupés. Un retour en LIGHT-ECO ou STOCK les restaure
  (`core/power_profiles.py`).
- **Disponible partout** : dashboard web, TUI (`S`), app iOS, profils de
  démarrage et de réveil, scènes et automatisations. Le bundle de configuration
  et les profils persistés acceptent la nouvelle valeur.

### Écran distant

- **Curseur visible** : `mss` n'inclut pas le curseur sous Windows, donc le
  streamer dessine une flèche blanche cerclée de noir à la position réelle
  (`GetPhysicalCursorPos` / `GetCursorPos`), après redimensionnement pour rester
  lisible en qualité basse (`core/screen_streamer.py`).
- **Plein écran web** : bouton « Plein écran » sur la carte écran, Fullscreen
  API native avec repli CSS pour Safari iOS, bouton de sortie et touche Échap.
- **Plein écran iOS** : `fullScreenCover` immersif, tap-to-click conservé et
  bouton de fermeture flottant (`ios/KixouControl/ScreenView.swift`).

## 2026-11-30

### Versions

- **App iOS 1.1** (build 2) : premier build qui embarque le profil au démarrage
  et l'identité Sceau K. La version affichée dans l'app suit désormais
  `MARKETING_VERSION` (`ios/KixouControl/project.yml`).
- **Backend 2.1.0** : `core/__init__.py`.

### Profil au démarrage

- **Choix persistant** : `core/boot_profile.py` mémorise le profil que le PC
  doit adopter à chaque démarrage (`STOCK_GAMING`, `LIGHT_ECO`, `ULTRA_ECO`).
  Contrairement au profil de réveil (one-shot), il reste en place jusqu'au
  prochain changement.
- **Application unique par boot** : le service applique le profil après la
  restauration de sécurité `STOCK`, une seule fois par session Windows
  (marqueur `psutil.boot_time()`). Un redémarrage du service dans la même
  session ne réécrase pas un réglage fait à la main.
- **Priorité** : un `--mode` explicite remplace le profil au démarrage ; le
  profil au réveil à distance est appliqué en dernier et reste prioritaire sur
  les deux.
- **Limites personnalisées** : elles ne sont effacées que si le profil de
  démarrage est `STOCK` ; un profil éco les réapplique.
- **API et clients** : `GET/POST /api/system/boot-profile`, sélecteur « Profil
  au démarrage » dans la carte réseau du dashboard, sélecteur `BootProfile`
  dans l'onglet Réseau iOS, et `boot_profile` dans `/api/bootstrap`.

### Identité visuelle — Sceau K

- **Nouveau logo** : disque ambre, K évidé. Il remplace l'anneau dégradé
  bleu/violet et l'éclair cyan à halo, qui disaient « boost » alors que
  l'app mesure, bride et contrôle.
- **Kit livré** : 17 SVG dans `brand/logo/` (sceau, tuile, mono, petit K,
  wordmark, lockups, icône d'app, favicon), rasters dans `brand/exports/`,
  planche dans `brand/kixou-presentation.png`, guide dans
  `brand/guidelines.md`.
- **Un seul chemin even-odd** pour le sceau : le K est découpé au cercle
  intérieur, sans masque ni `clipPath`. Rendu identique dans Chrome, Safari
  et iOS, et le K reste un vrai trou dans les variantes transparentes.
- **Deux tailles** : le sceau au-dessus de 32 px ; sous 32 px, le même K en
  positif ambre sur tuile encre (favicon, en-tête web).
- **Intégrations** : icône iOS 1024 (RGB, sans alpha), logo in-app 128/256/384
  transparent, favicon et icônes PWA, en-tête du dashboard. La palette encre
  + ambre est conservée ; les accents cyan/violet des graphiques ne changent
  pas.

### Service d'arrière-plan permanent

- **Séparation front-end / service** : `main.py` visuel ne possède plus le
  serveur. Il détecte `127.0.0.1:8080/api/health`, démarre le service détaché
  s'il est absent, puis s'y attache. Fermer la TUI ne coupe plus la télémétrie,
  le dashboard web ni l'échantillonnage de consommation.
- **Instance unique** : verrou exclusif `logs/kixou_server.lock`
  (`core/instance_guard.py`), utilisé par le service et les lancements manuels.
- **Supervision au démarrage** : `scripts/kixou_background_service.ps1` relance
  `main.py --headless --service --boot-stock` s'il meurt, sans fenêtre. Tâche
  planifiée `Kixou_Boot_Orchestrator` réenregistrée via `ScheduledTasks`
  (`ExecutionTimeLimit = 0`, redémarrage auto), avec repli `schtasks.exe`.
- **Démarrage toujours stock** : `boot_manager.ensure_stock_on_boot()` applique
  `STOCK` une seule fois par session Windows (marqueur `psutil.boot_time()`) et
  efface les limites GPU/CPU personnalisées quand aucun profil de démarrage
  éco n'est configuré. La TUI route ses profils par l'API du service pour que
  web, iOS et terminal restent synchronisés.
- **Profil au démarrage** : `core/boot_profile.py` mémorise le profil choisi
  (`STOCK_GAMING`, `LIGHT_ECO`, `ULTRA_ECO`) dans `boot_profile.json` et
  l'applique une fois par démarrage Windows, juste après la restauration de
  sécurité. Contrairement au profil de réveil (one-shot), ce choix est durable.
  Réglable via `GET/POST /api/system/boot-profile`, le sélecteur « Profil au
  démarrage » du dashboard et le picker iOS. Le profil au réveil reste
  prioritaire sur celui du démarrage. Avec un profil éco, les limites fines
  enregistrées ne sont plus effacées par la restauration stock.
- **Jeton lisible par le service** : l'ACL de `auth_token.txt` autorise le compte
  utilisateur et `NT AUTHORITY\SYSTEM`, avec réparation automatique si une
  ancienne version l'avait restreint au seul utilisateur.
- **Activation à chaud** : `scripts/activate_now.ps1` arrête l'ancien serveur
  manuel, libère le port puis démarre la tâche ; `scripts/apply_task_elevated.ps1`
  réenregistre la tâche avec un rapport de vérification.

### Service dans la session utilisateur (correctif dropzone)

- **Cause racine** : le service SYSTEM tournait en session 0 ; `Path.home()`
  pointait vers `systemprofile` (dropzone vide) et la capture d'écran/le
  presse-papiers ne voyaient pas le bureau de l'utilisateur.
- **Deux tâches** : `Kixou_Boot_Orchestrator` (AtStartup, SYSTEM) applique
  seulement `STOCK` + Wake-on-LAN puis sort ; `Kixou_Control_Center_Service`
  (AtLogOn, utilisateur, niveau élevé) supervise le serveur dans la session
  interactive — fermer le dashboard ne l'arrête pas.
- **Dropzone robuste** : `file_dropzone` résout le dossier du compte connecté
  même si un processus SYSTEM l'interroge (repli `C:\Users\Public`).
- **Bascule à chaud** : `scripts/activate_now.ps1` arrête d'abord les deux
  tâches (sinon le superviseur ressuscite l'ancien serveur), réenregistre,
  démarre la tâche utilisateur et vérifie que le listener est bien dans la
  session de la console.

### Wake-on-LAN réel

- `core/wake_on_lan.py` construit et envoie le paquet magique (6×`FF` +
  16×MAC), avec diffusion dirigée `/24` ; route `POST /api/network/wol/wake`.
- **App iOS** : `KixouWakeOnLAN.swift` envoie le paquet en UDP natif
  (SO_BROADCAST), mémorise la MAC et la diffusion apprises, et expose un bouton
  **« Réveiller »** dans la bannière hors-ligne et l'onglet Réseau — utile PC
  éteint.
- Côté Windows : détection du bon sous-carté réseau Realtek, activation
  `WakeOnMagicPacket` / `S5WakeOnLan`, `powercfg /deviceenablewake` et
  désactivation du démarrage rapide (`HiberbootEnabled = 0`).
- `network` expose désormais `wol_broadcast` et `wol_ready` dans
  `/api/bootstrap` et `/api/network/endpoints`.

### Profil appliqué après un réveil à distance

- **App iOS** : un sélecteur « Profil au réveil » (bannière « PC injoignable »
  et onglet Réseau) mémorise `Ne rien changer`, `Stock`, `Light éco` ou
  `Ultra éco`. Après l'envoi du paquet magique, l'app sonde `/api/health`
  toutes les 3 s (adresse enregistrée, IP LAN connue puis `kixou.local`,
  jusqu'à 3 min) et applique le profil via `/api/profile` dès que le PC répond.
  Le choix est conservé dans `UserDefaults` et une tâche d'arrière-plan iOS
  couvre le temps du démarrage si l'app passe en veille.
- **Filet de sécurité côté PC** : le choix est recopié sur
  `POST /api/system/wake-profile` (`core/wake_profile.py`, `wake_profile.json`).
  Le service applique la demande juste après le rétablissement stock du
  démarrage, **une seule fois**, puis remet le réglage à `KEEP` pour ne pas
  peser sur les redémarrages suivants.
- **Dashboard** : même sélecteur dans la carte Wake-on-LAN, alimenté par
  `GET /api/system/wake-profile`.
- **Refactor** : la séquence d'application d'un profil (CPU, GPU, réseau,
  périphériques, limites personnalisées, hotspot préservé) vit désormais dans
  `core/power_profiles.py` et sert à la fois `/api/profile` et le démarrage.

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
- **Écran en direct iOS quand le WebSocket est bloqué** : un chien de garde
  bascule automatiquement sur `GET /api/screen/frame` (≤ 2 fps) si aucune
  trame n'arrive en 3 s, puis revient au socket dès qu'il repart. Le badge
  affiche `CAPTURE` pendant le repli. Une session `URLSession` dédiée, un
  plafond de 8 Mo par message et une reprise propre au retour au premier plan
  évitent les flux figés.
- **« Tous » les écrans** : `monitor=0` (bureau virtuel combiné) est accepté
  par `/ws/screen`, `/api/screen/frame` et la capture ; une valeur hors plage
  retombe sur l'écran principal au lieu de lever une exception.
- **Dashboard** : la vignette d'écran charge la JPEG directement dans
  l'`<img>` (une seule capture par frame au lieu de deux) et n'affiche qu'un
  seul message d'erreur au lieu d'un toast par frame.
- **PC invisible sur le réseau de la Box** : l'app iOS ne dépend plus du
  multicast. Balise UDP 5354 (broadcast + réponse à une sonde `KIXOU?`),
  balayage rapide de tous les sous-réseaux actifs, adresse du dernier serveur
  mémorisée et découverte automatique au lancement quand l'app est hors ligne.
  Les interfaces virtuelles (WARP, VPN, Hyper-V) sont exclues pour ne pas
  envoyer la balise hors du LAN.
- **Diagnostic** : `self_diagnostics` signale désormais un Cloudflare WARP
  connecté (cause fréquente d'un PC injoignable sur le LAN) et vérifie la
  règle pare-feu `Kixou_Discovery_5354`.

### Corrigé

- **Clic sur l'écran distant (web)** : le dashboard envoyait `x_pct`/`y_pct`
  en fraction 0–1 alors que l'API attend des pourcentages 0–100 ; les clics
  tombaient donc près du coin supérieur gauche. Les coordonnées sont
  désormais converties (`× 100`).
- **Molette iOS** : l'app envoyait ±120 « clics », saturés à ±20 par le
  serveur ; elle envoie maintenant ±3 crans, un pas de défilement normal.
- **Sélecteur de moniteur iOS** : « Tous » (index 0, bureau virtuel combiné)
  est de nouveau proposé et réellement diffusé. Côté serveur,
  `_clamp_monitor` ramène un index négatif ou hors bornes sur l'écran
  principal, donc un sélecteur périmé ne peut plus figer ou faire échouer la
  capture.
- **Clic tactile iOS** : la conversion tient compte du letterbox de l'image
  (`scaledToFit`) pour viser le pixel réellement touché.
- **Flux `/ws/screen`** : une erreur de capture transitoire ne ferme plus le
  socket ; le serveur réessaie au tick suivant. Côté iOS, un repli par
  polling HTTP prend le relais quand le WebSocket est bloqué par le réseau
  (badge `CAPTURE`), le flux reprend au retour au premier plan, et un jeton
  invalide ouvre l'écran d'appairage au lieu de marteler le serveur.
- **Saisie de texte distante** : `send_text_string` utilise `SendInput` en
  Unicode (accents, ponctuation) au lieu de PowerShell `SendKeys`, qui
  interprétait `+ ^ % ~ ( ) { } [ ]` comme des raccourcis ; le repli PowerShell
  échappe désormais ces caractères. Une touche inconnue renvoie enfin une
  erreur au lieu d'un faux succès.
- **Aperçu d'écran du dashboard** : chaque JPEG était capturé deux fois (une
  `Image()` cachée puis l'élément visible). Le chargement se fait maintenant
  directement dans l'image affichée, avec un seul message d'erreur au lieu
  d'un par frame.

### Ajouté

- **Balise UDP de découverte** (`core/discovery_beacon.py`) : le PC diffuse
  `KIXOU1 {"service":"kixou","port":…}` sur le port 5354 vers l'adresse de
  diffusion de chaque interface active et répond à une sonde `KIXOU?`. L'app
  iOS écoute cette balise en parallèle de Bonjour, ce qui contourne le
  filtrage multicast de certaines box. Règle pare-feu `Kixou_Discovery_5354`
  créée par les scripts et vérifiée par l'auto-diagnostic.
- **Reconnexion automatique iOS** : au lancement et au retour au premier plan,
  si le serveur enregistré ne répond pas, l'app relance la découverte et se
  connecte au premier PC trouvé (Box ou hotspot).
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
- **Balise de découverte UDP** (`core/discovery_beacon.py`) : datagramme
  `KIXOU1 {json}` diffusé toutes les 3 s sur le port 5354 (broadcast de chaque
  sous-réseau + `255.255.255.255`), avec réponse immédiate à la sonde
  `KIXOU?` ; pare-feu `Kixou_Discovery_5354` ajouté pour les profils privés.
- **Tests** : contrat de la balise UDP (aller-retour, datagrammes étrangers)
  et `monitor=0` sur `/ws/screen` ; les tests de capture sont ignorés quand
  `mss`/`Pillow` ne sont pas installés (CI Linux).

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
- Auto-diagnostic : signale Cloudflare WARP connecté (cause fréquente d'un PC
  invisible sur le LAN, même pare-feu ouvert) et vérifie la règle UDP 5354.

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
