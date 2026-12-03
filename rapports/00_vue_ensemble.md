# IM-1 — Rapport 00 : vue d'ensemble du projet

> Ordinateur maison sur Tang Nano 20K : processeur 16 bits à architecture propre, sortie HDMI en mode texte, clavier USB, petit moniteur (shell).
> Version du document : v0.2 (28/11/2026, avec tes réponses aux questions). Tout ce qui est marqué **[PROPOSITION]** reste à valider par toi.

---

## 1. Ce qu'on veut obtenir

À la fin, quand tu branches la Tang Nano 20K :

1. L'écran HDMI affiche un terminal texte de **80 colonnes × 30 lignes**.
2. Un **clavier USB** branché sur un connecteur USB-A soudé à la carte permet de taper.
3. Ce que tu tapes est lu par **ton processeur IM-1**, qui exécute un programme **moniteur**.
4. Le moniteur comprend des commandes simples : lire/écrire la mémoire, saisir un programme en hexadécimal, le lancer.

Analogie : c'est l'équivalent d'un ordinateur des années 1977-1982 (Apple I, ZX81…). Un CPU simple, un écran texte, un clavier et un moniteur en ROM. Sauf qu'ici **tout le matériel, c'est toi qui le décris en HDL**.

---

## 2. Décisions déjà prises

| Sujet | Décision | Origine |
|---|---|---|
| Largeur du CPU | **16 bits**, conçu pour pouvoir évoluer vers 32 bits plus tard | ta réponse |
| Clavier | Connecteur **USB-A femelle** que tu soudes avec des fils sur les broches de la Tang Nano 20K | ta réponse |
| Réutilisation | **Tout from scratch** : seules les primitives du FPGA restent (PLL, sérialiseur OSER10, buffer différentiel TLVDS_OBUF, blocs BSRAM) | ta réponse |
| Terminal | **Petit moniteur / shell** | ta réponse |
| Outils PC | **Pas d'assembleur** : tu assembles à la main (opcodes en hexadécimal) | ta réponse |
| Rapports | Vue d'ensemble + 1 rapport par bloc + feuille de route | ta réponse |
| Détail | Specs + schémas + extraits de code clés | ta réponse |
| Langage HDL | **Verilog** (voir §4) | ma recommandation suite à ta question |
| Clavier | HP 803181-051 filaire, **AZERTY** | ta réponse |
| Police | dessinée par toi, cellule 8 × 16 | ta réponse |
| Couleurs | 16 couleurs (fond + texte par case) | ta réponse |
| Débogage | étape UART intermédiaire acceptée | ta réponse |

### Conséquence de « tout from scratch » sur la vidéo

Dans `FPAG-HDMI_Test`, le bloc `DVI_TX_Top` vient d'une **IP Gowin chiffrée** (le fichier `dvi_tx.v` contient `pragma protect encrypt_agent="GOWIN"`, donc illisible). Le reste de ton projet HDMI (`vga_timing.v`, `mire.v`, la PLL, le diviseur) est réutilisable tel quel.

Il faudra donc écrire toi-même **l'encodeur TMDS**. En regardant la netlist générée (`dvi_tx.vo`), on voit que l'IP Gowin utilise **4 × `OSER10`** (sérialiseurs 10:1) et **4 × `TLVDS_OBUF`** (sorties différentielles). Ce sont des primitives du FPGA, donc autorisées. C'est le rapport 04 qui détaille tout ça.

---

## 3. Schéma global du système

```
                         Tang Nano 20K (GW2AR-18)
 ┌──────────────────────────────────────────────────────────────────────────┐
 │                                                                          │
 │  27 MHz ──► rPLL #1 ──► 126 MHz ──► CLKDIV ÷5 ──► 25,2 MHz (pix + CPU)   │
 │        └──► rPLL #2 ──► 12 MHz (USB low-speed)       [PROPOSITION]       │
 │                                                                          │
 │   ┌────────────┐   bus données (port B)   ┌──────────────────────────┐   │
 │   │            │◄────────────────────────►│ RAM 32 K mots (BSRAM)    │   │
 │   │  CPU IM-1  │   bus instr. (port A)    │ 0x0000 : moniteur        │   │
 │   │  16 bits   │◄─────────────────────────│ 0x1000 : programmes      │   │
 │   │            │                          └──────────────────────────┘   │
 │   │            │                          ┌──────────────────────────┐   │
 │   │            │◄────────────────────────►│ VRAM 80×30 (BSRAM)       │──┐│
 │   │            │                          └──────────────────────────┘  ││
 │   │            │                          ┌──────────────────────────┐  ││
 │   │            │◄────────────────────────►│ Registres E/S 0xF000     │  ││
 │   └────────────┘                          │ clavier, curseur, LEDs,  │  ││
 │                                           │ timer                    │  ││
 │                                           └─────────▲────────────────┘  ││
 │                                                     │ FIFO d'événements ││
 │   ┌──────────────────────────────┐                  │ (12 → 25,2 MHz)   ││
 │   │ Hôte USB : PHY + paquets +   │──────────────────┘                   ││
 │   │ transactions + énumération   │                                      ││
 │   └──────────▲───────────────────┘                                      ││
 │              │ D+ / D-                                                  ││
 │   ┌──────────┴───────────┐   ┌────────────────────────────────────────┐ ││
 │   │ Connecteur USB-A     │   │ Contrôleur vidéo texte :               │◄┘│
 │   │ (soudé, 2 × 15 kΩ)   │   │ timing VGA → VRAM → police → palette   │  │
 │   └──────────────────────┘   │ → 3 × encodeur TMDS → 4 × OSER10       │  │
 │                              │ → 4 × TLVDS_OBUF → HDMI                │  │
 │                              └────────────────────────────────────────┘  │
 └──────────────────────────────────────────────────────────────────────────┘
```

### Les 5 blocs et leur rapport

| # | Bloc | Rapport | Difficulté (ressenti) |
|---|---|---|---|
| 1 | Jeu d'instructions (ISA) | `01_ISA_IM-1.md` | ★★☆ (conception sur papier) |
| 2 | CPU (microarchitecture) | `02_microarchitecture_CPU.md` | ★★★ |
| 3 | Mémoire, bus et E/S | `03_memoire_bus_ES.md` | ★★☆ |
| 4 | Vidéo HDMI mode texte | `04_video_HDMI_texte.md` | ★★☆ (tu as déjà la moitié) |
| 5 | Hôte USB clavier | `05_USB_clavier.md` | ★★★★ (le plus dur du projet) |
| — | Logiciel moniteur | `06_moniteur.md` | ★★★ (long à la main) |
| — | Plan par étapes | `07_feuille_de_route.md` | — |

---

## 4. Verilog ou VHDL pour un processeur ?

Tu m'as demandé si c'était mieux de changer. Réponse honnête : **le langage ne rend pas un CPU meilleur**. Un CPU bien conçu en VHDL vaut un CPU bien conçu en Verilog. Ce qui compte, c'est l'**écosystème autour**. Sur ce point, Verilog l'emporte nettement pour ton cas :

| Critère | Verilog | VHDL |
|---|---|---|
| Ton code existant (`FPAG-HDMI_Test`) | ✅ déjà en Verilog, réutilisable directement | ❌ à traduire |
| Simulateurs gratuits sur Mac | ✅ Icarus Verilog, Verilator | ✅ GHDL (bien aussi) |
| Projets open source à lire (CPU, USB, HDMI) | ✅ la grande majorité | ➖ moins nombreux |
| Ton objectif ASIC (Yosys, OpenLane) | ✅ entrée native en Verilog | ➖ passe par des convertisseurs |
| Le livre Harris & Harris de tes docs | ✅ exemples en SystemVerilog | ✅ exemples en VHDL aussi |
| Gowin EDA | ✅ | ✅ |

**Décision recommandée : Verilog-2001**, avec la possibilité d'utiliser plus tard quelques ajouts SystemVerilog si Gowin les accepte (vérifie au cas par cas). Ce que tu as appris en VHDL (rigueur des types, séparation combinatoire/séquentiel) reste valable : garde ces bonnes habitudes.

---

## 5. Horloges [PROPOSITION]

| Horloge | Fréquence | Source | Utilisée par |
|---|---|---|---|
| Quartz | 27 MHz | broche 4 | entrée des PLL |
| Série TMDS | 126 MHz | rPLL #1 (déjà réglée dans ton projet HDMI) | `OSER10` (FCLK) |
| Pixel | 25,2 MHz | CLKDIV ÷5 | vidéo, **et aussi le CPU** |
| USB | 12 MHz | rPLL #2 (à générer avec l'outil IP Gowin) | hôte USB low-speed (8 échantillons par bit) |

Pourquoi faire tourner le CPU à 25,2 MHz, la même horloge que la vidéo ? Parce qu'un seul domaine d'horloge pour CPU + VRAM supprime une source de bugs (le passage de données entre deux horloges, appelé CDC, voir rapport 03). 25 MHz, c'est largement assez : avec 3 à 5 cycles par instruction (rapport 02), le CPU fait **5 à 8 millions d'instructions par seconde**, bien plus que ce qu'il faut pour un terminal.

Le seul passage entre deux domaines d'horloge sera **USB (12 MHz) → CPU (25,2 MHz)**. Il ne transporte que quelques événements clavier par seconde, ce qui le rend facile à sécuriser.

---

## 6. Budget de ressources du FPGA

La GW2AR-18 de la Tang Nano 20K contient **20 736 LUT4**, **15 552 bascules**, **46 blocs BSRAM** (828 Kbit au total) et une SDRAM intégrée de **64 Mbit** (source : datasheet Sipeed).

Un bloc BSRAM fait 18 Kbit. En mots de 16 bits, on compte **1 024 mots (1 K × 16) par bloc**.

| Utilisateur | Taille | Blocs BSRAM |
|---|---|---|
| RAM principale (moniteur + programmes) | 32 K mots × 16 bits | 32 |
| VRAM texte | 2 400 cases × 16 bits | 3 |
| Police de caractères | 256 car. × 16 lignes × 8 bits = 4 Ko | 2 |
| Hôte USB (tampons) | quelques octets | 0 (registres) |
| **Total** | | **37 / 46** |

Pour la logique, mes **estimations à grosse maille** (à remplacer par les vrais chiffres du rapport de synthèse Gowin) :

| Bloc | LUT4 estimées |
|---|---|
| CPU 16 bits multicycle | 1 000 – 2 000 |
| Vidéo texte + 3 encodeurs TMDS | 300 – 600 |
| Hôte USB complet | 800 – 1 500 |
| Décodage d'adresses + E/S | 100 – 300 |
| **Total** | **< 25 % du FPGA** |

Il reste donc beaucoup de place pour évoluer : pipeline, 32 bits, multiplieur matériel avec les 48 blocs DSP 18×18, utilisation de la SDRAM.

---

## 7. Réponses aux questions (28/11/2026) et points qui restent à vérifier

| # | Question | Ta réponse | Conséquence |
|---|---|---|---|
| Q1 | Clavier | **HP 803181-051** filaire (gamme HP USB Slim Business, modèle KU-1469 / SK-2120) | ✅ **vérifié le 30/11/2026 : low-speed (1,5 Mb/s)**, compatible avec l'hôte USB v1 (rapport 05) |
| Q2 | Disposition | **AZERTY** | table de conversion AZERTY dans le moniteur (rapport 05 §8), accents codés en Latin-1 (rapport 04 §5) |
| Q3 | Matériel de mesure | à la maison : oscilloscope **1 voie** ; à l'IUT : de meilleurs oscilloscopes | débogage USB surtout en **simulation** + LEDs + analyseur interne Gowin (GAO) ; mesures fines à l'IUT (rapport 05 §9) |
| Q4 | Police | **tu la dessines toi-même** | gabarit 8 × 16 et zones de dessin au rapport 04 §5 ; fichier à remplir `sw/font.hex` |
| Q5 | Étape UART | **oui** | phase P5 confirmée (rapport 07) ; broches UART à confirmer sur le schéma Sipeed |
| Q6 | Couleurs | **16 couleurs** si la place le permet | ✅ ça tient : la VRAM 16 bits était déjà comptée dans le budget (37 blocs BSRAM sur 46, §6) |
| Q7 | Contexte | **projet perso**, sans date, que tu veux **présenter à l'IUT** | deux jalons de démonstration prévus (rapport 07 §5) |

## 8. Ressources de ton dossier « Doc Comp science » à utiliser

Seules celles qui servent vraiment à IM-1 sont listées. Les numéros sont ceux des sections des livres, pas ceux des pages du PDF.

| Livre (fichier) | Sections utiles | Pour quel rapport |
|---|---|---|
| **Harris & Harris, *Digital Design and Computer Architecture – RISC-V Edition*** | 4.9 Testbenches ; 5.2.4 ALU ; 5.2.5 Shifters ; 5.5.5 Register Files ; 5.5.8 Memory HDL ; 6.4 Machine Language (formats d'instructions) ; 6.5.1 Memory Map ; 6.6.2 Exceptions ; **7.4 Multicycle Processor** (la base du rapport 02) ; 7.6 HDL Representation ; chap. 9 Memory-Mapped I/O | 01, 02, 03 |
| **Bryant & O'Hallaron, *Computer Systems: A Programmer's Perspective* (2e éd.)** | **Chapitre 4** : le Y86 est une ISA « maison » simplifiée ; 4.1.3 Instruction Encoding ; 4.3.1 Organizing Processing into Stages (fetch/decode/execute/memory/write-back) | 01, 02 |
| **Patterson & Hennessy, *Computer Organization and Design – RISC-V Edition*** | 2.5 Representing Instructions ; 2.7 Instructions for Making Decisions ; 2.8 Supporting Procedures (pile, conventions d'appel) ; 4.3 Building a Datapath ; 4.4 A Simple Implementation Scheme ; 4.9 Exceptions | 01, 02, 06 |
| **Parhami, *Computer Arithmetic*** | additionneurs, multiplieurs | évolutions (MUL) |
| **Cours Haggège (ENIT)** (ta version papier, hors dossier) | chap. 3 : contrôle microprogrammé | alternative au contrôle câblé (rapport 02 §7) |
| *Linkers and Loaders*, *Compilers (Dragon book)*, *OSTEP* | — | plus tard : assembleur, compilateur, mini-OS |

Les livres sur le superscalaire, le GPU, CUDA ou les caches multi-cœurs ne servent pas pour IM-1 v1. Garde-les pour IM-2/IM-3.

---

## 9. Liste des rapports

| Fichier | Contenu |
|---|---|
| `00_vue_ensemble.md` | ce document |
| `01_ISA_IM-1.md` | registres, formats d'instructions, opcodes, flags, encodage à la main, convention d'appel |
| `02_microarchitecture_CPU.md` | chemin de données, machine d'états multicycle, signaux de contrôle, banc de test |
| `03_memoire_bus_ES.md` | carte mémoire, BSRAM, décodage d'adresses, registres d'E/S, passage entre horloges |
| `04_video_HDMI_texte.md` | encodeur TMDS maison, sérialisation, mode texte 80×30, police, curseur |
| `05_USB_clavier.md` | câblage, protocole USB low-speed couche par couche, énumération, rapport HID, AZERTY |
| `06_moniteur.md` | logiciel moniteur, commandes, routines, méthode d'assemblage à la main |
| `07_feuille_de_route.md` | phases ordonnées avec critères de validation |
