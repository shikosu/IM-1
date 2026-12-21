// =============================================================================
//  IM-1 — bancs de la GÉOMÉTRIE 3D de la carte graphique (rapport 16, étape 7) : SET_MATRIX, SET_VIEW, VERTEX, TRI
// =============================================================================
//  Écrits par le vérificateur À PARTIR DU RAPPORT 16 (§4.3 resets, §6.2 registres et valeurs de reset, §7 formats, §10.1 contrôle de
//  flux, §10.3 commandes 0x11-0x14, §11.1-§11.3 règles exactes, §12.2 ports, §14 étape 7) et de la référence outils/gfx_model.py
//  (Moteur(mem, tri_2d=True, geo=True), règles R21-R31), SANS lire gfx/geo_gfx.v ni gfx/moteur_gfx.v avant d'avoir fini de l'écrire (seulement
//  les ports de im1gfx_core). Le branchement (pont + cœur + modèle de puce) est celui de tb_g2d.v / tb_gtri.v, sans la capture vidéo
//  (aucune image F16 n'est affichée : le balayage ne lit pas la SDRAM). Les listes de commandes, la mémoire initiale et la mémoire attendue
//  viennent de gfx/verif/gen_geo.py (build/verif/ggeo_*.hex), qui compare DEUX calculs indépendants du résultat attendu.
//
//    tb_ggeo       SIM_PETIT, 74,25 MHz. 16 cas écrits à la main, un par règle (valeurs de reset, matrices, saturation R24, plan proche,
//                  hors format S12.4, cache invalide R22, VERTEX qui remplace l'entrée R21, faces arrière, D = 0, K >= ze R28, indices
//                  0-255, mots en retard R29, géométrie entre des commandes 2D). Les mots sont poussés PAR LE BUS dans GFX_CMD avec contrôle
//                  de flux par GFX_FREE (§10.1). À la fin (GFX_STAT[1] = 0 et [2] = 1) : plan couleur et plan Z de la puce = attendu mot pour
//                  mot ; GFX_REJ (lu puis relu = 0), GFX_PIX, GFX_CERR, GFX_LOST, GFX_ERR ; tout le reste de la SDRAM est intact.
//    tb_ggeo_ale   cubes (12 triangles, plusieurs images, faces arrière dessinées ou éliminées) et 10 listes aléatoires qui mélangent
//                  2D, TRI_2D et géométrie. Mêmes contrôles.
//    tb_ggeo_rst   38 cas : reset du bus pendant une commande de géométrie (SET_MATRIX, SET_VIEW, VERTEX, TRI, TRI_2D ; complète ou
//                  coupée au milieu ; à plusieurs délais), puis cache invalide (genre 4 : les TRI qui suivent le reset arrivent PENDANT le
//                  balayage de 256 cycles du cache), valeurs du reset (matrice, vue) ; FIFO pleine pendant des VERTEX (GFX_FREE = 0 vu) ; sondes
//                  de GFX_STAT juste après le dernier mot d'un VERTEX (GFX_STAT[1] = 1).
//    tb_ggeo54     un choix des cas précédents avec clk_core = 54 MHz (repli du §4.2).
//
//  HYPOTHÈSES (le rapport ne les écrit pas ; voir aussi l'en-tête de gfx/verif/gen_geo.py) :
//   V1  GFX_PIX = (mots écrits par le moteur depuis le reset du bus) / 256 ; un TRI rejeté (cache, D = 0, face arrière) n'écrit rien.
//   V2  le reset du bus invalide le cache (R22) et remet matrice, vue (§6.2) ; GFX_REJ, GFX_CERR, GFX_PIX, GFX_LOST sont à 0 juste après.
//   V3  GFX_STAT[1] = 1 juste après le dernier mot d'un VERTEX (la commande est en cours ou ses mots sont encore dans la FIFO) : « moteur occupé
//       (commande en cours ou FIFO non vide) » (§6.2) ; au moins la moitié des sondes (le délai de la liaison est de ≈ 3 µs par sonde).
//       Jamais ([1] = 0 et [2] = 0) dans la même lecture.
//
//  Lancement : voir gfx/verif/LISEZMOI.md. Compiler avec tb_gvid.v (non utilisé ici : la ligne de run_gfx_tests.sh est la même que celle de tb_g2d) :
//    python3 gfx/verif/gen_geo.py
//    sh -c 'GFX="gfx/gfx_ref.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v gfx/moteur_gfx.v gfx/tri_gfx.v gfx/geo_gfx.v";
//           iverilog -g2005 -DIM1_SIM -s tb_ggeo -o build/tb_ggeo tb_ggeo.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX' && vvp -n build/tb_ggeo
// =============================================================================
`timescale 1ns/1ps

`ifndef GGEO_NPOLL
`define GGEO_NPOLL 60000
`endif
`ifndef GGEO_CONT
`define GGEO_CONT 0
`endif

module ggeo_card #(
    parameter SEQ        = 0,             // 0 : cas ; 1 : ale ; 2 : rst ; 3 : mix
    parameter real TCORE = 13.4680135,    // période de clk_core : 74,25 MHz ; 18,5185 = 54 MHz
    parameter real TPIX  = 13.4761,       // période de clk_pix de la carte graphique (0,06 % plus lente que clk_core à 74,25 MHz)
    parameter integer CORE_HZ = 74_250_000,
    parameter NOM        = "geo"
) (
    output reg        done,
    output reg [31:0] errs
);
    localparam [8*3-1:0] SETN = (SEQ == 0) ? "cas" : (SEQ == 1) ? "ale" : (SEQ == 2) ? "rst" : "mix";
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
        integer pos, mm, kk, fr; reg [15:0] s;
        begin
            pos = p0;
            while (pos < n) begin
                if (cmdbuf[pos][16]) wait_idle(`GGEO_NPOLL);
                acc(0, A_FREE, 0, fr16);
                n_free_rd = n_free_rd + 1;
                fr = fr16;
                if (fr > 1024) begin fail("GFX_FREE > 1024"); fr = 0; end
                if (fr == 0) begin n_fc0 = n_fc0 + 1; repeat (40) @(negedge clk); end
                else begin
                    mm = fr; if (mm > n - pos) mm = n - pos;
                    if (mm > 256) mm = 256;
                    for (kk = 1; kk < mm; kk = kk + 1) if ((cmdbuf[pos + kk][16] || cmdbuf[pos + kk][18]) && mm > kk) mm = kk;
                    if (cmdbuf[pos][18]) begin n_pause = n_pause + 1; repeat (300) @(negedge clk); end
                    for (kk = 0; kk < mm; kk = kk + 1) begin
                        wr(A_CMD, cmdbuf[pos + kk][15:0]);
                        if (cmdbuf[pos + kk][17]) begin
                            rd_stat(s);
                            n_probe = n_probe + 1;
`ifdef GGEO_DBG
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
            $sformat(fn, "build/verif/ggeo_%0s_%0d.cmd.hex", SETN, k); $readmemh(fn, cmdbuf, 0, nc_c - 1);
            $sformat(fn, "build/verif/ggeo_%0s_%0d.ini.hex", SETN, k); $readmemh(fn, zini, 0, zn_c - 1);
            $sformat(fn, "build/verif/ggeo_%0s_%0d.exp.hex", SETN, k); $readmemh(fn, zexp, 0, zn_c - 1);
            $display("  [%0s] %0t cas %0d : zone A16 %h + %0d mots, %0d mots de commande, GFX_CERR %0d, GFX_PIX %0d, GFX_REJ %0d, genre %0d%0s", NOM, $time, k,
                     zb_c, zn_c, nc_c, ecerr, epix, erej, kind, (kind == 1 || kind == 4) ? " (reset au milieu)" : "");
            bus_reset;
            preload(zb_c, zn_c);
            expect16(A_FREE, 16'd1024, "GFX_FREE au repos");
            rd_stat(s);
            if (s[1] !== 1'b0 || s[2] !== 1'b1 || s[10] !== 1'b0) fail("GFX_STAT au repos : [1] = 0, [2] = 1, [10] = 0 attendus");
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
            wait_idle(`GGEO_NPOLL);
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
            if (errs != 0 && !`GGEO_CONT) begin $display("  [%0s] le cas %0d echoue (voir build/verif/ggeo_%0s_cases.txt)", NOM, k, SETN); abandon; end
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
        for (zi = 0; zi < 2097152; zi = zi + 1) zmark[zi] = 1'b0;
        for (zi = 0; zi < 64; zi = zi + 1) zmark[zi] = 1'b1;           // mots 0-63 : ecrits par l'auto-test (SELFTEST_WORDS = 64)
        $sformat(fn, "build/verif/ggeo_%0s_meta.hex", SETN); $readmemh(fn, meta, 0, 1280);
        ncases = meta[0];
        if ($value$plusargs("cas=%d", kc1)) begin run_case(kc1); ncases = 1; single = 1; end        // mise au point : un seul cas (+cas=k)
        else for (kc = 0; kc < ncases; kc = kc + 1) run_case(kc);
        $display("  [%0s] %0d cas, %0d mots de commande, GFX_REJ cumule %0d ; GFX_FREE lu %0d fois, FIFO pleine vue %0d fois, %0d pauses, %0d sondes GFX_STAT dont %0d [1] = 1 ; invariant [1]/[2] viole %0d fois",
                 NOM, ncases, tot_cmd, tot_rej, n_free_rd, n_fc0, n_pause, n_probe, n_busy, n_inv);
        if (!single) check_outside;
        bilan_chk;
        run = 0; done = 1;
    end
endmodule


// =============================================================================
//  Sommets
// =============================================================================
module tb_ggeo;                         // cas ecrits a la main, un par regle
    wire        d0;
    wire [31:0] e0;
    ggeo_card #(.SEQ(0), .NOM("geo")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_ggeo : geometrie 3D (reset du 6.2, matrices, saturation, plan proche, hors format, cache invalide, faces arriere, D = 0, K >= ze, indices 0-255, mots en retard) = gfx_model.py mot pour mot dans la SDRAM, GFX_REJ, GFX_PIX, GFX_CERR ; reste de la SDRAM intact");
        else         $display("ECHEC tb_ggeo : %0d erreurs", e0);
        $finish;
    end
    initial begin #1_500_000_000; $display("ECHEC tb_ggeo : delai de simulation depasse"); $finish; end
endmodule

module tb_ggeo_ale;                     // cubes et listes aleatoires
    wire        d0;
    wire [31:0] e0;
    ggeo_card #(.SEQ(1), .NOM("ale")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_ggeo_ale : cubes de 12 triangles (faces arriere dessinees ou eliminees, 3 images) et listes aleatoires 2D + TRI_2D + geometrie = gfx_model.py mot pour mot ; GFX_REJ, GFX_PIX, GFX_CERR exacts");
        else         $display("ECHEC tb_ggeo_ale : %0d erreurs", e0);
        $finish;
    end
    initial begin #3_000_000_000; $display("ECHEC tb_ggeo_ale : delai de simulation depasse"); $finish; end
endmodule

module tb_ggeo_rst;                     // reset du bus, FIFO pleine, GFX_STAT
    wire        d0;
    wire [31:0] e0;
    ggeo_card #(.SEQ(2), .NOM("rst")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_ggeo_rst : reset du bus pendant SET_MATRIX / SET_VIEW / VERTEX / TRI (cache invalide, valeurs du reset), FIFO pleine pendant des VERTEX, GFX_STAT[1] pendant un calcul de geometrie");
        else         $display("ECHEC tb_ggeo_rst : %0d erreurs", e0);
        $finish;
    end
    initial begin #3_000_000_000; $display("ECHEC tb_ggeo_rst : delai de simulation depasse"); $finish; end
endmodule

module tb_ggeo54;                       // un choix de cas avec clk_core = 54 MHz
    wire        d0;
    wire [31:0] e0;
    ggeo_card #(.SEQ(3), .TCORE(18.5185185), .CORE_HZ(54_000_000), .NOM("54 MHz")) c0 (.done(d0), .errs(e0));
    initial begin
        $timeformat(-6, 2, " us", 1);
        wait (d0);
        if (e0 == 0) $display("OK tb_ggeo54 : un choix de cas de geometrie (reset au milieu, FIFO pleine, cube, aleatoires) avec clk_core = 54 MHz = gfx_model.py mot pour mot");
        else         $display("ECHEC tb_ggeo54 : %0d erreurs", e0);
        $finish;
    end
    initial begin #3_000_000_000; $display("ECHEC tb_ggeo54 : delai de simulation depasse"); $finish; end
endmodule
