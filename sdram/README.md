# sdram/ — Jalon M3 : contrôleur SDRAM de la Tang Nano 20K, testé tout seul

Ce dossier contient le contrôleur de la SDRAM intégrée du GW2AR-18, son modèle de simulation,
et un **bitstream de test séparé** (l'IM-1 n'est pas touché ; `im1_ref.v` n'est modifié nulle part).
L'intégration dans l'IM-1 est la phase **M5**, après validation sur la carte.

**État** : ✅ validé en **simulation** (§4) et **sur la carte** (§5).

## 1. Les fichiers

| Fichier | Rôle | Va dans Gowin ? |
|---|---|---|
| `sdram_ctrl.v` | contrôleur `im1r_sdram` (le vrai livrable, repris tel quel en M5) | oui |
| `sdt_selftest.v` | auto-test : calibration, balayages, rétention, sortie UART + LEDs | oui |
| `sdt_top.v` | sommet du bitstream de test (PLL 126 MHz → ÷5 = 25,2 MHz, reset, bus SDRAM bidirectionnel) | oui |
| `sdt_test.cst` | broches : horloge, bouton S1, 6 LEDs, UART (aucune broche SDRAM : ports « magiques ») | oui |
| `sdt_test.gprj` | projet Gowin prêt à ouvrir (GW2AR-18C) | oui |
| `sdram_model.v` | modèle de la puce EM638325 **avec contrôle des délais** | non (simulation) |
| `sim_stubs.v` | fausses PLL/CLKDIV pour simuler `sdt_top` | non (simulation) |
| `tb_sdram_ref.v`, `tb_sdt_ref.v`, `mutants.py`, `run_sdram_tests.sh` | bancs et script de test | non |

## 2. Construire et charger le bitstream de test (sur le Mac)

1. Gowin EDA → *File ▸ Open Project* → `sdram/sdt_test.gprj`.
2. *Process ▸ Synthesize*, *Place & Route*. Si Gowin avertit à propos de l'horloge `O_sdram_clk`
   (obtenue en **inversant** `clk_pix` par de la logique), c'est attendu ; voir §6 si les lectures sont fausses.
3. Charger avec **SRAM Program** (pas la flash : on ne remplace pas le bitstream de l'IM-1 tant que ce n'est pas utile).
4. Terminal : `screen /dev/cu.usbmodemXXXX 115200` (le nom exact : `ls /dev/cu.usb*`).
   Quitter `screen` : `Ctrl-A` puis `K`, puis `y`.

## 3. Lire les résultats

### LEDs (allumée = vrai)
| LED | Sens |
|---|---|
| 0 | initialisation de la SDRAM terminée |
| 1 | clignote : un balayage (8 Mo) vient de finir |
| 2 | **erreur** détectée (reste allumée) |
| 3 | attente de rétention en cours (motif écrit, on attend avant de relire) |
| 4 | au moins un passage complet sans erreur |
| 5 | calibration de lecture réussie |

Bouton **S1** = remise à zéro.

### Ligne UART (67 caractères, après chaque balayage)
```
SDRAM V1 P=0001 E=0000 A=000000 X=0000 G=0000 R=07-09 W=06-08 D=0
```
| Champ | Sens |
|---|---|
| `CA / F1 / V1 / F2 / V2 / F3 / V3` | CA = calibration ; F = remplissage (écriture) ; V = vérification (relecture) ; 1 = motif A, 2 = motif inversé, 3 = motif B puis attente de rétention |
| `P` | passages complets terminés (hexa) |
| `E` | nombre d'erreurs (hexa, **doit rester 0000**) |
| `A` | adresse (en mots) de la **première** erreur |
| `X` / `G` | valeur attendue / valeur lue à cette adresse (`X` xor `G` = bits faux) |
| `R`, `W` | latence min-max (cycles) d'une lecture / d'une écriture, mesurée |
| `D` | décalage de lecture `rd_extra` choisi par la calibration (1 sur la carte à 25,2 MHz ; en simulation : 1 avec le modèle corrigé le 22/12/2026, 0 avec l'ancien) |

Un passage = F1 V1 F2 V2 F3 V3 (le motif 3 est relu après l'attente `RET_CYC`).

## 4. Ce qui est vérifié en simulation (`./run_sdram_tests.sh`, ~4 min ; `./run_sdram_tests.sh rapide`, ~1 min)

Prérequis : `brew install icarus-verilog` (+ Python 3 pour les mutants).

- Le **modèle de la puce** refuse (et compte) toute violation : séquence d'init (≥ 200 µs, PRECHARGE ALL, 8 REFRESH, MRS),
  tRC, tRAS, tRCD, tRP, tRRD, tWR, tMRD, banque déjà active, période d'horloge, setup/hold des commandes, DQM,
  et **perte des données** si moins de 4096 refreshs par fenêtre de 64 ms.
- Banc complet à 25,2 MHz : lectures/écritures aléatoires, motifs, test d'adressage (mapping), 64 ms de rafraîchissement.
- Matrice : 12 / 25,2 / 40 / 50 MHz, CL 2 et 3, horloge puce inversée ou non.
- **21 mutants** (fautes volontaires dans une copie du contrôleur : pas de refresh, tRCD trop court, DQM inversé,
  échantillonnage 1 cycle trop tôt/tard…) : tous détectés. (Le mutant « le refresh peut affamer » a été écarté : équivalent, car le protocole
  garantit un cycle libre entre deux accès.)
- Auto-test : 2 passages sans erreur ; **faute injectée** (bits 0 et 16 d'un mot) trouvée à la bonne adresse avec les bonnes valeurs ;
  sommet complet `sdt_top` (reset, bus bidirectionnel, horloge inversée, LEDs, UART décodé comme un terminal).
- Mesure : **7 à 9 cycles** (lecture) et **6 à 8 cycles** (écriture) entre l'impulsion `req` et la fin (`busy` retombe).
  C'était estimé 8–12 dans le rapport 08 §3.1.

**Limites de la simulation** : le modèle suit la fiche technique (grade -7), pas le silicium. Les délais réels
de la carte (routage, sortie `O_sdram_clk` générée par logique) ne sont vérifiables que sur la carte.
Fréquence : valable jusqu'à ~50 MHz avec l'horloge puce inversée ; 100/133 MHz demanderaient une PLL à décalage de phase (non fait).

## 5. Résultats sur la carte (05–06/12/2026)

Bitstream `sdt_test`, 25,2 MHz, horloge puce = `clk_pix` inversée, chargé en SRAM, UART sur le 2e port du BL616 (`/dev/cu.usbserial-…1`, le port `…0` est celui du JTAG).

| Mesure | Résultat |
|---|---|
| Calibration de lecture | masque `0007` : `rd_extra` = 0, 1 et 2 marchent, 3 échoue ; choix de l'auto-test : **1** (milieu de la zone valide) |
| Latence `req` → fin | lecture **8 à 10** cycles, écriture **6 à 8** cycles (avec `rd_extra` = 1) |
| Passages complets | ≥ 2 vus un par un sur l'UART, tous à `E=0000` (motifs A, A inversé, B) |
| Rétention (motif B, 60 s sans accès, puis relecture) | `V3` sans erreur à chaque passage |
| Une nuit en boucle (~11 h) | LED d'erreur (collante) restée **éteinte** |

À retenir pour **M5** : prendre `rd_extra = 1` et compter 8–10 cycles par lecture, 6–8 par écriture. Le comportement simulé donnait une zone valide plus étroite (0 seul) ; la carte a donc plus de marge que le modèle. Depuis le 22/12/2026, le modèle (`FICHE = 1`, `TENUE = 1`) sort la donnée au front CL − 1 + tAC comme la fiche et garde la dernière valeur du bus : la calibration simulée trouve alors le masque `000f` et choisit **1**, comme la carte. L'ancien modèle reste disponible (`-DTB_MODELE_ANCIEN`) : `run_sdram_tests.sh` le passe aussi, et les mutants tournent avec lui (le plus strict sur l'instant d'échantillonnage).

Limites : (1) le test de rétention ne prouve le rafraîchissement que si les cellules perdent leurs données en moins de 60 s sans rafraîchissement ; un « contrôle négatif » (bitstream sans rafraîchissement, `V3` doit échouer) n'a pas été fait ; (2) la durée exacte de l'attente de 60 s n'a pas été chronométrée ; (3) la température n'a pas été variée.

## 6. Si ça ne marche pas

| Symptôme | Piste |
|---|---|
| LED 0 jamais allumée | `s1` appuyé ? PLL non verrouillée ? (LED 0 = init_done) |
| Calibration échoue (LED 5 éteinte) | l'horloge inversée par logique est peut-être mal routée : essayer `SDCLK_INV = 0` (paramètre de `sdt_top`), ou un `ODDR` à la place de `~clk_pix` |
| Erreurs avec `X xor G` toujours sur 1 seule moitié du mot | problème DQM / moitié (`A[0]`) ; comparer avec le mapping du rapport 08 |
| Erreurs seulement dans V3 | rétention / rafraîchissement : regarder `REF_PS` (14 µs) |
| `D` ≠ 0 | normal si la calibration a trouvé que +1 ou +2 cycles est mieux : à reporter en M5 (`rd_extra`) |
