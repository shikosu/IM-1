# IM-1 — Rapport 14 : lire un GIF animé (`run gif.imx femme.ima`)

> Statut : **v1.0 (09/12/2026)**. Convertisseur et lecteur écrits et **vérifiés dans l'émulateur** (images, durées, double tampon, erreurs). **Pas encore essayé sur la carte.** La commande `gif` du moniteur est faite et testée dans l'émulateur (§5) ; il reste la synthèse Gowin.

> **26/12/2026 : GIF en 65 536 couleurs, jusqu'à 1280 × 720, sur la carte graphique : voir le §7.** Les §0 à §6 décrivent le format 16 couleurs, toujours lisible (`--definition 16`).

---

## 0. Ce que tu as demandé et ce qu'on a choisi

| Question | Réponse |
|---|---|
| But | lancer un GIF animé (`FemmeSoule_Standby_C07.gif`) depuis l'IM-1 |
| Forme de la commande | d'abord un programme `.IMX` (`run gif.imx femme.ima`, **aucune resynthèse**), puis une vraie commande `gif` du moniteur |
| Stockage | toutes les images chargées **une fois** dans la SDRAM, puis lues en boucle depuis la SDRAM (pas de carte SD pendant la lecture) |
| Rendu | 256 × 144, **16 couleurs par pixel**, palette programmable (mode du rapport 12) |
| Cadrage | zoom sur le personnage (fenêtre 16:9 fixe), fond blanc |

Choix par défaut que je n'ai pas eu à te demander : lecture **en boucle jusqu'à une touche**, durée de chaque image respectée (arrondie au balayage de 60 Hz), **pas de son** (un GIF n'en a pas).

---

## 1. Les deux fichiers à copier sur la carte FAT32

| Fichier | Taille | Rôle |
|---|---|---|
| `exemples/GIF.IMX` | 2 262 octets | le lecteur (1 130 mots, chargé en `0x1000`) |
| `FEMME.IMA` | 442 880 octets | les 24 images du GIF, converties |

Au moniteur :

```
> run gif.imx femme.ima
```

Une touche arrête. À la fin le programme remet l'écran texte et affiche un bilan :
`FEMME.IMA : 24 images, n tour(s), r en retard (arrete)`.
`r` doit valoir 0. Le GIF fait **1 000 ms** : 24 images, durées 2 ou 3 balayages à 60 Hz (motif 2-3-3-2-3-2…), total **60 balayages** exactement.

---

## 2. Convertir un autre GIF : `outils/mkgif.py`

```bash
python3 outils/mkgif.py ~/Downloads/FemmeSoule_Standby_C07.gif FEMME.IMA \
        --apercu planche.png --verifier
```

| Option | Effet |
|---|---|
| `--cadrage zoom` (défaut) / `entier` | zoom sur la zone qui bouge, ou image entière centrée |
| `--marge 0.03` | marge autour du dessin en cadrage zoom |
| `--reduction boite/lanczos/bilineaire` | filtre de réduction vers 256 × 144 |
| `--fond R,V,B` | couleur de fond (sinon : couleur des bords du GIF) |
| `--apercu f.png` | planche des images **telles qu'elles seront affichées** (après réduction à 16 couleurs) |
| `--verifier` | relit le `.IMA` et compare image par image |

Étapes du convertisseur :

1. **Lecture** du GIF (toutes les images, recomposées avec le fond et la transparence).
2. **Boîte de mouvement** : on cherche la zone qui change entre les images, on en déduit une fenêtre 16:9 **fixe** pour toutes les images (sinon l'image « tremblerait »).
3. **Réduction** vers 256 × 144.
4. **Palette de 16 couleurs** : k-moyennes pondérées, avec **une entrée réservée au fond** (blanc), couleurs arrondies à 4 bits par composante (c'est ce que sait afficher le matériel).
5. **Durées** : le GIF donne des millisecondes ; on les convertit en balayages de 60 Hz par **arrondi cumulé** (l'erreur ne s'accumule pas : la boucle totale reste juste).
6. **Écriture** du `.IMA`.

### Format `.IMA`

Mots de 16 bits, octet haut d'abord. Un en-tête de **256 mots** (512 octets) puis N images de **9 216 mots** (256 × 144 × 4 bits ÷ 16).

| Mot | Contenu |
|---|---|
| 0–1 | `0x494D 0x4131` (« IMA1 ») |
| 2 | version = 1 |
| 3, 4 | largeur 256, hauteur 144 |
| 5 | N, nombre d'images (1 à 224) |
| 6 | drapeaux = 1 (16 couleurs) |
| 7 | `VID_COLORS` (bordure) |
| 8 | durée totale en balayages |
| 16–31 | palette (12 bits `0x0RGB`) |
| 32… | durée de chaque image en balayages (1 à 255) |

Taille du fichier = 512 + N × 18 432 octets (ici 512 + 24 × 18 432 = 442 880).

---

## 3. Comment le lecteur marche (`exemples/gif.asm`)

```
 carte SD ──(CMD18, SD_WORD)──► SDRAM banques 32…  (24 images × 9 216 mots)
                                      │  une seule fois, ≈ 0,8 s
                                      ▼
   boucle :  image k ──copie 7,6 ms──► image CACHÉE (banques 506-507 ou 504-505)
                                      │ attendre l'instant prévu (VID_FRAME)
                                      ▼
                          FB_SHOW = cachée  (le matériel bascule au prochain balayage)
```

| Bloc | Rôle |
|---|---|
| Lecture de la ligne de commande | saute `gif.imx`, prend le nom du fichier (`.equ SKIP, 2`) |
| API `0x15` (ops 0, 1, 2) + `build` | retrouve le fichier sur la FAT32 et construit sa liste de clusters |
| En-tête | lit les 256 mots, vérifie : marque `IMA1`, 256 × 144, N, durées 1–255, taille du fichier ≥ 512 + N × 18 432 |
| `ldseg` | charge chaque image dans la SDRAM par la fenêtre `0xA000` (8 192 mots + 1 024 mots par image) |
| `show` | image 0 dans l'image affichée, bordure, palette, `VID_MODE` = 13 |
| `cpf` | copie une image du stockage vers l'image cachée (LW/SW déroulés 16 fois, banque 0 = destination, banque 1 = source) |
| `loop` | attend l'instant prévu, écrit `FB_SHOW`, attend la confirmation (bit 1), avance l'instant de la durée de l'image **qui vient d'être montrée** |
| `done` | rétablit l'écran texte, banques, bordure ; affiche le bilan |

Le code de lecture de la carte (`getw`, `build`, `fatnext`, `sdcmd`…) est une **copie fidèle** de celui de `play.asm` (dans `outils/sdstream.asm`). `play.asm` n'a pas été modifié.

**Pourquoi pas l'opération 7 de l'API** : elle donne environ 61 Ko/s sur une vraie carte, soit 7 s de chargement ; avec `SD_WORD` : 0,8 s.

**Codes d'erreur** (affichés si le chargement échoue) : `0x1002` fichier absent, `0x2006` en-tête invalide, `0x2008` fichier trop court.

---

## 4. Tests (`outils/test_gif_emu.py`)

```bash
python3 outils/test_gif_emu.py
```

Résultat : **ECHECS : 0**.

| Vérifié | Détail |
|---|---|
| SDRAM | chaque mot de chaque image = le `.IMA` |
| Écran | mode 13, palette, bordure |
| Images montrées | chacune = l'image attendue, dans l'ordre, y compris le retour au début |
| Chronologie | `FB_SHOW` écrit au balayage prévu ; boucle = **60 balayages** |
| Double tampon | alternance des deux images ; **jamais d'écriture dans l'image affichée** |
| Marge de temps | copie 7,6 ms (le budget en laisse 33 ou 50 ms) ; chargement 0,76 s |
| Fin | bilan, écran texte rétabli, banques remises à 0/1, carte SD libérée |
| Erreurs | sans argument, fichier absent, mauvaise marque, fichier court ; carte à 1 secteur par cluster ; GIF de synthèse de 1, 2 et 3 images |

**Tests par mutation** : 5 fautes volontairement introduites dans le programme (`build/mut_*.asm`) ; le test en a détecté 5 sur 5.

Ce que l'émulateur **ne prouve pas** : le comportement de la carte SD réelle, la copie d'écran HDMI. À toi de dire ce que tu vois.

---

## 5. La commande `gif` du moniteur (09/12/2026)

`gif femme.ima` fait exactement `run gif.imx femme.ima` : **`GIF.IMX` et `FEMME.IMA` doivent être sur la carte**.

| Fichier | Changement |
|---|---|
| `outils/fs_fragment.asm` | `.equ EXT_GIF, 0x9003` et le mot-commande `"GIF"` dans `wc_tab` (+5 mots dans le moniteur ; il reste 1 mot libre avant `0x0E9A`) |
| `outils/monitor_ext.asm` | entrée `JAL x_gif` à `0x9003` (la table est la même pour `BK`, `MT`) |
| `outils/mk_monitor_ext.py` | ajoute `x_gif` : `R4` = `" gif.imx"`, saut dans `cmd_run` du moniteur (≈ 15 mots) |
| `exemples/gif.asm` | le nom du fichier est le mot n° 1 de la ligne (`gif nom`) ou n° 2 (`run gif.imx nom`) : détecté sur la 1re lettre de la ligne (`r`/`R`) |

La ROM d'extension passe de 1 289 à 1 304 mots. Il faut **rester sous 2 048 mots** : au-delà, Gowin double chaque bloc de la ROM (une copie par port de lecture) et la ROM passe de 4 à 8 BSRAM.

### Pourquoi le lecteur n'est pas dans la ROM

Premier essai : le lecteur entier dans la ROM (`outils/gif_ext.py`, préfixe `GX_` sur tous les noms), 2 414 mots. Résultat dans Gowin :

* 1re synthèse : `ERROR (IF0008)` : la police (4 096 × 8) est mise en LUT (32 768 LUT4 > 20 736) ;
* avec la police forcée en BSRAM : synthèse passée, mais `u_ext` = **8 BSRAM** (au lieu de 4), et la mémoire d'attributs (6 176 registres), le tampon de ligne vidéo et l'audio sont rejetés en registres et en LUT : `ERROR (PR0003) : 1023 REG(s) unPlaced`, CLS 92 %.

Le total de BSRAM est limité à 46 et il était déjà de 45 : **la taille de la ROM d'extension compte**, tout dépassement de 2 048 mots coûte 4 blocs. Pour mettre quand même le lecteur dans la ROM il faudrait y renoncer à `MT` (428 mots) : `IM1_GIF_ROM=1 python3 outils/mk_monitor_ext.py` fabrique cette version (2 414 mots, **ne tient pas** telle quelle) et `GIF_ROM=1 python3 outils/test_gif_emu.py` la teste dans l'émulateur.

Tests : `python3 outils/test_gif_emu.py` (`run gif.imx …`) et `GIF_CMD=1 python3 outils/test_gif_emu.py` (`gif …`, avec le vrai moniteur et la vraie ROM) : **ECHECS : 0** tous les deux ; `test_stream_emu.py` (BK, MT, API en flux) et `test_readline_emu.py` : 0 échec. La commande n'apparaît pas dans l'aide du moniteur (plus de place dans les messages compactés).

**Le Verilog ne change pas** (c'est exactement celui du 7 décembre) ; il faut resynthétiser parce que les `.hex` sont dans le flux binaire. Rapport attendu : BSRAM 45/46 comme avant.

## 6. Fichiers

| Fichier | Rôle |
|---|---|
| `outils/mkgif.py` | GIF → `.IMA` |
| `outils/sdstream.asm` | lecture de la carte en flux (copie de `play.asm`) |
| `exemples/gif.asm`, `exemples/GIF.IMX` | le lecteur et son binaire |
| `FEMME.IMA` | le GIF converti (442 880 octets) |
| `outils/test_gif_emu.py` | tests de l'émulateur (`GIF_ROM=1` : la commande `gif` de la ROM) |
| `outils/gif_ext.py` | fabrique la version « lecteur dans la ROM » (abandonnée : trop grande, §5) |
| `Claude outputs/gif_FemmeSoule_planche.png`, `gif_FEMME_ima_apercu.png` | aperçus de la conversion |

---

## 7. 65 536 couleurs, jusqu'à 1280 × 720 (26/12/2026)

> Vérifié dans l'émulateur, puis **essayé sur la vraie IM-1 le 26/12/2026 : `FEMME.IMA` en 1280 × 720 marche** (640 × 360 et 320 × 180 : émulateur seulement). Aucune resynthèse : seul `GIF.IMX` change.

| Définition | Affichage | Images affichables | Place pour les blocs |
|---|---|---|---|
| 1280 × 720 | × 1 | 2 | 35 680 (2,5 images entières) |
| 640 × 360 | × 2 | 2 | 57 760 (16 images) |
| 320 × 180 | × 4 (textures, comme `film.asm`) | 3 | 51 200 (56 images) |

**Le problème.** La SDRAM de la carte graphique fait 4 M mots, et une image 1280 × 720 en prend 921 600. Garder toutes les images est impossible.

**La solution.** L'image est coupée en blocs de 8 × 8 pixels. Chaque bloc différent est gardé une seule fois (la réserve), et chaque image devient une liste de commandes `BLIT` et `FILL_RECT` (rapport 16 §10.2) qui ne refait que les blocs changés. Le CPU recopie ces listes vers la carte graphique, il ne touche à aucun pixel.

**Double tampon.** L'image cachée a 2 images de retard : le lecteur joue la liste k − 1, puis la liste k.

**Choix automatique.** 1280 × 720 est essayé si la fenêtre découpée fait plus de 960 pixels de large, puis 640 × 360, puis 320 × 180. Pour chacune, un bloc presque identique au précédent peut être laissé tel quel (seuil), au plus juste. Une définition est refusée si les blocs ne tiennent pas, ou si le dessin est trop long pour la durée des images. Les images d'un seul balayage (GIF à 50 images/s) sont regroupées par deux.

**Mesures dans l'émulateur** (40 cycles par rafale SDRAM) :

| Animation | Résultat | Fichier | Chargement | Travail par image |
|---|---|---|---|---|
| `FemmeSoule_Standby_C07.gif` | 1280 × 720, aucune perte | 3,1 Mo | 5,4 s | 13,8 ms au plus |
| Extrait de film, 75 images | 640 × 360, seuil 3 | 6,9 Mo | 11,9 s | 17,1 ms au plus |

**Sous Irchystem** (son rapport 09 §10). Les mots `0x1001`-`0x1002` de `GIF.IMX` valent `0x4952`, 1 : le noyau reconnaît ainsi un lecteur qui sait le respecter, et écrit avant de le lancer, en `0x1003`, la 1re banque de SDRAM permise et, en `0x1004`, la 1re page de la carte graphique au-dessus de ses fenêtres. Avec le moniteur ces mots restent à 32 et 0, et rien ne change. Quand `0x1004` ≠ 0 :

- la réserve va à sa place habituelle, ou tout en haut de la mémoire si elle y recouvre moins de pages d'Irchystem (`0x1C2` à `0x1004` − 1) ;
- les pages recouvertes quand même, par la réserve ou par l'image 1 du mode 1280 × 720 (`0x1C2` à `0x1D0`), sont copiées dans les banques du CPU qui suivent les listes, puis remises à la fin (touche ou erreur) ;
- pas assez de banques jusqu'à 503 pour les listes et cette copie : erreur `0x200A`, avant d'écrire dans la carte graphique.

Codes d'erreur : `0x2005` chaîne de clusters coupée avant la fin du fichier (vérifié avant de toucher à la carte graphique), `0x2006` en-tête invalide (un ancien `GIF.IMX` donne aussi ce code avec un nouveau `.IMA`), `0x2008` fichier trop court, `0x2009` pas de carte graphique, `0x200A` pas assez de banques.

Fichiers : `outils/mkanim.py` (format et calcul), `outils/anim.asm` (lecteur, inclus par `gif.asm`), `outils/test_anim_emu.py`.
