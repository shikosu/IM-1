# IM-1

> Un ordinateur complet conçu **de zéro** sur FPGA : processeur 16 bits à architecture maison, sortie HDMI en mode texte, clavier USB et petit moniteur (shell).
> Cible : carte **Sipeed Tang Nano 20K** (FPGA Gowin GW2AR-18) — tout le matériel est décrit en **Verilog**.

IM-1 est un projet personnel d'étude de l'architecture des ordinateurs. L'idée est de retrouver l'esprit des machines de la fin des années 70 (Apple I, ZX81…) : un CPU simple, un écran texte, un clavier et un moniteur en ROM. La différence : ici, chaque bloc (CPU, vidéo, USB) est écrit par l'auteur, sans IP toute faite. Seules les primitives du FPGA (PLL, sérialiseur `OSER10`, buffer différentiel `TLVDS_OBUF`, blocs BSRAM) sont utilisées.

## Objectif final

À la mise sous tension de la carte :

1. l'écran HDMI affiche un terminal texte de **80 colonnes × 30 lignes** en 16 couleurs ;
2. un **clavier USB** branché sur un connecteur USB-A soudé à la carte permet de taper ;
3. le texte est lu par le processeur **IM-1**, qui exécute un programme **moniteur** ;
4. le moniteur permet de lire/écrire la mémoire, de saisir un programme en hexadécimal et de le lancer.

## État d'avancement

Le projet est au **stade conception** : l'architecture est spécifiée et validée, le développement du matériel commence.

| Phase | Contenu | État |
|---|---|---|
| P0 | Environnement (Icarus Verilog, arborescence, ISA figée) | ✅ simulation d'un compteur validée ; reste à régler la puce du projet Gowin |
| P1 | Émetteur HDMI maison (encodeur TMDS) | ⬜ à faire |
| P2 | Mode texte statique (police, VRAM, curseur) | ⬜ à faire |
| P3 | CPU en simulation | ⬜ à faire |
| P4 | CPU + vidéo sur la carte (« IM-1 » à l'écran) | ⬜ à faire |
| P5 | UART de débogage | ⬜ à faire |
| P6–P7 | Hôte USB (simulation, puis sur la carte) | ⬜ à faire |
| P8 | Terminal écho au clavier USB | ⬜ à faire |
| P9 | Moniteur complet | ⬜ à faire |

Le détail de chaque phase, avec son critère de validation, se trouve dans [`rapports/07_feuille_de_route.md`](rapports/07_feuille_de_route.md).

## L'architecture en bref

### Le processeur (ISA v1.0, validée)

- **16 bits**, toutes les instructions font 16 bits (un mot mémoire).
- **8 registres** `R0`–`R7` : `R0` est câblé à 0, `R6` = pointeur de pile (convention), `R7` = adresse de retour (écrite par `JAL`).
- **Drapeaux** `Z N C V` ; `C` indique un emprunt après une soustraction.
- **5 formats** d'instructions (R, I, L, B, J) ; l'opcode est toujours aux bits [15:12] et le registre destination aux bits [11:9].
- **Load/store** : seules `LW` et `SW` accèdent à la mémoire.
- **Mémoire adressée par mots de 16 bits** (pas d'octets, donc pas de problème d'alignement ni d'endianness).
- **8 conditions de branchement** : `B`, `BEQ`, `BNE`, `BLT`, `BGE`, `BLTU`, `BGEU`, `BGT`.
- **Entrées/sorties mappées en mémoire** (pas d'instruction `IN`/`OUT`).
- Opcodes `0xA`–`0xF` réservés pour les évolutions (multiplication, interruptions, 32 bits).

### Carte mémoire

| Adresse (mots) | Contenu |
|---|---|
| `0x0000`–`0x0FFF` | Moniteur (code et variables) |
| `0x1000`–`0x7FFF` | RAM utilisateur (la pile descend depuis `0x7FFF`) |
| `0x8000`–`0x895F` | VRAM texte 80 × 30 (double port : CPU et vidéo) |
| `0xF000`–`0xF0FF` | Registres d'E/S : clavier, curseur, timer, LEDs, boutons, UART |

### Schéma global

```
 27 MHz ─► PLL ─► 126 MHz ─► ÷5 ─► 25,2 MHz (pixel + CPU)
                  └──────────► 12 MHz (USB low-speed)

  ┌─────────┐   bus   ┌───────────────┐
  │ CPU IM-1│◄───────►│ RAM 32 K mots │
  │ 16 bits │◄───────►│ VRAM 80×30    │──► contrôleur vidéo texte ─► TMDS ─► HDMI
  │         │◄───────►│ registres E/S │◄── FIFO ◄── hôte USB ◄── clavier
  └─────────┘         └───────────────┘
```

Le schéma détaillé et le budget de ressources du FPGA sont dans [`rapports/00_vue_ensemble.md`](rapports/00_vue_ensemble.md).

## Documentation

Toute la conception est écrite dans les rapports du dossier [`rapports/`](rapports/) :

| Fichier | Contenu |
|---|---|
| [`00_vue_ensemble.md`](rapports/00_vue_ensemble.md) | Vision globale, décisions, horloges, budget de ressources |
| [`01_ISA_IM-1.md`](rapports/01_ISA_IM-1.md) | Registres, formats, opcodes, drapeaux, encodage à la main |
| [`02_microarchitecture_CPU.md`](rapports/02_microarchitecture_CPU.md) | Chemin de données, machine d'états multicycle, banc de test |
| [`03_memoire_bus_ES.md`](rapports/03_memoire_bus_ES.md) | Carte mémoire, BSRAM, décodage d'adresses, registres d'E/S |
| [`04_video_HDMI_texte.md`](rapports/04_video_HDMI_texte.md) | Encodeur TMDS maison, mode texte 80×30, police 8×16 |
| [`05_USB_clavier.md`](rapports/05_USB_clavier.md) | Hôte USB low-speed, énumération, rapport HID, AZERTY |
| [`06_moniteur.md`](rapports/06_moniteur.md) | Logiciel moniteur et méthode d'assemblage à la main |
| [`07_feuille_de_route.md`](rapports/07_feuille_de_route.md) | Phases ordonnées avec critères de validation |
| [`fiche_ISA_IM-1.pdf`](rapports/fiche_ISA_IM-1.pdf) | Fiche récapitulative de l'ISA (aide-mémoire à imprimer) |

## Structure du dépôt

```
IM-1/
├── rapports/        documentation et spécifications
├── rtl/             Verilog synthétisable (cpu/, mem/, video/, usb/)
├── sim/             bancs de test (jamais synthétisés)
├── sw/              programmes assemblés à la main (font.hex, tests/)
├── constraints/     contraintes de broches du FPGA (.cst)
└── 1st_part/        projet Gowin EDA de départ
```

## Démarrage rapide

### Prérequis

- [Icarus Verilog](https://steveicarus.github.io/iverilog/) pour simuler (`brew install icarus-verilog` sur Mac) ;
- un afficheur de chronogrammes : GTKWave ou Surfer ;
- [Gowin EDA](https://www.gowinsemi.com/) pour synthétiser et programmer la Tang Nano 20K.

### Lancer la simulation d'essai

Le dépôt contient pour l'instant un compteur 4 bits avec son banc de test, qui sert à valider l'environnement :

```bash
# depuis la racine du dépôt
iverilog -o sim/sim_compteur sim/tb_compteur.v rtl/compteur.v   # compilation
vvp sim/sim_compteur                                            # exécution
```

Le banc de test affiche `OK   : q = 4` si tout va bien et écrit `compteur.vcd`, que l'on ouvre avec GTKWave :

```bash
gtkwave compteur.vcd
```

## Choix techniques

- **Langage : Verilog-2001**, pour réutiliser le code HDMI existant, profiter des simulateurs libres et rester compatible avec une future chaîne ASIC open source (Yosys, OpenLane).
- **Un seul domaine d'horloge** pour le CPU et la vidéo (25,2 MHz) afin d'éviter les passages d'horloge ; seul l'USB (12 MHz) est à part, via une FIFO.
- **Clavier visé** : HP 803181-051 filaire, AZERTY, vérifié en USB low-speed (1,5 Mb/s).
- **Évolutions prévues** : interruptions, multiplication matérielle, CPU pipeliné, contrôleur SDRAM, version 32 bits (IM-2).

## Licence

Aucune licence n'est définie pour le moment.

## Auteur

Projet réalisé par **Shikosu**, étudiant en BUT GEII à l'IUT de Montpellier-Sète.
