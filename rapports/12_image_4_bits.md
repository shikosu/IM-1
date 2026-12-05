# Rapport 12 — 16 couleurs par pixel : image 256 × 144, 4 bits par pixel

> Option C : chaque pixel a sa propre couleur parmi les 16. Image **256 × 144** (le 16:9 de la vidéo), pixels doublés à l'écran (512 × 288), bandes noires en haut et en bas.
> Coût matériel : **6 blocs BSRAM** de plus (estimation : 46 sur 46). Résultat sur TETO : 5 221 images, 0 en retard, 0 coupure du son (émulateur).

## 1. La mémoire

256 × 144 × 4 bits = 147 456 bits = **9 216 mots**, soit 3 « pages » de 3 072 mots (48 lignes chacune). Un mot = 4 pixels (pixel de gauche = bits 15:12), 64 mots par ligne.

```
 page 0   mots    0 … 3071   = la VRAM habituelle        0x8000-0x8BFF   (déjà là, 3 blocs)
 page 1   mots 3072 … 6143   ┐ im1r_fbx : 6 144 mots   ┐ fenêtre 0xE000-0xEBFF, FB_PAGE = 0
 page 2   mots 6144 … 9215   ┘ (6 blocs en plus)        ┘ fenêtre 0xE000-0xEBFF, FB_PAGE = 1
```

BSRAM : 39 (rapport 09) + 1 (attributs, rapport 11) + 6 = **46 / 46**. C'est la limite de la puce : si le placement-routage de Gowin échoue faute de blocs, il faut retirer les attributs (rapport 11) ou revenir à la version précédente du circuit (`im1_ref_avant_C.v`).

## 2. Registres

| Adresse | Nom | Rôle |
|---|---|---|
| `0xF012` | `VID_MODE` | bit 0 graphique, bit 1 couleur par case (rapport 11), **bit 2 image 4 bits** (valeur 5 = graphique + 4 bits) |
| `0xF015` | `FB_PAGE` | bit 0 : la fenêtre `0xE000` montre la page 1 (0) ou la page 2 (1) |
| `0xE000`–`0xEBFF` | fenêtre | 3 072 mots lisibles et inscriptibles |
| `0xF013` | `VID_COLORS` | seulement la bordure (fond) |

## 3. Chaîne d'affichage (`im1r_video`)

* ligne = (y − 96) / 2 (0 … 143) ; mot = ligne × 64 + (x − 64) / 8 ; pixel dans le mot = (x / 2) mod 4.
* Le mot vient de la VRAM (page 0) ou de `im1r_fbx` (pages 1 et 2) : un bit mémorisé à l'étage t+1 choisit. **Aucun étage de plus.**

## 4. Format `.IMV`

* En-tête : hauteur = 144, mot 9 bit 2 = 1.
* Chaque image : `[n][son…]` puis **trois suites de jetons** (une par page, chacune terminée par 0x0000), mêmes jetons que le format 1 bit.
* Le lecteur dessine les pages 0, 1, 2 dans cet ordre (de haut en bas), donc devant le balayage.

## 5. Encodeur : `mkimv.py --couleur-pixel`

1. ffmpeg réduit à 256 × 144 (bandes noires si la source n'est pas en 16:9) en RVB.
2. Chaque pixel prend la couleur de la palette CGA la plus proche. `--tramage-pixel N` ajoute un tramage de Bayer d'amplitude N (0 par défaut : sur ta vidéo, le tramage rend le texte illisible).
3. `--stabilite-pixel` (défaut 0,3) : un pixel garde sa couleur tant qu'elle n'est pas nettement moins bonne : le bruit de la vidéo ne fait pas scintiller.
4. **`--budget`** (défaut 2800 mots par image) : un mot de 4 pixels coûte environ 70 cycles à lire sur la carte, et le dessin doit rester devant le balayage. Si l'image change plus que le budget, on écrit d'abord les mots qui gagnent le plus en précision ; le reste vient aux images suivantes. À 3 500, une image de TETO dessinait jusqu'à 1,4 ms **après** le balayage : risque de déchirure.

```bash
python3 outils/mkimv.py "~/Downloads/video.mp4" TETO4.IMV --couleur-pixel --verifier
```

## 6. Tests

| Test | Résultat |
|---|---|
| `tb_gfx_fb4_ref` : image 4 bits, 147 456 pixels décodés (pages 0, 1, 2 aléatoires) | OK |
| `tb_core_fb4_ref` : le **vrai CPU** écrit les 3 pages (VRAM, fenêtre 0xE000, `FB_PAGE`), relit, écran vérifié | OK |
| `tb_gfx_ref`, `tb_gfx_attr_ref`, `tb_core_attr_ref`, `tb_video_ref`, `tb_top_ref` (non-régression) | OK |
| `test_play_emu.py` : vidéo de synthèse 4 bits, images et couleurs affichées = décodeur de référence | OK |
| TETO 4 bits, **5 221 images** (budget 2 800) : 0 en retard, 0 coupure, son complet, dessin le plus long 11,67 ms, **marge 1,07 ms** | OK |

TETO 4 bits : 10,4 Mo (59,7 Ko/s), 1 462 octets par image en moyenne, pire image 5 600 octets.

## 7. Comparaison avec la couleur par case (rapport 11)

| | A : couleur par case | C : 4 bits par pixel |
|---|---|---|
| Résolution | 256 × 192 | 256 × 144 |
| Couleurs | 2 par case de 8 × 8 | 16 par pixel |
| Mémoire en plus | 1 bloc | 6 blocs (puce pleine) |
| Texte fin | net | un peu plus grossier |
| Scène qui bouge beaucoup | propre | mise à jour répartie sur plusieurs images (budget) |
| Détails multicolores | perdus dans une case | conservés |

Sur TETO (fond gris uni, texte, personnage rouge), A donne le rendu le plus propre ; C est plus fidèle sur les petits détails colorés mais plus « sale » quand l'image change beaucoup.

## 8. Pour l'essayer

1. Gowin : `src/im1_ref.v` mis à jour, resynthétiser et vérifier le nombre de blocs BSRAM (≤ 46).
2. SD : `PLAY.IMX` (nouvelle version) et `TETO4.IMV`.
3. IM-1 : `run play.imx teto4.imv`.

## 9. Résultat sur la carte (5 décembre 2026)

La synthèse Gowin refuse l'option C : `ERROR (IF0008) : The number(32768) of LUT4 used to infer "font" exceeds the resource limit(20736)`. L'option C demande 46 blocs mémoire sur 46 ; la police de caractères ne trouve plus de bloc et se rabat sur des LUT. Décision : on garde l'option A (couleur par case, 40 blocs sur 46). Cette version-ci reste dans le dépôt, validée en simulation seulement. Le projet Gowin utilise `im1_ref_avant_C.v` (option A).
