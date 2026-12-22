# V — Vitesse 3D

## 0. Où passent les cycles (question 1)

Méthode [MESURE en simulation] : `tri_gfx.v` + `sdram_gfx.v` non modifiés sous iverilog, banc hors dépôt (`/tmp/vsim/tb.v`), sans
balayage ni interpréteur. Triangle rectangle, angle droit à gauche, 640×360. 10 px : 240 (Z) et 249 (Z + Gouraud), **exactement** §25.3.
105 et 1 035 px : 805/4 154 (Z) contre 777/4 138 mesurés à 98/1 018 px (les sommets du rapport ne sont pas donnés).

Gouraud + Z, cycles de `go` à `busy` = 0 :

| Poste | 10 px (249) | 105 px (814) | 1 035 px (4 163) |
|---|---|---|---|
| Setup (M_AB … M_SET) | 88 = 35 % | 88 = 11 % | 88 = 2 % |
| M_WALK : pixels dedans | 10 | 105 | 1 035 |
| M_WALK : vides à gauche + cycle de sortie | 10 | 30 | 92 |
| M_R0, M_RE, M_FIN | 11 | 31 | 93 |
| M_FL : attente de l'ack (rafale précédente comprise) | 24 | 84 | 278 |
| M_FL : transfert (mots + latence de lecture) | 42 | 252 | 1 857 |
| M_FL : états de gestion | 64 | 224 | 720 |
| **M_FL total** | **130 = 52 %** | **560 = 69 %** | **2 855 = 69 %** |

Compte à partir du code : par ligne non vide `2 + (vides à gauche + n_px + 1) + FL`, avec n ≈ n_px/2 + 0,75 mots :
- **FL avec Z = 3n + 28** (ACTIVE à ACTIVE : lecture Z n+13, couleur n+7, Z écrit n+3, plus 5 cycles d'entrée) ;
- **FL sans Z = n + 8**. Le modèle « setup + Σ lignes » retrouve la simulation à 2,5 % près ; il sert aux gains ci-dessous.

**Le banc de débit ne voit jamais de pixel vide à gauche.** Même triangle en miroir (angle droit à droite, 1 081 px) [MESURE sim] :
+1 035 cycles de parcours à vide ; 5 299 (Z) et 3 254 (sans Z) contre 4 163 et 2 188, soit 15 et 25 Mpx/s au lieu de 18 et 35.
Triangles aléatoires : 1,2 à 1,3 pixel vide par pixel dessiné.

---

### V-1 : parcours en serpentin (zigzag), sans revenir au bord de la boîte
- Source : FCG4 p.165-166 (PDF 180-181) : boîte englobante et fonctions d'arête incrémentales ; FCG4 p.164 (PDF 179) renvoie à Pineda ;
  RTR3 p.22 (PDF 39) : « traversal ». Le serpentin lui-même n'est **pas** dans ces pages : c'est ma déduction (additions réversibles).
- Ce que dit le livre : les arêtes et attributs s'obtiennent par additions d'un pixel ou d'une ligne à la suivante.
- Ma déduction : garder `ec`/`ucur` d'une ligne à l'autre, descendre d'un pas, repartir dans l'autre sens.
- Où : `tri_gfx.v` M_R0 (l. 689), M_WALK (l. 695), M_RE (l. 747) ; registres `er0-2`, `urow0-5` **supprimés** ; `wslot` (l. 337).
- Spécification :
  - bit `dir` (0 = vers la droite) ; setup inchangé, qui écrit directement `ec`/`ucur` (mêmes valeurs qu'`er`/`urow`) ;
  - `lv = OR(~in_i & Ar_i>0)` (hors d'une arête gauche), `rv = OR(~in_i & Ar_i<0)`, `hv = OR(~in_i & Ar_i==0)` ;
  - phase RECUL (nouvelle ligne) : tant que `!hv`, pas « derrière » (`lv` si dir=0, `rv` si dir=1) et px pas à la borne
    d'entrée (pxmin / pxmax) : reculer d'un pixel sans émettre ;
  - phase AVANCE : émettre si `inside` ; finir la ligne si dehors après `seen`, ou si l'arête « devant » est violée
    (`rv` si dir=0, `lv` si dir=1), ou `hv`, ou borne de boîte atteinte ; sinon px ± 1 ;
  - fin de ligne : `ec += sb`, `ucur += gy`, `dir = ~dir`, px inchangé ;
  - un seul additionneur par registre : `ec <= ec ± (row ? sb : sa)`, `ucur <= ucur ± (row ? gy : gx)`, opérande choisi par
    une LUT4 (deux sources, `row`, `neg`) puis retenue d'entrée = `neg` ;
  - tampons indexés par l'adresse : `slot = (crow[7:0] + px[7:0]) mod 256` (lecture à partir de `xs[7:1]`, modulo 128) ;
    en sens inverse, `xs` et `pp` sont ceux du **dernier** pixel émis. La travée coupée à 254 reste valable.
- Gain [CALCUL, modèle Python du serpentin, boîte et sommets aléatoires] : cycles de parcours, côté 24 : 117 → 81 ; côté 75 :
  951 → 518 ; côté 200 : 6 550 → 3 178. Total par triangle avec Z (côté 75) : 2 606 → 2 197 (−16 %). Miroir 1 081 px : 5 356 → 4 386
  (−18 %), sans Z 3 286 → 2 316 (−30 %). Aucun gain sur le triangle du banc actuel. Avec V-3, c'est le parcours qui limite : gain plus fort.
- Coût [ESTIMATION] : **−400 à +250 cases**, −402 registres. On retire les additionneurs d'`er`/`urow` (114 + 288 ALU) et leurs
  multiplexeurs (repère Gowin, étape 8 : `u_tri` hors diviseurs = 2 404 LUT + 872 ALU) ; on ajoute 402 LUT d'opérande et ≈ 60-100 LUT de contrôle. Risque : que Gowin ne fusionne pas l'addition/soustraction.
- Bit exact : **oui**. Mêmes entiers, additions/soustractions exactes modulo 2^38 / 2^48. Vérifié [MESURE modèle] : 20 000 triangles
  avec découpage et échardes, ensembles de pixels identiques au parcours complet.
- Risques : timing (LUT d'opérande devant la retenue de 48 bits : enregistrer `row`/`neg`) ; lignes vides d'une écharde.
- Dépendances : facilite V-3 (indexation par adresse). Choisir seulement le sens par triangle ne vaut pas le coup : −20 % de vides.
- Test : `tb_gtri_maille` + `tb_gtri` inchangés (image mot pour mot), plus échardes, sommets hors écran, et le miroir en débit.

### V-2 : enchaîner les demandes SDRAM d'une travée
- Source : RTR3 p.847 (PDF 864) et p.853 (PDF 870) : masquer la latence mémoire en préparant les accès à l'avance.
- Ce que dit le livre : la latence coûte peu si d'autres travaux ou demandes sont en vol.
- Ma déduction : `M_FL` attend la fin complète d'une phase avant de préparer la suivante ; le contrôleur accepte pourtant la demande
  suivante pendant la rafale (en-tête de `sdram_gfx.v`).
- Où : M_FL (l. 715-745), F_XF → F_NEXT → F_END → F_INIT → F_PRE → F_REQ.
- Spécification : quand la phase tient en une rafale (`nw <= lcap`) : calculer l'adresse suivante pendant F_XF, lever `req` dès l'`ack`
  précédent. Lecture → écriture : compteur de réception séparé (`ridx == nw`), car `xc` sert aujourd'hui aux deux sens ; mémoriser
  la destination ZOLD/COLD de la lecture en vol ; changer `fph` (sélecteurs de `wdata`) à l'`ack` de l'écriture. Sinon chemin actuel.
- Gain [CALCUL] : ACTIVE à ACTIVE lecture n+13 → n+5, écriture n+7 → n+5, soit ≈ 10 cycles par travée avec Z (3n+28 → 3n+18).
  105 px : 835 → 695 (−17 %) ; 10 px : 255 → 215 (−16 %) ; 1 035 px : 4 222 → 3 772 (−11 %). Rien sans Z.
- Coût [ESTIMATION] : +60 à +120 cases ; 0 BSRAM, 0 DSP.
- Bit exact : oui (mêmes mots, mêmes masques). Risques : premier `wreq` (n+6) au cycle du dernier `rvalid` : la lecture de ZOLD[k]
  reste postérieure à son écriture, à prouver au banc ; rafale de priorité supérieure intercalée.
- Dépendances : **agent M** (latences, banques ouvertes) ; si le contrôleur change, refaire le calcul.
- Test : `tb_gtri720` (balayage + fenêtre) image exacte ; compteur de cycles par travée dans `tb_perf.v`.

### V-3 : double tampon de travée (parcourir la ligne suivante pendant les rafales)
- Source : RTR3 p.841 (PDF 858) : pipeline ; p.874 (PDF 891) : le Mali 200 a deux tampons de tuile, l'un se remplit pendant que
  l'autre part en mémoire ; p.699 (PDF 716) : chercher l'étage qui limite.
- Ce que dit le livre : des étages découplés par des tampons vont à la vitesse du plus lent, pas à la somme.
- Ma déduction : remplacer `parcours + FL` par `max(parcours, FL)`.
- Où : FSM `m` (l. 680-760) : M_FL devient une FSM à part ; `ME`/`MO` (l. 441).
- Spécification :
  - `ME`/`MO` passent de 128 à 256 mots, bit de poids fort = banque. **0 BSRAM en plus** (128 × 32 occupe déjà un bloc de 18 Kbit) ;
    `ZOLD`/`COLD` ne servent qu'à la FSM de vidage, inchangés ;
  - descripteur verrouillé au passage : `fa_c`, `fa_z` (22 b), `nw` (9 b), `eo`, `pp`, `ztest`, `zwr`, `tr` ≈ 60 bascules ;
  - le bit de banque voyage avec `p1_slot` → `p3_slot` ;
  - fin de travée : si la FSM de vidage est libre, permuter et continuer (M_RE/M_R0) ; sinon attendre ;
  - 2e étape (recouvrir le setup suivant) : `front_busy` (setup + parcours) distinct de `busy` ; l'interpréteur n'attend que
    `front_busy` avant un autre triangle, `busy` avant toute autre commande (`moteur_gfx.v` S_T2, l. 378).
- Gain [CALCUL, Z] : 105 px : 835 → 687 (−18 %) ; 1 035 px : 4 222 → 3 068 (−27 %) ; miroir : 5 356 → 3 259 (−39 %). Sans Z,
  1 035 px : 2 219 → 1 344 (−39 %). La 2e étape ajoute ≈ un vidage de dernière ligne (≈ 30-60 cycles) par petit triangle : non chiffré.
  **V-1 + V-2 + V-3** : 105 px 835 → 546 ; 1 035 px 4 222 → 2 626 ; aléatoires côté 8 / 24 / 75 : 241→183, 617→383, 2 606→1 344.
- Coût [ESTIMATION] : +200 à +350 cases, 0 BSRAM, 0 DSP.
- Bit exact : oui. Une seule FSM de vidage, dans l'ordre : aucune lecture de Z ne dépasse une écriture antérieure.
- Risques : `GFX_STAT` busy et `GFX_PIX` doivent attendre le vidage ; bits `st` à verrouiller par travée ; sélection du client 2.
- Test : suite existante + deux triangles superposés consécutifs (test Z entre eux) + un CLEAR juste après un triangle.

### V-4 : travée entièrement cachée : ne rien écrire
- Source : RTR3 p.851 (PDF 868), éq. 18.5 ; p.856-857 (PDF 873-874) : « Z-culling », « early-Z » ; p.716 (PDF 733).
- Ce que dit le livre : un fragment caché coûte la lecture de Z ; on économise en l'écartant le plus tôt possible.
- Ma déduction : ici la couleur est calculée au vol (gratuite) : un « early-Z » par pixel ne rapporte rien. En revanche une travée
  cachée fait aujourd'hui ses deux écritures, entièrement masquées.
- Où : phase de lecture Z de M_FL ; `ra` (l. 451), `pE`/`pO` (l. 470).
- Spécification : pendant la lecture, `ra = ridx` ; `rdata` passe par un registre ; un cycle après, `any |= (qE_z > zE_lu)&inE |
  (qO_z > zO_lu)&inO`. En fin de lecture, si `ztest & !any` : sauter couleur (et COLD) et Z. Comparateurs réutilisés par un multiplexeur.
- Gain [CALCUL] : travée cachée 3n+28 → ≈ n+13 (n = 16 : 76 → 29). Gain par image : **non chiffré** (dépend du recouvrement).
- Coût [ESTIMATION] : +70 à +100 cases.
- Bit exact : oui (`GFX_PIX` compte 0 dans les deux cas). Risque : alignement d'un cycle `ridx`/`qE`.
- Dépendances : avec V-2, ne lever la demande d'écriture qu'après le verdict (on reperd ≈ 6 cycles sur les travées visibles) : à arbitrer.
- Test : dessiner devant puis derrière ; même image, moins de rafales d'écriture comptées.

### V-5 : effacer le Z une image sur quatre (étiquette d'image dans le Z)
- Source : RTR3 p.854-855 (PDF 871-872), fig. 18.14 : effacement rapide par table de tuiles ; p.714 (PDF 731) : effacements inutiles.
- Ce que dit le livre : marquer des tuiles « effacées » au lieu d'écrire le tampon.
- Ma déduction : la table demanderait de compléter les blocs partiellement couverts (logique). Plus simple : 2 bits d'étiquette
  croissante en tête du Z ; les valeurs des images précédentes perdent toujours (1/z, test strict « plus grand »).
- Où : `zpix` (l. 344) ; `SET_STATE` étendu : [6] actif, [8:7] étiquette (`st` passe de 6 à 9 bits).
- Spécification : `zpix = actif ? {tag, clz(ucur0)[15:2]} : clz(ucur0)`. Logiciel : tag = 0,1,2,3 ; `CLEAR` Z seulement quand tag = 0.
- Gain [CALCUL] : CLEAR Z = 230 400 px / 123 Mpx/s = 1,87 ms ; économie moyenne 3/4 = 1,40 ms par image, soit 7 190 → ≈ 5 790 µs
  sur la démo 2 cubes (139 → ≈ 173 img/s).
- Coût [ESTIMATION] : +20 à +30 cases.
- Bit exact : **non** quand actif (Z sur 14 bits) sauf ajout au modèle ; bit [6] = 0 : identique. Risques : conflits de profondeur
  plus fréquents ; `zs >> 2 = 0` devient invisible sur fond effacé ; il faut redessiner sur le même plan Z.
- Test : 8 images avec objet qui recule : aucune trace de l'image précédente ; bit à 0 : suite inchangée.

### V-6 : transformer les sommets pendant le dessin (géométrie en parallèle)
- Source : RTR3 p.846 (PDF 863) : des FIFO entre géométrie et rasteriseur ; p.862 (PDF 879) : FIFO contre les attentes.
- Ce que dit le livre : les deux étages travaillent en même temps, découplés par une file.
- Ma déduction : `im1gfx_geo` est indépendant de `im1gfx_tri`, mais l'interpréteur reste en S_T2 pendant tout le dessin.
- Où : `moteur_gfx.v` S_FG (l. 323), S_G2 (l. 351), S_T2 (l. 378), `busy` (l. 190), `out_ready` (l. 214).
- Spécification : après `tri_go`, revenir à S_IDLE ; les codes 0x11-0x13 sont lus même si `tri_busy` ; tout autre en-tête attend
  `!tri_busy` **avant** d'être retiré de la FIFO ; 0x14 passe à la géométrie mais `out_ready = sh[S_G2] & ~tri_busy` (les sommets du
  triangle servent encore : `vc0` en ombrage plat) ; `busy |= tri_busy`.
- Gain [CALCUL] : jusqu'à 99 + 10 cycles masqués par VERTEX placé après un TRI. Maillage de triangles de 10 px (≈ 0,5 sommet par
  triangle, ≈ 300 cycles chacun) : ≈ 55 cycles, −18 % au mieux. **Nul** si le programme envoie tous les VERTEX avant les TRI.
- Coût [ESTIMATION] : +20 à +60 cases.
- Bit exact : oui (un VERTEX ne change pas le triangle déjà émis). Risque : oubli de `busy`, deux pilotes du client 2 (LOAD_TEX, CLEAR
  doivent attendre). Dépendance : se combine avec la 2e étape de V-3.
- Test : liste VERTEX/TRI entrelacée qui réécrit un sommet du triangle en cours ; image = modèle.

### V-7 : listes de commandes en SDRAM (`CALL`)
- Source : RTR3 p.850 (PDF 867) : tampons de sommets statiques en mémoire vidéo ; p.712 (PDF 729) : objets fixes non renvoyés.
- Ce que dit le livre : une géométrie qui ne change pas reste du côté de la carte.
- Ma déduction : le CPU écrit la liste une fois par la fenêtre 0xE000 puis n'envoie que `SET_MATRIX` + `CALL`.
- Où : `moteur_gfx.v` : lecture par l'exécuteur de rafales comme LOAD_TEX (S_LT0/1, l. 392) ; source de `fq` en S_FQ/S_FG.
- Spécification : code 0x17 `CALL` (base_h, base_l, nb de mots ≤ 65 535) ; tampon 64 mots × 32 (1 BSRAM) rempli par rafale quand vide
  et dessin terminé ; `fq` = demi-mot bas puis haut ; pas d'imbrication (CALL dans une liste = inconnu) ; `busy` tant que la liste dure.
- Gain [CALCUL] : maillage de 500 triangles / 250 sommets = 2 250 mots (1,2 ms de bus à 1,9 M mots/s) → 17 mots. Le bus plafonne à
  ≈ 31 700 mots par image à 60 Hz ≈ 7 000 triangles ; à ≈ 300 cycles par petit triangle la carte plafonne à ≈ 4 000 : le gain est
  surtout le **temps CPU** libéré.
- Coût [ESTIMATION] : +200 à +350 cases, 1 BSRAM.
- Bit exact : oui. Risques : liste modifiée par le CPU pendant sa lecture ; recharge en concurrence avec le vidage de V-3.
- Test : même scène par FIFO et par liste : SDRAM, `GFX_PIX`, `GFX_REJ` identiques.

### V-8 : bande et éventail (`TRI_SUITE`, 1 mot par triangle)
- Source : RTR3 p.548-550 (PDF 565-567), p.555 (PDF 572) ; FCG4 p.286 (PDF 301).
- Ce que dit le livre : une bande ou un éventail n'ajoute qu'un sommet par triangle ; un maillage indexé avec cache fait mieux encore.
- Ma déduction : le cache de 256 sommets transformés existe déjà ; seul le trafic de `TRI` (2 mots) peut baisser à 1.
- Où : `geo_gfx.v` S_IDLE (l. 232) ; `ti0-ti2` (l. 113) gardent le triangle précédent.
- Spécification : code libre, paramètre = i, aucun autre mot. Éventail : (ti0, ti1, ti2) ← (ti0, ti2, i). Bande : alterner
  (ti2, ti1, i) et (ti0, ti2, i) (orientation conservée), bit de parité remis à 0 par `TRI` ; puis S_CHK. Ajouter à `plen`, `known`, `is3d`.
- Gain [CALCUL] : grand maillage 4,5 → 3,5 mots par triangle (−22 %) ; sommets déjà chargés 2 → 1 ; cube (64 mots) : ≈ −9 %.
- Coût [ESTIMATION] : +50 à +80 cases.
- Bit exact : oui (même TRI_2D qu'un `TRI` aux mêmes indices). Risque : en plat, la couleur vient du 1er sommet de l'ordre ci-dessus.
- Test : bande de 20 triangles = 20 `TRI` équivalents.

---

## Budget et ordre conseillé
Libre : 13 478 − 13 118 (§13.3) = **360 cases** (la consigne dit 13 035, donc 443 : à trancher sur le dernier rapport de synthèse).
Ordre : V-5 → V-1 (peut libérer) → V-2 → V-3 → V-6 → V-4, une synthèse à chaque pas. Les hauts de fourchette additionnés dépassent
360 : V-7 et V-8 seulement si les diviseurs (agent A, 1 668 cases aujourd'hui) libèrent de la place.

## Idées écartées
- Plusieurs pixels par cycle : second jeu d'additionneurs et de chemin couleur ≥ 700 cases [ESTIMATION] ; avec Z c'est la SDRAM qui limite.
- Parcours par tuiles (RTR3 p.862) : sans cache ni Z hiérarchique, il découpe les travées et multiplie les rafales.
- Z hiérarchique zmin/zmax (p.854-857) : tenir la borne d'une tuile exige de la relire ou de la couvrir entière ; ≥ 400 cases [ESTIMATION].
- Compression du Z (p.855) : logique lourde, ne sert que les grands aplats. Cache de Z/couleur : un seul client, les tampons de travée suffisent.
- Plusieurs lignes par rafale : deux lignes sont distantes de 640 pixels ; un plan tuilé obligerait à refaire le balayage vidéo.
- Tuiles en BSRAM, 9d (p.871-875) : exige le tri des triangles par tuile (liste en SDRAM, setup refait par tuile) ; §15 : 1 000-1 800 LUT. Confirmé hors budget.
- Setup du triangle suivant pendant le parcours : les gradients vivent dans les registres des diviseurs ; il faudrait les doubler.
- Raccourcir le setup sans toucher aux diviseurs (couleurs avant z) : ≈ 6 cycles sur 88.
- Découpage au plan proche (FCG4 p.167-171, PDF 182-186) : il faut garder xe, ye, ze (+1 BSRAM), interpoler 5 attributs et projeter les
  nouveaux sommets ; 300-600 cases [ESTIMATION]. Contournement logiciel : subdiviser les grands sols.
- Élimination par boîte englobante (FCG4 p.179-180) : utile seulement avec V-7 (saut conditionnel dans la liste) ; un triangle hors écran coûte déjà peu.

## Erreurs et contradictions relevées
1. Débits du §25 et de l'en-tête de `tri_gfx.v` : « boîte ≈ 2 × pixels » laisse croire que la moitié vide est parcourue ; avec l'angle
   droit à gauche elle ne l'est pas. `COST_TRI_PIXEL = 2,2` par pixel de boîte ne décrit pas un triangle en miroir (voir §0).
2. §25.3 attribue la limite au parcours : M_FL fait 69 % des cycles des grands triangles avec Z, le parcours 27 %.
3. §7.3 : travée de 30 px = 66 cycles ; le RTL fait FL = 3·16 + 28 = 76, plus ≈ 33 de parcours ≈ 109.
4. Setup plat/Gouraud : 79/88 (en-tête §4, et ma simulation) contre « 81 / 90 » au §6 du même en-tête et dans `gfx_card.py`.

## Plus tard (134K)
Deux pixels par cycle ; rendu par tuiles en BSRAM avec tri des triangles en SDRAM et Z hiérarchique (RTR3 p.869-875, PDF 886-892) ;
découpage au plan proche matériel ; second jeu de registres de setup pour un vrai pipeline triangle.
