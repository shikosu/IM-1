# Relecture du rapport 16 (carte graphique), version du 15/12

Relecture indépendante : je n'ai lu ni le code des autres agents (`gfx/*.v`) ni leurs modifications de `im1_ref.v`.

Méthode :
- chaque valeur du rapport est cherchée dans sa source ;
- les calculs sont refaits par `gfx/verif/calculs_rapport16.py` ;
- la règle haut-gauche est essayée par `gfx/verif/test_haut_gauche.py` ;
- la cohérence entre §5, §6.2, §10, §11, §12 et §14 est vérifiée, ainsi que celle avec les bancs de l'étape 1.

Les numéros de ligne renvoient à `rapports/16_carte_graphique.md`.

Sources relues (texte extrait des PDF fournis) :
- UG285 (rPLL), UG286 (horloges), UG287 (DSP), UG289 (E/S programmables), SUG283 ;
- fiche Tang Nano 20K de Sipeed (p.2 et brochage p.7) ;
- `im1.rpt.txt` et les rapports PnR de la carte CPU ;
- `sdram/sdram_model.v`, `im1_ref.v` (HEAD), `es/es_ref.v`, `es/es_ref.cst`, `im1_ref.cst`, le rapport 15.

**DS226 (fiche de la famille GW2AR) : non relue, source absente.** Toutes les valeurs citées « DS226 » sont marquées
ainsi plus bas. La fiche EM638325 est absente aussi.

Gravité :
- **bloquant** : l'étape ou le système ne peut pas marcher comme c'est écrit ;
- **à corriger** : une erreur ou un manque qui mènera à un mauvais code ou à un mauvais banc ;
- **détail** : chiffre, renvoi ou formulation.

---

## 1. Bloquant

### B1. FIFO de commandes pleine : la carte retient l'`ACK`, mais le pont abandonne au bout de 2,6 ms

- **Citations** :
  - l.449-450 : « Si la FIFO est pleine, la carte retient l'`ACK` de l'écriture (le pont du CPU attend, au plus
    2,6 ms) : un programme qui envoie beaucoup lit `GFX_FREE` de temps en temps » ;
  - l.176-178 : « `GTIMEOUT` = 65 535 cycles (2,6 ms) […] Au-delà : écriture perdue ».
- **Le calcul** (`calculs_rapport16.py`) : une seule commande peut durer plus de 2,6 ms.

  | Commande | Durée |
  |---|---|
  | `CLEAR` 640×360 couleur + Z (230 400 mots, 18,6-19,1 % d'une image de 16,7 ms) | ≈ 3,1 ms |
  | `TRI_2D` plein écran | ≈ 6,8 ms |
  | `CLEAR` 1280×720 | ≈ 12 ms |

  Pendant ce temps, la FIFO de 1 024 mots peut se remplir.
- **Conséquences** :
  1. **Un mot est perdu en silence.** Les commandes ont une longueur fixe. Si un mot est perdu, tous les mots suivants
     sont lus décalés : ce sont des commandes fausses jusqu'au prochain reset. `GFX_CERR` ne voit que les codes
     inconnus.
  2. **Tout reste bloqué derrière.** La FIFO asynchrone bus → cœur est commune à toutes les écritures (§12.2). Les
     écritures miroir (texte du moniteur) et les lectures (même `GFX_FREE`, rangée derrière l'écriture retenue) attendent
     aussi.
  3. **Le bus reste pris jusqu'à 2,6 ms.** Pendant ce temps, la carte E/S ne passe pas. La FIFO de réception de l'UART
     (16 octets) se remplit en 1,39 ms à 115 200 bauds : des octets sont perdus.
  4. **Collision possible sur `AD`.** Prenons une lecture rangée dans la carte derrière cette écriture : sa réponse peut
     arriver après le délai du pont. La règle d'abandon du §12.2 (« si `REQ` remonte pendant une attente ») ne regarde
     que `REQ_GFX`. Si le paquet suivant est un paquet **E/S**, la carte graphique répond tard sur `AD` pendant que le
     CPU y conduit le paquet E/S.
- **Correction proposée** :
  - **(a)** Rendre obligatoire le contrôle de flux par `GFX_FREE`. Règle écrite dans §10 et dans le modèle Python :
    « ne jamais écrire plus de mots que la dernière valeur lue de `GFX_FREE` ». La carte ne retient plus l'`ACK` dans
    le fonctionnement normal.
  - **(b)** Si l'on garde la retenue de l'`ACK`, deux règles à la fois :
    - la carte ne retient que `GFX_CMD`. Il faut un compteur de crédits dans le domaine du bus, pour que les autres
      écritures et les lectures ne soient pas bloquées derrière ;
    - un mot rejeté met à 1 un bit collant « mot perdu » (par exemple `GFX_STAT[10]`), et la carte saute jusqu'à la
      prochaine commande `SYNC`.
  - **(c)** La carte ne conduit jamais `AD` plus de N cycles après la fin de `REQ`, avec N < `GTIMEOUT` (par exemple
    60 000). Au-delà, elle abandonne la réponse, quel que soit `REQ`.

### B2. (corrigé) Reset des rPLL circulaire

L'ancienne version du §4.3 envoyait `rst_loc_n`, qui dépend du verrouillage, sur `RESET` des rPLL. La version actuelle
dit (l.145) : « L'entrée `RESET` des deux rPLL ne reçoit que **S1** ». C'est juste ; rien à faire.

---

## 2. À corriger

| N° | Citation (ligne) | Problème / source | Correction proposée |
|---|---|---|---|
| C1 | l.459 : « `SET_TARGET` \| 6 \| p[1:0] … ; base_h, base_l, W, H » | 1 en-tête + 4 paramètres = **5 mots**, pas 6. Pour une liste à longueurs fixes, c'est un décalage assuré. | Écrire 5, ou ajouter le paramètre manquant. |
| C2 | l.465 : « `SWAP` … p[0] : … 0 = tout de suite » | Contredit l.131 (§4.2 : registres d'affichage copiés « au **début du blanking vertical** ») et l.405-406 (§8.4). « Tout de suite » n'existe pas dans le schéma de passage d'horloge. | Retirer p[0] = 0, ou décrire un 2e chemin de copie immédiate (avec déchirure de l'image). |
| C3 | l.497 : « Le cache garde (xe, ye, ze, c) et un drapeau « valable » … Projection (faite au `VERTEX` …) » | `TRI` a besoin de (xs, ys, zs) et du drapeau « hors format » (l.504, l.509-510). Si la projection est faite au `VERTEX`, (xe, ye, ze) ne servent plus. Sinon, `TRI` refait 3 projections (3 divisions séquentielles). | Le cache garde (xs, ys, zs, c) + 2 drapeaux (valable, hors format) : 4 mots de 18 bits = 1 bloc (comme au §7.4). |
| C4 | l.528-531 (§11.3) : gx_u, gy_u, o_u ; « sur 48 bits signés, enroulés comme le RTL » | Les largeurs ne sont fixées que pour u. Le numérateur de gx_u va jusqu'à ≈ 2^54, D jusqu'à ≈ 2^34. Le quotient peut dépasser 48 bits quand D est petit, et le produit gx_u·(16·px_min + 8 − x0) dépasse 48 bits **avant** le `>> 4`. Le modèle Python et le RTL peuvent donc différer. | Écrire : numérateur et division exacts ; gx_u et gy_u pris modulo 2^48 ; somme des produits calculée modulo 2^52, puis `>> 4` arithmétique, puis modulo 2^48. |
| C5 | l.475 (`SET_VIEW` : f 1-1 023, K 16 bits, NEAR 1-32 767), §6.2, §10 | Valeurs au reset non données : `GFX_TEST`, `GFX_LEDS`, matrice, vue, cibles, `KEY`, cache. K est-il signé ? Que fait une valeur hors plage (NEAR = 0 → ze > 0 seulement, f = 0) ? | Ajouter une ligne « valeurs au reset du bus » pour chacun ; K non signé ; valeurs hors plage = bornées (écrire comment). |
| C6 | l.278 : « `GFX_CNT` \| paquets corrects reçus » | Une lecture de `GFX_CNT` se compte-t-elle elle-même ? (`im1es_link` : oui, `n_ok` augmente à la fin de la réception du paquet, `es/es_ref.v:129-150`.) | Écrire « comme `LINK_CNT` : la lecture se compte ». Les bancs le supposent. |
| C7 | l.293-294 : « Valeurs au reset du bus : … `GFX_SDCAL` = `SDCAL_INIT` » | Le réglage de capture concerne la SDRAM, qui est dans le reset **local** (l.142 ; auto-test « au reset local (pas au reset du bus) », l.437). Après S1 de la carte CPU, la SDRAM garde son contenu mais le réglage revient à `SDCAL_INIT` : les lectures peuvent devenir fausses. | Mettre `GFX_SDCAL` dans le domaine du reset local. |
| C8 | l.178 : « Le système ne se fige jamais plus de 2,6 ms par accès » | Faux : une lecture rangée derrière 8 écritures postées vers une carte muette attend 9 à 10 délais (23-26 ms). Mesuré par `tb_glink_timeout` avec le modèle du vérificateur : 10 délais. | Après un délai dépassé, le pont **vide sa FIFO** (écritures jetées, `LINK_STAT[3]` = 1), ou bien écrire « par paquet » et donner la borne (FIFO_D + 2) × 2,6 ms. |
| C9 | §5.2, §12.1 | La valeur de `rfail` après un délai dépassé n'est pas donnée (carte absente : `rfail` = 1, l.179-181). | Écrire `rfail` = 1 aussi après un délai dépassé. |
| C10 | l.248 : « 41 → `bus_rdy_n_gfx` (PULL_MODE = UP) » | La broche 41 avait 15 kΩ vers la masse (rapport 15 l.609 et l.615 : elles « suivent le connecteur »). Si une résistance reste sur la carte CPU, le tirage interne vers le haut (faible) perd : `RDY_N_GFX` est lu 0, la carte est vue **présente** alors qu'elle est absente, et chaque accès attend 2,6 ms. | Ajouter à la fiche d'essai : sans carte graphique, `LINK_STAT[2]` = 0 ; et mesurer 41 → masse (> 100 kΩ). |
| C11 | l.463 : `BLIT` « comme si toute la source était lue avant d'écrire (recouvrement permis) » | Simple (sens de copie choisi) seulement si la source et la cible sont la **même surface** (même base et même W). Avec deux surfaces de pas différents qui se recouvrent en SDRAM, il faut un tampon de toute la source. | Écrire : le recouvrement n'est garanti que pour la même surface ; sinon le résultat n'est pas défini. |
| C12 | §14 l.667 (étape 1 : « `GFX_ID/TEST/CNT/ERR/STAT` ») contre §12.2 l.609 (« les registres dont l'étape n'est pas faite lisent 0 ») et la consigne des bancs de l'étape 1 | La consigne des bancs demande, à l'étape 1, l'ordre « écriture de `GWIN_BANK`/`GFX_DISP` puis lecture » et les valeurs au reset du §6.2 (`DISP_W` = 640…). Le §14 ne range ces registres dans aucune étape : `GWIN_BANK` à l'étape 3 ? `DISP_*` à l'étape 4 ? À l'étape 1, l'un des deux textes est donc faux. | Écrire dans §14 que les registres d'affichage du §6.2 existent dès l'étape 1, comme simples registres dans le domaine du cœur (ils servent à tester la FIFO asynchrone). Sinon, les bancs se lancent avec `-DGLINK_CORE_REGS=0`. |

---

## 3. Détails

| N° | Citation (ligne) | Source / calcul | Correction |
|---|---|---|---|
| D1 | l.714-716 : « Le 25,2 MHz ne peut pas sortir directement du quartz […] 1,8 MHz, sous le minimum de 3 MHz (DS226 p.50, tab. 4-18) » | UG286 tab. 5-3 : la sortie divisée `CLKOUTD` (SDIV pair, de 2 à 128) donne 25,2 = 252 / 10 (VCO 1 008 MHz) ; `CLKOUTD3` donne 75,6 / 3 (PFD 5,4 MHz). Le raisonnement est faux, mais la conclusion (la PLL reste, elle fait aussi le 126 MHz) est juste. DS226 : non relue, source absente. | « ne peut pas sortir **seul** » : il faut quand même une rPLL. |
| D2 | l.323 : « Banques 504-507 (`A16` 0x3F0000-0x3FFFFF) » | 4 banques de 8 192 mots = 0x3F0000-**0x3F7FFF** ; 0x3FFFFF correspondrait aux banques 504-511. | Corriger la borne ou les numéros. |
| D3 | l.39 « 21-38 % » ; l.642 « 22-39 % » ; BSRAM 13 (§7.4) contre 14 (§13.2) | Recalcul : LUT 4 500-8 050 sur 20 736 = 21,7-38,8 % (donc « 22-39 % ») ; BSRAM : le §13.2 compte 1 bloc pour la 2D, absent du §7.4. | Mettre les deux tableaux d'accord (14, et 22-39 %). |
| D4 | l.52 : « bancs 0, 1, 3, 5 à 3,3 V » | D'après les rapports PnR et le brochage Sipeed p.7, les broches utilisées sont dans les banques 4 (HDMI 35-40), 5 (33/34), 6 (LEDs 15-20) et 7 (quartz, 4), en plus des banques du bus. | Refaire la liste des banques à partir du rapport PnR de la carte graphique. |
| D5 | l.53 : « reste 42 et 49 […] 1 ou 2 broches de reste » | Il faut ajouter 76 (`GCLKC_1`) et 85 (`SDIO_D1`, inutilisée en mode SPI), donc 4 broches libres **[À VÉRIFIER]** (tirage vers le haut sur la ligne SD). La conclusion « pas de bus plus large » ne change pas. | Corriger le compte. |
| D6 | l.42 : « 24 blocs DSP de 2 multiplieurs » | UG287 p.4 : un **bloc** DSP = 2 **macros**. Il y a 24 macros de 2 MULT18, soit bien 48 multiplieurs. | « 24 macros DSP ». |
| D7 | l.113 : « repli 54 MHz : 27 × 2, VCO 864 » | VCO 864 = 54 × 16 : il faut donc `ODIV_SEL` = 16 (avec 8, le VCO ferait 432, sous le minimum de 500 de UG286). Le chiffre est juste, mais le réglage n'est pas écrit. | Écrire `ODIV_SEL` = 16. |
| D8 | l.425-426 : « à 54 MHz : n_RCD = n_RP = 2, n_RAS = 3, n_RC = 4 » | n_RAS + n_RP = 5 > n_RC = 4 : le vrai cycle de ligne est de 5. tRRD (14 ns, `sdram_model.v`) n'est pas dans la liste (1 cycle à 54 MHz, 2 à 74,25 MHz). | Ajouter « n_RC effectif = max(n_RC, n_RAS + n_RP) » et n_RRD. |
| D9 | l.331-332 et l.78 : 19,6 % / 9,8 % « en rafale page » | Recalcul : effacement 18,6 % (19,1 % en rafales page), Z 9,3 % (9,7 %). Le surcoût de mise en route est compté 8 au lieu de 7 cycles, et les travées ne sont pas alignées sur les pages. | Arrondir à 19,1 / 9,7, ou dire « ≤ 20 % ». |
| D10 | l.137-138 : « `es/es_ref.cst`, lignes 40 et 42 » | Ce sont les lignes `IO_LOC`. Les `PULL_MODE=DOWN` sont aux lignes 41 et 43. | « lignes 40-43 ». |
| D11 | l.693 : 9c « 500-900 LUT, 1 BSRAM, 3 MULT \| 9b fait, LUT ≤ 61 % » | 61 % + 900 / 20 736 = 65,3 % > plafond de 65 % (l.644). Aucune condition sur les BSRAM. | « LUT ≤ 60 % et BSRAM ≤ 35 ». |
| D12 | §11.3, §6.2, §10 | Cas non dits : boîte vide (px_min > px_max : rien à faire) ; `GFX_DISP[1:0]` = 3 ; D > 0 veut dire « sens horaire à l'écran » avec y vers le bas ; base impaire dans `SET_TARGET` (bit 0 forcé à 0 comme `DISP_BASE_L` ?). | Une phrase pour chacun. |
| D13 | l.262-266 (§6.1, « Mêmes bits que sur la carte CPU ») et l.405-406 | Sur la carte graphique, les registres hérités (`VID_MODE`, palette…) ne prennent effet qu'au blanking vertical (copie du §4.2). Sur la carte CPU, ils prennent effet tout de suite. Les effets en cours d'image (changement de palette au milieu de l'écran) diffèrent. | Le dire au §6.1. |
| D14 | §5.2 « Lectures bloquantes et ordonnées » | L'ordre n'est garanti **que pour une même carte** : un accès à la carte E/S peut passer avant des écritures graphiques postées. | Le dire. |
| D15 | (écart préexistant, hors rapport) | `tb_system_ref.v` ne compile pas sous Icarus 13.0 au commit de départ : la tâche `rx_pkt` du faux clavier (l.~189) utilise `ep2_tog`, `bphase`, `cbw_n`… déclarés plus bas (l.~274-275). Le coordinateur l'a corrigé dans un commit séparé. Mes bancs n'en dépendent pas (`gfx/verif/gowin_prims_sim.v`). | — |

---

## 4. Vérifié juste ✅

- **Fiche Sipeed p.2** : 20 736 LUT4, 15 552 bascules, SSRAM 41 472 bits, BSRAM 828 Kbit en 46 blocs, 48 multiplieurs,
  2 PLL.
- **UG285 §2.1 p.3** (380 / 230 MHz) et **tab. 2-1 p.4**.
- **UG286** : formule p.30, tab. 5-3, `CLKDIV` tab. 5-23 p.83.
- **UG289 p.79** : seulement f_PCLK = f_FCLK / 5 (aucun débit maximum : le rapport le dit bien).
- **Toutes les rPLL du §4.2** sont dans les plages de UG286 :

  | Horloge | Réglage | PFD (MHz) | VCO (MHz) |
  |---|---|---|---|
  | 720p | 3 / 54 / 2 | 6,75 | 742,5 |
  | 480p | 2 / 13 / 8 | 9 | 1 008 |
  | `clk_core` | 3 / 10 / 8 | 6,75 | 594 |

- **Balayages** 720p (1650 × 750 à 74,25 MHz) et 480p (800 × 525 à 25,2 MHz) : 60,000 Hz. 1080p est hors de portée.
- **SDRAM à 74,25 MHz** : n_RCD = n_RP = 2, n_RAS = 4, n_RC = 6 (`sdram_model.v:2-6` : 21 / 21 / 49 / 70 ns). Débits
  BL1 42,2, BL4 118,1, BL8 168,7, page 288,5 Mo/s (le rapport arrondit à 289).
- **Image 640×360 F16** : 9,31 % du temps SDRAM. Le Z en 0x080200 tombe toujours dans une autre banque que la couleur
  (vérifié pixel par pixel).
- **Budget** : LUT 4 500-8 050, bascules 3 350-5 650 (21,5-36,3 %), MULT 7 (14,6 %).
- **Rapports PnR de la carte CPU** :
  - `clk_pix` 47,921 MHz sur 11 niveaux, `O_sdram_clk_d_4` à 100 MHz ;
  - 9 violations d'établissement et 4 de maintien, la pire à −2,628 ns sur `u_bridge/g_neg` ;
  - BSRAM 44/46, DSP 0,5/24 ;
  - aucun `.sdc` dans `im1.gprj` ni dans `cmd.do`.
- **Carte E/S** : 93,495 MHz sur 7 niveaux, USB 51,066 MHz sur 14 niveaux. Les 3 chemins d'écart FPGA/src sont
  confirmés.
- **Renvois** : `im1_ref.v:2928` (`bus_clk = ~clk_pix`) et le Bresenham de `test_cube_emu_model.py:7-21`.
- **Débit OSER10** : 62-68 % du chiffre Gowin (742,5 / 1 100-1 200).
- **Règle haut-gauche (§11.3), appliquée à la lettre** :
  - 300 maillages (8 262 triangles), 2 000 éventails et 400 boîtes : chaque pixel est couvert **une fois et une
    seule** (0 échec) ;
  - les 4 mutants de la règle sont détectés (316 à 2 470 échecs).
- **Interfaces §12.1 / §12.2** : elles suffisent pour écrire les bancs de l'étape 1 sans lire le code. Les 5 bancs
  compilent contre des bouchons aux ports du rapport.

## 5. Non vérifié

- **DS226** (non relue, source absente) : l.39, l.42, l.716 (PFD minimum de 3 MHz) et les autres valeurs citées
  « DS226 ».
- **Fiche EM638325** (absente) : les valeurs concordent avec `sdram/sdram_model.v`, qui est le seul recoupement.
- **Sources en ligne** non consultées : livre blanc MIPI de Gowin (1,1-1,2 Gbit/s en C8) et exemple GitHub de Sipeed
  (`TMDS_rPLL.v`).
- **Nombres de cycles du CPU** (SW distant 3 + 10, LW 5 + 11, l.51) : non recomptés dans le RTL.
- **`tb_glink_sys`** avec la carte présente : seulement compilé. Il faut le vrai `im1r_core` (`GFX_MASK`, pont,
  arbitre).
