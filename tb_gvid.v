// =============================================================================
//  IM-1 — bancs de test de la VIDÉO de la carte graphique (rapport 16, étape 2)
// =============================================================================
//  Écrits par le vérificateur À PARTIR DU RAPPORT 16 (§4.2, §4.3, §6.2, §8.1, §8.2, §8.3, §12.2) et de la vidéo de la
//  carte CPU (im1r_video, im1r_tmds_encoder : référence du 480p), sans lire le code vidéo de la carte graphique.
//
//    tb_gmire   im1gfx_core seul + pont im1r_gbridge (tb_gmire720 : le même cas 1 en 720p, à part pour la durée).
//               Réglage « petit » (SIM_PETIT = 1) : (1) bus_rst_n = 0 et bus_clk arrêtée → mire ; (2) bus_clk bat,
//               bus_rst_n = 0 → mire ; (3) bus vivant : GFX_DISP = 0 → pas de mire, GFX_DISP = 2 écrit par le bus → mire,
//               GFX_DISP = 0 → plus de mire ; le changement n'a lieu qu'entre deux images (§4.2 : la trame pendant
//               laquelle on écrit reste entière) ; GFX_STAT[6] et GFX_VFRAME lus par le bus pendant 4 images ;
//               (4) bus_rst_n = 1 mais bus_clk s'arrête → mire (chien de garde, §4.3), puis repart → image d'avant ;
//               (5) bus_rst_n = 0 avec GFX_DISP = 2 → mire, puis bus_rst_n = 1 → GFX_DISP revenu à 0.
//               Réglages « 720p » et « 480p » (vrais formats) : cas (1), une image chacun.
//    tb_gtexte  texte hérité 80×30 (miroir de la VRAM et des registres envoyé par le bus) ; tb_gtexte720 : le 720p.
//               480p : image IDENTIQUE pixel pour pixel à celle de la carte CPU (im1r_video du dépôt, même VRAM, mêmes
//               registres, curseur fixe CURSOR_CTRL = 1 : les deux cartes n'ont pas la même phase de clignotement).
//               720p : image = modèle Python gfx/verif/modele_texte720.py (§8.2) ; tous les traits horizontaux d'une
//               ligne de police font exactement 2 lignes, les espaces d'une ligne 1 ligne. GFX_VFRAME et GFX_STAT[6].
//
//  Chaque image est vérifiée DEUX fois : sur dbg_rgb/dbg_de/dbg_hs/dbg_vs, et sur les 3 flux TMDS décodés par un
//  décodeur écrit ici d'après la norme DVI 1.0 (données en zone active ; 4 symboles de contrôle en blanking, hsync = C0
//  et vsync = C1 sur le canal bleu, C0 = C1 = 0 sur le rouge et le vert). Chaque symbole de données est en plus
//  ré-encodé par l'algorithme DVI (minimisation des transitions + équilibre continu, disparité remise à 0 pendant le
//  blanking) : le symbole envoyé doit être exactement celui-là.
//  Balayages contrôlés à chaque pixel, en continu (y compris pendant les changements de cas) : de, hsync, vsync avec
//  leurs polarités (§8.1). vsync est lu au milieu de chaque ligne et ne peut changer qu'en h = 0 ou au début de hsync.
//
//  Hypothèses (non écrites dans le rapport) : dbg_rgb = {R[23:16], V[15:8], B[7:0]} ; dbg_hs/dbg_vs portent les niveaux
//  envoyés au TMDS (polarité comprise) ; dbg_rgb est aligné sur dbg_de.
//
//  Lancement : voir gfx/verif/LISEZMOI.md (depuis la racine du dépôt ; python3 gfx/verif/modele_texte720.py d'abord).
// =============================================================================
`timescale 1ns/1ps

`ifndef GVID_FONT
`define GVID_FONT "font_ref.hex"
`endif
`ifndef GVID_VRAM
`define GVID_VRAM "build/verif/gtexte_vram.hex"
`endif
`ifndef GVID_REGS
`define GVID_REGS "build/verif/gtexte_regs.hex"
`endif
`ifndef GVID_IMG720
`define GVID_IMG720 "build/verif/gtexte_720.hex"
`endif


// =============================================================================
//  Contrôle d'un flux vidéo : balayage (de, hsync, vsync à chaque pixel) + capture d'une image complète
// =============================================================================
//  TMDS = 0 : le flux est dbg_de / dbg_hs / dbg_vs / dbg_rgb.
//  TMDS = 1 : le flux est q = {canal 2 (rouge), canal 1 (vert), canal 0 (bleu)}, 10 bits chacun, décodé ici d'après la
//    norme DVI 1.0 : un des 4 symboles de contrôle → blanking, {C1, C0} = {vsync, hsync} sur le bleu, C1 = C0 = 0 sur le
//    rouge et le vert ; sinon donnée (q[9] = 1 : octet inversé ; q[8] = 1 : d[i] = m[i] ^ m[i-1], 0 : XNOR). Les trois
//    canaux doivent être d'accord (tous contrôle ou tous données). Pendant les données, hsync/vsync gardent leur dernier
//    état (comme un récepteur). Chaque symbole de données est RÉ-ENCODÉ par l'algorithme DVI (fig. 3-5 : minimisation
//    des transitions, équilibre continu avec la disparité cnt remise à 0 pendant le blanking) : le symbole reçu doit
//    être exactement celui-là. Décodage et ré-encodage passent par des tables calculées au départ (vitesse).
//  Accrochage : premier début de hsync → h = HS0 ; puis première ligne où vsync (lu au milieu de la ligne) devient
//  actif → v = VS0. Ensuite h, v avancent seuls et tout est comparé aux valeurs attendues, à chaque pixel :
//  de = (h < HACT et v < VACT) ; hsync actif pour HS0 ≤ h ≤ HS1 ; vsync actif (au milieu de la ligne) pour
//  VS0 ≤ v ≤ VS1, et vsync ne change qu'en h = 0 ou h = HS0 (les deux conventions courantes).
//  cap_req change → l'image complète suivante (pixels (0, 0) … (HACT-1, VACT-1)) est rangée dans img, puis
//  cap_done = cap_req.
module gvid_chk #(
    parameter HACT = 160, HTOT = 200, HS0 = 170, HS1 = 179,
    parameter VACT = 90,  VTOT = 100, VS0 = 93,  VS1 = 94,
    parameter POL  = 1,                   // 1 : synchros actives à 1
    parameter TMDS = 0,
    parameter CAP  = 1,                   // 0 : pas de capture (pas de mémoire)
    parameter NOM  = "dbg"
) (
    input  wire        clk,
    input  wire        de, hs, vs,
    input  wire [23:0] rgb,
    input  wire [29:0] q,
    input  wire [7:0]  cap_req,
    output reg  [7:0]  cap_done
);
    // ---------------- tables DVI ----------------
    reg [10:0] dec [0:1023];              // {contrôle, C1, C0, donnée[7:0]}
    reg [15:0] enc [0:8191];              // [{ci, d}] → {hors bornes, q[9:0], ci suivant} ; ci = (cnt + 32) / 2
    integer    ti, tj, tn1, tn1q, tcnt, tnx;
    reg [9:0]  tq; reg [7:0] tm, td; reg [8:0] tqm; reg tx;
    initial if (TMDS) begin
        for (ti = 0; ti < 1024; ti = ti + 1) begin
            tq = ti;
            tm = tq[9] ? ~tq[7:0] : tq[7:0];
            td[0] = tm[0];
            for (tj = 1; tj < 8; tj = tj + 1) td[tj] = tq[8] ? (tm[tj] ^ tm[tj-1]) : ~(tm[tj] ^ tm[tj-1]);
            case (tq)
                10'b1101010100: dec[ti] = {3'b100, 8'h00};
                10'b0010101011: dec[ti] = {3'b101, 8'h00};
                10'b0101010100: dec[ti] = {3'b110, 8'h00};
                10'b1010101011: dec[ti] = {3'b111, 8'h00};
                default:        dec[ti] = {3'b000, td};
            endcase
        end
        for (ti = 0; ti < 8192; ti = ti + 1) begin
            td = ti[7:0]; tcnt = 2 * (ti >> 8) - 32;
            tn1 = 0; for (tj = 0; tj < 8; tj = tj + 1) tn1 = tn1 + td[tj];
            tx = (tn1 > 4) || (tn1 == 4 && td[0] == 1'b0);                 // 1 = XNOR
            tqm[0] = td[0];
            for (tj = 1; tj < 8; tj = tj + 1) tqm[tj] = tx ? ~(tqm[tj-1] ^ td[tj]) : (tqm[tj-1] ^ td[tj]);
            tqm[8] = ~tx;
            tn1q = 0; for (tj = 0; tj < 8; tj = tj + 1) tn1q = tn1q + tqm[tj];
            if (tcnt == 0 || tn1q == 4) begin
                tq = {~tqm[8], tqm[8], tqm[8] ? tqm[7:0] : ~tqm[7:0]};
                tnx = tqm[8] ? tcnt + (2 * tn1q - 8) : tcnt + (8 - 2 * tn1q);
            end else if ((tcnt > 0 && tn1q > 4) || (tcnt < 0 && tn1q < 4)) begin
                tq = {1'b1, tqm[8], ~tqm[7:0]};
                tnx = tcnt + 2 * tqm[8] + (8 - 2 * tn1q);
            end else begin
                tq = {1'b0, tqm[8], tqm[7:0]};
                tnx = tcnt - 2 * (1 - tqm[8]) + (2 * tn1q - 8);
            end
            enc[ti] = {(tnx < -32 || tnx > 30) ? 1'b1 : 1'b0, tq, tnx[5:1] + 5'd16};
        end
    end

    // ---------------- balayage ----------------
    reg [23:0] img [0:(CAP ? HACT * VACT : 1) - 1];
    integer    h = 0, v = 0, ia = 0;
    integer    nerr = 0, nenc = 0, nsym = 0, n_vbs = 0, nfr = 0;
    reg [1:0]  st = 0;
    reg        locked = 0, vb = 0, capt = 0, hs_p = 1'bx, vs_p = 1'bx, smp_p = 1'bx;
    reg        f_ha = 0, f_hs = 0, f_va = 0, f_vs = 0;           // h < HACT, HS0 ≤ h ≤ HS1, v < VACT, VS0 ≤ v ≤ VS1
    reg [7:0]  tgt;
    realtime   t_vbs = -1.0e12, t_vbe = -1.0e12;               // dernier début de blanking vertical, dernier changement de vb
    reg        pol;
    initial begin cap_done = 0; pol = (POL != 0); end
    // flux décodé
    reg        s_de, s_hs, s_vs, s_bad, hs_h = 1'bx, vs_h = 1'bx, known = 0;
    reg [23:0] s_rgb;
    reg [10:0] er, eg, eb;
    reg [15:0] xr, xg, xb;
    reg [4:0]  ir = 16, ig = 16, ib = 16;

    task err(input [8*48-1:0] what);
        begin
            nerr = nerr + 1;
            if (nerr <= 5) $display("    [%0s] ERREUR %0s (h = %0d, v = %0d, t = %0t)", NOM, what, h, v, $time);
        end
    endtask

    always @(posedge clk) begin
        // ---- le pixel de ce cycle ----
        if (!TMDS) begin
            s_de = de; s_hs = hs; s_vs = vs; s_rgb = rgb; s_bad = 1'b0;
        end else if (^q === 1'bx) begin
            s_de = 1'bx; s_hs = 1'bx; s_vs = 1'bx; s_rgb = 24'hxxxxxx; s_bad = 1'b1; known = 0;
        end else begin
            er = dec[q[29:20]]; eg = dec[q[19:10]]; eb = dec[q[9:0]];
            s_bad = (er[10] != eb[10]) || (eg[10] != eb[10]) || (er[10] && er[9:8] != 2'b00) || (eg[10] && eg[9:8] != 2'b00);
            s_de  = ~eb[10];
            s_rgb = {er[7:0], eg[7:0], eb[7:0]};
            if (eb[10]) begin
                hs_h = eb[8]; vs_h = eb[9];
                ir = 16; ig = 16; ib = 16; known = 1;                    // blanking : disparité remise à 0
            end else if (known && !s_bad) begin
                xr = enc[{ir, er[7:0]}]; xg = enc[{ig, eg[7:0]}]; xb = enc[{ib, eb[7:0]}];
                nsym = nsym + 3;
                if (xr[14:5] !== q[29:20] || xg[14:5] !== q[19:10] || xb[14:5] !== q[9:0] || xr[15] || xg[15] || xb[15]) begin
                    nenc = nenc + 1;
                    if (nenc <= 3) $display("    [%0s] ERREUR codage : symboles %h %h %h, l'algorithme DVI donne %h %h %h (donnees %h, t = %0t)",
                                            NOM, q[29:20], q[19:10], q[9:0], xr[14:5], xg[14:5], xb[14:5], s_rgb, $time);
                end
                ir = xr[4:0]; ig = xg[4:0]; ib = xb[4:0];
            end
            s_hs = hs_h; s_vs = vs_h;
        end
        // ---- contrôles ----
        if (st == 2) begin
            if (s_de !== (f_ha & f_va))                             err("de faux");
            if (s_hs !== (f_hs ? pol : !pol))                       err("hsync faux");
            if (h == HACT / 2 && s_vs !== (f_vs ? pol : !pol))      err("vsync faux (milieu de ligne)");
            if (s_vs !== vs_p && h != 0 && h != HS0)                err("vsync change hors de h = 0 / debut de hsync");
            if (s_bad)                                              err("symboles TMDS incoherents (canaux) ou X");
            if (h == 0 && v == 0 && !capt && cap_req != cap_done) begin capt = 1; tgt = cap_req; ia = 0; end
            if (capt && f_ha && f_va) begin
                if (CAP) img[ia] = s_rgb;
                ia = ia + 1;
                if (ia == HACT * VACT) begin capt = 0; cap_done = tgt; end
            end
        end else if (st == 0) begin
            if (s_hs === pol && hs_p === !pol) begin st = 1; h = HS0; f_hs = 1; end      // début de hsync : h = HS0
        end else if (h == HACT / 2) begin                                                // st = 1 : vsync au milieu des lignes
            if (s_vs === pol && smp_p === 1'b0) begin
                st = 2; v = VS0; locked = 1; f_va = (VS0 < VACT); f_vs = 1; f_ha = 1;
            end
            smp_p = (s_vs === pol);
        end
        hs_p = s_hs; vs_p = s_vs;
        // ---- pixel suivant ----
        if (st != 0) begin
            h = h + 1;
            if (h == HACT) f_ha = 0;
            if (h == HS0) f_hs = 1;
            if (h == HS1 + 1) f_hs = 0;
            if (h == HTOT) begin
                h = 0; f_ha = 1;
                if (st == 2) begin
                    v = v + 1;
                    if (v == VTOT) begin v = 0; nfr = nfr + 1; vb = 0; t_vbe = $realtime; f_va = 1; end
                    if (v == VACT) begin n_vbs = n_vbs + 1; vb = 1; t_vbs = $realtime; t_vbe = $realtime; f_va = 0; end
                    if (v == VS0) f_vs = 1;
                    if (v == VS1 + 1) f_vs = 0;
                end
            end
        end
    end
endmodule


// =============================================================================
//  Un réglage : pont + carte graphique + contrôles ; SEQ choisit le scénario
// =============================================================================
module gvid_card #(
    parameter VIDEO_720P = 1,
    parameter SIM_PETIT  = 1,
    parameter SEQ        = 0,             // 0 : mire, cas 1 à 5 ; 1 : mire, cas 1 seul ; 2 : texte hérité
    parameter real TPIX  = 13.4680135,    // période de clk_pix de la carte graphique (ns)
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
    localparam REF  = (SEQ == 2) && !VIDEO_720P && !SIM_PETIT;     // vidéo de la carte CPU en référence (480p)
    localparam M720 = (SEQ == 2) &&  VIDEO_720P && !SIM_PETIT;     // modèle Python (720p)

    // ---------------- horloges ----------------
    reg run = 1;
    reg clk = 0, clk_core = 0, clk_pg = 0;
    always #(39.6825397 / 2.0) if (run) clk = ~clk;                 // clk_pix de la carte CPU (25,2 MHz) : le pont
    initial begin #0.37; forever #(13.4680135 / 2.0) if (run) clk_core = ~clk_core; end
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

    // ---------------- les fils (retards fixes) ----------------
    wire bclk_src = bclk_en & ~clk;      // bus_clk = ~clk_pix ; arrêtée (tirée à 0) quand bclk_en = 0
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
    im1gfx_core #(.VIDEO_720P(VIDEO_720P), .SIM_PETIT(SIM_PETIT), .CORE_HZ(74_250_000), .FONT_HEX(`GVID_FONT),
                  .SDCAL_INIT(3'b100), .SELFTEST_WORDS(64)) g (
        .bus_clk(g_clk), .bus_rst_n(g_rst_n), .bus_req(g_req), .bus_we(g_we),
        .bus_ad_i(bus_g), .bus_ad_o(g_ad_o), .bus_ad_oe(g_ad_oe), .bus_ack(g_ack), .bus_rdy_n(g_rdy_n),
        .clk_core(clk_core), .clk_pix(clk_pg), .rst_loc_n(rst_loc_n),
        .pll_vid_lock(1'b1), .pll_core_lock(1'b1),
        .tmds_r(tmds_r), .tmds_g(tmds_g), .tmds_b(tmds_b),
        .dbg_rgb(dbg_rgb), .dbg_de(dbg_de), .dbg_hs(dbg_hs), .dbg_vs(dbg_vs),
        .sd_cke(), .sd_cs_n(), .sd_ras_n(), .sd_cas_n(), .sd_we_n(), .sd_addr(), .sd_ba(), .sd_dqm(),
        .sd_dq_i(32'd0), .sd_dq_o(), .sd_dq_oe(),
        .leds()
    );
    wire [7:0] g_drv_at_cpu;
    assign #(4.0) g_drv_at_cpu = g_drv;
    assign bus_cpu = g_drv_at_cpu;
    assign #(4.0) ack_cpu   = g_ack;
    assign #(4.0) rdy_n_cpu = g_rdy_n;

    // ---------------- contrôles : dbg_* et TMDS décodé ----------------
    reg  [7:0] cap_n = 0, cap_r = 0;
    gvid_chk #(.HACT(HACT), .HTOT(HTOT), .HS0(HS0), .HS1(HS1), .VACT(VACT), .VTOT(VTOT), .VS0(VS0), .VS1(VS1),
               .POL(POL), .TMDS(0), .CAP(1), .NOM({NOM, " dbg"})) cd (
        .clk(clk_pg), .de(dbg_de), .hs(dbg_hs), .vs(dbg_vs), .rgb(dbg_rgb), .q(30'd0), .cap_req(cap_n), .cap_done());
    gvid_chk #(.HACT(HACT), .HTOT(HTOT), .HS0(HS0), .HS1(HS1), .VACT(VACT), .VTOT(VTOT), .VS0(VS0), .VS1(VS1),
               .POL(POL), .TMDS(1), .CAP(1), .NOM({NOM, " TMDS"})) ct (
        .clk(clk_pg), .de(1'b0), .hs(1'b0), .vs(1'b0), .rgb(24'd0), .q({tmds_r, tmds_g, tmds_b}), .cap_req(cap_n), .cap_done());

    // ---------------- référence 480p : vidéo de la carte CPU (im1r_video), même VRAM, mêmes registres ----------------
    reg  [15:0] vram  [0:3071];
    reg  [15:0] regs  [0:3];
    reg  [3:0]  e720  [0:(M720 ? 1280 * 720 : 1) - 1];
    reg  [7:0]  font  [0:4095];
    reg  [15:0] g_cpos = 0, g_cctl = 0, g_vcol = 16'h000F, g_vmode = 0;
    integer     ii;
    initial begin
        for (ii = 0; ii < 3072; ii = ii + 1) vram[ii] = 16'h0000;
        if (SEQ == 2) begin
            $readmemh(`GVID_VRAM, vram, 0, 2399);
            $readmemh(`GVID_REGS, regs);
            g_cpos = regs[0]; g_cctl = regs[1]; g_vcol = regs[2]; g_vmode = regs[3];
            $readmemh(`GVID_FONT, font);
        end
        if (M720) $readmemh(`GVID_IMG720, e720);
    end
    wire        clk_ref = REF ? clk_pg : 1'b0;
    reg         ref_rst_n = 0;
    initial #100 ref_rst_n = 1;
    wire [11:0] rv_a;
    reg  [15:0] rv_q = 0;
    always @(posedge clk_ref) rv_q <= vram[(rv_a < 12'd3072) ? rv_a : 12'd0];
    wire [9:0]  rt_r, rt_g, rt_b;
    im1r_video #(.FONT_HEX(`GVID_FONT)) u_ref (
        .clk(clk_ref), .rst_n(ref_rst_n), .vram_addr(rv_a), .vram_q(rv_q),
        .cursor_pos(g_cpos[11:0]), .cursor_ctrl(g_cctl[1:0]), .gfx_mode(g_vmode[0]), .gfx_colors(g_vcol[7:0]),
        .gfx_attr(g_vmode[1]), .gfx_fb4(g_vmode[2]), .ext_addr(), .ext_q(16'h0000), .vf_go(), .vf_line(),
        .pal_en(g_vmode[3]), .pal_we(1'b0), .pal_wa(4'd0), .pal_wd(12'd0), .pal_rq(), .attr_addr(), .attr_q(16'h0000),
        .vframe(), .tmds_r(rt_r), .tmds_g(rt_g), .tmds_b(rt_b)
    );
    gvid_chk #(.HACT(640), .HTOT(800), .HS0(656), .HS1(751), .VACT(480), .VTOT(525), .VS0(490), .VS1(491),
               .POL(0), .TMDS(REF), .CAP(REF), .NOM("480p carte CPU")) cr (
        .clk(clk_ref), .de(1'b0), .hs(1'b0), .vs(1'b0), .rgb(24'd0), .q({rt_r, rt_g, rt_b}), .cap_req(cap_r), .cap_done());

    // ---------------- outils ----------------
    task fail(input [8*100-1:0] what);
        begin
            errs = errs + 1;
            if (errs <= 12) $display("  [%0s] ERREUR %0s (t = %0t)", NOM, what, $time);
        end
    endtask

    integer cyc = 0, last_req = -10;
    always @(negedge clk) cyc = cyc + 1;
    task acc(input w, input [15:0] a, input [15:0] wd, output [15:0] rd);
        integer sc;
        begin
            @(negedge clk);
            while (cyc - last_req < 3) @(negedge clk);
            start_rd = !w; start_wr = w; addr = a; wdata = wd;
            last_req = cyc;
            @(negedge clk);
            start_rd = 0; start_wr = 0;
            #1 sc = 1;
            while (stall && sc < 100000) begin @(negedge clk); sc = sc + 1; end
            if (stall) fail("le CPU attend depuis 100 000 cycles");
            rd = rdata;
        end
    endtask
    reg [15:0] rd;
    task wr(input [15:0] a, input [15:0] v); acc(1, a, v, rd); endtask
    task rdchk(input [15:0] a, input [15:0] exp, input [15:0] mask, input [8*48-1:0] what);
        begin
            acc(0, a, 16'h0000, rd);
            if ((rd & mask) !== (exp & mask) || rfail !== 1'b0) begin
                errs = errs + 1;
                if (errs <= 12) $display("  [%0s] ERREUR %0s : lu %h (rfail %b), attendu %h (t = %0t)", NOM, what, rd, rfail, exp, $time);
            end
        end
    endtask
    localparam [15:0] A_ID = 16'hF0A0, A_STAT = 16'hF0A1, A_VFR = 16'hF0A4, A_TEST = 16'hF0A5, A_DISP = 16'hF0A9,
                      A_CPOS = 16'hF010, A_CCTL = 16'hF011, A_VMODE = 16'hF012, A_VCOL = 16'hF013;

    task wait_ready;
        integer t;
        begin
            t = 0;
            while (!stat[0] && t < 20000) begin @(negedge clk); t = t + 1; end
            if (!stat[0]) fail("la carte graphique n'est jamais prete (stat[0] = 0)");
            repeat (20) @(negedge clk);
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
    task wait_vbs(input integer n);                  // attend n débuts de blanking vertical (vus sur dbg_*)
        integer n0, t;
        begin
            n0 = cd.n_vbs; t = 0;
            while (cd.n_vbs < n0 + n && t < (n + 2) * VTOT) begin #(TL); t = t + 1; end
            if (cd.n_vbs < n0 + n) fail("pas de blanking vertical");
        end
    endtask
    task wait_line(input integer l);                 // attend que le balayage (dbg_*) soit sur la ligne l
        integer t;
        begin
            t = 0;
            while (cd.v != l && t < 4 * VTOT) begin #(TL / 2.0); t = t + 1; end
        end
    endtask
    task cap_start(input with_ref);                  // demande l'image complète suivante (dbg_*, TMDS, carte CPU)
        begin
            cap_n = cap_n + 1;
            if (with_ref) cap_r = cap_r + 1;
        end
    endtask
    task cap_wait(input with_ref);                   // attend qu'elle soit rangée
        integer t;
        begin
            t = 0;
            while ((cd.cap_done != cap_n || ct.cap_done != cap_n || (with_ref && cr.cap_done != cap_r)) && t < 4 * VTOT)
                begin #(TL); t = t + 1; end
            if (cd.cap_done != cap_n || ct.cap_done != cap_n || (with_ref && cr.cap_done != cap_r))
                fail("capture : pas d'image complete");
        end
    endtask
    task capture(input with_ref);
        begin cap_start(with_ref); cap_wait(with_ref); end
    endtask
    task wait_capt;                                  // attend que la capture demandée ait commencé
        integer t;
        begin
            t = 0;
            while (!cd.capt && t < 4 * VTOT) begin #(TL / 2.0); t = t + 1; end
            if (!cd.capt) fail("capture jamais commencee");
        end
    endtask

    // ---------------- la mire (§8.3) ----------------
    function [23:0] mire(input integer x, input integer y);
        if (x == 0 || x == HACT - 1 || y == 0 || y == VACT - 1) mire = 24'hFFFFFF;    // cadre blanc d'un pixel
        else case (x / (HACT / 8))
            0: mire = 24'hFFFFFF;  1: mire = 24'hFFFF00;  2: mire = 24'h00FFFF;  3: mire = 24'h00FF00;   // blanc jaune cyan vert
            4: mire = 24'hFF00FF;  5: mire = 24'hFF0000;  6: mire = 24'h0000FF;  default: mire = 24'h000000; // magenta rouge bleu noir
        endcase
    endfunction
    function [23:0] cga(input [3:0] c);              // palette CGA de la carte CPU (rapport 04 §5)
        case (c)
            4'h0: cga = 24'h000000;  4'h1: cga = 24'h0000AA;  4'h2: cga = 24'h00AA00;  4'h3: cga = 24'h00AAAA;
            4'h4: cga = 24'hAA0000;  4'h5: cga = 24'hAA00AA;  4'h6: cga = 24'hAA5500;  4'h7: cga = 24'hAAAAAA;
            4'h8: cga = 24'h555555;  4'h9: cga = 24'h5555FF;  4'hA: cga = 24'h55FF55;  4'hB: cga = 24'h55FFFF;
            4'hC: cga = 24'hFF5555;  4'hD: cga = 24'hFF55FF;  4'hE: cga = 24'hFFFF55;  default: cga = 24'hFFFFFF;
        endcase
    endfunction

    // compare l'image capturée (dbg et TMDS) à : 0 = la mire, 1 = pimg, 2 = modèle 720p, 3 = carte CPU (480p)
    reg [23:0] pimg [0:(SEQ == 0 ? NPIX : 1) - 1];
    integer    nb_d, nb_t, nb_x, nmire;
    task cmp_img(input integer quoi, input [8*72-1:0] what);
        integer i; reg [23:0] e, a, b;
        begin
            nb_d = 0; nb_t = 0; nb_x = 0;
            for (i = 0; i < NPIX; i = i + 1) begin
                case (quoi)
                    0: e = mire(i % HACT, i / HACT);
                    1: e = pimg[i];
                    2: e = cga(e720[i]);
                    default: e = cr.img[i];
                endcase
                a = cd.img[i]; b = ct.img[i];
                if (^e === 1'bx) nb_x = nb_x + 1;
                if (a !== e) begin
                    nb_d = nb_d + 1;
                    if (nb_d <= 3) $display("    [%0s] %0s : pixel (%0d, %0d) dbg_rgb = %h, attendu %h", NOM, what, i % HACT, i / HACT, a, e);
                end
                if (b !== e) begin
                    nb_t = nb_t + 1;
                    if (nb_t <= 3 && nb_d == 0) $display("    [%0s] %0s : pixel (%0d, %0d) TMDS = %h, attendu %h", NOM, what, i % HACT, i / HACT, b, e);
                end
            end
            if (nb_x) begin
                errs = errs + 1; $display("  [%0s] ERREUR %0s : %0d pixels X dans l'image de reference", NOM, what, nb_x);
            end
            if (nb_d || nb_t) begin
                errs = errs + 1;
                $display("  [%0s] ERREUR %0s : %0d pixels faux sur dbg_rgb, %0d sur le TMDS (sur %0d)", NOM, what, nb_d, nb_t, NPIX);
            end else
                $display("  [%0s] %0s : %0d pixels exacts (dbg_rgb et TMDS)", NOM, what, NPIX);
        end
    endtask
    task pas_mire(input [8*72-1:0] what);            // l'image n'est PAS la mire (moins de la moitié des pixels en commun, aucun X)
        integer i; reg [23:0] e;
        begin
            nmire = 0; nb_x = 0; nb_t = 0;
            for (i = 0; i < NPIX; i = i + 1) begin
                e = mire(i % HACT, i / HACT);
                if (cd.img[i] === e) nmire = nmire + 1;
                if (^cd.img[i] === 1'bx) nb_x = nb_x + 1;
                if (ct.img[i] !== cd.img[i]) nb_t = nb_t + 1;
            end
            if (nmire > NPIX / 2 || nb_x || nb_t) begin
                errs = errs + 1;
                $display("  [%0s] ERREUR %0s : %0d pixels comme la mire, %0d pixels X, %0d differences dbg/TMDS", NOM, what, nmire, nb_x, nb_t);
            end else
                $display("  [%0s] %0s : pas la mire (%0d pixels sur %0d en commun), dbg = TMDS", NOM, what, nmire, NPIX);
        end
    endtask
    task copy_p;
        integer i;
        for (i = 0; i < NPIX; i = i + 1) pimg[i] = cd.img[i];
    endtask

    // ---------------- GFX_STAT[6] et GFX_VFRAME lus par le bus ----------------
    //  La valeur lue vient d'un instant compris entre la demande (t0) et la réponse (t1), à quelques cycles de
    //  synchronisation près ; une lecture n'est jugée que si le balayage (vu sur dbg_*) n'a pas changé d'état dans la
    //  fenêtre [t0 - 1 ligne, t1 + 1 ligne]. GFX_VFRAME : écart constant avec le nombre de débuts de blanking vus.
    integer vf_off = 0, n_s1 = 0, n_s0 = 0, n_vf = 0;
    reg     vf_ok = 0;
    task rd_stat6;
        realtime t0, t1; reg [15:0] s;
        begin
            t0 = $realtime; acc(0, A_STAT, 0, s); t1 = $realtime;
            #(TL);
            if (s[0] !== 1'b1) fail("GFX_STAT[0] = 0 (carte prete)");
            if (!SIM_PETIT && s[5] !== (VIDEO_720P ? 1'b1 : 1'b0)) fail("GFX_STAT[5] (1 = 720p) faux");
            if (cd.t_vbe < t0 - TL) begin
                if (s[6] !== cd.vb) begin
                    errs = errs + 1;
                    if (errs <= 12) $display("  [%0s] ERREUR GFX_STAT[6] = %b, le balayage est %0s le blanking vertical (ligne %0d, t = %0t)",
                                             NOM, s[6], cd.vb ? "dans" : "hors de", cd.v, $time);
                end else if (s[6]) n_s1 = n_s1 + 1; else n_s0 = n_s0 + 1;
            end
        end
    endtask
    task rd_vframe;
        realtime t0, t1; reg [15:0] f, k;
        begin
            t0 = $realtime; acc(0, A_VFR, 0, f); t1 = $realtime;
            #(TL);
            k = f - cd.n_vbs[15:0];
            if (cd.t_vbs < t0 - TL) begin
                if (!vf_ok) begin vf_off = k; vf_ok = 1; end
                else if (k !== vf_off[15:0]) begin
                    errs = errs + 1;
                    if (errs <= 12) $display("  [%0s] ERREUR GFX_VFRAME = %0d, attendu %0d (%0d debuts de blanking vus depuis la 1re lecture, t = %0t)",
                                             NOM, f, cd.n_vbs[15:0] + vf_off[15:0], cd.n_vbs, $time);
                end
                n_vf = n_vf + 1;
            end else if (vf_ok && k !== vf_off[15:0] && k + 16'd1 !== vf_off[15:0])
                fail("GFX_VFRAME faux (lecture a cheval sur un debut de blanking)");
        end
    endtask

    // ---------------- traits de la police en 720p (§8.2) ----------------
    function integer k_debut(input integer r);       // première ligne de sortie k qui contient la ligne de police r
        integer k;
        begin
            k_debut = -1;
            for (k = 23; k >= 0; k = k - 1) if ((2 * k) / 3 == r || (2 * k + 1) / 3 == r) k_debut = k;
        end
    endfunction
    task traits_720;
        integer idx, c, r, x, y0, k, k0, lon, nt, ne, nf, fond_p;
        reg [7:0] ch; reg [23:0] ink, bg; reg b, bh, bb;
        begin
            nt = 0; ne = 0; nf = 0;
            for (idx = 0; idx < 2400; idx = idx + 1) begin
                ch = vram[idx][7:0]; ink = cga(vram[idx][11:8]); bg = cga(vram[idx][15:12]);
                if (ink != bg && idx != g_cpos) for (c = 0; c < 8; c = c + 1) begin
                    x = (idx % 80) * 16 + 2 * c; y0 = (idx / 80) * 24;
                    for (r = 0; r < 16; r = r + 1) begin
                        b  = font[{ch, r[3:0]}][7 - c];
                        bh = (r > 0)  ? font[{ch, r[3:0] - 4'd1}][7 - c] : 1'b0;
                        bb = (r < 15) ? font[{ch, r[3:0] + 4'd1}][7 - c] : 1'b0;
                        k0 = k_debut(r);
                        if (b && !bh && !bb) begin                    // trait d'une ligne
                            nt = nt + 1; lon = 0; k = k0;
                            while (k < 24 && cd.img[(y0 + k) * 1280 + x] === ink) begin lon = lon + 1; k = k + 1; end
                            fond_p = (k0 == 0) || (cd.img[(y0 + k0 - 1) * 1280 + x] === bg);
                            if (lon != 2 || !fond_p) begin
                                nf = nf + 1;
                                if (nf <= 3) $display("    [%0s] trait de %0d lignes : case %0d (car %h), colonne %0d, ligne de police %0d",
                                                      NOM, lon, idx, ch, c, r);
                            end
                        end
                        if (!b && bh && bb) begin                     // espace d'une ligne entre deux traits
                            ne = ne + 1; lon = 0;
                            for (k = k0 - 1; k <= k0 + 2; k = k + 1)
                                if (k >= 0 && k < 24 && cd.img[(y0 + k) * 1280 + x] === bg) lon = lon + 1;
                            if (lon != 1) begin
                                nf = nf + 1;
                                if (nf <= 3) $display("    [%0s] espace de %0d lignes : case %0d (car %h), colonne %0d, ligne de police %0d",
                                                      NOM, lon, idx, ch, c, r);
                            end
                        end
                    end
                end
            end
            if (nf || nt == 0) begin
                errs = errs + 1;
                $display("  [%0s] ERREUR traits : %0d faux sur %0d traits et %0d espaces d'une ligne", NOM, nf, nt, ne);
            end else
                $display("  [%0s] traits : %0d traits d'une ligne de police = 2 lignes, %0d espaces = 1 ligne", NOM, nt, ne);
        end
    endtask

    // ---------------- scénarios ----------------
    integer i, nerr_chk;
    initial begin
        done = 0; errs = 0;
        #200 rst_loc_n = 1;                                   // reset local relâché (PLL verrouillées)

        if (SEQ == 0 || SEQ == 1) begin
            // ---- cas 1 : bus_rst_n = 0 et bus_clk arrêtée (carte seule) ----
            wait_lock;
            capture(0); cmp_img(0, "cas 1 (bus_rst_n = 0, bus_clk arretee) : mire");
        end

        if (SEQ == 0) begin
            // ---- cas 2 : bus_clk bat, bus_rst_n = 0 ----
            @(posedge clk); #1 bclk_en = 1;
            wait_vbs(1);
            capture(0); cmp_img(0, "cas 2 (bus_clk bat, bus_rst_n = 0) : mire");

            // ---- cas 3 : bus vivant ----
            @(negedge clk); rst_n = 1;
            wait_ready;
            rdchk(A_ID, 16'h6F01, 16'hFFFF, "GFX_ID");
            rdchk(A_DISP, 16'h0000, 16'h000F, "GFX_DISP au reset");
            wr(A_CCTL, 16'h0000);                             // curseur caché : image fixe
            wr(A_TEST, 16'h5A5A);
            for (i = 0; i < 6 * 80; i = i + 1)                // 6 lignes de cases : de quoi remplir 160×90
                if (i % 80 < 20) wr(16'h8000 + i, {i[3:0], ~i[3:0], 8'hDB ^ i[7:0]});
            rdchk(A_ID, 16'h6F01, 16'hFFFF, "GFX_ID");        // les écritures postées sont passées
            wait_vbs(1);
            capture(0); pas_mire("cas 3, GFX_DISP = 0");
            copy_p;
            // GFX_DISP = 2 écrit au MILIEU d'une image : cette image reste entière, la suivante est la mire
            cap_start(0); wait_capt;
            wait_line(VACT / 2);
            wr(A_DISP, 16'h0002);
            rdchk(A_DISP, 16'h0002, 16'h000F, "GFX_DISP relu");
            if (!cd.capt || cd.v >= VACT - 2) fail("ecriture de GFX_DISP trop lente pour le test (fin d'image)");
            cap_wait(0);
            cmp_img(1, "cas 3, image pendant l'ecriture de GFX_DISP = 2 : ancienne image entiere");
            capture(0); cmp_img(0, "cas 3, GFX_DISP = 2 : mire");
            // GFX_STAT[6], GFX_VFRAME pendant 4 images
            i = cd.n_vbs + 4;
            while (cd.n_vbs < i) begin rd_stat6; rd_vframe; end
            if (n_s1 < 1 || n_s0 < 1 || n_vf < 4)
                fail("pas assez de lectures de GFX_STAT / GFX_VFRAME hors des changements");
            else $display("  [%0s] GFX_STAT[6] : %0d lectures dans le blanking, %0d hors ; GFX_VFRAME : %0d lectures, +1 par image",
                          NOM, n_s1, n_s0, n_vf);
            // GFX_DISP = 0 au milieu d'une image : cette image reste la mire, la suivante est l'image d'avant
            cap_start(0); wait_capt;
            wait_line(VACT / 2);
            wr(A_DISP, 16'h0000);
            rdchk(A_DISP, 16'h0000, 16'h000F, "GFX_DISP relu");
            if (!cd.capt || cd.v >= VACT - 2) fail("ecriture de GFX_DISP trop lente pour le test (fin d'image)");
            cap_wait(0);
            cmp_img(0, "cas 3, image pendant l'ecriture de GFX_DISP = 0 : mire entiere");
            capture(0); cmp_img(1, "cas 3, GFX_DISP = 0 : image d'avant");

            // ---- cas 4 : bus_rst_n = 1 mais bus_clk s'arrête → mire (chien de garde 2^12 cycles) ----
            @(posedge clk); #1 bclk_en = 0;
            wait_vbs(1);
            capture(0); cmp_img(0, "cas 4 (bus_clk arretee, bus_rst_n = 1) : mire");
            @(posedge clk); #1 bclk_en = 1;
            wait_vbs(1);
            capture(0); cmp_img(1, "cas 4, bus_clk repart : image d'avant");
            rdchk(A_TEST, 16'h5A5A, 16'hFFFF, "GFX_TEST garde apres l'arret de bus_clk");

            // ---- cas 5 : GFX_DISP = 2 puis bus_rst_n = 0 → mire ; bus_rst_n = 1 → GFX_DISP = 0 ----
            wr(A_DISP, 16'h0002);
            rdchk(A_DISP, 16'h0002, 16'h000F, "GFX_DISP relu");
            @(negedge clk); rst_n = 0;
            wait_vbs(1);
            capture(0); cmp_img(0, "cas 5 (bus_rst_n = 0, bus_clk bat) : mire");
            @(negedge clk); rst_n = 1;
            wait_ready;
            rdchk(A_DISP, 16'h0000, 16'h000F, "GFX_DISP apres un reset du bus");
            wait_vbs(1);
            capture(0); pas_mire("cas 5, apres le reset du bus");
        end

        if (SEQ == 2) begin
            // ---- texte hérité : VRAM et registres envoyés par le bus (miroir, §5.4) ----
            bclk_en = 1;
            #400 @(negedge clk); rst_n = 1;
            wait_ready;
            rdchk(A_ID, 16'h6F01, 16'hFFFF, "GFX_ID");
            wr(A_VMODE, g_vmode); wr(A_VCOL, g_vcol); wr(A_CPOS, g_cpos); wr(A_CCTL, g_cctl);
            for (i = 0; i < 2400; i = i + 1) wr(16'h8000 + i, vram[i]);
            rdchk(A_ID, 16'h6F01, 16'hFFFF, "GFX_ID");        // les écritures postées sont passées
            // les registres d'affichage sont copiés au début du blanking vertical (§4.2) : le chargement doit finir
            // avant le premier (ligne VACT de la première image)
            if ($realtime > 200.0 + (VACT - 20) * TL) fail("chargement de la VRAM trop lent pour le test");
            wait_lock;                                        // fin de la 1re image (accrochage sur vsync)
            cap_start(REF);                                   // la 2e image ; pendant ce temps, lectures par le bus
            wait_line(VACT / 2); rd_stat6; rd_vframe;
            wait_line(VACT + 5); rd_stat6; rd_vframe;
            cap_wait(REF);
            if (M720) begin
                cmp_img(2, "texte 720p = modele Python (gfx/verif/modele_texte720.py)");
                traits_720;
            end else
                cmp_img(3, "texte 480p = carte CPU (im1r_video)");
            if (n_s1 != 1 || n_s0 != 1 || n_vf != 2) fail("lectures de GFX_STAT[6] / GFX_VFRAME pas jugees");
            else $display("  [%0s] GFX_STAT[6] = 0 au milieu de l'image, 1 dans le blanking ; GFX_VFRAME +1 entre les deux", NOM);
        end

        // ---------------- bilan ----------------
        nerr_chk = cd.nerr + ct.nerr + ct.nenc + cr.nerr + cr.nenc;
        if (nerr_chk) $display("  [%0s] ERREUR balayage / TMDS : dbg %0d, TMDS %0d, codage TMDS %0d, carte CPU %0d / %0d",
                               NOM, cd.nerr, ct.nerr, ct.nenc, cr.nerr, cr.nenc);
        else $display("  [%0s] balayage exact a chaque pixel pendant %0d images (dbg et TMDS) ; %0d symboles TMDS = algorithme DVI%0s",
                      NOM, cd.nfr, ct.nsym, REF ? " (carte CPU aussi)" : "");
        errs = errs + nerr_chk;
        run = 0; done = 1;
    end
endmodule


// =============================================================================
//  Sommets
// =============================================================================
module tb_gmire;                       // SIM_PETIT (cas 1 à 5) + 480p (cas 1)
    wire        d0, d2;
    wire [31:0] e0, e2;
    gvid_card #(.VIDEO_720P(1), .SIM_PETIT(1), .SEQ(0), .TPIX(13.4680135), .NOM("petit")) c0 (.done(d0), .errs(e0));
    gvid_card #(.VIDEO_720P(0), .SIM_PETIT(0), .SEQ(1), .TPIX(39.6825397), .NOM("480p"))  c2 (.done(d2), .errs(e2));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0 && d2);
        if (e0 + e2 == 0) $display("OK tb_gmire : mire exacte (SIM_PETIT cas 1 a 5, 480p), balayages, TMDS, GFX_STAT[6], GFX_VFRAME");
        else              $display("ECHEC tb_gmire : %0d erreurs (petit %0d, 480p %0d)", e0 + e2, e0, e2);
        $finish;
    end
    initial begin #200_000_000; $display("ECHEC tb_gmire : delai de simulation depasse"); $finish; end
endmodule

module tb_gmire720;                    // 720p (cas 1 : bus en reset, bus_clk arrêtée)
    wire        d1;
    wire [31:0] e1;
    gvid_card #(.VIDEO_720P(1), .SIM_PETIT(0), .SEQ(1), .TPIX(13.4680135), .NOM("720p")) c1 (.done(d1), .errs(e1));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d1);
        if (e1 == 0) $display("OK tb_gmire720 : mire 720p exacte, balayage 1650x750 et TMDS");
        else         $display("ECHEC tb_gmire720 : %0d erreurs", e1);
        $finish;
    end
    initial begin #200_000_000; $display("ECHEC tb_gmire720 : delai de simulation depasse"); $finish; end
endmodule

module tb_gtexte;                      // 480p : identique à la carte CPU
    wire        d2;
    wire [31:0] e2;
    gvid_card #(.VIDEO_720P(0), .SIM_PETIT(0), .SEQ(2), .TPIX(39.6825397), .NOM("480p")) c2 (.done(d2), .errs(e2));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d2);
        if (e2 == 0) $display("OK tb_gtexte : texte 80x30 en 480p = carte CPU pixel pour pixel (dbg et TMDS), GFX_STAT[6], GFX_VFRAME");
        else         $display("ECHEC tb_gtexte : %0d erreurs", e2);
        $finish;
    end
    initial begin #200_000_000; $display("ECHEC tb_gtexte : delai de simulation depasse"); $finish; end
endmodule

module tb_gtexte720;                   // 720p : modèle Python, traits de 2 lignes
    wire        d1;
    wire [31:0] e1;
    gvid_card #(.VIDEO_720P(1), .SIM_PETIT(0), .SEQ(2), .TPIX(13.4680135), .NOM("720p")) c1 (.done(d1), .errs(e1));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d1);
        if (e1 == 0) $display("OK tb_gtexte720 : texte 80x30 en 720p = modele (cases 16x24, traits de 2 lignes), GFX_STAT[6], GFX_VFRAME");
        else         $display("ECHEC tb_gtexte720 : %0d erreurs", e1);
        $finish;
    end
    initial begin #200_000_000; $display("ECHEC tb_gtexte720 : delai de simulation depasse"); $finish; end
endmodule
