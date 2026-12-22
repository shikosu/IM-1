// =============================================================================
//  IM-1 — bancs de la commande LINE_V (0x1F) de la carte graphique (H3, rapport 04 §2 et §4 point 2)
// =============================================================================
//  Écrits d'après le CONTRAT SEUL (rapports/04_lignes_3d.md v1.1 §2 : code 0x1F, 0x17 etant reserve a CALL), par quelqu'un qui n'a pas lu le Verilog de la carte (gfx/*.v) :
//  seuls ont servi le branchement des bancs de la carte (tb_ggeo.v : pont + cœur + modèle de puce, flux de commandes contrôlé par
//  GFX_FREE), gfx/verif/gen_geo.py (formats de commandes, MiniGeo = géométrie exacte) et le modèle outils/gfx_model.py.
//
//    LINE_V (0x1F, 2 mots {0x1F, i0} {i1, i2}) : ligne du sommet i0 au sommet i1 de la couleur de i0 ; si i2 != i1, aussi i1 -> i2 de la
//    couleur de i1. Pixel du sommet = xs >> 4, ys >> 4 ; ensuite exactement LINE (même Bresenham, même découpage à la cible). Une ligne
//    dont un sommet est invalide / derrière / hors format n'est pas tracée et GFX_REJ + 1 ; l'autre ligne n'est pas touchée. Ni Z, ni
//    transparence, ni tramage ; SET_STATE ignoré. GFX_PIX compte les pixels écrits. GFX_STAT[12] = 1 (le bit 11 reste late_flag).
//
//  Les listes de commandes, la mémoire initiale et la mémoire attendue viennent de gfx/verif/gen_glignev.py (fichiers
//  build/verif/glv_*.hex) qui compare DEUX calculs indépendants (gfx_model.py ligne_v=True ; MiniLV = LINE_V traduit en LINE avec la
//  géométrie exacte de MiniGeo) et tient des assertions écrites à la main (pixels exacts, couleurs, GFX_REJ ligne par ligne).
//
//    tb_glignev       22 cas écrits à la main : carré, i2 = i1, i0 = i1, i0 = i2, découpage par les 4 bords, bornes du format, pixel = xs >> 4,
//                     cibles de 1 x 1 et 3 x 2, rejets ligne par ligne (jamais écrit, derrière, hors format) avec GFX_REJ, sommet réécrit,
//                     entrées du cache indépendantes de SET_VIEW / SET_MATRIX, indices 0 et 255, 2e mot qui ressemble à une commande
//                     (GFX_CERR ne bouge pas), GFX_PIX exact, SET_STATE ignoré, mélange avec FILL / LINE / TRI_2D / TRI / BLIT / SWAP /
//                     WAIT_VBL / inconnus, par-dessus un triangle avec Z, cache invalide après un reset du bus.
//    tb_glignev_ale   12 listes aléatoires (LINE_V + sommets + 2D + géométrie + BLIT + SWAP + inconnus) et 4 listes de
//                     gfx_model.liste_aleatoire(ligne_v=True).
//    tb_glignev_rst   reset du bus pendant / juste après un LINE_V (1er mot seul, mot complet, mots poussés pendant le balayage du cache),
//                     FIFO pleine de LINE_V, GFX_STAT juste après chaque LINE_V.
//    tb_glignev54     un choix des cas précédents avec clk_core = 54 MHz.
//    tb_glignev_stat  GFX_STAT : bit 12 = 1 pendant l'auto-test, au repos, pendant les LINE_V, dans le blanking et hors blanking, après des resets ;
//                     bit 11 = 0 ; bits 15-13 = 0 ; les autres bits au repos comme avant ; GFX_ID = 0x6F01.
//  TOUS les bancs lisent GFX_STAT : chaque lecture est contrôlée (bit 12 = 1, bit 11 = 0, bits 15-13 = 0).
//
//  Mode CONTRÔLE (le banc lui-même, sur une carte SANS LINE_V) : python3 gfx/verif/gen_glignev.py --controle  puis  iverilog … -DGLV_SANS_LV12 :
//  chaque LINE_V est remplacé par les LINE équivalents ; le banc doit passer, ce qui prouve que le branchement, les zones et l'image attendue
//  sont justes et qu'un échec avec LINE_V vient de LINE_V.
//
//  Lancement (depuis la racine du dépôt) :
//    python3 gfx/verif/gen_glignev.py
//    GFX="gfx/gfx_ref.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v gfx/moteur_gfx.v gfx/tri_gfx.v gfx/geo_gfx.v"
//    iverilog -g2005 -DIM1_SIM -s tb_glignev -o build/tb_glignev tb_glignev.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX && vvp -n build/tb_glignev
// =============================================================================
`timescale 1ns/1ps

`ifndef GLV_NPOLL
`define GLV_NPOLL 60000
`endif
`ifndef GLV_DIR
`define GLV_DIR "build/verif"          // dossier des fichiers de gen_glignev.py (-o)
`endif
`ifndef GLV_STUCK
`define GLV_STUCK 30000
`endif
`ifndef GLV_CONT
`define GLV_CONT 0
`endif
// GFX_STAT au repos (apres l'auto-test, 720p, moteur libre, FIFO vide, aucun SWAP en attente) : [0] [2] [4] [5] [8] = 1 et [12] = 1 (LINE_V) ;
// [1] [3] [9] [10] [11] [15:13] = 0 ; [6] (blanking) et [7] (image 4 bits) ne sont pas controles
`ifdef GLV_SANS_LV12
`define GLV_IDLE 16'h0135
`define GLV_IDLE_MASK 16'hEF3F
`else
`define GLV_IDLE 16'h1135
`define GLV_IDLE_MASK 16'hFF3F
`endif

module glv_card #(
    parameter SEQ        = 0,             // 0 : cas ; 1 : ale ; 2 : rst ; 3 : mix ; 4 : sta
    parameter real TCORE = 13.4680135,    // période de clk_core : 74,25 MHz ; 18,5185 = 54 MHz
    parameter real TPIX  = 13.4761,       // période de clk_pix de la carte graphique (0,06 % plus lente que clk_core à 74,25 MHz)
    parameter integer CORE_HZ = 74_250_000,
    parameter NOM        = "lv"
) (
    output reg        done,
    output reg [31:0] errs
);
    localparam [8*3-1:0] SETN = (SEQ == 0) ? "cas" : (SEQ == 1) ? "ale" : (SEQ == 2) ? "rst" : (SEQ == 3) ? "mix" : "sta";
    localparam META = 16;

    // ---------------- horloges ----------------
    reg run = 1;
    reg clk = 0, clk_core = 0, clk_pg = 0;
    always #(39.6825397 / 2.0) if (run) clk = ~clk;                 // clk_pix de la carte CPU (25,2 MHz) : le pont
    initial begin #0.37; forever #(TCORE / 2.0) if (run) clk_core = ~clk_core; end
    initial begin #1.11; forever #(TPIX / 2.0) if (run) clk_pg = ~clk_pg; end

    // ---------------- carte CPU : le pont ----------------
    reg         rst_n = 0, rst_loc_n = 0, bclk_en = 0;
    reg         start_rd = 0, start_wr = 0;
    reg  [15:0] addr = 0, wdata = 0;
    wire        stall, rfail, on_bus;
    wire [15:0] rdata;
    wire [1:0]  stat;
    wire        req_o, we_o, ad_oe;
    wire [7:0]  ad_o;
    wire        ack_cpu, rdy_n_cpu;
    tri1 [7:0]  bus_cpu;
    im1r_gbridge #(.RX_NEG(1), .GTIMEOUT(1023), .FIFO_D(8)) br (
        .clk(clk), .rst_n(rst_n),
        .start_rd(start_rd), .start_wr(start_wr), .addr(addr), .wdata(wdata),
        .stall(stall), .rdata(rdata), .rfail(rfail), .stat(stat), .stat_clr(1'b0),
        .bus_free(1'b1), .on_bus(on_bus),
        .req_o(req_o), .we_o(we_o), .ad_o(ad_o), .ad_oe(ad_oe),
        .ad_i(bus_cpu), .ack_i(ack_cpu), .rdy_n_i(rdy_n_cpu)
    );
    wire [7:0] cpu_drv = ad_oe ? ad_o : 8'hzz;
    assign bus_cpu = cpu_drv;

    // ---------------- les fils du bus (retards fixes) ----------------
    wire bclk_src = bclk_en & ~clk;
    wire g_clk, g_rst_n, g_req, g_we;
    assign #(3.0) g_clk   = bclk_src;
    assign #(4.0) g_rst_n = rst_n;
    assign #(4.0) g_req   = req_o;
    assign #(4.0) g_we    = we_o;
    wire [7:0] cpu_drv_at_g;
    assign #(4.0) cpu_drv_at_g = cpu_drv;
    tri1 [7:0] bus_g;
    assign bus_g = cpu_drv_at_g;

    // ---------------- carte graphique ----------------
    wire [7:0]  g_ad_o;
    wire        g_ad_oe, g_ack, g_rdy_n;
    wire [9:0]  tmds_r, tmds_g, tmds_b;
    wire [23:0] dbg_rgb;
    wire        dbg_de, dbg_hs, dbg_vs;
    wire [7:0]  g_drv = g_ad_oe ? g_ad_o : 8'hzz;
    assign bus_g = g_drv;
    wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n, sd_dq_oe;
    wire [10:0] sd_addr;
    wire [1:0]  sd_ba;
    wire [3:0]  sd_dqm;
    wire [31:0] sd_dq_o;
    reg  [31:0] sd_dq_i = 32'hz;
    im1gfx_core #(.VIDEO_720P(1), .SIM_PETIT(1), .CORE_HZ(CORE_HZ), .FONT_HEX("font_ref.hex"),
                  .SDCAL_INIT(3'b100), .SELFTEST_WORDS(64)) g (
        .bus_clk(g_clk), .bus_rst_n(g_rst_n), .bus_req(g_req), .bus_we(g_we),
        .bus_ad_i(bus_g), .bus_ad_o(g_ad_o), .bus_ad_oe(g_ad_oe), .bus_ack(g_ack), .bus_rdy_n(g_rdy_n),
        .clk_core(clk_core), .clk_pix(clk_pg), .rst_loc_n(rst_loc_n),
        .pll_vid_lock(1'b1), .pll_core_lock(1'b1),
        .tmds_r(tmds_r), .tmds_g(tmds_g), .tmds_b(tmds_b),
        .dbg_rgb(dbg_rgb), .dbg_de(dbg_de), .dbg_hs(dbg_hs), .dbg_vs(dbg_vs),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n),
        .sd_addr(sd_addr), .sd_ba(sd_ba), .sd_dqm(sd_dqm),
        .sd_dq_i(sd_dq_i), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe),
        .leds()
    );
    wire [7:0] g_drv_at_cpu;
    assign #(4.0) g_drv_at_cpu = g_drv;
    assign bus_cpu = g_drv_at_cpu;
    assign #(4.0) ack_cpu   = g_ack;
    assign #(4.0) rdy_n_cpu = g_rdy_n;

    // ---------------- la puce SDRAM (fils « de carte » : 1 / 1 / 1 ns) ----------------
    localparam real SDC = 1.0, SDF = 1.0, SDB = 1.0;
    wire chip_clk;
    assign #(SDC) chip_clk = ~clk_core;
    reg        c_cke = 1, c_cs_n = 1, c_ras_n = 1, c_cas_n = 1, c_we_n = 1;
    reg [10:0] c_addr = 0; reg [1:0] c_ba = 0; reg [3:0] c_dqm = 4'hF; reg [31:0] c_dq_t = 32'hz;
    always @(sd_cke)   c_cke   <= #(SDF) sd_cke;
    always @(sd_cs_n)  c_cs_n  <= #(SDF) sd_cs_n;
    always @(sd_ras_n) c_ras_n <= #(SDF) sd_ras_n;
    always @(sd_cas_n) c_cas_n <= #(SDF) sd_cas_n;
    always @(sd_we_n)  c_we_n  <= #(SDF) sd_we_n;
    always @(sd_addr)  c_addr  <= #(SDF) sd_addr;
    always @(sd_ba)    c_ba    <= #(SDF) sd_ba;
    always @(sd_dqm)   c_dqm   <= #(SDF) sd_dqm;
    always @(sd_dq_oe or sd_dq_o) c_dq_t <= #(SDF) (sd_dq_oe ? sd_dq_o : 32'hz);
    tri [31:0] dq_chip;
    assign dq_chip = c_dq_t;
    always @(dq_chip) sd_dq_i <= #(SDB) dq_chip;
    em638325_rafale m (
        .clk(chip_clk), .cke(c_cke), .cs_n(c_cs_n), .ras_n(c_ras_n), .cas_n(c_cas_n), .we_n(c_we_n),
        .dqm(c_dqm), .ba(c_ba), .a(c_addr), .dq(dq_chip));

    // ---------------- outils : accès du CPU (contrat de tb_gsdram), erreurs ----------------
    task fail(input [8*100-1:0] what);
        begin
            errs = errs + 1;
            if (errs <= 14) $display("  [%0s] ERREUR %0s (t = %0t)", NOM, what, $time);
        end
    endtask
    integer cyc = 0, last_req = -10, stall_cycles = 0;
    always @(negedge clk) cyc = cyc + 1;
    reg hung = 0;
    task acc(input w, input [15:0] a, input [15:0] wd, output [15:0] rdv);
        if (hung) begin rdv = 16'h0000; stall_cycles = 1; end
        else begin
            @(negedge clk);
            while (cyc - last_req < 3) @(negedge clk);
            start_rd = !w; start_wr = w; addr = a; wdata = wd;
            last_req = cyc;
            @(negedge clk);
            start_rd = 0; start_wr = 0;
            #1 stall_cycles = 1;
            while (stall && stall_cycles < 100000) begin @(negedge clk); stall_cycles = stall_cycles + 1; end
            if (stall) begin fail("le CPU attend depuis 100 000 cycles"); hung = 1; end
            rdv = rdata;
            if (!w && a == 16'hF0A1 && !rfail) chk_stat(rdv);
        end
    endtask
    reg [15:0] rd;
    task wr(input [15:0] a, input [15:0] v); acc(1, a, v, rd); endtask
    localparam [15:0] A_ID = 16'hF0A0, A_STAT = 16'hF0A1, A_FREE = 16'hF0A2, A_CMD = 16'hF0A3, A_ERR = 16'hF0A7,
                      A_REJ = 16'hF0B0, A_PIX = 16'hF0B1, A_CERR = 16'hF0B2, A_LOST = 16'hF0B3,
                      A_CCTL = 16'hF011, A_VMODE = 16'hF012;
    reg [15:0] rv;
    task expect16(input [15:0] a, input [15:0] exp, input [8*64-1:0] what);       // lecture + comparaison
        begin
            acc(0, a, 16'h0000, rv);
            if (rv !== exp || rfail !== 1'b0) begin
                errs = errs + 1;
                $display("  [%0s] ERREUR %0s : lu %h (rfail %b), attendu %h (t = %0t)", NOM, what, rv, rfail, exp, $time);
            end
        end
    endtask
    task wait_ready;
        integer t;
        begin
            t = 0;
            while (!stat[0] && t < 20000) begin @(negedge clk); t = t + 1; end
            if (!stat[0]) fail("la carte graphique n'est jamais prete (stat[0] = 0)");
            repeat (20) @(negedge clk);
        end
    endtask
    task wait_selftest;                              // GFX_STAT[8] = 1 (auto-test fini : l'initialisation de la puce est faite)
        integer t; reg [15:0] s;
        begin
            t = 0; s = 0;
            while (!s[8] && t < 4000) begin acc(0, A_STAT, 0, s); t = t + 1; repeat (10) @(negedge clk); end
            if (!s[8]) fail("GFX_STAT[8] (auto-test fini) ne monte jamais");
            if (s[9] || !s[4]) fail("auto-test de la SDRAM en erreur (GFX_STAT[9] = 1 ou [4] = 0)");
        end
    endtask

    // ---------------- GFX_STAT : bit 12 = « la carte connait LINE_V » (rapport 04 §2), bit 11 = late_flag (jamais touché), bits 15-13 = 0 ----------------
    integer n_st = 0, n_b12_bad = 0, n_b11_bad = 0, n_hi_bad = 0, n_s6_0 = 0, n_s6_1 = 0;
    reg b12_rep = 0, b11_rep = 0, hi_rep = 0;
    task chk_stat(input [15:0] s);
        begin
            n_st = n_st + 1;
            if (s[6] === 1'b1) n_s6_1 = n_s6_1 + 1; else n_s6_0 = n_s6_0 + 1;
`ifndef GLV_SANS_LV12
            if (s[12] !== 1'b1) begin
                n_b12_bad = n_b12_bad + 1;
                if (!b12_rep) begin
                    b12_rep = 1; errs = errs + 1;
                    $display("  [%0s] ERREUR GFX_STAT = %h : le bit 12 (0x1000) vaut 0 : la carte ne dit pas qu'elle connait LINE_V (t = %0t)", NOM, s, $time);
                end
            end
`endif
            if (s[11] !== 1'b0) begin
                n_b11_bad = n_b11_bad + 1;
                if (!b11_rep) begin
                    b11_rep = 1; errs = errs + 1;
                    $display("  [%0s] ERREUR GFX_STAT = %h : le bit 11 (late_flag) vaut 1 : aucune image n'est affichee depuis la SDRAM, il doit rester a 0 (t = %0t)", NOM, s, $time);
                end
            end
            if (s[15:13] !== 3'b000) begin
                n_hi_bad = n_hi_bad + 1;
                if (!hi_rep) begin
                    hi_rep = 1; errs = errs + 1;
                    $display("  [%0s] ERREUR GFX_STAT = %h : un des bits 15-13 vaut 1 (ils lisent 0, le contrat n'en change qu'un : le bit 12) (t = %0t)", NOM, s, $time);
                end
            end
        end
    endtask
    task stat_scan(input integer n);                 // n lectures de GFX_STAT espacees de 1 a 29 cycles : le bit 12 ne change jamais, quel que soit [6] (blanking)
        integer i; reg [15:0] s;
        begin
            for (i = 0; i < n; i = i + 1) begin
                acc(0, A_STAT, 0, s);
                repeat (1 + (i * 7) % 29) @(negedge clk);
            end
        end
    endtask

    // ---------------- la puce : accès directs aux mots (A16) ----------------
    task chip_put(input [21:0] a, input [15:0] v);   // §7.1 : colonne = A16[8:1], banque = A16[10:9], ligne = A16[21:11]
        reg [20:0] ix; reg [31:0] w;
        begin
            ix = {a[10:9], a[21:11], a[8:1]};
            w = m.mem[ix];
            if (a[0]) w[31:16] = v; else w[15:0] = v;
            m.mem[ix] = w;
        end
    endtask
    function [15:0] peek16(input [21:0] a);
        reg [31:0] w;
        begin w = m.mem[{a[10:9], a[21:11], a[8:1]}]; peek16 = a[0] ? w[31:16] : w[15:0]; end
    endfunction
    reg        zmark [0:2097151];                    // mots de 32 bits de la puce touchés par une zone préchargée
    task zmark_set(input [21:0] a);
        reg [20:0] ix;
        begin ix = {a[10:9], a[21:11], a[8:1]}; zmark[ix] = 1'b1; end
    endtask

    task bilan_chk;
        begin
            if (m.errors) begin
                errs = errs + 1;
                $display("  [%0s] ERREUR le modele de puce signale %0d violation(s) (voir MODELE ERR)", NOM, m.errors);
            end
            if (m.decayed) begin errs = errs + 1; $display("  [%0s] ERREUR la puce a perdu ses donnees (rafraichissement)", NOM); end
            $display("  [%0s] SDRAM : %0d rafraichissements, %0d mots lus, %0d mots ecrits, %0d violations du modele", NOM, m.n_ref, m.n_rdw, m.n_wrw, m.errors);
        end
    endtask
    task abandon;                                    // une erreur : on arrête tout de suite (les mutants vont plus vite)
        begin
            bilan_chk;
            run = 0; done = 1;
            disable main;
        end
    endtask

    // ---------------- état du moteur, reset, flux de commandes ----------------
    reg [15:0] zini [0:655359];
    reg [15:0] zexp [0:655359];
    reg [18:0] cmdbuf [0:16383];                    // bit 16 : attendre le moteur au repos ; 17 : lire GFX_STAT après ; 18 : pause avant ce mot
    reg [31:0] meta [0:1280];
    integer    n_inv = 0, n_fc0 = 0, n_free_rd = 0, n_busy = 0, n_probe = 0, n_pause = 0;
    reg [15:0] fr16;

    task rd_stat(output [15:0] s);
        begin
            acc(0, A_STAT, 0, s);
            if (s[1] === 1'b0 && s[2] === 1'b0) begin
                n_inv = n_inv + 1;
                fail("GFX_STAT : [1] = 0 (moteur libre) et [2] = 0 (FIFO non vide) dans la meme lecture");
            end
        end
    endtask
    task wait_idle(input integer maxpoll);
        integer t, ok; reg [15:0] s;
        begin
            t = 0; ok = 0;
            while (ok < 2 && t < maxpoll) begin
                rd_stat(s);
                if (s[1] === 1'b0 && s[2] === 1'b1) ok = ok + 1; else ok = 0;
                repeat (20) @(negedge clk);
                t = t + 1;
            end
            if (ok < 2) begin fail("le moteur ne devient jamais libre (GFX_STAT[1] = 0 et [2] = 1)"); abandon; end
        end
    endtask
    task bus_reset;
        begin
            @(negedge clk); rst_n = 0;
            repeat (30) @(negedge clk);
            rst_n = 1;
            wait_ready;
        end
    endtask

    // pousse cmdbuf[p0 .. n-1] AVEC contrôle de flux (§10.1) : GFX_FREE, puis au plus ce nombre de mots ; drapeaux : voir cmdbuf
    task push_list(input integer p0, input integer n);
        integer pos, mm, kk, fr, stuck; reg [15:0] s;
        begin
            pos = p0; stuck = 0;
            while (pos < n) begin
                if (cmdbuf[pos][16]) wait_idle(`GLV_NPOLL);
                acc(0, A_FREE, 0, fr16);
                n_free_rd = n_free_rd + 1;
                fr = fr16;
                if (fr > 1024) begin fail("GFX_FREE > 1024"); fr = 0; end
                if (fr == 0) begin
                    n_fc0 = n_fc0 + 1; stuck = stuck + 1; repeat (40) @(negedge clk);
                    if (stuck > `GLV_STUCK) begin fail("GFX_FREE = 0 depuis trop longtemps : la FIFO de commandes ne se vide plus (carte bloquee ?)"); abandon; end
                end else begin
                    stuck = 0;
                    mm = fr; if (mm > n - pos) mm = n - pos;
                    if (mm > 256) mm = 256;
                    for (kk = 1; kk < mm; kk = kk + 1) if ((cmdbuf[pos + kk][16] || cmdbuf[pos + kk][18]) && mm > kk) mm = kk;
                    if (cmdbuf[pos][18]) begin n_pause = n_pause + 1; repeat (300) @(negedge clk); end
                    for (kk = 0; kk < mm; kk = kk + 1) begin
                        wr(A_CMD, cmdbuf[pos + kk][15:0]);
                        if (cmdbuf[pos + kk][17]) begin
                            rd_stat(s);
                            n_probe = n_probe + 1;
`ifdef GLV_DBG
                            $display("    sonde %0d : GFX_STAT = %h a t = %0t (cmd pousse : %0d)", n_probe, s, $time, pos + kk);
`endif
                            if (s[1] === 1'b1) n_busy = n_busy + 1;
                        end
                    end
                    pos = pos + mm;
                end
            end
        end
    endtask

    // ---- zones de la SDRAM (préchargement direct dans le tableau du modèle de puce) ----
    task preload(input [21:0] base, input integer n);
        integer i;
        begin
            for (i = 0; i < n; i = i + 1) begin chip_put(base + i, zini[i]); zmark_set(base + i); end
        end
    endtask
    integer z_bad;
    task check_zone(input [21:0] base, input integer n, input integer skip0, input integer skipn, input integer k);
        integer i; reg [15:0] g;
        begin
            z_bad = 0;
            for (i = 0; i < n; i = i + 1) begin
                if (i < skip0 || i >= skip0 + skipn) begin
                    g = peek16(base + i);
                    if (g !== zexp[i]) begin
                        z_bad = z_bad + 1;
                        if (z_bad <= 4) $display("    [%0s] cas %0d : A16 %h (zone + %0d) : lu %h, attendu %h", NOM, k, base + i, i, g, zexp[i]);
                    end
                end
            end
            if (z_bad) begin errs = errs + 1; $display("  [%0s] ERREUR cas %0d : %0d mots faux de la SDRAM sur %0d", NOM, k, z_bad, n); end
        end
    endtask
    task check_outside;                                // tout le reste de la SDRAM = contenu initial du modèle de puce
        integer ix, bad; reg [31:0] pat;
        begin
            bad = 0;
            for (ix = 0; ix < 2097152; ix = ix + 1)
                if (!zmark[ix]) begin
                    pat = (ix * 32'h9E3779B1) ^ 32'hA5C31F27;
                    if (m.mem[ix] !== pat) begin
                        bad = bad + 1;
                        if (bad <= 4) $display("    [%0s] hors zone : mot de 32 bits %h de la puce = %h, initial %h", NOM, ix, m.mem[ix], pat);
                    end
                end
            if (bad) begin errs = errs + 1; $display("  [%0s] ERREUR %0d mots de 32 bits de la SDRAM modifies hors des zones des cas", NOM, bad); end
            else $display("  [%0s] le reste de la SDRAM (hors zones) est intact", NOM);
        end
    endtask

    // ======================================================================
    //  un cas
    // ======================================================================
    reg [8*80-1:0] fn;
    integer kc, ncases, tot_cmd, tot_rej, tot_pix;
    reg [31:0] zb_c, zn_c, nc_c, ecerr, epix, erej, kind, nA, dly, sk0, skn, minb, imm;
    integer nfc0, nbusy0, kk4;
    task run_case(input integer k);
        integer mb; reg [15:0] s;
        begin
            mb = 1 + META * k;
            zb_c = meta[mb]; zn_c = meta[mb + 1]; nc_c = meta[mb + 2]; ecerr = meta[mb + 3]; epix = meta[mb + 4]; erej = meta[mb + 5];
            kind = meta[mb + 6]; nA = meta[mb + 7]; dly = meta[mb + 8]; sk0 = meta[mb + 9]; skn = meta[mb + 10]; minb = meta[mb + 11]; imm = meta[mb + 12];
            $sformat(fn, "%0s/glv_%0s_%0d.cmd.hex", `GLV_DIR, SETN, k); $readmemh(fn, cmdbuf, 0, nc_c - 1);
            $sformat(fn, "%0s/glv_%0s_%0d.ini.hex", `GLV_DIR, SETN, k); $readmemh(fn, zini, 0, zn_c - 1);
            $sformat(fn, "%0s/glv_%0s_%0d.exp.hex", `GLV_DIR, SETN, k); $readmemh(fn, zexp, 0, zn_c - 1);
            $display("  [%0s] %0t cas %0d : zone A16 %h + %0d mots, %0d mots de commande, GFX_CERR %0d, GFX_PIX %0d, GFX_REJ %0d, genre %0d%0s", NOM, $time, k,
                     zb_c, zn_c, nc_c, ecerr, epix, erej, kind, (kind == 1 || kind == 4) ? " (reset au milieu)" : "");
            bus_reset;
            preload(zb_c, zn_c);
            expect16(A_FREE, 16'd1024, "GFX_FREE au repos");
            rd_stat(s);
            if (s[1] !== 1'b0 || s[2] !== 1'b1 || s[10] !== 1'b0) fail("GFX_STAT au repos : [1] = 0, [2] = 1, [10] = 0 attendus");
            if (((s ^ `GLV_IDLE) & `GLV_IDLE_MASK) !== 16'h0000) begin
                errs = errs + 1;
                $display("  [%0s] ERREUR GFX_STAT au repos = %h : attendu %h sur le masque %h (les autres bits sont comme avant : seul le bit 12 change) (t = %0t)", NOM, s, `GLV_IDLE, `GLV_IDLE_MASK, $time);
            end
            nfc0 = n_fc0; nbusy0 = n_busy;
            if (kind == 1) begin
                push_list(0, nA);
                repeat (dly) @(negedge clk);
                bus_reset;                                           // reset du bus au milieu d'une commande de geometrie (ou juste apres)
                expect16(A_FREE, 16'd1024, "GFX_FREE apres le reset au milieu (FIFO videe)");
                expect16(A_REJ, 16'h0000, "GFX_REJ apres le reset au milieu (compteur remis a 0)");
                expect16(A_PIX, 16'h0000, "GFX_PIX apres le reset au milieu");
                expect16(A_CERR, 16'h0000, "GFX_CERR apres le reset au milieu");
                push_list(nA, nc_c);
            end else if (kind == 4) begin
                push_list(0, nA);
                repeat (dly) @(negedge clk);
                @(negedge clk); rst_n = 0;                           // reset du bus, puis les mots de B tout de suite (pendant le balayage du cache)
                repeat (30) @(negedge clk);
                rst_n = 1;
                repeat (imm) @(negedge clk);
                for (kk4 = nA; kk4 < nA + 10 && kk4 < nc_c; kk4 = kk4 + 1) wr(A_CMD, cmdbuf[kk4][15:0]);       // FIFO vide : pas de lecture de GFX_FREE
                push_list(kk4, nc_c);
            end else push_list(0, nc_c);
            wait_idle(`GLV_NPOLL);
            check_zone(zb_c, zn_c, (kind == 1 || kind == 4) ? sk0 : 0, (kind == 1 || kind == 4) ? skn : 0, k);
            expect16(A_REJ, erej[15:0], "GFX_REJ");
            expect16(A_REJ, 16'h0000, "GFX_REJ relu (remis a 0 par la lecture)");
            expect16(A_PIX, epix[15:0], "GFX_PIX");
            expect16(A_PIX, 16'h0000, "GFX_PIX relu (remis a 0 par la lecture)");
            expect16(A_CERR, ecerr[15:0], "GFX_CERR");
            expect16(A_LOST, 16'h0000, "GFX_LOST (aucun mot perdu avec le controle de flux)");
            expect16(A_ERR, 16'h0000, "GFX_ERR");
            expect16(A_FREE, 16'd1024, "GFX_FREE a la fin");
            rd_stat(s);
            if (s[10] !== 1'b0) fail("GFX_STAT[10] = 1 sans mot perdu");
            if (kind == 2 && n_fc0 == nfc0) fail("genre FIFO pleine : GFX_FREE n'a jamais valu 0 (la FIFO n'a pas ete remplie)");
            if (kind == 3 && n_busy - nbusy0 < minb)
                begin errs = errs + 1; $display("  [%0s] ERREUR GFX_STAT[1] = 1 (moteur occupe) vu %0d fois seulement sur %0d sondes juste apres le dernier mot d'un VERTEX (au moins %0d attendues)", NOM, n_busy - nbusy0, n_probe, minb); end
            tot_rej = tot_rej + erej; tot_pix = tot_pix + epix; tot_cmd = tot_cmd + nc_c;
            if (errs != 0 && !`GLV_CONT) begin $display("  [%0s] le cas %0d echoue (voir build/verif/glv_%0s_cases.txt)", NOM, k, SETN); abandon; end
        end
    endtask

    // ======================================================================
    //  scénario
    // ======================================================================
    integer zi, kc1; reg single = 0;
    initial begin : main
        done = 0; errs = 0; tot_rej = 0; tot_pix = 0; tot_cmd = 0;
        #200 rst_loc_n = 1;
        bclk_en = 1;
        #400 @(negedge clk); rst_n = 1;
        wait_ready;
        expect16(A_ID, 16'h6F01, "GFX_ID");
        wr(A_CCTL, 16'h0000); wr(A_VMODE, 16'h0000);
        wait_selftest;
        stat_scan(SEQ == 4 ? 1500 : 150);                               // GFX_STAT[12] = 1 a chaque lecture, au repos, dans et hors du blanking
        for (zi = 0; zi < 2097152; zi = zi + 1) zmark[zi] = 1'b0;
        for (zi = 0; zi < 64; zi = zi + 1) zmark[zi] = 1'b1;           // mots 0-63 : ecrits par l'auto-test (SELFTEST_WORDS = 64)
        $sformat(fn, "%0s/glv_%0s_meta.hex", `GLV_DIR, SETN); $readmemh(fn, meta, 0, 1280);
        ncases = meta[0];
        if ($value$plusargs("cas=%d", kc1)) begin run_case(kc1); ncases = 1; single = 1; end        // mise au point : un seul cas (+cas=k)
        else for (kc = 0; kc < ncases; kc = kc + 1) run_case(kc);
        $display("  [%0s] %0d cas, %0d mots de commande, GFX_REJ cumule %0d ; GFX_FREE lu %0d fois, FIFO pleine vue %0d fois, %0d pauses, %0d sondes GFX_STAT dont %0d [1] = 1 ; invariant [1]/[2] viole %0d fois",
                 NOM, ncases, tot_cmd, tot_rej, n_free_rd, n_fc0, n_pause, n_probe, n_busy, n_inv);
        stat_scan(SEQ == 4 ? 1500 : 150);
        expect16(A_ID, 16'h6F01, "GFX_ID (inchange : 0x6F01)");
        $display("  [%0s] GFX_STAT lu %0d fois : bit 12 a 0 %0d fois, bit 11 a 1 %0d fois, bits 15-13 non nuls %0d fois ; bit 6 (blanking) vu a 1 %0d fois et a 0 %0d fois",
                 NOM, n_st, n_b12_bad, n_b11_bad, n_hi_bad, n_s6_1, n_s6_0);
        if (!single) check_outside;
        bilan_chk;
        run = 0; done = 1;
    end
endmodule

// =============================================================================
//  Bancs
// =============================================================================
module tb_glignev;                      // cas écrits à la main
    wire        d0;
    wire [31:0] e0;
    glv_card #(.SEQ(0), .NOM("lv")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_glignev : LINE_V (carre, i2 = i1, i0 = i1, i0 = i2, 4 bords, bornes du format, xs >> 4, cibles 1x1, rejets ligne par ligne, indices 0 et 255, 2e mot non lu comme commande, GFX_PIX, SET_STATE ignore, melange, Z) = gfx_model.py mot pour mot dans la SDRAM ; GFX_REJ, GFX_PIX, GFX_CERR exacts ; GFX_STAT[12] = 1");
        else         $display("ECHEC tb_glignev : %0d erreurs", e0);
        $finish;
    end
    initial begin #2_500_000_000; $display("ECHEC tb_glignev : delai de simulation depasse"); $finish; end
endmodule

module tb_glignev_ale;                  // listes aléatoires
    wire        d0;
    wire [31:0] e0;
    glv_card #(.SEQ(1), .NOM("ale")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_glignev_ale : 12 listes aleatoires (LINE_V + geometrie + 2D + BLIT + SWAP + inconnus) et 4 listes de gfx_model.liste_aleatoire(ligne_v=True) = gfx_model.py mot pour mot ; GFX_REJ, GFX_PIX, GFX_CERR exacts");
        else         $display("ECHEC tb_glignev_ale : %0d erreurs", e0);
        $finish;
    end
    initial begin #4_000_000_000; $display("ECHEC tb_glignev_ale : delai de simulation depasse"); $finish; end
endmodule

module tb_glignev_rst;                  // reset du bus, FIFO pleine, GFX_STAT pendant les LINE_V
    wire        d0;
    wire [31:0] e0;
    glv_card #(.SEQ(2), .NOM("rst")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_glignev_rst : reset du bus pendant / apres un LINE_V (1er mot seul, complet, pendant le balayage du cache : cache invalide), FIFO pleine de LINE_V, GFX_STAT[12] pendant les LINE_V");
        else         $display("ECHEC tb_glignev_rst : %0d erreurs", e0);
        $finish;
    end
    initial begin #4_000_000_000; $display("ECHEC tb_glignev_rst : delai de simulation depasse"); $finish; end
endmodule

module tb_glignev54;                    // un choix de cas avec clk_core = 54 MHz
    wire        d0;
    wire [31:0] e0;
    glv_card #(.SEQ(3), .TCORE(18.5185185), .CORE_HZ(54_000_000), .NOM("54 MHz")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_glignev54 : un choix de cas LINE_V (reset au milieu, FIFO pleine, aleatoires) avec clk_core = 54 MHz = gfx_model.py mot pour mot");
        else         $display("ECHEC tb_glignev54 : %0d erreurs", e0);
        $finish;
    end
    initial begin #4_000_000_000; $display("ECHEC tb_glignev54 : delai de simulation depasse"); $finish; end
endmodule

module tb_glignev_stat;                 // GFX_STAT
    wire        d0;
    wire [31:0] e0;
    glv_card #(.SEQ(4), .NOM("stat")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_glignev_stat : GFX_STAT[12] = 1 a chaque lecture (auto-test, repos, pendant les LINE_V, blanking ou non, apres des resets), [11] = 0, [15:13] = 0, autres bits au repos comme avant, GFX_ID = 0x6F01");
        else         $display("ECHEC tb_glignev_stat : %0d erreurs", e0);
        $finish;
    end
    initial begin #2_000_000_000; $display("ECHEC tb_glignev_stat : delai de simulation depasse"); $finish; end
endmodule
