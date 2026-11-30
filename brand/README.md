# Kixou — identité

Le mark est un **sceau ambre** : un disque plein, un K évidé. Il remplace
l'ancien anneau dégradé bleu/violet et l'éclair cyan à halo.

- Sources vectorielles : `logo/` (17 SVG, source de vérité)
- Rasters : `exports/`
- Planche de présentation : `kixou-presentation.png` (HTML : `presentation.html`)
- Exploration : `concepts/` (pistes, planche, avant/après)

## Pourquoi refaire le logo

L'ancienne icône ne correspondait plus à l'app : l'interface est passée à une
palette encre + un seul accent ambre, des chiffres mono et une lecture
d'instrument. L'éclair dit « boost » ; le produit mesure, bride et contrôle
désormais la consommation.

## Brief

| | |
| --- | --- |
| Nom | Kixou Control Center |
| Public | Le propriétaire du PC : un utilisateur exigeant, soucieux de consommation, de bruit et de contrôle à distance |
| Adjectifs | Précis · calme · technique · nocturne · mesuré |
| Contexte | Icône iOS, favicon du dashboard, marque dans l'app |
| Contraintes | Lisible à 16 px, une couleur, sur fond sombre, sans dégradé ni halo |
| Couleurs | Encre `#0B0D14` · Ambre `#F0A34E` · Ivoire `#EEF0F5` · Acier `#8FA6BF` |

## Direction retenue — Sceau K

Un disque ambre, un K creusé à l'emporte-pièce. Le nom reste le nom, et la
forme la plus dense possible tient à petite taille sans détail fin.

- Disque de rayon 96 sur un canevas 256 ; K creusé jusqu'au cercle intérieur
  de rayon 82, ce qui laisse un anneau régulier de 14 unités.
- K : hampe de 28, bras de 28 perpendiculaires, pente de 32°, hauteur de 104.
- Le K est décalé de 40 unités vers la gauche : les bras coupés par le bord
  équilibrent visuellement le disque, sinon le mark penche à droite.
- **Un seul chemin even-odd**, K déjà découpé au cercle intérieur : aucun
  masque ni `clipPath`. Le K est un vrai trou, et le rendu est identique dans
  Chrome, Safari, iOS et à toutes les tailles.
- Deux couleurs, aucun dégradé, aucune ombre, aucun halo.

Vérifié à 180, 120, 87, 60, 40 et 32 px.

## Deux tailles, deux usages

| Taille | Mark | Fichiers |
| --- | --- | --- |
| ≥ 32 px | Sceau complet (disque + K évidé) | `kixou-symbol*.svg`, `kixou-app-icon.svg`, `kixou-symbol-tile.svg` |
| < 32 px | K positif ambre sur tuile encre | `kixou-favicon.svg`, `kixou-mark-small*.svg` |

Sous 32 px, le K évidé se referme et le disque devient une tache sombre. Le K
positif garde la même hampe, les mêmes bras et la même pente que le sceau :
c'est le même dessin, retourné. Ne pas réduire le sceau sous 32 px ; ne pas
utiliser le petit K au-dessus de 64 px.

## Palette

| Rôle | Valeur | Usage |
| --- | --- | --- |
| Encre | `#0B0D14` | Fond des tuiles, texte, trait du K évidé |
| Ambre | `#F0A34E` | Disque, K positif, accent unique |
| Ivoire | `#EEF0F5` | Texte sur encre, variante claire |
| Acier | `#8FA6BF` | Texte secondaire, désactivé |

Les accents de données du dashboard (cyan/violet) restent inchangés : ils
appartiennent aux graphiques, pas au logo.

## Fichiers livrés

| Fichier | Contenu |
| --- | --- |
| `logo/kixou-symbol.svg` | Sceau transparent, viewBox 32 32 192 192 |
| `logo/kixou-symbol-tile.svg` | Sceau sur tuile encre |
| `logo/kixou-symbol-mono-black.svg` / `-white.svg` | Sceau une couleur |
| `logo/kixou-mark-small.svg` | K positif sur tuile encre (favicon) |
| `logo/kixou-mark-small-transparent.svg` | K positif seul, pour fond encre |
| `logo/kixou-wordmark.svg` (+ mono) | « kixou / CONTROL CENTER » vectorisé |
| `logo/kixou-lockup-horizontal.svg` (+ mono) | Sceau + wordmark côte à côte |
| `logo/kixou-lockup-stacked.svg` (+ mono) | Sceau au-dessus du wordmark |
| `logo/kixou-app-icon.svg` | Icône 1024, disque sur fond encre |
| `logo/kixou-favicon.svg` | Petit K sur tuile encre, 256 |
| `exports/kixou-app-icon-1024.png` | PNG RGB 1024, sans alpha (App Store / iOS) |
| `exports/kixou-symbol-512.png` / `-1024.png` | PNG RGBA transparents |
| `exports/kixou-mark-small-512.png` | PNG RGB du favicon |

## Intégrations

- **iOS** : `AppIcon-1024.png` (RGB 1024, sans alpha) et
  `ControlCenterLogo.imageset` (128/256/384, transparent).
- **Web** : `ui/static/icon.svg` (petit K), `icon.png` / `icon-192.png` /
  `icon-512.png` (sceau sur encre), en-tête `.brand-icon` (petit K inline,
  26 px, tuile encre bordure ambre).
- **Manifest** : thème `#05070a` inchangé.

## Règles rapides

- Sceau sur encre, ambre sur encre, ou mono noir/blanc pour l'impression.
- Ne pas incliner, étirer, ombrer, ni ajouter de dégradé ou de halo.
- Espace libre, tailles minimales et usages : voir `guidelines.md`.
