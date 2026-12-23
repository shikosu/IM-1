// =============================================================================
//  IM-1 — IMPLÉMENTATION DE RÉFÉRENCE COMPLÈTE (un seul fichier)
// =============================================================================
//  But : avoir un IM-1 qui marche de bout en bout, pour COMPARER avec ta propre
//  version quand tu l'auras écrite, et pour faire des TESTS.
//
//  Contenu (dans l'ordre du fichier) :
//    1. im1r_alu          ALU 16 bits (rapport 02 §4.1)
//    2. im1r_cpu          CPU multicycle FETCH/DECODE/EXEC/MEM/WB/HALT (rapport 02) + DIV
//    2b. im1r_cpu_rapide  CPU à une instruction par cycle (Irchystem, rapport 03), choisi par CPU_RAPIDE = 1
//    3. im1r_ram          RAM 32 K mots double port (rapport 03 §2)
//    4. im1r_vram         VRAM 80×30 double port (CPU / vidéo)
//    5. im1r_uart         UART 8N1 115 200 bauds (phase P5)
//   5b. im1r_sdspi        maître SPI pour la carte microSD (secteurs bruts)
//    6. im1r_tmds_encoder encodeur TMDS 8b/10b (rapport 04 §3)
//    7. im1r_video        timing 640×480, mode texte 80×30 OU graphique 256×192 (1 bit/pixel)
//   7b. im1r_audio        son : FIFO 1 024 mots + émetteur I2S vers le MAX98357A (rapport 09)
//    8. im1r_usb_phy      USB low-speed couche 1 (NRZI, bit stuffing, SYNC, EOP)
//    9. im1r_usb_xact     USB couches 2-3 (paquets, CRC, transactions SETUP/IN/OUT)
//   10. im1r_usb_kbd      USB couche 4 (énumération, scrutation, événements touches)
//  10b. im1r_sdram        contrôleur de la SDRAM intégrée (8 Mo), fenêtres 0xA000–0xDFFF (phase M5, rapport 08)
// 10b bis. im1r_icache    cache d'instructions, 2 048 mots, pour le code en SDRAM (Irchystem, rapport 03 §3)
// 10b ter. im1r_dcache    cache de données, 1 024 mots, pour LW / SW dans 0xA000–0xDFFF (Irchystem, rapport 03 v1.1 §3)
//  10c. im1r_bridge       pont de bus vers la carte E/S : bus partagé 8 bits, registres 0xF0xx distants (rapport 15)
//  10d. im1r_gbridge      pont de bus vers la carte graphique : même bus, écritures postées, lectures bloquantes (rapport 16)
//   11. im1r_core         tout le système SANS primitive Gowin (simulable tel quel)
//   12. im1r_top          sommet pour la Tang Nano 20K (rPLL, CLKDIV, OSER10, TLVDS_OBUF)
//
//  Tous les modules sont préfixés « im1r_ » (r = référence) : tu peux compiler
//  ta version et celle-ci dans le même banc de test sans conflit de noms.
//
//  Spécification suivie : rapports 00 à 07 du dépôt IM-1 (ISA v1.0 validée),
//  avec les décisions prises le 03/12/2026 :
//    - opcode réservé (0xB–0xF) et SYS réservé (0x92xx–0x9Exx) → HALT ;
//    - ISA v1.1 (phase M2, rapport 08 §3.5) : l'opcode 0xA devient MUL/MULHU/MULH/DIVU/REMU/DIV/REM
//      (fn = 011 reste réservé → HALT) ; ils ne modifient PAS les drapeaux ;
//    - R1–R7 et les drapeaux Z N C V remis à 0 au reset ;
//    - microarchitecture EXACTEMENT celle du rapport 02 (3 cycles, 5 pour LW) ;
//    - écritures interdites en 0x0000–0x0EFF (code et tables du moniteur),
//      la zone variables 0x0F00–0x0FFF reste inscriptible ;
//    - LEDs : paramètre LED_MODE (0 = registre 0xF030, 1 = debug USB + halted, 2 = mise en route, 3 = diagnostic clavier,
//      4 = état de santé : les 6 LEDs allumées = tout fonctionne ; valeur par défaut du sommet) ;
//    - LED RGB WS2812 de la carte (broche 79) : maintenue éteinte par le module im1r_ws_off ;
//    - bouton S1 = reset ; seul S2 reste lisible dans BUTTONS (bit 1).
//
//  Langage : Verilog-2001. Simulation : Icarus Verilog avec -DIM1_SIM
//  (initialise les mémoires à 0 au lieu de X). Fichiers lus par $readmemh :
//  monitor_ref.hex (RAM) et font_ref.hex (police), voir les paramètres de im1r_top.
//
//  Vérifié en simulation (bancs tb_cpu_ref.v et tb_system_ref.v, ./run_tests.sh) ;
//  PAS encore essayé sur la carte.
// =============================================================================
`timescale 1ns/1ps

// Cœur du CPU pris par défaut par im1r_core et im1r_top (Irchystem, rapport 03) : 0 = im1r_cpu, l'ancien.
// Avec « `define IM1R_CPU_RAPIDE » en tête du fichier (ou -DIM1R_CPU_RAPIDE pour Icarus) : 1 = im1r_cpu_rapide + cache
// d'instructions. Un paramètre CPU_RAPIDE donné à l'instance passe avant ce choix.
`ifdef IM1R_CPU_RAPIDE
 `define IM1R_RAPIDE_DEFAUT 1
`else
 `define IM1R_RAPIDE_DEFAUT 0
`endif


// =============================================================================
// 1. ALU 16 bits — identique au rapport 02 §4.1
// =============================================================================
//  fn : 0 ADD, 1 SUB, 2 AND, 3 OR, 4 XOR, 5 SLL, 6 SRL, 7 SRA
//  C = retenue (ADD) ou EMPRUNT (SUB, convention 8086) ; C = V = 0 sinon.
module im1r_alu (
    input  wire [15:0] a, b,
    input  wire [2:0]  fn,
    output reg  [15:0] y,
    output wire        z, n,
    output reg         c, v
);
    // Calcul sur 17 bits : le bit 16 donne la retenue (ADD) ou l'emprunt (SUB)
    wire [16:0] sum  = {1'b0, a} + {1'b0, b};
    wire [16:0] diff = {1'b0, a} - {1'b0, b};

    always @(*) begin
        c = 1'b0; v = 1'b0;                     // valeurs par défaut : pas de latch
        case (fn)
            3'd0: begin y = sum[15:0];  c = sum[16];
                        v = (a[15] == b[15]) && (y[15] != a[15]); end
            3'd1: begin y = diff[15:0]; c = diff[16];
                        v = (a[15] != b[15]) && (y[15] != a[15]); end
            3'd2: y = a & b;
            3'd3: y = a | b;
            3'd4: y = a ^ b;
            3'd5: y = a << b[3:0];
            3'd6: y = a >> b[3:0];
            default: y = $signed(a) >>> b[3:0];   // SRA : recopie du bit 15
        endcase
    end
    assign z = (y == 16'd0);
    assign n = y[15];
endmodule


// =============================================================================
// 2. CPU IM-1 — multicycle à contrôle câblé (rapport 02)
// =============================================================================
//  Interface à deux ports mémoire (rapport 02 §2) :
//    port A = instructions (lecture seule), port B = données.
//  Les deux ports ont une lecture SYNCHRONE : donnée disponible 1 cycle
//  après l'adresse (comportement des BSRAM).
//
//  Machine d'états :
//    FETCH  : l'adresse PC est présentée au port A
//    DECODE : IR ← instruction ; PC ← PC + 1
//    EXEC   : exécution (ALU, branchement, lancement LW/SW, HALT)
//    MEM    : (LW seulement) la mémoire lit d_addr
//    WB     : (LW seulement) rd ← d_rdata
//    DIV    : (DIVU/REMU/DIV/REM seulement, diviseur ≠ 0) 16 itérations + 1 cycle d'écriture
//    HALT   : arrêt jusqu'au reset
//  Durée : 3 cycles par instruction, 5 pour LW (si d_ready = 1 en permanence),
//  3 pour MUL*, 20 pour une division (3 si le diviseur est nul). La division
//  n'utilise PAS d_ready : elle a son propre état S_DIV.
//
//  Attente d'une mémoire lente : entrée d_ready (rapport 08 §3.2)
//    d_ready = 1 : la mémoire a terminé (ou n'est pas lente) ; le CPU avance.
//    d_ready = 0 : le CPU reste où il est, SANS rien changer (PC, IR, d_addr,
//                  d_wdata, registres). Il n'est consulté que dans deux états :
//      MEM   (après un LW) : on y reste tant que d_ready = 0 ; d_rdata doit être
//                            valide le cycle qui SUIT le dernier cycle à 0 (WB).
//      FETCH (après un SW) : on y reste tant que d_ready = 0, donc l'écriture
//                            est terminée avant l'instruction suivante.
//    Pendant le 1er cycle de MEM (LW) ou de FETCH (SW), d_re / d_we valent 1 :
//    la mémoire lente s'en sert comme DEMANDE, et doit baisser d_ready DANS CE
//    MÊME CYCLE (d_ready est donc une fonction combinatoire de d_re/d_we/d_addr).
//    d_addr et d_wdata restent stables jusqu'à la fin de l'attente.
//    Une mémoire rapide (BSRAM, VRAM, E/S) laisse d_ready = 1 : aucun cycle de plus.
module im1r_cpu (
    input  wire        clk,
    input  wire        rst_n,       // reset asynchrone actif bas
    output wire [15:0] i_addr,      // adresse instruction (= PC)
    input  wire [15:0] i_data,      // instruction lue (1 cycle après i_addr)
    output reg  [15:0] d_addr,      // adresse de donnée
    output reg  [15:0] d_wdata,     // donnée à écrire
    output reg         d_we,        // impulsion d'écriture (1 cycle)
    output reg         d_re,        // impulsion de lecture (1 cycle, pour les E/S « destructives »)
    input  wire [15:0] d_rdata,     // donnée lue (1 cycle après d_addr, ou après la fin de l'attente)
    input  wire        d_ready,     // 0 = mémoire lente occupée : le CPU attend (voir l'en-tête)
    output wire        halted       // 1 quand le CPU est en HALT
);
    localparam [2:0] S_FETCH = 3'd0, S_DECODE = 3'd1, S_EXEC = 3'd2,
                     S_MEM   = 3'd3, S_WB     = 3'd4, S_HALT = 3'd5,
                     S_DIV   = 3'd6;   // division en cours (ISA v1.1, rapport 08 §3.5)

    reg  [2:0]  state;
    reg  [15:0] pc;
    reg  [15:0] ir;
    reg         Z, N, C, V;          // drapeaux
    reg  [15:0] rf [1:7];            // R1..R7 ; R0 n'existe pas (lit 0)

    // ---- Découpage de l'instruction en champs (des fils, aucune logique) ----
    wire [3:0]  op    = ir[15:12];
    wire [2:0]  rd    = ir[11:9];    // destination, ou condition (format B)
    wire [2:0]  rs1   = ir[8:6];
    wire [2:0]  rs2   = ir[5:3];
    wire [2:0]  fn    = ir[2:0];
    wire [15:0] imm6  = {{10{ir[5]}}, ir[5:0]};    // extension de signe
    wire [15:0] imm9  = {{7{ir[8]}},  ir[8:0]};
    wire [15:0] imm12 = {{4{ir[11]}}, ir[11:0]};
    wire [7:0]  imm8  = ir[7:0];                   // (le bit 8 du format L est ignoré)

    // ---- Lecture des registres (asynchrone, 2 ports) ----
    // SW (0x3) et LUI (0x5) lisent leur 2e source dans le champ [11:9]
    wire [2:0]  ra = rs1;
    wire [2:0]  rb = (op == 4'h3 || op == 4'h5) ? rd : rs2;
    wire [15:0] A  = (ra == 3'd0) ? 16'd0 : rf[ra];
    wire [15:0] B  = (rb == 3'd0) ? 16'd0 : rf[rb];

    // ---- ALU partagée ----
    // opcode 0 : B registre, fonction = fn ; sinon : B = imm6, fonction = ADD
    // (ADDI, calcul d'adresse LW/SW, cible de JALR)
    wire [15:0] alu_b  = (op == 4'h0) ? B  : imm6;
    wire [2:0]  alu_fn = (op == 4'h0) ? fn : 3'd0;
    wire [15:0] alu_y;
    wire        az, an, ac, av;
    im1r_alu u_alu (.a(A), .b(alu_b), .fn(alu_fn), .y(alu_y),
                    .z(az), .n(an), .c(ac), .v(av));

    // ---- ISA v1.1 : multiplication et division (opcode 0xA, format R, rapport 08 §3.5) ----
    //   fn 000 MUL   : (rs1 × rs2)[15:0]               1 cycle (EXEC)
    //   fn 001 MULHU : (rs1 × rs2)[31:16], non signé    1 cycle
    //   fn 010 MULH  : (rs1 × rs2)[31:16], signé        1 cycle
    //   fn 011       : réservé → HALT
    //   fn 1xx       : division, voir plus bas           3 cycles si diviseur = 0, sinon 20
    // Un seul multiplieur 17×17 signé (= 1 bloc DSP 18×18) : on ajoute un 17e bit à chaque
    // opérande, égal au bit de signe pour MULH, à 0 sinon.
    wire               is_a    = (op == 4'hA);
    wire               is_mul  = is_a & ~fn[2] & ~(fn[1] & fn[0]);   // fn = 000, 001, 010
    wire               is_div  = is_a &  fn[2];
    wire signed [16:0] mul_a   = {fn[1] & A[15], A};
    wire signed [16:0] mul_b   = {fn[1] & B[15], B};
    wire signed [33:0] mul_p   = mul_a * mul_b;
    wire        [15:0] mul_y   = fn[1:0] == 2'b00 ? mul_p[15:0] : mul_p[31:16];

    // Division : diviseur « restoring » bit à bit, 1 bit de quotient par cycle.
    //   fn[1] = signé, fn[0] = on veut le reste (sinon le quotient).
    //   On divise les valeurs absolues, puis on remet le signe (quotient : signe a ^ signe b,
    //   reste : signe du dividende, comme en C). Diviseur nul → pas d'attente (voir EXEC).
    reg  [15:0] dq;          // dividende qui se vide / quotient qui se remplit (pris par le bas)
    reg  [15:0] dr;          // reste partiel
    reg  [15:0] dd;          // diviseur (valeur absolue)
    reg  [4:0]  dcnt;        // itérations restantes
    reg         d_rem, d_negq, d_negr;
    wire [16:0] dsh   = {dr, dq[15]};              // (reste, bit suivant du dividende) décalés
    wire        dge   = (dsh >= {1'b0, dd});       // le diviseur « rentre » : bit de quotient = 1
    wire [16:0] dsub  = dsh - {1'b0, dd};
    wire [15:0] q_fin = d_negq ? (16'd0 - dq) : dq;
    wire [15:0] r_fin = d_negr ? (16'd0 - dr) : dr;
    wire [15:0] abs_a = (fn[1] & A[15]) ? (16'd0 - A) : A;
    wire [15:0] abs_b = (fn[1] & B[15]) ? (16'd0 - B) : B;

    // ---- Condition de branchement (rapport 01 §5.2) ----
    reg take;
    always @(*) begin
        case (rd)
            3'd0: take = 1'b1;               // B
            3'd1: take = Z;                  // BEQ
            3'd2: take = ~Z;                 // BNE
            3'd3: take = N ^ V;              // BLT  (signé)
            3'd4: take = ~(N ^ V);           // BGE  (signé)
            3'd5: take = C;                  // BLTU (emprunt)
            3'd6: take = ~C;                 // BGEU
            default: take = ~Z & ~(N ^ V);   // BGT  (signé)
        endcase
    end

    assign i_addr = pc;
    assign halted = (state == S_HALT);

    // ---- Machine d'états ----
    integer k;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= S_FETCH; pc <= 16'd0; ir <= 16'd0;
            Z <= 1'b0; N <= 1'b0; C <= 1'b0; V <= 1'b0;
            d_addr <= 16'd0; d_wdata <= 16'd0; d_we <= 1'b0; d_re <= 1'b0;
            dq <= 16'd0; dr <= 16'd0; dd <= 16'd0; dcnt <= 5'd0;
            d_rem <= 1'b0; d_negq <= 1'b0; d_negr <= 1'b0;
            for (k = 1; k < 8; k = k + 1) rf[k] <= 16'd0;
        end else begin
            d_we <= 1'b0;                     // impulsions d'un seul cycle
            d_re <= 1'b0;
            case (state)
            S_FETCH:  if (d_ready) state <= S_DECODE;   // la mémoire capture i_addr = pc ; attend la fin d'un SW lent
            S_DECODE: begin
                ir    <= i_data;
                pc    <= pc + 16'd1;          // en EXEC, pc = adresse suivante
                state <= S_EXEC;
            end
            S_EXEC: begin
                state <= S_FETCH;             // par défaut : instruction suivante
                case (op)
                4'h0, 4'h1: begin             // ALU (R) et ADDI : écrit rd + flags
                    if (rd != 3'd0) rf[rd] <= alu_y;
                    Z <= az; N <= an; C <= ac; V <= av;
                end
                4'h2: begin                   // LW : lance la lecture
                    d_addr <= alu_y; d_re <= 1'b1; state <= S_MEM;
                end
                4'h3: begin                   // SW : lance l'écriture de B (= rd)
                    d_addr <= alu_y; d_wdata <= B; d_we <= 1'b1;
                end
                4'h4: if (rd != 3'd0) rf[rd] <= {8'h00, imm8};     // LLI
                4'h5: if (rd != 3'd0) rf[rd] <= {imm8, B[7:0]};    // LUI
                4'h6: if (take) pc <= pc + imm9;                   // Bcc
                4'h7: begin                                        // JAL
                    rf[7] <= pc;  pc <= pc + imm12;
                end
                4'h8: begin                                        // JALR
                    if (rd != 3'd0) rf[rd] <= pc;
                    pc <= alu_y;              // A (ancienne valeur) + imm6
                end
                4'hA: begin                                        // MUL / MULHU / MULH / DIV*
                    if (is_mul) begin
                        if (rd != 3'd0) rf[rd] <= mul_y;               // les drapeaux ne bougent pas (D5)
                    end else if (is_div) begin
                        if (B == 16'd0) begin                          // division par 0 : pas d'attente
                            if (rd != 3'd0) rf[rd] <= fn[0] ? A : 16'hFFFF;   // reste = dividende, quotient = FFFF
                        end else begin
                            dq <= abs_a; dr <= 16'd0; dd <= abs_b; dcnt <= 5'd16;
                            d_rem  <= fn[0];
                            d_negq <= fn[1] & (A[15] ^ B[15]);
                            d_negr <= fn[1] & A[15];
                            state  <= S_DIV;
                        end
                    end else state <= S_HALT;                          // fn = 011 : réservé
                end
                default: state <= S_HALT;     // 0x9 SYS (HALT et réservés) + 0xB..0xF
                endcase
            end
            S_DIV: begin                      // 16 itérations, puis 1 cycle pour écrire rd
                if (dcnt != 5'd0) begin
                    dq   <= {dq[14:0], dge};
                    dr   <= dge ? dsub[15:0] : dsh[15:0];
                    dcnt <= dcnt - 5'd1;
                end else begin
                    if (rd != 3'd0) rf[rd] <= d_rem ? r_fin : q_fin;
                    state <= S_FETCH;
                end
            end
            S_MEM: if (d_ready) state <= S_WB;  // la mémoire lit d_addr ; attend la fin d'un LW lent
            S_WB: begin
                if (rd != 3'd0) rf[rd] <= d_rdata;
                state <= S_FETCH;
            end
            default: state <= S_HALT;         // S_HALT : bloqué jusqu'au reset
            endcase
        end
    end
endmodule


// =============================================================================
// 2b. CPU IM-1 RAPIDE — une instruction par cycle (Irchystem, rapport 03 §2)
// =============================================================================
//  Mêmes instructions, mêmes résultats, mêmes drapeaux que im1r_cpu : seules les durées changent.
//  ISA v1.2 (rapport 03 §1 bis) en plus, ici seulement (im1r_cpu les prend pour des HALT) :
//    0xD fn 000 LWX rd, rs1, rs2 : rd ← mem[rs1 + rs2] (3 cycles)   0xD fn 001 SWX rd, rs1, rs2 : mem[rs1 + rs2] ← rd (1 cycle)
//    0xE [5:4] 00 SLLI, 01 SRLI, 10 SRAI rd, rs1, n ([3:0]) : drapeaux comme SLL (Z, N ; C = V = 0), 1 cycle
//    0xD fn 010–111 et 0xE [5:4] 11 : réservés, HALT.
//  Principe : pendant qu'une instruction s'exécute, la mémoire lit déjà la suivante. i_addr est calculé dans le
//  cycle d'exécution (PC + 1, ou la cible du saut) ; l'instruction sort au cycle suivant et s'exécute aussitôt.
//
//    cycle            t                    t+1                  t+2
//    i_addr           adresse de B         adresse de C
//    i_data           A                    B                    C
//    exécution        A                    B                    C
//
//  Durées, si i_ready = d_ready = 1 en permanence (rapport 03 §1) :
//    ALU, ADDI, SLLI/SRLI/SRAI, LLI, LUI, MUL*, Bcc, JAL, JALR (pris ou non), SW, SWX : 1 cycle
//    LW, LWX : 3 (EXEC : pose d_addr ; MEM : la mémoire lit ; RANGE : rd ← d_rdata)
//    division : 18 (1 + 16 itérations + 1 pour écrire rd) ; 1 si le diviseur est nul
//    mise en route : 1 cycle (DEPART : lecture de l'instruction 0) ; HALT : 1 cycle, halted = 1 au cycle suivant.
//    Du premier front après le reset à halted = 1 : 1 + somme des durées (HALT compte 1).
//    Dans im1r_core (correctifs 2 et 3, ECART_SW et ADR_AVANT) : un LW, LWX, SW ou SWX qui suit tout de suite un SW / SWX
//    écrit en BSRAM (0x0F00–0x8FFF : RAM, VRAM, attributs) attend 1 cycle (d_ready = 0) ; sauf s'il attendait déjà.
//
//  Côté données : même contrat que im1r_cpu (voir plus haut), avec deux différences pour les périphériques :
//    - deux SW de suite donnent d_we = 1 pendant DEUX cycles de suite (deux écritures) ;
//    - d_addr et d_wdata ne restent stables qu'UN cycle après d_we si d_ready = 1 (tant que d_ready = 0, ils ne bougent pas).
//  L'instruction qui suit un SW lent attend d_ready = 1 avant de s'exécuter : l'écriture est donc finie.
//
//  Côté instructions : au cycle qui suit i_addr, i_ready = 1 dit que i_data est l'instruction demandée. Tant que
//  i_ready = 0, le cœur ne fait rien et redemande la même adresse (i_addr = pc). Avec de la RAM seule : i_ready = 1.
//
//  Code qui se modifie : dans im1r_core (correctif 3, ADR_AVANT = 1), un SW exécuté au cycle t écrit la RAM à la fin de
//  t+2 ; l'instruction exécutée en t+4 a été lue à la fin de t+3 : c'est la 4e après le SW, la première qui voit la
//  nouvelle valeur à coup sûr (la 3e est lue au front même de l'écriture). Avant le correctif 3 (ADR_AVANT = 0) : écriture
//  à la fin de t+1, 3e instruction. Code en SDRAM (cache d'instructions de im1r_core) : la ligne est oubliée à la fin de
//  t+1, la 2e instruction après le SW est déjà sûre.
//
//  Le contexte d'un programme (PC, registres, drapeaux) est groupé : c'est ce qu'il faudrait doubler pour avoir deux
//  threads matériels (rapport 03 §5).
module im1r_cpu_rapide (
    input  wire        clk,
    input  wire        rst_n,       // reset asynchrone actif bas
    output wire [15:0] i_addr,      // adresse de l'instruction à lire à la fin de ce cycle (combinatoire)
    input  wire [15:0] i_data,      // instruction demandée au cycle précédent
    input  wire        i_ready,     // 1 = i_data est bien l'instruction demandée ; 0 = attendre (cache en remplissage)
    output reg  [15:0] d_addr,      // adresse de donnée
    output reg  [15:0] d_wdata,     // donnée à écrire
    output reg         d_we,        // impulsion d'écriture (1 cycle par SW)
    output reg         d_re,        // impulsion de lecture (1 cycle par LW)
    input  wire [15:0] d_rdata,     // donnée lue (1 cycle après d_addr, ou après la fin de l'attente)
    input  wire        d_ready,     // 0 = mémoire lente occupée : le CPU attend
    output wire        halted       // 1 quand le CPU est en HALT
);
    localparam [2:0] S_DEPART = 3'd0,  // 1er cycle après le reset : la mémoire lit l'instruction 0
                     S_EXEC   = 3'd1,  // i_data s'exécute (si i_ready et d_ready)
                     S_MEM    = 3'd2,  // LW : la mémoire lit d_addr
                     S_RANGE  = 3'd3,  // LW : rd ← d_rdata
                     S_DIV    = 3'd4,  // division en cours
                     S_HALT   = 3'd5;  // arrêt jusqu'au reset

    // ---- Contexte du programme ----
    reg  [15:0] pc;                  // adresse de l'instruction présente sur i_data (ou attendue)
    reg  [15:0] rf [1:7];            // R1..R7 ; R0 n'existe pas (lit 0)
    reg         Z, N, C, V;          // drapeaux

    // ---- État du cœur ----
    reg  [2:0]  state;
    reg  [2:0]  rd_q;                // destination d'un LW ou d'une division (i_data a déjà changé quand on écrit)
    wire        exe = (state == S_EXEC) & i_ready & d_ready;    // une instruction s'exécute dans ce cycle

    // ---- Découpage de l'instruction en champs ----
    wire [3:0]  op    = i_data[15:12];
    wire [2:0]  rd    = i_data[11:9];    // destination, ou condition (format B)
    wire [2:0]  rs1   = i_data[8:6];
    wire [2:0]  rs2   = i_data[5:3];
    wire [2:0]  fn    = i_data[2:0];
    wire [15:0] imm6  = {{10{i_data[5]}}, i_data[5:0]};
    wire [15:0] imm9  = {{7{i_data[8]}},  i_data[8:0]};
    wire [15:0] imm12 = {{4{i_data[11]}}, i_data[11:0]};
    wire [7:0]  imm8  = i_data[7:0];

    wire is_x    = (op == 4'hD);                         // LWX / SWX : adresse rs1 + rs2
    wire is_shi  = (op == 4'hE) & ~(i_data[5] & i_data[4]);   // SLLI, SRLI, SRAI
    wire is_alu  = (op == 4'h0) | (op == 4'h1) | is_shi; // ALU (R), ADDI et décalages immédiats : seuls à écrire les drapeaux
    wire is_lw   = (op == 4'h2) | (is_x & (fn == 3'b000));
    wire is_sw   = (op == 4'h3) | (is_x & (fn == 3'b001));
    wire is_bcc  = (op == 4'h6);
    wire is_jal  = (op == 4'h7);
    wire is_jalr = (op == 4'h8);
    wire is_a    = (op == 4'hA);
    wire is_mul  = is_a & ~fn[2] & ~(fn[1] & fn[0]);     // fn = 000 MUL, 001 MULHU, 010 MULH
    wire is_div  = is_a &  fn[2];                        // fn = 1xx : fn[1] signé, fn[0] reste
    wire is_halt = (op == 4'h9) | (op == 4'hB) | (op == 4'hC) | (op == 4'hF) | (is_a & (fn == 3'b011))   // 9, B, C, F, A/011
                 | (is_x & (fn[2] | fn[1])) | ((op == 4'hE) & i_data[5] & i_data[4]);                        // D/010–111, E/11

    // ---- Lecture des registres (asynchrone, 3 ports : rs1, rs2, et rd pour la donnée de SW / SWX et pour LUI) ----
    wire [15:0] A  = (rs1 == 3'd0) ? 16'd0 : rf[rs1];
    wire [15:0] B  = (rs2 == 3'd0) ? 16'd0 : rf[rs2];
    wire [15:0] Cr = (rd  == 3'd0) ? 16'd0 : rf[rd];

    // ---- ALU (opcode 0 : B registre et fonction fn ; ADDI : B = imm6, addition ; 0xE : B = n, SLL / SRL / SRA) ----
    wire [15:0] alu_b  = (op == 4'h0) ? B  : (op == 4'hE) ? {12'd0, i_data[3:0]} : imm6;
    wire [2:0]  alu_fn = (op == 4'h0) ? fn : (op == 4'hE) ? {1'b1, i_data[5] | i_data[4], ~i_data[4]} : 3'd0;   // 00→5, 01→6, 10→7
    wire [15:0] alu_y;
    wire        az, an, ac, av;
    im1r_alu u_alu (.a(A), .b(alu_b), .fn(alu_fn), .y(alu_y), .z(az), .n(an), .c(ac), .v(av));

    // ---- Adresse d'un LW, SW, LWX, SWX ou JALR : additionneur à part, plus court que le chemin par l'ALU ----
    wire [15:0] ea = A + (is_x ? B : imm6);

    // ---- Multiplication : un multiplieur 17 × 17 signé, comme im1r_cpu ----
    wire signed [16:0] mul_a = {fn[1] & A[15], A};
    wire signed [16:0] mul_b = {fn[1] & B[15], B};
    wire signed [33:0] mul_p = mul_a * mul_b;
    wire        [15:0] mul_y = fn[1:0] == 2'b00 ? mul_p[15:0] : mul_p[31:16];

    // ---- Division : 1 bit de quotient par cycle, comme im1r_cpu ----
    reg  [15:0] dq;          // dividende qui se vide / quotient qui se remplit
    reg  [15:0] dr;          // reste partiel
    reg  [15:0] dd;          // diviseur (valeur absolue)
    reg  [4:0]  dcnt;        // itérations restantes
    reg         d_rem, d_negq, d_negr;
    wire [16:0] dsh   = {dr, dq[15]};
    wire        dge   = (dsh >= {1'b0, dd});
    wire [16:0] dsub  = dsh - {1'b0, dd};
    wire [15:0] q_fin = d_negq ? (16'd0 - dq) : dq;
    wire [15:0] r_fin = d_negr ? (16'd0 - dr) : dr;
    wire [15:0] abs_a = (fn[1] & A[15]) ? (16'd0 - A) : A;
    wire [15:0] abs_b = (fn[1] & B[15]) ? (16'd0 - B) : B;
    wire        b_nul = (B == 16'd0);
    wire        div_fin = (state == S_DIV) & (dcnt == 5'd0);

    // ---- Condition de branchement (rapport 01 §5.2) ----
    reg take;
    always @(*) begin
        case (rd)
            3'd0: take = 1'b1;               // B
            3'd1: take = Z;                  // BEQ
            3'd2: take = ~Z;                 // BNE
            3'd3: take = N ^ V;              // BLT  (signé)
            3'd4: take = ~(N ^ V);           // BGE  (signé)
            3'd5: take = C;                  // BLTU (emprunt)
            3'd6: take = ~C;                 // BGEU
            default: take = ~Z & ~(N ^ V);   // BGT  (signé)
        endcase
    end

    // ---- Adresse de l'instruction suivante ----
    wire [15:0] pc1 = pc + 16'd1;
    // cible de Bcc et JAL = PC + 1 + imm : un seul additionneur (le bit de droite sert de retenue d'entrée)
    wire [16:0] cib = {pc, 1'b1} + {(is_jal ? imm12 : imm9), 1'b1};
    wire        sr  = is_jal | (is_bcc & take);                          // saut relatif pris
    wire [15:0] suiv = is_jalr ? ea : sr ? cib[16:1] : pc1;
    assign i_addr = exe ? suiv : pc;                                     // sans exécution : on redemande la même
    assign halted = (state == S_HALT);

    // ---- Résultat de l'instruction, et port d'écriture unique des registres ----
    reg  [15:0] res;
    always @(*) begin
        case (op)
            4'h4:       res = {8'h00, imm8};                              // LLI
            4'h5:       res = {imm8, Cr[7:0]};                            // LUI
            4'h7, 4'h8: res = pc1;                                        // JAL, JALR : adresse de retour
            4'hA:       res = fn[2] ? (fn[0] ? A : 16'hFFFF) : mul_y;     // MUL* ; division par 0 : reste = dividende, quotient = FFFF
            default:    res = alu_y;                                      // ALU, ADDI
        endcase
    end
    wire        x_ecr = is_alu | (op == 4'h4) | (op == 4'h5) | is_jal | is_jalr | is_mul | (is_div & b_nul);
    wire        r_we  = (exe & x_ecr) | (state == S_RANGE) | div_fin;
    wire [2:0]  r_n   = (state == S_EXEC) ? (is_jal ? 3'd7 : rd) : rd_q;
    wire [15:0] r_v   = (state == S_EXEC)  ? res :
                        (state == S_RANGE) ? d_rdata : (d_rem ? r_fin : q_fin);

    integer k;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (k = 1; k < 8; k = k + 1) rf[k] <= 16'd0;
        end else if (r_we && r_n != 3'd0) rf[r_n] <= r_v;
    end

    // ---- Machine d'états ----
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= S_DEPART; pc <= 16'd0; rd_q <= 3'd0;
            Z <= 1'b0; N <= 1'b0; C <= 1'b0; V <= 1'b0;
            d_addr <= 16'd0; d_wdata <= 16'd0; d_we <= 1'b0; d_re <= 1'b0;
            dq <= 16'd0; dr <= 16'd0; dd <= 16'd0; dcnt <= 5'd0;
            d_rem <= 1'b0; d_negq <= 1'b0; d_negr <= 1'b0;
        end else begin
            pc   <= i_addr;
            d_we <= exe & is_sw;                  // impulsions d'un cycle par accès
            d_re <= exe & is_lw;
            case (state)
            S_DEPART: state <= S_EXEC;
            S_EXEC: if (exe) begin
                rd_q <= rd;
                if (is_alu) begin Z <= az; N <= an; C <= ac; V <= av; end
                if (is_lw | is_sw) d_addr <= ea;
                if (is_sw) d_wdata <= Cr;
                if (is_lw) state <= S_MEM;
                if (is_div & ~b_nul) begin
                    dq <= abs_a; dr <= 16'd0; dd <= abs_b; dcnt <= 5'd16;
                    d_rem  <= fn[0];
                    d_negq <= fn[1] & (A[15] ^ B[15]);
                    d_negr <= fn[1] & A[15];
                    state  <= S_DIV;
                end
                if (is_halt) state <= S_HALT;
            end
            S_MEM:   if (d_ready) state <= S_RANGE;    // d_rdata est valide au cycle qui suit le dernier cycle à 0
            S_RANGE: state <= S_EXEC;                  // (rd est écrit par le port unique, plus haut)
            S_DIV: begin
                if (dcnt != 5'd0) begin
                    dq   <= {dq[14:0], dge};
                    dr   <= dge ? dsub[15:0] : dsh[15:0];
                    dcnt <= dcnt - 5'd1;
                end else state <= S_EXEC;
            end
            default: state <= S_HALT;
            endcase
        end
    end
endmodule


// =============================================================================
// 3. RAM principale : 32 K mots × 16 bits, double port (rapport 03 §2)
// =============================================================================
//  Port A : lecture seule (instructions). Port B : lecture/écriture (données).
//  Contenu initial = moniteur (fichier hex lu par $readmemh).
module im1r_ram #(
    parameter AW   = 15,
    parameter INIT = "monitor_ref.hex"
) (
    input  wire          clk,
    input  wire [AW-1:0] a_addr,
    output reg  [15:0]   a_q,
    input  wire [AW-1:0] b_addr,
    input  wire [15:0]   b_wdata,
    input  wire          b_we,
    output reg  [15:0]   b_q
);
    reg [15:0] mem [0:(1<<AW)-1];
`ifdef IM1_SIM
    integer i;
`endif
    initial begin
`ifdef IM1_SIM
        for (i = 0; i < (1<<AW); i = i + 1) mem[i] = 16'h0000;   // simulation : 0 au lieu de X
`endif
        $readmemh(INIT, mem);                                    // puis le moniteur par-dessus
    end

    always @(posedge clk) a_q <= mem[a_addr];          // lecture synchrone
    // Port B en mode « normal » (WRITE_MODE = 00) : pendant une écriture, la
    // sortie b_q garde sa valeur. Le mode « lecture avant écriture » (10), qu'on
    // obtient en lisant ET en écrivant dans le même cycle, n'est PAS accepté par
    // les blocs DPB du GW2AR (erreur PA2122). Le CPU ne lit jamais pendant un SW.
    always @(posedge clk) begin
        if (b_we) mem[b_addr] <= b_wdata;
        else      b_q <= mem[b_addr];
    end
endmodule

// =============================================================================
// 3 bis. ROM d'extension du moniteur : 4 K mots × 16 bits en 0x9000–0x9FFF (rapport 08, phase M6)
// =============================================================================
//  Deux ports de LECTURE, aucun port d'écriture : le contenu (monitor_ext.hex, 4096 mots bruts, sans « @ »)
//  vient du fichier hex et ne peut pas être modifié par le programme (protection en écriture « de fait »).
//  Port A : instructions (le CPU peut EXÉCUTER 0x9000–0x9FFF). Port B : données (LW dans cette zone).
//  Lecture synchrone : la donnée arrive 1 cycle après l'adresse, comme la RAM. 4 blocs BSRAM.
module im1r_extrom #(
    parameter INIT = "monitor_ext.hex"
) (
    input  wire        clk,
    input  wire [11:0] a_addr,
    output reg  [15:0] a_q,
    input  wire [11:0] b_addr,
    output reg  [15:0] b_q
);
    reg [15:0] mem [0:4095];
`ifdef IM1_SIM
    integer i;
`endif
    initial begin
`ifdef IM1_SIM
        for (i = 0; i < 4096; i = i + 1) mem[i] = 16'h0000;   // simulation : 0 au lieu de X
`endif
        $readmemh(INIT, mem);
    end
    always @(posedge clk) a_q <= mem[a_addr];
    always @(posedge clk) b_q <= mem[b_addr];
endmodule


// =============================================================================
// 4. VRAM : 3 072 mots (3 blocs BSRAM) dont 2 400 utilisés (80 × 30)
// =============================================================================
//  Port A : CPU (lecture/écriture). Port B : contrôleur vidéo (lecture).
//  Une case = {fond[15:12], texte[11:8], code caractère[7:0]}.
module im1r_vram (
    input  wire        clk,
    input  wire [11:0] a_addr,
    input  wire [15:0] a_wdata,
    input  wire        a_we,
    output reg  [15:0] a_q,
    input  wire [11:0] b_addr,
    output reg  [15:0] b_q
);
    reg [15:0] mem [0:3071];
`ifdef IM1_SIM
    integer i;
    initial for (i = 0; i < 3072; i = i + 1) mem[i] = 16'h0000;
`endif
    // Adresses 3072..4095 (0x8C00..0x8FFF) : n'existent pas → repliées sur 0, écriture bloquée
    wire        a_ok = (a_addr < 12'd3072);
    wire [11:0] a_ix = a_ok ? a_addr : 12'd0;
    wire [11:0] b_ix = (b_addr < 12'd3072) ? b_addr : 12'd0;

    always @(posedge clk) begin                       // mode « normal », comme la RAM
        if (a_we && a_ok) mem[a_ix] <= a_wdata;
        else              a_q <= mem[a_ix];
    end
    always @(posedge clk) b_q <= mem[b_ix];
endmodule


// =============================================================================
// 4bis. Mémoire d'ATTRIBUTS : couleur par case de 8 × 8 pixels (rapport 11)
// =============================================================================
//  Image 256 × 192 = 32 × 24 cases de 8 × 8 pixels. Une case a UN octet {fond[7:4], encre[3:0]}
//  (le même format que l'attribut du mode texte). Deux cases par mot de 16 bits :
//    octet HAUT = case de GAUCHE (colonne paire), octet BAS = case de DROITE (colonne impaire).
//  Mot k = ligne de cases k/16, colonne de cases (k mod 16) × 2 et × 2 + 1  →  384 mots = 1 bloc BSRAM.
//  Port A : CPU. Port B : contrôleur vidéo (lecture).
module im1r_attr #(
    parameter CPU_VIDEO = 1             // 0 (étape 11) : pas de mémoire, la carte graphique garde les attributs ; les lectures rendent 0
) (
    input  wire        clk,
    input  wire [8:0]  a_addr,
    input  wire [15:0] a_wdata,
    input  wire        a_we,
    output reg  [15:0] a_q,
    input  wire [8:0]  b_addr,
    output reg  [15:0] b_q
);
    generate if (CPU_VIDEO != 0) begin : g_mem
        reg [15:0] mem [0:383];
`ifdef IM1_SIM
        integer i;
        initial for (i = 0; i < 384; i = i + 1) mem[i] = 16'h0000;
`endif
        // Adresses 384..511 : n'existent pas (le décodeur ne les envoie pas au port A ; port B replié sur 0)
        wire [8:0] b_ix = (b_addr < 9'd384) ? b_addr : 9'd0;
        always @(posedge clk) begin
            if (a_we) mem[a_addr] <= a_wdata;
            else      a_q <= mem[a_addr];
        end
        always @(posedge clk) b_q <= mem[b_ix];
    end else begin : g_off
        always @(posedge clk) begin a_q <= 16'h0000; b_q <= 16'h0000; end
    end endgenerate
endmodule


// =============================================================================
// 4ter. Image 4 bits par pixel en SDRAM : récupérateur de lignes (rapport 12, option C)
// =============================================================================
//  Image 256 × 144, 4 bits par pixel (4 pixels par mot, pixel de gauche = bits 15:12) = 64 mots par ligne,
//  9 216 mots, rangée EN SDRAM à l'adresse {banque, 13'b0} où banque = FB_BANK0 (image 0) ou FB_BANK0 + 2 (image 1).
//  Le CPU l'écrit par les fenêtres 0xA000 / 0xC000 (BANKn = FB_BANK0 + 0 ou 1 pour l'image 0, + 2 ou 3 pour l'image 1).
//
//  Chaque ligne de l'image est affichée sur DEUX lignes d'écran. Pendant les deux lignes qui PRÉCÈDENT
//  son affichage, ce module lit ses 64 mots dans la SDRAM (une requête de 16 bits à la fois, comme le CPU) et
//  les range dans un tampon de 2 × 64 mots (un demi-tampon est affiché pendant que l'autre se remplit).
//  Double image : FB_SHOW (0xF015) choisit l'image affichée ; le choix est pris en compte au DÉBUT de l'image
//  (ligne 0 de l'image 4 bits) : toute une image d'écran vient d'une seule image mémoire, sans déchirure.
//
//  Arbitrage (fait par im1r_core) : le CPU et ce module partagent le contrôleur de la SDRAM ; le CPU n'est jamais
//  perdu (sa demande est mémorisée), il attend au plus la fin de l'accès en cours (une dizaine de cycles).
module im1r_vfetch #(
    parameter [8:0] FB_BANK0 = 9'd504,
    parameter       CPU_VIDEO = 1     // 0 (étape 11) : ni tampon de ligne ni lecture de la SDRAM ; seul show_l est tenu (voir g_lite)
) (
    input  wire        clk,
    input  wire        rst_n,
    // ---- déclenchement par la vidéo ----
    input  wire        go,              // impulsion : récupérer la ligne `line` (0 … 143)
    input  wire [7:0]  line,
    input  wire        fb_show,         // registre FB_SHOW : image demandée
    output reg         show_l,          // image affichée (prise en compte au début de l'image)
    // ---- côté contrôleur SDRAM (via l'arbitre) ----
    input  wire        grant_ok,        // 1 = le contrôleur est libre et personne d'autre ne demande
    output wire        v_req,           // impulsion d'un cycle : demande de lecture
    output wire [21:0] v_addr,
    input  wire        busy,
    input  wire [15:0] rdata,
    // ---- tampon de ligne, port de lecture (vidéo) : adresse {demi-tampon, mot} ; sortie 1 cycle plus tard ----
    input  wire [6:0]  rd_addr,
    output reg  [15:0] rd_q
);
    generate if (CPU_VIDEO != 0) begin : g_full
        reg        act, inflight, has_go;
        reg [5:0]  idx;                     // mot en cours (0 … 63)
        reg [7:0]  cur_line, nl;
        reg [8:0]  bank;
        reg [15:0] lb [0:127];
    `ifdef IM1_SIM
        integer li;
        initial for (li = 0; li < 128; li = li + 1) lb[li] = 16'h0000;
    `endif
        assign v_req  = act & ~inflight & ~(go | has_go) & grant_ok;
        assign v_addr = {bank, 13'd0} | {8'd0, cur_line, idx};          // FB_BANK0 est pair : les 14 bits bas de la base sont nuls
        wire   start  = ~inflight & (go | has_go);
        wire   [7:0] sl = go ? line : nl;                               // ligne à démarrer
        wire   s_eff  = (sl == 8'd0) ? fb_show : show_l;                // l'image ne change qu'au début de l'image
        wire   done   = inflight & ~busy;                               // la lecture est finie : rdata est valide
        wire   drop   = go | has_go;                                    // une nouvelle ligne arrive : on jette la lecture en cours
        wire   wr     = done & ~drop;
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                act <= 1'b0; inflight <= 1'b0; has_go <= 1'b0; idx <= 6'd0; cur_line <= 8'd0; nl <= 8'd0;
                bank <= FB_BANK0; show_l <= 1'b0;
            end else begin
                if (go) begin nl <= line; has_go <= 1'b1; end
                if (start) begin
                    act <= 1'b1; idx <= 6'd0; cur_line <= sl; has_go <= 1'b0;
                    show_l <= s_eff; bank <= FB_BANK0 + {7'd0, s_eff, 1'b0};
                end else if (done) begin
                    inflight <= 1'b0;
                    if (!drop) begin
                        idx <= idx + 6'd1;
                        if (idx == 6'd63) act <= 1'b0;
                    end
                end else if (v_req) inflight <= 1'b1;
            end
        end
        always @(posedge clk) begin
            if (wr) lb[{cur_line[0], idx}] <= rdata;
            rd_q <= lb[rd_addr];
        end
    end else begin : g_lite
        // Pas de tampon : rien ne vient de la SDRAM, la vidéo n'a rien à récupérer. show_l (image affichée) prend FB_SHOW au début
        // de l'image 4 bits (go de la ligne 0), comme ci-dessus au cycle du go, sauf qu'ici aucune lecture de la SDRAM ne peut le retarder.
        assign v_req  = 1'b0;
        assign v_addr = 22'd0;
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) show_l <= 1'b0;
            else if (go && line == 8'd0) show_l <= fb_show;
        end
        always @(posedge clk) rd_q <= 16'h0000;
    end endgenerate
endmodule


// =============================================================================
// 5. UART 8N1 (débogage, phase P5)
// =============================================================================
//  CLKS_PER_BIT = f_clk / débit. À 25,2 MHz et 115 200 bauds : 218,75 → 219
//  (erreur 0,1 %, largement tolérée).
//  Réception : tampon d'UN octet (rx_valid), écrasé si un nouvel octet arrive
//  avant la lecture.
module im1r_uart #(
    parameter CLKS_PER_BIT = 219
) (
    input  wire       clk,
    input  wire       rst_n,
    // émission
    input  wire [7:0] tx_data,
    input  wire       tx_start,     // impulsion : envoyer tx_data (ignoré si occupé)
    output wire       tx_ready,     // 1 = émetteur libre
    output reg        tx,
    // réception
    input  wire       rx,
    output wire [7:0] rx_data,      // octet en tête de la FIFO de réception
    output wire       rx_valid,     // 1 = la FIFO contient au moins un octet
    input  wire       rx_clear      // impulsion : octet lu par le CPU (le retire de la FIFO)
);
    // ---------------- Émetteur ----------------
    reg [9:0]  tx_sh;                 // {stop, data[7:0], start}
    reg [3:0]  tx_bits;               // bits restant à envoyer
    reg [15:0] tx_cnt;
    assign tx_ready = (tx_bits == 4'd0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx <= 1'b1; tx_sh <= 10'h3FF; tx_bits <= 4'd0; tx_cnt <= 16'd0;
        end else if (tx_bits == 4'd0) begin
            tx <= 1'b1;
            if (tx_start) begin
                tx_sh   <= {1'b1, tx_data, 1'b0};
                tx_bits <= 4'd10;
                tx_cnt  <= 16'd0;
            end
        end else begin
            tx <= tx_sh[0];
            if (tx_cnt == CLKS_PER_BIT - 1) begin
                tx_cnt  <= 16'd0;
                tx_sh   <= {1'b1, tx_sh[9:1]};
                tx_bits <= tx_bits - 4'd1;
            end else
                tx_cnt <= tx_cnt + 16'd1;
        end
    end

    // ---------------- Récepteur ----------------
    reg [1:0]  rx_s;                  // synchroniseur 2 bascules (entrée externe)
    reg [1:0]  rx_st;                 // 0 attente, 1 bit de start, 2 données, 3 stop
    reg [15:0] rx_cnt;
    reg [2:0]  rx_bit;
    reg [7:0]  rx_sh;
    localparam R_IDLE = 2'd0, R_START = 2'd1, R_DATA = 2'd2, R_STOP = 2'd3;
    // FIFO de réception de 16 octets : un terminal qui COLLE du texte envoie les octets
    // à cadence maximale, plus vite que le moniteur ne les traite (écho écran + UART).
    reg [7:0]  rf [0:15];
    reg [3:0]  rf_wr, rf_rd;
    reg [4:0]  rf_n;
    assign rx_valid = (rf_n != 5'd0);
    assign rx_data  = rf[rf_rd];
    wire       rf_push = (rx_st == R_STOP) && (rx_cnt == CLKS_PER_BIT - 1) && rx_s[1] && (rf_n != 5'd16);
    wire       rf_pop  = rx_clear && (rf_n != 5'd0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_s <= 2'b11; rx_st <= R_IDLE; rx_cnt <= 16'd0; rx_bit <= 3'd0;
            rx_sh <= 8'd0; rf_wr <= 4'd0; rf_rd <= 4'd0; rf_n <= 5'd0;
        end else begin
            rx_s <= {rx_s[0], rx};
            if (rf_push) begin rf[rf_wr] <= rx_sh; rf_wr <= rf_wr + 4'd1; end
            if (rf_pop)  rf_rd <= rf_rd + 4'd1;
            case ({rf_push, rf_pop})
                2'b10:   rf_n <= rf_n + 5'd1;
                2'b01:   rf_n <= rf_n - 5'd1;
                default: ;
            endcase
            case (rx_st)
            R_IDLE: if (!rx_s[1]) begin rx_st <= R_START; rx_cnt <= 16'd0; end
            R_START:                          // vérifie le start au milieu du bit
                if (rx_cnt == (CLKS_PER_BIT/2) - 1) begin
                    rx_cnt <= 16'd0;
                    if (!rx_s[1]) begin rx_st <= R_DATA; rx_bit <= 3'd0; end
                    else rx_st <= R_IDLE;     // parasite
                end else rx_cnt <= rx_cnt + 16'd1;
            R_DATA:
                if (rx_cnt == CLKS_PER_BIT - 1) begin
                    rx_cnt <= 16'd0;
                    rx_sh  <= {rx_s[1], rx_sh[7:1]};     // LSB en premier
                    if (rx_bit == 3'd7) rx_st <= R_STOP;
                    rx_bit <= rx_bit + 3'd1;
                end else rx_cnt <= rx_cnt + 16'd1;
            default:                          // R_STOP
                if (rx_cnt == CLKS_PER_BIT - 1) begin
                    rx_st <= R_IDLE;
                end else rx_cnt <= rx_cnt + 16'd1;
            endcase
        end
    end
endmodule

// =============================================================================
// 5b. Maître SPI pour la carte microSD (mode 0, octet par octet)
// =============================================================================
//  Écrire un octet dans SD_DATA lance un échange de 8 bits : on envoie tx, on reçoit rx.
//  Pendant ce temps busy = 1. Deux vitesses :
//    fast = 0 : SCK = clk / 64  (≈ 394 kHz à 25,2 MHz) → obligatoire pendant l'initialisation
//    fast = 1 : SCK = clk / 4   (≈ 6,3 MHz)            → lecture / écriture des secteurs
//  SPI mode 0 : SCK repos bas, la carte change MISO après le front descendant, on lit MISO
//  juste avant le front descendant (fin de la phase haute) : c'est le moment le plus sûr.
module im1r_sdspi (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       start,        // impulsion : lancer l'échange de tx (ignorée si busy)
    input  wire [7:0] tx,
    input  wire       fast,
    output reg        busy,
    output reg  [7:0] rx,
    output reg        sck,
    output reg        mosi,
    input  wire       miso
);
    reg [5:0] cnt;                  // compte les cycles d'une demi-période
    reg [3:0] nbit;                 // fronts descendants restants
    reg [7:0] sh;                   // registre à décalage (émission)
    reg       miso_q;
    wire [5:0] half = fast ? 6'd2 : 6'd32;
    always @(posedge clk) miso_q <= miso;   // 1 bascule : évite un signal asynchrone dans la logique

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy <= 1'b0; rx <= 8'hFF; sck <= 1'b0; mosi <= 1'b1;
            cnt <= 6'd0; nbit <= 4'd0; sh <= 8'hFF;
        end else if (!busy) begin
            sck <= 1'b0;
            if (start) begin
                busy <= 1'b1; sh <= tx; mosi <= tx[7]; nbit <= 4'd8; cnt <= half - 6'd1;
            end
        end else begin
            if (cnt != 6'd0) cnt <= cnt - 6'd1;
            else begin
                cnt <= half - 6'd1;
                if (!sck) sck <= 1'b1;                      // front montant : la carte lit MOSI
                else begin                                  // front descendant
                    sck  <= 1'b0;
                    rx   <= {rx[6:0], miso_q};              // on lit MISO (fin de phase haute)
                    sh   <= {sh[6:0], 1'b1};
                    mosi <= sh[6];                          // bit suivant (sh[7] vient de partir)
                    nbit <= nbit - 4'd1;
                    if (nbit == 4'd1) begin busy <= 1'b0; mosi <= 1'b1; end
                end
            end
        end
    end
endmodule


// =============================================================================
// 6. Encodeur TMDS — identique au rapport 04 §3 (vérifié contre la norme DVI)
// =============================================================================
module im1r_tmds_encoder (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] d,          // composante couleur
    input  wire [1:0] c,          // {C1, C0} : {vsync, hsync} sur le canal bleu
    input  wire       de,         // 1 = pixel visible
    output reg  [9:0] q           // symbole de 10 bits
);
    // Étape 1 : minimisation des transitions (8 → 9 bits)
    wire [3:0] n1_d = d[0]+d[1]+d[2]+d[3]+d[4]+d[5]+d[6]+d[7];
    wire use_xnor = (n1_d > 4'd4) || (n1_d == 4'd4 && d[0] == 1'b0);
    wire [8:0] qm;
    assign qm[0] = d[0];
    genvar i;
    generate for (i = 1; i < 8; i = i + 1) begin : g_qm
        assign qm[i] = use_xnor ? ~(qm[i-1] ^ d[i]) : (qm[i-1] ^ d[i]);
    end endgenerate
    assign qm[8] = ~use_xnor;

    // Étape 2 : équilibrage DC (9 → 10 bits)
    wire [3:0] n1_qm = qm[0]+qm[1]+qm[2]+qm[3]+qm[4]+qm[5]+qm[6]+qm[7];
    wire signed [4:0] n1s  = {1'b0, n1_qm};
    wire signed [4:0] diff = n1s + n1s - 5'sd8;      // N1 - N0
    reg  signed [4:0] cnt;                           // disparité accumulée

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt <= 5'sd0; q <= 10'd0;
        end else if (!de) begin
            cnt <= 5'sd0;
            case (c)
                2'b00:   q <= 10'b1101010100;
                2'b01:   q <= 10'b0010101011;
                2'b10:   q <= 10'b0101010100;
                default: q <= 10'b1010101011;
            endcase
        end else if (cnt == 0 || diff == 0) begin
            q   <= {~qm[8], qm[8], qm[8] ? qm[7:0] : ~qm[7:0]};
            cnt <= qm[8] ? cnt + diff : cnt - diff;
        end else if ((cnt > 0 && diff > 0) || (cnt < 0 && diff < 0)) begin
            q   <= {1'b1, qm[8], ~qm[7:0]};
            cnt <= cnt + (qm[8] ? 5'sd2 : 5'sd0) - diff;
        end else begin
            q   <= {1'b0, qm[8], qm[7:0]};
            cnt <= cnt - (qm[8] ? 5'sd0 : 5'sd2) + diff;
        end
    end
endmodule


// =============================================================================
// 7. Contrôleur vidéo : 640×480 @ 60 Hz, mode texte 80 × 30, 16 couleurs
//    + mode graphique 256 × 192, 1 bit par pixel (rapport 09)
// =============================================================================
//  Mode graphique (gfx_mode = 1) : la MÊME VRAM (3 072 mots) devient une image de
//  256 × 192 pixels = 3 072 mots de 16 bits. Ligne y = 16 mots (adresses 16y … 16y+15),
//  bit 15 d'un mot = pixel de GAUCHE. Bit à 1 = couleur gfx_colors[3:0] (encre),
//  bit à 0 = couleur gfx_colors[7:4] (fond, aussi utilisée pour la bordure).
//  Chaque pixel est doublé (2 × 2 pixels d'écran) : l'image occupe x = 64…575,
//  y = 48…431, centrée dans 640 × 480. Le curseur texte est masqué.
//  Couleur par case (gfx_attr = 1, rapport 11) : chaque case de 8 × 8 pixels de l'image a son propre
//  octet {fond, encre} dans la mémoire d'attributs (im1r_attr) ; gfx_colors ne sert plus que pour
//  la bordure (fond). Avec gfx_attr = 0 le comportement est exactement celui d'avant.
//  Timing VGA 640×480 (horloge pixel 25,2 MHz) :
//    horizontal : 640 visibles + 16 (front porch) + 96 (synchro) + 48 (back porch) = 800
//    vertical   : 480 visibles + 10 + 2 (synchro) + 33 = 525
//    synchros actives à l'état BAS.
//
//  Pipeline (rapport 04 §6) :
//    t   : x, y → index de case → adresse VRAM (port B)
//    t+1 : VRAM rend {attr, car} → adresse police = {car, ligne}
//    t+2 : police rend 8 bits → pixel → couleur → palette → entrée des encodeurs
//    t+3 : symboles TMDS en sortie (registre de l'encodeur)
//  hsync, vsync, de, px, ligne, attr, curseur sont retardés pour rester alignés.
module im1r_video #(
    parameter FONT_HEX  = "font_ref.hex",
    parameter CPU_VIDEO = 1             // 1 = vidéo complète ; 0 = balayage allégé (étape 11, rapport 16 §16) : voir plus bas
) (
    input  wire        clk,             // 25,2 MHz
    input  wire        rst_n,
    output wire [11:0] vram_addr,       // vers le port B de la VRAM
    input  wire [15:0] vram_q,
    input  wire [11:0] cursor_pos,      // registre CURSOR_POS (0..2399)
    input  wire [1:0]  cursor_ctrl,     // [0] visible, [1] clignotant
    input  wire        gfx_mode,        // 0 = texte 80 × 30, 1 = graphique 256 × 192
    input  wire [7:0]  gfx_colors,      // mode graphique : {fond[7:4], encre[3:0]}
    input  wire        gfx_attr,        // mode graphique : 1 = couleur par case de 8 × 8 (mémoire d'attributs)
    input  wire        gfx_fb4,         // mode graphique : 1 = image 256 × 144, 4 bits par pixel, lue en SDRAM (rapport 12)
    output wire [6:0]  ext_addr,        // vers le tampon de ligne de im1r_vfetch : {demi-tampon, mot de la ligne}
    input  wire [15:0] ext_q,
    output wire        vf_go,           // impulsion : im1r_vfetch doit récupérer la ligne vf_line de l'image 4 bits
    output wire [7:0]  vf_line,
    input  wire        pal_en,          // 1 = palette programmable (VID_MODE bit 3) ; 0 = palette CGA fixe
    input  wire        pal_we,          // écriture de l'entrée pal_wa de la palette
    input  wire [3:0]  pal_wa,
    input  wire [11:0] pal_wd,          // {R, V, B} sur 4 bits chacun
    output wire [11:0] pal_rq,          // entrée pal_wa (relecture par le CPU)
    output wire [8:0]  attr_addr,       // vers le port B de la mémoire d'attributs
    input  wire [15:0] attr_q,
    output reg  [15:0] vframe,          // compteur d'images : +1 au début de chaque blanking vertical (60 Hz)
    output wire [9:0]  tmds_r,          // symboles TMDS (canal 2)
    output wire [9:0]  tmds_g,          // (canal 1)
    output wire [9:0]  tmds_b           // (canal 0, porte hsync/vsync)
);
    // ---------------- Compteurs de balayage ----------------
    reg [9:0] x, y;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            x <= 10'd0; y <= 10'd0;
        end else if (x == 10'd799) begin
            x <= 10'd0;
            y <= (y == 10'd524) ? 10'd0 : y + 10'd1;
        end else
            x <= x + 10'd1;
    end
    wire de0 = (x < 10'd640) && (y < 10'd480);
    wire hs0 = ~((x >= 10'd656) && (x < 10'd752));     // synchro active basse
    wire vs0 = ~((y >= 10'd490) && (y < 10'd492));


    // ---------------- Communs aux deux variantes ----------------
    // vf_go : impulsion qui déclenche la récupération de la ligne vf_line de l'image 4 bits par im1r_vfetch.
    //   CPU_VIDEO = 1 : au début des lignes d'écran paires 94 … 380 (la ligne L est récupérée pendant les deux lignes qui précèdent
    //   son affichage, sur les lignes 96 + 2L et 97 + 2L) ; vf_line = y[8:1] - 47.
    //   CPU_VIDEO = 0 : seulement au début de l'image 4 bits (ligne 94, vf_line = 0) : im1r_vfetch n'en fait que prendre FB_SHOW en compte.
    assign vf_go   = gfx_mode & gfx_fb4 & (x == 10'd0) &
                     ((CPU_VIDEO != 0) ? (~y[0] & (y >= 10'd94) & (y <= 10'd380)) : (y == 10'd94));
    assign vf_line = (CPU_VIDEO != 0) ? (y[8:1] - 8'd47) : 8'd0;
    // VID_FRAME : +1 quand le balayage entre dans le blanking vertical (fin de la ligne 479).
    // Un programme qui attend ce changement a alors 45 lignes (≈ 1,4 ms) avant le haut de l'écran.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) vframe <= 16'd0;
        else if (x == 10'd799 && y == 10'd479) vframe <= vframe + 16'd1;
    end

    // Palette programmable (rapport 12, v3) : 16 entrées de 12 bits {R, V, B}, chaque quartet est doublé pour faire
    // un octet (0x0 -> 0x00, 0xF -> 0xFF, 0xA -> 0xAA : les 16 couleurs CGA sont donc représentables exactement).
    // Au démarrage elle contient la palette CGA ; VID_MODE bit 3 choisit la palette programmable.
    // Gardée avec CPU_VIDEO = 0 : le CPU la relit (PAL_DATA, 0xF017).
    reg [11:0] pal [0:15];
    initial begin
        pal[0]  = 12'h000; pal[1]  = 12'h00A; pal[2]  = 12'h0A0; pal[3]  = 12'h0AA;
        pal[4]  = 12'hA00; pal[5]  = 12'hA0A; pal[6]  = 12'hA50; pal[7]  = 12'hAAA;
        pal[8]  = 12'h555; pal[9]  = 12'h55F; pal[10] = 12'h5F5; pal[11] = 12'h5FF;
        pal[12] = 12'hF55; pal[13] = 12'hF5F; pal[14] = 12'hFF5; pal[15] = 12'hFFF;
    end
    always @(posedge clk) if (pal_we) pal[pal_wa] <= pal_wd;
    assign pal_rq = pal[pal_wa];

    // Signaux que les bancs lisent par u_video.<nom> (tb_av_ref, tb_fb4_sys, tb_gher) : au niveau du module, pilotés par la variante complète.
    reg         hs_d2, vs_d2, de_d2;
    wire [23:0] rgb;

    generate if (CPU_VIDEO != 0) begin : g_full
        // ---------------- Étage t : adresse de case ----------------
        wire [6:0]  col  = x[9:3];
        wire [5:0]  row  = y[9:4];
        wire [3:0]  line = y[3:0];
        // index = row*80 + col = (row<<6) + (row<<4) + col (pas de multiplieur)
        wire [11:0] index = {row, 6'b0} + {2'b0, row, 4'b0} + {5'b0, col};

        // Mode graphique : coordonnées dans l'image (gx, gy en pixels d'écran depuis le coin de l'image)
        wire [9:0]  gx = x - 10'd64;
        wire [9:0]  gy = y - 10'd48;
        wire        in_img = (x >= 10'd64) && (x < 10'd576) && (y >= 10'd48) && (y < 10'd432);
        // pixel de l'image = (gx/2, gy/2) ; mot = ligne*16 + colonne/16 ; bit = colonne mod 16
        wire [11:0] bm_addr = {gy[8:1], gx[8:5]};
        // Image 4 bits : ligne = (y - 96) / 2 (0…143), mot = ligne × 64 + (x - 64) / 8
        wire [9:0]  gy4  = y - 10'd96;
        wire        in_img4 = (x >= 10'd64) && (x < 10'd576) && (y >= 10'd96) && (y < 10'd384);
        // Le tampon de ligne contient la ligne de l'image à afficher : ping-pong, un demi-tampon par parité de ligne
        assign ext_addr  = {gy4[1], gx[8:3]};
        // La ligne L (affichée sur les lignes d'écran 96 + 2L et 97 + 2L) est récupérée pendant les deux lignes
        // d'écran qui précèdent : déclenchement au début des lignes d'écran paires 94 … 380.
        assign vram_addr = gfx_mode ? bm_addr : index;
        // Attributs : case = (gy/16, gx/16) ; mot = ligne de cases × 16 + colonne de cases / 2 ; octet haut = case paire
        assign attr_addr = {gy[8:4], gx[8:5]};

        // Curseur : comparaison faite au cycle t, puis retardée
        reg [5:0] frame;                    // compteur d'images (clignotement)
        reg       vs_prev;
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin frame <= 6'd0; vs_prev <= 1'b1; end
            else begin
                vs_prev <= vs0;
                if (vs_prev && !vs0) frame <= frame + 6'd1;    // début de vsync
            end
        end
        wire blink_on = ~cursor_ctrl[1] | frame[5];         // bit 5 : ≈ 0,53 s
        wire cur0 = (index == cursor_pos) && (line >= 4'd14) && cursor_ctrl[0] && blink_on && !gfx_mode;

        // ---------------- Étage t+1 ----------------
        reg [3:0] line_d1;
        reg [2:0] px_d1;
        reg       hs_d1, vs_d1, de_d1, cur_d1;
        reg [3:0] bit_d1;                   // mode graphique : n° du pixel dans le mot (0 = bit 15)
        reg       in_d1;
        always @(posedge clk) begin
            line_d1 <= line; px_d1 <= x[2:0];
            hs_d1 <= hs0; vs_d1 <= vs0; de_d1 <= de0; cur_d1 <= cur0;
            bit_d1 <= gx[4:1]; in_d1 <= gfx_fb4 ? in_img4 : in_img;
        end

        // Police : 256 caractères × 16 lignes × 8 bits, bit 7 = pixel de gauche
        reg [7:0] font [0:4095];
    `ifdef IM1_SIM
        integer fi;
    `endif
        initial begin
    `ifdef IM1_SIM
            for (fi = 0; fi < 4096; fi = fi + 1) font[fi] = 8'h00;
    `endif
            $readmemh(FONT_HEX, font);
        end
        reg [7:0] font_q;
        always @(posedge clk) font_q <= font[{vram_q[7:0], line_d1}];

        // ---------------- Étage t+2 ----------------
        reg [2:0] px_d2;
        reg [7:0] attr_d2;
        reg       cur_d2;
        reg [15:0] word_d2;                 // mode graphique : le mot de 16 pixels
        reg [15:0] cell_d2;                 // mode graphique : les 2 attributs (cases de gauche et de droite)
        reg [3:0]  bit_d2;
        reg        in_d2;
        always @(posedge clk) begin
            px_d2 <= px_d1; attr_d2 <= vram_q[15:8];
            hs_d2 <= hs_d1; vs_d2 <= vs_d1; de_d2 <= de_d1; cur_d2 <= cur_d1;
            word_d2 <= gfx_fb4 ? ext_q : vram_q; cell_d2 <= attr_q; bit_d2 <= bit_d1; in_d2 <= in_d1;
        end
        // pixels 0–7 du mot = case de gauche (octet haut), 8–15 = case de droite (octet bas)
        wire [7:0] cell_attr = bit_d2[3] ? cell_d2[7:0] : cell_d2[15:8];
        wire       pixel_on = font_q[3'd7 - px_d2] | cur_d2;
        wire       gpix     = in_d2 & word_d2[4'd15 - bit_d2];
        wire [3:0] nib      = (bit_d2[1:0] == 2'd0) ? word_d2[15:12] : (bit_d2[1:0] == 2'd1) ? word_d2[11:8] :
                              (bit_d2[1:0] == 2'd2) ? word_d2[7:4]   : word_d2[3:0];      // pixel n° (x/2) mod 4 du mot
        wire [3:0] gcolor   = (gfx_fb4 & in_d2) ? nib :
                              (gfx_attr & in_d2) ? (gpix ? cell_attr[3:0] : cell_attr[7:4])   // une paire par case
                                                 : (gpix ? gfx_colors[3:0]  : gfx_colors[7:4]);  // une paire pour tout l'écran (bordure : fond)
        wire [3:0] color    = gfx_mode ? gcolor
                                       : (pixel_on ? attr_d2[3:0] : attr_d2[7:4]);   // texte : fond

        wire [11:0] pal_c = pal[color];

        wire [23:0] rgb_p = {pal_c[11:8], pal_c[11:8], pal_c[7:4], pal_c[7:4], pal_c[3:0], pal_c[3:0]};

        // Palette CGA 16 couleurs (rapport 04 §5)
        reg [23:0] rgb_c;
        always @(*) begin
            case (color)
                4'h0: rgb_c = 24'h000000;  4'h1: rgb_c = 24'h0000AA;
                4'h2: rgb_c = 24'h00AA00;  4'h3: rgb_c = 24'h00AAAA;
                4'h4: rgb_c = 24'hAA0000;  4'h5: rgb_c = 24'hAA00AA;
                4'h6: rgb_c = 24'hAA5500;  4'h7: rgb_c = 24'hAAAAAA;
                4'h8: rgb_c = 24'h555555;  4'h9: rgb_c = 24'h5555FF;
                4'hA: rgb_c = 24'h55FF55;  4'hB: rgb_c = 24'h55FFFF;
                4'hC: rgb_c = 24'hFF5555;  4'hD: rgb_c = 24'hFF55FF;
                4'hE: rgb_c = 24'hFFFF55;  default: rgb_c = 24'hFFFFFF;
            endcase
        end
        assign rgb = pal_en ? rgb_p : rgb_c;

        // ---------------- Encodeurs TMDS ----------------
        im1r_tmds_encoder u_enc_r (.clk(clk), .rst_n(rst_n), .d(rgb[23:16]), .c(2'b00),
                                   .de(de_d2), .q(tmds_r));
        im1r_tmds_encoder u_enc_g (.clk(clk), .rst_n(rst_n), .d(rgb[15:8]),  .c(2'b00),
                                   .de(de_d2), .q(tmds_g));
        im1r_tmds_encoder u_enc_b (.clk(clk), .rst_n(rst_n), .d(rgb[7:0]),   .c({vs_d2, hs_d2}),
                                   .de(de_d2), .q(tmds_b));
    end else begin : g_lite               // CPU_VIDEO = 0 : ni police, ni tampon, ni attributs, ni encodeurs ; sorties à 0
        assign vram_addr = 12'd0;
        assign ext_addr  = 7'd0;
        assign attr_addr = 9'd0;
        assign tmds_r    = 10'd0;
        assign tmds_g    = 10'd0;
        assign tmds_b    = 10'd0;
        assign rgb       = 24'd0;
    end endgenerate
endmodule


// =============================================================================
// 7b. Son : FIFO de 1 024 mots + émetteur I2S vers le MAX98357A (rapport 09)
// =============================================================================
//  Échantillons : 8 bits NON signés (0x80 = silence), 2 par mot, octet HAUT joué en premier.
//  Cadence : BCLK = 25,2 MHz / (2 × HALF) = 504 kHz ; 32 BCLK par trame (16 bits gauche +
//            16 bits droite) → LRCLK = fs = 15 750 Hz. Le MAX98357A accepte BCLK = 32 × fs et
//            la plage « 16 kHz » (15 750 Hz en est à −1,6 %). 15 750 / 30 = 525 échantillons
//            par image à 30 img/s, et 15 750 / 60 = 262,5 par balayage : son et image viennent du
//            même quartz, ils ne dérivent jamais l'un par rapport à l'autre.
//  Format I2S (Philips) : WS change 1 BCLK avant le bit de poids fort ; DIN change sur le front
//  descendant de BCLK, l'ampli le lit sur le front montant ; WS = 0 : voie gauche.
//  Le même échantillon part sur les deux voies (l'ampli joue G ou (G+D)/2 selon SD_MODE).
//
//  BCLK et WS tournent EN PERMANENCE dès que la PLL vidéo est verrouillée (rst_clk_n) : la
//  datasheet interdit de les arrêter tant que l'ampli est allumé. C'est PA_EN (relié à
//  SD_MODE de l'ampli) qui allume / éteint l'ampli ; il vaut 0 au reset.
//
//  Registres (vus par le CPU) :
//    AUD_CTRL  L/É : [0] PLAY (la FIFO se vide au rythme de fs), [1] AMP (= PA_EN),
//                    [6:4] VOL = atténuation en décalage (0 = plein volume, chaque pas = ÷2),
//                    [7] en écriture : 1 = VIDER la FIFO (pas mémorisé, se lit 0)
//    AUD_DATA  É   : ajoute un mot = 2 échantillons (ignoré si la FIFO est pleine → drapeau)
//    AUD_STAT  L   : [10:0] mots dans la FIFO (0 … 1024), [14] débordement, [15] sous-débit
//                    (PLAY = 1 et FIFO vide au moment de jouer) ; [15:14] remis à 0 à la lecture
module im1r_audio #(
    parameter HALF = 25                 // demi-période de BCLK en cycles (25,2 MHz / 50 = 504 kHz)
) (
    input  wire        clk,
    input  wire        rst_clk_n,       // horloges I2S : PLL seulement (ne s'arrêtent pas sur S1)
    input  wire        rst_n,           // FIFO et registres : reset du CPU
    input  wire        ctrl_we,
    input  wire [7:0]  ctrl_wdata,
    input  wire        data_we,
    input  wire [15:0] data_wdata,
    input  wire        stat_re,         // lecture de AUD_STAT : efface les drapeaux
    output wire [7:0]  ctrl_q,
    output wire [15:0] stat_q,
    output reg         bclk,
    output reg         ws,
    output reg         din,
    output wire        pa_en
);
    // ---------------- Registres de contrôle ----------------
    reg       play, amp;
    reg [2:0] vol;
    assign ctrl_q = {1'b0, vol, 2'b00, amp, play};
    assign pa_en  = amp;

    // ---------------- FIFO : 1 bloc BSRAM (1 024 × 16), écriture CPU / lecture I2S ----------------
    reg  [15:0] fmem [0:1023];
    reg  [9:0]  wr_ptr, rd_ptr;
    reg  [10:0] level;
    reg  [15:0] fq;
    always @(posedge clk) if (data_we && level != 11'd1024) fmem[wr_ptr] <= data_wdata;
    always @(posedge clk) fq <= fmem[rd_ptr];           // lecture synchrone : 1 cycle de retard

    reg         udf, ovf;
    assign stat_q = {udf, ovf, 3'b000, level};

    // ---------------- Générateur I2S (domaine rst_clk_n) ----------------
    reg  [5:0]  div;
    reg  [4:0]  slot;                   // période de BCLK en cours : 0-15 gauche, 16-31 droite
    reg  [15:0] cur;                    // échantillon signé en cours d'émission
    wire        tick = (div == HALF - 1);
    wire        fall = tick & bclk;     // BCLK va passer de 1 à 0 : nouvelle période
    wire [4:0]  s_nx = slot + 5'd1;
    // (déclarés ici, avant leur premier emploi : les iverilog récents refusent un fil utilisé avant sa déclaration)
    reg  [7:0]  nxt8;                   // prochain échantillon, 8 bits non signé
    wire [15:0] nxt_s = {~nxt8[7], nxt8[6:0], 8'h00};    // → signé 16 bits
    wire [15:0] nxt16 = $signed(nxt_s) >>> vol;
    always @(posedge clk or negedge rst_clk_n) begin
        if (!rst_clk_n) begin
            div <= 6'd0; bclk <= 1'b0; slot <= 5'd31; ws <= 1'b0; din <= 1'b0;
        end else begin
            div <= tick ? 6'd0 : div + 6'd1;
            if (tick) bclk <= ~bclk;
            if (fall) begin
                slot <= s_nx;
                ws   <= (s_nx >= 5'd15) && (s_nx <= 5'd30);
                din  <= (s_nx == 5'd0) ? nxt16[15] : cur[~s_nx[3:0]];   // bit 15 - (s mod 16)
            end
        end
    end
    // ev8 / ev16 : un cycle par trame, aux périodes 8 et 16 (bien avant le début de la trame suivante)
    wire ev8  = fall && (s_nx == 5'd8);
    wire ev16 = fall && (s_nx == 5'd16);

    // ---------------- Choix de l'échantillon suivant (domaine rst_n) ----------------
    reg  [15:0] word;                   // mot sorti de la FIFO
    reg         half;                   // 1 = l'octet bas de « word » reste à jouer
    reg         got;                    // 1 = « word » vient d'être sorti pour cette trame
    reg  [1:0]  pop_st;                 // 0 rien, 1-2 : lecture de la FIFO en cours
    wire        flush = ctrl_we & ctrl_wdata[7];
    wire        pop_now = (pop_st == 2'd2);
    wire        push = data_we && level != 11'd1024;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            play <= 1'b0; amp <= 1'b0; vol <= 3'd0;
            wr_ptr <= 10'd0; rd_ptr <= 10'd0; level <= 11'd0;
            udf <= 1'b0; ovf <= 1'b0;
            word <= 16'h8080; half <= 1'b0; got <= 1'b0; pop_st <= 2'd0; nxt8 <= 8'h80;
        end else begin
            if (ctrl_we) begin play <= ctrl_wdata[0]; amp <= ctrl_wdata[1]; vol <= ctrl_wdata[6:4]; end
            if (stat_re) begin udf <= 1'b0; ovf <= 1'b0; end
            if (data_we && level == 11'd1024) ovf <= 1'b1;
            if (flush) begin
                rd_ptr <= wr_ptr; level <= 11'd0; half <= 1'b0; got <= 1'b0; pop_st <= 2'd0;
            end else begin
                if (push) wr_ptr <= wr_ptr + 10'd1;
                // période 8 : faut-il un nouveau mot ?
                if (ev8) begin
                    got <= 1'b0;
                    if (!half && play && level != 11'd0) pop_st <= 2'd1;
                end else if (pop_st == 2'd1) pop_st <= 2'd2;   // fq est maintenant à jour
                else if (pop_now) begin
                    pop_st <= 2'd0; word <= fq; got <= 1'b1; rd_ptr <= rd_ptr + 10'd1;
                end
                case ({push, pop_now})
                    2'b10: level <= level + 11'd1;
                    2'b01: level <= level - 11'd1;
                    default: ;
                endcase
                // période 16 : on fixe l'échantillon de la trame suivante
                if (ev16) begin
                    if (half) begin nxt8 <= word[7:0]; half <= 1'b0; end
                    else if (got) begin nxt8 <= word[15:8]; half <= 1'b1; end
                    else begin nxt8 <= 8'h80; if (play) udf <= 1'b1; end
                end
            end
        end
    end

    // l'échantillon choisi devient « cur » au début de la trame (période 0)
    always @(posedge clk or negedge rst_clk_n)
        if (!rst_clk_n) cur <= 16'h0000;
        else if (fall && s_nx == 5'd0) cur <= nxt16;
endmodule


// =============================================================================
// 8. USB low-speed, couche 1 : PHY (rapport 05 §5)
// =============================================================================
//  Horloge 12 MHz → 8 cycles par bit (1,5 Mbit/s).
//  États de ligne en low-speed : J = (D+ 0, D- 1), K = (D+ 1, D- 0), SE0 = (0, 0).
//
//  Émission : SYNC (0x80, LSB en premier) + octets de tx_byte, NRZI + bit
//  stuffing, puis EOP (2 bits SE0 + 1 bit J) et relâchement de la ligne.
//  Keep-alive : EOP seul. Reset bus : SE0 tant que bus_reset = 1.
//
//  Réception : synchro 2 bascules, « PLL numérique » (phase remise à 0 à chaque
//  transition J↔K, échantillon au milieu du bit), décodage NRZI, retrait des
//  bits de stuffing, vérification du SYNC, fin sur SE0. Les octets (PID compris,
//  SYNC exclu) sont écrits un par un via rx_we / rx_widx / rx_wbyte.
module im1r_usb_phy (
    input  wire       clk,              // 12 MHz
    input  wire       rst_n,
    // broches (le 3-états est fait dans le sommet)
    input  wire       dp_i, dm_i,
    output reg        dp_o, dm_o,
    output reg        oe,
    // émission
    input  wire       tx_go,            // impulsion : envoyer tx_len octets
    input  wire [3:0] tx_len,
    output wire [3:0] tx_idx,           // index de l'octet demandé
    input  wire [7:0] tx_byte,          // = tampon[tx_idx]
    input  wire       eop_go,           // impulsion : keep-alive (EOP seul)
    input  wire       bus_reset,        // niveau : SE0 forcé
    output wire       tx_busy,
    // réception
    output wire       rx_active,
    output reg        rx_we,
    output reg  [3:0] rx_widx,
    output reg  [7:0] rx_wbyte,
    output reg        rx_done,          // impulsion : paquet terminé
    output reg  [3:0] rx_len,           // nombre d'octets reçus (PID compris)
    output reg        rx_err,           // erreur de stuffing / SYNC / longueur
    // état de la ligne (synchronisé), pour la détection de connexion
    output wire       line_j,
    output wire       line_se0
);
    // ---------------- Synchronisation des entrées ----------------
    reg [1:0] dp_s, dm_s;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin dp_s <= 2'b00; dm_s <= 2'b00; end
        else begin dp_s <= {dp_s[0], dp_i}; dm_s <= {dm_s[0], dm_i}; end
    end
    wire is_j   = ~dp_s[1] &  dm_s[1];
    wire is_k   =  dp_s[1] & ~dm_s[1];
    wire is_se0 = ~dp_s[1] & ~dm_s[1];
    assign line_j   = is_j;
    assign line_se0 = is_se0;

    // ================= ÉMISSION =================
    localparam [1:0] T_IDLE = 2'd0, T_DATA = 2'd1, T_EOP = 2'd2;
    reg [1:0] tst;
    reg [2:0] tph;              // phase dans le bit (0..7)
    reg       lvl_j;            // niveau NRZI courant : 1 = J, 0 = K
    reg [7:0] tsh;              // octet en cours d'émission
    reg [2:0] tbit;             // bit suivant de tsh
    reg [3:0] tbyte;            // index du prochain octet à charger
    reg [3:0] tlen;
    reg       have_bits;        // il reste des bits de données
    reg [2:0] ones;             // nombre de 1 consécutifs (stuffing)
    reg [1:0] eop_slot;         // 0, 1 : SE0 ; 2 : J
    assign tx_busy = (tst != T_IDLE) | bus_reset;
    assign tx_idx  = tbyte;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tst <= T_IDLE; tph <= 3'd0; lvl_j <= 1'b1; tsh <= 8'd0; tbit <= 3'd0;
            tbyte <= 4'd0; tlen <= 4'd0; have_bits <= 1'b0; ones <= 3'd0; eop_slot <= 2'd0;
            dp_o <= 1'b0; dm_o <= 1'b1; oe <= 1'b0;
        end else if (bus_reset) begin
            tst <= T_IDLE; oe <= 1'b1; dp_o <= 1'b0; dm_o <= 1'b0;      // SE0 continu
        end else begin
            case (tst)
            T_IDLE: begin
                oe <= 1'b0; dp_o <= 1'b0; dm_o <= 1'b1;
                if (tx_go) begin
                    tst <= T_DATA; tph <= 3'd0; lvl_j <= 1'b1;   // la ligne part de J
                    tsh <= 8'h80; tbit <= 3'd0;                  // SYNC = 00000001 (LSB en 1er)
                    tbyte <= 4'd0; tlen <= tx_len; have_bits <= 1'b1; ones <= 3'd0;
                end else if (eop_go) begin
                    tst <= T_EOP; tph <= 3'd0; eop_slot <= 2'd0;
                end
            end
            T_DATA: begin
                if (tph == 3'd0) begin
                    // Début d'un créneau de bit : on choisit le niveau de la ligne
                    if (ones == 3'd6) begin                    // bit de stuffing (un 0)
                        oe <= 1'b1; dp_o <= lvl_j; dm_o <= ~lvl_j;   // J→K ou K→J
                        lvl_j <= ~lvl_j; ones <= 3'd0;
                    end else if (have_bits) begin
                        if (tsh[tbit] == 1'b0) begin           // 0 : la ligne change
                            oe <= 1'b1; dp_o <= lvl_j; dm_o <= ~lvl_j;
                            lvl_j <= ~lvl_j; ones <= 3'd0;
                        end else begin                         // 1 : la ligne reste
                            oe <= 1'b1; dp_o <= ~lvl_j; dm_o <= lvl_j;
                            ones <= ones + 3'd1;
                        end
                        if (tbit == 3'd7) begin                // octet suivant
                            tbit <= 3'd0;
                            if (tbyte < tlen) begin tsh <= tx_byte; tbyte <= tbyte + 4'd1; end
                            else have_bits <= 1'b0;
                        end else tbit <= tbit + 3'd1;
                    end else begin                             // plus de bits : EOP
                        tst <= T_EOP; eop_slot <= 2'd0;
                        oe <= 1'b1; dp_o <= 1'b0; dm_o <= 1'b0;
                    end
                end
                tph <= tph + 3'd1;
            end
            default: begin                                     // T_EOP : SE0, SE0, J
                oe <= 1'b1;
                if (eop_slot == 2'd2) begin dp_o <= 1'b0; dm_o <= 1'b1; end
                else                  begin dp_o <= 1'b0; dm_o <= 1'b0; end
                if (tph == 3'd7) begin
                    if (eop_slot == 2'd2) tst <= T_IDLE;       // ligne relâchée ensuite
                    eop_slot <= eop_slot + 2'd1;
                end
                tph <= tph + 3'd1;
            end
            endcase
        end
    end

    // ================= RÉCEPTION =================
    localparam [1:0] R_IDLE = 2'd0, R_ACT = 2'd1, R_WAITJ = 2'd2;
    reg [1:0] rst_r;
    reg [2:0] rph;
    reg       last_j;           // dernier état J/K vu (pour détecter les transitions)
    reg       prev_j;           // niveau au bit précédent (décodage NRZI)
    reg [2:0] rones;
    reg [7:0] rsh;
    reg [2:0] rnb;              // bits dans rsh
    reg       got_sync;
    reg [3:0] rcnt;
    reg       rerr;
    assign rx_active = (rst_r != R_IDLE);

    wire       rbit  = (is_j == prev_j);            // NRZI : pas de changement = 1
    wire [7:0] rbyte = {rbit, rsh[7:1]};            // octet complété (LSB en premier)

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rst_r <= R_IDLE; rph <= 3'd0; last_j <= 1'b1; prev_j <= 1'b1; rones <= 3'd0;
            rsh <= 8'd0; rnb <= 3'd0; got_sync <= 1'b0; rcnt <= 4'd0; rerr <= 1'b0;
            rx_we <= 1'b0; rx_widx <= 4'd0; rx_wbyte <= 8'd0; rx_done <= 1'b0;
            rx_len <= 4'd0; rx_err <= 1'b0;
        end else begin
            rx_we <= 1'b0; rx_done <= 1'b0;
            case (rst_r)
            R_IDLE:
                if (!oe && !bus_reset && is_k) begin       // premier K = début du SYNC
                    rst_r <= R_ACT; rph <= 3'd0; last_j <= 1'b0; prev_j <= 1'b1;
                    rones <= 3'd0; rnb <= 3'd0; got_sync <= 1'b0; rcnt <= 4'd0; rerr <= 1'b0;
                end
            R_ACT: begin
                // PLL numérique : chaque transition J↔K recale la phase
                if ((is_j || is_k) && (is_j != last_j)) rph <= 3'd0;
                else rph <= rph + 3'd1;
                if (is_j || is_k) last_j <= is_j;

                if (rph == 3'd4) begin                     // milieu du bit
                    if (is_se0) begin                      // EOP : fin du paquet
                        rst_r   <= R_WAITJ;
                        rx_done <= 1'b1;
                        rx_len  <= rcnt;
                        rx_err  <= rerr | ~got_sync | (rcnt == 4'd0);
                    end else begin
                        prev_j <= is_j;
                        if (rones == 3'd6) begin           // ce bit doit être un 0 de stuffing
                            if (rbit) rerr <= 1'b1;        // 7 « 1 » de suite : erreur
                            rones <= 3'd0;                 // on le jette
                        end else begin
                            rones <= rbit ? rones + 3'd1 : 3'd0;
                            rsh   <= rbyte;
                            rnb   <= rnb + 3'd1;
                            if (rnb == 3'd7) begin         // octet complet
                                if (!got_sync) begin
                                    if (rbyte == 8'h80) got_sync <= 1'b1;
                                    else rerr <= 1'b1;
                                end else if (rcnt == 4'd11) begin
                                    rerr <= 1'b1;          // paquet trop long
                                end else begin
                                    rx_we <= 1'b1; rx_widx <= rcnt; rx_wbyte <= rbyte;
                                    rcnt  <= rcnt + 4'd1;
                                end
                            end
                        end
                    end
                end
            end
            default:                                       // R_WAITJ : attendre le repos
                if (is_j || oe) rst_r <= R_IDLE;
            endcase
        end
    end
endmodule


// =============================================================================
// 9. USB couches 2 et 3 : paquets et transactions (rapport 05 §6-7)
// =============================================================================
//  Commandes (x_cmd) :
//    0 SETUP : jeton SETUP + DATA0 (8 octets x_setup) → attend ACK
//    1 IN    : jeton IN → reçoit DATA0/DATA1 (CRC vérifié) puis envoie ACK, ou NAK/STALL
//    2 OUT0  : jeton OUT + DATA1 vide (étape de statut) → attend ACK
//    3 KEEP  : keep-alive (EOP seul)
//  Résultats (x_res) : 0 ACK, 1 NAK, 2 STALL, 3 DATA0, 4 DATA1, 5 ERREUR
module im1r_usb_xact (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        x_go,
    input  wire [1:0]  x_cmd,
    input  wire [6:0]  x_addr,
    input  wire [3:0]  x_ep,
    input  wire [63:0] x_setup,        // octet 0 dans [7:0]
    output reg         x_done,
    output reg  [2:0]  x_res,
    output reg  [3:0]  x_rlen,         // longueur des données reçues (0..8)
    input  wire [2:0]  x_rd_idx,
    output wire [7:0]  x_rd_byte,      // donnée reçue n° x_rd_idx
    output wire        x_busy,
    // vers le PHY
    output reg         tx_go,
    output reg  [3:0]  tx_len,
    input  wire [3:0]  tx_idx,
    output wire [7:0]  tx_byte,
    output reg         eop_go,
    input  wire        tx_busy,
    input  wire        rx_active,
    input  wire        rx_we,
    input  wire [3:0]  rx_widx,
    input  wire [7:0]  rx_wbyte,
    input  wire        rx_done,
    input  wire [3:0]  rx_len,
    input  wire        rx_err
);
    localparam [7:0] PID_OUT = 8'hE1, PID_IN = 8'h69, PID_SETUP = 8'h2D,
                     PID_DATA0 = 8'hC3, PID_DATA1 = 8'h4B,
                     PID_ACK = 8'hD2, PID_NAK = 8'h5A, PID_STALL = 8'h1E;
    localparam [2:0] RES_ACK = 3'd0, RES_NAK = 3'd1, RES_STALL = 3'd2,
                     RES_DATA0 = 3'd3, RES_DATA1 = 3'd4, RES_ERR = 3'd5;

    // ---- CRC5 sur 11 bits (adresse + endpoint), envoyés LSB en premier ----
    function [4:0] crc5_11;
        input [10:0] d;
        integer i; reg [4:0] c; reg fb;
        begin
            c = 5'h1F;
            for (i = 0; i < 11; i = i + 1) begin
                fb = d[i] ^ c[4];
                c  = {c[3:0], 1'b0} ^ (fb ? 5'h05 : 5'h00);
            end
            crc5_11 = c;
        end
    endfunction
    // ---- CRC16 : un octet de plus (LSB en premier) ----
    function [15:0] crc16_byte;
        input [15:0] c_in;
        input [7:0]  d;
        integer i; reg [15:0] c; reg fb;
        begin
            c = c_in;
            for (i = 0; i < 8; i = i + 1) begin
                fb = d[i] ^ c[15];
                c  = {c[14:0], 1'b0} ^ (fb ? 16'h8005 : 16'h0000);
            end
            crc16_byte = c;
        end
    endfunction
    function [7:0] rev8;
        input [7:0] b;
        rev8 = {b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]};
    endfunction

    // ---- Tampons ----
    reg [7:0] tbuf [0:10];             // paquet à émettre (sans SYNC)
    reg [7:0] rbuf [0:10];             // paquet reçu (PID compris)
    assign tx_byte   = tbuf[tx_idx];
    assign x_rd_byte = rbuf[{1'b0, x_rd_idx} + 4'd1];

    always @(posedge clk) if (rx_we) rbuf[rx_widx] <= rx_wbyte;

    // ---- Machine d'états ----
    localparam [3:0] X_IDLE = 4'd0, X_TOK = 4'd1, X_TOK_W = 4'd2, X_GAP = 4'd3,
                     X_DAT_W = 4'd5, X_RESP = 4'd6, X_CRC = 4'd7,
                     X_ACKGAP = 4'd8, X_ACK_W = 4'd9, X_KEEP_W = 4'd10, X_END = 4'd11,
                     X_POST = 4'd12;
    reg [3:0]  xs;
    reg [1:0]  cmd;
    reg [10:0] tmr;
    reg [15:0] rcrc;
    reg [3:0]  ci;
    reg [3:0]  rl;
    reg        sent;                   // tx_go déjà donné, on attend la fin
    reg [3:0]  post_next;              // état après le délai inter-paquets
    integer    j;
    assign x_busy = (xs != X_IDLE);

    wire [10:0] tok_bits = {x_ep, x_addr};
    wire [4:0]  c5       = crc5_11(tok_bits);
    // CRC16 des 8 octets de la requête SETUP (calcul combinatoire)
    function [15:0] crc16_64;
        input [63:0] d;
        integer i; reg [15:0] c;
        begin
            c = 16'hFFFF;
            for (i = 0; i < 8; i = i + 1) c = crc16_byte(c, d[8*i +: 8]);
            crc16_64 = c;
        end
    endfunction
    wire [15:0] scrc = crc16_64(x_setup);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            xs <= X_IDLE; cmd <= 2'd0; tmr <= 11'd0; post_next <= X_END; rcrc <= 16'hFFFF; ci <= 4'd0; rl <= 4'd0;
            sent <= 1'b0; x_done <= 1'b0; x_res <= RES_ERR; x_rlen <= 4'd0;
            tx_go <= 1'b0; tx_len <= 4'd0; eop_go <= 1'b0;
            for (j = 0; j < 11; j = j + 1) tbuf[j] <= 8'h00;
        end else begin
            x_done <= 1'b0; tx_go <= 1'b0; eop_go <= 1'b0;
            case (xs)
            X_IDLE: if (x_go) begin
                cmd <= x_cmd;
                if (x_cmd == 2'd3) begin
                    eop_go <= 1'b1; sent <= 1'b1; xs <= X_KEEP_W;
                end else begin
                    // Jeton : PID, {ep[0], addr}, {~CRC5 MSB en 1er, ep[3:1]}
                    tbuf[0] <= (x_cmd == 2'd0) ? PID_SETUP : (x_cmd == 2'd1) ? PID_IN : PID_OUT;
                    tbuf[1] <= {x_ep[0], x_addr};
                    tbuf[2] <= {~c5[0], ~c5[1], ~c5[2], ~c5[3], ~c5[4], x_ep[3:1]};
                    tx_len <= 4'd3; tx_go <= 1'b1; sent <= 1'b1; xs <= X_TOK_W;
                end
            end
            X_TOK_W: begin
                sent <= 1'b0;
                if (!sent && !tx_busy) begin
                    tmr <= 11'd0;
                    xs  <= (cmd == 2'd1) ? X_RESP : X_GAP;
                end
            end
            X_GAP: begin                        // intervalle entre paquets (4 bits)
                tmr <= tmr + 11'd1;
                if (tmr == 11'd31) begin
                    if (cmd == 2'd0) begin      // DATA0 + 8 octets + CRC16
                        tbuf[0] <= PID_DATA0;
                        for (j = 0; j < 8; j = j + 1) tbuf[1+j] <= x_setup[8*j +: 8];
                        tbuf[9]  <= rev8(~scrc[15:8]);   // ~CRC, bit de poids fort en premier
                        tbuf[10] <= rev8(~scrc[7:0]);
                        tx_len <= 4'd11; tx_go <= 1'b1; sent <= 1'b1; xs <= X_DAT_W;
                    end else begin              // OUT0 : DATA1 vide, CRC16(∅) → 00 00
                        tbuf[0] <= PID_DATA1; tbuf[1] <= 8'h00; tbuf[2] <= 8'h00;
                        tx_len <= 4'd3; tx_go <= 1'b1; sent <= 1'b1; xs <= X_DAT_W;
                    end
                end
            end
            X_DAT_W: begin
                sent <= 1'b0;
                if (!sent && !tx_busy) begin tmr <= 11'd0; xs <= X_RESP; end
            end
            X_RESP: begin                       // attente de la réponse de l'appareil
                if (rx_done) begin
                    rl <= rx_len; tmr <= 11'd0; xs <= X_POST; post_next <= X_END;
                    if (rx_err || (rbuf[0][3:0] != ~rbuf[0][7:4])) x_res <= RES_ERR;
                    else if (rbuf[0] == PID_NAK)   x_res <= RES_NAK;
                    else if (rbuf[0] == PID_STALL) x_res <= RES_STALL;
                    else if (cmd != 2'd1)          x_res <= (rbuf[0] == PID_ACK) ? RES_ACK : RES_ERR;
                    else if ((rbuf[0] == PID_DATA0 || rbuf[0] == PID_DATA1) && rx_len >= 4'd3) begin
                        rcrc <= 16'hFFFF; ci <= 4'd1; post_next <= X_CRC;
                    end else x_res <= RES_ERR;
                end else begin
                    tmr <= tmr + 11'd1;
                    // pas de début de réponse en 24 bits, ou paquet interminable
                    if ((!rx_active && tmr >= 11'd192) || tmr == 11'd2047) begin
                        x_res <= RES_ERR; xs <= X_END;
                    end
                end
            end
            X_POST: begin                       // délai inter-paquets : ligne au repos + 3 bits
                if (rx_active) tmr <= 11'd0;
                else begin
                    tmr <= tmr + 11'd1;
                    if (tmr == 11'd23) xs <= post_next;
                end
            end
            X_CRC: begin                        // CRC16 sur données + CRC reçus : résidu 0x800D
                if (ci < rl) begin
                    rcrc <= crc16_byte(rcrc, rbuf[ci]);
                    ci   <= ci + 4'd1;
                end else if (rcrc == 16'h800D) begin
                    x_rlen <= rl - 4'd3;
                    x_res  <= (rbuf[0] == PID_DATA0) ? RES_DATA0 : RES_DATA1;
                    tmr <= 11'd0; xs <= X_ACKGAP;
                end else begin
                    x_res <= RES_ERR; xs <= X_END;   // pas d'ACK : l'appareil renverra
                end
            end
            X_ACKGAP: begin                     // le délai inter-paquets est déjà fait (X_POST)
                tmr <= tmr + 11'd1;
                if (tmr == 11'd3) begin
                    tbuf[0] <= PID_ACK; tx_len <= 4'd1; tx_go <= 1'b1; sent <= 1'b1;
                    xs <= X_ACK_W;
                end
            end
            X_ACK_W, X_KEEP_W: begin
                sent <= 1'b0;
                if (!sent && !tx_busy) xs <= X_END;
            end
            default: begin                      // X_END
                x_done <= 1'b1; xs <= X_IDLE;
            end
            endcase
        end
    end
endmodule


// =============================================================================
// 10. USB couche 4 : énumération et scrutation du clavier (rapport 05 §7-8)
// =============================================================================
//  Séquenceur matériel (option A du rapport 05). Étapes (sortie « step ») :
//    0 attente connexion (J stable CONNECT_MS)   5 SET_CONFIGURATION(1)
//    1 reset bus (SE0 RESET_MS, puis attente)    6 SET_PROTOCOL(boot)
//    2 GET_DESCRIPTOR(device, 8)                 7 SET_IDLE(0) (STALL toléré)
//    3 SET_ADDRESS(1) + 2 ms                     8 scrutation IN adresse 1 / EP1
//    4 GET_DESCRIPTOR(configuration, 9)
//  Hypothèse v1 du rapport : interface 0, endpoint 1.
//  Keep-alive (EOP) envoyé à chaque milliseconde où le bus est libre.
//  3 erreurs de suite sur une transaction → retour à l'étape 1 (reset bus).
//
//  Rapport boot (8 octets) : octet 0 = modificateurs, octets 2..7 = touches.
//  Chaque touche PRÉSENTE maintenant et ABSENTE du rapport précédent produit un
//  événement {modificateurs, code} envoyé au domaine CPU par poignée de main
//  « toggle » (rapport 03 §5). Un rapport contenant 0x01 (trop de touches) est ignoré.
module im1r_usb_kbd #(
    parameter MS_TICKS      = 12000,   // cycles de 12 MHz par milliseconde
    parameter CONNECT_MS    = 100,
    parameter RESET_MS      = 50,
    parameter RESET_WAIT_MS = 10,
    parameter ADDR_WAIT_MS  = 2,
    parameter POLL_MS       = 10
) (
    input  wire        clk,
    input  wire        rst_n,
    // vers la couche transactions
    output reg         x_go,
    output reg  [1:0]  x_cmd,
    output reg  [6:0]  x_addr,
    output reg  [3:0]  x_ep,
    output reg  [63:0] x_setup,
    input  wire        x_done,
    input  wire [2:0]  x_res,
    input  wire [3:0]  x_rlen,
    output reg  [2:0]  x_rd_idx,
    input  wire [7:0]  x_rd_byte,       // = donnée n° x_rd_idx (lecture combinatoire)
    output reg         bus_reset,
    input  wire        line_j,
    input  wire        line_se0,
    // événements vers le domaine CPU (poignée de main toggle)
    output reg  [15:0] ev_data,
    output reg         ev_tgl,
    input  wire        ev_ack_tgl,       // venu du domaine CPU (non synchronisé)
    // état
    output reg  [3:0]  step,
    output wire        enumerated,
    output reg         err_seen          // au moins une erreur depuis le dernier reset bus
);
    localparam [2:0] RES_ACK = 3'd0, RES_NAK = 3'd1, RES_STALL = 3'd2,
                     RES_DATA0 = 3'd3, RES_DATA1 = 3'd4, RES_ERR = 3'd5;
    localparam [1:0] C_SETUP = 2'd0, C_IN = 2'd1, C_OUT0 = 2'd2, C_KEEP = 2'd3;

    assign enumerated = (step == 4'd8);

    // ---- Tick d'une milliseconde ----
    reg [15:0] mscnt;
    reg        tick;
    // Filtre anti-parasites sur la ligne J : compteur 0..15 qui monte quand la ligne est à J et descend sinon ;
    // jf = 1 quand il atteint 8 (ignore les impulsions de moins de 8 cycles de 12 MHz, soit 0,67 us)
    reg [3:0]  jc;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) jc <= 4'd0;
        else if (line_j) begin if (jc != 4'd15) jc <= jc + 4'd1; end
        else begin if (jc != 4'd0) jc <= jc - 4'd1; end
    wire       jf = (jc >= 4'd8);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin mscnt <= 16'd0; tick <= 1'b0; end
        else if (mscnt == MS_TICKS - 1) begin mscnt <= 16'd0; tick <= 1'b1; end
        else begin mscnt <= mscnt + 16'd1; tick <= 1'b0; end
    end

    // ---- Synchronisation de l'acquittement venu du domaine CPU ----
    reg [1:0] ack_s;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) ack_s <= 2'b00; else ack_s <= {ack_s[0], ev_ack_tgl};
    wire ev_busy = (ev_tgl != ack_s[1]);

    // ---- Requêtes de contrôle (8 octets, octet 0 dans [7:0]) ----
    function [63:0] setup_of;
        input [3:0] s;
        case (s)
            4'd2:    setup_of = 64'h0008_0000_0100_0680;   // 80 06 00 01 00 00 08 00
            4'd3:    setup_of = 64'h0000_0000_0001_0500;   // 00 05 01 00 00 00 00 00
            4'd4:    setup_of = 64'h0009_0000_0200_0680;   // 80 06 00 02 00 00 09 00
            4'd5:    setup_of = 64'h0000_0000_0001_0900;   // 00 09 01 00 00 00 00 00
            4'd6:    setup_of = 64'h0000_0000_0000_0B21;   // 21 0B 00 00 00 00 00 00
            default: setup_of = 64'h0000_0000_0000_0A21;   // 21 0A 00 00 00 00 00 00
        endcase
    endfunction
    function [3:0] wlen_of;                                // longueur de l'étape données
        input [3:0] s;
        wlen_of = (s == 4'd2) ? 4'd8 : (s == 4'd4) ? 4'd9 : 4'd0;
    endfunction

    // ---- États ----
    localparam [4:0] M_CONN = 5'd0,  M_RST = 5'd1,  M_RSTW = 5'd2,  M_WAIT = 5'd3,
                     M_XWAIT = 5'd4, M_SETUP = 5'd5, M_ISS_DIN = 5'd6, M_ISS_SOUT = 5'd7,
                     M_ISS_SIN = 5'd8, M_CHECK = 5'd9, M_COPY = 5'd10, M_NEXT = 5'd11,
                     M_DONE = 5'd12, M_POLLW = 5'd13, M_POLL = 5'd14, M_PCOPY = 5'd15,
                     M_EVT = 5'd16;
    localparam [1:0] P_SETUP = 2'd0, P_DIN = 2'd1, P_SOUT = 2'd2, P_SIN = 2'd3;

    reg [4:0]  ms;             // état courant
    reg [4:0]  nxt;            // état à rejoindre quand la transaction est finie
    reg [4:0]  after;          // état à rejoindre après une attente
    reg [1:0]  phase;          // étape du transfert de contrôle en cours
    reg [7:0]  cnt;            // compteur de millisecondes
    reg [7:0]  wait_ms;
    reg [1:0]  errc;           // erreurs consécutives
    reg [7:0]  nakc;           // NAK consécutifs
    reg        tog;            // DATA0/DATA1 attendu dans l'étape données
    reg [3:0]  got;            // octets de descripteur reçus
    reg [7:0]  desc0, desc1;   // 2 premiers octets du descripteur (vérification)
    reg [7:0]  rep  [0:7];     // rapport reçu
    reg [7:0]  prev [0:5];     // touches du rapport précédent
    reg        ptog;           // DATA0/DATA1 attendu sur EP1
    reg [2:0]  ei;             // index de touche (génération des événements)
    reg [1:0]  disc;           // millisecondes de SE0 vues (déconnexion)
    integer    j;

    wire [6:0] dev_addr = (step <= 4'd3) ? 7'd0 : 7'd1;

    // Touche n° ei du rapport : est-elle nouvelle ?
    wire [7:0] cur_code = rep[{1'b0, ei} + 4'd2];
    wire in_prev  = (cur_code == prev[0]) | (cur_code == prev[1]) | (cur_code == prev[2]) |
                    (cur_code == prev[3]) | (cur_code == prev[4]) | (cur_code == prev[5]);
    wire rollover = (rep[2] == 8'h01) | (rep[3] == 8'h01) | (rep[4] == 8'h01) |
                    (rep[5] == 8'h01) | (rep[6] == 8'h01) | (rep[7] == 8'h01);

    // Lancer une transaction, puis aller en « ret » quand elle est finie
    task issue;
        input [1:0] c; input [6:0] a; input [3:0] e; input [4:0] ret;
        begin
            x_cmd <= c; x_addr <= a; x_ep <= e; x_go <= 1'b1; nxt <= ret; ms <= M_XWAIT;
        end
    endtask
    // Attendre n millisecondes (avec keep-alive), puis aller en « st »
    task wait_then;
        input [7:0] n; input [4:0] st;
        begin
            wait_ms <= n; cnt <= 8'd0; after <= st; ms <= M_WAIT;
        end
    endtask
    // Reset du bus (étape 1)
    task go_reset;
        begin
            step <= 4'd1; cnt <= 8'd0; errc <= 2'd0; nakc <= 8'd0; ms <= M_RST;
        end
    endtask
    // Erreur : on recommence le transfert ; 3 erreurs de suite → reset du bus
    task fail;
        begin
            err_seen <= 1'b1;
            if (errc == 2'd2) go_reset;
            else begin errc <= errc + 2'd1; wait_then(8'd1, M_SETUP); end
        end
    endtask
    // NAK : on réessaie à la milliseconde suivante ; 100 NAK → reset du bus
    task nak_retry;
        input [4:0] st;
        begin
            if (nakc == 8'd100) begin err_seen <= 1'b1; go_reset; end
            else begin nakc <= nakc + 8'd1; wait_then(8'd1, st); end
        end
    endtask

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ms <= M_CONN; nxt <= M_CONN; after <= M_CONN; phase <= P_SETUP; cnt <= 8'd0;
            wait_ms <= 8'd1; errc <= 2'd0; nakc <= 8'd0; tog <= 1'b0; got <= 4'd0;
            desc0 <= 8'd0; desc1 <= 8'd0; ptog <= 1'b0; ei <= 3'd0; disc <= 2'd0;
            x_go <= 1'b0; x_cmd <= C_KEEP; x_addr <= 7'd0; x_ep <= 4'd0; x_setup <= 64'd0;
            x_rd_idx <= 3'd0; bus_reset <= 1'b0; ev_data <= 16'd0; ev_tgl <= 1'b0;
            step <= 4'd0; err_seen <= 1'b0;
            for (j = 0; j < 8; j = j + 1) rep[j]  <= 8'd0;
            for (j = 0; j < 6; j = j + 1) prev[j] <= 8'd0;
        end else begin
            x_go <= 1'b0;
            case (ms)
            // ---------- Étape 0 : attendre un J stable (D- tiré à 3,3 V par le clavier) ----------
            M_CONN: begin
                step <= 4'd0; bus_reset <= 1'b0;
                // J filtré (jf) : une milliseconde « J » compte +1, une non-J retire 4 (tolère jusqu'à 20 % de parasites)
                if (tick) begin
                    if (!jf) cnt <= (cnt > 8'd3) ? cnt - 8'd4 : 8'd0;
                    else if (cnt == CONNECT_MS - 1) go_reset;
                    else cnt <= cnt + 8'd1;
                end
            end
            // ---------- Étape 1 : reset du bus (SE0) puis attente ----------
            M_RST: begin
                bus_reset <= 1'b1;
                if (tick) begin
                    if (cnt == RESET_MS - 1) begin bus_reset <= 1'b0; ms <= M_RSTW; end
                    else cnt <= cnt + 8'd1;
                end
            end
            M_RSTW: begin
                err_seen <= 1'b0; step <= 4'd2;
                wait_then(RESET_WAIT_MS, M_SETUP);
            end
            // ---------- Attente de wait_ms millisecondes, keep-alive à chaque ms ----------
            M_WAIT: if (tick) begin
                if (cnt == wait_ms - 1) issue(C_KEEP, 7'd0, 4'd0, after);
                else begin cnt <= cnt + 8'd1; issue(C_KEEP, 7'd0, 4'd0, M_WAIT); end
            end
            // ---------- Transaction en cours ----------
            M_XWAIT: if (x_done) ms <= nxt;
            // ---------- Transfert de contrôle ----------
            M_SETUP: begin
                x_setup <= setup_of(step); got <= 4'd0; tog <= 1'b1; phase <= P_SETUP;
                issue(C_SETUP, dev_addr, 4'd0, M_CHECK);
            end
            M_ISS_DIN:  begin phase <= P_DIN;  issue(C_IN,   dev_addr, 4'd0, M_CHECK); end
            M_ISS_SOUT: begin phase <= P_SOUT; issue(C_OUT0, dev_addr, 4'd0, M_CHECK); end
            M_ISS_SIN:  begin phase <= P_SIN;  issue(C_IN,   dev_addr, 4'd0, M_CHECK); end
            M_CHECK: begin
                case (phase)
                P_SETUP:
                    if (x_res == RES_ACK) begin
                        errc <= 2'd0; nakc <= 8'd0;
                        ms <= (wlen_of(step) != 4'd0) ? M_ISS_DIN : M_ISS_SIN;
                    end else fail;
                P_DIN:
                    if ((x_res == RES_DATA0 && !tog) || (x_res == RES_DATA1 && tog)) begin
                        errc <= 2'd0; nakc <= 8'd0; x_rd_idx <= 3'd0; ms <= M_COPY;
                    end else if (x_res == RES_DATA0 || x_res == RES_DATA1) ms <= M_ISS_DIN;  // doublon
                    else if (x_res == RES_NAK) nak_retry(M_ISS_DIN);
                    else fail;
                P_SOUT:
                    if (x_res == RES_ACK) begin errc <= 2'd0; nakc <= 8'd0; ms <= M_DONE; end
                    else if (x_res == RES_NAK) nak_retry(M_ISS_SOUT);
                    else fail;
                default: // P_SIN : statut = paquet DATA1 vide
                    if (x_res == RES_DATA1 && x_rlen == 4'd0) begin errc <= 2'd0; nakc <= 8'd0; ms <= M_DONE; end
                    else if (x_res == RES_STALL && step == 4'd7) ms <= M_DONE;   // SET_IDLE refusé : toléré
                    else if (x_res == RES_NAK) nak_retry(M_ISS_SIN);
                    else fail;
                endcase
            end
            // Copie des 2 premiers octets du descripteur (1er paquet seulement)
            M_COPY: begin
                if (got == 4'd0 && x_rd_idx == 3'd0) begin
                    desc0 <= x_rd_byte; x_rd_idx <= 3'd1;
                end else begin
                    if (got == 4'd0) desc1 <= x_rd_byte;
                    got <= got + x_rlen; tog <= ~tog; ms <= M_NEXT;
                end
            end
            // Paquet court ou longueur atteinte → étape de statut, sinon IN suivant
            M_NEXT: ms <= (x_rlen < 4'd8 || got >= wlen_of(step)) ? M_ISS_SOUT : M_ISS_DIN;
            // Transfert réussi : vérifications et étape suivante
            M_DONE: begin
                if ((step == 4'd2 && !(desc0 == 8'h12 && desc1 == 8'h01)) ||
                    (step == 4'd4 && !(desc0 == 8'h09 && desc1 == 8'h02)))
                    fail;                                       // descripteur incohérent
                else if (step == 4'd3) begin
                    step <= 4'd4; wait_then(ADDR_WAIT_MS, M_SETUP);   // l'adresse prend effet
                end else if (step == 4'd7) begin
                    step <= 4'd8; ptog <= 1'b0; disc <= 2'd0; cnt <= 8'd0; errc <= 2'd0;
                    for (j = 0; j < 6; j = j + 1) prev[j] <= 8'd0;
                    ms <= M_POLLW;
                end else begin
                    step <= step + 4'd1; ms <= M_SETUP;
                end
            end
            // ---------- Étape 8 : scrutation toutes les POLL_MS ----------
            M_POLLW: if (tick) begin
                if (line_se0) begin                             // D+ et D- à 0 : débranché ?
                    if (disc == 2'd2) begin step <= 4'd0; cnt <= 8'd0; ms <= M_CONN; end
                    else disc <= disc + 2'd1;
                end else begin
                    disc <= 2'd0;
                    if (cnt >= POLL_MS - 1) begin
                        cnt <= 8'd0; issue(C_IN, 7'd1, 4'd1, M_POLL);
                    end else begin
                        cnt <= cnt + 8'd1; issue(C_KEEP, 7'd0, 4'd0, M_POLLW);
                    end
                end
            end
            M_POLL: begin
                if (x_res == RES_DATA0 || x_res == RES_DATA1) begin
                    errc <= 2'd0;
                    if ((x_res == RES_DATA1) == ptog) begin      // bon toggle : nouveau rapport
                        ptog <= ~ptog; x_rd_idx <= 3'd0; ms <= M_PCOPY;
                    end else ms <= M_POLLW;                      // doublon ignoré
                end else if (x_res == RES_ERR) begin
                    err_seen <= 1'b1;
                    if (errc == 2'd2) go_reset;
                    else begin errc <= errc + 2'd1; ms <= M_POLLW; end
                end else ms <= M_POLLW;                          // NAK (rien de neuf) ou STALL
            end
            // Copie du rapport : 8 octets, ceux qui manquent valent 0
            M_PCOPY: begin
                rep[x_rd_idx] <= ({1'b0, x_rd_idx} < x_rlen) ? x_rd_byte : 8'h00;
                x_rd_idx <= x_rd_idx + 3'd1;
                if (x_rd_idx == 3'd7) begin ei <= 3'd0; ms <= M_EVT; end
            end
            // Un événement par touche nouvelle, puis mémorisation du rapport
            M_EVT: begin
                if (rollover) ms <= M_POLLW;                     // « trop de touches » : ignoré
                else if (cur_code >= 8'h04 && !in_prev && ev_busy) begin
                    // on attend que le domaine CPU ait acquitté l'événement précédent
                end else begin
                    if (cur_code >= 8'h04 && !in_prev) begin
                        ev_data <= {rep[0], cur_code}; ev_tgl <= ~ev_tgl;
                    end
                    if (ei == 3'd5) begin
                        for (j = 0; j < 6; j = j + 1) prev[j] <= rep[j+2];
                        ms <= M_POLLW;
                    end
                    ei <= ei + 3'd1;
                end
            end
            default: ms <= M_CONN;
            endcase
        end
    end
endmodule


// =============================================================================
// 10b. Contrôleur de la SDRAM intégrée de la Tang Nano 20K (rapport 08, phases M3 et M5)
// =============================================================================
//  Fusionné ici depuis sdram/sdram_ctrl.v (validé en simulation et sur la carte, phase M3).
//  Puce : EtronTech EM638325, 64 Mbit = 2M mots de 32 bits = 4 banques x 2048 lignes x 256 colonnes.
//  Une seule requête à la fois, un mot de 16 bits, pas de rafale (BL = 1), accès avec auto-précharge.
//  Horloge SDRAM = horloge du CPU (25,2 MHz) ; la puce reçoit l'horloge INVERSÉE (fait par le sommet).
//
//  Adresse (mot de 16 bits, 22 bits) :
//      bit :  21 ........... 11 | 10  9 | 8 ......... 1 | 0
//             ligne (11 bits)    | banque | colonne (8)   | moitié (0 = bits [15:0], 1 = bits [31:16])
//
//  Protocole côté CPU :
//    - `req` = IMPULSION d'un cycle, accompagnée de req_we, req_addr, req_wdata (valables ce cycle-là) ;
//    - `busy` monte au front qui suit l'impulsion et retombe quand l'accès est fini ;
//    - une lecture rend sa donnée dans `rdata`, valide dès que `busy` est retombé et stable jusqu'à la lecture suivante ;
//    - une requête envoyée avant la fin de l'initialisation (ou pendant un rafraîchissement) est MÉMORISÉE et servie
//      dès que possible : le CPU n'a qu'à attendre `busy` ; on n'envoie PAS de `req` tant que busy = 1.
//  Réglage de la lecture : `rd_extra` ajoute 0 à 3 cycles à l'instant où la donnée est échantillonnée.
//  Sur la carte (essai du 06/12/2026) : les valeurs 0, 1 et 2 marchent, 3 échoue ; on prend 1 (milieu).
//  Aucune primitive Gowin : ce module se simule directement avec Icarus (modèle de la puce : sdram/sdram_model.v).
//
//  Lecture d'une LIGNE de 8 mots (Irchystem, rapport 03 §3), seulement avec LIGNE = 1 ; avec LIGNE = 0 (défaut) les
//  ports req_ln et ln_* ne servent à rien et peuvent rester en l'air : le contrôleur est celui d'avant, cycle pour cycle.
//    - req_ln = 1 avec req (et req_we = 0) : lit les 4 mots de 32 bits de la ligne { req_addr[21:3], 000 }. Le premier est
//      celui qui contient req_addr, les autres suivent en tournant (n, n+1, n+2, n+3 modulo 4) : 4 READ de suite dans
//      la même page, l'auto-précharge avec le dernier.
//    - ln_we = 1 pendant 4 cycles de suite, avec ln_n (n° du groupe de 2 mots) et ln_data ([15:0] = mot pair,
//      [31:16] = mot impair) ; ln_fin = 1 avec le dernier. rdata ne bouge pas.
//    - Instant de capture d'une ligne (CORRIGÉ le 22/12/2026, Irchystem : code en SDRAM faux sur la carte) : sur le front
//      DESCENDANT de clk, (RD_S - 1/2) T après le READ, soit 2,5 T = 99,2 ns à 25,2 MHz ; la donnée passe ensuite par
//      ln_data au front montant RD_S T, comme avant : aucun cycle ne change (ln_we, ln_fin, busy, durées du cœur).
//      Pourquoi. La puce sort la donnée d'un READ pris à son front 0 de tAC après son front CL - 1 jusqu'à tOH après son
//      front CL (fiche EM638325 ; c'est la donnée « du front CL »). Avec CL = 2 et l'horloge inversée : de T/2 + T + tAC
//      = 65,5 ns à T/2 + 2T + tOH = 101,2 ns après le READ, plus les retards de la carte d (horloge qui sort de la LUT
//      inverseuse, plots). RD_S (plus bas) suppose « CL x T + tAC », un cycle de trop : 3 T = 119 ns tombe APRÈS la
//      fenêtre. En lecture simple, rien d'autre ne pilote le bus et il garde la donnée (capacité des fils ; rd_extra 0,
//      1, 2 marchent, 3 échoue : la tenue cède entre 200 et 240 ns). Dans une ligne, les 4 READ se suivent : à 3 T après
//      le READ k, le bus porte déjà la donnée du READ k + 1. La carte l'a montré : chaque case de la ligne recevait le
//      groupe suivant et la dernière gardait le sien (CODESDR.IMX : « pas de bonjour, 3119, 3119 », 3119 = 0x0C2F, l'adresse
//      de retour du RUN du moniteur ; Irchystem : écran bleu). Le modèle sdram/sdram_model.v avait le même cycle de trop
//      (donnée sortie tAC après le front CL) : la simulation ne pouvait pas le voir.
//      2,5 T est dans la fenêtre pour -2 ns < d < 33 ns (la faute vue sur la carte dit d < 14 ns), à 6 ns au moins du
//      READ suivant (105,2 ns + d). Les lectures simples (RD_S + rd_extra, sur le bus tenu) ne changent pas.
//      Valable à 25,2 MHz, horloge inversée, CL = 2 (la carte CPU) : à refaire pour une autre horloge.
//    - Durée à 25,2 MHz, contrôleur libre : req au cycle 0, ln_we aux cycles 6 à 9, busy retombe au cycle 9.
module im1r_sdram #(
    parameter integer LIGNE        = 0,          // 1 : lecture d'une ligne de 8 mots (cache d'instructions)
    parameter integer CLK_HZ       = 25_200_000,
    parameter integer CAS_LAT      = 2,          // 2 ou 3 (tCK minimal de la puce : 10 ns à CL = 2)
    parameter integer SDCLK_INV    = 1,          // 1 : la puce reçoit ~clk ; 0 : la puce reçoit clk
    // Délais de la puce, grade -7 de la fiche EM638325 Rev 1.4 (en picosecondes). Le -6 est plus rapide :
    // prendre le -7 est donc sûr pour les deux.
    parameter integer TRC_PS       = 70_000,     // ACTIVE -> ACTIVE (même banque) et REFRESH -> commande
    parameter integer TRAS_PS      = 49_000,     // ACTIVE -> PRECHARGE
    parameter integer TRCD_PS      = 21_000,     // ACTIVE -> READ/WRITE
    parameter integer TRP_PS       = 21_000,     // PRECHARGE -> commande
    parameter integer TWR_CLK      = 2,          // dernière donnée écrite -> PRECHARGE (en cycles)
    parameter integer TMRD_CLK     = 2,          // MODE REGISTER SET -> commande (en cycles)
    parameter integer TAC_PS       = 6_000,      // front d'horloge de la puce -> donnée valide (CL = 2)
    parameter integer RD_MARGIN_PS = 3_000,      // marge de lecture : établissement des bascules d'entrée + plots
    parameter integer INIT_US      = 250,        // attente de mise en route (la fiche demande >= 200 us)
    parameter integer REF_PS       = 14_000_000, // période de rafraîchissement : 64 ms / 4096 = 15,625 us, moins 10 %
    parameter integer INIT_REFS    = 8           // nombre de rafraîchissements de l'initialisation (la fiche : >= 2)
) (
    input  wire        clk,
    input  wire        rst_n,
    // ---------------- côté CPU ----------------
    input  wire        req,
    input  wire        req_we,
    input  wire [21:0] req_addr,
    input  wire [15:0] req_wdata,
    output reg         busy,
    output reg  [15:0] rdata,
    output reg         init_done,
    input  wire [1:0]  rd_extra,
    // ---------------- lecture d'une ligne (LIGNE = 1) ----------------
    input  wire        req_ln,       // avec req : lire toute la ligne de 8 mots
    output reg         ln_we,
    output reg  [1:0]  ln_n,
    output reg  [31:0] ln_data,
    output reg         ln_fin,
    // ---------------- côté puce ----------------
    output wire        sd_cke,
    output reg         sd_cs_n,
    output reg         sd_ras_n,
    output reg         sd_cas_n,
    output reg         sd_we_n,
    output reg  [10:0] sd_addr,
    output reg  [1:0]  sd_ba,
    output reg  [3:0]  sd_dqm,
    input  wire [31:0] sd_dq_i,
    output reg  [31:0] sd_dq_o,
    output reg         sd_dq_oe
);
    // ---------------- Délais convertis en cycles (arrondis vers le haut) ----------------
    localparam integer PERIOD_PS = 1_000_000_000 / (CLK_HZ / 1000);          // 25,2 MHz -> 39 682 ps
    localparam integer T_RC   = (TRC_PS  + PERIOD_PS - 1) / PERIOD_PS;
    localparam integer T_RAS  = (TRAS_PS + PERIOD_PS - 1) / PERIOD_PS;
    localparam integer T_RCD0 = (TRCD_PS + PERIOD_PS - 1) / PERIOD_PS;
    localparam integer T_RCD  = (T_RCD0 < 1) ? 1 : T_RCD0;                  // au moins 1 cycle entre ACTIVE et READ
    localparam integer T_RP   = (TRP_PS  + PERIOD_PS - 1) / PERIOD_PS;
    localparam integer INIT_CYC = (INIT_US * 1_000_000) / PERIOD_PS + 1;
    localparam integer REF_CYC  = REF_PS / PERIOD_PS;                       // arrondi vers le BAS : on rafraîchit plus tôt
    // Cycle d'échantillonnage de la lecture, compté depuis le cycle de la commande READ.
    //   La commande part d'un front de clk (+ retard de sortie). La puce la prend :
    //     - horloge INVERSÉE : au front montant de la puce = milieu du cycle, soit T/2 plus tard ;
    //     - horloge non inversée : le front de la puce tombe avant que la commande soit stable, elle est prise
    //       au front suivant, soit T plus tard.
    //   La donnée sort CL x T + tAC après ce front de la puce, et on l'échantillonne sur un front de clk,
    //   avec une marge RD_MARGIN_PS. Valable tant que la fenêtre de donnée valide (T + tOH - tAC) contient
    //   un front de clk : vrai jusqu'à environ 50 MHz avec l'horloge inversée. Au-delà, il faut décaler la
    //   phase de l'horloge de la puce avec une PLL (rapport 08 §10).
    //   ATTENTION (22/12/2026) : « CL x T + tAC » a un cycle de trop. La donnée d'un READ sort tAC après le front CL - 1 de
    //   la puce et reste jusqu'à tOH après le front CL. RD_S tombe donc juste APRÈS la fenêtre : les lectures simples
    //   marchent parce que le bus garde la donnée (essai du 06/12 : rd_extra 0 à 2), pas parce que l'instant est dans
    //   la fenêtre. RD_S est gardé tel quel pour elles (réglage essayé sur la carte) ; la lecture d'une ligne, où le
    //   READ suivant arrive un cycle après, prend sa donnée sur le front descendant d'avant (voir l'en-tête du module).
    localparam integer PHASE_PS = (SDCLK_INV != 0) ? (PERIOD_PS / 2) : PERIOD_PS;
    localparam integer RD_S     = CAS_LAT + (PHASE_PS + TAC_PS + RD_MARGIN_PS + PERIOD_PS - 1) / PERIOD_PS;
    // Registre de mode : A2-A0 = 000 (BL = 1), A3 = 0 (séquentiel), A6-A4 = CL, A9 = 0, reste 0.
    localparam [10:0] MODE_REG = (CAS_LAT == 3) ? 11'h030 : 11'h020;

    // Une commande = {RAS#, CAS#, WE#} avec CS# = 0 (fiche, table des commandes).
    localparam [2:0] CMD_NOP = 3'b111, CMD_ACT = 3'b011, CMD_READ = 3'b101, CMD_WRITE = 3'b100,
                     CMD_PRE = 3'b010, CMD_REF = 3'b001, CMD_MRS = 3'b000;

    // ---------------- États ----------------
    localparam [3:0] S_INIT = 4'd0,   // attente de mise en route
                     S_PALL = 4'd1,   // PRECHARGE ALL
                     S_IREF = 4'd2,   // rafraîchissements d'initialisation
                     S_MRS  = 4'd3,   // MODE REGISTER SET
                     S_IDLE = 4'd4,
                     S_ACC  = 4'd5,   // accès en cours (compteur t)
                     S_WAIT = 4'd6;   // attente de wcnt cycles puis état wnext

    reg [3:0]  st, wnext;
    reg [15:0] cnt;                   // attente d'initialisation ; compteur t d'un accès
    reg [15:0] wcnt;
    reg [3:0]  irefs;
    reg [15:0] ref_acc;               // cycles écoulés depuis le dernier rafraîchissement dû
    reg        pending, p_we;
    reg [21:0] p_addr;
    reg [15:0] p_wdata;
    reg        p_ln;                  // la demande mémorisée est une ligne (toujours 0 si LIGNE = 0)
    wire       ln_dem = (LIGNE != 0) ? (req_ln & ~req_we) : 1'b0;

    assign sd_cke = 1'b1;

    wire ref_due = init_done && (ref_acc >= REF_CYC);

    // Durées des accès (compteur t, voir le calcul détaillé dans le rapport) : le prochain ACTIVE part
    // au plus tôt un cycle après la fin de l'état S_ACC.
    //   écriture : ACTIVE -> ACTIVE >= max(tRC, tRAS + tRP, (tRCD + tWR + tRP))
    //   lecture  : idem avec (tRCD + 1 + tRP), mais jamais avant l'échantillonnage de la donnée
    localparam integer MAXA  = (T_RC > T_RAS + T_RP) ? T_RC : (T_RAS + T_RP);
    localparam integer ENDW0 = T_RCD + TWR_CLK + T_RP;
    localparam integer ENDR0 = T_RCD + 1 + T_RP;
    localparam integer ENDW1 = (MAXA > ENDW0) ? MAXA : ENDW0;
    localparam integer ENDR1 = (MAXA > ENDR0) ? MAXA : ENDR0;
    localparam integer T_END_W = ENDW1 - 1;
    localparam integer T_END_R = ENDR1 - 1;
    // ligne : READ aux fronts T_RCD … T_RCD + 3, données aux fronts T_LN0 … T_LN0 + 3
    localparam integer T_LN0   = T_RCD + RD_S;
    localparam integer ENDL0   = T_RCD + 3 + 1 + T_RP;
    localparam integer ENDL1   = (MAXA > ENDL0) ? MAXA : ENDL0;
    localparam integer T_END_L = (ENDL1 - 1 > T_LN0 + 3) ? ENDL1 - 1 : T_LN0 + 3;
    wire [15:0] ln_k = cnt - T_RCD;   // n° du READ de la ligne (0 à 3) ; sert aussi, 2 bits du bas, au n° de la donnée
    wire [15:0] ln_d = cnt - T_LN0;

    // Attente générique après une commande émise à ce front : la commande suivante part N fronts plus tard.
    //   N <= 1 : tout de suite (état suivant) ; N >= 2 : S_WAIT pendant N - 2 fronts.
    task go_after;
        input [3:0]  next;
        input [15:0] n;
        begin
            if (n <= 1) st <= next;
            else begin st <= S_WAIT; wnext <= next; wcnt <= n - 16'd2; end
        end
    endtask

    task put_cmd;
        input [2:0] c;
        begin sd_cs_n <= 1'b0; sd_ras_n <= c[2]; sd_cas_n <= c[1]; sd_we_n <= c[0]; end
    endtask

    wire [1:0] bank = p_addr[10:9];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= S_INIT; wnext <= S_IDLE; cnt <= 16'd0; wcnt <= 16'd0; irefs <= 4'd0;
            ref_acc <= 16'd0; pending <= 1'b0; p_we <= 1'b0; p_addr <= 22'd0; p_wdata <= 16'd0;
            busy <= 1'b0; rdata <= 16'd0; init_done <= 1'b0;
            sd_cs_n <= 1'b0; sd_ras_n <= 1'b1; sd_cas_n <= 1'b1; sd_we_n <= 1'b1;
            sd_addr <= 11'd0; sd_ba <= 2'd0; sd_dqm <= 4'hF; sd_dq_o <= 32'd0; sd_dq_oe <= 1'b0;
            p_ln <= 1'b0; ln_we <= 1'b0; ln_n <= 2'd0; ln_fin <= 1'b0;
        end else begin
            ln_we <= 1'b0; ln_fin <= 1'b0;
            // ---- valeurs par défaut de chaque cycle : NOP, bus de données relâché ----
            put_cmd(CMD_NOP);
            sd_dq_oe <= 1'b0;
            if (init_done) sd_dqm <= 4'h0;

            // ---- mémorisation d'une requête (valable à tout moment, même pendant l'initialisation) ----
            if (req && !busy) begin
                pending <= 1'b1; busy <= 1'b1;
                p_we <= req_we; p_addr <= req_addr; p_wdata <= req_wdata; p_ln <= ln_dem;
            end

            // ---- compteur de rafraîchissement : ne tourne qu'après l'initialisation ----
            //  (un rafraîchissement émis en S_IDLE le diminue de REF_CYC : voir plus bas)
            if (init_done && ref_acc != 16'hFFFF) ref_acc <= ref_acc + 16'd1;

            case (st)
                // ============ Initialisation ============
                S_INIT: begin
                    sd_dqm <= 4'hF;
                    if (cnt >= INIT_CYC) begin cnt <= 16'd0; st <= S_PALL; end
                    else cnt <= cnt + 16'd1;
                end
                S_PALL: begin                                    // PRECHARGE ALL : A10 = 1
                    put_cmd(CMD_PRE); sd_addr <= 11'h400; sd_dqm <= 4'hF;
                    irefs <= 4'd0;
                    go_after(S_IREF, T_RP);
                end
                S_IREF: begin
                    sd_dqm <= 4'hF;
                    put_cmd(CMD_REF);
                    irefs <= irefs + 4'd1;
                    go_after((irefs + 4'd1 >= INIT_REFS) ? S_MRS : S_IREF, T_RC);
                end
                S_MRS: begin
                    put_cmd(CMD_MRS); sd_addr <= MODE_REG; sd_ba <= 2'b00; sd_dqm <= 4'hF;
                    go_after(S_IDLE, TMRD_CLK);
                    init_done <= 1'b1;                           // vrai dès le front qui émet MRS ; les commandes
                end                                              // suivantes attendent tMRD (go_after)

                // ============ Repos ============
                S_IDLE: begin
                    if (ref_due) begin
                        put_cmd(CMD_REF);
                        ref_acc <= ref_acc - REF_CYC + 16'd1;    // +1 : ce front compte aussi
                        go_after(S_IDLE, T_RC);
                    end else if (pending) begin
                        put_cmd(CMD_ACT); sd_addr <= p_addr[21:11]; sd_ba <= bank;
                        cnt <= 16'd1; st <= S_ACC;
                    end
                end

                // ============ Accès : cnt = nombre de fronts écoulés depuis l'ACTIVE ============
                S_ACC: if ((LIGNE != 0) && p_ln) begin
                    cnt <= cnt + 16'd1;
                    if (cnt >= T_RCD && cnt <= T_RCD + 3) begin              // 4 READ de suite ; A10 = 1 (précharge) avec le dernier
                        put_cmd(CMD_READ); sd_dqm <= 4'h0; sd_ba <= bank;
                        sd_addr <= {(ln_k[1:0] == 2'd3), 2'b00, p_addr[8:3], p_addr[2:1] + ln_k[1:0]};
                    end
                    if (cnt >= T_LN0 && cnt <= T_LN0 + 3) begin              // 4 données de suite
                        ln_we <= 1'b1; ln_n <= p_addr[2:1] + ln_d[1:0]; ln_fin <= (ln_d[1:0] == 2'd3);
                    end
                    if (cnt >= T_END_L) begin busy <= 1'b0; pending <= 1'b0; st <= S_IDLE; end
                end else begin
                    cnt <= cnt + 16'd1;
                    // commande READ ou WRITE avec auto-précharge (A10 = 1), colonne = p_addr[8:1]
                    if (cnt == T_RCD) begin
                        sd_addr <= {3'b100, p_addr[8:1]}; sd_ba <= bank;
                        if (p_we) begin
                            put_cmd(CMD_WRITE);
                            sd_dq_o  <= {p_wdata, p_wdata};
                            sd_dq_oe <= 1'b1;
                            sd_dqm   <= p_addr[0] ? 4'b0011 : 4'b1100;   // 1 = octet masqué
                        end else begin
                            put_cmd(CMD_READ);
                            sd_dqm <= 4'h0;
                        end
                    end
                    // échantillonnage de la donnée lue
                    if (!p_we && cnt == T_RCD + RD_S + rd_extra)
                        rdata <= p_addr[0] ? sd_dq_i[31:16] : sd_dq_i[15:0];
                    // fin de l'accès
                    if (p_we ? (cnt >= T_END_W) : (cnt >= T_END_R && cnt >= T_RCD + RD_S + rd_extra)) begin
                        busy <= 1'b0; pending <= 1'b0; st <= S_IDLE;
                    end
                end

                // ============ Attente ============
                S_WAIT: begin
                    if (wcnt == 16'd0) st <= wnext;
                    else wcnt <= wcnt - 16'd1;
                end
                default: st <= S_IDLE;
            endcase
        end
    end

    // Donnée d'une ligne : prise à chaque cycle, ln_we dit laquelle est bonne (pas de reset, pas de validation : chemin court).
    // Prise sur le front DESCENDANT (2,5 T après le READ, dans la fenêtre de la puce), puis recopiée au front montant
    // suivant : ln_data et ln_we restent alignés comme avant (voir l'en-tête : avant le 22/12/2026, ln_data <= sd_dq_i au
    // front montant, 3 T après le READ, lisait la donnée du READ suivant sur la carte).
    reg [31:0] ln_dn;
    always @(negedge clk) ln_dn <= sd_dq_i;
    always @(posedge clk) ln_data <= ln_dn;
endmodule


// =============================================================================
// 10b bis. Cache d'instructions pour le code en SDRAM (Irchystem, rapport 03 §3)
// =============================================================================
//  Sert les instructions dont l'adresse est dans 0xC000–0xDFFF (fenêtre 1, banque BANK1). N'existe qu'avec CPU_RAPIDE = 1.
//  2 048 mots (2 BSRAM de 1 024 × 16 : mots pairs, mots impairs), 256 lignes de 8 mots, correspondance directe.
//
//  Adresse réelle en SDRAM (22 bits) = { BANK1[8:0], PC[12:0] } :
//      [21:11] étiquette (11 bits) | [10:3] ligne (256) | [2:0] mot
//  L'étiquette contient la banque : changer BANK1 ne vide rien, le code d'une autre banque a une autre étiquette.
//  Les étiquettes et le bit « valable » sont en mémoire répartie (RAM16, 256 × 12) : lecture asynchrone, aucune BSRAM.
//
//    cycle t   : le cœur présente i_addr ; les 2 BSRAM la lisent à la fin du cycle, f_a et sel la mémorisent
//    cycle t+1 : étiquette lue et comparée → ready = 1 (trouvé : aucun cycle de plus), ou ln_req = 1 (absent)
//  Absent : la ligne entière est demandée au contrôleur (im1r_sdram, req_ln), le groupe du mot voulu en premier. Le
//  cœur redemande la même adresse pendant ce temps ; à la dernière écriture, l'étiquette devient valable et le mot
//  voulu, écrit 3 cycles plus tôt, est déjà relu : le cœur repart 10 cycles après la demande si la SDRAM est libre.
//
//  Écriture du CPU en SDRAM (ecr = 1, le cycle de d_we) : si la ligne visée est dans le cache, elle est oubliée à la fin de
//  ce cycle. La comparaison se fait sur une COPIE des étiquettes (etq2, écrite en même temps que etq) : la lecture des
//  instructions n'attend pas, un SW reste à 1 cycle même quand le code est en SDRAM. L'instruction lue pendant ce cycle
//  peut encore être l'ancienne (1re après le SW) ; dès la 2e, la ligne est relue, et le remplissage attend que
//  l'écriture soit arrivée dans la SDRAM (arbitre de im1r_core). Aucune précaution dans le programme.
//  Pas d'écriture du CPU pendant un remplissage : le cœur est arrêté sur l'instruction absente (ou finit un LW).
//  Après le reset : 256 cycles pour effacer les bits « valable » ; une demande faite pendant ce temps attend.
module im1r_icache (
    input  wire        clk,
    input  wire        rst_n,
    // ---- côté cœur ----
    input  wire [15:0] i_addr,        // adresse demandée (celle de im1r_cpu_rapide)
    input  wire [8:0]  bank1,
    output reg         sel,           // l'adresse du cycle précédent est dans la fenêtre : prendre q
    output wire [15:0] q,
    output wire        ready,         // i_ready du cœur (1 si l'adresse n'est pas dans la fenêtre)
    // ---- écriture du CPU en SDRAM ----
    input  wire        ecr,
    input  wire [21:0] ecr_addr,
    // ---- remplissage ----
    output wire        ln_req,        // ligne absente : demande (tenue jusqu'à ln_ok)
    output wire [21:0] ln_addr,
    input  wire        ln_ok,         // le contrôleur prend la demande dans ce cycle
    input  wire        ln_we,
    input  wire [1:0]  ln_n,
    input  wire [31:0] ln_data,
    input  wire        ln_fin
);
    // ---- instructions : 2 BSRAM, écrites par le contrôleur, lues par le cœur ----
    reg [15:0] mem_p [0:1023] /* synthesis syn_ramstyle = "block_ram" */;   // mots d'adresse paire
    reg [15:0] mem_i [0:1023] /* synthesis syn_ramstyle = "block_ram" */;   // mots d'adresse impaire
    reg [11:0] etq   [0:255]  /* synthesis syn_ramstyle = "distributed_ram" */;   // {valable, étiquette[10:0]}
    reg [11:0] etq2  [0:255]  /* synthesis syn_ramstyle = "distributed_ram" */;   // la même chose, lue pour l'oubli
`ifdef IM1_SIM
    integer i;
    initial for (i = 0; i < 1024; i = i + 1) begin mem_p[i] = 16'h0000; mem_i[i] = 16'h0000; end
`endif
    reg [15:0] q_p, q_i;
    reg [12:0] f_a;                   // adresse demandée au cycle précédent
    reg [18:0] r_l;                   // ligne en cours de remplissage {étiquette, n° de ligne}
    reg        remp;                  // remplissage en cours
    reg        vide;                  // effacement après le reset
    reg [7:0]  v_n;

    // Comme pour la RAM (voir im1r_core, « écriture fantôme ») : la validation, le n° de groupe et la donnée passent par des
    // bascules sur le front DESCENDANT ; rien ne bouge autour du front montant où la BSRAM écrit. Même cycle d'écriture.
    reg        we_n;
    reg [1:0]  n_n;
    reg [31:0] d_n;
    always @(negedge clk or negedge rst_n)
        if (!rst_n) we_n <= 1'b0; else we_n <= ln_we;
    always @(negedge clk) begin n_n <= ln_n; d_n <= ln_data; end

    always @(posedge clk) begin
        if (we_n) begin mem_p[{r_l[7:0], n_n}] <= d_n[15:0]; mem_i[{r_l[7:0], n_n}] <= d_n[31:16]; end
        q_p <= mem_p[i_addr[10:1]];
        q_i <= mem_i[i_addr[10:1]];
        f_a <= i_addr[12:0];
    end
    assign q = f_a[0] ? q_i : q_p;

    // ---- étiquettes : etq pour l'instruction, etq2 pour l'écriture du CPU (deux lectures asynchrones dans le même cycle) ----
    wire [18:0] c_l   = {bank1, f_a[12:3]};
    wire [11:0] c_e   = etq[c_l[7:0]];
    wire        egal  = c_e[11] & (c_e[10:0] == c_l[18:8]);
    wire [18:0] w_l   = ecr_addr[21:3];
    wire [11:0] w_e   = etq2[w_l[7:0]];
    wire        w_egal = w_e[11] & (w_e[10:0] == w_l[18:8]);
    assign ready   = ~sel | (egal & ~vide);
    assign ln_req  = sel & ~egal & ~vide & ~remp;
    assign ln_addr = {bank1, f_a};

    wire        e_we = vide | ln_fin | (ecr & w_egal);
    wire [7:0]  e_n  = vide ? v_n : ln_fin ? r_l[7:0] : w_l[7:0];
    wire [11:0] e_v  = (ln_fin & ~vide) ? {1'b1, r_l[18:8]} : 12'd0;
    always @(posedge clk) if (e_we) begin etq[e_n] <= e_v; etq2[e_n] <= e_v; end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sel <= 1'b0; remp <= 1'b0; vide <= 1'b1; v_n <= 8'd0; r_l <= 19'd0;
        end else begin
            sel <= (i_addr[15:13] == 3'b110);
            if (vide) begin v_n <= v_n + 8'd1; if (v_n == 8'hFF) vide <= 1'b0; end
            if (ln_ok) begin remp <= 1'b1; r_l <= {bank1, f_a[12:3]}; end
            else if (ln_fin) remp <= 1'b0;
        end
    end
endmodule


// =============================================================================
// 10b ter. Cache de données pour la SDRAM (Irchystem, rapport 03 v1.1 §3 « Cache de données »)
// =============================================================================
//  LW, LWX, SW, SWX dans 0xA000–0xDFFF (fenêtres BANK0 et BANK1). N'existe qu'avec CPU_RAPIDE = 1 (et CACHE_DONNEES = 1).
//  1 024 mots dans 1 BSRAM (1 024 × 16, deux ports), 128 lignes de 8 mots, correspondance directe.
//  Adresse réelle en SDRAM (22 bits) = { BANKn[8:0], d_addr[12:0] } :
//      [21:10] étiquette (12 bits) | [9:3] ligne (128) | [2:0] mot
//  La même adresse réelle vue par les deux fenêtres est la même case du cache ; changer de banque ne vide rien.
//  Étiquettes et bit « valable » en mémoire répartie (RAM16, 128 × 13) : lecture asynchrone, aucune BSRAM.
//
//  Lecture (d_re, cycle MEM du LW) : l'étiquette est comparée dans ce cycle. Trouvée : ready = 1, la BSRAM lit le mot à la
//  fin du cycle, il sort au cycle suivant (RANGE) : 3 cycles comme en RAM. Absente : ready = 0, la ligne entière est demandée
//  (même lecture de 8 mots que pour les instructions, groupe du mot voulu en premier) ; quand l'étiquette devient valable, la
//  comparaison réussit et le LW finit comme ci-dessus (d_addr ne bouge pas pendant l'attente).
//  Écriture (d_we) : si la ligne est présente, le mot y est écrit à la fin du cycle (l'écriture en SDRAM est faite à part, par
//  l'arbitre de im1r_core). Une écriture ne remplit jamais le cache.
//  Écritures dans la BSRAM : validation, adresse et donnée passent par des bascules sur le front DESCENDANT (comme la RAM,
//  voir « écriture fantôme » dans im1r_core). Le remplissage écrit 2 mots par cycle : port A le mot pair, port B l'impair.
//  Après le reset : 128 cycles pour effacer les bits « valable » ; une lecture faite pendant ce temps attend.
module im1r_dcache (
    input  wire        clk,
    input  wire        rst_n,
    // ---- côté cœur ----
    input  wire        sel,           // d_addr est dans 0xA000–0xDFFF
    input  wire [21:0] addr,          // adresse réelle en SDRAM de d_addr
    input  wire        re,            // d_re : impulsion du LW (cycle MEM)
    input  wire        we,            // d_we : impulsion du SW
    input  wire [15:0] wdata,
    output wire        ready,         // 0 = la lecture attend sa ligne
    output wire [15:0] q,             // mot lu, au cycle qui suit le dernier cycle d'attente
    // ---- remplissage ----
    output wire        ln_req,        // ligne absente : demande (tenue jusqu'à ln_ok)
    output wire [21:0] ln_addr,
    input  wire        ln_ok,
    input  wire        ln_we,         // déjà réservés au cache de données par l'arbitre
    input  wire [1:0]  ln_n,
    input  wire [31:0] ln_data,
    input  wire        ln_fin
);
    reg [15:0] mem [0:1023] /* synthesis syn_ramstyle = "block_ram" */;
    reg [12:0] etq [0:127]  /* synthesis syn_ramstyle = "distributed_ram" */;   // {valable, étiquette[11:0]}
`ifdef IM1_SIM
    integer i;
    initial for (i = 0; i < 1024; i = i + 1) mem[i] = 16'h0000;
`endif
    reg        att;                   // un LW attend sa ligne
    reg        remp;                  // remplissage en cours
    reg        vide;                  // effacement après le reset
    reg [6:0]  v_n;
    reg [18:0] r_l;                   // ligne en cours de remplissage {étiquette, n° de ligne}

    wire [12:0] e    = etq[addr[9:3]];
    wire        egal = e[12] & (e[11:0] == addr[21:10]) & ~vide;
    wire        lit  = (re & sel) | att;
    assign ready   = ~(lit & ~egal);
    assign ln_req  = lit & ~egal & ~remp & ~vide;
    assign ln_addr = addr;

    // ---- données : bascules sur le front descendant, puis BSRAM ----
    wire       maj = we & sel & egal;                 // SW dans une ligne présente : mise à jour du mot
    reg        wa_n, wb_n;
    reg [9:0]  aa_n, ab_n;
    reg [15:0] da_n, db_n;
    always @(negedge clk or negedge rst_n)
        if (!rst_n) begin wa_n <= 1'b0; wb_n <= 1'b0; end
        else begin wa_n <= ln_we | maj; wb_n <= ln_we; end
    always @(negedge clk) begin
        aa_n <= ln_we ? {r_l[6:0], ln_n, 1'b0} : addr[9:0];
        da_n <= ln_we ? ln_data[15:0] : wdata;
        ab_n <= {r_l[6:0], ln_n, 1'b1};
        db_n <= ln_data[31:16];
    end
    reg [15:0] qa, qb;
    always @(posedge clk) if (wa_n) mem[aa_n] <= da_n; else qa <= mem[aa_n];   // port A : CPU (lecture, mise à jour), mots pairs
    always @(posedge clk) if (wb_n) mem[ab_n] <= db_n; else qb <= mem[ab_n];   // port B : mots impairs du remplissage
    assign q = qa;

    // ---- étiquettes ----
    wire       t_we = vide | ln_fin;
    wire [6:0] t_n  = vide ? v_n : r_l[6:0];
    always @(posedge clk) if (t_we) etq[t_n] <= vide ? 13'd0 : {1'b1, r_l[18:7]};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            att <= 1'b0; remp <= 1'b0; vide <= 1'b1; v_n <= 7'd0; r_l <= 19'd0;
        end else begin
            att <= lit & ~egal;
            if (vide) begin v_n <= v_n + 7'd1; if (v_n == 7'h7F) vide <= 1'b0; end
            if (ln_ok) begin remp <= 1'b1; r_l <= addr[21:3]; end
            else if (ln_fin) remp <= 1'b0;
        end
    end
endmodule


// =============================================================================
// 10c. Pont de bus vers les cartes filles (rapport 15) : côté carte CPU, maître du bus partagé 8 bits
// =============================================================================
//  Une lecture ou une écriture d'un registre « distant » (0xF0xx, voir REMOTE_MASK dans im1r_core) devient
//  une transaction sur le bus : le CPU attend (d_ready = 0) jusqu'à la réponse de la carte.
//
//    écriture : REQ = 1 pendant 3 cycles, AD = adresse, octet haut, octet bas ; la carte répond ACK (2 cycles)
//    lecture  : REQ = 1 pendant 1 cycle, AD = adresse ; silence ; la carte conduit AD = octet haut (2 cycles)
//               puis octet bas (2 cycles), avec ACK = 1 pendant ces 4 cycles
//
//  Contrat avec le CPU (rapport 08 §3.2) : la demande est l'impulsion d'un cycle start_rd / start_wr ;
//  stall vaut 1 dans CE cycle (combinatoire) puis tant que la transaction n'est pas finie ; rdata est
//  valide le cycle qui suit le dernier cycle de stall.
//
//  Sécurités : carte pas prête (RDY_N = 1) → réponse 0xFFFF tout de suite, rien sur le bus ;
//  pas d'ACK au bout de TIMEOUT cycles → 0xFFFF et stat[1] = 1 (le CPU ne reste jamais bloqué).
//  Chaque accès est fait UNE fois (pas de nouvel essai) : certaines lectures ont un effet (FIFO clavier).
//
//  RX_NEG = 1 : ACK et AD sont échantillonnés sur le front DESCENDANT de clk, puis recopiés sur le front
//  montant. La carte fille travaille sur l'horloge inversée et ses réponses arrivent environ une
//  demi-période après le front montant : le front descendant suivant les prend au milieu (§6, banc tb_link).
//
//  Partage du bus avec la carte graphique (rapport 16 §5.2) : bus_free = 0 quand le pont de la carte
//  graphique (im1r_gbridge) occupe le bus. Aucun NOUVEAU paquet ne part alors : la demande reste mémorisée
//  (pend) et le CPU attend comme d'habitude ; un paquet déjà commencé va toujours au bout.
//  on_bus = 1 tant qu'un paquet de la carte E/S occupe le bus (envoi, attente de l'ACK, réponse, silence
//  qui suit) : le pont graphique ne démarre rien pendant ce temps.
//  Avec bus_free = 1 en permanence, le pont se comporte EXACTEMENT comme avant (cycle pour cycle).
module im1r_bridge #(
    parameter RX_NEG  = 1,
    parameter TIMEOUT = 1023
) (
    input  wire        clk,
    input  wire        rst_n,
    // ---- côté CPU ----
    input  wire        start_rd,          // impulsion : LW vers un registre distant
    input  wire        start_wr,          // impulsion : SW vers un registre distant
    input  wire [7:0]  addr,              // octet bas de l'adresse (0xF0xx)
    input  wire [15:0] wdata,
    output wire        stall,             // 1 = le CPU doit attendre (entre dans d_ready)
    output reg  [15:0] rdata,
    output reg         rfail,             // 1 = la dernière lecture n'a PAS abouti (carte absente ou délai dépassé) : rdata vaut 0xFFFF
    output wire [1:0]  stat,              // [0] carte prête, [1] un accès a dépassé le délai (collant)
    input  wire        stat_clr,          // lecture de LINK_STAT : remet stat[1] à 0
    // ---- partage du bus avec la carte graphique (rapport 16) ----
    input  wire        bus_free,          // 1 = la carte graphique n'occupe pas le bus : un paquet peut partir
    output wire        on_bus,            // 1 = un paquet de la carte E/S occupe le bus
    // ---- côté bus ----
    output reg         req_o,
    output reg         we_o,
    output reg  [7:0]  ad_o,
    output reg         ad_oe,
    input  wire [7:0]  ad_i,
    input  wire        ack_i,
    input  wire        rdy_n_i
);
    localparam [2:0] S_IDLE = 3'd0, S_SEND = 3'd1, S_WAIT = 3'd2, S_RX = 3'd3, S_GAP = 3'd4;

    // ---- entrées venues de l'autre carte ----
    reg       ack_r;
    reg [7:0] ad_r;
    generate if (RX_NEG) begin : g_neg
        reg       ack_n;
        reg [7:0] ad_n;
        always @(negedge clk) begin ack_n <= ack_i; ad_n <= ad_i; end
        always @(posedge clk) begin ack_r <= ack_n; ad_r <= ad_n; end
    end else begin : g_pos
        always @(posedge clk) begin ack_r <= ack_i; ad_r <= ad_i; end
    end endgenerate

    // RDY_N peut changer à tout moment (carte qui démarre) : 2 bascules de synchronisation
    reg [1:0] rdy_s;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) rdy_s <= 2'b00; else rdy_s <= {rdy_s[0], ~rdy_n_i};
    wire ready = rdy_s[1];

    // ---- machine à états ----
    reg [2:0]  st;
    reg        busy;                      // une demande du CPU est en cours ou en attente
    reg        pend, p_we;                // demande mémorisée, pas encore partie sur le bus
    reg [7:0]  p_addr;
    reg [15:0] p_wdata;
    reg        cur_we;
    reg [1:0]  nb;                        // octets encore à envoyer après celui qui est sur le bus
    reg [15:0] wbuf;
    reg [10:0] tmo;
    reg        rxc;
    reg        tmo_flag;

    wire new_req = start_rd | start_wr;
    assign stall  = new_req | busy;
    assign stat   = {tmo_flag, ready};
    assign on_bus = (st != S_IDLE);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= S_IDLE; busy <= 1'b0; pend <= 1'b0; p_we <= 1'b0; p_addr <= 8'd0; p_wdata <= 16'd0;
            cur_we <= 1'b0; nb <= 2'd0; wbuf <= 16'd0; tmo <= 11'd0; rxc <= 1'b0; tmo_flag <= 1'b0;
            rdata <= 16'hFFFF; rfail <= 1'b0;
            req_o <= 1'b0; we_o <= 1'b0; ad_o <= 8'd0; ad_oe <= 1'b0;
        end else begin
            if (stat_clr) tmo_flag <= 1'b0;

            // 1. nouvelle demande du CPU : mémorisée (elle part dès que le bus est libre)
            if (new_req) begin
                if (!ready) begin rdata <= 16'hFFFF; rfail <= 1'b1; end   // carte absente : réponse immédiate
                else begin pend <= 1'b1; busy <= 1'b1; p_we <= start_wr; p_addr <= addr; p_wdata <= wdata; end
            end

            // 2. le bus
            case (st)
                S_IDLE: if (pend) begin
                    if (!ready) begin                                   // la carte vient de disparaître
                        pend <= 1'b0; rdata <= 16'hFFFF; rfail <= 1'b1; busy <= 1'b0;
                    end else if (bus_free) begin                        // bus libre : le paquet part
                        pend <= 1'b0;
                        req_o <= 1'b1; we_o <= p_we; ad_o <= p_addr; ad_oe <= 1'b1;
                        cur_we <= p_we; wbuf <= p_wdata; nb <= p_we ? 2'd2 : 2'd0;
                        st <= S_SEND;
                    end                                                 // sinon : la carte graphique a le bus, on attend
                end
                S_SEND: begin                                   // un octet par cycle, REQ maintenu
                    if (nb == 2'd2)      begin ad_o <= wbuf[15:8]; nb <= 2'd1; end
                    else if (nb == 2'd1) begin ad_o <= wbuf[7:0];  nb <= 2'd0; end
                    else begin                                  // le dernier octet vient de passer : on lâche le bus
                        req_o <= 1'b0; we_o <= 1'b0; ad_oe <= 1'b0; ad_o <= 8'd0;
                        tmo <= 11'd0; st <= S_WAIT;
                    end
                end
                S_WAIT: begin
                    if (ack_r) begin
                        if (cur_we) begin busy <= 1'b0; st <= S_GAP; end          // écriture faite
                        else begin rdata[15:8] <= ad_r; rxc <= 1'b0; st <= S_RX; end   // octet haut : même cycle que l'ACK
                    end else if (tmo == TIMEOUT) begin
                        rdata <= 16'hFFFF; rfail <= 1'b1; tmo_flag <= 1'b1; busy <= 1'b0; st <= S_GAP;
                    end else tmo <= tmo + 11'd1;
                end
                S_RX: begin                                     // octet bas : 2 cycles après l'octet haut
                    if (!rxc) rxc <= 1'b1;
                    else begin rdata[7:0] <= ad_r; rfail <= 1'b0; busy <= 1'b0; st <= S_GAP; end
                end
                S_GAP: if (!ack_r) st <= S_IDLE;                // la carte a lâché le bus ; S_IDLE ajoute 1 cycle de silence
                default: st <= S_IDLE;
            endcase
        end
    end
endmodule


// =============================================================================
// 10d. Pont de bus vers la CARTE GRAPHIQUE (rapport 16 §5) : même bus partagé, avec son propre fil REQ_GFX
// =============================================================================
//  Paquets (rapport 16 §5.1) : 2 octets d'adresse, parce que la carte graphique reçoit des adresses de VRAM,
//  de fenêtre et de registres.
//    écriture : REQ = 1 pendant 4 cycles, AD = A[15:8], A[7:0], D[15:8], D[7:0] ; la carte répond ACK (2 cycles)
//               quand elle a ACCEPTÉ l'écriture (elle peut le retarder si sa FIFO de commandes est pleine)
//    lecture  : REQ = 1 pendant 2 cycles, AD = A[15:8], A[7:0] ; silence ; la carte conduit AD = D[15:8] (2 cycles)
//               puis D[7:0] (2 cycles), avec ACK = 1 pendant ces 4 cycles
//  Les réponses sont prises EXACTEMENT comme dans im1r_bridge (RX_NEG, octet haut avec le 1er ACK vu,
//  octet bas 2 cycles plus tard).
//
//  Côté CPU (rapport 16 §5.2) :
//    - écritures POSTÉES : rangées dans une FIFO de FIFO_D écritures {adresse, donnée} faite de bascules ; le CPU
//      n'attend pas (stall = 0), sauf si la FIFO est pleine. Une écriture reste dans la FIFO jusqu'à son ACK (ou
//      jusqu'au délai dépassé) : avec FIFO_D = 8, il y a au plus 8 écritures en route et la 9e attend une place ;
//    - lectures BLOQUANTES et ORDONNÉES : une lecture ne part que quand la FIFO est vide, elle voit donc l'effet
//      des écritures d'avant ; stall = 1 du cycle de la demande jusqu'à la réponse ; rdata est valide le cycle
//      qui suit le dernier cycle de stall (même contrat que im1r_bridge et la SDRAM, rapport 08 §3.2) ;
//    - délai maximum : GTIMEOUT cycles entre la fin de l'envoi et l'ACK, pour CHAQUE paquet. Au-delà : écriture
//      perdue, ou lecture = 0x0000 avec rfail = 1 ; stat[1] = 1 (collant, remis à 0 par stat_clr) ; et la carte
//      est jugée en panne : les écritures qui attendaient dans la FIFO sont JETÉES (rapport 16 §5.2), pour qu'un
//      accès du CPU n'attende jamais plus d'un délai de plus (la carte répond toujours en moins de 768 cycles) ;
//    - carte absente (rdy_n_i = 1, tirage vers le haut) : les écritures sont jetées sans attente (et celles qui
//      attendaient dans la FIFO aussi), une lecture rend 0x0000 au cycle suivant avec rfail = 1. Jamais 0xFFFF :
//      un programme qui attend « FIFO de commandes non pleine » ou « moteur libre » ne se bloque pas.
//  Partage du bus avec im1r_bridge (carte E/S) : un paquet ne démarre que si bus_free = 1 (la carte E/S n'occupe pas
//  le bus et ne demande rien ce cycle-ci) ; on_bus = 1 du début d'un paquet jusqu'au retour au repos (silence
//  compris). Quand les deux ponts attendent, la carte E/S passe donc d'abord : le CPU est bloqué sur elle, alors
//  que les écritures postées ne bloquent personne.
//  Comme im1r_bridge : au moins 1 cycle de silence entre deux paquets, pas de nouveau paquet avant la chute de
//  l'ACK + 1 cycle (rapport 15 §6.3), chaque accès fait UNE fois, sans nouvel essai.
//  Contrat avec le CPU : start_rd / start_wr n'arrivent jamais pendant que stall = 1 (le CPU attend).
module im1r_gbridge #(
    parameter RX_NEG   = 1,
    parameter GTIMEOUT = 1023,            // cycles (40 µs à 25,2 MHz, comme la carte E/S) ; au plus 131 071 (compteur de 17 bits)
    parameter FIFO_D   = 8                // écritures postées en route au plus (2 à 16)
) (
    input  wire        clk,
    input  wire        rst_n,
    // ---- côté CPU (domaine clk_pix) ----
    input  wire        start_rd,          // impulsion : LW vers la carte graphique
    input  wire        start_wr,          // impulsion : SW vers la carte graphique (ou écriture miroir)
    input  wire [15:0] addr,              // adresse complète
    input  wire [15:0] wdata,
    output wire        stall,             // 1 = le CPU doit attendre (entre dans d_ready)
    output reg  [15:0] rdata,
    output reg         rfail,             // 1 = la dernière lecture n'a PAS abouti (carte absente ou délai dépassé) : rdata vaut 0x0000
    output wire [1:0]  stat,              // [0] carte prête, [1] un paquet a dépassé le délai (collant)
    input  wire        stat_clr,          // lecture de LINK_STAT : remet stat[1] à 0
    // ---- partage du bus ----
    input  wire        bus_free,          // 1 = la carte E/S n'occupe pas le bus et ne démarre pas ce cycle-ci
    output wire        on_bus,            // 1 = un paquet graphique occupe le bus
    // ---- broches ----
    output reg         req_o,
    output reg         we_o,
    output reg  [7:0]  ad_o,
    output reg         ad_oe,
    input  wire [7:0]  ad_i,
    input  wire        ack_i,
    input  wire        rdy_n_i
);
    localparam [2:0] S_IDLE = 3'd0, S_SEND = 3'd1, S_WAIT = 3'd2, S_RX = 3'd3, S_GAP = 3'd4;
    localparam integer PW = (FIFO_D <= 2) ? 1 : (FIFO_D <= 4) ? 2 : (FIFO_D <= 8) ? 3 : 4;   // bits d'un pointeur

    // ---- entrées venues de la carte graphique : exactement comme im1r_bridge ----
    reg       ack_r;
    reg [7:0] ad_r;
    generate if (RX_NEG) begin : g_neg
        reg       ack_n;
        reg [7:0] ad_n;
        always @(negedge clk) begin ack_n <= ack_i; ad_n <= ad_i; end
        always @(posedge clk) begin ack_r <= ack_n; ad_r <= ad_n; end
    end else begin : g_pos
        always @(posedge clk) begin ack_r <= ack_i; ad_r <= ad_i; end
    end endgenerate

    // RDY_N peut changer à tout moment (carte qui démarre) : 2 bascules de synchronisation
    reg [1:0] rdy_s;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) rdy_s <= 2'b00; else rdy_s <= {rdy_s[0], ~rdy_n_i};
    wire ready = rdy_s[1];

    // ---- FIFO des écritures postées : {adresse, donnée}, en bascules (la BSRAM de la carte CPU est presque pleine) ----
    reg  [31:0]   fifo [0:FIFO_D-1] /* synthesis syn_ramstyle = "registers" */;
    reg  [PW-1:0] f_wp, f_rp;             // pointeurs d'écriture et de lecture
    reg  [PW:0]   f_n;                    // nombre d'écritures dans la FIFO (celle qui est sur le bus comprise)
    wire          f_full  = (f_n == FIFO_D);
    wire          f_empty = (f_n == 0);
    wire [31:0]   f_head  = fifo[f_rp];   // la plus ancienne : la prochaine à partir (ou celle qui est en route)

    // ---- demandes du CPU ----
    reg        pw_pend;                   // écriture arrivée FIFO pleine : le CPU attend qu'une place se libère
    reg [15:0] pw_addr, pw_data;
    reg        rd_busy;                   // une lecture est en cours (de la demande à la réponse) : le CPU attend
    reg        rd_pend;                   // cette lecture n'est pas encore partie sur le bus
    reg [15:0] rd_addr;

    // ---- le bus ----
    reg [2:0]  st;
    reg        cur_we;                    // le paquet en cours est une écriture
    reg [1:0]  nb;                        // octets encore à envoyer après celui qui est sur le bus
    reg [23:0] sbuf;                      // ces octets, le prochain en tête
    reg [16:0] tmo;
    reg        rxc;
    reg        tmo_flag;

    // une écriture entre dans la FIFO : la nouvelle (place libre) ou celle qui attendait
    wire push_new = start_wr & ready & ~f_full;
    wire push_pw  = pw_pend & ready & ~f_full;
    // l'écriture en tête de FIFO est finie : ACK reçu, ou délai dépassé (elle est perdue)
    wire pop      = (st == S_WAIT) & cur_we & (ack_r | (tmo == GTIMEOUT));
    // on jette les écritures qui attendent : carte absente (rien sur le bus), ou délai dépassé (carte en panne)
    wire tmo_hit  = (st == S_WAIT) & ~ack_r & (tmo == GTIMEOUT);
    wire flush    = ((st == S_IDLE) & ~ready) | tmo_hit;

    assign stall  = start_rd | rd_busy | pw_pend | (start_wr & ready & f_full);
    assign stat   = {tmo_flag, ready};
    assign on_bus = (st != S_IDLE);

    always @(posedge clk) begin           // la mémoire de la FIFO (pas de reset : f_n dit ce qui est valable)
        if (push_new)     fifo[f_wp] <= {addr, wdata};
        else if (push_pw) fifo[f_wp] <= {pw_addr, pw_data};
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            f_wp <= {PW{1'b0}}; f_rp <= {PW{1'b0}}; f_n <= {(PW+1){1'b0}};
            pw_pend <= 1'b0; pw_addr <= 16'd0; pw_data <= 16'd0;
            rd_busy <= 1'b0; rd_pend <= 1'b0; rd_addr <= 16'd0;
            st <= S_IDLE; cur_we <= 1'b0; nb <= 2'd0; sbuf <= 24'd0; tmo <= 17'd0; rxc <= 1'b0; tmo_flag <= 1'b0;
            rdata <= 16'h0000; rfail <= 1'b0;
            req_o <= 1'b0; we_o <= 1'b0; ad_o <= 8'd0; ad_oe <= 1'b0;
        end else begin
            if (stat_clr) tmo_flag <= 1'b0;

            // 1. demandes du CPU
            if (start_rd) begin
                if (!ready) begin rdata <= 16'h0000; rfail <= 1'b1; end   // carte absente : réponse au cycle suivant
                else begin rd_busy <= 1'b1; rd_pend <= 1'b1; rd_addr <= addr; end
            end
            if (start_wr & ready & f_full) begin                          // FIFO pleine : l'écriture attend ici
                pw_pend <= 1'b1; pw_addr <= addr; pw_data <= wdata;
            end
            if (push_pw | (pw_pend & ~ready)) pw_pend <= 1'b0;            // entrée dans la FIFO, ou jetée (carte absente)

            // 2. la FIFO : pointeurs et nombre d'écritures
            if (push_new | push_pw) f_wp <= (f_wp == FIFO_D - 1) ? {PW{1'b0}} : f_wp + 1'b1;
            if (pop)                f_rp <= (f_rp == FIFO_D - 1) ? {PW{1'b0}} : f_rp + 1'b1;
            if (flush) begin                                              // une écriture qui entre ce cycle-ci est gardée
                f_rp <= f_wp; f_n <= {{PW{1'b0}}, push_new | push_pw};    // (carte absente : ready = 0, rien n'entre)
            end else case ({push_new | push_pw, pop})
                2'b10:   f_n <= f_n + 1'b1;
                2'b01:   f_n <= f_n - 1'b1;
                default: ;
            endcase

            // 3. le bus
            case (st)
                S_IDLE: begin
                    if (!ready) begin                                     // carte absente : la lecture en attente rend 0
                        if (rd_pend) begin rd_pend <= 1'b0; rd_busy <= 1'b0; rdata <= 16'h0000; rfail <= 1'b1; end
                    end else if (bus_free) begin
                        if (!f_empty) begin                               // d'abord les écritures, dans l'ordre
                            req_o <= 1'b1; we_o <= 1'b1; ad_o <= f_head[31:24]; ad_oe <= 1'b1;
                            sbuf <= f_head[23:0]; nb <= 2'd3; cur_we <= 1'b1;
                            st <= S_SEND;
                        end else if (rd_pend) begin                       // puis la lecture (FIFO vide)
                            rd_pend <= 1'b0;
                            req_o <= 1'b1; we_o <= 1'b0; ad_o <= rd_addr[15:8]; ad_oe <= 1'b1;
                            sbuf <= {rd_addr[7:0], 16'h0000}; nb <= 2'd1; cur_we <= 1'b0;
                            st <= S_SEND;
                        end
                    end
                end
                S_SEND: begin                                             // un octet par cycle, REQ maintenu
                    if (nb != 2'd0) begin
                        ad_o <= sbuf[23:16]; sbuf <= {sbuf[15:0], 8'h00}; nb <= nb - 2'd1;
                    end else begin                                        // le dernier octet vient de passer : on lâche le bus
                        req_o <= 1'b0; we_o <= 1'b0; ad_oe <= 1'b0; ad_o <= 8'd0;
                        tmo <= 17'd0; st <= S_WAIT;
                    end
                end
                S_WAIT: begin
                    if (ack_r) begin
                        if (cur_we) st <= S_GAP;                                         // écriture acceptée (pop)
                        else begin rdata[15:8] <= ad_r; rxc <= 1'b0; st <= S_RX; end      // octet haut : même cycle que l'ACK
                    end else if (tmo == GTIMEOUT) begin                                  // délai dépassé
                        tmo_flag <= 1'b1; st <= S_GAP;                                   // (écriture : perdue, pop)
                        if (!cur_we) begin rdata <= 16'h0000; rfail <= 1'b1; rd_busy <= 1'b0; end
                    end else tmo <= tmo + 17'd1;
                end
                S_RX: begin                                               // octet bas : 2 cycles après l'octet haut
                    if (!rxc) rxc <= 1'b1;
                    else begin rdata[7:0] <= ad_r; rfail <= 1'b0; rd_busy <= 1'b0; st <= S_GAP; end
                end
                S_GAP: if (!ack_r) st <= S_IDLE;                          // la carte a lâché le bus ; S_IDLE ajoute 1 cycle de silence
                default: st <= S_IDLE;
            endcase
        end
    end
endmodule


// =============================================================================
// 11. Cœur du système : CPU + mémoires + bus + E/S + vidéo + USB + UART
// =============================================================================
//  Aucune primitive Gowin ici : ce module se simule directement avec Icarus.
//  Deux domaines d'horloge : clk_pix (25,2 MHz : CPU, mémoires, E/S, vidéo)
//  et clk_usb (12 MHz : hôte USB). Passage USB → CPU par poignée de main toggle.
//
//  Carte mémoire (rapport 03) :
//    0x0000–0x7FFF RAM (écriture interdite en 0x0000–0x0EFF)
//    0x8000–0x8BFF VRAM (2 400 cases utiles, 0x8960–0x8BFF inutilisé)
//    0x8C00–0x8D7F attributs de couleur par case 8 × 8 (384 mots, rapport 11)
//    0xA000–0xBFFF fenêtre 0 sur la SDRAM (8 K mots, banque = BANK0 = 0xF060), 0xC000–0xDFFF fenêtre 1 (banque = BANK1 = 0xF061)
//    0xE000–0xEFFF libre, lit 0 (l'image 4 bits par pixel est en SDRAM : banques FB_BANK0 … +3, rapport 12 ; 0xF015 = FB_SHOW) ;
//                  avec GFX_WIN = 1 : fenêtre sur la SDRAM de la carte graphique (rapport 16)
//    0xF000–0xF0FF registres d'E/S (0xF050–0xF052 = carte microSD en SPI ; 0xF060–0xF062 = BANK0, BANK1, SDRAM_STAT) ; tout le reste lit 0
module im1r_core #(
    parameter MONITOR_HEX  = "monitor_ref.hex",
    parameter EXT_HEX      = "monitor_ext.hex",   // extension du moniteur en ROM 0x9000–0x9FFF (phase M6)
    parameter FONT_HEX     = "font_ref.hex",
    parameter LED_MODE     = 0,           // 0 : LEDS = registre 0xF030 ; 1 : debug USB ; 2 : mise en route ; 3 : diagnostic clavier USB ; 4 : état de santé
    parameter CLK_HZ       = 25200000,    // horloge CPU (pour TIMER_MS)
    parameter UART_CPB     = 219,         // cycles par bit UART (25,2 MHz / 115 200)
    parameter USB_MS_TICKS = 12000,       // cycles 12 MHz par ms (réduit en simulation)
    parameter USB_POLL_MS  = 10,          // période de scrutation du clavier
    parameter [8:0] FB_BANK0 = 9'd504,    // image 4 bits par pixel en SDRAM : banques FB_BANK0, +1 (image 0) et +2, +3 (image 1) ; FB_BANK0 pair (rapport 12)
    parameter SDRAM_RD_EXTRA = 1,         // décalage de lecture de la SDRAM : 0, 1 ou 2 marchent sur la carte, 1 = milieu (rapport 08, M3)
    // Carte E/S (rapport 15) : bit n de REMOTE_MASK = 1 → les registres 0xF0n0–0xF0nF sont sur la carte E/S (pont de bus).
    // 0 (défaut) = tout est local, comme avant. Étape 1 : 16'h0208 (LEDs/boutons 0xF03x + registres de test 0xF09x).
    // Étape 2 : 16'h0218 (+ UART 0xF04x : le port série du Mac est celui de la carte E/S).
    // Étape 3 : 16'h0219 (+ clavier 0xF00x : le clavier USB est branché sur la carte E/S).
    // Étape 4 : 16'h0299 (+ son 0xF07x : FIFO, I2S et ampli de la carte E/S ; la carte CPU n'a plus ni FIFO du son ni hôte USB).
    // Étape 5 : 16'h0399 (+ 0xF08x : USB_PORTS, l'état des deux ports USB de la carte E/S ; le clavier marche sur l'un ou l'autre).
    parameter [15:0] REMOTE_MASK = 16'h0000,
    // Étape 2 : bit n de REMOTE_SAFE = 1 → si une LECTURE d'un registre 0xF0nx distant échoue (carte absente ou délai dépassé),
    // le CPU lit une valeur « sans danger » au lieu de 0xFFFF : 0x0000, sauf UART_STATUS (0xF040) = 0x0002 (aucun octet reçu,
    // émetteur libre : les octets partent dans le vide au lieu de bloquer le moniteur). Indispensable pour l'UART : 0xFFFF
    // voudrait dire « un octet est arrivé » et le moniteur lirait des 0xFF sans fin. Même chose pour le clavier (0xF00x,
    // étape 3) : KBD_STATUS = 0x0000 = « aucune touche », au lieu de 0xFFFF = « touches en attente, FIFO pleine ».
    // Même chose pour le son (0xF07x, étape 4) : AUD_STAT = 0x0000 = « FIFO vide, aucun drapeau » (le programme continue, sans son)
    // au lieu de 0xFFFF = « FIFO pleine + débordement + sous-débit » (un programme qui attend de la place dans la FIFO resterait bloqué).
    // Même chose pour USB_PORTS (0xF080, étape 5) : 0x0000 = « rien de branché » au lieu de 0xFFFF = « deux appareils partout ».
    // 0 (défaut) = étape 1 (0xFFFF), rapport 15 §4.3.
    parameter [15:0] REMOTE_SAFE = 16'h0000,
    parameter BUS_RX_NEG   = 1,           // pont : réponses de la carte échantillonnées sur le front descendant (§6)
    // Carte graphique (rapport 16 §5.5) : toutes ces valeurs à 0 (défaut) = l'IM-1 d'avant, sans pont graphique.
    //   GFX_MASK   : bit n = 1 → les registres 0xF0n0–0xF0nF sont sur la carte graphique (lecture bloquante, écriture postée).
    //                Ne doit JAMAIS recouvrir REMOTE_MASK (vérifié en simulation). Étape 1 : 16'h0C00 (0xF0Ax, 0xF0Bx).
    //   GFX_MIRROR : zones « miroir » (§5.4) : l'écriture est faite en local COMME AVANT et, en plus, postée vers la carte
    //                graphique avec son adresse complète ; les lectures restent locales.
    //                [0] VRAM 0x8000–0x8BFF + registres vidéo 0xF010–0xF017 ; [1] attributs 0x8C00–0x8D7F ;
    //                [2] BANK0/BANK1 (0xF060–0xF061) + fenêtres SDRAM 0xA000–0xDFFF quand leur banque est une des 4 banques
    //                de l'image 4 bits (FB_BANK0 … FB_BANK0 + 3).
    //   GFX_WIN    : 1 → 0xE000–0xEFFF est une fenêtre sur la SDRAM de la carte graphique (lecture bloquante, écriture postée).
    parameter [15:0] GFX_MASK   = 16'h0000,
    parameter [2:0]  GFX_MIRROR = 3'b000,
    parameter        GFX_WIN    = 0,
    // Étape 11 (rapport 16 §16) : 1 (défaut) = la carte CPU affiche elle-même (police, tampon de ligne de l'image 4 bits,
    // attributs, encodeurs TMDS : l'IM-1 d'avant, strictement). 0 = la carte graphique affiche seule : ces blocs sont retirés
    // (tmds_r/g/b = 0), les LECTURES des attributs 0x8C00-0x8D7F partent vers la carte graphique (écritures postées comme avant,
    // carte absente : lit 0, sans blocage) ; sont gardés la VRAM, les registres vidéo (relus par le CPU), la palette, VID_FRAME et
    // FB_SHOW, que le balayage allégé im1r_vidlite fait avancer aux mêmes instants. Le pont graphique est alors toujours présent.
    parameter        CPU_VIDEO  = 1,
    // Irchystem (rapport 03) : 1 = im1r_cpu_rapide (une instruction par cycle) et le cache d'instructions qui permet d'exécuter
    // du code en SDRAM (PC dans 0xC000–0xDFFF, banque BANK1) ; 0 = im1r_cpu, l'IM-1 d'avant, strictement.
    parameter        CPU_RAPIDE = `IM1R_RAPIDE_DEFAUT,
    // Avec CPU_RAPIDE = 1 : cache de données pour 0xA000–0xDFFF (1 BSRAM) et écriture en SDRAM qui n'arrête pas le CPU.
    // 0 : LW / SW en SDRAM comme avec CPU_RAPIDE = 0 (le CPU attend la SDRAM). Sans effet avec CPU_RAPIDE = 0.
    parameter        CACHE_DONNEES = 1,
    // Avec CPU_RAPIDE = 1 (22/12/2026, « cc suivre.c » faux sur la carte) : 1 = jamais deux écritures dans les BSRAM (RAM,
    // VRAM, attributs) sur deux cycles de suite ; un SW qui suit un SW attend un cycle (sw_sw, plus bas). 0 = comme avant.
    parameter        ECART_SW = 1,
    // Avec CPU_RAPIDE = 1 (22/12/2026, « as suivre.s » faux sur la carte, correctif 3) : 1 = une écriture en BSRAM (RAM, VRAM,
    // attributs) n'est validée qu'un cycle APRÈS que son adresse et sa donnée sont arrivées sur la BSRAM ; un LW, LWX, SW ou SWX
    // qui suit un SW attend un cycle (sw_sw, plus bas). 0 = comme avant (livraison 2). 1 demande aussi l'attente des SW de suite.
    parameter        ADR_AVANT = 1
) (
    input  wire       clk_pix,
    input  wire       rst_pix_n,          // reset CPU/E-S synchronisé sur clk_pix (PLL + S1)
    input  wire       rst_vid_n,          // reset vidéo synchronisé sur clk_pix (PLL seulement)
    input  wire       clk_usb,
    input  wire       rst_usb_n,          // reset synchronisé sur clk_usb
    input  wire       btn_s2,             // S2, actif haut
    output wire [5:0] leds,               // 1 = LED allumée (inversion dans le sommet)
    output wire       uart_tx,
    input  wire       uart_rx,
    output wire       sd_sck, sd_mosi, sd_cs,   // carte microSD (sd_cs = 1 : carte sélectionnée)
    input  wire       sd_miso,
    input  wire       usb_dp_i, usb_dm_i,
    output wire       usb_dp_o, usb_dm_o, usb_oe,
    output wire [9:0] tmds_r, tmds_g, tmds_b,
    output wire       i2s_bclk, i2s_ws, i2s_din,   // vers le MAX98357A (rapport 09)
    output wire       pa_en,                       // 1 = ampli allumé (SD_MODE)
    // ---- SDRAM intégrée : côté puce (le sommet fait l'horloge inversée et le bus bidirectionnel) ----
    output wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n,
    output wire [10:0] sd_addr,
    output wire [1:0]  sd_ba,
    output wire [3:0]  sd_dqm,
    input  wire [31:0] sd_dq_i,
    output wire [31:0] sd_dq_o,
    output wire        sd_dq_oe,
    // ---- bus vers la carte E/S (rapport 15) : le sommet fait le bus bidirectionnel AD ----
    output wire        bus_req_es,
    output wire        bus_we,
    output wire [7:0]  bus_ad_o,
    output wire        bus_ad_oe,
    input  wire [7:0]  bus_ad_i,
    input  wire        bus_ack_es,
    input  wire        bus_rdy_n_es,
    // ---- fils propres à la carte graphique (rapport 16 §5) : AD et WE sont ceux du bus partagé ----
    output wire        bus_req_gfx,
    input  wire        bus_ack_gfx,
    input  wire        bus_rdy_n_gfx,
    output wire       halted
);
    // ======================= CPU =======================
    wire [15:0] i_addr, i_data, d_addr, d_wdata, d_rdata;
    wire        d_we, d_re;
    // BSRAM, VRAM et E/S répondent toujours à temps : jamais d'attente (rapport 08, phase M1).
    // La SDRAM baisse ce signal : dans le cycle même de la demande (impulsion d_re / d_we dans une fenêtre),
    // puis tant que le contrôleur est occupé (rapport 08 §3.2). Avec le cache de données (DC, plus bas) : seulement pour un LW
    // dont la ligne est absente, et pour un SW tant que l'écriture précédente en SDRAM n'est pas finie.
    // Le contrôleur est partagé avec le récupérateur de lignes de l'image 4 bits (arbitre plus bas) : le CPU ne doit
    // attendre que pour SA demande, pas quand le contrôleur travaille pour la vidéo.
    wire        sdr_req, sdr_busy;
    wire        sdr_att;                  // le CPU attend à cause de la SDRAM (arbitre plus bas)
    localparam  DC = (CPU_RAPIDE != 0) && (CACHE_DONNEES != 0);    // cache de données et écriture en attente
    wire        br_stall;                 // le pont vers la carte E/S fait attendre le CPU (rapport 15)
    wire        gb_stall;                 // le pont vers la carte graphique fait attendre le CPU (rapport 16) : lecture, ou FIFO pleine
    wire        sw_sw;                    // accès mémoire juste derrière une écriture en BSRAM : le CPU attend un cycle (ECART_SW, ADR_AVANT, plus bas)
    wire        d_ready = ~(sdr_att | br_stall | gb_stall | sw_sw);
    wire        i_ready;                  // cœur rapide : 0 = l'instruction demandée n'est pas encore là (cache en remplissage)
    wire        coeur_halted;             // le cœur est en HALT (halted, plus bas, attend en plus la dernière écriture en BSRAM)
    // Les deux blocs portent le même nom : u_cpu.pc désigne l'adresse d'instruction dans les deux cas (bancs de test).
    generate if (CPU_RAPIDE != 0) begin : u_cpu
        wire [15:0] pc = i_addr;
        im1r_cpu_rapide u_coeur (
            .clk(clk_pix), .rst_n(rst_pix_n),
            .i_addr(i_addr), .i_data(i_data), .i_ready(i_ready),
            .d_addr(d_addr), .d_wdata(d_wdata), .d_we(d_we), .d_re(d_re),
            .d_rdata(d_rdata), .d_ready(d_ready), .halted(coeur_halted)
        );
    end else begin : u_cpu
        wire [15:0] pc = i_addr;
        im1r_cpu u_coeur (
            .clk(clk_pix), .rst_n(rst_pix_n),
            .i_addr(i_addr), .i_data(i_data),
            .d_addr(d_addr), .d_wdata(d_wdata), .d_we(d_we), .d_re(d_re),
            .d_rdata(d_rdata), .d_ready(d_ready), .halted(coeur_halted)
        );
    end endgenerate

    // ======================= Décodeur d'adresses =======================
    wire sel_ram  = (d_addr[15] == 1'b0);
    wire sel_vram = (d_addr[15:12] == 4'h8);
    wire sel_attr = (d_addr[15:10] == 6'b100011) && (d_addr[9:0] < 10'd384);   // 0x8C00–0x8D7F (prioritaire sur la VRAM)
    wire sel_io   = (d_addr[15:8]  == 8'hF0);
    wire sel_win0 = (d_addr[15:13] == 3'b101);                                 // 0xA000–0xBFFF : fenêtre 0 sur la SDRAM
    wire sel_win1 = (d_addr[15:13] == 3'b110);                                 // 0xC000–0xDFFF : fenêtre 1 sur la SDRAM
    wire sel_sdr  = sel_win0 | sel_win1;
    wire sel_ext  = (d_addr[15:12] == 4'h9);                                   // 0x9000–0x9FFF : ROM d'extension du moniteur (lecture seule)
    wire ram_we   = d_we & sel_ram & (d_addr >= 16'h0F00);   // protection 0x0000–0x0EFF
    // Ecriture RAM retardee d'UN cycle (correctif « ecriture fantome », rapport 08) : sur la carte, d_we
    // (combinatoire) montait au MEME front que d_addr / d_wdata ; sur quelques colonnes de BSRAM, l'ecriture
    // etait alors prise avec l'ANCIENNE adresse et l'ANCIENNE donnee (bit 5 ou 7 allume dans la case lue juste
    // avant). Ici l'ecriture n'est validee qu'un cycle apres : d_addr et d_wdata sont alors stables depuis un
    // cycle entier et ne rebougent pas avant 2 cycles de plus (le CPU met 3 cycles par instruction).
    reg  ram_we_q;
    always @(posedge clk_pix or negedge rst_pix_n)
        if (!rst_pix_n) ram_we_q <= 1'b0; else ram_we_q <= ram_we;
    // Cœur rapide : un SW par cycle, l'adresse peut changer dès le cycle suivant ; impossible d'attendre un cycle de plus.
    // L'écriture se fait donc à la fin du cycle de d_we, mais la validation, l'adresse et la donnée passent d'abord par des
    // bascules sur le front DESCENDANT : autour du front montant où la BSRAM travaille, rien ne bouge pendant une
    // demi-période (≈ 19,8 ns) avant ET après. La validation ne peut plus être vue avec l'ancienne adresse.
    // Les lectures (LW) passent par la même adresse : aucune durée ne change. La VRAM et les attributs, écrits eux aussi dans
    // des BSRAM, prennent la même adresse et la même donnée ; les registres d'E/S (bascules) gardent d_addr et d_wdata.
    // CPU_RAPIDE = 0 : tout comme avant (RAM validée un cycle plus tard, VRAM et attributs dans le cycle de d_we).
    wire vram_we  = d_we & sel_vram & ~sel_attr;
    wire attr_we  = d_we & sel_attr;
    // Deux SW de suite (cœur rapide) écrivaient la BSRAM sur deux fronts de suite, validation tenue entre les deux. Sur la carte,
    // la 2e écriture était alors fausse à certaines adresses (22/12/2026, tâche D) : 0x7BD2 après 0x7BD1, bit 15 qui ne passe pas
    // à 1 avec cpu_rapide_vid1.fs (6 constantes « ADDI …,-k » écrites 32768-k par CC.IMX), adresse de retour fausse dans sorn avec
    // cpu_rapide_vid0.fs (« \n » perdus). La RTL est juste (même SUIVRE.S que l'émulateur) : c'est la BSRAM réelle. Une écriture
    // isolée au même endroit, même bit, même sens, passe. Ici : si une écriture en BSRAM a lieu dans ce cycle (d_we vient d'un SW)
    // et que l'instruction présente est encore un SW (ou SWX), d_ready = 0 un cycle ; la BSRAM voit une lecture entre les deux
    // écritures. Coût : 1 cycle par SW qui suit un SW en RAM (pendant ce cycle d_we = 0 : l'attente ne dure jamais plus d'un cycle).
    // La dépendance à i_data est sans danger : d_we = 1 veut dire que le cycle d'avant a exécuté un SW, donc état EXEC ici.
    //
    // Correctif 3 (ADR_AVANT, 22/12/2026, Irchystem : « as suivre.s » donnait « instruction inconnue » sur la carte). Dans la boucle de
    // tassement de cherche() d'AS, « LW R3,3(R6) » (pile, rangée haute de la RAM, 0x7BF0) puis « SWX R5,R2,R1 » (0x3A81, rangée basse) :
    // le SWX n'écrivait rien du tout, les 16 bits ensemble, pour certains couples d'adresses (PACKD : A = 0x7BF2, 0x7BF0, 0x7BDE, 0x7BDC,
    // 0x7BD6 ; B = 0x3A81, 0x3A82), toujours les mêmes. Ni ancienne donnée ni écriture partie ailleurs (vidage de la carte) ; la RTL et
    // le timing sont justes. Ce qui reste commun aux trois fautes (écriture fantôme, ECART_SW, celle-ci) : la BSRAM écrit au front où son
    // adresse vient de changer. Ici, plus jamais : la validation passe par un 2e étage sur front descendant (ram_n2, vram_n2, attr_n2),
    // l'écriture a lieu un cycle plus tard ; pendant le cycle d'avant, la BSRAM LIT déjà à l'adresse de l'écriture (même adresse, même
    // donnée, validation à 0). Pour que l'adresse ne bouge pas avant l'écriture, un LW, LWX, SW ou SWX qui suit un SW en BSRAM attend un
    // cycle (d_addr et d_wdata ne changent qu'à l'exécution d'un LW / SW). Coût : 1 cycle par SW suivi d'un LW / LWX (SW suivi d'un SW :
    // déjà 1 avec ECART_SW, inchangé). Une lecture qui suit voit la donnée écrite (l'écriture a lieu avant sa lecture). Code qui se
    // modifie en RAM : sûr à partir de la 4e instruction après le SW (3e avant), l'écriture arrivant un cycle plus tard.
    wire i_sw = (i_data[15:12] == 4'h3) | ((i_data[15:12] == 4'hD) & (i_data[2:0] == 3'b001));
    wire i_lw = (i_data[15:12] == 4'h2) | ((i_data[15:12] == 4'hD) & (i_data[2:0] == 3'b000));
    assign sw_sw = (CPU_RAPIDE != 0) && (ram_we | vram_we | attr_we) &&
                   ((((ECART_SW != 0) || (ADR_AVANT != 0)) && i_sw) || ((ADR_AVANT != 0) && i_lw));
    wire        ram_b_we, vram_b_we, attr_b_we;    // validations vues par les BSRAM
    wire [14:0] mem_addr;                          // adresse et donnée vues par les BSRAM
    wire [15:0] mem_wdata;
    wire        ecr_att;                           // correctif 3 : une écriture en BSRAM n'est pas encore faite
    generate if (CPU_RAPIDE != 0) begin : g_mem_n
        reg        ram_n, vram_n, attr_n;
        reg        ram_n2, vram_n2, attr_n2;      // correctif 3 : la validation, un cycle plus tard
        reg [14:0] a_n;
        reg [15:0] d_n;
        always @(negedge clk_pix or negedge rst_pix_n)
            if (!rst_pix_n) begin ram_n <= 1'b0; vram_n <= 1'b0; attr_n <= 1'b0; ram_n2 <= 1'b0; vram_n2 <= 1'b0; attr_n2 <= 1'b0; end
            else begin
                ram_n  <= ram_we; vram_n  <= vram_we; attr_n  <= attr_we;
                ram_n2 <= ram_n;  vram_n2 <= vram_n;  attr_n2 <= attr_n;
            end
        always @(negedge clk_pix) begin a_n <= d_addr[14:0]; d_n <= d_wdata; end
        assign ram_b_we  = (ADR_AVANT != 0) ? ram_n2  : ram_n;
        assign vram_b_we = (ADR_AVANT != 0) ? vram_n2 : vram_n;
        assign attr_b_we = (ADR_AVANT != 0) ? attr_n2 : attr_n;
        assign mem_addr  = a_n;
        assign mem_wdata = d_n;
        assign ecr_att   = (ADR_AVANT != 0) & (ram_n | vram_n | attr_n | ram_n2 | vram_n2 | attr_n2);
    end else begin : g_mem_q
        assign ram_b_we  = ram_we_q;
        assign vram_b_we = vram_we;
        assign attr_b_we = attr_we;
        assign mem_addr  = d_addr[14:0];
        assign mem_wdata = d_wdata;
        assign ecr_att   = 1'b0;
    end endgenerate
    // halted (LEDs, bancs de test) : avec le correctif 3, un SW juste avant le HALT écrit la BSRAM un cycle APRÈS l'arrêt du cœur ;
    // halted attend que cette écriture soit faite (au plus 2 cycles), pour qu'à halted = 1 la mémoire soit, comme avant, définitive.
    // Le cœur, lui, s'arrête au même instant qu'avant (aucune durée ne change).
    assign halted = coeur_halted & ~ecr_att;
    // Registres distants (carte E/S, rapport 15) : choisis par le 2e chiffre hexa de l'adresse (0xF0n_)
    wire io_remote = sel_io & REMOTE_MASK[d_addr[7:4]];
    // Carte graphique (rapport 16 §5.3) : registres 0xF0n_ choisis par GFX_MASK, et fenêtre 0xE000–0xEFFF si GFX_WIN = 1
    // (sans GFX_WIN, 0xE000–0xEFFF n'est rien : lecture 0, écriture ignorée, comme avant)
    wire io_gfx   = sel_io & GFX_MASK[d_addr[7:4]];
    wire sel_gwin = (GFX_WIN != 0) && (d_addr[15:12] == 4'hE);
    wire io_we    = d_we & sel_io & ~io_remote & ~io_gfx;      // registres LOCAUX seulement
    wire io_re    = d_re & sel_io & ~io_remote & ~io_gfx;

    // La donnée revient 1 cycle après l'adresse : on mémorise QUI a été choisi
    // (4 bits : les 8 valeurs de 3 bits servaient déjà ; 8 = carte graphique)
    reg [3:0] rsel;                       // 0 RAM, 1 VRAM, 2 E/S, 3 rien (lit 0), 4 attributs, 5 E/S distante, 6 SDRAM, 7 ROM d'extension, 8 carte graphique
    reg       rz, rz_st;                  // lecture distante : « valeur sans danger si ça a échoué » demandée pour ce registre (REMOTE_SAFE) ; rz_st : c'est UART_STATUS
    always @(posedge clk_pix) begin
        rsel <= sel_ram ? 4'd0 : sel_attr ? 4'd4 : sel_sdr ? 4'd6 : sel_ext ? 4'd7 : sel_vram ? 4'd1 :
                sel_io ? (io_remote ? 4'd5 : io_gfx ? 4'd8 : 4'd2) : sel_gwin ? 4'd8 : 4'd3;
        rz   <= REMOTE_SAFE[d_addr[7:4]];
        rz_st <= (d_addr[7:0] == 8'h40);
    end

    wire [15:0] sdr_rdata;                // lecture de la SDRAM (contrôleur plus bas ; déclaré ici avant son emploi dans d_rdata)
    wire [15:0] sdr_cpu_q;                // donnée d'un LW en SDRAM : sdr_rdata, ou le cache de données (DC)
    wire [15:0] ext_q, ext_i_q;           // ROM d'extension : port données, port instructions
    wire [15:0] ram_i_q;                  // instruction lue dans la RAM (avant le multiplexeur d'instructions)
    wire [15:0] ram_q, vram_q;
    wire [15:0] attr_rd;
    reg  [15:0] io_q;
    wire [15:0] br_rdata;                 // réponse de la carte E/S (pont de bus)
    wire        br_rfail;                 // la lecture distante n'a pas abouti (carte absente / délai dépassé)
    wire [15:0] gb_rdata;                 // réponse de la carte graphique (0x0000 si la lecture a raté : jamais de REMOTE_SAFE ici)
    assign d_rdata = (rsel == 4'd0) ? ram_q  :
                     (rsel == 4'd5) ? ((rz & br_rfail) ? (rz_st ? 16'h0002 : 16'h0000) : br_rdata) :
                     (rsel == 4'd1) ? vram_q :
                     (rsel == 4'd2) ? io_q   :
                     (rsel == 4'd4) ? attr_rd :
                     (rsel == 4'd6) ? sdr_cpu_q :
                     (rsel == 4'd7) ? ext_q :
                     (rsel == 4'd8) ? gb_rdata : 16'h0000;

    // ======================= Mémoires =======================
    // Les instructions sont lues dans la RAM (PC replié sur 15 bits), sauf 0x9000–0x9FFF (ROM d'extension) et, avec
    // CPU_RAPIDE = 1, 0xC000–0xDFFF (cache d'instructions, plus bas)
    im1r_ram #(.AW(15), .INIT(MONITOR_HEX)) u_ram (
        .clk(clk_pix),
        .a_addr(i_addr[14:0]), .a_q(ram_i_q),
        .b_addr(mem_addr), .b_wdata(mem_wdata), .b_we(ram_b_we), .b_q(ram_q)
    );

    // ROM d'extension du moniteur (0x9000–0x9FFF, exécutable, jamais écrite par le CPU) et multiplexeur
    // d'instructions : le choix est mémorisé UN cycle, comme l'adresse (lecture synchrone des deux mémoires).
    im1r_extrom #(.INIT(EXT_HEX)) u_ext (
        .clk(clk_pix),
        .a_addr(i_addr[11:0]), .a_q(ext_i_q),
        .b_addr(d_addr[11:0]), .b_q(ext_q)
    );
    reg ext_sel_q;
    always @(posedge clk_pix) ext_sel_q <= (i_addr[15:12] == 4'h9);
    wire        ic_sel;                   // cache d'instructions (CPU_RAPIDE = 1) ; toujours 0 sinon
    wire [15:0] ic_q;
    assign i_data = ic_sel ? ic_q : ext_sel_q ? ext_i_q : ram_i_q;

    wire [11:0] vid_addr;
    wire [15:0] vid_q;
    im1r_vram u_vram (
        .clk(clk_pix),
        .a_addr(mem_addr[11:0]), .a_wdata(mem_wdata), .a_we(vram_b_we), .a_q(vram_q),
        .b_addr(vid_addr), .b_q(vid_q)
    );
    wire [8:0]  vid_attr_addr;
    wire [15:0] vid_attr_q;
    wire [15:0] attr_loc;                 // lecture de la mémoire d'attributs locale (0 si CPU_VIDEO = 0 : pas de mémoire)
    im1r_attr #(.CPU_VIDEO(CPU_VIDEO)) u_attr (
        .clk(clk_pix),
        .a_addr(mem_addr[8:0]), .a_wdata(mem_wdata), .a_we(attr_b_we), .a_q(attr_loc),
        .b_addr(vid_attr_addr), .b_q(vid_attr_q)
    );
    // CPU_VIDEO = 0 : la lecture d'un attribut (rsel = 4) est la réponse de la carte graphique (attr_rem, plus bas)
    assign attr_rd = (CPU_VIDEO != 0) ? attr_loc : gb_rdata;

    // ======================= SDRAM : contrôleur, banques (rapport 08 §3.3, §3.4) =======================
    // adresse SDRAM (22 bits, en mots) = { BANKn[8:0] , adresse_CPU[12:0] } : 512 banques de 8 192 mots = 8 Mo
    reg  [8:0]  bank0, bank1;             // BANK0 (0xF060, reset 0), BANK1 (0xF061, reset 1)
    assign      sdr_req = (d_re | d_we) & sel_sdr;         // la DEMANDE du CPU : impulsion d'un cycle (voir d_ready)
    wire        sdr_init;
    wire [21:0] c_addr = {sel_win1 ? bank1 : bank0, d_addr[12:0]};

    // ---- Arbitre CPU / vidéo (image 4 bits par pixel en SDRAM, rapport 12) ----
    //  Le contrôleur accepte une demande à la fois (pas de demande tant que busy = 1).
    //   - CPU : demande directe si le contrôleur est libre ; sinon elle est MÉMORISÉE (cp_*) et partira dès que busy
    //     retombe ; le CPU reste bloqué par d_ready pendant ce temps.
    //   - Vidéo (im1r_vfetch) : ne demande que si le contrôleur est libre ET que le CPU ne demande rien ni n'attend.
    //     Elle ne retarde donc le CPU que d'UN accès au plus ; le CPU lui laisse la place entre ses accès.
    wire        v_req;
    wire [21:0] v_addr;
    wire        v_grant;
    //   - Cache d'instructions (CPU_RAPIDE = 1) : passe en dernier, après la vidéo. Le cœur est alors arrêté : ses propres accès
    //     ne sont pas retardés, et la vidéo n'attend jamais plus d'un accès (ligne de 8 mots comprise).
    wire        ic_req, ic_ok;
    wire [21:0] ic_addr;
    wire        dc_req, dc_ok, dc_rdy;    // cache de données (DC) : demande de ligne, accordée, LW servi
    wire [21:0] dc_addr;
    wire [15:0] dc_q;
    wire        ln_we, ln_fin;
    wire [1:0]  ln_n;
    wire [31:0] ln_data;
    wire        ln_d;                     // la ligne en cours de lecture est pour le cache de données
    wire        ctrl_req, ctrl_we, req_ln;
    wire [21:0] ctrl_addr;
    wire [15:0] ctrl_wdata;
    assign      sdr_cpu_q = DC ? dc_q : sdr_rdata;
    generate if (DC) begin : g_arb
        // CPU_RAPIDE = 1 avec cache de données (rapport 03 v1.1 §3) :
        //   - Écriture du CPU : acceptée tout de suite (le CPU repart, SW = 1 cycle) si l'écriture d'avant est finie ; elle part
        //     au contrôleur dès qu'il est libre, sinon elle attend dans cp_* (une seule). Le SW suivant vers la SDRAM attend que
        //     la précédente soit finie (d_ready = 0, d_addr et d_wdata tenus).
        //   - Vidéo : après chaque écriture du CPU, elle passe la première (v_tour) : une suite de SW ne peut pas la priver
        //     de la SDRAM ; sinon le CPU passe d'abord, comme avant. Elle n'attend jamais plus d'un accès.
        //   - Lignes (cache de données d'abord, puis d'instructions) : en dernier, et jamais tant qu'une écriture du CPU n'est
        //     pas arrivée dans la SDRAM (sinon la ligne relue serait l'ancienne).
        reg        cp_pend, own_cpu, sw_att, v_tour, ln_dr;
        reg [21:0] cp_addr;
        reg [15:0] cp_wdata;
        wire w_dem   = (d_we & sel_sdr) | sw_att;          // un SW vers la SDRAM demande à partir
        wire w_occ   = cp_pend | (own_cpu & sdr_busy);     // l'écriture précédente n'est pas finie
        wire w_acc   = w_dem & ~w_occ;                     // acceptée dans ce cycle
        wire w_veut  = w_acc | cp_pend;
        wire w_go    = w_veut & ~sdr_busy & ~v_req;        // l'écriture part au contrôleur
        wire f_libre = ~sdr_busy & ~w_dem & ~cp_pend & ~v_req & sdr_init;
        assign v_grant    = ~sdr_busy & sdr_init & (v_tour | ~w_veut);
        assign dc_ok      = dc_req & f_libre;
        assign ic_ok      = ic_req & f_libre & ~dc_req;
        assign sdr_att    = (w_dem & w_occ) | ~dc_rdy;
        assign ctrl_req   = w_go | v_req | dc_ok | ic_ok;
        assign ctrl_we    = w_go;
        assign ctrl_addr  = w_go ? (cp_pend ? cp_addr : c_addr) : v_req ? v_addr : dc_ok ? dc_addr : ic_addr;
        assign ctrl_wdata = cp_pend ? cp_wdata : d_wdata;
        assign req_ln     = dc_ok | ic_ok;
        assign ln_d       = ln_dr;
        always @(posedge clk_pix or negedge rst_pix_n) begin
            if (!rst_pix_n) begin
                cp_pend <= 1'b0; own_cpu <= 1'b0; sw_att <= 1'b0; v_tour <= 1'b0; ln_dr <= 1'b0;
                cp_addr <= 22'd0; cp_wdata <= 16'd0;
            end else begin
                if (w_acc & ~w_go) begin cp_pend <= 1'b1; cp_addr <= c_addr; cp_wdata <= d_wdata; end
                else if (w_go)     cp_pend <= 1'b0;
                sw_att <= w_dem & w_occ;
                if (w_go) own_cpu <= 1'b1; else if (!sdr_busy) own_cpu <= 1'b0;
                if (w_go) v_tour <= 1'b1; else if (v_req) v_tour <= 1'b0;
                if (dc_ok) ln_dr <= 1'b1; else if (ic_ok) ln_dr <= 1'b0;
            end
        end
        im1r_dcache u_dcache (
            .clk(clk_pix), .rst_n(rst_pix_n),
            .sel(sel_sdr), .addr(c_addr), .re(d_re), .we(d_we), .wdata(d_wdata), .ready(dc_rdy), .q(dc_q),
            .ln_req(dc_req), .ln_addr(dc_addr), .ln_ok(dc_ok),
            .ln_we(ln_we & ln_dr), .ln_n(ln_n), .ln_data(ln_data), .ln_fin(ln_fin & ln_dr)
        );
    end else begin : g_arb0
        // Sans cache de données (et toujours avec CPU_RAPIDE = 0) : l'arbitre d'avant.
        reg         cp_pend, own_cpu;
        reg         cp_we;
        reg  [21:0] cp_addr;
        reg  [15:0] cp_wdata;
        wire        cp_issue  = cp_pend & ~sdr_busy;
        wire        c_direct  = sdr_req & ~sdr_busy & ~cp_pend;
        assign      v_grant   = ~sdr_busy & ~sdr_req & ~cp_pend & sdr_init;
        assign      ic_ok     = ic_req & ~sdr_busy & ~sdr_req & ~cp_pend & ~v_req;
        assign      dc_ok     = 1'b0;
        assign      dc_req    = 1'b0;
        assign      dc_addr   = 22'd0;
        assign      dc_q      = 16'h0000;
        assign      dc_rdy    = 1'b1;
        assign      sdr_att   = sdr_req | cp_pend | (own_cpu & sdr_busy);
        assign      ctrl_req  = cp_issue | c_direct | v_req | ic_ok;
        assign      ctrl_we   = cp_issue ? cp_we : (c_direct & d_we);
        assign      ctrl_addr = cp_issue ? cp_addr : c_direct ? c_addr : v_req ? v_addr : ic_addr;
        assign      ctrl_wdata = cp_issue ? cp_wdata : d_wdata;
        assign      req_ln    = ic_ok;
        assign      ln_d      = 1'b0;
        always @(posedge clk_pix or negedge rst_pix_n) begin
            if (!rst_pix_n) begin
                cp_pend <= 1'b0; own_cpu <= 1'b0; cp_we <= 1'b0; cp_addr <= 22'd0; cp_wdata <= 16'd0;
            end else begin
                if (sdr_req & sdr_busy) begin cp_pend <= 1'b1; cp_we <= d_we; cp_addr <= c_addr; cp_wdata <= d_wdata; end
                else if (cp_issue)      cp_pend <= 1'b0;
                if (cp_issue | c_direct) own_cpu <= 1'b1;
                else if (!sdr_busy)      own_cpu <= 1'b0;
            end
        end
    end endgenerate
    generate if (CPU_RAPIDE != 0) begin : g_ic
        im1r_icache u_icache (
            .clk(clk_pix), .rst_n(rst_pix_n),
            .i_addr(i_addr), .bank1(bank1), .sel(ic_sel), .q(ic_q), .ready(i_ready),
            .ecr(d_we & sel_sdr), .ecr_addr(c_addr),
            .ln_req(ic_req), .ln_addr(ic_addr), .ln_ok(ic_ok),
            .ln_we(ln_we & ~ln_d), .ln_n(ln_n), .ln_data(ln_data), .ln_fin(ln_fin & ~ln_d)
        );
    end else begin : g_noic
        assign ic_sel  = 1'b0;
        assign ic_q    = 16'h0000;
        assign i_ready = 1'b1;
        assign ic_req  = 1'b0;
        assign ic_addr = 22'd0;
    end endgenerate
    im1r_sdram #(.CLK_HZ(CLK_HZ), .LIGNE(CPU_RAPIDE != 0)) u_sdram (
        .clk(clk_pix), .rst_n(rst_pix_n),
        .req(ctrl_req), .req_we(ctrl_we), .req_addr(ctrl_addr), .req_wdata(ctrl_wdata),
        .busy(sdr_busy), .rdata(sdr_rdata), .init_done(sdr_init), .rd_extra(SDRAM_RD_EXTRA[1:0]),
        .req_ln(req_ln), .ln_we(ln_we), .ln_n(ln_n), .ln_data(ln_data), .ln_fin(ln_fin),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n),
        .sd_addr(sd_addr), .sd_ba(sd_ba), .sd_dqm(sd_dqm),
        .sd_dq_i(sd_dq_i), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe)
    );
    // Récupérateur de lignes de l'image 4 bits : déclenché par la vidéo, lit la SDRAM, remplit le tampon de ligne
    wire        vf_go, show_l;
    wire [7:0]  vf_line;
    wire [6:0]  vid_ext_addr;
    wire [15:0] vid_ext_q;
    reg         fb_show;                  // FB_SHOW (0xF015) : image 0 ou 1
    im1r_vfetch #(.FB_BANK0(FB_BANK0), .CPU_VIDEO(CPU_VIDEO)) u_vfetch (
        .clk(clk_pix), .rst_n(rst_pix_n),
        .go(vf_go), .line(vf_line), .fb_show(fb_show), .show_l(show_l),
        .grant_ok(v_grant), .v_req(v_req), .v_addr(v_addr), .busy(sdr_busy), .rdata(sdr_rdata),
        .rd_addr(vid_ext_addr), .rd_q(vid_ext_q)
    );

    // ======================= Clavier : passage USB → CPU =======================
    wire [15:0] ev_data;
    wire        ev_tgl;
    reg         ev_ack;                   // renvoyé au domaine USB
    reg  [2:0]  ev_s;                     // synchro du toggle + détection de changement
    wire [3:0]  usb_step;
    wire        usb_enum, usb_err;
    wire        line_j, line_se0;         // lignes D+/D- vues par l'hôte USB (utilisées aussi par LED_MODE 3)
    reg  [1:0]  enum_s;
    reg  [3:0]  step_s1, step_s2;         // affichage debug seulement
    reg  [1:0]  err_s;

    // FIFO de 16 événements (domaine CPU)
    reg  [15:0] fifo [0:15];
    reg  [3:0]  f_wr, f_rd;
    reg  [4:0]  f_n;
    reg         f_ovf;
    wire        f_empty = (f_n == 5'd0);
    wire        kbd_pop = io_re & (d_addr[7:0] == 8'h01) & ~f_empty;
    wire        ev_new  = (ev_s[2] != ev_s[1]);

    always @(posedge clk_pix or negedge rst_pix_n) begin
        if (!rst_pix_n) begin
            ev_s <= 3'b000; ev_ack <= 1'b0; f_wr <= 4'd0; f_rd <= 4'd0; f_n <= 5'd0; f_ovf <= 1'b0;
            enum_s <= 2'b00; step_s1 <= 4'd0; step_s2 <= 4'd0; err_s <= 2'b00;
        end else begin
            ev_s    <= {ev_s[1:0], ev_tgl};
            enum_s  <= {enum_s[0], usb_enum};
            step_s1 <= usb_step; step_s2 <= step_s1;
            err_s   <= {err_s[0], usb_err};
            if (ev_new) begin
                // ev_data a changé en même temps que le toggle, mais le toggle met
                // 2 cycles à traverser le synchroniseur : ev_data est stable ici.
                ev_ack <= ev_s[1];                          // acquitte ce toggle
                if (f_n == 5'd16) f_ovf <= 1'b1;
                else begin fifo[f_wr] <= ev_data; f_wr <= f_wr + 4'd1; end
            end
            if (kbd_pop) f_rd <= f_rd + 4'd1;
            case ({ev_new && (f_n != 5'd16), kbd_pop})
                2'b10: f_n <= f_n + 5'd1;
                2'b01: f_n <= f_n - 5'd1;
                default: ;
            endcase
            if (io_re && d_addr[7:0] == 8'h00) f_ovf <= 1'b0;   // remis à 0 à la lecture
        end
    end

    // ======================= Pont vers la carte E/S (rapport 15) =======================
    wire [1:0] br_stat;                   // LINK_STAT (0xF0F0) : [0] carte E/S prête, [1] délai dépassé (remis à 0 à la lecture)
    wire       br_on_bus, gb_on_bus;      // partage du bus (rapport 16 §5.2) : quel pont a un paquet sur le bus
    wire       br_we, gb_we, br_ad_oe, gb_ad_oe;
    wire [7:0] br_ad_o, gb_ad_o;
    im1r_bridge #(.RX_NEG(BUS_RX_NEG)) u_bridge (
        .clk(clk_pix), .rst_n(rst_pix_n),
        .start_rd(d_re & io_remote), .start_wr(d_we & io_remote),
        .addr(d_addr[7:0]), .wdata(d_wdata), .stall(br_stall), .rdata(br_rdata), .rfail(br_rfail),
        .stat(br_stat), .stat_clr(io_re & (d_addr[7:0] == 8'hF0)),
        .bus_free(~gb_on_bus), .on_bus(br_on_bus),
        .req_o(bus_req_es), .we_o(br_we), .ad_o(br_ad_o), .ad_oe(br_ad_oe),
        .ad_i(bus_ad_i), .ack_i(bus_ack_es), .rdy_n_i(bus_rdy_n_es)
    );

    // ======================= Pont vers la carte graphique (rapport 16 §5) =======================
    // Écritures « miroir » (§5.4) : faites en local comme avant (VRAM, attributs, registres, SDRAM) ET postées vers la
    // carte graphique avec leur adresse complète. Les lectures de ces zones restent locales.
    wire [8:0] win_bank = sel_win1 ? bank1 : bank0;              // banque de la fenêtre SDRAM visée
    wire [8:0] fb_rel   = win_bank - FB_BANK0;                   // 0 … 3 : une des 4 banques de l'image 4 bits (rapport 12)
    wire mir_vram = GFX_MIRROR[0] & (d_addr[15:12] == 4'h8) & (d_addr[11:10] != 2'b11);   // 0x8000–0x8BFF (pas les attributs)
    wire mir_vreg = GFX_MIRROR[0] & (d_addr[15:3] == 13'h1E02);                          // 0xF010–0xF017 (registres vidéo)
    wire mir_attr = (GFX_MIRROR[1] | (CPU_VIDEO == 0)) & sel_attr;                       // 0x8C00–0x8D7F ; CPU_VIDEO = 0 : la carte graphique est leur seule mémoire, ils partent toujours
    wire mir_bank = GFX_MIRROR[2] & (d_addr[15:1] == 15'h7830);                          // 0xF060–0xF061 (BANK0, BANK1)
    wire mir_win  = GFX_MIRROR[2] & sel_sdr & (fb_rel < 9'd4);                           // fenêtre SDRAM sur l'image 4 bits
    wire gfx_rd   = io_gfx | sel_gwin;                                                   // lectures sur la carte graphique
    wire attr_rem = (CPU_VIDEO == 0) & sel_attr;                                         // CPU_VIDEO = 0 : lire un attribut = lire la carte graphique (rsel = 4, voir attr_rd)
    wire gfx_wr   = io_gfx | sel_gwin | mir_vram | mir_vreg | mir_attr | mir_bank | mir_win;
    // UNE écriture postée par SW : d_we est une impulsion d'UN cycle (im1r_cpu), même si le CPU reste ensuite bloqué en
    // FETCH par la SDRAM, le pont E/S ou la FIFO pleine ; le pont graphique la garde (FIFO ou attente) jusqu'à ce qu'elle parte.
    wire [1:0] gb_stat;                   // LINK_STAT [2] carte graphique prête, [3] délai dépassé côté graphique
    generate if ((GFX_MASK != 16'h0000) || (GFX_MIRROR != 3'b000) || (GFX_WIN != 0) || (CPU_VIDEO == 0)) begin : g_gfx
        im1r_gbridge #(.RX_NEG(BUS_RX_NEG)) u_gbridge (
            .clk(clk_pix), .rst_n(rst_pix_n),
            .start_rd(d_re & (gfx_rd | attr_rem)), .start_wr(d_we & gfx_wr),
            .addr(d_addr), .wdata(d_wdata), .stall(gb_stall), .rdata(gb_rdata), .rfail(),
            .stat(gb_stat), .stat_clr(io_re & (d_addr[7:0] == 8'hF0)),
            .bus_free(~br_on_bus & ~br_stall), .on_bus(gb_on_bus),   // la carte E/S passe d'abord (br_stall : demande en cours)
            .req_o(bus_req_gfx), .we_o(gb_we), .ad_o(gb_ad_o), .ad_oe(gb_ad_oe),
            .ad_i(bus_ad_i), .ack_i(bus_ack_gfx), .rdy_n_i(bus_rdy_n_gfx)
        );
    end else begin : g_nogfx              // pas de carte graphique (défaut) : rien ne change, REQ_GFX reste à 0
        assign gb_stall    = 1'b0;
        assign gb_rdata    = 16'h0000;
        assign gb_stat     = 2'b00;
        assign gb_on_bus   = 1'b0;
        assign bus_req_gfx = 1'b0;
        assign gb_we       = 1'b0;
        assign gb_ad_o     = 8'h00;
        assign gb_ad_oe    = 1'b0;
    end endgenerate
    // Un seul paquet à la fois sur le bus : les sorties des deux ponts se combinent sans conflit
    assign bus_we    = br_we | gb_we;
    assign bus_ad_oe = br_ad_oe | gb_ad_oe;
    assign bus_ad_o  = gb_ad_oe ? gb_ad_o : br_ad_o;
`ifdef IM1_SIM
    initial if ((GFX_MASK & REMOTE_MASK) != 16'h0000) begin
        $display("ECHEC im1r_core : GFX_MASK (%h) et REMOTE_MASK (%h) se recouvrent : un registre ne peut pas être sur deux cartes",
                 GFX_MASK, REMOTE_MASK);
        $finish;
    end
`endif

    // ======================= Registres d'E/S =======================
    reg  [15:0] kbd_leds;
    reg  [11:0] cursor_pos;
    reg  [1:0]  cursor_ctrl;
    reg  [15:0] timer_ms;
    reg  [31:0] tdiv;
    reg  [5:0]  leds_reg;
    reg         leds_set;                 // LED_MODE 4 : un programme a écrit LEDS depuis le reset
    reg  [1:0]  s2_s;
    wire        uart_ready, uart_valid;
    wire [7:0]  uart_rdata;
    wire        uart_start = io_we & (d_addr[7:0] == 8'h41);
    wire        uart_clr   = io_re & (d_addr[7:0] == 8'h41);
    // carte microSD : 0xF050 SD_CTRL, 0xF051 SD_DATA, 0xF052 SD_STATUS,
    //                 0xF053 SD_WORD, 0xF055 SD_WLAST (lecture par mots, rapport 09)
    reg         sd_cs_r, sd_fast_r;
    // vidéo graphique (rapport 09) : 0xF012 VID_MODE, 0xF013 VID_COLORS, 0xF014 VID_FRAME
    reg         gfx_mode, gfx_attr, gfx_fb4, pal_en;            // VID_MODE : [0] graphique, [1] couleur par case (rapport 11), [2] image 4 bits (rapport 12), [3] palette programmable
    reg  [3:0]  pal_wa;                                         // PAL_ADDR (0xF016) : entrée de la palette visée par PAL_DATA
    wire [11:0] pal_rq;
    wire        pal_we = io_we & (d_addr[7:0] == 8'h17);        // PAL_DATA (0xF017) : écrit l'entrée PAL_ADDR puis PAL_ADDR + 1
    reg  [7:0]  gfx_colors;
    wire [15:0] vframe;
    // son (rapport 09) : 0xF070 AUD_CTRL, 0xF071 AUD_DATA, 0xF072 AUD_STAT
    wire [7:0]  aud_ctrl_q;
    wire [15:0] aud_stat_q;
    wire        sd_busy;
    wire [7:0]  sd_rx;
    // Lecture par MOTS (rapport 09) : un échange de 16 bits = 2 octets 0xFF envoyés, 2 octets reçus.
    //   écrire SD_WORD (0xF053)  : lance un échange de 16 bits ;
    //   lire   SD_WORD           : rend le dernier mot reçu (octet haut = 1er reçu) ET lance le suivant ;
    //   lire   SD_WLAST (0xF055) : rend le dernier mot reçu, sans rien relancer ;
    //   SD_STATUS[0] = 1 tant que l'échange (8 ou 16 bits) n'est pas fini : il faut l'attendre avant de lire.
    // Le CPU lit un mot pendant que le suivant arrive déjà : environ 2 fois plus rapide que 2 × SD_DATA.
    reg  [1:0]  sw_st;                    // 0 libre, 1 octet haut en cours, 2 octet bas en cours
    reg  [15:0] sd_word;
    wire        sw_kick  = (io_we | io_re) & (d_addr[7:0] == 8'h53);
    wire        sw_start = (sw_st == 2'd0 && sw_kick && !sd_busy) || (sw_st == 2'd1 && !sd_busy);
    wire        sd_start = (io_we & (d_addr[7:0] == 8'h51)) | sw_start;
    wire [7:0]  sd_tx    = sw_start ? 8'hFF : d_wdata[7:0];

    always @(posedge clk_pix or negedge rst_pix_n) begin
        if (!rst_pix_n) begin
            kbd_leds <= 16'd0; cursor_pos <= 12'd0; cursor_ctrl <= 2'b00;
            timer_ms <= 16'd0; tdiv <= 32'd0; leds_reg <= 6'd0; leds_set <= 1'b0; s2_s <= 2'b00;
            sd_cs_r <= 1'b0; sd_fast_r <= 1'b0; bank0 <= 9'd0; bank1 <= 9'd1;
            gfx_mode <= 1'b0; gfx_attr <= 1'b0; gfx_fb4 <= 1'b0; pal_en <= 1'b0; pal_wa <= 4'd0; fb_show <= 1'b0; gfx_colors <= 8'h0F;          // texte ; graphique : encre blanche sur fond noir
        end else begin
            s2_s <= {s2_s[0], btn_s2};
            // compteur de millisecondes
            if (tdiv == CLK_HZ/1000 - 1) begin tdiv <= 32'd0; timer_ms <= timer_ms + 16'd1; end
            else tdiv <= tdiv + 32'd1;
            // écritures
            if (io_we) begin
                case (d_addr[7:0])
                    8'h02: kbd_leds    <= d_wdata;      // mémorisé seulement (SET_REPORT : plus tard)
                    8'h10: cursor_pos  <= d_wdata[11:0];
                    8'h11: cursor_ctrl <= d_wdata[1:0];
                    8'h12: begin gfx_mode <= d_wdata[0]; gfx_attr <= d_wdata[1]; gfx_fb4 <= d_wdata[2]; pal_en <= d_wdata[3]; end
                    8'h16: pal_wa <= d_wdata[3:0];
                    8'h17: pal_wa <= pal_wa + 4'd1;                    // (l'entrée est écrite dans la vidéo : pal_we)
                    8'h15: fb_show <= d_wdata[0];
                    8'h13: gfx_colors  <= d_wdata[7:0];
                    8'h30: begin leds_reg <= d_wdata[5:0]; leds_set <= 1'b1; end   // un programme prend la main sur les LEDs (LED_MODE 4)
                    8'h50: begin sd_cs_r <= d_wdata[0]; sd_fast_r <= d_wdata[1]; end
                    8'h60: bank0 <= d_wdata[8:0];        // BANK0
                    8'h61: bank1 <= d_wdata[8:0];        // BANK1
                    default: ;
                endcase
            end
        end
    end

    // Lecture registrée (même latence d'un cycle que les mémoires)
    always @(posedge clk_pix) begin
        case (d_addr[7:0])
            8'h00: io_q <= {13'd0, f_ovf, enum_s[1], ~f_empty};      // KBD_STATUS
            8'h01: io_q <= f_empty ? 16'h0000 : fifo[f_rd];        // KBD_DATA
            8'h02: io_q <= kbd_leds;
            8'h10: io_q <= {4'd0, cursor_pos};
            8'h11: io_q <= {14'd0, cursor_ctrl};
            8'h12: io_q <= {12'd0, pal_en, gfx_fb4, gfx_attr, gfx_mode};   // VID_MODE
            8'h16: io_q <= {12'd0, pal_wa};                        // PAL_ADDR
            8'h17: io_q <= {4'd0, pal_rq};                         // PAL_DATA : relit l'entrée PAL_ADDR (sans avancer)
            8'h15: io_q <= {14'd0, show_l, fb_show};                // FB_SHOW : [0] demandée, [1] affichée
            8'h13: io_q <= {8'd0, gfx_colors};                     // VID_COLORS
            8'h14: io_q <= vframe;                                 // VID_FRAME
            8'h20: io_q <= timer_ms;
            8'h30: io_q <= {10'd0, leds_reg};
            8'h31: io_q <= {14'd0, s2_s[1], 1'b0};                 // [0] S1 = reset, lit 0
            8'h40: io_q <= {14'd0, uart_ready, uart_valid};
            8'h41: io_q <= {8'd0, uart_rdata};
            8'h50: io_q <= {14'd0, sd_fast_r, sd_cs_r};             // SD_CTRL
            8'h51: io_q <= {8'd0, sd_rx};                          // SD_DATA : dernier octet reçu
            8'h52: io_q <= {15'd0, sd_busy | (sw_st != 2'd0)};     // SD_STATUS
            8'h53: io_q <= sd_word;                                // SD_WORD (la lecture relance)
            8'h55: io_q <= sd_word;                                // SD_WLAST
            8'h60: io_q <= {7'd0, bank0};                          // BANK0
            8'h61: io_q <= {7'd0, bank1};                          // BANK1
            8'h62: io_q <= {15'd0, sdr_init};                      // SDRAM_STAT : [0] initialisation terminée
            8'h70: io_q <= {8'd0, aud_ctrl_q};                     // AUD_CTRL
            8'h72: io_q <= aud_stat_q;                             // AUD_STAT
            8'hF0: io_q <= {12'd0, gb_stat, br_stat};              // LINK_STAT : [0] E/S prête, [1] délai E/S (rapport 15), [2] graphique prête, [3] délai graphique (rapport 16)
            default: io_q <= 16'h0000;
        endcase
    end

    // LEDs : registre ou debug (étape USB [3:0], erreur USB [4], halted [5])
    //   LED_MODE 2 (mise en route de la carte) : [0] PLL #1 ok (vidéo), [1] PLL #2 ok (USB),
    //   [2] CPU sorti de reset, [3] clignote (~0,7 s) = horloge CPU vivante,
    //   [4] CPU en HALT, [5] le CPU a écrit au moins une fois dans la VRAM (la bannière est partie)
    //   LED_MODE 3 (diagnostic du clavier USB ; chaque LED reste allumée une fois l'étape atteinte, même brièvement) :
    //   [0] PLL USB verrouillée (domaine USB hors reset), [1] ligne vue à l'état J (clavier low-speed branché),
    //   [2] J resté stable 100 ms : le reset du bus commence (étape 1), [3] reset du bus terminé (étape 2),
    //   [4] clavier énuméré (étape 8), [5] la ligne a QUITTÉ l'état J pendant l'attente de connexion (parasites, mauvais contact)
    reg [24:0] hb;
    always @(posedge clk_pix or negedge rst_vid_n)
        if (!rst_vid_n) hb <= 25'd0; else hb <= hb + 25'd1;
    reg j_seen;                               // la ligne a été vue à l'état J au moins une fois (LED_MODE 3)
    always @(posedge clk_pix or negedge rst_pix_n)
        if (!rst_pix_n) j_seen <= 1'b0; else if (line_j) j_seen <= 1'b1;
    // LED_MODE 3 : drapeaux « sticky » (restent allumés une fois l'étape atteinte, même brièvement)
    reg s_conn, s_rst, s_enum, j_glitch;
    always @(posedge clk_pix or negedge rst_pix_n)
        if (!rst_pix_n) begin s_conn <= 1'b0; s_rst <= 1'b0; s_enum <= 1'b0; j_glitch <= 1'b0; end
        else begin
            if (step_s2 >= 4'd1) s_conn <= 1'b1;
            if (step_s2 >= 4'd2) s_rst  <= 1'b1;
            if (step_s2 == 4'd8) s_enum <= 1'b1;
            if (j_seen && !s_conn && !line_j) j_glitch <= 1'b1;
        end
    reg vram_seen;
    always @(posedge clk_pix or negedge rst_pix_n)
        if (!rst_pix_n) vram_seen <= 1'b0; else if (vram_we) vram_seen <= 1'b1;
    //   LED_MODE 4 (état de santé : TOUT ALLUMÉ = tout fonctionne ; une LED éteinte désigne le maillon qui manque) :
    //   [0] PLL vidéo verrouillée, [1] PLL USB verrouillée (en synthèse, sans hôte USB local : suit le reset du CPU,
    //   voir im1r_top), [2] CPU en marche (sorti du reset, pas en HALT),
    //   [3] SDRAM initialisée, [4] le moniteur a écrit dans la VRAM (bannière affichée), [5] clavier USB énuméré.
    //   Dès qu'un programme écrit dans LEDS (0xF030, ex. W F030 003F), les LEDs lui appartiennent jusqu'au prochain reset.
    wire [5:0] leds_ok = {s_enum, vram_seen, sdr_init, rst_pix_n & ~halted, rst_usb_n, rst_vid_n};
    assign leds = (LED_MODE == 4) ? (leds_set ? leds_reg : leds_ok) :
                  (LED_MODE == 0) ? leds_reg :
                  (LED_MODE == 1) ? {halted, err_s[1], step_s2} :
                  (LED_MODE == 3) ? {j_glitch, s_enum, s_rst, s_conn, j_seen, rst_usb_n} :
                                    {vram_seen, halted, hb[24], rst_pix_n, rst_usb_n, rst_vid_n};

    // ======================= microSD (SPI) =======================
    im1r_sdspi u_sd (
        .clk(clk_pix), .rst_n(rst_pix_n), .start(sd_start), .tx(sd_tx), .fast(sd_fast_r),
        .busy(sd_busy), .rx(sd_rx), .sck(sd_sck), .mosi(sd_mosi), .miso(sd_miso));
    // séquenceur des mots : busy passe à 1 le cycle qui suit le lancement, donc « !sd_busy » dans
    // l'état 1 ou 2 veut dire « l'octet en cours est arrivé »
    reg sw_wait;                          // 1 = lancé à ce cycle : sd_busy n'est pas encore monté
    always @(posedge clk_pix or negedge rst_pix_n) begin
        if (!rst_pix_n) begin sw_st <= 2'd0; sd_word <= 16'hFFFF; sw_wait <= 1'b0; end
        else begin
            sw_wait <= sw_start;
            if (!sw_wait) case (sw_st)
                2'd0: if (sw_start) sw_st <= 2'd1;
                2'd1: if (!sd_busy) begin sd_word[15:8] <= sd_rx; sw_st <= 2'd2; end   // octet haut ; le bas part (sw_start)
                2'd2: if (!sd_busy) begin sd_word[7:0]  <= sd_rx; sw_st <= 2'd0; end
                default: sw_st <= 2'd0;
            endcase
        end
    end
    assign sd_cs = sd_cs_r;

    // ======================= UART =======================
    im1r_uart #(.CLKS_PER_BIT(UART_CPB)) u_uart (
        .clk(clk_pix), .rst_n(rst_pix_n),
        .tx_data(d_wdata[7:0]), .tx_start(uart_start), .tx_ready(uart_ready), .tx(uart_tx),
        .rx(uart_rx), .rx_data(uart_rdata), .rx_valid(uart_valid), .rx_clear(uart_clr)
    );

    // ======================= Vidéo =======================
    im1r_video #(.FONT_HEX(FONT_HEX), .CPU_VIDEO(CPU_VIDEO)) u_video (
        .clk(clk_pix), .rst_n(rst_vid_n),
        .vram_addr(vid_addr), .vram_q(vid_q),
        .cursor_pos(cursor_pos), .cursor_ctrl(cursor_ctrl),
        .gfx_mode(gfx_mode), .gfx_colors(gfx_colors), .gfx_attr(gfx_attr), .gfx_fb4(gfx_fb4), .ext_addr(vid_ext_addr), .ext_q(vid_ext_q), .vf_go(vf_go), .vf_line(vf_line),
        .pal_en(pal_en), .pal_we(pal_we), .pal_wa(pal_wa), .pal_wd(d_wdata[11:0]), .pal_rq(pal_rq),
        .attr_addr(vid_attr_addr), .attr_q(vid_attr_q), .vframe(vframe),
        .tmds_r(tmds_r), .tmds_g(tmds_g), .tmds_b(tmds_b)
    );

    // ======================= Son (I2S) =======================
    // Étape 4 (rapport 15) : si REMOTE_MASK[7] = 1, le son est sur la carte E/S : la carte CPU n'a plus de FIFO (1 bloc BSRAM
    // de moins) ni d'émetteur I2S, et ses 4 broches du son restent à 0 (ampli éteint).
    generate if (!REMOTE_MASK[7]) begin : g_aud
        im1r_audio u_audio (
            .clk(clk_pix), .rst_clk_n(rst_vid_n), .rst_n(rst_pix_n),
            .ctrl_we(io_we & (d_addr[7:0] == 8'h70)), .ctrl_wdata(d_wdata[7:0]),
            .data_we(io_we & (d_addr[7:0] == 8'h71)), .data_wdata(d_wdata),
            .stat_re(io_re & (d_addr[7:0] == 8'h72)),
            .ctrl_q(aud_ctrl_q), .stat_q(aud_stat_q),
            .bclk(i2s_bclk), .ws(i2s_ws), .din(i2s_din), .pa_en(pa_en)
        );
    end else begin : g_noaud
        assign aud_ctrl_q = 8'h00;
        assign aud_stat_q = 16'h0000;
        assign i2s_bclk   = 1'b0;
        assign i2s_ws     = 1'b0;
        assign i2s_din    = 1'b0;
        assign pa_en      = 1'b0;
    end endgenerate

    // ======================= Hôte USB (domaine 12 MHz) =======================
    wire        x_go, x_done, x_busy;
    wire [1:0]  x_cmd;
    wire [6:0]  x_addr;
    wire [3:0]  x_ep;
    wire [63:0] x_setup;
    wire [2:0]  x_res, x_rd_idx;
    wire [3:0]  x_rlen;
    wire [7:0]  x_rd_byte;
    wire        tx_go, eop_go, tx_busy, bus_reset;
    wire [3:0]  tx_len, tx_idx;
    wire [7:0]  tx_byte;
    wire        rx_active, rx_we, rx_done, rx_err;
    wire [3:0]  rx_widx, rx_len;
    wire [7:0]  rx_wbyte;

    // Étape 4 : si REMOTE_MASK[0] = 1, le clavier est sur la carte E/S : l'hôte USB local est tenu en reset (ses broches restent
    // relâchées, oe = 0) et la synthèse en retire la logique. REMOTE_MASK[0] = 0 : comme avant.
    wire rst_usb_loc_n = rst_usb_n & ~REMOTE_MASK[0];
    im1r_usb_phy u_usb_phy (
        .clk(clk_usb), .rst_n(rst_usb_loc_n),
        .dp_i(usb_dp_i), .dm_i(usb_dm_i), .dp_o(usb_dp_o), .dm_o(usb_dm_o), .oe(usb_oe),
        .tx_go(tx_go), .tx_len(tx_len), .tx_idx(tx_idx), .tx_byte(tx_byte),
        .eop_go(eop_go), .bus_reset(bus_reset), .tx_busy(tx_busy),
        .rx_active(rx_active), .rx_we(rx_we), .rx_widx(rx_widx), .rx_wbyte(rx_wbyte),
        .rx_done(rx_done), .rx_len(rx_len), .rx_err(rx_err),
        .line_j(line_j), .line_se0(line_se0)
    );

    im1r_usb_xact u_usb_xact (
        .clk(clk_usb), .rst_n(rst_usb_loc_n),
        .x_go(x_go), .x_cmd(x_cmd), .x_addr(x_addr), .x_ep(x_ep), .x_setup(x_setup),
        .x_done(x_done), .x_res(x_res), .x_rlen(x_rlen), .x_rd_idx(x_rd_idx), .x_rd_byte(x_rd_byte),
        .x_busy(x_busy),
        .tx_go(tx_go), .tx_len(tx_len), .tx_idx(tx_idx), .tx_byte(tx_byte), .eop_go(eop_go),
        .tx_busy(tx_busy), .rx_active(rx_active), .rx_we(rx_we), .rx_widx(rx_widx),
        .rx_wbyte(rx_wbyte), .rx_done(rx_done), .rx_len(rx_len), .rx_err(rx_err)
    );

    im1r_usb_kbd #(.MS_TICKS(USB_MS_TICKS), .POLL_MS(USB_POLL_MS)) u_usb_kbd (
        .clk(clk_usb), .rst_n(rst_usb_loc_n),
        .x_go(x_go), .x_cmd(x_cmd), .x_addr(x_addr), .x_ep(x_ep), .x_setup(x_setup),
        .x_done(x_done), .x_res(x_res), .x_rlen(x_rlen), .x_rd_idx(x_rd_idx), .x_rd_byte(x_rd_byte),
        .bus_reset(bus_reset), .line_j(line_j), .line_se0(line_se0),
        .ev_data(ev_data), .ev_tgl(ev_tgl), .ev_ack_tgl(ev_ack),
        .step(usb_step), .enumerated(usb_enum), .err_seen(usb_err)
    );
endmodule


// =============================================================================
// 12. Sommet pour la Tang Nano 20K (GW2AR-LV18QN88C8/I7)
// =============================================================================
//  Horloges :
//    27 MHz → rPLL #1 → 126 MHz (série TMDS) → CLKDIV ÷5 → 25,2 MHz (pixel + CPU)
//    27 MHz → rPLL #2 → 12 MHz (USB low-speed) : en SIMULATION seulement (voir « Hôte USB local » plus bas)
//  Les paramètres des rPLL suivent le calcul de Gowin :
//    f_out = 27 × (FBDIV_SEL+1) / (IDIV_SEL+1) ; VCO = f_out × ODIV_SEL
//    #1 : 27 × 14 / 3 = 126 MHz, VCO = 504 MHz
//    #2 : 27 × 4 / 9  = 12 MHz,  VCO = 768 MHz (PFD 3 MHz)
//  → À REVÉRIFIER avec l'IP Core Generator de ta version de Gowin EDA.
//
//  Reset : CPU/vidéo = PLL #1 verrouillée ET S1 relâché ; domaine USB = PLL #2 verrouillée ET S1 relâché.
//  (le CPU n'attend plus la PLL USB : voir « Resets synchronisés »)
//  La vidéo et le CLKDIV ne dépendent que des PLLs : l'image reste stable
//  pendant un appui sur S1.
//
//  Hôte USB local (rapport 16 §5.6) : depuis l'étape 3 du rapport 15, le clavier est branché sur la carte E/S et l'hôte
//  USB de la carte CPU ne sert plus. Ses broches 41/42 servent maintenant aux fils de la carte graphique. Les ports
//  usb_dp / usb_dm, la PLL #2 (pll_usb) et l'horloge clk_usb n'existent donc QUE si IM1_SIM est défini et IM1_NO_LOCAL_USB
//  ne l'est pas (les anciens bancs, qui câblent .usb_dp, compilent sans changement). En synthèse (et en simulation avec
//  -DIM1_NO_LOCAL_USB, la « vue de synthèse » du banc tb_top_sansusb) : clk_usb = 0, lignes USB au repos, hôte tenu en
//  reset : la synthèse le retire, et une rPLL est libérée.
//
//  Carte graphique (rapport 16) : fils bus_req_gfx (72), bus_ack_gfx (71), bus_rdy_n_gfx (41) ; AD, WE, CLK et RST_N sont
//  ceux du bus partagé de la carte E/S.
//  Étape 11 (rapport 16 §16) : CPU_VIDEO = 0 → la carte CPU n'affiche plus (la carte graphique le fait) : plus de police, de
//  tampon de ligne, d'attributs ni de TMDS dans im1r_core, plus d'OSER10 ni de TLVDS_OBUF ici ; les 8 broches HDMI (33-40)
//  sont libres. La rPLL #1 RESTE : elle fabrique clk_pix (126 MHz ÷ 5 = 25,2 MHz), seule sa sortie série ne sert plus à rien.
//  Macro IM1R_NO_HDMI (synthèse seulement, voir outils/gw_build_cpu.sh) : les ports tmds_* n'existent plus dans le sommet
//  (le .cst n'a alors plus les lignes des broches 33-40) et CPU_VIDEO vaut 0 par défaut. Sans la macro (simulation, et
//  synthèse CPU_VIDEO = 1) les ports existent ; avec CPU_VIDEO = 0 ils sont tenus à 0.
`ifdef IM1_SIM
 `ifndef IM1_NO_LOCAL_USB
  `define IM1R_USB_LOCAL                     // macro locale à im1r_top (retirée par `undef à la fin du module)
 `endif
`endif
module im1r_top #(
    parameter MONITOR_HEX = "monitor_ref.hex",
    parameter EXT_HEX     = "monitor_ext.hex",
    parameter FONT_HEX    = "font_ref.hex",
    parameter LED_MODE    = 4,               // 0 : LEDS = registre ; 4 : état de santé (voir im1r_core)
    parameter [15:0] REMOTE_MASK = 16'h0399, // rapport 15, étape 5 : clavier (0xF00x), LEDs/boutons (0xF03x), UART (0xF04x), son (0xF07x), USB_PORTS (0xF08x) et registres de test (0xF09x) sur la carte E/S
                                             //   (étape 4 : 16'h0299, sans 0xF08x ; étape 3 : 16'h0219, son sur la carte CPU ; étape 2 : 16'h0218, clavier aussi ; étape 1 : 16'h0208 ; tout local comme avant : 16'h0000)
    parameter [15:0] REMOTE_SAFE = 16'h0191, // une lecture ratée de l'UART, du clavier, du son ou de USB_PORTS (carte absente) rend « rien reçu, émetteur libre » / « aucune touche » / « FIFO vide » / « rien de branché » au lieu de 0xFFFF (étape 4 : 16'h0091)
    parameter BUS_RX_NEG  = 1,               // 1 : réponses de la carte E/S prises sur le front descendant (changer si link_test échoue)
    // carte graphique (rapport 16 §5.5) : registres 0xF0Ax/0xF0Bx, miroir vidéo et fenêtre 0xE000
    parameter [15:0] GFX_MASK   = 16'h0C00,  // registres 0xF0A0–0xF0BF sur la carte graphique
    parameter [2:0]  GFX_MIRROR = 3'b111,    // étape 8 : 3'b111 (VRAM + registres vidéo, attributs, BANK0/BANK1 + fenêtres de l'image 4 bits) ; étapes 2-7 : 3'b001
    parameter        GFX_WIN    = 1,         // étape 3 : 1 = fenêtre 0xE000–0xEFFF sur la SDRAM de la carte graphique (0 : fenêtre absente, lecture 0)
    parameter        CPU_RAPIDE = `IM1R_RAPIDE_DEFAUT,   // Irchystem, rapport 03 : 1 = nouveau cœur et code en SDRAM, 0 = ancien cœur
`ifdef IM1R_NO_HDMI
    parameter        CPU_VIDEO  = 0,         // étape 11 : 1 = la carte CPU affiche (HDMI), 0 = la carte graphique affiche seule
`else
    parameter        CPU_VIDEO  = 1,
`endif
    // Cache de données (avec CPU_RAPIDE = 1) : 1 BSRAM de plus. Avec CPU_VIDEO = 1, les 46 BSRAM sont déjà prises
    // (44 + 2 du cache d'instructions) : pas de cache de données par défaut.
    parameter        CACHE_DONNEES = (CPU_VIDEO == 0) ? 1 : 0
) (
    input  wire       clk27,            // quartz 27 MHz (broche 4)
    input  wire       s1,               // bouton S1 = reset (actif haut)
    input  wire       s2,               // bouton S2 (actif haut)
    output wire [5:0] led_n,            // LEDs actives à l'état bas
    output wire       ws2812,           // LED RGB WS2812 de la carte (broche 79) : maintenue éteinte
    output wire       uart_tx,          // vers le BL616 (USB-C de la carte)
    input  wire       uart_rx,
    output wire       sd_clk,           // microSD : horloge SPI (broche 83)
    output wire       sd_cmd,           //          MOSI (broche 82)
    input  wire       sd_dat0,          //          MISO (broche 84)
    output wire       sd_dat3,          //          CS, actif bas (broche 81)
`ifdef IM1R_USB_LOCAL
    inout  wire       usb_dp,           // connecteur USB-A soudé (2 × 15 kΩ vers GND) : SIMULATION seulement (voir l'en-tête)
    inout  wire       usb_dm,
`endif
`ifndef IM1R_NO_HDMI
    output wire       tmds_clk_p, tmds_clk_n,
    output wire [2:0] tmds_d_p, tmds_d_n,  // [0] bleu, [1] vert, [2] rouge
`endif
    output wire       hp_bck,           // ampli MAX98357A de la carte : BCLK (broche 56)
    output wire       hp_ws,            //   LRCLK / WS (broche 55)
    output wire       hp_din,           //   DIN (broche 54)
    output wire       pa_en,            //   SD_MODE : 1 = ampli allumé (broche 51)
    // ---- SDRAM intégrée à la puce : noms RÉSERVÉS par Gowin (ni .cst ni renommage), rapport 08 §3.1 ----
    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_wen_n,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    output wire [3:0]  O_sdram_dqm,
    inout  wire [31:0] IO_sdram_dq,
    // ---- bus partagé vers les cartes filles (rapport 15 §5.3) ----
    output wire        bus_clk,          // broche 77 : clk_pix INVERSÉE (la carte E/S échantillonne au milieu des données)
    output wire        bus_rst_n,        // broche 73 : reset de tout le système
    output wire        bus_we,           // broche 74
    inout  wire [7:0]  bus_ad,           // broches 75, 27, 28, 25, 26, 29, 30, 31
    output wire        bus_req_es,       // broche 80
    input  wire        bus_ack_es,       // broche 86 (tirage interne vers le bas)
    input  wire        bus_rdy_n_es,     // broche 48 (tirage interne vers le haut : carte absente = pas prête)
    // ---- fils de la carte graphique (rapport 16 §5.6) : vers ses broches 80, 86, 48 ; JAMAIS vers 71/72 de la carte E/S ----
    output wire        bus_req_gfx,      // broche 72
    input  wire        bus_ack_gfx,      // broche 71 (tirage interne vers le bas)
    input  wire        bus_rdy_n_gfx     // broche 41 (tirage interne vers le haut : carte absente = pas prête)
);
    // ---------------- PLL #1 : 126 MHz ----------------
    wire clk_ser, lock1;
    rPLL pll_tmds (
        .CLKOUT(clk_ser), .LOCK(lock1), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKIN(clk27), .CLKFB(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
    defparam pll_tmds.FCLKIN = "27";
    defparam pll_tmds.DYN_IDIV_SEL = "false";
    defparam pll_tmds.IDIV_SEL = 2;
    defparam pll_tmds.DYN_FBDIV_SEL = "false";
    defparam pll_tmds.FBDIV_SEL = 13;
    defparam pll_tmds.DYN_ODIV_SEL = "false";
    defparam pll_tmds.ODIV_SEL = 4;
    defparam pll_tmds.PSDA_SEL = "0000";
    defparam pll_tmds.DYN_DA_EN = "true";
    defparam pll_tmds.DUTYDA_SEL = "1000";
    defparam pll_tmds.CLKOUT_FT_DIR = 1'b1;
    defparam pll_tmds.CLKOUTP_FT_DIR = 1'b1;
    defparam pll_tmds.CLKOUT_DLY_STEP = 0;
    defparam pll_tmds.CLKOUTP_DLY_STEP = 0;
    defparam pll_tmds.CLKFB_SEL = "internal";
    defparam pll_tmds.CLKOUT_BYPASS = "false";
    defparam pll_tmds.CLKOUTP_BYPASS = "false";
    defparam pll_tmds.CLKOUTD_BYPASS = "false";
    defparam pll_tmds.DYN_SDIV_SEL = 2;
    defparam pll_tmds.CLKOUTD_SRC = "CLKOUT";
    defparam pll_tmds.CLKOUTD3_SRC = "CLKOUT";
    defparam pll_tmds.DEVICE = "GW2AR-18C";

    // ---------------- 126 MHz ÷ 5 = 25,2 MHz ----------------
    wire clk_pix;
    CLKDIV u_clkdiv (.RESETN(lock1), .HCLKIN(clk_ser), .CLKOUT(clk_pix), .CALIB(1'b1));
    defparam u_clkdiv.DIV_MODE = "5";
    defparam u_clkdiv.GSREN = "false";

`ifdef IM1R_USB_LOCAL
    // ---------------- PLL #2 : 12 MHz (simulation seulement) ----------------
    wire clk_usb, lock2;
    rPLL pll_usb (
        .CLKOUT(clk_usb), .LOCK(lock2), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKIN(clk27), .CLKFB(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
    defparam pll_usb.FCLKIN = "27";
    defparam pll_usb.DYN_IDIV_SEL = "false";
    defparam pll_usb.IDIV_SEL = 8;   // ÷9 : 27/9 = 3 MHz (PFD)
    defparam pll_usb.DYN_FBDIV_SEL = "false";
    defparam pll_usb.FBDIV_SEL = 3;  // ×4 : 12 MHz en sortie
    defparam pll_usb.DYN_ODIV_SEL = "false";
    defparam pll_usb.ODIV_SEL = 64;  // VCO = 12 x 64 = 768 MHz
    defparam pll_usb.PSDA_SEL = "0000";
    defparam pll_usb.DYN_DA_EN = "true";
    defparam pll_usb.DUTYDA_SEL = "1000";
    defparam pll_usb.CLKOUT_FT_DIR = 1'b1;
    defparam pll_usb.CLKOUTP_FT_DIR = 1'b1;
    defparam pll_usb.CLKOUT_DLY_STEP = 0;
    defparam pll_usb.CLKOUTP_DLY_STEP = 0;
    defparam pll_usb.CLKFB_SEL = "internal";
    defparam pll_usb.CLKOUT_BYPASS = "false";
    defparam pll_usb.CLKOUTP_BYPASS = "false";
    defparam pll_usb.CLKOUTD_BYPASS = "false";
    defparam pll_usb.DYN_SDIV_SEL = 2;
    defparam pll_usb.CLKOUTD_SRC = "CLKOUT";
    defparam pll_usb.CLKOUTD3_SRC = "CLKOUT";
    defparam pll_usb.DEVICE = "GW2AR-18C";
`else
    // ---------------- Pas d'hôte USB local : ni PLL #2, ni horloge USB ----------------
    wire clk_usb = 1'b0;
`endif

    // ---------------- Resets synchronisés (assertion asynchrone, relâchement synchrone) ----------------
    // Le CPU (domaine clk_pix) ne dépend QUE de la PLL #1 : si la PLL USB n'accroche pas, le
    // moniteur démarre quand même (écran, UART, LEDs) ; seul le clavier USB est absent.
    wire cpu_ok = lock1 & ~s1;
    reg [1:0] rp_vid, rp_sys;
    always @(posedge clk_pix or negedge lock1)
        if (!lock1) rp_vid <= 2'b00; else rp_vid <= {rp_vid[0], 1'b1};
    always @(posedge clk_pix or negedge cpu_ok)
        if (!cpu_ok) rp_sys <= 2'b00; else rp_sys <= {rp_sys[0], 1'b1};
    wire rst_vid_n = rp_vid[1];
    wire rst_pix_n = rp_sys[1];
`ifdef IM1R_USB_LOCAL
    wire usb_ok = lock2 & ~s1;
    reg [1:0] ru;
    always @(posedge clk_usb or negedge usb_ok)
        if (!usb_ok) ru <= 2'b00; else ru <= {ru[0], 1'b1};
    wire rst_usb_n = ru[1];
`else
    // Sans hôte local, rst_usb_n ne sert plus qu'aux LEDs de santé (LED_MODE 4 : LED 1) : elle suit le reset du CPU, pour
    // que « tout allumé = tout va bien » reste vrai. L'hôte, lui, est en reset quoi qu'il arrive : REMOTE_MASK[0] = 1
    // (clavier sur la carte E/S) le tient en reset dans im1r_core ; avec REMOTE_MASK[0] = 0, rst_usb_n = 0 le tient en reset.
    wire rst_usb_n = REMOTE_MASK[0] ? rst_pix_n : 1'b0;
`endif

    // ---------------- Cœur ----------------
    wire [5:0] leds;
    wire       sd_cs;
    wire [9:0] q_r, q_g, q_b;
`ifdef IM1R_USB_LOCAL
    wire       dp_o, dm_o, usb_oe;
`endif
    wire [31:0] sdr_dq_i, sdr_dq_o;
    wire        sdr_dq_oe;
    wire [7:0]  bus_ad_o;
    wire        bus_ad_oe;
    im1r_core #(.MONITOR_HEX(MONITOR_HEX), .EXT_HEX(EXT_HEX), .FONT_HEX(FONT_HEX), .LED_MODE(LED_MODE),
                .REMOTE_MASK(REMOTE_MASK), .REMOTE_SAFE(REMOTE_SAFE), .BUS_RX_NEG(BUS_RX_NEG),
                .GFX_MASK(GFX_MASK), .GFX_MIRROR(GFX_MIRROR), .GFX_WIN(GFX_WIN), .CPU_VIDEO(CPU_VIDEO), .CPU_RAPIDE(CPU_RAPIDE),
                .CACHE_DONNEES(CACHE_DONNEES)) u_core (
        .clk_pix(clk_pix), .rst_pix_n(rst_pix_n), .rst_vid_n(rst_vid_n),
        .clk_usb(clk_usb), .rst_usb_n(rst_usb_n),
        .btn_s2(s2), .leds(leds), .uart_tx(uart_tx), .uart_rx(uart_rx),
        .sd_sck(sd_clk), .sd_mosi(sd_cmd), .sd_cs(sd_cs), .sd_miso(sd_dat0),
`ifdef IM1R_USB_LOCAL
        .usb_dp_i(usb_dp), .usb_dm_i(usb_dm), .usb_dp_o(dp_o), .usb_dm_o(dm_o), .usb_oe(usb_oe),
`else
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(),   // lignes au repos (SE0 : rien de branché)
`endif
        .tmds_r(q_r), .tmds_g(q_g), .tmds_b(q_b),
        .i2s_bclk(hp_bck), .i2s_ws(hp_ws), .i2s_din(hp_din), .pa_en(pa_en),
        .sd_cke(O_sdram_cke), .sd_cs_n(O_sdram_cs_n), .sd_ras_n(O_sdram_ras_n), .sd_cas_n(O_sdram_cas_n),
        .sd_we_n(O_sdram_wen_n), .sd_addr(O_sdram_addr), .sd_ba(O_sdram_ba), .sd_dqm(O_sdram_dqm),
        .sd_dq_i(sdr_dq_i), .sd_dq_o(sdr_dq_o), .sd_dq_oe(sdr_dq_oe),
        .bus_req_es(bus_req_es), .bus_we(bus_we), .bus_ad_o(bus_ad_o), .bus_ad_oe(bus_ad_oe), .bus_ad_i(bus_ad),
        .bus_ack_es(bus_ack_es), .bus_rdy_n_es(bus_rdy_n_es),
        .bus_req_gfx(bus_req_gfx), .bus_ack_gfx(bus_ack_gfx), .bus_rdy_n_gfx(bus_rdy_n_gfx), .halted()
    );
    assign led_n  = ~leds;
    im1r_ws_off u_ws_off (.clk(clk_pix), .rst_n(rst_vid_n), .dout(ws2812));
    assign sd_dat3 = ~sd_cs;                 // CS actif bas ; repos = 1 (carte non sélectionnée)
`ifdef IM1R_USB_LOCAL
    assign usb_dp = usb_oe ? dp_o : 1'bz;    // l'hôte parle, ou relâche la ligne
    assign usb_dm = usb_oe ? dm_o : 1'bz;
`endif

    // ---------------- SDRAM : bus de données bidirectionnel et horloge de la puce ----------------
    // La puce reçoit l'horloge INVERSÉE (décision D7, validée sur la carte le 06/12/2026 par le bitstream sdram/sdt_test).
    assign IO_sdram_dq  = sdr_dq_oe ? sdr_dq_o : 32'bz;
    assign sdr_dq_i     = IO_sdram_dq;
    assign O_sdram_clk  = ~clk_pix;

    // ---------------- Bus vers la carte E/S (rapport 15) et la carte graphique (rapport 16) ----------------
    // Horloge envoyée INVERSÉE, comme pour la SDRAM (D7) : les cartes filles prennent nos données au milieu du bit.
    assign bus_clk   = ~clk_pix;
    assign bus_rst_n = rst_pix_n;
    assign bus_ad    = bus_ad_oe ? bus_ad_o : 8'bz;
`ifdef IM1_SIM
    // Modèle des tirages internes du .cst (PULL_MODE) : sans carte E/S, AD vaut 0xFF, ACK 0 et RDY_N 1 (pas prête)
    pullup   (bus_ad[0]); pullup (bus_ad[1]); pullup (bus_ad[2]); pullup (bus_ad[3]);
    pullup   (bus_ad[4]); pullup (bus_ad[5]); pullup (bus_ad[6]); pullup (bus_ad[7]);
    pulldown (bus_ack_es);
    pullup   (bus_rdy_n_es);
    // idem pour les fils de la carte graphique (rapport 16) : sans elle, ACK_GFX = 0 et RDY_N_GFX = 1 (pas prête)
    pulldown (bus_ack_gfx);
    pullup   (bus_rdy_n_gfx);
`endif

    // ---------------- Sérialisation TMDS + sorties différentielles ----------------
    // OSER10 envoie D0 en premier : le TMDS part bit de poids faible en tête.
    // CPU_VIDEO = 0 : ni OSER10 ni TLVDS_OBUF (q_r, q_g, q_b valent 0 et ne servent à rien) ; sorties tenues à 0 si les ports existent.
`ifndef IM1R_NO_HDMI
    genvar gi;
    generate if (CPU_VIDEO != 0) begin : g_hdmi
        wire [39:0] syms = {10'b1111100000, q_r, q_g, q_b};   // [3] horloge, [2] rouge, [1] vert, [0] bleu
        wire [3:0]  ser;
        for (gi = 0; gi < 4; gi = gi + 1) begin : g_lane
            OSER10 #(.GSREN("false"), .LSREN("true")) u_ser (
                .Q(ser[gi]),
                .D0(syms[gi*10+0]), .D1(syms[gi*10+1]), .D2(syms[gi*10+2]), .D3(syms[gi*10+3]),
                .D4(syms[gi*10+4]), .D5(syms[gi*10+5]), .D6(syms[gi*10+6]), .D7(syms[gi*10+7]),
                .D8(syms[gi*10+8]), .D9(syms[gi*10+9]),
                .PCLK(clk_pix), .FCLK(clk_ser), .RESET(~rst_vid_n)
            );
        end
        TLVDS_OBUF u_obuf_d0  (.I(ser[0]), .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
        TLVDS_OBUF u_obuf_d1  (.I(ser[1]), .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
        TLVDS_OBUF u_obuf_d2  (.I(ser[2]), .O(tmds_d_p[2]), .OB(tmds_d_n[2]));
        TLVDS_OBUF u_obuf_clk (.I(ser[3]), .O(tmds_clk_p),  .OB(tmds_clk_n));
    end else begin : g_nohdmi
        assign tmds_d_p   = 3'b000;
        assign tmds_d_n   = 3'b000;
        assign tmds_clk_p = 1'b0;
        assign tmds_clk_n = 1'b0;
    end endgenerate
`endif
endmodule
`ifdef IM1R_USB_LOCAL
 `undef IM1R_USB_LOCAL
`endif

// =============================================================================
//  im1r_ws_off : maintient éteinte la LED RGB WS2812 de la Tang Nano 20K (broche 79)
// =============================================================================
//  La WS2812 garde la dernière couleur reçue et peut s'allumer toute seule si sa ligne de données
//  flotte ou reçoit des parasites. Ce module lui envoie en boucle UN pixel noir (24 bits à 0), puis
//  laisse la ligne à 0 pendant 2,6 ms (le « reset » de la puce demande au moins 0,28 ms).
//  Un bit dure 31 cycles de clk_pix (25,2 MHz) = 1,23 µs (800 kHz) ; un « 0 » = 10 cycles à 1 (0,40 µs)
//  puis 21 cycles à 0 (0,83 µs), ce qui respecte le gabarit WS2812/WS2812B.
module im1r_ws_off (
    input  wire clk,
    input  wire rst_n,
    output reg  dout
);
    reg [15:0] idle;        // temps de repos entre deux trames
    reg        sending;     // 1 pendant l'envoi des 24 bits
    reg [4:0]  sub;         // position dans le bit (0..30)
    reg [4:0]  nb;          // numéro du bit (0..23)
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin
            idle <= 16'd0; sending <= 1'b0; sub <= 5'd0; nb <= 5'd0; dout <= 1'b0;
        end else if (!sending) begin
            dout <= 1'b0;
            idle <= idle + 16'd1;
            if (idle == 16'hFFFF) begin sending <= 1'b1; sub <= 5'd0; nb <= 5'd0; end
        end else begin
            dout <= (sub < 5'd10);                 // bit 0 : haut 10 cycles, bas 21 cycles
            if (sub == 5'd30) begin
                sub <= 5'd0;
                if (nb == 5'd23) sending <= 1'b0; else nb <= nb + 5'd1;
            end else sub <= sub + 5'd1;
        end
endmodule
