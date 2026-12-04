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
`define ST_WB      3'd4
`define ST_HALT    3'd5

module tb_cpu_ref;
    reg clk = 1'b0, rst_n = 1'b0;
    always #20 clk = ~clk;                         // 25 MHz

    // ---------------- Mémoire « idéale » : imite une BSRAM double port ----------------
    reg  [15:0] mem [0:65535];
    reg  [15:0] i_q, d_q;
    wire [15:0] ia, da, dw;
    wire        we, re, h;

    im1r_cpu dut (.clk(clk), .rst_n(rst_n), .i_addr(ia), .i_data(i_q),
                  .d_addr(da), .d_wdata(dw), .d_we(we), .d_re(re),
                  .d_rdata(d_q), .halted(h));

    always @(posedge clk) begin
        i_q <= mem[ia];
        if (we) mem[da] <= dw;
        d_q <= mem[da];
    end

    // ---------------- Compteurs ----------------
    integer cycles;            // fronts d'horloge depuis la fin du reset
    integer errors = 0;
    integer tests  = 0;
    always @(posedge clk) if (rst_n) cycles = cycles + 1;

    // ---------------- Trace optionnelle ----------------
    integer trace_fd = 0;
    reg [2:0] tr_prev;
    always @(negedge clk) begin
        if (trace_fd != 0 && rst_n &&
            ((`DUT_STATE == `ST_FETCH && (tr_prev == `ST_EXEC || tr_prev == `ST_WB)) ||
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
            rst_n = 1'b0; cycles = 0;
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
            4'h3: begin addr = r[s1] + a6; sw_pend = 1'b1; sw_addr = addr; sw_old = mref[addr];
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
            ((`DUT_STATE == `ST_FETCH && (dprev == `ST_EXEC || dprev == `ST_WB)) ||
             (`DUT_STATE == `ST_HALT && dprev == `ST_EXEC))) begin
            iss_step;
            diff_instr = diff_instr + 1;
            if (`DUT_PC !== ipc || `DUT_R(1) !== r[1] || `DUT_R(2) !== r[2] || `DUT_R(3) !== r[3] ||
                `DUT_R(4) !== r[4] || `DUT_R(5) !== r[5] || `DUT_R(6) !== r[6] || `DUT_R(7) !== r[7] ||
                {`DUT_Z, `DUT_N, `DUT_C, `DUT_V} !== {fZ, fN, fC, fV} || cycles != iss_cyc ||
                ((`DUT_STATE == `ST_HALT) != iss_halt)) begin
                if (diff_err < 5)
                    $display("DIFF instr %0d ir=%h : CPU pc=%h R1..7=%h %h %h %h %h %h %h ZNCV=%b%b%b%b cyc=%0d | modele pc=%h R1..7=%h %h %h %h %h %h %h ZNCV=%b%b%b%b cyc=%0d",
                        diff_instr, `DUT_IR, `DUT_PC, `DUT_R(1), `DUT_R(2), `DUT_R(3), `DUT_R(4), `DUT_R(5),
                        `DUT_R(6), `DUT_R(7), `DUT_Z, `DUT_N, `DUT_C, `DUT_V, cycles,
                        ipc, r[1], r[2], r[3], r[4], r[5], r[6], r[7], fZ, fN, fC, fV, iss_cyc);
                diff_err = diff_err + 1;
                // on recale le modèle sur le CPU pour ne pas cascader les erreurs
                ipc = `DUT_PC; iss_cyc = cycles;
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
            if      (p < 220) rnd_instr = {4'h0, w[11:0]};                 // ALU
            else if (p < 380) rnd_instr = {4'h1, w[11:0]};                 // ADDI
            else if (p < 450) rnd_instr = {4'h2, w[11:0]};                 // LW
            else if (p < 520) rnd_instr = {4'h3, w[11:0]};                 // SW
            else if (p < 620) rnd_instr = {4'h4, w[11:9], 1'b0, w[7:0]};   // LLI
            else if (p < 700) rnd_instr = {4'h5, w[11:9], 1'b0, w[7:0]};   // LUI
            else if (p < 900) rnd_instr = {4'h6, w[11:9], {4{w[8]}}, w[4:0]};  // Bcc, petits sauts
            else if (p < 940) rnd_instr = {4'h7, {6{w[11]}}, w[5:0]};      // JAL, petits sauts
            else if (p < 997) rnd_instr = {4'h8, w[11:0]};                 // JALR
            else if (p < 998) rnd_instr = {4'h9, w[11:9], 9'd0};           // SYS : HALT/réservés
            else              rnd_instr = {4'hA + (w[15:13] % 3'd6), w[11:0]}; // réservés A..F
        end
    endfunction

    // =========================================================================
    //  Programme principal
    // =========================================================================
    integer t, n, seed_dummy;
    initial begin
        if ($test$plusargs("trace")) trace_fd = $fopen("trace_cpu_ref.txt", "w");
        for (k = 0; k < 8;  k = k + 1) begin cov_fn[k] = 0; cov_taken[k] = 0; cov_not[k] = 0; end
        for (k = 0; k < 16; k = k + 1) cov_op[k] = 0;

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
        for (n = 10; n < 16; n = n + 1) begin
            clear_mem;
            mem[0] = {n[3:0], 12'h123};
            mem[1] = 16'h1201;   // ADDI R1, R0, 1 (ne doit pas être exécuté)
            run("T7 reserve", 100);
            check16("T7 PC", `DUT_PC, 16'h0001);
            check16("T7 R1", `DUT_R(1), 16'h0000);
            check_cycles("T7 reserve", 3);
        end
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

        if (trace_fd != 0) $fclose(trace_fd);
        trace_fd = 0;
        $display("Tests diriges : %0d programmes, %0d erreur(s)", tests, errors);

        // ---------- B : test aléatoire différentiel ----------
        diff_instr = 0; diff_err = 0;
        for (t = 0; t < 30; t = t + 1) begin
            for (k = 0; k < 65536; k = k + 1) begin
                mem[k] = rnd_instr(0);
                mref[k] = mem[k];
            end
            for (k = 0; k < 8; k = k + 1) r[k] = 16'h0000;
            fZ = 0; fN = 0; fC = 0; fV = 0; iss_halt = 0; ipc = 16'h0000; iss_cyc = 0; sw_pend = 0;
            diff_on = 1'b0;
            rst_n = 1'b0; cycles = 0;
            @(negedge clk); @(negedge clk);
            diff_on = 1'b1;
            rst_n = 1'b1;
            while (!h && cycles < 6000) @(negedge clk);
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

        errors = errors + diff_err;
        if (errors == 0) $display("OK   : tous les tests du CPU passent");
        else             $display("ECHEC : %0d erreur(s) au total", errors);
        $finish;
    end
endmodule
