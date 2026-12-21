// =============================================================================
//  IM-1 — bancs des MODES GRAPHIQUES HERITES de la carte graphique (rapport 16, etape 8)
// =============================================================================
//  Ecrits par le verificateur A PARTIR DU RAPPORT 16 (§5.3 adresses, §5.4 miroir, §5.5 GFX_MIRROR, §6.1 registres video, §6.2
//  GFX_STAT[7], §8.2 couches, §14 etape 8) et du modele logiciel outils/gfx_model.py, sans lire le RTL de la carte graphique.
//
//  Chaque banc = le CPU REEL (im1r_core, GFX_MASK = 0x0C00, GFX_MIRROR = 3'b111) + sa SDRAM (sdram/sdram_model.v) + la carte
//  graphique (im1gfx_core) + sa SDRAM (gfx/verif/sdram_rafale_model.v), reliees par le bus partage (fils avec retards, comme
//  tb_glink_sys). Le CPU execute gfx/verif/her_vm.asm + un script (gfx/verif/gen_her.py -> build/gher/prog_<tag>.hex) : il ecrit
//  la VRAM, les attributs, les registres video, BANK0/BANK1 et DEUX IMAGES 4 BITS par les fenetres 0xA000 / 0xC000 (banques 504-507).
//  Tout ce que la carte graphique sait est donc arrive par le MIROIR. Le CPU s'arrete a chaque cas (SYNC n : il ecrit n en RAM
//  0x0F40 et attend que le banc ecrive n en 0x0F41) ; le banc attend un blanking de la carte, capture une image complete
//  puis relache le CPU.
//
//    tb_gher480a  480p : texte + curseur, image 1 bit, couleur par case, mises a jour ponctuelles (miroir), palette programmable
//    tb_gher480b  480p : image 4 bits n0 et n1, priorite sur la couleur par case, palettes ; sequence GFX_STAT[7] sur un cas
//                 Image de la carte graphique (dbg_rgb) = image de la CARTE CPU (im1r_video : rgb / de_d2 / hs_d2 / vs_d2) = modele
//                 Python, pixel pour pixel, et TMDS decode (tb_gher480b) = dbg_rgb.
//    tb_gher720a / tb_gher720b : 720p, image = modele Python (outils/gfx_model.py : x3 centre 768x576 en (256, 72) ; image 4 bits x5).
//    tb_gherstat  carte en SIM_PETIT (balayage 160x90) : GFX_STAT[7] (1 au reset, 0 apres un changement de FB_SHOW, 1 au blanking
//                 suivant, +1 GFX_VFRAME ; deux ecritures de suite ; meme valeur ; reset du systeme) + le MIROIR : les ecritures de
//                 fenetre ne partent que pour les banques 504-507 (compteur GFX_CNT, contenu de la SDRAM de la carte : TOUTE la puce
//                 est comparee a un instantane, rien d'autre ne change), BANK0/BANK1, attributs, bords des zones, lectures LOCALES.
//    tb_gherabs   carte absente : meme programme (miroir), le CPU arrive au HALT vite, ne met jamais REQ_GFX a 1, lit ses valeurs.
//
//  Hypotheses (non ecrites dans le rapport) : dbg_rgb = {R, V, B} aligne sur dbg_de (comme tb_gvid.v) ; la valeur de GFX_STAT lue
//  par le CPU vient apres toutes les ecritures postees (le pont les vide d'abord, §5.2).
//
//  Compiler : voir gfx/run_gfx_tests.sh (tb_gvid.v fournit gvid_chk). Python d'abord : python3 gfx/verif/gen_her.py
//  Le programme du CPU : -DGHER_PROG=\"build/gher/prog_<tag>.hex\"
// =============================================================================
`timescale 1ns/1ps

// puce SDRAM absente (carte graphique absente) : de quoi garder les references hierarchiques g_gfx.m.* valides
module gher_nochip;
    reg [31:0] mem [0:0];
    integer errors = 0;
endmodule

module gher_sys #(
    parameter SEQ         = 0,                 // 0 : 480a ; 1 : 480b ; 2 : 720a ; 3 : 720b ; 4 : stat / miroir ; 5 : carte absente
    parameter TAG         = "a480",
    parameter NCASE       = 7,
    parameter STATCASE    = 0,                 // numero du cas dont FB_SHOW change par la sequence GFX_STAT[7] (0 : aucun)
    parameter P720        = 0,
    parameter SIM_PETIT   = 0,
    parameter GFX_PRESENT = 1,
    parameter TMDS_ON     = 0,
    parameter real TPIX   = 39.70,             // clk_pix de la carte graphique (ns) : 0,04 % plus lente que celle du CPU
    parameter NOM         = "480p"
) (
    output reg        done,
    output reg [31:0] errs
);
    localparam HACT = SIM_PETIT ? 160 : P720 ? 1280 : 640;
    localparam HTOT = SIM_PETIT ? 200 : P720 ? 1650 : 800;
    localparam HS0  = SIM_PETIT ? 170 : P720 ? 1390 : 656;
    localparam HS1  = SIM_PETIT ? 179 : P720 ? 1429 : 751;
    localparam VACT = SIM_PETIT ? 90  : P720 ? 720  : 480;
    localparam VTOT = SIM_PETIT ? 100 : P720 ? 750  : 525;
    localparam VS0  = SIM_PETIT ? 93  : P720 ? 725  : 490;
    localparam VS1  = SIM_PETIT ? 94  : P720 ? 729  : 491;
    localparam POL  = (SIM_PETIT || P720) ? 1 : 0;
    localparam NPIX = HACT * VACT;
    localparam REF  = (SEQ <= 1);              // carte CPU en reference (480p)
    localparam DISP = (SEQ <= 3);              // bancs d'image
    localparam real D = 4.0;                   // retard des fils du bus (ns)

    // ---------------- horloges ----------------
    reg run = 1;
    reg clk = 0, clk_core = 0, clk_pg = 0;
    always #(39.6825397 / 2.0) if (run) clk = ~clk;                 // clk_pix de la carte CPU (25,2 MHz)
    initial begin #0.37; forever #(13.4680135 / 2.0) if (run) clk_core = ~clk_core; end
    initial begin #1.11; forever #(TPIX / 2.0) if (run) clk_pg = ~clk_pg; end
    real TL;
    initial TL = HTOT * TPIX;
    integer nreq = 0;

    // ---------------- carte CPU ----------------
    reg         rst_n = 0, rst_loc_n = 0;
    wire        bus_req_gfx, bus_we, bus_ad_oe, halted;
    wire [7:0]  bus_ad_o;
    wire        ack_cpu, rdy_n_cpu;
    tri1 [7:0]  bus_cpu;
    wire [9:0]  qr, qg, qb;
    wire        s_cke, s_cs_n, s_ras_n, s_cas_n, s_we_n;
    wire [10:0] s_addr;
    wire [1:0]  s_ba;
    wire [3:0]  s_dqm;
    wire [31:0] dq, dq_o;
    wire        dq_oe;
    assign dq = dq_oe ? dq_o : 32'bz;
    wire        s_clk = ~clk;
    em638325_model #(.FAULT_EN(0), .FAULT_IDX(21'd0), .FAULT_MASK(32'd0)) chip (
        .clk(s_clk), .cke(s_cke), .cs_n(s_cs_n), .ras_n(s_ras_n), .cas_n(s_cas_n), .we_n(s_we_n),
        .dqm(s_dqm), .ba(s_ba), .a(s_addr), .dq(dq));
    im1r_core #(.MONITOR_HEX(`GHER_PROG), .FONT_HEX("font_ref.hex"), .SDRAM_RD_EXTRA(0),
                .GFX_MASK(16'h0C00), .GFX_MIRROR(3'b111), .GFX_WIN(0)) dut (
        .clk_pix(clk), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(1'b0), .rst_usb_n(1'b0),
        .btn_s2(1'b0), .leds(), .uart_tx(), .uart_rx(1'b1),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb),
        .i2s_bclk(), .i2s_ws(), .i2s_din(), .pa_en(),
        .sd_cke(s_cke), .sd_cs_n(s_cs_n), .sd_ras_n(s_ras_n), .sd_cas_n(s_cas_n), .sd_we_n(s_we_n),
        .sd_addr(s_addr), .sd_ba(s_ba), .sd_dqm(s_dqm), .sd_dq_i(dq), .sd_dq_o(dq_o), .sd_dq_oe(dq_oe),
        .bus_req_es(), .bus_we(bus_we), .bus_ad_o(bus_ad_o), .bus_ad_oe(bus_ad_oe), .bus_ad_i(bus_cpu),
        .bus_ack_es(1'b0), .bus_rdy_n_es(1'b1),
        .bus_req_gfx(bus_req_gfx), .bus_ack_gfx(ack_cpu), .bus_rdy_n_gfx(rdy_n_cpu),
        .halted(halted));
    wire [7:0] cpu_drv = bus_ad_oe ? bus_ad_o : 8'hzz;
    assign bus_cpu = cpu_drv;

    // ---------------- carte graphique + SDRAM ----------------
    wire [9:0]  tmds_r, tmds_g, tmds_b;
    wire [23:0] dbg_rgb;
    wire        dbg_de, dbg_hs, dbg_vs;
    generate if (GFX_PRESENT) begin : g_gfx
        wire bus_clk = ~clk;
        wire g_clk, g_rst_n, g_req, g_we;
        assign #(3.0) g_clk   = bus_clk;
        assign #(D)   g_rst_n = rst_n;
        assign #(D)   g_req   = bus_req_gfx;
        assign #(D)   g_we    = bus_we;
        wire [7:0] cpu_drv_at_g;
        assign #(D) cpu_drv_at_g = cpu_drv;
        tri1 [7:0] bus_g;
        assign bus_g = cpu_drv_at_g;
        wire [7:0] g_ad_o; wire g_ad_oe, g_ack, g_rdy_n;
        wire [7:0] g_drv = g_ad_oe ? g_ad_o : 8'hzz;
        assign bus_g = g_drv;
        wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n, sd_dq_oe;
        wire [10:0] sd_addr;
        wire [1:0]  sd_ba;
        wire [3:0]  sd_dqm;
        wire [31:0] sd_dq_o;
        reg  [31:0] sd_dq_i = 32'hz;
        im1gfx_core #(.VIDEO_720P(P720), .SIM_PETIT(SIM_PETIT), .CORE_HZ(74_250_000), .FONT_HEX("font_ref.hex"),
                      .SDCAL_INIT(3'b100), .SELFTEST_WORDS(64)) g (
            .bus_clk(g_clk), .bus_rst_n(g_rst_n), .bus_req(g_req), .bus_we(g_we),
            .bus_ad_i(bus_g), .bus_ad_o(g_ad_o), .bus_ad_oe(g_ad_oe), .bus_ack(g_ack), .bus_rdy_n(g_rdy_n),
            .clk_core(clk_core), .clk_pix(clk_pg), .rst_loc_n(rst_loc_n),
            .pll_vid_lock(1'b1), .pll_core_lock(1'b1),
            .tmds_r(tmds_r), .tmds_g(tmds_g), .tmds_b(tmds_b),
            .dbg_rgb(dbg_rgb), .dbg_de(dbg_de), .dbg_hs(dbg_hs), .dbg_vs(dbg_vs),
            .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n),
            .sd_addr(sd_addr), .sd_ba(sd_ba), .sd_dqm(sd_dqm),
            .sd_dq_i(sd_dq_i), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .leds());
        wire [7:0] g_drv_at_cpu;
        assign #(D) g_drv_at_cpu = g_drv;
        assign bus_cpu = g_drv_at_cpu;
        assign #(D) ack_cpu   = g_ack;
        assign #(D) rdy_n_cpu = g_rdy_n;
        // la puce SDRAM de la carte graphique (fils « de carte » : 1 / 1 / 1 ns, comme tb_gimg)
        wire chip_clk;
        assign #(1.0) chip_clk = ~clk_core;
        reg        c_cke = 1, c_cs_n = 1, c_ras_n = 1, c_cas_n = 1, c_we_n = 1;
        reg [10:0] c_addr = 0; reg [1:0] c_ba = 0; reg [3:0] c_dqm = 4'hF; reg [31:0] c_dq_t = 32'hz;
        always @(sd_cke)   c_cke   <= #(1.0) sd_cke;
        always @(sd_cs_n)  c_cs_n  <= #(1.0) sd_cs_n;
        always @(sd_ras_n) c_ras_n <= #(1.0) sd_ras_n;
        always @(sd_cas_n) c_cas_n <= #(1.0) sd_cas_n;
        always @(sd_we_n)  c_we_n  <= #(1.0) sd_we_n;
        always @(sd_addr)  c_addr  <= #(1.0) sd_addr;
        always @(sd_ba)    c_ba    <= #(1.0) sd_ba;
        always @(sd_dqm)   c_dqm   <= #(1.0) sd_dqm;
        always @(sd_dq_oe or sd_dq_o) c_dq_t <= #(1.0) (sd_dq_oe ? sd_dq_o : 32'hz);
        tri [31:0] dq_chip;
        assign dq_chip = c_dq_t;
        always @(dq_chip) sd_dq_i <= #(1.0) dq_chip;
        em638325_rafale m (
            .clk(chip_clk), .cke(c_cke), .cs_n(c_cs_n), .ras_n(c_ras_n), .cas_n(c_cas_n), .we_n(c_we_n),
            .dqm(c_dqm), .ba(c_ba), .a(c_addr), .dq(dq_chip));
    end else begin : g_gfx
        assign ack_cpu   = 1'b0;                     // tirages du .cst de la carte CPU : ACK_GFX vers le bas, RDY_N_GFX vers le haut
        assign rdy_n_cpu = 1'b1;
        assign dbg_rgb = 24'd0; assign dbg_de = 1'b0; assign dbg_hs = 1'b0; assign dbg_vs = 1'b0;
        assign tmds_r = 10'd0; assign tmds_g = 10'd0; assign tmds_b = 10'd0;
        gher_nochip m ();
    end endgenerate

    // ---------------- controles video ----------------
    reg  [7:0] cap_n = 0, cap_r = 0;
    gvid_chk #(.HACT(HACT), .HTOT(HTOT), .HS0(HS0), .HS1(HS1), .VACT(VACT), .VTOT(VTOT), .VS0(VS0), .VS1(VS1),
               .POL(POL), .TMDS(0), .CAP(DISP), .NOM({NOM, " dbg"})) cd (
        .clk(clk_pg), .de(dbg_de), .hs(dbg_hs), .vs(dbg_vs), .rgb(dbg_rgb), .q(30'd0), .cap_req(cap_n), .cap_done());
    // TMDS_ON = 1 : le flux TMDS de la carte graphique est decode (norme DVI) ; sinon une copie du controle dbg (meme interface)
    gvid_chk #(.HACT(HACT), .HTOT(HTOT), .HS0(HS0), .HS1(HS1), .VACT(VACT), .VTOT(VTOT), .VS0(VS0), .VS1(VS1),
               .POL(POL), .TMDS(TMDS_ON), .CAP(DISP && TMDS_ON), .NOM({NOM, " TMDS"})) ct (
        .clk(TMDS_ON ? clk_pg : 1'b0), .de(dbg_de), .hs(dbg_hs), .vs(dbg_vs), .rgb(dbg_rgb), .q({tmds_r, tmds_g, tmds_b}), .cap_req(cap_n), .cap_done());
    // carte CPU : les 4 signaux qui entrent dans ses encodeurs TMDS (im1r_video : rgb, de_d2, hs_d2, vs_d2), synchros actives basses
    gvid_chk #(.HACT(640), .HTOT(800), .HS0(656), .HS1(751), .VACT(480), .VTOT(525), .VS0(490), .VS1(491),
               .POL(0), .TMDS(0), .CAP(REF), .NOM("carte CPU")) cr (
        .clk(clk), .de(dut.u_video.de_d2), .hs(dut.u_video.hs_d2), .vs(dut.u_video.vs_d2), .rgb(dut.u_video.rgb),
        .q(30'd0), .cap_req(cap_r), .cap_done());

    // ---------------- outils ----------------
    task fail(input [8*100-1:0] what);
        begin
            errs = errs + 1;
            if (errs <= 14) $display("  [%0s] ERREUR %0s (t = %0t)", NOM, what, $time);
        end
    endtask
    function [15:0] ram(input [15:0] a);
        ram = dut.u_ram.mem[a];
    endfunction
    task wait_sync(input [15:0] n);                  // le CPU est arrive au SYNC n (carte flushee)
        integer t;
        begin
            t = 0;
            while (ram(16'h0F40) !== n && t < 60_000_000 && !halted) begin @(negedge clk); t = t + 1; end
            if (ram(16'h0F40) !== n) begin
                fail("le CPU n'arrive pas au SYNC attendu");
                $display("      SYNC attendu %0d, vu %0d, halted = %b, t = %0t", n, ram(16'h0F40), halted, $time);
            end
        end
    endtask
    task ack(input [15:0] n);
        begin @(negedge clk); dut.u_ram.mem[16'h0F41] = n; end
    endtask
    task wait_lock;
        integer t;
        begin
            t = 0;
            while (!(cd.locked && (!TMDS_ON || ct.locked)) && t < 3 * VTOT) begin #(TL); t = t + 1; end
            if (!cd.locked || (TMDS_ON && !ct.locked)) fail("pas de balayage reconnaissable");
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
    task capture;
        integer t;
        begin
            cap_n = cap_n + 1; cap_r = cap_r + 1;
            t = 0;
            while ((cd.cap_done != cap_n || (TMDS_ON && ct.cap_done != cap_n) || (REF && cr.cap_done != cap_r)) && t < 4 * VTOT)
                begin #(TL); t = t + 1; end
            if (cd.cap_done != cap_n || (TMDS_ON && ct.cap_done != cap_n) || (REF && cr.cap_done != cap_r)) fail("capture : pas d'image complete");
        end
    endtask

    // ---------------- comparaison d'image ----------------
    reg [23:0] expd [0:(DISP ? NPIX : 1) - 1];
    reg [8*80-1:0] fname;
    integer nb_d, nb_t, nb_c, nb_x;
    task cmp_img(input integer ci, input [15:0] vmode, input [15:0] vcol);
        integer i; reg [23:0] e, a, b, c;
        begin
            $sformat(fname, "build/gher/exp_%0s_%0d.hex", TAG, ci);
            $readmemh(fname, expd);
            nb_d = 0; nb_t = 0; nb_c = 0; nb_x = 0;
            for (i = 0; i < NPIX; i = i + 1) begin
                e = expd[i]; a = cd.img[i]; b = TMDS_ON ? ct.img[i] : a;
                if (^e === 1'bx) nb_x = nb_x + 1;
                if (a !== e) begin
                    nb_d = nb_d + 1;
                    if (nb_d <= 3) $display("    [%0s] cas %0d : pixel (%0d, %0d) carte graphique = %h, modele = %h", NOM, ci, i % HACT, i / HACT, a, e);
                end
                if (b !== a) begin
                    nb_t = nb_t + 1;
                    if (nb_t <= 3) $display("    [%0s] cas %0d : pixel (%0d, %0d) TMDS decode = %h, dbg_rgb = %h", NOM, ci, i % HACT, i / HACT, b, a);
                end
                if (REF) begin
                    c = cr.img[i];
                    if (c !== a) begin
                        nb_c = nb_c + 1;
                        if (nb_c <= 3) $display("    [%0s] cas %0d : pixel (%0d, %0d) carte graphique = %h, CARTE CPU = %h", NOM, ci, i % HACT, i / HACT, a, c);
                    end
                end
            end
            if (nb_x) begin errs = errs + 1; $display("  [%0s] cas %0d : %0d pixels X dans le modele", NOM, ci, nb_x); end
            if (nb_d || nb_t || nb_c) begin
                errs = errs + 1;
                $display("  [%0s] ERREUR cas %0d (VID_MODE = %h, VID_COLORS = %h) : %0d pixels differents du modele, %0d du TMDS, %0d de la carte CPU (sur %0d)",
                         NOM, ci, vmode[3:0], vcol[7:0], nb_d, nb_t, nb_c, NPIX);
            end else
                $display("  [%0s] cas %0d (VID_MODE = %h, VID_COLORS = %h) : %0d pixels exacts (carte graphique = modele%0s%0s)",
                         NOM, ci, vmode[3:0], vcol[7:0], NPIX, REF ? " = carte CPU" : "", TMDS_ON ? ", TMDS decode" : "");
        end
    endtask
    reg [15:0] info [0:127];

    // ---------------- sequence GFX_STAT[7] : resultats du CPU en 0x0F20-0x0F25 ----------------
    //  kind 0 : changement de FB_SHOW : avant = 1, juste apres = 0, au bout = 1, GFX_VFRAME + 1 exactement
    //  kind 1 : meme valeur           : avant = 1, juste apres = 1
    //  kind 2 : deux ecritures de suite (1 puis 0) : apres = 1 (affichee = demandee)
    //  kind 3 : deux ecritures de suite (1 puis 1) : apres = 0
    integer nstat = 0;
    task chk_stat(input integer kind, input [8*40-1:0] what);
        reg [15:0] b4, vf0, aft, nn, vf1, fin;
        begin
            b4 = ram(16'h0F20); vf0 = ram(16'h0F21); aft = ram(16'h0F22); nn = ram(16'h0F23); vf1 = ram(16'h0F24); fin = ram(16'h0F25);
            nstat = nstat + 1;
            if (b4[0] !== 1'b1 || aft[0] !== 1'b1) fail("GFX_STAT[0] = 0");
            if (b4[7] !== 1'b1) begin errs = errs + 1; $display("  [%0s] ERREUR %0s : GFX_STAT[7] AVANT le changement = %b (attendu 1 : affichee = demandee), STAT = %h", NOM, what, b4[7], b4); end
            case (kind)
                0: begin
                    if (aft[7] !== 1'b0) begin errs = errs + 1; $display("  [%0s] ERREUR %0s : GFX_STAT[7] juste apres l'ecriture de FB_SHOW = %b (attendu 0), STAT = %h", NOM, what, aft[7], aft); end
                    if (fin[7] !== 1'b1) begin errs = errs + 1; $display("  [%0s] ERREUR %0s : GFX_STAT[7] ne remonte pas (STAT = %h apres %0d essais)", NOM, what, fin, nn); end
                    if (vf1 !== vf0 + 16'd1) begin errs = errs + 1; $display("  [%0s] ERREUR %0s : GFX_VFRAME %0d -> %0d (attendu +1 : STAT[7] remonte au PREMIER blanking)", NOM, what, vf0, vf1); end
                end
                1: if (aft[7] !== 1'b1) begin errs = errs + 1; $display("  [%0s] ERREUR %0s : FB_SHOW inchange, GFX_STAT[7] = %b (attendu 1)", NOM, what, aft[7]); end
                2: if (aft[7] !== 1'b1) begin errs = errs + 1; $display("  [%0s] ERREUR %0s : FB_SHOW 1 puis 0 de suite, GFX_STAT[7] = %b (attendu 1 : demandee 0 = affichee 0)", NOM, what, aft[7]); end
                3: if (aft[7] !== 1'b0) begin errs = errs + 1; $display("  [%0s] ERREUR %0s : FB_SHOW 1 puis 1, GFX_STAT[7] = %b (attendu 0)", NOM, what, aft[7]); end
            endcase
        end
    endtask

    // ---------------- le miroir : instantane de la SDRAM de la carte, comparaison complete ----------------
    reg [31:0] snap [0:(SEQ == 4 ? 2097151 : 0)];
    reg [21:0] m_a16 [0:255];
    reg [15:0] m_val [0:255];
    reg [0:0]  m_sent [0:255];
    reg [15:0] m_lr  [0:255];
    reg [15:0] m_lrv [0:255];
    reg [15:0] m_n   [0:3];
    function [15:0] peek16(input [21:0] a);
        reg [31:0] w;
        begin w = g_gfx.m.mem[{a[10:9], a[21:11], a[8:1]}]; peek16 = a[0] ? w[31:16] : w[15:0]; end
    endfunction
    function [20:0] ixof(input [21:0] a);
        ixof = {a[10:9], a[21:11], a[8:1]};
    endfunction
    integer mi, mchg;
    task snapshot;
        begin
            for (mi = 0; mi < 2097152; mi = mi + 1) snap[mi] = g_gfx.m.mem[mi];
        end
    endtask
    task chk_mirror;                                 // apres le SYNC 2 (ou, carte absente, a la fin)
        integer ne, nl, delta, k, nsent, nbad, nother; reg [15:0] c0, c1, er; reg ok; reg [15:0] got;
        begin
            ne = m_n[0]; nl = m_n[1]; delta = m_n[2];
            c0 = ram(16'h0F81); c1 = ram(16'h0F82); er = ram(16'h0F83);
            if (GFX_PRESENT) begin
                if ((c1 - c0) !== delta[15:0]) begin
                    errs = errs + 1;
                    $display("  [%0s] ERREUR miroir : la carte a recu %0d paquets (GFX_CNT %0d -> %0d), attendu %0d (ecritures miroir + la lecture de c1)", NOM, c1 - c0, c0, c1, delta);
                end else $display("  [%0s] miroir : GFX_CNT +%0d paquets = exactement les ecritures miroir attendues (+ la lecture)", NOM, delta);
                if (er !== 16'd0) begin errs = errs + 1; $display("  [%0s] ERREUR miroir : GFX_ERR = %0d (paquets mal formes)", NOM, er); end
            end else begin
                if (c0 !== 16'd0 || c1 !== 16'd0) fail("carte absente : GFX_CNT doit lire 0");
            end
            // lectures locales : la valeur ecrite, jamais celle de la carte
            nbad = 0;
            for (k = 0; k < nl; k = k + 1) begin
                got = ram(m_lr[k]);
                if (got !== m_lrv[k]) begin nbad = nbad + 1; if (nbad <= 4) $display("  [%0s] ERREUR lecture locale n%0d (cellule %h) : %h, attendu %h", NOM, k, m_lr[k], got, m_lrv[k]); end
            end
            if (nbad) errs = errs + 1;
            else $display("  [%0s] miroir : %0d lectures LOCALES (VRAM, attributs, fenetres SDRAM) = valeurs ecrites", NOM, nl);
            if (GFX_PRESENT) begin
                nsent = 0; nbad = 0;
                for (k = 0; k < ne; k = k + 1) if (m_sent[k]) begin
                    nsent = nsent + 1;
                    got = peek16(m_a16[k]);
                    if (got !== m_val[k]) begin nbad = nbad + 1; if (nbad <= 4) $display("  [%0s] ERREUR SDRAM de la carte : A16 %h = %h, attendu %h (ecriture de fenetre envoyee)", NOM, m_a16[k], got, m_val[k]); end
                end
                if (nbad) errs = errs + 1;
                else $display("  [%0s] miroir : %0d ecritures de fenetre (banques 504-507, fenetres 0 et 1, BANK0/BANK1 sur 9 bits) retrouvees a la bonne adresse A16", NOM, nsent);
                // toute la puce : seuls les mots des ecritures envoyees ont change
                mchg = 0; nother = 0;
                for (mi = 0; mi < 2097152; mi = mi + 1) begin
                    if (g_gfx.m.mem[mi] !== snap[mi]) begin
                        mchg = mchg + 1;
                        ok = 0;
                        for (k = 0; k < ne; k = k + 1) if (m_sent[k] && ixof(m_a16[k]) == mi) ok = 1;
                        if (!ok) begin nother = nother + 1; if (nother <= 4) $display("  [%0s] ERREUR SDRAM de la carte : le mot d'index %h a change (%h -> %h) sans ecriture miroir attendue", NOM, mi, snap[mi], g_gfx.m.mem[mi]); end
                    end
                end
                if (nother) errs = errs + 1;
                else $display("  [%0s] miroir : %0d mots de la SDRAM de la carte ont change, tous attendus ; les autres mots de la puce sont intacts (banques hors 504-507 : aucune ecriture)", NOM, mchg);
            end
        end
    endtask

    // ---------------- scenarios ----------------
    integer ci, i, t0;
    reg [15:0] ev;
    initial begin
        done = 0; errs = 0;
        #200 rst_loc_n = 1; rst_n = 1;
        $timeformat(-6, 2, " us", 1);
        if (DISP) begin : disp
            $sformat(fname, "build/gher/info_%0s.hex", TAG);
            $readmemh(fname, info);
            wait_lock;
            for (ci = 1; ci <= NCASE; ci = ci + 1) begin
                if (ci == STATCASE) begin
                    wait_sync(100 + ci);
                    wait_line(VACT / 2);
                    ack(100 + ci);
                    wait_sync(200 + ci);
                    chk_stat(0, "480p : FB_SHOW 0 -> 1 (image 4 bits)");
                    if (errs != 0) disable disp;
                    ack(200 + ci);
                end
                wait_sync(ci);
                // les registres de la carte sont pris au blanking : la prochaine image complete apres le SYNC les montre,
                // sauf si le SYNC tombe dans (ou juste avant) le blanking, ou le banc attend le suivant
                if (cd.v >= VACT - 2) wait_vbs(1);
                capture;
                cmp_img(ci, info[2 * (ci - 1)], info[2 * (ci - 1) + 1]);
                if (errs != 0) disable disp;           // premier cas faux : inutile de continuer
                ack(ci);
            end
            if (nstat == 0 && STATCASE != 0) fail("sequence GFX_STAT[7] pas jugee");
            t0 = 0; while (!halted && t0 < 2000000) begin @(negedge clk); t0 = t0 + 1; end
            if (!halted) fail("le programme du CPU ne finit pas (pas de HALT)");
            if (ram(16'h0F43) !== 16'hD0E5) fail("le programme du CPU n'est pas alle au bout (0x0F43)");
            if (cd.nerr + ct.nerr + ct.nenc + cr.nerr + cr.nenc) begin
                errs = errs + 1;
                $display("  [%0s] ERREUR balayage / TMDS : dbg %0d, TMDS %0d, codage %0d, carte CPU %0d / %0d", NOM, cd.nerr, ct.nerr, ct.nenc, cr.nerr, cr.nenc);
            end else $display("  [%0s] balayage exact a chaque pixel pendant %0d images (carte graphique%0s)%0s", NOM, cd.nfr, TMDS_ON ? ", TMDS decode, codage DVI" : "", REF ? " et carte CPU" : "");
            if (chip.errors != 0 || g_gfx.m.errors != 0) begin
                errs = errs + 1; $display("  [%0s] ERREUR : modele de puce : carte CPU %0d, carte graphique %0d violation(s)", NOM, chip.errors, g_gfx.m.errors);
            end
        end

        if (SEQ == 4) begin : seq4
            $readmemh("build/gher/s_mir_a16.hex", m_a16); $readmemh("build/gher/s_mir_val.hex", m_val);
            $readmemh("build/gher/s_mir_sent.hex", m_sent); $readmemh("build/gher/s_mir_lr.hex", m_lr);
            $readmemh("build/gher/s_mir_lrv.hex", m_lrv); $readmemh("build/gher/s_mir_n.hex", m_n);
            wait_lock;
            // ---- demarrage : GFX_STAT juste apres le reset ----
            wait_sync(1);
            ev = ram(16'h0F80);
            if (ev[0] !== 1'b1 || ev[7] !== 1'b1) begin errs = errs + 1; $display("  [%0s] ERREUR GFX_STAT apres le reset = %h : [7] doit valoir 1 (aucune image demandee, rien d'affiche) et [0] = 1", NOM, ev); end
            else $display("  [%0s] GFX_STAT[7] = 1 apres le reset (STAT = %h)", NOM, ev);
            snapshot;
            ack(1);
            wait_sync(2);
            chk_mirror;
            if (errs != 0) disable seq4;
            wait_vbs(2); ack(2);
            // ---- GFX_STAT[7] ----
            wait_sync(103); wait_line(20); ack(103); wait_sync(104); chk_stat(0, "texte : FB_SHOW 0 -> 1"); if (errs != 0) disable seq4; wait_vbs(2); ack(104);
            wait_sync(105); wait_line(20); ack(105); wait_sync(106); chk_stat(1, "meme valeur (1 -> 1)"); if (errs != 0) disable seq4; wait_vbs(2); ack(106);
            wait_sync(107); wait_line(20); ack(107); wait_sync(108); chk_stat(0, "image 4 bits : FB_SHOW 1 -> 0"); if (errs != 0) disable seq4; wait_vbs(2); ack(108);
            wait_sync(109); wait_line(20); ack(109); wait_sync(110); chk_stat(2, "deux ecritures 1 puis 0"); if (errs != 0) disable seq4; wait_vbs(2); ack(110);
            wait_sync(111); wait_line(20); ack(111); wait_sync(112); chk_stat(3, "deux ecritures 1 puis 1"); if (errs != 0) disable seq4; wait_vbs(2); ack(112);
            wait_sync(113); wait_line(20); ack(113); wait_sync(114); chk_stat(0, "FB_SHOW 1 -> 0 apres deux ecritures"); if (errs != 0) disable seq4; wait_vbs(2); ack(114);
            // ---- remise a zero du systeme avec FB_SHOW = 1 affichee ----
            wait_sync(90);
            wait_line(20);
            @(negedge clk); rst_n = 0;
            repeat (20) @(negedge clk);
            rst_n = 1;
            wait_sync(91);
            ev = ram(16'h0F80);
            if (ev[0] !== 1'b1 || ev[7] !== 1'b1) begin errs = errs + 1; $display("  [%0s] ERREUR GFX_STAT apres un reset du systeme (FB_SHOW = 1 affichee avant) = %h : [7] doit valoir 1", NOM, ev); end
            else $display("  [%0s] GFX_STAT[7] = 1 apres un reset du systeme (FB_SHOW remis a 0, image 1 affichee avant)", NOM);
            ack(91);
            t0 = 0; while (!halted && t0 < 2000000) begin @(negedge clk); t0 = t0 + 1; end
            if (!halted) fail("le programme du CPU ne finit pas (pas de HALT)");
            if (cd.nerr) begin errs = errs + 1; $display("  [%0s] ERREUR balayage : %0d", NOM, cd.nerr); end
            if (g_gfx.m.errors != 0) begin errs = errs + 1; $display("  [%0s] ERREUR : modele de puce de la carte : %0d violation(s)", NOM, g_gfx.m.errors); end
            $display("  [%0s] %0d sequences GFX_STAT[7] jugees, %0d images vues par la carte", NOM, nstat, cd.nfr);
        end

        if (SEQ == 5) begin
            $readmemh("build/gher/x_mir_a16.hex", m_a16); $readmemh("build/gher/x_mir_val.hex", m_val);
            $readmemh("build/gher/x_mir_sent.hex", m_sent); $readmemh("build/gher/x_mir_lr.hex", m_lr);
            $readmemh("build/gher/x_mir_lrv.hex", m_lrv); $readmemh("build/gher/x_mir_n.hex", m_n);
            t0 = 0;
            while (!halted && t0 < 150000) begin @(negedge clk); t0 = t0 + 1; end     // 150 000 cycles = 6 ms (le programme en prend 60 000)
            if (!halted) fail("carte absente : le CPU n'arrive pas au HALT en 6 ms (il se fige)");
            else $display("  [%0s] carte absente : HALT au bout de %0d cycles du CPU (%0d us)", NOM, t0, t0 * 40 / 1000);
            if (ram(16'h0F43) !== 16'hD0E5) fail("carte absente : le programme n'est pas alle au bout");
            chk_mirror;
            if (nreq != 0) begin errs = errs + 1; $display("  [%0s] ERREUR : REQ_GFX est monte %0d fois alors que la carte est absente", NOM, nreq); end
            else $display("  [%0s] carte absente : REQ_GFX n'est jamais monte (ecritures jetees sans attente)", NOM);
            if (chip.errors != 0) begin errs = errs + 1; $display("  [%0s] ERREUR : modele de puce de la carte CPU : %0d violation(s)", NOM, chip.errors); end
        end
        run = 0; done = 1;
    end
    always @(posedge clk) if (bus_req_gfx === 1'b1) nreq = nreq + 1;
    // carte absente : le « banc » repond lui-meme aux SYNC (personne ne regarde l'image)
    always @(posedge clk) if (SEQ == 5) begin
        if (ram(16'h0F40) !== 16'd0 && ram(16'h0F40) !== ram(16'h0F41)) dut.u_ram.mem[16'h0F41] = ram(16'h0F40);
    end
endmodule

// =============================================================================
//  Sommets
// =============================================================================
module tb_gher480a;
    wire d; wire [31:0] e;
    gher_sys #(.SEQ(0), .TAG("a480"), .NCASE(4), .P720(0), .SIM_PETIT(0), .TMDS_ON(0), .TPIX(39.70), .NOM("480p a")) s (.done(d), .errs(e));
    initial begin
        wait (d);
        if (e == 0) $display("OK tb_gher480a : texte + curseur, image 1 bit, couleur par case, mises a jour miroir, palette programmable : carte graphique = carte CPU = modele en 480p");
        else        $display("ECHEC tb_gher480a : %0d erreurs", e);
        $finish;
    end
    initial begin #2_000_000_000; $display("ECHEC tb_gher480a : delai de simulation depasse"); $finish; end
endmodule

module tb_gher480b;
    wire d; wire [31:0] e;
    gher_sys #(.SEQ(1), .TAG("b480"), .NCASE(4), .STATCASE(2), .P720(0), .SIM_PETIT(0), .TMDS_ON(1), .TPIX(39.70), .NOM("480p b")) s (.done(d), .errs(e));
    initial begin
        wait (d);
        if (e == 0) $display("OK tb_gher480b : image 4 bits n0 / n1, priorite, palettes, FB_SHOW + GFX_STAT[7] : carte graphique = carte CPU = modele en 480p (dbg et TMDS)");
        else        $display("ECHEC tb_gher480b : %0d erreurs", e);
        $finish;
    end
    initial begin #2_000_000_000; $display("ECHEC tb_gher480b : delai de simulation depasse"); $finish; end
endmodule

module tb_gher720a;
    wire d; wire [31:0] e;
    gher_sys #(.SEQ(2), .TAG("a720"), .NCASE(2), .P720(1), .SIM_PETIT(0), .TMDS_ON(0), .TPIX(13.4761), .NOM("720p a")) s (.done(d), .errs(e));
    initial begin
        wait (d);
        if (e == 0) $display("OK tb_gher720a : texte, 1 bit, couleur par case, palette en 720p = modele (x3 centre 768x576)");
        else        $display("ECHEC tb_gher720a : %0d erreurs", e);
        $finish;
    end
    initial begin #2_000_000_000; $display("ECHEC tb_gher720a : delai de simulation depasse"); $finish; end
endmodule

module tb_gher720b;
    wire d; wire [31:0] e;
    gher_sys #(.SEQ(3), .TAG("b720"), .NCASE(2), .P720(1), .SIM_PETIT(0), .TMDS_ON(0), .TPIX(13.4761), .NOM("720p b")) s (.done(d), .errs(e));
    initial begin
        wait (d);
        if (e == 0) $display("OK tb_gher720b : image 4 bits x5 plein ecran, priorite, palette en 720p = modele");
        else        $display("ECHEC tb_gher720b : %0d erreurs", e);
        $finish;
    end
    initial begin #2_000_000_000; $display("ECHEC tb_gher720b : delai de simulation depasse"); $finish; end
endmodule

module tb_gherstat;
    wire d; wire [31:0] e;
    gher_sys #(.SEQ(4), .TAG("s"), .NCASE(0), .P720(1), .SIM_PETIT(1), .TMDS_ON(0), .TPIX(13.4761), .NOM("petit")) s (.done(d), .errs(e));
    initial begin
        wait (d);
        if (e == 0) $display("OK tb_gherstat : GFX_STAT[7] (reset, FB_SHOW, 1er blanking), miroir (banques 504-507 seulement, GFX_CNT, SDRAM intacte ailleurs, lectures locales)");
        else        $display("ECHEC tb_gherstat : %0d erreurs", e);
        $finish;
    end
    initial begin #2_000_000_000; $display("ECHEC tb_gherstat : delai de simulation depasse"); $finish; end
endmodule

module tb_gherabs;
    wire d; wire [31:0] e;
    gher_sys #(.SEQ(5), .TAG("x"), .NCASE(0), .P720(1), .SIM_PETIT(1), .GFX_PRESENT(0), .TMDS_ON(0), .TPIX(13.4761), .NOM("absente")) s (.done(d), .errs(e));
    initial begin
        wait (d);
        if (e == 0) $display("OK tb_gherabs : carte graphique absente : le CPU ne se fige pas, aucun paquet, lectures locales justes");
        else        $display("ECHEC tb_gherabs : %0d erreurs", e);
        $finish;
    end
    initial begin #200_000_000; $display("ECHEC tb_gherabs : delai de simulation depasse"); $finish; end
endmodule
