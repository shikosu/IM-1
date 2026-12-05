// =============================================================================
//  IM-1 — banc de test du CPU de RÉFÉRENCE (im1r_cpu)
// =============================================================================
//  Compilation et lancement (depuis la racine du dépôt) :
//    iverilog -g2005 -DIM1_SIM -s tb_cpu_ref -o tb_cpu tb_cpu_ref.v im1_ref.v
//    vvp tb_cpu                 (ajoute +trace pour écrire trace_cpu_ref.txt)
//
//  Ce banc fait deux choses :
//   A) des TESTS DIRIGÉS : les programmes des rapports 01, 02 et 06, plus des
//      cas limites (JALR rd = rs1, opcodes réservés, R0, LUI, SW suivi de
//      l'instruction modifiée…). Chaque test vérifie aussi le NOMBRE DE CYCLES.
//   B) un TEST ALÉATOIRE DIFFÉRENTIEL : la mémoire est remplie d'instructions
//      au hasard ; après CHAQUE instruction, l'état du CPU (PC, R1-R7, Z N C V,
//      nombre de cycles) est comparé à un modèle de l'ISA écrit séparément
//      dans ce banc (tâche iss_step). À la fin, toute la mémoire est comparée.
//
//   C) (phase M1, rapport 08 §3.2) une MÉMOIRE LENTE : la zone 0xA000–0xDFFF baisse
//      d_ready pendant slow_k cycles (ou une durée aléatoire de 1 à 20) à chaque LW/SW.
//      On vérifie : résultats justes, nombre de cycles = cycles rapides + attentes,
//      le CPU ne change RIEN pendant l'attente, et le test différentiel aléatoire
//      (B) est rejoué avec cette mémoire lente.
//
//  Pour tester TON CPU avec ce banc : remplace « im1r_cpu » par le nom de ton
//  module et adapte les noms internes utilisés dans les macros ci-dessous
//  (état, pc, registres, drapeaux).
// =============================================================================
`timescale 1ns/1ps

`define DUT_STATE  dut.state
`define DUT_PC     dut.pc
`define DUT_IR     dut.ir
`define DUT_R(i)   dut.rf[i]
`define DUT_Z      dut.Z
`define DUT_N      dut.N
`define DUT_C      dut.C
`define DUT_V      dut.V
`define ST_FETCH   3'd0
`define ST_EXEC    3'd2
`define ST_MEM     3'd3
`define ST_WB      3'd4
`define ST_HALT    3'd5
`define ST_DIV     3'd6

module tb_cpu_ref;
    reg clk = 1'b0, rst_n = 1'b0;
    always #20 clk = ~clk;                         // 25 MHz

    // ---------------- Mémoire « idéale » : imite une BSRAM double port ----------------
    reg  [15:0] mem [0:65535];
    reg  [15:0] i_q, d_q;
    wire [15:0] ia, da, dw;
    wire        we, re, h;

    wire        d_ready;
    integer     slow_k = 0;           // 0 : mémoire toujours prête ; k > 0 : k cycles d'attente ; -1 : 1 à 20 au hasard
    integer     stall_total = 0;      // cycles où le CPU a réellement attendu (MEM ou FETCH avec d_ready = 0)
    integer     k_sum = 0;            // somme des attentes demandées par la mémoire lente
    integer     kk;
    reg  [4:0]  stall_cnt = 5'd0;

    im1r_cpu dut (.clk(clk), .rst_n(rst_n), .i_addr(ia), .i_data(i_q),
                  .d_addr(da), .d_wdata(dw), .d_we(we), .d_re(re),
                  .d_rdata(d_q), .d_ready(d_ready), .halted(h));

    // Zone lente : 0xA000–0xDFFF (les deux fenêtres SDRAM du rapport 08).
    // d_ready tombe DANS LE CYCLE de la demande (combinatoire), puis reste bas pendant stall_cnt cycles.
    wire slow_zone = (da[15:13] == 3'b101) || (da[15:13] == 3'b110);
    wire slow_req  = (we | re) & slow_zone & (slow_k != 0);
    assign d_ready = ~(slow_req | (stall_cnt != 5'd0));

    always @(posedge clk) begin
        if (!rst_n) stall_cnt <= 5'd0;
        else if (slow_req) begin
            kk = (slow_k > 0) ? slow_k : ($urandom % 20) + 1;
            stall_cnt <= kk - 1;
            k_sum = k_sum + kk;
        end else if (stall_cnt != 5'd0) stall_cnt <= stall_cnt - 5'd1;
    end

    always @(posedge clk) begin
        i_q <= mem[ia];
        if (we) mem[da] <= dw;
        // pendant l'attente, la donnée lue est du bruit : le CPU ne doit pas l'échantillonner trop tôt
        d_q <= d_ready ? mem[da] : $urandom;
    end

    // ---------------- Compteurs ----------------
    integer cycles;            // fronts d'horloge depuis la fin du reset
    integer errors = 0;
    integer tests  = 0;
    always @(posedge clk) if (rst_n) cycles = cycles + 1;
    always @(posedge clk) if (rst_n && !d_ready && (`DUT_STATE == `ST_MEM || `DUT_STATE == `ST_FETCH))
        stall_total = stall_total + 1;

    // Pendant une attente, le CPU ne doit RIEN changer (état, PC, IR, adresse, donnée, registres,
    // drapeaux) et ne doit pas répéter l'impulsion d_we / d_re.
    reg        hold_chk = 1'b0;
    reg [2:0]  hs_state;
    reg [15:0] hs_pc, hs_ir, hs_da, hs_dw, hs_r1, hs_r2, hs_r3, hs_r4, hs_r5, hs_r6, hs_r7;
    reg [3:0]  hs_f;
    integer    hold_err = 0;
    always @(negedge clk) begin
        if (rst_n) begin
            if (hold_chk && (`DUT_STATE !== hs_state || `DUT_PC !== hs_pc || `DUT_IR !== hs_ir ||
                             da !== hs_da || dw !== hs_dw ||
                             `DUT_R(1) !== hs_r1 || `DUT_R(2) !== hs_r2 || `DUT_R(3) !== hs_r3 ||
                             `DUT_R(4) !== hs_r4 || `DUT_R(5) !== hs_r5 || `DUT_R(6) !== hs_r6 ||
                             `DUT_R(7) !== hs_r7 || {`DUT_Z, `DUT_N, `DUT_C, `DUT_V} !== hs_f ||
                             we || re)) begin
                if (hold_err < 5)
                    $display("ECHEC attente : le CPU a bougé pendant d_ready = 0 (état %0d -> %0d, pc %h -> %h, we=%b re=%b)",
                             hs_state, `DUT_STATE, hs_pc, `DUT_PC, we, re);
                hold_err = hold_err + 1;
            end
            hold_chk = !d_ready && (`DUT_STATE == `ST_MEM || `DUT_STATE == `ST_FETCH);
            hs_state = `DUT_STATE; hs_pc = `DUT_PC; hs_ir = `DUT_IR; hs_da = da; hs_dw = dw;
            hs_r1 = `DUT_R(1); hs_r2 = `DUT_R(2); hs_r3 = `DUT_R(3); hs_r4 = `DUT_R(4);
            hs_r5 = `DUT_R(5); hs_r6 = `DUT_R(6); hs_r7 = `DUT_R(7);
            hs_f = {`DUT_Z, `DUT_N, `DUT_C, `DUT_V};
        end else hold_chk = 1'b0;
    end

    // ---------------- Trace optionnelle ----------------
    integer trace_fd = 0;
    reg [2:0] tr_prev;
    always @(negedge clk) begin
        if (trace_fd != 0 && rst_n &&
            ((`DUT_STATE == `ST_FETCH && (tr_prev == `ST_EXEC || tr_prev == `ST_WB || tr_prev == `ST_DIV)) ||
             (`DUT_STATE == `ST_HALT && tr_prev == `ST_EXEC)))
            $fdisplay(trace_fd, "cycle=%0d ir=%h pc=%h R1=%h R2=%h R3=%h R4=%h R5=%h R6=%h R7=%h ZNCV=%b%b%b%b",
                      cycles, `DUT_IR, `DUT_PC, `DUT_R(1), `DUT_R(2), `DUT_R(3), `DUT_R(4),
                      `DUT_R(5), `DUT_R(6), `DUT_R(7), `DUT_Z, `DUT_N, `DUT_C, `DUT_V);
        tr_prev = `DUT_STATE;
    end

    // ---------------- Outils ----------------
    integer k;
    task clear_mem;
        begin for (k = 0; k < 65536; k = k + 1) mem[k] = 16'h0000; end
    endtask

    // Reset, exécution jusqu'au HALT (ou limite), retourne le nombre de cycles
    task run;
        input [255:0] name;
        input integer max_cycles;
        begin
            tests = tests + 1;
            rst_n = 1'b0; cycles = 0; stall_total = 0; k_sum = 0;
            @(negedge clk); @(negedge clk);
            rst_n = 1'b1;
            while (!h && cycles < max_cycles) @(negedge clk);
            if (trace_fd != 0) $fdisplay(trace_fd, "---- fin de %0s : %0d cycles", name, cycles);
            if (!h) begin
                $display("ECHEC %0s : pas de HALT apres %0d cycles", name, cycles);
                errors = errors + 1;
            end
        end
    endtask

    task check16;
        input [255:0] what;
        input [15:0]  got, exp;
        begin
            if (got !== exp) begin
                $display("ECHEC %0s : %h au lieu de %h", what, got, exp);
                errors = errors + 1;
            end
        end
    endtask

    task check_cycles;
        input [255:0] name;
        input integer exp;
        begin
            if (cycles != exp) begin
                $display("ECHEC %0s : %0d cycles au lieu de %0d", name, cycles, exp);
                errors = errors + 1;
            end
        end
    endtask

    // =========================================================================
    //  Modèle de l'ISA (ISS) : exécute UNE instruction, écrit à partir du
    //  rapport 01 sans regarder le code du CPU.
    // =========================================================================
    reg  [15:0] mref [0:65535];
    reg  [15:0] r [0:7];
    reg         fZ, fN, fC, fV, iss_halt;
    reg  [15:0] ipc;
    integer     iss_cyc;
    reg         sw_pend;        // l'instruction précédente était un SW…
    reg  [15:0] sw_addr, sw_old; // …à cette adresse, qui contenait cette valeur
    // statistiques de couverture
    integer cov_fn [0:7];
    integer cov_taken [0:7];
    integer cov_not [0:7];
    integer cov_op [0:15];
    integer cov_md [0:7];       // opcode 0xA : couverture par fn
    integer cov_mdz;            // divisions par zéro exécutées

    integer ka;
    task alu_ref;
        input  [15:0] a, b;
        input  [2:0]  f;
        output [15:0] y;
        reg    [16:0] t;
        begin
            fC = 1'b0; fV = 1'b0;
            case (f)
                3'd0: begin t = a + b; y = t[15:0]; fC = t[16];
                            fV = (a[15] == b[15]) && (y[15] != a[15]); end
                3'd1: begin y = a - b; fC = (a < b);
                            fV = (a[15] != b[15]) && (y[15] != a[15]); end
                3'd2: y = a & b;
                3'd3: y = a | b;
                3'd4: y = a ^ b;
                3'd5: y = a << b[3:0];
                3'd6: y = a >> b[3:0];
                default: begin                     // décalage arithmétique, bit par bit
                    y = a;
                    for (ka = 0; ka < b[3:0]; ka = ka + 1) y = {y[15], y[15:1]};
                end
            endcase
            fZ = (y == 16'd0);
            fN = y[15];
        end
    endtask

    // MUL / DIV (ISA v1.1, rapport 08 §3.5). Écrit avec les opérateurs entiers de Verilog,
    // donc par une autre méthode que le CPU (qui, lui, multiplie sur 17 bits et divise
    // bit par bit). Division : arrondi vers 0 et reste du signe du dividende (comme en C) ;
    // diviseur nul : quotient FFFF, reste = dividende.
    task muldiv_ref;
        input  [2:0]  f;
        input  [15:0] a, b;
        output [15:0] y;
        integer sa, sb, sp, sq, sr;      // « integer » est signé : on garde les calculs signés dans des variables à part
        reg [31:0] up;                   // (mélanger signé et non signé dans une même expression rend TOUT non signé)
        begin
            sa = a[15] ? (a - 65536) : a;
            sb = b[15] ? (b - 65536) : b;
            up = a * b;
            sp = sa * sb;
            case (f)
                3'd0: y = up[15:0];
                3'd1: y = up[31:16];
                3'd2: y = sp[31:16];
                3'd4: y = (b == 16'd0) ? 16'hFFFF : (a / b);
                3'd5: y = (b == 16'd0) ? a        : (a % b);
                3'd6: begin if (b == 16'd0) y = 16'hFFFF; else begin sq = sa / sb; y = sq[15:0]; end end
                3'd7: begin if (b == 16'd0) y = a;        else begin sr = sa % sb; y = sr[15:0]; end end
                default: y = 16'hxxxx;                 // fn = 011 : réservé, jamais appelé
            endcase
        end
    endtask

    task iss_step;
        reg [15:0] ins, npc, a6, a9, a12, y, addr;
        reg [3:0]  op;
        reg [2:0]  rd, s1, s2, fn;
        reg        tk;
        begin
            ins = (sw_pend && sw_addr == ipc) ? sw_old : mref[ipc];   // cf. rapport 02 §6
            sw_pend = 1'b0;
            op = ins[15:12]; rd = ins[11:9]; s1 = ins[8:6]; s2 = ins[5:3]; fn = ins[2:0];
            a6  = {{10{ins[5]}}, ins[5:0]};
            a9  = {{7{ins[8]}},  ins[8:0]};
            a12 = {{4{ins[11]}}, ins[11:0]};
            npc = ipc + 16'd1;
            iss_cyc = iss_cyc + 3;
            cov_op[op] = cov_op[op] + 1;
            case (op)
            4'h0: begin alu_ref(r[s1], r[s2], fn, y); r[rd] = y; cov_fn[fn] = cov_fn[fn] + 1; end
            4'h1: begin alu_ref(r[s1], a6, 3'd0, y); r[rd] = y; end
            4'h2: begin r[rd] = mref[r[s1] + a6]; iss_cyc = iss_cyc + 2; end
            4'h3: begin addr = r[s1] + a6;
                        // cf. rapport 02 §6 : l'instruction suivante lit l'ANCIENNE valeur, sauf si le SW
                        // a dû attendre (zone lente) : le FETCH est alors refait après l'écriture
                        sw_pend = !((addr[15:13] == 3'b101 || addr[15:13] == 3'b110) && slow_k != 0);
                        sw_addr = addr; sw_old = mref[addr];
                        mref[addr] = r[rd]; end
            4'h4: r[rd] = {8'h00, ins[7:0]};
            4'h5: r[rd] = {ins[7:0], r[rd][7:0]};
            4'h6: begin
                case (rd)
                    3'd0: tk = 1'b1;           3'd1: tk = fZ;
                    3'd2: tk = !fZ;            3'd3: tk = (fN != fV);
                    3'd4: tk = (fN == fV);     3'd5: tk = fC;
                    3'd6: tk = !fC;            default: tk = !fZ && (fN == fV);
                endcase
                if (tk) begin npc = npc + a9; cov_taken[rd] = cov_taken[rd] + 1; end
                else cov_not[rd] = cov_not[rd] + 1;
            end
            4'h7: begin r[7] = npc; npc = npc + a12; end
            4'h8: begin y = r[s1] + a6; r[rd] = npc; npc = y; end
            4'hA: begin
                if (fn == 3'd3) iss_halt = 1'b1;       // fn réservé → HALT
                else begin
                    muldiv_ref(fn, r[s1], r[s2], y);
                    cov_md[fn] = cov_md[fn] + 1;
                    if (fn[2]) begin                   // (avant d'écrire rd : rd peut être égal à rs2)
                        if (r[s2] == 16'd0) cov_mdz = cov_mdz + 1;
                        else iss_cyc = iss_cyc + 17;   // 16 itérations + 1 cycle d'écriture
                    end
                    r[rd] = y;
                end
            end
            default: iss_halt = 1'b1;
            endcase
            r[0] = 16'h0000;
            if (!iss_halt) ipc = npc; else ipc = npc;   // le CPU a déjà fait PC+1 en DECODE
        end
    endtask

    // Comparaison CPU / modèle après chaque instruction
    reg [2:0] dprev;
    reg       diff_on = 1'b0;
    integer   diff_instr, diff_err;
    always @(negedge clk) begin
        if (diff_on && rst_n &&
            ((`DUT_STATE == `ST_FETCH && (dprev == `ST_EXEC || dprev == `ST_WB || dprev == `ST_DIV)) ||
             (`DUT_STATE == `ST_HALT && dprev == `ST_EXEC))) begin
            iss_step;
            diff_instr = diff_instr + 1;
            if (`DUT_PC !== ipc || `DUT_R(1) !== r[1] || `DUT_R(2) !== r[2] || `DUT_R(3) !== r[3] ||
                `DUT_R(4) !== r[4] || `DUT_R(5) !== r[5] || `DUT_R(6) !== r[6] || `DUT_R(7) !== r[7] ||
                {`DUT_Z, `DUT_N, `DUT_C, `DUT_V} !== {fZ, fN, fC, fV} || (cycles - stall_total) != iss_cyc ||
                ((`DUT_STATE == `ST_HALT) != iss_halt)) begin
                if (diff_err < 5)
                    $display("DIFF instr %0d ir=%h : CPU pc=%h R1..7=%h %h %h %h %h %h %h ZNCV=%b%b%b%b cyc=%0d | modele pc=%h R1..7=%h %h %h %h %h %h %h ZNCV=%b%b%b%b cyc=%0d",
                        diff_instr, `DUT_IR, `DUT_PC, `DUT_R(1), `DUT_R(2), `DUT_R(3), `DUT_R(4), `DUT_R(5),
                        `DUT_R(6), `DUT_R(7), `DUT_Z, `DUT_N, `DUT_C, `DUT_V, cycles,
                        ipc, r[1], r[2], r[3], r[4], r[5], r[6], r[7], fZ, fN, fC, fV, iss_cyc);
                diff_err = diff_err + 1;
                // on recale le modèle sur le CPU pour ne pas cascader les erreurs
                ipc = `DUT_PC; iss_cyc = cycles - stall_total;
                r[1] = `DUT_R(1); r[2] = `DUT_R(2); r[3] = `DUT_R(3); r[4] = `DUT_R(4);
                r[5] = `DUT_R(5); r[6] = `DUT_R(6); r[7] = `DUT_R(7);
                fZ = `DUT_Z; fN = `DUT_N; fC = `DUT_C; fV = `DUT_V;
            end
        end
        dprev = `DUT_STATE;
    end

    // Génère une instruction aléatoire (répartition choisie pour couvrir l'ISA)
    function [15:0] rnd_instr;
        input integer dummy;
        integer p;
        reg [15:0] w;
        begin
            p = $urandom % 1000;
            w = $urandom;
            if      (p < 200) rnd_instr = {4'h0, w[11:0]};                 // ALU
            else if (p < 360) rnd_instr = {4'h1, w[11:0]};                 // ADDI
            else if (p < 430) rnd_instr = {4'h2, w[11:0]};                 // LW
            else if (p < 500) rnd_instr = {4'h3, w[11:0]};                 // SW
            else if (p < 590) rnd_instr = {4'h4, w[11:9], 1'b0, w[7:0]};   // LLI
            else if (p < 670) rnd_instr = {4'h5, w[11:9], 1'b0, w[7:0]};   // LUI
            else if (p < 860) rnd_instr = {4'h6, w[11:9], {4{w[8]}}, w[4:0]};  // Bcc, petits sauts
            else if (p < 900) rnd_instr = {4'h7, {6{w[11]}}, w[5:0]};      // JAL, petits sauts
            else if (p < 960) rnd_instr = {4'hA, w[11:3],                   // MUL/DIV ; fn = 011 (réservé) rare,
                                           (w[2:0] == 3'd3 && w[15:13] != 3'd0) ? 3'd7 : w[2:0]};  // sinon le programme s'arrête
            else if (p < 997) rnd_instr = {4'h8, w[11:0]};                 // JALR
            else if (p < 998) rnd_instr = {4'h9, w[11:9], 9'd0};           // SYS : HALT/réservés
            else              rnd_instr = {4'hB + (w[15:13] % 3'd5), w[11:0]}; // réservés B..F
        end
    endfunction

    // Test aléatoire différentiel : nprog programmes comparés au modèle après CHAQUE instruction
    integer tt;
    task random_diff;
        input integer nprog;
        input integer maxcyc;
        begin
            diff_instr = 0; diff_err = 0;
            for (tt = 0; tt < nprog; tt = tt + 1) begin
                for (k = 0; k < 65536; k = k + 1) begin
                    mem[k] = rnd_instr(0);
                    mref[k] = mem[k];
                end
                for (k = 0; k < 8; k = k + 1) r[k] = 16'h0000;
                fZ = 0; fN = 0; fC = 0; fV = 0; iss_halt = 0; ipc = 16'h0000; iss_cyc = 0; sw_pend = 0;
                diff_on = 1'b0;
                rst_n = 1'b0; cycles = 0; stall_total = 0; k_sum = 0;
                @(negedge clk); @(negedge clk);
                diff_on = 1'b1;
                rst_n = 1'b1;
                while (!h && cycles < maxcyc) @(negedge clk);
                // on termine l'instruction en cours avant d'arrêter la comparaison
                while (!h && `DUT_STATE != `ST_FETCH) @(negedge clk);
                @(negedge clk); @(negedge clk);
                diff_on = 1'b0;
                for (k = 0; k < 65536; k = k + 1)
                    if (mem[k] !== mref[k]) begin
                        if (diff_err < 5) $display("DIFF memoire [%h] : CPU %h, modele %h", k[15:0], mem[k], mref[k]);
                        diff_err = diff_err + 1;
                    end
            end
        end
    endtask

    // Un test MUL/DIV : R4 = FFFF + FFFF met N et C à 1, puis R1 = a, R2 = b, R3 = a OP b, HALT.
    // On compare R3 au modèle, on vérifie que les drapeaux n'ont PAS bougé (décision D5)
    // et que la durée est exacte : 8 instructions, plus 17 cycles si c'est une vraie division.
    reg [15:0] mdv [0:32767];                      // build/md_vectors.hex : fn, a, b, résultat (outils/test_muldiv_emu.py)
    initial $readmemh("build/md_vectors.hex", mdv);
    integer md_n;
    task md_test;                                  // le résultat attendu vient du modèle de ce banc
        input [2:0]  f;
        input [15:0] a, b;
        reg   [15:0] y;
        begin
            muldiv_ref(f, a, b, y);
            md_run(f, a, b, y);
        end
    endtask

    task md_run;                                   // le résultat attendu est donné (vecteurs de l'émulateur Python)
        input [2:0]  f;
        input [15:0] a, b, y;
        begin
            mem[0] = 16'h183F;                     // ADDI R4, R0, -1      R4 = FFFF
            mem[1] = 16'h0920;                     // ADD  R4, R4, R4      FFFE, N = 1, C = 1
            mem[2] = 16'h4200 | a[7:0];            // LLI  R1, a[7:0]
            mem[3] = 16'h5200 | a[15:8];           // LUI  R1, a[15:8]
            mem[4] = 16'h4400 | b[7:0];            // LLI  R2, b[7:0]
            mem[5] = 16'h5400 | b[15:8];           // LUI  R2, b[15:8]
            mem[6] = 16'hA650 | f;                 // OP   R3, R1, R2
            mem[7] = 16'h9000;                     // HALT
            run("MD", 400);
            md_n = md_n + 1;
            if (`DUT_R(3) !== y) begin
                $display("ECHEC MD fn=%0d a=%h b=%h : R3 = %h au lieu de %h", f, a, b, `DUT_R(3), y);
                errors = errors + 1;
            end
            if ({`DUT_Z, `DUT_N, `DUT_C, `DUT_V} !== 4'b0110) begin
                $display("ECHEC MD fn=%0d a=%h b=%h : les drapeaux ont change (ZNCV=%b%b%b%b)", f, a, b,
                         `DUT_Z, `DUT_N, `DUT_C, `DUT_V);
                errors = errors + 1;
            end
            if (cycles != 8*3 + ((f[2] && b != 16'd0) ? 17 : 0)) begin
                $display("ECHEC MD fn=%0d a=%h b=%h : %0d cycles", f, a, b, cycles);
                errors = errors + 1;
            end
            if (`DUT_R(1) !== a || `DUT_R(2) !== b || `DUT_R(4) !== 16'hFFFE) begin
                $display("ECHEC MD fn=%0d a=%h b=%h : un operande a ete modifie", f, a, b);
                errors = errors + 1;
            end
        end
    endtask

    // =========================================================================
    //  Programme principal
    // =========================================================================
    integer t, n, seed_dummy, slow_err0, md_err0, mi, mj, ifn, mv;
    reg [15:0] md_val [0:15];
    reg [15:0] md_a, md_b;
    initial begin
        if ($test$plusargs("trace")) trace_fd = $fopen("trace_cpu_ref.txt", "w");
        for (k = 0; k < 8;  k = k + 1) begin cov_fn[k] = 0; cov_taken[k] = 0; cov_not[k] = 0; end
        for (k = 0; k < 16; k = k + 1) cov_op[k] = 0;
        for (k = 0; k < 8;  k = k + 1) cov_md[k] = 0;
        cov_mdz = 0;

        // ---------- T1 : « H » dans la VRAM (rapport 01, programme 1, HALT au lieu de B -1) ----------
        clear_mem;
        mem[0] = 16'h4400;   // LLI R2, 0x00
        mem[1] = 16'h5480;   // LUI R2, 0x80      R2 = 0x8000
        mem[2] = 16'h4248;   // LLI R1, 0x48      'H'
        mem[3] = 16'h520F;   // LUI R1, 0x0F      R1 = 0x0F48
        mem[4] = 16'h3280;   // SW  R1, 0(R2)
        mem[5] = 16'h9000;   // HALT
        run("T1 hello", 1000);
        check16("T1 mem[8000]", mem[16'h8000], 16'h0F48);
        check_cycles("T1 hello", 6*3);

        // ---------- T2 : boucle décomptée (rapport 01, programme 2) ----------
        clear_mem;
        mem[0] = 16'h420A;   // LLI  R1, 10
        mem[1] = 16'h127F;   // ADDI R1, R1, -1
        mem[2] = 16'h65FE;   // BNE  -2
        mem[3] = 16'h9000;   // HALT
        run("T2 boucle", 1000);
        check16("T2 R1", `DUT_R(1), 16'h0000);
        check_cycles("T2 boucle", 3 + 10*6 + 3);

        // ---------- T3 : appel de putc v0 (rapport 06 §4) ----------
        clear_mem;
        mem[16'h0000] = 16'h4248;  // LLI R1, 'H'
        mem[16'h0001] = 16'h70FE;  // JAL putc
        mem[16'h0002] = 16'h4269;  // LLI R1, 'i'
        mem[16'h0003] = 16'h70FC;  // JAL putc
        mem[16'h0004] = 16'h9000;  // HALT
        mem[16'h0100] = 16'h4400;  // putc: LLI R2, 0x00
        mem[16'h0101] = 16'h540F;  //       LUI R2, 0x0F
        mem[16'h0102] = 16'h2680;  //       LW  R3, 0(R2)
        mem[16'h0103] = 16'h520F;  //       LUI R1, 0x0F
        mem[16'h0104] = 16'h4400;  //       LLI R2, 0x00
        mem[16'h0105] = 16'h5480;  //       LUI R2, 0x80
        mem[16'h0106] = 16'h0498;  //       ADD R2, R2, R3
        mem[16'h0107] = 16'h3280;  //       SW  R1, 0(R2)
        mem[16'h0108] = 16'h16C1;  //       ADDI R3, R3, 1
        mem[16'h0109] = 16'h4400;  //       LLI R2, 0x00
        mem[16'h010A] = 16'h540F;  //       LUI R2, 0x0F
        mem[16'h010B] = 16'h3680;  //       SW  R3, 0(R2)
        mem[16'h010C] = 16'h81C0;  //       RET
        run("T3 appel", 1000);
        check16("T3 mem[8000]", mem[16'h8000], 16'h0F48);
        check16("T3 mem[8001]", mem[16'h8001], 16'h0F69);
        check16("T3 CURSEUR",   mem[16'h0F00], 16'h0002);
        check_cycles("T3 appel", 5*3 + 2*(12*3 + 5));       // 2 LW dans 2 appels

        // ---------- T4 : CMP, BGT, BLTU, PUSH/POP, SRA, SLL ----------
        clear_mem;
        mem[0]  = 16'h4C00;  // LLI  R6, 0x00
        mem[1]  = 16'h5C80;  // LUI  R6, 0x80        SP = 0x8000
        mem[2]  = 16'h1205;  // ADDI R1, R0, 5
        mem[3]  = 16'h1403;  // ADDI R2, R0, 3
        mem[4]  = 16'h0051;  // CMP  R1, R2          5 > 3 (signé)
        mem[5]  = 16'h6E01;  // BGT  +1  → 7
        mem[6]  = 16'h9000;  // HALT (ne doit pas être atteint)
        mem[7]  = 16'h0089;  // CMP  R2, R1          3 < 5 (non signé) → C = 1
        mem[8]  = 16'h6A01;  // BLTU +1  → 10
        mem[9]  = 16'h9000;  // HALT (ne doit pas être atteint)
        mem[10] = 16'h1DBF;  // PUSH R1 : ADDI R6, R6, -1
        mem[11] = 16'h3380;  //           SW   R1, 0(R6)
        mem[12] = 16'h2780;  // POP  R3 : LW   R3, 0(R6)
        mem[13] = 16'h1D81;  //           ADDI R6, R6, 1
        mem[14] = 16'h183C;  // ADDI R4, R0, -4      R4 = 0xFFFC
        mem[15] = 16'h1A01;  // ADDI R5, R0, 1
        mem[16] = 16'h0B2F;  // SRA  R5, R4, R5      0xFFFE
        mem[17] = 16'h1805;  // ADDI R4, R0, 5
        mem[18] = 16'h1401;  // ADDI R2, R0, 1
        mem[19] = 16'h0915;  // SLL  R4, R4, R2      0x000A
        mem[20] = 16'h9000;  // HALT
        run("T4 flags", 1000);
        check16("T4 R3", `DUT_R(3), 16'h0005);
        check16("T4 R5", `DUT_R(5), 16'hFFFE);
        check16("T4 R4", `DUT_R(4), 16'h000A);
        check16("T4 SP", `DUT_R(6), 16'h8000);
        check16("T4 pile", mem[16'h7FFF], 16'h0005);
        check16("T4 PC final", `DUT_PC, 16'd21);

        // ---------- T5 : débordement et emprunt ----------
        clear_mem;
        mem[0] = 16'h42FF;   // LLI  R1, 0xFF
        mem[1] = 16'h527F;   // LUI  R1, 0x7F       R1 = 0x7FFF
        mem[2] = 16'h1241;   // ADDI R1, R1, 1      0x8000 : V = 1, N = 1, C = 0
        mem[3] = 16'h9000;
        run("T5a overflow", 100);
        check16("T5a R1", `DUT_R(1), 16'h8000);
        check16("T5a ZNCV", {12'd0, `DUT_Z, `DUT_N, `DUT_C, `DUT_V}, 16'b0101);
        clear_mem;
        mem[0] = 16'h1401;   // ADDI R2, R0, 1
        mem[1] = 16'h0211;   // SUB  R1, R0, R2     0 - 1 = 0xFFFF : emprunt C = 1, N = 1
        mem[2] = 16'h9000;
        run("T5b emprunt", 100);
        check16("T5b R1", `DUT_R(1), 16'hFFFF);
        check16("T5b ZNCV", {12'd0, `DUT_Z, `DUT_N, `DUT_C, `DUT_V}, 16'b0110);
        clear_mem;
        mem[0] = 16'h123F;   // ADDI R1, R0, -1     0xFFFF
        mem[1] = 16'h1241;   // ADDI R1, R1, 1      0x0000 : Z = 1, C = 1 (retenue)
        mem[2] = 16'h9000;
        run("T5c retenue", 100);
        check16("T5c ZNCV", {12'd0, `DUT_Z, `DUT_N, `DUT_C, `DUT_V}, 16'b1010);

        // ---------- T6 : JALR avec rd = rs1 (rapport 02 §4.3) ----------
        clear_mem;
        mem[0] = 16'h4E05;   // LLI  R7, 0x05
        mem[1] = 16'h8FC0;   // JALR R7, R7, 0      saute en 5 (ANCIENNE valeur de R7), R7 = 2
        mem[2] = 16'h9000;   // HALT (ne doit pas être atteint)
        mem[5] = 16'h9000;   // HALT
        run("T6 JALR rd=rs1", 100);
        check16("T6 R7", `DUT_R(7), 16'h0002);
        check16("T6 PC", `DUT_PC, 16'h0006);

        // ---------- T7 : opcodes réservés et SYS réservé → HALT ----------
        for (n = 11; n < 16; n = n + 1) begin
            clear_mem;
            mem[0] = {n[3:0], 12'h123};
            mem[1] = 16'h1201;   // ADDI R1, R0, 1 (ne doit pas être exécuté)
            run("T7 reserve", 100);
            check16("T7 PC", `DUT_PC, 16'h0001);
            check16("T7 R1", `DUT_R(1), 16'h0000);
            check_cycles("T7 reserve", 3);
        end
        clear_mem;
        mem[0] = 16'hA003;                         // opcode 0xA, fn = 011 : réservé de l'ISA v1.1 → HALT
        mem[1] = 16'h1201;                         // ADDI R1, R0, 1 (ne doit pas être exécuté)
        run("T7 A fn=3", 100);
        check16("T7 A fn=3 PC", `DUT_PC, 16'h0001);
        check16("T7 A fn=3 R1", `DUT_R(1), 16'h0000);
        check_cycles("T7 A fn=3", 3);
        clear_mem;
        mem[0] = 16'h9200;                         // SYS réservé (futur EI)
        run("T7 SYS 9200", 100);
        check16("T7 SYS PC", `DUT_PC, 16'h0001);

        // ---------- T8 : R0 reste à 0 ; NOP ----------
        clear_mem;
        mem[0] = 16'h1005;   // ADDI R0, R0, 5
        mem[1] = 16'h4007;   // LLI  R0, 7
        mem[2] = 16'h0000;   // NOP
        mem[3] = 16'h0200;   // ADD  R1, R0, R0
        mem[4] = 16'h9000;
        run("T8 R0", 100);
        check16("T8 R1", `DUT_R(1), 16'h0000);

        // ---------- T9 : LUI conserve l'octet bas ; LLI efface l'octet haut ----------
        clear_mem;
        mem[0] = 16'h4234;   // LLI R1, 0x34
        mem[1] = 16'h5212;   // LUI R1, 0x12       0x1234
        mem[2] = 16'h4456;   // LLI R2, 0x56
        mem[3] = 16'h54AB;   // LUI R2, 0xAB       0xAB56
        mem[4] = 16'h4477;   // LLI R2, 0x77       0x0077
        mem[5] = 16'h9000;
        run("T9 LLI/LUI", 100);
        check16("T9 R1", `DUT_R(1), 16'h1234);
        check16("T9 R2", `DUT_R(2), 16'h0077);

        // ---------- T10 : LW = 5 cycles ----------
        clear_mem;
        mem[0] = 16'h2203;   // LW R1, 3(R0)
        mem[1] = 16'h9000;
        mem[3] = 16'hBEEF;
        run("T10 LW", 100);
        check16("T10 R1", `DUT_R(1), 16'hBEEF);
        check_cycles("T10 LW", 5 + 3);

        // ---------- T11 : SW qui modifie l'instruction suivante (rapport 02 §6) ----------
        // L'instruction juste après le SW est déjà en cours de lecture : l'ANCIENNE est exécutée.
        clear_mem;
        mem[0] = 16'h4200;   // LLI  R1, 0x00
        mem[1] = 16'h5290;   // LUI  R1, 0x90      R1 = 0x9000 (HALT)
        mem[2] = 16'h3203;   // SW   R1, 3(R0)     écrit HALT en 3
        mem[3] = 16'h1401;   // ADDI R2, R0, 1     ancienne instruction : exécutée quand même
        mem[4] = 16'h9000;
        run("T11 SW/fetch", 100);
        check16("T11 R2", `DUT_R(2), 16'h0001);
        check16("T11 mem[3]", mem[3], 16'h9000);
        check16("T11 PC", `DUT_PC, 16'h0005);

        // ---------- T12 : les 8 conditions, prises et non prises ----------
        // Pour chaque paire (a, b), R5 reçoit un bit par condition prise après CMP a, b.
        // Programme : CMP R1,R2 ; pour c = 0..7 : Bc +1 ; B +1 ; ORI bit (via ADD R5,R5,Rbit)…
        // (plus simple : on laisse le test aléatoire couvrir tous les cas, voir la
        //  couverture affichée à la fin), et on vérifie ici BGT et BLT sur l'égalité.
        clear_mem;
        mem[0] = 16'h1203;   // ADDI R1, R0, 3
        mem[1] = 16'h1403;   // ADDI R2, R0, 3
        mem[2] = 16'h0051;   // CMP  R1, R2        égalité
        mem[3] = 16'h6E01;   // BGT  +1            NON pris (a = b)
        mem[4] = 16'h1601;   // ADDI R3, R0, 1
        mem[5] = 16'h6601;   // BLT  +1            NON pris
        mem[6] = 16'h1841;   // ADDI R4, R1, 1
        mem[7] = 16'h6801;   // BGE  +1            pris
        mem[8] = 16'h1A01;   // ADDI R5, R0, 1     sauté
        mem[9] = 16'h9000;
        run("T12 conditions", 100);
        check16("T12 R3", `DUT_R(3), 16'h0001);
        check16("T12 R4", `DUT_R(4), 16'h0004);
        check16("T12 R5", `DUT_R(5), 16'h0000);

        // ---------- T19 : MUL/DIV (phase M2) — exemples du rapport 08 §3.5 ----------
        md_err0 = errors; md_n = 0;
        clear_mem;
        mem[0] = 16'h4202;   // LLI R1, 2
        mem[1] = 16'h4603;   // LLI R3, 3
        mem[2] = 16'hA298;   // MUL R1, R2, R3  (l'exemple du rapport : R2 = 0, donc 0)
        mem[3] = 16'h4403;   // LLI R2, 3
        mem[4] = 16'hA298;   // MUL R1, R2, R3  = 3 x 3
        mem[5] = 16'h9000;
        run("T19 MUL", 200);
        check16("T19 R1", `DUT_R(1), 16'h0009);
        check_cycles("T19 MUL", 6*3);

        // T19b : rd = rs1 = rs2, rd = R0, division par 0
        clear_mem;
        mem[0] = 16'h4207;   // LLI   R1, 7
        mem[1] = 16'hA248;   // MUL   R1, R1, R1     49
        mem[2] = 16'hA44C;   // DIVU  R2, R1, R1     1
        mem[3] = 16'hA057;   // REM   R0, R1, R2     rd = R0 : rien n'est ecrit
        mem[4] = 16'hA646;   // DIV   R3, R1, R0     division par 0 : FFFF, sans attente
        mem[5] = 16'hA845;   // REMU  R4, R1, R0     division par 0 : reste = dividende
        mem[6] = 16'h9000;
        run("T19b", 300);
        check16("T19b R1", `DUT_R(1), 16'h0031);
        check16("T19b R2", `DUT_R(2), 16'h0001);
        check16("T19b R3", `DUT_R(3), 16'hFFFF);
        check16("T19b R4", `DUT_R(4), 16'h0031);
        check_cycles("T19b", 3 + 3 + 20 + 20 + 3 + 3 + 3);

        // T20 : les 7 opérations sur toutes les paires de 16 valeurs « difficiles »
        md_val[0]  = 16'h0000; md_val[1]  = 16'h0001; md_val[2]  = 16'h0002; md_val[3]  = 16'h0003;
        md_val[4]  = 16'h0007; md_val[5]  = 16'h7FFF; md_val[6]  = 16'h8000; md_val[7]  = 16'h8001;
        md_val[8]  = 16'hFFFF; md_val[9]  = 16'hFFFE; md_val[10] = 16'h00FF; md_val[11] = 16'h0100;
        md_val[12] = 16'h5555; md_val[13] = 16'hAAAA; md_val[14] = 16'h1234; md_val[15] = 16'hFF01;
        clear_mem;
        for (ifn = 0; ifn < 8; ifn = ifn + 1)
            if (ifn != 3)
                for (mi = 0; mi < 16; mi = mi + 1)
                    for (mj = 0; mj < 16; mj = mj + 1)
                        md_test(ifn[2:0], md_val[mi], md_val[mj]);

        // T21 : 4000 paires au hasard, opération au hasard (un vrai diviseur voit surtout des quotients petits :
        // on prend aussi des diviseurs sur 8 bits et sur 4 bits pour avoir des quotients variés)
        for (n = 0; n < 4000; n = n + 1) begin
            md_a = $urandom;
            md_b = $urandom;
            case (n % 4)
                1: md_b = md_b & 16'h00FF;
                2: md_b = md_b & 16'h000F;
                3: md_a = {{8{md_a[7]}}, md_a[7:0]};
                default: ;
            endcase
            ifn = $urandom % 7;
            md_test((ifn >= 3) ? ifn + 1 : ifn, md_a, md_b);
        end
        $display("MUL/DIV : %0d programmes (toutes les paires difficiles x 7 operations + 4000 au hasard), %0d erreur(s)",
                 md_n, errors - md_err0);

        // T22 : les vecteurs calculés par l'émulateur Python (im1emu.py) : Verilog et Python doivent être d'accord
        md_err0 = errors; md_n = 0;
        if (mdv[0] === 16'hxxxx) $display("T22 IGNORE : build/md_vectors.hex absent (lancer python3 outils/test_muldiv_emu.py)");
        else begin
            mv = 0;
            while (mdv[4*mv] !== 16'hxxxx && mv < 8192) begin
                md_run(mdv[4*mv][2:0], mdv[4*mv+1], mdv[4*mv+2], mdv[4*mv+3]);
                mv = mv + 1;
            end
            $display("MUL/DIV : %0d vecteurs de l'emulateur Python, %0d erreur(s)", md_n, errors - md_err0);
        end

        if (trace_fd != 0) $fclose(trace_fd);
        trace_fd = 0;
        $display("Tests diriges : %0d programmes, %0d erreur(s)", tests, errors);

        // ---------- B : test aléatoire différentiel ----------
        random_diff(30, 6000);
        $display("Test aleatoire : %0d instructions comparees, %0d difference(s)", diff_instr, diff_err);
        $display("Couverture ALU fn 0..7 : %0d %0d %0d %0d %0d %0d %0d %0d",
                 cov_fn[0], cov_fn[1], cov_fn[2], cov_fn[3], cov_fn[4], cov_fn[5], cov_fn[6], cov_fn[7]);
        $display("Conditions prises     : %0d %0d %0d %0d %0d %0d %0d %0d",
                 cov_taken[0], cov_taken[1], cov_taken[2], cov_taken[3], cov_taken[4], cov_taken[5], cov_taken[6], cov_taken[7]);
        $display("Conditions non prises : %0d %0d %0d %0d %0d %0d %0d %0d",
                 cov_not[0], cov_not[1], cov_not[2], cov_not[3], cov_not[4], cov_not[5], cov_not[6], cov_not[7]);
        $display("Opcodes 0..F executes : %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d",
                 cov_op[0], cov_op[1], cov_op[2], cov_op[3], cov_op[4], cov_op[5], cov_op[6], cov_op[7],
                 cov_op[8], cov_op[9], cov_op[10], cov_op[11], cov_op[12], cov_op[13], cov_op[14], cov_op[15]);

        $display("MUL/DIV dans le test aleatoire (fn 0..7) : %0d %0d %0d %0d %0d %0d %0d %0d, dont %0d divisions par zero",
                 cov_md[0], cov_md[1], cov_md[2], cov_md[3], cov_md[4], cov_md[5], cov_md[6], cov_md[7], cov_mdz);

        errors = errors + diff_err;

        // ---------- C : mémoire lente (phase M1) ----------
        slow_err0 = errors;
        // T13 : un LW dans la zone lente, attente fixe de 4 cycles
        slow_k = 4;
        clear_mem;
        mem[16'hA000] = 16'h1234;
        mem[0] = 16'h4400;   // LLI R2, 0x00
        mem[1] = 16'h54A0;   // LUI R2, 0xA0       R2 = 0xA000 (zone lente)
        mem[2] = 16'h2280;   // LW  R1, 0(R2)      accès lent
        mem[3] = 16'h9000;   // HALT
        run("T13 LW lent", 1000);
        check16("T13 R1", `DUT_R(1), 16'h1234);
        check_cycles("T13 LW lent", 3 + 3 + 5 + 3 + 4);

        // T14 : un SW dans la zone lente, attente fixe de 5 cycles
        slow_k = 5;
        clear_mem;
        mem[0] = 16'h4400;   // LLI R2, 0x00
        mem[1] = 16'h54C0;   // LUI R2, 0xC0       R2 = 0xC000 (zone lente, fenêtre 1)
        mem[2] = 16'h42AB;   // LLI R1, 0xAB
        mem[3] = 16'h3280;   // SW  R1, 0(R2)      accès lent
        mem[4] = 16'h9000;   // HALT
        run("T14 SW lent", 1000);
        check16("T14 mem[C000]", mem[16'hC000], 16'h00AB);
        check_cycles("T14 SW lent", 3 + 3 + 3 + 3 + 3 + 5);

        // T15 : SW puis LW à la même adresse lente, attentes aléatoires ; le CPU doit attendre
        //       exactement ce que la mémoire demande (stall_total = k_sum)
        slow_k = -1;
        clear_mem;
        mem[0] = 16'h4400;   // LLI R2, 0x00
        mem[1] = 16'h54A0;   // LUI R2, 0xA0       R2 = 0xA000
        mem[2] = 16'h425A;   // LLI R1, 0x5A
        mem[3] = 16'h52A5;   // LUI R1, 0xA5       R1 = 0xA55A
        mem[4] = 16'h3280;   // SW  R1, 0(R2)      lent
        mem[5] = 16'h2680;   // LW  R3, 0(R2)      lent : relit ce qu'on vient d'écrire
        mem[6] = 16'h3681;   // SW  R3, 1(R2)      lent
        mem[7] = 16'h2881;   // LW  R4, 1(R2)      lent
        mem[8] = 16'h9000;   // HALT
        run("T15 SW/LW lents", 2000);
        check16("T15 R3", `DUT_R(3), 16'hA55A);
        check16("T15 R4", `DUT_R(4), 16'hA55A);
        check16("T15 mem[A001]", mem[16'hA001], 16'hA55A);
        if (stall_total != k_sum || k_sum < 4) begin
            $display("ECHEC T15 : le CPU a attendu %0d cycles, la memoire en demandait %0d", stall_total, k_sum);
            errors = errors + 1;
        end
        check_cycles("T15 cycles", 9*3 + 2*2 + k_sum);      // 9 instructions, 2 LW (+2 chacun), + attentes

        // T16 : boucle qui alterne zone rapide et zone lente (attente fixe de 3)
        slow_k = 3;
        clear_mem;
        mem[0]  = 16'h4208;  // LLI  R1, 8          compteur
        mem[1]  = 16'h4400;  // LLI  R2, 0x00
        mem[2]  = 16'h54A1;  // LUI  R2, 0xA1       R2 = 0xA100 (lent)
        mem[3]  = 16'h4600;  // LLI  R3, 0x00
        mem[4]  = 16'h5601;  // LUI  R3, 0x01       R3 = 0x0100 (rapide)
        mem[5]  = 16'h3280;  // boucle : SW R1, 0(R2)   lent
        mem[6]  = 16'h32C0;  //          SW R1, 0(R3)   rapide
        mem[7]  = 16'h2880;  //          LW R4, 0(R2)   lent
        mem[8]  = 16'h2AC0;  //          LW R5, 0(R3)   rapide
        mem[9]  = 16'h1481;  //          ADDI R2, R2, 1
        mem[10] = 16'h16C1;  //          ADDI R3, R3, 1
        mem[11] = 16'h127F;  //          ADDI R1, R1, -1
        mem[12] = 16'h65F8;  //          BNE  -8
        mem[13] = 16'h9000;  // HALT
        run("T16 boucle", 5000);
        check16("T16 R1", `DUT_R(1), 16'h0000);
        check16("T16 R4", `DUT_R(4), 16'h0001);
        check16("T16 R5", `DUT_R(5), 16'h0001);
        check16("T16 mem[A100]", mem[16'hA100], 16'h0008);
        check16("T16 mem[A107]", mem[16'hA107], 16'h0001);
        check16("T16 mem[0100]", mem[16'h0100], 16'h0008);
        check16("T16 mem[0107]", mem[16'h0107], 16'h0001);
        check_cycles("T16 boucle", 5*3 + 8*28 + 3 + 16*3);   // 16 accès lents x 3 cycles

        // T17 : la même boucle avec des attentes aléatoires
        slow_k = -1;
        run("T17 boucle aleatoire", 20000);
        check16("T17 R1", `DUT_R(1), 16'h0000);
        check16("T17 R4", `DUT_R(4), 16'h0001);
        check16("T17 mem[A107]", mem[16'hA107], 16'h0001);
        if (stall_total != k_sum) begin
            $display("ECHEC T17 : le CPU a attendu %0d cycles, la memoire en demandait %0d", stall_total, k_sum);
            errors = errors + 1;
        end
        check_cycles("T17 cycles", 5*3 + 8*28 + 3 + k_sum);

        // T18 : attente minimale (1 cycle) et zone rapide inchangée
        slow_k = 1;
        run("T18 attente 1", 5000);
        check_cycles("T18 cycles", 5*3 + 8*28 + 3 + 16*1);

        // Test aléatoire différentiel avec la mémoire lente (durées aléatoires de 1 à 20 cycles)
        slow_k = -1;
        random_diff(30, 20000);
        $display("Memoire lente : test aleatoire, %0d instructions comparees, %0d difference(s)", diff_instr, diff_err);
        errors = errors + diff_err + hold_err;
        slow_k = 0;
        $display("Memoire lente : 6 programmes diriges + aleatoire, %0d erreur(s), %0d violation(s) du gel pendant l'attente",
                 errors - slow_err0, hold_err);

        if (errors == 0) $display("OK   : tous les tests du CPU passent");
        else             $display("ECHEC : %0d erreur(s) au total", errors);
        $finish;
    end
endmodule
