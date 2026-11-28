# Changelog

Toutes les évolutions notables du Control Center. Format inspiré de
[Keep a Changelog](https://keepachangelog.com/fr/1.1.0/) ; le projet n'a pas
encore de version numérotée, les sections sont datées.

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
