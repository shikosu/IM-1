# Rapport 15 — La carte d'entrées/sorties (« panel control »)

> Une **deuxième Tang Nano 20K** prend en charge le clavier, la clé USB, l'UART vers le Mac, l'audio, les LEDs et les boutons. Le CPU la voit à travers un **pont de bus** : les adresses `0xF0xx` ne changent pas, donc **tous les programmes existants marchent sans modification**.
> Statut : **v1.1 — 21/12/2026**. Conception décidée avec Téo ; **étape 1 validée sur les vraies cartes** (§13.5) ; **étape 2 (UART sur la carte E/S) validée en simulation et sur les vraies cartes** (§14.6) ; **étape 3 (clavier USB sur la carte E/S) validée en simulation et sur les vraies cartes** (§15.7) ; **étape 4 (son sur la carte E/S) validée en simulation et sur les vraies cartes** (§16.7) : Bad Apple fonctionne, image et son. **étape 5 (deux ports USB, low-speed et full-speed) validée en simulation et sur les vraies cartes** (port 1 : clavier low-speed `0015`, clé full-speed `001B` ; port 2 : appareil reconnu en même temps que celui du port 1, 21/12/2026 ; §17.7). **étape 6 (lecture de secteurs d'une clé USB : BOT + SCSI, registres `DSK_*`) validée en simulation (14 bancs dédiés, §18) et sur les vraies cartes** (§18.8) ; **étape 7 (programme `usb` : `ls` et `cp /usb/… /sd/…`, lecture FAT32 de la clé) validée en simulation (émulateur + banc RTL, §19) ; validée sur les vraies cartes** (§19.8) ; **étape 8 (écriture sur la clé : `cp /sd/NOM /usb/NOM`, `WRITE(10)` + mise à jour de la FAT32 de la clé) validée en simulation (11 scénarios USB, banc RTL avec `fsck.fat`, émulateur avec injection d'erreurs, §20) et sur les vraies cartes le 21/12/2026** (§20.9). Les points encore ouverts sont marqués **[À VÉRIFIER]** (§12).

---

## 1. Décisions prises

| Sujet | Décision |
|---|---|
| Pourquoi | libérer la carte CPU + apprendre le multi-cartes + ajouter des fonctions (clé USB) |
| Part sur la carte E/S | clavier USB, clé USB, UART vers le Mac, audio (ampli de la carte E/S), LEDs, boutons |
| Reste sur la carte CPU | CPU, RAM, VRAM, ROM d'extension, SDRAM, HDMI, **timer** (`0xF020`), **microSD** (tests de vitesse plus tard) |
| Logiciel | les programmes existants doivent marcher **sans modification** |
| Dialogue | **polling** : le CPU demande, la carte E/S répond, elle ne parle jamais la première |
| Liaison | bus **parallèle 8 bits multiplexé** (adresse puis données, octet par octet). Le 16 bits ne rentre pas dans les broches (§5.2) ✅ |
| Topologie | **un bus partagé** par les 3 cartes + 3 fils propres à chaque carte (`REQ`, `ACK`, `RDY_N`). Choix du 11/12 après le comptage des broches (au départ : liaisons séparées) ✅ |
| Horloge | la carte CPU **envoie son horloge** : `clk_pix` 25,2 MHz, arrivée sur la broche 77 (GCLK) de la carte E/S (§7.1) ✅ |
| Reset | S1 de la carte CPU = reset de tout le système, fils `RST_N` et `RDY_N` (§7.2) ✅ |
| USB | **Verilog pur**, 2 ports USB-A, **n'importe quel appareil sur n'importe quel port**, appareils gérés : **clavier + clé** (pas de hub) ; un 2e appareil du même type est **ignoré** |
| Clé | 8 Go, **FAT32** |
| Copie | commande `cp` du moniteur, **clé → SD et SD → clé**, syntaxe `cp /usb/PHOTO.BIN /sd/PHOTO.BIN` ✅ |
| Mesure | oscilloscope Rigol DHO814 (4 voies), **GAO** disponible dans Gowin EDA, pas d'analyseur logique externe |
| Plan | les 7 étapes du §11 |

---

## 2. Vue d'ensemble

```
                 aujourd'hui                                demain (rapport 15)
 ┌──────────── 1 carte ────────────┐     ┌─────── Carte CPU ───────┐         ┌──────── Carte E/S ────────┐
 │ CPU + mémoires + HDMI           │     │ CPU IM-1                │  CLK    │ PLL (USB 48 MHz)          │
 │ clavier USB, UART, SD, audio,   │ ──► │ RAM/VRAM/ROM/SDRAM      │ ──────► │ 2 × PHY USB (low + full)  │
 │ LEDs, boutons, timer            │     │ HDMI, timer, microSD    │  RST_N  │  ├─ clavier (HID)         │
 └─────────────────────────────────┘     │                         │ ──────► │  └─ clé (BOT + SCSI)      │
                                         │ pont de bus ◄═══════════╪═ bus ══►│ UART → Mac (USB-C)        │
                                         │ (maître du bus 8 bits)  │         │                           │
                                         │ (registres distants)    │ RDY_N   │ audio I2S + ampli         │
                                         │                         │ ◄────── │ LEDs, boutons S1 S2       │
                                         └────────────┬────────────┘         └───────────────────────────┘
                                                      │ plus tard : le même bus + 3 fils à elle
                                                      ▼
                                              Carte graphique
```

---

## 3. Ce que la carte CPU gagne vraiment

Il vaut mieux le savoir dès le départ : sur la carte CPU, la mémoire interne (BSRAM) est presque toute prise par la **RAM**, la **VRAM** et la **ROM**, pas par les E/S.

| Ressource | Libéré par la carte E/S | Remarque |
|---|---|---|
| PLL | **rPLL #2** (12 MHz USB) | 1 PLL redevient libre sur 2 |
| BSRAM | **≈ 1 bloc** (FIFO audio, 1 024 mots) | 45/46 → ≈ 44/46. Le grand gain viendra avec la **carte graphique** (VRAM, attributs, image) |
| Logique | hôte USB, UART, I2S, FIFO clavier | utile, mais la logique n'était pas le problème (18 %) |
| Broches | USB D+/D− | les autres (LEDs, ampli, UART) sont reliées à des composants de la carte, pas au connecteur |

Sur la carte E/S, en revanche, **tout est libre** : les 46 BSRAM (tampons USB, FIFO, analyseur GAO) et les 2 PLL.

---

## 4. Répartition des registres

### 4.1 Locaux (restent sur la carte CPU, réponse en 1 cycle comme aujourd'hui)

| Adresses | Contenu |
|---|---|
| `0xF010`–`0xF017` | curseur, mode vidéo, couleurs, `VID_FRAME`, `FB_SHOW`, palette |
| `0xF020` | `TIMER_MS` |
| `0xF050`–`0xF055` | carte microSD (`SD_CTRL`, `SD_DATA`, `SD_STATUS`, `SD_WORD`, `SD_WLAST`) |
| `0xF060`–`0xF062` | SDRAM (`BANK0`, `BANK1`, `SDRAM_STAT`) |
| `0xF0F0` | **`LINK_STAT`** (nouveau) : [0] carte E/S prête (= `RDY_N_ES` inversé), [1] un accès a dépassé le délai (remis à 0 à la lecture) |

### 4.2 Distants (sur la carte E/S, à travers le pont)

| Adresses | Contenu |
|---|---|
| `0xF000`–`0xF002` | clavier : `KBD_STATUS`, `KBD_DATA`, `KBD_LEDS` (**mêmes bits qu'aujourd'hui**, quel que soit le port) |
| `0xF030`–`0xF031` | `LEDS` (LEDs de la carte E/S), `BUTTONS` : [0] S1 **et** [1] S2 de la carte E/S, tous les deux lisibles |
| `0xF040`–`0xF041` | UART vers le Mac |
| `0xF070`–`0xF072` | audio (`AUD_CTRL`, `AUD_DATA`, `AUD_STAT`) |
| `0xF080`–`0xF08F` | **nouveau** : ports USB et disque USB (§8.4) |
| `0xF090`–`0xF093` | **nouveau, étape 1** : `LINK_TEST` (L/É, registre de test 16 bits), `LINK_ID` (L, `0xE501`), `LINK_CNT` (L, transactions reçues), `LINK_ERR` (L, paquets mal formés) |

Règle de décodage : le 2e chiffre hexa de l'adresse (`d_addr[7:4]`) choisit, grâce au paramètre **`REMOTE_MASK`** de `im1r_core` / `im1r_top` (bit n = 1 → les registres `0xF0n0`–`0xF0nF` sont distants) :

```verilog
    wire io_remote = sel_io & REMOTE_MASK[d_addr[7:4]];
```

On déplace donc les registres **étape par étape** en changeant un seul nombre :

| Étape | `REMOTE_MASK` | Distants |
|---|---|---|
| 1 (fait, cartes) | `16'h0208` | `0xF03x` (LEDs, boutons), `0xF09x` (test) |
| 2 (fait, cartes) | `16'h0218` | + `0xF04x` (UART) |
| 3 (fait, cartes) | `16'h0219` | + `0xF00x` (clavier) |
| 4 (fait, cartes) | `16'h0299` | + `0xF07x` (son) |
| 6 | `16'h0399` | + `0xF08x` (USB, disque) |

`REMOTE_MASK = 0` (valeur par défaut de `im1r_core`) redonne exactement l'IM-1 d'avant : tous les anciens bancs de test passent sans changement.

### 4.3 Carte E/S absente : `REMOTE_SAFE` (étapes 2, 3 et 4)

Quand la carte E/S n'est pas là (ou qu'un accès dépasse le délai), le pont répond `0xFFFF` (§6.3). C'est sans danger pour les LEDs et les boutons, mais **dangereux pour l'UART** : `0xFFFF` se lit « un octet est arrivé » (bit 0 de `UART_STATUS`) et `UART_DATA` rend alors `0xFF` : le moniteur croirait recevoir des `0xFF` sans fin et son curseur courrait sur l'écran (constaté en simulation : `tb_uart_mon_nozero`). Le contraire, `0x0000` partout, est **pire** : le bit « émetteur libre » est à 0, et le moniteur, qui recopie chaque caractère sur l'UART, **attend l'émetteur pour toujours** dès son premier caractère (écran vide, constaté en simulation).

Le paramètre **`REMOTE_SAFE`** (même disposition que `REMOTE_MASK` : bit n = registres `0xF0n0`–`0xF0nF`) dit pour quels registres une **lecture ratée** donne une valeur sans danger au lieu de `0xFFFF` :

| Registre | Lecture ratée | Sens |
|---|---|---|
| `UART_STATUS` (`0xF040`) | `0x0002` | aucun octet reçu, émetteur libre : les octets envoyés partent dans le vide, rien ne bloque |
| tout autre registre du groupe (`UART_DATA`…) | `0x0000` | |
| `KBD_STATUS`, `KBD_DATA`, `KBD_LEDS` (`0xF000`–`0xF002`, étape 3) | `0x0000` | aucune touche en attente : `0xFFFF` voudrait dire « FIFO pleine, touches perdues » et chaque lecture de `KBD_DATA` rendrait une touche fantôme `FFFF` (un programme qui s'arrête « à la première touche », comme `tone.asm` ou `play.asm`, s'arrêterait aussitôt : constaté en simulation, `tb_kbd_sys_nosafe`) |
| `AUD_CTRL`, `AUD_DATA`, `AUD_STAT` (`0xF070`–`0xF072`, étape 4) | `0x0000` | FIFO vide, aucun drapeau, aucun volume : `0xFFFF` voudrait dire « FIFO pleine + débordement + sous-débit » et un programme qui attend de la place dans la FIFO (`tone`) resterait bloqué. Avec `0x0000` il continue (sans son) |

`im1r_top` le met à `16'h0091` (son, clavier et UART ; étape 3 : `16'h0011` ; étape 2 : `16'h0010`) ; `im1r_core` le met à 0 par défaut (étape 1 : `0xFFFF`). Le pont a pour cela une sortie `rfail` : 1 quand la dernière lecture a rendu `0xFFFF` parce que la carte était absente ou n'a pas répondu, remise à 0 par une lecture réussie. Les **écritures** vers une carte absente sont déjà ignorées sans attente.

Conséquence pratique : **sans carte E/S, le moniteur démarre et affiche sa bannière et son invite à l'écran** mais n'a plus ni port série (étape 2) ni clavier (étape 3) tant que la carte E/S n'est pas là : au besoin, revenir à `REMOTE_MASK = 16'h0208` (§14.5), ou à `16'h0218` si seul le clavier doit revenir sur la carte CPU (§15.5). Tant que la carte E/S n'est pas **prête** (les ~20 premiers cycles après le reset), les premiers caractères de la bannière peuvent ne pas partir sur le port série. Pour revenir en arrière : `REMOTE_MASK = 16'h0208` dans `im1r_top` (§14.5).

**LEDs de la carte CPU** ✅ : elles ne répondent plus à `0xF030` mais restent physiquement là. On les garde pour le debug **local** (paramètre `LED_MODE` 1 à 4 : CPU arrêté, état USB, santé…), ce qui reste utile si la liaison ne marche pas.

**Lectures qui ont un effet** : lire `KBD_DATA` retire une touche de la FIFO, lire `UART_DATA` consomme un octet, lire `AUD_STAT` remet des drapeaux à 0. Le pont doit donc faire **chaque accès exactement une fois** et **ne jamais réessayer tout seul** après une erreur.

---

## 5. La liaison physique : un bus partagé de 8 bits ✅

### 5.1 Principe

Une Tang Nano 20K n'a pas assez de broches libres pour deux liaisons larges séparées (§5.2). Les trois cartes partagent donc **les mêmes fils** pour l'horloge, le reset et les données, et chaque carte a en plus **3 fils à elle**.

```
               bus partagé : CLK, RST_N, WE, AD[7:0]  (11 fils + masses)
  Carte CPU ═══════════╦═══════════════════════════╦════════════════
   (seul maître)       ║                           ║
        REQ_ES  ──────►║                REQ_GFX  ─►║
        ACK_ES  ◄──────║                ACK_GFX  ◄─║
        RDY_N_ES ◄─────║                RDY_N_GFX◄─║
                       ▼                           ▼
                  Carte E/S                Carte graphique (plus tard)
```

**Pourquoi il n'y a jamais de dispute pour le bus :** seul le CPU lance des transactions (polling). Il active le `REQ` d'**une seule** carte à la fois, et une carte dont le `REQ` reste à 0 ne touche jamais au bus. Il n'y a pas besoin d'arbitre, contrairement aux bus où plusieurs cartes peuvent prendre la parole (PCI, I2C multi-maître).

| Signal | Sens | Fils | Rôle |
|---|---|---|---|
| `CLK` | CPU → toutes | 1 | 25,2 MHz, l'horloge du CPU (§7.1) |
| `RST_N` | CPU → toutes | 1 | reset global, actif bas |
| `WE` | CPU → toutes | 1 | 1 = écriture, 0 = lecture (valable quand un `REQ` est à 1) |
| `AD[7:0]` | **les deux sens** | 8 | l'adresse, puis les données, **octet par octet** |
| `REQ_x` | CPU → carte x | 1 par carte | « cette transaction est pour toi » |
| `ACK_x` | carte x → CPU | 1 par carte | « c'est fait » (écriture) / « voici la réponse » (lecture) |
| `RDY_N_x` | carte x → CPU | 1 par carte | **0 = carte prête**. Actif bas exprès, voir §5.4 |
| **Carte CPU** | | **17** | 11 partagés + 3 pour la carte E/S + 3 pour la carte graphique |
| **Carte E/S** | | **14** | 11 partagés + ses 3 fils |

### 5.2 Le budget de broches (comptage du 11/12/2026)

Source : l'étiquette des broches Sipeed de la Tang Nano 20K. Le connecteur a **34 broches d'E/S**, mais beaucoup sont aussi reliées à un composant de la carte. Utiliser une broche reliée à une LED, à l'ampli ou au HDMI, c'est mettre ce composant sur le bus.

| Groupe | Broches | Aussi relié à | Carte CPU | Carte E/S |
|---|---|---|---|---|
| Libres | 71, 72, 73, 74, 75, 80, 86 | rien | ✅ 7 | ✅ 7 |
| Connecteur LCD (non utilisé) | 25, 26, 27, 28, 29, 30, 31, 48 (`LCD_DE`), 77 (`LCD_CLK`, `GCLKT_1`) | nappe LCD 40 broches | ✅ 9 | ✅ 9 |
| Connecteur LCD, actuel USB | 41 (`LCD_R4`), 42 (`LCD_R3`) | nappe LCD | ✅ 2 (après l'étape 3) | ✅ 2 |
| `LCD_BL` | 49 | rétroéclairage LCD (peut-être un transistor) | ⚠️ **[À VÉRIFIER]** | ⚠️ **[À VÉRIFIER]** |
| EDID | 52, 53 | connecteur HDMI | ❌ HDMI utilisé | réserve |
| Lignes de données SD | 76 (`GCLKC_1`), 85 | lecteur microSD | ❌ SD utilisée | réserve, seulement **sans** carte insérée |
| Ampli audio | 51, 54, 55, 56 | MAX98357A | ❌ à éviter | ❌ audio |
| LEDs | 15 à 20 | 6 LEDs | ❌ debug local | ❌ registre `0xF030` |
| WS2812 | 79 (`GCLKC_0`) | LED RGB | ❌ | ❌ |
| **Utilisables** | | | **18** (+ 49 ?) | **18** (+ 49 ? + réserves) |

Options étudiées :

| Option | Signaux sur la carte CPU | Verdict |
|---|---|---|
| Liaisons séparées 16 bits (30 + 30) | 60 | ❌ |
| Liaisons séparées 8 bits (14 + 14) | 28 | ❌ |
| Liaisons séparées 4 bits (10 + 8) | 18 | possible, mais seulement 4 bits pour la carte graphique |
| **Bus partagé 8 bits** | **17** | ✅ **retenu** : 8 bits pour les deux cartes, 1 broche de rab |

### 5.3 Attribution des broches ✅ (validée le 11/12/2026)

Règle : **le même numéro de broche sur toutes les cartes** pour le bus partagé, ce qui donne un câblage « tout droit » (broche 27 ↔ broche 27, etc.) et moins d'erreurs. Chaque carte fille utilise **80 / 86 / 48** pour ses 3 fils à elle. La carte CPU, qui en a deux jeux, branche le deuxième sur 72 / 71 / 41.

| Signal | Carte CPU | Carte E/S | Carte graphique (plus tard) |
|---|---|---|---|
| `RST_N` | 73 | 73 | 73 |
| `WE` | 74 | 74 | 74 |
| `AD[0]` | 75 | 75 | 75 |
| `CLK` | 77 (sortie par `ODDR`) | 77 (`GCLKT_1`) | 77 (`GCLKT_1`) |
| `AD[1]` … `AD[7]` | 27, 28, 25, 26, 29, 30, 31 | idem | idem |
| `REQ` | `REQ_ES` = 80 | 80 | ← `REQ_GFX` = 72 du CPU |
| `ACK` | `ACK_ES` = 86 | 86 | → `ACK_GFX` = 71 du CPU |
| `RDY_N` | `RDY_N_ES` = 48 | 48 | → `RDY_N_GFX` = 41 du CPU (libre après l'étape 3) |
| USB port 1 (D+ / D−) | 41 / 42 jusqu'à l'étape 3 (libres après) | 41 / 42 (comme ton câblage actuel) | — |
| USB port 2 (D+ / D−) | — | 72 / 71 | — |
| Son : `hp_bck` / `hp_ws` / `hp_din` / `pa_en` (ampli MAX98357A de la carte) | 56 / 55 / 54 / 51 jusqu'à l'étape 4 (puis à 0) | 56 / 55 / 54 / 51 (étape 4, mêmes numéros : c'est la même carte) | — |
| De rab | 42 (après l'étape 3), 49 ? | 49 ?, 52, 53, 76, 85 | |

Pourquoi l'USB n'utilise pas 52/53 ni 76/85 sur la carte E/S : les lignes EDID et SD ont souvent des **résistances de tirage vers le haut** sur la carte. Sur D+ ou D−, une telle résistance ferait croire qu'un appareil est branché (§8.3). **[À VÉRIFIER]** sur le schéma si un jour on a besoin de ces broches.

Pourquoi `CLK` sur **77** : c'est l'entrée **`GCLKT_1`**, une broche d'horloge globale. Le « T » (*true*) est la broche à utiliser pour une horloge simple, non différentielle. Le « C » (*complement*, ici 76) ne sert que pour la deuxième moitié d'une paire différentielle.

### 5.4 Règles électriques

- **Masse commune obligatoire** entre les cartes : au moins 3 ou 4 fils GND répartis le long du bus, et un fil GND **qui longe `CLK`**.
- **Ne jamais relier les broches 5 V** de deux cartes alimentées chacune par son chargeur.
- `CLK` : fils **les plus courts possible**, résistance série ≈ **33 Ω** côté carte CPU. Avec deux cartes filles, l'horloge part en **étoile** depuis la carte CPU (un fil par carte), pas en chaîne.
- `AD[7:0]` est **bidirectionnel**. Si deux cartes conduisent en même temps (bug), deux sorties se court-circuitent. Une résistance série de ≈ 100 Ω sur chaque fil `AD`, côté carte CPU, limite le courant pendant la mise au point **[PROPOSITION]**.
- **Polarités sûres** : avant la configuration du FPGA, ou si une carte est débranchée, ses broches flottent ou sont faiblement tirées vers le haut (**[À VÉRIFIER]** dans la doc Gowin). On choisit donc les polarités et les tirages internes (`PULL_MODE` dans le `.cst`) pour que ce cas veuille toujours dire « rien ne se passe » :

| Signal | Tirage interne, côté qui écoute | Si l'autre carte est absente ou pas encore configurée |
|---|---|---|
| `RDY_N_x` (entrée CPU) | `UP` | lu 1 = **pas prête** → le pont n'envoie rien |
| `ACK_x` (entrée CPU) | `DOWN` | lu 0 = pas de réponse → délai max |
| `REQ` (entrée carte fille) | `DOWN` | lu 0 = pas de demande |
| `RST_N` (entrée carte fille) | `DOWN` | lu 0 = la carte reste en reset |
| `AD[7:0]` (côté CPU) | `UP` | quand personne ne conduit, le bus vaut `0xFF` : une valeur connue, pratique au debug |

---

## 6. Le protocole d'une transaction

Tout est **synchrone** sur `CLK`. Les numéros de cycle ci-dessous sont ceux **vus par la carte E/S**. Les retards exacts de chaque côté (registres d'entrée, fils) seront fixés en simulation avec `tb_link`.

### 6.1 Écriture : `SW` de `0x1234` en `0xF030` (LEDs)

| Cycle | `REQ_ES` | `WE` | Qui conduit `AD` | `AD` | `ACK_ES` |
|---|---|---|---|---|---|
| 1 | 1 | 1 | CPU | `0x30` (adresse) | 0 |
| 2 | 1 | 1 | CPU | `0x12` (octet haut) | 0 |
| 3 | 1 | 1 | CPU | `0x34` (octet bas) | 0 |
| 4 | 0 | – | personne | – | 0 ← la carte écrit son registre |
| 5–6 | 0 | – | personne | – | **1** (2 cycles) |

### 6.2 Lecture : `LW` en `0xF001` (touche `0x0141`)

| Cycle | `REQ_ES` | `WE` | Qui conduit `AD` | `AD` | `ACK_ES` |
|---|---|---|---|---|---|
| 1 | 1 | 0 | CPU | `0x01` (adresse) | 0 |
| 2 | 0 | – | **personne** (silence) | – | 0 ← la carte lit son registre |
| 3 | 0 | – | personne | – | 0 |
| 4–5 | 0 | – | carte E/S | `0x01` (octet haut, 2 cycles) | **1** |
| 6–7 | 0 | – | carte E/S | `0x41` (octet bas, 2 cycles) | **1** |
| 8 | 0 | – | personne (silence) | – | 0 |

### 6.3 Les règles

1. **Un seul conducteur à la fois sur `AD`.** Le CPU conduit pendant son `REQ`. La carte fille conduit **seulement** pendant son `ACK` d'une lecture. Entre les deux, toujours **au moins 1 cycle de silence** (*turnaround*).
2. **`WE` dit combien d'octets suivent** : `REQ` dure 3 cycles en écriture (adresse, haut, bas) et 1 cycle en lecture (adresse seule).
3. **Chaque octet de réponse est tenu 2 cycles.** Le chemin de retour (fil, sortie FPGA, fil, entrée FPGA) mange une partie des 39,7 ns d'une période. Le CPU capture le **2e cycle** de chaque octet, ce qui lui laisse de la marge.
4. Le CPU ne lance la transaction suivante qu'après avoir vu `ACK` **retomber**, plus 1 cycle.
5. **Délai maximum** : sans `ACK` au bout de **1 024 cycles** (≈ 40 µs), le pont rend `0xFFFF`, met `LINK_STAT[1]` à 1 et libère le CPU. Le système ne se fige jamais.
6. Si `RDY_N_x = 1` (carte pas prête), le pont répond **tout de suite** `0xFFFF`, sans rien envoyer sur le bus.
7. **Chaque accès est fait exactement une fois**, sans nouvel essai automatique : certaines lectures ont un effet (§4.2).
8. Une carte dont le `REQ` est à 0 **ignore tout** et ne conduit jamais `AD`.

**Coût** (mesuré en simulation, `tb_link_sys`) : un tour de boucle `SW` + `LW` distants + comparaison ≈ 50 cycles ; **10 cycles** d'attente pour une écriture et **11** pour une lecture (fils de 5 ns), contre 0 en local. Pour le son de Bad Apple (263 mots par image), ça fait ≈ 2 600 cycles sur 840 000, soit ≈ 0,3 % du temps CPU. Pour un secteur USB (256 mots), ≈ 0,1 ms, alors que la clé elle-même met au moins ≈ 0,4 ms à le fournir en full-speed.

### 6.4 Où la carte CPU prend la réponse : `BUS_RX_NEG`

La carte E/S répond sur **son** front montant, c'est-à-dire environ une demi-période après le front montant de la carte CPU (horloge inversée), plus les retards des fils. Selon ces retards, la réponse peut arriver **pile sur** un front de la carte CPU : la bascule qui la prend risque alors de mal la lire.

```
 carte CPU   clk_pix  ‾‾|____|‾‾‾‾|____|‾‾‾‾|____     ↑ = front montant, ↓ = front descendant
                        ↑    ↓    ↑    ↓    ↑
 réponse de la carte E/S ......XXXX=======XXXX======   arrive ≈ T/2 + retards après ↑
 BUS_RX_NEG = 1 : prise sur ↓   (recommandé : la réponse est stable depuis longtemps)
 BUS_RX_NEG = 0 : prise sur ↑   (risqué si les retards totaux s'approchent de T/2 ≈ 20 ns)
```

`tb_link` le vérifie avec un **contrôle des temps d'établissement / de maintien** (2 ns / 1 ns supposés) sur 9 réglages de retards (de 2 à 15 ns par fil) : tout passe avec `BUS_RX_NEG = 1` ; avec `BUS_RX_NEG = 0` et des fils de 10 + 9 ns, la réponse arrive 0,8 ns avant le front et le banc **détecte bien l'erreur**. Sur la carte : si `link_test.asm` trouve des erreurs, la première chose à essayer est de changer `BUS_RX_NEG` (paramètre de `im1r_top`).

**Pour la carte graphique (plus tard)** : 8 bits d'adresse ne suffiront pas pour sa mémoire. Comme elle a son propre `REQ`, elle pourra avoir son propre format de paquet (par exemple 2 ou 3 octets d'adresse). On le décidera dans son rapport.

---

## 7. Horloge et reset

### 7.1 L'horloge

```
 Carte CPU : 27 MHz ─► rPLL #1 ─► 126 MHz ─► CLKDIV ÷5 ─► clk_pix 25,2 MHz ─┬─► CPU, vidéo, pont
                                                                           └─► ODDR ─► broche CLK ─►
 Carte E/S :  CLK 25,2 MHz ─► broche GCLK ─┬─► pont, UART, I2S, LEDs
                                           └─► rPLL ─► ≈ 48 MHz ─► 2 × PHY USB
```

- **Pourquoi 25,2 MHz et pas le 27 MHz du quartz ?** Le bus devient **synchrone** (aucun passage d'horloge à gérer sur la liaison), et le son reste **verrouillé sur l'image** : 15 750 Hz = 25,2 MHz ÷ 1 600, exactement comme aujourd'hui. Bad Apple ne peut pas se décaler.
- **Sortir une horloge sur une broche** : on passe par une primitive **`ODDR`** (entrées D0 = 1, D1 = 0), méthode classique et propre. C'est une primitive du FPGA, donc permise par la règle « from scratch ».
- `CLK` arrive sur la broche **77** de la carte E/S, marquée `GCLKT_1` (horloge globale) sur l'étiquette des broches Sipeed ✅ (§5.3).
- **[À VÉRIFIER]** l'outil IP rPLL de Gowin sait-il fabriquer ≈ 48 MHz à partir de 25,2 MHz ? Si non, on cherchera une autre fréquence d'échantillonnage pour le full-speed (§8.2).

### 7.2 Le reset ✅ (validé le 11/12/2026)

C'est la carte CPU qui fournit l'horloge, c'est donc elle qui décide du reset : c'est le « chef » du système.

1. **S1 de la carte CPU** = reset de **tout le système**, comme aujourd'hui. Il descend `RST_N`.
2. La carte E/S reste en reset tant que `RST_N = 0` **ou** que sa PLL n'est pas verrouillée.
3. Une fois prête, elle met **`RDY_N` à 0**. Le pont n'envoie aucune demande avant.
4. Les appareils USB sont réénumérés après chaque reset : clavier et clé redeviennent prêts quelques centaines de ms plus tard (`KBD_STATUS[1]`, §8.4).
5. Les boutons **S1 et S2 de la carte E/S** sont tous les deux de simples boutons, lisibles en `0xF031`.

---

## 8. L'USB sur la carte E/S

### 8.1 Les couches

```
  ┌──────────────────────────── carte E/S ────────────────────────────┐
  │  port 1 ─► PHY low/full ─┐                                       │
  │                          ├─► transactions ─► énumération ─► classe│
  │  port 2 ─► PHY low/full ─┘   (SETUP, IN,     (descripteurs,  ├─ HID clavier  ─► 0xF000
  │                               OUT, ACK…)     adresse)        └─ stockage BOT ─► 0xF080
  └───────────────────────────────────────────────────────────────────┘
```

### 8.2 Ce qui change par rapport au clavier actuel

| | Clavier (fait) | Clé USB (nouveau) |
|---|---|---|
| Vitesse | low-speed 1,5 Mb/s | **full-speed 12 Mb/s** (la norme l'impose pour le stockage) |
| Échantillonnage | 12 MHz (8 × 1,5) | 48 MHz (4 × 12), à partir du quartz 27 MHz (§17.1) |
| Transferts | *interrupt*, 8 octets | ***bulk*, paquets de 64 octets** |
| Classe | HID (rapport de 8 octets) | **Mass Storage, BOT** : commande (CBW, 31 octets) → données → état (CSW, 13 octets) |
| Commandes | aucune | **SCSI** : `INQUIRY`, `TEST UNIT READY`, `READ CAPACITY(10)`, `READ(10)`, `WRITE(10)`, `REQUEST SENSE` |
| Système de fichiers | — | FAT32 : **déjà dans le moniteur** ✅ |

### 8.3 « N'importe quel appareil sur n'importe quel port »

- Chaque port a son PHY, capable de **low-speed et full-speed**.
- **Détection** : côté hôte, une résistance de **15 kΩ vers la masse sur D+ et sur D−** (déjà en place sur ton câblage ✅). L'appareil tire D+ vers le haut s'il est full-speed, D− s'il est low-speed. Le PHY lit l'état de la ligne au branchement et choisit sa vitesse.
- Après l'énumération, la carte lit le **descripteur d'interface** :
  - classe 3 / sous-classe 1 / protocole 1 → **clavier** → registres `0xF000` ;
  - classe 8 / sous-classe 6 / protocole 0x50 → **clé (SCSI, BOT)** → registres `0xF080` ;
  - autre chose → port marqué « appareil non géré ».
- Deux claviers ou deux clés en même temps : le **deuxième est ignoré** et son port est marqué « non géré » ✅.
- **VBUS** : chaque port reçoit le 5 V de la carte. Une clé peut consommer quelques centaines de mA. **[À VÉRIFIER]** ce que la carte et le chargeur peuvent fournir.

### 8.4 Registres USB (réalisés à l'étape 6, détail au §18.2)

| Adresse | Nom | Accès | Description |
|---|---|---|---|
| `0xF080` | `USB_PORTS` | L | pour chaque port (octet bas = port 1, octet haut = port 2) : [0] connecté, [1] full-speed, [3:2] type (0 rien, 1 clavier, 2 clé, 3 non géré), [4] prêt (clavier : scrutation en cours ; clé : configurée ; étape 5, §17.1) |
| `0xF081` | `DSK_STAT` | L | [0] prête, [1] occupé, [2] erreur (code dans `DSK_ERR`), [3] clé présente |
| `0xF082` | `DSK_CMD` | É | 1 = lire le secteur `DSK_LBA` dans le tampon ; 2 = **écrire** le tampon d'émission dans le secteur `DSK_LBA` (étape 8, §20) |
| `0xF083`–`0xF084` | `DSK_LBA_LO` / `_HI` | L/É | numéro de secteur sur 32 bits |
| `0xF085` | `DSK_DATA` | L | **lecture** : tampon de réception de 256 mots (512 octets), pointeur qui avance à chaque lecture ; **écriture** (étape 8) : tampon d'émission de 256 mots, pointeur qui avance à chaque écriture |
| `0xF086` | `DSK_PTR` | L/É | pointeur du tampon (écrire = le placer ; 8 bits) |
| `0xF087`–`0xF088` | `DSK_SIZE_LO` / `_HI` | L | nombre de secteurs de la clé (`READ CAPACITY` + 1) |
| `0xF089` | `DSK_ERR` | L | `{sense key, code}` de la dernière commande (§18.3) |
| `0xF08A` | `DSK_DBG` | L | débogage : état du moteur BOT (§18.2) |

Avec ces registres, le moniteur voit la clé comme **un disque de secteurs de 512 octets**, exactement comme la carte SD. Toute la partie FAT32 sert telle quelle.

---

## 9. La commande `cp`

```
 cp /usb/PHOTO.BIN /sd/PHOTO.BIN       clé → carte SD
 cp /sd/JEU.IMX    /usb/JEU.IMX         carte SD → clé
```

Syntaxe choisie par Téo ✅ : des chemins qui commencent par `/usb/` ou `/sd/`. Sans préfixe, on garde le comportement actuel (carte SD).

Principe : le code FAT32 du moniteur reçoit un paramètre **« disque »**, et deux pilotes de secteurs prennent sa place en dessous :

```
            FAT32 du moniteur (existant, rapport 08 M6 : lecture + écriture en flux)
                 │ lire_secteur(disque, LBA, tampon) / écrire_secteur(...)
        ┌────────┴────────┐
   disque /sd :        disque /usb :
   SPI local 0xF050    registres distants 0xF080
```

Place : la ROM d'extension (`0x9000`) utilise 1 289 mots sur 4 096. Le pilote USB et `cp` devraient y tenir **[À VÉRIFIER]**.

Fini quand : copie de 100 Ko dans les deux sens, `cmp` identique sur le Mac, et `fsck_msdos -n` sans erreur **sur les deux supports**.

> **Réalisation à l'étape 7 (§19)** : plutôt que de modifier la ROM du moniteur (ce qui demanderait de changer la ROM de la **carte CPU** et de la resynthétiser), la copie `/usb → /sd` est un **programme** `usb.imx` lancé par `run usb.imx`, avec son mini-interpréteur (`ls`, `cp /usb/NOM.EXT /sd/NOM.EXT`). Le sens **SD → clé** (écriture : `WRITE(10)` + mise à jour de la FAT) et la syntaxe `/usb/…` **dans le moniteur lui-même** ne sont **pas** faits à l'étape 7 (faits depuis : §20 et §21).

---

## 10. Débogage

| Outil | Pour quoi |
|---|---|
| **Rigol DHO814 (4 voies)** | `CLK` côté carte E/S (forme, rebonds), puis `REQ` + `ACK` + 1 bit de `DATA` ; D+ et D− d'un port USB |
| **GAO** (analyseur logique intégré de Gowin) | voir les 30 signaux du bus **à l'intérieur** du FPGA de la carte E/S, où les BSRAM sont libres. Sur la carte CPU, presque impossible : BSRAM pleines. Disponible dans le Gowin EDA de Téo ✅ |
| Analyseur logique bon marché (8 voies, 24 MHz) | utile pour l'UART et l'USB low-speed seulement : **trop lent** pour un bus à 25 MHz |
| `link_test.asm` (à écrire à l'étape 1) | écrit puis relit un registre de test de la carte E/S en boucle, compte les erreurs, affiche le résultat à l'écran |
| Simulation | un banc `tb_link` avec **les deux cartes** dans la même simulation, avant tout essai réel |

---

## 11. Plan de construction

| Étape | Contenu | Fini quand |
|---|---|---|
| 1 ✅ cartes | Liaison + horloge + reset ; LEDs, boutons et un registre de test distants | `link_test.asm` : 1 048 576 écritures/relectures, **0 erreur** (11/12/2026) ; S1/S2 lus |
| 2 ✅ cartes | UART vers le Mac déplacé | `im1send.py` charge un programme par l'USB-C de la **carte E/S** (§14) ; `hello`, `link_test`, cube et `play` essayés le 12/12/2026 (§14.6) |
| 3 ✅ cartes | Clavier low-speed déplacé (port 1) | on tape au clavier branché sur la carte E/S ; `link_test`, `tone`, `play` comme avant (12/12/2026, §15.7) |
| 4 ✅ cartes | Audio déplacé | Bad Apple de bout en bout : **0 coupure**, son toujours synchrone. Simulation : flux continu de 1 400 mots sans un trou, trames espacées de 1 600 cycles exactement (§16) ; essayé sur les cartes le 12/12/2026 : Bad Apple joué, image et son (§16.7) |
| 5 ✅ cartes | PHY full-speed + détection de vitesse, 2 ports | `USB_PORTS` juste ; clavier qui marche **sur les 2 ports**. Simulation : 9 scénarios `tb_usb5_*` (§17.2) ; essayé sur les cartes le 13/12/2026 : clavier LS `0015` et clé FS `001B` sur le port 1 ; le 21/12/2026 : port 2 câblé, les deux appareils reconnus ensemble (§17.7) |
| 6 ✅ cartes (port 1) | Clé : énumération, BOT, SCSI | lire le secteur 0 de la clé et l'afficher, taille de la clé juste. Simulation : 9 bancs `tb_usb6u_s*` (hôte seul) + 5 bancs `tb_usb6_*` (CPU + carte E/S), §18.4 ; essayé sur les cartes le 13/12/2026 (§18.8) |
| 7 ✅ cartes | Pilote disque `/usb` + commande `cp`, **lecture** (programme `usb.imx`, §19) | §9 « fini quand » (sens clé → SD) ; copie d'un `.txt` réussie sur les cartes le 13/12/2026 (§19.8) ; gros fichier et `cmp` sur le Mac encore à faire |
| 8 ✅ cartes (port 1) | **Écriture** sur la clé : `WRITE(10)` + FAT32 (`cp /sd/… /usb/…` dans `usb.imx`, §20) | §9 « fini quand » (sens SD → clé) ; essayé sur les cartes le 21/12/2026 (§20.9) |
| 9 ✅ simulation | `ls /usb` et `cp /usb/…` au prompt du moniteur (§21) | les commandes se tapent sans `run usb.imx` ; ROM changée : **resynthèse de la carte CPU**, à essayer sur les cartes (§21.5) |

Après l'étape 4, la carte CPU n'a plus ni hôte USB actif ni FIFO du son (la synthèse les retire : `REMOTE_MASK[0]` et `[7]`) : resynthèse, et contrôle des BSRAM dans le rapport de Gowin (un bloc de moins que pendant l'étape 3).

---

## 12. Points ouverts

| # | Point | Qui |
|---|---|---|
| 2 | Broche 49 (`LCD_BL`) : directe vers la nappe, ou derrière un transistor ? | schéma Sipeed |
| 3 | État des broches Gowin pendant la configuration (tirage faible vers le haut ?) | doc Gowin (UG289 / datasheet GW2AR) |
| 4 | rPLL : ≈ 48 MHz à partir de 25,2 MHz ? | ✅ étape 5 : **non** à partir de 25,2 MHz (fréquence de comparaison trop basse), **oui à partir du quartz 27 MHz de la carte E/S** : ÷9 → 3 MHz, ×16 = 48 MHz, VCO 768 MHz (`IDIV_SEL=8`, `FBDIV_SEL=15`, `ODIV_SEL=16`) ; à confirmer par le journal de Gowin (§17.4) |
| 5 | Courant disponible sur VBUS pour la clé | schéma + mesure |
| 6 | Place dans la ROM d'extension : 1 304 mots utilisés sur 4 096 (21/12/2026). `usb.imx` entier n'y tient pas ; une commande du moniteur pourrait le lancer depuis la SD | si voulu |
| 16 | Étapes 6 et 8 : les deux tampons de secteur sont bien inférés en BSRAM (3 blocs en tout avec la FIFO du son, §20.7) | ✅ |
| 17 | Étape 6 : vraies clés : délai de mise en route (`TEST UNIT READY` en boucle, 100 ms entre deux essais), clés qui répondent `STALL` à `READ CAPACITY` ou au `CBW`, lecteurs de cartes sans carte (restent « présents, pas prêts ») | 1er essai de l'étape 6 |
| 18 | Étape 6 : pas de `CLEAR_FEATURE(ENDPOINT_HALT)` : tout `STALL` provoque un reset du bus et une ré-énumération (robuste mais ≈ 1 s) ; un vrai « clear halt » peut venir plus tard | optionnel |
| 19 | Étape 7 : vitesse réelle de `cp /usb → /sd` (lecture clé à travers le pont E/S + écriture SD), et clés avec FAT32 « exotiques » (partition ≠ type 0B/0C, noms longs seuls, sous-dossiers : non gérés) | 1er essai de l'étape 7 |
| 20 | Étape 7 : `fs_pname` du moniteur acceptait des caractères interdits en FAT (`*`, `?`…), donc `cat`, `rm`, `run`, `vi` et l'API aussi | ✅ écrit et testé dans l'émulateur le 21/12/2026 (§21) : le moniteur répond `nom 8.3 invalide` ; actif après la resynthèse de la carte CPU |
| 7 | Résistances série (33 Ω `CLK`, 100 Ω `AD`) : utiles ou pas ? | oscilloscope, étape 1 |
| 9 | Des `FFFF` rares sur `BUTTONS` pendant qu'on **appuie** sur S1/S2 de la carte E/S (contact des fils sur la breadboard ?) | 12/12 : aucun `FFFF` sur 9 changements d'état avec la liaison de l'étape 2 ; à surveiller |
| 12 | `es_ref.sdc` (étape 3) : le nom d'horloge de la carte CPU, `pll_usb/CLKOUT.default_gen_clk`, **n'existe pas sur la carte E/S** (Gowin : « TA2004 Cannot get clock with name », 12/12/2026) : la ligne est retirée, `es_ref.sdc` ne contient plus que `bus_clk` et `clk27`. À la synthèse de l'étape 3, regarder dans le rapport de timing (Clock Summary) quelles horloges existent ; s'il y a de faux « Setup violated » entre le bus et l'USB, relever le nom de l'horloge 12 MHz et l'ajouter comme 3e groupe | à la synthèse de l'étape 3 |
| 13 | Étape 3 : l'hôte USB de la carte CPU ne servait plus (rien n'est branché sur ses broches 41 / 42) mais restait dans la carte CPU ; sa **LED 5** (clavier énuméré, `LED_MODE 4`) reste éteinte. **Étape 4** : `REMOTE_MASK[0] = 1` tient cet hôte en reset (broches relâchées) et la synthèse en retire la logique | ✅ écrit (étape 4) ; à confirmer dans le rapport de Gowin après la resynthèse |
| 14 | Étape 4 : les broches du son (56, 55, 54, 51) ont été relevées dans un projet public et marchent sur la carte CPU ; la carte E/S est la même carte, donc les mêmes numéros, mais à confirmer au premier essai (oscilloscope : BCLK 504 kHz sur 56, WS 15,75 kHz sur 55) | 1er essai de l'étape 4 |
| 15 | Étape 4 : sur la carte E/S, BCLK et WS tournent dès que l'horloge du bus arrive (reset de mise sous tension seulement, comme la carte CPU) : vérifier à l'oreille qu'il n'y a pas de craquement à la mise sous tension ni à l'appui sur S1 de la carte CPU | 1er essai de l'étape 4 |
| 10 | Débit de l'UART déplacée : fonctionne avec la fenêtre par défaut (2), 1322 mots en 10,7 s ; pas de réglage nécessaire | ✅ réglé le 12/12/2026 |
| 11 | Détection automatique du port de `im1send.py` avec plusieurs cartes branchées : réécrite le 21/12/2026 (tous les ports UART essayés en même temps pendant 4 s, ports JTAG `…0` écartés, port occupé par `screen` signalé, deux moniteurs signalés). Testée avec de faux ports (`outils/test_im1send.py`) | ✅ écrit ; **à essayer sur les cartes** |

Réglés le 11/12/2026 : `BUS_RX_NEG = 1` marche sur les vraies cartes (étape 1), syntaxe de `cp`, reset, horloge 25,2 MHz sur la broche 77, deuxième appareil ignoré, GAO disponible, **bus partagé 8 bits**, attribution des broches, cartes alignées sur la breadboard.

---

## 13. Étape 1 : ce qui est fait et comment l'essayer

### 13.1 Les fichiers

| Fichier | Rôle |
|---|---|
| `im1_ref.v` | **carte CPU** : nouveau module `im1r_bridge` (§10c du fichier), `im1r_core` (paramètres `REMOTE_MASK`, `BUS_RX_NEG`, registre `LINK_STAT` `0xF0F0`), `im1r_top` (ports du bus, horloge inversée sur la broche 77) |
| `im1_ref.cst` | + les 13 broches du bus (fin du fichier) |
| `es/es_ref.v` | **carte E/S** : `im1es_link` (esclave du bus), `im1es_core` (registres, LEDs), `im1es_ws_off`, `im1es_top` |
| `es/es_ref.cst`, `es/es_ref.sdc` | brochage et horloges de la carte E/S |
| `es/im1_es.gprj` | **projet Gowin de la carte E/S** (à ouvrir tel quel) |
| `tb_link.v` | bancs : `tb_link`, `tb_link_sys`, `tb_link_absent`, `tb_link_prog`, `tb_link_prog_fault` (dans `run_tests.sh`) |
| `exemples/link_test.asm` | **le test sur les cartes** |
| `exemples/link_sim.asm` | petit programme des bancs `tb_link_sys` / `tb_link_absent` |

### 13.2 Ce que les bancs vérifient

| Banc | Vérifie |
|---|---|
| `tb_link` | pont + carte E/S avec des **retards de fils** (9 réglages), ≈ 4 700 transactions aléatoires : valeurs, compteurs, LEDs, boutons ; **aucune collision** sur `AD` ; temps d'établissement / maintien ; **délai maximum** (≈ 1 024 cycles, `0xFFFF`, `LINK_STAT[1]`, remise à 0) ; **carte pas prête** (réponse en 1 cycle, rien sur le bus) ; un réglage piégé doit échouer |
| `tb_link_sys` | le **vrai CPU** exécute `link_sim.asm` : 200 écritures/relectures, `LINK_ID`, `LINK_CNT` = 405, boutons, LEDs (broches de la carte E/S), un registre local (`VID_COLORS`) marche toujours |
| `tb_link_absent` | même programme **sans** carte E/S : lectures `0xFFFF`, aucune attente de 40 µs, le programme va au bout |
| `tb_link_prog` | le **moniteur** + `link_test.asm` raccourci (2 × 200 tours) : « RESULTAT : OK », bouton S1 → LEDs 0-2 de la carte E/S, une touche UART termine |
| `tb_link_prog_fault` | idem avec le fil **`AD[3]` coupé** : le programme le voit (`LINK_ID = 0808`, « ERREUR bit : ecrit 0001 lu 0808 ») et finit par « RESULTAT : ECHEC » |

Tous les anciens bancs passent toujours (`./run_tests.sh`).

### 13.3 Câblage (cartes alignées sur la breadboard)

| Fil | Broche carte CPU | Broche carte E/S |
|---|---|---|
| `CLK` | 77 | 77 |
| `RST_N` | 73 | 73 |
| `WE` | 74 | 74 |
| `AD[0]` … `AD[7]` | 75, 27, 28, 25, 26, 29, 30, 31 | mêmes numéros |
| `REQ` | 80 | 80 |
| `ACK` | 86 | 86 |
| `RDY_N` | 48 | 48 |
| **GND** | au moins 3 fils GND, dont un qui longe `CLK` | |
| 5 V | **jamais relié** | |

Conseils : fils les plus courts possible ; d'abord **sans** les résistances série (33 Ω sur `CLK`, 100 Ω sur `AD`), on les ajoutera seulement si l'oscilloscope montre des rebonds ou si `link_test` trouve des erreurs.

### 13.4 Mise en route, dans l'ordre

1. **Carte CPU** : remplacer `im1_ref.v` et `im1_ref.cst` du projet Gowin `FPGA/im1` (versions de ce jour), synthèse, programmation. Sans carte E/S, l'IM-1 marche comme avant (les lectures de `0xF030` rendent `0xFFFF`).
2. **Carte E/S** : ouvrir `es/im1_es.gprj` dans Gowin, synthèse, programmation (en flash, pour qu'elle redémarre seule). Seule : la **LED 0** clignote (quartz local), les autres sont éteintes (pas d'horloge du bus, reset maintenu).
3. Couper les deux alimentations, câbler (§13.3), rallumer. LEDs de la carte E/S : **0 et 1 clignotent, 2 et 3 allumées** = horloge reçue, reset relâché, carte prête.
4. `python3 outils/im1send.py exemples/link_test.asm --follow` : attendre « RESULTAT : OK » (environ 3 s), appuyer sur S1 / S2 de la carte E/S (ses LEDs suivent), Ctrl-C pour finir.
5. À l'oscilloscope (DHO814) : `CLK` côté carte E/S (forme, rebonds), puis `CLK` + `REQ` + `ACK` + `AD[0]` pendant `link_test`.

Si ça ne marche pas : les messages de `link_test` disent quoi vérifier (carte pas prête → `CLK`, `RST_N`, `RDY_N`, masse ; mauvais `LINK_ID` ou erreurs de bits → fils `AD`, `ACK`). En cas d'erreurs rares et aléatoires : changer `BUS_RX_NEG` (§6.4).

### 13.5 Résultat sur les vraies cartes (11/12/2026)

`link_test.asm` : **« RESULTAT : OK, la liaison est juste »** : `LINK_ID = E501`, 32 motifs de bits, 16 × 65 536 écritures puis relectures **sans une erreur**, 0x0729 ms = 1,8 s (≈ 21 cycles par paire écriture/lecture, comme en simulation : 10 cycles d'attente par écriture, 11 par lecture). Boutons S1/S2 lus. Réglage `BUS_RX_NEG = 1`, sans résistances série.

Trois fils étaient sur la **mauvaise broche** au premier essai ; les symptômes sont une bonne grille de diagnostic :

| Symptôme | Cause | Fil |
|---|---|---|
| seule la LED 0 de la carte E/S clignote | pas d'horloge du bus | `CLK` (77) |
| `LINK_STAT = 0000`, « carte E/S PAS PRETE » | la carte CPU voit `RDY_N` à 1 (tirage vers le haut) | `RDY_N` (48) |
| lectures justes (`LINK_ID`, boutons) mais **toutes les écritures rejetées** (`LINK_ERR` ≈ `LINK_CNT`, test de 47 s au lieu de 3 s à cause des délais maximum) | la carte E/S ne voit jamais `WE` | `WE` (74) |

Reste un point : quelques `FFFF` sur `BUTTONS` quand on appuie sur les boutons (§12, point 9).

---

## 14. Étape 2 : l'UART sur la carte E/S

**But :** le câble USB-C de la **carte E/S** devient le port série du Mac (`im1send.py`, moniteur). La carte CPU n'a plus besoin du Mac que pour s'alimenter et se programmer.

### 14.1 Ce qui change

| Où | Quoi |
|---|---|
| `im1r_top` (carte CPU) | `REMOTE_MASK = 16'h0218` (`0xF04x` distant), `REMOTE_SAFE = 16'h0010` (§4.3) |
| `im1r_bridge` | nouvelle sortie `rfail` (lecture ratée) |
| `im1r_core` | paramètre `REMOTE_SAFE` ; une lecture distante ratée d'un registre concerné rend la valeur sans danger (§4.3) |
| `es/es_ref.v` | `im1es_uart` (copie de `im1r_uart` : 8N1, 115 200 bauds, FIFO de réception de 16 octets, `CLKS_PER_BIT = 219` sur l'horloge du bus) ; registres `0xF040` (`UART_STATUS` : [0] octet reçu, [1] émetteur libre) et `0xF041` (`UART_DATA`) ; ports `uart_tx`, `uart_rx` |
| `es/es_ref.cst` | `uart_tx` 69, `uart_rx` 70 (comme sur la carte CPU : même BL616) |

La **carte CPU garde son UART** (le module et les broches 69/70 restent) mais il n'est plus adressé : `uart_tx` reste au repos à 1. C'est ce qui permet de revenir en arrière en changeant un seul paramètre (§14.5).

**Lecture de `UART_DATA`** : elle retire l'octet de la FIFO, donc elle doit arriver **une seule fois**. L'esclave de la carte E/S prend `reg_rdata` sur le même front que le retrait (l'octet renvoyé est celui d'**avant** le retrait) ; le pont ne réessaie jamais (§4.2). `tb_uart_sys` le vérifie avec trois lectures de suite.

### 14.2 Ce que les bancs vérifient

| Banc | Vérifie |
|---|---|
| `tb_uart_sys` | le **vrai CPU** exécute `uart_sim.asm` ; le banc joue le Mac : « ABC » reçu, **chaque lecture de `UART_DATA` retire exactement un octet** (`A`, `B`, `C`, puis FIFO vide), états de `UART_STATUS`, émission de `0x55` et `0xA7` sur le `TX` de la carte E/S ; le port UART de la carte CPU ne bouge pas |
| `tb_uart_sys_absent` | sans carte E/S : `UART_STATUS` se lit `0x0002` et `UART_DATA` `0x0000` (jamais `0xFFFF`), aucune émission, aucune attente |
| `tb_uart_mon` | le **moniteur** piloté par l'UART de la carte E/S comme `im1send.py` (2 lignes d'avance) : `e 2000` + 120 mots aléatoires (**écho exact octet par octet**, RAM relue), puis `e 1100` + `hello.asm` et `g 1100` : « Hello, World! » (≈ 5 min de simulation) |
| `tb_uart_mon_absent` | sans carte E/S, le moniteur affiche sa bannière et son **invite `>`** (curseur à 82), puis le curseur **reste immobile** : ni blocage sur l'UART, ni octet fantôme |
| `tb_uart_mon_nozero` | **contrôle négatif** : même banc avec `REMOTE_SAFE = 0` : le curseur court (139 → 161 en 3 ms, 79 cases `0xFF` à l'écran). Le banc voit donc bien le défaut que `REMOTE_SAFE` corrige |

### 14.3 Câblage et alimentation

Rien à changer sur le bus (§13.3). Maintenant :

| Câble | Va à | Sert à |
|---|---|---|
| USB-C de la **carte E/S** | Mac | **port série** (`im1send.py`) + alimentation de la carte E/S |
| USB-C de la **carte CPU** | Mac (ou chargeur) | alimentation + **programmation Gowin** (JTAG) de la carte CPU |

Les deux masses sont reliées par les fils GND du bus. `im1send.py` cherche le bon port tout seul (l'échec avec deux cartes branchées, observé le 12/12, a conduit à réécrire cette recherche le 21/12 ; à essayer sur les cartes). S'il ne trouve pas, il dit pourquoi pour chaque port, par exemple « occupé par screen ». Sinon : `--list`, puis `-p /dev/cu.usbserial-…1` : **c'est le port de la carte E/S** (celui qui finit par 1 ; le 0 est le JTAG).

### 14.4 Mise en route, dans l'ordre

1. **Carte E/S** d'abord : ouvrir `es/im1_es.gprj` (nouvelle version avec l'UART), synthèse, programmation **en flash**.
2. **Carte CPU** : `im1_ref.v` et `im1_ref.cst` du projet `FPGA/im1` (versions de ce jour), synthèse, programmation.
3. Brancher le Mac à la carte E/S, allumer les deux cartes. Le moniteur doit afficher son invite `>` à l'écran HDMI **et** envoyer sa bannière sur le port série de la carte E/S (`screen` ou `im1send.py --list`).
4. `python3 outils/im1send.py exemples/hello.asm` : « Hello, World! ». Puis `exemples/link_test.asm --follow` : toujours « RESULTAT : OK ».
5. Essayer un gros programme (`CUBE.IMX`, `play.asm`…) : si l'envoi perd des octets, régler `--window` (§12, point 10).

### 14.5 Si ça ne marche pas : retour en arrière
- Rien à l'écran ni sur le port série : vérifier d'abord les LEDs de la carte E/S (0 et 1 clignotent, 2 et 3 allumées). Si oui mais pas de texte, vérifier que le Mac est branché à la carte **E/S** et pas à la carte CPU.
- Pour **revenir à l'UART sur la carte CPU** : mettre `REMOTE_MASK = 16'h0208` (et `REMOTE_SAFE = 16'h0000`) dans `im1r_top`, resynthétiser la carte CPU. La carte E/S peut rester telle quelle.

### 14.6 Résultat sur les vraies cartes (12/12/2026)

Cartes câblées comme au §13.3, Mac branché à l'USB-C de la **carte E/S**, `REMOTE_MASK = 16'h0218`, `REMOTE_SAFE = 16'h0010`, port forcé avec `-p`.

| Essai | Résultat |
|---|---|
| `hello.asm` | 24/24 mots, écho vérifié, « Hello, World! » |
| `link_test.asm` | 1322 mots en 10,7 s, écho vérifié ; `LINK_STAT = 0001`, `LINK_ID = E501`, 32 motifs OK, **0 erreur** sur 16 × 65 536 écritures/relectures, 0729 ms ; deux essais |
| Boutons S1/S2 de la carte E/S | les LEDs suivent S1, S2 et les deux ; lignes `BUTTONS` 0000, 0001, 0002, 0003 ; **aucun `FFFF`** ; Ctrl-C (octet reçu par l'UART distante) termine le programme (« fin du test ») |
| Cube et `play.asm` | marchent |

À noter :
- L'écran HDMI reste sur la **carte CPU** (la carte E/S n'a pas de vidéo) : rien à l'écran quand on branche l'HDMI sur la carte E/S est normal.
- LEDs de santé de la carte E/S : 0 et 1 clignotent, 2 et 3 allumées, et **4 reste allumée** : le moniteur interroge `UART_STATUS` en continu, l'activité ne s'arrête donc jamais. (Pour cette raison la LED 4 ne veut plus dire « activité » à partir de l'étape 3 : voir §15.)
- Sans `-p`, `im1send.py` n'a pas trouvé le port (§12, point 11).
- Le message « le programme n'a pas rendu la main » à la fin de `link_test.asm` est normal tant qu'aucune touche (clavier de la carte CPU ou octet UART) n'a été reçue.

---

## 15. Étape 3 : le clavier USB sur la carte E/S

### 15.1 Ce qui change

- **Le clavier (`0xF000` `KBD_STATUS`, `0xF001` `KBD_DATA`, `0xF002` `KBD_LEDS`) passe sur la carte E/S** : `REMOTE_MASK = 16'h0219`, `REMOTE_SAFE = 16'h0011` dans `im1r_top`. Les registres gardent **exactement les mêmes bits** qu'avant : `KBD_STATUS` = [0] touche en attente, [1] clavier énuméré, [2] FIFO pleine et touche perdue (remis à 0 par la lecture) ; `KBD_DATA` = `{modificateurs, code}`, une lecture **retire** une touche (0 si la FIFO est vide) ; `KBD_LEDS` mémorisé seulement. Le moniteur, `CLAVIER.IMX`, `tone`, `play`… n'ont pas à changer.
- **L'hôte USB (couches 1 à 4) est copié sur la carte E/S**, tel quel, par `outils/mk_es_usb.py` : il lit les sections 8, 9 et 10 de `im1_ref.v` (déjà validées sur les cartes) et écrit `es/usb_kbd_es.v` (modules `im1es_usb_phy`, `im1es_usb_xact`, `im1es_usb_kbd`, noms changés pour que les deux fichiers se compilent ensemble). **Une seule source à corriger : `im1_ref.v`** ; `run_tests.sh` vérifie que `es/usb_kbd_es.v` est à jour.
- **Sur la carte E/S** : une PLL (`pll_usb`, 27 MHz du quartz de cette carte → 12 MHz, même réglage que la carte CPU), l'hôte USB sur 12 MHz, et la FIFO de 16 touches sur l'horloge du bus, avec la même poignée de main « toggle » que sur la carte CPU. Le reset du domaine USB = PLL verrouillée **et** `RST_N` à 1 : le reset de la carte CPU (S1) relance donc l'énumération, comme avant.
- **Nouvelles broches de la carte E/S** : `usb_dp` = **41**, `usb_dm` = **42** (`es_ref.cst`).
- **LED 4 de la carte E/S** : elle ne veut plus dire « activité » (elle restait allumée en permanence depuis l'étape 2) mais **« clavier USB branché et énuméré »**. Légende complète : [0] quartz local, [1] horloge du bus, [2] reset relâché, [3] prête, **[4] clavier énuméré**, [5] paquets mal formés. Quand un programme écrit `0xF030`, les LEDs sont à lui.

### 15.2 Ce que les bancs vérifient

| Banc | Ce qu'il prouve |
|---|---|
| `tb_kbd_sys` | `exemples/kbd_sim.asm` sur le CPU, **faux clavier branché sur les broches USB de la carte E/S** : énumération vue par `KBD_STATUS` (`0002`), 3 touches (`0004`, `021D` avec Maj, `0028`) retirées **une par lecture** (`0003` puis `0002`), 20 touches d'un coup : FIFO de 16 pleine, bit 2 à 1 (`0007`), **remis à 0 par la lecture** (`0003`), les 16 premières touches lues dans l'ordre (`0010`…`001F`), la 17e lecture rend `0000`, `KBD_LEDS` écrit puis relu (`1234`), LED 4 de la carte E/S allumée |
| `tb_kbd_sys_absent` | le même programme **sans carte E/S** : tout se lit `0000`, rien ne bloque, jamais `FFFF` |
| `tb_kbd_sys_nosafe` | **contrôle négatif** : même banc avec `REMOTE_SAFE = 0010` (sans le bit du clavier) : `KBD_STATUS` et `KBD_LEDS` rendent `FFFF`. Le banc voit donc bien le défaut que le bit corrige |
| `tb_kbd_mon` | le **vrai moniteur**, tapé **au clavier USB de la carte E/S** : `e 2000`, deux mots (`1234`, `ABCD`), ligne vide ; écho exact lu sur l'UART de la carte E/S, RAM relue (`2000` = `1234`, `2001` = `ABCD`) |
| `tb_uart_mon_absent3` | le moniteur **sans carte E/S** avec `REMOTE_MASK = 0219` : invite affichée, curseur immobile, aucune case `0xFF` à l'écran |

Tous les anciens bancs de l'étape 1 et 2 passent sans changement (`REMOTE_MASK` de `im1r_core` vaut toujours 0 par défaut).

### 15.3 Câblage : déplacer le connecteur USB-A

Le connecteur USB-A de la carte CPU (D+ → broche **41**, D− → broche **42**, une résistance de 15 kΩ vers la masse sur chacun) passe sur la carte E/S, **sur les mêmes numéros de broches** :

| Fil du connecteur USB-A | Maintenant, sur la carte E/S |
|---|---|
| D+ | broche **41** |
| D− | broche **42** |
| 15 kΩ D+ → GND et 15 kΩ D− → GND | ils suivent le connecteur (ce sont les mêmes que sur ton montage actuel) |
| VBUS (5 V du connecteur) | prévu : une sortie 5 V de la carte E/S. **Constaté (§15.7) : la broche 5 V de la carte E/S ne fournit pas de 5 V** ; VBUS est donc pris sur le **5 V de la carte CPU** (voir la note ci-dessous) |
| GND | un GND de la carte E/S |

À faire **cartes hors tension** (§5.4 : ne jamais relier les deux 5 V). Les broches 41 / 42 de la carte CPU restent **sans rien branché** : ne pas laisser le connecteur relié aux deux cartes en même temps, les deux hôtes USB se battraient sur D+ et D−.

**VBUS pris sur la carte CPU (montage réellement utilisé).** Seuls D+, D− et GND du connecteur vont sur la carte E/S ; VBUS va sur la broche 5 V de la carte CPU. Ça ne contredit pas la règle « ne jamais relier les 5 V de deux cartes » : le 5 V de la carte CPU n'alimente ici que le clavier, il n'est relié à aucune broche 5 V de la carte E/S. Deux conséquences : le **GND doit être commun** aux deux cartes (il l'est : ≥ 3 fils de masse), et le clavier n'est alimenté que quand la carte CPU l'est.

### 15.4 Mise en route, dans l'ordre

1. **Carte E/S** : ouvrir `es/im1_es.gprj` (il contient maintenant **deux** fichiers Verilog : `es_ref.v` et `usb_kbd_es.v` ; s'il manque, Project → Add File), synthèse, programmation **en flash**. Regarder dans le rapport de timing quelles horloges Gowin a trouvées (§12, point 12).
2. **Carte CPU** : `im1_ref.v` du projet `FPGA/im1` avec `REMOTE_MASK = 16'h0219` et `REMOTE_SAFE = 16'h0011` dans `im1r_top`, synthèse, programmation.
3. Cartes hors tension : déplacer le connecteur (§15.3), puis tout rallumer. LEDs de la carte E/S : **0 et 1 clignotent, 2 et 3 allumées**, puis **LED 4 allumée** une seconde environ après la mise sous tension = le clavier est énuméré.
4. À l'écran (HDMI de la carte CPU) : taper au clavier : les caractères apparaissent et le moniteur répond comme avant.
5. `python3 outils/im1send.py exemples/link_test.asm --follow -p /dev/cu.usbserial-…` : à la fin, **une touche du clavier** (sur la carte E/S maintenant) fait rendre la main au programme.
6. `exemples/clavier.asm`, `tone` ou `play` (« une touche = arrêt ») : touches et touches simultanées comme avant.

### 15.5 Si ça ne marche pas

| Symptôme | Cause probable |
|---|---|
| LED 4 de la carte E/S éteinte, rien ne se passe au clavier | clavier pas énuméré : **5 V du connecteur absent** (cause réelle le 12/12, §15.7), câblage D+/D− (41/42) ou 15 kΩ ; regarder avec l'oscilloscope D+ / D− (repos : D− à 3,3 V pour un clavier low-speed) |
| LED 4 allumée, mais le moniteur ne réagit pas | la carte CPU n'a pas `REMOTE_MASK = 16'h0219` (elle lit encore le clavier local) |
| le moniteur lit des touches fantômes `FFFF` | `REMOTE_SAFE` sans le bit 0 (`16'h0011` attendu) ; ou `RDY_N` / `ACK` mal câblés, voir §13.5 |
| LED 4 allumée seulement après plusieurs secondes | PLL 12 MHz lente à se verrouiller, ou S1 relâché tard : normal ≤ 1 s |

**Diagnostic de l'énumération : `LED_MODE = 3` sur la carte E/S.** Dans `es_ref.v`, mettre `parameter LED_MODE = 3` dans `im1es_top`, resynthétiser et reprogrammer la carte E/S : ses 6 LEDs montrent alors, comme le `LED_MODE 3` de la carte CPU, jusqu'où va l'énumération. Chaque LED reste allumée une fois l'étape atteinte, même brièvement :

| LED | Allumée = | Si elle reste éteinte |
|---|---|---|
| 0 | l'hôte USB est sorti du reset (PLL 12 MHz verrouillée, `RST_N` = 1) | PLL non verrouillée, ou carte CPU en reset |
| 1 | la ligne a été vue à l'état J (clavier low-speed branché, D− à 3,3 V) | rien n'arrive sur D− : D+/D− sur 41/42 ?, 5 V du connecteur ?, clavier ? |
| 2 | J resté stable 100 ms (le reset du bus commence) | contact intermittent (voir LED 5) |
| 3 | reset du bus terminé | |
| 4 | clavier énuméré | le clavier ne répond pas aux requêtes (clavier non « boot » ?) |
| 5 | **la ligne a quitté J** pendant l'attente : parasites, mauvais contact | (éteinte = bon) |

Une valeur normale, clavier branché et énuméré : `011111` (LEDs 0 à 4 allumées, 5 éteinte). Remettre `LED_MODE = 0` ensuite pour retrouver l'état de santé. Le banc `tb_kbd_sys_led3` vérifie ce motif en simulation.

**Retour en arrière** : clavier de nouveau sur la carte CPU : `REMOTE_MASK = 16'h0218` et `REMOTE_SAFE = 16'h0010` dans `im1r_top`, resynthèse de la carte CPU, connecteur remis sur ses broches 41 / 42. La carte E/S peut rester telle quelle.

### 15.6 Ce qui reste hors bancs (à voir sur les cartes)

- Le **timing réel** de la PLL de la carte E/S et de l'hôte USB (la simulation utilise une horloge 12 MHz idéale) : le code est celui de la carte CPU, qui marche.
- Le **débit des touches** : chaque lecture du clavier coûte maintenant ≈ 11 cycles au lieu de 1 ; le moniteur sonde le clavier **et** l'UART en continu (≈ 22 cycles par tour), ce qui ne gêne pas la saisie.

### 15.7 Résultat sur les vraies cartes (12/12/2026)

- **Première tentative** : clavier muet. `LED_MODE = 3` sur la carte E/S : seule la **LED 0** allumée (PLL USB et reset corrects, mais la ligne n'a jamais été vue à l'état J). Le tableau de §15.5 oriente vers un problème physique : l'hôte ne voyait pas D− à 3,3 V.
- **Cause** : la broche 5 V de la carte E/S ne fournit pas de 5 V, donc le clavier n'était pas alimenté. Le diagnostic n'a pas trouvé de défaut dans le code ni dans le câblage de D+ / D−.
- **Correction** : VBUS du connecteur relié au 5 V de la carte CPU (note de §15.3) ; D+ et D− restent sur les broches 41 / 42 de la carte E/S. **On peut écrire au clavier** : l'étape 3 fonctionne.
- Le SDC corrigé (§12, point 12) a été accepté par Gowin. L'écran noir du début venait du câble HDMI : l'image revient avec le HDMI sur la carte CPU.
- **Essais complémentaires faits le 12/12/2026** : fin de `link_test` par une touche du clavier de la carte E/S, `tone` / `play` (une touche = arrêt) et touches simultanées : tout est conforme. **L'étape 3 est validée.**
- Le diagnostic `LED_MODE = 3` est à remettre à `LED_MODE = 0` dans `im1es_top` (la LED 4 « clavier énuméré » redevient visible).
- **5 V de la carte E/S** : le 5 V est présent sur la carte mais pas sur la broche : probablement **une soudure à refaire** (constat de Téo, à confirmer après reprise). Si la broche sort du 5 V, VBUS pourra venir de la carte E/S (comme prévu au départ, utile pour la clé USB à l'étape 6) ; ne jamais relier les deux 5 V entre eux.

---

## 16. Étape 4 : le son sur la carte E/S

### 16.1 Ce qui change

- **Le son (`0xF070` `AUD_CTRL`, `0xF071` `AUD_DATA`, `0xF072` `AUD_STAT`) passe sur la carte E/S** : `REMOTE_MASK = 16'h0299`, `REMOTE_SAFE = 16'h0091` dans `im1r_top`. Les registres gardent **exactement les mêmes bits** qu'avant (rapport 09) : `AUD_CTRL` = [0] PLAY, [1] AMP (= `PA_EN`), [6:4] volume, [7] en écriture « vider la FIFO » (pas mémorisé) ; `AUD_DATA` = un mot = 2 échantillons de 8 bits (octet haut en premier), écriture seule ; `AUD_STAT` = [10:0] mots dans la FIFO (0 à 1 024), [14] débordement, [15] sous-débit, les deux drapeaux remis à 0 par la lecture. Le moniteur, `tone`, `snip`, `play`… n'ont pas à changer.
- **Le module est le même** : `es/audio_es.v` est **généré** par `outils/mk_es_audio.py` à partir de `im1_ref.v` (section 7b, `im1r_audio` devient `im1es_audio`), comme l'hôte USB à l'étape 3. Il n'y a qu'une source à corriger. La FIFO de 1 024 mots prend 1 bloc BSRAM de la carte E/S.
- **Il tourne sur l'horloge du bus**, c'est-à-dire sur les 25,2 MHz de la carte CPU : 15 750 Hz = 25,2 MHz ÷ 1 600, exactement comme avant. **Le son reste verrouillé sur l'image** (même quartz, aucune PLL à régler) : Bad Apple ne peut pas se décaler.
- **Reset des horloges I2S** : comme sur la carte CPU, où seule la PLL les remet à 0, un petit compteur de mise sous tension (8 cycles de l'horloge du bus) les libère : `BCLK` et `WS` tournent tant que l'horloge du bus arrive, même pendant un appui sur S1 de la carte CPU (la datasheet de l'ampli interdit d'arrêter `BCLK` tant que l'ampli est allumé). `PA_EN` est remis à 0 par le reset du bus : l'ampli s'éteint.
- **Broches de la carte E/S** (`es_ref.cst`) : `hp_bck` 56, `hp_ws` 55, `hp_din` 54, `pa_en` 51. Ce sont les numéros de la carte CPU : l'ampli MAX98357A et le haut-parleur sont ceux de **cette** carte.
- **Carte CPU** : si `REMOTE_MASK[7] = 1`, `im1r_core` n'instancie plus ni FIFO ni émetteur I2S (un BSRAM de moins, les 4 broches du son restent à 0). Si `REMOTE_MASK[0] = 1`, l'hôte USB local est tenu en reset : ses broches 41 / 42 restent relâchées et la synthèse en retire la logique (rapport §12, point 13). Estimation Yosys (contrôle de bon sens seulement, pas Gowin : seul le rapport de Gowin fait foi) de la carte CPU, étape 3 → étape 4 : 10 → 9 blocs mémoire, ≈ 2 135 → 1 328 bascules, ≈ 9 600 → 7 700 cellules LUT. Le gros du gain vient de l'hôte USB (≈ 700 bascules), la FIFO du son compte pour ≈ 100 bascules et 1 BSRAM.
- **Coût d'un accès** : une écriture à travers le pont ≈ 10 cycles, une lecture ≈ 11 (au lieu de 1). Bad Apple écrit ≈ 262 mots de son par image (840 000 cycles) : ≈ 2 600 cycles de pont par image, soit 0,3 %.

### 16.2 Ce que les bancs vérifient

| Banc | Ce qu'il vérifie |
|---|---|
| `mk_es_audio` | `es/audio_es.v` est la copie à jour de `im1_ref.v` |
| `tb_aud_sys` | `exemples/aud_sim.asm` sur le CPU, son sur la carte E/S. **A.** registres : `AUD_CTRL` relu (`0000`, `0012`, bit 7 non mémorisé), niveau `0010` après 16 mots, FIFO pleine + 4 mots refusés = `4400`, relu `0400` (drapeau effacé par la lecture), vidage, `AUD_DATA` se lit 0. **B.** 64 mots joués, FIFO vidée : sous-débit vu (`8000`), pas de débordement. **C.** flux continu de **1 400 mots** comme `play.asm` (650 mots avant `PLAY`, puis 3 salves de 250 mots dès que la FIFO descend sous 300 mots) : **0** lecture avec sous-débit, **0** avec débordement. Un **récepteur I2S indépendant** (modèle de l'ampli) relit la sortie de la carte E/S : les 128 échantillons de B et les **2 800 échantillons de C sont justes et dans l'ordre**, **2 966 intervalles de 1 600 cycles exactement** (15 750 Hz) sur tout l'enregistrement (aucun trou, aucun échantillon perdu ni doublé), `BCLK` à 50 cycles sur les 94 947 périodes (le trafic du pont ne le perturbe jamais), voie droite = voie gauche, `pa_en` éteint pendant le reset puis allumé pendant la lecture, éteint à la fin ; les 4 broches du son de la **carte CPU** ne bougent jamais |
| `tb_aud_sys_absent` | le même programme **sans carte E/S** : tout se lit `0000` (jamais `FFFF`), le programme va au bout, aucune trame I2S |
| `tb_aud_sys_nosafe` | **contrôle négatif** : sans carte E/S et sans le bit du son de `REMOTE_SAFE` (`0011`), `AUD_CTRL` et `AUD_STAT` rendent `FFFF` et le programme se bloque (il attend une FIFO « vide » qui ne l'est jamais). Le banc voit donc bien le défaut que le bit corrige |

Les anciens bancs (cœur seul avec `REMOTE_MASK = 0` : `tb_av_ref`, `tb_audio_ref`, `tb_top_*`…) et ceux des étapes 1 à 3 passent sans changement.

### 16.3 Câblage

Entre les cartes, **rien ne change** : le son n'utilise aucun fil du bus. Seul le **haut-parleur (ou le casque) change de carte** : il va sur le connecteur de haut-parleur de la **carte E/S** (cartes hors tension). La carte CPU n'a plus de son.

### 16.4 Mise en route, dans l'ordre

1. **Carte E/S** : `es/im1_es.gprj` contient maintenant **trois** fichiers Verilog (`es_ref.v`, `usb_kbd_es.v`, `audio_es.v` ; s'il manque, Project → Add File). Dans `im1es_top`, remettre `LED_MODE = 0` (sortie du diagnostic USB). Synthèse, programmation **en flash**.
2. **Carte CPU** : `im1_ref.v` du projet `FPGA/im1` avec `REMOTE_MASK = 16'h0299` et `REMOTE_SAFE = 16'h0091` dans `im1r_top`, synthèse, programmation **en flash**. Dans le rapport de Gowin : un bloc BSRAM de moins qu'à l'étape 3.
3. Déplacer le haut-parleur sur la carte E/S (§16.3), tout rallumer : LEDs de la carte E/S comme à l'étape 3 (**0 et 1 clignotent, 2, 3 et 4 allumées**), clavier et moniteur comme avant.
4. `python3 outils/im1send.py exemples/tone.asm -p /dev/cu.usbserial-…` puis la commande du moniteur pour la lancer : **note pure 492 Hz** sortant de la carte E/S, sans craquement ; une touche = arrêt.
5. `play` avec Bad Apple : son synchrone avec l'image, bilan de fin **sans sous-débit** (`UDF = 0`).
6. `link_test`, `cube`, `clavier` : comme avant.

### 16.5 Si ça ne marche pas

| Symptôme | Cause probable |
|---|---|
| `tone` tourne (une touche l'arrête) mais aucun son | haut-parleur resté sur la carte CPU ; ou broches du son de la carte E/S : à l'oscilloscope, `BCLK` 504 kHz sur la broche 56, `WS` 15,75 kHz sur la 55, `PA_EN` à 3,3 V sur la 51 quand `AMP` = 1 (§12, point 14) |
| rien ne se passe, `tone` ne démarre pas | la carte CPU n'a pas `REMOTE_MASK = 16'h0299` (elle écrit encore le son local, qui n'a plus de sortie), ou la carte E/S n'a pas `audio_es.v` |
| son sale ou grésillant | même diagnostic que sur la carte CPU (rapport 09) ; vérifier d'abord que l'alimentation du haut-parleur et la masse sont bonnes |
| `play` : bilan avec des sous-débits (`UDF` ≠ 0) | `tone` d'abord ; puis regarder si la liaison fait des erreurs (`LINK_STAT`, `link_test`) |
| craquement à la mise sous tension ou à l'appui sur S1 | §12, point 15 |

**Retour en arrière** : `REMOTE_MASK = 16'h0219` et `REMOTE_SAFE = 16'h0011` dans `im1r_top`, resynthèse de la carte CPU, haut-parleur de nouveau sur la carte CPU. La carte E/S peut rester telle quelle.

### 16.6 Ce qui reste hors bancs (à voir sur les cartes)

- Les **broches du son de la carte E/S** et la **qualité réelle** du son (ampli, haut-parleur) : seule l'oreille et l'oscilloscope le disent (§12, points 14 et 15).
- Le **vrai Bad Apple** (carte SD → écran + son) : le banc rejoue le même rythme d'écritures (salves de 250 mots, 650 mots d'avance) mais sans lecture de carte SD ; `play` sur les cartes est le vrai test.
- Le **rapport de Gowin** de la carte CPU (BSRAM, LUT, timing) après le retrait de la FIFO du son et de l'hôte USB.

### 16.7 Résultat sur les vraies cartes (12/12/2026)

Premier essai sans son sur aucune carte : la synthèse de la carte E/S avait **échoué** (`ERROR (EX3937) : Instantiating unknown module 'im1es_audio'`) parce que Gowin n'avait pas rechargé la liste de fichiers du projet (`audio_es.v` ajouté au `.gprj` pendant que le projet était ouvert). La carte E/S gardait donc le bitstream de l'étape 3 (sans son), et la carte CPU, déjà en étape 4, n'avait plus de son local. **Après fermeture/réouverture du projet** et resynthèse, reprogrammation en flash : **Bad Apple joue, image et son** (essai de Téo). À retenir : après toute modification du `.gprj` par un outil extérieur, fermer et rouvrir le projet dans Gowin, et vérifier dans le journal de synthèse que `Analyzing Verilog file '.../audio_es.v'` apparaît et qu'il n'y a aucune ligne `ERROR`.
Pas encore mesuré à l'oscilloscope : BCLK (broche 56), WS (55), PA_EN (51) ; points 14 et 15 du §12 (broches du son, claquement à la mise sous tension) toujours à confirmer.

---

## 17. Étape 5 : deux ports USB, low-speed et full-speed

### 17.1 Ce qui change

- **Deux ports USB sur la carte E/S**, chacun capable de **low-speed (1,5 Mb/s) et full-speed (12 Mb/s)** : « n'importe quel appareil sur n'importe quel port ». Port 1 : `usb_dp` 41 / `usb_dm` 42 (les broches de l'étape 3, 2 × 15 kΩ vers la masse déjà en place) ; **port 2 : `usb2_dp` 72 / `usb2_dm` 71** (nouveau : un 2e connecteur USB-A à câbler, §17.3). `es_ref.cst` a les deux nouvelles broches.
- **Nouvel hôte `es/usb_host_es.v`** (écrit à la main, il remplace `usb_kbd_es.v` dans `im1_es.gprj` ; `usb_kbd_es.v` et `outils/mk_es_usb.py` restent dans le dépôt mais ne servent plus). Quatre couches par port : `im1es_uphy` (NRZI, bit-stuffing, SYNC, EOP ; **échantillonnage à 4 coups d'horloge par bit en full-speed, 32 en low-speed**), `im1es_uxact` (jetons, données, ACK, délais inter-paquets, CRC5, CRC16 calculé à l'arrivée de chaque octet, SOF), `im1es_uport` (vitesse, reset du bus, énumération, classification, clavier) et `im1es_uarb` (arbitre entre les deux ports).
- **Horloge 48 MHz** : impossible de la tirer des 25,2 MHz du bus (fréquence de comparaison de la PLL trop basse). La PLL de la carte E/S part donc du **quartz 27 MHz** : `IDIV_SEL = 8` (÷ 9 → 3 MHz), `FBDIV_SEL = 15` (× 16 → 48 MHz), `ODIV_SEL = 16` (VCO à 768 MHz, le même qu'avec l'ancienne PLL de 12 MHz). Le point ouvert 4 est réglé (§12).
- **Détection de la vitesse** : après 100 ms de J stable (`CONNECT_MS`), le port regarde **quelle ligne est tirée vers le haut** par l'appareil (D+ : full-speed ; D− : low-speed ; les 15 kΩ vers la masse de l'hôte font le reste). Reset du bus (SE0 50 ms), puis `GET_DESCRIPTOR(appareil, 8)` : en full-speed la taille des paquets de l'endpoint 0 (8, 16, 32 ou 64) est lue et utilisée pour la suite ; `SET_ADDRESS(1)` ; `GET_DESCRIPTOR(configuration, 18)`.
- **Classification** (descripteur d'interface) : classe 3 / sous-classe 1 / protocole 1 = **clavier** ; classe 8 / sous-classe 6 / protocole 0x50 = **clé USB** (stockage SCSI en BOT : énumérée et configurée ici, le dialogue SCSI vient à l'étape 6) ; tout le reste = **« non géré »** (le port reste calme). **Un seul clavier et une seule clé pour les deux ports** : si le même type arrive sur les deux, le **port 1 gagne** et l'autre est « non géré ».
- **Un repère par milliseconde** quand le bus est libre : **SOF** en full-speed (numéros de trame consécutifs, CRC5), **keep-alive (EOP)** en low-speed. Sans SOF, un appareil full-speed se met en veille au bout de 3 ms.
- **Registre `USB_PORTS` (`0xF080`, lecture)** : octet bas = port 1, octet haut = port 2 ; par octet : [0] connecté, [1] full-speed, [3:2] type (0 rien, 1 clavier, 2 clé, 3 non géré), [4] **prêt** (clavier : scrutation en cours ; clé : configurée ; non géré : 0). Valeurs à connaître : clavier low-speed prêt = `0x15` ; clavier full-speed prêt = `0x17` ; clé full-speed configurée = `0x1B` ; appareil inconnu low-speed = `0x0D`, full-speed = `0x0F` ; rien = `0x00`. Ex. port 1 clavier LS + port 2 clé FS : `USB_PORTS = 0x1B15`.
- **Clavier** : les événements des deux ports vont dans **la même FIFO de 16 mots** (`KBD_DATA`, mêmes bits qu'avant) ; `KBD_STATUS` bit 1 = un clavier est prêt sur l'un ou l'autre port. Les programmes existants n'ont pas à changer.
- **Carte CPU** : `REMOTE_MASK = 16'h0399` (ajoute le bit 8 : `0xF08x`), `REMOTE_SAFE = 16'h0191` (une lecture ratée de `USB_PORTS` rend `0000` = « rien de branché », jamais `FFFF`). Sans carte E/S tout reste comme avant.
- **Estimation Yosys** (bon sens seulement, c'est le rapport de Gowin qui fait foi) de toute la carte E/S : ≈ 8 100 LUT4 (sur 20 736), ≈ 2 000 bascules ; la couche « port » de chaque hôte ≈ 2 300 cellules.

### 17.2 Ce que les bancs vérifient

`exemples/usb_sim.asm` tourne sur le vrai CPU : boucle sans fin qui recopie `USB_PORTS` (RAM `0x0F80`), `KBD_STATUS` (`0x0F81`) et les événements clavier (anneau à `0x0FA0`). Les appareils sont des **modèles indépendants de l'hôte** (`fake_keyboard` de `tb_system_ref.v`, qui gère maintenant low/full-speed, clavier, clé de classe 8/6/0x50, imprimante, EP0 de 8 à 64 octets, et vérifie les SOF : CRC5 et numéros de trame consécutifs).

| Banc | Ce qu'il vérifie |
|---|---|
| `tb_usb5_mix` | port 1 clavier low-speed + port 2 clé full-speed : `USB_PORTS = 1B15`, 6 requêtes SETUP au clavier et 5 à la clé (depuis l'étape 6 : en plus, lecture de la configuration complète pour trouver les endpoints bulk), chacun configuré à l'adresse 1, protocole boot, 2 touches reçues (`0004`, `021D`), **aucun paquet mal formé**, SOF justes et consécutifs, keep-alive en low-speed |
| `tb_usb5_fskbd` | clavier **full-speed** seul sur le port 2, port 1 vide : `1700`, touches `0004`, `0128`, port 1 jamais sollicité |
| `tb_usb5_2kbd` | deux claviers (LS + FS) : **un seul est géré** (`170D` ou `0F15`), un seul écrit dans la FIFO, l'autre n'est jamais configuré |
| `tb_usb5_cle8` | clé full-speed à EP0 de **8 octets** (descripteur de configuration en 3 paquets) + imprimante low-speed : `0D1B`, l'imprimante n'est jamais configurée |
| `tb_usb5_2cle` | deux clés (EP0 de 32 et de 16) : une seule gérée (`0F1B` ou `1B0F`) |
| `tb_usb5_plug` | débranchements et rebranchements à chaud : `1B15` → `0015` → `0000` → `1B00` → `1B15`, la clé est reconfigurée, une touche passe après rebranchement |
| `tb_usb5_none` | rien de branché : `USB_PORTS = 0000`, aucun paquet sur les deux bus |
| `tb_usb5_skewp` / `skewm` | horloges des appareils **0,25 % trop lente / trop rapide** (limite de la norme) : enumération sans aucun réessai, zéro paquet refusé |

Aussi : `tb_kbd_sys` (clavier low-speed sur le nouvel hôte à 48 MHz) et tous les bancs des étapes 1 à 4 passent sans changement. Un défaut trouvé pendant la mise au point : le tampon d'émission du **modèle** d'appareil était limité à 16 octets, donc un descripteur de 18 octets partait avec un CRC faux ; c'était le banc, pas l'hôte.

### 17.3 Câblage

1. **Réparer d'abord le 5 V de la carte E/S** (point de soudure de la broche 5 V) : les deux connecteurs USB-A ont besoin d'un VBUS propre, **pris sur une seule source** (jamais les broches 5 V de deux cartes reliées entre elles).
2. **Port 2** : un 2e connecteur USB-A : D+ → broche **72**, D− → broche **71**, **15 kΩ de D+ vers la masse et 15 kΩ de D− vers la masse** (comme le port 1), masse commune, VBUS au 5 V.
3. Facultatif mais conseillé pour le full-speed (12 Mb/s) : **22 à 33 Ω en série** sur D+ et D− de chaque port, au plus près de la carte. Les sorties sont en `LVCMOS33` / `DRIVE = 8` : sans résistance, une réflexion sur des fils de breadboard peut abîmer les fronts.

### 17.4 Mise en route, dans l'ordre

1. **Carte E/S** : **fermer puis rouvrir** `es/im1_es.gprj` dans Gowin (la liste de fichiers a changé : `es_ref.v`, `usb_host_es.v`, `audio_es.v` ; Gowin ne relit pas un `.gprj` modifié pendant qu'il est ouvert, voir §16.7). Synthèse : vérifier dans le journal que `usb_host_es.v` est analysé et qu'**aucune ligne `ERROR`** n'apparaît ; regarder aussi que la PLL est bien à 48 MHz. Programmation **en flash**.
2. **Carte CPU** : `im1_ref.v` du projet `FPGA/im1` avec `REMOTE_MASK = 16'h0399` et `REMOTE_SAFE = 16'h0191` dans `im1r_top`, synthèse, **flash**.
3. Câbler le port 2 (§17.3), tout rallumer. LEDs de la carte E/S comme avant.
4. **Clavier sur le port 1** (comme à l'étape 3) : on peut taper au moniteur. **Puis le clavier sur le port 2** : pareil.
5. **Lire `USB_PORTS`** depuis le moniteur : `R F080` (ou la commande de lecture de ton moniteur) : clavier low-speed seul sur le port 1 → `0015` ; sur le port 2 → `1500` ; clavier full-speed (rare) → `0017` / `1700`. Une clé USB sur l'autre port → octet `1B` (`1B15`, `151B`…).
6. Deux claviers : un seul répond (celui du port 1), l'autre se lit `0D` / `0F` ; **débrancher le premier : l'autre reste « non géré » tant qu'on ne le rebranche pas** (il ne reprend pas le rôle tout seul).
7. `link_test`, `tone`, `play`, `cube` : comme avant.

### 17.5 Si ça ne marche pas

| Symptôme | Cause probable |
|---|---|
| plus rien du tout (clavier, son) | synthèse de la carte E/S échouée (journal : `ERROR`) → la carte garde l'ancien bitstream ; fermer / rouvrir le projet |
| `USB_PORTS` reste `0000` avec un appareil branché | pas de 5 V sur le VBUS ; ou 15 kΩ manquantes ; ou D+ / D− inversés ; à l'oscilloscope : D+ (full-speed) ou D− (low-speed) doit monter à ≈ 3 V quand on branche |
| `USB_PORTS` affiche `x3` / `x1` mais pas de type (octet `03` ou `01`) | l'énumération échoue : regarder l'oscilloscope sur D+ / D− pendant le reset (SE0 50 ms) puis les paquets ; vitesse devinée à l'envers ? |
| clavier détecté (`15`) mais aucune touche | comme à l'étape 3 (§15.5) ; essayer l'autre port |
| clé full-speed jamais reconnue (`03` / `0B`) | trop de réflexions sur les fils : ajouter les 22 à 33 Ω (§17.3) ; fils les plus courts possible |
| le clavier du port 2 marche, celui du port 1 non | `usb_dp` / `usb_dm` (41 / 42) : même câblage qu'à l'étape 3 |
| des horloges violent le timing dans Gowin (setup) | probable fausse alerte entre `clk_usb` (48 MHz) et le bus : me donner le nom exact de l'horloge dans « Clock Summary » pour adapter `es_ref.sdc` |

**Retour en arrière** : `REMOTE_MASK = 16'h0299` et `REMOTE_SAFE = 16'h0091` dans `im1r_top` (carte CPU) ; pour la carte E/S, rétablir les fichiers de l'étape 4 (copies dans `build/step5_backup/` : `es/` et `FPGA_im1_ref_etape4.v`) et resynthétiser.

### 17.6 Ce qui reste hors bancs (à voir sur les cartes)

- Le **vrai** comportement des appareils (claviers qui retardent leur réponse, `SET_IDLE` en STALL, clés qui exigent plus de temps après le reset) ; les délais choisis suivent la norme (reset 50 ms, 10 ms de récupération) mais seule une vraie clé le dit.
- **L'intégrité des signaux full-speed** à l'oscilloscope (fronts, réflexions) et l'**alimentation** des deux ports (courant de VBUS pour une clé).
- Le **timing de Gowin** pour l'horloge 48 MHz (rapport de PnR) : estimation Yosys seulement ici.
- L'**adresse de l'endpoint du clavier** : le clavier est scruté en `IN` adresse 1, endpoint 1 (hypothèse v1, comme à l'étape 3).

### 17.7 Résultat sur les vraies cartes (13/12/2026, port 2 le 21/12/2026)

Essai de Téo le 13/12/2026 sur le **port 1 seul** (il n'avait pas encore de 2e connecteur USB-A) :

| Appareil sur le port 1 | `R F080` | Lecture |
|---|---|---|
| clavier low-speed | `0015` | connecté, low-speed, type clavier, prêt : la PLL 48 MHz, le nouvel hôte et le registre à travers le pont marchent |
| **clé USB** | **`001B`** | connecté, **full-speed**, type **clé (classe 8/6/0x50)**, configurée : la voie full-speed (PHY à 4 coups d'horloge par bit, SOF, énumération) marche sur matériel |

**Port 2 (21/12/2026)** : 2e connecteur USB-A câblé sur les broches 72 / 71 de la carte E/S. Essai proposé : clé sur le port 1, clavier sur le port 2, puis `r f080` (attendu : `151B`, ou `171B` pour un clavier full-speed). Retour de Téo : « **tout est reconnu** ». La valeur exacte lue n'a pas été notée. Le port 2 et l'énumération de deux appareils réels en même temps marchent donc sur matériel, sans resynthèse de la carte E/S.

Pas encore confirmé sur les cartes : la frappe au clavier du port 2 pendant une copie avec la clé, une clé sur le port 2, les débranchements à chaud. (Du 13 au 21/12, avec un seul connecteur, la clé était sur le port 1 et les commandes étaient tapées par l'UART.)

---

## 18. Étape 6 : lire les secteurs d'une clé USB

### 18.1 Ce qui change

- **Nouveau moteur `im1es_ubot`** (dans `es/usb_host_es.v`, un par port, 48 MHz). Quand le contrôleur de port a énuméré **et configuré** une clé, il lui passe la main : c'est le moteur qui parle à la clé (et qui envoie les repères SOF). Il parle le protocole **BOT (Bulk-Only Transport)** : chaque commande SCSI = un **CBW** de 31 octets envoyé à l'endpoint bulk de sortie (`USBC`, étiquette, longueur des données, sens, LUN 0, commande SCSI), puis les données sur l'endpoint bulk d'entrée, puis un **CSW** de 13 octets (`USBS`, la même étiquette, résidu, état 0 = réussi / 1 = échec / 2 = erreur de protocole). Chaque paquet bulk est `DATA0` / `DATA1` en alternance (un bit de « toggle » par endpoint, remis à 0 par `SET_CONFIGURATION`).
- **Commandes SCSI utilisées** : `TEST UNIT READY` (`00`), `REQUEST SENSE` (`03`, 18 octets), `READ CAPACITY(10)` (`25`, 8 octets : dernier secteur et taille de bloc, grand-boutiste), `READ(10)` (`28`, un secteur de 512 octets). Un seul LUN (0).
- **Initialisation** : 20 ms d'attente, puis `TEST UNIT READY` en boucle (si la clé répond « échec », `REQUEST SENSE` puis nouvel essai 100 ms plus tard, **sans limite de temps** : un lecteur de cartes sans carte reste « présent, pas prêt »), puis `READ CAPACITY`. Si la taille de bloc n'est pas **512**, la clé est **refusée** (erreur 7, jamais « prête »). Sinon `DSK_STAT[0] = 1`.
- **Contrôleur de port (changements)** : le descripteur de configuration est lu **en entier** (étape 11 de l'énumération, 32 octets au plus : une clé ordinaire a 32 octets de configuration) pour y trouver le **premier endpoint bulk d'entrée et le premier de sortie** (numéros et tailles de paquet 8 / 16 / 32 / 64) ; une clé sans les deux devient « non gérée ». La couche « transactions » sait maintenant envoyer un `OUT` **avec données** (CBW découpé en morceaux de la taille de l'endpoint de sortie ; CRC16 calculé octet par octet avant l'envoi).
- **Passages de domaine** (le moteur est à 48 MHz, le bus à 25,2 MHz) : la commande passe par une bascule « toggle » (secteur gelé pendant la commande), la fin de commande revient par un 2e toggle (le moteur attend 32 cycles après avoir fixé le code d'erreur), l'état (présente, prête, code, sense, taille) est échantillonné puis filtré (deux échantillons consécutifs égaux). Le tampon de secteur est une RAM à deux horloges (écriture 48 MHz, lecture 25,2 MHz).
- **Carte CPU : aucun changement** : `REMOTE_MASK = 16'h0399` et `REMOTE_SAFE = 16'h0191` (bit 8 = `0xF08x`) étaient déjà ceux de l'étape 5. Une lecture ratée (carte E/S absente) rend `0000` : `DSK_STAT = 0` = « pas de clé ».
- **Estimation Yosys** (bon sens seulement, c'est le rapport de Gowin qui fait foi ; même méthode des deux côtés) pour toute la carte E/S : étape 5 ≈ 6 000 LUT et ≈ 2 050 bascules ; **étape 6 ≈ 9 900 LUT (sur 20 736) et ≈ 3 650 bascules**, un bloc de RAM de plus (le tampon de secteur, inféré en BSRAM par Yosys). Les deux hôtes embarquent chacun un moteur BOT.
- **Ce que l'étape 6 ne fait pas** : **pas d'écriture** (`DSK_CMD = 2` → erreur `0x20`, c'est l'étape 7 qui verra si on la fait : `cp /sd → /usb`), pas de `GET_MAX_LUN`, pas de `CLEAR_FEATURE(ENDPOINT_HALT)` (tout `STALL`, CSW faux ou délai dépassé provoque un **reset du bus et une nouvelle énumération** : c'est la récupération la plus sûre, elle remet aussi la clé à zéro), blocs de 512 octets seulement, pas de hub.

### 18.2 Les registres (adresses `0xF081` à `0xF08A`)

| Adresse | Nom | Accès | Contenu |
|---|---|---|---|
| `0xF081` | `DSK_STAT` | L | [0] **prête** et libre (clé initialisée, aucune commande en cours), [1] **occupé** (commande en cours), [2] **erreur** (la dernière commande a échoué : détail dans `DSK_ERR`), [3] **clé présente** (configurée). Valeurs : au repos `0009`, pendant une lecture `000A`, après une erreur `000D`, sans clé `0000` (ou `0004` si une commande a échoué avant) |
| `0xF082` | `DSK_CMD` | É | `1` : lire le secteur `DSK_LBA` dans le tampon. `2` : écriture du tampon d'émission dans le secteur `DSK_LBA` (étape 8, §20 ; à l'étape 6 : erreur `0x20`). Une écriture pendant « occupé » est ignorée. Toute autre valeur : erreur `0x20` |
| `0xF083` / `0xF084` | `DSK_LBA_LO` / `_HI` | L/É | numéro du secteur (32 bits) |
| `0xF085` | `DSK_DATA` | L | mot du tampon pointé par `DSK_PTR` ; **chaque lecture avance le pointeur de 1** (le mot rendu est celui d'avant l'incrément). Mot `k` = `{octet 2k, octet 2k+1}` (le premier octet du disque en poids fort), comme la carte SD |
| `0xF086` | `DSK_PTR` | L/É | pointeur de lecture (8 bits : 256 mots) |
| `0xF087` / `0xF088` | `DSK_SIZE_LO` / `_HI` | L | nombre de secteurs de 512 octets (dernier secteur + 1) ; 0 tant que la clé n'est pas prête |
| `0xF089` | `DSK_ERR` | L | poids faible = **code** (§18.3), poids fort = **sense key** SCSI (code 5) ; garde le résultat de la dernière commande, remis à 0 au début de la suivante |
| `0xF08A` | `DSK_DBG` | L | débogage : [4:0] état du moteur BOT (0 éteint, 6 attente, 17 = repos = `0x11`, 8 CBW, 10 données, 13 CSW), [7:5] dernier résultat de transaction (0 ACK, 1 NAK, 2 STALL, 3 DATA0, 4 DATA1, 5 ERR), [9:8] erreurs de suite, [10] toggle OUT, [11] toggle IN, [15:12] état du dernier CSW |

**Utilisation** : attendre `DSK_STAT[0] = 1` ; écrire `DSK_LBA_LO` / `_HI` ; écrire `DSK_CMD = 1` ; attendre `DSK_STAT[1] = 0` (`DSK_STAT[1] = 1` dès l'écriture de `DSK_CMD`) ; lire `DSK_ERR` (0 = bon) ; écrire `DSK_PTR = 0` ; lire 256 fois `DSK_DATA`. Une lecture de secteur dure environ **0,5 ms** avec des paquets bulk de 64 octets (1,1 ms avec des paquets de 8).

### 18.3 Codes d'erreur (`DSK_ERR`, poids faible)

| Code | Sens | Ce qui se passe ensuite |
|---|---|---|
| `00` | aucune erreur | |
| `01` | clé absente ou pas prête (`DSK_CMD` refusée) | rien n'est envoyé |
| `02` | clé perdue en cours de commande (débranchée, ou erreur grave dont la cause n'a pas pu être relevée) | `DSK_STAT` : plus prête, la clé est ré-énumérée si elle revient |
| `03` | `STALL` de la clé | reset du bus et ré-énumération |
| `04` | CSW invalide (signature ou étiquette fausses, longueur ≠ 13, état 2 = erreur de protocole) | idem |
| `05` | commande SCSI échouée (CSW d'état 1) ; **sense key dans le poids fort** (`02` pas prête, `03` erreur de support, `05` requête illégale…) | la clé reste prête |
| `06` | erreur de transfert USB (trois tentatives de suite) | reset du bus et ré-énumération |
| `07` | taille de bloc ≠ 512 | la clé n'est jamais « prête » (`DSK_STAT = 0008`) |
| `08` | clé pas prête (`TEST UNIT READY` en échec) | le moteur réessaie toutes les 100 ms |
| `09` | délai dépassé (NAK pendant plus de 5 s) | reset du bus et ré-énumération |
| `20` | commande inconnue (ni 1 ni 2 ; à l'étape 6, `DSK_CMD = 2` donnait aussi ce code) | rien n'est envoyé |
| `21` | secteur hors limites (`DSK_LBA` ≥ `DSK_SIZE`) | rien n'est envoyé |

### 18.4 Ce que les bancs vérifient

**Un modèle de clé indépendant du moteur** (`fake_keyboard`, `KIND 1`, dans `tb_system_ref.v`) : écrit avec des délais comme les autres modèles, il parle BOT et SCSI (CBW en plusieurs morceaux, `TEST UNIT READY`, `REQUEST SENSE`, `READ CAPACITY`, `READ(10)`, CSW), avec un motif de secteur connu et `55 AA` aux octets 510 / 511 du secteur 0, des réglages (taille des paquets bulk, nombre de secteurs, NAK, « pas prête », ACK perdu, STALL, CSW faux, taille de bloc) et des compteurs.

`tb_usb6u.v` : **l'hôte USB seul** (le même `im1es_uhost` que la carte), 9 scénarios :

| Banc | Ce qu'il vérifie |
|---|---|
| `tb_usb6u_s0` | paquets bulk de 64 : taille juste, secteurs 0, 7, 999 puis 0 : contenu **exact** des 256 mots, 0 CBW invalide |
| `tb_usb6u_s1` | paquets bulk de **8** octets : le CBW part en 4 morceaux, les données en 64 paquets |
| `tb_usb6u_s2` | paquets de 16, **3 NAK avant chaque phase**, 2 `TEST UNIT READY` « pas prête » (2 `REQUEST SENSE`) |
| `tb_usb6u_s3` | **ACK perdu** (la clé renvoie le même paquet : doublon écarté) et NAK sur un `OUT` |
| `tb_usb6u_s4` | `READ(10)` qui finit en CSW d'état 1 : code `05`, sense key `03`, **la clé reste prête**, lecture suivante normale |
| `tb_usb6u_s5` | **STALL** sur les données : pas de fin normale, code `03`, ré-énumération, puis la clé est relue |
| `tb_usb6u_s6` | CSW à mauvaise signature : code `04`, ré-énumération, relue |
| `tb_usb6u_s7` | blocs de 2 048 octets : jamais prête, présente, code `07` |
| `tb_usb6u_s8` | clé **débranchée en pleine lecture** : plus prête, rebranchée : relue |

`tb_usb6.v` : **le système** (vrai CPU exécutant `exemples/usb_disk.asm` + vraie carte E/S + clé simulée), 5 scénarios :

| Banc | Ce qu'il vérifie |
|---|---|
| `tb_usb6_a` | clé sur le port 1 : `USB_PORTS = 001B`, `DSK_STAT = 0009`, taille 1000, lecture des secteurs 0, 7, 999, 3 recopiés en RAM (**contenu exact**), `DSK_STAT = 000A` pendant la lecture, secteur 1000 → erreur `0021`, écriture → `0020`, lecture normale après les erreurs |
| `tb_usb6_b` | clé sur le **port 2** (EP0 de 8, bulk de 32, 2 NAK avant chaque phase, 2 « pas prête ») + clavier low-speed sur le port 1 : `1B15`, mêmes résultats |
| `tb_usb6_c` | **aucune clé** : `DSK_STAT = 0`, lecture refusée (erreur `01`), écriture `0020`, le programme va au bout |
| `tb_usb6_d` | clé débranchée **pendant** la première lecture : erreur `02`, `DSK_STAT = 0004`, puis erreur `01` ; rien ne se bloque |
| `tb_usb6_e` | paquets bulk de 8 octets : mêmes résultats que `a` |

Tous les bancs des étapes 1 à 5 passent sans changement (le modèle de clé parle maintenant BOT, donc les 9 bancs `tb_usb5_*` font aussi tourner le moteur). Défauts trouvés pendant la mise au point : le jeton `OUT` partait avec les octets du CBW au lieu de son adresse (le multiplexeur d'émission ne distinguait pas le jeton du paquet de données).

### 18.5 Mise en route, dans l'ordre

1. **Carte E/S seule** (la carte CPU ne change pas) : ouvrir `es/im1_es.gprj` (la liste de fichiers n'a pas changé : `es_ref.v`, `usb_host_es.v`, `audio_es.v`). Si Gowin l'avait déjà ouvert pendant la copie des fichiers, **le fermer puis le rouvrir** (§16.7). Synthèse : **aucune ligne `ERROR`** dans le journal ; dans le rapport de synthèse, regarder que le tampon de secteur est en **BSRAM** (point 16 du §12), le nombre de LUT, et le timing. Programmer la carte E/S **en flash**.
2. **La clé dans le port 1** de la carte E/S ; **les commandes se tapent par l'UART** (câble USB-C de la carte E/S vers le Mac, §14) puisque le connecteur est pris. Allumer tout.
3. Dans le moniteur :

```
R F080          -> 001B     la clé est configurée (full-speed)
R F081          -> 0009     prête (bit 0) + présente (bit 3) ; 0008 = présente mais pas prête, attendre
R F087          -> taille, poids faible  (nombre de secteurs de 512 octets)
R F088          -> taille, poids fort
W F083 0000     secteur 0
W F084 0000
W F082 0001     lire
R F081          -> 0009     (000A tant que c'est en cours)
R F089          -> 0000     pas d'erreur
W F086 0000     pointeur au début
R F085          -> mot 0 ; chaque nouveau « R F085 » rend le mot suivant
W F086 00FF     pointeur sur le mot 255
R F085          -> 55AA     signature d'une clé formatée (secteur de démarrage ou MBR)
R F08A          -> débogage (état du moteur : ...11 au repos)
```

4. Essayer un autre secteur, et un secteur au-delà de la fin (`W F083` = taille, puis `W F082 0001`) : `R F089` doit rendre `0021`. `W F082 0002` doit rendre `0020`.
5. Débrancher puis rebrancher la clé : `R F080` passe à `0000` puis revient à `001B`, `R F081` à `0009`.
6. Noter la **marque et la taille** de la clé : elles me servent pour le point 17 du §12.

### 18.6 Si ça ne marche pas

| Symptôme | Cause probable |
|---|---|
| `R F080` = `001B` mais `R F081` = `0008` qui ne change pas | la clé répond « pas prête » au `TEST UNIT READY` (lecteur de cartes sans carte ; clé lente) ; `R F089` doit alors montrer `0008` ; sinon `R F08A` : octet bas `06` = le moteur attend |
| `R F081` = `0000` alors que `R F080` = `001B` | carte E/S sans le bitstream de l'étape 6 (journal de synthèse en erreur → ancien bitstream) ; fermer / rouvrir le projet |
| `R F081` = `0008` et `R F089` = `0007` | la clé annonce des blocs qui ne font pas 512 octets : non gérée |
| `R F080` retombe à `0000` / `x3` de temps en temps, `R F089` = `0003` / `0004` / `0006` / `0009` | la clé a fait une erreur grave : le bus est remis à zéro et la clé ré-énumérée (voir §18.3) ; à signaler avec la marque de la clé et `R F08A` |
| `R F089` = `0005` | la clé refuse la lecture (SCSI) : le poids fort donne la *sense key* |
| `R F085` rend `0000` partout | pas de lecture faite depuis le branchement, ou lecture ratée (`R F089`) |
| lecture lente (≈ 1 ms par secteur) | normal à 64 octets par paquet ; plus lent encore si la clé a des paquets bulk de 8 |

**Retour en arrière** : rétablir `es/es_ref.v`, `es/usb_host_es.v`, `tb_system_ref.v` et `run_tests.sh` depuis `build/step6_backup/` (les fichiers de l'étape 5), resynthétiser la carte E/S. La carte CPU n'a pas changé.

### 18.7 Ce qui reste hors bancs (à voir sur les cartes)

- Le comportement de **vraies clés** : délai avant « prête », `STALL` sur des commandes que le modèle accepte, clés qui veulent un `GET_MAX_LUN`, lecteurs multi-LUN.
- L'inférence du **tampon en BSRAM** et le timing du double domaine d'horloge (rapport de Gowin).
- Le **port 2** avec une vraie clé (non essayé ; le port 2 lui-même marche sur les cartes depuis le 21/12/2026, §17.7).
- L'**écriture** : faite à l'étape 8 (§20) : `DSK_CMD = 2` = `WRITE(10)`.

### 18.8 Résultat sur les vraies cartes (13/12/2026)

Essai de Téo, clé dans le port 1 (commandes par l'UART) :

- `R F080` = `001B` (clé full-speed configurée), `R F081` = `0009` (prête + présente).
- Taille `F087` / `F088` = `D800` / `01D2` : 0x01D2D800 = 30 595 072 secteurs, soit une clé d'environ 15,66 Go.
- Secteur 0 : mot 255 = `55AA`. Table de partitions : type `0C` (FAT32 LBA), partition à partir du secteur 32.
- Secteur de démarrage de la partition (LBA 32) : `55AA` en fin de secteur, mot 6 = `0220` (512 octets par secteur, 32 secteurs par cluster), mot 7 = `AC05` (0x05AC = 1 452 secteurs réservés : la FAT commence au secteur absolu 1 484).
- Chemins d'erreur : LBA `FFFF:FFFF` → `DSK_STAT` = `000D` et `DSK_ERR` = `0021` ; `W F082 0002` → `DSK_ERR` = `0020`.
- **Pas encore essayé** : retirer la clé (`R F089` devrait rendre `0001`).

---

## 19. Étape 7 : lire le système de fichiers de la clé (`ls` et `cp /usb/… /sd/…`)

### 19.1 Ce qui change

- **Aucun fichier FPGA ne change** (ni la carte E/S, ni la carte CPU) : il n'y a **pas de resynthèse**. L'étape 7 est un **programme de la carte CPU**, `exemples/usb.asm`, qui se lance comme les autres (`run usb.imx` depuis la SD, ou `python3 outils/im1send.py exemples/usb.asm`). Il utilise les registres `DSK_*` de l'étape 6 pour lire les secteurs de la clé, et l'API fichier du moniteur (`0x15`) pour écrire sur la SD.
- **Pourquoi un programme et pas une commande du moniteur** : une commande `cp /usb/…` *dans* le moniteur voudrait dire changer la ROM de la carte CPU (et la resynthétiser) ; un programme se teste dans l'émulateur et se charge sans toucher aux cartes. Le prix : on tape `run usb.imx` d'abord, puis les commandes du programme. La syntaxe `/usb/…` dans le moniteur lui-même reste possible plus tard (étape 8).
- **Commandes du programme** (invite `usb> `) :

| Commande | Effet |
|---|---|
| `ls` | liste la **racine** de la clé : nom 8.3, taille (ou `<DIR>`) |
| `cp /usb/NOM.EXT /sd/AUTRE.EXT` | copie le fichier de la clé sur la SD (remplace s'il existe), puis **le relit sur la SD et le compare** à celui de la clé |
| `cp /usb/NOM.EXT` | idem, avec le même nom sur la SD |
| `help` ou `?` | rappel des commandes |
| `cp /sd/NOM.EXT /usb/AUTRE.EXT` | **(étape 8, §20)** copie un fichier de la SD sur la clé |
| `q`, `quit`, `exit` | retour au moniteur |

- **Le code FAT32 est celui du moniteur** (`outils/fs_fragment.asm`, partie *lecture* : nombres 32 bits, montage, `clu2lba`, `fat_get`, parcours de répertoire, `fs_find`, nom 8.3), **réutilisé et déplacé** par `outils/mk_usb.py` : ses variables passent de `0x7EA0–0x7EFB` à `0x2E00–0x2E5B`, ses tampons de `SECBUF`/`FATBUF` (`0x7C00`/`0x7D00`) à `0x7A00`/`0x7B00`, pour ne **pas écraser l'état FAT de la SD** que garde le moniteur (le programme lit la clé avec *sa* copie du code FAT et écrit la SD avec l'API du moniteur). Seule la fonction « lire un secteur » (`lba_rd`) est remplacée par la version USB (`outils/usb_drv.asm`) : `DSK_LBA` ← LBA, `DSK_CMD` ← 1, attente de la fin (`DSK_STAT` bit 1, garde de 9 s par `TIMER`), contrôle du bit d'erreur, puis lecture de 256 mots par `DSK_DATA`. **Le format d'un mot (octet pair en poids fort) est le même que pour la SD** : les secteurs de la clé passent directement dans le code FAT et dans l'opération 9 de l'API.
- **Fichiers générés** : `exemples/usb.asm` = `outils/usb_main.asm` (interpréteur, `ls`, `cp`, vérification, textes) + `outils/usb_drv.asm` (pilote) + code FAT32 déplacé ; `exemples/usb_fat_sim.asm` = programme de test nu pour le banc RTL (`outils/usb_sim_main.asm` + mêmes pilote et code FAT). Générateur : `python3 outils/mk_usb.py` (`--check` : vérifie qu'ils sont à jour ; il refuse aussi un code FAT qui appellerait une routine du moniteur ou de la SD). `exemples/USB.IMX` est `usb.asm` assemblé (≈ 3 000 mots).
- **Plan mémoire** : code à partir de `0x1100` ; variables FAT `0x2E00–0x2E5B` ; variables du programme `0x2E80–0x2EA1` (celles à partir de `0x2E8E` servent à l'étape 8 ; à l'étape 8 le programme finit en `0x23E6`, soit 2 585 mots libres avant `0x2E00`) ; tampon de copie `CHB` `0x3000` (8 secteurs = 4 096 octets par tour) ; tampon de relecture SD `CHB2` `0x4000` ; tampons FAT `0x7A00` et `0x7B00` (le moniteur garde `0x7C00` et au-dessus).
- **Vérification après copie** : le programme rouvre le fichier SD, compare sa taille à celle copiée, puis relit SD et clé par blocs de 4 096 octets et compare mot à mot (dernier mot masqué si la taille est impaire). Une différence affiche un message et le code `0x4083`.
- **Limites** (étape 7 ; l'écriture sur la clé est ajoutée à l'étape 8, §20) : lecture seule côté clé ; **racine uniquement** (pas de sous-dossiers) ; noms **8.3** (un nom long s'affiche et se tape sous sa forme courte `LONGFI~1.TXT`) ; **FAT32** seulement ; partition de type `0B`/`0C` dans le MBR (ou « superfloppy » sans MBR) ; blocs de 512 octets, LUN 0. Les noms avec un caractère interdit en FAT (`* ? / : ; < = > [ \ ] | " + ,`, caractères de contrôle) sont refusés (`nom invalide (8.3)`), pour la source comme pour la destination.
- **Messages d'erreur de la clé** : `cle : absente ou pas prete`, `cle : erreur SCSI`, `cle : retiree pendant l'operation`, etc. ; après une erreur en cours de copie, le fichier SD est refermé et signalé `incomplet`.

### 19.2 Ce que les tests vérifient

| Test | Ce qu'il vérifie |
|---|---|
| `outils/test_usb_emu.py ls` | `usb.asm` dans l'émulateur (`outils/im1emu.py`, classe `DiskKey` = les registres `DSK_*` d'une clé image) : liste de la racine (tailles, `<DIR>`, nom court d'un fichier à nom long), commandes en majuscules ou minuscules, commande inconnue, `help`, ligne vide, `q` |
| `… cp` | copie de A.BIN (5 000 octets), nom par défaut, autre nom sur la SD, fichier de 100 001 octets, `fsck.fat` de la SD, contenu identique |
| `… tailles` | tailles 0, 1, 2, 511, 512, 513, 1 023, 1 024, 4 095, 4 096, 4 097, 8 192, 8 193, 20 000 octets, avec clusters de 512 / 4 096 / 16 384 octets, plus un fichier **fragmenté** (clusters dans le désordre) : octets identiques et `fsck.fat` propre |
| `… erreurs` | fichier absent, dossier, `/sd → /usb` refusé, syntaxe, destination `/usb` refusée, nom source et destination invalides, clé absente puis rebranchée, **secteur en erreur** au milieu d'une copie (`incomplet`), **clé retirée** en pleine copie, copie qui réussit ensuite et remplace le fichier incomplet, `fsck.fat` final |
| `tb_usb7` (RTL) | le **vrai** code FAT32 (`usb_fat_sim.asm`) sur le CPU RTL + la carte E/S RTL + la clé simulée qui sert une **image FAT32 de 40 Mo** (`build/usb7.img`, fabriquée par `outils/mk_usb7.py`, clusters de 512 octets, MBR + partition au secteur 32) : montage, géométrie, 6 entrées de racine, lecture complète de A.BIN (6 000 octets, contigu) et FRAG.BIN (5 001 octets, clusters 36, 34, 32, …), empreintes du contenu, aucun CBW invalide. Le banc compare aussi les 28 `READ(10)` reçus à ce qui est attendu |

Modification de `tb_system_ref.v` : `fake_keyboard` accepte un paramètre `IMG` (fichier image servi secteur par secteur par `$fseek`/`$fread`) ; sans `IMG`, son comportement ne change pas.

### 19.3 Fichiers de l'étape 7

`exemples/usb.asm`, `exemples/USB.IMX`, `exemples/usb_fat_sim.asm`, `outils/usb_main.asm`, `outils/usb_drv.asm`, `outils/usb_sim_main.asm`, `outils/mk_usb.py`, `outils/mk_usb7.py`, `outils/test_usb_emu.py`, `tb_usb7.v`. Modifiés : `outils/im1asm.py` (la ligne de commande développe maintenant les macros `LDV`/`CP32`…, comme `im1send.py`), `outils/im1emu.py` (classe `DiskKey`), `tb_system_ref.v` (paramètre `IMG`), `run_tests.sh`. Sauvegardes des versions précédentes : `build/step7_backup/`.

### 19.4 Retour en arrière

Rien n'a changé côté cartes. Supprimer `usb.imx` de la SD (ou ne pas le lancer) suffit. Pour retrouver les fichiers d'avant l'étape 7 : `build/step7_backup/`.

### 19.5 Mise en route, dans l'ordre

1. Mettre `exemples/USB.IMX` sur la SD sous le nom `USB.IMX` (comme les autres `.IMX`), **ou** l'envoyer directement : `python3 outils/im1send.py exemples/usb.asm` (il le lance aussi).
2. **La clé dans le port 1** de la carte E/S, **sans clavier en même temps** (un seul connecteur : les commandes se tapent par l'UART, câble USB-C de la carte E/S vers le Mac).
3. Au moniteur : `run usb.imx` → le titre et l'invite `usb> `.
4. `ls` : la racine de la clé s'affiche. Si `cle : absente ou pas prete`, attendre une ou deux secondes (`R F081` doit valoir `0009`) et recommencer.
5. `cp /usb/UnFichier.ext /sd/UnFichier.ext` : des points s'affichent (un par bloc de 4 096 octets), puis la vérification et `OK : N octets copies et verifies`.
6. `q` pour revenir au moniteur ; `ls` y montre le fichier sur la SD.
7. **Sur le Mac** : mettre la SD dans le lecteur, comparer avec le fichier de la clé (`cmp` ou `shasum -a 256` sur les deux) et lancer `fsck_msdos -n` sur la SD.
8. Essai à faire aussi : **retirer la clé** pendant un `ls` ou après (`R F089` = `0001`, message « cle : absente ou pas prete »), la remettre : `ls` doit refonctionner.

### 19.6 Si ça ne marche pas

| Symptôme | Cause probable |
|---|---|
| `cle : absente ou pas prete` tout de suite | clé pas encore prête (attendre) ; `R F080` doit valoir `001B` ; clé dans le port 2 non essayé |
| `cle : erreur SCSI` en cours de copie | clé capricieuse ou secteur illisible : relire `R F089` (§18.3) |
| `nom invalide (8.3)` | le nom a plus de 8 + 3 caractères, ou un caractère interdit : prendre le nom court affiché par `ls` |
| `fichier introuvable` | racine uniquement, pas de sous-dossier ; casse sans importance |
| `pas de FAT32 (partition type 0B/0C attendue)` | partition de type autre que `0B`/`0C`, ou clé en FAT16 / exFAT / NTFS |
| différence à la vérification (`0x4083`) | à me signaler : donner le nom et la taille du fichier |

### 19.7 Ce qui reste hors bancs (à voir sur les cartes)

- La **vitesse** réelle (point 19 du §12) et le comportement de vraies clés en lecture continue (échauffement, `STALL`).
- Les clés **FAT32 avec noms longs ou sous-dossiers** : le programme ne lit que la racine en 8.3.
- L'**écriture sur la clé** (`WRITE(10)` + mise à jour de la FAT) : faite à l'étape 8 (§20), **sur une clé de test sans données importantes**.

### 19.8 Résultat sur les vraies cartes (13/12/2026)

Essai de Téo : `usb.imx` chargé (programme envoyé avec `im1send.py … --sd`), clé dans le port 1 : **la lecture de la clé et la copie `cp /usb/… /sd/…` d'un fichier `.txt` fonctionnent**, et le fichier copié s'affiche ensuite sur le processeur. Pas encore essayé : fichiers volumineux (vitesse, §12 point 19), clé retirée en cours d'opération, comparaison `cmp` / `fsck_msdos -n` sur le Mac.

---

## 20. Étape 8 : écrire sur la clé (`cp /sd/NOM /usb/NOM`)

> ⚠ **Clé de TEST uniquement.** Cette étape écrit des secteurs sur la clé (données, deux copies de la FAT, dossier racine, FSInfo). Les tests (simulation + `fsck.fat`) sont propres, mais le code n'a pas encore tourné sur une vraie clé : utilise une clé dont le contenu ne compte pas, et sauvegarde-la si tu hésites.

### 20.1 Ce qui change

- **La carte E/S doit être resynthétisée** (`es/es_ref.v`, `es/usb_host_es.v` ont changé). **La carte CPU ne change pas** (ni le moniteur ni son bitstream). Dans Gowin : **fermer puis rouvrir** le projet `es/im1_es.gprj` (Gowin ne recharge pas les sources modifiées pendant qu'un projet est ouvert), puis synthèse, place & route et flash de la **carte E/S seulement**.
- **Côté carte E/S** : le moteur USB sait envoyer `WRITE(10)` (CBW `0x2A`, 512 octets, un secteur) puis les 512 octets en paquets OUT (toggle DATA0/DATA1 ; NAK → même paquet renvoyé ; STALL → réinitialisation du bus, comme en lecture), puis lit le CSW. Un CSW d'état 1 déclenche un `REQUEST SENSE` : code `05` + sense key (7 = clé **protégée en écriture**, 3 = erreur de média). Les données viennent d'un **tampon d'émission** de 256 mots (une RAM de plus : **+1 BSRAM**, confirmé à la synthèse, §20.7), séparé du tampon de réception.
- **Registres** : `DSK_CMD = 2` lance l'écriture du secteur `DSK_LBA` (contrôle clé prête et `DSK_LBA < DSK_SIZE`) ; **écrire `DSK_DATA`** remplit le tampon d'émission au pointeur `DSK_PTR`, qui avance à chaque écriture (lire `DSK_DATA` lit toujours le tampon de réception). `DSK_ERR` : même codage qu'avant ; une clé protégée donne `0x0705`. Voir §18.2.
- **Logiciel** : `usb.imx` gagne `cp /sd/NOM.EXT [/usb/AUTRE.EXT]`. Le code d'écriture FAT vient du moniteur (`outils/fs_fragment.asm` : entrée libre de la racine, allocation de clusters, copie double de la FAT, entrée de dossier), déplacé comme le code de lecture et complété par `outils/usb_wr.asm` ; `lba_wr` (`outils/usb_drv.asm`) écrit enfin un secteur par `DSK_CMD = 2`.
- **Règles de sécurité du programme** :
  - un fichier qui **existe déjà** sur la clé (même nom) est **refusé** (`existe deja sur la cle`) : **jamais de remplacement ni de modification d'un fichier existant** ; le refus n'écrit **rien** sur la clé (pas même le FSInfo) ;
  - l'**entrée de dossier est écrite en dernier** : si la copie échoue en route (erreur d'écriture, clé retirée), il n'y a pas d'entrée de dossier et les clusters déjà pris sont libérés ; message `copie annulee : aucune entree n'a ete creee sur la cle` ;
  - **une erreur rendue par la clé ne prouve pas que rien n'a été écrit** (délai dépassé, CSW perdu). Si c'est l'écriture du dossier qui échoue, le programme **relit** ce secteur avant de décider (`kw_wcheck`) :

    | Ce qu'il relit | Ce qu'il fait |
    |---|---|
    | emplacement encore libre | libère les clusters, `copie annulee` |
    | l'entrée complète (nom, 1er cluster, taille) | ne libère rien, continue par la vérification du contenu |
    | relecture impossible, ou autre chose | ne libère **rien**, `l'etat de la cle est INCERTAIN […] verifier la cle sur le Mac (fsck)` |

    Si la libération elle-même échoue, le message dit que des clusters ont pu rester occupés (sans danger pour les autres fichiers ; `fsck` les récupère) ;
  - un fichier **caché ou système** du même nom est vu, donc refusé (`ls` montre aussi ces fichiers) ;
  - après une copie réussie, le fichier est **relu sur la clé et comparé** à celui de la SD (taille et contenu) ; message `OK : N octets copies et verifies`.
- **Limites** : **racine uniquement** (la racine ne grandit pas : `repertoire plein` quand toutes les entrées sont prises) ; noms **8.3** (nom long non créé) ; **FSInfo marqué « inconnu »** (`0xFFFFFFFF` : Windows et macOS le recalculent) ; **date constante** (`0x835D`) dans l'entrée de dossier ; pas de `SYNCHRONIZE CACHE` (ne pas retirer la clé avant le message `OK`) ; pas de `CLEAR_FEATURE(ENDPOINT_HALT)` (un `STALL` provoque une ré-énumération) ; FAT32 seulement.
- **Limites connues, non corrigées** (relecture du 21/12/2026) :
  - la recherche d'un cluster libre repart du début à chaque copie : environ 1 675 cycles par cluster occupé (mesuré dans l'émulateur), donc de l'ordre d'une minute, sans message, sur une clé de 16 Go presque pleine ;
  - si le dossier racine contient d'anciens restes **après** la marque de fin (`0x00`), un ancien nom peut réapparaître dans la liste quand cette marque est remplacée ;
  - le moteur USB ne lit pas le « résidu » du CSW : une clé qui répondrait « réussi » sans avoir tout écrit n'est détectée que par la relecture finale, qui porte sur le contenu du fichier et son entrée de dossier (la 2e copie de la FAT n'est pas relue) ;
  - rien n'identifie la clé pendant une copie : ne pas la remplacer par une autre en cours de route. En pratique, une clé retirée n'est plus « prête » et toute commande est refusée ; il faudrait l'échanger en quelques millisecondes ;
  - une clé qui annoncerait des paquets bulk autres que 8, 16, 32 ou 64 octets (interdit en full-speed) recevrait trop d'octets.

### 20.2 Ce que les tests vérifient

| Test | Ce qu'il vérifie |
|---|---|
| `tb_usb8u` s0 à s10 (RTL, hôte USB seul) | écriture d'un secteur puis relecture, secteurs voisins intacts, 4 `WRITE(10)` ; paquets de 8 et 16 octets ; NAK + « pas prête » ; NAK sur les données et ACK perdu (doublon ignoré par la clé) ; **clé protégée** (code 5, sense 7) puis reprise ; **STALL** (code 3, ré-énumération) ; **erreur de média** (sense 3) ; **clé débranchée en pleine écriture** puis réécriture ; ACK perdu sur le dernier paquet (paquets de 32 octets) ; aucune écriture rejouée après un rebranchement ; NAK sans fin → délai dépassé (code 9) puis reprise |
| `tb_usb8` (RTL, système complet) | le vrai code d'écriture FAT32 sur le CPU RTL + la carte E/S RTL + la clé simulée : crée `NEW.BIN` (5 001 octets), refuse `A.BIN` (existant, `E_EXIST`), relit `NEW.BIN` et `A.BIN` ; puis `outils/mk_usb8.py --verifie` : **`fsck.fat` propre**, `NEW.BIN`, `A.BIN`, `FRAG.BIN`, `B.TXT` identiques par `mcopy`, MBR intact |
| `test_usb_emu.py ecrire` | `cp /sd/X /usb/X` pour 15 tailles (0, 1, 2, 3, 511 … 20 000) avec clusters de 512 / 4 096 / 16 384 octets (clé avec un fichier existant et un nom long) : `fsck.fat` de la clé, **contenu relu par `mcopy`**, fichier existant refusé et intact, nom de destination différent, nom par défaut, MBR jamais écrit, SD intacte |
| `test_usb_emu.py ecrire_err` | FAT fragmentée (trous de 5 000 octets), source absente, noms invalides, destination `/sd` refusée, refus sans écriture, **clé protégée** (`protegee en ecriture`), clé absente, **erreur d'écriture en cours de copie** (rien dans le dossier, `fsck.fat` propre, 2e essai OK), **racine pleine** |
| `test_usb_emu.py ecrire_inj` | **injection d'erreurs** : on fait échouer tour à tour chaque écriture et chaque lecture d'une petite copie, avec « rien écrit » ou « écrit mais erreur rendue », une fois ou pour toujours (204 cas). Aucune entrée vers un cluster libre, pas de clusters croisés, fichiers existants intacts, message vrai, `fsck.fat` propre et 2e copie réussie si la clé remarche. **Avant correction : 28 échecs sur 204** |
| `test_usb_emu.py ecrire_dossier` | l'écriture du dossier rend une erreur et l'entrée relue est intacte, déformée (taille, cluster, nom, attribut) ou absente : conduite du tableau du §20.1, et **rien n'est libéré** dans les cas incertains |
| `test_usb_emu.py ecrire_plus` | fichier caché / système de même nom refusé ; clé qui perd les données en silence (131 072 octets) détectée ; 4 bits réservés des entrées FAT conservés ; **clé creuse de 16 Go** (clusters de 16 Ko, comme celle de Téo) avec un cluster libre au-delà de 65 535 ; clé qui se remplit pendant la copie : FAT rendue identique |

Modifications de `tb_system_ref.v` (clé simulée) : `WRITE(10)` (écriture dans l'image, doublons ignorés, injection : protégée, STALL, NAK, ACK perdu, erreur de média) ; `fake_keyboard` ouvre l'image en lecture/écriture. `tb_usb6` : le test « commande 2 » devient « commande 3 » (inconnue, erreur `0x20`).

### 20.3 Fichiers de l'étape 8

Carte E/S : `es/es_ref.v`, `es/usb_host_es.v`. Programme : `exemples/usb.asm`, `exemples/USB.IMX`, `outils/usb_main.asm`, `outils/usb_drv.asm`, `outils/usb_wr.asm` (nouveau), `outils/mk_usb.py`. Tests : `tb_usb8.v`, `tb_usb8u.v`, `exemples/usb_fat_wsim.asm`, `outils/usb_sim_wmain.asm`, `outils/mk_usb8.py`, `outils/mk_usb8u.py`, `outils/test_usb_emu.py`, `outils/im1emu.py` (`DiskKey` : écriture), `tb_system_ref.v`, `tb_usb6.v`, `tb_usb6u.v`, `exemples/usb_disk.asm`, `run_tests.sh`. Sauvegardes des versions précédentes : `build/step8_backup/`.

### 20.4 Retour en arrière

La carte CPU n'a pas changé. Pour revenir à l'étape 7 : reflasher la carte E/S avec l'ancien bitstream (ou resynthétiser avec les sources de `build/step8_backup/`), et ne pas lancer la nouvelle version de `usb.imx`.

### 20.5 Mise en route, dans l'ordre

1. **Fermer puis rouvrir** `es/im1_es.gprj` dans Gowin ; synthèse, place & route, flash de la **carte E/S**. Contrôler dans le rapport : 3 BSRAM environ, **0 violation de setup** et l'horloge USB au-dessus de 48 MHz (§20.7).
2. Vérifier que **rien n'a régressé** : clavier (`R F080` = `0015`), `ls` du programme `usb` sur ta clé, `cp /usb/… /sd/…` (étape 7).
3. **Test au bas niveau avec la clé de TEST** (au moniteur) : `W F086 0000`, puis 256 fois `W F085 xxxx` (par exemple `1234`), `W F083 yyyy` / `W F084 0000` avec un LBA **en dehors du système de fichiers** (par exemple le secteur `0001` : la zone entre le MBR et le début de la partition, qui commence au secteur 32 sur une clé formatée comme les tiennes ; `R F087` / `R F088` donnent la taille de la clé), `W F082 0002`, attendre `R F081` = `0009`, `R F089` = `0000` ; relire avec `W F082 0001` puis `W F086 0000` et lire `R F085`.
4. **Le vrai test** : mettre sur la SD un petit fichier (par exemple un `.txt`), `run usb.imx`, `cp /sd/TEST.TXT /usb/TEST.TXT` : des points, puis `OK : N octets copies et verifies`. Puis `ls` : le fichier est là.
5. **Sur le Mac** : brancher la clé, comparer (`shasum -a 256` du fichier de la SD et de celui de la clé), puis `diskutil unmount` et `fsck_msdos -n /dev/diskNsM` sur la clé (ou « Premiers secours » dans Utilitaire de disque).
6. Essais à faire ensuite : un fichier de quelques Mo (vitesse d'écriture réelle), un nom déjà présent (refus), une clé protégée en écriture si elle a un interrupteur (message `protegee en ecriture`).

### 20.6 Si ça ne marche pas

| Symptôme | Cause probable |
|---|---|
| `cle : erreur SCSI (0x4xxx)` dès la première écriture | clé qui refuse `WRITE(10)` ou protégée : lire `R F089` (§18.3) |
| `cle : protegee en ecriture` | interrupteur de la clé ou clé en lecture seule |
| `existe deja sur la cle` | le nom est déjà dans la racine (fichier **ou dossier**) ; choisir un autre nom : `cp /sd/NOM.EXT /usb/AUTRE.EXT` |
| `repertoire plein` | la racine de la clé n'a plus d'entrée libre (elle ne grandit pas) |
| `plus de cluster libre` | clé pleine |
| `l'etat de la cle est INCERTAIN` ou `des clusters […] ont pu rester occupes` | la clé a cessé de répondre pendant le nettoyage : la passer à `fsck_msdos` sur le Mac avant de s'en resservir (§20.1) |
| `ERREUR : la taille du fichier de la cle est fausse` / différence à la vérification | à me signaler avec le nom et la taille |
| rien ne change après resynthèse | l'ancien bitstream est encore chargé : Gowin n'a pas rechargé les sources, refermer/rouvrir le projet |

### 20.7 Synthèse d'essai (21/12/2026, `gw_sh`, copie du projet)

| | Étape 7 (13/12) | Étape 8 |
|---|---|---|
| Logique | 6 134 / 20 736 (30 %) | 6 977 / 20 736 (34 %) |
| Bascules | 4 052 | 5 123 |
| BSRAM | 2 / 46 | 3 / 46 |
| Horloge du bus (25,2 MHz demandés) | 93,5 MHz | 61,4 MHz |
| Horloge USB (48 MHz demandés) | 51,07 MHz | **50,71 MHz**, marge 1,115 ns |

Aucune violation de setup ni de hold. La marge à 48 MHz est faible : la relire dans le rapport de Gowin après **ta** synthèse, qui peut placer les cellules autrement.

### 20.8 Ce qui reste hors bancs (à voir sur les cartes)

Vraies clés (les modèles réagissent différemment : cache d'écriture interne, temps d'écriture, `NAK` longs), vitesse réelle d'écriture, lecteur Mac qui relit un FSInfo « inconnu » sans se plaindre.

### 20.9 Résultat sur les vraies cartes

Essais de Téo du 21/12/2026, clé SanDisk Cruzer Blade 15,7 Go (FAT32, clusters de 16 Kio) dans le port 1, commandes par l'UART :

| Essai | Résultat |
|---|---|
| `R F080`, `R F081` | `001B` (clé full-speed configurée), `0009` (prête + présente) |
| `ls` dans `usb.imx` | 15 entrées, dossiers cachés compris |
| `cp /usb/TEST.TXT /sd/TEST.TXT` | `OK : 13 octets copies et verifies` |
| `cp /sd/TEST.TXT /usb/RETOUR.TXT` | `OK : 13 octets copies et verifies` : **première écriture sur une vraie clé** |
| `fsck_msdos -n` sur le Mac après cette écriture | les 3 phases passent ; seul message : `Free space in FSInfo block is unset`, voulu (§20.1) |
| suite de la fiche d'essai (100 Ko et 2 Mo dans les deux sens, nom existant refusé, source absente) | « tout marche » (Téo) ; durées et sommes SHA-256 **non relevées** |

Pas encore essayé : clé sur le port 2 (le port 2 lui-même est reconnu depuis le 21/12/2026, §17.7), clé retirée pendant une écriture.

---

## 21. Commandes de la clé au prompt du moniteur (21/12/2026)

### 21.1 Ce qui change

| Commande, au prompt `>` | Effet |
|---|---|
| `ls /usb` | racine de la clé (`ls` seul : la carte SD, comme avant) |
| `cp /usb/A.EXT [/sd/B.EXT]` | clé → SD, puis relecture et comparaison ; sans destination : même nom |
| `cp /sd/A.EXT [/usb/B.EXT]` | SD → clé, puis relecture et comparaison ; un fichier existant sur la clé n'est jamais remplacé |

Le moniteur reprend la main après chaque commande. `run usb.imx` et son invite `usb> ` existent toujours.

**`USB.IMX` doit rester sur la carte SD**, dans sa version du 21/12/2026 ou plus récente. La ROM reconnaît la commande et charge ce programme, qui relit la ligne tapée. S'il manque : `il faut USB.IMX sur la carte SD`. Avec un ancien `USB.IMX`, on tombe sur l'invite `usb> ` au lieu d'exécuter la commande.

**Une commande `cp` ou `ls /usb` écrase le programme présent en RAM** (`0x1100-0x245C` pour le code, puis variables et tampons jusqu'à `0x7BFF`), comme `run` et `gif`.

**Pourquoi le code n'est pas en ROM** : `USB.IMX` fait 4 957 mots. La RAM du moniteur était pleine (1 mot libre) et la ROM d'extension doit rester sous 2 048 mots, sinon elle passe de 4 à 8 BSRAM (rapport 14 §5) alors que la carte CPU en utilise déjà 44 sur 46.

### 21.2 Comment c'est fait

- **Table des mots-commandes** (`FS`, `LS`, `CAT`…) : déplacée du moniteur vers la ROM d'extension, adresse fixe `0x9005` (`EXT_TAB`). Cela libère 36 mots dans le moniteur ; il en reste 7 après l'ajout de trois lignes d'aide. **`monitor_uart.hex` et `monitor_ext.hex` vont maintenant ensemble** : avec un seul des deux à jour, les commandes à plusieurs lettres ne marchent plus.
- **`x_ls`** (`outils/monitor_ext.asm`) : si l'argument est `/usb`, saut vers `x_usb`, sinon `cmd_ls` du moniteur. **`x_usb`** vérifie que `USB.IMX` est sur la SD puis saute dans `cmd_run`.
- **`usb_main`** (`outils/usb_main.asm`) : si la ligne tapée (`BUF`, `0x0F10`) commence par `ls` ou `cp`, une seule commande puis retour ; sinon l'invite `usb> `.
- **Noms interdits en FAT** (§12 point 20) : `x_pnup` (`0x9004`) met en majuscule et refuse les codes sous `0x20` et `" * + , / : ; < = > ? [ \ ] |`. Il est appelé par `fs_pname`, donc il vaut pour `cat`, `rm`, `run` et l'API fichiers. Un fichier déjà créé avec un tel nom ne peut plus être effacé que sur le Mac. `outils/fs_fragment.asm` garde l'ancienne routine, que `usb.imx` recopie, pour que ce programme ne dépende pas de la ROM.

### 21.3 Tests

`python3 outils/test_usb_emu.py natif` : vraies ROM, `USB.IMX` lu sur la SD émulée, RAM des programmes salie avant chaque commande. Il vérifie les commandes dans les deux sens, le retour au moniteur à chaque fois, `ls` inchangé pour la SD, les refus, la clé absente, `USB.IMX` absent, 13 noms interdits et 4 noms permis, puis `fsck.fat` et `mtools` sur les deux supports. Quatre fautes volontaires, quatre détectées. Suite complète (21/12/2026, 6 travailleurs, 3 805 s) : **176 tests réussis sur 177**. Le test en échec, `test_im1convert`, ne concerne pas la carte E/S et n'a pas été modifié ici ; relancé seul, il passe (`echecs : 0`). Il vérifie qu'aucun dossier `im1convert-*` n'est apparu dans le dossier temporaire commun à tout le Mac : il échoue donc dès qu'un autre moteur IM-1 Convert tourne en même temps (reproduit en lançant six copies à la fois). La ligne exacte de l'échec pendant la suite n'a pas été conservée : cette cause est probable, pas prouvée.

### 21.4 Synthèse (`outils/gw_build_cpu.sh`, 21/12/2026)

| Carte CPU | Logique | Registres | BSRAM | Fmax `clk_pix` (25,2 MHz demandés) |
|---|---|---|---|---|
| `CPU_VIDEO = 1` | 2 897 | 1 410 | 44/46 | 44,46 MHz |
| `CPU_VIDEO = 0` | 2 459 | 1 284 | 40/46 | 50,07 MHz |

Mêmes chiffres qu'au rapport 16 §28.1 : le Verilog n'a pas changé, seul le contenu des ROM change. La ROM d'extension passe de 1 304 à 1 492 mots.

### 21.5 Mise en route

1. Copier `exemples/USB.IMX` sur la carte SD (il remplace l'ancien).
2. **Carte CPU seulement** : charger le bitstream fait par `sh outils/gw_build_cpu.sh 1 build/cpu1` ; ou copier `monitor_uart.hex` **et** `monitor_ext.hex` dans `src/` du projet Gowin, le fermer, le rouvrir et resynthétiser. La carte E/S ne change pas.
3. `h` montre les trois nouvelles lignes d'aide ; puis `ls /usb`, une copie dans chaque sens, `ls`.

**Retour en arrière** : recharger l'ancien bitstream de la carte CPU. Le nouveau `USB.IMX` marche aussi avec l'ancienne ROM, par `run usb.imx`.

### 21.6 Résultat sur les vraies cartes

*À remplir après l'essai.*
