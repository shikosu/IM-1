// =============================================================================
//  tb_sdram_ref.v : banc de test du contrôleur im1r_sdram contre le modèle de la puce EM638325
// =============================================================================
//  Lancer :  ./run_sdram_tests.sh        (ou à la main : voir ce script)
//  Variantes de compilation (-D) :  TB_CLK_HZ=25200000  TB_CL=2  TB_SDCLK_INV=1  TB_QUICK=1  TB_MODELE_ANCIEN
//    TB_MODELE_ANCIEN : le modèle d'avant le 22/12/2026 (FICHE = 0, TENUE = 0) : donnée un cycle plus tard et bus en
//    l'air, le plus strict sur l'instant d'échantillonnage (les mutants tournent avec lui : voir mutants.py).
//
//  Ce qui est vérifié (le modèle em638325_model contrôle en plus TOUS les délais de la fiche) :
//   T0  initialisation : requête envoyée PENDANT l'initialisation, registre de mode, init_done
//   T1  adresses clés (banques, lignes, colonnes, extrêmes) : mapping vérifié DANS la mémoire du modèle
//   T2  DQM : écrire une moitié ne change pas l'autre
//   T3  trafic aléatoire (lectures / écritures, écarts variés) comparé à une copie logicielle
//   T4  rafraîchissement au repos : > 70 ms sans requête, puis relecture, >= 4096 AUTO REFRESH par 64 ms
//   T5  rafraîchissement sous charge : > 66 ms de requêtes sans pause, latence maximale bornée
// =============================================================================
`timescale 1ns/1ps
`ifndef TB_CLK_HZ
 `define TB_CLK_HZ 25200000
`endif
`ifndef TB_CL
 `define TB_CL 2
`endif
`ifndef TB_QUICK
 `define TB_QUICK 0
`endif
`ifndef TB_SDCLK_INV
 `define TB_SDCLK_INV 1
`endif

module tb_sdram_ref;
    localparam integer CLK_HZ  = `TB_CLK_HZ;
    localparam real    PERIOD  = 1.0e9 / CLK_HZ;
    localparam real    TCO     = 2.0;          // retard sortie FPGA -> broche (sortie de bascule + plot)
    localparam real    CLKDLY  = 0.5;          // retard de l'horloge envoyée à la puce

    // ---------------- Horloge et reset ----------------
    reg clk = 0, rst_n = 0;
    always #(PERIOD / 2.0) clk = ~clk;

    // ---------------- Contrôleur ----------------
    reg         req = 0, req_we = 0;
    reg  [21:0] req_addr = 0;
    reg  [15:0] req_wdata = 0;
    reg  [1:0]  rd_extra = 0;
    wire        busy, init_done;
    wire [15:0] rdata;
    wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n, sd_dq_oe;
    wire [10:0] sd_addr;
    wire [1:0]  sd_ba;
    wire [3:0]  sd_dqm;
    wire [31:0] sd_dq_o, sd_dq_i;

    im1r_sdram #(.CLK_HZ(CLK_HZ), .CAS_LAT(`TB_CL), .SDCLK_INV(`TB_SDCLK_INV)) dut (
        .clk(clk), .rst_n(rst_n),
        .req(req), .req_we(req_we), .req_addr(req_addr), .req_wdata(req_wdata),
        .busy(busy), .rdata(rdata), .init_done(init_done), .rd_extra(rd_extra),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n),
        .sd_addr(sd_addr), .sd_ba(sd_ba), .sd_dqm(sd_dqm),
        .sd_dq_i(sd_dq_i), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe)
    );

    // ---------------- Câblage vers la puce : retards des plots ----------------
    wire        p_cke, p_cs_n, p_ras_n, p_cas_n, p_we_n;
    wire [10:0] p_addr;
    wire [1:0]  p_ba;
    wire [3:0]  p_dqm;
    assign #(TCO) p_cke   = sd_cke;
    assign #(TCO) p_cs_n  = sd_cs_n;
    assign #(TCO) p_ras_n = sd_ras_n;
    assign #(TCO) p_cas_n = sd_cas_n;
    assign #(TCO) p_we_n  = sd_we_n;
    assign #(TCO) p_addr  = sd_addr;
    assign #(TCO) p_ba    = sd_ba;
    assign #(TCO) p_dqm   = sd_dqm;
    wire [31:0] dq;
    wire [31:0] dq_drv = sd_dq_oe ? sd_dq_o : 32'bz;
    assign #(TCO) dq = dq_drv;
    assign sd_dq_i = dq;
    wire #(CLKDLY) sdclk = (`TB_SDCLK_INV != 0) ? ~clk : clk;

`ifdef TB_MODELE_ANCIEN
    em638325_model #(.FICHE(0), .TENUE(0)) model (
`else
    em638325_model model (
`endif
        .clk(sdclk), .cke(p_cke), .cs_n(p_cs_n), .ras_n(p_ras_n), .cas_n(p_cas_n), .we_n(p_we_n),
        .dqm(p_dqm), .ba(p_ba), .a(p_addr), .dq(dq)
    );

    // ---------------- Copie logicielle de la mémoire ----------------
    reg [15:0] refm [0:4194303];
    reg [31:0] wbits [0:131071];          // 1 bit par mot : déjà écrit ?
    integer wi;
    initial for (wi = 0; wi < 131072; wi = wi + 1) wbits[wi] = 32'd0;
    function written; input [21:0] a; begin written = wbits[a >> 5][a & 31]; end endfunction

    // liste de quelques adresses écrites (pour relire après les attentes)
    reg [21:0] wl [0:4095];
    integer wl_n;
    initial wl_n = 0;

    // ---------------- Compteurs et utilitaires ----------------
    integer errs, nops, lat, lat_rmin, lat_rmax, lat_wmin, lat_wmax;
    integer seed;
    initial begin errs = 0; nops = 0; lat_rmin = 999; lat_rmax = 0; lat_wmin = 999; lat_wmax = 0; seed = 32'h1234_5678; end

    task fail_tb; input [8*70-1:0] msg; begin errs = errs + 1; $display("ECHEC t=%0t ns : %0s", $time, msg); end endtask

    // Requête : impulsion d'un cycle, puis attente de la fin. Mesure la latence (cycles entre l'impulsion et busy = 0).
    reg [15:0] last_rd;
    task access;
        input         we;
        input  [21:0] addr;
        input  [15:0] data;
        integer n;
        reg was_init;
        begin
            @(posedge clk);
            while (busy) @(posedge clk);
            was_init = init_done;                    // la latence n'est comptée que si l'init était finie au départ
            req <= 1'b1; req_we <= we; req_addr <= addr; req_wdata <= data;
            @(posedge clk);
            req <= 1'b0;
            n = 1;
            @(posedge clk);                          // le contrôleur a mémorisé la requête : busy = 1
            n = n + 1;
            while (busy) begin @(posedge clk); n = n + 1; end
            lat = n;
            last_rd = rdata;
            nops = nops + 1;
            if (was_init) begin
                if (we) begin if (n < lat_wmin) lat_wmin = n; if (n > lat_wmax) lat_wmax = n; end
                else    begin if (n < lat_rmin) lat_rmin = n; if (n > lat_rmax) lat_rmax = n; end
            end
        end
    endtask

    task wr; input [21:0] a; input [15:0] d;
        begin
            access(1'b1, a, d);
            refm[a] = d;
            if (!written(a)) begin
                wbits[a >> 5][a & 31] = 1'b1;
                if (wl_n < 4096) begin wl[wl_n] = a; wl_n = wl_n + 1; end
            end
        end
    endtask
    task rd_chk; input [21:0] a;
        begin
            access(1'b0, a, 16'h0);
            if (last_rd !== refm[a]) begin
                fail_tb("lecture fausse");
                $display("      adresse %06h : lu %04h, attendu %04h", a, last_rd, refm[a]);
            end
        end
    endtask

    // Adresse -> (banque, ligne, colonne, moitié) selon la fiche du rapport 08 §3.1, écrite ICI à part du contrôleur
    function [20:0] phys; input [21:0] a;
        reg [1:0] bank; reg [10:0] row; reg [7:0] col;
        begin bank = a[10:9]; row = a[21:11]; col = a[8:1]; phys = {bank, row, col}; end
    endfunction

    task chk_mapping; input [21:0] a;
        reg [31:0] w;
        begin
            w = model.mem[phys(a)];
            if ((a[0] ? w[31:16] : w[15:0]) !== refm[a]) begin
                fail_tb("mapping : la donnee n'est pas a la bonne place dans la puce");
                $display("      adresse %06h -> mot puce %06h = %08h, attendu moitie %0d = %04h", a, phys(a), w, a[0], refm[a]);
            end
        end
    endtask

    task wait_cycles; input integer n; integer i; begin for (i = 0; i < n; i = i + 1) @(posedge clk); end endtask

    task phase_check; input [8*40-1:0] name;
        begin
            if (model.errors != 0) begin
                $display("ECHEC : le modele de la puce a signale %0d faute(s) pendant %0s", model.errors, name);
                errs = errs + 1;
            end
            if (errs != 0) begin $display("ECHEC tb_sdram_ref : %0d erreur(s), arret apres %0s", errs, name); $finish; end
        end
    endtask

    // ---------------- Scénario ----------------
    integer i, j, gap, kk, na;
    reg [21:0] a;
    reg [15:0] dat;
    reg [31:0] r;
    reg        saw_busy_during_init;
    time       t_start;
    integer    n_ref0;

    // adresses clés
    reg [21:0] key [0:23];
    initial begin
        key[0]  = 22'h000000; key[1]  = 22'h000001; key[2]  = 22'h000002; key[3]  = 22'h000003;
        key[4]  = 22'h0001FE; key[5]  = 22'h0001FF; key[6]  = 22'h000200; key[7]  = 22'h000201;   // fin de ligne, banque 1
        key[8]  = 22'h000400; key[9]  = 22'h000600; key[10] = 22'h0007FF; key[11] = 22'h000800;   // banques 2, 3, ligne 1
        key[12] = 22'h000801; key[13] = 22'h001000; key[14] = 22'h004000; key[15] = 22'h020000;
        key[16] = 22'h100000; key[17] = 22'h200000; key[18] = 22'h200001; key[19] = 22'h3FFFFE;
        key[20] = 22'h3FFFFF; key[21] = 22'h155555; key[22] = 22'h2AAAAA; key[23] = 22'h12345A;
    end

    initial begin
        $display("tb_sdram_ref : %0d Hz (periode %0.3f ns), CL=%0d, horloge puce inversee = %0d", CLK_HZ, PERIOD, `TB_CL, `TB_SDCLK_INV);
        wait_cycles(10);
        rst_n = 1'b1;

        // ======================= T0 : initialisation avec une requête pendant l'init =======================
        $display("T0 : initialisation");
        wait_cycles(50);
        if (init_done) fail_tb("init_done deja a 1 apres 50 cycles");
        wr(22'h000123, 16'hBEEF);                     // envoyée pendant l'initialisation : mémorisée, servie après
        if (!init_done) fail_tb("requete servie avant la fin de l'initialisation");
        if (model.mode_reg !== ((`TB_CL == 3) ? 11'h030 : 11'h020)) begin
            fail_tb("registre de mode"); $display("      mode = %03h", model.mode_reg);
        end
        rd_chk(22'h000123);
        phase_check("T0");

        // ======================= T1 : adresses clés =======================
        $display("T1 : adresses cles et mapping");
        for (i = 0; i < 24; i = i + 1) wr(key[i], {key[i][7:0], 8'h5A} ^ {key[i][15:8], key[i][21:16], 2'b01} ^ (16'h1111 * (i + 1)));
        for (i = 0; i < 24; i = i + 1) begin rd_chk(key[i]); chk_mapping(key[i]); end
        for (i = 23; i >= 0; i = i - 1) rd_chk(key[i]);           // relues dans l'ordre inverse
        phase_check("T1");

        // ======================= T2 : DQM =======================
        $display("T2 : moitiés d'un mot de 32 bits");
        for (i = 0; i < 24; i = i + 1) begin
            a = {key[i][21:1], 1'b0};                              // moitié basse du mot
            wr(a,       16'hA5A5 ^ i);
            wr(a | 1,   16'h5A5A ^ (i * 3));
            rd_chk(a); rd_chk(a | 1);
            chk_mapping(a); chk_mapping(a | 1);
            wr(a, 16'hFFFF ^ i);                                   // réécrit la moitié basse : la haute ne bouge pas
            rd_chk(a | 1); rd_chk(a);
            wr(a | 1, 16'h0000 ^ i);                               // réécrit la haute : la basse ne bouge pas
            rd_chk(a); rd_chk(a | 1);
        end
        phase_check("T2");

        // ======================= T3 : trafic aléatoire =======================
        $display("T3 : trafic aleatoire");
        for (i = 0; i < ((`TB_QUICK + 0) ? 3000 : 30000); i = i + 1) begin
            r = $random(seed);
            // 3 régions : tout l'espace, une petite zone (réutilisation de lignes ouvertes), les extrémités
            case (r[1:0])
                2'd0:    a = $random(seed);
                2'd1:    a = {$random(seed)} % 64;
                2'd2:    a = {12'h000, ($random(seed) & 22'h3FF)};
                default: a = (i & 1) ? (22'h3FFFFF - ($random(seed) & 16'hFF)) : (22'h000000 + ($random(seed) & 16'hFF));
            endcase
            a = a & 22'h3FFFFF;
            r = $random(seed);
            gap = (r[7:4] < 8) ? 0 : (r[7:4] < 13) ? (r[11:8] % 4) : (r[15:12] * 5);     // surtout 0, parfois long
            wait_cycles(gap);
            if (r[16] || !written(a)) wr(a, $random(seed)); else rd_chk(a);
            if ((i % 10000) == 9999) $display("      %0d requetes", i + 1);
        end
        // relecture complète de tout ce qui a été écrit
        for (i = 0; i < wl_n; i = i + 1) rd_chk(wl[i]);
        phase_check("T3");

        // ======================= T4 : rafraîchissement au repos =======================
        $display("T4 : repos 70 ms (rafraichissement)");
        n_ref0 = model.n_ref;
        t_start = $time;
        for (i = 0; i < ((`TB_QUICK + 0) ? 1 : 70); i = i + 1) begin
            wait_cycles(CLK_HZ / 1000);                            // 1 ms
        end
        na = model.n_ref - n_ref0;
        $display("      %0d AUTO REFRESH en %0d ms", na, ($time - t_start) / 1000000);
        if (!((`TB_QUICK + 0))) begin
            if (na < 4096 * 70 / 64) fail_tb("pas assez de rafraichissements au repos");
            if (na > 7000)           fail_tb("beaucoup trop de rafraichissements");
        end
        for (i = 0; i < wl_n; i = i + 1) rd_chk(wl[i]);          // tout doit être resté intact
        phase_check("T4");

        // ======================= T5 : rafraîchissement sous charge =======================
        $display("T5 : charge continue 66 ms");
        n_ref0 = model.n_ref;
        t_start = $time;
        kk = 0;
        while (($time - t_start) < ((`TB_QUICK + 0) ? 1000000 : 66000000)) begin
            r = $random(seed);
            a = {10'h000, r[15:4]} + (r[0] ? 22'h200000 : 22'h000000);
            if (written(a) && r[2]) rd_chk(a); else wr(a, r[31:16]);
            kk = kk + 1;
        end
        na = model.n_ref - n_ref0;
        $display("      %0d requetes, %0d AUTO REFRESH en %0d ms", kk, na, ($time - t_start) / 1000000);
        if (!((`TB_QUICK + 0))) begin
            if (na < 4096 * 66 / 64) fail_tb("pas assez de rafraichissements sous charge");
        end
        for (i = 0; i < wl_n; i = i + 1) rd_chk(wl[i]);
        phase_check("T5");

        // ======================= Bilan =======================
        $display("latence (cycles, de l'impulsion a busy=0) : lecture %0d..%0d, ecriture %0d..%0d", lat_rmin, lat_rmax, lat_wmin, lat_wmax);
        if (lat_rmax > 24 || lat_wmax > 24) fail_tb("latence maximale trop grande");
        $display("modele : %0d ACTIVE, %0d READ, %0d WRITE, %0d REFRESH, %0d PRECHARGE, %0d faute(s)",
                 model.n_act, model.n_read, model.n_write, model.n_ref, model.n_pre, model.errors);
        if (errs == 0 && model.errors == 0)
            $display("OK   tb_sdram_ref : %0d requetes (init pendante, mapping, DQM, aleatoire, refresh 70 ms repos + 66 ms charge), latence lecture %0d..%0d, ecriture %0d..%0d",
                     nops, lat_rmin, lat_rmax, lat_wmin, lat_wmax);
        else
            $display("ECHEC tb_sdram_ref : %0d erreur(s) du banc, %0d faute(s) du modele", errs, model.errors);
        $finish;
    end

    // garde-fou
    initial begin
        #(1.0e9);        // 1 s de temps simule
        $display("ECHEC tb_sdram_ref : temps maximal depasse");
        $finish;
    end
endmodule
