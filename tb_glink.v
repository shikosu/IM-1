// =============================================================================
//  IM-1 — bancs de test de la LIAISON carte CPU ↔ carte GRAPHIQUE (rapport 16, étape 1)
// =============================================================================
//  Écrits par le vérificateur À PARTIR DU RAPPORT 16 SEUL (§4.3, §5, §6.2, §12), sans lire le code des modules testés.
//
//    tb_glink             pont im1r_gbridge (côté CPU, 25,2 MHz) + cœur im1gfx_core (côté carte graphique) reliés par
//                         un modèle de fils AVEC RETARDS ; 6 réglages en parallèle (retards 2 à 15 ns, clk_core 74,25 ET
//                         54 MHz, 720p et 480p) ; un 7e réglage a le fil AD[3] COUPÉ et DOIT échouer (preuve que les
//                         contrôles voient les erreurs). Vérifie : GFX_ID, valeurs au reset (§6.2), milliers d'écritures /
//                         lectures aléatoires de GFX_TEST, GFX_CNT, écritures postées (8 sans attente, la 9e attend),
//                         ordre écriture → lecture dans le domaine du cœur, GFX_STAT, partage du bus (bus_free / on_bus),
//                         paquets mal formés (GFX_ERR, pas d'ACK, la liaison repart), bus_rst_n = 0 pendant le trafic,
//                         stat ; collisions sur AD ; temps d'établissement / de maintien aux deux bouts.
//    tb_glink_absent      im1r_gbridge seul, RDY_N = 1 : écritures jetées sans attente, lectures 0x0000 + rfail, stat = 00.
//    tb_glink_timeout     carte présente (RDY_N = 0) mais muette : le pont rend la main après GTIMEOUT (réduit), lecture
//                         0x0000, stat[1] collant jusqu'à stat_clr ; la liaison repart quand la carte reparle.
//    tb_glink_sys         im1r_top (CPU complet) + carte E/S (im1es_top) + im1gfx_core sur le bus partagé ; le CPU exécute
//                         exemples/gfx_link_sim.asm (build/verif/gfx_link_prog.hex) ; résultats relus dans la RAM.
//    tb_glink_sys_absent  idem SANS carte graphique (RDY_N_GFX = 1) : le programme finit vite et lit 0.
//
//  Paramètres de l'étape (rapport 16 §12.2 : « les registres dont l'étape n'est pas faite lisent 0 ») :
//    ETAPE      (défaut 8, -DGLINK_ETAPE=n) : GFX_FREE et GFX_STAT[2] valent 0 avant l'étape 5 ; aux étapes 1 et 2, GFX_STAT = 0x0021 / 0x0001
//               exactement, sauf le bit 6 (balayage dans le blanking vertical, étape 2) ; aux étapes 3 et 4, sauf aussi les bits 4, 8, 9
//               (auto-test de la SDRAM : ce banc n'a pas de puce) et, à l'étape 4, le bit 3 (SWAP) ; à partir de l'étape 5, seuls les bits 0, 1, 2 et 5
//               (0x0025 au reset : carte prête, moteur au repos [1] = 0, FIFO de commandes vide [2] = 1, 720p) ; GFX_FREE = 1 024.
//               Étape 6 (TRI_2D) : aucun bit de GFX_STAT ne change (le triangle occupe le moteur : [1] reste 1 pendant le dessin) ; GFX_REJ (0xF0B0) lit 0 au reset.
//               Étape 7 (géométrie 3D, gfx/geo_gfx.v dans le moteur) : rien ne change pour ce banc. GFX_STAT[1] = moteur occupé OU géométrie occupée ; au reset
//               la géométrie balaie son cache pendant 256 cycles de clk_core (3,4 µs à 74,25 MHz), mais ce balayage n'est PAS compté dans [1] (la
//               FIFO est vide : une commande qui arrive attend) : GFX_STAT vaut toujours 0x0025 juste après le reset (vérifié par le banc).
//               Étape 8 : en plus le bit 7 (image 4 bits affichée = demandée : 1 au reset) : GFX_STAT = 0x00A5 juste après le reset.
//    CORE_REGS  (défaut 1, -DGLINK_CORE_REGS=0) : 1 = GWIN_BANK, GFX_DISP, DISP_*, GFX_SDCAL, GFX_LEDS existent déjà (domaine du cœur, derrière la
//               FIFO asynchrone : c'est ce qui teste l'ordre écriture → lecture) ; 0 = ils lisent 0 et les écritures sont sans effet.
//  Convention GFX_CNT (non écrite dans le rapport) : comme im1es_link, la lecture de GFX_CNT se compte elle-même.
//
//  Lancement (voir gfx/verif/LISEZMOI.md) :
//    iverilog -g2005 -DIM1_SIM -s tb_glink -o build/verif/tb_glink tb_glink.v im1_ref.v gfx/gfx_ref.v && vvp -n build/verif/tb_glink
// =============================================================================
`timescale 1ns/1ps

`ifndef GLINK_ETAPE
`define GLINK_ETAPE 8
`endif
`ifndef GLINK_CORE_REGS
`define GLINK_CORE_REGS 1
`endif
`ifndef GLINK_PROG
`define GLINK_PROG "build/verif/gfx_link_prog.hex"
`endif


// =============================================================================
//  Un réglage : pont + cœur + fils
// =============================================================================
//  DCLK  : horloge du bus (bus_clk = ~clk_pix du CPU), de la carte CPU à la carte graphique
//  DFWD  : RST_N, REQ, WE, AD conduits par la carte CPU → carte graphique
//  DBACK : ACK, RDY_N, AD conduits par la carte graphique → carte CPU
module glink_harness #(
    parameter real   DCLK  = 5.0,
    parameter real   DFWD  = 5.0,
    parameter real   DBACK = 5.0,
    parameter real   TCORE = 13.4680,     // période de clk_core en ns (13,468 = 74,25 MHz ; 18,5185 = 54 MHz)
    parameter        CORE_HZ = 74_250_000,
    parameter real   TPIXG = 13.4711,     // période de clk_pix de la carte graphique (indépendante de clk_core)
    parameter        VIDEO_720P = 1,
    parameter        NTR = 600,           // itérations de la boucle aléatoire (2 à 4 paquets chacune)
    parameter        SEED = 1,
    parameter        EXPECT_FAIL = 0,     // 1 : fil AD[3] coupé entre les cartes : le réglage DOIT échouer
    parameter        SPECIAL = 1,         // 1 : FIFO pleine, paquets mal formés, reset pendant le trafic
    parameter        ETAPE = `GLINK_ETAPE,
    parameter        CORE_REGS = `GLINK_CORE_REGS,
    parameter real   TSU = 2.0,           // établissement demandé par une bascule d'entrée (hypothèse, comme tb_link)
    parameter real   TH  = 1.0            // maintien (hypothèse)
) (
    input  wire        clk,               // clk_pix de la carte CPU (25,2 MHz)
    output reg         done,
    output reg  [31:0] errs,
    output reg  [31:0] ntrans
);
    // ---------------- resets et horloges de la carte graphique ----------------
    reg rst_n = 1'b0;                     // reset de la carte CPU = bus_rst_n
    reg rst_loc_n = 1'b0;                 // reset local de la carte graphique (PLL / S1)
    reg clk_core = 1'b0, clk_pg = 1'b0;
    initial begin #(0.731 * SEED); forever #(TCORE / 2.0) clk_core = ~clk_core; end
    initial begin #(1.113 * SEED); forever #(TPIXG / 2.0) clk_pg = ~clk_pg; end

    // ---------------- carte CPU : le pont ----------------
    reg         start_rd = 0, start_wr = 0, stat_clr = 0, bus_free = 1;
    reg  [15:0] addr = 0, wdata = 0;
    wire        stall, rfail, on_bus;
    wire [15:0] rdata;
    wire [1:0]  stat;
    wire        req_o, we_o, ad_oe;
    wire [7:0]  ad_o;
    wire        ack_cpu, rdy_n_cpu;
    tri1 [7:0]  bus_cpu;                  // AD vu aux broches de la carte CPU (tirage vers le haut)
    im1r_gbridge #(.RX_NEG(1), .GTIMEOUT(1023), .FIFO_D(8)) br (
        .clk(clk), .rst_n(rst_n),
        .start_rd(start_rd), .start_wr(start_wr), .addr(addr), .wdata(wdata),
        .stall(stall), .rdata(rdata), .rfail(rfail), .stat(stat), .stat_clr(stat_clr),
        .bus_free(bus_free), .on_bus(on_bus),
        .req_o(req_o), .we_o(we_o), .ad_o(ad_o), .ad_oe(ad_oe),
        .ad_i(bus_cpu), .ack_i(ack_cpu), .rdy_n_i(rdy_n_cpu)
    );

    // ---- injecteur de paquets mal formés : prend les fils à la place du pont (le pont est alors au repos) ----
    reg        inj = 0, inj_req = 0, inj_we = 0;
    reg  [7:0] inj_ad = 0;
    wire       req_w   = inj ? inj_req : req_o;
    wire       we_w    = inj ? inj_we  : we_o;
    wire       adoe_w  = inj ? inj_req : ad_oe;
    wire [7:0] ado_w   = inj ? inj_ad  : ad_o;
    wire [7:0] cpu_drv = adoe_w ? ado_w : 8'hzz;
    assign bus_cpu = cpu_drv;

    // ---------------- les fils ----------------
    wire g_clk, g_rst_n, g_req, g_we;
    assign #(DCLK) g_clk   = ~clk;        // horloge envoyée INVERSÉE (im1r_top : bus_clk = ~clk_pix)
    reg  rst_par = 1'b0;                  // 1 = parasite sur le fil RST_N, à la broche de la carte graphique (le pont ne le voit pas)
    wire rst_fil;
    assign #(DFWD) rst_fil = rst_n;
    assign g_rst_n = rst_fil & ~rst_par;
    assign #(DFWD) g_req   = req_w;
    assign #(DFWD) g_we    = we_w;
    wire [7:0] cpu_drv_at_g;
    assign #(DFWD) cpu_drv_at_g = cpu_drv;
    tri1 [7:0] bus_g;                     // AD vu aux broches de la carte graphique
    assign bus_g = cpu_drv_at_g;

    // ---------------- carte graphique ----------------
    wire [7:0] g_ad_o;
    wire       g_ad_oe, g_ack, g_rdy_n;
    wire [5:0] g_leds;
    wire [7:0] g_drv = g_ad_oe ? g_ad_o : 8'hzz;
    assign bus_g = g_drv;                 // la carte voit aussi ce qu'elle conduit (comme une broche inout)
    im1gfx_core #(.VIDEO_720P(VIDEO_720P), .SIM_PETIT(1), .CORE_HZ(CORE_HZ), .FONT_HEX("font_ref.hex"),
                  .SDCAL_INIT(3'b100), .SELFTEST_WORDS(64)) g (
        .bus_clk(g_clk), .bus_rst_n(g_rst_n), .bus_req(g_req), .bus_we(g_we),
        .bus_ad_i(bus_g), .bus_ad_o(g_ad_o), .bus_ad_oe(g_ad_oe), .bus_ack(g_ack), .bus_rdy_n(g_rdy_n),
        .clk_core(clk_core), .clk_pix(clk_pg), .rst_loc_n(rst_loc_n),
        .pll_vid_lock(1'b1), .pll_core_lock(1'b1),
        .tmds_r(), .tmds_g(), .tmds_b(), .dbg_rgb(), .dbg_de(), .dbg_hs(), .dbg_vs(),
        .sd_cke(), .sd_cs_n(), .sd_ras_n(), .sd_cas_n(), .sd_we_n(), .sd_addr(), .sd_ba(), .sd_dqm(),
        .sd_dq_i(32'd0), .sd_dq_o(), .sd_dq_oe(),
        .leds(g_leds)
    );
    wire [7:0] g_drv_at_cpu;
    assign #(DBACK) g_drv_at_cpu = g_drv;
    assign bus_cpu = g_drv_at_cpu;
    wire ack_back, rdy_back;
    assign #(DBACK) ack_back = g_ack;
    assign #(DBACK) rdy_back = g_rdy_n;
    assign ack_cpu   = ack_back;
    assign rdy_n_cpu = rdy_back;
    initial if (EXPECT_FAIL) begin #1; force bus_g[3] = 1'b1; force bus_cpu[3] = 1'b1; end   // fil AD[3] coupé

    // ---------------- compteur de cycles, contrôles permanents ----------------
    integer cyc = 0;
    always @(negedge clk) cyc = cyc + 1;
    integer nchk = 0;                     // erreurs vues par les contrôles permanents
    reg     quiet = 1;                    // 1 pendant les resets : contrôles permanents suspendus
    task perr(input [8*96-1:0] what);
        begin
            nchk = nchk + 1;
            if (nchk <= 4 && !EXPECT_FAIL) $display("  [g%0d] ERREUR %0s (t = %0t)", SEED, what, $time);
        end
    endtask

    // collisions sur AD, aux deux bouts des fils
    wire coll_g   = (cpu_drv_at_g !== 8'hzz) && g_ad_oe;
    wire coll_cpu = adoe_w && (g_drv_at_cpu !== 8'hzz);
    always @(posedge coll_g or posedge coll_cpu) if (!quiet) perr("COLLISION sur AD");

    // partage du bus (§5.2, §12.1) : un paquet ne part que si bus_free = 1 au front où il part ; on_bus couvre tout le paquet
    reg bf_edge = 1, req_last = 0;
    always @(posedge clk) bf_edge = bus_free;              // valeur juste avant le front (le banc change bus_free au front descendant)
    always @(negedge clk) begin
        if (!quiet && !inj && req_o && !req_last && !bf_edge) perr("paquet parti alors que bus_free = 0");
        if (!quiet && req_o && !on_bus) perr("REQ = 1 mais on_bus = 0");
        if (!quiet && !inj && ack_cpu === 1'b1 && !on_bus) perr("ACK de la carte alors que on_bus = 0");
        if (!quiet && !inj && g_drv_at_cpu !== 8'hzz && !on_bus) perr("la carte conduit AD alors que on_bus = 0");
        req_last = req_o;
    end
    // le délai maximum ne doit jamais être atteint ici (la carte répond toujours)
    always @(posedge stat[1]) if (!quiet) perr("stat[1] = 1 : un delai maximum a ete depasse");

    // temps d'établissement / de maintien (même méthode que tb_link)
    //   carte CPU : ACK et AD venus de la carte, pris sur le front DESCENDANT de clk (RX_NEG = 1) ;
    //   carte graphique : REQ, WE, et AD quand REQ = 1, pris sur le front montant de son bus_clk.
    integer nviol = 0;
    realtime t_in_cpu = -100.0, t_samp_cpu = -100.0, t_in_g = -100.0, t_samp_g = -100.0;
    wire cpu_listen = on_bus && !ad_oe;
    always @(ack_cpu) t_in_cpu = $realtime;
    always @(g_drv_at_cpu) if (cpu_listen) t_in_cpu = $realtime;
    always @(ack_cpu or g_drv_at_cpu) if ((cpu_listen || ack_cpu) && $realtime - t_samp_cpu < TH && !quiet) nviol = nviol + 1;
    always @(negedge clk) begin
        if ($realtime - t_in_cpu < TSU && !quiet) nviol = nviol + 1;
        t_samp_cpu = $realtime;
    end
    always @(g_req or g_we) t_in_g = $realtime;
    always @(cpu_drv_at_g) if (g_req) t_in_g = $realtime;
    always @(g_req or g_we or cpu_drv_at_g) if ((g_req || g_we) && $realtime - t_samp_g < TH && !quiet) nviol = nviol + 1;
    always @(posedge g_clk) begin
        if ($realtime - t_in_g < TSU && !quiet) nviol = nviol + 1;
        t_samp_g = $realtime;
    end

    // ---------------- bus_free aléatoire (simule la carte E/S qui occupe le bus) ----------------
    reg     bf_rand = 0;
    integer bf_seed, bf_left = 0;
    initial bf_seed = SEED * 7919 + 13;
    always @(negedge clk) if (bf_rand) begin
        if (bf_left > 0) begin bf_left = bf_left - 1; if (bf_left == 0) bus_free = 1; end
        else if (($random(bf_seed) & 63) == 0) begin bus_free = 0; bf_left = 1 + ($random(bf_seed) & 15); end
    end

    // ---------------- le « CPU » ----------------
    //  Contrat (rapport 08 §3.2, §12.1) : impulsion d'un cycle ; stall combinatoire dans le cycle même ; la donnée lue est
    //  prise au cycle qui suit le dernier cycle d'attente. Le vrai CPU met 3 cycles par instruction : deux demandes sont
    //  séparées d'au moins 3 cycles.
    integer stall_cycles, last_req = -10, n_pk = 0;
    reg     stall0, rdy_req, hung = 0;
    task acc(input w, input [15:0] a, input [15:0] wd, output [15:0] rd);
        if (hung) begin rd = 16'h0000; stall0 = 0; stall_cycles = 1; ntrans = ntrans + 1; end
        else begin
            @(negedge clk);
            while (cyc - last_req < 3) @(negedge clk);
            start_rd = !w; start_wr = w; addr = a; wdata = wd;
            rdy_req = stat[0]; last_req = cyc;
            #1 stall0 = stall;                                 // stall dans le cycle de la demande
            @(negedge clk);
            start_rd = 0; start_wr = 0;
            #1 stall_cycles = 1;
            while (stall && stall_cycles < 100000) begin @(negedge clk); stall_cycles = stall_cycles + 1; end
            if (stall) begin                               // la carte répond toujours ici : 100 000 cycles = blocage
                errs = errs + 1;
                if (!EXPECT_FAIL) $display("  [g%0d] ERREUR : le CPU attend depuis 100 000 cycles (t = %0t) : fin du réglage", SEED, $time);
                hung = 1;                                  // les accès suivants rendent 0 tout de suite
            end
            rd = rdata;
            ntrans = ntrans + 1;
            if (rdy_req) n_pk = n_pk + 1;                      // paquet envoyé à une carte prête
        end
    endtask
    task check(input [15:0] got, input [15:0] exp, input [15:0] mask, input [8*64-1:0] what);
        if ((got & mask) !== (exp & mask)) begin
            errs = errs + 1;
            if (errs <= 6 && !EXPECT_FAIL) $display("  [g%0d] ERREUR %0s : lu %h, attendu %h (masque %h, t = %0t)", SEED, what, got, exp, mask, $time);
        end
    endtask
    task fail(input [8*96-1:0] what);
        begin
            errs = errs + 1;
            if (errs <= 6 && !EXPECT_FAIL) $display("  [g%0d] ERREUR %0s (t = %0t)", SEED, what, $time);
        end
    endtask
    reg [15:0] rd;
    task rdchk(input [15:0] a, input [15:0] exp, input [15:0] mask, input [8*64-1:0] what);
        begin
            acc(0, a, 16'h0000, rd);
            check(rd, exp, mask, what);
            if (rfail !== 1'b0) fail("rfail = 1 apres une lecture reussie");
        end
    endtask
    task wr(input [15:0] a, input [15:0] v); acc(1, a, v, rd); endtask

    // registres de la carte (§6.2)
    localparam [15:0] A_ID = 16'hF0A0, A_STAT = 16'hF0A1, A_FREE = 16'hF0A2, A_TEST = 16'hF0A5, A_CNT = 16'hF0A6,
                      A_ERR = 16'hF0A7, A_WIN = 16'hF0A8, A_DISP = 16'hF0A9, A_BH = 16'hF0AA, A_BL = 16'hF0AB,
                      A_W = 16'hF0AC, A_H = 16'hF0AD, A_SDCAL = 16'hF0AE, A_LEDS = 16'hF0AF;
    localparam [15:0] M_CORE  = CORE_REGS ? 16'hFFFF : 16'h0000;      // registres du cœur absents à cette étape : lus 0
    localparam [15:0] STAT_EX = (VIDEO_720P ? 16'h0021 : 16'h0001) | ((ETAPE >= 5) ? 16'h0004 : 16'h0000)    // étape 5 : [2] = FIFO vide
                              | ((ETAPE >= 8) ? 16'h0080 : 16'h0000);                                       // étape 8 : [7] = image 4 bits affichée = demandée (1 au reset)
    localparam [15:0] STAT_M  = (ETAPE == 1) ? 16'hFFFF : (ETAPE == 2) ? 16'hFFBF :     // [6] : blanking vertical (étape 2)
                                (ETAPE == 3) ? 16'hFCAF : (ETAPE == 4) ? 16'hFCA7 :     // [4,8,9] : auto-test SDRAM (étape 3) ; [3] SWAP (4)
                                (ETAPE >= 8) ? 16'h00A7 :                               // étape 8 : + bit 7
                                16'h0027;                                               // étape 5 : bits 0, 1, 2, 5
    localparam [15:0] H_RST   = VIDEO_720P ? 16'd360 : 16'd480;

    reg [15:0] test_rst, leds_rst, v, v2, cnt_b;
    reg [15:0] sh_win, sh_disp, sh_leds;  // dernières valeurs écrites
    reg        req_last2 = 0;
    integer    k, r, seed, t0, ne, nsent, burst_ok;

    // valeurs au reset (§6.2) ; au premier appel on note GFX_TEST et GFX_LEDS (valeur au reset non écrite dans le rapport)
    task check_reset_values(input first);
        integer q;
        begin
            rdchk(A_ID, 16'h6F01, 16'hFFFF, "GFX_ID");
            rdchk(A_STAT, STAT_EX, STAT_M, "GFX_STAT (bits 0 et 5)");
            if (ETAPE < 5) rdchk(A_FREE, 16'h0000, 16'hFFFF, "GFX_FREE (0 avant l'etape 5)");
            else           rdchk(A_FREE, 16'd1024, 16'hFFFF, "GFX_FREE (1024 : FIFO de commandes vide)");
            rdchk(A_WIN,  16'h0000, 16'h03FF & M_CORE, "GWIN_BANK au reset");
            rdchk(A_DISP, 16'h0000, 16'h000F & M_CORE, "GFX_DISP au reset");
            rdchk(A_BH,   16'h0000, 16'h003F & M_CORE, "DISP_BASE_H au reset");
            rdchk(A_BL,   16'h0000, 16'hFFFF & M_CORE, "DISP_BASE_L au reset");
            rdchk(A_W,    16'd640,  16'hFFFF & M_CORE, "DISP_W au reset");
            rdchk(A_H,    H_RST,    16'hFFFF & M_CORE, "DISP_H au reset");
            rdchk(A_SDCAL, 16'h0004, 16'h0007 & M_CORE, "GFX_SDCAL au reset (SDCAL_INIT)");
            rdchk(A_ERR,  16'h0000, 16'hFFFF, "GFX_ERR au reset");
            for (q = 16'hF0B0; q <= 16'hF0BF; q = q + 1) rdchk(q[15:0], (q == 16'hF0B4) ? 16'h0002 : 16'h0000, 16'hFFFF, "GFX_REJ/PIX/CERR ou reserve");
            rdchk(16'hF0C0, 16'h0000, 16'hFFFF, "adresse vide 0xF0C0");
            rdchk(16'h0000, 16'h0000, 16'hFFFF, "adresse vide 0x0000");
            acc(0, A_TEST, 0, rd); if (first) test_rst = rd; else check(rd, test_rst, 16'hFFFF, "GFX_TEST revenu a sa valeur de reset");
            acc(0, A_LEDS, 0, rd); if (first) leds_rst = rd; else check(rd, leds_rst, 16'hFFFF, "GFX_LEDS revenu a sa valeur de reset");
            if (first && !EXPECT_FAIL && (rd & 16'h0040) !== 16'h0000 && CORE_REGS)
                $display("  [g%0d] NOTE : GFX_LEDS = %h au reset ([6] = 1 : LEDs du programme ; valeur au reset non écrite dans le rapport)", SEED, rd);
            rdchk(A_CNT, n_pk[15:0] + 16'd1, 16'hFFFF, "GFX_CNT (paquets depuis le reset)");
        end
    endtask

    // un paquet mal formé de nb cycles de REQ (octets F0 A5 22 33 44 ...)
    task inject(input w, input integer nb);
        integer q;
        begin
            @(posedge clk); #0.2;
            inj = 1; inj_req = 1; inj_we = w; inj_ad = 8'hF0;
            for (q = 1; q < nb; q = q + 1) begin
                @(posedge clk); #0.2;
                inj_ad = (q == 1) ? 8'hA5 : (8'h11 * (q + 1));
            end
            @(posedge clk); #0.2;
            inj_req = 0; inj_we = 0; inj_ad = 8'h00;
            repeat (40) begin                                  // aucune réponse ne doit venir
                @(negedge clk);
                if (ack_cpu === 1'b1) begin fail("ACK apres un paquet mal forme"); end
                if (g_drv_at_cpu !== 8'hzz) begin fail("la carte conduit AD apres un paquet mal forme"); end
            end
            inj = 0;
        end
    endtask

    initial begin
        done = 0; errs = 0; ntrans = 0; seed = SEED;
        sh_win = 0; sh_disp = 0; sh_leds = 0;
        // reset local puis reset du bus relâchés (ordre quelconque sur la vraie carte)
        #(300 + 17 * SEED) rst_loc_n = 1;
        #(400) rst_n = 1;
        t0 = 0;
        while (!stat[0] && t0 < 20000) begin @(negedge clk); t0 = t0 + 1; end
        if (!stat[0]) begin errs = errs + 1; $display("  [g%0d] ERREUR : la carte graphique n'est jamais prête (stat[0] = 0)", SEED); end
        repeat (50) @(negedge clk);
        quiet = 0;

        // ---- 1. identité et valeurs au reset ----
        check_reset_values(1);
        wr(A_ID, 16'h1234);                                    // registre en lecture seule : écriture ignorée
        rdchk(A_ID, 16'h6F01, 16'hFFFF, "GFX_ID apres une ecriture");
        wr(16'hF0C3, 16'hBEEF);                                // adresse vide : écriture ignorée
        rdchk(16'hF0C3, 16'h0000, 16'hFFFF, "adresse vide apres ecriture");

        // ---- 2. boucle aléatoire (bus_free tombe de temps en temps dans les réglages SPECIAL) ----
        bf_rand = SPECIAL;
        for (k = 0; k < NTR; k = k + 1) begin
            r = $random(seed) & 7;
            v = $random(seed);
            case (r)
                0, 1, 2: begin wr(A_TEST, v); rdchk(A_TEST, v, 16'hFFFF, "GFX_TEST"); end
                3: begin wr(A_TEST, v); wr(A_TEST, ~v); rdchk(A_TEST, ~v, 16'hFFFF, "GFX_TEST x2"); end
                4: begin                                       // domaine du cœur : écriture postée puis lecture immédiate
                    wr(A_WIN, v); sh_win = v;
                    rdchk(A_WIN, v, 16'h03FF & M_CORE, "GWIN_BANK (ecriture puis lecture)");
                end
                5: begin
                    wr(A_DISP, v); sh_disp = v;
                    wr(A_TEST, ~v);
                    rdchk(A_DISP, v, 16'h000F & M_CORE, "GFX_DISP (ecriture puis lecture)");
                    rdchk(A_TEST, ~v, 16'hFFFF, "GFX_TEST apres GFX_DISP");
                end
                6: begin                                       // trois registres du cœur, puis relecture dans l'autre ordre
                    v2 = $random(seed);
                    wr(A_W, {v[15:1], 1'b0}); wr(A_H, v2); wr(A_BL, v); wr(A_BH, v2);
                    rdchk(A_BH, v2, 16'h003F & M_CORE, "DISP_BASE_H");
                    rdchk(A_BL, {v[15:1], 1'b0}, 16'hFFFF & M_CORE, "DISP_BASE_L (bit 0 force a 0)");
                    rdchk(A_H,  v2, 16'hFFFF & M_CORE, "DISP_H");
                    rdchk(A_W,  {v[15:1], 1'b0}, 16'hFFFF & M_CORE, "DISP_W");
                end
                default: begin
                    if (v[0]) begin                            // LEDs commandées par le programme
                        wr(A_LEDS, {9'd0, 1'b1, v[6:1]}); sh_leds = {9'd0, 1'b1, v[6:1]};
                        rdchk(A_LEDS, sh_leds, 16'h007F & M_CORE, "GFX_LEDS");
                        if (CORE_REGS && !EXPECT_FAIL) begin
                            repeat (8) @(negedge clk);
                            if (g_leds !== v[6:1]) fail("broches leds != GFX_LEDS[5:0] (allumee = 1)");
                        end
                    end else begin
                        rdchk(A_ID, 16'h6F01, 16'hFFFF, "GFX_ID");
                        rdchk(A_STAT, STAT_EX, STAT_M, "GFX_STAT");
                    end
                end
            endcase
        end
        bf_rand = 0; bus_free = 1;
        rdchk(A_CNT, n_pk[15:0] + 16'd1, 16'hFFFF, "GFX_CNT apres la boucle aleatoire");
        rdchk(A_ERR, 16'h0000, 16'hFFFF, "GFX_ERR apres la boucle aleatoire");

        // ---- 3. écritures postées : 8 de suite sans attente (bus libre) ----
        burst_ok = 1;
        for (k = 0; k < 8; k = k + 1) begin
            wr(A_TEST, 16'h7700 + k);
            if (stall0 !== 1'b0 || stall_cycles != 1) burst_ok = 0;
        end
        if (!burst_ok) fail("une des 8 ecritures postees a fait attendre le CPU");
        rdchk(A_TEST, 16'h7707, 16'hFFFF, "GFX_TEST apres 8 ecritures postees");

        if (SPECIAL) begin
            // ---- 4. FIFO de 8 pleine : bus_free = 0, 8 écritures sans attente, la 9e attend ----
            @(negedge clk); bus_free = 0;
            t0 = 0; while (on_bus && t0 < 200) begin @(negedge clk); t0 = t0 + 1; end
            burst_ok = 1;
            for (k = 0; k < 8; k = k + 1) begin
                wr(A_TEST, 16'h8800 + k);
                if (stall0 !== 1'b0 || stall_cycles != 1) burst_ok = 0;
            end
            if (!burst_ok) fail("FIFO : une des 8 premieres ecritures a attendu");
            if (on_bus || req_o) fail("FIFO : un paquet est parti alors que bus_free = 0");
            fork
                begin
                    wr(A_TEST, 16'h8808);                       // la 9e
                    if (stall0 !== 1'b1) fail("FIFO : la 9e ecriture n'a pas fait attendre le CPU dans son cycle");
                    if (stall_cycles < 60) fail("FIFO : la 9e ecriture est passee avant que le bus soit libre");
                    if (stall_cycles > 60 + 40) fail("FIFO : la 9e ecriture a attendu trop longtemps apres bus_free = 1");
                end
                begin
                    repeat (62) @(negedge clk);
                    if (!stall) fail("FIFO : stall est retombe alors que la FIFO est pleine et le bus pris");
                    bus_free = 1;
                end
            join
            rdchk(A_TEST, 16'h8808, 16'hFFFF, "GFX_TEST apres la FIFO pleine (derniere ecrite)");

            // ---- 5. ordre : écritures postées dans le domaine du cœur puis lecture immédiate ----
            wr(A_WIN, 16'h0123); wr(A_DISP, 16'h0005); wr(A_WIN, 16'h0321);
            rdchk(A_WIN,  16'h0321, 16'h03FF & M_CORE, "GWIN_BANK : la lecture voit la derniere ecriture");
            rdchk(A_DISP, 16'h0005, 16'h000F & M_CORE, "GFX_DISP : la lecture voit l'ecriture postee");
            wr(A_DISP, 16'h0000);

            // ---- 6. paquets mal formés : comptés dans GFX_ERR, sans ACK, la liaison repart ----
            wr(A_TEST, 16'h5AA5);
            rdchk(A_TEST, 16'h5AA5, 16'hFFFF, "GFX_TEST avant les paquets mal formes");
            acc(0, A_CNT, 0, rd); cnt_b = rd;
            t0 = 0; while ((on_bus || stall) && t0 < 200) begin @(negedge clk); t0 = t0 + 1; end
            repeat (4) @(negedge clk);
            inject(1, 3);                                      // écriture de 3 octets
            inject(0, 3);                                      // lecture de 3 octets
            inject(1, 2);                                      // écriture de 2 octets
            inject(0, 1);                                      // lecture de 1 octet
            inject(1, 5);                                      // écriture de 5 octets
            inject(0, 4);                                      // lecture de 4 octets
            rdchk(A_ERR, 16'd6, 16'hFFFF, "GFX_ERR apres 6 paquets mal formes");
            rdchk(A_TEST, 16'h5AA5, 16'hFFFF, "GFX_TEST intact apres les paquets mal formes");
            rdchk(A_CNT, cnt_b + 16'd3, 16'hFFFF, "GFX_CNT : les paquets mal formes ne comptent pas");
            wr(A_TEST, 16'hC3C3);
            rdchk(A_TEST, 16'hC3C3, 16'hFFFF, "la liaison repart apres les paquets mal formes");

            // ---- 6b. parasites courts sur RST_N (vus sur les vraies cartes, §28.6) : la carte ne doit PAS être remise à zéro ----
            //  40 parasites de 1 à 150 ns, à des instants différents, pendant des lectures ; témoins dans les deux domaines.
            wr(A_TEST, 16'h5AA5); wr(A_WIN, 16'h0155);
            for (k = 0; k < 40; k = k + 1) begin
                fork
                    begin #(3.7 * k); rst_par = 1; #((k % 4 == 0) ? 1.0 : (k % 4 == 1) ? 8.0 : (k % 4 == 2) ? 40.0 : 150.0); rst_par = 0; end
                    rdchk(A_TEST, 16'h5AA5, 16'hFFFF, "GFX_TEST garde sa valeur malgre un parasite sur RST_N");
                join
                @(negedge clk);
                rdchk(A_WIN, 16'h0155, 16'h03FF, "GWIN_BANK garde sa valeur malgre un parasite sur RST_N");
            end
            rdchk(A_CNT, n_pk[15:0] + 16'd1, 16'hFFFF, "GFX_CNT ne revient pas a 0 sur un parasite de RST_N");
            wr(A_WIN, 16'h0000);

            // ---- 7. bus_rst_n = 0 pendant le trafic : registres du bus et du cœur aux valeurs de reset ----
            //  8 écritures (registres du cœur et du bus) entassées dans la FIFO (bus_free = 0), puis le bus est rendu :
            //  3 paquets passent, le reset tombe au milieu du 4e (2 cycles après sa montée de REQ).
            @(negedge clk); bus_free = 0;
            t0 = 0; while (on_bus && t0 < 200) begin @(negedge clk); t0 = t0 + 1; end
            for (k = 0; k < 8; k = k + 1)
                wr((k % 4 == 0) ? A_WIN : (k % 4 == 1) ? A_DISP : (k % 4 == 2) ? A_TEST : A_H, 16'h0155 + k);
            @(negedge clk); bus_free = 1;
            k = 0; t0 = 0;                                 // 4e montée de REQ (au plus 400 cycles)
            while (k < 4 && t0 < 400) begin
                @(negedge clk); t0 = t0 + 1;
                if (req_o && !req_last2) k = k + 1;
                req_last2 = req_o;
            end
            if (k < 4) fail("les ecritures entassees ne sont pas parties quand bus_free est revenu a 1");
            repeat (2) @(negedge clk);
            quiet = 1; rst_n = 0; n_pk = 0;                // reset de la carte CPU (pont et carte graphique) au milieu d'un paquet
            repeat (25) @(negedge clk);
            rst_n = 1;
            t0 = 0;
            while (!stat[0] && t0 < 20000) begin @(negedge clk); t0 = t0 + 1; end
            if (!stat[0]) fail("la carte n'est plus prete apres le reset du bus");
            repeat (50) @(negedge clk);
            if (stat !== 2'b01) fail("stat apres le reset du bus != 01");
            quiet = 0;
            check_reset_values(0);
            wr(A_TEST, 16'h0FF0);
            rdchk(A_TEST, 16'h0FF0, 16'hFFFF, "la liaison repart apres le reset du bus");
        end

        // ---- 8. bilan ----
        rdchk(A_CNT, n_pk[15:0] + 16'd1, 16'hFFFF, "GFX_CNT a la fin");
        rdchk(A_ERR, 16'h0000, 16'hFFFF, "GFX_ERR a la fin");
        if (stat !== 2'b01) fail("stat a la fin != 01 (carte prete, aucun delai depasse)");
        stat_clr = 1; @(negedge clk); stat_clr = 0;
        if (stat !== 2'b01) fail("stat apres stat_clr != 01");
        if (nchk != 0) errs = errs + nchk;
        if (nviol != 0) begin
            if (!EXPECT_FAIL) $display("  [g%0d] ERREUR : %0d violation(s) d'établissement/maintien", SEED, nviol);
            errs = errs + nviol;
        end
        done = 1;
    end
endmodule


module tb_glink;
    reg clk = 0;
    always #19.8413 clk = ~clk;           // 25,2 MHz : clk_pix de la carte CPU
    wire [6:0]  d;
    wire [31:0] e [0:6];
    wire [31:0] n [0:6];
    //              DCLK  DFWD  DBACK  TCORE     CORE_HZ     TPIXG    720P  NTR  SEED  FAIL  SPECIAL
    glink_harness #( 2.0,  2.0,  2.0, 13.4680, 74_250_000, 13.4711,   1,  600,   1,   0,    1) h0 (clk, d[0], e[0], n[0]);
    glink_harness #( 5.0,  5.0,  5.0, 18.5185, 54_000_000, 13.4690,   1,  600,   2,   0,    1) h1 (clk, d[1], e[1], n[1]);
    glink_harness #(10.0, 10.0, 10.0, 13.4673, 74_250_000, 39.6800,   0,  600,   3,   0,    0) h2 (clk, d[2], e[2], n[2]);
    glink_harness #(15.0, 15.0, 15.0, 18.5190, 54_000_000, 39.6850,   0,  600,   4,   0,    1) h3 (clk, d[3], e[3], n[3]);
    glink_harness #( 3.0, 12.0,  8.0, 13.4688, 74_250_000, 13.4700,   1,  600,   5,   0,    0) h4 (clk, d[4], e[4], n[4]);
    glink_harness #(12.0,  4.0, 14.0, 18.5180, 54_000_000, 13.4705,   1,  400,   6,   0,    1) h5 (clk, d[5], e[5], n[5]);
    glink_harness #( 5.0,  5.0,  5.0, 13.4680, 74_250_000, 13.4711,   1,  100,   7,   1,    0) h6 (clk, d[6], e[6], n[6]);

    integer i, bad = 0, total = 0;
    initial begin
        $timeformat(-9, 1, " ns", 1);
        $display("tb_glink : 6 réglages (fils 2 à 15 ns, clk_core 74,25 / 54 MHz, 720p / 480p) + 1 réglage piégé (AD[3] coupé)");
        wait (&d);
        for (i = 0; i < 7; i = i + 1) begin
            total = total + n[i];
            if (i == 6) begin
                $display("  réglage %0d (fil AD[3] coupé, DOIT échouer) : %0d erreur(s) sur %0d transactions %0s",
                         i, e[i], n[i], (e[i] != 0) ? "-> echoue bien" : "-> N ECHOUE PAS (controles aveugles ?)");
                if (e[i] == 0) bad = bad + 1;
            end else begin
                $display("  réglage %0d : %0d erreur(s) sur %0d transactions", i, e[i], n[i]);
                if (e[i] != 0) bad = bad + 1;
            end
        end
        if (bad == 0) $display("OK tb_glink : %0d transactions, 6 réglages justes, le réglage piégé est détecté", total);
        else          $display("ECHEC tb_glink : %0d réglage(s) en défaut", bad);
        $finish;
    end
    initial begin #40_000_000; $display("ECHEC tb_glink : délai de simulation dépassé"); $finish; end
endmodule


// =============================================================================
//  tb_glink_absent : le pont seul, carte absente (RDY_N = 1 par le tirage interne)
// =============================================================================
module tb_glink_absent;
    reg clk = 0, rst_n = 0;
    always #19.8413 clk = ~clk;
    reg         start_rd = 0, start_wr = 0, stat_clr = 0, bus_free = 1;
    reg  [15:0] addr = 0, wdata = 0;
    wire        stall, rfail, on_bus, req_o, we_o, ad_oe;
    wire [15:0] rdata;
    wire [1:0]  stat;
    wire [7:0]  ad_o;
    im1r_gbridge br (                     // paramètres par défaut : GTIMEOUT = 65 535 (aucune attente ne doit l'atteindre)
        .clk(clk), .rst_n(rst_n),
        .start_rd(start_rd), .start_wr(start_wr), .addr(addr), .wdata(wdata),
        .stall(stall), .rdata(rdata), .rfail(rfail), .stat(stat), .stat_clr(stat_clr),
        .bus_free(bus_free), .on_bus(on_bus),
        .req_o(req_o), .we_o(we_o), .ad_o(ad_o), .ad_oe(ad_oe),
        .ad_i(8'hFF), .ack_i(1'b0), .rdy_n_i(1'b1)
    );
    integer err = 0, cyc = 0, last_req = -10, stall_cycles, k, nbus = 0;
    reg     stall0;
    reg [15:0] rd;
    always @(negedge clk) cyc = cyc + 1;
    always @(posedge clk) if (rst_n && (req_o || ad_oe || on_bus)) nbus = nbus + 1;
    task acc(input w, input [15:0] a, input [15:0] wd, output [15:0] rd);
        begin
            @(negedge clk);
            while (cyc - last_req < 3) @(negedge clk);
            start_rd = !w; start_wr = w; addr = a; wdata = wd; last_req = cyc;
            #1 stall0 = stall;
            @(negedge clk);
            start_rd = 0; start_wr = 0;
            #1 stall_cycles = 1;
            while (stall && stall_cycles < 100000) begin @(negedge clk); stall_cycles = stall_cycles + 1; end
            rd = rdata;
        end
    endtask
    task e(input [8*96-1:0] what); begin err = err + 1; if (err <= 8) $display("  ERREUR %0s (t = %0t)", what, $time); end endtask
    initial begin
        $timeformat(-9, 1, " ns", 1);
        #200 rst_n = 1;
        repeat (20) @(negedge clk);
        if (stat !== 2'b00) e("stat != 00 sans carte");
        // écritures : jetées sans attente, même avec bus_free = 0 (et plus que la FIFO de 8)
        for (k = 0; k < 40; k = k + 1) begin
            bus_free = k[3];
            acc(1, 16'hF0A5, 16'h1000 + k, rd);
            if (stall0 !== 1'b0 || stall_cycles != 1) e("ecriture vers une carte absente : le CPU a attendu");
        end
        bus_free = 1;
        // lectures : 0x0000 et rfail = 1 au cycle suivant
        for (k = 0; k < 20; k = k + 1) begin
            acc(0, (k & 1) ? 16'hF0A0 : 16'hF0A1, 16'h0000, rd);
            if (stall_cycles != 1) e("lecture vers une carte absente : plus d'un cycle d'attente");
            if (rd !== 16'h0000) e("lecture vers une carte absente != 0x0000");
            if (rfail !== 1'b1) e("lecture vers une carte absente : rfail != 1");
        end
        // écriture puis lecture immédiate : la lecture n'attend pas l'écriture jetée
        acc(1, 16'hF0A8, 16'h0001, rd);
        acc(0, 16'hF0A8, 16'h0000, rd);
        if (stall_cycles != 1 || rd !== 16'h0000) e("ecriture puis lecture sans carte");
        @(negedge clk) stat_clr = 1; @(negedge clk) stat_clr = 0;
        repeat (5) @(negedge clk);
        if (stat !== 2'b00) e("stat != 00 a la fin");
        if (nbus != 0) e("le pont a touche au bus (REQ, AD ou on_bus) sans carte");
        if (err == 0) $display("OK tb_glink_absent : écritures jetées sans attente, lectures 0x0000 + rfail au cycle suivant, bus jamais pris, stat = 00");
        else          $display("ECHEC tb_glink_absent : %0d erreur(s)", err);
        $finish;
    end
    initial begin #2_000_000; $display("ECHEC tb_glink_absent : délai de simulation dépassé (le pont attend une carte absente ?)"); $finish; end
endmodule


// =============================================================================
//  tb_glink_timeout : carte présente (RDY_N = 0) mais muette, puis cœur de la carte arrêté (rapport 16 §5.2)
// =============================================================================
//  « Muette » : le banc coupe REQ vers la carte (elle ne voit rien) et ACK / AD vers la carte CPU. RDY_N reste à 0.
//  « Cœur arrêté » : clk_core ne bat plus (le cœur ne répond pas, comme une lecture qui attendrait la SDRAM) ; la
//  liaison (bus_clk) continue. Règles vérifiées (§5.2, version du 15/12) :
//    - pont : GTIMEOUT = 1 023 ; au-delà, lecture 0x0000, stat[1] collant, et la FIFO d'écritures postées est VIDÉE
//      (un accès n'attend jamais plus d'un délai plus le paquet en cours) ;
//    - carte : si la réponse (ACK ou donnée) n'a pas commencé 768 cycles après la chute de REQ, l'esclave abandonne et
//      reste muet (pas d'ACK tardif, pas de donnée tardive, l'écriture abandonnée n'est pas faite) ; une réponse prête
//      avant 768 cycles est donnée (pas d'abandon trop tôt) ;
//    - FIFO asynchrone bus → cœur pleine (cœur arrêté) : les écritures acceptées (ACK) sont toutes faites, dans l'ordre,
//      une seule fois, quand le cœur repart (vu sur les broches leds via GFX_LEDS).
module tb_glink_timeout;
    localparam GT = 1023;                 // GTIMEOUT du rapport 16 §5.2 (40 µs)
    localparam WAITC = 768;               // délai de la carte (§5.2)
    localparam real D = 5.0;
    reg clk = 0, clk_core = 0, clk_pg = 0, rst_n = 0, rst_loc_n = 0;
    always #19.8413 clk = ~clk;
    real hcore = 6.7340;                  // demi-période de clk_core (×10 pendant l'essai 8e)
    always #(hcore > 0.0 ? hcore : 6.7340) clk_core = ~clk_core;
    always #6.7357 clk_pg = ~clk_pg;
    reg  core_stop = 0;                   // changé seulement quand clk_core = 0 (pas d'impulsion tronquée)
    reg  br_rst_x = 1;                    // 0 : remet à zéro le pont SEUL (le maître abandonne plus tôt, étape 8d)
    wire clk_core_g = clk_core & ~core_stop;
    reg         start_rd = 0, start_wr = 0, stat_clr = 0, bus_free = 1, mute = 0;
    reg  [15:0] addr = 0, wdata = 0;
    wire        stall, rfail, on_bus, req_o, we_o, ad_oe, ack_cpu, rdy_n_cpu;
    wire [15:0] rdata;
    wire [1:0]  stat;
    wire [7:0]  ad_o;
    tri1 [7:0]  bus_cpu;
    im1r_gbridge #(.GTIMEOUT(GT)) br (
        .clk(clk), .rst_n(rst_n & br_rst_x),
        .start_rd(start_rd), .start_wr(start_wr), .addr(addr), .wdata(wdata),
        .stall(stall), .rdata(rdata), .rfail(rfail), .stat(stat), .stat_clr(stat_clr),
        .bus_free(bus_free), .on_bus(on_bus),
        .req_o(req_o), .we_o(we_o), .ad_o(ad_o), .ad_oe(ad_oe),
        .ad_i(bus_cpu), .ack_i(ack_cpu), .rdy_n_i(rdy_n_cpu)
    );
    wire [7:0] cpu_drv = ad_oe ? ad_o : 8'hzz;
    assign bus_cpu = cpu_drv;
    wire g_clk, g_rst_n, g_req, g_we;
    wire [7:0] cpu_drv_at_g;
    assign #(D) g_clk = ~clk;
    assign #(D) g_rst_n = rst_n;
    assign #(D) g_req = req_o & ~mute;
    assign #(D) g_we  = we_o & ~mute;
    assign #(D) cpu_drv_at_g = mute ? 8'hzz : cpu_drv;
    tri1 [7:0] bus_g;
    assign bus_g = cpu_drv_at_g;
    wire [7:0] g_ad_o;
    wire       g_ad_oe, g_ack, g_rdy_n;
    wire [5:0] g_leds;
    wire [7:0] g_drv = g_ad_oe ? g_ad_o : 8'hzz;
    assign bus_g = g_drv;
    im1gfx_core #(.VIDEO_720P(1), .SIM_PETIT(1), .SELFTEST_WORDS(64)) g (
        .bus_clk(g_clk), .bus_rst_n(g_rst_n), .bus_req(g_req), .bus_we(g_we),
        .bus_ad_i(bus_g), .bus_ad_o(g_ad_o), .bus_ad_oe(g_ad_oe), .bus_ack(g_ack), .bus_rdy_n(g_rdy_n),
        .clk_core(clk_core_g), .clk_pix(clk_pg), .rst_loc_n(rst_loc_n),
        .pll_vid_lock(1'b1), .pll_core_lock(1'b1),
        .tmds_r(), .tmds_g(), .tmds_b(), .dbg_rgb(), .dbg_de(), .dbg_hs(), .dbg_vs(),
        .sd_cke(), .sd_cs_n(), .sd_ras_n(), .sd_cas_n(), .sd_we_n(), .sd_addr(), .sd_ba(), .sd_dqm(),
        .sd_dq_i(32'd0), .sd_dq_o(), .sd_dq_oe(), .leds(g_leds)
    );
    wire [7:0] g_drv_at_cpu;
    assign #(D) g_drv_at_cpu = mute ? 8'hzz : g_drv;
    assign bus_cpu = g_drv_at_cpu;
    wire ack_back;
    assign #(D) ack_back = g_ack;
    assign #(D) rdy_n_cpu = g_rdy_n;
    assign ack_cpu = mute ? 1'b0 : ack_back;

    integer err = 0, cyc = 0, last_req = -10, stall_cycles, k, t0, onb = 0, onb_max = 0;
    reg     stall0;
    reg [15:0] rd, rd2, rd2x;
    always @(negedge clk) cyc = cyc + 1;
    // un paquet ne garde jamais le bus plus d'un délai maximum (+ la durée du paquet)
    reg req_prev = 0;
    always @(posedge clk) begin
        #0.5 onb = (req_o && !req_prev) ? 1 : (on_bus ? onb + 1 : 0);
        req_prev = req_o;
        if (onb > onb_max) onb_max = onb;
    end
    // ---- carte : jamais de réponse (ACK ou AD) qui commence plus de 768 cycles après la chute de REQ (vue à ses broches) ----
    integer since_req = 0, n_late = 0, late_max = 0;
    reg     g_resp_prev = 0;
    always @(posedge g_clk) begin
        if (g_req) since_req = 0; else since_req = since_req + 1;
        if ((g_ack || g_ad_oe) && !g_resp_prev && !g_req && since_req > WAITC + 2) begin
            n_late = n_late + 1;
            if (since_req > late_max) late_max = since_req;
        end
        g_resp_prev = g_ack || g_ad_oe;
    end
    // ---- ACK vus par la carte CPU (étape 9) ----
    integer n_ack = 0;
    reg     count_ack = 0;
    always @(posedge ack_cpu) if (count_ack) n_ack = n_ack + 1;
    // ---- valeurs successives des broches leds (étape 9) ----
    reg     rec_leds = 0;
    integer n_seq = 0;
    reg [5:0] seq [0:63];
    always @(g_leds) if (rec_leds && n_seq < 64) begin seq[n_seq] = g_leds; n_seq = n_seq + 1; end

    task acc(input w, input [15:0] a, input [15:0] wd, output [15:0] rd);
        begin
            @(negedge clk);
            while (cyc - last_req < 3) @(negedge clk);
            start_rd = !w; start_wr = w; addr = a; wdata = wd; last_req = cyc;
            #1 stall0 = stall;
            @(negedge clk);
            start_rd = 0; start_wr = 0;
            #1 stall_cycles = 1;
            while (stall && stall_cycles < 200000) begin @(negedge clk); stall_cycles = stall_cycles + 1; end
            rd = rdata;
        end
    endtask
    task e(input [8*100-1:0] what); begin err = err + 1; if (err <= 12) $display("  ERREUR %0s (t = %0t)", what, $time); end endtask
    task sclr; begin @(negedge clk) stat_clr = 1; @(negedge clk) stat_clr = 0; end endtask
    task stop_core;  begin @(negedge clk_core) core_stop = 1; end endtask
    task start_core; begin @(negedge clk_core) core_stop = 0; end endtask
    task wait_idle;                       // le pont n'a plus rien à envoyer : 50 cycles de suite sans paquet
        integer q, t;
        begin
            q = 0; t = 0;
            while (q < 50 && t < 40 * GT) begin @(negedge clk); t = t + 1; q = (on_bus || stall) ? 0 : q + 1; end
        end
    endtask
    // lecture pendant laquelle le cœur est arrêté, puis relancé N cycles après la chute de REQ (N < 0 : pas relancé)
    task rd_core_late(input [15:0] a, input integer n, output [15:0] rd);
        begin
            stop_core;
            fork
                acc(0, a, 0, rd);
                if (n >= 0) begin
                    wait (req_o === 1'b1); wait (req_o === 1'b0);
                    repeat (n) @(negedge clk);
                    start_core;
                end
            join
        end
    endtask

    initial begin
        $timeformat(-9, 1, " ns", 1);
        #300 rst_loc_n = 1;
        #400 rst_n = 1;
        t0 = 0; while (!stat[0] && t0 < 20000) begin @(negedge clk); t0 = t0 + 1; end
        repeat (50) @(negedge clk);
        if (stat !== 2'b01) e("stat != 01 avant le test (carte pas prete ?)");
        acc(0, 16'hF0A0, 0, rd); if (rd !== 16'h6F01) e("GFX_ID avant le test");

        // 1. lecture vers une carte muette
        mute = 1;
        acc(0, 16'hF0A0, 0, rd);
        $display("  1. lecture, carte muette : %0d cycles d'attente (GTIMEOUT = %0d), valeur %h, rfail = %b", stall_cycles, GT, rd, rfail);
        if (stall0 !== 1'b1) e("lecture : stall != 1 dans le cycle de la demande");
        if (stall_cycles < GT || stall_cycles > GT + 40) e("lecture : attente hors de [GTIMEOUT, GTIMEOUT + 40]");
        if (rd !== 16'h0000) e("lecture apres delai depasse != 0x0000");
        if (rfail !== 1'b1) e("rfail != 1 apres un delai depasse");
        if (stat !== 2'b11) e("stat != 11 apres le delai depasse");
        // 2. stat[1] est collant
        repeat (500) @(negedge clk);
        if (stat[1] !== 1'b1) e("stat[1] est retombe tout seul");
        // 3. écriture postée vers la carte muette, puis lecture : au plus 2 délais
        acc(1, 16'hF0A5, 16'h1234, rd);
        if (stall0 !== 1'b0 || stall_cycles != 1) e("ecriture postee vers une carte muette : le CPU a attendu");
        acc(0, 16'hF0A5, 0, rd);
        $display("  3. écriture puis lecture, carte muette : %0d cycles", stall_cycles);
        if (stall_cycles > 2 * GT + 80) e("ecriture + lecture : plus de 2 delais maximum");
        if (rd !== 16'h0000) e("lecture derriere une ecriture perdue != 0x0000");
        // 4. stat_clr pendant que la carte est muette
        sclr;
        if (stat !== 2'b01) e("stat_clr n'a pas remis stat[1] a 0");
        // 5. 9 écritures (FIFO pleine) puis une lecture : la FIFO est vidée au premier délai dépassé (§5.2)
        for (k = 0; k < 9; k = k + 1) acc(1, 16'hF0A5, 16'h2000 + k, rd);
        $display("  5. 9e écriture vers une carte muette : %0d cycles d'attente", stall_cycles);
        if (stall_cycles > GT + 60) e("9e ecriture : attente de plus d'un delai maximum");
        acc(0, 16'hF0A0, 0, rd);
        $display("  5. lecture derrière 8 écritures postées : %0d cycles = %0d délai(s) (au plus 2 si la FIFO est vidée)",
                 stall_cycles, (stall_cycles + GT / 2) / GT);
        if (stall_cycles > 2 * (GT + 40)) e("lecture derriere la FIFO : plus de 2 delais -> FIFO pas videe apres un delai depasse (16 par.5.2)");
        if (rd !== 16'h0000) e("lecture != 0x0000");
        if (stat[1] !== 1'b1) e("stat[1] != 1 apres de nouveaux delais depasses");
        if (onb_max > GT + 40) e("un paquet a garde le bus plus d'un delai maximum");
        // 6. la carte reparle : la liaison repart, stat[1] reste à 1 jusqu'à stat_clr
        mute = 0;
        repeat (50) @(negedge clk);
        acc(0, 16'hF0A0, 0, rd);
        if (rd !== 16'h6F01 || rfail !== 1'b0) e("GFX_ID apres le retour de la carte");
        if (stat !== 2'b11) e("stat[1] doit rester a 1 jusqu'a stat_clr");
        sclr;
        if (stat !== 2'b01) e("stat != 01 apres stat_clr");
        acc(1, 16'hF0A5, 16'hA55A, rd);
        acc(0, 16'hF0A5, 0, rd);
        if (rd !== 16'hA55A) e("GFX_TEST apres le retour de la carte");

        // 7. vidage observable : 5 écritures postées vers la carte muette ; elle reparle juste après le 1er délai.
        //    FIFO vidée → aucune des 4 suivantes n'arrive : GFX_TEST garde 0x600D.
        acc(1, 16'hF0A5, 16'h600D, rd);
        acc(0, 16'hF0A5, 0, rd);
        if (rd !== 16'h600D) e("GFX_TEST = 0x600D avant l'essai de vidage");
        mute = 1;
        for (k = 0; k < 5; k = k + 1) acc(1, 16'hF0A5, 16'h3000 + k, rd);
        t0 = 0; while (!stat[1] && t0 < 3 * GT) begin @(negedge clk); t0 = t0 + 1; end
        @(negedge clk) mute = 0;
        wait_idle;
        acc(0, 16'hF0A5, 0, rd);
        $display("  7. GFX_TEST après le délai et le retour de la carte : %h (0x600D si la FIFO a été vidée)", rd);
        if (rd !== 16'h600D) e("ecritures postees envoyees apres un delai depasse : la FIFO n'a pas ete videe (16 par.5.2)");
        sclr;

        // 8. cœur arrêté : la carte abandonne après 768 cycles et reste muette ; réponse tardive jetée
        acc(1, 16'hF0A8, 16'h0111, rd);                 // GWIN_BANK
        acc(0, 16'hF0A8, 0, rd);
        if (rd !== 16'h0111) e("GWIN_BANK = 0x0111 avant l'essai du coeur arrete");
        acc(0, 16'hF0A7, 0, rd2);                       // GFX_ERR avant : les 6 abandons de 8a, 8b, 8d, 8e (×3) y seront comptés (§6.2)
        //   8a. cœur arrêté pendant toute la lecture : lecture 0, et la carte sert encore ses registres du bus
        rd_core_late(16'hF0A8, -1, rd);
        $display("  8a. lecture, cœur arrêté : %0d cycles, valeur %h, stat = %b", stall_cycles, rd, stat);
        if (rd !== 16'h0000 || stat[1] !== 1'b1) e("lecture d'un registre du coeur, coeur arrete : 0x0000 et stat[1] = 1 attendus");
        acc(0, 16'hF0A0, 0, rd);                        // GFX_ID (domaine du bus), cœur toujours arrêté
        if (rd !== 16'h6F01) e("GFX_ID illisible pendant que le coeur est arrete (l'esclave n'a pas abandonne)");
        start_core;
        repeat (300) @(negedge clk);                    // la réponse tardive du cœur arrive : elle doit être jetée
        sclr;
        acc(1, 16'hF0A8, 16'h0222, rd);
        acc(0, 16'hF0A8, 0, rd);
        if (rd !== 16'h0222) e("GWIN_BANK apres une lecture abandonnee : reponse perimee rendue a la lecture suivante");
        if (stat !== 2'b01) e("stat != 01 apres l'essai 8a");
        //   8b. le cœur repart 850 cycles après la chute de REQ : trop tard (> 768), la carte doit rester muette
        rd_core_late(16'hF0A8, 850, rd);
        $display("  8b. cœur relancé à +850 cycles : valeur %h, stat = %b (attendu 0000 et 11 : carte muette après 768 cycles)", rd, stat);
        if (rd !== 16'h0000 || stat[1] !== 1'b1) e("la carte a repondu plus de 768 cycles apres la chute de REQ (16 par.5.2)");
        repeat (300) @(negedge clk);
        sclr;
        acc(0, 16'hF0A8, 0, rd);
        if (rd !== 16'h0222) e("GWIN_BANK apres l'essai 8b");
        //   8c. le cœur repart 500 cycles après la chute de REQ : à temps, la réponse doit venir
        rd_core_late(16'hF0A8, 500, rd);
        $display("  8c. cœur relancé à +500 cycles : valeur %h, stat = %b (attendu 0222 et 01)", rd, stat);
        if (rd !== 16'h0222 || stat !== 2'b01) e("reponse prete avant 768 cycles non donnee (abandon trop tot)");
        //   8d. le maître abandonne plus tôt (pont remis à zéro seul pendant l'attente) : la carte, qui attend encore le
        //       cœur, voit REQ remonter et sert le nouveau paquet (§12.2)
        stop_core;
        fork
            acc(0, 16'hF0A8, 0, rd);
            begin
                wait (req_o === 1'b1); wait (req_o === 1'b0);
                repeat (100) @(negedge clk);
                br_rst_x = 0; @(negedge clk); br_rst_x = 1;
            end
        join
        t0 = 0; while (!stat[0] && t0 < 100) begin @(negedge clk); t0 = t0 + 1; end
        acc(0, 16'hF0A0, 0, rd);
        $display("  8d. GFX_ID lu pendant que la carte attend encore le cœur : %h (attendu 6f01)", rd);
        if (rd !== 16'h6F01) e("nouveau paquet pendant l'attente du coeur : la carte n'a pas abandonne la lecture en cours (12.2)");
        start_core;
        repeat (300) @(negedge clk);
        sclr;
        //   8e. réponse périmée : lecture n°1 abandonnée (cœur arrêté : le cœur rendra plus tard l'ANCIENNE valeur), 4 écritures
        //       postées (elles attendent dans la FIFO asynchrone), puis lecture n°2 : elle doit rendre la dernière valeur
        //       écrite, quel que soit le moment où le cœur repart : (k = 0) avant la n°2, la réponse périmée arrive pendant
        //       que l'esclave est au repos ; (k = 1, 2) 20 ou 300 cycles après la chute de REQ de la n°2, elle arrive pendant
        //       que la n°2 attend. Pendant l'essai le cœur tourne 10 fois moins vite (≈ 7,4 MHz ; le passage d'horloge ne
        //       dépend pas du rapport des fréquences) : entre la réponse périmée et celle de la n°2, il traite les 4
        //       écritures (≥ 5 cycles ≈ 0,7 µs ≈ 17 cycles de bus), donc le domaine du bus a le temps de prendre la réponse
        //       périmée si elle n'est pas jetée (sans ce ralentissement, le registre de réponse contenait déjà la bonne
        //       valeur quand le domaine du bus le lisait : défaut masqué par hasard).
        hcore = 67.340;
        for (k = 0; k < 3; k = k + 1) begin
            rd_core_late(16'hF0A8, -1, rd);             // n°1 : délai dépassé, la carte abandonne
            for (t0 = 1; t0 <= 4; t0 = t0 + 1) acc(1, 16'hF0A8, 16'h0300 + 16'h10 * k + t0, rd);
            wait_idle;
            if (k == 0) begin
                start_core;
                repeat (300) @(negedge clk);
                acc(0, 16'hF0A8, 0, rd);
            end else
                fork
                    acc(0, 16'hF0A8, 0, rd);
                    begin
                        wait (req_o === 1'b1); wait (req_o === 1'b0);
                        repeat (k == 1 ? 20 : 300) @(negedge clk);
                        start_core;
                    end
                join
            rd2x = 16'h0304 + 16'h10 * k;               // attendu : la dernière écriture
            if (k == 0)      $display("  8e. coeur relance avant la lecture 2 : lecture 2 = %h (attendu %h ; reponse perimee de la 1 : 0222)", rd, rd2x);
            else if (k == 1) $display("  8e. coeur relance a +20 cycles : lecture 2 = %h (attendu %h ; reponse perimee de la 1 : 0304)", rd, rd2x);
            else             $display("  8e. coeur relance a +300 cycles : lecture 2 = %h (attendu %h ; reponse perimee de la 1 : 0314)", rd, rd2x);
            if (rd !== rd2x) e("reponse en retard d'une lecture abandonnee rendue a la lecture suivante");
            repeat (50) @(negedge clk);
            sclr;
        end
        hcore = 6.7340;
        acc(0, 16'hF0A7, 0, rd);
        $display("  8. GFX_ERR : +%0d pendant les essais 8a-8e (attendu +6 : transactions abandonnées par la carte)", rd - rd2);
        if (rd - rd2 !== 16'd6) e("GFX_ERR ne compte pas les 6 transactions abandonnees par la carte (6.2)");

        // 9. FIFO asynchrone pleine, cœur arrêté : chaque écriture acceptée (ACK) est faite une fois, dans l'ordre
        acc(1, 16'hF0AF, 16'h007F, rd);                 // GFX_LEDS : [6] = 1, LEDs = 0x3F (repère)
        acc(0, 16'hF0AF, 0, rd);
        repeat (20) @(negedge clk);
        if (g_leds !== 6'h3F) e("broches leds != 0x3F apres GFX_LEDS = 0x7F");
        sclr;
        stop_core;
        n_ack = 0; count_ack = 1;
        for (k = 1; k <= 20; k = k + 1) acc(1, 16'hF0AF, 16'h0040 | k, rd);
        wait_idle;
        count_ack = 0;
        $display("  9. cœur arrêté : %0d écriture(s) sur 20 acceptées (ACK), stat = %b", n_ack, stat);
        if (n_ack == 20) $display("  NOTE : les 20 écritures ont été acceptées, cœur arrêté (FIFO asynchrone de 20 places ou plus ?)");
        if (n_ack == 0)  e("aucune ecriture acceptee alors que la FIFO asynchrone est vide");
        if (n_ack < 20 && stat[1] !== 1'b1) e("ecritures refusees mais stat[1] = 0");
        n_seq = 0; rec_leds = 1; count_ack = 1; k = n_ack; n_ack = 0;
        start_core;
        repeat (400) @(negedge clk);
        rec_leds = 0; count_ack = 0;
        if (n_ack != 0) e("ACK en retard apres le depart du coeur : ecriture acceptee apres l'abandon (16 par.5.2)");
        t0 = (n_seq != k);
        begin : chk_seq
            integer q;
            for (q = 0; q < n_seq && q < 64; q = q + 1) if (seq[q] !== q + 1) t0 = 1;
        end
        $display("  9. valeurs des LEDs après le départ du cœur : %0d (attendu 1 à %0d, une fois chacune, dans l'ordre)", n_seq, k);
        if (t0) e("ecritures acceptees perdues, doublees ou desordonnees dans la FIFO asynchrone");
        acc(1, 16'hF0AF, 16'h0000, rd);                 // LEDs d'état
        sclr;
        acc(0, 16'hF0A0, 0, rd);
        if (rd !== 16'h6F01 || stat !== 2'b01) e("GFX_ID / stat a la fin");

        if (n_late != 0) begin
            $display("  la carte a commencé %0d réponse(s) plus de 768 cycles après la chute de REQ (jusqu'à %0d cycles)", n_late, late_max);
            e("reponse de la carte apres 768 cycles (16 par.5.2)");
        end
        if (err == 0) $display("OK tb_glink_timeout : délai du pont (lecture 0x0000, stat[1] collant, FIFO vidée), carte muette après 768 cycles, FIFO asynchrone pleine sans perte");
        else          $display("ECHEC tb_glink_timeout : %0d erreur(s)", err);
        $finish;
    end
    initial begin #20_000_000; $display("ECHEC tb_glink_timeout : délai de simulation dépassé (le pont reste bloqué ?)"); $finish; end
endmodule


// =============================================================================
//  tb_glink_sys / tb_glink_sys_absent : le vrai CPU (im1r_top) + carte E/S + carte graphique sur le bus partagé
// =============================================================================
//  AD[7:0] et WE communs aux trois cartes ; REQ/ACK/RDY_N séparés : CPU 80/86/48 ↔ carte E/S, CPU 72/71/41 ↔ carte
//  graphique. Chaque carte voit le bus à ses broches, à travers des fils avec retards (modèle de tb_link.v).
//  Le CPU exécute exemples/gfx_link_sim.asm (`GLINK_PROG, défaut build/verif/gfx_link_prog.hex, à la place du moniteur).
//  Primitives Gowin du sommet de la carte CPU (rPLL, CLKDIV, OSER10, TLVDS_OBUF) : modèles de gfx/verif/gowin_prims_sim.v.
module glink_sys #(parameter GFX_PRESENT = 1) ();
    localparam real D = 6.0;
    localparam NLOOP = 100;              // = .equ NLOOP de exemples/gfx_link_sim.asm
    localparam NWIN  = 64;                 // mots par page dans l'essai de la fenêtre 0xE000 (= NWIN du programme)
    reg clk27 = 0, clk_core = 0, clk_pg = 0, rst_loc_n = 0;
    always #18.5185 clk27 = ~clk27;
    always #6.7340 clk_core = ~clk_core;
    always #6.7357 clk_pg = ~clk_pg;
    initial #500 rst_loc_n = 1;

    // ---------------- carte CPU ----------------
    wire       bus_clk, bus_rst_n, bus_we, req_es, req_gfx, ack_es, rdy_n_es, ack_gfx, rdy_n_gfx;
    tri1 [7:0] bus_cpu;
    wire       usb_dp, usb_dm;
    assign (weak0, highz1) usb_dp = 1'b0;
    assign (weak0, highz1) usb_dm = 1'b0;
    wire [5:0] cpu_led_n;
    im1r_top #(.MONITOR_HEX(`GLINK_PROG)) dut (
        .clk27(clk27), .s1(1'b0), .s2(1'b0), .led_n(cpu_led_n), .ws2812(), .uart_tx(), .uart_rx(1'b1),
        .sd_clk(), .sd_cmd(), .sd_dat0(1'b1), .sd_dat3(),
        .usb_dp(usb_dp), .usb_dm(usb_dm),
        .tmds_clk_p(), .tmds_clk_n(), .tmds_d_p(), .tmds_d_n(),
        .hp_bck(), .hp_ws(), .hp_din(), .pa_en(),
        .O_sdram_clk(), .O_sdram_cke(), .O_sdram_cs_n(), .O_sdram_cas_n(), .O_sdram_ras_n(), .O_sdram_wen_n(),
        .O_sdram_addr(), .O_sdram_ba(), .O_sdram_dqm(), .IO_sdram_dq(),
        .bus_clk(bus_clk), .bus_rst_n(bus_rst_n), .bus_we(bus_we), .bus_ad(bus_cpu),
        .bus_req_es(req_es), .bus_ack_es(ack_es), .bus_rdy_n_es(rdy_n_es),
        .bus_req_gfx(req_gfx), .bus_ack_gfx(ack_gfx), .bus_rdy_n_gfx(rdy_n_gfx)
    );
    wire [7:0] cpu_drv = dut.bus_ad_oe ? dut.bus_ad_o : 8'hzz;   // ce que la carte CPU conduit (fils internes de im1r_top)

    // ---------------- carte E/S (toujours présente) ----------------
    wire es_clk, es_rst_n, es_req, es_we, es_ack, es_rdy_n;
    assign #(D) es_clk = bus_clk;
    assign #(D) es_rst_n = bus_rst_n;
    assign #(D) es_req = req_es;
    assign #(D) es_we = bus_we;
    tri1 [7:0] bus_es;
    wire [7:0] cpu_drv_at_es;
    assign #(D) cpu_drv_at_es = cpu_drv;
    assign bus_es = cpu_drv_at_es;
    wire [5:0] es_led_n;
    im1es_top #(.USB_MS_TICKS(300), .USB_POLL_MS(2)) es (
        .clk27(clk27), .s1(1'b0), .s2(1'b0), .led_n(es_led_n), .ws2812(),
        .bus_clk(es_clk), .bus_rst_n(es_rst_n), .bus_we(es_we), .bus_ad(bus_es),
        .bus_req(es_req), .bus_ack(es_ack), .bus_rdy_n(es_rdy_n),
        .uart_tx(), .uart_rx(1'b1), .usb_dp(), .usb_dm(), .usb2_dp(), .usb2_dm(),
        .hp_bck(), .hp_ws(), .hp_din(), .pa_en()
    );
    wire [7:0] es_drv = es.u_core.ad_oe ? es.u_core.ad_o : 8'hzz;
    wire [7:0] es_drv_at_cpu;
    assign #(D) es_drv_at_cpu = es_drv;
    assign bus_cpu = es_drv_at_cpu;
    assign #(D) ack_es = es_ack;
    assign #(D) rdy_n_es = es_rdy_n;

    // ---------------- carte graphique ----------------
    wire [7:0] g_drv, g_drv_at_cpu, g_drv_at_es;
    wire       c_g;                      // collision vue aux broches de la carte graphique
    generate if (GFX_PRESENT) begin : g_gfx
        wire g_clk, g_rst_n, g_req, g_we, g_ack, g_rdy_n, g_ad_oe;
        wire [7:0] g_ad_o, cpu_drv_at_g, es_drv_at_g;
        assign #(D) g_clk = bus_clk;
        assign #(D) g_rst_n = bus_rst_n;
        assign #(D) g_req = req_gfx;
        assign #(D) g_we = bus_we;
        assign #(D) cpu_drv_at_g = cpu_drv;
        assign #(D) es_drv_at_g = es_drv;
        tri1 [7:0] bus_g;
        assign bus_g = cpu_drv_at_g;
        assign bus_g = es_drv_at_g;
        assign bus_g = g_drv;
        assign g_drv = g_ad_oe ? g_ad_o : 8'hzz;
        wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n, sd_dq_oe;
        wire [10:0] sd_addr;
        wire [1:0]  sd_ba;
        wire [3:0]  sd_dqm;
        wire [31:0] sd_dq_o;
        reg  [31:0] sd_dq_i = 32'hz;
        im1gfx_core #(.VIDEO_720P(1), .SIM_PETIT(1), .SELFTEST_WORDS(64)) gfx (
            .bus_clk(g_clk), .bus_rst_n(g_rst_n), .bus_req(g_req), .bus_we(g_we),
            .bus_ad_i(bus_g), .bus_ad_o(g_ad_o), .bus_ad_oe(g_ad_oe), .bus_ack(g_ack), .bus_rdy_n(g_rdy_n),
            .clk_core(clk_core), .clk_pix(clk_pg), .rst_loc_n(rst_loc_n),
            .pll_vid_lock(1'b1), .pll_core_lock(1'b1),
            .tmds_r(), .tmds_g(), .tmds_b(), .dbg_rgb(), .dbg_de(), .dbg_hs(), .dbg_vs(),
            .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n),
            .sd_addr(sd_addr), .sd_ba(sd_ba), .sd_dqm(sd_dqm),
            .sd_dq_i(sd_dq_i), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .leds()
        );
        // la puce SDRAM de la carte graphique (fils de 1 ns, comme tb_gher) : la fenêtre 0xE000 y écrit et y relit
        wire        chip_clk;
        assign #(1.0) chip_clk = ~clk_core;
        reg         c_cke = 1, c_cs_n = 1, c_ras_n = 1, c_cas_n = 1, c_we_n = 1;
        reg  [10:0] c_addr = 0; reg [1:0] c_ba = 0; reg [3:0] c_dqm = 4'hF; reg [31:0] c_dq_t = 32'hz;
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
        assign #(D) g_drv_at_cpu = g_drv;
        assign #(D) g_drv_at_es = g_drv;
        assign #(D) ack_gfx = g_ack;
        assign #(D) rdy_n_gfx = g_rdy_n;
        assign c_g = (g_drv !== 8'hzz) + (cpu_drv_at_g !== 8'hzz) + (es_drv_at_g !== 8'hzz) > 1;
    end else begin : g_none
        // carte absente : tirages du .cst de la carte CPU (ACK_GFX vers le bas, RDY_N_GFX vers le haut)
        assign g_drv = 8'hzz;
        assign g_drv_at_cpu = 8'hzz;
        assign g_drv_at_es = 8'hzz;
        assign ack_gfx = 1'b0;
        assign rdy_n_gfx = 1'b1;
        assign c_g = 1'b0;
    end endgenerate
    assign bus_cpu = g_drv_at_cpu;
    assign bus_es  = g_drv_at_es;

    // ---------------- contrôles : un seul conducteur sur AD, jamais deux REQ ensemble ----------------
    integer ncoll = 0, nreq2 = 0;
    wire c_cpu = (cpu_drv !== 8'hzz) + (es_drv_at_cpu !== 8'hzz) + (g_drv_at_cpu !== 8'hzz) > 1;
    wire c_es  = (cpu_drv_at_es !== 8'hzz) + (es_drv !== 8'hzz) + (g_drv_at_es !== 8'hzz) > 1;
    always @(posedge c_cpu or posedge c_es or posedge c_g) if (bus_rst_n === 1'b1) begin
        ncoll = ncoll + 1;
        if (ncoll <= 3) $display("  COLLISION sur AD à %0t", $time);
    end
    always @(posedge bus_clk) if (req_es === 1'b1 && req_gfx === 1'b1) begin
        nreq2 = nreq2 + 1;
        if (nreq2 <= 3) $display("  REQ_ES et REQ_GFX ensemble à %0t", $time);
    end

    // ---------------- résultats ----------------
    function [15:0] ram; input [15:0] a; ram = dut.u_core.u_ram.mem[a]; endfunction
    integer err = 0, t_end;
    task chk(input [15:0] a, input [15:0] exp, input [15:0] mask, input [8*64-1:0] what);
        if ((ram(a) & mask) !== (exp & mask)) begin
            err = err + 1; $display("  ERREUR %0s (0x%h) : %h, attendu %h (masque %h)", what, a, ram(a), exp, mask);
        end else $display("  %0s = %h", what, ram(a));
    endtask
    initial begin
        $timeformat(-9, 1, " ns", 1);
        wait (dut.u_core.halted === 1'b1);
        t_end = $time;
        $display("tb_glink_sys%0s : HALT au bout de %0d us", GFX_PRESENT ? "" : "_absent", t_end / 1000);
        if (GFX_PRESENT) begin
            chk(16'h0F80, 16'h0005, 16'hFFFF, "LINK_STAT (E/S et graphique pretes)");
            chk(16'h0F81, 16'h6F01, 16'hFFFF, "GFX_ID");
            chk(16'h0F82, 16'h0021, 16'hFFFF, "GFX_STAT & 0x21 (prete, 720p)");
            chk(16'h0F83, 16'h0000, 16'hFFFF, "erreurs GFX_TEST de la boucle");
            chk(16'h0F86, 16'hA5CE, 16'hFFFF, "GFX_TEST apres la rafale de 12");
            chk(16'h0F87, 16'h02B7, 16'h03FF, "GWIN_BANK ecrit puis relu");
            chk(16'h0F88, 16'h000A, 16'h000F, "GFX_DISP ecrit puis relu");
            chk(16'h0F89, 16'h0000, 16'hFFFF, "GFX_ERR");
            chk(16'h0F8A, 2 * NLOOP + 23, 16'hFFFF, "GFX_CNT (2 x NLOOP + 23, se compte lui-meme)");
            chk(16'h0F8D, 16'h0005, 16'hFFFF, "LINK_STAT a la fin (bits 1 et 3 = 0 : aucun delai depasse)");
            chk(16'h0F90, 16'h0000, 16'hFFFF, "mots faux par la fenetre 0xE000 (GFX_WIN de im1r_top)");
            chk(16'h0F91, 16'h6AAA + NWIN - 1, 16'hFFFF, "fenetre 0xE000 : dernier mot relu");
        end else begin
            chk(16'h0F80, 16'h0001, 16'hFFFF, "LINK_STAT (graphique absente)");
            chk(16'h0F81, 16'h0000, 16'hFFFF, "GFX_ID (absente : 0)");
            chk(16'h0F82, 16'h0000, 16'hFFFF, "GFX_STAT & 0x21 (absente : 0)");
            chk(16'h0F83, NLOOP,    16'hFFFF, "erreurs GFX_TEST (toutes)");
            chk(16'h0F86, 16'h0000, 16'hFFFF, "GFX_TEST (absente : 0)");
            chk(16'h0F87, 16'h0000, 16'hFFFF, "GWIN_BANK (absente : 0)");
            chk(16'h0F88, 16'h0000, 16'hFFFF, "GFX_DISP (absente : 0)");
            chk(16'h0F89, 16'h0000, 16'hFFFF, "GFX_ERR (absente : 0)");
            chk(16'h0F8A, 16'h0000, 16'hFFFF, "GFX_CNT (absente : 0)");
            chk(16'h0F8D, 16'h0001, 16'hFFFF, "LINK_STAT a la fin (bit 3 = 0 : aucun delai maximum)");
            chk(16'h0F90, 2 * NWIN, 16'hFFFF, "fenetre 0xE000 sans carte : tous les mots faux, sans blocage");
            chk(16'h0F91, 16'h0000, 16'hFFFF, "fenetre 0xE000 sans carte : lit 0");
            // aucune attente de délai maximum (une seule = 2,6 ms) : le programme entier tient en ≈ 2 ms
            if (t_end > 4_000_000) begin err = err + 1; $display("  ERREUR : trop long, le pont a attendu la carte absente"); end
        end
        chk(16'h0F84, 16'h0000, 16'hFFFF, "erreurs LINK_TEST (carte E/S) de la boucle");
        chk(16'h0F85, 16'hE501, 16'hFFFF, "LINK_ID (carte E/S) pendant la rafale");
        chk(16'h0F8B, 2 * NLOOP + 2, 16'hFFFF, "LINK_CNT (carte E/S, 2 x NLOOP + 2)");
        chk(16'h0F8C, 16'h0000, 16'hFFFF, "LINK_ERR (carte E/S)");
        chk(16'h0F8E, 16'hD0E5, 16'hFFFF, "fin du programme");
        if (es.u_core.n_err !== 16'd0) begin err = err + 1; $display("  ERREUR : la carte E/S a vu %0d paquet(s) mal formé(s)", es.u_core.n_err); end
        if (ncoll != 0) begin err = err + 1; $display("  ERREUR : %0d collision(s) sur AD", ncoll); end
        if (nreq2 != 0) begin err = err + 1; $display("  ERREUR : %0d cycle(s) avec deux REQ", nreq2); end
        if (err == 0) $display("OK tb_glink_sys%0s", GFX_PRESENT ? "" : "_absent");
        else          $display("ECHEC tb_glink_sys%0s : %0d erreur(s)", GFX_PRESENT ? "" : "_absent", err);
        $finish;
    end
    initial begin #50_000_000; $display("ECHEC tb_glink_sys%0s : le programme n'a pas fini (pas de HALT)", GFX_PRESENT ? "" : "_absent"); $finish; end
endmodule

module tb_glink_sys;        glink_sys #(1) s (); endmodule
module tb_glink_sys_absent; glink_sys #(0) s (); endmodule
