# Kixou — guide d'usage du logo

## Le sceau

Le sceau est un disque ambre de rayon 96 sur un canevas 256. Le K est creusé
jusqu'au cercle intérieur de rayon 82, laissant un anneau de 14 unités.

| Paramètre | Valeur |
| --- | --- |
| Canevas | 256 × 256 |
| Disque | rayon 96, centre 128,128 |
| Cercle intérieur | rayon 82 |
| Anneau | 14 |
| Hampe du K | 28 de large, 104 de haut |
| Bras | 28 perpendiculaires, pente 32° |
| Décalage optique | −40 en X (les bras coupés équilibrent le disque) |

Le tout est un seul chemin `evenodd`, sans masque : le K est un trou réel.

## Espace libre

- **Sceau** : au moins 24 unités autour du disque (un quart du rayon), soit
  12,5 % de la largeur du canevas. Aucun texte, trait ou bord d'image ne doit
  entrer dans cette zone.
- **Lockups** : même valeur, mesurée depuis le bord du sceau et la ligne de
  base du wordmark.
- **Petit K** : conserver la tuile encre ; l'espace libre est déjà inclus dans
  la tuile (le K est à 10 % du bord).

## Tailles minimales

| Élément | Écran | Impression |
| --- | --- | --- |
| Sceau | 32 px | 8 mm |
| Petit K (tuile) | 16 px | 4 mm |
| Lockup horizontal | 120 px de large | 30 mm |
| Lockup empilé | 72 px de large | 18 mm |
| Wordmark seul | 96 px de large | 24 mm |

En dessous de 32 px, passer au petit K positif sur tuile encre. Ne jamais
réduire le sceau sous 32 px : le K se referme et le disque devient une tache.

## Couleurs

| Fond | Mark |
| --- | --- |
| Encre `#0B0D14` | Sceau ambre, ou sceau mono blanc |
| Ambre `#F0A34E` | K encre (le sceau devient un disque ambre avec un K encre) |
| Clair / papier | Sceau ambre ou mono noir ; wordmark encre |
| Photo / vidéo | Uniquement sur un panneau encre plein, jamais directement |

Le sceau ne se recolore pas hors palette. Les variantes `mono-black` et
`mono-white` couvrent l'impression, la gravure et les fonds contraints.

## À faire

- Utiliser `kixou-symbol.svg` tel quel : le K est déjà découpé.
- Laisser respirer le mark : 24 unités d'air autour du disque.
- Sur un fond clair, préférer le sceau ambre ou le mono noir.
- Sous 32 px, utiliser `kixou-favicon.svg` / `kixou-mark-small.svg`.
- Pour l'icône iOS, partir de `kixou-app-icon.svg` (1024, fond encre plein).

## À éviter

- ❌ Ajouter un dégradé, un halo, une ombre ou un contour.
- ❌ Incliner, étirer ou déformer le sceau.
- ❌ Recolorer le disque ou le K hors encre / ambre / ivoire / acier.
- ❌ Poser le sceau directement sur une photo sans panneau encre.
- ❌ Utiliser le petit K au-dessus de 64 px (le sceau reprend la main).
- ❌ Recomposer le K à la main : la pente de 32° et la coupe au cercle font
  partie du dessin.
- ❌ Mettre le wordmark sur une seule ligne avec « CONTROL CENTER » collé :
  garder l'interlettrage large du descripteur.

## Fichiers de référence

| Besoin | Fichier |
| --- | --- |
| Sceau transparent | `logo/kixou-symbol.svg` |
| Sceau sur encre | `logo/kixou-symbol-tile.svg` |
| Sceau une couleur | `logo/kixou-symbol-mono-black.svg`, `-white.svg` |
| Petit K sur encre | `logo/kixou-favicon.svg`, `logo/kixou-mark-small.svg` |
| Petit K seul | `logo/kixou-mark-small-transparent.svg` |
| Wordmark | `logo/kixou-wordmark.svg` (+ mono) |
| Lockups | `logo/kixou-lockup-horizontal.svg`, `-stacked.svg` (+ mono) |
| Icône d'app | `logo/kixou-app-icon.svg`, `exports/kixou-app-icon-1024.png` |
