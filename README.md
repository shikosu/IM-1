# IM-1

> Un ordinateur complet conçu **de zéro** sur FPGA : processeur 16 bits à architecture maison, sortie HDMI en mode texte, clavier USB, moniteur, carte microSD FAT32 et éditeur de texte.
> Cible : carte **Sipeed Tang Nano 20K** (FPGA Gowin GW2AR-18). Tout le matériel est dans **un seul fichier Verilog** : `im1_ref.v`.

**IM-1 est le projet de référence : il sert d'exemple pour IM-2.** Les fichiers de l'ancienne implémentation « ref » sont maintenant les fichiers principaux du dépôt. La spécification (ISA, architecture, bus, vidéo, USB, moniteur) est dans [`rapports/`](rapports/) ; le premier squelette du projet (arborescence, compteur de test, README de conception) est conservé dans [`archive/`](archive/).

> Vérifié en simulation (Icarus Verilog) et sur la carte : moniteur par l'UART, écran HDMI, clavier USB (clavier HP, low-speed). La carte microSD FAT32 est vérifiée en simulation et dans l'émulateur ; à confirmer sur la carte. 

## Contenu du dépôt

| Dossier | Rôle |
|---|---|
| `rapports/` | Spécification : vue d'ensemble, ISA, microarchitecture, mémoire et bus, vidéo HDMI, USB, moniteur, feuille de route |
| `archive/` | Premier squelette du projet (compteur de test, ancien README de conception `README_conception.md`, police `sw/font.hex`) |
| `outils/`, `exemples/` | Outils Mac et programmes d'exemple (voir ci-dessous) |


| Fichier | Rôle |
|---|---|
| `im1_ref.v` | **IM-1 entier** : CPU, RAM, VRAM, bus, E/S, UART, vidéo HDMI texte, hôte USB clavier, sommet Tang Nano 20K |
| `im1_ref.cst` | Brochage Tang Nano 20K (sommet `im1r_top`) |
| `monitor_ref.asm` | Source du moniteur de référence (rapport 06), commentée |
| `monitor_ref.hex` | Moniteur assemblé, chargé dans la RAM au démarrage |
| `font_ref.hex` | Police **provisoire** 8 × 16 Latin-1 (ta police reste `archive/sw/font.hex`). 4096 octets bruts, **sans `@`** : le `$readmemh` de Gowin tronque les adresses `@100`… sur 8 bits |
| `monitor_uart.asm` / `.hex` | **Moniteur de mise en route** = moniteur de référence + console série (voir ci-dessous). Généré par `outils/mk_monitor_uart.py` |
| `tb_cpu_ref.v` | Banc de test du CPU (tests dirigés + test aléatoire comparé à un modèle de l'ISA) |
| `tb_system_ref.v` | Bancs de test système : TMDS, vidéo, UART, USB (faux clavier), système complet, sommet |
| `run_tests.sh` | Lance tous les bancs |
| `outils/im1sd.py` | **Outil Mac pour la carte microSD** : écrit / lit des secteurs bruts (voir « Carte microSD ») |
| `outils/im1send.py` | **Outil Mac : envoie un `.asm` dans la RAM par l'UART** et le lance (voir « Envoyer un programme par le câble USB ») ; `outils/test_im1send.py` le teste |
| `outils/fs_fragment.asm` | Le système de fichiers FAT32 du moniteur (pilote, commandes `FS LS CAT RM RUN`, API `0x15`) |
| `outils/gen_cube.py`, `outils/cube_template.asm`, `outils/cube_mv_template.asm` | Génèrent `exemples/cube.asm` et `exemples/cube_mv.asm` (cube filaire qui tourne, voir « Exemple : le cube » et « Le cube piloté au clavier ») ; `exemples/CUBE.IMX` et `exemples/CUBE_MV.IMX` sont déjà construits |
| `outils/mkimx.py` | Fabrique un `.IMX` à partir d'un `.asm` ; `exemples/vi.asm` = l'éditeur, `exemples/VI.IMX` = déjà construit |
| `outils/test_fs_emu.py`, `outils/test_vi_emu.py` | Tests FAT32 et éditeur dans l'émulateur `outils/im1emu.py` (`fsck.fat` et `mtools` vérifient la carte virtuelle) |
| `outils/sd_fragment.asm` | Le code SD du moniteur (assembleur IM-1), inséré dans `monitor_uart.asm` par le générateur |
| `outils/` | Scripts qui ont produit les moniteurs (`im1asm.py`, `gen_tables.py`, `mk_monitor_uart.py`) et la police (`mkfont.py`). Facultatifs. |

## Lancer les tests

```bash
./run_tests.sh          # depuis la racine du dépôt ; environ 10 min, tout doit afficher OK (python3 ; le banc FAT32 a aussi besoin de `mkfs.fat`, `fsck.fat`, `mtools`)
```

Résultat attendu :

```
tb_cpu_ref       OK   : tous les tests du CPU passent
tb_tmds_ref      OK   tb_tmds_ref : 20000 symboles conformes a la norme DVI, decodage correct
tb_uart_ref      OK   tb_uart_ref : 20 octets emis et recus
tb_video_ref     OK   tb_video_ref : image 640x480 decodee, 307200 pixels justes, 525 hsync, vsync en ligne 490
tb_usb_ref       OK   tb_usb_ref : enumeration, CRC du rapport 05, reessais, toggles, evenements, rebranchement
tb_top_ref       OK   tb_top_ref : PLL/CLKDIV/resets, S1, LEDs, 2000 symboles TMDS serialises retrouves
tb_top_kbd       OK   tb_top_kbd : sommet complet + faux clavier : PLL USB, ligne J, connexion, reset bus, enumeration, sans parasite
tb_top_noise     OK   tb_top_noise : parasites sur D+ pendant l'attente de connexion : filtrage, enumeration, LED parasites allumee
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
- Le CPU respecte **exactement** la microarchitecture du rapport 02 (mêmes états, mêmes ports, 3 cycles par instruction, 5 pour LW). Les chronogrammes des deux CPU doivent donc être identiques cycle par cycle.
- Pour passer **ton** CPU dans `tb_cpu_ref.v` : remplace `im1r_cpu` par ton module et adapte les macros en tête du fichier (`DUT_STATE`, `DUT_PC`, `DUT_R(i)`, `DUT_Z`…) aux noms de tes signaux internes.
- `trace_cpu_ref.txt` (avec `+trace`) donne l'état après chaque instruction des tests dirigés : pratique pour un `diff` avec la trace de ton CPU.

## Mettre la référence sur la carte (Gowin EDA)

1. Nouveau projet, puce **GW2AR-LV18QN88C8/I7, version C**.
2. Ajouter `im1_ref.v` et `im1_ref.cst`. Module de tête : **`im1r_top`**.
3. Fichiers `.hex` : les paramètres `MONITOR_HEX` et `FONT_HEX` de `im1r_top` valent `"monitor_ref.hex"` et `"font_ref.hex"`. **Gowin ne les trouve pas avec un nom seul** (WARN EX3988) : mets des **chemins absolus**.
4. Après la synthèse, vérifie dans le rapport de ressources que les mémoires sont bien en **BSRAM** (environ 37 blocs sur 46 : 32 pour la RAM, 3 pour la VRAM, 2 pour la police).
5. Vérifie les réglages des deux **rPLL** avec l'IP Core Generator (126 MHz et 12 MHz à partir de 27 MHz, voir les commentaires de `im1r_top`).
6. Si Gowin signale une broche « dual-purpose » : *Project → Configuration → Place & Route → Dual-Purpose Pin*.

LEDs : paramètre `LED_MODE` de `im1r_top`.
- `0` (défaut) : les 6 LEDs suivent le registre `LEDS` (0xF030).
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

**Registres d'E/S ajoutés** (domaine CPU) : `0xF050 SD_CTRL` (L/É : [0] carte sélectionnée, [1] vitesse rapide), `0xF051 SD_DATA` (écrire = envoyer un octet, lire = dernier octet reçu), `0xF052 SD_STATUS` (L : [0] échange en cours). Le matériel ne fait que 8 bits à la fois en SPI (mode 0) : 394 kHz pour l'initialisation, 6,3 MHz ensuite. Tout le protocole SD est en assembleur dans le moniteur (`outils/sd_fragment.asm`).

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

## Envoyer un programme par le câble USB : `outils/im1send.py`

Sans toucher à la carte microSD : le script « tape » à ta place dans le moniteur (`e 1100`, un mot par ligne, ligne vide, `g 1100`) par l'UART du port USB-C.

```bash
python3 outils/im1send.py exemples/hello.asm                  # détecte le port, envoie, vérifie, lance
python3 outils/im1send.py prog.asm -p /dev/cu.usbserial-XXXX  # port choisi à la main (python3 outils/im1send.py --list)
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

## Décisions prises (03/12/2026) et choix de la référence

Validées avec toi :
- opcodes réservés `0xA`–`0xF` et `SYS` réservés (`0x92xx`–`0x9Exx`) → **HALT** ;
- R1–R7 et Z N C V **remis à 0** au reset ;
- écritures interdites en **0x0000–0x0EFF** ; la zone variables 0x0F00–0x0FFF reste inscriptible ;
- toutes les propositions des rapports 03 à 05 appliquées (registres d'E/S, palette CGA, PLL 12 MHz + passage d'horloge, séquenceur USB matériel, interface 0 / endpoint 1).

Choisis par la référence là où les rapports ne disaient rien (à toi de garder ou non) :

| Sujet | Choix |
|---|---|
| Lecture d'une adresse sans rien derrière (0x9000–0xEFFF, 0xF100–…, registre d'E/S inconnu) | renvoie 0 |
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
| Moniteur : entrées réservées 0x0015–0x001F de la table de saut | `RET` |
| Moniteur : clavier | commandes et chiffres hexa en minuscules acceptés ; chiffres du pavé numérique acceptés sans Maj ; AltGr ignoré |

## Limites connues (v0.1)

- Pas de répétition automatique des touches, pas de flèches ni de touches de fonction, Verr. Maj non géré (il faut tenir Maj).
- Pas de caractères AltGr (@ # { } …).
- USB low-speed seulement (ton clavier HP l'est).
- Avec la chaîne open source, Yosys découpe la RAM de 32 K mots en 64 blocs (trop pour la carte) ; avec une RAM de 16 K mots, le placement-routage passe : 18 % des LUT, horloge CPU/vidéo à 94 MHz max pour 25,2 MHz demandés. Gowin EDA devrait utiliser 32 blocs de 1 K × 16 : **à confirmer dans son rapport**.

## Pour IM-2 : ce que la mise sur la carte a appris

- **Vérifie les fréquences des PLL dans le rapport de synthèse** (`Clock Summary`). La PLL USB était réglée sur 576 MHz au lieu de 12 MHz : la simulation (qui avait son propre modèle de PLL) ne le voyait pas, la carte non plus tant qu'on ne lisait pas le rapport. Formule Gowin : `f_out = 27 × (FBDIV_SEL+1) / (IDIV_SEL+1)` et `VCO = f_out × ODIV_SEL` (VCO entre 500 et 1250 MHz). `tb_top_ref` vérifie désormais 12 MHz et 126 MHz.
- **Diagnostic du clavier USB : `LED_MODE = 3`** (voir plus haut), du plus bas niveau (PLL) au plus haut (clavier énuméré). `tb_top_kbd` et `tb_top_noise` testent le sommet complet avec un faux clavier, sans et avec parasites sur D+.
- **Clavier low-speed seulement** (1,5 Mbit/s). Un clavier full-speed (12 Mbit/s) tire D+ au lieu de D− et n'est pas détecté ; il faudrait une horloge USB de 48 MHz. Testé : un clavier HP marche, un Top Office (réf. 165046) non.
- **Filtre sur la ligne J** : les impulsions de moins de 0,67 µs sont ignorées et la détection de connexion tolère 20 % de millisecondes bruitées.
- **Dans Gowin, le fichier du moniteur est un paramètre de `im1r_top`** (`MONITOR_HEX`). Utilise un chemin absolu vers `monitor_uart.hex` (qui n'est pas dans la liste des fichiers du projet) et refais-le si tu remplaces `im1_ref.v` : sinon le projet retombe sur l'ancien moniteur sans `LS`.
