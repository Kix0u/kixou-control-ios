# Sécurité

## Versions suivies

Seule la branche `main` est maintenue. Les versions antérieures ne reçoivent pas
de correctifs.

## Signaler une vulnérabilité

Merci de **ne pas ouvrir d'issue publique**. Utilise l'avis de sécurité privé de
GitHub : onglet *Security* → *Report a vulnerability*
(`https://github.com/Kix0u/kixou-control-ios/security/advisories/new`).

Indique si possible :

- la version (commit) et le système (Windows 11, version de Python) ;
- le chemin d'accès utilisé (dashboard web, app iOS, TUI) ;
- les étapes de reproduction et l'impact estimé.

## Modèle de menace

Le Control Center est conçu pour un **réseau de confiance** : LAN domestique ou
hotspot Wi-Fi dédié au PC. Il n'est pas prévu pour être exposé sur Internet.

| Actif | Protection |
| --- | --- |
| Surface de contrôle (REST + WebSocket) | Jeton partagé (`auth_token.txt`), comparaison à temps constant, 8 échecs/min/IP |
| Dashboard web | Cookie `kixou_token` (HttpOnly), en-tête `X-Kixou-Token`, appairage `?token=` |
| App iOS | Jeton dans le trousseau, Face ID sur les actions critiques |
| Secrets locaux | `auth_token.txt`, `certs/`, `vapid_private.pem` ignorés par Git ; ACL NTFS limitée au compte utilisateur et à `NT AUTHORITY\SYSTEM` (le service tourne sans session) |
| Transport | HTTPS local optionnel (port 8443), certificat généré sur le PC |

Hors périmètre : utilisateurs multiples, révocation par appareil, exposition
Internet, sécurité physique du PC.

## Rotation des secrets

À faire après une fuite, un partage d'écran ou un changement d'appareil :

1. **Jeton d'appairage** : supprimer `auth_token.txt` puis redémarrer le serveur.
   Tous les clients (dashboard, app iOS, widgets) doivent être ré-appairés.
2. **Certificat HTTPS / CA** : supprimer `certs/` puis redémarrer ; iOS devra
   réapprouver le certificat.
3. **Clés Web Push (VAPID)** : supprimer `vapid_private.pem` puis redémarrer ;
   les abonnements push existants deviennent invalides.

Les anciennes clés ayant été exposées dans l'historique public du dépôt doivent
être considérées comme compromises : la rotation est obligatoire, pas optionnelle.

## Bonnes pratiques

- Ne jamais committer `auth_token.txt`, `certs/`, `vapid_private.pem` ni les
  fichiers d'état (`*_config.json`, `energy_history.db`).
- Ne pas exposer le port 8080/8443 sur Internet (pas de redirection de box).
- Désactiver le partage de connexion lorsqu'il n'est pas utilisé.
- Vérifier les appareils connectés depuis l'onglet Réseau après un doute.
