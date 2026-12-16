# gfx/verif : bancs de l'étape 1 (liaison graphique) et relecture du rapport 16

Écrits par le vérificateur **à partir du rapport 16 seul** (§4.3, §5, §6.2, §12), sans lire `gfx/gfx_ref.v` ni les
modifications de `im1_ref.v`. Toutes les commandes se lancent **depuis la racine du dépôt**, et tout ce qui est produit
va dans `build/verif/`.

| Fichier | Rôle |
|---|---|
| `tb_glink.v` (racine) | les 5 bancs : `tb_glink`, `tb_glink_absent`, `tb_glink_timeout`, `tb_glink_sys`, `tb_glink_sys_absent` |
| `exemples/gfx_link_sim.asm` | programme du CPU pour `tb_glink_sys*` (chargé à la place du moniteur) |
| `gfx/verif/gowin_prims_sim.v` | modèles rPLL / CLKDIV / OSER10 / TLVDS_OBUF pour `im1r_top` (copie de ceux de `tb_system_ref.v`) |
| `gfx/verif/calculs_rapport16.py` | refait les calculs du rapport (PLL, balayages, SDRAM, budget, banques) |
| `gfx/verif/test_haut_gauche.py` | règle haut-gauche du §11.3 sur des maillages aléatoires (et 4 mutants qui doivent échouer) |
| `gfx/verif/revue_rapport16.md` | relecture du rapport 16 |

## Lignes de commande

```sh
mkdir -p build/verif

# tb_glink : pont + cœur reliés par des fils à retards (6 réglages + 1 réglage piégé)
iverilog -g2005 -DIM1_SIM -s tb_glink -o build/verif/tb_glink tb_glink.v im1_ref.v gfx/gfx_ref.v && vvp -n build/verif/tb_glink

# tb_glink_absent : le pont seul, RDY_N = 1
iverilog -g2005 -DIM1_SIM -s tb_glink_absent -o build/verif/tb_glink_absent tb_glink.v im1_ref.v gfx/gfx_ref.v && vvp -n build/verif/tb_glink_absent

# tb_glink_timeout : carte muette puis cœur arrêté, GTIMEOUT = 1023
iverilog -g2005 -DIM1_SIM -s tb_glink_timeout -o build/verif/tb_glink_timeout tb_glink.v im1_ref.v gfx/gfx_ref.v && vvp -n build/verif/tb_glink_timeout

# tb_glink_sys / tb_glink_sys_absent : CPU complet + carte E/S + carte graphique
python3 outils/im1asm.py exemples/gfx_link_sim.asm build/verif/gfx_link_prog.hex
iverilog -g2005 -DIM1_SIM -s tb_glink_sys -o build/verif/tb_glink_sys tb_glink.v im1_ref.v es/es_ref.v es/usb_host_es.v es/audio_es.v gfx/gfx_ref.v gfx/verif/gowin_prims_sim.v && vvp -n build/verif/tb_glink_sys
iverilog -g2005 -DIM1_SIM -s tb_glink_sys_absent -o build/verif/tb_glink_sys_absent tb_glink.v im1_ref.v es/es_ref.v es/usb_host_es.v es/audio_es.v gfx/gfx_ref.v gfx/verif/gowin_prims_sim.v && vvp -n build/verif/tb_glink_sys_absent
```

Chaque banc finit par une ligne qui commence par `OK` ou `ECHEC` (même format que `run_tests.sh`). Si la carte est
répartie sur plusieurs fichiers `gfx/*.v`, il faut les ajouter à la ligne. Ne pas compiler avec `tb_system_ref.v` : il
contient les mêmes modèles de primitives, et les modules seraient en double.

Réglages par macro (`-D`) :
- `GLINK_ETAPE=n` (1 par défaut). À l'étape 1, `GFX_STAT` vaut exactement 0x0021 en 720p (0x0001 en 480p). À partir
  de l'étape 2, seuls les bits [0] et [5] sont comparés. `GFX_FREE` = 0 est vérifié tant que n < 5.
- `GLINK_CORE_REGS=0` (1 par défaut). Avec 1, `GWIN_BANK`, `GFX_DISP`, `DISP_*`, `GFX_SDCAL` et `GFX_LEDS` doivent déjà
  exister à l'étape 1, comme le demande la consigne des bancs (ordre écriture → lecture dans le domaine du cœur). Avec 0,
  ils doivent lire 0, comme le dit le §12.2 pour « les registres dont l'étape n'est pas faite ». Voir la revue, point C12.
- `GLINK_PROG='"build/gfx_link_prog.hex"'` pour changer le fichier du programme (par défaut
  `build/verif/gfx_link_prog.hex`).

## Ce que vérifie chaque banc

**tb_glink** (durée visée < 60 s ; 1,2 s avec les modèles du vérificateur).
- 7 réglages tournent en parallèle :

  | Réglage | DCLK / DFWD / DBACK (ns) | clk_core (MHz) | Vidéo | Particularité |
  |---|---|---|---|---|
  | 0 | 2 / 2 / 2 | 74,25 | 720p | |
  | 1 | 5 / 5 / 5 | 54 | 720p | |
  | 2 | 10 / 10 / 10 | 74,25 | 480p | |
  | 3 | 15 / 15 / 15 | 54 | 480p | |
  | 4 | 3 / 12 / 8 | 74,25 | 720p | |
  | 5 | 12 / 4 / 14 | 54 | 720p | |
  | 6 | 5 / 5 / 5 | 74,25 | 720p | fil AD[3] coupé : ce réglage **doit** échouer |

- `clk_pix` de la carte est indépendant de `clk_core`. `rst_loc_n` puis `bus_rst_n` sont relâchés.
- Le cœur est réglé avec `SIM_PETIT = 1` et `SELFTEST_WORDS = 64` ; `pll_vid_lock = pll_core_lock = 1` ; `sd_dq_i = 0`.
- **Valeurs au reset** (§6.2) :
  - `GFX_ID` = 0x6F01 ;
  - `GFX_STAT` ;
  - `GFX_FREE` = 0 ;
  - `GWIN_BANK` = `GFX_DISP` = `DISP_BASE` = 0 ;
  - `DISP_W` = 640 ; `DISP_H` = 360 ou 480 ;
  - `GFX_SDCAL` = 4 ;
  - `GFX_ERR` = 0 ;
  - 0xF0B0-0xF0BF à 0 ;
  - adresses vides (0xF0C0, 0x0000) à 0, et une écriture vers 0xF0C3 est ignorée ;
  - une écriture de `GFX_ID` est ignorée.
- **Boucle aléatoire**, environ 1 900 transactions par réglage :
  - `GFX_TEST` écrit puis relu, ou écrit deux fois puis relu ;
  - registres du cœur écrits puis relus tout de suite (`GWIN_BANK` [9:0], `GFX_DISP` [3:0], `DISP_BASE_H` [5:0],
    `DISP_BASE_L` avec le bit 0 forcé à 0, `DISP_W`, `DISP_H`) ;
  - `GFX_LEDS` avec [6] = 1, puis contrôle des broches `leds` ;
  - pendant ce temps, `bus_free` tombe au hasard (la carte E/S occupe le bus).
- **Compteur** : `GFX_CNT` = nombre de paquets envoyés à une carte prête. La lecture de `GFX_CNT` se compte elle-même,
  comme `LINK_CNT` (`im1es_link`).
- **Écritures postées** :
  - 8 écritures de suite sans attente (`stall` = 0 dans le cycle de la demande) ;
  - avec `bus_free` = 0, 8 écritures sans attente, puis la 9e attend (`stall` = 1 dans son cycle). Elle repart
    entre 0 et 40 cycles après `bus_free` = 1 ;
  - aucun paquet ne part tant que `bus_free` = 0.
- **Ordre** : `GWIN_BANK`, `GFX_DISP` et `GWIN_BANK` sont postés puis relus ; on doit lire les dernières valeurs.
- **Paquets mal formés**, envoyés par un injecteur qui prend les fils à la place du pont : écriture de 3, 2 et 5 octets,
  lecture de 3, 1 et 4 octets. On vérifie :
  - aucun `ACK`, et `AD` jamais conduit par la carte ;
  - `GFX_ERR` = 6 ;
  - `GFX_TEST` intact et `GFX_CNT` inchangé ;
  - la liaison repart.
- **Reset pendant le trafic** : 8 écritures sont entassées, `bus_rst_n` = 0 tombe au milieu du 4e paquet, puis on
  vérifie :
  - toutes les valeurs au reset ;
  - `GFX_TEST` et `GFX_LEDS` égaux à leur valeur du premier reset (le rapport ne la donne pas) ;
  - `GFX_CNT` repart de 0 ;
  - `stat` = 01.
- **Contrôles permanents** :
  - collision sur `AD` aux deux bouts ;
  - `REQ` sans `on_bus`, et `ACK` ou `AD` de la carte alors que `on_bus` = 0 ;
  - `stat[1]` ne doit jamais monter ;
  - établissement et maintien aux deux bouts (2,0 / 1,0 ns : hypothèse, comme `tb_link`) ;
  - le CPU ne doit jamais attendre plus de 100 000 cycles.
- **Fin** : `stat` = 01 avant et après `stat_clr`.

**tb_glink_absent** (< 1 s).
- 40 écritures (avec `bus_free` à 0 ou à 1) : aucune attente.
- 20 lectures : 0x0000, avec `rfail` = 1 au cycle suivant.
- `stat` = 00.
- `REQ`, `AD` et `on_bus` jamais actifs.

**tb_glink_timeout** (< 1 s). Pont avec `GTIMEOUT` = 1 023 (rapport 16 §5.2 du 15/12). Deux façons de faire taire
la carte : elle est **muette** (`REQ`, `AD` et `ACK` coupés, `RDY_N` = 0), ou son **cœur est arrêté** (`clk_core` ne bat
plus, la liaison continue).
- 1-4. Lecture vers une carte muette : attente comprise entre `GTIMEOUT` et `GTIMEOUT` + 40 cycles, 0x0000,
  `rfail` = 1, `stat` = 11. `stat[1]` reste collant jusqu'à `stat_clr`. Écriture puis lecture : au plus 2 délais.
- 5. 9 écritures puis une lecture : au plus 2 délais, ce qui demande que la **FIFO soit vidée après un délai**.
- 6. La carte reparle : `GFX_ID` revient, `stat[1]` reste collant.
- 7. **Vidage, vu de la carte** : 5 écritures postées vers la carte muette, et la carte reparle juste après le premier
  délai. `GFX_TEST` doit garder sa valeur d'avant.
- 8. **Cœur arrêté** :
  - **8a** : lecture 0x0000 avec `stat[1]` = 1, puis `GFX_ID` lisible pendant que le cœur est arrêté.
  - **8b** : le cœur repart 850 cycles après la chute de `REQ`. La carte doit rester muette (règle des 768 cycles).
  - **8c** : le cœur repart à +500 cycles. La réponse doit venir (pas d'abandon trop tôt).
  - **8d** : on remet le pont seul à zéro pendant l'attente. La carte doit servir le paquet suivant (§12.2).
  - **8e** : une réponse en retard n'est jamais rendue à la lecture suivante. Lecture n° 1 abandonnée (cœur arrêté),
    4 écritures postées, puis lecture n° 2 ; le cœur repart avant la n° 2, puis à +20 et à +300 cycles après la chute
    de `REQ` de la n° 2. Le cœur tourne 10 fois moins vite pendant l'essai : sinon il traite la n° 1, les écritures et
    la n° 2 en 3 cycles, et le registre de réponse a déjà la bonne valeur quand le domaine du bus le lit (défaut caché).
    Le mutant M09 (`r_drop` jamais mis) est tué pour toute reprise entre +3 et +600 cycles (essayé : 3, 50, 100, 200,
    450, 600). GFX_ERR doit augmenter de 6 sur 8a-8e.
- 9. **FIFO asynchrone pleine**, cœur arrêté : 20 écritures de `GFX_LEDS`. Quand le cœur repart, les broches `leds`
  doivent montrer 1 … n une fois chacune, dans l'ordre, où n est le nombre d'écritures acceptées. Aucun `ACK` ne doit
  arriver en retard.
- **Contrôle permanent** : aucune réponse de la carte (`ACK` ou `AD`) ne commence plus de 768 cycles après la chute de
  `REQ`, vue aux broches de la carte.

**tb_glink_sys** (visé < 60 s).
- On simule `im1r_top` (avec `MONITOR_HEX` = le programme), `im1es_top` et `im1gfx_core`, avec des fils à retards de
  6 ns par carte. `AD` et `WE` sont communs ; `REQ`, `ACK` et `RDY_N` sont séparés.
- Le programme `gfx_link_sim.asm` fait :
  - l'attente de `LINK_STAT` & 5 = 5 ;
  - `GFX_ID` et `GFX_STAT` ;
  - 100 tours de { `SW GFX_TEST` posté, `SW LINK_TEST`, `LW GFX_TEST`, `LW LINK_TEST` } ;
  - une rafale de 12 `SW` à 3 cycles (la FIFO déborde), puis `LW LINK_ID` (la carte E/S passe d'abord) et
    `LW GFX_TEST` = 0xA5CE ;
  - `GWIN_BANK` et `GFX_DISP` écrits puis relus ;
  - la lecture de `GFX_ERR`, `GFX_CNT` (2 × 100 + 23), `LINK_CNT` (2 × 100 + 2), `LINK_ERR` et `LINK_STAT`
    (0x0005 à la fin, donc aucun délai dépassé).
- Contrôles en plus :
  - pas de collision sur `AD`, à chacune des trois cartes ;
  - jamais `REQ_ES` et `REQ_GFX` ensemble ;
  - `n_err` de la carte E/S = 0.
- Noms hiérarchiques utilisés : `dut.bus_ad_oe`, `dut.bus_ad_o` (fils de `im1r_top`), `dut.u_core.halted`,
  `dut.u_core.u_ram.mem`, `es.u_core.ad_oe`, `es.u_core.ad_o`, `es.u_core.n_err`. Si `im1r_top` renomme les fils `AD`
  du CPU (multiplexage des deux ponts), il faut adapter la ligne `cpu_drv`.

**tb_glink_sys_absent** (≈ 3 s). Même système, sans carte graphique : `RDY_N_GFX` = 1, `ACK_GFX` = 0.
- Toutes les valeurs graphiques lues valent 0, et les 100 relectures de `GFX_TEST` sont des erreurs.
- Le côté E/S est juste.
- `LINK_STAT` = 0x0001 à la fin.
- `HALT` avant 4 ms : un seul délai maximum (2,6 ms) se verrait.

## Mutants : `gfx/mutants.py`

```sh
python3 gfx/mutants.py gfx/gfx_ref.v build/integ/im1_ref_cpu.v      # options : M05 M12 … ; -j N ; -b tb_glink,…
```

- 20 fautes volontaires, une par copie dans `build/mut/<Mnn>/` :
  - côté carte : protocole, compteurs, abandon (`REQ` et 768 cycles), FIFO asynchrone et code de Gray, poignée de main,
    reset, registres ;
  - côté pont : `bus_free`, ordre, FIFO, carte absente, délai, vidage, priorité de la carte E/S.
- Les 5 bancs tournent sur chaque copie, en parallèle (≈ 40 s pour tout).
- Résultat imprimé : le nombre de mutants tués par chaque banc. La dernière ligne est `OK` si l'original passe tout,
  si chaque mutant est tué et si chaque banc en tue au moins un.
- Un motif introuvable donne `NON APPLIQUE` : le code a changé, ou la règle n'est pas encore écrite.

## Ce qui a été fait pour mettre les bancs au point (dans `build/verif/`, hors dépôt)

- **Contrôle syntaxique** : les 5 bancs compilent sous Icarus 13.0 avec des bouchons (`build/verif/stubs_glink.v`) et une
  copie de `im1_ref.v` (HEAD) à laquelle on a ajouté les 3 ports graphiques de `im1r_top`.
- **Modèles du vérificateur** (`build/verif/model_glink.v`) : un `im1r_gbridge` et une liaison + registres de la carte,
  écrits d'après le rapport. Avec eux, `tb_glink`, `tb_glink_absent` et `tb_glink_timeout` donnent `OK`.
- **Mutants** : les bancs détectent 6 des 7 erreurs volontaires mises dans ces modèles :
  - le paquet part malgré `bus_free` = 0 ;
  - la lecture double les écritures postées ;
  - la FIFO n'a que 4 places ;
  - `GFX_CNT` ne se compte pas lui-même ;
  - un registre n'est pas remis à zéro par le reset du bus ;
  - la carte répond par un `ACK` à un paquet mal formé.

  Le 7e mutant n'est **pas** détecté : `on_bus` retombe dès que `ACK` = 0 est vu, sans le cycle de silence. Il est sans
  danger électrique avec ces retards, et `tb_glink_sys` vérifie les collisions réelles.
- **`tb_glink_sys_absent`** a tourné en entier avec le `im1r_top` de HEAD, où 0xF0Ax n'est pas décodé et lit 0 :
  `OK`, `HALT` à 1,9 ms, 3,2 s de calcul. Le programme et le côté E/S sont donc vérifiés.
- **`tb_glink_sys`** (carte présente) n'a été que compilé : il faut le vrai `im1r_core` avec `GFX_MASK` et le pont.

## Hypothèses (le rapport ne les écrit pas)

- `GFX_CNT` se compte lui-même.
- `GFX_TEST` et `GFX_LEDS` reprennent au reset du bus la valeur qu'ils avaient au premier reset.
- La valeur de `rfail` après un délai dépassé n'est pas vérifiée (seule la valeur 0x0000 l'est).
- La place dans la FIFO peut être libérée au départ ou à la fin d'un paquet : les deux sont acceptés.
- `stall` est combinatoire dans le cycle de la demande, et la donnée lue est prise au cycle qui suit le dernier cycle
  d'attente (contrat de `im1r_bridge`).
