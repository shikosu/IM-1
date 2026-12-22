# Fiche P — « GPU programmable » (agent P)

## Verdict
- **À côté de `geo_gfx.v` (≈ 440 cases) : irréaliste.** Un cœur 32 bits utile coûte 600-930 cases, jusqu'à ≈ 1 200 avec la dérive observée ici (géométrie estimée 400-800, mesurée ≈ 960).
- **À la place de `geo_gfx.v` : réaliste** (≈ 960 rendues + 440 = ≈ 1 400), à quatre conditions : un seul fil ; ni scoreboard ni bypass (le logiciel place les attentes) ; microcode, registres et tampons en BSRAM ; synthèse du cœur **seul** avant tout branchement (porte : ≤ 1 100 cases, ≥ 74,25 MHz avec +0,5 ns).
- **Il n'accélère pas la géométrie, il la ralentit un peu** (≈ 131 cycles par sommet contre 99). Son intérêt : éclairage, découpage, listes, et peut-être absorber la 2D.
- Pages : GPGPU imprimée = PDF − 20 ; CAQA6 imprimée = PDF − 32. RTR3 : PDF = imprimée + 17 ; chap. 3 lu jusqu'à la p. 33 seulement (OCR en cours).

## P-1 : petit cœur « GP-1 » microprogrammé à la place de `geo_gfx.v`
- Source : GPGPU p. 22 (PDF 42), §3.1 (boucle unique fetch → décodage → lecture registres → exécution) ; p. 35 (PDF 55), §3.3 (registres en bancs de SRAM à peu de ports) ; p. 68 (PDF 88), §4.1.1 (mémoire brouillon adressée par le programme).
- Le livre : un cœur GPU est une boucle simple ; les registres sont des SRAM à peu de ports ; la mémoire locale est gérée par le logiciel, sans cache.
- Déduit : 1 voie, 1 fil, 4 étages (IF, RR, EX, WB), données 32 bits, aucun cache.
- Où : remplace `im1gfx_geo u_geo` (`moteur_gfx.v:211-215`) et garde son interface (`in_*`, `out_*`, `rej_cache`, `busy`) : états `S_G1`/`S_G2` (`moteur_gfx.v:347-361`) inchangés au début.
- Coût [ESTIMATION], « cases » = LUT + ALU comme dans les rapports Gowin :

| Poste | Cases | BSRAM | DSP | Détail |
|---|---|---|---|---|
| Fetch | 35-50 | 2 | 0 | PC 10 bits, +1, mux saut / table de dispatch ; microcode 1 024 × 36 |
| Décodage | 50-80 | 0 | 0 | champs à position fixe, ≈ 20 signaux de commande |
| Banc de registres | 20-40 | 2 | 0 | 2 copies écrites ensemble = 2 lectures + 1 écriture |
| ALU 32 bits | 130-180 | 0 | 0 | add/sub 32, ET/OU/XOR, comparaisons, mux de résultat |
| Décalages fixes, abs, sat16, hors format | 90-130 | 0 | 0 | **pas** de barrel shifter (≈ 160 cases) |
| MAC | 30-50 | 0 | 1 macro | MULT18X18 + accumulateur ALU54 (celle de geo réutilisée) |
| Diviseur | 90-120 | 0 | 0 | reprend `geo_gfx.v:168-171` et `:293-297` |
| LSU | 100-180 | +1 | 0 | entrée FIFO, cache de sommets (bloc existant), port triangle, tampon de liste |
| Contrôle | 60-100 | 0 | 0 | arrêts, reset, balayage du cache |
| **Total** | **605-930** | **+5** (27/46) | ≈ 0 net | marge restante sur 1 400 : 470-800 (≈ 200 si dérive de 30 %) |

- Spécification : registres 64 utiles (+ 64 pour la 2D, P-7) : temporaires, matrice, vue, lumière. Mémoires avec `$readmemh` dans le bitstream (aucune commande de chargement). `IN rd` bloque tant que `in_valid = 0` ; `DIV` bloque le PC jusqu'au quotient.
- Bit exact : oui (mêmes formules §11.1, voir P-2).
- Risques : timing du mux de résultat 32 bits (prévoir EX sur 2 étages, +1 attente) ; inférence MULT + accumulateur [À VÉRIFIER] ; BSRAM en 36 bits de large : le BRIEF cite 512 × 32 en semi-double port, le mode x36 (SDPX9B) est [À VÉRIFIER], repli : 2 blocs en 18 bits côte à côte.
- Dépendances : agent A (diviseur et multiplieur). Test : synthèse seule (cases, Fmax), puis `tb_ggeo`, `tb_ggeo_ale`, `tb_ggeo_rst`, `tb_ggeo54` **sans modification**.

## P-2 : jeu d'instructions 36 bits et programme VERTEX bit exact
- Source : GPGPU p. 14-19 (PDF 34-39), §2.2 (ISA de type RISC, accès mémoire par load/store) ; CAQA6 p. 289-291 (PDF 321-323), §4.2 (chaînage : un résultat alimente l'unité suivante sans repasser par le programme).
- Le livre : les ISA GPU sont des RISC ; le chaînage évite les arrêts entre opérations dépendantes.
- Déduit : le « chaînage » utile ici est l'accumulateur du DSP : 3 `MAC` de suite puis `SATQ`, sans écrire les produits dans le banc.
- Codage : `[35:30] op | [29:23] rd | [22:16] ra | [15:9] rb | [8:0] imm`. Saut : `rd` inutilisé, cible sur 10 bits. 18 bits écarté : 2 opérandes seulement, pas d'immédiat.
- Opérations (≈ 28) :
  - ALU : `ADD SUB AND OR XOR ADDI LI MOV SHR8 HALF` (>>1) `MIN MAX`
  - DSP : `MACF` (acc = 8192 + ra·rb) `MAC MUL MFLO`, `SATQ rd,rt` (rd = sat16((acc >> 14) + rt))
  - projection : `ABS4 rd,ra,Fn` (|ra| << 4, signe dans le drapeau Fn), `CADD/CSUB rd,ra,rb,Fn`, `DIV` (29 pas), `DIVF` (⌊ra·65 536 / rb⌋ avec ra < rb, 16 pas), `RNG ra` (drapeau collant « hors 16 bits signés »), `PACKF`
  - contrôle : `BEQ BLE BGE J JR`
  - E/S : `IN OUT LDC STC OUTC` (mot du cache → port triangle)
- Programme (règle : un résultat se lit 3 instructions plus loin ; l'assembleur met des `NOP`) :
```
vtx:  IN x ; IN y ; IN z ; IN col                                   ; 4
      MACF m00,x ; MAC m01,y ; MAC m02,z ; NOP ; NOP ; SATQ xe,tx   ; 6
      MACF m10,x ; MAC m11,y ; MAC m12,z ; NOP ; NOP ; SATQ ye,ty   ; 6
      MACF m20,x ; MAC m21,y ; MAC m22,z ; NOP ; NOP ; SATQ ze,tz   ; 6
      MUL xe,f ; NOP ; NOP ; MFLO px                                ; 4
      MUL ye,f ; BLE ze,near,derriere ; NOP ; MFLO py               ; 4
      ABS4 ax,px,F0 ; ABS4 ay,py,F1 ; HALF h,ze ; NOP               ; 4
      ADD ax,ax,h ; ADD ay,ay,h ; NOP                               ; 3
      DIV qx,ax,ze        ; bloque 29                               ; 1
      DIV qy,ay,ze        ; bloque 29                               ; 1
      NOP ; NOP ; CADD xs,cx,qx,F0 ; CSUB ys,cy,qy,F1               ; 4
      BGE kk,ze,zmax ; NOP                                          ; 2
      DIVF zs,kk,ze       ; bloque 16   (zmax : LI zs,65535)        ; 1
      RNG xs ; RNG ys ; NOP ; PACKF c,col                           ; 4
      STC xs,0 ; STC ys,1 ; STC zs,2 ; STC c,3                      ; 4
      IN hdr ; NOP ; JR hdr ; NOP                                   ; 4
```
- Compte : ≈ 58 émissions + 29 + 29 + 16 = 74 d'attente = **≈ 132 cycles** (≈ 115 si K ≥ ze), contre **99 / 83** câblé (`geo_gfx.v:42`). `TRI` accepté : ≈ 30 (10 de test des drapeaux, 13 de sortie, dispatch) contre 19 ; `SET_MATRIX` : ≈ 30 contre 13.
- Effet : 74,25 M / 132 = 562 k sommets/s contre 750 k. La liaison plafonne à 2 M / 5 mots = **400 k sommets/s** : invisible en `VERTEX` par FIFO. Démo 2 cubes (16 `VERTEX`, 24 `TRI`) : +≈ 800 cycles sur 486 700 = +0,2 %. Pire cas : suite de triangles de 10 px (240 cycles mesurés avec Z) + 11 cycles par `TRI` = +5 %.
- Où : microcode qui remplace `S_CALC` (`geo_gfx.v:265-323`) et `S_CHK`/`S_EMIT` (`:324-343`).
- Gain : aucun en vitesse (voir ci-dessus). Coût : compris dans P-1.
- Spécification bit exacte : somme sur ≥ 34 bits avant >> 14 ; sat16 sur 21 bits (`geo_gfx.v:149-152`) ; numérateur < 2^29 ; xs sur 32 bits (exact) ; drapeaux 00/01/10 inchangés.
- Bit exact : oui. Risques : une attente oubliée donne un résultat faux sans erreur → l'assembleur Python doit vérifier les distances.
- Dépendances : P-1 ; un diviseur 2 bits par cycle (agent A) ramènerait 74 à ≈ 37, soit ≈ 95 cycles.
- Test : simulateur Python de l'ISA comparé à `gfx_model.py` sur les 68 cas de `gen_geo.py`, puis les bancs RTL.

## P-3 : un seul fil, attentes placées par le logiciel (pas de barrel en v1)
- Source : GPGPU p. 16 (PDF 36), §2.2.1 (depuis Kepler, des informations d'arrêt données par le compilateur évitent le scoreboard) ; p. 31-32 (PDF 51-52), §3.1.3 (tourniquet entre fils : cache la latence, mais chaque fil veut ses registres) ; CAQA6 p. 243-244 (PDF 275-276), §3.11 (multithreading à grain fin : débit en hausse, latence d'un fil en baisse).
- Le livre : le grain fin échange la latence d'un fil contre le débit ; il exige beaucoup de fils prêts.
- Déduit : le flux de commandes est **un seul fil ordonné** (`SET_MATRIX` avant `VERTEX` avant `TRI`). En barrel à 4, un `VERTEX` isolé prendrait ≈ 58 × 4 + attentes = ≈ 300 cycles. Le parallélisme n'existe qu'avec des listes (P-4).
- Variante barrel (pour plus tard) : 4 fils = profondeur du pipeline, donc aucune dépendance à gérer. Registres : 4 × 64 = 256 des 512 mots, adresse {fil, reg}, constantes communes dans l'autre moitié ; 4 PC (40 bascules) ; lectures et écriture de fils différents, donc pas de collision ; un résultat long (DIV, mémoire) n'est écrit que dans le créneau de son fil (l'instruction est rejouée jusque-là, idée GPGPU p. 40, PDF 60, §3.3.2) : un seul port d'écriture suffit. Le diviseur unique (74 cycles par sommet) devient le goulot : débit ≤ 1 sommet / 74 cycles = 1,0 M/s (+34 % sur le câblé), inutile derrière le remplissage.
- Où : contrôle du PC et banc de GP-1. Gain : v1 sans comparateurs ni bypass 32 bits, ≈ −70 à −130 cases [ESTIMATION], 0 BSRAM, 0 DSP. Bit exact : oui.
- Spécification : pas de scoreboard ; seuls `IN`, `DIV`, `DIVF`, `OUT` et l'attente mémoire arrêtent le PC. Saut pris : 1 instruction de délai.
- Risques / dépendances : voir P-2. Test : programme de banc qui exerce chaque couple producteur → consommateur à la distance minimale.

## P-4 : `DRAW_LIST` — sommets et indices lus en SDRAM (le vrai gain)
- Source : GPGPU p. 68 (PDF 88), §4.1.1 (charger d'avance un bloc en mémoire brouillon, puis calculer dessus) ; CAQA6 p. 292-293 (PDF 324-325) (un ordre court désigne beaucoup d'éléments).
- Le livre : masquer la latence mémoire par un chargement groupé, puis traiter sur puce.
- Déduit : la carte doit travailler avec peu de mots du CPU ; la géométrie d'un objet ne change pas d'une image à l'autre.
- Où : nouvel en-tête (0x17) ; lecture par l'exécuteur de rafales de `moteur_gfx.v` (§3, à partir de la l. 563), comme `LOAD_TEX` (`lt_v`) ; envoi des listes par la fenêtre 0xE000.
- Spécification : `DRAW_LIST` = en-tête, base_h, base_l, nv (1-256), nt (5 mots). Sommet = 4 mots {x,y,z,couleur} ; indice = 2 mots comme `TRI`. Sommets rangés aux entrées 0..nv−1 du cache ; rafales ≤ 64 mots de 32 bits vers 1 BSRAM de 512 × 32 ; `IN` lit ce tampon au lieu de la FIFO (un bit de source). Même programme VERTEX/TRI ensuite.
- Gain : cube = 77 mots aujourd'hui, 13 + 5 = 18 avec la liste (**÷ 4,3**). Petit cube : ≈ 2 500 cycles moteur ; avec GP-1 (+≈ 390 pour 8 sommets et 12 `TRI`) ≈ 2 900 → ≈ 25 600 cubes/s contre 15 150 mesurés (181,8 k tri/s ÷ 12) = **×1,7**. Avec la géométrie câblée + le même lecteur : ≈ 30 000 (×2). La lecture SDRAM est négligeable (16 sommets = 32 mots de 32 bits : 32 + 5 + 10 = 47 cycles, ≈ 3 par sommet).
- **Ce gain ne demande pas un cœur programmable** : un lecteur câblé dans `geo_gfx.v` coûterait ≈ 120-200 cases [ESTIMATION] et tient dans les 440.
- Coût (dans GP-1) : ≈ 80-120 cases, +1 BSRAM (déjà compté en P-1), 0 DSP [ESTIMATION].
- Bit exact : oui (même image que la suite `VERTEX` + `TRI`). Risques : partage de l'exécuteur entre lecture de liste et triangle (lire un bloc, puis dessiner) ; reset au milieu d'une liste.
- Dépendances : agent M (rafales) ; P-1/P-2 ou géométrie câblée. Test : même cube par FIFO et par liste → SDRAM identique mot pour mot.

## P-5 : éclairage diffus par sommet en microcode
- Source : GPGPU p. 21 (PDF 41), intro chap. 3 (la programmabilité remplace la multiplication des modes câblés).
- Le livre : programmer évite d'ajouter du matériel à chaque nouveau mode graphique.
- Déduit : un Lambert ne coûte que des instructions ; en câblé, il faudrait ≈ 200-300 cases [ESTIMATION].
- Où : routine entre la projection et `STC c,3` ; `SET_LIGHT` (0x18) = lx, ly, lz (Q2.14, **repère objet**, calculé par le CPU), ambiante 0-256.
- Spécification (sommet `VERTEX_N` = 8 mots avec nx, ny, nz Q2.14) : `d = (nx·lx + ny·ly + nz·lz) >>> 20` ; `I = min(256, amb + max(0, d))` ; `R5' = (R5·I) >> 8`, idem V6, B5.
- Gain : non chiffré en vitesse ; évite au CPU de recalculer les couleurs et de renvoyer les sommets (40 mots par cube). Coût : ≈ 40 instructions et cycles par sommet ; 0 case en plus.
- Bit exact : sans objet pour l'existant (nouvelle commande) ; règle à écrire d'abord dans `gfx_model.py`.
- Risques : normales non unitaires (le `min` borne) ; 3 mots de plus par sommet. Dépendances : P-1, P-2 ; utile surtout avec P-4. Test : sphère à normales connues, comparaison au modèle.

## P-6 : découpage au plan proche en microcode
- Source : même argument que P-5 (GPGPU p. 21, PDF 41). Le livre ne traite pas le découpage : **la méthode ci-dessous est de moi**.
- Déduit : c'est le cas irrégulier et rare, idéal en microcode et pénible en câblé. Aujourd'hui le triangle entier disparaît (§11.2).
- Où : routine `TRI` quand un drapeau vaut 01 (`geo_gfx.v:324-330` pour le rejet actuel).
- Spécification : il faut garder xe, ye, ze par sommet (+1 BSRAM). Arête dont `b` est devant et `a` derrière (toujours calculée de b vers a, donc **même point** pour deux triangles voisins) : `n' = NEAR+1` ; `t = DIVF(zb − n', zb − za)` ; `v = vb + (((va − vb)·t) >> 16)` pour xe, ye, R, V, B ; ze = n' ; puis projection normale. 1 sommet derrière → 2 triangles ; 2 → 1 ; 3 → rejet. Le diviseur doit passer à 16 bits (zb − za ≤ 65 535 ; 15 bits aujourd'hui).
- Gain : qualité (plus de faces qui disparaissent près de la caméra). ≈ 145 cycles par sommet créé, ≤ 2 par triangle [ESTIMATION] : négligeable car rare.
- Coût : ≈ 150 instructions, +10 cases, +1 BSRAM.
- Bit exact : **non** pour les scènes qui ont des sommets derrière (elles changent, `GFX_REJ` aussi) ; oui sinon. Mettre un bit dans `SET_STATE` (0 = ancien rejet).
- Risques : points créés hors format (rejet, comme aujourd'hui) ; sommet jamais écrit ≠ sommet derrière (drapeau à distinguer : les deux valent 01, `geo_gfx.v:27-28`).
- Dépendances : P-1, P-2. Test : sol fait de deux triangles partageant une arête qui traverse NEAR : ni trou ni pixel double.

## P-7 : absorber l'interpréteur 2D (ce qui peut financer le reste)
- Source : GPGPU p. 19 (PDF 39), §2.2.2 (unité scalaire à part pour le contrôle, unités vectorielles pour les données).
- Le livre : séparer le contrôle, lent et varié, du chemin de données, rapide et régulier.
- Déduit : GP-1 = unité de contrôle ; l'exécuteur de rafales et `tri_gfx` = chemins de données, inchangés.
- Où : `moteur_gfx.v` : `S_TG` (l. 367), `CLEAR` (401), `FILL_RECT` (426), `LINE` (450), `BLIT` (495-560), multiplicateur série `mu_*`, registres l. 250-290.
- Spécification : le microcode décode les en-têtes, fait découpage et adresses, puis écrit `bx_we, bx_wa, bx_nw, bx_c…` par `OUT` et attend `bx_idle`. +64 registres, microcode total ≈ 700-900 mots (tient dans 1 024).
- Gain : ≈ 1 150 bascules 2D (compté sur les déclarations) et leurs additionneurs 18-22 bits et mux disparaissent : **−700 à −1 300 cases nettes, confiance faible** [ESTIMATION] (FIFO + moteur 2D de l'étape 5 ≈ 3 240 cases en tout). Mesurer d'abord : synthétiser `moteur_gfx.v` sans LINE/BLIT/FILL_RECT.
- Coût : microcode ; `ADD` d'adresse 22 bits déjà dans l'ALU 32 bits. `LINE` : ≈ 25 cycles par pixel contre 4 états + rafale d'un mot → **2 à 3 fois plus lent** [ESTIMATION]. `BLIT`/`FILL` : ≈ +20-40 cycles par segment.
- Bit exact : oui (mêmes formules, même Bresenham).
- Risques : gros chantier, régression des 2D ; à faire en **dernier**, après P-1.
- Dépendances : P-1, P-2 ; agent A (`mu_*`) ; agent M (exécuteur de rafales). Test : tous les bancs 2D existants sans changement.

## P-8 : « register combiner » à un étage au lieu d'un pixel shader
- Source : RTR3 p. 30 (PDF 47), §3.1, fig. 3.1 (l'étage de fusion n'est pas programmable mais très configurable).
- Le livre : sur GPU, seuls certains étages sont programmables ; d'autres se règlent par des sélecteurs. L'équation ci-dessous est de moi.
- Déduit : à 74,25 MHz on a 74,25 M / (640·360·60) = **5,4 cycles par pixel d'écran**. Un shader à 1 voie d'≈ 10 instructions remplacerait 1 cycle par 10 : triangle de 1 018 px, 2 149 → ≈ 11 300 cycles (×5,3) sans Z, 4 138 → ≈ 13 300 (×3,2) avec Z. Et un second cœur ne rentre pas. Un étage configurable garde 1 pixel par cycle.
- Où : `tri_gfx.v` P1→P3 (`:402-404` entrées T8, `:427` `p2_cr`, `:429` produits).
- Spécification, par canal : `A ∈ {T8 (255 sans texture), C8, K}`, `B ∈ {C8, T8, K, z[15:8]}`, `D ∈ {0, K}` ; `out = D + (((A − D) × (B + 1)) >>> 8)` ; puis tramage et RGB565 inchangés. Le résultat reste entre A et D : **pas de saturation à ajouter**. K = couleur RGB565 donnée par une commande `SET_COMBINE` (sélecteurs + K). A − D sur 9 bits signés.
- Modes : modulation (A=T8, B=C8, D=0 : l'actuel), texture pure (B = 255 via K blanc), teinte constante, atténuation par la distance / brouillard (B = z[15:8], D = K) sur Gouraud **ou** texture seule (un seul étage : pas les deux modulés + brouillard).
- Gain : nouveaux effets à **0 cycle** par pixel. Vitesse : non chiffrée (inchangée).
- Coût : mux 3 opérandes × 3 canaux ≈ 80-150, A−D et +D ≈ 50 → **130-220 cases**, 0 BSRAM, 0 DSP en plus [ESTIMATION]. Option mélange additif à côté de `moy` (`:473`, `:619`) : +60-90 cases.
- Bit exact : oui avec le réglage par défaut (D=0 redonne (T8·(C8+1)) >> 8) ; nouveaux modes à ajouter au modèle.
- Risques : timing (mux + soustraction entre la sortie BSRAM `tq` et l'entrée DSP) : sans doute un étage de pipeline de plus ; `wdata` a déjà été un chemin critique (§15.5).
- Dépendances : prend sur les mêmes 440 cases que P-4. Test : balayage de A, B, D aux extrêmes (0, 1, 254, 255) contre le modèle ; bancs `tb_gtex*` inchangés au réglage par défaut.

## Ordre conseillé
1. P-8 et/ou P-4 câblé : petits, sûrs, dans les 440 cases.
2. GP-1 seul en synthèse (P-1) + simulateur d'ISA (P-2). Si > 1 100 cases : abandonner.
3. Remplacer `geo_gfx.v`, puis P-4, P-5, P-6. 4. P-7 en dernier, seulement après mesure.

## Erreurs ou pièges relevés
- Aucune erreur fonctionnelle trouvée dans `geo_gfx.v` à la lecture.
- « 99 cycles par sommet » est le coût du module ; dans le moteur c'est **111** (§26.3). Comparer le même périmètre (GP-1 paie aussi ≈ 12 cycles de FIFO/dispatch, en partie déjà comptés ci-dessus : à mesurer).
- La géométrie n'est pas le facteur limitant (§26.3 : ≈ 2 300 cycles sur 486 700) : ne pas vendre GP-1 comme un accélérateur.

## Idées écartées
- Pile SIMT et masques (GPGPU p. 23-26, PDF 43-46) : servent à partager un fetch entre plusieurs voies ; ici 1 voie, un branchement ordinaire suffit.
- Warps, ordonnanceur, scoreboard, operand collector (p. 33-38, PDF 53-58) : matériel pour des dizaines de fils et d'opérandes.
- Registres vectoriels (CAQA6 §4.2) : le gain est sur le fetch, gratuit ici (BSRAM).
- Pixel shader programmable : ×3 à ×5 en temps par triangle et pas de cases (P-8).
- Cœur 16 bits « minuscule » dans les 440 cases à côté de geo : produits sur 32-34 bits et quotient sur 29 → tout en double mot.
- Barrel shifter : ≈ 160 cases ; décalages fixes ou multiplication DSP suffisent.

## Plus tard (134K)
- GP-1 en barrel à 4 fils + diviseur en pipeline : sommets depuis les listes à ≈ 1 M/s.
- 3 voies DSP (R, V, B) en SIMD pour un vrai fragment shader, plusieurs cœurs : là, masques et warps deviennent utiles.
