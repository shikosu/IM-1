// =============================================================================
//  IM-1 — bancs du MOTEUR 2D et de la FIFO de commandes de la carte graphique (rapport 16, étape 5)
// =============================================================================
//  Écrits par le vérificateur À PARTIR DU RAPPORT 16 (§4.3 resets, §6.2 registres et valeurs de reset, §7 formats, §8.4 double
//  tampon, §9 arbitre, §10.1 contrôle de flux, §10.2 commandes, §10.3 longueurs 3D, §12.2 ports, §14 étape 5) et des bancs de
//  l'étape 4 (tb_gimg.v : pont + cœur + modèle de puce ; ce fichier en reprend le début), SANS lire gfx/moteur_gfx.v ni la logique
//  de gfx/gfx_ref.v avant d'avoir fini de l'écrire. Résultat attendu : outils/gfx_model.py (Moteur) via gfx/verif/gen_2d.py.
//
//    tb_g2d       SIM_PETIT. 50 listes de commandes (écrites à la main : une par commande et par cas limite ; aléatoires ;
//                 tirées par gfx_model.liste_aleatoire) poussées PAR LE BUS dans GFX_CMD avec contrôle de flux par GFX_FREE (§10.1).
//                 À la fin (GFX_STAT[1] = 0 et [2] = 1) : la zone de SDRAM du modèle de puce = attendu mot pour mot, GFX_CERR,
//                 GFX_PIX, DISP_BASE (SWAP), GFX_LOST = 0, GFX_ERR = 0 ; tout le reste de la SDRAM est intact.
//    tb_g2dfifo   FIFO de commandes : GFX_FREE = 1 024 au repos, débordement voulu (GFX_LOST, GFX_STAT[10] collant, remis à 0 par la
//                 lecture de GFX_LOST), compte exact de GFX_FREE, GFX_STAT[1] / [2], reset du bus pendant une commande longue.
//    tb_g2dswap   SWAP et WAIT_VBL : instant de la première écriture SDRAM suivante, GFX_STAT[3], image affichée (change seulement
//                 au blanking), dessin en double tampon sans déchirure.
//    tb_g2d720    720p réel, image ×1 affichée pendant que le moteur dessine (CLEAR plein, FILL_RECT, BLIT, LINE) et que le CPU
//                 martèle la fenêtre 0xE000 (dont des lectures derrière 16 écritures en attente) : valeurs, latence, lignes.
//    tb_g2d54     le même avec clk_core = 54 MHz (repli du §4.2).
//
//  HYPOTHÈSES (le rapport ne les écrit pas ; voir aussi l'en-tête de gfx/verif/gen_2d.py) :
//   E1  décision de l'étape 5 : codes 3D 0x10-0x14 sautés avec leur longueur du §10.3 (13, 13, 6, 5, 2 mots), sans effet ni GFX_CERR ;
//       tout autre code inconnu : en-tête seul sauté, GFX_CERR + 1.
//   E2  SWAP écrit DISP_BASE_H/L comme une écriture directe : relues tout de suite, GFX_STAT[3] = 1 jusqu'au blanking (p[0] = 0 aussi).
//   E3  WAIT_VBL attend le début du PROCHAIN blanking : si le moteur l'exécute dans le blanking, il attend le suivant.
//   E4  un reset du bus annule un SWAP en attente : DISP_BASE reste 0, GFX_STAT[3] = 0 ; la FIFO est vidée, le moteur arrêté.
//   E5  un reset du bus remet GFX_LOST, GFX_CERR, GFX_PIX et GFX_STAT[10] à 0 et KEY à 0 ; les surfaces ne sont pas définies par le
//       rapport au reset : chaque liste commence par SET_TARGET.
//   E6  GFX_PIX = (mots de pixels écrits depuis le reset) / 256 en entier (voir gen_2d.py G1).
//   E7  GFX_STAT[1] = 1 dès qu'une commande est en cours ou que la FIFO n'est pas vide : on exige donc que jamais ([1] = 0 et [2] = 0)
//       dans la même lecture, et ([1] = 0 et [2] = 1) à la fin.
//
//  Lancement : voir gfx/verif/LISEZMOI.md. Compiler avec tb_gvid.v (il fournit gvid_chk) :
//    python3 gfx/verif/gen_2d.py
//    iverilog -g2005 -DIM1_SIM -s tb_g2d -o build/verif/tb_g2d tb_g2d.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v \
//             gfx/gfx_ref.v gfx/moteur_gfx.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v && vvp -n build/verif/tb_g2d
// =============================================================================
`timescale 1ns/1ps

`ifndef GIMG_FONT
`define GIMG_FONT "font_ref.hex"
`endif
`ifndef GIMG_STAT3
`define GIMG_STAT3 1
`endif
`ifndef G2D_CONT
`define G2D_CONT 0
`endif
`ifndef G2D_NPOLL
`define G2D_NPOLL 8000
`endif

module g2d_card #(
    parameter VIDEO_720P = 1,
    parameter SIM_PETIT  = 1,
    parameter SEQ        = 0,             // 0 : tb_g2d ; 1 : tb_g2dfifo ; 2 : tb_g2dswap ; 3 : tb_g2d720 / tb_g2d54
    parameter real TPIX  = 13.4761,       // période de clk_pix de la carte graphique (ns) : 0,06 % plus lente que clk_core à 74,25 MHz
    parameter real TCORE = 13.4680135,    // période de clk_core : 74,25 MHz ; 18,5185 = 54 MHz
    parameter integer CORE_HZ = 74_250_000,
    parameter NOM        = "petit"
) (
    output reg        done,
    output reg [31:0] errs
);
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
    real TL;                                                         // durée d'une ligne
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

    // ---------------- la puce SDRAM (fils « de carte » : 1 / 1 / 1 ns, comme h0 de tb_gsdram) ----------------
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
               .POL(POL), .TMDS(0), .CAP(1), .NOM({NOM, " dbg"})) cd (
        .clk(clk_pg), .de(dbg_de), .hs(dbg_hs), .vs(dbg_vs), .rgb(dbg_rgb), .q(30'd0), .cap_req(cap_n), .cap_done());
    gvid_chk #(.HACT(HACT), .HTOT(HTOT), .HS0(HS0), .HS1(HS1), .VACT(VACT), .VTOT(VTOT), .VS0(VS0), .VS1(VS1),
               .POL(POL), .TMDS(1), .CAP(1), .NOM({NOM, " TMDS"})) ct (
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
    task rdchk(input [15:0] a, input [15:0] exp, input [15:0] mask, input [8*48-1:0] what);
        begin
            acc(0, a, 16'h0000, rd);
            if ((rd & mask) !== (exp & mask) || rfail !== 1'b0) begin
                errs = errs + 1;
                if (errs <= 14) $display("  [%0s] ERREUR %0s : lu %h (rfail %b), attendu %h (masque %h, t = %0t)", NOM, what, rd, rfail, exp, mask, $time);
            end
        end
    endtask
    localparam [15:0] A_ID = 16'hF0A0, A_STAT = 16'hF0A1, A_ERR = 16'hF0A7, A_WIN = 16'hF0A8, A_DISP = 16'hF0A9,
                      A_BASEH = 16'hF0AA, A_BASEL = 16'hF0AB, A_W = 16'hF0AC, A_H = 16'hF0AD,
                      A_CCTL = 16'hF011, A_VMODE = 16'hF012;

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
    task wait_capt;
        integer t;
        begin
            t = 0;
            while (!cd.capt && t < 4 * VTOT) begin #(TL / 2.0); t = t + 1; end
            if (!cd.capt) fail("capture jamais commencee");
        end
    endtask

    // ---------------- mémoire de référence (A16) et modèle de la puce ----------------
    //  Mémoire de référence : 2 M mots, adresse repliée (A16 modulo 0x200000). Un cas n'utilise qu'une image de moins de 1 M
    //  mots (ou, pour tb_gdbuf, trois images qui ne se recouvrent pas une fois repliées) : le repli ne mélange rien.
    reg [15:0] rmem [0:2097151];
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
    integer seed;
    task fill(input [21:0] base, input integer n);   // image pseudo-aléatoire, préchargée directement dans la puce
        integer i; reg [15:0] v;
        begin
            for (i = 0; i < n; i = i + 1) begin v = $random(seed); rput(base + i, v); chip_put(base + i, v); end
        end
    endtask
    reg [15:0] cur_win;
    task fill_win(input [21:0] base, input integer n);   // image écrite par le CPU, par la fenêtre 0xE000 (§5.3)
        integer i; reg [15:0] v; reg [21:0] a; reg [9:0] bk;
        begin
            cur_win = 16'hFFFF;
            for (i = 0; i < n; i = i + 1) begin
                v = $random(seed); a = base + i; rput(a, v);
                if (cur_win !== {6'd0, a[21:12]}) begin wr(A_WIN, {6'd0, a[21:12]}); cur_win = {6'd0, a[21:12]}; end
                wr(16'hE000 + a[11:0], v);
            end
            acc(0, A_ID, 0, rd);                      // les écritures postées sont passées
        end
    endtask
    task check_win(input [21:0] base, input integer n);  // la puce contient bien ce que le CPU a écrit
        integer i, nb;
        begin
            nb = 0;
            for (i = 0; i < n; i = i + 1) if (peek16(base + i) !== rget(base + i)) nb = nb + 1;
            if (nb) begin errs = errs + 1; $display("  [%0s] ERREUR fenetre : %0d mot(s) de la puce != image ecrite par le CPU", NOM, nb); end
        end
    endtask

    // ---------------- modèle de l'image (§7.2, §8.2) ----------------
    reg [15:0] vram  [0:3071];
    reg [7:0]  font  [0:4095];
    initial $readmemh(`GIMG_FONT, font);
    function [23:0] cga(input [3:0] c);              // palette CGA de la carte CPU (rapport 04 §5)
        case (c)
            4'h0: cga = 24'h000000;  4'h1: cga = 24'h0000AA;  4'h2: cga = 24'h00AA00;  4'h3: cga = 24'h00AAAA;
            4'h4: cga = 24'hAA0000;  4'h5: cga = 24'hAA00AA;  4'h6: cga = 24'hAA5500;  4'h7: cga = 24'hAAAAAA;
            4'h8: cga = 24'h555555;  4'h9: cga = 24'h5555FF;  4'hA: cga = 24'h55FF55;  4'hB: cga = 24'h55FFFF;
            4'hC: cga = 24'hFF5555;  4'hD: cga = 24'hFF55FF;  4'hE: cga = 24'hFFFF55;  default: cga = 24'hFFFFFF;
        endcase
    endfunction
    function [23:0] rgb565(input [15:0] v);          // §7.2 : R8 = {R5, R5[4:2]}, V8 = {V6, V6[5:4]}, B8 = {B5, B5[4:2]}
        rgb565 = {v[15:11], v[15:13], v[10:5], v[10:9], v[4:0], v[4:2]};
    endfunction
    function [23:0] mire(input integer x, input integer y);          // §8.3
        if (x == 0 || x == HACT - 1 || y == 0 || y == VACT - 1) mire = 24'hFFFFFF;
        else case (x / (HACT / 8))
            0: mire = 24'hFFFFFF;  1: mire = 24'hFFFF00;  2: mire = 24'h00FFFF;  3: mire = 24'h00FF00;
            4: mire = 24'hFF00FF;  5: mire = 24'hFF0000;  6: mire = 24'h0000FF;  default: mire = 24'h000000;
        endcase
    endfunction
    localparam TW = VIDEO_720P ? 16 : 8;             // largeur et hauteur d'une case de texte (§8.2)
    localparam TH = VIDEO_720P ? 24 : 16;
    function integer tidx(input integer x, input integer y);
        tidx = (y / TH) * 80 + (x / TW);
    endfunction
    function tlit(input integer x, input integer y); // pixel allumé du texte hérité (glyphe), sans curseur
        integer idx, c, k, r1, r2; reg [7:0] ch;
        begin
            idx = tidx(x, y);
            if (VIDEO_720P) begin c = (x % 16) / 2; k = y % 24; r1 = (2 * k) / 3; r2 = (2 * k + 1) / 3; end
            else begin c = x % 8; r1 = y % 16; r2 = r1; end
            if (idx >= 2400) tlit = 1'b0;
            else begin
                ch = vram[idx][7:0];
                tlit = font[{ch, r1[3:0]}][7 - c] | font[{ch, r2[3:0]}][7 - c];
            end
        end
    endfunction
    // la configuration d'affichage attendue
    reg [21:0] c_base = 0; integer c_w = 0, c_h = 0, c_x2 = 0, c_txt = 0;
    task setc(input [21:0] base, input integer w, input integer h, input integer x2, input integer txt);
        begin c_base = base; c_w = w; c_h = h; c_x2 = x2; c_txt = txt; end
    endtask
    function [23:0] expx(input integer x, input integer y);      // pixel attendu : image F16 (+ texte par-dessus)
        integer sx, iw, ih, x0, y0, ix, iy, idx; reg [23:0] p;
        begin
            sx = c_x2 ? 2 : 1; iw = c_w * sx; ih = c_h * sx; x0 = (HACT - iw) / 2; y0 = (VACT - ih) / 2;
            if (x >= x0 && x < x0 + iw && y >= y0 && y < y0 + ih) begin
                ix = (x - x0) / sx; iy = (y - y0) / sx;
                p = rgb565(rget(c_base + iy * c_w + ix));
            end else p = 24'h000000;
            if (c_txt && tlit(x, y)) begin idx = tidx(x, y); p = cga(vram[idx][11:8]); end
            expx = p;
        end
    endfunction
    function [23:0] expt(input integer x, input integer y);      // texte hérité seul (GFX_DISP = 0) : encre ou fond de la case
        integer idx;
        begin idx = tidx(x, y); expt = tlit(x, y) ? cga(vram[idx][11:8]) : cga(vram[idx][15:12]); end
    endfunction

    // compare l'image capturée (dbg et TMDS) à : 0 = l'image configurée (setc), 1 = la mire, 2 = le texte hérité (sauf case 0)
    integer nb_d, nb_t, nb_x;
    task cmp_img(input integer quoi, input [8*72-1:0] what);
        integer i, x, y; reg [23:0] e, a, b;
        begin
            nb_d = 0; nb_t = 0; nb_x = 0;
            for (i = 0; i < NPIX; i = i + 1) begin
                x = i % HACT; y = i / HACT;
                case (quoi)
                    0: e = expx(x, y);
                    1: e = mire(x, y);
                    default: e = (x < TW && y < TH) ? cd.img[i] : expt(x, y);
                endcase
                a = cd.img[i]; b = ct.img[i];
                if (^e === 1'bx) nb_x = nb_x + 1;
                if (a !== e) begin
                    nb_d = nb_d + 1;
                    if (nb_d <= 3) $display("    [%0s] %0s : pixel (%0d, %0d) dbg_rgb = %h, attendu %h", NOM, what, x, y, a, e);
                end
                if (b !== e) begin
                    nb_t = nb_t + 1;
                    if (nb_t <= 3 && nb_d == 0) $display("    [%0s] %0s : pixel (%0d, %0d) TMDS = %h, attendu %h", NOM, what, x, y, b, e);
                end
            end
            if (nb_x) begin errs = errs + 1; $display("  [%0s] ERREUR %0s : %0d pixels X dans l'image de reference", NOM, what, nb_x); end
            if (nb_d || nb_t) begin
                errs = errs + 1;
                $display("  [%0s] ERREUR %0s : %0d pixels faux sur dbg_rgb, %0d sur le TMDS (sur %0d)", NOM, what, nb_d, nb_t, NPIX);
            end else
                $display("  [%0s] %0s : %0d pixels exacts (dbg_rgb et TMDS)", NOM, what, NPIX);
            if (errs != 0) abandon;
        end
    endtask
    // compare l'image capturée à celle de la configuration précédente ou suivante, sans interrompre le banc (retour 0/1)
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

    //  Avant la première image F16, la VRAM miroir peut contenir des X : les erreurs vues pendant ces trames sont ignorées.
    //  Après le premier blanking qui suit l'écriture de GFX_DISP = 1, on remet à zéro les compteurs d'erreurs des contrôleurs.
    reg warm = 0;
    task after_vbs;
        begin
            wait_vbs(1);
            if (!warm) begin warm = 1; cd.nerr = 0; ct.nerr = 0; ct.nenc = 0; end
        end
    endtask
    // ---------------- registres d'affichage (§6.2) ----------------
    //  écrits au MILIEU d'une trame (H1) : prennent effet au prochain blanking ; relus tout de suite (domaine du cœur)
    task regs_ecrire(input [21:0] base, input integer w, input integer h, input integer x2, input integer txt);
        begin
            wr(A_BASEH, {10'd0, base[21:16]}); wr(A_BASEL, base[15:0]);
            wr(A_W, w); wr(A_H, h); wr(A_DISP, 16'h0001 | (x2 ? 16'h0004 : 16'h0000) | (txt ? 16'h0008 : 16'h0000));
        end
    endtask
    task regs_relire(input [21:0] base, input integer w, input integer h, input integer x2, input integer txt);
        begin
            rdchk(A_BASEH, {10'd0, base[21:16]}, 16'h003F, "DISP_BASE_H relu");
            rdchk(A_BASEL, {base[15:1], 1'b0}, 16'hFFFF, "DISP_BASE_L relu (bit 0 = 0)");
            rdchk(A_W, w, 16'hFFFF, "DISP_W relu");
            rdchk(A_H, h, 16'hFFFF, "DISP_H relu");
            rdchk(A_DISP, 16'h0001 | (x2 ? 16'h0004 : 16'h0000) | (txt ? 16'h0008 : 16'h0000), 16'h000F, "GFX_DISP relu");
        end
    endtask
    // affiche une configuration : écrit les registres au milieu d'une trame, attend le blanking, capture la trame suivante
    task show(input [21:0] base, input integer w, input integer h, input integer x2, input integer txt, input [8*72-1:0] what);
        begin
            setc(base, w, h, x2, txt);
            wait_line(VACT / 2);
            regs_ecrire(base, w, h, x2, txt);
            regs_relire(base, w, h, x2, txt);
            if (cd.v >= VACT - 2 || cd.v < 2) fail("ecriture des registres trop lente pour le test (fin d'image)");
            after_vbs;
            capture;
            cmp_img(0, what);
        end
    endtask

    // ---------------- le texte hérité : VRAM miroir pseudo-aléatoire (§5.4) ----------------
    task vram_remplir(input integer n);
        integer i; reg [15:0] v;
        begin
            for (i = 0; i < n; i = i + 1) begin
                v = $random(seed);
                v[7:0] = 8'h21 + ({$random(seed)} % 94);                 // caractères imprimables (glyphes pleins de traits)
                vram[i] = v; wr(16'h8000 + i, v);
            end
            acc(0, A_ID, 0, rd);
        end
    endtask

    // ---------------- le martelage de la fenêtre 0xE000 (tb_gimg720) ----------------
    reg [21:0] hp_a [0:127]; reg [15:0] hp_v [0:127]; reg hp_k [0:127];
    integer hp_n, hp_cur, h_lat_max, h_lat_sum, h_lat_n, h_nw, h_nr, h_bad, h_rf, h_iso_max, h_iso_n, l0_max;
    reg [15:0] h_v;
    task hp_init;
        integer j; reg [15:0] r, r2;
        begin
            hp_n = 0; hp_cur = -1; h_iso_max = 0; h_iso_n = 0; h_lat_max = 0; h_lat_sum = 0; h_lat_n = 0; h_nw = 0; h_nr = 0; h_bad = 0; h_rf = 0;
            for (j = 0; j < 128; j = j + 1) begin
                r = $random(seed); r2 = $random(seed);
                // zone de travail A16 0x100000-0x1FFFFF (hors de l'image) : la moitié des adresses dans 4 banques de la fenêtre
                hp_a[j] = (j < 64) ? {2'b01, 6'd0, r[1:0], r2[11:0] ^ (j[0] ? 12'h200 : 12'h000)}      // 4 banques de la fenêtre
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
    //  lecture ISOLÉE : la FIFO des écritures postées est vide (100 cycles de bus de silence), donc la latence mesurée est celle de la
    //  liaison (L0, mesurée au repos avant l'affichage) plus l'attente de la SDRAM. Rapport 16 §22.2 : « au pire ≈ 540 cycles de
    //  clk_core quand le balayage et le moteur travailleront » = 180 cycles de bus. Le moteur n'existe pas encore ; avec le seul
    //  balayage le pire cas est deux rafales de 256 mots (la fenêtre n'est prioritaire qu'à partir de la 2e : « une seule fois »,
    //  §22.2) = 2 x 262 + 9 = 533 cycles de clk_core = 178 de bus, plus la gigue de la liaison. LIMITE : 195 (= 180 + 15). Sans la
    //  règle « la fenêtre passe avant la rafale suivante » elle attendrait toute la ligne (≈ 665 cycles = 222 de bus).
    task hp_riso(input integer p);
        begin
            repeat (100) @(negedge clk);
            hp_r(p);
            h_iso_n = h_iso_n + 1;
            if (stall_cycles > h_iso_max) h_iso_max = stall_cycles;
        end
    endtask
    task l0_mesure;                                   // latence d'une lecture isolée de la fenêtre, balayage sans image (pas d'accès SDRAM)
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
    // capture d'une image complète pendant que le CPU martèle la fenêtre
    task capture_martele;
        integer t;
        begin
            cap_start; t = 0;
            while ((cd.cap_done != cap_n || ct.cap_done != cap_n) && t < 20000) begin hp_op; t = t + 1; end
            cap_wait;
        end
    endtask
    task hp_bilan;
        begin
            if (h_bad) begin errs = errs + 1; $display("  [%0s] ERREUR fenetre : %0d lectures fausses sur %0d (pendant le balayage)", NOM, h_bad, h_nr); end
            if (h_rf)  begin errs = errs + 1; $display("  [%0s] ERREUR fenetre : rfail = 1 apres %0d lectures", NOM, h_rf); end
            if (h_lat_max >= 768) begin errs = errs + 1; $display("  [%0s] ERREUR latence maximale d'une lecture de la fenetre : %0d cycles du bus (>= 768)", NOM, h_lat_max); end
            if (h_nr < 100) begin errs = errs + 1; $display("  [%0s] ERREUR le CPU n'a fait que %0d lectures de la fenetre", NOM, h_nr); end
            if (stat[1]) begin errs = errs + 1; $display("  [%0s] ERREUR le pont a signale un delai depasse (stat[1])", NOM); end
            if (h_iso_n < 100) begin errs = errs + 1; $display("  [%0s] ERREUR seulement %0d lectures isolees", NOM, h_iso_n); end
            if (h_iso_max > l0_max + 195) begin
                errs = errs + 1;
                $display("  [%0s] ERREUR attente de la fenetre derriere le balayage : %0d cycles de bus au pire (liaison seule %0d) : plus de 195 cycles de bus (540 de clk_core = 180, rapport 16 section 22.2, + 15 de gigue)", NOM, h_iso_max - l0_max, l0_max);
            end
            $display("  [%0s] fenetre martelee pendant l'affichage : %0d ecritures, %0d lectures justes, latence maximale %0d cycles du bus (moyenne %0d, limite 767) ; lectures isolees : %0d, au pire %0d cycles dont %0d de liaison (L0) = attente SDRAM %0d (limite 195)",
                     NOM, h_nw, h_nr - h_bad, h_lat_max, h_lat_n ? h_lat_sum / h_lat_n : 0, h_iso_n, h_iso_max, l0_max, h_iso_max - l0_max);
            rdchk(A_ERR, 16'h0000, 16'hFFFF, "GFX_ERR (aucune transaction abandonnee)");
            if (errs != 0) abandon;
        end
    endtask

    // ---------------- GFX_STAT[3] (H4) ----------------
    integer n_s3 = 0;
    task stat3(input integer attendu, input [8*60-1:0] what);
        reg [15:0] s;
        begin
            acc(0, A_STAT, 0, s);
            if (s[3] !== (attendu ? 1'b1 : 1'b0)) begin
                if (`GIMG_STAT3) begin
                    errs = errs + 1;
                    $display("  [%0s] ERREUR (hypothese H4) GFX_STAT[3] = %b %0s (attendu %0d, t = %0t)", NOM, s[3], what, attendu, $time);
                end else $display("  [%0s] INFO (hypothese H4) GFX_STAT[3] = %b %0s (attendu %0d)", NOM, s[3], what, attendu);
            end else n_s3 = n_s3 + 1;
        end
    endtask


    // ======================================================================
    //  ÉTAPE 5 : registres, outils communs
    // ======================================================================
    localparam [15:0] A_FREE = 16'hF0A2, A_CMD = 16'hF0A3, A_PIX = 16'hF0B1, A_CERR = 16'hF0B2, A_LOST = 16'hF0B3;
    localparam [21:0] BA = 22'h012468, BB = 22'h0A3F10;

    reg [15:0] zini [0:655359];
    reg [15:0] zexp [0:655359];
    reg [16:0] cmdbuf [0:16383];                    // bit 16 : attendre le moteur au repos avant ce mot (gen_2d.py)
    reg [31:0] meta [0:512];
    reg        zmark [0:2097151];                   // mots de 32 bits de la puce touchés par une zone préchargée
    integer    n_inv = 0, n_fc0 = 0, n_free_rd = 0;
    reg [15:0] rv, fr16;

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

    task expect16(input [15:0] a, input [15:0] exp, input [8*60-1:0] what);       // lecture + comparaison, message sans masque
        begin
            acc(0, a, 16'h0000, rv);
            if (rv !== exp || rfail !== 1'b0) begin
                errs = errs + 1;
                $display("  [%0s] ERREUR %0s : lu %h (rfail %b), attendu %h (t = %0t)", NOM, what, rv, rfail, exp, $time);
            end
        end
    endtask

    // ---- zones de la SDRAM (préchargement direct dans le tableau du modèle de puce) ----
    task zmark_set(input [21:0] a);
        reg [20:0] ix;
        begin ix = {a[10:9], a[21:11], a[8:1]}; zmark[ix] = 1'b1; end
    endtask
    task preload(input [21:0] base, input integer n);
        integer i;
        begin
            for (i = 0; i < n; i = i + 1) begin chip_put(base + i, zini[i]); zmark_set(base + i); end
        end
    endtask
    integer z_bad;
    task check_zone(input [21:0] base, input integer n, input integer k);
        integer i; reg [15:0] g;
        begin
            z_bad = 0;
            for (i = 0; i < n; i = i + 1) begin
                g = peek16(base + i);
                if (g !== zexp[i]) begin
                    z_bad = z_bad + 1;
                    if (z_bad <= 4) $display("    [%0s] cas %0d : A16 %h (zone + %0d) : lu %h, attendu %h", NOM, k, base + i, i, g, zexp[i]);
                end
            end
            if (z_bad) begin errs = errs + 1; $display("  [%0s] ERREUR cas %0d : %0d mots faux de la SDRAM sur %0d", NOM, k, z_bad, n); end
        end
    endtask
    task chk_fill(input [21:0] base, input integer n, input [15:0] v, input [8*50-1:0] what);
        integer i, bad;
        begin
            bad = 0;
            for (i = 0; i < n; i = i + 1) if (peek16(base + i) !== v) bad = bad + 1;
            if (bad) begin errs = errs + 1; $display("  [%0s] ERREUR %0s : %0d mots != %h sur %0d", NOM, what, bad, v, n); end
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

    // ---- pousser des commandes ----
    integer cb_n;
    task cb(input [15:0] w); begin cmdbuf[cb_n] = {1'b0, w}; cb_n = cb_n + 1; end endtask
    task cb_target(input [15:0] p, input [21:0] base, input [15:0] w, input [15:0] h);
        begin cb(16'h0100 | p); cb({10'd0, base[21:16]}); cb(base[15:0]); cb(w); cb(h); end
    endtask
    task cb_clear(input [15:0] p, input [15:0] c, input [15:0] z); begin cb(16'h0200 | p); cb(c); cb(z); end endtask
    task cb_fill(input [15:0] x, input [15:0] y, input [15:0] w, input [15:0] h, input [15:0] c);
        begin cb(16'h0300); cb(x); cb(y); cb(w); cb(h); cb(c); end
    endtask
    task cb_blit(input [15:0] p, input [15:0] sx, input [15:0] sy, input [15:0] w, input [15:0] h, input [15:0] dx, input [15:0] dy);
        begin cb(16'h0500 | p); cb(sx); cb(sy); cb(w); cb(h); cb(dx); cb(dy); end
    endtask
    task cb_swap(input [15:0] p, input [21:0] base); begin cb(16'h0700 | p); cb({10'd0, base[21:16]}); cb(base[15:0]); end endtask
    task cb_nops(input integer n); integer j; begin for (j = 0; j < n; j = j + 1) cb(j & 255); end endtask

    task push_words(input integer n);                 // SANS contrôle de flux (pour provoquer un débordement ou pousser peu de mots)
        integer j;
        begin for (j = 0; j < n; j = j + 1) wr(A_CMD, cmdbuf[j][15:0]); end
    endtask
    task push_list(input integer n);                  // AVEC contrôle de flux (§10.1) : GFX_FREE, puis au plus ce nombre de mots
        integer pos, mm, kk, fr;
        begin
            pos = 0;
            while (pos < n) begin
                if (cmdbuf[pos][16]) wait_idle(`G2D_NPOLL);
                acc(0, A_FREE, 0, fr16);
                n_free_rd = n_free_rd + 1;
                fr = fr16;
                if (fr > 1024) begin fail("GFX_FREE > 1024"); fr = 0; end
                if (fr == 0) begin n_fc0 = n_fc0 + 1; repeat (40) @(negedge clk); end
                else begin
                    mm = fr; if (mm > n - pos) mm = n - pos;
                    if (mm > 256) mm = 256;
                    for (kk = 1; kk < mm; kk = kk + 1) if (cmdbuf[pos + kk][16] && mm > kk) mm = kk;
                    for (kk = 0; kk < mm; kk = kk + 1) wr(A_CMD, cmdbuf[pos + kk][15:0]);
                    pos = pos + mm;
                end
            end
        end
    endtask

    // ======================================================================
    //  tb_g2d : listes de commandes comparées au modèle
    // ======================================================================
    reg [8*64-1:0] fn;
    integer kc, ncases, zn_c, nc_c;
    reg [21:0] zb_c;
    task run_case(input integer k);
        integer mb; reg [31:0] ecerr, epix, esw, ebase; reg [15:0] s;
        begin
            mb = 1 + 8 * k;
            zb_c = meta[mb]; zn_c = meta[mb + 1]; nc_c = meta[mb + 2]; ecerr = meta[mb + 3]; epix = meta[mb + 4];
            esw = meta[mb + 5]; ebase = meta[mb + 6];
            $sformat(fn, "build/verif/g2d_%0d.cmd.hex", k); $readmemh(fn, cmdbuf, 0, nc_c - 1);
            $sformat(fn, "build/verif/g2d_%0d.ini.hex", k); $readmemh(fn, zini, 0, zn_c - 1);
            $sformat(fn, "build/verif/g2d_%0d.exp.hex", k); $readmemh(fn, zexp, 0, zn_c - 1);
            $display("  [%0s] %0t cas %0d : zone A16 %h + %0d mots, %0d mots de commande, GFX_CERR %0d, GFX_PIX %0d%0s", NOM, $time, k, zb_c, zn_c, nc_c, ecerr, epix,
                     esw ? ", SWAP" : "");
            bus_reset;
            preload(zb_c, zn_c);
            expect16(A_FREE, 16'd1024, "GFX_FREE au repos");
            rd_stat(s);
            if (s[1] !== 1'b0 || s[2] !== 1'b1 || s[10] !== 1'b0) fail("GFX_STAT au repos : [1] = 0, [2] = 1, [10] = 0 attendus");
            push_list(nc_c);
            wait_idle(`G2D_NPOLL);
            check_zone(zb_c, zn_c, k);
            expect16(A_CERR, ecerr[15:0], "GFX_CERR");
            expect16(A_CERR, 16'h0000, "GFX_CERR relu (remis a 0 par la lecture)");
            expect16(A_PIX, epix[15:0], "GFX_PIX");
            expect16(A_PIX, 16'h0000, "GFX_PIX relu (remis a 0 par la lecture)");
            expect16(A_LOST, 16'h0000, "GFX_LOST (aucun mot perdu avec le controle de flux)");
            expect16(A_ERR, 16'h0000, "GFX_ERR");
            expect16(A_FREE, 16'd1024, "GFX_FREE a la fin");
            rd_stat(s);
            if (s[10] !== 1'b0) fail("GFX_STAT[10] = 1 sans mot perdu");
            if (esw) begin
                expect16(A_BASEH, {10'd0, ebase[21:16]}, "DISP_BASE_H apres SWAP");
                expect16(A_BASEL, {ebase[15:1], 1'b0}, "DISP_BASE_L apres SWAP");
            end
            if (errs != 0 && !`G2D_CONT) begin $display("  [%0s] le cas %0d echoue (voir g2d_cases.txt)", NOM, k); abandon; end
        end
    endtask

    // ======================================================================
    //  tb_g2dfifo
    // ======================================================================
    localparam [21:0] FT = 22'h080000, FK = 22'h0C0000;
    integer fP, fS, fL, fexp, fm, fn2, ft; reg [15:0] fs1, fs2; integer nw0, nw1, nw2, nw_start;
    task fifo_tests;
        begin
            // ---- F0 : valeurs au repos ----
            bus_reset;
            expect16(A_ID, 16'h6F01, "GFX_ID");
            expect16(A_FREE, 16'd1024, "F0 GFX_FREE = 1024 au repos");
            rd_stat(fs1);
            if (fs1[0] !== 1'b1 || fs1[1] !== 1'b0 || fs1[2] !== 1'b1 || fs1[10] !== 1'b0) fail("F0 GFX_STAT au repos : [0] = 1, [1] = 0, [2] = 1, [10] = 0 attendus");
            expect16(A_LOST, 0, "F0 GFX_LOST"); expect16(A_CERR, 0, "F0 GFX_CERR"); expect16(A_PIX, 0, "F0 GFX_PIX"); expect16(A_ERR, 0, "F0 GFX_ERR");
            // ---- F1 : pas de perte quand le moteur suit (2 000 NOP) ----
            cb_n = 0; cb_nops(2000); push_words(cb_n);
            wait_idle(`G2D_NPOLL);
            expect16(A_LOST, 0, "F1 GFX_LOST apres 2000 NOP (le moteur vide la FIFO plus vite que le bus ne la remplit)");
            rd_stat(fs1); if (fs1[10] !== 1'b0) fail("F1 GFX_STAT[10] = 1 sans mot perdu");
            expect16(A_CERR, 0, "F1 GFX_CERR (des NOP ne sont pas des commandes inconnues)");
            $display("  [%0s] F0-F1 : valeurs au repos, 2000 NOP sans perte", NOM);
            if (errs != 0) abandon;
            // ---- F2 : moteur retenu (CLEAR 512x512 + 3 WAIT_VBL), 1 154 NOP derriere : debordement ----
            bus_reset;
            cb_n = 0; cb_target(0, FT, 512, 512); cb_clear(1, 16'h2222, 0); cb(16'h0800); cb(16'h0800); cb(16'h0800);
            fS = cb_n; cb_nops(1154); fP = cb_n;
            push_words(fP);
            rd_stat(fs1);
            if (fs1[10] !== 1'b1) fail("F2 GFX_STAT[10] devrait etre 1 (mot perdu)");
            if (fs1[1] !== 1'b1 || fs1[2] !== 1'b0) fail("F2 moteur retenu, FIFO pleine : GFX_STAT[1] = 1 et [2] = 0 attendus");
            expect16(A_FREE, 16'd0, "F2 GFX_FREE = 0 (FIFO pleine)");
            rd_stat(fs2);
            if (fs2[10] !== 1'b1) fail("F2 GFX_STAT[10] doit rester a 1 (collant) tant que GFX_LOST n'est pas lu");
            acc(0, A_LOST, 0, rv); fL = rv;
            $display("  [%0s] F2 : %0d mots envoyes dont %0d de commande de retenue ; GFX_LOST = %0d (attendu entre %0d et %0d)", NOM, fP, fS, fL, fP - 1024 - fS, fP - 1024);
            if (fL < fP - 1024 - fS || fL > fP - 1024) begin
                errs = errs + 1;
                $display("  [%0s] ERREUR F2 GFX_LOST = %0d : la FIFO ne contient pas 1024 mots (attendu %0d a %0d)", NOM, fL, fP - 1024 - fS, fP - 1024);
            end
            rd_stat(fs1); if (fs1[10] !== 1'b0) fail("F2 GFX_STAT[10] doit revenir a 0 apres la lecture de GFX_LOST");
            expect16(A_LOST, 0, "F2 GFX_LOST relu (remis a 0)");
            wait_idle(12000);
            expect16(A_FREE, 16'd1024, "F2 GFX_FREE a la fin");
            expect16(A_CERR, 0, "F2 GFX_CERR (la FIFO ne contenait que des commandes entieres puis des NOP)");
            expect16(A_PIX, 16'd1024, "F2 GFX_PIX (512 x 512 / 256)");
            chk_fill(FT, 512 * 512, 16'h2222, "F2 CLEAR 512x512 execute");
            expect16(A_LOST, 0, "F2 GFX_LOST apres le vidage");
            if (errs != 0) abandon;
            // ---- F3 : GFX_FREE exact, [1] / [2] pendant un CLEAR (moteur occupe, FIFO vide) ----
            bus_reset;
            cb_n = 0; cb_target(0, FT, 512, 512); cb_clear(1, 16'h3333, 0); push_words(cb_n);
            fn2 = 0; fexp = 0;
            while (fexp != 1024 && fn2 < 300) begin acc(0, A_FREE, 0, fr16); fexp = fr16; fn2 = fn2 + 1; end
            if (fexp != 1024) fail("F3 GFX_FREE ne revient jamais a 1024 (le moteur ne prend pas les commandes)");
            rd_stat(fs1);
            if (fs1[1] !== 1'b1 || fs1[2] !== 1'b1) fail("F3 moteur occupe par le CLEAR, FIFO vide : GFX_STAT[1] = 1 et [2] = 1 attendus");
            fexp = 1024; fn2 = 0;
            while (fexp > 0 && fn2 < 40) begin
                fm = (fexp > 97) ? 97 : fexp;
                cb_n = 0; cb_nops(fm); push_words(cb_n);
                acc(0, A_FREE, 0, fr16);
                fexp = fexp - fm;
                if (fr16 !== fexp[15:0]) begin
                    errs = errs + 1; $display("  [%0s] ERREUR F3 GFX_FREE = %0d apres %0d mots poses, attendu %0d", NOM, fr16, fm, fexp);
                    fexp = fr16;
                end
                rd_stat(fs2);
                if (fs2[1] !== 1'b1 || fs2[2] !== 1'b0) fail("F3 FIFO non vide, moteur retenu : GFX_STAT[1] = 1 et [2] = 0 attendus");
                fn2 = fn2 + 1;
            end
            expect16(A_LOST, 0, "F3 GFX_LOST apres exactement GFX_FREE mots");
            cb_n = 0; cb_nops(3); push_words(3);                          // 3 mots de trop
            rd_stat(fs1); if (fs1[10] !== 1'b1) fail("F3 GFX_STAT[10] = 1 attendu apres 3 mots perdus");
            expect16(A_LOST, 3, "F3 GFX_LOST = 3");
            rd_stat(fs1); if (fs1[10] !== 1'b0) fail("F3 GFX_STAT[10] = 0 attendu apres la lecture de GFX_LOST");
            wait_idle(12000);
            expect16(A_FREE, 16'd1024, "F3 GFX_FREE a la fin");
            chk_fill(FT, 512 * 512, 16'h3333, "F3 CLEAR 512x512 execute");
            expect16(A_CERR, 0, "F3 GFX_CERR"); expect16(A_PIX, 16'd1024, "F3 GFX_PIX");
            $display("  [%0s] F2-F3 : debordement, GFX_LOST, GFX_STAT[10] collant, GFX_FREE exact", NOM);
            if (errs != 0) abandon;
            // ---- F4 : reset du bus pendant une commande longue ----
            for (fn2 = 0; fn2 < 16; fn2 = fn2 + 1) begin
                chip_put(FK + fn2, (fn2 & 1) ? 16'h1234 : 16'h0000); zmark_set(FK + fn2);   // source du test de KEY
                chip_put(FK + 16'h1000 + fn2, 16'h5555);                                     // destination
            end
            bus_reset;
            nw_start = m.n_wrw;
            cb_n = 0; cb_target(0, FT, 512, 512); cb(16'h0600); cb(16'h1234);               // SET_KEY 0x1234
            cb_clear(1, 16'hAAAA, 0); cb_fill(0, 500, 512, 8, 16'hBBBB); cb_swap(1, 22'h012468); cb_nops(300);
            push_words(cb_n);
            repeat (400) @(negedge clk);                                                    // ~16 us : le moteur est dans le CLEAR
            nw0 = m.n_wrw - nw_start;
            if (nw0 < 100) fail("F4 le CLEAR n'a presque rien ecrit apres 16 us (banc trop rapide pour le test)");
            @(negedge clk); rst_n = 0; repeat (30) @(negedge clk); rst_n = 1; wait_ready;
            nw1 = m.n_wrw - nw_start;
            #100_000;
            nw2 = m.n_wrw - nw_start;
            $display("  [%0s] F4 : %0d mots de 32 bits ecrits avant le reset, %0d juste apres, %0d 100 us plus tard", NOM, nw0, nw1, nw2);
            if (nw2 != nw1) begin errs = errs + 1; $display("  [%0s] ERREUR F4 le moteur ecrit encore apres le reset du bus (%0d mots)", NOM, nw2 - nw1); end
            rd_stat(fs1);
            if (fs1[1] !== 1'b0 || fs1[2] !== 1'b1 || fs1[3] !== 1'b0 || fs1[10] !== 1'b0) fail("F4 apres le reset : GFX_STAT [1] = 0, [2] = 1, [3] = 0, [10] = 0 attendus");
            expect16(A_FREE, 16'd1024, "F4 GFX_FREE apres le reset (FIFO videe)");
            expect16(A_LOST, 0, "F4 GFX_LOST"); expect16(A_CERR, 0, "F4 GFX_CERR"); expect16(A_PIX, 0, "F4 GFX_PIX (compteur remis a 0)");
            expect16(A_DISP, 0, "F4 GFX_DISP"); expect16(A_BASEH, 0, "F4 DISP_BASE_H (le SWAP en attente est annule)"); expect16(A_BASEL, 0, "F4 DISP_BASE_L");
            expect16(A_W, 16'd640, "F4 DISP_W"); expect16(A_H, VIDEO_720P ? 16'd360 : 16'd480, "F4 DISP_H"); expect16(A_WIN, 0, "F4 GWIN_BANK");
            if (peek16(FT) !== 16'hAAAA) begin errs = errs + 1; $display("  [%0s] ERREUR F4 la SDRAM a ete modifiee par le reset : mot 0 de la cible = %h (attendu AAAA, ecrit avant)", NOM, peek16(FT)); end
            if (peek16(FT + 22'd500 * 512 + 3) !== 16'h3333) begin errs = errs + 1; $display("  [%0s] ERREUR F4 la commande qui suivait le CLEAR a ete executee apres le reset (ligne 500 = %h, attendu 3333)", NOM, peek16(FT + 22'd500 * 512 + 3)); end
            // KEY remise a 0 : BLIT transparent, les pixels 0 de la source ne sont pas copies, les 0x1234 le sont
            cb_n = 0; cb_target(0, FK + 16'h1000, 16, 1); cb_target(2, FK, 16, 1); cb_blit(1, 0, 0, 16, 1, 0, 0); push_words(cb_n);
            wait_idle(`G2D_NPOLL);
            for (fn2 = 0; fn2 < 16; fn2 = fn2 + 1)
                if (peek16(FK + 16'h1000 + fn2) !== ((fn2 & 1) ? 16'h1234 : 16'h5555)) begin
                    errs = errs + 1; $display("  [%0s] ERREUR F4 KEY apres le reset : mot %0d = %h (KEY doit valoir 0 : attendu %h)", NOM, fn2, peek16(FK + 16'h1000 + fn2), (fn2 & 1) ? 16'h1234 : 16'h5555);
                end
            expect16(A_PIX, 0, "F4 GFX_PIX apres un BLIT de 8 pixels (8 / 256 = 0)");
            $display("  [%0s] F4 : reset du bus pendant un CLEAR : FIFO videe, moteur arrete, registres de reset, SDRAM conservee, KEY = 0", NOM);
        end
    endtask

    // ======================================================================
    //  tb_g2dswap
    // ======================================================================
    localparam [21:0] ZD = 22'h1C0000;
    reg w_arm = 0; realtime t_fw = 0, t_fwv = 0, t_p0 = 0, t_p1 = 0; integer n_fw = 0;
    always @(m.n_wrw) if (w_arm) begin w_arm = 0; t_fw = $realtime; t_fwv = cd.t_vbs; n_fw = n_fw + 1; end
    task probe_push(input integer n);
        begin w_arm = 0; n_fw = 0; w_arm = 1; t_p0 = $realtime; push_words(n); t_p1 = $realtime; end
    endtask
    // mode 0 : le moteur a attendu un blanking commence APRES la commande ; mode 1 : il n'a attendu aucun blanking
    task probe_eval(input integer mode, input [8*56-1:0] what);
        begin
            if (n_fw == 0) begin errs = errs + 1; $display("  [%0s] ERREUR %0s : aucune ecriture SDRAM du moteur", NOM, what); end
            else if (mode == 0) begin
                $display("  [%0s] %0s : 1re ecriture %0t apres le debut du blanking, %0t apres la fin de l'envoi", NOM, what, (t_fw - t_fwv), (t_fw - t_p1));
                if (!(t_fwv > t_p1)) begin errs = errs + 1; $display("  [%0s] ERREUR %0s : le moteur a ecrit AVANT le blanking qui suit la commande (dernier blanking %0t, fin de l'envoi %0t)", NOM, what, t_fwv, t_p1); end
                else if (t_fw - t_fwv > 100000.0) begin errs = errs + 1; $display("  [%0s] ERREUR %0s : le moteur repart trop tard apres le blanking (%0t)", NOM, what, t_fw - t_fwv); end
            end else begin
                $display("  [%0s] %0s : 1re ecriture %0t apres la fin de l'envoi (sans attente)", NOM, what, (t_fw - t_p1));
                if (t_fw - t_p1 > 20000.0 || t_fwv > t_p0) begin errs = errs + 1; $display("  [%0s] ERREUR %0s : le moteur a attendu alors qu'il ne devait pas", NOM, what); end
            end
        end
    endtask

    integer drx [0:17], dry [0:17], drw [0:17], drh [0:17]; reg [15:0] drc [0:17]; reg [15:0] dcol [1:6];
    function [15:0] dpx(input integer k, input integer x, input integer y);
        integer r, ix; reg [15:0] p;
        begin
            p = dcol[k];
            for (r = 0; r < 3; r = r + 1) begin
                ix = (k - 1) * 3 + r;
                if (x >= drx[ix] && x < drx[ix] + drw[ix] && y >= dry[ix] && y < dry[ix] + drh[ix]) p = drc[ix];
            end
            dpx = p;
        end
    endfunction
    integer mf_bad;
    task match_frame(input integer id);
        integer i, x, y; reg [23:0] e;
        begin
            mf_bad = 0;
            for (i = 0; i < NPIX; i = i + 1) begin
                x = i % HACT; y = i / HACT;
                e = (id == 0) ? expx(x, y) : rgb565(dpx(id, x, y));
                if (cd.img[i] !== e || ct.img[i] !== e) mf_bad = mf_bad + 1;
            end
        end
    endtask
    integer sk, sidx, sfr, sstab, sfin, sb0, sb1; reg [21:0] sx_base; reg [15:0] ss;
    task swap_tests;
        begin
            fill(BA, 14400); fill(BB, 14400);
            show(BA, 160, 90, 0, 0, "S0 image A affichee");
            // ---- S1 : SWAP p[0] = 1 : le moteur n'execute rien d'autre avant le blanking ----
            cb_n = 0; cb_target(0, ZD, 64, 32); cb_swap(1, BB); cb_fill(0, 0, 64, 32, 16'hC001);
            wait_line(VACT / 2);
            probe_push(cb_n);
            expect16(A_BASEH, {10'd0, BB[21:16]}, "S1 DISP_BASE_H relu tout de suite");
            expect16(A_BASEL, BB[15:0], "S1 DISP_BASE_L relu tout de suite");
            stat3(1, "S1 SWAP en attente");
            rd_stat(ss); if (ss[1] !== 1'b1) fail("S1 GFX_STAT[1] = 1 attendu pendant l'attente du SWAP (commande en cours)");
            wait_idle(`G2D_NPOLL);
            probe_eval(0, "S1 SWAP p0 = 1 puis FILL_RECT");
            stat3(0, "S1 apres le blanking");
            if (peek16(ZD) !== 16'hC001 || peek16(ZD + 22'd63 + 22'd31 * 64) !== 16'hC001) fail("S1 le FILL_RECT apres le SWAP n'a pas ete execute");
            if (errs != 0) abandon;
            // ---- S2 : SWAP p[0] = 0 : pas d'attente ----
            cb_n = 0; cb_target(0, ZD, 64, 32); cb_swap(0, BA); cb_fill(0, 0, 64, 32, 16'hC002);
            wait_line(VACT / 2);
            probe_push(cb_n);
            stat3(1, "S2 SWAP p0 = 0 : GFX_STAT[3] = 1 jusqu'au blanking (decision E2)");
            expect16(A_BASEL, BA[15:0], "S2 DISP_BASE_L relu tout de suite");
            wait_idle(`G2D_NPOLL);
            probe_eval(1, "S2 SWAP p0 = 0 puis FILL_RECT");
            wait_vbs(1); wait_line(2);
            stat3(0, "S2 apres le blanking");
            if (errs != 0) abandon;
            // ---- S3 : WAIT_VBL ----
            cb_n = 0; cb_target(0, ZD, 64, 32); cb(16'h0800); cb_fill(0, 0, 64, 32, 16'hC003);
            wait_line(VACT / 2);
            probe_push(cb_n); wait_idle(`G2D_NPOLL);
            probe_eval(0, "S3 WAIT_VBL au milieu de la trame");
            cb_n = 0; cb_target(0, ZD, 64, 32); cb(16'h0800); cb_fill(0, 0, 64, 32, 16'hC004);
            wait_line(VACT + 4);                                       // en plein blanking : « le prochain » est celui de la trame suivante (E3)
            probe_push(cb_n); wait_idle(`G2D_NPOLL);
            probe_eval(0, "S3 WAIT_VBL pendant le blanking : le suivant");
            if (peek16(ZD + 22'd5) !== 16'hC004) fail("S3 FILL_RECT apres WAIT_VBL non execute");
            if (errs != 0) abandon;
            // ---- S4 : l'image affichee change seulement au blanking ----
            show(BA, 160, 90, 0, 0, "S4 image A de nouveau affichee");
            setc(BA, 160, 90, 0, 0);
            cap_start; wait_capt; wait_line(VACT / 2);
            cb_n = 0; cb_swap(1, BB); push_words(cb_n);
            cap_wait; cmp_img(0, "S4a trame pendant le SWAP : A entiere");
            setc(BB, 160, 90, 0, 0); capture; cmp_img(0, "S4b trame suivante : B entiere");
            cap_start; wait_capt; wait_line(VACT / 2);
            cb_n = 0; cb_swap(0, BA); push_words(cb_n);
            setc(BB, 160, 90, 0, 0);
            cap_wait; cmp_img(0, "S4c SWAP p0 = 0 : la trame en cours reste B");
            setc(BA, 160, 90, 0, 0); capture; cmp_img(0, "S4d trame suivante : A entiere");
            // ---- S5 : dessin en double tampon, jamais d'image tronquee ----
            for (sk = 1; sk <= 6; sk = sk + 1) begin
                dcol[sk] = $random(seed);
                for (sidx = 0; sidx < 3; sidx = sidx + 1) begin
                    drx[(sk - 1) * 3 + sidx] = ({$random(seed)} % 200) - 30;
                    dry[(sk - 1) * 3 + sidx] = ({$random(seed)} % 110) - 15;
                    drw[(sk - 1) * 3 + sidx] = 5 + {$random(seed)} % 90;
                    drh[(sk - 1) * 3 + sidx] = 5 + {$random(seed)} % 50;
                    drc[(sk - 1) * 3 + sidx] = $random(seed);
                end
            end
            cb_n = 0;
            for (sk = 1; sk <= 6; sk = sk + 1) begin
                sx_base = (sk % 2) ? BB : BA;
                cb_target(0, sx_base, 160, 90); cb_clear(1, dcol[sk], 0);
                for (sidx = 0; sidx < 3; sidx = sidx + 1)
                    cb_fill(drx[(sk - 1) * 3 + sidx], dry[(sk - 1) * 3 + sidx], drw[(sk - 1) * 3 + sidx], drh[(sk - 1) * 3 + sidx], drc[(sk - 1) * 3 + sidx]);
                cb_swap(1, sx_base);
            end
            setc(BA, 160, 90, 0, 0);
            cap_start; wait_capt;
            push_words(cb_n);
            cap_wait;
            sidx = 0; sfr = 0; sstab = 0; sfin = 0;
            while (!sfin) begin
                match_frame(sidx); sb0 = mf_bad;
                if (sb0 != 0 && sidx < 6) begin
                    match_frame(sidx + 1); sb1 = mf_bad;
                    if (sb1 == 0) sidx = sidx + 1;
                    else begin
                        errs = errs + 1;
                        $display("  [%0s] ERREUR S5 trame %0d : ni le dessin %0d (%0d pixels faux) ni le suivant (%0d pixels faux) : image tronquee ou melangee", NOM, sfr, sidx, sb0, sb1);
                        abandon;
                    end
                end else if (sb0 != 0) begin
                    errs = errs + 1; $display("  [%0s] ERREUR S5 trame %0d : le dernier dessin change (%0d pixels faux)", NOM, sfr, sb0); abandon;
                end
                sfr = sfr + 1;
                if (sidx == 6) sstab = sstab + 1;
                if (sstab >= 3 || sfr >= 20) sfin = 1; else capture;
            end
            if (sidx != 6) begin errs = errs + 1; $display("  [%0s] ERREUR S5 : seulement %0d dessins affiches sur 6 en %0d trames", NOM, sidx, sfr); end
            else $display("  [%0s] S5 : 6 dessins affiches dans l'ordre en %0d trames, aucune image tronquee (dbg et TMDS)", NOM, sfr);
            expect16(A_BASEH, {10'd0, BA[21:16]}, "S5 DISP_BASE_H final"); expect16(A_BASEL, BA[15:0], "S5 DISP_BASE_L final");
            wait_idle(`G2D_NPOLL);
            if (errs != 0) abandon;
            // ---- S6 : reset du bus pendant l'attente d'un SWAP ----
            fill(BB, 14400);                                          // B a ete redessinee par S5 : la reference est refaite
            show(BB, 160, 90, 0, 0, "S6 image B affichee");
            cb_n = 0; cb_target(0, ZD, 64, 32); cb_swap(1, BA); cb_fill(0, 0, 64, 32, 16'hC006);
            wait_line(VACT / 2);
            push_words(cb_n);
            repeat (200) @(negedge clk);
            @(negedge clk); rst_n = 0; repeat (30) @(negedge clk); rst_n = 1; wait_ready;
            wait_vbs(3);
            rd_stat(ss);
            if (ss[3] !== 1'b0 || ss[1] !== 1'b0 || ss[2] !== 1'b1) fail("S6 apres le reset : GFX_STAT [3] = 0, [1] = 0, [2] = 1 attendus");
            expect16(A_BASEH, 0, "S6 DISP_BASE_H (SWAP annule par le reset, E4)"); expect16(A_BASEL, 0, "S6 DISP_BASE_L");
            if (peek16(ZD) === 16'hC006) fail("S6 le FILL_RECT qui suivait le SWAP a ete execute apres le reset");
            $display("  [%0s] S6 : reset du bus pendant l'attente d'un SWAP : annule", NOM);
        end
    endtask

    // ======================================================================
    //  tb_g2d720 / tb_g2d54 : moteur + balayage 720p + fenetre martelee
    // ======================================================================
    integer pos720, n720, h_bur_max, h_bur_n, nfr720, f720; reg [15:0] sv;
    reg [31:0] meta720 [0:7];
    task hp_burst16;                                  // 16 ecritures de la fenetre en attente, puis une lecture derriere elles
        integer j, q, p0;
        begin
            q = {$random(seed)} % 64; p0 = 64 + {$random(seed)} % 64;
            for (j = 0; j < 16; j = j + 1) hp_w((j & 1) ? p0 : (64 + (q + j) % 64), $random(seed));
            hp_r(64 + (q + 3) % 64);
            h_bur_n = h_bur_n + 1;
            if (stall_cycles > h_bur_max) h_bur_max = stall_cycles;
        end
    endtask
    integer h_stn;
    task hp_storm;                                    // 64 ecritures de la fenetre a la suite, sans lecture : la FIFO du pont reste pleine
        integer j, p;
        begin
            p = {$random(seed)} % 64;
            for (j = 0; j < 64; j = j + 1) hp_w(p, $random(seed));
            h_stn = h_stn + 1;
        end
    endtask
    task eng_push;
        integer mm, kk;
        begin
            if (pos720 < n720) begin
                acc(0, A_FREE, 0, fr16);
                mm = fr16; if (mm > 48) mm = 48; if (mm > n720 - pos720) mm = n720 - pos720;
                for (kk = 0; kk < mm; kk = kk + 1) wr(A_CMD, cmdbuf[pos720 + kk][15:0]);
                pos720 = pos720 + mm;
            end
        end
    endtask
    task capture_martele2;
        integer t, q;
        begin
            cap_start; t = 0; q = 0;
            while ((cd.cap_done != cap_n || ct.cap_done != cap_n) && t < 60000) begin
                hp_op;
                if (q % 3 == 0) eng_push;
                if (q % 9 == 4) hp_burst16;
                if (q % 7 == 3) hp_storm;
                q = q + 1; t = t + 1;
            end
            cap_wait;
        end
    endtask
    task hp_bilan2;
        begin
            if (h_bad) begin errs = errs + 1; $display("  [%0s] ERREUR fenetre : %0d lectures fausses sur %0d (pendant le balayage et le moteur)", NOM, h_bad, h_nr); end
            if (h_rf)  begin errs = errs + 1; $display("  [%0s] ERREUR fenetre : rfail = 1 apres %0d lectures", NOM, h_rf); end
            if (h_lat_max >= 768) begin errs = errs + 1; $display("  [%0s] ERREUR latence maximale d'une lecture de la fenetre : %0d cycles du bus (>= 768)", NOM, h_lat_max); end
            if (h_nr < 100) begin errs = errs + 1; $display("  [%0s] ERREUR le CPU n'a fait que %0d lectures de la fenetre", NOM, h_nr); end
            if (stat[1]) begin errs = errs + 1; $display("  [%0s] ERREUR le pont a signale un delai depasse (stat[1])", NOM); end
            $display("  [%0s] fenetre martelee pendant le dessin du moteur et le balayage : %0d ecritures, %0d lectures justes ; LATENCE MAXIMALE %0d cycles du bus (moyenne %0d, limite 767) ; lectures isolees : %0d, au pire %0d cycles (dont %0d de liaison) ; lectures derriere 16 ecritures en attente : %0d, au pire %0d cycles ; %0d rafales de 64 ecritures",
                     NOM, h_nw, h_nr - h_bad, h_lat_max, h_lat_n ? h_lat_sum / h_lat_n : 0, h_iso_n, h_iso_max, l0_max, h_bur_n, h_bur_max, h_stn);
            expect16(A_ERR, 16'h0000, "GFX_ERR (aucune transaction abandonnee)");
            if (errs != 0) abandon;
        end
    endtask
    task big_tests;
        begin
            hp_init; h_bur_max = 0; h_bur_n = 0; h_stn = 0;
            l0_mesure;
            $readmemh("build/verif/g2d_720.meta.hex", meta720);
            zb_c = meta720[0]; zn_c = meta720[1]; n720 = meta720[2];
            $readmemh("build/verif/g2d_720.cmd.hex", cmdbuf, 0, n720 - 1);
            $readmemh("build/verif/g2d_720.ini.hex", zini, 0, zn_c - 1);
            $readmemh("build/verif/g2d_720.exp.hex", zexp, 0, zn_c - 1);
            preload(zb_c, zn_c);
            fill(22'h000A56, 1280 * 720);
            setc(22'h000A56, 1280, 720, 0, 0);
            wait_line(VACT / 2);
            regs_ecrire(22'h000A56, 1280, 720, 0, 0);
            regs_relire(22'h000A56, 1280, 720, 0, 0);
            after_vbs;
            pos720 = 0; nfr720 = 0; f720 = 0;
            while (!f720) begin
                capture_martele2;
                cmp_img(0, "1280x720 x1 pendant le dessin et le martelage");
                nfr720 = nfr720 + 1;
                if (pos720 >= n720) begin rd_stat(sv); if (sv[1] === 1'b0 && sv[2] === 1'b1) f720 = 1; end
                if (nfr720 >= 8) f720 = 1;
            end
            wait_idle(`G2D_NPOLL);
            $display("  [%0s] %0d images affichees pendant le travail du moteur (%0d mots de commande)", NOM, nfr720, n720);
            hp_bilan2;
            rd_stat(sv);
            if (sv[11] !== 1'b0) fail("GFX_STAT[11] = 1 : une ligne d'image est arrivee en retard");
            expect16(A_LOST, 0, "GFX_LOST");
            check_zone(zb_c, zn_c, 720);
            expect16(A_CERR, meta720[3][15:0], "GFX_CERR");
            expect16(A_PIX, meta720[4][15:0], "GFX_PIX");
            if (errs != 0) abandon;
        end
    endtask

    // ======================================================================
    //  scénarios
    // ======================================================================
    integer zi, kc1; reg single = 0;
    initial begin : main
        done = 0; errs = 0; seed = 4242 + SEQ * 77;
        #200 rst_loc_n = 1;
        bclk_en = 1;
        #400 @(negedge clk); rst_n = 1;
        wait_ready;
        expect16(A_ID, 16'h6F01, "GFX_ID");
        wr(A_CCTL, 16'h0000); wr(A_VMODE, 16'h0000);
        if (SEQ <= 1) vram_remplir(480);
        wait_selftest;
        if (SEQ <= 1) begin wait_lock; wait_vbs(2); cd.nerr = 0; ct.nerr = 0; ct.nenc = 0; end
        if (SEQ == 0) begin
            for (zi = 0; zi < 2097152; zi = zi + 1) zmark[zi] = 1'b0;
            for (zi = 0; zi < 64; zi = zi + 1) zmark[zi] = 1'b1;       // mots 0-63 : ecrits par l'auto-test (SELFTEST_WORDS = 64)
            $readmemh("build/verif/g2d_meta.hex", meta);
            ncases = meta[0];
            if ($value$plusargs("cas=%d", kc1)) begin run_case(kc1); ncases = 1; single = 1; end        // mise au point : un seul cas (+cas=k)
            else for (kc = 0; kc < ncases; kc = kc + 1) run_case(kc);
            $display("  [%0s] %0d cas ; GFX_FREE lu %0d fois, FIFO pleine vue %0d fois ; invariant [1]/[2] viole %0d fois", NOM, ncases, n_free_rd, n_fc0, n_inv);
            if (!single) check_outside;
        end
        if (SEQ == 1) fifo_tests;
        if (SEQ == 2) swap_tests;
        if (SEQ == 3) big_tests;
        bilan_chk;
        run = 0; done = 1;
    end
endmodule


// =============================================================================
//  Sommets
// =============================================================================
module tb_g2d;                          // listes de commandes comparees au modele
    wire        d0;
    wire [31:0] e0;
    g2d_card #(.VIDEO_720P(1), .SIM_PETIT(1), .SEQ(0), .NOM("g2d")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_g2d : listes de commandes 2D (une par commande, cas limites, aleatoires) = gfx_model.py mot pour mot dans la SDRAM, GFX_CERR, GFX_PIX, DISP_BASE ; reste de la SDRAM intact");
        else         $display("ECHEC tb_g2d : %0d erreurs", e0);
        $finish;
    end
    initial begin #600_000_000; $display("ECHEC tb_g2d : delai de simulation depasse"); $finish; end
endmodule

module tb_g2dfifo;                      // FIFO de commandes
    wire        d0;
    wire [31:0] e0;
    g2d_card #(.VIDEO_720P(1), .SIM_PETIT(1), .SEQ(1), .NOM("fifo")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_g2dfifo : GFX_FREE = 1024 au repos et exact, debordement -> GFX_LOST et GFX_STAT[10] collant, GFX_STAT[1]/[2], reset du bus pendant une commande longue");
        else         $display("ECHEC tb_g2dfifo : %0d erreurs", e0);
        $finish;
    end
    initial begin #600_000_000; $display("ECHEC tb_g2dfifo : delai de simulation depasse"); $finish; end
endmodule

module tb_g2dswap;                      // SWAP / WAIT_VBL
    wire        d0;
    wire [31:0] e0;
    g2d_card #(.VIDEO_720P(1), .SIM_PETIT(1), .SEQ(2), .NOM("swap")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_g2dswap : SWAP p0 = 1 retient le moteur jusqu'au blanking, p0 = 0 non, WAIT_VBL, GFX_STAT[3], image changee seulement au blanking, double tampon sans image tronquee, reset pendant un SWAP");
        else         $display("ECHEC tb_g2dswap : %0d erreurs", e0);
        $finish;
    end
    initial begin #600_000_000; $display("ECHEC tb_g2dswap : delai de simulation depasse"); $finish; end
endmodule

module tb_g2d720;                       // 720p reel, clk_core 74,25 MHz
    wire        d0;
    wire [31:0] e0;
    g2d_card #(.VIDEO_720P(1), .SIM_PETIT(0), .SEQ(3), .NOM("720p")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_g2d720 : image 1280x720 x1 exacte pendant que le moteur dessine et que le CPU martele la fenetre 0xE000 (latence < 768 cycles, GFX_STAT[11] = 0, resultat du moteur exact)");
        else         $display("ECHEC tb_g2d720 : %0d erreurs", e0);
        $finish;
    end
    initial begin #900_000_000; $display("ECHEC tb_g2d720 : delai de simulation depasse"); $finish; end
endmodule

module tb_g2d54;                        // 720p reel, clk_core 54 MHz (repli du section 4.2)
    wire        d0;
    wire [31:0] e0;
    g2d_card #(.VIDEO_720P(1), .SIM_PETIT(0), .SEQ(3), .TCORE(18.5185185), .CORE_HZ(54_000_000), .NOM("720p 54 MHz")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_g2d54 : comme tb_g2d720 avec clk_core = 54 MHz (latence de la fenetre < 768 cycles, lignes a l'heure)");
        else         $display("ECHEC tb_g2d54 : %0d erreurs", e0);
        $finish;
    end
    initial begin #900_000_000; $display("ECHEC tb_g2d54 : delai de simulation depasse"); $finish; end
endmodule
