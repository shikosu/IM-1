# Fiche M — Mémoire SDRAM, moteur, 2D et vidéo

Pages : « p.imprimée / PDF ». MEMSYS = Jacob et al., *Memory Systems*. « [SIM] » = mesuré ici avec Icarus sur le RTL réel
(`sdram_gfx.v` + `moteur_gfx.v`, SDRAM sans données, balayage imité par un client 0 ; banc jetable /tmp/sim_m/tb.v).
Coûts en cases Gowin, calés sur GOWIN_PAR_MODULE.md (u_sdram ≈ 526, u_moteur ≈ 2 963 à l'étape 8). Libre : ≈ 440.

## 0. Ordre conseillé
| Rang | Idée | Gain principal | Cases [ESTIMATION] | BSRAM |
|---|---|---|---|---|
| 1 | M-4 LINE horizontale → FILL | ×10 sur ces lignes [SIM] | +40-60 | 0 |
| 2 | M-1 demande anticipée | triangles 98 px −20 %, petits BLIT −30/38 % | +100-180 | 0 |
| 3 | M-5 image 8 bits à palette | débit image CPU ×2 | +50-100 | +1 |
| 4 | M-8 défilement | existe déjà (0 case) | 0 (+20-60) | 0 |
| 5 | M-2 contrôleur 4 banques (+ M-3, gratuit) | triangles 98 px −41 % au total | +200-350 | 0 |
| 6 | M-7 texte 1 bit → couleur | texte ×7, mots CPU ÷14 | +150-250 | +2 |
| 7 | M-6 BLIT agrandi | 320×180 → 640×360 en ≈ 2,3 ms | +150-250 | +1 |

Tout ensemble = 690 à 1 250 cases : **ça ne rentre pas**. Rangs 1 à 4 : 190 à 340 cases. M-2 seulement si une autre fiche libère de la logique.

## 1. Contrôleur : calculs et chronogrammes (question 1)
Aujourd'hui (`sdram_gfx.v:279-317`) : ACT 0, READ/WRITE 2, BST n+2, PRE n+3, ACT suivant n+5. La formule n+5 est confirmée.
Colonne = cycle où la commande est émise. Mot k lu : visible sur DQ au cycle r+2+k. Mot k écrit : au cycle w+k. n = 4.
A/R = ACT/READ, W = WRITE, T = BURST TERMINATE, P = PRECHARGE ; a, b = banques ; z = Z, c = couleur.

```
A. Aujourd'hui, 2 lectures : 18 cycles = 2n+10
cyc   0  1  2  3  4  5  6  7  8  9 10 11 12 13 14 15 16 17 18
CMD  Aa  . Ra  .  .  .  T Pa  . Ab  . Rb  .  .  .  T Pb  .  A
DQ    -  -  -  - a0 a1 a2 a3  -  -  -  -  - b0 b1 b2 b3  -  -

B. Entrelacement (banque b ouverte pendant la rafale a), pages refermées : 13 = 2n+5
cyc   0  1  2  3  4  5  6  7  8  9 10 11 12 13
CMD  Aa  . Ra  . Ab  . Rb Pa  .  .  T Pb  .  .
DQ    -  -  -  - a0 a1 a2 a3 b0 b1 b2 b3  -  -

C. Deux lectures enchaînées, pages déjà ouvertes : 8 = 2n (le 2e READ remplace le BST du 1er)
cyc   0  1  2  3  4  5  6  7  8  9
CMD  Ra  .  .  . Rb  .  .  .  T  .
DQ    -  - a0 a1 a2 a3 b0 b1 b2 b3

D. Lecture → écriture, pages ouvertes : le WRITE attend r+n+3 (un cycle de bus libre, cycle 6)
cyc   0  1  2  3  4  5  6  7  8  9 10 11
CMD  Ra  .  .  .  T  .  . Wb  .  .  .  T
DQ    -  - a0 a1 a2 a3  - b0 b1 b2 b3  -

E. Écriture → lecture, pages ouvertes : aucun cycle perdu côté commandes (2 cycles de DQ vides = CL)
cyc   0  1  2  3  4  5  6  7  8  9 10 11
CMD  Wa  .  .  .  Rb .  .  .  T  .  .  .
DQ   a0 a1 a2 a3  -  - b0 b1 b2 b3  -  -
```
Retournement lecture → écriture : la puce a CL − 1 = 1 cycle d'avance sur nous (elle prend nos commandes au milieu du cycle).
Avec w = r+n+2, elle lâche le bus vers r+n+1,95 et le FPGA le prend à r+n+2,0 : marge ≈ 0,7 ns. Prendre **w = r+n+3**.

| 2 rafales de n mots | aujourd'hui | B (entrelacé, pages refermées) | page ouverte et trouvée |
|---|---|---|---|
| R puis R | 2n+10 | 2n+5 | 2n (C) |
| R puis W | 2n+10 | 2n+8 | 2n+3 (D) |
| W puis R | 2n+10 | 2n+5 | 2n (E) |

Page ouverte mais mauvaise ligne (même banque) : PRE, ACT, commande → lecture n+4, écriture n+5 : gain ≈ 0.

## 2. Idées

### M-1 : demande anticipée côté moteur (questions 3 et 1) — sans toucher au contrôleur
- Source : MEMSYS p.513 / 548, §13.4.2 (files de requêtes) ; Falsafi & Wenisch, *Data Prefetching*, p.16-17 / 32-33 (flux préchargés).
- Le livre : les accès sont rangés en file pour que les commandes s'enchaînent ; un flux régulier se demande à l'avance.
- Déduction : ici une file d'**une** entrée suffit ; l'arbitre prend `c_req` dès son retour au repos.
- Où passent les cycles, `tri_gfx.v` (F_REQ à F_END, par travée de n mots, sans coupure de page) :

| État (ligne) | écriture | lecture |
|---|---|---|
| F_INIT (722), F_PRE (726), F_REQ (727) | 3 | 3 |
| F_ACK (730) : arbitre voit `req`, puis `ack` | 2 | 2 |
| F_XF (731) jusqu'à `xc == 0` (lecture : latence CL + capture en plus) | n | n+6 |
| F_NEXT (732), F_END (736) | 2 | 2 |
| **total** | **n+7** | **n+13** |

  Avec F_ADDR (716) et Z test + écriture : 1 + (n+13) + 2(n+7) = **3n+28** (SDRAM occupée : 3n+15). Contrôle : le surcoût du Z
  vaut 2n+20 par travée → 14 travées (98 px) : 399 (mesuré 777 − 392 = 385) ; 45 travées (1 018 px) : 1 962 (mesuré 1 989).
- Moteur 2D, `moteur_gfx.v` (BLIT, par ligne) : S_BS4 → 1er mot 10 cycles, n mots, fin +2 = **n+11** ; S_BS5 : `bx_go`,
  `b_busy`, 2 cycles d'amorçage `pw` (647-650), `req`, ACT, n mots, S_BS6, S_BS0-S_BS3 (532-535) = **n+12**. Total 2n+23
  au lieu de 2n+10. [SIM] 8×16 : 547 cycles ; 16×16 : 676 ; 32×32 : 1 811 ; 99×60 : 7 511.
  CLEAR, lui, atteint déjà n+5 (demandes enchaînées, 652-655) : rien à gagner.
- Branchement : (a) `tri_gfx` : présenter la demande de la phase suivante au cycle qui suit `ack` ; (b) `moteur` : préparer
  le descripteur d'écriture pendant la lecture, calculer S_BS0-S_BS3 pendant l'écriture de la ligne d'avant.
- Gain : travée Z ≈ 3n+17 au lieu de 3n+28 (−11) → 98 px : 777 − 154 = **623 (−20 %)** ; 1 018 px : 4 138 − 495 = **3 643 (−12 %)**.
  Sans Z : ≈ 0. BLIT : −13 cycles/ligne → 8×16 ≈ 340 (−38 %), 16×16 ≈ 470 (−31 %), 99×60 ≈ 6 730 (−10 %).
- Coût : +60-100 (tri), +40-80 (moteur) [ESTIMATION : 2e jeu `addr`/`len`/compteur (≈ 40 bits), multiplexeurs]. 0 BSRAM.
- Spécification, pièges à respecter :
  1. séparer `xc` en `xcr` / `xcw` : le dernier `rvalid` d'une lecture et le premier `wreq` de l'écriture suivante peuvent
     tomber au **même cycle** (tous deux après le front E0+n+5) et `xc <= xc − 1` ne compterait qu'une fois (618-625) ;
  2. `wsz`/`wsb` (485) sont décodés de `fph`, qui changera trop tard : les tirer d'un registre « phase d'écriture » ;
  3. moteur : l'amorçage `pw` lit `bmem[0]` ; ne le lancer qu'après ≥ 2 mots reçus (`bwp` ≥ 2) ;
  4. `wptr`, `lreg` : ne basculer qu'à la fin de la rafale en cours. Les rafales restent ≤ 64 : latence de la fenêtre inchangée.
- Bit exact : oui (mêmes accès, même ordre). Risques : timing autour de `req`. Dépendance : préalable de M-2 ; recouvrir le
  parcours de la ligne suivante avec l'écriture = double tampon ME/MO → **agent V** (non spécifié ici).
- Test : `tb_gtri*`, `tb_g2d*` inchangés + compteur de cycles par travée ; cas n = 1 et travée coupée par une page.

### M-2 : contrôleur à 4 banques, page ouverte **et** activation anticipée
- Source : MEMSYS p.437-441 / 472-476 (§11.2.1-11.2.4), p.444-446 / 479-481 (retournements), p.452 / 487 (tRRD),
  p.499-501 / 534-536 (§13.2 : page ouverte ou fermée).
- Le livre : des colonnes d'une page ouverte se suivent sans trou ; un conflit de banque se cache si PRE/ACT passent pendant
  un autre transfert. Sans recouvrement, la page ouverte ne gagne que si le taux de réussite dépasse tRP/(tRCD+tRP).
- Déduction : ici ce seuil vaut 50 %. Une travée avec Z (lecture Z, écriture couleur, écriture Z) n'a qu'**un** accès sur
  trois dans la bonne page (l'écriture Z), car la ligne suivante est 1,25 page plus loin. **« Garder la page ouverte » seul
  ne sert à rien pour les triangles** : il faut l'anticipation.
```
F. Une travée Z test + écriture, n = 4, avec M-2 : 17 cycles = 3n+5 (aujourd'hui : SDRAM 27, moteur 40)
cyc   0  1  2  3  4  5  6  7  8  9 10 11 12 13 14 15 16 17 18 19
CMD  Az  . Rz  . Ac  .  T  .  . Wc  .  .  . Wz  .  .  . Rz  .  .
DQ    -  -  -  - z0 z1 z2 z3  - c0 c1 c2 c3 y0 y1 y2 y3  -  - u0      (Rz du cycle 17 = travée suivante)
```
- Branchement : `im1gfx_sdram`, états S_IDLE/S_ACC (279-317). Par banque : `open`, `row[10:0]`, compteurs tRAS/tRCD/tRP ;
  un registre « requête suivante » pris pendant S_ACC ; choix : balayage > fenêtre > moteur, comme aujourd'hui.
- Règles : READ/WRITE suivant à r+n (W→R, R→R, W→W) sans BST ; R→W à r+n+3 avec BST à r+n ; PRE ≥ dernier mot écrit + 2 et
  ≥ ACT + 4 ; ACT-ACT ≥ 2 (≥ 6 même banque) ; avant AUTO REFRESH : PRECHARGE ALL (A10 = 1) puis tRP.
- Gain : travée Z 3n+5 contre 3n+17 après M-1 : 98 px ≈ 455 (**−41 %** au total) ; 1 018 px ≈ 3 100 (**−25 %**), avec une
  incertitude de ≈ ±4 cycles/travée selon les banques. CLEAR : 64/64 au lieu de 64/69 = +7,8 % (123 → ≈ 132 Mpx/s).
  BLIT : 2n+10 → 2n+3 par ligne. Balayage : négligeable (655 → ≈ 645 cycles par ligne en ×1).
- Coût : +200-350 cases [ESTIMATION : table 4 × 12 bits + comparateur, 4 × compteurs, file d'une entrée, 2e arbitrage], 0 BSRAM.
- Bit exact : oui. Risques : (1) Fmax 79 MHz aujourd'hui, marge +0,84 ns : enregistrer « même ligne ? » un cycle avant ;
  (2) interruption d'une rafale « page entière » par une commande vers une autre banque, et PRE d'une autre banque sans
  effet sur elle : **[À VÉRIFIER]** fiche EM638325 (absente du disque) ; (3) l'auto-test doit rester vert.
- Dépendances : M-1 (il faut connaître la demande suivante), M-3. Variante moins chère non retenue : sans file, +60-100 cases,
  gain seulement sur l'écriture Z (≈ 4 cycles/travée).
- Test : modèle SDRAM qui **refuse** toute violation (tRCD, tRP, tRAS, tRRD, tWR, conflit DQ) + tirages aléatoires à 4 clients.

### M-3 : placer le plan Z à deux banques de la couleur (question 2)
- Source : MEMSYS p.502-505 / 537-540 (§13.3, mappage d'adresses et parallélisme de banques).
- Le livre : le mappage doit éviter que des accès proches tombent sur des lignes différentes d'une même banque.
- Déduction : banque = A16[10:9]. Le placement du §7.2 (Z à 0x080200) décale d'**une** banque : même pixel dans deux banques,
  d'accord ; mais une travée qui franchit une page lit le Z de la page p+1 dans la banque où est la couleur de la page p
  (autre ligne). Avec **Z à 0x080400** (décalage de 2 banques), aucune collision pour une frontière franchie.
- Branchement : une constante dans les programmes (`SET_TARGET` p = 1). Aucun RTL.
- Gain : nul aujourd'hui (une seule banque ouverte) ; avec M-2, évite PRE/ACT sur les travées à cheval (non chiffré).
- Coût : 0. Bit exact : oui. Compatibilité : le plan Z n'est lu par aucun fichier image. Test : mêmes démos.

### M-4 : LINE horizontale redirigée vers FILL_RECT
- Source : RTR3 p.445 / 462 (§10.5, sprites et couches 2D) pour le contexte ; l'idée vient du RTL, pas d'un livre.
- Déduction : LINE écrit un pixel par rafale (`moteur_gfx.v:469-492`), FILL une travée. Les deux ont la couleur dans `pr4`.
- Branchement : S_LN0 (450) : si `pr1 == pr3` et |x1−x0| < 32 767 : `pr0 <= min(x0,x1)`, `pr2 <= |x1−x0|+1`, `pr3 <= 1`,
  puis aller en S_FR0 au lieu de S_LN1.
- Gain [SIM] : ligne de 640 px : **3 883 → 378 cycles (×10)** (cadres, grilles, traits d'interface).
- Coût : +40-60 cases [ESTIMATION : comparateur 16 bits, soustracteur, multiplexeurs sur pr0/pr2/pr3].
- Bit exact : oui (mêmes pixels, même découpage, même `GFX_PIX`). Risque : débordement de w, d'où la garde.
- Lignes obliques : grouper les pas de même y en une rafale donnerait au mieux 6,07 → 4,39 c/px (+38 %, borne = la boucle
  S_LP0-S_LP3) pour plus de logique : non retenu.
- Test : lignes horizontales dans les deux sens, hors cible, longueur 1, comparées à `gfx_model.py`.

### M-5 : image 8 bits à palette au balayage
- Source : DIP4 p.420 / 422 (§6.3, couleur attribuée à une valeur par table) ; RTR3 p.831-832 / 848-849 (§18.1, modes couleur).
- Le livre : une valeur d'indice est traduite en couleur à l'affichage ; moins d'octets par pixel = accès plus rapides.
- Déduction : le bus CPU est le goulot (mesuré §28.6 : ≈ 1,2 M mots/s par la fenêtre). En 8 bits, 1 mot = 2 pixels.
- Branchement : nouveau bit de mode ; `im1gfx_fetch` lit DISP_W/4 mots par ligne (pas = DISP_W/4) ; `lb_idx = ix >> 1`,
  `ix[0]` retardé de 2 ; palette 256 × 16 RGB565 en BSRAM double horloge lue **à la place** du registre `ip3` (t+2 → t+3 :
  aucune latence ajoutée). Octet bas = pixel de gauche. Chargement : commande `SET_PAL indice couleur`.
- Gain : 320×180 : 57 600 mots (47 ms, 21 img/s) → 28 800 (**24 ms, 42 img/s**) ; balayage SDRAM ÷2. Animation de palette gratuite.
- Coût : +50-100 cases, +1 BSRAM [ESTIMATION]. Bit exact : nouveau mode (le modèle doit l'apprendre) ; mode F16 inchangé.
- Limite : BLIT/FILL/TRI restent en 16 bits (le masque est par mot de 16 bits, pas par octet) : mode pour images du CPU.
  Seuls ×1 et ×2 existent : 320×180 ne remplit pas l'écran 720p (×4 = en plus, non chiffré).
- Test : `tb_gtexte`-like : image 8 bits écrite par la fenêtre, `dbg_rgb` comparé au modèle en ×1 et ×2.

### M-6 : BLIT à l'échelle (agrandissement au plus proche)
- Source : DIP4 p.77-78 / 79-80 (§2.4, plus proche voisin, bilinéaire ; le premier donne des bords en escalier).
- Déduction : accumulateur de phase, aucun multiplieur par pixel ; la ligne source en tampon sert à plusieurs lignes.
- Règle exacte : pixel (i, j) de destination = source (sx + ((i·du) >> 8), sy + ((j·dv) >> 8)), du, dv ∈ [1, 256] en 8.8
  (agrandissement seulement) ; découpage destination : U0 = i0·du (multiplicateur séquentiel `mu`, existant) ; un pixel
  n'est écrit que si source et destination sont dans leurs surfaces. CPU : `sx sy w h dx dy du dv` (w, h = destination).
- Branchement : nouveau code (0x17) ; `bmem` coupé en deux mémoires 512 × 16 (pixels pairs / impairs, comme `im1gfx_texmem`)
  pour lire p et p+1 au même cycle → 2 pixels écrits par cycle ; accumulateur à côté de `o32`/`d32` (614-618).
- Gain : 320×180 → 640×360 : 360 lignes × ≈ 360 + 180 lectures × ≈ 175 = ≈ 161 000 cycles = **2,2 ms** (≈ 2,4 avec balayage).
- Coût : +150-250 cases, +1 BSRAM, 0 DSP [ESTIMATION]. Bit exact : nouvelle commande → ajouter au modèle.
- Risque timing : accumulateur → adresse BSRAM dans le même cycle : registre intermédiaire conseillé.
- Test : facteurs 1, 2, 3, 1,5, découpage des 4 côtés, KEY.

### M-7 : texte par expansion 1 bit → couleur
- Source : RTR3 p.445 / 462 (§10.5 : sprites 2D, pixels transparents) ; l'expansion 1 bit n'est pas décrite dans les livres lus.
- Aujourd'hui : BLIT avec KEY d'un atlas, 7 mots CPU par caractère ; [SIM] 8×16 : 547 cycles → 80×22 caractères = 963 000
  cycles (**13 ms**) et 12 320 mots CPU (≈ 10 ms).
- Commande : `TEXT` p[0] = fond opaque ; x, y, encre, fond, n (≤ 64), puis 2 codes par mot. Police 8×16 en BSRAM côté cœur
  (4 Ko = 2 blocs). Pour chaque ligne r de 0 à 15 : une rafale couvrant 8n pixels ; mot k : 2 pixels, bit = police[{code, r}],
  couleur = bit ? encre : fond ; masque du demi-mot = transparent et bit = 0 ; x impair : registre à décalage d'un pixel.
- Branchement : nouvelle source de `d32`/`mk0`/`mk1` (618-623), codes en attente dans `bmem`.
- Gain : ligne de 80 caractères ≈ 16 × 365 = 5 840 cycles = 73/caractère (**×7,5**) ; page : 1,7 ms et 880 mots + en-têtes.
- Coût : +150-250 cases, +2 BSRAM [ESTIMATION] (réutiliser la mémoire de texture = 0 BSRAM mais elle serait écrasée).
- Bit exact : nouvelle commande. Test : x pair/impair, découpage, opaque/transparent contre le modèle.
- La même mécanique « une commande, n éléments » réduirait le trafic CPU des tuiles (7 mots → 1 par tuile), non chiffré.

### M-8 : défilement matériel — il existe déjà
- Source : RTR3 p.834-835 / 851-852 (§18.1.3 : échange de page = changer l'adresse de départ de l'affichage).
- Déduction et RTL : `im1gfx_fetch` prend `DISP_W` comme **pas** et coupe ce qui dépasse l'écran (`video_gfx.v`, géométrie :
  `s_nw`, `f_stride <= g_w15`), base reprise à chaque blanking. Surface 1 280 × 720, vue 640×360 : `DISP_BASE` = base + y·1280 + x,
  `DISP_W` = 1280, `DISP_H` = 360 (×2). La vue vaut alors la largeur de l'écran divisée par le zoom (640 px ici) ; on ne peut
  pas choisir une vue plus étroite que l'écran dans une surface plus large.
- Gain : défiler = 2 registres par image au lieu d'un BLIT plein écran (≈ 265 000 cycles = 3,6 ms à 1,15 c/px [SIM]).
- Limites : x pair seulement (bit 0 de la base ignoré) ; pas de bouclage vertical. Ajouts facultatifs : x au pixel
  (+20 cases), retour à une base 0 après la ligne H_v (+30-40) [ESTIMATION].
- Bit exact : oui (rien ne change). Test : `gfx_img.asm` avec base décalée de 2 et de 1280·k [à essayer, non fait ici].

## 3. Tuiles en mémoire (question 2) — calcul, puis écartées
Coût par mot utile avec le contrôleur actuel, une rafale par ligne de tuile : linéaire (≥ 64 mots) 1,08 ; tuile 32×16 (16 mots)
1,31 ; 16×8 (8 mots) 1,63 ; 8×8 (4 mots) 2,25 ; 4×4 (2 mots) 3,5. Balayage ×2 d'une ligne de 640 px : linéaire 2 rafales
≈ 330 cycles ; 32×16 : 20 × 21 = 420 ; 8×8 : 80 × 9 = 720 (10 % → 22 % de la SDRAM ; le double en 1280×720 ×1).
La seule tuile raisonnable est « 1 page = 32×16 pixels » : A16 = base + ⌊y/16⌋·(W/32)·512 + ⌊x/32⌋·512 + (y%16)·32 + x%32
(W multiple de 32, H de 16). Elle ramène les changements de page d'un petit triangle de 14 à ≈ 3, mais M-2 les cache déjà.
**Elle casse** : la fenêtre 0xE000 et les fichiers F16 (`gfx_img.asm` écrit 230 400 mots linéaires) sans traduction d'adresse
dépendant de W ; `im1gfx_fetch`, BLIT, FILL, LINE, TRI_2D, LOAD_TEX ; DISP_BASE (défilement M-8). CLEAR seul survit. **Écartée.**

## 4. Monter la fréquence (question 4) : non
- Tout le cœur plus vite : Fmax 79,17 MHz pour 74,25 ; le réglage PLL suivant (81 MHz) ne passe pas.
- SDRAM seule : 0 PLL libre. Par CLKDIV sur 371,25 MHz : ÷4 = 92,8 MHz (CL2 permis, +25 %), mais domaine asynchrone
  (FIFO à chaque rafale) et fréquence différente en 480p. ÷3,5 = 106 MHz exigerait CL3.
- Rapport 2:1 synchrone : la PLL du cœur peut faire 141,75 MHz (27 × 21/4) avec cœur à 70,9 : contrôleur à 7 ns (≈ moitié des
  niveaux de logique actuels), fenêtre de capture très étroite, bus client de 64 bits par cycle cœur (tous les tampons à
  élargir). Irréaliste dans 440 cases. Le vrai gisement est le surcoût (M-1, M-2), pas la fréquence.

## 5. Erreurs et contradictions relevées
1. **§15.5 et `gfx_card.py:185-187` : « le RTL perd ≈ 40 cycles par rafale » est faux.** [SIM] BLIT 99×60 p=0 : **7 511** cycles
   sans balayage (le modèle dit 7 630) ; 8 162 avec balayage 640×360 ×2 ; **12 089-12 741** avec 1280×720 ×1 (rapport :
   11 190-12 600) ; p=2 : 18 448 (rapport 17 536-18 515). L'écart est le **balayage ×1, ≈ 40 % de la SDRAM** (640 mots / 1 650
   cycles), pas l'exécuteur. De même 320×180 avec balayage ×2 : 1,28 c/px = 58 Mpx/s (carte : 57-58 ; mon essai est sans
   recouvrement). Ne pas monter `COST_BURST` : modéliser plutôt la part prise par le balayage.
2. §7.2 dit que les lignes couleur et Z « peuvent rester ouvertes » : le contrôleur n'ouvre qu'une banque (`sdram_gfx.v`).
3. §7.3 et §13 : « 9,3 % » vaut pour 640×360 ×2 ; en 1280×720 ×1 le balayage prend ≈ 40 %, à garder en tête pour tout budget.

## Idées écartées
- Sprites/tuiles composés au balayage : ≈ 40 cases par sprite comparé, ou une rafale par sprite et par ligne ; BLIT suffit
  (32×32 = 1 811 cycles [SIM] ≈ 24 µs, 100 sprites ≈ 2,4 ms).
- Plan curseur matériel : sauver/dessiner/restaurer 32×32 coûte ≈ 3 × 1 811 cycles ≈ 73 µs ; pas 60-90 cases + 1 BSRAM.
- YUV → RGB : 320×180 en 4:2:0 = 43 200 mots, contre 28 800 en palette (M-5) ; 3-4 DSP + ≈ 150 cases ; aucune source vidéo YUV
  côté CPU ; formules absentes de DIP4 (recherche YCbCr/YUV sans résultat).
- Filtrage bilinéaire dans BLIT : 4 lectures et 3 mélanges par pixel, trop de logique.
- Page ouverte sans anticipation : un seul accès sur trois réussit sur les triangles, sous le seuil de 50 %.
- Cache sectorisé (Rothman & Smith) : sans objet pour ces questions ; le Z par tuiles relève de l'agent V.
- PRE à la place du BST en lecture : 1 cycle par rafale, pour une deuxième séquence à vérifier.

## Plus tard (134K)
M-2 avec file de plusieurs requêtes réordonnées ; SDRAM/DDR3 sur sa propre PLL ; sprites et tuiles au balayage ; surfaces
en tuiles avec traduction dans la fenêtre CPU ; BLIT bilinéaire (DSP) ; caches de couleur/Z en BSRAM.
