# Rapport 13 : les tests à faire sur la vraie carte

> Statut : **v1.0 (05/12/2026)**. Trois programmes de test écrits et **vérifiés dans l'émulateur** ; ce qu'ils donnent sur la carte reste à relever (tableau du §6).

## 1. Ce qui est déjà essayé, et ce qui reste

| Fonction | État au 05/12/2026 | Test |
|---|---|---|
| Écran HDMI, microSD, mode graphique, son, film noir et blanc | **essayé sur la carte** | — |
| Multiplication et division (ISA v1.1) | simulation seulement | `MULDIV.IMX` (§2) |
| Couleur par case de 8 × 8 | simulation seulement | `COULEURS.IMX` (§3) |
| Film en couleur | simulation seulement | `PLAY.IMX` + un `.IMV` en couleur (§5) |
| Clavier USB réel | pas documenté sur la carte | `CLAVIER.IMX` (§4) |

Avant de commencer : le projet Gowin doit utiliser **`im1_ref_avant_C.v`** (option A, couleur par case), pas la version « 4 bits par point » refusée par la synthèse (rapport 12 §9).

## 2. `MULDIV.IMX` : multiplication et division

**Ce que fait le programme.** Il exécute **1 288 vraies instructions** `MUL`, `MULHU`, `MULH`, `DIVU`, `REMU`, `DIV`, `REM` (184 par opération) sur des valeurs difficiles (0, 1, 2, 3, 7, 7FFF, 8000, 8001, FFFF, FFFE, 0100, 5555, dont la division par zéro) et sur des valeurs au hasard. Chaque résultat est comparé à un résultat attendu calculé en Python, indépendamment du Verilog et de l'émulateur.

**Lancer** (carte FAT32) : copie `exemples/MULDIV.IMX` sur la microSD, puis au moniteur :

```
> run muldiv.imx
```

**Résultat attendu** (durée : moins d'une seconde) :

```
Test MUL/DIV (ISA v1.1) : 1288 calculs
MUL   : 0000 erreur(s) en tout
MULHU : 0000 erreur(s) en tout
MULH  : 0000 erreur(s) en tout
DIVU  : 0000 erreur(s) en tout
REMU  : 0000 erreur(s) en tout
DIV   : 0000 erreur(s) en tout
REM   : 0000 erreur(s) en tout
RESULTAT : OK, tout est juste
```

**S'il y a une erreur.** Le programme affiche les 10 premières, par exemple `ERREUR DIV   : a=8000 b=0000 obtenu=FFFE attendu=FFFF` (opération, a, b, résultat obtenu, résultat attendu), puis `RESULTAT : ECHEC`. Note les lignes `ERREUR` : elles disent quelle opération et quelles valeurs échouent. Ce test sait détecter une panne : `test_board_programs_emu.py` casse volontairement la division dans l'émulateur et vérifie que le programme répond `ECHEC` en nommant `DIV`.

Régénérer le programme : `python3 outils/gen_muldiv_test.py` puis `python3 outils/mkimx.py exemples/muldiv.asm exemples/MULDIV.IMX`.

## 3. `COULEURS.IMX` : la couleur par case

`run couleurs.imx` : trois écrans, une touche passe au suivant, et après le 3e on revient au moniteur.

| Écran | Ce qui doit s'afficher | Ce qui serait faux |
|---|---|---|
| 1 | Une grille de 16 × 16 cases au centre. **Colonne = couleur de l'encre** (0 à gauche, F à droite), **ligne = couleur du fond** (0 en haut, F en bas). Chaque case est coupée en deux : moitié gauche encre, moitié droite fond. Sur la diagonale la case est unie. | une couleur qui bave sur la case voisine, deux cases qui partagent la même paire, des colonnes ou des lignes inversées |
| 2 | 16 barres verticales unies, de la couleur 0 (noir, à gauche) à F (à droite), 16 points de large chacune | deux barres de même couleur, une barre décalée |
| 3 | Un cadre d'un point (2 points d'écran) sur les 4 bords de l'image, blanc sur noir, rien au milieu | un côté coupé ou plus épais, un trait au milieu |

Note aussi si la **palette** te semble juste (le rouge est-il rouge, etc.) : le programme compare des indices de couleur, pas leur aspect à l'écran.

## 4. `CLAVIER.IMX` : le clavier USB réel

`run clavier.imx`. La première ligne dit si le clavier est **énuméré** (reconnu par le matériel). Ensuite chaque touche affiche un événement `MMCC` (MM = modificateurs, CC = code HID). Echap termine.

| Tu tapes | Tu dois voir |
|---|---|
| la touche marquée **Q** d'un clavier AZERTY (c'est la position de `A` sur un clavier QWERTY) | `0004` ; la touche marquée **A** donne `0014` |
| Maj + une lettre | MM non nul (Maj gauche : bit 1, donc `02`) |
| chiffre de la rangée du haut | `1E` pour `1` … `27` pour `0` |
| Entrée / Retour arrière / Flèche droite / Flèche gauche | `28` / `2A` / `4F` / `50` |
| Echap | `29` : fin du test |

Si « enumere : NON » s'affiche, aucune touche ne sera lue : c'est un problème d'énumération USB (rapport 05), pas de ce programme. Si les lettres sont décalées par rapport au clavier AZERTY, c'est normal : le matériel donne des codes de position, la table du moniteur les traduit.

## 5. Le film en couleur

```bash
python3 outils/mkimv.py "~/Downloads/video.mp4" TETOC.IMV --couleur-case --verifier
```

Copie `TETOC.IMV` sur la carte (le `PLAY.IMX` du dépôt convient), puis `run play.imx tetoc.imv`. À regarder : couleurs stables par case (le « clash » aux bords des cases est normal), pas de déchirure d'image, son continu. À la fin, le bilan s'affiche : relève les nombres **en retard** et **coupure(s) du son** (l'émulateur annonce 0 et 0).

## 6. Fiche de résultats

| Test | OK ? | Ce que tu as vu (surtout en cas d'écart) |
|---|---|---|
| MULDIV : verdict | | |
| COULEURS écran 1 (grille) | | |
| COULEURS écran 2 (barres) | | |
| COULEURS écran 3 (cadre) | | |
| CLAVIER : énuméré ? | | |
| CLAVIER : codes des touches | | |
| Film couleur : images en retard | | |
| Film couleur : coupures du son | | |
| `CUBE_MV.IMX` (utilise MUL/DIV) | | |

Envoie-moi ce tableau rempli, avec les lignes `ERREUR` s'il y en a : je corrigerai le Verilog ou le programme.

## 7. Vérification dans l'émulateur

`python3 outils/test_board_programs_emu.py` (dernière ligne : `ECHECS : 0`, aussi lancé par `./run_tests.sh`). Il vérifie : le verdict `OK` de `muldiv`, le verdict `ECHEC` quand la division est volontairement cassée, les trois écrans de `couleurs` pixel par pixel (indices de couleur) et les événements de `clavier`.
