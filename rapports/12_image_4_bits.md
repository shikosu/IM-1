# Rapport 12 — 16 couleurs par pixel : image 256 × 144, 4 bits par pixel, **en SDRAM** (option C, version 2)

> Chaque pixel a sa propre couleur parmi les 16. Image **256 × 144** (le 16:9 de la vidéo), pixels doublés à l'écran (512 × 288), bandes noires en haut et en bas.
> **Version 2 (7 décembre 2026)** : l'image n'est plus dans la BSRAM (la puce était pleine : refus IF0008, §9) mais dans la **SDRAM de la carte**. Coût matériel : **1 bloc BSRAM** (au lieu de 6) → environ **41 blocs sur 46**. Coût en temps : environ **20 %** du temps de la SDRAM, que le CPU partage avec la vidéo.

## 1. Où est l'image

256 × 144 × 4 bits = 147 456 bits = **9 216 mots** de 16 bits. Un mot = 4 pixels (pixel de gauche = bits 15:12), **64 mots par ligne**, 144 lignes, rangés l'un après l'autre :

```
 mot de l'image  w = ligne × 64 + colonne / 4        (colonne = 0 … 255)
 pixel n° (colonne mod 4) du mot w : bits 15:12, 11:8, 7:4, 3:0
```

Il y a **deux images** en SDRAM (double tampon, §4), chacune sur deux banques de 8 192 mots :

| | banques | adresse SDRAM (mots) |
|---|---|---|
| image 0 | `FB_BANK0` = 504 et 505 | `504 × 8192` = 0x3F0000 … |
| image 1 | 506 et 507 | 0x3F4000 … |

Le CPU voit une image **d'un seul tenant** par les deux fenêtres SDRAM, collées l'une à l'autre :

```
 BANK0 (0xF060) = 504 + 2k      BANK1 (0xF061) = 505 + 2k       (k = 0 ou 1 : l'image)

 0xA000 ┌─────────────────────┐ ─┐
        │  fenêtre 0 (8192)   │  │  mot w de l'image  =  adresse 0xA000 + w
 0xC000 ├─────────────────────┤  │  (w = 0 … 9215 : de 0xA000 à 0xC3FF)
        │  fenêtre 1 : 1 024  │ ─┘
 0xC400 │  mots utiles        │
```

Les banques 504 à 507 sont donc **réservées à l'image** tant qu'on l'affiche (le test complet de la SDRAM `sdram_test.asm` les écrase : sans conséquence, on réécrit l'image après). `FB_BANK0` est un paramètre de `im1r_core` (pair obligatoire).

## 2. Registres

| Adresse | Nom | Rôle |
|---|---|---|
| `0xF012` | `VID_MODE` | bit 0 graphique, bit 1 couleur par case (rapport 11), **bit 2 image 4 bits** (valeur 5 = graphique + 4 bits) |
| `0xF015` | `FB_SHOW` | lecture/écriture : bit 0 = image **demandée** (0 ou 1) ; en lecture, bit 1 = image **affichée** (voir §4) |
| `0xF060`, `0xF061` | `BANK0`, `BANK1` | choisissent les banques vues par les fenêtres (rapport 08) |
| `0xF013` | `VID_COLORS` | seulement la bordure (fond) |

Disparus (version 1) : la fenêtre `0xE000–0xEBFF` et `FB_PAGE`. `0xE000–0xEFFF` est maintenant libre (lit 0).

## 3. Comment la vidéo lit la SDRAM

Le contrôleur vidéo veut **un mot toutes les 8 horloges** (4 pixels doublés) : trop vite et trop irrégulier pour la SDRAM (un accès dure ≈ 9 cycles, sans compter le rafraîchissement). On lit donc **une ligne entière d'avance** dans un petit tampon :

```
 écran :   ligne 94-95    lignes 96-97     lignes 98-99     ...
 image :   (rien)         ligne 0 affichée ligne 1 affichée
 fetch :   ligne 0 ──►    ligne 1 ──►      ligne 2 ──►        « ping-pong »
 tampon :  moitié A       A affichée       B affichée         une moitié se remplit
                          B se remplit     A se remplit       pendant que l'autre est lue
```

* Chaque ligne de l'image est affichée sur **2 lignes d'écran** (pixels doublés en hauteur). La ligne L est donc lue pendant les 2 lignes d'écran qui précèdent (94 + 2L et 95 + 2L) : 1 600 cycles pour lire 64 mots (≈ 10 cycles chacun : environ 40 % de ce temps, le reste pour le CPU).
* Le tampon (`im1r_vfetch`) fait 2 × 64 mots = **1 bloc BSRAM**. La vidéo le lit comme elle lisait la VRAM : même retard d'un cycle, **aucun étage de plus** dans la chaîne d'affichage.
* **Charge** : 144 lignes × 64 mots = 9 216 lectures par image d'écran, soit ≈ 20 % du temps de la SDRAM (84 000 cycles sur 420 000). La mesure sur le circuit simulé (§7) donne l'attente du CPU : moins d'un cycle de plus en moyenne.

### Arbitrage CPU / vidéo (`im1r_core`)

Le contrôleur SDRAM n'accepte qu'**une demande à la fois**. Règles :

1. Si le contrôleur est libre, la demande du CPU passe **directement** (même durée qu'avant : 8–10 cycles en lecture, 6–8 en écriture).
2. Si le contrôleur est occupé (par la vidéo), la demande du CPU est **mémorisée** (`cp_*`) ; `d_ready` reste à 0 : le CPU attend (au plus la fin de l'accès vidéo en cours : **+4 cycles au maximum** mesurés).
3. La vidéo ne demande que si le contrôleur est libre **et** que le CPU ne demande rien et n'attend rien. Le CPU n'est jamais affamé : entre deux accès du CPU, la vidéo prend le contrôleur, puis le CPU repasse devant.
4. `d_ready` ne baisse que pour une demande du CPU : un accès à la RAM, à la VRAM ou aux E/S n'attend jamais, même quand la vidéo occupe la SDRAM.

Pire cas pour une ligne : le CPU martèle la SDRAM, chaque mot vidéo est alors suivi d'un accès CPU ≈ 12 cycles : 64 × (10 + 12) ≈ 1 400 cycles < 1 600. Marge faible mais suffisante (un banc simule exactement ce cas, §7).

## 4. Double image : `FB_SHOW`

Pour afficher une image **sans déchirure** pendant qu'on prépare la suivante :

1. écrire l'image « cachée » (celle que `FB_SHOW` ne désigne pas) par les fenêtres ;
2. `FB_SHOW = k` (0xF015) ;
3. le changement n'est pris en compte qu'**au début de l'image d'écran suivante** (au moment où la ligne 0 de l'image 4 bits est lue, ligne d'écran 94) : toute une image d'écran vient d'**une seule** image mémoire ;
4. lire `FB_SHOW` : **bit 1 = image réellement affichée**. Tant que le bit 1 n'est pas égal à k, il ne faut pas encore réécrire l'ancienne image.

```
        LLI  R1, 1
        SW   R1, 0x15(R5)      ; FB_SHOW = 1
att:    LW   R1, 0x15(R5)
        LLI  R2, 3
        CMP  R1, R2            ; 3 = demandée (bit 0) ET affichée (bit 1)
        BNE  att
```

Le lecteur `PLAY.IMX` n'utilise **pas** le double tampon : le format `.IMV` est un film « différentiel » (chaque image ne code que ce qui change par rapport à la précédente), il faut donc dessiner sur place, devant le balayage, comme avant.

## 5. Format `.IMV` et lecteur

* En-tête : hauteur = 144, mot 9 bit 2 = 1. **Inchangé** par rapport à la version 1 : les fichiers `TETO4.IMV` déjà fabriqués marchent tels quels.
* Chaque image : `[n][son…]` puis **trois suites de jetons** (mots 0 à 3 071, 3 072 à 6 143, 6 144 à 9 215 de l'image, chacune terminée par 0x0000).
* `PLAY.IMX` (nouvelle version) : à l'ouverture il règle `BANK0 = 504`, `BANK1 = 505`, **efface les 9 216 mots** (la SDRAM contient n'importe quoi à la mise sous tension), puis dessine les trois suites à partir de `0xA000`, `0xA000 + 3072` et `0xA000 + 6144`. À la fin il remet `BANK0 = 0`, `BANK1 = 1`.
* Écrire dans la SDRAM coûte ≈ 5 cycles de plus par mot que dans la BSRAM ; le dessin le plus long de la vidéo de synthèse dure 11,2 ms et finit 2,2 ms **avant** le balayage (émulateur).

## 6. Encodeur : `mkimv.py --couleur-pixel` (inchangé)

1. ffmpeg réduit à 256 × 144 (bandes noires si la source n'est pas en 16:9) en RVB.
2. Chaque pixel prend la couleur de la palette CGA la plus proche. `--tramage-pixel N` ajoute un tramage de Bayer d'amplitude N (0 par défaut).
3. `--stabilite-pixel` (défaut 0,3) : un pixel garde sa couleur tant qu'elle n'est pas nettement moins bonne.
4. **`--budget`** (défaut 2 800 mots par image) : un mot de 4 pixels coûte environ 70 cycles à lire sur la carte, et le dessin doit rester devant le balayage.

```bash
python3 outils/mkimv.py "~/Downloads/video.mp4" TETO4.IMV --couleur-pixel --verifier
```

## 7. Tests (Icarus Verilog + émulateur)

| Test | Ce qu'il vérifie | Résultat |
|---|---|---|
| `tb_gfx_fb4_ref` | vidéo + récupérateur de lignes + contrôleur **factice** occupé 25 % du temps : 3 images d'écran décodées pixel par pixel (147 456 pixels chacune), 36 864 lectures aux bonnes adresses, bascule `FB_SHOW` au milieu d'une image : visible seulement à la suivante | OK |
| `tb_core_fb4_ref` (fichier `tb_fb4_sys.v`) | **IM-1 complet + modèle de la puce SDRAM** : le vrai CPU écrit 2 images dans la SDRAM par les fenêtres, les relit, martèle la SDRAM pendant 3 images d'écran (écriture puis relecture, valeurs qui changent à chaque tour), bascule `FB_SHOW` ; chaque image d'écran est **exactement** l'image 0 ou l'image 1 (jamais mélangée), 2 × image 0 puis 4 × image 1 ; **aucune violation de délai de la puce** ; aucune erreur vue par le CPU | OK |
| mutations | 3 fautes introduites exprès (ligne décalée d'une, mauvaise parité du tampon, `FB_SHOW` pris à la volée) : les 3 sont détectées par `tb_gfx_fb4_ref` | OK |
| `test_av_prog.py` | le même programme dans l'émulateur : images, `FB_SHOW` (0 puis 3), martelage sans erreur | OK |
| `test_sdram_emu.py` | adresses des images, `FB_SHOW` pris en compte au début de l'image suivante | OK |
| `test_play_emu.py` | vidéo de synthèse 4 bits : chaque image = décodeur de référence, 0 en retard, son complet, pas de déchirure | OK |
| `tb_sdram_ok`, `tb_gfx_ref`, `tb_gfx_attr_ref` … (non-régression) | | OK |

**Coût pour le CPU, mesuré dans `tb_core_fb4_ref`** (image 4 bits affichée, le CPU martèle la SDRAM) : attente de **6 à 11 cycles en lecture (moyenne 6,6)** et **5 à 10 en écriture (moyenne 5,4)**, contre 6–8 et 5–6 sans image 4 bits. Le CPU perd donc **en moyenne moins d'un cycle** par accès à la SDRAM, et **au plus 4 cycles** dans le pire cas (il tombe pendant un accès vidéo déjà entamé). Les accès à la RAM, à la VRAM et aux E/S ne sont pas touchés.

## 8. Pour l'essayer sur la carte

1. Gowin : remplacer `src/im1_ref.v` par la version du dépôt, resynthétiser. Vérifier le nombre de blocs BSRAM (**≈ 41 sur 46** ; si Gowin refuse encore, revenir à `archive/im1_ref_avant_C_M5.v` = option A + SDRAM).
2. **Relancer `fs_diag15.asm` après la synthèse** (attendu `n=0000`, comme à chaque synthèse).
3. Carte SD : nouvelle version de `PLAY.IMX` (`python3 outils/mkimx.py exemples/play.asm exemples/PLAY.IMX`) et `TETO4.IMV`.
4. IM-1 : `run play.imx teto4.imv`.
5. En cas de doute sur la marge de temps avec le vrai film : `python3 outils/test_play_emu.py ~/…/TETO4.IMV` (≈ 5 min) donne le dessin le plus long et la marge sur le balayage.

## 9. Historique

* **Version 1 (4 décembre 2026)** : image dans la VRAM (page 0) + 6 blocs BSRAM (`im1r_fbx`, fenêtre `0xE000`, `FB_PAGE`). Validée en simulation, **refusée par Gowin** le 5 décembre : `ERROR (IF0008) : The number(32768) of LUT4 used to infer "font" exceeds the resource limit(20736)` — 46 blocs sur 46, la police de caractères ne trouve plus de bloc et se rabat sur des LUT. On garde alors l'option A (couleur par case, 40 blocs).
* **Version 2 (7 décembre 2026)** : la SDRAM (validée sur la carte le 6 décembre) devient la mémoire d'image ; la BSRAM ne garde qu'un tampon de 2 lignes. Plus de page 0 dans la VRAM : la VRAM n'est plus utilisée du tout par l'image 4 bits.

## 10. Comparaison avec la couleur par case (rapport 11)

| | A : couleur par case | C : 4 bits par pixel (SDRAM) |
|---|---|---|
| Résolution | 256 × 192 | 256 × 144 |
| Couleurs | 2 par case de 8 × 8 | 16 par pixel |
| Mémoire | 1 bloc BSRAM en plus | 1 bloc BSRAM + 9 216 mots de SDRAM (×2 avec la double image) |
| Charge SDRAM | aucune | ≈ 20 % du temps |
| Texte fin | net | un peu plus grossier |
| Scène qui bouge beaucoup | propre | mise à jour répartie sur plusieurs images (budget) |
| Détails multicolores | perdus dans une case | conservés |
