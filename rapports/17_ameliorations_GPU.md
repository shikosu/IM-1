# Rapport 17 — Améliorer la carte graphique : ce que disent les livres, et ce que ça donne sur ton GPU

> **Mise à jour du 22/12/2026** : les lots 1 à 6 sont réalisés (sauf A-3 et Q-7), et le résultat est synthétisé. Voir [`18_carte_graphique_v2.md`](18_carte_graphique_v2.md).

> Suite du rapport 16. Cinq sous-agents ont fouillé 12 livres de `Doc Comp science` et lu ton RTL ; leurs fiches complètes sont dans
> `17_annexes/`. Ce rapport est l'arbitrage : doublons fusionnés, conflits réglés, calculs importants refaits.
> **Statut : v0.2 — 21/12/2026. Aucun fichier de `gfx/` n'a été modifié.** Depuis la v0.1, A-1, A-6 et le diviseur A-2 seul ont été
> synthétisés avec Gowin (§4.1). L'estimation de A-1 était fausse ; le plan est recalculé avec les chiffres mesurés.
>
> Marques : ✅ vérifié ici (simulation de ton RTL ou calcul refait) ; **[CALCUL]** déduit d'un modèle ; **[ESTIMATION]** coût en cases non
> synthétisé ; **[GOWIN]** mesuré par synthèse et placement-routage ; **[À VÉRIFIER]** à confirmer avec Gowin ou sur la carte.

---

## 1. L'essentiel

1. **Ta logique n'est pas vraiment pleine.** On peut libérer environ **1 400 cases sans changer un seul pixel** : −365 à −529 avec des registres
   plus étroits [GOWIN], et environ −1 000 en remplaçant les 12 diviseurs (1 603 cases) par un seul (529 cases) [GOWIN, reste à brancher].
2. **Le vrai goulot est l'accès à la SDRAM, pas le calcul.** Pour un triangle de 990 pixels avec Z, 69 % des cycles sont dans les rafales,
   et seulement la moitié de ces cycles transporte des données ✅.
3. **Trois modifications de `tri_gfx.v` réduisent de 38 à 51 % le temps d'un grand triangle avec Z** [CALCUL], image identique.
4. **Les textures en perspective correcte redeviennent possibles**, parce que ton Z est déjà un 1/w : aucun gradient de plus à calculer.
5. **Un GPU programmable ne vaut pas le coup sur la 20K** : il prendrait la place de la géométrie câblée et serait plus lent (§9).

**À faire en premier** : remplacer `gfx/tri_gfx.v` par `17_annexes/verif_A/tri_etroit_dsp.v`, puis lancer ta suite de tests complète. C'est le lot 1 : il est
synthétisé, il tient le timing en 720p et en 480p, et il donne la même image dans mes essais.

---

## 2. Point de départ

### 2.1 Budget

| Ressource | Utilisé | Plafond | Libre | Source |
|---|---|---|---|---|
| Logique, 720p | 13 035 | 13 478 (65 %) | 443 | rapport 16, §28.1 |
| Logique, **480p** | **13 118** | 13 478 | **360** | rapport 16, §28.1 |
| BSRAM | 22 | 36 | 14 | §28.1 |
| Macros DSP | 15 | 24 | 9 | §28.1 |

Les deux bitstreams doivent passer : **la vraie limite est 360 cases**, celle du 480p.

### 2.2 Où est la logique (Gowin, étape 8, `build/syn8_720/.../gfx_720_syn_rsc.xml`)

| Module | LUT | ALU | Registres |
|---|---|---|---|
| `u_tri` sans les diviseurs | 2 404 | 872 | 1 429 |
| un diviseur 33 bits / 25 bits | 107 / 103 | 34 / 34 | 96 / 91 |
| `u_moteur` sans la géométrie | 1 856 | 1 107 | 1 656 |
| `u_geo` | 635 | 183 | 526 |
| `u_sdram` | 517 | 9 | 307 |

Depuis l'étape 9b il y a 12 diviseurs (6 + 6) : **1 603 cases** mesurées sur la version actuelle [GOWIN], soit 12 % de toute ta logique.

### 2.3 Où passent les cycles ✅

J'ai simulé tes `tri_gfx.v` et `sdram_gfx.v` sans modification (banc `17_annexes/verif_chef/tb_prof.v`, pas de balayage, ombrage plat, test et écriture Z).

| Triangle rectangle | Total | Setup | Parcours | dont pixels vides à gauche | Rafales | dont mots utiles |
|---|---|---|---|---|---|---|
| 10 px | 240 | 79 | 20 | 6 | 130 | 18 |
| 91 px, angle droit à gauche | 738 | 79 | 119 | 15 | 511 | 147 |
| 990 px, angle droit à gauche | 4 089 | 79 | 1 080 | 46 | **2 839 (69 %)** | 1 518 |
| 1 035 px, angle droit **à droite** | **5 309** | 79 | **2 070** | **990** | 3 069 | 1 653 |

Trois gaspillages apparaissent :

```
aujourd'hui, une ligne :  [parcours][lit Z .......][écrit couleur ...][écrit Z ...][parcours suivant] ...
                              ▲            ▲
                 rien d'autre ne tourne    ≈ 10 cycles de gestion par rafale

1. parcours et rafales ne se recouvrent jamais             → V-3
2. chaque rafale attend la fin complète de la précédente   → M-1
3. on repart toujours du bord gauche de la boîte           → V-1
```

---

## 3. Classement

Les sigles renvoient aux fiches : A = arithmétique, V = vitesse 3D, M = mémoire et 2D, Q = qualité, P = programmable.

| Rang | Idée | Gain | Cases [ESTIMATION] | BSRAM / DSP | Même image ? |
|---|---|---|---|---|---|
| 1 | **A-1 + A-6** largeurs justes, partages | libère de la place | **−365 (720p), −529 (480p)** [GOWIN] | 0 / 0 | oui ✅ |
| 2 | **A-2** un diviseur au lieu de 12 | place, setup −10 à −30 cycles | **≈ −1 000** (diviseur [GOWIN], raccord estimé) | +1 / +3 | oui ✅ (diviseur seul) |
| 3 | **M-1** rafales enchaînées | grands triangles −11 %, moyens −17 %, petits BLIT −30 % | +100 à +180 | 0 / 0 | oui |
| 4 | **V-3** double tampon de travée | avec M-1 : jusqu'à −38 % | +200 à +350 | 0 / 0 | oui |
| 5 | **V-1** parcours en serpentin | avec M-1 et V-3 : −51 % à droite | 0 à +300 | 0 / 0 | oui |
| 6 | **V-5** Z effacé 1 image sur 4 | 1,4 ms par image | +20 à +30 | 0 / 0 | non (Z sur 14 bits) |
| 7 | **M-4** LINE horizontale par rafale | ×10 sur ces lignes | +40 à +60 | 0 / 0 | oui |
| 8 | **Q-1** perspective correcte | jusqu'à 10 texels d'erreur en moins | +500 à +700 | +1 / +1 | nouveau mode |
| 9 | **Q-2** sommets texturés dans le cache | 5,5 mots par triangle au lieu de 19 | +100 à +180 | +1 / 0 | nouvelles commandes |
| 10 | **V-7** listes de commandes en SDRAM | petits objets ≈ ×2, CPU libéré | +200 à +350 | +1 / 0 | oui |
| 11 | **A-3** géométrie sur le diviseur A-2 | sommet 99 → ≈ 55 cycles | ≈ −50 | 0 / 0 | oui |
| 12 | **Q-4** faux bilinéaire par tramage | moins de gros carrés | +40 à +60 | 0 / 0 | nouveau mode |
| 13 | **Q-3** additif, 25 %, 75 % | lueurs, feu, fumée | +100 à +160 | 0 / 0 | nouveaux modes |
| 14 | **V-6** sommets pendant le dessin | jusqu'à −18 % (petits triangles) | +20 à +60 | 0 / 0 | oui |
| 15 | **Q-7** textures 4/8 bits à palette | 2 à 4 fois plus de texels | +100 à +180 | +1 / 0 | nouveaux formats |
| 16 | **M-2** SDRAM à 4 banques | encore ≈ −23 % après 3 à 5 | +200 à +350 | 0 / 0 | oui |

En réserve, détaillées dans les fiches : V-4 (travée cachée), V-8 (bandes), Q-5 (éclairage), Q-6 (réflexion), Q-8 (brouillard),
M-5 (image 8 bits), M-6 (BLIT agrandi), M-7 (texte rapide), P-8 (mélange configurable).

### 3.1 Vitesse cumulée [CALCUL]

Calcul refait indépendamment de l'agent, triangle rectangle avec Z, sans balayage. Le point de départ retrouve la simulation à 3 % près.

| Triangle | Aujourd'hui | + M-1 | + V-3 | + V-1 | + M-2 |
|---|---|---|---|---|---|
| ≈ 100 px, angle droit à gauche | 807 | 667 | 537 | 537 | 355 |
| ≈ 1 000 px, à gauche | 4 163 | 3 713 | **2 591 (−38 %)** | 2 591 | 2 006 |
| ≈ 1 000 px, à droite | 5 153 | 4 703 | 2 834 | **2 547 (−51 %)** | 1 962 |

Sur des triangles de forme aléatoire, l'agent V trouve ×1,3 (petits), ×1,6 (moyens) et ×1,9 (grands) avec M-1 + V-3 + V-1.
Le balayage de l'écran prend sa part en plus (≈ 10 % en 640×360 ×2) : attends-toi à un peu moins sur la vraie carte.

---

## 4. Plan par lots

Chaque lot se termine par une synthèse Gowin **720p et 480p** et la suite de tests complète.

### 4.1 Synthèses faites le 21 décembre [GOWIN]

Gowin EDA de ton Mac, mêmes options que `gfx/build_gfx.tcl` (`place_option 1`, `route_option 1`), sur des copies dans `build/syn17/`. Aucune violation de timing.
La référence redonne exactement les chiffres du rapport 16, §28.1 : la comparaison est donc valable.

| Version | Cases 720p | Cases 480p | DSP | Marge 720p / 480p |
|---|---|---|---|---|
| référence (`gfx/tri_gfx.v`) | 13 035 | 13 118 | 15 | +2,414 / +2,113 ns |
| A-1 seule (`tri_etroit.v`) | 13 030 | 13 121 | **3** | +3,170 / +2,211 ns |
| A-1 + A-6 (`tri_partage.v`) | 13 029 | 12 948 | **3** | +2,398 / +2,582 ns |
| **A-1 + A-6 + DSP forcés (`tri_etroit_dsp.v`)** | **12 670 (−365)** | **12 589 (−529)** | 15 | +2,076 / +0,990 ns |
| essai b : attributs laissés sur 48 bits | 12 863 | — | 15 | +0,637 ns |
| essai c : arêtes dans les DSP en plus | 12 694 | — | 22 | +0,207 ns ✗ |
| essai d : arêtes 33 bits et A-6, sans A-1 | 12 992 | — | 15 | +1,186 ns |
| diviseur A-2 seul (`rdiv.v`) | **529** | — | 3 | +4,747 ns (**114,7 MHz**) |

**Mon estimation de A-1 (−500 à −750 cases) était fausse.** Dans ta version, Gowin range les 12 additionneurs de 48 bits (`ucur0-5`, `urow0-5`) dans les `ALU54D` des DSP : ils
ne coûtaient donc déjà presque pas de logique. Rétrécis à 33 et 25 bits, il ne les met plus dans les DSP et les refait en logique (+280 ALU), ce qui annule le gain. L'attribut
`/* synthesis syn_dspstyle = "dsp" */` sur ces 12 registres le force à garder les DSP, et le gain apparaît.

**Leçon** : une estimation en LUT ne vaut rien si on ne regarde pas où l'outil range les opérateurs. À chaque synthèse, lire aussi la ligne DSP.

### 4.2 Budget recalculé

Point de départ de chaque lot : la plus grosse des deux versions. Plafond : 13 478.

| Lot | Contenu | Cases du lot | Total si tout va mal | Total si tout va bien |
|---|---|---|---|---|
| départ | — | — | 13 118 | 13 118 |
| **1. Libérer** | A-1, A-6, DSP forcés | **mesuré** | **12 670** | **12 670** |
| **2. Petits gains** | M-3, M-4, V-5, V-6 | +80 à +150 | 12 820 | 12 750 |
| **3. Diviseur** | A-2, puis A-3 | −994 à −1 094 | 11 826 | 11 656 |
| **4. Vitesse** | M-1, puis V-3, puis V-1 | +300 à +830 | 12 656 | 11 956 |
| **5. Perspective** | Q-2, puis Q-1 | +600 à +880 | **13 536** ⚠ | 12 556 |
| **6. Au choix** | Q-4, Q-3, V-7, Q-7 | +440 à +750 | 14 286 ✗ | 12 996 |
| **7. Si la place reste** | M-2, Q-5, M-5 à M-7 | — | ✗ | en partie |

Les lots 1 à 4 rentrent dans tous les cas. Dans le pire cas, le lot 5 dépasse de 58 cases : à décider avec les vrais chiffres du lot 4.
BSRAM ≈ 27/36. DSP : 15 + 3 (A-2) + 1 (Q-1) = 19/24. V-1 supprime `urow0-5` et rendrait 6 macros DSP, mais peu de logique : son estimation passe à 0 à +300 cases.

**Portes à respecter**

| Avant de… | il faut |
|---|---|
| continuer après le lot 1 | ✅ synthèse faite, tableau refait ; **reste ta suite de tests complète** |
| brancher A-2 | ✅ 529 cases, 114,7 MHz, table bien mise en BSRAM (1 bloc) |
| garder un lot | marge de setup ≥ +0,5 ns sur les deux bitstreams (règle du rapport 16, §13.2) |

---

## 5. Codes et bits réservés (à fixer une fois pour toutes)

Les agents avaient choisi les mêmes numéros pour des choses différentes. Voici l'attribution unique ; elle remplace celle des fiches.

**`SET_STATE`** (passe de 6 à 16 bits ; tous les nouveaux bits à 0 = comportement actuel)

| Bits | Rôle | Idée |
|---|---|---|
| [5:0] | inchangés | rapport 16 |
| [6] | texture en perspective correcte | Q-1 |
| [8:7] | mélange si [5] = 1 : 00 = 50 %, 01 = 25 %, 10 = 75 %, 11 = additif | Q-3 |
| [9] | faux bilinéaire | Q-4 |
| [10] | étiquette de Z active | V-5 |
| [12:11] | valeur de l'étiquette | V-5 |
| [13] | brouillard | Q-8 |
| [15:14] | réservés, à 0 | |

**Commandes** (« mots » = en-tête compris, comme au §10 du rapport 16)

| Code | Nom | Mots | Idée |
|---|---|---|---|
| 0x0A | `BLIT_SCALE` | 9 | M-6 |
| 0x0B | `TEXT` (longueur variable : exception à la règle du §10.1) | 6 + ⌈n/2⌉ | M-7 |
| 0x0C | `SET_PAL` (palette d'affichage) | 3 | M-5 |
| 0x17 | `CALL` | 4 | V-7 |
| 0x18 | `VERTEX_TEX` | 7 | Q-2 |
| 0x19 | `TRI3_TEX` | 2 | Q-2 |
| 0x1A / 0x1B | `SET_LIGHT` / `VERTEX_N` | 5 / 7 | Q-5 |
| 0x1C / 0x1D | `SET_TEX` / `LOAD_PAL` | 2 / 3 | Q-7 |
| 0x1E | `TRI_SUITE` (bande, éventail) | 1 | V-8 |

À chaque code ajouté : mettre à jour `plen` et `known` (`moteur_gfx.v:218-231`), le modèle `gfx_model.py`, et les bancs qui se servent d'un code
« inconnu » comme exemple (c'est déjà arrivé avec 0x15 et 0x16, rapport 16 §15.3).

---

## 6. Lots 1 et 3 : libérer de la logique

### A-1 — Largeurs justes

**Le livre.** En complément à 2, on peut calculer modulo 2^k en ignorant la retenue sortante : seul compte que le résultat final tienne
(Parhami, *Computer Arithmetic*, 2e éd., p. 29 et 31, PDF 50 et 52).

**Application.** Seuls les pixels **à l'intérieur** du triangle sont écrits. Leur valeur est une interpolation entre les 3 sommets, à une erreur
d'arrondi près. Les bits de poids fort ne servent donc jamais.

```
u(px, py) = u0·2^16 + ⌊(gx·X + gy·Y) / 16⌋       avec X = 16·px + 8 − x0, Y = 16·py + 8 − y0
gx = pente exacte − θ,  0 ≤ θ < 1  et  |X|, |Y| ≤ 65 535
⇒ erreur ≤ 2 × 65 535 / 16 + 1 ≈ 8 193  (en unités de 2^−16, soit 0,125)
⇒ z, u, v ∈ [−8 193 ; 2^32[  →  33 bits        R8, V8, B8 ∈ [−8 193 ; 2^24[  →  25 bits
E_i = 2 × l'aire d'un triangle contenu dans la boîte  ⇒  |E_i| ≤ 65 535² < 2^32  →  33 bits signés
```

| Registre (`tri_gfx.v`) | Aujourd'hui | Nouveau |
|---|---|---|
| `urow0/4/5`, `ucur0/4/5` (l. 273-274) | 48 | 33 |
| `urow1-3`, `ucur1-3` | 48 | 25 |
| `er0-2`, `ec0-2` (l. 275-276) | 38 | 33 |
| `acc` (l. 270) | 52 | 38 |
| `clz` (l. 227) | 2 comparaisons | `u[32] ? 0 : u[31:16]` |
| `clc` (l. 231) | 2 comparaisons | `u[24] ? 0 : u[23:16]` |

**Vérification** ✅. J'ai comparé cycle par cycle l'original et la version étroite, sur une cible 640×360, avec triangles aléatoires, sommets extrêmes,
textures et tous les modes : 200 triangles, **853 065 mots écrits, 0 écart**. L'agent en avait fait 3 500 sur une cible 64×64, 0 écart aussi.

**Synthèse** [GOWIN] : rétrécir ne suffit pas, il faut aussi garder les additionneurs dans les DSP (§4.1). Une déclaration par registre :

```verilog
reg [32:0] ucur0 /* synthesis syn_dspstyle = "dsp" */;     // idem ucur4, ucur5, urow0, urow4, urow5
reg [24:0] ucur1 /* synthesis syn_dspstyle = "dsp" */;     // idem ucur2, ucur3, urow1, urow2, urow3
```

La version complète, `tri_etroit_dsp.v`, contient A-1, A-6 et ces attributs. Même comparaison cycle par cycle : 853 065 mots, 0 écart ✅.

**Piège.** Les mutants de `gfx/mutants.py` qui visent ces lignes ne trouveront plus leur motif : à corriger, comme aux étapes 9 et 9e.

### A-6 — Partages simples

Un seul registre `rowoff = py × W` remplace `crow` et `zrow` ; l'adresse devient `fa = base + rx`, avec `rx <= rowoff + xs` en `F_ADDR`. L'addition `fsum`
disparaît si l'on part de `acc = {u0, 20'b0} + premier produit`. Code prêt : `tri_partage.v` (contient aussi A-1). Vérifié de la même façon ✅, 0 écart.
Idée du regroupement d'opérations : Parhami p. 491 (PDF 506).

### A-2 — Un seul diviseur exact à la place des 12

**Le livre.** Quand plusieurs divisions ont le même diviseur, on calcule une fois 1/D puis on multiplie (Parhami §16.3, p. 335-336, PDF 353-354). On peut
aussi sortir le quotient par gros chiffres quand 1/d est connu d'avance (Ercegovac & Lang, *Digital Arithmetic*, diapositives, ch. 5, diap. 36, PDF 210).

**Application.** Tes 12 gradients ont tous le même diviseur D. Mais une simple multiplication par 1/D ne serait pas exacte (le quotient peut
atteindre 2^52). La solution : sortir **4 chiffres de 13 bits** en gardant le reste exact à chaque fois.

```
s  = nombre de zéros en tête de D ;  Dn = D·2^s ∈ [2^31, 2^32[
R0 = table[Dn[30:21]] = ⌊2^27 / (1025 + i)⌋                   1 024 × 17 bits, 1 BSRAM
dh = (Dn >> 15) + 1 ;  E = 2^33 − dh·R0                        une itération de Newton-Raphson
R  = R0 + ((R0 · (E >> 6)) >> 27)                              par défaut, erreur relative ≤ 2^−15,3
Y  = (mag·2^20 + neg·(2^20 − 1)) · 2^s ;  r = Y >> 52          mag = neg ? ~N : N (comme aujourd'hui)
4 fois :
   q̂ = ((r >> 15) · R) >> 20                                   chiffre estimé
   d  = r·2^13 + (13 bits suivants de Y) − q̂·Dn
   si d ≥ Dn :  d −= Dn ;  q̂ += 1                              UNE correction suffit
   r  = d
q = les 37 bits de poids faible, complémentés si neg
```

**Pourquoi une seule correction suffit** : l'erreur sur un chiffre vaut au plus 0,319 < 1 (vérifié par l'agent pour les 65 536 valeurs de `dh`). Le
vrai chiffre est donc q̂ ou q̂ + 1.

**Organisation** : 4 étages (estimation, produit, soustraction, correction) formant un anneau, donc 4 divisions entrelacées.

| | Aujourd'hui | A-2 |
|---|---|---|
| Cases | 1 603 [GOWIN] | **529** [GOWIN] + 30-80 de raccord [ESTIMATION] |
| BSRAM / macros DSP | 0 / 0 | 1 / 3 [GOWIN] |
| 12 quotients | 53 cycles | 61 cycles depuis D, mais D est connu ≈ 7 cycles plus tôt |
| Setup | 79 à 96 | ≈ 30 / 15 / 10 cycles de moins (plat / Gouraud / texturé) [CALCUL] |

**Vérification** ✅. J'ai testé le prototype `rdiv.v` contre ma propre division exacte, avec D = 1, D = 2^k ± 1, D maximal et N négatifs :
**391 289 quotients, 0 erreur**.

**Branchement** (`tri_gfx.v`) : `den_start` à l'entrée de `M_BOX` ; `dnum`/`dneg` deviennent l'entrée du diviseur, avec un drapeau « numérateur en attente » ;
les quotients sortent dans l'ordre, un compteur choisit le registre `gx`/`gy` ; `ddone` devient `compteur ≥ 2·ou + 2`.

**Timing** [GOWIN] : seul, entre deux registres à décalage, il monte à **114,7 MHz** (marge +4,747 ns à 74,25 MHz, 11 niveaux de logique). Gowin utilise 4 MULT18X18 et
1 MULTADDALU18X18, et met la table en BSRAM. **Risque restant** : une fois placé dans une puce à 60 % pleine, il sera plus lent ; et il n'est pas encore branché dans `tri_gfx.v`.

**Repli sans risque** : 6 diviseurs utilisés deux fois. ≈ −830 cases, mais setup +53 cycles.

### A-3 — La géométrie sur ce même diviseur

Comme ⌊⌊n·2^20/ze⌋ / 2^20⌋ = ⌊n/ze⌋, `rdiv` sert sans modification : `mag = |xe·f|·16 + (ze >> 1)`, `den = ze`, quotient = `q[36:20]` ; pour zs, `mag = K` et zs = `q[36:4]`.
Si `(num >> 17) ≥ ze`, le sommet est hors format. Les trois divisions passent de 74 à 28 cycles, donc le sommet de 99 à ≈ 55. C'est sûr parce que
le moteur attend la fin de la géométrie avant un triangle (`S_G2`). **Attention : V-6 casse cette garantie** ; si tu fais les deux, il faut un arbitre.

---

## 7. Lots 2 et 4 : la vitesse

### M-1 — Enchaîner les rafales d'une travée (aussi trouvée par l'agent V, sigle V-2)

**Les livres.** Un contrôleur garde une file de demandes pour que les commandes s'enchaînent (Jacob, *Memory Systems*, §13.4.2, p. 513, PDF 548) ; la latence se
cache en préparant les accès à l'avance (*Real-Time Rendering* 3e éd., p. 847).

**Constat dans ton code.** Une travée de n mots coûte **3n + 28** cycles avec Z, alors que la SDRAM n'est occupée que 3n + 15. La différence part dans
`F_NEXT → F_END → F_INIT → F_PRE → F_REQ` (`tri_gfx.v:714-745`), pendant que ton contrôleur saurait déjà accepter la demande suivante.

**Spécification**
1. Calculer adresse et longueur de la phase suivante pendant `F_XF`, et lever `req` au cycle qui suit l'`ack` de la phase en cours.
2. Séparer `xc` en deux compteurs, lecture et écriture : le dernier `rvalid` et le premier `wreq` suivant peuvent tomber **au même cycle**, et
   `xc <= xc − 1` ne compterait qu'une fois.
3. Tirer `wsz`/`wsb` d'un registre « phase d'écriture » mis à jour à l'`ack`, pas de `fph` qui change trop tôt.
4. Ne basculer `wptr` et `lreg` qu'à la fin de la rafale en cours.
5. Travée coupée par une page (`nw > lcap`) : garder le chemin actuel.
6. Même principe dans `moteur_gfx.v` pour `BLIT` : préparer l'écriture pendant la lecture, et la ligne suivante pendant l'écriture.

**Gain** : 3n + 28 → ≈ 3n + 18. **Test** : `tb_gtri*` et `tb_g2d*` inchangés, plus un compteur de cycles par travée, avec n = 1 et une travée à cheval sur deux pages.

### V-3 — Double tampon de travée

**Le livre.** Le Mali 200 a deux tampons de tuile : l'un part en mémoire pendant que l'autre se remplit (*Real-Time Rendering*, p. 874).

```
sans :  [parcours 1][rafales 1        ][parcours 2][rafales 2        ]
avec :  [parcours 1][parcours 2]·······[parcours 3]
                    [rafales 1        ][rafales 2        ]            temps = max(parcours, rafales)
```

**Spécification**
- `ME` et `MO` passent de 128 à 256 mots, bit de poids fort = numéro de tampon. **0 BSRAM de plus** : un bloc de 18 Kbit contient 512 × 32.
- `M_FL` devient une seconde machine d'états, avec un descripteur verrouillé (≈ 60 bascules) : adresses couleur et Z, `nw`, `eo`, `pp`, `ztest`, `zwr`, `tr`.
- Le numéro de tampon voyage avec `p1_slot` → `p3_slot`.
- En fin de ligne : tampon libre → on échange et on continue ; sinon on attend.
- `busy` ne retombe qu'après la dernière rafale.

**Pourquoi l'image ne change pas** : une seule machine vide les tampons, dans l'ordre. Aucune lecture de Z ne peut doubler une écriture plus ancienne.

**Tests en plus** : deux triangles superposés à la suite (test Z entre eux) ; un `CLEAR` juste après un triangle.

### V-1 — Parcours en serpentin

**Le livre.** Les fonctions d'arête se mettent à jour par simple addition d'un pixel au suivant (*Fundamentals of Computer Graphics* 4e éd., p. 165-166, PDF 180-181).
Le serpentin n'est pas dans ces pages : c'est une déduction, puisqu'une addition se défait par une soustraction.

**Spécification**
- `ec` et `ucur` ne sont jamais rechargés : fin de ligne = `ec += 16·B`, `ucur += gy`, `dir = ~dir`, `px` inchangé.
- `er0-2` et `urow0-5` **disparaissent** (273 bits après A-1). A-5 devient donc inutile. `urow0-5` étant dans les DSP (§4.1), cela rend surtout 6 macros DSP.
- Hors de l'arête i du côté gauche si `~in_i & Ar_i > 0`, du côté droit si `~in_i & Ar_i < 0`.
- Début de ligne : tant que le pixel n'est pas « derrière » le segment ni au bord de la boîte, reculer sans écrire. Puis avancer et écrire ; s'arrêter dès que l'arête de devant est franchie.
- Tampons indexés par l'adresse du pixel (`crow + px` modulo 256) : une ligne parcourue de droite à gauche se range alors toute seule dans le bon ordre.
- Un seul additionneur par registre : opérande `±(ligne ? gy : gx)`, le signe servant aussi de retenue d'entrée.

**Gain** : nul si l'angle droit est à gauche, fort dans l'autre sens. **Risque** : si Gowin ne fusionne pas addition et soustraction, l'idée coûte jusqu'à
+300 cases. La synthétiser seule. L'agent a vérifié l'égalité des pixels sur 20 000 triangles dans un modèle Python, pas en Verilog.

### V-5 — N'effacer le Z qu'une image sur quatre

**Le livre.** Les GPU marquent des tuiles « effacées » au lieu d'écrire tout le tampon (*Real-Time Rendering*, p. 854-855). Version allégée ici :

```
zpix = SET_STATE[10] ? { étiquette[1:0], z[15:2] } : z
image 0 : CLEAR Z, étiquette 0     image 1 : étiquette 1     image 2 : étiquette 2     image 3 : étiquette 3     puis on recommence
```
Une étiquette plus récente gagne toujours, puisque ton test est « strictement plus grand ».

**Gain** [CALCUL] : 230 400 px / 123 Mpx/s = 1,87 ms par effacement, trois fois sur quatre → 1,40 ms par image en moyenne. Ta scène des 2 cubes passerait de
139 à ≈ 173 images/s (sans attendre l'écran).
**Prix** : Z sur 14 bits au lieu de 16, donc plus de conflits entre surfaces proches. À garder en option.

### M-4 — LINE horizontale redirigée vers FILL_RECT

En `S_LN0` (`moteur_gfx.v:450`) : si y0 = y1 et |x1 − x0| < 32 767, poser x = min(x0, x1), w = |x1 − x0| + 1, h = 1, puis aller en `S_FR0`.
Mesuré en simulation par l'agent : **3 883 → 378 cycles** pour 640 pixels. Idée tirée de ton RTL, pas d'un livre.

### V-6 — Transformer les sommets pendant le dessin

Après `tri_go`, l'interpréteur revient lire la FIFO : 0x11 à 0x13 s'exécutent même si `tri_busy` = 1 ; tout autre en-tête attend la fin du triangle **avant** d'être retiré.
Gain seulement si le programme alterne `VERTEX` et `TRI` ; nul s'il envoie tous les sommets d'abord. Principe : *Real-Time Rendering*, p. 846.

### M-3 — Déplacer le plan Z (0 case)

Mettre la base du Z à **0x080400** au lieu de 0x080200 : le Z est alors à deux banques de la couleur, et une travée à cheval sur deux pages ne provoque plus de conflit.
Ne sert qu'avec M-2, mais autant l'écrire dès maintenant dans tes programmes. Principe : *Memory Systems*, §13.3, p. 502 (PDF 537).

### M-2 — Contrôleur SDRAM à 4 banques (lot 7)

**Le livre.** Laisser une page ouverte ne rapporte que si on y revient souvent ; sinon il faut ouvrir la banque suivante **pendant** la rafale en cours
(*Memory Systems*, §13.2, p. 499-501, PDF 534-536, et §11.2, p. 437, PDF 472).

```
une travée avec Z, n = 4 mots :  z = Z, c = couleur ;  A = ACTIVE, R = READ, W = WRITE, T = BURST TERMINATE
cycle  0  1  2  3  4  5  6  7  8  9 10 11 12 13 14 15 16 17
CMD   Az  . Rz  . Ac  .  T  .  . Wc  .  .  . Wz  .  .  . Rz (travée suivante)
DQ     -  -  -  - z0 z1 z2 z3  - c0 c1 c2 c3 y0 y1 y2 y3  -          3n + 5 cycles au lieu de 3n + 28
```

Points durs : une ligne ouverte et trois compteurs (tRCD, tRAS, tRP) par banque ; lecture → écriture espacées de n + 3 ; `PRECHARGE ALL` avant chaque rafraîchissement ;
comparaison « même ligne ? » dans un registre, un cycle avant, pour le timing.

La fiche Etron EM638325 (Rev. 3.2, commande « Read ») lève le doute de l'agent pour la lecture : un READ ou un WRITE vers une autre banque
déjà active peut couper une rafale de lecture. Pour la coupure d'une rafale d'**écriture** en page entière : [À VÉRIFIER] dans la même fiche.

---

## 8. Lots 5 et 6 : la qualité d'image

### Q-1 — Textures en perspective correcte, à 1 pixel par cycle

**Le livre.** u/w, v/w et 1/w varient linéairement à l'écran ; on retrouve u en divisant l'un par l'autre à chaque pixel (*Real-Time Rendering*, §18.2, p. 838-840).

**L'astuce sur ta carte.** Ton z vaut K × 65 536 / ze : **c'est déjà 1/w**, et il est déjà interpolé. Il suffit d'interpoler U = u·z et V = v·z à la place de u et v, puis
de diviser par z avec une table et un multiplieur. Aucun attribut ni gradient de plus.

```
setup :  U_i = (u_i · z_i) >> 16 ;  V_i = (v_i · z_i) >> 16       interpolés comme u et v aujourd'hui
pixel :  Z = ucur0 borné à [65 536 ; 2^32 − 1] ;  e = position du premier 1 de Z (16 à 31)
         m  = (Z  << (31 − e))[30:21]                              10 bits
         Au = (Uq << (31 − e))[31:15], saturé à 2^17 − 1           17 bits (idem Av)
         T[m] = ⌊2^28 / (2049 + 2m)⌋                               1 024 × 17 bits, 1 BSRAM en ROM
         u_pix = min(65 535, (Au · T[m]) >> 17)
étages : bornes et e │ décaleurs │ lecture de T │ 2 multiplications   = 4 cycles de latence de plus
```

**Vérification** ✅. J'ai calculé 300 000 pixels aléatoires contre la valeur exacte : **écart maximal de 0,085 texel** (textures ≤ 64, ze ≤ 16·K). En affine, l'erreur
actuelle atteint 6,4 texels sur 64 pour un rapport de profondeur de 1,5, et 10,7 pour un rapport de 2.

**Conditions**
- **K < plus petit ze de la scène.** Sinon z sature à 65 535 et la perspective est fausse.
- Avec `TRI_TEX` envoyé directement par le CPU, z doit être proportionnel à 1/w.
- `M_FL` doit attendre que le pipeline soit vide : la marge actuelle est de 6 cycles, et on en ajoute 4 (inutile si V-3 gère déjà cette fin).

### Q-2 — Sommets texturés dans le cache

Aujourd'hui la géométrie ne produit que des `TRI_2D` : pour texturer un objet 3D, ton CPU doit projeter lui-même et envoyer 19 mots par triangle.
**Sans Q-2, Q-1 ne sert presque à rien.**

- Cache : 8 mots par sommet au lieu de 4 (xs, ys, zs, couleur, u, v, 2 libres) → 2 048 × 18, +1 BSRAM.
- `VERTEX_TEX` (p = n ; x y z c u v), `TRI3_TEX` (comme `TRI`). La géométrie émet 0x16 puis 18 mots, dans l'ordre que `txmap` attend déjà.
- Trafic : 2 + 7/2 = **5,5 mots par triangle** dans un maillage courant (un sommet pour deux triangles).

### Q-4 — Faux filtrage bilinéaire

On décale u et v d'une fraction de texel qui dépend de la position du pixel, avant le masque. En moyenne sur un carré 4×4, on obtient les poids du bilinéaire
(poids exacts : *Real-Time Rendering*, p. 158-159) en ne lisant qu'un texel.

```
ru = {px[0]^py[0], py[0]} ;  rv = {px[1]^py[1], py[1]}
u' = u_pix + 64·ru − 96 ;    v' = v_pix + 64·rv − 96
```
J'ai vérifié que les 16 couples sont tous différents ✅. **Défaut à prévoir** : rv reste constant dans chaque bloc 2×2, donc le grain sera plus visible en vertical. Rendu à juger
à l'écran ; le tramage est une déduction de l'agent, pas une recette du livre. Le vrai bilinéaire demande 9 multiplications par pixel : pour la 134K.

### Q-3 — Mélanges additif, 25 % et 75 %

Tu lis déjà la couleur de la cible depuis l'étape 9e. Il ne reste qu'à changer la fonction de sortie (`moy`, `tri_gfx.v:473`, et `wdata`, l. 619) :
```
01 : moy(moy(s,d), d)     10 : moy(moy(s,d), s)     11 : min(max, s + d) pour chaque composante
```
L'additif ne dépend pas de l'ordre de dessin, ce qui convient aux lueurs (*Real-Time Rendering*, p. 135-139). Même coût en cycles que 9e.
Risque : c'est un ancien chemin critique, prévoir un registre.

### V-7 — Listes de commandes en SDRAM (fusionnée avec P-4)

**Le livre.** La géométrie qui ne change pas reste dans la mémoire de la carte (*Real-Time Rendering*, p. 712 et 850).

Ton petit cube prend 66 µs sur la vraie carte, alors que le moteur n'a besoin que de ≈ 2 500 cycles, soit 34 µs : **le reste, c'est l'attente du bus**. Avec une liste, le CPU
n'envoie plus que `SET_MATRIX` + `CALL` = 17 mots au lieu de 77, d'où ≈ ×2 sur les petits objets [CALCUL].

- `CALL` : base_h, base_l, nombre de mots. Lecture par l'exécuteur de rafales, comme `LOAD_TEX`, dans un tampon de 64 × 32 bits (1 BSRAM).
- Le tampon ne se recharge que quand le triangle en cours est fini (un seul client SDRAM pour le moteur).
- Pas de `CALL` dans une liste ; `busy` = 1 tant que la liste n'est pas finie.
- J'ai préféré cette version à celle de l'agent P : elle relit **n'importe quelle** commande, sans cœur programmable.

### Q-7 — Textures à palette

En 4 bits par texel, tes 4 BSRAM contiennent une texture 128×128 ou seize 32×32, au lieu d'une seule 64×64. Il faut une palette de 256 × 16 (1 BSRAM), un étage de pipeline de plus et
`SET_TEX` pour choisir la texture sans la recharger. Les mipmaps par objet deviennent alors gratuits en logique. Compression à taux fixe : *Real-Time Rendering*, p. 174-175.

---

## 9. Le GPU programmable : verdict

**Sur la 20K, je te le déconseille.** Un cœur utile coûte 605 à 930 cases, peut-être 1 200. Il ne tient qu'à la place de `geo_gfx.v`, et :

| | Géométrie câblée | Cœur programmable |
|---|---|---|
| Un sommet | 99 cycles (≈ 55 avec A-3) | ≈ 132 cycles |
| BSRAM | 1 | ≈ 6 |
| Ce qu'on gagne | — | éclairage, découpage au plan proche |

Pour les **pixels**, c'est pire : tu as 74,25 M / (640 × 360 × 60) = **5,4 cycles par pixel d'écran**. Un petit programme de 10 instructions rendrait les grands triangles 3 à 5 fois
plus lents. C'est pour ça que les vrais GPU ont des centaines de voies en parallèle (Aamodt et al., *General-Purpose Graphics Processor Architecture*, ch. 3, p. 21).

**Si tu veux quand même le faire pour apprendre**, la fiche P contient une architecture complète, bonne base pour la 134K :

| Choix | Valeur | Pourquoi |
|---|---|---|
| Pipeline | 4 étages (lecture instruction, registres, calcul, écriture), 1 fil | le flux de commandes est ordonné, plusieurs fils n'aideraient pas |
| Instructions | 36 bits : `op[35:30] rd[29:23] ra[22:16] rb[15:9] imm[8:0]` | largeur d'une BSRAM |
| Registres | 2 copies en BSRAM | 2 lectures + 1 écriture par cycle |
| Dépendances | gérées par l'assembleur (`NOP`) | pas de logique de blocage |
| Calcul | 1 MULT18X18 + accumulateur, 1 diviseur | un `VERTEX` identique au bit près |

Le programme `VERTEX` complet est dans `17_annexes/fiches/P_programmable.md`, section P-2.

---

## 10. Erreurs trouvées dans le rapport 16 et le RTL

Aucune ne fausse une image. Mais elles induisent en erreur.

| Où | Ce qui est écrit | Ce qui est vrai |
|---|---|---|
| Rapport 16, §15.3, fiche d'essai, point 4 | le damier ne doit pas « nager », car u et v sont interpolés comme z | **Faux.** z est exact parce qu'il est en 1/w ; u et v ne le sont pas. Un damier incliné nagera : ce n'est pas une panne |
| Rapport 16, §25.3 | la limite des triangles, « c'est le parcours » | avec Z, ce sont les **rafales** : 69 % contre 26 % pour le parcours ✅ |
| Rapport 16, §25.3, et en-tête de `tri_gfx.v` | 18 Mpx/s avec Z | seulement si l'angle droit est à gauche ; en miroir, 1 035 px prennent 5 309 cycles, soit **14,5 Mpx/s** ✅. Ajouter ce cas au banc |
| Rapport 16, §15.5 | le `BLIT` perd ≈ 40 cycles par rafale | non : 7 511 cycles sans balayage, 12 089 à 12 741 avec un balayage 1280×720 ×1, qui prend ≈ 40 % de la SDRAM (simulation de l'agent M, non refaite) |
| Rapport 16, §7.2 | les deux lignes de SDRAM « peuvent rester ouvertes » | possible pour la puce, mais ton contrôleur n'ouvre qu'une banque à la fois |
| En-tête de `tri_gfx.v`, §1 | 8 diviseurs en parallèle | 12 depuis l'étape 9b |

---

## 11. Idées écartées

| Idée | Pourquoi |
|---|---|
| Tampon par tuiles en BSRAM (9d) | oblige à trier les triangles par tuile ; 1 000 à 1 800 cases |
| Z hiérarchique | ≥ 400 cases, et tenir à jour le minimum d'une tuile oblige à la relire |
| Plusieurs pixels par cycle | ≥ 700 cases, et la SDRAM ne suivrait pas |
| Image rangée en tuiles 8×8 | le balayage passerait de 10 à 22 % de la SDRAM, et la fenêtre 0xE000 et les `.F16` casseraient |
| Monter la fréquence | Fmax mesurée entre 79 et 90 MHz selon le placement ; plus de PLL libre pour la SDRAM seule |
| Anticrénelage MSAA 4× | ≈ 5,5 Mo sur 8, et la réduction seule prend ≈ 47 % d'une image |
| Cache de texture vers la SDRAM | ≈ 6 cycles de plus par pixel [ESTIMATION] |
| Sprites composés au balayage | `BLIT` suffit : 32×32 en ≈ 24 µs |
| CORDIC, SRT radix-4 partagé | ≈ 320 cycles pour 12 quotients |

---

## 12. Plus tard : la 134K

À ne pas commencer maintenant, comme tu l'as demandé. Dans l'ordre d'intérêt :
1. Vrai filtrage bilinéaire, puis cache de texture vers la mémoire externe.
2. Rendu par tuiles en BSRAM avec tri des triangles, ce qui rend le MSAA abordable (*Real-Time Rendering*, p. 869-875).
3. Deux pixels par cycle ou plus.
4. Cœur programmable à plusieurs fils, puis à plusieurs voies R/V/B : là, il devient intéressant.

---

## 13. Ce qui est prouvé et ce qui ne l'est pas

| Affirmation | Preuve |
|---|---|
| A-1 et A-6 donnent la même image | comparaison cycle par cycle, 640×360, 0 écart ✅ ; **ta suite de tests complète reste à lancer** |
| Le lot 1 libère 365 à 529 cases | synthèse et placement-routage Gowin, 720p et 480p ✅ ; pas essayé sur la carte |
| Le diviseur A-2 est exact | 391 289 quotients en Verilog ✅ ; 529 cases et 114,7 MHz seul [GOWIN] ; **pas encore branché** |
| Répartition des cycles | simulation de ton RTL ✅, sans balayage |
| Précision de Q-1 | 300 000 pixels, modèle Python ✅ ; pas de Verilog |
| Gains de M-1, V-3, V-1, M-2 | modèles de cycles, calcul refait ✅ ; **pas de Verilog** |
| Les autres coûts en cases | estimations, à prendre avec prudence : celle de A-1 s'est révélée fausse |

---

## 14. Sources

Pages imprimées, avec la page du PDF quand elle diffère. Pour *Real-Time Rendering*, ajouter 17 pour obtenir la page du PDF (scan passé à l'OCR). J'ai contrôlé
la plupart des pages citées ici.

| Livre | Utilisé pour |
|---|---|
| Akenine-Möller, Haines, Hoffman, *Real-Time Rendering*, 3e éd. | V-3, V-5, V-6, V-7, Q-1, Q-3, Q-4, Q-7 |
| Shirley, Marschner, *Fundamentals of Computer Graphics*, 4e éd. | V-1 |
| Jacob, Ng, Wang, *Memory Systems: Cache, DRAM, Disk* | M-1, M-2, M-3 |
| Parhami, *Computer Arithmetic*, 2e éd. | A-1, A-2, A-6 |
| Ercegovac, Lang, *Digital Arithmetic* (diapositives) | A-2 |
| Aamodt, Fung, Rogers, *General-Purpose Graphics Processor Architecture* | §9 |
| Hennessy, Patterson, *Computer Architecture*, 6e éd. | §9 (fiche P) |
| Gonzalez, Woods, *Digital Image Processing*, 4e éd. | M-5, M-6 (fiche M) |
| Falsafi, Wenisch, *A Primer on Hardware Prefetching* | M-1 (fiche M) |

Trois livres retenus au départ n'ont donné aucune idée retenue ici : *Sector Cache Design*, *Performance Analysis and Tuning for GPGPU* et *Programming Massively Parallel Processors*.

Fiche technique : Etron, *EM638325*, Rev. 3.2, https://etron.com/wp-content/uploads/2022/04/EM638325_Rev-3.2.pdf (Gowin ne nomme pas la puce ; c'est celle supposée au §2 du rapport 16).
