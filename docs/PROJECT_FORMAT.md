# Format de projet natif `.mpaint` (version 1)

UTI : `com.macpaintstudio.project` (conforme à `public.data`). Extension : `.mpaint`.

Le fichier est une **property list binaire** Apple (`bplist00`). Il ne contient que des données
(nombres, chaînes, booléens, blobs PNG) : **aucun code exécutable**, aucune référence externe.
L'écriture est atomique (fichier temporaire puis remplacement) via `NSDocument`.

## Racine (dictionnaire)

| Clé           | Type        | Description                                              |
|---------------|-------------|----------------------------------------------------------|
| `format`      | string      | Toujours `MacPaintStudio.Project`                        |
| `version`     | integer     | `1`. Une version supérieure est refusée proprement.      |
| `width`       | integer     | Largeur en pixels (≤ 32 768)                             |
| `height`      | integer     | Hauteur en pixels (≤ 32 768, ≤ 256 mégapixels au total)  |
| `dpi`         | real        | Résolution (points par pouce)                            |
| `colorSpace`  | string      | `sRGB` ou `displayP3`                                    |
| `activeLayer` | integer     | Index du calque actif (0 = calque du bas)                |
| `metadata`    | dictionary  | Chaînes libres (`author`, `comment`…)                    |
| `layers`      | array       | Calques, du bas vers le haut (1 à 256)                   |
| `app`         | string      | Application et version ayant écrit le fichier (info)     |

## Calque (dictionnaire)

| Clé       | Type    | Description                                                    |
|-----------|---------|----------------------------------------------------------------|
| `id`      | string  | UUID                                                           |
| `name`    | string  | Nom affiché                                                    |
| `visible` | bool    | Visibilité                                                     |
| `locked`  | bool    | Verrouillage                                                   |
| `opacity` | real    | 0…1                                                            |
| `png`     | data    | Pixels du calque, PNG RGBA 8 bits, exactement `width × height` |

## Validation à la lecture

Format et version vérifiés, dimensions bornées, nombre de calques borné, chaque PNG décodé via
ImageIO et rejeté si sa taille ne correspond pas au document, identifiants dupliqués régénérés.
