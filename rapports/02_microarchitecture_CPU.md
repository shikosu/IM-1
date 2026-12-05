# IM-1 — Rapport 02 : microarchitecture du CPU

> Comment construire le matériel qui exécute l'ISA du rapport 01.
> **Choix proposé : un CPU multicycle à contrôle câblé** (une machine d'états). C'est le plus simple à mettre au point, et il colle naturellement aux mémoires BSRAM du FPGA.
> ✅ J'ai écrit un modèle de référence de cette microarchitecture et je l'ai simulé avec Icarus Verilog sur 4 programmes de test (ceux du rapport 01, plus un test des flags, de la pile et des décalages) : tout passe. Les extraits ci-dessous viennent de ce modèle. Le code complet n'est pas donné, c'est ton travail ; les extraits sont là pour te guider.

---

## 1. Single-cycle, multicycle ou pipeline ?

| Type | Principe | Avantage | Inconvénient pour IM-1 |
|---|---|---|---|
| **Single-cycle** | une instruction entière par cycle d'horloge | le plus simple sur papier | les BSRAM ont une lecture **synchrone** (la donnée arrive un cycle après l'adresse) : lire l'instruction **et** une donnée dans le même cycle est impossible sans bricolage |
| **Multicycle** ✅ | chaque instruction passe par plusieurs étapes, une par cycle | simple, s'adapte à la latence des BSRAM, ALU partagée | 3 à 5 cycles par instruction (largement suffisant ici) |
| **Pipeline** | plusieurs instructions en cours en même temps | ~1 instruction par cycle | aléas (*hazards*), *forwarding* : à garder pour IM-1 v2 |

Analogie : le single-cycle, c'est un cuisinier qui doit faire tout le plat en une seule fois. Le multicycle, c'est le même cuisinier qui fait une étape à la fois (couper, cuire, dresser). Le pipeline, c'est une chaîne de cuisiniers qui travaillent chacun sur un plat différent.

Lectures : Harris & Harris **7.4 Multicycle Processor** (le plus proche de ce qu'on fait), CSAPP 4.3.1 (découpage en étapes), Patterson & Hennessy 4.3 et 4.4.

---

## 2. Vue d'ensemble du chemin de données

```
                  ┌───────────────────────────────────────────────────────┐
                  │                       CPU IM-1                        │
                  │                                                       │
     i_data ──────┼──►┌────┐  ir                                          │
     (port A)     │   │ IR │──────► décodage : op, rd, rs1, rs2, fn,      │
                  │   └────┘        imm6, imm8, imm9, imm12                │
     i_addr ◄─────┼──┐                                                    │
                  │  │  ┌────┐   pc+imm9 / pc+imm12 / A+imm6              │
                  │  └──│ PC │◄──────────────────────────────┐            │
                  │     └────┘──►(+1)──► pc                  │            │
                  │                                          │            │
                  │   ┌────────────────┐  A   ┌──────┐       │            │
                  │   │  Banc de       │─────►│      │ alu_y │            │
                  │   │  registres     │  B   │ ALU  │───────┼──► d_addr ─┼──► port B
                  │   │  R1..R7        │──┬──►│      │       │            │
                  │   │  (R0 = 0)      │  │   └──┬───┘       │  B ────────┼──► d_wdata
                  │   └──────▲─────────┘  │imm6  │ Z N C V   │            │
                  │          │            └──────┘           │            │
                  │          │ résultat :  alu_y / d_rdata / pc / imm8    │
                  │          └────────────────────────────────            │
                  │                                     ┌───────┐         │
                  │                                     │ FLAGS │         │
                  │                                     └───────┘         │
                  │   Machine d'états (FETCH, DECODE, EXEC, MEM, WB, HALT, DIV)│
                  └───────────────────────────────────────────────────────┘
```

**Interface du module `cpu`** (deux ports mémoire, voir rapport 03) :

| Signal | Sens | Rôle |
|---|---|---|
| `clk`, `rst_n` | entrée | horloge 25,2 MHz, reset actif bas |
| `i_addr[15:0]` | sortie | adresse d'instruction (= PC), vers le port A de la RAM |
| `i_data[15:0]` | entrée | instruction lue, **disponible 1 cycle après** `i_addr` |
| `d_addr[15:0]` | sortie | adresse de donnée, vers le port B |
| `d_wdata[15:0]`, `d_we` | sortie | donnée à écrire et ordre d'écriture |
| `d_re` | sortie | impulsion de lecture (utile pour les registres E/S « destructifs », comme la FIFO clavier) |
| `d_rdata[15:0]` | entrée | donnée lue, **1 cycle après** `d_addr` (ou après la fin de l'attente, voir `d_ready`) |
| `d_ready` | entrée | (phase M1, rapport 08 §3.2) 0 = mémoire lente occupée : le CPU attend en `MEM` (après un LW) ou en `FETCH` (après un SW) sans rien changer. Vaut 1 en permanence pour la BSRAM, la VRAM et les E/S : aucun cycle de plus |
| `halted` | sortie | 1 quand le CPU a exécuté `HALT` (à brancher sur une LED) |

---

## 3. La machine d'états

```
            reset
              │
              ▼
        ┌──────────┐   la RAM lit l'adresse PC
   ┌───►│  FETCH   │
   │    └────┬─────┘
   │         ▼
   │    ┌──────────┐   IR ← instruction ; PC ← PC + 1
   │    │  DECODE  │
   │    └────┬─────┘
   │         ▼
   │    ┌──────────┐   selon l'opcode :
   │    │   EXEC   │── ALU/ADDI/LLI/LUI : écrit rd (+ flags) ──────────┐
   │    └──┬───┬───┘── SW : lance l'écriture ─────────────────────────┤
   │       │   │   ── Bcc/JAL/JALR : met à jour PC ───────────────────┤
   │       │   └── HALT ─► ┌──────┐                                   │
   │       │               │ HALT │ (bloqué jusqu'au reset)           │
   │       │ LW            └──────┘                                   │
   │       ▼                                                          │
   │    ┌──────────┐   la RAM lit d_addr                              │
   │    │   MEM    │                                                  │
   │    └────┬─────┘                                                  │
   │         ▼                                                        │
   │    ┌──────────┐   rd ← d_rdata                                   │
   │    │    WB    │                                                  │
   │    └────┬─────┘                                                  │
   └─────────┴────────────────────────────────────────────────────────┘
```

| Instruction | Cycles | Remarque |
|---|---|---|
| ALU, ADDI, LLI, LUI, Bcc, JAL, JALR, SW | **3** | FETCH → DECODE → EXEC |
| LW | **5** | + MEM + WB |
| MUL, MULHU, MULH (ISA v1.1) | **3** | le multiplieur (bloc DSP) calcule pendant EXEC |
| DIVU, REMU, DIV, REM (ISA v1.1) | **20** (3 si diviseur = 0) | EXEC, puis l'état `DIV` : 16 itérations + 1 cycle d'écriture de `rd` |

À 25,2 MHz, ça donne environ **7 à 8 millions d'instructions par seconde**. Mesuré en simulation sur la boucle de test du rapport 01 : 70 cycles pour tout le programme, dont 10 tours de boucle de 6 cycles (ADDI 3 + BNE 3).

**La division (ISA v1.1) : l'état `DIV`.** Un diviseur « de lycée » pose la division à la main : un chiffre du quotient par étape. Le matériel fait pareil, **un bit par cycle** (méthode *restoring*) :

```
 à chaque cycle :  (reste, dividende) décalés d'un bit vers la gauche
                   si reste >= diviseur :  reste = reste - diviseur ; bit de quotient = 1
                   sinon                :  bit de quotient = 0
 au bout de 16 cycles : le quotient est dans le registre dq, le reste dans dr
```

Pendant `EXEC`, le CPU mémorise le dividende et le diviseur (en valeur absolue pour `DIV`/`REM`, avec le signe à remettre à la fin), puis passe dans l'état `DIV` (16 cycles de calcul + 1 cycle où `rd` est écrit), puis retourne en `FETCH`. Tout le reste du CPU est figé pendant ce temps. Le diviseur a **sa propre attente** : il n'utilise pas `d_ready`, qui ne concerne que la mémoire de données. Un diviseur nul est traité tout de suite, en `EXEC` (résultat `0xFFFF`, ou le dividende pour le reste). Le multiplieur, lui, est purement combinatoire (un bloc DSP 17×17 signé) : le résultat est prêt à la fin de `EXEC`.

**Pourquoi FETCH ne fait « rien » ?** Pendant FETCH, l'adresse PC est présentée à la BSRAM, qui la mémorise sur le front d'horloge suivant. La donnée sort donc pendant DECODE : c'est la latence d'un cycle de la lecture synchrone. Le même principe explique l'état MEM pour LW.

---

## 4. Extraits de code (Verilog)

### 4.1 L'ALU (module complet, c'est le cœur du calcul)

```verilog
module alu (
    input  wire [15:0] a, b,
    input  wire [2:0]  fn,          // = champ fn de l'instruction
    output reg  [15:0] y,
    output wire        z, n,
    output reg         c, v
);
    // Addition et soustraction sur 17 bits : le 17e bit donne la retenue / l'emprunt
    wire [16:0] sum  = {1'b0, a} + {1'b0, b};
    wire [16:0] diff = {1'b0, a} - {1'b0, b};

    always @(*) begin
        c = 1'b0; v = 1'b0;                          // valeurs par défaut (évite les latches)
        case (fn)
            3'd0: begin y = sum[15:0];  c = sum[16];
                        v = (a[15] == b[15]) && (y[15] != a[15]); end
            3'd1: begin y = diff[15:0]; c = diff[16];             // c = 1 si a < b (emprunt)
                        v = (a[15] != b[15]) && (y[15] != a[15]); end
            3'd2: y = a & b;
            3'd3: y = a | b;
            3'd4: y = a ^ b;
            3'd5: y = a << b[3:0];
            3'd6: y = a >> b[3:0];
            default: y = $signed(a) >>> b[3:0];      // SRA : recopie du bit de signe
        endcase
    end
    assign z = (y == 16'd0);
    assign n = y[15];
endmodule
```

**Explication bloc par bloc :**
- **`sum` / `diff` sur 17 bits** : on ajoute un 0 devant chaque opérande. Le bit 16 du résultat est alors la retenue (ADD) ou l'emprunt (SUB). Avec `{1'b0,a} - {1'b0,b}`, si a < b le résultat « passe sous zéro » et le bit 16 vaut 1 : c'est exactement C = emprunt.
- **Débordement `v`** : en signé, il y a débordement si on additionne deux nombres de même signe et que le résultat change de signe. Pour SUB, il faut deux opérandes de signes différents.
- **`c = 0; v = 0;` en tête du `always @(*)`** : dans un bloc combinatoire, chaque sortie doit recevoir une valeur dans tous les cas, sinon l'outil de synthèse crée un *latch* (mémoire involontaire). C'est l'équivalent du `when others` que tu connais en VHDL.
- **`$signed(a) >>> b`** : `>>>` sur une valeur signée recopie le bit 15 (décalage arithmétique).

### 4.2 Décodage et lecture des registres

```verilog
    // Découpage de l'instruction en champs (fils, aucune logique)
    wire [3:0]  op    = ir[15:12];
    wire [2:0]  rd    = ir[11:9], rs1 = ir[8:6], rs2 = ir[5:3], fn = ir[2:0];
    wire [15:0] imm6  = {{10{ir[5]}},  ir[5:0]};   // extension de signe
    wire [15:0] imm9  = {{7{ir[8]}},   ir[8:0]};
    wire [15:0] imm12 = {{4{ir[11]}},  ir[11:0]};
    wire [7:0]  imm8  = ir[7:0];

    // Banc de registres : R1..R7 en bascules, R0 n'existe pas (lit 0)
    reg  [15:0] rf [1:7];
    wire [2:0]  ra = rs1;
    wire [2:0]  rb = (op == 4'h3 || op == 4'h5) ? rd : rs2;  // SW et LUI lisent [11:9]
    wire [15:0] A  = (ra == 3'd0) ? 16'd0 : rf[ra];
    wire [15:0] B  = (rb == 3'd0) ? 16'd0 : rf[rb];
```

- **`{{10{ir[5]}}, ir[5:0]}`** : on répète 10 fois le bit de signe puis on colle les 6 bits. C'est l'extension de signe *sext*.
- **Le multiplexeur sur `rb`** : c'est la conséquence du choix d'ISA du rapport 01 §4. Pour `SW` (donnée à écrire) et `LUI` (octet bas à conserver), le registre source se trouve dans le champ [11:9].
- **Registres en bascules** et non en BSRAM : il n'y en a que 7 × 16 = 112 bits, et on veut **2 lectures asynchrones** (A et B disponibles dans le même cycle que l'adresse). Harris & Harris 5.5.5 montre le même schéma.

### 4.3 Squelette de la machine d'états

```verilog
    localparam S_FETCH=0, S_DECODE=1, S_EXEC=2, S_MEM=3, S_WB=4, S_HALT=5;

    // Écriture d'un registre en ignorant R0
    task wr(input [2:0] r, input [15:0] val);
        if (r != 3'd0) rf[r] <= val;
    endtask

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= S_FETCH; pc <= 16'd0; d_we <= 1'b0; d_re <= 1'b0;
        end else begin
            d_we <= 1'b0; d_re <= 1'b0;              // impulsions d'un seul cycle
            case (state)
            S_FETCH:  state <= S_DECODE;              // la BSRAM capture i_addr = pc
            S_DECODE: begin ir <= i_data; pc <= pc + 16'd1; state <= S_EXEC; end
            S_EXEC: begin
                state <= S_FETCH;                     // par défaut : instruction suivante
                case (op)
                4'h0, 4'h1: begin wr(rd, alu_y); Z<=az; N<=an; C<=ac; V<=av; end
                4'h2: begin d_addr <= alu_y; d_re <= 1'b1; state <= S_MEM; end   // LW
                4'h6: if (take) pc <= pc + imm9;      // pc vaut déjà PC+1
                4'h9: state <= S_HALT;
                // ... à toi : SW, LLI, LUI, JAL, JALR, opcodes réservés
                endcase
            end
            S_MEM: state <= S_WB;
            S_WB:  begin wr(rd, d_rdata); state <= S_FETCH; end
            S_HALT: state <= S_HALT;
            endcase
        end
    end
```

Points clés :
- **`pc` est déjà incrémenté en DECODE**. En EXEC, `pc` vaut donc l'adresse de l'instruction suivante, ce qui colle à la définition « PC + 1 + offset » du rapport 01.
- **`JALR` avec rd = rs1** (ex. `JALR R7, R7, 0`) : en Verilog, avec `<=`, A est lu **avant** la mise à jour de fin de cycle. Le saut utilise donc bien l'ancienne valeur. Ça marche tout seul, mais teste ce cas explicitement.
- **Opcodes réservés (0xB–0xF, et 0xA avec fn = 011)** : je te conseille de les envoyer vers HALT. Si le CPU s'égare dans des données, il s'arrête au lieu de faire n'importe quoi, et la LED HALT te le signale.
- **Sélection de la condition `take`** : un `case (rd)` combinatoire qui traduit la table du rapport 01 §5.2 (ex. `3'd3: take = N ^ V;` pour BLT).

---

## 5. Table des signaux de contrôle en EXEC

| Opcode | Écrit rd ? | Valeur écrite | Flags ? | Opérande B de l'ALU | Action PC | Mémoire |
|---|---|---|---|---|---|---|
| 0 ALU | oui | `alu_y` | oui | B (registre) | — | — |
| 1 ADDI | oui | `alu_y` | oui | imm6 | — | — |
| 2 LW | oui (en WB) | `d_rdata` | non | imm6 (calcul d'adresse) | — | lecture |
| 3 SW | non | — | non | imm6 (calcul d'adresse) | — | écriture de B |
| 4 LLI | oui | `{8'h00, imm8}` | non | — | — | — |
| 5 LUI | oui | `{imm8, B[7:0]}` | non | — | — | — |
| 6 Bcc | non | — | non | — | `pc + imm9` si `take` | — |
| 7 JAL | R7 | `pc` | non | — | `pc + imm12` | — |
| 8 JALR | oui | `pc` | non | — | `A + imm6` | — |
| 9 SYS | non | — | non | — | — | → HALT |
| A MUL/DIV (v1.1) | oui | produit, quotient ou reste | **non** | B (registre) | — | fn = 011 → HALT ; division : état `DIV` |

---

## 6. Pièges propres au FPGA

| Piège | Symptôme | Solution |
|---|---|---|
| Mémoire décrite avec **lecture asynchrone** (`assign q = mem[addr]`) | la synthèse n'utilise pas de BSRAM, mais des milliers de LUT, et ne tient pas | toujours `always @(posedge clk) q <= mem[addr];` (Harris & Harris 5.5.8). Vérifie dans le rapport de synthèse Gowin que les mémoires sont bien comptées en **BSRAM** |
| Oublier un cas dans un `always @(*)` | *latch* inféré (avertissement de synthèse) | valeurs par défaut en tête de bloc |
| Mélanger `=` et `<=` dans un bloc séquentiel | comportement différent entre la simulation et la carte | `<=` dans `always @(posedge clk)`, `=` dans `always @(*)` |
| Un programme qui modifie l'instruction **juste après** un SW | l'ancienne instruction est exécutée | pas un problème pour le moniteur, qui écrit le programme bien avant de sauter dessus |
| Reset non synchronisé | démarrages aléatoires | reset = `pll_lock` synchronisé sur 2 bascules dans le domaine CPU (rapport 03) |

---

## 7. Alternative : contrôle microprogrammé (comme dans le cours Haggège)

Dans ton projet précédent, tu bloquais sur une **unité de contrôle microprogrammée** (ROM 8 bits d'entrée, 16 bits de sortie). Le contrôle **câblé** proposé ici, avec la machine d'états et le `case (op)`, est plus simple pour une ISA aussi régulière.

Le microprogrammé devient intéressant quand les instructions sont nombreuses et irrégulières (style 8086). Tu pourras le faire en **exercice** une fois IM-1 fonctionnel : remplacer le `case` par une ROM de micro-instructions dont chaque bit pilote un signal de la table §5. Les deux versions doivent passer les mêmes tests. C'est une excellente façon de comprendre la différence entre les deux.

---

## 8. Banc de test (simulation avant la carte !)

**Règle d'or : rien ne va sur la carte avant d'avoir passé la simulation.** Sur la carte tu ne vois rien de l'intérieur. En simulation, tu vois chaque signal à chaque cycle.

Outils sur ton Mac : **Icarus Verilog** (`brew install icarus-verilog`) et un visualiseur de chronogrammes (**GTKWave**, ou **Surfer** si GTKWave pose problème sur Apple Silicon).

### Principe du banc de test

```verilog
`timescale 1ns/1ps
module tb_cpu;
    reg clk = 0, rst_n = 0;
    always #20 clk = ~clk;                       // période 40 ns ≈ 25 MHz

    reg [15:0] mem [0:65535];                    // mémoire « idéale » de simulation
    reg [15:0] i_q, d_q;
    wire [15:0] ia, da, dw; wire we, re, h;

    cpu dut (.clk(clk), .rst_n(rst_n), .i_addr(ia), .i_data(i_q),
             .d_addr(da), .d_wdata(dw), .d_we(we), .d_re(re),
             .d_rdata(d_q), .halted(h));

    // Imite une BSRAM double port : lecture synchrone (1 cycle de latence)
    always @(posedge clk) begin
        i_q <= mem[ia];
        if (we) mem[da] <= dw;
        d_q <= mem[da];
    end

    initial begin
        $dumpfile("cpu.vcd"); $dumpvars(0, tb_cpu);
        $readmemh("test_boucle.hex", mem);       // ton programme assemblé à la main
        #50 rst_n = 1;
        wait (h);                                // attend HALT
        if (dut.rf[1] == 16'h0000) $display("OK   boucle");
        else                       $display("ECHEC boucle : R1=%h", dut.rf[1]);
        $finish;
    end
endmodule
```

- **La mémoire du banc de test** reproduit le comportement des BSRAM (latence d'un cycle). Si le CPU marche avec elle, il marchera avec les vraies.
- **Test auto-vérifiant** : le banc affiche OK ou ÉCHEC tout seul. Tu n'as pas à inspecter les chronogrammes à chaque fois.
- Commandes :
  ```
  iverilog -g2005 -o sim tb_cpu.v cpu.v alu.v
  vvp sim
  gtkwave cpu.vcd
  ```

### Batterie de tests minimale (un fichier `.hex` par test)

| Test | Ce qu'il vérifie | Résultat attendu |
|---|---|---|
| `test_hello.hex` (rapport 01, avec `HALT` au lieu de `B −1`) | LLI, LUI, SW | mem[0x8000] = 0x0F48 |
| `test_boucle.hex` | ADDI, flags Z, BNE arrière | R1 = 0 |
| `test_appel.hex` | JAL, RET, LW, SW (2 appels à `putc`, rapport 06) | mem[0x8000] = 0x0F48, mem[0x8001] = 0x0F69 |
| `test_flags.hex` | CMP, BGT, BLTU, PUSH/POP, SRA, SLL | R3 = 5, R5 = 0xFFFE, R4 = 0x000A |
| *à écrire* | chaque fonction ALU, chaque condition (pris **et** non pris), JALR avec rd = rs1, opcode réservé → HALT | |

Lis Harris & Harris 4.9 (*Testbenches*) et 7.6.3 (*Testbench* du processeur).

---

## 9. Étapes de réalisation du CPU

1. `alu.v` + un petit banc de test qui essaie chaque fonction avec quelques valeurs (dont des cas limites : 0x7FFF + 1, 0 − 1, décalage de 15).
2. `cpu.v` avec seulement **LLI, LUI, SW, HALT** → test_hello.
3. Ajouter ALU + ADDI + Bcc → test_boucle.
4. Ajouter LW, JAL, JALR → test_appel.
5. Tests complets des conditions et des cas limites.
6. Seulement après : synthèse Gowin, lecture du rapport de ressources et de timing (le CPU doit tenir **25,2 MHz** avec de la marge).
