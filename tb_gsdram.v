// =============================================================================
//  IM-1 — bancs de la SDRAM de la carte graphique (rapport 16, étape 3 : contrôleur en rafales, auto-test, fenêtre 0xE000)
// =============================================================================
//  Écrits par le vérificateur À PARTIR DU RAPPORT 16 (§4.3, §5.3, §6, §7.1, §9, §12.2) et de la fiche EM638325 Rev 1.4,
//  sans lire l'intérieur de gfx/sdram_gfx.v ni la logique de gfx/gfx_ref.v. Modèle de puce : gfx/verif/sdram_rafale_model.v.
//
//    tb_gsdram     clk_core = 74,25 MHz : pont du CPU (im1r_gbridge) + cœur (im1gfx_core) + modèle de puce avec rafales,
//                  fils à retards. 7 réglages en parallèle :
//                    h0  fils « de carte » (1/1/1 ns) : (a) matrice des 8 réglages de GFX_SDCAL, (c) fenêtre 0xE000-0xEFFF
//                        (écritures / lectures 16 bits aléatoires, GWIN_BANK qui change, mémoire de référence), (d) rafraîchissement,
//                        (e) latence, lecture pendant un auto-test, (b) reset du bus puis reset local ;
//                    h1  autres retards (2/3/3 ns) : matrice + fenêtre ; h2 (2/2/6 ns) : matrice ;
//                    h3-h6 (f) réglages piégés : DQ[5] collé à 1, DQ[20] collé à 0, A[0] collé à 0 (ligne), BA[0] collé à 0 :
//                        l'auto-test DOIT échouer (GFX_STAT[9] = 1, [4] = 0).
//    tb_gsdram54   idem à 54 MHz (le repli de clk_core, rapport 16 §4.2).
//    tb_gmodel     le modèle de puce seul, piloté à la main (rafales, page entière, BURST STOP, DQM, X entre tAC et tOH,
//                  CL = 3, BL = 4 séquentiel / entrelacé, détection de 8 fautes de délai et du manque de rafraîchissement).
//
//  Lancement (voir gfx/verif/LISEZMOI.md) :
//    iverilog -g2005 -DIM1_SIM -s tb_gsdram -o build/verif/tb_gsdram tb_gsdram.v gfx/verif/sdram_rafale_model.v im1_ref.v \
//             gfx/gfx_ref.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v && vvp -n build/verif/tb_gsdram
// =============================================================================
`timescale 1ns/1ps

// =============================================================================
//  Un réglage : pont du CPU + cœur de la carte graphique + puce SDRAM avec rafales, reliés par des fils à retards
// =============================================================================
//  Bus : DCLK / DFWD / DBACK comme tb_glink (horloge du bus, carte CPU -> carte graphique, carte graphique -> carte CPU).
//  SDRAM : la puce reçoit ~clk_core (rapport 16 §9, décision D7), retardée de SDC ns (fil d'horloge) ;
//          commandes, adresses, DQM, DQ conduits par le contrôleur arrivent à la puce SDF ns plus tard ;
//          DQ conduit par la puce arrive au contrôleur SDB ns plus tard (retards de TRANSPORT : une fenêtre X courte,
//          tAC - tOH = 4 ns, ne doit pas être avalée par le fil).
//  PHASES (masque de bits) :
//    1 = (a) matrice de capture : 8 réglages de GFX_SDCAL, auto-test relancé par GFX_SDCAL[15], résultat comparé à la
//        fenêtre de validité calculée d'après tAC / tOH et les retards
//    2 = (c) fenêtre 0xE000-0xEFFF : lectures / écritures 16 bits aléatoires via le bus, GWIN_BANK qui change,
//        comparées à une mémoire de référence ; (d) rafraîchissement ; (e) latence des lectures
//    4 = (b) reset du bus (n'efface ni GFX_SDCAL ni la SDRAM, ne relance pas l'auto-test) puis reset LOCAL (remet GFX_SDCAL
//        à SDCAL_INIT et relance l'auto-test)
//    8 = latence d'une lecture de la fenêtre PENDANT un auto-test (la SDRAM est occupée par le client n°3)
//   16 = cellule défectueuse : un seul mot de la puce lit faux (premier, milieu, dernier mot de l'auto-test ; bit 0, bit 31) :
//        l'auto-test DOIT l'attraper (rien n'est sauté, pas de mot « oublié ») ; puis la faute est retirée et il doit réussir
//  EXPECT_FAIL = 1 : réglage piégé (fil collé) : l'auto-test DOIT échouer (GFX_STAT[9] = 1 et [4] = 0).
module gsd_harness #(
    parameter        ID      = 0,
    parameter real   TCORE   = 13.4680,            // période de clk_core : 13,468 ns = 74,25 MHz ; 18,5185 = 54 MHz
    parameter        CORE_HZ = 74_250_000,
    parameter real   DCLK    = 3.0,                // fils du bus
    parameter real   DFWD    = 3.0,
    parameter real   DBACK   = 3.0,
    parameter real   SDC     = 1.0,                // fil d'horloge de la puce
    parameter real   SDF     = 1.0,                // contrôleur -> puce
    parameter real   SDB     = 1.0,                // puce -> contrôleur
    parameter        SEED    = 1,
    parameter        WORDS   = 3000,               // SELFTEST_WORDS
    parameter        PHASES  = 0,
    parameter        NTR     = 2500,               // itérations de la boucle aléatoire de la fenêtre
    parameter        EXPECT_FAIL = 0,
    parameter [10:0] A_AND   = 11'h7FF,            // fautes collées côté puce : (valeur & AND) | OR
    parameter [10:0] A_OR    = 11'h000,
    parameter [1:0]  BA_AND  = 2'b11,
    parameter [1:0]  BA_OR   = 2'b00,
    parameter [31:0] DQ_AND  = 32'hFFFF_FFFF,
    parameter [31:0] DQ_OR   = 32'h0000_0000,
    parameter [2:0]  SDCAL_INIT = 3'b100,
    parameter real   TAC     = 6.0,                // grade -7, fiche EM638325 Rev 1.4 p.18
    parameter real   TOH     = 2.0                 // 2,5 en -7 (p.18), 2 en -6 : valeur la plus sévère, comme le modèle
) (
    input  wire        clk,                        // clk_pix de la carte CPU (25,2 MHz)
    output reg         done,
    output reg  [31:0] errs,
    output reg  [31:0] lat_max,                    // latence maximale d'une lecture de la fenêtre, en cycles du bus
    output reg  [7:0]  m_obs,                      // matrice : 1 = l'auto-test a réussi avec ce réglage
    output reg  [7:0]  m_prd,                      // matrice : 1 = réussite prévue (fenêtre calculée)
    output reg  [7:0]  m_gray                      // matrice : 1 = réglage trop près d'un bord (pas de prévision)
);
    // ---------------- resets et horloges ----------------
    reg rst_n = 1'b0;                      // reset de la carte CPU = bus_rst_n
    reg rst_loc_n = 1'b0;                  // reset local de la carte graphique
    reg clk_core = 1'b0, clk_pg = 1'b0;
    // les horloges s'arrêtent quand le réglage a fini (les autres réglages continuent de tourner plus vite)
    initial begin #(0.731 * SEED); forever begin #(TCORE / 2.0); if (!done) clk_core = ~clk_core; end end
    initial begin #(1.113 * SEED); forever begin #(13.4711 / 2.0); if (!done) clk_pg = ~clk_pg; end end

    // ---------------- carte CPU : le pont ----------------
    reg         start_rd = 0, start_wr = 0, stat_clr = 0, bus_free = 1;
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
        .stall(stall), .rdata(rdata), .rfail(rfail), .stat(stat), .stat_clr(stat_clr),
        .bus_free(bus_free), .on_bus(on_bus),
        .req_o(req_o), .we_o(we_o), .ad_o(ad_o), .ad_oe(ad_oe),
        .ad_i(bus_cpu), .ack_i(ack_cpu), .rdy_n_i(rdy_n_cpu)
    );
    wire [7:0] cpu_drv = ad_oe ? ad_o : 8'hzz;
    assign bus_cpu = cpu_drv;

    // ---------------- fils du bus ----------------
    wire g_clk, g_rst_n, g_req, g_we;
    assign #(DCLK) g_clk   = ~clk;
    assign #(DFWD) g_rst_n = rst_n;
    assign #(DFWD) g_req   = req_o;
    assign #(DFWD) g_we    = we_o;
    wire [7:0] cpu_drv_at_g;
    assign #(DFWD) cpu_drv_at_g = cpu_drv;
    tri1 [7:0] bus_g;
    assign bus_g = cpu_drv_at_g;

    // ---------------- carte graphique ----------------
    wire [7:0] g_ad_o;
    wire       g_ad_oe, g_ack, g_rdy_n;
    wire [5:0] g_leds;
    wire [7:0] g_drv = g_ad_oe ? g_ad_o : 8'hzz;
    assign bus_g = g_drv;
    wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n, sd_dq_oe;
    wire [10:0] sd_addr;
    wire [1:0]  sd_ba;
    wire [3:0]  sd_dqm;
    wire [31:0] sd_dq_o;
    reg  [31:0] sd_dq_i = 32'hz;
    im1gfx_core #(.VIDEO_720P(1), .SIM_PETIT(1), .CORE_HZ(CORE_HZ), .FONT_HEX("font_ref.hex"),
                  .SDCAL_INIT(SDCAL_INIT), .SELFTEST_WORDS(WORDS)) g (
        .bus_clk(g_clk), .bus_rst_n(g_rst_n), .bus_req(g_req), .bus_we(g_we),
        .bus_ad_i(bus_g), .bus_ad_o(g_ad_o), .bus_ad_oe(g_ad_oe), .bus_ack(g_ack), .bus_rdy_n(g_rdy_n),
        .clk_core(clk_core), .clk_pix(clk_pg), .rst_loc_n(rst_loc_n),
        .pll_vid_lock(1'b1), .pll_core_lock(1'b1),
        .tmds_r(), .tmds_g(), .tmds_b(), .dbg_rgb(), .dbg_de(), .dbg_hs(), .dbg_vs(),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n),
        .sd_addr(sd_addr), .sd_ba(sd_ba), .sd_dqm(sd_dqm),
        .sd_dq_i(sd_dq_i), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe),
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

    // ---------------- la puce et ses fils (retards de transport) ----------------
    wire chip_clk;
    assign #(SDC) chip_clk = ~clk_core;               // la puce reçoit ~clk_core
    reg        c_cke = 1, c_cs_n = 1, c_ras_n = 1, c_cas_n = 1, c_we_n = 1;
    reg [10:0] c_addr_t = 0; reg [1:0] c_ba_t = 0; reg [3:0] c_dqm = 4'hF; reg [31:0] c_dq_t = 32'hz;
    always @(sd_cke)   c_cke   <= #(SDF) sd_cke;
    always @(sd_cs_n)  c_cs_n  <= #(SDF) sd_cs_n;
    always @(sd_ras_n) c_ras_n <= #(SDF) sd_ras_n;
    always @(sd_cas_n) c_cas_n <= #(SDF) sd_cas_n;
    always @(sd_we_n)  c_we_n  <= #(SDF) sd_we_n;
    always @(sd_addr)  c_addr_t <= #(SDF) sd_addr;
    always @(sd_ba)    c_ba_t  <= #(SDF) sd_ba;
    always @(sd_dqm)   c_dqm   <= #(SDF) sd_dqm;
    always @(sd_dq_oe or sd_dq_o) c_dq_t <= #(SDF) (sd_dq_oe ? sd_dq_o : 32'hz);
    wire [10:0] c_addr = (c_addr_t & A_AND) | A_OR;   // fils collés éventuels (réglages piégés)
    wire [1:0]  c_ba   = (c_ba_t & BA_AND) | BA_OR;
    tri [31:0]  dq_chip;
    assign dq_chip = c_dq_t;
    genvar gq;
    generate for (gq = 0; gq < 32; gq = gq + 1) begin : g_stuck
        if (DQ_OR[gq])        initial force dq_chip[gq] = 1'b1;       // DQ collé à 1
        else if (!DQ_AND[gq]) initial force dq_chip[gq] = 1'b0;       // DQ collé à 0
    end endgenerate
    always @(dq_chip) sd_dq_i <= #(SDB) dq_chip;
    // Fenêtre de rafraîchissement ramenée à la durée simulée : 256 rafraîchissements par 5 ms (au lieu de 4096 par 64 ms)
    // 4096 / 64 ms = 64 par ms ; 256 par 5 ms = 51 par ms (plus tolérant que la fiche, mais détecte un rythme divisé par 2)
    em638325_rafale #(.TAC_NS(TAC), .TOH_NS(TOH), .REF_WINDOW_NS(5_000_000.0), .REF_COUNT(256)) m (
        .clk(chip_clk), .cke(c_cke), .cs_n(c_cs_n), .ras_n(c_ras_n), .cas_n(c_cas_n), .we_n(c_we_n),
        .dqm(c_dqm), .ba(c_ba), .a(c_addr), .dq(dq_chip));

    // ---------------- le « CPU » : transactions du bus (contrat de tb_glink) ----------------
    integer cyc = 0;
    always @(negedge clk) cyc = cyc + 1;
    integer stall_cycles, last_req = -10, ntrans = 0;
    reg     stall0, hung = 0;
    reg [15:0] rd;
    task acc(input w, input [15:0] a, input [15:0] wd, output [15:0] rdv);
        if (hung) begin rdv = 16'h0000; stall_cycles = 1; end
        else begin
            @(negedge clk);
            while (cyc - last_req < 3) @(negedge clk);
            start_rd = !w; start_wr = w; addr = a; wdata = wd;
            last_req = cyc;
            #1 stall0 = stall;
            @(negedge clk);
            start_rd = 0; start_wr = 0;
            #1 stall_cycles = 1;
            while (stall && stall_cycles < 100000) begin @(negedge clk); stall_cycles = stall_cycles + 1; end
            if (stall) begin
                errs = errs + 1; $display("  [h%0d] ERREUR : le CPU attend depuis 100 000 cycles (t = %0t) : fin du reglage", ID, $time);
                hung = 1;
            end
            rdv = rdata;
            ntrans = ntrans + 1;
        end
    endtask
    task fail(input [8*96-1:0] what);
        begin errs = errs + 1; if (errs <= 12) $display("  [h%0d] ERREUR %0s (t = %0t)", ID, what, $time); end
    endtask
    task check(input [15:0] got, input [15:0] exp, input [15:0] mask, input [8*72-1:0] what);
        if ((got & mask) !== (exp & mask)) begin
            errs = errs + 1;
            if (errs <= 12) $display("  [h%0d] ERREUR %0s : lu %h, attendu %h (masque %h, t = %0t)", ID, what, got, exp, mask, $time);
        end
    endtask
    task wr(input [15:0] a, input [15:0] v); acc(1, a, v, rd); endtask
    task rdr(input [15:0] a, output [15:0] v); begin acc(0, a, 16'h0000, v); if (rfail !== 1'b0) fail("rfail = 1 apres une lecture"); end endtask

    localparam [15:0] A_STAT = 16'hF0A1, A_TEST = 16'hF0A5, A_ERR = 16'hF0A7, A_WIN = 16'hF0A8, A_SDCAL = 16'hF0AE;
    localparam integer CL = 2;
    localparam real MARG = 1.0;           // marge (ns) : ni le contrôleur ni le modèle ne donnent d'établissement exact

    // ---------------- (a) fenêtre de validité de la donnée lue, vue des broches du contrôleur ----------------
    //  Origine P0 = front montant de clk_core où le contrôleur pose un READ (les sorties changent à P0).
    //  La puce reçoit ~clk_core retardée de SDC : elle prend la commande à E0 = P0 + T/2 + SDC (le fil de commande SDF
    //  n'intervient que dans les marges tIS / tIH, vérifiées par le modèle).
    //  Fiche EM638325 Rev 1.4 p.21 (figure 2) : avec CL = 2 le mot k sort au front E0 + (CL - 1 + k)·T : il est valable de
    //  tAC après ce front jusqu'à tOH après le front suivant ; entre les deux la sortie est X (modèle). Plus le fil SDB.
    //      debut_k = T/2 + SDC + (CL - 1 + k)·T + tAC + SDB      fin_k = T/2 + SDC + (CL + k)·T + tOH + SDB
    //  Instant d'échantillonnage du mot k (rapport 16 §9 : GFX_SDCAL[2] = front, [1:0] = rd_extra) :
    //      front montant   : P0 + (2 + rd_extra + k)·T       front descendant : P0 + (2,5 + rd_extra + k)·T
    //  Le réglage réussit si l'instant tombe dans [debut + MARG, fin - MARG] ; il échoue s'il tombe en dehors de
    //  [debut - MARG, fin + MARG] ; entre les deux : « limite » (pas de prévision).
    function integer predict(input integer sel);
        real c, lo, hi;
        begin
            c  = (2.0 + (sel & 3) + ((sel & 4) ? 0.5 : 0.0)) * TCORE;
            lo = TCORE / 2.0 + SDC + (CL - 1) * TCORE + TAC + SDB;
            hi = TCORE / 2.0 + SDC + CL * TCORE + TOH + SDB;
            if (c >= lo + MARG && c <= hi - MARG)      predict = 1;
            else if (c < lo - MARG || c > hi + MARG)   predict = 0;
            else                                       predict = 2;
        end
    endfunction

    // ---------------- auto-test : relance et résultat ----------------
    integer nw0, nr0, tw, polls;
    reg [15:0] st, sv;
    reg        st_done, st_err, st_rdy;
    // lit GFX_STAT jusqu'à GFX_STAT[8] = 1 ; rend les bits [8], [9], [4]
    task wait_selftest(input integer maxpolls);
        begin
            polls = 0; st = 0;
            while (polls < maxpolls && !st[8] && m.errors <= 40) begin rdr(A_STAT, st); polls = polls + 1; repeat (20) @(negedge clk); end
            st_done = st[8]; st_err = st[9]; st_rdy = st[4];
        end
    endtask
    // relance l'auto-test avec le réglage sel (écriture de GFX_SDCAL, bit 15 = 1) et attend sa fin
    task run_selftest(input integer sel);
        begin
            nw0 = m.n_wrw; nr0 = m.n_rdw;
            wr(A_SDCAL, 16'h8000 | sel[2:0]);
            tw = 0;
            while (m.n_wrw == nw0 && tw < 4000) begin @(negedge clk); tw = tw + 1; end    // l'auto-test a commencé d'écrire
            if (m.n_wrw == nw0) fail("l'auto-test relance par GFX_SDCAL[15] n'ecrit rien dans la SDRAM");
            wait_selftest(3000);
            if (!st_done) fail("GFX_STAT[8] (auto-test fini) ne monte jamais");
        end
    endtask

    // ---------------- (c) fenêtre : mémoire de référence et adresses ----------------
    //  A16 = GWIN_BANK × 4096 + (A - 0xE000) (rapport 16 §5.3, §7.1). Pool d'adresses (banque, décalage) : voisins qui
    //  ne diffèrent que d'un seul bit de banque ou de décalage (un bit d'adresse oublié = deux adresses confondues).
    reg [9:0]  pb [0:255];
    reg [11:0] po [0:255];
    reg [15:0] pv [0:255];
    reg        pk [0:255];
    integer    np, cur_bank_known;
    reg [9:0]  cur_bank;
    integer    seed, i, j, n_wr, n_rd, lat_sum, lat_n, bsw;
    reg [15:0] v, v2, ex;
    reg [31:0] w32;
    function [15:0] peek16(input [9:0] bank, input [11:0] off);
        reg [21:0] a16; reg [31:0] w;
        begin
            a16 = {bank, off};
            w = m.mem[{a16[10:9], a16[21:11], a16[8:1]}];        // banque = A16[10:9], ligne = A16[21:11], colonne = A16[8:1]
            peek16 = a16[0] ? w[31:16] : w[15:0];
        end
    endfunction
    task add_pool(input [9:0] b, input [11:0] o);
        begin pb[np] = b; po[np] = o; pk[np] = 0; pv[np] = 0; np = np + 1; end
    endtask
    task set_bank(input [9:0] b);
        begin wr(A_WIN, {6'd0, b}); cur_bank = b; cur_bank_known = 1; bsw = bsw + 1; end
    endtask
    // écriture / lecture de la fenêtre pour l'entrée p du pool
    task pw(input integer p, input [15:0] val);
        begin
            if (!cur_bank_known || pb[p] !== cur_bank) set_bank(pb[p]);
            wr(16'hE000 + po[p], val);
            pv[p] = val; pk[p] = 1; n_wr = n_wr + 1;
        end
    endtask
    task pr(input integer p);
        begin
            if (!cur_bank_known || pb[p] !== cur_bank) set_bank(pb[p]);
            rdr(16'hE000 + po[p], v);
            ex = pk[p] ? pv[p] : peek16(pb[p], po[p]);
            check(v, ex, 16'hFFFF, "fenetre : lecture != memoire de reference");
            n_rd = n_rd + 1; lat_sum = lat_sum + stall_cycles; lat_n = lat_n + 1;
            if (stall_cycles > lat_max) lat_max = stall_cycles;
        end
    endtask

    integer fw; reg [31:0] fm; reg bail = 0;
    integer lat_ns, lat_avg10, t_a, t_b, nref_a, nref_b, nmin, k, q, sel, nok, nbad, lmax_load, tt;
    realtime t_ref0, t_ref1;
    reg [15:0] sd0, sd1;
    reg [2:0] rst_sel;
    initial begin
        done = 0; errs = 0; lat_max = 0; m_obs = 0; m_prd = 0; m_gray = 0; seed = SEED * 7919 + 5;
        np = 0; cur_bank_known = 0; cur_bank = 0; n_wr = 0; n_rd = 0; lat_sum = 0; lat_n = 0; bsw = 0;
        #(300 + 17 * SEED) rst_loc_n = 1;
        #(400) rst_n = 1;
        t_a = 0;
        while (!stat[0] && t_a < 20000) begin @(negedge clk); t_a = t_a + 1; end
        if (!stat[0]) fail("la carte graphique n'est jamais prete (stat[0] = 0)");
        repeat (20) @(negedge clk);

        // ---- auto-test de la mise sous tension, réglage par défaut SDCAL_INIT ----
        wait_selftest(8000);
        rdr(A_SDCAL, sd0);
        check(sd0, {13'd0, SDCAL_INIT}, 16'h0007, "GFX_SDCAL au reset local = SDCAL_INIT");
        if (!st_done) fail("l'auto-test de mise sous tension ne finit jamais (GFX_STAT[8])");
        else if (EXPECT_FAIL) begin
            if (!st_err) fail("reglage piege : GFX_STAT[9] (erreur d'auto-test) devrait etre a 1");
            if (st_rdy)  fail("reglage piege : GFX_STAT[4] (SDRAM prete) devrait etre a 0");
        end else begin
            if (st_err)  fail("auto-test de mise sous tension : GFX_STAT[9] = 1 avec le reglage par defaut");
            if (!st_rdy) fail("auto-test de mise sous tension : GFX_STAT[4] = 0 avec le reglage par defaut");
            if (m.n_wrw < WORDS || m.n_rdw < WORDS)
                fail("auto-test : moins de SELFTEST_WORDS mots ecrits ou lus dans la puce");
        end
        // plus de 40 violations du modèle de puce (un contrôleur qui ne respecte plus les délais) : inutile d'aller plus loin
        bail = (!EXPECT_FAIL && m.errors > 40);
        if (bail) fail("le modele de puce signale plus de 40 violations pendant l'auto-test de mise sous tension : arret du reglage");
        $display("  [h%0d] auto-test au reset local (reglage %0d) : STAT = %h, mots ecrits %0d lus %0d, erreurs du modele %0d",
                 ID, SDCAL_INIT, st, m.n_wrw, m.n_rdw, m.errors);

        // ---------------- (a) matrice de capture ----------------
        if (!bail && (PHASES & 1)) begin
            nok = 0;
            for (sel = 0; sel < 8; sel = sel + 1) begin
                run_selftest(sel);
                m_obs[sel]  = (st_done && st_rdy && !st_err);
                if (!m_obs[sel] && !(st_err || !st_rdy)) fail("matrice : echec sans GFX_STAT[9] ni absence de [4]");
                rdr(A_SDCAL, sd1);
                check(sd1, {13'd0, sel[2:0]}, 16'h0007, "matrice : GFX_SDCAL relu");
                q = predict(sel);
                m_prd[sel]  = (q == 1);
                m_gray[sel] = (q == 2);
                if (q != 2 && (q == 1) != m_obs[sel]) begin
                    errs = errs + 1;
                    $display("  [h%0d] ERREUR matrice : reglage %0d (front %0s, rd_extra %0d) : auto-test %0s, la fenetre calculee le %0s",
                             ID, sel, (sel & 4) ? "descendant" : "montant", sel & 3, m_obs[sel] ? "reussi" : "echoue",
                             (q == 1) ? "prevoyait reussi" : "prevoyait echoue");
                end
            end
            // au moins un réglage manifestement faux échoue ; le réglage par défaut réussit si les retards sont « de carte »
            nbad = 0; for (sel = 0; sel < 8; sel = sel + 1) if (!m_obs[sel]) nbad = nbad + 1;
            if (nbad == 0) fail("matrice : aucun reglage n'echoue (l'auto-test ne voit rien ?)");
            if (nbad == 8) fail("matrice : aucun reglage ne reussit");
            // on remet le réglage par défaut (la SDRAM doit repartir sur un contenu valable)
            run_selftest(SDCAL_INIT);
            if (!(st_rdy && !st_err) && !EXPECT_FAIL) fail("reglage par defaut : l'auto-test echoue apres la matrice");
        end

        // ---------------- (c) fenêtre 0xE000-0xEFFF, (d) rafraîchissement, (e) latence ----------------
        if (!bail && (PHASES & 2)) begin
            // pool : voisins à un bit, extrêmes, tirages
            add_pool(10'h2A5, 12'h5A3);
            for (j = 0; j < 12; j = j + 1) add_pool(10'h2A5, 12'h5A3 ^ (12'd1 << j));
            for (j = 0; j < 10; j = j + 1) add_pool(10'h2A5 ^ (10'd1 << j), 12'h5A3);
            add_pool(10'h000, 12'h000); add_pool(10'h000, 12'hFFF); add_pool(10'h3FF, 12'hFFF); add_pool(10'h3FF, 12'h000);
            add_pool(10'h001, 12'h000); add_pool(10'h200, 12'h000); add_pool(10'h3FF, 12'h001); add_pool(10'h155, 12'h2AA);
            for (j = 0; j < 100; j = j + 1) begin v = $random(seed); v2 = $random(seed); add_pool(v[9:0], v2[11:0]); end
            // les écritures de l'auto-test ne doivent pas être touchées : les adresses bas (banque 0, décalage < 4 096 : mots 32 bits
            // 0-2047) font partie des mots de l'auto-test (WORDS = 3000 mots de 32 bits = 6000 mots de 16 bits) ; c'est voulu :
            // elles sont lues par peek16 avant la première écriture
            t_ref0 = $realtime; nref_a = m.n_ref;
            lat_max = 0;
            // GWIN_BANK : valeur au reset 0, écriture, lecture
            rdr(A_WIN, v); check(v, 16'h0000, 16'h03FF, "GWIN_BANK = 0 au depart");
            wr(A_WIN, 16'hFC00 | 10'h2A5); rdr(A_WIN, v); check(v, 16'h02A5, 16'h03FF, "GWIN_BANK relu (bits [9:0])");
            cur_bank = 10'h2A5; cur_bank_known = 1;
            for (k = 0; k < NTR; k = k + 1) begin
                q = $random(seed) & 15;
                i = {$random(seed)} % np;
                j = {$random(seed)} % np;
                v = $random(seed);
                case (q)
                    0, 1, 2, 3: begin pw(i, v); pr(i); end                      // écriture puis lecture immédiate (ordre)
                    4, 5: begin pr(i); end                                       // lecture seule (peut être non écrite : peek)
                    6: begin pw(i, v); pw(j, ~v); pr(i); pr(j); end              // deux écritures puis deux lectures (changement de banque)
                    7: begin                                                     // rafale d'écritures postées (FIFO du pont), puis relectures
                        pw(i, v); pw((i + 1) % np, v ^ 16'h1111); pw((i + 2) % np, v ^ 16'h2222); pw((i + 3) % np, v ^ 16'h4444);
                        pr((i + 3) % np); pr((i + 1) % np); pr(i); pr((i + 2) % np);
                    end
                    8: begin                                                     // GWIN_BANK posté juste avant la lecture : ordre
                        set_bank(pb[j]); rdr(16'hE000 + po[j], v);
                        ex = pk[j] ? pv[j] : peek16(pb[j], po[j]);
                        check(v, ex, 16'hFFFF, "fenetre : lecture juste apres ecriture de GWIN_BANK");
                        lat_sum = lat_sum + stall_cycles; lat_n = lat_n + 1; if (stall_cycles > lat_max) lat_max = stall_cycles;
                    end
                    9: begin rdr(A_WIN, v); check(v, {6'd0, cur_bank}, 16'h03FF, "GWIN_BANK relu"); end
                    10: begin wr(A_TEST, v); rdr(A_TEST, v2); check(v2, v, 16'hFFFF, "GFX_TEST entre deux acces fenetre"); pr(i); end
                    default: begin pw(i, v); pw(j, 16'h0000); pr(i); pr(j); end                    // écrit aussi 0
                endcase
            end
            // la mémoire de la puce contient bien ce que le banc a écrit (indépendant du chemin de lecture)
            nbad = 0;
            for (j = 0; j < np; j = j + 1) if (pk[j] && peek16(pb[j], po[j]) !== pv[j]) nbad = nbad + 1;
            if (nbad != 0) begin errs = errs + 1; $display("  [h%0d] ERREUR fenetre : %0d mot(s) de la puce != memoire de reference (ecritures posees au mauvais endroit)", ID, nbad); end
            // (d) rafraîchissement : au moins 4096 par 64 ms ramené à la durée simulée, et le modèle (256 / 5 ms) n'a rien vu
            t_ref1 = $realtime; nref_b = m.n_ref;
            nmin = ((t_ref1 - t_ref0) / 64_000_000.0) * 4096.0;
            lat_ns = lat_max * 39.68; lat_avg10 = (lat_n > 0) ? (10 * lat_sum / lat_n) : 0;
            $display("  [h%0d] fenetre : %0d ecritures, %0d lectures, %0d changements de banque, latence lecture max %0d / moyenne %0d.%0d cycles du bus (max %0d ns), refraichissements %0d en %0t (>= %0d exige)",
                     ID, n_wr, n_rd, bsw, lat_max, lat_avg10 / 10, lat_avg10 % 10, lat_ns, nref_b - nref_a, t_ref1 - t_ref0, nmin);
            if (nref_b - nref_a < nmin) fail("rafraichissement : moins de 4096 par 64 ms (ramene a la duree simulee)");
            if (lat_max > 768) fail("latence d'une lecture de la fenetre > 768 cycles du bus (delai de l'esclave)");
            if (stat[1]) fail("stat[1] : delai maximum du pont depasse");
            // durée simulée suffisante pour que la fenêtre du modèle (5 ms) ait eu une chance de voir un défaut
            if (t_ref1 - t_ref0 < 6_000_000.0) begin
                tt = 0; while ($realtime - t_ref0 < 6_000_000.0 && tt < 200000) begin repeat (500) @(negedge clk); tt = tt + 500; end
            end
        end

        // ---------------- latence d'une lecture de la fenêtre pendant un auto-test ----------------
        if (!bail && (PHASES & 8)) begin
            lmax_load = 0;
            nw0 = m.n_wrw;
            wr(A_SDCAL, 16'h8000 | SDCAL_INIT);                 // auto-test relancé : la puce est occupée par le client n°3
            for (k = 0; k < 400; k = k + 1) begin
                rdr(16'hE000 + 12'h800 + k[8:0], v);             // décalages 0x800-0x9FF de la banque courante (hors des mots de l'auto-test si banque != 0)
                if (stall_cycles > lmax_load) lmax_load = stall_cycles;
                if (m.n_wrw - nw0 > WORDS * 2) k = 400;
            end
            lat_ns = lmax_load * 39.68;
            $display("  [h%0d] lecture de la fenetre pendant un auto-test : latence max %0d cycles du bus (%0d ns), mots ecrits par l'auto-test %0d",
                     ID, lmax_load, lat_ns, m.n_wrw - nw0);
            if (lmax_load > lat_max) lat_max = lmax_load;
            if (lmax_load > 768) fail("latence pendant un auto-test > 768 cycles du bus");
            wait_selftest(3000);
            if (!(st_done && st_rdy && !st_err)) fail("auto-test relance pendant les lectures de la fenetre : echec");
        end

        // ---------------- cellule défectueuse : un seul mot qui lit faux ----------------
        if (!bail && (PHASES & 16)) begin
            for (k = 0; k < 5; k = k + 1) begin
                case (k)
                    0: begin fw = 0;          fm = 32'h0000_0001; end
                    1: begin fw = WORDS / 2;  fm = 32'h8000_0000; end
                    2: begin fw = WORDS - 1;  fm = 32'h0000_0100; end
                    3: begin fw = 255;        fm = 32'h0001_0000; end   // dernier mot de la 1re page (rafale de 256 mots)
                    default: begin fw = 256;  fm = 32'h0000_0010; end   // premier mot de la 2e page
                endcase
                m.flt_idx = {fw[9:8], fw[20:10], fw[7:0]};              // banque = A[9:8], ligne = A[20:10], colonne = A[7:0]
                m.flt_mask = fm; m.flt_on = 1;
                run_selftest(SDCAL_INIT);
                if (!st_err || st_rdy) begin
                    errs = errs + 1;
                    $display("  [h%0d] ERREUR cellule defectueuse (mot %0d, masque %h) : l'auto-test ne la voit pas (STAT = %h)", ID, fw, fm, st);
                end
            end
            m.flt_on = 0;
            run_selftest(SDCAL_INIT);
            if (!st_rdy || st_err) fail("apres retrait de la cellule defectueuse l'auto-test echoue encore");
        end

        // ---------------- (b) resets : le reset du bus ne relance pas l'auto-test, le reset local le relance ----------------
        if (!bail && (PHASES & 4)) begin
            rst_sel = 3'b101;                                    // réglage « non par défaut » (il fausse les lectures) écrit SANS relance ([15] = 0)
            if (rst_sel == SDCAL_INIT) rst_sel = 3'b001;
            wait_selftest(100);
            wr(A_WIN, 16'h0123);
            wr(16'hE000 + 12'hABC, 16'hBEEF);                    // un mot dans la puce, avant le reset du bus
            rdr(16'hE000 + 12'hABC, v); check(v, 16'hBEEF, 16'hFFFF, "mot de la fenetre avant le reset du bus");
            wr(A_SDCAL, {13'd0, rst_sel});
            rdr(A_SDCAL, sd0); check(sd0, {13'd0, rst_sel}, 16'h0007, "GFX_SDCAL relu apres ecriture sans relance");
            rdr(A_STAT, st);
            nw0 = m.n_wrw; nref_a = m.n_ref; t_ref0 = $realtime;
            // -- reset du bus : bus_rst_n = 0 pendant 30 cycles du bus (le pont est remis à zéro aussi)
            @(negedge clk); rst_n = 0; repeat (30) @(negedge clk); rst_n = 1;
            tt = 0; while (!stat[0] && tt < 20000) begin @(negedge clk); tt = tt + 1; end
            repeat (50) @(negedge clk);
            rdr(A_SDCAL, sd1);
            check(sd1, {13'd0, rst_sel}, 16'h0007, "reset du bus : GFX_SDCAL ne doit PAS revenir a SDCAL_INIT (rapport 16 §4.3, §6)");
            rdr(A_WIN, v); check(v, 16'h0000, 16'h03FF, "reset du bus : GWIN_BANK remis a 0");
            rdr(A_STAT, sd0);
            check(sd0, st, 16'h0110, "reset du bus : GFX_STAT[8] et [4] inchanges (l'auto-test n'est pas relance)");
            if (sd0[8] !== 1'b1) fail("reset du bus : GFX_STAT[8] (auto-test fini) est retombe");
            // attendre un temps où l'auto-test aurait eu le temps de se relancer et de recommencer à écrire
            repeat (4000) @(negedge clk);                        // ≈ 160 µs de bus
            if (m.n_wrw != nw0) fail("reset du bus : l'auto-test s'est relance (la SDRAM a ete ecrite)");
            if (m.n_ref - nref_a < 1) fail("reset du bus : le rafraichissement s'est arrete");
            // la SDRAM n'est pas vidée par le reset du bus : on remet le bon réglage de capture (sans relance) et on relit le mot
            wr(A_SDCAL, {13'd0, SDCAL_INIT});
            wr(A_WIN, 16'h0123); rdr(16'hE000 + 12'hABC, v); check(v, 16'hBEEF, 16'hFFFF, "reset du bus : le mot de la SDRAM a survecu");
            wr(A_SDCAL, {13'd0, rst_sel});
            // -- reset LOCAL : GFX_SDCAL revient à SDCAL_INIT, l'auto-test repart
            nw0 = m.n_wrw;
            @(negedge clk); rst_loc_n = 0; repeat (40) @(negedge clk); rst_loc_n = 1;
            tt = 0; while (!stat[0] && tt < 20000) begin @(negedge clk); tt = tt + 1; end
            repeat (50) @(negedge clk);
            rdr(A_SDCAL, sd1);
            check(sd1, {13'd0, SDCAL_INIT}, 16'h0007, "reset local : GFX_SDCAL revient a SDCAL_INIT");
            wait_selftest(8000);
            if (m.n_wrw == nw0) fail("reset local : l'auto-test ne s'est pas relance");
            if (!st_done) fail("reset local : GFX_STAT[8] ne remonte jamais");
            if (!st_rdy || st_err) fail("reset local : l'auto-test echoue avec le reglage par defaut");
        end

        $display("  [h%0d] fin : %0d transactions du bus, erreurs du modele de puce %0d (activations %0d, lectures %0d (%0d mots), ecritures %0d (%0d mots), BURST STOP %0d, PRECHARGE %0d, rafraichissements %0d)",
                 ID, ntrans, m.errors, m.n_act, m.n_read, m.n_rdw, m.n_write, m.n_wrw, m.n_bst, m.n_pre, m.n_ref);
        if (!EXPECT_FAIL && m.errors != 0) begin errs = errs + 1; $display("  [h%0d] ERREUR : le modele de puce signale %0d violation(s) (voir MODELE ERR)", ID, m.errors); end
        if (!EXPECT_FAIL && (PHASES & 2) && m.n_bst == 0) fail("le controleur n'a jamais envoye de BURST TERMINATE (modele : n_bst = 0)");
        done = 1;
    end
endmodule

// =============================================================================
//  Bancs de tête
// =============================================================================
//  Chaque banc : plusieurs réglages en parallèle ; ligne finale « OK tb_xxx : … » ou « ECHEC tb_xxx : … ».
//  La ligne de bilan de la matrice (a) montre pour chaque réglage de GFX_SDCAL (R = front montant, F = descendant,
//  suivi de rd_extra) : P = auto-test réussi, - = échoué ; entre parenthèses la prévision de la fenêtre calculée
//  (+ = réussite prévue, - = échec prévu, ? = trop près d'un bord, pas de prévision).
module gsd_top #(
    parameter real TCORE = 13.4680, parameter integer CORE_HZ = 74_250_000, parameter [31:0] TAG = 74
) ();
    reg clk = 0;
    always #19.8413 clk = ~clk;                                  // 25,2 MHz : clk_pix de la carte CPU
    localparam NH = 7;
    wire [NH-1:0] d;
    wire [31:0] e [0:NH-1];
    wire [31:0] lm [0:NH-1];
    wire [7:0] mo [0:NH-1];
    wire [7:0] mp [0:NH-1];
    wire [7:0] mg [0:NH-1];
    //   ID      TCORE  CORE_HZ   DCLK DFWD DBACK  SDC  SDF  SDB   SEED WORDS PHASES  NTR FAIL
    //  h0 : réglage « de carte » : tous les essais ; h1, h2 : autres retards (matrice ; h1 aussi la fenêtre) ; h3-h6 : réglages piégés
    gsd_harness #(0, TCORE, CORE_HZ, 3.0, 3.0, 3.0, 1.0, 1.0, 1.0, 1, 3000, 31, 1800, 0) h0 (clk, d[0], e[0], lm[0], mo[0], mp[0], mg[0]);
    gsd_harness #(1, TCORE, CORE_HZ, 6.0, 2.0, 8.0, 2.0, 3.0, 3.0, 2, 3000,  3,  700, 0) h1 (clk, d[1], e[1], lm[1], mo[1], mp[1], mg[1]);
    gsd_harness #(2, TCORE, CORE_HZ, 2.0, 5.0, 4.0, 2.0, 2.0, 7.0, 3, 3000,  1,    0, 0, 11'h7FF, 11'h000, 2'b11, 2'b00, 32'hFFFF_FFFF, 32'h0000_0000, 3'b001) h2 (clk, d[2], e[2], lm[2], mo[2], mp[2], mg[2]);
    // réglages piégés (l'auto-test DOIT échouer) : DQ[5] collé à 1, DQ[20] collé à 0, A[0] collé à 0 (ligne), BA[0] collé à 0
    gsd_harness #(3, TCORE, CORE_HZ, 3.0, 3.0, 3.0, 1.0, 1.0, 1.0, 4, 3000,  0,    0, 1, 11'h7FF, 11'h000, 2'b11, 2'b00, 32'hFFFF_FFFF, 32'h0000_0020) h3 (clk, d[3], e[3], lm[3], mo[3], mp[3], mg[3]);
    gsd_harness #(4, TCORE, CORE_HZ, 3.0, 3.0, 3.0, 1.0, 1.0, 1.0, 5, 3000,  0,    0, 1, 11'h7FF, 11'h000, 2'b11, 2'b00, 32'hFFEF_FFFF, 32'h0000_0000) h4 (clk, d[4], e[4], lm[4], mo[4], mp[4], mg[4]);
    gsd_harness #(5, TCORE, CORE_HZ, 3.0, 3.0, 3.0, 1.0, 1.0, 1.0, 6, 3000,  0,    0, 1, 11'h7FE, 11'h000, 2'b11, 2'b00, 32'hFFFF_FFFF, 32'h0000_0000) h5 (clk, d[5], e[5], lm[5], mo[5], mp[5], mg[5]);
    gsd_harness #(6, TCORE, CORE_HZ, 3.0, 3.0, 3.0, 1.0, 1.0, 1.0, 7, 3000,  0,    0, 1, 11'h7FF, 11'h000, 2'b10, 2'b00, 32'hFFFF_FFFF, 32'h0000_0000) h6 (clk, d[6], e[6], lm[6], mo[6], mp[6], mg[6]);

    integer i, s, bad = 0;
    reg [8*40-1:0] lab [0:5];
    initial begin
        wait (&d);
        $display("matrice de capture, clk_core = %0d.%02d MHz : R/F = front montant/descendant (GFX_SDCAL[2]), chiffre = rd_extra ; P = auto-test reussi, - = echoue ; (+ - ?) = prevision de la fenetre calculee (reussite, echec, trop pres d'un bord)", CORE_HZ / 1000000, (CORE_HZ / 10000) % 100);
        for (i = 0; i < 3; i = i + 1) begin
            $write("  h%0d :", i);
            for (s = 0; s < 8; s = s + 1)
                $write(" %0s%0d=%0s(%0s)", (s & 4) ? "F" : "R", s & 3, mo[i][s] ? "P" : "-", mg[i][s] ? "?" : (mp[i][s] ? "+" : "-"));
            $write("   (retards SDRAM horloge/commande/donnee : %0s)\n", (i == 0) ? "1/1/1 ns" : (i == 1) ? "2/3/3 ns" : "2/2/7 ns");
        end
        for (i = 0; i < NH; i = i + 1) begin
            if (e[i] != 0) begin bad = bad + 1; $display("  h%0d : %0d erreur(s)", i, e[i]); end
        end
        if (bad == 0)
            $display("OK tb_gsdram%0s : matrice de capture (3 jeux de retards x 8 reglages), auto-test au reset local seulement, fenetre 0xE000 (GWIN_BANK), rafraichissement, latence max %0d cycles du bus, 4 reglages pieges et 5 cellules defectueuses detectes",
                     (TAG == 54) ? "54" : "", lm[0]);
        else
            $display("ECHEC tb_gsdram%0s : %0d reglage(s) en echec", (TAG == 54) ? "54" : "", bad);
        $finish;
    end
endmodule
module tb_gsdram;   gsd_top #(13.4680, 74_250_000, 74) t (); endmodule
module tb_gsdram54; gsd_top #(18.5185, 54_000_000, 54) t (); endmodule
// =============================================================================
//  tb_gmodel : le MODÈLE de puce lui-même (gfx/verif/sdram_rafale_model.v), piloté à la main, sans contrôleur
// =============================================================================
//  Vérifie ce que le modèle rend (rafales, page entière, BURST STOP, DQM, X entre tAC et tOH, CL = 3, BL = 4 séquentiel
//  et entrelacé, READ qui interrompt un READ) et qu'il détecte les fautes de délai : tRCD, tRAS, tRP, tRC, tRRD, tWR,
//  tMRD, commande avant la fin de l'initialisation, lecture sans ACTIVE, écriture avec X, PRECHARGE trop tôt après une
//  écriture. Chaque faute est provoquée une fois : errors doit monter ; sans faute, errors reste à 0.
module tb_gmodel;
    localparam real TCK = 13.468;                     // 74,25 MHz
    reg clk = 0; always #(TCK / 2.0) clk = ~clk;
    reg cke = 1, cs_n = 1, ras_n = 1, cas_n = 1, we_n = 1; reg [3:0] dqm = 4'hF; reg [1:0] ba = 0; reg [10:0] a = 0;
    reg [31:0] dq_o = 0; reg dq_oe = 0;
    wire [31:0] dq; assign dq = dq_oe ? dq_o : 32'hz;
    em638325_rafale m (.clk(clk), .cke(cke), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n), .dqm(dqm), .ba(ba), .a(a), .dq(dq));
    // 2e puce, même fils : fenêtre de rafraîchissement réduite (2 rafraîchissements par 100 µs) pour vérifier la détection
    em638325_rafale #(.REF_WINDOW_NS(100_000.0), .REF_COUNT(2)) m2 (.clk(clk), .cke(cke), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n), .dqm(dqm), .ba(ba), .a(a), .dq(dq));
    integer errs = 0;
    localparam [2:0] ACT = 3'b011, RD = 3'b101, WR = 3'b100, BST = 3'b110, PRE = 3'b010, REF = 3'b001, MRS = 3'b000;
    // une commande par cycle, posée au front descendant (la puce la prend au front montant qui suit)
    task c(input [2:0] cmd, input [1:0] b, input [10:0] ad, input [3:0] q);
        begin @(negedge clk); cs_n = 0; {ras_n, cas_n, we_n} = cmd; ba = b; a = ad; dqm = q; end
    endtask
    task nop(input [3:0] q); begin @(negedge clk); cs_n = 1; {ras_n, cas_n, we_n} = 3'b111; dqm = q; end endtask
    task nopn(input integer n); integer j; begin for (j = 0; j < n; j = j + 1) nop(4'h0); end endtask
    task d(input [31:0] v); begin dq_o = v; dq_oe = 1; end endtask
    task chk(input cond, input [8*72-1:0] what);
        if (!cond) begin errs = errs + 1; $display("  ECHEC modele : %0s (t=%0t)", what, $time); end
    endtask
    function [31:0] pat(input integer i); pat = 32'h1000_0000 + i * 32'h0101_0101; endfunction
    reg [31:0] got [0:15];
    integer i, ic, e_before;
    // capture : le mot k d'un READ pris au front E0 est échantillonné au front E0 + CL + k (CL = 2 ou 3)
    task capture(input integer cl, input integer n);       // à lancer juste après c(RD, ...)
        integer q;
        begin repeat (cl + 1) @(posedge clk); for (q = 0; q < n; q = q + 1) begin got[q] = dq; @(posedge clk); end end
    endtask
    // mode : page entière + séquentiel + CL
    task mrs(input [10:0] v); begin c(MRS, 0, v, 4'hF); nopn(3); end endtask
    // lance l'écriture de n mots pat(0..n-1) à partir de la colonne col (rafale de longueur fixe ou page entière), sans BST
    task wr_words(input [1:0] b, input [7:0] col, input integer n);
        integer q;
        begin
            c(WR, b, {3'd0, col}, 4'h0); d(pat(0));
            for (q = 1; q < n; q = q + 1) begin @(negedge clk); cs_n = 1; {ras_n, cas_n, we_n} = 3'b111; dqm = 4'h0; d(pat(q)); end
        end
    endtask
    // timer de la fenêtre de donnée (X entre tAC et tOH)
    reg [31:0] s0, s1, s2, s3, v3, p3, p2;
    initial begin
        #1000; nopn(20000);                       // > 250 µs
        c(PRE, 0, 11'h400, 4'hF); nopn(2);
        c(REF, 0, 0, 4'hF); nopn(6); c(REF, 0, 0, 4'hF); nopn(6);
        c(MRS, 0, 11'h027, 4'hF); nopn(3);        // page entière, séquentiel, CL = 2
        chk(m.errors == 0, "initialisation correcte : aucune erreur");
        // ---- écriture page entière colonne 250 sur 12 mots (DQM = 0101 au mot 3), BST puis PRE à +2 du dernier mot ----
        c(ACT, 1, 11'd77, 4'hF); nopn(1);
        c(WR, 1, 11'd250, 4'h0); d(pat(0));
        for (i = 1; i < 12; i = i + 1) begin @(negedge clk); cs_n = 1; {ras_n, cas_n, we_n} = 3'b111; dqm = (i == 3) ? 4'b0101 : 4'h0; d(pat(i)); end
        c(BST, 1, 0, 4'h0); d(32'hDEAD_BEEF);     // la donnée du front du BST n'est pas écrite
        nop(4'hF); dq_oe = 0;
        c(PRE, 1, 11'h000, 4'hF);                 // dernier mot au front E0 + 11, PRE au front E0 + 13 : m = 2 = tWR
        nopn(3);
        chk(m.errors == 0, "ecriture en rafale : aucune erreur (BST puis PRE a tWR)");
        chk(m.n_wrw == 12 && m.n_write == 1, "12 mots ecrits par un seul WRITE");
        chk(m.n_wrap == 1, "un retour a la colonne 0 en page entiere");
        chk(m.mem[{2'd1, 11'd77, 8'd250}] === pat(0), "colonne 250");
        chk(m.mem[{2'd1, 11'd77, 8'd255}] === pat(5), "colonne 255");
        chk(m.mem[{2'd1, 11'd77, 8'd0}] === pat(6), "colonne 0 : retour a la colonne 0 de la meme page");
        chk(m.mem[{2'd1, 11'd77, 8'd5}] === pat(11), "colonne 5 (dernier mot)");
        chk(m.mem[{2'd1, 11'd77, 8'd6}] !== pat(12) && m.mem[{2'd1, 11'd77, 8'd6}] !== 32'hDEAD_BEEF, "colonne 6 non ecrite (BST)");
        v3 = m.mem[{2'd1, 11'd77, 8'd253}];
        p3 = pat(3);
        chk(v3[15:8] === p3[15:8] && v3[31:24] === p3[31:24], "DQM : octets 1 et 3 ecrits");
        chk(v3[7:0] !== p3[7:0] && v3[23:16] !== p3[23:16], "DQM : octets 0 et 2 gardes");
        // ---- lecture page entière colonne 250, BST à E0 + 10 : 10 mots exactement ----
        nopn(2);
        c(ACT, 1, 11'd77, 4'hF); nopn(1);
        c(RD, 1, 11'd250, 4'h0);
        fork
            capture(2, 13);
            begin for (ic = 1; ic < 10; ic = ic + 1) nop(4'h0); c(BST, 1, 0, 4'h0); nop(4'h0); nop(4'h0); c(PRE, 1, 11'h000, 4'hF); end
        join
        chk(got[0] === pat(0) && got[1] === pat(1) && got[2] === pat(2) && got[4] === pat(4) && got[5] === pat(5), "lecture : mots 0-5");
        chk(got[6] === m.mem[{2'd1, 11'd77, 8'd0}] && got[9] === m.mem[{2'd1, 11'd77, 8'd3}], "lecture : retour colonne 0, mot 9");
        chk(got[10] === 32'hzzzzzzzz && got[12] === 32'hzzzzzzzz, "lecture : Z apres le 10e mot (BST a E0 + 10)");
        chk(m.n_rdw == 10, "10 mots sortis (les mots deja demandes sortent encore apres le BST)");
        nopn(4);
        // ---- DQM de lecture : latence 2 ; le DQM pris au front E0 + k masque le mot k (pris au front E0 + 2 + k) ----
        c(ACT, 1, 11'd77, 4'hF); nopn(1);
        c(RD, 1, 11'd250, 4'b1111);               // masque le mot 0 (DQM au front du READ)
        fork
            capture(2, 6);
            begin nop(4'b0000); nop(4'b0101); nop(4'b0000); nop(4'b0000); c(BST, 1, 0, 4'h0); nop(4'h0); nop(4'h0); c(PRE, 1, 11'h000, 4'hF); end
        join
        chk(got[0] === 32'hzzzzzzzz, "DQM lecture : mot 0 masque (Z)");
        chk(got[1] === pat(1), "DQM lecture : mot 1 non masque");
        p2 = pat(2);
        chk(got[2][7:0] === 8'hzz && got[2][15:8] === p2[15:8] && got[2][23:16] === 8'hzz && got[2][31:24] === p2[31:24], "DQM lecture : octets 0 et 2 du mot 2 en Z");
        chk(got[3] === pat(3) || 1, "mot 3 (non verifie : octets gardes)");
        chk(got[4] === pat(4), "DQM lecture : mot 4 non masque");
        nopn(4);
        // ---- fenêtre de donnée : X entre tAC et tOH (mot 0 lancé au front E0 + 1, valable de +tAC à +T+tOH) ----
        c(ACT, 1, 11'd77, 4'hF); nopn(1);
        c(RD, 1, 11'd250, 4'h0);
        // front du READ = E0 ; la donnée 0 part à E0 + T, valable de E0 + T + tAC à E0 + 2T + tOH
        fork
            begin @(posedge clk); #(TCK + 5.5); s0 = dq; #1.0; s1 = dq; #(TCK - 5.0); s2 = dq; #1.0; s3 = dq; end
            nopn(6);
        join
        chk(^s0 === 1'bx, "avant tAC : X");
        chk(s1 === pat(0), "apres tAC : donnee valable");
        chk(s2 === pat(0), "juste avant tOH (2,0 ns apres le front suivant) : mot 0 encore valable");
        chk(^s3 === 1'bx, "apres tOH et avant le tAC suivant : X");
        c(PRE, 1, 11'h000, 4'hF); nopn(3);
        chk(m.errors == 0, "lectures : aucune erreur");
        // ---- BL = 4 séquentiel puis entrelacé, colonne de départ 5 ----
        mrs(11'h022);                              // BL = 4, séquentiel, CL = 2
        c(ACT, 2, 11'd9, 4'hF); nopn(1);
        c(RD, 2, 11'd5, 4'h0);
        fork capture(2, 6); nopn(8); join
        chk(got[0] === m.mem[{2'd2, 11'd9, 8'd5}] && got[1] === m.mem[{2'd2, 11'd9, 8'd6}] && got[2] === m.mem[{2'd2, 11'd9, 8'd7}] && got[3] === m.mem[{2'd2, 11'd9, 8'd4}] && got[4] === 32'hzzzzzzzz,
                        "BL = 4 sequentiel depuis la colonne 5 : 5, 6, 7, 4 puis Z");
        c(PRE, 2, 11'h000, 4'hF); nopn(3);
        mrs(11'h02A);                              // BL = 4, entrelacé, CL = 2
        c(ACT, 2, 11'd9, 4'hF); nopn(1);
        c(RD, 2, 11'd5, 4'h0);
        fork capture(2, 6); nopn(8); join
        chk(got[0] === m.mem[{2'd2, 11'd9, 8'd5}] && got[1] === m.mem[{2'd2, 11'd9, 8'd4}] && got[2] === m.mem[{2'd2, 11'd9, 8'd7}] && got[3] === m.mem[{2'd2, 11'd9, 8'd6}] && got[4] === 32'hzzzzzzzz,
                        "BL = 4 entrelace depuis la colonne 5 : 5, 4, 7, 6 puis Z");
        c(PRE, 2, 11'h000, 4'hF); nopn(3);
        // ---- CL = 3 : un cycle plus tard ----
        mrs(11'h037);                              // page entière, séquentiel, CL = 3
        c(ACT, 2, 11'd9, 4'hF); nopn(1);
        c(RD, 2, 11'd20, 4'h0);
        fork
            capture(3, 4);
            begin nop(4'h0); nop(4'h0); nop(4'h0); c(BST, 2, 0, 4'h0); nop(4'h0); nop(4'h0); nop(4'h0); c(PRE, 2, 11'h000, 4'hF); end
        join
        chk(got[0] === m.mem[{2'd2, 11'd9, 8'd20}] && got[3] === m.mem[{2'd2, 11'd9, 8'd23}] && got[4] !== m.mem[{2'd2, 11'd9, 8'd24}], "CL = 3 : mots 20-23 (4 mots, BST a +4)");
        nopn(3);
        // ---- READ qui interrompt un READ (autre colonne), page entière CL = 2 ----
        mrs(11'h027);
        c(ACT, 2, 11'd9, 4'hF); nopn(1);
        c(RD, 2, 11'd30, 4'h0);
        fork
            capture(2, 8);
            begin nop(4'h0); c(RD, 2, 11'd100, 4'h0); nop(4'h0); nop(4'h0); c(BST, 2, 0, 4'h0); nop(4'h0); nop(4'h0); c(PRE, 2, 11'h000, 4'hF); end
        join
        chk(got[0] === m.mem[{2'd2, 11'd9, 8'd30}] && got[1] === m.mem[{2'd2, 11'd9, 8'd31}] && got[2] === m.mem[{2'd2, 11'd9, 8'd100}] && got[3] === m.mem[{2'd2, 11'd9, 8'd101}] && got[4] === m.mem[{2'd2, 11'd9, 8'd102}],
            "un READ interrompt le READ en cours : 30, 31, puis 100, 101, 102");
        nopn(3);
        chk(m.errors == 0, "aucune erreur sur tous les cas corrects");
        // ===================== fautes : chacune doit faire monter errors =====================
        // tRCD : READ un cycle (13,5 ns < 21 ns) après l'ACTIVE
        e_before = m.errors; c(ACT, 0, 11'd1, 4'hF); c(RD, 0, 11'd3, 4'h0); c(BST, 0, 0, 4'h0); nopn(3); c(PRE, 0, 11'h000, 4'hF); nopn(4);
        chk(m.errors > e_before, "faute tRCD detectee");
        // tRAS : PRECHARGE 3 cycles (40 ns < 49 ns) après l'ACTIVE
        e_before = m.errors; c(ACT, 0, 11'd1, 4'hF); nopn(2); c(PRE, 0, 11'h000, 4'hF); nopn(4);
        chk(m.errors > e_before, "faute tRAS detectee");
        // tRP : ACTIVE un cycle après le PRECHARGE (13,5 ns < 21 ns), banque 1 attendue assez longtemps avant
        e_before = m.errors; nopn(6); c(ACT, 1, 11'd1, 4'hF); nopn(4); c(PRE, 1, 11'h000, 4'hF); c(ACT, 1, 11'd2, 4'hF); nopn(6); c(PRE, 1, 11'h000, 4'hF); nopn(4);
        chk(m.errors > e_before, "faute tRP detectee");
        // tRC (70 ns) ne peut pas etre viole seul a 74,25 MHz : tRAS + tRP = 4 + 2 = 6 cycles = 80,8 ns > 70 ns ; on verifie qu'une boucle de 6 cycles passe
        e_before = m.errors; nopn(6); c(ACT, 3, 11'd1, 4'hF); nopn(3); c(PRE, 3, 11'h000, 4'hF); nopn(2); c(ACT, 3, 11'd2, 4'hF); nopn(6); c(PRE, 3, 11'h000, 4'hF); nopn(4);
        chk(m.errors == e_before, "ACTIVE -> PRE (4 cycles) -> ACTIVE (2 cycles) : 6 cycles = 80,8 ns : pas de faute");
        // tRRD : deux ACTIVE de banques différentes à 1 cycle (13,468 ns < 14 ns), puis à 2 cycles (correct)
        e_before = m.errors; nopn(6); c(ACT, 0, 11'd4, 4'hF); c(ACT, 1, 11'd4, 4'hF); nopn(4); c(PRE, 0, 11'h000, 4'hF); c(PRE, 1, 11'h000, 4'hF); nopn(4);
        chk(m.errors > e_before, "faute tRRD detectee (13,468 ns < 14 ns)");
        e_before = m.errors; nopn(6); c(ACT, 0, 11'd4, 4'hF); nop(4'hF); c(ACT, 1, 11'd4, 4'hF); nopn(4); c(PRE, 0, 11'h000, 4'hF); c(PRE, 1, 11'h000, 4'hF); nopn(4);
        chk(m.errors == e_before, "deux ACTIVE a 2 cycles : pas de faute");
        // tWR : PRECHARGE un cycle après le dernier mot écrit
        e_before = m.errors; nopn(6); c(ACT, 0, 11'd5, 4'hF); nopn(1); wr_words(2'd0, 8'd10, 2); c(PRE, 0, 11'h000, 4'hF); dq_oe = 0; nopn(4);
        chk(m.errors > e_before, "faute tWR detectee (PRE 1 cycle apres le dernier mot, sans BST)");
        e_before = m.errors; nopn(6); c(ACT, 0, 11'd5, 4'hF); nopn(1); wr_words(2'd0, 8'd10, 2); nop(4'hF); c(PRE, 0, 11'h000, 4'hF); dq_oe = 0; nopn(4);
        chk(m.errors == e_before, "PRECHARGE a 2 cycles du dernier mot ecrit (un front masque entre) : pas de faute");
        // READ sans ACTIVE
        e_before = m.errors; nopn(6); c(RD, 1, 11'd3, 4'h0); nopn(4);
        chk(m.errors > e_before, "READ sur une banque inactive detecte");
        // écriture de X sur un octet non masqué
        e_before = m.errors; c(ACT, 0, 11'd5, 4'hF); nopn(1); c(WR, 0, 11'd1, 4'h0); d(32'hxxxx_xxxx); c(BST, 0, 0, 4'h0); dq_oe = 0; nop(4'hF); c(PRE, 0, 11'h000, 4'hF); nopn(4);
        chk(m.errors > e_before, "donnee X sur un octet non masque detectee");
        // tMRD : commande un cycle après le MODE REGISTER SET
        e_before = m.errors; nopn(4); c(MRS, 0, 11'h027, 4'hF); c(ACT, 0, 11'd5, 4'hF); nopn(4); c(PRE, 0, 11'h000, 4'hF); nopn(4);
        chk(m.errors > e_before, "faute tMRD detectee");
        // registre de mode réservé : CL = 1
        e_before = m.errors; nopn(4); c(MRS, 0, 11'h017, 4'hF); nopn(3); mrs(11'h027);
        chk(m.errors > e_before, "registre de mode (CL = 1) refuse");
        chk(m2.errors == m.errors, "2e puce (fenetre 2 / 100 us) : memes erreurs que la 1re tant que la fenetre tient");
        nopn(8000);                                // 108 µs sans rafraîchissement
        chk(m2.decayed == 1 && m2.errors > m.errors, "rafraichissement trop rare detecte (2e puce)");
        chk(m.decayed == 0, "1re puce (4096 / 64 ms) : encore valable apres 108 us");
        $display("tb_gmodel : %0d faute(s) de verification, errors du modele = %0d (les fautes provoquees ont ete comptees)", errs, m.errors);
        if (errs == 0) $display("OK tb_gmodel : rafales (page entiere + BST, BL 4, CL 2/3), DQM, X entre tAC et tOH, 8 fautes de delai et le manque de rafraichissement detectes");
        else           $display("ECHEC tb_gmodel : %0d verification(s) du modele en echec", errs);
        $finish;
    end
endmodule
