# Rapport 18 : la carte graphique, version 2

*Nuit du 21 au 22 décembre 2026. Suite du rapport 17 (choix des améliorations). Ce document est la référence pour programmer la carte : l'OS peut s'appuyer dessus.*

## État

| | |
|---|---|
| Matériel (Verilog), modèle Python, émulateur | faits, installés dans le dépôt |
| Tests en simulation et en émulateur | §7 |
| Synthèse Gowin, 720p et 480p | **faite le 22/12 : les limites du rapport 17 sont respectées** (§8) |
| Essai sur la carte | **fait en 720p le 22/12** : `gfx_cube`, `gfx_tex` et `gfx_v2` OK (§8) ; 480p pas essayé |

## 1. Ce qui change

| Sujet | Version 1 | Version 2 |
|---|---|---|
| Triangle de 1 000 pixels, Z et Gouraud | 4 219 cycles | **2 454 cycles** (× 1,7) |
| Triangle fin et oblique (200 pixels de long) | 15 669 cycles | **2 708 cycles** (× 5,8) |
| Triangle de 10 pixels | 360 cycles | **207 cycles** (× 1,7) |
| Cube Gouraud de la démo (77 mots) | 22 937 cycles | **9 593 cycles** (× 2,4) |
| Ligne horizontale de 300 pixels | 1 845 cycles | **206 cycles** (× 9) |
| Texture en 3D | sans perspective, 18 mots par triangle | **perspective corrigée**, sommets en cache, 2 mots par triangle |
| Textures en mémoire | 1 (4 096 texels) | **8 192 texels** en 16 blocs, plusieurs textures à la fois |
| Mélange | 50 % | 25 %, 50 %, 75 %, **additif** |
| Texte dans une image | à dessiner avec le CPU | **1 mot par caractère** |
| Envoi des commandes | tout par le CPU | **listes en SDRAM** (CALL) |
| Effacement du plan Z | à chaque image | 1 image sur 4 possible (étiquettes) |

1 cycle = 13,47 ns (`clk_core` à 74,25 MHz). Mesures faites sur le Verilog simulé avec son contrôleur SDRAM.

**Compatibilité.** Un programme écrit pour la version 1 donne la même image, au bit près. Deux conditions :

- les bits 6 à 15 de SET_STATE sont à 0 (ils étaient ignorés avant) ;
- le programme n'envoie pas les codes `0x0A`, `0x0B`, `0x17`, `0x18`, `0x19`, `0x1C`, qui étaient « inconnus » (GFX_CERR + 1).

## 2. Savoir quelle carte est branchée

Lire **GFX_CAPS** à l'adresse `0xF0B4` : `2` pour la version 2, `0` pour l'ancienne. `GFX_ID` reste `0x6F01`.

## 3. SET_STATE (0x09, 2 mots)

| Bits | Rôle | Au reset |
|---|---|---|
| 0 | test Z (un pixel passe si z > Z déjà présent) | 1 |
| 1 | écriture de Z | 1 |
| 2 | Gouraud | 0 |
| 3 | élimination des faces arrière | 0 |
| 4 | tramage de Bayer | 0 |
| 5 | mélange avec l'image déjà présente | 0 |
| **6** | **perspective** (triangles texturés) | 0 |
| **8:7** | **mode de mélange**, si le bit 5 vaut 1 : `00` 50 %, `01` 25 % de la source, `10` 75 % de la source, `11` additif saturé | 0 |
| **9** | **filtrage** des textures par tramage | 0 |
| **10** | **étiquette de Z** active | 0 |
| **12:11** | valeur de l'étiquette (0 à 3) | 0 |
| 15:13 | réservés, à laisser à 0 | 0 |

Valeurs utiles : `0x000F` 3D Gouraud ; `0x025F` 3D texturée complète (Z, Gouraud, faces arrière, tramage, perspective, filtrage) ; `0x01A0` halo additif sans Z ; `0x0120` panneau 75 % ; `0x00A0` voile 25 %.

### Perspective (bit 6)

La carte interpole u·z et v·z puis divise par z à chaque pixel. Elle suppose que **z est proportionnel à 1/profondeur**, ce que fait la géométrie de la carte (`zs = K × 65 536 / ze`). Règles :

- choisir **NEAR ≥ K** dans SET_VIEW : sinon les sommets proches sont tous bloqués à z = 65 535 et la perspective est fausse près de la caméra ;
- pour TRI_TEX envoyé à la main, donner un z proportionnel à 1/profondeur ;
- erreur mesurée : moins de 0,15 texel.

Exemple : `K = 320`, `NEAR = 330`, `f = 400`.

### Filtrage (bit 9)

Chaque pixel lit la texture à un point décalé de ± 0,125 ou ± 0,375 texel, selon sa position modulo 2. Le bord entre deux texels devient un tramage au lieu d'un escalier. C'est une approximation du filtrage bilinéaire, pas un vrai : elle ne lit qu'un texel par pixel et ne coûte rien en vitesse.

### Étiquettes de Z (bits 10 à 12)

Le Z rangé vaut `{étiquette, z[15:2]}`. Une image dessinée avec une étiquette plus grande passe devant toute l'image précédente, donc on n'efface plus Z à chaque image :

| Image | Commandes |
|---|---|
| 0 | CLEAR couleur + Z (`p = 3`), étiquette 0 : SET_STATE \| `0x0400` |
| 1 | CLEAR couleur seule (`p = 1`), étiquette 1 : \| `0x0C00` |
| 2 | CLEAR couleur seule, étiquette 2 : \| `0x1400` |
| 3 | CLEAR couleur seule, étiquette 3 : \| `0x1C00` |
| 4 | comme l'image 0 |

On gagne environ 125 000 cycles par image de 640 × 360 (10 % du temps d'une image à 60 par seconde). On perd 2 bits de précision en z.

## 4. Les nouvelles commandes

| Code | Nom | Mots | Contenu |
|---|---|---|---|
| `0x0A` | SET_TEXT | 5 | p[0] = fond transparent ; x, y, couleur, couleur du fond |
| `0x0B` | GLYPH | 1 | p = caractère ; puis x := x + 8 |
| `0x17` | CALL | 4 | base_h, base_l, n |
| `0x18` | VERTEX_TEX | 7 | p = numéro ; x, y, z, couleur, u, v |
| `0x19` | TRI3_TEX | 2 | p = i0 ; `{i1, i2}` |
| `0x1C` | SET_TEX | 2 | p[3:0] = bloc ; taille `{hl[1:0], wl[1:0]}` |

### Texte : SET_TEXT et GLYPH

Police 8 × 16 du mode texte (CP437), dans la carte. (x, y) est le coin en haut à gauche. Un caractère qui dépasse de la cible n'est **pas dessiné du tout**, mais x avance quand même. Il n'y a pas de retour à la ligne : refaire un SET_TEXT. 173 cycles par caractère, soit environ 4 ms pour remplir un écran de 80 × 22 caractères.

```asm
        LI   R1, 0x0A00        ; SET_TEXT, fond plein
        SW   R1, 3(R5)         ; R5 = 0xF0A0 : GFX_CMD
        LLI  R1, 24
        SW   R1, 3(R5)         ; x
        LLI  R1, 40
        SW   R1, 3(R5)         ; y
        LI   R1, 0xFFFF
        SW   R1, 3(R5)         ; blanc
        SW   R0, 3(R5)         ; sur noir
        LI   R1, 0x0B49        ; GLYPH 'I'
        SW   R1, 3(R5)
```

### Listes : CALL

`CALL base, n` exécute les n mots rangés en SDRAM à partir de l'adresse A16 `{base_h[5:0], base_l}`, comme si le CPU les envoyait. Règles :

- toutes les commandes sont permises dans une liste, y compris SWAP et WAIT_VBL ; un **CALL dans une liste est ignoré** ;
- une liste peut s'arrêter au milieu d'une commande : la suite vient de la FIFO ;
- les mots sont lus par blocs de 512 au plus : ne pas modifier une liste pendant qu'elle s'exécute (attendre `GFX_STAT[1] = 0`) ;
- `GFX_STAT[1]` vaut 1 pendant toute la liste ; `GFX_FREE` ne compte que la FIFO.

C'est la commande la plus utile pour l'OS : on range une fenêtre, un objet 3D ou un fond une seule fois, et on le redessine avec 4 mots. La démo envoie **40 mots par image** au lieu d'environ 540.

### Textures : SET_TEX

La mémoire de texture contient 8 192 texels RGB565, en 16 blocs de 512. SET_TEX choisit le bloc et la taille de la texture utilisée ; LOAD_TEX charge au bloc choisi. Le bloc doit être un multiple de la taille :

| Texture | Texels | Blocs permis |
|---|---|---|
| 64 × 64 | 4 096 | 0, 8 |
| 64 × 32 ou 32 × 64 | 2 048 | 0, 4, 8, 12 |
| 32 × 32 | 1 024 | les pairs |
| 32 × 16 et moins | ≤ 512 | tous |

`SET_TEX 8, 32×32` puis `LOAD_TEX` charge une texture au bloc 8 ; ensuite `SET_TEX` seul suffit pour y revenir. Un LOAD_TEX de 64 × 64 coûte 2 235 cycles, un SET_TEX une dizaine. La mémoire de texture survit au reset du bus, mais le bloc revient à 0.

Conseil : pour couvrir exactement une fois une texture de 64, prendre u de 0 à 16 320 et pas 16 384, pour ne pas lire le premier texel de la répétition au bord.

### 3D texturée : VERTEX_TEX et TRI3_TEX

Comme VERTEX et TRI, avec u et v (1/256 de texel) rangés dans le cache de 256 sommets. Un cube texturé : 24 VERTEX_TEX (4 par face) + 12 TRI3_TEX = 192 mots, une seule fois si on les met dans une liste. TRI3_TEX sur un sommet donné par VERTEX prend les derniers u, v de ce numéro. Pour TRI (sans texture), un sommet de VERTEX_TEX convient.

## 5. Coûts mesurés (cycles à 74,25 MHz)

| Commande | Cycles |
|---|---|
| Triangle avec Z | ≈ 80 + 3 × (6,5 par ligne + 0,5 par pixel) |
| Triangle sans Z | ≈ 80 + 3 par ligne + 1 par pixel |
| VERTEX, VERTEX_TEX | 111, 117 (pendant ce temps le triangle précédent continue de se dessiner) |
| GLYPH | 173 |
| CLEAR couleur + Z, 640 × 360 | 249 870 |
| LINE horizontale de 300 pixels ; oblique | 206 ; 1 846 |
| Lecture d'une commande dans une liste | ≈ 2 par mot, + 2 par commande |

Une image à 60 par seconde dispose de 1 237 500 cycles (900 000 sur la carte 480p, à 54 MHz). La démo en utilise environ 870 000 par image, CLEAR compris.

## 6. Comment c'est fait

1. **Un seul diviseur** au lieu de 12 (`im1gfx_rdiv`) : tous les gradients d'un triangle ont le même dénominateur. On calcule 1/D une fois (table + Newton-Raphson), puis chaque quotient sort en 4 chiffres de 13 bits avec au plus une correction. Le résultat est exact.
2. **Trois étages en parallèle** : pendant que les travées d'un triangle partent en SDRAM, la suite est calculée dans un 2ᵉ tampon, et le triangle suivant est déjà en préparation.
3. **Parcours en serpentin** : une ligne vers la droite, la suivante vers la gauche. On ne retraverse plus la boîte englobante à chaque ligne.
4. **Rafales enchaînées** : la rafale suivante est demandée dès que la précédente est acceptée.
5. **Perspective** : u = U / Z par une table de 1 024 inverses, après avoir décalé Z pour que son bit de poids fort vaille 1. Pas de division par pixel.

Le détail est dans les en-têtes de `gfx/tri_gfx.v`, `gfx/moteur_gfx.v` et `gfx/geo_gfx.v`.

## 7. Vérifications

Trois calculs indépendants donnent la même image, mot pour mot : le Verilog, le modèle Python, et une référence lente écrite seulement d'après ce rapport (`gen_v2.py`, fractions exactes).

| Vérification | Résultat |
|---|---|
| Vecteurs officiels des bancs 3D, texture, mélange et version 2, rejoués avec Verilator | 343 cas sur 343 |
| Scènes aléatoires de toutes les commandes, avec affichage simulé et CPU plus ou moins lent | plus de 200 scènes, 0 écart |
| Ancienne carte, nouvelle carte et modèle sur les mêmes scènes | même image |
| Bancs Verilog de `run_gfx_tests.sh` (carte complète, puce SDRAM modélisée avec ses délais) | 48 bancs sur 49 : OK. Le dernier, très long (`tb_cpuvid0_card`, deux processeurs complets côte à côte), n'était pas fini à la rédaction ; aucun échec |
| Tests d'émulateur de la carte graphique | 15 sur 15, « ECHECS : 0 » |
| Perspective comparée au calcul réel | moins de 0,15 texel d'écart sur tous les pixels testés |
| Démo dans l'émulateur, 720p et 480p | `RESULTAT : OK` |
| Démo sur le Verilog simulé | image exacte, environ 870 000 cycles par image : 60 images par seconde tenues |
| Fautes injectées exprès (mutants) dans les triangles, la géométrie, les textures, le mélange et la version 2 | 139 détectées sur 141 ; les 2 autres (T21, X29) visent `sdram_gfx.v`, qui n'a pas changé, et n'ont pas été rejouées |

Défaut trouvé et corrigé en route : l'ancien LOAD_TEX écrivait un texel de trop quand l'adresse de la texture est impaire. Avec une seule texture en mémoire ça ne se voyait pas ; avec plusieurs, il abîmait la voisine.

Trois bancs ou générateurs ont dû être adaptés, sans changer ce qu'ils vérifient : les codes pris comme « inconnus » (ils existent maintenant), le registre `0xF0B4` (il lisait 0) et les motifs des mutants de `tri_gfx.v` (le fichier a été réécrit).

## 8. Ce qui reste à faire

### Synthèse Gowin (faite)

| | Limite | `v2_720` | `v2_480` | Lot 1, 720 / 480 |
|---|---|---|---|---|
| Cases logiques | ≤ 13 478 (65 %) | **12 732** (61,4 %) | **12 661** (61,1 %) | 12 670 / 12 589 |
| BSRAM | ≤ 36 sur 46 | 32 | 32 | 22 |
| DSP | ≤ 24 | 10 | 10 | 15 |
| `clk_core` maximum (74,25 demandés) | | 78,2 MHz | 86,6 MHz | 87,8 / 80,1 MHz |
| Marge | ≥ + 0,5 ns | **+ 0,68 ns** | **+ 1,92 ns** | + 2,08 / + 0,99 ns |
| Violations | 0 | 0 | 0 | 0 |

La marge du 720p est la valeur à surveiller. Le chemin le plus long va de `busy` (états `fs` de `tri_gfx.v`) à l'adresse du tampon de BLIT, en passant par la sélection du client n° 2 de la SDRAM. Remède simple si une prochaine modification la fait tomber : mettre `busy` dans un registre.

Pour refaire les deux synthèses, dans la console Tcl de Gowin : `source /Users/shikosu/Documents/IM-1-gfx/build/syn17/v2.tcl`, puis `sh releve.sh` dans `build/syn17`.

### Essai sur la carte : les commandes

Le chargement en SRAM ne touche pas à la mémoire flash : éteindre la carte suffit pour revenir en arrière.

```sh
cd /Users/shikosu/Documents/IM-1-gfx
openFPGALoader -b tangnano20k --ftdi-serial 685377B6BD4D build/syn17/v2_720/gfx/impl/pnr/v2_720.fs
python3 outils/im1send.py exemples/gfx_v2.asm --follow
```

(selon la version d'openFPGALoader, l'option s'appelle `--usb-serial-num`)

Attendu : la démo pendant 6 secondes, puis `RESULTAT : OK` sur l'UART. Relancer aussi `gfx_cube.asm` et `gfx_tex.asm`, écrits pour la version 1. **Retour à la version d'avant** : `cp build/lot1/gfx/*.v gfx/`.

### Résultat sur les vraies cartes (22/12/2026, 720p)

| Programme | Contrôle | Résultat |
|---|---|---|
| `gfx_cube.asm` | 0 point faux, aucun mot perdu, `GFX_REJ` = 4 351 | `RESULTAT : OK`, 60,0 images/s |
| `gfx_tex.asm` | 0 point faux, aucun mot perdu, `GFX_REJ` = 0 | `RESULTAT : OK`, 60,0 images/s |
| `gfx_v2.asm` (programme corrigé, voir ci-dessous) | 64 pixels relus et compteurs, vérifiés par le programme | `RESULTAT : OK` (relevé par Téo) |

| Débit (`gfx_cube.asm`) | Version 1 (rapport 16) | Version 2 | Gain |
|---|---|---|---|
| CLEAR + 2 cubes, sans attendre le blanking | 7 190 µs (139,0 images/s) | 5 360 µs (186,5 images/s) | × 1,34 |
| 2 cubes, 24 TRI, sans CLEAR ni test Z | 2 240 µs | 940 µs | × 2,4 |
| petit cube (limité par le CPU et la liaison) | 66 µs | 63 µs | × 1,05 |

**Défaut trouvé dans `gfx_v2.asm`** (le programme, pas la carte) : `utx` faisait `AND`, `POP R2`, puis `BEQ`. Or `POP` se termine par `ADDI R6, R6, 1`, qui change les drapeaux : l'attente de l'émetteur ne se faisait jamais et l'UART ne passait qu'un caractère sur 19 (`g rtip3sRt`). Les caractères reçus correspondent à `RESULTAT : OK` et à aucun message `ECHEC`. L'émulateur ne l'avait pas vu car son UART était instantané dans ce test ; `test_gfx_v2_emu.py` utilise maintenant 115 200 bauds et compte les caractères perdus.

### Pas fait

| Idée du rapport 17 | Raison |
|---|---|
| A-3 (géométrie sur le diviseur partagé) | la géométrie n'a déjà qu'un petit diviseur ; gain faible, et il serait occupé par le triangle suivant |
| M-2 (4 banques SDRAM ouvertes) | le plus gros gain restant pour les petits triangles, mais il change le contrôleur SDRAM : à faire avec la carte sous la main |
| BLIT avec agrandissement, textures à palette, brouillard, éclairage par la carte | pas de mesure de place possible pendant la nuit ; il reste 746 cases sous le plafond |

## 9. Fichiers

| Fichier | Rôle |
|---|---|
| `gfx/tri_gfx.v`, `moteur_gfx.v`, `geo_gfx.v`, `gfx_ref.v` | le matériel, version 2 |
| `outils/gfx_model.py` (`Moteur(v2=True)`), `outils/gfx_card.py` (`GfxCard(etape=12)`) | le modèle et l'émulateur |
| `exemples/gfx_v2.asm`, `GFX_V2.IMX` (fabriqués par `outils/mk_gfx_v2.py`) | la démo |
| `gfx/verif/gen_v2.py`, modules `tb_gv2*` de `tb_gtransp.v`, `outils/test_gfx_v2_emu.py` | les tests |
| `build/lot1/` | la version d'avant (lot 1 du rapport 17), déjà mesurée par Gowin : le plan de secours |
| `build/avant_nuit/` | les fichiers d'origine |
