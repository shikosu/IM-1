# Fiche A — Arithmétique : libérer de la logique (tri_gfx.v, geo_gfx.v)

Base des gains : synthèse Gowin par module (`GOWIN_PAR_MODULE.md`). Yosys 0.33 ne sert qu'aux rapports avant/après
(compte LUT2-4 + ALU ; sur le diviseur 33 bits il donne 141, exactement Gowin). **Rien n'est synthétisé chez Gowin, aucun timing n'est mesuré.**
Vérifications dans `fiches/verif_A/` (voir LISEZMOI.txt).

## Bilan

| Idée | Cases (− = libère) | Autres coûts | Cycles | Bit exact | Niveau de preuve |
|---|---|---|---|---|---|
| A-1 largeurs justes | **−500 à −750** | −276 bascules | 0 | oui | preuve + lockstep RTL |
| A-2 diviseur partagé | **−900 à −1 100** | +5 MULT18, +1 BSRAM | setup −10 à −35 | oui | preuve + RTL prototype |
| A-3 géométrie sur A-2 | ≈ −50 | 0 | sommet ≈ −45 | oui | modèle (1 M sommets) |
| A-5 lignes en anneau | ≈ −180 | 0 | +2 par ligne | oui | Yosys sur maquette |
| A-6 partages | ≈ −40 à −60 | 0 | 0 | oui | lockstep RTL |

Total ≈ **−1 900 cases** (fourchette −1 650 à −2 100) [ESTIMATION] : 13 035 → ≈ 11 100 (≈ 54 %), soit ≈ 2 350 cases libres
sous le plafond au lieu de 440. Les gains s'additionnent (registres et opérateurs différents).

## Les 12 diviseurs aujourd'hui (tri_gfx.v l.83-119, l.294-299)

| Un diviseur | Numérateur/quotient | Reste | Compteur + 3 drapeaux | Bascules | Additionneur | Cases Gowin |
|---|---|---|---|---|---|---|
| NM = 33 (z, u, v : 6) | 53 | 33 | 10 | 96 | 35 bits (34 ALU) + 107 LUT | 141 |
| NM = 25 (R, V, B : 6) | 48 | 33 | 10 | 91 | 35 bits (34 ALU) + 103 LUT | 137 |
| **Total 12** | | | | **1 122** | | **1 668** |

Les LUT sont les deux multiplexeurs : reste restauré (33 bits) et numérateur chargé/décalé (48-53 bits).

### Comparaison des remplaçants (question 1)

| Option | Cycles de division (12 quotients) | Cases | BSRAM / MULT18 | Erreur maximale |
|---|---|---|---|---|
| actuel | 53 | 1 668 | 0 / 0 | 0 |
| (a) **1/D court + 4 chiffres de 13 bits** (A-2) | 61 depuis `den_start`, ≈ 54 depuis le 1er numérateur | 525-700 | 1 / 5 | **0** (prouvé) |
| (b) Newton-Raphson seul, table d'amorce | 2-3 itérations + 12 produits larges | non chiffré | 1 / ≥ 6 | non nulle sauf réciproque ≥ 52 bits (1) |
| (c) radix-4 / SRT partagé, 1 unité | ≈ 26 itérations × 12 ≈ 320 | ≈ 200 par unité | 0 / 0 | 0 |
| (d) 6 diviseurs en 2 passes / 4 en 3 passes | 106 / 159 | −830 / −1 110 (brut) | 0 / 0 | 0 |

(1) |Q̂ − Q| ≤ Q·δ + 1, avec Q < 2^52 et δ l'erreur relative de la réciproque : garantir ±1 demande δ < 2^-52.
(c) : DASLIDES, diap. 39 ch. 5 (PDF p. 213) : la base 4 n'accélère que d'environ 1,5 fois la base 2 ; trop lent à une unité.
(d) est le repli sans risque : émettre la 2e passe quand la 1re finit ; TRI_TEX 96 → ≈ 150 cycles (triangle de 10 px avec Z : ≈ +22 %).

---

## A-1 : largeurs justes pour les attributs, les arêtes et l'origine

- Source : PARHAMI, Computer Arithmetic, p. 29 et 31 (PDF p. 50 et 52), §2.3-2.4.
- Le livre dit : en complément, on additionne modulo M sans regarder les signes ; modulo 2^k on ignore la retenue sortante.
- Je déduis (preuve) : seuls les pixels DEDANS sont écrits (`wk_we`, l.419) ; il suffit que leur valeur soit juste.
  - u(px,py) = u0·2^16 + ⌊(gx·X + gy·Y)/16⌋, X = 16·px+8−x0 (identité exacte, car i·gx = gx·16i/16).
  - gx = gradient exact − θ, 0 ≤ θ < 1. Dedans, |X|, |Y| ≤ 65 535, donc l'écart à l'interpolation exacte est ≤ 8 193 (en 2^-16).
  - L'interpolation exacte est entre les valeurs des sommets. Donc u ∈ [−8 193, 2^32) pour z, u, v ; [−8 193, 2^24) pour R, V, B.
  - **z, u, v : 33 bits ; R8, V8, B8 : 25 bits** (au lieu de 48). Saturation : `clz = u[32] ? 0 : u[31:16]`, `clc = u[24] ? 0 : u[23:16]`
    (le débordement haut est impossible). Le résultat ne dépend pas du fait que gx dépasse 48 bits (tout est modulaire).
  - **E_i : 33 bits signés** (au lieu de 38) : E_i = 2 × aire d'un triangle inscrit dans la boîte des sommets, donc |E_i| ≤ 65 535² < 2^32.
  - **D < 2^32** (32 bits, pas 33) ; |N| < 2^32 (z, u, v), < 2^24 (couleurs).
  - **acc : 38 bits** au lieu de 52 (o mod 2^33 demande P mod 2^37). Gradients à stocker : 37 bits (z,u,v), 29 (couleurs),
    dont 33/25 servent au parcours.
- Branchement : l.270 (`acc`), l.273-276 (`urow`, `ucur`, `er`, `ec`), l.227-234 (`clz`, `clc`), l.545 (`fsum`), comparaisons `38'sd0`.
  La copie prête est `verif_A/tri_etroit.v` (mêmes noms de modules).
- Gain : Yosys avant/après sur u_tri : LUT2-4 5 138 → 4 653, ALU 2 559 → 2 233, bascules 3 520 → 3 244 (−811 cases Yosys).
  Ramené à Gowin : **−500 à −750** [ESTIMATION] (les ALU, −326, se transposent presque 1 pour 1 ; les LUT moins sûrement).
- Coût : aucun. Effet probable favorable sur le timing (retenues plus courtes).
- Bit exact : oui. Lockstep original/étroit (`tb_eq.v`, cible 64×64, 6 modes aléatoires, texture chargée) : 0 écart sur
  2 000 puis 1 500 triangles (dont sommets extrêmes, aiguilles, sommets au centre d'un pixel). Mutants E 32 bits et z 32 bits : détectés.
- Risques : des mutants de `gfx/mutants.py` qui visent ces lignes ne trouveront plus leur motif.
- Test : `run_gfx_tests.sh` complet avec `tri_etroit.v` à la place de `tri_gfx.v`, puis synthèse Gowin.

## A-2 : un seul diviseur exact (réciproque courte + 4 chiffres de 13 bits, 4 quotients entrelacés)

- Sources : PARHAMI p. 335-336 (PDF p. 353-354) §16.3 : plusieurs divisions par le même d = une réciproque puis des
  multiplications. PARHAMI p. 337-339 (PDF p. 355-357) §16.4 : amorce par table, facteurs tronqués. PARHAMI p. 312
  (PDF p. 330) §15.1 et DASLIDES diap. 36-37 ch. 5 (PDF p. 210-211) : très grande base avec 1/d calculé d'avance.
- Je déduis : arrondir la réciproque par défaut et garder le reste exact donne ⌊N·2^20/D⌋ avec **une seule correction par chiffre**.
  Une multiplication N × (1/D) directe ne suffit pas (quotient jusqu'à 2^52 quand D = 1).
- Spécification (RTL complet : `verif_A/rdiv.v`, module `im1gfx_rdiv`) :
  - Normalisation : s = lzc(D), Dn = D·2^s ∈ [2^31, 2^32).
  - Table (1 BSRAM, 1 024 × 17) : R0 = ⌊2^27/(1025+i)⌋, i = Dn[30:21].
  - Newton-Raphson une fois : dh = (Dn>>15)+1 ; E = 2^33 − dh·R0 ; R = R0 + ((R0·(E>>6))>>27). R ≤ 2^48/Dn, erreur relative ≤ 2^-15,3.
  - neg = N<0 ; mag = neg ? ~N : N (comme aujourd'hui) ; Y = (mag·2^20 + neg·(2^20−1))·2^s ; r = Y>>52 (< Dn).
  - 4 fois : b = 13 bits suivants de Y ; q̂ = ((r>>15)·R)>>20 ; d = r·2^13 + b − q̂·Dn ; si d ≥ Dn : d −= Dn, q̂ += 1 ; r = d.
  - q = quotient (complémenté si neg), **37 bits de poids faible** (suffisants d'après A-1).
  - Étages : produit q̂ → 2 produits q̂×Dn → soustraction → correction. Anneau de 4 contextes, 16 cycles par quotient.
  - Décalage par s : 2 MULT18X18 (× 2^s) puis un multiplexeur 16 positions ; pas de décaleur à barillet en LUT.
- Preuve de la borne : erreur d'un chiffre = w/Dn − (r>>15)·R/2^20 < **0,319** < 1, vérifiée pour les 65 536 valeurs de dh
  (`rdiv_model.prove`) ; donc q̂ réel ∈ {q−1, q}.
- Vérification : modèle bit à bit = `(N<<20)//D` sur 3 000 000 cas aléatoires + 1 360 cas limites (D = 1, puissances de 2,
  D = 65 535², 2^32−1, N = 0, ±1, négatifs, N à ±1 d'un multiple de D). RTL sous iverilog : 240 096 quotients, 0 erreur.
- Cycles mesurés en simulation, de `den_start` au dernier quotient : **28 (2 ou 3 quot.), 45 (8), 61 (12)**. D est connu ≈ 7 cycles
  avant le 1er numérateur. Contre l'actuel : dernier quotient ≈ 37 cycles plus tôt (plat), ≈ 19 (Gouraud), ≈ 13 (TRI_TEX).
  Setup gagné : ≈ 30 / 15 / 10 cycles [ESTIMATION, non intégré : les origines restent en série].
- Branchement dans tri : `den_start` à l'entrée de M_BOX (D déjà positif) ; `dnum[31:0]`/`dneg` (l.286, TK_N l.591) = `mag`/`neg`,
  avec un drapeau « dnum plein » : n'émettre le numérateur suivant que quand le précédent est accepté. Les quotients sortent
  dans l'ordre : un compteur donne l'enable du registre gx_u/gy_u visé. `ddone` (l.676) devient « compteur ≥ 2·ou + 2 ».
  Les blocs `dv[0..11]` (l.294-299) disparaissent.
- Gain : 1 668 − (525 à 700 pour rdiv) − (30 à 80 de raccord) = **−890 à −1 110** [ESTIMATION]. Yosys sur rdiv : LUT2-4 382,
  ALU 142, 690 bascules, 1 SPX9 (multiplieurs en boîtes noires). Bascules : 690 + ≈ 400 de registres de gradients ≈ les 1 122 d'avant.
- Coût : +5 MULT18X18 (2,5 macros : 15 → 17,5/24), +1 BSRAM.
- Bit exact : oui.
- Risques : **timing non mesuré**. Chemins suspects : lzc → 2^s (1 cycle), E (34 bits) → multiplexeur → DSP, produits → 2
  additions en série → `d3`. Remède : 1 ou 2 registres dans la préparation (+2 cycles, sans effet visible) ; couper la soustraction.
  `den_start` interdit pendant une division.
- Test : `tb_rdiv.v` ; après intégration, lockstep contre tri_gfx.v sur la suite de commandes (cycles différents : comparer la
  mémoire finale, pas les signaux), puis `run_gfx_tests.sh`. Sonde utile : triangle aiguille avec D = 1.

## A-3 : la géométrie sur le même diviseur (ou un pré-test, si A-2 n'est pas fait)

- Source : PARHAMI p. 335 (PDF p. 353) §16.3 (réciproque réutilisée) ; p. 321 (PDF p. 339) §15.5.
- Aujourd'hui (geo_gfx.v l.168-174, l.293-312) : 29 + 29 + 16 = 74 cycles de division sur les 99 d'un sommet.
- Je déduis : ⌊⌊n·2^20/ze⌋/2^20⌋ = ⌊n/ze⌋, donc `rdiv` sert **sans modification** :
  - qx, qy : mag = num (|xe·f|·16 + (ze>>1), inchangé), den = ze. Si (num>>17) ≥ ze → hors format ; sinon q = q_rdiv[36:20].
  - zs : mag = K, et zs = q_rdiv[36:4] si K < ze (sinon 65 535, inchangé).
  - 3 quotients sur une réciproque : 28 cycles (mesuré) au lieu de 74 → sommet ≈ 99 → ≈ 55.
- Sûr car le moteur attend la fin de la géométrie avant tout triangle (moteur_gfx.v l.351-362, S_G2) : jamais deux clients.
- Variante locale sans A-2 : si (num>>16) ≥ ze → hors format (car q ≥ 65 536 et cx sur 16 bits signés) ; sinon reste initial
  = num>>16 et 16 pas seulement. 99 → ≈ 73 cycles, `nq` 29 → 16 bits, quelques dizaines de cases.
- Gain en cases (avec A-2) : supprime `dr`, `nq`, `dcnt`, le soustracteur, ajoute 2 multiplexeurs d'entrée : **≈ −50** [ESTIMATION].
- Bit exact : oui (l'arrondi au plus proche est dans `num`, pas touché). xs, ys d'un sommet hors format ne sont jamais relus.
- Vérification : `geo_check.py`, 1 003 360 sommets (×2 signes), dont frontières du format et ze = 1 : les deux variantes égales au §11.1.
- Test : bancs de l'étape 7 (`tb_ggeo*`) + les cas frontière q = 65 535, 65 536, 131 071.

## A-4 : la même réciproque pour la correction de perspective (agent Q)

- Source : DASLIDES diap. 2 et 12 ch. 7 (PDF p. 252 et 262) : Newton-Raphson, amorce par table.
- Offre : `rdiv` calcule (s, R) avec 1/D ≈ R·2^(s−48), erreur relative ≤ 2^-15,3, par défaut, en ≈ 7 cycles, D sur 32 bits.
  Il suffit de sortir `s`, `R`, `ready` (0 LUT de calcul en plus ; ≈ 10 LUT d'arbitrage).
- Limite : une seule réciproque tous les ≈ 7 cycles et interdite pendant les 4 chiffres (multiplieur A commun). Pour une
  réciproque PAR TRAVÉE c'est suffisant ; par pixel, non (il faudrait une unité en pipeline à part).
- Bit exact : sans objet tant que Q n'a pas fixé ses règles (le modèle devra reproduire table + NR, pas une division exacte).

## A-5 : mise à jour de ligne avec un additionneur par largeur (anneaux)

- Source : DASLIDES diap. 35 ch. 3 (PDF p. 119) : addition multi-opérande partiellement combinatoire, réutilisée par tours.
- Je déduis : M_RE (l.747-755) fait 9 additions en 1 cycle, une fois par LIGNE. Avec `urow`, `gy`, `er`, `16·B` en anneaux de 3,
  3 cycles suffisent avec 3 additionneurs (33, 25, 33 bits). Les bascules voisines se chargent sans LUT.
- Gain : maquette Yosys (`urow` + `er`) : ALU 273 → 91, LUT2-4 181 → 173 : **≈ −180** [ESTIMATION].
- Coût : +2 cycles par ligne (triangle 10 px, ≈ 5 lignes : ≈ +10 cycles sur 144-240, soit 4 à 7 %). Masquables en faisant la
  rotation pendant le parcours suivant (contrôle en plus). Les origines et `fsum` se chargent aussi par l'anneau.
- Bit exact : oui. À faire en dernier : le plus de recâblage pour le moins de gain.
- Test : lockstep impossible (cycles) → mémoire finale identique sur la suite ; triangles de 1 pixel de haut et de large.

## A-6 : partages simples (une seule adresse de ligne ; u0 dans l'accumulateur)

- Source : PARHAMI p. 491 (PDF p. 506) §23.6 : fusionner des opérations au lieu d'enchaîner des opérateurs.
- `crow`, `zrow` (l.277, l.590, l.754) → un seul `rowoff` = py·W ; `rx <= rowoff + xs` en F_ADDR ; `fa = base + rx` (l.490) ;
  `par = tb[0] ^ rowoff[0] ^ px[0]`. (tb et zb sont stables : le moteur attend `tri_busy`.)
- `fsum` (l.545) supprimé : au 1er produit partiel, acc = {u0, 20'b0} + produit ; puis `urow <= acc[36:4]`
  (⌊(u0·2^20 + P)/16⌋ = u0·2^16 + ⌊P/16⌋). `u0sel` est choisi un cycle plus tôt (tg1 au lieu de tg2).
- Gain : Yosys, en plus de A-1 : −55 cases ; **−40 à −60** [ESTIMATION]. Bit exact : oui, lockstep 0 écart (`tri_partage.v`,
  2 000 + 1 500 triangles). Aucun cycle en plus. Risque : chemin `tg2` → décalage → addition 38 bits (à synthétiser).

## Ordre de remplacement proposé

| Étape | Quoi | À confirmer AVANT de continuer | Libéré (cumul) |
|---|---|---|---|
| 1 | A-1 (`tri_etroit.v`) | synthèse Gowin + suite complète : donne le vrai facteur Yosys → Gowin | ≈ 600 |
| 2 | A-6 (`tri_partage.v`) | marge de setup | ≈ 650 |
| 3 | A-2 | **d'abord `rdiv.v` seul dans gw_sh** (cases, Fmax ≥ 85 MHz visés, inférence des DSP et de la table) | ≈ 1 650 |
| 4 | A-3 | bancs géométrie | ≈ 1 700 |
| 5 | A-5 (si la place manque encore) | cycles par ligne sur carte | ≈ 1 900 |

## Erreurs et imprécisions relevées (aucun bug de calcul trouvé)

- En-tête de tri_gfx.v §1 : « 8 diviseurs EN PARALLÈLE » ; il y en a 12 depuis 9b. §4 (setup 79/88) et §5 (logique 51 %) datent de l'étape 6.
- En-tête §2 et rapport : |D| < 2^33, |E_i| < 2^34, |N| < 2^33. Vraies mais lâches : D, |E_i|, |N| < 2^32 (voir A-1).

## Idées écartées

- Newton-Raphson seul jusqu'au quotient : pas bit exact sans réciproque ≥ 52 bits.
- SRT radix-4 partagé : ≈ 320 cycles à une unité, contre 53.
- CORDIC pour diviser (DASLIDES ch. 11) : 1 bit par itération, rien de mieux que la division actuelle.
- Table 1/x sans itération : 10 bits de précision seulement → 7 chiffres de 8 bits, ≈ 84 cycles pour 12 quotients.
- Attributs dans les ALU54 : 6 ALU54 = 6 des ≈ 6 macros restant après A-2 ; chargement/accumulation à vérifier (UG287 non lu).
  Regrouper 2 attributs par ALU54 est faux (les retenues de l'un débordent dans l'autre).
- Comparateurs de boîte en série (≈ 6 comparateurs → 1) : ≈ 100 cases au mieux pour +3 cycles ; à garder en réserve.
- Multiplieur de crow/zrow : déjà partagé (`ma·mb`, TK_ROW), rien à gagner.

## Plus tard (134K)

- 12 quotients en 12 cycles : `rdiv` déroulé (4 étages de chiffres en série), DSP abondants.
- Réciproque en pipeline, une par pixel, pour la perspective exacte.
