// =============================================================================
//  IM-1 / Irchystem — bancs de test du NOUVEAU CŒUR (rapport 03 d'Irchystem, §1 à §4) : im1r_cpu_rapide
// =============================================================================
//  Écrits d'après le CONTRAT seulement (rapports/03_processeur.md) : leur auteur n'a lu NI im1r_cpu_rapide NI le cache.
//  Le cœur est observé DE L'EXTÉRIEUR : ses ports (i_addr, i_data, i_ready, d_addr, d_wdata, d_we, d_re, d_rdata, d_ready, halted)
//  et le nombre de cycles. Un modèle du jeu d'instructions (ISS), écrit à part dans ce fichier, exécute le même programme et
//  donne la suite EXACTE des accès à la mémoire de données (lecture / écriture, adresse, donnée) : le cœur doit produire la même.
//
//  Le même banc sert à l'ANCIEN cœur (im1r_cpu, durées d'aujourd'hui) : compiler avec -DCPU_OLD. Les durées attendues
//  sont alors celles de l'ancien tableau du §1 (ALU 3, Bcc 3, SW 3, LW 5, division 20 / 3) ; avec le nouveau cœur celles de la
//  colonne « Nouveau cœur » (1, 1 ou 2 pour un saut pris, 1, 3, 18 / 1).
//
//  Cœur seul (module cpu_env ; mémoire de données et d'instructions modélisée par le banc) :
//    tb_cpu_rapide_dir     programmes dirigés : durée de chaque sorte d'instruction (HALT seul, puis 8 copies, par différence), SW de suite, LW de
//                          suite, SW puis LW de la même adresse, code qui se modifie (la 3e à la 6e instruction après le SW voit la nouvelle),
//                          HALT et opcodes réservés (rien ne s'exécute après), R0, JAL / JALR, LUI / LLI avec le bit 8, divisions (par 0,
//                          −32768 ÷ −1), les 7 conditions de branchement sur 6 couples de valeurs
//    tb_cpu_rapide_alea    1 500 programmes aléatoires, mémoire toujours prête : suite des accès (LW / SW, adresse, donnée) comparée à
//                          l'ISS du banc, drapeaux (vus par 7 branchements en fin de programme), durée exacte (ancien cœur) ou entre le
//                          minimum du §1 et le minimum + 1 par saut pris (nouveau cœur)
//    tb_cpu_rapide_attente 1 000 programmes aléatoires, d_ready qui tombe au hasard (jusqu'à 12 cycles, dans le cycle de la demande ;
//                          d_rdata bruité pendant l'attente) : d_we / d_re un seul cycle par accès, d_addr et d_wdata stables
//    tb_cpu_rapide_iready  1 000 programmes, i_ready qui tombe au hasard (i_data bruité quand i_ready = 0) — nouveau cœur seul
//    tb_cpu_rapide_mixte   les deux ensemble
//  ISA v1.2 (rapport 03 §1 bis), cœur seul :
//    tb_cpu_rapide_isa12      LWX, SWX, SLLI, SRLI, SRAI : durées, somme modulo 65 536, R0, drapeaux, n = 0 à 15, 12 codes réservés de 0xD et 0xE
//                             (= HALT). Avec -DCPU_OLD : les valides sont des HALT eux aussi (« les trois sur l'ancien cœur = HALT »)
//    tb_cpu_rapide_alea12     1 500 programmes aléatoires contenant aussi les cinq nouvelles instructions, comparés à l'ISS
//    tb_cpu_rapide_attente12  idem avec d_ready qui tombe ; tb_cpu_rapide_mixte12 : avec i_ready aussi
//  Cache de données (rapport 03 §3), système complet, SDRAM par 0xA000 et 0xC000 ; le modèle du banc connaît le contenu de la puce :
//    tb_cpu_rapide_dcache_hit[_x]  lecture trouvée = même durée que la RAM (3 cycles), trouvée aussi par l'autre fenêtre ; absente : durée affichée
//    tb_cpu_rapide_dcache_coh[_x]  SW puis LW, ligne présente ou absente, même adresse réelle par les deux fenêtres, SW de suite (même adresse,
//                                  8 mots), lecture absente tout de suite après un SW (même ligne, autre ligne, autre fenêtre, ligne qui se dispute l'index)
//    tb_cpu_rapide_dcache_bank     même décalage dans une autre banque = autre donnée ; une écriture dans la banque 9 ne touche pas la
//                                  ligne de la banque 7 ; BANK0 change puis revient : la ligne est toujours là
//    tb_cpu_rapide_dcache_code[_x] écriture dans du code qui s'exécute ensuite (cache d'instructions oublié, cache de données à jour)
//    tb_cpu_rapide_dcache_alea1/2/_x  250 à 300 opérations au hasard (LW, SW, deux SW, SW + LW absent ; LWX / SWX pour _x) dans les deux fenêtres,
//                                  banques 3 à 6, 6 lignes qui se disputent le cache, puis relecture de tout : toutes les lectures = modèle
//  (_x : les accès passent par LWX / SWX)
//  Système complet (module cpu_sys : im1r_core + puce SDRAM modélisée ; nouveau cœur, CPU_RAPIDE = 1) :
//    tb_cpu_rapide_sw2     deux SW de suite vers RAM, VRAM, LEDS, curseur, BANK0/BANK1, SDRAM (fenêtres 0 et 1), son, UART : chaque écriture
//                          arrive une fois, dans l'ordre, et se relit ; chaque LW compté une fois
//    tb_cpu_rapide_sw2_es  idem par le pont vers la carte E/S (im1es_top) : LINK_CNT compte exactement les transactions
//    tb_cpu_rapide_sdram_hit     code en SDRAM, boucle de 23 instructions : les tours suivant le 1er durent exactement 23 cycles (aucun de plus)
//    tb_cpu_rapide_sdram_conf    deux blocs à 2 048 mots d'écart (même ligne) qui se renvoient la main : résultats justes, plus lent
//    tb_cpu_rapide_sdram_noconf  les mêmes sur deux lignes voisines : aussi rapide que « trouvé »
//    tb_cpu_rapide_sdram_bank    BANK1 change : autre banque = autre code à la même adresse ; BANK1 ne vide pas le cache
//    tb_cpu_rapide_sdram_ecr     écriture dans une ligne présente (fenêtre 1, fenêtre 0) : la nouvelle instruction s'exécute
//    tb_cpu_rapide_sdram_refresh 250 tours de deux blocs en conflit : plus de 30 rafraîchissements de la puce tombent pendant les lectures de ligne
//    tb_cpu_rapide_sdram_alea1/2/3  programme aléatoire en SDRAM (boucle, relais à 2 048 mots, trois alignements), résultats = ceux de l'ISS
//
//  Compiler :
//    cœur seul, nouveau :  iverilog -g2005 -DIM1_SIM -s tb_cpu_rapide_alea -o build/tb_cpu_rapide_alea tb_cpu_rapide.v im1_ref.v
//    cœur seul, ancien  :  ... -DCPU_OLD ...   (même banc, durées de l'ancien cœur ; tb_cpu_rapide_iready n'existe pas pour lui)
//    système :             iverilog -g2005 -DIM1_SIM -s tb_cpu_rapide_sdram_hit -o ... tb_cpu_rapide.v im1_ref.v sdram/sdram_model.v
//                          (sw2_es : ajouter es/es_ref.v es/usb_host_es.v es/audio_es.v ; -DSYS_ANCIEN : im1r_core avec l'ancien cœur,
//                           pour sw2 et sw2_es seulement)
//  Fichier inclus : tb_cpu_rapide_gen.vh (ISS, émetteurs d'instructions, générateur de programmes), à côté de ce fichier.
//  Les lignes « ERREUR ... » détaillent les fautes ; la dernière ligne est « OK tb_... » ou « ECHEC tb_... ».
// =============================================================================
`timescale 1ns/1ps

module cpu_env #(
    parameter [8*28-1:0] NAME = "tb_cpu_rapide",
    parameter DIRECT = 0,              // 1 : programmes dirigés ; 2 : ISA v1.2 dirigés ; 0 : programmes aléatoires
    parameter GV12   = 0,              // 1 : les programmes aléatoires contiennent LWX, SWX, SLLI, SRLI, SRAI
    parameter NPROG  = 1500,
    parameter DWAIT  = 0,              // probabilité (sur 256) qu'un accès de données soit lent
    parameter DMAX   = 6,              // attente maximale (cycles) d'un accès lent
    parameter IWAIT  = 0,              // probabilité (sur 256) que i_ready vaille 0 à un cycle donné (nouveau cœur seul)
    parameter [31:0] SEED = 32'h2468ACE1
) ();
`ifdef CPU_OLD
    localparam OLD = 1;
`elsif CPU_V12
    localparam OLD = 1;                              // banc de preuve : ancien cœur + ISA v1.2 (durées de l'ancien cœur)
`elsif CPU_SI
    localparam OLD = 1;                              // banc de preuve : ancien cœur + i_ready (durées de l'ancien cœur)
`else
    localparam OLD = 0;
`endif
    // ---- durées de référence du §1 (cycles, mémoire toujours prête) ----
    localparam integer C_ALU = OLD ? 3 : 1;        // ALU, ADDI, LLI, LUI, MUL, MULH, MULHU
    localparam integer C_BR  = OLD ? 3 : 1;        // Bcc, JAL, JALR (+ 0 ou 1 de plus pour un saut pris avec le nouveau cœur)
    localparam integer C_SW  = OLD ? 3 : 1;
    localparam integer C_LW  = OLD ? 5 : 3;
    localparam integer C_DIV = OLD ? 20 : 18;
    localparam integer C_DV0 = OLD ? 3 : 1;
`ifdef CPU_V12
    localparam V12 = 1;
`else
    localparam V12 = !OLD;                          // ISA v1.2 (LWX, SWX, SLLI, SRLI, SRAI) : nouveau cœur seulement
`endif
    localparam integer X_TK  = OLD ? 0 : 1;        // cycle de plus toléré par saut pris

    reg clk = 1'b0, rst_n = 1'b0;
    always #20 clk = ~clk;

    // ---- mémoire : 64 K mots, lecture synchrone sur les deux ports (comme une BSRAM double port) ----
    reg  [15:0] mem [0:65535];
    reg  [15:0] sm  [0:65535];                       // mémoire de l'ISS
    reg  [15:0] i_q, d_q, garb_i, garb_d;
    wire [15:0] ia, da, dw;
    wire        we, re, h;
    wire        i_ready;
    wire        d_ready;
    wire [15:0] i_data = i_ready ? i_q : garb_i;     // bruité quand i_ready = 0
    wire [15:0] d_rdata = d_ready ? d_q : garb_d;    // bruité pendant l'attente

`ifdef CPU_OLD
    im1r_cpu dut (.clk(clk), .rst_n(rst_n), .i_addr(ia), .i_data(i_data), .d_addr(da), .d_wdata(dw), .d_we(we), .d_re(re),
                  .d_rdata(d_rdata), .d_ready(d_ready), .halted(h));
`elsif CPU_V12
    im1r_cpu_v12 dut (.clk(clk), .rst_n(rst_n), .i_addr(ia), .i_data(i_data), .d_addr(da), .d_wdata(dw), .d_we(we), .d_re(re),
                  .d_rdata(d_rdata), .d_ready(d_ready), .halted(h));
`elsif CPU_SI
    im1r_cpu_si dut (.clk(clk), .rst_n(rst_n), .i_addr(ia), .i_data(i_data), .i_ready(i_ready), .d_addr(da), .d_wdata(dw),
                  .d_we(we), .d_re(re), .d_rdata(d_rdata), .d_ready(d_ready), .halted(h));
`else
    im1r_cpu_rapide dut (.clk(clk), .rst_n(rst_n), .i_addr(ia), .i_data(i_data), .i_ready(i_ready), .d_addr(da), .d_wdata(dw),
                  .d_we(we), .d_re(re), .d_rdata(d_rdata), .d_ready(d_ready), .halted(h));
`endif

    // ---- générateur pseudo-aléatoire (xorshift 32 bits), un pour les programmes, un pour les attentes ----
    `include "tb_cpu_rapide_gen.vh"

    // ---- attentes de la mémoire de données : d_ready tombe DANS le cycle de la demande, puis reste à 0 ----
    integer nxt_wait = 0;                            // attente que subira la prochaine demande
    reg [4:0] stall_cnt = 5'd0;
    reg [15:0] req_addr, req_data;
    integer wait_sum = 0, ilow_n = 0;
    wire slow_req = (we | re) & (nxt_wait != 0);
    assign d_ready = ~(slow_req | (stall_cnt != 5'd0));
    reg ilow = 1'b0;
    assign i_ready = ~ilow;
    always @(posedge clk) begin
        garb_i <= wn(65536); garb_d <= wn(65536);
        i_q <= mem[ia];                              // lecture synchrone : valide au cycle suivant
        d_q <= mem[da];
        if (!rst_n) stall_cnt <= 5'd0;
        else if (slow_req) begin stall_cnt <= nxt_wait - 1; wait_sum <= wait_sum + nxt_wait; end
        else if (stall_cnt != 5'd0) stall_cnt <= stall_cnt - 5'd1;
        nxt_wait <= (DWAIT != 0 && wn(256) < DWAIT) ? (1 + wn(DMAX)) : 0;
        ilow <= (IWAIT != 0 && wn(256) < IWAIT);
        if (!rst_n) ilow <= 1'b0;
        if (we) mem[da] <= dw;                       // l'écriture a lieu au cycle de la demande
    end

    // ---- journal des accès du cœur (d_we / d_re) et vérifications de protocole ----
    reg         ev_k [0:4095];                       // 1 = écriture
    reg  [15:0] ev_a [0:4095];
    reg  [15:0] ev_d [0:4095];
    integer     ev_n = 0, cyc = 0, halt_cyc = -1, proto_err = 0, started = 0;
    reg  [15:0] p_ia = 16'h0000, p_da = 16'h0000, p_dw = 16'h0000;
    reg         p_iready = 1'b1;
    reg         we_wait = 1'b0;
    integer     err = 0, err_prog = 0;
    task perr; input [8*70-1:0] m;
        begin
            proto_err = proto_err + 1;
            if (proto_err <= 5) $display("  ERREUR protocole (cycle %0d) : %0s", cyc, m);
        end
    endtask
    always @(posedge clk) begin
        if (rst_n) begin
            cyc <= cyc + 1;
            started <= started + 1;
            if (we && re) perr("d_we et d_re a 1 dans le meme cycle");
            if ((we || re) && !(halt_cyc >= 0 && 0)) begin
                if (ev_n < 4096) begin ev_k[ev_n] = we; ev_a[ev_n] = da; ev_d[ev_n] = dw; end
                ev_n = ev_n + 1;
                if (stall_cnt != 5'd0) perr("d_we / d_re pendant l'attente de la memoire (plus d'un cycle par acces)");
                req_addr = da; req_data = dw;
            end else if (stall_cnt != 5'd0) begin
                if (da !== req_addr) perr("d_addr bouge pendant l'attente");
                if (we_wait && dw !== req_data) perr("d_wdata bouge pendant l'attente d'une ecriture");
            end
            if (slow_req) we_wait <= we;
            // (i_addr stable pendant i_ready = 0 : non controle directement, voir l'en-tete : pour un coeur qui precharge, le contrat
            //  ne dit pas a quel cycle exact i_addr doit rester fixe ; l'effet est controle par la suite des acces et les resultats)
            if (h && halt_cyc < 0) halt_cyc = cyc;
            if (!h && halt_cyc >= 0) perr("halted retombe a 0");
            p_ia <= ia; p_iready <= i_ready;
            if (!i_ready) ilow_n = ilow_n + 1;
        end
    end

    // ---- exécution d'un programme (déjà écrit dans mem[] et sm[]) : reset, attente du HALT, comparaisons ----
    integer k_halt = 0;                              // durée du programme « HALT seul » (mise en route + HALT), mesurée
    integer ncmp, lo, hi;
    task run_dut;
        integer t, j;
        begin
            rst_n = 1'b0;
            repeat (4) @(posedge clk);
            ev_n = 0; cyc = 0; halt_cyc = -1; proto_err = 0; started = 0; wait_sum = 0; ilow_n = 0;
            @(negedge clk); rst_n = 1'b1;
            t = 0;
            while (halt_cyc < 0 && t < 30000) begin @(posedge clk); t = t + 1; end
            repeat (12) @(posedge clk);                                // et le cœur ne doit plus rien faire
        end
    endtask
    // compare : suite des accès, durée ; what = nom ; tmode : 0 pas de contrôle de durée, 1 contrôle
    task compare; input [8*40-1:0] what; input integer tmode;
        integer j, bad, first;
        begin
            err_prog = 0; bad = 0; first = -1;
            if (halt_cyc < 0) begin err_prog = err_prog + 1; $display("  ERREUR %0s : pas de HALT au bout de 30000 cycles", what); end
            if (ev_n != xk_n) begin
                err_prog = err_prog + 1;
                $display("  ERREUR %0s : %0d acces de donnees, attendu %0d", what, ev_n, xk_n);
            end
            for (j = 0; j < xk_n && j < ev_n && j < 4096; j = j + 1)
                if (ev_k[j] !== xk_k[j] || ev_a[j] !== xk_a[j] || (xk_k[j] && ev_d[j] !== xk_d[j])) begin
                    if (first < 0) first = j;
                    bad = bad + 1;
                end
            if (bad != 0) begin
                err_prog = err_prog + 1;
                j = first;
                $display("  ERREUR %0s : acces %0d : %0s adr %h donnee %h, attendu %0s adr %h donnee %h (%0d acces faux)", what, j,
                         ev_k[j] ? "SW" : "LW", ev_a[j], ev_d[j], xk_k[j] ? "SW" : "LW", xk_a[j], xk_d[j], bad);
            end
            if (proto_err != 0) err_prog = err_prog + 1;
            if (tmode != 0 && halt_cyc >= 0) begin
                lo = k_halt + xc_sum;
                if (OLD) hi = lo + wait_sum + (IWAIT != 0 ? ilow_n : 0);        // ancien cœur : cycles rapides + attentes (+ i_ready = 0 pour le stand-in)
                else     hi = lo + xn_tk * X_TK + wait_sum + 2 * ilow_n + 2 * (wait_sum != 0 ? 0 : 0);
                if (OLD ? (IWAIT != 0 ? (halt_cyc < lo || halt_cyc > hi) : (DWAIT == 0 ? (halt_cyc != lo) : (halt_cyc != hi))) : (halt_cyc < lo || halt_cyc > hi)) begin
                    err_prog = err_prog + 1;
                    $display("  ERREUR %0s : %0d cycles, attendu %0d%0s (HALT seul = %0d, instructions %0d, sauts pris %0d, attentes %0d)", what, halt_cyc, lo,
                             OLD ? "" : " a +", k_halt, xn_ins, xn_tk, wait_sum);
                end
            end
            if (err_prog != 0) err = err + 1;
        end
    endtask

    // ---- programmes dirigés ----
    integer nrun = 0;
    task start_prog; begin prep_mem; pp = 0; end endtask
    task run_check; input [8*40-1:0] what; input integer tmode;
        begin
            iss_run;
            run_dut;
            compare(what, tmode);
            nrun = nrun + 1;
        end
    endtask
    // le préambule R6 = DB (2 instructions)
    task pre; begin em(e_l(4'h4, 3'd6, 9'h000)); em(e_l(4'h5, 3'd6, {1'b0, DB[15:8]})); end endtask
    // durée d'un groupe de n copies de l'instruction en cours d'écriture : mesure par différence avec le même programme sans le groupe
    integer base_cyc;
    task measure; input [8*40-1:0] what; input integer ncopies; input integer exp_lo; input integer exp_hi; input integer base;
        integer d;
        begin
            iss_run; run_dut; compare(what, 0);
            d = halt_cyc - base;
            if (d < exp_lo || d > exp_hi) begin
                err = err + 1;
                $display("  ERREUR duree %0s : %0d cycles pour %0d copies, attendu %0d a %0d", what, d, ncopies, exp_lo, exp_hi);
            end else $display("  duree %0s : %0d cycles pour %0d copies (attendu %0d a %0d)", what, d, ncopies, exp_lo, exp_hi);
            nrun = nrun + 1;
        end
    endtask
    integer ii, jj, kk, base_;
    reg [15:0] w1, w2;
    task dirigee;
        integer n;
        begin
            n = 8;
            // ---- HALT seul : mise en route + HALT (constante du banc) ----
            start_prog; em(16'h9000); poison;
            iss_run; run_dut; compare("HALT seul", 0);
            k_halt = halt_cyc;
            $display("  HALT seul : %0d cycles (mise en route et HALT)", k_halt);
            chkc(k_halt, OLD ? 3 : 2, OLD ? 3 : 2, "contrat (rapport 03 §2) : un programme reduit a HALT dure 2 cycles (3 avec l'ancien coeur)");
            nrun = nrun + 1;
            // ---- base : préambule + HALT ----
            start_prog; pre; em(16'h9000); poison; iss_run; run_dut; compare("preambule", 0); base_ = halt_cyc;
            chkc(base_, k_halt + 2 * C_ALU, k_halt + 2 * C_ALU, "preambule (LLI + LUI)");
            // ---- une instruction répétée 8 fois ----
            start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) em(e_r(4'h0, 3'd1, 3'd2, 3'd3, 3'd0)); em(16'h9000); poison;
            measure("ADD", n, n * C_ALU, n * C_ALU, base_);
            start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) em(e_r(4'h0, 3'd1, 3'd2, 3'd3, ii % 8)); em(16'h9000); poison;
            measure("ALU (8 fonctions)", n, n * C_ALU, n * C_ALU, base_);
            start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) em(e_i(4'h1, 3'd1, 3'd1, 6'd1)); em(16'h9000); poison;
            measure("ADDI", n, n * C_ALU, n * C_ALU, base_);
            start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) begin em(e_l(4'h4, 3'd2, 9'h055)); em(e_l(4'h5, 3'd2, 9'h0AA)); end em(16'h9000); poison;
            measure("LLI + LUI", 2 * n, 2 * n * C_ALU, 2 * n * C_ALU, base_);
            start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) em(e_r(4'hA, 3'd1, 3'd2, 3'd3, ii % 3)); em(16'h9000); poison;
            measure("MUL / MULHU / MULH", n, n * C_ALU, n * C_ALU, base_);
            start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) em(16'h0000); em(16'h9000); poison;
            measure("NOP", n, n * C_ALU, n * C_ALU, base_);
            // branchement pas pris : CMP R0,R0 (Z = 1) puis BNE
            start_prog; pre; em(e_r(4'h0, 3'd0, 3'd0, 3'd0, 3'd1)); for (ii = 0; ii < n; ii = ii + 1) em(e_b(3'd2, 9'd3)); em(16'h9000); poison;
            measure("Bcc pas pris", n, C_ALU + n * C_BR, C_ALU + n * C_BR, base_);
            // branchement pris (vers l'instruction suivante : saut de 0)
            start_prog; pre; em(e_r(4'h0, 3'd0, 3'd0, 3'd0, 3'd1)); for (ii = 0; ii < n; ii = ii + 1) em(e_b(3'd1, 9'd0)); em(16'h9000); poison;
            measure("Bcc pris", n, C_ALU + n * C_BR, C_ALU + n * (C_BR + X_TK), base_);
            // branchement pris par dessus une instruction
            start_prog; pre; em(e_r(4'h0, 3'd0, 3'd0, 3'd0, 3'd1));
            for (ii = 0; ii < n; ii = ii + 1) begin em(e_b(3'd0, 9'd1)); em(e_i(4'h3, 3'd1, 3'd6, 6'd31)); end em(16'h9000); poison;
            measure("B pris (saute un SW)", n, C_ALU + n * C_BR, C_ALU + n * (C_BR + X_TK), base_);
            // JAL +0
            start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) em(16'h7000); em(16'h9000); poison;
            measure("JAL", n, n * C_BR, n * (C_BR + X_TK), base_);
            // JALR vers l'instruction suivante : LLI R1, adresse ; JALR R2, R1, 0
            start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) begin em(e_l(4'h4, 3'd1, pp + 2)); em(e_i(4'h8, 3'd2, 3'd1, 6'd0)); end em(16'h9000); poison;
            measure("LLI + JALR", n, n * (C_ALU + C_BR), n * (C_ALU + C_BR + X_TK), base_);
            // SW, LW, SW suivis de SW (vers la RAM)
            start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) em(e_i(4'h3, 3'd1, 3'd6, ii)); em(16'h9000); poison;
            measure("SW en RAM (de suite)", n, n * C_SW, n * C_SW, base_);
            start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) em(e_i(4'h2, 3'd1, 3'd6, ii)); em(16'h9000); poison;
            measure("LW en RAM (de suite)", n, n * C_LW, n * C_LW, base_);
            start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) begin em(e_i(4'h3, 3'd1, 3'd6, ii)); em(e_i(4'h2, 3'd2, 3'd6, ii)); end em(16'h9000); poison;
            measure("SW puis LW de la meme adresse", 2 * n, n * (C_SW + C_LW), n * (C_SW + C_LW), base_);
            start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) begin em(e_i(4'h2, 3'd2, 3'd6, ii)); em(e_i(4'h3, 3'd2, 3'd6, ii + 8)); end em(16'h9000); poison;
            measure("LW puis SW de la valeur lue", 2 * n, n * (C_SW + C_LW), n * (C_SW + C_LW), base_);
            start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) begin em(e_i(4'h2, 3'd2, 3'd6, ii)); em(e_r(4'h0, 3'd3, 3'd2, 3'd2, 3'd0)); end em(16'h9000); poison;
            measure("LW puis ALU qui utilise la valeur", 2 * n, n * (C_ALU + C_LW), n * (C_ALU + C_LW), base_);
            // divisions
            start_prog; pre; em(e_l(4'h4, 3'd2, 9'd100)); em(e_l(4'h4, 3'd3, 9'd7));
            for (ii = 0; ii < 4; ii = ii + 1) em(e_r(4'hA, 3'd1, 3'd2, 3'd3, 3'd4 + ii)); em(16'h9000); poison;
            measure("DIVU REMU DIV REM (diviseur 7)", 4, 2 * C_ALU + 4 * C_DIV, 2 * C_ALU + 4 * C_DIV, base_);
            start_prog; pre; em(e_l(4'h4, 3'd2, 9'd100));
            for (ii = 0; ii < 4; ii = ii + 1) em(e_r(4'hA, 3'd1, 3'd2, 3'd0, 3'd4 + ii)); em(16'h9000); poison;
            measure("division par 0", 4, C_ALU + 4 * C_DV0, C_ALU + 4 * C_DV0, base_);
            // −32768 ÷ −1 : quotient −32768, reste 0 ; puis rangés
            start_prog; pre; em(e_l(4'h4, 3'd2, 9'd0)); em(e_l(4'h5, 3'd2, 9'h080)); em(e_i(4'h1, 3'd3, 3'd0, 6'h3F));
            em(e_r(4'hA, 3'd4, 3'd2, 3'd3, 3'd6)); em(e_r(4'hA, 3'd5, 3'd2, 3'd3, 3'd7));
            em(e_i(4'h3, 3'd4, 3'd6, 6'd0)); em(e_i(4'h3, 3'd5, 3'd6, 6'd1)); em(16'h9000); poison;
            run_check("-32768 / -1", 1);
            chk16(sm[DB], 16'h8000, "-32768 / -1 : quotient (ISS)");
            chk16(mem[DB], 16'h8000, "-32768 / -1 : quotient (coeur)");
            chk16(mem[DB + 1], 16'h0000, "-32768 / -1 : reste (coeur)");
            // SW puis LW de la même adresse : la valeur écrite revient
            start_prog; pre; em(e_l(4'h4, 3'd1, 9'h05A)); em(e_i(4'h3, 3'd1, 3'd6, 6'd0)); em(e_i(4'h2, 3'd2, 3'd6, 6'd0));
            em(e_i(4'h3, 3'd2, 3'd6, 6'd1)); em(16'h9000); poison;
            run_check("SW puis LW", 1);
            chk16(mem[DB + 1], 16'h005A, "SW puis LW : la valeur revient");
            // R0 : ecriture ignoree, lecture 0 ; JALR rd = rs1 ; LLI avec le bit 8 ; LUI conserve l'octet bas
            start_prog; pre; em(e_l(4'h4, 3'd0, 9'h0FF)); em(e_i(4'h3, 3'd0, 3'd6, 6'd0));
            em(e_l(4'h4, 3'd1, 9'h1A5)); em(e_i(4'h3, 3'd1, 3'd6, 6'd1)); em(e_l(4'h5, 3'd1, 9'h13C)); em(e_i(4'h3, 3'd1, 3'd6, 6'd2));
            em(e_l(4'h4, 3'd2, pp + 4)); em(e_i(4'h8, 3'd2, 3'd2, 6'd0)); em(16'h0000); em(16'h0000);
            em(e_i(4'h3, 3'd2, 3'd6, 6'd3)); em(16'h9000); poison;
            run_check("R0, LLI bit 8, LUI, JALR rd = rs1", 1);
            chk16(mem[DB], 16'h0000, "SW R0 : 0"); chk16(mem[DB + 1], 16'h00A5, "LLI bit 8 ignore"); chk16(mem[DB + 2], 16'h3CA5, "LUI garde l'octet bas");
            // code qui se modifie : un SW écrit l'instruction 3 places plus loin (ADDI R3,R0,1 devient ADDI R3,R0,7), il faut voir la NOUVELLE
            for (kk = 3; kk <= 6; kk = kk + 1) begin
                start_prog; pre;
                w1 = e_i(4'h1, 3'd3, 3'd0, 6'd7);
                em(e_l(4'h4, 3'd1, w1[7:0])); em(e_l(4'h5, 3'd1, {1'b0, w1[15:8]}));
                em(e_l(4'h4, 3'd2, pp + 1 + kk));                                    // adresse de l'instruction visée
                em(e_i(4'h3, 3'd1, 3'd2, 6'd0));                                     // SW : écrit l'instruction
                for (jj = 1; jj < kk; jj = jj + 1) em(16'h0000);                     // kk - 1 NOP entre le SW et la cible
                em(e_i(4'h1, 3'd3, 3'd0, 6'd1));                                     // cible : kk-ième instruction après le SW (ADDI R3, R0, 1)
                em(e_i(4'h3, 3'd3, 3'd6, 6'd0)); em(16'h9000); poison;
                run_check("code qui se modifie", 1);
                chk16(mem[DB], 16'h0007, "instruction ecrite par SW : la nouvelle s'execute (a partir de la 3e)");
            end
            // HALT et opcodes réservés : rien ne s'exécute après
            for (kk = 0; kk < 8; kk = kk + 1) begin
                start_prog; pre; em(e_l(4'h4, 3'd1, 9'h011));
                case (kk)
                0: em(16'h9000);  1: em(16'h9200);  2: em(16'h9E00);  3: em(16'hB000);  4: em(16'hF123);  5: em(16'hA003);  6: em(16'hA00B);  default: em(16'hD7FF);
                endcase
                em(e_i(4'h3, 3'd1, 3'd6, 6'd0)); em(e_i(4'h3, 3'd1, 3'd6, 6'd1)); em(16'h9000); poison;
                run_check("HALT / reserve : rien apres", 0);
                chk16(mem[DB] === 16'h0011 ? 16'h0011 : 16'h0000, 16'h0000, "aucune ecriture apres HALT / opcode reserve");
            end
            // JAL : R7 = adresse de l'instruction qui suit le JAL ; le saut va 2 instructions plus loin ; JALR rd = R7 renvoie
            start_prog; pre; em(16'h7002); em(e_i(4'h3, 3'd7, 3'd6, 6'd5)); em(e_i(4'h3, 3'd7, 3'd6, 6'd6));
            em(e_i(4'h3, 3'd7, 3'd6, 6'd0)); em(16'h9000); poison;
            run_check("JAL : R7", 1);
            chk16(mem[DB], 16'h0003, "JAL : R7 = adresse suivante");
            // les 8 conditions de branchement sur des drapeaux connus : les 9 couples (a, b) de CMP
            for (ii = 0; ii < 6; ii = ii + 1) begin
                start_prog; pre;
                case (ii)                                       // a, b
                0: begin em(e_l(4'h4, 3'd1, 9'd5));   em(e_l(4'h4, 3'd2, 9'd5));   end
                1: begin em(e_l(4'h4, 3'd1, 9'd3));   em(e_l(4'h4, 3'd2, 9'd9));   end
                2: begin em(e_l(4'h4, 3'd1, 9'd9));   em(e_l(4'h4, 3'd2, 9'd3));   end
                3: begin em(e_i(4'h1, 3'd1, 3'd0, 6'h3F)); em(e_l(4'h4, 3'd2, 9'd1)); end              // -1 contre 1
                4: begin em(e_l(4'h4, 3'd1, 9'd0)); em(e_l(4'h5, 3'd1, 9'h080)); em(e_i(4'h1, 3'd2, 3'd0, 6'd1)); end   // -32768 contre 1 (débordement)
                default: begin em(e_l(4'h4, 3'd1, 9'd0)); em(e_l(4'h5, 3'd1, 9'h07F)); em(e_i(4'h1, 3'd2, 3'd0, 6'h3F)); em(e_l(4'h4, 3'd3, 9'd0)); end   // 0x7F00 contre -1
                endcase
                em(e_r(4'h0, 3'd0, 3'd1, 3'd2, 3'd1));          // CMP R1, R2
                for (jj = 1; jj < 8; jj = jj + 1) begin
                    em(e_l(4'h4, 3'd4, 9'd1)); em(e_b(jj, 9'd1)); em(e_l(4'h4, 3'd4, 9'd0)); em(e_i(4'h3, 3'd4, 3'd6, jj));
                end
                em(16'h9000); poison;
                run_check("conditions de branchement", 1);
            end
        end
    endtask

    // ---- ISA v1.2 dirigée : LWX, SWX, SLLI, SRLI, SRAI, codes réservés de 0xD et 0xE ----
    // Chaque programme est exécuté par le modèle (V12 = 0 pour l'ancien cœur : ces codes y sont des HALT) : suite des accès comparée.
    task lad; input integer o;                           // les 7 conditions de branchement rangées en DB + o ... o + 6 (R4 s'en sert)
        integer j;
        begin
            for (j = 1; j < 8; j = j + 1) begin
                em(e_l(4'h4, 3'd4, 9'd1));  em(e_b(j, 9'd1));  em(e_l(4'h4, 3'd4, 9'd0));  em(e_i(4'h3, 3'd4, 3'd6, o + j - 1));
            end
        end
    endtask
    task shi; input [3:0] op; input [2:0] rd, rs1; input [1:0] fn; input [3:0] n; begin em({op, rd, rs1, fn, n}); end endtask
    task dirigee12;
        integer n, f;
        begin
            n = 8;
            start_prog; em(16'h9000); poison; iss_run; run_dut; compare("HALT seul", 0);
            k_halt = halt_cyc;
            chkc(k_halt, OLD ? 3 : 2, OLD ? 3 : 2, "contrat : un programme reduit a HALT dure 2 cycles (3 avec l'ancien coeur)");
            start_prog; pre; em(16'h9000); poison; iss_run; run_dut; compare("preambule", 0); base_ = halt_cyc;
            // ---- durées (nouveau cœur) ----
            if (V12) begin
                start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) shi(4'hE, 3'd1, 3'd2, ii % 3, ii); em(16'h9000); poison;
                measure("SLLI SRLI SRAI", n, n * C_ALU, n * C_ALU, base_);
                start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) em({4'hD, 3'd1, 3'd6, 3'd0, 3'd0}); em(16'h9000); poison;
                measure("LWX (rs2 = R0)", n, n * C_LW, n * C_LW, base_);
                start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) em({4'hD, 3'd1, 3'd6, 3'd0, 3'd1}); em(16'h9000); poison;
                measure("SWX (rs2 = R0)", n, n * C_SW, n * C_SW, base_);
                start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) begin em({4'hD, 3'd2, 3'd6, 3'd0, 3'd1}); em({4'hD, 3'd3, 3'd6, 3'd0, 3'd0}); end em(16'h9000); poison;
                measure("SWX puis LWX de la meme adresse", 2 * n, n * (C_SW + C_LW), n * (C_SW + C_LW), base_);
                start_prog; pre; for (ii = 0; ii < n; ii = ii + 1) begin em({4'hD, 3'd2, 3'd6, 3'd0, 3'd0}); shi(4'hE, 3'd3, 3'd2, 2'd0, 4'd3); end em(16'h9000); poison;
                measure("LWX puis SLLI sur la valeur lue", 2 * n, n * (C_LW + C_ALU), n * (C_LW + C_ALU), base_);
            end
            // ---- LWX, SWX : somme modulo 65 536, R0, rd = R0, drapeaux intacts ----
            start_prog; pre; em_li(3'd1, 16'hFFFF); em_li(3'd2, DB + 1); em_li(3'd3, 16'h1234);
            em({4'hD, 3'd3, 3'd1, 3'd2, 3'd1});                                     // SWX R3, R1, R2 : adresse FFFF + DB + 1 = DB
            em({4'hD, 3'd4, 3'd1, 3'd2, 3'd0});                                     // LWX R4, R1, R2
            em({4'hD, 3'd0, 3'd1, 3'd2, 3'd0});                                     // LWX R0, R1, R2 : lit sans rien ranger
            em({4'hD, 3'd0, 3'd0, 3'd6, 3'd1});                                     // SWX R0, R0, R6 : écrit 0 en DB
            em({4'hD, 3'd4, 3'd0, 3'd6, 3'd1});                                     // SWX R4, R0, R6 : écrit R4 en DB (rs1 = R0)
            em(e_i(4'h3, 3'd4, 3'd6, 6'd1)); em(16'h9000); poison;
            run_check("LWX / SWX : somme modulo 65536, R0", 1);
            if (V12) begin chk16(mem[DB], 16'h1234, "SWX : adresse FFFF + (DB + 1) = DB"); chk16(mem[DB + 1], 16'h1234, "LWX relit la valeur"); end
            // drapeaux : CMP 3 contre 5 (N, C), LWX / SWX / SLLI / SRAI en changent seulement Z et N (les deux derniers)
            for (f = 0; f < 6; f = f + 1) begin
                start_prog; pre;
                em_li(3'd1, 16'h8000); em_li(3'd2, 16'h8000);
                em(e_r(4'h0, 3'd3, 3'd1, 3'd2, 3'd0));                              // ADD : résultat 0, C = 1, V = 1, Z = 1
                case (f)
                0: em({4'hD, 3'd5, 3'd6, 3'd0, 3'd0});                              // LWX : drapeaux intacts
                1: em({4'hD, 3'd5, 3'd6, 3'd0, 3'd1});                              // SWX : drapeaux intacts
                2: shi(4'hE, 3'd5, 3'd1, 2'd0, 4'd0);                               // SLLI n = 0 : copie 0x8000, N = 1, Z = 0, C = V = 0
                3: shi(4'hE, 3'd5, 3'd1, 2'd1, 4'd15);                              // SRLI 15 : 1
                4: shi(4'hE, 3'd5, 3'd1, 2'd2, 4'd15);                              // SRAI 15 : 0xFFFF
                default: shi(4'hE, 3'd5, 3'd3, 2'd0, 4'd7);                         // SLLI du résultat 0 : Z = 1, N = 0, C = V = 0
                endcase
                em(e_i(4'h3, 3'd5, 3'd6, 6'd0));
                lad(1); em(16'h9000); poison;
                run_check("drapeaux apres LWX / SWX / decalages", 1);
            end
            // ---- décalages : toutes les valeurs de n sur quelques opérandes ----
            start_prog; pre;
            em_li(3'd1, 16'h8001); em_li(3'd2, 16'h7FFF); em_li(3'd7, 16'hA5C3);
            for (ii = 0; ii < 16; ii = ii + 1) begin
                shi(4'hE, 3'd3, 3'd1, 2'd0, ii); em(e_i(4'h3, 3'd3, 3'd6, ii));
                shi(4'hE, 3'd3, 3'd7, 2'd1, ii); em(e_i(4'h3, 3'd3, 3'd6, ii + 16));
                shi(4'hE, 3'd3, 3'd7, 2'd2, ii); em(e_i(4'h3, 3'd3, 3'd6, ii + 32));
            end
            em(16'h9000); poison;
            run_check("SLLI SRLI SRAI : n = 0 a 15", 1);
            if (V12) begin chk16(mem[DB + 15], 16'h8000, "SLLI 0x8001 << 15"); chk16(mem[DB + 16 + 15], 16'h0001, "SRLI 0xA5C3 >> 15"); chk16(mem[DB - 32 + 15], 16'hFFFF, "SRAI 0xA5C3 >> 15 (signe)"); end
            // ---- codes réservés : HALT, rien ne s'exécute après ----
            for (f = 0; f < 12; f = f + 1) begin
                start_prog; pre; em_li(3'd1, 16'h0055);
                case (f)
                0: em({4'hD, 3'd1, 3'd6, 3'd0, 3'd2});  1: em({4'hD, 3'd1, 3'd6, 3'd0, 3'd3});  2: em({4'hD, 3'd1, 3'd6, 3'd0, 3'd4});
                3: em({4'hD, 3'd1, 3'd6, 3'd0, 3'd5});  4: em({4'hD, 3'd1, 3'd6, 3'd0, 3'd6});  5: em({4'hD, 3'd1, 3'd6, 3'd0, 3'd7});
                6: em({4'hE, 3'd1, 3'd1, 2'b11, 4'd0}); 7: em({4'hE, 3'd2, 3'd1, 2'b11, 4'd9}); 8: em({4'hE, 3'd0, 3'd0, 2'b11, 4'd15});
                9: em({4'hD, 3'd7, 3'd7, 3'd7, 3'd7});  10: em({4'hD, 3'd0, 3'd0, 3'd0, 3'd2}); default: em({4'hE, 3'd7, 3'd7, 2'b11, 4'd15});
                endcase
                em(e_i(4'h3, 3'd1, 3'd6, 6'd0)); em(e_i(4'h3, 3'd1, 3'd6, 6'd1)); em(16'h9000); poison;
                run_check("code reserve de 0xD / 0xE : HALT", 0);
                chk16(mem[DB] === 16'h0055 && mem[DB + 1] === 16'h0055 ? 16'hDEAD : 16'h0000, 16'h0000, "rien ne s'execute apres un code reserve");
            end
            // ---- ancien cœur : LWX, SWX et décalages valides sont des HALT (ISS avec V12 = 0) ----
            if (!V12) begin
                start_prog; pre; em({4'hE, 3'd1, 3'd1, 2'b00, 4'd1}); em(e_i(4'h3, 3'd1, 3'd6, 6'd0)); em(16'h9000); poison;
                run_check("ancien coeur : SLLI = HALT", 0);
                start_prog; pre; em({4'hD, 3'd1, 3'd6, 3'd0, 3'd1}); em(e_i(4'h3, 3'd1, 3'd6, 6'd0)); em(16'h9000); poison;
                run_check("ancien coeur : SWX = HALT", 0);
            end
        end
    endtask
    task chk16; input [15:0] got, exp; input [8*110-1:0] what;
        begin if (got !== exp) begin err = err + 1; $display("  ERREUR %0s : %h, attendu %h", what, got, exp); end end
    endtask
    task chkc; input integer got, lo_, hi_; input [8*110-1:0] what;
        begin
            if (got < lo_ || got > hi_) begin err = err + 1; $display("  ERREUR %0s : %0d cycles, attendu %0d a %0d", what, got, lo_, hi_); end
            else $display("  %0s : %0d cycles", what, got);
        end
    endtask

    // =========================================================================
    //  Déroulement
    // =========================================================================
    integer np, bad_progs;
    initial begin
        rs = SEED; ws = SEED ^ 32'hDEADBEEF;
        for (np = 0; np < 65536; np = np + 1) begin mem[np] = 16'h0000; sm[np] = 16'h0000; end
        #100;
        gv12 = GV12;
        if (DIRECT == 2) begin
            dirigee12;
        end else if (DIRECT) begin
            // durées et cas particuliers : mémoire toujours prête (DWAIT et IWAIT sont ignorés ici)
            dirigee;
        end else begin
            // calibrage : HALT seul
            start_prog; em(16'h9000); poison; iss_run; run_dut; compare("HALT seul", 0);
            k_halt = halt_cyc;
            $display("  HALT seul : %0d cycles", k_halt);
            bad_progs = 0;
            for (np = 0; np < NPROG; np = np + 1) begin
                gen_random(30 + rn(120));
                iss_run;
                run_dut;
                compare("programme aleatoire", (DWAIT == 0 && IWAIT == 0) || OLD || 1);
                if (err_prog != 0) begin
                    bad_progs = bad_progs + 1;
                    $display("  (programme %0d, graine %h, %0d instructions executees)", np, SEED, xn_ins);
                    if (bad_progs >= 4) np = NPROG;
                end
            end
            $display("  %0d programmes aleatoires executes, %0d accesses de donnees dans le dernier", NPROG, ev_n);
        end
        $display("  %0d programmes au total, %0d en erreur", nrun + NPROG * (DIRECT ? 0 : 1), err);
        if (err == 0) $display("OK %0s", NAME); else $display("ECHEC %0s : %0d programme(s) en erreur", NAME, err);
        $finish;
    end
    initial begin #4_000_000_000; $display("ECHEC %0s : delai depasse", NAME); $finish; end
endmodule


// =============================================================================
//  Système complet : im1r_core (CPU + RAM + périphériques + cache) branché sur le modèle de la puce SDRAM (sdram/sdram_model.v)
// =============================================================================
//  Le programme (RAM, adresse 0) est fabriqué par le banc et posé dans la RAM du cœur par des écritures hiérarchiques ; il charge du code
//  dans la SDRAM par les fenêtres (SW), l'exécute (PC dans 0xC000–0xDFFF), puis fait HALT. Les observations se font au bord de la carte :
//  la sortie leds (registre LEDS 0xF030 = marqueurs de temps, un SW vers un registre rapide), les impulsions d_we / d_re du bus de
//  données (internes à im1r_core, mais ce sont celles que le cœur produit), la RAM relue à la fin, la sortie série, le modèle de la puce.
//
//  SCEN :  0 sw2        deux SW de suite vers chaque périphérique de la carte CPU (RAM, VRAM, LEDS, curseur, BANK0/1, SDRAM par les deux
//                       fenêtres, son, UART) : chaque écriture arrive, une fois, dans l'ordre, et se relit
//          1 sw2_es     deux SW de suite par le pont vers la carte E/S (im1es_top relié par les fils du bus) : compteur de transactions
//          2 hit        code SDRAM : boucle de 23 instructions : le 1er tour lit les lignes, les suivants ne coûtent aucun cycle de plus
//          3 conf       deux blocs à 2 048 mots d'écart (même ligne du cache) qui se renvoient la main : résultats justes, plus lent
//          4 noconf     les mêmes blocs sur deux lignes voisines : aussi vite qu'un « trouvé »
//          5 bank       changement de BANK1 : même adresse de fenêtre, autres banques = autre code ; BANK1 ne vide pas le cache
//          6 ecr        écriture dans une ligne présente (fenêtre 1, fenêtre 0) : l'instruction nouvelle s'exécute
//          7 alea       programme aléatoire en SDRAM, avec boucle et conflit de ligne à chaque tour, comparé à l'ISS ; rafraîchissements
module cpu_sys #(
    parameter [8*28-1:0] NAME = "tb_cpu_rapide_sys",
    parameter SCEN   = 0,
    parameter SEED   = 32'h13572468,
    parameter NINST  = 200,                  // SCEN 7 : instructions aléatoires
    parameter NLOOP  = 3,                    // SCEN 7 : passages
    parameter DX     = 0,                    // SCEN 9 à 12 : accès par LWX / SWX au lieu de LW / SW
    parameter NOPS   = 250,                  // SCEN 13 : opérations aléatoires
    parameter NIT    = 250,                  // SCEN 8 : tours
    parameter OFFS   = 16'h0000,             // SCEN 7 : position du programme dans la fenêtre (décalage, pas forcément multiple de 8)
    parameter TLIM_US = 8000                 // durée maximale de la simulation (µs)
) ();
`ifdef SYS_ANCIEN
    localparam RAP = 0;                      // im1r_cpu : sert à vérifier les bancs qui n'ont pas besoin du nouveau cœur
`else
    localparam RAP = 1;
`endif
    localparam OLD = (RAP == 0);
    localparam V12 = !OLD;
    localparam integer C_ALU = OLD ? 3 : 1, C_BR = OLD ? 3 : 1, C_SW = OLD ? 3 : 1, C_LW = OLD ? 5 : 3, C_DIV = OLD ? 20 : 18, C_DV0 = OLD ? 3 : 1;
    reg  [15:0] mem [0:65535];
    reg  [15:0] sm  [0:65535];
    `include "tb_cpu_rapide_gen.vh"

    reg clk_pix = 0, clk_usb = 0, rst_n = 0;
    always #19.8413 clk_pix = ~clk_pix;
    always #41.6667 clk_usb = ~clk_usb;
    wire dp, dm;
    assign (highz1, weak0) dp = 1'b0;
    assign (highz1, weak0) dm = 1'b0;
    wire dp_o, dm_o, oe;
    assign dp = oe ? dp_o : 1'bz;
    assign dm = oe ? dm_o : 1'bz;
    localparam CPB = 219;
    localparam real BIT = CPB * 39.6826;
    wire [5:0] leds; wire uart_tx, halted; reg uart_rx = 1;
    wire [9:0] qr, qg, qb;
    wire        s_cke, s_cs_n, s_ras_n, s_cas_n, s_we_n;
    wire [10:0] s_addr;
    wire [1:0]  s_ba;
    wire [3:0]  s_dqm;
    wire [31:0] dq, dq_o;
    wire        dq_oe;
    assign dq = dq_oe ? dq_o : 32'bz;
    wire        s_clk = ~clk_pix;
    em638325_model chip (.clk(s_clk), .cke(s_cke), .cs_n(s_cs_n), .ras_n(s_ras_n), .cas_n(s_cas_n), .we_n(s_we_n),
                         .dqm(s_dqm), .ba(s_ba), .a(s_addr), .dq(dq));
    // ---- carte E/S (SCEN 1) : comme tb_souris.v ----
    localparam ES = (SCEN == 1);
    wire       req, we_b, ad_oe, ack_cpu, rdy_n_cpu;
    wire [7:0] ad_o;
    tri1 [7:0] bus_cpu;
    wire [15:0] REMOTE = ES ? 16'h0399 : 16'h0000;
    wire [15:0] SAFE   = ES ? 16'h0191 : 16'h0000;
    im1r_core #(.MONITOR_HEX("monitor_uart.hex"), .FONT_HEX("font_ref.hex"), .LED_MODE(0),
                .CLK_HZ(25200000), .UART_CPB(CPB), .USB_MS_TICKS(300), .USB_POLL_MS(2),
                .REMOTE_MASK(ES ? 16'h0399 : 16'h0000), .REMOTE_SAFE(ES ? 16'h0191 : 16'h0000),
                .SDRAM_RD_EXTRA(0), .CPU_RAPIDE(RAP)) dut (
        .clk_pix(clk_pix), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(clk_usb), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(leds), .uart_tx(uart_tx), .uart_rx(uart_rx),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(dp), .usb_dm_i(dm), .usb_dp_o(dp_o), .usb_dm_o(dm_o), .usb_oe(oe),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb),
        .sd_cke(s_cke), .sd_cs_n(s_cs_n), .sd_ras_n(s_ras_n), .sd_cas_n(s_cas_n), .sd_we_n(s_we_n),
        .sd_addr(s_addr), .sd_ba(s_ba), .sd_dqm(s_dqm), .sd_dq_i(dq), .sd_dq_o(dq_o), .sd_dq_oe(dq_oe),
        .bus_req_es(req), .bus_we(we_b), .bus_ad_o(ad_o), .bus_ad_oe(ad_oe), .bus_ad_i(bus_cpu),
        .bus_ack_es(ack_cpu), .bus_rdy_n_es(rdy_n_cpu),
        .halted(halted));
    wire [7:0] cpu_drv = ad_oe ? ad_o : 8'hzz;
    assign bus_cpu = cpu_drv;
    reg clk27 = 0;
    always #18.5185 clk27 = ~clk27;
    generate if (ES) begin : g_es
        localparam real D = 6.0;
        wire es_clk, es_rst_n, es_req, es_we, es_ack, es_rdy_n;
        wire [7:0] cpu_drv_at_es, es_drv_at_cpu;
        wire [5:0] es_led_n;
        assign #(D) es_clk = ~clk_pix;
        assign #(D) es_rst_n = rst_n;
        assign #(D) es_req = req;
        assign #(D) es_we = we_b;
        assign #(D) cpu_drv_at_es = cpu_drv;
        tri1 [7:0] bus_es;
        assign bus_es = cpu_drv_at_es;
        im1es_top #(.USB_MS_TICKS(1200), .USB_POLL_MS(2)) es (
            .clk27(clk27), .s1(1'b0), .s2(1'b0), .led_n(es_led_n), .ws2812(),
            .bus_clk(es_clk), .bus_rst_n(es_rst_n), .bus_we(es_we), .bus_ad(bus_es),
            .bus_req(es_req), .bus_ack(es_ack), .bus_rdy_n(es_rdy_n),
            .uart_tx(), .uart_rx(1'b1), .usb_dp(), .usb_dm(), .usb2_dp(), .usb2_dm()
        );
        wire [7:0] es_drv = es.u_core.ad_oe ? es.u_core.ad_o : 8'hzz;
        assign #(D) es_drv_at_cpu = es_drv;
        assign bus_cpu = es_drv_at_cpu;
        assign #(D) ack_cpu = es_ack;
        assign #(D) rdy_n_cpu = es_rdy_n;
    end else begin : g_none
        assign ack_cpu = 1'b0;
        assign rdy_n_cpu = 1'b1;
    end endgenerate

    // ---- observation : cycles, journal des LEDS (marqueurs), compte des accès aux adresses surveillées, sortie série ----
    integer cyc = 0, halt_cyc = -1;
    always @(posedge clk_pix) if (rst_n) begin cyc <= cyc + 1; if (halted && halt_cyc < 0) halt_cyc <= cyc; end
    integer ln = 0;
    integer lt [0:4095];
    reg [5:0] lv [0:4095];
    reg [5:0] lprev = 6'h00;
    always @(posedge clk_pix) if (rst_n) begin
        if (leds !== lprev) begin if (ln < 4096) begin lt[ln] = cyc; lv[ln] = leds; end ln = ln + 1; lprev = leds; end
    end
    reg        watch [0:65535];
    integer    xw [0:65535], xr [0:65535], nw_seen [0:65535], nr_seen [0:65535];
    integer    ev_dbl = 0, wslow = 0;
    reg        pwe = 0, pre_ = 0;
    always @(posedge clk_pix) if (rst_n) begin
        if (dut.d_we && dut.d_re) ev_dbl = ev_dbl + 1;
        if (dut.d_we && watch[dut.d_addr]) nw_seen[dut.d_addr] = nw_seen[dut.d_addr] + 1;
        if (dut.d_re && watch[dut.d_addr]) nr_seen[dut.d_addr] = nr_seen[dut.d_addr] + 1;
    end
    reg [7:0] txlog [0:255];
    integer ntx = 0, bi_;
    reg [7:0] cur;
    always begin
        wait (uart_tx == 0);
        #(BIT/2);
        for (bi_ = 0; bi_ < 8; bi_ = bi_ + 1) begin #(BIT); cur[bi_] = uart_tx; end
        #(BIT);
        txlog[ntx % 256] = cur; ntx = ntx + 1;
    end

    integer ii, tt [0:63];
    // ---- fabrication ----
    localparam [15:0] STG = 16'h4000;                  // zone de la RAM où le banc dépose le code destiné à la SDRAM (le programme le recopie)
    localparam [15:0] WIN = 16'hC000;
    task lw;  input [2:0] rd, rb; input [5:0] off; begin em(e_i(4'h2, rd, rb, off)); end endtask
    task sw;  input [2:0] rs, rb; input [5:0] off; begin em(e_i(4'h3, rs, rb, off)); end endtask
    task addi; input [2:0] rd, rs; input [5:0] im; begin em(e_i(4'h1, rd, rs, im)); end endtask
    task nops; input integer n; integer q; begin for (q = 0; q < n; q = q + 1) em(16'h0000); end endtask
    task ret_;  begin em(e_i(4'h8, 3'd0, 3'd7, 6'd0)); end endtask                       // JALR R0, R7, 0
    task bne_back; input integer target; begin em(e_b(3'd2, target - (pp + 1))); end endtask
    task wait_sdram;                                                                      // attend SDRAM_STAT = 1
        integer l0;
        begin
            em_li(3'd2, 16'hF062); l0 = pp; lw(3'd1, 3'd2, 6'd0); addi(3'd1, 3'd1, 6'h3F); bne_back(l0);
        end
    endtask
    task set_io; input [15:0] a; input [15:0] v;                                          // écrit v dans le registre a (R2, R1)
        begin em_li(3'd2, a); em_li(3'd1, v); sw(3'd1, 3'd2, 6'd0); nwant(a, 1); end
    endtask
    task copy_in; input [15:0] src; input [15:0] dst; input integer n;                   // le programme recopie n mots de src (RAM) vers dst
        integer l0;
        begin
            em_li(3'd1, src); em_li(3'd2, dst); em_li(3'd3, n);
            l0 = pp; lw(3'd4, 3'd1, 6'd0); sw(3'd4, 3'd2, 6'd0); addi(3'd1, 3'd1, 6'd1); addi(3'd2, 3'd2, 6'd1); addi(3'd3, 3'd3, 6'h3F); bne_back(l0);
        end
    endtask
    // dépose les mots de l'image [a, a+n) (déjà écrits dans mem[] / sm[] à ces adresses) dans la zone de transit, puis fait recopier
    integer stg_off = 0;
    task push_img; input [15:0] a; input integer n;
        integer q;
        begin
            for (q = 0; q < n; q = q + 1) begin mem[STG + stg_off + q] = mem[a + q]; sm[STG + stg_off + q] = mem[a + q]; end
            copy_in(STG + stg_off, a, n);
            stg_off = stg_off + n;
        end
    endtask
    integer drv;                                       // position du programme principal pendant qu'on écrit une image : on sauve pp
    reg [15:0] pp_img_a;
    integer pp_img_n;
    task img_begin; input [15:0] a; begin drv = pp; pp = a; pp_img_a = a; end endtask
    task img_end; begin pp_img_n = pp - pp_img_a; pp = drv; push_img(pp_img_a, pp_img_n); end endtask

    task mark; input [5:0] v; begin em(e_l(4'h4, 3'd4, {3'b000, v})); sw(3'd4, 3'd5, 6'd0); end endtask   // LEDS <- v (R5 = 0xF030)
    task call_win; input [15:0] a; begin em_li(3'd2, a); em(e_i(4'h8, 3'd7, 3'd2, 6'd0)); end endtask   // JALR R7, R2, 0

    // résultats : mots rangés en 0x2000 + k (k < 32) par le programme
    integer nres = 0;
    reg [15:0] xres [0:63];
    reg [15:0] mres [0:63];                            // masque de comparaison
    task want; input integer k; input [15:0] v; input [15:0] m; begin xres[k] = v; mres[k] = m; if (k >= nres) nres = k + 1; end endtask

    integer err = 0;
    task chk; input integer cond; input [8*110-1:0] what;
        begin if (!cond) begin err = err + 1; $display("  ERREUR %0s", what); end else $display("  ok : %0s", what); end
    endtask
    // marqueur v : première occurrence à partir de lcur ; renvoie le cycle (-1 si absent)
    integer lcur = 0, t_;
    task nextled; input [5:0] v; integer q;
        begin
            t_ = -1;
            for (q = lcur; q < ln && q < 4096 && t_ < 0; q = q + 1) if (lv[q] === v) begin t_ = lt[q]; lcur = q + 1; end
            if (t_ < 0) begin err = err + 1; $display("  ERREUR marqueur LEDS %0d absent du journal", v); end
        end
    endtask

    integer q1, q2, tA, tB, d1, d2;
    reg [15:0] w_;
    task build_sw2;
        begin
            pp = 0; em_li(3'd6, DB); em_li(3'd5, 16'hF030);
            wait_sdram;
            set_io(16'hF060, 16'h0003); set_io(16'hF061, 16'h0004);         // BANK0 = 3, BANK1 = 4 : la paire P4 les change de suite
            // P0 : RAM
            pair(16'h2100, 16'h1111, 16'h2101, 16'h2222, 0, 1, 1, 1);
            // P1 : VRAM
            pair(16'h8000, 16'h0041, 16'h8001, 16'h0042, 2, 3, 1, 1);
            // P2 : LEDS deux fois (pas de relecture)
            pair(16'hF030, 16'h0015, 16'hF030, 16'h002A, 4, 5, 0, 0);
            // P3 : curseur
            pair(16'hF010, 16'h0123, 16'hF011, 16'h0003, 6, 7, 1, 1);
            // P4 : BANK0 / BANK1
            pair(16'hF060, 16'h0005, 16'hF061, 16'h0006, 8, 9, 1, 1);
            // P5 : fenêtre 0 de la SDRAM, deux mots voisins
            pair(16'hA000, 16'h5A5A, 16'hA001, 16'hA5A5, 10, 11, 1, 1);
            // P6 : fenêtre 0 puis fenêtre 1
            pair(16'hA010, 16'h1234, 16'hC010, 16'h4321, 12, 13, 1, 1);
            // P7 : fenêtre 1 puis fenêtre 1 (la même adresse deux fois, deux valeurs : la 2e reste)
            pair(16'hC020, 16'h0F0F, 16'hC020, 16'hF0F0, 14, 15, 1, 0);
            // P8 : son : deux mots dans la FIFO
            pair(16'hF071, 16'h8001, 16'hF071, 16'h8002, 16, 17, 0, 0);
            em_li(3'd2, 16'hF072); lw(3'd1, 3'd2, 6'd0); em_li(3'd3, 16'h07FF); em(e_r(4'h0, 3'd1, 3'd1, 3'd3, 3'd2)); sw(3'd1, 3'd6, 6'd16);
            xr[16'hF072] = xr[16'hF072] + 1; watch[16'hF072] = 1;
            want(16, 16'h0002, 16'hFFFF);
            // P9 : UART : une écriture quelconque juste avant et juste après une écriture de l'UART
            pair(16'hF030, 16'h0001, 16'hF041, 16'h0041, 18, 19, 0, 0);
            uart_wait;
            pair(16'hF041, 16'h0042, 16'hF030, 16'h0002, 20, 21, 0, 0);
            uart_wait;
            // P10 : trois écritures de suite vers trois registres différents
            em_li(3'd1, 16'h0111); em_li(3'd2, 16'h0222); em_li(3'd3, 16'h0333); em_li(3'd4, 16'hF010); em_li(3'd7, 16'hF011);
            em(e_i(4'h3, 3'd1, 3'd4, 6'd0)); em(e_i(4'h3, 3'd2, 3'd7, 6'd0)); em(e_i(4'h3, 3'd3, 3'd4, 6'd0));
            nwant(16'hF010, 2); nwant(16'hF011, 1);
            lw(3'd1, 3'd4, 6'd0); sw(3'd1, 3'd6, 6'd22); lw(3'd1, 3'd7, 6'd0); sw(3'd1, 3'd6, 6'd23);
            xr[16'hF010] = xr[16'hF010] + 1; xr[16'hF011] = xr[16'hF011] + 1;
            want(22, 16'h0333, 16'h0FFF); want(23, 16'h0002, 16'h0003);
            em(16'h9000);
        end
    endtask

    // ---- SCEN 1 : deux SW de suite par le pont vers la carte E/S ----
    task cnt_read; input integer k;                                                       // LINK_CNT (R5 + 2) -> résultat k
        begin lw(3'd1, 3'd5, 6'd2); sw(3'd1, 3'd6, k); end
    endtask
    task build_es;
        integer l0;
        begin
            pp = 0; em_li(3'd6, DB); em_li(3'd5, 16'hF090); em_li(3'd7, 16'hF071);
            // attend que la carte E/S réponde : LINK_ID = 0xE501
            l0 = pp; lw(3'd1, 3'd5, 6'd1); em_li(3'd2, 16'hE501); em(e_r(4'h0, 3'd0, 3'd1, 3'd2, 3'd1)); em(e_b(3'd2, l0 - (pp + 1)));
            em_li(3'd3, 16'hA5A5); em_li(3'd4, 16'h5A5A);
            cnt_read(0); cnt_read(1);                                                      // deux lectures de suite : le surcoût d'une lecture
            cnt_read(2); sw(3'd3, 3'd5, 6'd0); sw(3'd4, 3'd5, 6'd0); cnt_read(3);          // deux SW vers LINK_TEST
            lw(3'd1, 3'd5, 6'd0); sw(3'd1, 3'd6, 6'd4);
            cnt_read(5); sw(3'd3, 3'd5, 6'd0); sw(3'd4, 3'd7, 6'd0); cnt_read(6);          // LINK_TEST puis AUD_DATA
            cnt_read(7); sw(3'd3, 3'd5, 6'd0); sw(3'd4, 3'd5, 6'd0); sw(3'd3, 3'd5, 6'd0); cnt_read(8);   // trois SW de suite
            lw(3'd1, 3'd5, 6'd0); sw(3'd1, 3'd6, 6'd9);
            em_li(3'd1, 16'h0001); em_li(3'd2, 16'h0002); em_li(3'd4, 16'hF030);
            cnt_read(10); sw(3'd1, 3'd4, 6'd0); sw(3'd2, 3'd4, 6'd0); cnt_read(11);        // deux SW vers les LEDS (carte E/S)
            em(16'h9000);
        end
    endtask
    task dcnt; input integer k0, k1, nw; input [8*100-1:0] what; integer base_, r0, r1, r2, r3;
        begin
            r0 = dut.u_ram.mem[DB + 0]; r1 = dut.u_ram.mem[DB + 1]; base_ = (r1 - r0) & 16'hFFFF;
            r2 = dut.u_ram.mem[DB + k0]; r3 = dut.u_ram.mem[DB + k1];
            chk((((r3 - r2) & 16'hFFFF) - base_) == nw, what);
            if ((((r3 - r2) & 16'hFFFF) - base_) != nw) $display("      (LINK_CNT %0d -> %0d, une lecture = %0d)", r2, r3, base_);
        end
    endtask
    task nwant; input [15:0] a; input integer n; begin watch[a] = 1; xw[a] = xw[a] + n; end endtask
    // deux SW de suite : (a1 <- v1) puis (a2 <- v2), puis relecture de a1 (rés. k1) et a2 (rés. k2) si rd1 / rd2
    task pair; input [15:0] a1, v1, a2, v2; input integer k1, k2, rd1, rd2;
        begin
            em_li(3'd1, v1); em_li(3'd2, v2); em_li(3'd3, a1); em_li(3'd4, a2);
            sw(3'd1, 3'd3, 6'd0); sw(3'd2, 3'd4, 6'd0);                           // <-- les deux SW de suite
            nwant(a1, 1); nwant(a2, 1);
            if (rd1) begin lw(3'd1, 3'd3, 6'd0); sw(3'd1, 3'd6, k1); watch[a1] = 1; xr[a1] = xr[a1] + 1; want(k1, (a1 == a2) ? v2 : v1, 16'hFFFF); end
            if (rd2) begin lw(3'd2, 3'd4, 6'd0); sw(3'd2, 3'd6, k2); watch[a2] = 1; xr[a2] = xr[a2] + 1; want(k2, v2, 16'hFFFF); end
        end
    endtask
    task uart_wait;                                                                       // attend « émetteur libre » (UART_STATUS [1])
        integer l0;
        begin
            em_li(3'd2, 16'hF040); l0 = pp; lw(3'd1, 3'd2, 6'd0); em_li(3'd3, 16'h0002); em(e_r(4'h0, 3'd1, 3'd1, 3'd3, 3'd2));
            em(e_b(3'd1, l0 - (pp + 1)));                                             // BEQ : tant que [1] = 0
        end
    endtask


    // ---- SCEN 2 à 6 : blocs de code en SDRAM ----
    task blk_nop_ret; input [15:0] a; input [15:0] val; input integer nnop;              // LLI R1,val ; nnop NOP ; RET
        begin img_begin(a); em(e_l(4'h4, 3'd1, {1'b0, val[7:0]})); nops(nnop); ret_; img_end; end
    endtask
    task build_hit;
        integer l0;
        begin
            pp = 0; em_li(3'd6, DB); em_li(3'd5, 16'hF030);
            wait_sdram; set_io(16'hF061, 16'h0007);
            img_begin(16'hC000); l0 = pp; sw(3'd3, 3'd5, 6'd0);
            for (ii = 0; ii < 20; ii = ii + 1) addi(3'd1, 3'd1, 6'd1);
            addi(3'd3, 3'd3, 6'h3F); em(e_b(3'd2, l0 - (pp + 1))); ret_; img_end;
            em_li(3'd3, 12); em_li(3'd1, 0); call_win(16'hC000);
            sw(3'd1, 3'd6, 6'd0); want(0, 16'd240, 16'hFFFF);
            em(16'h9000);
        end
    endtask
    integer nit = 12;
    task build_conf; input integer conflit;
        integer l0; reg [15:0] ba;
        begin
            ba = conflit ? 16'hC800 : 16'hC008;
            pp = 0; em_li(3'd6, DB); em_li(3'd5, 16'hF030);
            wait_sdram; set_io(16'hF061, 16'h0007);
            img_begin(16'hC000);
            sw(3'd3, 3'd5, 6'd0); addi(3'd1, 3'd1, 6'd1); addi(3'd2, 3'd2, 6'd3); em_li(3'd4, ba); addi(3'd3, 3'd3, 6'h3F); em(e_i(4'h8, 3'd0, 3'd4, 6'd0));
            img_end;
            img_begin(ba); em(e_b(3'd1, 9'd3)); em_li(3'd4, 16'hC000); em(e_i(4'h8, 3'd0, 3'd4, 6'd0)); ret_; img_end;
            em_li(3'd3, nit); em_li(3'd1, 0); em_li(3'd2, 0); call_win(16'hC000);
            sw(3'd1, 3'd6, 6'd0); sw(3'd2, 3'd6, 6'd1); want(0, nit, 16'hFFFF); want(1, 16'hC000 + 3 * nit, 16'hFFFF);                       // R2 = adresse d'appel (0xC000) + 12 x 3
            em(16'h9000);
        end
    endtask
    task callm; input integer k; input [15:0] a; input [15:0] bank; input integer res;     // BANK1 <- bank ; mark(2k+1) ; appel ; mark(2k+2) ; R1 -> résultat
        begin
            set_io(16'hF061, bank); mark(2 * k + 1); call_win(a); mark(2 * k + 2); sw(3'd1, 3'd6, res);
        end
    endtask
    task build_bank;
        begin
            pp = 0; em_li(3'd6, DB); em_li(3'd5, 16'hF030);
            wait_sdram;
            set_io(16'hF061, 16'h0007); blk_nop_ret(16'hC000, 16'h0011, 12);
            set_io(16'hF061, 16'h0009); blk_nop_ret(16'hC000, 16'h0022, 12);
            set_io(16'hF061, 16'h000D); blk_nop_ret(16'hC080, 16'h0044, 12);
            callm(0, 16'hC000, 16'h0007, 0);
            callm(1, 16'hC000, 16'h0007, 1);
            callm(2, 16'hC080, 16'h000D, 2);
            callm(3, 16'hC000, 16'h0007, 3);
            callm(4, 16'hC000, 16'h0009, 4);
            callm(5, 16'hC000, 16'h0007, 5);
            want(0, 16'h0011, 16'hFFFF); want(1, 16'h0011, 16'hFFFF); want(2, 16'h0044, 16'hFFFF);
            want(3, 16'h0011, 16'hFFFF); want(4, 16'h0022, 16'hFFFF); want(5, 16'h0011, 16'hFFFF);
            em(16'h9000);
        end
    endtask
    task st_word; input [15:0] a; input [15:0] v;                                          // SW v -> a (R3, R2)
        begin em_li(3'd3, v); em_li(3'd2, a); sw(3'd3, 3'd2, 6'd0); end
    endtask
    task build_ecr;
        begin
            pp = 0; em_li(3'd6, DB); em_li(3'd5, 16'hF030);
            wait_sdram;
            set_io(16'hF060, 16'h0007); set_io(16'hF061, 16'h0007);
            img_begin(16'hC000); nops(11); addi(3'd1, 3'd0, 6'd1); nops(9); ret_; img_end;      // ADDI R1,R0,1 en 0xC00B
            callm(0, 16'hC000, 16'h0007, 0);                                                    // 1
            st_word(16'hC00B, e_i(4'h1, 3'd1, 3'd0, 6'd7));                                     // fenêtre 1
            callm(1, 16'hC000, 16'h0007, 1);                                                    // 7
            st_word(16'hA00B, e_i(4'h1, 3'd1, 3'd0, 6'd9));                                     // fenêtre 0, même banque : même adresse réelle
            callm(2, 16'hC000, 16'h0007, 2);                                                    // 9
            em_li(3'd2, 16'hC00B); lw(3'd1, 3'd2, 6'd0); sw(3'd1, 3'd6, 6'd3);                  // relecture par la fenêtre 1
            st_word(16'hC010, 16'h0000);                                                        // autre ligne (0xC010 : un NOP de plus)
            callm(3, 16'hC000, 16'h0007, 3 + 1);                                                // 9 encore
            st_word(16'hC00B, e_i(4'h1, 3'd1, 3'd0, 6'd5));
            callm(4, 16'hC000, 16'h0007, 5);                                                    // 5
            callm(5, 16'hC000, 16'h0007, 6);                                                    // 5 (ligne revenue)
            want(0, 16'd1, 16'hFFFF); want(1, 16'd7, 16'hFFFF); want(2, 16'd9, 16'hFFFF);
            want(3, e_i(4'h1, 3'd1, 3'd0, 6'd9), 16'hFFFF); want(4, 16'd9, 16'hFFFF); want(5, 16'd5, 16'hFFFF); want(6, 16'd5, 16'hFFFF);
            em(16'h9000);
        end
    endtask
    integer pend;
    task build_alea;
        begin
            gbase = 16'hC000 + OFFS; gspan = NINST * 4 + 64; gloop = 1; gnloop = NLOOP;
            gen_random(NINST);
            pend = pp;                                                                         // juste après le HALT (le « poison » qui suit n'est pas recopié)
            pp = 0; em_li(3'd6, DB); em_li(3'd5, 16'hF030);
            wait_sdram; set_io(16'hF061, 16'h0005);
            push_img(gbase, pend - gbase);
            push_img(gtramp, 8);
            em_li(3'd2, gbase); em(e_i(4'h8, 3'd0, 3'd2, 6'd0));
            for (ii = pp; ii < pp + 4; ii = ii + 1) begin mem[ii] = 16'h9000; sm[ii] = 16'h9000; end
            sm[16'hF062] = 16'h0001;
        end
    endtask


    // ---- SCEN 9 à 13 : cache de données (rapport 03 §3) ----
    // Modèle de la SDRAM vue par le CPU : contenu initial de la puce (formule de sdram_model.v) + écritures du programme.
    function [15:0] sdw; input [21:0] fa;                                               // mot d'adresse réelle fa tel que la puce le contient au départ
        reg [20:0] idx; reg [31:0] v;
        begin idx = {fa[10:9], fa[21:11], fa[8:1]}; v = ({11'b0, idx} * 32'h9E3779B1) ^ 32'hA5C31F27; sdw = fa[0] ? v[31:16] : v[15:0]; end
    endfunction
    reg        ovv [0:131071];                                                          // écritures déjà faites : index = banque * 8192 + décalage (banque < 16)
    reg [15:0] ovd [0:131071];
    function [15:0] rdm; input integer bank; input integer off;
        begin rdm = ovv[bank * 8192 + off] ? ovd[bank * 8192 + off] : sdw({bank[8:0], off[12:0]}); end
    endfunction
    task wrm; input integer bank; input integer off; input [15:0] v; begin ovv[bank * 8192 + off] = 1'b1; ovd[bank * 8192 + off] = v; end endtask
    integer bk0 = 0, bk1 = 1, rk = 0;                                                   // banques en cours, prochain résultat
    function [15:0] wbase; input integer win; begin wbase = win ? 16'hC000 : 16'hA000; end endfunction
    function integer bkof; input integer win; begin bkof = win ? bk1 : bk0; end endfunction
    task dset; input integer win; input integer b;                                      // BANK0 / BANK1 <- b
        begin set_io(16'hF060 + win, b); if (win) bk1 = b; else bk0 = b; end
    endtask
    task lwx;  input [2:0] rd, rs1, rs2; begin em({4'hD, rd, rs1, rs2, 3'd0}); end endtask
    task swx;  input [2:0] rd, rs1, rs2; begin em({4'hD, rd, rs1, rs2, 3'd1}); end endtask
    task d_ld; input integer win; input integer off; input integer x;                    // R1 <- mot (fenêtre, décalage) ; rangé en résultat rk
        begin
            if (x) begin em_li(3'd2, wbase(win)); em_li(3'd3, off); lwx(3'd1, 3'd2, 3'd3); end
            else begin em_li(3'd2, wbase(win) + off); lw(3'd1, 3'd2, 6'd0); end
            sw(3'd1, 3'd6, rk); want(rk, rdm(bkof(win), off), 16'hFFFF); rk = rk + 1;
        end
    endtask
    task d_st; input integer win; input integer off; input [15:0] v; input integer x;   // mot <- v
        begin
            em_li(3'd1, v);
            if (x) begin em_li(3'd2, wbase(win)); em_li(3'd3, off); swx(3'd1, 3'd2, 3'd3); end
            else begin em_li(3'd2, wbase(win) + off); sw(3'd1, 3'd2, 6'd0); end
            wrm(bkof(win), off, v);
        end
    endtask
    task d_swlw; input integer wW, offW; input [15:0] v; input integer wR, offR;         // SW puis, au cycle suivant, LW d'une autre adresse (lecture absente pendant l'écriture)
        begin
            em_li(3'd1, v); em_li(3'd2, wbase(wW) + offW); em_li(3'd3, wbase(wR) + offR);
            sw(3'd1, 3'd2, 6'd0); lw(3'd7, 3'd3, 6'd0);
            wrm(bkof(wW), offW, v);
            sw(3'd7, 3'd6, rk); want(rk, rdm(bkof(wR), offR), 16'hFFFF); rk = rk + 1;
        end
    endtask
    task d_swsw; input integer wA, offA; input [15:0] vA; input integer wB, offB; input [15:0] vB;   // deux SW de suite
        begin
            em_li(3'd1, vA); em_li(3'd7, vB); em_li(3'd2, wbase(wA) + offA); em_li(3'd3, wbase(wB) + offB);
            sw(3'd1, 3'd2, 6'd0); sw(3'd7, 3'd3, 6'd0);
            wrm(bkof(wA), offA, vA); wrm(bkof(wB), offB, vB);
        end
    endtask
    task dc_start; input integer b0, b1;
        begin
            pp = 0; rk = 0; nres = 0; em_li(3'd6, DB); em_li(3'd5, 16'hF030);
            wait_sdram; dset(0, b0); dset(1, b1);
        end
    endtask
    // lecture d'un mot entre deux marqueurs (durée mesurée) : marqueurs m et m + 1
    task d_ld_m; input integer win; input integer off; input integer m;
        begin
            em_li(3'd2, wbase(win) + off);
            mark(m); lw(3'd1, 3'd2, 6'd0); mark(m + 1);
            sw(3'd1, 3'd6, rk); want(rk, rdm(bkof(win), off), 16'hFFFF); rk = rk + 1;
        end
    endtask
    // ---- 9 / 10 : lecture trouvée = 3 cycles, comme la RAM ----
    task dhit_seq; input [15:0] base; input integer r0; input integer ma;
        integer k, ko;
        begin
            em_li(3'd2, base);
            mark(ma);
            if (DX) em(e_l(4'h4, 3'd4, 9'd3));
            for (k = 0; k < 8; k = k + 1) begin
                ko = DX ? (k % 4) : k;
                if (DX) lwx(3'd1, 3'd2, (ko == 0) ? 3'd0 : (ko == 1) ? 3'd3 : (ko == 2) ? 3'd7 : 3'd4);
                else    lw(3'd1, 3'd2, k);
                sw(3'd1, 3'd6, r0 + k);
            end
            mark(ma + 1);
        end
    endtask
    task build_dhit;
        integer k, ko;
        begin
            dc_start(7, 7);
            for (k = 0; k < 8; k = k + 1) begin mem[16'h2200 + k] = rdm(7, 16'h100 + k); sm[16'h2200 + k] = mem[16'h2200 + k]; end
            em_li(3'd3, 1); em_li(3'd7, 2);
            dhit_seq(16'hA100, 0, 1);                                                    // absente
            dhit_seq(16'hA100, 8, 3);                                                    // trouvée
            dhit_seq(16'h2200, 16, 5);                                                   // RAM, même suite d'instructions
            dhit_seq(16'hC100, 24, 7);                                                   // trouvée, vue par l'autre fenêtre (même adresse réelle)
            for (k = 0; k < 32; k = k + 1) begin
                ko = DX ? (k % 8) % 4 : k % 8;
                want(k, rdm(7, 16'h100 + ko), 16'hFFFF);
            end
            // écritures dans la ligne présente : durée affichée, puis relecture
            em_li(3'd1, 16'h5A5A); em_li(3'd2, 16'hA100);
            mark(9); for (k = 0; k < 8; k = k + 1) sw(3'd1, 3'd2, k); mark(10);
            lw(3'd1, 3'd2, 6'd3); sw(3'd1, 3'd6, 32); want(32, 16'h5A5A, 16'hFFFF);
            em(16'h9000);
        end
    endtask
    // ---- 11 / 12 : cohérence ----
    task build_dcoh;
        integer k;
        begin
            dc_start(7, 7);
            d_st(0, 16'h200, 16'h1111, DX); d_ld(0, 16'h200, DX);                         // SW puis LW, ligne absente
            d_ld(0, 16'h208, DX); d_st(0, 16'h20B, 16'h2222, DX); d_ld(0, 16'h20B, DX); d_ld(0, 16'h208, DX);   // ligne présente : mot écrit mis à jour, voisin intact
            d_st(1, 16'h210, 16'h3333, DX); d_ld(0, 16'h210, DX);                         // même adresse réelle par l'autre fenêtre
            d_ld(0, 16'h210, DX); d_st(0, 16'h210, 16'h4444, DX); d_ld(1, 16'h210, DX);   // ligne présente par la fenêtre 0, écriture par 0, lecture par 1
            d_ld(1, 16'h218, DX); d_st(0, 16'h219, 16'h5555, DX); d_ld(1, 16'h219, DX);   // ligne présente par la fenêtre 1, écriture par la 0
            d_swsw(0, 16'h220, 16'h6666, 0, 16'h220, 16'h7777); d_ld(1, 16'h220, DX);     // deux SW de suite à la même adresse : la 2e reste
            d_swsw(0, 16'h228, 16'h8888, 1, 16'h22F, 16'h9999); d_ld(0, 16'h228, DX); d_ld(0, 16'h22F, DX);
            // 8 SW de suite vers 8 mots d'une ligne, puis relecture
            em_li(3'd1, 16'hA1A1); em_li(3'd3, 16'hB2B2); em_li(3'd7, 16'hC3C3); em_li(3'd2, 16'hA000 + 16'h240);
            for (k = 0; k < 8; k = k + 1) sw((k % 3 == 0) ? 3'd1 : (k % 3 == 1) ? 3'd3 : 3'd7, 3'd2, k);
            for (k = 0; k < 8; k = k + 1) wrm(7, 16'h240 + k, (k % 3 == 0) ? 16'hA1A1 : (k % 3 == 1) ? 16'hB2B2 : 16'hC3C3);
            for (k = 0; k < 8; k = k + 1) d_ld(0, 16'h240 + k, DX);
            // lecture absente tout de suite après un SW (une écriture attend la SDRAM)
            d_swlw(0, 16'h300, 16'hD4D4, 0, 16'h400);                                     // lignes différentes
            d_ld(0, 16'h300, DX);
            d_swlw(0, 16'h500, 16'hE5E5, 0, 16'h503);                                     // même ligne, autre mot (absente)
            d_swlw(1, 16'h600, 16'hF6F6, 0, 16'h600);                                     // même mot par l'autre fenêtre
            d_swlw(0, 16'h700, 16'h1717, 1, 16'h1700);                                    // ligne qui se dispute l'index (0x700 et 0x1700 : écart 0x1000 = 4 x 1 024)
            em(16'h9000);
        end
    endtask
    // ---- 13 : banques ----
    task build_dbank;
        begin
            dc_start(7, 9);
            dset(0, 7);
            d_ld_m(0, 16'h40, 1);                                                          // 1 : absente (banque 7)
            d_ld_m(0, 16'h40, 3);                                                          // 3 : trouvée
            dset(0, 9); d_ld_m(0, 16'h40, 5);                                              // 5 : autre banque, même décalage : même ligne du cache, autre étiquette
            dset(0, 7); d_ld_m(0, 16'h40, 7);                                              // 7 : la banque 7 est revenue : absente (évincée)
            dset(0, 13); d_ld_m(0, 16'h80, 9);                                             // 9 : autre ligne
            dset(0, 7); d_ld_m(0, 16'h40, 11);                                             // 11 : trouvée, BANK0 a changé et est revenue : rien n'est vidé
            // écriture dans la banque 9 par la fenêtre 1 pendant que la banque 7 (même ligne, autre étiquette) est présente dans la fenêtre 0
            d_st(1, 16'h40, 16'hBEEF, 0);
            d_ld(0, 16'h40, 0); d_ld(1, 16'h40, 0);
            d_ld(0, 16'h48, 0); d_ld(1, 16'h48, 0);                                       // deux banques, même décalage : deux données
            em(16'h9000);
        end
    endtask
    // ---- 14 : écriture dans du code, puis exécution ----
    task build_dcode;
        begin
            dc_start(7, 7);
            img_begin(16'hC000); nops(11); addi(3'd1, 3'd0, 6'd1); nops(9); ret_; img_end;
            for (ii = 0; ii < 22; ii = ii + 1) wrm(7, ii, mem[16'hC000 + ii]);              // le chargeur a écrit ces 22 mots dans la banque 7
            call_win(16'hC000); sw(3'd1, 3'd6, rk); want(rk, 16'd1, 16'hFFFF); rk = rk + 1;
            d_ld(1, 16'h00B, 0);                                                           // le mot lu comme donnée est l'instruction
            d_st(1, 16'h00B, e_i(4'h1, 3'd1, 3'd0, 6'd7), 0);
            call_win(16'hC000); sw(3'd1, 3'd6, rk); want(rk, 16'd7, 16'hFFFF); rk = rk + 1;
            d_ld(1, 16'h00B, 0);
            d_st(0, 16'h00B, e_i(4'h1, 3'd1, 3'd0, 6'd9), 0);                             // par la fenêtre 0
            call_win(16'hC000); sw(3'd1, 3'd6, rk); want(rk, 16'd9, 16'hFFFF); rk = rk + 1;
            d_ld(1, 16'h00B, 0);
            d_st(1, 16'h00B, e_i(4'h1, 3'd1, 3'd0, 6'd5), DX);                            // (SWX si DX)
            call_win(16'hC000); sw(3'd1, 3'd6, rk); want(rk, 16'd5, 16'hFFFF); rk = rk + 1;
            d_ld(0, 16'h00B, DX);
            d_st(1, 16'h00C, 16'h0000, 0);                                                 // autre mot de la même ligne
            call_win(16'hC000); sw(3'd1, 3'd6, rk); want(rk, 16'd5, 16'hFFFF); rk = rk + 1;
            d_ld(1, 16'h015, 0);                                                           // le RET, lu comme donnée après l'exécution
            em(16'h9000);
        end
    endtask
    // ---- 15 à 17 : lectures et écritures au hasard dans les deux fenêtres, banques 3 à 6, 6 lignes qui se disputent le cache ----
    integer xr2n = 0;
    reg [15:0] xr2 [0:2047];
    integer hots [0:5];
    task dp_ld; input integer win; input integer off; input integer x;
        begin
            if (x) begin em_li(3'd2, wbase(win)); em_li(3'd3, off); lwx(3'd1, 3'd2, 3'd3); end
            else begin em_li(3'd2, wbase(win) + off); lw(3'd1, 3'd2, 6'd0); end
            sw(3'd1, 3'd5, 6'd0); addi(3'd5, 3'd5, 6'd1);
            xr2[xr2n] = rdm(bkof(win), off); xr2n = xr2n + 1;
        end
    endtask
    task build_dalea;
        integer n, r, win, off, k, b, x, hb;
        reg [15:0] v;
        begin
            hots[0] = 16'h000; hots[1] = 16'h400; hots[2] = 16'h048; hots[3] = 16'h448; hots[4] = 16'h808; hots[5] = 16'h1FF8;
            pp = 0; em_li(3'd6, DB); em_li(3'd5, 16'h3000);
            wait_sdram; dset(0, 3); dset(1, 4);
            for (n = 0; n < NOPS; n = n + 1) begin
                r = rn(100); win = rn(2); off = hots[rn(6)] + rn(8); x = (DX != 0) && (rn(4) == 0);
                v = rn(65536);
                if (r < 8) begin b = 3 + rn(4); if (b != bkof(win)) dset(win, b); end
                else if (r < 45) dp_ld(win, off, x);
                else if (r < 80) d_st(win, off, v, x);
                else if (r < 90) begin
                    // deux SW de suite (même ligne ou non), fenêtres au hasard
                    k = hots[rn(6)] + rn(8);
                    d_swsw(win, off, v, rn(2), k, rn(65536));
                end else begin
                    // SW puis LW absent
                    k = hots[rn(6)] + rn(8); hb = rn(2);
                    em_li(3'd1, v); em_li(3'd2, wbase(win) + off); em_li(3'd3, wbase(hb) + k);
                    sw(3'd1, 3'd2, 6'd0); lw(3'd7, 3'd3, 6'd0);
                    wrm(bkof(win), off, v);
                    sw(3'd7, 3'd5, 6'd0); addi(3'd5, 3'd5, 6'd1); xr2[xr2n] = rdm(bkof(hb), k); xr2n = xr2n + 1;
                end
            end
            // relecture de tout : 4 banques x 6 lignes x 8 mots, par la fenêtre 0
            for (b = 3; b < 7; b = b + 1) begin
                dset(0, b);
                for (k = 0; k < 6; k = k + 1) for (n = 0; n < 8; n = n + 1) dp_ld(0, hots[k] + n, 0);
            end
            em(16'h9000);
        end
    endtask

    // ---- exécution et contrôles communs ----
    task load_and_run;
        integer j;
        begin
            #10;
            for (j = 0; j < 16'h6000; j = j + 1) dut.u_ram.mem[j] = mem[j];
            #500 rst_n = 1;
            while (!halted && ($time < TLIM_US * 1000.0)) #1000;
            if (!halted) begin err = err + 1; $display("  ERREUR : pas de HALT au bout de %0d us", TLIM_US); end
            #(BIT);
        end
    endtask
    task read_results;
        integer j; reg [15:0] g;
        begin
            for (j = 0; j < nres; j = j + 1) begin
                g = dut.u_ram.mem[(j < 32) ? DB + j : DB + j - 64];
                if (mres[j] !== 16'h0000 && ((g ^ xres[j]) & mres[j]) !== 16'h0000) begin
                    err = err + 1; $display("  ERREUR resultat %0d : %h, attendu %h (masque %h)", j, g, xres[j], mres[j]);
                end
            end
        end
    endtask
    task check_counts;
        integer a, bad;
        begin
            bad = 0;
            for (a = 0; a < 65536; a = a + 1) if (watch[a]) begin
                if (nw_seen[a] != xw[a]) begin bad = bad + 1; err = err + 1; $display("  ERREUR ecritures vues en %h : %0d, attendu %0d", a, nw_seen[a], xw[a]); end
                if (nr_seen[a] != xr[a]) begin bad = bad + 1; err = err + 1; $display("  ERREUR lectures vues en %h : %0d, attendu %0d", a, nr_seen[a], xr[a]); end
            end
            if (bad == 0) $display("  ok : nombre d'ecritures et de lectures de chaque adresse surveillee = celui du programme");
            if (ev_dbl != 0) begin err = err + 1; $display("  ERREUR d_we et d_re a 1 ensemble (%0d cycles)", ev_dbl); end
        end
    endtask
    task fin;
        begin
            if (chip.errors != 0) begin err = err + 1; $display("  ERREUR le modele de la puce signale %0d violation(s)", chip.errors); end
            $display("  duree : %0d cycles jusqu'au HALT, %0d marqueurs, puce : %0d ACTIVE %0d READ %0d WRITE %0d REFRESH", halt_cyc, ln, chip.n_act, chip.n_read, chip.n_write, chip.n_ref);
            if (err == 0) $display("OK %0s", NAME); else $display("ECHEC %0s : %0d erreur(s)", NAME, err);
            $finish;
        end
    endtask

    // ---- les scénarios ----
    initial begin
        for (ii = 0; ii < 65536; ii = ii + 1) begin mem[ii] = 16'h0000; sm[ii] = 16'h0000; watch[ii] = 1'b0; xw[ii] = 0; xr[ii] = 0; nw_seen[ii] = 0; nr_seen[ii] = 0; end
        rs = SEED; ws = SEED ^ 32'hDEADBEEF;
        for (ii = 0; ii < 64; ii = ii + 1) begin xres[ii] = 16'h0000; mres[ii] = 16'h0000; end
        for (ii = 0; ii < 131072; ii = ii + 1) ovv[ii] = 1'b0;
        case (SCEN)
        0: begin
            build_sw2;
            load_and_run;
            read_results; check_counts;
            // LEDS : 0x15 puis 0x2A, de suite
            q1 = -1; for (ii = 0; ii < ln; ii = ii + 1) if (lv[ii] === 6'h15 && ii + 1 < ln && lv[ii+1] === 6'h2A) q1 = ii;
            chk(q1 >= 0, "LEDS : 0x15 puis 0x2A vus l'un apres l'autre (les deux ecritures de suite sont arrivees)");
            if (q1 >= 0) chk(lt[q1+1] - lt[q1] <= (OLD ? 3 : 2), "LEDS : 0x15 n'a dure que 1 a 2 cycles (les deux SW sont consecutifs)");
            chk(ntx == 2 && txlog[0] === 8'h41 && txlog[1] === 8'h42, "UART : 'A' puis 'B' sortis");
            fin;
        end
        1: begin
            build_es;
            load_and_run;
            dcnt(2, 3, 2, "pont E/S : deux SW de suite vers LINK_TEST = 2 transactions");
            chk(dut.u_ram.mem[DB + 4] === 16'h5A5A, "pont E/S : LINK_TEST relu = la 2e valeur");
            dcnt(5, 6, 2, "pont E/S : SW LINK_TEST puis SW AUD_DATA (autre registre distant) = 2 transactions");
            dcnt(7, 8, 3, "pont E/S : trois SW de suite = 3 transactions");
            chk(dut.u_ram.mem[DB + 9] === 16'hA5A5, "pont E/S : LINK_TEST relu apres trois SW = la 3e valeur");
            dcnt(10, 11, 2, "pont E/S : deux SW de suite vers les LEDS distantes = 2 transactions");
            fin;
        end
        2: begin
            build_hit;
            load_and_run;
            read_results;
            lcur = 0; for (ii = 12; ii >= 1; ii = ii - 1) begin nextled(ii); tt[12 - ii] = t_; end
            for (ii = 0; ii < 11; ii = ii + 1) tt[20 + ii] = tt[ii + 1] - tt[ii];            // tt[20] = 1er tour (lignes lues), tt[21..30] = tours suivants
            $display("  tour 1 (lecture de 3 lignes) : %0d cycles ; tours suivants : %0d %0d %0d ... %0d", tt[20], tt[21], tt[22], tt[23], tt[30]);
            q1 = 1; for (ii = 21; ii < 31; ii = ii + 1) if (tt[ii] != tt[21]) q1 = 0;
            chk(q1, "code SDRAM trouve dans le cache : tous les tours suivants durent exactement autant");
            chk(tt[21] >= 23 && tt[21] <= 24, "tour trouve = 23 instructions (+ 1 cycle au plus pour le saut pris) : aucun cycle de plus");
            chk(tt[20] > tt[21], "le 1er tour (lignes absentes) est plus long");
            chk(tt[20] - tt[21] <= 2 * 40, "lecture d'une ligne : au plus 40 cycles (visee : 12)");
            $display("  coût mesuré d'une ligne absente : %0d cycles (2 lignes dans le 1er tour)", (tt[20] - tt[21]) / 2);
            fin;
        end
        9: begin
            build_dhit;
            load_and_run;
            read_results;
            lcur = 0; for (ii = 1; ii <= 10; ii = ii + 1) begin nextled(ii); tt[ii] = t_; end
            for (ii = 0; ii < 6; ii = ii + 1) tt[20 + ii] = tt[2 * ii + 2] - tt[2 * ii + 1];
            $display("  8 lectures : ligne absente %0d cycles, trouvee %0d, RAM %0d, trouvee par l'autre fenetre %0d ; 8 ecritures dans la ligne : %0d", tt[20], tt[21], tt[22], tt[23], tt[24]);
            chk(tt[21] == tt[22], "lecture trouvee dans le cache de donnees = meme duree qu'en RAM (3 cycles par LW)");
            chk(tt[23] == tt[22], "meme adresse reelle vue par l'autre fenetre : trouvee aussi");
            chk(tt[20] > tt[21], "ligne absente : plus long que trouvee");
            chk(tt[20] - tt[21] <= 60, "lecture d'une ligne absente : au plus 60 cycles (viser 12 + attente d'une ecriture)");
            $display("  cout mesure d'une ligne de donnees absente : %0d cycles", tt[20] - tt[21]);
            fin;
        end
        10: begin
            build_dcoh;
            load_and_run;
            read_results;
            $display("  %0d lectures verifiees contre le modele de la SDRAM", nres);
            fin;
        end
        11: begin
            build_dbank;
            load_and_run;
            read_results;
            lcur = 0; for (ii = 1; ii <= 12; ii = ii + 1) begin nextled(ii); tt[ii] = t_; end
            for (ii = 0; ii < 6; ii = ii + 1) tt[20 + ii] = tt[2 * ii + 2] - tt[2 * ii + 1];
            $display("  1 LW : absente %0d, trouvee %0d, autre banque meme index %0d, retour %0d, autre ligne %0d, retour banque 7 apres BANK0 change %0d", tt[20], tt[21], tt[22], tt[23], tt[24], tt[25]);
            chk(tt[21] < tt[20], "LW trouvee plus courte que la LW absente");
            chk(tt[22] > tt[21], "autre banque au meme decalage : etiquette differente, ligne relue");
            chk(tt[23] > tt[21], "retour a la banque 7 : la ligne avait ete evincee");
            chk(tt[25] == tt[21], "BANK0 change puis revient : la ligne est toujours la (rien n'est vide)");
            fin;
        end
        12: begin
            build_dcode;
            load_and_run;
            read_results;
            fin;
        end
        13: begin
            build_dalea;
            $display("  %0d operations aleatoires, %0d lectures a verifier", NOPS, xr2n);
            load_and_run;
            q1 = 0;
            for (ii = 0; ii < xr2n; ii = ii + 1) if (dut.u_ram.mem[16'h3000 + ii] !== xr2[ii]) begin
                q1 = q1 + 1; if (q1 <= 8) $display("  ERREUR lecture %0d : %h, attendu %h", ii, dut.u_ram.mem[16'h3000 + ii], xr2[ii]);
            end
            chk(q1 == 0, "toutes les lectures = celles du modele de la SDRAM");
            $display("  puce : %0d lectures de ligne, %0d ecritures, %0d rafraichissements", chip.n_read, chip.n_write, chip.n_ref);
            chk(chip.n_ref >= 10, "des rafraichissements ont eu lieu pendant la course");
            fin;
        end
        8: begin
            nit = NIT; build_conf(1);
            load_and_run;
            read_results;
            $display("  %0d tours de deux blocs en conflit : %0d lectures de ligne de la puce, %0d rafraichissements pendant la course", NIT, chip.n_read, chip.n_ref);
            chk(chip.n_ref >= 20, "au moins 20 rafraichissements ont eu lieu pendant que le cache relisait des lignes");
            fin;
        end
        3, 4: begin
            if (SCEN == 3) build_conf(1); else build_conf(0);
            load_and_run;
            read_results;
            lcur = 0; for (ii = 12; ii >= 1; ii = ii - 1) begin nextled(ii); tt[12 - ii] = t_; end
            for (ii = 0; ii < 11; ii = ii + 1) tt[20 + ii] = tt[ii + 1] - tt[ii];
            $display("  tours : %0d %0d %0d %0d %0d ... %0d cycles", tt[20], tt[21], tt[22], tt[23], tt[24], tt[30]);
            q1 = 1; for (ii = 22; ii < 31; ii = ii + 1) if (tt[ii] != tt[22]) q1 = 0;
            chk(q1, "tours reguliers a partir du 3e");
            if (SCEN == 3) chk(tt[22] > 13, "deux blocs sur la meme ligne : chaque tour relit des lignes (plus lent que 11 a 13 cycles)");
            else begin chk(tt[22] >= 11 && tt[22] <= 13, "deux blocs sur deux lignes voisines : un tour = 11 instructions (+ 2 sauts pris au plus), sans relecture"); end
            fin;
        end
        5: begin
            build_bank;
            load_and_run;
            read_results;
            lcur = 0; for (ii = 1; ii <= 12; ii = ii + 1) begin nextled(ii); tt[ii] = t_; end
            for (ii = 0; ii < 6; ii = ii + 1) tt[20 + ii] = tt[2 * ii + 2] - tt[2 * ii + 1];
            $display("  durees des 6 appels : froid %0d, chaud %0d, autre ligne %0d, retour banque 7 %0d, autre banque meme adresse %0d, retour banque 7 apres evincement %0d", tt[20], tt[21], tt[22], tt[23], tt[24], tt[25]);
            chk(tt[21] < tt[20], "2e appel (code trouve) plus court que le 1er");
            chk(tt[23] == tt[21], "BANK1 change puis revient : le code est toujours dans le cache (BANK1 ne vide rien)");
            chk(tt[24] > tt[21], "autre banque, meme adresse de fenetre : lignes relues (l'etiquette contient la banque)");
            chk(tt[25] > tt[21], "retour a la banque 7 apres une autre banque sur les memes lignes : lignes relues");
            fin;
        end
        6: begin
            build_ecr;
            load_and_run;
            read_results;
            lcur = 0; for (ii = 1; ii <= 12; ii = ii + 1) begin nextled(ii); tt[ii] = t_; end
            $display("  durees des appels : %0d %0d %0d %0d %0d %0d cycles", tt[2]-tt[1], tt[4]-tt[3], tt[6]-tt[5], tt[8]-tt[7], tt[10]-tt[9], tt[12]-tt[11]);
            fin;
        end
        7: begin
            build_alea;
            iss_pc0 = 0; iss_keep = 0; iss_run;
            $display("  programme aleatoire en SDRAM : %0d instructions generees, %0d mots, %0d passages, %0d instructions executees (loader compris)", NINST, pend - gbase, NLOOP, xn_ins);
            load_and_run;
            q1 = 0;
            for (ii = -48; ii < 48; ii = ii + 1) if (dut.u_ram.mem[DB + ii] !== sm[DB + ii]) begin
                q1 = q1 + 1; if (q1 <= 8) $display("  ERREUR RAM %h : %h, attendu %h", DB + ii, dut.u_ram.mem[DB + ii], sm[DB + ii]);
            end
            chk(q1 == 0, "fenetre de donnees, registres et drapeaux finaux (ranges par l'epilogue) = ceux du modele");
            fin;
        end
        default: begin $display("ECHEC %0s : scenario %0d inconnu", NAME, SCEN); $finish; end
        endcase
    end
    initial begin #(TLIM_US * 1000.0 * 2); $display("ECHEC %0s : delai depasse", NAME); $finish; end
endmodule

module tb_cpu_rapide_dir;     cpu_env #(.NAME("tb_cpu_rapide_dir"), .DIRECT(1)) e (); endmodule
module tb_cpu_rapide_alea;    cpu_env #(.NAME("tb_cpu_rapide_alea"), .NPROG(1500), .SEED(32'h2468ACE1)) e (); endmodule
module tb_cpu_rapide_attente; cpu_env #(.NAME("tb_cpu_rapide_attente"), .NPROG(1000), .DWAIT(96), .DMAX(12), .SEED(32'h13579BDF)) e (); endmodule
module tb_cpu_rapide_iready;  cpu_env #(.NAME("tb_cpu_rapide_iready"), .NPROG(1000), .IWAIT(96), .SEED(32'h0BADF00D)) e (); endmodule
module tb_cpu_rapide_mixte;   cpu_env #(.NAME("tb_cpu_rapide_mixte"), .NPROG(1000), .DWAIT(128), .DMAX(9), .IWAIT(80), .SEED(32'h5EED1234)) e (); endmodule

module tb_cpu_rapide_sw2; cpu_sys #(.NAME("tb_cpu_rapide_sw2"), .SCEN(0)) s (); endmodule
module tb_cpu_rapide_sw2_es; cpu_sys #(.NAME("tb_cpu_rapide_sw2_es"), .SCEN(1)) s (); endmodule
module tb_cpu_rapide_sdram_hit;     cpu_sys #(.NAME("tb_cpu_rapide_sdram_hit"), .SCEN(2)) s (); endmodule
module tb_cpu_rapide_sdram_conf;    cpu_sys #(.NAME("tb_cpu_rapide_sdram_conf"), .SCEN(3)) s (); endmodule
module tb_cpu_rapide_sdram_noconf;  cpu_sys #(.NAME("tb_cpu_rapide_sdram_noconf"), .SCEN(4)) s (); endmodule
module tb_cpu_rapide_sdram_bank;    cpu_sys #(.NAME("tb_cpu_rapide_sdram_bank"), .SCEN(5)) s (); endmodule
module tb_cpu_rapide_sdram_ecr;     cpu_sys #(.NAME("tb_cpu_rapide_sdram_ecr"), .SCEN(6)) s (); endmodule
module tb_cpu_rapide_sdram_alea1;   cpu_sys #(.NAME("tb_cpu_rapide_sdram_alea1"), .SCEN(7), .SEED(32'h1357ACE1), .NINST(160), .NLOOP(3), .OFFS(16'h0000)) s (); endmodule
module tb_cpu_rapide_sdram_alea2;   cpu_sys #(.NAME("tb_cpu_rapide_sdram_alea2"), .SCEN(7), .SEED(32'h2468BDF1), .NINST(260), .NLOOP(4), .OFFS(16'h0003)) s (); endmodule
module tb_cpu_rapide_sdram_alea3;   cpu_sys #(.NAME("tb_cpu_rapide_sdram_alea3"), .SCEN(7), .SEED(32'h0F1E2D3C), .NINST(90),  .NLOOP(6), .OFFS(16'h07FD)) s (); endmodule
module tb_cpu_rapide_sdram_refresh; cpu_sys #(.NAME("tb_cpu_rapide_sdram_refresh"), .SCEN(8), .NIT(250), .TLIM_US(9000)) s (); endmodule
module tb_cpu_rapide_isa12;     cpu_env #(.NAME("tb_cpu_rapide_isa12"), .DIRECT(2)) e (); endmodule
module tb_cpu_rapide_alea12;    cpu_env #(.NAME("tb_cpu_rapide_alea12"), .NPROG(1500), .GV12(1), .SEED(32'h7A5C3E91)) e (); endmodule
module tb_cpu_rapide_attente12; cpu_env #(.NAME("tb_cpu_rapide_attente12"), .NPROG(1000), .GV12(1), .DWAIT(96), .DMAX(12), .SEED(32'h3C6E9A15)) e (); endmodule
module tb_cpu_rapide_mixte12;   cpu_env #(.NAME("tb_cpu_rapide_mixte12"), .NPROG(1000), .GV12(1), .DWAIT(128), .DMAX(9), .IWAIT(80), .SEED(32'h51D2B7F3)) e (); endmodule
module tb_cpu_rapide_dcache_hit;    cpu_sys #(.NAME("tb_cpu_rapide_dcache_hit"), .SCEN(9)) s (); endmodule
module tb_cpu_rapide_dcache_hit_x;  cpu_sys #(.NAME("tb_cpu_rapide_dcache_hit_x"), .SCEN(9), .DX(1)) s (); endmodule
module tb_cpu_rapide_dcache_coh;    cpu_sys #(.NAME("tb_cpu_rapide_dcache_coh"), .SCEN(10)) s (); endmodule
module tb_cpu_rapide_dcache_coh_x;  cpu_sys #(.NAME("tb_cpu_rapide_dcache_coh_x"), .SCEN(10), .DX(1)) s (); endmodule
module tb_cpu_rapide_dcache_bank;   cpu_sys #(.NAME("tb_cpu_rapide_dcache_bank"), .SCEN(11)) s (); endmodule
module tb_cpu_rapide_dcache_code;   cpu_sys #(.NAME("tb_cpu_rapide_dcache_code"), .SCEN(12)) s (); endmodule
module tb_cpu_rapide_dcache_code_x; cpu_sys #(.NAME("tb_cpu_rapide_dcache_code_x"), .SCEN(12), .DX(1)) s (); endmodule
module tb_cpu_rapide_dcache_alea1;  cpu_sys #(.NAME("tb_cpu_rapide_dcache_alea1"), .SCEN(13), .SEED(32'h2B4D6F81), .NOPS(250), .TLIM_US(9000)) s (); endmodule
module tb_cpu_rapide_dcache_alea2;  cpu_sys #(.NAME("tb_cpu_rapide_dcache_alea2"), .SCEN(13), .SEED(32'h4C8E1A37), .NOPS(300), .TLIM_US(9000)) s (); endmodule
module tb_cpu_rapide_dcache_alea_x; cpu_sys #(.NAME("tb_cpu_rapide_dcache_alea_x"), .SCEN(13), .DX(1), .SEED(32'h6D1F3B59), .NOPS(300), .TLIM_US(9000)) s (); endmodule
