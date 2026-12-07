# IM-1 — Rapport 03 : mémoire, bus et entrées/sorties

> Comment le CPU accède à la RAM, à la VRAM et aux périphériques (clavier, curseur, LEDs, timer).
> Principe : **tout est une adresse**. Le CPU ne connaît que `LW` et `SW`. Un **décodeur d'adresses** aiguille chaque accès vers le bon bloc.
> Statut : **[PROPOSITION] v0.1**. Les adresses sont des adresses de **mots de 16 bits**.

---

## 1. Carte mémoire

```
 Adresse (mot)   Taille        Contenu                         Matériel
 ┌─────────────┐
 │ 0x0000      │  4 K mots     MONITEUR (code + données)       BSRAM, initialisée par monitor.hex
 │   ...       │               dont variables en 0x0F00–0x0FFF
 │ 0x0FFF      │
 ├─────────────┤
 │ 0x1000      │  28 K mots    RAM UTILISATEUR                 BSRAM
 │   ...       │               (programmes saisis avec E/G)
 │ 0x7FFF      │               la pile descend depuis 0x7FFF
 ├─────────────┤
 │ 0x8000      │  2 400 mots   VRAM : 80 × 30 cases            BSRAM double port
 │ 0x895F      │               (CPU d'un côté, vidéo de l'autre)
 │ 0x8960      │               inutilisé (reste du 3e bloc VRAM)
 │ 0x8FFF      │
 ├─────────────┤
 │ 0x9000–0x9FFF │ 4 K mots    EXTENSION DU MONITEUR : ROM exécutable, lecture seule (`monitor_ext.hex`, rapport 08 M6) ; l'image 4 bits par pixel est en SDRAM, banques 504–507 (rapport 12)
 │ 0xA000–0xBFFF │ 8 K mots    FENÊTRE 0 sur la SDRAM (banque BANK0)   SDRAM intégrée (rapport 08)
 │ 0xC000–0xDFFF │ 8 K mots    FENÊTRE 1 sur la SDRAM (banque BANK1)
 │ 0xEFFF      │               futur : police modifiable…
 ├─────────────┤
 │ 0xF000      │  256 mots     REGISTRES D'E/S                 bascules (logique)
 │ 0xF0FF      │
 ├─────────────┤
 │ 0xF100      │               réservé
 │ 0xFFFF      │
 └─────────────┘
```

Lectures : Harris & Harris 6.5.1 (*The Memory Map*) et chapitre 9 (*Memory-Mapped I/O*).

### Pourquoi le moniteur est en RAM et non en ROM ?
Une BSRAM peut recevoir un **contenu initial** à la configuration du FPGA (avec `$readmemh` dans le Verilog). On obtient donc une « ROM » qui est en fait une RAM préchargée. Avantage : un seul bloc mémoire pour tout. Inconvénient : un programme buggé peut écraser le moniteur. Option : bloquer les écritures sous 0x1000 (un `if` dans le décodeur). Je te conseille de **l'ajouter dès le départ**, ça t'évitera de devoir reprogrammer la carte à chaque plantage.

---

## 2. Organisation physique : la RAM double port

Le CPU (rapport 02) a **deux ports** : un pour les instructions (A), un pour les données (B). Les BSRAM du GW2AR-18 sont **double port vrai** : deux accès indépendants par cycle, sur la même mémoire.

```
                     RAM 32 K × 16 (32 blocs BSRAM)
               ┌──────────────────────────────────────┐
  i_addr ─────►│ Port A  (lecture seule)              │
  i_data ◄─────│   → instructions                     │
               │                                      │
  d_addr ─────►│ Port B  (lecture / écriture)         │
  d_wdata ────►│   → données (LW / SW)                │
  ram_we ─────►│                                      │
  ram_q  ◄─────│                                      │
               └──────────────────────────────────────┘
```

Une seule mémoire, deux chemins : c'est une architecture **von Neumann** (le moniteur peut écrire un programme puis l'exécuter), avec l'efficacité d'une architecture **Harvard** (fetch et donnée en parallèle).

### Description Verilog qui donne une BSRAM double port

```verilog
module ram_dp #(parameter AW = 15, parameter INIT = "monitor.hex") (
    input  wire          clk,
    input  wire [AW-1:0] a_addr,             // port A : instructions
    output reg  [15:0]   a_q,
    input  wire [AW-1:0] b_addr,             // port B : données
    input  wire [15:0]   b_wdata,
    input  wire          b_we,
    output reg  [15:0]   b_q
);
    reg [15:0] mem [0:(1<<AW)-1];
    initial $readmemh(INIT, mem);            // contenu initial = moniteur

    always @(posedge clk) a_q <= mem[a_addr];             // lecture synchrone
    always @(posedge clk) begin
        if (b_we) mem[b_addr] <= b_wdata;
        b_q <= mem[b_addr];
    end
endmodule
```

- **`initial $readmemh`** : en synthèse, Gowin s'en sert comme contenu de départ des BSRAM. Fichier texte, un mot hexa par ligne.
- **Les deux `always @(posedge clk)`** avec lecture registrée : c'est la forme que l'outil reconnaît comme BSRAM double port. Vérifie quand même dans le rapport de synthèse. Si Gowin refuse l'inférence, il reste l'IP générateur de BSRAM (primitive `DPB`). La primitive reste autorisée par ta règle « from scratch ».
- **Lecture pendant écriture à la même adresse** : la valeur rendue (ancienne ou nouvelle) dépend du mode du bloc. Le CPU ne le fait jamais en même temps, donc ce n'est pas un problème ici.

---

## 3. Le décodeur d'adresses (port B)

```
                          d_addr[15:12]
                               │
                 ┌─────────────┼────────────────┐
                 ▼             ▼                ▼
          0x0..0x7           0x8          0xF et [11:8] = 0
         sel_ram          sel_vram            sel_io
            │                 │                 │
       RAM port B        VRAM port A       registres E/S
            │                 │                 │
            └─────── mux (sélection mémorisée 1 cycle) ──► d_rdata
```

```verilog
    wire sel_ram  = (d_addr[15] == 1'b0);
    wire sel_vram = (d_addr[15:12] == 4'h8);
    wire sel_io   = (d_addr[15:8]  == 8'hF0);

    assign ram_we  = d_we & sel_ram & (d_addr >= 16'h1000);   // protection du moniteur
    assign vram_we = d_we & sel_vram;
    assign io_we   = d_we & sel_io;

    // Les mémoires répondent 1 cycle plus tard : on mémorise QUI a été choisi
    reg [1:0] rsel;
    always @(posedge clk) rsel <= {sel_io, sel_vram};

    assign d_rdata = rsel[1] ? io_q  :
                     rsel[0] ? vram_q :
                               ram_q;
```

**Point subtil** : la donnée revient **un cycle après** l'adresse. Au moment où elle arrive, `d_addr` a peut-être déjà changé. Il faut donc **mémoriser la sélection** (`rsel`) au même rythme que la mémoire. C'est l'erreur classique : sans ça, le CPU lit parfois la mauvaise mémoire. Pour la même raison, les registres d'E/S doivent eux aussi répondre **avec un cycle de retard** (sortie `io_q` registrée), pour que tous les blocs aient le même comportement.

**Extension du moniteur (`0x9000`–`0x9FFF`, rapport 08 M6)** : une ROM de 4 K mots (4 blocs BSRAM), sans port d'écriture, remplie depuis `monitor_ext.hex`. Elle a **deux** chemins : le port données (`sel_ext`, code `rsel = 7`, comme les autres mémoires) et le port instructions. Comme le CPU lit ses instructions dans la RAM, un petit multiplexeur choisit l'origine : `ext_sel_q` mémorise, avec le même retard d'un cycle que la mémoire, que `i_addr[15:12]` valait 9, et `i_data = ext_sel_q ? sortie de la ROM : sortie de la RAM`. Le CPU peut donc exécuter du code en `0x9000` sans qu'aucun cycle ne change (rapport 08 §3.6).

---

## 4. Registres d'entrées/sorties [PROPOSITION]

| Adresse | Nom | Accès | Bits | Description |
|---|---|---|---|---|
| `0xF000` | `KBD_STATUS` | L | [0] = un événement attend dans la FIFO ; [1] = clavier énuméré (prêt) ; [2] = FIFO a débordé (remis à 0 à la lecture) | |
| `0xF001` | `KBD_DATA` | L | [7:0] = code HID de la touche (*usage*) ; [15:8] = modificateurs (Ctrl, Maj, Alt, AltGr…) | **la lecture retire l'événement de la FIFO** |
| `0xF002` | `KBD_LEDS` | É | [0] Verr. Num, [1] Verr. Maj, [2] Arrêt défil. | plus tard (voir rapport 05) |
| `0xF010` | `CURSOR_POS` | L/É | [11:0] = index de case 0…2399 | curseur matériel |
| `0xF011` | `CURSOR_CTRL` | L/É | [0] visible, [1] clignotant | |
| `0xF020` | `TIMER_MS` | L | [15:0] compteur de millisecondes (tourne en boucle) | délais, clignotement, répétition |
| `0xF030` | `LEDS` | É | [5:0] → les 6 LEDs de la carte | **ton meilleur outil de débogage** |
| `0xF031` | `BUTTONS` | L | [0] S1, [1] S2 | |
| `0xF040` | `UART_STATUS` | L | [0] octet reçu, [1] émetteur libre | phase P5 (confirmée) |
| `0xF041` | `UART_DATA` | L/É | [7:0] | phase P5 |
| `0xF060` | `BANK0` | L/É | [8:0] banque SDRAM vue par la fenêtre `0xA000–0xBFFF` (reset 0) | adresse SDRAM = {BANK, adresse CPU[12:0]} : 512 banques × 8 192 mots = 8 Mo ; accès lent (`d_ready`) |
| `0xF061` | `BANK1` | L/É | [8:0] banque vue par la fenêtre `0xC000–0xDFFF` (reset 1) | |
| `0xF062` | `SDRAM_STAT` | L | [0] initialisation de la SDRAM terminée | |

### Le piège de la lecture « destructive » (`KBD_DATA`)

Lire `KBD_DATA` doit retirer **un seul** événement de la FIFO. Avec un CPU multicycle, l'adresse reste présente plusieurs cycles. Si tu dépiles « tant que l'adresse vaut 0xF001 », tu perds des touches. Solution : dépiler uniquement sur l'impulsion **`d_re`**, qui ne dure qu'un cycle (rapport 02, état EXEC de LW) :

```verilog
    wire kbd_pop = d_re & sel_io & (d_addr[7:0] == 8'h01);
```

### LEDs de la Tang Nano 20K
Les 6 LEDs s'allument sur un **niveau bas** (wiki Sipeed : *low voltage level enable*). Inverse donc dans le matériel (`assign led = ~leds_reg;`), pour qu'un 1 écrit par le programme allume la LED.

---

## 5. Passer des données d'une horloge à une autre (CDC)

Le bloc USB tourne à **12 MHz**, le CPU à **25,2 MHz**. Les deux horloges n'ont aucun rapport de phase entre elles.

**Le problème : la métastabilité.** Si une bascule échantillonne un signal exactement pendant qu'il change, sa sortie peut rester « entre 0 et 1 » un moment, puis tomber au hasard. Analogie : une pièce lancée qui reste un instant sur la tranche avant de tomber.

**Solution pour 1 bit : le synchroniseur à 2 bascules.** On laisse un cycle complet à la première bascule pour se stabiliser :

```verilog
    reg [1:0] sync;
    always @(posedge clk_cpu) sync <= {sync[0], signal_usb};
    wire signal_ok = sync[1];      // utilisable sans risque dans le domaine CPU
```

**Pour un mot de 16 bits (l'événement clavier), on ne synchronise PAS chaque bit séparément** : ils pourraient arriver décalés d'un cycle les uns par rapport aux autres, et le mot serait faux. On utilise la **poignée de main par bascule (« toggle »)** :

```
  Domaine USB (12 MHz)                     Domaine CPU (25,2 MHz)
  ┌──────────────────────┐                 ┌─────────────────────────────┐
  │ evt_data ← événement │  ── 16 bits ──► │ (stable : lu seulement      │
  │ (ne bouge plus)      │                 │  après la synchro du toggle)│
  │ evt_toggle ← ~toggle │  ── 1 bit ────► │ 2 bascules → détection de   │
  │                      │                 │ changement → copie evt_data │
  │                      │                 │ → empile dans la FIFO 16    │
  │                      │                 │   entrées (domaine CPU)     │
  └──────────────────────┘                 └─────────────────────────────┘
```

1. Côté USB : on écrit `evt_data`, **puis** on inverse `evt_toggle`.
2. Côté CPU : on synchronise `evt_toggle` sur 2 bascules. Quand sa valeur change, `evt_data` est stable depuis longtemps : on peut le copier sans risque.
3. Une règle à respecter : ne pas envoyer deux événements à moins de quelques cycles CPU d'écart. Le clavier en produit au plus un par milliseconde, donc la marge est énorme.

La FIFO de 16 événements est ensuite entièrement dans le domaine CPU : c'est une FIFO **synchrone**, beaucoup plus simple qu'une FIFO asynchrone.

---

## 6. Reset

```verilog
    // Reset synchronisé pour chaque domaine d'horloge
    reg [1:0] rst_sync_cpu;
    always @(posedge clk_cpu or negedge pll_lock)
        if (!pll_lock) rst_sync_cpu <= 2'b00;
        else           rst_sync_cpu <= {rst_sync_cpu[0], 1'b1};
    wire rst_n_cpu = rst_sync_cpu[1];
```

- Le reset est **activé immédiatement** (asynchrone) quand la PLL décroche, mais **relâché de façon synchrone**, sur un front de l'horloge du domaine. Sinon, certaines bascules sortiraient du reset un cycle avant d'autres.
- Même chose pour le domaine USB avec le `lock` de la PLL #2.
- Tu peux ajouter un bouton (S1 ou S2) pour un reset manuel : bouton OU `!pll_lock`.

---

## 7. Budget BSRAM (rappel du rapport 00)

| Mémoire | Organisation | Blocs (1 K × 16 chacun) |
|---|---|---|
| RAM | 32 K × 16 | 32 |
| VRAM | 2 400 × 16 (arrondi à 3 K) | 3 |
| Police | 4 K × 8 | 2 |
| **Total** | | **37 / 46** |

Si un jour il te faut plus de mémoire : la **SDRAM intégrée de 64 Mbit** (8 Mo). Elle demande un contrôleur SDRAM (rafraîchissement, latences), ce qui est un vrai projet en soi. C'est à garder pour une phase « extensions ».

---

## 8. À décider / valider

- [ ] Carte mémoire OK ? (la taille du moniteur, 4 K mots, est largement suffisante)
- [ ] Protection en écriture du moniteur (0x0000–0x0FFF) : oui / non
- [ ] Liste des registres E/S : en ajouter ou en retirer ?
- [x] UART : oui (phase P5)
