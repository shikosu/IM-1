# IM-1 — implémentation de référence

Un IM-1 **complet et testé**, pour comparer avec ta version quand tu l'auras écrite et pour faire des tests. La machine tient sur **trois Tang Nano 20K** reliées par un bus de 8 bits :

| Carte | Rôle | Source | Rapport |
|---|---|---|---|
| **CPU** | processeur 16 bits, RAM, SDRAM, microSD, vidéo HDMI 640 × 480 | `im1_ref.v` | 01 à 14 |
| **E/S** | clavier et clé USB, son, port série | `es/` | 15 |
| **Graphique** | HDMI **1280 × 720**, 2D et **3D matérielles**, textures, double tampon | `gfx/` | 16 |

La carte CPU démarre aussi sans la carte graphique, avec son propre écran. La console série et le clavier demandent la carte E/S.

> ⚠️ Vérifié en simulation (Icarus Verilog), plus une synthèse et un placement-routage d'essai avec la chaîne open source (Yosys + nextpnr). **Carte graphique essayée avec les deux autres le 21 décembre 2026 : liaison, SDRAM, images, texte, 2D, 3D et textures** (détail plus bas). **Carte CPU essayée le 5 décembre 2026 : écran HDMI, microSD, mode graphique, son, film en noir et blanc avec son.** Multiplication/division, couleur par case, film en couleur et clavier USB réel : pas encore documentés sur la carte.

## Contenu du dossier

| Fichier | Rôle |
|---|---|
| `im1_ref.v` | **Carte CPU** (contenait tout l'IM-1 avant les deux autres cartes) : CPU, RAM, VRAM, bus, E/S, UART, vidéo HDMI texte **et graphique 256 × 192**, **son I2S**, hôte USB clavier (en simulation seulement : le vrai est sur la carte E/S), sommet Tang Nano 20K |
| `im1_ref.cst`, `im1_ref.sdc` | Brochage et horloges de la carte CPU (sommet `im1r_top`) |
| `monitor_ref.asm` | Source du moniteur de référence (rapport 06), commentée |
| `monitor_ref.hex` | Moniteur assemblé, chargé dans la RAM au démarrage |
| `font_ref.hex` | Police **provisoire** 8 × 16 Latin-1 (ta police reste `sw/font.hex`). 4096 octets bruts, **sans `@`** : le `$readmemh` de Gowin tronque les adresses `@100`… sur 8 bits |
| `monitor_uart.asm` / `.hex` | **Moniteur de mise en route** = moniteur de référence + console série (voir ci-dessous). Généré par `outils/mk_monitor_uart.py` |
| `tb_cpu_ref.v` | Banc de test du CPU (tests dirigés + test aléatoire comparé à un modèle de l'ISA) |
| `tb_system_ref.v` | Bancs de test système : TMDS, vidéo, UART, USB (faux clavier), système complet, sommet |
| `tb_av_ref.v` | Bancs du mode graphique et du son (rapport 09) : image décodée, trame I2S décodée, CPU complet qui dessine et joue |
| `tb_sdram_sys.v` | Banc de la SDRAM dans l'IM-1 complet (modèle de puce `sdram/sdram_model.v`) : exécute `exemples/sdram_test.asm` par les fenêtres, avec et sans panne injectée |
| `tb_prog_rtl.v`, `tb_run_fat.v` | Bancs **hors `run_tests.sh`** (ils demandent un fichier de mots ou une image de carte à fabriquer) : `tb_prog_rtl` lance un `.asm` (mots dans `build/prog_words.hex`, `.org 0x1000`) sur l'IM-1 complet avec la puce SDRAM simulée ; `tb_run_fat` lit `build/card_run.img` (FAT32 fabriquée par `im1sd.py`) et exécute une commande du moniteur (`vvp tb_run_fat +MS=250 +C1=run+clavier.imx`, `+` = espace) : c'est ce qui a permis de vérifier que le défaut du chargement depuis la carte n'est **pas** dans le RTL simulé |
| `es/` | **Carte E/S** (rapport 15) : `es_ref.v` (esclave du bus, registres, UART, clavier, LEDs), `audio_es.v` (FIFO + I2S du son : **fichier généré** par `outils/mk_es_audio.py` à partir de `im1_ref.v`), `usb_host_es.v` (**étape 5** : hôte USB de la carte E/S, **2 ports, low-speed et full-speed**, écrit à la main ; remplace `usb_kbd_es.v`, le fichier généré de l'étape 3 par `outils/mk_es_usb.py`, qui reste dans le dépôt mais n'est plus dans le projet Gowin), `es_ref.cst`, `es_ref.sdc` et le **projet Gowin** `im1_es.gprj` |
| `tb_link.v` | Bancs de la **liaison carte CPU ↔ carte E/S** (rapport 15) : retards des fils, collisions, délai maximum, CPU complet avec et sans la carte, `link_test.asm` sur le moniteur (liaison juste, puis fil coupé) |
| `exemples/link_test.asm` | **Test de la liaison sur les cartes** (rapport 15, étape 1) : `python3 outils/im1send.py exemples/link_test.asm --follow` |
| `exemples/uart_sim.asm` | Programme du banc `tb_uart_sys` (rapport 15, étape 2) : UART de la carte E/S lue et écrite directement par le CPU |
| `tb_kbd.v`, `exemples/kbd_sim.asm` | Bancs de l'**étape 3** (rapport 15 §15) : faux clavier USB branché sur la carte E/S, lu par le CPU (`tb_kbd_sys`, sans carte `tb_kbd_sys_absent`, contrôle négatif `tb_kbd_sys_nosafe`) et le moniteur tapé au clavier (`tb_kbd_mon`) ; se compile avec `tb_system_ref.v` (faux clavier) |
| `tb_aud.v`, `exemples/aud_sim.asm` | Bancs de l'**étape 4** (rapport 15 §16) : son sur la carte E/S, sortie I2S relue par un récepteur indépendant (`tb_aud_sys` : registres, lecture, flux continu de 1 400 mots comme `play.asm`, cadence de 1 600 cycles exacte ; sans carte `tb_aud_sys_absent` ; contrôle négatif `tb_aud_sys_nosafe`) |
| `outils/mk_es_usb.py` | Génère `es/usb_kbd_es.v` (hôte de l'étape 3, plus utilisé depuis l'étape 5 ; `--check` : vérifie qu'il est à jour) |
| `tb_usb5.v`, `exemples/usb_sim.asm` | Bancs de l'**étape 5** (rapport 15 §17) : deux ports USB, low/full-speed, clavier / clé / appareil inconnu, arbitre, branchements à chaud, horloges à ±0,25 % (`tb_usb5_*`, 9 scénarios) |
| `tb_usb6.v`, `tb_usb6u.v`, `exemples/usb_disk.asm` | Bancs de l'**étape 6** (rapport 15 §18) : lecture de secteurs d'une clé USB (BOT + SCSI). `tb_usb6u_s0`…`s8` : l'hôte USB seul face à une clé simulée (paquets bulk de 8/16/64, NAK, pas prête, ACK perdu, STALL, CSW faux, blocs ≠ 512, débranchement en cours) ; `tb_usb6_a`…`e` : CPU + carte E/S, registres `DSK_*` (`0xF081`–`0xF08A`) |
| `exemples/usb.asm` (+ `USB.IMX`), `outils/usb_main.asm`, `usb_drv.asm`, `usb_sim_main.asm`, `outils/mk_usb.py`, `outils/mk_usb7.py`, `outils/test_usb_emu.py`, `tb_usb7.v` | **Étape 7** (rapport 15 §19) : programme `usb` (`run usb.imx` → `ls`, `cp /usb/NOM.EXT /sd/NOM.EXT`) qui lit la FAT32 d'une clé par les registres `DSK_*` et copie sur la SD avec vérification. `usb.asm` est **généré** par `mk_usb.py` (code FAT32 du moniteur déplacé en mémoire). Tests : émulateur (`test_usb_emu.py` : ls, cp, tailles, fragmentation, erreurs, `fsck.fat`) et banc RTL `tb_usb7` (image FAT32 de 40 Mo servie par la clé simulée) |
| `outils/usb_wr.asm`, `outils/mk_usb8.py`, `mk_usb8u.py`, `outils/usb_sim_wmain.asm`, `exemples/usb_fat_wsim.asm`, `tb_usb8.v`, `tb_usb8u.v` | **Étape 8** (rapport 15 §20) : écriture sur la clé. `usb_wr.asm` = flux d'écriture FAT32 (`kw_wopen`, `kw_wapp`, `kw_wclose`, `kw_wabort`). Tests : `tb_usb8u` (hôte USB seul, 11 scénarios d'écriture), `tb_usb8` (code FAT32 d'écriture sur CPU + carte E/S RTL, puis `mk_usb8.py --verifie` : `fsck.fat` + `mcopy`), émulateur (`test_usb_emu.py ecrire`, `ecrire_err`, `ecrire_inj` et `ecrire_dossier` : injection d'erreurs, `ecrire_plus`) |
| `outils/mk_es_audio.py` | Génère `es/audio_es.v` (`--check` : vérifie qu'il est à jour) |
| `gfx/` | **Carte graphique** (rapport 16) : `gfx_ref.v` (sommet `im1gfx_top`, liaison, registres), `video_gfx.v` (balayage, texte, modes de la carte CPU), `tmds_gfx.v` (HDMI), `sdram_gfx.v` (SDRAM en rafales), `moteur_gfx.v` (2D), `tri_gfx.v` (triangles, Z, textures), `geo_gfx.v` (matrice, projection), `gfx_ref.cst` / `.sdc` ; `gfx_top480.v` + `gfx_ref480.sdc` = version 640 × 480 ; `gw_build.sh` et `build_gfx*.tcl` = synthèse ; `verif/` = modèles de référence |
| `tb_glink.v`, `tb_gvid.v`, `tb_gsdram.v`, `tb_g*.v`, `gfx/run_gfx_tests.sh`, `gfx/mutants.py` | Bancs de la carte graphique (lancés aussi par `run_tests.sh`) et défauts ajoutés exprès pour vérifier que les bancs les voient |
| `exemples/gfx_*.asm`, `GFX_2D.IMX`, `GFX_CUBE.IMX`, `GFX_TEX.IMX`, `GFX_IMG.IMX` | Démos et tests de la carte graphique (voir « Carte graphique ») |
| `outils/gfx_card.py`, `gfx_model.py`, `mkgfximg.py`, `mk_gfx_*.py`, `test_gfx_*_emu.py` | Carte graphique dans l'émulateur, modèle au pixel près, photo → `.F16`, générateurs des démos, tests |
| `run_tests.sh`, `outils/run_tests_par.py` | Lance tous les bancs, l'un après l'autre ou en parallèle |
| `outils/im1sd.py` | **Outil Mac pour la carte microSD** : écrit / lit des secteurs bruts (voir « Carte microSD ») |
| `outils/im1send.py` | **Outil Mac : envoie un `.asm` dans la RAM par l'UART** et le lance (voir « Envoyer un programme par le câble USB ») ; `outils/test_im1send.py` le teste |
| `outils/fs_fragment.asm` | Le système de fichiers FAT32 du moniteur (pilote, commandes `FS LS CAT RM RUN`, API `0x15`) |
| `outils/monitor_ext.asm`, `outils/mk_monitor_ext.py` | **Extension du moniteur en ROM `0x9000`–`0x9FFF`** (rapport 08, M6) : commandes `BK` et `MT`, opérations 6 à 10 de l'API `0x15` (fichiers en flux). `mk_monitor_ext.py` fabrique `monitor_ext.hex` (+ `.lst`, `.sym`) et se lance **après** `mk_monitor_uart.py` |
| `monitor_ext.hex` | Contenu de la ROM d'extension (4 096 mots bruts, sans `@`), lu par `im1r_extrom` (paramètre `EXT_HEX`). À copier à côté de `monitor_uart.hex` dans le projet Gowin |
| `exemples/copiesd.asm` (+ `COPIESD.IMX` à copier sur la carte) | **Test de M6 sur la carte** : copie `GROS.BIN` (moins de 128 Ko) → SDRAM → `COPIE.BIN` avec les ops 6 à 10, puis relit les deux fichiers et compare chaque mot à la SDRAM ; affiche `RESULTAT : OK` et les durées. Préparer : `head -c 102400 /dev/urandom > GROS.BIN` à la racine de la carte ; lancer : `run copiesd.imx` |
| `outils/fat_img.py`, `outils/test_stream_emu.py` | FAT32 en Python pur (sans `mtools`) et tests de M6 : API en flux, copie de 100 Ko carte → SDRAM → fichier + `fsck.fat`, `BK`/`MT` |
| `outils/gen_cube.py`, `outils/cube_template.asm`, `outils/cube_mv_template.asm` | Génèrent `exemples/cube.asm` et `exemples/cube_mv.asm` (cube filaire qui tourne, voir « Exemple : le cube » et « Le cube piloté au clavier ») ; `exemples/CUBE.IMX` et `exemples/CUBE_MV.IMX` sont déjà construits |
| `outils/mkimx.py` | Fabrique un `.IMX` à partir d'un `.asm` ; `exemples/vi.asm` = l'éditeur, `exemples/VI.IMX` = déjà construit |
| `outils/test_muldiv_emu.py`, `outils/test_sdram_emu.py`, `outils/test_asm_include.py` | `MUL`/`DIV` (assembleur, émulateur, Python, et vecteurs relus par le banc Verilog), SDRAM de l'émulateur (fenêtres de banques, extension `0x9000`, copie de 1 Mo), directive `.include` |
| `exemples/sdram_test.asm`, `outils/gen_sdram_test.py`, `outils/test_sdram_prog_emu.py` | **Test de la SDRAM sur la carte** (8 Mo, 512 banques) : `python3 outils/im1send.py exemples/sdram_test.asm -p /dev/cu.usbserial-…1` (fermer `screen` avant), compter environ 20 s, attendre `RESULTAT : OK` |
| `archive/im1_ref_avant_C_M5.v` | `im1_ref.v` version **option A** (sans l'image 4 bits, 40/46 BSRAM) + SDRAM : version de **repli**, identique à ce qui est dans Gowin (`FPGA/im1/src/im1_ref.v`) jusqu'au 7 décembre. Depuis, `im1_ref.v` (maître) contient l'**option C refaite en SDRAM** (rapport 12, version 2, ≈ 41/46 BSRAM) : à essayer dans Gowin |
| `exemples/fs_diag15.asm` (et `fs_diag.asm` … `fs_diag17.asm`) | **Diagnostic de la RAM sur la carte** (rapport 08, M5) : `fs_diag15` balaie des paires d'adresses voisines et doit afficher **`n=0000`** à chaque passe. À relancer après **chaque synthèse** (voir « Dépannage sur la carte »). Les autres sont les étapes de la recherche du défaut d'« écriture fantôme » |
| `outils/im1verify.py` | Compare la RAM de l'IM-1 à un `.IMX` (ou `.asm`), mot par mot, avec la commande `D` du moniteur : sert à voir si `run X.imx` a chargé **tout** le programme depuis la carte. Ne modifie rien |
| `outils/im1_mbr_repair.py` | Reconstruit le secteur 0 (table de partitions) d'une carte dont il a été écrasé ; **lit seulement** et écrit un fichier `mbr_nouveau.bin` que tu écris toi-même avec `dd` (voir « Dépannage sur la carte ») |
| `sdram/` | **jalon M3** : contrôleur SDRAM `im1r_sdram`, modèle de puce, auto-test et projet Gowin de test séparé (`sdt_test.gprj`), `run_sdram_tests.sh` ; voir `sdram/README.md` (validé en simulation et sur la carte) |
| `outils/test_fs_emu.py`, `outils/test_vi_emu.py`, `outils/test_readline_emu.py` | Tests FAT32, éditeur `vi` et édition de la ligne de commande dans l'émulateur `outils/im1emu.py` (`fsck.fat` et `mtools` vérifient la carte virtuelle) |
| `appli/` | **« IM-1 Convert », l'appli Mac de conversion** (SwiftUI) : dépose une vidéo, un GIF, une image ou un `.asm` (une vidéo peut aussi devenir une animation en boucle `.IMA`), les vidéos sortent en **65 536 couleurs, 640 × 360** (`IMV3`, pour une fenêtre d'Irchystem, lecteur `VIDEO.IRX` de ce projet-là, 24 images/s ou 25 si la vidéo est à 25 ou 50) ou, au choix, en 320 × 180 (carte graphique, lecteur `FILM.IMX`) ou en 16 couleurs (lecteur `PLAY.IMX`) ; elle montre l'original et le rendu IM-1 côte à côte, joue un extrait de 5 s (image et son) tel que l'IM-1 le jouera, crée le fichier dans `convertis/` et affiche la commande à taper. Le bouton « Avancés » ouvre un volet avec toutes les options des scripts, chacune expliquée en une ligne (`appli/Sources/ConvertCoeur/Options.swift`). Elle peut aussi le copier sur la carte SD (FAT32) avec son lecteur, copie relue et vérifiée, et envoyer un `.asm` par le câble. Construire et lancer : `sh appli/construire.sh --ouvrir` (il faut Xcode, ffmpeg et le `.venv`) ; tests : `swift test --package-path appli` |
| `outils/im1convert.py` | **Moteur de l'appli « IM-1 Convert »** : reste ouvert, reçoit des ordres JSON (analyser, aperçu, convertir, annuler) et appelle `mkimv.py`, `mkfilm.py`, `mkfilm3.py` (le même fichier que dans Irchystem, garder les deux identiques), `mkgif.py`, `mkgfximg.py` et `mkimx.py` ; protocole décrit en tête du fichier, tests : `outils/test_im1convert.py` et `outils/test_im1convert3.py` |
| `outils/mkimv.py` | **Outil Mac : vidéo (.mp4…) → `.IMV`** (256 × 192, 1 bit ou **couleur par case de 8 × 8**, ou 256 × 144 en **16 couleurs par pixel** avec palette programmable et double tampon, son 15 750 Hz) avec ffmpeg ; `exemples/play.asm` = le lecteur, `exemples/PLAY.IMX` = déjà construit (voir « Vidéo et son ») |
| `outils/mkfilm.py`, `exemples/film.asm` (+ `FILM.IMX`), `outils/test_film_emu.py` | **Film 320 × 180 en 65 536 couleurs** pour la carte graphique : `python3 outils/mkfilm.py video.mp4 FILM.IMV`, puis `run film.imx film.imv` ; format décrit en tête de `mkfilm.py` (24 à 30 images/s) ; test du lecteur dans l'émulateur. Ces `.IMV` ne se lisent pas avec `play.imx`, et inversement |
| `outils/mkgif.py`, `outils/mkanim.py`, `outils/anim.asm`, `outils/sdstream.asm`, `exemples/gif.asm` (+ `GIF.IMX`), `outils/test_gif_emu.py` | **GIF animé** (rapport 14) : `mkgif.py` convertit un GIF, ou un extrait de vidéo (`--debut`, `--duree`, `--fps`, 224 images au plus), en `.IMA` (65 536 couleurs jusqu'à 1280 × 720 pour la carte graphique, ou 256 × 144 en 16 couleurs) ; `gif.asm` charge les images en SDRAM puis les boucle en double tampon ; `sdstream.asm` = lecture SD en flux copiée de `play.asm` ; test dans l'émulateur |
| `outils/test_av_prog.py`, `outils/test_play_emu.py` | Registres vidéo/son (émulateur + programme pour le banc Verilog), lecteur vidéo en temps réel dans l'émulateur |
| `outils/sd_fragment.asm` | Le code SD du moniteur (assembleur IM-1), inséré dans `monitor_uart.asm` par le générateur |
| `outils/` | Scripts qui ont produit les moniteurs (`im1asm.py`, `gen_tables.py`, `mk_monitor_uart.py`) et la police (`mkfont.py`). Facultatifs. |

## Lancer les tests

```bash
./run_tests.sh                           # tout, l'un après l'autre (plus d'une heure)
python3 outils/run_tests_par.py -j 8     # la même chose en parallèle : 15 à 50 min selon la machine
python3 outils/run_tests_par.py gfx/run_gfx_tests.sh   # seulement la carte graphique
```

Il faut Icarus Verilog, `python3` avec **numpy** et Pillow, et `mkfs.fat`, `fsck.fat`, `mtools`. Sur Mac : `brew install icarus-verilog dosfstools mtools`, puis `python3 -m venv ~/venv-im1 && ~/venv-im1/bin/pip install numpy pillow` et `export PATH=~/venv-im1/bin:$PATH`. La dernière ligne doit être « Tous les tests passent. ».

Résultat attendu (extrait) :

```
tb_cpu_ref       OK   : tous les tests du CPU passent
tb_gfx_ref       OK   tb_gfx_ref : image 256x192 doublee (512x384 + bordure) decodee, 307200 pixels justes …
tb_audio_ref     OK   tb_audio_ref : I2S 16 bits, BCLK 504 kHz, fs 15 750 Hz, … FIFO (niveau, sous-debit, debordement, vidage), PA_EN
tb_core_av_ref   OK   tb_core_av_ref : le CPU passe en mode graphique …, joue 32 echantillons par l'I2S
tb_sdword_ref    OK   tb_sdword_ref : SD_DATA, 40 x SD_WORD puis SD_WLAST justes ; echange de 16 bits = 66 cycles …
tb_tmds_ref      OK   tb_tmds_ref : 20000 symboles conformes a la norme DVI, decodage correct
tb_uart_ref      OK   tb_uart_ref : 20 octets emis et recus
tb_video_ref     OK   tb_video_ref : image 640x480 decodee, 307200 pixels justes, 525 hsync, vsync en ligne 490
tb_usb_ref       OK   tb_usb_ref : enumeration, CRC du rapport 05, reessais, toggles, evenements, rebranchement
tb_top_ref       OK   tb_top_ref : PLL/CLKDIV/resets, S1, LEDs, 2000 symboles TMDS serialises retrouves
tb_top_health    OK   tb_top_health : 6 LEDs allumees (LED_MODE 4 par defaut) ; WS2812 : 2 trames de 24 bits a 0
tb_leds_sante    OK   tb_leds_sante : LED_MODE 4 : 111111 quand tout va bien, W F030 prend la main, le reset rend l'etat de sante
tb_monitor_uart_ref OK   tb_monitor_uart_ref : console UART (banniere UTF-8, W R H, effacement, LF, coller, LEDs de mise en route)
tb_sd_ref        OK   tb_sd_ref : carte microSD (init SDHC, sauver 2 secteurs, octets sur la carte, recharger, erreurs, reinit)
tb_sd_img_ref    OK   tb_sd_img_ref : image fabriquee par im1sd.py (Mac) -> L -> G affiche Hello, World!
tb_send_ref      OK   tb_send_ref : envoi UART (fenetre de 2 lignes, echo exact, hello et alpha executes)
tb_rainbow_ref   OK   tb_rainbow_ref : arcenciel.asm envoye par UART, couleurs defilantes dans la VRAM, une touche rend la main
test_im1send     OK   test_im1send : protocole sur, perte detectee, lancement, Ctrl-C
tb_system_ref    OK   tb_system_ref : moniteur complet pilote au clavier USB (W R E G D H K C, UART, LEDs, S2, protection, defilement)
```

Un seul banc, à la main (toujours avec `-s` pour choisir le module de tête) :

```bash
iverilog -g2005 -DIM1_SIM -s tb_cpu_ref -o tb_cpu tb_cpu_ref.v im1_ref.v
vvp tb_cpu +trace        # +trace écrit trace_cpu_ref.txt : une ligne par instruction
```

## Comparer avec ta version

- Tous les modules de la référence commencent par **`im1r_`** : tu peux compiler ta version et celle-ci ensemble sans conflit de noms.
- Le CPU respecte **exactement** la microarchitecture du rapport 02 (mêmes états, mêmes ports, 3 cycles par instruction, 5 pour LW). Les chronogrammes des deux CPU doivent donc être identiques cycle par cycle. Ajouts depuis la phase M1 (rapport 08 §3.2) : l'entrée **`d_ready`**, qui vaut 1 en permanence dans le sommet (aucun cycle de plus) et sert aux mémoires lentes à venir (SDRAM). Phase M2 : l'opcode `0xA` exécute `MUL`/`MULHU`/`MULH` (3 cycles) et `DIVU`/`REMU`/`DIV`/`REM` (20 cycles, état supplémentaire `DIV`), sans toucher aux drapeaux. Le banc compte la fin d'une instruction quand le CPU revient en `FETCH` depuis `EXEC`, `WB` **ou `DIV`** : si ton CPU n'a pas de division, ignore les sections T19 à T22 de `tb_cpu_ref.v`.
- Pour passer **ton** CPU dans `tb_cpu_ref.v` : remplace `im1r_cpu` par ton module et adapte les macros en tête du fichier (`DUT_STATE`, `DUT_PC`, `DUT_R(i)`, `DUT_Z`…) aux noms de tes signaux internes. Le banc pilote aussi `d_ready` : sa section C (mémoire lente, zone 0xA000–0xDFFF) demande que ton CPU attende quand `d_ready = 0` ; si tu ne veux pas ce test, relie `d_ready` à 1 et laisse `slow_k = 0`.
- `trace_cpu_ref.txt` (avec `+trace`) donne l'état après chaque instruction des tests dirigés : pratique pour un `diff` avec la trace de ton CPU.

## Mettre la référence sur la carte (Gowin EDA)

1. Nouveau projet, puce **GW2AR-LV18QN88C8/I7, version C**.
2. Ajouter `im1_ref.v`, `im1_ref.cst` et **`im1_ref.sdc`** (sans lui, Gowin invente une horloge et affiche de fausses violations). Module de tête : **`im1r_top`**.
3. Fichiers `.hex` : les paramètres `MONITOR_HEX`, `EXT_HEX` (extension du moniteur, `monitor_ext.hex`, depuis M6) et `FONT_HEX` de `im1r_top` valent `"monitor_ref.hex"`, `"monitor_ext.hex"` et `"font_ref.hex"`. **Gowin ne les trouve pas avec un nom seul** (WARN EX3988) : mets des **chemins absolus**.
4. Après la synthèse, vérifie dans le rapport de ressources que les mémoires sont bien en **BSRAM** (44 blocs sur 46).
5. Vérifie le réglage de la **rPLL** avec l'IP Core Generator (126 MHz à partir de 27 MHz, voir les commentaires de `im1r_top`). La PLL USB n'est plus dans la synthèse.
6. Si Gowin signale une broche « dual-purpose » : *Project → Configuration → Place & Route → Dual-Purpose Pin*.
7. **LED RGB WS2812 de la carte** : elle est pilotée par le port `ws2812` (broche 79, déclarée dans `im1_ref.cst`) ; le module `im1r_ws_off` lui envoie en boucle un pixel noir pour la garder éteinte. La broche 79 vient de projets publics, pas du schéma Sipeed : si la LED reste allumée, vérifie ce numéro dans le schéma.
8. **Après chaque synthèse, vérifie la RAM** : regarde la **date** de `impl/pnr/im1.fs` (elle doit être celle de ta compilation), charge-le, puis lance `exemples/fs_diag15.asm` avec `im1send` : il doit afficher `n=0000` à chaque passe. Un `n` non nul veut dire que la RAM de cette synthèse écrit parfois une case de trop (rapport 08, M5, « écriture fantôme ») ; le correctif `ram_we_q` est dans `im1_ref.v` et `archive/im1_ref_avant_C_M5.v`.

LEDs : paramètre `LED_MODE` de `im1r_top`.
- `4` (**défaut du sommet : état de santé**, 06/12/2026) : **les 6 LEDs allumées = tout fonctionne**. Une LED éteinte désigne le maillon qui manque : LED 0 = PLL vidéo verrouillée, LED 1 = PLL USB verrouillée, LED 2 = CPU en marche (sorti du reset, pas en HALT), LED 3 = SDRAM initialisée, LED 4 = le moniteur a écrit dans la VRAM (bannière affichée), LED 5 = clavier USB énuméré (clavier branché). Dès qu'un programme écrit dans `LEDS` (`W F030 003F`, ou un programme), les LEDs lui appartiennent jusqu'au prochain reset (S1). Tests : `tb_top_health` (sommet par défaut : 6 LEDs allumées) et `tb_leds_sante` (cœur : `W F030` prend la main, le reset rend l'état de santé).
- `0` : les 6 LEDs suivent seulement le registre `LEDS` (0xF030) ; éteintes tant qu'aucun programme n'y écrit.
- `1` (débogage) : LED 0-3 = étape USB (0 à 8), LED 4 = une erreur USB a eu lieu, LED 5 = CPU en HALT.

- `3` (**diagnostic du clavier USB**, de la PLL jusqu'à l'énumération ; chaque LED reste allumée une fois l'étape atteinte, même brièvement) : LED 0 = PLL USB verrouillée, LED 1 = clavier vu (ligne à l'état J), LED 2 = J stable pendant 100 ms (le reset du bus commence), LED 3 = reset du bus terminé, LED 4 = clavier **énuméré** (prêt), LED 5 = la ligne a **quitté** l'état J pendant l'attente de connexion (parasites ou mauvais contact). La première LED qui manque dans l'ordre 0 → 4 indique où la chaîne casse. Tests : `tb_top_kbd` (sommet complet + faux clavier) et `tb_top_noise` (idem avec des parasites sur D+). La détection de connexion filtre la ligne (impulsions de moins de 0,67 µs ignorées, tolérance de 20 % de millisecondes « bruitées »).
- `2` (**mise en route de la carte**, indépendant du moniteur) : LED 0 = PLL vidéo verrouillée, LED 1 = PLL USB verrouillée, LED 2 = CPU sorti de reset, LED 3 = **clignote** (~0,7 s) donc l'horloge du CPU vit, LED 4 = CPU en HALT, LED 5 = le CPU a écrit au moins une fois dans la VRAM (la bannière est partie).

**S1 = reset** (CPU, E/S, USB ; l'image HDMI reste stable). **S2** se lit dans `BUTTONS` (0xF031, bit 1).

Le CPU ne dépend que de la PLL vidéo : si la PLL USB n'accroche pas, le moniteur démarre quand même (seul le clavier USB manque).

## Tester sans clavier USB : la console série

`monitor_uart.hex` (à mettre dans `MONITOR_HEX`) est le moniteur de référence **plus** une console sur l'UART du port USB-C de la carte (115 200 bauds, 8N1, sans contrôle de flux) :

- tout ce qui s'écrit à l'écran part **aussi** sur le port série (Latin-1 converti en UTF-8, CR → CR LF, effacement propre) ;
- tout ce que tu tapes dans le terminal est lu **comme une touche** (LF ignoré, la touche ⌫ du terminal efface) ;
- l'écran et le clavier USB marchent toujours en parallèle.

Sur le Mac (**dans cet ordre**) :

```bash
ls /dev/cu.usb*
stty -f /dev/cu.usbserial-XXXX 115200 cs8 -parenb -cstopb raw -echo
screen /dev/cu.usbserial-XXXX 115200
```

Le `stty ... raw -echo` est **indispensable** : sans lui, le Mac renvoie à la carte tout ce qu'il reçoit (écho du port série), le moniteur le ré-affiche et le ré-émet, et ça boucle : la ligne de saisie se remplit de caractères bizarres. La carte expose deux ports : essaie l'autre si rien ne s'affiche. Quitter `screen` : Ctrl-A puis K. Appuie sur S1 pour revoir la bannière. Les octets reçus passent par une FIFO de 16 : tu peux **coller** une commande.

`monitor_ref.hex` reste le moniteur fidèle au rapport 06 (sans UART) ; c'est celui des tests `tb_system_ref`.

## Carte microSD (stockage permanent, secteurs bruts)

Le moniteur de mise en route sait lire et écrire la carte microSD de la Tang Nano 20K : c'est le « disque » de l'IM-1, il garde tes programmes et tes textes quand on éteint.

**Format.** Deux façons d'utiliser la carte :
- **Système de fichiers FAT32** (recommandé, lisible par le Mac) : voir la section suivante. Les commandes `FS LS CAT RM RUN` et l'éditeur `vi` l'utilisent.
- **Secteurs bruts** (commandes `s` et `l` ci-dessous) : 1 secteur = 512 octets = **256 mots**, octet haut d'abord (c'est l'ordre d'un `hexdump` du Mac). Le secteur *n* commence à l'octet *n* × 512. ⚠️ **Sur une carte FAT32, `s` écrase le système de fichiers** (le secteur 0 est le MBR ou le secteur de boot) : réserve `s`/`l` à une carte dédiée aux secteurs bruts.

Carte **SDHC / SDXC** seulement (plus de 2 Go).

| Commande du moniteur | Effet |
|---|---|
| `i` | (ré)initialise la carte ; affiche `OK` ou `SD erreur 000n` |
| `s n aaaa [c]` | **sauve** *c* secteurs (1 par défaut) de la RAM `aaaa` vers la carte, à partir du secteur *n* |
| `l n aaaa [c]` | **charge** *c* secteurs de la carte, à partir du secteur *n*, vers la RAM `aaaa` |

*n*, `aaaa`, *c* sont en hexa. La carte est initialisée automatiquement à la 1re commande `s` ou `l`. Un secteur = 0x100 adresses : `s 5 1100 2` sauve 0x1100–0x12FF dans les secteurs 5 et 6. L'écriture en 0x0000–0x0EFF reste ignorée (moniteur protégé).

Message d'erreur **`SD erreur nnrr`** (hexa). À l'initialisation, `nn` = l'étape qui échoue et `rr` = la **dernière réponse de la carte** (`FF` = silence complet) :

| Code | Sens |
|---|---|
| `01rr` | pas de réponse correcte à CMD0 : carte absente / mal enfoncée / broches fausses (`01FF` = silence) |
| `02rr` | CMD8 refusée : carte SD v1 trop ancienne (ou réponse bizarre) |
| `03rr` | ACMD41 : la carte ne finit pas son démarrage (`0301` = elle reste « en démarrage » ; essaie `i` une 2e fois, ou une autre carte) |
| `04rr` | carte non SDHC/SDXC (ou CMD58 refusée) |
| `0005` `0006` | lecture : CMD17 refusée / jeton de données absent |
| `0007` `0008` `0009` | écriture : CMD24 refusée / données refusées / carte occupée trop longtemps |

**Registres d'E/S ajoutés** (domaine CPU) : `0xF050 SD_CTRL` (L/É : [0] carte sélectionnée, [1] vitesse rapide), `0xF051 SD_DATA` (écrire = envoyer un octet, lire = dernier octet reçu), `0xF052 SD_STATUS` (L : [0] échange en cours). Depuis le rapport 09 : `0xF053 SD_WORD` et `0xF055 SD_WLAST` (lecture par mots de 16 bits, voir « Vidéo et son »). Le matériel ne fait que 8 bits à la fois en SPI (mode 0) : 394 kHz pour l'initialisation, 6,3 MHz ensuite. Tout le protocole SD est en assembleur dans le moniteur (`outils/sd_fragment.asm`).

**Broches** (`im1_ref.cst`) : `sd_clk` 83, `sd_cmd` 82 (MOSI), `sd_dat0` 84 (MISO), `sd_dat3` 81 (CS). **À confirmer au premier essai** : relevées dans le brochage d'un projet public pour cette carte, pas dans le schéma officiel. Si `i` répond `SD erreur 01FF` avec une carte bien enfoncée, c'est la première chose à revérifier.

### Depuis le Mac : `outils/im1sd.py`

```bash
diskutil list                                   # repère la carte : /dev/diskN  (JAMAIS le disque interne)
diskutil unmountDisk /dev/diskN
sudo python3 outils/im1sd.py put /dev/rdiskN 3 exemples/hello.asm   # assemble et écrit au secteur 3
python3 outils/im1sd.py get /dev/rdiskN 3 1                          # relit (sudo si besoin)
```
Puis sur l'IM-1 : `l 3 1100` puis `g 1100`. Sans carte, on s'entraîne sur un fichier image : `python3 outils/im1sd.py put build/sd.img 3 exemples/hello.asm`. `put` d'un fichier qui n'est pas `.asm` (ou `.asm` avec `--raw`) écrit les octets tels quels : c'est la voie pour stocker du texte (futur éditeur).

## Système de fichiers FAT32 et éditeur `vi`

### Préparer la carte (une fois, sur le Mac)

```
diskutil list                                              # repère la carte : /dev/diskN (JAMAIS le disque interne)
diskutil eraseDisk FAT32 IM1 MBRFormat /dev/diskN          # formate en FAT32 (table MBR)
```

Ensuite la carte se comporte comme une clé USB : tu y glisses tes fichiers avec le Finder. Le moniteur la lit, l'écrit, et le Mac la relit sans problème.

### Commandes du moniteur

| Commande | Effet |
|---|---|
| `fs` | (re)monte le système de fichiers : `OK` ou un code d'erreur. Fait automatiquement par les autres commandes |
| `ls` | liste le dossier racine : `NOM.EXT  taille` (ou `<DIR>`) |
| `cat nom` | affiche un fichier texte |
| `rm nom` | supprime un fichier |
| `run nom.imx [arguments]` | charge un programme `.IMX` en RAM et l'exécute ; le reste de la ligne reste dans le tampon de saisie (`0x0F10`), c'est ainsi que l'éditeur reçoit le nom du fichier |

Limites : dossier **racine seulement**, noms **8.3** (majuscules/minuscules indifférentes ; un fichier à nom long reste accessible par son alias 8.3 affiché par `ls`, par exemple `LONGNA~1.TXT`). Erreurs : `1001` pas de FAT32, `1002` fichier introuvable, `1003` nom invalide, `1004` dossier plein, `1005` carte pleine, `1006` fichier trop gros pour la mémoire, `1007` structure incohérente, `1008` c'est un dossier ; `SD erreur nnnn` = erreur de carte (voir plus haut). Les deux copies de la FAT sont tenues à jour ; `fsck.fat` ne trouve rien à redire sur la carte après écriture. La date des fichiers créés est une constante (pas d'horloge).

### Édition de la ligne de commande (flèches, historique)

La ligne saisie au prompt (`>`) et par la routine `readline` (appel `0x14`) s'édite comme dans un vrai terminal. Ça marche **au clavier USB** et **depuis le terminal série** (les flèches du Mac envoient `ESC [ A..D`).

| Touche | Terminal (équivalent) | Effet |
|---|---|---|
| ← / → | Ctrl-B / Ctrl-F | déplace le curseur dans la ligne (le texte tapé s'**insère** à cet endroit) |
| Début / Fin | Ctrl-A / Ctrl-E | curseur au début / à la fin de la ligne |
| Retour arrière | | efface le caractère avant le curseur (n'importe où dans la ligne) |
| Suppr | Ctrl-D | efface le caractère sous le curseur |
| ↑ / ↓ | Ctrl-P / Ctrl-N | rappelle les **4 dernières lignes** (↓ jusqu'à la ligne vide) ; on peut les modifier avant Entrée |

Limites : l'historique garde les lignes de **31 caractères au plus** (les plus longues et les lignes vides ne sont pas mémorisées) ; une ligne fait 79 caractères au maximum ; la touche Échap seule est ignorée.

Où est le code (zone protégée du moniteur, `0x0000`–`0x0EFF`, presque pleine) : les tables du clavier sont **compactées** (2 caractères par mot, `0x0E9A`–`0x0EFF`), la fin de l'éditeur est dans la page `0x0F60`–`0x0FFF`, l'historique est en RAM haute (`0x7E00`–`0x7E7F`, 4 × 32 mots), et les variables du système de fichiers ont déménagé en `0x7EA0`–`0x7EFB` (la pile garde `0x7F00`–`0x7FFF`). Un programme ne doit donc pas utiliser `0x7E00`–`0x7EFF`.

### Programmes `.IMX`

Un `.IMX` = le mot d'adresse de chargement (≥ `0x1000`, qui est aussi l'adresse de lancement), puis les mots du programme, **octet haut d'abord**. Le programme se termine par `RET` et le moniteur reprend la main. Pour en fabriquer un à partir d'un `.asm` (un seul bloc `.org`, les macros de `outils/asmpp.py` sont acceptées) :

```
python3 outils/mkimx.py exemples/vi.asm         # écrit exemples/vi.imx
```

Copie-le sur la carte avec le Finder (le nom doit finir par `.IMX`). `exemples/VI.IMX` est déjà construit.

### Le fichier depuis un programme : API `0x15`

`LLI R5, 0x15` puis `JALR R7, R5, 0` (R5 est détruit ; le moniteur garde R4 et R5 « callee-saved » mais **R4 est un argument ici**, à restaurer après l'appel). `R1` = opération :

| R1 | Opération | Arguments | Retour |
|---|---|---|---|
| 0 | monter | — | R1 = 0 ou code d'erreur |
| 1 | choisir le nom | R2 = adresse d'une chaîne terminée par 0 (1 caractère par mot) | R1 |
| 2 | taille | — | R2 = taille basse, R3 = taille haute |
| 3 | lire | R2 = destination, R3 = 0 mots packés / 1 caractères (CR supprimés), R4 = fin exclue | R1, R2 = mots écrits |
| 4 | écrire (crée ou remplace) | R2 = source (1 caractère par mot), R4 = nombre d'octets | R1 |
| 5 | supprimer | — | R1 |
| 6 | ouvrir en lecture (flux) | nom choisi par l'op 1 | R1 |
| 7 | lire la suite | R2 = destination, R3 = 0 mots packés / 1 caractères (CR supprimés), R4 = nombre max de mots | R1, R2 = mots lus (0 = fin) |
| 8 | créer en écriture (flux) ; remplace le fichier du même nom | nom choisi par l'op 1 | R1 |
| 9 | ajouter à la fin | R2 = source, R3 = 0 (2 octets par mot) / 1 (1 octet par mot), R4 = nombre d'**octets** | R1 |
| 10 | fermer le flux d'écriture | — | R1 |

**Fichiers en flux (ops 6 à 10, extension `0x9000`)** : pour les fichiers trop gros pour la RAM (on les passe par morceaux, par exemple via la SDRAM). Un flux de lecture et un flux d'écriture peuvent être ouverts **en même temps** (copie). Op 7, 9 ou 10 sans ouverture réussie : `E_STATE` = `0x1009`. Entre l'op 8 et l'op 10, **n'utilise pas** les ops 4 et 5. Exemple de copie : `outils/test_stream_emu.py` (programme `COPY_ASM`).

### Commandes `BK` et `MT` (SDRAM, extension `0x9000`)

| Commande | Rôle |
|---|---|
| `bk` | affiche `BANK0=xxxx BANK1=xxxx` |
| `bk a [b]` | change `BANK0` (et `BANK1`) ; valeurs hexa de `0` à `1FF`, sinon `?` |
| `mt [n] [s]` | teste *n* banques de la SDRAM (hexa, défaut `200` = 8 Mo), pause de *s* secondes (défaut 10) entre l'écriture et la relecture ; `MT : OK` ou `MT : ECHEC, erreurs : n`. **Détruit** la SDRAM. `mt 8 0` est rapide |

Elles ne sont **pas** dans l'aide (`?`) : la zone du moniteur n'a plus de place. Majuscules ou minuscules, comme les autres commandes.

Les tampons de secteur du moniteur sont en `0x7C00`–`0x7DFF` : un programme ne doit pas s'y installer.

### Exemple : le cube qui tourne (`exemples/cube.asm`)

Port de ton `assembly_3d_mac/asm/cube.asm` (x86-64, flottants, image PPM) vers l'IM-1. Lancement : `run cube.imx` (copie `exemples/CUBE.IMX` sur la carte) ou `python3 outils/im1send.py exemples/cube.asm` ; une touche = fin. Ce qui change par rapport à l'original :

| Original (x86-64) | IM-1 |
|---|---|
| nombres flottants, `fsincos` | virgule fixe : coordonnées entières (cube de −64 à +64), sinus/cosinus en Q8 (256 = 1,0) lus dans une table de 256 entrées |
| `divss` (perspective) | pas de division sur l'IM-1 : table `rtab` de 1/z, calculée par `outils/gen_cube.py` |
| `mulss` | pas de multiplication non plus : sous-programme `mul` (décalages et additions) |
| image PPM de 256 × 256 pixels sur stdout | écran **texte** 80 × 30 : arêtes tracées case par case (Bresenham, comme l'original) avec `- \| / \` selon la pente ; une case fait 8 × 16 pixels donc x compte double |
| rotation autour de Y seulement | pareil, **plus** une inclinaison fixe autour de X (`TILT`, mets 0 pour l'original) |
| une image écrite en entier | tampon en RAM, puis seules les cases qui changent sont recopiées dans la VRAM (pas de scintillement) |
| (rien) | **le terminal série reçoit la même image** en séquences ANSI (vert sur noir, curseur caché, écran remis en état à la fin) |

Le calcul d'une image prend environ 7 ms ; le programme attend jusqu'à 40 ms (`FRAME`) : 25 images par seconde. `exemples/cube.asm` est **généré** : modifie `outils/cube_template.asm` (code) ou `outils/gen_cube.py` (taille, inclinaison, distance), puis `python3 outils/gen_cube.py && python3 outils/mkimx.py exemples/cube.asm`. Test : `python3 outils/test_cube_emu.py` compare l'image affichée, case par case, à un modèle Python de la même arithmétique. **Terminal :** à 115 200 bauds le lien ne passe qu'environ 11 Ko/s ; le programme prend un cliché de l'image, n'envoie que les cases qui ont changé (déplacements relatifs quand c'est plus court) pendant le temps d'attente de chaque image, puis reprend un cliché : le terminal se rafraîchit environ 13 fois par seconde pendant que l'HDMI reste à 25 images/s. Même réglage de terminal que pour l'éditeur (`stty ... raw -echo` puis `screen`, fenêtre de 80 × 30 au moins).

### Le cube piloté au clavier (`exemples/cube_mv.asm`)

Port de ton `cube_mv.asm` (x86-64 **Linux** : flottants, `read`/`ioctl`/`fcntl` sur `/dev/tty`, image sur stdout). Il ne peut pas aller sur la carte tel quel (l'IM-1 n'a ni Linux, ni appels système, ni flottants) : il est refait avec la même technique que `cube.asm`. Lancement : `run cube_mv.imx` (copie `exemples/CUBE_MV.IMX` sur la carte, ou `python3 outils/im1send.py exemples/cube_mv.asm --sd CUBE_MV.IMX`).

| Original (Linux) | Sur l'IM-1 |
|---|---|
| `speed_x/y/z`, `angle_x/y/z` en flottants (radians) | entiers 16 bits : **65536 = un tour** ; l'angle déborde tout seul = « modulo un tour » gratuit |
| `speed *= 0.98` à chaque image | `v - v/64 - v/256` (≈ 0,98 v) ; la vitesse est remise à 0 sous 16 pour que le cube s'arrête vraiment |
| `+= 0.005` par touche, `speed_y = 0.02` au départ | `INC = 120` et `SPY0 = 500` (mêmes rapports, en 1/65536 de tour) ; vitesse bornée à ±4000 |
| rotations Z → Y → X | idem (3 rotations par sommet, `mul` par décalages) |
| `termios` / `/dev/tty` non bloquant | on lit directement le clavier USB (code HID) **et** l'UART du terminal (flèches = `ESC [ A..D`) |

| Touche | Effet |
|---|---|
| flèche haut / bas | vitesse autour de X + / − |
| flèche droite / gauche | vitesse autour de Y + / − |
| `w` / `s` (ou PgUp / PgDn sur le clavier USB) | vitesse autour de Z + / − |
| espace | arrête les rotations |
| `r` | remet angles et vitesses à zéro |
| `q`, Échap ou Entrée | quitte (l'original n'avait pas de sortie) |

La 30e ligne de l'écran affiche l'aide ; le cube occupe les 29 premières. Fichier **généré** par `outils/gen_cube.py` à partir de `outils/cube_mv_template.asm`. Test : `python3 outils/test_cube_mv_emu.py` (20 images comparées case par case à un modèle Python, touches UART et USB, terminal, retour au moniteur).

### L'éditeur : `run vi.imx notes.txt`

Éditeur modal « façon vim », affiché **sur l'écran HDMI et sur le terminal série** (séquences ANSI : `screen` du Mac suffit, les flèches du Mac fonctionnent). Il part en mode **NORMAL** ; la dernière ligne est la barre d'état (nom, `[+]` si modifié, message, `ligne,colonne`).

| Touches (mode normal) | Effet |
|---|---|
| `h j k l` ou flèches | gauche, bas, haut, droite (un nombre devant répète : `5j`) |
| `0` `$` | début / fin de ligne |
| `w` `b` | mot suivant / précédent |
| `gg` `G` `12G` | première ligne / dernière / ligne 12 |
| `x` `3x` | efface le caractère (les caractères) sous le curseur |
| `D` | efface jusqu'à la fin de ligne |
| `dd` `3dd` | efface la ligne (les lignes) |
| `yy` `p` `P` | copie la ligne, colle après / avant |
| `r` + caractère | remplace le caractère sous le curseur |
| `i` `a` `I` `A` `o` `O` | passe en INSERTION (avant, après, début de ligne, fin de ligne, nouvelle ligne dessous / dessus) |
| `:` | ligne de commande |

En INSERTION : texte normal, Entrée, Retour arrière, Tab (jusqu'au multiple de 4), flèches ; **Échap** revient en mode normal. Lignes de commande : `:w` sauve, `:w autre.txt` sauve sous un autre nom, `:q` quitte (refusé si modifié), `:q!` quitte sans sauver, `:wq` et `:x` sauvent et quittent. Un fichier qui n'existe pas est créé à la sauvegarde.

Limites : **pas d'annulation** (`u`), pas de recherche, un seul fichier à la fois ; texte de 22 000 caractères environ (la mémoire disponible), les lignes plus longues que l'écran défilent horizontalement ; ASCII / Latin-1 seulement (un accent tapé dans le terminal UTF-8 arrive en 2 octets) ; `dd` avec un nombre ne garde que la dernière ligne dans le presse-papiers ; si le fichier est trop gros pour la mémoire l'éditeur s'ouvre en **lecture seule** (`:w` refusé) pour ne rien abîmer. Il redessine seulement les cases qui changent, et saute le dessin tant qu'une touche attend : un collage rapide dans le terminal passe sans problème.

## Vidéo et son : `run play.imx badapple.imv` (rapport 09)

Le détail (choix, chronogrammes, budget en cycles, format) est dans `rapports/09_video_son.md`.

**Matériel ajouté** (`im1_ref.v`) : un **mode graphique 256 × 192, 1 bit par pixel**, qui réutilise la VRAM (3 072 mots = exactement l'image, aucun bloc BSRAM en plus), pixels doublés et centrés (bordure de la couleur du fond) ; un **émetteur I2S** vers l'ampli MAX98357A de la carte, avec une FIFO de 1 024 mots (1 bloc BSRAM), fs = **15 750 Hz** (25,2 MHz ÷ 1 600).

| Adresse | Nom | Rôle |
|---|---|---|
| `0xF012` | `VID_MODE` | [0] 1 = graphique (mot k = ligne k/16, bit 15 = pixel de gauche) |
| `0xF013` | `VID_COLORS` | [7:4] fond (et bordure), [3:0] encre ; reset `0x0F` |
| `0xF014` | `VID_FRAME` | +1 au début de chaque blanking vertical (60 Hz) |
| `0xF070` | `AUD_CTRL` | [0] PLAY, [1] AMP (broche PA_EN), [6:4] volume (÷2 par pas), [7] écrire 1 = vider la FIFO |
| `0xF071` | `AUD_DATA` | écrire = 2 échantillons 8 bits non signés (`0x80` = silence), octet haut d'abord |
| `0xF072` | `AUD_STAT` | [10:0] mots dans la FIFO, [14] débordement, [15] sous-débit (remis à 0 à la lecture) |
| `0xF053` | `SD_WORD` | carte SD par **mots** : écrire = lancer un échange de 16 bits ; lire = le dernier mot reçu **et** lancer le suivant (attendre `SD_STATUS` = 0 avant de lire) |
| `0xF055` | `SD_WLAST` | le dernier mot reçu, sans rien relancer |

**Broches du son** (`im1_ref.cst`) : `hp_bck` 56, `hp_ws` 55, `hp_din` 54, `pa_en` 51 — relevées dans un projet public, **à confirmer** au premier essai.

**Sur le Mac** : il faut ffmpeg (`brew install ffmpeg`), numpy, et Pillow pour les GIF et les images. Les deux derniers vont dans le `.venv` du projet : `.venv/bin/python -m pip install numpy pillow`, puis `source .venv/bin/activate` avant de lancer les outils.

```bash
python3 outils/mkimv.py ~/Downloads/badapple.mp4 BADAPPLE.IMV --verifier
```

Bad Apple (3 min 39, 30 img/s) donne un `.IMV` de 14,4 Mo. Options : `--debut 30 --duree 10` (extrait), `--seuil 100`, `--tramage` (niveaux de gris), `--sans-son`, `--fps 15`. Copie `BADAPPLE.IMV` et `exemples/PLAY.IMX` sur la carte FAT32 avec le Finder.

**Sur l'IM-1** : `run play.imx badapple.imv`. Une touche arrête. À la fin, un bilan : `badapple.imv : 6572 images, 0 en retard, 0 coupure(s) du son`. Le lecteur lit le fichier en flux (`CMD18`, par mots avec `SD_WORD`), se cale sur `VID_FRAME` (2 balayages par image à 30 img/s) et garde toujours une image de son d'avance dans la FIFO.

**Premier essai, dans cet ordre** : `w f070 3` puis quelques `w f071 c040` → un petit bruit dans le haut-parleur ; `w f012 1` → l'écran devient des points (le texte vu comme une image), `w f012 0` pour revenir ; puis un extrait de 5 s ; puis le film.

**Si le son est sale** : `exemples/tone.asm` joue une note pure de 492 Hz (une touche = arrêt) sans carte SD ni vidéo : `python3 outils/im1send.py exemples/tone.asm`. Note propre = broches et ampli bons, le défaut vient alors du film (carte SD, 8 bits) ; note sale = défaut dans la sortie audio. Test : `python3 outils/test_tone_emu.py`.

**16 couleurs** (rapport 11) : `python3 outils/mkimv.py video.mp4 FILM.IMV --couleur-case` donne 2 couleurs par case de 8 × 8 pixels (mémoire d'attributs `0x8C00`–`0x8D7F`, `VID_MODE` bit 1). Il faut resynthétiser `im1_ref.v` et recopier `PLAY.IMX`. Tests : `tb_gfx_attr_ref`, `tb_core_attr_ref`, `outils/test_play_emu.py`.

**16 couleurs par pixel** (rapport 12, version 2 du 7 décembre) : `python3 outils/mkimv.py video.mp4 FILM.IMV --couleur-pixel` : image 256 × 144, 4 bits par pixel **en SDRAM** (`VID_MODE` bit 2 ; banques 504–507 ; `FB_SHOW` `0xF015` choisit entre 2 images sans déchirure). 1 seul bloc BSRAM de plus (≈ 41/46), environ 20 % du temps de la SDRAM ; le CPU perd moins d'un cycle en moyenne par accès SDRAM. Il faut resynthétiser `im1_ref.v` et recopier `PLAY.IMX`. Tests : `tb_gfx_fb4_ref`, `tb_core_fb4_ref` (`tb_fb4_sys.v`, ≈ 4 min), `outils/test_play_emu.py`.

**Palette programmable et double tampon** (rapport 12, version 3) : `python3 outils/mkimv.py video.mp4 FILM.IMV --couleur-pixel --palette-auto --double-tampon`. `--palette-auto` choisit les 16 couleurs d'après la vidéo (k-moyennes) ; elles vont dans la palette matérielle (`PAL_ADDR` `0xF016`, `PAL_DATA` `0xF017`, `VID_MODE` bit 3). `--double-tampon` dessine chaque image dans l'image SDRAM cachée puis bascule avec `FB_SHOW` : plus de course avec le balayage, budget de 5 500 mots par image au lieu de 2 800 (`--budget`). Les anciens films restent lisibles. `--palette 000,00A,…` impose 16 couleurs, par exemple celles que `--palette-auto` a affichées pour le film entier : un extrait a alors les mêmes couleurs. Il faut resynthétiser `im1_ref.v` et recopier `PLAY.IMX`. Tests : `tb_gfx_fb4_ref` (étendu), `tb_core_pal_ref`, `outils/test_play_emu.py`.

Test : `python3 outils/test_play_emu.py` (vidéo de synthèse, ≈ 1 min) ou `python3 outils/test_play_emu.py BADAPPLE.IMV` (le film entier, ≈ 6 min). Le convertisseur lui-même (mémoire, progression, annulation, palette) : `python3 outils/test_mkimv.py`.

## GIF animé : `run gif.imx femme.ima` (rapport 14)

**Avec la carte graphique : 65 536 couleurs, jusqu'à 1280 × 720.** C'est le choix par défaut de `mkgif.py` et de l'appli (`--definition auto` : la plus fine qui tient en mémoire entre `1280`, `640` et `320`). `--definition 16` donne l'ancien format, 256 × 144 en 16 couleurs, sans carte graphique : les durées de chargement et la taille citées plus bas parlent de lui. Le même `GIF.IMX` lit les deux, mais il faut recopier le nouveau sur la carte SD. Format : `outils/mkanim.py`, lecteur : `outils/anim.asm`, test : `python3 outils/test_anim_emu.py`. **Essayé sur la vraie IM-1 le 26 décembre 2026 : `FEMME.IMA` en 1280 × 720 marche** ; 640 × 360 et 320 × 180 : émulateur seulement.

Le détail (format `.IMA`, fonctionnement du lecteur, tests, étape suivante) est dans `rapports/14_gif.md`.

**Sur le Mac** :

```bash
python3 outils/mkgif.py ~/Downloads/FemmeSoule_Standby_C07.gif FEMME.IMA --apercu planche.png --verifier
python3 outils/mkgif.py film.mp4 FILM.IMA --cadrage entier --fond 0,0,0 --debut 12 --duree 5 --fps 15   # extrait de vidéo, sans son
```

Options : `--cadrage zoom|entier`, `--definition`, `--marge`, `--reduction`, `--fond R,V,B` ; pour une vidéo : `--debut`, `--duree`, `--fps` (1 à 30). Une animation a 224 images au plus (14,9 s à 15 images/s). Copie `FEMME.IMA` et `exemples/GIF.IMX` sur la carte FAT32.

**Sur l'IM-1** : `run gif.imx femme.ima`. Les 24 images sont chargées une fois en SDRAM (≈ 0,8 s) puis jouées en boucle, durées du GIF respectées (60 balayages = 1 s par tour). Une touche arrête ; le bilan indique le nombre de tours et d'images en retard (doit être 0). Aucune resynthèse nécessaire. Test : `python3 outils/test_gif_emu.py`. **Pas encore essayé sur la carte.** **Commande `gif nom.ima`** : équivaut à `run gif.imx nom.ima` (relais dans la ROM d'extension `0x9000` ; `GIF.IMX` reste sur la carte). Il faut resynthétiser dans Gowin (les `.hex` ont changé, pas le Verilog). **Ne pas mettre le lecteur dans la ROM** : au-delà de 2 048 mots, la ROM passe de 4 à 8 BSRAM et le placement échoue (rapport 14 §5). `GIF_CMD=1 python3 outils/test_gif_emu.py` teste la commande dans l'émulateur.

## Carte E/S : la 2e Tang Nano 20K (rapport 15, étapes 1 à 8)

La carte CPU parle à une **carte d'entrées/sorties** par un bus partagé de 8 bits (13 fils + masses, même numéro de broche des deux côtés). Les registres `0xF0xx` choisis par le paramètre `REMOTE_MASK` de `im1r_top` sont sur la carte E/S ; le CPU attend sa réponse (pont `im1r_bridge`), les programmes ne voient pas la différence.

- **Étape 1** (validée sur les cartes) : `REMOTE_MASK = 16'h0208` → LEDs et boutons (`0xF030`, `0xF031`) de la **carte E/S**, registres de test `0xF090`–`0xF093` ; `LINK_STAT` (`0xF0F0`, local) : [0] carte prête, [1] un accès a dépassé le délai.
- **Étape 2** (validée sur les cartes) : `REMOTE_MASK = 16'h0218` → l'**UART** (`0xF040`, `0xF041`) est sur la carte E/S : **le câble USB-C de la carte E/S est le port série du Mac** (`im1send.py` le cherche tout seul, même avec plusieurs cartes branchées ; ferme `screen` avant ; au besoin `-p /dev/cu.usbserial-…1`). Rapport 15, §14. Pour revenir à l'UART sur la carte CPU : `REMOTE_MASK = 16'h0208` dans `im1r_top`.
- **Étape 3** (validée sur les cartes le 12/12/2026) : `REMOTE_MASK = 16'h0219`, `REMOTE_SAFE = 16'h0011` → le **clavier USB** (`0xF000`–`0xF002`) est sur la carte E/S : le connecteur USB-A passe sur ses broches **41 / 42** (D+ / D−). Mêmes registres, mêmes bits : le moniteur et les programmes ne changent pas. LED 4 de la carte E/S = clavier énuméré (en cas de panne : `LED_MODE = 3` dans `im1es_top` montre les étapes de l'énumération, §15.5). Rapport 15, §15 (câblage, mise en route, retour en arrière : `REMOTE_MASK = 16'h0218` / `REMOTE_SAFE = 16'h0010`). Simulé (`tb_kbd_*`) et **validé sur les cartes le 12/12/2026** (on tape au clavier) ; VBUS du clavier pris sur le 5 V de la carte CPU, la broche 5 V de la carte E/S ne sortant rien (rapport 15, §15.7).
- **Étape 4** (validée sur les cartes le 12/12/2026) : `REMOTE_MASK = 16'h0299`, `REMOTE_SAFE = 16'h0091` → le **son** (`0xF070`–`0xF072` : FIFO de 1 024 mots, émetteur I2S, ampli) est sur la carte E/S ; **le haut-parleur passe sur la carte E/S**. Mêmes registres, mêmes bits ; le module est celui de la carte CPU (`es/audio_es.v`, généré par `outils/mk_es_audio.py`) et il tourne sur l'horloge du bus : le son reste verrouillé sur l'image. La carte CPU n'a plus ni FIFO du son ni hôte USB actif (`REMOTE_MASK[7]` et `[0]`). Rapport 15, §16 (mise en route, retour en arrière : `REMOTE_MASK = 16'h0219` / `REMOTE_SAFE = 16'h0011`). Simulé (`tb_aud_*` : 1 400 mots de flux continu sans un trou, trames à 1 600 cycles exactement), **validé sur les cartes le 12/12/2026** (Bad Apple, image et son).
- **Étape 5** : `REMOTE_MASK = 16'h0399`, `REMOTE_SAFE = 16'h0191` → **deux ports USB** sur la carte E/S (port 1 broches 41 / 42, **port 2 broches 72 / 71**), **low-speed et full-speed**, n'importe quel appareil sur n'importe quel port ; nouveau registre **`USB_PORTS` (`0xF080`)** (octet bas = port 1, octet haut = port 2 : connecté, full-speed, type clavier / clé / non géré, prêt). Hôte `es/usb_host_es.v`, PLL de la carte E/S à **48 MHz** (quartz 27 MHz ÷ 9 × 16). Un seul clavier et une seule clé pour les deux ports (port 1 prioritaire). Rapport 15, §17 (câblage du 2e connecteur, mise en route, retour en arrière : `REMOTE_MASK = 16'h0299` / `REMOTE_SAFE = 16'h0091`). Simulé (`tb_usb5_*`) ; **validé sur les cartes le 13/12/2026 sur le port 1** (clavier low-speed `USB_PORTS = 0015`, clé full-speed `001B`) ; port 2 à essayer.
- **Étape 6** : **lecture de secteurs d'une clé USB** par la carte E/S, sans changer la carte CPU (`REMOTE_MASK = 16'h0399`, `REMOTE_SAFE = 16'h0191` comme à l'étape 5). Nouveaux registres `DSK_STAT` (`0xF081`), `DSK_CMD` (`0xF082`, 1 = lire ; 2 = écrire, **pas encore géré** : erreur `0x20`), `DSK_LBA_LO/HI` (`0xF083`/`84`), `DSK_DATA` (`0xF085`, pointeur qui avance tout seul), `DSK_PTR` (`0xF086`), `DSK_SIZE_LO/HI` (`0xF087`/`88`), `DSK_ERR` (`0xF089`), `DSK_DBG` (`0xF08A`). Moteur BOT / SCSI `im1es_ubot` dans `es/usb_host_es.v` (`TEST UNIT READY`, `REQUEST SENSE`, `READ CAPACITY`, `READ(10)`), tampon d'un secteur (256 mots). Rapport 15, §18 (registres, codes d'erreur, mise en route par le moniteur, retour en arrière). Simulé (`tb_usb6u_*`, `tb_usb6_*`) ; **à essayer sur les cartes** : clé dans le port 1, commandes par l'UART (`R F081`, `W F082 0001`, `R F085`…).
- **Étape 7** : **lire la FAT32 d'une clé USB et la copier sur la SD**, sans rien changer aux cartes (pas de resynthèse). C'est un **programme** de la carte CPU : `run usb.imx` (ou `python3 outils/im1send.py exemples/usb.asm`), puis `ls` (racine de la clé), `cp /usb/NOM.EXT /sd/NOM.EXT` (copie + relecture de contrôle), `q`. Lecture seule côté clé, racine uniquement, noms 8.3, FAT32 (partition `0B`/`0C`). Le code FAT du moniteur est réutilisé et déplacé en mémoire par `outils/mk_usb.py`. Rapport 15, §19. Simulé (`test_usb_emu.py`, `tb_usb7`) ; **à essayer sur les cartes**. Validé sur les cartes (lecture + copie d'un `.txt`).
- **Étape 8** : **écrire sur la clé** : `cp /sd/NOM.EXT [/usb/AUTRE.EXT]` dans `usb.imx` (`WRITE(10)` + mise à jour de la FAT32 de la clé : clusters, deux FAT, dossier racine, FSInfo marqué inconnu). **La carte E/S doit être resynthétisée** (fermer/rouvrir `es/im1_es.gprj`), la carte CPU ne change pas. **Clé de TEST seulement** ; un fichier existant sur la clé n'est jamais remplacé ; racine uniquement, noms 8.3. Rapport 15, §20. Simulé (`tb_usb8u` s0-s10, `tb_usb8` + `fsck.fat`, `test_usb_emu.py ecrire` / `ecrire_err` / `ecrire_inj` / `ecrire_plus`) ; validé sur les cartes le 21/12/2026 (§20.9).
- **Au prompt du moniteur (cette version)** : `ls /usb`, `cp /usb/A [/sd/B]`, `cp /sd/A [/usb/B]`, sans lancer `usb.imx` à la main. La ROM charge `USB.IMX` depuis la SD : **il doit y être, dans sa nouvelle version**. Le moniteur refuse aussi les noms interdits en FAT. **La carte CPU doit être resynthétisée** (`monitor_uart.hex` et `monitor_ext.hex` ensemble) ; la carte E/S ne change pas. Rapport 15, §21. Simulé (`test_usb_emu.py natif`) ; **à essayer sur les cartes**.
- **Sans carte E/S**, l'IM-1 démarre et affiche son invite : les lectures distantes rendent `0xFFFF` tout de suite, sauf l'UART, le clavier, le son et `USB_PORTS` (`REMOTE_SAFE` : rien reçu / aucune touche / FIFO vide / rien de branché, rapport 15 §4.3) ; il n'y a plus ni port série, ni clavier, ni son tant que la carte E/S n'est pas là.
- Câblage, mise en route et signification des LEDs de la carte E/S : rapport 15, §13.
- Test : `python3 outils/im1send.py exemples/link_test.asm --follow` → « RESULTAT : OK, la liaison est juste » (environ 3 s), puis S1 / S2 de la carte E/S allument ses LEDs ; Ctrl-C pour finir.
- En cas d'erreurs rares : changer `BUS_RX_NEG` dans `im1r_top` (rapport 15 §6.4).

## Carte graphique : la 3e Tang Nano 20K (rapport 16)

Le CPU n'envoie pas des pixels mais des **commandes** (« remplis », « copie », « dessine ce triangle ») ; la carte dessine toute seule dans sa SDRAM et affiche. L'écran se branche sur **son** connecteur HDMI. Le texte et les anciens modes graphiques y apparaissent aussi, sans changer les programmes.

- **Image** : 1280 × 720 à 60 Hz ; surface de dessin 640 × 360 en 65 536 couleurs, double tampon, texte 80 × 30 par-dessus. Repli en 640 × 480 (autre bitstream).
- **2D** : effacement, rectangles, lignes, copies, sprites, transparence à 50 %.
- **3D** : matrice et projection, tampon de profondeur 16 bits, dégradés, textures jusqu'à 64 × 64, faces arrière éliminées.
- **Registres** `0xF0A0`–`0xF0B3`, fenêtre sur sa SDRAM `0xE000`–`0xEFFF` ; `LINK_STAT` (`0xF0F0`) : [2] carte prête, [3] délai dépassé. Liste complète : rapport 16, §6.

**Mesuré sur les cartes (720p, 21/12/2026)** :

| Mesure | Résultat |
|---|---|
| Démos 3D (`gfx_cube`, `gfx_tex`) | 60 images/s |
| Deux cubes sans attendre l'écran | 139 images/s |
| Petits triangles | 181 800 par seconde |
| Effacement / copie | 123 / 57 millions de pixels par seconde |
| Place dans le FPGA | 63 % de la logique, 22 blocs BSRAM sur 46 |

**Câblage** (en plus de la carte E/S) :

| Fil | Carte CPU | Carte graphique |
|---|---|---|
| `CLK`, `RST_N`, `WE` | 77, 73, 74 | mêmes numéros |
| `AD[0]` … `AD[7]` | 75, 27, 28, 25, 26, 29, 30, 31 | mêmes numéros |
| `REQ_GFX` | 72 | **80** |
| `ACK_GFX` | 71 | **86** |
| `RDY_N_GFX` | 41 | **48** |
| GND | au moins 3 fils | |

`CLK` part en étoile de la carte CPU. **Ne relie jamais le 5 V**, ni `REQ_GFX` / `ACK_GFX` aux broches 71 / 72 de la carte E/S (c'est son 2e port USB). L'ancien connecteur USB de la carte CPU (broches 41 / 42) doit être retiré.

**Fabriquer et charger le bitstream** :

```bash
mkdir -p build/gfx && sh gfx/gw_build.sh gfx/build_gfx.tcl build/gfx      # 480p : gfx/build_gfx480.tcl
openFPGALoader -b tangnano20k --ftdi-serial NUMERO -f --verify build/gfx/impl/pnr/gfx_720.fs
```

Avec plusieurs cartes branchées, `openFPGALoader --scan-usb` donne le numéro de série de chacune.

**Essayer**, dans cet ordre (chaque programme finit par `RESULTAT : OK` ou dit ce qui ne va pas) :

```bash
python3 outils/im1send.py exemples/gfx_link_test.asm --follow   # la liaison
python3 outils/im1send.py exemples/gfx_sdram.asm --follow       # la SDRAM de la carte
python3 outils/im1send.py exemples/gfx_2d.asm --follow          # la 2D
python3 outils/im1send.py exemples/gfx_cube.asm --follow        # la 3D
python3 outils/im1send.py exemples/gfx_tex.asm --follow         # les textures
```

En cas de panne : `exemples/gfx_diag.asm`. **Afficher une photo** : `python3 outils/mkgfximg.py photo.jpg PHOTO.F16`, copie `PHOTO.F16` et `exemples/GFX_IMG.IMX` sur la carte SD, puis `run gfx_img.imx photo.f16`.

**Pas encore essayé sur les cartes** : la version 480p, la carte CPU sans vidéo (`CPU_VIDEO = 0`), et `play.imx`, `gif.imx`, `vi` et `arcenciel` avec la carte graphique. Le reste de la liste à vérifier est dans le rapport 16, §18.

## Envoyer un programme par le câble USB : `outils/im1send.py`

Sans toucher à la carte microSD : le script « tape » à ta place dans le moniteur (`e 1100`, un mot par ligne, ligne vide, `g 1100`) par l'UART du port USB-C.

```bash
python3 outils/im1send.py exemples/hello.asm                  # détecte le port, envoie, vérifie, lance
python3 outils/im1send.py prog.asm -p /dev/cu.usbserial-XXXX1 # port choisi à la main (--list : les ports …1 sont les UART, …0 le JTAG)
python3 outils/im1send.py prog.asm --no-run                   # envoie sans lancer
python3 outils/im1send.py prog.asm --follow                   # continue d'afficher la sortie ; Ctrl-C = envoie une touche à la carte
```

- Aucune bibliothèque à installer (le port est réglé par le script : 115 200 bauds 8N1, brut, **sans écho**). **Ferme `screen`** avant : un seul programme à la fois sur le port. Le moniteur doit être revenu à l'invite `>` (sinon S1).
- Le programme est un `.asm` à **un seul bloc `.org`**, à partir de 0x1000 (zone moniteur refusée sans `--force`).
- **Sûreté** : la FIFO de réception ne garde que 16 octets, et une ligne (5 octets) est traitée plus lentement qu'elle n'arrive. Le script n'a donc jamais plus de 2 lignes d'avance (`--window`, 1 à 3) ; à la fin il compare tout l'écho du moniteur avec l'attendu : un octet perdu est détecté et signalé.
- Vitesse : environ 800 à 1 000 mots par seconde (limitée par l'UART).
- Un programme qui boucle jusqu'à une touche (comme `exemples/arcenciel.asm`) : lance-le avec `--follow` ; **Ctrl-C envoie une touche à la carte**, le programme rend la main et le moniteur reprend. Sans `--follow`, le script rend la main après 3 s (message « n'a pas rendu la main », normal ici) et le programme continue : une touche tapée dans un terminal sur le port, ou sur le clavier USB, l'arrête.
- Exemple en couleur : `exemples/arcenciel.asm` écrit « Hello, World! » directement dans la VRAM (une case = fond | texte | caractère) avec 7 couleurs d'arc-en-ciel qui défilent. Testé par `tb_rainbow_ref`.
- Tests : `tb_send_ref` (vrai moniteur simulé, mêmes règles que le script) et `outils/test_im1send.py` (le vrai script contre un faux moniteur, avec un contrôle négatif : une fenêtre trop grande perd des octets).

### Garder le programme sur la carte SD : `--sd`

`im1send.py` charge normalement le programme **en RAM** : il disparaît à l'extinction. Avec `--sd NOM.IMX` il l'écrit **aussi sur la carte** (FAT32) : il envoie en plus un petit utilitaire (0x7B00) qui crée le fichier par l'API du moniteur, au format `.IMX`.

```
python3 outils/im1send.py exemples/cube.asm -p /dev/cu.usbserial-XXXX --sd CUBE.IMX --no-run
```

Le moniteur répond `SD : CUBE.IMX ecrit (2524 octets)`. Ensuite, même après un redémarrage : `run cube.imx`. (Sans `--no-run`, le programme se lance aussi tout de suite.) La carte doit être formatée en **FAT32** (voir « Préparer la carte ») : sinon `SD ERREUR 1001`. Une carte qui a servi aux secteurs bruts (`s` / `l`) n'est **pas** en FAT32 : reformate-la (ça efface tout). Nom : 8.3, de préférence en `.IMX`. Test : `python3 outils/test_im1send_sd.py`.

## Dépannage sur la carte

**`run X.imx` revient aussitôt au prompt, alors que `im1send` du même programme marche.** Le programme n'a pas été chargé en entier depuis la carte. Fais `run X.imx`, **ferme `screen`**, puis sur le Mac :
```
python3 outils/im1verify.py exemples/X.IMX -p /dev/cu.usbserial-XXXX
```
Le script affiche `OK` ou le premier mot faux et leur nombre : les premiers mots justes puis une zone vide veulent dire que les secteurs suivants ont été lus au mauvais endroit. C'est ce qu'a révélé le défaut d'« écriture fantôme » de la RAM (rapport 08, M5), corrigé par `ram_we_q`. Après toute nouvelle synthèse, lance `exemples/fs_diag15.asm` (attendu : `n=0000`).

**La carte ne se monte plus (`FS`/`LS` en erreur) après une commande `s`.** `s n aaaa [c]` **écrit** dans la carte : `s 0 0 …` écrase le secteur 0, qui contient la table de partitions. Les données FAT32 sont plus loin et restent intactes. Pour reconstruire la table (sur le Mac, carte démontée, **jamais le disque interne**) :
```
diskutil list
diskutil unmountDisk /dev/diskN
sudo python3 outils/im1_mbr_repair.py /dev/rdiskN        # lecture seule : écrit mbr_nouveau.bin
sudo dd if=mbr_nouveau.bin of=/dev/rdiskN bs=512 count=1  # SEULE commande qui écrit, un seul secteur
```
Pour s'entraîner sans carte : `python3 outils/im1_mbr_repair.py image.img`.

## Décisions prises (03/12/2026) et choix de la référence

Validées avec toi :
- opcodes réservés `0xB`–`0xF` et `SYS` réservés (`0x92xx`–`0x9Exx`) → **HALT** ; l'opcode `0xA` est devenu `MUL`/`DIV` le 05/12/2026 (ISA v1.1, rapport 01 §5.4) ;
- R1–R7 et Z N C V **remis à 0** au reset ;
- écritures interdites en **0x0000–0x0EFF** ; la zone variables 0x0F00–0x0FFF reste inscriptible ;
- toutes les propositions des rapports 03 à 05 appliquées (registres d'E/S, palette CGA, PLL 12 MHz + passage d'horloge, séquenceur USB matériel, interface 0 / endpoint 1).

Choisis par la référence là où les rapports ne disaient rien (à toi de garder ou non) :

| Sujet | Choix |
|---|---|
| Lecture d'une adresse sans rien derrière (0x9000–0xEFFF, 0xF100–…, registre d'E/S inconnu) | renvoie 0 |
| VRAM en mode graphique | la même mémoire que le texte : passer de l'un à l'autre montre l'autre contenu « vu autrement » (le lecteur efface en entrant et en sortant) |
| VRAM 0x8C00–0x8FFF | n'existe pas (3 blocs) : écriture ignorée |
| `KBD_LEDS`, `LEDS` | écriture comme prévu ; la lecture renvoie la valeur écrite |
| `KBD_DATA` lu quand la FIFO est vide | renvoie 0, ne retire rien |
| FIFO clavier | 16 événements ; si elle est pleine, l'événement est perdu et `KBD_STATUS[2]` passe à 1 |
| UART | 115 200 bauds 8N1, FIFO de réception de 16 octets |
| microSD | SPI mode 0, SDHC/SDXC seulement, secteurs bruts (256 mots, octet haut d'abord), CRC non utilisés (hors CMD0/CMD8) |
| Bit 8 du format L (LLI/LUI) | ignoré |
| USB : descripteur de configuration | lu sur 9 octets pour vérification (`09 02`) |
| USB : erreurs | 3 erreurs de suite (ou 100 NAK) → nouveau reset du bus ; SE0 pendant 3 ms en scrutation → débranché |
| Moniteur : variables en plus | 0x0F02 = ligne, 0x0F03 = colonne du curseur (en plus de 0x0F00 CURSEUR, 0x0F01 longueur) |
| Moniteur : entrées réservées 0x0015–0x001F de la table de saut | 0x0015–0x0017 API fichiers, 0x0018–0x001A relais vers `readline` (le saut `0x14` y passe), le reste `RET` |
| Moniteur : clavier | commandes et chiffres hexa en minuscules acceptés ; chiffres du pavé numérique acceptés sans Maj ; AltGr ignoré |

## Limites connues (v0.1)

- Pas de répétition automatique des touches, pas de touches de fonction (les flèches, Début, Fin et Suppr servent à éditer la ligne de commande), Verr. Maj non géré (il faut tenir Maj).
- Pas de caractères AltGr (@ # { } …).
- **RAM sur la carte** : la marge de temps entre `d_we` et les BSRAM est faible. Le correctif `ram_we_q` (écriture validée un cycle plus tard) supprime l'« écriture fantôme » mesurée, mais un autre placement-routage peut changer les marges : relance `fs_diag15.asm` après chaque synthèse.
- Avec la chaîne open source, Yosys découpe la RAM de 32 K mots en 64 blocs (trop pour la carte) ; avec une RAM de 16 K mots, le placement-routage passe : 18 % des LUT, horloge CPU/vidéo à 94 MHz max pour 25,2 MHz demandés. Gowin EDA devrait utiliser 32 blocs de 1 K × 16 : **à confirmer dans son rapport**.
