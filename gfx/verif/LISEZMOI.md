# gfx/verif : bancs des étapes 1 (liaison) et 3 (SDRAM) de la carte graphique et relecture du rapport 16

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


---

# Étape 3 : la SDRAM de la carte graphique (`tb_gsdram`, `tb_gsdram54`, `tb_gmodel`)

Écrits par le vérificateur **à partir du rapport 16** (§4.3 resets, §5.3 adresses, §6 registres, §7.1 adresses SDRAM, §9
contrôleur, §12.2 interfaces) et de la fiche **EM638325 Rev 1.4 (octobre 2005)**, sans lire l'intérieur de `gfx/sdram_gfx.v`
ni la logique de `gfx/gfx_ref.v` (seulement les ports de `im1gfx_core` et l'en-tête de `sdram_gfx.v`). Les mutants S01-S22
ont été placés après coup, sur le texte du RTL.

| Fichier | Rôle |
|---|---|
| `gfx/verif/sdram_rafale_model.v` | modèle de la puce EM638325 **avec rafales** (module `em638325_rafale`) |
| `tb_gsdram.v` (racine) | les bancs `tb_gsdram` (74,25 MHz), `tb_gsdram54` (54 MHz) et `tb_gmodel` (le modèle seul) |

## Lignes de commande

```sh
mkdir -p build/verif
CARTE="im1_ref.v gfx/gfx_ref.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v"      # sh / bash ; en zsh, écrire les fichiers en clair

# tb_gsdram : pont + cœur + modèle de puce, clk_core = 74,25 MHz, 7 réglages en parallèle (≈ 1 min)
iverilog -g2005 -DIM1_SIM -s tb_gsdram -o build/verif/tb_gsdram tb_gsdram.v gfx/verif/sdram_rafale_model.v $CARTE && vvp -n build/verif/tb_gsdram

# tb_gsdram54 : idem à 54 MHz (repli de clk_core, §4.2) (≈ 1 min)
iverilog -g2005 -DIM1_SIM -s tb_gsdram54 -o build/verif/tb_gsdram54 tb_gsdram.v gfx/verif/sdram_rafale_model.v $CARTE && vvp -n build/verif/tb_gsdram54

# tb_gmodel : le modèle de puce seul, piloté à la main (3 s)
iverilog -g2005 -DIM1_SIM -s tb_gmodel -o build/verif/tb_gmodel tb_gsdram.v gfx/verif/sdram_rafale_model.v $CARTE && vvp -n build/verif/tb_gmodel

# mutants S01-S22 seulement
python3 gfx/mutants.py gfx/gfx_ref.v im1_ref.v S01 S02 S03 S04 S05 S06 S07 S08 S09 S10 S11 S12 S13 S14 S15 S16 S17 S18 S19 S20 S21 S22 -j 4
```

(`gfx/mutants.py` ajoute tout seul `gfx/verif/sdram_rafale_model.v` à la compilation. Le chemin « gfx/run_gfx_tests.sh »
n'est pas modifié ici : pour l'y mettre, `grun tb_gsdram "" tb_gsdram.v gfx/verif/sdram_rafale_model.v $GFX`, de même pour
`tb_gsdram54` et `tb_gmodel`.)

## Le modèle de puce `em638325_rafale`

Point de départ : `sdram/sdram_model.v` (`em638325_model`, mots simples), copié et complété. Il est paramétré en ns avec les
valeurs de la fiche (grade -7, tableau p.18) ; chaque valeur porte sa référence dans le fichier.

- **Rafales** : registre de mode (A2-A0 = 1/2/4/8/page entière, A3 séquentiel ou entrelacé, A6-A4 = CL 2 ou 3, A9), une colonne par
  cycle, en page entière retour à la colonne 0 **de la même page**, BURST STOP (lecture : les mots déjà demandés sortent encore ;
  écriture : la donnée du front du BURST STOP n'est pas écrite), READ/WRITE qui interrompt une rafale, PRECHARGE qui l'arrête,
  DQM par octet (écriture : octet masqué non écrit ; lecture : sortie en Z, latence 2).
- **Contrôles** (compteur `errors`, message `MODELE ERR`) : initialisation, tRC, tRAS (min et **max 100 µs**), tRCD, tRP, tRRD,
  tWR (depuis la dernière donnée non masquée), tMRD, tCK, tIS / tIH (commandes ; adresse, DQM et données quand la puce s'en sert),
  banque active / inactive, ligne, rafraîchissement (≥ `REF_COUNT` dans toute fenêtre de `REF_WINDOW_NS` : 4096 / 64 ms par défaut ;
  les bancs de tête prennent 256 / 5 ms), donnée d'écriture X ou Z, registre de mode réservé.
- **Lecture** : pour CL = 2, un READ pris au front E0 fait sortir le mot 0 au front **E0 + 1** : valable de tAC (6 ns) après ce front
  jusqu'à tOH après le suivant, **X entre les deux**. Le contrôleur échantillonne à E0 + CL. Fiche p.21, figure 2 (READ en T4, tAC2
  mesuré à partir de T5, donnée prise en T6). **`sdram/sdram_model.v` de Téo fait sortir la donnée un cycle plus tard** (E0 + CL).
- **Compteurs lus par le banc** : `errors`, `n_act`, `n_read`, `n_write` (commandes), `n_rdw`, `n_wrw` (mots lus / écrits), `n_bst`,
  `n_pre`, `n_ref`, `n_wrap`. Faute d'un seul mot réglable à chaud : `flt_on`, `flt_idx`, `flt_mask`.
- Valeurs de la fiche : tRC 70, tRRD **14** (p.18, 4e colonne = grade -7 ; `sdram/sdram_model.v` met bien 14), tRCD 21, tRP 21,
  tRAS 49 (max 100 000), tAC2 6, **tOH 2,5 en -7 (2 en -6) : le modèle prend 2,0, plus sévère**, tLZ 1, tHZ2 6, tIS 1,75, tIH 1,
  tWR 2 CLK, tMRS 2 CLK. Le grade de la SDRAM du GW2AR-18 n'est pas connu **[À VÉRIFIER]**.

## Ce que vérifie chaque banc

**tb_gmodel** (3 s) : le modèle lui-même. Écriture en page entière (12 mots depuis la colonne 250 : retour à 0, DQM, BST), lecture de
10 mots exactement (BST), DQM de lecture, X entre tAC et tOH, BL = 4 séquentiel et entrelacé, CL = 3, READ qui interrompt un READ,
et 8 fautes provoquées (tRCD, tRAS, tRP, tRRD, tWR, READ sans ACTIVE, donnée X, tMRD) plus un registre de mode illégal et le manque de
rafraîchissement : chacune doit faire monter `errors` ; les séquences justes ne doivent rien lever. (tRC ne peut pas être violé seul
à 74,25 MHz : tRAS + tRP = 80,8 ns > 70 ns.)

**tb_gsdram / tb_gsdram54** (≈ 1 min chacun). Fils à retards de transport (une fenêtre X de 4 ns ne doit pas être avalée), horloge
de la puce = `~clk_core` retardée, `SELFTEST_WORDS = 3000`, `SIM_PETIT = 1`. Sept réglages en parallèle :

| Réglage | Fils SDRAM horloge / commande / donnée | Phases |
|---|---|---|
| h0 | 1 / 1 / 1 ns (bus 3 / 3 / 3) | (a) matrice, (c)(d)(e) fenêtre, charge, cellules défectueuses, (b) resets |
| h1 | 2 / 3 / 3 ns (bus 6 / 2 / 8) | (a) matrice, (c)(d)(e) fenêtre |
| h2 | 2 / 2 / 7 ns, `SDCAL_INIT` = 3'b001 | (a) matrice (fenêtre décalée : le réglage par défaut ne convient plus) |
| h3-h6 | 1 / 1 / 1 ns | (f) réglages piégés : DQ[5] collé à 1, DQ[20] collé à 0, A[0] collé à 0 (ligne), BA[0] collé à 0 |

- **(a) matrice** : pour chaque réglage de `GFX_SDCAL` (front montant / descendant × `rd_extra` 0-3) l'auto-test est relancé par
  `GFX_SDCAL[15]`, on attend `GFX_STAT[8]`, on lit `[9]` et `[4]`, puis `GFX_SDCAL` relu. Le banc **calcule la fenêtre de validité**
  d'après tAC / tOH et les retards : mot k valable de `T/2 + SDC + (CL - 1 + k)T + tAC + SDB` à `T/2 + SDC + (CL + k)T + tOH + SDB`
  après le front P0 de la commande ; instant de capture `(2 + rd_extra)T` (montant) ou `(2,5 + rd_extra)T` (descendant). Réussite
  prévue si l'instant est dans la fenêtre à 1 ns près, échec prévu s'il est dehors de plus de 1 ns, sinon « limite » (pas de prévision).
  Chaque point doit coïncider. Le réglage par défaut (descendant, 0) réussit aux deux fréquences ; au moins un réglage échoue.
- **(b) resets** (h0) : réglage écrit sans relance (valeur ≠ `SDCAL_INIT`) ; **reset du bus** (30 cycles) : `GFX_SDCAL` garde sa
  valeur, `GWIN_BANK` = 0, `GFX_STAT[8]` et `[4]` inchangés, aucune écriture de la puce pendant 160 µs (l'auto-test ne repart pas), le
  rafraîchissement continue, un mot écrit avant le reset est toujours là ; **reset local** : `GFX_SDCAL` revient à `SDCAL_INIT`, l'auto-test
  repart et réussit.
- **(c) fenêtre** (h0, h1) : 2 500 / 900 itérations aléatoires d'écritures / lectures 16 bits de 0xE000-0xEFFF, `GWIN_BANK` qui change
  (≈ 5 800 changements), comparées à une mémoire de référence du banc (pool de ≈ 140 adresses dont les voisins à un bit de la banque et
  du décalage : un bit d'adresse oublié confond deux adresses) ; adresse A16 = `GWIN_BANK` × 4096 + (A − 0xE000) ; moitié haute / basse
  du mot de 32 bits (DQM) ; lecture juste après `GWIN_BANK` posté ; rafales de 4 écritures postées. En fin de phase la puce est relue
  directement (écritures au bon endroit, indépendamment du chemin de lecture).
- **(d) rafraîchissement** : au moins 4096 / 64 ms ramené à la durée simulée, et la fenêtre réduite du modèle (256 / 5 ms) ne voit
  rien ; durée simulée ≥ 6 ms. Le modèle ne doit signaler aucune violation de délai pendant tout le banc (h0, h1, h2).
- **(e) latence** d'une lecture de la fenêtre (cycles du bus, de la demande à la donnée) : maximum mesuré et moyenne affichés ; doit
  rester ≤ 768 (délai de l'esclave) ; mesurée aussi pendant un auto-test. `stat[1]` du pont (délai dépassé) ne doit pas monter.
- **cellule défectueuse** (h0) : un seul mot lit faux (premier mot, mot du milieu, dernier mot de l'auto-test, fin de la 1re page,
  début de la 2e page) : l'auto-test doit le voir ; la faute retirée, il doit réussir.
- **(f) réglages piégés** : l'auto-test DOIT échouer (`GFX_STAT[9]` = 1, `[4]` = 0).

Résultats de la matrice (P = auto-test réussi, - = échoué ; même résultat que la fenêtre calculée partout où elle se prononce) :

| clk_core | fils SDRAM | R0 | R1 | R2 | R3 | F0 | F1 | F2 | F3 |
|---|---|---|---|---|---|---|---|---|---|
| 74,25 MHz | 1/1/1 | - | - | - | - | **P** | - | - | - |
| 74,25 MHz | 2/3/3 | - | P (limite) | - | - | **P** | - | - | - |
| 74,25 MHz | 2/2/7 | - | P | - | - | - | - | - | - |
| 54 MHz | 1/1/1 | P | - | - | - | **P** | - | - | - |
| 54 MHz | 2/3/3 | - | - | - | - | **P** | - | - | - |
| 54 MHz | 2/2/7 | - | P | - | - | P | - | - | - |

(R = front montant, F = descendant, chiffre = `rd_extra` ; **gras** = réglage par défaut du rapport, F0 = 3'b100.) Le réglage 3'b101 (F1) échoue dans les 6 cas : l'agent RTL l'avait pris un moment comme `SDCAL_INIT` d'après
`sdram/sdram_model.v` (donnée un cycle trop tard) ; il est revenu à 3'b100 (F0), la valeur du rapport (§9, §22).


---

# Étape 4 : l'image F16 (`tb_gimg`, `tb_gimg480`, `tb_gimg720`, `tb_gdbuf`)

Écrits par le vérificateur **à partir du rapport 16** (§4.2 copie des registres d'affichage, §6.2 `GFX_DISP` / `DISP_BASE_H/L` /
`DISP_W` / `DISP_H` / `GFX_STAT[3]` et valeurs au reset, §7.1 adresses A16, §7.2 format F16 et conversion RGB565 → 8 bits,
§8.1 balayages, §8.2 couches, §8.4 double tampon, §9 arbitre, §12.2 ports), de `tb_gvid.v` (décodeur TMDS et capture d'image :
le module `gvid_chk` est réutilisé tel quel) et de `tb_gsdram.v` (branchement du modèle de puce), **sans lire** `gfx/video_gfx.v`,
`gfx/sdram_gfx.v` ni la logique de `gfx/gfx_ref.v`. Les mutants I01-I15 ont été placés après coup, sur le texte du RTL.

| Fichier | Rôle |
|---|---|
| `tb_gimg.v` (racine) | les 4 bancs ci-dessous, tous construits sur le module `gimg_card` (pont + cœur + modèle de puce + 2 contrôleurs) |
| `tb_gvid.v` (racine) | **à compiler avec `tb_gimg.v`** : il fournit `gvid_chk` (les autres modules de `tb_gvid.v` ne sont pas utilisés) |
| `gfx/verif/sdram_rafale_model.v` | le modèle de puce de l'étape 3, tel quel |

## Lignes de commande

```sh
mkdir -p build/verif
# sh / bash ; en zsh, écrire les fichiers en clair (pas de liste dans une variable non citée)
for TB in tb_gimg tb_gimg480 tb_gimg720 tb_gdbuf; do
  iverilog -g2005 -DIM1_SIM -s $TB -o build/verif/$TB tb_gimg.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v \
           gfx/gfx_ref.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v && vvp -n build/verif/$TB
done

# pour gfx/run_gfx_tests.sh (non modifié ici), une ligne par banc :
#   grun tb_gimg "" tb_gimg.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX      (idem tb_gimg480, tb_gimg720, tb_gdbuf)

# mutants I01-I15 seulement (une seule simulation à la fois : -j 1 ; -k : un mutant tué n'est plus essayé sur les bancs suivants)
python3 gfx/mutants.py gfx/gfx_ref.v im1_ref.v I01 I02 I03 I04 I05 I06 I07 I08 I09 I10 I11 I12 I13 I14 I15 -j 1 -k
```

`-DGIMG_STAT3=0` change l'écart sur `GFX_STAT[3]` (hypothèse H4) en simple message.

## Ce que vérifie chaque banc

Tous : le balayage (`de`, `hsync`, `vsync`, polarités) et les symboles TMDS sont contrôlés à chaque pixel (`gvid_chk`), chaque image est
comparée **pixel pour pixel** au modèle du banc **deux fois** (sur `dbg_rgb` et sur les 3 flux TMDS décodés) ; en fin de banc, le modèle
de puce ne doit avoir signalé aucune violation ni perdu de données. Le modèle d'image est écrit dans le banc : adresse du pixel
`base + y × W + x` (§7.2), conversion R8 = {R5, R5[4:2]}, V8 = {V6, V6[5:4]}, B8 = {B5, B5[4:2]}, ×2 par doublement des pixels et des
lignes, centrage `x0 = (L_écran − L_image) / 2`, noir autour. Les images sont **pseudo-aléatoires** (une erreur de bit, de moitié de mot ou
de ligne se voit). Dès qu'un cas échoue, le banc s'arrête (les mutants vont plus vite). Les registres sont écrits au **milieu d'une trame**
puis relus tout de suite ; on capture la trame qui suit le premier blanking.

**tb_gimg** (SIM_PETIT 160×90, ≈ 50 s). La mémoire de référence est remplie soit par le CPU **par la fenêtre 0xE000** (cas C1, 14 400 mots,
puis la puce est relue directement), soit **directement dans le tableau `mem` du modèle de puce** (tous les autres cas : plus rapide ; la
précharge se fait après la fin de l'auto-test, `GFX_STAT[8]`, qui écrit les premiers mots de la puce). Cas :
- C1-C3 plein écran ×1 : base 0x012468 (non alignée), base 0x0801D8 (la 1re ligne traverse une page de 512 pixels), image **à la toute fin**
  de la SDRAM (0x3FC7C0 + 14 400 = 0x400000) ;
- C4 100×50 ×1 (`DISP_W` ≠ largeur de l'écran, centrée en (30, 20), noir autour), C10 158×88 (1 pixel de noir de chaque côté), C11 160×2,
  C8 2×4, C9 2×2 ×2 (base 0x2001FE, fin de page) ;
- C5-C7 et C12 en ×2 : 80×45 (plein écran), 60×30, 64×40 (base 0x0FFFE0), 80×1 ;
- C13-C15 **texte par-dessus** (`GFX_DISP[3]`, la VRAM miroir est pseudo-aléatoire, curseur caché) : image ×1 plein écran, image 100×50 (le
  texte aussi sur le noir), image ×2 ; C16 le même sans texte (le texte disparaît avec `GFX_DISP[3]` = 0) ;
- R1-R4 **reset du bus** pendant l'affichage de l'image : mire exacte (R1, R2), lecture des valeurs de reset du §6 (`GFX_DISP`, `DISP_BASE_H/L` = 0,
  `DISP_W` = 640, `DISP_H` = 360, `GWIN_BANK` = 0), image suivante = texte hérité (R3 ; case 0 ignorée à cause du curseur), puis l'image C15 est
  ré-affichée sans être rechargée (la SDRAM n'est pas vidée par un reset du bus, R4).
- Au départ : valeurs de reset lues (`GFX_DISP` = 0, `DISP_BASE_H/L` = 0, `DISP_W` = 640, `DISP_H` = 360 ou 480).

**tb_gimg480** (480p réel, 3 images, 3 à 4 min). 640×480 ×1 (base 0x000A56, 320 mots de 32 bits par ligne : 1 à 2 pages par ligne), 320×240 ×2 + texte
par-dessus (base 0x2468AC), 500×300 ×1 centrée en (70, 90).

**tb_gimg720** (720p réel, 4 images, 3 à 6 min). 1280×720 ×1 (base 0x000A56 : 4 rafales par ligne, mots 384-639 du tampon de ligne), puis 640×360 ×2 +
texte (base 0x0C1236), **pendant que le CPU martèle la fenêtre 0xE000** sans interruption : écritures et lectures aléatoires de 128 adresses
(moitié dans 4 banques de la fenêtre, moitié dans 256 banques, A16 0x100000-0x1FFFFF, loin de l'image), valeurs comparées à une mémoire de référence ; ≈ 10 000
lectures et 4 000 écritures. Vérifié : aucune lecture fausse, `rfail` = 0, `GFX_ERR` = 0 (aucune transaction abandonnée), `stat[1]` du pont = 0,
latence de **toutes** les lectures < 768 cycles de bus (mesuré : 283), et latence des lectures **isolées** (FIFO d'écritures vide, mesurée
après 100 cycles de silence) : 19 cycles au repos (L0, balayage sans image) et au pire 187 cycles d'attente de plus avec le balayage, à comparer
aux 540 cycles de `clk_core` (= 180 de bus) du §22.2 : limite du banc 195. Aucune ligne affichée fausse, aucune violation du modèle de puce.

**tb_gdbuf** (SIM_PETIT, ≈ 30 s). Trois images préchargées : A (0x012468, 160×90 ×1), B (0x0A3F10, 80×45 ×2), C (0x2C5E02, 100×50 ×1).
- T1 : `DISP_BASE_H/L`, `DISP_W`, `DISP_H`, `GFX_DISP` écrits au **milieu d'une trame** : cette trame reste **entièrement A**, la suivante est
  **entièrement B** ; `GFX_STAT[3]` = 1 juste après l'écriture, 0 pendant la trame suivante.
- T2 : les 5 registres écrits **à 5 lignes différentes** (10, 22, 34, 46, 58) : la trame en cours reste B, la suivante est C (jamais de mélange
  de deux valeurs : copie complète au blanking, §4.2).
- T3 : 12 permutations au hasard parmi A, B, C, ordre des registres, ligne de départ et espacement tirés au hasard ; chaque fois, trame en cours
  = ancienne, trame suivante = nouvelle (24 trames vérifiées).

## Hypothèses (le rapport ne les écrit pas) : voir l'en-tête de `tb_gimg.v`

H1 effet au prochain blanking, registres écrits au milieu d'une trame ; H2 centrage à l'arrondi vers le bas, écarts pairs seulement, image
jamais plus grande que l'écran ; H3 texte par-dessus sur tout l'écran (noir autour compris), à l'échelle de l'écran, curseur caché, cellules
16×24 si `VIDEO_720P` = 1 (SIM_PETIT compris), 8×16 sinon ; H4 `GFX_STAT[3]` vaut 1 après une écriture de `DISP_BASE_*` jusqu'au blanking
(`-DGIMG_STAT3=0` = simple message) ; H5 après un reset du bus, `GFX_DISP` = 0 donne le texte hérité de la VRAM miroir (non remise à zéro) ;
H6 `dbg_rgb` = {R, V, B} aligné sur `dbg_de`. Avant la première image F16 la VRAM miroir peut contenir des X : les erreurs vues avant le premier
blanking qui suit `GFX_DISP` = 1 sont remises à zéro (`after_vbs`).

## Mutants I01-I15 (`python3 gfx/mutants.py ... -k`)

`-k` : un mutant déjà tué par un banc n'est pas essayé sur les bancs suivants (ordre du plus court au plus long : `tb_gdbuf`, `tb_gimg`, `tb_gimg480`,
`tb_gimg720`). Sans `-k` chaque mutant passe les 4 bancs (≈ 10 min par mutant).


Résultat (`build/verif/mutants_I.out` : « OK gfx/mutants.py : 15 mutants, tous tués ; chaque banc en tue au moins un ») ; colonne « bancs
qui le tuent » mesurée sans `-k` sur `tb_gdbuf` et `tb_gimg` (les deux bancs courts), `tb_gimg480` / `tb_gimg720` indiqués seulement quand ils
sont les seuls à le tuer :

| Mutant | Faute | Tué par |
|---|---|---|
| I01 | conversion RGB565 : 3 bits bas du rouge à 0 | tb_gdbuf, tb_gimg (et les deux autres) |
| I02 | ×2 : une nouvelle ligne source relue à chaque ligne de sortie | tb_gdbuf, tb_gimg |
| I03 | ×2 : pixels non doublés horizontalement | tb_gdbuf, tb_gimg |
| I04 | base prise ligne par ligne, tout de suite (pas au blanking) | tb_gdbuf |
| I05 | centrage horizontal décalé de 2 pixels | tb_gdbuf, tb_gimg |
| I06 | centrage vertical /4 au lieu de /2 | tb_gdbuf, tb_gimg |
| I07 | rafale de ligne sans coupure à la frontière de page | tb_gdbuf, tb_gimg |
| I08 | moitiés du mot de 32 bits échangées | tb_gdbuf, tb_gimg |
| I09 | texte par-dessus : le fond de la case est dessiné | tb_gimg |
| I10 | la fenêtre du CPU n'est jamais servie entre deux rafales du balayage | tb_gimg720 seul (latence des lectures isolées 233 > 195) |
| I11 | `GFX_STAT[3]` jamais remis à 0 | tb_gdbuf (hypothèse H4) |
| I12 | tampon de ligne : coupure des mots 384-447 de la ligne B | tb_gimg720 seul |
| I13 | 480p : `V_TOT` du lecteur de lignes 524 au lieu de 525 | tb_gimg480 seul |
| I14 | registres du lecteur non photographiés au blanking | tb_gdbuf |
| I15 | bord droit de l'image un pixel trop loin | tb_gdbuf, tb_gimg |

**Mutant essayé et non détectable** : priorité du balayage / de la fenêtre inversée (`g_sel` de `gfx/sdram_gfx.v`, la fenêtre avant le balayage).
Avec le seul CPU comme concurrent la fenêtre prend au plus ≈ 18 % de la SDRAM : aucune ligne n'arrive en retard, aucun banc ne voit la différence
(la latence de la fenêtre est seulement plus courte). Il faudra un banc avec le moteur (étape 5) pour la voir.


---

# Étape 5 : FIFO de commandes et moteur 2D (`tb_g2d`, `tb_g2dfifo`, `tb_g2dswap`, `tb_g2d720`, `tb_g2d54`)

Écrits par le vérificateur **à partir du rapport 16** (§4.3 resets, §6.2 registres et valeurs de reset, §7 formats, §8.4 double
tampon, §9 arbitre, §10.1 contrôle de flux, §10.2 commandes 2D, §10.3 longueurs 3D, §12.2 ports, §14 étape 5) et des bancs de l'étape 4
(`tb_gimg.v` : pont + cœur + modèle de puce + `gvid_chk` ; `tb_g2d.v` en reprend tout le début), **sans lire** `gfx/moteur_gfx.v` ni la
logique de `gfx/gfx_ref.v` avant d'avoir fini de les écrire. Le résultat attendu vient de `outils/gfx_model.py` (classe `Moteur`) ;
`gen_2d.py` contient un **2e modèle indépendant** (`Mini`, 90 lignes, d'après le rapport seul) qui tourne sur les mêmes listes : les
deux modèles donnent la même SDRAM, le même `GFX_CERR` et le même `GFX_PIX` sur les 50 cas. Les mutants D01-D25 ont été placés après
coup, sur le texte du RTL.

| Fichier | Rôle |
|---|---|
| `gfx/verif/gen_2d.py` | génère (graines fixes) les listes de commandes, les zones de SDRAM initiales et attendues : `build/verif/g2d_*.hex` |
| `tb_g2d.v` (racine) | les 5 bancs ; à compiler avec `tb_gvid.v` (`gvid_chk`) et `gfx/verif/sdram_rafale_model.v` |

# Étape 6 : TRI_2D, le triangle (`tb_gtri`, `tb_gtri_rej`, `tb_gtri_maille`, `tb_gtri_z`, `tb_gtri720`, `tb_gtri54`)

Écrits par le vérificateur **à partir du rapport 16** (§6.2 `GFX_REJ` / `GFX_PIX` / `GFX_CMD` / `GFX_FREE` / `GFX_STAT`, §7 adresses A16, §10.2-10.3 commandes
et `SET_STATE`, **§11 en entier** : D, rejets, échange des sommets, règle haut-gauche, échantillon au centre du pixel, gradients, test Z strict, §12.2 ports,
§14, §20-§23) et de la référence `outils/gfx_model.py` (classe `Moteur(tri_2d=True)`, règles R1-R20), **sans lire `gfx/tri_gfx.v`** avant que les bancs soient
finis. Le RTL a été lu ensuite, pour placer les mutants T01-T21.

| Fichier | Rôle |
|---|---|
| `gfx/verif/gen_tri.py` | **à lancer avant les bancs** (numpy requis) : écrit `build/verif/gtri_*.hex` (commandes, mémoire initiale, mémoire attendue, masques, compteurs attendus). Graines fixes. Contient un 2e rastériseur indépendant (`Mini`, formule directe du §11) qui contrôle `Moteur` : tout écart arrête le script (code 1) |
| `tb_gtri.v` (racine) | les 6 bancs ci-dessous, construits sur le module `gtri_card` (pont + cœur + modèle de puce) |
| `tb_gvid.v` (racine) | à compiler avec : il fournit `gvid_chk` |
| `gfx/verif/sdram_rafale_model.v` | le modèle de puce de l'étape 3, tel quel |

## Lignes de commande

```sh
mkdir -p build/verif
python3 gfx/verif/gen_2d.py                        # 8 s ; --liste : les noms des cas ; --mini : sans gfx_model.Moteur
GFX="gfx/gfx_ref.v gfx/moteur_gfx.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v"      # sh / bash ; en zsh, écrire les fichiers en clair
for TB in tb_g2d tb_g2dfifo tb_g2dswap tb_g2d720 tb_g2d54; do
  iverilog -g2005 -DIM1_SIM -s $TB -o build/verif/$TB tb_g2d.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX && vvp -n build/verif/$TB
done
vvp -n build/verif/tb_g2d +cas=8                   # mise au point : un seul cas de tb_g2d (numéro de g2d_cases.txt)

# pour gfx/run_gfx_tests.sh (non modifié ici) :
#   python3 gfx/verif/gen_2d.py > build/gen_2d.log 2>&1 || { echo "gen_2d ECHEC"; status=1; }
#   for tb in tb_g2d tb_g2dfifo tb_g2dswap tb_g2d720 tb_g2d54; do grun $tb "" tb_g2d.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX; done

# mutants D01-D25 seulement (lance gen_2d.py tout seul ; -k : un mutant tué n'est plus essayé sur les bancs suivants)
python3 gfx/mutants.py gfx/gfx_ref.v im1_ref.v D01 D02 D03 D04 D05 D06 D07 D08 D09 D10 D11 D12 D13 D14 D15 D16 D17 D18 D19 D20 D21 D22 D23 D24 D25 -j 6 -k
```

Options : `-DG2D_CONT=1` (ne pas s'arrêter au premier cas faux), `-DG2D_NPOLL=n` (nombre de lectures de `GFX_STAT` avant de déclarer le moteur
bloqué, 8 000 par défaut ≈ 13 ms de simulation). Durées sur le PC de Téo (une simulation seule, Icarus 13) : `tb_g2dfifo` ≈ 25 s,
`tb_g2dswap` ≈ 40 s, `tb_g2d` ≈ 45 s, `tb_g2d720` ≈ 9 min, `tb_g2d54` ≈ 13 min (jusqu'à 2 fois plus avec la machine chargée).

## Les fichiers de `gen_2d.py` (`build/verif/`)

`g2d_meta.hex` (nombre de cas, puis 8 mots par cas : base de la zone, longueur, nombre de mots de commande, `GFX_CERR`, `GFX_PIX`, SWAP présent,
dernière base de SWAP), `g2d_<k>.cmd.hex` (mots de commande ; le bit 16 = « attendre que le moteur soit au repos avant ce mot »),
`g2d_<k>.ini.hex` et `g2d_<k>.exp.hex` (la zone de SDRAM avant et après : **seulement la zone utile**, 1 000 à 7 000 mots ; 605 000 pour le
cas 720), `g2d_cases.txt` (les noms). Les 50 cas :
- **H01-H22, à la main** : un cas par commande et par cas limite : `CLEAR` couleur / Z / les deux / aucun (plan Z avec W et H bidon : ignorés) ;
  `FILL_RECT` à l'intérieur, 1×1, plein, découpé à gauche / en haut / à droite / en bas / aux quatre côtés, entièrement dehors, `w` ou `h` ≤ 0
  (zéro, négatif, −32768), coordonnées extrêmes ; `LINE` : 8 octants, axes, diagonales, point, sens inverse, 1 pixel d'écart, départ ou
  arrivée dehors, traversée, tout dehors, 65 535 pas ; `BLIT` entre deux surfaces (décalages, découpage de la source et de la cible), transparent
  (`KEY` = 0 au reset, `SET_KEY`, `p[0]` = 0 copie aussi la couleur clé), **recouvrement dans la même surface dans les 4 sens et les 4 diagonales** (+ 1 pixel) ;
  codes inconnus (en-tête seul sauté, `GFX_CERR`) suivis de commandes valides ; les 5 codes 3D avec leurs longueurs (13, 13, 6, 5, 2) remplis de mots
  qui ressemblent à des en-têtes (un saut trop court exécuterait quelque chose ou compterait un `GFX_CERR`) ; `NOP` avec paramètre, `SET_STATE`,
  `SWAP p0 = 0` (base impaire) ; `SET_TARGET` avec les bits 15-6 de `base_h` à 1 ; zone à la toute fin de la SDRAM (jusqu'à 0x3FFFFF), lignes qui
  traversent les pages de 512 pixels et les banques, surfaces de 2 pixels de large, `CLEAR` plein d'une surface de 160×90 ;
- **R00-R13, aléatoires** (2 à 4 surfaces de 2-64 × 1-40, mémoire initiale mi-aléatoire mi-palette pour que la transparence se produise,
  coordonnées dans la surface / juste dehors / très loin / ±32 768, mots de drain au hasard, codes inconnus, 3D, SWAP p0 = 0, au plus un WAIT_VBL) ;
- **L00-L03** : listes tirées par `gfx_model.liste_aleatoire` (autre générateur, avec SWAP p0 = 1 pour deux d'entre elles).
Les zones des cas sont disjointes : à la fin de `tb_g2d`, **tout le reste de la SDRAM** (4 M mots moins les zones) doit valoir le contenu initial du
modèle de puce (écriture hors cible, rafale qui déborde, masque d'écriture oublié).

## Ce que vérifie chaque banc

Tous les bancs : balayage exact à chaque pixel (`gvid_chk`), modèle de puce sans violation de délai ni perte de données.

**tb_g2d** (SIM_PETIT, ≈ 45 s ; 12 ms simulées). Pour chaque cas : reset du bus (compteurs et moteur remis à zéro ; la SDRAM n'est pas touchée) ;
préchargement de la zone **directement dans le tableau `mem` du modèle de puce** ; `GFX_FREE` = 1 024, `GFX_STAT[1]` = 0, `[2]` = 1, `[10]` = 0 au repos ;
poussée des mots **par le bus dans `GFX_CMD` avec le contrôle de flux du §10.1** (lire `GFX_FREE`, écrire au plus ce nombre de mots, relire) ;
attente de `GFX_STAT[1]` = 0 et `[2]` = 1 deux fois de suite ; zone de SDRAM = attendu **mot pour mot** ; `GFX_CERR` puis relu = 0 (« remis à 0 à
la lecture ») ; `GFX_PIX` puis relu = 0 ; `GFX_LOST` = 0 ; `GFX_ERR` = 0 ; `GFX_FREE` = 1 024 ; `GFX_STAT[10]` = 0 ; si la liste contient un SWAP,
`DISP_BASE_H/L` = sa dernière base. À chaque lecture de `GFX_STAT` : jamais `[1]` = 0 et `[2]` = 0 ensemble (FIFO non vide donc moteur occupé).

**tb_g2dfifo** (≈ 25 s).
- F0-F1 : valeurs au repos (`GFX_ID`, `GFX_FREE` = 1 024, `GFX_STAT` [0] [1] [2] [10], compteurs à 0) ; 2 000 `NOP` d'affilée sans perte (le moteur vide la FIFO plus vite que le bus ne la remplit).
- F2 : le moteur est retenu (`SET_TARGET` + `CLEAR` de 512 × 512 + 3 `WAIT_VBL`) et 1 154 `NOP` suivent, **sans** contrôle de flux : `GFX_STAT[10]` = 1,
  `[1]` = 1, `[2]` = 0, `GFX_FREE` = 0, `[10]` **collant** (relu = 1), `GFX_LOST` entre (mots envoyés − 1 024 − 11) et (mots envoyés − 1 024) (mesuré : 133 pour 1 165 envoyés, les 11 mots de
  la retenue pouvant être déjà sortis), puis `[10]` = 0 et `GFX_LOST` relu = 0 ; ensuite la FIFO se vide, `GFX_CERR` = 0 (la FIFO ne contenait que des commandes entières), le `CLEAR` est exact, `GFX_PIX` = 1 024.
- F3 : `GFX_FREE` **exact** pendant un `CLEAR` de 512 × 512 (moteur occupé, FIFO vide : `GFX_STAT[1]` = 1 et `[2]` = 1) : `GFX_FREE` lu **tout de suite** après chaque paquet de 97 mots = valeur précédente − 97,
  jusqu'à 0 sans aucun mot perdu ; puis 3 mots de trop : `GFX_LOST` = 3, `[10]` collant puis remis à 0.
- F4 : reset du bus 16 µs après le début d'un `CLEAR` de 512 × 512 (avec `SET_KEY` 0x1234, un `FILL_RECT` sur les dernières lignes, un `SWAP` p0 = 1 et 300 `NOP` derrière) : plus aucune écriture de la puce (100 µs),
  `GFX_STAT[1]` = 0, `[2]` = 1, `[3]` = 0, `[10]` = 0 ; `GFX_FREE` = 1 024 ; `GFX_LOST`, `GFX_CERR`, `GFX_PIX` = 0 ; valeurs de reset du §6.2 (`GFX_DISP` = 0, `DISP_BASE` = 0 (le SWAP est annulé), `DISP_W` = 640, `DISP_H` = 360, `GWIN_BANK` = 0) ;
  la SDRAM n'est **pas** effacée (le début du `CLEAR` est resté), la commande qui suivait n'a pas été exécutée ; `KEY` = 0 (un `BLIT` transparent saute les pixels 0x0000 de la source et copie les 0x1234).

**tb_g2dswap** (SIM_PETIT, ≈ 40 s). Deux images F16 A et B affichées (comme `tb_gdbuf`).
- S1 `SWAP p0 = 1` puis `FILL_RECT` : `DISP_BASE_H/L` relus tout de suite, `GFX_STAT[3]` = 1 et `[1]` = 1 pendant l'attente ; la **première écriture de la puce après la commande** a lieu **après le début d'un blanking
  commencé après l'envoi** (mesurée à 1,25 µs du début du blanking, ≤ 100 µs exigés), `GFX_STAT[3]` = 0 ensuite. S2 `SWAP p0 = 0` : première écriture 4 µs après l'envoi (≤ 20 µs, aucun blanking attendu),
  `GFX_STAT[3]` = 1 jusqu'au blanking (décision E2). S3 `WAIT_VBL` au milieu d'une trame (1re écriture 1,26 µs après le blanking) et **pendant** le blanking (attend le suivant : 257 µs après l'envoi).
- S4 la trame affichée change seulement au blanking : `SWAP` p0 = 1 puis p0 = 0 au milieu d'une trame → trame en cours = ancienne image **entière**, suivante = nouvelle **entière** (dbg_rgb et TMDS).
- S5 **double tampon** : 6 dessins (`CLEAR` + 3 `FILL_RECT` partiellement hors de l'image, dans le tampon qui n'est pas affiché) chacun suivi d'un `SWAP p0 = 1`, tout poussé d'un coup ; ≥ 8 trames capturées : chaque trame est
  **exactement** le dessin n° j ou n° j + 1 (jamais une image à moitié dessinée), les 6 dessins apparaissent dans l'ordre (9 trames mesurées).
- S6 reset du bus pendant l'attente d'un `SWAP` : annulé (`GFX_STAT[3]` = 0, `DISP_BASE` = 0 après 3 trames, le `FILL_RECT` suivant n'est pas exécuté).

**tb_g2d720 / tb_g2d54** (720p réel, `clk_core` 74,25 / 54 MHz ; ≈ 9 / 13 min). Image 1280 × 720 ×1 (aléatoire, 0x000A56) affichée ; le moteur exécute 413 mots (2 × [`CLEAR` 640 × 360, `FILL_RECT`, 2 `BLIT`, 8 `LINE`, 20 `FILL_RECT`], puis
2 `BLIT` dans la même surface, transparent et recouvrant) dans une zone loin de l'image (0x280000, 605 000 mots) ; **pendant ce temps le CPU martèle la fenêtre 0xE000** (écritures et lectures aléatoires comme `tb_gimg720`, plus : des **lectures placées derrière 16 écritures
posées** (FIFO du pont pleine), plus des **rafales de 64 écritures de suite** sans lecture (la FIFO du pont reste pleine : une fenêtre qui passerait toujours avant le balayage ferait arriver des lignes en retard)). Les mots du moteur sont poussés avec le contrôle de flux du §10.1 entre deux accès. Vérifié : chaque image capturée
(3 à 6 images tant que le moteur travaille) est exacte pixel pour pixel (dbg et TMDS), aucune lecture de la fenêtre fausse, `rfail` = 0, `GFX_ERR` = 0, latence de **toutes** les lectures de la fenêtre < 768 cycles du bus, `GFX_STAT[11]` = 0 (aucune ligne en retard),
`GFX_LOST` = 0, zone du moteur = attendu mot pour mot, `GFX_CERR`, `GFX_PIX`.
**Latence maximale mesurée** (cycles du bus 25,2 MHz ; limite 767) : **332** à 74,25 MHz (lectures isolées 237, derrière 16 écritures 299) ; **417 à 483** à 54 MHz (deux exécutions ; lectures isolées 275-330, derrière 16 écritures 417-483).
Le calcul de l'agent RTL (≈ 600-690 cycles à 54 MHz) n'est donc **pas atteint** : la mesure est une borne basse, pas une garantie.

## Hypothèses (le rapport ne les écrit pas) : voir aussi l'en-tête de `tb_g2d.v` et de `gen_2d.py`

E1 (décision de l'étape 5) codes 3D 0x10-0x14 sautés avec leur longueur sans `GFX_CERR`, tout autre code inconnu : en-tête seul sauté + `GFX_CERR` ;
E2 `SWAP` écrit `DISP_BASE_H/L` comme une écriture directe (`GFX_STAT[3]` = 1 jusqu'au blanking, même avec p0 = 0), bit 0 de la base forcé à 0 ;
E3 `WAIT_VBL` exécuté dans le blanking attend le suivant ; E4 le reset du bus annule un `SWAP` en attente ; E5 le reset du bus remet `GFX_LOST`, `GFX_CERR`, `GFX_PIX`, `GFX_STAT[10]` et `KEY` à 0
(les surfaces ne sont pas définies au reset : chaque liste commence par `SET_TARGET`) ; E6 `GFX_PIX` = mots écrits / 256 (couleur **et** Z, un pixel transparent n'est pas écrit) depuis le reset du bus ;
E7 `GFX_STAT[1]` = 1 si une commande est en cours ou la FIFO non vide : jamais ([1] = 0 et [2] = 0) ensemble ;
G2 deux surfaces différentes d'un `BLIT` ne se recouvrent pas en mémoire ; G3 coordonnées de 16 bits signés, sommes sans débordement (`x + w` avec `x` = −32 768 et `w` = 32 767 donne −1) ;
G4 `SET_TARGET` p = 1 ignore W et H ; G5 le plan Z a les dimensions de la cible couleur ; mots perdus : les 1 024 premiers mots sont gardés, les suivants jetés ;
le banc ne vérifie pas le **contenu** des mots perdus (seulement `GFX_LOST`) : après un débordement la liste est de toute façon désynchronisée (§10.1).
Pas de test du plan Z au-delà de `CLEAR` (le test Z du dessin est de l'étape 6).

## Mutants D01-D25 (`python3 gfx/mutants.py ... -k`)

Bancs essayés du plus court au plus long : `tb_g2dfifo`, `tb_g2dswap`, `tb_g2d`, `tb_g2d720`, `tb_g2d54`. Avec `-k` (option réécrite) un mutant est une unité de travail : ses bancs tournent l'un après l'autre
et s'arrêtent au premier qui le tue ; les unités tournent en parallèle.

| Banc qui tue en premier | Mutants |
|---|---|
| `tb_g2dfifo` | D01 (FIFO 512), D02 (FREE = 1023 - n), D03 (LOST non remis à 0), D04 (STAT[1]), D05 (KEY = 1 au reset), D06 (reset moteur local), D11 (CLEAR couleur/Z), D17 (clé transparente, mauvaise moitié) |
| `tb_g2d` | D07 (PIX non remis à 0), D08 (CERR non remis à 0), D09 (0x14 inconnu), D10 (longueur 0x10), D12 (FILL bas), D13 (LINE x = W), D14 (LINE e2 > dy), D15 (BLIT bas), D16 (BLIT droite, cas H22 de 1 100 px), D23 (SWAP base impaire, cas H16) |
| `tb_g2dswap` | D18 (masque d'adresse impaire), D19 (page de 256 mots), D20 (SWAP p0=1), D21 (WAIT_VBL), D22 (SWAP_PEND), D24 (moteur avant balayage), D25 (rafales de 256) |
| `tb_g2d720`, `tb_g2d54` | D24 (image 720p détruite : 919 040 pixels faux) ; D25 ne leur échappe qu'à `tb_g2dswap` (latence encore < 768) |

Les 25 mutants D sont tués. L'original passe les 5 bancs. Un essai `-k` complet a dépassé les 900 s de `RUN_TIMEOUT` pour `tb_g2d54` (machine chargée) : la limite est maintenant 2 400 s.
**Mutant non codé** : « priorité balayage / fenêtre inversée » (`g_sel` de `sdram_gfx.v` : fenêtre avant balayage). Les deux bancs 720p passent avec la latence de la fenêtre à 202 au lieu de 332 cycles et `GFX_STAT[11]` = 0 : le CPU ne peut pas saturer la SDRAM, l'effet n'est pas observable. D24 (moteur avant balayage) le remplace.

python3 gfx/verif/gen_tri.py        # build/verif/gtri_*.hex (≈ 3 s) ; --liste : noms des cas ; --ens rej,mai : seulement ces ensembles
# sh / bash ; en zsh, écrire les fichiers en clair
for TB in tb_gtri tb_gtri_rej tb_gtri_maille tb_gtri_z tb_gtri720 tb_gtri54; do
  iverilog -g2005 -DIM1_SIM -s $TB -o build/verif/$TB tb_gtri.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v \
           gfx/gfx_ref.v gfx/moteur_gfx.v gfx/tri_gfx.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v && vvp -n build/verif/$TB
done
# un seul cas (mise au point) : vvp -n build/verif/tb_gtri_maille +cas=19 ; ne pas s'arrêter au 1er cas faux : -DGTRI_CONT=1 ;
# nombre maximal d'interrogations de GFX_STAT à la fin d'un cas : -DGTRI_NPOLL=40000 (défaut)

# pour gfx/run_gfx_tests.sh (non modifié ici) : gen_tri.py une fois, puis une ligne par banc (gfx/tri_gfx.v doit être dans $GFX) :
#   python3 gfx/verif/gen_tri.py
#   grun tb_gtri "" tb_gtri.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX      (idem tb_gtri_rej, _maille, _z, 720, 54)

# mutants T01-T21 seulement (-k : un mutant tué n'est plus essayé sur les bancs suivants ; gen_tri.py est lancé tout seul)
python3 gfx/mutants.py gfx/gfx_ref.v im1_ref.v T01 T02 T03 T04 T05 T06 T07 T08 T09 T10 T11 T12 T13 T14 T15 T16 T17 T18 T19 T20 T21 -j 3 -k
```

## Ce que vérifie chaque banc

Tous : les listes de commandes sont envoyées par le CPU (pont `im1r_gbridge`) en respectant `GFX_FREE` (FIFO à 1024 mots au repos, §10.1) ; à la fin
d'un cas, attente du moteur au repos (`GFX_STAT[1]` = 0 et `[2]` = 1 ; **jamais** « moteur libre ET FIFO non vide » entre deux), puis **comparaison mot à mot**
(couleur et Z) des zones de la SDRAM avec le résultat du modèle ; `GFX_REJ` lu = attendu **et relu = 0** (remis à 0 par la lecture) ; `GFX_PIX` idem ;
`GFX_CERR` = `GFX_LOST` = `GFX_ERR` = 0, `GFX_STAT[10]` = 0, `GFX_FREE` = 1024. La mémoire est **préchargée de bruit** (jamais à 0) dans le tableau du modèle de
puce, pour qu'un pixel non écrit ou écrit au mauvais endroit se voie ; en fin de banc, le reste de la SDRAM est intact (`check_outside`) et la puce n'a
signalé aucune violation. Chaque cas commence par un reset du bus. Les cibles SIM_PETIT ont au plus 320 de large.

**tb_gtri_rej** (SIM_PETIT, 23 s, 24 cas). Un cas par règle du §11.2 : D = 0 sous 7 formes (sommets confondus, alignés horizontal / vertical / oblique, extrêmes
±32 766 en x et y), face arrière avec élimination (`SET_STATE[3]`), **et par « ce qui n'est PAS un rejet »** : D < 0 sans élimination (dessiné après l'échange des
sommets 1 et 2, plat et Gouraud), triangle hors de la cible, collé au bord, boîte vide (aucun centre de pixel dedans), un seul centre dedans, cible vide,
slivers D = ±1. Rejets mélangés à des triangles valides ; `GFX_REJ` lu **en cours de liste** (cas `split`) puis en fin ; un rejeté ne touche ni la couleur ni le Z.

**tb_gtri_maille** (SIM_PETIT, 29 maillages, ≈ 2 min). Carrés coupés en 2 dont les coins sont sur des centres de pixels, rectangles aléatoires, bandes fines, éventails
(masque = polygone convexe), grilles jitterées, **rectangles de 305 px de large** (rangées de plus de 254 pixels : travées coupées). Chaque maillage est dessiné **deux fois** :
passe A dans l'ordre, passe B dans l'ordre inverse, sur deux cibles ; il faut : A = B (aucun doublon), aucun trou dans le polygone (masque calculé par un POLYGONE, pas par les triangles),
rien dessiné hors du polygone, = modèle. Sens horaire, antihoraire et mélangé (sans élimination).

**tb_gtri_z** (SIM_PETIT, 11 cas, ≈ 2 min). Plans qui se croisent dessinés dans 2 ordres, 3 plans dans 4 ordres, plans parallèles à 1 d'écart, **test strict** (même z : le premier gagne), z = 0 ne passe
jamais, Z effacé à 0xFFFF / 0xFFFE, `SET_STATE` (R13 : écriture Z sans test, test sans écriture), Gouraud × 3, Gouraud + Z.

**tb_gtri** (SIM_PETIT, 21 listes aléatoires de `gfx_model.liste_triangles`, ≈ 2 min). Normaux, minuscules, allongés, hors écran, voisins, extrêmes, D = 0, dos ; 21 cibles (tailles, bases, Z initial différents,
dont 320 × 8 pour les travées de plus de 254 pixels) ; `GFX_REJ` et `GFX_PIX` exacts.

**tb_gtri720** (720p réel, ≈ 4 min seul, 9 min avec 5 simulations en parallèle). 330 triangles avec Z (276 dessinés, 36 rejetés, dont des triangles de 400 à 1300 px de large) sur une
cible 640 × 360, **pendant** que l'image 1280 × 720 est balayée (3 images exactes pixel pour pixel, `dbg_rgb` et TMDS) et que le CPU martèle la fenêtre 0xE000 (13 909 écritures, 9 850 lectures justes).
Latence maximale de la fenêtre **314 cycles de bus** (limite 767) ; `GFX_ERR` = 0 ; `GFX_STAT[11]` (ligne en retard) = 0 ; résultat du moteur exact ; `GFX_REJ` = 36 ; `GFX_PIX` = 3 367.

**tb_gtri54** : comme `tb_gtri720` avec `clk_core` = 54 MHz (repli du §4.2) ; OK, 977 s avec 3 à 5 simulations en parallèle ; latence maximale de la fenêtre 405 cycles du bus (limite 767).

## Hypothèses (le rapport ne les écrit pas) : voir l'en-tête de `gfx/verif/gen_tri.py`

T1 `GFX_PIX` = mots de 16 bits écrits (couleur **et** Z) ÷ 256 depuis le reset du bus ; T2 seuls D = 0 et la face arrière éliminée comptent dans `GFX_REJ` (boîte vide, hors cible,
cible vide : non) ; T3 le « hors S12.4 » du §11.2 ne peut pas se produire pour TRI_2D (coordonnées entières sur 16 bits) ; T4 la couleur d'un triangle plat est celle du sommet 0 **après** l'échange éventuel des
sommets 1 et 2 ; T5 plan Z de la même taille que la cible, à `zbase + y × W + x`, sans recouvrement avec la couleur.

## Défaut trouvé dans `gfx/tri_gfx.v` (corrigé dans le dépôt à l'intégration de l'étape 6)

Une rangée de **254 pixels ou plus** dont le premier pixel est de parité impaire (`pp` = 1) **bloque le moteur pour toujours** : `nw <= ({7'd0, pp} + cn[7:0] + 8'd1) >> 1;` somme sur 8 bits, 1 + 254 + 1 = 256 → 0,
donc `nw` = 0 au lieu de 128 mots, `rem` = 0, et `xc` descend à 511 (`F_XF` n'en sort jamais, `GFX_STAT[1]` reste à 0). Vu par `tb_gtri_maille` cas 19 (rectangle de 309 px de large, ligne 3, `px` = 275) et par `tb_gtri720`.
Correction (appliquée dans `gfx/tri_gfx.v`) : `reg [8:0] nw;`, `nw <= ({8'd0, pp} + cn + 9'd1) >> 1;`, `rem <= nw;` et la comparaison de `inO` sur 9 bits : les 6 bancs passent.

## Mutants T01-T21 (`python3 gfx/mutants.py ... -k`)

Les bancs sont essayés du plus court au plus long : `tb_gtri_rej` (23 s), `tb_gtri_z`, `tb_gtri_maille`, `tb_gtri`, `tb_gtri720` ; `-k` : un mutant tué n'est plus essayé sur les bancs
suivants. `tb_gtri54` n'est lancé qu'avec `-b`. Ces mutants ont été essayés sur le RTL FINAL de `gfx/tri_gfx.v` **avec la correction de `nw` ci-dessus** (sans elle l'original
échoue sur `tb_gtri_maille` et `tb_gtri720`, donc `mutants.py` refuserait de compter). Résultat : « OK gfx/mutants.py : 21 mutants, tous tués ; chaque banc en tue au moins un ».
Avec `-k`, 13 mutants sont tués par `tb_gtri_rej`, 4 par `tb_gtri_z`, 2 par `tb_gtri_maille`, 2 par `tb_gtri`, 1 par `tb_gtri720` (T10 est tué aussi par `tb_gtri720`, tous deux étant lancés en même temps).

| Mutant | Faute | Premier banc qui le tue |
|---|---|---|
| T01 | D = 0 non rejeté | tb_gtri_rej (GFX_REJ) |
| T02 | élimination des faces arrière ignorée | tb_gtri_rej |
| T03 | GFX_REJ : un rejet compte 2 | tb_gtri_rej |
| T04 | GFX_REJ non remis à 0 par la lecture | tb_gtri_rej |
| T05 | échange des sommets 1 et 2 sans la couleur (Gouraud) | tb_gtri_rej |
| T06 | échange des sommets 1 et 2 sans le z | tb_gtri (listes aléatoires) |
| T07 | règle haut-gauche de l'arête 0 inversée (A = 0) | tb_gtri_maille |
| T08 | arête 2 incluse quand E = 0 | tb_gtri_rej (cas « collés au bord » : 1 mot faux) |
| T09 | boîte : bord gauche arrondi à 8/16 au lieu de 7/16 | tb_gtri_rej |
| T10 | bas de la boîte coupé une ligne trop bas (écrit sous la cible) | tb_gtri, tb_gtri720 |
| T11 | test Z non strict (>=) | tb_gtri_rej |
| T12 | écriture Z seulement avec le test Z (R13) | tb_gtri_z |
| T13 | Z du tampon jamais lu | tb_gtri_rej |
| T14 | test Z en nombres signés | tb_gtri_z |
| T15 | Gouraud inutilisé | tb_gtri_rej, tb_gtri_z |
| T16 | diviseur : quotient négatif tronqué (pas floor) | tb_gtri_rej |
| T17 | diviseur : numérateur négatif sans le -1 (ceil) | tb_gtri_rej |
| T18 | saturation d'une couleur négative oubliée | tb_gtri_z (cas 7, 1 mot faux) |
| T19 | travée coupée à 254 pixels : le reste de la rangée abandonné | tb_gtri_maille (cas 19, rectangle de 309 px) |
| T20 | GFX_PIX : 1 au lieu de 2 pour un mot de 2 pixels | tb_gtri_rej |
| T21 | arbitre SDRAM : moteur avant la fenêtre du CPU | tb_gtri720 seul (28 lectures fausses de la fenêtre) |

Mutants à noter : T08, T09 et T18 ne sont tués que par un ou deux mots faux. `tb_gtri54` ne tue aucun mutant (même scénario que `tb_gtri720`, à 54 MHz).

## Étape 7 — la géométrie (`tb_ggeo.v`, `gen_geo.py`, mutants G)

`python3 gfx/verif/gen_geo.py` écrit dans `build/verif/` 68 cas (G01-G18 écrits à la main, 3 cubes, 10 listes
aléatoires, cas de reset et de FIFO pleine) ; la mémoire attendue est calculée deux fois : `gfx_model.Moteur(tri_2d=True,
geo=True)` et `MiniGeo` (fractions exactes, écrit d'après le rapport, traduit chaque `TRI` en `TRI_2D` puis dessine avec
`Moteur(geo=False)`). Bancs : `tb_ggeo` (cas), `tb_ggeo_ale` (cubes et listes aléatoires), `tb_ggeo_rst` (reset, FIFO
pleine, `GFX_STAT[1]`), `tb_ggeo54` (`clk_core` = 54 MHz). Ne pas relancer `gen_geo.py` pendant des mutants.

Hypothèses : H1 `GFX_PIX` compte les mots écrits ; H2 le reset du bus invalide le cache (R22 du modèle ; ajouté au rapport
§26.2) ; H3 chaque liste commence par `SET_TARGET` ; les mots sont envoyés au moins 25 cycles du CPU après la fin du reset
(avant, la carte n'a pas encore baissé `RDY_N` et le pont jette l'écriture, rapport §26.2).

Mutants G01-G40 (33 gardés, tous tués sur l'arbre intégré, `-j 8 -k`) : tb_ggeo54 27, tb_ggeo 3, tb_ggeo_ale 2,
tb_ggeo_rst 1. Retirés car équivalents : G38 (sortie de `S_G2` sans `oc == 0 && !g_out_valid`), un premier G40 (`busy` sans
`geo_busy` : le moteur n'est pas au repos tant que la géométrie travaille), le premier G05 (K > ze : la division donne
65 535 de toute façon). D09 passe aux bancs de la géométrie (le banc 2D n'envoie plus de 0x14).

## Étape 8 — modes hérités et miroir (`tb_gher.v`, `gen_her.py`, `her_vm.asm`, mutants H)

`python3 gfx/verif/gen_her.py` assemble `her_vm.asm` (petite machine du CPU pilotée par scripts : WR, CPY, SYNC, RD, STAT,
FILL, DBL) et écrit `build/gher/` : `prog_<tag>.hex` (programme du CPU de chaque banc), `exp_<tag>_<i>.hex` (images
attendues, calculées par `gfx_model.screen()`), tables du miroir. Bancs (tag) : `tb_gherabs` (x), `tb_gherstat` (s),
`tb_gher480a` (a480), `tb_gher480b` (b480), `tb_gher720a` (a720), `tb_gher720b` (b720) ; ils se compilent avec
`-DGHER_PROG="build/gher/prog_<tag>.hex"`, `tb_gvid.v`, `sdram/sdram_model.v` (puce de la carte CPU) et le modèle de puce
de la carte. Captures : `dbg_rgb/de/hs/vs` de la carte, flux de pixels de la carte CPU par référence hiérarchique
(`dut.u_video.*`), TMDS décodé dans `480b`. Comparaisons sur des images stables (palette prise au blanking par la carte).
La RAM du CPU 0x0000-0x0EFF n'est pas inscriptible : les cases de résultat des scripts sont à partir de 0x0F00.

Mutants H01-H31 (31, tous tués, `-j 6 -k`) : tb_gherstat 16, tb_gher720a 7, tb_gher480a 6, tb_gher480b 6, tb_gher720b 5,
tb_gherabs 1. Écartés car équivalents dans le système : le filtre de banque côté carte (`fen_ok`, borne haute de
`z_attr`, `< 5` au lieu de `< 4`) : le CPU n'envoie déjà que les banques 504-507.
