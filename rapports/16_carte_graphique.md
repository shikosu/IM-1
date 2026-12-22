# Rapport 16 — La carte graphique (3e Tang Nano 20K)

> Une **troisième Tang Nano 20K** reçoit l'affichage d'IM-1 : sortie HDMI 1280×720 (repli 640×480), SDRAM à elle,
> **3D matérielle** (triangles, Z-buffer, multiplieurs), images 65 536 couleurs avec double tampon, **2D accélérée**,
> et les modes d'affichage actuels. Elle est reliée au bus partagé du rapport 15 par son propre jeu de fils
> `REQ`/`ACK`/`RDY_N`.
> Statut : **21/12/2026**, toutes les étapes sont faites et simulées ; essais sur les vraies cartes au §28.6, points encore
> ouverts au §18. Les étapes sont décrites au §14 et leur avancement dans les sections d'étape (§20 et suivantes). Marques : ✅ validé (simulation ou cartes, précisé), **[PROPOSITION]** choix à confirmer,
> **[À VÉRIFIER]** fait non prouvé, avec ce qu'il faut mesurer.

---

## 1. Décisions prises

| Sujet | Décision | Pourquoi (détail) |
|---|---|---|
| Rôle de la carte | HDMI + SDRAM + moteur 2D/3D ; la carte CPU **garde** sa vidéo | les programmes marchent sans changement, et la vidéo de la carte CPU sert de référence aux bancs (§5.4) |
| Priorités | 1. 3D, 2. qualité vidéo, 2. bis double tampon, 3. 2D, 4. modes hérités | demande de Téo ; l'ordre des étapes suit ces priorités (§14) |
| Résolution | **1280×720 à 60 Hz** ; paramètre `VIDEO_720P = 0` → **640×480** (repli) ; deux bitstreams | §3 : critères (a), (b), (c) |
| Image de rendu | **640×360, RGB565, doublée ×2** en 720p (640×480 ×1 ou 320×240 ×2 en 480p) ; Z-buffer **16 bits dans un plan séparé** | §7.3 : débit SDRAM |
| Horloges | `bus_clk` 25,2 MHz (du CPU) ; `clk_core` 74,25 MHz (rPLL n°2, repli 54 MHz) ; `clk_pix` 74,25 MHz (rPLL n°1 + CLKDIV) | §4.2 |
| Liaison | bus du rapport 15, **paquet à 2 octets d'adresse**, **écritures postées** côté CPU | §5 |
| Affichage existant | **miroir** : les écritures vidéo du CPU sont faites en local **et** envoyées à la carte graphique | §5.4 |
| Broches de la carte CPU | `REQ_GFX` 72, `ACK_GFX` 71, `RDY_N_GFX` 41 ; l'hôte USB local et `pll_usb` sortent du sommet de synthèse | §5.6 |
| Outil | `gw_sh` (Gowin V1.9.11.03 Education) en ligne de commande, avec `DYLD_LIBRARY_PATH` | §13.1 : chiffres de synthèse réels |
| Règle « from scratch » | Verilog-2005 à la main ; primitives Gowin seulement (rPLL, CLKDIV, OSER10, TLVDS_OBUF) | demande de Téo |

---

## 2. Limites de la carte (phase 1)

Chaque ligne : la limite, d'où elle vient, et ce qu'elle interdit ou impose. DS226 = *GW2AR series of FPGA Products
Data Sheet* v1.9.1 (28/05/2021, version chinoise, miroir szlcsc ; la version courante 2.7E du 31/07/2026 demande
un compte Gowin et n'a pas été lue **[À VÉRIFIER]**). UG = guides Gowin installés avec l'EDA
(`/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA/IDE/doc/EN/`).

| Ressource | Limite | Source | Conséquence |
|---|---|---|---|
| Logique | 20 736 LUT4, 15 552 bascules | DS226 p.5, tab. 2-1 | la carte graphique est estimée à 22-39 % (§13) : la logique n'est pas le facteur limitant |
| SSRAM (LUT en RAM) | 41 472 bits | DS226 tab. 2-1 | petites FIFO (passage d'horloge) |
| BSRAM | 46 blocs × 18 Kbit = 828 Kbit ; double port ≤ 1K×16 par port, semi-double port ≤ 512×32 ; deux horloges indépendantes ; 380 MHz (230 en lecture avant écriture) | DS226 tab. 2-1 et p.23 ; UG285 tab. 2-1 p.4, §2.1 p.3 | aucune image ni Z-buffer entier en BSRAM (Z16 de 320×240 = 75 blocs) → **SDRAM** ; la BSRAM sert aux tampons de ligne (qui font aussi le passage d'horloge), à la police, à la VRAM miroir, à la FIFO de commandes |
| Multiplieurs | 48 MULT18X18 (24 macros DSP de 2 multiplieurs + 1 ALU54) | DS226 tab. 2-1 ; UG287 p.4 et p.12 ; `im1.rpt.txt` « DSP 0.5/24 » pour 1 multiplieur | 6 à 12 suffisent ; ils ne limitent rien |
| rPLL | **2** sur le boîtier QN88 (4 sur la puce) | DS226 tab. 2-2 p.6 ; fiche Sipeed p.2 | une PLL pour la vidéo, une pour le cœur et la SDRAM ; aucune de plus |
| Plages rPLL (C8/I7) | CLKIN 3-500 MHz, PFD 3-500 MHz, VCO 500-1 250 MHz, CLKOUT 3,90625-625 MHz | DS226 p.50, tab. 4-18 | **1080p impossible** (742,5 MHz > 625) ; 720p : 27 × 55 / 4 = **371,25 MHz exact** (PFD 6,75, VCO 742,5) |
| CLKDIV | ÷2, ÷3,5, ÷4, ÷5 ; un par banque | UG286 tab. 5-23 p.83 ; DS226 p.39 | le ÷5 demandé par OSER10 existe |
| Débit série OSER10 + TLVDS en C8 | **aucun chiffre** dans DS226 v1.9.1 ni dans UG289 (UG289 p.79-80 : seulement f_PCLK = f_FCLK / 5) ; livre blanc MIPI de Gowin : « GW2A family C8 speed grade : max data rate 1.1 Gbps ~ 1.2 Gbps » (essais internes) ; **exemple officiel Sipeed** `TangNano-20K-example/hdmi` : 1280×720, rPLL `IDIV_SEL=3`, `FBDIV_SEL=54`, `ODIV_SEL=2` (= 371,25 MHz), `CLKDIV` ÷5, projet `hdmi.gprj` pour **GW2AR-LV18QN88C8/I7** | gowinsemi.com (livre blanc MIPI) ; github.com/sipeed/TangNano-20K-example : `hdmi/src/gowin_rpll/TMDS_rPLL.v`, `hdmi/src/video_top.v`, `hdmi/hdmi.gprj` | 720p = 742,5 Mbit/s par paire, 62-68 % du chiffre Gowin, et le fabricant de la carte le fait sur la même puce. Gowin **n'analyse pas** le domaine FCLK (« No timing paths to get frequency of pll_tmds/CLKOUT ») : seul l'essai réel le prouve (§3) |
| SDRAM intégrée | SDR, 64 Mbit, 32 bits, 4 banques de 512K × 32, **166 MHz** max, CL 2 ou 3, rafales 1/2/4/8/page, 4 096 rafraîchissements / 64 ms | DS226 §3.2.1 p.8-9 et tab. 2-2 p.6 | crête 664 Mo/s à 166 MHz ; à 74,25 MHz : 297 Mo/s |
| Puce SDRAM (supposée) | EtronTech EM638325 : grade -7 : tRCD = tRP = 21 ns, tRC = 70 ns, tRAS = 49 ns, tWR = 2 clk ; tCK ≥ 10 ns en CL2, ≥ 7 ns en CL3 (-6 : 18/18/60/42 ns, 6 ns) | fiche EM638325 Rev 1.4 p.18 (tableau AC) ; référence reprise de `sdram/sdram_model.v:2-6`. Gowin ne nomme pas la puce **[À VÉRIFIER]** | à 74,25 MHz en CL2 : n_RCD = n_RP = 2, n_RAS = 4, n_RC = 6 cycles |
| Contrôleur SDRAM actuel | une requête à la fois, BL = 1, mot de 16 bits, 25,2 MHz ; puce occupée 4 à 6 cycles, ≈ 9-12 cycles de bout en bout ; ≈ **5 Mo/s** utiles | `im1_ref.v:1823-2075` ; `sdram/README.md` ; rapport 08 | inutilisable pour le balayage 720p et la 3D → **nouveau contrôleur en rafale** |
| Débit SDRAM à 74,25 MHz (CL2) | BL1 42 Mo/s ; BL4 118 ; BL8 169 ; page (256 mots) 289 | calcul : E = BL / max(n_RC, n_RCD + CL + BL + n_RP), ×(1 − 0,6 % de rafraîchissement) | §7.3 : balayage 640×360 F16 = 9,3 % du temps |
| Bus vers le CPU | 8 bits multiplexés ; SW distant = 3 + 10 = 13 cycles CPU, LW = 5 + 11 = 16 ; bus occupé 11 cycles par écriture ; ≈ 1,9 M mots/s au plus (SW déroulés) | `im1_ref.v:2149-2187`, `es/es_ref.v:143-164` ; rapport 15 §6.3 et §13.5 (mesure : 21 cycles par paire) | le CPU envoie des **commandes**, pas des pixels : la carte transforme et rastérise elle-même |
| Broches de la carte graphique | 77 (`GCLKT_1`), 73, 74, 75, 25-31 (bus), 80/86/48 (ses fils), 33-40 (HDMI), 4 (quartz), 15-20 (LEDs), 87/88 (boutons) ; banques d'E/S à 3,3 V **[À VÉRIFIER]** (liste exacte dans les rapports PnR) | rapport 15 §5.2-5.3 ; rapports PnR (sites et banques) | tout est libre sur une carte vide ; LVCMOS33 et LVDS dans la banque 5 marchent déjà sur la carte CPU |
| Broches de la carte CPU | 71, 72 libres ; **41/42 = `usb_dp`/`usb_dm`** (`im1_ref.cst:49-52`) ; après retrait de l'USB local : 42, 49 (`LCD_BL`) et 2 autres libres (4 en tout, relevé du vérificateur) | `im1_ref.cst` ; `im1.rpt.txt` | il faut libérer 41 (§5.6) ; **un bus plus large est impossible** (1 ou 2 broches de reste pour 8 de plus) |
| Fréquences atteintes | carte CPU : `clk_pix` 47,9 MHz (11 niveaux) ; carte E/S : `bus_clk` 93,5 MHz (7 niveaux), USB 48 MHz : 51,07 MHz (14 niveaux) | `im1.rpt.txt` ; `im1_es.tr` (resynthèse `gw_sh` du 15/12/2026 : chiffres identiques) | le moteur à 74,25 MHz (13,47 ns) doit rester sous ≈ 7-8 niveaux de logique : **pipeline** obligatoire ; repli 54 MHz |

**Écarts relevés dans l'existant** (signalés, non corrigés ici sauf mention) :

| Écart | Où | Conséquence / proposition |
|---|---|---|
| La carte CPU est synthétisée **sans fichier de contraintes** : `im1.gprj` n'inclut pas `im1_ref.sdc`, `cmd.do` n'a pas `-sdc` | `FPGA/im1/im1.gprj` ; `impl/pnr/im1.rpt.txt` (« Timing Constraint File --- ») | Gowin invente une horloge `O_sdram_clk_d_4` à 100 MHz et signale 9 violations de setup (pire −2,628 ns) vers `clk_pix` dans `u_bridge/g_neg.*`, et 4 de hold. **[PROPOSITION]** ajouter `im1_ref.sdc` au projet (fiche d'essai, §20.4) ; la synthèse `gw_sh` de ce rapport l'utilise |
| `pll_usb` de la carte CPU ne sert plus (hôte USB local tenu en reset par `REMOTE_MASK[0]`) | `im1_ref.v:2844-2872`, `:2884` | retirée du sommet de synthèse (§5.6) : une rPLL libérée |
| Rapport 15 §5.3 : « `CLK` 77 (sortie par `ODDR`) » | le code fait `assign bus_clk = ~clk_pix` (`im1_ref.v:2928`) | le texte du rapport 15 est inexact ; le code marche sur les cartes (§13.5 du rapport 15). Rien à changer |
| `es_ref.sdc` : commentaire « 12 MHz de la PLL USB » | l'hôte de la carte E/S tourne à 48 MHz (`es_ref.v:23`, rapport de timing) | commentaire seulement |
| PLL TMDS de la carte CPU : VCO à 504 MHz, 0,8 % au-dessus du minimum de 500 | `im1_ref.v:2817-2821` (ODIV_SEL = 4) | **[PROPOSITION]** ODIV_SEL = 8 → VCO 1 008 MHz (non appliqué sur la carte CPU, qui marche) ; appliqué sur la carte graphique en 480p |
| `FPGA/im1/src/im1_ref.v` ≠ `IM-1/im1_ref.v` | 3 lignes : chemins absolus `MONITOR_HEX` (= **monitor_uart.hex**, pas monitor_ref.hex), `EXT_HEX`, `FONT_HEX` | c'est exactement ce que fait `outils/vers_gowin.py` : pas d'autre écart |

---

## 3. Choix de la résolution

Règle de Téo : 1280×720 seulement si (a) le débit TMDS reste dans une limite documentée en grade C8, source citée,
(b) le timing passe à la synthèse, (c) le débit SDRAM suffit ; 640×480 reste toujours disponible par paramètre.

| Critère | Résultat |
|---|---|
| (a) TMDS | 742,5 Mbit/s par paire. La DS226 v1.9.1 ne donne **aucun** débit pour OSER10/TLVDS (écrit tel quel). Deux sources le couvrent : le livre blanc MIPI de Gowin (1,1-1,2 Gbit/s pour GW2A en C8 → 62-68 %) et l'**exemple HDMI officiel de Sipeed pour cette carte** (1280×720, 371,25 MHz, même puce GW2AR-LV18QN88C8/I7). ✅ au sens « limite publiée par le fabricant de la puce + réalisation du fabricant de la carte » ; **[À VÉRIFIER]** dans la DS226 2.7E |
| (b) Timing | Gowin vérifie `clk_pix` (74,25 MHz) et `clk_core` ; il **n'analyse pas** FCLK (371,25 MHz) : seule une mire sur un vrai écran le prouve (§20, essai de l'étape 2). Chiffres : §13 |
| (c) SDRAM | image de rendu 640×360 F16 doublée : balayage = 13,82 Mpx/s / 2 = 6,91 M mots/s = **9,3 %** de 74,25 M cycles/s (≈ 9,8 % en rafale page) ✅ |
| Repli | `VIDEO_720P = 0` : 640×480 à 60 Hz (timings de la carte CPU), même code, même tests |

Conséquence : **1280×720 par défaut**, deux bitstreams livrés (`gfx_720.fs`, `gfx_480.fs`). Si l'écran n'accroche pas en
720p, on charge le bitstream 480p : rien d'autre ne change pour le logiciel (le CPU lit `GFX_STAT[5]`).

---

## 4. Architecture

### 4.1 Vue d'ensemble

```
 Carte CPU                                   Carte graphique
 ┌────────────────────────┐   bus partagé    ┌──────────────────────────────────────────────────────────────┐
 │ CPU → im1r_gbridge ────┼── CLK, RST_N, ──►│ im1gfx_link (esclave, bus_clk)                               │
 │   FIFO de 8 écritures  │   WE, AD[7:0]    │   │ FIFO asynchrone (écritures + demandes de lecture)        │
 │ miroir : VRAM, regs    │◄─ ACK_GFX (71) ──│   ▼                                                          │
 │ vidéo, banques image   │── REQ_GFX (72) ─►│ clk_core 74,25 MHz : registres, VRAM miroir, FIFO de commandes│
 │ fenêtre 0xE000         │◄─ RDY_N_GFX (41)─│   processeur de commandes → 2D | géométrie → setup → parcours │
 │ im1r_bridge (carte E/S)│                  │   arbitre SDRAM (balayage > fenêtre CPU > moteur > auto-test) │
 └────────────────────────┘                  │   contrôleur SDRAM en rafale  ⇄  SDRAM 64 Mbit ×32            │
                                             │   │ tampons de ligne BSRAM (2 horloges)                       │
                                             │   ▼                                                          │
                                             │ clk_pix 74,25 MHz : balayage, couches, palette, TMDS × 3      │
                                             │   OSER10 × 4 (FCLK 371,25 MHz) → TLVDS_OBUF → HDMI 33-40      │
                                             └──────────────────────────────────────────────────────────────┘
```

### 4.2 Horloges

| Horloge | Source | Fréquence 720p / 480p | Sert à |
|---|---|---|---|
| `bus_clk` | broche 77 (`GCLKT_1`), envoyée par la carte CPU | 25,2 MHz | esclave du bus, registres de test, compteurs |
| `clk27` | quartz de la carte (broche 4) | 27 MHz | entrée des 2 PLL, LED 0 |
| `clk_core` | rPLL n°2 : 27 × 11 / 4 (IDIV_SEL = 3, FBDIV_SEL = 10, ODIV_SEL = 8 : PFD 6,75, VCO 594) | 74,25 MHz (repli 54 MHz : 27 × 2, IDIV_SEL = 0, FBDIV_SEL = 1, ODIV_SEL = 16 : VCO 864) | moteur, registres, contrôleur SDRAM (la puce reçoit `~clk_core`) |
| `clk_ser` | rPLL n°1 : 720p 27 × 55 / 4 (IDIV_SEL = 3, FBDIV_SEL = 54, ODIV_SEL = 2 : VCO 742,5) ; 480p 27 × 14 / 3 (IDIV_SEL = 2, FBDIV_SEL = 13, ODIV_SEL = 8 : VCO 1 008) | 371,25 / 126 MHz | FCLK des OSER10 |
| `clk_pix` | `CLKDIV` ÷5 de `clk_ser` | 74,25 / 25,2 MHz | balayage, couches, TMDS |

**Pourquoi deux PLL en 720p, alors que `clk_core` et `clk_pix` valent toutes deux 74,25 MHz ?** (1) La fréquence du
moteur peut descendre à 54 MHz si le timing ne passe pas, sans toucher la norme HDMI ; (2) le même code et les mêmes
bancs servent en 480p, où `clk_pix` vaut 25,2 MHz ; (3) le passage d'horloge ne coûte presque rien : il se fait dans
les BSRAM des tampons de ligne, qui ont deux ports à horloges indépendantes (UG285 §2.1), plus deux synchroniseurs à
bascule ; (4) la rPLL n°2 est libre sur cette carte. Les deux 74,25 MHz viennent de PLL différentes : on les traite
comme **asynchrones**.

Passages d'horloge (tous dans `gfx_ref.sdc` en `set_clock_groups -asynchronous`) :

| De → vers | Moyen |
|---|---|
| bus → cœur | FIFO asynchrone de 16 entrées {lecture?, adresse 16, donnée 16}, pointeurs en code de Gray, 2 bascules de synchro |
| cœur → bus (réponse d'une lecture) | registre de 16 bits + poignée de main à bascule (toggle), 2 bascules de synchro |
| cœur → pixel (données d'image) | BSRAM des tampons de ligne (port A : cœur, port B : pixel) |
| cœur → pixel (registres d'affichage) | copie complète au **début du blanking vertical**, par poignée de main à bascule (aucun mélange de deux valeurs) |
| pixel → cœur (demande de ligne, début du VBLANK) | poignée de main à bascule |
| VRAM miroir, police | BSRAM : écriture côté cœur, lecture côté pixel |

### 4.3 Resets (deux resets séparés)

Sur une carte fille, `bus_rst_n` et `bus_clk` sont **tirés vers le bas** dans le `.cst` (comme `es/es_ref.cst`, lignes
40 et 42) : sans carte CPU, le reset du bus reste actif et son horloge est arrêtée. La carte graphique a donc deux resets :

| Reset | Actif quand | Remet à zéro |
|---|---|---|
| **local** `rst_loc_n` | PLL n°1 **ou** n°2 non verrouillée, **ou** bouton S1 de la carte graphique | balayage, TMDS, mire, contrôleur SDRAM et son auto-test, LEDs d'état |
| **bus** `rst_bus_n` | `bus_rst_n = 0` (synchronisé dans chaque domaine), ou reset local | esclave du bus, FIFO asynchrone, registres, FIFO de commandes, moteur, registres d'affichage |

L'entrée `RESET` des deux rPLL ne reçoit que **S1** (pas `rst_loc_n`, qui dépend lui-même du verrouillage : ce serait une boucle).

Conséquences : sans carte CPU, la carte affiche sa **mire** (§8.3) ; un reset du système (S1 de la carte CPU) ne vide
pas la SDRAM de la carte graphique (le rafraîchissement continue) ; la mire est affichée tant que `bus_rst_n = 0`
**ou** que `bus_clk` ne bat plus (chien de garde dans `clk_pix` : plus aucun front de `bus_clk` vu depuis 2^12 cycles).

**Filtre de `bus_rst_n`** (`im1gfx_rstfilt`, ajouté après les essais sur les vraies cartes, §28.6) : `bus_rst_n` n'est accepté
comme reset que s'il reste à 0 pendant **16 cycles de `clk_core`** de suite (215 ns à 74,25 MHz, 296 ns à 54 MHz), après deux
bascules de synchronisation ; un seul échantillon à 1 relâche le reset. Un parasite plus court sur le fil est donc ignoré. S1
de la carte CPU tient le reset pendant des millisecondes : il est toujours vu.

---

## 5. La liaison

### 5.1 Le paquet de la carte graphique

Mêmes fils, mêmes règles électriques et mêmes règles de protocole que le rapport 15 (§5.4, §6.3 : un seul conducteur
sur `AD`, au moins 1 cycle de silence, réponse tenue 2 cycles par octet, prise au 2e cycle, le CPU ne relance
qu'après la chute d'`ACK` + 1 cycle). Seule différence : **2 octets d'adresse**, parce que la carte graphique reçoit des
adresses de VRAM (0x8000-0x8D7F), de fenêtre (0xA000-0xEFFF) et de registres (0xF0xx).

| Transaction | `REQ_GFX` | Octets sur `AD` pendant `REQ` | Réponse |
|---|---|---|---|
| Écriture | 4 cycles | A[15:8], A[7:0], D[15:8], D[7:0] | `ACK` 2 cycles quand l'écriture est **acceptée** |
| Lecture | 2 cycles | A[15:8], A[7:0] | silence ≥ 1 cycle, puis D[15:8] 2 cycles et D[7:0] 2 cycles avec `ACK` = 1 |

Un paquet d'une autre longueur est compté dans `GFX_ERR`, sans `ACK` (le pont du CPU finit par son délai maximum).

### 5.2 Le pont du CPU : `im1r_gbridge`

- **Écritures postées** : une FIFO de **8** écritures {adresse 16, donnée 16} en bascules (la BSRAM de la carte CPU est à
  44/46). Un `SW` vers la carte graphique coûte **3 cycles** au CPU tant que la FIFO n'est pas pleine ; il n'attend que
  si elle l'est.
- **Lectures bloquantes et ordonnées** : une lecture part après toutes les écritures déjà dans la FIFO (elle voit donc
  leurs effets) ; le CPU attend la réponse (≈ 5 + 12 cycles).
- **Délai maximum** : `GTIMEOUT` = 1 023 cycles (40 µs) par paquet, comme la carte E/S. La carte graphique répond
  toujours en un temps borné : elle ne retient **jamais** l'`ACK` d'une écriture parce que sa FIFO de commandes est
  pleine (le mot est alors perdu et compté, §10.1) ; seule une lecture de la fenêtre 0xE000 attend la SDRAM (au pire
  ≈ 1 000 cycles de `clk_core` = 340 cycles de bus, §9). Côté carte, si une réponse n'est pas prête 768 cycles de bus
  après la chute de `REQ` (< `GTIMEOUT`), l'esclave abandonne et reste muet : il ne conduit jamais `AD` après que le pont
  a abandonné. Au-delà du délai : écriture perdue, lecture = 0x0000 avec `rfail` = 1, `LINK_STAT[3]` = 1, et le pont
  **vide sa FIFO d'écritures postées** (carte en panne : elles sont perdues). Un accès du CPU n'attend donc jamais plus
  d'un délai (40 µs) plus le paquet en cours, et la carte E/S jamais plus d'un paquet graphique.
  *Corrigé le 15/12 après la relecture du vérificateur* : la v0.1 retenait l'`ACK` quand la FIFO de commandes était pleine,
  avec un délai de 2,6 ms ; une seule commande (`CLEAR` 640×360 ≈ 3,1 ms) pouvait dépasser ce délai : mot perdu en
  silence, flux de commandes décalé, carte E/S bloquée 2,6 ms (la FIFO de réception de l'UART déborde en 1,39 ms).
- **Carte absente** (`RDY_N_GFX` = 1, tirage interne vers le haut) : écritures **jetées sans attente**, lectures = 0x0000
  tout de suite (aucune valeur 0xFFFF : un programme qui attend « FIFO de commandes non pleine » ou « moteur libre »
  ne se bloque pas ; il lit `GFX_STAT[0] = 0` = carte absente).
- **Partage du bus** avec `im1r_bridge` (carte E/S) : un paquet à la fois sur `AD`/`WE`. `im1r_bridge` reçoit une entrée
  `bus_free` : il ne lance un paquet que si elle vaut 1 (le banc `tb_link.v` la relie à 1 : comportement identique au
  rapport 15). `im1r_gbridge` ne lance un paquet que si `im1r_bridge` est au repos. Si les deux attendent, **la carte E/S
  passe d'abord** (le CPU est bloqué sur elle, alors que les écritures postées ne bloquent personne).

Coût : une écriture occupe le bus 12 cycles (4 octets + `ACK` + silence) → ≈ 2,1 M écritures/s au plus. Une boucle de
copie `LW` (RAM) + `SW` (carte graphique) + `ADDI` + `CMP` + `BNE` ≈ 17 cycles par mot (le pont suit) : une image 4 bits
(9 216 mots) passe en ≈ 6,2 ms, un triangle `TRI_2D` (13 mots) en ≈ 6 µs.

Variante écartée : registre d'adresse + port de données auto-incrémenté avec le paquet de 3 octets de la carte E/S
(11 cycles de bus par mot au lieu de 12) : chaque écriture miroir à une adresse quelconque coûterait **deux** paquets,
et les fenêtres ne seraient pas adressables directement.

### 5.3 Adresses vues par la carte graphique

| Adresses (CPU) | Sens | Étape | Rôle sur la carte graphique |
|---|---|---|---|
| 0x8000-0x8BFF | É (miroir) | 2 | VRAM miroir 3 072 mots (texte 80×30 : 0x8000-0x895F ; image 1 bit : tout) |
| 0x8C00-0x8D7F | É (miroir) ; L si `CPU_VIDEO = 0` | 8 / 11 | attributs de couleur par case |
| 0xA000-0xDFFF | É (miroir) | 8 | fenêtres SDRAM du CPU, seulement quand la banque est une banque de l'image 4 bits (`FB_BANK0` … +3) |
| 0xE000-0xEFFF | L/É | 3 | **fenêtre sur la SDRAM de la carte graphique** : mot de 16 bits n° `GWIN_BANK` × 4 096 + (A − 0xE000) |
| 0xF010-0xF017 | É (miroir) | 2 (texte), 8 (autres modes) | registres vidéo (`CURSOR_POS`, `CURSOR_CTRL`, `VID_MODE`, `VID_COLORS`, `FB_SHOW`, `PAL_ADDR`, `PAL_DATA`) |
| 0xF060-0xF061 | É (miroir) | 8 | `BANK0`, `BANK1` (pour placer les écritures miroir des fenêtres) |
| 0xF0A0-0xF0BF | L/É | 1 et suivantes | registres de la carte graphique (§6.2) |
| autres | — | — | écriture ignorée, lecture 0x0000 |

### 5.4 Le miroir

Côté CPU, une écriture dans une zone « miroir » est faite **en local comme avant** (1 cycle) **et** postée vers la carte
graphique. Les lectures restent **locales** (`VID_FRAME`, `FB_SHOW`, la VRAM…). Conséquences :

- moniteur, vi, cube, cube_mv, couleurs, arcenciel s'affichent sur la carte graphique **sans modification** ;
- sans carte graphique, rien ne change (écritures jetées) ; aucune boucle d'attente sur `VID_FRAME` ou `FB_SHOW`
  (play.asm l.308-352 et 437-442, gif.asm l.292-331) ne peut se bloquer, puisque ces registres sont lus en local ;
- en 480p, l'image de la carte graphique doit être **identique pixel pour pixel** à celle de la carte CPU : c'est le
  test le plus fort des bancs (la vidéo de la carte CPU est le modèle de référence) ;
- limite : le balayage de la carte graphique n'est pas calé sur celui du CPU (quartz différents). Pour le double tampon
  de l'image 4 bits (`FB_SHOW`), PLAY et GIF attendent en plus `GFX_STAT[7]` quand la carte est présente (étape 8),
  sinon l'écran de la carte graphique peut montrer une image déchirée pendant au plus une trame.

Paramètre `GFX_MIRROR` de `im1r_core` (bit = zone envoyée) : [0] VRAM 0x8000-0x8BFF + registres 0xF010-0xF017 ;
[1] attributs 0x8C00-0x8D7F ; [2] `BANK0`/`BANK1` + fenêtres SDRAM des banques `FB_BANK0` … +3.

### 5.5 Paramètres côté carte CPU

| Paramètre (`im1r_core` / `im1r_top`) | Défaut `im1r_core` | `im1r_top` | Rôle |
|---|---|---|---|
| `GFX_MASK` | 0 | `16'h0C00` | bit n = 1 → registres 0xF0n0-0xF0nF sur la carte graphique (0xF0Ax, 0xF0Bx) |
| `GFX_MIRROR` | 0 | `3'b001` (étapes 2-7), `3'b111` (étape 8) | zones miroir (§5.4) |
| `GFX_WIN` | 0 | 1 (à partir de l'étape 3) | 0xE000-0xEFFF vers la carte graphique |
| `CPU_VIDEO` | 1 | 1 | 0 = vidéo de la carte CPU retirée (étape 11) |

Avec les défauts de `im1r_core` (tout à 0), l'IM-1 est **exactement** celui d'avant : tous les anciens bancs passent.

`LINK_STAT` (0xF0F0, local) : [0] carte E/S prête, [1] délai dépassé côté E/S, **[2] carte graphique prête**, **[3] délai
dépassé côté graphique** ; [1] et [3] sont remis à 0 par la lecture.

### 5.6 Broches de la carte CPU : libérer 41 et 42

41 et 42 portent encore `usb_dp`/`usb_dm` (`im1_ref.cst:49-52`), un hôte USB qui ne sert plus depuis l'étape 3 du rapport 15.
On ne les « parque » pas sur 52/53 : ces broches vont au connecteur HDMI (EDID), qui reste en service sur la carte CPU
(rapport 15 §5.2). Donc :

- dans `im1r_top`, les ports `usb_dp`, `usb_dm`, `pll_usb` et `clk_usb` sont sous `` `ifdef IM1_SIM `` (et pas sous
  `` `ifdef IM1_NO_LOCAL_USB ``) : les bancs qui câblent `usb_dp` compilent sans changement ; **en synthèse**, l'hôte USB
  local reçoit `clk_usb = 0` et reste en reset (la synthèse le retire), `pll_usb` disparaît ;
- `im1_ref.cst` : les lignes `usb_dp`/`usb_dm` sont retirées ; 41 → `bus_rdy_n_gfx` (PULL_MODE = UP), 71 → `bus_ack_gfx`
  (DOWN), 72 → `bus_req_gfx` ;
- gain : broches 41 et 42, une rPLL (carte CPU : 1/2) ;
- la macro `IM1_NO_LOCAL_USB` simule la **vue de synthèse** : banc `tb_top_sansusb` (moniteur + clavier de la carte E/S).

**Câblage** : CPU 72 → 80 de la carte graphique, CPU 71 ← 86, CPU 41 ← 48. **Jamais** ces fils vers 71/72 de la carte E/S,
qui y a son 2e port USB (`es/es_ref.cst:83-86`).

---

## 6. Registres

### 6.1 Registres vidéo hérités (miroir)

Mêmes bits que sur la carte CPU (`im1_ref.v:2544-2574`, rapports 09, 11, 12) : `CURSOR_POS` 0xF010 [11:0],
`CURSOR_CTRL` 0xF011 ([0] visible, [1] clignotant), `VID_MODE` 0xF012 ([0] graphique, [1] couleur par case,
[2] image 4 bits, [3] palette programmable), `VID_COLORS` 0xF013 ({fond[7:4], encre[3:0]}, 0x0F au reset), `FB_SHOW`
0xF015 ([0] image demandée), `PAL_ADDR` 0xF016, `PAL_DATA` 0xF017 (12 bits, `PAL_ADDR` + 1 après écriture).
Valeurs au reset du bus identiques à la carte CPU.

### 6.2 Registres de la carte graphique (0xF0A0-0xF0BF)

| Adresse | Nom | L/É | Bits |
|---|---|---|---|
| 0xF0A0 | `GFX_ID` | L | 0x6F01 (« 6F » ≈ GF, version 01) |
| 0xF0A1 | `GFX_STAT` | L | [0] carte prête (toujours 1 ; une lecture ratée rend 0), [1] moteur occupé (commande en cours ou FIFO non vide), [2] FIFO de commandes vide, [3] `SWAP` en attente, [4] SDRAM prête (auto-test réussi), [5] 1 = 720p, [6] balayage dans le blanking vertical, [7] image 4 bits : image affichée = image demandée (étape 8), [8] auto-test fini, [9] erreur d'auto-test, [10] au moins un mot de commande perdu (FIFO pleine, §10.1 ; remis à 0 par la lecture de `GFX_LOST`), [11] une ligne d'image est arrivée en retard (§23), [12] = 1 constant : la carte connaît `LINE_V` (0x1F, §29) ; [15:13] lisent 0 |
| 0xF0A2 | `GFX_FREE` | L | places libres dans la FIFO de commandes (0 … 1 024) |
| 0xF0A3 | `GFX_CMD` | É | mot poussé dans la FIFO de commandes (§10) |
| 0xF0A4 | `GFX_VFRAME` | L | +1 au début de chaque blanking vertical de la carte graphique |
| 0xF0A5 | `GFX_TEST` | L/É | registre de test 16 bits (domaine du bus) |
| 0xF0A6 | `GFX_CNT` | L | paquets corrects reçus (domaine du bus) ; la lecture de `GFX_CNT` est elle-même comptée **avant** que la valeur soit rendue (comme `im1es_link`) |
| 0xF0A7 | `GFX_ERR` | L | paquets mal formés + transactions abandonnées par la carte (réponse pas prête 768 cycles après `REQ`, §5.2) (domaine du bus) |
| 0xF0A8 | `GWIN_BANK` | L/É | [9:0] page de 4 096 mots de la fenêtre 0xE000 |
| 0xF0A9 | `GFX_DISP` | L/É | [1:0] couche : 0 = modes hérités, 1 = image F16, 2 = mire ; [2] image ×2 ; [3] texte hérité **par-dessus** l'image (fond transparent) |
| 0xF0AA | `DISP_BASE_H` | L/É | [5:0] = bits 21-16 de l'adresse (en mots de 16 bits) de l'image affichée |
| 0xF0AB | `DISP_BASE_L` | L/É | bits 15-0 (bit 0 forcé à 0) |
| 0xF0AC | `DISP_W` | L/É | largeur de l'image en pixels (paire ; c'est aussi le pas d'une ligne) |
| 0xF0AD | `DISP_H` | L/É | hauteur en lignes |
| 0xF0AE | `GFX_SDCAL` | L/É | [1:0] `rd_extra`, [2] front de capture (0 montant, 1 descendant) ; en écriture [15] = relancer l'auto-test (efface la SDRAM) |
| 0xF0AF | `GFX_LEDS` | L/É | [6] = 1 : LEDs = [5:0] ; 0 : LEDs d'état (§8.5) |
| 0xF0B0 | `GFX_REJ` | L | triangles rejetés (§11.2), remis à 0 à la lecture |
| 0xF0B1 | `GFX_PIX` | L | pixels écrits par le moteur ÷ 256 (mesure de débit), remis à 0 à la lecture |
| 0xF0B2 | `GFX_CERR` | L | commandes inconnues sautées (§10.1), remis à 0 à la lecture |
| 0xF0B3 | `GFX_LOST` | L | mots de commande perdus (FIFO pleine), remis à 0 à la lecture |
| 0xF0B4-0xF0BF | — | — | réservés (lecture 0) |

Valeurs au reset du bus : `GFX_TEST` = 0, `GFX_DISP` = 0 (modes hérités), `DISP_BASE` = 0, `DISP_W` = 640, `DISP_H` = 360 (720p)
ou 480 (480p), `GWIN_BANK` = 0, `GFX_LEDS` = 0, compteurs à 0 ; moteur : état 0x0003, `KEY` = 0, matrice identité
(m00 = m11 = m22 = 16 384, le reste 0, t = 0), vue cx = cy = 0, f = 256, K = 256, NEAR = 1. `GFX_SDCAL` dépend du **reset
local** (pas du reset du bus) : valeur du paramètre `SDCAL_INIT` à la mise sous tension, un réglage trouvé survit au reset
du système. Les registres déjà décodés mais dont l'étape n'est pas faite se lisent et s'écrivent sans effet ; les bits
de `GFX_STAT` pas encore faits lisent 0. La **mire** est montrée tant que le bus est en reset (§4.3),
ou si `GFX_DISP[1:0]` = 2.

---

## 7. La mémoire de la carte

### 7.1 SDRAM : adresses

La SDRAM fait 4 M mots de 16 bits (2 M mots de 32 bits). Toutes les adresses de ce rapport sont des **adresses de mots
de 16 bits sur 22 bits** (`A16`), comme dans `im1r_sdram`. Mot de 32 bits n° `A16 >> 1`, moitié `A16[0]` (0 = bits 15-0).
Pour la puce : colonne = `A16[8:1]`, banque = `A16[10:9]`, ligne = `A16[21:11]` (même découpage que `im1r_sdram`,
`im1_ref.v:1826-1828`) : une ligne de SDRAM (page) contient 256 mots de 32 bits = 512 pixels, et les pages successives
tournent sur les 4 banques.

### 7.2 Formats

| Format | Un mot de 16 bits = | Adresse du pixel (x, y) | Usage |
|---|---|---|---|
| **F16** | un pixel RGB565 : [15:11] R, [10:5] V, [4:0] B | `base + y × W + x` | images, cibles de dessin 2D/3D, affichage |
| **Z16** | une profondeur, 0 = infiniment loin, 65 535 = le plus proche | `zbase + y × W + x` | Z-buffer (plan séparé) |
| **L4** | 4 pixels de 4 bits (bits 15-12 = pixel de gauche) | rapport 12 | image 4 bits héritée, banques 504-507 |

Conversion RGB565 → 8 bits par composante pour le TMDS : R8 = {R5, R5[4:2]}, V8 = {V6, V6[5:4]}, B8 = {B5, B5[4:2]}.
Une **surface** = (base, largeur W paire = pas, hauteur H) ; les bases sont paires.

Placement recommandé (720p, 640×360) : couleur n°0 à `A16` = 0x000000, couleur n°1 à 0x040000, Z à **0x080200** :
le plan Z est décalé d'une banque (+ 512 mots de 16 bits) par rapport aux plans couleur, donc la couleur et le Z d'un
même pixel sont toujours dans **deux banques différentes** (les deux lignes de SDRAM peuvent rester ouvertes).
Banques 504-507 (`A16` 0x3F0000-0x3F7FFF) : image 4 bits héritée, comme sur la carte CPU.

### 7.3 Débit SDRAM : pourquoi un Z séparé

À `clk_core` = 74,25 MHz, il y a 74,25 M cycles de SDRAM par seconde ; le rafraîchissement en prend ≈ 0,6 %.

| Poste (60 images/s) | {Z, couleur} dans un mot de 32 bits (F32Z) | **Z séparé (F16 + Z16)** |
|---|---|---|
| Balayage 640×360 (13,82 Mpx/s) | 13,82 M mots/s : 18,6 % (≈ 19,6 % en rafale page ; **33 %** en BL8, efficacité 8/14) — le Z est relu pour rien | 6,91 M mots/s : **9,3 %** (≈ 9,8 % en rafale page) |
| Effacement par image | 230 400 mots → 19,6 % | Z seul 115 200 mots → **9,8 %** (la couleur n'est effacée que si la scène ne couvre pas l'écran : + 9,8 %) |
| Reste pour le rendu | ≈ 60 % ≈ 44 M cycles | ≈ 70-80 % ≈ 52-59 M cycles |
| Coût d'une travée de 30 pixels | lecture 30 + écriture 30 + 2 × 8 de mise en route = 76 cycles (2,5 c/px) | lecture Z 15 + écriture Z 15 + écriture couleur 15 + 3 × 7 = 66 cycles (2,2 c/px) |
| Pixels testés par seconde | ≈ 17,6 M (1,3 fois l'écran à 60 img/s) | **≈ 24-27 M** (1,7 à 2 fois l'écran) |

**Retenu : Z séparé**, aussi parce qu'il n'y a plus qu'**un** format à afficher (F16) et que le CPU lit/écrit une image
naturellement (1 mot = 1 pixel). F32Z est abandonné.

### 7.4 BSRAM de la carte (prévision)

| Usage | Taille | Blocs |
|---|---|---|
| VRAM miroir (3 mémoires de 1 024 × 16 : une seule de 3 072 mots prenait 4 blocs) | 3 072 × 16 | 3 |
| Attributs miroir | 384 × 16 | 1 |
| Police 8×16 (un port, lu 2 fois par pixel en 720p, §8.2) | 4 096 × 8 | 2 |
| Tampons de ligne image F16 (2 × 1 280 pixels, 2 horloges) | 2 560 × 16 | 3 |
| Tampon de ligne image 4 bits (2 × 64 mots) | 128 × 16 | 1 |
| FIFO de commandes | 1 024 × 16 | 1 |
| Tampon de travée du moteur (Z lus, 2 × 256) | 512 × 16 | 1 |
| Tampon de `BLIT` (une ligne source) | 512 × 16 | 1 |
| Cache de sommets (256 × 4 mots) | 1 024 × 16 | 1 |
| **Total** | | **14** (+ réserve) sur 46 ; ≥ 10 blocs gardés pour le GAO |

---

## 8. Vidéo

### 8.1 Balayages

| | 1280×720 (`VIDEO_720P = 1`) | 640×480 (`VIDEO_720P = 0`) |
|---|---|---|
| Horloge pixel | 74,25 MHz | 25,2 MHz |
| Total | 1 650 × 750 | 800 × 525 |
| Synchro H | pixels 1 390-1 429 (palier avant 110, synchro 40, palier arrière 220), **positive** | 656-751, négative (comme la carte CPU) |
| Synchro V | lignes 725-729 (5, 5, 20), **positive** | 490-491, négative |
| Image/s | 60,00 | 60,0 |

Paramètre `SIM_PETIT` (bancs seulement) : balayage réduit (actif 160×90, total 200×100, synchro H 170-179, synchro V
lignes 93-94, positives) pour les bancs qui ne regardent que la mécanique (mire, passages d'horloge, `SWAP`) ; les bancs d'image utilisent le vrai format.

### 8.2 Couches

1. **Modes hérités** (`GFX_DISP[1:0]` = 0) : comme la carte CPU (`im1r_video`, `im1_ref.v:754-958`) : texte 80×30, image
   1 bit 256×192, couleur par case, image 4 bits 256×144, palette CGA ou programmable, curseur clignotant (bit 5 du
   compteur d'images, soulignement).
   - 480p : **identique** à la carte CPU, pixel pour pixel.
   - 720p : texte en cellules de **16×24** : ×2 en horizontal ; en vertical, la ligne de sortie k (0 … 23) de la cellule
     vaut `police[ligne ⌊2k/3⌋] OU police[ligne ⌊(2k+1)/3⌋]`. Les deux lignes sont lues l'une après l'autre par le
     **seul port** de la ROM de police : en 720p un pixel de police dure 2 cycles (×2 horizontal), ligne ⌊2k/3⌋ au cycle
     pair, ⌊(2k+1)/3⌋ au cycle impair, OU gardé 1 cycle. (Prévu d'abord avec les deux ports lus ensemble : la synthèse
     recopie alors la ROM, 4 blocs au lieu de 2 ; mesuré à l'étape 2.) Le curseur occupe les lignes k où ⌊(2k+1)/3⌋ ≥ 14 (k = 21-23). 80 × 16 = 1 280,
     30 × 24 = 720 : plein écran.
     *Pourquoi* : un simple ×1,5 « au plus proche » répète une ligne sur deux : un trait horizontal fait 1 ou 2 lignes
     selon sa position, l'écriture paraît inégale. Avec le OU, chaque ligne de la police couvre exactement 2 lignes de
     sortie (les voisines partagent la 3e) : **tous les traits font 2 lignes**, les espaces d'une ligne en font 1.
     Options comparées : police 8×24 fabriquée hors ligne par « ×3 puis OU deux à deux » (même image, **+1 BSRAM**) ;
     interligne de 8 lignes vides (pas de BSRAM, mais glyphes de 16×16 écrasés) ; **retenu : OU en direct, 0 BSRAM de plus**.
   - 720p, image 1 bit et couleur par case : ×3, centrée (768×576 à partir de (256, 72)), bordure = couleur de fond ;
     image 4 bits 256×144 : **×5 = 1 280×720**, plein écran.
2. **Image F16** (`GFX_DISP[1:0]` = 1) : surface (`DISP_BASE`, `DISP_W`, `DISP_H`) affichée ×1 ou ×2 (`GFX_DISP[2]`),
   centrée ; hors de l'image : noir. 720p : 640×360 ×2 ou 1 280×720 ×1 ; 480p : 640×480 ×1 ou 320×240 ×2.
   Le balayage lit **chaque ligne de l'image une seule fois** (rafales page) dans un tampon de ligne, qui sert aux 2
   lignes de sortie en ×2.
3. **Texte par-dessus** (`GFX_DISP[3]` = 1) : les pixels « allumés » du texte hérité (glyphe ou curseur) sont dessinés
   dans leur couleur d'encre ; le fond est transparent.

### 8.3 La mire

Affichée tant que le bus est en reset (§4.3) ou si `GFX_DISP[1:0]` = 2 : 8 bandes verticales de même largeur (blanc,
jaune, cyan, vert, magenta, rouge, bleu, noir, à 100 % : composantes 0x00 ou 0xFF), un cadre blanc d'un pixel sur le
bord de l'image active. Elle ne dépend ni de la SDRAM, ni du bus, ni de la carte CPU.

### 8.4 Double tampon

Commande `SWAP` (§10.2) : la nouvelle base d'affichage est prise **au début du prochain blanking vertical** ; avec
p[0] = 1, le moteur n'exécute aucune commande suivante tant que l'échange n'a pas eu lieu (il ne dessine donc jamais dans
l'image encore affichée) ; avec p[0] = 0 (un seul tampon) il continue. `GFX_STAT[3]` = 1 jusqu'à l'échange. Les écritures directes de `DISP_BASE_H/L` prennent effet au prochain
blanking vertical aussi (copie des registres d'affichage, §4.2).

### 8.5 LEDs de la carte graphique (allumées = vrai)

| LED | Sens |
|---|---|
| 0 | clignote à ≈ 1 Hz : quartz 27 MHz vivant |
| 1 | PLL vidéo verrouillée |
| 2 | PLL du cœur verrouillée |
| 3 | auto-test SDRAM réussi |
| 4 | bus actif : `bus_clk` bat et `bus_rst_n` = 1 |
| 5 | activité : un paquet reçu (allongée à ≈ 50 ms) |

---

## 9. Contrôleur SDRAM de la carte

- Horloge de la puce : `~clk_core` (décision D7 du rapport 08) ; CL = 2 ; délais en cycles **calculés à partir de
  `CLK_HZ`** comme `im1r_sdram` : n = ⌈t / T⌉ (au moins 1) pour tRCD, tRP, tRC, tRAS ; tWR = 2 cycles ; rafraîchissement
  toutes les 14 µs (64 ms / 4 096 moins 10 %). À 74,25 MHz : n_RCD = n_RP = 2, n_RAS = 4, n_RC = 6 ; à 54 MHz :
  n_RCD = n_RP = 2, n_RAS = 3, n_RC = 4. Une ligne reste ouverte au moins n_RAS puis se referme en n_RP : l'écart entre deux
  ACTIVE d'une même banque vaut donc max(n_RC, n_RAS + n_RP) (5 à 54 MHz, où n_RAS + n_RP > n_RC). tRRD (ACTIVE de deux
  banques différentes) = 14 ns (fiche EM638325 Rev 1.4, p.18, grade -7 ; même valeur dans `sdram/sdram_model.v`), soit
  2 cycles à 74,25 MHz et 1 à 54 MHz (§22). Le grade de la puce du GW2AR-18 n'est pas connu **[À VÉRIFIER]**.
- **Capture des lectures réglable** (`GFX_SDCAL`) : front montant ou descendant de `clk_core`, plus `rd_extra` = 0-3 cycles.
  À 74,25 MHz, la donnée de la puce est valable de ≈ T/2 + T + tAC (6 ns) à ≈ T/2 + 2T + tOH (2 ns) après la commande,
  soit ≈ 26 à 36 ns plus les retards des fils : le front descendant (33,7 ns) tombe au milieu, le front montant
  (26,9 ns) est trop tôt → valeur de départ `SDCAL_INIT` = front descendant, `rd_extra` = 0 **[À VÉRIFIER]** sur la carte
  (l'auto-test le dit, §9 fin).
- **Rafales** : les clients demandent (adresse de départ, nombre de mots de 32 bits 1-256 **dans une seule page**) ;
  le contrôleur ouvre la ligne, enchaîne les lectures ou écritures (mode « page entière » + BURST TERMINATE, ou BL = 8
  enchaînées), et referme. Masque d'écriture par moitié de 32 bits (DQM par octet : {m1, m1, m0, m0}).
- **Arbitre**, par priorité : (1) balayage (lecture d'une ligne d'image dans le tampon, doit finir avant la ligne) ;
  (2) fenêtre du CPU (1 mot de 16 bits) ; (3) moteur ; (4) auto-test. Le rafraîchissement passe entre deux rafales.
- **Auto-test** au reset local (pas au reset du bus) : écriture d'un motif dépendant de l'adresse sur `SELFTEST_WORDS`
  mots (toute la SDRAM sur la carte, ≈ 60 ms ; quelques milliers en simulation), relecture, résultat dans `GFX_STAT[4,8,9]`
  et la LED 3. Relancé par `GFX_SDCAL[15]` (pour essayer un autre réglage de capture sans resynthèse).

---

## 10. Jeu de commandes

### 10.1 Format

Les commandes sont écrites mot par mot dans `GFX_CMD` (0xF0A3) et passent par une FIFO de 1 024 mots. En-tête :
[15:8] = code, [7:0] = paramètre ; la longueur est **fixe** pour chaque code. Une commande inconnue est sautée (son
en-tête seul) et comptée dans `GFX_CERR` (`GFX_ERR` ne compte que les incidents du bus : paquets mal formés, transactions abandonnées).

**Contrôle de flux par le programme** : la carte n'attend jamais (§5.2). Un mot écrit dans `GFX_CMD` quand la FIFO est
pleine est **perdu** : `GFX_LOST` + 1 et `GFX_STAT[10]` = 1 (collant jusqu'à la lecture de `GFX_LOST`). Règle : lire
`GFX_FREE`, puis écrire au plus ce nombre de mots avant de le relire (une lecture coûte ≈ 17 cycles). Un mot perdu
désynchronise le flux : c'est une faute du programme, signalée, pas un cas normal.

Coordonnées entières des commandes 2D : 16 bits signés, en pixels. Couleurs : RGB565.

### 10.2 Commandes 2D et générales

| Code | Nom | Mots | Paramètres | Effet exact |
|---|---|---|---|---|
| 0x00 | `NOP` | 1 | — | rien |
| 0x01 | `SET_TARGET` | 5 | p[1:0] : 0 = cible couleur, 1 = plan Z, 2 = source (BLIT) ; base_h ([5:0]), base_l, W, H | fixe une surface ; pour le plan Z, W et H sont ignorés (ceux de la cible couleur servent) |
| 0x02 | `CLEAR` | 3 | p[0] : couleur, p[1] : Z ; couleur, z | remplit toute la cible (W × H) |
| 0x03 | `FILL_RECT` | 6 | x, y, w, h, couleur | rectangle [x, x+w) × [y, y+h) découpé à la cible ; w ≤ 0 ou h ≤ 0 : rien |
| 0x04 | `LINE` | 6 | x0, y0, x1, y1, couleur | **Bresenham exact de `outils/test_cube_emu_model.py:7-21`** (dx = |x1−x0|, dy = −|y1−y0|, err = dx + dy, e2 = 2·err) ; les pixels hors de la cible ne sont pas écrits |
| 0x05 | `BLIT` | 7 | p[0] : transparence ; sx, sy, w, h, dx, dy | copie de la source vers la cible ; un pixel n'est copié que si sa source **et** sa destination sont dans leurs surfaces ; résultat **comme si toute la source était lue avant d'écrire** quand source et cible sont la **même surface** (recouvrement permis) ; deux surfaces différentes qui se recouvrent en mémoire : résultat non défini ; avec p[0], un pixel source égal à `KEY` n'est pas écrit (sprite) |
| 0x06 | `SET_KEY` | 2 | couleur | couleur transparente des BLIT p[0] = 1 |
| 0x07 | `SWAP` | 3 | p[0] : 1 = le moteur attend l'échange, 0 = il continue ; base_h, base_l | nouvelle base d'affichage, prise au début du prochain blanking vertical (§8.4) ; avec p[0] = 0 (un seul tampon), le moteur n'attend pas |
| 0x08 | `WAIT_VBL` | 1 | — | attend le début du prochain blanking vertical |
| 0x09 | `SET_STATE` | 2 | mot d'état : [0] test Z, [1] écriture Z, [2] Gouraud, [3] élimination des faces arrière | défaut au reset : 0x0003 |

### 10.3 Commandes 3D

| Code | Nom | Mots | Paramètres |
|---|---|---|---|
| 0x10 | `TRI_2D` | 13 | 3 × (x S12.4, y S12.4, z 16 bits non signé, couleur RGB565) : triangle déjà en coordonnées d'écran |
| 0x11 | `SET_MATRIX` | 13 | m00 m01 m02 m10 m11 m12 m20 m21 m22 (Q2.14 signés), tx ty tz (16 bits signés) |
| 0x12 | `SET_VIEW` | 6 | cx, cy (S12.4), f (bits [9:0] : focale en pixels, 0-1 023), K (16 bits non signé), NEAR (bits [14:0], 0-32 767 ; ze ≤ NEAR est rejeté, donc ze ≥ 1 dans toute division) |
| 0x13 | `VERTEX` | 5 | p = n° (0-255) ; x, y, z (16 bits signés, repère de l'objet), couleur |
| 0x14 | `TRI` | 2 | p = i0 ; mot = {i1[15:8], i2[7:0]} : triangle des sommets i0, i1, i2 du cache |
| 0x1F | `LINE_V` | 2 | p = i0 ; mot = {i1[15:8], i2[7:0]} : trait i0 → i1 (couleur de i0), puis, si i2 ≠ i1, trait i1 → i2 (couleur de i1) ; annoncée par `GFX_STAT[12]` (§29) |

Règles exactes : §11 (et §29 pour `LINE_V`).

---

## 11. Le pipeline 3D (règles exactes, bit à bit)

Le modèle Python `outils/gfx_model.py` applique **exactement** ces règles ; le RTL doit donner la même image. Toutes les
valeurs sont des entiers ; `>>` = décalage arithmétique (vers −∞, comme `>>>` en Verilog sur un signé) ; `floor_div(n, d)`
= division entière arrondie vers −∞, avec d > 0.

### 11.1 Géométrie (`VERTEX`, puis `TRI`)

Pour chaque sommet `VERTEX` (x, y, z, c) :
```
xe = sat16( ((m00·x + m01·y + m02·z + 8192) >> 14) + tx )        (m·· en Q2.14 ; sat16 = saturation à [−32 768, 32 767])
ye = sat16( ((m10·x + m11·y + m12·z + 8192) >> 14) + ty )
ze = sat16( ((m20·x + m21·y + m22·z + 8192) >> 14) + tz )
```
Projection (faite au `VERTEX` si ze > NEAR) ; le cache garde (xs, ys, zs, c) et deux drapeaux : « derrière » (ze ≤ NEAR) et
« hors format » (ci-dessous) :
```
qx = sgn(xe·f) · floor_div(|xe·f|·16 + (ze >> 1), ze)        (division arrondie au plus proche, sur la valeur absolue)
qy = sgn(ye·f) · floor_div(|ye·f|·16 + (ze >> 1), ze)
xs = cx + qx ;  ys = cy − qy                                  (S12.4 ; y de l'écran vers le bas)
zs = min(65 535, floor_div(K · 65 536, ze))                    (1/z est affine à l'écran : l'interpolation linéaire est juste)
```
Le sommet projeté est « hors format » si xs ou ys sort de [−32 768, 32 767], c'est-à-dire x ou y < −2 048 ou ≥ +2 048 pixels
(−2 048 px exactement est valide ; correction de l'étape 7 : la première version disait « |x| ou |y| ≥ 2 048 », qui rejetait
aussi −2 048 ; le modèle et le RTL suivent l'intervalle).
Les divisions se font avec un diviseur séquentiel (aucune table) : le résultat ne dépend pas de l'implémentation.

### 11.2 Rejets (triangle entier) — compteur `GFX_REJ`

Un `TRI` est rejeté si l'un de ses sommets a **ze ≤ NEAR** (pas de découpage contre le plan proche : rejet du triangle
entier) ou est **hors format S12.4**. Puis, pour `TRI` et `TRI_2D` : rejet si D = 0, ou si D < 0 avec l'élimination des
faces arrière active. Chaque rejet ajoute 1 à `GFX_REJ`. La boîte englobante est **découpée** à la cible (pas de rejet).

### 11.3 Setup

Sommets (x_i, y_i) en S12.4, attributs z_i (16 bits), couleur c_i (RGB565 → R8, V8, B8 par recopie des bits de poids fort).
```
D = (x1 − x0)·(y2 − y0) − (x2 − x0)·(y1 − y0)
si D < 0 (et pas d'élimination) : échanger les sommets 1 et 2 → D > 0
Pour (i, j, k) ∈ {(0,1,2), (1,2,0), (2,0,1)} :  A_i = y_j − y_k ;  B_i = x_k − x_j
   E_i(S) = (x_k − x_j)·(S_y − y_j) − (y_k − y_j)·(S_x − x_j)      (E_i = 0 sur l'arête jk, E_i(v_i) = D)
   haut-gauche_i = (A_i > 0) ou (A_i = 0 et B_i > 0)
Point d'échantillonnage du pixel (px, py) : S = (16·px + 8, 16·py + 8)
Pixel dedans ⇔ pour i = 0, 1, 2 : E_i(S) > 0, ou E_i(S) = 0 et haut-gauche_i
Boîte : px_min = max(0, (min x_i − 8 + 15) >> 4) ; px_max = min(W − 1, (max x_i − 8) >> 4) ; idem en y avec H
```
Attributs u ∈ {z, R8, V8, B8} (Gouraud ; en ombrage plat, seulement z, et la couleur = c0 **après** échange éventuel) :
```
gx_u = floor_div( 16·65 536·((u1 − u0)·A_1 + (u2 − u0)·A_2), D )        (pente par pixel, 16 bits de fraction)
gy_u = floor_div( 16·65 536·((u1 − u0)·B_1 + (u2 − u0)·B_2), D )
o_u  = wrap48( u0·65 536 + ((gx_u·(16·px_min + 8 − x0) + gy_u·(16·py_min + 8 − y0)) >> 4) )
u(px, py) = wrap48( o_u + (px − px_min)·gx_u + (py − py_min)·gy_u )
wrap48(v) = v ramené dans [−2^47, 2^47) modulo 2^48 ; gx_u et gy_u sont eux aussi pris wrap48 après la division ; le produit
entre parenthèses est exact (le RTL peut le calculer modulo 2^52 : (P mod 2^52) >> 4 a les mêmes 48 bits de poids faible)
valeur du pixel = min(max(u >> 16, 0), 65 535) pour z ; min(max(u >> 16, 0), 255) pour R8, V8, B8
couleur écrite = {R8[7:3], V8[7:2], B8[7:3]}
```
Le RTL calcule `u` par additions successives (ligne par ligne, pixel par pixel) : c'est **exactement** la même valeur
que la formule directe (que des additions entières). L'ordre de parcours ne change pas l'image (un triangle ne se
recouvre pas lui-même ; les triangles sont faits dans l'ordre d'arrivée).

### 11.4 Test Z et écriture

Si test Z actif : le pixel passe si **z_pixel > Z_tampon** (strict ; plus grand = plus proche, `CLEAR` Z = 0 = infini).
S'il passe : la couleur est écrite ; le Z aussi si l'écriture Z est active.

### 11.5 Ce que le RTL doit garantir

- même image que `gfx_model.py` pour toute liste de commandes ;
- deux triangles qui partagent une arête : **aucun trou, aucun pixel écrit deux fois** (règle haut-gauche) ;
- aucun accès SDRAM hors de la cible (découpage de la boîte).

---

## 12. Interfaces des modules (pour les bancs)

Les bancs sont écrits **à partir de ce paragraphe** par un agent qui ne lit pas le raisonnement des auteurs du circuit.

### 12.1 Carte CPU

`im1r_gbridge #(RX_NEG = 1, GTIMEOUT = 65535, FIFO_D = 8)` :
```
input clk, rst_n ;
// côté CPU (domaine clk_pix)
input start_rd, start_wr (impulsions d'un cycle) ; input [15:0] addr, wdata ;
output stall (1 = le CPU doit attendre) ; output [15:0] rdata ; output rfail ;
output [1:0] stat ([0] carte prête, [1] délai dépassé, collant) ; input stat_clr ;
// partage du bus
input bus_free (1 = la carte E/S n'occupe pas le bus) ; output on_bus (1 = un paquet graphique occupe le bus) ;
// broches
output req_o, we_o ; output [7:0] ad_o ; output ad_oe ; input [7:0] ad_i ; input ack_i, rdy_n_i
```
Règles : `stall` = 1 pour une lecture jusqu'à la réponse ; pour une écriture seulement si la FIFO est pleine ; une
écriture vers une carte non prête est jetée (`stall` = 0) ; une lecture vers une carte non prête rend 0x0000 au cycle
suivant avec `rfail` = 1.

`im1r_bridge` : + `input bus_free` (si 0, aucun nouveau paquet ne part ; un paquet commencé va au bout).

`im1r_core` / `im1r_top` : nouveaux ports `bus_req_gfx` (sortie), `bus_ack_gfx`, `bus_rdy_n_gfx` (entrées), paramètres
du §5.5. `im1r_top` : modèles des tirages sous `IM1_SIM` (`pulldown(bus_ack_gfx)`, `pullup(bus_rdy_n_gfx)`).

### 12.2 Carte graphique

`im1gfx_core #(VIDEO_720P = 1, SIM_PETIT = 0, CORE_HZ = 74_250_000, FONT_HEX = "font_ref.hex", SDCAL_INIT = 3'b100,
SELFTEST_WORDS = 2_097_152)` — tout sauf les primitives Gowin, simulable directement :
```
// bus (broches, domaine bus_clk)
input bus_clk, bus_rst_n, bus_req, bus_we ; input [7:0] bus_ad_i ; output [7:0] bus_ad_o ; output bus_ad_oe ;
output bus_ack, bus_rdy_n ;
// horloges et reset local
input clk_core, clk_pix, rst_loc_n ;
// vidéo (domaine clk_pix)
output [9:0] tmds_r, tmds_g, tmds_b ;
output [23:0] dbg_rgb ; output dbg_de, dbg_hs, dbg_vs ;      (pixel avant encodage, pour les bancs)
// SDRAM (domaine clk_core ; la puce reçoit ~clk_core, fait par le sommet)
output sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n ; output [10:0] sd_addr ; output [1:0] sd_ba ; output [3:0] sd_dqm ;
input [31:0] sd_dq_i ; output [31:0] sd_dq_o ; output sd_dq_oe ;
// état
output [5:0] leds
```
`im1gfx_top #(VIDEO_720P = 1)` : `clk27`, `s1`, `led_n[5:0]`, `ws2812`, `bus_clk`, `bus_rst_n`, `bus_we`, `bus_ad[7:0]`
(inout), `bus_req`, `bus_ack`, `bus_rdy_n`, `tmds_clk_p/n`, `tmds_d_p/n[2:0]`, `O_sdram_*`, `IO_sdram_dq[31:0]`.

`im1gfx_link` (esclave) : comme `im1es_link` (`es/es_ref.v:92-175`) mais adresse de 16 bits ; vers la carte : `wr_valid`,
`wr_addr[15:0]`, `wr_data[15:0]`, `wr_ready` (l'`ACK` d'une écriture attend `wr_ready`) ; `rd_valid`, `rd_addr[15:0]`,
`rd_done`, `rd_data[15:0]` ; compteurs `n_ok`, `n_err`. Règles : une écriture est prise au front où `wr_valid` = `wr_ready` = 1 ;
`rd_valid` est un niveau tenu jusqu'à `rd_done`, impulsion d'un cycle pendant laquelle `rd_data` est valable ; si `REQ`
remonte pendant une attente (le maître a dépassé son délai), la transaction est abandonnée sans `ACK` tardif et la réponse
en retard est jetée.

`im1gfx_core` a deux entrées de plus que la liste ci-dessus : `pll_vid_lock`, `pll_core_lock` (LEDs 1 et 2 du §8.5 ; les bancs
les relient à 1). Les bits de `GFX_STAT` et les registres dont l'étape n'est pas faite lisent 0 (`GFX_FREE` = 0 et
`GFX_STAT[2]` = 0 jusqu'à l'étape 5).

---

## 13. Budget de ressources

### 13.1 Méthode

Synthèse en ligne de commande, sans ouvrir l'IDE :
```
L=/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA/IDE/lib
DYLD_FRAMEWORK_PATH=$L DYLD_LIBRARY_PATH=$L /Applications/GowinIDE.app/Contents/Resources/Gowin_EDA/IDE/bin/gw_sh build.tcl
```
(sans ces variables, `gw_sh` s'arrête sur « Library not loaded: @rpath/libGWTE.dylib »). Vérification le 15/12/2026 :
resynthèse de la carte E/S → 6 134 cellules logiques, 2/46 BSRAM, `bus_clk` 93,5 MHz, USB 51,07 MHz, **les mêmes chiffres**
que le rapport de Gowin de Téo. Script : `gfx/gw_build.sh`.

### 13.2 Estimation (avant synthèse) et plafonds

| Poste | LUT | Bascules | BSRAM | MULT |
|---|---|---|---|---|
| Liaison (esclave, FIFO asynchrone, registres) | 250-400 | 250-350 | 0 | 0 |
| FIFO de commandes + séquenceur | 300-550 | 250-450 | 1 | 0 |
| Vidéo : balayage, mire, couches, TMDS × 3 | 500-750 | 300-450 | 3 | 0 |
| Modes hérités (texte 480p/720p, 1 bit, case, 4 bits, palette) | 400-700 | 200-350 | 7 | 0 |
| Contrôleur SDRAM en rafale + arbitre + auto-test | 600-1 000 | 400-650 | 0 | 0 |
| 2D (remplissage, ligne, BLIT, transparence) | 500-1 000 | 400-700 | 1 | 0 |
| Setup de triangle + diviseur | 700-1 300 | 500-900 | 0 | 4 |
| Parcours + test Z + écriture par travées | 750-1 350 | 650-1 100 | 1 | 0 |
| Géométrie + projection | 400-800 | 300-500 | 1 | 3 |
| Divers (resets, LEDs, WS2812 éteinte) | 100-200 | 100-200 | 0 | 0 |
| **Somme** | **4 500-8 050** | **3 350-5 650** | **14** | **7** |
| **sur 20 736 / 15 552 / 46 / 48** | **22-39 %** | **22-36 %** | **30 %** | **15 %** |

**Plafonds visés** (étape 9) : LUT ≤ **65 %** (13 478) ; BSRAM ≤ **36/46** (10 blocs pour le GAO) ; marge de setup ≥ **+0,5 ns**
sur `clk_core` et `clk_pix`. Pourquoi pas 100 % : au-delà de ≈ 70-75 %, le placement-routage d'un GW2A sature, les chemins
s'allongent et le timing à 74 MHz casse ; la marge sert aussi au GAO pendant la mise au point.

Chiffres réels : §13.3 (rempli à chaque étape).

### 13.3 Chiffres de synthèse réels

Carte graphique en 720p (`gw_sh` 1.9.11.03), étape par étape ; le détail et la version 480p sont aux §21 à §23.

| Après l'étape | Logique | Registres | BSRAM | Fmax `clk_core` / `clk_pix` | Pire marge setup |
|---|---|---|---|---|---|
| 2 (image, texte) | 1 164 (6 %) | — | 5/46 | 124,2 / 122,5 MHz | +5,30 ns |
| 3 (SDRAM) | 1 925 (10 %) | 1 835 | 5/46 | 114,7 / 105,2 MHz | +3,96 ns |
| 4 (images F16) | 2 625 (13 %) | 2 298 | 8/46 | 94,46 / 89,59 MHz | +2,31 ns |
| 5 (moteur 2D) | 5 866 (29 %) | 3 938 | 10/46 | 89,56 / 95,97 MHz | +2,30 ns |
| 6 (`TRI_2D`) | 10 443 (51 %) | — | 13/46 | — | +2,111 ns |
| 7 (géométrie) | 11 401 (55 %) | — | 14/46 | — | +2,058 ns |
| 8 (modes hérités) | 11 611 (56 %) | — | 16/46 | 79,69 MHz / — | +0,919 ns |
| 9a + 9b (tramage, textures) | 12 994 (63 %) | — | 20/46 | 80,24 MHz / — | +1,006 ns |
| **final : 9e + 11, `route_option 1` (§28)** | **13 118 (63,3 %)** | 7 636 | **22/46** | **79,17 / 92,64 MHz** | **+0,837 ns** |

Plafonds du §13.2 : logique ≤ 65 %, BSRAM ≤ 36/46, marge ≥ +0,5 ns : tenus.

---

## 14. Plan par étapes

L'ordre suit les **priorités** de Téo (3D, puis qualité vidéo, puis 2D, puis modes hérités) ; seules les dépendances
techniques imposent ce qui vient avant : la liaison (1) et l'affichage de base (2, dont le texte, dont le moniteur a
besoin) précèdent tout ; la SDRAM (3) précède toute image ; l'affichage d'une image (4) précède le dessin dedans (5-7) ;
la 2D (5) vient avant la 3D (6) parce que le processeur de commandes, `CLEAR`, `SWAP` et l'écriture par travées en
SDRAM sont communs et plus simples à mettre au point en 2D — c'est une dépendance de construction, pas de priorité.

| Étape | Contenu | Fini quand (simulation) |
|---|---|---|
| 0 | branche `carte-graphique` (worktree), tests de référence, essai de `gw_sh` | ✅ |
| 1 | Liaison : `im1r_gbridge`, arbitre, broches 72/71/41, retrait de l'USB local et de `pll_usb` du sommet de synthèse ; carte : esclave, FIFO asynchrone, `GFX_ID/TEST/CNT/ERR/STAT`, reset du bus séparé ; `gfx_link_test.asm` ; émulateur | `tb_glink`, `tb_glink_sys`, `tb_glink_absent`, `tb_top_sansusb` + tous les anciens bancs |
| 2 | Vidéo : PLL, balayages 720p/480p, TMDS, **mire** (reset local), **texte 80×30** (miroir de la VRAM et des registres) en 480p et 720p | `tb_gmire` (bus en reset, `bus_clk` arrêtée → mire), `tb_gtexte` (480p = carte CPU ; 720p = modèle Python) |
| 3 | SDRAM : contrôleur en rafale, arbitre, auto-test, `GFX_SDCAL`, fenêtre 0xE000 | modèle de puce **avec rafales** ; matrice 54/74,25 MHz × fronts de capture |
| 4 | Images F16, plan Z16, double tampon, `DISP_*`, texte par-dessus, `outils/mkgfximg.py` | image relue = modèle ; échange seulement au blanking |
| 5 | FIFO de commandes + 2D | SDRAM du banc = `gfx_model.py` sur des listes aléatoires |
| 6 | 3D en coordonnées d'écran (`TRI_2D`), Z, plat puis Gouraud, rejets | idem + « voisins sans trou ni doublon » + un test par rejet |
| 7 | Géométrie : `SET_MATRIX`, `SET_VIEW`, `VERTEX`, `TRI`, plan proche, faces arrière | `gfx_cube.asm` = modèle |
| 8 | Modes hérités restants : 1 bit, couleur par case, image 4 bits et leur miroir ; PLAY/GIF attendent `GFX_STAT[7]` | 480p = carte CPU ; 720p = modèle |
| 9 | Remplissage de la puce : ajouts classés (§15) | chaque ajout gardé si les plafonds tiennent |
| 10 | Synthèse finale (graphique 720p/480p, CPU avec `.sdc`), démos, fiche d'essai, copie dans `FPGA/im1/src` | timing positif ou repli écrit |
| 11 | `CPU_VIDEO = 0` : allègement de la carte CPU (§16) | anciens bancs inchangés (`CPU_VIDEO = 1`) ; bancs dédiés |

À chaque étape : bancs + mutants (chaque nouveau banc doit détecter au moins un défaut injecté), tests de l'émulateur,
`run_tests.sh` complet, contrôle croisé avec l'étape 8 de la carte E/S, synthèse `gw_sh`, commit.

**Lancer les tests plus vite (depuis l'étape 5).** `python3 outils/run_tests_par.py -j 8` lance les mêmes tests que
`run_tests.sh` (le script les lit dans `run_tests.sh`, qui n'est pas modifié), sur 8 copies du dépôt dans `build/par/` :
**14 min au lieu de 76** sur le PC de 10 cœurs. Il faut numpy dans le Python du PATH. Les règles suivies :
- pendant la mise au point, seulement `gfx/run_gfx_tests.sh` (ou `python3 outils/run_tests_par.py gfx/run_gfx_tests.sh`) ;
  la suite complète juste avant le commit ;
- contrôle croisé avec l'étape 8 seulement si l'étape touche un fichier que l'étape 8 modifie aussi (`im1emu.py`,
  `run_tests.sh`, `tb_system_ref.v`) ou `im1_ref.v`, et une fois à la fin ;
- mutants : seulement la nouvelle série de l'étape (`-j 8 -k`) ; la série complète une seule fois à la fin.

---

## 15. Étape 9 : remplir la puce (ajouts classés)

Mesures prises après la synthèse de l'étape 8. Un ajout n'est lancé que si `mesuré + coût haut` reste sous les plafonds
(§13.2) ; il n'est gardé que si la resynthèse le confirme (sinon il est retiré et noté).

| Ordre | Ajout | Coût estimé | Lancé si, avant l'ajout |
|---|---|---|---|
| 9a | Tramage de Bayer 4×4 de la couleur Gouraud avant la troncature en RGB565 (moins de bandes) | 100-200 LUT | LUT ≤ 64 % |
| 9b | Textures affines ≤ 64×64 RGB565 en BSRAM, modulées par la couleur | 700-1 200 LUT, 4 BSRAM, 2 MULT | LUT ≤ 59 %, BSRAM ≤ 32 |
| 9c | Correction de perspective des textures (1/w par travée) | 500-900 LUT, 1 BSRAM, 3 MULT | 9b fait, LUT ≤ 61 % |
| 9d | Z par tuiles 32×32 en BSRAM (Z et couleur de la tuile, double) | 1 000-1 800 LUT, 4-6 BSRAM | LUT ≤ 56 %, BSRAM ≤ 30 |
| 9e | Transparence 50 % (sprites, triangles) | 200-400 LUT | LUT ≤ 63 % |

Marge de setup ≥ +0,5 ns exigée après chaque ajout.

**Décision avec les mesures de l'étape 8** (720p : 11 611 cases = 56,0 % ; 16 BSRAM ; marge de setup +0,919 ns, §27.4) :
9a lancé (56 % ≤ 64 %) ; 9b lancé (56 % ≤ 59 %, 16 ≤ 32 BSRAM ; au coût haut de 9a et 9b : 11 611 + 200 + 1 200 = 13 011 → 62,7 %) ; 9c ne le sera
que si 9b coûte peu (13 011 + 900 = 13 911 > plafond de 13 478) ; 9d non (il exige ≤ 56 % **avant** lui, donc après
9a-9c : déjà dépassé) ; 9e décidé après la synthèse de 9b. La marge de setup (+0,919 ns, seuil +0,5) est la vraie limite.

### 15.1 9a — tramage de Bayer 4×4 (règle exacte)

`SET_STATE[4]` = tramage (0 au reset : rien ne change pour les programmes et les bancs existants). Il ne s'applique qu'aux
pixels dont la couleur passe par les composantes 8 bits : triangle en Gouraud (`SET_STATE[2]`) et triangle texturé (§15.2).
Un triangle plat non texturé garde c0 tel quel.
```
BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]
d = BAYER[py & 3][px & 3]                       (px, py : coordonnées du pixel dans la cible)
R5 = min(31, (R8 + (d >> 1)) >> 3) ; V6 = min(63, (V8 + (d >> 2)) >> 2) ; B5 = min(31, (B8 + (d >> 1)) >> 3)
sans tramage : R5 = R8 >> 3 ; V6 = V8 >> 2 ; B5 = B8 >> 3 (inchangé, §11.3)
```

### 15.2 9b — textures affines (règles exactes)

Une seule texture à la fois, dans **4 BSRAM** de la carte (4 096 texels RGB565). Deux commandes nouvelles (les codes 0x15
et 0x16 cessent d'être « inconnus ») :

| Code | Nom | Mots | Paramètres |
|---|---|---|---|
| 0x15 | `LOAD_TEX` | 3 | p[1:0] = wl, p[3:2] = hl (p[7:4] ignorés) : W = 8 << wl, H = 8 << hl (8, 16, 32 ou 64) ; base_h ([5:0]), base_l : adresse A16 du texel (0, 0) |
| 0x16 | `TRI_TEX` | 19 | 3 × (x S12.4, y S12.4, z, couleur RGB565, u, v) ; u, v : 16 bits non signés, en 1/256 de texel |

- `LOAD_TEX` copie W × H mots de la SDRAM (texel (tu, tv) à A16 = base + tv·W + tu, adresses modulo 2^22) dans la mémoire
  de texture, et fixe W, H pour les `TRI_TEX` suivants. Il ne compte rien dans `GFX_PIX`. Avant le premier `LOAD_TEX`
  (et après un reset, qui ne vide pas la mémoire), la texture est **indéfinie** (le modèle la met à 0 ; W = H = 8) : un
  programme charge toujours sa texture avant de s'en servir.
- `TRI_TEX` est un `TRI_2D` (mêmes rejets, même parcours, même test Z, même `GFX_REJ` et `GFX_PIX`) avec deux attributs de
  plus, u et v, interpolés **exactement comme z** (§11.3 : gradients, origine, wrap48, valeur = min(max(a >> 16, 0), 65 535)).
  L'échange des sommets 1 et 2 emporte aussi u et v.
- Texel lu (au plus proche, répété) : tu = (u_pixel >> 8) & (W − 1) ; tv = (v_pixel >> 8) & (H − 1) ; T = texel[tv·W + tu].
- Modulation : T → T8 (R, V, B sur 8 bits par recopie des bits de poids fort, §7.2) ; C8 = couleur du pixel sur 8 bits
  (Gouraud : R8, V8, B8 interpolés ; plat : c0 après échange, recopié sur 8 bits) ; composante = (T8 × (C8 + 1)) >> 8
  (C8 = 255 donne le texel exact) ; puis RGB565 comme au §15.1 (avec ou sans tramage).

### 15.3 Résultats de 9a et 9b (21 décembre 2026)

**Les deux sont gardés.** Fichiers : `gfx/tri_gfx.v` (tramage, 6 attributs z, R8, V8, B8, u, v avec 12 diviseurs en
parallèle, pixel en pipeline de 4 étages : texel lu, modulation T8 × (C8 + 1) par 3 multiplications 8 × 9, tramage,
RGB565 ; module `im1gfx_texmem` = 2 × 2 048 × 16 bits, texels pairs et impairs, 4 BSRAM), `gfx/moteur_gfx.v` (0x15 et 0x16
connus, `LOAD_TEX` par l'exécuteur de rafales du `BLIT`), `gfx/gfx_ref.v` (mot d'état sur 5 bits) ; modèle
`Moteur(..., tex=True)` (règles R32-R42 de sa docstring), `GfxCard(etape=9)`, tests `test_gfx_tex_emu.py` et
`test_gfx_tex_demo_emu.py`, démo `exemples/gfx_tex.asm` (cube texturé 32 × 32, Gouraud + tramage, double tampon) ; bancs
`tb_gtex.v` + `gfx/verif/gen_tex.py` du vérificateur indépendant. Sans le bit 4 et sans 0x15/0x16, rien ne change : tous
les bancs des étapes 1-8 passent sans modification (les générateurs `gen_2d.py` et `gen_geo.py` n'utilisent plus 0x15 et
0x16 comme exemples de codes inconnus).

Règles fixées là où ce paragraphe était muet (modèle, RTL et calcul du vérificateur d'accord) : l'adresse de `LOAD_TEX`
n'est pas forcée paire ; un reset du bus remet W = H = 8 sans vider la mémoire de texture ; le tramage utilise (px, py)
absolus dans la cible et ne touche jamais un triangle plat non texturé ; « C8 = 255 donne le texel exact » n'est vrai
que **sans** tramage (avec, R5 peut monter d'un cran aux pixels où d ≥ 8) ; l'octet p de `TRI_TEX` est ignoré.

| Carte graphique (720p) | Logique | BSRAM | DSP | Fmax `clk_core` | Marge setup / hold |
|---|---|---|---|---|---|
| étape 8 | 11 611 (56 %) | 16 | 9,5 | 79,69 MHz | +0,919 / +0,211 ns |
| + 9a | 11 554 (56 %) | 16 | 9,5 | 80,29 MHz | +1,013 / +0,210 ns |
| + 9a + 9b | **12 994 (63 %)** | **20** | 15 | 80,24 MHz | **+1,006** / +0,211 ns |
| + 9a + 9b, 480p | 12 986 (63 %) | 20 | 15 | 83,65 MHz | +1,513 / +0,318 ns |

9a ne coûte rien de mesurable (le placement fait varier la logique de ± 60 cases et les marges de ± 0,5 ns d'une synthèse
à l'autre) ; 9b coûte ≈ 1 440 cases, 4 BSRAM et 5,5 DSP. Le premier essai de 9b donnait +0,294 ns en 480p : un registre de
plus (`u0sel`) l'a remonté à +1,513 ns. Débits mesurés : `LOAD_TEX` 64 × 64 en 2 227-2 397 cycles (≈ 31 µs), 32 × 32 en
559 ; setup de `TRI_TEX` 92 cycles (plat) / 96 (Gouraud), contre 81 / 90 pour `TRI_2D` ; **par pixel, un triangle
texturé coûte autant qu'un triangle simple**, et le tramage ne coûte rien.

**Suite complète** (`python3 outils/run_tests_par.py -j 8`, 153 tests, 5 166 s) : **152 tests passent**. Le seul échec est `test_im1send` (faux moniteur sur pty, pur Python, fichiers inchangés depuis 51f71cc) : il est resté **figé** sous la charge de 8 simulations en parallèle, je l'ai arrêté au bout de 58 min ; relancé seul, il passe en 6,7 s (« OK test_im1send »), trois fois de suite. Le même blocage sous charge est apparu dans la suite de l'étape 11 : il ne vient pas de la carte graphique [À VÉRIFIER : attente sans délai dans `test_im1send.py` sous charge]. Bancs de l'étape 9 : tb_gtex_bayer 64 s, tb_gtex 166 s, tb_gtex_ale 142 s, tb_gtex720 319 s ; test_gfx_tex_emu 17 s, test_gfx_tex_demo_emu 11 s. Pas de contrôle croisé avec l'étape 8 de la carte E/S : `im1_ref.v`, `im1emu.py`, `run_tests.sh` et `tb_system_ref.v` ne sont pas touchés (§14).

**Mutants X01-X29** (28 gardés ; `python3 gfx/mutants.py gfx/gfx_ref.v im1_ref.v X01 … X29 -j 6 -k`) : **tous détectés,
chaque banc en détecte au moins un** (tb_gtex_bayer 11, tb_gtex_ale 15, tb_gtex 1, tb_gtex720 1). X17 (« le mot n° 0 d'une
base impaire écrase le texel 4 095 ») est équivalent et retiré : le mot n° 2 048 d'une texture 64 × 64 réécrit ce texel, et
une texture plus petite ne le lit jamais. **Le vérificateur a aussi trouvé quatre mutants anciens dont le motif ne se
trouvait plus dans le RTL** : T03 depuis l'étape 7 (le compteur `GFX_REJ` additionne deux sources), D10, T15 et G33 depuis
l'étape 9 (largeurs passées à 5 bits, chemin de la couleur). `mutants.py` les signale (« motif introuvable »), mais ils
n'étaient pas relancés à chaque étape (règle « seulement la série de l'étape », §14) : leurs motifs sont corrigés, et les
quatre sont de nouveau détectés (D10, T03, T15 par tb_gtri_rej, G33 par tb_ggeo54). D'où la série complète de l'étape 10.

**Mise en route, dans l'ordre (fiche d'essai de l'étape 9)**

1. Bitstream de la carte graphique de l'étape 9 (`sh gfx/gw_build.sh gfx/build_gfx.tcl <dossier>`) ; carte CPU inchangée
   depuis l'étape 8 ; les trois cartes reliées comme au §20.3, écran HDMI sur la carte graphique.
2. `python3 outils/im1send.py exemples/gfx_tex.asm --follow` (ou `run gfx_tex.imx`).
3. Contrôle de l'image fixe : sur l'UART, `GFX_CERR` = 0 (0x15 et 0x16 connus : sinon la carte est encore celle de
   l'étape 8), `GFX_LOST` = 0, `GFX_REJ` = 2 (deux rejets mis exprès), pixels relus par la fenêtre 0xE000 tous justes.
   Un écart arrête le programme avec « RESULTAT : ECHEC (...) » : relancer d'abord `gfx_cube.asm` (§26.4).
4. Démo : un cube texturé (damier 32 × 32 et trois marqueurs) qui tourne, ombré en Gouraud. **Les dégradés ne doivent
   pas montrer de bandes** (tramage) ; le damier ne doit pas « nager » sur une face (u, v interpolés comme z) ; aucune
   déchirure, une image par trame. Depuis 9e, un carré jaune 64 × 64 à 50 % est posé par-dessus : **le cube doit se voir
   à travers** (carré opaque = carte de l'étape 9 sans 9e : 5 points de contrôle échouent). Puis « RESULTAT : OK » ; une
   touche rend la main au moniteur.
5. GAO, si une texture est fausse : observer `tu`, `tv` et l'adresse de lecture de `im1gfx_texmem` sur un pixel connu
   (les 96 points de contrôle de la démo sont dans sa table `CHK` : x, y, valeur attendue).

### 15.4 9e — transparence 50 % (règle exacte)

**Décision** (mesures après 9a + 9b, 720p : 12 994 cases = 62,7 % ; 20 BSRAM ; marge +1,006 ns) : 9c **non lancé**
(62,7 % > 61 %) ; 9d non (> 56 %) ; 9e **lancé** (62,7 % ≤ 63 % et 12 994 + 400 = 13 394 ≤ 13 478).

```
moy(a, b) = ((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1)        (moyenne de chaque composante RGB565, bit de poids faible perdu)
```
- Triangles (`TRI_2D`, `TRI`, `TRI_TEX`) : `SET_STATE[5]` = transparence (0 au reset). Pour chaque pixel qui passe le test Z
  (§11.4), la couleur écrite est moy(couleur calculée, couleur présente dans la cible à ce pixel). Le Z est écrit comme
  d'habitude (selon `SET_STATE[1]`) ; `GFX_PIX` compte comme d'habitude.
- `BLIT` : p[1] = transparence 50 % : chaque pixel copié (après le test de `KEY` si p[0] = 1) est écrit moy(source,
  destination). Même surface qui se recouvre : résultat comme si la source **et** la destination étaient lues avant
  toute écriture.
- Bit 5 et p[1] à 0 : rien ne change.

### 15.5 Résultats de 9e (21 décembre 2026)

**Gardé** (triangles **et** `BLIT` p[1]). Fichiers : `gfx/tri_gfx.v` (mot d'état sur 6 bits, registre `tr` pris au
départ du triangle, phase 3 « lecture de la couleur de la cible » entre la lecture du Z et l'écriture de la couleur,
tampon `COLD` 128 × 32 = 1 BSRAM, écriture = moy des deux mots ; les sélecteurs de l'écriture sont décodés un cycle
plus tôt dans des registres), `gfx/moteur_gfx.v` (état `S_BS7` : le segment de destination d'un `BLIT` p[1] est lu
dans `dmem` 512 × 32 = 1 BSRAM avant d'être écrit), `gfx/gfx_ref.v` (`.st(mot_state[5:0])`). Modèle
`Moteur(..., transp=True)` (règles R43-R46 de sa docstring), `GfxCard(etape=9)`, test `test_gfx_transp_emu.py`
(26 mutants du modèle, tous vus), démo `gfx_tex.asm` (un carré jaune 64 × 64 à 50 % par-dessus le cube à chaque image ;
5 des 96 points de contrôle tombent dedans).

Règles fixées là où ce paragraphe était muet (les mêmes dans le RTL, le modèle et le calcul du vérificateur) : le tramage
est fait **avant** la moyenne ; un triangle plat non texturé est transparent lui aussi ; la cible est lue avec sa valeur
d'avant l'écriture du pixel ; dans un `BLIT` p = 3 la `KEY` est comparée à la **source** (un pixel clé n'est ni écrit ni
compté) ; la lecture de la cible ne compte pas dans `GFX_PIX` ; CLEAR, FILL_RECT et LINE ne sont jamais transparents ;
plan Z et plan couleur qui se recouvrent, ou deux surfaces de bases différentes qui se recouvrent : non défini (comme R17).

| Carte graphique | Logique | BSRAM | DSP | Fmax `clk_core` | Marge setup / hold |
|---|---|---|---|---|---|
| 9a + 9b, 720p (rappel §15.3) | 12 994 (63 %) | 20 | 15 | 80,24 MHz | +1,006 / +0,211 ns |
| + 9e seule (arbre de 9e), 720p | 12 991 (63 %) | 22 | 15 | 78,6 MHz | +0,745 / +0,313 ns |
| + 9e seule, 480p | 13 227 (64 %) | 22 | 15 | 78,6 MHz | +0,747 / +0,313 ns |
| 9e + étape 11 (lecture des attributs), 720p, routage par défaut | 13 145 (63 %) | 22 | 15 | 74,66 MHz | **+0,073** / — ns |
| idem + `pxover` en registre, routage par défaut | 13 118 (63 %) | 22 | 15 | 75,44 MHz | **+0,213** / +0,208 ns |
| **idem + `route_option 1` (retenu), 720p** | **13 118 (63,3 %)** | **22** | 15 | **79,17 MHz** | **+0,837 / +0,208 ns** |
| **idem, 480p** | **13 110 (63,2 %)** | **22** | 15 | 85,61 MHz | **+1,787 / +0,208 ns** |

Les deux versions retenues tiennent les plafonds : logique ≤ 13 478 (65 %), BSRAM ≤ 36, marge ≥ +0,5 ns. En réunissant 9e
et l'étape 11, la marge est tombée à +0,073 ns : le pire chemin allait de `px` au comparateur `pxover` puis à l'additionneur
de `ucur0` (6 ns de fil). `pxover` est donc devenu un registre `pxo`, calculé un cycle plus tôt (`gfx/tri_gfx.v` : à M_R0
`pxo <= pxmin > pxmax`, à chaque pas `pxo <= px >= pxmax`). Ensuite le pire chemin est celui des opérandes du setup
(`sp` → `cu0` → `na`, routage surtout). L'option `route_option 1` de gw_sh (routage orienté timing) le règle sans
changer le RTL ; `place_option` 0 ou 2 au lieu de 1 donne +0,173 / +0,213 ns. Elle est maintenant dans
`gfx/build_gfx.tcl` et `gfx/build_gfx480.tcl`. [À VÉRIFIER : nom de cette option dans l'IDE Gowin ; ± 0,5 ns selon le
placement.]

Le premier essai donnait +0,130 ns (720p) et +0,075 ns (480p), sous le seuil de +0,5 ns, sur des chemins du contrôleur
SDRAM sans lien direct avec 9e (effet du placement) ; mettre les sélecteurs d'écriture dans des registres l'a fait
remonter. **Le rapport prévoyait 200-400 LUT et 0 BSRAM : mesuré ≈ 0 à +240 cases et +2 BSRAM** (`COLD` et `dmem`).

Débits mesurés (`gfx/verif/transp_misepoint/tb_perf.v`, `clk_core`, image 720p affichée pendant le dessin), triangle
rectangle de 4 859 pixels (86 travées), cycles opaque → transparent : plat sans Z 11 026 → 15 562 ; plat avec Z
20 141 → 25 572 ; Gouraud avec Z 19 184 → 26 349 ; `TRI_TEX` Gouraud + Z + tramage 20 399 → 26 340, soit **+27 à
+41 %** ; `BLIT` 99 × 60 : p = 0 ou 1 en 11 190 à 12 600 cycles, p = 2 ou 3 en 17 536 à 18 515 (**≈ +50 %**). Constantes
de `gfx_card.py` recalées : `COST_TRANSP_TRAV` = 7 par travée, `COST_TRANSP_BOX` = 0,6 par pixel de la boîte,
`COST_BLIT_TRANSP_BURST` = 25 par rafale de destination ; écart restant −3 à −6 % sur les triangles avec Z, +59 % sur le
plat sans Z (le modèle opaque est déjà prudent), −21 % sur le `BLIT` p[1]. [À VÉRIFIER, écart ancien hors 9e : le modèle
compte 7 630 cycles pour un `BLIT` opaque 99 × 60 contre 11 757 mesurés (−35 %) ; le RTL perd ≈ 40 cycles par rafale.]

Vérificateur indépendant : `gfx/verif/gen_transp.py` (calcul « MiniT » indépendant, d'accord avec le modèle), bancs
`tb_gtransp.v` : `tb_gtransp_tri` (57 cas, 174 s), `tb_gtransp_blit` (55 cas dont les 12 sens de recouvrement et des
`BLIT` de 1 019 à 2 100 pixels, 64 s), `tb_gtransp_ale` (20 listes, 70 s), `tb_gtransp720` (1280 × 720, 309 s) ; relecture du
RTL sans écart ; moyennes calculées à la main (moy(F800, 07E0) = 7BE0, moy(0821, 0821) = 0…) et 200 000 paires
aléatoires : modèle = RTL. **Mutants Y01-Y33 : tous détectés, aucun équivalent, chaque banc en détecte au moins un**
(tri 13, blit 14, ale 4, 720p 2). `run_gfx_tests.sh` complet dans l'arbre de 9e : 0 échec (8 507 s).
En intégrant, trois motifs de mutants anciens ne se trouvaient plus : S10 depuis l'étape 8 (adresse de la fenêtre
réécrite pour les banques hérités), T13 et X11 depuis 9e (phase 3, mot d'état sur 6 bits) ; corrigés, ils seront relancés
avec la série complète de l'étape 10.

Suite complète après intégration (étapes 9 + 9e + 11, avec `pxo`) : `python3 outils/run_tests_par.py -j 8`, **161 tests, tous passent, 2 313 s** (tb_gtransp_tri 240 s, tb_gtransp_blit 108 s, tb_gtransp_ale 118 s, tb_gtransp720 405 s, sous la charge de 8 simulations). Pas de nouveau contrôle croisé : 9e ne touche ni `im1_ref.v` ni les fichiers de l'étape 8 de la carte E/S (le contrôle de l'étape 11, §16.1, reste valable ; le contrôle final est fait à l'étape 10).

---

## 16. Étape 11 : alléger la carte CPU (`CPU_VIDEO = 0`)

| Retiré | BSRAM gagnés | Remarque |
|---|---|---|
| Police 4 096 × 8 | 2 (pROM) | `im1_ref.v:856` |
| Tampon de ligne de l'image 4 bits | 1 (SDPB) | `im1_ref.v:479` |
| Attributs 384 × 16 | 1 (DPB) | les lectures 0x8C00-0x8D7F partent vers la carte graphique |
| Encodeurs TMDS, OSER10 × 4, TLVDS × 4, logique de balayage | 0 (≈ 370 LUT) | 8 broches HDMI (33-40) libérées |
| **Total** | **4 → 40/46** [À VÉRIFIER À LA SYNTHÈSE] | |

Gardés : la **VRAM** (le moniteur la relit), `VID_FRAME` et `FB_SHOW` (un petit compteur de balayage 800 × 525 local
continue de les faire avancer, pour PLAY/GIF), les registres vidéo locaux (relus par le CPU).

**Impossible : retirer la PLL TMDS.** Elle fabrique l'horloge du CPU : 126 MHz ÷ 5 = `clk_pix` 25,2 MHz
(`im1_ref.v:2808-2841`). Le 25,2 MHz ne peut pas sortir directement du quartz de 27 MHz : 25,2 / 27 = 14/15 demande
IDIV = 15 (ou un multiple), donc une fréquence de comparaison de 27/15 = 1,8 MHz, sous le minimum de 3 MHz
(DS226 p.50, tab. 4-18). La PLL reste, seule sa sortie série devient inutile.

### 16.1 Résultats de l'étape 11 (21 décembre 2026)

**Fait.** `im1_ref.v` : `parameter CPU_VIDEO = 1` dans `im1r_attr`, `im1r_vfetch`, `im1r_video`, `im1r_core` et `im1r_top`
(un `generate if` par module ; les instances gardent leur nom, donc les bancs qui regardent `dut.u_video.x`, `.de_d2`…
ne changent pas). Avec `CPU_VIDEO = 0` : police, tampon de ligne 4 bits, mémoire d'attributs, encodeurs TMDS, OSER10,
TLVDS et logique de balayage sont retirés ; le front vidéo ne lit plus la SDRAM (il ne retarde donc plus jamais le CPU) ;
un compteur 800 × 525 local fait avancer `VID_FRAME` (à x = 799, y = 479) et prend `FB_SHOW` (x = 1, ligne 94) ; les
lectures 0x8C00-0x8D7F passent par la liaison (carte absente : 0, sans blocage). Dans `im1r_top`, `CPU_VIDEO` vaut 0 par
défaut si la macro `IM1R_NO_HDMI` est définie (les ports `tmds_*` disparaissent), sinon 1.

**Écart trouvé et corrigé :** la carte graphique ne savait pas **renvoyer** un attribut au CPU (l'en-tête de
`gfx/gfx_ref.v` disait « lectures : 0x0000 »), alors que ce paragraphe compte sur elle. Chemin de lecture ajouté
(`attr_rv`/`attr_rq` dans `gfx_ref.v`, port `wq` de `im1gfx_attr`), sans garde d'adresse : la forme avec garde coûtait
une BSRAM de plus et ne laissait que +0,085 ns de marge, elle a été rejetée.

| Carte CPU (gw_sh, `outils/gw_build_cpu.sh 1` ou `0`) | avant | `CPU_VIDEO = 1` | `CPU_VIDEO = 0` |
|---|---|---|---|
| Logique (LUT + ALU + SSRAM) | 2 880 | 2 881 | **2 434 (−447)** |
| Registres | 1 410 | 1 410 | 1 284 (−126) |
| BSRAM | 44/46 | 44/46 | **40/46** |
| OSER10 | 4 | 4 | 0 |
| Fmax `clk_pix` (cible 25,2 MHz) | 52,4 MHz | 49,5 MHz | 50,9 MHz |
| Marge setup / hold | — | +16,10 / +0,187 ns | +16,58 / +0,313 ns |

Le gain en BSRAM (4) est celui prévu ; la logique gagne 447 cases contre ≈ 370 LUT estimées. Carte graphique 720p après
l'ajout de la lecture des attributs : 16 BSRAM (inchangé), logique +11, marge +1,624 ns (mesure faite sur l'étape 8 ;
elle sera refaite sur la carte finale à l'étape 10). `.cst` : avec `CPU_VIDEO = 0`, retirer les 8 lignes `IO_LOC` /
`IO_PORT` de `tmds_clk_p` et `tmds_d_p[0..2]` (broches 33-40), sinon gw_sh s'arrête (CT1135) ; `gw_build_cpu.sh 0` le
fait (`grep -v tmds_`). [À VÉRIFIER : nom de l'option de l'IDE Gowin qui définit une macro Verilog.]

Bancs (`tb_cpuvid0.v`, une carte CPU `CPU_VIDEO = 1` témoin à côté d'une `CPU_VIDEO = 0`) : `tb_cpuvid0_prog` (programme
`gfx/verif/cv0_prog.asm` qui attend `VID_FRAME` et `FB_SHOW[1]` comme PLAY : mêmes résultats, `VID_FRAME` et balayage
identiques au cycle près), `tb_cpuvid0_mon` (moniteur, VRAM, palette, `FB_SHOW`, attributs carte absente = 0 sans
blocage), `tb_cpuvid0_card` (attribut écrit puis relu à travers la vraie carte graphique). **Mutants C01-C09 : tous
détectés**, chaque banc en détecte au moins un (card : C01-C03 ; mon : C04, C07, C08 ; prog : C05, C06, C09).
Suite complète, étape 9 + étape 11 (`run_tests_par.py -j 6`, 156 tests) : **tous passent, 2 763 s**
(tb_cpuvid0_prog 151 s, tb_cpuvid0_mon 309 s, tb_cpuvid0_card 356 s). Contrôle croisé avec l'étape 8 non commitée de la carte E/S (`im1_ref.v` est touché ; `im1emu.py`, `run_tests.sh` et `tb_system_ref.v` fusionnés par `git merge-file` sans conflit) : **165 tests, tous passent, 2 659 s**.
Non vérifié : la version `CPU_VIDEO = 0` n'a pas tourné sur la vraie carte (la version 1 : §28.6).

**Mise en route, dans l'ordre (fiche d'essai de l'étape 11)**

1. Carte CPU avec `CPU_VIDEO = 1` d'abord (`sh outils/gw_build_cpu.sh 1 <dossier>`) : tout doit marcher comme à
   l'étape 8 (moniteur sur les deux écrans).
2. Carte CPU avec `CPU_VIDEO = 0` (`sh outils/gw_build_cpu.sh 0 <dossier>` : macro `IM1R_NO_HDMI`, lignes `tmds_` retirées
   du `.cst`) ; rapport de gw_sh : 40/46 BSRAM, 0 OSER10. **Ne pas brancher d'écran sur la carte CPU.**
3. Les trois cartes reliées (§20.3) : le moniteur apparaît sur l'écran de la carte graphique et répond au clavier
   (carte E/S) et à l'UART.
4. `run play.imx` : le film passe sans déchirure sur la carte graphique, à la même vitesse qu'avec `CPU_VIDEO = 1`
   (`VID_FRAME` avance par le compteur local). Puis `vi` et `couleurs` : même image qu'à l'étape 8 sur la carte graphique
   (couleur par case : les attributs sont relus à travers la liaison).
5. Débrancher la nappe de la carte graphique : le moniteur répond toujours sur l'UART (rien ne se fige ; une lecture
   d'attribut rend 0).

---

## 17. Programmes touchés

| Programme | Changement | Pourquoi |
|---|---|---|
| moniteur (`monitor_ref.asm`, `monitor_uart`, `monitor_ext`) | **aucun** | miroir (§5.4) |
| vi, cube, cube_mv, couleurs, arcenciel | **aucun** | miroir |
| `exemples/play.asm`, `gif.asm` (+ `PLAY.IMX`, `GIF.IMX`) | attente de `GFX_STAT[7]` si la carte est présente (étape 8) | double tampon de l'image 4 bits sur l'écran de la carte graphique |
| `outils/im1emu.py` | crochets vers `outils/gfx_card.py` (registres, fenêtre, miroir, commandes, coût du pont) | les programmes sont d'abord testés dans l'émulateur |
| nouveaux : `gfx_link_test.asm`, `gfx_texte.asm`, `gfx_img.asm`, `gfx_2d.asm`, `gfx_cube.asm`, `gfx_tex.asm` (+ `GFX_TEX.IMX`) | — | une démo par fonction (`gfx_tex` : textures, tramage, transparence) |
| `im1_ref.v` (carte CPU) | pont `im1r_gbridge`, miroir, USB local hors synthèse (étape 1), `GFX_MIRROR` (étape 8), `CPU_VIDEO` (étape 11, défaut 1) | §5, §16 |

---

## 18. Points ouverts, par ordre de risque

| # | Point | Comment le lever |
|---|---|---|
| 1 | ✅ levé le 21 décembre (§28.6) : l'écran accroche en 720p (FCLK 371,25 MHz, non analysé par Gowin) | mire 720p sur l'écran ; sinon bitstream 480p ; oscilloscope sur la paire horloge (74,25 MHz) |
| 2 | ✅ levé le 21 décembre à température ambiante (§28.6 : réglages 1 et 4 bons, 4 gardé). Capture des lectures SDRAM à 74,25 MHz | auto-test au démarrage (LED 3) ; balayer `GFX_SDCAL` ; repli `CORE_HZ` = 54 MHz |
| 3 | Timing réel de `clk_core` à 74,25 MHz | rapport `gw_sh` (§13.3) |
| 4 | Passages d'horloge (bus 25,2 / cœur / pixel) | bancs avec horloges de rapport irrationnel ; contraintes `.sdc` ; essais longs sur les cartes (`gfx_link_test`) |
| 5 | Grade et identité de la puce SDRAM | DS226 2.7E ; marquage impossible (puce dans le boîtier) |
| 6 | Bruit et longueur des fils avec 3 cartes (horloge en étoile) | oscilloscope sur `CLK` aux deux cartes filles |
| 7 | ✅ levé le 21 décembre (§28.6 : carte absente bien vue absente). Broche 41 de la carte CPU : le rapport 15 (§15, l.609) décrit 15 kΩ vers la masse sur D+ (41) et D− (42) pour l'ancien hôte USB. Si cette résistance est restée sur la carte CPU, `RDY_N_GFX` est tirée vers le bas : carte absente vue **présente** (chaque accès attend alors 40 µs, rien ne se fige) | ohmmètre entre 41 et GND de la carte CPU, carte graphique débranchée : > 1 MΩ attendu ; sinon retirer la résistance (fiche d'essai de l'étape 1) |
| 8 | Impulsion parasite sur `RST_N` (§28.6) : déduite de l'effet du filtre, pas vue à l'oscilloscope. La carte E/S reçoit le même fil **sans filtre** | oscilloscope sur `RST_N` pendant `gfx_diag` ; ajouter le filtre à `es_ref.v` si la carte E/S se réinitialise seule |
| 9 | Jamais lancés sur les vraies cartes : bitstream 480p, `CPU_VIDEO = 0`, `play.imx`, `gif.imx`, `vi`, `arcenciel` | fiches §27.5, §28.5 |
| 10 | Débits 7 à 14 % sous la simulation (§28.6) : balayage soupçonné, non prouvé | mesurer avec l'affichage coupé |

---

## 19. Étape 0 — point de départ ✅

- Branche `carte-graphique` dans un worktree séparé (`/Users/shikosu/Documents/IM-1-gfx`), partie du commit 51f71cc
  (étape 7 du rapport 15). Le travail **non commité** de l'étape 8 (dans `IM-1/`) n'est ni modifié ni inclus ; après chaque
  étape, un **contrôle croisé** recopie `IM-1/` (avec l'étape 8) dans un dossier temporaire, y ajoute les fichiers de la
  branche (`git merge-file` pour les fichiers touchés des deux côtés, base 51f71cc) et relance toute la suite.
- **Suite de tests au départ : elle ne passait pas sur ce Mac.** Premier passage (20 min 35 s) : 37 bancs en
  « ECHEC de compilation » et 4 tests Python plantés, pour trois raisons sans lien avec la carte graphique :

| Cause | Effet | Correction |
|---|---|---|
| `tb_system_ref.v:189` (tâche `rx_pkt` du faux appareil USB) remet à 0 `ep2_tog`, `bphase`, `cbw_n`, déclarés plus bas (l.274-275) ; Icarus 13.0 refuse (« Check for declaration after use ») | 35 bancs ne compilent pas : tb_usb_ref, tb_top_kbd/noise/health/health_es, tb_leds_sante, tb_kbd_* (5), tb_usb5_* (9), tb_usb6u_* (9), tb_usb6_* (5), tb_system_ref | les 2 lignes de déclaration remontées avant la tâche (commit de l'étape 0). **Le même défaut est dans la copie de l'étape 8** (`IM-1/tb_system_ref.v`, l.190 et 275) : à corriger là-bas aussi |
| `mkfs.fat`, `fsck.fat` (dosfstools) et `mtools` absents | test_stream_emu, test_usb_emu, tb_usb7 (image non fabriquée) plantent | `brew install dosfstools mtools` |
| `numpy` (et Pillow) absents du Python 3.14 de Homebrew | test_play_emu plante | environnement Python séparé pour les tests (`python3 -m venv`, `pip install numpy pillow`), mis en tête du `PATH` au lancement ; rien d'installé dans le Python du système |
| `run_tests.sh` : les 6 tests `fat32_*` comptaient les lignes `ECHEC` d'un script… qui plantait avant d'en écrire : **6 faux OK** | une panne du système de fichiers serait passée inaperçue | le test exige maintenant la dernière ligne « echecs : 0 » |

- Deuxième passage (après corrections) : **« Tous les tests passent. »** en 31 min 25 s (Mac chargé par d'autres simulations en
  parallèle ; 20 min 35 s pour le premier passage, machine moins chargée).
- `gw_sh` marche en ligne de commande (§13.1) : resynthèse de la carte E/S = chiffres identiques au rapport Gowin de Téo.

## 20. Étape 1 — la liaison

### 20.1 Les fichiers

| Fichier | Contenu |
|---|---|
| `im1_ref.v` | **carte CPU** : nouveau module `im1r_gbridge` (pont vers la carte graphique, FIFO de 8 écritures postées) ; `im1r_bridge` + entrée `bus_free` ; `im1r_core` : paramètres `GFX_MASK`, `GFX_MIRROR`, `GFX_WIN`, décodage, `LINK_STAT[3:2]` ; `im1r_top` : ports `bus_req_gfx`/`bus_ack_gfx`/`bus_rdy_n_gfx`, hôte USB local et `pll_usb` seulement en simulation |
| `im1_ref.cst`, `im1_ref.sdc` | broches 41/71/72 ; contraintes de la carte CPU (nouvelles : l'ancien projet Gowin n'en avait pas) |
| `gfx/gfx_ref.v` | **carte graphique** : `im1gfx_link` (esclave du bus), `im1gfx_afifo` (FIFO asynchrone, Gray), `im1gfx_core`, `im1gfx_top` |
| `gfx/gfx_ref.cst`, `gfx/gfx_ref.sdc`, `gfx/build_gfx.tcl` | broches, horloges, synthèse en ligne de commande (`sh gfx/gw_build.sh gfx/build_gfx.tcl <dossier>`) |
| `tb_glink.v`, `exemples/gfx_link_sim.asm` | bancs (écrits par le vérificateur à partir de ce rapport) |
| `tb_top_sansusb.v` | carte CPU vue par la synthèse (sans hôte USB local) |
| `exemples/gfx_link_test.asm` | **essai de la liaison sur les vraies cartes** |
| `outils/gfx_card.py`, `outils/im1emu.py`, `outils/test_gfx_link_emu.py` | émulation de la carte graphique (registres, miroir, coût du pont, défauts injectables) ; crochets de 7 lignes dans l'émulateur |
| `gfx/run_gfx_tests.sh`, `gfx/mutants.py` | bancs de la carte graphique (appelés par `run_tests.sh`) ; mutants |

### 20.2 Ce que les bancs vérifient

| Banc | Vérifie |
|---|---|
| `tb_glink` | pont + carte avec retards de fils, 6 réglages (fils 2-15 ns, `clk_core` 74,25 et 54 MHz, 720p/480p) + 1 réglage piégé (AD[3] coupé, doit échouer) ; ≈ 11 500 transactions aléatoires avec `bus_free` qui tombe au hasard ; `GFX_ID`, valeurs au reset, `GFX_CNT`, 8 écritures postées sans attente et la 9e en attente, ordre écriture → lecture dans le domaine du cœur, paquets mal formés (`GFX_ERR`, pas d'`ACK`, la liaison repart), `bus_rst_n` au milieu d'un paquet, collisions, établissement/maintien |
| `tb_glink_absent` | carte absente : écritures jetées sans attente, lecture 0x0000 + `rfail` au cycle suivant, bus jamais pris |
| `tb_glink_timeout` | carte muette : délai, lecture 0x0000, `stat[1]` collant jusqu'à `stat_clr`, la liaison repart |
| `tb_glink_sys` | IM-1 complet + carte E/S + carte graphique sur le bus partagé : `gfx_link_sim.asm`, 100 tours mêlant les deux cartes, rafale de 12 écritures postées, compteurs des deux cartes justes, jamais deux `REQ` ensemble, aucune collision |
| `tb_glink_sys_absent` | le même programme sans carte graphique : il finit, lit 0, la carte E/S reste juste |
| `tb_top_sansusb` | la carte CPU telle que synthétisée (sans hôte USB local) : invite du moniteur, touche tapée au clavier de la carte E/S |
| `test_gfx_link_emu` | `gfx_link_test.asm` dans l'émulateur : carte présente (« RESULTAT : OK »), absente, muette, fil AD collé, paquets mal formés |

**Résultats en simulation (15/12/2026)** : les 7 tests de l'étape 1 passent (`tb_glink` : 11 511 transactions sur
6 réglages, le réglage piégé échoue comme prévu ; `tb_glink_sys` : 0 erreur des deux cartes). Mutants (`python3 gfx/mutants.py
gfx/gfx_ref.v im1_ref.v`, ≈ 40 s) : **les 20 défauts injectés sont détectés**, chaque banc en détecte au moins un
(tb_glink 11, tb_glink_timeout 11, tb_glink_sys 7, tb_glink_absent 1, tb_glink_sys_absent 1). Au premier passage, M09
(« la réponse en retard d'une lecture abandonnée n'est pas jetée ») passait : dans le scénario du banc, la valeur
périmée était écrasée par la bonne avant d'être prise (le cœur est 3 fois plus rapide que le bus) ; le vérificateur a
rendu l'essai robuste (cœur ralenti à 7,4 MHz, 3 dates de reprise, valeurs toutes différentes). **Suite complète** (`run_tests.sh`, qui appelle `gfx/run_gfx_tests.sh`) : « Tous les tests passent » ; **contrôle
croisé** avec l'étape 8 non commitée (`im1emu.py`, `run_tests.sh`, `tb_system_ref.v` fusionnés sans conflit) : tout passe aussi,
bancs `tb_usb8u_s0-7`, `tb_usb8`, `tb_usb8_fsck` compris. Durée des tests de la carte graphique : ≈ 45 s (dont 25 s pour
`tb_top_sansusb`).

**Synthèse (`gw_sh`, GW2AR-LV18QN88C8/I7)** :

| | Logique (LUT + ALU + SSRAM) | Registres | BSRAM | rPLL | E/S | Fmax | Marge de setup |
|---|---|---|---|---|---|---|---|
| Carte CPU avant (51f71cc, sans `.sdc`) | 2 518 / 20 736 (13 %) | 1 015 | 44/46 | 2/2 | 44/66 | `clk_pix` 47,9 MHz | 9 violations sur l'horloge inventée `O_sdram_clk_d_4` (pire −2,628 ns) |
| Carte CPU après (étape 1, avec `im1_ref.sdc`) | 2 899 (14 %) : 2 620 LUT | 1 410 | 44/46 | **1/2** | 45/66 | `clk_pix` 50,0 MHz | +17,134 ns (setup), +0,211 ns (hold) ; 4 violations de *recovery* sur le reset HDMI, vues seulement à l'étape 10 (§28.1) |
| Carte graphique (étape 1) | 547 (3 %) | 440 | 0/46 | 1/2 | 31/66 | `clk_core` 141,7 MHz (74,25 visés), `bus_clk` 153,4 MHz | +6,411 ns (setup), +0,334 ns (hold) |

Le pont et le miroir coûtent ≈ 380 LUT et 395 bascules sur la carte CPU ; une rPLL y est libérée (`pll_usb`). Les 9
« violations » de la carte CPU disparaissent avec le fichier de contraintes : elles venaient d'une horloge à 100 MHz que
Gowin inventait faute de `.sdc` (point de §2). **[À VÉRIFIER]** : le nom `O_sdram_clk_d_s0` cité par `im1_ref.sdc` vient
de la synthèse ; s'il change, l'horloge inventée revient (regarder le rapport de timing après chaque synthèse).

Choix faits pendant l'étape :
- `im1r_bridge` a aussi une sortie `on_bus` ; le pont graphique part si `~on_bus_E/S & ~attente_E/S` : la carte E/S passe
  d'abord ;
- le pont graphique n'est construit que si un paramètre `GFX_*` est non nul : avec les défauts de `im1r_core`, la logique
  est celle d'avant ;
- carte graphique : `RESET` des rPLL = S1 seul ; LED 0 comptée sur `clk_core` (si elle clignote, quartz et PLL du cœur
  tournent) ; le consommateur de la FIFO asynchrone prend un mot par cycle de `clk_core` sans jamais attendre ;
- émulateur : coût du pont compté (lecture 5 + 12 cycles, écriture postée 3 cycles, bus occupé 12 cycles) ; défauts
  injectables (fil `AD[n]` collé, paquets mal formés, carte muette).

### 20.3 Câblage (en plus de celui de la carte E/S, rapport 15 §13.3)

| Fil | Broche carte CPU | Broche carte graphique |
|---|---|---|
| `CLK` | 77 | 77 |
| `RST_N` | 73 | 73 |
| `WE` | 74 | 74 |
| `AD[0]` … `AD[7]` | 75, 27, 28, 25, 26, 29, 30, 31 | mêmes numéros |
| `REQ_GFX` | **72** | **80** |
| `ACK_GFX` | **71** | **86** |
| `RDY_N_GFX` | **41** | **48** |
| **GND** | au moins 3 fils GND, dont un qui longe `CLK` | |
| 5 V | **jamais relié** | |

**Jamais** `REQ_GFX`/`ACK_GFX` vers 71/72 de la carte E/S (2e port USB). `CLK` en étoile depuis la carte CPU (deux fils
de même longueur), pas en chaîne.

### 20.4 Mise en route, dans l'ordre (fiche d'essai)

0. **Avant de câbler** : carte CPU hors tension, **ohmmètre entre la broche 41 et GND** : > 1 MΩ attendu. Si on lit ≈ 15 kΩ
   (résistance de l'ancien hôte USB, rapport 15 §15), la retirer : sinon la carte absente serait vue présente.
1. **Carte CPU** : `im1_ref.v`, `im1_ref.cst` **et** `im1_ref.sdc` de la branche dans le projet `FPGA/im1` (la copie se fait à
   l'étape 10, après sauvegarde de l'ancien fichier sous `im1_ref_avant_GFX.v` ; ajouter `im1_ref.sdc` à la liste des
   fichiers du projet). Sans carte graphique : l'IM-1 marche comme avant ; `R F0F0` → bit 2 = 0.
2. **Carte graphique** : `sh gfx/gw_build.sh gfx/build_gfx.tcl <dossier>` → `impl/pnr/gfx_720.fs`, programmation en flash.
   Seule (sans bus) : **LED 0 clignote**, LED 2 allumée (PLL du cœur), LED 4 éteinte (pas d'horloge de bus).
3. Couper les alimentations, câbler (§20.3), rallumer **les trois cartes ensemble** (une carte éteinte reliée au bus
   peut être alimentée par ses broches). LEDs de la carte graphique : 0 clignote, 2 et 4 allumées.
4. `python3 outils/im1send.py exemples/gfx_link_test.asm --follow` : attendre « RESULTAT : OK » (≈ 2,5 s) ;
   pendant ce temps, la LED 5 de la carte graphique s'allume (activité) et ses LEDs recopient l'état du test.
5. Oscilloscope (4 voies) pendant `gfx_link_test` : voie 1 `CLK` à la broche 77 **de la carte graphique** (forme,
   rebonds), voie 2 `REQ_GFX` (80), voie 3 `ACK_GFX` (86), voie 4 `AD[0]` (75). Attendu : `REQ` haut 4 cycles (écriture)
   ou 2 cycles (lecture) ; `ACK` 2 cycles, ≈ 4 cycles après la chute de `REQ` (écriture) ; lecture : 2 octets tenus
   2 cycles chacun, `ACK` haut, ≈ 9 cycles après `REQ` ; jamais `REQ` (80) et `REQ` de la carte E/S en même temps (le
   vérifier avec la voie 4 sur `REQ` de la carte E/S pendant que la carte E/S travaille, ex. `link_test.asm`).

Si ça ne marche pas : même grille que le rapport 15 §13.5 (`RESULTAT : ECHEC` avec le premier mot faux : bit n et n+8
faux → fil `AD[n]` ; « ABSENTE » → `RDY_N_GFX` (41 ↔ 48), `CLK`, `RST_N`, masse ; « NE REPOND PAS » → `ACK_GFX`
(71 ↔ 86) ou `WE`).

## 21. Étape 2 — l'image : PLL, balayage, TMDS, mire, texte 80×30

### 21.1 Les fichiers

| Fichier | Contenu |
|---|---|
| `gfx/video_gfx.v` | `im1gfx_vram` (VRAM miroir 3 × 1 024 mots, écrite en `clk_core`, lue en `clk_pix`) ; `im1gfx_video` (balayages 720p / 480p / `SIM_PETIT`, mire, texte 80×30, curseur, palettes) |
| `gfx/tmds_gfx.v` | encodeur TMDS : **copie générée** de `im1r_tmds_encoder` (`im1_ref.v`) par `outils/mk_gfx_copies.py` ; `--check` vérifie qu'elle est à jour |
| `gfx/gfx_ref.v` | `im1gfx_core` : registres vidéo (miroir de 0x8000-0x8BFF et 0xF010-0xF017), `GFX_DISP`, `GFX_VFRAME`, `GFX_STAT[5:6]`, chien de garde `bus_mort`, deux resets (§4.3) ; `im1gfx_top` : rPLL vidéo + `CLKDIV` ÷5, rPLL du cœur, `OSER10` + `TLVDS_OBUF` |
| `gfx/gfx_top480.v`, `gfx/gfx_ref480.sdc`, `gfx/build_gfx480.tcl` | bitstream 640×480 (`gw_sh` ne sait pas changer un paramètre du module de tête) |
| `gfx/gfx_ref.cst`, `gfx/gfx_ref.sdc`, `gfx/build_gfx.tcl` | + paires HDMI 33-40, horloges `clk_pix` / `clk_core` |
| `im1_ref.v` | une seule valeur : `GFX_MIRROR = 3'b001` dans `im1r_top` (le miroir de la VRAM et des registres vidéo part vers la carte graphique) |
| `tb_gvid.v`, `gfx/verif/modele_texte720.py` | bancs vidéo et modèle Python du texte 720p (écrits par le vérificateur à partir de ce rapport et de `im1r_video`, sans lire le RTL vidéo de la carte graphique) |
| `exemples/gfx_texte.asm` | **essai du texte sur les vraies cartes** (les deux écrans doivent montrer la même chose) |
| `outils/gfx_model.py`, `outils/gfx_card.py`, `outils/test_gfx_texte_emu.py` | modèle de l'image (texte 480p/720p, mire) ; émulation de l'affichage ; test de `gfx_texte.asm` dans l'émulateur |

### 21.2 Ce que les bancs vérifient

| Banc | Vérifie |
|---|---|
| `tb_gmire` | balayage réduit (`SIM_PETIT`) : mire si `bus_rst_n` = 0 avec `bus_clk` arrêtée, si `bus_rst_n` = 0 avec `bus_clk` qui bat, si `GFX_DISP` = 2 (changement seulement entre deux images), si `bus_clk` s'arrête avec `bus_rst_n` = 1 (chien de garde) ; retour à l'image d'avant ; `GFX_DISP` revenu à 0 après un reset du bus ; `GFX_STAT[6]` et `GFX_VFRAME` lus par le bus pendant 4 images |
| `tb_gmire720` | la mire en vrai 720p (une image) |
| `tb_gtexte` | texte 480p : **pixel pour pixel égal à la carte CPU** (`im1r_video` du dépôt, même VRAM, mêmes registres, envoyés par le pont) |
| `tb_gtexte720` | texte 720p = modèle Python ; tous les traits horizontaux font 2 lignes, les espaces 1 ligne |
| `mk_gfx_copies` | `gfx/tmds_gfx.v` est la copie exacte de `im1r_tmds_encoder` |
| `test_gfx_texte_emu` | `gfx_texte.asm` dans l'émulateur (480p et 720p) ; mire, noir, mire forcée, `VID_MODE[0]` = 1 → noir, retour au texte |
| bancs de l'étape 1 | rejoués avec `GLINK_ETAPE = 2` (`GFX_STAT` = 0x0001 en 480p, 0x0021 en 720p) |

Dans les quatre bancs vidéo, chaque image est vérifiée **deux fois** : sur la sortie de déverminage (`dbg_rgb`, `dbg_de`,
`dbg_hs`, `dbg_vs`), et sur les 3 flux TMDS décodés par un décodeur écrit d'après la norme DVI 1.0. Chaque symbole doit
être exactement celui que donne l'algorithme DVI. De plus, `de`, `hsync` et `vsync` sont contrôlés à chaque pixel avec
leurs polarités (§8.1).

**Résultats en simulation (16/12/2026)** :
- Les 4 bancs vidéo passent (`tb_gmire` 27 s, `tb_gmire720` 34 s, `tb_gtexte` 42 s, `tb_gtexte720` 51 s), ainsi que
  `mk_gfx_copies --check`, `test_gfx_texte_emu` (ECHECS : 0) et les 5 bancs de l'étape 1.
- Mutants (`python3 gfx/mutants.py gfx/gfx_ref.v im1_ref.v`) : **les 41 défauts injectés sont détectés** (20 de la
  liaison, 21 de la vidéo : balayages, mire, chien de garde, registres, texte 480p/720p, curseur, VRAM, TMDS). Chaque
  banc en détecte au moins un : tb_gmire 14, tb_gmire720 8, tb_gtexte 14, tb_gtexte720 13 ; bancs de l'étape 1 comme au §20.
- Suite complète (`run_tests.sh`) sur la copie de l'étape 2 : « Tous les tests passent » (3 085 s, le PC étant chargé).
  Le contrôle croisé avec l'étape 8 a été fait avec les étapes 2 et 3 ensemble (§22).

**Synthèse (`gw_sh`, GW2AR-LV18QN88C8/I7)** :

| Carte graphique | Logique | BSRAM | rPLL | Fmax `clk_pix` | Fmax `clk_core` | Marge de setup |
|---|---|---|---|---|---|---|
| 720p (`gfx_720.fs`) | 1 164 / 20 736 (6 %) | 5/46 | 2/2 | 122,5 MHz (74,25 visés) | 124,2 MHz (74,25 visés) | +5,30 ns, 0 violation |
| 480p (`gfx_480.fs`) | 1 135 (6 %) | 5/46 | 2/2 | 130,2 MHz (25,2 visés) | 139,0 MHz | +6,27 ns, 0 violation |

BSRAM : VRAM 3 blocs (une seule mémoire de 3 072 mots en prenait 4 : Gowin arrondit à 4 096), police 2 blocs. La carte
CPU ne change que d'une constante (`GFX_MIRROR`) : sa synthèse est celle du §20.

**[À VÉRIFIER]** : Gowin n'analyse pas l'horloge série de l'`OSER10` (371,25 MHz en 720p, §2). Seule l'image sur un vrai
écran prouvera que le 720p passe. Si elle ne passe pas, utiliser le repli 480p.

Choix faits pendant l'étape :
- **Police lue par un seul port, deux fois par pixel** (§8.2) : la lecture des deux ports ensemble recopiait la ROM
  (4 blocs au lieu de 2).
- **VRAM en 3 mémoires de 1 024 mots** (bits 11-10 de l'adresse = numéro du bloc).
- **Police pour la synthèse** : `im1gfx_top` donne `"../font_ref.hex"`, car Gowin lit le `$readmemh` à partir du dossier
  de `video_gfx.v`. C'est la même police que la carte CPU.
- **`GFX_DISP` = 3** (valeur non définie au §6.2) : écran noir.
- **Latences** : la sortie de déverminage a 5 cycles de `clk_pix` de retard sur le compteur de balayage, le TMDS 6. Sur
  la carte CPU, le retard est de 3 cycles. Les deux écrans ne sont pas calés entre eux de toute façon, car leurs
  balayages sont indépendants.
- Dans `im1r_video` (carte CPU), `de_d1` et `de_d2` n'ont pas de reset. La comparaison commence donc à la 2e image
  (défaut sans effet à l'écran).

### 21.3 Câblage

Celui du §20.3, plus l'écran sur le **connecteur HDMI de la carte graphique**. L'écran de la carte CPU reste branché
pour comparer.

### 21.4 Mise en route, dans l'ordre (fiche d'essai)

1. Carte graphique **seule** (sans bus), bitstream 720p (`sh gfx/gw_build.sh gfx/build_gfx.tcl <dossier>`) : la **mire**
   doit apparaître (8 bandes, cadre blanc). L'écran doit annoncer 1280×720 60 Hz.
   - LEDs : 0 clignote, 1 et 2 allumées, 3 éteinte (SDRAM : étape 3), 4 éteinte.
   - Pas d'image : essayer le bitstream 480p (`gfx/build_gfx480.tcl`). Si le 480p marche et pas le 720p, c'est le débit
     série (point [À VÉRIFIER] ci-dessus) : garder le 480p et le noter. LED 1 éteinte : PLL vidéo non verrouillée.
2. Câbler le bus (§20.3), allumer les trois cartes ensemble. Pendant le reset de la carte CPU, la mire est affichée ;
   ensuite, **le même texte que sur l'écran de la carte CPU** (moniteur), en cases de 16×24.
3. Débrancher le fil `CLK` (77) de la carte graphique : la mire revient en moins d'une image (chien de garde) ; le
   rebrancher : le texte revient.
4. `python3 outils/im1send.py exemples/gfx_texte.asm --follow` (≈ 12 s) : titre, police complète, 16 × 16 couleurs (case
   unie sur la diagonale), texte qui défile, curseur fixe puis clignotant ; à la fin « RESULTAT : OK » (`GFX_VFRAME` et
   `VID_FRAME` ont avancé d'autant, à 1 près). Les deux écrans doivent être identiques, à l'échelle près.
5. Oscilloscope : les paires TMDS sont trop rapides pour un oscilloscope ordinaire. On ne vérifie que la **présence**
   de l'horloge TMDS (74,25 MHz en 720p) sur la paire 33/34, avec une sonde à la masse courte.

Si le texte est faux mais que la mire est juste, le défaut vient du miroir : relire `GFX_CNT` (0xF0A2). Il doit
augmenter quand on écrit dans la VRAM. Il faut aussi `R F0F0`, bit 2 = 1.

## 22. Étape 3 — la SDRAM de la carte : rafales, auto-test, `GFX_SDCAL`, fenêtre 0xE000

> **Commit commun aux étapes 2 et 3.** Le dossier temporaire qui contenait la copie validée de l'étape 2 a été effacé
> (redémarrage du PC) avant le commit de l'étape 2. Entre-temps, l'étape 3 avait déjà modifié `gfx/gfx_ref.v`,
> `outils/gfx_card.py`, `outils/test_gfx_link_emu.py` et les scripts de synthèse : l'état exact de l'étape 2 n'existait
> plus. Les deux étapes partent donc dans un seul commit. Tous les bancs de l'étape 2 sont rejoués avec le RTL de
> l'étape 3 et passent (§22.2).

### 22.1 Les fichiers

| Fichier | Contenu |
|---|---|
| `gfx/sdram_gfx.v` | `im1gfx_sdram` : contrôleur en rafales (page entière + BURST TERMINATE), arbitre à 4 clients, rafraîchissement, capture réglable ; `im1gfx_sdtest` : auto-test |
| `gfx/gfx_ref.v` | `im1gfx_core` : fenêtre 0xE000-0xEFFF, `GWIN_BANK` (0xF0A8), `GFX_SDCAL` (0xF0AE), `GFX_STAT[4, 8, 9]`, LED 3 ; `im1gfx_top` : broches de la SDRAM intégrée, `O_sdram_clk = ~clk_core`, paramètre `SDCAL_INIT` |
| `gfx/gfx_top480.v`, `gfx/build_gfx.tcl`, `gfx/build_gfx480.tcl` | `SDCAL_INIT` transmis ; `sdram_gfx.v` ajouté à la synthèse |
| `gfx/gfx_ref.sdc`, `gfx/gfx_ref480.sdc` | horloge inversée `clk_core_n` déclarée (voir plus bas) |
| `gfx/verif/sdram_rafale_model.v` | modèle de la puce EM638325 **avec rafales** (vérificateur, d'après la fiche Rev 1.4 et `sdram/sdram_model.v`) |
| `tb_gsdram.v` | bancs `tb_gmodel`, `tb_gsdram` (74,25 MHz), `tb_gsdram54` (54 MHz) |
| `exemples/gfx_sdram.asm` | **essai de la SDRAM sur les vraies cartes** (recherche du réglage de capture, fils DQ, lignes d'adresse, vitesse) |
| `outils/gfx_card.py`, `outils/test_gfx_sdram_emu.py` | émulation de la SDRAM (fenêtre, auto-test, défauts injectables) ; test de `gfx_sdram.asm` |

### 22.2 Ce que les bancs vérifient

| Banc | Vérifie |
|---|---|
| `tb_gmodel` | le modèle de puce seul : page entière avec retour à la colonne 0, BURST STOP, BL 4, CL 2 et 3, DQM, X entre tAC et tOH ; 8 fautes de délai et le manque de rafraîchissement doivent être vus |
| `tb_gsdram`, `tb_gsdram54` | pont + cœur + modèle, fils à retards, 7 réglages en parallèle : **matrice** des 8 réglages de capture × 3 jeux de retards, comparée à la fenêtre de validité calculée d'après tAC/tOH ; auto-test au reset **local** seulement (le reset du bus garde `GFX_SDCAL` et la SDRAM) ; fenêtre 0xE000 (≈ 3 400 accès aléatoires, ≈ 5 800 changements de `GWIN_BANK`, moitiés de mot) ; rafraîchissement ; latence ; 4 réglages piégés (DQ collés, ligne d'adresse, banque) et 5 cellules défectueuses vus par l'auto-test |
| `test_gfx_sdram_emu` | `gfx_sdram.asm` dans l'émulateur : carte saine, mauvais réglage de départ (le programme trouve le bon), fil DQ collé et ligne coupée (bon numéro affiché), carte absente ou muette (fin propre) |

**Matrice de capture** (P = l'auto-test réussit ; R = front montant, F = descendant ; chiffre = `rd_extra` ; fils SDRAM =
retards horloge / commande / donnée en ns) :

| clk_core | fils | R0 | R1 | R2 | R3 | F0 | F1 | F2 | F3 |
|---|---|---|---|---|---|---|---|---|---|
| 74,25 MHz | 1/1/1 | - | - | - | - | **P** | - | - | - |
| 74,25 MHz | 2/3/3 | - | P (limite) | - | - | **P** | - | - | - |
| 74,25 MHz | 2/2/7 | - | P | - | - | - | - | - | - |
| 54 MHz | 1/1/1 | P | - | - | - | **P** | - | - | - |
| 54 MHz | 2/3/3 | - | - | - | - | **P** | - | - | - |
| 54 MHz | 2/2/7 | - | P | - | - | P | - | - | - |

Partout où le calcul se prononce, il donne le même résultat que la simulation. Le réglage du rapport (F0 = 3'b100) passe
dès que les fils sont courts. Avec 7 ns sur les données, il faut F0 ou R1 : c'est le rôle de `gfx_sdram.asm` sur la carte.

**Résultats en simulation (20/12/2026)** :
- les 18 tests de `gfx/run_gfx_tests.sh` (étapes 1 à 3) passent en 462 s ;
- latence d'une lecture de la fenêtre : au plus 110 cycles du bus à 74,25 MHz, 145 à 54 MHz (mesurée pendant un
  auto-test), loin sous les 768 cycles du délai de l'esclave ; au pire ≈ 540 cycles de `clk_core` par le calcul quand le
  balayage et le moteur travailleront (étapes 4 et 5) ;
- banc de mise au point de l'agent RTL (auto-test complet de 2 097 152 mots) : 58,5 ms à 74,25 MHz, 80,3 ms à 54 MHz ;
  4 171 rafraîchissements en 58,5 ms, soit plus que les 4 096 par 64 ms demandés ; écart maximal entre deux AUTO REFRESH
  de 14,3 µs ;
- mutants (`python3 gfx/mutants.py gfx/gfx_ref.v im1_ref.v -j 2`, 87 min) : **les 63 défauts injectés sont détectés**
  (M01-M20 liaison, V01-V21 vidéo, S01-S19 SDRAM, S20-S22 modèle de puce). Chaque banc en détecte au moins un : tb_gsdram 19,
  tb_gsdram54 19, tb_gmodel 3 ; les autres comme aux §20 et §21 ;
- suite complète (`run_tests.sh`) : « Tous les tests passent » (3 040 s) ; contrôle croisé avec l'étape 8 non commitée
  (`im1emu.py`, `run_tests.sh`, `tb_system_ref.v` fusionnés sans conflit) : tout passe aussi, bancs `tb_usb8u_s0-7`,
  `tb_usb8`, `tb_usb8_fsck` compris (2 791 s).

**Synthèse (`gw_sh` 1.9.11.03, GW2AR-LV18QN88C8/I7)** :

| Carte graphique | Logique | Registres | BSRAM | rPLL | Fmax `clk_core` | Fmax `clk_pix` | Pire marge setup / hold |
|---|---|---|---|---|---|---|---|
| 720p | 1 925 / 20 736 (10 %) : 1 574 LUT, 249 ALU, 17 SSRAM | 1 835 | 5/46 | 2/2 | 114,7 MHz (74,25 visés) | 105,2 MHz (74,25 visés) | +3,96 / +0,211 ns, 0 violation |
| 480p | 1 888 (10 %) | 1 798 | 5/46 | 2/2 | 104,7 MHz | 124,4 MHz (25,2 visés) | +3,92 / +0,318 ns, 0 violation |

Le plafond du plan (marge ≥ +0,5 ns sur `clk_core` à 74,25 MHz) est tenu : le repli à 54 MHz n'est pas nécessaire. Les
marges changent de 0,5 à 1 ns d'une synthèse à l'autre, parce que le placement n'est pas déterministe.

**Le piège du `.sdc`** : la puce reçoit `~clk_core`. Sans contrainte, Gowin invente une horloge de 100 MHz sur
l'inverseur et voit 32 fausses violations (−2,1 ns) sur la capture des DQ. Le `.sdc` déclare donc l'horloge inversée
(`create_generated_clock … -invert` sur `O_sdram_clk_d_s0/F`, préfixe `u_top/` en 480p). C'est le même piège et la même
correction que pour la carte CPU (§20). **[À VÉRIFIER]** comme au §20 : ce nom vient de la synthèse ; s'il change,
l'horloge inventée revient.

Choix et écarts :
- **Page entière + BURST TERMINATE** plutôt que des rafales de 8 enchaînées. Une rafale de n mots (1 à 256) part de
  n'importe quelle colonne avec une seule commande, pour le même débit. Le modèle à rafales le vérifie, mais **seulement en
  simulation [À VÉRIFIER]** sur la puce.
- **Une seule banque ouverte à la fois** : chaque rafale referme sa ligne (≈ 6 cycles perdus par rafale, peu devant 256 mots).
- **Écart à l'arbitre du §9** : si la fenêtre du CPU attendait déjà quand une rafale du balayage a été accordée, elle passe
  avant la rafale suivante du balayage (une seule fois). C'est ce qui borne sa latence sous le délai de l'esclave.
- **tRRD** = ⌈14 ns / T⌉ (2 cycles à 74,25 MHz, 1 à 54 MHz) ; les autres délais sont calculés de la même façon depuis
  `CLK_HZ` (§9).
- **Deux règles pour les programmes** :
  - ne pas toucher à 0xE000 avant `GFX_STAT[8]` = 1. Pendant ≈ 250 µs après un reset local, l'accès attend
    l'initialisation de la puce, et la liaison dépasserait son délai (lecture 0x0000, `GFX_ERR`) ;
  - ne pas écrire dans la zone testée pendant un auto-test, sinon il signale une fausse erreur.
- **Constat sur `sdram/sdram_model.v` (Téo)** : ce modèle sort la donnée lue un cycle trop tard (au front E0 + CL au lieu de
  E0 + CL − 1 ; fiche EM638325 p.21, figure 2 : READ en T4, donnée prise en T6). Avec lui, seuls R1 et F1 passeraient.
  L'agent RTL avait un moment mis `SDCAL_INIT` = 3'b101 pour cette raison, puis il est revenu à 3'b100. **[À VÉRIFIER]** :
  savoir si ce décalage a joué sur le réglage de la carte CPU (`im1r_sdram`, rapports 08 et 09). Le fichier n'a pas été
  modifié.
- Les bascules de capture des DQ sont dans la logique, pas dans les blocs d'E/S : la fenêtre réelle peut être décalée de
  quelques ns par rapport à la simulation **[À VÉRIFIER]**. Si le réglage reste fragile sur la carte, les registres d'E/S
  (`-pack_io_regs`) ou un IDDR sont la suite logique.

### 22.3 Câblage

Aucun fil de plus : la SDRAM est **dans** le boîtier du GW2AR-18. Ses broches (`O_sdram_*`, `IO_sdram_dq`) sont des noms
réservés de Gowin, sans ligne dans le `.cst`, comme sur la carte CPU.

### 22.4 Mise en route, dans l'ordre (fiche d'essai)

1. Bitstream de l'étape 3 (`sh gfx/gw_build.sh gfx/build_gfx.tcl <dossier>`). Carte graphique seule : la **LED 3
   s'allume** ≈ 60 ms après la mise sous tension (auto-test réussi avec le réglage F0). LED 3 éteinte : la capture ou la
   puce est en cause, continuer quand même au point 2.
2. Les trois cartes reliées comme au §20.3 :
   `python3 outils/im1send.py exemples/gfx_sdram.asm --follow` (≈ 1 s).
3. Lire à l'écran :
   - le résultat de l'auto-test de départ, puis la liste des 8 réglages de capture avec OK ou ERREUR. Noter **lesquels
     passent** : c'est la mesure qui manque au §9 ;
   - les 8 motifs de la fenêtre sur 5 banques ;
   - la vitesse (≈ 2 100 k mots/s en écriture, ≈ 1 000 k mots/s en lecture attendus) ;
   - « RESULTAT : OK ».
4. Si le réglage retenu n'est pas F0 (4), recopier sa valeur dans le paramètre `SDCAL_INIT` de `im1gfx_top`
   (`gfx/gfx_ref.v`) et resynthétiser. Le réglage écrit par le programme survit au reset du bus, mais pas à la mise hors
   tension.
5. « fil DQn colle » ou « ligne A16[k] » : la puce ou le placement des E/S est en cause (pas un fil du bus). Noter le
   numéro et la place dans la puce (colonne, banque, ligne) que le programme affiche.

## 23. Étape 4 — images F16, double tampon, `DISP_*`, texte par-dessus

### 23.1 Les fichiers

| Fichier | Contenu |
|---|---|
| `gfx/video_gfx.v` | `im1gfx_linebuf` : 2 lignes d'image dans 3 BSRAM (passage `clk_core` → `clk_pix`) ; `im1gfx_fetch` : lecture de chaque ligne **une seule fois**, 2 lignes d'avance, lignes 0 et 1 lues pendant le blanking vertical ; chemin de l'image dans `im1gfx_video` (×1 / ×2, centrage, RGB565 → 24 bits, texte par-dessus) |
| `gfx/gfx_ref.v` | registres `GFX_DISP` (0xF0A9), `DISP_BASE_H/L` (0xF0AA/AB), `DISP_W` (0xF0AC), `DISP_H` (0xF0AD) ; photo au début du blanking vertical ; `GFX_STAT[3]` et `GFX_STAT[11]` ; client « balayage » de l'arbitre SDRAM |
| `gfx/sdram_gfx.v` | commentaire seulement (le client 0 de l'arbitre est maintenant branché) |
| `tb_gimg.v` | bancs `tb_gimg`, `tb_gdbuf` (SIM_PETIT 160×90), `tb_gimg480`, `tb_gimg720` (balayages réels) ; vérificateur, écrits d'après le rapport seulement (`gfx/verif/LISEZMOI.md`) |
| `gfx/mutants.py` | mutants I01-I15 ; option `-k` (un mutant déjà détecté n'est pas rejoué sur les bancs suivants) |
| `outils/mkgfximg.py` | photo (JPEG, PNG…) → fichier `.F16` pour la carte SD |
| `exemples/gfx_img.asm` | **essai des images sur les vraies cartes** (deux images, double tampon, ×1 / ×2, texte par-dessus, fichier `.F16`) |
| `outils/gfx_card.py`, `outils/gfx_model.py`, `outils/test_gfx_img_emu.py` | émulation des images F16 ; modèle d'image ; test de `gfx_img.asm` (109 vérifications) |
| `tb_glink.v`, `gfx/run_gfx_tests.sh` | étape 4 par défaut (masque des bits de `GFX_STAT`) ; 4 bancs et 1 test d'émulateur de plus |

Le **plan Z16** n'a pas de matériel à cette étape : c'est une adresse (`zbase + y × W + x`, §7.2) que seul le moteur
écrira et relira (étape 6). Il ne s'affiche pas.

### 23.2 Ce que les bancs vérifient

| Banc | Vérifie |
|---|---|
| `tb_gimg` (≈ 80 s) | 20 cas comparés **pixel par pixel** au modèle du banc, sur `dbg_rgb` **et** sur les 3 flux TMDS décodés : plein écran ×1 (bases non alignées, ligne à cheval sur deux pages, image à la toute fin de la SDRAM), petites images centrées (2×2 à 158×88), ×2, texte par-dessus (image pleine, petite image, ×2), puis **reset du bus** pendant l'image (mire exacte, valeurs de reset du §6, texte hérité, image ré-affichée sans rechargement) |
| `tb_gdbuf` (≈ 55 s) | double tampon : registres écrits au milieu d'une trame → cette trame entièrement l'ancienne image, la suivante entièrement la nouvelle ; registres écrits à 5 lignes différentes ; 12 permutations tirées au hasard (24 trames) ; `GFX_STAT[3]` |
| `tb_gimg480` (≈ 5 min) | 640×480 ×1, 320×240 ×2 + texte, 500×300 centrée, en vrai 480p |
| `tb_gimg720` (2,5 à 7 min) | 1280×720 ×1 (4 rafales par ligne), puis 640×360 ×2 + texte **pendant que le CPU martèle la fenêtre 0xE000** (≈ 10 000 lectures, 4 000 écritures) : aucune valeur fausse, `GFX_ERR` = 0, latence de toutes les lectures < 768 cycles du bus (mesuré : 283 au pire ; lecture isolée : 19 cycles au repos, + 187 au pire derrière le balayage) |
| `test_gfx_img_emu` | `gfx_img.asm` dans l'émulateur : dessin, relecture, échange une fois par image (compté par `GFX_VFRAME`), ×1 / ×2, texte par-dessus, fichier `.F16`, carte absente |

**Résultats en simulation (20/12/2026)** :
- les 4 bancs de l'étape 4 et tous les bancs des étapes 1 à 3 passent avec le RTL de l'étape 4 (`gfx/run_gfx_tests.sh`) ;
  `tb_glink` vérifie maintenant les bits de `GFX_STAT` de l'étape 4 par défaut ;
- `test_gfx_img_emu` (109 vérifications, ≈ 90 s) : « ECHECS : 0 ». Il a besoin de **numpy**, comme `test_play_emu`
  (sans numpy, les deux s'arrêtent sur `ModuleNotFoundError`) ;
- mutants : (`python3 gfx/mutants.py gfx/gfx_ref.v im1_ref.v -j 4 -k`, 75 min) : **les 78 défauts injectés sont détectés** (M01-M20
  liaison, V01-V21 vidéo, S01-S22 SDRAM et modèle de puce, I01-I15 image), rejoués sur le RTL de l'étape 4. Avec `-k`, un
  mutant détecté n'est plus essayé sur les bancs suivants : `tb_glink_sys_absent` n'en compte alors aucun ; seul, il
  détecte M16 (lecture 0xFFFF quand la carte est absente), comme à l'étape 2. Chaque banc en détecte donc au moins un ;
- suite complète (`run_tests.sh`, 4 551 s) : tout passe. Lancée d'abord sans numpy, elle avait vu échouer
  `test_play_emu` et `test_gfx_img_emu` ; relancés avec numpy, ils passent ;
- contrôle croisé avec l'étape 8 non commitée (`im1emu.py`, `run_tests.sh`, `tb_system_ref.v` fusionnés sans conflit) :
  tout passe aussi, bancs `tb_usb8u_s0-7`, `tb_usb8`, `tb_usb8_fsck` compris (4 854 s ; même remarque pour numpy).

Les bancs de l'étape 4 sont du vérificateur, écrits d'après le rapport sans lire le RTL (`gfx/verif/LISEZMOI.md`).
Hypothèses qu'il a dû prendre parce que le rapport ne les écrivait pas : effet au blanking suivant (H1), centrage arrondi
vers le bas (H2), texte par-dessus sur tout l'écran et à l'échelle de l'écran (H3), `GFX_STAT[3]` après une écriture de
`DISP_BASE_*` (H4), texte hérité après un reset du bus (H5), `dbg_rgb` = {R, V, B} (H6). Le RTL les respecte toutes.

**Mutants de l'étape 4** (défauts injectés dans le RTL, chacun doit faire échouer au moins un banc) :

| Mutant | Défaut | Détecté par |
|---|---|---|
| I01 | RGB565 : 3 bits bas du rouge à 0 | tb_gdbuf, tb_gimg |
| I02 | ×2 : ligne source relue à chaque ligne de sortie | tb_gdbuf, tb_gimg |
| I03 | ×2 : pixels non doublés horizontalement | tb_gdbuf, tb_gimg |
| I04 | base prise tout de suite (pas au blanking) | tb_gdbuf |
| I05 | centrage horizontal décalé de 2 | tb_gdbuf, tb_gimg |
| I06 | centrage vertical /4 au lieu de /2 | tb_gdbuf, tb_gimg |
| I07 | rafale qui traverse la frontière de page | tb_gdbuf, tb_gimg |
| I08 | moitiés du mot de 32 bits échangées | tb_gdbuf, tb_gimg |
| I09 | texte par-dessus : le fond est dessiné | tb_gimg |
| I10 | la fenêtre n'est jamais servie entre deux rafales du balayage | tb_gimg720 |
| I11 | `GFX_STAT[3]` jamais remis à 0 | tb_gdbuf |
| I12 | tampon de ligne : coupure des mots 384-447 décalée | tb_gimg720 |
| I13 | 480p : nombre de lignes du lecteur faux (524) | tb_gimg480 |
| I14 | registres du lecteur non recopiés au blanking | tb_gdbuf |
| I15 | bord droit de l'image un pixel trop loin | tb_gdbuf, tb_gimg |

**Défaut non détectable à cette étape** : inverser la priorité entre le balayage et la fenêtre du CPU ne fait échouer
aucun banc. Le CPU seul ne prend au plus que ≈ 18 % de la SDRAM, donc le balayage n'est jamais en retard. Ce mutant a
été retiré ; il faudra le moteur de l'étape 5 pour le voir (§24).

**Débit et latence** (bancs de mise au point de l'agent RTL, 720p) :
- image 1280×720 ×1 plein écran, le CPU écrivant sans arrêt dans la fenêtre : la SDRAM est occupée ≈ 40 % du temps par
  le balayage. La lecture d'une ligne prend au pire 9,1 µs à 74,25 MHz, soit 13,1 µs d'avance sur l'affichage
  (12,5 µs et 9,7 µs d'avance à 54 MHz). `GFX_STAT[11]` est resté à 0 : **aucune ligne en retard** ;
- latence d'une lecture de la fenêtre pendant le balayage : ≤ 535 cycles de `clk_core` par le calcul ; mesurée sur le
  bus : 326 cycles à 74,25 MHz (borne calculée ≈ 410) et 573 à 54 MHz (borne calculée ≈ 565 : la mesure la dépasse
  de 8 cycles, la borne est donc un ordre de grandeur, pas une garantie). Le vérificateur mesure de son côté 187 cycles du bus d'attente derrière le balayage (≈ 561 cycles de `clk_core`), un peu
  au-dessus du « ≈ 540 » du §22.2 : la fenêtre peut attendre deux rafales de 256 mots, parce que la règle « la fenêtre
  passe avant la rafale suivante » ne joue qu'à la deuxième. Tout est sous les 768 cycles du délai de l'esclave. **À surveiller** : à 54 MHz, avec les rafales
  du moteur de l'étape 5, la borne monte à ≈ 690 cycles. C'est encore sous 768, mais avec peu de marge (§24).

**Synthèse (`gw_sh` 1.9.11.03, GW2AR-LV18QN88C8/I7)** :

| Carte graphique | Logique | Registres | BSRAM | Fmax `clk_core` | Fmax `clk_pix` | Pire marge setup / hold |
|---|---|---|---|---|---|---|
| 720p | 2 625 / 20 736 (13 %) | 2 298 | 8/46 (6 SDPB + 2 pROM) | 94,46 MHz (74,25 visés) | 89,59 MHz (74,25 visés) | +2,31 / +0,317 ns, 0 violation |
| 480p | 2 626 (13 %) | 2 252 | 8/46 | 95,80 MHz | 98,30 MHz (25,2 visés) | +3,03 / +0,318 ns, 0 violation |

Par rapport à l'étape 3 : +700 cases de logique et +3 BSRAM (le tampon de deux lignes). La marge sur `clk_pix` en 720p
baisse de 3,96 à 2,31 ns ; elle reste au-dessus du plafond du plan (+0,5 ns).

Choix et écarts (à lire avant d'écrire un programme) :
- **Photo au blanking** : `GFX_DISP`, `DISP_BASE_H/L`, `DISP_W` et `DISP_H` sont recopiés ensemble au début du blanking
  vertical (§4.2). Une image n'est donc jamais un mélange de deux réglages.
- **`GFX_STAT[3]` = 1 après une écriture de `DISP_BASE_H` ou `DISP_BASE_L`**, jusqu'à la photo. C'est l'hypothèse H4 du
  vérificateur ; le rapport (§8.4) ne parlait que de l'échange.
- **`DISP_BASE_H` et `DISP_BASE_L` ne sont pas écrits d'un seul coup** : si le blanking tombe entre les deux écritures,
  une image s'affiche avec une adresse à moitié changée. Règle : changer l'adresse **après** avoir vu
  `GFX_STAT[3]` = 0, et, pour un double tampon, garder la même moitié basse et ne changer que `DISP_BASE_H`
  (c'est ce que fait `gfx_img.asm` : tampons en 0x000000 et 0x040000).
- **`GFX_STAT[11]` (nouveau)** : une ligne d'image est arrivée en retard (le bit reste à 1 ; une écriture de `GFX_DISP` le
  remet à 0). Il sert à voir sur la carte si le débit manque.
- **Image plus grande que l'écran** : coupée à droite et en bas (le pas d'une ligne reste `DISP_W`). Une image plus
  petite est centrée, noir autour. `DISP_W` est pris pair (bit 0 ignoré) ; `DISP_W` < 2 ou `DISP_H` = 0 → écran noir.
- **Texte par-dessus** (`GFX_DISP[3]`) : seulement au-dessus de l'image F16 ; il couvre tout l'écran (noir autour
  compris) et garde l'échelle de l'écran (il ne suit pas le ×2 de l'image).
- **Fichier `.F16`** : un secteur d'en-tête (`'IM' 'G1'`, puis largeur, hauteur…, comme `.IMV` et `.IMA`), puis les pixels RGB565, ligne par ligne.
  `python3 outils/mkgfximg.py photo.jpg PHOTO.F16 [--taille 640x360] [--cadrage] [--tramage] [--apercu]`.

### 23.3 Câblage

Aucun changement (§20.3). Un écran HDMI sur la carte graphique.

### 23.4 Mise en route, dans l'ordre (fiche d'essai)

1. Bitstream de l'étape 4 (`sh gfx/gw_build.sh gfx/build_gfx.tcl <dossier>`). Carte graphique seule : texte de
   départ ou mire, LED 3 allumée (auto-test de la SDRAM, §22.4).
2. Les trois cartes reliées : `python3 outils/im1send.py exemples/gfx_img.asm --follow`. Pendant ≈ 1,5 s le programme
   dessine et relit les deux images ; « 0 mot faux » doit s'afficher.
3. Regarder l'écran de la carte graphique (≈ 13 s) :
   - dégradés rouge / vert / bleu / gris + damier en plein écran (×2), puis barres de couleur ;
   - va-et-vient rapide des deux images : on voit un mélange **régulier**, sans bande ni déchirure horizontale
     (une déchirure = échange au milieu d'une image) ;
   - les mêmes en 640×360 au centre, noir autour ;
   - les étiquettes de texte **par-dessus** l'image, sans fond.
   Le programme vérifie lui-même qu'il y a un échange par image (`GFX_VFRAME`). « RESULTAT : OK » attendu.
4. Avec une photo : sur le Mac, `python3 outils/mkgfximg.py photo.jpg PHOTO.F16 --apercu`, copier `PHOTO.F16` sur la carte
   SD, puis `run gfx_img.imx PHOTO.F16` (après `python3 outils/mkimx.py exemples/gfx_img.asm exemples/GFX_IMG.IMX`).
5. Image qui tremble, lignes décalées ou noires : lire `GFX_STAT` (0xF0A1) : bit 11 = 1 → le débit manque (le repli à 54 MHz le réduirait encore : afficher plutôt en ×2) ;
   bit 9 = 1 → la SDRAM (§22.4).

## 24. Étape 5 — FIFO de commandes et moteur 2D

### 24.1 Les fichiers

| Fichier | Contenu |
|---|---|
| `gfx/moteur_gfx.v` | `im1gfx_moteur` : FIFO de commandes de 1 024 mots (1 BSRAM), interpréteur, CLEAR, FILL_RECT, LINE, BLIT (tampon d'une ligne, 1 BSRAM), SET_KEY, SWAP, WAIT_VBL, SET_STATE ; rafales de 64 mots de 32 bits au plus (`BURST_MAX`) ; multiplieur séquentiel pour l'adresse d'un début de ligne seulement (aucune multiplication par pixel) |
| `gfx/gfx_ref.v` | moteur branché comme client 2 de l'arbitre SDRAM ; `GFX_FREE`, `GFX_CMD`, `GFX_PIX`, `GFX_CERR`, `GFX_LOST` ; `GFX_STAT[1, 2, 3, 10]` ; paramètre `MOT_BURST` (64) |
| `gfx/sdram_gfx.v`, `gfx/build_gfx*.tcl`, `tb_glink.v` | commentaire ; `moteur_gfx.v` ajouté à la synthèse ; `tb_glink` vérifie les bits de `GFX_STAT` de l'étape 5 |
| `tb_g2d.v`, `gfx/verif/gen_2d.py` | bancs du vérificateur (écrits d'après le rapport sans lire le RTL) et générateur des listes et des résultats attendus |
| `gfx/mutants.py` | mutants D01-D25 ; option `-k` réécrite (les bancs d'un mutant tournent l'un après l'autre et s'arrêtent au premier qui le détecte) |
| `gfx/verif/moteur_misepoint/` | bancs de mise au point de l'agent RTL (gardés pour mémoire, pas lancés par les scripts) |
| `outils/gfx_model.py` | modèle de référence du moteur (`Moteur`), règles R1-R10, générateur `liste_aleatoire` |
| `outils/gfx_card.py`, `outils/test_gfx_2d_emu.py` | émulation de la FIFO et du moteur (temps estimé d'après les débits mesurés sur le RTL) ; test (120 contrôles) |
| `outils/mk_gfx_2d.py`, `outils/gfx_2d.tpl`, `exemples/gfx_2d.asm`, `exemples/GFX_2D.IMX` | démo 2D : le programme est écrit dans le gabarit, les tables de commandes et les pixels attendus sont calculés par le modèle (ne pas modifier `gfx_2d.asm` à la main) |
| `exemples/GFX_IMG.IMX` | l'étape 4 ne l'avait pas fabriqué |

### 24.2 Règles que le rapport n'écrivait pas

Choisies par les agents (en tête de `moteur_gfx.v` et dans la docstring de `gfx_model.py`), les mêmes dans le RTL et le
modèle, confirmées par les bancs du vérificateur :
- au reset du bus, les 3 surfaces valent W = H = 0 : rien n'est dessiné avant le premier `SET_TARGET` ; état 0x0003,
  `KEY` = 0 ; le reset du bus vide la FIFO, arrête le moteur, annule un `SWAP` en attente et remet `GFX_LOST`,
  `GFX_CERR`, `GFX_PIX` à 0, mais garde la SDRAM ;
- bases forcées paires, W et H non signés, adresses modulo 2^22 ; coordonnées sur 16 bits signés, calcul exact (sans
  débordement) ; W impair hors contrat ;
- `GFX_PIX` compte chaque mot de 16 bits écrit (couleur et Z, donc un `CLEAR` couleur + Z de 640×360 compte 460 800) ;
  un pixel transparent n'est ni écrit ni compté ; le reste de la division par 256 est gardé d'une lecture à l'autre ;
- `SWAP` écrit `DISP_BASE_H/L` d'un seul coup (contrairement au CPU, qui écrit les deux registres l'un après l'autre,
  §23.2) ; `GFX_STAT[3]` = 1 jusqu'au blanking, avec p[0] = 0 comme avec p[0] = 1 ;
- `WAIT_VBL` attend le **prochain** début de blanking (lancé pendant un blanking, il attend le suivant) ;
- codes 0x10-0x14 (3D, étapes 6-7) : sautés avec leur longueur complète (13, 13, 6, 5, 2 mots), sans effet ni
  `GFX_CERR` ; autre code inconnu : en-tête seul sauté, `GFX_CERR` + 1 ;
- `BLIT` sur la même surface : lignes de bas en haut si dy > sy, segments de droite à gauche si dx > sx (résultat
  « comme si toute la source était lue avant d'écrire », §10.2) ; segments de 1 020 pixels au plus.

### 24.3 Ce que les bancs vérifient

| Banc | Vérifie |
|---|---|
| `gen_2d.py` | 50 listes (30 cas écrits à la main, 14 aléatoires, 4 de `liste_aleatoire`, 1 en 640×360) ; le résultat attendu est calculé par **deux modèles indépendants** (celui de l'agent logiciel et un second écrit par le vérificateur d'après le rapport) : ils donnent la même mémoire, les mêmes compteurs et les mêmes `SWAP` |
| `tb_g2d` (≈ 45 s) | les 50 listes poussées **par le bus** dans `GFX_CMD` avec le contrôle de flux par `GFX_FREE` du §10.1 ; SDRAM = modèle mot pour mot (hors zone comprise), `GFX_CERR`, `GFX_PIX` |
| `tb_g2dfifo` (≈ 30 s) | `GFX_FREE` au repos (1 024) et exact ; 2 000 NOP ; débordement voulu (`GFX_LOST`, `GFX_STAT[10]` collant puis remis à 0 par la lecture de `GFX_LOST`) ; `GFX_STAT[1]` et `[2]` jamais à 0 ensemble ; reset du bus pendant une commande longue |
| `tb_g2dswap` (≈ 45 s) | `SWAP` p[0] = 1 : rien n'est écrit avant le blanking ; p[0] = 0 : pas d'attente ; `WAIT_VBL` ; 6 dessins en double tampon sur 9 trames sans image déchirée ; reset pendant un `SWAP` ; `GFX_STAT[3]` |
| `tb_g2d720`, `tb_g2d54` (≈ 10 min chacun) | 720p ×1 : le moteur écrit 604 808 mots en rafales pendant que le CPU martèle la fenêtre, à 74,25 et 54 MHz : image exacte, aucune lecture fausse, `GFX_ERR` = 0, `GFX_STAT[11]` = 0 |
| `test_gfx_2d_emu` (≈ 10 s) | modèle sur des cas à la main (découpage, LINE dans les 8 octants, BLIT recouvrants dans les 4 sens, transparence, codes inconnus et 3D sautés) ; `gfx_2d.asm` dans l'émulateur en 720p et 480p (SDRAM = modèle, écrans, un `SWAP` par trame) ; 8 défauts injectés dans la carte émulée, tous vus par le programme ; carte absente ou en panne |

**Résultats en simulation (20-21/12/2026)** :
**Suite complète** (`python3 outils/run_tests_par.py -j 7`, 20 décembre 2026) : **125 tests, tous passent**, en 2 138 s.
La durée est allongée parce que trois sous-agents tournaient en même temps sur la machine (856 s à vide pour 118 tests).
Durées des bancs de l'étape : tb_g2d 83 s, tb_g2dfifo 47 s, tb_g2dswap 97 s, tb_g2d720 847 s, tb_g2d54 1 323 s ;
`mk_gfx_2d --check` « à jour » ; `test_gfx_2d_emu` 120 vérifications, 0 échec. Les tests des étapes 1 à 4, ceux de la
carte E/S (dont les bancs USB et `tb_system_ref`) et ceux de la carte CPU passent sans changement. Pas de contrôle croisé
avec l'étape 8 de Téo : l'étape 5 ne touche ni `im1_ref.v`, ni `im1emu.py`, ni `run_tests.sh`, ni `tb_system_ref.v`
(règle §14).

**Mutants D01-D25** (défauts injectés dans le moteur et la FIFO) : **les 25 sont détectés**. tb_g2d en détecte 10,
tb_g2dfifo 8, tb_g2dswap 7, tb_g2d720 et tb_g2d54 le D24 (« le moteur passe avant le balayage » : 919 040 pixels faux sur
921 600). Liste complète dans `gfx/verif/LISEZMOI.md`. Le mutant « fenêtre et balayage inversés » de l'étape 4 reste
impossible à voir : même avec le moteur, le CPU ne charge pas assez la SDRAM pour retarder une ligne. D24 le remplace
(il inverse le balayage et le moteur, ce qui se voit).

**Débits mesurés sur le RTL** (cycles de `clk_core` par pixel, les mêmes à 74,25 et à 54 MHz) : `CLEAR` et grand
`FILL_RECT` 0,54 (soit ≈ 137 Mpx/s à 74,25 MHz : un `CLEAR` de 640×360 en 1,7 ms) ; `FILL_RECT` 8×8 1,50 ; `LINE` 6,07
(4,39 pour une ligne hors de la cible) ; `BLIT` 1,10.

**Latence de la fenêtre 0xE000**, moteur en rafales sans arrêt, balayage 720p ×1, lecture placée derrière 16 écritures
en attente (le pire cas que le CPU peut créer) : **332 cycles du bus à 74,25 MHz, 483 à 54 MHz**, pour une limite de 768.
Le calcul de l'agent RTL donnait ≈ 600 au pire à 54 MHz ; les bancs ne l'atteignent pas. Avec des rafales de 128 mots
la latence montait (177 au lieu de 145 dans le même banc de mise au point) : 64 est gardé.

**Synthèse (`gw_sh` 1.9.11.03)** :

| Carte graphique | Logique | Registres | BSRAM | Fmax `clk_core` | Fmax `clk_pix` | Pire marge setup / hold |
|---|---|---|---|---|---|---|
| 720p | 5 866 / 20 736 (29 %) | 3 938 | 10/46 (8 SDPB + 2 pROM) | 89,56 MHz | 95,97 MHz | +2,30 / +0,313 ns, 0 violation |
| 480p | 5 825 (29 %) | 3 892 | 10/46 | 93,36 MHz | 79,47 MHz (25,2 visés) | +2,76 / +0,079 ns, 0 violation |

Le moteur coûte ≈ 3 300 cases de logique et 2 BSRAM (FIFO, tampon du BLIT). La marge de hold en 480p (+0,079 ns, chemin
du contrôleur SDRAM vers le tampon de ligne) est positive mais faible : à relire à chaque synthèse.

### 24.4 Mise en route, dans l'ordre (fiche d'essai)

1. Bitstream de l'étape 5 (`sh gfx/gw_build.sh gfx/build_gfx.tcl <dossier>`), les trois cartes reliées comme au §20.3,
   écran HDMI sur la carte graphique.
2. `python3 outils/im1send.py exemples/gfx_2d.asm --follow` (ou `run gfx_2d.imx`, ≈ 8 s en tout).
3. Lire sur l'UART : présence de la carte, auto-test, « pixels faux : 0 sur 93 » (pixels de la scène de test relus par
   la fenêtre), `GFX_CERR` = 2 (deux codes inconnus mis exprès).
4. Regarder l'écran (≈ 7 s) : la scène de test (2 s), puis 300 images en double tampon : étoile de 16 lignes qui rebondit,
   4 bandes de BLIT qui se recouvrent, 7 sprites transparents qui rebondissent. **Aucune déchirure** ni scintillement
   (le programme vérifie aussi `GFX_VFRAME` = +300 : une image par trame).
5. Lire les débits mesurés : `CLEAR` ≥ 30, `BLIT` ≥ 15, `LINE` ≥ 2 Mpx/s attendus (le RTL en simulation : ≈ 137, 67 et
   12), puis « RESULTAT : OK ». Une touche rend la main au moniteur.
6. `RESULTAT : ECHEC` sur les débits seulement : la SDRAM ou la liaison est plus lente que prévu ; relever les trois
   chiffres. Pixels faux : relancer `gfx_sdram.asm` (§22.4).

## 25. Étape 6 — triangles en coordonnées d'écran (`TRI_2D`), Z séparé, ombrage plat et Gouraud, rejets

### 25.1 Les fichiers

| Fichier | Contenu |
|---|---|
| `gfx/tri_gfx.v` | `im1gfx_div` (diviseur séquentiel exact, 1 bit par cycle) et `im1gfx_tri` : rejets (§11.2), setup (§11.3 : D, fonctions d'arête, 8 gradients par 8 diviseurs en parallèle), parcours de la boîte découpée, test Z strict (§11.4), écriture par travées de 254 pixels au plus (tampons pairs/impairs et Z lu : 3 BSRAM) ; 2 multiplieurs 18×18, aucune multiplication par pixel |
| `gfx/moteur_gfx.v`, `gfx/gfx_ref.v` | l'interpréteur passe les 12 mots d'un `TRI_2D` au module (`tw_we`, `tw_i`, `tw_d`), le lance et lui laisse le client n° 2 de l'arbitre SDRAM jusqu'à la fin ; registre `GFX_REJ` (0xF0B0, remis à 0 à la lecture) |
| `gfx/build_gfx*.tcl`, `gfx/run_gfx_tests.sh`, `tb_glink.v` | `tri_gfx.v` ajouté ; option de placement `set_option -place_option 1` (nom de l'option [À VÉRIFIER] dans le guide de `gw_sh` : elle a donné ≈ 2 ns de marge) ; `tb_glink` par défaut à l'étape 6 (aucun bit de `GFX_STAT` ne change) |
| `outils/gfx_model.py` | `Moteur(mem, tri_2d=True)` : `TRI_2D` bit à bit (règles R11-R20 de sa docstring) ; `liste_aleatoire(..., codes_3d=…)` |
| `outils/gfx_card.py`, `outils/test_gfx_tri_emu.py` | `GfxCard(etape=6)` ; coût `COST_TRI_SETUP` = 88 cycles (mesuré sur le RTL : 79 en plat, 88 en Gouraud ; le modèle de coût disait 40), 2,2 cycles par pixel de la boîte ; test émulateur |
| `gfx/verif/gen_2d.py` | le banc 2D ne génère plus `TRI_2D` (dessiné, vérifié par les bancs de l'étape 6) : seuls 0x11-0x14 restent « sautés » |
| `tb_gtri.v`, `gfx/verif/gen_tri.py` | bancs du vérificateur (écrits d'après le rapport et le modèle, sans décider du comportement d'après le RTL) et générateur des listes, de la mémoire attendue, de `GFX_REJ` et de `GFX_PIX` ; un second rastériseur indépendant (`Mini`) doit donner le même résultat que le modèle |
| `gfx/mutants.py`, `gfx/verif/LISEZMOI.md` | mutants T01-T21 ; la recherche du module d'un mutant ignore maintenant les commentaires |
| `gfx/verif/tri_misepoint/` | bancs de mise au point de l'agent RTL (gardés pour mémoire, pas lancés par les scripts) |

### 25.2 Règles que le rapport n'écrivait pas (R11-R20, les mêmes dans le RTL et le modèle)

- R11 : un `TRI_2D` ne peut pas être « hors format S12.4 » (ses x, y sont déjà des entiers 16 bits signés) ; seuls D = 0
  et « D < 0 avec élimination des faces arrière » le rejettent (un seul `GFX_REJ` + 1 par triangle) ;
- R12 : une boîte vide après découpage (triangle hors cible, cible vide) n'est **pas** un rejet : rien n'est lu ni écrit ;
- R13 : `SET_STATE` : [0] test Z, [1] écriture Z, [2] Gouraud, [3] faces arrière ; l'écriture Z ne dépend pas du test ;
  test strict z_pixel > Z_tampon ;
- R14 : ombrage plat = c0 telle quelle ; Gouraud : R8/V8/B8 tirés de RGB565 par recopie des bits de poids fort (§7.2) ;
- R15 : l'échange des sommets 1 et 2 (D < 0 sans élimination) emporte x, y, z **et** couleur ;
- R16 : `GFX_PIX` compte chaque mot écrit (couleur, et Z s'il est écrit) ;
- R17 : plan Z et plan couleur qui se recouvrent : résultat non défini pour le matériel (les générateurs ne le font pas) ;
- R18 : calculs exacts, seuls les wrap48 du §11.3 ; R19 : adresses modulo 2^22 ; R20 : l'ordre des écritures dans un
  triangle est sans importance (aucun pixel visité deux fois).

### 25.3 Ce que les bancs vérifient

| Banc | Vérifie |
|---|---|
| `gen_tri.py` (≈ 3 s) | listes et mémoire attendue ; le modèle et le second rastériseur `Mini` donnent la même mémoire, le même `GFX_REJ` et le même `GFX_PIX` sur tous les cas |
| `tb_gtri_rej` (≈ 25 s) | 24 cas, un par règle de rejet ou de non-rejet (D = 0 sous toutes ses formes, face arrière avec et sans élimination, hors cible, boîte vide, cible vide, coordonnées extrêmes) ; `GFX_REJ` remis à 0 à la lecture ; la commande suivante est exécutée |
| `tb_gtri_z` (≈ 2 min) | 11 cas : test Z strict, écriture Z sans test, le plus proche gagne quel que soit l'ordre, Z ≥ 32 768, Gouraud et saturation |
| `tb_gtri_maille` (≈ 2 min) | 29 maillages (éventails, grilles, rectangles de 305 px de large) : chaque pixel écrit **exactement une fois**, aucun hors de la surface (« voisins sans trou ni doublon », §11.5) |
| `tb_gtri` (≈ 2 min) | 21 listes aléatoires mêlant 2D et `TRI_2D` (dont une cible 320 × 8) : SDRAM = modèle mot pour mot |
| `tb_gtri720`, `tb_gtri54` (≈ 4-10 et 16 min) | 330 triangles avec Z sur une cible 1280×720 balayée, CPU qui martèle la fenêtre 0xE000, à 74,25 et 54 MHz : image exacte, `GFX_ERR` = 0, `GFX_STAT[11]` = 0, `GFX_REJ` = 36, `GFX_PIX` = 3 367 (÷ 256) ; latence de la fenêtre au plus **314 cycles du bus à 74,25 MHz, 405 à 54 MHz** (limite 767) |
| `test_gfx_tri_emu` (≈ 1 min) | modèle et carte émulée : un test par rejet, voisins sans trou ni doublon, cas calculés à la main, comparaison à un rastériseur indépendant en nombres exacts, coût en temps, 20 mutants du modèle tués |

**Défaut trouvé par le vérificateur et corrigé** : une travée de 254 pixels dont le premier pixel a une adresse impaire
bloquait le moteur pour toujours (le nombre de mots `nw` = (1 + 254 + 1) / 2 était calculé sur 8 bits : 256 → 0). Cela
touchait tout triangle de plus de 254 pixels de large, donc le 720p. `nw` est passé à 9 bits dans `gfx/tri_gfx.v`
(l. 334, 557). Les bancs écrits par l'agent RTL ne dessinaient pas de rangée aussi large : c'est l'intérêt du vérificateur
indépendant.

**Résultats en simulation (21 décembre 2026)** : **suite complète** (`python3 outils/run_tests_par.py -j 7`) : **132 tests,
tous passent**, en 2 938 s (machine partagée avec trois sous-agents). Durées des bancs de l'étape : tb_gtri_rej 37 s,
tb_gtri_z 210 s, tb_gtri_maille 183 s, tb_gtri 141 s, tb_gtri720 992 s, tb_gtri54 1 357 s, test_gfx_tri_emu 22 s. Les
bancs de l'étape 5, de la carte E/S et de la carte CPU passent sans changement. Pas de contrôle croisé : l'étape 6 ne
touche ni `im1_ref.v`, ni `im1emu.py`, ni `run_tests.sh`, ni `tb_system_ref.v` (§14).

**Mutants T01-T21** (`python3 gfx/mutants.py gfx/gfx_ref.v im1_ref.v T01 … T21 D09 D10 -j 7 -k`, sur le RTL corrigé) :
**les 21 sont détectés** ; premiers bancs qui les détectent : tb_gtri_rej 13, tb_gtri_z 3, tb_gtri_maille 2, tb_gtri 2,
tb_gtri720 1 (T21, « le triangle passe avant la fenêtre du CPU » : 28 lectures fausses de la fenêtre). D09 et D10 (longueurs
des codes 3D) sont toujours détectés : D09 par tb_g2d, D10 (« `TRI_2D` lu avec 11 mots au lieu de 12 ») maintenant par
tb_gtri_rej, puisque le banc 2D n'envoie plus de `TRI_2D`. Table complète dans `gfx/verif/LISEZMOI.md`.

**Débits mesurés sur le RTL** (cycles de `clk_core`, triangle rectangle, boîte ≈ 2 × pixels dessinés) : setup 79 cycles en
plat, 88 en Gouraud ; 10 pixels : 144 sans Z, 240 avec Z, 249 avec Z + Gouraud ; 98 pixels : 392 / 777 / 786 ; 1 018
pixels : 2 149 / 4 138 / 4 148, soit à 74,25 MHz **35 Mpx/s sans Z et 18 Mpx/s avec Z** pour de grands triangles. Le
budget du §6 (Z séparé : 24-27 Mpx/s de bande passante restante) n'est donc pas la limite : c'est le parcours (≈ 2
cycles par pixel avec Z, 3 rafales par travée).

**Synthèse (`gw_sh` 1.9.11.03, arbre intégré, 20 décembre 2026)** :

| Carte graphique | Logique | Registres | BSRAM | DSP | Fmax `clk_core` | Fmax `clk_pix` | Pire marge setup / hold |
|---|---|---|---|---|---|---|---|
| 720p | 10 443 / 20 736 (51 %) | 6 149 | 13/46 | 9/24 | 88,05 MHz | 91,05 MHz | +2,111 / +0,208 ns, 0 violation |
| 480p | 10 425 (51 %) | 6 103 | 13/46 | 9/24 | 85,19 MHz | 87,80 MHz (25,2 visés) | +1,729 / +0,211 ns, 0 violation |

Le triangle coûte ≈ 4 600 cases de logique, 3 BSRAM et les DSP (2 multiplieurs 18×18 et les additionneurs 54 bits des
gradients). Le pire chemin de setup reste dans le contrôleur SDRAM (`u_sdram`), pas dans le triangle. La marge de hold
en 480p, faible à l'étape 5 (+0,079 ns), remonte à +0,211 ns grâce à l'option de placement. Le plafond de l'étape 9
(65 % de logique = 13 478 cases, §15) laisse ≈ 3 000 cases pour la géométrie (étape 7) et les modes hérités (étape 8).

### 25.4 Mise en route (fiche d'essai)

L'étape 6 n'a pas de programme d'essai à elle : sur la carte, les triangles sont essayés par `gfx_cube.asm` de l'étape 7
(§26), dont chaque face passe par le même chemin `TRI_2D`. Avant l'étape 7, la seule vérification possible sur la carte
est celle de l'étape 5 (`gfx_2d.asm`, §24.4), qui doit toujours donner « RESULTAT : OK » avec le bitstream de l'étape 6
(le moteur 2D n'a pas changé ; seul le code 0x10 est maintenant dessiné au lieu d'être sauté).

## 26. Étape 7 — la géométrie : `SET_MATRIX`, `SET_VIEW`, `VERTEX`, `TRI`

### 26.1 Les fichiers

| Fichier | Contenu |
|---|---|
| `gfx/geo_gfx.v` | `im1gfx_geo` : transformation par la matrice (1 multiplieur 18×18 en pipeline), projection (1 diviseur séquentiel, 1 bit par cycle), plan proche, test « hors format », cache de 256 sommets dans **un** bloc BSRAM (4 mots par sommet, drapeaux « devant / derrière ou invalide / hors format »), émission d'un `TRI_2D` complet de 13 mots par `TRI` accepté ; au reset du bus, balayage de 256 cycles qui invalide tout le cache |
| `gfx/moteur_gfx.v`, `gfx/gfx_ref.v` | états `S_G1` (les mots des codes 0x11-0x14, en-tête compris, vers le module, au rythme de `in_ready`) et `S_G2` (le flux `TRI_2D` du module passe par le même chemin qu'un 0x10 lu dans la FIFO) ; plus aucun code 3D n'est sauté ; `GFX_STAT[1]` = moteur occupé ou géométrie occupée ; `GFX_REJ` additionne les rejets du triangle et ceux du cache (aucun compte perdu si les deux tombent au même cycle) |
| `gfx/build_gfx*.tcl`, `gfx/run_gfx_tests.sh`, `tb_glink.v` | `geo_gfx.v` ajouté ; `tb_glink` par défaut à l'étape 7 (`GFX_STAT` = 0x0025 au reset : le balayage du cache n'est pas compté dans le bit 1) |
| `tb_ggeo.v`, `gfx/verif/gen_geo.py` | bancs du vérificateur indépendant (4 bancs, 68 cas) et générateur : la mémoire attendue est calculée deux fois, par le modèle (`Moteur(geo=True)`) et par un second calcul en fractions exactes écrit d'après le rapport, qui traduit chaque `TRI` en `TRI_2D` |
| `gfx/verif/gen_2d.py` | le banc 2D n'envoie plus aucun code 3D (cas H15 : seulement des codes inconnus) |
| `gfx/mutants.py` | mutants G01-G40 (33 gardés) ; D09 (« 0x14 compté comme inconnu ») passe aux bancs de la géométrie |
| `outils/gfx_model.py` | `Moteur(mem, tri_2d=True, geo=True)` : règles R21-R31 de sa docstring |
| `outils/gfx_card.py`, `outils/test_gfx_geo_emu.py` | `GfxCard(etape=7)`, coûts mesurés sur le RTL (3 cycles par mot 3D, `VERTEX` 94, derrière le plan proche 14, `TRI` rejeté par le cache 4, accepté 17) ; test émulateur |
| `outils/mk_gfx_cube.py`, `outils/gfx_cube.tpl`, `exemples/gfx_cube.asm`, `exemples/GFX_CUBE.IMX`, `outils/test_gfx_cube_emu.py` | démo : deux cubes en Gouraud, double tampon, mesures de débit ; les matrices et les valeurs attendues viennent du modèle (ne pas modifier `gfx_cube.asm` à la main) |
| `gfx/verif/geo_misepoint/` | bancs de mise au point des agents RTL (module seul, moteur, bus ; gardés pour mémoire) |

### 26.2 Règles que le rapport n'écrivait pas (R21-R31, les mêmes dans le RTL et le modèle)

- R21 : un `VERTEX` utilise la matrice, la vue et `NEAR` en vigueur quand il s'exécute ;
- R22 : **le reset du bus invalide les 256 entrées du cache** ; un `TRI` qui utilise une entrée jamais écrite est rejeté
  comme si le sommet était derrière le plan proche (le rapport ne le disait pas : écrit ici) ;
- R24 : calculs exacts (somme de trois produits + 8 192 sur 34 bits signés, puis saturation à 16 bits) ;
- R25 : `VERTEX` derrière le plan proche (ze ≤ `NEAR`, comparaison signée) : aucune division ;
- R26 : un `TRI` est rejeté **une seule fois** (`GFX_REJ` + 1), quelle que soit la raison ;
- R27 : un `TRI` accepté est dessiné exactement comme le `TRI_2D` de ses trois sommets (puis D = 0 et face arrière) ;
- R28 : zs = min(65 535, ⌊K·65 536 / ze⌋) ; K ≥ ze donne 65 535 sans division.
- Correction du §11.1 : « hors format » = x ou y < −2 048 ou ≥ +2 048 pixels (−2 048 exactement est valide).

**Comportement à connaître** (vu par le vérificateur, expliqué par l'agent RTL) : après la fin du reset du bus, la carte
met 16 cycles de `bus_clk` (≈ 20 cycles du CPU) à se dire prête (`RDY_N`) ; pendant ce temps le pont la traite comme
absente et une écriture est jetée (§5.5). C'est le même comportement qu'aux étapes 1-6 et que la carte E/S ; le CPU, remis
à zéro par le même reset, met bien plus longtemps à arriver à sa première écriture graphique, et les programmes testent
`LINK_STAT[2]` avant d'écrire. Par ailleurs, juste après le dernier mot d'un `VERTEX`, `GFX_STAT[2]` (FIFO vide) peut
valoir 1 alors que `GFX_STAT[1]` (occupé) vaut encore 1 : un programme qui attend la fin du dessin doit tester le bit 1.

### 26.3 Ce que les bancs vérifient

| Banc | Vérifie |
|---|---|
| `gen_geo.py` (≈ 5 s) | 68 cas ; les deux calculs indépendants donnent la même mémoire, le même `GFX_REJ` et le même `GFX_PIX` ; assertions écrites à la main (ce cas doit être rejeté, celui-ci dessiné) |
| `tb_ggeo` | 18 cas écrits à la main : matrice, translation, vue, ze ≤ `NEAR`, saturation, arrondi (n + ½), divisions extrêmes, K grand, hors format, D = 0, face arrière, sommet invalide, ordre des indices |
| `tb_ggeo_ale` | 3 cubes et 10 listes aléatoires mêlant 2D, `TRI_2D` et géométrie |
| `tb_ggeo_rst` | reset du bus au milieu de listes ; FIFO pleine pendant un `VERTEX` ; `GFX_STAT[1]` ; mots envoyés 25, 40 et 60 cycles après le reset, et `TRI` sur des entrées invalides pendant le balayage du cache |
| `tb_ggeo54` | un choix des cas précédents avec `clk_core` = 54 MHz |
| `test_gfx_geo_emu`, `test_gfx_cube_emu` | modèle et carte émulée (règles R21-R31, coûts) ; `gfx_cube.asm` dans l'émulateur : SDRAM = modèle, `GFX_REJ`, une image par trame |

Chaque banc compare la SDRAM mot pour mot et lit `GFX_REJ`, `GFX_CERR`, `GFX_PIX`, `GFX_STAT[1]`, `GFX_LOST`, `GFX_ERR`,
`GFX_FREE`. Aucun écart entre le RTL, le modèle et le second calcul n'a été trouvé.

**Résultats en simulation (21 décembre 2026)** : **suite complète** (`python3 outils/run_tests_par.py -j 7`) : **139 tests,
tous passent**, en 1 507 s. Durées des bancs de l'étape : tb_ggeo 32 s, tb_ggeo_ale 29 s, tb_ggeo_rst 74 s, tb_ggeo54 33 s,
test_gfx_geo_emu et test_gfx_cube_emu ≈ 30 s, `mk_gfx_cube --check` « à jour ». Les bancs des étapes 1-6, de la carte E/S
et de la carte CPU passent sans changement. Pas de contrôle croisé : l'étape 7 ne touche ni `im1_ref.v`, ni `im1emu.py`,
ni `run_tests.sh`, ni `tb_system_ref.v` (§14).

**Mutants G** (`python3 gfx/mutants.py gfx/gfx_ref.v im1_ref.v G01 … G40 -j 8 -k`, sur l'arbre intégré) : **33 mutants,
tous détectés, chaque banc en détecte au moins un** (premier banc qui les détecte : tb_ggeo54 27, tb_ggeo 3, tb_ggeo_ale 2,
tb_ggeo_rst 1 — l'ordre de passage des bancs décide de ce partage). Ils touchent le calcul (arrondi, signe, saturation,
plan proche, hors format, division de zs), le cache (balayage du reset, drapeaux, indices), et le branchement (aiguillage
0x11-0x14, attente de `in_ready`, comptage de `GFX_REJ`, `GFX_STAT[1]`, reset). Trois mutants imaginés étaient
**équivalents** (sans effet visible) et ont été retirés : « `| geo_busy` retiré de `GFX_STAT[1]` » (le moteur n'est
jamais au repos tant que la géométrie travaille), « sortie de `S_G2` sans attendre la fin du flux » sous une autre forme,
et « K > ze au lieu de K ≥ ze » (la division donne 65 535 dans les deux cas). D09 (« 0x14 compté comme inconnu ») est
maintenant détecté par tb_ggeo54.

**Débit mesuré sur le RTL** (cycles de `clk_core`, banc du moteur, FIFO remplie au plus vite, cible 640×360) :
`SET_MATRIX` 41,5 ; `SET_VIEW` 20 ; `VERTEX` 111 (95 si K ≥ ze, 31 derrière le plan proche) ; `TRI` rejeté par le cache 12,
rejeté par D = 0 34. Une image de la démo (`CLEAR` couleur + Z, deux cubes, 24 `TRI`) : ≈ 486 700 cycles = **6,6 ms à
74,25 MHz, soit ≈ 150 images/s au plus** ; la géométrie des deux cubes n'occupe que ≈ 2 300 cycles : c'est le remplissage
(et le `CLEAR`) qui limite, pas la géométrie. Un petit cube (9 pixels) : ≈ 2 500 cycles, soit ≈ 30 000 cubes/s pour le
moteur ; en pratique le CPU (77 mots par cube par la liaison) limite avant.

**Synthèse (`gw_sh` 1.9.11.03, mesurée par l'agent RTL sur le même RTL que celui intégré)** :

| Carte graphique | Logique | Registres | BSRAM | MULT18X18 / ALU54D | Fmax `clk_core` | Fmax `clk_pix` | Pire marge setup / hold |
|---|---|---|---|---|---|---|---|
| 720p | 11 401 / 20 736 (55 %) | 6 699 | 14/46 | 3 / 8 | 87,64 MHz | 100,07 MHz | +2,058 / +0,199 ns, TNS 0 |
| 480p | 11 246 (55 %) | 6 653 | 14/46 | 3 / 8 | 83,38 MHz | 92,91 MHz (25,2 visés) | +1,475 / +0,314 ns |

La géométrie coûte ≈ 960 cases de logique, 1 BSRAM et 1 multiplieur. Le pire chemin de `clk_core` est dans `tri_gfx.v` ;
celui de la géométrie a +3,05 ns. Il reste ≈ 2 080 cases sous le plafond de 65 % de l'étape 9 pour l'étape 8.

### 26.4 Mise en route, dans l'ordre (fiche d'essai)

1. Bitstream de l'étape 7 (`sh gfx/gw_build.sh gfx/build_gfx.tcl <dossier>`), les trois cartes reliées comme au §20.3,
   écran HDMI sur la carte graphique.
2. `python3 outils/im1send.py exemples/gfx_cube.asm --follow` (ou `run gfx_cube.imx`).
3. ≈ 0,4 s : contrôle de l'image fixe. Lire sur l'UART : `GFX_PIX`, `GFX_CERR` = 0, `GFX_LOST` = 0, `GFX_REJ` = valeur
   attendue (faces arrière + 5 rejets mis exprès), pixels relus par la fenêtre 0xE000 tous justes. Un écart arrête le
   programme avec « RESULTAT : ECHEC (...) » : relancer d'abord `gfx_2d.asm` (§24.4) puis `gfx_sdram.asm` (§22.4).
4. 2 s : la scène de test (gros cube vu par trois faces, dégradés rouge-vert-bleu, petit cube qui sort de derrière).
5. 5 s : démo animée, fond bleu sombre, gros cube qui tourne sur ses trois axes, petit cube qui tourne autour et passe
   devant et derrière. **Aucune déchirure, aucun trou entre deux faces voisines** (règle haut-gauche), une image par trame
   (le programme vérifie `GFX_VFRAME`).
6. ≈ 1 s : mesures (lignes 24 à 27 de l'écran) : images/s maximum (≈ 150 attendues d'après la simulation), temps d'un
   petit cube, triangles/s. Puis « RESULTAT : OK ». Une touche rend la main au moniteur (la carte redevient un écran de texte).

## 27. Étape 8 — modes hérités sur la carte graphique, miroir complet, `GFX_STAT[7]`

### 27.1 Les fichiers

| Fichier | Contenu |
|---|---|
| `im1_ref.v` | **une ligne** : dans `im1r_top`, `GFX_MIRROR` passe de 3'b001 à 3'b111. Le miroir lui-même (attributs, `BANK0`/`BANK1`, écritures de fenêtre des banques `FB_BANK0` … +3, écritures postées, lectures locales) était déjà dans `im1r_core` depuis l'étape 1 |
| `gfx/gfx_ref.v` | `FB_BANK0` = 504 ; copies de `BANK0`/`BANK1` (0 et 1 au reset du bus) ; fenêtres miroir 0xA000-0xDFFF (A[14] choisit `BANK1`) écrites dans la SDRAM de la carte par le client 1, avec le même automate que la fenêtre 0xE000 ; `GFX_STAT[7]` ; le client 0 de l'arbitre est partagé par le récupérateur F16 et le récupérateur 4 bits (jamais actifs ensemble) |
| `gfx/video_gfx.v` | `im1gfx_attr` (attributs 384 × 16, 1 BSRAM), `im1gfx_lb4` (tampon de ligne 4 bits, 1 BSRAM), `im1gfx_fetch4` (une rafale de 32 mots de 32 bits par ligne source, 2 lignes d'avance) ; modes hérités dans `im1gfx_video` : 1 bit 256 × 192, couleur par case, image 4 bits 256 × 144, palettes CGA et programmable |
| `tb_glink.v` | par défaut à l'étape 8 : `GFX_STAT` = 0x00A5 juste après le reset (bit 7 à 1) |
| `outils/gfx_card.py`, `outils/gfx_model.py` | `GfxCard(etape=8)` : miroir complet, écran en mode hérité (`legacy_graphics`), `GFX_STAT[7]`, décalage réglable des deux balayages (`vf_phase`) ; `cpu_screen` calcule l'écran de la carte CPU en mode graphique par un autre chemin, pour que « 480p = carte CPU » ne soit pas une tautologie |
| `outils/test_gfx_herite_emu.py` | test de l'émulateur (144 contrôles) |
| `exemples/play.asm`, `exemples/gif.asm`, `exemples/PLAY.IMX`, `exemples/GIF.IMX` | attente de `GFX_STAT[7]` après celle de `FB_SHOW` (voir 27.3) ; `.IMX` refaits par `outils/mkimx.py` ; `monitor_ext.hex` inchangé (vérifié en le refaisant) |
| `tb_gher.v`, `gfx/verif/gen_her.py`, `gfx/verif/her_vm.asm` | bancs du vérificateur indépendant : 6 bancs système (CPU réel + sa puce SDRAM + carte graphique + sa puce) ; le CPU exécute une petite machine (`her_vm.asm`, assemblée par `gen_her.py`) qui joue des scripts (écritures, copies, attente de trame, lectures) ; les images attendues viennent de l'émulateur (`gfx_model.screen`) |
| `gfx/mutants.py` | mutants H01-H31 (carte et CPU) |

### 27.2 Ce qui est miroité, et les règles que le rapport n'écrivait pas

Côté CPU : VRAM et registres vidéo (depuis l'étape 2), attributs 0x8C00-0x8D7F, `BANK0`/`BANK1` (0xF060-0xF061) et toute
écriture d'une fenêtre 0xA000-0xDFFF **dont la banque est une des 4 banques de l'image 4 bits** (504-507) ; les autres
écritures de fenêtre ne passent pas par la liaison (elles ne coûtent rien) ; les lectures restent locales. Côté carte :
attributs dans 1 BSRAM ; les deux images 4 bits dans la SDRAM de la carte (A16 0x3F0000-0x3F7FFF, 9 216 mots chacune) ;
la carte refait le test de banque avec ses propres copies de `BANK0`/`BANK1` et ignore une écriture hors des 4 banques.

Placement à l'écran : **480p** : 1 bit et couleur par case ×2 sur 512 × 384 en (64, 48) ; image 4 bits ×2 sur 512 × 288
en (64, 96) : **exactement comme la carte CPU**. **720p** : 1 bit ×3 sur 768 × 576 en (256, 72) ; image 4 bits ×5, plein
écran. Bordure = fond de `VID_COLORS` ; l'image 4 bits passe avant la couleur par case.

Règles choisies (les mêmes dans le RTL et l'émulateur) :
- `FB_SHOW` est photographié à **chaque** début de blanking vertical de la carte, même hors mode image 4 bits ;
  `GFX_STAT[7]` = (photo = dernier `FB_SHOW` reçu) : 1 au reset, 0 après un changement, 1 au blanking suivant de la carte
  (au plus une trame) ; l'attendre ne bloque donc jamais ;
- les registres (palette comprise) sont pris au blanking : une palette écrite en cours de trame s'applique à la trame
  suivante sur la carte graphique, tout de suite sur la carte CPU. Les deux balayages n'étant pas calés (§5.4), seule une
  écriture en cours de trame peut faire différer les deux écrans, pendant une trame ;
- en couche 0 avec `VID_MODE[0]` = 1, l'image graphique est maintenant affichée (noire aux étapes 2-7).

### 27.3 PLAY et GIF avec la carte graphique

Juste après leur attente locale de `FB_SHOW`, les deux programmes lisent `LINK_STAT` (local, sans attente) : carte
absente → ils continuent comme avant. Carte présente → ils lisent `VID_FRAME`, fixent une échéance à +3 trames, puis
sondent `GFX_STAT[7]` et continuent dès qu'il vaut 1, ou à l'échéance (2 à 3 trames selon l'instant de la lecture) si la
carte ne répond plus (chaque lecture coûte alors 1 023 cycles, mais `VID_FRAME` est local : le programme ne se bloque pas).
Sans carte : **20 cycles de plus par image** (0,002 % d'une image à 30 images/s), même résultat (45 images, 0 en retard).
Avec la carte (émulateur, temps de bascule mesuré) : 480p +12,3 ms d'attente au pire, 720p 0 à +11,8 ms selon le décalage
des balayages ; **aucune image en retard** dans tous les cas, y compris le film de bruit (pire cas du temps de dessin) :
quand le dessin est long, l'écriture de `FB_SHOW` tombe en milieu de trame et le blanking de la carte passe pendant
l'attente locale. Sans cette attente, l'émulateur voit l'image se déchirer (91 images incomplètes pour PLAY, 28 pour GIF).

### 27.4 Ce que les bancs vérifient

| Banc | Vérifie |
|---|---|
| `tb_gherabs` (≈ 5 s) | carte graphique absente : le CPU va au bout de son programme (aucune requête vers la carte), 42 lectures locales justes |
| `tb_gherstat` (≈ 40 s) | `GFX_STAT[7]` : 1 au reset, 6 suites d'écritures de `FB_SHOW` (en texte, même valeur, en mode 5, doubles écritures), 1 après un reset du système ; miroir : `GFX_CNT` = attendu, 18 écritures de fenêtre retrouvées à la bonne adresse de la SDRAM de la carte (banques 504-507, deux fenêtres, `BANK0`/`BANK1` sur 9 bits) et **aucun autre mot changé sur les 2 M** ; rien pour les banques 100, 503, 508, 0xFFF8 |
| `tb_gher480a` (≈ 10 min) | 480p, texte + curseur, 1 bit, couleur par case avec mise à jour par le miroir, texte + palette programmable : **carte graphique = carte CPU = modèle**, 307 200 pixels chacun |
| `tb_gher480b` (≈ 10 min) | 480p, image 4 bits n° 0 et n° 1, 4 bits + couleur par case (priorité), 4 bits + palette programmable : carte graphique = carte CPU = modèle, sur le flux de pixels **et sur le TMDS décodé** |
| `tb_gher720a`, `tb_gher720b` (≈ 7 min chacun) | 720p : 1 bit, couleur par case et palette ×3 au centre ; image 4 bits ×5 plein écran, priorité, palette : carte = modèle |
| `test_gfx_herite_emu` (≈ 3 min) | émulateur : miroir, 480p = carte CPU sur 8 scénarios, 720p = modèle numpy, `GFX_STAT[7]`, PLAY et GIF avec et sans carte, carte qui meurt, anciens programmes (moniteur, arcenciel, couleurs, cube, cube_mv, vi) |

Les images de la carte CPU sont la référence : dans les bancs `480a/480b`, le flux de pixels de la vidéo de la carte CPU
(`im1r_top`) est capturé en même temps que celui de la carte graphique. Les comparaisons se font sur des images stables
(après un blanking), à cause de la palette prise au blanking (§27.2).

**Résultats en simulation (21 décembre 2026)** : **suite complète** (`python3 outils/run_tests_par.py -j 8`) : **146 tests,
tous passent**, en 1 813 s. Durées des bancs de l'étape : tb_gherabs 4 s, tb_gherstat 36 s, tb_gher720a 407 s,
tb_gher720b 424 s, tb_gher480a 624 s, tb_gher480b 623 s, test_gfx_herite_emu 118 s. **Contrôle croisé avec l'étape 8 de
la carte E/S** (non commitée ; obligatoire ici, car `im1_ref.v` change) : copie de `IM-1/` + fichiers de la carte graphique,
`im1emu.py`, `run_tests.sh` et `tb_system_ref.v` fusionnés par `git merge-file` sans conflit : **148 tests, tous passent**
(2 560 s), dont `tb_usb8`, `tb_usb8u_*`, `tb_usb8_fsck` et `tb_system_ref` avec le miroir complet (`GFX_MIRROR` = 3'b111).

**Mutants H01-H31** (`python3 gfx/mutants.py gfx/gfx_ref.v im1_ref.v H01 … H31 -j 6 -k`, sur le RTL fusionné des étapes
5-8) : **les 31 sont détectés, chaque banc en détecte au moins un** (premiers bancs : tb_gherstat 16, tb_gher720a 7,
tb_gher480a 6, tb_gher480b 6, tb_gher720b 5, tb_gherabs 1). 13 sont dans les modes hérités de la carte (octets d'attribut,
priorité, palette, encre et fond, bordure, ordre des quartets, placement à un pixel près en 480p et en 720p, facteur ×5),
3 dans `GFX_STAT[7]`, 6 dans le miroir côté carte, **9 dans le miroir côté CPU (`im1_ref.v`)** : attributs non envoyés,
`BANK1` non envoyé, une banque de trop ou de moins, test de banque faux, filtre d'adresse trop large, lecture d'un attribut
envoyée à la carte. Variantes équivalentes écartées : le test de banque refait par la carte (`< 5` au lieu de `< 4`) ne se
voit pas dans le système, puisque le CPU n'envoie déjà que les banques 504-507 ; il protège seulement contre un CPU
différent.

**Synthèse (`gw_sh` 1.9.11.03, arbre fusionné étapes 5-8, 21 décembre 2026)** :

| Carte graphique | Logique | Registres | BSRAM | MULT18X18 / ALU54D | Fmax `clk_core` | Fmax `clk_pix` | Pire marge setup / hold |
|---|---|---|---|---|---|---|---|
| 720p | 11 611 / 20 736 (56 %) | 6 867 | 16/46 | 3 / 8 | 79,69 MHz | 87,67 MHz | +0,919 / +0,211 ns, 0 violation |
| 480p | 11 447 (56 %) | 6 821 | 16/46 | 3 / 8 | 79,44 MHz | 89,49 MHz (25,2 visés) | +0,880 / +0,208 ns, 0 violation |

Les modes hérités coûtent ≈ 210 cases de logique et 2 BSRAM (attributs, tampon de ligne 4 bits). **La marge de setup de
`clk_core` tombe de +2,06 ns (étape 7) à +0,92 ns** alors que la logique ajoutée est petite : le pire chemin est maintenant
dans le moteur (`u_moteur/wmask`, 720p) et dans le récupérateur d'image (`u_fetch/busy`, 480p), deux blocs que l'étape 8
a rendus plus chargés (partage du client 0, ports `hold`/`bsy`). Elle reste au-dessus du seuil de +0,5 ns fixé pour l'étape 9
(§15), mais il ne reste que **≈ 0,4 ns** de marge avant ce seuil : c'est la marge de setup, plus que la logique (56 % pour
un plafond de 65 %), qui limitera les ajouts de l'étape 9. Repli connu si un ajout la fait passer sous zéro : `clk_core`
à 54 MHz (§2, bancs `*54` déjà verts).

### 27.5 Mise en route, dans l'ordre (fiche d'essai)

1. Bitstreams de l'étape 8 : carte graphique (`sh gfx/gw_build.sh gfx/build_gfx.tcl <dossier>`) **et carte CPU** (le
   miroir complet est un changement de `im1_ref.v`) ; les trois cartes reliées comme au §20.3.
2. Le moniteur s'affiche sur les deux écrans (carte CPU et carte graphique) : identique en 480p.
3. Lancer, sans les modifier, `arcenciel`, `couleurs`, `cube`, `cube_mv`, `vi` : même image sur les deux écrans en 480p ;
   en 720p l'image de la carte graphique est ×3 (1 bit, couleur par case) au centre de l'écran.
4. `run play.imx` puis `run gif.imx` sur un film et un GIF de la carte SD : sur l'écran de la carte graphique, **aucune
   image déchirée** (l'image 4 bits passe en plein écran ×5 en 720p) ; même nombre d'images et même durée qu'avant.
5. Débrancher la nappe de la carte graphique pendant PLAY : le film continue sur l'écran de la carte CPU (chaque
   attente de `GFX_STAT[7]` s'arrête au bout de 2 à 3 trames).
6. GAO, si une image diffère : `GFX_STAT[11]` (ligne en retard) doit rester à 0 ; sinon relever le mode et la ligne.

## 28. Étape 10 — synthèse finale, budget réel, démos, fiche d'essai, copie dans FPGA/im1/src

### 28.1 Synthèse finale (gw_sh 1.9.11.03, HEAD de la branche `carte-graphique`)

| Carte | Logique | Registres | BSRAM | DSP | Fmax (cible) | Marge setup / hold |
|---|---|---|---|---|---|---|
| graphique 720p (`gfx/build_gfx.tcl`) | **13 035 / 20 736 (62,9 %)** | 7 644 | **22/46** | 15/24 | `clk_core` 90,47 MHz (74,25) ; `clk_pix` 99,90 MHz (74,25) ; `bus_clk` 107,7 MHz (25,2) | **+2,414 / +0,208 ns** |
| graphique 480p (`gfx/build_gfx480.tcl`) | 13 118 (63,3 %) | 7 598 | 22/46 | 15/24 | `clk_core` 88,07 MHz ; `clk_pix` 96,41 MHz (25,2) ; `bus_clk` 135,5 MHz | +2,113 / +0,217 ns |
| CPU, `CPU_VIDEO = 1` (`outils/gw_build_cpu.sh 1`, avec `im1_ref.sdc`) | 2 897 (14 %) | 1 410 | 44/46 | — | `clk_pix` 44,46 MHz (25,2) | +17,19 ns |
| CPU, `CPU_VIDEO = 0` (`outils/gw_build_cpu.sh 0`) | 2 459 (12 %) | 1 284 | **40/46** | — | `clk_pix` 50,07 MHz | +17,35 ns |

**Violation restante sur la carte CPU (`CPU_VIDEO = 1`).** Gowin compte 4 points en violation de *recovery* (délai entre la fin
du reset et le front d'horloge suivant) : `rp_vid_1` → `RESET` des 4 `OSER10` HDMI, **−0,122 ns** dans le pire cas (0,95 V,
85 °C). Les données ne sont pas concernées (setup +17,19 ns, hold positif). Le montage est le même dans 51f71cc : Gowin ne le
signalait pas parce que le projet n'avait pas de `.sdc`. Effet possible : à la fin du reset seulement, un sérialiseur pourrait
démarrer un demi-cycle de 126 MHz après les autres. L'écran de la carte CPU s'affiche normalement aux essais (§28.6). Montage laissé tel quel ;
s'il y a un jour une image fausse à l'allumage qui disparaît au reset, regarder ici d'abord. Les versions 720p, 480p et
`CPU_VIDEO = 0` n'ont aucune violation.

Plafonds (§13.2, §4 de l'étape 9) : logique ≤ 65 % (13 478), BSRAM ≤ 36/46, marge ≥ +0,5 ns : **tenus sur les deux
bitstreams de la carte graphique** ; il reste au moins 360 cases sous le plafond (9c, 900 cases, ne rentre pas). Estimation de départ
(§13.2, sans ajouts) : 4 400-7 900 LUT, 18-22 BSRAM : la logique réelle est plus haute (le moteur de triangles en pipeline
avec 12 diviseurs, la géométrie et les textures pèsent ≈ 7 500 cases), la BSRAM est dans la fourchette. Gowin n'analyse
pas `clk_ser` (371,25 MHz en 720p, 126 MHz en 480p) : seul l'essai sur écran le prouve (§18, point 1). Les marges
varient d'un placement à l'autre : **resynthétiser après toute modification de `gfx/`**. Exemple : avant le filtre de reset du
§4.3 (commit 8662fe3), la version 720p donnait 13 118 cases, 79,17 MHz et +0,837 ns ; l'ajout de ce petit filtre a
changé le placement et la marge est passée à +2,414 ns. Ce gain vient du placement, pas du filtre : ne pas compter dessus.

### 28.2 Série complète des mutants (une fois, toutes les séries)

`python3 gfx/mutants.py gfx/gfx_ref.v im1_ref.v -j 8 -k`, sur le commit 8662fe3 (avant les corrections du §28.6) : **258 mutants,
258 tués**, en 7 049 s. Avec `-k`, un mutant tué n'est plus essayé sur les bancs suivants : la dernière ligne du script signale donc
quatre bancs sans mutant à leur nom (`tb_glink_sys_absent`, `tb_gsdram54`, `tb_g2d720`, `tb_g2d54`), parce que d'autres bancs, passés avant
eux, les avaient déjà tués. Ce n'est pas un mutant survivant ; cette série ne prouve pas non plus que ces quatre bancs en détectent
un seuls. Les mutants ajoutés avec les corrections (M21 à M24) ont été lancés à part : tués tous les quatre.

### 28.3 Contrôle croisé final avec l'étape 8 de la carte E/S

L'étape 8 est maintenant commitée sur `main` (42f67c6). Mélange de ce commit et de la branche (commit 9b00c2f, 154 fichiers, base
51f71cc) dans un dossier temporaire : trois fichiers touchés des deux côtés (`outils/im1emu.py`, `run_tests.sh`,
`tb_system_ref.v`), fusionnés **sans conflit**. Suite complète sur le mélange, bancs de l'étape 8 compris (`tb_usb8u_s0` à `s10`, `tb_usb8`,
`tb_usb8_fsck`) : **175 tests sur 175, « Tous les tests passent. »** en 2 902 s.

Pendant ce contrôle, `main` a reçu 44611ad (détection du port dans `im1send.py`) : aucun fichier commun avec la branche ;
`test_im1send` et `test_im1send_sd` rejoués sur le mélange refait avec ce commit : OK. La fusion dans `main` n'est pas faite.

### 28.4 Copie dans FPGA/im1/src (projet Gowin de la carte CPU)

**Écart déjà présent entre les deux `im1_ref.v`** (avant toute copie, `~/Documents/FPGA/im1/src/im1_ref.v` comparé au
`im1_ref.v` du commit de départ 51f71cc) : **3 lignes seulement**, les paramètres de `im1r_top` qui nomment les fichiers
`.hex` par des chemins absolus : `MONITOR_HEX = ".../FPGA/im1/src/monitor_uart.hex"` (et non `monitor_ref.hex` : la carte
démarre le moniteur à UART), `EXT_HEX = ".../FPGA/im1/src/monitor_ext.hex"`, `FONT_HEX = ".../IM-1/font_ref.hex"`.
`im1_ref.cst` : identique. `monitor_uart.hex`, `monitor_ext.hex` et `font_ref.hex` du projet sont identiques à ceux du
dépôt (comparés octet par octet). Autre écart : le projet `im1.gprj` **ne contient pas de `.sdc`** ; le
`src/im1_ref.sdc` du projet est l'ancien (il nomme `pll_usb`, qui n'existe plus en synthèse depuis l'étape 1 : il
donnerait TA2004) et n'est pas utilisé.

**Copie faite le 21 décembre 2026.** Les anciens fichiers sont gardés à côté : `im1_ref_avant_GFX.v`, `im1_ref_avant_GFX.cst`,
`im1_ref_avant_GFX.sdc`. Le nouveau `im1_ref.v` est celui du dépôt, avec les 3 mêmes lignes de chemins absolus ; `.cst` et
`.sdc` sont ceux du dépôt. Vérification : la synthèse `gw_sh` de ces trois fichiers donne **le même bitstream** que
`cpu_vid1.fs` (essayé sur la vraie carte, §28.6), à la date près.

**Projet complété** (`im1.gprj`, à la demande de Téo) : ajout de `src/im1_ref.sdc`, et de `src/monitor_uart.hex` et
`src/monitor_ext.hex`, lus par `im1_ref.v` mais absents de la liste. Ancien projet gardé sous
`im1_avant_GFX.gprj_sauvegarde`. Essai sur une copie avec les réglages de l'IDE (`open_project im1.gprj`, `run all`) : le `.sdc` est
lu, sommet trouvé `im1r_top`, même bitstream que `cpu_vid1.fs` à la date près.

Pour revenir en arrière : recopier les trois `im1_ref_avant_GFX.*` sur `im1_ref.*`, et la sauvegarde du projet sur
`im1.gprj`.

**Projet Gowin de la carte graphique** (créé à la demande de Téo) : `~/Documents/FPGA/im1_gfx/im1_gfx.gprj`, version 720p. Il
contient des **copies** des 7 fichiers Verilog de `gfx/`, de `gfx_ref.cst` et de `gfx_ref.sdc` dans `src/`, et `font_ref.hex` **à
côté** de `src/` (`video_gfx.v` lit `../font_ref.hex` : ne pas le déplacer, la police serait vide). Réglages dans
`impl/im1_gfx_process_config.json` : `TopModule` = `im1gfx_top`, `Place_Option` = 1, `Route_Option` = 1 ; ce sont les noms, dans le
fichier du projet, de `place_option` et `route_option` (ne pas les remettre à 0 : marge plus faible). Vérification : synthétisé sur
place, 0 violation, même bitstream que `gfx_720.fs` à la date près. Après une modification dans `gfx/`, recopier les fichiers.

### 28.5 Démos et fiche d'essai d'ensemble (dans l'ordre)

Bitstreams : carte graphique `sh gfx/gw_build.sh gfx/build_gfx.tcl <dossier>` (720p ; `build_gfx480.tcl` en repli) →
`<dossier>/impl/pnr/gfx_720.fs` ; carte CPU : projet Gowin `~/Documents/FPGA/im1` (§28.4) ou `sh outils/gw_build_cpu.sh 1
<dossier>` ; carte E/S inchangée (rapport 15). Câblage : §20.3.

| # | Programme | Ce qu'il prouve | Fiche détaillée |
|---|---|---|---|
| 1 | (aucun : carte CPU en reset) | mire 720p, PLL, TMDS ; LED 3 = auto-test SDRAM | §21.4, §22.4 |
| 2 | moniteur | texte 80 × 30 sur l'écran de la carte graphique (miroir de la VRAM) | §21.4 |
| 3 | `gfx_link_test.asm` | liaison : registres, carte absente / muette, paquets | §20.4 |
| 4 | `gfx_sdram.asm` | SDRAM de la carte par la fenêtre 0xE000, `GFX_SDCAL` | §22.4 |
| 5 | `gfx_img.asm` | images F16, double tampon, `DISP_*`, texte par-dessus | §23.4 |
| 6 | `gfx_2d.asm` | FIFO de commandes, CLEAR, FILL_RECT, LINE, BLIT, SPRITE | §24.4 |
| 7 | `gfx_cube.asm` | 3D : géométrie, Z, Gouraud, rejets ; images/s mesurées | §25.4, §26.4 |
| 8 | `play.imx`, `gif.imx`, `vi`, `couleurs`, `arcenciel` | modes hérités et miroir complet | §27.5 |
| 9 | `gfx_tex.asm` | textures, tramage, **transparence** (carré jaune à 50 %) | §15.3 |
| 10 | carte CPU `CPU_VIDEO = 0` | carte CPU allégée, tout passe par la carte graphique | §16.1 |

Chaque démo finit par « RESULTAT : OK » ou « RESULTAT : ECHEC (...) » à l'écran et sur l'UART ; un ECHEC renvoie à la
démo précédente de la liste. La console série (`screen`, `im1send.py`) est sur l'USB-C de la **carte E/S** (rapport 15 §14),
pas sur celui de la carte CPU : donner son port avec `-p`. Ce qui a déjà tourné sur les
vraies cartes est au §28.6 ; tout le reste est prouvé en simulation (bancs, modèle, émulateur) et en synthèse seulement.

### 28.6 Premiers essais sur les vraies cartes (21 décembre 2026) : carte CPU + carte E/S, sans carte graphique

Bitstream de la carte CPU : `CPU_VIDEO = 1` du §28.1 (`cpu_vid1.fs`), chargé en SRAM.

| Essai | Résultat relevé par Téo |
|---|---|
| `hello.asm` | « Hello, World! », envoi vérifié |
| `link_test.asm` | **« RESULTAT : OK »** : `LINK_ID` = E501, 32 motifs justes, 16 × 65 536 écritures et relectures, 0 erreur, `LINK_ERR` = 0, 0x072A ms (0x0729 ms à l'étape 1 du rapport 15) ; boutons S1 / S2 de la carte E/S vus |
| `gfx_link_test.asm` | « Carte graphique ABSENTE », `LINK_STAT` = 0001, `GFX_ID` = 0000, retour au moniteur : **sans carte graphique, rien ne se fige** |
| `couleurs.asm` | lancé ; l'aspect des trois écrans n'a pas été noté |

Prouvé sur les cartes : le pont de la carte graphique et le miroir ajoutés à `im1_ref.v` ne gênent pas la carte E/S, et une
carte graphique absente est bien vue absente (broche 41 tirée vers le haut).

**Carte graphique seule** (`gfx_720.fs` du §28.1, sans bus, même jour) : **mire affichée en 720p**, LED 0 clignote, LED 1, 2
et 3 allumées, LED 4 et 5 éteintes, comme prévu au §21.4 et au §22.4. Prouvé sur la carte : l'écran accroche en 720p
(`clk_ser` = 371,25 MHz, que Gowin n'analyse pas : §18 point 1), les deux PLL se verrouillent, et l'auto-test de la SDRAM
passe avec le réglage de capture par défaut à 74,25 MHz (§18 point 2 ; les 8 réglages restent à mesurer avec
`gfx_sdram.asm`).

**Les trois cartes ensemble : panne trouvée, puis corrigée.** Fils de 10 cm, toutes les masses au même point.

| Essai | Avant (sans filtre) | Après (`im1gfx_rstfilt`, §4.3) |
|---|---|---|
| `gfx_link_test.asm` | ECHEC : `GFX_ID` = 6F01, données justes, mais 0x3F erreurs (les 4 affichées en détail : « GFX_CNT paquets d'une passe ») | **« RESULTAT : OK »**, 0 erreur, `GFX_ERR` = 0, `LINK_STAT` = 0005, 0x09D6 ms |
| `gfx_diag.asm`, phase 1 | **0x1970 = 6 512 remises à zéro**, 0 lecture fausse, 0 saut de compteur | **0 / 0 / 0** |
| `gfx_diag.asm`, phase 2 | **0x124B = 4 683 remises à zéro**, 0 lecture fausse, 0 saut de compteur | **0 / 0 / 0**, « RESULTAT : OK » |

- **Symptôme** : `GFX_CNT`, `GFX_TEST` et `GWIN_BANK` revenaient à 0 en plein trafic : la carte se remettait à zéro. Les fautes
  relevées suivent toutes une lecture dont la valeur finit par `FF` (00FF, 03FF, 3DFF, 65FF).
- **Cause la plus probable** : quand la carte répond `FF`, ses fils `AD` montent presque ensemble, et un parasite court
  apparaît sur `RST_N` (73, voisine d'`AD[0]` 75). Le reset était asynchrone : quelques nanosecondes suffisaient. Le parasite
  lui-même n'a **pas été vu à l'oscilloscope** [À VÉRIFIER] ; ce qui est prouvé, c'est que filtrer `RST_N` supprime la panne.
- **Pourquoi la simulation ne l'avait pas vu** : les bancs retardaient les fils mais n'y mettaient aucun parasite. `tb_glink`
  (partie 6b) en injecte maintenant 40, de 1 à 150 ns, sur `RST_N` : il échoue sans le filtre (mutant M21) et passe avec.
  M22 (2 échantillons au lieu de 16) et M23 (vrai reset jamais transmis) sont tués aussi.
- **Carte E/S** : `es/es_ref.v` a le même reset asynchrone, sans filtre. `link_test.asm` n'y a relevé aucune erreur de données ;
  à surveiller, avec le même remède si une panne semblable apparaît.
- `link_test.asm` donnait un faux ECHEC avec la carte graphique branchée (il exigeait `LINK_STAT` = 0001 alors que le bit 2
  signale la carte graphique) : il ne compare plus que les bits [1:0], ceux de la carte E/S.
- `gfx_diag.asm` est gardé comme outil de dépannage : il dit si une anomalie est une remise à zéro, une lecture fausse ou un
  saut du compteur.

**Deuxième panne : la fenêtre 0xE000 ne partait pas vers la carte graphique.** Relevé de `gfx_sdram.asm` avec les trois cartes :

| Mesure | Relevé | Lecture |
|---|---|---|
| auto-test de la SDRAM (GFX_SDCAL = 4) | OK, 58 ms | la puce et la capture sont bonnes |
| 8 réglages de capture | passent : **1** (montant, rd_extra 1) et **4** (descendant, rd_extra 0) ; 0, 2, 3, 5, 6, 7 en erreur | deux réglages voisins (½ cycle d'écart) : 4 reste le bon choix |
| motifs par la fenêtre | tout est lu à 0 | la fenêtre ne répond pas |
| vitesse de la fenêtre | 6 144 k mots/s en écriture | impossible par le bus (13 cycles par écriture, soit ≈ 1 940 k mots/s) : les accès restaient dans la carte CPU |

- **Cause** : `GFX_WIN` valait encore **0** dans `im1r_top` (réglage de l'étape 1, à passer à 1 à l'étape 3, §5.5). Sans fenêtre,
  0xE000 est lu à 0 et les écritures sont ignorées.
- **Pourquoi la simulation ne l'avait pas vu** : les bancs de la fenêtre pilotent le pont directement, et l'émulateur l'active
  de lui-même ; aucun banc ne passait par `im1r_top`.
- **Correction** : `GFX_WIN = 1` dans `im1r_top`. `tb_glink_sys` (carte CPU complète) écrit et relit maintenant 128 mots dans la vraie
  chaîne CPU, bus, carte, modèle de puce : il échoue avec l'ancien réglage (mutant M24) et passe avec le nouveau. Sans carte
  graphique, la fenêtre rend 0 sans bloquer (`tb_glink_sys_absent`).
- **Essai réel refait avec la carte CPU corrigée** (`cpu_vid1.fs` du §28.1) : les 8 motifs sont « OK ».

**Troisième panne : `gfx_2d.asm` annonce « le moteur ne finit pas » alors que tout est dessiné.** Relevé : 0 pixel faux sur 93, compteurs
justes, moteur au repos à la lecture suivante, mais bits d'échec = 0080 (délai dépassé).

- **Cause** (programme, pas matériel) : l'attente calcule `TIMER_MS - échéance` puis fait `BLT`. `BLT` regarde N ^ V (comparaison signée) :
  si l'échéance tombe après 0x8000 alors que l'heure est encore avant, la soustraction déborde, V = 1, et le délai paraît dépassé
  tout de suite. `TIMER_MS` passe 0x8000 toutes les 65,5 s : une attente de 3 s a environ 3 000 / 65 536 = 4,6 % de chances de tomber dessus.
- **Correction** : un `TST` après la soustraction remet V à 0, et le signe de l'écart suffit. Fait dans `gfx_2d`, `gfx_cube`, `gfx_tex`, `gfx_img`,
  `gfx_sdram` et `gfx_texte` ; même correction pour les attentes sur `GFX_VFRAME` et `VID_FRAME`.
- **Vérification** : `outils/test_gfx_temps_emu.py` fait partir `TIMER_MS` et `GFX_VFRAME` juste avant 0x8000 et 0xFFFF, sur cinq démos
  (`gfx_texte` n'y est pas) : toutes finissent par « RESULTAT : OK ». `gfx_2d` sans les `TST` y redonne exactement le message relevé sur les cartes.
- **Essai réel refait** : le message a disparu.

**Quatrième panne : `gfx_2d.asm` relancé sans reset lit `GFX_PIX` = 0x03E4 au lieu de 0x03E3.** 0 pixel faux sur 93.

- **Cause** (programme) : `GFX_PIX` compte les pixels divisés par 256 et garde le reste entre deux lectures (§24). Sur une carte neuve le reste
  de départ est toujours le même ; après une autre démo il est quelconque, et peut ajouter 1 au quotient. Les tests partaient tous d'une carte neuve.
- **Correction** : `gfx_2d`, `gfx_cube` et `gfx_tex` acceptent `EXPPIX` ou `EXPPIX` + 1, où `EXPPIX` = pixels de la scène / 256 arrondi vers le bas.
- **Vérification** : `outils/test_gfx_temps_emu.py` enchaîne maintenant 12 démos sur la même carte émulée, sans reset : toutes OK.
  L'ancienne version y redonnait exactement 03E4.
- **Essai réel refait** : `gfx_2d.asm` lancé deux fois de suite sans reset, « RESULTAT : OK » les deux fois.

**Démos 2D, 3D et textures sur les trois cartes : toutes « RESULTAT : OK »** (GPU `gfx_720.fs`, CPU `cpu_vid1.fs` du §28.1, 720p, `clk_core` 74,25 MHz).

| Démo | Contrôles | Animation (300 images) |
|---|---|---|
| `gfx_2d.asm` (2 fois) | 0 pixel faux sur 93 ; SWAP avec et sans attente du blanking | 4 992 et 4 993 ms, une image par trame, aucun mot perdu, ≈ 289 000 pixels écrits par image |
| `gfx_cube.asm` (2 fois) | 0 point faux sur 96 | 4 993 ms, **60,0 images/s**, 24 triangles par image, `GFX_REJ` = 4 351 |
| `gfx_tex.asm` | 0 point faux sur 96 | 4 992 ms, **60,0 images/s**, `GFX_REJ` = 0 |

| Débit | Simulation | Vraie carte | Écart |
|---|---|---|---|
| CLEAR 640×360 | ≈ 137 Mpx/s (§24) | 123 Mpx/s | −10 % |
| BLIT 320×180 avec recouvrement | ≈ 67 Mpx/s | 57 à 58 Mpx/s | −14 % |
| LINE de 640 pixels | ≈ 12 Mpx/s | 11 Mpx/s | −8 % |
| CLEAR + 2 cubes, sans attendre le blanking | ≈ 150 images/s (§26) | **139,0 images/s** (7 190 µs) | −7 % |
| 2 cubes, 24 TRI, sans CLEAR ni test Z | — | 2 240 µs, 10,7 milliers de triangles/s | — |
| petit cube (8 VERTEX, 12 TRI) | — | 66 µs : 181,8 milliers de triangles/s, 121,2 milliers de sommets/s | — |

La carte réelle est 7 à 14 % sous la simulation. Une explication possible est le balayage de l'image affichée, qui prend ≈ 10 % de la
SDRAM (§6) pendant les mesures ; ce n'est pas démontré [À VÉRIFIER]. L'aspect des animations (déchirures, scintillement) n'a pas
été noté : les programmes prouvent les pixels relus et la cadence, pas ce qu'on voit à l'écran.

**Images, texte et ancien mode texte couleur** (même montage) :

| Démo | Résultat relevé |
|---|---|
| `gfx_img.asm` | « RESULTAT : OK » : deux images de 230 400 mots écrites par la fenêtre 0xE000 en 189 à 190 ms (≈ 1,2 M mots/s), relues en 435 à 436 ms (≈ 0,53 M mots/s), **0 mot faux** ; **240 échanges en 240 images** de la carte (×2 puis ×1) |
| `gfx_texte.asm` | « RESULTAT : OK » : pendant la démo `GFX_VFRAME` + 0x2D0 (720) et `VID_FRAME` de la carte CPU + 0x2D1 (721) : les deux écrans avancent ensemble, à 1 image près comme prévu |
| `couleurs.asm` | les trois écrans ont défilé jusqu'à la fin ; le programme ne contrôle rien, et la ressemblance des deux écrans n'a pas été notée [À VÉRIFIER] |

Restent à essayer sur les vraies cartes : `play.imx`, `gif.imx`, `vi` et `arcenciel` (modes hérités), un fichier `.F16`, le bitstream
480p et la carte CPU `CPU_VIDEO = 0`.

**Photo depuis la carte SD** : une photo convertie par `outils/mkgfximg.py` (640×360, `PHOTO.F16`) et affichée par `run gfx_img.imx photo.f16` :
bien affichée sur l'écran de la carte graphique. Le texte du test restait par-dessus ; `gfx_img.asm` montre maintenant l'image chargée seule
(`GFX_DISP[3]` = 0), et les messages restent sur l'UART et sur l'écran de la carte CPU.

---

## 29. `LINE_V` (0x1F) : traits entre sommets du cache (Irchystem, rapport 04 §2)

Code 0x1F et non 0x17 : le rapport 17 §5 (refonte de la carte, IM-1-gfx) donne 0x0A-0x0C et 0x17-0x1E à d'autres commandes ; 0x1F est le
premier code libre. 0x17 reste donc un code inconnu (en-tête seul sauté, `GFX_CERR` + 1). Le code est la constante `C_LINE_V` de
`moteur_gfx.v` et de `geo_gfx.v`.

### 29.1 Les fichiers

| Fichier | Ce qui change |
|---|---|
| `gfx/geo_gfx.v` | 0x1F décodé comme `TRI` (même état S_TRI1, registre `lv`) ; S_CHK lit les drapeaux de 2 sommets au lieu de 3 ; S_EMIT envoie 6 mots : 0x1000, xA>>4, yA>>4, cA, xB>>4, yB>>4 (décalage arithmétique de S12.4 ; le mot 2, zs, n'est pas lu). La ligne 2 reprend le même chemin après un décalage des indices (i0 ← i1, i1 ← i2, registre `lvp`) : ses drapeaux sont lus pendant le trait de la ligne 1. Le chemin d'adresse du cache de `TRI` n'est pas modifié |
| `gfx/moteur_gfx.v` | 0x1F : commande 3D de 2 mots (S_FG → S_G1) ; en S_G2, les 5 mots du flux vont dans pr0, pr1, pr4, pr2, pr3 (les paramètres d'un `LINE`), puis S_LN0 : c'est **le trait de `LINE`**, découpage compris. Nouvel état S_LVW (fin du trait, comme S_WD) qui revient en S_G2 : ligne 2, ou fin quand la géométrie n'est plus occupée. `GFX_REJ` est compté par la géométrie, comme pour `TRI` |
| `gfx/gfx_ref.v` | `GFX_STAT[12]` = 1 (constant) ; le bit 11 reste `late_flag` |
| `gfx/verif/gen_2d.py` | cas H14 : le code inconnu 0x1F devient 0x21 (même règle qu'à l'étape 9 pour 0x15 et 0x16) ; sinon `tb_g2d` attend `GFX_CERR` = 14 et lit 12 |
| `gfx/verif/lv_misepoint/` | `tb_lvcyc.v` : moteur + géométrie + triangles + SDRAM ; il note le cycle de chaque en-tête et compare la zone, `GFX_PIX`, `GFX_REJ` et `GFX_CERR` au modèle. `lvcyc.py` : pilote (mesure des cycles, ou listes aléatoires `--ale`, scènes `--scene`, contre `gfx_model.Moteur(ligne_v=True)` ; `--sans-lv` : même liste sur l'ancien RTL). `gen_lv_gtr.py` : cas pour `tb_gtransp_ale` (bus du CPU, carte complète). **Pas dans `run_gfx_tests.sh`** |

### 29.2 Coût en cycles de `clk_core` (mesuré sur le RTL, de l'en-tête lu à l'en-tête suivant)

- `LINE_V` à une ligne (i2 = i1) = **`LINE` du même trait + 4** (mesuré : 251 → 255, 47 → 51, 41 → 45, trait découpé 481 → 485).
- La ligne 2 dans la même commande coûte **son `LINE` − 7** (0,1,2 : 469 = 255 + 221 − 7).
- Une ligne rejetée seule (sommet absent, derrière, hors format) : **11 cycles** pour la commande ; deux rejets : 14 ; rejet de la ligne 2
  après un trait : 0 de plus (caché par le trait) ; rejet de la ligne 1 puis trait : + 3.
- Règle exacte : coût = 11 + Σ (T + 2) sur les lignes tracées + 3 × [ligne 1 rejetée et ligne 2 présente], T = coût du même `LINE` − 9.
  À comparer à `outils/gfx_card.py` (`COST_LV_LINE` = 6, `COST_LV_REJ` = 4, non modifiés) : dans son cadre (3 + 2 mots), le RTL
  donne + 6 par commande, + 2 par ligne tracée, 0 par ligne rejetée (+ 3 dans le cas ci-dessus).
- Le rafraîchissement de la SDRAM ajoute jusqu'à 6 cycles à une mesure.

### 29.3 Synthèse (même outil, même script que §28.1 ; bitstreams dans `build/gw_lignev/lv720_final` et `lv480_final`)

| Carte | Logique | Registres | BSRAM | `clk_core` | `clk_pix` | `bus_clk` | hold / recovery / removal |
|---|---|---|---|---|---|---|---|
| 720p avant (HEAD) | 13 035 (62,86 %) | 7 644 | 22/46 | 90,47 MHz, +2,414 ns | 99,90 MHz, +3,458 ns | 107,7 MHz, +30,40 ns | 0,208 / 11,06 / 0,925 |
| 720p avec `LINE_V` | **13 343 (64,35 %)** | 7 648 | 22/46 | 88,23 MHz, **+2,134 ns** | 103,51 MHz, +3,807 ns | 106,6 MHz, +30,30 ns | 0,208 / 10,39 / 0,914 |
| 480p avant (HEAD) | 13 118 (63,26 %) | 7 598 | 22/46 | 88,07 MHz, +2,113 ns | 96,41 MHz, +29,31 ns | 135,5 MHz, +32,30 ns | 0,217 / 11,16 / 0,925 |
| 480p avec `LINE_V` | **13 225 (63,78 %)** | 7 601 | 22/46 | 88,95 MHz, +2,226 ns | 103,22 MHz, +30,00 ns | 137,0 MHz, +32,38 ns | 0,213 / 10,93 / 0,937 |

Aucune violation. Par module (720p) : moteur + 128 LUT + 2 registres, géométrie + 37 LUT + 11 ALU + 2 registres ; le reste de l'écart
vient du placement dans des modules non touchés.

**Le placement décide de la marge.** Le pire chemin de `clk_core` est dans `u_tri` (registre `sp` → entrée A d'un DSP), que `LINE_V` ne touche
pas ; sa marge varie d'un placement à l'autre. 21 écritures équivalentes du même RTL (mêmes fonctions, synthèse déterministe) ont donné en 720p
une marge de **−0,363 à +2,961 ns** (une fois 10 chemins en violation), et en 480p de +0,33 à +2,72 ns. Aucune ne tenait à la fois
toutes les marges (HEAD − 10 %) en 720p et en 480p. La version gardée tient tout en 480p, et tout en 720p sauf `clk_core` :
**+2,134 ns, soit 11,6 % sous HEAD au lieu de 10 % au plus** (il manque 0,04 ns). Une version en 0x17 avait donné +2,629 / +2,501 ns.
Resynthétiser après toute modification de `gfx/`.

### 29.4 Ce que les bancs vérifient

- Toutes les autres commandes : **mêmes pixels et mêmes cycles** qu'avant. Le cycle de chaque en-tête est identique au RTL de HEAD
  sur 3 listes aléatoires de 300 commandes (toutes les commandes, `BLIT` p[1], `LOAD_TEX`, `TRI_TEX`, `SWAP`, codes inconnus dont 0x17)
  et 2 scènes 3D.
- `LINE_V` contre le modèle (`tb_lvcyc`) : liste de mesure, 6 listes aléatoires de 300 commandes, 6 scènes avec 150 `LINE_V`
  (traits, rejets, couleurs, `GFX_PIX`, `GFX_REJ`, `GFX_CERR`) : tout identique.
- `tb_gtransp_ale` (pont du CPU `im1r_gbridge`, liaison, carte complète, puce SDRAM) sur 12 cas `LINE_V` de `gen_lv_gtr.py`
  (8 listes aléatoires, 4 scènes + 120 `LINE_V`) : OK.
- Mutants faits à la main (sur la version 0x17 : décalage logique au lieu d'arithmétique, pas de ligne 2, couleur prise sur le mauvais
  sommet, mauvais dernier drapeau) : tous détectés.
- Suite complète `gfx/run_gfx_tests.sh` (`outils/run_tests_par.py -j 2`, HEAD 7158eec + ces fichiers) : **67 tests, tous passent** (4 762 s).
- Pas vérifié : la carte réelle ; `clk_ser` (Gowin ne l'analyse pas, §28.1).
