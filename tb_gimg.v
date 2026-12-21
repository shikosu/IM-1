// =============================================================================
//  IM-1 — bancs de l'IMAGE F16 de la carte graphique (rapport 16, étape 4)
// =============================================================================
//  Écrits par le vérificateur À PARTIR DU RAPPORT 16 (§4.2 copie des registres d'affichage, §6.2 GFX_DISP / DISP_BASE_H/L /
//  DISP_W / DISP_H / GFX_STAT[3], valeurs au reset, §7.1 adresses A16, §7.2 format F16 et conversion RGB565 -> 8 bits,
//  §8.1 balayages, §8.2 couches, §8.4 double tampon, §9 arbitre, §12.2 ports), des bancs tb_gvid.v (décodeur TMDS, vérification
//  d'image : le module gvid_chk de tb_gvid.v est réutilisé tel quel) et tb_gsdram.v (branchement du modèle de puce), SANS
//  lire gfx/video_gfx.v, gfx/sdram_gfx.v ni la logique de gfx/gfx_ref.v.
//
//    tb_gimg     SIM_PETIT (160x90). Image F16 écrite par le CPU dans la SDRAM par la fenêtre 0xE000 (1er cas) ou préchargée
//                directement dans le tableau du modèle de puce (les autres cas, pour aller vite) ; ×1 et ×2, image plus petite
//                que l'écran (centrage, noir autour), DISP_W différent de la largeur de l'écran, bases non alignées sur une page
//                de SDRAM, lignes qui traversent des pages, image à la toute fin de la SDRAM, texte par-dessus (GFX_DISP[3]),
//                puis reset du bus pendant l'affichage : mire, valeurs de reset du §6, le texte hérité revient, la SDRAM a gardé
//                l'image (on la ré-affiche).
//    tb_gimg480  480p réel : 640x480 ×1, 320x240 ×2 + texte, 500x300 ×1 (centrée).
//    tb_gimg720  720p réel : 1280x720 ×1 pendant que le CPU martèle la fenêtre 0xE000 (latence < 768 cycles de bus, valeurs
//                lues justes, aucune ligne affichée fausse, aucune violation du modèle de puce), puis 640x360 ×2 + texte
//                (le CPU martèle encore).
//    tb_gdbuf    SIM_PETIT. Double tampon : DISP_BASE_H/L écrits au milieu d'une image : la trame en cours reste entièrement
//                l'ancienne, la suivante est entièrement la nouvelle ; écritures étalées sur plusieurs lignes (aucun mélange
//                de deux valeurs : copie complète au blanking, §4.2) ; 12 permutations au hasard ; GFX_STAT[3].
//
//  Chaque image est vérifiée DEUX fois : sur dbg_rgb et sur les 3 flux TMDS décodés (gvid_chk), pixel pour pixel.
//
//  HYPOTHÈSES (le rapport ne les écrit pas ; choisies ici) :
//   H1  les écritures de GFX_DISP et DISP_* prennent effet au début du prochain blanking vertical (§4.2) ; la trame vue pendant
//       l'écriture reste entière (comme tb_gmire pour GFX_DISP = 2) ; elles sont écrites au milieu d'une trame (loin du blanking).
//   H2  centrage : x0 = (L_écran - L_image) / 2, y0 = (H_écran - H_image) / 2, avec L_image = DISP_W × (1 ou 2) ; on ne teste
//       que des images dont les écarts sont PAIRS et dont la taille ne dépasse pas l'écran (le rapport ne dit rien d'autre).
//   H3  « texte par-dessus » : le texte hérité est dessiné sur tout l'écran (aussi sur le noir autour de l'image) et à l'échelle
//       de l'écran (il ne suit pas le ×2 de l'image) ; ses pixels allumés prennent la couleur d'encre de la case (palette CGA),
//       ses pixels éteints laissent voir l'image. Le curseur est caché (CURSOR_CTRL = 0). Cellules 16x24 (OU de deux lignes
//       de police, §8.2) si VIDEO_720P = 1 (SIM_PETIT compris : les bancs d'étape 2 le font avec VIDEO_720P = 1), sinon 8x16.
//   H4  GFX_STAT[3] vaut 1 entre l'écriture de DISP_BASE_H/L et la copie au blanking qui la prend en compte, 0 avant l'écriture
//       et après le blanking (le §6.2 le dit pour SWAP ; le §8.4 met les écritures directes de DISP_BASE_* dans le même cas).
//       Le banc ne le lit qu'après une écriture de DISP_BASE_* (suivie ou non de DISP_W, DISP_H, GFX_DISP) ; il ne dit rien du
//       cas où seul DISP_W, DISP_H ou GFX_DISP est écrit. Réglable : -DGIMG_STAT3=0 transforme l'écart en simple message.
//   H5  reset du bus pendant l'affichage d'une image : mire tant que bus_rst_n = 0 ; ensuite GFX_DISP = 0, donc le texte hérité
//       (la VRAM miroir n'est pas remise à zéro, hypothèse ; la case 0 est ignorée à cause du curseur).
//   H6  dbg_rgb = {R[23:16], V[15:8], B[7:0]}, aligné sur dbg_de (comme tb_gvid.v).
//
//  Lancement : voir gfx/verif/LISEZMOI.md. Compiler avec tb_gvid.v (il fournit gvid_chk) :
//    iverilog -g2005 -DIM1_SIM -s tb_gimg -o build/verif/tb_gimg tb_gimg.v tb_gvid.v gfx/verif/sdram_rafale_model.v \
//             im1_ref.v gfx/gfx_ref.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v && vvp -n build/verif/tb_gimg
// =============================================================================
`timescale 1ns/1ps

`ifndef GIMG_FONT
`define GIMG_FONT "font_ref.hex"
`endif
`ifndef GIMG_STAT3
`define GIMG_STAT3 1
`endif

module gimg_card #(
    parameter VIDEO_720P = 1,
    parameter SIM_PETIT  = 1,
    parameter SEQ        = 0,             // 0 : tb_gimg ; 1 : tb_gimg480 ; 2 : tb_gimg720 ; 3 : tb_gdbuf
    parameter real TPIX  = 13.4761,       // période de clk_pix de la carte graphique (ns) : 0,06 % plus lente que clk_core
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
    localparam real TCORE = 13.4680135;                              // 74,25 MHz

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
    im1gfx_core #(.VIDEO_720P(VIDEO_720P), .SIM_PETIT(SIM_PETIT), .CORE_HZ(74_250_000), .FONT_HEX(`GIMG_FONT),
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

    // ---------------- scénarios ----------------
    localparam [21:0] BA = 22'h012468, BB = 22'h0A3F10, BC = 22'h2C5E02;     // tb_gdbuf : trois images
    integer i, k, L1, ord, nn;
    reg [15:0] tmp;
    reg [21:0] nb_base; integer nb_w, nb_h, nb_x2, ob_w, ob_h, ob_x2; reg [21:0] ob_base;
    initial begin : main
        done = 0; errs = 0; seed = 12345 + SEQ * 77;
        #200 rst_loc_n = 1;                                   // reset local relâché (PLL verrouillées)
        bclk_en = 1;
        #400 @(negedge clk); rst_n = 1;
        wait_ready;
        rdchk(A_ID, 16'h6F01, 16'hFFFF, "GFX_ID");
        // valeurs de reset (§6.2)
        rdchk(A_DISP, 16'h0000, 16'h000F, "GFX_DISP au reset");
        rdchk(A_BASEH, 16'h0000, 16'h003F, "DISP_BASE_H au reset");
        rdchk(A_BASEL, 16'h0000, 16'hFFFF, "DISP_BASE_L au reset");
        rdchk(A_W, 16'd640, 16'hFFFF, "DISP_W au reset");
        rdchk(A_H, VIDEO_720P ? 16'd360 : 16'd480, 16'hFFFF, "DISP_H au reset");
        wr(A_CCTL, 16'h0000); wr(A_VMODE, 16'h0000);          // curseur caché (H3), mode texte
        if (SEQ != 3) vram_remplir((SIM_PETIT ? 6 : 30) * 80); // texte hérité (VRAM pseudo-aléatoire, 6 ou 30 lignes de cases)
        wait_selftest;                                         // l'initialisation de la puce est faite : on peut la précharger

        // ======================================================================
        //  tb_gimg : SIM_PETIT (160x90)
        // ======================================================================
        if (SEQ == 0) begin
            // ---- C1 : image écrite par le CPU par la fenêtre 0xE000, plein écran ×1, base non alignée ----
            fill_win(22'h012468, 14400);
            repeat (400) @(negedge clk);
            check_win(22'h012468, 14400);
            show(22'h012468, 160, 90, 0, 0, "C1 160x90 x1 (image ecrite par la fenetre 0xE000)");
            // ---- C2 : la 1re ligne traverse une page de SDRAM (page = 512 pixels) ----
            fill(22'h0801D8, 14400);
            show(22'h0801D8, 160, 90, 0, 0, "C2 160x90 x1, base 0x0801D8 : lignes a cheval sur 2 pages");
            // ---- C3 : image tout au bout de la SDRAM (A16 = 0x3FC7C0 ... 0x3FFFFF) ----
            fill(22'h3FC7C0, 14400);
            show(22'h3FC7C0, 160, 90, 0, 0, "C3 160x90 x1 a la fin de la SDRAM (0x3FC7C0)");
            // ---- C4 : plus petite que l'écran, DISP_W ≠ largeur de l'écran, centrée, noir autour ----
            fill(22'h0007F6, 100 * 50);
            show(22'h0007F6, 100, 50, 0, 0, "C4 100x50 x1 centree en (30, 20), noir autour");
            // ---- C5, C6, C7 : ×2 ----
            fill(22'h1B5C32, 80 * 45);
            show(22'h1B5C32, 80, 45, 1, 0, "C5 80x45 x2 = plein ecran");
            fill(22'h2E01F8, 60 * 30);
            show(22'h2E01F8, 60, 30, 1, 0, "C6 60x30 x2 centree en (20, 15)");
            fill(22'h0FFFE0, 64 * 40);
            show(22'h0FFFE0, 64, 40, 1, 0, "C7 64x40 x2 centree en (16, 5), base 0x0FFFE0");
            // ---- C8 : bords et tout petit ----
            fill(22'h200000, 2 * 4);
            show(22'h200000, 2, 4, 0, 0, "C8 2x4 x1 au centre");
            fill(22'h2001FE, 2 * 2);
            show(22'h2001FE, 2, 2, 1, 0, "C9 2x2 x2 au centre, base 0x2001FE (fin d'une page)");
            fill(22'h0A0B0C, 158 * 88);
            show(22'h0A0B0C, 158, 88, 0, 0, "C10 158x88 x1 : 1 pixel de noir sur chaque bord");
            fill(22'h3C0000, 160 * 2);
            show(22'h3C0000, 160, 2, 0, 0, "C11 160x2 x1 : bande de 2 lignes");
            fill(22'h000100, 80 * 1);
            show(22'h000100, 80, 1, 1, 0, "C12 80x1 x2 : bande de 2 lignes de 160 pixels");
            // ---- texte par-dessus (GFX_DISP[3]) ----
            fill(22'h012468, 14400);
            show(22'h012468, 160, 90, 0, 1, "C13 160x90 x1 + texte par-dessus (fond transparent)");
            fill(22'h0007F6, 100 * 50);
            show(22'h0007F6, 100, 50, 0, 1, "C14 100x50 x1 + texte (aussi sur le noir autour, H3)");
            fill(22'h1B5C32, 80 * 45);
            show(22'h1B5C32, 80, 45, 1, 1, "C15 80x45 x2 + texte (le texte ne suit pas le x2, H3)");
            // le même sans texte : le texte ne doit pas rester quand GFX_DISP[3] = 0
            show(22'h1B5C32, 80, 45, 1, 0, "C16 80x45 x2 sans texte : plus de texte");
            // ---- reset du bus pendant l'affichage d'une image ----
            wait_line(VACT / 2);
            @(negedge clk); rst_n = 0;
            wait_vbs(1);
            capture; cmp_img(1, "R1 reset du bus pendant l'image : mire");
            wait_vbs(1);
            capture; cmp_img(1, "R2 bus_rst_n toujours a 0 : mire");
            @(negedge clk); rst_n = 1;
            wait_ready;
            rdchk(A_DISP, 16'h0000, 16'h000F, "GFX_DISP apres le reset du bus");
            rdchk(A_BASEH, 16'h0000, 16'h003F, "DISP_BASE_H apres le reset du bus");
            rdchk(A_BASEL, 16'h0000, 16'hFFFF, "DISP_BASE_L apres le reset du bus");
            rdchk(A_W, 16'd640, 16'hFFFF, "DISP_W apres le reset du bus");
            rdchk(A_H, VIDEO_720P ? 16'd360 : 16'd480, 16'hFFFF, "DISP_H apres le reset du bus");
            rdchk(A_WIN, 16'h0000, 16'h03FF, "GWIN_BANK apres le reset du bus");
            wait_vbs(1);
            capture; cmp_img(2, "R3 apres le reset : texte herite (GFX_DISP = 0), plus l'image ni la mire");
            // la SDRAM n'a pas été vidée : on ré-affiche l'image C15 sans la recharger
            wr(A_CCTL, 16'h0000);
            show(22'h1B5C32, 80, 45, 1, 0, "R4 l'image C15 est toujours dans la SDRAM apres le reset du bus");
            $display("  [%0s] tb_gimg : %0d cas d'image + reset du bus", NOM, 20);
        end

        // ======================================================================
        //  tb_gimg480 : 480p réel
        // ======================================================================
        if (SEQ == 1) begin
            fill(22'h000A56, 640 * 480);
            show(22'h000A56, 640, 480, 0, 0, "D1 640x480 x1, base 0x000A56 (pas de page), lignes de 320 mots de 32 bits");
            fill(22'h2468AC, 320 * 240);
            show(22'h2468AC, 320, 240, 1, 1, "D2 320x240 x2 + texte par-dessus, base 0x2468AC");
            fill(22'h1357FE, 500 * 300);
            show(22'h1357FE, 500, 300, 0, 0, "D3 500x300 x1 centree en (70, 90), noir autour");
        end

        // ======================================================================
        //  tb_gimg720 : 720p réel, le CPU martèle la fenêtre
        // ======================================================================
        if (SEQ == 2) begin
            hp_init;
            l0_mesure;
            fill(22'h000A56, 1280 * 720);
            setc(22'h000A56, 1280, 720, 0, 0);
            wait_line(VACT / 2);
            regs_ecrire(22'h000A56, 1280, 720, 0, 0);
            regs_relire(22'h000A56, 1280, 720, 0, 0);
            after_vbs;
            capture_martele;                                  // le CPU martèle la fenêtre pendant TOUTE l'image
            cmp_img(0, "E1 1280x720 x1 pendant que le CPU martele la fenetre 0xE000");
            hp_bilan;
            // 640x360 ×2 + texte, base 0x0F1236 (la zone de martelage 0x100000-0x1FFFFF est plus haut)
            fill(22'h0C1236, 640 * 360);
            setc(22'h0C1236, 640, 360, 1, 1);
            wait_line(VACT / 2);
            regs_ecrire(22'h0C1236, 640, 360, 1, 1);
            regs_relire(22'h0C1236, 640, 360, 1, 1);
            after_vbs;
            capture_martele;
            cmp_img(0, "E2 640x360 x2 + texte pendant que le CPU martele la fenetre 0xE000");
            hp_bilan;
        end

        // ======================================================================
        //  tb_gdbuf : double tampon (SIM_PETIT)
        // ======================================================================
        if (SEQ == 3) begin
            fill(BA, 160 * 90);                               // A : 160x90 x1
            fill(BB, 80 * 45);                                // B : 80x45 x2 (plein écran aussi)
            fill(BC, 100 * 50);                               // C : 100x50 x1 (noir autour)
            show(BA, 160, 90, 0, 0, "T0 image A affichee");
            stat3(0, "au repos");
            // ---- T1 : DISP_BASE_H/L écrits au milieu d'une trame : A entière, puis B entière ----
            cap_start; wait_capt;
            wait_line(VACT / 2);
            setc(BA, 160, 90, 0, 0);
            wr(A_BASEH, {10'd0, BB[21:16]}); wr(A_BASEL, BB[15:0]);
            wr(A_W, 80); wr(A_H, 45); wr(A_DISP, 16'h0005);
            stat3(1, "juste apres l'ecriture, avant le blanking");
            rdchk(A_BASEH, {10'd0, BB[21:16]}, 16'h003F, "DISP_BASE_H relu");
            rdchk(A_BASEL, BB[15:0], 16'hFFFF, "DISP_BASE_L relu");
            if (cd.v >= VACT - 4) fail("ecriture trop lente pour le test (fin d'image)");
            cap_wait;
            cmp_img(0, "T1a trame pendant l'ecriture de DISP_BASE : A entiere");
            setc(BB, 80, 45, 1, 0);
            cap_start; wait_capt;
            wait_line(VACT / 2);
            stat3(0, "apres le blanking (base prise)");
            cap_wait;
            cmp_img(0, "T1b trame suivante : B entiere");
            // ---- T2 : écritures étalées sur 5 lignes (H, L, W, H, GFX_DISP) : aucun mélange ----
            cap_start; wait_capt;
            setc(BB, 80, 45, 1, 0);
            wait_line(10); wr(A_BASEH, {10'd0, BC[21:16]});
            wait_line(22); wr(A_BASEL, BC[15:0]);
            wait_line(34); wr(A_W, 100);
            wait_line(46); wr(A_H, 50);
            wait_line(58); wr(A_DISP, 16'h0001);
            stat3(1, "apres 5 ecritures etalees");
            cap_wait;
            cmp_img(0, "T2a ecritures etalees sur 5 lignes : toute la trame reste B");
            setc(BC, 100, 50, 0, 0);
            capture;
            cmp_img(0, "T2b trame suivante : C entiere (regs copies ensemble)");
            // ---- T3 : permutations au hasard, ordre des registres au hasard, ligne au hasard ----
            for (k = 0; k < 12; k = k + 1) begin
                ob_base = c_base; ob_w = c_w; ob_h = c_h; ob_x2 = c_x2;
                case ({$random(seed)} % 3)
                    0: begin nb_base = BA; nb_w = 160; nb_h = 90; nb_x2 = 0; end
                    1: begin nb_base = BB; nb_w = 80;  nb_h = 45; nb_x2 = 1; end
                    default: begin nb_base = BC; nb_w = 100; nb_h = 50; nb_x2 = 0; end
                endcase
                L1 = 6 + {$random(seed)} % (VACT - 6 - 22);
                ord = {$random(seed)} % 5;                      // premier registre écrit
                cap_start; wait_capt;
                wait_line(L1);
                for (nn = 0; nn < 5; nn = nn + 1) begin
                    case ((nn + ord) % 5)
                        0: wr(A_BASEH, {10'd0, nb_base[21:16]});
                        1: wr(A_BASEL, nb_base[15:0]);
                        2: wr(A_W, nb_w);
                        3: wr(A_H, nb_h);
                        default: wr(A_DISP, 16'h0001 | (nb_x2 ? 16'h0004 : 16'h0000));
                    endcase
                    if (nn < 4) begin wait_line(L1 + 2 * (nn + 1)); end
                end
                if (cd.v >= VACT - 2) fail("permutation : ecritures trop lentes pour le test");
                cap_wait;
                cmp_img(0, "T3a permutation au hasard : trame en cours = ancienne");
                setc(nb_base, nb_w, nb_h, nb_x2, 0);
                capture;
                cmp_img(0, "T3b permutation au hasard : trame suivante = nouvelle");
            end
            $display("  [%0s] GFX_STAT[3] : %0d lectures conformes a l'hypothese H4", NOM, n_s3);
        end

        // ---------------- bilan ----------------
        bilan_chk;
        run = 0; done = 1;
    end
endmodule


// =============================================================================
//  Sommets
// =============================================================================
module tb_gimg;                        // SIM_PETIT
    wire        d0;
    wire [31:0] e0;
    gimg_card #(.VIDEO_720P(1), .SIM_PETIT(1), .SEQ(0), .NOM("petit")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_gimg : image F16 (x1, x2, centree, noir autour, pages, base non alignee, fin de SDRAM, fenetre 0xE000), texte par-dessus, reset du bus : pixel pour pixel (dbg et TMDS)");
        else         $display("ECHEC tb_gimg : %0d erreurs", e0);
        $finish;
    end
    initial begin #400_000_000; $display("ECHEC tb_gimg : delai de simulation depasse"); $finish; end
endmodule

module tb_gimg480;                     // 480p réel
    wire        d0;
    wire [31:0] e0;
    gimg_card #(.VIDEO_720P(0), .SIM_PETIT(0), .SEQ(1), .TPIX(39.6825397 * 1.0006), .NOM("480p")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_gimg480 : image F16 en 480p (640x480 x1, 320x240 x2 + texte, 500x300 centree) pixel pour pixel (dbg et TMDS)");
        else         $display("ECHEC tb_gimg480 : %0d erreurs", e0);
        $finish;
    end
    initial begin #400_000_000; $display("ECHEC tb_gimg480 : delai de simulation depasse"); $finish; end
endmodule

module tb_gimg720;                     // 720p réel, fenêtre martelée
    wire        d0;
    wire [31:0] e0;
    gimg_card #(.VIDEO_720P(1), .SIM_PETIT(0), .SEQ(2), .NOM("720p")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_gimg720 : image F16 en 720p (1280x720 x1, 640x360 x2 + texte) exacte pendant que le CPU martele la fenetre 0xE000 (latence < 768 cycles)");
        else         $display("ECHEC tb_gimg720 : %0d erreurs", e0);
        $finish;
    end
    initial begin #400_000_000; $display("ECHEC tb_gimg720 : delai de simulation depasse"); $finish; end
endmodule

module tb_gdbuf;                       // double tampon
    wire        d0;
    wire [31:0] e0;
    gimg_card #(.VIDEO_720P(1), .SIM_PETIT(1), .SEQ(3), .NOM("double tampon")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_gdbuf : double tampon : la trame en cours reste entiere, la suivante est entierement la nouvelle (jamais de melange), GFX_STAT[3]");
        else         $display("ECHEC tb_gdbuf : %0d erreurs", e0);
        $finish;
    end
    initial begin #400_000_000; $display("ECHEC tb_gdbuf : delai de simulation depasse"); $finish; end
endmodule
