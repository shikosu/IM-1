# Rapport 16 — La carte graphique (3e Tang Nano 20K)

> Une **troisième Tang Nano 20K** reçoit l'affichage d'IM-1 : sortie HDMI 1280×720 (repli 640×480), SDRAM à elle,
> **3D matérielle** (triangles, Z-buffer, multiplieurs), images 65 536 couleurs avec double tampon, **2D accélérée**,
> et les modes d'affichage actuels. Elle est reliée au bus partagé du rapport 15 par son propre jeu de fils
> `REQ`/`ACK`/`RDY_N`.
> Statut : **v0.1 — 15/12/2026**, conception ; les étapes sont décrites au §14 et leur avancement dans les sections
> d'étape (§20 et suivantes). Marques : ✅ validé (simulation ou cartes, précisé), **[PROPOSITION]** choix à confirmer,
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
| 0xF0A1 | `GFX_STAT` | L | [0] carte prête (toujours 1 ; une lecture ratée rend 0), [1] moteur occupé (commande en cours ou FIFO non vide), [2] FIFO de commandes vide, [3] `SWAP` en attente, [4] SDRAM prête (auto-test réussi), [5] 1 = 720p, [6] balayage dans le blanking vertical, [7] image 4 bits : image affichée = image demandée (étape 8), [8] auto-test fini, [9] erreur d'auto-test, [10] au moins un mot de commande perdu (FIFO pleine, §10.1 ; remis à 0 par la lecture de `GFX_LOST`) |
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
| 0xF0B0 | `GFX_REJ` | L | triangles rejetés (§11.6), remis à 0 à la lecture |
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

Commande `SWAP` (§10.3) : la nouvelle base d'affichage est prise **au début du prochain blanking vertical** ; le moteur
n'exécute aucune commande suivante tant que l'échange n'a pas eu lieu (il ne dessine donc jamais dans l'image encore
affichée). `GFX_STAT[3]` = 1 pendant l'attente. Les écritures directes de `DISP_BASE_H/L` prennent effet au prochain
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
  banques différentes) n'est pas relevé : pris à 2 cycles **[À VÉRIFIER]** fiche EM638325 p.18 (pas sur le disque).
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

Règles exactes : §11.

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
Le sommet projeté est « hors format » si xs ou ys sort de [−32 768, 32 767] (|x| ou |y| ≥ 2 048 pixels).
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

(à remplir)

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

---

## 17. Programmes touchés

| Programme | Changement | Pourquoi |
|---|---|---|
| moniteur (`monitor_ref.asm`, `monitor_uart`, `monitor_ext`) | **aucun** | miroir (§5.4) |
| vi, cube, cube_mv, couleurs, arcenciel | **aucun** | miroir |
| `exemples/play.asm`, `gif.asm` (+ `PLAY.IMX`, `GIF.IMX`) | attente de `GFX_STAT[7]` si la carte est présente (étape 8) | double tampon de l'image 4 bits sur l'écran de la carte graphique |
| `outils/im1emu.py` | crochets vers `outils/gfx_card.py` (registres, fenêtre, miroir, commandes, coût du pont) | les programmes sont d'abord testés dans l'émulateur |
| nouveaux : `gfx_link_test.asm`, `gfx_texte.asm`, `gfx_img.asm`, `gfx_2d.asm`, `gfx_cube.asm` | — | une démo par fonction |

---

## 18. Points ouverts, par ordre de risque

| # | Point | Comment le lever |
|---|---|---|
| 1 | L'écran accroche-t-il en 720p (FCLK 371,25 MHz, non analysé par Gowin) ? | mire 720p sur l'écran ; sinon bitstream 480p ; oscilloscope sur la paire horloge (74,25 MHz) |
| 2 | Capture des lectures SDRAM à 74,25 MHz | auto-test au démarrage (LED 3) ; balayer `GFX_SDCAL` ; repli `CORE_HZ` = 54 MHz |
| 3 | Timing réel de `clk_core` à 74,25 MHz | rapport `gw_sh` (§13.3) |
| 4 | Passages d'horloge (bus 25,2 / cœur / pixel) | bancs avec horloges de rapport irrationnel ; contraintes `.sdc` ; essais longs sur les cartes (`gfx_link_test`) |
| 5 | Grade et identité de la puce SDRAM | DS226 2.7E ; marquage impossible (puce dans le boîtier) |
| 6 | Bruit et longueur des fils avec 3 cartes (horloge en étoile) | oscilloscope sur `CLK` aux deux cartes filles |
| 7 | Broche 41 de la carte CPU : le rapport 15 (§15, l.609) décrit 15 kΩ vers la masse sur D+ (41) et D− (42) pour l'ancien hôte USB. Si cette résistance est restée sur la carte CPU, `RDY_N_GFX` est tirée vers le bas : carte absente vue **présente** (chaque accès attend alors 40 µs, rien ne se fige) | ohmmètre entre 41 et GND de la carte CPU, carte graphique débranchée : > 1 MΩ attendu ; sinon retirer la résistance (fiche d'essai de l'étape 1) |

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
| Carte CPU après (étape 1, avec `im1_ref.sdc`) | 2 899 (14 %) : 2 620 LUT | 1 410 | 44/46 | **1/2** | 45/66 | `clk_pix` 50,0 MHz | **0 violation** : +17,134 ns (setup), +0,211 ns (hold) |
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

## 21. Étape 2 — (à rédiger quand elle est faite)
