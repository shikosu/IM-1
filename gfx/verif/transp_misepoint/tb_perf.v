// =============================================================================
//  IM-1 — bancs de TRI_2D (triangle en coordonnées d'écran, Z, Gouraud, rejets) de la carte graphique (rapport 16, étape 6)
// =============================================================================
//  Écrits par le vérificateur À PARTIR DU RAPPORT 16 (§6.2 GFX_REJ / GFX_PIX / GFX_FREE / GFX_STAT, §7 formats, §9 arbitre, §10.1
//  contrôle de flux, §10.3 TRI_2D, §11 règles exactes, §12.2 ports, §14 étape 6) et de la référence outils/gfx_model.py (Moteur,
//  tri_2d=True, règles R1-R20), SANS lire gfx/tri_gfx.v, gfx/moteur_gfx.v ni la logique de gfx/gfx_ref.v avant d'avoir fini de
//  l'écrire (seulement les ports de im1gfx_core). Le branchement (pont + cœur + modèle de puce) est celui de tb_gimg.v / tb_g2d.v.
//  Les listes de commandes, la mémoire initiale et la mémoire attendue viennent de gfx/verif/gen_tri.py (build/trperf/gtri_*.hex).
//
//    tb_gtri         SIM_PETIT. 21 listes de TRI_2D + SET_STATE aléatoires (normaux, minuscules, allongés, hors écran, voisins,
//                    extrêmes, D = 0, dos), cibles de 2x2 à 160x90, bases et valeurs initiales du Z variées, poussées PAR LE BUS dans
//                    GFX_CMD avec contrôle de flux par GFX_FREE (§10.1), pendant qu'une image F16 est affichée. À la fin (GFX_STAT[1] = 0,
//                    [2] = 1) : plan couleur et plan Z de la puce = attendu mot pour mot ; GFX_REJ (lu, puis relu = 0), GFX_PIX, GFX_CERR,
//                    GFX_LOST, GFX_ERR ; tout le reste de la SDRAM est intact.
//    tb_gtri_rej     UN cas par règle de rejet du §11.2 (D = 0 de 7 façons, face arrière) et par non-rejet (hors cible, boîte vide,
//                    cible vide, D < 0 sans élimination, D = ±1) ; GFX_REJ exact, rien d'écrit par un rejeté, la commande suivante
//                    s'exécute ; GFX_REJ lu en cours de route.
//    tb_gtri_maille  voisins sans trou ni doublon sur le vrai RTL : 26 maillages (carrés, éventails, grilles), UNE couleur par triangle ;
//                    passe A dans l'ordre direct, passe B dans l'ordre inverse : les deux images doivent être identiques (un doublon
//                    les rend différentes), aucun pixel du polygone ne reste au fond (trou), aucun pixel hors du polygone n'est peint ;
//                    en plus = modèle mot pour mot.
//    tb_gtri_z       Z : deux plans qui se croisent, trois plans, plans à 1 d'écart, dans plusieurs ordres (images identiques) ; test
//                    strict ; Z effacé à 0 / 0xFFFE / 0xFFFF ; SET_STATE (écriture Z sans test, test sans écriture) ; Gouraud.
//    tb_gtri720      720p réel : image F16 1280x720 affichée ; le moteur dessine plusieurs centaines de triangles avec Z (cible 640x360)
//                    pendant que le CPU martèle la fenêtre 0xE000 : image exacte à chaque trame, aucune lecture fausse, GFX_ERR = 0,
//                    latence maximale de la fenêtre < 768 cycles du bus (affichée), GFX_STAT[11] = 0, résultat du moteur exact.
//    tb_gtri54       le même avec clk_core = 54 MHz (repli du §4.2).
//
//  HYPOTHÈSES (le rapport ne les écrit pas ; voir aussi l'en-tête de gfx/verif/gen_tri.py) :
//   T1  GFX_PIX = (mots écrits par le moteur depuis le reset du bus) / 256 : couleur ET Z comptés (modèle R6, R16) ; lu en fin de cas.
//   T2  GFX_REJ compte un rejet par TRI_2D rejeté, est remis à 0 par la lecture ; boîte vide, hors cible, cible vide ne sont pas des rejets.
//   T3  un reset du bus entre deux cas remet à 0 GFX_REJ, GFX_PIX, l'état (0x0003) ; les surfaces ne sont pas définies par le rapport
//       au reset : chaque liste commence par SET_TARGET (cible couleur ET plan Z) ou le fait avant son premier TRI_2D.
//   T4  GFX_STAT[1] = 1 dès qu'une commande est en cours ou que la FIFO n'est pas vide : jamais ([1] = 0 et [2] = 0) ensemble.
//   T5  une cible de largeur ou de hauteur 0 ne dessine rien et ne fait pas de rejet (R12).
//
//  Lancement : voir gfx/verif/LISEZMOI.md. Compiler avec tb_gvid.v (il fournit gvid_chk) :
//    python3 gfx/verif/gen_tri.py
//    iverilog -g2005 -DIM1_SIM -s tb_gtri -o build/trperf/tb_gtri tb_gtri.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v \
//             gfx/gfx_ref.v gfx/moteur_gfx.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v && vvp -n build/trperf/tb_gtri
// =============================================================================
`timescale 1ns/1ps

`ifndef GIMG_FONT
`define GIMG_FONT "font_ref.hex"
`endif
`ifndef GTRI_NPOLL
`define GTRI_NPOLL 40000
`endif
`ifndef GTRI_CONT
`define GTRI_CONT 0
`endif

module gtri_card #(
    parameter VIDEO_720P = 1,
    parameter SIM_PETIT  = 1,
    parameter SEQ        = 0,             // 0 ale, 1 rej, 2 maille, 3 z, 4 : 720p
    parameter real TPIX  = 13.4761,       // période de clk_pix de la carte graphique (ns) : 0,06 % plus lente que clk_core à 74,25 MHz
    parameter real TCORE = 13.4680135,    // période de clk_core : 74,25 MHz ; 18,5185 = 54 MHz
    parameter integer CORE_HZ = 74_250_000,
    parameter NOM        = "petit"
) (
    output reg        done,
    output reg [31:0] errs
);
    localparam [8*3-1:0] SETN = (SEQ == 0) ? "ale" : (SEQ == 1) ? "rej" : (SEQ == 2) ? "mai" : (SEQ == 3) ? "zed" : "720";
    localparam META = 24;
    // ---------------- balayage attendu (§8.1) ----------------
    localparam HACT = SIM_PETIT ? 160 : VIDEO_720P ? 1280 : 640;
    localparam HTOT = SIM_PETIT ? 200 : VIDEO_720P ? 1650 : 800;
    localparam HS0  = SIM_PETIT ? 170 : VIDEO_720P ? 1390 : 656;
    localparam HS1  = SIM_PETIT ? 179 : VIDEO_720P ? 1429 : 751;
    localparam VACT = SIM_PETIT ? 90  : VIDEO_720P ? 720  : 480;
    localparam VTOT = SIM_PETIT ? 100 : VIDEO_720P ? 750  : 525;
    localparam VS0  = SIM_PETIT ? 93  : VIDEO_720P ? 725  : 490;
    localparam VS1  = SIM_PETIT ? 94  : VIDEO_720P ? 729  : 491;
    localparam POL  = (SIM_PETIT || VIDEO_720P) ? 1 : 0;
    localparam NPIX = HACT * VACT;

    // ---------------- horloges ----------------
    reg run = 1;
    reg clk = 0, clk_core = 0, clk_pg = 0;
    always #(39.6825397 / 2.0) if (run) clk = ~clk;                 // clk_pix de la carte CPU (25,2 MHz) : le pont
    initial begin #0.37; forever #(TCORE / 2.0) if (run) clk_core = ~clk_core; end
    initial begin #1.11; forever #(TPIX / 2.0) if (run) clk_pg = ~clk_pg; end
    real TL;
    initial TL = HTOT * TPIX;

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
    im1gfx_core #(.VIDEO_720P(VIDEO_720P), .SIM_PETIT(SIM_PETIT), .CORE_HZ(CORE_HZ), .FONT_HEX(`GIMG_FONT),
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

    // ---------------- contrôles : dbg_* et TMDS décodé (gvid_chk de tb_gvid.v) ----------------
    reg  [7:0] cap_n = 0;
    gvid_chk #(.HACT(HACT), .HTOT(HTOT), .HS0(HS0), .HS1(HS1), .VACT(VACT), .VTOT(VTOT), .VS0(VS0), .VS1(VS1),
               .POL(POL), .TMDS(0), .CAP(SEQ == 4), .NOM({NOM, " dbg"})) cd (
        .clk(clk_pg), .de(dbg_de), .hs(dbg_hs), .vs(dbg_vs), .rgb(dbg_rgb), .q(30'd0), .cap_req(cap_n), .cap_done());
    gvid_chk #(.HACT(HACT), .HTOT(HTOT), .HS0(HS0), .HS1(HS1), .VACT(VACT), .VTOT(VTOT), .VS0(VS0), .VS1(VS1),
               .POL(POL), .TMDS(1), .CAP(SEQ == 4), .NOM({NOM, " TMDS"})) ct (
        .clk(clk_pg), .de(1'b0), .hs(1'b0), .vs(1'b0), .rgb(24'd0), .q({tmds_r, tmds_g, tmds_b}), .cap_req(cap_n), .cap_done());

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
        end
    endtask
    reg [15:0] rd;
    task wr(input [15:0] a, input [15:0] v); acc(1, a, v, rd); endtask
    localparam [15:0] A_ID = 16'hF0A0, A_STAT = 16'hF0A1, A_FREE = 16'hF0A2, A_CMD = 16'hF0A3, A_ERR = 16'hF0A7, A_WIN = 16'hF0A8,
                      A_DISP = 16'hF0A9, A_BASEH = 16'hF0AA, A_BASEL = 16'hF0AB, A_W = 16'hF0AC, A_H = 16'hF0AD,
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

    // ---------------- synchronisation avec le balayage (sur dbg_*) ----------------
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
    task wait_lock;
        integer t;
        begin
            t = 0;
            while (!(cd.locked && ct.locked) && t < 3 * VTOT) begin #(TL); t = t + 1; end
            if (!cd.locked) fail("pas de balayage reconnaissable sur dbg_* (hsync puis vsync)");
            if (!ct.locked) fail("pas de balayage reconnaissable sur le TMDS decode");
        end
    endtask
    task wait_vbs(input integer n);
        integer n0, t;
        begin
            n0 = cd.n_vbs; t = 0;
            while (cd.n_vbs < n0 + n && t < (n + 2) * VTOT) begin #(TL); t = t + 1; end
            if (cd.n_vbs < n0 + n) fail("pas de blanking vertical");
        end
    endtask
    task wait_line(input integer l);
        integer t;
        begin
            t = 0;
            while (cd.v != l && t < 4 * VTOT) begin #(TL / 2.0); t = t + 1; end
        end
    endtask
    task cap_start; cap_n = cap_n + 1; endtask
    task cap_wait;
        integer t;
        begin
            t = 0;
            while ((cd.cap_done != cap_n || ct.cap_done != cap_n) && t < 4 * VTOT) begin #(TL); t = t + 1; end
            if (cd.cap_done != cap_n || ct.cap_done != cap_n) fail("capture : pas d'image complete");
        end
    endtask
    task capture; begin cap_start; cap_wait; end endtask

    // ---------------- mémoire de référence (A16) et modèle de la puce ----------------
    reg [15:0] rmem [0:2097151];                     // pour l'image affichée et la fenêtre (adresses repliées modulo 0x200000)
    function [15:0] rget(input [21:0] a);
        rget = rmem[a[20:0]];
    endfunction
    task rput(input [21:0] a, input [15:0] v);
        rmem[a[20:0]] = v;
    endtask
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
    integer seed;
    task fill(input [21:0] base, input integer n);   // image pseudo-aléatoire, préchargée directement dans la puce
        integer i; reg [15:0] v;
        begin
            for (i = 0; i < n; i = i + 1) begin v = $random(seed); rput(base + i, v); chip_put(base + i, v); zmark_set(base + i); end
        end
    endtask
    function [23:0] rgb565(input [15:0] v);          // §7.2 : R8 = {R5, R5[4:2]}, V8 = {V6, V6[5:4]}, B8 = {B5, B5[4:2]}
        rgb565 = {v[15:11], v[15:13], v[10:5], v[10:9], v[4:0], v[4:2]};
    endfunction

    // ---------------- image F16 affichée (×1, plein écran ou plus petite : centrée) ----------------
    reg [21:0] c_base = 0; integer c_w = 0, c_h = 0;
    integer nb_d, nb_t;
    task cmp_img(input [8*100-1:0] what);              // compare l'image capturée (dbg et TMDS) à l'image F16 c_base, c_w x c_h
        integer i, x, y, x0, y0; reg [23:0] e, a, b;
        begin
            nb_d = 0; nb_t = 0;
            x0 = (HACT - c_w) / 2; y0 = (VACT - c_h) / 2;
            for (i = 0; i < NPIX; i = i + 1) begin
                x = i % HACT; y = i / HACT;
                if (x >= x0 && x < x0 + c_w && y >= y0 && y < y0 + c_h) e = rgb565(rget(c_base + (y - y0) * c_w + (x - x0)));
                else e = 24'h000000;
                a = cd.img[i]; b = ct.img[i];
                if (a !== e) begin
                    nb_d = nb_d + 1;
                    if (nb_d <= 3) $display("    [%0s] %0s : pixel (%0d, %0d) dbg_rgb = %h, attendu %h", NOM, what, x, y, a, e);
                end
                if (b !== e) begin
                    nb_t = nb_t + 1;
                    if (nb_t <= 3 && nb_d == 0) $display("    [%0s] %0s : pixel (%0d, %0d) TMDS = %h, attendu %h", NOM, what, x, y, b, e);
                end
            end
            if (nb_d || nb_t) begin
                errs = errs + 1;
                $display("  [%0s] ERREUR %0s : %0d pixels faux sur dbg_rgb, %0d sur le TMDS (sur %0d)", NOM, what, nb_d, nb_t, NPIX);
            end else
                $display("  [%0s] %0s : %0d pixels exacts (dbg_rgb et TMDS)", NOM, what, NPIX);
            if (errs != 0) abandon;
        end
    endtask
    task bilan_chk;
        integer nerr_chk;
        begin
            nerr_chk = cd.nerr + ct.nerr + ct.nenc;
            if (nerr_chk) $display("  [%0s] ERREUR balayage / TMDS : dbg %0d, TMDS %0d, codage TMDS %0d", NOM, cd.nerr, ct.nerr, ct.nenc);
            else $display("  [%0s] balayage exact a chaque pixel pendant %0d images (dbg et TMDS) ; %0d symboles TMDS = algorithme DVI",
                          NOM, cd.nfr, ct.nsym);
            errs = errs + nerr_chk;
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
    reg warm = 0;                                    // avant la première image F16 la VRAM miroir peut contenir des X
    task after_vbs;
        begin
            wait_vbs(1);
            if (!warm) begin warm = 1; cd.nerr = 0; ct.nerr = 0; ct.nenc = 0; end
        end
    endtask
    task regs_ecrire(input [21:0] base, input integer w, input integer h);
        begin
            wr(A_BASEH, {10'd0, base[21:16]}); wr(A_BASEL, base[15:0]);
            wr(A_W, w); wr(A_H, h); wr(A_DISP, 16'h0001);
        end
    endtask
    task regs_relire(input [21:0] base, input integer w, input integer h);
        begin
            expect16(A_BASEH, {10'd0, base[21:16]}, "DISP_BASE_H relu");
            expect16(A_BASEL, {base[15:1], 1'b0}, "DISP_BASE_L relu (bit 0 = 0)");
            expect16(A_W, w, "DISP_W relu");
            expect16(A_H, h, "DISP_H relu");
            expect16(A_DISP, 16'h0001, "GFX_DISP relu");
        end
    endtask

    // ---------------- le martelage de la fenêtre 0xE000 (comme tb_gimg720) ----------------
    reg [21:0] hp_a [0:127]; reg [15:0] hp_v [0:127]; reg hp_k [0:127];
    integer hp_n, hp_cur, h_lat_max, h_lat_sum, h_lat_n, h_nw, h_nr, h_bad, h_rf, h_iso_max, h_iso_n, l0_max;
    reg [15:0] h_v;
    task hp_init;
        integer j; reg [15:0] r, r2;
        begin
            hp_n = 0; hp_cur = -1; h_iso_max = 0; h_iso_n = 0; h_lat_max = 0; h_lat_sum = 0; h_lat_n = 0; h_nw = 0; h_nr = 0; h_bad = 0; h_rf = 0;
            for (j = 0; j < 128; j = j + 1) begin
                r = $random(seed); r2 = $random(seed);
                // zone de travail A16 0x100000-0x1FFFFF (hors de l'image et des cibles du moteur)
                hp_a[j] = (j < 64) ? {2'b01, 6'd0, r[1:0], r2[11:0] ^ (j[0] ? 12'h200 : 12'h000)}
                                   : {2'b01, r[7:0], r2[11:0]};
                hp_k[j] = 0; hp_v[j] = 0;
            end
        end
    endtask
    task hp_bank(input integer p);
        reg [9:0] bk;
        begin
            bk = hp_a[p][21:12];
            if (hp_cur != bk) begin wr(A_WIN, {6'd0, bk}); hp_cur = bk; end
        end
    endtask
    task hp_w(input integer p, input [15:0] v);
        begin hp_bank(p); wr(16'hE000 + hp_a[p][11:0], v); hp_v[p] = v; hp_k[p] = 1; rput(hp_a[p], v); h_nw = h_nw + 1; end
    endtask
    task hp_r(input integer p);
        reg [15:0] ex;
        begin
            hp_bank(p);
            acc(0, 16'hE000 + hp_a[p][11:0], 16'h0000, h_v);
            ex = hp_k[p] ? hp_v[p] : peek16(hp_a[p]);
            if (rfail !== 1'b0) h_rf = h_rf + 1;
            if (h_v !== ex) begin
                h_bad = h_bad + 1;
                if (h_bad <= 3) $display("    [%0s] fenetre : A16 %h lu %h, attendu %h (t = %0t)", NOM, hp_a[p], h_v, ex, $time);
            end
            h_nr = h_nr + 1; h_lat_sum = h_lat_sum + stall_cycles; h_lat_n = h_lat_n + 1;
            if (stall_cycles > h_lat_max) h_lat_max = stall_cycles;
        end
    endtask
    task hp_riso(input integer p);                    // lecture ISOLÉE : la FIFO des écritures postées est vide (100 cycles de silence)
        begin
            repeat (100) @(negedge clk);
            hp_r(p);
            h_iso_n = h_iso_n + 1;
            if (stall_cycles > h_iso_max) h_iso_max = stall_cycles;
        end
    endtask
    task l0_mesure;                                   // latence d'une lecture isolée de la fenêtre, balayage sans image
        integer j;
        begin
            l0_max = 0;
            wr(A_WIN, 16'h0100);
            for (j = 0; j < 40; j = j + 1) begin
                repeat (100) @(negedge clk);
                acc(0, 16'hE000 + j * 37, 16'h0000, rd);
                if (stall_cycles > l0_max) l0_max = stall_cycles;
            end
        end
    endtask
    task hp_op;
        integer q, i, j; reg [15:0] v;
        begin
            q = $random(seed) & 15; i = {$random(seed)} % 128; j = {$random(seed)} % 128; v = $random(seed);
            case (q)
                0, 1, 2, 3: begin hp_w(i, v); hp_r(i); end
                4, 5, 6:    begin hp_riso(i); end
                7, 8:       begin hp_w(i, v); hp_w(j, ~v); hp_r(j); hp_r(i); end
                9:          begin hp_w(i, v); hp_w((i + 1) % 128, v ^ 16'h5A5A); hp_w((i + 2) % 128, v ^ 16'hA5A5); hp_r((i + 2) % 128); hp_r((i + 1) % 128); hp_r(i); end
                default:    begin hp_riso(i); hp_r(j); end
            endcase
        end
    endtask
    integer h_bur_max, h_bur_n;
    task hp_burst16;                                  // 16 écritures de la fenêtre en attente, puis une lecture derrière elles
        integer j, q, p0;
        begin
            q = {$random(seed)} % 64; p0 = 64 + {$random(seed)} % 64;
            for (j = 0; j < 16; j = j + 1) hp_w((j & 1) ? p0 : (64 + (q + j) % 64), $random(seed));
            hp_r(64 + (q + 3) % 64);
            h_bur_n = h_bur_n + 1;
            if (stall_cycles > h_bur_max) h_bur_max = stall_cycles;
        end
    endtask

    // ======================================================================
    //  moteur : état, attente, zones, commandes
    // ======================================================================
    reg [15:0] zini [0:524287];
    reg [15:0] zexp [0:524287];
    reg [15:0] cmdbuf [0:65535];
    reg [31:0] meta [0:(1 + META * 64)];
    reg        msk [0:65535];
    integer    n_inv = 0, n_fc0 = 0, n_free_rd = 0;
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
    task push_list(input integer p0, input integer n);   // AVEC contrôle de flux (§10.1) : GFX_FREE, puis au plus ce nombre de mots
        integer pos, mm, kk, fr;
        begin
            pos = p0;
            while (pos < n) begin
                acc(0, A_FREE, 0, fr16);
                n_free_rd = n_free_rd + 1;
                fr = fr16;
                if (fr > 1024) begin fail("GFX_FREE > 1024"); fr = 0; end
                if (fr == 0) begin n_fc0 = n_fc0 + 1; repeat (40) @(negedge clk); end
                else begin
                    mm = fr; if (mm > n - pos) mm = n - pos;
                    if (mm > 256) mm = 256;
                    for (kk = 0; kk < mm; kk = kk + 1) wr(A_CMD, cmdbuf[pos + kk]);
                    pos = pos + mm;
                end
            end
        end
    endtask

    reg [8*80-1:0] fn;
    integer zb [0:5]; integer zl [0:5];
    integer ncmd, nz, tot, neq, spl, wcible, kk2, jj;
    task preload(input [21:0] base, input integer n, input integer off);
        integer i;
        begin
            for (i = 0; i < n; i = i + 1) begin chip_put(base + i, zini[off + i]); zmark_set(base + i); end
        end
    endtask
    integer z_bad;
    task check_zone(input [21:0] base, input integer n, input integer off, input integer k, input integer j);
        integer i; reg [15:0] g;
        begin
            z_bad = 0;
            for (i = 0; i < n; i = i + 1) begin
                g = peek16(base + i);
                if (g !== zexp[off + i]) begin
                    z_bad = z_bad + 1;
                    if (z_bad <= 4) $display("    [%0s] cas %0d zone %0d : A16 %h (zone + %0d = pixel (%0d, %0d)) : lu %h, attendu %h", NOM, k, j, base + i, i,
                                             wcible ? i % wcible : 0, wcible ? i / wcible : 0, g, zexp[off + i]);
                end
            end
            if (z_bad) begin errs = errs + 1; $display("  [%0s] ERREUR cas %0d zone %0d : %0d mots faux de la SDRAM sur %0d", NOM, k, j, z_bad, n); end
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
    // maillage : deux passes A (zone 0) et B (zone 1) ; A = B (pas de doublon), masque = peint (pas de trou, rien en dehors)
    integer mk_hole, mk_extra, mk_dbl, mk_n;
    reg [15:0] pa, pb;
    task check_maille(input integer k, input [15:0] bg);
        integer i, j2, w;
        begin
            w = wcible;
            for (j2 = 0; j2 < neq; j2 = j2 + 1) begin
                mk_hole = 0; mk_extra = 0; mk_dbl = 0;
                for (i = 0; i < zl[0]; i = i + 1) begin
                    pa = peek16(zb[j2] + i);
                    if (meta[1 + META * k + 21]) begin
                        if (msk[i] === 1'b1 && pa === bg) begin
                            mk_hole = mk_hole + 1;
                            if (mk_hole <= 2) $display("    [%0s] cas %0d passe %0d : TROU au pixel (%0d, %0d) : reste au fond %h", NOM, k, j2, i % w, i / w, pa);
                        end
                        if (msk[i] !== 1'b1 && pa !== bg) begin
                            mk_extra = mk_extra + 1;
                            if (mk_extra <= 2) $display("    [%0s] cas %0d passe %0d : pixel (%0d, %0d) HORS du polygone peint %h", NOM, k, j2, i % w, i / w, pa);
                        end
                    end
                    if (j2 > 0) begin
                        pb = peek16(zb[0] + i);
                        if (pa !== pb) begin
                            mk_dbl = mk_dbl + 1;
                            if (mk_dbl <= 2) $display("    [%0s] cas %0d : DOUBLON au pixel (%0d, %0d) : passe 0 = %h, passe %0d = %h (couvert par deux triangles)", NOM, k, i % w, i / w, pb, j2, pa);
                        end
                    end
                end
                if (mk_hole || mk_extra || mk_dbl) begin
                    errs = errs + 1;
                    $display("  [%0s] ERREUR cas %0d passe %0d : %0d trous, %0d pixels hors du polygone, %0d doublons", NOM, k, j2, mk_hole, mk_extra, mk_dbl);
                end
            end
        end
    endtask

    integer kc, ncases, tot_rej, tot_pix, tot_cmd;
    reg [31:0] erej, epix, ebg;
    task run_case(input integer k);
        integer mb, j, off; reg [15:0] s;
        begin
            mb = 1 + META * k;
            ncmd = meta[mb]; nz = meta[mb + 1]; neq = meta[mb + 16]; erej = meta[mb + 14]; epix = meta[mb + 15]; ebg = meta[mb + 17];
            wcible = meta[mb + 18]; spl = meta[mb + 19];
            tot = 0;
            for (j = 0; j < nz; j = j + 1) begin zb[j] = meta[mb + 2 + 2 * j]; zl[j] = meta[mb + 3 + 2 * j]; tot = tot + zl[j]; end
            $sformat(fn, "build/trperf/gtri_%0s_%0d.cmd.hex", SETN, k); $readmemh(fn, cmdbuf, 0, ncmd - 1);
            $sformat(fn, "build/trperf/gtri_%0s_%0d.ini.hex", SETN, k); $readmemh(fn, zini, 0, tot - 1);
            $sformat(fn, "build/trperf/gtri_%0s_%0d.exp.hex", SETN, k); $readmemh(fn, zexp, 0, tot - 1);
            if (meta[mb + 21]) begin $sformat(fn, "build/trperf/gtri_%0s_%0d.msk.hex", SETN, k); $readmemh(fn, msk, 0, zl[0] - 1); end
            $display("  [%0s] cas %0d : %0d zone(s) (%0d mots), cible %0d de large, %0d mots de commande, GFX_REJ %0d, GFX_PIX %0d", NOM, k, nz, tot, wcible, ncmd, erej, epix);
            bus_reset;
            if (SEQ == 0 || SEQ == 3) begin regs_ecrire(22'h300000, 160, 90); end        // une image F16 est affichée : le balayage lit la SDRAM
            off = 0;
            for (j = 0; j < nz; j = j + 1) begin preload(zb[j], zl[j], off); off = off + zl[j]; end
            expect16(A_FREE, 16'd1024, "GFX_FREE au repos");
            rd_stat(s);
            if (s[1] !== 1'b0 || s[2] !== 1'b1 || s[10] !== 1'b0) fail("GFX_STAT au repos : [1] = 0, [2] = 1, [10] = 0 attendus");
            if (spl) begin
                push_list(0, spl);
                wait_idle(`GTRI_NPOLL);
                expect16(A_REJ, meta[mb + 20][15:0], "GFX_REJ lu en cours de route");
                push_list(spl, ncmd);
            end else push_list(0, ncmd);
            wait_idle(`GTRI_NPOLL);
            off = 0;
            for (j = 0; j < nz; j = j + 1) begin check_zone(zb[j], zl[j], off, k, j); off = off + zl[j]; end
            expect16(A_REJ, erej[15:0], "GFX_REJ");
            expect16(A_REJ, 16'h0000, "GFX_REJ relu (remis a 0 par la lecture)");
            expect16(A_PIX, epix[15:0], "GFX_PIX");
            expect16(A_PIX, 16'h0000, "GFX_PIX relu (remis a 0 par la lecture)");
            expect16(A_CERR, 16'h0000, "GFX_CERR (aucune commande inconnue)");
            expect16(A_LOST, 16'h0000, "GFX_LOST (aucun mot perdu avec le controle de flux)");
            expect16(A_ERR, 16'h0000, "GFX_ERR");
            expect16(A_FREE, 16'd1024, "GFX_FREE a la fin");
            rd_stat(s);
            if (s[10] !== 1'b0) fail("GFX_STAT[10] = 1 sans mot perdu");
            if (neq >= 2) check_maille(k, ebg[15:0]);
            tot_rej = tot_rej + erej; tot_pix = tot_pix + epix; tot_cmd = tot_cmd + ncmd;
            if (errs != 0 && !`GTRI_CONT) begin $display("  [%0s] le cas %0d echoue (voir build/trperf/gtri_%0s_cases.txt)", NOM, k, SETN); abandon; end
        end
    endtask

    // ======================================================================
    //  tb_gtri_720 / tb_gtri54 : moteur + balayage 720p + fenêtre martelée
    // ======================================================================
    integer pos720, n720, nfr720, f720; reg [15:0] sv;
    task eng_push;
        integer mm, kk;
        begin
            if (pos720 < n720) begin
                acc(0, A_FREE, 0, fr16);
                mm = fr16; if (mm > 48) mm = 48; if (mm > n720 - pos720) mm = n720 - pos720;
                for (kk = 0; kk < mm; kk = kk + 1) wr(A_CMD, cmdbuf[pos720 + kk]);
                pos720 = pos720 + mm;
            end
        end
    endtask
    task capture_martele;
        integer t, q;
        begin
            cap_start; t = 0; q = 0;
            while ((cd.cap_done != cap_n || ct.cap_done != cap_n) && t < 60000) begin
                hp_op;
                if (q % 3 == 0) eng_push;
                if (q % 9 == 4) hp_burst16;
                q = q + 1; t = t + 1;
            end
            cap_wait;
        end
    endtask
    task hp_bilan;
        begin
            if (h_bad) begin errs = errs + 1; $display("  [%0s] ERREUR fenetre : %0d lectures fausses sur %0d (pendant le balayage et le moteur)", NOM, h_bad, h_nr); end
            if (h_rf)  begin errs = errs + 1; $display("  [%0s] ERREUR fenetre : rfail = 1 apres %0d lectures", NOM, h_rf); end
            if (h_lat_max >= 768) begin errs = errs + 1; $display("  [%0s] ERREUR latence maximale d'une lecture de la fenetre : %0d cycles du bus (>= 768)", NOM, h_lat_max); end
            if (h_nr < 100) begin errs = errs + 1; $display("  [%0s] ERREUR le CPU n'a fait que %0d lectures de la fenetre", NOM, h_nr); end
            if (stat[1]) begin errs = errs + 1; $display("  [%0s] ERREUR le pont a signale un delai depasse (stat[1])", NOM); end
            $display("  [%0s] fenetre martelee pendant le dessin du moteur et le balayage : %0d ecritures, %0d lectures justes ; LATENCE MAXIMALE %0d cycles du bus (moyenne %0d, limite 767) ; lectures isolees : %0d, au pire %0d cycles (dont %0d de liaison) ; lectures derriere 16 ecritures en attente : %0d, au pire %0d cycles",
                     NOM, h_nw, h_nr - h_bad, h_lat_max, h_lat_n ? h_lat_sum / h_lat_n : 0, h_iso_n, h_iso_max, l0_max, h_bur_n, h_bur_max);
            expect16(A_ERR, 16'h0000, "GFX_ERR (aucune transaction abandonnee)");
            if (errs != 0) abandon;
        end
    endtask
    task big_tests;
        integer j, off;
        begin
            hp_init; h_bur_max = 0; h_bur_n = 0;
            l0_mesure;
            $readmemh("build/trperf/gtri_720_meta.hex", meta, 0, META);
            ncmd = meta[1 + 0]; nz = meta[1 + 1]; erej = meta[1 + 14]; epix = meta[1 + 15]; wcible = meta[1 + 18]; tot = 0;
            for (j = 0; j < nz; j = j + 1) begin zb[j] = meta[1 + 2 + 2 * j]; zl[j] = meta[1 + 3 + 2 * j]; tot = tot + zl[j]; end
            n720 = ncmd;
            $readmemh("build/trperf/gtri_720_0.cmd.hex", cmdbuf, 0, n720 - 1);
            $readmemh("build/trperf/gtri_720_0.exp.hex", zexp, 0, tot - 1);
            $display("  [%0s] %0d mots de commande, cibles couleur %h et Z %h de %0d mots chacune ; GFX_REJ attendu %0d, GFX_PIX %0d", NOM, n720, zb[0], zb[1], zl[0], erej, epix);
            fill(22'h000A56, 1280 * 720);
            c_base = 22'h000A56; c_w = 1280; c_h = 720;
            wait_line(VACT / 2);
            regs_ecrire(22'h000A56, 1280, 720);
            regs_relire(22'h000A56, 1280, 720);
            after_vbs;
            pos720 = 0; nfr720 = 0; f720 = 0;
            while (!f720) begin
                capture_martele;
                cmp_img("image 1280x720 x1 pendant le dessin du moteur et la fenetre martelee");
                nfr720 = nfr720 + 1;
                if (pos720 >= n720) begin rd_stat(sv); if (sv[1] === 1'b0 && sv[2] === 1'b1) f720 = 1; end
                if (nfr720 >= 40) f720 = 1;
            end
            wait_idle(`GTRI_NPOLL);
            $display("  [%0s] %0d images affichees pendant le travail du moteur (%0d mots de commande)", NOM, nfr720, n720);
            hp_bilan;
            rd_stat(sv);
            if (sv[11] !== 1'b0) fail("GFX_STAT[11] = 1 : une ligne d'image est arrivee en retard");
            expect16(A_LOST, 0, "GFX_LOST");
            expect16(A_CERR, 0, "GFX_CERR");
            off = 0;
            for (j = 0; j < nz; j = j + 1) begin check_zone(zb[j], zl[j], off, 0, j); off = off + zl[j]; end
            expect16(A_REJ, erej[15:0], "GFX_REJ");
            expect16(A_PIX, epix[15:0], "GFX_PIX");
            if (errs != 0) abandon;
        end
    endtask

    // ======================================================================
    //  scénarios
    // ======================================================================
    integer zi, kc1; reg single = 0;
    initial begin : main
        done = 0; errs = 0; seed = 6161 + SEQ * 77; tot_rej = 0; tot_pix = 0; tot_cmd = 0;
        #200 rst_loc_n = 1;
        bclk_en = 1;
        #400 @(negedge clk); rst_n = 1;
        wait_ready;
        expect16(A_ID, 16'h6F01, "GFX_ID");
        wr(A_CCTL, 16'h0000); wr(A_VMODE, 16'h0000);
        wait_selftest;
        wait_lock;
        for (zi = 0; zi < 2097152; zi = zi + 1) zmark[zi] = 1'b0;
        for (zi = 0; zi < 64; zi = zi + 1) zmark[zi] = 1'b1;           // mots 0-63 : ecrits par l'auto-test (SELFTEST_WORDS = 64)
        if (SEQ <= 3) begin
            wait_vbs(2); cd.nerr = 0; ct.nerr = 0; ct.nenc = 0;
            if (SEQ == 0 || SEQ == 3) fill(22'h300000, 160 * 90);       // l'image affichée pendant les listes (le balayage lit la SDRAM)
            $sformat(fn, "build/trperf/gtri_%0s_meta.hex", SETN); $readmemh(fn, meta, 0, 0);
            ncases = meta[0];
            $readmemh(fn, meta, 0, META * ncases);
            if ($value$plusargs("cas=%d", kc1)) begin run_case(kc1); ncases = 1; single = 1; end        // mise au point : un seul cas (+cas=k)
            else for (kc = 0; kc < ncases; kc = kc + 1) run_case(kc);
            $display("  [%0s] %0d cas, %0d mots de commande poussés, GFX_REJ cumulé %0d ; GFX_FREE lu %0d fois, FIFO pleine vue %0d fois ; invariant [1]/[2] viole %0d fois",
                     NOM, ncases, tot_cmd, tot_rej, n_free_rd, n_fc0, n_inv);
            if (!single) check_outside;
        end else big_tests;
        bilan_chk;
        run = 0; done = 1;
    end
    // ---- moniteur de débit (étape 9) : une ligne PERF par triangle et par LOAD_TEX ----
    integer pcy, t_go, t_walk, t_lt, npx, nz_;
    reg     busy_d, walk_seen, lt_d_, tx_m, g_m, z_m, d_m, r_m, bl_run;
    integer t_bl;
    initial begin bl_run = 0; pcy = 0; busy_d = 0; walk_seen = 0; lt_d_ = 0; npx = 0; end
    always @(posedge clk_core) begin
        pcy <= pcy + 1;
        if (g.u_tri.go) begin t_go = pcy; walk_seen = 0; npx = 0; tx_m = g.u_tri.tx; g_m = g.mot_state[2]; z_m = g.mot_state[0]; d_m = g.mot_state[4]; r_m = g.mot_state[5]; end
        if (g.u_tri.act && g.u_tri.m == 4'd9 && !walk_seen) begin walk_seen = 1; t_walk = pcy; end
        if (g.u_tri.wk_we) npx = npx + 1;
        if (busy_d && !g.u_tri.act) $display("PERF tri tex=%0d gour=%0d z=%0d tram=%0d transp=%0d pixels=%0d setup=%0d total=%0d cycles=%0d par_pixel", tx_m, g_m, z_m, d_m, r_m, npx, t_walk - t_go, pcy - t_go, (pcy - t_go) * 100 / (npx ? npx : 1));
        busy_d <= g.u_tri.act;
        if (g.u_moteur.sh[30]) begin t_bl = pcy; bl_run = 1; end
        if (bl_run && g.u_moteur.sh[0]) begin bl_run = 0; $display("PERF blit p=%0d w=%0d h=%0d cycles=%0d par_pixel=%0d", g.u_moteur.hdr[1:0], g.u_moteur.pr2, g.u_moteur.pr3, pcy - t_bl, (pcy - t_bl) * 100 / (g.u_moteur.pr2 * g.u_moteur.pr3)); end
        if (g.u_moteur.sh[54] && !lt_d_) begin t_lt = pcy; end
        if (lt_d_ && !g.u_moteur.sh[55]) $display("PERF load_tex cycles=%0d W*H=%0d", pcy - t_lt, 64 << (g.u_moteur.tx_wl + g.u_moteur.tx_hl));
        lt_d_ <= g.u_moteur.sh[55];
    end
endmodule


// =============================================================================
//  Sommets
// =============================================================================
module tb_gtri;                         // listes aléatoires de TRI_2D
    wire        d0;
    wire [31:0] e0;
    gtri_card #(.VIDEO_720P(1), .SIM_PETIT(1), .SEQ(0), .NOM("gtri")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_gtri : 21 listes aleatoires (dont une cible de 320 de large) de TRI_2D + SET_STATE (normaux, minuscules, allonges, hors ecran, voisins, extremes, D = 0, dos) = gfx_model.py mot pour mot (couleur et Z), GFX_REJ, GFX_PIX ; reste de la SDRAM intact");
        else         $display("ECHEC tb_gtri : %0d erreurs", e0);
        $finish;
    end
    initial begin #900_000_000; $display("ECHEC tb_gtri : delai de simulation depasse"); $finish; end
endmodule

module tb_gtri_rej;                     // un cas par règle de rejet
    wire        d0;
    wire [31:0] e0;
    gtri_card #(.VIDEO_720P(1), .SIM_PETIT(1), .SEQ(1), .NOM("rej")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_gtri_rej : un cas par rejet (D = 0 : points confondus, alignes, extremes ; face arriere) et par non-rejet (hors cible, boite vide, cible vide, D < 0 sans elimination, D = +-1) ; GFX_REJ exact, rien d'ecrit par un rejete, la commande suivante s'execute");
        else         $display("ECHEC tb_gtri_rej : %0d erreurs", e0);
        $finish;
    end
    initial begin #900_000_000; $display("ECHEC tb_gtri_rej : delai de simulation depasse"); $finish; end
endmodule

module tb_gtri_maille;                  // voisins sans trou ni doublon
    wire        d0;
    wire [31:0] e0;
    gtri_card #(.VIDEO_720P(1), .SIM_PETIT(1), .SEQ(2), .NOM("maille")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_gtri_maille : 29 maillages (carres coupes en 2, rectangles de 305 px de large, eventails, grilles ; deux sens de rotation) : ordre direct = ordre inverse (aucun doublon), aucun trou, rien hors du polygone, = modele");
        else         $display("ECHEC tb_gtri_maille : %0d erreurs", e0);
        $finish;
    end
    initial begin #900_000_000; $display("ECHEC tb_gtri_maille : delai de simulation depasse"); $finish; end
endmodule

module tb_gtri_z;                       // Z, test strict, SET_STATE, Gouraud
    wire        d0;
    wire [31:0] e0;
    gtri_card #(.VIDEO_720P(1), .SIM_PETIT(1), .SEQ(3), .NOM("z")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_gtri_z : le Z le plus proche gagne quel que soit l'ordre (2 a 4 ordres), test strict, Z efface a 0 / 0xFFFE / 0xFFFF, ecriture Z sans test, test sans ecriture, Gouraud = modele");
        else         $display("ECHEC tb_gtri_z : %0d erreurs", e0);
        $finish;
    end
    initial begin #900_000_000; $display("ECHEC tb_gtri_z : delai de simulation depasse"); $finish; end
endmodule

module tb_gtri720;                      // 720p réel, clk_core 74,25 MHz
    wire        d0;
    wire [31:0] e0;
    gtri_card #(.VIDEO_720P(1), .SIM_PETIT(0), .SEQ(4), .NOM("720p")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_gtri720 : image 1280x720 x1 exacte pendant que le moteur dessine des centaines de triangles avec Z et que le CPU martele la fenetre 0xE000 (latence < 768 cycles, GFX_STAT[11] = 0, resultat du moteur exact)");
        else         $display("ECHEC tb_gtri720 : %0d erreurs", e0);
        $finish;
    end
    initial begin #4_000_000_000; $display("ECHEC tb_gtri720 : delai de simulation depasse"); $finish; end
endmodule

module tb_gtri54;                       // 720p réel, clk_core 54 MHz (repli du section 4.2)
    wire        d0;
    wire [31:0] e0;
    gtri_card #(.VIDEO_720P(1), .SIM_PETIT(0), .SEQ(4), .TCORE(18.5185185), .CORE_HZ(54_000_000), .NOM("720p 54 MHz")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_gtri54 : comme tb_gtri720 avec clk_core = 54 MHz (latence de la fenetre < 768 cycles, lignes a l'heure, resultat du moteur exact)");
        else         $display("ECHEC tb_gtri54 : %0d erreurs", e0);
        $finish;
    end
    initial begin #4_000_000_000; $display("ECHEC tb_gtri54 : delai de simulation depasse"); $finish; end
endmodule
