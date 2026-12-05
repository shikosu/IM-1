# Rapport 11 — 16 couleurs : couleur par case de 8 × 8 pixels

> Principe du ZX Spectrum : l'image reste à 1 bit par pixel (256 × 192), mais chaque **case de 8 × 8 pixels** a sa propre paire {fond, encre} choisie parmi les 16 couleurs.
> Coût matériel : **1 bloc BSRAM** (384 mots). Résultat sur TETO : 5 221 images, 0 en retard, 0 coupure du son (émulateur).

## 1. Pourquoi cette solution

| | Mémoire en plus | Résolution | Verdict |
|---|---|---|---|
| **A. Couleur par case** | **1 bloc** | **256 × 192** | **retenue** : texte fin conservé, aplats propres |
| B. 4 bits par pixel | 0 bloc | 128 × 96 | trop grossier |
| C. 4 bits par pixel | +6 blocs (45/46) | 256 × 144 | tramage en damier, mémoire presque pleine |

BSRAM : 39/46 avant, **40/46** après.

## 2. Ce qui change dans le circuit (`im1_ref.v`)

```
 CPU ──SW──► 0x8C00-0x8D7F ──► im1r_attr (384 mots) ──port B──► im1r_video
                                                                  │
 VRAM (bitmap 3 072 mots) ───────────────────────────────────────►│ pixel = 0/1
                                  paire {fond, encre} de la case ─┘ → couleur → palette CGA
```

| Élément | Détail |
|---|---|
| Mémoire d'attributs | `0x8C00`–`0x8D7F`, 384 mots, 2 cases par mot : **octet haut = case de gauche**, octet bas = case de droite. Octet = `{fond[7:4], encre[3:0]}` (même format que le texte). |
| Adresse d'une case | case = (ligne/8) × 32 + colonne/8 ; mot = case / 2 |
| `VID_MODE` (0xF012) | bit 0 = graphique, **bit 1 = couleur par case** (3 = les deux). Avec le bit 1 à 0, tout est comme avant. |
| `VID_COLORS` (0xF013) | en couleur par case, ne sert plus qu'à la **bordure** (fond) |
| Chaîne d'affichage | le port B de la mémoire d'attributs est lu au même étage que la VRAM : **aucun étage de plus**. L'octet est choisi par `bit_d2[3]` (pixel 0–7 du mot = case de gauche). |
| Décodeur | `sel_attr` est prioritaire sur la VRAM ; `rsel` passe sur 3 bits (valeur 4 = attributs) |

## 3. Format `.IMV` (étendu)

* En-tête, mot 9 : bit 0 = son, **bit 1 = couleur par case**.
* Chaque image : `[n][son…]` **puis, si le bit 1 est à 1, les jetons des attributs (384 mots, fin 0x0000), puis les jetons du bitmap**. Mêmes jetons SAUTE / COPIE / REMPLIT.
* Les attributs viennent **d'abord** : ils sont en place avant que le balayage n'atteigne les lignes qui changent, donc pas de case à moitié colorée.
* Un fichier sans le bit 1 est lu exactement comme avant.

## 4. Lecteur `PLAY.IMX`

* `HASATT` (0 ou 2) est ajouté à `VID_MODE` ; les 384 mots d'attributs sont mis à 0 au démarrage.
* `dvid` (bitmap) et `dvat` (attributs) partagent la même boucle de jetons ; la limite d'adresse est dans la variable `LIM`.

## 5. Encodeur : `outils/mkimv.py --couleur-case`

Pour chaque case de 8 × 8 pixels :

1. **Coût d'une paire** (i, j) = somme sur les 64 pixels de la distance (au carré) à la plus proche des deux couleurs.
2. **`--simplicite`** (défaut 0,3) : deux couleurs ne l'emportent sur une seule que si elles font gagner l'équivalent de ce nombre de pixels faux. Plus grand = plus d'aplats, mais le texte fin disparaît (essayé avec 3 : le texte japonais se perdait).
3. **`--stabilite`** (défaut 1) : on garde la paire de l'image précédente tant qu'elle coûte presque autant que la meilleure. Moins de scintillement, fichier plus petit.
4. Une case d'**une seule couleur** laisse ses bits comme à l'image précédente : rien à réécrire.
5. Bits : pixel le plus proche de l'encre (`--trame-case seuil`, défaut) ou tramage de Bayer entre les deux couleurs (`bayer` : plus de nuances, mais bruité sur cette vidéo).

Options utiles : `--saturation 1.3` (couleurs plus franches avant la conversion), `--contraste`, `--gamma`.

```bash
python3 outils/mkimv.py "~/Downloads/video.mp4" TETOC.IMV --couleur-case --verifier
```

Durée : environ 3 minutes pour 3 minutes de vidéo.

## 6. Tests

| Test | Résultat |
|---|---|
| `tb_gfx_ref` (VID_MODE = 1, comme avant) | OK, aucun changement |
| `tb_gfx_attr_ref` : attributs aléatoires, 196 608 pixels décodés | OK |
| `tb_core_attr_ref` : le **vrai CPU** écrit les 384 attributs, relit, l'écran est vérifié pixel par pixel | OK |
| `test_av_prog.py` (émulateur, même programme) | OK |
| `test_play_emu.py` : vidéo de synthèse en couleur (90 images) : images, attributs et couleurs affichées = décodeur de référence | OK |
| TETO en couleur, **5 221 images** : 0 en retard, 0 coupure, son complet (2 741 024 échantillons), dessin le plus long 7,72 ms, **marge 3,55 ms** | OK |

Taille de TETO : 8,56 Mo (49 Ko/s) contre 7,10 Mo en noir et blanc ; 1 065 octets par image en moyenne (dont 48 d'attributs), pire image 4 534 octets.

## 7. Limites

* **Colour clash** : deux couleurs au plus par case de 8 × 8 pixels (16 × 16 pixels à l'écran). Un dégradé ou un détail multicolore dans une case perd des couleurs.
* La palette est la palette CGA : un gris-bleu pâle devient gris clair (`7`), un rose devient rouge clair (`C`) ou blanc.
* Une case dont la paire change à chaque image coûte 1 mot d'attribut + son bitmap : les vidéos très mobiles seront plus lourdes.
* La mémoire d'attributs n'est pas effacée par le circuit : un programme qui l'active doit la remplir (PLAY.IMX la met à 0).

## 8. Et les 4 bits par pixel ?

Voir le rapport 12 (option C : 256 × 144, 16 couleurs par pixel, 6 blocs de plus).

## 9. Pour l'essayer

1. Gowin : remplacer `src/im1_ref.v` par la nouvelle version, resynthétiser et programmer (bitstream = nouvelle mémoire).
2. SD : copier `PLAY.IMX` (nouvelle version) et `TETOC.IMV`.
3. IM-1 : `run play.imx tetoc.imv`.
